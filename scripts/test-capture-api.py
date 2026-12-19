#!/usr/bin/env python3
"""Disposable fixtures for the production structured Capture boundary."""
import importlib.util
import base64
import hashlib
import json
import os
import plistlib
from pathlib import Path
import shutil
import signal
import socket
import struct
import subprocess
import sys
import time
import tarfile
import unittest
import tempfile
from unittest.mock import patch

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location('restore_fixture', ROOT / 'scripts/test-restore-prepare.py')
fixtures = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixtures)
bundle = fixtures.bundle
sys.path.insert(0, str(ROOT / 'modules/migration'))
from secret_input import SecureError, receive, unique_fields, valid_challenge
spec = importlib.util.spec_from_file_location('parser_test_contract', ROOT / 'scripts/test-shell-parser.py')
parser_tests = importlib.util.module_from_spec(spec); spec.loader.exec_module(parser_tests)


# Capture Prepare and Execute each run fresh Discovery. CI #132/#186/#188/#189
# exhausted 30s on these paths. Restore and Check also perform target inspection.
CORE_OPERATION_SECONDS = 60
INSPECTION_SECONDS = 30
# Local response delivery, cancellation acknowledgement, process exit and cleanup.
CONTROL_SECONDS = 10


def stop_core(child):
    """Let Core unwind owned workers and private staging before a forced exit."""
    try:
        if child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=CONTROL_SECONDS)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait(timeout=CONTROL_SECONDS)
    finally:
        for stream in (child.stdin, child.stdout, child.stderr):
            if stream is not None:
                stream.close()


def capture_terminal_fixture(operation_id, mode='cleanup'):
    """Emit real Capture V1 bytes for Core and Native tests in an isolated child."""
    sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
    import core
    import capture
    import secret_input

    class Stage(secret_input.PrivateTemporaryDirectory):
        def __init__(self, *, prefix, dir):
            super().__init__(prefix=prefix, dir=home)

        def __exit__(self, *args):
            super().__exit__(*args)
            if mode == 'cleanup':
                raise OSError('PRIVATE_CLEANUP')
            if mode == 'cancel':
                # Pending cancellation delivered on exit from the protected cleanup.
                raise core.Cancelled()

    with tempfile.TemporaryDirectory() as directory:
        home = Path(directory).resolve()
        target = home / 'PRIVATE_CAPTURE.mbt'
        binding = '1' * 64
        request = dict(protocol_version=1, operation_id=operation_id, operation='capture_execute',
                       parameters=dict(selection=dict(categories=[], items={}, secure_identities=[]),
                                       destination=str(target), expected_prepared_capture_id=binding))
        rows = [dict(domain='shell-zsh', status='absent', reason=None)]
        validation = capture.CaptureError('capture_validation_failed') if mode == 'validation' else None
        # No discovery or Bootstrap. Keep destination checks, Bundle publication,
        # inspection, staging cleanup, event ordering and the process exit intact.
        with patch.dict(os.environ, HOME=str(home), TMPDIR=str(home)), \
                patch.object(core, 'request', return_value=request), \
                patch.object(secret_input, 'PrivateTemporaryDirectory', Stage), \
                patch.object(capture, 'scan', return_value=(rows, [], {})), \
                patch.object(capture.functions, 'Observation') as observation, \
                patch.object(capture, 'prepared', return_value=(dict(prepared_capture_id=binding), {}, [])), \
                patch.object(capture, 'run', side_effect=validation), \
                patch.object(bundle, 'pack', wraps=bundle.pack) as pack, \
                patch.object(bundle, 'inspect_bundle', wraps=bundle.inspect_bundle) as inspect:
            observation.return_value.entries.return_value = []
            status = core.main('3.4.0')
        if mode == 'validation':
            pack.assert_not_called()
            inspect.assert_not_called()
            assert not target.exists()
        else:
            pack.assert_called_once()
            inspect.assert_called_once_with(target, str(home))
            assert 'blueprint.conf' in bundle.validate_archive(target)
        assert not list(home.glob('macseed-capture-*'))
        return status


class CaptureTests(unittest.TestCase):
    def functions_fixture(self, *, non_enforcing=False):
        self.fixture(shell=True)
        spec = importlib.util.spec_from_file_location('parser_build', ROOT / 'scripts/build-shell-parser.py')
        builder = importlib.util.module_from_spec(spec); spec.loader.exec_module(builder)
        package = self.root / 'parser'
        with patch.dict(os.environ, TMPDIR=str(self.private_temp)), patch.object(tempfile, 'tempdir', str(self.private_temp)):
            metadata = builder.build(package, [os.uname().machine])
        self.environment.pop('MACSEED_DESKTOP_BUNDLE', None)
        resources = self.project / 'desktop/Macseed/build/Debug/Macseed.app/Contents/Resources'
        resources.mkdir(parents=True)
        builder.install_package(package, resources)
        (resources / 'CoreRuntime.plist').write_bytes(plistlib.dumps(dict(Version=1, Mode='development',
            CoreRoot=str(self.project), PythonExecutable=sys.executable, ShellParserManifestSHA256=metadata['manifest_sha256'])))
        original = ('# é\nordinary() {\r\n print "é"\r\n}\n'
            'function complex {\n  for x in a b; do\n    if [[ -n $x ]]; then\n'
            '      cat <<\'EOF\'\nprivate literal $HOME\nEOF\n'
            '    fi\n  done\n  inner() { :; }\n  touch "$HOME/executed"\n}\n').encode()
        (self.home / '.zshenv').write_bytes(b"alias legacy='pwd'\n")
        source = self.home / '.zshrc'
        source.write_bytes(original); source.chmod(0o600)
        state = bundle.shell_state_contract()
        chosen = dict(categories=[], items={'shell-zsh': [state.identity('function', 'complex')]}, secure_identities=[])
        if non_enforcing:
            # Model ignored OS constraints only in this disposable Core copy.
            # The production preflight/transport and child Core process still run.
            caller = self.project / 'modules/shell/parser_client.py'
            with caller.open('a') as stream:
                stream.write('''
_fixture_launch = _Task._launch
def _fixture_ignored_constraint(task):
    task.api.send(task.task, 'setLaunchRequirementData:', None, (C.c_void_p,),
                  (task.api.send(task.api.cls('NSData'), 'data'),))
    _fixture_launch(task)
_Task._launch = _fixture_ignored_constraint
''')
        spec = importlib.util.spec_from_file_location('functions_capture_fixture', self.project / 'modules/shell/capture.py')
        self.functions_adapter = importlib.util.module_from_spec(spec); spec.loader.exec_module(self.functions_adapter)
        requirement = base64.b64decode(metadata['binaries']['macseed-shell-parser']['launch']['requirement_data'])
        self.functions_enforced = parser_tests.launch_enforced(self, self.functions_adapter.client, requirement)
        return source, original, resources, chosen

    def assert_functions_unavailable(self, chosen, *, legacy_capture=False):
        self.assertFalse(self.functions_enforced)
        adapter = self.functions_adapter
        with patch.dict(os.environ, self.environment, clear=True), \
                patch.object(adapter.observe.base, 'home_directory') as home_read, \
                patch.object(adapter.observe.sources, 'file_state') as source_read, \
                patch.object(adapter.client.Parser, '_run', wraps=adapter.client.Parser._run) as transport:
            observed = adapter.Observation(self.project)
            self.assertIsNone(observed.snapshot); self.assertIsNone(observed.binding)
            self.assertEqual(observed.entries(), [])
            self.assertEqual(observed.public['codes'], ['functions_unavailable'])
            home_read.assert_not_called(); source_read.assert_not_called()
            self.assertEqual([(c.args[0], c.args[2]) for c in transport.call_args_list], [('/usr/bin/true', b'')] * 2)
        original = (self.home / '.zshrc').read_bytes()
        # The initial inventory runs all Discovery collectors before Shell preflight.
        scan = self.prepare()
        self.assertEqual(scan['shell_functions']['status'], 'unavailable')
        self.assertEqual(scan['shell_functions']['codes'], ['functions_unavailable'])
        row = next(r for r in scan['inventory'] if r['domain'] == 'shell-zsh')
        self.assertFalse(any(r['item_id'].startswith('shell-function:') for r in row['items']))
        for result, events in (self.invoke_capture(selection=chosen), self.execute('0' * 64, chosen)):
            self.assertEqual(result.returncode, 2, events)
            self.assertEqual(events[-1]['data']['code'], 'capture_functions_unavailable')
            self.assertNotIn(b'private literal', result.stdout + result.stderr)
            self.assertNotIn(b'.zshrc', result.stdout + result.stderr)
        self.assertFalse((self.root / 'captured.mbt').exists())
        self.assertFalse((self.root / 'mutations').exists())
        self.assertFalse((self.home / 'executed').exists())
        self.assertEqual((self.home / '.zshrc').read_bytes(), original)
        if legacy_capture:
            legacy = dict(categories=['shell-zsh'], items={}, secure_identities=[])
            saved = self.prepare(legacy)
            target = self.root / 'legacy.mbt'
            # Historical publication repeats Discovery and validates the selected Blueprint.
            result, events = self.execute(saved['prepared_capture_id'], legacy, target)
            self.assertEqual(result.returncode, 0, events)
            files = bundle.validate_archive(target)
            self.assertNotIn(bundle.shell_state_contract().DEFINITIONS, files)
            self.assertEqual([a['name'] for a in bundle.shell_aliases(files[bundle.shell_state_contract().SNAPSHOT])['aliases']], ['legacy'])

    def test_mixed_capture_binds_inventory_members_and_shell_source(self):
        source, _, _, _ = self.functions_fixture()
        if not self.functions_enforced:
            self.skipTest('Requires enforced parser launch')
        source.write_text('demo() { :; }\nexport EDITOR=nvim\n')
        mas = self.root / 'bin/mas'
        mas.write_text('#!/bin/bash\n[[ "$1" == list ]] || exit 2\ncat "$HOME/apps"\n')
        apps = self.home / 'apps'
        first, second = '12345 Fixture One (1)\n', '67890 Fixture Two (2)\n'
        apps.write_text(first + second)
        options = dict(shell_environment=True)
        def prepare(selection=None):
            run, events = self.invoke_capture(selection=selection, extra=options)
            self.assertEqual(run.returncode, 0, events[-1])
            return events[-2]['data']
        def execute(selection, prepared, target):
            return self.invoke_capture('capture_execute', selection, dict(options, destination=str(target),
                expected_prepared_capture_id=prepared['prepared_capture_id']))

        shell = next(row for row in prepare()['inventory'] if row['domain'] == 'shell-zsh')
        env = next(row['item_id'] for row in shell['items'] if 'environment' in row)
        function = next(row['item_id'] for row in shell['items'] if row['label'] == 'demo')
        options['shell_plaintext_ids'] = [env]
        mixed = dict(categories=['homebrew-packages', 'app-store'], items={'shell-zsh': [function, env]}, secure_identities=[])
        approved = prepare(mixed)
        apps.write_text(second + first)
        target = self.root / 'mixed.mbt'
        run, events = execute(mixed, approved, target)
        self.assertEqual(run.returncode, 0, events[-1])
        self.assertTrue(bundle.inspect_bundle(target, str(self.home))['restore_supported'])

        b5 = dict(categories=[], items={'shell-zsh': [env]}, secure_identities=[])
        approved = prepare(b5)
        only = self.root / 'b5.mbt'
        run, events = execute(b5, approved, only)
        self.assertEqual(run.returncode, 0, events[-1])
        self.assertTrue(bundle.inspect_bundle(only, str(self.home))['restore_supported'])
        refused = self.root / 'refused.mbt'
        for change in ('membership', 'source'):
            if change == 'membership':
                apps.write_text(first)
            else:
                apps.write_text(first + second)
                source.write_text('demo() { :; }\nexport EDITOR=vim\n')
            run, events = execute(b5, approved, refused)
            self.assertEqual((run.returncode, events[-1]['data']['code']), (2, 'stale_prepared_capture'))
            self.assertFalse(events[-1]['data']['publication_occurred'])
            self.assertFalse(refused.exists())

    def test_environment_capture_mixed_selection_privacy_and_archive_gate(self):
        source, _, _, _ = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(dict(categories=[], items={'shell-zsh': [
                bundle.shell_state_contract().identity('function', 'complex')]}, secure_identities=[]))
            return
        (self.home / '.zprofile').write_text('eval "$(/opt/homebrew/bin/brew shellenv zsh)"\n')
        source.write_text('EDITOR() { :; }\nexport EDITOR=nvim\nexport PATH="$HOME/.local/bin:$PATH"\n'
                          'COLOR=ghp_0123456789abcdefghijklmno\n')
        option = dict(shell_environment=True)
        def capture(selection=None, **extra):
            run, events = self.invoke_capture(selection=selection, extra={**option, **extra})
            self.assertEqual(run.returncode, 0, events[-1])
            self.assertNotIn(b'ghp_', run.stdout + run.stderr)
            return events[-2]['data']
        scan = capture()
        entries = next(r['items'] for r in scan['inventory'] if r['domain'] == 'shell-zsh')
        env = {r['label']: r['item_id'] for r in entries if 'environment' in r}
        self.assertEqual(set(env), {'PATH — Add ~/.local/bin first', 'EDITOR — Preferred text editor',
                                    'Homebrew — Initialize shell environment'})
        self.assertIn('restricted_content', scan['shell_environment']['exclusions'])
        function = next(r['item_id'] for r in entries if r['label'] == 'EDITOR')
        selection = dict(categories=[], items={'shell-zsh': [function, *env.values()]}, secure_identities=[])
        run, events = self.invoke_capture(selection=selection, extra=option)
        self.assertEqual((run.returncode, events[-1]['data']['code']), (2, 'shell_plaintext_consent_required'))
        path_id = env['PATH — Add ~/.local/bin first']
        only = capture(dict(selection, items={'shell-zsh': [path_id]}), shell_plaintext_ids=[path_id])
        self.assertEqual(only['summary'], dict(selected_domains=1, selected_items=1, secure_identity_count=0))
        pre = capture(selection, shell_plaintext_ids=list(env.values()))
        self.assertEqual(pre['summary'], dict(selected_domains=2, selected_items=4, secure_identity_count=0))
        target = self.root / 'environment.mbt'
        run, events = self.invoke_capture('capture_execute', selection, dict(**option, shell_plaintext_ids=list(env.values()),
            destination=str(target), expected_prepared_capture_id=pre['prepared_capture_id']))
        self.assertEqual(run.returncode, 0, events[-1])
        files = bundle.validate_archive(target)
        self.assertFalse(any(b'ghp_' in raw for raw in files.values()))
        snapshot = bundle.typed_shell(files)
        self.assertEqual(snapshot._value['schema'], 2)
        self.assertEqual(bundle.shell_state_contract().select(snapshot, [function])._value['schema'], 1)
        self.assertTrue(bundle.inspect_bundle(target, str(self.home))['restore_supported'])
        run, events = self.function_core('bundle_inspect', target)
        self.assertEqual(run.returncode, 0, events)
        inspected = events[-2]['data']
        self.assertTrue(inspected['restore_supported'])
        self.assertEqual(inspected['shell_functional_counts'], dict(aliases_functions=1, variables_path=3, scripts=0))
        inventory = next(r for r in inspected['restore_selection']['inventory'] if r['domain'] == 'shell-zsh')
        self.assertEqual({r['item_id'] for r in inventory['items']}, {function, *env.values()})
        script = self.home / 'Scripts' / 'count-fixture'
        script.parent.mkdir(mode=0o700, exist_ok=True)
        script.write_text('#!/bin/sh\necho fixture\n')
        script.chmod(0o700)
        script_id = bundle.shell_contract().recovery_contract().script_id('Scripts/count-fixture')
        policy = dict(shell_plaintext_ids=list(env.values()), shell_script_policy='opaque-file-v5',
                      shell_script_paths=[str(script)], shell_script_selection=[script_id])
        mixed = capture(selection, **policy)
        self.assertEqual(mixed['summary'], dict(selected_domains=3, selected_items=5, secure_identity_count=0))
        target = self.root / 'all-shell-groups.mbt'
        run, events = self.invoke_capture('capture_execute', selection, dict(option, **policy, shell_script_ids=[script_id],
            destination=str(target), expected_prepared_capture_id=mixed['prepared_capture_id']))
        self.assertEqual(run.returncode, 0, events[-1])
        saved = events[-2]['data']['bundle']
        self.assertEqual(saved, bundle.inspect_bundle(target, str(self.home)))
        self.assertEqual(saved['selected_item_counts'], dict.fromkeys(bundle.ITEMS, 0) | {'shell-zsh': 5})
        self.assertEqual(saved['shell_functional_counts'], dict(aliases_functions=1, variables_path=3, scripts=1))
        # Inspect the mixed reference without the excluded assignment. An
        # unavailable provider or a target override belongs to the initializer.
        source.write_text('EDITOR() { :; }\nexport EDITOR=nvim\nexport PATH="$HOME/.local/bin:$PATH"\n')
        overrides = self.home / '.homebrew'
        overrides.mkdir(mode=0o700, exist_ok=True)
        (overrides / 'brew.env').write_text('# local override\n')
        run, events = self.function_core('environment_compare', target)
        self.assertEqual(run.returncode, 0, events[-1])
        compared = events[-2]['data']
        self.assertEqual({r['item_id']: r['comparison_kind'] for r in compared['comparison_records']},
                         {function: 'matching', path_id: 'matching', 'shell-script:' + script_id: 'matching',
                          env['EDITOR — Preferred text editor']: 'matching',
                          env['Homebrew — Initialize shell environment']: 'unverified'})
        self.assertEqual(compared['comparison']['counts']['unresolved'], 0)
        scope, = (r for r in compared['records']['coverage_records'] if r['domain'] == 'shell-zsh' and r['item_id'] == 'scope')
        self.assertEqual((scope['disposition'], scope['source_status']), ('resolved', 'partial'))
        self.assertEqual([r['code'] for r in compared['records']['diagnostics'] if r['record_id'] == scope['record_id']],
                         ['shell_activation_unknown'])
        self.assertFalse((self.root / 'mutations').exists())

    def environment_target(self, resources):
        target = self.root / 'target-home'
        target.mkdir(mode=0o700)
        self.home = target
        self.environment.update(HOME=str(target), MACSEED_DESKTOP_BUNDLE=str(resources.parent.parent))
        (self.root / 'bin/sudo').write_text('#!/bin/bash\nexit 0\n')
        (self.project / 'bin').mkdir()
        shutil.copy2(ROOT / 'bin/bs', self.project / 'bin/bs')
        shutil.copy2(ROOT / 'scripts/install-bs.sh', self.project / 'scripts/install-bs.sh')
        (self.root / 'bin/bs').symlink_to(self.project / 'bin/bs')
        self.environment['BS_INSTALL_DIR'] = str(self.root / 'bin')
        return target

    def test_settings_production_recovery(self):
        self.settings_recovery(initialized=False)

    def test_starship_bundle_recovery(self):
        for key in list(self.environment):
            if key in ('ZDOTDIR', 'FPATH', 'STARSHIP_CONFIG') or key.startswith(('DYLD_', 'LD_')):
                del self.environment[key]
        rc, _, resources, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen)
            return
        with tempfile.TemporaryDirectory(prefix='mb-star-', dir='/private/tmp') as directory:
            self.starship_bundle_fixture(rc, resources, Path(directory))

    def integration_prefix(self, prefix):
        for subdir in ('bin', 'Cellar', 'Library/Homebrew'):
            (prefix / subdir).mkdir(mode=0o700, parents=True)
        launcher = prefix / 'bin/brew'
        launcher.write_bytes(b'#!/bin/bash\nexit 99\n')
        launcher.chmod(0o700)
        # Substitute only fixture enrollment and the shared sticky /private/tmp ancestor.
        # Formula identity, receipt, Mach-O, signature and publication use production checks.
        with (self.project / 'modules/shell/providers.py').open('a') as stream:
            stream.write(f"\ndef _prefixes(evidence): return [Path({str(prefix)!r})]\n"
                         "_fixture_stamp = _stamp\ndef _stamp(path, evidence, **options):\n"
                         "    if path == Path('/private/tmp'): return path.lstat()\n"
                         "    return _fixture_stamp(path, evidence, **options)\n")

    def integration_keg(self, prefix, name):
        version = '1' if name == 'starship' else '1.0.0'
        keg = prefix / 'Cellar' / name / version / 'bin'
        keg.mkdir(parents=True)
        shutil.copyfile('/usr/bin/true', keg / name)
        (keg / name).chmod(0o755)
        receipt = dict(source=dict(tap='homebrew/core', versions=dict(stable=version)), arch=os.uname().machine, poured_from_bottle=True)
        (keg.parent / 'INSTALL_RECEIPT.json').write_text(json.dumps(receipt))
        link = prefix / 'bin' / name
        link.symlink_to(f'../Cellar/{name}/{version}/bin/{name}')
        return keg, link

    def starship_bundle_fixture(self, rc, resources, prefix):
        self.integration_prefix(prefix)
        keg, link = self.integration_keg(prefix, 'starship')
        (rc.parent / '.zshenv').write_bytes(b'')
        retained = (b"setopt AUTO_CD\nautoload -Uz compinit\ncompinit -D\n"
                    b'export EDITOR=nvim\nexport STARSHIP_CONFIG="$HOME/.config/starship/work.toml"\n')
        alias = b"alias listing='ls -la'\n"
        rc.write_bytes(retained + f'eval "$({link} init zsh)"\n'.encode() + alias)
        relative = '.config/starship/work.toml'
        config = self.home / relative
        config.parent.mkdir(parents=True)
        raw = (b'format = "$directory$nodejs$character"\n[character]\nsuccess_symbol = "[>](green)"\n'
               b"[nodejs]\nformat = '\\[[$symbol($version)]($style)\\]'\n[os.symbols]\nMacos = 'M'\n")
        config.write_bytes(raw)
        config.chmod(0o600)
        def data(reply):
            result, events = reply
            self.assertEqual(result.returncode, 0, events[-2:])
            return events[-2]['data']
        flags = dict(shell_environment=True, shell_settings=True, shell_completion=True, starship=True)
        def inventory():
            return next(row['items'] for row in data(self.invoke_capture(extra=flags))['inventory'] if row['domain'] == 'shell-zsh')
        rows = inventory()
        activation, = [r['item_id'] for r in rows if r['item_id'].startswith('shell-starship-init:')]
        file_id, = [r['item_id'] for r in rows if r['item_id'].startswith('shell-starship-config:')]
        ids = sorted(r['item_id'] for r in rows)
        self.assertEqual(len(ids), 7, rows)
        self.assertNotIn('work.toml', json.dumps(rows))
        flags['shell_plaintext_ids'] = [r['item_id'] for r in rows if r.get('environment')]
        selection = dict(categories=[], items={'shell-zsh': ids})
        self.environment['CAPTURE_ITEM'] = 'starship'
        capture = dict(categories=['homebrew-packages'], items=selection['items'], secure_identities=[])
        archive = self.root / 'prompt.mbt'
        ready = data(self.invoke_capture(selection=capture, extra=flags))
        execute = dict(flags, destination=str(archive), expected_prepared_capture_id=ready['prepared_capture_id'])
        refused, _ = self.invoke_capture('capture_execute', capture, execute)
        self.assertNotEqual(refused.returncode, 0)
        self.assertFalse(archive.exists())
        saved = data(self.invoke_capture('capture_execute', capture, dict(execute, starship_activation_ids=[activation])))
        self.assertEqual(saved['bundle']['required_features'], {'shell-state': 5, 'starship': 1})
        expected_startup = rc.read_bytes()
        target = self.environment_target(resources)
        def preview(selected=selection):
            return data(self.function_core('restore_prepare', archive, selection=selected))
        def restore(plan, consent):
            return self.function_core('restore_execute', archive, selection=selection,
                prepared=plan['prepared_plan_id'], activations=consent)
        target_file = target / relative
        target_rc = target / '.zshrc'
        (target / '.zshenv').write_bytes(b'')
        target_rc.write_bytes(retained + alias)
        plan = preview()
        self.assertEqual({r['item_id'] for r in plan['plan'] if r['disposition'] == 'planned'}, {activation, file_id}, plan['plan'])
        self.assertEqual({r['item_id'] for r in plan['plan'] if r['disposition'] == 'satisfied'}, set(ids) - {activation, file_id})
        self.assertEqual(plan['starship_activation_ids'], [activation])
        self.assertNotEqual(restore(plan, [])[0].returncode, 0)
        self.assertEqual(target_rc.read_bytes(), retained + alias)
        self.assertFalse(target_file.exists())
        (keg.parent).rename(keg.parent.with_name('2'))
        link.unlink()
        link.symlink_to('../Cellar/starship/2/bin/starship')
        self.assertNotEqual(restore(plan, [activation])[0].returncode, 0)
        self.assertEqual(target_rc.read_bytes(), retained + alias)
        plan = preview()
        data(restore(plan, [activation]))
        self.assertEqual(target_file.read_bytes(), raw)
        self.assertEqual(target_file.stat().st_mode & 0o777, 0o600)
        self.assertIn(f'eval "$(PATH={link.parent} {link} init zsh)"'.encode(), target_rc.read_bytes())
        self.assertFalse(preview()['has_executable_changes'])
        checks = data(self.function_core('environment_compare', archive))['comparison_records']
        self.assertEqual({r['item_id'] for r in checks if r['domain'] == 'shell-zsh' and r['comparison_kind'] == 'matching'}, set(ids))
        # Verify the original declaration and the saved portable configuration separately.
        target_rc.write_bytes(expected_startup)
        self.assertFalse(preview()['has_executable_changes'])
        without_activation = dict(categories=[], items={'shell-zsh': sorted(set(ids) - {activation})})
        narrowed = preview(without_activation)
        self.assertEqual({r['item_id'] for r in narrowed['plan'] if r['disposition'] == 'satisfied'}, set(ids) - {activation})
        self.assertFalse(narrowed['has_executable_changes'])
        target_file.write_bytes(b'add_newline = true\n')
        conflict = preview()
        self.assertIn(file_id, {r['item_id'] for r in conflict['plan'] if r['disposition'] == 'conflict'})
        self.assertEqual(target_file.read_bytes(), b'add_newline = true\n')
        # A second disposable target has neither the package nor the config directory.
        # The existing Homebrew adapter invokes only this fixture's brew on PATH.
        clean = self.root / 'clean-home'
        clean.mkdir(mode=0o700)
        self.environment['HOME'] = str(clean)
        self.home = clean
        staged_keg = prefix / 'staged'
        (prefix / 'Cellar/starship').rename(staged_keg)
        link.unlink()
        brew = self.root / 'bin/brew'
        original_brew = brew.read_text()
        brew.write_text(original_brew.replace('case "$*" in', f'''
case "$*" in
 "list --formula"|"list --formula --full-name"|"list --formula --installed-on-request")
    [[ ! -x "{link}" ]] || echo starship
    exit 0 ;;
 "info --json=v2 --formula starship")
    echo '{{"formulae":[{{"full_name":"starship","dependencies":[]}}]}}'
    exit 0 ;;
 "install starship")
    [[ ! -e "{clean}/.zshrc" && ! -e "{clean}/{relative}" ]] || exit 81
    mv "{staged_keg}" "{prefix}/Cellar/starship" && ln -s ../Cellar/starship/2/bin/starship "{link}"
    exit $? ;;
esac
case "$*" in'''))
        variable, = [r['item_id'] for r in rows if r['label'].startswith('STARSHIP_CONFIG')]
        joint = dict(categories=['homebrew-packages'], items={'shell-zsh': [activation, file_id, variable]})
        pending = preview(joint)
        self.assertEqual({r['item_id'] for r in pending['plan'] if r['disposition'] == 'planned'},
                         {'starship', activation, file_id, variable}, pending['plan'])
        self.assertEqual(pending['starship_activation_ids'], [activation])
        data(self.function_core('restore_execute', archive, selection=joint, prepared=pending['prepared_plan_id'],
                                activations=[activation]))
        self.assertEqual((clean / relative).read_bytes(), raw)
        self.assertTrue(link.exists())
        self.assertFalse(preview(joint)['has_executable_changes'])

    def test_fzf_zoxide_bundle_recovery(self):
        rc, _, resources, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen)
            return
        with tempfile.TemporaryDirectory(prefix='mb-integrations-', dir='/private/tmp') as directory:
            self.mixed_integrations(rc, resources, Path(directory))

    def mixed_integrations(self, rc, resources, prefix):
        self.integration_prefix(prefix)
        for entry in ('sbin', 'share/man', 'share/info', 'completions/zsh', 'share/zsh/site-functions'):
            (prefix / entry).mkdir(parents=True)
        (prefix / 'completions/zsh/_brew').write_bytes(b'#compdef brew\nreturn 0\n')
        (prefix / 'share/zsh/site-functions/_brew').symlink_to('../../../completions/zsh/_brew')
        profile = (bundle.shell_state_contract().environment.brew_environment_block(str(prefix)) + '\n').encode()
        (self.home / '.zprofile').write_bytes(profile)
        for name in ('fzf', 'zoxide', 'starship'):
            self.integration_keg(prefix, name)
        for key in list(self.environment):
            if key in ('ZDOTDIR', 'FPATH', 'STARSHIP_CONFIG') or key.startswith(('FZF_', '_ZO_', 'LD_', 'DYLD_')):
                self.environment.pop(key)
        (self.home / '.zshenv').write_bytes(b'')
        settings = (b'autoload -Uz compinit\ncompinit -D\n'
                    b'export FZF_DEFAULT_OPTS="--height=40% --reverse --bind=ctrl-j:down"\n')
        path = f'export PATH="{prefix}/bin:$PATH"\n'.encode()
        starship = b'eval "$(starship init zsh)"\n'
        declarations = b'source <(fzf --zsh)\neval "$(zoxide init zsh --cmd j --hook pwd)"\n'
        tail = b'export PATH="/usr/bin:$PATH"\n'
        rc.write_bytes(settings + path + starship + declarations + tail)
        def data(reply):
            result, events = reply
            self.assertEqual(result.returncode, 0, events[-2:])
            return events[-2]['data']
        flags = dict(shell_environment=True, shell_settings=True, shell_completion=True, homebrew_environment=True, starship=True, shell_integrations=True)
        self.environment['CAPTURE_ITEM'] = 'fzf\nzoxide'
        inventory = data(self.invoke_capture(extra=flags))['inventory']
        rows = next(group['items'] for group in inventory if group['domain'] == 'shell-zsh')
        ids = sorted(row['item_id'] for row in rows)
        activation = [i for i in ids if i.split(':')[0].endswith('-init')]
        self.assertEqual({i.split(':')[0] for i in ids}, {'shell-setting', 'shell-variable', 'shell-path-operation',
            'shell-starship-init', 'shell-fzf-init', 'shell-zoxide-init', 'shell-initializer'}, rows)
        selection = dict(categories=[], items={'shell-zsh': ids})
        capture = dict(selection, categories=['homebrew-packages'], secure_identities=[])
        def offered(source):
            rc.write_bytes(source)
            inventory = data(self.invoke_capture(extra=flags))['inventory']
            rows = next(g['items'] for g in inventory if g['domain'] == 'shell-zsh')
            return [r['item_id'].split(':')[0] for r in rows]

        providers = {'shell-starship-init', 'shell-fzf-init', 'shell-zoxide-init'}
        comp = self.home / '.zsh/completions'
        comp.mkdir(parents=True, mode=0o700)
        (comp / '_fixture').write_bytes(b'#compdef fixture\nreturn 0\n')
        style = b"zstyle ':completion:*' menu select\n"
        styled = offered(b'fpath+=(~/.zsh/completions)\n' + settings + path + starship + declarations + style + tail)
        self.assertEqual(providers.intersection(styled), providers)
        self.assertEqual(styled.count('shell-setting'), 2, styled)
        closed_path = f'export PATH="{prefix}/bin:/usr/bin:/bin:/usr/sbin:/sbin"\n'.encode()
        mixed = settings + closed_path + starship + declarations
        for missing in ('zoxide', 'fzf'):
            binary = prefix / 'bin' / missing
            link = binary.readlink()
            binary.unlink()
            try:
                # An absent generator on the complete search path has no hook effects.
                offered_ids = offered(mixed)
                self.assertEqual(providers.intersection(offered_ids), providers - {'shell-' + missing + '-init'}, offered_ids)
                self.assertIn('shell-path-operation', offered_ids)
            finally:
                binary.symlink_to(link)
        collision = offered(mixed + b'alias ji=pwd\n')
        self.assertEqual(providers.intersection(collision), providers - {'shell-zoxide-init'}, collision)
        collision = offered(mixed.replace(b'--cmd j ', b'--cmd ls '))
        self.assertEqual(providers.intersection(collision), providers - {'shell-zoxide-init'}, collision)
        helper_collision = offered(mixed.replace(b'--cmd j ', b'--cmd mktemp '))
        self.assertFalse({'shell-fzf-init', 'shell-zoxide-init'}.intersection(helper_collision), helper_collision)
        for ambiguous in (path + starship + declarations + settings, mixed + b'eval "$CUSTOM_HOOK"\n'):
            self.assertFalse({'shell-fzf-init', 'shell-zoxide-init'}.intersection(offered(ambiguous)))
        rc.write_bytes(settings + path + starship + declarations + tail)
        flags['shell_plaintext_ids'] = ids
        ready = data(self.invoke_capture(selection=capture, extra=flags))
        archive = self.root / 'integrations.mbt'
        saved = data(self.invoke_capture('capture_execute', capture, dict(flags, destination=str(archive),
            expected_prepared_capture_id=ready['prepared_capture_id'], starship_activation_ids=activation)))
        self.assertEqual(saved['bundle']['required_features'], {'shell-state': 6, 'shell-integrations': 1, 'starship': 1, 'homebrew-environment': 1})
        # A mixed group can prove its original positions even with no surviving
        # placement anchor. Retain the unrelated variable bytes as the witness.
        functions = bundle.shell_functions_contract()
        snapshot = bundle.typed_shell(bundle.validate_archive(archive))
        source = next(s for s in snapshot._value['sources'] if s['path'] == '.zshrc')
        missing = [r for r in snapshot._value['items'] if r['source'] == source['id'] and r['kind'] != 'variable']
        remaining = settings.split(b'compinit -D\n')[1]
        offsets = functions.saved_declaration_offsets(remaining, missing, snapshot, source)
        self.assertEqual(set(offsets), {r['id'] for r in missing})
        self.assertFalse(functions.saved_declaration_offsets(remaining + b' ', missing, snapshot, source))
        path_ids = [i for i in ids if i.startswith('shell-path-operation:')]
        only_paths = dict(categories=[], items={'shell-zsh': path_ids})
        narrow_capture = dict(only_paths, secure_identities=[])
        narrow_flags = dict(flags, shell_plaintext_ids=path_ids)
        narrow_ready = data(self.invoke_capture(selection=narrow_capture, extra=narrow_flags))
        narrow_archive = self.root / 'paths.mbt'
        narrow_bundle = data(self.invoke_capture('capture_execute', narrow_capture, dict(narrow_flags,
            destination=str(narrow_archive), expected_prepared_capture_id=narrow_ready['prepared_capture_id'])))['bundle']
        self.assertEqual(narrow_bundle['required_features'], {'shell-state': 6, 'shell-integration-placement': 1})
        narrow_state = bundle.typed_shell(bundle.validate_archive(narrow_archive))
        self.assertEqual({r['id'] for r in narrow_state._value['items']}, set(path_ids))
        self.assertNotIn(b'--cmd j', narrow_state._payloads[bundle.shell_state_contract().DEFINITIONS])
        target = self.environment_target(resources)
        (target / '.zshenv').write_bytes(b'')
        (target / '.zprofile').write_bytes(profile)
        startup = target / '.zshrc'
        startup.write_bytes(settings + path + starship + tail)
        def preview():
            return data(self.function_core('restore_prepare', archive, selection=selection))
        def restore(plan):
            return self.function_core('restore_execute', archive, selection=selection, prepared=plan['prepared_plan_id'],
                                      activations=plan['starship_activation_ids'])
        def paths_match():
            for source in (archive, narrow_archive):
                scoped = data(self.function_core('restore_prepare', source, selection=only_paths))
                self.assertEqual({r['item_id'] for r in scoped['plan'] if r['disposition'] == 'satisfied'}, set(path_ids), scoped['plan'])
                self.assertFalse(scoped['has_executable_changes'])
            check = data(self.function_core('environment_compare', narrow_archive))['comparison_records']
            self.assertEqual({r['item_id'] for r in check if r['domain'] == 'shell-zsh' and r['comparison_kind'] == 'matching'}, set(path_ids))
        startup.write_bytes(settings + path + starship + declarations + tail)
        complete = preview()
        self.assertEqual({r['item_id'] for r in complete['plan'] if r['disposition'] == 'satisfied'}, set(ids))
        self.assertFalse(complete['has_executable_changes'])
        paths_match()
        startup.write_bytes(settings + path + starship + tail)
        # A real Starship TOML appears in target inventory alongside the startup
        # declarations. A PATH-only Preview must not use that file as an anchor.
        config = target / '.config/starship.toml'
        config.parent.mkdir(exist_ok=True)
        config.write_bytes(b'add_newline = false\n')
        config.chmod(0o600)
        first_path = next(r['id'] for r in snapshot._value['items'] if r['kind'] == 'path-operation'
                          and functions.content(snapshot, r) == path.rstrip(b'\n'))
        single_path = dict(categories=[], items={'shell-zsh': [first_path]})
        scoped = data(self.function_core('restore_prepare', archive, selection=single_path))
        self.assertFalse(scoped['has_executable_changes'])
        self.assertEqual([(r['item_id'], r['disposition']) for r in scoped['plan']
                          if r['domain'] == 'shell-zsh' and r['item_id'] == first_path], [(first_path, 'satisfied')])
        paths_match()
        config.unlink()
        plan = preview()
        wanted = {i for i in activation if not i.startswith('shell-starship')}
        self.assertEqual(set(plan.get('starship_activation_ids', [])), wanted, plan['plan'])
        self.assertEqual({r['item_id'] for r in plan['plan'] if r['disposition'] == 'satisfied'}, set(ids) - wanted)
        denied, events = self.function_core('restore_execute', archive, selection=selection,
            prepared=plan['prepared_plan_id'], activations=activation)
        self.assertNotEqual(denied.returncode, 0)
        self.assertIn('starship_consent_required', [e.get('data', {}).get('code') for e in events])
        self.assertEqual(startup.read_bytes(), settings + path + starship + tail)
        binary = prefix / 'bin/fzf'
        binary.unlink()
        self.assertNotEqual(restore(plan)[0].returncode, 0)
        self.assertEqual(startup.read_bytes(), settings + path + starship + tail)
        binary.symlink_to('../Cellar/fzf/1.0.0/bin/fzf')
        data(restore(preview()))
        self.assertFalse(preview()['has_executable_changes'])
        check = data(self.function_core('environment_compare', archive))['comparison_records']
        self.assertEqual({r['item_id'] for r in check if r['domain'] == 'shell-zsh' and r['comparison_kind'] == 'matching'}, set(ids))
        self.assertTrue(startup.read_bytes().startswith(settings + path + starship))

        canonical = declarations.replace(b'(fzf ', b'(' + str(prefix / 'bin/fzf').encode() + b' ').replace(
            b'(zoxide ', b'(' + str(prefix / 'bin/zoxide').encode() + b' ')
        expected = settings + path + starship + canonical + tail
        self.assertEqual(startup.read_bytes(), expected)
        paths_match()
        for sequence in (('fzf', 'zoxide'), ('zoxide', 'fzf')):
            startup.write_bytes(settings + path + starship + tail)
            for index, name in enumerate(sequence):
                single = next(i for i in ids if i.startswith('shell-' + name + '-init:'))
                chosen = dict(categories=[], items={'shell-zsh': [single]})
                narrowed = data(self.function_core('restore_prepare', archive, selection=chosen))
                self.assertEqual(narrowed.get('starship_activation_ids'), [single], narrowed['plan'])
                data(self.function_core('restore_execute', archive, selection=chosen, prepared=narrowed['prepared_plan_id'],
                                        activations=[single]))
                wanted_lines = [line for line in canonical.splitlines(keepends=True)
                                if any(str(prefix / 'bin' / tool).encode() in line for tool in sequence[:index + 1])]
                self.assertEqual(startup.read_bytes(), settings + path + starship + b''.join(wanted_lines) + tail)
            noop = preview()
            self.assertFalse(noop['has_executable_changes'])
            self.assertFalse(noop.get('starship_activation_ids'))
            before = startup.stat()
            result, events = self.function_core('restore_execute', archive, selection=selection, prepared=noop['prepared_plan_id'])
            if result.returncode:
                self.assertIn('no_executable_work', [e.get('data', {}).get('code') for e in events], events[-2:])
            after = startup.stat()
            self.assertEqual((before.st_ino, before.st_mtime_ns, before.st_ctime_ns),
                             (after.st_ino, after.st_mtime_ns, after.st_ctime_ns))
            self.assertEqual(startup.read_bytes(), expected)
            check = data(self.function_core('environment_compare', archive))['comparison_records']
            self.assertEqual({r['item_id'] for r in check if r['domain'] == 'shell-zsh' and r['comparison_kind'] == 'matching'}, set(ids))
        startup.write_bytes((settings + path + starship + tail).replace(b'autoload -Uz compinit\ncompinit -D\n', b''))
        only_zoxide = next(i for i in ids if i.startswith('shell-zoxide-init:'))
        single_selection = dict(categories=[], items={'shell-zsh': [only_zoxide]})
        incomplete = data(self.function_core('restore_prepare', archive, selection=single_selection))
        self.assertIn(only_zoxide, {r['item_id'] for r in incomplete['plan'] if r['disposition'] == 'blocked'})
        changed = settings + path + starship + canonical.splitlines(keepends=True)[0] + b'# changed surroundings\n' + tail
        startup.write_bytes(changed)
        ambiguous = data(self.function_core('restore_prepare', archive, selection=single_selection))
        self.assertFalse(ambiguous['has_executable_changes'], ambiguous['plan'])
        self.assertEqual(startup.read_bytes(), changed)
        for bad in (b'alias j=pwd', b'ji() { :; }', b'export _ZO_FZF_OPTS="--preview=ls"'):
            startup.write_bytes(bad + b'\n' + settings + path + starship + tail)
            blocked = preview()
            self.assertFalse(any(r['item_id'].startswith('shell-zoxide-init:') and r['disposition'] == 'planned'
                                 for r in blocked['plan']), blocked['plan'])
        clean = self.root / 'clean-integrations'
        clean.mkdir(mode=0o700)
        self.environment['HOME'] = str(clean)
        self.home = clean
        completion = prefix / 'Cellar/zoxide/1.0.0/share/zsh/site-functions/_zoxide'
        completion.parent.mkdir(parents=True)
        completion.write_bytes(b'#compdef zoxide\nreturn 0\n')
        for name in ('fzf', 'zoxide'):
            (prefix / 'bin' / name).unlink()
            (prefix / 'Cellar' / name).rename(prefix / ('pending-' + name))
        brew = self.root / 'bin/brew'
        original = brew.read_text()
        brew.write_text(original.replace('case "$*" in', f'''
case "$*" in
 "list --formula"|"list --formula --full-name"|"list --formula --installed-on-request")
    for n in fzf zoxide; do [[ ! -x "{prefix}/bin/$n" ]] || echo "$n"; done
    exit 0 ;;
 "info --json=v2 --formula fzf"|"info --json=v2 --formula zoxide")
    printf '{{"formulae":[{{"full_name":"%s","dependencies":[]}}]}}' "$4"; exit 0 ;;
 "install fzf"|"install zoxide")
    [[ ! -e "{clean}/.zshrc" ]] || exit 81
    mv "{prefix}/pending-$2" "{prefix}/Cellar/$2" && ln -s "../Cellar/$2/1.0.0/bin/$2" "{prefix}/bin/$2"
    [[ -x "{prefix}/bin/$2" ]] || exit 82
    if [[ "$2" == zoxide ]]; then
        ln -s "../../../Cellar/zoxide/1.0.0/share/zsh/site-functions/_zoxide" "{prefix}/share/zsh/site-functions/_zoxide" || exit 83
    fi
    exit 0 ;;
esac
case "$*" in'''))
        joint = dict(selection, categories=['homebrew-packages'])
        pending = data(self.function_core('restore_prepare', archive, selection=joint))
        self.assertEqual({r['item_id'] for r in pending['plan'] if r['disposition'] == 'planned'},
                         set(ids) | {'fzf', 'zoxide'}, pending['plan'])
        data(self.function_core('restore_execute', archive, selection=joint, prepared=pending['prepared_plan_id'],
                                activations=pending['starship_activation_ids']))
        self.assertFalse(data(self.function_core('restore_prepare', archive, selection=joint))['has_executable_changes'])

    def test_homebrew_declarative_environment(self):
        rc, _, resources, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen)
            return
        temporary = tempfile.TemporaryDirectory(prefix='mb-brew-', dir='/private/tmp')
        self.addCleanup(temporary.cleanup)
        prefix = Path(temporary.name) / 'from'
        enrollment = self.root / 'fixture-homebrew-prefix'
        enrollment.write_text(str(prefix))
        for name in ('bin', 'sbin', 'Cellar', 'share/man', 'share/info', 'share/zsh/site-functions',
                     'completions/zsh', 'Library/Homebrew/cmd'):
            (prefix / name).mkdir(parents=True, exist_ok=True)
        launcher = prefix / 'bin/brew'
        # Under no circumstances can a successful test depend on calling this program.
        sentinel = prefix.parent / 'provider-executed'
        launcher.write_text(f'#!/bin/bash\ntouch "{sentinel}"\nexit 99\n'); launcher.chmod(0o700)
        dispatch = prefix / 'Library/Homebrew/brew.sh'
        dispatch.write_text('# synthetic version 8.1\n')
        (prefix / 'Library/Homebrew/cmd/shellenv.sh').write_text('# inert fixture\n')
        completion = prefix / 'completions/zsh/_brew'
        completion.write_text('#compdef brew\nreturn 0\n')
        (prefix / 'share/zsh/site-functions/_brew').symlink_to('../../../completions/zsh/_brew')
        # Inject only enrollment and the fixture's root-owned sticky ancestor in
        # the copied Core. Every descendant goes through the production reader.
        provider = self.project / 'modules/shell/providers.py'
        with provider.open('a') as stream:
            stream.write(f'\ndef _prefixes(evidence): return [Path(Path({str(enrollment)!r}).read_text())]\n'
                         '_actual_stamp = _stamp\ndef _stamp(path, evidence, **options):\n'
                         '    if path == Path("/private/tmp"): return path.lstat()\n'
                         '    return _actual_stamp(path, evidence, **options)\n')
        (rc.parent / '.zshenv').write_bytes(b'')
        source = f'eval "$({launcher} shellenv zsh)"\n'.encode()
        (rc.parent / '.zprofile').write_bytes(source)
        rc.write_bytes(b"setopt AUTO_CD\nautoload -Uz compinit\ncompinit -D\nzstyle ':completion:*' menu select\nalias listing='ls -la'\nexport PATH=\"$HOME/.local/bin:$PATH\"\n")
        flags = dict(shell_environment=True, shell_settings=True, shell_completion=True, homebrew_environment=True)
        def data(response):
            result, events = response
            self.assertEqual(result.returncode, 0, events[-2:])
            return events[-2]['data']
        rows = next(r['items'] for r in data(self.invoke_capture(extra=flags))['inventory'] if r['domain'] == 'shell-zsh')
        self.assertEqual(len(rows), 6, rows)
        self.assertEqual(sum(r.get('environment', {}).get('homebrew_environment', False) for r in rows), 1)
        ids = sorted(r['item_id'] for r in rows)
        selection = dict(categories=[], items={'shell-zsh': ids})
        capture = dict(selection, secure_identities=[])
        flags['shell_plaintext_ids'] = [r['item_id'] for r in rows if r.get('environment')]
        archive = self.root / 'homebrew-env.mbt'
        ready = data(self.invoke_capture(selection=capture, extra=flags))
        saved = data(self.invoke_capture('capture_execute', capture, dict(flags, destination=str(archive),
            expected_prepared_capture_id=ready['prepared_capture_id'])))
        self.assertEqual(saved['bundle']['required_features'], {'shell-state': 4, 'homebrew-environment': 1})
        target = self.environment_target(resources)
        def prepare():
            return data(self.function_core('restore_prepare', archive, selection=selection))
        def execute(plan):
            return self.function_core('restore_execute', archive, selection=selection, prepared=plan['prepared_plan_id'])
        # Compare the captured source form with its PATH consumer in place.
        # Even an enrolled launcher is never executed by these read-only operations.
        profile = target / '.zprofile'
        profile.write_bytes(source)
        (target / '.zshenv').write_bytes(b'')
        (target / '.zshrc').write_bytes(rc.read_bytes())
        original = prepare()
        self.assertFalse(original['has_executable_changes'])
        self.assertEqual({r['item_id'] for r in original['plan'] if r['disposition'] == 'satisfied'}, set(ids), original['plan'])
        records = data(self.function_core('environment_compare', archive))['comparison_records']
        self.assertEqual({r['item_id'] for r in records if r['comparison_kind'] == 'matching'}, set(ids))
        self.assertEqual(profile.read_bytes(), source)
        (prefix / 'sbin').rmdir()
        unqualified = data(self.function_core('environment_compare', archive))['comparison_records']
        pair = [r['comparison_kind'] for r in unqualified if r['item_id'].startswith(('shell-initializer:', 'shell-path-operation:'))]
        self.assertEqual(pair, ['unverified', 'unverified'])
        self.assertEqual(profile.read_bytes(), source)
        (prefix / 'sbin').mkdir()
        # A different invocation of the same family has not satisfied the
        # archived declaration; the downstream PATH still requires this binding.
        profile.write_bytes(source.replace(b'shellenv zsh', b'shellenv'))
        conflict = prepare()
        pair = {r['item_id']: r['disposition'] for r in conflict['plan']}
        for item in rows:
            if item['item_id'].startswith('shell-initializer:'):
                self.assertEqual(pair[item['item_id']], 'conflict')
            elif item['item_id'].startswith('shell-path-operation:'):
                self.assertEqual(pair[item['item_id']], 'blocked')
        (target / '.zshrc').unlink()
        (target / '.zshenv').unlink()
        # The target independently enrolls a different prefix and changes its implementation.
        prefix = prefix.rename(prefix.with_name('to'))
        enrollment.write_text(str(prefix))
        launcher = prefix / 'bin/brew'
        dispatch = prefix / 'Library/Homebrew/brew.sh'
        completion = prefix / 'completions/zsh/_brew'
        launcher.write_text(f'#!/bin/sh\n# future 99.999\ntouch "{sentinel}"\nexit 99\n')
        dispatch.rename(dispatch.with_name('dispatcher.rb'))
        (prefix / 'Library/Homebrew/cmd/shellenv.sh').unlink()
        existing = f'eval "$({launcher} shellenv zsh)"\n'.encode()
        profile.write_bytes(existing)
        original = prepare()
        brew_id = next(r['item_id'] for r in rows if r.get('environment', {}).get('homebrew_environment'))
        self.assertFalse(any(r['item_id'] == brew_id and r['disposition'] in ('planned', 'satisfied') for r in original['plan']))
        self.assertEqual(profile.read_bytes(), existing)
        profile.unlink()
        ready = prepare()
        self.assertEqual({r['item_id'] for r in ready['plan'] if r['disposition'] == 'planned'}, set(ids), ready['plan'])
        completion.write_text('#compdef brew\n# new safe target data\n')
        self.assertNotEqual(execute(ready)[0].returncode, 0)
        self.assertFalse(profile.exists())
        (prefix / 'sbin').rmdir()
        missing = prepare()
        self.assertFalse(any(r['item_id'] == brew_id and r['disposition'] in ('planned', 'satisfied') for r in missing['plan']))
        (prefix / 'sbin').mkdir()
        facts = data(execute(prepare()))['verification']['details']['verification_records']
        self.assertEqual({r['item_id'] for r in facts if r['conformity'] == 'verified'}, set(ids))
        self.assertNotIn(b'eval', profile.read_bytes())
        self.assertNotIn(b'$(', profile.read_bytes())
        records = data(self.function_core('environment_compare', archive))['comparison_records']
        self.assertEqual({r['item_id'] for r in records if r['comparison_kind'] == 'matching'}, set(ids))
        self.assertFalse(prepare()['has_executable_changes'])
        # Only the generated disposable profile runs, twice, in a clean system Zsh.
        activation = subprocess.run(['/bin/zsh', '-df', '-c',
            'source "$HOME/.zprofile"; before="$PATH|$FPATH|$MANPATH|$INFOPATH"; '
            'source "$HOME/.zprofile"; [[ "$before" == "$PATH|$FPATH|$MANPATH|$INFOPATH" && '
            '$path[1] == "$1/bin" && $path[2] == "$1/sbin" && $fpath[1] == "$1/share/zsh/site-functions" && '
            '$HOMEBREW_PREFIX == "$1" && $HOMEBREW_CELLAR == "$1/Cellar" && $HOMEBREW_REPOSITORY == "$1" && '
            '$MANPATH == "$1/share/man:" && $INFOPATH == "$1/share/info:original" ]]',
            'qa', str(prefix)], cwd=target, env=dict(HOME=str(target), ZDOTDIR=str(target), PATH='/usr/bin:/bin', INFOPATH='original'),
            capture_output=True, timeout=10)
        self.assertEqual(activation.returncode, 0, activation.stderr)
        primed = subprocess.run(['/bin/zsh', '-df', '-c',
            'original=$FPATH; source "$HOME/.zprofile"; [[ $FPATH == "$original" && '
            '$HOMEBREW_PREFIX == prior && $MANPATH == man && $INFOPATH == info && -z ${HOMEBREW_CELLAR+x} ]]'],
            cwd=target, env=dict(HOME=str(target), ZDOTDIR=str(target), PATH=f'{prefix}/bin:{prefix}/sbin:/usr/bin:/bin',
                                 HOMEBREW_PREFIX='prior', MANPATH='man', INFOPATH='info'), capture_output=True, timeout=10)
        self.assertEqual(primed.returncode, 0, primed.stderr)
        # A live canonical predecessor can account only for its own statement.
        # Retained extra startup code must still qualify the placement.
        profile.write_bytes(profile.read_bytes() + b'eval "$(unqualified init)"\n')
        (target / '.zshrc').unlink()
        changed = prepare()
        self.assertFalse(any(r['item_id'].startswith('shell-setting:') and r['disposition'] == 'planned'
                             for r in changed['plan']))
        self.assertFalse(sentinel.exists())

    def test_completion_directory_evidence_does_not_grant_v5_file_transfer(self):
        self.fixture(shell=True)
        relative = '.zsh/completions/_fixture'
        function = self.home / relative
        function.parent.mkdir(parents=True, mode=0o700)
        body = b'#compdef fixture\nreturn 0\n'
        function.write_bytes(body)
        function.chmod(0o600)
        (self.home / '.zshrc').write_text(
            'fpath=(~/.zsh/completions $fpath)\nautoload -Uz compinit\ncompinit -D\n')
        recovery = bundle.shell_contract().recovery_contract()
        digest, _ = recovery.sources.completion_inventory(str(self.home), '~/.zsh/completions')
        expected = {'_fixture': hashlib.sha256(body).hexdigest()}
        self.assertEqual(digest, hashlib.sha256(json.dumps(expected, sort_keys=True).encode()).hexdigest())
        response, events = self.invoke_capture('capture_script_inspect', extra={
            'scripts': {}, 'shell_script_policy': 'opaque-file-v5', 'shell_script_paths': [str(function)]})
        self.assertEqual(response.returncode, 0, events[-2:])
        result, = events[-2]['data']['scripts']
        self.assertEqual((result['id'], result['status'], result['reason']),
                         (recovery.script_id(relative), 'unsupported', 'script_format_unsupported'))
        # Historical Bundle decoding enforces the same boundary as inspection.
        payload = dict(path=relative, text=body.decode(), sha256=hashlib.sha256(body).hexdigest(),
                       mode=0o600, managed=False, quarantine=None)
        with self.assertRaisesRegex(recovery.base.Invalid, '^invalid_recovery$'):
            recovery.validated(dict(recovery.empty_capture(), version=5, scripts=[payload]))

    def test_native_completion_recovery(self):
        rc, _, resources, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen)
            return
        rc.parent.joinpath('.zshenv').write_bytes(b'')
        base = b"export EDITOR=vi\nsetopt AUTO_CD\n"
        alias = b"alias listing='ls -la'\n"
        setup = b'fpath=("$HOME/.zsh/completions" $fpath)\nautoload -Uz compinit\ncompinit -D\n'
        style = b"zstyle ':completion:*' menu select\n"
        rc.write_bytes(base + setup + style + alias)
        function = Path('.zsh/completions/_fixture')
        body = b'#compdef fixture\n_arguments "1:fixture:(one two)"\n'
        def install(home):
            (home / function.parent).mkdir(mode=0o700, parents=True)
            (home / function).write_bytes(body)
        install(rc.parent)
        def data(response):
            result, events = response
            self.assertEqual(result.returncode, 0, events[-2:])
            return events[-2]['data']
        options = dict(shell_environment=True, shell_settings=True, shell_completion=True)
        def inventory():
            return next(r for r in data(self.invoke_capture(extra=options))['inventory'] if r['domain'] == 'shell-zsh')['items']
        rc.write_bytes(setup.replace(b'compinit -D', b'compinit -u') + style)
        rejected = data(self.invoke_capture(extra=options))
        self.assertIn('unqualified_completion', rejected['shell_environment']['exclusions'])
        self.assertFalse(any(r.get('environment', {}).get('setting_group') == 'completion'
                             for area in rejected['inventory'] for r in area['items']))
        rc.write_bytes(base + setup + style + alias)
        rows = inventory()
        self.assertCountEqual([r.get('environment', {}).get('setting_group') for r in rows],
                              [None, None, 'options', 'completion', 'completion'], rows)
        ids = sorted(r['item_id'] for r in rows)
        selection = dict(categories=[], items={'shell-zsh': ids})
        capture = dict(selection, secure_identities=[])
        options['shell_plaintext_ids'] = [r['item_id'] for r in rows if r.get('environment')]
        archive = self.root / 'completion.mbt'
        prepared = data(self.invoke_capture(selection=capture, extra=options))
        receipt = data(self.invoke_capture('capture_execute', capture, dict(options, destination=str(archive),
            expected_prepared_capture_id=prepared['prepared_capture_id'])))
        self.assertEqual(receipt['bundle']['required_features']['shell-state'], 4)
        typed = bundle.typed_shell(bundle.validate_archive(archive))
        self.assertTrue(all(body not in raw for raw in typed._payloads.values()))
        contract = bundle.shell_state_contract()
        by_key = {r['key']: r['id'] for r in typed._value['items']}
        encoded, payloads = contract.encode(typed)
        with self.assertRaises(contract.Invalid):
            contract.decode(encoded.replace(b'MBT-SHELL-STATE-4', b'MBT-SHELL-STATE-3', 1), payloads)
        for keys, version in ((['listing'], 1), (['EDITOR'], 2), (['AUTO_CD'], 3)):
            subset = contract.select(typed, [by_key[k] for k in keys])
            self.assertEqual(contract.decode(*contract.encode(subset))._value['schema'], version)
        data(self.function_core('bundle_inspect', archive))
        target = self.environment_target(resources)
        path = target / '.zshrc'
        def preview():
            return data(self.function_core('restore_prepare', archive, selection=selection))
        def execute(plan):
            return self.function_core('restore_execute', archive, selection=selection, prepared=plan['prepared_plan_id'])
        blocked = preview()
        self.assertFalse((target / function.parent).exists())
        init = by_key['COMPLETION_INIT']
        self.assertFalse(any(r['item_id'] == init and r['disposition'] == 'planned' for r in blocked['plan']))
        install(target)
        fresh = preview()
        self.assertEqual({r['item_id'] for r in fresh['plan'] if r['disposition'] == 'planned'}, set(ids), fresh['plan'])
        (target / function).write_bytes(body + b'# changed after Preview\n')
        self.assertNotEqual(execute(fresh)[0].returncode, 0)
        self.assertFalse(path.exists())
        (target / function).write_bytes(body)
        fresh = preview()
        path.write_bytes(b'# retained\n')
        self.assertNotEqual(execute(fresh)[0].returncode, 0)
        self.assertEqual(path.read_bytes(), b'# retained\n')
        facts = data(execute(preview()))['verification']['details']['verification_records']
        self.assertEqual({r['item_id'] for r in facts if r['conformity'] == 'verified'}, set(ids))
        self.assertEqual(path.read_bytes(), b'# retained\n' + base + setup + style + alias)
        records = data(self.function_core('environment_compare', archive))['comparison_records']
        self.assertEqual({r['item_id'] for r in records if r['comparison_kind'] == 'matching'}, set(ids))
        before = path.stat()
        repeat = preview()
        self.assertFalse(repeat['has_executable_changes'])
        data(execute(repeat))
        self.assertEqual((path.stat().st_ino, path.stat().st_mtime_ns), (before.st_ino, before.st_mtime_ns))
        # Exercise only this test-authored startup and an explicitly isolated function path.
        activated = subprocess.run(['/bin/zsh', '-dfi', '-c',
            'fpath=(/usr/share/zsh/$ZSH_VERSION/functions); source "$HOME/.zshrc"; '
            '[[ $_comps[fixture] == _fixture ]] && zstyle -t ":completion:*" menu select'],
            cwd=target, env=dict(HOME=str(target), ZDOTDIR=str(target), PATH='/usr/bin:/bin', TERM='dumb'),
            capture_output=True, timeout=15)
        self.assertEqual(activated.returncode, 0, activated.stderr)
        self.assertFalse(list(target.glob('.zcompdump*')))
        path.write_bytes(base + setup + setup + style)
        self.assertFalse(any(r['item_id'] == init and r['disposition'] in ('planned', 'satisfied') for r in preview()['plan']))

    def test_settings_recovery_after_external_init(self):
        self.settings_recovery(initialized=True)

    def test_settings_recovery_after_symbolic_source(self):
        rc, _, resources, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen)
            return
        prefix = (b'export ZSH="$HOME/.oh-my-zsh"\nZSH_THEME="fixture"\nplugins=(git)\n'
                  b'source "$ZSH/oh-my-zsh.sh"\n')
        declarations = b'setopt AUTO_CD\nunsetopt BEEP\nHISTSIZE=1000000\nSAVEHIST=1000000\nbindkey -e\n'
        relative = Path('.oh-my-zsh/oh-my-zsh.sh')
        child = b'# independently installed startup file\nsetopt interactivecomments\n'
        rc.write_bytes(prefix + declarations)
        (self.home / relative.parent).mkdir(mode=0o700)
        (self.home / relative).write_bytes(child)
        def data(response):
            result, events = response
            self.assertEqual(result.returncode, 0, events[-2:])
            return events[-2]['data']
        options = dict(shell_environment=True, shell_settings=True)
        shell = next(r for r in data(self.invoke_capture(extra=options))['inventory'] if r['domain'] == 'shell-zsh')
        ids = sorted(i['item_id'] for i in shell['items'] if i['item_id'].startswith('shell-setting:'))
        self.assertEqual(len(ids), 5)
        selection = dict(categories=[], items={'shell-zsh': ids})
        capture = dict(selection, secure_identities=[])
        options['shell_plaintext_ids'] = ids
        prepared = data(self.invoke_capture(selection=capture, extra=options))
        archive = self.root / 'symbolic.mbt'
        data(self.invoke_capture('capture_execute', capture, dict(options, destination=str(archive),
            expected_prepared_capture_id=prepared['prepared_capture_id'])))
        typed = bundle.typed_shell(bundle.validate_archive(archive))
        self.assertCountEqual([r['key'] for r in typed._value['items']],
                              ['AUTO_CD', 'BEEP', 'HISTSIZE', 'SAVEHIST', 'KEYMAP'])
        self.assertTrue(all(r['details']['placement']['source_required'] for r in typed._value['items']))
        self.assertEqual([r['path'] for r in typed._value['sources']], ['.zshrc'])
        target = self.environment_target(resources)
        (target / '.zshenv').write_bytes((rc.parent / '.zshenv').read_bytes())
        (target / relative.parent).mkdir(mode=0o700)
        (target / relative).write_bytes(child)
        path = target / '.zshrc'
        shutil.copyfile(rc, path)
        baseline = path.read_bytes().removesuffix(declarations)
        self.assertEqual(baseline, prefix)
        path.write_bytes(baseline)
        def preview():
            return data(self.function_core('restore_prepare', archive, selection=selection))
        prepared = preview()
        rows = [r for r in prepared['plan'] if r['item_id'] in ids]
        self.assertCountEqual([(r['item_id'], r['disposition']) for r in rows], [(k, 'planned') for k in ids], rows)
        facts = data(self.function_core('restore_execute', archive, selection=selection,
            prepared=prepared['prepared_plan_id']))['verification']['details']['verification_records']
        self.assertCountEqual([r['item_id'] for r in facts if r['conformity'] == 'verified'
                               and r['predicate'] == 'setting_declaration'], ids)
        self.assertEqual(path.read_bytes(), prefix + declarations)
        self.assertEqual((target / relative).read_bytes(), child)
        records = data(self.function_core('environment_compare', archive))['comparison_records']
        self.assertCountEqual([r['item_id'] for r in records if r['comparison_kind'] == 'matching' and r['item_id'] in ids], ids)
        repeat = preview()
        self.assertFalse(repeat['has_executable_changes'])
        before = path.stat()
        data(self.function_core('restore_execute', archive, selection=selection, prepared=repeat['prepared_plan_id']))
        self.assertEqual((path.stat().st_ino, path.stat().st_mtime_ns), (before.st_ino, before.st_mtime_ns))
        self.assertEqual(path.read_bytes(), prefix + declarations)
        self.assertEqual((target / relative).read_bytes(), child)

    def settings_recovery(self, *, initialized):
        startup, _, resources, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen)
            return
        saved = (b"alias listing='ls -la'\nexport EDITOR=vi\nsetopt AUTO_CD\nunsetopt BEEP\n"
                 b'HISTSIZE=10000\nSAVEHIST=5000\nHISTFILE="$HOME/.zsh_history"\nbindkey -e\n')
        prefix = b'unsetopt histignoredups\n'
        expected_groups = ['options', 'options', 'history', 'history', 'history', 'keymaps']
        if initialized:
            saved = saved.replace(b'HISTFILE="$HOME/.zsh_history"\n', b'')
            saved += b'setopt HIST_IGNORE_DUPS\nsetopt HIST_IGNORE_SPACE\nunsetopt HIST_REDUCE_BLANKS\n'
            expected_groups = ['options'] * 5 + ['history'] * 2 + ['keymaps']
            prefix = b'eval "$(starship init zsh)"\neval "$(fixture-tool initialize)"\nsetopt interactivecomments\n'
            probe = self.root / 'bin/fixture-tool'
            probe.write_text('#!/bin/sh\ntouch "$HOME/initializer-executed"\n')
            probe.chmod(0o700)
            (self.home / '.zprofile').write_bytes(b'eval "$(/opt/homebrew/bin/brew shellenv zsh)"\n')
        wrapper = b'# capture-only QA wrapper\n' if initialized else b''
        startup.write_bytes(prefix + wrapper + saved)
        options = dict(shell_environment=True, shell_settings=True)
        def data(response):
            result, events = response
            self.assertEqual(result.returncode, 0, events[-2:])
            return events[-2]['data']
        inventory = next(row for row in data(self.invoke_capture(extra=options))['inventory'] if row['domain'] == 'shell-zsh')
        items = [row for row in inventory['items'] if row['item_id'].startswith(('shell-setting:', 'shell-variable:')) or row['label'] == 'listing']
        self.assertEqual(len(items), len(expected_groups) + 2, items)
        groups = [row['environment']['setting_group'] for row in items if row['item_id'].startswith('shell-setting:')]
        self.assertCountEqual(groups, expected_groups)
        ids = sorted(row['item_id'] for row in items)
        selection = dict(categories=[], items={'shell-zsh': ids})
        capture = dict(selection, secure_identities=[])
        options['shell_plaintext_ids'] = [row['item_id'] for row in items if row.get('environment')]
        prepared = data(self.invoke_capture(selection=capture, extra=options))
        archive = self.root / 'settings.mbt'
        receipt = data(self.invoke_capture('capture_execute', capture, dict(options, destination=str(archive),
            expected_prepared_capture_id=prepared['prepared_capture_id'])))
        self.assertEqual(receipt['bundle']['required_features']['shell-state'], 3)
        self.assertEqual(receipt['bundle']['shell_functional_counts']['settings'], len(expected_groups))
        typed = bundle.typed_shell(bundle.validate_archive(archive))
        contract = bundle.shell_state_contract()
        alias = next(i for i in ids if i.startswith('shell-alias:'))
        variable = next(i for i in ids if i.startswith('shell-variable:'))
        for subset, version in (([alias], 1), ([alias, variable], 2)):
            narrowed = contract.select(typed, subset)
            self.assertEqual(contract.decode(*contract.encode(narrowed))._value['schema'], version)
        target = self.environment_target(resources)
        self.assertFalse((startup.parent / 'initializer-executed').exists())
        history = target / '.zsh_history'
        history.write_bytes(b'private fixture\n')
        stamp = history.stat()
        path = target / '.zshrc'
        retained = b'' if initialized else b'# keep target preferences\n'
        if retained:
            path.write_bytes(retained)
        for repeat in (False, True):
            prepared = data(self.function_core('restore_prepare', archive, selection=selection))
            self.assertEqual(prepared['has_executable_changes'], not repeat, prepared['plan'])
            facts = data(self.function_core('restore_execute', archive, selection=selection,
                prepared=prepared['prepared_plan_id']))['verification']['details']['verification_records']
            self.assertEqual({r['item_id'] for r in facts if r['conformity'] == 'verified'}, set(ids))
            self.assertEqual(sum(r['predicate'] == 'setting_declaration' for r in facts), len(expected_groups))
            self.assertEqual(path.read_bytes(), retained + saved)
            if repeat:
                self.assertEqual((path.stat().st_ino, path.stat().st_mtime_ns), before)
            before = (path.stat().st_ino, path.stat().st_mtime_ns)
        records = data(self.function_core('environment_compare', archive))['comparison_records']
        self.assertEqual({r['item_id'] for r in records if r['comparison_kind'] == 'matching'}, set(ids))
        self.assertEqual((history.stat().st_ino, history.stat().st_mtime_ns), (stamp.st_ino, stamp.st_mtime_ns))
        self.assertEqual(history.read_bytes(), b'private fixture\n')

        if initialized:
            keys = {'AUTO_CD', 'BEEP', 'HISTSIZE', 'SAVEHIST', 'KEYMAP'}
            five = [row for row in typed._value['items'] if row['kind'] == 'setting' and row['key'] in keys]
            self.assertEqual({r['key'] for r in five}, keys)
            selected = sorted(r['id'] for r in five)
            selection = dict(categories=[], items={'shell-zsh': selected})
            for name in ('.zshenv', '.zprofile'):
                (target / name).write_bytes((startup.parent / name).read_bytes())
            self.assertTrue(all('placement' in row['details'] for row in five))
            original = startup.read_bytes().replace(wrapper, b'')
            baseline = original
            for row in five:
                raw = contract.content(typed, row) + b'\n'
                self.assertEqual(baseline.count(raw), 1)
                baseline = baseline.replace(raw, b'')
            path.write_bytes(baseline)
            prepared = data(self.function_core('restore_prepare', archive, selection=selection))
            self.assertCountEqual([(r['item_id'], r['disposition']) for r in prepared['plan']
                                   if r['item_id'] in selected], [(key, 'planned') for key in selected])
            self.assertEqual(path.read_bytes(), baseline)
            records = data(self.function_core('restore_execute', archive, selection=selection,
                prepared=prepared['prepared_plan_id']))['verification']['details']['verification_records']
            self.assertEqual({r['item_id'] for r in records if r['conformity'] == 'verified'}, set(selected))
            self.assertEqual(path.read_bytes(), original)
            records = data(self.function_core('environment_compare', archive))['comparison_records']
            self.assertEqual({r['item_id'] for r in records if r['comparison_kind'] == 'matching'} & set(selected), set(selected))
            self.assertFalse(data(self.function_core('restore_prepare', archive, selection=selection))['has_executable_changes'])
            self.assertFalse((target / 'initializer-executed').exists())

    def test_environment_production_recovery(self):
        startup, _, resources, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen)
            return
        startup.write_bytes(b'export WORK_ROOT="$HOME/work"\npath=("$WORK_ROOT/bin" $path)\n'
                            b"alias listing='ls -la'\n")
        options = dict(shell_environment=True)
        result, events = self.invoke_capture(extra=options)
        self.assertEqual(result.returncode, 0, events[-1])
        inventory = next(r for r in events[-2]['data']['inventory'] if r['domain'] == 'shell-zsh')['items']
        ids = [r['item_id'] for r in inventory if r.get('environment') or r['label'] == 'listing']
        env_ids = [i for i in ids if not i.startswith('shell-alias:')]
        self.assertEqual((len(ids), len(env_ids)), (3, 2))
        capture = dict(categories=[], items={'shell-zsh': sorted(ids)}, secure_identities=[])
        options['shell_plaintext_ids'] = env_ids
        result, events = self.invoke_capture(selection=capture, extra=options)
        self.assertEqual(result.returncode, 0, events[-1])
        archive = self.root / 'shell.mbt'
        result, events = self.invoke_capture('capture_execute', capture, dict(options, destination=str(archive),
            expected_prepared_capture_id=events[-2]['data']['prepared_capture_id']))
        self.assertEqual(result.returncode, 0, events[-1])
        environment_archive = self.root / 'variables-only.mbt'
        environment_selection = dict(categories=[], items={'shell-zsh': sorted(env_ids)}, secure_identities=[])
        result, events = self.invoke_capture(selection=environment_selection, extra=options)
        self.assertEqual(result.returncode, 0, events[-1])
        result, events = self.invoke_capture('capture_execute', environment_selection, dict(options, destination=str(environment_archive),
            expected_prepared_capture_id=events[-2]['data']['prepared_capture_id']))
        self.assertEqual(result.returncode, 0, events[-1])
        target = self.environment_target(resources)
        for selected, archive in [(env_ids, environment_archive), (ids, archive), (ids, archive)]:
            selection = dict(categories=[], items={'shell-zsh': sorted(selected)})
            result, events = self.function_core('restore_prepare', archive, selection=selection)
            self.assertEqual(result.returncode, 0, events[-1])
            prepared = events[-2]['data']
            complete = (target / '.zshrc').exists() and (target / '.zshrc').read_bytes() == startup.read_bytes()
            self.assertEqual(prepared['has_executable_changes'], not complete, prepared['plan'])
            stamp = (target / '.zshrc').stat() if complete else None
            result, events = self.function_core('restore_execute', archive, selection=selection, prepared=prepared['prepared_plan_id'])
            self.assertEqual(result.returncode, 0, events[-1])
            facts = events[-2]['data']['verification']['details']['verification_records']
            self.assertEqual({r['item_id'] for r in facts if r['conformity'] == 'verified'}, set(selected))
            self.assertTrue({'variable_declaration', 'path_operation'} <= {r['predicate'] for r in facts})
            if complete:
                after = (target / '.zshrc').stat()
                self.assertEqual((after.st_ino, after.st_mtime_ns), (stamp.st_ino, stamp.st_mtime_ns))
        result, events = self.function_core('environment_compare', archive)
        self.assertEqual(result.returncode, 0, events[-1])
        self.assertEqual({r['item_id'] for r in events[-2]['data']['comparison_records'] if r['comparison_kind'] == 'matching'}, set(ids))
        # The consumer bytes survive removal of the preceding assignment.
        # Check observes the unresolved binding. Preview supplies it once.
        retained = startup.read_bytes().split(b'\n', 1)[1]
        (target / '.zshrc').write_bytes(retained)
        result, events = self.function_core('environment_compare', archive)
        self.assertEqual(result.returncode, 0, events[-1])
        kinds = {r['item_id']: r['comparison_kind'] for r in events[-2]['data']['comparison_records']}
        for item in env_ids:
            self.assertEqual(kinds[item], 'unverified' if item.startswith('shell-path-operation:') else 'missing')
        result, events = self.function_core('restore_prepare', archive, selection=selection)
        self.assertEqual(result.returncode, 0, events[-1])
        prepared = events[-2]['data']
        self.assertEqual({r['item_id'] for r in prepared['plan'] if r['disposition'] == 'planned'}, set(env_ids))
        self.assertEqual((target / '.zshrc').read_bytes(), retained)
        result, events = self.function_core('restore_execute', archive, selection=selection, prepared=prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events[-1])
        self.assertEqual((target / '.zshrc').read_bytes(), startup.read_bytes())
        # An independent missing alias can be restored while the conflicting
        # binding and its dependent PATH operation stay visible and untouched.
        conflict = b'export WORK_ROOT="$HOME/other"\n'
        (target / '.zshrc').write_bytes(conflict)
        result, events = self.function_core('restore_prepare', archive, selection=selection)
        self.assertEqual(result.returncode, 0, events[-1])
        prepared = events[-2]['data']
        self.assertEqual(set(prepared['shell_skipped_items']), set(env_ids))
        result, events = self.function_core('restore_execute', archive, selection=selection, prepared=prepared['prepared_plan_id'])
        self.assertIn(result.returncode, (0, 1), events[-1])
        self.assertEqual((target / '.zshrc').read_bytes(), conflict + b"alias listing='ls -la'\n")
        facts = events[-2]['data']['verification']['details']['verification_records']
        self.assertEqual({r['item_id'] for r in facts if r['conformity'] == 'verified'}, set(ids) - set(env_ids))

    def test_environment_recovery_after_selected_tail_removal(self):
        self.mixed_tail_recovery(b'export PROFILE_BASE=yes\n')

    def test_environment_narrow_saved_tail_recovery(self):
        self.mixed_tail_recovery(b'export PROFILE_BASE=yes\n', 'capture')

    def test_environment_narrow_restore_tail_recovery(self):
        self.mixed_tail_recovery(b'export PROFILE_BASE=yes\n', 'restore')

    def mixed_tail_recovery(self, profile_baseline, narrow=None):
        startup, _, resources, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen)
            return
        (self.home / '.zshenv').unlink()
        profile = self.home / '.zprofile'
        baseline = {profile: profile_baseline,
                    startup: b'eval "$(prompt-tool init zsh)"\nexport PATH="$HOME/bin:$PATH"\nsetopt interactivecomments\n'}
        additions = {profile: [b'export FIXTURE_LOGIN=yes'],
                     startup: [b'export FIXTURE_BIN="$HOME/tools"', b'export PATH="$FIXTURE_BIN:$PATH"',
                               b"alias fixture_one='pwd'", b"alias fixture_two='dirs'", b'fixture_fn() { :; }']}
        for path, raw in baseline.items():
            path.write_bytes(raw + b'\n# excluded source comment\n' + b'\n\n'.join(additions[path]) + b'\n')
            path.chmod(0o600)
        folder = self.home / 'Scripts'
        folder.mkdir(mode=0o700)
        scripts = [folder / 'first', folder / 'second']
        for script in scripts:
            script.write_bytes(b'#!/bin/sh\ntouch "$HOME/must-not-run"\n')
            script.chmod(0o700)
        def success(call):
            result, events = call
            self.assertEqual(result.returncode, 0, events[-1])
            return events[-2]['data']
        policy = dict(shell_environment=True, shell_script_policy='opaque-file-v5',
                      shell_script_paths=list(map(str, scripts)))
        inventory = success(self.invoke_capture(extra=dict(shell_environment=True)))['inventory']
        rows = next(r['items'] for r in inventory if r['domain'] == 'shell-zsh')
        ids = [r['item_id'] for r in rows if not r['item_id'].startswith('shell-script:')]
        self.assertEqual(len(ids), 8)
        script_ids = sorted(bundle.shell_contract().recovery_contract().script_id('Scripts/' + p.name) for p in scripts)
        policy.update(shell_script_selection=script_ids, shell_plaintext_ids=[r['item_id'] for r in rows if r.get('environment')])
        contract = bundle.shell_state_contract()
        baseline_ids = set()
        for path, statement in ((profile, profile_baseline.strip()), (startup, baseline[startup].splitlines()[1])):
            kind, name, intent = contract.environment.classify(statement.decode())
            start = baseline[path].index(statement)
            baseline_ids.add(contract.item_identity(dict(kind=kind, key=name, source=contract.source_identity(path.name),
                details=dict(ordinal=0, span=[start, start + len(statement)], intent=intent))))
        self.assertTrue(baseline_ids <= set(ids))
        if narrow == 'capture':
            ids = [key for key in ids if key not in baseline_ids]
            policy['shell_plaintext_ids'] = [key for key in policy['shell_plaintext_ids'] if key in ids]
        selected = dict(categories=[], items={'shell-zsh': sorted(ids)}, secure_identities=[])
        archive = self.root / 'selected-tails.mbt'
        prepared = success(self.invoke_capture(selection=selected, extra=policy))['prepared_capture_id']
        success(self.invoke_capture('capture_execute', selected, dict(policy, destination=str(archive),
            shell_script_ids=script_ids, expected_prepared_capture_id=prepared)))
        self.environment['MACSEED_DESKTOP_BUNDLE'] = str(resources.parent.parent)
        (self.root / 'bin/sudo').write_text('#!/bin/bash\nexit 0\n')
        (self.project / 'bin').mkdir()
        shutil.copy2(ROOT / 'bin/bs', self.project / 'bin/bs')
        shutil.copy2(ROOT / 'scripts/install-bs.sh', self.project / 'scripts/install-bs.sh')
        (self.root / 'bin/bs').symlink_to(self.project / 'bin/bs')
        self.environment['BS_INSTALL_DIR'] = str(self.root / 'bin')
        snapshot = bundle.typed_shell(bundle.validate_archive(archive))
        all_ids = {r['id'] for r in snapshot._value['items']}
        retained = {r['id'] for r in snapshot._value['items'] if r['kind'] != 'script' and
                    bundle.shell_state_contract().content(snapshot, r) in baseline[profile] + baseline[startup]}
        self.assertEqual((len(all_ids), len(retained)), (8, 0) if narrow == 'capture' else (10, 2))
        recovery_ids = all_ids - retained if narrow == 'restore' else all_ids
        selection = dict(categories=[], items={'shell-zsh': sorted(recovery_ids)})
        def check():
            records = success(self.function_core('environment_compare', archive))['comparison_records']
            return {r['item_id']: r['comparison_kind'] for r in records}
        def preview():
            return success(self.function_core('restore_prepare', archive, selection=selection, scripts=script_ids))
        def execute(plan, approvals):
            return self.function_core('restore_execute', archive, selection=selection, scripts=script_ids,
                                      approvals=approvals, prepared=plan['prepared_plan_id'])
        self.assertEqual(check(), dict.fromkeys(all_ids, 'matching'))
        held = self.root / 'held'
        held.mkdir(mode=0o700)
        for script in scripts:
            script.rename(held / script.name)
        for path, raw in baseline.items():
            path.write_bytes(raw)
        missing = all_ids - retained
        self.assertEqual(check(), dict.fromkeys(retained, 'matching') | dict.fromkeys(missing, 'missing'))
        plan = preview()
        self.assertEqual({r['item_id']: r['disposition'] for r in plan['plan'] if r['item_id'] != 'scope'},
                         dict.fromkeys(retained & recovery_ids, 'satisfied') | dict.fromkeys(missing, 'planned'))
        # A source edit between Prepare and Execute invalidates both script and declaration work.
        startup.write_bytes(baseline[startup] + b'# edited\n')
        result, events = execute(plan, script_ids)
        self.assertEqual((result.returncode, events[-1]['data']['code']), (2, 'stale_plan'))
        self.assertTrue(all(not script.exists() for script in scripts))
        self.assertEqual(profile.read_bytes(), baseline[profile])
        startup.write_bytes(baseline[startup])
        plan = preview()
        result, events = execute(plan, script_ids[:1])
        self.assertEqual(result.returncode, 2)
        self.assertFalse(events[-1]['data']['publication_started'])
        verified = success(execute(plan, script_ids))['verification']['details']['verification_records']
        self.assertEqual({r['item_id'] for r in verified if r['conformity'] == 'verified'}, recovery_ids)
        self.assertEqual(check(), dict.fromkeys(all_ids, 'matching'))
        for path, raw in baseline.items():
            self.assertEqual(path.read_bytes(), raw + b'\n'.join(additions[path]) + b'\n')
        for path in scripts:
            self.assertEqual(path.read_bytes(), (held / path.name).read_bytes())
            self.assertEqual(path.stat().st_mode & 0o777, 0o700)
        def stamps():
            return [(p.read_bytes(), p.stat().st_ino, p.stat().st_mtime_ns) for p in [profile, startup, *scripts]]
        before = stamps()
        repeat = preview()
        self.assertFalse(repeat['has_executable_changes'])
        success(execute(repeat, []))
        self.assertEqual(stamps(), before)
        self.assertFalse((self.home / 'must-not-run').exists())

    def test_functions_production_capture_bundle_exact_bytes_and_inspection(self):
        source, original, package, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen, legacy_capture=True)
            return  # Fail-closed coverage, not active Capture -> Bundle qualification.
        (self.home / '.zshenv').unlink()  # Functions do not depend on a legacy alias being present.
        original = original.replace(b'function complex {\n', 'function complex {\n  local greeting="é"\r\n'.encode())
        source.write_bytes(original)
        leaf = self.home / 'private-functions'
        source.replace(leaf)
        source.write_bytes(b'source "$HOME/private-functions"\n')
        source = leaf
        before = source.stat()
        scan = self.prepare()
        row = next(r for r in scan['inventory'] if r['domain'] == 'shell-zsh')
        self.assertEqual({r['label'] for r in row['items']}, {'complex', 'ordinary'})
        self.assertEqual(scan['shell_functions']['status'], 'observed')
        prepared = self.prepare(chosen)
        self.assertEqual(prepared['summary']['selected_items'], 1)
        result, events = self.execute(prepared['prepared_capture_id'], chosen)
        self.assertEqual(result.returncode, 0, events)
        target = self.root / 'captured.mbt'
        files = bundle.validate_archive(target)
        state = bundle.shell_state_contract()
        snapshot = bundle.typed_shell(files)
        value = snapshot._value
        self.assertEqual([r['key'] for r in value['items']], ['complex'])
        definition = value['items'][0]
        self.assertEqual(files[state.DEFINITIONS], original[slice(*definition['details']['span'])])
        self.assertTrue(all(r['condition'] == 'unknown' for r in value['loads']))
        self.assertEqual({r['path'] for r in value['sources']}, {'.zshrc', 'private-functions'})
        self.assertEqual(sum(r['parent'] is not None for r in value['loads']), 2)
        self.assertEqual(value['dependencies'], [])
        self.assertEqual(state.encode(state.select(snapshot, chosen['items']['shell-zsh'])), state.encode(snapshot))
        with tarfile.open(target) as archive:
            self.assertEqual(json.load(archive.extractfile('manifest.json'))['required_features'], state.FEATURE)
        reference = self.root / 'reference'
        for name, raw in files.items():
            bundle.write_file(reference / name, raw)
        for operation, parameters in [
            ('bundle_inspect', dict(path=str(target))),
            ('restore_prepare', dict(path=str(target), disabled_groups=[], include_secure=False)),
            ('restore_execute', dict(path=str(target), disabled_groups=[], include_secure=False,
                                     expected_prepared_plan_id='0' * 64)),
            ('environment_compare', dict(bundle_path=str(target))),
            ('environment_compare', dict(generated_dir=str(reference / 'generated'), blueprint_path=str(reference / 'blueprint.conf')))]:
            request = dict(protocol_version=1, operation_id='typed-runtime', operation=operation, parameters=parameters)
            run = self.run_core(request)
            records = [json.loads(line) for line in run.stdout.splitlines()]
            if operation == 'bundle_inspect':
                self.assertEqual(run.returncode, 0, records)
                inspected = records[-2]['data']
                self.assertTrue(inspected['restore_supported'])
                self.assertIn('restore_selection', inspected)
                self.assertEqual(inspected['required_features'], state.FEATURE)
            elif operation == 'restore_execute':
                self.assertEqual(run.returncode, 2, records)
                self.assertEqual(records[-1]['data']['code'], 'stale_plan')
            else:
                self.assertEqual(run.returncode, 0, records)
            self.assertNotIn(b'private literal', run.stdout + run.stderr)
            self.assertNotIn(b'.zshrc', run.stdout + run.stderr)
            self.assertNotIn(b'private-functions', run.stdout + run.stderr)
        self.assertFalse((self.root / 'mutations').exists())
        self.assertFalse((self.home / 'executed').exists())
        self.assertEqual(source.read_bytes(), original)
        self.assertEqual(source.stat().st_mtime_ns, before.st_mtime_ns)
        self.assertNotIn(b'private literal', result.stdout + result.stderr)
        # Existing category selection explicitly retains aliases only, even with
        # qualified Functions available. It cannot silently opt into shell-state.
        (self.home / '.zshenv').write_bytes(b"alias legacy='pwd'\n")
        legacy = dict(categories=['shell-zsh'], items={}, secure_identities=[])
        saved = self.prepare(legacy)
        legacy_target = self.root / 'legacy.mbt'
        run, records = self.execute(saved['prepared_capture_id'], legacy, legacy_target)
        self.assertEqual(run.returncode, 0, records)
        old = bundle.validate_archive(legacy_target)
        self.assertNotIn(state.DEFINITIONS, old)
        self.assertEqual([a['name'] for a in bundle.shell_aliases(old[state.SNAPSHOT])['aliases']], ['legacy'])

    def test_functions_freshness_mixed_selection_and_fail_closed_parser(self):
        source, original, package, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen)
            return
        mixed = dict(chosen, items={'shell-zsh': sorted([*chosen['items']['shell-zsh'], bundle.shell_contract().identity('legacy')])})
        self.assertEqual(self.prepare(mixed)['selection'], mixed)
        result, events = self.invoke_capture(selection=chosen, extra=dict(shell_script_selection=['0' * 64], shell_script_policy='opaque-file-v5'))
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'invalid_script_consent')
        saved = self.prepare(chosen)
        for raw in (original + b'# changed\n', original + b'if true; then source "$HOME/private"; fi\n',
                    original + b'complex() { :; }\n'):
            source.write_bytes(raw)
            result, events = self.execute(saved['prepared_capture_id'], chosen)
            self.assertEqual(result.returncode, 2, events)
            self.assertIn(events[-1]['data']['code'], ('stale_prepared_capture', 'capture_functions_unavailable'))
            self.assertFalse((self.root / 'captured.mbt').exists())
        source.write_bytes(original)
        saved = self.prepare(chosen)
        (package / 'ThirdPartyNotices/shell-parser-build.json').write_bytes(b'{"private":"malformed"}')
        result, events = self.execute(saved['prepared_capture_id'], chosen)
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'capture_functions_unavailable')
        self.assertFalse((self.root / 'captured.mbt').exists())
        self.assertNotIn(b'malformed', result.stdout + result.stderr)
        # Helper failure never changes the independent aliases path.
        self.prepare(dict(categories=['shell-zsh'], items={}, secure_identities=[]))

    def test_functions_source_change_during_execute_prevents_publication(self):
        source, original, package, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen)
            return
        saved = self.prepare(chosen)
        entry = self.project / 'bootstrap.sh'
        text = entry.read_text()
        entry.write_text(text.replace('#!/bin/bash\n', '#!/bin/bash\n'
            'if [[ "$1" == --dry-run ]]; then printf "# changed\\n" >> "$HOME/.zshrc"; fi\n', 1))
        result, events = self.execute(saved['prepared_capture_id'], chosen)
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]['data'], dict(code='stale_prepared_capture', publication_occurred=False,
            failure_class='freshness', freshness_check='capture', delta_class='changed', evidence_status='available',
            domain='shell-zsh', capture_check='source_recheck', discrepancy='shell_observation'))
        self.assertFalse((self.root / 'captured.mbt').exists())
        self.assertEqual(source.read_bytes(), original + b'# changed\n')

    def test_functions_runtime_descriptor_trust_and_private_failures(self):
        source, original, resources, chosen = self.functions_fixture()
        adapter = self.functions_adapter
        descriptor = resources / 'CoreRuntime.plist'
        raw = descriptor.read_bytes()
        value = plistlib.loads(raw)
        with patch.dict(os.environ, self.environment, clear=True):
            valid = adapter.Observation(self.project)
            if self.functions_enforced:
                self.assertIsNotNone(valid.snapshot)
            else:
                self.assertIsNone(valid.snapshot)
                self.assertEqual(valid.entries(), [])
                self.assertEqual(valid.public['codes'], ['functions_unavailable'])
            # Same existing Desktop launch context, never a parser-specific PATH
            # or environment override; the descriptor must belong to this Core.
            with patch.dict(os.environ, MACSEED_DESKTOP_BUNDLE=str(resources.parent.parent)):
                self.assertEqual(adapter.Observation(self.project).binding, valid.binding)
            run = adapter.client.Parser._run
            def not_enforcing(executable, requirement, source, cancelled, **options):
                self.assertEqual(executable, '/usr/bin/true')
                self.assertEqual(source, b'')
                return run(executable, b'', source, cancelled, **options)
            with patch.object(adapter.client.Parser, '_run', staticmethod(not_enforcing)), \
                    patch.object(adapter.observe.base, 'home_directory') as read:
                unavailable = adapter.Observation(self.project)
                self.assertIsNone(unavailable.snapshot)
                self.assertIsNone(unavailable.binding)
                self.assertEqual(unavailable.entries(), [])
                self.assertEqual(unavailable.public['status'], 'unavailable')
                self.assertEqual(unavailable.public['codes'], ['functions_unavailable'])
                self.assertNotIn(str(self.home), json.dumps(unavailable.public))
            read.assert_not_called()
            for bad in (dict(value, ShellParserManifestSHA256='0' * 64), dict(value, CoreRoot='/private/unrelated'),
                        {k: v for k, v in value.items() if k != 'ShellParserManifestSHA256'},
                        b'<?xml version="1.0"?><plist><dict><key>private-secret</key></plist>'):
                descriptor.write_bytes(bad if type(bad) is bytes else plistlib.dumps(bad))
                rejected = adapter.Observation(self.project)
                self.assertIsNone(rejected.snapshot)
                self.assertEqual(rejected.entries(), [])
                self.assertIn('helper_untrusted', rejected.public['codes'])
                self.assertNotIn('private-secret', json.dumps(rejected.public))
            descriptor.unlink()
            self.assertIsNone(adapter.Observation(self.project).snapshot)
            descriptor.write_bytes(raw)
            self.assertEqual(adapter.Observation(self.project).binding, valid.binding)
            (self.home / '.zprofile').write_bytes(b'# appeared after observation\n')
            changed = adapter.Observation(self.project)
            if self.functions_enforced:
                self.assertNotEqual(changed.binding, valid.binding)
            else:
                self.assertIsNone(changed.binding)
                self.assertEqual(changed.public['codes'], ['functions_unavailable'])
        self.assertEqual(source.read_bytes(), original)
        self.assertFalse((self.home / 'executed').exists())

    def test_functions_non_enforcing_capture_refusal_preserves_legacy(self):
        _, _, _, chosen = self.functions_fixture(non_enforcing=True)
        self.assert_functions_unavailable(chosen, legacy_capture=True)

    def function_core(self, operation, path, *, selection=None, prepared=None, scripts=None, approvals=None, activations=None):
        parameters = (dict(bundle_path=str(path)) if operation == 'environment_compare' else
                      dict(path=str(path)) if operation == 'bundle_inspect' else
                      dict(path=str(path), disabled_groups=[], include_secure=False, selection=selection))
        if prepared is not None: parameters['expected_prepared_plan_id'] = prepared
        if scripts is not None: parameters['shell_script_selection'] = scripts
        if approvals is not None: parameters['shell_script_ids'] = approvals
        if activations is not None: parameters['starship_activation_ids'] = activations
        request = dict(protocol_version=1, operation_id='function-e2e', operation=operation, parameters=parameters)
        result = self.run_core(request)
        events = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertNotIn(b'private literal', result.stdout + result.stderr)
        self.assertNotIn(b'.zshrc', result.stdout + result.stderr)
        self.assertNotIn(str(self.home).encode(), result.stdout + result.stderr)
        return result, events

    def test_mixed_definitions_with_independent_v5_script_consent_and_quarantine(self):
        source, _, resources, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen, legacy_capture=True)
            return
        (self.home / '.zshenv').unlink()
        source.write_bytes(b"alias listing='ls -la'\ncomplex() {\n cat <<'EOF'\nprivate literal\nEOF\n}\n")
        script = self.home / 'Scripts/standalone'; script.parent.mkdir(mode=0o700)
        script_bytes = b'#!/bin/sh\ntouch "$HOME/must-not-run"\n'
        script.write_bytes(script_bytes); script.chmod(0o600)
        quarantine = b'0083;00000000;Fixture;'
        subprocess.run(['/usr/bin/xattr', '-w', 'com.apple.quarantine', quarantine.decode(), str(script)], check=True, timeout=10)
        policy = dict(shell_script_policy='opaque-file-v5', shell_script_paths=[str(script)])
        result, events = self.invoke_capture('capture_script_inspect', extra=dict(policy, scripts={}))
        self.assertEqual(result.returncode, 0, events)
        candidate, = events[-2]['data']['shell_script_candidates']
        self.assertEqual(events[-2]['data']['scripts'][0]['status'], 'qualified')
        selected = dict(chosen, items={'shell-zsh': sorted([*chosen['items']['shell-zsh'], bundle.shell_contract().identity('listing')])})
        policy['shell_script_selection'] = [candidate['id']]
        result, events = self.invoke_capture(selection=selected, extra=policy)
        self.assertEqual(result.returncode, 0, events)
        prepared = events[-2]['data']; self.assertEqual(prepared['summary']['selected_items'], 3)
        archive = self.root / 'with-script.mbt'
        result, events = self.invoke_capture('capture_execute', selected, dict(policy, destination=str(archive),
            expected_prepared_capture_id=prepared['prepared_capture_id'], shell_script_ids=[candidate['id']]))
        self.assertEqual(result.returncode, 0, events)
        files = bundle.validate_archive(archive)
        self.assertEqual(len([name for name in files if bundle.script_member(name)]), 1)
        self.assertEqual({r['kind'] for r in bundle.typed_shell(files)._value['items']}, {'alias', 'function', 'script'})
        self.home = self.root / 'script-target'; self.home.mkdir(mode=0o700)
        self.environment['HOME'] = str(self.home)
        self.environment['MACSEED_DESKTOP_BUNDLE'] = str(resources.parent.parent)
        (self.root / 'bin/sudo').write_text('#!/bin/bash\nexit 0\n')
        (self.project / 'bin').mkdir()
        shutil.copy2(ROOT / 'bin/bs', self.project / 'bin/bs')
        shutil.copy2(ROOT / 'scripts/install-bs.sh', self.project / 'scripts/install-bs.sh')
        (self.root / 'bin/bs').symlink_to(self.project / 'bin/bs')
        self.environment['BS_INSTALL_DIR'] = str(self.root / 'bin')
        selection = dict(categories=[], items={'shell-zsh': sorted([*selected['items']['shell-zsh'], 'shell-script:' + candidate['id']])})
        result, events = self.function_core('restore_prepare', archive, selection=selection, scripts=[candidate['id']])
        self.assertEqual(result.returncode, 0, events); prepared = events[-2]['data']
        self.assertEqual([s['id'] for s in prepared['shell_scripts']], [candidate['id']])
        self.assertFalse(list(self.home.iterdir()))
        result, events = self.function_core('restore_execute', archive, selection=selection, scripts=[candidate['id']], prepared=prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertFalse(events[-1]['data']['publication_started']); self.assertFalse(list(self.home.iterdir()))
        result, events = self.function_core('restore_execute', archive, selection=selection, scripts=[candidate['id']],
            approvals=[candidate['id']], prepared=prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        target_script = self.home / 'Scripts/standalone'
        self.assertEqual(target_script.read_bytes(), script_bytes)
        self.assertEqual(target_script.stat().st_mode & 0o777, 0o600)
        self.assertEqual(subprocess.run(['/usr/bin/xattr', '-p', 'com.apple.quarantine', str(target_script)],
                                        check=True, capture_output=True, timeout=10).stdout.rstrip(b'\n'), quarantine)
        self.assertEqual((self.home / '.zshrc').read_bytes(), source.read_bytes())
        result, events = self.function_core('environment_compare', archive)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['comparison']['counts']['matching'], 3)
        self.assertFalse((self.home / 'must-not-run').exists())

    def test_mixed_alias_function_production_capture_restore_verify_check(self):
        source, _, resources, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen)
            print('QUALIFICATION: mixed workflow unavailable; non-enforcing fail-closed only')
            return
        (self.home / '.zshenv').unlink()
        source.write_bytes(b'source "$HOME/parts/commands"\n')
        leaf = self.home / 'parts/commands'; leaf.parent.mkdir(mode=0o700)
        definitions = [b"alias listing='ls -la'", b'complex() {\n for x in a b; do\n cat <<\'EOF\'\nprivate literal \xc3\xa9\nEOF\n done\n}',
                       b"alias location='pwd'", b'ordinary() {\r\n print "UTF-8 \xc3\xa9"\r\n}',
                       b"alias who='whoami'", b"alias platform='uname -s'", b'unselected() { :; }']
        original = b'# source preserved\n' + b'\n'.join(definitions) + b'\n'
        leaf.write_bytes(original); leaf.chmod(0o600)
        c = bundle.shell_state_contract()
        all_ids = [c.identity(kind, name) for kind, name in
                   [('alias', 'listing'), ('function', 'complex'), ('alias', 'location'), ('function', 'ordinary'),
                    ('alias', 'who'), ('alias', 'platform'), ('function', 'unselected')]]
        scan = self.prepare()
        row = next(r for r in scan['inventory'] if r['domain'] == 'shell-zsh')
        self.assertEqual({r['item_id'] for r in row['items']}, set(all_ids))
        all_selection = dict(categories=[], items={'shell-zsh': sorted(all_ids)}, secure_identities=[])
        plan = self.prepare(all_selection)
        all_archive = self.root / 'all.mbt'
        result, events = self.execute(plan['prepared_capture_id'], all_selection, all_archive)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(len(bundle.typed_shell(bundle.validate_archive(all_archive))._value['items']), 7)
        selection = dict(all_selection, items={'shell-zsh': sorted(all_ids[:4])})
        plan = self.prepare(selection)
        archive = self.root / 'mixed.mbt'
        result, events = self.execute(plan['prepared_capture_id'], selection, archive)
        self.assertEqual(result.returncode, 0, events)
        saved = bundle.typed_shell(bundle.validate_archive(archive))
        self.assertEqual({r['id'] for r in saved._value['items']}, set(all_ids[:4]))
        self.assertEqual({c.content(saved, r) for r in saved._value['items']}, set(definitions[:4]))
        self.assertEqual(bundle.inspect_bundle(archive, str(self.home))['required_features'], {'shell-state': 1})
        target_home = self.root / 'mixed-target'; target_home.mkdir(mode=0o700)
        self.home = target_home; self.environment['HOME'] = str(target_home)
        self.environment['MACSEED_DESKTOP_BUNDLE'] = str(resources.parent.parent)
        (self.root / 'bin/sudo').write_text('#!/bin/bash\nexit 0\n')
        (self.project / 'bin').mkdir()
        shutil.copy2(ROOT / 'bin/bs', self.project / 'bin/bs')
        shutil.copy2(ROOT / 'scripts/install-bs.sh', self.project / 'scripts/install-bs.sh')
        (self.root / 'bin/bs').symlink_to(self.project / 'bin/bs')
        self.environment['BS_INSTALL_DIR'] = str(self.root / 'bin')
        (target_home / '.zshrc').write_bytes(source.read_bytes()); (target_home / '.zshrc').chmod(0o600)
        target = target_home / 'parts/commands'; target.parent.mkdir(mode=0o700)
        before = b"# unrelated retained\nalias retained='pwd'\nretained_function() { :; }\n"
        target.write_bytes(before); target.chmod(0o600)
        selected = {k: selection[k] for k in ('categories', 'items')}
        result, events = self.function_core('bundle_inspect', archive)
        self.assertEqual(result.returncode, 0, events)
        inventory = next(r for r in events[-2]['data']['restore_selection']['inventory'] if r['domain'] == 'shell-zsh')
        self.assertEqual({r['item_id'] for r in inventory['items']}, set(all_ids[:4]))
        result, events = self.function_core('restore_prepare', archive, selection=selected)
        self.assertEqual(result.returncode, 0, events); prepared = events[-2]['data']
        self.assertEqual({r['item_id'] for r in prepared['plan'] if r['disposition'] == 'planned'}, set(all_ids[:4]))
        self.assertEqual(target.read_bytes(), before)
        result, events = self.function_core('restore_execute', archive, selection=selected, prepared=prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(target.read_bytes(), before + b'\n'.join(definitions[:4]) + b'\n')
        verified = events[-2]['data']['verification']['details']['verification_records']
        self.assertEqual({r['predicate'] for r in verified}, {'alias_definition', 'function_definition'})
        self.assertTrue(all(r['conformity'] == 'verified' for r in verified))
        result, events = self.function_core('environment_compare', archive)
        self.assertEqual(result.returncode, 0, events)
        self.assertTrue(all(r['comparison_kind'] == 'matching' for r in events[-2]['data']['comparison_records']))
        self.assertEqual(set(events[-2]['data']['reference_presentation']['shell_function_labels'].values()), {'complex', 'ordinary'})
        result, events = self.function_core('restore_prepare', archive, selection=selected)
        self.assertEqual(result.returncode, 0, events); prepared = events[-2]['data']
        self.assertFalse(prepared['has_executable_changes'])
        stamp = (target.stat().st_ino, target.stat().st_mtime_ns)
        result, events = self.function_core('restore_execute', archive, selection=selected, prepared=prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual((target.stat().st_ino, target.stat().st_mtime_ns), stamp)
        conflict = target.read_bytes().replace(definitions[0], b"alias listing='ls -l'")
        target.write_bytes(conflict)
        result, events = self.function_core('restore_execute', archive, selection=selected, prepared=prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events); self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        result, events = self.function_core('restore_prepare', archive, selection=selected)
        self.assertEqual(result.returncode, 0, events)
        rows = events[-2]['data']['plan']
        self.assertEqual(sum(r['disposition'] == 'conflict' for r in rows), 1)
        self.assertEqual(sum(r['disposition'] == 'satisfied' for r in rows), 3)
        self.assertEqual(next(r for r in rows if r['item_id'] == 'scope')['disposition'], 'information')
        result, events = self.function_core('environment_compare', archive)
        self.assertEqual(result.returncode, 0, events)
        counts = events[-2]['data']['comparison']['counts']
        self.assertEqual((counts['matching'], counts['differing'], counts['unverified'], counts['unresolved']), (3, 1, 0, 0))
        self.assertEqual(target.read_bytes(), conflict)
        target.chmod(0o666)
        result, events = self.function_core('environment_compare', archive)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['comparison']['counts']['unverified'], 4)
        self.assertEqual(events[-2]['data']['comparison']['counts']['unresolved'], 1)
        self.assertFalse(any(r['severity'] == 'info' for r in events[-2]['data']['records']['diagnostics']))
        result, events = self.function_core('restore_prepare', archive, selection=selected)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(sum(r['disposition'] == 'blocked' for r in events[-2]['data']['plan']), 4)
        self.assertFalse(events[-2]['data']['has_executable_changes'])
        self.assertEqual(target.read_bytes(), conflict)
        self.assertEqual(leaf.read_bytes(), original)
        self.assertFalse((target_home / 'executed').exists())
        print('QUALIFICATION: active mixed Capture/Bundle/Restore/Verify/Check; 7-item all-selection and exact 4-item subset')

    def test_b4_original_complex_aliases_functions_and_scripts(self):
        self.b4_recovery(retain_startup=False)

    def test_b4_restore_after_removing_only_selected_items(self):
        self.b4_recovery(retain_startup=True)

    def b4_recovery(self, *, retain_startup):
        source, _, _, _ = self.functions_fixture()
        if not self.functions_enforced:
            self.skipTest('Active B4 E2E requires enforced parser launch')
        (self.home / '.zshenv').unlink()
        raw = rb"""alias msb4_echo='printf "B4_ALIAS_OK\n"'
alias msb4_pipe='printf "one\ntwo\n" | grep -F two'
alias msb4_script='"$HOME/MacseedB4QA/bin/msb4_echo.sh"'

msb4_greet() {
  printf 'B4_HELLO:%s\n' "${1:-guest}"
}

msb4_complex() {
  local value="${1:-one}"
  if [[ "$value" == "one" ]]; then
    "$HOME/MacseedB4QA/bin/msb4_managed.py" "$value"
  else
    print -r -- "B4_OTHER:$value"
  fi
}

msb4_loop() {
  local i
  for i in 1 2 3; do
    print -r -- "B4_LOOP:$i"
  done
}
"""
        surrounding = b''
        retained = {}
        if retain_startup:
            surrounding = (b'# retained complex startup\nexport PATH="$HOME/bin:$PATH"\n'
                           b'eval "$(touch "$HOME/must-not-run")"\nsetopt AUTO_CD\n'
                           b'source "$HOME/.dotfiles/first.zsh"\nsource "$HOME/.dotfiles/second.zsh"\n')
            repository = self.home / '.dotfiles'
            repository.mkdir(mode=0o700)
            (repository / '.git').mkdir(mode=0o700)
            retained = {repository / 'first.zsh': b'# static sourced file\n',
                        repository / 'second.zsh': b'# another static source\n',
                        self.home / '.zprofile': b'export PROFILE_FLAG=fixture\n'}
            for path, initial in retained.items():
                path.write_bytes(initial); path.chmod(0o600)
        source.write_bytes(surrounding + raw)
        aliases, *functions = raw.strip().split(b'\n\n')
        definitions = aliases.splitlines() + functions
        scripts = {
            'msb4_echo.sh': '#!/bin/zsh\nset -eu\n\nname="${1:-default}"\nprintf \'B4_SCRIPT_OK:%s\\n\' "$name"\n',
            'msb4_managed.py': '#!/usr/bin/env python3\n# managed by Macseed B4 QA — test provenance only\n\nimport sys\n\nname = sys.argv[1] if len(sys.argv) > 1 else "default"\nprint(f"B4_MANAGED_OK:{name.upper()}")\n',
        }
        folder = self.home / 'MacseedB4QA/bin'
        folder.mkdir(parents=True, mode=0o700)
        for name, content in scripts.items():
            path = folder / name
            path.write_bytes(content.encode())
            path.chmod(0o755)
        scan = self.prepare()
        inventory = next(r for r in scan['inventory'] if r['domain'] == 'shell-zsh')
        state = bundle.shell_state_contract()
        names = ['msb4_echo', 'msb4_pipe', 'msb4_script', 'msb4_greet', 'msb4_complex', 'msb4_loop']
        ids = sorted(state.identity('alias' if i < 3 else 'function', name) for i, name in enumerate(names))
        self.assertEqual(sorted(r['item_id'] for r in inventory['items']), ids)
        if not retain_startup:
            self.assertEqual(scan['shell_functions']['codes'], [])
        linked, = scan['shell_script_candidates']
        self.assertEqual(linked['path'], 'MacseedB4QA/bin/msb4_echo.sh')
        self.assertEqual(linked['alias_ids'], [state.identity('alias', 'msb4_script')])
        policy = dict(shell_script_policy='opaque-file-v5', shell_script_paths=[str(folder / 'msb4_managed.py')])
        def success(call):
            result, events = call
            self.assertEqual(result.returncode, 0, events)
            return events[-2]['data']
        inspected = success(self.invoke_capture('capture_script_inspect', extra=dict(policy, scripts={})))
        manual, = [s for s in inspected['shell_script_candidates'] if s['path'].endswith('/msb4_managed.py')]
        self.assertEqual(manual['alias_ids'], [])
        script_ids = sorted([linked['id'], manual['id']])
        policy['shell_script_selection'] = script_ids
        chosen = dict(categories=[], items={'shell-zsh': ids}, secure_identities=[])
        archive = self.root / 'b4.mbt'
        def prepare_capture():
            return success(self.invoke_capture(selection=chosen, extra=policy))['prepared_capture_id']
        def save(prepared):
            return self.invoke_capture('capture_execute', chosen, dict(policy, destination=str(archive),
                expected_prepared_capture_id=prepared, shell_script_ids=script_ids))
        prepared = prepare_capture()
        source.write_bytes(surrounding + raw.replace(b'B4_ALIAS_OK', b'B4_CHANGED'))
        result, events = save(prepared)
        self.assertEqual((result.returncode, events[-1]['data']['code']), (2, 'stale_prepared_capture'))
        self.assertFalse(archive.exists())
        source.write_bytes(surrounding + raw)
        success(save(prepare_capture()))
        value = bundle.typed_shell(bundle.validate_archive(archive))
        self.assertEqual([state.content(value, r) for r in state.declaration_order(value)], definitions)
        bundled = state.script_value(value)['scripts']
        self.assertEqual({r['path']: (r['text'], r['mode'], r['managed']) for r in bundled},
                         {'MacseedB4QA/bin/' + name: (content, 0o755, name.endswith('.py')) for name, content in scripts.items()})
        selected_ids = sorted(ids + ['shell-script:' + key for key in script_ids])
        selected = dict(categories=[], items={'shell-zsh': selected_ids})
        inspected = success(self.function_core('bundle_inspect', archive))
        row = next(r for r in inspected['restore_selection']['inventory'] if r['domain'] == 'shell-zsh')
        self.assertEqual(sorted(r['item_id'] for r in row['items']), selected_ids)
        def check():
            data = success(self.function_core('environment_compare', archive))
            self.assertEqual(data['comparison']['verdict'], 'no_differences_detected')
            self.assertEqual(sorted(r['item_id'] for r in data['comparison_records'] if r['comparison_kind'] == 'matching'), selected_ids)
        check()
        if retain_startup:
            self.assertEqual(source.read_bytes(), surrounding + raw)
            source.write_bytes(source.read_bytes()[:-len(raw)])
            held = self.root / 'held'
            held.mkdir(mode=0o700)
            for name in scripts:
                (folder / name).rename(held / name)
            self.assertEqual(source.read_bytes(), surrounding)
            data = success(self.function_core('environment_compare', archive))
            self.assertEqual(sorted(r['item_id'] for r in data['comparison_records'] if r['comparison_kind'] == 'missing'), selected_ids)
        else:
            self.home = self.root / 'b4-target'
            self.home.mkdir(mode=0o700)
            self.environment['HOME'] = str(self.home)
        (self.root / 'bin/sudo').write_text('#!/bin/bash\nexit 0\n')
        (self.project / 'bin').mkdir()
        shutil.copy2(ROOT / 'bin/bs', self.project / 'bin/bs')
        shutil.copy2(ROOT / 'scripts/install-bs.sh', self.project / 'scripts/install-bs.sh')
        (self.root / 'bin/bs').symlink_to(self.project / 'bin/bs')
        self.environment['BS_INSTALL_DIR'] = str(self.root / 'bin')
        def preview():
            return success(self.function_core('restore_prepare', archive, selection=selected, scripts=script_ids))
        def restore(plan, approvals=None):
            return self.function_core('restore_execute', archive, selection=selected, scripts=script_ids,
                                      prepared=plan['prepared_plan_id'], approvals=approvals)
        plan = preview()
        self.assertEqual(sorted(r['item_id'] for r in plan['plan'] if r['disposition'] == 'planned'), selected_ids)
        self.assertTrue(plan['readiness']['ready'] and plan['has_executable_changes'])
        self.assertFalse(any(r['disposition'] == 'blocked' for r in plan['plan']))
        if retain_startup:
            self.assertEqual({r['item_id']: r['action'] for r in plan['plan'] if r['disposition'] == 'planned'},
                             {key: 'set_setting' if key in ids else 'create' for key in selected_ids})
        result, events = restore(plan, [linked['id']])
        self.assertEqual(result.returncode, 2)
        self.assertFalse(events[-1]['data']['publication_started'])
        if retain_startup:
            self.assertEqual(source.read_bytes(), surrounding)
            self.assertTrue(all(not (folder / name).exists() for name in scripts))
        else:
            self.assertFalse(list(self.home.iterdir()))
        data = success(restore(plan, script_ids))
        verified = data['verification']['details']['verification_records']
        self.assertEqual(sorted(r['item_id'] for r in verified if r['conformity'] == 'verified'), selected_ids)
        startup = self.home / '.zshrc'
        self.assertEqual(startup.read_bytes(), surrounding + b'\n'.join(definitions) + b'\n')
        files = [startup]
        for name, content in scripts.items():
            target = self.home / 'MacseedB4QA/bin' / name
            self.assertEqual(target.read_bytes(), content.encode())
            self.assertEqual(target.stat().st_mode & 0o777, 0o755)
            self.assertNotIn('com.apple.quarantine', subprocess.check_output(['/usr/bin/xattr', target], text=True).splitlines())
            files.append(target)
        check()
        def stamps():
            return [(p.read_bytes(), p.stat().st_ino, p.stat().st_mode, p.stat().st_mtime_ns) for p in files]
        before = stamps()
        plan = preview()
        self.assertFalse(plan['has_planned_changes'] or plan['has_executable_changes'])
        self.assertEqual(sorted(r['item_id'] for r in plan['plan'] if r['disposition'] == 'satisfied'), selected_ids)
        success(restore(plan))
        self.assertEqual(stamps(), before)
        if retain_startup:
            self.assertEqual({p: p.read_bytes() for p in retained}, retained)
            self.assertFalse((self.home / 'must-not-run').exists())
            self.assertFalse((self.home / '.macseed-shell-definitions.zsh').exists())
            self.assertTrue(all((held / name).read_bytes() == data.encode() for name, data in scripts.items()))
        else:
            self.assertEqual(source.read_bytes(), raw)
        print('PASS: original B4 fixtures, eight source Matches, eight verified, eight target Matches, repeat no-op')

    def test_independent_fourteen_definitions_portable_restore_and_check(self):
        def assert_information(data, *, preview=False):
            if preview:
                self.assertEqual([r for r in data['plan'] if r['item_id'] == 'scope'], [dict(
                    domain='shell-zsh', item_id='scope', action='none', disposition='information', reason='shell_activation_unknown')])
                self.assertEqual((data['warning_count'], data['error_count'], data['scope_warnings']), (0, 0, []))
                self.assertTrue(data['readiness']['ready'])
                self.assertFalse(data['has_planned_changes'] or data['has_executable_changes'])
            else:
                self.assertEqual(data['comparison']['verdict'], 'no_differences_detected')
                self.assertFalse(data['comparison']['also_incomplete'])
                self.assertEqual(data['comparison']['counts']['unresolved'], 0)
                coverage = next(r for r in data['records']['coverage_records']
                                if r['domain'] == 'shell-zsh' and r['item_id'] == 'scope')
                self.assertEqual((coverage['disposition'], coverage['source_status']), ('resolved', 'partial'))
                self.assertEqual(data['records']['diagnostics'], [dict(record_id=coverage['record_id'],
                    code='shell_activation_unknown', severity='info', phase='scope')])
        source, _, resources, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen)
            return
        (self.home / '.zshenv').unlink()
        (self.home / '.zprofile').write_bytes(b'eval "$(other-init)"\n')
        source.write_bytes(b'eval "$(fixture-init)"\nsource "$HOME/config/definitions"\n')
        definitions = [("alias command_%02d='unavailable-tool --flag'" % i).encode() for i in range(12)]
        definitions += [b'del() {\n for x in a b; do\n cat <<\'EOF\'\nprivate exact UTF-8 \xc3\xa9\nEOF\n done\n}',
                        b'vpncheck() { print "$MISSING_ENV"; }']
        leaf = self.home / 'config/definitions'; leaf.parent.mkdir(mode=0o700)
        raw = (b'export PATH="$HOME/bin:$PATH"\n' + b'\n'.join(definitions[:-1])
               + b'\nsource "$HOME/config/equivalent"\n' + definitions[-1] + b'\nsetopt AUTO_CD\n')
        leaf.write_bytes(raw); leaf.chmod(0o600)
        equivalent = self.home / 'config/equivalent'
        equivalent.write_bytes(definitions[-2] + b'\n'); equivalent.chmod(0o600)
        scan = self.prepare()
        self.assertEqual(scan['shell_functions']['status'], 'observed')
        self.assertEqual(scan['shell_functions']['codes'], ['unsupported_context'])
        inventory = next(r for r in scan['inventory'] if r['domain'] == 'shell-zsh')
        self.assertEqual(len(inventory['items']), 14)
        selection = dict(categories=[], items={'shell-zsh': sorted(r['item_id'] for r in inventory['items'])}, secure_identities=[])
        prepared = self.prepare(selection)
        # The second physical definition is not a second item or payload, but
        # its bytes, metadata and load occurrence still bind Prepare/Execute.
        for changed, code in ((definitions[-2] + b'\n# changed provenance\n', 'stale_prepared_capture'),
                              (b'del() { print changed; }\n', 'capture_functions_unavailable')):
            equivalent.write_bytes(changed)
            result, events = self.execute(prepared['prepared_capture_id'], selection)
            self.assertEqual(result.returncode, 2, events)
            self.assertEqual(events[-1]['data']['code'], code)
            self.assertFalse((self.root / 'captured.mbt').exists())
        equivalent.write_bytes(definitions[-2] + b'\n')
        scripts = self.home / 'Scripts'; scripts.mkdir(mode=0o700)
        (scripts / '.git').mkdir(mode=0o700)  # Source ownership must not prohibit a safe target copy.
        for name in ('first', 'second'):
            script = scripts / name
            script.write_bytes(b'#!/bin/sh\ntouch "$HOME/must-not-run"\n'); script.chmod(0o600)
        policy = dict(shell_script_policy='opaque-file-v5', shell_script_paths=[str(scripts / n) for n in ('first', 'second')])
        result, events = self.invoke_capture('capture_script_inspect', extra=dict(policy, scripts={}))
        self.assertEqual(result.returncode, 0, events)
        script_ids = sorted(r['id'] for r in events[-2]['data']['shell_script_candidates'])
        self.assertEqual(len(script_ids), 2)
        policy['shell_script_selection'] = script_ids
        result, events = self.invoke_capture(selection=selection, extra=policy)
        self.assertEqual(result.returncode, 0, events); prepared = events[-2]['data']
        result, events = self.invoke_capture('capture_execute', selection, dict(policy, destination=str(self.root / 'captured.mbt'),
            expected_prepared_capture_id=prepared['prepared_capture_id'], shell_script_ids=script_ids))
        self.assertEqual(result.returncode, 0, events)
        archive = self.root / 'captured.mbt'
        value = bundle.typed_shell(bundle.validate_archive(archive)); contract = bundle.shell_state_contract()
        saved_scripts = contract.script_value(value)['scripts']
        self.assertEqual(len(saved_scripts), 2)
        self.assertTrue(all(s['managed'] for s in saved_scripts))
        self.assertEqual([contract.content(value, r) for r in contract.declaration_order(value)], definitions)
        self.assertEqual(sum(r['key'] == 'del' for r in value._value['items']), 1)
        self.assertNotIn('config/equivalent', [r['path'] for r in value._value['sources']])
        self.assertNotIn(b'private exact', result.stdout + result.stderr)
        self.assertEqual(leaf.read_bytes(), raw)
        selected = dict(categories=[], items={'shell-zsh': sorted(selection['items']['shell-zsh'] + ['shell-script:' + key for key in script_ids])})
        source_before = {p: (p.read_bytes(), p.stat().st_ino, p.stat().st_mtime_ns)
                         for p in (source, leaf, equivalent, scripts / 'first', scripts / 'second')}
        result, events = self.function_core('environment_compare', archive)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['comparison']['counts']['matching'], 16)
        assert_information(events[-2]['data'])
        for _ in range(2):
            result, events = self.function_core('restore_prepare', archive, selection=selected, scripts=script_ids)
            self.assertEqual(result.returncode, 0, events)
            rows = [r for r in events[-2]['data']['plan'] if r['item_id'] in selected['items']['shell-zsh']]
            self.assertEqual(len(rows), 16)
            self.assertTrue(all(r['disposition'] == 'satisfied' and r['action'] == 'none' for r in rows))
            self.assertFalse(events[-2]['data']['has_executable_changes'])
            assert_information(events[-2]['data'], preview=True)
        self.assertEqual({p: (p.read_bytes(), p.stat().st_ino, p.stat().st_mtime_ns) for p in source_before}, source_before)
        source_home = self.home
        self.home = self.root / 'clean-target'; self.home.mkdir(mode=0o700)
        self.environment['HOME'] = str(self.home)
        (self.root / 'bin/sudo').write_text('#!/bin/bash\nexit 0\n')
        (self.project / 'bin').mkdir()
        shutil.copy2(ROOT / 'bin/bs', self.project / 'bin/bs')
        shutil.copy2(ROOT / 'scripts/install-bs.sh', self.project / 'scripts/install-bs.sh')
        (self.root / 'bin/bs').symlink_to(self.project / 'bin/bs')
        self.environment['BS_INSTALL_DIR'] = str(self.root / 'bin')
        result, events = self.function_core('bundle_inspect', archive)
        self.assertEqual(result.returncode, 0, events)
        rows = next(r for r in events[-2]['data']['restore_selection']['inventory'] if r['domain'] == 'shell-zsh')
        self.assertEqual({r['item_id'] for r in rows['items']}, set(selected['items']['shell-zsh']))
        one = dict(categories=[], items={'shell-zsh': [selection['items']['shell-zsh'][0]]})
        result, events = self.function_core('restore_prepare', archive, selection=one)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(sum(r['disposition'] == 'planned' for r in events[-2]['data']['plan']), 1)
        result, events = self.function_core('restore_prepare', archive, selection=selected, scripts=script_ids)
        self.assertEqual(result.returncode, 0, events); prepared = events[-2]['data']
        self.assertEqual(sum(r['disposition'] == 'planned' for r in prepared['plan']), 16)
        self.assertFalse(list(self.home.iterdir()))
        result, events = self.function_core('restore_execute', archive, selection=selected, scripts=script_ids,
                                            approvals=script_ids, prepared=prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        saved = self.home / '.macseed-shell-definitions.zsh'; startup = self.home / '.zshrc'
        self.assertEqual(saved.read_bytes(), b'# Macseed portable definitions 1\n' + b'\n'.join(definitions) + b'\n')
        self.assertEqual(startup.read_bytes(), b'source "$HOME/.macseed-shell-definitions.zsh"\n')
        self.assertFalse((self.home / 'config').exists())
        self.assertEqual(saved.read_bytes().count(b'del()'), 1)
        verified = events[-2]['data']['verification']['details']['verification_records']
        self.assertEqual(len(verified), 16); self.assertTrue(all(r['conformity'] == 'verified' for r in verified))
        for name in ('first', 'second'):
            self.assertEqual((self.home / 'Scripts' / name).read_bytes(), (scripts / name).read_bytes())
        result, events = self.function_core('environment_compare', archive)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['comparison']['counts']['matching'], 16)
        assert_information(events[-2]['data'])
        result, events = self.function_core('restore_prepare', archive, selection=selected, scripts=script_ids)
        self.assertEqual(result.returncode, 0, events); prepared = events[-2]['data']
        self.assertFalse(prepared['has_executable_changes'])
        assert_information(prepared, preview=True)
        stamps = [(p.stat().st_ino, p.stat().st_mtime_ns) for p in (saved, startup)]
        result, events = self.function_core('restore_execute', archive, selection=selected, scripts=script_ids, prepared=prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual([(p.stat().st_ino, p.stat().st_mtime_ns) for p in (saved, startup)], stamps)
        startup.write_bytes(b'# unrelated preserved\n')
        result, events = self.function_core('environment_compare', archive)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['comparison']['counts']['matching'], 2)
        result, events = self.function_core('restore_execute', archive, selection=selected, scripts=script_ids, prepared=prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertEqual(startup.read_bytes(), b'# unrelated preserved\n')
        startup.write_bytes(b'# unrelated preserved\ndel() { print conflict; }\n')
        result, events = self.function_core('restore_prepare', archive, selection=selected, scripts=script_ids)
        self.assertEqual(result.returncode, 0, events)
        self.assertTrue(any(r['disposition'] == 'conflict' for r in events[-2]['data']['plan']))
        self.assertEqual(leaf.read_bytes(), raw)
        self.assertFalse((source_home / 'executed').exists())
        self.assertFalse((self.home / 'must-not-run').exists())
        print('QUALIFICATION: active 14 definitions + 2 consented Scripts; source Check/Preview, portable Restore/Verify/Check/no-op; conflicts and freshness')

    def test_functions_capture_restore_verify_check_subset_repeat_and_conflict(self):
        source, original, resources, chosen = self.functions_fixture()
        if not self.functions_enforced:
            self.assert_functions_unavailable(chosen)
            return
        source_home = self.home
        all_functions = dict(chosen, items={'shell-zsh': [*chosen['items']['shell-zsh'], bundle.shell_state_contract().identity('function', 'ordinary')]})
        prepared = self.prepare(all_functions)
        result, events = self.execute(prepared['prepared_capture_id'], all_functions)
        self.assertEqual(result.returncode, 0, events)
        archive = self.root / 'captured.mbt'
        # Check must preserve the same authenticated Desktop launch context.
        app = self.root / 'Prepared.app'
        resources.parent.parent.rename(app)
        self.environment['MACSEED_DESKTOP_BUNDLE'] = str(app)
        self.home = self.root / 'destination'; self.home.mkdir(mode=0o700)
        self.environment['HOME'] = str(self.home)
        (self.root / 'bin/sudo').write_text('#!/bin/bash\nexit 0\n')
        (self.project / 'bin').mkdir()
        shutil.copy2(ROOT / 'bin/bs', self.project / 'bin/bs')
        shutil.copy2(ROOT / 'scripts/install-bs.sh', self.project / 'scripts/install-bs.sh')
        (self.root / 'bin/bs').symlink_to(self.project / 'bin/bs')
        self.environment['BS_INSTALL_DIR'] = str(self.root / 'bin')
        selection = {k: chosen[k] for k in ('categories', 'items')}
        result, events = self.function_core('bundle_inspect', archive)
        self.assertEqual(result.returncode, 0, events)
        self.assertTrue(events[-2]['data']['restore_supported'])
        rows = next(r for r in events[-2]['data']['restore_selection']['inventory'] if r['domain'] == 'shell-zsh')
        self.assertEqual({r['item_id'] for r in rows['items']}, set(all_functions['items']['shell-zsh']))
        target = self.home / '.zshrc'
        target.write_bytes(b'# target preserved\nother() { :; }\n'); target.chmod(0o600)
        before = target.read_bytes()
        result, events = self.function_core('environment_compare', archive)
        self.assertEqual(result.returncode, 0, events)
        self.assertTrue(all(r['comparison_kind'] == 'missing' for r in events[-2]['data']['comparison_records']
                            if r['item_id'].startswith('shell-function:')), events)
        self.assertEqual(target.read_bytes(), before)
        result, events = self.function_core('restore_prepare', archive, selection=selection)
        self.assertEqual(result.returncode, 0, events)
        plan = events[-2]['data']
        self.assertEqual([(r['item_id'], r['disposition']) for r in plan['plan'] if r['item_id'] != 'scope'],
                         [(chosen['items']['shell-zsh'][0], 'planned')])
        self.assertEqual(target.read_bytes(), before)
        result, events = self.function_core('restore_execute', archive, selection=selection, prepared=plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        saved = bundle.typed_shell(bundle.validate_archive(archive))
        item = next(r for r in saved._value['items'] if r['key'] == 'complex')
        data = original[slice(*item['details']['span'])]
        self.assertEqual(target.read_bytes(), before + data + b'\n')
        self.assertNotIn(b'ordinary()', target.read_bytes())
        verified = events[-2]['data']['verification']['details']['verification_records']
        self.assertTrue(any(r['item_id'] == item['id'] and r['predicate'] == 'function_definition' and r['conformity'] == 'verified' for r in verified), verified)
        # Check the selected Bundle and the complete captured Bundle independently.
        files = bundle.validate_archive(archive)
        selected_stage = self.root / 'selected'
        for name, raw in files.items(): bundle.write_file(selected_stage / name, raw)
        bundle.select_shell_aliases(selected_stage, [item['id']])
        selected = self.root / 'selected.mbt'; bundle.pack(selected_stage, selected, str(source_home))
        result, events = self.function_core('environment_compare', selected)
        self.assertEqual(result.returncode, 0, events)
        compared = events[-2]['data']
        self.assertTrue(any(r['item_id'] == item['id'] and r['comparison_kind'] == 'matching' for r in compared['comparison_records']), compared)
        self.assertEqual(compared['shell_functions']['activation'], 'unknown')
        result, events = self.function_core('restore_prepare', archive, selection=selection)
        self.assertEqual(result.returncode, 0, events)
        plan = events[-2]['data']; stamp = (target.stat().st_ino, target.stat().st_mtime_ns)
        self.assertFalse(plan['has_executable_changes'])
        result, events = self.function_core('restore_execute', archive, selection=selection, prepared=plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual((target.stat().st_ino, target.stat().st_mtime_ns), stamp)
        # Fresh approval is required after any target change, even an inert comment.
        target.write_bytes(target.read_bytes() + b'# changed\n')
        result, events = self.function_core('restore_execute', archive, selection=selection, prepared=plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events); self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        target.write_bytes(b'complex() { print conflict; }\n'); conflict = target.read_bytes()
        result, events = self.function_core('restore_prepare', archive, selection=selection)
        self.assertEqual(result.returncode, 0, events); plan = events[-2]['data']
        self.assertTrue(any(r['disposition'] == 'conflict' for r in plan['plan']))
        result, events = self.function_core('restore_execute', archive, selection=selection, prepared=plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertFalse(events[-1]['data']['publication_started'])
        self.assertEqual(target.read_bytes(), conflict)
        result, events = self.function_core('environment_compare', selected)
        self.assertEqual(result.returncode, 0, events)
        self.assertTrue(any(r['item_id'] == item['id'] and r['comparison_kind'] == 'differing'
                            for r in events[-2]['data']['comparison_records']), events)
        self.assertEqual(target.read_bytes(), conflict)
        self.assertEqual(source.read_bytes(), original)
        self.assertFalse((source_home / 'executed').exists()); self.assertFalse((self.home / 'executed').exists())

    def test_functions_restore_check_fail_closed_and_cancellation(self):
        source, _, _, _ = self.functions_fixture()
        (self.home / '.zshenv').unlink()
        c = bundle.shell_state_contract()
        data = b'demo() { touch "$HOME/executed"; }'
        record = c.source_record('.zshrc', data)
        loads = []
        for context in ('interactive', 'interactive-login'):
            row = dict(source=record['id'], parent=None, order=len(loads), context=context,
                       entry='zshrc', condition='unknown', site=None)
            row['id'] = c.load_identity(row); loads.append(row)
        item = dict(id=c.identity('function', 'demo'), kind='function', key='demo', source=record['id'],
            loads=[r['id'] for r in loads], details=dict(span=[0, len(data)], name=[0, 4],
                body=[data.index(b'{'), len(data)], parser_profile='zsh-default-1'))
        raw, payloads = c.encode(c.assemble([record], loads, [item], [], {item['id']: data}))
        blueprint = (self.stage / 'blueprint.conf').read_bytes().replace(b'shell-zsh="false"', b'shell-zsh="true"')
        (self.stage / 'blueprint.conf').write_bytes(blueprint.replace(b'Projects\n', b''))
        bundle.write_file(self.stage / c.SNAPSHOT, raw)
        for name, content in payloads.items(): bundle.write_file(self.stage / name, content)
        archive = self.root / 'restore.mbt'; bundle.pack(self.stage, archive, str(self.home))
        selection = dict(categories=[], items={'shell-zsh': [item['id']]})
        for content, mode in ((b'# safe\n', 0o666), (b'source "$HOME/$dynamic"\n', 0o600)):
            source.write_bytes(content); source.chmod(mode)
            result, events = self.function_core('restore_prepare', archive, selection=selection)
            self.assertEqual(result.returncode, 0, events); plan = events[-2]['data']
            self.assertTrue(any(r['item_id'] == item['id'] and r['disposition'] == 'blocked' for r in plan['plan']), events)
            result, events = self.function_core('restore_execute', archive, selection=selection, prepared=plan['prepared_plan_id'])
            self.assertEqual(result.returncode, 2, events)
            self.assertFalse(events[-1]['data']['publication_started'])
            result, events = self.function_core('environment_compare', archive)
            self.assertEqual(result.returncode, 0, events)
            self.assertTrue(any(r['item_id'] == item['id'] and r['comparison_kind'] == 'unverified'
                                for r in events[-2]['data']['comparison_records']), events)
            self.assertEqual(source.read_bytes(), content)
        source.chmod(0o600); source.write_bytes(b'# safe\n')
        # Ignore Foundation constraints only in the disposable Core copy. The
        # production gate must refuse before reading HOME or launching the parser.
        caller = self.project / 'modules/shell/parser_client.py'
        with caller.open('a') as stream:
            stream.write('''
_fixture_launch = _Task._launch
def _fixture_ignored_constraint(task):
    task.api.send(task.task, 'setLaunchRequirementData:', None, (C.c_void_p,),
                  (task.api.send(task.api.cls('NSData'), 'data'),))
    _fixture_launch(task)
_Task._launch = _fixture_ignored_constraint
''')
        result, events = self.function_core('restore_prepare', archive, selection=selection)
        self.assertEqual(result.returncode, 0, events); plan = events[-2]['data']
        self.assertTrue(any(r['reason'] == 'shell_function_functions_unavailable' for r in plan['plan']), events)
        result, events = self.function_core('restore_execute', archive, selection=selection, prepared=plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events); self.assertFalse(events[-1]['data']['publication_started'])
        result, events = self.function_core('environment_compare', archive)
        self.assertEqual(result.returncode, 0, events)
        self.assertTrue(any(r['code'] == 'shell_function_functions_unavailable' for r in events[-2]['data']['records']['diagnostics']), events)
        # Exercise Core's existing cancellation owner while parser preflight is
        # pending, before any target or generated configuration publication.
        marker = self.private_temp / 'entered'
        with caller.open('a') as stream:
            stream.write("\ndef _fixture_pending(self, **kwargs):\n    Path(" + repr(str(marker)) + ").touch()\n    time.sleep(30)\nParser.preflight = _fixture_pending\n")
        request = dict(protocol_version=1, operation_id='cancel-functions', operation='restore_prepare',
            parameters=dict(path=str(archive), disabled_groups=[], include_secure=False, selection=selection))
        process = subprocess.Popen(['bash', str(self.project / 'modules/core/application-interface/core.sh')],
            cwd=self.project, env=self.environment, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        try:
            process.stdin.write(json.dumps(request).encode()); process.stdin.close(); process.stdin = None
            deadline = time.monotonic() + 15
            while not marker.exists() and process.poll() is None and time.monotonic() < deadline: time.sleep(.02)
            self.assertTrue(marker.exists())
            process.send_signal(signal.SIGTERM)
            stdout, stderr = process.communicate(timeout=CONTROL_SECONDS)
            self.assertEqual(process.returncode, 130, stdout + stderr)
            self.assertEqual(json.loads(stdout.splitlines()[-1])['data']['code'], 'cancelled')
            self.assertNotIn(str(self.home).encode(), stdout + stderr)
        finally:
            stop_core(process)
            marker.unlink(missing_ok=True)
        self.assertEqual(source.read_bytes(), b'# safe\n')
        self.assertFalse((self.home / 'executed').exists())
        self.assertFalse(list(self.home.glob('.macseed-shell-*')))
        self.assertFalse((self.project / 'config/generated').exists())

    def test_shell_capture_counts_distinguish_aliases_and_saved_files(self):
        self.fixture(shell=True)
        directory = self.home / 'Scripts'; directory.mkdir(mode=0o700)
        paths = [directory / name for name in ('linked', 'independent-one', 'independent-two')]
        for path in paths:
            path.write_bytes(b'#!/bin/sh\necho fixture\n'); path.chmod(0o700)
        (self.home / '.zshrc').write_text("alias linked='$HOME/Scripts/linked'\n" + ''.join(
            f"alias independent_{index}='pwd'\n" for index in range(11)))
        contract = bundle.shell_contract(); recovery = contract.recovery_contract()
        linked = recovery.script_id('Scripts/linked')
        all_scripts = {recovery.script_id('Scripts/' + path.name) for path in paths}
        policy = dict(shell_script_policy='opaque-file-v5', shell_script_paths=list(map(str, paths)))
        result, events = self.invoke_capture('capture_script_inspect', extra=dict(policy, scripts={}))
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual({row['id'] for row in events[-2]['data']['shell_script_candidates']}, all_scripts)
        for label, aliases, scripts in [('aliases', True, set()), ('scripts', False, all_scripts),
                                        ('linked', True, {linked}), ('three', True, all_scripts),
                                        ('duplicate', True, {linked}), ('neither', False, set())]:
            with self.subTest(selection=label):
                categories = ['homebrew-packages'] + (['shell-zsh'] if aliases else [])
                chosen = dict(categories=categories, items={}, secure_identities=[])
                selected = dict(policy, shell_script_selection=sorted(scripts), shell_script_paths=[
                    str(path) for path in paths if recovery.script_id('Scripts/' + path.name) in scripts])
                if not scripts: selected.pop('shell_script_paths')
                if label == 'duplicate': selected['shell_script_paths'] += [str(directory) + '/./linked']
                result, events = self.invoke_capture(selection=chosen, extra=selected)
                self.assertEqual(result.returncode, 0, (label, events))
                prepared = events[-2]['data']
                self.assertEqual(prepared['summary'], dict(selected_domains=1 + int(aliases) + bool(scripts),
                    selected_items=1 + (12 if aliases else 0) + len(scripts), secure_identity_count=0))
                destination = self.root / (label + '.mbt')
                result, events = self.invoke_capture('capture_execute', chosen, dict(selected,
                    shell_script_ids=sorted(scripts), destination=str(destination),
                    expected_prepared_capture_id=prepared['prepared_capture_id']))
                self.assertEqual(result.returncode, 0, events)
                saved = bundle.validate_archive(destination)
                shell = bundle.shell_aliases(saved['generated/shell/zshrc.snapshot'], saved) if 'generated/shell/zshrc.snapshot' in saved else None
                alias_ids = {contract.identity(row['name']) for row in shell['aliases']} if shell else set()
                file_ids = {recovery.file_identity(row['path']) for row in shell['scripts']} if shell else set()
                self.assertTrue(alias_ids.isdisjoint(file_ids))
                self.assertEqual(len(alias_ids), 12 if aliases else 0)
                self.assertEqual(file_ids, {'shell-script:' + key for key in scripts})
                self.assertEqual(prepared['summary']['selected_items'], 1 + len(alias_ids | file_ids))
                publication = events[-2]['data']['bundle']
                self.assertEqual({row['id'] for row in publication.get('shell_script_candidates', [])}, scripts)
                # The publication still exposes the same physical Restore counts;
                # Capture's functional projection also uses the saved file identities.
                expected_physical = (12 if aliases else 0) + len(scripts - ({linked} if aliases else set()))
                self.assertEqual(publication['selected_item_counts'].get('shell-zsh', 0), expected_physical)
                self.assertEqual(publication, bundle.inspect_bundle(destination, str(self.home)))

    def test_secure_execute_manifest_binds_both_shell_selections(self):
        recovery = bundle.shell_contract().recovery_contract()
        private = self.root / 'secure-manifest'
        private.mkdir(mode=0o700)
        manifest = private / recovery.REQUEST_NAME
        scripts = [f'{i:064x}' for i in range(128)]
        items = [f'shell-{kind}:{i:064x}' for kind in ('alias', 'variable') for i in range(256)]
        items += ['shell-script:' + key for key in scripts]

        def expand(operation='restore_execute', *, nested=None, inner=None, outer=None, secure=True):
            fields = dict(shell_items=items, comparison_shell_items=items if nested is None else nested,
                          shell_script_ids=scripts, shell_script_selection=scripts)
            raw = json.dumps(dict(operation_id='mixed', version=5, parameters=fields)).encode()
            manifest.write_bytes(raw)
            manifest.chmod(0o600)
            def selection(values):
                return dict(categories=['workspace-folders'], items={} if values is None else {'shell-zsh': values})
            params = dict(script_manifest=hashlib.sha256(raw).hexdigest(), selection=selection(outer),
                          include_secure=secure, secure_comparison=dict(selection=selection(inner)))
            request = dict(operation=operation, operation_id='mixed', parameters=params)
            with patch.dict(os.environ, TMPDIR=str(private)):
                recovery.expand_request(request, max_declarations=bundle.shell_state_contract().MAX_DECLARATIONS)
            return params

        result = expand()
        self.assertEqual(result['selection']['items']['shell-zsh'], items)
        self.assertEqual(result['secure_comparison']['selection'], result['selection'])
        self.assertEqual(result['shell_script_ids'], scripts)
        self.assertEqual(result['shell_script_selection'], scripts)
        for change in (dict(operation='restore_prepare'), dict(operation='secure_restore_compare'),
                       dict(operation='capture_execute'), dict(secure=False), dict(inner=[]), dict(outer=[]),
                       dict(nested=items[:-1]), dict(nested=items[::-1]), dict(nested=[])):
            with self.assertRaises(ValueError):
                expand(**change)

    def test_restore_manifest_typed_selection_bounds(self):
        recovery = bundle.shell_contract().recovery_contract()
        state = bundle.shell_state_contract()
        private = self.root / 'typed-request'
        private.mkdir(mode=0o700)
        manifest = private / recovery.REQUEST_NAME

        def expand(items, operation='restore_prepare'):
            raw = json.dumps(dict(operation_id='boundary', version=5, parameters=dict(shell_items=items))).encode()
            manifest.write_bytes(raw)
            manifest.chmod(0o600)
            selection = dict(categories=[], items={})
            request = dict(operation=operation, operation_id='boundary', parameters=dict(
                script_manifest=hashlib.sha256(raw).hexdigest(), selection=selection))
            with patch.dict(os.environ, TMPDIR=str(private)):
                recovery.expand_request(request, max_declarations=state.MAX_DECLARATIONS)
            return selection['items']['shell-zsh']

        aliases = [f'shell-alias:{i:064x}' for i in range(256)]
        variables = [f'shell-variable:{i:064x}' for i in range(256)]
        files = [f'shell-script:{i:064x}' for i in range(128)]
        maximum = aliases + variables + files
        for items in (aliases + files, aliases + variables, maximum):
            self.assertEqual(expand(items), items)
        for items in (maximum + ['shell-function:' + 'a' * 64], aliases + variables + ['shell-variable:' + 'a' * 64],
                      aliases + variables[:1] + files + ['shell-script:' + 'a' * 64],
                      aliases + variables + ['shell-alias:' + 'a' * 64], maximum[:-1] + ['invalid'],
                      maximum[:-1] + maximum[:1]):
            with self.subTest(last=items[-1]), self.assertRaises(ValueError):
                expand(items)
        with self.assertRaises(ValueError):
            expand(maximum, 'capture_prepare')

    def test_v5_request_manifest_maximum_selection_and_fail_closed(self):
        self.fixture(shell=True)
        directory = self.home / 'Scripts'; directory.mkdir(mode=0o700)
        paths = []
        for index in range(128):
            path = directory / f'file-{index:03}.sh'
            path.write_bytes(b'echo fixture\n'); path.chmod(0o600); paths.append(str(path))
        private = self.root / 'scripts-request'; private.mkdir(mode=0o700)
        control = private / 'shell-scripts-request.json'
        self.environment['TMPDIR'] = str(private)
        request = dict(protocol_version=1, operation_id='scripts-maximum', operation='capture_script_inspect',
                       parameters=dict(shell_script_policy='opaque-file-v5'))
        fields = dict(scripts={}, shell_script_paths=paths)
        def invoke(body, mode=0o600):
            control.write_bytes(body); control.chmod(mode)
            request['parameters']['script_manifest'] = hashlib.sha256(body).hexdigest()
            result = self.run_core(request)
            return result, [json.loads(line) for line in result.stdout.splitlines()]
        raw = json.dumps(dict(version=5, operation_id=request['operation_id'], parameters=fields)).encode()
        self.assertGreater(len(raw), 4096)
        result, events = invoke(raw)
        self.assertEqual(result.returncode, 0, events)
        data = events[-2]['data']
        self.assertEqual(len(data['shell_script_candidates']), 128)
        self.assertTrue(all(row['status'] == 'qualified' for row in data['scripts']))
        # Bound actual maximum request metadata, with UTF-8 JSON escaping included.
        maximum = dict(shell_script_paths=['/' + 'a' * 1019 + str(i).zfill(4) for i in range(128)],
            shell_script_ids=[row['id'] for row in data['scripts']], shell_script_selection=[row['id'] for row in data['scripts']],
            scripts={row['id']: row['observation_id'] for row in data['scripts']}, shell_items=['shell-alias:' + str(i).zfill(64) for i in range(384)])
        self.assertLess(len(json.dumps(dict(version=5, operation_id='x'*64, parameters=maximum)).encode()), 262144)
        bad = [raw + b' ' * 262144,
               json.dumps(dict(version=5, operation_id='another-operation', parameters=fields)).encode(),
               json.dumps(dict(version=5, operation_id=request['operation_id'], parameters=dict(fields, shell_script_paths=paths + [paths[0]]))).encode(),
               json.dumps(dict(version=5, operation_id=request['operation_id'], parameters=dict(fields, destination='/tmp/unrelated'))).encode()]
        for body in bad:
            result, events = invoke(body)
            self.assertEqual(result.returncode, 2, events)
            self.assertEqual(events[-1]['data']['code'], 'invalid_request')
        result, events = invoke(raw, 0o644)
        self.assertEqual(result.returncode, 2, events)
        control.unlink(); control.symlink_to(directory / 'file-000.sh')
        result = self.run_core(request)
        self.assertEqual(result.returncode, 2)

    def setUp(self):
        fixtures.RestorePrepareTests.setUp(self)
        self.root = self.root.resolve()
        self.project = self.project.resolve()
        self.home = self.home.resolve()
        self.environment['HOME'] = str(self.home)
        self.environment['PATH'] = str(self.root / 'bin') + ':/usr/bin:/bin:/usr/sbin:/sbin'
        (self.root / 'bin/sw_vers').write_text('#!/bin/bash\necho 26.7.1\n')


    def fixture(self, real=False, workspace=False, ssh=False, shell=False, git=False):
        (self.project / 'scripts').mkdir(exist_ok=True)
        shutil.copy2(ROOT / 'scripts/ssh-identity-migrate.sh', self.project / 'scripts/ssh-identity-migrate.sh')
        self.home.chmod(0o700)
        brew = self.root / 'bin/brew'
        brew.write_text('''#!/bin/bash
case "$*" in
 "list --formula"|"list --formula --full-name"|"list --formula --installed-on-request") [[ "${CAPTURE_FAIL:-}" != true ]] || exit 2; printf '%s\\n' "${CAPTURE_ITEM:-fixture-formula}" ;;
 --version) echo 'Homebrew 7.0.7' ;;
 help\\ *) echo "$2 --formula --cask --full-name --json --appdir" ;;
 "info --json=v2 --installed --cask") echo '{"casks":[]}' ;;
 "list --cask") exit 0 ;;
 --prefix) echo /opt/homebrew ;;
 *) exit 2 ;;
esac
''')
        brew.chmod(0o700)
        for tool in ('code', 'mas'):
            path = self.root / 'bin' / tool
            path.write_text('#!/bin/bash\nexit 2\n')
            path.chmod(0o700)
        if not real:
            entry = self.project / 'bootstrap.sh'
            marker = 'source modules/discovery/workspace.sh\n'
            disabled = ('discover_git', 'discover_ssh_configuration', 'discover_zsh',
                        'export_vscode_settings', 'discover_workspace', 'export_finder_settings',
                        'export_dock_settings', 'export_windows_settings', 'export_keyboard_settings',
                        'export_trackpad_settings', 'export_screenshots_settings')
            entry.write_text(entry.read_text().replace(marker, marker + '\n'.join(
                name + '() { return 1; }' for name in disabled
                if not (workspace and name == 'discover_workspace')
                and not (git and name == 'discover_git')
                and not (ssh and name == 'discover_ssh_configuration')
                and not (shell and name == 'discover_zsh')) + '\n'))
        self.selection = {'categories': ['homebrew-packages'], 'items': {}, 'secure_identities': []}

    def invoke_capture(self, operation='capture_prepare', selection=None, extra=None, channel=None):
        request = {'protocol_version': 1, 'operation_id': 'capture-test', 'operation': operation,
                   'parameters': {'selection': selection}}
        request['parameters'].update(extra or {})
        if operation == 'capture_script_inspect': request['parameters'].pop('selection')
        result = self.run_core(request, channel)
        return result, [json.loads(line) for line in result.stdout.splitlines()]

    def run_core(self, request, channel=None):
        timeout = (INSPECTION_SECONDS if request['operation'] in ('bundle_inspect', 'capture_script_inspect')
                   else CORE_OPERATION_SECONDS)
        command = ['bash', str(self.project / 'modules/core/application-interface/core.sh')]
        kwargs = {}
        if channel is not None:
            command += ['--secure-fd', str(channel)]
            kwargs['pass_fds'] = (channel,)
        child = subprocess.Popen(command, cwd=self.project, env=self.environment, stdin=subprocess.PIPE,
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, **kwargs)
        try:
            stdout, stderr = child.communicate(json.dumps(request).encode(), timeout=timeout)
            return subprocess.CompletedProcess(command, child.returncode, stdout, stderr)
        except subprocess.TimeoutExpired:
            raise TimeoutError(f"{request['operation']} exceeded its {timeout}s test deadline") from None
        finally:
            stop_core(child)

    def prepare(self, selection=None):
        status, events = self.invoke_capture(selection=selection)
        self.assertEqual(status.returncode, 0, events)
        self.assertEqual(sum(row['type'] in ('completed', 'failed') for row in events), 1)
        return events[-2]['data']

    def execute(self, prepared, selection=None, destination=None):
        return self.invoke_capture('capture_execute', selection or self.selection,
                                   {'expected_prepared_capture_id': prepared,
                                    'destination': str(destination or self.root / 'captured.mbt')})

    def ssh_fixture(self, suffix=b''):
        self.fixture(ssh=True)
        directory = self.home / '.ssh'
        directory.mkdir(mode=0o700)
        target = directory / 'config'
        target.write_bytes(b'Host github\n HostName github.invalid\n User git\n Port 22\n'
                           b'Host production\n HostName production.invalid\n User deploy\n' + suffix)
        target.chmod(0o600)
        return target

    def test_git_profile_capture_default_full_narrow_and_stale(self):
        self.fixture(git=True)
        self.environment.update(GIT_CONFIG_NOSYSTEM='1', XDG_CONFIG_HOME=str(self.home / '.config'))
        root = self.home / '.gitconfig'
        root.write_text('[user]\n name = Default\n email = default@example.invalid\n'
                        '[includeIf "gitdir:~/Work/"]\n path = ~/.gitconfig-work\n'
                        '[includeIf "gitdir:~/Personal/"]\n path = .gitconfig-personal\n')
        for role in ('work', 'personal'):
            (self.home / ('.gitconfig-' + role)).write_text(
                f'# excluded comment\n[user]\n name = {role}\n email = {role}@example.invalid\n')
        selected = dict(categories=['git-configuration'], items={}, secure_identities=[])
        full = self.prepare(selected)
        row = next(r for r in full['inventory'] if r['domain'] == 'git-configuration')
        self.assertEqual({i['item_id']: i['label'] for i in row['items']}, {
            'macseed.personalProfile': 'Personal Identity', 'macseed.workProfile': 'Work Identity',
            'user.name': 'user.name', 'user.email': 'user.email'})
        for selection, keys in [(selected, {i['item_id'] for i in row['items']}),
                                (dict(categories=[], items={'git-configuration': ['macseed.workProfile']},
                                      secure_identities=[]), {'macseed.workProfile'})]:
            prepared = self.prepare(selection)
            archive = self.root / (str(len(keys)) + '.mbt')
            result, events = self.execute(prepared['prepared_capture_id'], selection, archive)
            self.assertEqual(result.returncode, 0, events)
            files = bundle.validate_archive(archive)
            self.assertEqual(bundle.validate_git(files), {'git-configuration': 3})
            contract = bundle.git_contract()
            records = contract.records(files['generated/git.conf'])
            self.assertEqual(set(records), keys)
            self.assertEqual(contract.profiles.decode('macseed.workProfile', records['macseed.workProfile']),
                             [0, 'Work', '.gitconfig-work', 'work', 'work@example.invalid'])
            self.assertNotIn(b'excluded comment', archive.read_bytes())
            self.assertNotIn(b'work@example.invalid', result.stdout + result.stderr)
        (self.home / '.gitconfig-work').write_text('[user]\n name = Changed\n email = work@example.invalid\n')
        result, _ = self.execute(full['prepared_capture_id'], selected)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.root / 'captured.mbt').exists())

    def test_git_practical_capture_relationships(self):
        self.fixture(git=True)
        self.environment.update(GIT_CONFIG_NOSYSTEM='1', XDG_CONFIG_HOME=str(self.home / '.config'))
        contract = bundle.git_contract()
        prefs = contract.preferences
        # The runner image provides a current Git alongside Apple's system Git.
        # Bind just Git into this isolated PATH; keep every other fixture tool in place.
        candidates = (shutil.which('git'), '/usr/bin/git', '/opt/homebrew/bin/git', '/usr/local/bin/git')
        path_git = next((git for git in dict.fromkeys(candidates) if git and os.access(git, os.X_OK)
                         and prefs.subsection_alias_supported(git)), None)
        self.assertIsNotNone(path_git, 'this fixture requires Git with native subsection aliases')
        (self.root / 'bin/git').symlink_to(Path(path_git).resolve(strict=True))
        alias = prefs.alias_id('alias.Équipe Paris.command')
        config = ['[alias "Équipe Paris"]', 'command = log --graph --oneline -12',
                  '[alias]', 'unsafe = !never-run', '[credential]', 'helper =', 'helper = osxkeychain',
                  '[core]', 'attributesFile = ~/Rules/team.gitattributes', '[sequence]', 'editor = vim',
                  '[pager]', 'log = false', '[diff]', 'tool = vimdiff', '[merge]', 'tool = vimdiff',
                  '[user]', 'name = Default']
        rules = self.home / 'Rules/team.gitattributes'
        rules.parent.mkdir()
        rules.write_bytes(b'*.txt text=auto eol=lf\r\n')
        keys = {alias, 'macseed.credentials', 'macseed.sequenceEditor', 'macseed.pagers',
                'macseed.diffTool', 'macseed.mergeTool', 'macseed.globalAttributes', 'user.name'}
        for scope in ('Studio', 'Travel', 'Client'):
            fragment = '.config/git/' + scope + '.inc'
            config.extend([f'[includeIf "gitdir:~/{scope}/"]', f'path = ~/{fragment}'])
            target = self.home / fragment
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(contract.profiles.fragment(scope, scope.lower() + '@example.invalid'))
            keys.add(contract.profiles.key_for(contract.profiles.role_of(fragment)))
        (self.home / '.gitconfig').write_text('\n'.join(config) + '\n')
        full = dict(categories=['git-configuration'], items={}, secure_identities=[])
        plan = self.prepare(full)
        inventory = next(r for r in plan['inventory'] if r['domain']=='git-configuration')
        self.assertEqual(inventory['reason'], 'source_partial')
        labels = {i['item_id']: i['label'] for i in inventory['items']}
        self.assertEqual(set(labels), keys)
        self.assertEqual(labels[alias], 'Alias: Équipe Paris')
        self.assertIn('Identity: Studio', labels.values())
        for selection, expected in ((full, keys), (dict(categories=[], items={'git-configuration':[alias]},
                                                          secure_identities=[]), {alias})):
            prepared = plan if selection == full else self.prepare(selection)
            archive = self.root / (str(len(expected)) + '.mbt')
            result, events = self.execute(prepared['prepared_capture_id'], selection, archive)
            self.assertEqual(result.returncode, 0, events)
            files = bundle.validate_archive(archive)
            self.assertEqual(bundle.validate_git(files), {'git-configuration':4})
            data = contract.records(files['generated/git.conf'])
            self.assertEqual(set(data), expected)
            self.assertEqual(prefs.decode(alias,data[alias])[0], [['alias.Équipe Paris.command','log --graph --oneline -12']])
            if selection == full:
                self.assertEqual(prefs.decode('macseed.credentials',data['macseed.credentials'])[0],
                                 [['credential.helper',''],['credential.helper','osxkeychain']])
                self.assertEqual(contract.ignore.decode(data['macseed.globalAttributes'],'attributes')[1], rules.read_bytes())

    def test_everyday_git_capture_selection_and_content_freshness(self):
        self.fixture(git=True)
        self.environment.update(GIT_CONFIG_NOSYSTEM='1', XDG_CONFIG_HOME=str(self.home / '.config'))
        target = self.home / '.gitignore_global'
        target.write_bytes(b'*.tmp\r\n!keep.tmp')
        (self.home / '.gitconfig').write_text('[core]\n excludesFile = ~/.gitignore_global\n'
            '[alias]\n st = status -sb\n co = !private-alias-command\n'
            '[fetch]\n prune = true\n[user]\n name = Fixture\n'
            '[credential]\n helper = private-credential-reference\n')
        secret = 'ghp_' + 'x' * 24
        with (self.home / '.gitconfig').open('a') as source:
            source.write('[user]\n email = ' + secret + '\n')
        selected = dict(categories=['git-configuration'], items={}, secure_identities=[])
        full = self.prepare(selected)
        row = next(row for row in full['inventory'] if row['domain'] == 'git-configuration')
        self.assertEqual({entry['item_id'] for entry in row['items']},
                         {'macseed.globalIgnore', 'alias.st', 'fetch.prune', 'user.name'})
        self.assertEqual(next(item['label'] for item in row['items'] if item['item_id'] == 'macseed.globalIgnore'),
                         'Global Ignore Rules')
        target.write_bytes(b'# fixture\n*.tmp\r\n!keep.tmp')
        result, events = self.execute(full['prepared_capture_id'], selected)
        self.assertEqual(result.returncode, 2, events)
        self.assertFalse((self.root / 'captured.mbt').exists())
        for keys, expected in ((['user.name'], {}), (['alias.st', 'macseed.globalIgnore'], {'git-configuration': 2})):
            chosen = dict(categories=[], items={'git-configuration': keys}, secure_identities=[])
            plan = self.prepare(chosen)
            destination = self.root / (keys[0] + '.mbt')
            result, events = self.execute(plan['prepared_capture_id'], chosen, destination)
            self.assertEqual(result.returncode, 0, events)
            files = bundle.validate_archive(destination)
            contract = bundle.git_contract()
            records = contract.records(files['generated/git.conf'])
            self.assertEqual(set(records), set(keys))
            self.assertEqual(bundle.validate_git(files), expected)
            if 'macseed.globalIgnore' in records:
                self.assertEqual(contract.ignore.decode(records['macseed.globalIgnore']), ('dot', target.read_bytes()))
            for private in (b'private-alias-command', b'private-credential-reference', b'!keep.tmp', secret.encode()):
                self.assertNotIn(private, result.stdout + result.stderr)
                self.assertNotIn(private, files['generated/git.conf'])

    def test_legacy_shell_category_capture_with_script_policy(self):
        self.fixture(shell=True)
        target = self.home / '.zshrc'
        original = b'export EDITOR=vi\n'
        target.write_bytes(original); target.chmod(0o600)
        before = target.stat()
        chosen = dict(categories=['shell-zsh'], items={}, secure_identities=[])
        for policy in ({}, dict(shell_script_policy='opaque-file-v5')):
            with self.subTest(policy=policy):
                status, events = self.invoke_capture(selection=chosen, extra=policy)
                self.assertEqual(status.returncode, 0, events)
                prepared = events[-2]['data']
                row = next(row for row in prepared['inventory'] if row['domain'] == 'shell-zsh')
                self.assertEqual((row['status'], row['selection_mode'], row['items']), ('present', 'category', []))
                self.assertEqual(prepared['summary'], dict(selected_domains=1, selected_items=0, secure_identity_count=0))
                self.assertNotIn('shell_scripts', prepared)
                destination = self.root / ('legacy-policy.mbt' if policy else 'legacy.mbt')
                status, events = self.invoke_capture('capture_execute', chosen, dict(policy,
                    destination=str(destination), expected_prepared_capture_id=prepared['prepared_capture_id']))
                self.assertEqual(status.returncode, 0, events)
                saved = bundle.validate_archive(destination)
                self.assertTrue(saved['generated/shell/zshrc.snapshot'].startswith(b'MBT-ZSHRC-1\nstatus=eligible\n'))
                self.assertIsNone(bundle.shell_aliases(saved['generated/shell/zshrc.snapshot']))
                self.assertFalse(any(bundle.script_member(name) for name in saved))
                publication = events[-2]['data']['bundle']
                self.assertEqual(publication['selected_categories'], ['shell-zsh'])
                self.assertNotIn('shell-zsh', publication['selected_item_counts'])
                self.assertEqual(sum(publication['selected_item_counts'].values()), 0)
                self.assertEqual(publication, bundle.inspect_bundle(destination, str(self.home)))
        self.assertEqual(target.read_bytes(), original)
        self.assertEqual((target.stat().st_ino, target.stat().st_mode, target.stat().st_mtime_ns),
                         (before.st_ino, before.st_mode, before.st_mtime_ns))
        policy = dict(shell_script_policy='opaque-file-v5')
        status, events = self.invoke_capture(selection=chosen,
            extra=dict(policy, shell_script_selection=['0' * 64]))
        self.assertNotEqual(status.returncode, 0)
        self.assertEqual(events[-1]['data']['code'], 'invalid_script_consent')
        status, events = self.invoke_capture(selection=chosen, extra=policy)
        self.assertEqual(status.returncode, 0, events)
        prepared = events[-2]['data']
        target.write_bytes(b'export EDITOR=nano\n')
        destination = self.root / 'stale-legacy.mbt'
        status, events = self.invoke_capture('capture_execute', chosen, dict(policy,
            destination=str(destination), expected_prepared_capture_id=prepared['prepared_capture_id']))
        self.assertNotEqual(status.returncode, 0)
        self.assertEqual(events[-1]['data']['code'], 'stale_prepared_capture')
        self.assertFalse(destination.exists())

    def test_shell_alias_capture_selection_bundle_and_readonly_check(self):
        self.fixture(shell=True)
        target = self.home / '.zshrc'
        original = b"source optional.zsh\nalias zebra='ls -la'\nalias alpha='git status'\nexport API_TOKEN=private_fixture\n"
        target.write_bytes(original)
        os.chflags(target, 0x00000040)  # macOS document tracking must not exclude read-only Capture.
        row = next(row for row in self.prepare()['inventory'] if row['domain'] == 'shell-zsh')
        self.assertEqual((row['status'], row['selection_mode'], row['reason']), ('present', 'items', 'source_partial'))
        self.assertEqual([entry['label'] for entry in row['items']], ['zebra', 'alpha'])
        chosen = dict(categories=[], items={'shell-zsh': [row['items'][1]['item_id']]}, secure_identities=[])
        prepared = self.prepare(chosen)
        self.assertEqual(prepared['summary'], dict(selected_domains=1, selected_items=1, secure_identity_count=0))
        result, events = self.execute(prepared['prepared_capture_id'], chosen)
        self.assertEqual(result.returncode, 0, events)
        archive = self.root / 'captured.mbt'
        files = bundle.validate_archive(archive)
        snapshot = bundle.shell_aliases(files['generated/shell/zshrc.snapshot'])
        self.assertEqual([entry['name'] for entry in snapshot['aliases']], ['alpha'])
        self.assertNotIn(b'private_fixture', files['generated/shell/zshrc.snapshot'])
        self.assertNotIn(b'optional.zsh', files['generated/shell/zshrc.snapshot'])
        self.assertEqual(target.read_bytes(), original)
        # This saved capability-3 alias has excluded startup context. Absence
        # cannot prove recoverability; the existing Check contract is unverified.
        self.assertFalse(snapshot['layout'][0]['closed'])
        for actual, expected in ((original, 'matching'), (b"alias other='ls'\n", 'unverified'),
                                 (b"alias alpha='git diff'\n", 'differing')):
            target.write_bytes(actual)
            if expected == 'unverified':
                self.assertEqual(bundle.shell_contract().recovery_contract().plan(snapshot, str(self.home))['reason'], 'source_prerequisite')
            before = target.stat()
            request = dict(protocol_version=1, operation_id='alias-check', operation='environment_compare', parameters=dict(bundle_path=str(archive)))
            checked = self.run_core(request)
            self.assertEqual(checked.returncode, 0, checked.stdout)
            data = next(json.loads(line)['data'] for line in checked.stdout.splitlines() if json.loads(line)['type'] == 'result')
            self.assertEqual([r['comparison_kind'] for r in data['comparison_records']], [expected])
            self.assertEqual(data['comparison']['counts'][expected], 1)
            self.assertEqual(data['comparison']['counts']['unresolved'], 1)
            self.assertEqual(data['reference_presentation']['shell_alias_labels'], {row['items'][1]['item_id']: 'alpha'})
            self.assertNotIn('git status', json.dumps(data))
            self.assertEqual(target.read_bytes(), actual)
            self.assertEqual(target.stat().st_mtime_ns, before.st_mtime_ns)

    def test_shell_recovery_capture_script_consent_and_freshness(self):
        self.fixture(shell=True)
        (self.home / '.local/bin').mkdir(parents=True)
        script = self.home / '.local/bin/adns'
        script.write_text('#!/bin/bash\n/usr/bin/sw_vers -productVersion\n'); script.chmod(0o755)
        (self.home / '.zshrc').write_text("alias adns='$HOME/.local/bin/adns'\n")
        row = next(row for row in self.prepare()['inventory'] if row['domain'] == 'shell-zsh')
        chosen = dict(categories=[], items={'shell-zsh': [row['items'][0]['item_id']]}, secure_identities=[])
        prepared = self.prepare(chosen)
        candidates = prepared['shell_scripts']
        self.assertEqual(len(candidates), 1)
        self.assertEqual(prepared['summary']['selected_items'], 1)
        extra = dict(destination=str(self.root / 'script.mbt'), expected_prepared_capture_id=prepared['prepared_capture_id'],
                     shell_script_ids=[candidates[0]['id']])
        # Metadata is bound before consent; a changed script cannot be captured.
        script.write_text('#!/bin/bash\n# Platform details\n/usr/bin/sw_vers -buildVersion\n')
        result, events = self.invoke_capture('capture_execute', chosen, extra)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(events[-1]['data']['code'], 'stale_prepared_capture')
        self.assertFalse((self.root / 'script.mbt').exists())
        extra['expected_prepared_capture_id'] = self.prepare(chosen)['prepared_capture_id']
        result, events = self.invoke_capture('capture_execute', chosen, extra)
        self.assertEqual(result.returncode, 0, events)
        files = bundle.validate_archive(self.root / 'script.mbt')
        value = bundle.shell_aliases(files['generated/shell/zshrc.snapshot'])
        self.assertEqual(value['version'], 3)
        self.assertEqual(value['scripts'][0]['text'], script.read_text())
        self.assertEqual(value['scripts'][0]['mode'], 0o755)
        self.assertNotIn('#!/bin/bash', json.dumps(events))
        self.assertEqual(next(e['data'] for e in events if e['type'] == 'result')['bundle']['selected_item_counts']['shell-zsh'], 1)

    def test_shell_script_selection_candidates_and_exact_capture_scope(self):
        for malformed in [None, True, 'a' * 64, ['a' * 64] * 2, ['a' * 64 + '\n'], [17], [f'{i:064x}' for i in range(17)]]:
            result, events = self.invoke_capture(extra={'shell_script_selection': malformed})
            self.assertEqual(result.returncode, 2)
            self.assertEqual(events[-1]['data']['code'], 'invalid_request')
        self.fixture(shell=True)
        (self.home / '.local/bin').mkdir(parents=True)
        for name, text in [('shared', '#!/bin/sh\n/bin/date\n'), ('other', '#!/bin/sh\ntouch "$HOME/must-not-run"\n')]:
            path = self.home / '.local/bin' / name
            path.write_text(text); path.chmod(0o700)
        (self.home / '.zshrc').write_text("alias one='$HOME/.local/bin/shared'\nalias two='$HOME/.local/bin/shared'\nalias other='$HOME/.local/bin/other'\n")
        scan = self.prepare()
        candidates = scan['shell_script_candidates']
        self.assertEqual(len(candidates), 2)
        shared = next(row for row in candidates if row['path'].endswith('/shared'))
        other = next(row for row in candidates if row['path'].endswith('/other'))
        self.assertEqual(len(shared['alias_ids']), 2)
        self.assertNotIn('shell_scripts', scan)
        self.assertNotIn('must-not-run', json.dumps(scan))
        inspected, events = self.invoke_capture('capture_script_inspect', extra={'scripts': {
            row['id']: row['observation_id'] for row in candidates}})
        self.assertEqual(inspected.returncode, 0, events)
        qualification = {row['id']: row for row in events[-2]['data']['scripts']}
        self.assertEqual(qualification[shared['id']]['status'], 'qualified')
        self.assertEqual(qualification[other['id']]['status'], 'unsupported')
        self.assertEqual(qualification[other['id']]['reason'], 'script_dynamic_or_dependency')
        self.assertFalse(any(event['type'] == 'capture_category' for event in events), 'Targeted inspection never reruns Discovery')
        self.assertNotIn('must-not-run', json.dumps(events))
        self.assertFalse((self.home / 'must-not-run').exists())
        stale, events = self.invoke_capture('capture_script_inspect', extra={'scripts': {shared['id']: '0' * 64}})
        self.assertEqual(stale.returncode, 0)
        self.assertEqual(events[-2]['data']['scripts'][0]['reason'], 'script_changed')
        for scope in [{}, {'invalid': shared['observation_id']}, {shared['id']: True}]:
            invalid, events = self.invoke_capture('capture_script_inspect', extra={'scripts': scope})
            self.assertEqual(invalid.returncode, 2)
            self.assertEqual(events[-1]['data']['code'], 'invalid_request')
        chosen = dict(categories=['shell-zsh'], items={}, secure_identities=[])
        result, events = self.invoke_capture(selection=chosen, extra={'shell_script_selection': [other['id']]})
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(events[-1]['data']['code'], 'script_transfer_unsupported')
        self.assertFalse((self.home / 'must-not-run').exists())
        alias_only, events = self.invoke_capture(selection=chosen, extra={'shell_script_selection': []})
        self.assertEqual(alias_only.returncode, 0, events)
        self.assertEqual(events[-2]['data']['summary']['selected_items'], 3)
        result, events = self.invoke_capture(selection=chosen, extra={'shell_script_selection': [shared['id']]})
        self.assertEqual(result.returncode, 0, events)
        prepared = events[-2]['data']
        self.assertEqual(prepared['summary']['selected_items'], 3)
        self.assertEqual(prepared['shell_script_candidates'], candidates)
        extra = dict(destination=str(self.root / 'selected-script.mbt'), expected_prepared_capture_id=prepared['prepared_capture_id'],
                     shell_script_selection=[shared['id']])
        result, events = self.invoke_capture('capture_execute', chosen, extra)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(events[-1]['data']['code'], 'invalid_script_consent')
        result, events = self.invoke_capture('capture_execute', chosen, dict(extra, shell_script_selection=[], shell_script_ids=[shared['id']]))
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(events[-1]['data']['code'], 'stale_prepared_capture')
        self.assertFalse((self.root / 'selected-script.mbt').exists())
        result, events = self.invoke_capture('capture_execute', chosen, dict(extra, shell_script_ids=[shared['id']]))
        self.assertEqual(result.returncode, 0, events)
        files = bundle.validate_archive(self.root / 'selected-script.mbt')
        value = bundle.shell_aliases(files['generated/shell/zshrc.snapshot'])
        self.assertEqual([row['path'] for row in value['scripts']], ['.local/bin/shared'])
        self.assertEqual(len(value['aliases']), 3)
        inspected = bundle.inspect_bundle(self.root / 'selected-script.mbt', str(self.home))
        self.assertEqual(len(inspected['shell_script_candidates']), 1)
        self.assertEqual(inspected['shell_script_candidates'][0]['alias_ids'], shared['alias_ids'])
        self.assertEqual(inspected['selected_item_counts']['shell-zsh'], 3)

    def test_opaque_script_capture_policy_consent_bytes_and_stale(self):
        self.fixture(shell=True)
        (self.home / '.local/bin').mkdir(parents=True)
        script = self.home / '.local/bin/automation'
        body = '#!/bin/bash\n# Сценарий fixture\nreport() { for x in one two; do echo "$x"; done; }\nif true; then report; fi\n'
        script.write_text(body); script.chmod(0o755)
        (self.home / '.zshrc').write_text("alias one='$HOME/.local/bin/automation'\nalias two='$HOME/.local/bin/automation'\n")
        scan = self.prepare()
        self.assertEqual(scan['shell_script_policies'], ['opaque-file-v4', 'opaque-file-v5'])
        candidate, = scan['shell_script_candidates']
        self.assertEqual(len(candidate['alias_ids']), 2)
        policy = {'shell_script_policy': 'opaque-file-v4'}
        result, events = self.invoke_capture('capture_script_inspect', extra=dict(policy, scripts={candidate['id']: candidate['observation_id']}))
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['scripts'][0]['status'], 'qualified')
        self.assertNotIn('report()', json.dumps(events))
        chosen = dict(categories=['shell-zsh'], items={}, secure_identities=[])
        selected = dict(policy, shell_script_selection=[candidate['id']])
        result, events = self.invoke_capture(extra=selected)
        self.assertEqual(result.returncode, 2, 'File authorization needs an explicit Capture selection')
        result, events = self.invoke_capture(selection=chosen, extra=dict(policy, shell_script_selection=['0' * 64]))
        self.assertEqual(result.returncode, 2, 'Unknown file identity must not create a standalone requirement')
        result, events = self.invoke_capture(selection=chosen, extra=selected)
        self.assertEqual(result.returncode, 0, events)
        prepared = events[-2]['data']
        self.assertEqual(prepared['shell_script_policy'], 'opaque-file-v4')
        self.assertEqual(prepared['summary']['selected_items'], 3)
        target = self.root / 'opaque.mbt'
        execute = dict(selected, destination=str(target), expected_prepared_capture_id=prepared['prepared_capture_id'], shell_script_ids=[candidate['id']])
        script.write_text(body + '# changed\n')
        result, events = self.invoke_capture('capture_execute', chosen, execute)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(target.exists())
        result, events = self.invoke_capture(selection=chosen, extra=selected)
        self.assertEqual(result.returncode, 0, events)
        execute['expected_prepared_capture_id'] = events[-2]['data']['prepared_capture_id']
        result, events = self.invoke_capture('capture_execute', chosen, execute)
        self.assertEqual(result.returncode, 0, events)
        files = bundle.validate_archive(target)
        value = bundle.shell_aliases(files['generated/shell/zshrc.snapshot'])
        self.assertEqual(value['version'], 4)
        self.assertEqual(bundle.validate_shell(files), {'shell-aliases': 4})
        self.assertEqual(value['scripts'][0]['text'].encode(), script.read_bytes())
        self.assertEqual(value['scripts'][0]['mode'], 0o755)
        self.assertEqual(bundle.inspect_bundle(target, str(self.home))['selected_item_counts']['shell-zsh'], 2)
        self.assertNotIn('report()', json.dumps(events))
        # A retained file selection can be captured independently of every alias.
        only_file = dict(categories=[], items={}, secure_identities=[])
        result, events = self.invoke_capture(selection=only_file, extra=selected)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['summary'], dict(selected_domains=1, selected_items=1, secure_identity_count=0))
        standalone_target = self.root / 'standalone.mbt'
        execute.update(destination=str(standalone_target), expected_prepared_capture_id=events[-2]['data']['prepared_capture_id'])
        result, events = self.invoke_capture('capture_execute', only_file, execute)
        self.assertEqual(result.returncode, 0, events)
        saved = bundle.shell_aliases(bundle.validate_archive(standalone_target)['generated/shell/zshrc.snapshot'])
        self.assertEqual((saved['aliases'], saved['layout']), ([], []))
        self.assertEqual(saved['scripts'][0]['text'].encode(), script.read_bytes())
        inspected = bundle.inspect_bundle(standalone_target, str(self.home))
        self.assertEqual(inspected['selected_item_counts']['shell-zsh'], 1)
        self.assertTrue(inspected['shell_script_candidates'][0]['independent'])
        self.assertEqual(inspected['shell_script_candidates'][0]['alias_ids'], [])
        for invalid in [True, 'unknown', 4]:
            result, events = self.invoke_capture(extra={'shell_script_policy': invalid})
            self.assertEqual(result.returncode, 2)

    def test_manual_scripts_capture_restore_check_without_aliases(self):
        self.fixture(shell=True)
        directory = self.home / 'Scripts'; directory.mkdir(mode=0o700)
        contents = {'one.sh': b'#!/bin/sh\r\n# fixture\r\ntouch "$HOME/must-not-run"\r\n',
                    'two.zsh': b'print fixture\n',
                    'three.py': b'#!/usr/bin/env python3\nprint("fixture")\n',
                    'no-extension': b'#!/bin/bash\necho fixture\n'}
        for index, (name, raw) in enumerate(contents.items()):
            path = directory / name; path.write_bytes(raw); path.chmod(0o600 if name == "two.zsh" else 0o755 if index % 2 else 0o700)
        quarantine = b'0083;12345678;MacseedFixture;'
        quarantined = directory / 'one.sh'
        subprocess.run(['/usr/bin/xattr', '-w', 'com.apple.quarantine', quarantine.decode(), str(quarantined)], check=True, timeout=10)
        before = {path.name: (path.read_bytes(), path.stat().st_mode, path.stat().st_mtime_ns) for path in directory.iterdir()}
        paths = [str(directory / name) for name in contents]
        policy = dict(shell_script_policy='opaque-file-v5', shell_script_paths=paths)
        result, events = self.invoke_capture('capture_script_inspect', extra=dict(policy, scripts={}))
        self.assertEqual(result.returncode, 0, events)
        rows = events[-2]['data']['shell_script_candidates']
        self.assertEqual(len(rows), 4)
        self.assertTrue(all(row['independent'] and not row['alias_ids'] for row in rows))
        self.assertTrue(all(row['status'] == 'qualified' for row in events[-2]['data']['scripts']))
        ids = sorted(row['id'] for row in rows)
        chosen = dict(categories=[], items={}, secure_identities=[])
        selected = dict(policy, shell_script_selection=ids)
        result, events = self.invoke_capture(selection=chosen, extra=selected)
        self.assertEqual(result.returncode, 0, events)
        prepared = events[-2]['data']
        self.assertEqual(prepared['summary'], dict(selected_domains=1, selected_items=4, secure_identity_count=0))
        target = self.root / 'manual.mbt'
        execute = dict(selected, destination=str(target), expected_prepared_capture_id=prepared['prepared_capture_id'])
        result, events = self.invoke_capture('capture_execute', chosen, execute)
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'invalid_script_consent')
        self.assertFalse(target.exists())
        # Changing one picked file invalidates the exact prepared publication.
        (directory / 'one.sh').write_bytes(contents['one.sh'] + b'# changed\n')
        result, events = self.invoke_capture('capture_execute', chosen, dict(execute, shell_script_ids=ids))
        self.assertEqual(result.returncode, 2, events)
        self.assertFalse(target.exists())
        (directory / 'one.sh').write_bytes(contents['one.sh'])
        result, events = self.invoke_capture(selection=chosen, extra=selected)
        self.assertEqual(result.returncode, 0, events)
        execute['expected_prepared_capture_id'] = events[-2]['data']['prepared_capture_id']
        result, events = self.invoke_capture('capture_execute', chosen, dict(execute, shell_script_ids=ids))
        self.assertEqual(result.returncode, 0, events)
        files = bundle.validate_archive(target)
        saved = bundle.shell_aliases(files['generated/shell/zshrc.snapshot'], files)
        self.assertEqual(saved['version'], 5)
        self.assertEqual(bundle.shell_contract().recovery_contract().quarantine_bytes(next(row for row in saved['scripts'] if row['path'] == 'Scripts/one.sh')['quarantine']), quarantine)
        self.assertEqual(len([name for name in files if bundle.script_member(name)]), 4)
        self.assertNotIn(b'touch', files['generated/shell/zshrc.snapshot'])
        self.assertEqual((saved['aliases'], saved['layout']), ([], []))
        for row in saved['scripts']:
            name = Path(row['path']).name
            self.assertEqual(row['text'].encode(), contents[name])
            self.assertEqual(row['mode'], before[name][1] & 0o777)
        self.assertFalse((self.home / 'must-not-run').exists())
        self.assertFalse((self.home / '.zshrc').exists())
        source = self.home
        self.home = self.root / 'target-home'; self.home.mkdir(mode=0o700)
        self.environment['HOME'] = str(self.home)
        self.archive = target
        # Only fixture tools/launcher are enabled; all mutations stay in its HOME/project.
        (self.root / 'bin/sudo').write_text('#!/bin/bash\nexit 0\n')
        (self.project / 'bin').mkdir()
        shutil.copy2(ROOT / 'bin/bs', self.project / 'bin/bs')
        shutil.copy2(ROOT / 'scripts/install-bs.sh', self.project / 'scripts/install-bs.sh')
        (self.root / 'bin/bs').symlink_to(self.project / 'bin/bs')
        self.environment['BS_INSTALL_DIR'] = str(self.root / 'bin')
        result, events = fixtures.RestorePrepareTests.invoke(self, shell_script_selection=ids, timeout=CORE_OPERATION_SECONDS)
        self.assertEqual(result.returncode, 0, events)
        plan = next(e['data'] for e in events if e['type'] == 'result')
        result, events = fixtures.RestorePrepareTests.execute(self, plan['prepared_plan_id'], shell_script_selection=ids, timeout=CORE_OPERATION_SECONDS)
        self.assertEqual(result.returncode, 2, events)
        self.assertFalse((self.home / 'Scripts').exists())
        result, events = fixtures.RestorePrepareTests.execute(self, plan['prepared_plan_id'], shell_script_selection=ids, shell_script_ids=ids, timeout=CORE_OPERATION_SECONDS)
        self.assertEqual(result.returncode, 0, events)
        for name, raw in contents.items():
            restored = self.home / 'Scripts' / name
            self.assertEqual(restored.read_bytes(), raw)
            self.assertEqual(restored.stat().st_mode & 0o777, before[name][1] & 0o777)
            self.assertEqual((source / 'Scripts' / name).read_bytes(), raw)
        for selected in [quarantined, self.home / 'Scripts/one.sh']:
            attribute = subprocess.run(['/usr/bin/xattr', '-p', 'com.apple.quarantine', str(selected)], check=True, capture_output=True, timeout=10).stdout.rstrip(b'\n')
            self.assertEqual(attribute, quarantine)
        self.assertFalse((self.home / '.zshrc').exists())
        self.assertFalse((self.home / 'must-not-run').exists())
        request = dict(protocol_version=1, operation_id='manual-check', operation='environment_compare', parameters=dict(bundle_path=str(target)))
        checked = self.run_core(request)
        self.assertEqual(checked.returncode, 0, checked.stdout)
        report = next(json.loads(line)['data'] for line in checked.stdout.splitlines() if json.loads(line)['type'] == 'result')
        self.assertEqual(report['comparison']['counts']['matching'], 4)
        self.assertEqual(len(report['comparison_records']), 4)
        self.assertEqual({row['item_id'] for row in report['comparison_records']}, {'shell-script:' + key for key in ids})
        self.assertTrue(all(row['comparison_kind'] == 'matching' for row in report['comparison_records']))
        verified = report['records']['verification_records']
        self.assertEqual(len(verified), 4)
        self.assertTrue(all(row['predicate'] == 'script_file' and row['conformity'] == 'verified' for row in verified))
        stamps = {name: (self.home / 'Scripts' / name).stat().st_mtime_ns for name in contents}
        result, events = fixtures.RestorePrepareTests.invoke(self, shell_script_selection=ids, timeout=CORE_OPERATION_SECONDS)
        plan = next(e['data'] for e in events if e['type'] == 'result')
        self.assertFalse(plan['has_executable_changes'])
        result, events = fixtures.RestorePrepareTests.execute(self, plan['prepared_plan_id'], shell_script_selection=ids, timeout=CORE_OPERATION_SECONDS)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(stamps, {name: (self.home / 'Scripts' / name).stat().st_mtime_ns for name in contents})

    def test_manual_scripts_rejections_and_alias_deduplication(self):
        self.fixture(shell=True)
        directory = self.home / 'Scripts'; directory.mkdir(mode=0o700)
        path = directory / 'shared'; path.write_bytes(b'#!/bin/sh\necho fixture\n'); path.chmod(0o700)
        (self.home / '.zshrc').write_text("alias shared='$HOME/Scripts/shared'\n")
        discovered, = self.prepare()['shell_script_candidates']
        policy = dict(shell_script_policy='opaque-file-v4')
        result, events = self.invoke_capture('capture_script_inspect', extra=dict(policy, scripts={},
            shell_script_paths=[str(path), str(directory) + '/./shared']))
        self.assertEqual(result.returncode, 0, events)
        candidate, = events[-2]['data']['shell_script_candidates']
        self.assertEqual(candidate['id'], discovered['id'])
        self.assertEqual(candidate['alias_ids'], discovered['alias_ids'])
        selected = dict(policy, shell_script_paths=[str(path)], shell_script_selection=[candidate['id']])
        chosen = dict(categories=['shell-zsh'], items={}, secure_identities=[])
        result, events = self.invoke_capture(selection=chosen, extra=selected)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['summary']['selected_items'], 2)
        prepared = events[-2]['data']['prepared_capture_id']
        target = self.root / 'deduplicated.mbt'
        result, events = self.invoke_capture('capture_execute', chosen, dict(selected,
            destination=str(target), expected_prepared_capture_id=prepared, shell_script_ids=[candidate['id']]))
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(len(bundle.shell_aliases(bundle.validate_archive(target)['generated/shell/zshrc.snapshot'])['scripts']), 1)
        link = directory / 'link'; link.symlink_to(path)
        sourced = directory / 'sourced'; sourced.write_bytes(b'#!/bin/sh\necho fixture\n'); sourced.chmod(0o700)
        (self.home / '.zshrc').write_text("alias shared='$HOME/Scripts/shared'\nsource ~/Scripts/sourced\n")
        bad_files = [(link, 'script_observation_failed'), (self.home / '.zshrc', 'script_path_unsupported'),
                     (sourced, 'script_path_unsupported'),
                     (self.root / 'outside', 'script_path_unsupported')]
        for name, raw, mode, reason in [('text.py', b'print(1)\n', 0o700, 'script_format_unsupported'),
                ('large', b'#!/bin/sh\n' + b'#' * 8192, 0o700, 'script_limit'),
                ('writable', b'#!/bin/sh\ntrue\n', 0o777, 'script_observation_failed'),
                ('not-executable', b'#!/bin/sh\ntrue\n', 0o600, 'script_observation_failed'),
                ('example.py', b'#!/usr/bin/env python3\nAPI_TOKEN="private-fixture"\n', 0o700, 'script_sensitive_indicator')]:
            bad = directory / name; bad.write_bytes(raw); bad.chmod(mode); bad_files.append((bad, reason))
        for bad, reason in bad_files:
            with self.subTest(path=bad.name):
                result, events = self.invoke_capture('capture_script_inspect', extra=dict(policy, scripts={}, shell_script_paths=[str(bad)]))
                if result.returncode:
                    self.assertEqual(events[-1]['data']['code'], reason, events)
                else:
                    self.assertEqual(events[-2]['data']['scripts'][0]['reason'], reason, events)
                self.assertNotIn('private-fixture', json.dumps(events))
        for paths in [True, [], ['relative'], [str(path)] * 17]:
            result, events = self.invoke_capture('capture_script_inspect', extra=dict(policy, scripts={}, shell_script_paths=paths))
            self.assertEqual(result.returncode, 2, events)

    def test_shell_sources_capture_subset_provenance_and_privacy(self):
        self.fixture(shell=True)
        (self.home / '.config').mkdir()
        (self.home / '.config/.git').mkdir()
        (self.home / '.zshrc').write_text(f'source "{self.home}/.config/aliases"\n')
        original = (b'alias c.="code ."\n'
                    b"alias run_local='$HOME/.config/helper.sh'\n"
                    b'alias reload_local="source ~/.zshrc"\nexport API_TOKEN=private_fixture\n')
        target = self.home / '.config/aliases'
        target.write_bytes(original)
        script = self.home / '.config/helper.sh'
        script.write_text('#!/bin/sh\ntouch "$HOME/must-not-run"\n'); script.chmod(0o700)
        row = next(row for row in self.prepare()['inventory'] if row['domain'] == 'shell-zsh')
        self.assertEqual([r['label'] for r in row['items']], ['c.', 'run_local', 'reload_local'])
        chosen = dict(categories=[], items={'shell-zsh': [r['item_id'] for r in row['items'][:2]]}, secure_identities=[])
        prepared = self.prepare(chosen)
        result, events = self.execute(prepared['prepared_capture_id'], chosen)
        self.assertEqual(result.returncode, 0, events)
        files = bundle.validate_archive(self.root / 'captured.mbt')
        value = bundle.shell_aliases(files['generated/shell/zshrc.snapshot'])
        self.assertEqual(value['version'], 3)
        self.assertEqual([r['name'] for r in value['aliases']], ['c.', 'run_local'])
        self.assertEqual(value['aliases'][0]['chain'], ['.zshrc', '.config/aliases'])
        self.assertNotIn(b'private_fixture', b''.join(files.values()))
        self.assertEqual({key for key in files if key.startswith('generated/')}, {'generated/shell/zshrc.snapshot'})
        published = next(e['data'] for e in events if e['type'] == 'result')
        self.assertEqual(published['bundle']['selected_categories'], ['shell-zsh'])
        self.assertEqual(published['bundle']['selected_item_counts']['shell-zsh'], 2)
        self.assertEqual(prepared['summary']['selected_domains'], 1)
        self.assertEqual(prepared['summary']['selected_items'], 2)
        # Recovery capability cannot report a match when required dependencies are missing.
        script.unlink()
        request = dict(protocol_version=1, operation_id='source-check', operation='environment_compare',
                       parameters=dict(bundle_path=str(self.root / 'captured.mbt')))
        checked = self.run_core(request)
        self.assertEqual(checked.returncode, 0, checked.stdout)
        data = next(json.loads(line)['data'] for line in checked.stdout.splitlines() if json.loads(line)['type'] == 'result')
        self.assertEqual(data['comparison']['counts']['matching'], 0)
        self.assertEqual(data['comparison']['counts']['unverified'], 2)
        self.assertEqual(data['comparison']['counts']['unresolved'], 1)
        self.assertIn('dependency_unavailable', [r['code'] for r in data['records']['diagnostics']])
        self.assertNotIn('.config/helper.sh', json.dumps(data))
        self.assertEqual(target.read_bytes(), original)
        self.assertFalse(script.exists())
        self.assertFalse((self.home / 'must-not-run').exists())

    def test_ssh_host_capture_subset_full_empty_and_readonly_check(self):
        target = self.ssh_fixture()
        original = target.read_bytes()
        row = next(row for row in self.prepare()['inventory'] if row['domain'] == 'ssh-configuration')
        self.assertEqual(row['selection_mode'], 'items')
        self.assertEqual([entry['label'] for entry in row['items']], ['github', 'production'])
        chosen = {'categories': [], 'items': {'ssh-configuration': [row['items'][0]['item_id']]}, 'secure_identities': []}
        prepared = self.prepare(chosen)
        self.assertEqual(prepared['summary'], dict(selected_domains=1, selected_items=1, secure_identity_count=0))
        result, events = self.execute(prepared['prepared_capture_id'], chosen)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['bundle']['selected_item_counts']['ssh-configuration'], 1)
        archive = self.root / 'captured.mbt'
        files = bundle.validate_archive(archive)
        version, status, excluded, profiles = bundle.ssh_snapshot(files['generated/ssh/config.snapshot'])
        self.assertEqual((version, status, excluded, list(profiles)), (1, 'ready', 0, ['github']))
        self.assertEqual(profiles['github'], [('hostname', 'github.invalid'), ('user', 'git'), ('port', '22')])
        self.assertNotIn('secure.age', files)
        self.assertEqual(target.read_bytes(), original)
        # Check reads only saved profiles. An omitted Host may differ locally.
        target.write_bytes(original.replace(b'production.invalid', b'changed.invalid'))
        before = target.stat()
        request = dict(protocol_version=1, operation_id='ssh-check', operation='environment_compare',
                       parameters=dict(bundle_path=str(archive)))
        result = self.run_core(request)
        self.assertEqual(result.returncode, 0, result.stdout)
        checked = [json.loads(line) for line in result.stdout.splitlines()]
        rows = [row for row in checked[-2]['data']['comparison_records'] if row['domain'] == 'ssh-configuration']
        self.assertEqual([row['comparison_kind'] for row in rows], ['matching'])
        self.assertEqual(target.stat().st_mtime_ns, before.st_mtime_ns)
        for index, selection in enumerate((dict(categories=['ssh-configuration'], items={}, secure_identities=[]),
                                          dict(categories=[], items={'ssh-configuration': []}, secure_identities=[]))):
            with self.subTest(selection=selection):
                prepared = self.prepare(selection)
                destination = self.root / f'scope-{index}.mbt'
                result, events = self.execute(prepared['prepared_capture_id'], selection, destination)
                self.assertEqual(result.returncode, 0, events)
                saved = bundle.validate_archive(destination)
                if index == 0:
                    self.assertEqual(list(bundle.ssh_snapshot(saved['generated/ssh/config.snapshot'])[3]), ['github', 'production'])
                else:
                    self.assertNotIn('generated/ssh/config.snapshot', saved)
                    self.assertFalse(bundle.parse_blueprint(saved['blueprint.conf'])[1]['ssh-configuration'])

    def test_ssh_connection_capture_selection_and_independent_check(self):
        with tempfile.TemporaryDirectory(prefix='m5-', dir='/private/tmp') as short:
            self.home = Path(short)
            self.environment['HOME'] = short
            target = self.ssh_fixture()
            fragment = target.with_name('rules.conf')
            directory = target.with_name('cm')
            directory.mkdir(mode=0o700)
            fragment.write_text('LocalForward localhost:8081 first.invalid:80\n'
                                'LocalForward localhost:8082 second.invalid:80\n'
                                'ControlMaster auto\nControlPath ~/.ssh/cm/%C\nControlPersist 60s\n')
            target.write_text('Host gateway\n HostName first.invalid\nHost work\n'
                              ' HostName second.invalid\n ProxyJump gateway\n Include rules.conf\n')
            hosts = next(row['items'] for row in self.prepare()['inventory'] if row['domain'] == 'ssh-configuration')
            chosen = dict(categories=[], items={'ssh-configuration': [hosts[1]['item_id']]}, secure_identities=[])
            prepared = self.prepare(chosen)['prepared_capture_id']
            directory.rename(target.with_name('previous'))
            directory.mkdir(mode=0o700)
            result, events = self.execute(prepared, chosen)
            self.assertEqual(events[-1]['data']['code'], 'stale_prepared_capture')
            for selection, names in ((dict(categories=['ssh-configuration'], items={}, secure_identities=[]), ['gateway', 'work']),
                                     (chosen, ['work'])):
                archive = self.root / (str(len(names)) + '.mbt')
                result, events = self.execute(self.prepare(selection)['prepared_capture_id'], selection, archive)
                self.assertEqual(result.returncode, 0, events)
                files = bundle.validate_archive(archive)
                self.assertEqual(bundle.validate_ssh(files), {'ssh-configuration': 5})
                self.assertEqual(list(bundle.ssh_snapshot(files['generated/ssh/config.snapshot'])[3]), names)
                self.assertNotIn('secure.age', files)
            def compare():
                result = self.run_core(dict(protocol_version=1, operation_id='control-check', operation='environment_compare',
                                            parameters=dict(bundle_path=str(archive))))
                self.assertEqual(result.returncode, 0, result.stdout)
                self.assertNotIn(b'first.invalid', result.stdout)
                self.assertNotIn(b'~/.ssh/cm/', result.stdout)
                rows = json.loads(result.stdout.splitlines()[-2])['data']['comparison_records']
                return [r['comparison_kind'] for r in rows]
            self.assertEqual(compare(), ['matching'])
            lines = fragment.read_text().splitlines(True)
            fragment.write_text(''.join([lines[1], lines[0], *lines[2:]]))
            self.assertEqual(compare(), ['differing'])
            fragment.write_text(''.join(lines))
            occupied = directory / ('a' * 40)
            occupied.write_text('preserve')
            self.assertEqual(compare(), ['unverified'])
            self.assertEqual(occupied.read_text(), 'preserve')
            available = next(row['items'] for row in self.prepare()['inventory'] if row['domain'] == 'ssh-configuration')
            self.assertEqual([row['label'] for row in available], ['gateway'])

    def test_ssh_include_capture_freshness_and_narrowed_jump_check(self):
        target = self.ssh_fixture()
        fragments = target.parent / 'conf.d'
        fragments.mkdir(mode=0o700)
        jump = fragments / '10.conf'
        jump.write_text('Host gateway\n HostName private-gateway.invalid\n')
        target.write_text('Include conf.d/*.conf\nHost destination\n ProxyJump gateway\n')
        hosts = next(row['items'] for row in self.prepare()['inventory'] if row['domain'] == 'ssh-configuration')
        self.assertEqual([h['label'] for h in hosts], ['gateway', 'destination'])
        full = dict(categories=['ssh-configuration'], items={}, secure_identities=[])
        chosen = dict(categories=[], items={'ssh-configuration': [hosts[1]['item_id']]}, secure_identities=[])
        def stale(change):
            plan = self.prepare(chosen)['prepared_capture_id']
            change()
            result, events = self.execute(plan, chosen)
            self.assertEqual(result.returncode, 2, events)
            self.assertEqual(events[-1]['data']['code'], 'stale_prepared_capture')
        stale(lambda: jump.write_text(jump.read_text() + '# private comment\n'))
        stale(lambda: (fragments / '15.conf').write_text('# no directives\n'))
        for selection, names in ((full, ['gateway', 'destination']), (chosen, ['destination'])):
            archive = self.root / (str(len(names)) + '.mbt')
            result, events = self.execute(self.prepare(selection)['prepared_capture_id'], selection, archive)
            self.assertEqual(result.returncode, 0, events)
            files = bundle.validate_archive(archive)
            self.assertEqual(bundle.validate_ssh(files), {'ssh-configuration': 4})
            self.assertNotIn('secure.age', files)
            raw = files['generated/ssh/config.snapshot']
            self.assertEqual(list(bundle.ssh_snapshot(raw)[3]), names)
            self.assertNotIn(b'conf.d', raw)
            self.assertNotIn(b'private comment', raw)
        self.assertNotIn(b'private-gateway.invalid', raw)
        for hostname, kind in (('private-gateway.invalid', 'matching'), ('changed.invalid', 'differing')):
            jump.write_text(f'Host gateway\n HostName {hostname}\n')
            result = self.run_core(dict(protocol_version=1, operation_id='include-check', operation='environment_compare',
                                        parameters=dict(bundle_path=str(archive))))
            self.assertEqual(result.returncode, 0, result.stdout)
            data = [json.loads(line) for line in result.stdout.splitlines()][-2]['data']
            self.assertEqual([r['comparison_kind'] for r in data['comparison_records']], [kind])
            self.assertNotIn(hostname.encode(), result.stdout)

    def test_everyday_ssh_capture_and_check(self):
        target = self.ssh_fixture()
        source = b'User private-fixture-account\nHost github\n Compression yes\nHost production\nHost *\n AddressFamily inet\n'
        target.write_bytes(source)
        hosts = next(row['items'] for row in self.prepare()['inventory'] if row['domain'] == 'ssh-configuration')
        self.assertEqual([item['label'] for item in hosts], ['github', 'production'])
        for selected in (hosts, hosts[1:]):
            chosen = dict(categories=[], items={'ssh-configuration': [item['item_id'] for item in selected]},
                          secure_identities=[])
            archive = self.root / ('scope-' + str(len(selected)) + '.mbt')
            result, events = self.execute(self.prepare(chosen)['prepared_capture_id'], chosen, archive)
            self.assertEqual(result.returncode, 0, events)
            files = bundle.validate_archive(archive)
            self.assertNotIn('secure.age', files)
            self.assertEqual(bundle.validate_ssh(files), {'ssh-configuration': 3})
            _, _, _, profiles = bundle.ssh_snapshot(files['generated/ssh/config.snapshot'])
            self.assertEqual(list(profiles), [item['label'] for item in selected])
            self.assertEqual(profiles['production'], [('user', 'private-fixture-account'), ('addressfamily', 'inet')])
        request = dict(protocol_version=1, operation_id='ssh-check', operation='environment_compare',
                       parameters=dict(bundle_path=str(archive)))
        for raw, kind in ((source, 'matching'), (source.replace(b'User private-fixture-account', b'User changed-fixture-account'), 'differing')):
            target.write_bytes(raw)
            before = target.stat()
            result = self.run_core(request)
            self.assertEqual(result.returncode, 0, result.stdout)
            data = [json.loads(line) for line in result.stdout.splitlines()][-2]['data']
            self.assertEqual([r['comparison_kind'] for r in data['comparison_records']], [kind])
            self.assertEqual(target.stat().st_mtime_ns, before.st_mtime_ns)
            self.assertNotIn(b'private-fixture-account', result.stdout)
            self.assertNotIn(b'changed-fixture-account', result.stdout)

    def test_ssh_host_capture_partial_coverage_and_v2_preserved(self):
        self.ssh_fixture(b' IdentityFile ~/.ssh/deploy\nHost excluded\n HostName excluded.invalid\n ProxyCommand forbidden\n')
        row = next(row for row in self.prepare()['inventory'] if row['domain'] == 'ssh-configuration')
        self.assertEqual(row['reason'], 'source_partial')
        self.assertEqual(len(row['items']), 2)
        chosen = dict(categories=[], items={'ssh-configuration': [row['items'][0]['item_id']]}, secure_identities=[])
        result, events = self.execute(self.prepare(chosen)['prepared_capture_id'], chosen)
        self.assertEqual(result.returncode, 0, events)
        files = bundle.validate_archive(self.root / 'captured.mbt')
        self.assertEqual(bundle.ssh_snapshot(files['generated/ssh/config.snapshot'])[:3], (2, 'partial', 1))
        self.assertEqual(list(bundle.ssh_snapshot(files['generated/ssh/config.snapshot'])[3]), ['github'])
        self.assertEqual(bundle.validate_ssh(files), {'ssh-configuration': 2})

    def test_ssh_host_capture_stale_ids_scope_and_ambiguous_source(self):
        target = self.ssh_fixture()
        row = next(row for row in self.prepare()['inventory'] if row['domain'] == 'ssh-configuration')
        chosen = dict(categories=[], items={'ssh-configuration': [row['items'][0]['item_id']]}, secure_identities=[])
        plan = self.prepare(chosen)['prepared_capture_id']
        for invalid in ('unknown-host', row['items'][0]['item_id'].upper()):
            selection = dict(chosen, items={'ssh-configuration': [invalid]})
            result, events = self.invoke_capture(selection=selection)
            self.assertEqual(result.returncode, 2, events)
            self.assertEqual(events[-1]['data']['code'], 'invalid_selection')
        for selection in (dict(chosen, categories=['ssh-configuration'], items={}),
                          dict(chosen, items={'ssh-configuration': [row['items'][1]['item_id']]})):
            result, events = self.execute(plan, selection)
            self.assertEqual(result.returncode, 2, events)
            self.assertEqual(events[-1]['data']['code'], 'stale_prepared_capture')
        target.write_bytes(target.read_bytes().replace(b'production.invalid', b'changed.invalid'))
        result, events = self.execute(plan, chosen)
        self.assertEqual(events[-1]['data']['code'], 'stale_prepared_capture')
        self.assertFalse((self.root / 'captured.mbt').exists())
        target.write_bytes(target.read_bytes() + b'Host GITHUB\n HostName collision.invalid\n')
        row = next(row for row in self.prepare()['inventory'] if row['domain'] == 'ssh-configuration')
        self.assertEqual((row['status'], row['items']), ('unsupported', []))
        result, events = self.invoke_capture(selection=chosen)
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'capture_source_unavailable')

    def test_inventory_absence_error_privacy_and_determinism(self):
        self.fixture()
        (self.root / 'bin/mas').unlink()
        first = self.prepare()
        second = self.prepare()
        self.assertEqual(first['prepared_capture_id'], second['prepared_capture_id'])
        rows = {row['domain']: row for row in first['inventory']}
        self.assertEqual(rows['homebrew-packages']['items'][0]['item_id'], 'fixture-formula')
        self.assertEqual(rows['app-store']['status'], 'unavailable')
        self.assertEqual(rows['vscode-extensions']['status'], 'observation_error')
        self.assertNotIn('_source', json.dumps(first))
        self.assertNotIn(str(self.home), json.dumps(first))
        self.assertFalse((self.project / 'config/generated').exists())
        self.assertFalse((self.project / 'logs').exists())
        self.assertFalse(Path(self.environment['TEST_MUTATIONS']).exists())

    def test_app_identity_and_safe_display_label(self):
        self.fixture()
        mas = self.root / 'bin/mas'
        mas.write_text('#!/bin/bash\nprintf "%s\n" "12345 Public App Name (1.0)"\n')
        prepared = self.prepare()
        row = next(row for row in prepared['inventory'] if row['domain'] == 'app-store')
        self.assertEqual(row['status'], 'present')
        self.assertEqual(row['items'], [{'item_id': '12345', 'label': 'Public App Name'}])

    def test_unselected_application_inventories_not_saved(self):
        self.fixture()
        (self.root / 'bin/mas').write_text('#!/bin/bash\nprintf "%s\\n" "12345 Fixture Selected (1.0)" "67890 Fixture Excluded (2.0)"\n')
        (self.root / 'bin/code').write_text('#!/bin/bash\nprintf "%s\\n" fixture.selected fixture.excluded\n')
        prepared = self.prepare(self.selection)
        for domain in ('app-store', 'vscode-extensions'):
            row = next(row for row in prepared['inventory'] if row['domain'] == domain)
            self.assertEqual(len(row['items']), 2)
        result, events = self.execute(prepared['prepared_capture_id'])
        self.assertEqual(result.returncode, 0, events)
        files = bundle.validate_archive(self.root / 'captured.mbt')
        selected, _ = bundle.parse_blueprint(files['blueprint.conf'])
        for domain, filename in bundle.COMPLETE_INVENTORIES.items():
            self.assertEqual(selected[domain], [])
            self.assertNotIn('generated/' + filename, files)
            self.assertNotIn('generated/provenance/' + domain + '.sha256', files)
        self.assertEqual(files['generated/brew-packages.conf'], b'fixture-formula\n')

    def test_partial_app_store_capture_retains_comparison_inventory(self):
        self.fixture()
        inventory = self.root / 'bin/mas-list'
        apps = ['12345 Fixture Selected (1.0)', '67890 Fixture Excluded (2.0)']
        inventory.write_text('\n'.join(apps) + '\n')
        (self.root / 'bin/mas').write_text('#!/bin/bash\ncat "${0%/*}/mas-list"\n')
        selection = dict(categories=[], items={'app-store': ['12345']}, secure_identities=[])
        prepared = self.prepare(selection)
        # Enumeration order alone must preserve the prepared ID and completeness digest.
        inventory.write_text('\n'.join(reversed(apps)) + '\n')
        result, events = self.execute(prepared['prepared_capture_id'], selection)
        self.assertEqual(result.returncode, 0, events)
        files = bundle.validate_archive(self.root / 'captured.mbt')
        self.assertEqual(bundle.parse_blueprint(files['blueprint.conf'])[0]['app-store'], ['12345'])
        self.assertEqual(files['generated/appstore.conf'], b'12345|Fixture Selected\n67890|Fixture Excluded\n')
        self.assertEqual(files['generated/provenance/app-store.sha256'],
                         ('complete ' + bundle.digest(files['generated/appstore.conf']) + '\n').encode())

    def test_stale_ice_capture_with_installed_thaw(self):
        self.fixture()
        app = self.home / 'Applications/Thaw.app'
        (app / 'Contents/MacOS').mkdir(parents=True)
        (app / 'Contents/Info.plist').write_bytes(plistlib.dumps({
            'CFBundleIdentifier': 'org.example.Thaw', 'CFBundleExecutable': 'Thaw'}))
        executable = app / 'Contents/MacOS/Thaw'
        executable.write_text('#!/bin/sh\n')
        executable.chmod(0o700)
        font = self.home / 'Library/Fonts/Fixture.ttf'
        font.parent.mkdir(parents=True)
        font.write_bytes(b'fixture font')
        package_file = self.home / 'Library/fixture-payload'
        package_file.write_bytes(b'fixture package payload')
        rows = [
            {'token': 'jordanbaird-ice', 'installed': '1.0',
             'artifacts': [{'app': ['Ice.app'], 'target': str(app.with_name('Ice.app'))}]},
            {'token': 'thaw@beta', 'installed': '1.0',
             'artifacts': [{'app': ['Thaw.app'], 'target': str(app)}]},
            {'token': 'font-fixture', 'installed': '1.0',
             'artifacts': [{'font': ['Fixture.ttf'], 'target': str(font)}]},
            {'token': 'pkg-fixture', 'installed': '1.0',
             'artifacts': [{'pkg': ['Fixture.pkg']}, {'uninstall': [{'pkgutil': 'org.example.fixture'}]}]},
        ]
        metadata = self.root / 'casks.json'
        metadata.write_text(json.dumps({'casks': rows}))
        self.environment['CAPTURE_CASK_METADATA'] = str(metadata)
        self.environment['CAPTURE_PKG_PAYLOAD'] = str(package_file)
        calls = self.root / 'cask-calls'
        self.environment['CAPTURE_CASK_CALLS'] = str(calls)
        # Substitute only public Homebrew/receipt observations. Discovery, typed
        # payload checks, Selection, Preview and Bundle validation remain real.
        helper = self.project / 'modules/apps/adapters/homebrew_cask.py'
        helper.write_text(helper.read_text().replace("if __name__ == '__main__':", '''
def fixture_packages(self, selectors):
    require(selectors == ['org.example.fixture'])
    return [{'id': selectors[0], 'present': True, 'paths': [os.environ['CAPTURE_PKG_PAYLOAD']]}]
PublicObserver.packages = fixture_packages

if __name__ == '__main__':'''))
        brew = self.root / 'bin/brew'
        brew.write_text(brew.read_text().replace(
            '"info --json=v2 --installed --cask") echo \'{"casks":[]}\'',
            '''"info --json=v2 --installed --cask") cat "$CAPTURE_CASK_METADATA" ;;
 "info --json=v2 --cask "*)
    printf '%s\\n' "$*" >> "$CAPTURE_CASK_CALLS"
    python3 -B -c 'import json,os,sys; rows=json.load(open(os.environ["CAPTURE_CASK_METADATA"]))["casks"]; print(json.dumps({"casks":[r for r in rows if r["token"] in sys.argv[1:]]}))' "${@:4}"'''
        ).replace('"list --cask") exit 0',
                  '"list --cask") printf "%s\\n" jordanbaird-ice thaw@beta font-fixture pkg-fixture'))
        expected = ['font-fixture', 'pkg-fixture', 'thaw@beta']
        for index, selection in enumerate((
                {'categories': ['homebrew-casks'], 'items': {}, 'secure_identities': []},
                {'categories': [], 'items': {'homebrew-casks': expected[:-1]}, 'secure_identities': []})):
            with self.subTest(selection=selection):
                prepared = self.prepare(selection)
                inventory = next(row for row in prepared['inventory'] if row['domain'] == 'homebrew-casks')
                self.assertEqual(inventory['status'], 'present')
                self.assertEqual([item['item_id'] for item in inventory['items']], expected)
                target = self.root / f'captured-{index}.mbt'
                result, events = self.execute(prepared['prepared_capture_id'], selection, target)
                self.assertEqual(result.returncode, 0, events)
                files = bundle.validate_archive(target)
                selected = expected if index == 0 else expected[:-1]
                self.assertEqual(bundle.parse_blueprint(files['blueprint.conf'])[0]['homebrew-casks'], selected)
                self.assertEqual(files['generated/brew-casks.conf'].decode().splitlines(), expected)
                capabilities = json.loads(files['generated/homebrew-casks.json'])['casks']
                self.assertEqual(sorted(capabilities), selected)
                self.assertTrue(all(row['state'] == 'satisfied' for row in capabilities.values()))
                self.assertEqual(files['generated/provenance/homebrew-casks.sha256'].decode(),
                                 'complete ' + bundle.digest(files['generated/brew-casks.conf']) + '\n')
        self.assertNotIn('jordanbaird-ice', calls.read_text())
        # Filtering must not conceal an incomplete or duplicated metadata reply.
        for invalid in (rows[1:], [*rows, rows[0]]):
            metadata.write_text(json.dumps({'casks': invalid}))
            inventory = next(row for row in self.prepare()['inventory'] if row['domain'] == 'homebrew-casks')
            self.assertEqual(inventory['status'], 'observation_error')
            self.assertEqual(inventory['items'], [])
        self.assertFalse((self.project / 'config/generated').exists())
        self.assertFalse(Path(self.environment['TEST_MUTATIONS']).exists())
        self.assertTrue(executable.is_file())
        self.assertTrue(font.is_file())
        self.assertTrue(package_file.is_file())

    def overlap_fixture(self, confirmed=True):
        self.fixture()
        app = self.home / 'Applications/Fixture.app'
        (app / 'Contents/MacOS').mkdir(parents=True)
        (app / 'Contents/Info.plist').write_bytes(plistlib.dumps({
            'CFBundleIdentifier': 'org.example.Fixture', 'CFBundleExecutable': 'Fixture'}))
        executable = app / 'Contents/MacOS/Fixture'
        executable.write_text('#!/bin/sh\n'); executable.chmod(0o700)
        metadata = self.root / 'cask.json'
        metadata.write_text(json.dumps({'casks': [{
            'token': 'fixture-cask', 'installed': '1.0', 'tap': 'homebrew/cask',
            'version': '1.0', 'disabled': False, 'sha256': 'a' * 64,
            'url': 'https://example.org/fixture.dmg',
            'artifacts': [{'app': ['Fixture.app'], 'target': str(app)}]}]}))
        self.environment['CAPTURE_CASK_METADATA'] = str(metadata)
        brew = self.root / 'bin/brew'
        brew.write_text(brew.read_text().replace(
            '"info --json=v2 --installed --cask") echo \'{"casks":[]}\'',
            '"info --json=v2 --installed --cask"|"info --json=v2 --cask fixture-cask") cat "$CAPTURE_CASK_METADATA"'
        ).replace('"list --cask") exit 0', '"list --cask") echo fixture-cask'))
        (self.root / 'bin/mas').write_text('#!/bin/bash\necho "12345 Fixture (1.0)"\necho "67890 Other (1.0)"\n')
        # Only the remote catalog is substituted; production observation, Prepare,
        # Execute, Blueprint, packing and archive inspection all remain real.
        helper = self.project / 'modules/apps/application_identity.py'
        helper.write_text(helper.read_text() +
            '\ndef fetch_catalog(ids):\n    return {"12345": "org.example.Fixture"} if "12345" in ids and '
            + ('True' if confirmed else 'False') + ' else {}\n')
        self.selection = {'categories': ['app-store', 'homebrew-casks'], 'items': {}, 'secure_identities': []}

    def test_overlap_prepare_execute_and_effective_publication(self):
        self.overlap_fixture()
        prepared = self.prepare(self.selection)
        self.assertEqual(prepared['selection'], self.selection)
        self.assertEqual(prepared['effective_selection'], {
            'categories': ['homebrew-casks'], 'items': {'app-store': ['67890']}, 'secure_identities': []})
        self.assertEqual(prepared['application_duplicates'], [
            {'app_store_item_id': '12345', 'cask_item_id': 'fixture-cask'}])
        self.assertEqual(prepared['summary']['selected_items'], 2)
        self.assertEqual(prepared['prepared_capture_id'], self.prepare(self.selection)['prepared_capture_id'])
        # Packing must consume the validated scope without another identity decision.
        helper = self.project / 'modules/bundle/bundle.py'
        helper.write_text(helper.read_text() +
            '\n_original_pack = pack\n'
            'def pack(*args, **kwargs):'
            '\n    assert kwargs.get("apply_precedence") is False\n'
            '    return _original_pack(*args, **kwargs)\n')
        result, events = self.execute(prepared['prepared_capture_id'])
        self.assertEqual(result.returncode, 0, events)
        published = events[-2]['data']
        self.assertEqual(published['prepared_capture_id'], prepared['prepared_capture_id'])
        self.assertEqual(published['bundle']['selected_item_counts']['app-store'], 1)
        files = bundle.validate_archive(self.root / 'captured.mbt')
        sections, _ = bundle.parse_blueprint(files['blueprint.conf'])
        self.assertEqual(sections['app-store'], ['67890'])
        self.assertEqual(sections['homebrew-casks'], ['fixture-cask'])
        self.assertFalse((self.project / 'config/generated').exists())
        self.assertFalse(Path(self.environment['TEST_MUTATIONS']).exists())

    def test_overlap_without_evidence_preserves_both_requirements(self):
        self.overlap_fixture(confirmed=False)
        prepared = self.prepare(self.selection)
        self.assertNotIn('effective_selection', prepared)
        self.assertNotIn('application_duplicates', prepared)
        self.assertEqual(prepared['summary']['selected_items'], 3)
        result, events = self.execute(prepared['prepared_capture_id'])
        self.assertEqual(result.returncode, 0, events)
        files = bundle.validate_archive(self.root / 'captured.mbt')
        self.assertEqual(bundle.parse_blueprint(files['blueprint.conf'])[0]['app-store'], ['12345', '67890'])

    def test_overlap_changed_decision_rejects_before_publication(self):
        self.overlap_fixture()
        prepared = self.prepare(self.selection)
        (self.home / 'Library/Application Support/Macseed/ApplicationIdentities/12345.json').unlink()
        helper = self.project / 'modules/apps/application_identity.py'
        helper.write_text(helper.read_text() + '\ndef fetch_catalog(ids):\n    return {}\n')
        result, events = self.execute(prepared['prepared_capture_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'stale_prepared_capture')
        self.assertFalse(events[-1]['data']['publication_occurred'])
        self.assertFalse((self.root / 'captured.mbt').exists())

    def test_overlap_explicit_subset_and_appstore_only(self):
        self.overlap_fixture()
        selected = {'categories': [], 'items': {'homebrew-casks': ['fixture-cask'], 'app-store': ['12345']},
                    'secure_identities': []}
        prepared = self.prepare(selected)
        self.assertEqual(prepared['effective_selection']['items'], {'homebrew-casks': ['fixture-cask']})
        self.assertEqual(prepared['summary']['selected_domains'], 1)
        result, events = self.execute(prepared['prepared_capture_id'], selected)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['bundle']['selected_item_counts']['app-store'], 0)
        selected['items'].pop('homebrew-casks')
        store_only = self.prepare(selected)
        self.assertNotIn('effective_selection', store_only)
        self.assertEqual(store_only['summary']['selected_items'], 1)

    def workspace_fixture(self, duplicate=False):
        from workspace_fixture import repository
        self.fixture(workspace=True)
        paths = ['Projects/fixture-repo']
        if duplicate:
            paths.append('Other/fixture-repo')
        for path in paths:
            repository(self.home, path)

    def test_workspace_folders_success_is_selectable(self):
        self.workspace_fixture()
        prepared = self.prepare()
        row = next(row for row in prepared['inventory'] if row['domain'] == 'workspace-folders')
        self.assertEqual(row['status'], 'present')
        self.assertIsNone(row['reason'])
        self.assertEqual(row['selection_mode'], 'items')
        self.assertIn('Projects', [item['item_id'] for item in row['items']])
        selection = {'categories': [], 'items': {'workspace-folders': ['Projects']}, 'secure_identities': []}
        self.assertEqual(self.prepare(selection)['selection'], selection)

    def test_full_capture_ignores_worktree_activity_but_binds_repository(self):
        from workspace_fixture import repository
        self.macos27_fixture()
        base, _ = repository(self.home, 'Projects/fixture-repo')
        (self.home / '.gitconfig').write_text('[user]\n name = Test\n email = test@example.invalid\n')
        (self.home / '.zshrc').write_text("alias fixture='pwd'\n")
        (self.home / '.ssh').mkdir(mode=0o700)
        (self.home / '.ssh/config').write_text('Host fixture\n HostName fixture.invalid\n User git\n')
        (self.home / '.ssh/config').chmod(0o600)
        settings = self.home / 'Library/Application Support/Code/User/settings.json'
        settings.parent.mkdir(parents=True)
        settings.write_text('{"editor.fontSize": 14}\n')
        (self.root / 'bin/code').write_text('#!/bin/bash\n[[ "$1" == --list-extensions ]] || exit 2\necho fixture.extension\n')
        (self.root / 'bin/mas').write_text('#!/bin/bash\n[[ "$1" == list ]] || exit 2\necho "12345 Fixture (1)"\n')
        full = dict(categories=sorted(row['domain'] for row in self.prepare()['inventory']
                                     if row['status'] == 'present'), items={}, secure_identities=[])
        self.assertTrue({'git-repositories', 'workspace-folders', 'homebrew-packages', 'git-configuration',
                         'macos-dock', 'macos-finder', 'vscode-settings', 'vscode-extensions',
                         'ssh-configuration', 'shell-zsh', 'app-store'} <= set(full['categories']), full['categories'])
        prepared = self.prepare(full)
        expected = prepared['prepared_capture_id']
        self.environment['MACSEED_CAPTURE_DIAGNOSTICS'] = '1'
        self.assertEqual(self.prepare(full)['prepared_capture_id'], expected)
        sidecar = self.private_temp / 'capture-binding.json'
        self.assertEqual(sidecar.stat().st_mode & 0o777, 0o600)
        evidence = json.loads(sidecar.read_bytes())
        self.assertEqual(evidence['prepared_id'], expected)
        self.assertNotIn('fixture-repo', sidecar.read_text())
        self.assertNotIn('team/repo.git', sidecar.read_text())
        target = self.root / 'full.mbt'
        (base / 'tracked.txt').write_text('private edit\n')
        before = bundle.fingerprint(self.home)
        result, events = self.execute(expected, full, target)
        self.assertEqual(result.returncode, 0, events[-1])
        self.assertEqual(bundle.fingerprint(self.home), before)
        files = bundle.validate_archive(target)
        self.assertIn(b'HAS_UNCOMMITTED_CHANGES="true"', files['generated/workspace/repositories.conf'])
        self.assertNotIn(b'private edit', b''.join(files.values()))
        config = base / '.git/config'
        config.write_text(config.read_text().replace('team/repo.git', 'team/other.git'))
        self.assertIn('team/other.git', config.read_text())
        blocked = self.root / 'blocked.mbt'
        result, events = self.execute(expected, full, blocked)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data'], dict(code='stale_prepared_capture', publication_occurred=False,
            failure_class='freshness', freshness_check='capture', delta_class='changed', evidence_status='available',
            domain='git-repositories', capture_check='prepared_capture_id', discrepancy='selected_source'))
        for secret in [expected, str(base), 'team/other.git', 'private edit', *evidence['parts'].values()]:
            self.assertNotIn(secret.encode(), result.stdout)
        self.assertFalse(blocked.exists())
        sidecar.chmod(0o644)
        result, events = self.execute(expected, full, blocked)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data'], dict(code='stale_prepared_capture', publication_occurred=False,
            failure_class='freshness', freshness_check='capture', delta_class='unclassified', evidence_status='unavailable',
            capture_check='prepared_capture_id', discrepancy='unclassified'))
        self.assertFalse(blocked.exists())

    def test_unselected_worktree_activity_and_authorized_selection(self):
        self.workspace_fixture()
        self.environment['MACSEED_CAPTURE_DIAGNOSTICS'] = '1'
        expected = self.prepare(self.selection)['prepared_capture_id']
        (self.home / 'Projects/fixture-repo/tracked.txt').write_text('private edit\n')
        target = self.root / 'selection.mbt'
        result, events = self.execute(expected, destination=target)
        self.assertEqual(result.returncode, 0, events[-1])
        self.assertNotIn('generated/workspace/repositories.conf', bundle.validate_archive(target))
        wider = dict(self.selection, categories=['homebrew-packages', 'git-repositories'])
        result, events = self.execute(expected, wider)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data'], dict(code='stale_prepared_capture', publication_occurred=False,
            failure_class='freshness', freshness_check='capture', delta_class='changed', evidence_status='available',
            domain='orchestration', capture_check='prepared_capture_id', discrepancy='selection'))
        self.assertFalse((self.root / 'captured.mbt').exists())

    def test_git_repositories_success_is_selectable(self):
        self.workspace_fixture()
        prepared = self.prepare()
        row = next(row for row in prepared['inventory'] if row['domain'] == 'git-repositories')
        self.assertEqual(row['status'], 'present')
        self.assertIsNone(row['reason'])
        self.assertEqual(row['selection_mode'], 'items')
        self.assertEqual([item['label'] for item in row['items']], ['fixture-repo'])
        selection = {'categories': [], 'items': {'git-repositories': [row['items'][0]['item_id']]}, 'secure_identities': []}
        self.assertEqual(self.prepare(selection)['selection'], selection)

    def test_vscode_descriptors_selected_metadata_only_and_legacy_omission(self):
        self.workspace_fixture()
        contract = bundle.workspace_contract()
        for name in ('Team', 'Second'):
            (self.home / f'Projects/{name}.code-workspace').write_text(json.dumps({
                'folders': [{'path': 'fixture-repo', 'name': 'Code'}],
                'settings': {'private': 'secret-marker'}, 'tasks': {'command': 'never-run'},
                'launch': {}, 'extensions': {'recommendations': ['private.extension']}}))
        before = bundle.fingerprint(self.home)
        scan = self.prepare()
        row = next(row for row in scan['inventory'] if row['domain'] == 'vscode-workspaces')
        self.assertEqual(row['selection_mode'], 'items')
        self.assertEqual({item['label'] for item in row['items']}, {'Team.code-workspace', 'Second.code-workspace'})
        ids = sorted(item['item_id'] for item in row['items'])
        for count in (0, 1, 2):
            selection = dict(categories=['git-repositories'], items={}, secure_identities=[])
            if count:
                selection['items']['vscode-workspaces'] = ids[:count]
            prepared = self.prepare(selection)
            destination = self.root / f'descriptors-{count}.mbt'
            result, events = self.execute(prepared['prepared_capture_id'], selection, destination)
            self.assertEqual(result.returncode, 0, events)
            files = bundle.validate_archive(destination)
            sections, _ = bundle.parse_blueprint(files['blueprint.conf'])
            self.assertEqual(sections.get('vscode-workspaces', []), ids[:count])
            if count:
                values = json.loads(files[contract.VSCODE])['items']
                self.assertEqual({value['item_id'] for value in values}, set(ids[:count]))
                self.assertEqual(events[-2]['data']['bundle']['selected_item_counts']['vscode-workspaces'], count)
            else:
                self.assertNotIn('vscode-workspaces', sections)
                self.assertNotIn(contract.VSCODE, files)
            for private in (b'secret-marker', b'never-run', b'private.extension', str(self.home).encode()):
                self.assertNotIn(private, b''.join(files.values()))
                self.assertNotIn(private.decode(), json.dumps(events))
        result, events = self.invoke_capture(selection=dict(categories=[],
            items={'vscode-workspaces': ids[:1]}, secure_identities=[]))
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data']['code'], 'workspace_dependency_missing')
        self.assertEqual(bundle.fingerprint(self.home), before)

    def role_overlap_roundtrip(self, folders, git):
        from workspace_fixture import repository
        self.fixture(workspace=True)
        repository(self.home, 'standalone')
        before = bundle.fingerprint(self.home)
        config_before = bundle.fingerprint(self.project / 'config')
        scan = self.prepare()
        selected = sorted(row['domain'] for row in scan['inventory'] if row['status'] == 'present'
                          and row['domain'] not in ('workspace-folders', 'git-repositories'))
        if folders:
            selected.append('workspace-folders')
        if git:
            selected.append('git-repositories')
        selection = dict(categories=sorted(selected), items={}, secure_identities=[])
        destination = self.root / 'role-overlap.mbt'
        confirmation = self.prepare(selection)
        self.assertEqual(confirmation['selection'], selection)
        self.assertFalse(destination.exists())
        result, events = self.execute(confirmation['prepared_capture_id'], selection, destination)
        self.assertEqual(result.returncode, 0, events[-1])
        self.assertTrue(events[-2]['data']['publication_occurred'])
        self.assertEqual(destination.stat().st_mode & 0o777, 0o600)
        files = bundle.validate_archive(destination)
        sections, _ = bundle.parse_blueprint(files['blueprint.conf'])
        self.assertEqual(sections['workspace-folders'], ['standalone'] if folders else [])
        contract = bundle.workspace_contract()
        checkout = contract.identity('checkout', 'standalone')
        self.assertEqual(sections['git-repositories'], [checkout] if git else [])
        self.assertEqual(bundle.validate_workspace(files, exact=True), {'workspace-topology': 1} if git else {})
        if folders:
            self.assertEqual(files['generated/workspace/folders.conf'], b'standalone|workspace\n')
        if git:
            self.assertEqual(contract.repository_records(files[contract.REPOSITORIES])[checkout]['path'], '~/standalone')
            self.assertEqual(json.loads(files[contract.TOPOLOGY])['groups'][0]['base_item_id'], checkout)
        else:
            self.assertNotIn(contract.REPOSITORIES, files)
            self.assertNotIn(contract.TOPOLOGY, files)
        request = dict(protocol_version=1, operation_id='inspect-role-overlap', operation='bundle_inspect',
                       parameters=dict(path=str(destination)))
        inspected = self.run_core(request)
        self.assertEqual(inspected.returncode, 0)
        inspected_events = [json.loads(line) for line in inspected.stdout.splitlines()]
        self.assertEqual(inspected_events[-1]['type'], 'completed')
        self.assertEqual(inspected_events[-2]['data']['selected_item_counts']['workspace-folders'], int(folders))
        self.assertEqual(inspected_events[-2]['data']['selected_item_counts']['git-repositories'], int(git))
        if git:
            # Execute still requires the exact freshly prepared identity.
            result, events = fixtures.RestorePrepareTests.execute(self, '0' * 64, path=destination, timeout=CORE_OPERATION_SECONDS)
            self.assertEqual(result.returncode, 2)
            self.assertEqual(events[-1]['data']['code'], 'stale_plan')
            self.assertFalse(events[-1]['data']['publication_started'])
            self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])
        self.assertEqual(bundle.fingerprint(self.home), before)
        self.assertEqual(bundle.fingerprint(self.project / 'config'), config_before)
        self.assertFalse(Path(self.environment['TEST_MUTATIONS']).exists())

    def test_role_overlap_both_selected_publish_and_inspect(self):
        self.role_overlap_roundtrip(True, True)

    def test_role_overlap_folder_only_publish_and_inspect(self):
        self.role_overlap_roundtrip(True, False)

    def test_role_overlap_git_only_publish_and_inspect(self):
        self.role_overlap_roundtrip(False, True)

    def test_role_overlap_neither_selected_publish_and_inspect(self):
        self.role_overlap_roundtrip(False, False)

    def test_review_destination_fresh_prepare_workspace_selection_matrix(self):
        from workspace_fixture import linked
        self.workspace_fixture(duplicate=True)
        base = self.home / 'Projects/fixture-repo'
        linked(base, self.home / 'Projects/feature', (base / '.git/refs/heads/main').read_text().strip())
        before = bundle.fingerprint(self.home)
        scan = self.prepare()
        whole = sorted(row['domain'] for row in scan['inventory'] if row['status'] == 'present')
        contract = bundle.workspace_contract()
        base_id = contract.identity('checkout', 'Projects/fixture-repo')
        linked_id = contract.identity('checkout', 'Projects/feature')
        selections = [
            dict(categories=whole, items={}, secure_identities=[]),
            dict(categories=[], items={'workspace-folders': ['Projects'],
                 'git-repositories': [base_id, linked_id]}, secure_identities=[]),
            dict(categories=['homebrew-packages', 'workspace-folders'], items={}, secure_identities=[]),
        ]
        for index, selection in enumerate(selections):
            with self.subTest(selection=index):
                destination = self.root / f'review-{index}.mbt'
                result, events = self.invoke_capture(selection=selection)
                self.assertEqual(result.returncode, 0)
                confirmation = events[-2]['data']
                self.assertEqual(confirmation['selection']['categories'], sorted(selection['categories']))
                self.assertEqual(confirmation['selection']['items'],
                                 {domain: sorted(items) for domain, items in selection['items'].items()})
                self.assertEqual(events[-1]['type'], 'completed')
                self.assertFalse(destination.exists())
                self.assertFalse(any(event.get('data', {}).get('phase') == 'bundle_creation' for event in events))
        self.assertEqual(bundle.fingerprint(self.home), before)
        self.assertFalse(Path(self.environment['TEST_MUTATIONS']).exists())

    def test_review_conflicts_are_typed_and_explicit_correction_prepares(self):
        from workspace_fixture import linked, repository
        self.workspace_fixture()
        base = self.home / 'Projects/fixture-repo'
        linked(base, self.home / 'Projects/feature', (base / '.git/refs/heads/main').read_text().strip())
        repository(self.home, 'Projects/fixture-repo/nested')
        before = bundle.fingerprint(self.home)
        scan = self.prepare()
        self.assertEqual(next(row for row in scan['inventory'] if row['domain'] == 'git-repositories')['status'], 'present')
        linked_id = bundle.workspace_contract().identity('checkout', 'Projects/feature')
        nested_id = bundle.workspace_contract().identity('checkout', 'Projects/fixture-repo/nested')
        for selected in ([linked_id], [nested_id]):
            selection = dict(categories=[], items={'git-repositories': selected}, secure_identities=[])
            result, events = self.invoke_capture(selection=selection)
            self.assertEqual(result.returncode, 2)
            self.assertIn({'type': 'phase_completed', 'phase': 'discovery'},
                          [dict(type=e['type'], phase=e.get('data', {}).get('phase')) for e in events])
            self.assertEqual(events[-1]['data'], dict(code='workspace_dependency_missing', publication_occurred=False))
            self.assertNotIn(str(self.home), json.dumps(events))
            self.assertNotIn('example.invalid', json.dumps(events))
        # Explicitly select the required base/parent; Core never adds dependencies.
        corrected = dict(categories=['git-repositories'], items={'workspace-folders': ['Projects']}, secure_identities=[])
        self.assertEqual(self.prepare(corrected)['selection'], corrected)
        self.assertEqual(bundle.fingerprint(self.home), before)
        self.assertFalse((self.root / 'captured.mbt').exists())

    def test_missing_staged_input_is_not_a_workspace_selection_conflict(self):
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        import capture
        rows = [dict(domain='homebrew-packages', status='present',
                     items=[dict(item_id='fixture', _source='fixture')])]
        with self.assertRaises(capture.CaptureError) as failure:
            capture.prepared(self.stage, rows, dict(status='unavailable', items=[]),
                             dict(categories=['homebrew-packages'], items={}, secure_identities=[]))
        self.assertEqual(failure.exception.code, 'capture_inventory_invalid')
        self.assertEqual(capture.typed_selection(None, rows), [])
        for selected in ({'categories': ['shell-zsh'], 'items': {}},
                         {'categories': [], 'items': {'shell-zsh': []}},
                         {'categories': [], 'items': {'shell-zsh': ['shell-function:' + 'a' * 64]}}):
            with self.subTest(selected=selected), self.assertRaises(capture.CaptureError) as missing:
                capture.typed_selection(selected, rows)
            self.assertEqual(missing.exception.code, 'invalid_selection')

    def test_workspace_observation_failure_remains_non_selectable(self):
        # Malformed Git configuration is an observation error, not absence.
        self.workspace_fixture()
        (self.home / 'Projects/fixture-repo/.git/config').write_text('[broken\n')
        prepared = self.prepare()
        for domain in ('workspace-folders', 'git-repositories'):
            row = next(row for row in prepared['inventory'] if row['domain'] == domain)
            self.assertEqual(row['status'], 'observation_error')
            self.assertEqual(row['reason'], 'observation_failed')
            self.assertEqual(row['items'], [])
            result, events = self.invoke_capture(selection={
                'categories': [domain], 'items': {}, 'secure_identities': []})
            self.assertEqual(result.returncode, 2)
            self.assertEqual(events[-1]['data']['code'], 'capture_source_unavailable')

    def test_topology_capture_full_partial_dependencies_and_restore_block(self):
        from workspace_fixture import linked
        self.workspace_fixture(duplicate=True)
        base = self.home / 'Projects/fixture-repo'
        oid = (base / '.git/refs/heads/main').read_text().strip()
        linked(base, self.home / 'Projects/feature', oid)
        (base / 'nested-folder').mkdir()
        self.environment['MACSEED_WORKSPACE_ROOTS'] = 'Projects/fixture-repo/nested-folder'
        before = bundle.fingerprint(self.home)
        inventory = self.prepare()
        row = next(row for row in inventory['inventory'] if row['domain'] == 'git-repositories')
        self.assertEqual(row['status'], 'present')
        self.assertEqual(len(row['items']), 3)
        contract = bundle.workspace_contract()
        base_id = contract.identity('checkout', 'Projects/fixture-repo')
        linked_id = contract.identity('checkout', 'Projects/feature')
        self.assertIn(linked_id, [item['item_id'] for item in row['items']])
        invalid = {'categories': [], 'items': {'git-repositories': [linked_id]}, 'secure_identities': []}
        result, events = self.invoke_capture(selection=invalid)
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'workspace_dependency_missing')
        nested = {'categories': [], 'items': {'workspace-folders': ['Projects/fixture-repo/nested-folder']},
                  'secure_identities': []}
        self.assertEqual(self.prepare(nested)['selection'], nested)
        partial = {'categories': [], 'items': {'git-repositories': [base_id, linked_id]}, 'secure_identities': []}
        full = {'categories': ['git-repositories'], 'items': {}, 'secure_identities': []}
        for count, selection in ((2, partial), (3, full)):
            prepared = self.prepare(selection)
            destination = self.root / f'topology-{count}.mbt'
            result, events = self.execute(prepared['prepared_capture_id'], selection, destination)
            self.assertEqual(result.returncode, 0, events)
            self.assertTrue(events[-2]['data']['publication_occurred'])
            files = bundle.validate_archive(destination)
            sections, _ = bundle.parse_blueprint(files['blueprint.conf'])
            self.assertEqual(len(sections['git-repositories']), count)
            self.assertEqual(bundle.validate_workspace(files, exact=True), {'workspace-topology': 1})
            self.assertNotIn(str(self.home).encode(), b''.join(files.values()))
            if count == 2:
                self.assertNotIn(b'Other/fixture-repo', b''.join(files.values()))
            target = self.root / f'restore-{count}'
            target.mkdir()
            with self.assertRaises(bundle.Unsupported):
                bundle.unpack(destination, target, str(self.home))
            self.assertFalse(list(target.iterdir()))
        self.assertEqual(bundle.fingerprint(self.home), before)
        self.assertFalse(Path(self.environment['TEST_MUTATIONS']).exists())

    def test_topology_git_capability_is_explicitly_unsupported(self):
        self.workspace_fixture()
        # Old Git advertises --porcelain but no -z. No line-parser fallback.
        git = self.root / 'bin/git'
        native_git = shutil.which('git')
        git.write_text('#!/bin/bash\ncase "$*" in\n'
                       ' --version) echo "git version 2.24.3" ;;\n'
                       ' "worktree list -h") echo "    --porcelain"; exit 129 ;;\n'
                       ' *) exec "' + native_git + '" "$@" ;;\nesac\n')
        git.chmod(0o700)
        prepared = self.prepare()
        row = next(row for row in prepared['inventory'] if row['domain'] == 'git-repositories')
        self.assertEqual(row['status'], 'unsupported')
        self.assertEqual(row['reason'], 'workspace_topology_unsupported')
        self.assertEqual(row['items'], [])

    def test_invalid_selection_and_unavailable_rejection(self):
        self.fixture()
        for selection in ([], {'categories': [], 'items': None, 'secure_identities': []},
                          {'categories': [], 'items': {'homebrew-packages': None}, 'secure_identities': []},
                          {'categories': ['unknown'], 'items': {}, 'secure_identities': []},
                          {'categories': [], 'items': {'homebrew-packages': ['unknown']}, 'secure_identities': []},
                          {'categories': ['homebrew-packages', 'homebrew-packages'], 'items': {}, 'secure_identities': []},
                          {'categories': [], 'items': {}, 'secure_identities': ['unknown']}):
            result, events = self.invoke_capture(selection=selection)
            self.assertEqual(result.returncode, 2, events)
            self.assertIn(events[-1]['data']['code'], ('invalid_selection', 'invalid_secure_selection'))
        result, events = self.invoke_capture(selection={'categories': ['vscode-extensions'], 'items': {}, 'secure_identities': []})
        self.assertEqual(events[-1]['data']['code'], 'capture_source_unavailable')

    def test_malformed_observed_inventory_is_not_selectable(self):
        self.fixture()
        self.environment['CAPTURE_ITEM'] = 'https://user:PRIVATE_TOKEN@example.test/formula'
        prepared = self.prepare()
        row = next(row for row in prepared['inventory'] if row['domain'] == 'homebrew-packages')
        self.assertEqual(row['status'], 'observation_error')
        self.assertEqual(row['reason'], 'inventory_invalid')
        self.assertEqual(row['items'], [])
        self.assertNotIn('PRIVATE_TOKEN', json.dumps(prepared))

    def test_bundle_publication_validation_and_restore(self):
        self.fixture()
        prepared = self.prepare(self.selection)
        result, events = self.execute(prepared['prepared_capture_id'])
        self.assertEqual(result.returncode, 0, events)
        destination = self.root / 'captured.mbt'
        bundle.validate_archive(destination)
        self.assertTrue(events[-2]['data']['publication_occurred'])
        self.assertEqual(destination.stat().st_mode & 0o777, 0o600)
        request = {'protocol_version': 1, 'operation_id': 'restore-test', 'operation': 'restore_prepare',
                   'parameters': {'path': str(destination), 'disabled_groups': [], 'include_secure': False}}
        restored = self.run_core(request)
        self.assertEqual(restored.returncode, 0, restored.stdout)
        result, events = self.execute(prepared['prepared_capture_id'])
        self.assertEqual(events[-1]['data']['code'], 'invalid_destination')

    def test_signalled_validation_never_publishes(self):
        self.fixture()
        plan = self.prepare(self.selection)
        script = self.project / 'bootstrap.sh'
        text = script.read_text()
        self.assertTrue(text.startswith('#!/bin/bash\n'))
        marker = self.root / 'validator'
        self.environment['VALIDATOR_MARKER'] = str(marker)
        script.write_text(text.replace('#!/bin/bash\n', '#!/bin/bash\n'
            'if [[ "$1" == --dry-run ]]; then echo hit > "$VALIDATOR_MARKER"; kill -KILL "$$"; fi\n', 1))
        result, events = self.execute(plan['prepared_capture_id'])
        self.assertEqual(marker.read_text(), 'hit\n')
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]['data'], dict(code='capture_validation_failed', publication_occurred=False,
            phase='validation', failure_class='execution', native_signal=9))
        self.assertFalse(any(e['type'] in ('completed', 'secure_packaging', 'secure_challenge_waiting') for e in events))
        self.assertFalse((self.root / 'captured.mbt').exists())

    def test_signalled_validator_cannot_start_selected_secure_export(self):
        prepared = self.secure_fixture()
        entry = self.project / 'bootstrap.sh'
        text = entry.read_text()
        self.assertTrue(text.startswith('#!/bin/bash\n'))
        entry.write_text(text.replace('#!/bin/bash\n',
            '#!/bin/bash\nif [[ "$1" == --dry-run ]]; then kill -KILL "$$"; fi\n', 1))
        request = {'protocol_version': 1, 'operation_id': 'capture-secure', 'operation': 'capture_execute',
                   'parameters': {'selection': self.selection, 'destination': str(self.root / 'captured.mbt'),
                                  'expected_prepared_capture_id': prepared['prepared_capture_id']}}
        parent, endpoint = socket.socketpair()
        with parent, endpoint:
            result = subprocess.run(['bash', 'modules/core/application-interface/core.sh',
                                     '--secure-fd', str(endpoint.fileno())],
                                    env=self.environment, cwd=self.project, pass_fds=(endpoint.fileno(),),
                                    input=json.dumps(request).encode(), capture_output=True, timeout=CORE_OPERATION_SECONDS)
            endpoint.close()
            self.assertEqual(parent.recv(1), b'')
        events = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data'], dict(code='capture_validation_failed', publication_occurred=False,
            phase='validation', failure_class='execution', native_signal=9))
        self.assertFalse((self.root / 'captured.mbt').exists())

    def test_capture_outer_cleanup_single_terminal(self):
        child = ("import runpy, sys; "
                 "sys.exit(runpy.run_path(sys.argv[1])['capture_terminal_fixture']('outer-test', sys.argv[2]))")
        for mode, status, code in [('success', 0, None), ('validation', 2, 'capture_validation_failed'),
                                   ('cancel', 130, 'cancelled'), ('cleanup', 2, 'publication_cleanup_failed')]:
            with self.subTest(mode=mode):
                result = subprocess.run([sys.executable, '-I', '-B', '-c', child, str(Path(__file__).resolve()), mode],
                                        env=self.environment, cwd=self.project, stdin=subprocess.DEVNULL,
                                        capture_output=True, timeout=CORE_OPERATION_SECONDS)
                self.assertEqual(result.returncode, status)
                self.assertNotIn(b'PRIVATE_CLEANUP', result.stdout + result.stderr)
                events = [json.loads(line) for line in result.stdout.splitlines()]
                self.assertEqual(events[0]['type'], 'started')
                self.assertTrue(all(e['protocol_version'] == 1 and e['operation_id'] == 'outer-test' for e in events))
                self.assertTrue(all(a['sequence'] < b['sequence'] for a, b in zip(events, events[1:])))
                endings = [e['type'] for e in events if e['type'] in ('result', 'completed', 'failed', 'cancelled')]
                self.assertEqual(endings, ['failed'] if code else ['result', 'completed'])
                self.assertEqual(events[-1]['type'], endings[-1])
                facts = events[-1 if code else -2]['data']
                self.assertEqual(facts.get('code'), code)
                self.assertIs(facts['publication_occurred'], mode != 'validation')
                if mode == 'cleanup':
                    self.assertEqual((facts['effect_scope'], facts['effect_status'], facts['failure_class']),
                                     ('bundle', 'committed', 'cleanup'))
                    self.assertIs(facts['cleanup_failed'], True)
                    self.assertNotIn('postcheck_failed', facts)

    def test_committed_capture_cleanup_failure_retains_publication(self):
        self.fixture()
        plan = self.prepare(self.selection)
        adapter = self.project / 'modules/bundle/bundle.py'
        with adapter.open('a') as stream:
            stream.write("""
_unlink = os.unlink
def fail_committed_cleanup(path, **kwargs):
    if Path(path).name.startswith('.bundle-') and Path(path).stat().st_nlink == 2:
        _unlink(path, **kwargs)
        raise PermissionError('fixture cleanup')
    return _unlink(path, **kwargs)
os.unlink = fail_committed_cleanup
""")
        result, events = self.execute(plan['prepared_capture_id'])
        self.assertEqual(result.returncode, 2)
        self.assertIn('blueprint.conf', bundle.validate_archive(self.root / 'captured.mbt'))
        self.assertEqual(events[-1]['type'], 'failed')
        self.assertTrue(events[-1]['data']['publication_occurred'])
        failure = events[-1]['data']
        self.assertEqual(failure['code'], 'publication_cleanup_failed')
        self.assertEqual((failure['effect_scope'], failure['effect_status'], failure['failure_class'], failure['cleanup_failed']),
                         ('bundle', 'committed', 'cleanup', True))

    def test_invalid_published_bundle_does_not_emit_success(self):
        self.fixture()
        prepared = self.prepare(self.selection)
        # Corrupt only the disposable fixture's published archive after the real
        # pack returns. Production inspection and terminal handling must reject it.
        fixture_bundle = self.project / 'modules/bundle/bundle.py'
        self.assertIn(self.root, fixture_bundle.resolve().parents)
        self.assertNotIn(ROOT, fixture_bundle.resolve().parents)
        self.assertFalse(fixture_bundle.samefile(ROOT / 'modules/bundle/bundle.py'))
        original = fixture_bundle.read_bytes()
        self.addCleanup(fixture_bundle.write_bytes, original)
        with fixture_bundle.open('a') as stream:
            stream.write('''
_fixture_pack = pack
def pack(*args, **kwargs):
    result = _fixture_pack(*args, **kwargs)
    with args[1].open('ab') as archive:
        archive.write(b'invalid trailer')
    return result
''')
        result, events = self.execute(prepared['prepared_capture_id'])
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['type'], 'failed')
        self.assertEqual(events[-1]['data'], {'code': 'capture_failed', 'publication_occurred': True,
            'effect_scope': 'bundle', 'effect_status': 'committed', 'failure_class': 'postcondition', 'postcheck_failed': True})
        self.assertTrue(any(e['type'] == 'phase_started' and e['data'].get('phase') == 'bundle_creation' for e in events))
        self.assertFalse(any(e['type'] in ('result', 'completed') or
                             (e['type'] == 'phase_completed' and e['data'].get('phase') == 'bundle_creation') for e in events))
        destination = self.root / 'captured.mbt'
        self.assertTrue(destination.exists())
        with self.assertRaises(bundle.Invalid): bundle.validate_archive(destination)

    def test_stale_and_failure_leave_no_bundle(self):
        self.fixture()
        prepared = self.prepare(self.selection)
        self.environment['CAPTURE_ITEM'] = 'changed-formula'
        result, events = self.execute(prepared['prepared_capture_id'])
        self.assertEqual(events[-1]['data']['code'], 'stale_prepared_capture')
        self.assertFalse((self.root / 'captured.mbt').exists())
        self.environment['CAPTURE_FAIL'] = 'true'
        result, events = self.execute(prepared['prepared_capture_id'])
        self.assertEqual(events[-1]['data']['code'], 'capture_source_unavailable')
        self.assertFalse(events[-1]['data']['publication_occurred'])

    def test_item_subset_blueprint_projection(self):
        self.fixture()
        self.environment['CAPTURE_ITEM'] = 'one\ntwo'
        selected = {'categories': [], 'items': {'homebrew-packages': ['two']}, 'secure_identities': []}
        prepared = self.prepare(selected)
        result, events = self.execute(prepared['prepared_capture_id'], selected)
        self.assertEqual(result.returncode, 0, events)
        files = bundle.validate_archive(self.root / 'captured.mbt')
        self.assertIn(b'two\n', files['blueprint.conf'])
        self.assertNotIn(b'one\n', files['blueprint.conf'])
        self.assertEqual(files['generated/brew-packages.conf'], b'two\n')

    def test_production_scan_private_values_not_exposed(self):
        self.fixture(real=True)
        (self.home / '.gitconfig').write_text('[user]\nname = PRIVATE_IDENTITY\n')
        path = self.root / 'bin/defaults'
        path.write_text('#!/bin/bash\necho "The domain/default pair of ($2, $3) does not exist" >&2\nexit 1\n')
        path.chmod(0o700)
        prepared = self.prepare()
        self.assertNotIn('PRIVATE_IDENTITY', json.dumps(prepared))
        self.assertTrue(any(row['domain'] == 'git-configuration' and row['status'] == 'present' for row in prepared['inventory']))

    def macos27_fixture(self):
        self.fixture(real=True)
        (self.root / 'bin/sw_vers').write_text('#!/bin/bash\necho 27.2\n')
        defaults = self.root / 'bin/defaults'
        defaults.write_text('''#!/bin/bash
case "$3" in
 AppleShowAllExtensions|autohide|NSCloseAlwaysConfirmsChanges|Clicking)
  case "$1" in read-type) echo 'Type is boolean' ;; read) echo true ;; *) exit 2 ;; esac ;;
 KeyRepeat)
  case "$1" in read-type) echo 'Type is integer' ;; read) echo 6 ;; *) exit 2 ;; esac ;;
 *) domain="$2"; [[ "$domain" != NSGlobalDomain ]] || domain=kCFPreferencesAnyApplication
    echo "Error: Could not find key '$3' in domain '$domain'." >&2; exit 1 ;;
esac
''')
        defaults.chmod(0o700)

    def test_macos27_optional_preferences_capture(self):
        self.macos27_fixture()
        prepared = self.prepare()
        rows = {row['domain']: row for row in prepared['inventory']}
        for category in ('finder', 'dock', 'windows', 'keyboard', 'trackpad'):
            self.assertEqual(rows['macos-' + category]['status'], 'present')
            self.assertEqual(len(rows['macos-' + category]['included_settings']), 1)
        self.assertEqual(rows['macos-screenshots']['status'], 'present')
        self.assertEqual(rows['macos-screenshots']['included_settings'], [{'id': 'location', 'label': 'Save location'}])

    def test_macos_metadata_does_not_change_prepared_identity(self):
        self.fixture()
        spec = importlib.util.spec_from_file_location('capture_metadata_fixture', self.project / 'modules/core/application-interface/capture.py')
        api = importlib.util.module_from_spec(spec)
        previous_path = sys.path[:]
        sys.path.insert(0, str(self.project / 'modules/core/application-interface'))
        try:
            spec.loader.exec_module(api)
        finally:
            sys.path[:] = previous_path
        bundle.write_file(self.stage / 'generated/macos/dock.conf', b'com.apple.dock|autohide|bool|true\n')
        rows = [{'domain': 'macos-dock', 'status': 'present', 'reason': None, 'selection_mode': 'category', 'items': []}]
        secure = {'status': 'unavailable', 'items': []}
        fingerprints = {str(path.relative_to(self.stage)): bundle.digest(bundle.checked_file(path))
                        for path in sorted((self.stage / 'generated').rglob('*')) if path.is_file()}
        legacy = {'schema': 1, 'inputs': fingerprints, 'inventory': rows, 'secure': secure, 'selection': None}
        expected = bundle.digest(json.dumps(legacy, sort_keys=True, separators=(',', ':')).encode())
        first, _, _ = api.prepared(self.stage, rows, secure, None)
        self.assertEqual(first['prepared_capture_id'], expected)
        definitions = self.project / 'modules/settings/macos/records.sh'
        definitions.write_text(definitions.read_text().replace('Auto-hide', 'Hide Dock automatically'))
        second, _, _ = api.prepared(self.stage, rows, secure, None)
        self.assertEqual(second['prepared_capture_id'], expected)
        self.assertEqual(second['inventory'][0]['included_settings'], [{'id': 'autohide', 'label': 'Hide Dock automatically'}])
        # Legacy readers retain the same status, item inventory and selection.
        legacy_row = {key: value for key, value in first['inventory'][0].items() if key != 'included_settings'}
        self.assertEqual(legacy_row, rows[0])

    def test_window_manager_included_settings_only_observed(self):
        self.fixture(real=True)
        settings = [('EnableStandardClickToShowDesktop', 'Click wallpaper to reveal Desktop'), ('EnableTilingByEdgeDrag', 'Tile windows by dragging to edges'), ('EnableTopTilingByEdgeDrag', 'Fill window by dragging to top'), ('EnableTiledWindowMargins', 'Tiled window margins')]
        defaults = self.root / 'bin/defaults'
        cases = '|'.join('"' + key + '"' for key, _ in settings)
        present = ('#!/bin/bash\nif [[ "$2" == com.apple.WindowManager ]]; then\n'
                   ' case "$3" in ' + cases + ')\n'
                   ' case "$1" in read-type) echo "Type is boolean"; exit 0 ;;'
                   ' read) echo false; exit 0 ;; esac ;; esac\nfi\n'
                   'echo "The domain/default pair of ($2, $3) does not exist" >&2; exit 1\n')
        defaults.write_text(present)
        defaults.chmod(0o700)
        row = next(row for row in self.prepare()['inventory'] if row['domain'] == 'macos-windows')
        self.assertEqual(row['status'], 'present')
        self.assertEqual(row['included_settings'], [{'id': key, 'label': label} for key, label in settings])
        defaults.write_text('#!/bin/bash\necho "The domain/default pair of ($2, $3) does not exist" >&2; exit 1\n')
        row = next(row for row in self.prepare()['inventory'] if row['domain'] == 'macos-windows')
        self.assertEqual((row['status'], row['included_settings']), ('unavailable', []))

    def test_macos_included_settings_are_effective_value_free_metadata(self):
        self.fixture(real=True)
        defaults = self.root / 'bin/defaults'
        defaults.write_text('''#!/bin/bash
case "$*" in
 "read-type NSGlobalDomain AppleShowAllExtensions"|"read-type com.apple.dock autohide"|"read-type com.apple.AppleMultitouchTrackpad Clicking"|"read-type com.apple.screencapture disable-shadow"|"read-type com.apple.screencapture show-thumbnail") echo 'Type is boolean' ;;
 "read-type com.apple.finder NewWindowTarget"|"read-type com.apple.dock orientation"|"read-type NSGlobalDomain AppleWindowTabbingMode"|"read-type com.apple.screencapture location") echo 'Type is string' ;;
 "read-type NSGlobalDomain KeyRepeat") echo 'Type is integer' ;;
 "read NSGlobalDomain AppleShowAllExtensions"|"read com.apple.dock autohide"|"read com.apple.AppleMultitouchTrackpad Clicking"|"read com.apple.screencapture disable-shadow") echo true ;;
 "read com.apple.screencapture show-thumbnail") echo false ;;
 "read com.apple.finder NewWindowTarget") echo PfLo ;;
 "read com.apple.dock orientation") echo unsupported-position ;;
 "read NSGlobalDomain AppleWindowTabbingMode") echo manual ;;
 "read NSGlobalDomain KeyRepeat") echo 6 ;;
 "read com.apple.screencapture location") echo "$HOME/PRIVATE_LOCATION" ;;
 *) echo "The domain/default pair of ($2, $3) does not exist" >&2; exit 1 ;;
esac
''')
        defaults.chmod(0o700)
        expected = {'macos-finder': ('AppleShowAllExtensions', 'Show extensions'),
                    'macos-dock': ('autohide', 'Auto-hide'),
                    'macos-windows': ('AppleWindowTabbingMode', 'Window tabbing'),
                    'macos-keyboard': ('KeyRepeat', 'Key repeat'),
                    'macos-trackpad': ('Clicking', 'Tap to click'),
                    'macos-screenshots': ('location', 'Save location')}
        prepared = self.prepare()
        for row in prepared['inventory']:
            if row['domain'] not in expected:
                self.assertNotIn('included_settings', row)
                continue
            identity, label = expected[row['domain']]
            settings = [{'id': identity, 'label': label}]
            if row['domain'] == 'macos-screenshots':
                settings += [{'id': 'disable-shadow', 'label': 'Window shadow'}, {'id': 'show-thumbnail', 'label': 'Floating thumbnail'}]
            self.assertEqual(row['included_settings'], settings)
            self.assertEqual(row['selection_mode'], 'category')
            self.assertEqual(row['items'], [])
            self.assertEqual(row['status'], 'present')
            if row['domain'] in ('macos-finder', 'macos-dock'):
                self.assertEqual(row['reason'], 'source_partial')
        self.assertNotIn('PRIVATE_LOCATION', json.dumps(prepared))
        self.assertNotIn('unsupported-position', json.dumps(prepared))
        selection = {'categories': sorted(expected), 'items': {}, 'secure_identities': []}
        selected = self.prepare(selection)
        self.assertEqual(selected['selection'], selection)
        self.assertEqual(selected['summary']['selected_items'], 0)
        status, events = self.execute(selected['prepared_capture_id'], selection=selection)
        self.assertEqual(status.returncode, 0, events)
        self.assertTrue(events[-2]['data']['publication_occurred'])
        self.assertEqual(set(events[-2]['data']['bundle']['selected_categories']), set(expected))
        # A supported but absent preference must not enter Included Settings.
        present_defaults = defaults.read_text()
        for absent_keys in [('disable-shadow',), ('show-thumbnail',), ('disable-shadow', 'show-thumbnail')]:
            cases = '|'.join('"read-type com.apple.screencapture ' + key + '"' for key in absent_keys)
            defaults.write_text(present_defaults.replace('case "$*" in',
                'case "$*" in\n ' + cases + ') echo "The domain/default pair of ($2, $3) does not exist" >&2; exit 1 ;;', 1))
            row = next(row for row in self.prepare()['inventory'] if row['domain'] == 'macos-screenshots')
            self.assertEqual(row['status'], 'present')
            self.assertEqual(row['included_settings'], [setting for setting in [
                {'id': 'location', 'label': 'Save location'},
                {'id': 'disable-shadow', 'label': 'Window shadow'},
                {'id': 'show-thumbnail', 'label': 'Floating thumbnail'}]
                if setting['id'] not in absent_keys])
        # A qualified implicit Desktop is a requirement even without native keys.
        defaults.write_text('#!/bin/bash\necho "The domain/default pair of ($2, $3) does not exist" >&2\nexit 1\n')
        for row in self.prepare()['inventory']:
            if row['domain'] in expected:
                if row['domain'] == 'macos-screenshots':
                    self.assertEqual(row['included_settings'], [{'id': 'location', 'label': 'Save location'}])
                    self.assertEqual(row['status'], 'present')
                else:
                    self.assertEqual(row['included_settings'], [])
                    self.assertEqual(row['status'], 'unavailable')
        selection = {'categories': ['macos-screenshots'], 'items': {}, 'secure_identities': []}
        prepared = self.prepare(selection)
        destination = self.root / 'desktop.mbt'
        status, events = self.execute(prepared['prepared_capture_id'], selection=selection, destination=destination)
        self.assertEqual(status.returncode, 0, events)
        self.assertEqual(bundle.validate_archive(destination)['generated/macos/screenshots.conf'],
                         b'com.apple.screencapture|location|string|~/Desktop\n')
        (self.root / 'bin/sw_vers').write_text('#!/bin/bash\necho 27.0\n')
        row = next(row for row in self.prepare()['inventory'] if row['domain'] == 'macos-screenshots')
        self.assertEqual(row['status'], 'present')
        self.assertEqual(row['included_settings'], [{'id': 'location', 'label': 'Save location'}])
        # A read failure is never the implicit Desktop on either native backend.
        defaults.write_text('#!/bin/bash\nexit 2\n')
        for version in ('26.7.1', '27.0'):
            (self.root / 'bin/sw_vers').write_text('#!/bin/bash\necho ' + version + '\n')
            for row in self.prepare()['inventory']:
                if row['domain'] in expected:
                    self.assertEqual(row['included_settings'], [])
                    self.assertEqual(row['status'], 'observation_error')

    def test_cancellation_cleanup_and_no_terminal_input(self):
        self.fixture()
        baseline = set(Path('/private/tmp').glob('macseed-capture-*'))
        brew = self.root / 'bin/brew'
        brew.write_text('#!/bin/bash\nread -r answer && exit 2\ntouch "$CAPTURE_STARTED"\nsleep 30\n')
        self.environment['CAPTURE_STARTED'] = str(self.root / 'started')
        request = {'protocol_version': 1, 'operation_id': 'cancel-test', 'operation': 'capture_prepare', 'parameters': {'selection': None}}
        child = subprocess.Popen(['bash', str(self.project / 'modules/core/application-interface/core.sh')],
                                 cwd=self.project, env=self.environment, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, start_new_session=True)
        self.addCleanup(stop_core, child)
        child.stdin.write(json.dumps(request).encode()); child.stdin.close(); child.stdin = None
        deadline = time.monotonic() + 10
        while not (self.root / 'started').exists() and child.poll() is None and time.monotonic() < deadline:
            time.sleep(.05)
        self.assertTrue((self.root / 'started').exists())
        child.send_signal(signal.SIGTERM)
        output, _ = child.communicate(timeout=CONTROL_SECONDS)
        events = [json.loads(line) for line in output.splitlines()]
        self.assertEqual(child.returncode, 130, events)
        self.assertEqual(sum(row['type'] in ('completed', 'failed') for row in events), 1)
        self.assertEqual(events[-1]['data']['code'], 'cancelled')
        self.assertEqual(baseline, set(Path('/private/tmp').glob('macseed-capture-*')))

    def secure_fixture(self, protected=False):
        self.fixture()
        age = shutil.which('age')
        if not age:
            self.skipTest('real age unavailable')
        (self.root / 'bin/age').unlink()
        (self.root / 'bin/age').symlink_to(age)
        ssh = self.home / '.ssh'
        ssh.mkdir(mode=0o700)
        subprocess.run(['ssh-keygen', '-q', '-t', 'ed25519', '-N', 'disposable-key-secret' if protected else '',
                        '-f', str(ssh / 'id_fixture')], check=True, timeout=INSPECTION_SECONDS)
        prepared = self.prepare()
        self.assertEqual(prepared['secure_identities']['status'], 'present')
        self.selection['secure_identities'] = [prepared['secure_identities']['items'][0]['item_id']]
        return self.prepare(self.selection)

    def test_secure_source_stamp_stale(self):
        self.environment['MACSEED_CAPTURE_DIAGNOSTICS'] = '1'
        prepared = self.secure_fixture()
        private = self.home / '.ssh/id_fixture'
        metadata = private.stat()
        os.utime(private, ns=(metadata.st_atime_ns, metadata.st_mtime_ns + 1000000000))
        result, events = self.execute(prepared['prepared_capture_id'])
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data'], dict(code='stale_prepared_capture', publication_occurred=False,
            failure_class='freshness', freshness_check='capture', delta_class='changed', evidence_status='available',
            domain='ssh-identities', capture_check='prepared_capture_id', discrepancy='identity_observation'))
        self.assertNotIn(b'id_fixture', result.stdout)
        self.assertNotIn(b'SHA256:', result.stdout)
        self.assertFalse((self.root / 'captured.mbt').exists())

    def test_empty_scope_and_unsafe_destination(self):
        self.fixture()
        selection = {'categories': [], 'items': {}, 'secure_identities': []}
        prepared = self.prepare(selection)
        result, events = self.execute(prepared['prepared_capture_id'], selection)
        self.assertEqual(result.returncode, 0, events)
        bundle.validate_archive(self.root / 'captured.mbt')
        for target in (self.root / 'absent/sub.mbt', self.root / 'bad.txt'):
            result, events = self.execute(prepared['prepared_capture_id'], selection, target)
            self.assertEqual(events[-1]['data']['code'], 'invalid_destination')

    def test_secure_metadata_and_missing_channel(self):
        prepared = self.secure_fixture()
        self.assertNotIn('PRIVATE KEY', json.dumps(prepared))
        result, events = self.execute(prepared['prepared_capture_id'])
        self.assertEqual(events[-1]['data']['code'], 'secure_bridge_required')
        self.assertFalse((self.root / 'captured.mbt').exists())

    def delay_discovery(self):
        # Hold the disposable scan until 31s have elapsed, including its actual
        # work. A busy runner doesn't pay another fixed delay on top of Discovery.
        with (self.project / 'modules/core/application-interface/capture.py').open('a') as stream:
            stream.write("""
import time
_fixture_scan = scan
def scan(root, stage, event):
    deadline = time.monotonic() + 31
    result = _fixture_scan(root, stage, event)
    time.sleep(max(0, deadline - time.monotonic()))
    return result
""")

    def answer_capture_challenge(self, channel, operation_id, kind, seen, identity, cancel):
        phase = 'Discovery and initial challenge' if not seen else 'subsequent challenge'
        try:
            frame = receive(channel, time.monotonic() + CORE_OPERATION_SECONDS)
            challenge = json.loads(frame, object_pairs_hook=unique_fields)
        except (SecureError, ValueError, OSError) as exc:
            reason = exc.code if isinstance(exc, SecureError) else type(exc).__name__
            message = f'{phase}: could not receive required {kind} ({reason})'
            if reason == 'secure_channel_timeout':
                raise TimeoutError(message) from None
            self.fail(message)
        self.assertTrue(valid_challenge(challenge, operation_id, {kind}), f'{phase}: invalid {kind} challenge')
        self.assertEqual(challenge['attempt'], 1, f'{kind}: unexpected retry')
        self.assertNotIn(challenge['challenge_id'], seen, 'reused secure challenge ID')
        seen.add(challenge['challenge_id'])
        if kind == 'ssh_key_unlock':
            expected = dict(name=identity['label'], key_type=identity['key_type'],
                            fingerprint=identity['fingerprint'], position=1, total=1)
            self.assertTrue(challenge['identity'] == expected, 'unlock challenge for unexpected identity')
        if cancel:
            response = b'C'
        elif kind == 'ssh_key_unlock':
            response = b'Sdisposable-key-secret'
        else:
            response = b'Sdisposable-bundle-secret'
        body = bytes.fromhex(challenge['challenge_id']) + response
        channel.settimeout(CONTROL_SECONDS)
        try:
            channel.sendall(struct.pack('!I', len(body)) + body)
        except socket.timeout:
            raise TimeoutError(f'{kind}: response delivery timed out') from None

    def test_secure_challenge_rejections_send_no_response(self):
        channel, peer = socket.socketpair()
        with channel, peer:
            challenge = dict(type='challenge', protocol_version=1, operation_id='capture-secure',
                             challenge_id='a' * 32, kind='bundle_encrypt', attempt=1)
            for change, seen, reason in (
                (dict(operation_id='other'), set(), 'invalid bundle_encrypt'),
                (dict(type='result'), set(), 'invalid bundle_encrypt'),
                (dict(kind='bundle_unlock'), set(), 'invalid bundle_encrypt'),
                (dict(challenge_id='bad'), set(), 'invalid bundle_encrypt'),
                (dict(attempt=2), set(), 'unexpected retry'),
                ({}, {challenge['challenge_id']}, 'reused secure challenge ID'),
            ):
                with self.subTest(change=change, reason=reason):
                    frame = json.dumps(dict(challenge, **change)).encode()
                    peer.sendall(struct.pack('!I', len(frame)) + frame)
                    with self.assertRaisesRegex(AssertionError, reason):
                        self.answer_capture_challenge(channel, 'capture-secure', 'bundle_encrypt', seen, None, False)
            identity = dict(name='id_other', key_type='ssh-ed25519', fingerprint='SHA256:' + 'A' * 43,
                            position=1, total=1)
            unlock = dict(challenge, kind='ssh_key_unlock', protocol_version=2, identity=identity)
            frame = json.dumps(unlock).encode()
            peer.sendall(struct.pack('!I', len(frame)) + frame)
            selected = dict(label='id_fixture', key_type=identity['key_type'], fingerprint=identity['fingerprint'])
            with self.assertRaisesRegex(AssertionError, 'unexpected identity'):
                self.answer_capture_challenge(channel, 'capture-secure', 'ssh_key_unlock', set(), selected, False)
            # A partial subsequent frame must exhaust its own deadline without a response.
            peer.sendall(struct.pack('!I', 20) + b'{')
            with patch.object(sys.modules[__name__], 'CORE_OPERATION_SECONDS', 0.05):
                with self.assertRaisesRegex(TimeoutError, 'subsequent challenge.*bundle_encrypt'):
                    self.answer_capture_challenge(channel, 'capture-secure', 'bundle_encrypt', {'a' * 32}, None, False)
            peer.shutdown(socket.SHUT_WR)
            with self.assertRaisesRegex(AssertionError, 'could not receive required ssh_key_unlock'):
                self.answer_capture_challenge(channel, 'capture-secure', 'ssh_key_unlock', set(), None, False)
            peer.setblocking(False)
            with self.assertRaises(BlockingIOError):
                peer.recv(1)

    def secure_execute(self, protected=False, cancel=False, delayed_discovery=False):
        prepared = self.secure_fixture(protected)
        baseline = {str(p) for pattern in ('ssh-migrate-*', 'macseed-evidence-*', 'macseed-capture-*')
                    for p in Path('/private/tmp').glob(pattern)}
        if delayed_discovery:
            self.delay_discovery()
        parent, endpoint = socket.socketpair()
        self.addCleanup(parent.close)
        self.addCleanup(endpoint.close)
        original_socket = os.fstat(endpoint.fileno())
        self.environment['CAPTURE_SECRET_SOCKET'] = str(original_socket.st_dev) + ':' + str(original_socket.st_ino)
        age_path = self.root / 'bin/age'
        real_age = str(age_path.resolve())
        age_path.unlink()
        age_path.write_text("#!/usr/bin/python3\nimport os, sys\n" +
            "for fd in range(3, 256):\n" +
            " try:\n  info = os.fstat(fd)\n except OSError:\n  continue\n" +
            " if str(info.st_dev) + ':' + str(info.st_ino) == os.environ['CAPTURE_SECRET_SOCKET']:\n  sys.exit(98)\n" +
            "if any('disposable-bundle-secret' in value or 'disposable-key-secret' in value for value in sys.argv + list(os.environ.values())):\n sys.exit(99)\n" +
            "os.execv(" + repr(real_age) + ", [" + repr(real_age) + "] + sys.argv[1:])\n")
        age_path.chmod(0o700)
        command = ['bash', str(self.project / 'modules/core/application-interface/core.sh'), '--secure-fd', str(endpoint.fileno())]
        request = {'protocol_version': 1, 'operation_id': 'capture-secure', 'operation': 'capture_execute',
                   'parameters': {'selection': self.selection, 'destination': str(self.root / 'captured.mbt'),
                                  'expected_prepared_capture_id': prepared['prepared_capture_id']}}
        identity, = prepared['secure_identities']['items']
        # Unlinked private streams keep both outputs draining independently of the
        # challenge socket, including while Core is still doing Discovery.
        with tempfile.TemporaryFile(dir=self.private_temp) as stdout, tempfile.TemporaryFile(dir=self.private_temp) as stderr:
            started = time.monotonic()
            child = subprocess.Popen(command, cwd=self.project, env=self.environment, pass_fds=(endpoint.fileno(),),
                                     stdin=subprocess.PIPE, stdout=stdout, stderr=stderr)
            try:
                endpoint.close()
                with child.stdin:
                    child.stdin.write(json.dumps(request).encode())
                seen = set()
                first = 'ssh_key_unlock' if protected else 'bundle_encrypt'
                self.answer_capture_challenge(parent, request['operation_id'], first, seen, identity, cancel)
                if delayed_discovery:
                    self.assertGreaterEqual(time.monotonic() - started, 31, 'Discovery delay was bypassed')
                if protected and not cancel:
                    self.answer_capture_challenge(parent, request['operation_id'], 'bundle_encrypt', seen, identity, False)
                # Core closes its endpoint after Capture returns. Data here is an
                # unexpected challenge. Keep our endpoint open through process exit.
                parent.settimeout(CONTROL_SECONDS if cancel else CORE_OPERATION_SECONDS)
                try:
                    self.assertTrue(parent.recv(1) == b'', 'extra secure challenge after final response')
                except socket.timeout:
                    phase = 'secure cancellation' if cancel else 'encryption/publication'
                    raise TimeoutError(f'{phase} timed out') from None
                child.wait(timeout=CONTROL_SECONDS)
            finally:
                parent.close()
                stop_core(child)
            stdout.seek(0)
            stderr.seek(0)
            output, errors = stdout.read(), stderr.read()
        self.assertEqual(baseline, {str(p) for pattern in ('ssh-migrate-*', 'macseed-evidence-*', 'macseed-capture-*')
                                    for p in Path('/private/tmp').glob(pattern)})
        events = [json.loads(line) for line in output.splitlines()]
        for private in (b'disposable-bundle-secret', b'disposable-key-secret', b'PRIVATE KEY'):
            self.assertFalse(private in output + errors, 'secure output exposed private fixture data')
        self.assertEqual(sum(row['type'] in ('completed', 'failed') for row in events), 1)
        if cancel:
            self.assertEqual(child.returncode, 130, events)
            self.assertEqual(events[-1]['type'], 'failed')
            self.assertEqual(events[-1]['data']['code'], 'secure_cancelled')
            self.assertIs(events[-1]['data']['publication_occurred'], False)
            self.assertFalse((self.root / 'captured.mbt').exists())
        else:
            self.assertEqual(child.returncode, 0, events)
            files = bundle.validate_archive(self.root / 'captured.mbt')
            self.assertIn('secure.age', files)
            self.assertEqual(events[-1]['type'], 'completed')
            self.assertIs(events[-2]['data']['publication_occurred'], True)

    def test_secure_capture_and_protected_unlock(self):
        self.secure_execute(protected=True, delayed_discovery=True)

    def test_secure_capture_without_key_unlock(self):
        self.secure_execute()

    def test_secure_cancel_does_not_publish(self):
        self.secure_execute(cancel=True, delayed_discovery=True)


if __name__ == '__main__':
    unittest.main()
