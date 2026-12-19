#!/usr/bin/env python3
"""R5 boundaries: disposable HOME, real process ownership and production consumers."""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shlex
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from contextlib import ExitStack
from unittest.mock import Mock, patch

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'modules/bootstrap/workspace'))
sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
import clone_execution as clone
import observation
import item_execution
import external_state
import reporting
spec = importlib.util.spec_from_file_location('restore_fixture', ROOT / 'scripts/test-restore-prepare.py')
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)


class ReliabilityTests(unittest.TestCase):
    maxDiff = None
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='macseed-r5-')
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.home = self.root / 'home'
        self.home.mkdir(mode=0o700)
        self.items = self.root / 'items'
        self.items.mkdir(mode=0o700)
        self.destination = self.home / 'target'
        environment = dict(os.environ, HOME=str(self.home), MACSEED_ITEM_STATE_DIR=str(self.items),
                           MACSEED_APPLICATION_EXECUTION='true', BUNDLE_RESTORE_ACTIVE='true',
                           MACSEED_GIT_CLONE_RESTORE='true', GIT_CONFIG_NOSYSTEM='1',
                           GIT_CONFIG_GLOBAL='/dev/null')
        environment.pop('PYTHONDONTWRITEBYTECODE', None)
        for key in ('BUNDLE_RESTORE_PREVIEW', 'MACSEED_APPLICATION_SECURE_VERIFY_ONLY',
                    'GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_CONFIG_COUNT', 'GIT_CONFIG_PARAMETERS'):
            environment.pop(key, None)
        self.environment = patch.dict(os.environ, environment, clear=True)
        self.environment.start()
        self.addCleanup(self.environment.stop)

    def snapshot(self):
        return {str(p.relative_to(self.home)): (p.lstat().st_mode, hashlib.sha256(p.read_bytes()).hexdigest()
                if p.is_file() else None) for p in self.home.rglob('*')}

    def script(self, body):
        return [sys.executable, '-B', '-c', body, str(self.destination)]

    def run_clone(self, body, **budgets):
        # Replace only the native tool, preserving admission, journal and ownership.
        with patch.object(clone, 'command', return_value=(self.script(body), dict(os.environ))):
            return clone.CloneExecutor(**budgets).run('https://example.invalid/repo', str(self.destination), 'main')

    def test_real_clone_success_selected_branch_and_no_clobber(self):
        source = self.home / 'source'
        subprocess.run(['git', 'init', '-q', '-b', 'main', str(source)], check=True)
        (source / 'data').write_text('portable\n')
        (source / '.gitattributes').write_text('data filter=lfs\n')
        subprocess.run(['git', '-C', str(source), 'add', 'data', '.gitattributes'], check=True)
        subprocess.run(['git', '-C', str(source), '-c', 'user.name=Fixture', '-c',
                        'user.email=fixture@example.invalid', 'commit', '-qm', 'fixture'], check=True)
        config = self.home / 'custom-git-config'
        config.write_text('[filter "lfs"]\nclean = git-lfs clean -- %f\nsmudge = git-lfs smudge -- %f\n'
                          'process = git-lfs filter-process\nrequired = true\n')
        sentinel = self.root / 'git-lfs'
        sentinel.write_text('#!/bin/sh\ntouch "$HOME/filter-ran"\nexit 1\n')
        sentinel.chmod(0o700)
        with patch.dict(os.environ, GIT_CONFIG_GLOBAL=str(config), PATH=str(self.root) + ':' + os.environ['PATH']):
            self.assertEqual(clone.CloneExecutor().run(str(source), str(self.destination), 'main'), (0, 'none', True))
        self.assertFalse((self.home / 'filter-ran').exists())
        self.assertEqual((self.destination / 'data').read_text(), 'portable\n')
        before = self.snapshot()
        self.assertEqual(clone.CloneExecutor().run(str(source), str(self.destination), 'main')[0], 2)
        self.assertEqual(before, self.snapshot())
        self.assertFalse(clone.pending())
        config.write_text('[filter "lfs"]\nprocess = should-never-launch\n')
        with patch.dict(os.environ, GIT_CONFIG_GLOBAL=str(config)):
            before = self.snapshot()
            self.assertEqual(clone.CloneExecutor().run(str(source), str(self.home / 'declined'), 'main')[0], 2)
            self.assertEqual(before, self.snapshot())

    def test_progress_counts_and_long_work_within_budget(self):
        timer = clone.Progress(interval=1)
        timer.feed(b'remote: Receiving objects: 1% (1/100)\r', 0)
        self.assertFalse(timer.stalled(10))
        timer.feed(b'Receiving objects: 1% (1/100)\r', 10)
        timer.feed(b'Receiving objects: 1% (1/100)\r', 10.9)
        self.assertTrue(timer.stalled(11))
        timer.feed(b'Receiving objects: 100% (100/100)\r', 12)
        self.assertFalse(timer.stalled(100))
        transfer = clone.Progress(interval=1)
        transfer.feed(b'Receiving objects: 1% (1/100), 2.00 MiB | 1.00 MiB/s\r', 0)
        transfer.feed(b'Receiving objects: 1% (1/100), 3.00 MiB | 1.00 MiB/s\r', .9)
        self.assertFalse(transfer.stalled(1.2))
        started = time.monotonic()
        self.assertEqual(self.run_clone('import time; time.sleep(.5)', deadline=3)[0], 0)
        self.assertGreater(time.monotonic() - started, .4)

    def test_clone_ssh_identity_admission_and_typed_native_failure(self):
        ssh = self.home / '.ssh'
        ssh.mkdir(mode=0o700)
        config = ssh / 'config'
        data = 'Host example.test\n IdentityFile ~/.ssh/custom_identity\n IdentitiesOnly yes\n AddKeysToAgent yes\n'
        config.write_text(data)
        with ExitStack() as stack:
            snapshot = clone.ssh_configuration(stack)
            self.assertEqual(Path(snapshot).read_text(), data)
            self.assertEqual(Path(snapshot).stat().st_mode & 0o777, 0o600)
            _, environment = clone.command('git@example.test:repo.git', str(self.destination), 'feature/test', snapshot)
            for flag in ('BatchMode=yes', 'AddKeysToAgent=no', 'StrictHostKeyChecking=yes', 'UpdateHostKeys=no',
                         'ProxyCommand=none', 'PermitLocalCommand=no', 'ForwardAgent=no'):
                self.assertIn(flag, environment['GIT_SSH_COMMAND'])
            command = shlex.split(environment['GIT_SSH_COMMAND'])
            self.assertEqual(command[0], '/usr/bin/ssh')
            effective = subprocess.check_output(['/usr/bin/ssh', '-G', *command[1:], 'example.test'],
                                                env=environment, stderr=subprocess.DEVNULL).splitlines()
            for setting in (b'identityfile ~/.ssh/custom_identity', b'batchmode yes', b'clearallforwardings yes',
                            b'sessiontype default', b'forwardagent no', b'controlpersist no'):
                self.assertIn(setting, effective)
            self.assertTrue({b'stricthostkeychecking true', b'stricthostkeychecking yes'}.intersection(effective))
            self.assertFalse(any(line.split()[0] in (b'proxyjump', b'proxycommand', b'controlpath', b'localforward',
                                                      b'remoteforward', b'dynamicforward') for line in effective))
        self.assertFalse(Path(snapshot).exists())
        self.assertEqual(config.read_text(), data)
        for directive in ('Include other', 'Match exec command', 'ProxyCommand command', 'IdentityAgent socket',
                          'LocalCommand command', 'ProxyJump none', 'LocalForward localhost:8081 localhost:22',
                          'RemoteForward localhost:8082 localhost:22', 'DynamicForward localhost:8083',
                          'ControlMaster no', 'ControlPath ~/.ssh/cm-%C', 'ControlPersist no',
                          'SessionType none', 'RequestTTY no'):
            config.write_text(data + directive + '\n')
            with ExitStack() as stack, self.assertRaises(clone.CloneAdmissionError):
                clone.ssh_configuration(stack)
        config.write_text(data)
        for message, reason in (
                ('Permission denied (publickey).', 'git_clone_authentication_failed'),
                ('Host key verification failed.', 'git_clone_host_key_failed'),
                ('Remote branch feature/test not found', 'git_clone_branch_unavailable'),
                ('Repository not found.', 'git_clone_remote_unavailable')):
            executor = clone.CloneExecutor()
            body = f'import sys; sys.stderr.write({message!r}); sys.exit(128)'
            with patch.object(clone, 'command', return_value=(self.script(body), dict(os.environ))):
                self.assertEqual(executor.run('https://example.invalid/repo', str(self.destination), 'main'), (128, reason, True))
            self.assertEqual(executor.native_exit, 128)
            record = reporting.project(['operation', 'record-1', 'git-repositories', 'fixture', 'clone', 'failure', reason, '128'])
            self.assertEqual(record['native_exit_code'], 128)
            self.assertEqual(record['reason'], reason)

    def test_cli_ssh_clone_uses_qualified_snapshot(self):
        ssh = self.home / '.ssh'
        ssh.mkdir(mode=0o700)
        config = ssh / 'config'
        config.write_text('Host fixture\n ConnectionAttempts 2\n')
        marker = self.root / 'transport'
        wrapper = self.root / 'git'
        wrapper.write_text('#!/bin/sh\ncase " $* " in *" clone "*) '
                           'printf "%s" "$GIT_SSH_COMMAND" > "$CLONE_MARKER"; exit 0;; esac\nexec /usr/bin/git "$@"\n')
        wrapper.chmod(0o700)
        env = dict(os.environ, PATH=str(self.root) + ':' + os.environ['PATH'],
                   CLONE_MARKER=str(marker), MACSEED_APPLICATION_EXECUTION='false')
        def invoke(remote):
            return subprocess.run(['bash', '-c', 'source modules/bootstrap/workspace/repositories-helpers.sh && '
                                   'repository_clone "$1" "$2" main', 'test', remote, str(self.destination)],
                                  cwd=ROOT, env=env, capture_output=True).returncode
        self.assertEqual(invoke('git@fixture:repo'), 0)
        args = shlex.split(marker.read_text())
        self.assertIn('StrictHostKeyChecking=yes', args)
        self.assertFalse(Path(args[args.index('-F') + 1]).exists())
        marker.unlink()
        config.write_text('Host fixture\n SessionType none\n')
        preview = subprocess.run([sys.executable, '-B', clone.__file__, '--transport-preview',
                                  'ssh://git@fixture/repo', str(self.destination)], env=env)
        self.assertNotEqual(preview.returncode, 0)
        self.assertFalse(marker.exists())
        self.assertNotEqual(invoke('ssh://git@fixture/repo'), 0)
        self.assertFalse(marker.exists())
        self.assertEqual(invoke('https://fixture.invalid/repo'), 0)
        self.assertEqual(marker.read_text(), '/usr/bin/false')
        marker.unlink()
        (self.home / '.gitconfig').write_text('[filter "sample"]\n required = false\n')
        env['GIT_CONFIG_GLOBAL'] = str(self.home / '.gitconfig')
        self.assertNotEqual(invoke('https://fixture.invalid/repo'), 0)
        (self.home / '.gitconfig').write_text('[http]\n sslCAInfo = /fixture/site-ca\n')
        self.assertNotEqual(invoke('https://fixture.invalid/repo'), 0)
        self.assertFalse(marker.exists(), 'A blocked CLI configuration must not start clone')


    def test_macos_read_batch_matches_scalar_and_refreshes_before_apply(self):
        mock_bin = self.root / 'bin'
        mock_bin.mkdir()
        config = self.root / 'finder.conf'
        config.write_text('NSGlobalDomain|AppleShowAllExtensions|bool|true\n')
        state = self.root / 'preference'
        tool = mock_bin / 'defaults'
        tool.write_text('''#!/bin/bash
value="$(cat "$TEST_PREFERENCE")"
case "$value:$1" in
 absent:*) echo "The domain/default pair of ($2, $3) does not exist" >&2; exit 1 ;;
 error:*) exit 2 ;;
 wrong:read-type) echo 'Type is string'; exit 0 ;;
 *:read-type) echo 'Type is boolean'; exit 0 ;;
 *:read) printf '%s\\n' "$value"; exit 0 ;;
 *:write) printf '%s\\n' "$5" > "$TEST_PREFERENCE"; exit 0 ;;
esac
exit 99
''')
        tool.chmod(0o700)
        environment = dict(os.environ, PATH=str(mock_bin) + os.pathsep + os.environ['PATH'],
                           TEST_PREFERENCE=str(state), TEST_CONFIG=str(config))
        script = '''source modules/core/common/common.sh
source modules/core/logger/logger.sh
source modules/settings/macos/defaults.sh
check_defaults_config "$TEST_CONFIG" finder >/dev/null
printf 'result:%s\\n' "$?"
[[ -z "$MACOS_OBSERVED_RECORDS" ]] || exit 91
'''
        for value, expected in (('true', 0), ('false', 1), ('absent', 1), ('wrong', 2), ('error', 2), ('invalid', 2)):
            state.write_text(value + '\n')
            results = []
            for application in ('false', 'true'):
                result = subprocess.run(['bash', '-c', script], cwd=ROOT,
                    env=dict(environment, MACSEED_APPLICATION_EXECUTION=application), capture_output=True, timeout=15)
                self.assertEqual(result.returncode, 0, result.stderr)
                results.append(result.stdout)
            self.assertEqual(results, [f'result:{expected}\n'.encode()] * 2)
        state.write_text('true\n')
        result = subprocess.run(['bash', '-c', script + '''printf 'false\\n' > "$TEST_PREFERENCE"
apply_defaults_record NSGlobalDomain AppleShowAllExtensions bool true >/dev/null || exit 92
[[ "$DEFAULTS_RECORD_CHANGED" == true ]] || exit 93
[[ "$(cat "$TEST_PREFERENCE")" == true ]] || exit 94
check_defaults_config "$TEST_CONFIG" finder >/dev/null || exit 95
'''], cwd=ROOT, env=environment, capture_output=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_deadline_partial_clone_and_no_progress_are_distinct(self):
        body = 'import pathlib,sys,time; pathlib.Path(sys.argv[1]).mkdir(); time.sleep(10)'
        status, reason, safe = self.run_clone(body, deadline=.3)
        self.assertEqual((status, reason, safe), (124, 'git_clone_deadline', True))
        self.assertTrue(clone.pending(self.destination))
        self.assertFalse(clone.pending())
        self.assertTrue(self.destination.is_dir())
        self.destination = self.home / 'second'
        body = 'import sys,time; sys.stderr.write("Receiving objects: 1% (1/100)\\r"); sys.stderr.flush(); time.sleep(10)'
        self.assertEqual(self.run_clone(body, deadline=3, no_progress=.2), (124, 'git_clone_no_progress', True))

    def test_cancel_and_root_exit_worker_have_owned_bounded_cleanup(self):
        pidfile = self.root / 'worker'
        body = ('import subprocess,sys,time,pathlib; '
                'p=subprocess.Popen([sys.executable,"-B","-c","import time; time.sleep(20)"]); '
                f'pathlib.Path({str(pidfile)!r}).write_text(str(p.pid))')
        result = self.run_clone(body, deadline=2)
        self.assertEqual(result, (2, 'git_clone_worker_interrupted', True))
        self.assertNotIn(int(pidfile.read_text()), item_execution.process_table())
        executor = clone.CloneExecutor(deadline=3)
        original = clone.ProcessTree.scan
        def cancel_on_scan(tree):
            executor.cancel()
            return original(tree)
        with patch.object(clone, 'command', return_value=(self.script('import time; time.sleep(20)'), dict(os.environ))), \
             patch.object(clone.ProcessTree, 'scan', cancel_on_scan):
            self.assertEqual(executor.run('remote', str(self.destination), 'main'), (130, 'cancelled', True))

    def test_unconfirmed_quiescence_and_state_failure_deny_reentry(self):
        original = clone.ProcessTree.stop
        def unconfirmed(tree):
            original(tree)
            return False
        with patch.object(clone.ProcessTree, 'stop', unconfirmed):
            self.assertEqual(self.run_clone('pass')[2], False)
        self.assertTrue(clone.pending())
        with patch.object(clone.subprocess, 'Popen') as launch:
            self.assertEqual(clone.CloneExecutor().run('remote', str(self.destination), 'main')[0], 2)
            launch.assert_not_called()
        self.assertTrue((self.items / 'external-tool-active.json').exists())

    def test_confirmed_clone_cleanup_runs_once_before_verification(self):
        original = clone.ProcessTree.stop
        stops = []
        def stop(tree):
            result = original(tree)
            stops.append(result)
            return result
        def verify():
            self.assertEqual(stops, [True])
            self.assertTrue((self.items / 'external-tool-active.json').is_file())
            return True
        with patch.object(clone.ProcessTree, 'stop', stop), \
             patch.object(clone, 'command', return_value=(self.script('pass'), dict(os.environ))):
            self.assertEqual(clone.CloneExecutor().run('remote', str(self.destination), 'main', verify=verify),
                             (0, 'none', True))
        self.assertEqual(stops, [True])
        self.assertFalse(clone.pending())

    def test_failed_clone_cleanup_stays_unknown_after_successful_retry(self):
        original = clone.ProcessTree.stop
        stops = []
        def stop(tree):
            self.assertTrue(original(tree))
            stops.append(True)
            return len(stops) > 1
        with patch.object(clone.ProcessTree, 'stop', stop):
            self.assertEqual(self.run_clone('pass'), (129, 'git_clone_quiescence_unconfirmed', False))
        self.assertEqual(len(stops), 2)
        self.assertTrue(clone.pending())
        self.assertTrue((self.items / 'external-tool-active.json').exists())

    def test_confirmed_clone_tree_still_requires_pipe_eof(self):
        with patch.object(clone, 'pipe_eof', return_value=False):
            self.assertEqual(self.run_clone('pass'), (129, 'git_clone_quiescence_unconfirmed', False))
        self.assertTrue(clone.pending())
        self.assertTrue((self.items / 'external-tool-active.json').exists())

    def test_sigterm_cancellation_kills_term_ignoring_descendant(self):
        pidfile = self.root / 'worker'
        child = ('import os,pathlib,signal,time; signal.signal(signal.SIGTERM, signal.SIG_IGN); '
                 f'pathlib.Path({str(pidfile)!r}).write_text(str(os.getpid())); time.sleep(20)')
        body = ('import pathlib,subprocess,sys,time; pathlib.Path(sys.argv[1]).mkdir(); '
                f'subprocess.Popen([sys.executable,"-B","-c",{child!r}]); time.sleep(20)')
        executor = clone.CloneExecutor(deadline=5)
        original = clone.ProcessTree.scan
        sent = False
        def scan(tree):
            nonlocal sent
            rows = original(tree)
            if not sent and pidfile.exists():
                sent = True
                os.kill(os.getpid(), signal.SIGTERM)
            return rows
        handler = signal.signal(signal.SIGTERM, executor.cancel)
        try:
            with patch.object(clone, 'command', return_value=(self.script(body), dict(os.environ))), \
                 patch.object(clone.ProcessTree, 'scan', scan):
                self.assertEqual(executor.run('remote', str(self.destination), 'main'), (130, 'cancelled', True))
        finally:
            signal.signal(signal.SIGTERM, handler)
        self.assertTrue(sent)
        self.assertNotIn(int(pidfile.read_text()), item_execution.process_table())
        self.assertFalse(clone.pending())
        self.assertTrue(clone.pending(self.destination))
        self.assertTrue(self.destination.is_dir())

    def test_write_ahead_failure_and_crash_keep_launch_or_reentry_blocked(self):
        with patch.object(clone, 'journal', side_effect=OSError('fsync denied')), \
             patch.object(clone, 'command', return_value=(self.script('pass'), dict(os.environ))):
            # process_table uses Popen too; inspect native command specifically.
            native = clone.subprocess.Popen
            launched = []
            def launch(args, **kwargs):
                launched.append(args)
                return native(args, **kwargs)
            with patch.object(clone.subprocess, 'Popen', side_effect=launch):
                self.assertNotEqual(clone.CloneExecutor().run('remote', str(self.destination), 'main')[0], 0)
            self.assertNotIn(self.script('pass'), launched)
        # Write-ahead state survives an abrupt supervisor exit before completion.
        code = ('import sys,os; sys.path.insert(0,sys.argv[1]); import clone_execution as c; '
                'c.Lifecycle(sys.argv[2]).__enter__(); os._exit(17)')
        child = subprocess.run([sys.executable, '-B', '-c', code,
                                str(ROOT / 'modules/bootstrap/workspace'), str(self.destination)], timeout=5)
        self.assertEqual(child.returncode, 17)
        self.assertTrue(clone.pending())

    def test_observation_exit_read_preserves_bytes_limits_and_fresh_scans(self):
        cases = [
            ('short', [b'value\n', b'', b''], b'value\n', 0, 3, 100, None),
            ('empty', [b'', b''], b'', 0, 3, 100, None),
            ('warning', [b'value\n', b'', b''], b'value\n', 1, 3, 100, None),
            ('more', [b'first', b'second', b'', b''], b'firstsecond', 0, 4, 100, None),
            ('delayed', [b'first', BlockingIOError(), b'second', b'', b''],
             b'firstsecond', 0, 4, 100, None),
            ('exact_limit', [b'ab', b'c', b'', b''], b'abc', 0, 4, 3, None),
            ('extra_limit', [b'ab', b'cd', b''], None, 0, 3, 3, 'external_observation_limit'),
            ('first_limit', [b'abcd', b''], None, 0, 3, 3, 'external_observation_limit'),
        ]
        for name, chunks, expected, code, scans, limit, reason in cases:
            with self.subTest(name=name), tempfile.TemporaryFile() as stream, ExitStack() as stack:
                # Model kernel readiness deterministically; the real-process
                # cases below independently exercise owned pipes and cleanup.
                values = iter(chunks)
                descriptor = stream.fileno()
                native_read = os.read
                def read(fd, size):
                    if fd != descriptor:
                        return native_read(fd, size)
                    self.assertFalse(os.get_blocking(fd))
                    self.assertEqual(size, 65536)
                    value = next(values)
                    if isinstance(value, BaseException):
                        raise value
                    return value
                process = Mock(pid=2**30, stdout=stream)
                process.poll.return_value = process.wait.return_value = process.returncode = code
                table = Mock(return_value={})
                stack.enter_context(patch.object(observation, 'process_table', table))
                stack.enter_context(patch.object(item_execution, 'process_table', table))
                launch = stack.enter_context(patch.object(observation.subprocess, 'Popen', return_value=process))
                stack.enter_context(patch.object(observation.os, 'read', read))
                stack.enter_context(patch.object(observation.select, 'select', return_value=([stream], [], [])))
                stack.enter_context(patch.object(observation, 'MAX_OUTPUT', limit))
                if reason:
                    with self.assertRaises(observation.ObservationError) as caught:
                        observation.read(['fixture'])
                    self.assertEqual(caught.exception.reason, reason)
                    self.assertTrue(caught.exception.quiescent)
                else:
                    result = observation.read(['fixture'])
                    self.assertEqual((result.stdout, result.returncode), (expected, code))
                self.assertEqual(table.call_count, scans)  # admission, initial, fresh completion(s)
                launch.assert_called_once()
                self.assertEqual(list(values), [])
                self.assertFalse((self.items / 'external-tool-active.json').exists())

    def test_observation_completion_failure_retains_unknown_and_final_eof(self):
        for failure in ('admission', 'initial', 'completion', 'eof'):
            with self.subTest(failure=failure), ExitStack() as stack:
                marker = self.items / 'external-tool-active.json'
                if marker.exists():
                    marker.unlink()  # Reset only this fixture's previous failure.
                if failure == 'admission':
                    stack.enter_context(patch.object(observation, 'process_table', side_effect=OSError('unavailable')))
                    launch = stack.enter_context(patch.object(observation.subprocess, 'Popen'))
                elif failure in ('initial', 'completion'):
                    original = item_execution.process_table
                    calls = 0
                    def table():
                        nonlocal calls
                        calls += 1
                        if failure == 'initial' or calls >= 2:
                            raise OSError('unavailable')
                        return original()
                    stack.enter_context(patch.object(item_execution, 'process_table', table))
                else:
                    stack.enter_context(patch.object(observation, 'pipe_eof', return_value=False))
                with self.assertRaises(observation.ObservationError) as caught:
                    observation.read(self.script('print("complete")'), timeout=2)
                if failure == 'admission':
                    launch.assert_not_called()
                    self.assertEqual(caught.exception.reason, 'external_observation_process')
                    self.assertTrue(caught.exception.quiescent)
                    self.assertFalse(marker.exists())
                else:
                    self.assertEqual(caught.exception.reason, 'external_observation_unquiescent')
                    self.assertFalse(caught.exception.quiescent)
                    self.assertEqual(json.loads(marker.read_text())['state'], 'unknown_consequences')

    def test_observation_root_exit_and_sigterm_clean_term_ignoring_pipe_worker(self):
        before = self.snapshot()
        for cancel in (False, True):
            with self.subTest(cancel=cancel):
                pidfile = self.root / ('observer-worker-' + str(cancel))
                child = ('import os,pathlib,signal,time; signal.signal(signal.SIGTERM, signal.SIG_IGN); '
                         f'pathlib.Path({str(pidfile)!r}).write_text(str(os.getpid())); time.sleep(20)')
                body = ('import subprocess,sys,time; '
                        f'subprocess.Popen([sys.executable,"-B","-c",{child!r}]); '
                        f'print("partial",flush=True); time.sleep({20 if cancel else .3})')
                original = observation.ProcessTree.scan
                roots, sent = set(), False
                def scan(tree):
                    nonlocal sent
                    initial = not tree.initialized
                    roots.add(tree.root)
                    rows = original(tree)
                    if cancel and not initial and not sent and pidfile.exists():
                        self.assertIn(int(pidfile.read_text()), tree.known)
                        sent = True
                        os.kill(os.getpid(), signal.SIGTERM)
                    return rows
                handler = signal.signal(signal.SIGTERM, lambda *_: sys.exit(130))
                try:
                    with patch.object(observation.ProcessTree, 'scan', scan):
                        if cancel:
                            with self.assertRaises(SystemExit) as caught:
                                observation.read(self.script(body), timeout=3)
                            self.assertEqual(caught.exception.code, 130)
                        else:
                            with self.assertRaises(observation.ObservationError) as caught:
                                observation.read(self.script(body), timeout=3)
                            self.assertEqual(caught.exception.reason, 'external_observation_worker')
                            self.assertTrue(caught.exception.quiescent)
                finally:
                    signal.signal(signal.SIGTERM, handler)
                self.assertEqual(sent, cancel)
                table = item_execution.process_table()
                self.assertTrue(roots.isdisjoint(table))
                self.assertNotIn(int(pidfile.read_text()), table)
                self.assertFalse((self.items / 'external-tool-active.json').exists())
                self.assertEqual(before, self.snapshot())

    def test_observation_deadline_pipe_worker_and_no_home_writes(self):
        before = self.snapshot()
        final = self.root / 'terminal-inventory'
        samples = []
        observation.read(self.script(f'import pathlib; pathlib.Path({str(final)!r}).touch()'),
                         timeout=2, progress=lambda: samples.append(final.exists()))
        self.assertTrue(samples[-1])
        for body in ('import time; time.sleep(10)',
                     'import subprocess,sys; subprocess.Popen([sys.executable,"-B","-c","import time; time.sleep(10)"])'):
            with self.assertRaises(observation.ObservationError) as raised:
                observation.read(self.script(body), timeout=.3)
            self.assertIn(raised.exception.reason, ('external_observation_deadline', 'external_observation_worker'))
            self.assertTrue(raised.exception.quiescent)
        self.assertEqual(before, self.snapshot())
        self.assertFalse((self.items / 'external-tool-active.json').exists())

        # Capture batches existing macOS serializers inside the same observer.
        # A hung native read must stop with its owned child, not publish Missing.
        native = self.root / 'defaults'
        pidfile = self.root / 'defaults-pid'
        native.write_text('#!/bin/bash\necho $$ > "$TEST_DEFAULTS_PID"\nexec sleep 10\n')
        native.chmod(0o700)
        candidate = self.root / 'candidate.conf'
        candidate.touch()
        environment = dict(os.environ, PATH=str(self.root) + ':' + os.environ['PATH'],
                           MACSEED_APPLICATION_CAPTURE='true', BLUEPRINT_GENERATED_DIR=str(self.root / 'generated'),
                           TEST_DEFAULTS_PID=str(pidfile))
        with self.assertRaises(observation.ObservationError) as raised:
            observation.read(['bash', str(ROOT / 'modules/discovery/macos/macos.sh'),
                              '--capture-serialize', 'finder', str(candidate)],
                             timeout=2, cwd=ROOT, env=environment)
        self.assertEqual(raised.exception.reason, 'external_observation_deadline')
        self.assertTrue(raised.exception.quiescent)
        self.assertNotIn(int(pidfile.read_text()), item_execution.process_table())
        self.assertEqual(before, self.snapshot())
        self.assertFalse((self.items / 'external-tool-active.json').exists())

    def test_homebrew_observation_disables_detached_analytics_per_read(self):
        brew = self.root / 'brew'
        brew.write_text('#!' + sys.executable + ' -B\n'
            'import os,subprocess,sys\n'
            'if os.environ.get("HOMEBREW_NO_ANALYTICS") != "1":\n'
            ' subprocess.Popen([sys.executable,"-B","-c","import time;time.sleep(10)"])\n'
            'assert os.environ.get("HOMEBREW_NO_AUTO_UPDATE") == "1"\n'
            'print("fixture-formula")\n')
        brew.chmod(0o700)
        env = dict(os.environ, HOMEBREW_NO_ANALYTICS='0', HOMEBREW_NO_AUTO_UPDATE='0')
        before = self.snapshot()
        with reporting.observation_reporting():
            value = observation.read([str(brew), 'list', '--formula'], env=env)
            self.assertEqual((value.returncode, value.stdout), (0, b'fixture-formula\n'))
            self.assertEqual(reporting.observation_failures(), [])
        self.assertEqual(env['HOMEBREW_NO_ANALYTICS'], '0')
        self.assertEqual(env['HOMEBREW_NO_AUTO_UPDATE'], '0')
        self.assertEqual(before, self.snapshot())

    def test_observation_failure_projection_preserves_layer_not_private_output(self):
        brew = self.root / 'brew'
        brew.write_text('#!' + sys.executable + ' -B\nimport sys; print("PRIVATE_OUTPUT"); sys.exit(17)\n')
        brew.chmod(0o700)
        with reporting.observation_reporting():
            # A wrapper warning is not an external observation failure.
            observation.read(self.script('import sys; sys.exit(1)'))
            self.assertEqual(reporting.observation_failures(), [])
            value = observation.read([str(brew), 'info', 'PRIVATE_ITEM'])
            self.assertEqual(value.returncode, 17)
            with self.assertRaises(observation.ObservationError) as raised:
                observation.read([str(self.root / 'PRIVATE_EXECUTABLE')])
            self.assertEqual(raised.exception.reason, 'external_observation_launch')
            with patch.object(observation, 'process_table', side_effect=OSError('PRIVATE_ERROR')):
                with self.assertRaises(observation.ObservationError) as raised:
                    observation.read(self.script('pass'))
            self.assertEqual(raised.exception.reason, 'external_observation_process')
            rows = reporting.observation_failures()
            self.assertEqual([r['reason'] for r in rows], ['external_observation_native',
                'external_observation_launch', 'external_observation_process'])
            self.assertEqual(rows[0]['native_exit_code'], 17)
            self.assertNotIn('PRIVATE', json.dumps(rows))
            self.assertTrue(all(r['duration_ms'] >= 0 and r['quiescent'] for r in rows))


    def test_primary_failures_use_the_actual_operation_and_category(self):
        # A previous change and a previous record owner must not bleed into
        # subsequent failed observations. Exercise real hooks and classifications.
        script = """
source modules/core/common/common.sh
source modules/core/verification/verification.sh
source modules/bootstrap/workspace/repositories-helpers.sh
source modules/settings/macos/macos.sh
verification_reset restore
MODE=--bootstrap
MODULE_CHANGED=false
VERBOSE=false
error() { :; }
success() { :; }
detail() { :; }
blueprint_category_enabled() { [[ "$1" == macos-finder || "$1" == macos-dock ]]; }
check_finder() { return 1; }
observations=0
check_defaults_record() { ((observations++)); if [[ $observations == 1 ]]; then return 1; fi; return 2; }
defaults() { [[ "$1" == write ]]; }
apply_finder_settings() { apply_defaults_record com.apple.finder ShowPathbar bool true finder; }
check_dock() { return 2; }
apply_macos_components
[[ $? == 2 && "$MODULE_CHANGED" == true && $observations == 2 ]] || exit 3
repository_exists() { return 0; }
repository_is_git() { return 0; }
repository_origin() { printf '%s' match; }
repository_branch() { return 2; }
repository_verify fixture match main PRIVATE_REPOSITORY
[[ $? == 2 ]] || exit 4
"""
        with tempfile.TemporaryFile() as output:
            result = subprocess.run(['bash', '-c', script], cwd=ROOT, timeout=10,
                                    env=dict(os.environ, MACSEED_REPORT_FD=str(output.fileno())),
                                    pass_fds=(output.fileno(),), capture_output=True)
            self.assertEqual((result.returncode, result.stderr), (0, b''))
            output.seek(0)
            rows = [json.loads(line) for line in output]
        self.assertNotIn('PRIVATE_REPOSITORY', json.dumps(rows))
        owners = [row for row in rows if row['kind'] == 'operation']
        self.assertEqual([row['domain'] for row in owners], ['macos-finder', 'macos-dock', 'git-repositories'])
        self.assertEqual(len({row['record_id'] for row in owners}), 3)
        self.assertEqual([row['record_id'] for row in rows if row['kind'] == 'diagnostic'],
                         [row['record_id'] for row in owners])
        self.assertEqual([(row['domain'], row['changed']) for row in rows if row['kind'] == 'lifecycle'],
                         [('macos-finder', True), ('macos-dock', False)])
        write, other, branch = map(reporting.operation_evidence, owners)
        self.assertEqual((write['phase'], write['failure_class'], write['effect_status'], write['postcheck_failed']),
                         ('post_apply', 'observation_unavailable', 'committed', True))
        for facts in (other, branch):
            self.assertEqual(facts['failure_class'], 'observation_unavailable')
            self.assertNotIn('effect_status', facts)

    def test_partial_observation_evidence_is_bounded_and_independent(self):
        before = self.snapshot()
        with reporting.observation_reporting():
            path = Path(os.environ[reporting.OBSERVATION_REPORT])
            reporting.observation_failure(['brew', 'list', '--formula', 'PRIVATE_ITEM'],
                                           'external_observation_native', .02, 17, True)
            first = path.read_bytes()
            self.assertEqual(reporting.observation_failures()[0]['domain'], 'homebrew-packages')
            malformed = [b'\xff', b'null', b'{"probe":[]}', b'{"reason":"PRIVATE_TOKEN"}',
                         first.replace(b'{', b'{"tool":"PRIVATE_TOKEN",', 1).strip()]
            with path.open('ab') as stream:
                stream.write(b'\n'.join(malformed) + b'\n')
            reporting.observation_failure(['code', '--list-extensions'], 'external_observation_deadline', .5, -9, False)
            with path.open('ab') as stream:
                stream.write(b'{"private":"truncated')
            facts = reporting.observation_evidence()
            self.assertEqual(facts['observation_status'], 'partial')
            self.assertTrue(facts['observation_damaged'])
            rows = facts['observation_diagnostics']
            self.assertEqual([(r['domain'], r['probe'], r['quiescent']) for r in rows],
                             [('homebrew-packages', 'inventory', True), ('vscode-extensions', 'extensions', False)])
            self.assertEqual((rows[0]['native_exit_code'], rows[1]['native_signal']), (17, 9))
            self.assertNotIn('PRIVATE', json.dumps(facts))
            path.write_bytes(first * 65)
            facts = reporting.observation_evidence()
            self.assertEqual((len(facts['observation_diagnostics']), facts['observation_status']), (64, 'truncated'))
            path.write_bytes(first * 300)
            self.assertTrue(reporting.observation_evidence()['observation_truncated'])
            path.write_bytes(b'bad\n')
            self.assertEqual(reporting.observation_evidence(), dict(observation_status='invalid', observation_damaged=True))
            path.write_bytes(first)
            with patch.object(reporting.os, 'write', return_value=0):
                reporting.observation_failure(['git', 'config'], 'external_observation_failed', 0, None, True)
            self.assertEqual(reporting.observation_evidence()['observation_status'], 'partial')
            path.unlink()
            self.assertEqual(reporting.observation_evidence(), {'observation_status': 'unavailable'})
            path.symlink_to(self.root / 'absent')
            reporting.observation_failure(['defaults'], 'external_observation_failed', 0, None, True)
            self.assertFalse((self.root / 'absent').exists())
            self.assertEqual(reporting.observation_evidence(), {'observation_status': 'unavailable'})
        self.assertEqual(before, self.snapshot())

    def test_observation_failure_is_not_empty_success_or_permission_to_mutate(self):
        original = observation.ProcessTree.stop
        def unconfirmed(tree):
            original(tree)
            return False
        with patch.object(observation.ProcessTree, 'stop', unconfirmed), self.assertRaises(observation.ObservationError):
            # Force the cleanup path: a successful EOF/empty-tree observation
            # no longer needs stop(). Partial output must still be rejected.
            observation.read(self.script('import time; print("publisher.extension", flush=True); time.sleep(10)'), timeout=.3)
        self.assertTrue((self.items / 'external-tool-active.json').exists())
        result = subprocess.run(['bash', '-c', 'source modules/core/common/common.sh; '
            'later() { echo UNSAFE; }; run_module later later'], cwd=ROOT, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 2)
        self.assertNotIn(b'UNSAFE', result.stdout)
        self.assertFalse(list(self.home.rglob('*.pyc')))

    def test_watchdog_kernel_wait_is_bounded(self):
        started = time.monotonic()
        with self.assertRaises(subprocess.TimeoutExpired):
            item_execution.kernel_read(self.script('import time; time.sleep(10)'), timeout=.15)
        self.assertLess(time.monotonic() - started, 2)

    def restore(self):
        f = fixture.RestorePrepareTests()
        f.setUp()
        self.addCleanup(f.doCleanups)
        # The fixture inherits our environment; only the real OwnedBootstrap may
        # supply its operation directory, not the direct supervisor test above.
        for key in ('MACSEED_ITEM_STATE_DIR', 'MACSEED_GIT_CLONE_RESTORE',
                    'MACSEED_APPLICATION_EXECUTION', 'BUNDLE_RESTORE_ACTIVE'):
            f.environment.pop(key, None)
        return f

    def test_production_execute_failure_continues_independent_and_verifies(self):
        f = self.restore()
        target = f.repository_fixture()
        config = f.stage / 'generated/workspace/repositories.conf'
        config.write_text(config.read_text() + config.read_text().replace('[repo]', '[later]').replace('/Projects/repo', '/Projects/later'))
        blueprint = f.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('[git-repositories]\nrepo\n', '[git-repositories]\nrepo\nlater\n'))
        git = f.root / 'bin/git'
        git.write_text(git.read_text().replace('[[ "${TEST_CLONE_FAIL:-false}" != true ]]', '[[ "$target" != */repo ]]'))
        f.pack()
        plan = f.plan_result()
        result, events = f.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        data = events[-1]['data']
        self.assertFalse(data.get('unknown_consequences', False), data)
        self.assertEqual(data['verification']['status'], 'complete', data)
        records = data['verification']['details']['operation_records']
        self.assertTrue(any(r['action'] == 'clone' and r['outcome'] == 'failure' for r in records), records)
        self.assertTrue(any(r['action'] == 'clone' and r['outcome'] == 'success' for r in records), records)
        self.assertEqual((f.root / 'repo-log').read_text(), 'clone\nclone\n')
        self.assertTrue(target.is_dir())
        self.assertEqual((f.home / 'Projects/later/.branch').read_text(), 'main\n')
        self.assertFalse(list(f.home.rglob('*.pyc')))
        fresh = f.plan_result()
        result, events = f.execute(fresh['prepared_plan_id'])
        self.assertEqual(events[-1]['data']['code'], 'repository_target_conflict', events)
        self.assertFalse(events[-1]['data']['publication_started'])

        # Exercise the production parent deadline and its global re-entry fence.
        f = self.restore()
        f.allow_application_bootstrap()
        execution = f.project / 'modules/core/application-interface/execution.py'
        execution.write_text(execution.read_text().replace(
            'self.execution_deadline = time.monotonic() + 86400',
            'self.execution_deadline = time.monotonic() + .001'))
        f.pack()
        plan = f.plan_result()
        result, events = f.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]['data']['external_lifecycle_cause'], 'external_execution_deadline')
        fence = f.home / 'Library/Application Support/Macseed/ExternalProcesses/active.json'
        self.assertEqual(json.loads(fence.read_text())['state'], 'unknown_consequences')
        # The child may create a selected folder before the parent observes its
        # deadline. Re-entry must report the durable fence even if Preview changed.
        (f.home / 'Projects').mkdir(exist_ok=True)
        retained_fence = fence.read_bytes()
        result, events = f.execute(plan['prepared_plan_id'])
        self.assertEqual(events[-1]['data']['code'], 'privileged_lifecycle_unknown', events)
        self.assertFalse(events[-1]['data']['publication_started'])
        self.assertEqual(fence.read_bytes(), retained_fence)

    def test_unknown_blocks_execute_even_without_git_selection(self):
        f = self.restore()
        f.allow_application_bootstrap()
        directory = f.home / 'Library/Application Support/Macseed/GitClone'
        directory.mkdir(parents=True, mode=0o700)
        state = directory / 'active.json'
        state.write_text('{"state":"active"}')
        state.chmod(0o600)
        f.pack()
        plan = f.plan_result()
        self.assertFalse(plan['readiness']['ready'])
        self.assertIn('git_collection_unconfirmed', [row.get('recovery_reason') for row in plan['readiness']['conditions']])
        result, events = f.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'privileged_lifecycle_unknown')
        self.assertFalse(events[-1]['data']['publication_started'])

    def test_intervening_completed_owner_invalidates_recomputed_admission(self):
        f = self.restore()
        f.allow_application_bootstrap()
        f.pack()
        plan = f.plan_result()
        module = f.project / 'modules/core/application-interface/core.py'
        original = module.read_text()
        boundary = '                    recovery_lease.__enter__()'
        self.assertEqual(original.count(boundary), 1)
        module.write_text(original.replace(boundary,
            '                    with external_state.Lifecycle() as competing:\n'
            '                        competing.finish(True)\n' + boundary))
        for _ in range(2):  # Both an initially absent journal and an established owner.
            result, events = f.execute(plan['prepared_plan_id'])
            self.assertEqual((result.returncode, events[-1]['data']['code']), (2, 'stale_plan'))
            self.assertFalse(events[-1]['data']['publication_started'])
            self.assertFalse(any(row['type'] == 'phase_started' and row['data']['phase'] == 'publication' for row in events))
            self.assertFalse((f.project / 'config/blueprint.conf').exists())
            self.assertFalse((f.home / 'Projects').exists())
        module.write_text(original)
        self.assertEqual(f.execute(f.plan_result()['prepared_plan_id'])[0].returncode, 0)

    def test_external_admission_write_failure_prevents_mutation(self):
        f = self.restore()
        f.allow_application_bootstrap()
        f.pack()
        plan = f.plan_result()
        module = f.project / 'modules/core/application-interface/external_state.py'
        source = module.read_text()
        boundary = '            journal(None, self.value, self.directory_fd)'
        self.assertEqual(source.count(boundary), 1)
        module.write_text(source.replace(boundary, "            raise OSError('fixture fsync failure')"))
        result, events = f.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'privileged_lifecycle_unknown')
        self.assertFalse(events[-1]['data']['publication_started'])
        self.assertFalse((f.project / 'config/blueprint.conf').exists())
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])
        self.assertFalse((f.home / 'Projects').exists())
        # The actual durable primitive must also deny launch on fsync failure.
        from execution import OwnedBootstrap
        with patch('homebrew_lifecycle.os.fsync', side_effect=OSError('fixture fsync failure')), \
             patch('execution.process_table'), patch('execution.subprocess.Popen') as launch:
            with self.assertRaises(external_state.ExternalStateUnavailable):
                OwnedBootstrap(f.project, f.environment)
            launch.assert_not_called()

    def test_traversal_marker_requires_original_regular_file(self):
        from execution import OwnedBootstrap
        (self.root / 'fixture-empty').touch()
        entry = self.root / 'bootstrap.sh'
        entry.write_text('#!/usr/bin/env python3\nimport os\nfrom pathlib import Path\n'
                         'os.write(int(os.environ["MACSEED_EXECUTION_SIGNAL_FD"]), b"mutation_may_have_started\\n")\n'
                         'Path(os.environ["MACSEED_ITEM_STATE_DIR"], "execution-complete").symlink_to(Path("fixture-empty").resolve())\n')
        entry.chmod(0o700)
        owned = OwnedBootstrap(self.root, dict(os.environ))
        self.assertEqual(owned.wait(), 0)
        self.assertTrue(owned.unknown_consequences)
        self.assertTrue(external_state.pending())
        self.assertFalse(owned.independent_work_completed)

    def test_replaced_operation_item_directory_preserved(self):
        from execution import OwnedBootstrap
        script = self.root / 'bootstrap.sh'
        script.write_text('#!/bin/sh\nexit 0\n')
        script.chmod(0o700)
        temp_factory = tempfile.TemporaryDirectory
        with patch('execution.tempfile.TemporaryDirectory', side_effect=lambda prefix, dir:
                   temp_factory(prefix=prefix, dir=self.root)):
            child = OwnedBootstrap(self.root, dict(os.environ))
        original = self.root / 'original-items'
        visible = Path(child.item_state.name)
        visible.rename(original)
        visible.mkdir(mode=0o700)
        (visible / 'keep').write_bytes(b'owner data')
        self.assertEqual(child.wait(), 0)
        self.assertTrue(child.unknown_consequences)
        self.assertEqual((visible / 'keep').read_bytes(), b'owner data')
        self.assertTrue((original / 'prepared-casks.json').is_file())
        self.assertTrue(external_state.pending())

    def test_external_parent_crash_after_mutation_blocks_fresh_execute(self):
        f = self.restore()
        f.allow_application_bootstrap()
        f.pack()
        plan = f.plan_result()
        module = f.project / 'modules/core/application-interface/execution.py'
        source = module.read_text()
        boundary = '    def _collect(self, confirmed=False):\n'
        self.assertEqual(source.count(boundary), 1)
        item_temp = "prefix='macseed-items-', dir='/private/tmp'"
        self.assertEqual(source.count(item_temp), 1)
        isolated = source.replace(item_temp, f"prefix='macseed-items-', dir={str(f.private_temp)!r}")
        module.write_text(isolated.replace(boundary, boundary + '        os._exit(17)\n'))
        request = dict(protocol_version=1, operation_id='crash', operation='restore_execute',
                       parameters=dict(path=str(f.archive), disabled_groups=[], include_secure=False,
                                       expected_prepared_plan_id=plan['prepared_plan_id']))
        crashed = subprocess.run(['bash', str(f.project / 'modules/core/application-interface/core.sh')],
                                 cwd=f.project, env=f.environment, input=json.dumps(request).encode(),
                                 capture_output=True, timeout=20)
        self.assertEqual(crashed.returncode, 17)
        self.assertTrue((f.home / 'Projects').is_dir())
        fence = external_state.directory(f.home) / 'active.json'
        retained = fence.read_bytes()
        self.assertEqual(json.loads(retained)['state'], 'active')
        module.write_text(source)
        # A hard crash legitimately leaves staging behind. Keep that evidence;
        # the next request gets its own disposable temporary namespace.
        f.private_temp = f.root / 'retry-tmp'
        f.private_temp.mkdir(mode=0o700)
        f.environment['TMPDIR'] = str(f.private_temp)
        fresh = f.plan_result()
        result, events = f.execute(fresh['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'privileged_lifecycle_unknown')
        self.assertFalse(events[-1]['data']['publication_started'])
        self.assertEqual(fence.read_bytes(), retained)

    def test_collected_operation_cannot_authorize_assisted_only_rebuild(self):
        f = self.restore()
        f.mas_fixture()
        f.pack()
        selection = dict(categories=['app-store'], items={})
        with patch.dict(os.environ, HOME=str(f.home)):
            with external_state.Lifecycle(f.home) as owner:
                receipt = dict(owner.value, contract=2, state='collected',
                               quiescence_confirmed=True, target=owner.target)
                external_state.journal(None, receipt, owner.directory_fd)
        fence = external_state.directory(f.home) / 'active.json'
        retained = fence.read_bytes()
        plan = f.plan_result(selection=selection)
        self.assertFalse(plan['has_executable_changes'])
        self.assertEqual(plan['readiness']['operation_recovery']['reason'], 'operation_collected')
        self.assertEqual(fence.read_bytes(), retained)
        result, events = f.execute(plan['prepared_plan_id'], selection=selection)
        self.assertEqual((result.returncode, events[-1]['type']), (2, 'failed'))
        self.assertEqual(events[-1]['data']['code'], 'no_executable_work')
        self.assertFalse(plan['readiness']['operation_recovery']['eligible'])
        self.assertFalse(events[-1]['data']['publication_started'])
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])
        self.assertEqual(fence.read_bytes(), retained)
        self.assertFalse((f.root / 'mas-log').exists())
        self.assertFalse((f.home / 'Projects').exists())
        self.assertTrue(f.plan_result()['readiness']['operation_recovery']['eligible'])

    def test_collected_operation_fresh_preview_rebuild_check_and_noop(self):
        f = self.restore()
        f.allow_application_bootstrap()
        f.pack()
        plan = f.plan_result()
        module = f.project / 'modules/core/application-interface/external_state.py'
        source = module.read_text()
        boundary = '            journal(None, receipt, self.directory_fd)'
        self.assertEqual(source.count(boundary), 1)
        module.write_text(source.replace(boundary, boundary + "\n            raise OSError('fixture interruption after collection')"))
        result, events = f.execute(plan['prepared_plan_id'])
        self.assertEqual((result.returncode, events[-1]['data']['code']), (2, 'privileged_lifecycle_unknown'))
        module.write_text(source)
        fence = external_state.directory(f.home) / 'active.json'
        retained = fence.read_bytes()
        self.assertEqual(json.loads(retained)['state'], 'collected')
        fresh = f.plan_result()
        self.assertEqual(fresh['readiness']['operation_recovery'], dict(eligible=True, reason='operation_collected'))
        self.assertTrue(fresh['readiness']['ready'])
        self.assertNotEqual(plan['prepared_plan_id'], fresh['prepared_plan_id'])
        self.assertFalse(fresh['has_executable_changes'])
        check = dict(protocol_version=1, operation_id='recovery-check', operation='environment_compare',
                     parameters=dict(bundle_path=str(f.archive)))
        def compare():
            proc = subprocess.run(['bash', 'modules/core/application-interface/core.sh'], cwd=f.project,
                env=f.environment, input=json.dumps(check).encode(), capture_output=True, timeout=30)
            rows = [json.loads(line) for line in proc.stdout.splitlines()]
            self.assertEqual((proc.returncode, rows[-1]['type']), (0, 'completed'), rows)
            return rows[-2]['data']
        compare()
        self.assertEqual(fence.read_bytes(), retained)
        result, events = f.execute(plan['prepared_plan_id'])
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(events[-1]['data']['publication_started'])
        with patch.dict(os.environ, HOME=str(f.home)):
            _, binding = external_state.inspect()
            with self.assertRaises(external_state.ExternalStateUnavailable):
                with external_state.Lifecycle(f.home):
                    self.fail('missing explicit predecessor binding')
            foreign = dict(json.loads(retained), target=[[0, 0]] * 3)
            external_state.journal(external_state.directory(f.home), foreign)
            self.assertEqual(external_state.inspect(), ('operation_owner_changed', None))
            with self.assertRaises(external_state.ExternalStateUnavailable):
                external_state.Lifecycle(f.home).reserve(binding)
            self.assertEqual(json.loads(fence.read_bytes()), foreign)
            external_state.journal(external_state.directory(f.home), json.loads(retained))
            reserved = external_state.Lifecycle(f.home).reserve(binding)
            try:
                self.assertEqual(external_state.inspect(), ('operation_active', None))
                with self.assertRaises(external_state.ExternalStateUnavailable):
                    external_state.Lifecycle(f.home).reserve(binding)
            finally:
                reserved.__exit__(None, None, None)
        self.assertEqual(fence.read_bytes(), retained)
        core = f.project / 'modules/core/application-interface/core.py'
        original = core.read_text()
        publication = '                checkpoint()\n                previous_mask = signal.pthread_sigmask(signal.SIG_BLOCK,'
        self.assertEqual(original.count(publication), 1)
        core.write_text(original.replace(publication, '                raise Cancelled()\n' + publication))
        result, events = f.execute(fresh['prepared_plan_id'])
        self.assertEqual(result.returncode, 130, events)
        self.assertFalse(events[-1]['data']['publication_started'])
        self.assertEqual(fence.read_bytes(), retained)
        core.write_text(original)
        result, events = f.execute(fresh['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['verification']['verdict'], 'selected_requirements_verified')
        complete = fence.read_bytes()
        self.assertFalse(list(fence.parent.glob('recovery-*.json')))
        self.assertTrue(external_state.completed(json.loads(complete)))
        compare()
        repeat = f.plan_result()
        self.assertNotIn('operation_recovery', repeat['readiness'])
        self.assertFalse(repeat['has_executable_changes'])
        self.assertEqual(fence.read_bytes(), complete)

    def test_recovery_archive_requires_this_creation_and_unchanged_metadata(self):
        for case in ('historical', 'replaced', 'metadata', 'orphan', 'conflicting'):
            home = self.root / case
            home.mkdir(mode=0o700)
            with self.subTest(case=case), patch.dict(os.environ, HOME=str(home)):
                with external_state.Lifecycle(home) as origin:
                    receipt = dict(origin.value, contract=2, state='collected', quiescence_confirmed=True, target=origin.target)
                    external_state.journal(None, receipt, origin.directory_fd)
                directory = external_state.directory(home)
                archive = directory / ('recovery-' + receipt['owner'] + '.json')
                binding = external_state.inspect()[1]
                if case == 'conflicting':
                    changed = dict(receipt, owner='f' * 32)
                    external_state.journal(directory, changed, name=archive.name, exclusive=True)
                    self.assertEqual(external_state.inspect(), ('operation_resource_changed', None))
                    with self.assertRaises(external_state.ExternalStateUnavailable):
                        external_state.Lifecycle(home).reserve(binding)
                    self.assertEqual(json.loads(archive.read_bytes()), changed)
                    continue
                if case in ('historical', 'orphan'):
                    external_state.journal(directory, receipt, name=archive.name, exclusive=True)
                if case == 'orphan':
                    (directory / 'active.json').unlink()
                    (directory / 'lifecycle.lock').unlink()
                    self.assertEqual(external_state.inspect(), ('operation_record_missing', None))
                    with self.assertRaises(external_state.ExternalStateUnavailable), external_state.Lifecycle(home):
                        self.fail('missing evidence admitted')
                else:
                    with external_state.Lifecycle(home).reserve(binding) as owner:
                        if case == 'replaced':
                            external_state.journal(directory, receipt, name=archive.name)
                        if case == 'metadata':
                            subprocess.run(['/usr/bin/xattr', '-w', 'org.example.fixture', 'unique', str(archive)], check=True)
                        self.assertFalse(owner.finish(True, verified=True))
                self.assertEqual(json.loads(archive.read_bytes()), receipt)

    def test_external_completion_ownership_and_read_only_routes(self):
        from execution import OwnedBootstrap
        f = self.restore()
        f.allow_application_bootstrap()
        f.pack()
        plan = f.plan_result()  # Production Prepare includes authoritative Preview.
        directory = external_state.directory(f.home)
        self.assertFalse(directory.exists())
        root = self.root / 'reader'
        root.mkdir()
        (root / 'bootstrap.sh').write_text('#!/bin/bash\nexit 0\n')
        (root / 'bootstrap.sh').chmod(0o700)
        for mode, extra in (('--application-compare', {}),
                            ('--bootstrap', {'MACSEED_APPLICATION_SECURE_VERIFY_ONLY': 'true'})):
            child = OwnedBootstrap(root, dict(f.environment, **extra), mode=mode)
            self.assertEqual(child.wait(), 0)
            self.assertFalse(directory.exists())
        for _ in range(2):
            result, events = f.execute(plan['prepared_plan_id'])
            self.assertEqual(result.returncode, 0, events)
            self.assertTrue(external_state.completed(json.loads((directory / 'active.json').read_bytes())))
            plan = f.plan_result()
        with external_state.Lifecycle(f.home) as owner:
            with self.assertRaises(external_state.ExternalStateUnavailable):
                with external_state.Lifecycle(f.home):
                    self.fail('overlapping admission')
            # Finalization failure leaves the already durable admission blocking.
            with patch.object(external_state, 'journal', side_effect=OSError('fixture fsync failure')):
                with self.assertRaises(OSError):
                    owner.finish(True)
            self.assertEqual(json.loads((directory / 'active.json').read_bytes()), owner.value)
            foreign = dict(owner.value, owner='f' * 32, state='unknown_consequences')
            external_state.journal(None, foreign, owner.directory_fd)
            with self.assertRaises(ValueError):
                owner.finish(True)
            self.assertEqual(json.loads((directory / 'active.json').read_bytes()), foreign)
        with self.assertRaises(external_state.ExternalStateUnavailable):
            with external_state.Lifecycle(f.home):
                self.fail('unknown journal admitted')
        self.assertEqual(json.loads((directory / 'active.json').read_bytes()), foreign)

    def test_read_only_vscode_routing_preserves_snapshot_and_error(self):
        cli = self.root / 'code'
        cli.write_text('#!/bin/sh\nprintf "publisher.extension\\n"\n')
        cli.chmod(0o700)
        environment = dict(os.environ, PATH=str(self.root) + ':' + os.environ['PATH'])
        before = self.snapshot()
        command = ['bash', '-c', 'source modules/vscode/extensions.sh; observe_vscode_inventory']
        result = subprocess.run(command, env=environment, cwd=ROOT, capture_output=True, timeout=5)
        self.assertEqual((result.returncode, result.stdout), (0, b'publisher.extension\n'))
        cli.write_text('#!/bin/sh\nexit 2\n')
        result = subprocess.run(command, env=environment, cwd=ROOT, capture_output=True, timeout=5)
        self.assertEqual((result.returncode, result.stdout), (2, b''))
        mas = self.root / 'mas'
        mas.write_text('#!/bin/sh\n[ "$MAS_NO_AUTO_INDEX" = 1 ] && [ "$1" = list ] || exit 2\nprintf "123 Fixture (1.0)\\n"\n')
        mas.chmod(0o700)
        command = ['bash', '-c', 'source modules/apps/appstore.sh; observe_appstore_inventory']
        result = subprocess.run(command, env=environment, cwd=ROOT, capture_output=True, timeout=5)
        self.assertEqual((result.returncode, result.stdout), (0, b'123 Fixture (1.0)\n'))
        mas.write_text('#!/bin/sh\nexit 2\n')
        result = subprocess.run(command, env=environment, cwd=ROOT, capture_output=True, timeout=5)
        self.assertEqual((result.returncode, result.stdout), (2, b''))
        self.assertEqual(before, self.snapshot())


if __name__ == '__main__':
    unittest.main()
