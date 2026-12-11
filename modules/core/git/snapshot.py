"""Bundle admission and item projection for the native git.conf snapshot."""
import importlib.util
from pathlib import Path
import subprocess
import re
import unicodedata

DIRECTORY = Path(__file__).resolve().parent
CATALOG = {key: (version, form) for key, version, form in
           (row.split('\t') for row in (DIRECTORY / 'settings.tsv').read_text().splitlines())}
NAMES = {key.lower(): key for key in CATALOG}
spec = importlib.util.spec_from_file_location('global_ignore', DIRECTORY / 'global_ignore.py')
ignore = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ignore)

spec = importlib.util.spec_from_file_location('git_profiles', DIRECTORY / 'profiles.py')
profiles = importlib.util.module_from_spec(spec)
spec.loader.exec_module(profiles)


spec = importlib.util.spec_from_file_location('git_preferences', DIRECTORY / 'preferences.py')
preferences = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preferences)


def form_for(key):
    if key in CATALOG:
        return CATALOG[key][1]
    if preferences.ALIAS_ID.fullmatch(key):
        return 'preference'
    if re.fullmatch(r'macseed\.profile-[a-z0-9-]{1,42}-[0-9a-f]{24}',key):
        return 'profile'
    raise ValueError('unsupported Git item')


def item_version(key, value):
    if key not in CATALOG:
        return 4
    version, form = CATALOG[key]
    if key == 'push.default' and value == b'matching':
        return 4
    if key.startswith('alias.') or key=='core.editor':
        return int(version) if value.decode() in form.split(';') else 4
    if key=='macseed.globalIgnore' and value.startswith(b'path-'):
        return 4
    if form=='profile' and profiles.decode(key,value)[0]>1:
        return 4
    return int(version)


def records(raw):
    if b'\0' in raw:
        raise ValueError('invalid Git configuration')
    result = subprocess.run(['git', 'config', '--file', '-', '--no-includes', '--null', '--list'],
                            input=raw, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=30)
    if result.returncode:
        raise ValueError()
    items = {}
    ordinary_aliases, subsection_aliases = set(), set()
    paths = []
    relationships = []
    for record in result.stdout.split(b'\0')[:-1]:
        name, sep, value = record.partition(b'\n')
        key = NAMES.get(name.decode('ascii'), name.decode('ascii'))
        if not sep or not key or key in items or len(items) >= 2048:
            raise ValueError()
        if key.startswith('macseed.') and len(raw) > 1024 * 1024:
            raise ValueError()
        form = form_for(key)
        if form == 'profile':
            profile = profiles.decode(key, value)
            relationships.append(profile)
            paths.append(profile[2])
        elif form in ('ignore','attributes'):
            kind, _ = ignore.decode(value,form)
            paths.append(ignore.path_for(kind,form))
        elif form=='preference':
            preferences.decode(key,value)
        elif key.startswith('alias.'):
            preferences.alias_value(value.decode())
        elif key=='core.editor':
            if value.decode() not in preferences.EDITORS:
                raise ValueError()
        elif form == 'identity':
            profiles.default_identity(value.decode('utf-8'))
        elif form == 'branch':
            if ignore.EXCLUDED_CONTENT.search(value):
                raise ValueError()
            branch = subprocess.run(['git', 'check-ref-format', '--branch', value], cwd='/',
                                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
            if branch.returncode:
                raise ValueError()
        elif value.decode('ascii') not in form.split(';'):
            raise ValueError()
        if key.startswith(('alias.', 'macseed.alias-')):
            native = key if key.startswith('alias.') else preferences.decode(key, value)[0][0][0]
            name = preferences.physical(native).casefold()
            if native.endswith('.command'):
                if name in ordinary_aliases:
                    raise ValueError('ambiguous alias declaration')
                subsection_aliases.add(name)
            else:
                if name in ordinary_aliases or name in subsection_aliases:
                    raise ValueError('ambiguous alias declaration')
                ordinary_aliases.add(name)
        items[key] = value
    qualified = []
    for path in paths:
        name = unicodedata.normalize('NFC', path).casefold() + '/'
        if any(other.startswith(name) or name.startswith(other) for other in qualified):
            raise ValueError('shared Git data destination')
        if any((p[1].casefold() + '/').startswith(name) for p in relationships):
            raise ValueError('Git data file conflicts with project scope')
        qualified.append(name)
    profiles.compatible(relationships)
    return items


def project(raw, selection):
    items = records(raw)
    if len(selection) != len(set(selection)) or set(selection) - items.keys():
        raise ValueError()
    # Quote native config values without passing identity or ignore data in argv.
    output = bytearray()
    for key, value in items.items():
        if key in selection:
            section, variable = key.split('.')
            quoted = value.replace(b'\\', b'\\\\').replace(b'"', b'\\"').replace(b'\n', b'\\n').replace(b'\t', b'\\t')
            output.extend(f'[{section}]\n\t{variable} = "'.encode() + quoted + b'"\n')
    return bytes(output)


def capabilities(raw, selection):
    items = records(raw)
    if set(items) != set(selection) or len(selection) != len(items):
        raise ValueError()
    version = max((item_version(key,value) for key,value in items.items()), default=1)
    return {'git-configuration': version} if version > 1 else {}

def dynamic_labels(raw):
    labels = {}
    for key, value in records(raw).items():
        if key.startswith('macseed.alias-'):
            native = preferences.decode(key, value)[0][0][0]
            labels[key] = 'Alias: ' + preferences.physical(native)
        elif key.startswith('macseed.profile-'):
            path = profiles.decode(key, value)[2]
            labels[key] = 'Identity: ' + profiles.profile_name(path)
    return labels


if __name__ == '__main__':
    import sys
    if len(sys.argv) == 1:
        for key, label in dynamic_labels(sys.stdin.buffer.read()).items():
            print(key, label, sep='\t')
    else:
        try:
            mode, origin, key, action = sys.argv[1:]
            if mode not in ('scalar', 'scalar-plan') or key not in CATALOG or key.startswith('macseed.'):
                raise ValueError()
            request = sys.stdin.buffer.read(1024 * 1024 + 1)
            if len(request) > 1024 * 1024:
                raise ValueError()
            old, new = request.decode().split('\0')
            record = preferences.append_records(b'', [], [(key.lower(), new)])
            if records(record) != {key: new.encode()}:
                raise ValueError()
            preferences.scalar(preferences.Preferences(scalar=True), mode, origin, key, action, old, new)
        except (ValueError, KeyError, OSError, subprocess.SubprocessError):
            sys.exit(2)
