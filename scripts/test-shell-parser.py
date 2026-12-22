#!/usr/bin/env python3
"""Focused native parser admission, isolation and qualification corpus checks."""
import hashlib
import base64
import copy
import importlib.util
import json
import os
from pathlib import Path
import platform
import random
import select
import shutil
import signal
import subprocess
import tarfile
import tempfile
import time
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
CORPUS = ROOT / 'scripts/fixtures/shell-parser'
spec = importlib.util.spec_from_file_location('shell_parser_build', ROOT / 'scripts/build-shell-parser.py')
builder = importlib.util.module_from_spec(spec)
spec.loader.exec_module(builder)
spec = importlib.util.spec_from_file_location('shell_state', ROOT / 'modules/shell/state.py')
state = importlib.util.module_from_spec(spec)
spec.loader.exec_module(state)
spec = importlib.util.spec_from_file_location('shell_observe', ROOT / 'modules/shell/observe.py')
observer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(observer)
spec = importlib.util.spec_from_file_location('shell_functions', ROOT / 'modules/shell/functions.py')
functions = importlib.util.module_from_spec(spec)
spec.loader.exec_module(functions)


def launch_enforced(test, client, requirement):
    """Independent benign control, using the unchanged trusted build requirement.

    Never classify a failed security assertion or functions_unavailable as a
    platform capability. Any unexpected exit/error fails qualification.
    """
    run = client.Parser._run
    test.assertEqual(run('/usr/bin/true', b'', b'', lambda: False), (b'', 0))
    output, code = run('/usr/bin/true', requirement, b'', lambda: False)
    test.assertEqual(output, b'')
    test.assertIn(code, (0, -signal.SIGKILL))
    test.assertEqual(run('/usr/bin/true', b'', b'', lambda: False), (b'', 0))
    return code == -signal.SIGKILL


class ShellStateTests(unittest.TestCase):
    """Pure codec tests share the Shell harness; no helper build or HOME access."""
    def test_integration_grammar_and_preferences(self):
        env = state.environment
        for line, name in [('source <(fzf --zsh)', 'fzf'), ('source <(/opt/homebrew/bin/fzf --zsh)', 'fzf'),
                ('eval "$(zoxide init zsh)"', 'zoxide'), ('eval "$(zoxide init zsh --cmd jump_to)"', 'zoxide'), ('eval "$(zoxide init --cmd cd zsh --hook prompt)"', 'zoxide'),
                ('eval "$(zoxide init --no-cmd --hook none zsh)"', 'zoxide')]:
            self.assertEqual(env.classify(line, integrations=True)[:2], ('initializer', name))
            with self.assertRaises(env.Excluded):
                env.classify(line)
        for text in ('source "$HOME/.fzf.zsh"', 'source <(fzf --zsh; echo bad)',
                'eval "$(zoxide init zsh --cmd if)"', 'eval "$(zoxide init zsh --cmd nocorrect)"', 'eval "$(zoxide init zsh --cmd eval)"', 'eval "$(zoxide init zsh --cmd j --no-cmd)"',
                'eval "$(zoxide init zsh --hook pwd --hook none)"', 'eval "$(zoxide init bash)"'):
            with self.assertRaises(env.Excluded):
                env.classify(text, integrations=True)
        for key, value, valid in [('FZF_DEFAULT_OPTS', '--height=40% --layout=reverse --exact --bind=ctrl-j:down,ctrl-k:up', True),
                ('FZF_CTRL_T_COMMAND', '', True), ('FZF_ALT_C_COMMAND', '', True), ('FZF_CTRL_R_COMMAND', '', True),
                ('FZF_CTRL_T_COMMAND', 'ls', False), ('FZF_CTRL_R_OPTS', '--no-sort --border', True), ('FZF_DEFAULT_OPTS', '--height 40% --color=fg:#eeeeee', True), ('_ZO_ECHO', '1', True), ('_ZO_MAXAGE', '5000', True),
                ('FZF_DEFAULT_OPTS', '--color=fg:256', False), ('FZF_DEFAULT_OPTS', '--preview=cat', False), ('FZF_DEFAULT_OPTS', '--bind=start:reload(ls)', False),
                ('__fzf_awk', 'other', False), ('fzf_default_completion', 'other', False), ('FZF_DEFAULT_COMMAND', 'ls', False), ('FZF_DEFAULT_OPTS_FILE', 'opts', False),
                ('_ZO_FZF_OPTS', '--bind=enter:execute(ls)', False), ('_ZO_DATA_DIR', 'somewhere', False)]:
            _, name, ir = env.classify(f"export {key}='{value}'")
            self.assertEqual(env.integration_variables(name, ir), valid, key)

    def test_integration_formula_capabilities(self):
        providers = functions.providers
        for name, old, minimum, newer in [('fzf', '0.47.0', '0.48.0', '0.74.4'), ('zoxide', '0.8.0', '0.9.0', '0.9.9')]:
            for version in (minimum, newer, '1.0.0'):
                self.assertEqual(providers.integration_version(name, dict(versions=dict(stable=version)), version + '_2'), version)
            for receipt, keg in [(dict(versions=dict(stable=old)), old), ({}, newer),
                                 (dict(versions=dict(stable=newer)), old)]:
                with self.assertRaises(providers.Unqualified):
                    providers.integration_version(name, receipt, keg)
        old = providers.integration_version('fzf', dict(versions=dict(stable='0.47.0')), '0.47.0', chooser=True)
        self.assertFalse(providers.chooser_capability({'formula-version:fzf': old}))
        self.assertFalse(providers.chooser_capability({}))
        self.assertFalse(providers.chooser_capability({'formula-version:fzf': '0.50.0'}))
        self.assertTrue(providers.chooser_capability({'formula-version:fzf': '0.51.0'}))
        self.assertIn('mktemp', providers.FZF_HELPERS)
        self.assertFalse(providers.widget_switches_supported('0.48.0', {'FZF_ALT_C_COMMAND'}))
        self.assertTrue(providers.widget_switches_supported('0.48.1', {'FZF_CTRL_T_COMMAND'}))
        self.assertFalse(providers.widget_switches_supported('0.65.2', {'FZF_CTRL_R_COMMAND'}))
        self.assertTrue(providers.widget_switches_supported('0.66.0', {'FZF_CTRL_R_COMMAND'}))

    def test_formula_completion_install_evidence(self):
        site = '/opt/homebrew/share/zsh/site-functions'
        keg = '/opt/homebrew/Cellar/zoxide/1'
        before = {site: [1, 2, 0, 0, 0o755, 10], site + '/_brew': [1, 3, 10, 'fixture'],
                  'completion_entries': ['_brew']}
        after = dict(before)
        after.update({site: [*before[site][:-1], 20], site + '/_zoxide':
                      [1, 4, 20, '../../../Cellar/zoxide/1/share/zsh/site-functions/_zoxide'],
                      keg: [1, 5], keg + '/share/zsh/site-functions/_zoxide': [1, 6, 'content'],
                      'completion_entries': ['_brew', '_zoxide']})
        def project(value):
            return functions.providers.install_inputs({'homebrew-environment': value}, {'zoxide'})
        self.assertEqual(project(before), project(after))
        for changed in [{site + '/_brew': [1, 3, 21, 'different']}, {site: [9, *after[site][1:]]},
                        {'completion_entries': ['_brew', '_other', '_zoxide']},
                        {site + '/_zoxide': [1, 4, 20, '../../../Cellar/other/1/share/zsh/site-functions/_zoxide']}]:
            self.assertNotEqual(project(before), project(dict(after, **changed)))

    def test_missing_starship_configuration_volume_preflight(self):
        recovery = state.legacy()
        with tempfile.TemporaryDirectory() as directory:
            home = str(Path(directory).resolve())
            args = home, '.config/starship.toml', recovery, state.environment.PRIVATE
            with patch.object(recovery.sources, 'swap_supported', side_effect=ValueError('publication_unavailable')):
                self.assertIsNone(state.starship.file_observation(*args)[0])
                with self.assertRaisesRegex(ValueError, 'publication_unavailable'):
                    state.starship.file_observation(*args, qualify_creation=True)
            self.assertEqual(list(Path(home).iterdir()), [])

    def test_starship_configuration_boundary(self):
        admitted = lambda raw: state.starship.admitted(raw, state.environment.PRIVATE)
        good = b'format = "$directory$character"\nadd_newline = false\npalette = "night"\n[palettes.night]\nblue = "#336699"\n[directory]\nstyle = "blue"\n[character]\nsuccess_symbol = "[>](green)"\n'
        self.assertTrue(admitted(good))
        displays = ("[nodejs]\nformat = '\\[[$symbol($version)]($style)\\]'\n[python]\n"
                    "format = '[${symbol}${version}(\\($virtualenv\\))]($style)'\n"
                    "[os.symbols]\nMacos = ' '\n[battery]\ncharging_symbol = '󰂄 '\n"
                    "[kubernetes]\ndisabled = true\n").encode()
        self.assertTrue(admitted(displays))
        for field in (b'[nodejs]\nformat = "$profile"', b'[python]\npython_binary = "/tmp/tool"',
                      b'[python]\nformat = "\\u001b"', b"[python]\nformat = '\\$version'",
                      b'[custom.foo]\nwhen = "true"', b'[env_var.HOME]\nsymbol = "x"',
                      b'[new_module]\nsymbol = "x"', b'[os.symbols]\nMacos = "$(id)"',
                      b'[direnv]\ndisabled = false', b'[nodejs]\ndetect_files = ["private"]'):
            self.assertFalse(admitted(field), field)
        for bad in (b'[custom.x]\ncommand = "whoami"', b'format = "$(id)"', b'format = "%F"',
                    b'format = "`id`"', b'format = "$unknown"', b'format = "hello"\nformat = "again"',
                    b'format = "visible"\n# api_key: abc', b'[directory]\nunsafe_no_escape = true',
                    b'[palettes.x]\nblue = "red"', b'palette = "unknown"', b'format = "\xff"'):
            with self.subTest(bad=bad):
                self.assertFalse(admitted(bad))
        for path in ('.config/starship.toml', '.config/starship/work.toml'):
            self.assertTrue(state.starship.path_supported(path))
        for path in ('.config/starship/../x.toml', '/etc/starship.toml', '.config/starship/.secret'):
            self.assertFalse(state.starship.path_supported(path))
        for source in ('starship', '/opt/homebrew/bin/starship', '/usr/local/bin/starship'):
            text = 'eval "$(' + source + ' init zsh)"'
            self.assertEqual(state.environment.classify(text, starship=True)[:2], ('initializer', 'Starship'))
            with self.assertRaises(state.environment.Excluded):
                state.environment.classify(text)
        scoped = 'eval "$(PATH=/opt/homebrew/bin /opt/homebrew/bin/starship init zsh)"'
        self.assertEqual(state.environment.classify(scoped, starship=True)[2]['variant'], '/opt/homebrew/bin/starship init zsh')
        for text in (scoped.replace('PATH=/opt/homebrew/bin', 'PATH=/other/bin'),
                     scoped.replace('PATH=/opt/homebrew/bin ', 'PATH=/opt/homebrew/bin:$PATH '),
                     scoped.replace('/opt/homebrew/bin/starship', 'starship'), 'eval "$(starship init bash)"', 'eval "$(starship init zsh --print-full-init)"', 'eval "$(command starship init zsh)"'):
            with self.assertRaises(state.environment.Excluded):
                state.environment.classify(text, starship=True)

    def test_completion_grammar(self):
        env = state.environment
        for setup in ('autoload -Uz compinit\ncompinit', 'autoload -U compinit; compinit -D',
                      'autoload -zU compinit && compinit -i'):
            for path in ('', 'fpath+=(~/.config/zsh/completions)\n',
                         'fpath=("/opt/homebrew/share/zsh/site-functions" "${fpath[@]}")\n',
                         'fpath=($fpath /usr/local/share/zsh/site-functions)\n'):
                with self.subTest(setup=setup, path=path):
                    self.assertEqual(env.classify(path + setup, settings=True, completion=True)[:2],
                                     ('setting', 'COMPLETION_INIT'))
                    with self.assertRaises(env.Excluded):
                        env.classify(path + setup, settings=True)
        for form in ('autoload -Uz compinit\ncompinit -u', 'autoload -Uz compinit\ncompinit -C',
                     'autoload -Uz compinit\ncompinit -d ~/custom', 'fpath=(/tmp)',
                     'fpath=("$(brew --prefix)/share/zsh/site-functions" $fpath)',
                     "zstyle -e ':completion:*' menu 'reply=(yes)'", "zstyle ':completion:*' command foo"):
            with self.subTest(form=form), self.assertRaises(env.Excluded):
                env.classify(form, settings=True, completion=True)
        for name, values in env.COMPLETION_STYLES.items():
            for value in values:
                self.assertEqual(env.classify(f'zstyle ":completion:*" {name} {value}', settings=True,
                                              completion=True)[2]['value'], name)

    def test_settings_literal_contract_and_legacy_history(self):
        env = state.environment
        for text in ('setopt AUTO_CD BEEP', 'setopt NO_BEEP', 'setopt EXTENDED_GLOB', 'HISTSIZE=0',
                     'SAVEHIST=1000001', 'HISTFILE="/tmp/history"', 'export HISTSIZE=50',
                     'bindkey -M viins', "bindkey '^R' history-incremental-search-backward"):
            with self.subTest(text=text), self.assertRaises(env.Excluded):
                env.classify(text, settings=True)
        self.assertEqual(env.classify('HISTSIZE=10000')[0], 'variable')
        for text, value in [('HISTSIZE=1', 1), ('SAVEHIST=1000000', 1000000),
                            ('HISTFILE="${HOME}/.zhistory"', '.zhistory'), ('bindkey -v', 'vi')]:
            self.assertEqual(env.classify(text, settings=True)[2]['value'], value)

    def test_environment_words_paths_providers_and_privacy(self):
        env = state.environment
        self.assertEqual(env.scope_explanations([]), [])
        self.assertEqual(env.scope_explanations(['external_initializer', 'unqualified_source']), [
            'Unsupported Shell initializers are outside the saved scope.',
            'Some Shell source relationships could not be inspected safely.'])
        def intent(text):
            return env.classify(text)[2]
        self.assertEqual(intent("export PATH=':/a::/a:'")['path']['components'],
                         [[], [['literal', '/a']], [], [['literal', '/a']], []])
        self.assertEqual(intent('path=("$HOME/bin" $path)')['path']['action'], 'prefix')
        self.assertEqual(intent('path=(/a "$path")')['path']['action'], 'assign-expression')
        self.assertEqual(intent('typeset -U PATH path')['interfaces'], ['PATH', 'path'])
        unique_reset = dict(kind='path-operation', key='path', details=dict(intent=intent('typeset -U path=(/bin)')))
        detail = env.presentation(unique_reset, {'interactive', 'interactive-login'}, '.zshrc')
        self.assertIn('Replace', detail['label'])
        self.assertIn('first occurrence', detail['explanation'])
        self.assertEqual(env.parameter_uses('path', intent('path+=(/bin)')), ({'PATH', 'path'}, {'PATH', 'path'}))
        self.assertEqual(env.parameter_uses('PACKAGES', intent('PACKAGES+=(test)')), ({'PACKAGES'}, {'PACKAGES'}))
        self.assertEqual(intent('export NAME')['operator'], None)
        self.assertEqual(intent('NAME=""')['words'], [[]])
        self.assertEqual(intent('P=~/bin')['words'][0][0], ['home', 'HOME'])
        for source in ['V="$WORDS[2]"', 'V="$ROOT:h"', 'V=$ROOT:t']:
            with self.subTest(source=source), self.assertRaisesRegex(env.Excluded, 'dynamic_expression'):
                env.classify(source)
        self.assertEqual(intent('V="${ROOT}:h"')['words'][0][-1], ['literal', ':h'])
        self.assertEqual(intent('typeset -gx NOTE="café two words"')['words'], [[['literal', 'café two words']]])
        for provider, source in [('Homebrew', 'eval "$(/custom/brew/bin/brew shellenv zsh)"'),
                                 ('nvm', '[[ -s "$NVM_DIR/nvm.sh" ]] && . "$NVM_DIR/nvm.sh"'),
                                 ('mise', 'eval "$(mise activate zsh)"'), ('direnv', 'eval "$(direnv hook zsh)"'),
                                 ('asdf', 'source "$HOME/.asdf/asdf.sh"'), ('Cargo', '. "$HOME/.cargo/env"'),
                                 ('pyenv', 'eval "$(pyenv init - zsh)"'), ('fnm', 'eval "$(fnm env --shell zsh)"')]:
            self.assertEqual(env.classify(source)[:2], ('initializer', provider))
        for source in ['DATA="${PASSWORD:-x}"', 'COLOR=ghp_sensitive12345', "X='gh''p_sensitive12345'",
                       'typeset -A map=(ghp_sensitive12345 value)', 'A="line one\n-----BEGIN PRIVATE KEY-----"',
                       'DATA="redis://alice:hunter2@host"', 'GROUP=$(external)', 'I="${X:=default}"']:
            with self.subTest(source=source), self.assertRaises(env.Excluded):
                intent(source)

    def test_environment_documented_variants(self):
        env = state.environment
        for provider, variant in [('Homebrew', '/opt/homebrew/bin/brew shellenv'), ('pyenv', 'pyenv init --path'),
                                  ('mise', '~/.local/bin/mise activate zsh')]:
            self.assertEqual(env.classify('eval "$(' + variant + ')"')[:2], ('initializer', provider))
        for suffix in ('', ' --no-use'):
            kind, name, ir = env.classify(r'[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"' + suffix)
            self.assertEqual((kind, name, ir['guard'], ir['variant']), ('initializer', 'nvm', 'nonempty-nvm-script', '"$NVM_DIR/nvm.sh"' + suffix))
        self.assertEqual(env.parameter_uses('NVM_DIR', env.classify(env.NVM_DIRECTORY)[2])[1], {'HOME', 'XDG_CONFIG_HOME'})
        for op in ('-', ':-'):
            ir = env.classify('export PATH="${ASDF_DATA_DIR' + op + '$HOME/.asdf}/shims:$PATH"')[2]
            self.assertEqual(ir['words'][0][0], ['home-default', 'ASDF_DATA_DIR', op, '/.asdf'])
        self.assertEqual(env.classify('[[ -d $PYENV_ROOT/bin ]] && export PATH="$PYENV_ROOT/bin:$PATH"')[2]['guard'], 'pyenv-bin-directory')
        self.assertEqual(env.classify('eval "$("${HOME}/.local/bin/mise" activate zsh --shims)"')[2]['variant'],
                         '~/.local/bin/mise activate zsh --shims')
        self.assertEqual(env.classify('eval "$(pyenv init --path --no-rehash)"')[1], 'pyenv')
        for text in [env.NVM_DIRECTORY.replace('printf', 'other'), 'V="${D:-$(run)}"', r'[ -s "$OTHER" ] && \. "$NVM_DIR/nvm.sh"']:
            with self.assertRaises(env.Excluded):
                env.classify(text)

    def test_target_provider_installation_evidence(self):
        providers = functions.providers
        with tempfile.TemporaryDirectory() as work:
            root = Path(work).resolve()
            prefix = root / 'brew'
            evidence = {}
            def install(relative, data, mode=0o600):
                path = prefix / relative
                path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                path.write_bytes(data); path.chmod(mode)
                return path
            files = [install('bin/brew', b'#!/bin/bash\n# reviewed launcher', 0o700),
                     install('Library/Homebrew/brew.sh', b'reviewed dispatch'),
                     install('Library/Homebrew/cmd/shellenv.sh', b'reviewed shellenv')]
            release = tuple(hashlib.sha256(path.read_bytes()).hexdigest() for path in files)
            os_helper = install('Library/Homebrew/utils/os.sh', b'# reviewed os helper')
            helpers = (('utils/os.sh', hashlib.sha256(os_helper.read_bytes()).hexdigest()),)
            # The fixture supplies the independent target prefix and release pin.
            # All checks inside that installation use real files and permissions.
            stamp = providers._stamp
            signed_fixture = Path('/usr/bin/true').read_bytes()
            binaries = {(name, platform.machine()): {hashlib.sha256(signed_fixture).hexdigest()}
                        for name in ('mise', 'fnm', 'direnv')}
            def owned(path, evidence, **options):
                if path in root.parents:
                    return path.lstat()
                return stamp(path, evidence, **options)
            with patch.object(providers, '_prefixes', return_value=[prefix]), patch.object(providers, '_stamp', owned), \
                    patch.object(providers, 'BREW_RELEASES', {release: (helpers, True)}), patch.object(providers, 'FORMULA_BINARIES', binaries):
                self.assertEqual(providers.executable(dict(variant='brew shellenv'), evidence), str(files[0]) + ' shellenv zsh')
                self.assertIn('/usr/bin/id', evidence)
                self.assertEqual(evidence[str(os_helper)][-1], helpers[0][1])
                def writable_system_directory(path, evidence, **options):
                    info = owned(path, evidence, **options)
                    if path == Path('/usr/bin'):
                        return os.stat_result((info.st_mode | 0o020, *info[1:]))
                    return info
                with patch.object(providers, '_stamp', writable_system_directory):
                    with self.assertRaises(providers.Unqualified):
                        providers.executable(dict(variant='brew shellenv'), {})
                with patch.object(providers.subprocess, 'run', return_value=subprocess.CompletedProcess([], 1)) as signature:
                    with self.assertRaises(providers.Unqualified):
                        providers.executable(dict(variant='brew shellenv'), {})
                    self.assertIn('=anchor apple and identifier "com.apple.id"', signature.call_args.args[0])
                os_helper.write_bytes(b'# changed helper')
                with self.assertRaises(providers.Unqualified):
                    providers.executable(dict(variant='brew shellenv'), {})
                os_helper.unlink()
                os_helper.symlink_to(files[1])
                with self.assertRaises(providers.Unqualified):
                    providers.executable(dict(variant='brew shellenv'), {})
                os_helper.unlink()
                install('Library/Homebrew/utils/os.sh', b'# reviewed os helper')
                fresh = {}
                providers.executable(dict(variant='brew shellenv'), fresh)
                self.assertNotEqual(fresh[str(os_helper)], evidence[str(os_helper)])
                original = files[0].read_bytes()
                files[0].write_bytes(b'unreviewed')
                with self.assertRaises(providers.Unqualified):
                    providers.executable(dict(variant='brew shellenv'), {})
                files[0].write_bytes(original)
                arch = platform.machine()
                for name, args in [('mise', 'activate zsh'), ('pyenv', 'init --path'), ('fnm', 'env --shell zsh'), ('direnv', 'hook zsh')]:
                    # A signed native image exercises the platform verifier. It is never run.
                    tool_dir = '/1/libexec/' if name == 'pyenv' else '/1/bin/'
                    real = install('Cellar/' + name + tool_dir + name, signed_fixture, 0o700)
                    receipt = install('Cellar/' + name + '/1/INSTALL_RECEIPT.json', json.dumps(dict(source=dict(tap='homebrew/core'),
                        poured_from_bottle=True, arch=arch)).encode())
                    link = prefix / 'bin' / name
                    link.symlink_to(real)
                    if name == 'pyenv':
                        real.write_bytes(b'#!/usr/bin/env bash\n# inert fixture\n')
                        with self.assertRaises(providers.Unqualified):
                            providers.executable(dict(variant=name + ' ' + args), {})
                        completion = install('Cellar/pyenv/1/completions/pyenv.zsh', b'# fixture')
                        digest = hashlib.sha256(real.read_bytes()).hexdigest()
                        manifest = hashlib.sha256(('pyenv ' + digest + '\n').encode()).hexdigest()
                        with patch.multiple(providers, PYENV_LIBEXEC=manifest, PYENV_REHASH=hashlib.sha256(b'').hexdigest(),
                                            PYENV_COMPLETION=hashlib.sha256(completion.read_bytes()).hexdigest()):
                            self.assertEqual(providers.executable(dict(variant=name + ' ' + args), {}), str(link) + ' ' + args)
                            hook = root / '.pyenv/pyenv.d/rehash/custom.bash'
                            hook.parent.mkdir(parents=True); hook.write_bytes(b'# custom')
                            with self.assertRaises(providers.Unqualified):
                                providers.executable(dict(variant=name + ' ' + args), {}, root)
                    else:
                        self.assertEqual(providers.executable(dict(variant=name + ' ' + args), {}), str(link) + ' ' + args)
                        real.write_bytes(Path('/usr/bin/false').read_bytes())
                        with self.assertRaises(providers.Unqualified):
                            providers.executable(dict(variant=name + ' ' + args), {})
                        real.write_bytes(signed_fixture)
                    if name == 'mise':
                        local = root / '.local/bin/mise'
                        local.parent.mkdir(parents=True)
                        local.symlink_to(link)
                        request = dict(variant='$HOME/.local/bin/mise activate zsh')
                        self.assertEqual(providers.executable(request, {}, root), request['variant'])
                        local.unlink()
                        local.symlink_to(real)
                        with self.assertRaises(providers.Unqualified):
                            providers.executable(request, {}, root)
                        local.unlink()
                        local.write_bytes(signed_fixture)
                        local.chmod(0o700)
                        with self.assertRaises(providers.Unqualified):
                            providers.executable(request, {}, root)
                        with patch.object(providers, 'MISE_RELEASES', {arch: {hashlib.sha256(local.read_bytes()).hexdigest()}}):
                            self.assertEqual(providers.executable(request, {}, root), request['variant'])
                            with self.assertRaises(providers.Unqualified):
                                providers.executable(dict(variant='mise activate zsh'), {}, root)
                    receipt.write_text('{}')
                    with self.assertRaises(providers.Unqualified):
                        providers.executable(dict(variant=name + ' ' + args), {})
                with self.assertRaises(providers.Unqualified):
                    providers.executable(dict(variant='/elsewhere/bin/brew shellenv'), {})

    def test_typed_alias_literal_boundary_and_legacy_compatibility(self):
        base = state.legacy().base
        for body in (r'printf "one\ntwo\n" | grep -F two', 'a && b || c; d > out 2>&1',
                     'print "$value" "${fallback:-ok}"', 'print "$(tool)"'):
            statement = "alias ll='" + body + "'"
            self.assertEqual(base.typed_declaration(statement)[0]['statement'], statement)
            self.assertIsNone(base.declaration(statement, extended=True))
            snapshot = state.assemble(*self.fixture(alias_value=body))
            self.assertEqual(state.content(state.decode(*state.encode(snapshot)), snapshot._value['items'][0]),
                             statement.encode())
        for statement in ('alias ll="$(tool)"', 'alias ll="`tool`"', 'alias ll="$HOME/bin/task"',
                          "alias ll='ok'; print outside", "alias ll='ok' > target",
                          "alias ll='one'\nprint two", "alias ll='echo --password=value'", "alias -g ll='ok'"):
            self.assertIsNone(base.typed_declaration(statement))
        # Recompute the manifest's content digest after changing the literal
        # envelope. A matching hash cannot qualify a load-time expansion.
        snapshot = state.assemble(*self.fixture(alias_value='print $VAR'))
        raw, files = state.encode(snapshot)
        manifest = json.loads(raw[len(state.MAGIC):])
        content = b'alias ll="print $VAR"'
        files[state.DEFINITIONS] = files[state.DEFINITIONS].replace(b"alias ll='print $VAR'", content)
        next(ref for ref in manifest['content_refs'] if ref['member'] == state.DEFINITIONS and ref['offset'] == 0)['sha256'] = state.digest(content)
        with self.assertRaisesRegex(state.Invalid, 'content_invalid'):
            state.decode(self.wire(manifest), files)
        with self.assertRaises(state.Invalid):
            state.assemble(*self.fixture(alias_value='true && source "$HOME/Scripts/task.sh"'))

    def test_shell_scope_projects_independent_observation_evidence(self):
        for coverage, scope_reason in [('information', 'activation_unknown'), ('partial', 'source_prerequisite')]:
            for command in ('inspect', 'compare'):
                with self.subTest(coverage=coverage, command=command), patch.object(functions, 'load'), \
                        patch.object(functions, 'plan') as plan, patch.object(functions.sys, 'argv', ['functions', command, 'fixture']), \
                        patch('builtins.print') as output:
                    plan.return_value.report_rows.return_value = [({'id': 'item'}, 'unverified', 'tool_observation_prerequisite')]
                    plan.return_value.coverage = coverage
                    self.assertEqual(functions.main(), 0)
                    plan.return_value.report_rows.assert_called_once_with(compare=command == 'compare')
                    output.assert_any_call('item', 'unverified', 'tool_observation_prerequisite', sep='\t')
                    output.assert_called_with('scope', coverage, scope_reason, sep='\t')

    def load(self, source, order=0, parent=None, context='interactive', site=None):
        row = dict(source=source['id'], parent=parent, order=order, context=context,
                   entry='source' if parent else 'manual', condition='unconditional', site=site)
        return dict(row, id=state.load_identity(row))

    def function(self, key, raw, source, loads, start=0):
        end = start + len(raw)
        return dict(id=state.identity('function', key), kind='function', key=key,
                    source=source['id'], loads=[r['id'] for r in loads],
                    details=dict(span=[start, end], body=[start + raw.index(b'{'), end],
                                 name=[start, start + len(key)], parser_profile='zsh-default-1'))

    def fixture(self, body=b'll; helper; print "private-fixture";', alias_key='ll', alias_value='run'):
        alias = ("alias " + alias_key + "='" + alias_value + "'").encode()
        main = b'run() { ' + body + b' }'
        helper = b'helper() { print "unselected-body"; }'
        raw = b'# \xc3\xa9\r\n' + alias + b'\r\n' + main + b'\r\n' + helper + b'\r\n'
        source = state.source_record('.zshrc', raw)
        loads = [self.load(source), self.load(source, 1, context='interactive-login')]
        items = [dict(id=state.identity('alias', alias_key), kind='alias', key=alias_key, source=source['id'],
                      loads=[r['id'] for r in loads], details=dict(mode='ordinary',
                      span=[raw.index(alias), raw.index(alias) + len(alias)])),
                 self.function('run', main, source, loads, raw.index(main)),
                 self.function('helper', helper, source, loads, raw.index(helper))]
        contents = dict(zip([r['id'] for r in items], [alias, main, helper]))
        script = b'#!/bin/sh\nprintf "file-only"\n'
        script_source = state.source_record('Scripts/task.sh', script, 'script')
        items.append(dict(id=state.identity('script', script_source['path']), kind='script',
                          key=script_source['path'], source=script_source['id'], loads=[],
                          details=dict(mode=0o600, managed=False, consent='file-transfer',
                                       quarantine=state.legacy().quarantine_record(b'0083;12345678;Fixture;'))))
        contents[items[-1]['id']] = script
        dependencies = []
        for owner, target, relation, phase in ((items[0], items[1], 'calls', 'invocation'),
                                             (items[1], items[2], 'calls', 'invocation'),
                                             (items[1], items[3], 'executes', 'invocation'),
                                             (items[2], items[1], 'calls', 'invocation')):
            dependencies.append(dict(owner=owner['id'], target={k: target[k] for k in ('id', 'kind', 'key')},
                                     relation=relation, phase=phase, evidence='unresolved', site=None))
        if alias_key == 'll' and b'll;' in body:
            site = raw.index(b'll;', raw.index(main))
            dependencies.append(dict(owner=items[1]['id'], target={k: items[0][k] for k in ('id', 'kind', 'key')},
                                     relation='expands', phase='parse', evidence='static-reference', site=[site, site + 2]))
        return [source, script_source], loads, items, dependencies, contents

    def value(self):
        raw, payloads = state.encode(state.assemble(*self.fixture()))
        return json.loads(raw[len(state.MAGIC):]), payloads

    def wire(self, value):
        return state.MAGIC + json.dumps(value, separators=(',', ':')).encode()

    def reject(self, edit, code=None):
        value, payloads = self.value()
        edit(value, payloads)
        with self.assertRaises(state.Invalid) as caught:
            state.decode(self.wire(value), payloads)
        if code:
            self.assertEqual(str(caught.exception), 'shell_state_' + code)

    def test_typed_identities_roundtrip_and_content_changes(self):
        args = self.fixture()
        snapshot = state.assemble(*args)
        encoded = state.encode(snapshot)
        self.assertEqual(state.encode(state.decode(*encoded)), encoded)
        reordered = [list(reversed(rows)) for rows in args[:4]] + [args[4]]
        self.assertEqual(state.encode(state.assemble(*reordered)), encoded)
        before = json.loads(encoded[0][len(state.MAGIC):])
        after = json.loads(state.encode(state.assemble(*self.fixture(b':;')))[0][len(state.MAGIC):])
        self.assertEqual([r['id'] for r in before['items']], [r['id'] for r in after['items']])
        self.assertEqual([r['id'] for r in before['sources']], [r['id'] for r in after['sources']])
        self.assertNotEqual(before['content_refs'], after['content_refs'])
        self.assertEqual(state.identity('alias', 'll'), state.legacy().base.identity('ll'))
        self.assertEqual(state.identity('script', 'Scripts/task.sh'), state.legacy().file_identity('Scripts/task.sh'))
        self.assertNotEqual(state.identity('alias', 'run'), state.identity('function', 'run'))
        extended = self.fixture(alias_key='go.here', alias_value='cd $HOME/Projects')
        self.assertEqual(state.identity('alias', 'go.here'), state.legacy().base.identity('go.here'))
        state.assemble(*extended)

    def test_selection_never_adds_dependency_items_or_payloads(self):
        snapshot = state.assemble(*self.fixture())
        chosen = [state.identity('function', 'run'), state.identity('alias', 'll')]
        raw, files = state.encode(state.select(snapshot, chosen))
        value = json.loads(raw[len(state.MAGIC):])
        self.assertEqual([r['id'] for r in value['items']], sorted(chosen))
        self.assertEqual(value['required_contracts'], {'alias': 1, 'function': 1, 'script': 1})
        self.assertEqual(set(files), {state.DEFINITIONS})
        self.assertNotIn(b'unselected-body', files[state.DEFINITIONS])
        self.assertNotIn(b'file-only', files[state.DEFINITIONS])
        self.assertEqual(len(value['sources']), 1)
        self.assertEqual(len(value['loads']), 2)  # Repeated source, distinct contexts.
        self.assertIn(state.identity('function', 'helper'), [r['target']['id'] for r in value['dependencies']])
        self.assertEqual(state.encode(state.select(snapshot, list(reversed(chosen)))), (raw, files))
        self.assertEqual(state.encode(state.select(state.select(snapshot, chosen), chosen)), (raw, files))
        empty = state.encode(state.select(snapshot, []))
        self.assertEqual(empty, state.encode(state.assemble([], [], [], [], {})))
        for ids in ([chosen[0], chosen[0]], ['unknown'], [True], None):
            with self.subTest(ids=ids), self.assertRaises(state.Invalid):
                state.select(snapshot, ids)

    def test_function_spans_bytes_and_integrity(self):
        value, files = self.value()
        item = next(r for r in value['items'] if r['key'] == 'run')
        ref = next(r for r in value['content_refs'] if r['id'] == item['content'])
        expected = self.fixture()[4][item['id']]
        self.assertEqual(files[ref['member']][ref['offset']:ref['offset'] + ref['length']], expected)
        self.assertEqual(ref['sha256'], hashlib.sha256(expected).hexdigest())
        for field, bad in [('offset', -1), ('offset', True), ('length', 0), ('sha256', '0' * 64),
                           ('member', '../private'), ('member', 'generated/shell/unknown.data')]:
            with self.subTest(field=field, bad=bad):
                self.reject(lambda v, p: v['content_refs'][0].update({field: bad}))
        self.reject(lambda v, p: p.update({state.DEFINITIONS: p[state.DEFINITIONS] + b'private-tail'}))
        self.reject(lambda v, p: p.update({'unexpected': b'private-unselected'}))
        for field, bad in [('span', [0, 1]), ('span', [True, 4]), ('body', [0, 99999]),
                           ('name', [0, 2]), ('parser_profile', 'unknown')]:
            with self.subTest(field=field):
                self.reject(lambda v, p: next(r for r in v['items'] if r['kind'] == 'function')['details'].update({field: bad}))

    def test_schema_profiles_contracts_duplicates_and_order(self):
        for field, bad in [('schema', True), ('schema', 2), ('semantic_profile', 'future'),
                           ('resource_profile', 'future'), ('required_contracts', {'function': 2}),
                           ('required_contracts', {'variable': 1}), ('qualified', True)]:
            with self.subTest(field=field):
                self.reject(lambda v, p: v.update({field: bad}))
        for field in ('items', 'sources', 'content_refs', 'dependencies', 'loads'):
            with self.subTest(field=field):
                self.reject(lambda v, p: v[field].append(copy.deepcopy(v[field][0])))
                self.reject(lambda v, p: v[field].reverse())
        self.reject(lambda v, p: v['items'][0].update(kind='variable'), 'unsupported_contract')
        self.reject(lambda v, p: v['items'][0].update(id='private-id'), 'identity_invalid')
        self.reject(lambda v, p: v['items'][0]['loads'].reverse())
        value, files = self.value(); raw = self.wire(value)
        for invalid in (raw.replace(b'"schema":1', b'"schema":1,"schema":1'),
                        raw.replace(b'"schema":1', b'"schema":NaN'),
                        raw.replace(b'"schema":1', b'"schema":1.0'),
                        raw.replace(b'"schema":1', b'"schema":' + b'9' * 100),
                        raw.replace(b'"mode":384', b'"mode":384,"mode":384'),
                        raw + b'{}', b'\xff', state.MAGIC + b'"\\ud800"'):
            with self.subTest(raw=invalid[:20]), self.assertRaises(state.Invalid):
                state.decode(invalid, files)

    def test_source_load_dependency_references_and_phases(self):
        self.reject(lambda v, p: v['items'][0].update(source='unknown'))
        self.reject(lambda v, p: v['items'][0].update(loads=['unknown']))
        self.reject(lambda v, p: v['loads'][0].update(parent=v['loads'][-1]['id']))
        self.reject(lambda v, p: v['loads'][0].update(context='unknown'))
        self.reject(lambda v, p: v['dependencies'][0].update(owner='unknown'))
        self.reject(lambda v, p: v['dependencies'][0].update(evidence='qualified'))
        self.reject(lambda v, p: v['dependencies'][0].update(phase='restore'))
        self.reject(lambda v, p: v['dependencies'][0].update(phase='parse'))
        self.reject(lambda v, p: v['dependencies'][0].update(evidence='static-reference', site=None))
        self.reject(lambda v, p: v['dependencies'][0].update(site=[0, 99999]))
        self.reject(lambda v, p: v['dependencies'][0]['target'].update(id='unknown'))
        self.reject(lambda v, p: v['sources'].append(state.source_record('Unused', b':;')))

    def test_load_ancestry_is_retained_without_unselected_content(self):
        raw = b'run() { :; }'
        source = state.source_record('.config/functions.zsh', raw)
        root = state.source_record('.zshrc', b'source ~/.config/functions.zsh\n')
        first = self.load(root)
        child = self.load(source, 1, first['id'], site=[0, root['size'] - 1])
        item = self.function('run', raw, source, [child])
        result = state.select(state.assemble([root, source], [first, child], [item], [], {item['id']: raw}), [item['id']])
        encoded, files = state.encode(result); value = json.loads(encoded[len(state.MAGIC):])
        self.assertEqual(len(value['sources']), 2)
        self.assertEqual(value['loads'], [first, child])
        self.assertEqual(files, {state.DEFINITIONS: raw})
        self.assertNotIn(b'source ~/', b''.join(files.values()))

    def test_script_v5_bytes_mode_quarantine_and_consent_are_preserved(self):
        snapshot = state.assemble(*self.fixture())
        selected = state.identity('script', 'Scripts/task.sh')
        raw, files = state.encode(state.select(snapshot, [selected]))
        value = json.loads(raw[len(state.MAGIC):]); item = value['items'][0]
        self.assertEqual(item['details']['mode'], 0o600)
        self.assertEqual(state.legacy().quarantine_bytes(item['details']['quarantine']), b'0083;12345678;Fixture;')
        self.assertEqual(files, state.legacy().contents(dict(version=5, scripts=[
            dict(path='Scripts/task.sh', text=self.fixture()[4][selected].decode(),
                 sha256=hashlib.sha256(self.fixture()[4][selected]).hexdigest(), mode=0o600, managed=False)])))
        for field, bad in [('mode', True), ('mode', 0o777), ('consent', 'restore'),
                           ('consent', None), ('managed', 1), ('quarantine', {'sha256': '0' * 64})]:
            with self.subTest(field=field):
                self.reject(lambda v, p: next(r for r in v['items'] if r['kind'] == 'script')['details'].update({field: bad}))

    def test_script_v5_selected_source_aliases_are_rejected(self):
        for command in ('source', '.'):
            with self.subTest(command=command):
                args = self.fixture(alias_value=command + ' $HOME/Scripts/task.sh')
                with self.assertRaisesRegex(state.Invalid, '^shell_state_content_invalid$'):
                    state.assemble(*args)
                # Forge an otherwise valid persisted snapshot, including the
                # content hash, so rejection must come from selected context.
                valid = state.assemble(*self.fixture(alias_value=command + ' $HOME/Scripts/safe.sh'))
                raw, files = state.encode(valid)
                value = json.loads(raw[len(state.MAGIC):])
                alias = next(row for row in value['items'] if row['kind'] == 'alias')
                ref = next(row for row in value['content_refs'] if row['id'] == alias['content'])
                files[state.DEFINITIONS] = files[state.DEFINITIONS].replace(b'Scripts/safe.sh', b'Scripts/task.sh')
                ref['sha256'] = hashlib.sha256(args[4][alias['id']]).hexdigest()
                next(row for row in value['sources'] if row['id'] == alias['source'])['sha256'] = args[0][0]['sha256']
                with self.assertRaisesRegex(state.Invalid, '^shell_state_content_invalid$'):
                    state.decode(self.wire(value), files)
                malformed = state.ShellState(value, files)
                with self.assertRaisesRegex(state.Invalid, '^shell_state_content_invalid$'):
                    state.encode(malformed)
                with self.assertRaisesRegex(state.Invalid, '^shell_state_content_invalid$'):
                    state.select(malformed, [alias['id'], state.identity('script', 'Scripts/task.sh')])

    def test_script_v5_execution_alias_and_independent_selection(self):
        script_id = state.identity('script', 'Scripts/task.sh')
        alias_id = state.identity('alias', 'll')
        for command in ('$HOME/Scripts/task.sh', 'source $HOME/Scripts/safe.sh', '. $HOME/Scripts/safe.sh'):
            with self.subTest(command=command):
                snapshot = state.assemble(*self.fixture(alias_value=command))
                combined = state.encode(state.select(snapshot, [alias_id, script_id]))
                self.assertEqual(state.encode(state.decode(*combined)), combined)
                raw, files = state.encode(state.select(snapshot, [script_id]))
                value = json.loads(raw[len(state.MAGIC):])
                self.assertEqual([row['id'] for row in value['items']], [script_id])
                self.assertEqual(len(value['sources']), 1)
                self.assertEqual(value['loads'], [])
                self.assertEqual(list(files.values()), [self.fixture()[4][script_id]])
                independent = (raw, files)
        # An omitted alias may remain in private source provenance or as a
        # dependency target. Neither makes it a selected declaration.
        sources, loads, items, dependencies, contents = self.fixture(alias_value='source $HOME/Scripts/task.sh')
        items = [row for row in items if row['id'] != alias_id]
        dependencies = [row for row in dependencies if row['owner'] != alias_id]
        del contents[alias_id]
        snapshot = state.assemble(sources, loads, items, dependencies, contents)
        self.assertEqual(state.encode(state.select(snapshot, [script_id])), independent)

    def test_manifest_and_json_allocation_boundaries(self):
        raw, files = state.encode(state.assemble([], [], [], [], {}))
        padded = raw + b' ' * (state.MAX_MANIFEST - len(raw))
        self.assertEqual(state.encode(state.decode(padded, files)), (raw, files))
        for bad in (padded + b' ', state.MAGIC + b'[' * 17 + b'0' + b']' * 17):
            with self.assertRaisesRegex(state.Invalid, 'resource_limit'):
                state.decode(bad, {})
        value, files = self.value()
        for field, limit in [('sources', state.MAX_SOURCES + state.legacy().MAX_FILES), ('loads', state.MAX_LOADS),
                             ('items', state.MAX_DECLARATIONS + state.legacy().MAX_FILES),
                             ('content_refs', state.MAX_DECLARATIONS + state.legacy().MAX_FILES),
                             ('dependencies', state.MAX_DEPENDENCIES)]:
            candidate = copy.deepcopy(value); candidate[field] = [{}] * (limit + 1)
            with self.subTest(field=field), self.assertRaisesRegex(state.Invalid, 'resource_limit'):
                state.decode(self.wire(candidate), files)
        cycle = []; cycle.append(cycle)
        with self.assertRaisesRegex(state.Invalid, 'resource_limit'):
            state.assemble(cycle, [], [], [], {})
        # Python callers cannot amplify individually bounded strings into an
        # oversized allocation before encode reaches its manifest-size check.
        with self.assertRaisesRegex(state.Invalid, 'resource_limit'):
            state.encode(state.ShellState({'unused': ['x' * 1024] * 2048}, {}))

    def test_source_definition_and_aggregate_byte_limits(self):
        for size in (state.MAX_DEFINITION, state.MAX_DEFINITION + 1):
            raw = b'f() { #' + b'x' * (size - len(b'f() { #\n}')) + b'\n}'
            source = state.source_record('.zshrc', raw); load = self.load(source)
            item = self.function('f', raw, source, [load])
            if size == state.MAX_DEFINITION:
                state.assemble([source], [load], [item], [], {item['id']: raw})
            else:
                with self.assertRaisesRegex(state.Invalid, 'resource_limit'):
                    state.assemble([source], [load], [item], [], {item['id']: raw})
        state.source_record('.zshrc', b' ' * state.MAX_SOURCE)
        with self.assertRaisesRegex(state.Invalid, 'resource_limit'):
            state.source_record('.zshrc', b' ' * (state.MAX_SOURCE + 1))
        sources, loads, items, contents = [], [], [], {}
        for i in range(32):
            key = 'f%d' % i; prefix = (key + '() { #').encode()
            raw = prefix + b'x' * (state.MAX_DEFINITION - len(prefix) - 2) + b'\n}'
            source = state.source_record('parts/%d.zsh' % i, raw); load = self.load(source, i)
            item = self.function(key, raw, source, [load])
            sources.append(source); loads.append(load); items.append(item); contents[item['id']] = raw
        result = state.assemble(sources, loads, items, [], contents)
        self.assertEqual(len(state.encode(result)[1][state.DEFINITIONS]), state.MAX_DEFINITION_TOTAL)
        sources[0]['size'] += 1
        with self.assertRaisesRegex(state.Invalid, 'resource_limit'):
            state.assemble(sources, loads, items, [], contents)

    def test_128_scripts_do_not_consume_the_zsh_source_budget(self):
        raw = b'f() { :; }'; source = state.source_record('.zshrc', raw); load = self.load(source)
        item = self.function('f', raw, source, [load])
        sources, items, contents = [source], [item], {item['id']: raw}
        for i in range(129):
            key = 'Scripts/task-%d.sh' % i; data = b'#!/bin/sh\n# inert fixture\n'
            record = state.source_record(key, data, 'script')
            sources.append(record)
            item = dict(id=state.identity('script', key), kind='script', key=key,
                        source=record['id'], loads=[], details=dict(mode=0o600, managed=False,
                                                                  consent='file-transfer', quarantine=None))
            items.append(item); contents[item['id']] = data
            if i == 127:
                encoded, files = state.encode(state.assemble(sources, [load], items, [], contents))
                self.assertEqual(len(files), 129)  # 128 script members plus definitions.
                self.assertEqual(len(json.loads(encoded[len(state.MAGIC):])['items']), 129)
        with self.assertRaisesRegex(state.Invalid, 'resource_limit'):
            state.assemble(sources, [load], items, [], contents)

    def test_declaration_source_load_counts_and_depth(self):
        for count in (512, 513):
            definitions = [('f%d' % i, ('f%d() { :; }' % i).encode()) for i in range(count)]
            raw = b'\n'.join(content for _, content in definitions)
            source = state.source_record('.zshrc', raw); load = self.load(source)
            items = [self.function(key, content, source, [load], raw.index(content)) for key, content in definitions]
            contents = {item['id']: content for item, (_, content) in zip(items, definitions)}
            if count == 512:
                state.assemble([source], [load], items, [], contents)
            else:
                with self.assertRaisesRegex(state.Invalid, 'resource_limit'):
                    state.assemble([source], [load], items, [], contents)
        sources, loads, items, contents = [], [], [], {}
        for i in range(129):
            key = 'f%d' % i; raw = (key + '() { :; }').encode()
            source = state.source_record('parts/%d.zsh' % i, raw); load = self.load(source, i)
            item = self.function(key, raw, source, [load])
            sources.append(source); loads.append(load); items.append(item); contents[item['id']] = raw
            if i == 127:
                state.assemble(sources, loads, items, [], contents)
        with self.assertRaisesRegex(state.Invalid, 'resource_limit'):
            state.assemble(sources, loads, items, [], contents)
        raw = b'f() { :; }'; source = state.source_record('.zshrc', raw)
        loads = [self.load(source, i) for i in range(512)]
        item = self.function('f', raw, source, loads)
        state.assemble([source], loads, [item], [], {item['id']: raw})
        loads.append(self.load(source, 512))
        with self.assertRaisesRegex(state.Invalid, 'resource_limit'):
            state.assemble([source], loads, [item], [], {item['id']: raw})
        loads = [self.load(source)]
        for i in range(1, 17):
            loads.append(self.load(source, i, loads[-1]['id'], site=[0, 1]))
            if len(loads) == 16:
                item = self.function('f', raw, source, [loads[-1]])
                state.assemble([source], loads, [item], [], {item['id']: raw})
        item = self.function('f', raw, source, [loads[-1]])
        with self.assertRaisesRegex(state.Invalid, 'resource_limit'):
            state.assemble([source], loads, [item], [], {item['id']: raw})

    def test_malformed_field_types_have_only_fixed_errors(self):
        value, files = self.value()
        locations = [(key,) for key in value]
        for group in ('items', 'sources', 'loads', 'dependencies', 'content_refs'):
            locations += [(group, 0, key) for key in value[group][0]]
        for location in locations:
            for bad in (None, [], {}, True, 1, 'private-fixture'):
                candidate = copy.deepcopy(value); parent = candidate
                for key in location[:-1]:
                    parent = parent[key]
                if parent[location[-1]] == bad and type(parent[location[-1]]) is type(bad):
                    continue
                parent[location[-1]] = bad
                with self.subTest(location=location, kind=type(bad).__name__):
                    try:
                        state.decode(self.wire(candidate), files)
                    except state.Invalid as error:
                        self.assertIn(str(error), {'shell_state_' + code for code in state.Invalid.CODES})
                    else:
                        # No observed dependency is valid data, not proof of
                        # independence. B1 never grants Restore eligibility.
                        self.assertEqual((location, bad), (('dependencies',), []))

    def test_nested_units_and_conflicting_source_roles_are_ambiguous(self):
        raw = b'outer() { inner() { :; } }'
        source = state.source_record('.zshrc', raw); load = self.load(source)
        inner = b'inner() { :; }'
        items = [self.function('outer', raw, source, [load]),
                 self.function('inner', inner, source, [load], raw.index(inner))]
        with self.assertRaisesRegex(state.Invalid, 'ambiguous_record'):
            state.assemble([source], [load], items, [], dict(zip([r['id'] for r in items], [raw, inner])))
        args = self.fixture()
        args[0].append(state.source_record('.ZSHRC', b'f() { :; }'))
        with self.assertRaisesRegex(state.Invalid, 'ambiguous_record'):
            state.assemble(*args)

    def test_private_state_and_errors_never_emit_source_or_paths(self):
        with tempfile.TemporaryDirectory(prefix='shell-state-privacy-') as directory:
            tripwire = Path(directory) / 'executed'
            args = self.fixture(('touch ' + str(tripwire)).encode())
            snapshot = state.assemble(*args)
            self.assertEqual(repr(snapshot), '<ShellState private>')
            self.assertFalse(tripwire.exists())
            raw, files = state.encode(snapshot)
            self.assertNotIn(b'touch ', raw)  # Code is in private content members only.
            for malformed in (b'{private-fixture', raw.replace(b'"schema":1', b'"schema":"private-fixture"')):
                with self.assertRaises(state.Invalid) as caught:
                    state.decode(malformed, files)
                self.assertNotIn('private-fixture', repr(caught.exception))
                self.assertNotIn(directory, repr(caught.exception))
            self.assertFalse(tripwire.exists())

    def test_parser_response_binding_and_rejection_without_launch(self):
        source = b'f() { :; }'
        value = dict(schema=1, profile='zsh-default-1', status='ok', code='ok', bytes=len(source),
                     sha256=hashlib.sha256(source).hexdigest(), nodes=24, syntax_depth=2, allocation_peak=18126,
                     definitions=[dict(span=[0, 10], body=[4, 10], names=[[0, 1]], parent=-1, depth=6)])
        response = json.dumps(value).encode()
        self.assertEqual(state.function_evidence(source, response, 0, 0)[:2], ('f', source))
        empty = dict(value, bytes=0, sha256=hashlib.sha256(b'').hexdigest(), definitions=[], nodes=1)
        self.assertEqual(state.parser_response(b'', json.dumps(empty).encode(), 0), empty)
        with self.assertRaises(state.Invalid):
            state.parser_response(b'', json.dumps(dict(empty, nodes=0)).encode(), 0)
        for field, allowed in (('syntax_depth', (0, 32)), ('allocation_peak', (1, 128 * 1024 * 1024))):
            for boundary in allowed:
                with self.subTest(field=field, boundary=boundary):
                    changed = dict(value, **{field: boundary})
                    self.assertEqual(state.function_evidence(source, json.dumps(changed).encode(), 0, 0)[:2], ('f', source))
        for field, rejected in (('syntax_depth', (-1, 33, 256)), ('allocation_peak', (0, -1, 128 * 1024 * 1024 + 1))):
            for bad in (*rejected, True, False, None, '32', [], {}, 1.5):
                with self.subTest(field=field, bad=bad), self.assertRaises(state.Invalid):
                    state.function_evidence(source, json.dumps(dict(value, **{field: bad})).encode(), 0, 0)
        # AST depth is a separate counter with a 256 limit, not syntax nesting.
        changed = copy.deepcopy(value); changed['definitions'][0]['depth'] = 256
        self.assertEqual(state.function_evidence(source, json.dumps(changed).encode(), 0, 0)[:2], ('f', source))
        for bad in (257, True):
            changed['definitions'][0]['depth'] = bad
            with self.assertRaises(state.Invalid):
                state.function_evidence(source, json.dumps(changed).encode(), 0, 0)
        for changed in (dict(value, sha256='0' * 64), dict(value, bytes=True), dict(value, nodes=0), dict(value, profile='bash'),
                        dict(value, status='error'), dict(value, extra='private-fixture')):
            with self.subTest(changed=list(changed)), self.assertRaises(state.Invalid):
                state.function_evidence(source, json.dumps(changed).encode(), 0, 0)
        for code in (2, -9, True):
            with self.assertRaises(state.Invalid):
                state.function_evidence(source, response, code, 0)
        for response in (b'', b'{}', response + b'{}', b'x' * (128 * 1024)):
            with self.assertRaises(state.Invalid):
                state.function_evidence(source, response, 0, 0)


class ShellParser(unittest.TestCase):
    def isolate_starship_startup(self):
        inherited = patch.dict(os.environ)
        inherited.start()
        self.addCleanup(inherited.stop)
        os.environ['PATH'] = '/usr/bin:/bin:/usr/sbin:/sbin'
        for key in list(os.environ):
            if key in ('ZDOTDIR', 'FPATH', 'STARSHIP_CONFIG') or key.startswith(('DYLD_', 'LD_')):
                del os.environ[key]

    def integration_runtime(self, name):
        self.isolate_starship_startup()
        args = '--zsh' if name == 'fzf' else 'init zsh'
        home = self.observation_home()
        try:
            local = functions.providers.executable(dict(variant=name + ' ' + args), {}, str(home)).split()[0]
        except functions.providers.Unqualified as exc:
            if str(exc) != 'tool_missing_prerequisite':
                raise
            self.skipTest(name + ' formula unavailable for isolated runtime qualification')
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        runtime_path = str(Path(local).parent) + ':/usr/bin:/bin:/usr/sbin:/sbin'
        env = dict(HOME=str(home), ZDOTDIR=str(home), XDG_DATA_HOME=str(home / 'data'),
                   XDG_CACHE_HOME=str(home / 'cache'), PATH='/usr/bin:/bin', TERM='xterm-256color')
        path_source = f'export PATH="{runtime_path}"\n'.encode()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        with patch.dict(os.environ, env, clear=True):
            raw = state.environment.integration_activation(name + ' ' + args).encode() + b'\n'
            startup_env = self.source_file(home, '.zshenv', path_source)
            rc = self.source_file(home, '.zshrc', raw)
            def observe():
                return functions.observe.observe(str(home), helper, aliases=True, independent=True,
                    environment=True, settings=True, completion=True, integrations=True, starship=True)
            observed = observe()
            self.assertIn((0, len(raw)-1), observed._files['.zshrc'].get('qualified_integrations', ()))
            saved = functions.state.select(observed.snapshot, [r['id'] for r in observed.snapshot._value['items'] if r['key'] == name])
            rc.unlink()
            plan = functions.plan(saved, str(home), helper=helper)
            self.assertEqual([status for _, status, _ in plan.rows], ['missing'])
            functions.publish(saved, str(home), helper=helper, expected=plan.evidence, activation_approvals=[plan.rows[0][0]['id']])
            self.assertEqual(rc.read_bytes(), (state.environment.integration_activation(local + ' ' + args) + '\n').encode())
            recovered = rc.read_bytes()
            profile = self.source_file(home, '.zprofile', b'LOGIN_STAGE=profile\n')
            login_end = self.source_file(home, '.zlogin', b'LOGIN_STAGE+=:login\n')
            def runtime(check):
                for mode, stage in (('-di', 'unset'), ('-dil', 'profile:login')):
                    script = f'[[ ${{LOGIN_STAGE-unset}} == {stage} && ${{commands[{name}]}} == {local} ]] || exit 41\n' + check
                    run = subprocess.run(['/bin/zsh', mode, '-c', script], capture_output=True, env=env, cwd=home, timeout=10)
                    self.assertEqual(run.returncode, 0, (mode, check, run.stderr))
            if name == 'fzf':
                keys = [('^T', 'fzf-file-widget'), ('^R', 'fzf-history-widget'), (r'\ec', 'fzf-cd-widget')]
                for keymap, selector in [('emacs', '-e'), ('viins', '-v')]:
                    for disabled in (False, True):
                        switches = b''.join(('export ' + key + '=""\n').encode()
                                            for key in sorted(state.environment.FZF_WIDGET_SWITCHES)) if disabled else b''
                        rc.write_bytes(f'bindkey {selector}\n'.encode() + switches + recovered)
                        checks = []
                        for key, widget in keys:
                            comparison = '!=' if disabled else '=='
                            checks.append(f'[[ "$(bindkey -M {keymap} \'{key}\')" {comparison} *" {widget}" ]]')
                            checks.append(f'(( ${{+widgets[{widget}]}} == {int(not disabled)} ))')
                        runtime(' && '.join(checks))
            else:
                for hook in ('pwd', 'prompt', 'none'):
                    invocation = state.environment.integration_activation(f'{local} init zsh --cmd jump --hook {hook}')
                    rc.write_text("unchanged_command() { print kept; }\nautoload -Uz compinit\ncompinit -D\n" + invocation + '\n')
                    runtime('(( $+functions[jump] && $+functions[jumpi] )) && [[ $(unchanged_command) == kept ]] && '
                            f'(( ${{chpwd_functions[(Ie)__zoxide_hook]}} {"!=" if hook == "pwd" else "=="} 0 && '
                            f'${{precmd_functions[(Ie)__zoxide_hook]}} {"!=" if hook == "prompt" else "=="} 0 )) && '
                            '[[ ${_comps[jump]-} == __zoxide_z_complete ]]')
            profile.unlink()
            login_end.unlink()
            for bad in ([b"export FZF_DEFAULT_COMMAND='ls'", b'alias fzf=pwd', b'fzf-file-widget() { :; }']
                        if name == 'fzf' else [b'alias z=pwd', b'zi() { :; }', b'export _ZO_FZF_OPTS="--preview=ls"']):
                rc.write_bytes(bad + b'\n' + raw)
                self.assertFalse(observe()._files['.zshrc'].get('qualified_integrations'), bad)
            rc.write_bytes(raw + b'export PATH="/usr/bin:/bin"\n')
            self.assertFalse(observe()._files['.zshrc'].get('qualified_integrations'))
            if name == 'fzf':
                rc.write_bytes(raw + b'alias ji=pwd\n')
                alongside_alias = observe().snapshot
                select_ids = [r['id'] for r in alongside_alias._value['items'] if r['kind'] == 'path-operation' or r['key'] == 'fzf']
                selected = functions.state.select(alongside_alias, select_ids)
                self.assertEqual({r['key']: s for r, s, _ in functions.plan(selected, str(home), helper=helper).rows},
                                 {'PATH': 'matching', 'fzf': 'matching'})
                rc.write_bytes(raw)
                with patch.dict(os.environ, {'PATH': str(Path(local).parent)}):
                    self.assertTrue(observe()._files['.zshrc'].get('recovery_integrations'))
                startup_env.write_bytes(b'')
                profile.write_bytes(path_source)
                conditional = observe()._files['.zshrc']
                self.assertTrue(conditional.get('qualified_integrations'))
                self.assertFalse(conditional.get('recovery_integrations'))
                profile.unlink()
                with patch.dict(os.environ, {'PATH': runtime_path}):
                    self.assertFalse(observe()._files['.zshrc'].get('recovery_integrations'))
                startup_env.write_bytes(path_source)
                with patch.dict(os.environ, {'SHELL': str(home / 'unqualified-shell')}):
                    self.assertFalse(observe()._files['.zshrc'].get('qualified_integrations'))
                earlier = home / 'tools'
                earlier.mkdir()
                (home / 'bin').symlink_to('tools')
                rc.write_bytes(raw + b'export PATH="$HOME/bin:$PATH"\n')
                self.assertTrue(observe()._files['.zshrc'].get('qualified_integrations'))
                for expression, usable in [('export PATH="~/bin:$PATH"', False), ('export PATH=~/bin:$PATH', True),
                        ('export PATH="$HOME/bin:$PATH"', True), ('path=("~/bin" $path)', False),
                        ('path=(~/bin $path)', True), ('path=("$HOME/bin" $path)', True)]:
                    literal = subprocess.check_output(['/bin/zsh', '-dfc', expression + '; print -r -- "$path[1]"'],
                                                      env=env, cwd=home, text=True).strip()
                    self.assertEqual(literal, str(home / 'bin') if usable else '~/bin')
                    rc.write_bytes(expression.encode() + b'\n' + raw)
                    self.assertEqual(bool(observe()._files['.zshrc'].get('recovery_integrations')), usable, expression)
                rc.write_bytes(raw + b'export PATH="$HOME/bin:$PATH"\n')
                for command in ('dirname', 'mktemp'):
                    shadow = earlier / command
                    shadow.write_bytes(b'#!/bin/sh\nexit 99\n')
                    shadow.chmod(0o700)
                    self.assertFalse(observe()._files['.zshrc'].get('qualified_integrations'), command)
                    shadow.unlink()
                with patch.dict(os.environ, {'FZF_DEFAULT_OPTS_FILE': 'external'}):
                    self.assertFalse(observe()._files['.zshrc'].get('qualified_integrations'))
                self.source_file(home, 'interactive.zsh', raw)
                rc.write_bytes(b'source "$HOME/interactive.zsh"\n')
                self.assertTrue(observe()._files['interactive.zsh'].get('qualified_integrations'))
                self.source_file(home, '.zshenv', b'source "$HOME/interactive.zsh"\n')
                self.assertFalse(observe()._files['interactive.zsh'].get('qualified_integrations'))

    def test_historical_finder_variable(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        raw = b"export FZF_COMPLETION_TRIGGER='xx'\n"
        rc = self.source_file(home, '.zshrc', raw)
        flags = dict(environment=True, independent=True, aliases=True)
        saved = functions.observe.observe(str(home), helper, **flags).snapshot
        self.assertEqual(saved._value['schema'], 2)
        self.assertEqual([r['key'] for r in saved._value['items']], ['FZF_COMPLETION_TRIGGER'])
        self.assertFalse(functions.observe.observe(str(home), helper, integrations=True, **flags).snapshot._value['items'])
        self.assertEqual([s for _, s, _ in functions.plan(saved, str(home), helper=helper).rows], ['matching'])
        rc.unlink()
        plan = functions.plan(saved, str(home), helper=helper)
        self.assertEqual([s for _, s, _ in plan.rows], ['missing'])
        self.assertTrue(functions.publish(saved, str(home), helper=helper, expected=plan.evidence))
        self.assertEqual(rc.read_bytes(), raw)

    def test_fzf_isolated_runtime(self):
        self.integration_runtime('fzf')

    def test_zoxide_isolated_runtime(self):
        self.integration_runtime('zoxide')

    def test_ordinary_homebrew_interactive_path(self):
        home = self.observation_home()
        env = dict(HOME=str(home), ZDOTDIR=str(home), PATH='/usr/bin:/bin:/usr/sbin:/sbin',
                   SHELL='/bin/zsh', TERM='xterm-256color', XDG_DATA_HOME=str(home / 'data'),
                   XDG_CACHE_HOME=str(home / 'cache'), HISTFILE=str(home / 'history'))
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        providers = functions.providers
        with patch.dict(os.environ, env, clear=True):
            prefixes = [p for p in providers._prefixes({}) if (p / 'bin/brew').exists()]
            if len(prefixes) != 1:
                self.skipTest('Requires one installed Homebrew')
            prefix, = prefixes
            repo = prefix / 'Homebrew' if prefix == Path('/usr/local') else prefix
            files = [repo / 'bin/brew', repo / 'Library/Homebrew/brew.sh', repo / 'Library/Homebrew/cmd/shellenv.sh']
            release = tuple(hashlib.sha256(f.read_bytes()).hexdigest() for f in files)
            if release not in providers.BREW_RELEASES or release[-1] != providers.BREW_PARENT_SHELLENV:
                self.skipTest('Requires a reviewed parent-detecting shellenv')
            setup = f'eval "$({prefix}/bin/brew shellenv)"\n'.encode()
            intent = state.environment.classify(setup.decode().strip(), brew_environment=True)[2]
            if files[0] != prefix / 'bin/brew':
                with self.assertRaises(providers.Unqualified):
                    providers.starship_shellenv_bin(intent, {}, str(home), integrations=True)
                return
            facts = {}
            self.assertEqual(providers.starship_shellenv_bin(intent, facts, str(home), integrations=True), str(prefix / 'bin'))
            self.assertIn('/bin/ps', facts)
            run = subprocess.run
            def unavailable(argv, **kwargs):
                if argv[0] == '/bin/ps':
                    return subprocess.CompletedProcess(argv, 1, b'', b'')
                return run(argv, **kwargs)
            with patch.object(subprocess, 'run', side_effect=unavailable), self.assertRaises(providers.Unqualified):
                providers.starship_shellenv_bin(intent, {}, str(home), integrations=True)

            profile = self.source_file(home, '.zprofile', setup)
            rc = self.source_file(home, '.zshrc', b'')
            def observe():
                return functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True,
                    settings=True, completion=True, brew_environment=True, starship=True, integrations=True)
            def shell(mode, check):
                # With a non-Zsh fallback the login assertion also proves brew
                # actually detected its Zsh caller and emitted the fpath form.
                result = run(['/bin/zsh', mode, '-c', check], env=dict(env, SHELL='/bin/sh'), cwd=home,
                             capture_output=True, timeout=10)
                self.assertEqual(result.returncode, 0, (mode, result.stderr))
            for name, args in [('fzf', '--zsh'), ('zoxide', 'init zsh')]:
                with self.subTest(provider=name):
                    if not (prefix / 'bin' / name).exists():
                        self.skipTest('Requires installed ' + name)
                    local = providers.executable(dict(variant=f'{name} {args}'), {}, str(home)).split()[0]
                    declaration = (state.environment.integration_activation(f'{name} {args}') + '\n').encode()
                    profile.write_bytes(setup)
                    rc.write_bytes(declaration)
                    observed = observe()
                    self.assertTrue(observed._files['.zshrc'].get('qualified_integrations'))
                    self.assertFalse(observed._files['.zshrc'].get('recovery_integrations'))
                    resolved = f'[[ ${{commands[{name}]}} == {local} ]]'
                    # The child inherits PATH from its actual login parent. An
                    # independent non-login launch starts with system PATH only.
                    shell('-dil', f'[[ $path[1] == {prefix}/bin && $path[2] == {prefix}/sbin && '
                          f'$fpath[1] == {prefix}/share/zsh/site-functions ]] && {resolved} && /bin/zsh -di -c \'{resolved}\'')
                    shell('-di', f'(( ! $+commands[{name}] ))')
                    saved = functions.state.select(observed.snapshot, [r['id'] for r in observed.snapshot._value['items'] if r['key'] == name])
                    self.assertEqual(len(saved._value['items']), 1)
                    rc.write_bytes(b'')
                    with patch.dict(os.environ, PATH=str(prefix / 'bin') + ':' + env['PATH']):
                        blocked = functions.plan(saved, str(home), helper=helper)
                    self.assertEqual([status for _, status, _ in blocked.rows], ['unverified'])
                    self.assertFalse(blocked.writes)
                    # A second observed producer covers independently launched
                    # interactive shells. Recover just the missing initializer.
                    if name == 'fzf':
                        nested = f'export HOMEBREW_BREW_FILE="{prefix}/bin/brew"\nexport HOMEBREW_PATH="{prefix}/bin:{prefix}/sbin"\n'
                        rc.write_bytes(nested.encode() + setup + declaration)
                        self.assertFalse(observe()._files['.zshrc'].get('recovery_integrations'))
                    rc.write_bytes(setup + declaration)
                    observed = observe()
                    self.assertTrue(observed._files['.zshrc'].get('recovery_integrations'))
                    selected = functions.state.select(observed.snapshot, [r['id'] for r in observed.snapshot._value['items'] if r['key'] == name])
                    rc.write_bytes(setup)
                    plan = functions.plan(selected, str(home), helper=helper)
                    self.assertEqual([status for _, status, _ in plan.rows], ['missing'])
                    functions.publish(selected, str(home), helper=helper, expected=plan.evidence, activation_approvals=[plan.rows[0][0]['id']])
                    self.assertEqual(rc.read_bytes(), setup + (state.environment.integration_activation(f'{local} {args}') + '\n').encode())
                    self.assertEqual(profile.read_bytes(), setup)
                    active = '(( $+widgets[fzf-file-widget] ))' if name == 'fzf' else '(( $+functions[z] && ${chpwd_functions[(Ie)__zoxide_hook]} ))'
                    for mode in ('-di', '-dil'):
                        shell(mode, resolved + ' && ' + active)

    def test_starship_interactive_routes_and_xdg(self):
        self.isolate_starship_startup()
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        source = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        options = dict(aliases=True, independent=True, environment=True, settings=True, completion=True, starship=True)
        raw = b'format = "$character"\n'
        custom = self.source_file(source, '.config/starship/work.toml', raw)
        ordinary = self.source_file(source, '.config/starship.toml', raw)
        init = b'eval "$(starship init zsh)"\n'
        path = b'export PATH="/opt/homebrew/bin:$PATH"\n'
        xdg = b'export XDG_CONFIG_HOME="$HOME/.config"\n'
        binding = b'export STARSHIP_CONFIG="$XDG_CONFIG_HOME/starship/work.toml"\n'
        self.source_file(source, '.zprofile', path)
        rc = self.source_file(source, '.zshrc', xdg + binding + init)
        def observed():
            return functions.observe.observe(str(source), helper, **options)
        def lookup(observation):
            row, = [r for r in observation.snapshot._value['items'] if r['key'] == 'Starship']
            return functions.state.starship.startup_config(observation._files, '.zshrc', row['details']['span'][0],
                str(source), bounded=functions.observe._bounded_operations, control_parameter=state.environment.control_parameter,
                executable='/opt/homebrew/bin/starship', bare=True)
        self.assertEqual(lookup(observed()), '.config/starship/work.toml')
        (source / '.zprofile').write_bytes(b'')
        with self.assertRaisesRegex(ValueError, 'tool_observation_prerequisite'):
            lookup(observed())
        (source / '.zprofile').write_bytes(path)
        rc.write_bytes(path + xdg + binding + init)
        self.assertEqual(lookup(observed()), '.config/starship/work.toml')
        rc.write_bytes(path + xdg + init)
        self.assertEqual(lookup(observed()), '.config/starship.toml')
        for bad in (b'[custom.bad]\ncommand = "date"\n', b'format = "$character"\n# secret: hidden\n'):
            ordinary.write_bytes(bad)
            self.assertFalse(any(r['id'].startswith('shell-starship-') for r in observed().snapshot._value['items']))
        ordinary.write_bytes(raw)
        for ambiguous in (path + xdg + init + binding, path + init + init, path + init + b'source "$HOME/extra"\n',
                          path + b'alias eval=echo\n' + init):
            rc.write_bytes(ambiguous)
            self.assertFalse(any(r['id'].startswith('shell-starship-') for r in observed().snapshot._value['items']))
        rc.write_bytes(b'eval "$(/opt/homebrew/bin/starship init zsh)"\n')
        def has_starship():
            return any(r['id'].startswith('shell-starship-') for r in observed().snapshot._value['items'])
        self.assertTrue(has_starship())
        for override in ({'FPATH': '/unqualified'}, {'ZDOTDIR': '/other'}, {'DYLD_LIBRARY_PATH': '/other'}):
            with self.subTest(override=list(override)), patch.dict(os.environ, override):
                self.assertFalse(has_starship())
        options['brew_environment'] = True
        for initializer in ('eval "$(/opt/homebrew/bin/brew shellenv)"',
                            state.environment.brew_environment_block('/unregistered')):
            (source / '.zprofile').write_text(initializer + '\n')
            self.assertFalse(has_starship())
        self.assertEqual(custom.read_bytes(), raw)
        # Source edges are traversed at their parser sites, including nested
        # fragments. Login supplies positive evidence while non-login inherits PATH.
        profile = source / '.zprofile'
        profile.write_bytes(path)
        leaf = self.source_file(source, 'parts/leaf.zsh', b'workdir() { :; }\n')
        self.source_file(source, 'parts/tail.zsh', b'source "$HOME/parts/leaf.zsh"\nalias localdir="pwd"\n')
        tail = b'source "$HOME/parts/tail.zsh"\nsetopt interactivecomments\n'
        rc.write_bytes(init + tail)
        self.assertEqual(lookup(observed()), '.config/starship.toml')
        self.source_file(source, 'parts/env.zsh', path)
        rc.write_bytes(b'source "$HOME/parts/env.zsh"\n' + init + tail)
        self.assertEqual(lookup(observed()), '.config/starship.toml')
        for conflict in (init, b'prompt_starship_precmd() { :; }\n', b'export STARSHIP_CONFIG="$HOME/.config/starship/x.toml"\n',
                         b'eval "$OTHER"\n'):
            leaf.write_bytes(conflict)
            self.assertFalse(has_starship())

    def test_starship_provider_transition_and_independent_selection(self):
        self.isolate_starship_startup()
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        source, target = self.observation_home(), self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        with tempfile.TemporaryDirectory(prefix='mb-star-', dir='/private/tmp') as directory:
            prefix = Path(directory)
            launcher = self.source_file(prefix, 'bin/brew', b'#!/bin/bash\nexit 99\n')
            launcher.chmod(0o700)
            (prefix / 'Cellar').mkdir()
            (prefix / 'Library/Homebrew').mkdir(parents=True)
            stamp = functions.providers._stamp
            def protected(path, evidence, **options):
                return path.lstat() if path == Path('/private/tmp') else stamp(path, evidence, **options)
            with patch.object(functions.providers, '_prefixes', return_value=[prefix]), patch.object(functions.providers, '_stamp', protected):
                config = '.config/starship.toml'
                raw = b'add_newline = false\n'
                self.source_file(source, config, raw)
                init = f'eval "$({prefix}/bin/starship init zsh)"\n'.encode()
                recovered = f'eval "$(PATH={prefix}/bin {prefix}/bin/starship init zsh)"\n'.encode()
                self.source_file(source, '.zshrc', init)
                def observe():
                    return functions.observe.observe(str(source), helper, aliases=True, independent=True,
                        environment=True, settings=True, completion=True, starship=True)
                saved = observe().snapshot
                rows = {r['kind']: r['id'] for r in saved._value['items']}
                self.assertEqual(set(rows), {'initializer', 'starship-config'})
                activation, file_id = rows['initializer'], rows['starship-config']
                def plan(value=saved, install=False):
                    return functions.plan(value, str(target), helper=helper, starship_package=install)
                self.assertEqual({r['id']: status for r, status, _ in plan().rows},
                                 {activation: 'unverified', file_id: 'missing'})
                preview = plan(install=True)
                self.assertTrue(preview.awaiting_install)
                self.assertEqual({status for _, status, _ in preview.rows}, {'missing'}, preview.rows)
                ledger = self.observation_home()
                self.source_file(ledger, 'item-identities.json', b'{"formula:starship":"formula:starship"}')
                failed = self.source_file(ledger, 'failed-items.json', b'["formula:starship"]')
                def restore(observation):
                    return functions.publish(saved, str(target), helper=helper, starship_package=True,
                        expected=observation.evidence, install_observation=observation.install_observation,
                        activation_approvals=[activation], item_state=ledger)
                with self.assertRaisesRegex(ValueError, 'tool_missing_prerequisite'):
                    restore(preview)
                # Model only Homebrew's allowed install transition. No package manager runs.
                binary = prefix / 'Cellar/starship/2/bin/starship'
                binary.parent.mkdir(parents=True)
                shutil.copyfile('/usr/bin/true', binary)
                binary.chmod(0o755)
                receipt = binary.parents[1] / 'INSTALL_RECEIPT.json'
                receipt.write_text(json.dumps(dict(source=dict(tap='foreign/tap'), poured_from_bottle=True, arch=platform.machine())))
                (prefix / 'bin/starship').symlink_to('../Cellar/starship/2/bin/starship')
                with self.assertRaisesRegex(ValueError, 'target_changed'):
                    restore(preview)
                self.assertFalse((target / '.zshrc').exists())
                receipt.write_text(receipt.read_text().replace('foreign/tap', 'homebrew/core'))
                self.assertEqual(plan(install=True).install_observation, preview.install_observation)
                self.assertFalse(plan(install=True).awaiting_install)
                with self.assertRaisesRegex(ValueError, 'tool_observation_prerequisite'):
                    restore(preview)
                self.assertFalse((target / '.zshrc').exists())
                failed.write_bytes(b'[]')
                # A matching install cannot authorize a different startup input.
                self.source_file(target, '.zshrc', b'# newer target\n')
                with self.assertRaisesRegex(ValueError, 'target_changed'):
                    restore(preview)
                self.assertFalse((target / config).exists())
                (target / '.zshrc').unlink()
                self.assertTrue(restore(preview))
                self.assertEqual((target / config).read_bytes(), raw)
                self.assertEqual((target / '.zshrc').read_bytes(), recovered)
                self.assertEqual({status for _, status, _ in plan().rows}, {'matching'})
                self.assertFalse(functions.publish(saved, str(target), expected=plan().evidence, helper=helper))
                bare_source = f'export PATH="{prefix}/bin:$PATH"\neval "$(starship init zsh)"\n'.encode()
                (source / '.zshrc').write_bytes(bare_source)
                original = observe().snapshot
                original_plan = functions.plan(original, str(source), helper=helper)
                self.assertEqual({status for _, status, _ in original_plan.rows}, {'matching'}, original_plan.rows)
                self.assertFalse(original_plan.writes)
                # Narrowing never implicitly creates config, declares initialization or installs a provider.
                init_only = functions.state.select(saved, [activation])
                file_only = functions.state.select(saved, [file_id])
                (target / config).unlink()
                self.assertEqual(plan(init_only).rows[0][1:], ('unverified', 'dependency_prerequisite'))
                self.assertTrue(functions.publish(file_only, str(target), helper=helper, expected=plan(file_only).evidence))
                script = dict(path='Scripts/independent', text='#!/bin/sh\nprintf fixture\n', mode=0o700, managed=False)
                script_file = self.source_file(target, script['path'], script['text'].encode())
                script_file.chmod(0o700)
                combined = functions.state.with_scripts(file_only, [script])
                (target / config).unlink()
                pending = plan(combined)
                self.assertEqual({r['kind']: status for r, status, _ in pending.rows},
                                 {'starship-config': 'missing', 'script': 'matching'})
                self.assertTrue(functions.publish(combined, str(target), helper=helper, expected=pending.evidence))
                self.assertFalse(functions.publish(combined, str(target), helper=helper, expected=plan(combined).evidence))
                (target / '.zshrc').write_bytes(init + init)
                self.assertFalse(plan().writes)
                self.assertNotEqual(next(status for r, status, _ in plan().rows if r['id'] == activation), 'matching')
                (target / config).unlink()
                (target / config).symlink_to(source / config)
                self.assertEqual(plan(file_only).rows[0][1], 'unverified')
                self.assertEqual((source / config).read_bytes(), raw)

                # Both the original absolute brew invocation and its canonical
                # declarative recovery establish lookup, subject to different proofs.
                for directory in ('share/zsh/site-functions', 'sbin', 'share/man', 'share/info'):
                    (prefix / directory).mkdir(parents=True, exist_ok=True)
                self.source_file(prefix, 'completions/zsh/_brew', b'#compdef brew\n')
                site = prefix / 'share/zsh/site-functions'
                (site / '_brew').symlink_to('../../../completions/zsh/_brew')
                dispatch = (b'if [[ ! -w "${HOMEBREW_TEMP}" ]]; then\n  HOMEBREW_TEMP="${HOMEBREW_DEFAULT_TEMP}"\nfi\n'
                            b'case "$1" in\n  shellenv)\n    source "${HOMEBREW_LIBRARY}/Homebrew/cmd/shellenv.sh"\n'
                            b'    shift\n    homebrew-shellenv "$1"\n    exit 0\n    ;;\nesac\n')
                dispatcher = self.source_file(prefix, 'Library/Homebrew/brew.sh', dispatch)
                os_helper = self.source_file(prefix, 'Library/Homebrew/utils/os.sh', b'# fixture platform defaults\n')
                shellenv = self.source_file(prefix, 'Library/Homebrew/cmd/shellenv.sh',
                                           b'echo \'export PATH="/fixture/bin:$PATH"\'\n'.replace(b'/fixture', str(prefix).encode()))
                release = tuple(hashlib.sha256(f.read_bytes()).hexdigest() for f in (launcher, dispatcher, shellenv))
                (source / config).unlink()
                bare = b'eval "$(starship init zsh)"\n'
                tail = b'source "$HOME/prompt-tail.zsh"\n'
                self.source_file(source, 'prompt-tail.zsh', b'workdir() { :; }\n')
                prepended = b'export PATH="$HOME/.local/bin:$PATH"\n'
                earlier = source / '.local/bin'
                earlier.mkdir(parents=True)
                rc = source / '.zshrc'
                def qualified():
                    return bool(observe()._files['.zshrc'].get('qualified_starship'))
                with patch.object(functions.providers, 'BREW_RELEASES', {release: ((), False)}):
                    for setup in (f'eval "$({launcher} shellenv zsh)"', state.environment.brew_environment_block(str(prefix))):
                        rc.write_text(setup + '\n')
                        with rc.open('ab') as stream:
                            stream.write(prepended + bare + tail)
                        self.assertTrue(qualified(), setup)
                        (earlier / 'starship').symlink_to('/absent')
                        self.assertFalse(qualified())
                        (earlier / 'starship').unlink()
                        blocker = self.source_file(site, 'ADD-ZSH-HOOK', b'return 0\n')
                        self.assertFalse(qualified())
                        blocker.unlink()
                    profile = self.source_file(source, '.zprofile', f'eval "$({launcher} shellenv zsh)"\n'.encode())
                    rc.write_bytes(bare + tail)
                    for inherited_path in ('/usr/bin:/bin', str(prefix / 'bin') + ':/usr/bin:/bin'):
                        with patch.dict(os.environ, PATH=inherited_path):
                            self.assertTrue(qualified())
                    foreign = self.source_file(earlier, 'starship', b'#!/bin/sh\nexit 99\n')
                    foreign.chmod(0o700)
                    with patch.dict(os.environ, PATH=f'{earlier}:{prefix}/bin:/usr/bin:/bin'):
                        self.assertFalse(qualified())
                    # A historical absolute invocation still lets the hook generator
                    # rediscover a foreign provider. The scoped publication does not.
                    with patch.dict(os.environ, PATH=f'{earlier}:{prefix}/bin:/usr/bin:/bin'):
                        rc.write_bytes(init + tail)
                        self.assertFalse(qualified())
                        rc.write_bytes(recovered + tail)
                        self.assertTrue(qualified())
                    for change in (b'hash starship=/other/bin/starship\n', b'alias starship=pwd\n',
                                   b'starship() { :; }\n', b'export PATH="/other/bin"\n'):
                        rc.write_bytes(change + bare + tail)
                        self.assertFalse(qualified())
                    surrounding = b'# prompt\n' + bare + b'# shortcuts\n' + tail + b'setopt interactivecomments\n'
                    rc.write_bytes(surrounding)
                    self.assertTrue(qualified())
                    selected = functions.state.select(observe().snapshot, [activation])
                    unchanged = functions.plan(selected, str(source), helper=helper)
                    self.assertEqual([status for _, status, _ in unchanged.report_rows(compare=True)], ['matching'])
                    self.assertFalse(unchanged.writes)
                    self.assertEqual(rc.read_bytes(), surrounding)
                    rebuild = self.observation_home()
                    self.source_file(rebuild, '.zprofile', profile.read_bytes())
                    self.source_file(rebuild, 'prompt-tail.zsh', (source / 'prompt-tail.zsh').read_bytes())
                    retained = self.source_file(rebuild, '.zshrc', surrounding.replace(bare, b''))
                    before = functions.plan(selected, str(rebuild), helper=helper)
                    self.assertEqual(before.rows[0][1:], ('missing', 'add'))
                    self.assertTrue(functions.publish(selected, str(rebuild), helper=helper, expected=before.evidence,
                                                      activation_approvals=[activation]))
                    self.assertEqual(retained.read_bytes(), surrounding.replace(bare, recovered))
                    self.assertFalse((rebuild / config).exists())
                    verified = functions.plan(selected, str(rebuild), helper=helper)
                    self.assertEqual([status for _, status, _ in verified.report_rows(compare=True)], ['matching'])
                    self.assertFalse(functions.publish(selected, str(rebuild), helper=helper, expected=verified.evidence))
                    saved = self.mixed_starship_path(source, helper, bare, recovered, tail, prepended, config, raw)
                    # Compare the same saved bare activation and PATH relationship across a provider upgrade.
                    rc.write_bytes(rc.read_bytes().replace(recovered, bare))
                    before = functions.plan(saved, str(source), helper=helper)
                    signature = functions.providers.zsh_shellenv_signature(
                        launcher.read_bytes(), dispatch, shellenv.read_bytes(), os_helper.read_bytes())
                    self.assertIsNotNone(signature)
                    with patch.object(functions.providers, 'ZSH_SHELLENV_ROUTE', signature):
                        dispatcher.write_bytes(dispatch.replace(b'case "$1"', b'# upgraded setup\ncase "$1"')
                                               + b'# unrelated command implementation\n')
                        after = functions.plan(saved, str(source), helper=helper)
                        self.assertEqual({s for _, s, _ in after.report_rows(compare=True)}, {'matching'})
                        self.assertNotEqual(before.evidence, after.evidence)
                        with self.assertRaisesRegex(ValueError, 'target_changed'):
                            functions.publish(saved, str(source), helper=helper, expected=before.evidence)
                        # Even an unreachable change after a compatible Preview invalidates Execute.
                        with dispatcher.open('ab') as stream:
                            stream.write(b'# another compatible upgrade\n')
                        with self.assertRaisesRegex(ValueError, 'target_changed'):
                            functions.publish(saved, str(source), helper=helper, expected=after.evidence)
                        with self.assertRaises(functions.providers.Unqualified):
                            functions.providers.executable(dict(variant=f'{launcher} shellenv zsh'), {}, str(source))
                        for dependency in (launcher, shellenv, os_helper):
                            previous = dependency.read_bytes()
                            dependency.write_bytes(previous + b'false\n')
                            self.assertFalse(qualified())
                            dependency.write_bytes(previous)
                        dispatcher.write_bytes(dispatch.replace(b'    shift\n', b'    return 1\n'))
                        self.assertFalse(qualified())
                    dispatcher.write_bytes(b'# changed dispatch\n')
                    self.assertFalse(qualified())
                    profile.write_text(state.environment.brew_environment_block(str(prefix)) + '\n')
                    rc.write_bytes(profile.read_bytes() + bare + tail)
                    self.assertTrue(qualified())

    def mixed_starship_path(self, home, helper, bare, recovered, tail, prepend, config, raw):
        rc, toml = home / '.zshrc', home / config
        original = b'# prompt\n' + bare + tail + prepend + b'setopt interactivecomments\n'
        rc.write_bytes(original)
        self.source_file(home, config, raw)
        observed = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True,
            settings=True, completion=True, brew_environment=True, starship=True)
        ids = {r['key']: r['id'] for r in observed.snapshot._value['items']}
        saved = functions.state.select(observed.snapshot, [ids[k] for k in ('Homebrew', 'Starship', 'PATH', config)])
        self.assertEqual([(edge['owner'], edge['target']['id']) for edge in saved._value['dependencies']
                          if edge['relation'] == 'reads' and edge['owner'] == ids['PATH']], [(ids['PATH'], ids['Homebrew'])])
        def plan():
            return functions.plan(saved, str(home), helper=helper)
        def statuses(p):
            return {r['key']: status for r, status, _ in p.report_rows(compare=True)}
        matched = dict.fromkeys(('Homebrew', 'PATH', 'Starship', config), 'matching')
        self.assertEqual(statuses(plan()), matched)
        stripped = original.replace(bare, b'')
        rc.write_bytes(stripped)
        toml.unlink()
        partial = plan()
        self.assertEqual(statuses(partial), dict(matched, **{'Starship': 'missing', config: 'missing'}))
        # Equal declaration bytes cannot attest another edit across an opaque site.
        rc.write_bytes(stripped.replace(prepend, b'eval "$UNKNOWN"\n' + prepend))
        self.assertNotEqual(statuses(plan())['PATH'], 'matching')
        with self.assertRaises(ValueError):
            functions.publish(saved, str(home), helper=helper, expected=partial.evidence, activation_approvals=[ids['Starship']])
        self.assertFalse(toml.exists())
        rc.write_bytes(stripped)
        profile = home / '.zprofile'
        producer = profile.read_bytes()
        profile.write_bytes(b'export PATH="/other/bin"\n')
        self.assertNotEqual(statuses(plan())['PATH'], 'matching')
        profile.write_bytes(producer)
        self.assertTrue(functions.publish(saved, str(home), helper=helper, expected=plan().evidence, activation_approvals=[ids['Starship']]))
        self.assertEqual(rc.read_bytes(), original.replace(bare, recovered))
        self.assertEqual(toml.read_bytes(), raw)
        self.assertEqual(profile.read_bytes(), producer)
        self.assertEqual(statuses(plan()), matched)
        noop = plan()
        self.assertFalse(noop.writes)
        self.assertFalse(functions.publish(saved, str(home), helper=helper, expected=noop.evidence))
        return saved

    def test_completion_dependencies_and_placement(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        source, target = self.observation_home(), self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        init = b'autoload -Uz compinit\ncompinit -i\n'
        style = b"zstyle ':completion:*' menu select\n"
        options = dict(aliases=True, independent=True, environment=True, settings=True, completion=True)
        def observation(raw):
            self.source_file(source, '.zshrc', raw)
            return functions.observe.observe(str(source), helper, **options)
        observed = observation(init + style)
        rows = {r['key']: r for r in observed.snapshot._value['items']}
        self.assertEqual(set(rows), {'COMPLETION_INIT', 'COMPLETION_MENU'})
        for raw in (style + init, init + init + style, init + b'compinit -C\n' + style,
                    b'alias compinit="pwd"\n' + init + style, init + b'eval "$(another init)"\n' + style):
            obs = observation(raw)
            row = next(r for r in obs.snapshot._value['items'] if r['key'] == 'COMPLETION_MENU')
            self.assertIsNotNone(functions.observe.setting_issue(row, obs))
        later = observation(init + style + b'export PATH="$HOME/.local/bin:$PATH"\n')
        for row in later.snapshot._value['items']:
            if row['kind'] == 'setting':
                self.assertIsNone(functions.observe.setting_issue(row, later))
        earlier = observation(b'export PATH="$HOME/.local/bin:$PATH"\n' + init + style)
        for row in earlier.snapshot._value['items']:
            if row['kind'] == 'setting':
                self.assertIsNotNone(functions.observe.setting_issue(row, earlier))
        style_only = functions.state.select(observed.snapshot, [rows['COMPLETION_MENU']['id']])
        plan = lambda value: functions.plan(value, str(target), helper=helper)
        self.assertEqual(plan(style_only).rows[0][1], 'unverified')
        self.source_file(target, '.zshrc', init)
        self.assertEqual(plan(style_only).rows[0][1], 'missing')
        before = plan(style_only).evidence
        self.source_file(target, '.zshrc', b'# changed\n' + init)
        with self.assertRaisesRegex(ValueError, 'target_changed'):
            functions.publish(style_only, str(target), helper=helper, expected=before)
        mixed = observation(b"alias listing='ls -la'\n" + init + style)
        self.source_file(target, '.zshrc', b'')
        states = {r['key']: status for r, status, _ in plan(mixed.snapshot).rows}
        self.assertEqual(states['listing'], 'unverified')
        # Default compinit can source an existing cache on activation. Do not
        # introduce that activation or overwrite/read the existing dump.
        default = observation(b'autoload -Uz compinit; compinit\n').snapshot
        dump = self.source_file(target, '.zcompdump', b'# retained disposable cache\n')
        self.assertEqual(plan(default).rows[0][1:], ('unverified', 'dependency_prerequisite'))
        self.assertEqual(dump.read_bytes(), b'# retained disposable cache\n')
        dump.unlink()
        self.assertEqual(plan(default).rows[0][1], 'missing')

    def test_matching_shell_after_selected_formula_adds_completion(self):
        self.isolate_starship_startup()
        if not self.enforcing():
            self.skipTest('Requires enforcing parser')
        home, ledger = self.observation_home(), self.observation_home()
        temporary = tempfile.TemporaryDirectory(prefix='brew-mixed-', dir='/private/tmp')
        self.addCleanup(temporary.cleanup)
        prefix = Path(temporary.name)
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        for directory in ('share/zsh/site-functions', 'Library/Homebrew', 'Cellar', 'sbin', 'share/man', 'share/info'):
            (prefix / directory).mkdir(parents=True, exist_ok=True)
        self.source_file(prefix, 'bin/brew', b'#!/bin/bash\nexit 99\n').chmod(0o700)
        original = self.source_file(prefix, 'completions/zsh/_brew', b'#compdef brew\n')
        site = prefix / 'share/zsh/site-functions'
        (site / '_brew').symlink_to('../../../completions/zsh/_brew')
        profile = self.source_file(home, '.zprofile', (state.environment.brew_environment_block(str(prefix)) + '\n').encode())
        before = profile.read_bytes(), profile.stat().st_ino
        stamp = functions.providers._stamp
        def enrolled(path, evidence, **options):
            return path.stat() if path in prefix.parents else stamp(path, evidence, **options)
        with patch.object(functions.providers, '_prefixes', return_value=[prefix]), \
                patch.object(functions.providers, '_stamp', enrolled):
            saved = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True,
                settings=True, completion=True, brew_environment=True, starship=True, integrations=True).snapshot
            preview = functions.plan(saved, str(home), helper=helper)
            self.assertEqual([s for _, s, _ in preview.rows], ['matching'])
            bound = preview.completion_observation(['htop', 'fastfetch', 'tree', 'wget'])
            self.assertIsNotNone(bound)
            def apply(observation=bound, **options):
                return functions.publish(saved, str(home), helper=helper, expected=preview.evidence,
                    completion_observation=observation, item_state=ledger, **options)
            def application(expected_status, message):
                environment = dict(HOME=str(home), MACSEED_SHELL_EXPECTED_EVIDENCE=preview.evidence,
                    MACSEED_SHELL_COMPLETION_OBSERVATION=json.dumps(bound), MACSEED_ITEM_STATE_DIR=str(ledger))
                with patch.dict(os.environ, environment), patch.object(functions, 'load', return_value=saved), \
                        patch.object(functions.capture, 'parser', return_value=helper), \
                        patch.object(functions.sys, 'argv', ['functions', 'apply', 'fixture']), patch('builtins.print') as output:
                    self.assertEqual(functions.main(), expected_status)
                    output.assert_called_once_with(message)
            self.source_file(ledger, 'item-identities.json', b'{"formula:fastfetch":"formula:fastfetch"}')
            failed = self.source_file(ledger, 'failed-items.json', b'["formula:fastfetch"]')
            path = 'Cellar/fastfetch/2.72.0/share/zsh/site-functions/_fastfetch'
            self.source_file(prefix, path, b'#compdef fastfetch\n')
            (site / '_fastfetch').symlink_to('../../../' + path)
            fresh = functions.plan(saved, str(home), helper=helper)
            self.assertNotEqual(preview.evidence, fresh.evidence)
            self.assertEqual([s for _, s, _ in fresh.report_rows(compare=True)], ['matching'])
            self.assertIsNone(fresh.completion_observation(['fastfetch']))
            with self.assertRaisesRegex(ValueError, 'target_changed'):
                apply(None)
            with self.assertRaisesRegex(ValueError, 'target_changed'):
                apply(preview.completion_observation(['htop']))
            with self.assertRaisesRegex(ValueError, 'target_changed'):
                apply(dict(bound, expected='0' * 64))
            application(2, 'diagnostic\tshell_preflight_completion_install_unverified')
            failed.write_bytes(b'[]')
            with patch.object(functions.sources, 'publish_content', side_effect=AssertionError('unexpected write')):
                application(0, 'matching\ntransition\tshell_completion_transition_verified')
                with self.assertRaisesRegex(ValueError, 'target_changed'):
                    apply(approvals=['unexpected'])
                extra = self.source_file(site, '_other', b'#compdef other\n')
                application(2, 'diagnostic\tshell_preflight_target_changed')
                extra.unlink()
                original.write_bytes(b'#compdef brew\n# changed\n')
                with self.assertRaisesRegex(ValueError, 'target_changed'):
                    apply()
            self.assertEqual((profile.read_bytes(), profile.stat().st_ino), before)
            self.assertEqual(list(home.glob('.macseed-shell-*')), [])

    def test_homebrew_completion_capability_recovery(self):
        if not self.enforcing():
            self.skipTest('Requires enforcing parser')
        source, target = self.observation_home(), self.observation_home()
        # Startup payloads cannot contain the high-entropy Darwin TMPDIR name.
        temporary = tempfile.TemporaryDirectory(prefix='brew-qa-', dir='/private/tmp')
        self.addCleanup(temporary.cleanup)
        prefix = Path(temporary.name)
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        site = prefix / 'share/zsh/site-functions'
        site.mkdir(mode=0o755, parents=True)
        launcher = self.source_file(prefix, 'bin/brew', b'#!/bin/bash\n# version 1\nexit 99\n')
        launcher.chmod(0o700)
        dispatcher = self.source_file(prefix, 'Library/Homebrew/brew.sh', b'# v1\n')
        own = self.source_file(prefix, 'completions/zsh/_brew', b'#compdef brew\nreturn 0\n')
        (site / '_brew').symlink_to('../../../completions/zsh/_brew')
        self.source_file(prefix, 'share/zsh/site-functions/git-prompt.sh', b'# unrelated\n')
        (site / '_tool').symlink_to('../../../Cellar/tool/1/share/zsh/site-functions/_tool')
        self.source_file(prefix, 'Cellar/tool/1/share/zsh/site-functions/_tool', b'#compdef tool\n')
        # Only independent enrollment and ancestors above the disposable prefix
        # are injected. The filesystem, parser, planner and writer are real.
        stamp = functions.providers._stamp
        def enrolled(path, evidence, **options):
            return path.stat() if path in prefix.parents else stamp(path, evidence, **options)
        binding = ('export HOMEBREW_PREFIX=' + str(prefix) + '\n').encode()
        setup = b'fpath=("$HOMEBREW_PREFIX/share/zsh/site-functions" $fpath)\nautoload -Uz compinit\ncompinit -D\n'
        style = b"zstyle ':completion:*' menu select\n"
        with patch.object(functions.providers, '_prefixes', return_value=[prefix]), patch.object(functions.providers, '_stamp', enrolled):
            self.source_file(source, '.zshrc', binding + setup + style)
            observed = functions.observe.observe(str(source), helper, aliases=True, independent=True, environment=True, settings=True, completion=True)
            selected = [r for r in observed.snapshot._value['items'] if r['kind'] == 'setting']
            self.assertEqual(len(selected), 2, observed.codes)
            for row in selected:
                self.assertIsNone(functions.observe.setting_issue(row, observed))
            state = functions.state
            saved = state.select(observed.snapshot, [r['id'] for r in selected])
            self.assertIn('homebrew-completion', saved._value['required_contracts'])
            def plan():
                return functions.plan(saved, str(target), helper=helper)
            self.source_file(target, '.zshrc', binding)
            dispatcher.write_bytes(b'# future version 99.1, different implementation\n')
            own.write_bytes(b'#compdef brew\n# upgraded implementation\n')
            (site / '_tool').unlink()
            self.source_file(prefix, 'share/zsh/site-functions/_renamed', b'#compdef newtool\n')
            ready = plan()
            self.assertEqual({status for _, status, _ in ready.rows}, {'missing'}, ready.rows)
            own.write_bytes(b'#compdef brew\n# newer still\n')
            with self.assertRaisesRegex(ValueError, 'target_changed'):
                functions.publish(saved, str(target), helper=helper, expected=ready.evidence)
            self.assertEqual((target / '.zshrc').read_bytes(), binding)
            self.assertTrue(functions.publish(saved, str(target), helper=helper, expected=plan().evidence))
            self.assertEqual((target / '.zshrc').read_bytes(), binding + setup + style)
            self.assertEqual({s for _, s, _ in plan().report_rows(compare=True)}, {'matching'})
            self.assertFalse(functions.publish(saved, str(target), helper=helper))
            def native_audit():
                return subprocess.run(['/bin/zsh', '-df', '-c',
                    'fpath=(/usr/share/zsh/$ZSH_VERSION/functions); autoload -Uz compaudit; compaudit "$1"',
                    'qa', str(site)], env=dict(HOME=str(target), ZDOTDIR=str(target), PATH='/usr/bin:/bin'),
                    cwd=target, capture_output=True, timeout=10).returncode
            self.assertEqual(native_audit(), 0)
            site.chmod(0o777)
            self.assertNotEqual(native_audit(), 0)
            self.assertNotIn('matching', {s for _, s, _ in plan().rows})
            site.chmod(0o755)
            real_lstat = Path.lstat
            def foreign_owner(path):
                info = real_lstat(path)
                if path == own:
                    fields = list(info)
                    fields[4] = max(1, os.getuid() + 1)
                    return os.stat_result(fields)
                return info
            with patch.object(Path, 'lstat', foreign_owner):
                with self.assertRaises(functions.providers.Unqualified):
                    functions.providers.brew_completions(str(site), {})
            compiled = site.with_suffix('.zwc')
            compiled.write_bytes(b'compiled directory override')
            with self.assertRaisesRegex(functions.providers.Unqualified, 'compiled_completion_directory'):
                functions.providers.brew_completions(str(site), {})
            compiled.unlink()
            for name, destination in (('_rogue', '/outside'), ('compaudit', '../../../completions/zsh/_brew')):
                link = site / name
                link.symlink_to(destination)
                with self.assertRaises(ValueError):
                    functions.providers.brew_completions(str(site), {})
                link.unlink()
            # The saved login declaration is unchanged. Qualify its existing
            # exact-eval contract, bind its potential fpath on the target, then
            # independently reparse placement with the interactive init removed.
            shellenv = self.source_file(prefix, 'Library/Homebrew/cmd/shellenv.sh', b'# reviewed fixture\n')
            release = tuple(hashlib.sha256(f.read_bytes()).hexdigest() for f in (launcher, dispatcher, shellenv))
            profile = ('eval "$(' + str(launcher) + ' shellenv zsh)"\n').encode()
            bare = b'autoload -Uz compinit\ncompinit -D\n'
            self.source_file(source, '.zprofile', profile)
            self.source_file(source, '.zshrc', bare + style)
            self.source_file(target, '.zprofile', profile)
            self.source_file(target, '.zshrc', b'')
            with patch.object(functions.providers, 'BREW_RELEASES', {release: ((), False)}):
                recipe = functions.observe.observe(str(source), helper, aliases=True, independent=True,
                                                   environment=True, settings=True, completion=True)
                settings = [r for r in recipe.snapshot._value['items'] if r['kind'] == 'setting']
                self.assertEqual(len(settings), 2)
                for row in settings:
                    self.assertIsNone(functions.observe.setting_issue(row, recipe))
                retained = state.select(recipe.snapshot, [r['id'] for r in settings])
                planned = functions.plan(retained, str(target), helper=helper)
                self.assertEqual({s for _, s, _ in planned.rows}, {'missing'}, planned.rows)
                dispatcher.write_bytes(b'# unreviewed executable path\n')
                with self.assertRaisesRegex(ValueError, 'target_changed'):
                    functions.publish(retained, str(target), helper=helper, expected=planned.evidence)
            self.source_file(target, '.zprofile', b'')
            self.source_file(target, '.zshrc', binding + setup + style)
            own.write_bytes(b'not a completion header\n')
            self.assertNotIn('matching', {s for _, s, _ in plan().rows})
            (site / '_brew').unlink()
            self.assertNotIn('matching', {s for _, s, _ in plan().rows})

    def test_completion_directory_prerequisites(self):
        target = self.observation_home()
        path = '.zsh/completions'
        entry = self.source_file(target, path + '/_fixture', b'#compdef fixture\nreturn 0\n')
        def inventory():
            return functions.sources.completion_inventory(str(target), '~/' + path)[0]
        expected = inventory()
        entry.write_bytes(b'#compdef fixture\nreturn 1\n')
        self.assertNotEqual(inventory(), expected)
        for filename in ('compinit', '_fixture.zwc', '.zcompdump'):
            extra = self.source_file(target, path + '/' + filename, b'#compdef fixture\n')
            with self.subTest(filename=filename), self.assertRaises(ValueError):
                inventory()
            extra.unlink()
        compiled = self.source_file(target, path + '.zwc', b'fixture')
        with self.assertRaises(ValueError):
            inventory()
        compiled.unlink()
        entry.chmod(0o666)
        with self.assertRaises(ValueError):
            inventory()
        entry.unlink()
        with self.assertRaises(ValueError):
            inventory()
        external = self.source_file(target, 'elsewhere', b'#compdef fixture\n')
        entry.symlink_to(external)
        with self.assertRaises(ValueError):
            inventory()
        # Map just the conventional prefix to a disposable directory. The actual
        # ownership, no-follow, ACL, content and link checks still use real FDs.
        prefix = self.observation_home()
        keg = 'Cellar/tool/1.0/share/zsh/site-functions/_tool'
        self.source_file(prefix, keg, b'#compdef tool\nreturn 0\n')
        site = prefix / 'share/zsh/site-functions'
        site.mkdir(parents=True, mode=0o700)
        link = site / '_tool'
        link.symlink_to('../../../' + keg)
        protected_parent = functions.sources.parent
        def fixture_parent(root, relative, **kwargs):
            self.assertEqual(root, '/opt/homebrew')
            return protected_parent(str(prefix), relative, **kwargs)
        with patch.object(functions.sources, 'parent', fixture_parent):
            self.assertTrue(functions.sources.completion_inventory(str(target), '/opt/homebrew/share/zsh/site-functions')[0])
            link.unlink()
            link.symlink_to(external)
            with self.assertRaises(ValueError):
                functions.sources.completion_inventory(str(target), '/opt/homebrew/share/zsh/site-functions')

    def test_pyenv_future_rehash_lookup(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        source, target = self.observation_home(), self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        def status(raw):
            self.source_file(source, '.zshrc', raw)
            value = functions.observe.observe(str(source), helper, aliases=True, independent=True, environment=True).snapshot
            return {row['key']: s for row, s, _ in functions.plan(value, str(target), helper=helper).rows}
        def installation(intent, evidence, home):
            return '/usr/bin/pyenv ' + intent['variant'].split(' ', 1)[1]
        with patch.object(functions.providers, 'executable', installation):
            init = b'eval "$(pyenv init - zsh)"\n'
            self.assertEqual(status(init), {'pyenv': 'unverified'})
            self.assertEqual(status(b'eval "$(pyenv init --path --no-rehash)"\n'), {'pyenv': 'missing'})
            prefix = b'export PATH="/usr/bin:$PATH"\n'
            self.assertEqual(status(prefix + init)['pyenv'], 'unverified')
            reset = b'export PATH="/usr/bin:/bin"\n'
            self.assertEqual(status(reset + init), {'PATH': 'missing', 'pyenv': 'missing'})
            self.source_file(target, '.pyenv/shims/pyenv', b'# target shim\n')
            self.assertEqual(status(reset + init)['pyenv'], 'unverified')

    def test_settings_options_partial_conflict_and_noop(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        source, target = self.observation_home(), self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        self.source_file(source, '.zshrc', b'setopt AUTO_CD\nunsetopt BEEP\nsetopt HIST_IGNORE_DUPS\n')
        obs = functions.observe.observe(str(source), helper, aliases=True, independent=True, environment=True, settings=True)
        rows = {r['key']: r for r in obs.snapshot._value['items']}
        self.assertEqual(set(rows), {'AUTO_CD', 'BEEP', 'HIST_IGNORE_DUPS'})
        value = functions.state.select(obs.snapshot, [rows[name]['id'] for name in ('AUTO_CD', 'BEEP')])
        self.assertEqual(functions.state.decode(*functions.state.encode(value))._value['schema'], 3)
        path = self.source_file(target, '.zshrc', b'setopt BEEP\n')
        plan = lambda: functions.plan(value, str(target), helper=helper)
        self.assertEqual({r['key']: s for r, s, _ in plan().rows}, {'AUTO_CD': 'missing', 'BEEP': 'differing'})
        self.assertTrue(functions.publish(value, str(target), helper=helper))
        self.assertEqual(path.read_bytes(), b'setopt BEEP\nsetopt AUTO_CD\n')
        before = path.stat()
        matching = functions.state.select(value, [rows['AUTO_CD']['id']])
        self.assertFalse(functions.publish(matching, str(target), helper=helper))
        self.assertEqual(path.stat().st_mtime_ns, before.st_mtime_ns)
        path.write_bytes(b'setopt AUTO_CD\nunsetopt AUTO_CD\n')
        self.assertNotEqual(next(s for r, s, _ in plan().rows if r['key'] == 'AUTO_CD'), 'matching')

    def test_settings_item_scoped_startup(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        block = (b'# MACSEED_B6_QA_BEGIN\nsetopt AUTO_CD\nunsetopt BEEP\nHISTSIZE=1000000\n'
                 b'SAVEHIST=1000000\nbindkey -e\n# MACSEED_B6_QA_END\n')
        prefix = b'setopt interactivecomments\n'
        rc = self.source_file(home, '.zshrc', prefix + block)
        profile = self.source_file(home, '.zprofile', b'')
        def capture():
            with patch.object(functions.capture, 'parser', return_value=helper), patch.dict(os.environ, HOME=str(home)):
                return functions.capture.Observation(ROOT, environment=True, settings=True)
        observation = capture()
        settings = {row['key']: row['id'] for row in observation.snapshot._value['items'] if row['kind'] == 'setting'}
        self.assertEqual(set(settings), {'AUTO_CD', 'BEEP', 'HISTSIZE', 'SAVEHIST', 'KEYMAP'})
        ids = set(settings.values())
        self.assertEqual({entry['item_id'] for entry in observation.entries()}, ids)
        saved = functions.state.select(observation.snapshot, sorted(ids))
        self.assertEqual([status for _, status, _ in functions.plan(saved, str(home), helper=helper).rows], ['matching'] * 5)
        rc.write_bytes(prefix)
        self.assertEqual([status for _, status, _ in functions.plan(saved, str(home), helper=helper).rows], ['missing'] * 5)
        init = b'eval "$(starship init zsh)"\n'
        brew = b'eval "$(/opt/homebrew/bin/brew shellenv zsh)"\n'
        def admitted(observed=None):
            if observed is None:
                observed = capture()
            self.assertIsNotNone(observed.snapshot, observed.public)
            public = {entry['item_id'] for entry in observed.entries()}
            return {r['key'] for r in observed.snapshot._value['items'] if r['kind'] == 'setting' and r['id'] in public}
        def statuses():
            return {r['key']: status for r, status, _ in functions.plan(saved, str(home), helper=helper).rows}
        self.source_file(home, '.oh-my-zsh/oh-my-zsh.sh', b'setopt interactivecomments\n')
        for before, login in ((init, brew),
                (b'export ZSH="$HOME/.oh-my-zsh"\nZSH_THEME="fixture"\nplugins=(git)\nsource "$ZSH/oh-my-zsh.sh"\n', b''),
                (b'source <(fzf --zsh)\neval "$(zoxide init zsh)"\n', b''),
                (b'eval "$(fixture-tool initialize)"\n', b'')):
            with self.subTest(before=before):
                rc.write_bytes(before + prefix + block)
                profile.write_bytes(login)
                self.assertEqual(admitted(), set(settings))
                self.assertEqual(set(statuses().values()), {'matching'})
                rc.write_bytes(before + prefix)
                plan = functions.plan(saved, str(home), helper=helper)
                self.assertEqual({status for _, status, _ in plan.rows}, {'unverified'})
                self.assertFalse(plan.writes)
        profile.write_bytes(b'')
        rc.write_bytes(init + block + b'HISTFILE="$HOME/.zsh_history"\n')
        self.assertEqual(admitted(), set(settings))
        rc.write_bytes(b"alias listing='ls'\nexport EDITOR=vi\n" + block)
        with patch.object(functions.capture.state, 'declaration_order',
                          side_effect=functions.capture.state.Invalid('ambiguous_record')):
            self.assertEqual({entry['item_id'] for entry in capture().entries()}, ids)
        for before, after, eligible in (
                (b'', b'bindkey "^R" history-incremental-search-backward\n', set(settings) - {'KEYMAP'}),
                (b'', b'unsetopt autOcd\n', set(settings) - {'AUTO_CD'}),
                (b'', b'export MIRROR="$HISTSIZE"\n', set(settings) - {'HISTSIZE'}),
                (b'export BEEP=quiet\n', b'', set(settings)),
                (b'bindkey() { :; }\n', b'', set()),
                (b'', b"alias twice='ls'\nalias twice='pwd'\n", set(settings)),
                (b'', init, set()), (b'setopt aliases\n', b'', set()),
                (b'eval "$computed"\n', b'', set()), (b'source "$ROOT/../.zshrc"\n', b'', set()),
                (b'', b'HISTSIZE=10\n', set(settings) - {'HISTSIZE'})):
            with self.subTest(before=before, after=after):
                rc.write_bytes(before + prefix + block + after)
                observed = capture()
                self.assertEqual(admitted(observed), eligible)
                if eligible != set(settings):
                    with self.assertRaisesRegex(ValueError, 'selection_invalid'):
                        observed.selected(sorted(ids))
                self.assertEqual({k for k, v in statuses().items() if v == 'matching'}, eligible)
        rc.write_bytes(b'bindkey() { :; }\nbindkey -e\n' + block.replace(b'bindkey -e\n', b''))
        self.assertEqual(admitted(), set(settings) - {'KEYMAP'})
        rc.write_bytes(b'bindkey "^R" history-incremental-search-backward\nsetopt BEEP\n')
        plan = functions.plan(saved, str(home), helper=helper)
        self.assertEqual({r['key']: status for r, status, _ in plan.rows}, {
            'AUTO_CD': 'missing', 'BEEP': 'differing', 'HISTSIZE': 'missing', 'SAVEHIST': 'missing', 'KEYMAP': 'unverified'})
        self.assertTrue(functions.publish(saved, str(home), helper=helper))
        self.assertNotIn(b'bindkey -e', rc.read_bytes())
        self.assertNotIn(b'unsetopt BEEP', rc.read_bytes())
        recovered = functions.state.select(saved, [settings[k] for k in ('AUTO_CD', 'HISTSIZE', 'SAVEHIST')])
        self.assertFalse(functions.publish(recovered, str(home), helper=helper))
        # Redirected root, one literal source and an unrelated evaluator in its child.
        self.source_file(home, '.zshenv', b'ZDOTDIR="$HOME/dots"\n')
        parent = self.source_file(home, 'dots/.zshrc', b'source "$HOME/dots/prefs"\n')
        child = self.source_file(home, 'dots/prefs', init + block)
        self.assertEqual(admitted(), set(settings))
        branch = capture()
        selected = functions.state.select(branch.snapshot, [r['item_id'] for r in branch.entries()
                                                            if r['item_id'].startswith('shell-setting:')])
        child.write_bytes(b'# preserve this literal route\n')
        self.assertTrue(functions.publish(selected, str(home), helper=helper))
        self.assertEqual({s for _, s, _ in functions.plan(selected, str(home), helper=helper).rows}, {'matching'})
        self.assertFalse(functions.publish(selected, str(home), helper=helper))
        parent.write_bytes(init + parent.read_bytes())
        self.assertEqual(admitted(), set())
        parent.write_bytes(b'source "$HOME/dots/prefs"\n' * 2)
        self.assertEqual(admitted(), set())
        self.assertFalse(functions.plan(selected, str(home), helper=helper).writes)

    def test_settings_restore_at_saved_sites_after_runtime(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        prefix = b'eval "$(fixture-tool initialize)"\nsetopt interactivecomments\n# retained prefix\n'
        declarations = b'setopt AUTO_CD\nunsetopt BEEP\nHISTSIZE=1000000\nSAVEHIST=1000000\nbindkey -e\n'
        suffix = b'# retained suffix\n'
        rc = self.source_file(home, '.zshrc', prefix + declarations + suffix)
        with patch.object(functions.capture, 'parser', return_value=helper), patch.dict(os.environ, HOME=str(home)):
            obs = functions.capture.Observation(ROOT, environment=True, settings=True)
            saved = functions.state.decode(*obs.selected(sorted(entry['item_id'] for entry in obs.entries())))
        self.assertEqual({r['key'] for r in saved._value['items']}, {'AUTO_CD', 'BEEP', 'HISTSIZE', 'SAVEHIST', 'KEYMAP'})
        def plan():
            return functions.plan(saved, str(home), helper=helper)
        for start, end in ((prefix.replace(b'fixture-tool', b'another-tool'), suffix),
                           (prefix + b'bindkey() { :; }\n', suffix),
                           (b'eval "$computed"\n', suffix), (prefix, prefix + suffix)):
            with self.subTest(start=start, end=end):
                rc.write_bytes(start + end)
                result = plan()
                self.assertEqual({status for _, status, _ in result.rows}, {'unverified'})
                self.assertFalse(result.writes)
        # The old v3 contract cannot supply a receipt from observing the target.
        legacy = functions.state.decode(*functions.state.encode(saved))
        for row in legacy._value['items']:
            placement = row['details'].pop('placement')
            self.assertEqual(placement['slot'], 2)
        rc.write_bytes(prefix)
        self.assertFalse(functions.plan(legacy, str(home), helper=helper).writes)
        self.assertEqual(plan().writes, {'.zshrc': prefix + declarations})
        # Duplicate executable anchors change the operation sequence even at EOF.
        rc.write_bytes(prefix + b'setopt interactivecomments\n')
        self.assertFalse(plan().writes)
        # An opposing value is preserved while independent settings remain recoverable.
        rc.write_bytes(prefix + b'setopt BEEP\n')
        result = plan()
        self.assertEqual({row['key']: status for row, status, _ in result.rows},
                         {key: 'differing' if key == 'BEEP' else 'missing'
                          for key in ('AUTO_CD', 'BEEP', 'HISTSIZE', 'SAVEHIST', 'KEYMAP')})
        rc.write_bytes(prefix + suffix)
        result = plan()
        self.assertEqual([(status, reason) for _, status, reason in result.rows], [('missing', 'add')] * 5)
        self.assertEqual(result.writes, {'.zshrc': prefix + declarations + suffix})
        self.assertTrue(functions.publish(saved, str(home), helper=helper))
        self.assertEqual(rc.read_bytes(), prefix + declarations + suffix)
        self.assertEqual({status for _, status, _ in plan().rows}, {'matching'})
        self.assertFalse(functions.publish(saved, str(home), helper=helper))

        # Even an exact reconstruction cannot authorize a known shadowed lookup.
        shadow = b'fixture-tool() { :; }\n'
        rc.write_bytes(shadow + prefix + declarations + suffix)
        with patch.object(functions.capture, 'parser', return_value=helper), patch.dict(os.environ, HOME=str(home)):
            obs = functions.capture.Observation(ROOT, environment=True, settings=True)
        self.assertFalse(any(entry['item_id'].startswith('shell-setting:') for entry in obs.entries()))
        # Exercise a historical selection captured before this shadow was checked.
        saved = functions.state.select(obs.snapshot, [r['id'] for r in obs.snapshot._value['items'] if r['kind'] == 'setting'])
        self.assertEqual({status for _, status, _ in plan().rows}, {'unverified'})
        rc.write_bytes(shadow + prefix + suffix)
        result = plan()
        self.assertEqual(len(result.rows), 5)
        self.assertEqual({status for _, status, _ in result.rows}, {'unverified'})
        self.assertFalse(result.writes)

    def test_symbolic_setting_source_qualification(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        prefix = b'CONFIG_ROOT="${HOME}/settings"\n. "$CONFIG_ROOT/interactive.zsh"\n'
        declaration = b'setopt AUTO_CD\n'
        child = self.source_file(home, 'settings/interactive.zsh', b'setopt interactivecomments\n')
        rc = self.source_file(home, '.zshrc', prefix + declaration)
        def capture():
            with patch.object(functions.capture, 'parser', return_value=helper), patch.dict(os.environ, HOME=str(home)):
                return functions.capture.Observation(ROOT, environment=True, settings=True)
        observed = capture()
        ids = [r['item_id'] for r in observed.entries() if r['item_id'].startswith('shell-setting:')]
        self.assertEqual(len(ids), 1)
        with self.assertRaisesRegex(ValueError, 'content_invalid'):
            observed.validate_script_paths(ids, ['settings/interactive.zsh'])
        saved = functions.state.decode(*observed.selected(ids))
        def plan():
            return functions.plan(saved, str(home), helper=helper)
        rc.write_bytes(prefix)
        prepared = plan()
        self.assertEqual(prepared.writes, {'.zshrc': prefix + declaration})
        # Byte-identical replacement between Prepare and publication is stale.
        replacement = self.source_file(home, 'replacement', child.read_bytes())
        replacement.replace(child)
        with self.assertRaisesRegex(ValueError, 'target_changed'):
            functions.publish(saved, str(home), helper=helper, expected=prepared.evidence)
        self.assertEqual(rc.read_bytes(), prefix)
        for target in (b'unsetopt interactivecomments\n', b'setopt AUTO_CD\n',
                       b'bindkey() { :; }\n', b'eval "$(fixture-tool initialize)"\n',
                       b'source "$HOME/another.zsh"\n'):
            with self.subTest(target=target):
                child.write_bytes(target)
                self.assertFalse(plan().writes)
        rc.write_bytes(prefix + declaration)
        self.assertFalse(set(ids) & {r['item_id'] for r in capture().entries()})
        child.write_bytes(b'unsetopt interactivecomments\n')
        self.assertEqual([status for _, status, _ in plan().rows], ['unverified'])
        # A known option in the child affects only its own selection.
        child.write_bytes(b'unsetopt AUTO_CD\n')
        rc.write_bytes(prefix + declaration + b'unsetopt BEEP\n')
        current = capture()
        admitted = {r['item_id'] for r in current.entries()}
        self.assertEqual([r['key'] for r in current.snapshot._value['items']
                          if r['kind'] == 'setting' and r['id'] in admitted], ['BEEP'])
        rc.write_bytes(prefix)
        child.unlink()
        self.assertFalse(plan().writes)
        rc.write_bytes(prefix + declaration)
        self.assertFalse(set(ids) & {r['item_id'] for r in capture().entries()})
        replacement.write_bytes(b'setopt interactivecomments\n')
        child.symlink_to(replacement)
        rc.write_bytes(prefix)
        self.assertFalse(plan().writes)
        child.unlink()
        child.write_bytes(b'setopt interactivecomments\n')
        for altered in (b'', prefix + prefix, b'CONFIG_ROOT=other\n' + prefix,
                        prefix.replace(b'settings', b'other'), b'alias export=false\n' + prefix,
                        b'eval "$(fixture-tool initialize)"\n' + prefix):
            with self.subTest(altered=altered):
                rc.write_bytes(altered)
                self.assertFalse(plan().writes)
        rc.write_bytes(prefix)
        shadow = self.source_file(home, '.zshenv', b"alias setopt='print'\n")
        self.assertFalse(plan().writes)
        shadow.write_bytes(b"alias source='print'\n")
        rc.write_bytes(prefix.replace(b'. "$CONFIG_ROOT', b'source "$CONFIG_ROOT'))
        self.assertFalse(plan().writes)
        shadow.unlink()
        rc.write_bytes(prefix)
        # Old v3 rows can be decoded but cannot borrow a fresh edge receipt.
        graph = saved._value['items'][0]['details']['placement']['graph']
        for receipt in ({'graph': '0' * 64, 'slot': 2}, {'graph': graph, 'slot': 2}, None):
            legacy = functions.state.decode(*functions.state.encode(saved))
            details = legacy._value['items'][0]['details']
            if receipt:
                details['placement'] = receipt
            else:
                del details['placement']
            self.assertFalse(functions.plan(legacy, str(home), helper=helper).writes)

    def test_settings_placement_binds_loaded_operations_and_interior_anchor(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        first = self.source_file(home, 'first.zsh', b"alias listing='ls'\n")
        self.source_file(home, 'other.zsh', b"alias showdir='pwd'\n")
        loads = b'source "$HOME/first.zsh"\nsource "$HOME/other.zsh"\n'
        profile = self.source_file(home, '.zprofile', loads)
        init = b'eval "$(fixture-tool initialize)"\n'
        setting = b'setopt AUTO_CD\n'
        suffix = b'setopt interactivecomments\n'
        rc = self.source_file(home, '.zshrc', init + b'# wrapper\n' + setting + suffix)
        with patch.object(functions.capture, 'parser', return_value=helper), patch.dict(os.environ, HOME=str(home)):
            obs = functions.capture.Observation(ROOT, environment=True, settings=True)
            selected = [e['item_id'] for e in obs.entries() if e['item_id'].startswith('shell-setting:')]
            self.assertEqual(len(selected), 1)
            raw, payloads = obs.selected(selected)
        saved = functions.state.decode(raw, payloads)
        receipt = saved._value['items'][0]['details']['placement']
        self.assertEqual(receipt['slot'], 1)
        for invalid in ({'graph': 'invalid', 'slot': 1}, dict(receipt, slot=True), dict(receipt, slot=513),
                        dict(receipt, source_required=False)):
            malformed = functions.state.decode(raw, payloads)
            malformed._value['items'][0]['details']['placement'] = invalid
            with self.assertRaises(functions.state.Invalid):
                functions.state.encode(malformed)
        def plan():
            return functions.plan(saved, str(home), helper=helper)
        rc.write_bytes(init + suffix)
        profile.write_bytes(b'# relocated load sites\n' + loads)
        self.assertEqual(plan().writes, {'.zshrc': init + setting + suffix})
        early = plan()
        rc.write_bytes(b'# changed after prepare\n' + init + suffix)
        with self.assertRaisesRegex(ValueError, 'target_changed'):
            functions.publish(saved, str(home), helper=helper, expected=early.evidence)
        self.assertEqual(rc.read_bytes(), b'# changed after prepare\n' + init + suffix)
        for altered in (b''.join(reversed(loads.splitlines(keepends=True))), loads + loads):
            profile.write_bytes(altered)
            self.assertFalse(plan().writes)
        profile.write_bytes(loads)
        first.write_bytes(b"alias listing='du'\n")
        self.assertFalse(plan().writes)
        first.write_bytes(b"alias listing='ls'\n")
        rc.write_bytes(b'export EDITOR=vi\n' + suffix)
        self.assertFalse(plan().writes)

    def test_settings_history_and_keymap_conflicts(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        source, target = self.observation_home(), self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        self.source_file(source, '.zshrc', b'HISTSIZE=5000\nHISTFILE="$HOME/.zsh_history"\nbindkey -v\n')
        def observed(home):
            return functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True, settings=True)
        value = observed(source).snapshot
        legacy = functions.observe.observe(str(source), helper, aliases=True, independent=True, environment=True).snapshot
        self.assertEqual(legacy._value['schema'], 2)
        historical = functions.state.decode(*functions.state.encode(legacy))
        self.assertTrue(all(status == 'unverified' for _, status, _ in functions.plan(historical, str(source), helper=helper).rows))
        with patch.object(functions.capture, 'parser', return_value=helper), patch.dict(os.environ, HOME=str(source)):
            old_client = functions.capture.Observation(ROOT, environment=True)
            self.assertFalse(any(i.get('environment') for i in old_client.entries()))
            (source / '.zsh_history').symlink_to(source / '.zshrc')
            fresh = functions.capture.Observation(ROOT, environment=True, settings=True)
            self.assertFalse(any(i['label'].startswith('HISTFILE') for i in fresh.entries()))
            rejected = next(r['id'] for r in fresh.snapshot._value['items'] if r['key'] == 'HISTFILE')
            with self.assertRaisesRegex(ValueError, 'selection_invalid'):
                fresh.selected([rejected])
        rc = self.source_file(target, '.zshrc', b'HISTSIZE=1000\nbindkey -e\n')
        history = target / '.zsh_history'
        history.symlink_to(rc)
        plan = functions.plan(value, str(target), helper=helper)
        self.assertEqual({r['key']: s for r, s, _ in plan.rows},
                         {'HISTSIZE': 'differing', 'KEYMAP': 'differing', 'HISTFILE': 'unverified'})
        self.assertFalse(plan.writes)
        for override in (b'bindkey -e\n', b'bindkey "^R" history-incremental-search-backward\n'):
            self.source_file(target, '.zlogin', override)
            rc.write_bytes(b'bindkey -v\n')
            plan = functions.plan(value, str(target), helper=helper)
            self.assertIn(next(s for r, s, _ in plan.rows if r['key'] == 'KEYMAP'), ('unverified', 'differing'))
        history.unlink()
        history.write_bytes(b'alias private_fixture=ls\n')
        rc.write_bytes(b'source "$HOME/.zsh_history"\n')
        result = observed(target)
        self.assertIsNone(result._files['.zsh_history']['raw'])
        self.assertIn('unsafe_source', result.codes)

    def test_environment_repeated_sources_guards_and_attributes(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        source, target = self.observation_home(), self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        for home in (source, target):
            self.source_file(home, '.zshenv', b'ZDOTDIR="$HOME/dots"\n')
            self.source_file(home, 'dots/.zshrc', b'source "$HOME/vars"\nsource "$HOME/vars"\n')
        declarations = (b'typeset -a names=("two words" "")\ntypeset -A options_map=(cat meow)\n'
                        b'typeset -i COUNT="(2 + 3) * 8"\nexport EMPTY=\nunset OLD_VALUE\n'
                        b'[[ -o interactive ]] && export LOCAL_FLAG=yes\n'
                        b'export PATH=":$PATH::"\npath+=("$HOME/bin")\ntypeset -U path PATH\n')
        self.source_file(source, 'vars', declarations)
        destination = self.source_file(target, 'vars', b'# retained\n')
        value = functions.observe.observe(str(source), helper, aliases=True, independent=True, environment=True).snapshot
        self.assertEqual(len(value._value['items']), 9)
        self.assertTrue(all(len(r['loads']) == 4 for r in value._value['items']))
        def plan():
            return functions.plan(value, str(target), helper=helper)
        self.assertEqual({s for _, s, _ in plan().rows}, {'missing'})
        self.assertTrue(functions.publish(value, str(target), helper=helper))
        self.assertEqual(destination.read_bytes(), b'# retained\n' + declarations)
        self.assertFalse(functions.publish(value, str(target), helper=helper))
        (target / 'dots/.zshrc').write_bytes(b'source "$HOME/vars"\n')
        self.assertEqual({s for _, s, _ in plan().rows}, {'unverified'})
        destination.unlink()
        destination.symlink_to(source / 'vars')
        self.assertFalse(plan().writes)
        with self.assertRaises(ValueError):
            functions.publish(value, str(target), helper=helper)

    def test_environment_conflict_guards_and_unselected_dependencies(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        source, target = self.observation_home(), self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        self.source_file(source, '.zshrc', b'ROOT="$HOME/test"\nDEST="$ROOT/bin"\nreadonly FIXED=one\n'
                         b'FIXED=two\nHISTSIZE="danger"\nplugins=(git)\n')
        value = functions.observe.observe(str(source), helper, aliases=True, independent=True, environment=True).snapshot
        self.assertNotIn('plugins', {r['key'] for r in value._value['items']})
        def plan(chosen):
            return functions.plan(functions.state.select(value, [r['id'] for r in value._value['items'] if r['key'] in chosen]),
                                  str(target), helper=helper)
        self.assertEqual([s for _, s, _ in plan({'DEST'}).rows], ['unverified'])
        self.assertEqual({s for _, s, _ in plan({'ROOT', 'DEST'}).rows}, {'missing'})
        self.assertFalse(plan({'FIXED'}).writes)
        self.assertEqual(plan({'HISTSIZE'}).rows[0][1], 'unverified')
        self.source_file(source, '.zshenv', b'[[ -o interactive ]] && export GUARDED_VAR=x\nexport ALWAYS="$GUARDED_VAR"\n')
        guarded = functions.observe.observe(str(source), helper, aliases=True, independent=True, environment=True).snapshot
        chosen = functions.state.select(guarded, [r['id'] for r in guarded._value['items'] if r['key'] in ('GUARDED_VAR', 'ALWAYS')])
        self.assertEqual({r['key']: s for r, s, _ in functions.plan(chosen, str(target), helper=helper).rows},
                         {'GUARDED_VAR': 'missing', 'ALWAYS': 'unverified'})
        self.source_file(target, '.zshrc', b'# managed by fixture\n')
        self.assertFalse(plan({'ROOT'}).writes)
        self.assertEqual(plan({'ROOT'}).rows[0][2], 'managed_source_prerequisite')
        with self.assertRaises(functions.client.Invalid):
            functions.publish(value, str(target), helper=helper, cancelled=lambda: True)
        self.source_file(source, '.zprofile', b'export NVM_DIR="$HOME/.nvm"\n')
        self.source_file(target, '.zshrc', b'. "$NVM_DIR/nvm.sh" --no-use\n')
        bindings = functions.observe.observe(str(source), helper, aliases=True, independent=True, environment=True).snapshot
        directory = functions.state.select(bindings, [r['id'] for r in bindings._value['items'] if r['key'] == 'NVM_DIR'])
        check = functions.plan(directory, str(target), helper=helper)
        self.assertEqual([(s, reason) for _, s, reason in check.rows], [('unverified', 'dependency_prerequisite')])
        self.assertFalse(check.writes)
        self.source_file(target, '.zprofile', b'export NVM_DIR="$HOME/.nvm"\n')
        self.assertEqual([s for _, s, _ in functions.plan(directory, str(target), helper=helper).rows], ['matching'])

    def test_partial_selection_dependency_matrix(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        root = b'export BASE="$HOME/tools"\n'
        derived = b'BIN="$BASE/bin"\n'
        use = b'path=("$BIN" $path)\n'
        retained = b"alias listing='pwd'\n"
        startup = self.source_file(home, '.zshrc', root + derived + use + retained)
        saved = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True).snapshot
        ids = {r['key']: r['id'] for r in saved._value['items']}
        for keys, initial, expected in (
                (['listing'], root + derived + use, ['missing']),
                (['BIN', 'path'], root + retained, ['missing', 'missing']),
                (['path'], root + derived + retained, ['missing']),
                (['path'], root + derived + use + retained, ['matching']),
                (['path'], derived + retained, ['unverified']),
                (['path'], root.replace(b'tools', b'other') + derived + retained, ['unverified']),
                (['BIN'], root + use + retained, ['missing'])):
            with self.subTest(keys=keys, state=initial):
                startup.write_bytes(initial)
                value = functions.state.select(saved, [ids[k] for k in keys])
                self.assertEqual(set(value._payloads), {functions.state.DEFINITIONS})
                self.assertEqual(functions.state.encode(functions.state.select(value, [ids[k] for k in keys])),
                                 functions.state.encode(value))
                plan = functions.plan(value, str(home), helper=helper)
                self.assertEqual(sorted(s for _, s, _ in plan.rows), expected)
                self.assertEqual(startup.read_bytes(), initial)
                if 'unverified' in expected:
                    self.assertFalse(plan.writes)
                    with self.assertRaises(ValueError):
                        functions.publish(value, str(home), helper=helper)
                else:
                    self.assertEqual(functions.publish(value, str(home), helper=helper, expected=plan.evidence),
                                     'missing' in expected)
                    self.assertEqual(startup.read_bytes(), root + derived + use + retained)
                    stat_before = startup.stat()
                    again = functions.plan(value, str(home), helper=helper)
                    self.assertTrue(all(s == 'matching' for _, s, _ in again.report_rows(compare=True)))
                    self.assertFalse(functions.publish(value, str(home), helper=helper, expected=again.evidence))
                    self.assertEqual((stat_before.st_ino, stat_before.st_mtime_ns),
                                     (startup.stat().st_ino, startup.stat().st_mtime_ns))

    def test_physical_occurrence_and_dependency_publication_order(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        prefix, suffix = b'export PATH="$HOME/bin:$PATH"\n', b'export PATH="/bin"\n'
        producer, consumer = b'BASE=one\n', b'VALUE="$BASE"\n'
        source = b'source "$HOME/vars"\n'
        startup = self.source_file(home, '.zshrc', source + prefix + suffix + consumer)
        leaf = self.source_file(home, 'vars', producer)
        def capture():
            return functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True).snapshot
        value = capture()
        startup.write_bytes(source + suffix + consumer)
        leaf.write_bytes(b'')
        initial = functions.plan(value, str(home), helper=helper)
        facts = {functions.content(value, r): (s, p) for r, s, p in initial.report_rows(compare=True)}
        self.assertEqual(facts, {producer.strip(): ('missing', 'add'), prefix.strip(): ('missing', 'add'),
                                 suffix.strip(): ('matching', 'preserve'), consumer.strip(): ('unverified', 'dependency_prerequisite')})
        self.assertIn(('VALUE', 'pending'), [(r['key'], s) for r, s, _ in initial.report_rows(compare=False)])
        # The consumer already exists. Now remove it to exercise cross-file publication order.
        startup.write_bytes(source + suffix)
        initial = functions.plan(value, str(home), helper=helper)
        self.assertEqual(list(initial.writes), ['vars', '.zshrc'])
        self.assertTrue(functions.publish(value, str(home), helper=helper, expected=initial.evidence))
        self.assertEqual(startup.read_bytes(), source + prefix + suffix + consumer)
        self.assertFalse(functions.publish(value, str(home), helper=helper))
        startup.write_bytes(prefix * 2)
        repeated = capture()
        startup.write_bytes(prefix)
        plan = functions.plan(repeated, str(home), helper=helper)
        self.assertEqual({s for _, s, _ in plan.rows}, {'unverified'})
        self.assertFalse(plan.writes)

    def test_historical_partial_absence_and_selection_evidence_integrity(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        before = b'eval "$(fixturetool init zsh)"\nexport PATH="$HOME/bin:$PATH"\n'
        variable = b'export MY_BIN="$HOME/tools"\n'
        startup = self.source_file(home, '.zshrc', before + b'# capture-only separator\n' + variable)
        saved = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True).snapshot
        key = next(r['id'] for r in saved._value['items'] if r['key'] == 'MY_BIN')
        narrowed = functions.state.select(saved, [key])
        wire, files = functions.state.encode(narrowed)
        self.assertEqual(files[functions.state.DEFINITIONS], variable.strip())
        self.assertNotIn(b'$HOME/bin', wire)
        self.assertEqual(narrowed._value['required_contracts']['selection-evidence'], 1)
        legacy = copy.deepcopy(narrowed._value)
        del legacy['selection_evidence'], legacy['required_contracts']['selection-evidence']
        old = functions.state.decode(functions.state.MAGIC2 + json.dumps(legacy).encode(), files)
        startup.write_bytes(before)
        plan = functions.plan(old, str(home), helper=helper)
        self.assertEqual(list(plan.report_rows(compare=True))[0][1:], ('missing', 'preserve'))
        self.assertEqual(list(plan.report_rows(compare=False))[0][1:], ('unverified', 'source_prerequisite'))
        self.assertFalse(plan.writes)
        for tamper in ('contract', 'range', 'script'):
            bad = copy.deepcopy(narrowed._value)
            witnesses = bad['selection_evidence']['declarations']
            first = next(iter(witnesses))
            if tamper == 'contract':
                del bad['required_contracts']['selection-evidence']
            elif tamper == 'range':
                witnesses[first]['offset'] = witnesses[first]['size']
            else:
                witnesses['shell-script:' + '0' * 64] = witnesses.pop(first)
            with self.subTest(tamper=tamper), self.assertRaises(functions.state.Invalid):
                functions.state.decode(functions.state.MAGIC2 + json.dumps(bad).encode(), files)
        self.assertTrue(functions.plan(narrowed, str(home), helper=helper).writes)
        # When a historical reference really does attest the reconstructed
        # bytes, its retained predecessor is independent evidence.
        startup.write_bytes(before + variable)
        exact = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True).snapshot
        single = functions.state.select(exact, [key])
        exact_manifest = copy.deepcopy(single._value)
        del exact_manifest['selection_evidence'], exact_manifest['required_contracts']['selection-evidence']
        old_exact = functions.state.decode(functions.state.MAGIC2 + json.dumps(exact_manifest).encode(), single._payloads)
        startup.write_bytes(before)
        self.assertTrue(functions.plan(old_exact, str(home), helper=helper).writes)
        startup.write_bytes(before + b'eval "$UNBOUNDED"\n')
        unqualified = functions.plan(old, str(home), helper=helper)
        self.assertEqual(list(unqualified.report_rows(compare=True))[0][1], 'unverified')
        self.assertFalse(unqualified.writes)
        startup.write_bytes(b'# managed by fixture\n')
        managed = functions.plan(narrowed, str(home), helper=helper)
        self.assertEqual(list(managed.report_rows(compare=False))[0][1:], ('unverified', 'managed_source_prerequisite'))
        self.assertEqual(list(managed.report_rows(compare=True))[0][1], 'missing')
        self.assertFalse(managed.writes)
        # Historical narrow mixed archives still carry enough B4 evidence
        # for independent definitions, including an opaque script invocation.
        commands = b"alias run_task='\"$HOME/Scripts/task\"'\nhello() { :; }\n"
        startup.write_bytes(before + b'# capture-only separator\n' + variable + commands)
        full = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True).snapshot
        selected = functions.state.select(full, [r['id'] for r in full._value['items'] if r['kind'] != 'path-operation'])
        manifest = copy.deepcopy(selected._value)
        del manifest['selection_evidence'], manifest['required_contracts']['selection-evidence']
        old_mixed = functions.state.decode(functions.state.MAGIC2 + json.dumps(manifest).encode(), selected._payloads)
        startup.write_bytes(before)
        plan = functions.plan(old_mixed, str(home), helper=helper)
        self.assertEqual(plan.skipped, {key})
        self.assertEqual({r['kind']: s for r, s, _ in plan.rows},
                         {'variable': 'unverified', 'alias': 'missing', 'function': 'missing'})
        self.assertTrue(functions.publish(old_mixed, str(home), helper=helper, expected=plan.evidence))
        self.assertEqual(startup.read_bytes(), before + commands)
        self.assertFalse((home / 'Scripts/task').exists())
        after = functions.plan(old_mixed, str(home), helper=helper)
        self.assertEqual({r['kind']: s for r, s, _ in after.rows},
                         {'variable': 'unverified', 'alias': 'matching', 'function': 'matching'})
        self.assertFalse(after.writes)

    def test_narrow_bindings_across_source_visits_and_defaults(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        load = b'source "$HOME/settings"\n'
        profile = self.source_file(home, '.zprofile', b'UNRELATED=yes\n' + load)
        binding = self.source_file(home, 'settings', b'ROOT=old\nROOT=\n')
        unrelated = self.source_file(home, '.zshrc', b"alias unused='pwd'\n")
        startup = self.source_file(home, '.zlogin', b'VALUE="${ROOT:-default}/$ROOT"\n')
        def capture():
            full = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True).snapshot
            key = next(r['id'] for r in full._value['items'] if r['key'] == 'VALUE')
            return functions.state.select(full, [key])
        value = capture()
        unrelated.unlink()
        profile.write_bytes(load)
        startup.write_bytes(b'')
        plan = functions.plan(value, str(home), helper=helper)
        self.assertEqual([(s, p) for _, s, p in plan.rows], [('missing', 'add')])
        self.assertEqual(list(plan.writes), ['.zlogin'])
        self.assertTrue(functions.publish(value, str(home), expected=plan.evidence, helper=helper))
        self.assertFalse(functions.publish(value, str(home), helper=helper))
        binding.write_bytes(b'ROOT=old\nROOT=different\n')
        self.assertEqual(functions.plan(value, str(home), helper=helper).rows[0][1:], ('unverified', 'dependency_prerequisite'))
        binding.write_bytes(b'unset ROOT\n')
        # An optional read of the same name does not discharge a required read.
        self.assertEqual(functions.plan(capture(), str(home), helper=helper).rows[0][1:],
                         ('unverified', 'dependency_prerequisite'))
        for expression in (b'${ROOT:-fallback}', b'${ROOT-fallback}', b'${ROOT:+value}', b'${ROOT+value}'):
            startup.write_bytes(b'VALUE="' + expression + b'"\n')
            self.assertEqual(functions.plan(capture(), str(home), helper=helper).rows[0][1:], ('matching', 'preserve'))

    def test_shifted_existing_declarations_in_narrow_post_restore_check(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        login = b'export FIXTURE_LOGIN=ready\n'
        later = b'eval "$(fixturetool init zsh)"\n'
        preceding = b'export PATH="$HOME/bin:$PATH"\n'
        binding = b'export FIXTURE_BIN="$HOME/tools"\n'
        use = b'export PATH="$FIXTURE_BIN:$PATH"\n'
        comment = b'# capture-only marker\n'
        profile = self.source_file(home, '.zprofile', comment + login)
        rc = self.source_file(home, '.zshrc', later + preceding + comment + binding + use)
        saved = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True).snapshot
        ids = [r['id'] for r in saved._value['items'] if functions.content(saved, r) != preceding.strip()]
        narrow = functions.state.select(saved, ids)
        # The historical format retained selected bytes and whole-file hashes,
        # without receipts for the omitted preceding PATH operation.
        manifest = copy.deepcopy(narrow._value)
        del manifest['selection_evidence'], manifest['required_contracts']['selection-evidence']
        historical = functions.state.decode(functions.state.MAGIC2 + json.dumps(manifest).encode(), narrow._payloads)

        def check(value):
            plan = functions.plan(value, str(home), helper=helper)
            self.assertFalse(plan.writes)
            return {r['key']: (s, reason) for r, s, reason in plan.report_rows(compare=True)}

        match, unknown = ('matching', 'preserve'), ('unverified', 'source_prerequisite')
        profile.write_bytes(login)
        rc.write_bytes(later + preceding + binding + use)
        self.assertEqual(check(historical), dict(FIXTURE_LOGIN=match, FIXTURE_BIN=unknown, PATH=unknown))
        self.assertEqual(check(narrow), dict(FIXTURE_LOGIN=match, FIXTURE_BIN=match, PATH=match))
        rc.write_bytes(later + binding + use)
        self.assertEqual(check(narrow)['PATH'], ('unverified', 'dependency_prerequisite'))
        rc.write_bytes(b'eval "$DYNAMIC"\n' + preceding + binding + use)
        self.assertEqual(check(historical)['FIXTURE_LOGIN'], unknown)
        rc.write_bytes(later + preceding + binding + use)
        profile.write_bytes(later + login)
        self.assertEqual(check(historical)['FIXTURE_LOGIN'], unknown)
        profile.write_bytes(b'export FIXTURE_LOGIN=changed\n')
        self.assertEqual(check(historical)['FIXTURE_LOGIN'], ('differing', 'target_conflict'))
        profile.write_bytes(b'# declaration absent\n')
        self.assertEqual(check(historical)['FIXTURE_LOGIN'], ('missing', 'preserve'))

    def test_environment_cross_stage_and_narrowed_bindings(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        self.source_file(home, '.zprofile', b'eval "$(brew shellenv)"\nexport LOGIN_MARK=ready\n')
        preceding = b'export PATH="$HOME/tools:$PATH"\n'
        binding = b'export TOOL_BIN="$HOME/bin"\n'
        use = b'export PATH="$TOOL_BIN:$PATH"\n'
        rc = self.source_file(home, '.zshrc', b'eval "$(other-init)"\n' + preceding + binding + use)
        def observe():
            return functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True).snapshot
        saved = observe()
        def select(raw, value=saved):
            return functions.state.select(value, [r['id'] for r in value._value['items']
                                                  if functions.content(value, r) == raw.strip()])
        def inspect(value):
            plan = functions.plan(value, str(home), helper=helper)
            self.assertFalse(plan.writes)
            return [(s, p) for _, s, p in plan.rows]
        matched = [('matching', 'preserve')]
        for raw in (b'export LOGIN_MARK=ready', preceding, binding, use):
            self.assertEqual(inspect(select(raw)), matched)
        # The same spelling on a changed target lacks the archived physical evidence.
        rc.write_bytes(preceding + binding.replace(b'/bin', b'/elsewhere') + use)
        self.assertEqual(inspect(select(use)), [('unverified', 'dependency_prerequisite')])
        rc.write_bytes(preceding + use + binding)
        self.assertEqual(inspect(select(use)), [('unverified', 'dependency_prerequisite')])
        rc.write_bytes(preceding + use)
        self.assertEqual(inspect(select(use)), [('unverified', 'dependency_prerequisite')])
        rc.write_bytes(preceding + binding + b'eval "$(other-init)"\n' + use)
        self.assertEqual(inspect(select(use, observe())), [('unverified', 'dependency_prerequisite')])
        rc.write_bytes(b'[[ -o login ]] && ' + binding + use)
        self.assertEqual(inspect(select(use, observe())), [('unverified', 'dependency_prerequisite')])
        rc.write_bytes(binding + b'unset TOOL_BIN\n' + use)
        self.assertEqual(inspect(select(use, observe())), [('unverified', 'dependency_prerequisite')])

    def test_partial_tail_requires_anchors_dependency_order_and_safe_destination(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        init = b'eval "$(fixturetool init zsh)"\n'
        earlier = b'export PATH="$HOME/bin:$PATH"\n'
        option = b'setopt interactivecomments\n'
        binding = b'export FIXTURE_BIN="$HOME/tools"\n'
        use = b'export PATH="$FIXTURE_BIN:$PATH"\n'
        original = init + earlier + option
        rc = self.source_file(home, '.zshrc', original + b'# selected tail\n' + binding + use)
        saved = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True).snapshot
        def inspect(value=saved):
            plan = functions.plan(value, str(home), helper=helper)
            return plan, {functions.content(value, r): (s, reason) for r, s, reason in plan.rows}
        rc.write_bytes(original)
        paths = functions.state.select(saved, [r['id'] for r in saved._value['items'] if r['kind'] == 'path-operation'])
        plan, rows = inspect(paths)
        self.assertEqual(rows[earlier.strip()], ('matching', 'preserve'))
        self.assertEqual(rows[use.strip()], ('unverified', 'dependency_prerequisite'))
        self.assertFalse(plan.writes)
        rc.write_bytes(original + use + binding)
        plan, rows = inspect()
        self.assertEqual(rows[earlier.strip()], ('matching', 'preserve'))
        self.assertEqual(rows[use.strip()][0], 'unverified')
        self.assertFalse(plan.writes)
        for raw in (earlier + init + option, original + b'eval "$DYNAMIC"\n',
                    original + b'setopt SH_WORD_SPLIT\n', b'# externally managed by fixture\n' + original):
            rc.write_bytes(raw)
            plan, rows = inspect()
            self.assertEqual(rows[binding.strip()][0], 'unverified')
            self.assertFalse(plan.writes)
        rc.write_bytes(original)
        profile = self.source_file(home, '.zprofile', b'export PROFILE_BASE=yes\n')
        profile_base = profile.read_bytes()
        for declaration in (b'export ONE=a TWO=b', b'export FIXTURETOOL_CONFIG=relative',
                            b'export PATH="$HOME/other:$PATH"'):
            profile.write_bytes(profile_base + declaration + b'\n')
            captured = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True).snapshot
            profile.write_bytes(profile_base)
            plan, rows = inspect(captured)
            self.assertEqual(rows[declaration][0], 'unverified')
            self.assertFalse(plan.writes)
        rc.chmod(0o666)
        self.assertFalse(inspect()[0].writes)

    def test_homebrew_initializer_restore_presentation(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        source, target = self.observation_home(), self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        self.source_file(source, '.zprofile', b'eval "$(brew shellenv)"\n')
        path = b'export PATH="$HOME/bin:$PATH"\n'
        self.source_file(source, '.zshrc', path)
        saved = functions.observe.observe(str(source), helper, aliases=True, independent=True, environment=True).snapshot
        metadata = functions.state.environment.requirement_details(saved)
        brew = next(row for row in saved._value['items'] if row['kind'] == 'initializer')
        self.assertEqual((metadata[brew['id']]['context'], metadata[brew['id']]['origin']), ('Login shells', 'the Zsh login profile'))
        # Supply the independently enrolled prefix and reviewed release of a synthetic
        # installation. Keep all file, byte, permission and freshness checks inside it.
        with tempfile.TemporaryDirectory(prefix='b5-brew-', dir='/private/tmp') as directory:
            prefix = Path(directory)
            files = [self.source_file(prefix, 'bin/brew', b'#!/bin/bash\nexit 99\n'),
                     self.source_file(prefix, 'Library/Homebrew/brew.sh', b'# dispatcher\n'),
                     self.source_file(prefix, 'Library/Homebrew/cmd/shellenv.sh', b'# shellenv\n')]
            files[0].chmod(0o700)
            release = tuple(hashlib.sha256(f.read_bytes()).hexdigest() for f in files)
            stamp = functions.providers._stamp
            def fixture_stamp(file, evidence, **options):
                return file.lstat() if file in prefix.parents else stamp(file, evidence, **options)
            with patch.object(functions.providers, '_prefixes', return_value=[prefix]), \
                    patch.object(functions.providers, '_stamp', fixture_stamp), \
                    patch.object(functions.providers, 'BREW_RELEASES', {release: ((), False)}):
                plan = functions.plan(saved, str(target), helper=helper)
                self.assertEqual({status for _, status, _ in plan.rows}, {'missing'}, plan.rows)
                self.assertFalse((target / '.zprofile').exists())
                self.assertTrue(functions.publish(saved, str(target), helper=helper, expected=plan.evidence))
                self.assertEqual((target / '.zprofile').read_text(), f'eval "$({files[0]} shellenv zsh)"\n')
                self.assertEqual((target / '.zshrc').read_bytes(), path)
                self.assertEqual({s for _, s, _ in functions.plan(saved, str(target), helper=helper).rows}, {'matching'})
                self.assertFalse(functions.publish(saved, str(target), helper=helper))
                # Recapture the qualified absolute launcher alongside bounded
                # partial interactive startup and an externally managed alias.
                self.source_file(target, 'aliases', b"# managed by fixture\nalias listing='pwd'\n")
                self.source_file(target, '.zshrc', b'eval "$(other-init)"\n' + path +
                                 b'source "$HOME/aliases"\nsetopt AUTO_CD\n')
                mixed = functions.observe.observe(str(target), helper, aliases=True, independent=True,
                                                  environment=True).snapshot
                matched = functions.plan(mixed, str(target), helper=helper)
                self.assertEqual({r['kind']: s for r, s, _ in matched.rows},
                                 {'alias': 'matching', 'initializer': 'matching', 'path-operation': 'matching'})
                self.assertFalse(matched.writes)
                profile = target / '.zprofile'
                launcher = profile.read_bytes()
                # A later interactive init stays outside the login-stage lookup.
                # Reconstruct the selected append without copying its QA comment.
                rc = target / '.zshrc'
                interactive = b'eval "$(prompt-tool init zsh)"\n' + path + b'setopt interactivecomments\n'
                rc.write_bytes(interactive)
                login = b'export FIXTURE_LOGIN=yes\n'
                profile.write_bytes(launcher + b'# capture-only comment\n' + login)
                captured = functions.observe.observe(str(target), helper, aliases=True, independent=True, environment=True).snapshot
                profile.write_bytes(launcher)
                partial = functions.plan(captured, str(target), helper=helper)
                self.assertEqual({r['kind']: s for r, s, _ in partial.rows},
                                 {'initializer': 'matching', 'path-operation': 'matching', 'variable': 'missing'})
                self.assertEqual(partial.writes, {'.zprofile': launcher + login})
                self.assertTrue(functions.publish(captured, str(target), helper=helper, expected=partial.evidence))
                self.assertEqual(rc.read_bytes(), interactive)
                self.assertEqual(profile.read_bytes(), launcher + login)
                self.assertFalse(functions.publish(captured, str(target), helper=helper))
                rc.write_bytes(b'eval "$(other-init)"\n' + path + b'source "$HOME/aliases"\nsetopt AUTO_CD\n')
                profile.write_bytes(b'eval "$(other-init)"\n' + launcher)
                uncertain = functions.observe.observe(str(target), helper, aliases=True, independent=True,
                                                      environment=True).snapshot
                checked = functions.plan(uncertain, str(target), helper=helper)
                self.assertEqual(next((s, p) for r, s, p in checked.rows if r['kind'] == 'initializer'),
                                 ('unverified', 'source_prerequisite'))
                self.assertFalse(checked.writes)
                profile.write_bytes(launcher)
                files[1].write_bytes(b'# unreviewed\n')
                observed = functions.plan(mixed, str(target), helper=helper)
                self.assertEqual({r['kind']: (s, p) for r, s, p in observed.rows},
                                 {'initializer': ('unverified', 'tool_observation_prerequisite'),
                                  'path-operation': ('matching', 'preserve'), 'alias': ('matching', 'preserve')})
                self.assertFalse(observed.writes)

    def test_activation_scope_with_unverified_provider_and_incomplete_source(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        self.source_file(home, '.zprofile', b'eval "$(/opt/homebrew/bin/brew shellenv zsh)"\n')
        startup = b"alias listing='pwd'\n" + b'export PATH="$HOME/bin:$PATH"\nsetopt AUTO_CD\n'
        rc = self.source_file(home, '.zshrc', startup)
        saved = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True).snapshot
        with patch.object(functions.providers, '_prefixes', return_value=[]):
            checked = functions.plan(saved, str(home), helper=helper)
            self.assertEqual(checked.observed.codes, ('unsupported_context',))
            self.assertEqual(checked.coverage, 'information')
            self.assertEqual({r['kind']: (s, p) for r, s, p in checked.rows},
                             {'alias': ('matching', 'preserve'), 'path-operation': ('matching', 'preserve'),
                              'initializer': ('unverified', 'tool_missing_prerequisite')})
            rc.write_bytes(startup.replace(b"'pwd'", b"'dirs'"))
            changed = functions.plan(saved, str(home), helper=helper)
            self.assertEqual(changed.coverage, 'information')
            self.assertIn(('alias', 'differing'), [(r['kind'], s) for r, s, _ in changed.rows])
            rc.write_bytes(b'source "$HOME/missing"\n' + startup)
            incomplete = functions.plan(saved, str(home), helper=helper)
            self.assertIn('source_unresolved', incomplete.observed.codes)
            self.assertEqual(incomplete.coverage, 'partial')
            self.assertFalse(incomplete.writes)
            path = functions.state.select(saved, [r['id'] for r in saved._value['items'] if r['kind'] == 'path-operation'])
            missing = functions.plan(path, str(self.observation_home()), helper=helper)
            self.assertEqual(missing.coverage, 'information')
            self.assertEqual([s for _, s, _ in missing.rows], ['missing'])

    def test_mixed_conformity_in_partial_and_managed_sources(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        home = self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        path = b'export PATH="$HOME/.local/bin:$PATH"\n'
        startup = b'eval "$(other-init)"\n' + path + b'portable() { :; }\nsource "$HOME/aliases"\nsetopt AUTO_CD\n'
        rc = self.source_file(home, '.zshrc', startup)
        original = b"# managed by fixture\nalias listing='pwd'\n"
        leaf = self.source_file(home, 'aliases', original)
        observation = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True)
        self.assertEqual(observation.codes, ('unsupported_context',))
        mixed = observation.snapshot
        definitions = functions.state.select(mixed, [r['id'] for r in mixed._value['items'] if r['kind'] in ('alias', 'function')])
        self.assertEqual((definitions._value['schema'], mixed._value['schema']), (1, 2))

        def inspect(saved=mixed):
            plan = functions.plan(saved, str(home), helper=helper)
            self.assertFalse(plan.writes)
            return {r['kind']: (s, p) for r, s, p in plan.rows}

        match = ('matching', 'preserve')
        self.assertEqual(inspect(definitions), {'alias': match, 'function': match})
        self.assertEqual(inspect(), {'alias': match, 'function': match, 'path-operation': match})
        leaf.write_bytes(original.replace(b'pwd', b'dirs'))
        self.assertEqual(inspect(), {'alias': ('differing', 'target_conflict'), 'function': match, 'path-operation': match})
        leaf.write_bytes(b'# managed by fixture\n')
        self.assertEqual(inspect()['alias'], ('unverified', 'managed_source_prerequisite'))
        with self.assertRaises(functions.base.Invalid):
            functions.publish(mixed, str(home), helper=helper)
        self.assertEqual(leaf.read_bytes(), b'# managed by fixture\n')
        leaf.write_bytes(original)
        rc.write_bytes(startup.replace(path, b''))
        self.assertEqual(inspect()['path-operation'], ('unverified', 'source_prerequisite'))
        rc.write_bytes(startup + b'eval "$LATER_OVERRIDE"\n')
        self.assertEqual(set(inspect().values()), {('unverified', 'source_prerequisite')})
        late = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True).snapshot
        self.assertEqual(inspect(late)['path-operation'], ('unverified', 'source_prerequisite'))
        rc.write_bytes(startup)
        leaf.chmod(0o666)
        self.assertTrue(all(s == 'unverified' for s, _ in inspect().values()))
        leaf.chmod(0o600)
        leaf.write_bytes(b'portable() { :; }\n')
        rc.write_bytes(path + b'source "$HOME/aliases"\n' * 2)
        repeated = functions.observe.observe(str(home), helper, aliases=True, independent=True, environment=True).snapshot
        self.assertEqual(inspect(repeated), {'function': match, 'path-operation': match})
        for load in repeated._value['loads']:
            if load['parent'] is None:
                load['condition'] = 'conditional'
        self.assertEqual(inspect(repeated)['function'], ('unverified', 'source_prerequisite'))

    def test_environment_recovery_projection_and_insertion(self):
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        source, target = self.observation_home(), self.observation_home()
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        prefix = b'export PROJECT_ROOT="$HOME/projects"\n'
        middle = b'export BIN="$PROJECT_ROOT/bin"\npath+=("$BIN")\ntypeset -U PATH path\n'
        tail = b"alias listing='ls -la'\n"
        self.source_file(source, '.zshrc', prefix + middle + tail)
        self.source_file(source, '.zprofile', b'export LANG=en_US.UTF-8\n')
        original = self.source_file(target, '.zshrc', prefix + b'# target comment\n' + tail)
        value = functions.observe.observe(str(source), helper, aliases=True, independent=True, environment=True).snapshot
        self.assertEqual(len(value._value['items']), 6)
        def plan():
            return functions.plan(value, str(target), helper=helper)
        initial = plan()
        self.assertEqual(sorted(s for _, s, _ in initial.rows), ['matching'] * 2 + ['missing'] * 4, initial.rows)
        self.assertEqual(initial.writes['.zshrc'], prefix + b'# target comment\n' + middle + tail)
        self.assertTrue(functions.publish(value, str(target), helper=helper, expected=initial.evidence))
        self.assertEqual({s for _, s, _ in plan().rows}, {'matching'})
        before = original.stat()
        self.assertFalse(functions.publish(value, str(target), helper=helper))
        self.assertEqual((before.st_ino, before.st_mtime_ns), (original.stat().st_ino, original.stat().st_mtime_ns))
        original.write_bytes(original.read_bytes().replace(b'projects', b'other'))
        self.assertIn('differing', {s for _, s, _ in plan().rows})
        with self.assertRaisesRegex(ValueError, 'target_changed'):
            functions.publish(value, str(target), expected=initial.evidence, helper=helper)

    def test_environment_structural_capture_order_selection_and_integrity(self):
        home = self.observation_home()
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        self.source_file(home, '.zshenv', b'export LANG=en_US.UTF-8\n')
        self.source_file(home, '.zprofile', b'eval "$(/opt/homebrew/bin/brew shellenv zsh)"\n')
        self.source_file(home, '.zshrc', b'source "$HOME/paths"\nsource "$HOME/paths"\nsource "$HOME/ghp_privatefixture1234"\n')
        self.source_file(home, 'ghp_privatefixture1234', b'SHOULD_STAY_PRIVATE=yes\n')
        raw = (b'ROOT="$HOME/work"\nBIN="${ROOT:-fallback}/bin"\n'
               b'path=("$HOME/bin" $path)\npath+=("$HOME/bin")\n'
               b'export PATH=":$PATH::"\ntypeset -U path\ntypeset -U PATH\n'
               b'typeset -a tools=(git "two words" "")\ntypeset -A map=(build make test pytest)\n'
               b'typeset -i JOBS=8\nreadonly LOCK=value\nexport EMPTY=\nexport BARE\nunset PREVIOUS\n'
               b'export FIRST=one SECOND=two\n[[ -o interactive ]] && GUARDED=yes\n'
               b'NVM_DIR="$HOME/.nvm"\n[[ -s "$NVM_DIR/nvm.sh" ]] && . "$NVM_DIR/nvm.sh"\n'
               b"PREF='line one\nline two'\nLITERAL='$HOME'\n"
               b'unsafe() { LOCAL=hidden; }\nCOLOR=ghp_privatefixture1234\nBAD="${API_KEY:-x}"\n'
               b'COPIED="$COLOR/suffix"\nCHAIN=$COPIED\nMAP=(ghp_secretmarker shown)\n'
               b'badlist=(one ghp_privatefixture1234)\nBADURL=https://a:b@host\n'
               b'OPAQUE=$(touch should-not-execute)\n')
        self.source_file(home, 'paths', raw)
        _, value, payloads = self.observed(home, aliases=True, independent=True, environment=True)
        b5 = [i for i in value['items'] if i['kind'] in state.environment.KINDS]
        rows = {i['key']: i for i in b5}
        self.assertEqual({r['kind'] for r in b5}, set(state.environment.VARIABLE_KINDS))
        self.assertTrue({'ROOT','BIN','path','PATH','tools','map','JOBS','LOCK','EMPTY','BARE','PREVIOUS','FIRST',
                         'GUARDED','PREF','LITERAL','LANG','Homebrew'} <= set(rows), sorted(rows))
        self.assertFalse({'SECOND','LOCAL','COLOR','BAD','badlist','BADURL','OPAQUE','MAP','COPIED','CHAIN','SHOULD_STAY_PRIVATE'} & set(rows))
        self.assertNotIn('ghp_privatefixture', json.dumps(value))
        self.assertEqual(len(rows['ROOT']['loads']), 4)
        self.assertEqual(rows['GUARDED']['details']['intent']['guard'], 'interactive')
        self.assertEqual(rows['LITERAL']['details']['intent']['words'], [[['literal', '$HOME']]])
        self.assertEqual(len(rows['FIRST']['details']['intent']['members']), 2)
        self.assertEqual(len([i for i in b5 if i['key'] == 'path']), 3)
        self.assertTrue(any(d['owner'] == rows['BIN']['id'] and d['target']['id'] == rows['ROOT']['id'] for d in value['dependencies']))
        self.assertTrue(any(d['owner'] == rows['nvm']['id'] and d['target']['id'] == rows['NVM_DIR']['id'] for d in value['dependencies']))
        self.assertNotIn(b'privatefixture', payloads[state.DEFINITIONS])
        self.assertFalse((home / 'should-not-execute').exists())
        wire = state.MAGIC2 + json.dumps(value).encode()
        snap = state.decode(wire, payloads)
        with patch.object(functions.observe, 'observe') as target_observation:
            with self.assertRaises(ValueError):
                functions.plan(functions.state.decode(wire.replace(b'"schema": 2', b'"schema": 3'), payloads), str(home))
            target_observation.assert_not_called()
        for iid in (rows['BIN']['id'], rows['path']['id']):
            single = state.select(snap, [iid])
            self.assertEqual(len(single._value['items']), 1)
            self.assertEqual(single._value['dependencies'], [])
        forged = copy.deepcopy(value)
        next(i for i in forged['items'] if i['key'] == 'JOBS')['details']['intent']['words'] = []
        for data in (state.MAGIC2 + json.dumps(forged).encode(), state.MAGIC + json.dumps(value).encode()):
            with self.assertRaises(state.Invalid):
                state.decode(data, payloads)

    def test_older_parser_preserves_sourced_b4_inventory(self):
        home = self.observation_home()
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        self.source_file(home, '.zshrc', b'source "$HOME/commands"\n')
        self.source_file(home, 'commands', b'editor() { :; }\nexport EDITOR=nvim\n')
        helper = observer.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        parse = helper.parse
        def original_response(*args, **kwargs):
            response = json.loads(parse(*args, **kwargs))
            response.pop('statements')
            return json.dumps(response).encode()
        with patch.object(helper, 'parse', side_effect=original_response):
            result = observer.observe(str(home), helper, aliases=True, independent=True, environment=True)
        self.assertIn('environment_spans_unavailable', result.codes)
        self.assertEqual([(r['kind'], r['key']) for r in result.snapshot._value['items']], [('function', 'editor')])
        self.assertEqual(result.snapshot._value['schema'], 1)

    def test_complex_alias_qualification_and_sanitized_exclusions(self):
        home = self.observation_home()
        if not self.enforcing():
            self.skipTest('Requires enforced parser launch')
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        line = br"""alias pipe='printf "one\ntwo\n" | grep -F two'"""
        raw = (b'export OUTSIDE=scope\n' + line + b' # trailing comment\n'
               b'alias dynamic="$(touch should-never-run)"\nalias privatecmd=\'print --password=REDACT_ME\'\n'
               b'alias -g global_suffix="tail"\nalias same_line="pwd"; alias neighbor="ls"\n'
               b'if true; then\nalias conditional="pwd"\nfi\n')
        source = self.source_file(home, '.zshrc', raw)
        with patch.object(functions.capture, 'parser', return_value=helper), patch.dict(os.environ, HOME=str(home)):
            scan = functions.capture.Observation(ROOT)
        self.assertEqual([row['label'] for row in scan.entries()], ['pipe'])
        self.assertEqual(scan.public['excluded_aliases'], {'dynamic': 'literal_required', 'privatecmd': 'restricted_content',
                                                          'global_suffix': 'unsupported_mode', 'same_line': 'unsupported_position',
                                                          'neighbor': 'unsupported_position'})
        self.assertIn('alias_scope_unresolved', scan.public['codes'])
        self.assertNotIn('REDACT_ME', json.dumps(scan.public))
        self.source_file(home, '.zshrc', raw + b'source "$HOME/missing-bindings"\n')
        unresolved, missing, _ = self.observed(home, aliases=True, independent=True)
        self.assertIn('source_unresolved', unresolved.codes)
        self.assertFalse(missing['items'])
        source.write_bytes(raw)
        target = self.observation_home()
        path = self.source_file(target, '.zshrc', line.replace(b'grep -F two', b'grep -F one') + b'\n')
        for conflict in (path.read_bytes(), line + b'\n' + line + b'\n'):
            path.write_bytes(conflict)
            plan = functions.plan(scan.snapshot, str(target), helper=helper)
            self.assertFalse(plan.writes)
            self.assertFalse(any(status == 'matching' for _, status, _ in plan.rows))
            with self.assertRaises(ValueError):
                functions.publish(scan.snapshot, str(target), helper=helper)
            self.assertEqual(path.read_bytes(), conflict)
        path.unlink()
        path.symlink_to(source)
        self.assertFalse(functions.plan(scan.snapshot, str(target), helper=helper).writes)
        with self.assertRaises(ValueError):
            functions.publish(scan.snapshot, str(target), helper=helper)
        self.assertTrue(path.is_symlink())
        self.assertEqual(source.read_bytes(), raw)

    def test_mixed_definitions_shared_source_order_scripts_and_noop(self):
        initial, helper, source = self.function_restore_fixture()
        if not self.function_mode(initial, helper, source):
            return
        self.source_file(source, '.zshrc', b'source "$HOME/parts/commands"\n')
        raw = (b"alias listing='ls -la'\n" + b'complex() {\n for x in a b; do\n cat <<\'EOF\'\nUTF-8 \xc3\xa9\nEOF\n done\n}\n'
               + b"alias location='pwd'\nother() { :; }\n")
        self.source_file(source, 'parts/commands', raw)
        observed = functions.observe.observe(str(source), helper, aliases=True)
        self.assertEqual(observed.codes, ())
        self.assertEqual({r['kind'] for r in observed.snapshot._value['items']}, {'alias', 'function'})
        ids = [functions.state.identity('alias', 'listing'), functions.state.identity('function', 'complex')]
        value = functions.state.select(observed.snapshot, ids)
        with patch.object(functions.capture, 'parser', return_value=helper), patch.dict(os.environ, HOME=str(source)):
            selected_context = functions.capture.Observation(ROOT)
            selected_context.validate_script_paths(ids, ['Scripts/independent'])
            for path in ('.zshrc', 'parts/commands'):
                with self.assertRaises(functions.state.Invalid): selected_context.validate_script_paths(ids, [path])
            for command in (b'source', b'.'):
                self.source_file(source, 'parts/commands', raw.replace(b'ls -la', command + b' $HOME/Scripts/independent'))
                selected_context = functions.capture.Observation(ROOT)
                with self.assertRaises(functions.state.Invalid):
                    selected_context.validate_script_paths(ids, ['Scripts/independent'])
            self.source_file(source, 'parts/commands', raw)
        home = self.observation_home()
        self.source_file(home, '.zshrc', b'source "$HOME/parts/commands"\n')
        target = self.source_file(home, 'parts/commands', b"# preserved\nalias retained='pwd'\n")
        original = target.read_bytes()
        planned = functions.plan(value, str(home), helper=helper)
        self.assertEqual([(s, p) for _, s, p in planned.rows], [('missing', 'add')] * 2)
        self.assertEqual(target.read_bytes(), original)
        with patch.object(functions.sources, 'publish_content', wraps=functions.sources.publish_content) as publish:
            self.assertTrue(functions.publish(value, str(home), helper=helper, expected=planned.evidence))
            self.assertEqual(publish.call_count, 1)  # Both kinds share one source writer.
        ordered = sorted(value._value['items'], key=lambda r: r['details']['span'])
        self.assertEqual(target.read_bytes(), original + b''.join(functions.content(value, r) + b'\n' for r in ordered))
        stamp = (target.stat().st_ino, target.stat().st_mtime_ns)
        self.assertFalse(functions.publish(value, str(home), helper=helper))
        self.assertEqual((target.stat().st_ino, target.stat().st_mtime_ns), stamp)
        self.assertTrue(all(status == 'matching' for _, status, _ in functions.plan(value, str(home), helper=helper).rows))
        script = dict(path='Scripts/independent', text='#!/bin/sh\nprintf fixture\n', mode=0o700, managed=False)
        script['sha256'] = functions.state.digest(script['text'].encode())
        combined = functions.state.with_scripts(value, [script])
        combined_plan = functions.plan(combined, str(home), helper=helper)
        self.assertTrue(all(s in ('matching', 'missing') for _, s, _ in combined_plan.rows),
                        [(r['kind'], s, p) for r, s, p in combined_plan.rows])
        with self.assertRaisesRegex(functions.base.Invalid, 'script_consent_required'):
            functions.publish(combined, str(home), helper=helper)
        self.assertFalse((home / 'Scripts').exists())
        self.assertTrue(functions.publish(combined, str(home), helper=helper,
            approvals=[functions.state.legacy().script_id(script['path'])]))
        self.assertEqual((home / script['path']).read_bytes(), script['text'].encode())
        self.assertEqual((home / script['path']).stat().st_mode & 0o777, 0o700)
        self.assertEqual(target.read_bytes(), original + b''.join(functions.content(value, r) + b'\n' for r in ordered))
        target.write_bytes(original + b"alias listing='ls -l'\n")
        conflicting = target.read_bytes()
        with self.assertRaises(functions.base.Invalid): functions.publish(value, str(home), helper=helper)
        self.assertEqual(target.read_bytes(), conflicting)
        # Appending a missing alias after an already present selected Function
        # would reverse the saved declaration order and must remain blocked.
        target.write_bytes(original + functions.content(value, next(r for r in ordered if r['kind'] == 'function')) + b'\n')
        self.assertTrue(any(s == 'unverified' for _, s, _ in functions.plan(value, str(home), helper=helper).rows))
        target.write_bytes(original + b''.join(functions.content(value, r) + b'\n' for r in reversed(ordered)))
        self.assertTrue(all(s == 'unverified' for _, s, _ in functions.plan(value, str(home), helper=helper).rows))
        self.source_file(source, '.zshrc', b'source "$HOME/first"\nsource "$HOME/second"\n')
        self.source_file(source, 'first', b"alias listing='ls -la'\n")
        self.source_file(source, 'second', b'complex() { :; }\n')
        chained = functions.observe.observe(str(source), helper, aliases=True).snapshot
        self.source_file(home, '.zshrc', b'source "$HOME/second"\nsource "$HOME/first"\n')
        self.source_file(home, 'first', b"alias listing='ls -la'\n")
        self.source_file(home, 'second', b'complex() { :; }\n')
        self.assertTrue(all(s == 'unverified' for _, s, _ in functions.plan(chained, str(home), helper=helper).rows))
        self.source_file(source, '.zshrc', b"alias collision='pwd'\ncollision() { :; }\n")
        ambiguous = functions.observe.observe(str(source), helper, aliases=True)
        self.assertTrue(ambiguous.codes)
        self.assertEqual(ambiguous.snapshot._value['items'], [])

    def function_restore_fixture(self, definitions=None, path='.zshrc'):
        definitions = definitions or {'complex': b'complex() {\r\n for x in a b; do\n cat <<\'EOF\'\nprivate literal\nEOF\n done\n inner() { :; }\n}'}
        c = functions.state
        raw = b'\n'.join(definitions.values()) + b'\n'
        source = c.source_record(path, raw)
        loads = []
        for context in ('interactive', 'interactive-login'):
            row = dict(source=source['id'], parent=None, order=len(loads), context=context,
                       entry='zshrc', condition='unknown', site=None)
            row['id'] = c.load_identity(row); loads.append(row)
        items = []
        contents = {}
        for name, data in definitions.items():
            start = raw.index(data)
            item = dict(id=c.identity('function', name), kind='function', key=name, source=source['id'],
                loads=[r['id'] for r in loads], details=dict(span=[start, start + len(data)],
                body=[start + data.index(b'{'), start + len(data)], name=[start, start + len(name)], parser_profile='zsh-default-1'))
            items.append(item); contents[item['id']] = data
        value = c.assemble([source], loads, items, [], contents)
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        return value, helper, self.observation_home()

    def function_mode(self, value, helper, home):
        if self.enforcing():
            return True
        with patch.object(functions.observe.base, 'home_directory') as read:
            result = functions.plan(value, str(home), helper=helper)
            self.assertTrue(all((s, p) == ('unverified', 'functions_unavailable') for _, s, p in result.rows))
            self.assertEqual(result.writes, {})
            with self.assertRaises(functions.base.Invalid):
                functions.publish(value, str(home), helper=helper)
        read.assert_not_called()
        return False

    def test_functions_restore_exact_append_match_conflict_and_noop(self):
        value, helper, home = self.function_restore_fixture()
        if not self.function_mode(value, helper, home): return
        original = b'# unrelated UTF-8 \xc3\xa9\nother() { :; }\n'
        target = self.source_file(home, '.zshrc', original)
        before = (target.stat().st_ino, target.stat().st_mtime_ns)
        result = functions.plan(value, str(home), helper=helper)
        self.assertEqual([(s, p) for _, s, p in result.rows], [('missing', 'add')])
        self.assertEqual((target.stat().st_ino, target.stat().st_mtime_ns), before)
        self.assertTrue(functions.publish(value, str(home), helper=helper, expected=result.evidence))
        saved = functions.content(value, value._value['items'][0])
        self.assertEqual(target.read_bytes(), original + saved + b'\n')
        self.assertEqual(functions.plan(value, str(home), helper=helper).rows[0][1], 'matching')
        before = (target.stat().st_ino, target.stat().st_mtime_ns, list(home.iterdir()))
        self.assertFalse(functions.publish(value, str(home), helper=helper))
        self.assertEqual((target.stat().st_ino, target.stat().st_mtime_ns, list(home.iterdir())), before)
        target.write_bytes(b'complex() { print different; }\n')
        result = functions.plan(value, str(home), helper=helper)
        self.assertEqual(result.rows[0][1], 'differing')
        with self.assertRaises(functions.base.Invalid): functions.publish(value, str(home), helper=helper)
        self.assertEqual(target.read_bytes(), b'complex() { print different; }\n')

    def test_functions_restore_subset_and_existing_static_chain(self):
        value, helper, home = self.function_restore_fixture({'one': b'one() { :; }', 'two': b'two() { :; }'})
        if not self.function_mode(value, helper, home): return
        one = functions.state.select(value, [functions.state.identity('function', 'one')])
        self.assertTrue(functions.publish(one, str(home), helper=helper))
        self.assertEqual((home / '.zshrc').read_bytes(), b'one() { :; }\n')
        conflict = b'one() { print conflict; }\n'
        (home / '.zshrc').write_bytes(conflict)
        with self.assertRaises(functions.base.Invalid): functions.publish(value, str(home), helper=helper)
        self.assertEqual((home / '.zshrc').read_bytes(), conflict)
        two = functions.state.select(value, [functions.state.identity('function', 'two')])
        self.assertTrue(functions.publish(two, str(home), helper=helper))
        self.assertEqual((home / '.zshrc').read_bytes(), conflict + b'two() { :; }\n')
        source_home = self.observation_home()
        self.source_file(source_home, '.zshrc', b'source "$HOME/parts/leaf"\n')
        self.source_file(source_home, 'parts/leaf', b'leaf() { :; }\n')
        snapshot = functions.observe.observe(str(source_home), helper).snapshot
        destination = self.observation_home()
        self.assertEqual(functions.plan(snapshot, str(destination), helper=helper).rows[0][1:], ('missing', 'create'))
        self.assertFalse(list(destination.iterdir()))
        self.assertTrue(functions.publish(snapshot, str(destination), helper=helper))
        self.assertEqual((destination / '.zshrc').read_bytes(), functions.MANAGED_SOURCE)
        self.assertEqual((destination / functions.MANAGED_PATH).read_bytes(), functions.MANAGED_HEADER + b'leaf() { :; }\n')
        self.assertEqual(functions.plan(snapshot, str(destination), helper=helper).rows[0][1], 'matching')
        destination = self.observation_home()
        self.source_file(destination, '.zshrc', b'source "$HOME/parts/leaf"\n')
        self.source_file(destination, 'parts/leaf', b'# preserved\n')
        self.assertTrue(functions.publish(snapshot, str(destination), helper=helper))
        self.assertEqual((destination / 'parts/leaf').read_bytes(), b'# preserved\nleaf() { :; }\n')
        self.assertEqual(functions.plan(snapshot, str(destination), helper=helper).rows[0][1], 'matching')

    def test_original_definition_conformity_is_independent_of_publication_layout(self):
        _, helper, home = self.function_restore_fixture()
        if not self.enforcing():
            self.assert_functions_unavailable(home=home); return
        first = b"alias first='unavailable-tool --flag'"
        definition = b'portable() {\r\n print "exact UTF-8 \xc3\xa9"\r\n}'
        last = b"alias last='pwd'"
        self.source_file(home, '.zprofile', b'eval "$(unrelated-init)"\n')
        rc = self.source_file(home, '.zshrc', b'eval "$(unrelated-init)"\n' + first + b'\n' + definition +
                              b'\nsource "$HOME/leaf"\n' + last + b'\nsetopt AUTO_CD\n')
        leaf = self.source_file(home, 'leaf', definition + b'\n')
        value = functions.observe.observe(str(home), helper, aliases=True, independent=True).snapshot
        self.assertEqual(len(value._value['items']), 3)
        original = {p: (p.read_bytes(), p.stat().st_ino, p.stat().st_mtime_ns) for p in (rc, leaf)}
        plan = functions.plan(value, str(home), helper=helper)
        self.assertTrue(all((s, p) == ('matching', 'preserve') for _, s, p in plan.rows))
        self.assertEqual(plan.writes, {})
        self.assertEqual(plan.evidence, functions.plan(value, str(home), helper=helper).evidence)
        with patch.object(functions.sources, 'publish_content') as publish:
            self.assertFalse(functions.publish(value, str(home), helper=helper, expected=plan.evidence))
        publish.assert_not_called()
        self.assertEqual({p: (p.read_bytes(), p.stat().st_ino, p.stat().st_mtime_ns) for p in original}, original)
        # Freshness includes the equivalent occurrence omitted from the recipe.
        leaf.write_bytes(definition + b'\n# provenance changed\n')
        with self.assertRaisesRegex(functions.base.Invalid, 'target_changed'):
            functions.publish(value, str(home), helper=helper, expected=plan.evidence)
        leaf.write_bytes(b'portable() { print changed; }\n')
        conflicting = functions.plan(value, str(home), helper=helper)
        self.assertEqual(next(s for r, s, _ in conflicting.rows if r['kind'] == 'function'), 'differing')
        with self.assertRaises(functions.base.Invalid): functions.publish(value, str(home), helper=helper)

    def test_original_definition_conformity_rejects_overrides_order_and_unsafe_sources(self):
        _, helper, home = self.function_restore_fixture()
        if not self.enforcing():
            self.assert_functions_unavailable(home=home); return
        alias, definition = b"alias first='pwd'", b'portable() { :; }'
        raw = b'eval "$(unrelated-init)"\n' + alias + b'\n' + definition + b'\n'
        rc = self.source_file(home, '.zshrc', raw)
        value = functions.observe.observe(str(home), helper, aliases=True, independent=True).snapshot
        for changed in (raw.replace(b'portable() { :; }', b'portable() { print changed; }'),
                        raw.replace(alias + b'\n' + definition, definition + b'\n' + alias),
                        raw + b'source "$HOME/$dynamic"\n', raw + b'[[ -e leaf ]] && source leaf\n',
                        raw + b'eval "$DYNAMIC_OVERRIDE"\n', raw + b'unfunction portable\n',
                        raw + b"alias portable='pwd'\n", raw + b'source "$HOME/missing"\n',
                        raw + b'source "$HOME/.zshrc"\n'):
            rc.write_bytes(changed)
            with self.subTest(case=state.digest(changed)):
                plan = functions.plan(value, str(home), helper=helper)
                self.assertTrue(any(s in ('differing', 'unverified') for _, s, _ in plan.rows))
                self.assertEqual(plan.writes, {})
                with self.assertRaises(functions.base.Invalid): functions.publish(value, str(home), helper=helper)
                self.assertEqual(rc.read_bytes(), changed)
        rc.write_bytes(raw); rc.chmod(0o666)
        self.assertTrue(all(s == 'unverified' for _, s, _ in functions.plan(value, str(home), helper=helper).rows))
        rc.chmod(0o600)
        leaf = self.source_file(home, 'leaf', raw); rc.unlink(); rc.symlink_to(leaf)
        self.assertTrue(all(s == 'unverified' for _, s, _ in functions.plan(value, str(home), helper=helper).rows))
        # Moving a source command across a selected declaration changes global
        # order even though each file and each load chain retain their local order.
        rc.unlink(); leaf.write_bytes(definition + b'\n')
        edge = b'source "$HOME/leaf"\n'
        self.source_file(home, '.zshrc', alias + b'\n' + edge)
        value = functions.observe.observe(str(home), helper, aliases=True, independent=True).snapshot
        rc.write_bytes(edge + alias + b'\n')
        reordered = functions.plan(value, str(home), helper=helper)
        self.assertTrue(all(s == 'unverified' for _, s, _ in reordered.rows))
        self.assertEqual(reordered.writes, {})
        with self.assertRaises(functions.base.Invalid): functions.publish(value, str(home), helper=helper)
        rc.write_bytes(alias + b'\n' + edge)
        for load in value._value['loads']:
            load['condition'] = 'conditional'
        functions.state.encode(value)  # Valid future evidence, unsupported for B4 Restore.
        for destination in (home, self.observation_home()):
            conditional = functions.plan(value, str(destination), helper=helper)
            self.assertTrue(all(s == 'unverified' for _, s, _ in conditional.rows))
            self.assertEqual(conditional.writes, {})

    def test_functions_restore_unsafe_ambiguous_managed_and_unavailable(self):
        value, helper, home = self.function_restore_fixture()
        if not self.function_mode(value, helper, home): return
        target = self.source_file(home, '.zshrc', b'# safe\n')
        for raw in (b'# managed by fixture\n', b'source "$HOME/$dynamic"\n',
                    b'complex() { :; }\ncomplex() { :; }\n', b'broken() {', b'\xff'):
            with self.subTest(raw=raw):
                target.write_bytes(raw)
                result = functions.plan(value, str(home), helper=helper)
                self.assertIn(result.rows[0][1], ('unverified', 'differing'))
                with self.assertRaises(functions.base.Invalid): functions.publish(value, str(home), helper=helper)
                self.assertEqual(target.read_bytes(), raw)
                self.assertEqual(result.writes, {})
        target.write_bytes(b'# safe\n'); target.chmod(0o666)
        self.assertEqual(functions.plan(value, str(home), helper=helper).rows[0][1], 'unverified')
        target.chmod(0o600)
        leaf = self.source_file(home, 'leaf', b'# safe\n'); target.unlink(); target.symlink_to(leaf)
        self.assertEqual(functions.plan(value, str(home), helper=helper).rows[0][1], 'unverified')
        target.unlink(); os.link(leaf, target)
        self.assertEqual(functions.plan(value, str(home), helper=helper).rows[0][1], 'unverified')
        target.unlink()
        launch = functions.client._Task._launch
        def ignored(task):
            task.api.send(task.task, 'setLaunchRequirementData:', None,
                (functions.client.C.c_void_p,), (task.api.send(task.api.cls('NSData'), 'data'),))
            launch(task)
        with patch.object(functions.client._Task, '_launch', ignored), patch.object(functions.base, 'home_directory') as read:
            result = functions.plan(value, str(home), helper=helper)
            self.assertEqual(result.rows[0][1:], ('unverified', 'functions_unavailable'))
            self.assertEqual(result.writes, {})
        read.assert_not_called(); self.assertFalse(target.exists())

    def test_partial_startup_append_ownership_late_override_and_freshness(self):
        value, helper, home = self.function_restore_fixture({'portable': b'portable() { :; }'})
        if not self.function_mode(value, helper, home): return
        raw = b'eval "$(unrelated-init)"\nsource "$HOME/parts/leaf"\n'
        rc = self.source_file(home, '.zshrc', raw)
        leaf = self.source_file(home, 'parts/leaf', b'# managed by fixture\n')
        (leaf.parent / '.git').mkdir()
        def inspect():
            return functions.plan(value, str(home), helper=helper)
        original = inspect()
        self.assertEqual(set(original.writes), {'.zshrc'})
        leaf.write_bytes(b'# managed by changed fixture\n')
        with self.assertRaisesRegex(functions.base.Invalid, 'target_changed'):
            functions.publish(value, str(home), helper=helper, expected=original.evidence)
        login = self.source_file(home, '.zlogin', b'eval "$LATER_OVERRIDE"\n')
        self.assertEqual(inspect().writes, {})
        login.unlink()
        for changed in (raw + b'# managed by fixture\n', raw + b'source "$HOME/$unknown"\n',
                        raw + b"alias portable='pwd'\n"):
            rc.write_bytes(changed)
            self.assertEqual(inspect().writes, {})
        rc.write_bytes(raw)
        (home / '.chezmoiroot').touch()
        self.assertEqual(inspect().rows[0][1:], ('unverified', 'managed_source_prerequisite'))
        self.assertEqual(inspect().writes, {})
        self.assertEqual(rc.read_bytes(), raw)

        # Fallback may use its own file and direct integration while an unrelated
        # Git-managed source stays loaded. A managed integration file still blocks it.
        (home / '.chezmoiroot').unlink()
        source = self.observation_home()
        self.source_file(source, '.zshrc', b'source "$HOME/original/defs"\n')
        self.source_file(source, 'original/defs', b'portable() { :; }\n')
        value = functions.observe.observe(str(source), helper).snapshot
        rc.write_bytes(b'source "$HOME/parts/leaf"\n')
        self.assertEqual(set(inspect().writes), {'.zshrc', functions.MANAGED_PATH})
        rc.write_bytes(b'# managed by fixture\n' + rc.read_bytes())
        self.assertEqual(inspect().rows[0][1:], ('unverified', 'managed_source_prerequisite'))
        self.assertEqual(inspect().writes, {})

    def test_functions_restore_stale_cancelled_and_publication_races(self):
        value, helper, home = self.function_restore_fixture()
        if not self.function_mode(value, helper, home): return
        target = self.source_file(home, '.zshrc', b'# first\n')
        result = functions.plan(value, str(home), helper=helper)
        target.write_bytes(b'# changed\n')
        with self.assertRaisesRegex(functions.base.Invalid, 'target_changed'):
            functions.publish(value, str(home), helper=helper, expected=result.evidence)
        with self.assertRaisesRegex(functions.client.Invalid, 'cancelled'):
            functions.publish(value, str(home), helper=helper, cancelled=lambda: True)
        self.assertFalse(list(home.glob('.macseed-shell-*')))
        publish = functions.sources.publish_content
        def raced(*args, **options):
            target.write_bytes(b'# concurrent\n')
            return publish(*args, **options)
        with patch.object(functions.sources, 'publish_content', raced), self.assertRaises(functions.base.Invalid):
            functions.publish(value, str(home), helper=helper)
        self.assertEqual(target.read_bytes(), b'# concurrent\n')
        rename = functions.sources.rename
        def last_gap(a, source, b, destination, flag):
            if destination == '.zshrc': target.write_bytes(b'# last-gap competing writer\n')
            return rename(a, source, b, destination, flag)
        with patch.object(functions.sources, 'rename', last_gap), self.assertRaises(functions.base.PublicationUncertain):
            functions.publish(value, str(home), helper=helper)
        pending = list(home.glob('.macseed-shell-pending-*'))
        self.assertEqual(len(pending), 1)
        self.assertEqual((pending[0] / 'swap').read_bytes(), b'# last-gap competing writer\n')
        self.assertEqual(functions.plan(value, str(home), helper=helper).rows[0][1], 'unverified')

    def test_functions_restore_limits_forged_spans_and_dependencies(self):
        value, helper, home = self.function_restore_fixture({'simple': b'simple() { :; }'})
        if not self.function_mode(value, helper, home): return
        c = functions.state
        definitions = {'first': 'first() { print café; }'.encode(),
                       'second': b'second() { inner() { :; }; }'}
        pair, parser, destination = self.function_restore_fixture(definitions)
        joined = b'\n'.join(definitions.values())
        with patch.object(parser, 'parse', wraps=parser.parse) as parse:
            plan = functions.plan(pair, str(destination), helper=parser)
        self.assertEqual([call.args[0] for call in parse.call_args_list], [joined, joined + b'\n'])
        self.assertEqual(plan.writes, {'.zshrc': joined + b'\n'})
        self.assertEqual([s for _, s, _ in plan.rows], ['missing', 'missing'])
        # A valid first unit cannot attest a forged relative span in its sibling.
        bad = c.decode(*c.encode(pair))
        next(r for r in bad._value['items'] if r['key'] == 'second')['details']['body'][0] += 1
        c.encode(bad)
        plan = functions.plan(bad, str(destination), helper=parser)
        self.assertIn(('second', 'unverified', 'definition_invalid'), [(r['key'], s, p) for r, s, p in plan.rows])
        with self.assertRaises(functions.base.Invalid):
            functions.publish(bad, str(destination), helper=parser)
        # Together these bytes parse as one definition with a nested function.
        # Neither saved fragment is a complete unit on its own.
        split, split_parser, empty = self.function_restore_fixture(
            {'first': b'first() { :;', 'second': b'second() { :; }; }'})
        rejected = functions.plan(split, str(empty), helper=split_parser)
        self.assertEqual([s for _, s, _ in rejected.rows], ['unverified', 'unverified'])
        self.assertEqual(rejected.writes, {})
        self.assertFalse(list(empty.iterdir()))
        for failure in ('cancelled', 'process_cleanup_failed'):
            with patch.object(parser, 'parse', side_effect=functions.client.Invalid(failure)), \
                    self.assertRaisesRegex(functions.client.Invalid, failure):
                functions.plan(pair, str(destination), helper=parser)
        self.assertFalse(list(destination.iterdir()))
        self.source_file(destination, '.zshrc', joined + b'\n')
        matched = functions.plan(pair, str(destination), helper=parser)
        self.assertEqual([s for _, s, _ in matched.rows], ['matching', 'matching'])
        self.assertEqual(matched.writes, {})
        with patch.object(functions, 'PLAN_SECONDS', 0), patch.object(functions.base, 'home_directory') as read:
            result = functions.plan(value, str(home), helper=helper)
            self.assertEqual(result.rows[0][1:], ('unverified', 'observation_failed'))
            self.assertEqual(result.writes, {})
        read.assert_not_called()
        raw, payloads = c.encode(value)
        forged = c.decode(raw, payloads)
        forged._value['items'][0]['details']['body'][0] += 1
        c.encode(forged)  # Valid B1 bounds are not a structural parser receipt.
        result = functions.plan(forged, str(home), helper=helper)
        self.assertEqual(result.rows[0][1:], ('unverified', 'definition_invalid'))
        with self.assertRaises(functions.base.Invalid): functions.publish(forged, str(home), helper=helper)
        dependency = dict(owner=value._value['items'][0]['id'],
            target=dict(id=c.identity('function', 'helper'), kind='function', key='helper'),
            relation='calls', phase='invocation', evidence='unresolved', site=None)
        constrained = c.decode(raw, payloads); constrained._value['dependencies'] = [dependency]
        result = functions.plan(constrained, str(home), helper=helper)
        self.assertEqual(result.rows[0][1:], ('unverified', 'dependency_prerequisite'))
        self.assertEqual(result.writes, {})
        saved = functions.content(value, value._value['items'][0])
        prefix = b'#' + b'x' * (c.MAX_SOURCE - len(saved) - 3) + b'\n'
        target = self.source_file(home, '.zshrc', prefix)
        result = functions.plan(value, str(home), helper=helper)
        self.assertEqual(len(result.writes['.zshrc']), c.MAX_SOURCE)
        target.write_bytes(prefix + b'\n')
        result = functions.plan(value, str(home), helper=helper)
        self.assertEqual(result.rows[0][1], 'unverified'); self.assertEqual(result.writes, {})
        self.assertEqual(target.read_bytes(), prefix + b'\n')
        for limit, bound, raw in (('MAX_SOURCE_TOTAL', 20, b'# safe\n'),
                                  ('MAX_DECLARATIONS', 1, b'other() { :; }\n')):
            target.write_bytes(raw)
            with self.subTest(limit=limit), patch.object(c, limit, bound):
                result = functions.plan(value, str(home), helper=helper)
                self.assertEqual(result.rows[0][1:], ('unverified', 'observation_failed'))
                self.assertEqual(result.writes, {})
                with self.assertRaises(functions.base.Invalid): functions.publish(value, str(home), helper=helper)
            self.assertEqual(target.read_bytes(), raw)

    def test_functions_restore_rejects_candidate_load_shadowing_and_management(self):
        for name, raw, reason in (
                ('source', b'source() { :; }', 'source_prerequisite'),
                ('generated', b'generated() {\n# managed by fixture\n:;\n}', 'managed_source_prerequisite')):
            with self.subTest(name=name):
                value, helper, home = self.function_restore_fixture({name: raw})
                if not self.function_mode(value, helper, home): continue
                target = self.source_file(home, '.zshrc', b'# preserved\n')
                result = functions.plan(value, str(home), helper=helper)
                self.assertEqual(result.rows[0][1:], ('unverified', reason))
                self.assertEqual(result.writes, {})
                with self.assertRaises(functions.base.Invalid): functions.publish(value, str(home), helper=helper)
                self.assertEqual(target.read_bytes(), b'# preserved\n')
                self.assertFalse(list(home.glob('.macseed-shell-*')))

    def enforcing(self):
        if not hasattr(self, '_platform_enforced'):
            metadata = json.loads((self.package / 'build.json').read_bytes())
            requirement = base64.b64decode(metadata['binaries']['macseed-shell-parser']['launch']['requirement_data'])
            self._platform_enforced = launch_enforced(self, observer.client, requirement)
        return self._platform_enforced

    def assert_functions_unavailable(self, parser=None, source=b'f() { :; }', home=None, *, observe=True):
        self.assertFalse(self.enforcing(), 'unavailability cannot replace enforcing-platform assertions')
        parser = parser or observer.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        home = home or self.observation_home()
        # Fail-closed qualification always includes real parser and observer
        # entry points, not a skip or synthetic successful empty observation.
        actions = [lambda: parser.parse(source)]
        if observe:
            actions.append(lambda: observer.observe(str(home), parser))
        for action in actions:
            with patch.object(parser, '_run', wraps=parser._run) as transport, \
                    patch.object(observer.base, 'home_directory') as home_read, \
                    patch.object(observer.sources, 'file_state') as source_read, \
                    patch.object(observer.state, 'parser_response', wraps=observer.state.parser_response) as admission:
                with self.assertRaisesRegex(observer.client.Invalid, '^shell_observation_functions_unavailable$'):
                    action()
                self.assertEqual([(c.args[0], c.args[2]) for c in transport.call_args_list],
                                 [('/usr/bin/true', b'')] * 2)
                home_read.assert_not_called(); source_read.assert_not_called(); admission.assert_not_called()

    def observation_home(self):
        temporary = tempfile.TemporaryDirectory(prefix='functions-', dir=self.work)
        self.addCleanup(temporary.cleanup)
        return Path(temporary.name).resolve()

    def source_file(self, home, path, raw):
        target = home / path
        target.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        target.write_bytes(raw); target.chmod(0o600)
        return target

    def observed(self, home, **options):
        result = observer.observe(str(home), observer.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256), **options)
        encoded, payloads = observer.state.encode(result.snapshot)
        value = json.loads(encoded[len(observer.state.MAGIC):])
        self.assertEqual(observer.state.encode(observer.state.decode(encoded, payloads)), (encoded, payloads))
        return result, value, payloads

    def test_independent_declarations_with_realistic_initialization(self):
        home = self.observation_home()
        if not self.enforcing():
            self.assert_functions_unavailable(home=home)
            return
        definitions = [b"alias listing='ls -la'", b'del() {\n for x in a b; do\n cat <<\'EOF\'\nexact UTF-8 \xc3\xa9\nEOF\n done\n}',
                       b"alias external='unavailable-fixture-tool --flag'", b'vpncheck() { print "$UNAVAILABLE_VARIABLE"; }']
        raw = (b'eval "$(fixture-init)"\n' + b'\n'.join(definitions[:2]) + b'\nexport PATH="$HOME/bin:$PATH"\n'
               + b'\n'.join(definitions[2:]) + b'\nsetopt AUTO_CD\n[[ -e "$HOME/integration" ]] && source "$HOME/integration"\n')
        self.source_file(home, '.zshrc', raw)
        self.source_file(home, '.zprofile', b'eval "$(other-init)"\n')
        result, value, _ = self.observed(home, aliases=True, independent=True)
        self.assertEqual({r['key'] for r in value['items']}, {'listing', 'external', 'del', 'vpncheck'})
        self.assertEqual(result.codes, ('unsupported_context',))
        self.assertEqual(result._files['.zshrc']['status'], 'partial')
        self.assertEqual({s['path'] for s in value['sources']}, {'.zshrc'})
        self.assertNotIn('integration', result._files)  # Conditional source is not an invented edge.
        self.assertTrue(all(load['condition'] == 'unknown' for load in value['loads']))
        ordered = observer.state.declaration_order(result.snapshot)
        self.assertEqual([observer.state.content(result.snapshot, r) for r in ordered], definitions)
        # The normal target observer remains strict; only Capture opts into a
        # self-contained declaration recipe from a partially observed source.
        self.assertEqual(self.observed(home, aliases=True)[1]['items'], [])
        helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        snapshot = functions.state.decode(*observer.state.encode(result.snapshot))
        target = self.observation_home()
        self.assertTrue(functions.publish(snapshot, str(target), helper=helper))
        self.assertEqual((target / '.zshrc').read_bytes(), b'\n'.join(definitions) + b'\n')
        self.assertTrue(all(status == 'matching' for _, status, _ in functions.plan(snapshot, str(target), helper=helper).rows))
        self.assertFalse(functions.publish(snapshot, str(target), helper=helper))
        self.assertEqual((home / '.zshrc').read_bytes(), raw)
        self.assertFalse((target / 'integration').exists())
        # CRLF in outer initialization is only a lexical projection detail;
        # native function spans and definition bytes remain untouched.
        raw_crlf = b'eval "$(fixture-init)"\r\n' + b'\n'.join(definitions) + b'\n'
        self.source_file(home, '.zshrc', raw_crlf)
        result, _, _ = self.observed(home, aliases=True, independent=True)
        self.assertEqual([observer.state.content(result.snapshot, r) for r in observer.state.declaration_order(result.snapshot)], definitions)

    def test_independent_declarations_reject_ambiguous_positions_and_bindings(self):
        home = self.observation_home()
        if not self.enforcing():
            self.assert_functions_unavailable(home=home)
            return
        for raw in (b'if true; then\nblocked() { :; }\nfi\n',
                    b'false &&\nblocked() { :; }\n', b'blocked() { :; } | cat\n',
                    b'echo "$(blocked() { :; })"\n', b'( blocked() { :; } )\n',
                    b"alias blocked='pwd'\nblocked() { :; }\n", b'blocked() { :; }\nblocked() { print changed; }\n',
                    b'blocked() { :; }\nunfunction blocked\n', b'autoload blocked\nblocked() { :; }\n'):
            self.source_file(home, '.zshrc', b'eval "$(fixture-init)"\n' + raw)
            with self.subTest(case=raw.split(b' ', 1)[0]):
                self.assertEqual(self.observed(home, aliases=True, independent=True)[1]['items'], [])
        self.source_file(home, '.zshrc', b'source "$HOME/$unknown"\nselected() { :; }\n')
        result, value, _ = self.observed(home, independent=True)
        self.assertEqual([r['key'] for r in value['items']], ['selected'])
        self.assertEqual(result.codes, ('unsupported_context',))
        self.assertTrue(all(r['parent'] is None for r in value['loads']))
        self.source_file(home, '.zshrc', b'eval "$(fixture-init)"\nalias() { :; }\nalias blocked=\'pwd\'\n')
        _, value, _ = self.observed(home, aliases=True, independent=True)
        self.assertFalse(any(r['kind'] == 'alias' for r in value['items']))
        self.source_file(home, 'duplicate-leaf', b'duplicate() { print changed; }\n')
        self.source_file(home, '.zshrc', b'eval "$(fixture-init)"\nduplicate() { :; }\n'
                         b'source "$HOME/duplicate-leaf"\nselected() { :; }\n')
        result, value, _ = self.observed(home, independent=True)
        self.assertEqual([r['key'] for r in value['items']], ['selected'])
        self.assertIn('ambiguous_function', result.codes)
        (home / '.zshrc').chmod(0o666)
        self.assertEqual(self.observed(home, independent=True)[1]['items'], [])

    def test_equivalent_functions_physical_occurrences_and_repeated_loads(self):
        home = self.observation_home()
        if not self.enforcing():
            self.assert_functions_unavailable(home=home); return
        definition = b'portable() {\n cat <<\'EOF\'\nexact UTF-8 \xc3\xa9\nEOF\n}\n'
        leaf = self.source_file(home, 'parts/leaf', b'# different source offset\n' + definition)
        for raw in (definition + b'source "$HOME/parts/leaf"\n',
                    b'source "$HOME/parts/leaf"\nsource "$HOME/parts/leaf"\n', definition * 2):
            self.source_file(home, '.zshrc', b'eval "$(fixture-init)"\n' + raw)
            result, value, _ = self.observed(home, independent=True)
            self.assertEqual([r['key'] for r in value['items']], ['portable'])
            item, = value['items']
            self.assertEqual(item['id'], state.identity('function', 'portable'))
            self.assertEqual(observer.state.content(result.snapshot, item), definition.rstrip(b'\n'))
            self.assertEqual(len(item['loads']), 2)
            self.assertNotIn('ambiguous_function', result.codes)
            self.assertEqual(observer.state.encode(result.snapshot), observer.state.encode(self.observed(home, independent=True)[0].snapshot))
            # The private record retains every read source and complete load evidence.
            self.assertEqual(sum(len(f['units']) for f in result._files.values()), 2 if raw != b'source "$HOME/parts/leaf"\nsource "$HOME/parts/leaf"\n' else 1)
            if b'parts/leaf' in raw:
                self.assertEqual(result._files['parts/leaf']['raw'], leaf.read_bytes())
                self.assertEqual(len(result._loads), 4 if raw.startswith(definition) else 6)
            selected = functions.state.decode(*observer.state.encode(result.snapshot))
            helper = functions.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
            original = functions.plan(selected, str(home), helper=helper)
            self.assertTrue(all(s == 'matching' for _, s, _ in original.rows))
            self.assertEqual(original.writes, {})
            self.assertFalse(functions.publish(selected, str(home), helper=helper, expected=original.evidence))
            target = self.observation_home()
            self.assertTrue(functions.publish(selected, str(target), helper=helper))
            actual = functions.observe.observe(str(target), helper)
            self.assertEqual(sum(f['names'].count('portable') for f in actual._files.values()), 1)
            self.assertTrue(all(s == 'matching' for _, s, _ in functions.plan(selected, str(target), helper=helper).rows))
            self.assertFalse(functions.publish(selected, str(target), helper=helper))

    def test_equivalent_functions_refuse_conflicts_and_uncertain_context(self):
        home = self.observation_home()
        if not self.enforcing():
            self.assert_functions_unavailable(home=home); return
        definition = b'portable() { :; }\n'
        leaf = self.source_file(home, 'leaf', definition)
        prefix, edge = b'eval "$(fixture-init)"\n' + definition, b'source "$HOME/leaf"\n'
        cases = [
            (definition.replace(b':;', b'print changed;'), prefix + edge),
            (definition, prefix + b"alias portable='pwd'\n" + edge),
            (definition, b'alias -g portable=other\n' + prefix + edge),
            (definition, b"function 'portable' { :; }\n" + prefix + edge),
            (definition, prefix + b"alias other='pwd'\n" + edge),
            (definition, prefix + b'setopt SH_WORD_SPLIT\n' + edge),
            (definition, prefix + edge + b'source "$HOME/$dynamic"\n'),
            (definition, prefix + edge + b'. "$HOME/$dynamic"\n'),
            (definition, prefix + edge + b'if true; then source "$HOME/maybe"; fi\n'),
            (definition, prefix + edge + b'eval "$override"\n'),
            (definition, prefix + edge + b'eval \'portable() { print other; }\'\n'),
            (definition, prefix + edge + b'unfunction portable\n'),
            (definition + b'source "$HOME/.zshrc"\n', prefix + edge),
            (definition, prefix + b'if true; then\nportable() { :; }\nfi\n' + edge),
        ]
        for second, raw in cases:
            leaf.write_bytes(second); self.source_file(home, '.zshrc', raw)
            with self.subTest(index=cases.index((second, raw))):
                result, value, _ = self.observed(home, aliases=True, independent=True)
                self.assertFalse(any(r['key'] == 'portable' for r in value['items']))
        leaf.write_bytes(definition); self.source_file(home, '.zshrc', prefix + edge)
        leaf.chmod(0o666)
        self.assertFalse(any(r['key'] == 'portable' for r in self.observed(home, independent=True)[1]['items']))
        leaf.chmod(0o600)
        original = observer.client.Parser.parse
        def changing(parser, raw, **options):
            response = original(parser, raw, **options)
            if raw == definition: leaf.write_bytes(definition + b'# changed\n')
            return response
        with patch.object(observer.client.Parser, 'parse', changing), self.assertRaisesRegex(observer.Invalid, 'source_changed'):
            self.observed(home, independent=True)

    def test_managed_restore_order_integration_conflict_stale_and_noop(self):
        value, helper, source = self.function_restore_fixture()
        if not self.function_mode(value, helper, source): return
        self.source_file(source, '.zshrc', b"alias first='pwd'\nsource \"$HOME/parts/leaf\"\nlast() { :; }\n")
        self.source_file(source, 'parts/leaf', b'leaf() { :; }\n')
        value = functions.observe.observe(str(source), helper, aliases=True).snapshot
        ordered = functions.state.declaration_order(value)
        self.assertEqual([r['key'] for r in ordered], ['first', 'leaf', 'last'])
        target = self.observation_home()
        rc = self.source_file(target, '.zshrc', b'# unrelated preserved\nretained() { :; }\n')
        original = rc.read_bytes()
        approved = functions.plan(value, str(target), helper=helper)
        self.assertEqual(set(approved.writes), {'.zshrc', functions.MANAGED_PATH})
        rc.write_bytes(original + b'# changed\n')
        with self.assertRaisesRegex(functions.base.Invalid, 'target_changed'):
            functions.publish(value, str(target), helper=helper, expected=approved.evidence)
        self.assertFalse((target / functions.MANAGED_PATH).exists())
        rc.write_bytes(original)
        self.assertTrue(functions.publish(value, str(target), helper=helper))
        saved = target / functions.MANAGED_PATH
        expected = functions.MANAGED_HEADER + b''.join(functions.content(value, r) + b'\n' for r in ordered)
        self.assertEqual(saved.read_bytes(), expected)
        self.assertEqual(rc.read_bytes(), original + functions.MANAGED_SOURCE)
        self.assertFalse((target / 'parts').exists())
        self.assertTrue(all(s == 'matching' for _, s, _ in functions.plan(value, str(target), helper=helper).rows))
        stamps = [(p.stat().st_ino, p.stat().st_mtime_ns) for p in (rc, saved)]
        self.assertFalse(functions.publish(value, str(target), helper=helper))
        self.assertEqual([(p.stat().st_ino, p.stat().st_mtime_ns) for p in (rc, saved)], stamps)
        rc.write_bytes(original)
        self.assertTrue(all(s != 'matching' for _, s, _ in functions.plan(value, str(target), helper=helper).rows))
        self.assertTrue(functions.publish(value, str(target), helper=helper))
        self.assertEqual(saved.read_bytes(), expected)
        rc.write_bytes(original + b'leaf() { print conflict; }\n')
        with self.assertRaises(functions.base.Invalid): functions.publish(value, str(target), helper=helper)
        self.assertEqual(saved.read_bytes(), expected)
        saved.write_bytes(b'# unrelated owner\n')
        rc.write_bytes(original)
        with self.assertRaises(functions.base.Invalid): functions.publish(value, str(target), helper=helper)
        self.assertEqual(saved.read_bytes(), b'# unrelated owner\n')
        saved.write_bytes(expected + b'dormant() { :; }\n')
        with self.assertRaises(functions.base.Invalid): functions.publish(value, str(target), helper=helper)
        self.assertEqual(rc.read_bytes(), original)  # Never connect an unselected dormant definition.

    def test_managed_restore_interruption_and_unsafe_destination(self):
        value, helper, source = self.function_restore_fixture()
        if not self.function_mode(value, helper, source): return
        self.source_file(source, '.zshrc', b'source "$HOME/parts/leaf"\n')
        self.source_file(source, 'parts/leaf', b'leaf() { :; }\n')
        value = functions.observe.observe(str(source), helper).snapshot
        target = self.observation_home()
        stopped = [False]
        original_publish = functions.sources.publish_content
        def interrupted(*args, **kwargs):
            result = original_publish(*args, **kwargs)
            stopped[0] = True
            return result
        with patch.object(functions.sources, 'publish_content', side_effect=interrupted):
            with self.assertRaises(functions.base.PublicationUncertain):
                functions.publish(value, str(target), helper=helper, cancelled=lambda: stopped[0])
        self.assertTrue((target / functions.MANAGED_PATH).exists())
        self.assertFalse((target / '.zshrc').exists())
        self.assertTrue(all(s != 'matching' for _, s, _ in functions.plan(value, str(target), helper=helper).rows))
        self.assertTrue(functions.publish(value, str(target), helper=helper))
        (target / functions.MANAGED_PATH).chmod(0o666)
        with self.assertRaises(functions.base.Invalid): functions.publish(value, str(target), helper=helper)

    def test_observation_exact_complex_bytes_and_determinism(self):
        home = self.observation_home()
        if not self.enforcing():
            self.assert_functions_unavailable(home=home)
            return  # Fail-closed coverage; active observation needs enforcement.
        # Match the qualified corpus CRLF policy: interior CRLF is preserved;
        # CRLF after the closing unit is rejected by the pinned grammar below.
        raw = ('# é\nordinary() {\r\n print "é"\r\n}\n'
               'function complex {\n  for x in a b; do\n    if [[ -n $x ]]; then\n'
               '      cat <<\'EOF\'\nprivate literal $HOME\nEOF\n'
               '    fi\n  done\n  inner() { :; }\n  touch "$HOME/executed"\n}\n').encode()
        self.source_file(home, '.zshrc', raw)
        result, value, payloads = self.observed(home)
        self.assertEqual({r['key'] for r in value['items']}, {'ordinary', 'complex'})
        refs = {r['id']: r for r in value['content_refs']}
        for item in value['items']:
            first, last = item['details']['span']; ref = refs[item['content']]
            self.assertEqual(payloads[ref['member']][ref['offset']:ref['offset'] + ref['length']], raw[first:last])
            self.assertEqual(len(item['loads']), 2)
        self.assertEqual(value['dependencies'], [])
        self.assertTrue(all(r['condition'] == 'unknown' for r in value['loads']))
        self.assertIn('function_calls_unresolved', result.uncertainties)
        self.assertEqual(observer.state.encode(result.snapshot), observer.state.encode(self.observed(home)[0].snapshot))
        self.assertFalse((home / 'executed').exists())
        self.assertEqual((home / '.zshrc').read_bytes(), raw)
        self.assertEqual(repr(result), '<ShellObservation private>')

    def test_observation_static_chains_contexts_and_zdotdir(self):
        home = self.observation_home()
        if not self.enforcing():
            self.assert_functions_unavailable(home=home)
            return
        self.source_file(home, '.zshenv', b'export ZDOTDIR="$HOME/.config/zsh"\nenv_fn() { :; }\n')
        for name, key in (('.zprofile', 'profile'), ('.zshrc', 'rc'), ('.zlogin', 'login')):
            self.source_file(home, '.config/zsh/' + name, (key + '() { :; }\n').encode())
        with (home / '.config/zsh/.zshrc').open('ab') as stream:
            stream.write(b'source "$HOME/parts/one"\n')
        self.source_file(home, 'parts/one', b'. ${HOME}/parts/two\n')
        self.source_file(home, 'parts/two', b'leaf() { :; }\n')
        with patch.dict(os.environ, {'ZDOTDIR': '/untrusted/private/path'}):
            result, value, _ = self.observed(home)
        source_paths = {r['id']: r['path'] for r in value['sources']}
        actual = [(r['context'], source_paths[r['source']]) for r in value['loads']]
        self.assertEqual(actual, [('noninteractive', '.zshenv'), ('interactive', '.zshenv'),
            ('interactive', '.config/zsh/.zshrc'), ('interactive', 'parts/one'), ('interactive', 'parts/two'),
            ('login', '.zshenv'), ('login', '.config/zsh/.zprofile'), ('login', '.config/zsh/.zlogin'),
            ('interactive-login', '.zshenv'), ('interactive-login', '.config/zsh/.zprofile'),
            ('interactive-login', '.config/zsh/.zshrc'), ('interactive-login', 'parts/one'),
            ('interactive-login', 'parts/two'), ('interactive-login', '.config/zsh/.zlogin')])
        loads = {r['id']: r for r in value['loads']}
        for row in value['loads']:
            if row['parent']:
                parent_path = source_paths[loads[row['parent']]['source']]
                raw = (home / parent_path).read_bytes()
                self.assertTrue(raw[slice(*row['site'])].startswith((b'source ', b'. ')))
        redirected = self.observation_home()
        self.source_file(redirected, 'zsh/.zshrc', b'explicit() { :; }\n')
        self.assertEqual([r['key'] for r in self.observed(redirected, zdotdir=str(redirected / 'zsh'))[1]['items']], ['explicit'])
        with self.assertRaisesRegex(observer.Invalid, 'invalid_request'):
            self.observed(home, zdotdir='/outside/home')

    def test_observation_bare_cr_comments_never_create_commands(self):
        home = self.observation_home()
        if not self.enforcing():
            self.assert_functions_unavailable(home=home)
            return
        leaf = b'ghost() { :; }\n'
        self.source_file(home, 'leaf', leaf)
        self.source_file(home, 'redirect/.zshrc', leaf)
        local = b'local_fn() {\r\n print "\xc3\xa9"\r\n}\n'
        for ending in (b'\n', b'\r\n'):
            with self.subTest(ending=ending):
                rc = b'# comment\rsource "$HOME/leaf"' + ending + local
                env = b'# comment\rZDOTDIR="$HOME/redirect"' + ending
                self.source_file(home, '.zshrc', rc)
                self.source_file(home, '.zshenv', env)
                result, value, _ = self.observed(home, contexts=['interactive'])
                self.assertEqual([row['key'] for row in value['items']], ['local_fn'])
                self.assertEqual({row['path'] for row in value['sources']}, {'.zshrc'})
                self.assertEqual(result._files['.zshrc']['status'], 'observed')
                self.assertEqual(result._files['.zshenv']['status'], 'observed')
                self.assertEqual(result._files['.zshrc']['commands'], [])
                self.assertEqual(result._files['.zshenv']['commands'], [])
                self.assertEqual(set(result._files), {'.zshenv', '.zshrc'})
                self.assertTrue(all(row['parent'] is None for row in value['loads']))
                self.assertEqual(result._files['.zshrc']['raw'], rc)
                self.assertEqual(result._files['.zshenv']['raw'], env)
                self.assertEqual((home / '.zshrc').read_bytes(), rc)
                self.assertEqual((home / '.zshenv').read_bytes(), env)
        # A real LF after the CR-containing comment admits the real command,
        # while source sites retain their original byte offsets.
        env = b'# comment\rignored\nZDOTDIR="$HOME/redirect"\n'
        rc = b'# comment\rignored\nsource "$HOME/leaf"\n'
        self.source_file(home, '.zshenv', env)
        self.source_file(home, 'redirect/.zshrc', rc)
        result, value, _ = self.observed(home, contexts=['interactive'])
        self.assertEqual([row['key'] for row in value['items']], ['ghost'])
        child = next(row for row in value['loads'] if row['parent'] is not None)
        self.assertEqual(child['site'], [rc.index(b'source'), len(rc) - 1])
        self.assertEqual(set(result._files), {'.zshenv', 'redirect/.zshrc', 'leaf'})

    def test_observation_ambiguous_units_and_source_relationships(self):
        home = self.observation_home()
        if not self.enforcing():
            self.assert_functions_unavailable(home=home)
            return
        cases = [
            (b'f() { :; }\nf() { print later; }\n', 'ambiguous_function'),
            (b'function f other { :; }\nf() { :; }\n', 'ambiguous_function'),
            (b"alias f='echo existing'\nf() { :; }\n", 'ambiguous_function'),
            (b'if true; then\nf() { :; }\nfi\n', 'unsupported_context'),
            (b'source "$HOME/$dynamic"\nf() { :; }\n', 'unsupported_context'),
            (b'source ../escape\nf() { :; }\n', 'unsupported_context'),
            (b"function 'source' { :; }\nsource \"$HOME/leaf\"\n", 'unsupported_context'),
            (b'source() { :; }\nsource "$HOME/leaf"\n', 'ambiguous_source_command'),
            (b'source "$HOME/leaf"\nsource "$HOME/leaf"\n', 'ambiguous_function'),
            (b'source "$HOME/.zshrc"\nf() { :; }\n', 'cyclic_source'),
        ]
        self.source_file(home, 'leaf', b'f() { :; }\n')
        for raw, code in cases:
            self.source_file(home, '.zshrc', raw)
            with self.subTest(code=code, raw=raw):
                result, value, _ = self.observed(home, contexts=['interactive'])
                self.assertEqual(value['items'], [])
                self.assertIn(code, result.codes)
        self.source_file(home, '.zshrc', b'function a b { :; }\nouter() { inner() { :; } }\n')
        self.assertEqual([r['key'] for r in self.observed(home)[1]['items']], ['outer'])
        self.source_file(home, '.zshrc', b'() { :; }\nouter() { :; }\n')
        self.assertEqual(self.observed(home)[1]['items'], [])
        self.source_file(home, '.zshenv', b'if true; then ZDOTDIR="$HOME/zsh"; fi\n')
        result, value, _ = self.observed(home)
        self.assertEqual(value['items'], [])
        self.assertIn('startup_unresolved', result.codes)
        self.source_file(home, '.zshenv', b'function a b { :; }\nZDOTDIR="$HOME/zsh"\n')
        result, value, _ = self.observed(home)
        self.assertEqual(value['items'], []); self.assertIn('ambiguous_zdotdir', result.codes)

    def test_observation_missing_unsafe_malformed_and_changed_sources(self):
        home = self.observation_home()
        if not self.enforcing():
            self.assert_functions_unavailable(home=home)
            return
        result, value, _ = self.observed(home)
        self.assertEqual(value['items'], [])
        self.assertEqual({r['status'] for r in result._files.values()}, {'missing'})
        target = self.source_file(home, 'leaf', b'private_name() { :; }\n')
        startup = home / '.zshrc'; startup.symlink_to(target)
        result, value, _ = self.observed(home)
        self.assertEqual(result._files['.zshrc']['status'], 'unsafe'); self.assertEqual(value['items'], [])
        startup.unlink(); os.link(target, startup)
        self.assertEqual(self.observed(home)[0]._files['.zshrc']['status'], 'unsafe')
        startup.unlink(); self.source_file(home, '.zshrc', target.read_bytes()); startup.chmod(0o666)
        self.assertEqual(self.observed(home)[0]._files['.zshrc']['status'], 'unsafe')
        startup.chmod(0o600)
        subprocess.run(['/bin/chmod', '+a', 'everyone allow read', str(startup)], check=True)
        try:
            self.assertEqual(self.observed(home)[0]._files['.zshrc']['status'], 'unsafe')
        finally:
            subprocess.run(['/bin/chmod', '-N', str(startup)], check=True)
        (home / 'linked-parent').symlink_to(home, target_is_directory=True)
        self.source_file(home, '.zshrc', b'source "$HOME/linked-parent/leaf"\n')
        self.assertEqual(self.observed(home)[0]._files['linked-parent/leaf']['status'], 'unsafe')
        self.source_file(home, '.zshrc', target.read_bytes())
        self.source_file(home, '.zshrc.zwc', b'compiled')
        self.assertEqual(self.observed(home)[1]['items'], [])
        (home / '.zshrc.zwc').unlink()
        for raw, code in ((b'private_name() {', 'parser_syntax_invalid'),
                          (b'f() { :; }\r\n', 'parser_syntax_invalid'), (b'\xff', 'source_encoding'),
                          (b'x\x00', 'source_encoding')):
            self.source_file(home, '.zshrc', raw)
            result, value, _ = self.observed(home)
            self.assertIn(code, result.codes); self.assertEqual(value['items'], [])
            self.assertNotIn('private_name', repr(result.codes))
            self.assertNotIn(str(home), repr(result))
        self.source_file(home, '.zshrc', target.read_bytes())
        original = observer.client.Parser.parse
        def changing(parser, raw, **options):
            response = original(parser, raw, **options)
            startup.write_bytes(raw + b'# changed\n')
            return response
        with patch.object(observer.client.Parser, 'parse', changing), self.assertRaisesRegex(observer.Invalid, 'source_changed'):
            self.observed(home)
        self.source_file(home, '.zshrc', target.read_bytes())
        def appeared(parser, raw, **options):
            response = original(parser, raw, **options)
            self.source_file(home, '.zshenv', b'# appeared after absence\n')
            return response
        with patch.object(observer.client.Parser, 'parse', appeared), self.assertRaisesRegex(observer.Invalid, 'source_changed'):
            self.observed(home)

    def test_observation_conflicting_files_and_uncertain_loads(self):
        home = self.observation_home()
        if not self.enforcing():
            self.assert_functions_unavailable(home=home)
            return
        self.source_file(home, '.zshrc', b'source "$HOME/one"\nsource "$HOME/two"\n')
        self.source_file(home, 'one', b'f() { :; }\n')
        self.source_file(home, 'two', b'f() { print other; }\n')
        result, value, _ = self.observed(home)
        self.assertEqual(value['items'], []); self.assertIn('ambiguous_function', result.codes)
        (home / 'two').unlink()
        result, value, _ = self.observed(home)
        self.assertEqual([r['key'] for r in value['items']], ['f'])
        self.assertIn('source_unresolved', result.codes)
        self.assertTrue(all(row['condition'] == 'unknown' for row in value['loads']))
        self.source_file(home, '.zshenv', b'source() { :; }\n')
        result, value, _ = self.observed(home)
        self.assertEqual(value['items'], [])
        self.assertIn('ambiguous_source_command', result.codes)
        self.assertNotIn('one', result._files)  # No fabricated load through a shadowed command.
        self.source_file(home, '.zshenv', b'# inert\n')
        self.source_file(home, 'one', b'source() { :; }\n')
        self.source_file(home, 'two', b'late() { :; }\n')
        result, value, _ = self.observed(home)
        self.assertEqual(value['items'], []); self.assertNotIn('two', result._files)
        self.source_file(home, 'one', b'f() { :; }\n')
        self.source_file(home, '.zshrc', b'source "$HOME/one"\nsource "$HOME/ONE"\n')
        # Works on both case-sensitive and default case-insensitive test volumes.
        if not (home / 'ONE').exists():
            self.source_file(home, 'ONE', b'g() { :; }\n')
        result, value, _ = self.observed(home)
        self.assertEqual(value['items'], [])
        self.assertIn('ambiguous_source', result.codes)

    def test_observation_resource_limits_and_cancellation(self):
        home = self.observation_home()
        if not self.enforcing():
            self.assert_functions_unavailable(home=home)
            return
        self.source_file(home, '.zshrc', b'#' + b' ' * observer.state.MAX_SOURCE)
        self.assertEqual(self.observed(home)[1]['items'], [])
        # Real depth boundary: sixteen entered files, then a seventeenth.
        self.source_file(home, '.zshrc', b'source "$HOME/part0"\n')
        for i in range(15):
            self.source_file(home, 'part%d' % i, ('source "$HOME/part%d"\n' % (i + 1)).encode()
                             if i < 14 else b'leaf() { :; }\n')
        self.assertEqual([r['key'] for r in self.observed(home, contexts=['interactive'])[1]['items']], ['leaf'])
        self.source_file(home, 'part14', b'source "$HOME/part15"\n')
        self.source_file(home, 'part15', b'leaf() { :; }\n')
        with self.assertRaisesRegex(observer.Invalid, 'resource_limit'):
            self.observed(home, contexts=['interactive'])
        # Reduced aggregate/count budgets exercise collection, independently of
        # the existing B1 tests of the actual 2 MiB/128/512 codec boundaries.
        self.source_file(home, '.zshrc', b'source "$HOME/part15"\n')
        for field, limit in (('MAX_SOURCE_TOTAL', 20), ('MAX_SOURCES', 1), ('MAX_LOADS', 1),
                             ('MAX_DECLARATIONS', 0)):
            with self.subTest(field=field), patch.object(observer.state, field, limit), self.assertRaisesRegex(observer.Invalid, 'resource_limit'):
                self.observed(home)
        # Limit the collected state, not the separately authenticated helper
        # manifest that the enforcement preflight must now read first.
        assemble = observer.state.assemble
        def limited_manifest(*args, **options):
            with patch.object(observer.state, 'MAX_MANIFEST', 1):
                return assemble(*args, **options)
        with patch.object(observer.state, 'assemble', limited_manifest), self.assertRaisesRegex(observer.Invalid, 'resource_limit'):
            self.observed(home)
        with self.assertRaisesRegex(observer.Invalid, 'cancelled'):
            self.observed(home, cancelled=lambda: True)
        with patch.object(observer, 'OBSERVATION_SECONDS', 0), self.assertRaisesRegex(observer.Invalid, 'observation_timeout'):
            self.observed(home)
        for options in (dict(contexts=['interactive'] * 5), dict(cancelled=None)):
            with self.assertRaisesRegex(observer.Invalid, 'invalid_request'):
                self.observed(home, **options)

    def test_observation_trusted_transport_and_packaged_location(self):
        enforcing = self.enforcing()
        home = self.observation_home()
        parser = observer.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        if enforcing:
            response = parser.parse(b'')
            self.assertEqual(observer.state.parser_response(b'', response, 0)['definitions'], [])
        else:
            self.assert_functions_unavailable(parser, b'')
        app = home / 'Fixture.app'
        helper = app / 'Contents/Helpers/macseed-shell-parser'; helper.parent.mkdir(parents=True)
        shutil.copyfile(self.binary, helper); helper.chmod(0o755)
        manifest = app / 'Contents/Resources/ThirdPartyNotices/shell-parser-build.json'
        manifest.parent.mkdir(parents=True); shutil.copyfile(self.package / 'build.json', manifest)
        packaged = observer.client.Parser(bundle=app, manifest_sha256=self.manifest_sha256)
        if enforcing:
            self.assertEqual(json.loads(packaged.parse(b'f() { :; }'))['status'], 'ok')
        else:
            self.assert_functions_unavailable(packaged)
        with self.assertRaisesRegex(observer.client.Invalid, 'helper_unavailable'):
            observer.client.Parser(package=home / 'missing', manifest_sha256=self.manifest_sha256).parse(b'')
        with patch.object(observer.client, '_Task', side_effect=OSError('private-path')):
            expected = 'launch_failed' if enforcing else 'functions_unavailable'
            with self.assertRaisesRegex(observer.client.Invalid, '^shell_observation_' + expected + '$'):
                parser.parse(b'')
        helper.write_bytes(b'untrusted')
        with self.assertRaisesRegex(observer.client.Invalid, 'helper_untrusted'):
            observer.client.Parser(bundle=app, manifest_sha256=self.manifest_sha256).parse(b'')
        helper.unlink(); helper.symlink_to(self.binary)
        with self.assertRaisesRegex(observer.client.Invalid, 'helper_untrusted'):
            observer.client.Parser(bundle=app, manifest_sha256=self.manifest_sha256).parse(b'')

    def test_observation_transport_faults_deadline_cleanup_and_privacy(self):
        enforcing = self.enforcing()
        directory = self.observation_home()
        source = directory / 'fault.c'
        source.write_text('''#include <stdio.h>
#include <string.h>
#include <signal.h>
#include <unistd.h>
#include <stdlib.h>
int main(void) {
  char input[64] = {0}; fread(input, 1, sizeof(input)-1, stdin);
  if (!strcmp(input, "crash")) { raise(SIGKILL); }
  if (!strcmp(input, "short")) { puts("{"); return 0; }
  if (!strncmp(input, "broken", 6)) { close(0); return 0; }
  if (!strcmp(input, "orphan")) {
    if (!fork()) { signal(SIGTERM, SIG_IGN); for (;;) pause(); }
    return 3;
  }
  if (!strcmp(input, "overflow")) { for (int i=0; i<140000; ++i) putchar('x'); return 0; }
  if (!strcmp(input, "hang")) { signal(SIGTERM, SIG_IGN); fork(); for (;;) pause(); }
  if (!strcmp(input, "nonzero")) { return 3; }
  fputs("private-source /private/path secret-name", stderr);
  puts("{private-malformed-output}"); return 0;
}
''')
        binary = directory / 'macseed-shell-parser'
        subprocess.run(['xcrun', 'clang', str(source), '-o', str(binary)], check=True, capture_output=True)
        binary.chmod(0o755)
        manifest = json.loads((self.package / 'build.json').read_bytes())
        manifest['architectures'] = [platform.machine()]
        builder.sign_binary(binary)
        launch = builder.launch_metadata(binary, [platform.machine()], directory)
        manifest['binaries']['macseed-shell-parser'] = dict(bytes=binary.stat().st_size,
            sha256=hashlib.sha256(binary.read_bytes()).hexdigest(), launch=launch)
        (directory / 'build.json').write_text(json.dumps(manifest))
        parser = observer.client.Parser(package=directory,
            manifest_sha256=hashlib.sha256((directory / 'build.json').read_bytes()).hexdigest())
        if not enforcing:
            for raw in (b'crash', b'nonzero', b'overflow', b'malformed', b'short', b'broken', b'hang', b'orphan'):
                self.assert_functions_unavailable(parser, raw)
            return  # No worker may exist in this mode; no active lifecycle claim.
        original = observer.client.processes.ProcessTree.scan
        seen = set()
        broken_pipes = []
        original_write = observer.client.os.write
        def write(fd, data):
            try:
                return original_write(fd, data)
            except BrokenPipeError:
                broken_pipes.append(True)
                raise
        def remember(tree):
            rows = original(tree); seen.update(rows); return rows
        unrelated = subprocess.Popen(['/bin/sleep', '30'], start_new_session=True)
        self.addCleanup(lambda: (unrelated.kill(), unrelated.wait()))
        for raw, code in ((b'crash', 'process_failed'), (b'nonzero', 'process_failed'),
                          (b'overflow', 'output_limit'), (b'malformed', 'parser_invalid'),
                          (b'short', 'parser_invalid'), (b'broken' + b' ' * (state.MAX_SOURCE - 6), 'parser_invalid'),
                          (b'hang', 'timeout'), (b'orphan', 'timeout')):
            with self.subTest(mode=raw[:16]), patch.object(observer.client.os, 'write', write), \
                    patch.object(observer.client, 'PROCESS_SECONDS', .4 if raw == b'hang' else 3), \
                    patch.object(observer.client.processes.ProcessTree, 'scan', remember):
                started = time.monotonic()
                with self.assertRaises(observer.client.Invalid) as caught:
                    parser.parse(raw)
                self.assertEqual(str(caught.exception), 'shell_observation_' + code)
                self.assertLess(time.monotonic() - started, 6)
        self.assertTrue(broken_pipes)  # Exercise EPIPE, not merely an empty response.
        started = time.monotonic()
        with patch.object(observer.client.processes.ProcessTree, 'scan', remember), self.assertRaisesRegex(observer.client.Invalid, 'cancelled'):
            parser.parse(b'hang', cancelled=lambda: time.monotonic() - started > .2)
        self.assertFalse(seen & observer.client.processes.process_table().keys())
        scans = 0
        def failed_observation(tree):
            nonlocal scans
            scans += 1
            if scans > 3:
                raise OSError('private-process-detail')
            return remember(tree)
        with patch.object(observer.client.processes.ProcessTree, 'scan', failed_observation):
            with self.assertRaisesRegex(observer.client.Invalid, '^shell_observation_process_cleanup_failed$'):
                parser.parse(b'hang')
        self.assertFalse(seen & observer.client.processes.process_table().keys())
        self.assertIsNone(unrelated.poll())
        self.assertEqual(repr(parser), '<ShellParser private>')

    def copied_package(self):
        directory = self.observation_home()
        for name in ('macseed-shell-parser', 'build.json'):
            shutil.copy2(self.package / name, directory / name)
        return directory

    def fixture_manifest(self, directory, metadata):
        # Only test/build code establishes a new anchor. Runtime parsing never
        # derives this value from the package it is about to execute.
        raw = (json.dumps(metadata, indent=2) + '\n').encode()
        (directory / 'build.json').write_bytes(raw)
        return hashlib.sha256(raw).hexdigest()

    def test_protected_launch_build_identities_and_packaging(self):
        enforcing = self.enforcing()
        metadata = json.loads((self.package / 'build.json').read_bytes())
        self.assertEqual(metadata['schema'], 2)
        self.assertEqual(metadata['minimum_macos'], '14.0')
        self.assertEqual(metadata['functions_minimum_macos'], '14.4')
        for name, record in metadata['binaries'].items():
            binary = self.package / name
            self.assertEqual(hashlib.sha256(binary.read_bytes()).hexdigest(), record['sha256'])
            self.assertEqual(binary.stat().st_size, record['bytes'])
            actual = builder.launch_metadata(binary, list(record['launch']['cdhashes']), self.work)
            self.assertEqual(actual, record['launch'])
        parser = observer.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        if enforcing:
            self.assertEqual(json.loads(parser.parse(b'f() { :; }'))['status'], 'ok')
        else:
            self.assert_functions_unavailable(parser)
        resources = self.observation_home() / 'Proof.app/Contents/Resources'
        builder.install_package(self.package, resources)
        packaged = observer.client.Parser(bundle=resources.parent.parent, manifest_sha256=self.manifest_sha256)
        if enforcing:
            self.assertEqual(json.loads(packaged.parse(b'f() { :; }'))['status'], 'ok')
        else:
            self.assert_functions_unavailable(packaged)

    def test_protected_launch_x86_64_identity_when_packaged(self):
        metadata = json.loads((self.package / 'build.json').read_bytes())
        binary = self.package / 'macseed-shell-parser-x86_64'
        if not binary.exists():
            self.skipTest('x86_64 slice not in this developer package')
        launch = metadata['binaries'][binary.name]['launch']
        # Use the union constraint for both CPUs, including the Rosetta choice.
        union = metadata['binaries']['macseed-shell-parser']['launch']
        self.assertEqual(launch['cdhashes']['x86_64'], union['cdhashes']['x86_64'])
        raw = b'f() { :; }'
        response, code = observer.client.Parser._run(str(binary),
            base64.b64decode(union['requirement_data']), raw, lambda: False)
        self.assertEqual(observer.state.function_evidence(raw, response, code, 0)[0], 'f')
        if platform.machine() == 'arm64':
            if not self.enforcing():
                self.assert_functions_unavailable()
                return  # Wrong-CPU launch must never be attempted without the gate.
            wrong = metadata['binaries']['macseed-shell-parser-arm64']['launch']
            response, code = observer.client.Parser._run(str(binary),
                base64.b64decode(wrong['requirement_data']), raw, lambda: False)
            self.assertNotEqual(code, 0)
            with self.assertRaises(observer.state.Invalid):
                observer.state.parser_response(raw, response, code)

    def test_protected_launch_substitution_marker_and_forged_response(self):
        enforcing = self.enforcing()
        directory = self.copied_package()
        binary = directory / 'macseed-shell-parser'
        parser = observer.client.Parser(package=directory, manifest_sha256=self.manifest_sha256)
        source = b'f() { :; }'
        if enforcing:
            genuine = parser.parse(source)
        else:
            self.assert_functions_unavailable(parser, source)
            # Valid forged evidence without launching a parser in the disabled
            # mode. Its ability to pass B1 admission is explicitly checked below.
            genuine = json.dumps(dict(schema=1, profile='zsh-default-1', status='ok', code='ok',
                bytes=len(source), sha256=hashlib.sha256(source).hexdigest(), nodes=24,
                syntax_depth=2, allocation_peak=18126,
                definitions=[dict(span=[0, 10], body=[4, 10], names=[[0, 1]], parent=-1, depth=6)])).encode()
        self.assertEqual(observer.state.function_evidence(source, genuine, 0, 0)[0], 'f')
        marker = directory / 'must-not-execute'
        fixture = directory / 'replacement.c'
        fixture.write_text('#include <stdio.h>\n#include <fcntl.h>\n#include <unistd.h>\n'
            'int main(void) { int fd=open(' + json.dumps(str(marker)) + ',O_WRONLY|O_CREAT|O_EXCL,0600); '
            'if(fd>=0) close(fd); fputs(' + json.dumps(genuine.decode()) + ',stdout); return 0; }\n')
        replacement = directory / 'replacement'
        subprocess.run(['xcrun', 'clang', str(fixture), '-o', str(replacement)], check=True, capture_output=True)
        builder.sign_binary(replacement)
        launch = builder.launch_metadata(replacement, [platform.machine()], directory)
        # This signed fixture really writes a marker and can forge usable B1 JSON
        # when explicitly authorized. The swap test never authorizes its identity.
        response, code = observer.client.Parser._run(str(replacement),
            base64.b64decode(launch['requirement_data']), source, lambda: False)
        self.assertEqual(observer.state.function_evidence(source, response, code, 0)[0], 'f')
        self.assertTrue(marker.exists()); marker.unlink()
        launch_task = observer.client._Task._launch
        wait = observer.client._Task.wait
        statuses = []
        def record(task, timeout):
            status = wait(task, timeout); statuses.append(status); return status
        for attempt in range(3):
            with self.subTest(attempt=attempt):
                staged = directory / 'swap'
                shutil.copy2(replacement, staged)
                swapped = []
                def swap(task):
                    os.replace(staged, binary)
                    swapped.append(True)
                    launch_task(task)
                enforce = parser._require_enforcement
                def swap_before_gate(requirement, cancelled):
                    os.replace(staged, binary); swapped.append(True)
                    enforce(requirement, cancelled)
                try:
                    with patch.object(observer.client._Task, 'wait', record):
                        if enforcing:
                            with patch.object(observer.client._Task, '_launch', swap), \
                                    self.assertRaises(observer.client.Invalid) as caught:
                                parser.parse(source)
                            self.assertIn(caught.exception.code, ('helper_untrusted', 'launch_failed', 'process_failed'))
                            self.assertNotIn(str(directory), str(caught.exception))
                        else:
                            # Still replace the authenticated file before its
                            # launch boundary; the gate must stop transport first.
                            with patch.object(parser, '_require_enforcement', swap_before_gate):
                                self.assert_functions_unavailable(parser, source, observe=False)
                    self.assertEqual(swapped, [True])
                    self.assertFalse(marker.exists())
                finally:
                    binary.unlink(); shutil.copy2(self.binary, binary)
        self.assertTrue(statuses)
        self.assertTrue(all(code < 0 if enforcing else code == 0 for code in statuses))

    def test_protected_launch_manifest_anchor_and_resigning(self):
        enforcing = self.enforcing()
        directory = self.copied_package()
        binary = directory / 'macseed-shell-parser'
        metadata = json.loads((directory / 'build.json').read_bytes())
        parser = observer.client.Parser(package=directory, manifest_sha256=self.manifest_sha256)
        with self.assertRaisesRegex(observer.client.Invalid, 'helper_untrusted'):
            observer.client.Parser(package=directory)  # No adjacent-file auto-trust.
        builder.sign_binary(binary, 'org.macseed.test.resigned')
        record = metadata['binaries']['macseed-shell-parser']
        record['bytes'] = binary.stat().st_size
        record['sha256'] = hashlib.sha256(binary.read_bytes()).hexdigest()
        stale_requirement_pin = self.fixture_manifest(directory, metadata)
        with patch.object(observer.client, '_Task') as launch, self.assertRaisesRegex(observer.client.Invalid, 'helper_untrusted'):
            parser.parse(b'')
        launch.assert_not_called()  # Updating writable metadata cannot grant trust.
        stale = observer.client.Parser(package=directory, manifest_sha256=stale_requirement_pin)
        if enforcing:
            with self.assertRaisesRegex(observer.client.Invalid, '^shell_observation_process_failed$'):
                stale.parse(b'')
        else:
            self.assert_functions_unavailable(stale, b'')
        refreshed = builder.launch_metadata(binary, metadata['architectures'], directory)
        self.assertNotEqual(record['launch']['cdhashes'], refreshed['cdhashes'])
        record['launch'] = refreshed
        new_pin = self.fixture_manifest(directory, metadata)
        with patch.object(observer.client, '_Task') as launch, self.assertRaisesRegex(observer.client.Invalid, 'helper_untrusted'):
            parser.parse(b'')
        launch.assert_not_called()
        refreshed_parser = observer.client.Parser(package=directory, manifest_sha256=new_pin)
        if enforcing:
            self.assertEqual(json.loads(refreshed_parser.parse(b''))['status'], 'ok')
        else:
            self.assert_functions_unavailable(refreshed_parser, b'')

    def test_protected_launch_malformed_required_metadata(self):
        directory = self.copied_package()
        original = json.loads((directory / 'build.json').read_bytes())
        cases = []
        for field, value in (('schema', 999), ('cdhashes', {}), ('requirement_data', ''),
                             ('requirement_data', 'not base64'), ('requirement_data', 'x' * 5465)):
            metadata = copy.deepcopy(original)
            metadata['binaries']['macseed-shell-parser']['launch'][field] = value
            cases.append(metadata)
        metadata = copy.deepcopy(original); del metadata['binaries']['macseed-shell-parser']['launch']; cases.append(metadata)
        metadata = copy.deepcopy(original); metadata['schema'] = 1; cases.append(metadata)
        for metadata in cases:
            pin = self.fixture_manifest(directory, metadata)
            with self.subTest(metadata=cases.index(metadata)), patch.object(observer.client, '_Task') as launch, \
                    self.assertRaisesRegex(observer.client.Invalid, '^shell_observation_helper_untrusted$'):
                observer.client.Parser(package=directory, manifest_sha256=pin).parse(b'')
            launch.assert_not_called()

    def test_functions_unavailable_without_launch_api_is_not_empty_success(self):
        home = self.observation_home()
        parser = observer.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        api = observer.client._foundation()
        send = api.send
        def unavailable(obj, selector, *args, **kwargs):
            return False if selector == 'instancesRespondToSelector:' else send(obj, selector, *args, **kwargs)
        with patch.object(api, 'send', unavailable), patch.object(observer.client, '_Task') as launch, \
                patch.object(observer.sources, 'file_state') as read:
            for action in (lambda: parser.parse(b''), lambda: observer.observe(str(home), parser)):
                with self.assertRaisesRegex(observer.client.Invalid, '^shell_observation_functions_unavailable$'):
                    action()
        launch.assert_not_called(); read.assert_not_called()

    def test_enforcement_preflight_controls_and_fresh_observation(self):
        parser = observer.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        if not self.enforcing():
            self.assert_functions_unavailable(parser)
            return
        run = parser._run
        calls = []
        def record(executable, requirement, source, cancelled, **options):
            calls.append((executable, bool(requirement), source, options.get('enforcement_probe', False)))
            return run(executable, requirement, source, cancelled, **options)
        with patch.object(parser, '_run', record):
            parser.preflight()
            self.assertEqual(calls, [('/usr/bin/true', False, b'', False),
                ('/usr/bin/true', True, b'', True), ('/usr/bin/true', False, b'', False)])
            source = b'f() { :; }'
            self.assertEqual(json.loads(parser.parse(source))['status'], 'ok')
            self.assertEqual(len(calls), 4)  # Same observation, no per-source probe.
            self.assertEqual(calls[-1][2], source)
            calls.clear()
            home = self.observation_home()
            self.source_file(home, '.zshrc', source)
            result = observer.observe(str(home), parser)
            self.assertIsNotNone(result.snapshot)
            self.assertEqual([row[0] for row in calls[:3]], ['/usr/bin/true'] * 3)

    def test_enforcement_preflight_non_enforcing_environment_reads_no_home_or_parser(self):
        home = self.observation_home()
        self.source_file(home, '.zshrc', b'private_function() { :; }')
        run = observer.client.Parser._run
        calls = []
        def not_enforcing(executable, requirement, source, cancelled, **options):
            calls.append((executable, source))
            self.assertEqual(executable, '/usr/bin/true')
            self.assertEqual(source, b'')
            # Exercise real Foundation/transport/cleanup, with the constraint
            # ignored as on the failing hosted environment. No parser may start.
            return run(executable, b'', source, cancelled, **options)
        parser = observer.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        # Model a previous receipt so this negative case also runs on a genuinely
        # non-enforcing OS. The controls case proves real receipt establishment.
        metadata = json.loads((self.package / 'build.json').read_bytes())
        parser._enforced_requirement = base64.b64decode(
            metadata['binaries']['macseed-shell-parser']['launch']['requirement_data'])
        with patch.object(parser, '_run', not_enforcing), patch.object(observer.base, 'home_directory') as home_read, \
                patch.object(observer.sources, 'file_state') as source_read:
            for action in (lambda: observer.observe(str(home), parser), lambda: parser.parse(b'private() { :; }')):
                calls.clear()
                with self.assertRaisesRegex(observer.client.Invalid, '^shell_observation_functions_unavailable$'):
                    action()
                self.assertEqual(calls, [('/usr/bin/true', b'')] * 2)
                self.assertIsNone(parser._enforced_requirement)
        home_read.assert_not_called(); source_read.assert_not_called()

    def test_enforcement_preflight_unrelated_failures_and_cancellation_fail_closed(self):
        home = self.observation_home()
        for code in ('launch_failed', 'process_failed', 'timeout', 'output_limit',
                     'functions_unavailable', 'cancelled', 'process_cleanup_failed'):
            parser = observer.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
            expected = code if code in ('cancelled', 'process_cleanup_failed') else 'functions_unavailable'
            calls = []
            def failed(executable, requirement, source, cancelled, **options):
                calls.append(executable)
                self.assertEqual(executable, '/usr/bin/true')
                if options.get('enforcement_probe'):
                    raise observer.client.Invalid(code)
                return b'', 0
            with self.subTest(code=code), patch.object(parser, '_run', failed), \
                    patch.object(observer.base, 'home_directory') as read, \
                    self.assertRaisesRegex(observer.client.Invalid, '^shell_observation_' + expected + '$'):
                observer.observe(str(home), parser)
            read.assert_not_called()
            self.assertEqual(calls, ['/usr/bin/true'] * 2)
            self.assertIsNone(parser._enforced_requirement)
        parser = observer.client.Parser(package=self.package, manifest_sha256=self.manifest_sha256)
        with patch.object(observer.client, '_Task') as launch, \
                self.assertRaisesRegex(observer.client.Invalid, '^shell_observation_cancelled$'):
            parser.preflight(cancelled=lambda: True)
        launch.assert_not_called()

    def test_enforcement_preflight_requires_exact_kernel_signing_receipt(self):
        client = observer.client
        task = object.__new__(client._Task)
        task.pid = 12345
        task.poll = lambda: -signal.SIGKILL
        flags = select.KQ_NOTE_EXIT | client.NOTE_EXITSTATUS | client.NOTE_EXIT_DETAIL
        def receipt(**changes):
            values = dict(ident=task.pid, filter=select.KQ_FILTER_PROC, flags=select.KQ_EV_EOF,
                          fflags=flags, data=client.NOTE_EXIT_CSERROR | signal.SIGKILL)
            values.update(changes)
            return select.kevent(**values)
        task.exit_events = [receipt()]
        self.assertTrue(task.constraint_rejected())
        for changes in (dict(ident=12346), dict(filter=select.KQ_FILTER_READ), dict(flags=select.KQ_EV_ERROR),
                        dict(fflags=select.KQ_NOTE_EXIT), dict(data=signal.SIGKILL),
                        dict(data=0x00020000 | signal.SIGKILL),
                        dict(data=client.NOTE_EXIT_CSERROR | signal.SIGTERM), dict(data=0)):
            with self.subTest(changes=changes):
                task.exit_events = [receipt(**changes)]
                self.assertFalse(task.constraint_rejected())
        task.exit_events = [receipt(), receipt()]
        self.assertFalse(task.constraint_rejected())
        task.exit_events = [receipt()]
        task.poll = lambda: 0
        self.assertFalse(task.constraint_rejected())
        with patch.object(client.select, 'kqueue') as queue:
            task.exit_events = []; task.exit_queue = queue.return_value
            task.exit_queue.control.return_value = []
            self.assertFalse(task.constraint_rejected())

    def test_enforcement_gate_first_launch_substitution_on_actual_platform(self):
        """Always perform the swap, including on a non-enforcing hosted OS."""
        directory = self.copied_package()
        binary = directory / 'macseed-shell-parser'
        metadata = json.loads((directory / 'build.json').read_bytes())
        requirement = base64.b64decode(metadata['binaries']['macseed-shell-parser']['launch']['requirement_data'])
        run = observer.client.Parser._run
        # Independent benign classification: successful constrained execution
        # must disable Functions; a killed probe still needs the full gate.
        self.assertEqual(run('/usr/bin/true', b'', b'', lambda: False), (b'', 0))
        output, status = run('/usr/bin/true', requirement, b'', lambda: False)
        self.assertEqual(output, b''); self.assertIn(status, (0, -signal.SIGKILL))
        parser = observer.client.Parser(package=directory, manifest_sha256=self.manifest_sha256)
        source = b'f() { :; }'
        if status == 0:
            with self.assertRaisesRegex(observer.client.Invalid, '^shell_observation_functions_unavailable$'):
                parser.parse(source)
        else:
            self.assertEqual(json.loads(parser.parse(source))['status'], 'ok')
        marker = directory / 'must-not-execute'
        fixture = directory / 'replacement.c'
        fixture.write_text('#include <fcntl.h>\n#include <unistd.h>\nint main(void) { int fd=open('
            + json.dumps(str(marker)) + ',O_WRONLY|O_CREAT|O_EXCL,0600); if(fd>=0) close(fd); return 0; }\n')
        replacement = directory / 'replacement'
        subprocess.run(['xcrun', 'clang', str(fixture), '-o', str(replacement)], check=True, capture_output=True)
        builder.sign_binary(replacement)
        authorized = builder.launch_metadata(replacement, [platform.machine()], directory)
        self.assertEqual(run(str(replacement), base64.b64decode(authorized['requirement_data']), b'', lambda: False), (b'', 0))
        self.assertTrue(marker.exists()); marker.unlink()
        # A fresh Parser exercises the gate after file authentication and before
        # its first parser launch. No branch omits the executable substitution.
        parser = observer.client.Parser(package=directory, manifest_sha256=self.manifest_sha256)
        enforce = parser._require_enforcement
        swapped, launches = [], []
        def swap(requirement, cancelled):
            os.replace(replacement, binary); swapped.append(True)
            enforce(requirement, cancelled)
        def record(executable, requirement, source, cancelled, **options):
            launches.append(executable)
            return run(executable, requirement, source, cancelled, **options)
        with patch.object(parser, '_require_enforcement', swap), patch.object(parser, '_run', record), \
                self.assertRaises(observer.client.Invalid) as caught:
            parser.parse(source)
        self.assertEqual(swapped, [True])
        self.assertFalse(marker.exists())
        if status == 0:
            self.assertEqual(caught.exception.code, 'functions_unavailable')
            self.assertEqual(launches, ['/usr/bin/true'] * 2)
        else:
            self.assertIn(caught.exception.code, ('helper_untrusted', 'launch_failed', 'process_failed'))
            self.assertEqual(launches, ['/usr/bin/true'] * 3 + [str(binary)])
        self.assertNotIn(str(directory), str(caught.exception))

    def test_protected_launch_malformed_constraint_is_rejected_by_os(self):
        enforcing = self.enforcing()  # Classify with valid data, before corrupting it.
        directory = self.copied_package()
        metadata = json.loads((directory / 'build.json').read_bytes())
        record = metadata['binaries']['macseed-shell-parser']['launch']
        valid = base64.b64decode(record['requirement_data'])
        for raw in (b'\0', valid[:-1]):
            record['requirement_data'] = base64.b64encode(raw).decode('ascii')
            pin = self.fixture_manifest(directory, metadata)
            parser = observer.client.Parser(package=directory, manifest_sha256=pin)
            if enforcing:
                with self.assertRaises(observer.client.Invalid) as caught:
                    parser.parse(b'')
                self.assertIn(caught.exception.code, ('launch_failed', 'process_failed'))
            else:
                self.assert_functions_unavailable(parser, b'')

    def test_platform_security_cases_without_enforcement(self):
        # Deterministic disabled-constraint fixture, not a claim about this OS.
        # Run the existing assertions, including all three real marker swaps.
        launch = observer.client._Task._launch
        def ignored(task):
            task.api.send(task.task, 'setLaunchRequirementData:', None,
                          (observer.client.C.c_void_p,), (task.api.send(task.api.cls('NSData'), 'data'),))
            launch(task)
        cases = ('test_protected_launch_substitution_marker_and_forged_response',
                 'test_protected_launch_manifest_anchor_and_resigning',
                 'test_protected_launch_malformed_constraint_is_rejected_by_os',
                 'test_protected_launch_build_identities_and_packaging',
                 'test_enforcement_preflight_controls_and_fresh_observation',
                 'test_observation_trusted_transport_and_packaged_location',
                 'test_observation_transport_faults_deadline_cleanup_and_privacy',
                 'test_observation_exact_complex_bytes_and_determinism',
                 'test_observation_static_chains_contexts_and_zdotdir',
                 'test_observation_bare_cr_comments_never_create_commands',
                 'test_observation_ambiguous_units_and_source_relationships',
                 'test_observation_missing_unsafe_malformed_and_changed_sources',
                 'test_observation_conflicting_files_and_uncertain_loads',
                 'test_observation_resource_limits_and_cancellation')
        with patch.object(observer.client._Task, '_launch', ignored):
            for name in cases:
                with self.subTest(case=name):
                    result = unittest.TestResult()
                    type(self)(name).run(result)
                    self.assertEqual(result.testsRun, 1)
                    self.assertEqual(result.skipped, [])
                    self.assertEqual(result.errors, [])
                    self.assertEqual(result.failures, [])

    def test_enforcing_security_cases_never_accept_unavailability(self):
        for name in ('test_protected_launch_substitution_marker_and_forged_response',
                     'test_protected_launch_manifest_anchor_and_resigning',
                     'test_protected_launch_malformed_constraint_is_rejected_by_os'):
            with self.subTest(case=name):
                case = type(self)(name)
                case._platform_enforced = True
                result = unittest.TestResult()
                with patch.object(observer.client.Parser, '_require_enforcement',
                                  side_effect=observer.client.Invalid('functions_unavailable')):
                    case.run(result)
                self.assertEqual(result.testsRun, 1)
                self.assertEqual(result.skipped, [])
                self.assertFalse(result.wasSuccessful())  # Never reclassify this as non-enforcing.
                self.assertIn('functions_unavailable',
                              ''.join(detail for _, detail in result.errors + result.failures))

    def test_process_group_ownership_preserves_unrelated_and_reused_roots(self):
        processes = observer.client.processes
        rows = {1001: (1, 'root-birth', '0:00', 'helper'),
                1002: (1, 'worker-birth', '0:00', 'worker'),
                1003: (1, 'other-birth', '0:00', 'unrelated')}
        groups = {1001: 1001, 1002: 1001, 1003: 1003}
        with patch.object(processes, 'process_table', side_effect=lambda: dict(rows)), \
                patch.object(processes.os, 'getsid', return_value=999), \
                patch.object(processes.os, 'getpgid', side_effect=groups.__getitem__), \
                patch.object(processes.os, 'kill') as kill:
            ordinary = processes.ProcessTree(1001)
            self.assertEqual(set(ordinary.scan()), {1001})
            owned = processes.ProcessTree(1001, process_group=True)
            self.assertEqual(set(owned.scan()), {1001, 1002})
            del rows[1001]
            self.assertEqual(set(owned.scan()), {1002})
            del rows[1002]
            rows[1001] = (1, 'reused-pid', '0:00', 'unrelated-new-root')
            self.assertEqual(owned.scan(), {})
            self.assertTrue(owned.stop())
        kill.assert_not_called()

    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory(prefix='macseed-shell-tests-')
        cls.addClassCleanup(cls.temporary.cleanup)
        cls.work = Path(cls.temporary.name)
        # Compiler children (including swiftc --version) may retain scratch
        # directories. Keep them under this fixture's registered cleanup owner.
        for context in (patch.dict(os.environ, TMPDIR=str(cls.work)),
                        patch.object(tempfile, 'tempdir', str(cls.work))):
            context.start()
            cls.addClassCleanup(context.stop)
        supplied = os.environ.get('MACSEED_TEST_PARSER_PACKAGE')
        cls.package = Path(supplied) if supplied else cls.work / 'package'
        if not supplied:
            builder.build(cls.package, [platform.machine()])
        # Explicit test-fixture trust boundary, captured once before any mutation.
        cls.manifest_sha256 = hashlib.sha256((cls.package / 'build.json').read_bytes()).hexdigest()
        cls.binary = cls.package / 'macseed-shell-parser'
        cls.sanitized = json.loads((cls.package / 'build.json').read_text())['sanitized']
        cls.manifest = json.loads((CORPUS / 'manifest.json').read_text())
        builder.extract_sources(cls.work)
        cls.faults = cls.work / 'faults'
        subprocess.run(['xcrun', 'clang', '-std=c11', '-O2', '-DTREE_SITTER_REUSE_ALLOCATOR',
                        '-I' + str(cls.work / 'runtime/lib/include'),
                        '-I' + str(cls.work / 'runtime/lib/src'),
                        str(CORPUS / 'faults.c'), str(cls.work / 'runtime/lib/src/lib.c'),
                        '-o', str(cls.faults)], check=True, capture_output=True)

    def parse(self, data, binary=None, arguments=()):
        environment = {'PATH': '/nonexistent', 'HOME': str(self.work / 'absent-home')}
        if self.sanitized:
            # Keep the no-tool-discovery test strict; ASan otherwise warns while
            # looking for atos on the deliberately empty PATH. Checks stay on.
            environment['ASAN_OPTIONS'] = 'symbolize=0'
            environment['UBSAN_OPTIONS'] = 'symbolize=0:halt_on_error=1'
        process = subprocess.run([str(binary or self.binary), *arguments], input=data,
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=4,
                                 env=environment)
        self.assertEqual(process.stderr, b'')
        self.assertLess(len(process.stdout), 128 * 1024)
        value = json.loads(process.stdout)
        self.assertEqual(value['schema'], 1)
        self.assertEqual(value['profile'], 'zsh-default-1')
        if value['status'] == 'error':
            self.assertEqual(process.returncode, 2)
            self.assertEqual(value['definitions'], [])
            self.assertEqual(set(value), {'schema', 'profile', 'status', 'code', 'definitions'})
        else:
            self.assertEqual(process.returncode, 0)
            self.assertEqual(value['sha256'], hashlib.sha256(data).hexdigest())
            self.assertEqual(value['bytes'], len(data))
            self.assertLessEqual(value['allocation_peak'], 128 * 1024 * 1024)
            for i, definition in enumerate(value['definitions']):
                start, end = definition['span']
                self.assertTrue(0 <= start < end <= len(data))
                self.assertLessEqual(end - start, 65536)
                data[start:end].decode('utf-8')
                body_start, body_end = definition['body']
                self.assertTrue(start <= body_start < body_end <= end)
                for first, last in definition['names']:
                    self.assertTrue(start <= first < last <= body_start)
                parent = definition['parent']
                self.assertTrue(-1 <= parent < i)
                if parent >= 0:
                    first, last = value['definitions'][parent]['body']
                    self.assertTrue(first <= start < end <= last)
        return value

    def corpus(self, binary):
        for case in self.manifest:
            with self.subTest(case=case['name']):
                data = (CORPUS / case['file']).read_bytes()
                self.assertEqual(hashlib.sha256(data).hexdigest(), case['sha256'])
                result = self.parse(data, binary)
                if case['context'] == 'reject_encoding':
                    self.assertEqual(result['code'], 'invalid_encoding')
                elif not case['valid']:
                    self.assertEqual(result['code'], 'syntax_invalid')
                else:
                    self.assertEqual(result['code'], 'ok')
                    self.assertEqual([d['span'] for d in result['definitions']], case['expected'])

    def test_original_83_case_corpus_and_golden_spans(self):
        self.assertEqual(len(self.manifest), 83)
        self.corpus(self.binary)

    def test_x86_64_corpus_when_package_contains_slice(self):
        binary = self.package / 'macseed-shell-parser-x86_64'
        if not binary.exists():
            self.skipTest('x86_64 slice not in this developer package')
        # Failure to run the requested slice is a failure, never a silent skip.
        self.corpus(binary)

    def test_names_nested_anonymous_and_multiple_bindings_are_structural(self):
        data = b"function one two { inner() { :; }; }\n() { :; } arg\n"
        definitions = self.parse(data)['definitions']
        self.assertEqual([[data[a:b] for a, b in d['names']] for d in definitions],
                         [[b'one', b'two'], [b'inner'], []])
        self.assertEqual([d['parent'] for d in definitions], [-1, 0, -1])

    def test_utf8_nul_and_noncanonical_encoding_rejected(self):
        for invalid in (b'\0', b'\xff', b'\xc0\xaf', b'\xe0\x80\x80', b'\xed\xa0\x80',
                        b'\xf4\x90\x80\x80', b'\xf0\x80\x80\x80', b'\xe2\x82', b'\x80'):
            with self.subTest(encoding=invalid.hex()):
                self.assertEqual(self.parse(b'f() { print "' + invalid + b'"; }')['code'], 'invalid_encoding')

    def test_document_and_definition_byte_limits(self):
        self.assertEqual(self.parse(b'#' + b'x' * (131072 - 2) + b'\n')['code'], 'ok')
        self.assertEqual(self.parse(b' ' * 131073)['code'], 'input_limit')
        for length, expected in ((65536, 'ok'), (65537, 'definition_size_limit')):
            data = b'f() { print "' + b'x' * (length - len(b'f() { print ""; }')) + b'"; }'
            self.assertEqual(len(data), length)
            self.assertEqual(self.parse(data)['code'], expected)

    def test_definition_name_and_nesting_limits(self):
        for count, expected in ((512, 'ok'), (513, 'definition_count_limit')):
            data = b''.join(('f%d() { :; }\n' % i).encode() for i in range(count))
            result = self.parse(data)
            self.assertEqual(result['code'], expected)
            if expected == 'ok':
                self.assertEqual(len(result['definitions']), 512)
        data = b'function ' + b' '.join(('f%d' % i).encode() for i in range(17)) + b' { :; }'
        self.assertEqual(self.parse(data)['code'], 'name_count_limit')
        self.assertEqual(self.parse(b'f() { ' + b'{ ' * 40 + b':; ' + b'}; ' * 40 + b'}')['code'], 'nesting_limit')
        for nested, expected in ((30, 'ok'), (31, 'nesting_limit')):
            self.assertEqual(self.parse(b'f() { ' + b'{ ' * nested + b':; ' + b'}; ' * nested + b'}')['code'], expected)

    def test_heredoc_suffix_outside_definition_is_rejected(self):
        for data in (b'f() { :; } <<END\nhello\nEND\n',
                     b'outer() { inner() { :; } <<END\nhello\nEND\n}\n'):
            self.assertEqual(self.parse(data)['code'], 'boundary_uncertain')
        # Body heredocs remain admitted; a separate source-level heredoc is not
        # part of the definition and cannot change its exact bytes.
        data = b'f() { cat <<END\nbody\nEND\n}\ncat <<END\nother\nEND\n'
        result = self.parse(data)
        self.assertEqual(result['code'], 'ok')
        self.assertEqual(result['definitions'][0]['span'], [0, data.index(b'\ncat')])

    def test_dense_node_budget_and_hostile_input_are_bounded(self):
        self.assertEqual(self.parse(b':\n' * 12000)['code'], 'node_limit')
        for data in (b'f(){ ' * 25000, b'$(' * 50000, b';' * 131072):
            start = time.monotonic()
            result = self.parse(data)
            self.assertLess(time.monotonic() - start, 2.8)
            self.assertIn(result['code'], {'syntax_invalid', 'allocation_limit', 'timeout', 'nesting_limit', 'node_limit'})

    def test_json_output_budget_has_no_partial_definitions(self):
        unit = b'function ' + b' '.join(('n%d' % i).encode() for i in range(16)) + b' { :; }\n'
        self.assertEqual(self.parse(unit * 512)['code'], 'output_limit')

    def test_bundle_preparation_preserves_other_files_and_refuses_links(self):
        resources = (self.work / 'fixture.app/Contents/Resources').resolve()
        resources.mkdir(parents=True)
        marker = resources / 'unrelated'
        marker.write_bytes(b'preserve')
        builder.install_package(self.package, resources)
        helper = resources.parent / 'Helpers/macseed-shell-parser'
        self.assertEqual(helper.read_bytes(), self.binary.read_bytes())
        self.assertEqual(helper.stat().st_mode & 0o777, 0o755)
        self.assertEqual(self.parse(b'f() { :; }', helper)['code'], 'ok')
        builder.install_package(self.package, resources)
        self.assertEqual(marker.read_bytes(), b'preserve')
        notices = resources / 'ThirdPartyNotices'
        self.assertEqual({p.name for p in notices.iterdir()},
                         {'shell-parser-zsh-LICENSE.txt', 'shell-parser-runtime-LICENSE.txt',
                          'shell-parser-runtime-unicode-LICENSE.txt', 'shell-parser-build.json'})
        self.assertEqual({p.name for p in self.package.glob('*LICENSE')},
                         {'zsh-LICENSE', 'runtime-LICENSE', 'runtime-unicode-LICENSE'})
        pins = json.loads((builder.VENDOR / 'pins.json').read_text())
        for component, license_name, upstream_path in (
                ('zsh', 'zsh-LICENSE', 'LICENSE'),
                ('runtime', 'runtime-LICENSE', 'LICENSE'),
                ('runtime', 'runtime-unicode-LICENSE', 'lib/src/unicode/LICENSE')):
            with self.subTest(license=license_name):
                archive = builder.VENDOR / pins[component]['archive']
                self.assertEqual(hashlib.sha256(archive.read_bytes()).hexdigest(), pins[component]['sha256'])
                with tarfile.open(archive) as stream:
                    matches = [m for m in stream.getmembers()
                               if m.isfile() and m.name.split('/', 1)[-1] == upstream_path]
                    self.assertEqual(len(matches), 1)
                    expected = stream.extractfile(matches[0]).read()
                self.assertEqual((self.package / license_name).read_bytes(), expected)
                notice = notices / ('shell-parser-' + license_name + '.txt')
                self.assertEqual(notice.read_bytes(), expected)
                self.assertFalse(notice.is_symlink())
                self.assertEqual(notice.stat().st_mode & 0o777, 0o644)
        helper.unlink()
        helper.symlink_to(marker)
        with self.assertRaisesRegex(ValueError, 'unsafe_bundle_output'):
            builder.install_package(self.package, resources)
        self.assertEqual(marker.read_bytes(), b'preserve')
        with self.assertRaisesRegex(ValueError, 'output_must_not_exist'):
            builder.build(self.package, [platform.machine()])

    def test_truncation_never_admits_a_completed_start_zero_definition(self):
        # Same five units/proper-prefix family as the research experiment.
        names = ['01_braces', '16_controls', '20_substitutions',
                 '23_heredoc_quoted', '25_heredoc_queue']
        count = 0
        for name in names:
            case = next(c for c in self.manifest if c['name'] == name)
            data = (CORPUS / case['file']).read_bytes()
            end = case['expected'][0][1]
            for stop in range(end):
                result = self.parse(data[:stop])
                self.assertFalse(any(d['span'][0] == 0 for d in result['definitions']))
                count += 1
        self.assertEqual(count, 570)

    def test_privacy_no_execution_no_path_or_source_output(self):
        tripwire = self.work / 'must-not-exist'
        data = (f'PRIVATE_FUNCTION_MARKER() {{ touch "{tripwire}"; }}\n'
                f'touch "{tripwire}"\nsource "{tripwire}"\n'
                'print "$(PRIVATE_COMMAND_MARKER)"\n').encode()
        result = self.parse(data)
        self.assertEqual(result['code'], 'ok')
        serialized = json.dumps(result)
        self.assertNotIn('PRIVATE_', serialized)
        self.assertNotIn(str(self.work), serialized)
        self.assertFalse(tripwire.exists())
        self.assertEqual(self.parse(data + b'"')['code'], 'syntax_invalid')
        self.assertEqual(self.parse(data, arguments=('--mode=extended',))['code'], 'invalid_request')

    def test_watchdog_covers_incomplete_stdin_and_cancellation(self):
        for terminate in (False, True):
            with subprocess.Popen([str(self.binary)], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE) as process:
                start = time.monotonic()
                process.stdin.write(b'f() { :; }')
                process.stdin.flush()
                if terminate:
                    time.sleep(0.05)
                    process.send_signal(signal.SIGTERM)
                process.wait(timeout=3)
                self.assertLess(time.monotonic() - start, 2.8)
                response = json.loads(process.stdout.read())
                self.assertEqual(response['code'], 'cancelled' if terminate else 'timeout')
                self.assertEqual(response['definitions'], [])
                self.assertEqual(process.stderr.read(), b'')

    def test_supervisor_faults_allocation_output_rss_timeout_and_reaping(self):
        expected = {0: 'process_failed', 1: 'process_failed', 2: 'timeout', 3: 'output_limit',
                    4: 'process_failed', 5: 'allocation_limit', 6: 'allocation_limit',
                    7: 'allocation_limit', 8: 'memory_limit', 9: 'allocation_limit'}
        for scenario, code in expected.items():
            with self.subTest(scenario=scenario):
                process = subprocess.run([str(self.faults), str(scenario)], capture_output=True, timeout=3)
                self.assertEqual(process.returncode, 0)
                self.assertEqual(process.stdout, (code + '\n').encode())
                self.assertEqual(process.stderr, b'')

    def test_cancel_running_worker_and_closed_output_fail_without_leaks(self):
        with subprocess.Popen([str(self.faults), '10'], stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE) as process:
            self.assertTrue(select.select([process.stdout], [], [], 2)[0])
            self.assertEqual(process.stdout.readline(), b'ready\n')
            process.send_signal(signal.SIGTERM)
            stdout, stderr = process.communicate(timeout=2)
            self.assertEqual(process.returncode, 0)  # The harness also checks waitpid/ECHILD.
            self.assertEqual(stdout, b'cancelled\n')
            self.assertEqual(stderr, b'')
        read_fd, write_fd = os.pipe()
        os.close(read_fd)
        try:
            process = subprocess.run([str(self.binary)], input=b'f() { :; }',
                                     stdout=write_fd, stderr=subprocess.PIPE, timeout=3)
            self.assertEqual(process.returncode, 2)
            self.assertEqual(process.stderr, b'')
        finally:
            os.close(write_fd)

    def test_seeded_mutations_never_crash_or_return_unbounded_output(self):
        generator = random.Random(0x5A5348)
        valid = [c for c in self.manifest if c['valid'] and c['group'] != 'policy']
        for index in range(128):
            case = generator.choice(valid)
            data = bytearray((CORPUS / case['file']).read_bytes())
            offset = generator.randrange(len(data))
            data[offset:offset + 1] = generator.choice([b'}', b'"', b'$(', b'\n', b'', b'\0', b'\xff'])
            with self.subTest(mutation=index):
                result = self.parse(bytes(data))
                self.assertIn(result['code'], {'ok', 'syntax_invalid', 'invalid_encoding', 'boundary_uncertain'})

    def test_version_is_fixed_and_requires_no_tool_discovery(self):
        process = subprocess.run([str(self.binary), '--version'], capture_output=True, check=True,
                                 env={'PATH': '/nonexistent'})
        result = json.loads(process.stdout)
        self.assertEqual(result['grammar'], '0.8.0')
        self.assertEqual(result['runtime'], '0.27.2')
        self.assertEqual(result['revision'], '17651db6e3a413b22e148c8a57726d4b392d10f7')

    def test_typed_state_consumes_helper_evidence_without_restore_authority(self):
        case = next(row for row in self.manifest if row['name'] == '62_archive_workflow')
        raw = (CORPUS / case['file']).read_bytes()
        result = self.parse(raw)
        key, content, details = state.function_evidence(raw, json.dumps(result).encode(), 0, 0)
        first, last = case['expected'][0]
        self.assertEqual(content, raw[first:last])
        source = state.source_record('.zshrc', raw)
        load = dict(source=source['id'], parent=None, order=0, context='interactive',
                    entry='zshrc', condition='unknown', site=None)
        load['id'] = state.load_identity(load)
        item = dict(id=state.identity('function', key), kind='function', key=key,
                    source=source['id'], loads=[load['id']], details=details)
        encoded, files = state.encode(state.assemble([source], [load], [item], [], {item['id']: content}))
        self.assertEqual(files, {state.DEFINITIONS: content})
        self.assertNotIn(b'qualified', encoded)
        self.assertNotIn(b'eligible', encoded)


if __name__ == '__main__':
    unittest.main()
