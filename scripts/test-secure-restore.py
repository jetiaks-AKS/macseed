#!/usr/bin/env python3
"""Disposable Core peer, real age/OpenSSH, and fail-closed channel regressions."""
import base64
import ast
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import pty
import select
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tarfile
import tempfile
import termios
import threading
import time
import unittest

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'modules/migration'))
from secret_input import SecureError, inherited_socket, receive, response, tool, valid_challenge, unique_fields
spec = importlib.util.spec_from_file_location('prepare_tests', ROOT / 'scripts/test-restore-prepare.py')
fixtures = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixtures)
bundle = fixtures.bundle
REAL_AGE = shutil.which('age')
BUNDLE_SECRET = 'disposable-bundle-only-731'
KEY_SECRET = 'disposable-key-only-842'


def encrypt(age, payload, destination):
    master, slave = pty.openpty()
    settings = termios.tcgetattr(slave)
    settings[3] &= ~(termios.ECHO | termios.ECHONL)
    termios.tcsetattr(slave, termios.TCSANOW, settings)
    child = subprocess.Popen([age, '-p', '-o', str(destination), str(payload)],
                             stdin=slave, stdout=subprocess.DEVNULL, stderr=slave,
                             start_new_session=True)
    os.close(slave)
    seen = b''
    end = time.monotonic() + 10
    try:
        while child.poll() is None:
            if time.monotonic() > end:
                raise AssertionError('fixture encryption timeout')
            if select.select([master], [], [], .1)[0]:
                try:
                    chunk = os.read(master, 4096)
                except OSError:
                    break
                seen += chunk
                if b': ' in seen:
                    os.write(master, BUNDLE_SECRET.encode() + b'\n')
                    seen = b''
        if child.wait(timeout=2) != 0:
            raise AssertionError('fixture encryption failed')
    finally:
        if child.poll() is None:
            child.kill()
            child.wait()
        os.close(master)


class SecureRestoreTests(unittest.TestCase):
    def setUp(self):
        fixtures.RestorePrepareTests.setUp(self)
        self.home = self.home.resolve()
        self.environment['HOME'] = str(self.home)
        self.secure_before = self.secure_directories()
        self.addCleanup(lambda: self.assertEqual(self.secure_directories(), self.secure_before))
    @staticmethod
    def secure_directories():
        return {str(p) for pattern in ('ssh-migrate-*', 'macseed-evidence-*')
                for p in Path('/private/tmp').glob(pattern)}

    invoke = fixtures.RestorePrepareTests.invoke
    execute = fixtures.RestorePrepareTests.execute

    def fixture(self, protected=False, invalid=False, *, prepare=True, identity_name='id_disposable'):
        if not REAL_AGE:
            self.skipTest('real age unavailable; no installation attempted')
        self.home.chmod(0o700)
        (self.project / 'scripts').mkdir()
        shutil.copy2(ROOT / 'scripts/ssh-identity-migrate.sh', self.project / 'scripts/ssh-identity-migrate.sh')
        (self.root / 'bin/age').unlink()
        os.symlink(REAL_AGE, self.root / 'bin/age')
        blueprint = (self.stage / 'blueprint.conf').read_bytes().replace(b'Projects\n', b'')
        (self.stage / 'blueprint.conf').write_bytes(blueprint)
        self.identity = self.root / 'disposable_identity'
        subprocess.run(['ssh-keygen', '-q', '-t', 'ed25519', '-N', KEY_SECRET if protected else '',
                        '-f', str(self.identity)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        private, public = self.identity.read_bytes(), self.identity.with_suffix('.pub').read_bytes()
        blob = base64.b64decode(public.split()[1])
        fingerprint = 'SHA256:' + base64.b64encode(hashlib.sha256(blob).digest()).decode().rstrip('=')
        manifest = ('toolkit-ssh-identities\nversion=1\ncount=1\n' + '\t'.join([
            identity_name, 'ssh-ed25519', fingerprint, str(len(private)), hashlib.sha256(private).hexdigest(),
            str(len(public)), hashlib.sha256(public).hexdigest()]) + '\n').encode()
        payload = self.root / 'payload.tar'
        with tarfile.open(payload, 'w', format=tarfile.USTAR_FORMAT) as archive:
            for name, raw in [('manifest', manifest), ('keys/' + identity_name, private), ('keys/' + identity_name + '.pub', public)]:
                member = tarfile.TarInfo(name)
                member.size = len(raw)
                archive.addfile(member, io.BytesIO(raw))
        if invalid:
            payload.write_bytes(b'invalid disposable payload')
        encrypt(REAL_AGE, payload, self.stage / 'secure.age')
        (self.stage / 'secure.age').chmod(0o600)
        bundle.pack(self.stage, self.archive, '/Users/source')
        self.plan = None
        if prepare:
            result, events = self.invoke(secure=True)
            self.assertEqual(result.returncode, 0, events)
            self.plan = events[1]['data']['prepared_plan_id']
        return private, public

    def peer(self, answer=None, plan=None, invalid_fd=False, timeout=30, *, operation='restore_execute', mapping=None, comparison=None, approvals=None, expected_bundle_id=None):
        parent, endpoint = socket.socketpair()
        fd = endpoint.fileno()
        identity = os.fstat(fd)
        self.environment['TEST_EXTERNAL_SOCKET'] = str(identity.st_dev) + ':' + str(identity.st_ino)
        request = {'protocol_version': 1, 'operation_id': 'secure-test', 'operation': 'restore_execute',
                   'parameters': {'path': str(self.archive), 'disabled_groups': [], 'include_secure': True,
                                  'expected_prepared_plan_id': plan or self.plan}}
        request['operation'] = operation
        if operation in ('secure_check_inventory', 'secure_check_compare'):
            request['parameters'] = dict(path=str(self.archive), expected_bundle_id=expected_bundle_id or bundle.fingerprint(self.archive))
            (self.private_temp / 'secure-restore-inventory.json').unlink(missing_ok=True)
            (self.private_temp / 'secure-check-result.json').unlink(missing_ok=True)
        if operation == 'secure_restore_inventory':
            request['parameters'] = {'path': str(self.archive)}
            (self.private_temp / 'secure-restore-inventory.json').unlink(missing_ok=True)
        if operation == 'ssh_restore_review':
            request['parameters'] = dict(path=str(self.archive), selection=dict(categories=['ssh-configuration'], items={}), include_secure=True)
            (self.private_temp / 'ssh-restore-references.json').unlink(missing_ok=True)
        if mapping is not None:
            request['parameters']['custom_destinations'] = True
            self.write_mapping(mapping, 'secure-test')
        if approvals is not None:
            request['parameters']['ssh_approvals'] = True
            self.write_approvals(approvals, 'secure-test')
        if comparison is not None:
            # Match Desktop's receipt encoder: display evidence is never echoed.
            request['parameters']['secure_comparison'] = {key: value for key, value in comparison.items()
                                                          if key != 'ssh_host_presentation'}
        command = ['bash', str(self.project / 'modules/core/application-interface/core.sh'),
                   '--secure-fd', str(99999 if invalid_fd else fd)]
        child = subprocess.Popen(command, cwd=self.project, env=self.environment, pass_fds=(fd,),
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                 start_new_session=True)
        endpoint.close()
        child.stdin.write(json.dumps(request).encode())
        child.stdin.close()
        child.stdin = None
        challenges = []
        end = time.monotonic() + timeout
        try:
            while child.poll() is None:
                if time.monotonic() > end:
                    self.fail('Core peer timeout')
                if not select.select([parent], [], [], .1)[0]:
                    continue
                try:
                    raw = receive(parent, end)
                except SecureError:
                    break
                challenge = json.loads(raw)
                challenges.append(challenge)
                result = answer(challenge, len(challenges), child) if answer else None
                if result == 'wait':
                    continue
                if result == 'eof':
                    parent.close()
                    break
                if result == 'term':
                    child.send_signal(signal.SIGTERM)
                    break
                if isinstance(result, bytes):
                    parent.sendall(result)
                    continue
                action = b'Y' if challenge['kind'] == 'import_confirmation' else b'S'
                secret = b'' if action == b'Y' else (KEY_SECRET if challenge['kind'] == 'ssh_key_unlock' else BUNDLE_SECRET).encode()
                if result == 'cancel':
                    action, secret = b'C', b''
                elif isinstance(result, str):
                    secret = result.encode()
                body = bytes.fromhex(challenge['challenge_id']) + action + secret
                parent.sendall(struct.pack('!I', len(body)) + body)
            stdout, stderr = child.communicate(timeout=timeout)
            events = [json.loads(line) for line in stdout.splitlines()]
            for secret in (BUNDLE_SECRET.encode(), KEY_SECRET.encode()):
                self.assertNotIn(secret, stdout + stderr + json.dumps(request).encode())
                for log in (self.project / 'logs').glob('*'):
                    if log.is_file():
                        self.assertNotIn(secret, log.read_bytes())
            self.assertEqual(sum(e['type'] in ('failed', 'completed', 'cancelled') for e in events), 1, events)
            return child.returncode, events, challenges
        finally:
            parent.close()
            if child.poll() is None:
                os.killpg(child.pid, signal.SIGTERM)
                child.wait(timeout=5)
            if child.stdout:
                child.stdout.close()
            if child.stderr:
                child.stderr.close()

    def failure(self, answer, code):
        self.fixture()
        status, events, _ = self.peer(answer)
        self.assertNotEqual(status, 0, events)
        self.assertEqual(events[-1]['data']['code'], code, events)
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'], events)
        self.assertFalse((self.home / '.ssh').exists())
        self.assertFalse(list(self.private_temp.glob('mbt-bundle-*')))

    def verification_worker(self, *, row=True, contradiction=False):
        # Keep Restore Prepare, admission, publication and both private pipes real.
        # Either exit before both completion markers, or submit a complete
        # frame whose own coverage contradicts the positive directory result.
        bundle.pack(self.stage, self.archive, '/Users/source')
        result, events = self.invoke()
        self.assertEqual(result.returncode, 0, events)
        plan = events[1]['data']['prepared_plan_id']
        record = dict(kind='verification', record_id='v:0', domain='workspace-folders',
                      item_id='Projects', predicate='directory', support='supported',
                      conformity='verified', observed_at='2026-10-01T00:00:00Z')
        rows = [record] if row else []
        if contradiction:
            rows.extend([dict(kind='coverage', domain=record['domain'], item_id=record['item_id'],
                              record_id='c:0', disposition='no_requirement', source_status='observed_absent'),
                         dict(kind='details_complete')])
        report = ''.join("printf '%s\\n' '" + json.dumps(r) + "' >&\"$MACSEED_REPORT_FD\"\n" for r in rows)
        if contradiction:
            report += ("printf 'v1\\tcomplete\\tselected_requirements_verified\\t1\\t1\\t0\\t0\\t0\\t0\\t0\\t0\\t0\\n'"
                       " >&\"$MACSEED_VERIFICATION_FD\"\n")
        worker = self.project / 'bootstrap.sh'
        worker.write_text('#!/bin/bash\nif [[ "$1" == --bootstrap ]]; then\n'
                          '    umask 077\n    : > "$MACSEED_ITEM_STATE_DIR/execution-complete"\n'
                          f'{report}    exit {0 if contradiction else 2}\nfi\n' + worker.read_text())
        result, events = self.execute(plan)
        if contradiction:
            self.assertEqual((result.returncode, events[-2]['type'], events[-1]['type']), (0, 'result', 'completed'))
            terminal = events[-2]['data']
            self.assertEqual(terminal['verification']['reason'], 'verification_summary_invalid')
            self.assertEqual(terminal['verification']['status'], 'unavailable')
        else:
            terminal = events[-1]['data']
            self.assertEqual((result.returncode, events[-1]['type'], terminal['code']), (2, 'failed', 'bootstrap_failed'))
        self.assertTrue(terminal['publication_occurred'])
        self.assertTrue(terminal['independent_work_completed'])
        self.assertFalse(terminal['target_mutation_may_have_started'])
        self.assertFalse((self.root / 'mutations').exists())
        details = terminal['verification']['details']
        self.assertEqual(details['status'], 'complete' if contradiction else 'partial')
        del record['kind']
        self.assertEqual(details['verification_records'], [record] if row else [])
        self.assertEqual([e['data'] for e in events if e['type'] == 'verification_record'],
                         details['verification_records'])
        return result, events

    def assert_missing_verification(self, terminal, status):
        verification = terminal['verification']
        self.assertEqual(verification['status'], status)
        self.assertEqual(verification['verdict'], 'incomplete')
        self.assertEqual(verification['reason'], 'verification_summary_missing')
        self.assertFalse(any(key.endswith('_count') for key in verification))
        self.assertNotIn('warning_count', terminal)
        self.assertNotIn('error_count', terminal)

    def test_interrupted_verification_retains_ordinary_row(self):
        _, events = self.verification_worker()
        self.assert_missing_verification(events[-1]['data'], 'incomplete')

    def test_missing_verification_entry_is_unavailable(self):
        _, events = self.verification_worker(row=False)
        self.assert_missing_verification(events[-1]['data'], 'unavailable')

    def test_secure_only_final_verification_deadline(self):
        private, public = self.fixture()
        verifier = self.project / 'modules/verification/verification.sh'
        text = verifier.read_text()
        anchor = 'verification_run() {'
        self.assertEqual(text.count(anchor), 1)
        verifier.write_text(text.replace(anchor, anchor + '''
    if [[ "${MACSEED_APPLICATION_SECURE_ONLY:-}" == true ]]; then
        touch "$HOME/verification-entered"
        sleep 3
    fi'''))
        supervisor = self.project / 'modules/core/application-interface/execution.py'
        text = supervisor.read_text()
        anchor = 'self.observation_deadline = time.monotonic() + 900\n'
        self.assertEqual(text.count(anchor), 1)
        supervisor.write_text(text.replace(anchor, """Path(os.environ['HOME'], 'deadline-armed').touch()
                self.observation_deadline = time.monotonic() + .5
"""))
        status, events, _ = self.peer()
        self.assertTrue((self.home / 'verification-entered').exists())
        self.assertTrue((self.home / 'deadline-armed').exists())
        data = events[-1]['data']
        self.assertEqual((status, data['code']), (2, 'privileged_lifecycle_unknown'))
        self.assertTrue(data['unknown_consequences'])
        self.assertEqual(data['recovery_reason'], 'operation_collection_missing')
        fence = self.home / 'Library/Application Support/Macseed/ExternalProcesses/active.json'
        self.assertEqual(json.loads(fence.read_bytes())['state'], 'unknown_consequences')
        self.assertTrue(data['independent_work_completed'])
        self.assertEqual(data['verification']['details']['status'], 'partial')
        self.assertNotEqual(data['verification']['verdict'], 'selected_requirements_verified')
        self.assertEqual(data['secure_restore_status'], 'completed')
        self.assertEqual((self.home / '.ssh/id_disposable').read_bytes(), private)
        self.assertEqual((self.home / '.ssh/id_disposable.pub').read_bytes(), public)
        self.assert_missing_verification(data, 'incomplete')

    def test_real_secure_import_and_global_verification(self):
        private, public = self.fixture()
        status, events, challenges = self.peer()
        self.assertEqual(status, 0, events)
        self.assertEqual([c['kind'] for c in challenges], ['bundle_unlock', 'import_confirmation'])
        data = events[-2]['data']
        self.assertEqual(data['secure_restore_status'], 'completed')
        self.assertTrue(data['target_mutation_may_have_started'])
        self.assertEqual(data['verification']['status'], 'complete')
        self.assertEqual(data['verification']['verified_count'], 1, data)
        self.assertTrue(data['independent_work_completed'])
        details = data['verification']['details']
        self.assertEqual(details['status'], 'complete')
        self.assertTrue(any(row['domain'] == 'secure-ssh-identities' and
                            row['predicate'] == 'identity_pair_matches_package' and
                            row['conformity'] == 'verified' for row in details['verification_records']))
        transport = json.dumps(events)
        self.assertNotIn('id_disposable', transport)
        self.assertNotIn('PRIVATE KEY', transport)
        self.assertNotIn('bundle-passphrase', transport)

        ssh = self.home / '.ssh'
        self.assertEqual((ssh / 'id_disposable').read_bytes(), private)
        self.assertEqual((ssh / 'id_disposable.pub').read_bytes(), public)
        for path, mode in [(ssh, 0o700), (ssh / 'id_disposable', 0o600), (ssh / 'id_disposable.pub', 0o644)]:
            self.assertEqual(path.stat().st_mode & 0o777, mode)
        self.assertFalse((self.root / 'mutations').exists(), 'no sudo or Homebrew installation')

    def test_identical_noop(self):
        private, public = self.fixture()
        ssh = self.home / '.ssh'
        ssh.mkdir(mode=0o700)
        bundle.write_file(ssh / 'id_disposable', private)
        bundle.write_file(ssh / 'id_disposable.pub', public)
        (ssh / 'id_disposable.pub').chmod(0o644)
        status, events, challenges = self.peer()
        self.assertEqual(status, 0, events)
        self.assertEqual([c['kind'] for c in challenges], ['bundle_unlock'])
        self.assertFalse(events[-2]['data']['target_mutation_may_have_started'])

    def test_protected_key_separate_unlock(self):
        self.fixture(protected=True)
        status, events, challenges = self.peer()
        self.assertEqual(status, 0, events)
        self.assertIn('ssh_key_unlock', [c['kind'] for c in challenges])
        self.assertEqual(events[-2]['data']['verification']['verified_count'], 1)

    def test_key_retry(self):
        self.fixture(protected=True)
        status, events, challenges = self.peer(lambda c, n, p: 'wrong-test-only' if c['kind'] == 'ssh_key_unlock' and c['attempt'] == 1 else None)
        self.assertEqual(status, 0, events)
        self.assertTrue(any(c['kind'] == 'ssh_key_unlock' and c['attempt'] == 2 for c in challenges))

    def test_key_retry_exhausted(self):
        self.fixture(protected=True)
        status, events, challenges = self.peer(lambda c, n, p: 'wrong-test-only' if c['kind'] == 'ssh_key_unlock' else None)
        self.assertEqual(events[-1]['data']['code'], 'secure_key_unlock_rejected', events)
        self.assertEqual([c['attempt'] for c in challenges if c['kind'] == 'ssh_key_unlock'], [1, 2, 3])
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])

    def test_bundle_retry(self):
        self.fixture()
        status, events, challenges = self.peer(lambda c, n, p: 'wrong-test-only' if n == 1 else None)
        self.assertEqual(status, 0, events)
        self.assertEqual([c['attempt'] for c in challenges if c['kind'] == 'bundle_unlock'], [1, 2])

    def test_bundle_retry_exhausted(self):
        self.failure(lambda c, n, p: 'wrong-test-only', 'secure_unlock_rejected')

    def test_confirmation_cancel(self):
        self.failure(lambda c, n, p: 'cancel' if c['kind'] == 'import_confirmation' else None, 'secure_cancelled')

    def test_peer_eof(self):
        self.failure(lambda c, n, p: 'eof', 'secure_cancelled')

    def test_sigterm(self):
        self.failure(lambda c, n, p: 'term', 'cancelled')

    def test_malformed_frame(self):
        self.failure(lambda c, n, p: struct.pack('!I', 1) + b'x', 'secure_channel_invalid')

    def test_oversized_frame(self):
        self.failure(lambda c, n, p: struct.pack('!I', 2049), 'secure_channel_invalid')

    def test_invalid_payload(self):
        self.fixture(invalid=True)
        status, events, _ = self.peer()
        self.assertEqual(events[-1]['data']['code'], 'secure_payload_invalid', events)
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])

    def test_target_conflict(self):
        self.fixture()
        ssh = self.home / '.ssh'
        ssh.mkdir(mode=0o700)
        bundle.write_file(ssh / 'id_disposable', b'preserved existing identity')
        status, events, _ = self.peer()
        self.assertEqual(events[-1]['data']['code'], 'secure_target_conflict', events)
        self.assertEqual(events[-1]['data']['verification']['details']['status'], 'complete')
        self.assertTrue(any(row['outcome'] == 'skipped' and row['reason'] == 'target_conflict' for row in
                            events[-1]['data']['verification']['details']['operation_records']))
        package = next(row for row in events[-1]['data']['verification']['details']['operation_records']
                       if row['item_id'] == 'encrypted_identity_set')
        self.assertEqual((package['effect_scope'], package['effect_status']), ('secure_import', 'unknown'))

        self.assertEqual((ssh / 'id_disposable').read_bytes(), b'preserved existing identity')
        self.assertEqual(events[-1]['data']['verification']['status'], 'complete', events)
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])

    def test_missing_channel(self):
        self.fixture()
        result, events = self.execute(self.plan, secure=True)
        self.assertEqual(events[-1]['data']['code'], 'secure_bridge_required')
        self.assertFalse(events[-1]['data']['publication_started'])

    def test_invalid_descriptor(self):
        self.fixture()
        _, events, _ = self.peer(invalid_fd=True)
        self.assertEqual(events[-1]['data']['code'], 'secure_bridge_required')

    def test_age_broken(self):
        self.fixture()
        path = self.root / 'bin/age'
        path.unlink()
        path.write_text('#!/bin/bash\nexit 2\n')
        path.chmod(0o700)
        _, stale, _ = self.peer()
        self.assertEqual(stale[-1]['data']['code'], 'stale_plan')
        result, prepared = self.invoke(secure=True)
        self.assertEqual(result.returncode, 0, prepared)
        self.plan = prepared[1]['data']['prepared_plan_id']
        _, events, challenges = self.peer()
        self.assertEqual(events[-1]['data']['code'], 'age_unavailable')
        self.assertFalse(challenges)
        self.assertFalse(events[-1]['data']['publication_started'])

    def test_stale_plan(self):
        self.fixture()
        for operation in ('restore_execute', 'secure_restore_compare'):
            with self.subTest(operation=operation):
                status, events, challenges = self.peer(operation=operation, plan='0' * 64)
                self.assertEqual(status, 2)
                self.assertFalse(challenges)
                failure = events[-1]['data']
                if operation == 'restore_execute':
                    self.assertFalse(failure['publication_started'])
                self.assertFalse(failure['publication_occurred'])
                self.assertFalse(failure['target_mutation_may_have_started'])
                self.assertEqual(tuple(failure.get(key) for key in
                    ('code', 'freshness_check', 'delta_class', 'evidence_status')),
                    ('stale_plan', 'prepared_plan_id', 'unclassified', 'unavailable'))
        # A proven recheck has its own facts and preserves the Compare code.
        copied = self.project / 'modules/core/application-interface/core.py'
        original = copied.read_text()
        boundary = '        if homebrew_lifecycle.resource_binding() != cask_binding:'
        self.assertEqual(original.count(boundary), 1)
        copied.write_text(original.replace(boundary, '        cask_binding = "e" * 64\n' + boundary))
        status, events, challenges = self.peer(operation='secure_restore_compare')
        self.assertEqual(status, 2)
        self.assertFalse(challenges)
        failure = events[-1]['data']
        self.assertEqual((failure['code'], failure.get('freshness_check'), failure.get('domain')),
                         ('secure_comparison_failed', 'recovery', 'homebrew-casks'))

    def test_age_absent(self):
        self.fixture()
        (self.root / 'bin/age').unlink()
        self.environment['PATH'] = str(self.root / 'bin') + ':/usr/bin:/bin:/usr/sbin:/sbin'
        result, prepared = self.invoke(secure=True)
        self.assertEqual(result.returncode, 0, prepared)
        self.plan = prepared[1]['data']['prepared_plan_id']
        _, events, challenges = self.peer()
        self.assertEqual(events[-1]['data']['code'], 'age_required', events)
        self.assertFalse(challenges)
        self.assertFalse(events[-1]['data']['publication_started'])

    def test_age_child_failure(self):
        self.fixture()
        path = self.root / 'bin/age'
        path.unlink()
        path.write_text('#!/bin/bash\n[[ "$1" == --version ]] && exit 0\nexit 2\n')
        path.chmod(0o700)
        _, events, _ = self.peer()
        self.assertEqual(events[-1]['data']['code'], 'secure_tool_failed', events)
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])

    def test_secure_child_failure(self):
        self.fixture()
        path = self.project / 'scripts/ssh-identity-migrate.sh'
        path.write_text('#!/bin/bash\nexit 2\n')
        _, events, _ = self.peer()
        self.assertEqual(events[-1]['data']['code'], 'secure_import_failed', events)
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])

    def test_channel_timeout(self):
        self.fixture()
        path = self.project / 'modules/migration/secret_input.py'
        path.write_text(path.read_text().replace('WAIT_SECONDS = 120', 'WAIT_SECONDS = 1'))
        _, events, _ = self.peer(lambda c, n, p: 'wait')
        self.assertEqual(events[-1]['data']['code'], 'secure_channel_timeout', events)
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])

    def test_another_ciphertext_cannot_use_plan(self):
        self.fixture()
        (self.stage / 'secure.age').write_bytes(b'age-encryption.org/v1\ndifferent disposable ciphertext')
        self.archive.unlink()
        bundle.pack(self.stage, self.archive, '/Users/source')
        _, events, challenges = self.peer()
        self.assertEqual(events[-1]['data']['code'], 'stale_plan', events)
        self.assertFalse(challenges)
        self.assertFalse(events[-1]['data']['publication_started'])

    def test_post_publication_failure_preserves_mutation(self):
        self.fixture()
        # Exact-byte pair proof can avoid a second ssh-keygen call. Permissions
        # must still be checked after publication, independently of that proof.
        path = self.project / 'modules/migration/package.sh'
        source = path.read_text()
        boundary = "            evidence.phase = 'post_apply'\n"
        self.assertEqual(source.count(boundary), 1)
        path.write_text(source.replace(boundary, boundary +
                        "            os.chmod(os.path.join(ssh, records[0][0]), 0o644)\n"))
        status, events, _ = self.peer()
        self.assertNotEqual(status, 0, events)
        self.assertEqual(events[-1]['type'], 'failed', events)
        self.assertTrue(events[-1]['data']['target_mutation_may_have_started'], events)
        self.assertFalse((self.home / '.ssh').exists(), 'only importer-created files rolled back')
        self.assertEqual(sum(e['type'] == 'secure_publication_started' for e in events), 1)

    def test_secret_fd_and_argv_environment_isolation(self):
        self.fixture()
        # Check all descriptors in each secret consumer, including its --version
        # prerequisite process. The socket identity is metadata, never a secret.
        path = self.root / 'bin/age'
        path.unlink()
        path.write_text('#!/usr/bin/env python3\n'
                        'import os,sys,stat\n'
                        'identity=os.environ.get("TEST_EXTERNAL_SOCKET","")\n'
                        'for fd in range(3,256):\n'
                        ' try: s=os.fstat(fd)\n'
                        ' except OSError: continue\n'
                        ' assert str(s.st_dev)+":"+str(s.st_ino)!=identity\n'
                        ' assert not stat.S_ISSOCK(s.st_mode)\n'
                        'for secret in (' + repr(BUNDLE_SECRET) + ',' + repr(KEY_SECRET) + '):\n'
                        ' assert all(secret not in a for a in sys.argv)\n'
                        ' assert all(secret not in v for v in os.environ.values())\n'
                        'with open(os.environ["TEST_ISOLATION_CHECKS"],"a") as f: f.write("checked\\n")\n'
                        'os.execv(' + repr(REAL_AGE) + ',[' + repr(REAL_AGE) + ']+sys.argv[1:])\n')
        path.chmod(0o700)
        for name in ('dirname', 'cat'):
            wrapper = self.root / 'bin' / name
            wrapper.write_text(path.read_text().replace(repr(REAL_AGE), repr(shutil.which(name))))
            wrapper.chmod(0o700)
        self.environment['TEST_ISOLATION_CHECKS'] = str(self.root / 'isolation-checks')
        status, events, _ = self.peer()
        self.assertEqual(status, 0, events)
        self.assertGreaterEqual((self.root / 'isolation-checks').read_text().count('checked'), 3)

    def test_ordinary_scope_does_not_need_age_or_channel(self):
        # Existing settings/folders path retains its readiness contract.
        self.stage.joinpath('secure.age').unlink(missing_ok=True)
        bundle.pack(self.stage, self.archive, '/Users/source')
        result, events = self.invoke(secure=False)
        self.assertEqual(result.returncode, 0, events)
        self.assertFalse((self.root / 'mutations').exists())

    def test_bundle_cancel(self):
        self.failure(lambda c, n, p: 'cancel', 'secure_cancelled')

    def test_confirmation_eof(self):
        self.failure(lambda c, n, p: 'eof' if c['kind'] == 'import_confirmation' else None, 'secure_cancelled')

    def test_public_mode_600_noop_preserved(self):
        private, public = self.fixture()
        ssh = self.home / '.ssh'
        ssh.mkdir(mode=0o700)
        bundle.write_file(ssh / 'id_disposable', private)
        bundle.write_file(ssh / 'id_disposable.pub', public)
        status, events, _ = self.peer()
        self.assertEqual(status, 0, events)
        self.assertEqual((ssh / 'id_disposable.pub').stat().st_mode & 0o777, 0o600)
        self.assertFalse(events[-2]['data']['target_mutation_may_have_started'])

    def test_unusable_age_executable(self):
        self.fixture()
        path = self.root / 'bin/age'
        path.unlink()
        path.write_text('#!/bin/bash\nexit 0\n')
        path.chmod(0o600)
        # Keep a discoverable unusable entry but exclude another installed age.
        self.environment['PATH'] = str(self.root / 'bin') + ':/usr/bin:/bin:/usr/sbin:/sbin'
        result, prepared = self.invoke(secure=True)
        self.assertEqual(result.returncode, 0, prepared)
        self.plan = prepared[1]['data']['prepared_plan_id']
        _, events, _ = self.peer()
        self.assertEqual(events[-1]['data']['code'], 'age_unavailable', events)
        self.assertFalse(events[-1]['data']['publication_started'])

    def test_repeated_restore_is_noop(self):
        self.fixture()
        status, events, _ = self.peer()
        self.assertEqual(status, 0, events)
        result, prepared = self.invoke(secure=True)
        self.assertEqual(result.returncode, 0, prepared)
        self.plan = prepared[1]['data']['prepared_plan_id']
        status, events, challenges = self.peer()
        self.assertEqual(status, 0, events)
        self.assertEqual([c['kind'] for c in challenges], ['bundle_unlock'])
        self.assertFalse(events[-2]['data']['target_mutation_may_have_started'])

    def test_unsolicited_extra_frame(self):
        def extra(challenge, count, child):
            body = bytes.fromhex(challenge['challenge_id']) + b'S' + BUNDLE_SECRET.encode()
            return struct.pack('!I', len(body)) + body + struct.pack('!I', 1) + b'x'
        self.failure(extra, 'secure_channel_invalid')

    def test_wrong_challenge_id(self):
        self.failure(lambda c, n, p: struct.pack('!I', 18) + bytes(16) + b'Sx', 'secure_channel_invalid')

    def test_confirmation_invalid_action(self):
        def answer(challenge, count, child):
            if challenge['kind'] == 'import_confirmation':
                body = bytes.fromhex(challenge['challenge_id']) + b'N'
                return struct.pack('!I', len(body)) + body
        self.failure(answer, 'secure_channel_invalid')

    def test_bundle_passphrase_does_not_unlock_key(self):
        self.fixture(protected=True)
        _, events, challenges = self.peer(lambda c, n, p: BUNDLE_SECRET if c['kind'] == 'ssh_key_unlock' else None)
        self.assertEqual(events[-1]['data']['code'], 'secure_key_unlock_rejected', events)
        self.assertEqual([c['attempt'] for c in challenges if c['kind'] == 'ssh_key_unlock'], [1, 2, 3])
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])

    def test_sigterm_after_publication_cleans_own_files(self):
        self.fixture()
        marker = self.root / 'publication-observed'
        self.environment['TEST_POST_PUBLICATION'] = str(marker)
        # Pause at the real post-publication boundary, even when exact-byte proof
        # means post-apply verification does not launch another ssh-keygen.
        path = self.project / 'modules/migration/package.sh'
        source = path.read_text()
        boundary = "            evidence.phase = 'post_apply'\n"
        self.assertEqual(source.count(boundary), 1)
        path.write_text(source.replace(boundary, boundary +
                        "            with open(os.environ['TEST_POST_PUBLICATION'], 'x'): pass\n"
                        "            __import__('time').sleep(30)\n"))
        workers = []
        def answer(challenge, count, child):
            if challenge['kind'] == 'import_confirmation':
                def cancel_after_publication():
                    end = time.monotonic() + 10
                    while child.poll() is None and time.monotonic() < end:
                        if marker.exists():
                            child.send_signal(signal.SIGTERM)
                            return
                        time.sleep(.01)
                worker = threading.Thread(target=cancel_after_publication, daemon=True)
                workers.append(worker)
                worker.start()
        status, events, _ = self.peer(answer)
        for worker in workers:
            worker.join(timeout=2)
        self.assertTrue(marker.exists())
        self.assertNotEqual(status, 0, events)
        self.assertEqual(events[-1]['type'], 'failed', events)
        self.assertEqual(events[-1]['data']['code'], 'cancelled', events)
        self.assertTrue(events[-1]['data']['target_mutation_may_have_started'])
        self.assertFalse((self.home / '.ssh').exists(), 'only current import files removed')

    def check_ciphertext_symlink(self, boundary, expected_code, secure_status):
        self.fixture()
        alternate = self.root / 'other-disposable.age'
        shutil.copy2(self.stage / 'secure.age', alternate)
        self.environment['TEST_ALTERNATE_CIPHER'] = str(alternate.resolve())
        path = self.project / 'modules/core/application-interface/core.py'
        source = path.read_text()
        self.assertEqual(source.count(boundary), 1)
        indent = boundary[:len(boundary) - len(boundary.lstrip())]
        fault = (indent + "(stage / 'secure.age').unlink()\n" +
                 indent + "(stage / 'secure.age').symlink_to(os.environ['TEST_ALTERNATE_CIPHER'])\n" +
                 indent + "(ROOT / 'cipher-redirect').write_text(os.readlink(stage / 'secure.age'))\n")
        path.write_text(source.replace(boundary, fault + boundary, 1))
        status, events, challenges = self.peer()
        self.assertEqual((self.project / 'cipher-redirect').read_text(), str(alternate.resolve()))
        self.assertEqual(status, 2, events)
        self.assertEqual(events[-1]['type'], 'failed')
        self.assertEqual(events[-1]['data']['code'], expected_code, events)
        self.assertTrue(events[-1]['data']['publication_occurred'])
        self.assertEqual(events[-1]['data']['secure_restore_status'], secure_status)
        phases = [(event['type'], event.get('data', {}).get('phase')) for event in events
                  if event['type'] in ('phase_started', 'phase_completed')]
        self.assertIn(('phase_completed', 'publication'), phases)
        self.assertEqual(('phase_started', 'secure_import') in phases, secure_status == 'failed')
        self.assertNotIn('secure_publication_started', [event['type'] for event in events])
        self.assertFalse(challenges, 'symlink cannot redirect the staged input')
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])
        self.assertFalse((self.home / '.ssh').exists())
        return events[-1]['data']

    def test_post_publication_ciphertext_symlink_rejected_before_import(self):
        # The configuration was committed before the stage validation failed.
        data = self.check_ciphertext_symlink(
            '                event("phase_completed", {"phase": "publication"})',
            'internal_error', 'selected_pending')
        self.assertTrue(data['publication_started'])
        self.assertEqual((data['effect_scope'], data['effect_status']), ('configuration', 'committed'))
        self.assertEqual(data['execution_status'], 'failed_before_mutation')
        self.assertEqual(data['bootstrap_status'], 'not_started')
        self.assertFalse(data['unknown_consequences'])

    def test_stage_ciphertext_symlink_rejected(self):
        # Exercise the importer's own guard after the stage fingerprint has passed.
        self.check_ciphertext_symlink('                    secure_evidence = import_secure(ROOT, stage / "secure.age", channel,',
                                      'secure_payload_invalid', 'failed')

    def write_mapping(self, mapping, operation_id):
        control = self.private_temp / 'secure-restore-destinations.json'
        control.write_text(json.dumps({'operation_id': operation_id, 'mapping': mapping}))
        control.chmod(0o600)

    def destination_prepare(self, mapping):
        self.write_mapping(mapping, 'destination-prepare')
        request = {'protocol_version': 1, 'operation_id': 'destination-prepare', 'operation': 'restore_prepare',
                   'parameters': {'path': str(self.archive), 'disabled_groups': [], 'include_secure': True,
                                  'custom_destinations': True}}
        result = subprocess.run(['bash', str(self.project / 'modules/core/application-interface/core.sh')],
                                input=json.dumps(request).encode(), cwd=self.project, env=self.environment,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
        return result.returncode, [json.loads(line) for line in result.stdout.splitlines()]

    def inventory_mapping(self, directories):
        status, events, challenges = self.peer(operation='secure_restore_inventory')
        self.assertEqual(status, 0, events)
        self.assertEqual([c['kind'] for c in challenges], ['bundle_unlock'])
        inventory = json.loads((self.private_temp / 'secure-restore-inventory.json').read_bytes())
        self.assertEqual(inventory['bundle_id'], bundle.fingerprint(self.archive))
        self.assertEqual(len(inventory['items']), len(directories))
        mapping = dict(version=1, bundle_id=inventory['bundle_id'], items=sorted([
            dict(identity_id=row['identity_id'], directory=str(directory) if directory else None)
            for row, directory in zip(inventory['items'], directories)], key=lambda row: row['identity_id']))
        for row in inventory['items']:
            for field in ('name', 'fingerprint', 'identity_id'):
                self.assertNotIn(row[field], json.dumps(events))
        return mapping, inventory

    def destination_comparison(self, mapping):
        status, events = self.destination_prepare(mapping)
        self.assertEqual(status, 0, events)
        prepared = events[1]['data']['prepared_plan_id']
        status, events, _ = self.peer(operation='secure_restore_compare', mapping=mapping, plan=prepared)
        self.assertEqual(status, 0, events)
        return prepared, next(row['data'] for row in events if row['type'] == 'result')

    def dependency_snapshot(self, references, *, version=2):
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('ssh-configuration="false"', 'ssh-configuration="true"'))
        (self.stage / 'generated/ssh/config.snapshot').unlink(missing_ok=True)
        profile = 'Host private-host\n' + ('    HostName private.invalid\n' if version == 2 else '    Compression yes\n')
        bundle.write_file(self.stage / 'generated/ssh/config.snapshot',
                          (f'# toolkit-ssh-snapshot: {version}\n# status: ready\n# excluded-profiles: 0\n\n'
                           + profile + ''.join('    IdentityFile ' + ref + '\n' for ref in references)).encode())
        self.archive.unlink()
        bundle.pack(self.stage, self.archive, '/Users/source')

    def dependency_compare(self, mapping=None):
        if mapping is None:
            result, events = self.invoke(secure=True)
            self.assertEqual(result.returncode, 0, events)
        else:
            status, events = self.destination_prepare(mapping)
            self.assertEqual(status, 0, events)
        plan = events[1]['data']
        status, events, challenges = self.peer(operation='secure_restore_compare', mapping=mapping,
                                              plan=plan['prepared_plan_id'])
        self.assertEqual(status, 0, events)
        self.assertEqual([c['kind'] for c in challenges], ['bundle_unlock'])
        findings = [row['data'] for row in events if row['type'] == 'ssh_identity_dependencies']
        self.assertEqual(len(findings), 1, events)
        receipt = next(row['data'] for row in events if row['type'] == 'result')
        self.assertEqual(set(receipt), {'decision', 'target_state', 'source_fingerprint', 'prepared_plan_id',
                                        'selection', 'include_secure', 'comparison_operation_id', 'ssh_resolution', 'ssh_host_presentation'})
        self.assertEqual([row['label'] for row in receipt['ssh_host_presentation']['hosts']], ['private-host'])
        public = json.loads(json.dumps(events))
        for event in public:
            event.get('data', {}).pop('ssh_host_presentation', None)
        self.assertNotIn('private-host', json.dumps(public))
        for private in ('private.invalid', 'id_disposable', 'id_external', str(self.home), '~/.ssh'):
            self.assertNotIn(private, json.dumps(events))
        return plan, findings[0], receipt

    def write_approvals(self, approvals, operation_id):
        target = self.private_temp / 'ssh-restore-approvals.json'
        target.write_text(json.dumps(dict(operation_id=operation_id, approvals=approvals))); target.chmod(0o600)

    def resolution_prepare(self, mapping=None, approvals=None):
        request = dict(protocol_version=1, operation_id='ssh-prepare', operation='restore_prepare',
                       parameters=dict(path=str(self.archive), disabled_groups=[], include_secure=True))
        if mapping is not None:
            self.write_mapping(mapping, 'ssh-prepare'); request['parameters']['custom_destinations'] = True
        if approvals is not None:
            self.write_approvals(approvals, 'ssh-prepare'); request['parameters']['ssh_approvals'] = True
        result = subprocess.run(['bash', str(self.project / 'modules/core/application-interface/core.sh')],
            input=json.dumps(request).encode(), cwd=self.project, env=self.environment, capture_output=True)
        events = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(result.returncode, 0, events)
        return events[-2]['data']

    def ssh_bootstrap(self):
        (self.root / 'bin/sudo').write_text('#!/bin/bash\nexit 0\n')
        (self.project / 'bin').mkdir()
        shutil.copy2(ROOT / 'scripts/install-bs.sh', self.project / 'scripts/install-bs.sh')
        shutil.copy2(ROOT / 'bin/bs', self.project / 'bin/bs')
        (self.root / 'bin/bs').symlink_to(self.project / 'bin/bs')
        self.environment['BS_INSTALL_DIR'] = str(self.root / 'bin')

    def git_dependency_fixture(self):
        contract = bundle.workspace_contract()
        spec = importlib.util.spec_from_file_location('git_ssh_fixture', ROOT / 'scripts/workspace_fixture.py')
        workspace_fixture = importlib.util.module_from_spec(spec); spec.loader.exec_module(workspace_fixture)
        remote, oid = workspace_fixture.repository(self.root, 'git-remote')
        checkout = contract.identity('checkout', 'Projects/checkout')
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('[git-repositories]\n', '[git-repositories]\n' + checkout + '\n'))
        bundle.write_file(self.stage / contract.REPOSITORIES, (
            f'[{checkout}]\nNAME="checkout"\nPATH="/Users/source/Projects/checkout"\n'
            'REMOTE="git@private-host:team/repo.git"\nCURRENT_BRANCH="main"\nDEFAULT_BRANCH="main"\nTOPOLOGY_VERSION="1"\n'
            + ''.join(key + '="false"\n' for key in ('HAS_UNCOMMITTED_CHANGES', 'HAS_VSCODE_FOLDER',
                'HAS_SETTINGS', 'HAS_TASKS', 'HAS_LAUNCH', 'HAS_EXTENSIONS'))).encode())
        bundle.write_file(self.stage / contract.TOPOLOGY, json.dumps(dict(contract=1, roots=['Projects'], groups=[
            dict(id=contract.identity('repository', 'Projects/checkout'), base_item_id=checkout, object_format='sha1',
                 members=[dict(item_id=checkout, head_kind='branch', head_oid=oid)])])).encode())
        self.environment.update(GIT_CONFIG_NOSYSTEM='1', GIT_CONFIG_GLOBAL='/dev/null',
                                TEST_REAL_GIT=shutil.which('git'), TEST_REMOTE=str(remote))
        wrapper = self.root / 'bin/git'
        wrapper.write_text('''#!/usr/bin/env python3
import os, subprocess, sys
args=sys.argv[1:]; native=os.environ['TEST_REAL_GIT']
if 'clone' in args:
    for name in ('config','id_disposable','id_disposable.pub'):
        assert os.path.isfile(os.path.join(os.environ['HOME'],'.ssh',name))
    assert 'StrictHostKeyChecking=yes' in os.environ['GIT_SSH_COMMAND']
    assert 'BatchMode=yes' in os.environ['GIT_SSH_COMMAND']
    remote=args[-2]; args[-2]=os.environ['TEST_REMOTE']
    with open(os.environ['TEST_MUTATIONS'],'a') as log: log.write('clone\\n')
    code=subprocess.call([native,*args])
    if not code: code=subprocess.call([native,'-C',args[-1],'config','remote.origin.url',remote])
    sys.exit(code)
os.execv(native,[native,*args])
''')
        wrapper.chmod(0o700)
        self.archive.unlink(); bundle.pack(self.stage, self.archive, '/Users/source')

    def test_git_clone_after_protected_import_and_ssh_publication(self):
        self.fixture(protected=True); self.dependency_snapshot(['~/.ssh/id_disposable'])
        self.git_dependency_fixture(); self.ssh_bootstrap()
        result, events = self.invoke(secure=True)
        self.assertEqual(result.returncode, 0, events)
        plan = events[1]['data']
        git = next(row for row in plan['plan'] if row['domain'] == 'git-repositories')
        self.assertEqual((git['disposition'], git['reason']), ('planned', 'git_ssh_restore_pending'))
        self.assertFalse((self.home / '.ssh').exists())
        status, events, _ = self.peer(lambda c, _count, _child: 'cancel' if c['kind'] == 'import_confirmation' else None,
                                      plan=plan['prepared_plan_id'])
        self.assertNotEqual(status, 0)
        self.assertFalse((self.root / 'mutations').exists())
        self.assertFalse((self.home / 'Projects/checkout').exists())
        result, events = self.invoke(secure=True)
        self.assertEqual(result.returncode, 0, events)
        status, events, challenges = self.peer(plan=events[1]['data']['prepared_plan_id'], timeout=60)
        self.assertEqual(status, 0, events)
        self.assertIn('ssh_key_unlock', [row['kind'] for row in challenges])
        self.assertEqual((self.root / 'mutations').read_text().splitlines(), ['clone'])
        self.assertEqual(events[-2]['data']['verification']['verdict'], 'selected_requirements_verified', events)
        for private in ('private-host', 'private.invalid', 'id_disposable', str(self.home)):
            self.assertNotIn(private, json.dumps(events))

    def test_v2_secure_expected_import_precedes_configuration(self):
        self.fixture(protected=True); self.dependency_snapshot(['~/.ssh/id_disposable']); self.ssh_bootstrap()
        plan, _, receipt = self.dependency_compare()
        self.assertTrue(plan['ssh_resolution']['ready']); self.assertFalse(plan['ssh_resolution']['pending'])
        self.assertTrue(any(row['item_id'] == 'identity-references' and row['disposition'] == 'warning'
                            for row in plan['plan']), 'Prepare has no authenticated key evidence yet')
        self.assertEqual(receipt['ssh_resolution']['dependencies']['findings'], ['selected_expected'])
        self.assertTrue(receipt['ssh_resolution']['ready']); self.assertFalse((self.home / '.ssh').exists())
        status, events, challenges = self.peer(plan=plan['prepared_plan_id'], comparison=receipt)
        self.assertEqual(status, 0, events)
        self.assertIn('ssh_key_unlock', [c['kind'] for c in challenges])
        target = self.home / '.ssh/config'; self.assertIn(b'IdentityFile ~/.ssh/id_disposable', target.read_bytes())
        self.assertEqual(events[-2]['data']['verification']['verdict'], 'selected_requirements_verified', events)
        proofs = events[-2]['data']['verification']['details']['verification_records']
        self.assertTrue(any(row['domain'] == 'ssh-configuration' and row['predicate'] == 'supported_config_match'
                            and row['conformity'] == 'verified' for row in proofs))
        self.assertFalse(any(row['predicate'] == 'identity_references_qualified' for row in proofs))
        verification = events[-2]['data']['verification']
        self.assertEqual(len(proofs), verification['selected_count'] + 1)
        self.assertEqual(verification['selected_count'], verification['verified_count'])
        owners = set()
        for kind in ('operation', 'coverage', 'verification'):
            rows = verification['details'][kind + '_records']
            live = [event['data'] for event in events if event['type'] == kind + '_record']
            self.assertCountEqual(rows, live)
            self.assertTrue(any(row['domain'] == 'ssh-configuration' for row in rows), rows)
            package = [row for row in rows if row['item_id'] == 'encrypted_identity_set']
            self.assertEqual(len(package), 1)
            self.assertEqual(package[0]['record_id'], kind[0] + ':secure:0')
            if kind == 'operation':
                self.assertEqual((package[0]['effect_scope'], package[0]['effect_status']), ('secure_import', 'committed'))
            for row in rows:
                self.assertNotIn(row['record_id'], owners, rows)
                owners.add(row['record_id'])
        for diagnostic in verification['details']['diagnostics']:
            self.assertIn(diagnostic['record_id'], owners | {'run'})
        self.assertEqual(events[-2]['data']['ssh_identity_dependencies'],
                         dict(version=1, findings=['local_satisfied'], reasons=['verified_import_pair']))

    def test_control_directory_and_authenticated_key_share_destination(self):
        with tempfile.TemporaryDirectory(prefix='m5-', dir='/private/tmp') as short:
            self.home = Path(short)
            self.environment['HOME'] = short
            private, public = self.fixture(prepare=False, identity_name='cm')
            self.dependency_snapshot([], version=5)
            snapshot = self.stage / 'generated/ssh/config.snapshot'
            snapshot.write_bytes(snapshot.read_bytes() + b'    ControlMaster no\n    ControlPath ~/.ssh/cm/%C\n')
            self.archive.unlink()
            bundle.pack(self.stage, self.archive, '/Users/source')
            self.ssh_bootstrap()
            plan, _, receipt = self.dependency_compare()
            self.assertEqual(receipt['decision'], 'conflict')
            self.assertFalse((self.home / '.ssh').exists())
            # Execute repeats the decrypted-name check even without a comparison receipt.
            status, events, challenges = self.peer(plan=plan['prepared_plan_id'])
            self.assertEqual(status, 2, events)
            self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])
            self.assertNotIn('import_confirmation', [row['kind'] for row in challenges])
            self.assertFalse((self.home / '.ssh').exists())
            custom = self.home / 'keys'
            custom.mkdir(mode=0o700)
            mapping, _ = self.inventory_mapping([custom])
            plan, _, receipt = self.dependency_compare(mapping)
            self.assertEqual(receipt['decision'], 'import_required')
            status, events, _ = self.peer(plan=plan['prepared_plan_id'], mapping=mapping, comparison=receipt)
            self.assertEqual(status, 0, events)
            self.assertEqual((custom / 'cm').read_bytes(), private)
            self.assertEqual((custom / 'cm.pub').read_bytes(), public)
            self.assertTrue((self.home / '.ssh/cm').is_dir())

    def test_v2_import_evidence_must_cover_verified_receipt(self):
        self.multiple_fixture(); self.dependency_snapshot(['~/.ssh/id_disposable']); self.ssh_bootstrap()
        plan, _, receipt = self.dependency_compare()
        helper = self.project / 'modules/migration/package.sh'
        source = helper.read_text()
        start = source.index('        def verified_identities():')
        end = source.index("        if 'create' not in plan:", start)
        source = source[:start] + source[start:end].replace('zip(records, ids)', 'zip(records[:1], ids[:1])') + source[end:]
        helper.write_text(source)
        status, events, _ = self.peer(plan=plan['prepared_plan_id'], comparison=receipt)
        self.assertEqual(status, 2, events); self.assertEqual(events[-1]['data']['code'], 'secure_import_failed')
        self.assertFalse((self.home / '.ssh/config').exists())
        self.assertTrue(events[-1]['data']['target_mutation_may_have_started'])

    def test_v2_secure_custom_correction_requires_approval(self):
        self.fixture(protected=True); self.dependency_snapshot(['/old-home/id_disposable']); self.ssh_bootstrap()
        directory = self.home / 'keys'; directory.mkdir(mode=0o700)
        mapping, inventory = self.inventory_mapping([directory])
        row = inventory['items'][0]
        approval = dict(version=1, bundle_id=inventory['bundle_id'], items=[dict(
            host_id='restore:' + hashlib.sha256(b'ssh-configuration\0private-host').hexdigest(), index=0,
            original='/old-home/id_disposable', reference='~/keys/id_disposable', identity_id=row['identity_id'], approved=True)])
        blocked = self.resolution_prepare(mapping)
        self.assertTrue(blocked['ssh_resolution']['ready']); self.assertTrue(blocked['readiness']['ready'])
        self.assertEqual(blocked['ssh_resolution']['dependencies']['findings'], ['unresolved'])
        plan = self.resolution_prepare(mapping, approval)
        self.assertTrue(plan['readiness']['ready'], plan)
        self.assertEqual(plan['ssh_host_presentation']['hosts'][0]['disposition'], 'blocked')
        status, events, _ = self.peer(operation='secure_restore_compare', plan=plan['prepared_plan_id'], mapping=mapping, approvals=approval)
        self.assertEqual(status, 0, events)
        receipt = next(row['data'] for row in events if row['type'] == 'result')
        self.assertTrue(receipt['ssh_resolution']['ready'])
        self.assertEqual(receipt['ssh_host_presentation']['hosts'][0]['disposition'], 'planned')
        changed = json.loads(json.dumps(approval)); changed['items'][0]['reference'] = '~/.ssh/id_disposable'
        status, events, _ = self.peer(plan=plan['prepared_plan_id'], mapping=mapping, approvals=changed, comparison=receipt)
        self.assertEqual(status, 2); self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        validation = events[-1]['data']['plan_validation']
        self.assertNotIn('ssh_approvals', blocked['plan_diagnostics'])
        with self.subTest(component='ssh_approvals'):
            self.assertNotEqual(plan['plan_diagnostics'].get('ssh_approvals'), validation['components'].get('ssh_approvals'))
            for components in (plan['plan_diagnostics'], validation['components']):
                self.assertRegex(components.get('ssh_approvals', ''), r'^[0-9a-f]{64}$')
                self.assertRegex(components.get('ssh_identity_dependencies', ''), r'^[0-9a-f]{64}$')
            self.assertNotIn('id_disposable', json.dumps(validation))
        with self.subTest(binding='ssh_approvals'):
            status, events, challenges = self.peer(plan=plan['prepared_plan_id'], mapping=mapping,
                approvals=dict(approval, bundle_id='0' * 64), comparison=receipt)
            self.assertEqual(status, 2)
            self.assertFalse(challenges)
            failure = events[-1]['data']
            self.assertFalse(failure['publication_occurred'])
            self.assertEqual(failure['secure_restore_status'], 'failed')
            self.assertEqual((failure['code'], failure.get('freshness_check'), failure.get('domain')),
                             ('stale_plan', 'secure_selection', 'ssh-configuration'))
        status, events, _ = self.peer(plan=plan['prepared_plan_id'], mapping=mapping, approvals=approval, comparison=receipt)
        self.assertEqual(status, 0, events)
        self.assertTrue((directory / 'id_disposable').exists()); self.assertFalse((self.home / '.ssh/id_disposable').exists())
        self.assertIn(b'IdentityFile ~/keys/id_disposable', (self.home / '.ssh/config').read_bytes())
        before = [(str(path.relative_to(self.home)), path.stat().st_ino, path.stat().st_mtime_ns,
                   path.read_bytes() if path.is_file() else None) for path in sorted(self.home.rglob('*'))]
        repeated = self.resolution_prepare(mapping, approval)
        self.assertTrue(repeated['readiness']['ready'])
        self.assertEqual(repeated['ssh_resolution']['action'], 'noop')
        self.assertTrue(repeated['ssh_resolution']['pending'])
        self.assertFalse(repeated['ssh_resolution']['ready'], 'Locked keys still need fresh authenticated comparison')
        status, events, challenges = self.peer(operation='secure_restore_compare',
            plan=repeated['prepared_plan_id'], mapping=mapping, approvals=approval)
        self.assertEqual(status, 0, events)
        self.assertEqual([row['kind'] for row in challenges], ['bundle_unlock'])
        receipt = next(row['data'] for row in events if row['type'] == 'result')
        self.assertEqual(receipt['decision'], 'all_match')
        self.assertEqual(receipt['ssh_resolution']['action'], 'noop')
        self.assertTrue(receipt['ssh_resolution']['ready'])
        self.assertFalse(receipt['ssh_resolution']['pending'])
        self.assertEqual(receipt['ssh_host_presentation']['hosts'][0]['state'], 'matching')
        self.assertEqual(before, [(str(path.relative_to(self.home)), path.stat().st_ino, path.stat().st_mtime_ns,
            path.read_bytes() if path.is_file() else None) for path in sorted(self.home.rglob('*'))])

    def test_ssh_review_cancelled_challenge_has_single_terminal(self):
        fixtures.RestorePrepareTests.pack(self, secure=True)
        self.dependency_snapshot(['/old-home/id_disposable'])
        proposal = dict(version=1, bundle_id=bundle.fingerprint(self.archive), items=[dict(
            host_id='restore:' + hashlib.sha256(b'ssh-configuration\0private-host').hexdigest(), index=0,
            original='/old-home/id_disposable', reference='~/.ssh/id_disposable', identity_id='a' * 64, approved=False)])
        # The disposable helper only asks a question. Real Core validates the
        # response on the private socket before forwarding anything to it.
        helper = self.project / 'scripts/ssh-identity-migrate.sh'
        helper.parent.mkdir()
        helper.write_text("""#!/usr/bin/env python3
import sys
sys.path.insert(0, 'modules/migration')
from secret_input import Input
assert sys.argv[1] == 'application-compare'
channel = Input(int(sys.argv[sys.argv.index('--application-channel-fd') + 1]),
                sys.argv[sys.argv.index('--operation-id') + 1])
channel.ask('bundle_unlock')
raise AssertionError('unexpected response')
""")
        helper.chmod(0o700)

        def wrong_nonce(challenge, *_):
            nonce = bytes.fromhex(challenge['challenge_id'])
            return struct.pack('!I', 17) + bytes([nonce[0] ^ 1]) + nonce[1:] + b'C'

        for answer, code, status in ((wrong_nonce, 'secure_channel_invalid', 2),
                                     (lambda *_: 'cancel', 'secure_cancelled', 130)):
            with self.subTest(code=code):
                actual, events, challenges = self.peer(answer, plan='unused', operation='ssh_restore_review',
                                                       approvals=proposal)
                self.assertEqual([row['kind'] for row in challenges], ['bundle_unlock'])
                self.assertEqual([row['type'] for row in events],
                                 ['started', 'phase_started', 'secure_challenge_waiting', 'failed'])
                self.assertEqual(events[1]['data']['phase'], 'secure_compare')
                self.assertEqual(events[-1]['data']['code'], code)
                for private in (challenges[0]['challenge_id'], 'id_disposable', 'private-host', str(self.home)):
                    self.assertNotIn(private, json.dumps(events))
                self.assertFalse((self.private_temp / 'ssh-restore-references.json').exists())
                self.assertFalse(list(self.private_temp.glob('mbt-ssh-review-*')))
                self.assertFalse(list(self.home.iterdir()))
                self.assertFalse((self.root / 'mutations').exists())
                self.assertEqual(actual, status, events)

    def test_ssh_review_exit_and_cancellation_boundaries(self):
        fixtures.RestorePrepareTests.pack(self)
        self.dependency_snapshot(['/old-home/id_disposable'])
        request = dict(protocol_version=1, operation_id='ssh-review', operation='ssh_restore_review',
                       parameters=dict(path=str(self.archive), selection=dict(categories=['ssh-configuration'], items={})))
        child = """
import os, signal, sys, tempfile
sys.path.insert(0, 'modules/core/application-interface')
import core
mode = sys.argv[1]
def interrupt(*args):
    print(mode, file=sys.stderr, flush=True)
    os.kill(os.getpid(), signal.SIGTERM)
if mode == 'before':
    core.restore_fingerprint = interrupt
original = tempfile.TemporaryDirectory.__exit__
def finish(directory, *args):
    result = original(directory, *args)
    if os.path.basename(directory.name).startswith('mbt-ssh-review-'):
        if mode == 'cleanup-error':
            raise OSError('private-cleanup-detail')
        if mode == 'cleanup-term':
            interrupt()
    return result
tempfile.TemporaryDirectory.__exit__ = finish
sys.exit(core.main('3.4.0'))
"""
        inventory = self.private_temp / 'ssh-restore-references.json'
        for mode, status, code in (('success', 0, None), ('cleanup-error', 2, 'ssh_review_unavailable'),
                                   ('before', 130, 'cancelled'), ('cleanup-term', 130, 'cancelled')):
            with self.subTest(mode=mode):
                inventory.unlink(missing_ok=True)
                proc = subprocess.run([sys.executable, '-I', '-B', '-c', child, mode], input=json.dumps(request).encode(),
                                      capture_output=True, env=self.environment, cwd=self.project, timeout=30)
                events = [json.loads(line) for line in proc.stdout.splitlines()]
                if status == 130:
                    self.assertIn(mode.encode(), proc.stderr)
                self.assertEqual(proc.returncode, status, events)
                if code is None:
                    self.assertEqual([row['type'] for row in events], ['started', 'result', 'completed'])
                    self.assertEqual(events[1]['data']['status'], 'reviewed')
                    self.assertEqual(json.loads(inventory.read_bytes())['operation_id'], 'ssh-review')
                else:
                    self.assertEqual([row['type'] for row in events], ['started', 'failed'])
                    self.assertEqual(events[-1]['data']['code'], code)
                for private in ('private-cleanup-detail', 'id_disposable', 'private-host', str(self.home)):
                    self.assertNotIn(private, json.dumps(events))
                self.assertFalse(list(self.private_temp.glob('mbt-ssh-review-*')))
                self.assertFalse(list(self.home.iterdir()))

    def test_inline_secure_review_is_explicit_read_only_and_destination_bound(self):
        self.fixture(protected=True); self.dependency_snapshot(['/old-home/id_disposable'])
        directory = self.home / 'keys'; directory.mkdir(mode=0o700)
        mapping, inventory = self.inventory_mapping([directory])
        row = inventory['items'][0]
        proposal = dict(version=1, bundle_id=inventory['bundle_id'], items=[dict(
            host_id='restore:' + hashlib.sha256(b'ssh-configuration\0private-host').hexdigest(), index=0,
            original='/old-home/id_disposable', reference='~/keys/id_disposable', identity_id=row['identity_id'], approved=False)])
        status, events, challenges = self.peer(operation='ssh_restore_review', mapping=mapping, approvals=proposal)
        self.assertEqual(status, 0, events)
        self.assertEqual([item['kind'] for item in challenges], ['bundle_unlock'])
        reviewed = json.loads((self.private_temp / 'ssh-restore-references.json').read_bytes())
        self.assertEqual(reviewed['items'][0]['proposal'], dict(reference='~/keys/id_disposable', identity_id=row['identity_id'], status='selected_expected'))
        self.assertFalse((self.home / '.ssh').exists()); self.assertEqual(list(directory.iterdir()), [])
        for private in ('id_disposable', '/old-home', 'private-host', row['identity_id'], str(self.home)):
            self.assertNotIn(private, json.dumps(events))
        proposal['items'][0]['reference'] = '~/.ssh/id_disposable'
        status, events, _ = self.peer(operation='ssh_restore_review', mapping=mapping, approvals=proposal)
        self.assertEqual(status, 0, events)
        reviewed = json.loads((self.private_temp / 'ssh-restore-references.json').read_bytes())
        self.assertIsNone(reviewed['items'][0]['proposal'])
        self.assertFalse((self.home / '.ssh').exists()); self.assertEqual(list(directory.iterdir()), [])

    def test_v2_failed_cancelled_import_and_changed_target_never_publish(self):
        self.fixture(protected=True); self.dependency_snapshot(['~/.ssh/id_disposable']); self.ssh_bootstrap()
        plan, _, receipt = self.dependency_compare()
        for answer, code in ((lambda c,n,p: 'wrong-test-only' if c['kind']=='ssh_key_unlock' else None, 'secure_key_unlock_rejected'),
                             (lambda c,n,p: 'cancel' if c['kind']=='import_confirmation' else None, 'secure_cancelled')):
            with self.subTest(code=code):
                status, events, _ = self.peer(answer, plan=plan['prepared_plan_id'], comparison=receipt)
                self.assertNotEqual(status, 0, events); self.assertEqual(events[-1]['data']['code'], code)
                self.assertFalse((self.home / '.ssh/config').exists()); self.assertFalse((self.home / '.ssh/id_disposable').exists())
        def changed(challenge, number, process):
            if challenge['kind'] == 'import_confirmation':
                target = self.home / '.ssh'; target.mkdir(mode=0o700)
                bundle.write_file(target / 'config', b'# appeared during confirmation\n')
        status, events, _ = self.peer(changed, plan=plan['prepared_plan_id'], comparison=receipt)
        self.assertNotEqual(status, 0, events)
        self.assertEqual((self.home / '.ssh/config').read_bytes(), b'# appeared during confirmation\n')
        self.assertNotIn(b'Host ', (self.home / '.ssh/config').read_bytes())

    def test_dependency_default_authenticated_and_read_only(self):
        private, public = self.fixture(protected=True)
        self.dependency_snapshot(['~/.ssh/id_disposable'])
        plan, finding, receipt = self.dependency_compare()
        self.assertEqual(plan['ssh_identity_dependencies']['findings'], ['missing'])
        self.assertEqual(finding['findings'], ['selected_expected'])
        self.assertEqual(receipt['decision'], 'import_required')
        self.assertEqual(receipt['ssh_host_presentation']['hosts'][0]['disposition'], 'planned')
        self.assertFalse((self.home / '.ssh').exists())
        directory = self.home / '.ssh'; directory.mkdir(mode=0o700)
        for suffix, raw in (('', private), ('.pub', public)):
            target = directory / ('id_disposable' + suffix)
            target.write_bytes(raw); target.chmod(0o600)
        before = [(p.name, p.stat().st_ino, p.stat().st_mtime_ns, p.read_bytes()) for p in sorted(directory.iterdir())]
        plan, finding, receipt = self.dependency_compare()
        self.assertEqual(plan['ssh_identity_dependencies']['findings'], ['unresolved'])
        self.assertEqual(finding['findings'], ['selected_expected'], 'authenticated encrypted envelope is still not a local unlocked pair')
        self.assertEqual(receipt['decision'], 'all_match')
        self.assertEqual(receipt['ssh_host_presentation']['hosts'][0]['disposition'], 'planned')
        self.assertEqual(before, [(p.name, p.stat().st_ino, p.stat().st_mtime_ns, p.read_bytes()) for p in sorted(directory.iterdir())])
        self.assertFalse((directory / 'config').exists())
        self.assertFalse((self.project / 'config/generated').exists())

        def changed_config(challenge, _number, _process):
            if challenge['kind'] == 'bundle_unlock':
                bundle.write_file(directory / 'config', b'# external change during comparison\n')
        status, events, _ = self.peer(changed_config, operation='secure_restore_compare', plan=plan['prepared_plan_id'])
        self.assertEqual(status, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(any('ssh_host_presentation' in event.get('data', {}) for event in events))
        self.assertEqual((directory / 'config').read_bytes(), b'# external change during comparison\n')

    def test_dependency_custom_selected_excluded_and_changed_mapping(self):
        self.multiple_fixture(protected=True)
        target = self.home / 'keys'; target.mkdir(mode=0o700)
        self.dependency_snapshot(['~/keys/id_external', '~/.ssh/id_disposable'])
        mapping, inventory = self.selective_mapping({'id_external'}, [None, target])
        plan, finding, receipt = self.dependency_compare(mapping)
        self.assertEqual(finding['findings'], ['missing', 'selected_expected'])
        self.assertEqual(list(target.iterdir()), [])
        old_plan = plan['prepared_plan_id']
        for row in mapping['items']:
            if row['selected']:
                row['directory'] = None
        status, events, challenges = self.peer(operation='secure_restore_compare', mapping=mapping, plan=old_plan)
        self.assertEqual(status, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(challenges)
        _, finding, _ = self.dependency_compare(mapping)
        self.assertEqual(finding['findings'], ['missing'])
        self.dependency_snapshot(['~/keys/id_external'])
        status, events = self.destination_prepare(mapping)
        self.assertEqual(status, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse((self.home / '.ssh').exists())

    def test_dependency_conflict_and_absolute_stay_unqualified(self):
        self.fixture()
        self.dependency_snapshot(['~/.ssh/id_disposable', '/old-home/id_disposable'])
        directory = self.home / '.ssh'; directory.mkdir(mode=0o700)
        target = directory / 'id_disposable'; target.write_bytes(b'preserve conflict'); target.chmod(0o600)
        _, finding, receipt = self.dependency_compare()
        self.assertEqual(finding['findings'], ['unresolved', 'unsafe_target'])
        self.assertEqual(receipt['decision'], 'conflict')
        self.assertEqual(receipt['ssh_host_presentation']['hosts'][0]['disposition'], 'blocked')
        self.assertEqual(target.read_bytes(), b'preserve conflict')
        self.assertFalse(Path(str(target) + '.pub').exists())
        self.assertFalse((directory / 'config').exists())

    def test_dependency_private_evidence_fails_closed(self):
        self.fixture()
        self.dependency_snapshot(['~/.ssh/id_disposable'])
        result, events = self.invoke(secure=True)
        self.assertEqual(result.returncode, 0, events)
        plan = events[1]['data']['prepared_plan_id']
        source = self.project / 'modules/migration/secret_input.py'
        original = source.read_text()
        marker = 'message.update(version=2, target=target, pair_digest=pair_digest)'
        self.assertEqual(original.count(marker), 1)
        for replacement in ('return', "message.update(version=2, target=target, pair_digest=['invalid', 'invalid'])",
                            "message.update(version=2, target=target, pair_digest=['a' * 64, 'b' * 64])",
                            "message.update(version=2, target='identical', pair_digest=pair_digest)"):
            with self.subTest(replacement=replacement):
                source.write_text(original.replace(marker, replacement))
                status, events, challenges = self.peer(operation='secure_restore_compare', plan=plan)
                self.assertEqual(status, 2, events)
                self.assertEqual(events[-1]['data']['code'], 'secure_channel_invalid')
                self.assertEqual([c['kind'] for c in challenges], ['bundle_unlock'])
                self.assertFalse(any(row['type'] == 'ssh_identity_dependencies' for row in events))
                self.assertFalse((self.home / '.ssh').exists())

    def multiple_fixture(self, *, protected=False, count=2, prepare=True):
        pairs = {'id_disposable': self.fixture(protected=protected, prepare=prepare)}
        for name in ['id_external', 'id_third'][:count - 1]:
            key = self.root / name
            subprocess.run(['ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-f', str(key)], check=True)
            pairs[name] = (key.read_bytes(), Path(str(key) + '.pub').read_bytes())
        self.publish_pairs(pairs)
        return pairs

    def publish_pairs(self, pairs):
        lines = ['toolkit-ssh-identities', 'version=1', 'count=' + str(len(pairs))]
        for name, (private, public) in pairs.items():
            fp = 'SHA256:' + base64.b64encode(hashlib.sha256(base64.b64decode(public.split()[1])).digest()).decode().rstrip('=')
            lines.append('\t'.join((name, 'ssh-ed25519', fp, str(len(private)), hashlib.sha256(private).hexdigest(), str(len(public)), hashlib.sha256(public).hexdigest())))
        with tarfile.open(self.root / 'payload.tar', 'w', format=tarfile.USTAR_FORMAT) as archive:
            for name, raw in [('manifest', ('\n'.join(lines) + '\n').encode())] + [
                    ('keys/' + name + suffix, raw) for name, pair in pairs.items() for suffix, raw in zip(('', '.pub'), pair)]:
                member = tarfile.TarInfo(name); member.size = len(raw); archive.addfile(member, io.BytesIO(raw))
        (self.stage / 'secure.age').unlink(); self.archive.unlink()
        encrypt(REAL_AGE, self.root / 'payload.tar', self.stage / 'secure.age')
        (self.stage / 'secure.age').chmod(0o600)
        bundle.pack(self.stage, self.archive, '/Users/source')

    def selective_mapping(self, names, directories):
        mapping, inventory = self.inventory_mapping(directories)
        selected = {row['identity_id'] for row in inventory['items'] if row['name'] in names}
        mapping['version'] = 2
        for row in mapping['items']:
            row['selected'] = row['identity_id'] in selected
        return mapping, inventory

    def test_selective_protected_excluded_conflict_and_repeat(self):
        pairs = self.multiple_fixture(protected=True)
        target = self.root.resolve() / 'chosen-private'; target.mkdir(mode=0o700)
        unsafe = self.root.resolve() / 'excluded-unsafe'; unsafe.mkdir(mode=0o777); unsafe.chmod(0o777)
        preserved = unsafe / 'id_disposable.pub'; preserved.write_bytes(b'excluded conflict')
        before = preserved.stat()
        mapping, inventory = self.selective_mapping({'id_external'}, [unsafe, target])
        plan, comparison = self.destination_comparison(mapping)
        self.assertEqual(comparison['decision'], 'import_required')
        status, events, challenges = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertEqual(status, 0, events)
        self.assertEqual([c['kind'] for c in challenges], ['bundle_unlock', 'import_confirmation'])
        self.assertEqual(events[-2]['data']['verification']['verified_count'], 1)
        self.assertEqual((target / 'id_external').read_bytes(), pairs['id_external'][0])
        self.assertEqual((target / 'id_external.pub').read_bytes(), pairs['id_external'][1])
        self.assertEqual(preserved.read_bytes(), b'excluded conflict')
        self.assertEqual([getattr(preserved.stat(), k) for k in ('st_ino', 'st_mode', 'st_size', 'st_mtime_ns', 'st_ctime_ns')],
                         [getattr(before, k) for k in ('st_ino', 'st_mode', 'st_size', 'st_mtime_ns', 'st_ctime_ns')])
        self.assertEqual(unsafe.stat().st_mode & 0o777, 0o777)
        self.assertFalse((unsafe / 'id_disposable').exists()); self.assertFalse((self.home / '.ssh').exists())
        for value in [str(target), str(unsafe)] + [r[k] for r in inventory['items'] for k in ('identity_id', 'name', 'fingerprint')]:
            self.assertNotIn(value, json.dumps(events))
            for log in (self.project / 'logs').rglob('*'):
                if log.is_file(): self.assertNotIn(value.encode(), log.read_bytes())
        before = (target / 'id_external').stat()
        plan, comparison = self.destination_comparison(mapping)
        self.assertEqual(comparison['decision'], 'all_match')
        status, events, challenges = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertNotEqual(status, 0, events)
        self.assertEqual(events[-1]['data']['code'], 'no_executable_work')
        self.assertFalse(challenges)
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])
        self.assertEqual([getattr((target / 'id_external').stat(), k) for k in ('st_ino', 'st_mode', 'st_size', 'st_mtime_ns', 'st_ctime_ns')],
                         [getattr(before, k) for k in ('st_ino', 'st_mode', 'st_size', 'st_mtime_ns', 'st_ctime_ns')])

        # The same selection can explicitly finish a collected operation. The
        # comparison alone gives no authority; obtain a fresh bound plan.
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        import external_state
        with external_state.Lifecycle(self.home) as owner:
            receipt = dict(owner.value, contract=2, state='collected', quiescence_confirmed=True, target=owner.target)
            external_state.journal(None, receipt, owner.directory_fd)
        fresh, bound = self.destination_comparison(mapping)
        self.assertNotEqual(fresh, plan)
        self.assertEqual(bound['decision'], 'all_match')
        status, events, challenges = self.peer(mapping=mapping, plan=fresh, comparison=bound)
        self.assertEqual(status, 0, events)
        self.assertTrue(any(c['kind'] == 'bundle_unlock' for c in challenges))
        self.assertEqual(events[-2]['data']['verification']['verdict'], 'selected_requirements_verified')
        self.assertEqual((target / 'id_external').stat().st_ctime_ns, before.st_ctime_ns)
        self.assertEqual(preserved.read_bytes(), b'excluded conflict')

    def test_selective_selected_conflict_blocks_subset(self):
        self.multiple_fixture(count=3)
        targets = [self.root.resolve() / name for name in ('one', 'two', 'excluded')]
        for target in targets: target.mkdir(mode=0o700)
        preserved = targets[1] / 'id_external.pub'; preserved.write_bytes(b'conflicting selected pair')
        mapping, _ = self.selective_mapping({'id_disposable', 'id_external'}, targets)
        plan, comparison = self.destination_comparison(mapping)
        self.assertEqual(comparison['decision'], 'conflict')
        status, events, challenges = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertNotEqual(status, 0); self.assertFalse(challenges)
        self.assertEqual(list(targets[0].iterdir()), []); self.assertEqual(list(targets[2].iterdir()), [])
        self.assertEqual(preserved.read_bytes(), b'conflicting selected pair')

    def test_selective_unselected_default_conflict_and_inactive_destination(self):
        pairs = self.multiple_fixture()
        ssh = self.home / '.ssh'; ssh.mkdir(mode=0o700)
        preserved = ssh / 'id_disposable.pub'; preserved.write_bytes(b'excluded default conflict')
        mapping, _ = self.selective_mapping({'id_external'}, [None, None])
        _, comparison = self.destination_comparison(mapping)
        self.assertEqual(comparison['decision'], 'import_required')
        unsafe = self.root.resolve() / 'unsafe-unused'; unsafe.mkdir(mode=0o700); unsafe.chmod(0o777)
        next(row for row in mapping['items'] if not row['selected'])['directory'] = str(unsafe)
        status, events = self.destination_prepare(mapping); self.assertEqual(status, 0, events)
        self.assertEqual(events[1]['data']['secure_destination_scope'], 'default')
        plan, comparison = self.destination_comparison(mapping)
        status, events, _ = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertEqual(status, 0, events)
        self.assertEqual((ssh / 'id_external').read_bytes(), pairs['id_external'][0])
        self.assertEqual(preserved.read_bytes(), b'excluded default conflict')
        self.assertFalse((ssh / 'id_disposable').exists()); self.assertEqual(list(unsafe.iterdir()), [])

    def test_selective_multiple_locations_and_legacy_whole_package(self):
        pairs = self.multiple_fixture()
        status, prepared = self.invoke(secure=True)
        self.assertEqual(status.returncode, 0, prepared)
        status, events, _ = self.peer(plan=prepared[1]['data']['prepared_plan_id'])
        self.assertEqual(status, 0, events)
        self.assertEqual(events[-2]['data']['verification']['verified_count'], 2)
        for name, pair in pairs.items(): self.assertEqual((self.home / '.ssh' / name).read_bytes(), pair[0])
        targets = [self.root.resolve() / name for name in ('first-location', 'second-location')]
        for target in targets: target.mkdir(mode=0o700)
        for suffix, raw in zip(('', '.pub'), pairs['id_disposable']):
            path = targets[0] / ('id_disposable' + suffix); path.write_bytes(raw); path.chmod(0o600)
        before = (targets[0] / 'id_disposable').stat()
        mapping, _ = self.selective_mapping(set(pairs), targets)
        plan, comparison = self.destination_comparison(mapping)
        status, events, _ = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertEqual(status, 0, events)
        self.assertEqual(events[-2]['data']['verification']['verified_count'], 2)
        self.assertEqual((targets[0] / 'id_disposable').stat().st_ino, before.st_ino)
        self.assertEqual((targets[0] / 'id_disposable').stat().st_mtime_ns, before.st_mtime_ns)
        for (name, pair), target in zip(pairs.items(), targets):
            self.assertEqual((target / name).read_bytes(), pair[0])
            self.assertEqual((target / (name + '.pub')).read_bytes(), pair[1])

    def test_selective_invalid_context_and_unknown_ids(self):
        self.multiple_fixture()
        mapping, _ = self.selective_mapping({'id_external'}, [None, None])
        for kind in ('duplicate', 'bad-id', 'non-bool', 'missing-flag', 'v1-with-flags', 'unknown-version', 'too-many'):
            invalid = json.loads(json.dumps(mapping))
            if kind == 'duplicate': invalid['items'][1]['identity_id'] = invalid['items'][0]['identity_id']
            elif kind == 'bad-id': invalid['items'][0]['identity_id'] = 'forged'
            elif kind == 'non-bool': invalid['items'][0]['selected'] = 1
            elif kind == 'missing-flag': del invalid['items'][0]['selected']
            elif kind == 'v1-with-flags': invalid['version'] = 1
            elif kind == 'unknown-version': invalid['version'] = 3
            else: invalid['items'] *= 17
            with self.subTest(kind=kind):
                status, events = self.destination_prepare(invalid)
                self.assertNotEqual(status, 0); self.assertEqual(events[-1]['data']['code'], 'secure_input_invalid')
        selected = next(row for row in mapping['items'] if row['selected'])
        selected['identity_id'] = 'a' * 64; mapping['items'].sort(key=lambda row: row['identity_id'])
        status, events = self.destination_prepare(mapping); self.assertEqual(status, 0, events)
        status, events, _ = self.peer(operation='secure_restore_compare', mapping=mapping, plan=events[1]['data']['prepared_plan_id'])
        self.assertNotEqual(status, 0); self.assertEqual(events[-1]['data']['code'], 'secure_target_changed')
        self.assertFalse((self.home / '.ssh').exists())

    def test_selective_zero_does_not_import_and_allows_ordinary(self):
        self.multiple_fixture(protected=True)
        (self.project / 'bin').mkdir()
        shutil.copy2(ROOT / 'scripts/install-bs.sh', self.project / 'scripts/install-bs.sh')
        shutil.copy2(ROOT / 'bin/bs', self.project / 'bin/bs')
        (self.root / 'bin/bs').symlink_to(self.project / 'bin/bs')
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('[workspace-folders]\n', '[workspace-folders]\nProjects\n'))
        self.archive.unlink(); bundle.pack(self.stage, self.archive, '/Users/source')
        mapping, _ = self.selective_mapping(set(), [self.root.resolve() / 'missing-excluded', None])
        status, events = self.destination_prepare(mapping); self.assertEqual(status, 0, events)
        plan = events[1]['data']
        self.assertFalse(plan['include_secure'])
        self.assertTrue(any(row['domain'] != 'secure-ssh-identities' for row in plan['plan']))
        self.assertFalse(any(row['domain'] == 'secure-ssh-identities' for row in plan['plan']))
        status, events, challenges = self.peer(mapping=mapping, plan=plan['prepared_plan_id'])
        self.assertEqual(status, 0, events); self.assertFalse(challenges)
        self.assertEqual(events[-2]['data']['secure_restore_status'], 'not_selected')
        self.assertTrue((self.home / 'Projects').is_dir())
        self.assertFalse(any(row.get('phase') == 'secure_import' for row in events))
        self.assertFalse((self.home / '.ssh').exists())

    def test_selective_stale_selection_bundle_and_destination(self):
        pairs = self.multiple_fixture()
        target = self.root.resolve() / 'selected'; target.mkdir(mode=0o700)
        mapping, _ = self.selective_mapping({'id_external'}, [None, target])
        plan, comparison = self.destination_comparison(mapping)
        original = json.loads(json.dumps(mapping))
        for row in mapping['items']: row['selected'] = not row['selected']
        status, events, challenges = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertNotEqual(status, 0); self.assertEqual(events[-1]['data']['code'], 'stale_plan'); self.assertFalse(challenges)
        mapping = original
        target.rename(target.with_name('previous')); target.mkdir(mode=0o700)
        status, events, challenges = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertNotEqual(status, 0); self.assertEqual(events[-1]['data']['code'], 'stale_plan'); self.assertFalse(challenges)
        self.publish_pairs(pairs)
        status, events = self.destination_prepare(mapping)
        self.assertNotEqual(status, 0); self.assertEqual(events[-1]['data']['code'], 'stale_plan')

    def test_selective_excluded_malformed_entry_still_rejected(self):
        pairs = self.multiple_fixture()
        mapping, _ = self.selective_mapping({'id_external'}, [None, None])
        pairs['id_disposable'] = (b'not an OpenSSH envelope', pairs['id_disposable'][1])
        self.publish_pairs(pairs)
        mapping['bundle_id'] = bundle.fingerprint(self.archive)
        status, events = self.destination_prepare(mapping); self.assertEqual(status, 0, events)
        status, events, challenges = self.peer(operation='secure_restore_compare', mapping=mapping, plan=events[1]['data']['prepared_plan_id'])
        self.assertNotEqual(status, 0); self.assertEqual(events[-1]['data']['code'], 'secure_payload_invalid')
        self.assertEqual([row['kind'] for row in challenges], ['bundle_unlock'])
        self.assertFalse((self.home / '.ssh').exists())

    def test_selective_password_cancel_and_interrupted_subset(self):
        self.check_incomplete_subset("raise OSError('disposable failure')", check_password=True)

    def test_selective_sigterm_interrupted_subset_retains_fence(self):
        self.check_incomplete_subset('os.kill(os.getpid(), signal.SIGTERM)')

    def check_incomplete_subset(self, failure, *, check_password=False):
        # Each publication fault needs its own HOME, project and destinations.
        self.multiple_fixture(count=3)
        targets = [self.root.resolve() / name for name in ('one', 'two', 'excluded')]
        for target in targets: target.mkdir(mode=0o700)
        preserved = targets[2] / 'id_third'; preserved.write_bytes(b'untouched excluded identity')
        mapping, _ = self.selective_mapping({'id_disposable', 'id_external'}, targets)

        def assert_preserved():
            self.assertEqual(list(targets[0].iterdir()), [])
            self.assertEqual(list(targets[1].iterdir()), [])
            self.assertEqual(list(targets[2].iterdir()), [preserved])
            self.assertEqual(preserved.read_bytes(), b'untouched excluded identity')

        if check_password:
            plan, _ = self.destination_comparison(mapping)
            for answer, code in (('wrong passphrase', 'secure_unlock_rejected'), ('cancel', 'secure_cancelled')):
                status, events, challenges = self.peer(lambda *_: answer, operation='secure_restore_compare',
                                                       mapping=mapping, plan=plan)
                self.assertNotEqual(status, 0, events)
                self.assertEqual(events[-1]['data']['code'], code)
                self.assertTrue(challenges and all(c['kind'] == 'bundle_unlock' for c in challenges))
                self.assertFalse(events[-1]['data']['publication_occurred'])
                self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])
                self.assertEqual(list(self.home.iterdir()), [])
                assert_preserved()
        self.check_incomplete_publication(mapping, failure, assert_preserved)

    def test_custom_destinations_mixed_and_repeated_preview(self):
        pairs = self.multiple_fixture()
        target = self.root.resolve() / 'private custom-ключи'; target.mkdir(mode=0o700)
        mapping, _ = self.inventory_mapping([None, target])
        plan, comparison = self.destination_comparison(mapping)
        repeat, again = self.destination_comparison(mapping)
        self.assertEqual(plan, repeat); self.assertEqual(comparison['target_state'], again['target_state'])
        self.assertEqual(comparison['decision'], 'import_required')
        status, events, _ = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertEqual(status, 0, events)
        for name, directory in [('id_disposable', self.home / '.ssh'), ('id_external', target)]:
            self.assertEqual((directory / name).read_bytes(), pairs[name][0])
            self.assertEqual((directory / (name + '.pub')).read_bytes(), pairs[name][1])
            self.assertEqual((directory / name).stat().st_mode & 0o777, 0o600)
        _, repeated = self.destination_comparison(mapping)
        self.assertEqual(repeated['decision'], 'all_match')
        for path in (target, target / 'id_external'):
            self.assertNotIn(str(path), json.dumps(events))
        for log in (self.project / 'logs').rglob('*'):
            if log.is_file(): self.assertNotIn(str(target).encode(), log.read_bytes())

    def test_custom_destinations_multiple_and_matching_pair(self):
        pairs = self.multiple_fixture()
        targets = [self.root.resolve() / name for name in ('custom-one', 'custom-two')]
        for directory in targets: directory.mkdir(mode=0o700)
        for suffix, raw in zip(('', '.pub'), pairs['id_disposable']):
            path = targets[0] / ('id_disposable' + suffix); path.write_bytes(raw); path.chmod(0o600)
        before = (targets[0] / 'id_disposable').stat()
        mapping, _ = self.inventory_mapping(targets)
        plan, comparison = self.destination_comparison(mapping)
        status, events, _ = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertEqual(status, 0, events)
        self.assertEqual((targets[0] / 'id_disposable').stat().st_ino, before.st_ino)
        self.assertEqual((targets[1] / 'id_external').read_bytes(), pairs['id_external'][0])
        self.assertFalse((self.home / '.ssh').exists())

    def test_custom_destination_conflict_blocks_entire_package(self):
        self.multiple_fixture()
        target = self.root.resolve() / 'custom'; target.mkdir(mode=0o700)
        mapping, _ = self.inventory_mapping([None, target])
        # A partial pair blocks every identity, including the default destination.
        (target / 'id_external.pub').write_bytes(b'preserve partial pair')
        plan, comparison = self.destination_comparison(mapping)
        self.assertEqual(comparison['decision'], 'conflict')
        status, events, challenges = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertNotEqual(status, 0); self.assertFalse(challenges)
        self.assertFalse((self.home / '.ssh').exists())
        self.assertEqual((target / 'id_external.pub').read_bytes(), b'preserve partial pair')

    def test_custom_destination_changed_after_preview(self):
        self.fixture()
        target = self.root.resolve() / 'custom'; target.mkdir(mode=0o700)
        mapping, _ = self.inventory_mapping([target])
        plan, comparison = self.destination_comparison(mapping)
        status, prepared = self.destination_prepare(mapping)
        self.assertEqual(status, 0, prepared)
        self.assertEqual(prepared[1]['data']['prepared_plan_id'], plan)
        initial = prepared[1]['data']['plan_diagnostics']
        with self.subTest(binding='secure_destinations'):
            status, events = self.destination_prepare(dict(mapping, bundle_id='0' * 64))
            self.assertEqual(status, 2)
            failure = events[-1]['data']
            self.assertEqual((failure['code'], failure.get('freshness_check'), failure.get('domain')),
                             ('stale_plan', 'secure_selection', 'secure-ssh-identities'))
        target.rename(target.with_name('old-custom')); target.mkdir(mode=0o700)
        status, events, challenges = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertNotEqual(status, 0); self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(challenges); self.assertEqual(list(target.iterdir()), [])
        replacement = events[-1]['data']['plan_validation']['components']
        # Changing only the selected mapping also invalidates preparation.
        mapping['items'][0]['directory'] = str(target.with_name('old-custom'))
        status, events, _ = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertNotEqual(status, 0); self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        remapped = events[-1]['data']['plan_validation']['components']
        for components in (initial, replacement, remapped):
            self.assertRegex(components.get('secure_destinations', ''), r'^[0-9a-f]{64}$')
            self.assertNotIn(str(target.parent), json.dumps(components))
        self.assertEqual(len({row['secure_destinations'] for row in (initial, replacement, remapped)}), 3)

    def test_custom_destination_unsafe_and_case_collisions(self):
        private, public = self.fixture()
        target = self.root.resolve() / 'custom'; target.mkdir(mode=0o700)
        mapping, _ = self.inventory_mapping([target])
        for mode in (0o777, 0o770):
            target.chmod(mode)
            status, _ = self.destination_prepare(mapping); self.assertNotEqual(status, 0)
        target.chmod(0o700)
        alias = target.with_name('alias'); alias.symlink_to(target)
        mapping['items'][0]['directory'] = str(alias)
        status, _ = self.destination_prepare(mapping); self.assertNotEqual(status, 0)
        alias.unlink(); mapping['items'][0]['directory'] = str(target)
        for kind in ('case', 'symlink', 'hardlink', 'different'):
            with self.subTest(kind=kind):
                p = target / ('ID_DISPOSABLE' if kind == 'case' else 'id_disposable')
                q = target / 'id_disposable.pub'
                if kind == 'symlink': p.symlink_to(self.identity)
                elif kind == 'hardlink': os.link(self.identity, p)
                else: p.write_bytes(b'different' if kind == 'different' else private); p.chmod(0o600)
                q.write_bytes(public); q.chmod(0o644)
                _, comparison = self.destination_comparison(mapping)
                self.assertEqual(comparison['decision'], 'conflict')
                p.unlink(); q.unlink()

    def test_custom_inventory_wrong_password_cancel_and_bundle_binding(self):
        self.fixture()
        for answer in ('wrong disposable passphrase', 'cancel'):
            status, events, _ = self.peer(lambda *_: answer, operation='secure_restore_inventory')
            self.assertNotEqual(status, 0)
            self.assertFalse((self.private_temp / 'secure-restore-inventory.json').exists())
            self.assertFalse((self.home / '.ssh').exists())
        target = self.root.resolve() / 'custom'; target.mkdir(mode=0o700)
        mapping, _ = self.inventory_mapping([target])
        # Valid legacy Bundle v1 and the same identities, re-encrypted to new bytes.
        (self.stage / 'secure.age').unlink()
        encrypt(REAL_AGE, self.root / 'payload.tar', self.stage / 'secure.age')
        (self.stage / 'secure.age').chmod(0o600)
        self.archive.unlink(); bundle.pack(self.stage, self.archive, '/Users/source')
        self.assertNotEqual(mapping['bundle_id'], bundle.fingerprint(self.archive))
        status, events = self.destination_prepare(mapping)
        self.assertNotEqual(status, 0); self.assertEqual(events[-1]['data']['code'], 'stale_plan')


    def test_custom_destination_identity_binding_and_required_compare(self):
        self.fixture()
        target = self.root.resolve() / 'custom'; target.mkdir(mode=0o700)
        mapping, _ = self.inventory_mapping([target])
        plan, comparison = self.destination_comparison(mapping)
        status, events, challenges = self.peer(mapping=mapping, plan=plan)
        self.assertNotEqual(status, 0); self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(challenges)
        mapping['items'][0]['identity_id'] = 'a' * 64
        status, events = self.destination_prepare(mapping)
        self.assertEqual(status, 0, events)
        plan = events[1]['data']['prepared_plan_id']
        status, events, _ = self.peer(operation='secure_restore_compare', mapping=mapping, plan=plan)
        self.assertNotEqual(status, 0); self.assertEqual(events[-1]['data']['code'], 'secure_target_changed')
        self.assertEqual(list(target.iterdir()), [])

    def test_custom_destination_failed_and_interrupted_publication(self):
        self.check_incomplete_destination("raise OSError('disposable failure')")

    def test_custom_destination_interrupted_publication_retains_fence(self):
        self.check_incomplete_destination('os.kill(os.getpid(), signal.SIGTERM)')

    def check_incomplete_destination(self, failure):
        self.multiple_fixture()
        target = self.root.resolve() / 'custom'; target.mkdir(mode=0o700)
        sentinel = target / 'preserve'; sentinel.write_bytes(b'existing user file')
        mapping, _ = self.inventory_mapping([None, target])

        def assert_preserved():
            self.assertEqual(list(target.iterdir()), [sentinel])
            self.assertEqual(sentinel.read_bytes(), b'existing user file')

        self.check_incomplete_publication(mapping, failure, assert_preserved)

    def check_incomplete_publication(self, mapping, failure, assert_preserved):
        importer = self.project / 'modules/migration/package.sh'
        original = importer.read_text()
        marker = '        target_dir_still_visible(dirfd)\n        relative = name + suffix'
        self.assertEqual(original.count(marker), 1)
        plan, comparison = self.destination_comparison(mapping)
        self.assertEqual(comparison['decision'], 'import_required')
        self.assertEqual(list(self.home.iterdir()), [])
        importer.write_text(original.replace(marker, "        if name == 'id_external' and suffix == '.pub':\n            " + failure + '\n' + marker))
        try:
            status, events, challenges = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        finally:
            importer.write_text(original)
        self.assertNotEqual(status, 0, events)
        self.assertEqual([c['kind'] for c in challenges], ['bundle_unlock', 'import_confirmation'])
        self.assertTrue(events[-1]['data']['target_mutation_may_have_started'])
        self.assertFalse((self.home / '.ssh').exists())
        assert_preserved()
        self.assertFalse(any(e['type'] == 'verification_record' and e['data'].get('conformity') == 'verified' for e in events))
        self.assertTrue(events[-1]['data']['unknown_consequences'])
        self.assertEqual(events[-1]['data']['recovery_reason'], 'operation_collection_missing')
        directory = self.home / 'Library/Application Support/Macseed/ExternalProcesses'
        journal, lock = directory / 'active.json', directory / 'lifecycle.lock'
        retained = journal.read_bytes()
        owner = lock.read_bytes()
        self.assertRegex(owner, rb'^[0-9a-f]{32}\Z')
        self.assertEqual(json.loads(retained), dict(contract=1, tool='external_process', owner=owner.decode(),
                                                   state='unknown_consequences', cause='external_execution_unconfirmed'))
        # Fresh inspection may report the fence, but cannot consume it or request credentials.
        status, events = self.destination_prepare(mapping)
        self.assertEqual(status, 0, events)
        blocked = events[1]['data']
        self.assertFalse(blocked['readiness']['ready'])
        self.assertEqual(blocked['readiness']['operation_recovery'], dict(eligible=False, reason='operation_collection_missing'))
        status, events, challenges = self.peer(operation='secure_restore_compare', mapping=mapping,
                                               plan=blocked['prepared_plan_id'])
        self.assertEqual((status, events[-1]['data']['code']), (2, 'secure_comparison_unavailable'))
        self.assertFalse(challenges)
        self.assertFalse(events[-1]['data']['publication_occurred'])
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])
        self.assertEqual((journal.read_bytes(), lock.read_bytes()), (retained, owner))
        status, events, challenges = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertEqual(status, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'privileged_lifecycle_unknown')
        self.assertFalse(events[-1]['data']['publication_started'])
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])
        self.assertFalse(challenges)
        self.assertEqual((journal.read_bytes(), lock.read_bytes()), (retained, owner))
        self.assertFalse((self.home / '.ssh').exists())
        assert_preserved()

    def test_custom_destination_target_change_during_consent(self):
        self.fixture()
        target = self.root.resolve() / 'custom'; target.mkdir(mode=0o700)
        mapping, _ = self.inventory_mapping([target])
        plan, comparison = self.destination_comparison(mapping)
        def changed(challenge, *_):
            if challenge['kind'] == 'import_confirmation':
                (target / 'id_disposable.pub').write_bytes(b'preserve competing file')
        status, events, _ = self.peer(changed, mapping=mapping, plan=plan, comparison=comparison)
        self.assertNotEqual(status, 0); self.assertEqual(events[-1]['data']['code'], 'secure_target_changed')
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])
        self.assertFalse((target / 'id_disposable').exists())
        self.assertEqual((target / 'id_disposable.pub').read_bytes(), b'preserve competing file')

    def test_custom_destination_acl_and_disappearance(self):
        self.fixture()
        target = self.root.resolve() / 'custom'; target.mkdir(mode=0o700)
        mapping, _ = self.inventory_mapping([target])
        for rule, allowed in [('everyone allow add_file', False), ('everyone deny add_file', False), ('everyone deny delete', True)]:
            try:
                subprocess.run(['/bin/chmod', '+a', rule, str(target)], check=True)
                status, events = self.destination_prepare(mapping)
                self.assertEqual(status == 0, allowed, events)
            finally:
                subprocess.run(['/bin/chmod', '-N', str(target)], check=True)
        plan, comparison = self.destination_comparison(mapping)
        target.rmdir()
        status, events, challenges = self.peer(mapping=mapping, plan=plan, comparison=comparison)
        self.assertNotEqual(status, 0); self.assertFalse(challenges)
        self.assertFalse(target.exists()); self.assertFalse((self.home / '.ssh').exists())




class PairProofTests(unittest.TestCase):
    def test_target_change_between_comparison_and_proof_is_not_matching(self):
        from evidence import Evidence
        from restore_destinations import Directory
        # Exercise the actual embedded production function with a deterministic
        # observer race. Both byte sets may already have valid crypto proofs.
        source = (ROOT / 'modules/migration/package.sh').read_text().split("<<'PY'\n", 1)[1].rsplit('\nPY\n', 1)[0]
        tree = ast.parse(source)
        function = next(node for node in tree.body if isinstance(node, ast.FunctionDef) and node.name == 'target_plan')
        class Conflict(Exception):
            pass
        class Invalid(Exception):
            pass
        for changed in (False, True):
            records = [('fixture', 'ssh-ed25519', 'unused', b'saved-private', b'saved-public')]
            namespace = dict(home_check=lambda: None, home='/unused-home', ssh='/unused-fixture',
                             control_namespaces={}, Directory=Directory, evidence=Evidence(),
                             target_directory=lambda _: '/unused-fixture',
                             os=type('OS', (), {'listdir': staticmethod(lambda _: ['fixture', 'fixture.pub']), 'path': type('Paths', (), {'lexists': staticmethod(lambda _: True), 'join': staticmethod(lambda *x: '/'.join(x))})}),
                             owned=lambda *args: None, checked_bytes=lambda path, mode: b'saved-public' if path.endswith('.pub') else b'saved-private',
                             validate_pair=lambda *args, **kwargs: ('ssh-ed25519', 'unused', b'changed-private' if changed else b'saved-private', b'saved-public'),
                             Conflict=Conflict, Invalid=Invalid)
            exec(compile(ast.Module(body=[function], type_ignores=[]), '<production-target-plan>', 'exec'), namespace)
            if changed:
                with self.assertRaises(Conflict):
                    namespace['target_plan'](records)
            else:
                self.assertEqual(namespace['target_plan'](records), ['identical'])
            # Preview never reaches a cryptographic validator.
            namespace['validate_pair'] = lambda *args, **kwargs: self.fail('Preview attempted crypto unlock')
            self.assertEqual(namespace['target_plan'](records, cryptographic=False), ['identical'])


class ChallengeContextTests(unittest.TestCase):
    def challenge(self):
        return dict(type='challenge', protocol_version=2, operation_id='context-test',
                    challenge_id='a' * 32, kind='ssh_key_unlock', attempt=1,
                    identity=dict(name='fixture_identity', key_type='ssh-ed25519',
                                  fingerprint='SHA256:' + 'A' * 43, position=1, total=2))

    def valid(self, value, kinds={'ssh_key_unlock'}):
        return valid_challenge(value, 'context-test', kinds)

    def test_exact_context_and_compatibility(self):
        self.assertTrue(self.valid(self.challenge()))
        value = self.challenge()
        del value['identity']['position'], value['identity']['total']
        self.assertTrue(self.valid(value))
        for kind in ('bundle_unlock', 'bundle_encrypt', 'import_confirmation'):
            value = self.challenge()
            value.update(kind=kind, protocol_version=1)
            self.assertFalse(self.valid(value, {kind}))
            del value['identity']
            self.assertTrue(self.valid(value, {kind}))
        self.assertFalse(self.valid(self.challenge(), {'bundle_unlock'}))

    def test_invalid_identity_fails_closed(self):
        invalid = {'name': ['', '../key', 'key.pub', 'key\n', 'key\x1b', 'a' * 81, True, [], None],
                   'key_type': ['unknown', [], {}, None],
                   'fingerprint': ['SHA256:' + 'A' * 42, 'SHA256:' + 'A' * 42 + 'B', [], None],
                   'position': [0, 3, True, 1.0, '1', None],
                   'total': [0, 33, True, 2.0, '2', None]}
        for field, values in invalid.items():
            for item in values:
                with self.subTest(field=field, type=type(item).__name__):
                    value = self.challenge(); value['identity'][field] = item
                    self.assertFalse(self.valid(value))
        for field in self.challenge()['identity']:
            value = self.challenge(); del value['identity'][field]
            self.assertFalse(self.valid(value))
        value = self.challenge(); value['identity']['path'] = 'forbidden'
        self.assertFalse(self.valid(value))

    def test_identity_is_bound_to_strict_challenge(self):
        for field, item in [('operation_id', 'another-operation'), ('challenge_id', 'a' * 31),
                            ('challenge_id', 'a' * 32 + '\n'), ('kind', []), ('kind', 'unknown'),
                            ('protocol_version', 1), ('protocol_version', True), ('protocol_version', 2.0),
                            ('attempt', True), ('attempt', 0), ('attempt', 4), ('attempt', 1.0)]:
            value = self.challenge(); value[field] = item
            self.assertFalse(self.valid(value))
        value = self.challenge(); del value['identity']
        self.assertFalse(self.valid(value))
        value = self.challenge(); value['extra'] = 1
        self.assertFalse(self.valid(value))

    def test_duplicate_fields_rejected_before_forwarding(self):
        for value in ('{"kind":"ssh_key_unlock","kind":"bundle_unlock"}',
                      '{"identity":{"name":"first","name":"second"}}'):
            with self.assertRaises(ValueError):
                json.loads(value, object_pairs_hook=unique_fields)


class ChannelTests(unittest.TestCase):
    def test_stdin_descriptor_rejected(self):
        with self.assertRaises(ValueError):
            inherited_socket(0)

    def test_regular_file_rejected(self):
        fd = os.open(os.devnull, os.O_RDONLY)
        try:
            with self.assertRaises((OSError, ValueError)):
                inherited_socket(fd)
        finally:
            try:
                os.close(fd)
            except OSError:
                pass

    def test_wrong_nonce(self):
        with self.assertRaises(SecureError):
            response(b'x' * 16 + b'Spass', {'challenge_id': '0' * 32, 'kind': 'bundle_unlock'})

    def test_control_bytes_rejected(self):
        with self.assertRaises(SecureError):
            response(bytes(16) + b'Shello\n', {'challenge_id': '0' * 32, 'kind': 'bundle_unlock'})

    def test_secret_in_ordinary_json_rejected(self):
        request = dict(protocol_version=1, operation_id='invalid-secret-input', operation='restore_execute',
                       parameters=dict(path='/unused.mbt', disabled_groups=[], include_secure=True,
                                       expected_prepared_plan_id='0' * 64, passphrase=BUNDLE_SECRET))
        result = subprocess.run(['bash', str(ROOT / 'modules/core/application-interface/core.sh')],
                                input=json.dumps(request).encode(), stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE, cwd=ROOT)
        self.assertEqual(json.loads(result.stdout)['data']['code'], 'invalid_request')
        self.assertNotIn(BUNDLE_SECRET.encode(), result.stdout + result.stderr)

    def test_connected_socket_is_noninheritable(self):
        peer, endpoint = socket.socketpair()
        channel = inherited_socket(endpoint.detach())
        try:
            self.assertFalse(os.get_inheritable(channel.fileno()))
        finally:
            peer.close()
            channel.close()

    def test_zero_length_frame(self):
        peer, endpoint = socket.socketpair()
        try:
            peer.sendall(bytes(4))
            with self.assertRaises(SecureError):
                receive(endpoint, time.monotonic() + 1)
        finally:
            peer.close()
            endpoint.close()

    def test_partial_frame_deadline(self):
        peer, endpoint = socket.socketpair()
        try:
            peer.sendall(b'\x00')
            with self.assertRaises(SecureError) as caught:
                receive(endpoint, time.monotonic() + .02)
            self.assertEqual(caught.exception.code, 'secure_channel_timeout')
        finally:
            peer.close()
            endpoint.close()

    def test_confirmation_secret_rejected(self):
        with self.assertRaises(SecureError):
            response(bytes(16) + b'Ysecret', {'challenge_id': '0' * 32, 'kind': 'import_confirmation'})

    def test_secret_limit(self):
        with self.assertRaises(SecureError):
            response(bytes(16) + b'S' + b'x' * 129, {'challenge_id': '0' * 32, 'kind': 'bundle_unlock'})

    def test_empty_secret_rejected(self):
        with self.assertRaises(SecureError):
            response(bytes(16) + b'S', {'challenge_id': '0' * 32, 'kind': 'bundle_unlock'})

    def test_invalid_utf8_rejected(self):
        with self.assertRaises(SecureError):
            response(bytes(16) + b'S\xff', {'challenge_id': '0' * 32, 'kind': 'bundle_unlock'})

    def test_tool_echo_and_controlling_tty(self):
        # Probe checks PTY isolation and echo before it requests/reads the secret.
        code = "import os,sys,termios; assert os.isatty(0); assert not termios.tcgetattr(0)[3]&termios.ECHO;\ntry: os.open('/dev/tty',os.O_RDONLY); sys.exit(5)\nexcept OSError: pass\nsys.stderr.write('Passphrase: ');sys.stderr.flush();assert sys.stdin.readline().strip()=='disposable-probe';print('safe')"
        # Run adapter in a new session, as the production owned importer is run.
        adapter = "import sys;sys.path.insert(0,sys.argv[1]);from secret_input import tool;s,o,d=tool([sys.executable,'-c',sys.argv[2]],b'disposable-probe');assert s==0 and o==b'safe\\n' and b'disposable-probe' not in d"
        result = subprocess.run([sys.executable, '-c', adapter, str(ROOT / 'modules/migration'), code],
                                start_new_session=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == '__main__':
    unittest.main()
