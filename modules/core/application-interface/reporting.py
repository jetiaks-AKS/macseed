"""Privacy projection of production records, never a state observer."""
import sys
sys.dont_write_bytecode = True

import fcntl
import hashlib
import json
import os
import re
import stat
import tempfile
from contextlib import contextmanager

OBSERVATION_REPORT = 'MACSEED_OBSERVATION_REPORT'
OBSERVATION_REASONS = frozenset({'external_observation_process', 'external_observation_launch',
    'external_observation_failed', 'external_observation_deadline', 'external_observation_limit',
    'external_observation_worker', 'external_observation_unquiescent', 'external_observation_native'})


OBSERVATION_BYTES = 32768
OBSERVATION_ROWS = 64
OBSERVATION_TOOLS = {
    'brew': ('homebrew', 'read'), 'git': ('git', 'repository'),
    'code': ('vscode', 'extensions'), 'defaults': ('defaults', 'preference'),
    'ssh': ('ssh', 'configuration'), 'ssh-keygen': ('ssh', 'dependency'),
    'zsh': ('shell', 'declaration'), 'sw_vers': ('system', 'version'),
    'pkgutil': ('system', 'inventory'),
}
BREW_PROBES = {'--version': 'version', '--prefix': 'prefix', 'list': 'inventory',
               'info': 'metadata', 'help': 'capability'}
OBSERVATION_DOMAINS = {'homebrew-packages', 'homebrew-casks', 'git-repositories',
    'git-configuration', 'vscode-extensions', 'ssh-configuration', 'shell-zsh',
    'macos-finder', 'macos-dock', 'macos-keyboard', 'macos-trackpad', 'macos-windows', 'macos-screenshots'}


@contextmanager
def observation_reporting():
    """Only private operation scratch. Failure to allocate it is not a failed read."""
    os.environ.pop(OBSERVATION_REPORT, None)
    directory = None
    report = None
    try:
        try:
            directory = tempfile.TemporaryDirectory(prefix='macseed-observation-', dir='/private/tmp')
            path = os.path.join(directory.name, 'failures.jsonl')
            descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            os.close(descriptor)
            os.environ[OBSERVATION_REPORT] = path
            report = path
        except OSError:
            pass
        yield report
    finally:
        os.environ.pop(OBSERVATION_REPORT, None)
        if directory is not None:
            try:
                directory.cleanup()
            except OSError:
                pass  # Never replace an already emitted terminal with a cleanup exception.


def observation_context(command):
    name = os.path.basename(command[0])
    tool, probe = OBSERVATION_TOOLS.get(name, ('other', 'read'))
    args = command[1:]
    context = {}
    if name == 'brew':
        probe = BREW_PROBES.get(args[0] if args else '', 'read')
        if ('--cask' in args) != ('--formula' in args):
            context['domain'] = 'homebrew-casks' if '--cask' in args else 'homebrew-packages'
    elif name == 'git':
        if 'config' in args:
            probe = 'configuration'
        elif '-C' in args:
            context['domain'] = 'git-repositories'
    elif name == 'code' and '--list-extensions' in args:
        context['domain'] = 'vscode-extensions'
    elif name == 'bash' and len(args) >= 3 and args[1] in ('--observe-config', '--capture-serialize'):
        category = 'macos-' + str(args[2])
        if category in OBSERVATION_DOMAINS:
            tool, probe, context['domain'] = 'defaults', 'preference', category
    return dict(tool=tool, probe=probe, **context)


def _private_file(descriptor):
    info = os.fstat(descriptor)
    if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid()
            or info.st_mode & 0o077 or info.st_nlink != 1):
        raise OSError('unsafe observation storage')
    return info


def observation_failure(command, reason, elapsed, native_status, quiescent):
    """No argv, paths, output, environment or exception text cross this boundary."""
    path = os.environ.get(OBSERVATION_REPORT)
    if not path or reason not in OBSERVATION_REASONS:
        return
    value = dict(observation_context(command), reason=reason, phase='observation',
                 duration_ms=min(1_000_000_000, max(0, int(elapsed * 1000))), quiescent=quiescent)
    if native_status is not None:
        value['native_exit_code' if native_status >= 0 else 'native_signal'] = abs(native_status)
    raw = (json.dumps(value, separators=(',', ':')) + '\n').encode()
    try:
        descriptor = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_NOFOLLOW | os.O_NONBLOCK)
        try:
            fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
            size = _private_file(descriptor).st_size
            if size > OBSERVATION_BYTES:
                return
            # Reserve one sentinel byte for an explicit storage cap.
            if size + len(raw) > OBSERVATION_BYTES:
                raw = b' ' * (OBSERVATION_BYTES + 1 - size)
            if os.write(descriptor, raw) != len(raw):
                raise OSError('short observation write')
        finally:
            os.close(descriptor)
    except OSError:
        try:
            os.close(os.open(path + '.incomplete', os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600))
        except OSError:
            pass  # Best effort only. Never change the actual observation outcome.


def unique_report_fields(pairs):
    value = dict(pairs)
    if len(value) != len(pairs):
        raise ValueError('duplicate evidence key')
    return value


def _valid_observation(value):
    return (isinstance(value, dict) and
            set(value) <= {'tool', 'probe', 'domain', 'reason', 'phase', 'duration_ms', 'quiescent',
                           'native_exit_code', 'native_signal'}
            and value.get('tool') in {'other', *(v[0] for v in OBSERVATION_TOOLS.values())}
            and value.get('probe') in {'read', *BREW_PROBES.values(), *(v[1] for v in OBSERVATION_TOOLS.values())}
            and ('domain' not in value or value['domain'] in OBSERVATION_DOMAINS)
            and value.get('reason') in OBSERVATION_REASONS and value.get('phase') == 'observation'
            and type(value.get('quiescent')) is bool
            and type(value.get('duration_ms')) is int and 0 <= value['duration_ms'] <= 1_000_000_000
            and not ('native_signal' in value and 'native_exit_code' in value)
            and all(type(value[k]) is int and (1 if k == 'native_signal' else 0) <= value[k] <= 255
                    for k in ('native_exit_code', 'native_signal') if k in value))


def observation_evidence():
    path = os.environ.get(OBSERVATION_REPORT)
    if not path:
        return {'observation_status': 'unavailable'}
    facts = {}
    if os.path.lexists(path + '.logger-failed'):
        facts['technical_log_unavailable'] = True
    try:
        descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(descriptor, 'rb') as stream:
            _private_file(descriptor)
            data = stream.read(OBSERVATION_BYTES + 1)
    except OSError:
        return dict(facts, observation_status='unavailable')
    rows = []
    lines = data[:OBSERVATION_BYTES].split(b'\n')
    truncated = len(data) > OBSERVATION_BYTES or len(lines) - 1 > OBSERVATION_ROWS
    damaged = bool(lines[-1]) and len(data) <= OBSERVATION_BYTES
    for line in lines[:-1][:OBSERVATION_ROWS]:
        try:
            value = json.loads(line.decode('utf-8'), object_pairs_hook=unique_report_fields)
            if _valid_observation(value):
                rows.append(value)
            else:
                damaged = True
        except (ValueError, TypeError, RecursionError):
            damaged = True
    if rows:
        facts['observation_diagnostics'] = rows
    if damaged:
        facts['observation_damaged'] = True
    if truncated:
        facts['observation_truncated'] = True
    if damaged or truncated or os.path.lexists(path + '.incomplete'):
        facts['observation_status'] = ('partial' if damaged and rows else 'invalid' if damaged
                                       else 'truncated' if truncated else 'partial')
    return facts


def observation_failures():
    return observation_evidence().get('observation_diagnostics', [])


MAX_RECORDS = 8192
MAX_LINE = 4096
MODULES = {
    'bootstrap_workspace': 'workspace', 'bundle_restore_prerequisites': 'ssh-prerequisites',
    'configure_bs_launcher': 'launcher', 'configure_git': 'git-configuration',
    'install_brew_packages': 'homebrew-packages', 'install_brew_casks': 'homebrew-casks',
    'install_appstore_apps': 'app-store', 'install_vscode_extensions': 'vscode-extensions',
    'apply_vscode_settings': 'vscode-settings', 'bootstrap_zsh': 'shell-zsh',
    'bootstrap_ssh_configuration': 'ssh-configuration',
    'verification_run': 'verification', 'check_finder': 'macos-finder', 'check_dock': 'macos-dock', 'check_windows': 'macos-windows',
    'check_keyboard': 'macos-keyboard', 'check_trackpad': 'macos-trackpad', 'check_screenshots': 'macos-screenshots',
}
PUBLIC_ITEMS = {'homebrew-packages', 'homebrew-casks', 'app-store', 'vscode-extensions',
                'git-configuration', 'macos-finder', 'macos-dock', 'macos-windows',
                'macos-keyboard', 'macos-trackpad', 'macos-screenshots'}


def opaque(subject):
    return 'opaque:' + hashlib.sha256(subject.encode()).hexdigest()


def item(domain, subject):
    if domain == 'shell-zsh' and re.fullmatch(r'shell-(?:alias|script|function|variable|path-operation|initializer|fzf-init|zoxide-init|starship-init|starship-config|setting):[0-9a-f]{64}', subject):
        return subject
    if domain == 'ssh-configuration' and subject == 'identity-references':
        return subject  # A public coverage label, never a Host or private path.
    if domain == 'vscode-workspaces' and re.fullmatch(r'workspace-[0-9a-f]{64}', subject):
        return subject
    if subject in {'scope', 'secure-selection', 'settings.json', 'config', 'zshrc', 'execute', 'bootstrap'}:
        return subject
    if domain in PUBLIC_ITEMS and re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.+@/ -]{0,255}', subject):
        return subject
    if domain == 'workspace-folders' and not subject.startswith('/') and not re.search(r'[\x00-\x1f\x7f:@]', subject):
        return subject
    return opaque(subject)


# An operation row names one owner. Module and orchestration summaries have no
# authority to invent the cause or the object affected by that operation.
def operation_evidence(record):
    domain, action = record['domain'], record['action']
    reason, outcome = record['reason'], record['outcome']
    failed = outcome == 'failure'
    facts = {}
    markers = set(record.pop('publication_steps', '').split())
    if domain == 'vscode-settings' and markers:
        for key in ('directory_created', 'backup_published', 'target_published', 'postcheck_failed'):
            if key in markers:
                facts[key] = True
        scope = ('target' if 'target_attempt' in markers else
                 'backup' if 'backup_attempt' in markers else 'directory')
        committed = scope + '_published' in markers or (scope == 'directory' and 'directory_created' in markers)
        status = ('committed' if committed else 'not_committed' if reason and
                  reason.startswith('vscode_settings_staging_') else 'unknown')
        facts.update(effect_scope=scope, effect_status=status)
    if domain == 'shell-zsh' and reason == 'shell_completion_transition_verified':
        facts.update(freshness_check='shell_observation', delta_class='operation_induced',
                     evidence_status='available', severity='info', phase='validation')
    if action == 'create_directory' and outcome == 'success':
        facts.update(effect_scope='directory', effect_status='committed', directory_created=True)
    if domain in OBSERVATION_DOMAINS and domain.startswith('macos-') and outcome == 'success':
        if action in ('set_preference', 'restart_process'):
            facts.update(effect_scope='restart' if action == 'restart_process' else 'target',
                         effect_status='committed')
    if not failed and outcome != 'skipped':
        return facts
    if reason in ('manual_installation_required', None) and not failed:
        return facts
    phase, cause = ('validation', 'prerequisite') if outcome == 'skipped' else ('apply', 'execution')
    if reason == 'invalid_input':
        phase, cause = 'validation', 'invalid_input'
    elif reason in ('target_conflict', 'secure_target_conflict', 'target_or_source_conflict',
                    'cask_target_conflict', 'launcher_destination_conflict',
                    'shell_preflight_target_conflict', 'vscode_settings_unsafe_backup_permissions'):
        phase, cause = 'validation', 'target_conflict'
    elif reason in ('editor_unavailable', 'cask_rosetta_required', 'cask_authorization_required',
                    'dependency_failed', 'dependency_unavailable', 'prerequisite_unmet',
                    'shell_preflight_completion_install_unverified', 'vscode_settings_recovery_pending'):
        phase, cause = 'validation', 'prerequisite'
    elif reason in ('observation_failed', 'observation_unavailable', 'dependency_observation_failed',
                    'progress_observation_failed', 'launcher_inspection_failed', 'shell_preflight_observation_failed'):
        phase, cause = 'observation', 'observation_unavailable'
    elif reason in ('cask_execution_requirements_unsupported', 'vscode_settings_unsupported_metadata',
                    'shell_preflight_unsupported_metadata'):
        phase, cause = 'validation', 'unsupported'
    elif reason == 'restart_failed':
        cause = 'restart'
        facts.update(effect_scope='restart', effect_status='failed')
    elif reason in ('postcondition_failed', 'launcher_verification_failed') or facts.get('postcheck_failed'):
        phase, cause = 'post_apply', 'postcondition'
        facts['postcheck_failed'] = True
    elif reason in ('vscode_quiescence_unconfirmed', 'vscode_lifecycle_state_failed', 'privileged_lifecycle_unknown', 'ssh_publication_uncertain', 'vscode_settings_exchange_uncertain',
                    'vscode_settings_publication_uncertain', 'shell_exchange_publication_uncertain'):
        cause = 'uncertain'
    elif reason == 'publication_failed' or (domain in ('shell-zsh', 'vscode-settings') and
            reason and reason.startswith(('shell_staging_', 'shell_exchange_', 'vscode_settings_staging_'))):
        phase, cause = 'publication', 'publication'
    elif reason and reason.startswith(('shell_verification_', 'vscode_settings_verification_')):
        phase, cause = 'post_apply', 'postcondition'
    if reason in ('target_changed', 'shell_preflight_target_changed', 'shell_preflight_completion_install_unverified',
                  'shell_staging_target_changed', 'shell_exchange_target_changed', 'shell_verification_target_changed',
                  'vscode_settings_target_changed', 'vscode_settings_staging_target_changed',
                  'vscode_settings_verification_target_changed', 'homebrew_precondition_changed'):
        if cause != 'prerequisite':
            cause = 'freshness'
        if phase == 'apply':
            phase = 'validation'
        facts.update(freshness_check='shell_observation' if domain == 'shell-zsh' else 'input_recheck',
                     delta_class='unclassified', evidence_status='available')
    if domain == 'vscode-settings' and facts.get('postcheck_failed'):
        phase = 'post_apply'
    if domain in OBSERVATION_DOMAINS and domain.startswith('macos-') and action == 'verify' and reason == 'observation_failed':
        # The defaults writer returned success before the owned recheck failed.
        phase = 'post_apply'
        facts.update(effect_scope='target', effect_status='committed', postcheck_failed=True)
    if domain == 'ssh-configuration' and reason == 'ssh_publication_uncertain':
        facts.update(effect_scope='target', effect_status='unknown')
    if action in ('install', 'reinstall', 'clone') and failed and cause in ('execution', 'uncertain'):
        facts.update(effect_scope='external', effect_status='unknown')
    if action in ('create_directory', 'set_preference') and failed:
        facts.update(effect_scope='directory' if action == 'create_directory' else 'target',
                     effect_status='committed' if cause == 'postcondition' else 'unknown')
    facts.update(phase=phase, failure_class=cause, severity='error' if failed else 'warning')
    return facts


def valid_steps(domain, steps):
    if domain != 'vscode-settings' or not isinstance(steps, str) or not 0 < len(steps) <= 192:
        return False
    # Accept only ordered prefixes. A failed stage may have no receipt.
    remaining = steps.split(' ')
    for _ in range(4):  # Library / Application Support / Code / User
        if remaining and remaining[0] == 'directory_created':
            remaining.pop(0)
    for scope in ('backup', 'target'):
        if remaining and remaining[0] == scope + '_attempt':
            remaining.pop(0)
            if not remaining:
                return True
            if remaining.pop(0) != scope + '_published':
                return False
            if remaining == ['postcheck_failed']:
                return True
    return not remaining


def project(fields):
    kind, *values = fields
    def token(value):
        return value if re.fullmatch(r'[a-z][a-z0-9_-]{0,63}', value) else 'redacted'
    if kind == 'comparison_summary':
        status, verdict, incomplete, *counts = values
        verdicts = {'Comparison incomplete': 'incomplete', 'Differences detected': 'differences_detected',
                    'No differences detected': 'no_differences_detected', 'No comparable requirements': 'no_comparable_requirements'}
        return {'kind': kind, 'status': status, 'verdict': verdicts[verdict],
                'also_incomplete': incomplete == 'true',
                'counts': dict(zip(('matching', 'missing', 'differing', 'unverified', 'unsupported',
                                    'unresolved', 'extra', 'unknown_difference'), map(int, counts)))}
    if kind == 'extra_status':
        domain, state, count, reason = values
        return {'kind': kind, 'domain': token(domain), 'status': token(state),
                'count': int(count) if count else None, 'reason': token(reason) if reason else None}
    if kind == 'extra':
        domain, subject = values
        return {'kind': kind, 'domain': token(domain), 'item_id': item(domain, subject)}
    if kind == 'comparison':
        reference, domain, subject, category, reason, phase, support = values
        return {'kind': kind, 'record_id': reference, 'domain': token(domain), 'item_id': item(domain, subject),
                'comparison_kind': token(category), 'reason': token(reason) if reason else None,
                'phase': token(phase) if phase else None, 'support': token(support)}
    if kind == 'item':
        domain, subject, action, state, reason = values
        return {'kind': 'lifecycle', 'domain': token(domain), 'item_id': item(domain, subject),
                'action': token(action), 'state': token(state), 'reason': token(reason) if reason else None}
    if kind == 'module':
        function, phase, result, changed = values
        domain = MODULES.get(function)
        if domain is None:
            return None
        state = phase if phase != 'finished' else (
            'failed' if result not in ('0', '1') else 'warning' if result == '1' else
            'changed' if changed == 'true' else 'already_satisfied')
        return {'kind': 'lifecycle', 'domain': domain, 'item_id': 'scope',
                'action': 'verify' if domain == 'verification' else 'restore', 'state': state,
                'changed': changed == 'true',
                'reason': 'module_failed' if state == 'failed' else 'module_warning' if state == 'warning' else None}
    if kind == 'reporting_failed':
        return {'kind': 'reporting_failed'}
    if kind == 'truncated':
        return {'kind': 'truncated'}
    if kind == 'complete':
        return {'kind': 'details_complete'}
    if kind == 'diagnostic':
        owner, code, severity, phase = values
        return {'kind': kind, 'record_id': owner, 'code': token(code), 'severity': token(severity), 'phase': token(phase)}
    reference, domain, subject, *values = values
    result = {'kind': kind, 'record_id': reference, 'domain': domain, 'item_id': item(domain, subject)}
    if kind == 'verification':
        predicate, conformity, support, observed = values
        result.update(predicate=token(predicate), conformity=token(conformity), support=token(support), observed_at=observed or None)
    elif kind == 'coverage':
        disposition, source_status = values
        if disposition == 'excluded' and os.environ.get('MACSEED_APPLICATION_COMPARE') != 'true':
            return None
        result.update(disposition=disposition, source_status=source_status)
    elif kind == 'operation':
        action, outcome, reason, *native = values
        result.update(action=token(action), outcome=token(outcome), reason=token(reason) if reason else None)
        if len(native) > 2:
            raise ValueError('invalid operation evidence')
        if len(native) == 2 and native[1]:
            if not valid_steps(domain, native[1]):
                raise ValueError('invalid publication steps')
            result['publication_steps'] = native[1]
        if native and native[0]:
            if not native[0].isascii() or not native[0].isdigit() or not 0 <= int(native[0]) <= 255:
                raise ValueError('invalid native exit')
            result['native_exit_code'] = int(native[0])
    else:
        raise ValueError('unknown record')
    return result


if __name__ == '__main__':
    fields = sys.stdin.buffer.read(16384).decode().split('\0')
    if fields[-1] != '':
        sys.exit(2)
    record = project(fields[:-1])
    if record is not None:
        raw = json.dumps(record, ensure_ascii=True, separators=(',', ':'))
        if len(raw) + 1 > MAX_LINE:
            sys.exit(2)
        print(raw, flush=True)
