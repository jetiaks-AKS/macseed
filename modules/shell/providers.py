"""Inspect target-owned Zsh provider installations. No provider process is launched."""
import ctypes
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import platform
import re
import stat
import struct
import subprocess

spec = importlib.util.spec_from_file_location('provider_file_policy', Path(__file__).with_name('aliases.py'))
file_policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(file_policy)


class Unqualified(ValueError):
    pass


# SHA-256 from static.rust-lang.org/rustup/archive/{1.28.2,1.29.3}/<target>/rustup-init.sha256.
RUSTUP = {
    'arm64': {'20ef5516c31b1ac2290084199ba77dbbcaa1406c45c1d978ca68558ef5964ef5',
              '63752a1919a3a4793173ec70f8f212621a7ce38ba6a246095984482f4de20f9f'},
    'x86_64': {'9c331076f62b4d0edeae63d9d1c9442d5fe39b37b05025ec8d41c5ed35486496',
               'bc107f1fb0228de7fa32413c89c1b305cea9cd256e94b01150cd054128145429'},
}
# Historical exact-eval recipes require evidence for the program they will run.
# New declarative environment and directory contracts never consult this table.
BREW_OS = (('utils/os.sh', 'c83eacf7b72cfffac02b87973622bb5b66f6d6ca6e9d80d27b922e5dc0318fa6'),)
BREW_PARENT_SHELLENV = '04e6506a4649dfb1ac6c6576a8fbdf086cc6136b8da8b3c2078b02e207792ef8'
BREW_RELEASES = {
    ('8a25c9c7911374cec315b223c4fddbba6843b49f688a4f3b085567a677d368bc',
     '206042147db08a4815f03944df148c3671db36f2919426cedadb555d3a465c3c',
     '4725adb705296bde080c222cf12fbaae03593114edce2b699140ba3b05675a3e'): ((), False),  # 5.0.0
    ('c9a27029eb72dab04f4595041f7670bb03b4cb467297abba817883afb23e0bf3',
     'e4ffb52d887309fb53737d4080b705615ee603556542f60663229070f171431e',
     BREW_PARENT_SHELLENV): (BREW_OS, True),  # 7.0.11
    ('c9a27029eb72dab04f4595041f7670bb03b4cb467297abba817883afb23e0bf3',
     'c449628d32f7a5e3442057b82c6472ecc596f7623be1619fb0eb2de9202bd26d',
     BREW_PARENT_SHELLENV): (BREW_OS, False),  # 7.0.15
}
# Digests of uncompressed macOS executables from the official jdx/mise
# release assets for v2025.11.7 and v2026.11.10.
MISE_RELEASES = {
    'arm64': {'43de9d6ec62c821c0301fd1e8250e2b436cce42532a9eaffbb919e1717925bb9',
              '3f4ba9d21c6f2170048d0870fd98ab287e04730b76a6fc8e83964d59c80eb704'},
    'x86_64': {'9abdb272462159259cae02efbc2bbf37d931aa90c20ff070e1f8fcfc38e4b0ab',
               '7eab8054d301b75dcbd93440ff184bee6864d95799cfdc4a00ce858313b68783'},
}
# Sorted relative names and SHA-256 of all regular files in the upstream v2.6.14 trees.
PYENV_LIBEXEC = '1c4a154f6d640ef24404140fd4c0216ecc9a301fec809714283b47aee09d69f8'
PYENV_REHASH = 'ac82f9480846c750e611d686683244a83483b1524e721087591e607e3d842199'
PYENV_COMPLETION = 'ed89a8042c37c1df64a5ac8d449f06709f137b26b1b01f2d4adc75ff8f303f9b'
# SHA-256 of bin/<formula> after validating the official bottle blob against
# formulae.brew.sh's independent SHA-256. Includes available macOS platforms.
FORMULA_BINARIES = {
    ('fnm', 'arm64'): {'ad84e0f4d941a0363fe4f58ef0fc36daea59fff84ea5d09c0a5bcc87c41bc72c',
                       'dee5acc82725a109d74989219b9adf2ec22f7bd58e8cf043b043a127ffe2c9b3',
                       '0eef8ee5288bdb248bbf0fde9b66cd266344e62514d3bc697c7f76d3030a626b',
                       'e3ea80a3d0af9d5115c9bb4a859431ac4b493a850f4621e1972ae896170f3663'},
    ('fnm', 'x86_64'): {'d5a6bbc3021be08ad960647d000ffccd10b46badc62f8b3730bd6873b8d0a41a'},
    ('direnv', 'arm64'): {'aafe35e8edbcfeaf2948f34d96dc40b5813152dcffe4002e53b34b470428aed0',
                          'e0bffc81769ea003bf37216e35b63fab6bb1c75f01889a779fd71a68a1b647de',
                          'c655c839adcdda53996f420edfd478beef9240adbb13ef98688cfb89634d1c97'},
    ('mise', 'arm64'): {'c847cd20edab31601a6403829686c7933c664c85dd614baab0a36dd8f656bcd7',
                        '11a99e80f733a502dbd3b82ef2a01ce5ab0ee170ea03dd4116f58924265ec119',
                        'bc2bbae7b2096e701fd4bfab4517edf93834e1d912a1a7f5ee3c8fe0c4c9fd69'},
}



def _stamp(path, evidence, *, directory=False, executable=False):
    info = path.lstat()
    safe_group = info.st_gid in (0, 80)
    if (info.st_uid not in (0, os.getuid()) or info.st_mode & 0o002 or
            info.st_mode & 0o020 and not safe_group or
            not (stat.S_ISDIR(info.st_mode) if directory else stat.S_ISREG(info.st_mode)) or
            executable and not info.st_mode & 0o111):
        raise Unqualified('tool_observation_prerequisite')
    flags = os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW | (os.O_DIRECTORY if directory else 0)
    fd = os.open(path, flags)
    try:
        if file_policy.stamp(os.fstat(fd)) != file_policy.stamp(info):
            raise Unqualified('tool_observation_prerequisite')
        file_policy.acl_safe(fd)
    finally:
        os.close(fd)
    # Directory times change during unrelated and protected Shell publication.
    identity = [info.st_dev, info.st_ino, info.st_uid, info.st_gid, info.st_mode,
                *([] if directory else [info.st_size, info.st_ctime_ns, info.st_mtime_ns])]
    previous = evidence.get(str(path))
    if previous is not None and previous[:len(identity)] != identity:
        raise Unqualified('tool_observation_prerequisite')
    evidence[str(path)] = identity
    return info


def _checked(path, evidence, executable=False):
    for directory in reversed(path.parents):
        _stamp(directory, evidence, directory=True)
    return _stamp(path, evidence, executable=executable)


def _bytes(path, evidence, limit, *, executable=False):
    info = _checked(path, evidence, executable=executable)
    if info.st_size > limit:
        raise Unqualified('tool_observation_prerequisite')
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, 'rb') as stream:
        if os.fstat(fd) != info:
            raise Unqualified('tool_observation_prerequisite')
        raw = stream.read(limit + 1)
        after = os.fstat(fd)
        if (len(raw) != info.st_size or after.st_ctime_ns != info.st_ctime_ns or
                path.lstat().st_ino != info.st_ino):
            raise Unqualified('tool_observation_prerequisite')
    evidence[str(path)].append(hashlib.sha256(raw).hexdigest())
    return raw


def _native_binary(path, evidence, *, allowed):
    info = _checked(path, evidence, executable=True)
    if info.st_size > 192 * 1024 * 1024:
        raise Unqualified('tool_observation_prerequisite')
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), 'rb') as stream:
        digest = hashlib.sha256()
        for data in iter(lambda: stream.read(1024 * 1024), b''):
            if stream.tell() > info.st_size:
                raise Unqualified('tool_observation_prerequisite')
            digest.update(data)
        if (file_policy.stamp(info) != file_policy.stamp(os.fstat(stream.fileno())) or
                file_policy.stamp(info) != file_policy.stamp(path.lstat()) or
                (allowed is not None and digest.hexdigest() not in allowed)):
            raise Unqualified('tool_observation_prerequisite')
        _native_image(stream.fileno())
    evidence[str(path)].append(digest.hexdigest())
    return info


def _release_binary(path, evidence, allowed):
    if not allowed:
        raise Unqualified('tool_observation_prerequisite')
    return _native_binary(path, evidence, allowed=allowed)


def _native_image(fd):
    """Read the authenticated Mach-O slice and its immediate loader prerequisites."""
    bad = 'tool_observation_prerequisite'
    cpu = {'arm64': 0x0100000c, 'x86_64': 0x01000007}.get(platform.machine())
    header = os.pread(fd, 4096, 0)
    offsets = [0]
    if header[:4] in (b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf'):
        width = 20 if header[3] == 0xbe else 32
        count = int.from_bytes(header[4:8], 'big')
        if not 0 < count <= 32 or len(header) < 8 + width * count:
            raise Unqualified(bad)
        offsets = [int.from_bytes(header[i+8:i+(12 if width == 20 else 16)], 'big')
                   for i in range(8, 8 + width * count, width) if int.from_bytes(header[i:i+4], 'big') == cpu]
        if not offsets:
            raise Unqualified(bad)
    for offset in offsets:
        _native_slice(fd, offset, cpu)


def _native_slice(fd, offset, cpu):
    bad = 'tool_observation_prerequisite'
    header = os.pread(fd, 32, offset)
    if (len(header) < 32 or header[:4] != b'\xcf\xfa\xed\xfe' or
            int.from_bytes(header[4:8], 'little') != cpu or int.from_bytes(header[12:16], 'little') != 2):
        raise Unqualified(bad)
    count, size = struct.unpack_from('<II', header, 16)
    if count > 1024 or size > 1024 * 1024:
        raise Unqualified(bad)
    table = os.pread(fd, size, offset + 32)
    cached = getattr(ctypes.CDLL(None), '_dyld_shared_cache_contains_path', None)
    if cached:
        cached.argtypes, cached.restype = [ctypes.c_char_p], ctypes.c_bool
    current = [int(v) for v in platform.mac_ver()[0].split('.')[:3]]
    os_version = int.from_bytes(bytes([0, *(current + [0, 0])[:3]]), 'big')
    index = 0
    for _ in range(count):
        if index + 8 > len(table):
            raise Unqualified(bad)
        command, length = struct.unpack_from('<II', table, index)
        if length < 8 or index + length > len(table):
            raise Unqualified(bad)
        cmd = command & 0x7fffffff
        if cmd in (0xc, 0x18, 0x1f, 0x20, 0x23, 0xe):
            if length < 12:
                raise Unqualified(bad)
            start = struct.unpack_from('<I', table, index + 8)[0]
            name = table[index+start:index+length].split(b'\0', 1)[0]
            if (not name.startswith((b'/usr/lib/', b'/System/Library/')) or os.path.normpath(name) != name or
                    not (os.path.isfile(name) or cached and cached(name))):
                raise Unqualified(bad)
        if cmd == 0x32 and (length < 24 or struct.unpack_from('<I', table, index + 8)[0] != 1 or
                             struct.unpack_from('<I', table, index + 12)[0] > os_version):
            raise Unqualified(bad)
        if cmd == 0x24 and (length < 16 or struct.unpack_from('<I', table, index + 8)[0] > os_version):
            raise Unqualified(bad)
        index += length
    if index != size:
        raise Unqualified(bad)


def _prefixes(evidence):
    # A custom prefix requires target-local administrator enrollment. A prefix
    # found only in the imported invocation cannot nominate a trusted program.
    prefixes = [Path('/opt/homebrew'), Path('/usr/local')]
    marker = Path('/private/etc/paths.d/homebrew')
    try:
        if marker.lstat().st_uid != 0:
            raise Unqualified('tool_observation_prerequisite')
        for entry in _bytes(marker, evidence, 4096).decode().splitlines():
            if re.fullmatch(r'/(?:[A-Za-z0-9_.-]+/){1,8}bin', entry) and '..' not in entry.split('/'):
                prefixes.append(Path(entry).parent)
    except FileNotFoundError:
        pass
    return list(dict.fromkeys(prefixes))


def brew_layout(prefix, evidence):
    """Establish installed relationships without granting permission to execute brew."""
    repo = prefix / 'Homebrew' if prefix == Path('/usr/local') else prefix
    brew = repo / 'bin/brew'
    launcher = _bytes(brew, evidence, 131072, executable=True)
    if (prefix == Path('/usr/local') and platform.machine() != 'x86_64' or
            prefix == Path('/opt/homebrew') and platform.machine() != 'arm64'):
        raise Unqualified('tool_observation_prerequisite')
    if not re.fullmatch(rb'#!/bin/(?:ba)?sh(?: -[A-Za-z]+)?', launcher.partition(b'\n')[0]):
        raise Unqualified('tool_observation_prerequisite')
    _checked_directory(repo / 'Library/Homebrew', evidence)
    if repo != prefix:
        link = prefix / 'bin/brew'
        _checked_directory(link.parent, evidence)
        _linked_file(link, brew, evidence)
    return repo, brew


def _checked_directory(path, evidence):
    for directory in (*reversed(path.parents), path):
        _stamp(directory, evidence, directory=True)


def _linked_file(link, expected, evidence):
    info = link.lstat()
    if not stat.S_ISLNK(info.st_mode) or info.st_uid not in (0, os.getuid()):
        raise Unqualified('tool_observation_prerequisite')
    target = os.readlink(link)
    if target not in (os.path.relpath(expected, link.parent), str(expected)):
        raise Unqualified('tool_observation_prerequisite')
    evidence[str(link)] = [info.st_dev, info.st_ino, info.st_ctime_ns, target]


def brew_completions(directory, evidence):
    """Qualify the Homebrew completion capability, binding this observation to target files."""
    prefixes = _prefixes(evidence)
    if directory == '$HOMEBREW_PREFIX/share/zsh/site-functions':
        installed = []
        for candidate in prefixes:
            try:
                (candidate / 'bin/brew').lstat()
            except FileNotFoundError:
                continue
            installed.append(candidate)
        if len(installed) != 1:
            raise Unqualified('tool_observation_prerequisite' if installed else 'tool_missing_prerequisite')
        directory = str(installed[0] / 'share/zsh/site-functions')
    prefix = Path(directory).parents[2]
    if prefix not in prefixes or Path(directory) != prefix / 'share/zsh/site-functions':
        raise Unqualified('completion_prerequisite')
    repo, _ = brew_layout(prefix, evidence)
    site = Path(directory)
    _checked_directory(site, evidence)
    # compaudit checks the fpath directory and its immediate parent. The
    # install prefix's admin-group rule alone cannot admit either directory.
    if any(path.stat().st_mode & 0o022 for path in (site, site.parent)):
        raise Unqualified('insecure_completion_directory')
    if os.path.lexists(str(site) + '.zwc'):
        raise Unqualified('compiled_completion_directory')
    before = site.stat()
    total, names = 0, []
    with os.scandir(site) as entries:
        for index, entry in enumerate(entries):
            if index >= 1024:
                raise Unqualified('completion_resource_limit')
            name = entry.name
            names.append(name)
            if name.removesuffix('.zwc') in ('compinit', 'compaudit', 'compdump', 'compinstall') or (
                    name.startswith('_') and name.endswith('.zwc')):
                raise Unqualified('completion_prerequisite')
            if not name.startswith('_') or name.endswith('~'):
                continue
            if not re.fullmatch(r'_[a-zA-Z0-9][a-zA-Z0-9_+-]{0,79}', name):
                raise Unqualified('completion_prerequisite')
            file = site / name
            if name == '_brew':
                dest = repo / 'completions/zsh/_brew'
                _linked_file(file, dest, evidence)
                file = dest
            elif entry.is_symlink():
                relative = os.readlink(file)
                if not re.fullmatch(r'\.\./\.\./\.\./Cellar/[A-Za-z0-9@+_-][A-Za-z0-9@+_.-]*/[A-Za-z0-9][A-Za-z0-9.+_-]*/share/zsh/site-functions/' + re.escape(name), relative):
                    raise Unqualified('completion_prerequisite')
                dest = prefix / relative.removeprefix('../../../')
                _linked_file(file, dest, evidence)
                file = dest
            raw = _bytes(file, evidence, 1024 * 1024)
            total += len(raw)
            header = raw.partition(b'\n')[0]
            if (total > 16 * 1024 * 1024 or file.stat().st_mode & 0o022 or
                    not re.fullmatch(rb'#compdef(?:[ \t]+[a-zA-Z0-9][a-zA-Z0-9_.+-]*)+[ \t]*', header) or
                    name == '_brew' and b'brew' not in header.split()[1:]):
                raise Unqualified('completion_prerequisite')
    if str(site / '_brew') not in evidence:
        raise Unqualified('completion_prerequisite')
    # Bind all hops after enumeration too, including external keg files whose
    # contents can change without touching the directory of links.
    for name, saved in list(evidence.items()):
        path = Path(name)
        if not path.is_absolute():
            continue
        info = path.lstat()
        if stat.S_ISLNK(info.st_mode):
            current = [info.st_dev, info.st_ino, info.st_ctime_ns, os.readlink(path)]
            if current != saved:
                raise Unqualified('completion_prerequisite')
        else:
            fresh = {}
            _stamp(path, fresh, directory=stat.S_ISDIR(info.st_mode))
            if fresh[name] != saved[:len(fresh[name])]:
                raise Unqualified('completion_prerequisite')
    if before.st_ctime_ns != site.lstat().st_ctime_ns or os.path.lexists(str(site) + '.zwc'):
        raise Unqualified('completion_prerequisite')
    evidence[str(site)].append(before.st_ctime_ns)
    evidence['completion_entries'] = sorted(names)
    return str(prefix)


def install_inputs(value, packages):
    """Project only a newly installed formula's checked completion link out of the transition."""
    if not isinstance(value, dict):
        return value
    if 'completion_entries' not in value:
        return {key: install_inputs(data, packages) for key, data in value.items()}
    site = next(Path(key) for key in value if key.endswith('/share/zsh/site-functions/_brew')).parent
    prefix = site.parents[2]
    result = dict(value)
    names = set(value['completion_entries'])
    # The directory also changes time when the selected formula links its completion.
    # Retain identity, access policy, all other names, and their independently checked contents.
    result[str(site)] = value[str(site)][:-1]
    for name in packages:
        link = site / ('_' + name)
        stamp = value.get(str(link))
        if not stamp or len(stamp) != 4 or not isinstance(stamp[-1], str):
            continue
        target = stamp[-1]
        if not re.fullmatch(r'\.\./\.\./\.\./Cellar/' + re.escape(name) +
                r'/[A-Za-z0-9][A-Za-z0-9.+_-]*/share/zsh/site-functions/' + re.escape(link.name), target):
            continue
        names.remove(link.name)
        del result[str(link)]
        path = prefix / target.removeprefix('../../../')
        while path != prefix / 'Cellar':
            result.pop(str(path), None)
            path = path.parent
    result['completion_entries'] = sorted(names)
    return result


def brew_environment_prefix(evidence, home):
    """Resolve destinations for Macseed-owned statements; no brew code is evaluated."""
    prefix = Path(brew_completions('$HOMEBREW_PREFIX/share/zsh/site-functions', evidence))
    _without_brew_overrides(prefix, home, evidence)
    for name in ('Cellar', 'bin', 'sbin', 'share/man', 'share/info'):
        _checked_directory(prefix / name, evidence)
    return str(prefix)


def starship_absent(directory, home, evidence):
    """Prove an earlier, local search slot has no entry named starship."""
    if directory in ('~/bin', '~/.local/bin'):
        path = Path(home) / directory[2:]
    elif directory in ('/usr/bin', '/bin', '/usr/sbin', '/sbin', '/usr/local/bin', '/opt/homebrew/bin'):
        path = Path(directory)
    else:
        return False
    _checked_directory(path, evidence)
    try:
        (path / 'starship').lstat()
    except FileNotFoundError:
        _checked_directory(path, evidence)
        evidence[str(path / 'starship')] = 'absent'
        return True
    return False


def activation_executable(intent, evidence, home, packages, layout, *, chooser=False):
    """Only a selected absent formula may use a prospective stable bin slot."""
    name = intent['provider'].lower()
    token, args = intent['variant'].split(' ', 1)
    if name in packages:
        prefix = starship_slot(layout)
        slot = prefix / 'bin' / name
        if not os.path.lexists(slot):
            if os.path.lexists(prefix / 'Cellar' / name) or token not in (name, str(slot)):
                raise Unqualified('tool_observation_prerequisite')
            evidence['absent'] = str(slot)
            return str(slot) + ' ' + args
    return executable(intent, evidence, home, chooser=chooser)


# External commands used by the standard fzf Zsh widgets and completions.
# Optional mawk is probed by the provider. A foreign executable in that slot
# can run even before a widget displays its result.
FZF_HELPERS = frozenset('cat awk mawk sed tr sort rm mkfifo mktemp ps cut head tail find grep tput perl dirname'.split())
SYSTEM_BINS = ('/usr/bin', '/bin', '/usr/sbin', '/sbin')


def _lookup_directory(path, evidence):
    """Bind the physical directories and at most twelve symlinks of a PATH entry."""
    directory = Path('/')
    _stamp(directory, evidence, directory=True)
    parts = list(reversed(path.parts[1:]))
    links = 0
    while parts:
        part = parts.pop()
        if part == '..':
            directory = directory.parent
            continue
        child = directory / part
        info = child.lstat()
        if not stat.S_ISLNK(info.st_mode):
            _stamp(child, evidence, directory=True)
            directory = child
            continue
        links += 1
        if links > 12 or info.st_uid not in (0, os.getuid()):
            raise Unqualified('tool_observation_prerequisite')
        target = os.readlink(child)
        identity = [info.st_dev, info.st_ino, info.st_ctime_ns, target]
        if evidence.setdefault(str(child), identity) != identity:
            raise Unqualified('tool_observation_prerequisite')
        route = Path(target)
        if route.is_absolute():
            directory = Path('/')
            parts.extend(reversed(route.parts[1:]))
        else:
            parts.extend(reversed(route.parts))


def prefix_command_present(names, entries, evidence):
    for entry in dict.fromkeys([*(d for d in entries if d is not None), *SYSTEM_BINS]):
        directory = Path(entry)
        if not directory.is_absolute() or '..' in directory.parts:
            raise Unqualified('tool_observation_prerequisite')
        try:
            _lookup_directory(directory, evidence)
        except FileNotFoundError:
            evidence['absent-directory:' + entry] = 'absent'
            continue
        for name in names:
            candidate = directory / name
            try:
                info = candidate.lstat()
            except FileNotFoundError:
                evidence[str(candidate)] = 'absent'
                continue
            if stat.S_ISLNK(info.st_mode) or info.st_mode & 0o111:
                return True
            _stamp(candidate, evidence)
    return False


def widget_switches_supported(version, names):
    if version is None:
        # Prospective formula installations are checked again before publication.
        return True
    minimum = (0, 66, 0) if 'FZF_CTRL_R_COMMAND' in names else (0, 48, 1)
    return not names or tuple(map(int, version.split('.'))) >= minimum


def chooser_capability(facts):
    version = facts.get('formula-version:fzf')
    return version is not None and tuple(map(int, version.split('.'))) >= (0, 51, 0)


def hook_lookup(entries, executable, home, name, evidence, *, packages, companions):
    """Check first hits on the effective route, including the later interactive finder."""
    if len(entries) > 128:
        raise Unqualified('tool_observation_prerequisite')
    wanted = {name}
    if name == 'fzf':
        wanted.update(FZF_HELPERS)
    else:
        wanted.add('fzf')
    # None denotes the unknown inherited tail. System tools below establish
    # local availability only. A future Terminal may inherit different first hits.
    inherited = None in entries
    unknown_before = False
    bound = False
    for entry in dict.fromkeys(entries):
        if not wanted:
            break
        if entry is None:
            unknown_before = True
            continue
        directory = Path(entry)
        if not directory.is_absolute() or '..' in directory.parts:
            raise Unqualified('tool_observation_prerequisite')
        try:
            _lookup_directory(directory, evidence)
        except FileNotFoundError:
            evidence['absent-directory:' + str(directory)] = 'absent'
            continue
        for command in sorted(wanted):
            candidate = directory / command
            if command == name and str(candidate) == executable:
                # The caller binds the installed image or the preceding install action.
                bound = not unknown_before
                wanted.remove(command)
                continue
            if name == 'zoxide' and command == 'fzf' and 'fzf' in packages and directory == Path(executable).parent:
                facts = {}
                activation_executable(dict(provider='fzf', variant=str(candidate) + ' --zsh'), facts, home, packages, {}, chooser=True)
                if 'absent' not in facts and not chooser_capability(facts):
                    evidence['chooser'] = 'unsupported'
                companions['fzf-provider'] = facts
                wanted.remove(command)
                continue
            try:
                info = candidate.lstat()
            except FileNotFoundError:
                evidence[str(candidate)] = 'absent'
                continue
            if stat.S_ISREG(info.st_mode) and not info.st_mode & 0o111:
                _stamp(candidate, evidence)
                continue
            if name == 'zoxide' and command == 'fzf':
                facts = {}
                qualified = activation_executable(dict(provider='fzf', variant=str(candidate) + ' --zsh'), facts, home, (), {}, chooser=True)
                if qualified.split()[0] != str(candidate):
                    raise Unqualified('tool_observation_prerequisite')
                if 'absent' not in facts and not chooser_capability(facts):
                    evidence['chooser'] = 'unsupported'
                companions['fzf-provider'] = facts
            elif command in FZF_HELPERS and entry in SYSTEM_BINS and stat.S_ISREG(info.st_mode):
                _stamp(candidate, evidence, executable=True)
            else:
                raise Unqualified('tool_observation_prerequisite')
            wanted.remove(command)
    if inherited:
        if name == 'fzf':
            for helper in sorted(wanted & FZF_HELPERS - {'mawk', 'perl'}):
                for system in SYSTEM_BINS:
                    path = Path(system) / helper
                    if path.exists():
                        _stamp(path, evidence, executable=True)
                        break
                else:
                    raise Unqualified('tool_observation_prerequisite')
        return bound
    if name in wanted or name == 'fzf' and wanted - {'mawk', 'perl'}:
        raise Unqualified('tool_observation_prerequisite')
    return bound


def starship_shellenv_bin(intent, evidence, home, *, integrations=False):
    """Prove the leading directory of an already present Zsh declaration."""
    prefix = Path(brew_environment_prefix(evidence, home))
    token, arguments = intent['variant'].split(' ', 1)
    if intent['guard'] or token != str(prefix / 'bin/brew'):
        raise Unqualified('tool_observation_prerequisite')
    if arguments != 'environment-v1':
        implicit = integrations and intent.get('environment_contract') == 1 and arguments == 'shellenv'
        if not implicit and arguments != 'shellenv zsh':
            raise Unqualified('tool_observation_prerequisite')
        # A layout can supply our own assignments. Binding the behavior of an
        # existing eval requires the separate reviewed executable contract.
        invocation = executable(intent, evidence, home, explicit_zsh_route=(
            arguments == 'shellenv zsh' and intent.get('environment_contract') == 1))
        repo = prefix / 'Homebrew' if prefix == Path('/usr/local') else prefix
        command = repo / 'Library/Homebrew/cmd/shellenv.sh'
        shellenv = _bytes(command, {}, 131072)
        if hashlib.sha256(shellenv).hexdigest() != evidence[str(command)][-1] or b'path_helper' in shellenv:
            raise Unqualified('tool_observation_prerequisite')
        if implicit:
            # This emitter inspects the foreground caller (zsh or -zsh).
            # If the two bins already lead, its early return preserves them.
            config = os.environ.get('XDG_CONFIG_HOME') or os.environ.get('HOMEBREW_XDG_CONFIG_HOME')
            # A linked launcher invokes bare readlink before resetting PATH.
            if (invocation.split()[0] != token or evidence[str(command)][-1] != BREW_PARENT_SHELLENV or
                    os.environ.get('HOMEBREW_BREW_FILE') and os.environ.get('HOMEBREW_PATH') or
                    config and config != str(Path(home) / '.config')):
                raise Unqualified('tool_observation_prerequisite')
            _apple_command(Path('/bin/ps'), evidence, 'com.apple.ps')
            # Check the same child-to-parent query. A sandbox can deny it even
            # for a signed ps. Never use Core's SHELL as a fallback proof.
            try:
                observed = subprocess.run(['/bin/ps', '-p', str(os.getpid()), '-c', '-o', 'comm='],
                    stdin=subprocess.DEVNULL, capture_output=True, env={'PATH': '/usr/bin:/bin'}, timeout=5)
            except subprocess.TimeoutExpired:
                raise Unqualified('tool_observation_prerequisite') from None
            if observed.returncode or not observed.stdout.strip():
                raise Unqualified('tool_observation_prerequisite')
    site = prefix / 'share/zsh/site-functions'
    # brew_environment_prefix bound the directory and its completion entries.
    # An additional plain function or compiled wordcode can shadow hook helpers.
    check_hook_site(site, evidence)
    return str(prefix / 'bin')


def shadows_integration_autoload(name):
    name = name.casefold()
    return name in ('add-zle-hook-widget', '_cd', '_files') or name.startswith(('_fzf', '_zoxide_'))


def check_hook_site(site, evidence, *, integration=False):
    with os.scandir(site) as entries:
        if any(index >= 1024 or entry.name.casefold() == 'add-zsh-hook' or
               integration and shadows_integration_autoload(entry.name) or entry.name.casefold().endswith('.zwc')
               for index, entry in enumerate(entries)):
            raise Unqualified('tool_observation_prerequisite')
    if site.stat().st_ctime_ns != evidence[str(site)][-1]:
        raise Unqualified('tool_observation_prerequisite')


def _apple_command(path, evidence, identifier):
    for component in (*reversed(path.parents), path):
        info = _stamp(component, evidence, directory=component != path, executable=component == path)
        if info.st_uid != 0 or info.st_mode & 0o022:
            raise Unqualified('tool_observation_prerequisite')
    _verify_code(path, info, ('-R', f'=anchor apple and identifier "{identifier}"'))


# Static signature of the reviewed explicit-Zsh shellenv path. It covers the
# launcher, OS helper, emitter and dispatcher through its unconditional exit.
# Reproduce it from the previously reviewed 7.0.15 files in argument order.
# Keep the raw digests of all four files in the operation's evidence.
ZSH_SHELLENV_ROUTE = '4ed562aef9eb620cf1dad54649f2f87709039e9ad6a7899859b4158b78808cb3'


def zsh_shellenv_signature(launcher, dispatcher, emitter, os_helper):
    end = b'    homebrew-shellenv "$1"\n    exit 0\n    ;;\nesac\n'
    prefix, found, _ = dispatcher.partition(end)
    if not found:
        return None

    # Only this top-level gap can contain optional child-local setup. Neither
    # variable selects the explicit shellenv arm or affects its Zsh output.
    start = b'  HOMEBREW_TEMP="${HOMEBREW_DEFAULT_TEMP}"\nfi\n'
    before, found, rest = prefix.partition(start)
    setup, boundary, after = rest.partition(b'case "$1" in\n')
    if not found or not boundary or b'\0' in setup or b'\r' in setup or (setup and not setup.endswith(b'\n')):
        return None
    for line in setup.split(b'\n'):
        if (line and not (line.startswith(b'#') and not line.endswith(b'\\')) and
                line not in (b'TMPDIR="${TMPDIR:-${HOMEBREW_TEMP}}"', b'export -n HOMEBREW_FORCE_RUBY_COMMAND')):
            return None
    dispatcher = before + start + boundary + after + end

    # Normalize only equivalent Bash spellings at reviewed statement boundaries.
    # Preserve quoted output and all argument, redirection and command bytes.
    launcher = re.sub(rb'(?m)^([ ]*(?:if )?\[\[ (?:-z "\$\{!?[A-Za-z_][A-Za-z_0-9]*(?::-)?\}" \|\| )?'
                      rb'"\$\{!?[A-Za-z_][A-Za-z_0-9]*(?::-)?\}" )= ', rb'\1== ', launcher)
    os_helper = os_helper.replace(b'\nunset HOMEBREW_MACOS HOMEBREW_LINUX\ncase "${OSTYPE}" in\n',
                                  b'\ncase "${OSTYPE}" in\n', 1)
    os_helper = re.sub(rb'\]\] &&\n +\[\[ ', b']] &&\n[[ ', os_helper)
    signature = hashlib.sha256()
    for part in (launcher, dispatcher, emitter, os_helper):
        part = re.sub(rb'(?m)^([a-z][a-z_-]*\(\))\n\{$', rb'\1 {', part)
        signature.update(len(part).to_bytes(4, 'big'))
        signature.update(part)
    return signature.hexdigest()


def _installation(prefix, evidence, *, explicit_zsh_route=False):
    repo, brew = brew_layout(prefix, evidence)
    files = [brew, repo / 'Library/Homebrew/brew.sh', repo / 'Library/Homebrew/cmd/shellenv.sh']
    contents = [_bytes(path, evidence, 128 * 1024, executable=path == brew) for path in files]
    profile = BREW_RELEASES.get(tuple(evidence[str(path)][-1] for path in files))
    if profile is None:
        if explicit_zsh_route and brew == prefix / 'bin/brew':
            helper = _bytes(repo / 'Library/Homebrew/utils/os.sh', evidence, 65536)
            if zsh_shellenv_signature(*contents, helper) == ZSH_SHELLENV_ROUTE:
                return brew
        raise Unqualified('tool_observation_prerequisite')
    helpers, needs_id = profile
    for relative, digest in helpers:
        if hashlib.sha256(_bytes(repo / 'Library/Homebrew' / relative, evidence, 65536)).hexdigest() != digest:
            raise Unqualified('tool_observation_prerequisite')
    if needs_id:
        # The authenticated launcher resets PATH with /usr/bin first and uses
        # env -i /bin/bash -p before this dispatcher's group check.
        _apple_command(Path('/usr/bin/id'), evidence, 'com.apple.id')
    return brew


def _without_brew_overrides(prefix, home, evidence):
    files = [Path('/private/etc/homebrew/brew.env'), prefix / 'etc/homebrew/brew.env']
    if home is not None:
        files += [Path(home) / '.homebrew/brew.env', Path(home) / '.config/homebrew/brew.env']
    for path in files:
        try:
            for parent in reversed(path.parents):
                _stamp(parent, evidence, directory=True)
            path.lstat()
        except FileNotFoundError:
            continue
        raise Unqualified('tool_observation_prerequisite')


def _entries(path, evidence):
    try:
        for part in (*reversed(path.parents), path):
            _stamp(part, evidence, directory=True)
    except FileNotFoundError:
        return []
    # Bound enumeration even for an unexpectedly large local plugin directory.
    with os.scandir(path) as children:
        entries = []
        for child in children:
            if len(entries) >= 64:
                raise Unqualified('tool_observation_prerequisite')
            entries.append(child.name)
    return sorted(entries)


def _release_tree(root, evidence, expected, *, executable=False):
    todo, entries, count = [root], {}, 0
    while todo:
        current = todo.pop()
        for name in _entries(current, evidence):
            path = current / name
            count += 1
            if (len(path.relative_to(root).parts) > 3 or count > 64 or
                    not re.fullmatch(r'[A-Za-z0-9_.-]{1,80}', name)):
                raise Unqualified('tool_observation_prerequisite')
            if stat.S_ISDIR(path.lstat().st_mode):
                todo.append(path)
            else:
                if executable:
                    _checked(path, evidence, executable=True)
                entries[path.relative_to(root).as_posix()] = hashlib.sha256(_bytes(path, evidence, 65536)).hexdigest()
    manifest = ''.join(name + ' ' + digest + '\n' for name, digest in sorted(entries.items()))
    if hashlib.sha256(manifest.encode()).hexdigest() != expected:
        raise Unqualified('tool_observation_prerequisite')


def _pyenv(root, home, evidence):
    _release_tree(root / 'libexec', evidence, PYENV_LIBEXEC, executable=True)
    _release_tree(root / 'pyenv.d/rehash', evidence, PYENV_REHASH)
    completion = root / 'completions/pyenv.zsh'
    if hashlib.sha256(_bytes(completion, evidence, 65536)).hexdigest() != PYENV_COMPLETION:
        raise Unqualified('tool_observation_prerequisite')
    # Additional rehash hooks can source arbitrary code when init runs. A
    # normal bundled python-build plugin needs no sh-* commands or rehash hook.
    forbidden = [Path('/usr/etc/pyenv.d/rehash'), Path('/usr/local/etc/pyenv.d/rehash'),
                 Path('/private/etc/pyenv.d/rehash'), Path('/usr/lib/pyenv/hooks/rehash')]
    if home is not None:
        forbidden.extend([Path(home) / '.pyenv/plugins', Path(home) / '.pyenv/pyenv.d/rehash'])
    plugins = root / 'plugins'
    if set(_entries(plugins, evidence)) - {'python-build'}:
        raise Unqualified('tool_observation_prerequisite')
    forbidden.append(plugins / 'python-build/etc/pyenv.d/rehash')
    if any(_entries(path, evidence) for path in forbidden):
        raise Unqualified('tool_observation_prerequisite')
    if any(name.startswith('pyenv-sh-') for name in _entries(plugins / 'python-build/bin', evidence)):
        raise Unqualified('tool_observation_prerequisite')


def integration_version(name, source, keg, *, chooser=False):
    versions = source.get('versions')
    version = versions.get('stable') if isinstance(versions, dict) else None
    if not isinstance(version, str) or not re.fullmatch(r'(?:0|[1-9][0-9]{0,5})(?:\.(?:0|[1-9][0-9]{0,5})){2}', version):
        raise Unqualified('tool_observation_prerequisite')
    minimum = (0, 48, 0) if name == 'fzf' else (0, 9, 0)
    if (not chooser and tuple(map(int, version.split('.'))) < minimum) or not re.fullmatch(re.escape(version) + r'(?:_[0-9]+)?', keg):
        raise Unqualified('tool_observation_prerequisite')
    return version


def _formula(prefix, name, evidence, home, *, chooser=False):
    link = prefix / 'bin' / name
    real = link
    for _ in range(12):
        components = real.relative_to(prefix).parts
        current = prefix
        for i, part in enumerate(components):
            current /= part
            info = current.lstat()
            if stat.S_ISLNK(info.st_mode):
                if info.st_uid not in (0, os.getuid()):
                    raise Unqualified('tool_observation_prerequisite')
                target = os.readlink(current)
                evidence[str(current)] = [info.st_dev, info.st_ino, info.st_ctime_ns, target]
                real = Path(os.path.normpath(current.parent / target)).joinpath(*components[i+1:])
                real.relative_to(prefix)
                break
            if i + 1 < len(components):
                _stamp(current, evidence, directory=True)
        else:
            break
    else:
        raise Unqualified('tool_observation_prerequisite')
    relative = real.relative_to(prefix / 'Cellar' / name)
    if len(relative.parts) < 3 or real.name != name:
        raise Unqualified('tool_observation_prerequisite')
    _checked(real, evidence, executable=True)
    receipt = prefix / 'Cellar' / name / relative.parts[0] / 'INSTALL_RECEIPT.json'
    data = json.loads(_bytes(receipt, evidence, 262144))
    arch = {'arm64': 'arm64', 'x86_64': 'x86_64'}.get(platform.machine())
    if (not isinstance(data, dict) or not isinstance(data.get('source'), dict) or
            data['source'].get('tap') != 'homebrew/core' or arch is None or data.get('arch') != arch or
            data.get('poured_from_bottle') is not True):
        raise Unqualified('tool_observation_prerequisite')
    if name in ('fzf', 'zoxide'):
        evidence['formula-version:' + name] = integration_version(name, data['source'], relative.parts[0], chooser=chooser)
    if name == 'pyenv':
        if real.parent.name != 'libexec':
            raise Unqualified('tool_observation_prerequisite')
        _pyenv(real.parent.parent, home, evidence)
        return link
    if name in ('starship', 'fzf', 'zoxide'):
        # The target-local provider is the trust principal for this one recipe.
        # Its digest binds Preview to Execute, independently of release number.
        if (relative.parts[1:] != ('bin', name) or real != link.resolve(strict=True)
                or link.readlink() != Path('../Cellar') / name / relative):
            raise Unqualified('tool_observation_prerequisite')
        info = _native_binary(real, evidence, allowed=None)
    else:
        info = _release_binary(real, evidence, FORMULA_BINARIES.get((name, arch), ()))
    _verify_code(real, info)
    return link


def _verify_code(real, info, requirements=()):
    fd = os.open(real, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, 'rb') as stream:
        try:
            verified = subprocess.run(['/usr/bin/codesign', '--verify', '--strict', *requirements, '--', str(real)],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                env={'PATH': '/usr/bin:/bin'}, timeout=5, check=False)
        except subprocess.TimeoutExpired:
            raise Unqualified('tool_observation_prerequisite') from None
        if (verified.returncode or file_policy.stamp(info) != file_policy.stamp(os.fstat(stream.fileno())) or
                file_policy.stamp(info) != file_policy.stamp(real.lstat())):
            raise Unqualified('tool_observation_prerequisite')


def verified_install(directory, packages):
    """Require the Applications executor's same-operation identity and post-Verify ledger."""
    if not directory:
        raise Unqualified('tool_observation_prerequisite')
    with file_policy.home_directory(str(directory)) as (fd, recheck):
        if stat.S_IMODE(os.fstat(fd).st_mode) != 0o700:
            raise Unqualified('tool_observation_prerequisite')
        def read(name):
            return json.loads(file_policy.read_file(name, fd, private=True, limit=1024 * 1024))
        identities, failed = read('item-identities.json'), read('failed-items.json')
        if not isinstance(identities, dict) or not isinstance(failed, list):
            raise Unqualified('tool_observation_prerequisite')
        for package in packages:
            canonical = identities.get('formula:' + package)
            if canonical not in ('formula:' + package, 'formula:homebrew/core/' + package) or canonical in failed:
                raise Unqualified('tool_observation_prerequisite')
        recheck()


def starship_slot(evidence):
    """Bind the one installed Homebrew layout before and after a selected formula install."""
    slots = []
    for prefix in _prefixes(evidence):
        try:
            brew_layout(prefix, evidence)
        except FileNotFoundError:
            if os.path.lexists(prefix / 'bin/brew'):
                raise Unqualified('tool_observation_prerequisite')
            continue
        _checked_directory(prefix / 'bin', evidence)
        _checked_directory(prefix / 'Cellar', evidence)
        slots.append(prefix)
    if len(slots) != 1:
        raise Unqualified('tool_observation_prerequisite')
    return slots[0]


def executable(intent, evidence, home=None, *, chooser=False, explicit_zsh_route=False):
    """Return a fixed absolute invocation bound independently to the target."""
    variant = intent['variant']
    token, args = variant.split(' ', 1)
    name = token.rsplit('/', 1)[-1]
    candidates = []
    local = Path(home) / '.local/bin/mise' if name == 'mise' and home is not None else None
    standalone = False
    if local is not None and not token.startswith('/') and os.path.lexists(local) and not local.is_symlink():
        _release_binary(local, evidence, MISE_RELEASES.get(platform.machine(), ()))
        if token != 'mise':
            return token + ' ' + args
        standalone = True
    for prefix in _prefixes(evidence):
        try:
            if name in ('starship', 'fzf', 'zoxide'):
                if name == 'starship' and args != 'init zsh':
                    raise Unqualified('tool_observation_prerequisite')
                brew_layout(prefix, evidence)
            elif name == 'brew':
                brew = _installation(prefix, evidence, explicit_zsh_route=explicit_zsh_route)
            else:
                repo = prefix / 'Homebrew' if prefix == Path('/usr/local') else prefix
                # Formula recipes invoke their own authenticated executable.
                # The shellenv implementation is not a dependency of that call.
                launcher = repo / 'bin/brew'
                _checked(launcher, evidence, executable=True)
                if not _bytes(launcher, evidence, 131072).startswith(b'#!/bin/bash'):
                    raise Unqualified('tool_observation_prerequisite')
        except FileNotFoundError:
            if os.path.lexists(prefix / 'bin/brew'):
                raise Unqualified('tool_observation_prerequisite')
            continue
        try:
            if name == 'brew':
                _without_brew_overrides(prefix, home, evidence)
                target = brew
            else:
                target = _formula(prefix, name, evidence, home, chooser=chooser)
            candidates.append(target)
        except FileNotFoundError:
            if os.path.lexists(prefix / 'bin' / name):
                raise Unqualified('tool_observation_prerequisite')
            continue
    if standalone:
        if candidates:
            raise Unqualified('tool_observation_prerequisite')
        return '~/.local/bin/mise ' + args
    if len(candidates) != 1:
        raise Unqualified('tool_observation_prerequisite' if candidates else 'tool_missing_prerequisite')
    target = str(candidates[0])
    if token.startswith(('~/', '$HOME/')):
        if name != 'mise' or home is None:
            raise Unqualified('tool_observation_prerequisite')
        for parent in reversed(local.parents):
            _stamp(parent, evidence, directory=True)
        info = local.lstat()
        if not stat.S_ISLNK(info.st_mode) or info.st_uid not in (0, os.getuid()):
            raise Unqualified('tool_observation_prerequisite')
        destination = os.readlink(local)
        if destination != target:
            raise Unqualified('tool_observation_prerequisite')
        evidence[str(local)] = [info.st_dev, info.st_ino, info.st_ctime_ns, destination]
        return token + ' ' + args
    if token.startswith('/') and token != target:
        # Preserve explicit source prefixes. The standard Intel prefix link
        # may designate the same independently established repository.
        if token != '/usr/local/bin/brew' or target != '/usr/local/Homebrew/bin/brew' or Path(token).resolve(strict=True) != candidates[0]:
            raise Unqualified('tool_observation_prerequisite')
    if not re.fullmatch(r'/(?:[A-Za-z0-9_.-]+/){1,10}bin/[a-z0-9-]+', target):
        raise Unqualified('tool_observation_prerequisite')
    if name == 'brew' and args == 'shellenv':
        args = 'shellenv zsh'
    return target + ' ' + args
