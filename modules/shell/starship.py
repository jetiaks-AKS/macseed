"""Private Starship configuration admission. Never invoke TOML, Zsh or Starship."""
import os
import re
import stat
import unicodedata

MAX_BYTES = 64 * 1024
DEFAULT = '.config/starship.toml'
# Documented display modules, independent of the installed binary version. New
# executable, environment and arbitrary named tables never inherit this policy.
MODULES = set("""aws azure battery buf bun c character cmake cmd_duration cobol conda container cpp crystal
daml dart deno directory direnv docker_context dotnet elixir elm erlang fennel fortran fossil_branch
fossil_metrics gcloud git_branch git_commit git_metrics git_state git_status gleam golang gradle guix_shell
haskell haxe helm hg_branch hostname java jj_bookmark jj_change jj_metrics jj_status jobs julia kotlin
kubernetes line_break localip lua maven memory_usage meson mise mojo nats netns nim nix_shell nodejs ocaml
odin opa openstack os package perl php pijul_channel pixi pulumi purescript python quarto raku red rlang ruby
rust scala shell shlvl singularity solidity spack status sudo swift terraform time typst username vagrant
vcsh vlang xmake zig""".split())
# Common presentation fields with exceptions for modules whose schema uses
# distinct fields (e.g. battery symbols, or styles for individual segments).
FORMAT_MODULES = MODULES - {'line_break'}
STYLE_MODULES = MODULES - set('battery character fossil_metrics git_metrics jj_change jj_metrics line_break username'.split())
SYMBOL_MODULES = MODULES - set("""battery character cmd_duration directory fossil_metrics git_commit git_metrics
git_state git_status hostname jj_change jj_metrics jj_status line_break localip os shell time username""".split())
COMMON_FIELDS = {'format': FORMAT_MODULES, 'symbol': SYMBOL_MODULES, 'style': STYLE_MODULES}
FIELDS = {
    '': {'format', 'right_format', 'add_newline', 'palette'},
    'character': {'success_symbol', 'error_symbol', 'vimcmd_symbol', 'disabled', 'format'},
    'directory': {'format', 'style', 'truncation_length', 'truncate_to_repo', 'read_only', 'disabled'},
    'git_branch': {'symbol', 'style', 'format', 'disabled'},
    'git_status': {'style', 'format', 'disabled'},
    'cmd_duration': {'min_time', 'format', 'style', 'disabled'},
    'line_break': {'disabled'},
    'battery': {'full_symbol', 'charging_symbol', 'discharging_symbol', 'unknown_symbol', 'empty_symbol'},
    'git_commit': {'tag_symbol'}, 'hostname': {'ssh_symbol'},
}
LEGACY_DISPLAY_VARIABLES = {
    'character': {'symbol'}, 'directory': {'path', 'read_only', 'style'},
    'git_branch': {'symbol', 'branch', 'remote_branch', 'style'},
    'git_status': {'all_status', 'ahead_behind', 'style'}, 'cmd_duration': {'duration', 'style'},
}
VARIABLES = {section: names.copy() for section, names in LEGACY_DISPLAY_VARIABLES.items()}
VARIABLES[''] = MODULES | {'all'}
# Formatter variables are local to the module. Share profiles for repeated
# forms and add the documented module-specific fields where needed.
for modules, variables in (
    ('buf bun c cpp cmake cobol crystal daml dart deno dotnet elixir elm erlang fennel fortran gleam golang gradle '
     'haskell haxe helm java julia kotlin lua maven mojo nim nodejs ocaml odin opa package perl php pixi '
     'purescript python quarto raku red rlang ruby rust scala solidity swift typst vagrant vlang xmake zig', 'version'),
    ('aws', 'profile region duration'), ('azure', 'subscription'), ('battery', 'percentage'),
    ('c cpp', 'name'), ('conda pixi spack', 'environment'), ('container nats netns nix_shell', 'name'),
    ('direnv', 'loaded allowed'), ('docker_context kubernetes', 'context'), ('dotnet', 'tfm'),
    ('elixir', 'otp_version'), ('fossil_branch hg_branch', 'branch'),
    ('fossil_metrics git_metrics jj_metrics', 'added deleted added_style deleted_style'),
    ('gcloud', 'account domain region'), ('git_commit', 'hash tag'), ('git_state', 'state progress_current progress_total'),
    ('hostname', 'ssh_symbol hostname'), ('jj_bookmark', 'bookmark remote diverged overflow_count'),
    ('jj_change', 'change'), ('jj_status', 'all'), ('jobs', 'number'), ('kubernetes', 'namespace'),
    ('localip', 'localipv4'), ('memory_usage', 'ram swap'), ('meson openstack', 'project'),
    ('mise', 'health'), ('nix_shell', 'state'), ('ocaml', 'switch_indicator switch_name'), ('openstack', 'cloud'),
    ('pijul_channel', 'channel'), ('pulumi', 'stack'), ('python', 'pyenv_prefix virtualenv'), ('raku', 'vm_version'),
    ('shell', 'indicator'), ('singularity', 'env'), ('status', 'status'), ('terraform', 'workspace'),
    ('time', 'time'), ('username', 'user'), ('vcsh', 'repo'),
):
    for module in modules.split():
        VARIABLES.setdefault(module, set()).update(variables.split())
WORD = r'[A-Za-z][A-Za-z0-9_]{0,31}'
TABLE = re.compile(r'\[(' + WORD + r'(?:\.' + WORD + r')?)\][ \t]*(?:#.*)?')
FORMAT_TOKEN = re.compile(r'\$\{([a-z][a-z0-9_]*)\}|\$([a-z][a-z0-9_]*)')
ENTRY = re.compile(r'''([A-Za-z_][A-Za-z_0-9]*|"\$schema"|'\$schema')[ \t]*=[ \t]*("[^"\\]*"|'[^']*'|true|false|0|[1-9][0-9]{0,5})[ \t]*(?:#.*)?''')


def path_supported(path):
    return isinstance(path, str) and (path == DEFAULT or
        re.fullmatch(r'\.config/starship/[a-zA-Z0-9_-]{1,48}\.toml', path) is not None)


def display_string(value, variables):
    # Reject shell escapes, prompt-percent expansion, invisible controls and
    # substitutions. A dollar may introduce only a documented Starship variable.
    if len(value) > 1024:
        return False
    def token(match):
        return 'v' if (match[1] or match[2]) in variables else '$'
    literal = FORMAT_TOKEN.sub(token, value)
    return all(char.isalnum() or char in " []():#.,_-+/>|~@" or
               ord(char) > 127 and unicodedata.category(char) in {'So', 'Sm', 'Sk', 'Pd', 'Po', 'Co'}
               for char in literal)


def admitted(raw, sensitive):
    """A positive, single-line TOML subset for the supported Python 3.9 runtime."""
    if type(raw) is not bytes or not 0 < len(raw) <= MAX_BYTES:
        return False
    try:
        text = raw.decode('utf-8')
    except UnicodeError:
        return False
    text = text.replace('\r\n', '\n')
    if sensitive.search(text) or any(unicodedata.category(c) in {'Cc', 'Cf', 'Zp', 'Zl'}
                                      and c not in '\t\n' for c in text):
        return False
    tables, seen, palette_names = set(), set(), set()
    section = selected_palette = ''
    for line in text.split('\n'):
        line = line.strip(' \t')
        if not line or line.startswith('#'):
            continue
        table = TABLE.fullmatch(line)
        if table:
            section = table[1]
            if section in tables or section not in MODULES and section != 'os.symbols' and not section.startswith('palettes.'):
                return False
            tables.add(section)
            continue
        entry = ENTRY.fullmatch(line)
        if not entry or (section, entry[1].strip('"\'')) in seen:
            return False
        key, value = entry.groups()
        key = key.strip('"\'')
        seen.add((section, key))
        quoted = value[0] in ('"', "'")
        string = value[1:-1] if quoted else ''
        if (section, key) == ('', '$schema'):
            if string != 'https://starship.rs/config-schema.json':
                return False
        elif section.startswith('palettes.'):
            if not re.fullmatch(WORD, key) or not re.fullmatch(r'#[0-9a-fA-F]{6}', string):
                return False
            palette_names.add(section.split('.')[1])
        elif section == 'os.symbols':
            if not re.fullmatch(WORD, key) or not quoted or not display_string(string, set()):
                return False
        elif key == 'disabled' and section in MODULES and value == 'true':
            continue
        elif key not in FIELDS.get(section, ()) and section not in COMMON_FIELDS.get(key, ()):
            return False
        elif key in ('disabled', 'add_newline', 'truncate_to_repo'):
            if value not in ('true', 'false'):
                return False
        elif key in ('min_time', 'truncation_length'):
            if not value.isascii() or not value.isdecimal():
                return False
        elif key == 'palette':
            if not re.fullmatch(WORD, string):
                return False
            selected_palette = string
        else:
            variables = VARIABLES.get(section, set()) if key in ('format', 'right_format') else set()
            if key in FIELDS.get(section, ()):
                variables = variables | LEGACY_DISPLAY_VARIABLES.get(section, set())
            if section in FORMAT_MODULES and key == 'format':
                variables = variables | {'symbol', 'style'}
            if key in ('format', 'right_format') and value.startswith("'"):
                # Single-quoted TOML preserves the backslash for Starship's
                # literal bracket/parenthesis syntax. All other escapes fail.
                string = re.sub(r'\\([()\[\]])', r'\1', string)
            if not quoted or not display_string(string, variables):
                return False
    return bool(seen) and (not selected_palette or selected_palette in palette_names)


def file_observation(home, path, recovery, sensitive, ignore_pending=(), *, qualify_creation=False):
    """Bind the existing parent chain, absence or exact file without following links."""
    if not path_supported(path) or not recovery.sources.portable(path) or sensitive.search(path):
        raise recovery.base.Invalid('unsafe_destination')
    parents = []
    parts = path.split('/')
    for index in range(len(parts)):
        relative = '/'.join(parts[:index + 1])
        with recovery.sources.parent(home, relative) as (directory, leaf, check):
            parents.append(check())
            if any(name.startswith('.macseed-shell-pending-') and
                   ('/'.join(parts[:index]) or '.', name) not in ignore_pending for name in os.listdir(directory)):
                raise recovery.base.Invalid('publication_uncertain')
            try:
                info = os.stat(leaf, dir_fd=directory, follow_symlinks=False)
            except FileNotFoundError:
                if qualify_creation:
                    recovery.sources.swap_supported(directory)
                check()
                missing = ['/'.join(parts[:j + 1]) for j in range(index, len(parts) - 1)]
                return None, None, parents, missing
            if index < len(parts) - 1:
                if not stat.S_ISDIR(info.st_mode):
                    raise recovery.base.Invalid('unsafe_destination')
                continue
            mode = stat.S_IMODE(info.st_mode)
            if mode not in (0o600, 0o640, 0o644):
                raise recovery.base.Invalid('unsafe_file')
            raw, stamp = recovery.sources.file_state(home, path, ignore_pending, limit=MAX_BYTES)
            if raw is None or recovery.base.stamp(info) != stamp[0]:
                raise recovery.base.Invalid('target_changed')
            # Exclude files carrying quarantine or other unsupported metadata.
            recovery.opaque_metadata(directory, leaf, version=4)
            if recovery.base.stamp(os.stat(leaf, dir_fd=directory, follow_symlinks=False)) != stamp[0]:
                raise recovery.base.Invalid('target_changed')
            check()
            if not admitted(raw, sensitive):
                raise recovery.base.Invalid('unsupported_configuration')
            return raw, mode, (parents, stamp), []


SHADOWS = set("""alias autoload builtin command eval export functions source typeset setopt unsetopt
precmd preexec chpwd periodic zshaddhistory zshexit zsh_directory_name add-zsh-hook add-zle-hook-widget
unset zle zmodload""".split())


def route_statements(files, login, bounded):
    """Expand only observed, standalone literal source edges in execution order."""
    def visit(path, chain):
        file = files.get(path)
        if file and file['status'] == 'missing' and not chain:
            return
        if (not file or file['status'] not in ('observed', 'partial') or path in chain or
                not file.get('all_outer_bounded')):
            raise ValueError('source_prerequisite')
        spans = bounded(file)
        if spans is None:
            raise ValueError('source_prerequisite')
        children = {tuple(span): name for command, name, span in file['commands'] if command == 'source'}
        definitions = {tuple(details['span']): name for name, _, details in file['units']}
        definitions.update(file.get('integration_aliases', {}))
        bindings = {tuple(span): (kind, key, ir) for kind, key, ir, span in file.get('environment', ())}
        for site in spans:
            if site in children:
                yield from visit(children[site], (*chain, path))
            else:
                yield path, file, site, definitions.get(site), bindings.get(site)
    for path in ('.zshenv', '.zprofile', '.zshrc', '.zlogin') if login else ('.zshenv', '.zshrc'):
        yield from visit(path, ())


def startup_config(files, init_path, site, home, *, bounded, control_parameter, executable=None, bare=False,
                   absent=None):
    """Qualify declaration intent across both interactive routes without executing either."""
    if (init_path != '.zshrc' or os.environ.get('ZDOTDIR', home) != home or
            'FPATH' in os.environ or any(key.startswith(('DYLD_', 'LD_')) for key in os.environ)):
        raise ValueError('source_prerequisite')
    if bare and not executable:
        raise ValueError('tool_observation_prerequisite')
    routes = [route_config(files, init_path, site, login, bounded, control_parameter, executable, absent)
              for login in (False, True)]
    selected = routes[0][0]
    if routes[1][0] != selected:
        raise ValueError('source_prerequisite')
    if bare and all(inherited for _, inherited in routes):
        raise ValueError('tool_observation_prerequisite')
    if any(inherited for _, inherited in routes):
        check_inherited_lookup(executable)
    inherited = os.environ.get('STARSHIP_CONFIG')
    if inherited and inherited != os.path.join(home, selected):
        raise ValueError('source_prerequisite')
    return selected


def check_inherited_lookup(executable):
    """Ambient PATH can contradict an observed intent, never establish one."""
    entries = os.get_exec_path()
    if len(entries) > 128:
        raise ValueError('tool_observation_prerequisite')
    for directory in entries:
        if not os.path.isabs(directory):
            raise ValueError('tool_observation_prerequisite')
        candidate = os.path.join(directory, 'starship')
        try:
            os.lstat(candidate)
        except FileNotFoundError:
            continue
        if candidate != executable:
            raise ValueError('tool_observation_prerequisite')
        return


def path_prefix(ir, previous):
    """Keep only a statically established prefix; inherited PATH starts unknown."""
    spec = ir['path']
    if ir['guard'] or spec['action'] not in ('prefix', 'replace'):
        return []
    prefix = []
    for parts in spec['components']:
        if len(parts) == 1 and parts[0][0] == 'literal' and parts[0][1].startswith('/'):
            prefix.append(parts[0][1])
        elif len(parts) == 1 and parts[0][:2] in (['reference', 'PATH'], ['reference', 'path']):
            if spec['action'] == 'prefix' and parts == spec['components'][-1]:
                prefix.extend(previous)
            break
        elif (len(parts) == 2 and parts[0] in (['home', 'HOME'], ['reference', 'HOME', None, None, 'quoted'],
                ['reference', 'HOME', None, None, 'bare']) and parts[1] in (['literal', '/bin'], ['literal', '/.local/bin'])):
            prefix.append('~' + parts[1][1])
        else:
            break
    return prefix[:32]


def route_config(files, init_path, site, login, bounded, control_parameter, executable, absent=None):
    config, xdg, leading, active = DEFAULT, None, None, False
    inherited_lookup = False
    for path, file, span, name, declaration in route_statements(files, login, bounded):
        start, end = span
        if span in file.get('starship_brew', {}):
            if active:
                raise ValueError('source_prerequisite')
            leading = [file['starship_brew'][span]]
            continue
        if not declaration:
            if active and name and re.fullmatch(r'[A-Za-z][A-Za-z0-9_.-]*', name) and not (
                    name.startswith(('TRAP', 'starship', 'prompt_', 'zle-')) or name in SHADOWS):
                continue
            if active and file['raw'][start:end] == b'setopt interactivecomments':
                continue
            raise ValueError('source_prerequisite')
        kind, key, ir = declaration
        if ir.get('integration_contract') and span in file.get('recognized_integrations', ()):
            continue
        if kind == 'initializer':
            if key != 'Starship' or path != init_path or start != site or active:
                raise ValueError('source_prerequisite')
            # Both historical spellings allow the hook generator to consult PATH.
            # Only the parser-admitted command-scoped assignment binds its lookup.
            if executable and not file['raw'][start:end].startswith(b'eval "$(PATH='):
                directory = os.path.dirname(executable)
                if leading is None:
                    inherited_lookup = True
                elif directory not in leading or any(not absent or not absent(entry)
                        for entry in leading[:leading.index(directory)]):
                    raise ValueError('tool_observation_prerequisite')
            active = True
        elif kind == 'path-operation':
            leading = path_prefix(ir, leading or [])
        elif kind == 'variable':
            for member in ir.get('members', [dict(name=key, declaration=ir)]):
                variable, value = member['name'], member['declaration']
                if variable in ('STARSHIP_CONFIG', 'XDG_CONFIG_HOME'):
                    if active or value['guard'] or value['form'] != 'export' or value['operator'] != '=':
                        raise ValueError('source_prerequisite')
                    parts = value['words']
                    if len(parts) != 1 or len(parts[0]) != 2 or parts[0][1][0] != 'literal':
                        raise ValueError('source_prerequisite')
                    root, suffix = parts[0][0], parts[0][1][1]
                    if not suffix.startswith('/'):
                        raise ValueError('source_prerequisite')
                    if root == ['home', 'HOME'] or root in (
                            ['reference', 'HOME', None, None, 'quoted'], ['reference', 'HOME', None, None, 'bare']):
                        dest = suffix[1:]
                    elif xdg and root in (['reference', 'XDG_CONFIG_HOME', None, None, 'quoted'],
                                          ['reference', 'XDG_CONFIG_HOME', None, None, 'bare']):
                        dest = xdg + suffix
                    else:
                        raise ValueError('source_prerequisite')
                    if variable == 'XDG_CONFIG_HOME' and dest == '.config':
                        xdg = dest
                    elif variable == 'STARSHIP_CONFIG' and path_supported(dest):
                        config = dest
                    else:
                        raise ValueError('source_prerequisite')
                elif control_parameter(variable) or variable.startswith(('STARSHIP_', 'ZSH_', 'DYLD_', 'LD_', 'HOMEBREW_', 'PATH_HELPER_')) or variable in (
                        'HOME', 'ZDOTDIR', 'fpath', 'FPATH', 'PATH', 'path', 'PROMPT', 'RPROMPT'):
                    raise ValueError('source_prerequisite')
        elif kind == 'setting' and ir.get('group') == 'completion' and ir.get('directory') and span not in file.get('integration_fpath', ()):
            # The upstream Zsh hooks autoload helpers through fpath.
            raise ValueError('source_prerequisite')
    if not active:
        raise ValueError('source_prerequisite')
    return config, inherited_lookup
