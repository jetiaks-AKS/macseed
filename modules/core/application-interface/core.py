#!/usr/bin/env python3
"""Small JSON Lines adapter for supported Core operations."""

import json
import hashlib
from contextlib import contextmanager, ExitStack
import os
from pathlib import Path
import re
import signal
import select
import socket
import stat
import subprocess
import sys
import tarfile
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "bundle"))
import bundle
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "apps/adapters"))
import homebrew_pkg_preparation as pkg_preparation
import homebrew_lifecycle
from execution import OwnedBootstrap, ProcessObservationUnavailable, ExternalStateUnavailable
from observation import read as bounded_read, ObservationError, PHASE_SECONDS
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from performance_trace import timed, add, ENABLED
from time import monotonic
from external_tool import diagnostic_valid
from reporting import OBSERVATION_REPORT, opaque, observation_reporting, observation_evidence
from homebrew_stop import Controller, StopAccepted
import external_state
import restore_selection
from secure import launch_channel, import_secure, compare_secure, check_secure, SecureError
import restore_destinations
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'ssh'))
import restore_resolution as ssh_resolution
import host_presentation as ssh_hosts
import git_dependencies as git_ssh

PROTOCOL_VERSION = 1
MAX_REQUEST = 4096
OPERATION_ID = re.compile(r"[A-Za-z0-9_-]{1,64}\Z", re.ASCII)
PREPARED_PLAN_ID = re.compile(r"[0-9a-f]{64}\Z", re.ASCII)
ROOT = Path(__file__).resolve().parents[3]


def retained_tool_reason():
    # Keep historical writers authoritative for their own completion contracts,
    # including when this Bundle selects only local folders.
    sys.path.insert(0, str(ROOT / 'modules/vscode'))
    sys.path.insert(0, str(ROOT / 'modules/bootstrap/workspace'))
    import cli_execution
    import clone_execution
    if cli_execution.pending():
        return 'vscode_collection_unconfirmed'
    if clone_execution.pending():
        return 'git_collection_unconfirmed'
    return None


def ssh_observation():
    sys.path.insert(0, str(ROOT / 'modules/ssh'))
    from ssh_merge import evidence
    return evidence(os.environ['HOME'])


def ssh_dependencies(stage, selection, *, authenticated=(), destinations=None):
    if ('ssh-configuration' not in selection['categories']
            and 'ssh-configuration' not in selection['items']):
        return None
    sys.path.insert(0, str(ROOT / 'modules/ssh'))
    from identity_dependencies import assess, projection
    rows = assess(bundle.checked_file(stage / 'generated/ssh/config.snapshot'), os.environ['HOME'],
                  authenticated=authenticated, destinations=destinations)
    return projection(rows), restore_destinations.digest(rows)


def ssh_plan(stage, *, approvals=None, bundle_id=None, destinations=None, authenticated=(), pending_secure=False, verified_import=False):
    original = stage.parent / 'ssh-original.snapshot'
    if not original.exists():
        return None
    return ssh_resolution.inspect(bundle.checked_file(original), os.environ['HOME'], approvals=approvals,
        bundle_id=bundle_id, destinations=destinations, authenticated=authenticated,
        pending_secure=pending_secure, verified_import=verified_import)


def ssh_review(operation_id, path, selection, *, proposals=None, destinations=None, channel=None, event=None, include_secure=False):
    from secret_input import PrivateTemporaryDirectory
    source_id = restore_fingerprint(Path(path))
    with PrivateTemporaryDirectory(prefix='mbt-ssh-review-', dir=os.environ.get('TMPDIR')) as temporary:
        stage = Path(temporary) / 'stage'
        stage.mkdir(mode=0o700)
        restore_unpack(Path(path), stage, os.environ['HOME'], workspace_preview=True)
        try:
            restore_selection.narrow(stage, selection, [])
        except restore_selection.InvalidSelection:
            raise InvalidSelection() from None
        scoped = restore_selection.canonical(stage)
        if 'ssh-configuration' not in scoped['categories'] and 'ssh-configuration' not in scoped['items']:
            raise InvalidSelection()
        authenticated = []
        if include_secure:
            if channel is None:
                raise SecureError('secure_bridge_required')
            if proposals is None or not any(row['identity_id'] is not None for row in proposals['items']):
                raise SecureError('ssh_approval_invalid')
            if destinations is not None and destinations['bundle_id'] != source_id:
                raise ExecuteFailed('stale_plan', **freshness('secure_selection', 'secure-ssh-identities'))
            compare_secure(ROOT, stage / 'secure.age', channel, operation_id, event,
                           destinations=destinations, identity_evidence=authenticated)
        elif proposals and any(row['identity_id'] is not None for row in proposals['items']):
            raise SecureError('secure_bridge_required')
        rows = ssh_resolution.review_references(bundle.checked_file(stage / 'generated/ssh/config.snapshot'),
            os.environ['HOME'], proposals=proposals, bundle_id=source_id,
            destinations=destinations, authenticated=authenticated)
        if restore_fingerprint(Path(path)) != source_id:
            raise ExecuteFailed('stale_plan', **freshness('secure_source', 'ssh-configuration'))
        restore_destinations.publish_inventory(operation_id, source_id, rows, name=ssh_resolution.REVIEW)
    return {'status': 'reviewed'}


class RecoveryRequired(Exception):
    pass


class InvalidSelection(Exception):
    pass


class PreviewFailed(Exception):
    def __init__(self, **facts):
        self.facts = facts


class Cancelled(Exception):
    pass


class ExecuteFailed(Exception):
    def __init__(self, code, selected_item_index=None, diagnostic=None, **facts):
        self.facts = facts
        self.code = code
        self.selected_item_index = selected_item_index
        self.diagnostic = diagnostic


def freshness(check, domain='orchestration', delta='changed', evidence='available'):
    return dict(failure_class='freshness', freshness_check=check, domain=domain,
                delta_class=delta, evidence_status=evidence)


def source_failure(error, path):
    # Missing private stage or evidence files cannot establish source absence.
    if error.filename is not None and Path(os.fsdecode(error.filename)) == Path(path):
        return 'bundle_unavailable'
    return 'internal_error'


def emit(sequence, kind, operation_id, data=None):
    if kind in {'result', 'failed', 'cancelled'}:
        evidence = observation_evidence()
        if evidence:
            data = dict(data or {}, **evidence)
        if data and data.get('code') in ('secure_target_changed', 'reference_changed') and 'freshness_check' not in data:
            data = dict(data, **(freshness('secure_target', 'secure-ssh-identities')
                                 if data['code'] == 'secure_target_changed' else freshness('bundle')))
    record = {
        "protocol_version": PROTOCOL_VERSION,
        "operation_id": operation_id,
        "sequence": sequence,
        "type": kind,
    }
    if data is not None:
        record["data"] = data
    print(json.dumps(record, ensure_ascii=True, separators=(",", ":")), flush=True)


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate key")
        result[key] = value
    return result


def request():
    raw = sys.stdin.buffer.read(MAX_REQUEST + 1)
    if not raw or len(raw) > MAX_REQUEST:
        raise ValueError("empty or oversized request")
    value = json.loads(raw.decode("utf-8"), object_pairs_hook=unique_object)
    if not isinstance(value, dict):
        raise ValueError("invalid request shape")
    return value


class RestoreCancellation:
    def __init__(self):
        self.requested = False
        self.deferred = False

    def cancel(self, _signum, _frame):
        self.requested = True
        if not self.deferred:
            raise Cancelled()

    def check(self):
        if self.requested:
            raise Cancelled()

    @contextmanager
    def observing(self):
        # An asynchronous exception between spawn and ownership can strand
        # Preview. Let the observer check after acquiring its tree and finish
        # cleanup before propagating cancellation, even on a launch error.
        self.deferred = True
        try:
            self.check()
            yield
        finally:
            self.deferred = False
            self.check()


@contextmanager
def restore_signals():
    cancellation = RestoreCancellation()

    previous_int = signal.signal(signal.SIGINT, cancellation.cancel)
    previous_term = signal.signal(signal.SIGTERM, cancellation.cancel)
    try:
        yield cancellation
    finally:
        signal.signal(signal.SIGINT, previous_int)
        signal.signal(signal.SIGTERM, previous_term)


INTEGRATION_PACKAGES = ('starship', 'fzf', 'zoxide')
ACTIVATION_IDS = tuple('shell-' + name + '-init:' for name in INTEGRATION_PACKAGES)


def planned_integrations(records):
    return {row['item_id'] for row in records if row['domain'] == 'homebrew-packages' and
            row['item_id'] in INTEGRATION_PACKAGES and row['action'] == 'install' and row['disposition'] == 'planned'}


def restore_prepare(path, disabled_groups, include_secure, selection=None, installer_preparations=None, destinations=None, ssh_approvals=None, shell_script_selection=None):
    with restore_signals() as cancellation, prepared_restore(
            path, disabled_groups, include_secure, selection, installer_preparations,
            cancellation=cancellation, workspace_preview=True, destinations=destinations,
            ssh_approvals=ssh_approvals, shell_script_selection=shell_script_selection) as (summary, _stage, _source, _staged):
        return summary


def valid_comparison(value):
    return (isinstance(value, dict) and set(value) in ({'decision', 'target_state', 'source_fingerprint',
            'prepared_plan_id', 'selection', 'include_secure', 'comparison_operation_id'},
            {'decision', 'target_state', 'source_fingerprint', 'prepared_plan_id', 'selection', 'include_secure', 'comparison_operation_id', 'ssh_resolution'}) and
            ('ssh_resolution' not in value or ssh_resolution.valid_public(value['ssh_resolution'])) and
            value['decision'] in ('all_match', 'import_required', 'conflict') and value['include_secure'] is True and
            all(isinstance(value[key], str) and PREPARED_PLAN_ID.fullmatch(value[key])
                for key in ('source_fingerprint', 'prepared_plan_id')) and
            isinstance(value['comparison_operation_id'], str) and OPERATION_ID.fullmatch(value['comparison_operation_id']) and
            ((value['decision'] == 'conflict' and value['target_state'] is None) or
             (value['decision'] != 'conflict' and isinstance(value['target_state'], str) and PREPARED_PLAN_ID.fullmatch(value['target_state']))))


def secure_restore_compare(operation_id, path, disabled_groups, expected_id, selection, channel, destinations=None, inventory=False, ssh_approvals=None, shell_script_selection=None):
    sequence = 1
    failure_facts = {}
    def event(kind, data=None):
        nonlocal sequence
        sequence += 1
        emit(sequence, kind, operation_id, data)
    try:
        if channel is None:
            raise SecureError('secure_bridge_required')
        with restore_signals() as cancellation, prepared_restore(
                path, disabled_groups, True, selection, cancellation=cancellation, workspace_preview=True,
                destinations=destinations, ssh_approvals=ssh_approvals, shell_script_selection=shell_script_selection) as (plan, stage, source_id, _):
            if not inventory and plan['prepared_plan_id'] != expected_id:
                raise ExecuteFailed('stale_plan', **freshness('prepared_plan_id', delta='unclassified', evidence='unavailable'))
            if any(row['domain'] == 'secure-ssh-identities' and row.get('scope') != 'execution_launch'
                   and row['status'] not in ('satisfied', 'safely_satisfiable') for row in plan['readiness']['conditions']):
                raise SecureError('secure_comparison_unavailable')
            authenticated = []
            control_snapshot = None
            if not inventory and 'ssh_control_directories' in plan['plan_diagnostics']:
                control_snapshot = hashlib.sha256(bundle.checked_file(stage / 'generated/ssh/config.snapshot')).hexdigest()
            compared = compare_secure(ROOT, stage / 'secure.age', channel, operation_id, event,
                                      destinations=destinations, inventory=inventory, identity_evidence=authenticated, control_snapshot=control_snapshot)
            if restore_fingerprint(Path(path)) != source_id:
                raise ExecuteFailed('stale_plan', **freshness('secure_source', 'secure-ssh-identities'))
            if inventory:
                restore_destinations.publish_inventory(operation_id, source_id, compared)
                event('result', {'status': 'authenticated'})
                event('completed', {'status': 'success'})
                return 0
            resolved = None
            if 'ssh_resolution' in plan:
                try:
                    resolved = ssh_plan(stage, approvals=ssh_approvals, bundle_id=source_id, destinations=destinations, authenticated=authenticated)
                except (ssh_resolution.merge.Refused, OSError):
                    pass
            dependencies = ((ssh_resolution.dependencies.projection(resolved['dependencies']), resolved['dependency_digest'])
                            if resolved else ssh_dependencies(stage, plan['selection'], authenticated=authenticated, destinations=destinations))
            if restore_fingerprint(Path(path)) != source_id:
                raise ExecuteFailed('stale_plan', **freshness('secure_source', 'ssh-configuration'))
            if dependencies is not None:
                # Aggregate dependency evidence remains separate from configuration
                # semantic conformity; sensitive relations stay private.
                event('ssh_identity_dependencies', dependencies[0])
            result = dict(compared, source_fingerprint=plan['plan_diagnostics']['bundle'],
                          # prepared_restore already expanded/validated this exact
                          # request and bound its canonical scope to expected_id.
                          # Keep the compact representation in the Execute receipt.
                          prepared_plan_id=expected_id, selection=selection if selection is not None else plan['selection'], include_secure=True,
                          comparison_operation_id=operation_id)
            if 'ssh_resolution' in plan:
                result['ssh_resolution'] = ssh_resolution.public(resolved) if resolved else ssh_resolution.blocked()
            if 'ssh_host_presentation' in plan:
                raw = bundle.checked_file(stage / 'generated/ssh/config.snapshot')
                detail = ssh_hosts.observe(raw, os.environ['HOME'])
                if detail is None or detail['observation_id'] != plan['ssh_host_presentation']['observation_id']:
                    raise ExecuteFailed('stale_plan', **freshness('ssh_dependencies', 'ssh-configuration'))
                current = dict(plan, readiness=dict(plan['readiness'],
                    ready=plan['readiness']['ready'] and compared['decision'] != 'conflict'))
                if 'ssh_resolution' in result:
                    current['ssh_resolution'] = result['ssh_resolution']
                detail = ssh_hosts.preview(detail, current, raw)
                if detail is not None:
                    result['ssh_host_presentation'] = detail
            event('result', result)
            event('completed', {'status': 'success'})
            return 0
    except (SecureError, ExecuteFailed) as exc:
        code = exc.code
        if isinstance(exc, ExecuteFailed):
            failure_facts = exc.facts
    except Cancelled:
        code = 'secure_cancelled'
    except RecoveryRequired:
        code = 'recovery_required'
    except InvalidSelection:
        code = 'invalid_selection'
    except PreviewFailed as exc:
        code = 'secure_comparison_failed'
        failure_facts = exc.facts
    except (bundle.Invalid, bundle.Unsupported, OSError, ValueError, TypeError, KeyError, tarfile.TarError):
        code = 'secure_comparison_failed'
    finally:
        if channel is not None:
            channel.close()
    event('cancelled' if code == 'secure_cancelled' else 'failed',
          {'code': code, 'publication_occurred': False, 'target_mutation_may_have_started': False, **failure_facts})
    return 130 if code == 'secure_cancelled' else 2


@timed("bundle.fingerprint")
def restore_fingerprint(path):
    return bundle.archive_read(path)


@timed("bundle.unpack")
def restore_unpack(*args, **kwargs):
    return bundle.unpack(*args, **kwargs)


def assisted_only(selection, include_secure):
    # A collected predecessor cannot supply automatic work or installation consent.
    return not include_secure and not selection['categories'] and set(selection['items']) == {'app-store'}


class SecureSelectionChanged(ExecuteFailed):
    """The selected private control belongs to another Bundle."""


def bound_selection(domain, reader, *args):
    try:
        return reader(*args)
    except SecureError as exc:
        # Keep the domain validator authoritative, including its non-stale refusals.
        if exc.code != 'stale_plan':
            raise
        raise SecureSelectionChanged(exc.code, **freshness('secure_selection', domain)) from None


@contextmanager
def prepared_restore(path, disabled_groups, include_secure, selection=None, installer_preparations=None, *, cancellation, workspace_preview=False, destinations=None, ssh_approvals=None, shell_script_selection=None):
    if bundle.RECOVERY.exists() or bundle.RECOVERY.is_symlink():
        raise RecoveryRequired()
    input_path = Path(path)
    source_info = input_path.lstat()
    if not stat.S_ISREG(source_info.st_mode) or source_info.st_size > bundle.MAX_ARCHIVE:
        raise bundle.Invalid("unsafe or oversized Bundle input")
    # unpack performs authoritative archive/path/Blueprint validation. Bind that
    # read to the source identity instead of validating the same archive twice.
    source_identity = restore_fingerprint(input_path)
    destination_state = (bound_selection('secure-ssh-identities', restore_destinations.preparation,
                                         destinations, source_identity) if destinations else None)
    with tempfile.TemporaryDirectory(prefix="mbt-bundle-", dir=os.environ.get("TMPDIR") or "/tmp") as temporary:
        private = Path(temporary).resolve()
        operation_reason, observed_owner = external_state.inspect(include_completed_owner=True)
        operation_binding = observed_owner if operation_reason != 'clear' else None
        cask_binding = homebrew_lifecycle.resource_binding()
        stage = private / "stage"
        stage.mkdir(mode=0o700)
        # Lazy imports during unpack can consume a signal handler's exception.
        # Keep the request independent of exception propagation.
        try:
            restore_unpack(input_path, stage, os.environ["HOME"], workspace_preview=workspace_preview)
        finally:
            cancellation.check()
        if restore_fingerprint(input_path) != source_identity:
            raise ExecuteFailed('bundle_invalid', **freshness('bundle'))
        if include_secure and not (stage / "secure.age").is_file():
            raise InvalidSelection()
        try:
            restore_selection.narrow(stage, selection, disabled_groups)
        except restore_selection.InvalidSelection:
            raise InvalidSelection() from None
        bundle.narrow(stage, disabled_groups, workspace_preview=workspace_preview)
        if shell_script_selection is not None:
            shell_path = stage / 'generated/shell/zshrc.snapshot'
            typed = (bundle.typed_shell_load(shell_path)
                     if 'shell-zsh' in restore_selection.canonical(stage)['items'] else None)
            if typed is not None and set(shell_script_selection) != {
                    row['id'].removeprefix('shell-script:') for row in typed._value['items'] if row['kind'] == 'script'}:
                raise InvalidSelection()
            shell = (bundle.shell_load(shell_path)
                     if 'shell-zsh' in restore_selection.canonical(stage)['items'] else None)
            candidates = (bundle.shell_contract().recovery_contract().selection_candidates(
                          bundle.shell_functions_contract().state.script_value(typed))
                          if typed is not None and any(row['kind'] == 'script' for row in typed._value['items']) else
                          bundle.shell_contract().recovery_contract().selection_candidates(shell)
                          if shell is not None and shell['version'] in (3, 4, 5) else [])
            if not set(shell_script_selection) <= {row['id'] for row in candidates}:
                raise InvalidSelection()
            if shell is not None and shell['version'] in (3, 4, 5):
                recovery = bundle.shell_contract().recovery_contract()
                shell['scripts'] = [row for row in shell['scripts'] if recovery.script_id(row['path']) in shell_script_selection]
                recovery.save(shell_path, shell)
        topology_preview = None
        git_ssh_evidence = None
        topology_files = None
        preview_blueprint = stage / 'blueprint.conf'
        if bundle.workspace_extension_present(restore_selection.staged_files(stage)):
            files = restore_selection.staged_files(stage)
            bundle.validate_workspace(files, home=os.environ['HOME'])
            sys.path.insert(0, str(ROOT / 'modules/bootstrap/workspace'))
            from topology_preview import inspect as inspect_topology
            topology_files = files
            preview_blueprint = private / 'preview.blueprint'
        requested_selection = restore_selection.canonical(stage)
        packages = {name for name in INTEGRATION_PACKAGES if restore_selection.identity('homebrew-packages', name)
                    in requested_selection['items'].get('homebrew-packages', ())}
        shell_value = None
        shell_evidence = None
        function_value = None
        typed_plan = None
        if 'shell-zsh' in requested_selection['items']:
            function_value = bundle.typed_shell_load(stage / 'generated/shell/zshrc.snapshot')
            if function_value is not None:
                typed_plan = bundle.shell_functions_contract().plan(function_value, os.environ['HOME'], packages=packages)
                shell_evidence = typed_plan.evidence
            shell_value = bundle.shell_load(stage / 'generated/shell/zshrc.snapshot')
            if shell_value is not None and shell_value['version'] in (2, 3, 4, 5):
                shell_evidence = bundle.shell_contract().evidence(shell_value, os.environ['HOME'])
        ssh_evidence = (ssh_observation()
                        if 'ssh-configuration' in requested_selection['categories'] or
                        'ssh-configuration' in requested_selection['items'] else None)
        resolved = None
        if ssh_evidence is not None:
            snapshot_file = stage / 'generated/ssh/config.snapshot'
            original = bundle.checked_file(snapshot_file)
            source_version, _, _, source_profiles = ssh_resolution.config.snapshot(original)
            if source_version in (2, 3, 4, 5) and source_profiles:
                bundle.write_file(private / 'ssh-original.snapshot', original)
                effective = bound_selection('ssh-configuration', ssh_resolution.effective,
                                            original, ssh_approvals, source_identity)
                if effective != original:
                    snapshot_file.write_bytes(effective)
                cause = 'unresolved'
                try:
                    resolved = ssh_plan(stage, approvals=ssh_approvals, bundle_id=source_identity,
                                        destinations=destinations, pending_secure=include_secure)
                except (ssh_resolution.merge.Refused, OSError) as exc:
                    cause = str(exc) if str(exc) in ('jump_dependency', 'include_managed', 'control_path_unavailable') else 'unresolved'
                if resolved is None:
                    bundle.write_file(private / ssh_resolution.EVIDENCE, json.dumps(
                        dict(version=1, blocked=True, reason=cause)).encode())
                else:
                    context = ssh_resolution.execution_context(original, resolved, approvals=ssh_approvals,
                        bundle_id=source_identity, destinations=destinations, preview=True)
                    ssh_resolution.write_context(private, original, context, existing_original=True)
            elif ssh_approvals is not None:
                raise SecureError('ssh_approval_invalid')
        elif ssh_approvals is not None:
            raise SecureError('ssh_approval_invalid')
        duplicates = bundle.deduplicate_applications(stage)
        stage_identity = bundle.fingerprint(stage)
        preparation_context = pkg_preparation.context(source_identity, stage_identity)
        if installer_preparations:
            from homebrew_cask import prepare_packages, Unsafe, PreparationFailure
            sections, _ = bundle.parse_blueprint(bundle.checked_file(stage / "blueprint.conf"))
            scoped = {pkg_preparation.CONTEXT: preparation_context,
                      'BLUEPRINT_GENERATED_DIR': str(stage / 'generated')}
            previous = {name: os.environ.get(name) for name in scoped}
            os.environ.update(scoped)
            try:
                prepare_packages(sections['homebrew-casks'], installer_preparations)
            except PreparationFailure as exc:
                raise ExecuteFailed('pkg_preparation_failed', diagnostic=exc.preparation_diagnostic) from None
            except (Unsafe, OSError, ValueError, subprocess.SubprocessError):
                raise ExecuteFailed('pkg_preparation_failed') from None
            finally:
                for name, value in previous.items():
                    if value is None:
                        os.environ.pop(name, None)
                    else:
                        os.environ[name] = value
            if restore_fingerprint(input_path) != source_identity:
                raise ExecuteFailed('stale_plan', **freshness('bundle'))
        if topology_files is not None:
            topology_files = restore_selection.staged_files(stage)
            bundle.write_file(preview_blueprint, bundle.capture_preview(stage, os.environ['HOME'], topology_folders=True, typed_runtime=True))
        summary_file = private / "preview.summary"
        descriptor = os.open(summary_file, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        os.close(descriptor)
        plan_file = private / "preview.plan"
        plan_file.touch(mode=0o600)
        environment = dict(os.environ, MACSEED_PKG_PREPARATION_CONTEXT=preparation_context, BLUEPRINT_FILE=str(preview_blueprint),
                           BLUEPRINT_GENERATED_DIR=str(stage / "generated"),
                           BUNDLE_RESTORE_PREVIEW="true", MACSEED_PERFORMANCE_SCOPE="preview", PREVIEW_SUMMARY_FILE=str(summary_file),
                           MACSEED_APPLICATION_EXECUTION="true", PREVIEW_PLAN_FILE=str(plan_file), MACSEED_ITEM_STATE_DIR=str(private))
        environment['MACSEED_VSCODE_PREVIEW_EVIDENCE'] = str(private / 'settings.evidence')
        environment['MACSEED_GIT_PREVIEW_EVIDENCE'] = str(private / 'git.evidence')
        environment['MACSEED_PREVIEW_INTEGRATION_PACKAGES'] = ' '.join(sorted(packages))
        try:
            with cancellation.observing():
                preview_status = bounded_read(["./bootstrap.sh", "--dry-run"], PHASE_SECONDS,
                                              cwd=ROOT, env=environment, progress=cancellation.check).returncode
        except ObservationError:
            raise PreviewFailed() from None
        if bundle.RECOVERY.exists() or bundle.RECOVERY.is_symlink():
            raise RecoveryRequired()
        if preview_status not in (0, 1, 2):
            raise PreviewFailed()
        if bundle.fingerprint(stage) != stage_identity:
            raise ExecuteFailed('preview_failed', **freshness('configuration'))
        if restore_fingerprint(input_path) != source_identity:
            raise ExecuteFailed('bundle_invalid', **freshness('bundle'))
        modules = []
        for line in summary_file.read_text().splitlines():
            fields = line.split("\t")
            if len(fields) != 3 or fields[1] not in ("0", "1", "2") or fields[2] not in ("true", "false"):
                raise PreviewFailed()
            modules.append({"module": fields[0], "status": {"0": "success", "1": "warning", "2": "error"}[fields[1]],
                            "planned": fields[2] == "true"})
        if preview_status == 2 and not any(item["status"] == "error" for item in modules):
            raise PreviewFailed()
        if not modules or any(item["status"] == "error" and not item["module"].startswith("preview_")
                              for item in modules):
            raise PreviewFailed()
        sections, categories = bundle.parse_blueprint((stage / "blueprint.conf").read_bytes())
        if topology_files is not None:
            try:
                topology_preview = inspect_topology(topology_files, os.environ['HOME'], bounded_read)
                git_ssh_evidence = git_ssh.assess(topology_files, os.environ['HOME'], topology_preview['plan'],
                    pending_secure=include_secure, destinations=destinations,
                    approved_paths=[row['reference'] for row in (ssh_approvals or {}).get('items', [])])
                git_ssh.project(topology_preview['plan'], git_ssh_evidence)
            except ObservationError:
                raise PreviewFailed() from None
        workspace_clone = git_ssh.clone_requirement(topology_preview['plan'], git_ssh_evidence) if topology_preview else False
        requirements = prepared_requirements(stage, include_secure, preparation_context, blueprint=preview_blueprint,
                                            workspace_clone=workspace_clone)
        # Per-domain readiness may emit no rows for an entirely local selection.
        # Only bounded decision codes leave the private resource journal.
        resource_state, resource_reason = homebrew_lifecycle.inspect_lifecycle()
        if cask_binding is not None or resource_reason == 'resource_record_missing':
            requirements['cask_resource_reconciliation'] = dict(state=resource_state, reason=resource_reason)
        if (resource_state != 'clear' and (resource_state, resource_reason) not in homebrew_lifecycle.FRESH_CASK
                and not any(row['code'] == 'privileged_lifecycle_unknown' for row in requirements['conditions'])):
            requirements['conditions'].append(dict(domain='homebrew-casks', code='privileged_lifecycle_unknown',
                                                   status='external_action_required', scope='operation'))
        if operation_reason != 'clear':
            requirements['operation_recovery'] = dict(reason=operation_reason,
                eligible=operation_binding is not None and not assisted_only(requested_selection, include_secure))
        blocked_reason = (operation_reason if operation_reason != 'clear' and operation_binding is None else
                          resource_reason if resource_state != 'clear' and (resource_state, resource_reason)
                          not in homebrew_lifecycle.FRESH_CASK else None)
        blocked_reason = blocked_reason or retained_tool_reason()
        if operation_binding is not None or blocked_reason:
            requirements['recovery_reason'] = blocked_reason or operation_reason
        if blocked_reason:
            blockers = [row for row in requirements['conditions'] if row['code'] == 'privileged_lifecycle_unknown']
            if not blockers:
                blockers = [dict(domain='Rebuild', code='privileged_lifecycle_unknown',
                                 status='external_action_required', scope='operation')]
                requirements['conditions'].extend(blockers)
            for row in blockers:
                row['recovery_reason'] = blocked_reason
        records = []
        domains = set(bundle.SELECTABLE_ITEMS) | set(bundle.CATEGORIES) | {"secure-ssh-identities"}
        for line in plan_file.read_text().splitlines():
            fields = line.split("\t")
            if len(fields) not in (5, 6) or fields[0] not in domains:
                raise PreviewFailed()
            domain, item, action, disposition, reason = fields[:5]
            capability = {}
            if len(fields) == 6:
                capability = json.loads(fields[5])
                if domain != 'homebrew-casks' or not isinstance(capability, dict):
                    raise PreviewFailed()
                keys = set(capability)
                if keys - {'qualification_id', 'authorization_required', 'diagnostic', 'installer_preparation_id'}:
                    raise PreviewFailed()
                if disposition == 'planned' and not {'qualification_id', 'authorization_required'} <= keys:
                    raise PreviewFailed()
                if keys & {'qualification_id', 'authorization_required'}:
                    if (not {'qualification_id', 'authorization_required'} <= keys or
                            not PREPARED_PLAN_ID.fullmatch(str(capability['qualification_id'])) or
                            type(capability['authorization_required']) is not bool):
                        raise PreviewFailed()
                if 'diagnostic' in keys and not diagnostic_valid(capability['diagnostic']):
                    raise PreviewFailed()
                if 'installer_preparation_id' in keys and (
                        not PREPARED_PLAN_ID.fullmatch(str(capability['installer_preparation_id'])) or
                        disposition != 'blocked' or reason != 'cask_execution_requirements_unsupported' or
                        capability.get('diagnostic') != {'primitive': 'pkgutil', 'condition': 'preparation_required'}):
                    raise PreviewFailed()
            # Production inspection follows config section order, which need not
            # match Blueprint order. Correlate by section identity before exposing
            # the existing private numeric Protocol handle.
            if domain == "git-repositories":
                if item not in sections[domain]:
                    raise PreviewFailed()
                item = str(sections[domain].index(item) + 1)
            if action not in {"none", "inspect", "install", "reinstall", "create_directory", "replace_with_backup",
                              "set_preference", "restart_process", "set_setting", "create", "clone", "switch_branch"} or disposition not in {
                              "satisfied", "planned", "blocked", "conflict", "warning", "unknown", "information"}:
                raise PreviewFailed()
            if disposition == 'information' and (domain, item, action, reason) != (
                    'shell-zsh', 'scope', 'none', 'shell_activation_unknown'):
                raise PreviewFailed()
            records.append({"domain": domain, "item_id": item, "action": action,
                            "disposition": disposition, "reason": None if reason == "none" else reason,
                            **capability})
        if topology_preview is not None:
            records.extend(topology_preview['plan'])
            modules.append({'module': 'preview_workspace_topology',
                            'status': 'warning' if any(row['disposition'] not in ('satisfied', 'planned')
                                                       for row in topology_preview['plan']) else 'success',
                            'planned': any(row['disposition'] == 'planned' for row in topology_preview['plan'])})
        # Selected inventory is read by the existing validated Bundle parser.
        # Fill unobservable items, never invent an Apply decision from missing inspection.
        for domain in bundle.SELECTABLE_ITEMS:
            items = sections.get(domain, [])
            for index, item in enumerate(items, 1):
                identity = str(index) if domain == "git-repositories" else item
                if any(row["domain"] == domain and row["item_id"] == identity for row in records):
                    continue
                records.append({"domain": domain, "item_id": identity, "action": "inspect",
                                "disposition": "unknown", "reason": "inspection_unavailable"})
        for domain, enabled in categories.items():
            if enabled and (domain != "git-configuration" or sections[domain]) and not any(row["domain"] == domain for row in records):
                records.append({"domain": domain, "item_id": "scope", "action": "inspect",
                                "disposition": "unknown", "reason": "inspection_unavailable"})
        if include_secure:
            records.append({"domain": "secure-ssh-identities", "item_id": "encrypted_identity_set",
                            "action": "validate_and_import", "disposition": "pending_unlock",
                            "reason": "secure_unlock_required"})
        for row in records:
            if row["domain"] == "git-repositories":
                label = sections["git-repositories"][int(row["item_id"]) - 1]
                if re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_. -]{0,127}", label, re.ASCII):
                    row.setdefault("display_name", label)
        shell_path = stage / 'generated/shell/zshrc.snapshot'
        if categories['shell-zsh'] and shell_path.is_file():
            aliases = bundle.shell_load(shell_path)
            if function_value is not None:
                labels = {row['id']: ('Prompt configuration' if row['kind'] == 'starship-config' else
                          'Initialize ' + row['key'] if row['id'].startswith(ACTIVATION_IDS) else row['key'])
                          for row in function_value._value['items']}
                for row in records:
                    if row['domain'] == 'shell-zsh' and row['item_id'] in labels:
                        row['display_name'] = labels[row['item_id']]
            if aliases is not None:
                labels = {bundle.shell_contract().identity(row['name']): row['name'] for row in aliases['aliases']}
                if aliases['version'] in (4, 5):
                    labels.update((bundle.shell_contract().recovery_contract().file_identity(row['path']), row['path']) for row in aliases['scripts'])
                for row in records:
                    if row['domain'] == 'shell-zsh' and row['item_id'] in labels:
                        row['display_name'] = labels[row['item_id']]
        # A terminal item-local Preview decision takes precedence over a later
        # inspection prerequisite for that same item. Keep unrelated/global gates.
        for condition in requirements['conditions']:
            index = condition.get('selected_item_index')
            if condition['domain'] != 'homebrew-casks' or index is None:
                continue
            identity = sections['homebrew-casks'][index - 1]
            primary = next((row for row in records if row['domain'] == 'homebrew-casks'
                            and row['item_id'] == identity and row['disposition'] == 'blocked'
                            and row['reason'] in {'cask_execution_requirements_unsupported', 'cask_target_conflict', 'cask_rosetta_required'}), None)
            if primary is not None:
                condition.update(code=primary['reason'],
                                 status='external_action_required' if primary['reason'] == 'cask_rosetta_required' else 'unsupported',
                                 scope='item', compatibility='item_unsupported')
                if primary.get('diagnostic'):
                    condition['diagnostic'] = primary['diagnostic']
        requirements['ready'] = all(condition['status'] in ('satisfied', 'safely_satisfiable')
                                    or condition.get('scope') in ('item', 'execution_launch')
                                    for condition in requirements['conditions'])
        # Correlate bounded provider context to the same selected item and reason.
        for condition in requirements['conditions']:
            index = condition.get('selected_item_index')
            if index is None:
                continue
            identity = sections[condition['domain']][index - 1]
            row = next((row for row in records if row['domain'] == condition['domain']
                        and row['item_id'] == identity and row['reason'] == condition['code']), None)
            if row and row.get('diagnostic'):
                condition['diagnostic'] = row['diagnostic']
        # Attach typed readiness reasons to dependent actions without changing Preview decisions.
        for condition in requirements["conditions"]:
            if condition["status"] in ("external_action_required", "unsupported"):
                for row in records:
                    selected_index = condition.get("selected_item_index")
                    if selected_index is not None and row["item_id"] != sections[condition["domain"]][selected_index - 1]:
                        continue
                    if row["domain"] == condition["domain"] and row["disposition"] in ("planned", "unknown", "blocked"):
                        if (condition['domain'] == 'ssh-configuration' and condition['code'] == 'ssh_configuration_not_ready'
                                and row['disposition'] == 'blocked' and row['reason'] == 'prerequisite_unmet'):
                            continue  # Keep the specific Preview finding alongside the operation-wide gate.
                        if row['reason'] != condition['code']:
                            # Context belongs to its original reason, not a later
                            # readiness failure observed for the same application.
                            row.pop('diagnostic', None)
                        if condition.get('diagnostic'):
                            row['diagnostic'] = condition['diagnostic']
                        row["disposition"] = "blocked"
                        row["reason"] = condition["code"]
        # Keep unsupported Screenshot location selected and visible. There is no
        # category-level Execute skip contract, so the operation stays blocked.
        unsupported_screenshot = next((row['reason'] for row in records
            if row['domain'] == 'macos-screenshots' and row['reason'] in {
                'screenshots_location_unsupported', 'screenshots_non_file_target'}), None)
        if unsupported_screenshot:
            requirements['ready'] = False
            requirements['conditions'].append({'domain': 'macos-screenshots',
                'code': unsupported_screenshot, 'status': 'unsupported', 'scope': 'operation'})
        module_domains = {"preview_brew_packages": "homebrew-packages", "preview_brew_casks": "homebrew-casks",
                          "preview_appstore_apps": "app-store", "preview_vscode_extensions": "vscode-extensions",
                          "preview_git_configuration": "git-configuration", "preview_vscode_settings": "vscode-settings",
                          "preview_zsh": "shell-zsh", "preview_ssh_configuration": "ssh-configuration",
                          "preview_workspace_folders": "workspace-folders", "preview_workspace_repositories": "git-repositories",
                          "preview_macos_settings": "macOS Settings", "preview_workspace_topology": "Workspace"}
        for module in modules:
            if module["status"] == "error":
                domain = module_domains[module["module"]]
                if not any(row["disposition"] == "blocked" for row in records) and requirements["ready"]:
                    raise PreviewFailed()
                requirements["ready"] = False
                requirements["conditions"].append({"domain": domain,
                    "code": "preview_observation_failed", "status": "external_action_required"})
        summary = {
            "selected_groups": [name for name, members in bundle.GROUPS.items()
                                if any(categories.get(member, False) or sections.get(member) for member in members)],
            "selected_categories": sorted(domain for domain, enabled in categories.items() if enabled),
            "selected_item_counts": {domain: len(sections[domain]) for domain in bundle.SELECTABLE_ITEMS if domain in sections},
            "include_secure": include_secure,
            "secure_restore_status": "selected_pending" if include_secure else "not_selected",
            "modules": modules,
            # Module warnings with no explanatory item remain visible separately
            # from item counts. Assisted App Store warnings have their own rows.
            "scope_warnings": sorted({module_domains.get(item["module"], "preview")
                for item in modules if item["status"] == "warning" and not any(
                    (row["domain"] == module_domains.get(item["module"]) or
                     (module_domains.get(item["module"]) == "macOS Settings" and row["domain"].startswith("macos-")) or
                     (item["module"] == "preview_workspace_topology" and row["domain"] in
                      ("git-repositories", "workspace-folders", "vscode-workspaces")))
                    and row["disposition"] not in ("planned", "satisfied") for row in records)}),
            "plan": records,
            "readiness": requirements,
            "has_planned_changes": any(item["planned"] for item in modules) or include_secure,
            "has_executable_changes": any(row["disposition"] == "planned" for row in records) or include_secure,
            "warning_count": sum(item["status"] == "warning" for item in modules),
            "error_count": sum(item["status"] == "error" for item in modules),
            "preview_detail_level": "selected_requirements",
        }
        if shell_value is not None and shell_value['version'] in (3, 4, 5):
            recovery = bundle.shell_contract().recovery_contract()
            # Bind native per-file consent to the same validated payload used by
            # this plan, including matching files that need no publication.
            summary['shell_script_candidates'] = recovery.selection_candidates(shell_value)
            scripts = recovery.restore_scripts(shell_value, os.environ['HOME'])
            if scripts:
                summary['shell_scripts'] = scripts
            if shell_value['version'] == 5:
                # The v5 publisher omits rejected groups and independently
                # qualifies each saved file. Bind that skip decision to the
                # prepared plan; clients must not infer it from generic warnings.
                summary['shell_skipped_items'] = sorted(row['item_id'] for row in records
                    if row['domain'] == 'shell-zsh' and row['action'] == 'none'
                    and row['item_id'].startswith(('shell-alias:', 'shell-script:'))
                    and row['disposition'] in ('blocked', 'conflict', 'unknown'))
        if shell_script_selection is not None:
            summary['shell_script_selection'] = sorted(shell_script_selection)
        if function_value is not None and packages - planned_integrations(records):
            # A selected formula may already match or be blocked. Only a preceding
            # install action can supply a missing provider in this operation.
            contract = bundle.shell_functions_contract()
            if contract.plan(function_value, os.environ['HOME'], packages=packages).evidence != shell_evidence:
                raise PreviewFailed(**freshness('shell_observation', 'shell-zsh'))
            packages &= planned_integrations(records)
            typed_plan = contract.plan(function_value, os.environ['HOME'], packages=packages)
            shell_evidence = typed_plan.evidence
        if function_value is not None:
            contract = bundle.shell_functions_contract()
            scripts = contract.state.script_value(function_value)
            if typed_plan.skipped:
                blocked = {row['item_id'] for row in records if row['domain'] == 'shell-zsh' and row['action'] == 'none'
                           and row['disposition'] in ('blocked', 'conflict', 'unknown')}
                if not typed_plan.skipped.issubset(blocked):
                    raise ValueError('shell_observation_changed')
                summary['shell_skipped_items'] = sorted(typed_plan.skipped)
            if scripts is not None:
                summary['shell_script_candidates'] = contract.state.legacy().selection_candidates(scripts)
                required_scripts = [dict(id=r['id'].removeprefix('shell-script:'), path=r['key'])
                    for r, status, policy in typed_plan.rows if r['kind'] == 'script' and status == 'missing' and policy == 'create']
                if required_scripts:
                    summary['shell_scripts'] = required_scripts
            summary['shell_functions'] = dict(version=1, predicate='function_definition',
                activation='unknown', dependencies='unknown', execution_tested=False)
        if 'ssh-configuration' in requested_selection['items']:
            summary['selected_item_counts']['ssh-configuration'] = len(requested_selection['items']['ssh-configuration'])
        if 'shell-zsh' in requested_selection['items']:
            summary['selected_item_counts']['shell-zsh'] = len(requested_selection['items']['shell-zsh'])
        if not requirements['ready'] or summary['error_count']:
            for row in records:
                if row['domain'] == 'shell-zsh' and row['item_id'].startswith(('shell-alias:', 'shell-script:', 'shell-function:', 'shell-variable:', 'shell-path-operation:', 'shell-initializer:', *ACTIVATION_IDS, 'shell-starship-config:', 'shell-setting:')) and row['disposition'] == 'planned':
                    row.update(action='none', disposition='blocked', reason='prerequisite_unmet')
            summary['has_executable_changes'] = any(row['disposition'] == 'planned' for row in records) or include_secure
        activation_ids = [r['item_id'] for r in records if r['domain'] == 'shell-zsh' and
                          r['item_id'].startswith(ACTIVATION_IDS) and r['disposition'] == 'planned']
        if activation_ids:
            summary['starship_activation_ids'] = activation_ids
        dependencies = ((ssh_resolution.dependencies.projection(resolved['dependencies']), resolved['dependency_digest'])
                        if resolved else ssh_dependencies(stage, requested_selection))
        if (private / 'ssh-original.snapshot').exists():
            summary['ssh_resolution'] = ssh_resolution.public(resolved) if resolved else ssh_resolution.blocked()
        if dependencies is not None:
            summary['ssh_identity_dependencies'] = dependencies[0]
        # Diagnostic tool provenance is not an exact-version plan requirement.
        # Conditions and normalized planning decisions remain identity-bound.
        identity_summary = dict(summary)
        identity_summary['readiness'] = {key: value for key, value in requirements.items()
                                        if key != 'external_tools'}
        identity = {"bundle": source_identity, "stage": stage_identity,
                    "disabled_groups": sorted(disabled_groups), "summary": identity_summary}
        if external_state.inspect(include_completed_owner=True) != (operation_reason, observed_owner):
            raise PreviewFailed(**freshness('recovery'))
        if operation_reason == 'clear' and observed_owner is not None:
            # Local to this recomputation. A previous successful no-op must
            # not invalidate a client's otherwise unchanged prepared ID.
            bundle.write_file(private / 'completed-owner', observed_owner.encode('ascii'))
        if operation_binding is not None:
            identity['operation_predecessor'] = operation_binding
            bundle.write_file(private / 'operation-predecessor', operation_binding.encode())
        if homebrew_lifecycle.resource_binding() != cask_binding:
            raise PreviewFailed(**freshness('recovery', 'homebrew-casks'))
        if cask_binding is not None:
            identity['cask_predecessor'] = cask_binding
            bundle.write_file(private / 'cask-predecessor', cask_binding.encode())
        settings_evidence = private / 'settings.evidence'
        if settings_evidence.exists():
            token = bundle.checked_file(settings_evidence, 66).decode('ascii')
            if not re.fullmatch('[1-5]:[a-f0-9]{64}', token):
                raise PreviewFailed()
            identity['settings_observation'] = token
        git_evidence = private / 'git.evidence'
        if git_evidence.exists():
            fingerprint = bundle.checked_file(git_evidence, 64).decode('ascii')
            if not PREPARED_PLAN_ID.fullmatch(fingerprint):
                raise PreviewFailed()
            identity['git_observation'] = fingerprint
        if dependencies is not None:
            identity['ssh_identity_dependencies'] = dependencies[1]
        if ssh_approvals is not None:
            identity['ssh_approvals'] = restore_destinations.digest(ssh_approvals)
        if destinations is not None:
            if restore_destinations.preparation(destinations, source_identity) != destination_state:
                raise SecureError('secure_target_changed')
            identity['secure_destinations'] = destination_state
        if ssh_evidence is not None:
            if ssh_observation() != ssh_evidence:
                raise ExecuteFailed('preview_failed', **freshness('ssh_dependencies', 'ssh-configuration'))
            identity['ssh_observation'] = ssh_evidence
            if resolved and resolved['controls']:
                identity['ssh_control_directories'] = resolved['controls']
        if shell_evidence is not None:
            current_shell_evidence = (bundle.shell_functions_contract().plan(function_value, os.environ['HOME'], packages=packages).evidence
                if function_value is not None else bundle.shell_contract().evidence(shell_value, os.environ['HOME']))
            if current_shell_evidence != shell_evidence:
                raise PreviewFailed(**freshness('shell_observation', 'shell-zsh'))
            identity['shell_observation'] = shell_evidence
        if topology_preview is not None:
            identity['workspace_observation'] = topology_preview['fingerprint']
            if git_ssh_evidence['rules']:
                identity['git_ssh_observation'] = git_ssh_evidence['fingerprint']
        if duplicates:
            identity["requested_selection"] = requested_selection
            identity["application_duplicates"] = duplicates
        if selection is not None:
            summary['selection'] = restore_selection.canonical(stage)
        summary["prepared_plan_id"] = hashlib.sha256(json.dumps(identity, sort_keys=True,
                                         separators=(",", ":")).encode()).hexdigest()
        # Optional, privacy-bounded diagnostic fingerprints. Not part of plan identity.
        # A client can compare these to rejected Execute evidence without sending a baseline.
        components = {"bundle": source_identity, "stage": stage_identity,
                      "selection": restore_selection.canonical(stage),
                      "parameters": {"disabled_groups": sorted(disabled_groups), "include_secure": include_secure},
                      "plan": identity_summary["plan"], "readiness": identity_summary["readiness"],
                      "modules": identity_summary["modules"]}
        # Restrict optional comparisons to measured inputs already bound into
        # this plan. A missing input must not produce a synthetic fingerprint.
        for key in ('ssh_observation', 'ssh_control_directories', 'workspace_observation', 'git_ssh_observation',
                    'shell_observation', 'settings_observation', 'git_observation', 'operation_predecessor',
                    'cask_predecessor', 'ssh_identity_dependencies', 'ssh_approvals', 'secure_destinations'):
            if key in identity:
                components[key] = identity[key]
        summary["plan_diagnostics"] = {key: hashlib.sha256(json.dumps(value, sort_keys=True,
            separators=(",", ":")).encode()).hexdigest() for key, value in components.items()}
        # This identifies observed inputs and this module summary, never authorizes Apply.
        # Future Execute must rebuild and revalidate Preview before mutation.
        # Additive public fields after legacy identity calculation preserve old IDs.
        if include_secure:
            custom = {row['directory'] is not None and row['directory'] != os.path.join(os.environ['HOME'], '.ssh')
                      for row in restore_destinations.selected_items(destinations)} if destinations else {False}
            summary['secure_destination_scope'] = 'mixed' if len(custom) == 2 else 'custom' if True in custom else 'default'
        summary['selection'] = requested_selection
        if duplicates:
            summary['effective_selection'] = restore_selection.canonical(stage)
            summary['application_duplicates'] = [
                {'app_store_item_id': restore_selection.identity('app-store', app_id),
                 'cask_item_id': restore_selection.identity('homebrew-casks', token)}
                for app_id, token in sorted(duplicates.items())]
        restore_selection.correlate(summary['plan'], stage)
        if ssh_evidence is not None:
            raw = bundle.checked_file(stage / 'generated/ssh/config.snapshot')
            detail = ssh_hosts.observe(raw, os.environ['HOME'])
            if ssh_observation() != ssh_evidence:
                raise ExecuteFailed('preview_failed', **freshness('ssh_dependencies', 'ssh-configuration'))
            if detail is not None and detail['observation_id'] == ssh_evidence:
                detail = ssh_hosts.preview(detail, summary, raw)
                if detail is not None:
                    summary['ssh_host_presentation'] = detail
        if shell_evidence is not None:
            bundle.write_file(private / 'shell-observation', shell_evidence.encode())
        cancellation.check()
        yield summary, stage, source_identity, stage_identity


READINESS_CODES = {
    "ready", "authorization_required", "unsupported_interactive_operation",
    "vscode_cli_required", "vscode_cli_unavailable", "vscode_cli_ambiguous",
    "git_required", "git_unavailable", "repository_target_conflict",
    "ssh_configuration_not_ready", "ssh_configuration_observation_failed",
    "mas_required", "mas_unavailable", "age_required", "age_unavailable",
    "homebrew_installation_requires_interaction", "homebrew_unavailable",
    "homebrew_capability_unavailable", "homebrew_metadata_incompatible",
    "cask_launchctl_observation_failed",
    "privileged_lifecycle_unknown", "homebrew_platform_incompatible",
    "missing_required_dependency", "secure_bridge_required", "invalid_selected_input",
    "cask_metadata_unavailable", "cask_execution_requirements_unsupported",
    "cask_target_conflict", "cask_rosetta_required", "cask_authorization_required", "cask_repair_not_supported",
    "internet_required", "command_line_tools_required",
}


@timed("readiness.requirements")
def prepared_requirements(stage, include_secure, preparation_context="", *, blueprint=None, workspace_clone=False):
    environment = dict(os.environ, MACSEED_PKG_PREPARATION_CONTEXT=preparation_context, BLUEPRINT_FILE=str(blueprint or stage / "blueprint.conf"),
                       BLUEPRINT_GENERATED_DIR=str(stage / "generated"),
                       BUNDLE_RESTORE_ACTIVE="true", BUNDLE_RESTORE_SECURE_FILE="",
                       MACSEED_APPLICATION_EXECUTION="true",
                       MACSEED_APPLICATION_READINESS_REPORT="true", MACSEED_PERFORMANCE_SCOPE="requirements",
                       MACSEED_APPLICATION_ALLOW_ITEM_SKIPS="true",
                       MACSEED_WORKSPACE_CLONE_REQUIRED=str(workspace_clone).lower(),
                       MACSEED_APPLICATION_SECURE_SELECTED=str(include_secure).lower(),
                       MACSEED_APPLICATION_SECURE_READY="true")
    environment["MACSEED_ITEM_STATE_DIR"] = str(stage.parent)
    try:
        child = bounded_read(["./bootstrap.sh", "--application-readiness"], 180,
                             cwd=ROOT, env=environment)
        output = child.stdout
    except ObservationError:
        raise PreviewFailed() from None
    if child.returncode != 0:
        raise PreviewFailed()
    sections, _ = bundle.parse_blueprint(bundle.checked_file(stage / "blueprint.conf"))
    conditions = []
    for line in output.decode("ascii").splitlines():
        fields = line.split("\t")
        if len(fields) not in (2, 3) or fields[1] not in READINESS_CODES | {"homebrew_path_activation", "vscode_bundled_cli"}:
            raise PreviewFailed()
        domain, code = fields[:2]
        if code == "invalid_selected_input":
            raise PreviewFailed()
        status = ("satisfied" if code == "ready" else "safely_satisfiable" if code in {
                  "homebrew_path_activation", "vscode_bundled_cli"} else "unsupported" if code in {
                  "unsupported_interactive_operation", "cask_execution_requirements_unsupported", "cask_target_conflict",
                  "cask_repair_not_supported"} else "external_action_required")
        condition = {"domain": domain, "code": code, "status": status, "scope": "operation"}
        if len(fields) == 3:
            if (domain != "homebrew-casks" or not fields[2].isascii() or not fields[2].isdigit() or
                    not 1 <= int(fields[2]) <= len(sections[domain])):
                raise PreviewFailed()
            condition["selected_item_index"] = int(fields[2])
            if domain == "homebrew-casks" and code in {"cask_execution_requirements_unsupported", "cask_target_conflict", "cask_rosetta_required"}:
                condition["scope"] = "item"
        conditions.append(condition)
    if include_secure:
        # This is a launcher capability requirement, not a probe of an execution secret FD.
        # Preparation never consumes secrets or depends on an ephemeral channel's presence.
        conditions.append({"domain": "secure-ssh-identities", "code": "secure_bridge_required",
                           "status": "external_action_required", "scope": "execution_launch"})
    ready = all(row["status"] in ("satisfied", "safely_satisfiable") or
                row.get("scope") in ("execution_launch", "item") for row in conditions)
    external_tools = []
    for domain, kind in (("homebrew-packages", "formula"), ("homebrew-casks", "cask")):
        if not sections[domain]:
            continue
        probe = bounded_read([sys.executable, '-B', str(ROOT / 'modules/apps/adapters/homebrew.py'),
                              'probe', kind], 120, cwd=ROOT, env=environment)
        if probe.returncode not in (0, 2):
            raise PreviewFailed()
        observed = json.loads(probe.stdout)
        observed['domain'] = domain
        external_tools.append(observed)
    compatibility_codes = {
        'homebrew_installation_requires_interaction': 'tool_unavailable',
        'homebrew_capability_unavailable': 'capability_unavailable',
        'homebrew_metadata_incompatible': 'metadata_incompatible',
        'homebrew_unavailable': 'observation_failure',
        'cask_metadata_unavailable': 'observation_failure',
        'cask_launchctl_observation_failed': 'observation_failure',
        'cask_execution_requirements_unsupported': 'item_unsupported',
        'cask_target_conflict': 'item_unsupported',
        'cask_rosetta_required': 'item_unsupported',
    }
    for condition in conditions:
        if condition['code'] in compatibility_codes:
            condition['compatibility'] = compatibility_codes[condition['code']]
    return {"ready": ready, "ready_scope": "environment", "conditions": conditions,
            "external_tools": external_tools,
            "check_policy": "all_cask_item_conditions_then_first_operation_blocker_per_domain", "reentry": "restore_prepare"}


@timed("readiness.publication")
def readiness(stage, include_secure, secure_ready=False, secure_only=False, preparation_context="", *, blueprint=None, workspace_clone=False):
    environment = dict(os.environ, MACSEED_PKG_PREPARATION_CONTEXT=preparation_context, MACSEED_PERFORMANCE_SCOPE="publication", BLUEPRINT_FILE=str(blueprint or stage / "blueprint.conf"),
                       BLUEPRINT_GENERATED_DIR=str(stage / "generated"),
                       BUNDLE_RESTORE_ACTIVE="true", BUNDLE_RESTORE_SECURE_FILE="",
                       MACSEED_APPLICATION_EXECUTION="true",
                       MACSEED_WORKSPACE_CLONE_REQUIRED=str(workspace_clone).lower(),
                       MACSEED_APPLICATION_SECURE_SELECTED=str(include_secure).lower(),
                       MACSEED_APPLICATION_SECURE_READY=str(secure_ready).lower(),
                       MACSEED_APPLICATION_SECURE_ONLY=str(secure_only).lower(),
                       MACSEED_APPLICATION_ALLOW_ITEM_SKIPS="true")
    environment["MACSEED_ITEM_STATE_DIR"] = str(stage.parent)
    try:
        process = bounded_read(["./bootstrap.sh", "--application-readiness"], 180,
                               cwd=ROOT, env=environment)
        output = process.stdout
    except ObservationError:
        raise ExecuteFailed("readiness_failed") from None
    fields = output.decode("ascii", errors="replace").strip().split("\t")
    status = fields[0]
    cask_conditions = {"cask_metadata_unavailable", "cask_execution_requirements_unsupported",
                       "cask_target_conflict", "cask_rosetta_required", "cask_authorization_required", "cask_repair_not_supported",
                       "cask_launchctl_observation_failed"}
    item_index = None
    if len(fields) == 2 and status in cask_conditions and fields[1].isascii() and fields[1].isdigit():
        item_index = int(fields[1])
        if item_index < 1:
            raise ExecuteFailed("readiness_failed")
    elif len(fields) != 1 or status in cask_conditions:
        raise ExecuteFailed("readiness_failed")
    allowed = READINESS_CODES
    if process.returncode not in (0, 2) or status not in allowed or (process.returncode == 0) != (status == "ready"):
        raise ExecuteFailed("readiness_failed")
    if status != "ready":
        raise ExecuteFailed(status, item_index)


def restore_cancelled_result(state, owned, failure):
    state['unknown_consequences'] = bool(owned and getattr(owned, 'unknown_consequences', False))
    if state['unknown_consequences']:
        return failure('privileged_lifecycle_unknown', 2)
    return failure('cancelled', 130)


def restore_graceful_result(state, owned, failure):
    control = getattr(owned, 'graceful', None)
    if not control or not control.accepted or state['unknown_consequences']:
        state['unknown_consequences'] = True
        return failure('privileged_lifecycle_unknown', 2)
    state['bootstrap_status'] = 'warning'
    return failure('cancelled', 130)


def restore_execute(operation_id, path, disabled_groups, include_secure, expected_id, channel=None, selection=None, secure_comparison=None, destinations=None, ssh_approvals=None, shell_script_ids=(), shell_script_selection=None, starship_activation_ids=()):
    sequence = 1  # started has already been emitted by main().
    state = {"prepared_plan_id": None, "execution_status": "not_started",
             "unknown_consequences": False,
             "publication_started": False, "publication_occurred": False,
             "target_mutation_may_have_started": False, "bootstrap_status": "not_started",
             "secure_restore_status": "selected_pending" if include_secure else "not_selected",
             "verification": {"status": "not_run", "verdict": "incomplete", "details": {
                 "status": "not_run", "verification_records": [], "coverage_records": [],
                 "operation_records": [], "diagnostics": [], "module_outcomes": []}}}
    owned = None
    control = None
    control_directory = None
    bootstrap_trace_start = None
    admission = ExitStack()
    admitted = ()
    recovery_lease = None
    bootstrap_handoff = False
    secure_records = {}

    def preserve_secure_records():
        # Keep positively observed import evidence across the pre-Bootstrap Stop
        # boundary and later partial/failed Bootstrap results. Never upgrade the
        # whole operation's Verification status from this subset alone.
        if not secure_records:
            return
        details = state['verification'].setdefault('details', {'status': 'partial'})
        for bucket, record in secure_records.items():
            rows = details.setdefault(bucket, [])
            if not any(row.get('domain') == record['domain'] and row.get('item_id') == record['item_id'] for row in rows):
                rows.append(record)

    def preserve_verification(worker, *, bootstrap):
        # A launched worker can lose its final frame. Retain the proven entry
        # and details independently. Exit status cannot supply exact counts.
        summary = worker.verification
        if summary is not None:
            verification = {key: value for key, value in summary.items() if not key.startswith('bootstrap_')}
            if bootstrap:
                state['warning_count'] = summary['bootstrap_warning_count']
                state['error_count'] = summary['bootstrap_error_count']
        else:
            interrupted = (worker.verification_started and worker.verification_issue is None
                           and worker.details['status'] == 'partial')
            verification = {'status': 'incomplete' if interrupted else 'unavailable', 'verdict': 'incomplete',
                            'reason': worker.verification_issue or 'verification_summary_missing'}
        state['verification'] = dict(verification, details=worker.details)
        preserve_secure_records()

    def event(kind, data=None):
        nonlocal sequence
        sequence += 1
        emit(sequence, kind, operation_id, data)

    def record_event(kind, record):
        nonlocal bootstrap_trace_start
        if record.get('domain') == 'secure-ssh-identities' and record.get('item_id') == 'encrypted_identity_set':
            bucket = {'operation': 'operation_records', 'verification': 'verification_records', 'coverage': 'coverage_records'}.get(kind)
            if bucket is not None:
                secure_records[bucket] = record
                preserve_secure_records()
        if bootstrap_trace_start is not None and kind == "lifecycle":
            add("bootstrap.first_event", monotonic() - bootstrap_trace_start)
            bootstrap_trace_start = None
        # Record events are additive; only completed/failed terminate an operation.
        event("execution_event" if kind == "lifecycle" else kind + "_record", record)

    def checkpoint():
        if control is None:
            return
        control.drain(event)
        if control.lost:
            state['unknown_consequences'] = True
            raise ExecuteFailed('privileged_lifecycle_unknown')
        with control.lock:
            control.state.boundary('idle')

    def failure(code, exit_status=2, selected_item_index=None):
        preserve_secure_records()
        if control is not None:
            try:
                with control.lock:
                    control.state.locked(lambda data: data.update(scope='finished'))
                control.drain(event)
            except (OSError, ValueError):
                state['unknown_consequences'] = True
                code, exit_status = 'privileged_lifecycle_unknown', 2
        state["execution_status"] = ("failed_after_mutation_may_have_started"
                                     if state["target_mutation_may_have_started"]
                                     else "failed_before_mutation")
        if recovery_lease is not None and recovery_lease.value and recovery_lease.descriptor is not None:
            # Synchronous publication has its own recovery marker. Before a
            # worker launch we can account for a handled, mutation-free exit.
            confirmed = not (bootstrap_handoff or state['target_mutation_may_have_started'] or state['unknown_consequences'])
            try:
                recovery_lease.finish(confirmed)
            except (OSError, ValueError):
                confirmed = False
            if not confirmed:
                state['unknown_consequences'] = True
            recovery_lease.__exit__(None, None, None)
        if code == 'privileged_lifecycle_unknown' or state['unknown_consequences']:
            reason, binding = external_state.inspect()
            if reason == 'clear' or binding is not None:
                resource, reason = homebrew_lifecycle.inspect_lifecycle()
                if resource == 'clear':
                    reason = retained_tool_reason()
            if reason:
                state['recovery_reason'] = reason
        data = dict(state, code=code)
        if selected_item_index is not None:
            data.update(category="homebrew-casks", selected_item_index=selected_item_index)
        event("failed", data)
        return exit_status

    try:
        if os.environ.get('MACSEED_GRACEFUL_FD'):
            control_directory = tempfile.TemporaryDirectory(prefix='macseed-stop-', dir='/private/tmp')
            control = Controller(control_directory.name, int(os.environ['MACSEED_GRACEFUL_FD']))
        with restore_signals() as cancellation:
            checkpoint()
            # Unknown execution consequences take precedence over a changed
            # Preview. Re-entry must retain the original durable safety reason.
            if external_state.pending() or homebrew_lifecycle.pending() or retained_tool_reason():
                state['unknown_consequences'] = True
                raise ExecuteFailed('privileged_lifecycle_unknown')
            event("phase_started", {"phase": "preparation"})
            with prepared_restore(path, disabled_groups, include_secure, selection, cancellation=cancellation,
                                  workspace_preview=True, destinations=destinations, ssh_approvals=ssh_approvals,
                                  shell_script_selection=shell_script_selection) as (plan, stage, source_id, stage_id):
                event("phase_completed", {"phase": "preparation"})
                if plan["prepared_plan_id"] != expected_id:
                    state["plan_validation"] = {"check": "prepared_plan_id", "expected_id": expected_id,
                        "recomputed_id": plan["prepared_plan_id"], "components": plan["plan_diagnostics"]}
                    raise ExecuteFailed('stale_plan', **freshness('prepared_plan_id', delta='unclassified', evidence='unavailable'))
                state["prepared_plan_id"] = plan["prepared_plan_id"]
                if assisted_only(plan['selection'], include_secure):
                    raise ExecuteFailed('no_executable_work')
                if include_secure and destinations is not None and secure_comparison is None:
                    raise ExecuteFailed('stale_plan', **freshness('secure_selection', 'secure-ssh-identities', 'unclassified', 'unavailable'))
                if secure_comparison is not None:
                    if (not include_secure or not valid_comparison(secure_comparison) or
                            secure_comparison['prepared_plan_id'] != expected_id or
                            secure_comparison['source_fingerprint'] != plan['plan_diagnostics']['bundle'] or
                            secure_comparison['selection'] not in (plan['selection'], selection)):
                        raise ExecuteFailed('stale_plan', **freshness('secure_selection', 'secure-ssh-identities', 'unclassified'))
                    if secure_comparison['decision'] == 'conflict':
                        raise ExecuteFailed('secure_target_conflict')
                    if (secure_comparison['decision'] == 'all_match' and not (stage.parent / 'operation-predecessor').exists()
                            and not any(row['disposition'] == 'planned' for row in plan['plan'])):
                        raise ExecuteFailed('no_executable_work')
                ssh_before = ssh_plan(stage, approvals=ssh_approvals, bundle_id=source_id,
                                      destinations=destinations, pending_secure=include_secure)
                if ssh_before and ssh_before['controls'] and (
                        restore_destinations.digest(ssh_before['controls']) != plan['plan_diagnostics'].get('ssh_control_directories')):
                    raise ExecuteFailed('stale_plan', **freshness('ssh_dependencies', 'ssh-configuration'))
                if ssh_before is not None and not ssh_before['corrections_qualified']:
                    if (not include_secure or secure_comparison is None or
                            not secure_comparison.get('ssh_resolution', {}).get('ready')):
                        raise ExecuteFailed('ssh_identity_unresolved')
                checkpoint()
                if not plan["has_executable_changes"] and not (stage.parent / 'operation-predecessor').exists() and any(
                        row.get("scope") == "item" for row in plan["readiness"]["conditions"]):
                    raise ExecuteFailed("no_executable_work")
                if set(starship_activation_ids) != set(plan.get('starship_activation_ids', [])):
                    raise ExecuteFailed('starship_consent_required')
                if set(shell_script_ids) != {row['id'] for row in plan.get('shell_scripts', [])}:
                    raise ExecuteFailed('script_consent_required')
                sections, categories = bundle.parse_blueprint((stage / "blueprint.conf").read_bytes())
                secure_only = include_secure and not any(categories.values()) and not any(
                    sections.get(name) for name in bundle.SELECTABLE_ITEMS)
                if include_secure and channel is not None:
                    if select.select([channel], [], [], 0)[0]:
                        raise SecureError("secure_cancelled" if not channel.recv(1, socket.MSG_PEEK)
                                          else "secure_channel_invalid")
                workspace_environment = {}
                topology = bundle.workspace_extension_present(restore_selection.staged_files(stage))
                if topology:
                    from topology_execution import create_context
                    try:
                        workspace_environment = create_context(path, stage, source_id, stage_id, plan,
                            approved_paths=[row['reference'] for row in (ssh_approvals or {}).get('items', [])], destinations=destinations)
                    except ValueError:
                        raise ExecuteFailed('stale_plan', **freshness('input_recheck', 'workspace', 'unclassified')) from None
                workspace_clone = workspace_environment.get('MACSEED_WORKSPACE_CLONE_REQUIRED', 'false')
                readiness(stage, include_secure, channel is not None, secure_only,
                          pkg_preparation.context(source_id, stage_id),
                          **({'blueprint': stage.parent / 'preview.blueprint', 'workspace_clone': workspace_clone} if topology else {}))
                if topology and not plan['readiness']['ready']:
                    raise ExecuteFailed('readiness_failed')
                if plan["error_count"]:
                    raise ExecuteFailed("preview_observation_failed")
                current_stage = bundle.fingerprint(stage)
                # Preserve the original short-circuit: a changed stage already rejects.
                current_source = restore_fingerprint(Path(path)) if current_stage == stage_id else None
                if current_stage != stage_id or current_source != source_id:
                    state["plan_validation"] = {"check": "input_recheck", "expected_id": expected_id,
                        "recomputed_id": plan["prepared_plan_id"], "components": plan["plan_diagnostics"],
                        "stage_changed_after_prepare": current_stage != stage_id}
                    if current_source is not None:
                        state["plan_validation"]["bundle_changed_after_prepare"] = current_source != source_id
                    raise ExecuteFailed('stale_plan', **freshness('input_recheck'))
                if bundle.RECOVERY.exists() or bundle.RECOVERY.is_symlink():
                    raise RecoveryRequired()
                ssh_environment = {}
                shell_environment = {}
                if categories.get('shell-zsh'):
                    function_value = bundle.typed_shell_load(stage / 'generated/shell/zshrc.snapshot')
                    if function_value is not None:
                        packages = planned_integrations(plan['plan']).intersection(sections.get('homebrew-packages', ()))
                        current_functions = bundle.shell_functions_contract().plan(function_value, os.environ['HOME'], packages=packages)
                        if bundle.checked_file(stage.parent / 'shell-observation').decode() != current_functions.evidence:
                            raise ExecuteFailed('stale_plan', **freshness('shell_observation', 'shell-zsh'))
                        if (current_functions.skipped != set(plan.get('shell_skipped_items', ())) or
                                any(status not in ('matching', 'missing') and row['id'] not in current_functions.skipped
                                    for row, status, _ in current_functions.rows)):
                            raise ExecuteFailed('preview_observation_failed')
                        shell_environment['MACSEED_SHELL_STARSHIP_APPROVALS'] = json.dumps(starship_activation_ids)
                        transitions = current_functions.awaiting_packages or packages
                        shell_environment['MACSEED_SHELL_INTEGRATION_PACKAGES'] = ' '.join(sorted(transitions))
                        if current_functions.awaiting_install and current_functions.install_observation:
                            shell_environment['MACSEED_STARSHIP_INSTALL_OBSERVATION'] = current_functions.install_observation
                        completion = current_functions.completion_observation(
                            row['item_id'] for row in plan['plan'] if row['domain'] == 'homebrew-packages'
                            and row['action'] == 'install' and row['disposition'] == 'planned'
                            and row['item_id'] in sections.get('homebrew-packages', ()))
                        if completion:
                            shell_environment['MACSEED_SHELL_COMPLETION_OBSERVATION'] = json.dumps(completion)
                        shell_environment['MACSEED_SHELL_EXPECTED_EVIDENCE'] = current_functions.evidence
                        shell_environment['MACSEED_SHELL_SCRIPT_APPROVALS'] = json.dumps(shell_script_ids)
                    shell_value = bundle.shell_load(stage / 'generated/shell/zshrc.snapshot')
                    if shell_value is not None and shell_value['version'] in (2, 3, 4, 5):
                        current_shell = bundle.shell_contract().evidence(shell_value, os.environ['HOME'])
                        if bundle.checked_file(stage.parent / 'shell-observation').decode() != current_shell:
                            raise ExecuteFailed('stale_plan', **freshness('shell_observation', 'shell-zsh'))
                        shell_environment['MACSEED_SHELL_EXPECTED_EVIDENCE'] = current_shell
                        shell_environment['MACSEED_SHELL_SCRIPT_APPROVALS'] = json.dumps(shell_script_ids)
                if categories.get('ssh-configuration'):
                    current_ssh = ssh_observation()
                    bound_ssh = hashlib.sha256(json.dumps(current_ssh, sort_keys=True,
                                                         separators=(',', ':')).encode()).hexdigest()
                    if bound_ssh != plan['plan_diagnostics']['ssh_observation']:
                        raise ExecuteFailed('stale_plan', **freshness('ssh_dependencies', 'ssh-configuration'))
                    # Bind existing config through Bootstrap too. Fresh creation
                    # keeps its no-clobber path; Secure Import may create .ssh.
                    if any(row['domain'] == 'ssh-configuration' and
                           (row['item_id'] == 'missing-profiles' or row['disposition'] == 'satisfied')
                           for row in plan['plan']):
                        ssh_environment['MACSEED_SSH_EXPECTED_EVIDENCE'] = current_ssh
                config_fd = admission.enter_context(bundle.directory_lock(bundle.CONFIG))
                target_fd = admission.enter_context(bundle.directory_lock(Path.home()))
                admitted = (config_fd, target_fd)
                if bundle.RECOVERY.exists() or bundle.RECOVERY.is_symlink():
                    raise RecoveryRequired()
                predecessor = stage.parent / 'cask-predecessor'
                expected = bundle.checked_file(predecessor, 64).decode('ascii') if predecessor.exists() else None
                if homebrew_lifecycle.pending():
                    raise ExecuteFailed('privileged_lifecycle_unknown')
                if homebrew_lifecycle.resource_binding() != expected:
                    raise ExecuteFailed('stale_plan', **freshness('recovery', 'homebrew-casks'))
                operation_file = stage.parent / 'operation-predecessor'
                if operation_file.exists():
                    recovery_lease = external_state.Lifecycle().reserve(bundle.checked_file(operation_file, 64).decode('ascii'))
                elif external_state.inspect()[0] != 'clear':
                    raise ExecuteFailed('privileged_lifecycle_unknown')
                checkpoint()
                previous_mask = signal.pthread_sigmask(signal.SIG_BLOCK,
                                                        {signal.SIGINT, signal.SIGTERM})
                try:
                    if recovery_lease is None:
                        owner_file = stage.parent / 'completed-owner'
                        owner = bundle.checked_file(owner_file, 32).decode('ascii') if owner_file.exists() else None
                        recovery_lease = external_state.Lifecycle(expected_completed_owner=owner)
                    if retained_tool_reason() or homebrew_lifecycle.pending():
                        raise ExecuteFailed('privileged_lifecycle_unknown')
                    if homebrew_lifecycle.resource_binding() != expected:
                        raise ExecuteFailed('stale_plan', **freshness('recovery', 'homebrew-casks'))
                    recovery_lease.__enter__()
                    event("phase_started", {"phase": "publication"})
                    state.update(publication_started=True, effect_scope='configuration', effect_status='unknown')
                    bundle.publish(stage, lock=config_fd, expected=stage_id, **({'workspace_execute': True} if topology else {}))
                    state.update(publication_occurred=True, effect_status='committed')
                except bundle.PublicationCleanupFailed:
                    # Record the commit before unmasking a pending cancellation.
                    state.update(publication_occurred=True, effect_status='committed')
                    raise
                finally:
                    signal.pthread_sigmask(signal.SIG_SETMASK, previous_mask)
                event("phase_completed", {"phase": "publication"})
                checkpoint()
                if bundle.fingerprint(stage) != stage_id:
                    raise ExecuteFailed('stale_plan', **freshness('configuration'))
                secure_evidence = None
                authenticated = []
                if include_secure:
                    def secure_mutation():
                        state["target_mutation_may_have_started"] = True
                        event("secure_publication_started", dict(effect_scope='secure_import', effect_status='attempted'))
                    state["secure_restore_status"] = "running"
                    secure_evidence = import_secure(ROOT, stage / "secure.age", channel,
                                                    operation_id, event, secure_mutation, record=record_event,
                                                    expected_target_state=secure_comparison["target_state"] if secure_comparison else None,
                                                    destinations=destinations, identity_evidence=authenticated,
                                                    control_snapshot=hashlib.sha256(ssh_before['raw']).hexdigest()
                                                    if ssh_before and ssh_before['controls'] else None)
                    state["secure_restore_status"] = "completed"
                ssh_execution = None
                if ssh_before is not None:
                    ssh_resolution.after_import(ssh_before['target'], os.environ['HOME'])
                    current = ssh_plan(stage, approvals=ssh_approvals, bundle_id=source_id, destinations=destinations,
                                       authenticated=authenticated, verified_import=include_secure)
                    if current['controls'] != ssh_before['controls']:
                        raise ExecuteFailed('stale_plan', **freshness('ssh_dependencies', 'ssh-configuration'))
                    original = bundle.checked_file(stage.parent / ssh_resolution.ORIGINAL)
                    ssh_execution = (ssh_resolution.execution_context(original, current, approvals=ssh_approvals,
                        bundle_id=source_id, destinations=destinations, authenticated=authenticated), original)
                if topology:
                    from topology_execution import bind_ssh_imports
                    workspace_environment = bind_ssh_imports(workspace_environment, authenticated, destinations)
                checkpoint()
                environment = dict(os.environ, MACSEED_PKG_PREPARATION_CONTEXT=pkg_preparation.context(source_id, stage_id), BUNDLE_RESTORE_ACTIVE="true",
                                   BUNDLE_RESTORE_SECURE_FILE="application-evidence" if include_secure else "",
                                   MACSEED_APPLICATION_SECURE_SELECTED=str(include_secure).lower(),
                                   MACSEED_APPLICATION_SECURE_READY=str(include_secure).lower(),
                                   MACSEED_APPLICATION_SECURE_ONLY=str(secure_only).lower(),
                                   MACSEED_APPLICATION_ALLOW_ITEM_SKIPS="true")
                environment.pop("MACSEED_SECURE_EVIDENCE_FD", None)
                environment.pop("MACSEED_APPLICATION_SECURE_VERIFY_ONLY", None)
                if bundle.fingerprint(stage) != stage_id:
                    raise ExecuteFailed('stale_plan', **freshness('configuration'))
                environment.update(BLUEPRINT_FILE=str(stage / 'blueprint.conf'),
                                   BLUEPRINT_GENERATED_DIR=str(stage / 'generated'))
                for name in ("SSH_SNAPSHOT_FILE", "ZSH_SNAPSHOT_FILE"):
                    environment.pop(name, None)
                if categories.get('vscode-settings'):
                    evidence = stage.parent / 'settings.evidence'
                    environment['MACSEED_VSCODE_EXPECTED_EVIDENCE'] = (
                        bundle.checked_file(evidence, 66).decode('ascii') if evidence.exists() else 'unavailable')
                if categories.get('git-configuration') and sections['git-configuration']:
                    git_evidence = stage.parent / 'git.evidence'
                    # Missing evidence (e.g. unavailable Git at Preview) cannot authorize a later write.
                    environment['MACSEED_GIT_EXPECTED_EVIDENCE'] = (
                        bundle.checked_file(git_evidence, 64).decode('ascii') if git_evidence.exists() else 'unavailable')
                environment.update(workspace_environment)
                environment.pop('MACSEED_SSH_EXPECTED_EVIDENCE', None)
                environment.update(ssh_environment)
                environment.pop('MACSEED_SHELL_EXPECTED_EVIDENCE', None)
                environment.pop('MACSEED_SHELL_SCRIPT_APPROVALS', None)
                environment.update(shell_environment)
                environment['MACSEED_WORKSPACE_CLONE_REQUIRED'] = str(workspace_clone).lower()
                if ENABLED:
                    bootstrap_trace_start = monotonic()
                event("phase_started", {"phase": "bootstrap"})
                try:
                    previous_mask = signal.pthread_sigmask(signal.SIG_BLOCK,
                                                            {signal.SIGINT, signal.SIGTERM})
                    try:
                        identities = {opaque(subject): str(index) for index, subject in
                                      enumerate(sections["git-repositories"], 1)}
                        skipped_casks = [row["item_id"] for row in plan["plan"]
                                         if row["domain"] == "homebrew-casks" and
                                         row["disposition"] == "blocked" and
                                         row["reason"] in {"cask_execution_requirements_unsupported", "cask_target_conflict", "cask_rosetta_required"}]
                        bootstrap_handoff = True
                        owned = OwnedBootstrap(ROOT, dict(environment, MACSEED_PERFORMANCE_SCOPE="bootstrap"), secure_evidence, record_event,
                                               identities, skipped_casks=skipped_casks, ssh_evidence=ssh_execution,
                                               recovery_lease=recovery_lease, admission=admitted,
                                               cask_plans={row['item_id']: row['qualification_id'] for row in plan['plan']
                                                           if row['domain'] == 'homebrew-casks' and row.get('qualification_id')},
                                               **({'graceful_control': control} if control is not None else {}))
                    finally:
                        signal.pthread_sigmask(signal.SIG_SETMASK, previous_mask)
                    bootstrap_exit = owned.wait()
                except BaseException:
                    if owned is not None:
                        state.pop('bootstrap_status', None)  # Launched, final exit not confirmed.
                        owned.cancel()
                    raise
                finally:
                    if owned is not None:
                        state["target_mutation_may_have_started"] |= owned.mutation_may_have_started
                        state['unknown_consequences'] |= getattr(owned, 'unknown_consequences', False)
                        preserve_verification(owned, bootstrap=True)
                if getattr(owned, 'predecessor_disposition', None):
                    state['predecessor_disposition'] = owned.predecessor_disposition
                if getattr(owned, 'external_lifecycle_cause', None):
                    state['external_lifecycle_cause'] = owned.external_lifecycle_cause
                state["bootstrap_status"] = ({0: "success", 1: "warning"}.get(bootstrap_exit, "failure"))
                state["independent_work_completed"] = getattr(owned, "independent_work_completed", False)
                if bootstrap_exit == 132:
                    return restore_graceful_result(state, owned, failure)
                if bootstrap_exit not in (0, 1) or state['unknown_consequences']:
                    state["independent_work_completed"] = owned.independent_work_completed
                    # Preserve typed authoritative outcomes alongside the compatible code.
                    state["operation_failures"] = [row for row in owned.details["operation_records"]
                                                   if row["outcome"] == "failure"]
                    raise ExecuteFailed('privileged_lifecycle_unknown' if state.get('unknown_consequences') else "bootstrap_failed")
                checkpoint()
                if ssh_execution is not None:
                    _, rows = ssh_resolution.resolved_dependencies(ssh_execution[1], os.environ['HOME'],
                        approvals=ssh_approvals, bundle_id=source_id, destinations=destinations,
                        authenticated=authenticated, verified_import=include_secure)
                    state['ssh_identity_dependencies'] = ssh_resolution.dependencies.projection(rows)
                if control is not None:
                    with control.lock:
                        control.state.boundary('finished')
                event("phase_completed", {"phase": "bootstrap"})
                state["execution_status"] = "completed"
                event("result", state)
                event("completed")
                return 0
    except StopAccepted:
        if control is not None:
            control.drain(event)
        if control is None or not control.accepted or control.lost:
            state['unknown_consequences'] = True
            return failure('privileged_lifecycle_unknown')
        return failure('cancelled', 130)
    except SecureError as exc:
        receipt = getattr(exc, "evidence", None)
        if receipt is not None:
            environment = dict(os.environ, BUNDLE_RESTORE_ACTIVE="true",
                               BUNDLE_RESTORE_SECURE_FILE="application-evidence",
                               MACSEED_APPLICATION_SECURE_VERIFY_ONLY="true")
            for name in ("BLUEPRINT_FILE", "BLUEPRINT_GENERATED_DIR", "MACSEED_SECURE_EVIDENCE_FD"):
                environment.pop(name, None)
            try:
                with restore_signals():
                    observer = OwnedBootstrap(ROOT, environment, receipt, record_event, admission=admitted,
                                              **({"graceful_control": control} if control is not None else {}))
                    try:
                        observer.wait()
                    except BaseException:
                        observer.cancel()
                        raise
                    finally:
                        preserve_verification(observer, bootstrap=False)
            except Cancelled:
                state["secure_restore_status"] = "cancelled"
                return failure("cancelled", 130)
            except Exception:
                pass  # Missing verification cannot turn a failed import into success.
        state["secure_restore_status"] = "cancelled" if exc.code == "secure_cancelled" else "failed"
        return failure(exc.code, 130 if exc.code == "secure_cancelled" else 2)
    except ExecuteFailed as exc:
        state.update(exc.facts)
        if isinstance(exc, SecureSelectionChanged):
            state['secure_restore_status'] = 'failed'
        if exc.diagnostic:
            state['diagnostic'] = exc.diagnostic
        if exc.code == 'privileged_lifecycle_unknown':
            state['unknown_consequences'] = True
        return failure(exc.code, selected_item_index=exc.selected_item_index)
    except RecoveryRequired:
        return failure("recovery_required")
    except InvalidSelection:
        return failure("invalid_selection")
    except PreviewFailed as exc:
        state.update(exc.facts)
        return failure("preview_failed")
    except Cancelled:
        return restore_cancelled_result(state, owned, failure)
    except bundle.PublicationCleanupFailed:
        state.update(cleanup_failed=True, failure_class='cleanup')
        return failure("publication_cleanup_failed")
    except bundle.Unsupported:
        return failure("unsupported_bundle")
    except ProcessObservationUnavailable:
        # OwnedBootstrap denied launch before creating a child.
        bootstrap_handoff = False
        return failure("process_observation_unavailable")
    except (external_state.AdmissionChanged, bundle.AdmissionBusy):
        state.update(freshness('recovery', delta='unclassified'))
        return failure('stale_plan')
    except ExternalStateUnavailable:
        state['unknown_consequences'] = True
        return failure('privileged_lifecycle_unknown')
    except (FileNotFoundError, PermissionError) as exc:
        return failure(source_failure(exc, path))
    except (bundle.Invalid, tarfile.TarError, ValueError, TypeError, KeyError, UnicodeError):
        if state['publication_occurred']:
            return failure('internal_error')
        return failure("publication_failed" if state["publication_started"] else "bundle_invalid")
    except Exception:
        return failure("internal_error")
    finally:
        if control is not None:
            control.close()
        if recovery_lease is not None:
            recovery_lease.__exit__(None, None, None)
        admission.close()
        if control_directory is not None:
            control_directory.cleanup()


def secure_check(operation_id, path, expected_bundle_id, channel, *, inventory=False, destinations=None):
    sequence = 1
    safety = dict(read_only=True, publication_occurred=False, target_mutation_may_have_started=False)
    def event(kind, data=None):
        nonlocal sequence
        sequence += 1
        emit(sequence, kind, operation_id, data)
    try:
        if channel is None:
            raise SecureError('secure_bridge_required')
        if not inventory and (destinations is None or destinations['version'] != 2
                              or not restore_destinations.selected_items(destinations)):
            raise SecureError('secure_input_invalid')
        with restore_signals(), tempfile.TemporaryDirectory(prefix='macseed-secure-check-') as temporary:
            source = Path(path)
            if not stat.S_ISREG(source.lstat().st_mode):
                raise bundle.Invalid('unsafe Bundle input')
            source_id = bundle.archive_read(source)
            if source_id != expected_bundle_id or (destinations is not None and destinations['bundle_id'] != source_id):
                raise SecureError('reference_changed')
            inspected = bundle.inspect_bundle(source, os.environ['HOME'])
            if not inspected['secure_component']:
                raise SecureError('secure_component_unavailable')
            stage = Path(temporary) / 'stage'
            stage.mkdir(mode=0o700)
            bundle.unpack(source, stage, os.environ['HOME'], workspace_preview=True)
            if bundle.archive_read(source) != source_id:
                raise SecureError('reference_changed')
            if inventory:
                items = compare_secure(ROOT, stage / 'secure.age', channel, operation_id, event, inventory=True)
            else:
                identity_evidence = []
                compared = check_secure(ROOT, stage / 'secure.age', channel, operation_id, event,
                                        destinations=destinations, identity_evidence=identity_evidence)
            if bundle.archive_read(source) != source_id:
                raise SecureError('reference_changed')
            if inventory:
                restore_destinations.publish_inventory(operation_id, source_id, items)
            else:
                # Correlate only the selected snapshot's explicit portable paths.
                # A custom key destination alone never rewrites/approves IdentityFile.
                coverage = 'not_selected'
                files = restore_selection.staged_files(stage)
                categories = bundle.parse_blueprint(files['blueprint.conf'])[1]
                if categories.get('ssh-configuration'):
                    from identity_check import reference_coverage
                    coverage = reference_coverage(files['generated/ssh/config.snapshot'], os.environ['HOME'],
                                                  identity_evidence, destinations)
                from datetime import datetime, timezone
                context = dict(mapping=destinations, target_state=compared['target_state'], source_validation='saved_files',
                               ssh_reference_coverage=coverage,
                               observed_at=datetime.now(timezone.utc).isoformat(timespec='microseconds'), **safety)
                restore_destinations.publish_inventory(operation_id, source_id, compared['items'],
                    name='secure-check-result.json', context=context)
            # Authenticated identities, paths and per-identity observations stay
            # in the existing protected operation directory, never JSONL/logs.
            event('result', dict(status='authenticated' if inventory else 'checked', **safety))
            event('completed', dict(status='success', **safety))
            return 0
    except SecureError as exc:
        code = exc.code
    except Cancelled:
        code = 'secure_cancelled'
    except bundle.Unsupported:
        code = 'unsupported_bundle'
    except (bundle.Invalid, tarfile.TarError, ValueError, UnicodeError):
        code = 'bundle_invalid'
    except OSError:
        code = 'secure_comparison_unavailable'
    finally:
        if channel is not None:
            channel.close()
    event('cancelled' if code == 'secure_cancelled' else 'failed', dict(code=code, **safety))
    return 130 if code == 'secure_cancelled' else 2


def environment_compare(operation_id, parameters, *, observation_report=None):
    sequence = 1
    owned = None
    source = None
    state = {"read_only": True, "publication_occurred": False,
             "target_mutation_may_have_started": False}

    def event(kind, data=None):
        nonlocal sequence
        sequence += 1
        emit(sequence, kind, operation_id, data)

    try:
        with restore_signals(), ExitStack() as locks, tempfile.TemporaryDirectory(prefix="macseed-compare-") as temporary:
            admitted = ()
            source_identity = None
            workspace_files = None
            staged_identity = None
            if "bundle_path" in parameters:
                source = Path(parameters["bundle_path"])
                if not stat.S_ISREG(source.lstat().st_mode):
                    raise bundle.Invalid("unsafe Bundle input")
                source_identity = bundle.archive_read(source)
                event("execution_event", {"phase": "bundle_validation", "read_only": True})
                bundle.inspect_bundle(source, os.environ["HOME"])
                stage = Path(temporary) / "stage"
                stage.mkdir(mode=0o700)
                bundle.unpack(source, stage, os.environ["HOME"], workspace_preview=True)
                if bundle.archive_read(source) != source_identity:
                    raise ExecuteFailed("reference_changed")
                state['secure_check'] = dict(version=1, bundle_id=source_identity,
                    status='available' if (stage / 'secure.age').is_file() else 'absent')
                files = restore_selection.staged_files(stage)
                if bundle.workspace_extension_present(files):
                    bundle.validate_workspace(files, home=os.environ['HOME'], exact=True)
                    if ('generated/workspace/topology.json' not in files and
                            bundle.parse_blueprint(files['blueprint.conf'])[0]['git-repositories']):
                        raise bundle.Unsupported('Selected Git checkouts require topology metadata alongside descriptors')
                    workspace_files = files
                staged_identity = bundle.fingerprint(stage)
                generated = stage / "generated"
                blueprint = str(stage / "blueprint.conf")
            else:
                # A local reference may be the very pair being published. Keep
                # shared reads separate from independent, private Bundle checks.
                try:
                    admitted = tuple(locks.enter_context(bundle.directory_lock(path, shared=True))
                                     for path in (bundle.CONFIG, Path.home()))
                except bundle.AdmissionBusy:
                    raise ExecuteFailed("reference_unavailable") from None
                if bundle.RECOVERY.exists() or bundle.RECOVERY.is_symlink():
                    raise ExecuteFailed("reference_unavailable")
                generated = Path(parameters["generated_dir"])
                blueprint = parameters["blueprint_path"]
            if not generated.is_dir() or not os.access(generated, os.R_OK | os.X_OK):
                raise ExecuteFailed("reference_unavailable")
            shell_reference = generated / 'shell/zshrc.snapshot'
            typed_functions = bundle.typed_shell_load(shell_reference) if shell_reference.exists() else None
            if blueprint is not None and (not Path(blueprint).is_file() or not os.access(blueprint, os.R_OK)):
                raise ExecuteFailed("reference_unavailable")
            host_detail = None
            if source is not None:
                _, selected_categories = bundle.parse_blueprint(bundle.checked_file(stage / 'blueprint.conf'))
                if selected_categories.get('ssh-configuration'):
                    host_detail = ssh_hosts.observe(bundle.checked_file(generated / 'ssh/config.snapshot'), os.environ['HOME'])
            environment = os.environ.copy()
            # Reference is explicit. No ambient Restore/evidence or snapshot override.
            for name in tuple(environment):
                if name == 'MACSEED_DESKTOP_BUNDLE':
                    continue  # Trusted deployment context, revalidated by the parser adapter.
                if name.startswith(("BUNDLE_RESTORE_", "MACSEED_", "BLUEPRINT_")) or name in {
                        "ZSH_SNAPSHOT_FILE", "SSH_SNAPSHOT_FILE", "PREVIEW_PLAN_FILE"}:
                    environment.pop(name, None)
            environment.update(BLUEPRINT_GENERATED_DIR=str(generated),
                               BLUEPRINT_FILE=blueprint or str(Path(temporary) / "absent-blueprint"),
                               MACSEED_APPLICATION_COMPARE="true", MAS_NO_AUTO_INDEX="1",
                               HOMEBREW_NO_AUTO_UPDATE="1", PYTHONDONTWRITEBYTECODE="1")
            # The child can report only to scratch allocated by this dispatch.
            if observation_report is not None:
                environment[OBSERVATION_REPORT] = observation_report
            if workspace_files is not None:
                environment['MACSEED_WORKSPACE_COMPARE'] = 'true'
            if source is not None and state['secure_check']['status'] == 'absent':
                environment['MACSEED_CHECK_CONFIG_REFERENCES'] = 'true'
            def progress(kind, record):
                if kind == "lifecycle":
                    event("execution_event", dict(record, read_only=True))

            owned = OwnedBootstrap(ROOT, environment, on_record=progress, mode="--application-compare", admission=admitted)
            try:
                status = owned.wait()
            except BaseException:
                owned.cancel()
                raise
            if source is not None and bundle.archive_read(source) != source_identity:
                raise ExecuteFailed("reference_changed")
            if staged_identity is not None and bundle.fingerprint(stage) != staged_identity:
                raise ExecuteFailed("reference_changed", **freshness('configuration'))
            # Display-only metadata reuses the Bundle/Restore taxonomy and labels.
            names = {}
            if source is not None:
                appstore = generated / "appstore.conf"
                if appstore.is_file():
                    identities = {row["item_id"] for row in owned.comparison_records + owned.extra_records
                                  if row["domain"] == "app-store"}
                    for line in appstore.read_text().splitlines():
                        identity, separator, name = line.partition("|")
                        if separator and identity in identities:
                            names[identity] = restore_selection.label(name)
            repository_labels = {}
            workspace_labels = {}
            if source is not None:
                sections, _ = bundle.parse_blueprint(bundle.checked_file(stage / "blueprint.conf"))
                identities = {row["item_id"] for row in owned.comparison_records
                              if row["domain"] == "git-repositories"}
                # Exact production identity, never basename, position or display label.
                contract = bundle.workspace_contract() if workspace_files is not None else None
                repositories = (contract.repository_records(workspace_files[contract.REPOSITORIES])
                                if contract is not None and contract.TOPOLOGY in workspace_files else {})
                for identity in sections["git-repositories"]:
                    key = opaque(identity)
                    label = restore_selection.label(repositories[identity]['name'] if identity in repositories else identity)
                    if (key in identities and label != "Private item"
                            and re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_. -]{0,79}', label)):
                        repository_labels[key] = label
                if contract is not None and contract.VSCODE in workspace_files:
                    for workspace in contract.objects(workspace_files[contract.VSCODE])['items']:
                        if workspace['item_id'] in sections.get('vscode-workspaces', []):
                            workspace_labels[workspace['item_id']] = contract.workspace_label(workspace['path'])
            setting_labels = {}
            if source is not None:
                from capture import included_settings, CaptureError
                for domain in bundle.CATEGORIES:
                    if domain.startswith("macos-") and (generated / bundle.CATEGORIES[domain]).is_file():
                        try:
                            labels = {row["id"]: row["label"] for row in
                                      included_settings(stage, {"domain": domain, "status": "present"})}
                            setting_labels[domain] = {row["item_id"]: labels[row["item_id"].rsplit("/", 1)[-1]]
                                for row in owned.comparison_records if row["domain"] == domain
                                and labels.get(row["item_id"].rsplit("/", 1)[-1])}
                        except (CaptureError, subprocess.TimeoutExpired, UnicodeError):
                            pass  # Display labels are optional; technical identities remain the fallback.
            state["reference_presentation"] = {
                "groups": [{"id": group, "domains": list(domains)} for group, domains in bundle.GROUPS.items()],
                "app_store_names": names, "setting_labels": setting_labels,
            }
            state.update(comparison=owned.comparison, comparison_records=owned.comparison_records,
                         extra={"domains": owned.extra_status, "items": owned.extra_records},
                         verification=owned.verification, records=owned.details)
            if typed_functions is not None:
                state['shell_functions'] = dict(version=1, predicate='function_definition',
                    activation='unknown', dependencies='unknown', execution_tested=False)
            if owned.verification_issue:
                state["verification"] = {"status": "unavailable", "verdict": "incomplete",
                                         "reason": owned.verification_issue}
            if owned.details["status"] != "complete" or owned.comparison is None or owned.verification is None:
                raise ExecuteFailed("comparison_reporting_incomplete")
            # Labels belong only to successful display metadata, never diagnostic/failure records.
            presentation = dict(state["reference_presentation"])
            if status == 0:
                shell_path = generated / 'shell/zshrc.snapshot'
                if source is not None and shell_path.is_file():
                    if typed_functions is not None:
                        owners = {(row['item_id'], row['predicate']) for row in owned.details['verification_records']
                                  if row['domain'] == 'shell-zsh'}
                        environment_labels = bundle.shell_state_contract().environment.requirement_labels(typed_functions)
                        if environment_labels:
                            presentation['shell_environment_labels'] = {i: environment_labels[i] for i, p in owners
                                if i in environment_labels and p in ('variable_declaration', 'path_operation', 'initializer_declaration', 'setting_declaration', 'starship_configuration')}
                        for kind, predicate in (('alias', 'alias_definition'), ('function', 'function_definition'), ('script', 'script_file')):
                            presentation['shell_' + kind + '_labels'] = {row['id']: row['key'] for row in typed_functions._value['items']
                                if row['kind'] == kind and (row['id'], predicate) in owners}
                    aliases = bundle.shell_load(shell_path)
                    if aliases is not None:
                        owners = {row['item_id'] for row in owned.details['verification_records']
                                  if row['domain'] == 'shell-zsh' and row['predicate'] in ('alias_definition', 'alias_recovery')}
                        if aliases['version'] in (4, 5):
                            presentation['shell_script_labels'] = {bundle.shell_contract().recovery_contract().file_identity(row['path']): row['path']
                                for row in aliases['scripts'] if any(owner['domain'] == 'shell-zsh'
                                    and owner['predicate'] == 'script_file' and owner['item_id'] == bundle.shell_contract().recovery_contract().file_identity(row['path'])
                                    for owner in owned.details['verification_records'])}
                        presentation['shell_alias_labels'] = {bundle.shell_contract().identity(row['name']): row['name']
                            for row in aliases['aliases'] if bundle.shell_contract().identity(row['name']) in owners}
                presentation["repository_labels"] = repository_labels
                if workspace_files is not None:
                    presentation["workspace_labels"] = workspace_labels
                if host_detail is not None and ssh_observation() == host_detail['observation_id']:
                    detail = ssh_hosts.comparison(host_detail, owned.comparison_records,
                                                  owned.details['verification_records'],
                                                  bundle.checked_file(generated / 'ssh/config.snapshot'))
                    if detail is not None:
                        presentation['ssh_hosts'] = detail
            event("result", dict(state, reference_presentation=presentation))
            if status != 0:
                codes = {row["code"] for row in owned.details["diagnostics"]}
                if "input_changed" in codes and "input_invalid" not in codes:
                    raise ExecuteFailed("reference_changed", **freshness('input_recheck', delta='unclassified'))
                raise ExecuteFailed("reference_invalid" if "input_invalid" in codes else "comparison_failed")
            event("completed", {"read_only": True, "target_mutation_may_have_started": False})
            return 0
    except Cancelled:
        if owned is not None:
            state.update(comparison=owned.comparison, comparison_records=owned.comparison_records,
                         extra={"domains": owned.extra_status, "items": owned.extra_records},
                         verification=owned.verification, records=owned.details)
        event("cancelled", state)
        return 130
    except ExecuteFailed as exc:
        event("failed", dict(state, code=exc.code, **exc.facts))
        return 2
    except bundle.Unsupported:
        event("failed", dict(state, code="unsupported_bundle"))
        return 2
    except (bundle.Invalid, tarfile.TarError, ValueError, UnicodeError):
        event("failed", dict(state, code="bundle_invalid"))
        return 2
    except (FileNotFoundError, PermissionError) as exc:
        # Missing staging/reporting files (including during cancellation cleanup)
        # do not establish that the selected source Bundle is unavailable.
        source_unavailable = source is not None and exc.filename is not None and Path(os.fsdecode(exc.filename)) == source
        code = "bundle_unavailable" if source_unavailable else (
            "comparison_unavailable" if "bundle_path" in parameters else "reference_unavailable")
        event("failed", dict(state, code=code))
        return 2
    except OSError:
        event("failed", dict(state, code="comparison_unavailable"))
        return 2
    except Exception:
        event("failed", dict(state, code="internal_error"))
        return 2


def main(version, channel=None):
    with observation_reporting() as observation_report:
        return dispatch(version, channel, observation_report=observation_report)


def dispatch(version, channel=None, *, observation_report=None):
    # Python providers called before shell Preview are also application reads.
    # This flag confers no mutation or Restore lifecycle authority.
    os.environ['MACSEED_APPLICATION_OBSERVATION'] = 'true'
    operation_id = None
    for name in ("MACSEED_APPLICATION_OPERATION_ID", "MACSEED_APPLICATION_SECURE_READY", "MACSEED_APPLICATION_SECURE_ONLY",
                 "MACSEED_APPLICATION_SECURE_VERIFY_ONLY", "MACSEED_SECURE_EVIDENCE_FD",
                 "MACSEED_SECURE_ATTEMPT", "MACSEED_SECURE_EXIT", "MACSEED_REPORT_FD",
                 "MACSEED_REPORT_COUNT", "MACSEED_REPORT_INVALID", "MACSEED_APPLICATION_CAPTURE",
                 "MACSEED_SHELL_SCRIPT_APPROVALS", "MACSEED_SHELL_EXPECTED_EVIDENCE",
                 "MACSEED_PREVIEW_INTEGRATION_PACKAGES", "MACSEED_SHELL_INTEGRATION_PACKAGES",
                 "MACSEED_SHELL_STARSHIP_APPROVALS", "MACSEED_STARSHIP_INSTALL_OBSERVATION",
                 "MACSEED_SHELL_COMPLETION_OBSERVATION",
                 "MACSEED_CONFIG_FD", "MACSEED_TARGET_FD", "SSH_SNAPSHOT_FILE", "ZSH_SNAPSHOT_FILE",
                 "MACSEED_VSCODE_PREVIEW_EVIDENCE", "MACSEED_VSCODE_EXPECTED_EVIDENCE",
                 "MACSEED_GIT_PREVIEW_EVIDENCE", "MACSEED_GIT_EXPECTED_EVIDENCE", "MACSEED_GIT_SCOPE_RECEIPTS",
                 "MACSEED_WORKSPACE_CONTEXT", "MACSEED_WORKSPACE_CONTEXT_DIGEST", "MACSEED_WORKSPACE_CLONE_REQUIRED",
                 "MACSEED_CAPTURE_INVENTORY", "MACSEED_ITEM_STATE_DIR", pkg_preparation.CONTEXT):
        os.environ.pop(name, None)
    try:
        value = request()
        candidate = value["operation_id"]
        if not isinstance(candidate, str) or not OPERATION_ID.fullmatch(candidate):
            raise ValueError("invalid operation id")
        operation_id = candidate
        # Desktop supplies UUIDs. V1 also accepts arbitrary request IDs which
        # must never become persisted technical-log correlation values.
        if re.fullmatch(r'[0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}', operation_id):
            os.environ['MACSEED_APPLICATION_OPERATION_ID'] = operation_id
        if type(value["protocol_version"]) is not int or value["protocol_version"] != PROTOCOL_VERSION:
            code = "unsupported_protocol" if type(value["protocol_version"]) is int else "invalid_request"
            emit(1, "failed", operation_id, {"code": code})
            return 2
        if not isinstance(value["operation"], str):
            raise ValueError("invalid operation")
        operation = value["operation"]
        try:
            if isinstance(value.get('parameters'), dict) and 'script_manifest' in value['parameters']:
                bundle.shell_contract().recovery_contract().expand_request(
                    value, max_declarations=bundle.shell_state_contract().MAX_DECLARATIONS)
        except (OSError, ValueError, TypeError):
            raise ValueError("invalid Scripts request manifest") from None
        required = {"protocol_version", "operation_id", "operation"}
        if operation == "capabilities":
            if set(value) != required:
                raise ValueError("invalid capabilities request")
        elif operation == "environment_compare":
            if set(value) != required | {"parameters"} or not isinstance(value["parameters"], dict):
                raise ValueError("invalid Compare request")
            parameters = value["parameters"]
            if set(parameters) not in ({"generated_dir", "blueprint_path"}, {"bundle_path"}):
                raise ValueError("invalid reference")
            for name in parameters:
                path_value = parameters[name]
                if name == "blueprint_path" and path_value is None:
                    continue
                if not isinstance(path_value, str) or not path_value.startswith("/") or "\0" in path_value:
                    raise ValueError("invalid reference path")
        elif operation == 'capture_script_inspect':
            parameters = value.get('parameters')
            if (set(value) != required | {'parameters'} or not isinstance(parameters, dict)
                    or not {'scripts'} <= set(parameters) or set(parameters) - {'scripts', 'shell_script_policy', 'shell_script_paths'} or not isinstance(parameters['scripts'], dict)
                    or not (0 if parameters.get('shell_script_paths') else 1) <= len(parameters['scripts']) <= (128 if parameters.get('shell_script_policy') == 'opaque-file-v5' else 16)
                    or any(not isinstance(key, str) or not PREPARED_PLAN_ID.fullmatch(key)
                           or not isinstance(observation, str) or not PREPARED_PLAN_ID.fullmatch(observation)
                           for key, observation in parameters['scripts'].items())):
                raise ValueError('invalid script inspection scope')
            if 'shell_script_policy' in parameters and parameters['shell_script_policy'] not in ('opaque-file-v4', 'opaque-file-v5'):
                raise ValueError('unsupported script policy')
        elif operation in ("capture_prepare", "capture_execute", "capture_identity_inspect"):
            if set(value) != required | {"parameters"} or not isinstance(value['parameters'], dict):
                raise ValueError('invalid Capture parameters')
            parameters = value['parameters']
            expected = ({'external_identities'} if operation == 'capture_identity_inspect' else
                        {'selection'} if operation == 'capture_prepare' else {'selection', 'destination', 'expected_prepared_capture_id'})
            optional = {'external_identities'} | ({'shell_script_selection', 'shell_script_policy', 'shell_script_paths', 'shell_environment', 'shell_plaintext_ids', 'shell_settings', 'shell_completion', 'homebrew_environment', 'starship', 'shell_integrations'} if operation != 'capture_identity_inspect' else set()) | ({'replacement_sha256', 'shell_script_ids', 'starship_activation_ids'} if operation == 'capture_execute' else set())
            replacement = 'replacement_sha256' in parameters
            if 'shell_environment' in parameters and parameters['shell_environment'] is not True:
                raise ValueError('invalid shell capability')
            if 'homebrew_environment' in parameters and (parameters['homebrew_environment'] is not True or not parameters.get('shell_environment')):
                raise ValueError('invalid Homebrew environment capability')
            if 'shell_integrations' in parameters and (parameters['shell_integrations'] is not True or not parameters.get('shell_environment')):
                raise ValueError('invalid_request')
            if 'starship' in parameters and (parameters['starship'] is not True or not parameters.get('shell_environment')):
                raise ValueError('invalid_request')
            if 'shell_completion' in parameters and (parameters['shell_completion'] is not True or not parameters.get('shell_settings')):
                raise ValueError('invalid Shell Completion capability')
            if 'shell_settings' in parameters and (parameters['shell_settings'] is not True or not parameters.get('shell_environment')):
                raise ValueError('invalid Shell Settings capability')
            if 'shell_plaintext_ids' in parameters:
                ids = parameters['shell_plaintext_ids']
                if (not parameters.get('shell_environment') or type(ids) is not list or len(ids) > 512
                        or any(type(i) is not str or not re.fullmatch(r'shell-(?:variable|path-operation|initializer|fzf-init|zoxide-init|starship-init|starship-config|setting):[0-9a-f]{64}', i) for i in ids)
                        or len(set(ids)) != len(ids)):
                    raise ValueError('invalid shell selection')
            if 'shell_script_policy' in parameters and parameters['shell_script_policy'] not in ('opaque-file-v4', 'opaque-file-v5'):
                raise ValueError('unsupported script policy')
            if 'external_identities' in parameters and parameters['external_identities'] is not True:
                raise ValueError('invalid external identity reference')
            if not expected <= set(parameters) or set(parameters) - expected - optional or (operation == 'capture_execute' and parameters['selection'] is None):
                raise ValueError('invalid Capture parameters')
            if replacement and (not isinstance(parameters['replacement_sha256'], str) or not PREPARED_PLAN_ID.fullmatch(parameters['replacement_sha256'])):
                raise ValueError('invalid Capture replacement fingerprint')
            if operation == 'capture_execute' and (not isinstance(parameters['expected_prepared_capture_id'], str) or
                    not PREPARED_PLAN_ID.fullmatch(parameters['expected_prepared_capture_id'])):
                raise ValueError('invalid Capture prepared ID')
        elif operation in ('secure_check_inventory', 'secure_check_compare'):
            parameters = value.get('parameters')
            expected = {'path', 'expected_bundle_id'} | ({'custom_destinations'} if operation == 'secure_check_compare' else set())
            if (set(value) != required | {'parameters'} or not isinstance(parameters, dict) or set(parameters) != expected
                    or not isinstance(parameters['path'], str) or not parameters['path'].startswith('/') or '\0' in parameters['path']
                    or not isinstance(parameters['expected_bundle_id'], str) or not PREPARED_PLAN_ID.fullmatch(parameters['expected_bundle_id'])
                    or (operation == 'secure_check_compare' and parameters['custom_destinations'] is not True)):
                raise ValueError('invalid secure Check request')
            path = parameters['path']
            include_secure = True
        elif operation in ("secure_restore_inventory", "ssh_restore_review"):
            parameters = value["parameters"]
            expected = {"path", "selection"} if operation == "ssh_restore_review" else {"path"}
            optional = {"ssh_approvals", "include_secure", "custom_destinations"} if operation == "ssh_restore_review" else set()
            if (set(value) != required | {"parameters"} or not isinstance(parameters, dict)
                    or not expected <= set(parameters) or set(parameters) - expected - optional):
                raise ValueError("invalid inventory request")
            path = parameters["path"]
            if not isinstance(path, str) or not path.startswith("/") or "\0" in path:
                raise ValueError("invalid Bundle path")
            include_secure = parameters.get('include_secure', False) if operation == 'ssh_restore_review' else True
            if (type(include_secure) is not bool or ('ssh_approvals' in parameters and parameters['ssh_approvals'] is not True)
                    or ('custom_destinations' in parameters and (not include_secure or parameters['custom_destinations'] is not True))):
                raise ValueError('invalid SSH review')
        elif operation in ("bundle_inspect", "restore_prepare", "restore_execute", "secure_restore_compare"):
            if set(value) != required | {"parameters"}:
                raise ValueError("invalid Bundle request")
            parameters = value["parameters"]
            expected = {"path"} if operation == "bundle_inspect" else {"path", "disabled_groups", "include_secure"}
            if operation in ("restore_execute", "secure_restore_compare"):
                expected = expected | {"expected_prepared_plan_id"}
            optional = ({'selection', 'installer_preparations'} if operation == 'restore_prepare' else
                        {'selection', 'secure_comparison', 'shell_script_ids', 'starship_activation_ids'} if operation == 'restore_execute' else
                        {'selection'} if operation == 'secure_restore_compare' else set())
            if operation != 'bundle_inspect':
                optional |= {'custom_destinations', 'ssh_approvals', 'shell_script_selection'}
            if not isinstance(parameters, dict) or not expected <= set(parameters) or set(parameters) - expected - optional:
                raise ValueError("invalid Bundle parameters")
            if 'installer_preparations' in parameters:
                approvals = parameters['installer_preparations']
                if (not isinstance(approvals, list) or not 1 <= len(approvals) <= 32 or
                        any(not isinstance(key, str) or not PREPARED_PLAN_ID.fullmatch(key) for key in approvals) or
                        len(set(approvals)) != len(approvals)):
                    raise ValueError('invalid installer consent')
            path = parameters["path"]
            if not isinstance(path, str) or not path.startswith("/") or "\0" in path:
                raise ValueError("invalid Bundle path")
            if operation in ("restore_prepare", "restore_execute", "secure_restore_compare"):
                disabled_groups = parameters["disabled_groups"]
                include_secure = parameters["include_secure"]
                if not isinstance(disabled_groups, list) or not all(isinstance(item, str) for item in disabled_groups) or type(include_secure) is not bool:
                    raise ValueError("invalid Restore selection types")
                if operation in ("restore_execute", "secure_restore_compare"):
                    expected_id = parameters["expected_prepared_plan_id"]
                    if not isinstance(expected_id, str) or not PREPARED_PLAN_ID.fullmatch(expected_id):
                        raise ValueError("invalid prepared plan ID")
                if operation == 'secure_restore_compare' and not include_secure:
                    raise ValueError('secure scope required')
                if 'ssh_approvals' in parameters and parameters['ssh_approvals'] is not True:
                    raise ValueError('invalid SSH approvals')
                if 'custom_destinations' in parameters and (not include_secure or parameters['custom_destinations'] is not True):
                    raise ValueError('invalid destinations')
                if 'secure_comparison' in parameters and (not include_secure or not valid_comparison(parameters['secure_comparison'])):
                    raise ValueError('invalid secure comparison')
        else:
            emit(1, "failed", operation_id, {"code": "unsupported_operation"})
            return 2
        if operation in ('capture_prepare', 'capture_execute', 'capture_script_inspect') and 'shell_script_paths' in parameters:
            paths = parameters['shell_script_paths']
            if (parameters.get('shell_script_policy') not in ('opaque-file-v4', 'opaque-file-v5') or not isinstance(paths, list)
                    or not 1 <= len(paths) <= (128 if parameters.get('shell_script_policy') == 'opaque-file-v5' else 16)
                    or any(not isinstance(path, str) or not path.startswith('/') or len(path.encode()) > 1024
                           or any(ord(c) < 32 or ord(c) == 127 for c in path) for path in paths)):
                raise ValueError('invalid manual script paths')
        if operation in ('capture_execute', 'restore_execute') and 'starship_activation_ids' in parameters:
            ids = parameters['starship_activation_ids']
            if (type(ids) is not list or len(ids) > 3 or
                    any(type(key) is not str or not re.fullmatch(r'shell-(?:fzf|zoxide|starship)-init:[0-9a-f]{64}', key) for key in ids) or
                    len({key.split(':')[0] for key in ids}) != len(ids)):
                raise ValueError('invalid_request')
        if operation in ('capture_execute', 'restore_execute') and 'shell_script_ids' in parameters:
            script_ids = parameters['shell_script_ids']
            if (not isinstance(script_ids, list) or len(script_ids) > (128 if operation == 'restore_execute' or parameters.get('shell_script_policy') == 'opaque-file-v5' else 16)
                    or any(not isinstance(key, str) or not PREPARED_PLAN_ID.fullmatch(key) for key in script_ids)
                    or len(set(script_ids)) != len(script_ids)):
                raise ValueError('invalid script consent')
        if operation in ('capture_prepare', 'capture_execute', 'restore_prepare', 'restore_execute', 'secure_restore_compare') and 'shell_script_selection' in parameters:
            selected_scripts = parameters['shell_script_selection']
            if (not isinstance(selected_scripts, list) or len(selected_scripts) > (128 if operation.startswith(('restore_', 'secure_restore_')) or parameters.get('shell_script_policy') == 'opaque-file-v5' else 16)
                    or any(not isinstance(key, str) or not PREPARED_PLAN_ID.fullmatch(key) for key in selected_scripts)
                    or len(set(selected_scripts)) != len(selected_scripts)):
                raise ValueError('invalid script selection')
    except (KeyError, ValueError, UnicodeError):
        emit(1, "failed", operation_id, {"code": "invalid_request"})
        return 2

    if channel is not None and operation != "capture_execute" and (operation not in ("restore_execute", "secure_restore_compare", "secure_restore_inventory", "ssh_restore_review", "secure_check_inventory", "secure_check_compare") or not include_secure):
        channel.close()
        channel = None
    emit(1, "started", operation_id)
    if operation in ('secure_check_inventory', 'secure_check_compare'):
        try:
            mapping = restore_destinations.operation_mapping(operation_id) if operation == 'secure_check_compare' else None
        except SecureError as exc:
            if channel is not None:
                channel.close()
            emit(2, 'failed', operation_id, dict(code=exc.code, read_only=True, publication_occurred=False, target_mutation_may_have_started=False))
            return 2
        return secure_check(operation_id, path, parameters['expected_bundle_id'], channel,
                            inventory=operation == 'secure_check_inventory', destinations=mapping)
    destinations = None
    ssh_approvals = None
    if operation in ('restore_prepare', 'restore_execute', 'secure_restore_compare', 'ssh_restore_review') and parameters.get('ssh_approvals'):
        try:
            ssh_approvals = ssh_resolution.operation_approvals(operation_id, review=operation == 'ssh_restore_review')
        except SecureError as exc:
            emit(2, 'failed', operation_id, {'code': exc.code})
            return 2
    if operation in ('restore_prepare', 'restore_execute', 'secure_restore_compare', 'ssh_restore_review') and parameters.get('custom_destinations'):
        try:
            destinations = restore_destinations.operation_mapping(operation_id)
            if not restore_destinations.selected_items(destinations):
                if operation in ('secure_restore_compare', 'ssh_restore_review'):
                    raise SecureError('secure_input_invalid')
                include_secure = False
                if channel is not None:
                    channel.close()
                    channel = None
        except SecureError as exc:
            emit(2, 'failed', operation_id, {'code': exc.code, 'publication_occurred': False,
                                           'target_mutation_may_have_started': False})
            return 2
    if operation == 'ssh_restore_review':
        sequence = 1
        def review_event(kind, data=None):
            nonlocal sequence
            sequence += 1
            emit(sequence, kind, operation_id, data)
        try:
            with restore_signals():
                result = ssh_review(operation_id, path, parameters['selection'], proposals=ssh_approvals,
                    destinations=destinations, channel=channel, event=review_event, include_secure=include_secure)
        except ExecuteFailed as exc:
            review_event('failed', dict(code=exc.code, **exc.facts))
        except SecureError as exc:
            review_event('failed', {'code': exc.code})
            return 130 if exc.code == 'secure_cancelled' else 2
        except Cancelled:
            review_event('failed', {'code': 'cancelled'})
            return 130
        except Exception:
            review_event('failed', {'code': 'ssh_review_unavailable'})
        else:
            # Only publish success after review staging and signal cleanup.
            review_event('result', result)
            review_event('completed')
            return 0
        return 2
    if operation == 'secure_restore_inventory':
        return secure_restore_compare(operation_id, path, [], None, {'categories': [], 'items': {}}, channel, inventory=True)
    if operation == "environment_compare":
        return environment_compare(operation_id, parameters, observation_report=observation_report)
    if operation in ('capture_prepare', 'capture_execute', 'capture_identity_inspect', 'capture_script_inspect'):
        from capture import capture, CaptureError
        sequence = 1
        def capture_event(kind, data=None):
            nonlocal sequence
            sequence += 1
            emit(sequence, kind, operation_id, data)
        parameters['_operation_id'] = operation_id
        try:
            with restore_signals():
                return capture(ROOT, operation, parameters, channel, capture_event)
        except CaptureError as exc:
            capture_event('failed', {'code': exc.code, 'publication_occurred': False})
            return 2
    if operation == 'secure_restore_compare':
        if len(disabled_groups) != len(set(disabled_groups)) or any(item not in bundle.GROUPS for item in disabled_groups):
            emit(2, 'failed', operation_id, {'code': 'invalid_selection'})
            return 2
        return secure_restore_compare(operation_id, path, disabled_groups, expected_id, parameters.get('selection'), channel, destinations, ssh_approvals=ssh_approvals, shell_script_selection=parameters.get('shell_script_selection'))
    if operation == "restore_execute":
        if len(disabled_groups) != len(set(disabled_groups)) or any(item not in bundle.GROUPS for item in disabled_groups):
            emit(2, "failed", operation_id, {"code": "invalid_selection",
                                               "publication_occurred": False,
                                               "target_mutation_may_have_started": False})
            return 2
        return restore_execute(operation_id, path, disabled_groups, include_secure, expected_id, channel, parameters.get("selection"), parameters.get("secure_comparison"), destinations, ssh_approvals, parameters.get("shell_script_ids", []), parameters.get('shell_script_selection'), parameters.get('starship_activation_ids', []))
    if operation == "capabilities":
        result = {
            "protocol_version": PROTOCOL_VERSION,
            "product_version": version,
            "features": {"ssh_identity_resolution": {"version": 1, "review": "ssh_restore_review", "max_items": 32}, "secure_restore_destinations": {"version": 1, "selection_version": 2, "inventory": "secure_restore_inventory", "max_items": 32}, "external_ssh_identities": {"version": 1, "destination": "ssh_directory", "max_items": 32}, "pkg_installer_preparation": {"version": 1}, "bundle_comparison": {"version": 1}, "homebrew_graceful_stop": {"version": 1}, "restore_selection": {"version": 1, "inventory": "bundle_inspect", "selection_modes": ["category", "items"]}},
            "operations": ["ssh_restore_review", "capabilities", "bundle_inspect", "restore_prepare", "restore_execute", "secure_restore_compare", "secure_restore_inventory", "capture_prepare", "capture_execute", "capture_identity_inspect", "capture_script_inspect", "environment_compare", "secure_check_inventory", "secure_check_compare"],
        }
        result['features']['shell_script_transfer'] = dict(version=5, policy='opaque-file-v5', legacy_policies=['opaque-file-v4'], inspection='capture_script_inspect', max_files=128, max_file_bytes=1048576, max_content_bytes=16777216, max_manifest_bytes=262144, request_manifest='shell-scripts-request.json')
        result['features']['secure_check'] = dict(version=1, inventory='secure_check_inventory', compare='secure_check_compare', selection_version=2, max_items=32, read_only=True)
        result['features']['homebrew_environment'] = dict(version=1, required_feature={'homebrew-environment': 1}, restore_supported=True)
        result['features']['shell_integrations'] = dict(version=1, required_feature={'shell-integrations': 1}, restore_supported=True)
        result['features']['starship'] = dict(version=1, required_feature={'starship': 1}, explicit_activation=True, restore_supported=True)
        result['features']['shell_completion'] = dict(version=1, required_feature={'shell-state': 4}, restore_supported=True)
        result['features']['shell_settings'] = dict(version=1, required_feature={'shell-state': 3}, restore_supported=True)
        result['features']['shell_environment_capture'] = dict(version=2, restore_supported=True, explicit_plaintext=True)
        result['features']['shell_functions_capture'] = dict(version=1, required_feature={'shell-state': 1},
            minimum_macos='14.4', explicit_items=True, mixed_legacy_selection=True, restore_supported=True)
        result['features']['shell_functions_restore'] = dict(version=1, predicate='function_definition',
            required_feature={'shell-state': 1}, minimum_macos='14.4', explicit_items=True,
            execution_tested=False, activation='unknown')
    else:
        try:
            if operation == "restore_prepare":
                if len(disabled_groups) != len(set(disabled_groups)) or any(item not in bundle.GROUPS for item in disabled_groups):
                    raise InvalidSelection()
                result = restore_prepare(path, disabled_groups, include_secure, parameters.get("selection"), parameters.get("installer_preparations"), destinations, ssh_approvals, parameters.get('shell_script_selection'))
            else:
                input_path = Path(path)
                mode = input_path.lstat().st_mode
                if not stat.S_ISREG(mode):
                    raise bundle.Invalid("unsafe Bundle input")
                source_identity = bundle.archive_read(input_path)
                result = bundle.inspect_bundle(input_path, os.environ["HOME"])
                if result.get('restore_supported') is not False:
                    result["restore_selection"], _ = restore_selection.inventory(bundle.validate_archive(input_path))
                if bundle.archive_read(input_path) != source_identity:
                    raise ExecuteFailed('bundle_invalid', **freshness('bundle'))
        except SecureError as exc:
            emit(2, "failed", operation_id, {"code": exc.code})
            return 2
        except ExecuteFailed as exc:
            data = {"code": exc.code, **exc.facts}
            if exc.code == 'pkg_preparation_failed' and exc.diagnostic:
                data['diagnostic'] = exc.diagnostic
            emit(2, "failed", operation_id, data)
            return 2
        except RecoveryRequired:
            emit(2, "failed", operation_id, {"code": "recovery_required"})
            return 2
        except InvalidSelection:
            emit(2, "failed", operation_id, {"code": "invalid_selection"})
            return 2
        except bundle.WorkspaceSelectionInvalid as exc:
            emit(2, "failed", operation_id, {"code": exc.code})
            return 2
        except PreviewFailed as exc:
            emit(2, "failed", operation_id, {"code": "preview_failed", **exc.facts})
            return 2
        except Cancelled:
            emit(2, "failed", operation_id, {"code": "cancelled"})
            return 130
        except bundle.Unsupported:
            emit(2, "failed", operation_id, {"code": "unsupported_bundle"})
            return 2
        except (FileNotFoundError, PermissionError) as exc:
            emit(2, "failed", operation_id, {"code": source_failure(exc, path)})
            return 2
        except (bundle.Invalid, tarfile.TarError, ValueError, TypeError, KeyError, UnicodeError):
            emit(2, "failed", operation_id, {"code": "bundle_invalid"})
            return 2
        except Exception:
            emit(2, "failed", operation_id, {"code": "internal_error"})
            return 2
    emit(2, "result", operation_id, result)
    emit(3, "completed", operation_id)
    return 0


if __name__ == "__main__":
    channel = launch_channel(sys.argv[2:])
    try:
        result = main(sys.argv[1], channel)
    finally:
        if channel is not None:
            channel.close()
    sys.exit(result)
