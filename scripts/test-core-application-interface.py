#!/usr/bin/env python3
"""Focused Stage 15B/15C structured Core checks."""

from contextlib import ExitStack
import importlib.util
import io
import os
import stat
from unittest.mock import patch
import json
import pathlib
import subprocess
import sys
import tarfile
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CORE = ROOT / "modules/core/application-interface/core.sh"
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "modules/bundle"))
import bundle


def invoke(payload):
    return subprocess.run(
        ["bash", str(CORE)], input=payload, stdout=subprocess.PIPE,
        stderr=subprocess.PIPE, cwd=ROOT, check=False,
    )


class TechnicalLoggerTests(unittest.TestCase):
    """Production writer, Bash call sites and separate structured FD on disposable storage."""

    session = """
source modules/core/common/common.sh
source modules/core/logger/logger.sh
MODE=--dry-run
VERBOSE=false
LOG_DIR="$HOME/logs"
umask 000
trap 'close_logger "$?"' EXIT
"""
    operation = 'B2749695-84F4-4B3A-AA17-C35196175DFC'

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = pathlib.Path(temporary.name).resolve()
        self.logs = self.root / 'logs'
        self.latest = self.logs / 'latest.log'
        self.env = dict(PATH=os.environ['PATH'], HOME=str(self.root), TMPDIR=str(self.root),
                        MACSEED_APPLICATION_EXECUTION='true', MACSEED_APPLICATION_OPERATION_ID=self.operation)

    def shell(self, body, **env):
        return subprocess.run(['/bin/bash', '-uc', self.session + body], env={**self.env, **env},
                              cwd=ROOT, timeout=15, capture_output=True, text=True)

    def test_logger_concurrent_and_same_second(self):
        result = self.shell("""
for n in 1 2 3 4; do
    (
        trap 'close_logger "$?"' EXIT
        init_logger
        [[ "$LOGGER_STATUS" == active ]] || exit 2
        log "Modules Checked : $n"
        close_logger
        [[ "$LOGGER_STATUS" == closed ]]
    ) &
    active[$n]=$!
done
for pid in "${active[@]}"; do wait "$pid" || exit 2; done
""")
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, '', ''))
        history = self.logs / 'history'
        files = list(history.glob('preview-*.log'))
        self.assertEqual(len(files), 4)
        self.assertEqual({stat.S_IMODE(path.stat().st_mode) for path in [history, self.logs]}, {0o700})
        bodies = [path.read_text() for path in files]
        self.assertIn(self.latest.read_text(), bodies)
        for path in files + [self.latest]:
            self.assertEqual((stat.S_IMODE(path.stat().st_mode), path.stat().st_nlink), (0o600, 1))
            self.assertIn('Operation: ' + self.operation, path.read_text())
            self.assertEqual(path.read_text().count('Modules Checked : '), 1)
            self.assertTrue(path.read_text().endswith('Status   : Completed\n'))
        self.assertEqual({body.split('Modules Checked : ')[1][0] for body in bodies}, set('1234'))
        # Force two invocations into the exact same second, independent of host load.
        logger = self.writer()
        with patch.object(logger.time, 'strftime', return_value='2001-01-01_00-00-00'), ExitStack() as stack:
            first = logger.History(stack, str(self.logs), 'check')
            second = logger.History(stack, str(self.logs), 'check')
            self.assertNotEqual(first.name, second.name)
            self.assertNotEqual(os.fstat(first.fd).st_ino, os.fstat(second.fd).st_ino)

    @staticmethod
    def writer():
        spec = importlib.util.spec_from_file_location('technical', ROOT / 'modules/core/logger/technical.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module

    def test_logger_unknown_legacy_and_hostile_storage(self):
        sentinel = self.root / 'unrelated'
        sentinel.write_bytes(b'preserve')
        sentinel.chmod(0o600)
        target = self.root / 'elsewhere'
        target.mkdir()
        self.logs.symlink_to(target)
        self.assertIn('failed_initialization', self.shell('init_logger').stderr)
        self.assertFalse(list(target.iterdir()))
        self.logs.unlink()
        self.logs.mkdir(mode=0o700)
        history = self.logs / 'history'
        history.symlink_to(target)
        self.assertIn('failed_initialization', self.shell('init_logger').stderr)
        self.assertFalse(list(target.iterdir()))
        history.unlink()
        for kind in ('symlink', 'hardlink', 'unknown', 'fifo'):
            with self.subTest(kind=kind):
                if kind == 'symlink':
                    self.latest.symlink_to(sentinel)
                elif kind == 'hardlink':
                    os.link(sentinel, self.latest)
                elif kind == 'fifo':
                    os.mkfifo(self.latest)
                else:
                    self.latest.write_bytes(b'foreign')
                    self.latest.chmod(0o600)
                before = self.latest.lstat()
                self.assertIn('failed_initialization', self.shell('init_logger').stderr)
                self.assertTrue(os.path.samestat(before, self.latest.lstat()))
                self.assertEqual(sentinel.read_bytes(), b'preserve')
                self.latest.unlink()
        self.logs.chmod(0o777)
        self.assertIn('failed_initialization', self.shell('init_logger').stderr)
        self.logs.chmod(0o755)
        history.mkdir(mode=0o755)
        (history / 'prior.log').write_bytes(b'prior')
        legacy = b'2001-01-01 01:23:45 ' + b'=' * 42 + b'\n2001-01-01 01:23:45  Macseed legacy\n'
        self.latest.write_bytes(legacy)
        self.assertEqual(self.shell('init_logger; close_logger').stderr, '')
        self.assertEqual(self.latest.read_bytes(), legacy)
        self.assertEqual((history / 'prior.log').read_bytes(), b'prior')
        self.assertTrue((self.logs / 'managed/latest.log').is_file())

    def test_logger_reattachment_and_private_projection(self):
        result = self.shell(r"""
source modules/bootstrap/workspace/folders.sh
blueprint_exists() { return 1; }
blueprint_generated_file() { echo fixture; }
workspace_read_bootstrap_folders() { echo SECRET_FOLDER; }
workspace_bootstrap_path_valid() { return 0; }
init_logger
preview_workspace_folders || exit 2
detail $'SECRET_TOKEN\n[ERROR] injected\r\033\u2028'
detail 'https://user:SECRET@invalid/remote'
detail 'VS Code CLI result: exit_code=37 reason=unknown'
detail 'Zsh Function restoration: shell_staging_metadata_copy_mismatch'
preview_action 'Would change macOS setting: SECRET (old -> new)'
log '[BLUEPRINT] RESULT: CANCELLED'
close_logger
[[ "$LOGGER_STATUS" == closed ]]
""", MACSEED_APPLICATION_OPERATION_ID='SECRET_ID')
        self.assertEqual((result.returncode, result.stderr), (0, ''))
        self.assertIn('SECRET_FOLDER', result.stdout)
        body = self.latest.read_text()
        self.assertIn('Would create workspace folder [item omitted]', body)
        self.assertIn('Would change macOS setting [item omitted]', body)
        self.assertIn('exit_code=37 reason=unknown', body)
        self.assertIn('shell_staging_metadata_copy_mismatch', body)
        self.assertIn('[BLUEPRINT] RESULT: CANCELLED', body)
        for private in ('SECRET', 'injected', 'old -> new', 'https:', str(self.root), 'Operation:', '\x1b'):
            self.assertNotIn(private, body)
        for attack in ('mv "$LOG_FILE" "$HOME/moved"; echo foreign > "$LOG_FILE"',
                       'ln "$LOG_FILE" "$HOME/extra"',
                       'mv "$LOG_DIR/history" "$HOME/prior"; mkdir -m 700 "$LOG_DIR/history"'):
            result = self.shell('init_logger; ' + attack + '; log ""; close_logger; echo "$LOGGER_STATUS"')
            self.assertRegex(result.stdout, r'failed_(write|latest)')
            self.assertEqual(self.latest.read_text(), body)

    def test_logger_failures_preserve_protocol_and_exit(self):
        # A wrapper patches exactly the writer syscall under test. Failures are
        # armed after readiness so a generic startup error cannot satisfy them.
        helper = self.root / 'fault.py'
        helper.write_text(f"""
import errno, os, sys
sys.path.insert(0, {str(ROOT / 'modules/core/logger')!r})
import technical
original = technical.History.__init__
def armed(self, *args):
    kind = os.environ['FAULT']
    call = getattr(os, kind)
    ready = False
    def fail(fd, *values):
        if ready and fd == self.fd:
            if kind == 'close':
                call(fd)
            raise OSError(errno.ENOSPC, 'SYNTHETIC_SECRET')
        return call(fd, *values)
    setattr(os, kind, fail)
    original(self, *args)
    ready = True
technical.History.__init__ = armed
sys.exit(technical.serve())
""")
        for fault in ('write', 'fsync', 'close'):
            with self.subTest(fault=fault):
                result = self.shell("""
LOGGER_HELPER="$HOME/fault.py"
MACSEED_REPORT_FD=1
init_logger
[[ "$LOGGER_STATUS" == active ]] || exit 90
log 'Modules Inspected : 1'
application_record module install_brew_packages finished 2 false
close_logger 2
[[ "$LOGGER_CLOSED" == false ]] || exit 91
exit 2
""", FAULT=fault)
                self.assertEqual(result.returncode, 2, result)
                self.assertIn('failed_' + ('sync' if fault == 'fsync' else fault), result.stderr)
                self.assertNotIn('SYNTHETIC_SECRET', result.stderr + result.stdout)
                self.assertEqual(json.loads(result.stdout)['reason'], 'module_failed')
        prior = self.latest.read_bytes()
        result = self.shell("""
init_logger
mv "$LOG_DIR/latest.log" "$HOME/preserved"
ln -s "$HOME/preserved" "$LOG_DIR/latest.log"
close_logger
exit 1
""")
        self.assertEqual(result.returncode, 1)
        self.assertIn('failed_latest', result.stderr)
        self.assertTrue(self.latest.is_symlink())
        self.assertEqual(self.latest.read_bytes(), prior)

    def test_logger_interruption_and_permission_denied(self):
        self.logs.mkdir(mode=0o500)
        try:
            denied = self.shell('init_logger; close_logger; exit 1')
            self.assertEqual(denied.returncode, 1)
            self.assertIn('failed_initialization', denied.stderr)
        finally:
            self.logs.chmod(0o700)
        stopped = self.shell('init_logger; kill -TERM "$$"; exit 91')
        self.assertEqual(stopped.returncode, 130)
        self.assertEqual(stopped.stderr, '')
        self.assertTrue(self.latest.read_text().endswith('Status   : Interrupted\n'))

    def test_logger_displaced_and_damaged_latest_preserved(self):
        created = self.shell('init_logger; close_logger')
        self.assertEqual(created.stderr, '')
        initial = self.latest.read_bytes()
        # A well-formed marker and terminal cannot authorize replacing edited bytes.
        edited = initial.replace(b'Preview', b'foreign')
        self.assertNotEqual(initial, edited)
        self.latest.write_bytes(edited)
        self.assertIn('failed_latest', self.shell('init_logger; close_logger').stderr)
        self.assertEqual(self.latest.read_bytes(), edited)
        self.latest.write_bytes(initial)

        writer = self.writer()
        install = writer.install
        unrelated = self.logs / 'foreign'
        unrelated.write_bytes(b'preserve even across exchange')
        unrelated.chmod(0o600)
        original = unrelated.stat()

        def intervene(root, temp, replace):
            self.assertTrue(replace)
            os.replace(unrelated, self.latest)
            install(root, temp, replace)

        with ExitStack() as stack:
            history = writer.History(stack, str(self.logs), 'check')
            history.line('Status   : Completed')
            with patch.object(writer, 'install', side_effect=intervene) as swap:
                with self.assertRaises(ValueError):
                    history.publish()
                swap.assert_called_once()
        displaced, = self.logs.glob('.*.partial')
        self.assertTrue(os.path.samestat(displaced.stat(), original))
        self.assertEqual(displaced.read_bytes(), b'preserve even across exchange')

    def test_logger_channels_are_bounded_and_do_not_steal_descriptors(self):
        occupied = self.shell('exec 70>"$HOME/owned"; init_logger; echo preserved >&70; close_logger')
        self.assertIn('failed_initialization', occupied.stderr)
        self.assertEqual((self.root / 'owned').read_text(), 'preserved\n')
        blocked = self.shell("""
init_logger
[[ "$LOGGER_STATUS" == active ]] || exit 91
kill -STOP "$LOGGER_PID"
log 'Modules Inspected : 1'
close_logger
[[ "$LOGGER_STATUS" == failed_channel && -z "$LOGGER_PID" ]]
""")
        self.assertEqual(blocked.returncode, 0, blocked)
        self.assertIn('failed_channel', blocked.stderr)
        self.assertFalse(self.latest.exists())
        self.assertFalse(list(self.root.glob('macseed-log.*')))


class CoreInterfaceTests(unittest.TestCase):
    def test_capabilities(self):
        result = invoke(b'{"protocol_version":1,"operation_id":"round_trip-1","operation":"capabilities"}\n')
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stdout.splitlines()
        self.assertEqual(len(lines), 3)
        records = [json.loads(line) for line in lines]
        self.assertEqual([row["sequence"] for row in records], [1, 2, 3])
        self.assertEqual([row["type"] for row in records], ["started", "result", "completed"])
        self.assertEqual({row["operation_id"] for row in records}, {"round_trip-1"})
        self.assertEqual({row["protocol_version"] for row in records}, {1})
        self.assertEqual(records[1]["data"], {
            "protocol_version": 1,
            "product_version": "3.4.0",
            "features": {"ssh_identity_resolution": {"version": 1, "review": "ssh_restore_review", "max_items": 32}, "secure_restore_destinations": {"version": 1, "selection_version": 2, "inventory": "secure_restore_inventory", "max_items": 32}, "external_ssh_identities": {"version": 1, "destination": "ssh_directory", "max_items": 32}, "pkg_installer_preparation": {"version": 1}, "bundle_comparison": {"version": 1},
                "homebrew_graceful_stop": {"version": 1}, "restore_selection": {"version": 1, "inventory": "bundle_inspect", "selection_modes": ["category", "items"]},
                "shell_script_transfer": {"version": 5, "policy": "opaque-file-v5", "legacy_policies": ["opaque-file-v4"], "inspection": "capture_script_inspect", "max_files": 128, "max_file_bytes": 1048576, "max_content_bytes": 16777216, "max_manifest_bytes": 262144, "request_manifest": "shell-scripts-request.json"},
                "secure_check": {"version": 1, "inventory": "secure_check_inventory", "compare": "secure_check_compare", "selection_version": 2, "max_items": 32, "read_only": True},
                "shell_environment_capture": {"version": 2, "restore_supported": True, "explicit_plaintext": True},
                "shell_integrations": {"version": 1, "required_feature": {"shell-integrations": 1}, "restore_supported": True},
                "starship": {"version": 1, "required_feature": {"starship": 1}, "explicit_activation": True, "restore_supported": True},
                "homebrew_environment": {"version": 1, "required_feature": {"homebrew-environment": 1}, "restore_supported": True},
                "shell_completion": {"version": 1, "required_feature": {"shell-state": 4}, "restore_supported": True},
                "shell_settings": {"version": 1, "required_feature": {"shell-state": 3}, "restore_supported": True},
                "shell_functions_capture": {"version": 1, "required_feature": {"shell-state": 1}, "minimum_macos": "14.4",
                    "explicit_items": True, "mixed_legacy_selection": True, "restore_supported": True},
                "shell_functions_restore": {"version": 1, "predicate": "function_definition", "required_feature": {"shell-state": 1},
                    "minimum_macos": "14.4", "explicit_items": True, "execution_tested": False, "activation": "unknown"}},
            "operations": ["ssh_restore_review", "capabilities", "bundle_inspect", "restore_prepare", "restore_execute", "secure_restore_compare", "secure_restore_inventory", "capture_prepare", "capture_execute", "capture_identity_inspect", "capture_script_inspect", "environment_compare", "secure_check_inventory", "secure_check_compare"],
        })
        self.assertEqual(sum(row["type"] in ("completed", "failed") for row in records), 1)
        self.assertEqual(records[-1]["type"], "completed")

    def test_invalid_requests(self):
        cases = (
            (b"", "invalid_request"),
            (b"{", "invalid_request"),
            (b'{"protocol_version":2,"operation_id":"id","operation":"capabilities"}', "unsupported_protocol"),
            (b'{"protocol_version":true,"operation_id":"id","operation":"capabilities"}', "invalid_request"),
            (b'{"protocol_version":1,"operation_id":"id","operation":"other"}', "unsupported_operation"),
            (b'{"protocol_version":1,"operation_id":"id"}', "invalid_request"),
            (b'{"protocol_version":1,"operation_id":7,"operation":"capabilities"}', "invalid_request"),
            (b'{"protocol_version":1,"operation_id":"id","operation":7}', "invalid_request"),
            (b'{"protocol_version":1,"operation_id":"id","operation":"capabilities"}{"extra":1}', "invalid_request"),
            (b'{"protocol_version":1,"operation_id":"id","operation":"capabilities","extra":1}', "invalid_request"),
            (b'{"protocol_version":1,"protocol_version":1,"operation_id":"id","operation":"capabilities"}', "invalid_request"),
            (b'{"protocol_version":1,"operation_id":"id","operation":"capture_prepare","parameters":{"selection":null,"homebrew_environment":true}}', "invalid_request"),
            (b'{"protocol_version":1,"operation_id":"id","operation":"capture_prepare","parameters":{"selection":null,"shell_environment":true,"homebrew_environment":false}}', "invalid_request"),
            (b'{"protocol_version":1,"operation_id":"id","operation":"capture_prepare","parameters":{"selection":null,"starship":true}}', "invalid_request"),
            (b'{"protocol_version":1,"operation_id":"id","operation":"capture_prepare","parameters":{"selection":null,"shell_integrations":true}}', "invalid_request"),
            (b'{"protocol_version":1,"operation_id":"id","operation":"capture_prepare","parameters":{"selection":null,"shell_environment":true,"shell_integrations":false}}', "invalid_request"),
            (b'{"protocol_version":1,"operation_id":"id","operation":"capture_prepare","parameters":{"selection":null,"starship_activation_ids":[]}}', "invalid_request"),
        )
        for payload, code in cases:
            with self.subTest(payload=payload):
                result = invoke(payload)
                self.assertNotEqual(result.returncode, 0)
                records = [json.loads(line) for line in result.stdout.splitlines()]
                self.assertEqual(len(records), 1)
                self.assertEqual(records[0]["type"], "failed")
                self.assertEqual(records[0]["data"]["code"], code)

    def test_human_cli_unchanged(self):
        for flag, expected in (("--version", "Version 3.4.0"), ("--help", "--capture")):
            with self.subTest(flag=flag):
                result = subprocess.run(
                    ["bash", "bootstrap.sh", flag], cwd=ROOT,
                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(expected, result.stdout.decode())

    def test_bundle_inspect(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = pathlib.Path(temporary)
            stage = root / "stage"
            stage.mkdir()
            output = root / "demo bundle é.mbt"
            categories = {name: False for name in bundle.CATEGORY_FLAGS}
            categories["vscode-settings"] = True
            blueprint = ("[categories]\n" +
                         "".join(f'{name}="{str(enabled).lower()}"\n'
                                 for name, enabled in categories.items()) +
                         "".join(f"\n[{name}]\n" +
                                 ("demo-app\n" if name == "homebrew-casks" else "")
                                 for name in bundle.ITEMS)).encode()
            bundle.write_file(stage / "blueprint.conf", blueprint)
            bundle.write_file(stage / "generated/brew-casks.conf", b"demo-app\n")
            private = b'{"private-setting":"not-for-protocol"}'
            bundle.write_file(stage / "generated/vscode/settings.json", private)
            bundle.write_file(stage / "secure.age", b"age-encryption.org/v1\nprivate-ciphertext")
            bundle.pack(stage, output, "/Users/source")
            original = output.read_bytes()

            def inspect(path):
                return invoke(json.dumps({
                    "protocol_version": 1, "operation_id": "inspect-1",
                    "operation": "bundle_inspect", "parameters": {"path": str(path)},
                }).encode())

            response = inspect(output)
            self.assertEqual(response.returncode, 0, response.stderr)
            events = [json.loads(line) for line in response.stdout.splitlines()]
            self.assertEqual([event["type"] for event in events], ["started", "result", "completed"])
            self.assertEqual([event["sequence"] for event in events], [1, 2, 3])
            self.assertEqual({key: value for key, value in events[1]["data"].items() if key != "restore_selection"}, {
                "format_version": 1,
                "selected_categories": ["vscode-settings"],
                "selected_item_counts": {name: 1 if name == "homebrew-casks" else 0
                                         for name in bundle.ITEMS},
                "secure_component": True,
                "external_tools": {},
            })
            self.assertEqual(events[-1]["type"], "completed")
            self.assertNotIn(str(output).encode(), response.stdout)
            self.assertNotIn(private, response.stdout)
            self.assertNotIn(b"private-ciphertext", response.stdout)
            self.assertEqual(output.read_bytes(), original)
            self.assertEqual({path.name for path in root.iterdir()}, {"stage", output.name})

            missing = inspect(root / "missing.mbt")
            self.assertEqual(json.loads(missing.stdout.splitlines()[-1])["data"]["code"],
                             "bundle_unavailable")
            malformed = root / "malformed.mbt"
            malformed.write_bytes(b"not a Bundle")
            self.assertEqual(json.loads(inspect(malformed).stdout.splitlines()[-1])["data"]["code"],
                             "bundle_invalid")
            self.assertEqual(json.loads(inspect(stage).stdout.splitlines()[-1])["data"]["code"],
                             "bundle_invalid")
            linked = root / "linked.mbt"
            linked.symlink_to(output)
            self.assertEqual(json.loads(inspect(linked).stdout.splitlines()[-1])["data"]["code"],
                             "bundle_invalid")

            unsupported = root / "unsupported.mbt"
            with tarfile.open(output) as source, tarfile.open(unsupported, "w") as target:
                for member in source.getmembers():
                    data = source.extractfile(member).read()
                    if member.name == "manifest.json":
                        manifest = json.loads(data)
                        manifest["version"] = 2
                        data = json.dumps(manifest).encode()
                    member.size = len(data)
                    target.addfile(member, io.BytesIO(data))
            self.assertEqual(json.loads(inspect(unsupported).stdout.splitlines()[-1])["data"]["code"],
                             "unsupported_bundle")

            tampered = root / "tampered.mbt"
            with tarfile.open(output) as source, tarfile.open(tampered, "w") as target:
                for member in source.getmembers():
                    data = source.extractfile(member).read()
                    if member.name == "generated/brew-casks.conf":
                        data = b"other-app\n"
                    member.size = len(data)
                    target.addfile(member, io.BytesIO(data))
            with self.assertRaises(bundle.Invalid):
                bundle.unpack(tampered, root / "unpacked", "/Users/target")
            failure = inspect(tampered)
            failure_events = [json.loads(line) for line in failure.stdout.splitlines()]
            self.assertNotEqual(failure.returncode, 0)
            self.assertEqual([event["type"] for event in failure_events], ["started", "failed"])
            self.assertEqual(failure_events[-1]["data"]["code"], "bundle_invalid")
            self.assertFalse((root / "unpacked").exists())

    def test_bundle_request_validation(self):
        for parameters in ({"path": "relative.mbt"}, {"path": 7}, {},
                           {"path": "/tmp/example.mbt", "extra": 1}):
            with self.subTest(parameters=parameters):
                response = invoke(json.dumps({
                    "protocol_version": 1, "operation_id": "inspect-2",
                    "operation": "bundle_inspect", "parameters": parameters,
                }).encode())
                self.assertNotEqual(response.returncode, 0)
                events = [json.loads(line) for line in response.stdout.splitlines()]
                self.assertEqual(len(events), 1)
                self.assertEqual(events[0]["type"], "failed")
                self.assertEqual(events[0]["data"]["code"], "invalid_request")


if __name__ == "__main__":
    unittest.main()
