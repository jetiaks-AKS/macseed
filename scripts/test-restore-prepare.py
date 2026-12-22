#!/usr/bin/env python3
"""Isolated production Preview checks for structured Restore preparation."""

import json
import hashlib
import importlib.util
import os
import plistlib
from pathlib import Path
import runpy
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import tarfile
import time
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "modules/bundle"))
import bundle


def _effect_rows(root, script, mode, *, category='', changed=True, failed=False):
    """Run the actual decision, operation hook and private Core projection."""
    home = root / 'home'
    home.mkdir(mode=0o700, exist_ok=True)
    result = subprocess.run(['/bin/bash', '-c', r'''
source modules/core/common/common.sh || exit 99
source modules/core/verification/verification.sh || exit 99
verification_reset
MACSEED_REPORT_FD=3
exec 3>"$TMPDIR/rows"
action() { :; }
info() { :; }
detail() { :; }
success() { :; }
error() { :; }
''' + script + r'''
status=$?
[[ "$MACSEED_REPORT_INVALID" != true ]] || exit 99
echo "$MODULE_CHANGED"
exit "$status"
'''], cwd=ROOT, env=dict(HOME=str(home), TMPDIR=str(root), PATH='/usr/bin:/bin:/usr/sbin:/sbin',
                        BLUEPRINT_GENERATED_DIR=str(root / 'generated'), MACSEED_APPLICATION_EXECUTION='true',
                        MODE=mode, CATEGORY=category, PYTHON=sys.executable), capture_output=True, timeout=20)
    wire = (root / 'rows').read_bytes()
    assert b'PRIVATE_READ_ERROR' not in result.stdout + result.stderr + wire
    assert result.returncode == (2 if failed else 0), (result.returncode, result.stderr)
    assert result.stdout.strip() == (b'true' if changed else b'false'), (result.stdout, result.stderr)
    evidence = runpy.run_path(str(ROOT / 'modules/core/application-interface/reporting.py'))['operation_evidence']
    rows = []
    for line in wire.splitlines():
        row = json.loads(line)
        if row.pop('kind') == 'operation':
            row.update(evidence(row))
            rows.append(row)
    return rows


def settings_publication_fixture(mode):
    """Also consumed by Native diagnostics tests. Inject only after a real publication."""
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp).resolve()
        source = root / 'generated/vscode/settings.json'
        target = root / 'home/Library/Application Support/Code/User/settings.json'
        backup = target.with_name('settings.json.bootstrap.bak')
        source.parent.mkdir(parents=True)
        target.parent.mkdir(parents=True)
        source.write_bytes(b'// preserved comment\n{"trailing": true,}')
        target.write_bytes(b'old settings\n')
        script = r'''
source modules/vscode/settings.sh || exit 99
python3() {
    if [[ "$2" == "$VSCODE_SETTINGS_HELPER" ]]; then
        "$PYTHON" -B scripts/fixtures/vscode-settings-publication.py "$MODE-reread" "$TMPDIR/calls" "$@"
    else
        "$PYTHON" "$@"
    fi
}
apply_vscode_settings
'''
        failed = mode in ('backup', 'target')
        rows = _effect_rows(root, script, mode, failed=failed)
        assert (root / 'calls').read_text().splitlines().count('reread-failed') == int(failed)
        assert backup.read_bytes() == b'old settings\n'
        assert target.read_bytes() == (backup.read_bytes() if mode == 'backup' else source.read_bytes())
        if mode == 'noop':
            before = [(path.stat().st_ino, path.stat().st_mtime_ns) for path in (target, backup)]
            repeated = _effect_rows(root, script, mode, changed=False)
            assert not repeated
            assert [(path.stat().st_ino, path.stat().st_mtime_ns) for path in (target, backup)] == before
            return None
        row, = rows
        return row


def preference_effect_fixture(mode='success', category='finder'):
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp).resolve()
        config = root / 'generated/macos' / (category + '.conf')
        config.parent.mkdir(parents=True)
        config.write_text({'finder': 'com.apple.finder|ShowPathbar|bool|true\n',
                           'dock': 'com.apple.dock|autohide|bool|true\n',
                           'screenshots': 'com.apple.screencapture|location|string|~/Pictures\n'}[category])
        script = r'''
source modules/settings/macos/defaults.sh || exit 99
source "modules/settings/macos/$CATEGORY.sh" || exit 99
defaults() {
    [[ "$1" == write ]] || return 2
    echo "$2/$3" >>"$HOME/writes"
}
killall() {
    echo "$1" >>"$HOME/restarts"
    [[ "$MODE" != restart-fail ]]
}
check_defaults_record() {
    [[ -s "$HOME/writes" ]] || return 1
    [[ "$MODE" != reread-fail ]] || return 2
}
inspect_screenshots_settings() {
    SCREENSHOTS_LOCATION_KEY=location
    SCREENSHOTS_DESTINATION="$HOME/Pictures"
    SCREENSHOTS_PREFERENCE_CHANGED=true
}
screenshots_observe_location() { :; }
screenshots_boolean_settings() { :; }
check_screenshots() { [[ "$MODE" != verify-fail ]]; }
check_defaults_config() { [[ "$MODE" != verify-fail ]]; }
"apply_$CATEGORY"_settings
'''
        rows = _effect_rows(root, script, mode, category=category, failed=mode.endswith('-fail'))
        if mode == 'noop':
            rows = _effect_rows(root, script, mode, category=category, changed=False)
        assert len((root / 'home/writes').read_text().splitlines()) == 1
        restarts = root / 'home/restarts'
        if mode == 'reread-fail':
            assert not restarts.exists()
        else:
            assert restarts.read_text().splitlines() == [{'finder': 'Finder', 'dock': 'Dock',
                                                         'screenshots': 'SystemUIServer'}[category]]
        return rows


def workspace_effect_fixture(mode='success'):
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp).resolve()
        script = r'''
source modules/bootstrap/workspace/folders.sh || exit 99
blueprint_exists() { return 1; }
blueprint_generated_file() { echo folders.conf; }
workspace_read_bootstrap_folders() { echo Projects; }
workspace_bootstrap_path_valid() { [[ "$1" == Projects ]]; }
mkdir() {
    [[ "$1" == -p && "$2" == "$HOME/Projects" && "$MODE" != mkdir-fail ]] || return 1
    command mkdir "$2" || return 1
    if [[ "$MODE" == verify-fail ]]; then workspace_folder_state() { return 2; }; fi
}
bootstrap_workspace_folders
'''
        rows = _effect_rows(root, script, mode, failed=mode.endswith('-fail'), changed=mode != 'mkdir-fail')
        assert (root / 'home/Projects').is_dir() == (mode != 'mkdir-fail')
        if mode == 'noop':
            rows = _effect_rows(root, script, mode, changed=False)
        return rows


class RestorePrepareTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.project = self.root / "project"
        self.project.mkdir()
        shutil.copytree(ROOT / "modules", self.project / "modules")
        shutil.copy2(ROOT / "bootstrap.sh", self.project / "bootstrap.sh")
        (self.project / "config").mkdir()
        shutil.copy2(ROOT / "config/toolkit.conf", self.project / "config/toolkit.conf")
        self.home = self.root.resolve() / "home"
        self.home.mkdir()
        self.private_temp = self.root / "private-tmp"
        self.private_temp.mkdir(mode=0o700)
        mock_bin = self.root / "bin"
        mock_bin.mkdir()
        for name, body in (("curl", "exit 0"), ("xcode-select", "exit 0"),
                           ("sw_vers", 'printf "%s\\n" 99'),
                           ("sudo", 'printf sudo >> "$TEST_MUTATIONS"; exit 99'),
                           ("age", 'printf age >> "$TEST_MUTATIONS"; exit 99')):
            path = mock_bin / name
            path.write_text("#!/bin/bash\n" + body + "\n")
            path.chmod(0o700)
        self.environment = dict(os.environ, HOME=str(self.home), TMPDIR=str(self.private_temp),
                                PATH=str(mock_bin) + os.pathsep + os.environ["PATH"],
                                TEST_MUTATIONS=str(self.root / "mutations"))
        for name in ("BLUEPRINT_FILE", "BLUEPRINT_GENERATED_DIR", "BUNDLE_RESTORE_ACTIVE",
                     "BUNDLE_RESTORE_PREVIEW", "PREVIEW_SUMMARY_FILE"):
            self.environment.pop(name, None)
        self.stage = self.root / "source"
        self.stage.mkdir(mode=0o700)
        categories = {name: False for name in bundle.CATEGORY_FLAGS}
        blueprint = ("[categories]\n" +
                     "".join(f'{name}="{str(enabled).lower()}"\n'
                             for name, enabled in categories.items()) +
                     "".join(f"\n[{name}]\n" +
                             ("Projects\n" if name == "workspace-folders" else "")
                             for name in bundle.ITEMS)).encode()
        bundle.write_file(self.stage / "blueprint.conf", blueprint)
        bundle.write_file(self.stage / "generated/workspace/folders.conf", b"Projects|workspace\n")
        self.archive = self.root / "demo bundle.mbt"

    def pack(self, secure=False):
        if secure:
            bundle.write_file(self.stage / "secure.age", b"age-encryption.org/v1\nprivate-ciphertext")
        bundle.pack(self.stage, self.archive, "/Users/source")

    def invoke(self, *, groups=(), secure=False, path=None, selection=None, installer_preparations=None, shell_script_selection=None, timeout=None):
        request = {"protocol_version": 1, "operation_id": "prepare-1",
                   "operation": "restore_prepare",
                   "parameters": {"path": str(path or self.archive),
                                  "disabled_groups": list(groups), "include_secure": secure}}
        if selection is not None:
            request["parameters"]["selection"] = selection
        if installer_preparations is not None:
            request["parameters"]["installer_preparations"] = installer_preparations
        if shell_script_selection is not None:
            request['parameters']['shell_script_selection'] = shell_script_selection
        result = subprocess.run(
            ["bash", str(self.project / "modules/core/application-interface/core.sh")],
            input=json.dumps(request).encode(), cwd=self.project, env=self.environment,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False, timeout=timeout,
        )
        events = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(sum(event["type"] in ("completed", "failed") for event in events), 1)
        self.assertIn(events[-1]["type"], ("completed", "failed"))
        self.assertFalse(list(self.private_temp.glob("mbt-bundle-*")))
        return result, events

    def execute(self, plan_id, *, groups=(), secure=False, path=None, selection=None, shell_script_ids=None, shell_script_selection=None, timeout=None):
        request = {"protocol_version": 1, "operation_id": "execute-1",
                   "operation": "restore_execute",
                   "parameters": {"path": str(path or self.archive),
                                  "disabled_groups": list(groups), "include_secure": secure,
                                  "expected_prepared_plan_id": plan_id}}
        if selection is not None:
            request["parameters"]["selection"] = selection
        if shell_script_ids is not None:
            request['parameters']['shell_script_ids'] = shell_script_ids
        if shell_script_selection is not None:
            request['parameters']['shell_script_selection'] = shell_script_selection
        result = subprocess.run(
            ["bash", str(self.project / "modules/core/application-interface/core.sh")],
            input=json.dumps(request).encode(), cwd=self.project, env=self.environment,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False, timeout=timeout)
        events = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(sum(event["type"] in ("completed", "failed") for event in events), 1)
        self.assertIn(events[-1]["type"], ("completed", "failed"))
        return result, events

    def allow_application_bootstrap(self):
        (self.root / "bin/sudo").write_text("#!/bin/bash\nexit 0\n")
        (self.project / "scripts").mkdir()
        (self.project / "bin").mkdir()
        shutil.copy2(ROOT / "scripts/install-bs.sh", self.project / "scripts/install-bs.sh")
        shutil.copy2(ROOT / "bin/bs", self.project / "bin/bs")
        (self.root / "bin/bs").symlink_to(self.project / "bin/bs")
        self.environment["BS_INSTALL_DIR"] = str(self.root / "bin")

    def plan_result(self, **selection):
        result, events = self.invoke(**selection)
        self.assertEqual(result.returncode, 0, events)
        return events[1]["data"]

    def select_formula(self):
        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace('[homebrew-packages]\n',
                                                          '[homebrew-packages]\nfixture-formula\n'))
        bundle.write_file(self.stage / "generated/brew-packages.conf", b"fixture-formula\n")
        self.environment["PATH"] = str(self.root / "bin") + ":/usr/bin:/bin:/usr/sbin:/sbin"
        module = self.project / "modules/core/homebrew/homebrew.sh"
        module.write_text(module.read_text().replace('/opt/homebrew', str(self.root / 'absent-brew'))
                          .replace('/usr/local', str(self.root / 'absent-brew')))

    def formula_cli(self):
        brew = self.root / "bin/brew"
        brew.write_text('#!/bin/bash\ncase "$*" in\n'
                        ' --version) echo Homebrew 7.0.7 ;;\n'
                        ' help\\ *) echo "$2 --formula --cask --full-name --json --appdir" ;;\n'
                        ' --prefix) echo /opt/homebrew ;;\n'
                        ' "list --formula --full-name") exit 0 ;;\n'
                        ' *) exit 2 ;;\nesac\n')
        brew.chmod(0o700)

    def ssh_prerequisite_fixture(self):
        self.cask_fixture()
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('ssh-configuration="false"', 'ssh-configuration="true"'))
        self.ssh_payload = b'Host bundle-host\n    HostName example.invalid\n    User git\n'
        bundle.write_file(self.stage / 'generated/ssh/config.snapshot',
                          b'# toolkit-ssh-snapshot: 1\n# status: ready\n# excluded-profiles: 0\n\n' + self.ssh_payload)
        directory = self.home / '.ssh'
        directory.mkdir(mode=0o700)
        return directory / 'config'

    def test_selected_prerequisite_conflict_blocks_casks_before_publication(self):
        target = self.ssh_prerequisite_fixture()
        original = b'Host bundle-host\n    HostName conflicting.invalid\n'
        target.write_bytes(original)
        target.chmod(0o600)
        self.pack()
        plan = self.plan_result()
        self.assertFalse(plan['readiness']['ready'])
        self.assertTrue(any(c['domain'] == 'ssh-configuration' and c['code'] == 'ssh_configuration_not_ready'
                            and c['scope'] == 'operation' for c in plan['readiness']['conditions']))
        self.assertTrue(any(r['domain'] == 'homebrew-casks' and r['disposition'] == 'planned' for r in plan['plan']))
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        final = events[-1]['data']
        self.assertEqual(final['code'], 'ssh_configuration_not_ready')
        self.assertFalse(final['publication_started'])
        self.assertFalse(final['target_mutation_may_have_started'])
        self.assertEqual(target.read_bytes(), original)
        self.assertFalse((self.root / 'cask-log').exists())
        self.assertFalse((self.root / 'boundary').exists())
        self.assertFalse((self.home / 'Library/Application Support/Macseed/Homebrew/active.json').exists())

    def test_ssh_semantic_match_is_noop_without_publication(self):
        target = self.ssh_prerequisite_fixture()
        original = b'# user content\nHost bundle-host\n User git\n HostName example.invalid\n'
        target.write_bytes(original)
        target.chmod(0o600)
        self.pack()
        plan = self.plan_result()
        rows = [row for row in plan['plan'] if row['domain'] == 'ssh-configuration']
        self.assertTrue(any(row['item_id'] == 'config' and row['disposition'] == 'satisfied' for row in rows), rows)
        self.assertFalse(any(row['disposition'] != 'satisfied' for row in rows), rows)
        self.assertTrue(plan['readiness']['ready'])
        self.assertEqual(target.read_bytes(), original)

    def shell_alias_fixture(self):
        contract = bundle.shell_contract()
        aliases, _ = contract.classify(b"alias zebra='ls -la'\nalias alpha='git status'\n")
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('shell-zsh="false"', 'shell-zsh="true"'))
        bundle.write_file(self.stage / 'generated/shell/zshrc.snapshot', contract.encode(aliases))
        self.pack()
        return {'categories': [], 'items': {'shell-zsh': [contract.identity(row['name']) for row in aliases]}}

    def test_shell_alias_preview_independent_scope_and_conflicts(self):
        selection = self.shell_alias_fixture()
        target = self.home / '.zshrc'
        for actual, expected in ((None, ['planned', 'planned']),
                                 (b"alias zebra='ls -la'\n", ['satisfied', 'blocked']),
                                 (b"alias zebra='ls'\nalias alpha='git status'\n", ['conflict', 'satisfied']),
                                 (b"alias zebra='ls -la'\nalias alpha='git status'\n", ['satisfied', 'satisfied'])):
            if actual is None:
                target.unlink(missing_ok=True)
            else:
                target.write_bytes(actual)
            plan = self.plan_result(selection=selection)
            rows = [r for r in plan['plan'] if r['item_id'] != 'scope']
            self.assertEqual([r['disposition'] for r in rows], expected)
            self.assertEqual([r['display_name'] for r in rows], ['zebra', 'alpha'])
            self.assertEqual(plan['selected_item_counts']['shell-zsh'], 2)
            self.assertEqual(len(plan['plan']), 3)
            self.assertEqual(target.read_bytes() if target.exists() else None, actual)
            self.assertNotIn('git status', json.dumps(plan))
        subset = {'categories': [], 'items': {'shell-zsh': [selection['items']['shell-zsh'][1]]}}
        plan = self.plan_result(selection=subset)
        self.assertEqual([r['display_name'] for r in plan['plan'] if r['item_id'] != 'scope'], ['alpha'])
        target.unlink()
        self.select_formula()
        self.formula_cli()
        self.archive.unlink()
        self.pack()
        (self.root / 'bin/curl').write_text('#!/bin/bash\nexit 1\n')
        blocked = self.plan_result()
        self.assertFalse(blocked['readiness']['ready'])
        self.assertFalse(any(r['disposition'] == 'planned' for r in blocked['plan'] if r['domain'] == 'shell-zsh'))
        self.assertFalse(target.exists())

    def test_shell_dependency_diagnostics_agree_between_preview_and_check(self):
        self.shell_alias_fixture()
        recovery = bundle.shell_contract().recovery_contract()
        source = self.root.resolve() / 'dependency-source'; source.mkdir(mode=0o700)
        text = "alias editor='macseed-fixture-editor-9ac3 .'\nalias folder='cd ~/missing-folder'\n"
        (source / '.zshrc').write_text(text)
        value = recovery.capture(str(source))
        (self.home / '.zshrc').write_text(text)
        (self.stage / 'generated/shell/zshrc.snapshot').write_bytes(recovery.encode(value))
        self.archive.unlink(); self.pack()
        selection = dict(categories=[], items={'shell-zsh': [recovery.base.identity(name) for name in ('editor', 'folder')]})
        expected = {recovery.base.identity('editor'): 'shell_tool_missing_prerequisite',
                    recovery.base.identity('folder'): 'shell_directory_missing_prerequisite'}
        plan = self.plan_result(selection=selection)
        rows = [row for row in plan['plan'] if row['domain'] == 'shell-zsh' and row['item_id'] != 'scope']
        self.assertEqual({row['item_id']: row['reason'] for row in rows}, expected)
        self.assertEqual([row['disposition'] for row in rows], ['blocked', 'blocked'])
        self.assertFalse(plan['has_executable_changes'])
        self.assertEqual(plan['selected_item_counts']['shell-zsh'], 2)
        request = dict(protocol_version=1, operation_id='dependency-check', operation='environment_compare', parameters=dict(bundle_path=str(self.archive)))
        result = subprocess.run(['bash', str(self.project / 'modules/core/application-interface/core.sh')], cwd=self.project,
            env=self.environment, input=json.dumps(request).encode(), capture_output=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stdout)
        report = next(json.loads(line)['data'] for line in result.stdout.splitlines() if json.loads(line)['type'] == 'result')
        compared = [row for row in report['comparison_records'] if row['domain'] == 'shell-zsh']
        self.assertEqual({row['item_id']: row['reason'] for row in compared}, expected)
        self.assertEqual([row['comparison_kind'] for row in compared], ['unverified', 'unverified'])
        self.assertEqual(len(compared), 2)
        self.assertEqual((self.home / '.zshrc').read_text(), text)
        self.assertFalse((self.home / 'missing-folder').exists())

    def test_shell_alias_execute_explicit_approval_stale_and_noop(self):
        selection = self.shell_alias_fixture()
        target = self.home / '.zshrc'
        self.allow_application_bootstrap()
        plan = self.plan_result(selection=selection)
        self.assertFalse(target.exists())
        result, events = self.execute('0' * 64, selection=selection)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(target.exists())
        target.write_text("alias existing='ls'\n")
        result, events = self.execute(plan['prepared_plan_id'], selection=selection)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(target.read_text(), "alias existing='ls'\n")
        target.unlink()
        plan = self.plan_result(selection=selection)
        result, events = self.execute(plan['prepared_plan_id'], selection=selection)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(target.read_bytes(), b"alias zebra='ls -la'\nalias alpha='git status'\n")
        before = target.stat().st_mtime_ns
        plan = self.plan_result(selection=selection)
        self.assertFalse(plan['has_executable_changes'])
        self.assertEqual([r['disposition'] for r in plan['plan'] if r['item_id'] != 'scope'], ['satisfied'] * 2)
        result, events = self.execute(plan['prepared_plan_id'], selection=selection)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(target.stat().st_mtime_ns, before)

    def test_scripts_v5_alias_linked_execute_and_check(self):
        self.test_shell_recovery_execute_consent_verify_check_and_noop(policy='opaque-file-v5')

    def test_v5_dynamic_tracked_aliases_execute_and_check(self):
        self.test_scripts_v5_independent_preview_execute_with_blocked_aliases(blocked=False)

    def test_v5_staging_failure_refresh_and_reviewed_retry(self):
        self.shell_alias_fixture()
        c = bundle.shell_contract().recovery_contract()
        source = self.root.resolve() / 'source-home'; source.mkdir(mode=0o700)
        raw = b'eval "$(touch "$HOME/startup-must-not-run")"\n'
        definitions = b"alias fixture_a='echo A'\nalias fixture_b='$HOME/scripts/b.sh'\n"
        (source / '.zshrc').write_bytes(raw + definitions)
        (source / 'scripts').mkdir()
        paths = ['scripts/b.sh', 'scripts/c']
        for path in paths:
            file = source / path; file.write_bytes(b'#!/bin/sh\nprintf fixture\n'); file.chmod(0o700)
        ids = [c.script_id(path) for path in paths]
        value = c.authorize_capture(c.capture(str(source)), str(source), ids, policy=c.FILE_POLICY, script_paths=paths)
        c.save(self.stage / 'generated/shell/zshrc.snapshot', value)
        self.archive.unlink(); self.pack(); self.allow_application_bootstrap()
        target = self.home / '.zshrc'; target.write_bytes(raw); target.chmod(0o644); os.chflags(target, 0x40)
        before = c.base.stamp(target.stat())
        selection = dict(categories=[], items={'shell-zsh': sorted(c.requirement_ids(value))})
        writer = self.project / 'modules/shell/sources.py'
        production = writer.read_bytes()
        # Only the disposable Core copy injects a real staging failure after the
        # observed backup is written. All orchestration/status paths are production.
        writer.write_bytes(production + b'''
_fixture_write = write_file
def write_file(directory, name, *args, **kwargs):
    result = _fixture_write(directory, name, *args, **kwargs)
    if name == 'observed': raise base.Invalid('metadata_copy_mismatch')
    return result
''')
        plan = self.plan_result(selection=selection, shell_script_selection=ids)
        result, events = self.execute(plan['prepared_plan_id'], selection=selection,
                                     shell_script_selection=ids, shell_script_ids=ids)
        self.assertEqual(result.returncode, 2, events)
        failure = events[-1]['data']
        self.assertEqual(failure['code'], 'bootstrap_failed')
        self.assertEqual((failure['verification']['verified_count'], failure['verification']['unverified_count']), (2, 2))
        self.assertTrue(any(e['type'] == 'operation_record' and e['data'].get('reason') == 'shell_staging_metadata_copy_mismatch' for e in events), events)
        self.assertEqual((target.read_bytes(), c.base.stamp(target.stat())), (raw, before))
        pending, = self.home.glob('.macseed-shell-pending-*')
        self.assertEqual({p.name for p in pending.iterdir()}, {'observed'})
        stamps = {path: c.base.stamp((self.home / path).stat()) for path in paths}
        for path in paths: self.assertEqual((self.home / path).read_bytes(), (source / path).read_bytes())
        writer.write_bytes(production)
        for _ in range(2):
            refresh = self.plan_result(selection=selection, shell_script_selection=ids)
            self.assertFalse(refresh['has_executable_changes'])
            self.assertEqual([row['reason'] for row in refresh['plan'] if row['item_id'].startswith('shell-alias:')],
                             ['shell_publication_uncertain'] * 2)
            self.assertEqual([row['disposition'] for row in refresh['plan'] if row['item_id'].startswith('shell-script:')], ['satisfied'] * 2)
            self.assertNotIn('shell_scripts', refresh)
            self.assertEqual([state for _, state, _ in c.comparison(value, str(self.home))['rows']], ['unverified'] * 2 + ['matching'] * 2)
        # Simulate a separately reviewed archival action, ONLY in this fixture.
        # Production never ignores or automatically removes an existing pending.
        pending.rename(pending.with_name('reviewed-' + pending.name))
        retry = self.plan_result(selection=selection, shell_script_selection=ids)
        self.assertTrue(retry['has_executable_changes'])
        self.assertEqual(len([r for r in retry['plan'] if r['disposition'] == 'planned']), 2)
        self.assertNotIn('shell_scripts', retry)
        result, events = self.execute(retry['prepared_plan_id'], selection=selection, shell_script_selection=ids)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(target.read_bytes(), raw + definitions)
        self.assertEqual([state for _, state, _ in c.comparison(value, str(self.home))['rows']], ['matching'] * 4)
        self.assertEqual(stamps, {path: c.base.stamp((self.home / path).stat()) for path in paths})
        self.assertFalse(self.plan_result(selection=selection, shell_script_selection=ids)['has_executable_changes'])
        self.assertFalse((self.home / 'startup-must-not-run').exists())

    def test_scripts_v5_independent_preview_execute_with_blocked_aliases(self, blocked=True):
        self.shell_alias_fixture()
        c = bundle.shell_contract().recovery_contract()
        source = self.root.resolve() / 'scripts-source'; source.mkdir(mode=0o700)
        dynamic = b'eval "$(touch "$HOME/startup-must-not-run")"\nhelper() { :; }\n'
        definitions = b"alias fixture_a='echo A'\nalias fixture_b='$HOME/fixtures/b.sh'\n"
        (source / '.zshrc').write_bytes(dynamic + definitions)
        (source / 'fixtures').mkdir()
        paths = ['fixtures/b.sh', 'fixtures/nested/c']
        for path, mode in zip(paths, (0o700, 0o600)):
            script = source / path; script.parent.mkdir(exist_ok=True)
            script.write_bytes(b'#!/bin/sh\n# Never execute this captured fixture\nprintf "fixture\\n"\n')
            script.chmod(mode)
        subprocess.run(['/usr/bin/xattr', '-w', 'com.apple.quarantine', '0083;12345678;MacseedFixture;',
                        str(source / paths[0])], check=True)
        ids = [c.script_id(path) for path in paths]
        value = c.authorize_capture(c.capture(str(source)), str(source), ids,
                                    policy=c.FILE_POLICY, script_paths=paths)
        c.save(self.stage / 'generated/shell/zshrc.snapshot', value)
        self.archive.unlink(); self.pack(); self.allow_application_bootstrap()
        blocked_source = dynamic + (b'return\n' if blocked else b'')
        target = self.home / '.zshrc'; target.write_bytes(blocked_source); target.chmod(0o644)
        os.chflags(target, 0x40)
        original = (target.read_bytes(), c.base.stamp(target.stat()))
        selection = dict(categories=[], items={'shell-zsh': sorted(c.requirement_ids(value))})
        plan = self.plan_result(selection=selection, shell_script_selection=ids)
        rows = {row['item_id']: row for row in plan['plan']}
        self.assertEqual(plan['selection'], selection)
        self.assertTrue(plan['readiness']['ready'] and plan['has_executable_changes'])
        self.assertEqual(set(plan['shell_skipped_items']), {c.base.identity(row['name']) for row in value['aliases']} if blocked else set())
        for alias in value['aliases']:
            row = rows[c.base.identity(alias['name'])]
            self.assertEqual((row['disposition'], row['reason']), ('blocked', 'shell_source_prerequisite') if blocked else ('planned', None))
        for path in paths:
            row = rows[c.file_identity(path)]
            self.assertEqual((row['disposition'], row['action'], row['display_name']), ('planned', 'create', path))
        self.assertEqual(rows['scope']['reason'], 'partial_source_coverage')
        self.assertEqual(len(rows), 5)
        self.assertEqual({row['id'] for row in plan['shell_scripts']}, set(ids))
        result, events = self.execute(plan['prepared_plan_id'], selection=selection, shell_script_selection=ids)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(events[-1]['data']['code'], 'script_consent_required')
        self.assertFalse((self.home / 'fixtures').exists())
        # Evidence for blocked sources is still bound: no writes from a stale plan.
        target.write_bytes(blocked_source + b'# changed since Prepare\n')
        result, events = self.execute(plan['prepared_plan_id'], selection=selection,
                                      shell_script_selection=ids, shell_script_ids=ids)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse((self.home / 'fixtures').exists())
        original = (target.read_bytes(), c.base.stamp(target.stat()))
        with c.sources.parent(str(self.home), '.zshrc') as (fd, name, _):
            _, info, attributes = c.sources.mutable_file(fd, name, tracked=True)
            document = c.sources.document_id(fd, name, info)
        plan = self.plan_result(selection=selection, shell_script_selection=ids)
        result, events = self.execute(plan['prepared_plan_id'], selection=selection,
                                      shell_script_selection=ids, shell_script_ids=ids)
        self.assertEqual(result.returncode, 0, events)
        verified = next(e['data']['verification'] for e in events if e['type'] == 'result')
        self.assertEqual((verified['verified_count'], verified['mismatch_count']), (2, 2) if blocked else (4, 0))
        for path in paths:
            self.assertEqual((self.home / path).read_bytes(), (source / path).read_bytes())
            self.assertEqual((self.home / path).stat().st_mode & 0o777, (source / path).stat().st_mode & 0o777)
        self.assertEqual(subprocess.check_output(['/usr/bin/xattr', '-p', 'com.apple.quarantine', str(self.home / paths[0])]),
                         subprocess.check_output(['/usr/bin/xattr', '-p', 'com.apple.quarantine', str(source / paths[0])]))
        if blocked:
            self.assertEqual((target.read_bytes(), c.base.stamp(target.stat())), original)
        else:
            self.assertEqual(target.read_bytes(), original[0] + definitions)
            with c.sources.parent(str(self.home), '.zshrc') as (fd, name, _):
                _, after, actual_attributes = c.sources.mutable_file(fd, name, tracked=True)
                self.assertEqual((c.sources.document_id(fd, name, after), actual_attributes), (document, attributes))
                self.assertEqual(c.base.stamp(after)[2:6], original[1][2:6])
        self.assertFalse((self.home / 'startup-must-not-run').exists())
        self.assertEqual([state for row, state, _ in c.comparison(value, str(self.home))['rows']],
                         ['missing', 'missing', 'matching', 'matching'] if blocked else ['matching'] * 4)
        again = self.plan_result(selection=selection, shell_script_selection=ids)
        self.assertFalse(again['has_executable_changes'])
        self.assertNotIn('shell_scripts', again)
        # A file-only repeat is a true no-op, with no alias-source prerequisites.
        only = dict(categories=[], items={'shell-zsh': sorted(c.file_identity(path) for path in paths)})
        plan = self.plan_result(selection=only, shell_script_selection=ids)
        stamps = {path: c.base.stamp((self.home / path).stat()) for path in paths}
        result, events = self.execute(plan['prepared_plan_id'], selection=only, shell_script_selection=ids)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(stamps, {path: c.base.stamp((self.home / path).stat()) for path in paths})

    def test_shell_recovery_execute_consent_verify_check_and_noop(self, policy=None):
        self.shell_alias_fixture()
        recovery = bundle.shell_contract().recovery_contract()
        source = self.root.resolve() / 'source-home'; source.mkdir(mode=0o700)
        (source / '.config/zsh').mkdir(parents=True)
        (source / '.local/bin').mkdir(parents=True)
        (source / '.zshrc').write_text('source "$HOME/.config/zsh/aliases"\n')
        (source / '.config/zsh/aliases').write_text("alias infra='cd $HOME/Projects/infra'\nalias adns='$HOME/.local/bin/adns'\n")
        script = source / '.local/bin/adns'
        script.write_text('#!/bin/bash\n# Platform details\n/usr/bin/sw_vers -productVersion\n'); script.chmod(0o755)
        if policy == recovery.FILE_POLICY:
            subprocess.run(['/usr/bin/xattr', '-w', 'com.apple.quarantine', '0083;12345678;MacseedFixture;', str(script)], check=True)
        value = recovery.capture(str(source))
        ids = [recovery.script_id('.local/bin/adns')]
        value = recovery.authorize_capture(value, str(source), ids, policy=policy)
        recovery.save(self.stage / 'generated/shell/zshrc.snapshot', value)
        self.archive.unlink(); self.pack(); self.allow_application_bootstrap()
        missing_directory = self.plan_result()
        self.assertTrue(all(row['disposition'] == 'blocked' for row in missing_directory['plan'] if row['item_id'].startswith('shell-alias:')))
        self.assertFalse((self.home / 'Projects/infra').exists())
        (self.home / 'Projects/infra').mkdir(parents=True)  # Separately satisfied Workspace prerequisite.
        plan = self.plan_result()
        self.assertEqual([row['id'] for row in plan['shell_scripts']], ids)
        self.assertEqual(plan['selected_item_counts']['shell-zsh'], 2)
        self.assertTrue(plan['has_executable_changes'])
        self.environment['MACSEED_SHELL_SCRIPT_APPROVALS'] = json.dumps(ids)
        result, events = self.execute(plan['prepared_plan_id'])
        self.environment.pop('MACSEED_SHELL_SCRIPT_APPROVALS')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(events[-1]['data']['code'], 'script_consent_required')
        self.assertFalse((self.home / '.zshrc').exists())
        self.assertFalse((self.home / '.local').exists())
        # A stale target is rejected even with script authorization.
        (self.home / '.zshrc').write_text('# new target edit\n')
        result, events = self.execute(plan['prepared_plan_id'], shell_script_ids=ids)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.home / '.local').exists())
        plan = self.plan_result()
        result, events = self.execute(plan['prepared_plan_id'], shell_script_ids=ids)
        self.assertEqual(result.returncode, 0, events)
        verified = next(e['data']['verification'] for e in events if e['type'] == 'result')
        self.assertEqual(verified['status'], 'complete')
        self.assertEqual(verified['mismatch_count'], 0)
        self.assertTrue(any(e['type'] == 'verification_record' and e['data'].get('predicate') == 'alias_recovery' for e in events))
        original, = self.home.glob('.macseed-shell-predecessor-*')
        receipt = json.loads((original / 'publication.json').read_bytes())
        self.assertRegex(receipt['owner'], r'^[0-9a-f]{32}$')
        self.assertEqual(receipt['target'], '.zshrc')
        self.assertEqual((original / 'swap').read_bytes(), b'# new target edit\n')
        # Partial Shell coverage preserves the creation evidence even though the
        # individual script bytes and alias checks succeeded.
        self.assertEqual(verified['verdict'], 'incomplete')
        self.assertEqual(len(list((self.home / '.local/bin').glob('.macseed-shell-predecessor-*'))), 1)
        self.assertEqual((self.home / '.local/bin/adns').read_bytes(), script.read_bytes())
        request = dict(protocol_version=1, operation_id='recovery-check', operation='environment_compare', parameters=dict(bundle_path=str(self.archive)))
        checked = subprocess.run(['bash', str(self.project / 'modules/core/application-interface/core.sh')],
            cwd=self.project, env=self.environment, input=json.dumps(request).encode(), capture_output=True, timeout=30)
        self.assertEqual(checked.returncode, 0, checked.stdout)
        data = next(json.loads(line)['data'] for line in checked.stdout.splitlines() if json.loads(line)['type'] == 'result')
        files = int(policy == 'opaque-file-v5')
        self.assertEqual(data['comparison']['counts']['matching'], 3 + files)  # Two aliases, Workspace Folder, and v5 file evidence.
        self.assertEqual(sum(row['domain'] == 'shell-zsh' and row['comparison_kind'] == 'matching' for row in data['comparison_records']), 2 + files)
        self.assertEqual(set(data['reference_presentation']['shell_alias_labels'].values()), {'infra', 'adns'})
        if files:
            self.assertEqual(data['reference_presentation']['shell_script_labels'], {recovery.file_identity('.local/bin/adns'): '.local/bin/adns'})
        self.assertNotIn('#!/bin/bash', json.dumps(data))
        self.assertEqual((self.home / '.local/bin/adns').stat().st_mode & 0o777, 0o755)
        plan = self.plan_result()
        self.assertFalse(plan['has_executable_changes'])
        self.assertNotIn('shell_scripts', plan)
        stamp = (self.home / '.local/bin/adns').stat().st_mtime_ns
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual((self.home / '.local/bin/adns').stat().st_mtime_ns, stamp)
        (self.home / '.local/bin/adns').chmod(0o600)
        plan = self.plan_result()
        self.assertFalse(plan['has_executable_changes'])
        self.assertEqual([row['disposition'] for row in plan['plan'] if row['item_id'].startswith('shell-alias:')], ['satisfied', 'blocked'])

    def test_shell_script_selection_excludes_unselected_payload_and_binds_plan(self):
        self.shell_alias_fixture()
        recovery = bundle.shell_contract().recovery_contract()
        source = self.root.resolve() / 'selected-source'; source.mkdir(mode=0o700)
        (source / '.local/bin').mkdir(parents=True)
        for name in ('shared', 'other'):
            path = source / '.local/bin' / name
            path.write_text('#!/bin/sh\n/bin/date\n'); path.chmod(0o700)
        (source / '.zshrc').write_text("alias one='$HOME/.local/bin/shared'\nalias two='$HOME/.local/bin/shared'\nalias other='$HOME/.local/bin/other'\n")
        ids = [recovery.script_id('.local/bin/' + name) for name in ('shared', 'other')]
        value = recovery.authorize_capture(recovery.capture(str(source)), str(source), ids)
        (self.stage / 'generated/shell/zshrc.snapshot').write_bytes(recovery.encode(value))
        self.archive.unlink(); self.pack(); self.allow_application_bootstrap()
        inspected = bundle.inspect_bundle(self.archive, str(self.home))
        self.assertEqual(len(inspected['shell_script_candidates']), 2)
        chosen = dict(categories=[], items={'shell-zsh': [recovery.base.identity(name) for name in ('one', 'two')]})
        blocked = self.plan_result(selection=chosen, shell_script_selection=[])
        self.assertNotIn('shell_scripts', blocked)
        self.assertEqual(blocked['shell_script_candidates'], [])
        self.assertFalse(blocked['has_executable_changes'])
        self.assertTrue(all(row['disposition'] == 'blocked' for row in blocked['plan'] if row['item_id'].startswith('shell-alias:')))
        invalid, _ = self.invoke(selection=chosen, shell_script_selection=[ids[1]])
        self.assertNotEqual(invalid.returncode, 0, 'Unselected alias cannot authorize a captured script')
        plan = self.plan_result(selection=chosen, shell_script_selection=[ids[0]])
        self.assertEqual(plan['shell_script_selection'], [ids[0]])
        self.assertEqual([row['id'] for row in plan['shell_scripts']], [ids[0]])
        self.assertEqual([row['id'] for row in plan['shell_script_candidates']], [ids[0]])
        self.assertEqual(plan['shell_script_candidates'][0]['observation_id'], next(
            row['observation_id'] for row in inspected['shell_script_candidates'] if row['id'] == ids[0]))
        self.assertEqual(set(plan['shell_script_candidates'][0]['alias_ids']), set(chosen['items']['shell-zsh']))
        self.assertEqual(plan['selected_item_counts']['shell-zsh'], 2)
        result, events = self.execute(plan['prepared_plan_id'], selection=chosen, shell_script_selection=[ids[0]])
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(events[-1]['data']['code'], 'script_consent_required')
        result, events = self.execute(plan['prepared_plan_id'], selection=chosen, shell_script_selection=[], shell_script_ids=[ids[0]])
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.home / '.zshrc').exists())
        result, events = self.execute(plan['prepared_plan_id'], selection=chosen, shell_script_selection=[ids[0]], shell_script_ids=[ids[0]])
        self.assertEqual(result.returncode, 0, events)
        self.assertTrue((self.home / '.local/bin/shared').is_file())
        self.assertFalse((self.home / '.local/bin/other').exists())
        verified = [e['data'] for e in events if e['type'] == 'verification_record' and e['data'].get('domain') == 'shell-zsh']
        self.assertEqual([row['conformity'] for row in verified], ['verified', 'verified'])
        repeated = self.plan_result(selection=chosen, shell_script_selection=[ids[0]])
        self.assertFalse(repeated['has_executable_changes'])
        self.assertNotIn('shell_scripts', repeated)
        self.assertEqual(repeated['shell_script_candidates'], plan['shell_script_candidates'],
                         'Matching files retain consent evidence without inventing planned work')
        before = (self.home / '.local/bin/shared').stat().st_mtime_ns
        result, events = self.execute(repeated['prepared_plan_id'], selection=chosen, shell_script_selection=[ids[0]])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual((self.home / '.local/bin/shared').stat().st_mtime_ns, before)

    def test_shell_managed_source_prerequisite_verify_after_external_restore(self):
        self.shell_alias_fixture()
        recovery = bundle.shell_contract().recovery_contract()
        source = self.root.resolve() / 'managed-source'; source.mkdir(mode=0o700)
        (source / '.config/dotfiles/.git').mkdir(parents=True)
        root_text = 'export FIXTURE_CONTEXT=stable\nsource "$HOME/.config/dotfiles/aliases"\n'
        alias_text = "alias infra='cd $HOME/Projects/infra'\n"
        (source / '.zshrc').write_text(root_text)
        (source / '.config/dotfiles/aliases').write_text(alias_text)
        value = recovery.capture(str(source))
        (self.stage / 'generated/shell/zshrc.snapshot').write_bytes(recovery.encode(value))
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('[workspace-folders]\nProjects\n',
                                                           '[workspace-folders]\nProjects/infra\n'))
        (self.stage / 'generated/workspace/folders.conf').write_text('Projects/infra|workspace\n')
        self.archive.unlink(); self.pack(); self.allow_application_bootstrap()
        plan = self.plan_result()
        aliases = [row for row in plan['plan'] if row['item_id'].startswith('shell-alias:')]
        self.assertEqual([(row['disposition'], row['reason']) for row in aliases], [('blocked', 'shell_managed_source_prerequisite')])
        self.assertFalse((self.home / '.config').exists())
        folder_only = dict(categories=[], items={'workspace-folders': plan['selection']['items']['workspace-folders']})
        folder_plan = self.plan_result(selection=folder_only)
        result, events = self.execute(folder_plan['prepared_plan_id'], selection=folder_only)
        self.assertEqual(result.returncode, 0, events)
        self.assertTrue((self.home / 'Projects/infra').is_dir())
        self.assertFalse((self.home / '.zshrc').exists())
        # The checkout and startup file remain owner-provided prerequisites.
        shutil.copytree(source / '.config', self.home / '.config')
        (self.home / '.zshrc').write_text(root_text)
        managed = self.home / '.config/dotfiles/aliases'; before = managed.read_bytes(); stamp = managed.stat().st_mtime_ns
        plan = self.plan_result()
        self.assertFalse(plan['has_executable_changes'])
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        verified = [event['data'] for event in events if event['type'] == 'verification_record' and event['data'].get('domain') == 'shell-zsh']
        self.assertEqual([(row['predicate'], row['conformity']) for row in verified], [('alias_recovery', 'verified')])
        request = dict(protocol_version=1, operation_id='managed-check', operation='environment_compare', parameters=dict(bundle_path=str(self.archive)))
        checked = subprocess.run(['bash', str(self.project / 'modules/core/application-interface/core.sh')],
            cwd=self.project, env=self.environment, input=json.dumps(request).encode(), capture_output=True, timeout=30)
        self.assertEqual(checked.returncode, 0, checked.stdout)
        data = next(json.loads(line)['data'] for line in checked.stdout.splitlines() if json.loads(line)['type'] == 'result')
        self.assertEqual([row['comparison_kind'] for row in data['comparison_records'] if row['domain'] == 'shell-zsh'], ['matching'])
        self.assertFalse(self.plan_result()['has_executable_changes'])
        self.assertEqual(managed.read_bytes(), before)
        self.assertEqual(managed.stat().st_mtime_ns, stamp)
        self.assertEqual((self.home / '.zshrc').read_text(), root_text)

    def test_shell_source_restore_add_freshness_and_noop(self):
        self.shell_alias_fixture()
        contract = bundle.shell_contract()
        (self.home / '.config').mkdir()
        root = self.home / '.zshrc'
        root.write_text(f'source "{self.home}/.config/aliases"\n')
        target = self.home / '.config/aliases'
        (self.home / '.config/runtime').mkdir()
        (self.home / '.config/runtime/.git').mkdir()
        script = self.home / '.config/runtime/helper.sh'
        script.write_text('#!/bin/sh\ntouch "$HOME/must-not-run"\n'); script.chmod(0o700)
        target.write_text("# keep comment\nalias c.='code .'\nalias run_local='$HOME/.config/runtime/helper.sh'\n")
        target.write_bytes(target.read_bytes() + b'alias reload_local="source ~/.zshrc"\n')
        value = contract.source_contract().capture(str(self.home))
        (self.stage / 'generated/shell/zshrc.snapshot').write_bytes(contract.source_contract().encode(value))
        self.archive.unlink(); self.pack(); self.allow_application_bootstrap()
        target.write_text("# keep comment\nalias c.='code .'\n")
        script.chmod(0o600)
        blocked = self.plan_result()
        blocked_aliases = [row for row in blocked['plan'] if row['domain'] == 'shell-zsh' and row['item_id'] != 'scope']
        self.assertEqual([row['disposition'] for row in blocked_aliases], ['satisfied', 'blocked', 'blocked'])
        self.assertTrue(all(row['action'] == 'none' for row in blocked_aliases))
        script.chmod(0o700)
        script_before = script.read_bytes()
        script_metadata = contract.stamp(script.stat())
        plan = self.plan_result()
        aliases = [row for row in plan['plan'] if row['domain'] == 'shell-zsh' and row['item_id'] != 'scope']
        self.assertEqual([row['disposition'] for row in aliases], ['satisfied', 'planned', 'planned'])
        self.assertEqual(plan['selected_item_counts']['shell-zsh'], 3)
        self.assertNotIn('.config/aliases', json.dumps(plan))
        target.write_bytes(target.read_bytes() + b'# unrelated edit after Preview\n')
        before = target.read_bytes()
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(target.read_bytes(), before)
        plan = self.plan_result()
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(target.read_bytes(), before + b"alias run_local='$HOME/.config/runtime/helper.sh'\n" + b'alias reload_local="source ~/.zshrc"\n')
        verified = next(event['data']['verification'] for event in events if event['type'] == 'result')
        self.assertEqual(verified['status'], 'complete')
        self.assertEqual(verified['mismatch_count'], 0)
        self.assertEqual(root.read_text(), f'source "{self.home}/.config/aliases"\n')
        self.assertEqual(script.read_bytes(), script_before)
        self.assertEqual(contract.stamp(script.stat()), script_metadata)
        plan = self.plan_result()
        self.assertFalse(plan['has_executable_changes'])
        self.assertFalse((self.home / 'must-not-run').exists())
        stamp = target.stat().st_mtime_ns
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(target.stat().st_mtime_ns, stamp)

        # A writer after Execute's fresh preparation must still fail closed at Apply.
        target.write_text("alias c.='code .'\n")
        plan = self.plan_result()
        shell_module = self.project / 'modules/shell/zsh.sh'
        shell_module.write_text(shell_module.read_text().replace('bootstrap_zsh() {\n',
            'bootstrap_zsh() {\n    printf "# concurrent fixture edit\\n" >> "$HOME/.config/aliases"\n', 1))
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertNotIn(b"alias run_local=", target.read_bytes())
        self.assertIn(b'# concurrent fixture edit', target.read_bytes())
        final = next(event['data'] for event in events if event['type'] == 'result')
        self.assertEqual(final['verification']['status'], 'complete')
        self.assertGreater(final['verification']['mismatch_count'], 0)

    def test_ssh_host_preview_uses_authorized_aggregate_plan(self):
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('ssh-configuration="false"', 'ssh-configuration="true"'))
        directory = self.home / '.ssh'
        directory.mkdir(mode=0o700)
        target = directory / 'config'
        first = b'Host zebra\n    HostName private.invalid\n'
        second = b'Host alpha\n    HostName other.invalid\n'
        source = self.stage / 'generated/ssh/config.snapshot'
        selected = {'categories': ['ssh-configuration'], 'items': {}}
        for partial, actual, states, dispositions in (
                (False, first + second, ['matching', 'matching'], ['satisfied', 'satisfied']),
                (False, first, ['matching', 'missing'], ['satisfied', 'planned']),
                (False, None, ['missing', 'missing'], ['planned', 'planned']),
                (False, first.replace(b'private.invalid', b'conflict.invalid'), ['differing', 'missing'], ['blocked', 'blocked']),
                (True, first, ['matching', 'missing'], ['satisfied', 'blocked']),
                (True, None, ['missing', 'missing'], ['planned', 'planned']),
                (False, b'Include other\n' + first, ['unsupported', 'unsupported'], ['blocked', 'blocked'])):
            with self.subTest(partial=partial, states=states, dispositions=dispositions):
                source.unlink(missing_ok=True)
                bundle.write_file(source, (f'# toolkit-ssh-snapshot: 1\n# status: {"partial" if partial else "ready"}\n'
                                          f'# excluded-profiles: {1 if partial else 0}\n\n').encode() + first + second)
                if actual is None:
                    target.unlink(missing_ok=True)
                else:
                    target.write_bytes(actual); target.chmod(0o600)
                self.archive.unlink(missing_ok=True)
                self.pack()
                plan = self.plan_result(selection=selected)
                detail = plan['ssh_host_presentation']
                self.assertEqual(detail['prepared_plan_id'], plan['prepared_plan_id'])
                self.assertEqual([h['label'] for h in detail['hosts']], ['zebra', 'alpha'])
                self.assertEqual([h['state'] for h in detail['hosts']], states)
                self.assertEqual([h['disposition'] for h in detail['hosts']], dispositions)
                self.assertEqual(len([r for r in plan['plan'] if r['item_id'] in ('config', 'missing-profiles')]), 1)
                self.assertEqual(target.read_bytes() if target.exists() else None, actual)
                self.assertNotIn('private.invalid', json.dumps(plan))
                public = dict(plan); public.pop('ssh_host_presentation')
                self.assertNotIn('zebra', json.dumps(public))

    def test_ssh_host_preview_subset_freshness_and_global_blocker(self):
        target = self.ssh_prerequisite_fixture()
        source = self.stage / 'generated/ssh/config.snapshot'
        source.write_bytes(source.read_bytes() + b'Host added\n    HostName added.invalid\n')
        target.write_bytes(self.ssh_payload); target.chmod(0o600)
        self.pack()
        selected = {'categories': ['ssh-configuration'], 'items': {}}
        first = self.plan_result(selection=selected)
        item = 'restore:' + hashlib.sha256(b'ssh-configuration\0added').hexdigest()
        narrowed = {'categories': [], 'items': {'ssh-configuration': [item]}}
        second = self.plan_result(selection=narrowed)
        self.assertEqual([h['label'] for h in second['ssh_host_presentation']['hosts']], ['added'])
        self.assertNotEqual(first['prepared_plan_id'], second['prepared_plan_id'])
        result, events = self.execute(first['prepared_plan_id'], selection=narrowed)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        target.write_bytes(self.ssh_payload + b'# changed observation\n')
        result, events = self.execute(second['prepared_plan_id'], selection=narrowed)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(events[-1]['data']['publication_started'])
        # Readiness can block a valid SSH addition for an operation-wide reason.
        # Use the existing internet prerequisite fixture, not a replacement SSH planner.
        curl = self.root / 'bin/curl'
        curl.write_text('#!/bin/bash\nexit 1\n'); curl.chmod(0o700)
        blocked = self.plan_result()
        self.assertFalse(blocked['readiness']['ready'])
        self.assertFalse(any(h['disposition'] == 'planned' for h in blocked['ssh_host_presentation']['hosts']))
        self.assertFalse((self.root / 'mutations').exists())

    def test_ssh_merge_prepare_execute_repeat_and_stale_evidence(self):
        self.allow_application_bootstrap()
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('ssh-configuration="false"', 'ssh-configuration="true"')
                             .replace('Projects\n', ''))
        payload = b'Host added\n    HostName added.invalid\n'
        bundle.write_file(self.stage / 'generated/ssh/config.snapshot',
                          b'# toolkit-ssh-snapshot: 1\n# status: ready\n# excluded-profiles: 0\n\n' + payload)
        directory = self.home / '.ssh'
        directory.mkdir(mode=0o700)
        target = directory / 'config'
        original = b'# user formatting\nHost existing\n  HostName existing.invalid\n'
        target.write_bytes(original); target.chmod(0o600)
        self.pack()
        plan = self.plan_result()
        self.assertTrue(plan['readiness']['ready'], plan)
        self.assertTrue(any(row['domain'] == 'ssh-configuration' and row['item_id'] == 'missing-profiles'
                            and row['disposition'] == 'planned' for row in plan['plan']))
        self.assertEqual(list(directory.iterdir()), [target])
        # Same eligibility and profile semantics, but changed comments/inode:
        # the previous decision must still be invalidated before publication.
        for replacement in (original + b'# external edit\n', original):
            before = self.plan_result()
            temporary = directory / 'editor-save'
            temporary.write_bytes(replacement); temporary.chmod(0o600)
            temporary.replace(target)
            result, events = self.execute(before['prepared_plan_id'])
            self.assertEqual(result.returncode, 2, events)
            self.assertEqual(events[-1]['data']['code'], 'stale_plan')
            self.assertFalse(events[-1]['data']['publication_started'])
            self.assertEqual(target.read_bytes(), replacement)
        plan = self.plan_result()
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(target.read_bytes(), original + payload)
        retained = list(directory.glob('.macseed-ssh-predecessor-*'))
        self.assertEqual(len(retained), 1)
        self.assertEqual((retained[0] / 'swap').read_bytes(), original)
        repeated = self.plan_result()
        self.assertTrue(repeated['readiness']['ready'])
        self.assertFalse(any(row['domain'] == 'ssh-configuration' and row['disposition'] == 'planned'
                             for row in repeated['plan']))
        before = target.stat()
        result, events = self.execute(repeated['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual((target.stat().st_ino, target.stat().st_mtime_ns), (before.st_ino, before.st_mtime_ns))
        self.assertEqual(list(directory.glob('.macseed-ssh-predecessor-*')), retained)

    def test_ssh_v2_config_only_preserves_missing_reference(self):
        target = self.ssh_prerequisite_fixture()
        source = self.stage / 'generated/ssh/config.snapshot'
        source.write_bytes(source.read_bytes().replace(b'snapshot: 1', b'snapshot: 2') +
                           b'    IdentityFile ~/.ssh/key\n    IdentitiesOnly yes\n')
        self.pack()
        plan = self.plan_result()
        rows = [row for row in plan['plan'] if row['domain'] == 'ssh-configuration']
        self.assertTrue(any(row['disposition'] == 'planned' for row in rows), rows)
        self.assertTrue(plan['ssh_resolution']['ready'])
        self.assertTrue(plan['readiness']['ready'])
        self.assertEqual([row['item_id'] for row in rows if row['disposition'] == 'warning'], ['identity-references'])
        self.assertEqual([row['disposition'] for row in plan['ssh_host_presentation']['hosts']], ['planned'])
        self.assertFalse(any(row['item_id'] == 'publication' for row in rows))
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertIn(b'IdentityFile ~/.ssh/key', target.read_bytes())
        self.assertFalse((target.parent / 'key').exists())
        self.assertEqual(events[-2]['data']['verification']['verdict'], 'selected_requirements_verified')
        self.assertEqual(events[-2]['data']['ssh_identity_dependencies']['findings'], ['missing'])
        self.assertNotIn('ssh_host_presentation', events[-2]['data'])
        plan = self.plan_result()
        self.assertTrue(plan['readiness']['ready'])
        self.assertEqual([row['state'] for row in plan['ssh_host_presentation']['hosts']], ['matching'])
        self.assertTrue(any(row['domain'] == 'ssh-configuration' and row['item_id'] == 'config'
                            and row['disposition'] == 'satisfied' for row in plan['plan']))

    def test_ssh_selection_rebinds_prepared_scope_and_preserves_repairs(self):
        self.repair_cask_fixture()
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('ssh-configuration="false"', 'ssh-configuration="true"'))
        bundle.write_file(self.stage / 'generated/ssh/config.snapshot',
                          b'# toolkit-ssh-snapshot: 1\n# status: ready\n# excluded-profiles: 0\n\nHost captured\n    HostName captured.invalid\n    User git\n')
        directory = self.home / '.ssh'
        directory.mkdir(mode=0o700)
        target = directory / 'config'
        original = b'Host captured\n HostName conflicting.invalid\n'
        target.write_bytes(original); target.chmod(0o600)
        self.pack()
        selected = {'categories': ['homebrew-casks', 'ssh-configuration'], 'items': {}}
        excluded = {'categories': ['homebrew-casks'], 'items': {}}
        first = self.plan_result(selection=selected)
        self.assertFalse(first['readiness']['ready'])
        self.assertTrue(any(c['code'] == 'ssh_configuration_not_ready' for c in first['readiness']['conditions']))
        fresh = self.plan_result(selection=excluded)
        self.assertTrue(fresh['readiness']['ready'], fresh)
        self.assertNotEqual(first['prepared_plan_id'], fresh['prepared_plan_id'])
        self.assertNotIn('ssh-configuration', fresh['selection']['categories'])
        self.assertFalse(any(c['domain'] == 'ssh-configuration' for c in fresh['readiness']['conditions']))
        repair = next(r for r in fresh['plan'] if r['domain'] == 'homebrew-casks')
        self.assertEqual((repair['action'], repair['disposition']), ('reinstall', 'planned'))
        rejected, events = self.execute(first['prepared_plan_id'], selection=excluded)
        self.assertEqual(rejected.returncode, 2, events)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(events[-1]['data']['publication_occurred'])
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])
        again = self.plan_result(selection=selected)
        self.assertFalse(again['readiness']['ready'])
        self.assertTrue(any(c['code'] == 'ssh_configuration_not_ready' for c in again['readiness']['conditions']))
        empty = self.plan_result(selection={'categories': [], 'items': {}})
        self.assertFalse(empty['has_executable_changes'])
        self.assertFalse(empty['has_planned_changes'])
        self.assertEqual(empty['plan'], [])
        self.assertEqual(target.read_bytes(), original)
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())
        self.assertFalse((self.root / 'boundary').exists())

    def test_ssh_exclusion_preserves_item_scoped_unsupported_casks(self):
        self.mixed_unsupported_casks()
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('ssh-configuration="false"', 'ssh-configuration="true"'))
        bundle.write_file(self.stage / 'generated/ssh/config.snapshot',
                          b'# toolkit-ssh-snapshot: 1\n# status: ready\n# excluded-profiles: 0\n\nHost captured\n    HostName captured.invalid\n    User git\n')
        directory = self.home / '.ssh'
        directory.mkdir(mode=0o700)
        target = directory / 'config'
        target.write_bytes(b'Host captured\n HostName conflicting.invalid\n'); target.chmod(0o600)
        self.pack()
        selected = self.plan_result(selection={'categories': ['homebrew-casks', 'ssh-configuration'], 'items': {}})
        self.assertFalse(selected['readiness']['ready'])
        fresh = self.plan_result(selection={'categories': ['homebrew-casks'], 'items': {}})
        self.assertTrue(fresh['readiness']['ready'])
        self.assertTrue(fresh['has_executable_changes'])
        rows = {r['item_id']: r for r in fresh['plan']}
        for token in ('item-a', 'item-c'):
            self.assertEqual(rows[token]['disposition'], 'planned')
        for token in ('item-b', 'dependent'):
            self.assertEqual(rows[token]['reason'], 'cask_execution_requirements_unsupported')
        self.assertEqual(len([c for c in fresh['readiness']['conditions'] if c.get('scope') == 'item']), 2)
        self.assertFalse(any(c['domain'] == 'ssh-configuration' for c in fresh['readiness']['conditions']))
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())

    def test_selected_prerequisite_matching_partial_absent_and_unselected(self):
        target = self.ssh_prerequisite_fixture()
        target.write_bytes(self.ssh_payload)
        target.chmod(0o600)
        snapshot = self.stage / 'generated/ssh/config.snapshot'
        snapshot.write_bytes(snapshot.read_bytes().replace(b'# status: ready', b'# status: partial')
                             .replace(b'# excluded-profiles: 0', b'# excluded-profiles: 2'))
        self.pack()
        self.assertTrue(self.plan_result()['readiness']['ready'])
        target.unlink()
        self.archive.unlink()
        self.pack()
        self.assertTrue(self.plan_result()['readiness']['ready'])
        target.write_bytes(b'Host unrelated\n    HostName preserved.invalid\n')
        target.chmod(0o600)
        snapshot.write_bytes(b'# toolkit-ssh-snapshot: 1\n# status: empty\n# excluded-profiles: 0\n\n')
        self.archive.unlink()
        self.pack()
        self.assertTrue(self.plan_result()['readiness']['ready'])
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('ssh-configuration="true"', 'ssh-configuration="false"'))
        self.archive.unlink()
        self.pack()
        plan = self.plan_result()
        self.assertTrue(plan['readiness']['ready'])
        self.assertFalse(any(c['domain'] == 'ssh-configuration' for c in plan['readiness']['conditions']))

    def test_structured_folder_actions_and_selected_scope(self):
        self.pack()
        first = self.plan_result()
        self.assertIn({"domain": "workspace-folders", "item_id": "Projects",
                       "action": "create_directory", "disposition": "planned", "reason": None},
                      [{key: value for key, value in row.items() if key != "selection_item_id"} for row in first["plan"]])
        self.assertEqual(first["selected_groups"], ["Workspace"])
        self.assertTrue(first["readiness"]["ready"])
        self.assertEqual(first["readiness"]["conditions"], [])
        (self.home / "Projects").mkdir()
        second = self.plan_result()
        self.assertEqual(second["plan"][0]["disposition"], "satisfied")
        self.assertNotEqual(first["prepared_plan_id"], second["prepared_plan_id"])

    def test_shared_admission_cli_excludes_execute_and_other_checkout(self):
        self.allow_application_bootstrap()
        self.pack()
        plan = self.plan_result()
        config = self.project / 'config'
        marker = self.project / 'cli-ready'
        commands = self.project / 'modules/bundle/commands.sh'
        text = commands.read_text()
        point = '    bundle_choose_categories "$stage"'
        self.assertEqual(text.count(point), 1)
        commands.write_text(text.replace(point, '    touch cli-ready\n' + point))
        with subprocess.Popen(['./bootstrap.sh', '--restore', str(self.archive)], cwd=self.project,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              env=self.environment) as cli:
            try:
                for _ in range(100):
                    if marker.exists() or cli.poll() is not None:
                        break
                    time.sleep(.05)
                self.assertTrue(marker.exists())
                for directory in (config, self.home):
                    with self.assertRaises(bundle.AdmissionBusy), bundle.directory_lock(directory):
                        self.fail('CLI released admission while awaiting selection')
                result, events = self.execute(plan['prepared_plan_id'], timeout=20)
                self.assertEqual(result.returncode, 2, events)
                self.assertFalse(events[-1]['data']['publication_started'])
                self.assertFalse((config / 'generated').exists())
                self.assertFalse((self.home / 'Projects').exists())
            finally:
                cli.communicate(input=b'q\n', timeout=10)
        self.assertEqual(cli.returncode, 0)
        self.assertEqual(self.execute(plan['prepared_plan_id'])[0].returncode, 0)

    def test_bootstrap_pinned_to_private_selection_after_publication(self):
        self.allow_application_bootstrap()
        self.pack()
        plan = self.plan_result()
        entry = self.project / 'bootstrap.sh'
        text = entry.read_text()
        anchor = '    run_mode "$MODE" "$MODE_NAME"'
        self.assertEqual(text.count(anchor), 1)
        entry.write_text(text.replace(anchor, """
    if [[ "$MODE" == --bootstrap ]]; then
        [[ "$BLUEPRINT_FILE" == /* && "$BLUEPRINT_GENERATED_DIR" == /* ]] || exit 99
        sed 's/Projects/Other/g' config/blueprint.conf > config/rebound
        mv config/rebound config/blueprint.conf
        printf 'Other|workspace\\n' > config/generated/workspace/folders.conf
    fi
""" + anchor))
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertTrue((self.home / 'Projects').is_dir())
        self.assertFalse((self.home / 'Other').exists())
        self.assertIn('Other', (self.project / 'config/blueprint.conf').read_text())

    def test_unavailable_technical_log_does_not_change_execute_or_protocol(self):
        self.allow_application_bootstrap()
        self.pack()
        outside = self.root / 'unrelated'
        outside.mkdir()
        sentinel = outside / 'latest.log'
        sentinel.write_bytes(b'PRIVATE_TOKEN')
        (self.project / 'logs').symlink_to(outside, target_is_directory=True)
        plan = self.plan_result()
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-1]['type'], 'completed')
        self.assertTrue(all(e['protocol_version'] == 1 and e['operation_id'] == 'execute-1' for e in events))
        self.assertEqual([e['sequence'] for e in events], sorted({e['sequence'] for e in events}))
        data = events[-2]['data']
        self.assertTrue(data['technical_log_unavailable'])
        self.assertEqual(data['verification']['verdict'], 'selected_requirements_verified')
        self.assertTrue((self.home / 'Projects').is_dir())
        self.assertEqual(list(outside.iterdir()), [sentinel])
        self.assertEqual(sentinel.read_bytes(), b'PRIVATE_TOKEN')
        self.assertNotIn(b'PRIVATE_TOKEN', result.stdout + result.stderr)

    def test_settings_postcheck_after_each_publication(self):
        for mode in ('backup', 'target', 'success', 'noop'):
            with self.subTest(mode=mode):
                row = settings_publication_fixture(mode)
                if mode == 'noop':
                    self.assertIsNone(row)
                    continue
                self.assertEqual((row['domain'], row['item_id'], row['action']),
                                 ('vscode-settings', 'settings.json', 'replace_with_backup'))
                self.assertTrue(row['backup_published'])
                self.assertEqual(row.get('target_published', False), mode != 'backup')
                self.assertEqual(row['effect_scope'], 'backup' if mode == 'backup' else 'target')
                self.assertEqual(row['effect_status'], 'committed')
                if mode == 'success':
                    self.assertEqual(row['outcome'], 'success')
                    self.assertNotIn('postcheck_failed', row)
                else:
                    self.assertEqual(row['outcome'], 'failure')
                    self.assertTrue(row.get('postcheck_failed'), row)
                    self.assertEqual((row['phase'], row['failure_class'], row['reason']),
                                     ('post_apply', 'postcondition', 'vscode_settings_verification_uncertain'))

    def test_preference_and_restart_effect_receipts(self):
        for category, key, process in (('finder', 'com.apple.finder/ShowPathbar', 'Finder'),
                                       ('dock', 'com.apple.dock/autohide', 'Dock'),
                                       ('screenshots', 'com.apple.screencapture/location', 'SystemUIServer')):
            for mode in ('success', 'verify-fail', 'restart-fail', 'reread-fail', 'noop'):
                with self.subTest(category=category, mode=mode):
                    rows = preference_effect_fixture(mode, category)
                    if mode == 'noop':
                        self.assertEqual(rows, [])
                        continue
                    self.assertEqual([r['domain'] for r in rows], ['macos-' + category] * len(rows))
                    effects = [(r['item_id'], r['action'], r['outcome'], r.get('effect_scope'),
                                r.get('effect_status')) for r in rows]
                    if mode == 'reread-fail':
                        self.assertEqual(effects, [(key, 'verify', 'failure', 'target', 'committed')])
                        self.assertTrue(rows[0]['postcheck_failed'])
                        continue
                    expected = [(key, 'set_preference', 'success', 'target', 'committed')]
                    if mode == 'restart-fail':
                        expected.append((process, 'restart_process', 'failure', 'restart', 'failed'))
                    else:
                        expected.append((process, 'restart_process', 'success', 'restart', 'committed'))
                    if mode == 'verify-fail':
                        expected.append(('scope', 'verify', 'failure', None, None))
                    self.assertEqual(effects, expected)
                    if mode == 'verify-fail':
                        self.assertTrue(rows[-1]['postcheck_failed'])

    def test_workspace_folder_effect_receipts(self):
        for mode in ('success', 'verify-fail', 'mkdir-fail', 'noop'):
            with self.subTest(mode=mode):
                rows = workspace_effect_fixture(mode)
                if mode == 'noop':
                    self.assertEqual(rows, [])
                    continue
                self.assertEqual(len(rows), 1)
                row = rows[0]
                self.assertEqual((row['domain'], row['item_id'], row['action']),
                                 ('workspace-folders', 'Projects', 'create_directory'))
                self.assertEqual(row['outcome'], 'success' if mode == 'success' else 'failure')
                self.assertEqual(row['effect_scope'], 'directory')
                self.assertEqual(row['effect_status'], 'unknown' if mode == 'mkdir-fail' else 'committed')
                self.assertEqual(row.get('postcheck_failed', False), mode == 'verify-fail')
                if mode == 'success':
                    self.assertTrue(row['directory_created'])

    def test_settings_backup_committed_before_target_staging_failure(self):
        self.allow_application_bootstrap()
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('vscode-settings="false"', 'vscode-settings="true"'))
        bundle.write_file(self.stage / 'generated/vscode/settings.json', b'new')
        target = self.home / 'Library/Application Support/Code/User/settings.json'
        target.parent.mkdir(parents=True)
        target.write_bytes(b'old')
        backup = target.with_name('settings.json.bootstrap.bak')
        self.pack()
        plan = self.plan_result()
        helper = self.project / 'modules/vscode/settings.py'
        original = helper.read_text()
        anchor = "if __name__ == '__main__':"
        self.assertEqual(original.count(anchor), 1)
        helper.write_text(original.replace(anchor, """
_real = fs.publish_content
def fail_target(home, name, *args, **kwargs):
    if name.endswith('/settings.json'):
        assert Path(home, name + '.bootstrap.bak').read_bytes() == b'old'
        Path(home, 'reached-target').touch()
        failure = fs.base.PublicationUncertain('publication_uncertain')
        failure.phase = 'staging'
        raise failure
    return _real(home, name, *args, **kwargs)
from pathlib import Path
fs.publish_content = fail_target
""" + anchor))
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertTrue((self.home / 'reached-target').exists())
        self.assertEqual((target.read_bytes(), backup.read_bytes()), (b'old', b'old'))
        row, = [e['data'] for e in events if e['type'] == 'operation_record' and e['data']['domain'] == 'vscode-settings']
        self.assertTrue(row['backup_published'])
        self.assertNotIn('target_published', row)
        self.assertEqual((row['reason'], row['effect_scope'], row['effect_status'], row['failure_class']),
                         ('vscode_settings_staging_uncertain', 'target', 'not_committed', 'publication'))
        self.assertIn(row, events[-1]['data']['operation_failures'])
        self.assertTrue(events[-1]['data']['publication_occurred'])
        self.assertEqual(events[-1]['data']['effect_scope'], 'configuration')

    def test_settings_cross_origin_replacement_and_metadata_failure_evidence(self):
        self.allow_application_bootstrap()
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('vscode-settings="false"', 'vscode-settings="true"'))
        bundle.write_file(self.stage / 'generated/vscode/settings.json', b'new')
        target = self.home / 'Library/Application Support/Code/User/settings.json'
        target.parent.mkdir(parents=True)
        backup = target.with_name('settings.json.bootstrap.bak')
        for path in (target, backup):
            path.write_bytes(b'old')
            path.chmod(0o644)
        subprocess.run(['/usr/bin/xattr', '-w', 'com.macseed.fixture', 'preserve', str(target)], check=True)
        old = target.stat()
        saved = backup.stat()
        self.pack()
        # Model only xattr reads. APFS copy, descriptor rechecks, publication
        # and the full application reporting chain operate on real fixtures.
        helper = self.project / 'modules/vscode/settings.py'
        original = helper.read_text()
        injection = """
_attrs = fs.attributes
def origins(fd):
    result = _attrs(fd)
    if os.fstat(fd).st_ino == OLD_INODE:
        result[b'com.apple.provenance'] = b'editor'
    else:
        result[b'com.apple.provenance'] = b'publisher'
        if FORCE_MISMATCH and __name__ == '__main__' and b'com.macseed.fixture' in result:
            result[b'com.macseed.fixture'] = b'altered'
    return result
fs.attributes = origins
"""
        def inject(mismatch):
            helper.write_text(original.replace("if __name__ == '__main__':",
                injection.replace('OLD_INODE', str(old.st_ino)).replace('FORCE_MISMATCH', str(mismatch))
                + "\nif __name__ == '__main__':"))
        inject(True)
        plan = self.plan_result()
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        failures = [e['data'] for e in events if e['type'] == 'operation_record' and e['data']['domain'] == 'vscode-settings']
        self.assertEqual([(r['action'], r['outcome'], r['reason']) for r in failures],
                         [('replace_with_backup', 'failure', 'vscode_settings_staging_metadata_copy_mismatch')])
        self.assertEqual((failures[0]['effect_scope'], failures[0]['effect_status'], failures[0]['failure_class']),
                         ('target', 'not_committed', 'publication'))
        self.assertNotIn('backup_published', failures[0])
        self.assertIn(failures[0], events[-1]['data']['verification']['details']['operation_records'])
        pending, = target.parent.glob('.macseed-shell-pending-*')
        self.assertEqual([p.name for p in pending.iterdir()], ['observed'])
        self.assertEqual((pending / 'observed').read_bytes(), b'old')
        self.assertTrue(os.path.samestat(old, target.stat()) and os.path.samestat(saved, backup.stat()))
        inject(False)
        blocked = self.plan_result()
        row, = [r for r in blocked['plan'] if r['domain'] == 'vscode-settings']
        self.assertEqual((row['disposition'], row['reason']), ('blocked', 'vscode_settings_recovery_pending'))
        self.assertFalse(blocked['readiness']['ready'])
        self.assertEqual((pending / 'observed').read_bytes(), b'old')
        # Recover in the same HOME. Only the original collected owner can
        # attest this workspace. The pre-failure prepared ID must expire.
        journal = self.home / 'Library/Application Support/Macseed/ExternalProcesses'
        owner = json.loads((journal / 'active.json').read_bytes())['owner']
        proof = journal / ('vscode-observed-' + owner)
        self.assertTrue(proof.is_file())
        original_proof = proof.read_bytes()
        observed = (pending / 'observed').stat()
        self.recover_settings(allowed=True)
        self.assertFalse(pending.exists())
        archive, = target.parent.glob('.macseed-vscode-recovered-*')
        pending = archive / pending.name
        self.assertTrue(os.path.samestat(observed, (pending / 'observed').stat()))
        self.assertTrue(os.path.samestat(old, target.stat()) and os.path.samestat(saved, backup.stat()))
        self.assertEqual((target.read_bytes(), backup.read_bytes()), (b'old', b'old'))
        self.assertEqual(proof.read_bytes(), original_proof)
        previous = plan['prepared_plan_id']
        plan = self.plan_result()
        self.assertTrue(plan['readiness']['ready'])
        self.assertNotEqual(plan['prepared_plan_id'], previous)
        stale, rejected = self.execute(previous)
        self.assertEqual((stale.returncode, rejected[-1]['data']['code']), (2, 'stale_plan'))
        self.assertFalse(rejected[-1]['data']['publication_occurred'])
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        verification = events[-2]['data']['verification']
        self.assertEqual(verification['verdict'], 'selected_requirements_verified')
        self.assertTrue(any(r['domain'] == 'vscode-settings' and r['predicate'] == 'file_content' and
                            r['conformity'] == 'verified' for r in verification['details']['verification_records']))
        self.assertEqual((target.read_bytes(), backup.read_bytes()), (b'new', b'old'))
        self.assertTrue(os.path.samestat(saved, backup.stat()))
        displaced, = target.parent.glob('.macseed-shell-predecessor-*/swap')
        self.assertTrue(os.path.samestat(old, displaced.stat()))
        self.assertEqual(displaced.read_bytes(), b'old')
        self.assertEqual(subprocess.check_output(['/usr/bin/xattr', '-p', 'com.macseed.fixture', str(target)]).strip(), b'preserve')
        self.assertEqual(list(target.parent.glob('.macseed-shell-pending-*')), [])
        self.assertEqual((pending / 'observed').read_bytes(), b'old')
        again = self.plan_result()
        self.assertEqual(next(r for r in again['plan'] if r['domain'] == 'vscode-settings')['disposition'], 'satisfied')
        self.assertFalse(again['has_executable_changes'])
        def retained():
            return [(p.stat().st_ino, p.stat().st_ctime_ns, p.read_bytes())
                    for p in (target, backup, displaced, pending / 'observed', proof)]
        before = retained()
        result, events = self.execute(again['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['verification']['verdict'], 'selected_requirements_verified')
        self.assertEqual(before, retained())

    def interrupt_settings(self, *, backup_exists):
        if not (self.project / 'bin/bs').exists():
            self.allow_application_bootstrap()
            blueprint = self.stage / 'blueprint.conf'
            blueprint.write_text(blueprint.read_text().replace('vscode-settings="false"', 'vscode-settings="true"'))
            bundle.write_file(self.stage / 'generated/vscode/settings.json', b'new')
            self.pack()
        self.home = Path(tempfile.mkdtemp(dir=self.root)).resolve()
        self.environment['HOME'] = str(self.home)
        target = self.home / 'Library/Application Support/Code/User/settings.json'
        target.parent.mkdir(parents=True)
        backup = target.with_name('settings.json.bootstrap.bak')
        target.write_bytes(b'PRIVATE_SETTINGS')
        if backup_exists:
            backup.write_bytes(b'PRIVATE_BACKUP')
        plan = self.plan_result()
        helper = self.project / 'modules/vscode/settings.py'
        original = helper.read_text()
        anchor = "if __name__ == '__main__':"
        helper.write_text(original.replace(anchor, """
_write = fs.write_file
def interrupt(directory, name, *args, **kwargs):
    result = _write(directory, name, *args, **kwargs)
    if name == 'observed':
        os._exit(79)
    return result
fs.write_file = interrupt
""" + anchor))
        result, events = self.execute(plan['prepared_plan_id'])
        helper.write_text(original)
        self.assertEqual(result.returncode, 2, events)
        self.assertNotIn(b'PRIVATE_', result.stdout + result.stderr)
        pending, = target.parent.glob('.macseed-shell-pending-*')
        self.assertEqual(list(pending.iterdir()), [pending / 'observed'])
        self.assertEqual((pending / 'observed').read_bytes(), backup.read_bytes())
        self.assertEqual(backup.read_bytes(), b'PRIVATE_BACKUP' if backup_exists else b'PRIVATE_SETTINGS')
        self.assertEqual(target.read_bytes(), b'PRIVATE_SETTINGS')
        journal = self.home / 'Library/Application Support/Macseed/ExternalProcesses'
        proof, = journal.glob('vscode-observed-*')
        self.assertNotIn(b'PRIVATE_', proof.read_bytes())
        return target, backup, pending, proof

    def recover_settings(self, allowed=False):
        result = subprocess.run([sys.executable, '-B', 'modules/vscode/settings.py', 'recover'],
                                cwd=self.project, env=self.environment, capture_output=True, timeout=10)
        self.assertEqual(result.returncode, 0 if allowed else 2, result.stdout)
        self.assertEqual(result.stderr, b'')
        self.assertNotIn(b'PRIVATE_', result.stdout)
        if allowed:
            self.assertEqual(result.stdout, b'vscode_settings_observation_archived\n')

    def test_settings_interrupted_backup_recovery(self):
        target, backup, pending, proof = self.interrupt_settings(backup_exists=True)
        original = [(p.stat().st_ino, p.read_bytes()) for p in (target, backup, proof)]
        observed = (pending / 'observed').stat()
        self.recover_settings(allowed=True)
        self.assertEqual(original, [(p.stat().st_ino, p.read_bytes()) for p in (target, backup, proof)])
        archived, = target.parent.glob('.macseed-vscode-recovered-*/*/observed')
        self.assertTrue(os.path.samestat(archived.stat(), observed))
        self.assertEqual(archived.read_bytes(), b'PRIVATE_BACKUP')
        self.assertTrue(self.plan_result()['readiness']['ready'])
        self.recover_settings()  # A second request has no active observation.
        self.assertEqual(archived.read_bytes(), b'PRIVATE_BACKUP')

    def test_settings_recovery_rechecks_before_archive_release(self):
        for final in (False, True):
            with self.subTest(final=final):
                self.race_settings_recovery(final)

    def race_settings_recovery(self, final):
        target, backup, pending, proof = self.interrupt_settings(backup_exists=False)
        helper = self.project / 'modules/vscode/settings.py'
        original = helper.read_text()
        anchor = "if __name__ == '__main__':"
        # A competing edit during either rename must leave a pending fence.
        helper.write_text(original.replace(anchor, """
_move = fs.rename
def raced(a, source, b, destination, flag):
    _move(a, source, b, destination, flag)
    if destination.startswith(ARCHIVE) == FINAL_MOVE:
        with os.fdopen(os.open(BACKUP, os.O_WRONLY | os.O_TRUNC, dir_fd=a), 'wb') as stream:
            stream.write(b'PRIVATE_EDIT')
fs.rename = raced
""".replace('FINAL_MOVE', str(final)) + anchor))
        self.recover_settings()
        helper.write_text(original)
        guard, = target.parent.glob('.macseed-shell-pending-*')
        self.assertEqual(guard.name, pending.name + '.recovering')
        retained = guard
        if final:
            retained, = target.parent.glob('.macseed-vscode-recovered-*')
        self.assertEqual((retained / pending.name / 'observed').read_bytes(), b'PRIVATE_SETTINGS')
        self.assertEqual((target.read_bytes(), backup.read_bytes()), (b'PRIVATE_SETTINGS', b'PRIVATE_EDIT'))
        self.assertTrue(proof.is_file())
        self.recover_settings()
        self.assertFalse(self.plan_result()['readiness']['ready'])

    def test_settings_observed_recovery_rejects_changed_or_ambiguous_evidence(self):
        import fcntl
        target, backup, pending, proof = self.interrupt_settings(backup_exists=False)
        observed = pending / 'observed'
        saved = proof.read_bytes()
        def blocked():
            self.recover_settings()
            self.assertTrue(pending.is_dir())
            self.assertEqual(list(target.parent.glob('.macseed-vscode-recovered-*')), [])
        with (proof.parent / 'lifecycle.lock').open('rb') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            blocked()
        active = proof.parent / 'active.json'
        record = active.read_bytes()
        active.write_text(json.dumps(dict(json.loads(record), quiescence_confirmed=False)))
        blocked()
        active.write_bytes(record)
        hidden = proof.rename(proof.with_suffix('.hidden'))
        blocked()
        proof.symlink_to(hidden)
        blocked()
        proof.unlink()
        proof.write_bytes(b'v1 target ' + b'0' * 64)
        proof.chmod(0o600)
        blocked()
        proof.unlink()
        hidden.rename(proof)
        second = target.parent / ('.macseed-shell-pending-' + 'e' * 32)
        second.mkdir(mode=0o700)
        blocked()
        second.rmdir()
        predecessor = target.parent / ('.macseed-shell-predecessor-' + pending.name[-32:])
        predecessor.mkdir(mode=0o700)
        blocked()
        predecessor.rmdir()
        conflict = target.parent / ('.macseed-vscode-recovered-' + pending.name[-32:])
        conflict.mkdir()
        self.recover_settings()
        self.assertTrue(pending.is_dir())
        conflict.rmdir()
        self.assertEqual(proof.read_bytes(), saved)
        self.assertEqual((target.read_bytes(), backup.read_bytes(), observed.read_bytes()), (b'PRIVATE_SETTINGS',) * 3)
        self.assertEqual(set(pending.iterdir()), {observed})
        self.recover_settings(allowed=True)

        # A rename or link changes ctime even after undo. Each alteration
        # starts with a separately collected interrupted replacement.
        for change in ('target', 'backup', 'swap', 'publication.json', 'observed', 'hardlink', 'metadata'):
            with self.subTest(change=change):
                target, backup, pending, proof = self.interrupt_settings(backup_exists=False)
                observed = pending / 'observed'
                if change == 'target':
                    held = target.rename(target.with_suffix('.held'))
                    target.write_bytes(held.read_bytes())
                    self.assertFalse(os.path.samestat(target.stat(), held.stat()))
                elif change == 'backup':
                    backup.rename(backup.with_suffix('.held'))
                    backup.symlink_to(target)
                elif change in ('swap', 'publication.json'):
                    (pending / change).write_bytes(b'PRIVATE_EDIT')
                elif change == 'metadata':
                    subprocess.run(['/usr/bin/xattr', '-w', 'com.macseed.fixture', 'changed', str(backup)], check=True)
                elif change == 'hardlink':
                    os.link(observed, self.home / 'link')
                else:
                    observed.write_bytes(b'PRIVATE_EDIT')
                def snapshot():
                    return {p: (p.lstat().st_ino, p.lstat().st_ctime_ns, p.read_bytes())
                            for p in (target, backup, proof, *pending.iterdir())}
                before = snapshot()
                blocked()
                self.assertEqual(snapshot(), before)
        self.assertFalse(self.plan_result()['readiness']['ready'])

    def test_settings_publication_retains_last_gap_edit_and_blocks_retry(self):
        path = self.home / 'Library/Application Support/Code/User/settings.json'
        path.parent.mkdir(parents=True)
        path.write_bytes(b'old settings\n')
        source = self.project / 'config/generated/vscode/settings.json'
        source.parent.mkdir(parents=True)
        source.write_bytes(b'// preserved comment\n{"trailing": true,}')
        fixture = ROOT / 'scripts/fixtures/vscode-settings-publication.py'
        command = r"""
source modules/vscode/settings.sh
python3() { command python3 -B "$INJECT" "$MODE" "$CALLS" "$@"; }
error() { :; }
success() { exit 99; }
verification_application_operation_hook() { printf '%s\n' "$*" >&2; }
MODULE_CHANGED=false
apply_vscode_settings
echo "$? $MODULE_CHANGED"
"""
        def run(mode, reason, steps=''):
            result = subprocess.run(['bash', '-c', command], cwd=self.project, capture_output=True,
                env=dict(self.environment, INJECT=str(fixture), MODE=mode, CALLS=str(self.root / 'calls')))
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stderr, f'vscode-settings settings.json replace_with_backup failure {reason}  {steps}\n'.encode())
            return result.stdout
        self.assertEqual(run('concurrent-save', 'vscode_settings_verification_uncertain',
                             'backup_attempt backup_published target_attempt target_published postcheck_failed'), b'2 true\n')
        self.assertEqual(path.read_bytes(), source.read_bytes())
        self.assertEqual(Path(str(path) + '.bootstrap.bak').read_bytes(), b'old settings\n')
        displaced, = path.parent.glob('.macseed-shell-pending-*/swap')
        self.assertEqual(displaced.read_bytes(), b'user edit')
        self.assertEqual(run('normal', 'vscode_settings_recovery_pending'), b'2 false\n')
        self.assertEqual(displaced.read_bytes(), b'user edit')

    def test_settings_opaque_replacement_backup_metadata_symlink_and_stale_plan(self):
        self.allow_application_bootstrap()
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('vscode-settings="false"', 'vscode-settings="true"'))
        raw = b'// verbatim\n{"editor.fontSize": 12,}\n'
        bundle.write_file(self.stage / 'generated/vscode/settings.json', raw)
        target = self.home / 'Library/Application Support/Code/User/settings.json'
        target.parent.mkdir(parents=True)
        target.write_bytes(b'old')
        target.chmod(0o600)
        os.chflags(self.home / 'Library', stat.UF_HIDDEN)
        subprocess.run(['/usr/bin/xattr', '-w', 'com.macseed.fixture', 'tag', str(target)], check=True)
        backup = Path(str(target) + '.bootstrap.bak')
        backup.write_bytes(b'earlier')
        backup.chmod(0o600)
        self.pack()
        first = self.plan_result()
        target.write_bytes(b'edit')
        result, events = self.execute(first['prepared_plan_id'])
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(events[-1]['data']['publication_occurred'])
        self.assertEqual((target.read_bytes(), backup.read_bytes()), (b'edit', b'earlier'))
        second = self.plan_result()
        result, events = self.execute(second['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual((target.read_bytes(), backup.read_bytes()), (raw, b'edit'))
        self.assertEqual((self.home / 'Library').stat().st_flags, stat.UF_HIDDEN)
        self.assertEqual(stat.S_IMODE(target.stat().st_mode), 0o600)
        self.assertEqual(subprocess.check_output(['/usr/bin/xattr', '-p', 'com.macseed.fixture', str(target)]).strip(), b'tag')
        displaced = [p.read_bytes() for p in target.parent.glob('.macseed-shell-predecessor-*/swap')]
        self.assertCountEqual(displaced, [b'earlier', b'edit'])
        link_target = self.home / 'verbatim'
        target.rename(link_target)
        target.symlink_to(link_target)
        before = target.lstat()
        third = self.plan_result()
        self.assertEqual(next(row['disposition'] for row in third['plan']
                              if row['domain'] == 'vscode-settings'), 'satisfied')
        self.assertEqual(self.execute(third['prepared_plan_id'])[0].returncode, 0)
        self.assertTrue(os.path.samestat(before, target.lstat()))
        self.assertEqual(backup.read_bytes(), b'edit')

    def test_settings_parent_backup_and_metadata_fences(self):
        source = self.stage / 'generated/vscode/settings.json'
        bundle.write_file(source, b'new')
        path = self.home / 'Library/Application Support/Code/User/settings.json'
        path.parent.mkdir(parents=True)
        path.write_bytes(b'old')
        path.chmod(0o600)
        backup = Path(str(path) + '.bootstrap.bak')
        helper = [sys.executable, '-B', 'modules/vscode/settings.py']
        def invoke(*args):
            return subprocess.run(helper + list(args), env=self.environment, cwd=self.project,
                                  capture_output=True, timeout=5)
        def rejected():
            self.assertEqual(invoke('inspect', source).returncode, 2)
            self.assertEqual(path.read_bytes(), b'old')
        os.chflags(path.parent, stat.UF_HIDDEN)
        rejected()
        os.chflags(path.parent, 0)
        os.chflags(self.home / 'Library', stat.UF_HIDDEN | stat.UF_NODUMP)
        rejected()
        os.chflags(self.home / 'Library', 0)
        initial = invoke('inspect', source)
        self.assertEqual(initial.returncode, 1)
        backup.write_bytes(b'private')
        backup.chmod(0o644)
        rejected()
        backup.unlink()
        os.link(path, backup)
        rejected()
        backup.unlink()
        old = path.parent.rename(path.parent.with_name('old'))
        path.parent.symlink_to(old)
        rejected()
        path.parent.unlink()
        path.parent.mkdir()
        (old / path.name).rename(path)
        # Reusing the exact same file under a different directory is stale.
        result = invoke('apply', source, initial.stdout.decode().strip())
        self.assertEqual(result.returncode, 2)
        self.assertEqual(path.read_bytes(), b'old')
        self.assertFalse(backup.exists())
        self.assertEqual(list(path.parent.iterdir()), [path])

    def test_committed_restore_cleanup_failure_retains_publication(self):
        self.allow_application_bootstrap()
        self.pack()
        plan = self.plan_result()
        adapter = self.project / 'modules/bundle/bundle.py'
        with adapter.open('a') as stream:
            stream.write("""
_rmtree = shutil.rmtree
def fail_committed_cleanup(path, *args, **kwargs):
    if Path(path) == RECOVERY and (RECOVERY / 'complete').is_file():
        raise PermissionError('fixture cleanup')
    return _rmtree(path, *args, **kwargs)
shutil.rmtree = fail_committed_cleanup
""")
        result, events = self.execute(plan['prepared_plan_id'])
        config = self.project / 'config'
        self.assertEqual(result.returncode, 2)
        self.assertTrue((config / '.bundle-publication/complete').is_file())
        self.assertEqual((config / 'generated/workspace/folders.conf').read_bytes(), b'Projects|workspace\n')
        self.assertFalse((self.home / 'Projects').exists())
        self.assertEqual(events[-1]['type'], 'failed')
        terminal = events[-1]['data']
        self.assertTrue(terminal['publication_occurred'])
        self.assertTrue(terminal['publication_started'])
        self.assertFalse(terminal['target_mutation_may_have_started'])
        self.assertEqual(terminal['code'], 'publication_cleanup_failed')
        self.assertEqual((terminal['effect_scope'], terminal['effect_status'], terminal['cleanup_failed']),
                         ('configuration', 'committed', True))

    def test_settings_unsafe_backup_blocks_preview_before_publication(self):
        self.allow_application_bootstrap()
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('vscode-settings="false"', 'vscode-settings="true"'))
        bundle.write_file(self.stage / 'generated/vscode/settings.json', b'// new\n{}')
        target = self.home / 'Library/Application Support/Code/User/settings.json'
        target.parent.mkdir(parents=True)
        target.write_bytes(b'old')
        backup = target.with_name('settings.json.bootstrap.bak')
        backup.symlink_to(target)
        self.pack()
        plan = self.plan_result()
        row = next(r for r in plan['plan'] if r['domain'] == 'vscode-settings')
        self.assertEqual((row['disposition'], row['reason']), ('blocked', 'target_conflict'))
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertFalse(events[-1]['data']['publication_occurred'])
        self.assertEqual(target.read_bytes(), b'old')
        self.assertTrue(backup.is_symlink())
        self.assertFalse((self.home / 'Projects').exists())

    def test_cli_recovery_cannot_take_active_application_publication(self):
        self.allow_application_bootstrap()
        self.pack()
        plan = self.plan_result()
        adapter = self.project / 'modules/bundle/bundle.py'
        with adapter.open('a') as stream:
            stream.write("""
_copytree = shutil.copytree
def overlap(source, destination, *args, **kwargs):
    result = _copytree(source, destination, *args, **kwargs)
    if Path(destination) == RECOVERY / 'generated.new':
        attempt = subprocess.run([sys.executable, '-B', __file__, 'recover'], capture_output=True, timeout=5)
        (ROOT / 'contender').write_text(str(attempt.returncode))
    return result
shutil.copytree = overlap
""")
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual((self.project / 'contender').read_text(), '2')
        self.assertEqual(result.returncode, 0, events)
        self.assertTrue((self.home / 'Projects').is_dir())

    def test_settings_without_unrelated_application_preflight(self):
        self.allow_application_bootstrap()
        self.environment['PATH'] = str(self.root / 'bin') + ':/usr/bin:/bin:/usr/sbin:/sbin'
        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace('vscode-settings="false"', 'vscode-settings="true"'))
        bundle.write_file(self.stage / "generated/vscode/settings.json", b'{"opaque":"PRIVATE_SETTINGS_VALUE"}')
        for tool in ("curl", "xcode-select", "sudo"):
            (self.root / "bin" / tool).write_text('#!/bin/bash\necho ' + tool + ' >> "$TEST_MUTATIONS"\nexit 2\n')
        self.pack()
        first = self.plan_result()
        self.assertTrue(first["readiness"]["ready"])
        self.assertNotIn("PRIVATE_SETTINGS_VALUE", json.dumps(first))
        self.assertIn({"domain": "vscode-settings", "item_id": "settings.json", "action": "replace_with_backup",
                       "disposition": "planned", "reason": None}, first["plan"])
        result, events = self.execute(first["prepared_plan_id"])
        self.assertEqual(result.returncode, 0, events)
        self.assertFalse((self.root / "mutations").exists())

    def test_windows_expansion_preview_is_read_only(self):
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('macos-windows="false"', 'macos-windows="true"'))
        keys = ['EnableStandardClickToShowDesktop', 'EnableTilingByEdgeDrag', 'EnableTopTilingByEdgeDrag', 'EnableTiledWindowMargins']
        bundle.write_file(self.stage / 'generated/macos/windows.conf',
            ''.join('com.apple.WindowManager|' + key + '|bool|false\n' for key in keys).encode())
        defaults = self.root / 'bin/defaults'
        defaults.write_text('#!/bin/bash\nif [[ "$1" == write ]]; then echo write >> "$TEST_MUTATIONS"; exit 2; fi\necho "The domain/default pair of ($2, $3) does not exist" >&2; exit 1\n')
        defaults.chmod(0o700)
        self.pack()
        result = self.plan_result()
        rows = [row for row in result['plan'] if row['domain'] == 'macos-windows']
        self.assertEqual({row['item_id'] for row in rows}, {'com.apple.WindowManager/' + key for key in keys})
        self.assertTrue(all(row['action'] == 'set_preference' and row['disposition'] == 'planned' for row in rows), rows)
        self.assertTrue(result['readiness']['ready'])
        self.assertFalse((self.root / 'mutations').exists())
        defaults.write_text('#!/bin/bash\ncase "$1" in read-type) echo "Type is boolean" ;; read) echo false ;; *) exit 2 ;; esac\n')
        matching = self.plan_result()
        rows = [row for row in matching['plan'] if row['domain'] == 'macos-windows']
        self.assertTrue(all(row['action'] == 'none' and row['disposition'] == 'satisfied' for row in rows), rows)
        self.assertFalse((self.root / 'mutations').exists())

    def test_macos_restart_failures_preserve_preference_and_directory_evidence(self):
        self.allow_application_bootstrap()
        self.environment['PATH'] = str(self.root / 'bin') + ':/usr/bin:/bin:/usr/sbin:/sbin'
        settings = {'finder': 'com.apple.finder|ShowPathbar|bool|true',
                    'dock': 'com.apple.dock|autohide|bool|true',
                    'screenshots': 'com.apple.screencapture|location|string|~/Screenshots'}
        blueprint = self.stage / 'blueprint.conf'
        text = blueprint.read_text()
        for area, preference in settings.items():
            text = text.replace(f'macos-{area}="false"', f'macos-{area}="true"')
            bundle.write_file(self.stage / f'generated/macos/{area}.conf', (preference + '\n').encode())
        blueprint.write_text(text)
        (self.root / 'bin/sw_vers').write_text('#!/bin/bash\necho 26.7.1\n')
        defaults = self.root / 'bin/defaults'
        defaults.write_text('''#!/bin/bash
case "$3" in
    ShowPathbar|autohide) type=boolean; initial=false ;;
    location) type=string; initial="$HOME/Downloads" ;;
    location-screenshot|target-screenshot|target)
        echo "The domain/default pair of ($2, $3) does not exist" >&2; exit 1 ;;
    *) exit 2 ;;
esac
case "$1" in
    read-type) echo "Type is $type" ;;
    read) if [[ -f "$HOME/$3" ]]; then cat "$HOME/$3"; else echo "$initial"; fi ;;
    write) echo "$5" > "$HOME/$3" ;;
    *) exit 2 ;;
esac
''')
        defaults.chmod(0o700)
        restart = self.root / 'bin/killall'
        restart.write_text('#!/bin/bash\necho "$1" >> "$HOME/restarts"\nexit 1\n')
        restart.chmod(0o700)
        self.pack()
        selection = dict(categories=['macos-' + area for area in settings], items={})
        plan = self.plan_result(selection=selection)
        self.assertEqual({row['domain'] for row in plan['plan']}, set(selection['categories']))
        processes = ['Finder', 'Dock', 'SystemUIServer']
        self.assertEqual([row['item_id'] for row in plan['plan'] if row['action'] == 'restart_process'], processes)
        # Check covers the full Bundle, including the unselected workspace folder.
        request = dict(protocol_version=1, operation_id='settings-check', operation='environment_compare',
                       parameters=dict(bundle_path=str(self.archive)))
        check = subprocess.run(['bash', 'modules/core/application-interface/core.sh'], cwd=self.project,
                               input=json.dumps(request).encode(), env=self.environment, capture_output=True, check=True)
        comparison = next(event['data'] for event in map(json.loads, check.stdout.splitlines()) if event['type'] == 'result')
        facts = comparison['comparison_records']
        self.assertTrue(any(row['domain'] == 'workspace-folders' for row in facts))
        compared = [(row['domain'], row['item_id']) for row in facts if row['domain'] in selection['categories']]
        planned = [(row['domain'], row['item_id']) for row in plan['plan'] if row['action'] != 'restart_process']
        self.assertCountEqual(compared, planned)
        self.assertEqual(len(planned), 4)
        self.assertFalse((self.home / 'restarts').exists())
        result, events = self.execute(plan['prepared_plan_id'], selection=selection)
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual((self.home / 'restarts').read_text().splitlines(), processes)
        final = events[-1]['data']
        self.assertEqual(final['code'], 'bootstrap_failed')
        verification = final['verification']
        self.assertEqual(verification['selected_count'], 4)
        self.assertEqual(verification['verified_count'], 4)
        details = verification['details']
        failures = [r for r in details['operation_records'] if r['reason'] == 'restart_failed']
        self.assertCountEqual([row['domain'] for row in failures], selection['categories'])
        self.assertEqual(len({r['record_id'] for r in failures}), 3)
        self.assertTrue(all(r['failure_class'] == 'restart' and r['effect_scope'] == 'restart'
                            and r['effect_status'] == 'failed' and r in final['operation_failures'] for r in failures))
        self.assertTrue(any(r.get('effect_scope') == 'directory' and r.get('effect_status') == 'committed'
                            for r in details['operation_records']))
        self.assertEqual({row['domain'] for row in details['module_outcomes']
                          if row['item_id'] == 'scope' and row['reason'] == 'module_failed'},
                         set(selection['categories']))
        self.assertEqual({(row['item_id'], row['predicate']) for row in details['verification_records']},
                         {('com.apple.finder/ShowPathbar', 'stored_preference'),
                          ('com.apple.dock/autohide', 'stored_preference'),
                          ('com.apple.screencapture/location', 'stored_preference'), ('destination', 'directory')})

    def test_screenshot_desktop_preview_and_unqualified_target(self):
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('macos-screenshots="false"', 'macos-screenshots="true"'))
        bundle.write_file(self.stage / 'generated/macos/screenshots.conf',
                          b'com.apple.screencapture|location|string|~/Desktop\n')
        (self.home / 'Desktop').mkdir()
        (self.root / 'bin/sw_vers').write_text('#!/bin/bash\necho 26.7.1\n')
        defaults = self.root / 'bin/defaults'
        defaults.write_text('''#!/bin/bash
case "$*" in
 "read-type com.apple.screencapture location") echo 'Type is string' ;;
 "read com.apple.screencapture location") echo "$HOME/Downloads" ;;
 write*) echo write >> "$TEST_MUTATIONS"; exit 2 ;;
 *) echo "The domain/default pair of ($2, $3) does not exist" >&2; exit 1 ;;
esac
''')
        defaults.chmod(0o700)
        self.pack()
        prepared = self.plan_result()
        rows = [row for row in prepared['plan'] if row['domain'] == 'macos-screenshots']
        self.assertEqual({(row['item_id'], row['action'], row['disposition']) for row in rows},
                         {('destination', 'none', 'satisfied'),
                          ('com.apple.screencapture/location', 'set_preference', 'planned'),
                          ('SystemUIServer', 'restart_process', 'planned')})
        self.assertTrue(prepared['readiness']['ready'])
        defaults.write_text('#!/bin/bash\necho "The domain/default pair of ($2, $3) does not exist" >&2; exit 1\n')
        matched = self.plan_result()
        rows = [row for row in matched['plan'] if row['domain'] == 'macos-screenshots']
        self.assertEqual([(row['item_id'], row['action'], row['disposition']) for row in rows],
                         [('destination', 'none', 'satisfied'),
                          ('com.apple.screencapture/location', 'none', 'satisfied')])
        # Keep the matching preference when only its target directory is missing.
        (self.home / 'Desktop').rmdir()
        directory_only = self.plan_result()
        rows = [row for row in directory_only['plan'] if row['domain'] == 'macos-screenshots']
        self.assertEqual([(row['item_id'], row['action'], row['disposition']) for row in rows],
                         [('destination', 'create_directory', 'planned'),
                          ('com.apple.screencapture/location', 'none', 'satisfied')])
        self.assertFalse((self.home / 'Desktop').exists())
        (self.home / 'Desktop').mkdir()
        (self.root / 'bin/sw_vers').write_text('#!/bin/bash\necho 28.0\n')
        blocked = self.plan_result()
        self.assertFalse(blocked['readiness']['ready'])
        self.assertIn({'domain': 'macos-screenshots', 'item_id': 'com.apple.screencapture/location',
                       'action': 'inspect', 'disposition': 'blocked', 'reason': 'screenshots_location_unsupported'}, blocked['plan'])
        self.assertTrue(any(row['domain'] == 'workspace-folders' for row in blocked['plan']))
        self.assertFalse((self.root / 'mutations').exists())
        (self.stage / 'generated/macos/screenshots.conf').write_bytes(
            b'com.apple.screencapture|location|string|~/Desktop\n'
            b'com.apple.screencapture|show-thumbnail|bool|false\n')
        self.archive.unlink()
        self.pack()
        mixed = self.plan_result()
        self.assertFalse(mixed['readiness']['ready'])
        rows = [row for row in mixed['plan'] if row['domain'] == 'macos-screenshots']
        self.assertEqual([(row['item_id'], row['disposition']) for row in rows],
                         [('com.apple.screencapture/location', 'blocked'),
                          ('com.apple.screencapture/show-thumbnail', 'planned')])
        self.assertFalse((self.root / 'mutations').exists())

    def test_unsupported_screenshot_with_independent_readiness_domain(self):
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('macos-screenshots="false"', 'macos-screenshots="true"')
                            .replace('git-configuration="false"', 'git-configuration="true"')
                            .replace('[git-configuration]\n', '[git-configuration]\nuser.name\n'))
        bundle.write_file(self.stage / 'generated/macos/screenshots.conf',
                          b'com.apple.screencapture|location|string|~/Desktop\n')
        bundle.write_file(self.stage / 'generated/git.conf', b'[user]\nname = fixture\n')
        (self.home / '.gitconfig').write_text('[user]\nname = fixture\n')
        (self.home / 'Desktop').mkdir()
        (self.home / 'Projects').mkdir()
        (self.root / 'bin/sw_vers').write_text('#!/bin/bash\necho 28.0\n')
        self.pack()
        prepared = self.plan_result()
        self.assertIn('macos-screenshots', prepared['selection']['categories'])
        self.assertFalse(prepared['readiness']['ready'])
        self.assertIn({'domain': 'macos-screenshots', 'code': 'screenshots_location_unsupported',
                       'status': 'unsupported', 'scope': 'operation'}, prepared['readiness']['conditions'])
        independent = [row for row in prepared['plan'] if row['domain'] != 'macos-screenshots']
        self.assertTrue(independent)
        self.assertTrue(all(row['disposition'] == 'satisfied' for row in independent), independent)
        selection = dict(prepared['selection'], categories=[domain for domain in prepared['selection']['categories']
                                                           if domain != 'macos-screenshots'])
        without = self.plan_result(selection=selection)
        self.assertEqual(without['plan'], independent)
        self.assertTrue(without['readiness']['ready'])
        self.assertFalse((self.root / 'mutations').exists())

    def test_screenshots_cross_version_matrix(self):
        # Versions 15 and 26 select the same production backend. Qualify every
        # supported version alias cheaply, then cross the two actual backends.
        # Bundle v1 stores the logical location, never the source OS key name.
        probe = subprocess.run(['bash', '-c', '''
source modules/settings/macos/screenshots-observation.sh
application_observe() { printf '%s\\n' "$fixture_version"; }
error() { :; }
for fixture_version in 10.14 10.15 11 12 13 14 15.7 26.7.1 27.2; do
    screenshots_location_backend || exit 2
    printf '%s:%s:%s\\n' "$fixture_version" "$SCREENSHOTS_LOCATION_KEY" "$SCREENSHOTS_TARGET_KEY"
done
fixture_version=28.0
screenshots_location_backend
test "$?" -eq 2 && test "$SCREENSHOTS_LOCATION_REASON" = screenshots_location_unsupported
'''], cwd=self.project, env=self.environment, capture_output=True, text=True)
        self.assertEqual(probe.returncode, 0, probe.stderr)
        self.assertEqual(probe.stdout.splitlines(), [
            version + ':location:target' for version in ('10.14', '10.15', '11', '12', '13', '14', '15.7', '26.7.1')
        ] + ['27.2:location-screenshot:target-screenshot'])
        for source in ('26.7.1', '27.2'):
            for target in ('26.7.1', '27.2'):
                with self.subTest(source=source, target=target):
                    fixture = RestorePrepareTests('runTest')
                    fixture.setUp()
                    try:
                        fixture.allow_application_bootstrap()
                        fixture.environment['PATH'] = str(fixture.root / 'bin') + ':/usr/bin:/bin:/usr/sbin:/sbin'
                        state = fixture.root / 'preferences.json'
                        version = fixture.root / 'version'
                        writes = fixture.root / 'writes'
                        refresh = fixture.root / 'refresh'
                        fixture.environment.update(TEST_STATE=str(state), TEST_VERSION=str(version),
                                                   TEST_WRITES=str(writes), TEST_REFRESH=str(refresh))
                        defaults = fixture.root / 'bin/defaults'
                        defaults.write_text('#!' + sys.executable + '\n' + '''import json,os,sys
from pathlib import Path
state=Path(os.environ['TEST_STATE']); values=json.loads(state.read_text())
operation,domain,key=sys.argv[1:4]
assert domain == 'com.apple.screencapture'
if operation == 'write':
    assert key in {'location','location-screenshot','disable-shadow','show-thumbnail'}
    values[key]=[sys.argv[4][1:],sys.argv[5]]
    state.write_text(json.dumps(values))
    with open(os.environ['TEST_WRITES'],'a') as out: out.write(key+'\\n')
elif key not in values:
    print("Error: Could not find key '%s' in domain '%s'."%(key,domain),file=sys.stderr)
    sys.exit(1)
elif operation == 'read-type':
    print('Type is '+{'string':'string','bool':'boolean'}[values[key][0]])
elif operation == 'read': print(values[key][1])
else: sys.exit(2)
''')
                        defaults.chmod(0o700)
                        (fixture.root / 'bin/sw_vers').write_text('#!/bin/bash\ncat "$TEST_VERSION"\n')
                        killall = fixture.root / 'bin/killall'
                        killall.write_text('#!/bin/bash\nprintf "%s\\n" "$1" >> "$TEST_REFRESH"\n')
                        killall.chmod(0o700)
                        source_home = fixture.root / 'source-home'
                        source_home.mkdir()
                        source_key = 'location-screenshot' if source.startswith('27.') else 'location'
                        target_key = 'location-screenshot' if target.startswith('27.') else 'location'
                        source_target = 'target-screenshot' if source.startswith('27.') else 'target'
                        target_target = 'target-screenshot' if target.startswith('27.') else 'target'
                        version.write_text(source)
                        state.write_text(json.dumps({source_key:['string',str(source_home / 'Screenshots')],
                            source_target:['string','file'], 'disable-shadow':['bool','true'],
                            'show-thumbnail':['bool','false'], 'location-screenrecording':['string','/recording'],
                            'target-screenrecording':['string','file']}))
                        blueprint = fixture.stage / 'blueprint.conf'
                        blueprint.write_text(blueprint.read_text().replace('macos-screenshots="false"', 'macos-screenshots="true"'))
                        capture = fixture.stage / 'generated/macos/screenshots.conf'
                        capture.parent.mkdir(parents=True)
                        environment = dict(fixture.environment, HOME=str(source_home), TEST_CAPTURE=str(capture),
                                           MACSEED_APPLICATION_EXECUTION='false')
                        child = subprocess.run(['bash','-c', '''source modules/core/common/common.sh
source modules/core/logger/logger.sh
source modules/discovery/macos/macos.sh
serialize_screenshots_settings "$TEST_CAPTURE"
'''],cwd=fixture.project,env=environment,capture_output=True)
                        self.assertEqual(child.returncode, 0, child.stderr)
                        self.assertIn('com.apple.screencapture|location|string|~/Screenshots\n', capture.read_text())
                        self.assertNotIn('location-screenshot', capture.read_text())
                        fixture.pack()
                        self.assertEqual(bundle.validate_archive(fixture.archive)['generated/macos/screenshots.conf'],capture.read_bytes())
                        version.write_text(target)
                        original={target_key:['string',str(fixture.home / 'Downloads')],target_target:['string','file'],
                            'disable-shadow':['bool','false'],'show-thumbnail':['bool','true'],
                            'location-screenrecording':['string','/recording'],'target-screenrecording':['string','clipboard']}
                        if target.startswith('27.'):
                            original.update(location=['string','/stale-legacy'],target=['string','clipboard'])
                        state.write_text(json.dumps(original))
                        prepared=fixture.plan_result()
                        self.assertTrue(prepared['readiness']['ready'])
                        result,events=fixture.execute(prepared['prepared_plan_id'])
                        self.assertEqual(result.returncode,0,events)
                        self.assertEqual(events[-2]['data']['verification']['verdict'],'selected_requirements_verified')
                        observed=json.loads(state.read_text())
                        self.assertEqual(observed[target_key],['string',str(fixture.home / 'Screenshots')])
                        self.assertEqual(set(writes.read_text().splitlines()),{target_key,'disable-shadow','show-thumbnail'})
                        for key in original:
                            if key not in {target_key,'disable-shadow','show-thumbnail'}:
                                self.assertEqual(observed[key],original[key])
                        repeated=fixture.plan_result()
                        self.assertTrue(all(row['disposition']=='satisfied' for row in repeated['plan']))
                        before=(writes.read_bytes(),refresh.read_bytes())
                        result,events=fixture.execute(repeated['prepared_plan_id'])
                        self.assertEqual(result.returncode,0,events)
                        self.assertEqual(before,(writes.read_bytes(),refresh.read_bytes()))
                        print('PASS Screenshots '+source+' -> '+target,flush=True)
                    finally:
                        fixture.doCleanups()

    def test_macos27_optional_absence_and_independent_preview(self):
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('macos-windows="false"', 'macos-windows="true"')
                            .replace('macos-trackpad="false"', 'macos-trackpad="true"'))
        bundle.write_file(self.stage / 'generated/macos/windows.conf',
                          b'NSGlobalDomain|AppleWindowTabbingMode|string|always\n'
                          b'NSGlobalDomain|NSQuitAlwaysKeepsWindows|bool|true\n')
        bundle.write_file(self.stage / 'generated/macos/trackpad.conf',
                          b'com.apple.AppleMultitouchTrackpad|Clicking|bool|true\n')
        defaults = self.root / 'bin/defaults'
        defaults.write_text('''#!/bin/bash
[[ "$1" != write ]] || { echo write >> "$TEST_MUTATIONS"; exit 2; }
domain="$2"
[[ "$domain" != NSGlobalDomain ]] || domain=kCFPreferencesAnyApplication
echo "Error: Could not find key '$3' in domain '$domain'." >&2
exit 1
''')
        defaults.chmod(0o700)
        self.pack()
        prepared = self.plan_result()
        self.assertTrue(prepared['readiness']['ready'])
        rows = [r for r in prepared['plan'] if r['domain'].startswith('macos-')]
        self.assertEqual(len(rows), 3)
        self.assertTrue(all(r['disposition'] == 'planned' for r in rows))
        defaults.write_text(defaults.read_text().replace('domain="$2"',
            '[[ "$3" != AppleWindowTabbingMode ]] || { echo "Preferences service unavailable" >&2; exit 1; }\ndomain="$2"'))
        blocked = self.plan_result()
        self.assertFalse(blocked['readiness']['ready'])
        rows = [r for r in blocked['plan'] if r['domain'].startswith('macos-')]
        self.assertEqual([r['disposition'] for r in rows], ['blocked', 'planned', 'planned'])
        self.assertEqual(rows[0]['reason'], 'observation_failed')
        self.assertFalse((self.root / 'mutations').exists())

    def test_screenshot_booleans_preview_is_scalar_and_read_only(self):
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('macos-screenshots="false"', 'macos-screenshots="true"'))
        bundle.write_file(self.stage / 'generated/macos/screenshots.conf',
            b'com.apple.screencapture|disable-shadow|bool|true\ncom.apple.screencapture|show-thumbnail|bool|false\n')
        defaults = self.root / 'bin/defaults'
        defaults.write_text('#!/bin/bash\nif [[ "$1" == write ]]; then echo write >> "$TEST_MUTATIONS"; exit 2; fi\necho "The domain/default pair of ($2, $3) does not exist" >&2\nexit 1\n')
        defaults.chmod(0o700)
        self.pack()
        prepared = self.plan_result()
        rows = [r for r in prepared['plan'] if r['domain'] == 'macos-screenshots']
        self.assertEqual({r['item_id'] for r in rows}, {'com.apple.screencapture/disable-shadow', 'com.apple.screencapture/show-thumbnail'})
        self.assertTrue(all(r['action'] == 'set_preference' and r['disposition'] == 'planned' for r in rows), rows)
        self.assertTrue(prepared['readiness']['ready'])
        self.assertFalse((self.root / 'mutations').exists())
        self.assertFalse((self.home / 'Screenshots').exists())

    def test_macos_scalar_projection_without_values_or_global_dependencies(self):
        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace('macos-windows="false"', 'macos-windows="true"'))
        bundle.write_file(self.stage / "generated/macos/windows.conf",
                          b"NSGlobalDomain|AppleActionOnDoubleClick|string|Maximize\n")
        defaults = self.root / 'bin/defaults'
        defaults.write_text('#!/bin/bash\necho "The domain/default pair of ($2, $3) does not exist" >&2\nexit 1\n')
        defaults.chmod(0o700)
        for tool in ('sudo', 'curl', 'xcode-select'):
            (self.root / 'bin' / tool).write_text('#!/bin/bash\necho ' + tool + ' >> "$TEST_MUTATIONS"\nexit 1\n')
        self.pack()
        result = self.plan_result()
        self.assertTrue(result['readiness']['ready'])
        self.assertIn({"domain": "macos-windows", "item_id": "NSGlobalDomain/AppleActionOnDoubleClick",
                       "action": "set_preference", "disposition": "planned", "reason": None}, result['plan'])
        self.assertNotIn('Maximize', json.dumps(result))
        self.assertFalse((self.root / 'mutations').exists())
        defaults.write_text('#!/bin/bash\necho "unavailable" >&2\nexit 2\n')
        failed_observation = self.plan_result()
        self.assertFalse(failed_observation['readiness']['ready'])
        self.assertTrue(any(row['reason'] == 'observation_failed' for row in failed_observation['plan']))
        rejected, events = self.execute(failed_observation['prepared_plan_id'])
        self.assertEqual(rejected.returncode, 2)
        self.assertEqual(events[-1]['data']['code'], 'preview_observation_failed')
        self.assertFalse(events[-1]['data']['publication_started'])


    def test_git_identity_values_redacted_and_restore_planned(self):
        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace('git-configuration="false"', 'git-configuration="true"')
                             .replace('[git-configuration]\n', '[git-configuration]\nuser.name\n'))
        bundle.write_file(self.stage / "generated/git.conf", b'[user]\nname = PRIVATE_SOURCE_IDENTITY\n')
        (self.home / '.gitconfig').write_text('[user]\nname = PRIVATE_TARGET_IDENTITY\n')
        self.pack()
        result = self.plan_result()
        self.assertIn({"domain": "git-configuration", "item_id": "user.name", "action": "set_setting",
                       "disposition": "planned", "reason": None},
                      [{key: value for key, value in row.items() if key != "selection_item_id"} for row in result["plan"]])
        self.assertNotIn("PRIVATE_SOURCE_IDENTITY", json.dumps(result))
        self.assertNotIn("PRIVATE_TARGET_IDENTITY", json.dumps(result))

    def test_formula_prerequisites_and_reentry(self):
        self.select_formula()
        self.pack()
        missing = self.plan_result()
        self.assertFalse(missing['readiness']['ready'])
        self.assertEqual(missing['readiness']['conditions'][0]['code'], 'homebrew_installation_requires_interaction')
        self.assertEqual(missing['readiness']['conditions'][0]['status'], 'external_action_required')
        self.assertTrue(any(row['reason'] == 'homebrew_installation_requires_interaction' for row in missing['plan']))
        self.formula_cli()
        resolved = self.plan_result()
        self.assertTrue(resolved['readiness']['ready'])
        self.assertNotEqual(missing['prepared_plan_id'], resolved['prepared_plan_id'])
        rejected, events = self.execute(missing['prepared_plan_id'])
        self.assertEqual(rejected.returncode, 2)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse((self.project / 'config/blueprint.conf').exists())
        (self.root / 'bin/xcode-select').write_text('#!/bin/bash\nexit 1\n')
        clt = self.plan_result()
        self.assertEqual(clt['readiness']['conditions'][0]['code'], 'command_line_tools_required')
        (self.root / 'bin/xcode-select').write_text('#!/bin/bash\nexit 0\n')
        (self.root / 'bin/curl').write_text('#!/bin/bash\nexit 1\n')
        self.assertEqual(self.plan_result()['readiness']['conditions'][0]['code'], 'internet_required')

    def test_installed_homebrew_activation_is_projected_consistently(self):
        self.select_formula()
        self.formula_cli()
        prefix = self.root / 'absent-brew'
        (prefix / 'bin').mkdir(parents=True)
        brew = prefix / 'bin/brew'
        (self.root / 'bin/brew').rename(brew)
        brew.write_text('#!/bin/bash\ncase "$*" in\n'
                        ' --version) echo Homebrew 7.0.7 ;;\n'
                        ' help\\ *) echo "$2 --formula --cask --full-name --json --appdir" ;;\n'
                        ' --prefix) echo "$TEST_ACTIVATED_PREFIX" ;;\n'
                        ' "list --formula --full-name") echo fixture-formula ;;\n'
                        ' *) exit 2 ;;\nesac\n')
        self.environment['TEST_ACTIVATED_PREFIX'] = str(prefix)
        provider = self.project / 'modules/apps/adapters/homebrew.py'
        provider.write_text(provider.read_text().replace('/opt/homebrew', str(prefix)))
        for tool in ('sudo', 'curl', 'xcode-select'):
            (self.root / 'bin' / tool).write_text('#!/bin/bash\necho ' + tool + ' >> "$TEST_MUTATIONS"\nexit 1\n')
        self.pack()
        result = self.plan_result()
        self.assertTrue(result['readiness']['ready'])
        self.assertIn({'domain': 'homebrew-packages', 'code': 'homebrew_path_activation',
                       'status': 'safely_satisfiable', 'scope': 'operation'}, result['readiness']['conditions'])
        self.assertIn({'domain': 'homebrew-packages', 'item_id': 'fixture-formula', 'action': 'none',
                       'disposition': 'satisfied', 'reason': None},
                      [{key: value for key, value in row.items() if key != 'selection_item_id'} for row in result['plan']])
        self.assertFalse((self.root / 'mutations').exists())

    def test_repository_readiness_and_private_projection(self):
        self.repository_fixture()
        self.environment['TEST_GIT_BROKEN'] = 'true'
        self.pack()
        result = self.plan_result()
        self.assertEqual(result['readiness']['conditions'][0]['code'], 'git_unavailable')
        self.assertNotIn('https://example.test', json.dumps(result))
        self.environment.pop('TEST_GIT_BROKEN')
        ready = self.plan_result()
        self.assertTrue(any(row['domain'] == 'git-repositories' and row['action'] == 'clone'
                            for row in ready['plan']))

    def test_vscode_prerequisites_and_safe_resolution(self):
        code = self.vscode_fixture()
        code.write_text('#!/bin/bash\nexit 2\n')
        self.pack()
        result = self.plan_result()
        self.assertFalse(result['readiness']['ready'])
        self.assertEqual(result['readiness']['conditions'][0]['code'], 'vscode_cli_unavailable')
        self.assertEqual({row['item_id'] for row in result['plan'] if row['domain'] == 'vscode-extensions'},
                         {'already.extension', 'publisher.fixture'})
        code.unlink()
        self.assertEqual(self.plan_result()['readiness']['conditions'][0]['code'], 'vscode_cli_required')

    def test_assisted_appstore_prepare_never_requires_authorization(self):
        mas = self.mas_fixture()
        self.pack()
        (self.root / 'bin/sudo').write_text('#!/bin/bash\necho sudo >> "$TEST_MUTATIONS"; exit 99\n')
        plan = self.plan_result()
        self.assertTrue(plan['readiness']['ready'], plan)
        apps = [row for row in plan['plan'] if row['domain'] == 'app-store']
        self.assertEqual([(r['action'], r['disposition'], r['reason']) for r in apps],
                         [('inspect', 'satisfied', None), ('inspect', 'warning', 'manual_installation_required')])
        self.assertFalse((self.root / 'mutations').exists())
        mas.unlink()
        absent = self.plan_result()
        self.assertTrue(absent['readiness']['ready'], absent)
        self.assertTrue(all(row['disposition'] == 'unknown' for row in absent['plan'] if row['domain'] == 'app-store'))
        self.assertFalse((self.root / 'mutations').exists())

    def test_secure_prepare_launch_requirement_and_no_unrelated_preflight(self):
        self.pack(secure=True)
        for tool in ('sudo', 'curl', 'xcode-select'):
            (self.root / 'bin' / tool).write_text('#!/bin/bash\necho ' + tool + ' >> "$TEST_MUTATIONS"\nexit 1\n')
        (self.root / 'bin/age').write_text('#!/bin/bash\nexit 0\n')
        result = self.plan_result(secure=True, groups=tuple(bundle.GROUPS))
        conditions = result['readiness']['conditions']
        self.assertTrue(any(row['domain'] == 'secure-ssh-identities' and row['code'] == 'ready' for row in conditions))
        self.assertTrue(any(row['code'] == 'secure_bridge_required' and row['scope'] == 'execution_launch' for row in conditions))
        self.assertEqual(result['plan'][0]['disposition'], 'pending_unlock')
        self.assertFalse((self.root / 'mutations').exists())
        self.environment['PATH'] = str(self.root / 'bin') + ':/usr/bin:/bin:/usr/sbin:/sbin'
        (self.root / 'bin/age').unlink()
        missing = self.plan_result(secure=True, groups=tuple(bundle.GROUPS))
        self.assertTrue(any(row['code'] == 'age_required' for row in missing['readiness']['conditions']))

    def test_mixed_prepare_reports_independent_blockers(self):
        self.mas_fixture(mixed=True)
        self.environment['TEST_MAS_OBSERVATION_FAIL'] = 'true'
        self.environment['TEST_GIT_BROKEN'] = 'true'
        self.pack()
        result = self.plan_result()
        codes = {row['code'] for row in result['readiness']['conditions']}
        self.assertIn('git_unavailable', codes, result)
        self.assertTrue(all(row['disposition'] == 'unknown' for row in result['plan'] if row['domain'] == 'app-store'))
        self.assertNotIn('private-account@example.test', json.dumps(result))

    def test_cask_unsupported_classification_in_prepare(self):
        self.cask_fixture()
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps({'casks': [{'token': 'fixture-cask',
            'artifacts': [{'pkg': ['fixture.pkg']}], 'tap': 'homebrew/cask', 'disabled': False}]}))
        self.pack()
        result = self.plan_result()
        self.assertTrue(any(row['status'] == 'unsupported' for row in result['readiness']['conditions']), result)

    def pkg_preparation_fixture(self):
        metadata = self.cask_fixture()
        metadata['casks'][0]['artifacts'] = [
            {'pkg': ['Fixture.pkg']}, {'uninstall': [{'pkgutil': 'org.example.Fixture'}]}]
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(metadata))
        # Native PKG authorization uses the same bounded mocked bridge as the
        # existing privileged lifecycle fixtures; never invoke real sudo.
        bridge = self.project / 'modules/apps/adapters/homebrew_lifecycle.py'
        bridge.write_text(bridge.read_text().replace('/usr/bin/sudo', str(self.root / 'bin/sudo')))
        brew = self.root / 'bin/brew'
        brew.write_text(brew.read_text().replace('"$HOMEBREW_NO_SUDO" == 1', '"${HOMEBREW_NO_SUDO:-}" != 1'))
        self.environment['TEST_PKG_APPLICATIONS'] = str(self.home / 'Applications')
        self.environment['TEST_PKG_INSPECTIONS'] = str(self.root / 'pkg-inspections')
        provider = self.project / 'modules/apps/adapters/homebrew_cask.py'
        fixture_observer = """
class PreparationFixtureObserver(PublicObserver):
    def packages(self, selectors):
        present = Path(os.environ['TEST_CASK_STATE']).exists()
        app = os.environ['TEST_CASK_TARGET']
        return [{'id': value, 'present': present,
                 'paths': [app + '/Contents/MacOS/Fixture'] if present else []} for value in selectors]
    def package_install_payloads(self, row, selectors):
        with open(os.environ['TEST_PKG_INSPECTIONS'], 'a') as output: output.write(row['token'] + '\\n')
        if os.environ.get('TEST_PKG_PAYLOAD_FAILURE'):
            import io
            from unittest.mock import patch
            data = b'local inert pkg fixture'
            inspected = dict(row, sha256=hashlib.sha256(data).hexdigest())
            response = io.BytesIO(data)
            response.geturl = lambda: row['url']
            def expand(arguments):
                root = Path(arguments[-1])
                root.mkdir()
                info = ('<broken' if os.environ['TEST_PKG_PAYLOAD_FAILURE'] == 'package_info_invalid'
                        else '<pkg-info identifier="org.example.Wrong" install-location="/Applications/Fixture.app"/>')
                (root / 'PackageInfo').write_text(info)
                return b''
            with patch.object(urllib.request, 'urlopen', return_value=response), patch.object(self, 'read', side_effect=expand):
                return super().package_install_payloads(inspected, selectors)
        if os.environ.get('TEST_PKG_CHECKSUM_MISMATCH'):
            import io
            from unittest.mock import patch
            response = io.BytesIO(b'fixture checksum mismatch')
            response.geturl = lambda: row['url']
            with patch.object(urllib.request, 'urlopen', return_value=response):
                return super().package_install_payloads(row, selectors)
        return [{'kind': 'app', 'path': os.environ['TEST_CASK_TARGET'],
                 'package': selectors[0], 'bundle_id': 'org.example.Fixture'}]
PublicObserver = PreparationFixtureObserver
"""
        provider.write_text(provider.read_text().replace("Path('/Applications')", "Path(os.environ['TEST_PKG_APPLICATIONS'])").replace(
            "if __name__ == '__main__':", fixture_observer + "\nif __name__ == '__main__':"))
        self.pack()
        return metadata

    def test_pkg_payload_predicates_preserve_diagnostic(self):
        self.pkg_preparation_fixture()
        first = self.plan_result()
        key = next(row['installer_preparation_id'] for row in first['plan'] if row['domain'] == 'homebrew-casks')
        for predicate in ('package_info_invalid', 'receipt_identity_mismatch'):
            with self.subTest(predicate=predicate):
                self.environment['TEST_PKG_PAYLOAD_FAILURE'] = predicate
                result, events = self.invoke(installer_preparations=[key])
                self.assertEqual(result.returncode, 2)
                self.assertEqual(events[-1]['data'], {'code': 'pkg_preparation_failed', 'diagnostic': {
                    'stage': 'payload_validation', 'reason': 'requirements_unproven', 'predicate': predicate}})
                self.assertFalse((self.home / 'Library/Application Support/Macseed/Homebrew/pkg-preparations').exists())
                self.assertFalse((self.root / 'mutations').exists())

    def test_pkg_checksum_mismatch_preserves_diagnostic(self):
        self.pkg_preparation_fixture()
        first = self.plan_result()
        key = next(row['installer_preparation_id'] for row in first['plan'] if row['domain'] == 'homebrew-casks')
        before = {p.name: p.read_bytes() for p in (self.project / 'logs/history').glob('preview-*.log')}
        self.environment['TEST_PKG_CHECKSUM_MISMATCH'] = '1'
        result, events = self.invoke(installer_preparations=[key])
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data'], {'code': 'pkg_preparation_failed',
                         'diagnostic': {'stage': 'checksum', 'reason': 'checksum_mismatch'}})
        self.assertFalse((self.home / 'Library/Application Support/Macseed/Homebrew/pkg-preparations').exists())
        after = {p.name: p.read_bytes() for p in (self.project / 'logs/history').glob('preview-*.log')}
        self.assertEqual(before, after)
        self.assertFalse((self.root / 'mutations').exists())

    def test_pkg_consent_prepare_reuse_execute_and_noop(self):
        self.pkg_preparation_fixture()
        original = self.archive.read_bytes()
        first = self.plan_result()
        row = next(row for row in first['plan'] if row['domain'] == 'homebrew-casks')
        key = row['installer_preparation_id']
        self.assertFalse(Path(self.environment['TEST_PKG_INSPECTIONS']).exists())
        self.assertFalse((self.project / 'config/generated').exists())
        # Consent must use this Bundle's staged evidence, not ambient published data.
        ambient = self.project / 'config/generated/homebrew-casks.json'
        ambient.parent.mkdir()
        ambient.write_text('{"contract": 999}')
        for invalid in ([key, key], ['x'], [], 'all'):
            result, events = self.invoke(installer_preparations=invalid)
            self.assertEqual(events[-1]['data']['code'], 'invalid_request')
        result, events = self.invoke(installer_preparations=['f' * 64])
        self.assertEqual(events[-1]['data']['code'], 'pkg_preparation_failed')
        self.assertFalse(Path(self.environment['TEST_PKG_INSPECTIONS']).exists())
        result, events = self.invoke(installer_preparations=[key])
        self.assertEqual(result.returncode, 0, events)
        prepared = events[1]['data']
        self.assertEqual(ambient.read_text(), '{"contract": 999}')
        self.assertTrue(prepared['has_executable_changes'], prepared)
        self.assertNotEqual(first['prepared_plan_id'], prepared['prepared_plan_id'])
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())
        self.assertEqual(self.plan_result()['prepared_plan_id'], prepared['prepared_plan_id'])
        self.assertEqual(Path(self.environment['TEST_PKG_INSPECTIONS']).read_text(), 'fixture-cask\n')
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['verification']['verdict'], 'selected_requirements_verified')
        fresh = self.plan_result()
        self.assertFalse(fresh['has_executable_changes'], fresh)
        self.assertEqual(Path(self.environment['TEST_PKG_INSPECTIONS']).read_text(), 'fixture-cask\n')
        self.assertEqual(self.archive.read_bytes(), original)

    def test_pkg_consent_is_bound_to_metadata_bundle_selection_and_expiry(self):
        metadata = self.pkg_preparation_fixture()
        first = self.plan_result()
        key = next(row['installer_preparation_id'] for row in first['plan'] if row['domain'] == 'homebrew-casks')
        metadata['casks'][0]['version'] = '2.0'
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(metadata))
        result, events = self.invoke(installer_preparations=[key])
        self.assertEqual(events[-1]['data']['code'], 'pkg_preparation_failed')
        self.assertFalse(Path(self.environment['TEST_PKG_INSPECTIONS']).exists())
        metadata['casks'][0]['version'] = '1.0'
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(metadata))
        self.assertEqual(self.invoke(installer_preparations=[key])[0].returncode, 0)
        prepared = self.plan_result()
        records = self.home / 'Library/Application Support/Macseed/Homebrew/pkg-preparations'
        record = next(records.glob('*.json'))
        evidence = json.loads(record.read_text()); evidence['created'] -= 1801
        record.write_text(json.dumps(evidence))
        self.assertEqual(next(r['disposition'] for r in self.plan_result()['plan'] if r['domain'] == 'homebrew-casks'), 'blocked')
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(events[-1]['data']['publication_occurred'])
        self.assertEqual(self.invoke(installer_preparations=[key])[0].returncode, 0)
        # Changed source bytes invalidate local evidence even with identical cask selection.
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text() + '\n# changed source\n')
        self.archive = self.root / 'changed-source.mbt'
        self.pack()
        changed = self.plan_result()
        self.assertEqual(next(r['disposition'] for r in changed['plan'] if r['domain'] == 'homebrew-casks'), 'blocked')
        self.assertNotEqual(changed['prepared_plan_id'], prepared['prepared_plan_id'])
        result, events = self.invoke(installer_preparations=[key])
        self.assertEqual(events[-1]['data']['code'], 'pkg_preparation_failed')
        result, events = self.invoke(selection={'categories': [], 'items': {}}, installer_preparations=[key])
        self.assertEqual(events[-1]['data']['code'], 'pkg_preparation_failed')
        # The original plan cannot admit Apply after changed metadata/source.
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(events[-1]['data']['publication_occurred'])
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())

    def test_pkg_incomplete_capture_and_conflicting_receipt_fail_closed(self):
        self.pkg_preparation_fixture()
        capabilities = {'contract': 1, 'casks': {'fixture-cask': {
            'state': 'unsupported', 'reason': 'cask_execution_requirements_unsupported', 'required': []}}}
        bundle.write_file(self.stage / 'generated/homebrew-casks.json', json.dumps(capabilities).encode())
        self.archive = self.root / 'incomplete.mbt'
        self.pack()
        first = self.plan_result()
        key = next(row['installer_preparation_id'] for row in first['plan'] if row['domain'] == 'homebrew-casks')
        self.assertEqual(self.invoke(installer_preparations=[key])[0].returncode, 0)
        prepared = self.plan_result()
        # A receipt appearing without Homebrew registration invalidates admission.
        provider = self.project / 'modules/apps/adapters/homebrew_cask.py'
        original = provider.read_text()
        provider.write_text(original.replace("present = Path(os.environ['TEST_CASK_STATE']).exists()", "present = True"))
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 2)
        self.assertFalse(events[-1]['data']['publication_occurred'])
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())
        provider.write_text(original)
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertFalse(self.plan_result()['has_executable_changes'])

    def test_pkg_without_local_payload_is_unsupported_without_download(self):
        metadata = self.cask_fixture()
        metadata['casks'][0]['artifacts'] = [
            {'pkg': ['Fixture.pkg']}, {'uninstall': [{'pkgutil': 'org.example.Fixture'}]}]
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(metadata))
        provider = self.project / 'modules/apps/adapters/homebrew_cask.py'
        fixture_observer = """
class LocalOnlyFixtureObserver(PublicObserver):
    def packages(self, selectors):
        return [{'id': value, 'present': False, 'paths': []} for value in selectors]
    def package_install_payloads(self, row, selectors):
        raise AssertionError('state inspection attempted installer download')
PublicObserver = LocalOnlyFixtureObserver
"""
        provider.write_text(provider.read_text().replace(
            "if __name__ == '__main__':", fixture_observer + "\nif __name__ == '__main__':"))
        self.pack()
        for _ in range(2):
            plan = self.plan_result()
            row = next(row for row in plan['plan'] if row['domain'] == 'homebrew-casks')
            self.assertEqual((row['disposition'], row['reason']),
                             ('blocked', 'cask_execution_requirements_unsupported'))
            self.assertTrue(any(row['status'] == 'unsupported' for row in plan['readiness']['conditions']))
        modules = ('core/common/common', 'core/config/config', 'core/verification/verification',
                   'blueprint/blueprint', 'apps/brew-casks', 'verification/verification')
        script = '\n'.join('source modules/' + module + '.sh' for module in modules)
        script += '\nverification_reset bootstrap\nverify_brew_casks\n'
        with tempfile.TemporaryFile() as records:
            environment = dict(self.environment, MACSEED_APPLICATION_EXECUTION='true',
                               BLUEPRINT_FILE=str(self.stage / 'blueprint.conf'),
                               BLUEPRINT_GENERATED_DIR=str(self.stage / 'generated'),
                               MACSEED_REPORT_FD=str(records.fileno()))
            for _ in range(2):
                result = subprocess.run(['bash', '-c', script], cwd=self.project, env=environment,
                                        pass_fds=(records.fileno(),), capture_output=True)
                self.assertEqual((result.returncode, result.stderr), (0, b''))
            records.seek(0)
            verified = [json.loads(line) for line in records if json.loads(line)['kind'] == 'verification']
        self.assertEqual(len(verified), 2)
        self.assertTrue(all((row['domain'], row['predicate'], row['conformity'], row['support']) ==
                            ('homebrew-casks', 'installed', 'unverified', 'unsupported') for row in verified))
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())
        self.assertFalse(Path(self.environment['TEST_BOUNDARY']).exists())

    def test_execution_events_changed_noop_and_detailed_records(self):
        self.vscode_fixture()
        self.pack()
        plan = self.plan_result()['prepared_plan_id']
        result, events = self.execute(plan)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual([row['sequence'] for row in events], list(range(1, len(events) + 1)))
        operations = [row['data'] for row in events if row['type'] == 'operation_record']
        self.assertTrue(any(row['item_id'] == 'publisher.fixture' and row['outcome'] == 'success' for row in operations))
        self.assertTrue(any(row['item_id'] == 'already.extension' and row['outcome'] == 'noop' for row in operations))
        lifecycle = [row['data'] for row in events if row['type'] == 'execution_event']
        self.assertTrue(any(row['domain'] == 'vscode-extensions' and row['state'] == 'started' for row in lifecycle))
        self.assertTrue(any(row['domain'] == 'vscode-extensions' and row['state'] == 'changed' for row in lifecycle))
        self.assertFalse(any(row['domain'] == 'app-store' for row in lifecycle))
        detail = events[-2]['data']['verification']['details']
        self.assertEqual(detail['status'], 'complete')
        self.assertTrue(any(row['item_id'] == 'publisher.fixture' and row['conformity'] == 'verified'
                            for row in detail['verification_records']))
        self.assertTrue(all(row['support'] == 'supported' for row in detail['verification_records']))
        next_plan = self.plan_result()['prepared_plan_id']
        _, repeated = self.execute(next_plan)
        self.assertTrue(any(row['type'] == 'execution_event' and row['data']['domain'] == 'vscode-extensions'
                            and row['data']['state'] == 'already_satisfied' for row in repeated))
        self.assertNotIn(str(self.home).encode(), result.stdout)
        self.assertNotIn(b'install_vscode_extensions', result.stdout)
        self.assertLess(len(events), 150)

    def test_detailed_execution_failure_and_mutation_risk(self):
        self.vscode_fixture()
        self.environment['TEST_EXTENSION_FAIL'] = 'true'
        self.pack()
        result, events = self.execute(self.plan_result()['prepared_plan_id'])
        self.assertEqual(result.returncode, 2)
        state = events[-1]['data']
        self.assertTrue(state['target_mutation_may_have_started'])
        failures = state['operation_failures']
        self.assertTrue(any(row['domain'] == 'vscode-extensions' and row['outcome'] == 'failure' for row in failures))
        self.assertTrue(any(row['code'] == 'operation_failed' for row in state['verification']['details']['diagnostics']))

    def test_production_record_projection_mismatch_unsupported_and_operation_separation(self):
        self.allow_application_bootstrap()
        entry = self.project / 'bootstrap.sh'
        marker = 'source modules/bootstrap/workspace/workspace.sh\n'
        entry.write_text(entry.read_text().replace(marker, marker + '''
bootstrap_workspace_folders() {
    verification_operation_hook workspace-folders Projects create success
    return 0
}
verify_workspace_folders() {
    verification_coverage workspace-folders Projects resolved unknown
    verification_record workspace-folders Projects directory mismatch supported "2026-10-01T00:00:00Z"
    verification_diagnostic "$GV_LAST_REF" confirmed_mismatch warning observation
    verification_record workspace-folders opaque-scope unsupported_fixture unverified unsupported ""
    verification_diagnostic "$GV_LAST_REF" unsupported_predicate warning scope
}
'''))
        self.pack()
        result, events = self.execute(self.plan_result()['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        state = events[-2]['data']
        self.assertEqual(state['execution_status'], 'completed')
        self.assertEqual(state['verification']['verdict'], 'differences_detected')
        details = state['verification']['details']
        self.assertTrue(any(row['outcome'] == 'success' and row['domain'] == 'workspace-folders' for row in details['operation_records']))
        self.assertEqual({row['conformity'] for row in details['verification_records']}, {'mismatch', 'unverified'})
        self.assertTrue(any(row['support'] == 'unsupported' for row in details['verification_records']))
        self.assertEqual({row['code'] for row in details['diagnostics']}, {'confirmed_mismatch', 'unsupported_predicate'})

    def test_git_scalar_restore_selection_idempotence_and_stale_plan(self):
        self.allow_application_bootstrap()
        blueprint = self.stage / 'blueprint.conf'
        selected = ['core.editor', 'init.defaultBranch', 'pull.rebase', 'user.name', 'user.email']
        blueprint.write_text(blueprint.read_text().replace('git-configuration="false"', 'git-configuration="true"')
                            .replace('[git-configuration]\n', '[git-configuration]\n' + '\n'.join(selected) + '\n'))
        bundle.write_file(self.stage / 'generated/git.conf', b'[core]\neditor = vim\n[init]\ndefaultBranch = main\n[pull]\nrebase = true\nff = only\n[user]\nname = Saved Name\nemail = saved@example.invalid\n')
        target = self.home / '.gitconfig'
        target.write_text('[core]\neditor = MACSEED_GATE_INVALID_EDITOR\n[init]\ndefaultBranch = macseed-gate-invalid\n[pull]\nrebase = true\nff = false\n[user]\nname = Current Name\nemail = current@example.invalid\n')
        self.pack()
        plan = self.plan_result()
        rows = {r['item_id']: r for r in plan['plan'] if r['domain'] == 'git-configuration'}
        self.assertEqual(rows['pull.rebase']['disposition'], 'satisfied')
        for key in selected:
            if key != 'pull.rebase': self.assertEqual(rows[key]['disposition'], 'planned')
        self.assertNotIn('pull.ff', rows)
        result, events = self.execute('0' * 64)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertIn('MACSEED_GATE_INVALID_EDITOR', target.read_text())
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        details = events[-2]['data']['verification']['details']
        self.assertTrue(all(r['conformity'] == 'verified' for r in details['verification_records'] if r['domain'] == 'git-configuration'))
        for key, expected in [('core.editor','vim'),('init.defaultBranch','main'),('user.name','Saved Name'),('user.email','saved@example.invalid'),('pull.ff','false')]:
            value = subprocess.check_output(['git','config','--file',str(target),'--get',key]).decode().strip()
            self.assertEqual(value, expected)
        second = self.plan_result()
        self.assertTrue(all(r['disposition'] == 'satisfied' for r in second['plan'] if r['domain'] == 'git-configuration'))

    def test_git_identity_profiles_restore_origins_stale_check_and_noop(self):
        self.allow_application_bootstrap()
        self.environment.update(GIT_CONFIG_NOSYSTEM='1', XDG_CONFIG_HOME=str(self.home / '.config'))
        keys = ['user.name', 'user.email', 'macseed.personalProfile', 'macseed.workProfile',
                'macseed.globalIgnore', 'alias.st']
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('git-configuration="false"', 'git-configuration="true"')
            .replace('[git-configuration]\n', '[git-configuration]\n' + '\n'.join(keys) + '\n')
            .replace('[workspace-folders]\nProjects', '[workspace-folders]\n'))
        profiles = bundle.git_contract().profiles
        raw = b'[user]\n name = Default\n email = default@example.invalid\n[macseed]\n'
        for order, role in enumerate(('work', 'personal')):
            record = [order, role.title(), '.gitconfig-' + role, role.title(), role + '@example.invalid']
            raw += b' ' + profiles.KEYS[role].split('.')[1].encode() + b' = ' + profiles.encode(record) + b'\n'
        rules = b'*.local\n'
        raw += b' globalIgnore = ' + bundle.git_contract().ignore.encode('dot', rules) + b'\n[alias]\n st = status -sb\n'
        bundle.write_file(self.stage / 'generated/git.conf', raw)
        self.pack()
        root = self.home / '.gitconfig'
        original = b'# unrelated fixture\n[color]\n ui = auto\n'
        root.write_bytes(original)
        def rows(plan):
            return {r['item_id']: r['disposition'] for r in plan['plan'] if r['domain'] == 'git-configuration'}
        subset = dict(categories=[], items={'git-configuration': [
            'restore:' + hashlib.sha256(b'git-configuration\0macseed.personalProfile').hexdigest()]})
        plan = self.plan_result(selection=subset)
        self.assertEqual(rows(plan), {keys[2]: 'planned'})
        work = self.home / '.gitconfig-work'
        personal = self.home / '.gitconfig-personal'
        personal.write_text('[user]\n name = Existing\n email = other@example.invalid\n')
        _, events = self.execute(plan['prepared_plan_id'], selection=subset)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertEqual(rows(self.plan_result(selection=subset)), {keys[2]: 'conflict'})
        self.assertEqual(root.read_bytes(), original)
        personal.unlink()
        result, events = self.execute(self.plan_result(selection=subset)['prepared_plan_id'], selection=subset)
        self.assertEqual(result.returncode, 0, events)
        # The shared publisher created one fragment and exchanged the existing root.
        # Full verification releases only the empty creation workspace.
        self.assertEqual(events[-2]['data']['verification']['verdict'], 'selected_requirements_verified')
        predecessor, = self.home.glob('.macseed-shell-predecessor-*')
        self.assertEqual((predecessor / 'swap').read_bytes(), original)
        self.assertEqual(json.loads((predecessor / 'publication.json').read_bytes())['target'], '.gitconfig')
        self.assertFalse(work.exists())
        self.assertNotIn('Default', root.read_text())
        self.assertEqual(set(bundle.git_contract().records((self.project / 'config/generated/git.conf').read_bytes())), {keys[2]})
        plan = self.plan_result()
        self.assertEqual(rows(plan), {k: 'satisfied' if k == keys[2] else 'planned' for k in keys})
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        verified = events[-2]['data']['verification']['details']['verification_records']
        self.assertEqual({r['item_id'] for r in verified if r['domain']=='git-configuration' and r['conformity']=='verified'}, set(keys))
        self.assertIn(original, root.read_bytes())
        self.assertEqual((self.home / '.gitignore_global').read_bytes(), rules)
        self.assertLess(root.read_bytes().index(b'gitdir:~/Work/'), root.read_bytes().index(b'gitdir:~/Personal/'))
        def git(repo, *args):
            return subprocess.check_output(['/usr/bin/git', '-C', str(repo), *args], env=self.environment)
        for directory in ('Personal', 'Work', 'Outside'):
            repo = self.home / directory / 'repo'
            repo.mkdir(parents=True)
            git(repo, 'init', '-q', '--template=')
            expected = 'Default' if directory == 'Outside' else directory
            origin = root if directory == 'Outside' else self.home / ('.gitconfig-' + directory.lower())
            for key, value in [('user.name', expected), ('user.email', expected.lower() + '@example.invalid')]:
                self.assertEqual(git(repo, 'config', '--null', '--show-origin', '--show-scope', '--get', key),
                                 b'global\0file:' + os.fsencode(origin) + b'\0' + value.encode() + b'\0')
        primary = self.home / 'Work/repo'
        git(primary, '-c', 'core.hooksPath=/dev/null', 'commit', '--allow-empty', '-qm', 'fixture')
        linked = self.home / 'Personal/linked'
        git(primary, '-c', 'core.hooksPath=/dev/null', 'worktree', 'add', '-q', '--detach', str(linked))
        self.assertTrue(os.fsdecode(git(linked, 'rev-parse', '--absolute-git-dir')).startswith(str(primary / '.git/worktrees')))
        self.assertEqual(git(linked, 'config', '--show-origin', '--get', 'user.email').strip(),
                         b'file:' + os.fsencode(work) + b'\twork@example.invalid')
        def check():
            req = dict(protocol_version=1, operation_id='profiles', operation='environment_compare',
                       parameters=dict(bundle_path=str(self.archive)))
            run = subprocess.run(['bash', str(self.project / 'modules/core/application-interface/core.sh')],
                                 cwd=self.project, env=self.environment, input=json.dumps(req).encode(), capture_output=True)
            self.assertEqual(run.returncode, 0, run.stdout)
            value = next(json.loads(line)['data'] for line in run.stdout.splitlines() if json.loads(line)['type']=='result')
            return {r['item_id']: r['comparison_kind'] for r in value['comparison_records'] if r['domain']=='git-configuration'}
        before = [(p.stat().st_ino, p.stat().st_mtime_ns) for p in (root, work, personal, self.home / '.gitignore_global')]
        self.assertEqual(check(), dict.fromkeys(keys, 'matching'))
        second = self.plan_result()
        self.assertEqual(rows(second), dict.fromkeys(keys, 'satisfied'))
        result, events = self.execute(second['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(before, [(p.stat().st_ino, p.stat().st_mtime_ns) for p in (root, work, personal, self.home / '.gitignore_global')])
        work.write_text('[user]\n name = Local\n email = local@example.invalid\n')
        self.assertEqual(check()[keys[3]], 'differing')
        self.assertEqual(rows(self.plan_result())[keys[3]], 'conflict')

    def test_practical_git_restore_check_and_noop(self):
        self.maxDiff = None
        self.allow_application_bootstrap()
        self.environment.update(GIT_CONFIG_NOSYSTEM='1', XDG_CONFIG_HOME=str(self.home / '.config'))
        contract = bundle.git_contract()
        prefs = contract.preferences
        alias = prefs.alias_id('alias.Équipe Paris.command')
        rows = {alias: [['alias.Équipe Paris.command', 'log --graph --oneline -12']],
                'macseed.credentials': [['credential.helper',''], ['credential.helper','osxkeychain']],
                'macseed.sequenceEditor': [['sequence.editor','vim']],
                'macseed.pagers': [['pager.log','false'],['core.pager','cat']],
                'macseed.diffTool': [['diff.tool','vimdiff'],['difftool.prompt','false']],
                'macseed.mergeTool': [['merge.tool','vimdiff'],['mergetool.keepbackup','false']],
                'macseed.signing': [['commit.gpgsign','false']]}
        items = {key:prefs.encode(value,'') for key,value in rows.items()}
        for order, scope in enumerate(('Studio','Travel','Client')):
            path = '.config/git/identities/' + scope + '.inc'
            profile = [order,scope,path,scope,scope.lower()+'@example.invalid']
            items[contract.profiles.key_for(contract.profiles.role_of(path))] = contract.profiles.encode(profile)
        paths = []
        for domain, key, path, raw in [('attributes','macseed.globalAttributes','.config/git/data/team.gitattributes',b'*.txt text=auto eol=lf\n'),
                                       ('ignore','macseed.globalIgnore','.config/git/data/team.ignore',b'*.local\n')]:
            kind = contract.ignore.relationship(str(self.home), b'1', ('~/'+path).encode(), domain)
            items[key] = contract.ignore.encode(kind,raw,domain)
            paths.append((self.home / path,raw))
        keys = set(items) | {'user.name','alias.st'}
        raw = b'[alias]\n st = status -sb\n[user]\n name = Default\n[macseed]\n'
        for key, value in items.items():
            raw += key.split('.')[1].encode() + b' = ' + value + b'\n'
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('git-configuration="false"', 'git-configuration="true"')
            .replace('[git-configuration]\n', '[git-configuration]\n' + '\n'.join(sorted(keys)) + '\n')
            .replace('[workspace-folders]\nProjects', '[workspace-folders]\n'))
        bundle.write_file(self.stage / 'generated/git.conf', raw)
        self.pack()
        root = self.home / '.gitconfig'
        initial = b'# unrelated fixture\n[color]\n ui = auto\n'
        root.write_bytes(initial)
        plan = self.plan_result()
        def states(plan):
            return {r['item_id']:r['disposition'] for r in plan['plan'] if r['domain']=='git-configuration'}
        self.assertEqual(states(plan), dict.fromkeys(keys,'planned'))
        root.write_bytes(initial + b'[sequence]\n editor = nano\n')
        _, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertEqual(states(self.plan_result())['macseed.sequenceEditor'], 'conflict')
        self.assertFalse(any(path.exists() for path,_ in paths))
        root.write_bytes(initial)
        result, events = self.execute(self.plan_result()['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        actual = contract.profiles.entries(root.read_bytes())
        self.assertEqual([v for k,v in actual if k=='credential.helper'], ['', 'osxkeychain'])
        self.assertEqual([k for k,v in actual if k.startswith('includeif.')],
                         ['includeif.gitdir:~/'+scope+'/.path' for scope in ('Studio','Travel','Client')])
        self.assertIn(initial,root.read_bytes())
        for path,raw in paths:
            self.assertEqual(path.read_bytes(),raw)
        request = dict(protocol_version=1, operation_id='practical', operation='environment_compare',
                       parameters=dict(bundle_path=str(self.archive)))
        result = subprocess.run(['bash', str(self.project / 'modules/core/application-interface/core.sh')],
            cwd=self.project, env=self.environment, input=json.dumps(request).encode(), capture_output=True)
        self.assertEqual(result.returncode,0,result.stdout)
        value = next(json.loads(l)['data'] for l in result.stdout.splitlines() if json.loads(l)['type']=='result')
        self.assertEqual({r['item_id']:r['comparison_kind'] for r in value['comparison_records']
                          if r['domain']=='git-configuration'}, dict.fromkeys(keys,'matching'))
        files = [root, *(p for p,_ in paths), *(self.home / '.config/git/identities').iterdir()]
        def stamps():
            return [(p.stat().st_ino,p.stat().st_mtime_ns) for p in files]
        before = stamps()
        second = self.plan_result()
        self.assertEqual(states(second),dict.fromkeys(keys,'satisfied'))
        result, events = self.execute(second['prepared_plan_id'])
        self.assertEqual(result.returncode,0,events)
        self.assertEqual(stamps(), before)

    def test_practical_git_narrow_restore_with_unavailable_helper(self):
        self.allow_application_bootstrap()
        self.environment.update(GIT_CONFIG_NOSYSTEM='1',XDG_CONFIG_HOME=str(self.home/'.config'))
        contract = bundle.git_contract()
        prefs = contract.preferences
        alias = prefs.alias_id('alias.record')
        key = 'macseed.credentials'
        records = {alias:prefs.encode([['alias.record','commit -am "fixture message"']],''),
                   key:prefs.encode([['credential.helper','manager']],'')}
        raw = b'[macseed]\n' + b''.join(k.split('.')[1].encode()+b' = '+v+b'\n' for k,v in records.items())
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('git-configuration="false"', 'git-configuration="true"')
            .replace('[git-configuration]\n', '[git-configuration]\n' + '\n'.join(records) + '\n')
            .replace('[workspace-folders]\nProjects','[workspace-folders]\n'))
        bundle.write_file(self.stage/'generated/git.conf',raw)
        # Force an unqualified launcher independently of installed GCM versions.
        self.environment['GIT_EXEC_PATH'] = str(self.root / 'bin')
        tool = self.root / 'bin/git-credential-manager'
        tool.write_text('#!/bin/sh\ntouch "$TEST_MUTATIONS"\n')
        tool.chmod(0o700)
        self.pack()
        plan = self.plan_result()
        rows = {r['item_id']:r for r in plan['plan'] if r['domain']=='git-configuration'}
        self.assertEqual((rows[key]['disposition'],rows[key]['reason']),('blocked','dependency_unavailable'))
        selection = dict(categories=[], items={'git-configuration': [
            'restore:' + hashlib.sha256(('git-configuration\0'+alias).encode()).hexdigest()]})
        plan = self.plan_result(selection=selection)
        self.assertEqual([r['item_id'] for r in plan['plan'] if r['domain']=='git-configuration'],[alias])
        result, events = self.execute(plan['prepared_plan_id'],selection=selection)
        self.assertEqual(result.returncode,0,events)
        root = self.home/'.gitconfig'
        self.assertEqual(contract.profiles.entries(root.read_bytes()),[('alias.record','commit -am "fixture message"')])
        self.assertFalse((self.root/'mutations').exists())
        root.write_text('[alias]\n record = status\n')
        rows = [r for r in self.plan_result(selection=selection)['plan'] if r['domain']=='git-configuration']
        self.assertEqual(rows[0]['disposition'],'conflict')
        self.assertEqual(root.read_text(),'[alias]\n record = status\n')

    def test_everyday_git_restore_check_stale_and_repeat(self):
        self.allow_application_bootstrap()
        self.environment.update(GIT_CONFIG_NOSYSTEM='1', XDG_CONFIG_HOME=str(self.home / '.config'))
        keys = ['alias.st', 'fetch.prune', 'macseed.globalIgnore']
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('git-configuration="false"', 'git-configuration="true"')
            .replace('[git-configuration]\n', '[git-configuration]\n' + '\n'.join(keys) + '\n')
            .replace('[workspace-folders]\nProjects', '[workspace-folders]\n'))
        raw = b'# fixture rules\r\n*.cache\n!important.cache'
        record = bundle.git_contract().ignore.encode('dot', raw)
        bundle.write_file(self.stage / 'generated/git.conf',
            b'[fetch]\n prune = true\n[alias]\n st = status -sb\n[macseed]\n globalIgnore = ' + record + b'\n')
        target = self.home / '.gitconfig'
        def config(value):
            target.write_text('[fetch]\n prune = ' + value + '\n[alias]\n unrelated = status\n')
        config('false')
        self.pack()
        subset = dict(categories=[], items={'git-configuration': [
            'restore:' + hashlib.sha256(b'git-configuration\0alias.st').hexdigest()]})
        narrow = self.plan_result(selection=subset)
        result, events = self.execute(narrow['prepared_plan_id'], selection=subset)
        self.assertEqual(result.returncode, 0, events)
        actual = (self.project / 'config/generated/git.conf').read_bytes()
        self.assertEqual(bundle.git_contract().records(actual), {'alias.st': b'status -sb'})
        self.assertFalse((self.home / '.gitignore_global').exists())
        self.assertIn('prune = false', target.read_text())
        config('false')
        plan = self.plan_result()
        def rows(plan):
            return {r['item_id']: r['disposition'] for r in plan['plan'] if r['domain'] == 'git-configuration'}
        self.assertEqual(rows(plan), dict.fromkeys(keys, 'planned'))
        config('off')  # Still planned. Private observation binds the actual direct value.
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        ignore = self.home / '.gitignore_global'
        self.assertFalse(ignore.exists())
        plan = self.plan_result()
        ignore.write_bytes(b'preserve my rules\n')
        _, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertEqual(rows(self.plan_result())['macseed.globalIgnore'], 'conflict')
        self.assertEqual(ignore.read_bytes(), b'preserve my rules\n')
        ignore.unlink()
        result, events = self.execute(self.plan_result()['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        details = events[-2]['data']['verification']['details']
        self.assertEqual({r['item_id']: r['conformity'] for r in details['verification_records']
                          if r['domain'] == 'git-configuration'}, dict.fromkeys(keys, 'verified'))
        ignore_row = next(r for r in details['verification_records'] if r['item_id'] == 'macseed.globalIgnore')
        self.assertEqual(ignore_row['predicate'], 'configuration_matches')
        self.assertEqual(ignore.read_bytes(), raw)
        self.assertEqual(stat.S_IMODE(ignore.stat().st_mode), 0o600)
        self.assertIn('unrelated = status', target.read_text())
        self.assertNotIn('globalIgnore', target.read_text())
        self.assertNotIn(record, result.stdout + result.stderr)
        def check():
            request = dict(protocol_version=1, operation_id='git-check', operation='environment_compare',
                           parameters=dict(bundle_path=str(self.archive)))
            result = subprocess.run(['bash', str(self.project / 'modules/core/application-interface/core.sh')],
                cwd=self.project, env=self.environment, input=json.dumps(request).encode(), capture_output=True)
            self.assertEqual(result.returncode, 0, result.stdout)
            report = next(json.loads(line)['data'] for line in result.stdout.splitlines() if json.loads(line)['type'] == 'result')
            return {r['item_id']: r['comparison_kind'] for r in report['comparison_records'] if r['domain'] == 'git-configuration'}
        before = [(p.stat().st_ino, p.stat().st_mtime_ns) for p in (ignore, target)]
        self.assertEqual(check(), dict.fromkeys(keys, 'matching'))
        second = self.plan_result()
        self.assertEqual(rows(second), dict.fromkeys(keys, 'satisfied'))
        result, events = self.execute(second['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(before, [(p.stat().st_ino, p.stat().st_mtime_ns) for p in (ignore, target)])
        ignore.write_bytes(raw + b'\n')
        self.assertEqual(check()['macseed.globalIgnore'], 'differing')

    def test_git_restore_has_typed_operation_and_verified_conformity(self):
        self.allow_application_bootstrap()
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('git-configuration="false"', 'git-configuration="true"')
                             .replace('[git-configuration]\n', '[git-configuration]\nuser.name\n'))
        bundle.write_file(self.stage / 'generated/git.conf', b'[user]\nname = PRIVATE_SOURCE_IDENTITY\n')
        target = self.home / '.gitconfig'
        target.write_text('[user]\nname = PRIVATE_TARGET_IDENTITY\n')
        self.pack()
        result, events = self.execute(self.plan_result()['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        details = events[-2]['data']['verification']['details']
        self.assertTrue(any(row['domain'] == 'git-configuration' and row['outcome'] == 'success' for row in details['operation_records']))
        self.assertTrue(any(row['domain'] == 'git-configuration' and row['conformity'] == 'verified'
                            for row in details['verification_records']))
        self.assertIn('PRIVATE_SOURCE_IDENTITY', target.read_text())
        for private in (b'PRIVATE_SOURCE_IDENTITY', b'PRIVATE_TARGET_IDENTITY'):
            self.assertNotIn(private, result.stdout + result.stderr)

    def test_verification_summary_rejects_contradictory_evidence(self):
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        from execution import verified_summary
        row = dict(domain='workspace-folders', item_id='Projects', predicate='directory',
                   record_id='v:0', conformity='verified', support='supported', observed_at='2026-10-01T00:00:00Z')
        coverage = dict(domain=row['domain'], item_id=row['item_id'], record_id='c:0',
                        disposition='resolved', source_status='unknown')
        details = dict(status='complete', verification_records=[row], coverage_records=[coverage], diagnostics=[])
        good = b'v1\tcomplete\tselected_requirements_verified\t1\t1\t0\t0\t0\t0\t0\t0\t0\n'
        summary = verified_summary(good, details, set())
        self.assertEqual((summary['verified_count'], summary['unsupported_count']), (1, 0))
        for bad in (good[:-1], good + good, good + b'\x00', good.replace(b'complete', b'other'),
                    good.replace(b'complete', b'incomplete'), good.replace(b'selected_requirements_verified', b'unknown'),
                    good.replace(b'\t1\t1\t0', b'\t5\t1\t2'), good.replace(b'\t1\t1\t0', b'\t2\t2\t0'),
                    good[:-2] + b'-1\n', good[:-2] + b'8193\n', good[:-2] + b'9' * 4096 + b'\n'):
            with self.subTest(frame=bad[:100]):
                self.assertIsNone(verified_summary(bad, details, set()))
        for update in (dict(status='truncated'), dict(status='partial'), dict(verification_records=[]),
                       dict(coverage_records=[dict(coverage, disposition='unresolved')]),
                       dict(diagnostics=[dict(code='input_changed', severity='error')])):
            self.assertIsNone(verified_summary(good, dict(details, **update), set()))
        for update in (dict(support='unsupported'), dict(conformity='mismatch'), dict(observed_at=None),
                       dict(predicate='identity_set_matches_package'), dict(predicate=''),
                       dict(domain='secure-ssh-identities', predicate='identity_pair_matches_package')):
            self.assertIsNone(verified_summary(good, dict(details, verification_records=[dict(row, **update)]), set()))
        duplicate = dict(details, verification_records=[row, dict(row, record_id='v:6')])
        self.assertIsNone(verified_summary(good.replace(b'\t1\t1\t', b'\t2\t2\t'), duplicate, set()))
        self.assertIsNone(verified_summary(good, details, {('opaque:missing', 'verified', row['observed_at'])}))
        contradicted = dict(details, diagnostics=[dict(record_id='v:0', severity='warning', code='confirmed_mismatch')])
        self.assertIsNone(verified_summary(good[:-8] + b'1\t0\t0\t0\n', contradicted, set()))

    def test_settings_publication_requires_ordered_receipts(self):
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        from reporting import project
        operation = ['operation', 'o:0', 'vscode-settings', 'settings.json', 'replace_with_backup',
                     'failure', 'vscode_settings_verification_uncertain', '']
        for steps in ('target_published', 'backup_attempt target_attempt', 'target_attempt backup_published',
                      'directory_created ' * 5 + 'target_attempt', 'postcheck_failed',
                      'target_attempt target_published postcheck_failed target_attempt', 'backup_attempt backup_attempt'):
            with self.subTest(steps=steps), self.assertRaises(ValueError):
                project(operation + [steps])
        steps = 'target_attempt target_published postcheck_failed'
        self.assertEqual(project(operation + [steps])['publication_steps'], steps)

    def test_verification_pipe_ambiguous_owner_and_damage(self):
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        from execution import OwnedBootstrap
        root = self.root / 'summary-child'
        root.mkdir()
        script = root / 'bootstrap.sh'
        script.write_text('''#!/usr/bin/env python3
import os
from pathlib import Path
os.write(int(os.environ['MACSEED_REPORT_FD']), Path('rows').read_bytes())
os.write(int(os.environ['MACSEED_VERIFICATION_FD']), Path('summary').read_bytes())
''')
        script.chmod(0o700)
        row = dict(kind='verification', domain='workspace-folders', item_id='Projects', predicate='directory',
                   record_id='v:0', conformity='verified', support='supported', observed_at='2026-10-01T00:00:00Z')
        wire = json.dumps(row).encode() + b'\n'
        summary = b'v1\tcomplete\tselected_requirements_verified\t1\t1\t0\t0\t0\t0\t0\t0\t0\n'
        complete = b'{"kind":"details_complete"}\n'
        invalid = 'verification_summary_invalid'
        finding = dict(kind='diagnostic', record_id='v:0', code='confirmed_mismatch', phase='observation', severity='warning')
        for extra, frame, marker, reason in (
                (json.dumps(dict(row, item_id='second')).encode() + b'\n' + json.dumps(finding).encode() + b'\n',
                 summary, complete, invalid),
                (json.dumps(dict(finding, record_id='v:6')).encode() + b'\n', summary, complete, invalid),
                (b'{"kind":"coverage","kind":"details_complete"}\n', summary, complete, invalid),
                (wire.replace(b'2026-10', b'2026-14').replace(b'v:0', b'v:6'), summary, complete, invalid),
                (b'', summary[:-1], complete, invalid),
                (b'', b'', complete, 'verification_summary_missing'),
                (b'', summary, b'', 'verification_evidence_incomplete')):
            with self.subTest(extra=extra, frame=frame, marker=marker):
                (root / 'rows').write_bytes(wire + extra + marker)
                (root / 'summary').write_bytes(frame)
                emitted = []
                child = OwnedBootstrap(root, self.environment, on_record=lambda kind, value: emitted.append((kind, value)))
                self.assertEqual(child.wait(), 0)
                self.assertIsNone(child.verification)
                self.assertEqual(child.verification_issue, reason)
                self.assertEqual(len(child.details['verification_records']), 1)
                self.assertEqual(emitted, [('verification', child.details['verification_records'][0])])

    def test_verification_recovery_requires_consistent_requirement_evidence(self):
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        sys.path.insert(0, str(ROOT / 'modules/shell'))
        import execution
        import external_state
        import sources

        # Exercise the actual private pipes, traversal proof and owned collection.
        # Only the two final release actions are observers, even on the positive path.
        script = self.root / 'bootstrap.sh'
        script.write_text('''#!/usr/bin/env python3
import os
from pathlib import Path
Path(os.environ['MACSEED_ITEM_STATE_DIR'], 'execution-complete').touch(mode=0o600)
os.write(int(os.environ['MACSEED_REPORT_FD']), Path('rows').read_bytes())
os.write(int(os.environ['MACSEED_VERIFICATION_FD']), Path('summary').read_bytes())
''')
        script.chmod(0o700)
        row = dict(kind='verification', domain='workspace-folders', item_id='Projects', predicate='directory',
                   record_id='v:0', conformity='verified', support='supported', observed_at='2026-10-01T00:00:00Z')
        coverage = dict(kind='coverage', domain=row['domain'], item_id=row['item_id'], record_id='c:0',
                        disposition='resolved', source_status='unknown')
        absent = dict(coverage, disposition='no_requirement', source_status='observed_absent')
        scope = dict(coverage, domain='shell-zsh', item_id='scope', record_id='c:4', source_status='partial')
        activation = dict(kind='diagnostic', record_id='c:4', code='shell_activation_unknown', phase='scope', severity='info')
        mismatch = dict(kind='diagnostic', record_id='v:0', code='confirmed_mismatch', phase='observation', severity='warning')
        postcheck = dict(kind='operation', record_id='o:0', domain='vscode-settings', item_id='settings.json',
                         action='replace_with_backup', outcome='success', reason=None,
                         publication_steps='target_attempt target_published postcheck_failed')
        good = b'v1\tcomplete\tselected_requirements_verified\t1\t1\t0\t0\t0\t0\t0\t0\t0\n'
        different = b'v1\tcomplete\tdifferences_detected\t1\t0\t1\t0\t0\t1\t0\t0\t0\n'

        def collect(rows, frame=good, *, complete=True, verdict=None):
            home = Path(tempfile.mkdtemp(dir=self.root)).resolve()
            with external_state.Lifecycle(home) as previous:
                predecessor = dict(previous.value, contract=2, state='collected',
                                   quiescence_confirmed=True, target=previous.target)
                external_state.journal(None, predecessor, previous.directory_fd)
            if complete:
                rows = [*rows, dict(kind='details_complete')]
            (self.root / 'rows').write_text(''.join(json.dumps(value) + '\n' for value in rows))
            (self.root / 'summary').write_bytes(frame)
            lease = external_state.Lifecycle(home).reserve(external_state.digest(predecessor))
            with lease, patch.object(lease, 'finish', return_value=True) as finish, \
                    patch.object(sources, 'release_empty_creations', return_value=True) as release:
                archive = external_state.directory(home) / ('recovery-' + predecessor['owner'] + '.json')
                before = archive.read_bytes()
                child = execution.OwnedBootstrap(self.root, dict(self.environment, HOME=str(home)), recovery_lease=lease)
                self.assertEqual(child.wait(), 0)
                self.assertTrue(child.independent_work_completed)
                self.assertFalse(child.unknown_consequences)
                self.assertEqual(archive.read_bytes(), before)
                self.assertEqual(len(child.details['verification_records']), 1)
                self.assertEqual(child.details['verification_records'][0]['conformity'], rows[0]['conformity'])
                if postcheck in rows:
                    self.assertTrue(child.details['operation_records'][0]['target_published'])
                verified = verdict == 'selected_requirements_verified'
                finish.assert_called_once_with(True, cask=None, verified=verified, traversed=verdict is not None)
                self.assertEqual(release.call_count, int(verified))
                if verdict is not None:
                    self.assertIsNone(child.verification_issue)
                    self.assertEqual(child.verification['verdict'], verdict)
                else:
                    self.assertIsNone(child.verification)
                    self.assertEqual(child.verification_issue, 'verification_summary_invalid' if complete
                                     else 'verification_evidence_incomplete')

        collect([row, coverage], verdict='selected_requirements_verified')
        collect([row, coverage, scope, activation, dict(absent, domain='ssh-configuration', item_id='scope',
                                                      record_id='c:8')], verdict='selected_requirements_verified')
        collect([dict(row, conformity='mismatch'), coverage, mismatch], different, verdict='differences_detected')
        collect([row, coverage], good.replace(b'\t1\t1', b'\t5\t1'))
        collect([row, coverage], complete=False)
        for case, rows in (
                ('absent', [row, absent]),
                ('contradictory coverage', [row, coverage, dict(absent, record_id='c:4')]),
                ('duplicate coverage', [row, coverage, dict(coverage, record_id='c:4')]),
                ('missing coverage', [row]),
                ('wrong owner', [row, dict(coverage, item_id='Other')]),
                ('missing predicate', [row, coverage, dict(coverage, item_id='Other', record_id='c:4')]),
                ('wrong predicate', [dict(row, predicate='installed'), coverage]),
                ('unknown predicate', [dict(row, predicate='unrecognized'), coverage]),
                ('false information', [row, coverage, dict(mismatch, severity='info')]),
                ('wrong scope', [row, coverage, dict(activation, record_id='c:0')]),
                ('wrong phase', [row, coverage, scope, dict(activation, phase='observation')]),
                ('failed postcheck', [row, coverage, postcheck])):
            with self.subTest(case=case):
                collect(rows)

    def test_verification_summary_resolved_scopes_and_predicate_sets(self):
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        from execution import verified_summary
        from reporting import item

        def verify(domain, item_id, predicates, source='unknown', *, pair=False, extra=(), unresolved=0):
            rows = [dict(domain=domain, item_id=item_id, predicate=predicate, record_id='v:' + str(6 * i),
                         conformity='verified', support='supported', observed_at='2026-10-01T00:00:00Z')
                    for i, predicate in enumerate(predicates)]
            coverage = dict(domain=domain, item_id=item_id, record_id='c:0',
                            disposition='resolved', source_status=source)
            details = dict(status='complete', verification_records=rows, coverage_records=[coverage, *extra], diagnostics=[])
            verdict = 'incomplete' if unresolved else 'selected_requirements_verified'
            frame = ('v1\tcomplete\t%s\t%d\t%d\t0\t0\t%d\t0\t0\t0\t0\n' %
                     (verdict, len(rows), len(rows), unresolved)).encode()
            receipt = {(item_id, 'verified', rows[0]['observed_at'])} if pair else set()
            return verified_summary(frame, details, receipt)

        for domain, subject, predicate in (
                ('homebrew-packages', 'fixture', 'installed'), ('homebrew-casks', 'fixture', 'installed'),
                ('app-store', '1234', 'installed'), ('vscode-extensions', 'example.tool', 'installed'),
                ('macos-screenshots', 'destination', 'directory'), ('macos-finder', 'key', 'stored_preference'),
                ('workspace-folders', 'Projects', 'directory'), ('vscode-workspaces', 'descriptor', 'folder_relationships'),
                ('git-configuration', 'user.name', 'direct_global_value'), ('git-configuration', 'macseed.globalIgnore', 'configuration_matches'),
                ('vscode-settings', 'settings.json', 'file_content'), ('git-repositories', 'repo', 'topology')):
            with self.subTest(domain=domain, predicate=predicate):
                self.assertIsNotNone(verify(domain, subject, [predicate]))
                self.assertIsNone(verify(domain, subject, [predicate], 'observed_absent'))
                self.assertIsNone(verify(domain, subject, [predicate], 'unobserved'))
        legacy = ['worktree', 'origin', 'branch']
        self.assertEqual(verify('git-repositories', 'repo', legacy)['verified_count'], 3)
        self.assertIsNone(verify('git-repositories', 'repo', legacy[:-1]))
        self.assertIsNone(verify('git-repositories', 'repo', [*legacy, 'topology']))

        for key in ('user.name', 'alias.st', 'macseed.globalIgnore', 'macseed.workProfile',
                    'macseed.alias-example-' + 'a' * 24, 'macseed.profile-example-' + 'a' * 24):
            with self.subTest(git=key):
                direct = verify('git-configuration', key, ['direct_global_value'])
                compound = verify('git-configuration', key, ['configuration_matches'])
                self.assertEqual((direct is not None, compound is not None),
                                 (not key.startswith('macseed.'), key.startswith('macseed.')))
        legacy_shell = item('shell-zsh', '.zshrc')
        self.assertIsNotNone(verify('shell-zsh', legacy_shell, ['file_content'], 'observed_present'))
        self.assertIsNone(verify('shell-zsh', legacy_shell, ['installed'], 'observed_present'))
        for kind, predicate in (('alias', 'alias_definition'), ('alias', 'alias_recovery'),
                                ('script', 'script_file'), ('function', 'function_definition'),
                                ('variable', 'variable_declaration'), ('path-operation', 'path_operation'),
                                ('setting', 'setting_declaration'), ('starship-config', 'starship_configuration'),
                                ('initializer', 'initializer_declaration'), ('fzf-init', 'initializer_declaration'),
                                ('zoxide-init', 'initializer_declaration'), ('starship-init', 'initializer_declaration')):
            with self.subTest(shell=kind, predicate=predicate):
                subject = 'shell-' + kind + ':' + 'a' * 64
                wrong = 'alias_recovery' if kind != 'alias' else 'function_definition'
                self.assertIsNotNone(verify('shell-zsh', subject, [predicate], 'observed_present'))
                self.assertIsNone(verify('shell-zsh', subject, [wrong], 'observed_present'))
        for domain, subject, predicate in (
                ('shell-zsh', 'shell-setting:' + 'b' * 64, 'setting_declaration'),
                ('ssh-configuration', 'config', 'supported_config_match'),
                ('macos-screenshots', 'destination', 'directory'), ('macos-dock', 'key', 'stored_preference')):
            for disposition, source in (('no_requirement', 'observed_absent'), ('excluded', 'unknown')):
                with self.subTest(scope=domain, disposition=disposition):
                    scope = dict(domain=domain, item_id='scope', record_id='c:4',
                                 disposition=disposition, source_status=source)
                    self.assertIsNone(verify(domain, subject, [predicate], 'observed_present', extra=[scope]))
        for domain, predicate in (('workspace-folders', 'directory'), ('homebrew-packages', 'installed')):
            self.assertIsNotNone(verify(domain, 'scope', [predicate]))
            excluded = dict(domain=domain, item_id='scope', record_id='c:4', disposition='excluded', source_status='unknown')
            self.assertIsNotNone(verify(domain, 'other', [predicate], extra=[excluded]))

        ssh = ('ssh-configuration', 'config', ['supported_config_match'])
        references = dict(domain='ssh-configuration', item_id='identity-references', record_id='c:4',
                          disposition='resolved', source_status='observed_present')
        # A configuration-only observation supplies metadata without counting a key.
        self.assertEqual(verify(*ssh, 'observed_present', extra=[references])['verified_count'], 1)
        self.assertIsNone(verify('workspace-folders', 'Projects', ['directory'], extra=[references]))
        self.assertIsNone(verify('ssh-configuration', 'identity-references',
                                 ['identity_references_qualified'], 'observed_present'))
        self.assertIsNone(verify(*ssh, 'partial'))
        excluded = dict(references, item_id='excluded-profiles', disposition='unresolved', source_status='partial')
        self.assertEqual(verify(*ssh, 'partial', extra=[excluded], unresolved=1)['verdict'], 'incomplete')
        key = ('secure-ssh-identities', 'key', ['identity_pair_matches_package'], 'observed_present')
        self.assertIsNone(verify(*key))
        self.assertEqual(verify(*key, pair=True)['verified_count'], 1)

    def test_verification_summary_invalid_preserves_operation_and_predecessor(self):
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        import external_state
        self.allow_application_bootstrap()
        self.pack()
        with patch.dict(os.environ, HOME=str(self.home)):
            with external_state.Lifecycle(self.home) as owner:
                predecessor = dict(owner.value, contract=2, state='collected',
                                   quiescence_confirmed=True, target=owner.target)
                external_state.journal(None, predecessor, owner.directory_fd)
        plan = self.plan_result()
        self.assertEqual(plan['readiness']['operation_recovery'], dict(eligible=True, reason='operation_collected'))
        # Corrupt only the private summary, after the real complete detail marker.
        producer = self.project / 'modules/core/verification/verification.sh'
        source = producer.read_text()
        needle = '    application_record complete\n'
        self.assertEqual(source.count(needle), 1)
        fired = self.root / 'summary-original'
        self.environment['TEST_SUMMARY_ORIGINAL'] = str(fired)
        producer.write_text(source.replace(needle, needle + '''
    printf '%s %s %s %s' "$GV_VERDICT" "$GV_TOTAL" "$GV_VERIFIED" "$GV_MISMATCH" >"$TEST_SUMMARY_ORIGINAL"
    GV_TOTAL=5 GV_VERIFIED=1 GV_MISMATCH=2
'''))
        proc, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(fired.read_text(), 'Selected requirements verified 1 1 0')
        self.assertEqual((proc.returncode, events[-1]['type']), (0, 'completed'), events)
        state = events[-2]['data']
        self.assertEqual(state['bootstrap_status'], 'success')
        self.assertTrue(state['publication_occurred'])
        self.assertTrue(state['independent_work_completed'])
        verification = state['verification']
        self.assertEqual((verification['status'], verification['verdict'], verification['reason']),
                         ('unavailable', 'incomplete', 'verification_summary_invalid'))
        self.assertNotIn('selected_count', verification)
        self.assertEqual(verification['details']['status'], 'complete')
        self.assertEqual([row['conformity'] for row in verification['details']['verification_records']], ['verified'])
        archive = external_state.directory(self.home) / ('recovery-' + predecessor['owner'] + '.json')
        self.assertEqual(json.loads(archive.read_bytes()), predecessor)

    def test_reporting_live_drain_bound_and_privacy(self):
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        import execution
        from reporting import opaque, project
        self.assertNotIn('user:SECRET', json.dumps(project(['operation', 'o:0', 'git-repositories',
                              'https://user:SECRET@example.test/private', 'clone', 'failure', 'operation_failed'])))
        self.assertNotIn('SECRET_COMMAND', json.dumps(project(['diagnostic', 'run', 'SECRET_COMMAND', 'error', 'apply'])))
        fixture = self.root / 'report-child'
        fixture.mkdir()
        script = fixture / 'bootstrap.sh'
        script.write_text('''#!/usr/bin/env python3
import json, os
fd = int(os.environ['MACSEED_REPORT_FD'])
for index in range(8300):
    row = {'kind':'operation','record_id':str(index),'domain':'workspace-folders',
           'item_id':'Projects','action':'create','outcome':'noop','reason':None}
    os.write(fd, (json.dumps(row)+'\\n').encode())
os.write(fd, b'{"kind":"details_complete"}\\n')
''')
        script.chmod(0o700)
        records = []
        child = execution.OwnedBootstrap(fixture, self.environment, on_record=lambda kind, row: records.append(row))
        self.assertEqual(child.wait(), 0)
        self.assertLessEqual(len(records), 8192)
        self.assertEqual(child.details['status'], 'truncated')
        self.assertEqual(len(child.details['operation_records']), 8192)
        self.assertEqual(opaque('private-name'), opaque('private-name'))

    def test_execute_process_observer_failure_is_not_bundle_unavailable(self):
        self.pack()
        plan = self.plan_result()
        copied = self.project / 'modules/core/application-interface/execution.py'
        marker = self.root / 'process-observer-fault-fired'
        # Replace only execution's imported dependency. Other Preview/readiness
        # observers remain real; this call is the pre-Bootstrap admission check.
        copied.write_text(copied.read_text() + '\ndef process_table():\n'
            f'    Path({str(marker)!r}).write_text("pre-bootstrap")\n'
            '    raise PermissionError("fixture process inspection denied")\n')
        launched = self.root / 'bootstrap-launched'
        entry = self.project / 'bootstrap.sh'
        entry.write_text('#!/bin/bash\n'
            f'if [[ "$1" == --bootstrap ]]; then touch "{launched}"; exit 99; fi\n' + entry.read_text())
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(marker.read_text(), 'pre-bootstrap')
        self.assertFalse(launched.exists())
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data']['code'], 'process_observation_unavailable')
        self.assertFalse(events[-1]['data']['unknown_consequences'])
        self.assertNotIn('operation_recovery', self.plan_result()['readiness'])
        self.assertTrue(events[-1]['data']['publication_occurred'])
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])
        self.assertEqual(events[-1]['data']['bootstrap_status'], 'not_started')

    def assert_preview_drift(self, before, key):
        result, events = self.execute(before['prepared_plan_id'])
        failure = events[-1]['data']
        self.assertEqual((result.returncode, failure.get('code')), (2, 'stale_plan'), events)
        self.assertFalse(failure['publication_occurred'])
        self.assertFalse(failure['target_mutation_may_have_started'])
        validation = failure['plan_validation']
        self.assertEqual(validation['expected_id'], before['prepared_plan_id'])
        self.assertNotEqual(validation['expected_id'], validation['recomputed_id'])
        # V1 sends just the expected ID. Only the client has the original components.
        with self.subTest(component=key, baseline='absent'):
            self.assertEqual((failure['freshness_check'], failure['delta_class'], failure['evidence_status']),
                             ('prepared_plan_id', 'unclassified', 'unavailable'))
        with self.subTest(component=key, baseline='held'):
            old, new = before['plan_diagnostics'], validation['components']
            self.assertEqual(set(old), set(new))
            self.assertEqual({name for name in old if old[name] != new[name]}, {key})
            for value in (old[key], new[key]):
                self.assertRegex(value, r'^[0-9a-f]{64}$')
            self.assertNotIn(str(self.home), json.dumps(validation))

    def assert_preview_recheck(self, before, check, domain, code='preview_failed'):
        result, events = self.execute(before['prepared_plan_id'])
        failure = events[-1]['data']
        self.assertEqual((result.returncode, failure.get('code')), (2, code), events)
        self.assertFalse(failure['publication_occurred'])
        self.assertFalse(failure['target_mutation_may_have_started'])
        self.assertEqual(tuple(failure.get(key) for key in
            ('failure_class', 'freshness_check', 'domain', 'delta_class', 'evidence_status')),
            ('freshness', check, domain, 'changed', 'available'))

    def test_shell_preview_freshness_evidence(self):
        target = self.home / '.zshrc'
        target.write_text("alias zebra='ls -la'\n")
        contract = bundle.shell_contract().source_contract()
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('shell-zsh="false"', 'shell-zsh="true"'))
        bundle.write_file(self.stage / 'generated/shell/zshrc.snapshot', contract.encode(contract.capture(str(self.home))))
        self.pack()
        before = self.plan_result()
        self.assertEqual(self.plan_result()['plan_diagnostics'], before['plan_diagnostics'])
        # An unrelated edit leaves the selected alias and its plan row unchanged.
        target.write_text(target.read_text() + '# private unrelated edit\n')
        edited = target.read_bytes()
        self.assert_preview_drift(before, 'shell_observation')
        self.assertEqual(target.read_bytes(), edited)
        # A change *within* recomputation is proven even without client evidence.
        current = self.plan_result()
        copied = self.project / 'modules/core/application-interface/core.py'
        original = copied.read_text()
        boundary = '            current_shell_evidence = '
        self.assertEqual(original.count(boundary), 1)
        copied.write_text(original.replace(boundary,
            '            with (Path.home() / ".zshrc").open("a") as f: f.write("# recheck\\n")\n' + boundary))
        with self.subTest(operation='execute'):
            self.assert_preview_recheck(current, 'shell_observation', 'shell-zsh')
        self.assertEqual(target.read_bytes(), edited + b'# recheck\n')
        with self.subTest(operation='prepare'):
            result, events = self.invoke()
            failure = events[-1]['data']
            self.assertEqual((result.returncode, failure.get('code')), (2, 'preview_failed'), events)
            self.assertEqual((failure.get('freshness_check'), failure.get('domain')), ('shell_observation', 'shell-zsh'))
            self.assertNotIn('private unrelated edit', json.dumps(events))

    def test_shell_preview_rechecks_selected_installed_formula(self):
        # A typed script needs no parser or execution. A matching selected
        # formula forces the separate recheck before dropping pending providers.
        self.select_formula()
        self.formula_cli()
        brew = self.root / 'bin/brew'
        brew.write_text(brew.read_text().replace('exit 0', 'echo fzf'))
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('fixture-formula', 'fzf')
                             .replace('shell-zsh="false"', 'shell-zsh="true"'))
        (self.stage / 'generated/brew-packages.conf').write_text('fzf\n')
        state = bundle.shell_state_contract()
        script = dict(path='Scripts/independent', text='#!/bin/sh\n:;\n', mode=0o600, managed=False)
        value = state.with_scripts(state.assemble([], [], [], [], {}), [script])
        encoded, payloads = state.encode(value)
        for name, data in {state.SNAPSHOT: encoded, **payloads}.items():
            bundle.write_file(self.stage / name, data)
        target = self.home / script['path']
        target.parent.mkdir(mode=0o700)
        target.write_text(script['text'])
        target.chmod(0o600)
        self.pack()
        before = self.plan_result()
        self.assertTrue(any(row['item_id'] == 'fzf' and row['disposition'] == 'satisfied' for row in before['plan']))
        copied = self.project / 'modules/core/application-interface/core.py'
        original = copied.read_text()
        boundary = '            if contract.plan(function_value, '
        self.assertEqual(original.count(boundary), 1)
        copied.write_text(original.replace(boundary,
            '            with (Path.home() / "Scripts/independent").open("a") as f: f.write("# recheck\\n")\n' + boundary))
        with self.subTest(operation='execute'):
            self.assert_preview_recheck(before, 'shell_observation', 'shell-zsh')
        self.assertEqual(target.read_text(), script['text'] + '# recheck\n')

    def test_settings_and_git_preview_freshness_evidence(self):
        self.environment.update(GIT_CONFIG_NOSYSTEM='1', XDG_CONFIG_HOME=str(self.home / '.config'))
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('vscode-settings="false"', 'vscode-settings="true"')
            .replace('git-configuration="false"', 'git-configuration="true"')
            .replace('[git-configuration]\n', '[git-configuration]\nuser.name\n'))
        bundle.write_file(self.stage / 'generated/vscode/settings.json', b'{"editor.fontSize":12}\n')
        bundle.write_file(self.stage / 'generated/git.conf', b'[user]\nname = Saved\n')
        settings = self.home / 'Library/Application Support/Code/User/settings.json'
        settings.parent.mkdir(parents=True)
        settings.write_text('{}\n')
        settings.chmod(0o600)
        git = self.home / '.gitconfig'
        git.write_text('[user]\nname = Current\n')
        self.pack()
        for key, target, edit in (('settings_observation', settings, '{"editor.fontSize":10}\n'),
                                  ('git_observation', git, '[user]\nname = Changed\n')):
            with self.subTest(key=key):
                before = self.plan_result()
                self.assertEqual(self.plan_result()['plan_diagnostics'], before['plan_diagnostics'])
                target.write_text(edit)
                self.assert_preview_drift(before, key)
                self.assertEqual(target.read_text(), edit)

    def test_private_preview_freshness_components(self):
        self.pack()
        keys = ('operation_predecessor', 'cask_predecessor', 'ssh_identity_dependencies',
                'ssh_approvals', 'secure_destinations')
        # Isolate private inputs at the plan-identity boundary. Do not grant
        # approvals, unlock a key or create an actual pending operation.
        absent = self.plan_result()
        self.assertTrue(set(keys).isdisjoint(absent['plan_diagnostics']))
        copied = self.project / 'modules/core/application-interface/core.py'
        original = copied.read_text()
        boundary = '        summary["prepared_plan_id"] = '
        self.assertEqual(original.count(boundary), 1)
        copied.write_text(original.replace(boundary,
            '        identity.update(json.loads(os.environ["TEST_PRIVATE_COMPONENTS"]))\n' + boundary))
        initial = {key: hashlib.sha256(key.encode()).hexdigest() for key in keys}
        self.environment['TEST_PRIVATE_COMPONENTS'] = json.dumps(initial)
        before = self.plan_result()
        self.assertEqual(self.plan_result()['plan_diagnostics'], before['plan_diagnostics'])
        for key in keys:
            with self.subTest(key=key):
                self.environment['TEST_PRIVATE_COMPONENTS'] = json.dumps(dict(initial, **{key: 'e' * 64}))
                self.assert_preview_drift(before, key)
                self.assertNotIn(initial[key], json.dumps(before))

    def test_predecessor_preview_rechecks(self):
        self.pack()
        before = self.plan_result()
        self.assertEqual(self.plan_result()['prepared_plan_id'], before['prepared_plan_id'])
        copied = self.project / 'modules/core/application-interface/core.py'
        original = copied.read_text()
        for boundary, variable, domain in (
                ('        if external_state.inspect(include_completed_owner=True) != ', 'observed_owner', 'orchestration'),
                ('        if homebrew_lifecycle.resource_binding() != cask_binding:', 'cask_binding', 'homebrew-casks')):
            with self.subTest(domain=domain):
                self.assertEqual(original.count(boundary), 1)
                copied.write_text(original.replace(boundary, f'        {variable} = "e" * 64\n' + boundary))
                self.assert_preview_recheck(before, 'recovery', domain)
        # Admission revalidates the Cask binding twice after the ID matches.
        for stage, indent in (('before_reservation', ' ' * 16), ('before_publication', ' ' * 20)):
            with self.subTest(stage=stage):
                boundary = '\n' + indent + 'if homebrew_lifecycle.resource_binding() != expected:'
                self.assertEqual(original.count(boundary), 1)
                copied.write_text(original.replace(boundary, '\n' + indent + 'expected = "e" * 64' + boundary))
                self.assert_preview_recheck(before, 'recovery', 'homebrew-casks', 'stale_plan')

    def test_stale_input_recheck_reports_only_fingerprints_and_flags(self):
        copied = self.project / 'modules/core/application-interface/core.py'
        original = copied.read_text()
        for component in ('bundle', 'stage'):
            self.archive = self.root / (component + '.mbt')
            self.pack()
            plan = self.plan_result()
            mutation = ('Path(path).write_bytes(b"fixture archive changed")' if component == 'bundle'
                        else '(stage / "fixture-extra").write_bytes(b"fixture stage changed")')
            boundary = '                current_stage = bundle.fingerprint(stage)'
            self.assertEqual(original.count(boundary), 1)
            copied.write_text(original.replace(boundary,
                '                ' + mutation + '\n' + boundary, 1))
            result, events = self.execute(plan['prepared_plan_id'])
            self.assertEqual(result.returncode, 2)
            result = events[-1]['data']
            self.assertEqual(result['code'], 'stale_plan')
            self.assertFalse(result['publication_occurred'])
            self.assertFalse(result['target_mutation_may_have_started'])
            self.assertEqual((result['failure_class'], result['freshness_check'], result['delta_class']),
                             ('freshness', 'input_recheck', 'changed'))
            validation = result['plan_validation']
            self.assertEqual(validation['check'], 'input_recheck')
            self.assertEqual(validation['expected_id'], validation['recomputed_id'])
            self.assertTrue(validation[component + '_changed_after_prepare'])
            if component == 'stage':
                self.assertNotIn('bundle_changed_after_prepare', validation)
            self.assertNotIn(str(self.root), json.dumps(validation))
            copied.write_text(original)

    def test_missing_bundle_retains_bundle_unavailable(self):
        self.pack()
        plan = self.plan_result()
        result, events = self.execute(plan['prepared_plan_id'], path=self.root / 'missing.mbt')
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data']['code'], 'bundle_unavailable')
        self.assertFalse(events[-1]['data']['publication_occurred'])
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])

    def test_opt_in_performance_trace_preserves_protocol(self):
        self.mas_fixture()
        # A clock helper must be joined before Bootstrap exits, even when its
        # interpreter takes time to finalize after EOF or a finish request.
        helper = self.project / 'modules/core/performance_trace.py'
        source = helper.read_text()
        boundary = '    collect(int(sys.argv[1]))'
        self.assertEqual(source.count(boundary), 1)
        helper.write_text(source.replace(boundary,
            "    if SCOPE == 'bootstrap':\n        atexit.register(lambda: time.sleep(0.5))\n" + boundary))
        Path(self.environment['TEST_MAS_STATE']).touch()
        self.pack()
        trace = self.root / 'performance'
        trace.mkdir(mode=0o700)
        self.environment['MACSEED_PERFORMANCE_TRACE_DIR'] = str(trace)
        self.environment.pop('MACSEED_PERFORMANCE_TRACE', None)
        ordinary, _ = self.invoke()
        self.assertEqual(ordinary.returncode, 0, ordinary.stderr)
        self.assertFalse(list(trace.iterdir()))
        self.environment['MACSEED_PERFORMANCE_TRACE'] = '0'
        disabled, _ = self.invoke()
        self.assertEqual((disabled.returncode, disabled.stdout, disabled.stderr),
                         (ordinary.returncode, ordinary.stdout, ordinary.stderr))
        self.assertFalse(list(trace.iterdir()))
        self.environment['MACSEED_PERFORMANCE_TRACE'] = '1'
        enabled, enabled_events = self.invoke()
        self.assertEqual((enabled.returncode, enabled.stdout, enabled.stderr),
                         (ordinary.returncode, ordinary.stdout, ordinary.stderr))
        destination = trace / 'totals.json'
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            if destination.exists():
                totals = json.loads(destination.read_text())
                if 'requirements.readiness.report' in totals:
                    break
            time.sleep(0.05)
        else:
            self.fail('clock helper did not flush aggregate timings')
        for label in ('core.bundle.unpack', 'core.bundle.fingerprint',
                      'core.readiness.requirements', 'preview.startup.validation',
                      'requirements.startup.validation', 'requirements.readiness.report'):
            self.assertGreaterEqual(totals[label]['count'], 1, label)
            self.assertGreaterEqual(totals[label]['seconds'], 0)
        self.assertNotIn(str(self.root), destination.read_text())
        self.assertEqual(destination.stat().st_mode & 0o777, 0o600)
        self.assertEqual(sorted(p.name for p in trace.iterdir()), ['totals.json'])
        # The same helper measures shell/external-command spans and retains a
        # failing command's stdout and exit code; no timer subprocess per span.
        command = ('source modules/core/performance_trace.sh; performance_trace_start; '
                   'performance_measure verification.homebrew_casks '
                   'performance_measure cask.metadata.external bash -c '
                   '\'printf fixture-output; exit 7\'')
        result = subprocess.run(['bash', '-c', command], cwd=self.project,
                                env=self.environment, capture_output=True)
        self.assertEqual((result.returncode, result.stdout, result.stderr),
                         (7, b'fixture-output', b''))
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            totals = json.loads(destination.read_text())
            if 'core.verification.cask.metadata.external' in totals:
                break
            time.sleep(0.05)
        else:
            self.fail('external-command timing was not flushed')
        self.assertEqual(totals['core.verification.cask.metadata.external']['count'], 1)

        # Execute only the same disposable fixture: both MAS entries are already
        # installed; all target paths are inside this test's private HOME.
        executed, events = self.execute(enabled_events[1]['data']['prepared_plan_id'])
        self.assertEqual(executed.returncode, 0, events)
        deadline = time.monotonic() + 5
        required = ('core.bootstrap.first_event', 'core.readiness.publication',
                    'publication.readiness.live', 'bootstrap.readiness.live',
                    'bootstrap.startup.validation', 'bootstrap.shell.startup',
                    'bootstrap.verification.app_store')
        while time.monotonic() < deadline:
            totals = json.loads(destination.read_text())
            if all(label in totals for label in required):
                break
            time.sleep(0.05)
        else:
            self.fail('missing Execute timing: ' + str([label for label in required if label not in totals]))
        self.assertFalse(Path(self.environment['TEST_MAS_LOG']).exists())
        self.assertNotIn(str(self.root), destination.read_text())

        # A wedged diagnostic finalizer must also be bounded and reaped. A
        # subshell cannot stop its owner's clock; unrelated work is untouched.
        helper.write_text(helper.read_text().replace('time.sleep(0.5)', 'time.sleep(30)'))
        pid_file = self.root / 'clock-pid'
        shutdown = ('source modules/core/performance_trace.sh; performance_trace_start; '
                    'printf "%s" "$MACSEED_PERFORMANCE_PID" > "$TEST_CLOCK_PID"; '
                    '(performance_trace_stop); '
                    'kill -0 "$MACSEED_PERFORMANCE_PID" || exit 91; '
                    'performance_measure fixture.command bash -c "printf fixture-output; exit 7"')
        unrelated = subprocess.Popen(['sleep', '30'])
        try:
            stopped = subprocess.run(['bash', '-c', shutdown], cwd=self.project,
                env=dict(self.environment, MACSEED_PERFORMANCE_SCOPE='bootstrap',
                         TEST_CLOCK_PID=str(pid_file)), capture_output=True, timeout=5)
            self.assertEqual((stopped.returncode, stopped.stdout, stopped.stderr),
                             (7, b'fixture-output', b''))
            with self.assertRaises(ProcessLookupError):
                os.kill(int(pid_file.read_text()), 0)
            self.assertIsNone(unrelated.poll())
        finally:
            unrelated.terminate()
            unrelated.wait(timeout=2)
        preserved = subprocess.run(['bash', '-c',
            "trap 'printf existing-exit' EXIT; source modules/core/performance_trace.sh; "
            'performance_trace_start; [[ "$MACSEED_PERFORMANCE_ACTIVE" == false ]] || exit 91; exit 7'],
            cwd=self.project, env=self.environment, capture_output=True, timeout=5)
        self.assertEqual((preserved.returncode, preserved.stdout, preserved.stderr),
                         (7, b'existing-exit', b''))

    def test_prepare_plan_and_recomputation(self):
        self.pack()
        before = self.archive.read_bytes()
        first, events = self.invoke()
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertEqual([event["type"] for event in events], ["started", "result", "completed"])
        plan = events[1]["data"]
        self.assertEqual(plan["preview_detail_level"], "selected_requirements")
        self.assertTrue(plan["has_planned_changes"])
        self.assertFalse(plan["include_secure"])
        self.assertEqual(plan["secure_restore_status"], "not_selected")
        self.assertEqual(len(plan["prepared_plan_id"]), 64)
        self.assertTrue(any(module["module"] == "preview_workspace_folders" and
                            module["planned"] and module["status"] == "success"
                            for module in plan["modules"]))
        self.assertEqual(self.invoke()[1][1]["data"]["prepared_plan_id"], plan["prepared_plan_id"])
        self.assertFalse((self.home / "Projects").exists())
        self.assertFalse((self.root / "mutations").exists())
        narrowed, narrowed_events = self.invoke(groups=("Workspace",))
        self.assertEqual(narrowed.returncode, 0, narrowed.stderr)
        narrowed_plan = narrowed_events[1]["data"]
        self.assertNotIn("Workspace", narrowed_plan["selected_groups"])
        self.assertFalse(narrowed_plan["has_planned_changes"])
        self.assertNotEqual(narrowed_plan["prepared_plan_id"], plan["prepared_plan_id"])
        (self.home / "Projects").mkdir()
        changed, changed_events = self.invoke()
        self.assertEqual(changed.returncode, 0, changed.stderr)
        self.assertFalse(changed_events[1]["data"]["has_planned_changes"])
        self.assertNotEqual(changed_events[1]["data"]["prepared_plan_id"], plan["prepared_plan_id"])
        self.assertEqual(self.archive.read_bytes(), before)
        self.assertFalse((self.project / "config/generated").exists())
        self.assertFalse((self.project / "config/blueprint.conf").exists())
        self.assertNotIn(str(self.home).encode(), first.stdout)
        self.assertNotIn(b"Projects|workspace", first.stdout)
        self.assertNotIn(str(self.archive).encode(), first.stdout)

    def test_secure_and_invalid_selection(self):
        self.pack(secure=True)
        selected, selected_events = self.invoke(secure=True)
        self.assertEqual(selected.returncode, 0, selected.stderr)
        self.assertEqual(selected_events[1]["data"]["secure_restore_status"], "selected_pending")
        self.assertNotIn(b"private-ciphertext", selected.stdout)
        self.assertEqual((self.root / "mutations").read_text(), "age")
        excluded, excluded_events = self.invoke(secure=False)
        self.assertEqual(excluded.returncode, 0, excluded.stderr)
        self.assertNotEqual(selected_events[1]["data"]["prepared_plan_id"],
                            excluded_events[1]["data"]["prepared_plan_id"])
        for groups in (("Workspace", "Workspace"), ("Unknown",)):
            with self.subTest(groups=groups):
                result, events = self.invoke(groups=groups)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(events[-1]["data"]["code"], "invalid_selection")

    def test_application_readiness_is_read_only_and_typed(self):
        environment = dict(self.environment, BLUEPRINT_FILE=str(self.stage / "blueprint.conf"),
                           BLUEPRINT_GENERATED_DIR=str(self.stage / "generated"),
                           BUNDLE_RESTORE_ACTIVE="true", MACSEED_APPLICATION_EXECUTION="true")
        command = ["bash", "./bootstrap.sh", "--application-readiness"]

        def check():
            return subprocess.run(command, cwd=self.project, env=environment,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)

        denied = check()
        self.assertEqual(denied.returncode, 0)
        self.assertEqual(denied.stdout.strip(), b"ready")
        self.assertFalse((self.project / "config/generated").exists())
        self.assertFalse((self.project / "config/blueprint.conf").exists())
        (self.root / "bin/sudo").write_text("#!/bin/bash\nexit 0\n")
        ready = check()
        self.assertEqual(ready.returncode, 0, ready.stderr)
        self.assertEqual(ready.stdout.strip(), b"ready")
        environment["MACSEED_APPLICATION_SECURE_SELECTED"] = "true"
        self.assertEqual(check().stdout.strip(), b"secure_bridge_required")
        environment.pop("MACSEED_APPLICATION_SECURE_SELECTED")
        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace("[git-repositories]\n", "[git-repositories]\nrepo\n"))
        bundle.write_file(self.stage / "generated/workspace/repositories.conf",
                          ('[repo]\nNAME="repo"\nPATH="/Users/source/Projects/repo"\n'
                           'REMOTE="git@example.com:repo.git"\nDEFAULT_BRANCH="main"\n'
                           'CURRENT_BRANCH="main"\nHAS_UNCOMMITTED_CHANGES="false"\n'
                           'HAS_VSCODE_FOLDER="false"\nHAS_SETTINGS="false"\n'
                           'HAS_TASKS="false"\nHAS_LAUNCH="false"\n'
                           'HAS_EXTENSIONS="false"\n').encode())
        self.assertEqual(check().stdout.strip(), b"invalid_selected_input")
        self.assertFalse((self.project / "config/.bundle-publication").exists())

    def test_formula_readiness_keeps_casks_separate(self):
        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace(
            'homebrew-packages="false"', 'homebrew-packages="true"').replace(
            '[homebrew-packages]\n', '[homebrew-packages]\nfixture-formula\n'))
        bundle.write_file(self.stage / "generated/brew-packages.conf", b"fixture-formula\n")
        brew = self.root / "bin/brew"
        brew.write_text('#!/bin/bash\ncase "$*" in\n'
                        '  --version) echo Homebrew 7.0.7 ;;\n'
                        '  help\\ *) echo "$2 --formula --cask --full-name --json --appdir" ;;\n'
                        '  --prefix) echo /opt/homebrew ;;\n'
                        '  "list --formula --full-name") exit 0 ;;\n'
                        '  *) exit 2 ;;\nesac\n')
        brew.chmod(0o700)
        (self.root / "bin/sudo").write_text("#!/bin/bash\nexit 0\n")
        environment = dict(self.environment, BLUEPRINT_FILE=str(blueprint),
                           BLUEPRINT_GENERATED_DIR=str(self.stage / "generated"),
                           BUNDLE_RESTORE_ACTIVE="true", MACSEED_APPLICATION_EXECUTION="true",
                           PATH=str(self.root / "bin") + ":/usr/bin:/bin:/usr/sbin:/sbin")

        def check():
            return subprocess.run(["bash", "./bootstrap.sh", "--application-readiness"],
                                  cwd=self.project, env=environment, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, check=False)

        self.assertEqual(check().stdout.strip(), b"ready")
        brew.write_text('#!/bin/bash\nexit 2\n')
        self.assertEqual(check().stdout.strip(), b"homebrew_unavailable")
        brew.unlink()
        # The fixture gives the production prefix lookup a nonexistent prefix.
        module = self.project / "modules/core/homebrew/homebrew.sh"
        module.write_text(module.read_text().replace(
            '/opt/homebrew', str(self.root / 'absent-homebrew')))
        self.assertEqual(check().stdout.strip(), b"homebrew_installation_requires_interaction")
        blueprint.write_text(blueprint.read_text().replace(
            '[homebrew-casks]\n', '[homebrew-casks]\nfixture-cask\n'))
        bundle.write_file(self.stage / "generated/brew-casks.conf", b"fixture-cask\n")
        self.assertEqual(check().stdout.strip(), b"homebrew_installation_requires_interaction")

    def cask_fixture(self, mixed=False):
        self.allow_application_bootstrap()
        destination = self.home / "Applications"
        destination.mkdir()
        module = self.project / "modules/apps/adapters/homebrew.sh"
        module.write_text(module.read_text().replace('/Applications', str(destination)))
        self.environment.update(TEST_CASK_METADATA=str(self.root / "cask.json"),
                                TEST_CASK_STATE=str(self.root / "cask-state"),
                                TEST_CASK_LOG=str(self.root / "cask-log"),
                                TEST_CASK_TARGET=str(destination / "Fixture.app"),
                                TEST_BOUNDARY=str(self.root / "boundary"))
        metadata = {"casks": [{"token": "fixture-cask", "tap": "homebrew/cask",
                               "version": "1.0", "installed": None,
                               "sha256": "a" * 64, "url": "https://example.org/fixture.dmg",
                               "disabled": False, "caveats": None, "caveats_rosetta": None,
                               "depends_on": {"macos": {}}, "container": None, "rename": [],
                               "artifacts": [{"app": ["Fixture.app"],
                                              "target": self.environment["TEST_CASK_TARGET"]}]}]}
        Path(self.environment["TEST_CASK_METADATA"]).write_text(json.dumps(metadata))
        brew = self.root / "bin/brew"
        brew.write_text('''#!/bin/bash
case "$*" in
  --version) echo 'Homebrew 7.0.7' ;;
  help\ *) echo "$2 --formula --cask --full-name --json --appdir" ;;
  --prefix) echo /opt/homebrew ;;
  "list --formula --full-name") [[ ! -f "$TEST_CASK_STATE.formula" ]] || echo fixture-formula ;;
  "list --cask") [[ ! -f "$TEST_CASK_STATE" ]] || echo fixture-cask ;;
  "info --json=v2 --cask fixture-cask") python3 -B -c 'import json,os; from pathlib import Path; data=json.loads(Path(os.environ["TEST_CASK_METADATA"]).read_text()); data["casks"][0]["installed"]="1.0" if Path(os.environ["TEST_CASK_STATE"]).exists() else None; print(json.dumps(data))' ;;
  "info --json=v2 --formula fixture-formula") echo '{"formulae":[{"full_name":"fixture-formula","dependencies":[]}]}' ;;
  "install fixture-formula") touch "$TEST_CASK_STATE.formula" ;;
  install\\ --cask\\ --appdir=*\\ fixture-cask|install\\ --cask\\ fixture-cask)
    [[ "$MACSEED_APPLICATION_EXECUTION" == true && "$HOMEBREW_NO_SUDO" == 1 &&
       "$HOMEBREW_NO_AUTO_UPDATE" == 1 && "$HOMEBREW_NO_INSTALL_CLEANUP" == 1 &&
       "$HOMEBREW_NO_INSTALL_UPGRADE" == 1 && "$HOMEBREW_NO_ASK" == 1 &&
       ! -t 0 && ! -t 1 && -f "$TEST_BOUNDARY" ]] || exit 2
    if (: </dev/tty) 2>/dev/null; then exit 2; fi
    read -r input && exit 2
    echo install >> "$TEST_CASK_LOG"
    [[ "${TEST_CASK_FAIL:-false}" != true ]] || exit 2
    touch "$TEST_CASK_STATE"
    if [[ "${TEST_CASK_NO_PAYLOAD:-false}" != true ]]; then
    mkdir "$TEST_CASK_TARGET"
    python3 -B -c 'import os,plistlib; from pathlib import Path; app=Path(os.environ["TEST_CASK_TARGET"]); (app/"Contents/MacOS").mkdir(parents=True,exist_ok=True); (app/"Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier":"org.example.Fixture","CFBundleExecutable":"Fixture"})); binary=app/"Contents/MacOS/Fixture"; binary.write_text("#!/bin/sh\\n"); binary.chmod(0o700)'
    fi ;;
  *) exit 2 ;;
esac
exit 0
''')
        brew.chmod(0o700)
        entrypoint = self.project / "bootstrap.sh"
        entrypoint.write_text(entrypoint.read_text().replace(
            "    printf 'mutation_may_have_started\\n'", '    touch "$TEST_BOUNDARY"\n' +
            "    printf 'mutation_may_have_started\\n'"))
        blueprint = self.stage / "blueprint.conf"
        contents = blueprint.read_text().replace(
            '[homebrew-casks]\n', '[homebrew-casks]\nfixture-cask\n')
        if mixed:
            contents = contents.replace('[homebrew-packages]\n',
                                        '[homebrew-packages]\nfixture-formula\n')
            bundle.write_file(self.stage / "generated/brew-packages.conf", b"fixture-formula\n")
        blueprint.write_text(contents)
        bundle.write_file(self.stage / "generated/brew-casks.conf", b"fixture-cask\n")
        return metadata

    def test_interrupted_cask_collected_operation_recovery(self):
        self.cask_fixture()
        self.pack()
        observer = self.project / 'modules/apps/adapters/cask_resources.py'
        with observer.open('a') as stream:
            stream.write("\ndef inventory(scope):\n    return 'd' * 64, False\n")
        adapter = self.project / 'modules/apps/adapters/homebrew_lifecycle.py'
        source = adapter.read_text()
        boundary = '                receipt_stamp = journal(None, receipt, fd, receipt_name, exclusive=True)'
        self.assertEqual(source.count(boundary), 1)
        adapter.write_text(source.replace(boundary, boundary + '\n                os._exit(73)'))
        before = self.plan_result()
        result, events = self.execute(before['prepared_plan_id'])
        self.assertEqual((result.returncode, events[-1]['data']['code']), (2, 'privileged_lifecycle_unknown'))
        adapter.write_text(source)
        base = self.home / 'Library/Application Support/Macseed'
        external = base / 'ExternalProcesses/active.json'
        retained = external.read_bytes()
        self.assertEqual(json.loads(retained)['state'], 'collected')
        cask = base / 'Homebrew'
        record = json.loads((cask / 'active.json').read_bytes())
        workspace = cask / ('cask-' + record['owner'])
        evidence = workspace / 'retained'
        evidence.write_bytes(b'owner evidence')
        blocked = self.plan_result()
        self.assertEqual(blocked['readiness']['operation_recovery'], dict(eligible=False, reason='workspace_content_retained'))
        result, events = self.execute(blocked['prepared_plan_id'])
        self.assertFalse(events[-1]['data']['publication_started'])
        self.assertEqual(evidence.read_bytes(), b'owner evidence')
        self.assertEqual(external.read_bytes(), retained)
        evidence.unlink()  # The fixture owner resolves its own resource.
        # macOS may add provenance even to a new empty directory. Its xattrs
        # are recovery evidence and must survive the authorized handoff.
        attrs = subprocess.check_output(['/usr/bin/xattr', '-l', str(workspace)])
        original = workspace.stat()
        fresh = self.plan_result()
        self.assertTrue(fresh['readiness']['operation_recovery']['eligible'])
        result, events = self.execute(fresh['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['verification']['verdict'], 'selected_requirements_verified')
        self.assertEqual(json.loads((cask / ('predecessor-' + record['owner'] + '.json')).read_bytes()), record)
        if attrs:
            self.assertTrue(os.path.samestat(original, workspace.stat()))
            self.assertEqual(subprocess.check_output(['/usr/bin/xattr', '-l', str(workspace)]), attrs)
        else:
            self.assertFalse(workspace.exists())
        self.assertFalse((cask / 'active.json').exists())
        self.assertFalse(self.plan_result()['has_executable_changes'])
        self.assertEqual(Path(self.environment['TEST_CASK_LOG']).read_text(), 'install\n')

    def test_cask_execution_and_convergence(self):
        self.cask_fixture(mixed=True)
        self.pack()
        plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        result, events = self.execute(plan)
        self.assertEqual(result.returncode, 0, events)
        self.assertTrue(Path(self.environment["TEST_CASK_STATE"]).exists())
        self.assertTrue(Path(self.environment["TEST_CASK_STATE"] + ".formula").exists())
        self.assertEqual(events[-2]["data"]["verification"]["verdict"],
                         "selected_requirements_verified")
        self.assertNotIn(b"Would install", result.stdout)
        next_plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        repeated, repeated_events = self.execute(next_plan)
        self.assertEqual(repeated.returncode, 0)
        self.assertTrue(any(row["type"] == "operation_record" and
                            row["data"]["domain"] == "homebrew-casks" and
                            row["data"]["outcome"] == "noop" for row in repeated_events))
        self.assertEqual(Path(self.environment["TEST_CASK_LOG"]).read_text(), "install\n")

    def repair_cask_fixture(self, cli=False):
        metadata = self.cask_fixture()
        prefix = (self.root / 'brew-prefix').resolve()
        (prefix / 'bin').mkdir(parents=True)
        module = self.project / 'modules/apps/adapters/homebrew.sh'
        module.write_text(module.read_text().replace('/opt/homebrew', str(prefix)))
        probe = self.project / 'modules/apps/adapters/homebrew.py'
        probe.write_text(probe.read_text().replace('/opt/homebrew', str(prefix)))
        row = metadata['casks'][0]
        row['installed'] = '1.0'
        app = Path(self.environment['TEST_CASK_TARGET'])
        if cli:
            row['artifacts'] += [
                {'binary': [str(app / 'Contents/MacOS/cli'), {'target': 'binary-cli'}],
                 'target': str(prefix / 'bin/binary-cli')},
                {'command_wrapper': ['wrapper-cli', {'executable': str(app / 'Contents/MacOS/cli'), 'args': ['--cli']}],
                 'target': str(prefix / 'bin/wrapper-cli')},
                {'uninstall': [{'quit': 'org.example.Fixture'}]},
                {'zap': [{'trash': ['~/Library/Preferences/fixture.plist']}]},
            ]
        caskroot = prefix / 'Caskroom/fixture-cask'
        snapshot = caskroot / '.metadata/1.0/20261006000000/Casks'
        snapshot.mkdir(parents=True)
        (caskroot / '1.0').mkdir()
        (snapshot / 'fixture-cask.json').write_text('{}')
        receipt = {'uninstall_flight_blocks': False, 'source': {'tap': 'homebrew/cask', 'version': '1.0'},
                   'uninstall_artifacts': [{k: v for k, v in a.items() if k != 'target'} for a in row['artifacts']]}
        (caskroot / '.metadata/INSTALL_RECEIPT.json').write_text(json.dumps(receipt))
        (caskroot / '.metadata/config.json').write_text(json.dumps({'default': {'appdir': str(app.parent)}, 'env': {}, 'explicit': {}}))
        wrapper = caskroot / '1.0/.homebrew-command-wrappers/wrapper-cli'
        if cli:
            wrapper.parent.mkdir(parents=True)
            wrapper.write_text('#!/bin/sh\n'); wrapper.chmod(0o700)
            (prefix / 'bin/wrapper-cli').symlink_to(wrapper)
            (prefix / 'bin/binary-cli').symlink_to(app / 'Contents/MacOS/cli')
        Path(self.environment['TEST_CASK_STATE']).touch()
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(metadata))
        brew = self.root / 'bin/brew'
        original = brew.read_text().replace('echo /opt/homebrew', 'echo ' + str(prefix))
        original = original.replace('  install\\ --cask\\ --appdir=*\\ fixture-cask|install\\ --cask\\ fixture-cask)',
            '  reinstall\\ --cask\\ fixture-cask|reinstall\\ --cask\\ --appdir=*\\ fixture-cask|install\\ --cask\\ --appdir=*\\ fixture-cask|install\\ --cask\\ fixture-cask)')
        original = original.replace('echo install >>', 'echo "$1" >>')
        # Only this executable mock performs simulated Homebrew artifact changes.
        artifact_script = '''import json, os
from pathlib import Path
row = json.loads(Path(os.environ['TEST_CASK_METADATA']).read_text())['casks'][0]
for artifact in row['artifacts']:
    if 'binary' in artifact:
        source = Path(artifact['binary'][0])
    elif 'command_wrapper' in artifact:
        target = Path(artifact['target'])
        source = target.parent.parent / 'Caskroom' / row['token'] / row['installed'] / '.homebrew-command-wrappers' / artifact['command_wrapper'][0]
    else: continue
    source.parent.mkdir(parents=True, exist_ok=True)
    source.write_text('#!/bin/sh\\n'); source.chmod(0o700)
    target = Path(artifact['target'])
    target.unlink(missing_ok=True); target.symlink_to(source)
    executable = artifact.get('command_wrapper', [None, {}])[1].get('executable')
    if executable:
        path = Path(executable); path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text('#!/bin/sh\\n'); path.chmod(0o700)
'''
        import shlex
        original = original.replace('mkdir "$TEST_CASK_TARGET"',
            'mkdir "$TEST_CASK_TARGET"; python3 -B -c ' + shlex.quote(artifact_script))
        brew.write_text(original)
        return metadata, prefix, caskroot

    def test_cask_repair_prepare_execute_and_convergence(self):
        metadata, prefix, caskroot = self.repair_cask_fixture(cli=True)
        self.pack()
        evidence = {p: p.read_bytes() for p in caskroot.rglob('*.json')}
        prepared = self.plan_result()
        row = next(r for r in prepared['plan'] if r['domain'] == 'homebrew-casks')
        self.assertTrue(prepared['readiness']['ready'], prepared)
        self.assertEqual((row['action'], row['disposition']), ('reinstall', 'planned'))
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())
        self.assertEqual(evidence, {p: p.read_bytes() for p in evidence})
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]['data']['verification']['verdict'], 'selected_requirements_verified')
        operations = events[-2]['data']['verification']['details']['operation_records']
        self.assertTrue(any(r['domain'] == 'homebrew-casks' and r['action'] == 'reinstall' and r['outcome'] == 'success' for r in operations))
        self.assertEqual(Path(self.environment['TEST_CASK_LOG']).read_text(), 'reinstall\n')
        fresh = self.plan_result()
        row = next(r for r in fresh['plan'] if r['domain'] == 'homebrew-casks')
        self.assertEqual((row['action'], row['disposition']), ('none', 'satisfied'))
        repeated, repeated_events = self.execute(fresh['prepared_plan_id'])
        self.assertEqual(repeated.returncode, 0, repeated_events)
        self.assertEqual(Path(self.environment['TEST_CASK_LOG']).read_text(), 'reinstall\n')

    def test_cask_repair_rejects_unsafe_or_ambiguous_state(self):
        metadata, prefix, caskroot = self.repair_cask_fixture(cli=True)
        command = ['bash', '-c', 'source modules/apps/brew-casks.sh; '
                   'cask_application_readiness fixture-cask reinstall >/dev/null 2>&1; '
                   'printf "%s" "$CASK_APPLICATION_CONDITION"']
        def check():
            return subprocess.run(command, cwd=self.project, env=self.environment, capture_output=True).stdout.decode()
        self.assertEqual(check(), 'ready')
        link = prefix / 'bin/binary-cli'
        link.unlink(); link.write_text('foreign command')
        self.assertEqual(check(), 'cask_target_conflict')
        link.unlink(); link.symlink_to('/foreign/cli')
        self.assertEqual(check(), 'cask_target_conflict')
        link.unlink(); link.symlink_to(metadata['casks'][0]['artifacts'][1]['binary'][0])
        app = Path(self.environment['TEST_CASK_TARGET'])
        for kind in ('directory', 'file', 'symlink'):
            if kind == 'directory': app.mkdir()
            elif kind == 'file': app.write_text('replacement app')
            else: app.symlink_to('/missing/app')
            self.assertEqual(check(), 'cask_target_conflict')
            if kind == 'directory': app.rmdir()
            else: app.unlink()
        receipt = caskroot / '.metadata/INSTALL_RECEIPT.json'
        original = json.loads(receipt.read_text())
        for directive in ('script', 'delete', 'trash', 'launchctl', 'signal'):
            value = json.loads(json.dumps(original))
            value['uninstall_artifacts'].append({'uninstall': [{directive: 'unsafe'}]})
            receipt.write_text(json.dumps(value))
            self.assertEqual(check(), 'cask_execution_requirements_unsupported')
        value = json.loads(json.dumps(original)); value['uninstall_flight_blocks'] = True
        receipt.write_text(json.dumps(value))
        self.assertEqual(check(), 'cask_execution_requirements_unsupported')
        value = json.loads(json.dumps(original)); value['uninstall_artifacts'][0]['target'] = '/foreign/app'
        receipt.write_text(json.dumps(value))
        self.assertEqual(check(), 'cask_target_conflict')
        value = json.loads(json.dumps(original)); value['source']['version'] = 'other-version'
        receipt.write_text(json.dumps(value))
        self.assertEqual(check(), 'cask_execution_requirements_unsupported')
        receipt.write_text(json.dumps(original))
        config = caskroot / '.metadata/config.json'
        saved_config = config.read_text()
        config.write_text(json.dumps({'default': {'appdir': '/foreign/Applications'}}))
        self.assertEqual(check(), 'cask_target_conflict')
        config.write_text(saved_config)
        metadata['casks'][0]['pinned'] = True
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(metadata))
        self.assertEqual(check(), 'cask_target_conflict')
        metadata['casks'][0].pop('pinned')
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(metadata))
        definition = caskroot / '.metadata/1.0/20261006000000/Casks/fixture-cask.json'
        definition.unlink(); definition.with_suffix('.rb').write_text('raise "must never evaluate"')
        self.assertEqual(check(), 'ready')  # Ruby snapshots are never evaluated.
        receipt.unlink()
        self.assertEqual(check(), 'cask_metadata_unavailable')
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())

    def test_cask_repair_final_verification_and_stale_plan(self):
        metadata, prefix, caskroot = self.repair_cask_fixture()
        self.pack()
        prepared = self.plan_result()
        target = Path(self.environment['TEST_CASK_TARGET'])
        target.mkdir()
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(events[-1]['data']['publication_started'])
        target.rmdir()
        prepared = self.plan_result()
        brew = self.root / 'bin/brew'
        self.environment['TEST_CASK_NO_PAYLOAD'] = 'true'
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertTrue(events[-1]['data']['target_mutation_may_have_started'])
        self.assertEqual(events[-1]['data']['verification']['status'], 'complete')
        self.assertGreater(events[-1]['data']['verification']['mismatch_count'], 0)

    def test_cask_repair_fresh_install_and_cli_only_damage(self):
        metadata, prefix, caskroot = self.repair_cask_fixture(cli=True)
        # Isolate the Cask so unrelated folder creation cannot count as executable work.
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('[workspace-folders]\nProjects\n', '[workspace-folders]\n'))
        self.pack()
        prepared = self.plan_result()
        self.assertEqual(next(r for r in prepared['plan'] if r['domain'] == 'homebrew-casks')['action'], 'reinstall')
        # An intact app with a missing CLI target cannot authorize whole-app removal.
        app = Path(self.environment['TEST_CASK_TARGET'])
        app.mkdir()
        exe = app / 'Contents/MacOS/cli'
        exe.parent.mkdir(parents=True); exe.write_text('#!/bin/sh\n'); exe.chmod(0o700)
        link = prefix / 'bin/binary-cli'
        link.unlink()
        attention = self.plan_result()
        self.assertTrue(attention['readiness']['ready'])
        self.assertFalse(attention['has_executable_changes'])
        self.assertTrue(any(c['code'] == 'cask_target_conflict' and c['scope'] == 'item'
                            and c['status'] == 'unsupported' for c in attention['readiness']['conditions']))
        row = next(r for r in attention['plan'] if r['domain'] == 'homebrew-casks')
        self.assertEqual((row['action'], row['disposition'], row['reason']),
                         ('reinstall', 'blocked', 'cask_target_conflict'))
        self.assertNotIn('qualification_id', row)
        shutil.rmtree(app)
        # Fresh installation is allowed only after registration and all CLI targets are absent.
        Path(self.environment['TEST_CASK_STATE']).unlink()
        (prefix / 'bin/wrapper-cli').unlink()
        fresh = self.plan_result()
        row = next(r for r in fresh['plan'] if r['domain'] == 'homebrew-casks')
        self.assertTrue(fresh['readiness']['ready'])
        self.assertTrue(fresh['has_executable_changes'])
        self.assertEqual((row['action'], row['disposition']), ('install', 'planned'))
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())

    def test_cask_repair_safe_stop_owns_child_processes(self):
        # The historical name covers ownership; SIGTERM is Force Cancel, not Graceful Stop.
        self.repair_cask_fixture()
        import shlex
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        from item_execution import ProcessTree
        pidfile = self.root / 'repair-child-pid'
        self.environment['TEST_REPAIR_PID'] = str(pidfile)
        sleep_script = '''import os, subprocess, sys, time
child = subprocess.Popen([sys.executable, '-B', '-c', 'import os,signal,time; from pathlib import Path; signal.signal(signal.SIGTERM,signal.SIG_IGN); Path(os.environ["TEST_REPAIR_PID"]).write_text(str(os.getpid())); time.sleep(60)'], start_new_session=True)
time.sleep(60)
'''
        brew = self.root / 'bin/brew'
        brew.write_text(brew.read_text().replace('mkdir "$TEST_CASK_TARGET"',
            'python3 -B -c ' + shlex.quote(sleep_script) + '; mkdir "$TEST_CASK_TARGET"'))
        later_mutation = self.root / 'repair-later-mutation'
        self.environment['TEST_REPAIR_LATER_MUTATION'] = str(later_mutation)
        bootstrap = self.project / 'bootstrap.sh'
        next_module = '        run_module "App Store" install_appstore_apps'
        self.assertIn(next_module, bootstrap.read_text())
        bootstrap.write_text(bootstrap.read_text().replace(next_module,
            '        touch "$TEST_REPAIR_LATER_MUTATION"\n' + next_module))
        self.pack()
        prepared = self.plan_result()
        request = {'protocol_version': 1, 'operation_id': 'repair-stop', 'operation': 'restore_execute',
                   'parameters': {'path': str(self.archive), 'include_secure': False, 'disabled_groups': [],
                                  'expected_prepared_plan_id': prepared['prepared_plan_id']}}
        unrelated = subprocess.Popen(['sleep', '120'], start_new_session=True)
        def cleanup_unrelated():
            if unrelated.poll() is None:
                unrelated.kill()
            unrelated.wait(timeout=5)
        self.addCleanup(cleanup_unrelated)
        core = subprocess.Popen(['bash', str(self.project / 'modules/core/application-interface/core.sh')],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            cwd=self.project, env=self.environment, start_new_session=True)
        tree = ProcessTree(core.pid, initialize=False)
        def cleanup_core():
            try:
                self.assertTrue(tree.stop(), 'Fixture process cleanup was not confirmed')
                core.wait(timeout=5)
            finally:
                core.stdin.close(); core.stdout.close(); core.stderr.close()
        self.addCleanup(cleanup_core)
        core.stdin.write(json.dumps(request).encode()); core.stdin.close()
        # Execute repeats preparation/readiness before starting the mock repair.
        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            tree.scan()
            if pidfile.exists() or core.poll() is not None: break
            time.sleep(.05)
        try:
            self.assertTrue(pidfile.exists(), 'Mock repair never started')
            core.send_signal(signal.SIGTERM)
            core.wait(timeout=20)
        finally:
            # Assert production termination before fixture cleanup, even on an earlier failure.
            with self.subTest(check='term_ignoring_child_stopped'):
                self.assertTrue(pidfile.exists(), 'TERM-ignoring child never became ready')
                child_state = subprocess.run(['/bin/ps', '-p', pidfile.read_text(), '-o', 'stat='],
                                             capture_output=True, timeout=5)
                self.assertIn(child_state.returncode, (0, 1))
                state = child_state.stdout.strip()
                self.assertTrue(not state or state.startswith(b'Z'), 'Repair child is still running')
            with self.subTest(check='owned_processes_stopped'):
                self.assertFalse(tree.scan(), 'Owned fixture processes are still running')
            with self.subTest(check='unrelated_process_survives'):
                self.assertIsNone(unrelated.poll())
            with self.subTest(check='no_followup_mutation'):
                self.assertEqual(Path(self.environment['TEST_CASK_LOG']).read_text(), 'reinstall\n')
                self.assertFalse(Path(self.environment['TEST_CASK_TARGET']).exists())
                self.assertFalse(later_mutation.exists())
        events = [json.loads(line) for line in core.stdout.read().splitlines()]
        core.stdout.close(); core.stderr.close()
        print(json.dumps(dict(core_exit=core.returncode, **{key: events[-1]['data'].get(key) for key in (
            'code', 'unknown_consequences', 'target_mutation_may_have_started',
            'publication_started', 'publication_occurred', 'execution_status')})))
        with self.subTest(check='force_cancel_contract'):
            self.assertEqual(core.returncode, 2)
            self.assertEqual(sum(row['type'] in ('completed', 'failed') for row in events), 1)
            self.assertEqual(events[-1]['type'], 'failed')
            final = events[-1]['data']
            self.assertEqual(final['code'], 'privileged_lifecycle_unknown')
            self.assertIs(final['unknown_consequences'], True)
            self.assertIs(final['target_mutation_may_have_started'], True)
            self.assertFalse(any(row['type'] == 'operation_record' and
                                 row['data']['domain'] == 'homebrew-casks' and
                                 row['data']['outcome'] == 'success' for row in events))
        fence = self.home / 'Library/Application Support/Macseed/ExternalProcesses/active.json'
        retained = fence.read_bytes()
        with self.subTest(check='durable_unknown_fence'):
            self.assertEqual(json.loads(retained)['state'], 'unknown_consequences')
            self.assertEqual(json.loads(retained)['cause'], 'external_execution_unconfirmed')
        with self.subTest(check='fresh_execute_blocked'):
            fresh = self.plan_result()
            repeated, repeated_events = self.execute(fresh['prepared_plan_id'])
            final = repeated_events[-1]['data']
            self.assertEqual(repeated.returncode, 2)
            self.assertEqual(final['code'], 'privileged_lifecycle_unknown')
            self.assertIs(final['unknown_consequences'], True)
            self.assertFalse(final['publication_started'])
            self.assertFalse(final['target_mutation_may_have_started'])
        with self.subTest(check='retry_preserves_state'):
            self.assertEqual(fence.read_bytes(), retained)
            self.assertEqual(Path(self.environment['TEST_CASK_LOG']).read_text(), 'reinstall\n')
            self.assertFalse(Path(self.environment['TEST_CASK_TARGET']).exists())
            self.assertFalse(later_mutation.exists())
            self.assertIsNone(unrelated.poll())

    def test_cask_failure_preserves_mutation_boundary(self):
        self.cask_fixture()
        self.environment["TEST_CASK_FAIL"] = "true"
        self.pack()
        plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        result, events = self.execute(plan)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]["data"]["code"], "bootstrap_failed")
        self.assertTrue(events[-1]["data"]["target_mutation_may_have_started"])

    def test_cask_readiness_states_and_other_categories(self):
        metadata = self.cask_fixture()
        blueprint = self.stage / "blueprint.conf"
        environment = dict(self.environment, BLUEPRINT_FILE=str(blueprint),
                           BLUEPRINT_GENERATED_DIR=str(self.stage / "generated"),
                           BUNDLE_RESTORE_ACTIVE="true", MACSEED_APPLICATION_EXECUTION="true")
        def check():
            return subprocess.run(["bash", "./bootstrap.sh", "--application-readiness"],
                                  cwd=self.project, env=environment, stdin=subprocess.DEVNULL,
                                  stdout=subprocess.PIPE, check=False).stdout.strip()
        self.assertEqual(check(), b"ready")
        # Satisfied payloads bypass unsafe execution-only cleanup semantics.
        metadata["casks"][0]["artifacts"].append({"uninstall": [{"script": "/opaque/cleanup"}]})
        Path(self.environment["TEST_CASK_METADATA"]).write_text(json.dumps(metadata))
        Path(self.environment["TEST_CASK_STATE"]).touch()
        target = Path(self.environment["TEST_CASK_TARGET"])
        (target / 'Contents/MacOS').mkdir(parents=True)
        import plistlib
        (target / 'Contents/Info.plist').write_bytes(plistlib.dumps({
            'CFBundleIdentifier': 'org.example.Fixture', 'CFBundleExecutable': 'Fixture'}))
        binary = target / 'Contents/MacOS/Fixture'
        binary.write_text('#!/bin/sh\n'); binary.chmod(0o700)
        self.assertEqual(check(), b"ready")
        shutil.rmtree(target)
        self.assertEqual(check(), b"cask_execution_requirements_unsupported\t1")
        brew = self.root / "bin/brew"
        brew.write_text("#!/bin/bash\nexit 2\n")
        self.assertEqual(check(), b"homebrew_unavailable")
        selected = blueprint.read_text()
        blueprint.write_text(selected.replace("fixture-cask\n", ""))
        self.assertEqual(check(), b"ready")
        blueprint.write_text(selected)
        brew.unlink()
        environment["PATH"] = str(self.root / "bin") + ":/usr/bin:/bin:/usr/sbin:/sbin"
        module = self.project / "modules/core/homebrew/homebrew.sh"
        module.write_text(module.read_text().replace('/opt/homebrew', str(self.root / 'absent'))
                          .replace('/usr/local', str(self.root / 'absent')))
        self.assertEqual(check(), b"homebrew_installation_requires_interaction")
        for category, item in (("app-store", "123"),):
            blueprint.write_text(selected.replace(f"[{category}]\n", f"[{category}]\n{item}\n"))
            self.assertEqual(check(), b"invalid_selected_input")
        blueprint.write_text(selected)
        environment["MACSEED_APPLICATION_SECURE_SELECTED"] = "true"
        self.assertEqual(check(), b"secure_bridge_required")
        self.assertFalse(Path(self.environment["TEST_CASK_LOG"]).exists())
        self.assertFalse((self.project / "config/.bundle-publication").exists())

    def test_rosetta_prerequisite_is_item_local_and_refreshable(self):
        metadata = self.cask_fixture(mixed=True)
        metadata['casks'][0]['caveats_rosetta'] = True
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(metadata))
        provider = self.project / 'modules/apps/adapters/homebrew_cask.py'
        fixture = """
class RosettaFixtureObserver(PublicObserver):
    @contract('rosetta')
    def rosetta_available(self):
        state = os.environ['TEST_ROSETTA_STATE']
        if state == 'error': raise OSError('fixture observation failure')
        return state != 'missing'
PublicObserver = RosettaFixtureObserver
"""
        provider.write_text(provider.read_text().replace("if __name__ == '__main__':", fixture + "\nif __name__ == '__main__':"))
        self.pack()
        for state in ('intel', 'available', 'missing', 'error', 'available'):
            with self.subTest(state=state):
                self.environment['TEST_ROSETTA_STATE'] = state
                prepared = self.plan_result()
                row = next(r for r in prepared['plan'] if r['domain'] == 'homebrew-casks')
                if state == 'missing':
                    self.assertEqual((row['disposition'], row['reason']), ('blocked', 'cask_rosetta_required'))
                    self.assertEqual(row['diagnostic'], {'primitive': 'rosetta', 'condition': 'installation_required'})
                    condition = next(c for c in prepared['readiness']['conditions'] if c['code'] == 'cask_rosetta_required')
                    self.assertEqual((condition['scope'], condition['status']), ('item', 'external_action_required'))
                    self.assertTrue(prepared['readiness']['ready'])
                    self.assertTrue(prepared['has_executable_changes'])
                    self.assertTrue(any(r['domain'] == 'homebrew-packages' and r['disposition'] == 'planned' for r in prepared['plan']))
                    only = self.plan_result(selection={'categories': [], 'items': {'homebrew-casks': [row['selection_item_id']]}})
                    self.assertTrue(only['readiness']['ready'])
                    self.assertFalse(only['has_executable_changes'])
                    result, events = self.execute(prepared['prepared_plan_id'])
                    self.assertEqual(result.returncode, 2, events)
                    self.assertTrue(events[-1]['data']['independent_work_completed'], events[-1])
                    self.assertTrue(Path(self.environment['TEST_CASK_STATE'] + '.formula').exists())
                    self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())
                elif state == 'error':
                    self.assertEqual(row['reason'], 'cask_metadata_unavailable')
                    self.assertFalse(prepared['readiness']['ready'])
                else:
                    self.assertEqual((row['action'], row['disposition']), ('install', 'planned'))
                    self.assertTrue(prepared['readiness']['ready'])
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())

    def test_ownership_conflict_skips_item_and_preserves_independent_work(self):
        metadata, prefix, caskroot = self.repair_cask_fixture()
        target = self.root / 'unowned-wrapper'
        target.write_text('foreign component')
        metadata['casks'][0]['artifacts'].append({'uninstall': [{'delete': str(target)}]})
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(metadata))
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('[homebrew-packages]\n', '[homebrew-packages]\nfixture-formula\n'))
        bundle.write_file(self.stage / 'generated/brew-packages.conf', b'fixture-formula\n')
        # Simulate a secondary inspection prerequisite in the later report only.
        entrypoint = self.project / 'bootstrap.sh'
        original = entrypoint.read_text()
        original = original.replace("printf '%s\\t%s\\n' \"$CASK_APPLICATION_CONDITION\" \"$index\"",
                                    "printf '%s\\t%s\\n' cask_metadata_unavailable \"$index\"")
        entrypoint.write_text(original)
        self.pack()
        prepared = self.plan_result()
        self.assertTrue(prepared['readiness']['ready'], prepared)
        cask = next(row for row in prepared['plan'] if row['domain'] == 'homebrew-casks')
        self.assertEqual(cask['reason'], 'cask_target_conflict')
        self.assertEqual(cask['diagnostic'], {'primitive': 'lifecycle', 'condition': 'ownership_unproven'})
        self.assertNotIn('qualification_id', cask)
        local = [c for c in prepared['readiness']['conditions'] if c.get('selected_item_index') == 1 and c['domain'] == 'homebrew-casks']
        self.assertTrue(local)
        self.assertTrue(all(c['scope'] == 'item' and c['code'] == 'cask_target_conflict' for c in local))
        result, events = self.execute(prepared['prepared_plan_id'])
        final = events[-1]['data']
        self.assertEqual(result.returncode, 2, events)
        self.assertTrue(final['independent_work_completed'])
        self.assertEqual(final['verification']['status'], 'complete')
        self.assertNotEqual(final['verification']['verdict'], 'selected_requirements_verified')
        self.assertTrue(Path(self.environment['TEST_CASK_STATE'] + '.formula').exists())
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())
        self.assertEqual(target.read_text(), 'foreign component')
        self.assertTrue(any(e['type'] == 'operation_record' and e['data'].get('outcome') == 'skipped'
                            and e['data'].get('reason') == 'cask_execution_requirements_unsupported' for e in events))

    def test_unsupported_cask_continues_independent_formula(self):
        metadata = self.cask_fixture(mixed=True)
        metadata["casks"][0]["artifacts"].append({"pkg": ["Fixture.pkg"]})
        Path(self.environment["TEST_CASK_METADATA"]).write_text(json.dumps(metadata))
        self.pack()
        prepared = self.plan_result()
        self.assertTrue(prepared['readiness']['ready'])
        self.assertTrue(prepared['has_executable_changes'])
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        final = events[-1]['data']
        self.assertEqual(final['code'], 'bootstrap_failed')
        self.assertTrue(final['independent_work_completed'])
        self.assertEqual(final['verification']['status'], 'complete')
        self.assertTrue(Path(self.environment['TEST_CASK_STATE'] + '.formula').exists())
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())
        self.assertTrue(any(e['type'] == 'operation_record' and
            e['data'].get('outcome') == 'skipped' and
            e['data'].get('reason') == 'cask_execution_requirements_unsupported' for e in events))
        self.assertIn('fixture-cask', (self.project / 'config/blueprint.conf').read_text())

    def mixed_unsupported_casks(self):
        base = self.cask_fixture()
        rows = {}
        for name in ('item-a', 'item-b', 'item-c', 'dependent'):
            row = json.loads(json.dumps(base['casks'][0]))
            row['token'] = name
            row['artifacts'][0]['target'] = str(self.home / 'Applications' / (name + '.app'))
            row['artifacts'][0]['app'] = [name + '.app']
            if name == 'item-b':
                row['artifacts'].append({'pkg': ['fixture.pkg']})
            if name == 'dependent':
                row['depends_on'] = {'cask': ['item-b']}
            rows[name] = row
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(rows))
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('fixture-cask\n',
                            'item-c\nitem-b\nitem-a\ndependent\n'))
        (self.stage / 'generated/brew-casks.conf').write_bytes(
                          b'item-a\nitem-b\nitem-c\ndependent\n')
        brew = self.root / 'bin/brew'
        brew.write_text("#!/usr/bin/env python3\n" + '''import json, os, plistlib, sys
from pathlib import Path
args = sys.argv[1:]
rows = json.loads(Path(os.environ['TEST_CASK_METADATA']).read_text())
if args == ['--prefix']: print('/opt/homebrew')
elif args == ['--version']: print('Homebrew 7.0.7')
elif args[:1] == ['help']: print(args[1] + ' --formula --cask --full-name --json --appdir')
elif args == ['list', '--formula', '--full-name']: pass
elif args == ['list', '--cask']:
    for token, row in rows.items():
        if Path(row['artifacts'][0]['target']).is_dir(): print(token)
elif args[:3] == ['info', '--json=v2', '--cask']:
    rows[args[3]]['installed'] = '1.0' if Path(rows[args[3]]['artifacts'][0]['target']).is_dir() else None
    print(json.dumps({'casks': [rows[args[3]]]}))
elif args[:2] == ['install', '--cask']:
    assert os.environ['HOMEBREW_NO_SUDO'] == '1'
    assert os.environ['HOMEBREW_NO_AUTO_UPDATE'] == '1'
    name = args[-1]
    with open(os.environ['TEST_CASK_LOG'], 'a') as out: out.write(name + '\\n')
    app = Path(rows[name]['artifacts'][0]['target'])
    (app / 'Contents/MacOS').mkdir(parents=True)
    (app / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'org.example.Fixture','CFBundleExecutable':'Fixture'}))
    binary = app / 'Contents/MacOS/Fixture'; binary.write_text('#!/bin/sh\\n'); binary.chmod(0o700)
else: sys.exit(2)
''')
        brew.chmod(0o700)
        return rows

    def test_mixed_unsupported_casks_keep_selection_and_execute_safe_items(self):
        self.mixed_unsupported_casks()
        self.pack()
        prepared = self.plan_result()
        self.assertTrue(prepared['readiness']['ready'], prepared)
        self.assertTrue(prepared['has_executable_changes'])
        rows = {row['item_id']: row for row in prepared['plan'] if row['domain'] == 'homebrew-casks'}
        self.assertEqual(set(rows), {'item-a', 'item-b', 'item-c', 'dependent'})
        for item in ('item-a', 'item-c'):
            self.assertEqual(rows[item]['disposition'], 'planned')
        for item in ('item-b', 'dependent'):
            self.assertEqual(rows[item]['disposition'], 'blocked')
            self.assertEqual(rows[item]['reason'], 'cask_execution_requirements_unsupported')
        conditions = [c for c in prepared['readiness']['conditions'] if c.get('scope') == 'item']
        self.assertEqual({c['selected_item_index'] for c in conditions}, {2, 4})
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        final = events[-1]['data']
        self.assertTrue(final['independent_work_completed'])
        self.assertEqual(final['verification']['status'], 'complete')
        self.assertGreater(final['verification']['unverified_count'], 0)
        self.assertEqual(Path(self.environment['TEST_CASK_LOG']).read_text().splitlines(), ['item-a', 'item-c'])
        operations = final['verification']['details']['operation_records']
        self.assertEqual({r['item_id'] for r in operations if r['domain'] == 'homebrew-casks' and r['outcome'] == 'skipped'}, {'item-b', 'dependent'})
        fresh = self.plan_result()
        fresh_rows = {r['item_id']: r for r in fresh['plan'] if r['domain'] == 'homebrew-casks'}
        self.assertEqual(fresh_rows['item-a']['disposition'], 'satisfied')
        self.assertEqual(fresh_rows['item-c']['disposition'], 'satisfied')
        self.assertFalse(fresh['has_executable_changes'])

    def test_cask_artifact_requirements_do_not_leak_across_orders(self):
        originals = self.mixed_unsupported_casks()
        rows = {}
        names = ('safe-a', 'unsafe-wrapper', 'safe-c', 'unsafe-binary', 'unsafe-cli')
        for name in names:
            row = json.loads(json.dumps(originals['item-a']))
            row['token'] = name
            target = str(self.home / 'Applications' / (name + '.app'))
            row['artifacts'] = [{'app': [name + '.app'], 'target': target}, {'zap': [{}]}]
            if name == 'safe-a': row['artifacts'].append({'uninstall': [{}]})
            if name in ('unsafe-wrapper', 'unsafe-cli'):
                arguments = {'executable': target + '/Contents/MacOS/cli'}
                if name == 'unsafe-cli': arguments['env'] = {'UNSAFE': 'value'}
                else: arguments['content'] = 'arbitrary script'
                row['artifacts'].append({'command_wrapper': [name, arguments],
                                         'target': '/opt/homebrew/bin/' + name})
            if name == 'unsafe-binary':
                row['artifacts'].append({'binary': ['/external/cli', {'target': name}],
                                         'target': '/opt/homebrew/bin/' + name})
            rows[name] = row
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(rows))
        blueprint = self.stage / 'blueprint.conf'
        original = blueprint.read_text()
        for source_order, config_order in ((names, tuple(reversed(names))),
                (tuple(reversed(names)), ('unsafe-cli', 'safe-c', 'safe-a', 'unsafe-binary', 'unsafe-wrapper'))):
            with self.subTest(order=source_order):
                blueprint.write_text(original.replace('item-c\nitem-b\nitem-a\ndependent\n',
                                                      ''.join(name + '\n' for name in source_order)))
                (self.stage / 'generated/brew-casks.conf').write_text(''.join(name + '\n' for name in config_order))
                if self.archive.exists(): self.archive.unlink()
                self.pack()
                prepared = self.plan_result()
                self.assertTrue(prepared['readiness']['ready'])
                self.assertTrue(prepared['has_executable_changes'])
                plan = {r['item_id']: r for r in prepared['plan'] if r['domain'] == 'homebrew-casks'}
                self.assertEqual(set(plan), set(names))
                for name in names:
                    unsupported = name.startswith('unsafe-')
                    self.assertEqual(plan[name]['disposition'], 'blocked' if unsupported else 'planned')
                    self.assertEqual(plan[name]['reason'], 'cask_execution_requirements_unsupported' if unsupported else None)
                    expected = 'restore:' + hashlib.sha256(('homebrew-casks\0' + name).encode()).hexdigest()
                    self.assertEqual(plan[name]['selection_item_id'], expected)
                conditions = [c for c in prepared['readiness']['conditions'] if c.get('scope') == 'item']
                self.assertEqual({source_order[c['selected_item_index'] - 1] for c in conditions},
                                 {'unsafe-wrapper', 'unsafe-binary', 'unsafe-cli'})
                self.assertEqual(prepared['prepared_plan_id'], self.plan_result()['prepared_plan_id'])
        # The previous first-blocker policy could not classify later items:
        # Preview proposed install for them even though the same classifier rejects them.
        environment = dict(self.environment, BLUEPRINT_FILE=str(blueprint),
                           BLUEPRINT_GENERATED_DIR=str(self.stage / 'generated'),
                           BUNDLE_RESTORE_ACTIVE='true', MACSEED_APPLICATION_EXECUTION='true',
                           MACSEED_APPLICATION_ALLOW_ITEM_SKIPS='false')
        previous = subprocess.run(['bash', './bootstrap.sh', '--application-readiness'],
                                  cwd=self.project, env=environment, capture_output=True)
        self.assertEqual(previous.returncode, 2)
        self.assertEqual(previous.stdout.decode().strip(), 'cask_execution_requirements_unsupported\t1')
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(Path(self.environment['TEST_CASK_LOG']).read_text().splitlines(), ['safe-c', 'safe-a'])
        operations = events[-1]['data']['verification']['details']['operation_records']
        self.assertEqual({r['item_id'] for r in operations if r['domain'] == 'homebrew-casks' and r['outcome'] == 'skipped'},
                         {'unsafe-wrapper', 'unsafe-binary', 'unsafe-cli'})
        self.assertTrue(events[-1]['data']['independent_work_completed'])
        self.assertEqual(events[-1]['data']['verification']['status'], 'complete')

    def test_accepted_unsupported_item_stays_skipped_after_late_metadata_change(self):
        self.mixed_unsupported_casks()
        self.pack()
        prepared = self.plan_result()
        entrypoint = self.project / 'bootstrap.sh'
        marker = '        run_module "Homebrew Casks" install_brew_casks'
        change = """        python3 -B - <<'FIXTURE'
import json, os
from pathlib import Path
path = Path(os.environ['TEST_CASK_METADATA'])
rows = json.loads(path.read_text())
rows['item-b']['artifacts'].pop()
path.write_text(json.dumps(rows))
FIXTURE
"""
        original = entrypoint.read_text()
        self.assertIn(marker, original)
        entrypoint.write_text(original.replace(marker, change + marker))
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(Path(self.environment['TEST_CASK_LOG']).read_text().splitlines(), ['item-a', 'item-c'])
        skipped = [e['data'] for e in events if e['type'] == 'operation_record' and e['data'].get('outcome') == 'skipped']
        self.assertTrue(any(r['item_id'] == 'item-b' and r['reason'] == 'cask_execution_requirements_unsupported' for r in skipped))

    def test_only_unsupported_work_cannot_execute(self):
        metadata = self.cask_fixture()
        metadata['casks'][0]['artifacts'].append({'pkg': ['fixture.pkg']})
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(metadata))
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('[workspace-folders]\nProjects\n', '[workspace-folders]\n'))
        self.pack()
        prepared = self.plan_result()
        self.assertFalse(prepared['has_executable_changes'])
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data']['code'], 'no_executable_work')
        self.assertFalse(events[-1]['data']['publication_started'])
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())

    def test_unsupported_cask_preserves_global_blocker_and_stale_plan(self):
        rows = self.mixed_unsupported_casks()
        self.pack()
        prepared = self.plan_result()
        rows['item-b']['artifacts'].pop()
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(rows))
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(events[-1]['data']['publication_started'])
        rows['item-b']['artifacts'].append({'pkg': ['fixture.pkg']})
        Path(self.environment['TEST_CASK_METADATA']).write_text(json.dumps(rows))
        brew = self.root / 'bin/brew'
        original = brew.read_text()
        brew.write_text(original.replace("if args == ['--prefix']: print('/opt/homebrew')", "if args == ['--prefix']: sys.exit(2)"))
        blocked = self.plan_result()
        self.assertFalse(blocked['readiness']['ready'])
        self.assertTrue(any(c['code'] == 'homebrew_unavailable' and c['scope'] == 'operation' for c in blocked['readiness']['conditions']))
        result, events = self.execute(blocked['prepared_plan_id'])
        self.assertEqual(events[-1]['data']['code'], 'homebrew_unavailable')
        self.assertFalse(events[-1]['data']['publication_started'])
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())

    def test_qualified_cask_cli_artifacts(self):
        metadata = self.cask_fixture()
        metadata['casks'][0]['installed'] = '1.0'
        module = self.project / 'modules/apps/adapters/homebrew.sh'
        # Registration opens every prefix component without following symlinks.
        prefix = (self.root / 'brew-prefix').resolve()
        (prefix / 'bin').mkdir(parents=True)
        module.write_text(module.read_text().replace('/opt/homebrew', str(prefix)))
        probe = self.project / 'modules/apps/adapters/homebrew.py'
        probe.write_text(probe.read_text().replace('/opt/homebrew', str(prefix)))
        brew = self.root / 'bin/brew'
        brew.write_text(brew.read_text().replace('echo /opt/homebrew', 'echo ' + str(prefix)))
        path = Path(self.environment['TEST_CASK_METADATA'])
        app = metadata['casks'][0]['artifacts'][0]['target']
        command = ['bash', '-c', 'source modules/apps/brew-casks.sh; '
                   'cask_application_readiness fixture-cask >/dev/null 2>&1; '
                   'printf "%s" "$CASK_APPLICATION_CONDITION"']
        def check(artifact):
            value = json.loads(json.dumps(metadata))
            value['casks'][0]['artifacts'].append(artifact)
            path.write_text(json.dumps(value))
            return subprocess.run(command, cwd=self.project, env=self.environment,
                                  capture_output=True).stdout.decode()
        artifacts = [
            {'binary': [app + '/Contents/MacOS/cli', {'target': 'fixture-cli'}],
             'target': str(prefix / 'bin/fixture-cli')},
            {'command_wrapper': ['fixture-cli', {'executable': app + '/Contents/MacOS/cli'}],
             'target': str(prefix / 'bin/fixture-cli')},
            {'command_wrapper': ['fixture-cli', {'executable': app + '/Contents/MacOS/cli',
                                                'args': ['--cli']}],
             'target': str(prefix / 'bin/fixture-cli')},
        ]
        self.pack()
        for artifact in artifacts:
            with self.subTest(artifact=artifact):
                self.assertEqual(check(artifact), 'ready')
                prepared = self.plan_result()
                self.assertTrue(prepared['readiness']['ready'])
                row = next(r for r in prepared['plan'] if r['domain'] == 'homebrew-casks')
                self.assertEqual(row['disposition'], 'planned')
                conflict = prefix / 'bin/fixture-cli'
                conflict.symlink_to('/missing')
                self.assertEqual(check(artifact), 'cask_target_conflict')
                conflict.unlink()
        bad = []
        for executable in ('/external/cli', app + '/Contents/../cli', app + '/Contents//cli'):
            item = json.loads(json.dumps(artifacts[1]))
            item['command_wrapper'][1]['executable'] = executable
            bad.append(item)
        for key, value in (('content', 'echo unsafe'), ('env', {'UNSAFE': 'value'}), ('args', '--cli'),
                           ('args', [None]), ('args', ['bad\nargument'])):
            item = json.loads(json.dumps(artifacts[1]))
            item['command_wrapper'][1][key] = value
            bad.append(item)
        for target in ('/usr/bin/fixture-cli', str(prefix / 'bin/other')):
            item = json.loads(json.dumps(artifacts[0]))
            item['target'] = target
            bad.append(item)
        item = json.loads(json.dumps(artifacts[0]))
        item['binary'][1]['target'] = '../fixture-cli'
        bad.append(item)
        for artifact in bad:
            with self.subTest(rejected=artifact):
                self.assertEqual(check(artifact), 'cask_execution_requirements_unsupported')
        # Homebrew success with a missing CLI target cannot pass final Verification.
        check(artifacts[2])
        prepared = self.plan_result()
        result, events = self.execute(prepared['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertGreater(events[-1]['data']['verification']['mismatch_count'], 0)
        self.assertTrue(Path(self.environment['TEST_CASK_LOG']).is_file(), events)
        self.assertEqual(Path(self.environment['TEST_CASK_LOG']).read_text(), 'install\n')
        # Mock Homebrew owns artifact creation; Macseed only delegates and verifies.
        import shlex
        mock_artifacts = """import json, os
from pathlib import Path
row = json.loads(Path(os.environ['TEST_CASK_METADATA']).read_text())['casks'][0]
a = row['artifacts'][-1]
exe = Path(a['binary'][0] if 'binary' in a else a['command_wrapper'][1]['executable'])
exe.parent.mkdir(parents=True, exist_ok=True); exe.write_text('#!/bin/sh\\n'); exe.chmod(0o700)
target = Path(a['target'])
source = exe if 'binary' in a else target.parent.parent / 'Caskroom' / row['token'] / row['installed'] / '.homebrew-command-wrappers' / a['command_wrapper'][0]
source.parent.mkdir(parents=True, exist_ok=True); source.write_text('#!/bin/sh\\n'); source.chmod(0o700)
target.symlink_to(source)
"""
        brew.write_text(brew.read_text().replace('mkdir "$TEST_CASK_TARGET"',
                        'mkdir "$TEST_CASK_TARGET"; python3 -B -c ' + shlex.quote(mock_artifacts)))
        for artifact in artifacts:
            shutil.rmtree(app)
            Path(self.environment['TEST_CASK_STATE']).unlink()
            (prefix / 'bin/fixture-cli').unlink(missing_ok=True)
            check(artifact)
            prepared = self.plan_result()
            result, events = self.execute(prepared['prepared_plan_id'])
            self.assertEqual(result.returncode, 0, events)
            self.assertEqual(events[-2]['data']['verification']['verdict'],
                             'selected_requirements_verified')
            fresh = self.plan_result()
            row = next(r for r in fresh['plan'] if r['domain'] == 'homebrew-casks')
            self.assertEqual(row['disposition'], 'satisfied')

    def test_cask_metadata_artifact_boundary(self):
        metadata = self.cask_fixture()
        path = Path(self.environment["TEST_CASK_METADATA"])
        command = ['bash', '-c', 'source modules/apps/brew-casks.sh; '
                   'cask_application_readiness fixture-cask >/dev/null 2>&1; '
                   'printf "%s" "$CASK_APPLICATION_CONDITION"']
        def check(value):
            path.write_text(json.dumps(value))
            return subprocess.run(command, cwd=self.project, env=self.environment,
                                  stdout=subprocess.PIPE, check=False).stdout.decode()
        self.assertEqual(check(metadata), "ready")
        for artifact in ("pkg", "installer", "binary", "suite", "preflight", "postflight",
                         "preflight_steps", "postflight_steps", "generated_script", "service",
                         "unknown"):
            value = json.loads(json.dumps(metadata))
            value["casks"][0]["artifacts"].append({artifact: None})
            with self.subTest(artifact=artifact):
                self.assertEqual(check(value), "cask_execution_requirements_unsupported")
        for artifact in ("zap", "uninstall"):
            value = json.loads(json.dumps(metadata))
            value["casks"][0]["artifacts"].append({artifact: [{}]})
            self.assertEqual(check(value), "ready")
        for key, value in (("caveats", "EULA"),
                           ("depends_on", {"unknown": ["helper"]}), ("container", {"type": "pkg"}),
                           ("disabled", True), ("tap", "third-party/tap"), ("rename", ["something"])):
            candidate = json.loads(json.dumps(metadata))
            candidate["casks"][0][key] = value
            self.assertEqual(check(candidate), "cask_execution_requirements_unsupported")
        self.assertEqual(check({"casks": []}), "homebrew_metadata_incompatible")
        Path(self.environment["TEST_CASK_TARGET"]).mkdir()
        self.assertEqual(check(metadata), "cask_target_conflict")
        Path(self.environment["TEST_CASK_TARGET"]).rmdir()
        (self.home / "Applications").rmdir()
        self.assertEqual(check(metadata), "ready")  # Homebrew can create the absent app directory.

    def vscode_fixture(self, bundled=False, mixed=False):
        if mixed:
            self.cask_fixture(mixed=True)
            (self.root / "bin/jq").symlink_to(shutil.which("jq"))
        else:
            self.allow_application_bootstrap()
            brew = self.root / "bin/brew"
            brew.write_text("#!/bin/bash\necho /opt/homebrew\n")
            brew.chmod(0o700)
        self.environment.update(TEST_EXTENSION_STATE=str(self.root / "extension-state"),
                                TEST_EXTENSION_LOG=str(self.root / "extension-log"),
                                TEST_BOUNDARY=str(self.root / "boundary"),
                                PATH=str(self.root / "bin") + ":/usr/bin:/bin:/usr/sbin:/sbin")
        # Replace only the standard system bundle location in this isolated copy.
        system_app = self.root / "Applications/Visual Studio Code.app"
        module = self.project / "modules/vscode/extensions.sh"
        module.write_text(module.read_text().replace('"/Applications/Visual Studio Code.app"',
                                                    '"' + str(system_app) + '"'))
        if bundled:
            code = system_app / "Contents/Resources/app/bin/code"
            code.parent.mkdir(parents=True)
        else:
            code = self.root / "bin/code"
        code.write_text('''#!/bin/bash
case "$*" in
  --list-extensions)
    [[ "${TEST_EXTENSION_OBSERVATION_FAIL:-false}" != true ]] || exit 2
    echo already.extension
    [[ ! -f "$TEST_EXTENSION_STATE" ]] || echo publisher.fixture ;;
  "--install-extension publisher.fixture")
    if [[ "${MACSEED_APPLICATION_EXECUTION:-false}" == true ]]; then
      [[ ! -t 0 && ! -t 1 && -f "$TEST_BOUNDARY" ]] || exit 2
      if (: </dev/tty) 2>/dev/null; then exit 2; fi
      read -r input && exit 2
    fi
    echo "$*" >> "$TEST_EXTENSION_LOG"
    [[ "${TEST_EXTENSION_FAIL:-false}" != true ]] || exit 2
    touch "$TEST_EXTENSION_STATE" ;;
  *) exit 2 ;;
esac
exit 0
''')
        code.chmod(0o700)
        entrypoint = self.project / "bootstrap.sh"
        entrypoint.write_text(entrypoint.read_text().replace(
            "    printf 'mutation_may_have_started\\n'", '    touch "$TEST_BOUNDARY"\n' +
            "    printf 'mutation_may_have_started\\n'"))
        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace('[vscode-extensions]\n',
                             '[vscode-extensions]\nalready.extension\npublisher.fixture\n'))
        bundle.write_file(self.stage / "generated/vscode-extensions.conf",
                          b"already.extension\npublisher.fixture\n")
        return code

    def test_vscode_restore_production_and_convergence(self):
        self.vscode_fixture(mixed=True)
        settings = self.home / "Library/Application Support/Code/User/settings.json"
        settings.parent.mkdir(parents=True)
        settings.write_text('{"unchanged":true}')
        self.pack()
        plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        result, events = self.execute(plan)
        self.assertEqual(result.returncode, 0, events)
        self.assertTrue(Path(self.environment["TEST_EXTENSION_STATE"]).exists())
        self.assertTrue(Path(self.environment["TEST_CASK_STATE"]).exists())
        self.assertTrue(Path(self.environment["TEST_CASK_STATE"] + ".formula").exists())
        final = events[-2]["data"]
        self.assertEqual(final["verification"]["verdict"], "selected_requirements_verified")
        self.assertTrue(final["target_mutation_may_have_started"])
        self.assertNotIn(b"Would install", result.stdout)
        self.assertNotIn(str(self.home).encode(), result.stdout)
        next_plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        self.assertEqual(self.execute(next_plan)[0].returncode, 0)
        self.assertEqual(Path(self.environment["TEST_EXTENSION_LOG"]).read_text(),
                         "--install-extension publisher.fixture\n")
        self.assertEqual(settings.read_text(), '{"unchanged":true}')

    def test_vscode_bundled_cli_without_path(self):
        self.vscode_fixture(bundled=True)
        self.pack()
        result, prepared = self.invoke()
        self.assertEqual(result.returncode, 0, prepared)
        self.assertTrue(any(row["module"] == "preview_vscode_extensions" and row["planned"]
                            for row in prepared[1]["data"]["modules"]))
        self.assertIn({"domain": "vscode-extensions", "code": "vscode_bundled_cli",
                       "status": "safely_satisfiable", "scope": "operation"}, prepared[1]["data"]["readiness"]["conditions"])
        result, events = self.execute(prepared[1]["data"]["prepared_plan_id"])
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-2]["data"]["verification"]["verdict"],
                         "selected_requirements_verified")
        self.assertFalse((self.root / "bin/code").exists())
        # Without application context, the original CLI PATH-only policy remains.
        human = subprocess.run(['bash', '-c', 'warning() { :; }; '
                                'source modules/vscode/extensions.sh; check_vscode_cli'],
                               cwd=self.project, env=self.environment, stdout=subprocess.PIPE,
                               check=False)
        self.assertEqual(human.returncode, 1)

    def test_vscode_prerequisites_before_publication(self):
        code = self.vscode_fixture()
        self.pack()
        for state, expected in (("missing", "vscode_cli_required"),
                                ("broken", "vscode_cli_unavailable")):
            if state == "missing":
                original = code.read_text()
                code.unlink()
            else:
                code.write_text("#!/bin/bash\nexit 2\n")
                code.chmod(0o700)
            prepared_result, prepared = self.invoke()
            self.assertEqual(prepared_result.returncode, 0, prepared)
            result, events = self.execute(prepared[1]["data"]["prepared_plan_id"])
            self.assertEqual(result.returncode, 2)
            self.assertEqual(events[-1]["data"]["code"], expected)
            self.assertFalse(events[-1]["data"]["publication_started"])
            self.assertFalse(Path(self.environment["TEST_EXTENSION_LOG"]).exists())
            self.assertIn("publisher.fixture", (self.stage / "blueprint.conf").read_text())
            self.assertNotIn(b"Would install", result.stdout)
        code.write_text(original)
        code.chmod(0o700)
        blueprint = self.stage / "blueprint.conf"
        contents = blueprint.read_text()
        blueprint.write_text(contents.replace("already.extension\n", "").replace("publisher.fixture\n", ""))
        self.environment["TEST_EXTENSION_OBSERVATION_FAIL"] = "true"
        self.archive = self.root / "no-extensions.mbt"
        self.pack()
        prepared = self.invoke()[1][1]["data"]["prepared_plan_id"]
        self.assertEqual(self.execute(prepared)[0].returncode, 0)

    def test_vscode_install_failure_preserves_mutation(self):
        self.vscode_fixture()
        self.environment["TEST_EXTENSION_FAIL"] = "true"
        self.pack()
        plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        result, events = self.execute(plan)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]["data"]["code"], "bootstrap_failed")
        self.assertTrue(events[-1]["data"]["target_mutation_may_have_started"])
        self.assertFalse(Path(self.environment["TEST_EXTENSION_STATE"]).exists())

    def test_vscode_bundle_ambiguity_and_broken_launcher(self):
        code = self.vscode_fixture(bundled=True)
        user_app = self.home / "Applications/Visual Studio Code.app"
        user_app.mkdir(parents=True)
        self.pack()
        plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        result, events = self.execute(plan)
        self.assertEqual(events[-1]["data"]["code"], "vscode_cli_ambiguous")
        self.assertFalse(events[-1]["data"]["publication_started"])
        user_app.rmdir()
        code.chmod(0o600)
        plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        result, events = self.execute(plan)
        self.assertEqual(events[-1]["data"]["code"], "vscode_cli_unavailable")
        self.assertFalse(events[-1]["data"]["publication_started"])

    def repository_fixture(self, remote="https://example.test/public.git", mixed=False):
        if mixed:
            self.vscode_fixture(mixed=True)
        else:
            self.allow_application_bootstrap()
        self.environment.update(TEST_REPO_LOG=str(self.root / "repo-log"),
                                TEST_REPO_REMOTE=remote,
                                TEST_BOUNDARY=str(self.root / "boundary"))
        entrypoint = self.project / "bootstrap.sh"
        entrypoint.write_text(entrypoint.read_text().replace(
            "    printf 'mutation_may_have_started\\n'", '    touch "$TEST_BOUNDARY"\n' +
            "    printf 'mutation_may_have_started\\n'"))
        git = self.root / "bin/git"
        git.write_text('''#!/bin/bash
[[ "${TEST_GIT_BROKEN:-false}" != true ]] || exit 2
case "$1" in
 --version) echo 'git version fixture'; exit 0 ;;
 check-ref-format) echo "${@: -1}"; exit 0 ;;
 -c)
   [[ "$GIT_TERMINAL_PROMPT" == 0 && "$GIT_ASKPASS" == /usr/bin/false && "$GIT_ATTR_NOSYSTEM" == 1 &&
      "$GIT_EDITOR" == /usr/bin/false && "$GIT_SEQUENCE_EDITOR" == /usr/bin/false && "$GIT_PAGER" == cat ]] || exit 2
   if [[ "$GIT_SSH_COMMAND" == /usr/bin/false ]]; then
     [[ "$*" == '-c credential.helper= -c credential.interactive=false -c core.hooksPath=/dev/null -c core.fsmonitor=false -c core.attributesFile=/dev/null -c gc.auto=0 -c maintenance.auto=false -c submodule.recurse=false -c protocol.allow=never -c protocol.https.allow=always -c protocol.ssh.allow=always -c protocol.file.allow=always clone --progress --no-local --no-recurse-submodules --template= -- '* ]] || exit 2
     echo "human:clone ${@: -2}" >> "$TEST_REPO_LOG"; exit 0
   fi
   [[ "$SSH_ASKPASS_REQUIRE" == never && "$GIT_SSH_COMMAND" == *'BatchMode=yes'* &&
      "$GIT_SSH_COMMAND" == *'StrictHostKeyChecking=yes'* &&
      "$GIT_SSH_COMMAND" == *'UpdateHostKeys=no'* ]] || exit 2
   [[ "$*" == '-c credential.helper= -c credential.interactive=false -c core.hooksPath=/dev/null -c core.fsmonitor=false -c core.attributesFile=/dev/null -c gc.auto=0 -c maintenance.auto=false -c submodule.recurse=false -c protocol.allow=never -c protocol.https.allow=always -c protocol.ssh.allow=always -c protocol.file.allow=always clone --progress --no-local --no-recurse-submodules --template= --branch main -- '* ]] || exit 2
   [[ "$GIT_SSH_COMMAND" == *'ControlPath=none'* && "$GIT_SSH_COMMAND" == *'-F /dev/null'* ]] || exit 2
   [[ ! -t 0 && ! -t 1 && -f "$TEST_BOUNDARY" ]] || exit 2
   if (: </dev/tty) 2>/dev/null; then exit 2; fi
   read -r input && exit 2
   target="${@: -1}"
   echo clone >> "$TEST_REPO_LOG"
   mkdir -p "$target"
   [[ "${TEST_CLONE_FAIL:-false}" != true ]] || exit 2
   mkdir "$target/.git"
   [[ "${TEST_CHECKOUT_FAIL:-false}" != true ]] || exit 2
   echo main > "$target/.branch"
   exit 0 ;;
 -C)
   target="$2"; shift 2
   if [[ "$1" == config && "$2" == --local && "$3" == --no-includes && "$4" == --name-only && "$5" == --get-regexp ]]; then exit 1; fi
    if [[ "$1" == -c ]]; then
        [[ "$2" == core.attributesFile=/dev/null && "$3" == -c && "$4" == core.hooksPath=/dev/null &&
           "$5" == -c && "$6" == core.fsmonitor=false ]] || exit 2
        shift 6
        if [[ "$1" == -c && "$2" == submodule.recurse=false ]]; then shift 2; fi
    fi
   case "$1" in
     rev-parse) echo true ;;
     remote) echo "${TEST_ORIGIN:-$TEST_REPO_REMOTE}" ;;
     branch) cat "$target/.branch" ;;
     diff) [[ "${TEST_DIRTY:-false}" != true ]] || exit 1 ;;
     checkout)
       [[ "$2" == --no-overwrite-ignore && "$#" == 3 ]] || exit 2
       [[ "${TEST_CHECKOUT_FAIL:-false}" != true ]] || exit 2
       echo "$3" > "$target/.branch"; echo checkout >> "$TEST_REPO_LOG" ;;
     *) exit 2 ;;
   esac
   exit 0 ;;
 *) exit 0 ;;
esac
''')
        git.chmod(0o700)
        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace('[git-repositories]\n',
                                                              '[git-repositories]\nrepo\n'))
        bundle.write_file(self.stage / "generated/workspace/repositories.conf",
                          ('[repo]\nNAME="repo"\nPATH="/Users/source/Projects/repo"\n'
                           f'REMOTE="{remote}"\nDEFAULT_BRANCH="main"\n'
                           'CURRENT_BRANCH="main"\nHAS_UNCOMMITTED_CHANGES="false"\n'
                           'HAS_VSCODE_FOLDER="false"\nHAS_SETTINGS="false"\n'
                           'HAS_TASKS="false"\nHAS_LAUNCH="false"\n'
                           'HAS_EXTENSIONS="false"\n').encode())
        return self.home / "Projects/repo"

    def test_repository_preview_identity_with_reversed_config_order(self):
        self.repository_fixture()
        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace(
            '[git-repositories]\nrepo\n', '[git-repositories]\nrepo-b\nrepo-a\n'))
        config = self.stage / "generated/workspace/repositories.conf"
        template = config.read_text()
        config.write_text(template.replace('repo', 'repo-a') +
                          template.replace('repo', 'repo-b'))
        existing = self.home / "Projects/repo-a"
        existing.mkdir(parents=True)
        (existing / '.git').mkdir()
        (existing / '.branch').write_text('main\n')
        (existing / 'user-content').write_text('preserve\n')
        self.pack()
        # Capture canonicalizes source HOME; unpack expands each ~/ target to
        # this disposable HOME, independently of Blueprint/config ordering.
        with tarfile.open(self.archive) as archive:
            member = next(m for m in archive.getmembers()
                          if m.name.endswith('workspace/repositories.conf'))
            self.assertIn(b'PATH="~/Projects/repo-a"', archive.extractfile(member).read())
        for selected in (None, {'categories': [], 'items': {'git-repositories': [
                'restore:' + hashlib.sha256(
                    ('git-repositories\0repo-a').encode()).hexdigest()]}}):
            result, events = self.invoke(selection=selected)
            self.assertEqual(result.returncode, 0, events)
            plan = events[1]['data']
            rows = {row['display_name']: row for row in plan['plan']
                    if row['domain'] == 'git-repositories'}
            self.assertEqual(rows['repo-a']['disposition'], 'satisfied')
            self.assertEqual(rows['repo-a']['action'], 'none')
            if selected is None:
                self.assertEqual(rows['repo-a']['item_id'], '2')
                self.assertEqual(rows['repo-b']['item_id'], '1')
                self.assertEqual(rows['repo-b']['disposition'], 'planned')
                self.assertEqual(rows['repo-b']['action'], 'clone')
            else:
                self.assertEqual(set(rows), {'repo-a'})
                self.assertEqual(rows['repo-a']['item_id'], '1')
            self.assertEqual(plan['prepared_plan_id'],
                             self.invoke(selection=selected)[1][1]['data']['prepared_plan_id'])
        self.assertFalse((self.home / 'Projects/repo-b').exists())
        self.assertEqual((existing / 'user-content').read_text(), 'preserve\n')
        self.assertFalse((self.root / 'repo-log').exists())
        self.assertFalse((self.root / 'mutations').exists())
        self.assertFalse((self.project / 'config/generated').exists())
        prepared = self.invoke()[1][1]['data']['prepared_plan_id']
        changed = self.home / 'Projects/repo-b'
        changed.mkdir()
        (changed / '.git').mkdir()
        (changed / '.branch').write_text('main\n')
        result, events = self.execute(prepared)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan', events)
        self.assertEqual(result.returncode, 2)
        self.assertFalse(events[-1]['data']['publication_started'])
        self.assertFalse((self.root / 'repo-log').exists())
        self.assertFalse((self.project / 'config/generated').exists())

    def test_repository_clone_convergence_and_existing_coverage(self):
        target = self.repository_fixture(mixed=True)
        self.pack()
        plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        result, events = self.execute(plan)
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual((target / ".branch").read_text().strip(), "main")
        self.assertEqual(events[-2]["data"]["verification"]["verdict"],
                         "selected_requirements_verified")
        self.assertNotIn(str(target).encode(), result.stdout)
        self.assertNotIn(b"example.test", result.stdout)
        plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        self.assertEqual(self.execute(plan)[0].returncode, 0)
        self.assertEqual((self.root / "repo-log").read_text(), "clone\n")
        self.assertTrue(Path(self.environment["TEST_CASK_STATE"]).exists())
        self.assertTrue(Path(self.environment["TEST_CASK_STATE"] + ".formula").exists())
        self.assertTrue(Path(self.environment["TEST_EXTENSION_STATE"]).exists())

    def test_repository_conflicts_before_publication(self):
        target = self.repository_fixture()
        target.parent.mkdir(parents=True)
        self.pack()
        for kind in ("file", "directory", "wrong-origin", "dirty"):
            if kind == "file":
                target.write_text("user data")
            else:
                target.mkdir(exist_ok=True)
            if kind in ("wrong-origin", "dirty"):
                (target / ".git").mkdir(exist_ok=True)
                (target / ".branch").write_text("other")
                self.environment["TEST_ORIGIN"] = ("wrong" if kind == "wrong-origin"
                                                   else self.environment["TEST_REPO_REMOTE"])
                self.environment["TEST_DIRTY"] = "true"
            result, prepared = self.invoke()
            self.assertEqual(result.returncode, 0, prepared)
            result, events = self.execute(prepared[1]["data"]["prepared_plan_id"])
            self.assertEqual(events[-1]["data"]["code"], "repository_target_conflict")
            self.assertFalse(events[-1]["data"]["publication_started"])
            self.assertFalse((self.root / "repo-log").exists())
            if kind == "file":
                self.assertEqual(target.read_text(), "user data")
                target.unlink()

    def test_repository_git_prerequisites(self):
        self.repository_fixture()
        self.pack()
        for state, expected in (("broken", "git_unavailable"), ("missing", "git_required")):
            if state == "broken":
                self.environment["TEST_GIT_BROKEN"] = "true"
            else:
                # Simulate absence in the isolated capability probe without host fallback.
                module = self.project / "modules/bootstrap/workspace/repositories-helpers.sh"
                module.write_text(module.read_text().replace('$(command -v git)', '$(false)').replace('<<< "$PATH"', '<<< "/nonexistent"'))
            result, prepared = self.invoke()
            self.assertEqual(result.returncode, 0, prepared)
            result, events = self.execute(prepared[1]["data"]["prepared_plan_id"])
            self.assertEqual(events[-1]["data"]["code"], expected)
            self.assertFalse(events[-1]["data"]["publication_started"])
            self.assertIn("repo", (self.stage / "blueprint.conf").read_text())

    def test_repository_partial_failure_and_ssh_boundary(self):
        target = self.repository_fixture(remote="git@example.test:public.git")
        self.environment["TEST_CLONE_FAIL"] = "true"
        self.pack()
        plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        result, events = self.execute(plan)
        self.assertEqual(result.returncode, 2, events)
        self.assertTrue(events[-1]["data"]["target_mutation_may_have_started"])
        self.assertTrue(target.is_dir())
        self.assertFalse((target / ".git").exists())
        plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        result, events = self.execute(plan)
        self.assertEqual(events[-1]["data"]["code"], "repository_target_conflict")
        self.assertEqual((self.root / "repo-log").read_text(), "clone\n")

    def test_repository_unselected_and_human_clone(self):
        self.repository_fixture()
        result = subprocess.run(["bash", "-c",
            'source modules/bootstrap/workspace/repositories-helpers.sh; '
            'repository_clone "$TEST_REPO_REMOTE" "$HOME/disposable"'],
            cwd=self.project, env=self.environment, check=False)
        self.assertEqual(result.returncode, 0)
        self.assertEqual((self.root / "repo-log").read_text(),
                         f"human:clone {self.environment['TEST_REPO_REMOTE']} {self.home}/disposable\n")
        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace('[git-repositories]\nrepo\n',
                                                          '[git-repositories]\n'))
        self.environment["TEST_GIT_BROKEN"] = "true"
        self.pack()
        result, prepared = self.invoke()
        self.assertEqual(result.returncode, 0, prepared)
        self.assertEqual(self.execute(prepared[1]["data"]["prepared_plan_id"])[0].returncode, 0)

    def test_repository_unavailable_branch_is_execution_failure(self):
        target = self.repository_fixture()
        self.environment["TEST_CHECKOUT_FAIL"] = "true"
        self.pack()
        plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        result, events = self.execute(plan)
        self.assertEqual(result.returncode, 2, events)
        self.assertEqual(events[-1]["data"]["code"], "bootstrap_failed")
        self.assertTrue(events[-1]["data"]["target_mutation_may_have_started"])
        self.assertFalse((target / ".branch").exists())

    def test_repository_credentials_rejected_privately(self):
        self.repository_fixture(remote="https://user:secret@example.test/private.git")
        self.pack()
        result, events = self.invoke()
        self.assertEqual(result.returncode, 2)
        self.assertNotIn(b"secret", result.stdout + result.stderr)
        logs = b"".join(p.read_bytes() for p in (self.project / "logs").rglob("*.log"))
        self.assertNotIn(b"secret", logs)

    def mas_fixture(self, mixed=False):
        if mixed:
            self.repository_fixture(mixed=True)
        else:
            self.allow_application_bootstrap()
            self.environment["TEST_BOUNDARY"] = str(self.root / "boundary")
            entrypoint = self.project / "bootstrap.sh"
            entrypoint.write_text(entrypoint.read_text().replace(
                "    printf 'mutation_may_have_started\\n'", '    touch "$TEST_BOUNDARY"\n' +
                "    printf 'mutation_may_have_started\\n'"))
        self.environment.update(TEST_MAS_STATE=str(self.root / "mas-state"),
                                TEST_MAS_LOG=str(self.root / "mas-log"),
                                PATH=str(self.root / "bin") + ":/usr/bin:/bin:/usr/sbin:/sbin")
        sudo = self.root / "bin/sudo"
        sudo.write_text('''#!/bin/bash
[[ "$1" == -n ]] || exit 2
[[ "$2" != true ]] || exit 0
[[ "$2" == /usr/bin/env && "$3" == MAS_NO_AUTO_INDEX=1 ]] || exit 2
shift
exec "$@"
''')
        mas = self.root / "bin/mas"
        mas.write_text('''#!/bin/bash
[[ "$MAS_NO_AUTO_INDEX" == 1 ]] || exit 2
case "$1" in
 version)
   [[ "${TEST_MAS_BROKEN:-false}" != true ]] || exit 2
   echo 3.0.0 ;;
 list)
   [[ "${TEST_MAS_OBSERVATION_FAIL:-false}" != true ]] || {
     echo 'private-account@example.test' >&2; exit 2;
   }
   echo '111 Installed Fixture (1.0)'
   [[ ! -f "$TEST_MAS_STATE" ]] || echo '222 Missing Fixture (1.0)' ;;
 install)
   # Forbidden-call tripwire; Assisted Restore must never request installation.
   echo "install:$2" >> "$TEST_MAS_LOG"
   exit 99 ;;
 *) exit 2 ;;
esac
exit 0
''')
        mas.chmod(0o700)
        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace('[app-store]\n',
                                                          '[app-store]\n111\n222\n'))
        bundle.write_file(self.stage / "generated/appstore.conf",
                          b"111|Installed Fixture\n222|Missing Fixture\n")
        return mas

    def test_readiness_report_validates_private_inputs_once(self):
        self.mas_fixture()
        self.select_formula()
        self.formula_cli()
        self.pack()
        calls = self.root / 'startup-validations'
        self.environment['TEST_VALIDATIONS'] = str(calls)
        inventories = self.root / 'mas-inventories'
        self.environment['TEST_MAS_INVENTORIES'] = str(inventories)
        mas = self.root / 'bin/mas'
        mas.write_text(mas.read_text().replace(' list)\n',
            ' list)\n   printf "%s\\n" "${BUNDLE_RESTORE_PREVIEW:-false}" >> "$TEST_MAS_INVENTORIES"\n'))
        entrypoint = self.project / 'bootstrap.sh'
        original = entrypoint.read_text()
        entrypoint.write_text(original.replace('bootstrap_run_startup_validation() {',
            'bootstrap_run_startup_validation() {\n    printf "validation\\n" >> "$TEST_VALIDATIONS"'))
        self.plan_result()
        # Preview validates once; the separate read-only requirements report once,
        # regardless of how many domains it then inspects.
        self.assertEqual(calls.read_text().splitlines(), ['validation', 'validation'])
        # App Store readiness is nonblocking and never probes installation tools.
        self.assertEqual(inventories.read_text().splitlines(), ['true'])

    def test_assisted_appstore_mixed_restore_and_manual_convergence(self):
        self.mas_fixture(mixed=True)
        self.pack()
        plan = self.plan_result()
        self.assertEqual(plan['scope_warnings'], [])
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 0, events)
        evidence = events[-2]['data']
        self.assertEqual(evidence['verification']['verdict'], 'differences_detected')
        self.assertTrue(evidence['target_mutation_may_have_started'])
        self.assertFalse((self.root / 'mas-log').exists())
        for state in ('TEST_CASK_STATE', 'TEST_EXTENSION_STATE'):
            self.assertTrue(Path(self.environment[state]).exists())
        self.assertTrue(Path(self.environment['TEST_CASK_STATE'] + '.formula').exists())
        self.assertTrue((self.home / 'Projects/repo/.git').is_dir())
        # Simulate manual installation only by changing this fixture's inventory.
        Path(self.environment['TEST_MAS_STATE']).touch()
        refreshed = self.plan_result()
        self.assertNotEqual(refreshed['prepared_plan_id'], plan['prepared_plan_id'])
        self.assertTrue(all(row['disposition'] == 'satisfied' for row in refreshed['plan'] if row['domain'] == 'app-store'))
        stale, stale_events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(stale_events[-1]['data']['code'], 'stale_plan')
        repeated, repeated_events = self.execute(refreshed['prepared_plan_id'])
        self.assertEqual(repeated.returncode, 0, repeated_events)
        self.assertEqual(repeated_events[-2]['data']['verification']['verdict'], 'selected_requirements_verified')
        self.assertFalse((self.root / 'mas-log').exists())
        self.assertNotIn(b'private-account', result.stdout + result.stderr)

    def duplicate_application_fixture(self, legacy=False):
        self.cask_fixture(mixed=True)
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('[app-store]\n', '[app-store]\n747648890\n425264550\n'))
        bundle.write_file(self.stage / 'generated/appstore.conf', b'747648890|Telegram\n425264550|Other application\n')
        mas = self.root / 'bin/mas'
        mas.write_text('#!/bin/bash\n[[ "$*" == list ]] || exit 99\necho "425264550 Other application (1.0)"\n')
        mas.chmod(0o700)
        if legacy:
            app = Path(self.environment['TEST_CASK_TARGET'])
            (app / 'Contents/MacOS').mkdir(parents=True)
            (app / 'Contents/Info.plist').write_bytes(plistlib.dumps({
                'CFBundleIdentifier': 'org.example.Fixture', 'CFBundleExecutable': 'Fixture'}))
            executable = app / 'Contents/MacOS/Fixture'
            executable.write_text('#!/bin/sh\n'); executable.chmod(0o700)
            Path(self.environment['TEST_CASK_STATE']).touch()
            brew = self.root / 'bin/brew'
            brew.write_text(brew.read_text().replace('"info --json=v2 --cask fixture-cask")',
                '"info --json=v2 --cask fixture-cask"|"info --json=v2 --installed --cask")'))
        else:
            bundle.write_file(self.stage / 'generated/homebrew-casks.json', json.dumps({
                'contract': 1, 'casks': {'fixture-cask': {'state': 'satisfied', 'reason': None,
                'required': [{'kind': 'app', 'identity': 'Fixture.app', 'bundle_id': 'org.example.Fixture'}]}}}).encode())
        # Fixture-only catalog seam: production's TLS client remains unchanged.
        helper = self.project / 'modules/apps/application_identity.py'
        helper.write_text(helper.read_text() + '\ndef fetch_catalog(ids):\n'
            '    return {"747648890": "org.example.Fixture"} if "747648890" in ids else {}\n')
        sys.path.insert(0, str(ROOT / 'modules/apps'))
        import application_identity
        with patch.object(application_identity, 'lookup_catalog', return_value={}):
            self.pack()

    def test_duplicate_effective_scope_execute_verify_and_noop(self):
        self.duplicate_application_fixture()
        archive_hash = bundle.fingerprint(self.archive)
        selected = {'categories': ['homebrew-casks', 'homebrew-packages', 'app-store', 'workspace-folders'], 'items': {}}
        plan = self.plan_result(selection=selected)
        self.assertEqual(plan['selected_item_counts']['app-store'], 1)
        self.assertEqual(len(plan['selection']['items']['app-store']), 2)
        self.assertEqual(len(plan['effective_selection']['items']['app-store']), 1)
        self.assertEqual(len(plan['application_duplicates']), 1)
        self.assertFalse(any(r['domain'] == 'app-store' and r['item_id'] == '747648890' for r in plan['plan']))
        result, events = self.execute(plan['prepared_plan_id'], selection=selected)
        self.assertEqual(result.returncode, 0, events)
        verification = events[-2]['data']['verification']
        self.assertEqual(verification['verdict'], 'selected_requirements_verified')
        self.assertNotIn('747648890', json.dumps(verification))
        self.assertTrue((self.home / 'Projects').is_dir())
        self.assertEqual(bundle.fingerprint(self.archive), archive_hash)
        refreshed = self.plan_result(selection=selected)
        self.assertFalse(refreshed['has_executable_changes'])
        self.assertEqual(refreshed['application_duplicates'], plan['application_duplicates'])

    def test_duplicate_legacy_and_explicit_appstore_only(self):
        self.duplicate_application_fixture(legacy=True)
        plan = self.plan_result()
        self.assertEqual(plan['selected_item_counts']['app-store'], 1)
        self.assertEqual(plan['selected_item_counts']['homebrew-casks'], 1)
        self.assertEqual(len(plan['application_duplicates']), 1)
        selected = {'categories': ['app-store', 'workspace-folders'], 'items': {}}
        explicit = self.plan_result(selection=selected)
        self.assertEqual(explicit['selected_item_counts']['app-store'], 2)
        self.assertNotIn('application_duplicates', explicit)
        self.assertTrue(any(r['item_id'] == '747648890' and r['reason'] == 'manual_installation_required'
                            for r in explicit['plan']))
        rejected, events = self.execute(plan['prepared_plan_id'], selection=selected)
        self.assertNotEqual(rejected.returncode, 0)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])

    def test_duplicate_cask_failure_never_falls_back_or_verifies(self):
        self.duplicate_application_fixture()
        self.environment['TEST_CASK_FAIL'] = 'true'
        plan = self.plan_result()
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertNotEqual(result.returncode, 0)
        verification = events[-1]['data']['verification']
        self.assertNotEqual(verification['verdict'], 'selected_requirements_verified')
        self.assertIn('fixture-cask', json.dumps(verification))
        self.assertNotIn('747648890', json.dumps(verification))
        selected, _ = bundle.parse_blueprint((self.project / 'config/blueprint.conf').read_bytes())
        self.assertEqual(selected['app-store'], ['425264550'])

    def test_duplicate_receipt_protection_and_unrelated_work(self):
        self.duplicate_application_fixture()
        app = Path(self.environment['TEST_CASK_TARGET'])
        (app / 'Contents/_MASReceipt').mkdir(parents=True)
        (app / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'org.example.Fixture'}))
        before = bundle.fingerprint(app)
        plan = self.plan_result()
        cask = next(r for r in plan['plan'] if r['domain'] == 'homebrew-casks')
        self.assertEqual(cask['diagnostic']['condition'], 'provider_conflict')
        self.assertEqual(plan['selected_item_counts']['app-store'], 1)
        self.assertTrue(plan['readiness']['ready'])
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())
        self.assertEqual(bundle.fingerprint(app), before)
        self.assertTrue((self.home / 'Projects').is_dir())
        self.assertTrue(Path(self.environment['TEST_CASK_STATE'] + '.formula').exists())

    def test_duplicate_offline_cache_stabilizes_legacy_prepare_execute_and_refresh(self):
        self.duplicate_application_fixture(legacy=True)
        selected = {'categories': ['homebrew-casks', 'homebrew-packages', 'app-store', 'workspace-folders'], 'items': {}}
        plan = self.plan_result(selection=selected)
        helper = self.project / 'modules/apps/application_identity.py'
        helper.write_text(helper.read_text() + '\ndef fetch_catalog(ids):\n    return {}\n')
        for _ in range(2):
            repeated = self.plan_result(selection=selected)
            self.assertEqual(repeated['prepared_plan_id'], plan['prepared_plan_id'])
            self.assertEqual(repeated['selection'], plan['selection'])
            self.assertEqual(repeated['effective_selection'], plan['effective_selection'])
        only_store = self.plan_result(selection={'categories': ['app-store'], 'items': {}})
        self.assertEqual(only_store['selected_item_counts']['app-store'], 2)
        self.assertNotIn('application_duplicates', only_store)
        result, events = self.execute(plan['prepared_plan_id'], selection=selected)
        self.assertEqual(result.returncode, 0, events)
        verification = events[-2]['data']['verification']
        self.assertEqual(verification['verdict'], 'selected_requirements_verified')
        self.assertNotIn('747648890', json.dumps(verification))
        refreshed = self.plan_result(selection=selected)
        self.assertEqual(refreshed['effective_selection'], plan['effective_selection'])
        self.assertEqual(refreshed['application_duplicates'], plan['application_duplicates'])
        self.assertFalse(refreshed['has_executable_changes'])

    def test_duplicate_cache_loss_and_offline_reject_stale_plan_without_mutation(self):
        self.duplicate_application_fixture()
        plan = self.plan_result()
        helper = self.project / 'modules/apps/application_identity.py'
        helper.write_text(helper.read_text() + '\ndef fetch_catalog(ids):\n    return {}\n')
        # Losing confirmation is different from losing network access.
        cache = self.home / 'Library/Application Support/Macseed/ApplicationIdentities/747648890.json'
        cache.unlink()
        unresolved = self.plan_result()
        self.assertEqual(unresolved['selected_item_counts']['app-store'], 2)
        self.assertNotIn('application_duplicates', unresolved)
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(events[-1]['data']['code'], 'stale_plan')
        self.assertFalse(events[-1]['data']['target_mutation_may_have_started'])
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())

    def test_preview_scope_warning_is_separate_from_matching_items(self):
        (self.home / 'Projects').mkdir()
        module = self.project / 'modules/bootstrap/workspace/folders.sh'
        original = module.read_text()
        start = original.index('preview_workspace_folders()')
        # Change only the final return of the preview function, even when helpers follow it.
        end = original.index('\n}', start)
        preview = original[start:end]
        self.assertTrue(preview.endswith('\n    return 0'))
        preview = preview[:-len('return 0')] + 'return 1'
        module.write_text(original[:start] + preview + original[end:])
        self.pack()
        plan = self.plan_result()
        self.assertTrue(any(row['domain'] == 'workspace-folders' for row in plan['plan']))
        self.assertTrue(all(row['disposition'] == 'satisfied' for row in plan['plan']))
        self.assertIn(('preview_workspace_folders', 'warning'),
                      [(item['module'], item['status']) for item in plan['modules']])
        self.assertEqual(plan['scope_warnings'], ['workspace-folders'])
        self.assertTrue(plan['readiness']['ready'])

    def test_provider_marker_is_item_local_and_selection_preserves_other_work(self):
        self.cask_fixture(mixed=True)
        app = Path(self.environment['TEST_CASK_TARGET'])
        (app / 'Contents/MacOS').mkdir(parents=True)
        (app / 'Contents/Info.plist').write_bytes(plistlib.dumps({
            'CFBundleIdentifier': 'org.example.Fixture', 'CFBundleExecutable': 'Fixture'}))
        binary = app / 'Contents/MacOS/Fixture'
        binary.write_text('#!/bin/sh\n'); binary.chmod(0o700)
        (app / 'Contents/_MASReceipt').mkdir()
        Path(self.environment['TEST_CASK_STATE']).touch()
        before = (app / 'Contents/Info.plist').read_bytes()
        self.pack()
        plan = self.plan_result()
        row = next(r for r in plan['plan'] if r['domain'] == 'homebrew-casks')
        self.assertEqual(row['diagnostic']['condition'], 'provider_conflict')
        self.assertEqual((row['disposition'], row['reason']), ('blocked', 'cask_target_conflict'))
        self.assertTrue(plan['readiness']['ready'])
        self.assertTrue(plan['has_executable_changes'])
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        self.assertTrue(Path(self.environment['TEST_CASK_STATE'] + '.formula').exists())
        self.assertFalse(Path(self.environment['TEST_CASK_LOG']).exists())
        self.assertEqual((app / 'Contents/Info.plist').read_bytes(), before)
        selected = {'categories': ['homebrew-packages', 'workspace-folders'], 'items': {}}
        fresh = self.plan_result(selection=selected)
        self.assertFalse(any(r['domain'] == 'homebrew-casks' for r in fresh['plan']))
        self.assertTrue(fresh['readiness']['ready'])
        stale, rejected = self.execute(plan['prepared_plan_id'], selection=selected)
        self.assertEqual(rejected[-1]['data']['code'], 'stale_plan')
        self.assertFalse(rejected[-1]['data']['target_mutation_may_have_started'])

    def test_launcher_conflict_is_typed_and_never_becomes_appstore_failure(self):
        self.mas_fixture()
        launcher = self.root / 'bin/bs'
        launcher.unlink()
        launcher.write_text('#!/bin/sh\nexit 0\n'); launcher.chmod(0o700)
        before = launcher.read_bytes()
        self.pack()
        plan = self.plan_result()
        result, events = self.execute(plan['prepared_plan_id'])
        self.assertEqual(result.returncode, 2, events)
        payload = events[-1]['data']
        records = payload['verification']['details']['operation_records']
        self.assertTrue(any(r['domain'] == 'launcher' and r['reason'] == 'launcher_destination_conflict'
                            and r['outcome'] == 'failure' for r in records), records)
        self.assertFalse(any(r['domain'] == 'app-store' and r['outcome'] == 'failure' for r in records))
        self.assertEqual(payload['verification']['status'], 'complete')
        self.assertEqual(launcher.read_bytes(), before)
        self.assertFalse((self.root / 'mas-log').exists())

    def test_assisted_appstore_unverified_does_not_block_workspace(self):
        mas = self.mas_fixture()
        self.pack()
        for tool in ('sudo', 'curl', 'xcode-select'):
            (self.root / 'bin' / tool).write_text('#!/bin/bash\necho ' + tool + ' >> "$TEST_MUTATIONS"; exit 99\n')
        for condition in ('missing', 'inventory', 'malformed', 'partial'):
            if condition == 'missing':
                contents = mas.read_text()
                mas.unlink()
            else:
                mas.write_text(contents)
                mas.chmod(0o700)
                self.environment.pop('TEST_MAS_OBSERVATION_FAIL', None)
                if condition == 'inventory':
                    self.environment['TEST_MAS_OBSERVATION_FAIL'] = 'true'
                elif condition == 'malformed':
                    mas.write_text('#!/bin/bash\necho invalid-inventory\n')
                else:
                    mas.write_text('#!/bin/bash\necho "111 Installed Fixture (1.0)"; exit 2\n')
            plan = self.plan_result()
            self.assertTrue(plan['readiness']['ready'])
            apps = [row for row in plan['plan'] if row['domain'] == 'app-store']
            self.assertTrue(all(row['disposition'] == 'unknown' for row in apps), apps)
            result, events = self.execute(plan['prepared_plan_id'])
            self.assertEqual(result.returncode, 0, events)
            self.assertTrue((self.home / 'Projects').is_dir())
            self.assertGreater(events[-2]['data']['verification']['unverified_count'], 0)
            self.assertFalse((self.root / 'mas-log').exists())
            self.assertFalse((self.root / 'mutations').exists())
            self.assertNotIn(b'private-account', result.stdout + result.stderr)

    def test_assisted_appstore_existing_bundle_blackmagic_record(self):
        self.mas_fixture()
        blueprint = self.stage / 'blueprint.conf'
        blueprint.write_text(blueprint.read_text().replace('[app-store]\n111\n222\n', '[app-store]\n425264550\n'))
        (self.stage / 'generated/appstore.conf').write_bytes(b'425264550|Blackmagic Disk Speed Test\n')
        self.pack()
        plan = self.plan_result()
        row = next(r for r in plan['plan'] if r['domain'] == 'app-store')
        self.assertEqual((row['item_id'], row['reason']), ('425264550', 'manual_installation_required'))
        self.assertTrue(row['selection_item_id'].startswith('restore:'))
        self.assertFalse((self.root / 'mas-log').exists())

    def test_mas_installed_and_unselected(self):
        mas = self.mas_fixture()
        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace('[app-store]\n111\n222\n',
                                                          '[app-store]\n111\n'))
        self.pack()
        plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        self.assertEqual(self.execute(plan)[0].returncode, 0)
        self.assertFalse((self.root / "mas-log").exists())
        blueprint.write_text(blueprint.read_text().replace('[app-store]\n111\n', '[app-store]\n'))
        mas.unlink()
        self.archive = self.root / "no-mas.mbt"
        self.pack()
        plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        self.assertEqual(self.execute(plan)[0].returncode, 0)

    def test_execute_selected_formula_through_production_module(self):
        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace(
            'homebrew-packages="false"', 'homebrew-packages="true"').replace(
            '[homebrew-packages]\n', '[homebrew-packages]\nfixture-formula\n'))
        bundle.write_file(self.stage / "generated/brew-packages.conf", b"fixture-formula\n")
        brew = self.root / "bin/brew"
        brew.write_text('''#!/bin/bash
case "$*" in
  --version) echo 'Homebrew 7.0.7' ;;
  help\ *) echo "$2 --formula --cask --full-name --json --appdir" ;;
  --prefix) echo /opt/homebrew ;;
  "list --formula --full-name")
    [[ ! -f "$TEST_FORMULA_INSTALLED" ]] || echo fixture-formula ;;
  "info --json=v2 --formula fixture-formula") echo '{"formulae":[{"full_name":"fixture-formula","dependencies":[]}]}' ;;
  "install fixture-formula")
    [[ "$MACSEED_APPLICATION_EXECUTION" == true && "$HOMEBREW_NO_SUDO" == 1 &&
       "$HOMEBREW_NO_INSTALL_CLEANUP" == 1 && ! -t 0 && ! -t 1 ]] || exit 2
    echo install >> "$TEST_FORMULA_LOG"
    [[ "${TEST_FORMULA_FAIL:-false}" != true ]] || exit 2
    touch "$TEST_FORMULA_INSTALLED" ;;
  *) exit 2 ;;
esac
''')
        brew.chmod(0o700)
        self.environment["TEST_FORMULA_INSTALLED"] = str(self.root / "formula-installed")
        self.environment["TEST_FORMULA_LOG"] = str(self.root / "formula-log")
        self.environment["PATH"] = str(self.root / "bin") + ":/usr/bin:/bin:/usr/sbin:/sbin"
        self.allow_application_bootstrap()
        self.pack()
        prepared = self.invoke()[1][1]["data"]["prepared_plan_id"]
        result, events = self.execute(prepared)
        self.assertEqual(result.returncode, 0, events)
        self.assertTrue((self.root / "formula-installed").exists())
        self.assertNotIn(b"Would install", result.stdout)
        self.assertTrue(events[-2]["data"]["target_mutation_may_have_started"])
        self.assertEqual(events[-2]["data"]["verification"]["verdict"],
                         "selected_requirements_verified")
        repeated_plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        repeated, _ = self.execute(repeated_plan)
        self.assertEqual(repeated.returncode, 0)
        self.assertEqual((self.root / "formula-log").read_text().splitlines(), ["install"])
        (self.root / "formula-installed").unlink()
        self.environment["TEST_FORMULA_FAIL"] = "true"
        failed_plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        failed, events = self.execute(failed_plan)
        self.assertEqual(failed.returncode, 2)
        self.assertEqual(events[-1]["data"]["code"], "bootstrap_failed")
        self.assertTrue(events[-1]["data"]["target_mutation_may_have_started"])

    def test_execute_repreviews_and_publishes_only_after_gates(self):
        self.pack()
        self.allow_application_bootstrap()
        prepared = self.invoke()[1][1]["data"]["prepared_plan_id"]
        stale, stale_events = self.execute("0" * 64)
        self.assertEqual(stale.returncode, 2)
        self.assertEqual(stale_events[-1]["data"]["code"], "stale_plan")
        self.assertFalse(stale_events[-1]["data"]["publication_occurred"])
        self.assertFalse(stale_events[-1]["data"]["target_mutation_may_have_started"])
        self.assertFalse((self.project / "config/blueprint.conf").exists())
        self.assertFalse((self.home / "Projects").exists())

        self.assertEqual(self.execute("A" * 64)[1][0]["data"]["code"], "invalid_request")
        self.assertEqual(self.execute("0" * 63)[1][0]["data"]["code"], "invalid_request")
        self.assertEqual(self.execute(prepared, secure=True)[1][-1]["data"]["code"], "invalid_selection")
        self.assertFalse((self.project / "config/blueprint.conf").exists())

        success, events = self.execute(prepared)
        self.assertEqual(success.returncode, 0, success.stderr)
        self.assertEqual(events[-1]["type"], "completed")
        self.assertEqual([row["sequence"] for row in events], list(range(1, len(events) + 1)))
        self.assertEqual([row["type"] for row in events if row["type"] not in {
                            "execution_event", "operation_record", "verification_record", "coverage_record", "diagnostic_record"}],
                         ["started", "phase_started", "phase_completed", "phase_started",
                          "phase_completed", "phase_started", "phase_completed", "result", "completed"])
        final = events[-2]["data"]
        self.assertEqual(final["execution_status"], "completed")
        self.assertTrue(final["publication_occurred"])
        self.assertTrue(final["target_mutation_may_have_started"])
        self.assertEqual(final["prepared_plan_id"], prepared)
        self.assertEqual(final["verification"]["verdict"], "selected_requirements_verified")
        self.assertTrue((self.project / "config/blueprint.conf").exists())
        self.assertTrue((self.home / "Projects").is_dir())
        for sensitive in (str(self.archive), str(self.home), "Projects|workspace"):
            self.assertNotIn(sensitive.encode(), success.stdout)

    def test_execute_rejects_target_change_and_publication_failure(self):
        self.pack()
        self.allow_application_bootstrap()
        initial = self.plan_result()
        prepared = initial['prepared_plan_id']
        baseline = initial['plan_diagnostics']
        (self.home / "Projects").mkdir()
        stale, events = self.execute(prepared)
        self.assertEqual(stale.returncode, 2)
        self.assertEqual(events[-1]["data"]["code"], "stale_plan")
        self.assertFalse(events[-1]["data"]["publication_started"])
        self.assertFalse((self.project / "config/blueprint.conf").exists())
        self.assertEqual(events[-1]['data']['freshness_check'], 'prepared_plan_id')
        self.assertEqual(events[-1]['data']['delta_class'], 'unclassified')
        diagnosis = events[-1]['data']['plan_validation']
        self.assertEqual(diagnosis['expected_id'], prepared)
        self.assertNotEqual(diagnosis['recomputed_id'], prepared)
        self.assertEqual(diagnosis['components']['bundle'], baseline['bundle'])
        self.assertEqual(diagnosis['components']['stage'], baseline['stage'])
        self.assertNotEqual(diagnosis['components']['plan'], baseline['plan'])
        self.assertEqual(set(diagnosis['components']), {'bundle', 'stage', 'selection', 'parameters', 'plan', 'readiness', 'modules'})
        self.assertTrue(all(len(value) == 64 and all(c in '0123456789abcdef' for c in value) for value in diagnosis['components'].values()))

        current = self.invoke()[1][1]["data"]["prepared_plan_id"]
        (self.project / "config/blueprint.conf").mkdir()
        failed, events = self.execute(current)
        self.assertEqual(failed.returncode, 2)
        self.assertEqual(events[-1]["data"]["code"], "publication_failed")
        self.assertTrue(events[-1]["data"]["publication_started"])
        self.assertFalse(events[-1]["data"]["publication_occurred"])
        self.assertFalse(events[-1]["data"]["target_mutation_may_have_started"])

    def test_execute_readiness_failures_never_publish(self):
        self.pack(secure=True)
        prepared = self.invoke(secure=True)[1][1]["data"]["prepared_plan_id"]
        secure, events = self.execute(prepared, secure=True)
        self.assertEqual(secure.returncode, 2)
        self.assertEqual(events[-1]["data"]["code"], "secure_bridge_required")
        self.assertFalse(events[-1]["data"]["publication_occurred"])
        self.assertFalse(events[-1]["data"]["target_mutation_may_have_started"])
        self.assertFalse((self.project / "config/blueprint.conf").exists())

        blueprint = self.stage / "blueprint.conf"
        blueprint.write_text(blueprint.read_text().replace("[git-repositories]\n", "[git-repositories]\nrepo\n"))
        bundle.write_file(self.stage / "generated/workspace/repositories.conf",
                          ('[repo]\nNAME="repo"\nPATH="/Users/source/Projects/repo"\n'
                           'REMOTE="git@example.com:repo.git"\nDEFAULT_BRANCH="main"\n'
                           'CURRENT_BRANCH="main"\nHAS_UNCOMMITTED_CHANGES="false"\n'
                           'HAS_VSCODE_FOLDER="false"\nHAS_SETTINGS="false"\n'
                           'HAS_TASKS="false"\nHAS_LAUNCH="false"\n'
                           'HAS_EXTENSIONS="false"\n').encode())
        self.archive = self.root / "with-repository.mbt"
        self.pack()
        prepared_result, prepared_events = self.invoke()
        logs = "\n".join(p.read_text() for p in (self.project / "logs/history").glob("preview-*.log"))
        self.assertEqual(prepared_result.returncode, 0,
                         (prepared_events, [line for line in logs.splitlines() if "[ERROR]" in line]))
        (self.root / "bin/curl").write_text("#!/bin/bash\nexit 1\n")
        unsupported_id = self.invoke()[1][1]["data"]["prepared_plan_id"]
        rejected, events = self.execute(unsupported_id)
        self.assertEqual(rejected.returncode, 2)
        self.assertEqual(events[-1]["data"]["code"], "internet_required")
        self.assertFalse((self.project / "config/blueprint.conf").exists())

    def test_execute_verification_and_partial_failure_states(self):
        self.pack()
        self.allow_application_bootstrap()
        original = (self.project / "bootstrap.sh").read_text()
        marker = "source modules/bootstrap/workspace/workspace.sh\n"
        (self.project / "bootstrap.sh").write_text(
            original.replace(marker, marker + "bootstrap_workspace_folders() { return 0; }\n"))
        prepared = self.invoke()[1][1]["data"]["prepared_plan_id"]
        completed, events = self.execute(prepared)
        self.assertEqual(completed.returncode, 0)
        self.assertEqual(events[-2]["data"]["execution_status"], "completed")
        self.assertEqual(events[-2]["data"]["verification"]["verdict"], "differences_detected")
        self.assertFalse((self.home / "Projects").exists())

        # A new isolated Bundle and local state are needed for the failure case.
        (self.project / "bootstrap.sh").write_text(
            original.replace(marker, marker +
                             'bootstrap_workspace_folders() { mkdir -p "$HOME/Projects"; '
                             'MODULE_CHANGED=true; return 2; }\n'))
        next_plan = self.invoke()[1][1]["data"]["prepared_plan_id"]
        failed, events = self.execute(next_plan)
        self.assertEqual(failed.returncode, 2)
        self.assertEqual(events[-1]["data"]["code"], "bootstrap_failed")
        self.assertTrue(events[-1]["data"]["publication_occurred"])
        self.assertTrue(events[-1]["data"]["target_mutation_may_have_started"])
        self.assertEqual(events[-1]["data"]["execution_status"],
                         "failed_after_mutation_may_have_started")
        self.assertTrue((self.home / "Projects").exists())

    def test_execute_failure_after_publication_before_mutation(self):
        self.pack()
        self.allow_application_bootstrap()
        bootstrap = self.project / "bootstrap.sh"
        bootstrap.write_text(bootstrap.read_text().replace(
            "source modules/core/preflight/preflight.sh\n",
            "source modules/core/preflight/preflight.sh\n" +
            "original_check_macos() { sw_vers >/dev/null; }\n" +
            "check_macos() { [[ \"$MODE\" != --bootstrap ]]; }\n"))
        prepared = self.invoke()[1][1]["data"]["prepared_plan_id"]
        failed, events = self.execute(prepared)
        self.assertEqual(failed.returncode, 2)
        state = events[-1]["data"]
        self.assertEqual(state["code"], "bootstrap_failed")
        self.assertTrue(state["publication_occurred"])
        self.assertFalse(state["target_mutation_may_have_started"])
        self.assertEqual(state["execution_status"], "failed_before_mutation")
        self.assertTrue((self.project / "config/blueprint.conf").exists())
        self.assertFalse((self.home / "Projects").exists())

    def test_execute_verification_incomplete_is_not_execution_failure(self):
        self.pack()
        self.allow_application_bootstrap()
        bootstrap = self.project / "bootstrap.sh"
        original = bootstrap.read_text()
        marker = "source modules/verification/comparison.sh\n"
        bootstrap.write_text(original.replace(
            marker, marker + "verification_input_identity() { return 2; }\n"))
        prepared = self.invoke()[1][1]["data"]["prepared_plan_id"]
        completed, events = self.execute(prepared)
        self.assertEqual(completed.returncode, 0)
        final = events[-2]["data"]
        self.assertEqual(final["execution_status"], "completed")
        self.assertEqual(final["verification"]["status"], "incomplete")
        self.assertEqual(final["verification"]["verdict"], "incomplete")

    def test_execute_cancellation_stops_owned_group(self):
        self.pack()
        self.allow_application_bootstrap()
        bootstrap = self.project / "bootstrap.sh"
        marker = "printf 'mutation_may_have_started\\n' >&\"$MACSEED_EXECUTION_SIGNAL_FD\""
        self.assertIn(marker, bootstrap.read_text())
        bootstrap.write_text(bootstrap.read_text().replace(
            marker, marker + '\n    touch "$TEST_BOUNDARY"\n    sleep 30'))
        boundary = self.root / "boundary"
        self.environment["TEST_BOUNDARY"] = str(boundary)
        prepared = self.invoke()[1][1]["data"]["prepared_plan_id"]
        request = {"protocol_version": 1, "operation_id": "cancel-1",
                   "operation": "restore_execute",
                   "parameters": {"path": str(self.archive), "disabled_groups": [],
                                  "include_secure": False,
                                  "expected_prepared_plan_id": prepared}}
        unrelated = subprocess.Popen(["sleep", "30"])
        def cleanup_unrelated():
            if unrelated.poll() is None:
                unrelated.terminate()
            unrelated.wait()
        self.addCleanup(cleanup_unrelated)
        core = subprocess.Popen(
            ["bash", str(self.project / "modules/core/application-interface/core.sh")],
            stdin=subprocess.PIPE, cwd=self.project, env=self.environment,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.addCleanup(lambda: core.kill() if core.poll() is None else None)
        core.stdin.write(json.dumps(request).encode())
        core.stdin.close()
        for _ in range(1000):
            if boundary.exists():
                break
            if core.poll() is not None:
                break
            time.sleep(0.01)
        self.assertTrue(boundary.exists(), core.stderr.read() if core.poll() is not None else "")
        core.send_signal(signal.SIGTERM)
        core.wait(timeout=10)
        events = [json.loads(line) for line in core.stdout.read().splitlines()]
        core.stdout.close()
        core.stderr.close()
        self.assertEqual(core.returncode, 2)
        self.assertEqual(sum(row['type'] in ('completed', 'failed') for row in events), 1)
        self.assertEqual(events[-1]['data']['verification']['details']['status'], 'partial')
        self.assertEqual(events[-1]["type"], "failed")
        self.assertEqual(events[-1]["data"]["code"], "privileged_lifecycle_unknown")
        self.assertTrue(events[-1]['data']['unknown_consequences'])
        retained = json.loads((self.home / 'Library/Application Support/Macseed/ExternalProcesses/active.json').read_bytes())
        self.assertEqual(retained['state'], 'unknown_consequences')
        self.assertTrue(events[-1]["data"]["publication_occurred"])
        self.assertTrue(events[-1]["data"]["target_mutation_may_have_started"])
        self.assertIsNone(unrelated.poll())

    def test_owned_process_boundary_and_group_cancellation(self):
        spec = importlib.util.spec_from_file_location(
            "execution", ROOT / "modules/core/application-interface/execution.py")
        execution = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(execution)
        fixture = self.root / "owned"
        fixture.mkdir()
        grandchild_script = fixture / "grandchild.py"
        grandchild_script.write_text(
            "import os, signal, sys, time\n"
            "def stop(*args):\n"
            "    open(os.environ['TEST_STOPPED'], 'w').write('stopped')\n"
            "    sys.exit(0)\n"
            "signal.signal(signal.SIGTERM, stop)\n"
            "open(os.environ['TEST_READY'], 'w').write('ready')\n"
            "while True: time.sleep(1)\n")
        script = fixture / "bootstrap.sh"
        script.write_text("#!/bin/bash\n"
                          "printf 'mutation_may_have_started\\n' >&\"$MACSEED_EXECUTION_SIGNAL_FD\"\n"
                          "python3 grandchild.py &\n"
                          "printf '%s\\n' \"$!\" > \"$TEST_GRANDCHILD\"\n"
                          "wait\n")
        script.chmod(0o700)
        grandchild = self.root / "grandchild"
        ready = self.root / "ready"
        unrelated = subprocess.Popen(["sleep", "30"])
        def cleanup_unrelated():
            if unrelated.poll() is None:
                unrelated.terminate()
            unrelated.wait()
        self.addCleanup(cleanup_unrelated)
        stopped = self.root / "stopped"
        owned = execution.OwnedBootstrap(
            fixture, dict(self.environment, TEST_GRANDCHILD=str(grandchild),
                          TEST_STOPPED=str(stopped), TEST_READY=str(ready)))
        self.addCleanup(lambda: owned.cancel() if owned.process.poll() is None else None)
        for _ in range(100):
            if grandchild.exists() and ready.exists():
                break
            time.sleep(0.01)
        self.assertTrue(grandchild.exists() and ready.exists())
        child_pid = int(grandchild.read_text())
        self.assertEqual(owned.cancel(), 130)
        self.assertEqual(owned.wait(), owned.process.returncode)
        self.assertTrue(owned.mutation_may_have_started)
        self.assertIsNone(unrelated.poll())
        for _ in range(100):
            if stopped.exists():
                break
            time.sleep(0.01)
        self.assertTrue(stopped.exists(), f"grandchild {child_pid} did not stop")

        script.write_text("#!/bin/bash\n"
                          "printf 'mutation_may_have_started\\n' >&\"$MACSEED_EXECUTION_SIGNAL_FD\"\n"
                          "exit 2\n")
        # Interrupted mutation keeps its durable admission; do not erase it to
        # exercise an independent ordinary failure in the same disposable test.
        with self.assertRaises(execution.ExternalStateUnavailable):
            execution.OwnedBootstrap(fixture, self.environment)
        fresh_home = self.root / 'failed-home'
        fresh_home.mkdir(mode=0o700)
        failed = execution.OwnedBootstrap(fixture, dict(self.environment, HOME=str(fresh_home)))
        self.assertEqual(failed.wait(), 2)
        self.assertTrue(failed.mutation_may_have_started)

    def test_production_bootstrap_boundary_and_module_changed(self):
        spec = importlib.util.spec_from_file_location(
            "execution", ROOT / "modules/core/application-interface/execution.py")
        execution = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(execution)
        environment = dict(self.environment, BLUEPRINT_FILE=str(self.stage / "blueprint.conf"),
                           BLUEPRINT_GENERATED_DIR=str(self.stage / "generated"),
                           BUNDLE_RESTORE_ACTIVE="true", BS_INSTALL_DIR=str(self.root / "bin"))
        (self.root / "bin/sw_vers").write_text("#!/bin/bash\necho 0\n")
        denied = execution.OwnedBootstrap(self.project, environment)
        self.assertEqual(denied.wait(), 2)
        self.assertFalse(denied.mutation_may_have_started)
        self.assertFalse((self.home / "Projects").exists())
        (self.root / "bin/sw_vers").write_text("#!/bin/bash\necho 99\n")
        (self.root / "bin/sudo").write_text("#!/bin/bash\nexit 0\n")
        (self.project / "scripts").mkdir()
        (self.project / "bin").mkdir()
        shutil.copy2(ROOT / "scripts/install-bs.sh", self.project / "scripts/install-bs.sh")
        shutil.copy2(ROOT / "bin/bs", self.project / "bin/bs")
        (self.root / "bin/bs").symlink_to(self.project / "bin/bs")
        allowed = execution.OwnedBootstrap(self.project, environment)
        status = allowed.wait()
        logs = "\n".join(p.read_text() for p in (self.project / "logs/history").glob("bootstrap-*.log"))
        self.assertIn(status, (0, 1), logs)
        self.assertTrue(allowed.mutation_may_have_started)
        self.assertTrue((self.home / "Projects").is_dir())
        self.assertIn("Changed: Yes", logs)

    def test_application_child_has_no_input_or_controlling_terminal(self):
        spec = importlib.util.spec_from_file_location(
            "execution", ROOT / "modules/core/application-interface/execution.py")
        execution = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(execution)
        fixture = self.root / "no-terminal"
        fixture.mkdir()
        (fixture / "bootstrap.sh").write_text(
            "#!/bin/bash\n"
            "[[ ! -t 0 ]] || exit 2\n"
            "if printf probe > /dev/tty 2>/dev/null; then exit 2; fi\n"
            "if IFS= read -r answer; then exit 2; fi\n"
            "exit 0\n")
        (fixture / "bootstrap.sh").chmod(0o700)
        owned = execution.OwnedBootstrap(fixture, self.environment)
        self.assertEqual(owned.wait(), 0)
        self.assertFalse(owned.mutation_may_have_started)

    def test_human_sudo_fallback_and_application_prompt_guard(self):
        sudo_log = self.root / "sudo.log"
        (self.root / "bin/sudo").write_text(
            "#!/bin/bash\n"
            "printf '%s\\n' \"$*\" >> \"$TEST_SUDO_LOG\"\n"
            "[[ \"$1\" == -v ]]\n")
        environment = dict(self.environment, TEST_SUDO_LOG=str(sudo_log))
        command = (
            "source modules/core/preflight/preflight.sh; "
            "detail() { :; }; info() { :; }; error() { :; }; "
            "check_admin")
        human = subprocess.run(["bash", "-c", command], cwd=self.project,
                               env=environment, input=b"", capture_output=True, check=False)
        self.assertEqual(human.returncode, 0)
        self.assertEqual(sudo_log.read_text().splitlines(), ["-n true", "-v"])
        sudo_log.unlink()
        environment["MACSEED_APPLICATION_EXECUTION"] = "true"
        app = subprocess.run(["bash", "-c", command], cwd=self.project,
                             env=environment, input=b"", capture_output=True, check=False)
        self.assertEqual(app.returncode, 2)
        self.assertEqual(sudo_log.read_text().splitlines(), ["-n true"])
        prompt = subprocess.run(
            ["bash", "-c", "source modules/bundle/commands.sh; bundle_prompt 'Confirm?'"],
            cwd=self.project, env=environment, input=b"yes\n", capture_output=True, check=False)
        self.assertEqual(prompt.returncode, 2)
        self.assertEqual(prompt.stdout, b"")

    def test_recovery_and_failures_leave_state_untouched(self):
        self.pack()
        recovery = self.project / "config/.bundle-publication"
        recovery.mkdir()
        marker = recovery / "incomplete"
        marker.write_text("pending-state")
        result, events = self.invoke()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual([event["type"] for event in events], ["started", "failed"])
        self.assertEqual(events[-1]["data"]["code"], "recovery_required")
        self.assertEqual(marker.read_text(), "pending-state")
        self.assertFalse((self.project / "config/generated").exists())
        self.assertFalse((self.project / "config/blueprint.conf").exists())
        marker.unlink()
        recovery.rmdir()
        self.archive.write_bytes(b"invalid archive")
        invalid, invalid_events = self.invoke()
        self.assertNotEqual(invalid.returncode, 0)
        self.assertEqual(invalid_events[-1]["data"]["code"], "bundle_invalid")

    def test_secure_without_component_and_preview_failure(self):
        self.pack()
        invalid, events = self.invoke(secure=True)
        self.assertNotEqual(invalid.returncode, 0)
        self.assertEqual(events[-1]["data"]["code"], "invalid_selection")
        (self.root / "bin/sw_vers").write_text("#!/bin/bash\nexit 2\n")
        failed, failed_events = self.invoke()
        self.assertNotEqual(failed.returncode, 0)
        self.assertEqual(failed_events[-1]["data"]["code"], "preview_failed")
        self.assertFalse((self.project / "config/generated").exists())

    def test_cancellation_cleans_stage(self):
        # A signal exception can be consumed inside the lazy module loader.
        # Reproduce that outcome without depending on compiler timing.
        loader = self.project / "modules/bundle/bundle.py"
        source = loader.read_text()
        anchor = "        spec.loader.exec_module(_shell_state_contract)"
        self.assertEqual(source.count(anchor), 1)
        loader.write_text(source.replace(anchor, '''        import signal
        from __main__ import Cancelled
        try:
            Path(os.environ["TEST_READY"]).touch()
            signal.pause()
        except Cancelled:
            Path(os.environ["TEST_CAUGHT"]).touch()
''' + anchor))
        caught = self.root / "caught"
        self.environment["TEST_CAUGHT"] = str(caught)
        self.cancel_prepare()
        self.assertTrue(caught.is_file())
        self.assertFalse((self.root / "preview").exists())

    def test_cancellation_during_preview_launch(self):
        # Deliver TERM after creation but before the caller owns the Popen.
        observer = self.project / "modules/core/application-interface/observation.py"
        source = observer.read_text()
        anchor = "        process = subprocess.Popen(command,"
        self.assertEqual(source.count(anchor), 1)
        observer.write_text(source.replace(anchor, '''        def launch(*args, **kwargs):
            child = subprocess.Popen(*args, **kwargs)
            if command == ["./bootstrap.sh", "--dry-run"]:
                Path(os.environ["TEST_READY"]).write_text(str(child.pid))
                os.kill(os.getpid(), signal.SIGTERM)
            return child
        process = launch(command,'''))
        self.cancel_prepare(self_signal=True)
        with self.assertRaises(ProcessLookupError):
            os.kill(int((self.root / "ready").read_text()), 0)

    def test_cancellation_stops_preview_workers(self):
        (self.root / "bin/sw_vers").write_text('''#!/bin/bash
sleep 20 &
echo "$PPID $$ $!" > "$TEST_READY"
wait
''')
        self.cancel_prepare()
        pids = (self.root / "ready").read_text().split()
        self.assertEqual(len(set(pids)), 3)
        for pid in [*pids, (self.root / "preview").read_text()]:
            with self.assertRaises(ProcessLookupError):
                os.kill(int(pid), 0)

    def cancel_prepare(self, *, self_signal=False):
        self.pack()
        before = self.archive.read_bytes(), bundle.fingerprint(self.project / "config")
        ready = self.root / "ready"
        self.environment.update(TEST_READY=str(ready), TEST_PREVIEW=str(self.root / "preview"))
        bootstrap = self.project / "bootstrap.sh"
        source = bootstrap.read_text()
        self.assertTrue(source.startswith("#!/bin/bash\n"))
        bootstrap.write_text(source.replace("#!/bin/bash\n", '#!/bin/bash\necho $$ > "$TEST_PREVIEW"\n', 1))
        request = {"protocol_version": 1, "operation_id": "cancel-1",
                   "operation": "restore_prepare",
                   "parameters": {"path": str(self.archive), "disabled_groups": [],
                                  "include_secure": False}}
        process = subprocess.Popen(
            ["bash", str(self.project / "modules/core/application-interface/core.sh")],
            cwd=self.project, env=self.environment, stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        )
        try:
            process.stdin.write(json.dumps(request).encode())
            process.stdin.close()
            process.stdin = None
            if not self_signal:
                deadline = time.monotonic() + 5
                while not ready.exists() and process.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.02)
                self.assertTrue(ready.exists())
                self.assertTrue(list(self.private_temp.glob("mbt-bundle-*")))
                process.send_signal(signal.SIGTERM)
            output, _ = process.communicate(timeout=5)
            events = [json.loads(line) for line in output.splitlines()]
            self.assertEqual([event["type"] for event in events], ["started", "failed"])
            self.assertEqual(events[-1]["data"]["code"], "cancelled")
            self.assertEqual(process.returncode, 130)
            self.assertFalse(list(self.private_temp.glob("mbt-bundle-*")))
            self.assertFalse((self.project / "config/generated").exists())
            self.assertFalse((self.project / "config/blueprint.conf").exists())
            self.assertEqual(before, (self.archive.read_bytes(), bundle.fingerprint(self.project / "config")))
            self.assertFalse(list(self.home.iterdir()))
            self.assertFalse((self.root / "mutations").exists())
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            process.stdout.close()
            process.stderr.close()



class TopologyPreviewTests(unittest.TestCase):
    """Native Git reads on disposable HOME, fixtures built without Git mutations."""
    invoke = RestorePrepareTests.invoke
    execute = RestorePrepareTests.execute
    pack = RestorePrepareTests.pack

    def setUp(self):
        RestorePrepareTests.setUp(self)
        self.home = self.home.resolve()
        self.environment['HOME'] = str(self.home)
        self.environment['XDG_CONFIG_HOME'] = str(self.home / '.config')
        # clone_profile reads native configuration. Hosted Git's system LFS
        # filters are outside this disposable fixture; keep its own global
        # configuration observable for the explicit safety cases below.
        self.environment['GIT_CONFIG_NOSYSTEM'] = '1'
        sys.path.insert(0, str(ROOT / 'scripts'))
        import workspace_fixture
        self.fixture = workspace_fixture
        self.contract = bundle.workspace_contract()
        self.paths = ['Projects/base', 'Projects/team/demo', 'Projects/other/demo']
        self.base, self.oid = workspace_fixture.repository(self.home)
        workspace_fixture.linked(self.base, self.home / self.paths[1], self.oid, 'feature')
        workspace_fixture.linked(self.base, self.home / self.paths[2], self.oid, '')
        self.branches = ['main', 'feature', '']
        self.parents = [0, 0, 0]
        self.git = shutil.which('git')
        self.assertIsNotNone(self.git, 'native Git is required for this acceptance gate')
        wrapper = self.root / 'bin/git'
        wrapper.write_text('#!/bin/bash\nfor word in "$@"; do\n'
            'case "$word" in clone|fetch|checkout|prune|remove|reset|clean|switch|add) '
            'printf mutation >> "$TEST_MUTATIONS"; exit 99;; esac\ndone\n'
            'exec "' + self.git + '" "$@"\n')
        wrapper.chmod(0o700)
        self.configure()

    def configure(self, *, folders=None):
        shutil.rmtree(self.stage)
        self.stage.mkdir(mode=0o700)
        self.ids = [self.contract.identity('checkout', path) for path in self.paths]
        self.topology = dict(contract=1, roots=['Projects'], groups=[])
        for base in sorted(set(self.parents)):
            self.topology['groups'].append(dict(id=self.contract.identity('repository', self.paths[base]),
                base_item_id=self.ids[base], object_format='sha1', members=[
                    dict(item_id=item, head_kind='branch' if self.branches[i] else 'detached', head_oid=self.oid)
                    for i, item in enumerate(self.ids) if self.parents[i] == base]))
        folders = folders if folders is not None else ['Projects', self.paths[0]]
        self.folders = folders
        blueprint = '[categories]\n' + ''.join(f'{key}="false"\n' for key in sorted(bundle.CATEGORY_FLAGS))
        for domain in bundle.ITEMS:
            values = self.ids if domain == 'git-repositories' else folders if domain == 'workspace-folders' else []
            blueprint += '\n[' + domain + ']\n' + ''.join(value + '\n' for value in values)
        bundle.write_file(self.stage / 'blueprint.conf', blueprint.encode())
        bundle.write_file(self.stage / 'generated/workspace/folders.conf',
                          ''.join(path + '|workspace\n' for path in folders).encode())
        records = ''
        for item, path, branch in zip(self.ids, self.paths, self.branches):
            records += (f'[{item}]\nNAME="{Path(path).name}"\nPATH="/Users/source/{path}"\n'
                        f'REMOTE="https://example.invalid/team/repo.git"\nCURRENT_BRANCH="{branch}"\n'
                        'DEFAULT_BRANCH="main"\nTOPOLOGY_VERSION="1"\n')
            records += ''.join(key + '="false"\n' for key in ('HAS_UNCOMMITTED_CHANGES',
                'HAS_VSCODE_FOLDER', 'HAS_SETTINGS', 'HAS_TASKS', 'HAS_LAUNCH', 'HAS_EXTENSIONS'))
        bundle.write_file(self.stage / self.contract.REPOSITORIES, records.encode())
        bundle.write_file(self.stage / self.contract.TOPOLOGY, json.dumps(self.topology).encode())
        if self.archive.exists():
            self.archive.unlink()
        self.pack()

    def selection(self, indices, folders=()):
        def identity(domain, value):
            return 'restore:' + hashlib.sha256((domain + '\0' + value).encode()).hexdigest()
        items = {}
        if indices:
            items['git-repositories'] = sorted(identity('git-repositories', self.ids[i]) for i in indices)
        if folders:
            items['workspace-folders'] = sorted(identity('workspace-folders', value) for value in folders)
        return dict(categories=[], items=items)

    def preview(self, **kwargs):
        before = bundle.fingerprint(self.home), bundle.fingerprint(self.project / 'config')
        result, events = self.invoke(**kwargs)
        self.assertEqual(result.returncode, 0, events)
        plan = events[1]['data']
        self.assertNotIn('workspace_restore_not_enabled', [row['code'] for row in plan['readiness']['conditions']])
        self.assertEqual(before, (bundle.fingerprint(self.home), bundle.fingerprint(self.project / 'config')))
        self.assertFalse((self.root / 'mutations').exists())
        public = json.dumps(events)
        for private in (str(self.home), 'https://example.invalid', self.oid):
            self.assertNotIn(private, public)
        return plan

    def git_rows(self, plan):
        return [row for row in plan['plan'] if row['domain'] == 'git-repositories']

    def test_full_multiple_linked_repeat_identity(self):
        first = self.preview()
        self.assertEqual((first['warning_count'], first['error_count'], first['scope_warnings']), (0, 0, []))
        self.assertEqual(next(row['status'] for row in first['modules']
                              if row['module'] == 'preview_workspace_topology'), 'success')
        rows = self.git_rows(first)
        self.assertEqual([row['disposition'] for row in rows], ['satisfied'] * 3)
        self.assertEqual({row['checkout_id'] for row in rows}, set(self.ids))
        self.assertEqual({row['head_kind'] for row in rows}, {'branch', 'detached'})
        self.assertTrue(all(row.get('selection_item_id') for row in rows))
        self.assertEqual(first['prepared_plan_id'], self.preview()['prepared_plan_id'])
        self.assertTrue(first['readiness']['ready'])
        self.assertFalse(first['has_executable_changes'])

    def test_git_only_ssh_qualification_and_topology_warning_scope(self):
        self.paths, self.branches, self.parents = self.paths[:1], ['main'], [0]
        self.configure(folders=['VSCode'])
        directory = self.home / '.ssh'
        directory.mkdir(mode=0o700)
        config = directory / 'config'
        config.write_text('Host github.com\n    HostName github.com\n    User git\n    IdentityFile ~/.ssh/id_fixture\n')
        config.chmod(0o600)
        repositories = self.stage / self.contract.REPOSITORIES
        https = 'https://example.invalid/team/repo.git'
        remote = 'git@github.com:fixture/repo.git'
        repositories.write_text(repositories.read_text().replace(https, remote))
        git_config = self.base / '.git/config'
        git_config.write_text(git_config.read_text().replace(https, remote))
        self.archive.unlink(); self.pack()
        only_git = self.selection([0])
        local = self.preview(selection=only_git)
        self.assertEqual(self.git_rows(local)[0]['disposition'], 'satisfied')
        self.assertFalse(local['has_executable_changes'], 'An existing checkout needs no SSH credential qualification')

        shutil.rmtree(self.home / 'Projects')
        missing = self.preview(selection=only_git)
        row = self.git_rows(missing)[0]
        self.assertEqual((row['disposition'], row['reason']), ('blocked', 'git_ssh_identity_unresolved'))
        self.assertFalse(missing['has_executable_changes'])
        self.assertNotIn('Workspace', missing['scope_warnings'], 'The Git item already explains the topology warning')
        with_folder = self.preview(selection=self.selection([0], ['VSCode']))
        folders = [row for row in with_folder['plan'] if row['domain'] == 'workspace-folders']
        self.assertEqual([(row['item_id'], row['action']) for row in folders], [('VSCode', 'create_directory')])
        self.assertTrue(with_folder['has_executable_changes'], 'An independent folder remains available')

        repositories.write_text(repositories.read_text().replace(remote, https))
        self.archive.unlink(); self.pack()
        public = self.preview(selection=only_git)
        self.assertEqual((self.git_rows(public)[0]['action'], self.git_rows(public)[0]['reason']), ('clone', None))
        self.assertTrue(public['has_executable_changes'] and public['readiness']['ready'])
        self.assertNotIn('ssh-configuration', public['selected_categories'])
        self.assertNotIn('ssh-configuration', public['selection']['items'])
        self.assertFalse(public['include_secure'])

        repositories.write_text(repositories.read_text().replace(https, remote))
        self.archive.unlink(); self.pack()
        key = directory / 'id_fixture'
        subprocess.run(['/usr/bin/ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-f', str(key)], check=True)
        qualified = self.preview(selection=only_git)
        self.assertEqual((self.git_rows(qualified)[0]['disposition'], self.git_rows(qualified)[0]['reason']),
                         ('planned', 'git_ssh_local_ready'))
        self.assertTrue(qualified['has_executable_changes'] and qualified['readiness']['ready'])
        self.assertFalse(qualified['include_secure'], 'Existing destination credentials do not require Bundle imports')
        key.unlink(); key.with_suffix('.pub').unlink()
        subprocess.run(['/usr/bin/ssh-keygen', '-q', '-t', 'ed25519', '-N', 'fixture-only', '-f', str(key)], check=True)
        locked = self.preview(selection=only_git)
        self.assertEqual((self.git_rows(locked)[0]['disposition'], self.git_rows(locked)[0]['reason']),
                         ('blocked', 'git_ssh_identity_unresolved'))
        self.assertFalse(locked['has_executable_changes'], 'A protected key is not assumed unlocked by an agent or Keychain')

    def test_ordinary_missing_clone_and_shared_folder_destination(self):
        self.paths, self.branches, self.parents = self.paths[:1], ['main'], [0]
        self.configure()
        shutil.rmtree(self.home / 'Projects')
        plan = self.preview()
        self.assertEqual((plan['warning_count'], plan['scope_warnings']), (0, []))
        row = self.git_rows(plan)[0]
        self.assertEqual((row['action'], row['disposition'], row['reason']), ('clone', 'planned', None))
        self.assertTrue(plan['readiness']['ready'])
        folder = next(row for row in plan['plan'] if row['item_id'] == self.paths[0])
        self.assertEqual((folder['action'], folder['disposition'], folder['reason']),
                         ('none', 'planned', 'workspace_checkout_destination'))
        config = self.home / '.gitconfig'
        config.write_text('[filter "lfs"]\nprocess = git-lfs filter-process\nrequired = true\n')
        admitted = self.preview()
        row = self.git_rows(admitted)[0]
        self.assertEqual((row['action'], row['disposition'], row['reason']), ('clone', 'planned', None))
        self.assertTrue(admitted['readiness']['ready'])
        # Keep the LFS name and change only the executable. Admission must check the value.
        config.write_text('[filter "lfs"]\nprocess = unqualified-filter filter-process\nrequired = true\n')
        blocked = self.preview()
        row = self.git_rows(blocked)[0]
        self.assertEqual((row['action'], row['disposition'], row['reason']),
                         ('inspect', 'blocked', 'workspace_configuration_unsupported'))
        self.assertTrue(blocked['readiness']['ready'])  # environmental readiness is not item admission

    def test_matching_linked_group_does_not_audit_project_contents(self):
        # Real-world repro: a base with tracked symlinks and a linked checkout
        # with ignored build products. No HEAD change requires those contents.
        git = self.base / '.git'
        target = 'private-link-target'
        blob = self.fixture.object_file(git, 'blob', target.encode())
        tree = self.fixture.object_file(git, 'tree', b'120000 tracked.txt\0' + bytes.fromhex(blob))
        commit = self.fixture.object_file(git, 'commit', (f'tree {tree}\n'
            'author Fixture <test@example.invalid> 1 +0000\ncommitter Fixture <test@example.invalid> 1 +0000\n\nsymlink\n').encode())
        (git / 'refs/heads/main').write_text(commit + '\n')
        self.fixture.write_index(git, blob)
        index = bytearray((git / 'index').read_bytes())
        index[36:40] = (0o120000).to_bytes(4, 'big')
        index[-20:] = hashlib.sha1(index[:-20]).digest()
        (git / 'index').write_bytes(index)
        (self.base / 'tracked.txt').unlink()
        (self.base / 'tracked.txt').symlink_to(target)
        (git / 'info').mkdir(); (git / 'info/exclude').write_text('build-output\n')
        with (self.home / self.paths[1] / 'build-output').open('wb') as stream:
            stream.truncate(17 * 1024 * 1024)
        def snapshot():
            # Bundle fingerprints reject links; this fixture intentionally has one.
            return [(str(path.relative_to(self.home)), path.lstat().st_mode,
                     os.readlink(path) if path.is_symlink() else
                     hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None)
                    for path in sorted(self.home.rglob('*'))], bundle.fingerprint(self.project / 'config')
        before = snapshot()
        result, events = self.invoke()
        self.assertEqual(result.returncode, 0)
        plan = events[1]['data']
        self.assertTrue(plan['readiness']['ready'])
        self.assertFalse(plan['has_executable_changes'])
        self.assertEqual(before, snapshot())
        self.assertFalse((self.root / 'mutations').exists())
        self.assertTrue(all(row['disposition'] == 'satisfied' for row in self.git_rows(plan)))
        folder = next(row for row in plan['plan'] if row['item_id'] == self.paths[0])
        self.assertEqual((folder['action'], folder['disposition']), ('none', 'satisfied'))
        result, events = self.invoke()
        self.assertEqual(result.returncode, 0)
        self.assertEqual(plan['prepared_plan_id'], events[1]['data']['prepared_plan_id'])
        self.assertEqual(before, snapshot())
        # The same content symlink still blocks a real HEAD change.
        (git / 'refs/heads/alternate').write_text(commit + '\n')
        self.branches[0] = 'alternate'; self.configure()
        before = snapshot()
        result, events = self.invoke()
        self.assertEqual(result.returncode, 0)
        self.assertEqual(self.git_rows(events[1]['data'])[0]['reason'], 'workspace_symlink_unsupported')
        self.assertEqual(before, snapshot())
        self.assertFalse((self.root / 'mutations').exists())

    def test_matching_checkout_skips_file_budgets_but_switch_retains_them(self):
        self.paths, self.branches, self.parents = self.paths[:1], ['main'], [0]
        self.configure()
        git = self.base / '.git'
        (git / 'refs/heads/alternate').write_text(self.oid + '\n')
        (git / 'info').mkdir(); (git / 'info/exclude').write_text('build-output/\n')
        output = self.base / 'build-output'; output.mkdir()
        for kind, expected in [('bytes', 'workspace_file_bytes_limit'), ('names', 'workspace_file_count_limit')]:
            with self.subTest(limit=kind):
                if kind == 'bytes':
                    with (output / 'artifact').open('wb') as stream: stream.truncate(17 * 1024 * 1024)
                else:
                    for index in range(4097): (output / str(index)).touch()
                (git / 'HEAD').write_text('ref: refs/heads/main\n')
                self.assertEqual(self.git_rows(self.preview())[0]['disposition'], 'satisfied')
                (git / 'HEAD').write_text('ref: refs/heads/alternate\n')
                plan = self.preview()
                row = self.git_rows(plan)[0]
                self.assertEqual((row['disposition'], row['reason']), ('blocked', expected))
                folder = next(row for row in plan['plan'] if row['item_id'] == self.paths[0])
                self.assertEqual((folder['action'], folder['disposition']), ('none', 'satisfied'))
                shutil.rmtree(output); output.mkdir()

    def test_shared_existing_folder_does_not_inherit_git_blocker(self):
        self.paths, self.branches, self.parents = self.paths[:1], ['main'], [0]
        self.configure()
        hooks = self.base / '.git/hooks'; hooks.mkdir()
        (hooks / 'post-checkout').write_text('#!/bin/sh\nexit 99\n')
        (hooks / 'post-checkout').chmod(0o700)
        (self.base / '.git/refs/heads/alternate').write_text(self.oid + '\n')
        (self.base / '.git/HEAD').write_text('ref: refs/heads/alternate\n')
        plan = self.preview()
        self.assertEqual(self.git_rows(plan)[0]['disposition'], 'blocked')
        folder = next(row for row in plan['plan'] if row['item_id'] == self.paths[0])
        self.assertEqual((folder['action'], folder['disposition'], folder['reason']),
                         ('none', 'satisfied', 'workspace_checkout_destination'))
        moved = self.home / 'moved'
        self.base.rename(moved); self.base.symlink_to(moved)
        before = bundle.fingerprint(moved), bundle.fingerprint(self.project / 'config')
        result, events = self.invoke()
        self.assertEqual(result.returncode, 0)
        folder = next(row for row in events[1]['data']['plan'] if row['item_id'] == self.paths[0])
        self.assertEqual((folder['disposition'], folder['reason']), ('conflict', 'workspace_destination_conflict'))
        self.assertEqual(before, (bundle.fingerprint(moved), bundle.fingerprint(self.project / 'config')))
        self.assertFalse((self.root / 'mutations').exists())

    def test_noop_skips_file_observation_and_unsupported_reasons_are_allowlisted(self):
        spec = importlib.util.spec_from_file_location('reason_preview',
            ROOT / 'modules/bootstrap/workspace/topology_preview.py')
        preview = importlib.util.module_from_spec(spec); spec.loader.exec_module(preview)
        def reader(command, timeout, *, env):
            return subprocess.run(command, timeout=timeout, env=env, capture_output=True)
        files = bundle.validate_archive(self.archive)
        before = bundle.fingerprint(self.home), bundle.fingerprint(self.project / 'config')
        with patch.dict(os.environ, self.environment, clear=True):
            with patch.object(preview.Inspector, 'files', side_effect=AssertionError('no-op audited content')):
                result = preview.inspect(files, str(self.home), reader)
                self.assertTrue(all(row['disposition'] == 'satisfied' for row in result['plan']))
                self.assertTrue(all('protected_files' not in row for row in result['plan']))
            for internal, public in [('git_external_configuration', 'workspace_configuration_unsupported'),
                                     ('git_metadata_symlink', 'workspace_git_metadata_unsupported'),
                                     ('worktree_format_unsupported', 'workspace_worktree_unsupported'),
                                     ('private-unqualified-exception', 'workspace_git_unsupported')]:
                with self.subTest(reason=public), patch.object(preview.Inspector, 'checkout',
                        side_effect=preview.contract.Unsupported(internal)):
                    result = preview.inspect(files, str(self.home), reader)
                    row = next(row for row in result['plan'] if row['domain'] == 'git-repositories')
                    self.assertEqual((row['disposition'], row['reason']), ('blocked', public))
                    self.assertNotIn('private-unqualified-exception', json.dumps(result))
        self.assertEqual(before, (bundle.fingerprint(self.home), bundle.fingerprint(self.project / 'config')))
        self.assertFalse((self.root / 'mutations').exists())

    def test_absent_linked_local_branch_and_detached_object(self):
        shutil.rmtree(self.base / '.git/worktrees')
        shutil.rmtree(self.home / self.paths[1])
        shutil.rmtree(self.home / self.paths[2])
        rows = self.git_rows(self.preview())
        self.assertEqual([row['action'] for row in rows].count('add_worktree'), 2)
        self.assertTrue(all(row['disposition'] in ('satisfied', 'planned') for row in rows))

    def test_partial_selection_and_all_four_folder_git_combinations(self):
        for folders, git in ((True, True), (True, False), (False, True), (False, False)):
            with self.subTest(folders=folders, git=git):
                plan = self.preview(selection=self.selection([0] if git else [], [self.paths[0]] if folders else []))
                self.assertEqual(len(self.git_rows(plan)), int(git))
                self.assertEqual(plan['selected_item_counts']['workspace-folders'], int(folders))
        plan = self.preview(selection=self.selection([0, 1]))
        self.assertEqual(len(self.git_rows(plan)), 2)
        result, events = self.invoke(selection=self.selection([1]))
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data']['code'], 'workspace_dependency_missing')

    def test_nested_repositories_parent_dependency_and_duplicate_basenames(self):
        self.paths.append('Projects/base/nested')
        self.branches.append('main'); self.parents.append(3)
        self.fixture.repository(self.home, self.paths[3])
        self.configure()
        plan = self.preview()
        nested = next(row for row in self.git_rows(plan) if row['checkout_id'] == self.ids[3])
        self.assertEqual(nested['disposition'], 'satisfied')
        self.assertEqual(nested['dependency_ids'], [self.ids[0]])
        result, events = self.invoke(selection=self.selection([3]))
        self.assertEqual(result.returncode, 2)
        self.assertEqual(events[-1]['data']['code'], 'workspace_dependency_missing')

    def test_branch_switch_and_dirty_preservation(self):
        (self.base / '.git/refs/heads/alternate').write_text(self.oid + '\n')
        (self.base / '.git/HEAD').write_text('ref: refs/heads/alternate\n')
        plan = self.preview()
        self.assertEqual(self.git_rows(plan)[0]['action'], 'switch_branch')
        (self.base / 'tracked.txt').write_text('private local edits\n')
        dirty = self.preview()
        self.assertEqual(self.git_rows(dirty)[0]['reason'], 'workspace_local_changes')
        self.assertNotEqual(plan['prepared_plan_id'], dirty['prepared_plan_id'])
        (self.base / 'tracked.txt').write_text('different private local edits\n')
        self.assertNotEqual(dirty['prepared_plan_id'], self.preview()['prepared_plan_id'])
        (self.base / '.git/HEAD').write_text('ref: refs/heads/main\n')
        self.assertEqual(self.git_rows(self.preview())[0]['reason'], 'workspace_local_changes_preserved')

    def test_staged_changes_and_protected_ignored_untracked_files(self):
        blob = self.fixture.object_file(self.base / '.git', 'blob', b'staged\n')
        self.fixture.write_index(self.base / '.git', blob)
        (self.base / '.git/refs/heads/alternate').write_text(self.oid + '\n')
        (self.base / '.git/HEAD').write_text('ref: refs/heads/alternate\n')
        self.assertEqual(self.git_rows(self.preview())[0]['reason'], 'workspace_local_changes')
        (self.base / '.git/HEAD').write_text('ref: refs/heads/main\n')
        (self.base / '.git/info').mkdir(exist_ok=True)
        (self.base / '.git/info/exclude').write_text('private-ignored\n')
        (self.base / 'private-ignored').write_text('ignored secret')
        (self.base / 'private-untracked').write_text('untracked secret')
        row = self.git_rows(self.preview())[0]
        self.assertTrue(row['local_changes'])
        self.assertNotIn('protected_files', row)  # No content audit is needed for a no-op.
        self.assertEqual(row['disposition'], 'satisfied')

    def test_protected_file_blocks_branch_switch(self):
        git = self.base / '.git'
        blob = self.fixture.object_file(git, 'blob', b'target\n')
        tree = self.fixture.object_file(git, 'tree', b'100644 protected\0' + bytes.fromhex(blob))
        target = self.fixture.object_file(git, 'commit', (f'tree {tree}\n'
            'author Fixture <test@example.invalid> 1 +0000\ncommitter Fixture <test@example.invalid> 1 +0000\n\ntarget\n').encode())
        (git / 'refs/heads/target').write_text(target + '\n')
        self.branches[0] = 'target'; self.configure()
        (self.base / 'protected').write_text('retain')
        for ignored in (False, True):
            with self.subTest(ignored=ignored):
                if ignored:
                    (git / 'info').mkdir(); (git / 'info/exclude').write_text('protected\n')
                self.assertEqual(self.git_rows(self.preview())[0]['reason'], 'workspace_protected_files')

        (git / 'info/exclude').unlink()
        (self.home / '.gitconfig').write_text('[core]\n excludesFile = ~/.gitignore_global\n[alias]\n co = checkout\n')
        (self.home / '.gitignore_global').write_bytes(b'protected\n')
        self.assertEqual(self.git_rows(self.preview())[0]['reason'], 'workspace_protected_files')
        self.assertEqual((self.base / 'protected').read_text(), 'retain')

    def test_occupied_branch_origin_and_independent_clone_conflicts(self):
        self.branches[0] = 'occupied'; self.configure()
        self.fixture.linked(self.base, self.home / 'Projects/extra', self.oid, 'occupied')
        plan = self.preview()
        self.assertEqual(self.git_rows(plan)[0]['reason'], 'workspace_branch_occupied')
        self.assertGreater(plan['warning_count'], 0)
        self.assertEqual(next(row['status'] for row in plan['modules']
                              if row['module'] == 'preview_workspace_topology'), 'warning')
        self.branches[0] = 'main'; self.configure()
        config = self.base / '.git/config'; config.write_text(config.read_text().replace('team/repo', 'other/repo'))
        self.assertEqual(self.git_rows(self.preview())[0]['reason'], 'workspace_origin_conflict')
        config.write_text(config.read_text().replace('other/repo', 'team/repo'))
        shutil.rmtree(self.home / self.paths[1]); self.fixture.repository(self.home, self.paths[1])
        row = next(row for row in self.git_rows(self.preview()) if row['checkout_id'] == self.ids[1])
        self.assertEqual(row['reason'], 'workspace_topology_conflict')

    def test_detached_unavailable_and_missing_local_branch(self):
        self.topology['groups'][0]['members'][2]['head_oid'] = 'f' * 40
        (self.stage / self.contract.TOPOLOGY).write_bytes(json.dumps(self.topology).encode())
        self.archive.unlink(); self.pack()
        row = next(row for row in self.git_rows(self.preview()) if row['checkout_id'] == self.ids[2])
        self.assertEqual(row['reason'], 'workspace_commit_unavailable')
        self.branches[0] = 'not-yet-created'; self.configure()
        self.assertEqual(self.git_rows(self.preview())[0]['reason'], 'workspace_branch_unavailable')

    def test_missing_base_blocks_dependents_without_clone_fallback(self):
        shutil.rmtree(self.home / 'Projects')
        plan = self.preview()
        rows = self.git_rows(plan)
        self.assertEqual(sum(row['action'] == 'clone' for row in rows), 1)
        self.assertEqual(sum(row['reason'] == 'workspace_dependency_pending' for row in rows), 2)
        self.assertEqual((rows[0]['action'], rows[0]['disposition'], rows[0]['reason']), ('clone', 'planned', None))
        self.assertTrue(all((row['action'], row['disposition'], row['reason']) ==
                            ('add_worktree', 'planned', 'workspace_dependency_pending') for row in rows[1:]))
        self.assertTrue(plan['readiness']['ready'])

    def test_registered_missing_destination_and_nested_folder_dependency(self):
        shutil.rmtree(self.home / self.paths[1])
        self.branches[1] = 'available'
        (self.base / '.git/refs/heads/available').write_text(self.oid + '\n')
        self.configure()
        row = next(row for row in self.git_rows(self.preview()) if row['checkout_id'] == self.ids[1])
        self.assertEqual(row['reason'], 'workspace_topology_conflict')
        self.configure(folders=[self.paths[0] + '/new-folder'])
        shutil.rmtree(self.home / 'Projects')
        plan = self.preview()
        folder = next(row for row in plan['plan'] if row['domain'] == 'workspace-folders')
        self.assertEqual((folder['action'], folder['disposition'], folder['reason']),
                         ('create_directory', 'planned', 'workspace_dependency_pending'))
        self.assertEqual(folder['dependency_ids'], [self.ids[0]])
        self.assertTrue(plan['readiness']['ready'])

    def test_destination_conflict_symlink_and_access_errors(self):
        shutil.rmtree(self.home / self.paths[1]); (self.home / self.paths[1]).write_text('retain')
        row = next(row for row in self.git_rows(self.preview()) if row['checkout_id'] == self.ids[1])
        self.assertEqual(row['reason'], 'workspace_destination_conflict')
        (self.home / self.paths[1]).unlink(); (self.home / self.paths[1]).symlink_to(self.base)
        before = bundle.fingerprint(self.base), bundle.fingerprint(self.project / 'config')
        result, events = self.invoke()
        self.assertEqual(result.returncode, 0)
        row = next(row for row in self.git_rows(events[1]['data']) if row['checkout_id'] == self.ids[1])
        self.assertEqual(row['disposition'], 'conflict')
        self.assertEqual(os.readlink(self.home / self.paths[1]), str(self.base))
        self.assertEqual(before, (bundle.fingerprint(self.base), bundle.fingerprint(self.project / 'config')))
        (self.home / self.paths[1]).unlink(); (self.home / self.paths[1]).mkdir(); (self.home / self.paths[1]).chmod(0)
        self.addCleanup((self.home / self.paths[1]).chmod, 0o700)
        # fingerprint cannot enumerate inaccessible fixture content; invoke directly.
        result, events = self.invoke()
        self.assertEqual(result.returncode, 0)
        row = next(row for row in self.git_rows(events[1]['data']) if row['checkout_id'] == self.ids[1])
        self.assertEqual(row['disposition'], 'unknown')

    def test_git_capability_and_observation_failure_are_not_absence(self):
        wrapper = self.root / 'bin/git'
        wrapper.write_text('#!/bin/bash\nexit 99\n')
        plan = self.preview()
        self.assertTrue(all(row['reason'] == 'workspace_git_unsupported' for row in self.git_rows(plan)))
        self.assertGreater(plan['warning_count'], 0)
        wrapper.write_text('#!/bin/bash\ncase " $* " in *" worktree -h "*) echo "--porcelain"; exit 129;; esac\n'
                          'exec "' + self.git + '" "$@"\n')
        self.assertTrue(all(row['disposition'] == 'blocked' for row in self.git_rows(self.preview())))
        wrapper.write_text('#!/bin/bash\ncase " $* " in *" status "*) exit 99;; esac\n'
                          'exec "' + self.git + '" "$@"\n')
        plan = self.preview()
        self.assertEqual(self.git_rows(plan)[0]['reason'], 'workspace_observation_failed')
        self.assertGreater(plan['warning_count'], 0)

    def test_corrupt_required_git_metadata_is_unverified(self):
        (self.base / '.git/HEAD').write_text('corrupt metadata\n')
        row = self.git_rows(self.preview())[0]
        self.assertEqual((row['disposition'], row['reason']), ('unknown', 'workspace_observation_failed'))

    def test_index_flags_cannot_hide_tracked_changes(self):
        index = self.base / '.git/index'
        data = bytearray(index.read_bytes())
        data[72] |= 0x80  # CE_VALID / assume-unchanged in the native v2 fixture.
        data[-20:] = hashlib.sha1(data[:-20]).digest()
        index.write_bytes(data)
        (self.base / 'tracked.txt').write_text('must be preserved')
        row = self.git_rows(self.preview())[0]
        self.assertEqual((row['disposition'], row['reason']), ('blocked', 'workspace_index_unsupported'))

    def test_native_index_modes_and_flags_remain_fail_closed(self):
        import struct
        sys.path.insert(0, str(ROOT / 'modules/bootstrap/workspace'))
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        import topology_preview as preview
        from observation import read

        index = self.base / '.git/index'
        original = index.read_bytes()
        tracked = self.base / 'tracked.txt'
        with patch.dict(os.environ, self.environment, clear=True):
            for mode, flags, extended, dirty, reason in (
                    (0o100644, 0, 0, False, None),
                    (0o100644, 0, 0, True, None),
                    (0o100644, 0x8000, 0, True, 'workspace_index_unsupported'),
                    (0o100644, 0x4000, 0x4000, True, 'workspace_index_unsupported'),
                    (0o100644, 0x1000, 0, False, 'workspace_index_unsupported'),
                    (0o160000, 0, 0, False, 'workspace_submodule_unsupported'),
                    (0o160000, 0x8000, 0, False, 'workspace_submodule_unsupported'),
                    (0o160000, 0x4000, 0x4000, False, 'workspace_submodule_unsupported')):
                with self.subTest(mode=mode, flags=flags, dirty=dirty):
                    tracked.write_bytes(b'tracked\n')
                    self.fixture.write_index(index.parent, original[52:72].hex(), tracked.stat())
                    fields = bytearray(index.read_bytes()[12:72])
                    fields[24:28] = struct.pack('>I', mode)
                    entry = bytes(fields) + struct.pack('>H', flags | len(b'tracked.txt'))
                    if extended:
                        entry += struct.pack('>H', extended)
                    entry += b'tracked.txt\0'
                    entry += b'\0' * (-len(entry) % 8)
                    data = b'DIRC' + struct.pack('>II', 3 if extended else 2, 1) + entry
                    index.write_bytes(data + hashlib.sha1(data).digest())
                    if dirty:
                        tracked.write_bytes(b'changed content\n')
                    observer = preview.Inspector(self.home, read, time.monotonic() + 120)
                    observer.git = self.git
                    if reason:
                        with self.assertRaisesRegex(preview.contract.Unsupported, '^' + reason + '$'):
                            observer.checkout(self.base)
                    else:
                        self.assertEqual(observer.checkout(self.base)['dirty'], dirty)

    def test_index_change_between_observations_remains_unverified(self):
        sys.path.insert(0, str(ROOT / 'modules/bootstrap/workspace'))
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        import topology_preview as preview
        from observation import read
        from restore_selection import staged_files

        stage = self.root / 'inspection-stage'
        stage.mkdir(mode=0o700)
        bundle.unpack(self.archive, stage, str(self.home), workspace_preview=True)
        files = staged_files(stage)
        original = preview.Inspector.plan
        calls = 0
        def change_after_first(observer, inputs):
            nonlocal calls
            result = original(observer, inputs)
            calls += 1
            if calls == 1:
                self.assertTrue(all(row['disposition'] == 'satisfied' for row in result))
                index = self.base / '.git/index'
                data = bytearray(index.read_bytes())
                data[72] |= 0x80
                data[-20:] = hashlib.sha1(data[:-20]).digest()
                index.write_bytes(data)
            return result
        with patch.dict(os.environ, self.environment, clear=True), \
                patch.object(preview.Inspector, 'plan', change_after_first):
            result = preview.inspect(files, self.home, read)
        self.assertEqual(calls, 2)
        self.assertTrue(all((row['disposition'], row['reason']) ==
                            ('unknown', 'workspace_observation_changed') for row in result['plan']))
        self.assertFalse((self.root / 'mutations').exists())

    def test_branch_syntax_success_is_shared_only_within_one_plan(self):
        sys.path.insert(0, str(ROOT / 'modules/bootstrap/workspace'))
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        import topology_preview as preview
        from observation import ObservationError
        from restore_selection import staged_files

        self.fixture.repository(self.home, 'Projects/fourth')
        self.paths.append('Projects/fourth'); self.branches.append('main'); self.parents.append(3)
        self.configure()
        stage = self.root / 'branch-stage'
        stage.mkdir(mode=0o700)
        bundle.unpack(self.archive, stage, str(self.home), workspace_preview=True)
        files = staged_files(stage)
        calls = []
        reject = False
        failure = None
        def reader(command, timeout, *, env):
            if command[-3:-1] == ['check-ref-format', '--branch']:
                calls.append(command[-1])
                if command[-1] == 'main':
                    if failure is not None:
                        raise failure
                    if reject:
                        return subprocess.CompletedProcess(command, 1, b'')
            return subprocess.run(command, timeout=timeout, env=env, capture_output=True)

        before = bundle.fingerprint(self.home)
        with patch.dict(os.environ, self.environment, clear=True):
            result = preview.inspect(files, self.home, reader)
            self.assertTrue(all(row['disposition'] == 'satisfied' for row in result['plan']))
            # Both independent observations validate every distinct name.
            self.assertEqual(sorted(calls), ['feature', 'feature', 'main', 'main'])
            calls.clear()
            observer = preview.Inspector(self.home, reader, time.monotonic() + 120)
            self.assertEqual(observer.plan(files), result['plan'])
            reject = True
            rows = observer.plan(files)
            # Re-entering even the same Inspector performs fresh validation;
            # a failure also cannot suppress the next item's native check.
            self.assertEqual(calls.count('main'), 3)
            self.assertEqual(calls.count('feature'), 2)
            for row in rows:
                if row.get('checkout_id') in (self.ids[0], self.ids[3]):
                    self.assertEqual((row['disposition'], row['reason']),
                                     ('unknown', 'workspace_observation_failed'))
            failure = ObservationError('external_observation_unquiescent', False)
            with self.assertRaises(ObservationError) as caught:
                preview.inspect(files, self.home, reader)
            self.assertIs(caught.exception, failure)
        self.assertEqual(bundle.fingerprint(self.home), before)
        self.assertFalse((self.root / 'mutations').exists())

    def test_checkout_revision_metadata_is_fresh(self):
        sys.path.insert(0, str(ROOT / 'modules/bootstrap/workspace'))
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        import topology_preview as preview
        from observation import read
        from restore_selection import staged_files

        with patch.dict(os.environ, self.environment, clear=True):
            observer = preview.Inspector(self.home, read, time.monotonic() + 120)
            observer.git = self.git
            for path in self.paths:
                state = observer.checkout(self.home / path)
                self.assertEqual((state['object_format'], state['oid']), ('sha1', self.oid))
            # Re-enter the same Inspector after a native ref changes: no reuse.
            gitdir = self.base / '.git'
            tree = self.fixture.object_file(gitdir, 'tree', b'')
            changed = self.fixture.object_file(gitdir, 'commit', (
                f'tree {tree}\nauthor Fixture <test@example.invalid> 2 +0000\n'
                'committer Fixture <test@example.invalid> 2 +0000\n\nchanged\n').encode())
            (gitdir / 'refs/heads/main').write_text(changed + '\n')
            self.assertEqual(observer.checkout(self.base)['oid'], changed)
            (gitdir / 'refs/heads/main').write_text(self.oid + '\n')
            stage = self.root / 'revision-stage'
            stage.mkdir(mode=0o700)
            bundle.unpack(self.archive, stage, str(self.home), workspace_preview=True)
            files = staged_files(stage)
            original = preview.Inspector.plan
            calls = 0
            def change_after_first(current, inputs):
                nonlocal calls
                result = original(current, inputs)
                calls += 1
                if calls == 1:
                    self.assertTrue(all(row['disposition'] == 'satisfied' for row in result))
                    (gitdir / 'refs/heads/main').write_text(changed + '\n')
                return result
            with patch.object(preview.Inspector, 'plan', change_after_first):
                result = preview.inspect(files, self.home, read)
            self.assertEqual(calls, 2)
            self.assertTrue(all((row['disposition'], row['reason']) ==
                                ('unknown', 'workspace_observation_changed') for row in result['plan']))
        self.assertFalse((self.root / 'mutations').exists())

    def test_checkout_revision_metadata_rejects_incomplete_or_failed_reads(self):
        sys.path.insert(0, str(ROOT / 'modules/bootstrap/workspace'))
        sys.path.insert(0, str(ROOT / 'modules/core/application-interface'))
        import topology_preview as preview
        from observation import read, ObservationError
        from restore_selection import staged_files

        valid = b'sha1\n' + self.oid.encode() + b'\n'
        values = [(0, b''), (0, b'sha1\n'), (0, valid[:-1]), (0, valid + b'extra\n'),
                  (0, b'\n' + self.oid.encode() + b'\n'), (0, valid.replace(b'sha1', b'sha1\0')),
                  (0, valid.replace(b'sha1', b'\xff')), (1, valid)]
        with patch.dict(os.environ, self.environment, clear=True):
            for code, output in values:
                with self.subTest(code=code, output=output):
                    def reader(command, *args, **kwargs):
                        if command[-4:] == ['rev-parse', '--show-object-format', '--verify', 'HEAD^{commit}']:
                            return subprocess.CompletedProcess(command, code, output)
                        return read(command, *args, **kwargs)
                    observer = preview.Inspector(self.home, reader, time.monotonic() + 120)
                    observer.git = self.git
                    with self.assertRaises(ValueError):
                        observer.checkout(self.base)
            # An unquiescent metadata read must escape plan projection unchanged.
            failure = ObservationError('external_observation_unquiescent', False)
            def unquiescent(command, *args, **kwargs):
                if command[-4:] == ['rev-parse', '--show-object-format', '--verify', 'HEAD^{commit}']:
                    raise failure
                return read(command, *args, **kwargs)
            stage = self.root / 'failed-revision-stage'
            stage.mkdir(mode=0o700)
            bundle.unpack(self.archive, stage, str(self.home), workspace_preview=True)
            with self.assertRaises(ObservationError) as caught:
                preview.inspect(staged_files(stage), self.home, unquiescent)
            self.assertIs(caught.exception, failure)
        self.assertFalse((self.root / 'mutations').exists())

    def test_file_open_races_are_bounded_and_never_read_replacements(self):
        # The alarm bounds the regression itself; subprocess.run kills/reaps the
        # isolated child on its independent five-second deadline as a backstop.
        program = r'''
import errno, importlib.util, os, signal, sys, time
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0, str(Path(sys.argv[1]) / 'modules/bundle'))
spec = importlib.util.spec_from_file_location('preview', Path(sys.argv[1]) / 'modules/bootstrap/workspace/topology_preview.py')
preview = importlib.util.module_from_spec(spec); spec.loader.exec_module(preview)
root = Path(sys.argv[2]); target = root / 'race-file'
def expired(*_):
    raise TimeoutError('file observation exceeded test deadline')
signal.signal(signal.SIGALRM, expired)
for kind in ('fifo', 'regular', 'symlink'):
    target.write_bytes(b'original')
    replacement = root / 'replacement'
    replacement.write_bytes(b'unrelated data')
    native_open = os.open
    opened = []
    def raced_open(path, flags, *args, **kwargs):
        if Path(path) == target:
            target.unlink()
            if kind == 'fifo': os.mkfifo(target)
            elif kind == 'symlink': target.symlink_to(replacement)
            else: replacement.rename(target)
        fd = native_open(path, flags, *args, **kwargs)
        opened.append(fd)
        return fd
    reader = preview.Inspector(root, None, time.monotonic() + .5)
    signal.setitimer(signal.ITIMER_REAL, 1)
    try:
        with patch.object(preview.os, 'open', side_effect=raced_open), patch.object(
                preview.os, 'read', side_effect=AssertionError('replacement must not be read')):
            try: reader.files(root, b'race-file\0')
            except (preview.contract.Unsupported, preview.discovery.ObservationError, OSError) as exc:
                assert not isinstance(exc, TimeoutError)
            else: raise AssertionError('replacement was accepted')
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)
    for fd in opened:
        try: os.fstat(fd)
        except OSError as exc: assert exc.errno == errno.EBADF
        else: raise AssertionError('descriptor leaked')
    target.unlink()
    if replacement.exists(): replacement.unlink()
print('PASS: FIFO, regular-file and symlink races rejected before reading')
'''
        result = subprocess.run([sys.executable, '-B', '-c', program, str(ROOT), str(self.home)],
                                env=self.environment, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        self.assertIn(b'FIFO, regular-file and symlink races rejected', result.stdout)

    def test_executable_checkout_hooks_block_switch_but_preserve_match(self):
        self.paths, self.branches, self.parents = self.paths[:1], ['main'], [0]
        self.configure()
        hooks = self.base / '.git/hooks'; hooks.mkdir()
        (self.base / '.git/refs/heads/alternate').write_text(self.oid + '\n')
        for name in ('post-checkout', 'post-index-change', 'reference-transaction'):
            with self.subTest(hook=name):
                hook = hooks / name
                hook.write_text('#!/bin/sh\nprintf hook >> "$TEST_MUTATIONS"\n')
                hook.chmod(0o700)
                row = self.git_rows(self.preview())[0]
                self.assertEqual(row['disposition'], 'satisfied')
                (self.base / '.git/HEAD').write_text('ref: refs/heads/alternate\n')
                row = self.git_rows(self.preview())[0]
                self.assertEqual((row['disposition'], row['reason']), ('blocked', 'workspace_hooks_unsupported'))
                (self.base / '.git/HEAD').write_text('ref: refs/heads/main\n')
                hook.unlink()

    def test_file_observation_deadline_and_volume_remain_bounded(self):
        spec = importlib.util.spec_from_file_location('bounded_preview',
            ROOT / 'modules/bootstrap/workspace/topology_preview.py')
        preview = importlib.util.module_from_spec(spec); spec.loader.exec_module(preview)
        observer = preview.Inspector(self.home, None, time.monotonic() - 1)
        with patch.object(preview.os, 'open', side_effect=AssertionError('expired inspection opened a file')):
            with self.assertRaises(preview.discovery.ObservationError):
                observer.files(self.base, b'tracked.txt\0')
        observer.deadline = time.monotonic() + 10
        observer.bytes_read = 16 * 1024 * 1024
        with patch.object(preview.os, 'open', side_effect=AssertionError('over-budget file opened')):
            with self.assertRaises(preview.contract.Unsupported):
                observer.files(self.base, b'tracked.txt\0')
        (self.base / 'tracked.txt').write_bytes(b'x' * 131072)
        observer.bytes_read = 0
        descriptors = []
        native_read = os.read
        def deadline_during_read(fd, count):
            descriptors.append(fd)
            observer.deadline = 0
            return native_read(fd, count)
        with patch.object(preview.os, 'read', side_effect=deadline_during_read):
            with self.assertRaises(preview.discovery.ObservationError):
                observer.files(self.base, b'tracked.txt\0')
        self.assertEqual(len(descriptors), 1)
        with self.assertRaises(OSError):
            os.fstat(descriptors[0])

    def test_linked_worktrees_use_shared_hooks_and_nonexecutables_are_inert(self):
        hooks = self.base / '.git/hooks'; hooks.mkdir()
        hook = hooks / 'post-checkout'
        hook.write_text('#!/bin/sh\nprintf hook >> "$TEST_MUTATIONS"\n')
        hook.chmod(0o600)
        self.branches[1] = 'available'
        (self.base / '.git/refs/heads/available').write_text(self.oid + '\n')
        self.configure()
        row = next(row for row in self.git_rows(self.preview()) if row['checkout_id'] == self.ids[1])
        self.assertEqual(row['action'], 'switch_branch')
        hook.chmod(0o700)
        row = next(row for row in self.git_rows(self.preview()) if row['checkout_id'] == self.ids[1])
        self.assertEqual((row['disposition'], row['reason']), ('blocked', 'workspace_hooks_unsupported'))
        hook.chmod(0o600)
        shutil.rmtree(self.base / '.git/worktrees')
        shutil.rmtree(self.home / self.paths[1]); shutil.rmtree(self.home / self.paths[2])
        plan = self.preview()
        self.assertEqual(sum(row['action'] == 'add_worktree' for row in self.git_rows(plan)), 2)
        hook.chmod(0o700)
        plan = self.preview()
        self.assertEqual(self.git_rows(plan)[0]['disposition'], 'satisfied')
        self.assertTrue(all(row['disposition'] == 'blocked' for row in self.git_rows(plan)[1:]))

    def test_hooks_path_overrides_block_actions_without_following_them(self):
        self.paths, self.branches, self.parents = self.paths[:1], ['main'], [0]
        self.configure()
        original = (self.base / '.git/config').read_text()
        (self.base / '.git/refs/heads/alternate').write_text(self.oid + '\n')
        for scope in ('local', 'global'):
            with self.subTest(scope=scope):
                config = self.base / '.git/config' if scope == 'local' else self.home / '.gitconfig'
                config.write_text((original if scope == 'local' else '') + '[core]\nhooksPath = missing-hooks\n')
                self.assertEqual(self.git_rows(self.preview())[0]['disposition'], 'satisfied')
                (self.base / '.git/HEAD').write_text('ref: refs/heads/alternate\n')
                row = self.git_rows(self.preview())[0]
                self.assertEqual((row['disposition'], row['reason']), ('blocked', 'workspace_hooks_unsupported'))
                (self.base / '.git/HEAD').write_text('ref: refs/heads/main\n')
                if scope == 'local': config.write_text(original)
                else: config.unlink()

    def test_clone_hook_routing_and_includes_fail_closed(self):
        self.paths, self.branches, self.parents = self.paths[:1], ['main'], [0]
        self.configure()
        shutil.rmtree(self.home / 'Projects')
        (self.home / '.gitconfig-work').write_text('[user]\n name = Work\n email = work@example.invalid\n')
        profile = '[includeIf "gitdir:~/Work/"]\npath = ~/.gitconfig-work\n'
        (self.home / '.gitconfig').write_text(profile)
        self.assertEqual(self.git_rows(self.preview())[0]['action'], 'clone')
        with (self.home / '.gitconfig-work').open('a') as fragment:
            fragment.write('[core]\n hooksPath = unsafe\n')
        for content in (profile,
                        '[core]\nhooksPath = missing-hooks\n',
                        '[include]\npath = missing-config\n',
                        '[init]\ntemplateDir = missing-template\n'):
            (self.home / '.gitconfig').write_text(content)
            row = self.git_rows(self.preview())[0]
            self.assertEqual((row['disposition'], row['reason']), ('blocked', 'workspace_hooks_unsupported'))

    def test_detached_switch_named_oid_diagnostic_and_operation_lock(self):
        self.branches[0] = ''; self.configure()
        row = self.git_rows(self.preview())[0]
        self.assertEqual((row['action'], row['head_kind']), ('switch_branch', 'detached'))
        (self.base / '.git/index.lock').write_text('fixture lock')
        self.assertEqual(self.git_rows(self.preview())[0]['reason'], 'workspace_operation_in_progress')
        (self.base / '.git/index.lock').unlink()
        self.branches[0] = 'main'; self.configure()
        self.topology['groups'][0]['members'][0]['head_oid'] = 'f' * 40
        (self.stage / self.contract.TOPOLOGY).write_bytes(json.dumps(self.topology).encode())
        self.archive.unlink(); self.pack()
        self.assertEqual(self.git_rows(self.preview())[0]['disposition'], 'satisfied')

    def test_unstable_observation_is_not_a_plan_and_status_reobserves(self):
        spec = importlib.util.spec_from_file_location('topology_preview_fixture',
            ROOT / 'modules/bootstrap/workspace/topology_preview.py')
        inspector = importlib.util.module_from_spec(spec); spec.loader.exec_module(inspector)
        calls = 0
        def reader(command, timeout, *, env):
            nonlocal calls
            result = subprocess.run(command, timeout=timeout, env=env, capture_output=True)
            if 'status' in command:
                calls += 1
                if calls == 1:
                    result.stdout = b' M tracked.txt\0'
            return result
        before = bundle.fingerprint(self.home)
        with patch.dict(os.environ, self.environment, clear=True):
            observed = inspector.inspect(bundle.validate_archive(self.archive), str(self.home), reader)
        self.assertTrue(all(row['reason'] == 'workspace_observation_changed' for row in observed['plan']))
        request = dict(protocol_version=1, operation_id='status-fixture', operation='environment_compare',
                       parameters=dict(bundle_path=str(self.archive)))
        result = subprocess.run(['bash', str(self.project / 'modules/core/application-interface/core.sh')],
            input=json.dumps(request).encode(), cwd=self.project, env=self.environment, capture_output=True)
        events = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(result.returncode, 0, events)
        self.assertEqual(events[-1]['type'], 'completed')
        compared = next(event['data'] for event in events if event['type'] == 'result')
        self.assertEqual(compared['comparison']['verdict'], 'no_differences_detected')
        self.assertEqual(compared['comparison']['counts']['matching'], 5)
        self.assertEqual([row['predicate'] for row in compared['records']['verification_records']].count('topology'), 3)
        self.assertTrue(compared['read_only'])
        self.assertFalse(compared['publication_occurred'])
        self.assertFalse(compared['target_mutation_may_have_started'])
        self.assertEqual(before, bundle.fingerprint(self.home))
        self.assertFalse((self.project / 'config/generated').exists())
        self.assertFalse((self.root / 'mutations').exists())


if __name__ == "__main__":
    unittest.main()
