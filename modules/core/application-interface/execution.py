"""Owned, non-interactive production subprocess for future Core execution."""

import os
import json
import re
import select
from pathlib import Path
import sys

sys.dont_write_bytecode = True

sys.path.insert(0, str(Path(__file__).resolve().parent))
from reporting import MAX_LINE, MAX_RECORDS, item
import signal
import stat
import subprocess
import tempfile
import time
from item_execution import ProcessTree, process_table
from external_state import Lifecycle, ExternalStateUnavailable, collected_cask, read_state, traversal_marker


class ProcessObservationUnavailable(Exception):
    """The required read-only process observer could not run before Bootstrap."""


class OwnedBootstrap:
    def __init__(self, root, environment, secure_evidence=None, on_record=None, identities=None, mode="--bootstrap", skipped_casks=None, cask_plans=None, graceful_control=None, ssh_evidence=None, recovery_lease=None, admission=()):
        if mode not in {"--bootstrap", "--application-compare"}:
            raise ValueError("unsupported owned mode")
        # Both execution and read-only Comparison must account for child workers.
        try:
            process_table()
        except (OSError, subprocess.SubprocessError, ValueError) as exc:
            raise ProcessObservationUnavailable() from exc
        read_fd, write_fd = os.pipe()
        verification_read, verification_write = os.pipe()
        report_read, report_write = os.pipe()
        self.mode = mode
        self.observation_deadline = time.monotonic() + 900 if (
            mode == '--application-compare' or environment.get('MACSEED_APPLICATION_SECURE_VERIFY_ONLY') == 'true') else None
        self.mutating = mode == '--bootstrap' and environment.get('MACSEED_APPLICATION_SECURE_VERIFY_ONLY') != 'true'
        self.execution_deadline = time.monotonic() + 86400
        self.comparison = None
        self.comparison_records = []
        self.extra_status = []
        self.extra_records = []
        self.report_fd = report_read
        os.set_blocking(report_read, False)
        self.on_record = on_record
        self.identities = identities or {}
        self.details = {"status": "partial", "verification_records": [], "coverage_records": [],
                        "operation_records": [], "diagnostics": [], "module_outcomes": []}
        self.report_buffer = b""
        self.report_count = 0
        self.reporting_invalid = False
        self.item_state = tempfile.TemporaryDirectory(prefix='macseed-items-', dir='/private/tmp')
        os.chmod(self.item_state.name, 0o700)
        self.item_state_identity = os.lstat(self.item_state.name)
        self.graceful = graceful_control
        self.owns_graceful = graceful_control is None
        if self.graceful is not None:
            from homebrew_stop import KEY
            environment = dict(environment, **{KEY: str(self.graceful.state.path)})
        if self.graceful is None and mode == '--bootstrap' and environment.get('MACSEED_GRACEFUL_FD'):
            from homebrew_stop import Controller, KEY
            self.graceful = Controller(self.item_state.name, int(environment['MACSEED_GRACEFUL_FD']))
            environment = dict(environment, **{KEY: str(self.graceful.state.path)})
        child_env = dict(environment)
        child_env.update(MACSEED_APPLICATION_EXECUTION="true", MACSEED_ITEM_STATE_DIR=self.item_state.name,
                         MACSEED_EXECUTION_SIGNAL_FD=str(write_fd),
                         MACSEED_VERIFICATION_FD=str(verification_write),
                         MACSEED_REPORT_FD=str(report_write), MACSEED_REPORT_COUNT="0", MACSEED_REPORT_INVALID="false")
        receipt = None
        self.external_lifecycle = None
        descriptors = (write_fd, verification_write, report_write)
        for key in ('MACSEED_CONFIG_FD', 'MACSEED_TARGET_FD'):
            child_env.pop(key, None)
        if admission:
            child_env['MACSEED_CONFIG_FD'], child_env['MACSEED_TARGET_FD'] = map(str, admission)
            descriptors += admission
        if secure_evidence is not None:
            raw, attempt, status = secure_evidence
            receipt = tempfile.TemporaryFile(dir='/private/tmp')
            receipt.write(raw)
            receipt.seek(0)
            child_env.update(MACSEED_SECURE_EVIDENCE_FD=str(receipt.fileno()),
                             MACSEED_SECURE_ATTEMPT=attempt, MACSEED_SECURE_EXIT=str(status))
            descriptors += (receipt.fileno(),)
        try:
            if ssh_evidence is not None:
                from restore_resolution import write_context
                context, original = ssh_evidence
                write_context(self.item_state.name, original, context)
            skipped_file = Path(self.item_state.name) / 'skipped-casks.json'
            descriptor = os.open(skipped_file, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(descriptor, 'w') as stream:
                json.dump(skipped_casks or [], stream)
            descriptor = os.open(Path(self.item_state.name) / 'prepared-casks.json', os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(descriptor, 'w') as stream:
                json.dump(cask_plans or {}, stream)
            if self.mutating:
                from external_state import KEY
                if recovery_lease is None:
                    self.external_lifecycle = Lifecycle(environment.get('HOME')).__enter__()
                else:
                    if not recovery_lease.owns_active():
                        raise ExternalStateUnavailable()
                    self.external_lifecycle = recovery_lease
                child_env[KEY] = str(self.external_lifecycle.descriptor)
                child_env['MACSEED_PUBLICATION_OWNER'] = self.external_lifecycle.value['owner']
                descriptors += (self.external_lifecycle.descriptor,)
            self.process = subprocess.Popen(
                ["./bootstrap.sh", mode], cwd=root, env=child_env,
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL, start_new_session=True,
                pass_fds=descriptors)
        except BaseException:
            if self.external_lifecycle is not None:
                # Failed/ambiguous launch retains write-ahead evidence.
                self.external_lifecycle.__exit__(None, None, None)
                self.external_lifecycle = None
            if mode == "--application-compare" and getattr(self, "process", None) is not None:
                try:
                    os.killpg(self.process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                self.process.wait(timeout=1)
            self._clean_item_state()
            if receipt is not None:
                receipt.close()
            os.close(read_fd)
            os.close(write_fd)
            os.close(verification_read)
            os.close(verification_write)
            os.close(report_read)
            os.close(report_write)
            raise
        if receipt is not None:
            receipt.close()
        os.close(write_fd)
        os.close(verification_write)
        os.close(report_write)
        self.signal_fd = read_fd
        self.verification_fd = verification_read
        self.tree = ProcessTree(self.process.pid, initialize=False)
        self.last_tree_scan = time.monotonic() - .5
        self.mutation_may_have_started = False
        self.verification = None

    def _owns_item_state(self):
        try:
            current = os.lstat(self.item_state.name)
        except OSError:
            return False
        return (os.path.samestat(current, self.item_state_identity) and
                current.st_uid == os.getuid() and current.st_mode == stat.S_IFDIR | 0o700)

    def _clean_item_state(self):
        if self._owns_item_state():
            self.item_state.cleanup()
        else:
            # TemporaryDirectory would otherwise delete the replacement on GC.
            self.item_state._finalizer.detach()

    def _record(self, record):
        if getattr(self, "mode", None) == "--application-compare" and isinstance(record, dict) and record.get("kind") in {
                "comparison", "comparison_summary", "extra", "extra_status"}:
            # Already privacy-projected by reporting.py, on an owned private FD.
            self.report_count += 1
            if self.report_count > MAX_RECORDS:
                self.details["status"] = "truncated"
                return
            kind = record["kind"]
            schemas = {
                "comparison": {"record_id", "domain", "item_id", "comparison_kind", "reason", "phase", "support"},
                "extra": {"domain", "item_id"},
                "extra_status": {"domain", "status", "count", "reason"},
                "comparison_summary": {"status", "verdict", "also_incomplete", "counts"},
            }
            if set(record) != schemas[kind] | {"kind"}:
                self.reporting_invalid = True
                return
            if kind == "comparison_summary":
                counts = record["counts"]
                if (record["status"] not in {"complete", "incomplete"} or record["verdict"] not in {
                        "incomplete", "differences_detected", "no_differences_detected", "no_comparable_requirements"} or
                        type(record["also_incomplete"]) is not bool or not isinstance(counts, dict) or
                        set(counts) != {"matching", "missing", "differing", "unverified", "unsupported", "unresolved", "extra", "unknown_difference"} or
                        any(type(value) is not int or value < 0 for value in counts.values())):
                    self.reporting_invalid = True
                    return
            else:
                for key in ("domain", "reason", "phase", "support", "status", "comparison_kind"):
                    value = record.get(key)
                    if value is not None and (not isinstance(value, str) or not re.fullmatch(r"[a-z][a-z0-9_-]{0,63}", value)):
                        self.reporting_invalid = True
                        return
                if kind == "comparison" and (not re.fullmatch(r"v:[0-9]+", str(record["record_id"])) or
                        record["comparison_kind"] not in {"matching", "missing", "differing", "unverified"} or
                        record["support"] not in {"supported", "unsupported"}):
                    self.reporting_invalid = True
                    return
                if kind == "extra_status" and (record["status"] not in {"available", "unavailable", "not_applicable"} or
                        record["count"] is not None and (type(record["count"]) is not int or record["count"] < 0)):
                    self.reporting_invalid = True
                    return
                if "item_id" in record:
                    identity = record["item_id"]
                    if not isinstance(identity, str):
                        self.reporting_invalid = True
                        return
                    if not re.fullmatch(r"opaque:[0-9a-f]{64}", identity):
                        record["item_id"] = item(record["domain"], identity)
            record.pop("kind")
            if kind == "comparison_summary":
                self.comparison = record
            else:
                bucket = {"comparison": self.comparison_records, "extra": self.extra_records,
                          "extra_status": self.extra_status}[kind]
                bucket.append(record)
            return
        if not isinstance(record, dict) or record.get("kind") not in {
                "lifecycle", "operation", "verification", "coverage", "diagnostic", "details_complete", "truncated", "reporting_failed"}:
            self.reporting_invalid = True
            return
        if record["kind"] == "reporting_failed":
            self.reporting_invalid = True
            self.details["status"] = "invalid"
            return
        fields = {
            "lifecycle": {"domain", "item_id", "action", "state", "reason", "changed"},
            "operation": {"record_id", "domain", "item_id", "action", "outcome", "reason", "native_exit_code"},
            "verification": {"record_id", "domain", "item_id", "predicate", "conformity", "support", "observed_at"},
            "coverage": {"record_id", "domain", "item_id", "disposition", "source_status"},
            "diagnostic": {"record_id", "code", "severity", "phase"},
            "details_complete": set(), "truncated": set(),
        }
        required = fields[record["kind"]] - {"changed", "native_exit_code"}
        if not required <= set(record) or set(record) - {"kind"} - fields[record["kind"]]:
            self.reporting_invalid = True
            return
        for key, value in record.items():
            if key == 'native_exit_code' and (type(value) is not int or not 0 <= value <= 255):
                self.reporting_invalid = True
                return
            if key in {"kind", "domain", "action", "state", "outcome", "predicate", "conformity",
                       "support", "disposition", "source_status", "code", "severity", "phase", "reason"}:
                if value is not None and (not isinstance(value, str) or not re.fullmatch(r"[a-z][a-z0-9_-]{0,63}", value)):
                    self.reporting_invalid = True
                    return
        if "record_id" in record and (not isinstance(record["record_id"], str) or not
                re.fullmatch(r"(?:[vco]:[0-9]+|run|[0-9]+)", record["record_id"])):
            self.reporting_invalid = True
            return
        observed = record.get("observed_at")
        if observed is not None and (not isinstance(observed, str) or not
                re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z", observed)):
            self.reporting_invalid = True
            return
        if "domain" in record:
            if not isinstance(record.get("item_id"), str):
                self.reporting_invalid = True
                return
            identity = record["item_id"]
            if not re.fullmatch(r"opaque:[0-9a-f]{64}", identity):
                record["item_id"] = item(record["domain"], identity)
        self.report_count += 1
        if self.report_count > MAX_RECORDS or record["kind"] == "truncated":
            self.details["status"] = "truncated"
            return
        if record["kind"] == "details_complete":
            if self.details["status"] != "truncated":
                self.details["status"] = "complete"
            return
        domain = record.get("domain")
        identity = record.get("item_id")
        if domain == "git-repositories":
            record["item_id"] = self.identities.get(identity, identity)
        if domain == "ssh-identities":
            record["domain"] = "secure-ssh-identities"
        kind = record.pop("kind")
        bucket = {"verification": "verification_records", "coverage": "coverage_records",
                  "operation": "operation_records", "diagnostic": "diagnostics"}.get(kind)
        if bucket:
            self.details[bucket].append(record)
        elif kind == "lifecycle" and record.get("state") not in ("started", "applying", "verifying"):
            self.details["module_outcomes"].append(record)
        if self.on_record:
            self.on_record(kind, record)

    def _drain(self):
        if self.report_fd is None:
            return
        for _ in range(32):
            try:
                data = os.read(self.report_fd, 65536)
            except BlockingIOError:
                break
            if not data:
                os.close(self.report_fd)
                self.report_fd = None
                if self.report_buffer:
                    self.reporting_invalid = True
                break
            self.report_buffer += data
            while b"\n" in self.report_buffer:
                line, self.report_buffer = self.report_buffer.split(b"\n", 1)
                if len(line) > MAX_LINE:
                    self.reporting_invalid = True
                    continue
                try:
                    self._record(json.loads(line))
                except (ValueError, TypeError, KeyError):
                    self.reporting_invalid = True
            if len(self.report_buffer) > MAX_LINE:
                self.reporting_invalid = True
                self.report_buffer = b""
        if self.reporting_invalid:
            self.details["status"] = "invalid"

    def _collect(self, confirmed=False):
        owned_items = self._owns_item_state()
        independent_unknown = getattr(self, 'unknown_consequences', False) or not owned_items
        marker_present = False
        cause = None
        traversal = False
        if owned_items:
            try:
                items = os.open(self.item_state.name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
                try:
                    if not os.path.samestat(os.fstat(items), self.item_state_identity):
                        raise ValueError('item directory changed')
                    try:
                        cause = read_state(items, 'external-tool-active.json').get('cause')
                        marker_present = True
                    except FileNotFoundError:
                        pass
                    try:
                        traversal_marker(items, 'execution-complete')
                        traversal = True
                    except FileNotFoundError:
                        pass
                finally:
                    os.close(items)
            except (OSError, ValueError):
                independent_unknown = True
        self.unknown_consequences = independent_unknown or marker_present
        self.external_lifecycle_cause = getattr(self, 'external_lifecycle_cause', None)
        if isinstance(cause, str) and cause in {'item_stalled_timeout', 'progress_observation_failed', 'cancelled', 'item_install_failed',
                     'vscode_inventory_deadline', 'vscode_install_deadline',
                     'vscode_process_observation_failed', 'vscode_quiescence_unconfirmed',
                     'vscode_lifecycle_state_failed', 'vscode_process_interrupted',
                     'git_clone_deadline', 'git_clone_no_progress', 'git_clone_observation_failed',
                     'git_clone_quiescence_unconfirmed', 'git_clone_state_failed',
                     'workspace_preservation_unconfirmed', 'workspace_verification_failed',
                     'external_observation_unquiescent'}:
            self.external_lifecycle_cause = cause
        self.independent_work_completed = getattr(self, 'independent_work_completed', False) or traversal
        if getattr(self, 'graceful', None):
            if getattr(self, "owns_graceful", True):
                self.graceful.close()
            self._control_events()
            self.unknown_consequences |= self.graceful.lost
        self._drain()
        if self.report_fd is not None:
            self.reporting_invalid = True
            self.details['status'] = 'invalid'
            self.unknown_consequences = True
            os.close(self.report_fd)
            self.report_fd = None
        for descriptor, attribute in ((self.signal_fd, "signal_fd"),
                                      (self.verification_fd, "verification_fd")):
            if descriptor is None:
                continue
            os.set_blocking(descriptor, False)
            try:
                data = os.read(descriptor, 4096)
            except BlockingIOError:
                data = b""
            os.close(descriptor)
            setattr(self, attribute, None)
            if attribute == "signal_fd":
                self.mutation_may_have_started |= b"mutation_may_have_started\n" in data
            elif data:
                fields = data.decode("ascii", errors="replace").strip().split("\t")
                if len(fields) == 12 and fields[0] == "v1":
                    try:
                        self.verification = {
                            "status": fields[1], "verdict": fields[2],
                            "selected_count": int(fields[3]), "verified_count": int(fields[4]),
                            "mismatch_count": int(fields[5]), "unverified_count": int(fields[6]),
                            "unresolved_count": int(fields[7]), "warning_count": int(fields[8]),
                            "error_count": int(fields[9]),
                            "bootstrap_warning_count": int(fields[10]),
                            "bootstrap_error_count": int(fields[11]),
                        }
                    except ValueError:
                        pass
        if self.external_lifecycle is not None:
            cask = None
            report_complete = not self.reporting_invalid and self.details['status'] == 'complete'
            if (confirmed and marker_present and not independent_unknown and report_complete
                    and not (self.graceful and self.graceful.lost)):
                try:
                    cask = collected_cask(self.external_lifecycle.home, self.item_state.name, self.item_state_identity)
                except (ValueError, OSError):
                    pass  # The independent operation fence retains full uncertainty.
            confirmed = (confirmed and not self.unknown_consequences and
                         (not self.mutation_may_have_started or self.independent_work_completed or
                          (self.process.returncode == 132 and self.graceful and self.graceful.accepted)))
            try:
                verified = (confirmed and self.independent_work_completed and report_complete
                        and self.process.returncode == 0 and self.verification is not None
                        and self.verification.get('status') == 'complete'
                        and self.verification.get('verdict') == 'selected_requirements_verified')
                if verified and self.external_lifecycle.owns_active():
                    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'shell'))
                    import sources
                    try:
                        released = sources.release_empty_creations(str(self.external_lifecycle.home or Path.home()),
                            self.item_state.name, self.external_lifecycle.value['owner'])
                    except (OSError, ValueError):
                        released = False
                    if not released:
                        self.predecessor_disposition = 'creation_evidence_retained'
                if not self.external_lifecycle.finish(bool(confirmed), cask=cask, verified=verified,
                                                      traversed=self.independent_work_completed and report_complete):
                    self.predecessor_disposition = 'operation_receipt_retained'
            except (OSError, ValueError):
                confirmed = False  # Failed collection cannot certify completion to this caller.
            finally:
                self.external_lifecycle.__exit__(None, None, None)
                self.external_lifecycle = None
            self.unknown_consequences |= not confirmed
        self._clean_item_state()

    def _control_events(self):
        if self.graceful and self.on_record:
            self.graceful.drain(lambda kind, record: self.on_record('lifecycle', record))

    def wait(self):
        while self.process.poll() is None:
            if time.monotonic() >= self.execution_deadline:
                # Last-resort total budget, not progress evidence. Interrupting
                # an unqualified mutation never permits a fresh Execute.
                self.unknown_consequences = self.mutating
                self.external_lifecycle_cause = 'external_execution_deadline'
                self.cancel()
                return 2
            if self.observation_deadline is None and Path(self.item_state.name, 'verification-active').is_file():
                self.observation_deadline = time.monotonic() + 900
            if self.observation_deadline is not None and time.monotonic() >= self.observation_deadline:
                self.cancel()
                self.verification = None
                self.details['status'] = 'partial'
                return 2
            self._control_events()
            if self.tree is not None and time.monotonic() - self.last_tree_scan >= .5:
                self.tree.scan(); self.last_tree_scan = time.monotonic()
            if self.report_fd is not None:
                select.select([self.report_fd], [], [], .1)
                self._drain()
            else:
                try:
                    self.process.wait(timeout=.1)
                except subprocess.TimeoutExpired:
                    pass
        result = self.process.wait(timeout=1)
        if self.tree is not None and self.tree.scan():
            self.unknown_consequences = True
            self.tree.stop()
            result = 2
        self._collect(confirmed=result in (0, 1, 2, 132))
        return result

    def _stop_compare_descendants(self):
        # A stopped shell can leave a reader grandchild that ignored TERM.
        if getattr(self, "mode", None) == "--application-compare":
            try:
                os.killpg(self.process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            except PermissionError:
                self.unknown_consequences = True

    def cancel(self):
        was_running = self.process.poll() is None
        if self.tree is not None:
            try:
                stopped = self.tree.stop()
            except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
                stopped = False
            if not stopped:
                self.unknown_consequences = True
            if self.process.poll() is not None:
                self._collect()
                return 130 if was_running else self.process.returncode
            # A failed observation/stop must still attempt bounded root/session
            # termination below, without claiming descendant quiescence.
        if self.process.poll() is not None:
            self._stop_compare_descendants()
            self._collect()
            return self.process.returncode
        try:
            os.killpg(self.process.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        except PermissionError:
            self.unknown_consequences = True
        try:
            # Drain while stopping: the child may be blocked writing reports.
            import time
            deadline = time.monotonic() + 3
            while self.process.poll() is None and time.monotonic() < deadline:
                if self.report_fd is not None:
                    select.select([self.report_fd], [], [], .1)
                    self._drain()
                else:
                    time.sleep(.05)
            self.process.wait(timeout=max(.01, deadline - time.monotonic()))
        except subprocess.TimeoutExpired:
            try:
                os.killpg(self.process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            except PermissionError:
                self.unknown_consequences = True
            try:
                self.process.wait(timeout=1)
            except subprocess.TimeoutExpired:
                self.unknown_consequences = True
        self._stop_compare_descendants()
        self._collect()
        return 130
