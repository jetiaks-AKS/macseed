"""Bounded SSH profile data, shared by Discovery, Bundle and conformity readers.

Never evaluates OpenSSH configuration or opens an IdentityFile reference.
"""
import errno
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import re
import stat
import sys

MAX_CONFIG = 1024 * 1024
MAX_IDENTITIES = 32
MAX_CONTROL_TEMPLATES = 32
MAX_CONTROL_PARENTS = 16
NAMES = {name.lower(): name for name in (
    'HostName', 'User', 'Port', 'ServerAliveInterval', 'ServerAliveCountMax',
    'TCPKeepAlive', 'ConnectTimeout', 'IdentityFile', 'IdentitiesOnly',
    'AddKeysToAgent', 'UseKeychain', 'AddressFamily', 'Compression', 'ConnectionAttempts', 'LogLevel', 'ProxyJump',
    'LocalForward', 'RemoteForward', 'DynamicForward', 'ExitOnForwardFailure', 'ClearAllForwardings',
    'GatewayPorts', 'ControlMaster', 'ControlPath', 'ControlPersist', 'SessionType', 'RequestTTY')}
FORWARDS = {'localforward', 'remoteforward', 'dynamicforward'}
CONNECTION = FORWARDS | {'exitonforwardfailure', 'clearallforwardings', 'gatewayports',
                         'controlmaster', 'controlpath', 'controlpersist', 'sessiontype', 'requesttty'}
CONTROL = re.compile(r'(?:~|%d)/\.ssh/(?:(?P<parent>[A-Za-z][A-Za-z0-9_-]{0,31})/)?'
                     r'(?P<prefix>(?:[A-Za-z0-9_-][A-Za-z0-9._-]{0,23})?)%C\Z')
EVERYDAY = {'addressfamily', 'compression', 'connectionattempts', 'loglevel'}
EXTENDED = {'identityfile', 'identitiesonly', 'addkeystoagent', 'usekeychain'}
STATES = {'absent-directory', 'absent-config', 'empty', 'ready', 'partial', 'unsupported', 'external'}


class Invalid(ValueError):
    pass


class Unsafe(ValueError):
    pass


def identity_path(value):
    if value == 'none':
        return 'none'
    if len(value) > 1024 or not value.startswith(('~/', '/')):
        return None
    parts = value[2 if value.startswith('~/') else 1:].split('/')
    if any(part in ('', '.', '..') or not re.fullmatch(r'[A-Za-z0-9_.-]+', part) for part in parts):
        return None
    return 'portable' if value.startswith('~/') else 'unresolved'


JUMP = re.compile(r'(?:(?P<user>[A-Za-z_][A-Za-z0-9._-]{0,63})@)?'
                  r'(?P<host>[A-Za-z0-9][A-Za-z0-9._-]{0,159})(?::(?P<port>[1-9][0-9]{0,4}))?\Z')
INCLUDE = re.compile(rb'^[ \t]*include(?:[ \t]|=)', re.I | re.M)


def jump_host(entries):
    value = dict(entries).get('proxyjump', 'none')
    return None if value == 'none' else JUMP.fullmatch(value)['host']


def profile_digest(entries):
    return hashlib.sha256(json.dumps(profile_values(entries), sort_keys=True,
                                     separators=(',', ':')).encode()).hexdigest()


def source_jumps(profiles, rejected):
    # Evaluate against the original roster before removing invalid routes.
    invalid = set()
    for name, entries in profiles.items():
        jump = jump_host(entries)
        if jump and (jump not in profiles or jump_host(profiles[jump]) is not None):
            invalid.add(name)
    for name in invalid:
        del profiles[name]
    rejected.update(invalid)
    needed = {jump for entries in profiles.values() if (jump := jump_host(entries))}
    return {jump: profile_digest(profiles[jump]) for jump in needed}


def live_root(home):
    """Read only the named config under pinned HOME and .ssh directories."""
    hfd = os.open(home, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        pinned_home = os.fstat(hfd)
        if pinned_home.st_uid != os.getuid():
            raise Unsafe('unsafe SSH home')
        dfd = os.open('.ssh', os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=hfd)
        try:
            directory = os.fstat(dfd)
            info = os.stat('config', dir_fd=dfd, follow_symlinks=False)
            if (directory.st_uid != os.getuid() or stat.S_IMODE(directory.st_mode) != 0o700
                    or info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) not in (0o400, 0o600, 0o640, 0o644)):
                raise Unsafe('unsafe SSH source')
            raw = read_file('config', directory=dfd)
            if (stamp(info) != stamp(os.stat('config', dir_fd=dfd, follow_symlinks=False))
                    or stamp(directory) != stamp(os.stat('.ssh', dir_fd=hfd, follow_symlinks=False))
                    or stamp(pinned_home)[:4] != stamp(os.stat(home, follow_symlinks=False))[:4]):
                raise Invalid('SSH source changed')
            return raw
        finally:
            os.close(dfd)
    finally:
        os.close(hfd)


def live_graph(raw, home):
    if not INCLUDE.search(raw):
        return raw, None
    from include_graph import observe
    return observe(home, raw)


def source_projection(raw, home, *, live=True):
    from include_graph import Unsupported
    try:
        if INCLUDE.search(raw) and not live:
            raise Unsupported('unbound SSH Include root')
        expanded, graph = live_graph(raw, home)
        profiles, rejected, structural, defaults = parse_config(expanded, 5, included=bool(graph), home=home)
    except Unsupported:
        return {}, set(), True, None, {}, None
    by_template = {}
    for alias, entries in profiles.items():
        path = dict(entries).get('controlpath', 'none')
        if path != 'none':
            by_template.setdefault(path, []).append(alias)
    evidence = {}
    if by_template:
        import control_paths
        for path, aliases in by_template.items():
            try:
                if not live:
                    raise control_paths.merge.Refused('control_path_unavailable')
                evidence[path] = control_paths.observe(home, {aliases[0]: profiles[aliases[0]]}, allow_create=True)
            except control_paths.merge.Refused as exc:
                if str(exc) not in ('control_path_unavailable', 'unsupported_acl'):
                    raise
                rejected.update(aliases)
                for alias in aliases:
                    del profiles[alias]
    jumps = source_jumps(profiles, rejected)
    evidence = {path: binding for path, binding in evidence.items() if any(alias in profiles for alias in by_template[path])}
    if evidence:
        info = os.stat(Path(home) / '.ssh/config', follow_symlinks=False)
        graph = hashlib.sha256(json.dumps([graph, stamp(info), hashlib.sha256(raw).hexdigest(), evidence],
                                          sort_keys=True, separators=(',', ':')).encode()).hexdigest()
    return profiles, rejected, structural, defaults, jumps, graph


def forwarding(key, value):
    fields = value.split()
    if len(fields) != (1 if key == 'dynamicforward' else 2):
        return False
    listener = re.fullmatch(r'(?:(127\.0\.0\.1|localhost|\[::1\]):)?([1-9][0-9]{0,4})', fields[0])
    if not listener or not 1024 <= int(listener[2]) <= 65535:
        return False
    if key == 'dynamicforward':
        return True
    dest = re.fullmatch(r'(\[[0-9A-Fa-f:]+\]|[A-Za-z0-9.-]{1,253}):([1-9][0-9]{0,4})', fields[1])
    if not dest or int(dest[2]) > 65535:
        return False
    host = dest[1]
    if host.startswith('[') or re.fullmatch(r'[0-9.]+', host):
        try:
            ipaddress.ip_address(host.strip('[]'))
            return True
        except ValueError:
            return False
    return all(re.fullmatch(r'[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?', label)
               for label in host.split('.'))


def persist_seconds(value):
    match = re.fullmatch(r'([1-9][0-9]{0,4})([smh]?)', value)
    if match:
        return int(match[1]) * {'': 1, 's': 1, 'm': 60, 'h': 3600}[match[2]]
    return 0


def connection_valid(entries):
    settings = dict(entries)
    path = settings.get('controlpath')
    master = settings.get('controlmaster')
    if master is not None or path is not None or 'controlpersist' in settings:
        if (not path or (path != 'none' and master not in ('no', 'auto'))
                or (settings.get('controlpersist', 'no') != 'no' and master != 'auto')):
            return False
    listeners = set()
    for key, value in entries:
        if key in FORWARDS:
            listen = value.split()[0]
            if ':' not in listen and key != 'remoteforward' and settings.get('gatewayports') != 'no':
                return False
            # Local and dynamic listeners share a namespace. Decline even
            # ambiguous dual-stack overlaps on the same side and port.
            slot = (key == 'remoteforward', listen.rsplit(':', 1)[-1])
            if slot in listeners or len(listeners) >= 32:
                return False
            listeners.add(slot)
    return True


def control_prefix(filename):
    match = re.fullmatch(r'(.*?)[0-9a-f]{40}(?:\..*)?', filename.casefold())
    return match[1] if match else None


def identity_control_namespaces(reference, home):
    """Return possible control parent and socket names without opening a key."""
    path = reference.casefold()
    if path.startswith('~/'):
        path = home.casefold() + path[1:]
    root = home.casefold() + '/.ssh/'
    if not path.startswith(root):
        return None, None
    relative = path[len(root):]
    parent, _, name = relative.rpartition('/')
    return relative, (parent, control_prefix(name))


def colliding_controls(profiles, home=None):
    """Only share a template across aliases when distinct endpoints are provable."""
    namespaces, rejected = {}, set()
    spellings, parents = set(), set()
    for alias, entries in profiles.items():
        settings = dict(entries)
        path = CONTROL.fullmatch(settings.get('controlpath', ''))
        if path:
            spellings.add(path[0])
            parents.add(path['parent'] or '')
            namespace = ((path['parent'] or '').lower(), path['prefix'].lower())
            namespaces.setdefault(namespace, []).append((alias, settings.get('hostname', '').lower()))
    if (len(spellings) > MAX_CONTROL_TEMPLATES or len(parents) > MAX_CONTROL_PARENTS
            or len(parents) != len({p.lower() for p in parents})):
        return {alias for group in namespaces.values() for alias, _ in group}
    if home and namespaces:
        key_paths, key_slots = set(), set()
        for entries in profiles.values():
            for key, reference in entries:
                if key == 'identityfile':
                    directory, socket = identity_control_namespaces(reference, home)
                    key_paths.add(directory)
                    key_slots.add(socket)
        for namespace, group in namespaces.items():
            if namespace[0] in key_paths or namespace in key_slots:
                rejected.update(alias for alias, _ in group)
    for group in namespaces.values():
        if len(group) < 2:
            continue
        # Refuse unknown, identical or prefix-ambiguous hostnames. This also
        # covers older OpenSSH hashes with undelimited endpoint components.
        if any(not host for _, host in group):
            rejected.update(alias for alias, _ in group)
            continue
        ordered = sorted(group, key=lambda pair: pair[1])
        if any(right.startswith(left) for (_, left), (_, right) in zip(ordered, ordered[1:])):
            rejected.update(alias for alias, _ in group)
    return rejected


def valid_value(key, value):
    if key in FORWARDS:
        return forwarding(key, value)
    if key in ('exitonforwardfailure', 'clearallforwardings'):
        return value in ('yes', 'no')
    if key == 'gatewayports':
        return value == 'no'
    if key == 'controlmaster':
        return value in ('auto', 'no')
    if key == 'controlpath':
        return value == 'none' or CONTROL.fullmatch(value) is not None
    if key == 'controlpersist':
        return value == 'no' or 0 < persist_seconds(value) <= 86400
    if key == 'sessiontype':
        return value in ('none', 'default')
    if key == 'requesttty':
        return value in ('no', 'auto')
    if key == 'proxyjump':
        match = JUMP.fullmatch(value)
        return value == 'none' or (match is not None and match['host'].lower() != 'none'
                                   and (match['port'] is None or int(match['port']) <= 65535))
    if key == 'addressfamily':
        return value in ('any', 'inet', 'inet6')
    if key == 'loglevel':
        return value.lower() in ('quiet', 'fatal', 'error', 'info', 'verbose')
    if key == 'hostname':
        return re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*', value) is not None
    if key == 'user':
        return re.fullmatch(r'[A-Za-z_][A-Za-z0-9._-]*', value) is not None
    if key in ('compression', 'tcpkeepalive', 'identitiesonly', 'addkeystoagent', 'usekeychain'):
        return value in ('yes', 'no')
    if key == 'identityfile':
        return identity_path(value) is not None
    bounds = {'port': (1, 65535), 'serveraliveinterval': (0, 3600),
              'serveralivecountmax': (0, 20), 'connecttimeout': (1, 300), 'connectionattempts': (1, 10)}
    return (key in bounds and re.fullmatch(r'(0|[1-9][0-9]{0,4})', value) is not None
            and bounds[key][0] <= int(value) <= bounds[key][1])


def identities_valid(values):
    return (len(values) <= MAX_IDENTITIES and len(set(values)) == len(values)
            and ('none' not in values or len(values) == 1))


def parse_config(raw, version, *, included=False, home=None):
    """Project ordered file declarations onto literal aliases without running SSH."""
    if version not in (1, 2, 3, 4, 5):
        raise Invalid('unsupported SSH grammar')
    if len(raw) > MAX_CONFIG or b'\0' in raw:
        raise Invalid('invalid SSH configuration')
    profiles, excluded, structural = {}, set(), False
    aliases, host, entries, bad = set(), None, [], False
    shared = []
    shared_keys = set()
    has_defaults = False

    def finish():
        nonlocal structural, has_defaults
        if host in (None, '*'):
            if entries or bad or host == '*':
                has_defaults = True
                if version < 3 or bad:
                    structural = True
                for item in entries:
                    _, key, _ = item
                    token = (key, item[2]) if key in FORWARDS else key
                    if key == 'identityfile' or token not in shared_keys:
                        shared.append(item)
                        shared_keys.add(token)
            return
        if bad or (version < 3 and not any(key == 'hostname' for _, key, _ in entries)):
            excluded.add(host)
        else:
            profiles[host] = entries

    for position, raw_line in enumerate(raw.split(b'\n')):
        line = raw_line.removesuffix(b'\r')
        if b'\r' in line:
            raise Invalid('invalid SSH configuration')
        line = line.strip(b' \t')
        if not line or line.startswith(b'#'):
            continue
        if any(byte < 32 and byte != 9 or byte > 126 for byte in line):
            raise Invalid('invalid SSH configuration')
        line = line.decode('ascii')
        assignment = re.match(r'^([A-Za-z][A-Za-z0-9]*)=', line)
        if assignment:
            key = assignment[1].lower()
            if key in ('host', 'include', 'match') or host in (None, '*'):
                structural = True
            else:
                bad = True
            continue
        match = re.fullmatch(r'([A-Za-z][A-Za-z0-9]*)[ \t]+([^ \t].*)', line)
        if match is None:
            raise Invalid('invalid SSH configuration')
        key, value = match[1].lower(), match[2].strip(' \t')
        if key in ('include', 'match'):
            structural = True
        elif key == 'host':
            finish()
            host, entries, bad = value, [], False
            if host == '*' and version >= 3:
                continue
            if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*', host) or host.lower() in aliases:
                structural = True
            aliases.add(host.lower())
        elif (key not in NAMES or (version == 1 and key in EXTENDED)
              or (version < 5 and key in CONNECTION) or (version < 4 and key == 'proxyjump')
              or (version < 3 and key in EVERYDAY) or not valid_value(key, value)):
            bad = True
        elif key in FORWARDS:
            value = ' '.join(value.split())
            if not any((k, v) == (key, value) for _, k, v in entries):
                if sum(k in FORWARDS for _, k, _ in entries) >= 32:
                    bad = True
                else:
                    entries.append((position, key, value))
        elif key == 'identityfile':
            previous = [v for _, k, v in entries if k == key]
            if not identities_valid(previous + [value]):
                bad = True
            else:
                entries.append((position, key, value))
        elif any(k == key for _, k, _ in entries):
            if not included and key not in CONNECTION:
                bad = True
        else:
            entries.append((position, key, value))
    finish()
    defaults = [(key, value) for _, key, value in shared]
    if not identities_valid([v for k, v in defaults if k == 'identityfile']) or sum(k in FORWARDS for k, _ in defaults) > 32:
        structural = True
    if structural:
        return {}, excluded, True, defaults if has_defaults else None

    effective = {}
    size = 0
    for alias, local in profiles.items():
        seen, ordered = set(), []
        for _, key, value in sorted(shared + local):
            token = (key, value) if key in FORWARDS else key
            if key == 'identityfile' or token not in seen:
                ordered.append((key, value))
                seen.add(token)
        if (not identities_valid([v for k, v in ordered if k == 'identityfile'])
                or (version == 5 and not connection_valid(ordered))):
            excluded.add(alias)
            continue
        size += len(alias) + 6 + sum(len(k) + len(v) + 6 for k, v in ordered)
        if version >= 3 and size > MAX_CONFIG:
            raise Invalid('SSH projection exceeds limit')
        effective[alias] = ordered
    if version == 5:
        for alias in colliding_controls(effective, home):
            excluded.add(alias)
            del effective[alias]
    return effective, excluded, False, defaults if has_defaults else None


def parse(raw, version=2):
    return parse_config(raw, version)[:3]


def payload(profiles):
    return ''.join('Host ' + host + '\n' + ''.join(
        '    ' + NAMES[key] + ' ' + value + '\n' for key, value in entries)
        for host, entries in profiles.items()).encode('ascii')


def profile_values(entries):
    scalars = {key: value.lower() if key == 'loglevel' else value for key, value in entries
               if key != 'identityfile' and key not in FORWARDS}
    if scalars.get('controlpersist', 'no') != 'no':
        scalars['controlpersist'] = str(persist_seconds(scalars['controlpersist']))
    if scalars.get('controlpath', '').startswith('%d/'):
        scalars['controlpath'] = '~' + scalars['controlpath'][2:]
    # Keep the original v4 jump digest representation for historical profiles.
    for group, keys in (('local-forwards', {'localforward', 'dynamicforward'}), ('remote-forwards', {'remoteforward'})):
        rules = [(k, v) for k, v in entries if k in keys]
        if rules:
            scalars[group] = rules
    return scalars, [value for key, value in entries if key == 'identityfile']


def pending_publication(directory):
    # Only our direct sibling names; never inspect identities or their contents.
    with os.scandir(directory) as entries:
        return any(entry.name.startswith('.macseed-ssh-pending-') for entry in entries)


def annotations(raw):
    """Private v4 evidence. Only canonical metadata emitted by encode_body is valid."""
    graph, jumps = None, {}
    for line in raw.split(b'\n'):
        if line.startswith(b'# source-graph '):
            graph = line[len(b'# source-graph '):].decode('ascii')
            if not re.fullmatch('[a-f0-9]{64}', graph):
                raise Invalid('invalid SSH graph binding')
        elif line.startswith(b'# jump-profile '):
            fields = line.decode('ascii').split(' ')
            if len(fields) != 4 or not re.fullmatch('[a-f0-9]{64}', fields[3]):
                raise Invalid('invalid SSH dependency binding')
            jumps[fields[2]] = fields[3]
    return graph, jumps


def encode_body(profiles, graph=None, jumps=None):
    metadata = f'# source-graph {graph}\n' if graph else ''
    for name, digest in sorted((jumps or {}).items()):
        metadata += f'# jump-profile {name} {digest}\n'
    return metadata.encode('ascii') + payload(profiles)


def scope_body(raw, profiles):
    graph, jumps = annotations(raw)
    needed = {name for entries in profiles.values() if (name := jump_host(entries))}
    return encode_body(profiles, graph, {name: profile_digest(profiles[name]) if name in profiles
                                         else jumps[name] for name in needed})


def snapshot(raw):
    lines = raw.split(b'\n', 4)
    if len(lines) != 5 or lines[0] not in (b'# toolkit-ssh-snapshot: 1', b'# toolkit-ssh-snapshot: 2', b'# toolkit-ssh-snapshot: 3', b'# toolkit-ssh-snapshot: 4', b'# toolkit-ssh-snapshot: 5'):
        raise Invalid('unsupported SSH snapshot version')
    version = int(lines[0][-1:])
    status = lines[1].removeprefix(b'# status: ').decode('ascii')
    count = lines[2].removeprefix(b'# excluded-profiles: ')
    if status not in STATES or re.fullmatch(rb'0|[1-9][0-9]{0,8}', count) is None or lines[3]:
        raise Invalid('invalid SSH snapshot')
    excluded = int(count)
    profiles, rejected, structural = parse(lines[4], version)
    if rejected or structural:
        raise Invalid('invalid SSH snapshot profiles')
    valid = ((status == 'ready' and profiles and excluded == 0)
             or (status == 'partial' and profiles and excluded > 0)
             or (status == 'unsupported' and not profiles and excluded > 0)
             or (status in STATES - {'ready', 'partial', 'unsupported'} and not profiles and excluded == 0))
    graph, jumps = annotations(lines[4]) if version >= 4 else (None, {})
    if version >= 4:
        needed = {name for entries in profiles.values() if (name := jump_host(entries))}
        if (set(jumps) != needed or any(name in profiles and (
                jump_host(profiles[name]) or profile_digest(profiles[name]) != digest)
                for name, digest in jumps.items())):
            raise Invalid('invalid SSH jump dependencies')
    canonical = (f'# toolkit-ssh-snapshot: {version}\n# status: {status}\n'
                 f'# excluded-profiles: {excluded}\n\n').encode() + encode_body(profiles, graph, jumps)
    if not valid or raw != canonical:
        raise Invalid('noncanonical SSH snapshot')
    return version, status, excluded, profiles


def select_snapshot(raw, hosts):
    """Narrow validated profiles without changing version or source coverage."""
    _, _, _, profiles = snapshot(raw)
    if (not hosts or len(set(hosts)) != len(hosts)
            or not set(hosts).issubset(profiles)):
        raise Invalid('invalid SSH Host selection')
    # Retain the source capability even when the remaining directives fit an older grammar.
    # Intentional exclusions never increase unsupported-source coverage.
    header = raw.split(b'\n', 4)[:4]
    return b'\n'.join(header) + b'\n' + scope_body(raw, {
        host: entries for host, entries in profiles.items() if host in hosts})


def stamp(info):
    return (info.st_dev, info.st_ino, info.st_mode, info.st_uid, info.st_nlink,
            info.st_size, info.st_mtime_ns, info.st_ctime_ns)


def read_file(path, *, directory=None, private=False):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    with os.fdopen(fd, 'rb') as stream:
        before = os.fstat(stream.fileno())
        if (not stat.S_ISREG(before.st_mode) or before.st_nlink != 1
                or (private and (before.st_uid != os.getuid() or stat.S_IMODE(before.st_mode) != 0o600))):
            raise Unsafe('unsafe SSH file')
        raw = stream.read(MAX_CONFIG + 1)
        if (len(raw) > MAX_CONFIG or stamp(before) != stamp(os.fstat(stream.fileno()))
                or stamp(before) != stamp(os.stat(path, dir_fd=directory, follow_symlinks=False))):
            raise Invalid('SSH observation changed')
        return raw


def read_snapshot(path):
    parent = str(Path(path).parent)
    fd = os.open(parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        before = os.fstat(fd)
        if before.st_uid != os.getuid():
            raise Unsafe('unsafe SSH snapshot directory')
        raw = read_file(Path(path).name, directory=fd, private=True)
        if stamp(before) != stamp(os.fstat(fd)) or stamp(before) != stamp(os.stat(parent, follow_symlinks=False)):
            raise Invalid('SSH snapshot directory changed')
        return raw
    finally:
        os.close(fd)


def profile_assessment(expected, actual, version=2, jumps=None, *, included=False, home=None):
    """One conformity algorithm for aggregate verification and private Host detail."""
    source, _, _ = parse(expected, version)
    try:
        target, rejected, structural, _ = parse_config(actual, max(2, version), included=included, home=home)
    except Invalid:
        return 'unsupported', 0, {host: 'unsupported' for host in source}
    # Case variants are ambiguous, never missing or equivalent.
    aliases = {host.lower(): host for host in target.keys() | rejected}
    if structural or any(host in rejected or aliases.get(host.lower(), host) != host for host in source):
        return 'unsupported', len(rejected), {host: 'unsupported' for host in source}
    states = {host: ('missing' if host not in target else
                    'matching' if profile_values(entries) == profile_values(target[host]) else 'differing')
              for host, entries in source.items()}
    qualified_jumps = set()
    for jump, digest in (jumps or {}).items():
        if jump in target and not jump_host(target[jump]) and profile_digest(target[jump]) == digest:
            qualified_jumps.add(jump)
    for host, entries in source.items():
        jump = jump_host(entries)
        if jump and states[host] == 'matching' and jump not in qualified_jumps:
            states[host] = 'unsupported' if jump in rejected else 'differing'
    if version == 5 and home is not None:
        import control_paths
        qualifications = {}
        for name, entries in source.items():
            if states[name] != 'matching':
                continue
            for scope in (entries, target.get(jump_host(entries), [])):
                template = dict(scope).get('controlpath', 'none')
                if template == 'none':
                    continue
                if template not in qualifications and len(qualifications) < MAX_CONTROL_TEMPLATES and not rejected:
                    try:
                        control_paths.observe(home, {name: scope})
                        qualifications[template] = True
                    except (OSError, ValueError):
                        qualifications[template] = False
                if not qualifications.get(template):
                    states[name] = 'unsupported'
                    break
    conformity = ('unsupported' if 'unsupported' in states.values() else
                  'conflicting_profiles' if 'differing' in states.values() else
                  'missing_profiles' if 'missing' in states.values() else
                  'exact' if actual == expected else 'profiles_match')
    return conformity, len(rejected), states


def assess(expected, home, version=2, jumps=None):
    """Return file equality separately from selected profile conformity."""
    if not os.path.isabs(home):
        raise Invalid('HOME must be absolute')
    opened = []
    try:
        hfd = os.open(home, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        opened.append(hfd)
        hs = os.fstat(hfd)
        if hs.st_uid != os.getuid():
            raise Unsafe('unsafe HOME')
        try:
            dfd = os.open('.ssh', os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=hfd)
        except FileNotFoundError:
            return 'absent-directory', 'missing_profiles', 0
        opened.append(dfd)
        ds = os.fstat(dfd)
        if ds.st_uid != os.getuid() or stat.S_IMODE(ds.st_mode) != 0o700:
            raise Unsafe('unsafe SSH directory')
        if pending_publication(dfd):
            return 'external', 'publication_uncertain', 0
        try:
            actual = read_file('config', directory=dfd, private=True)
        except FileNotFoundError:
            return 'absent-config', 'missing_profiles', 0
        observed, graph = actual, None
        if version >= 4:
            try:
                observed, graph = live_graph(actual, home)
            except (OSError, ValueError):
                return 'include-managed', 'unsupported', 0
        conformity, excluded, _ = profile_assessment(expected, observed, version, jumps, included=bool(graph), home=home)
        if graph:
            return 'include-managed', conformity, excluded
        return 'identical' if actual == expected else 'different', conformity, excluded
    finally:
        try:
            if opened and stamp(os.fstat(opened[0])) != stamp(os.stat(home, follow_symlinks=False)):
                raise Invalid('HOME changed')
            if len(opened) > 1 and (stamp(ds) != stamp(os.fstat(opened[1]))
                                   or stamp(ds) != stamp(os.stat('.ssh', dir_fd=opened[0], follow_symlinks=False))):
                raise Invalid('SSH directory changed')
        finally:
            for fd in reversed(opened):
                os.close(fd)


def main():
    command, *args = sys.argv[1:]
    if command == 'parse' and len(args) == 3:
        home = os.environ.get('HOME', '')
        live = args[2] == 'source' and Path(args[0]) == Path(home) / '.ssh/config'
        raw = live_root(home) if live else read_file(args[0])
        graph, jumps = None, {}
        if args[2] == 'snapshot':
            version, _, _, profiles = snapshot(raw)
            rejected, structural = set(), False
        elif args[2] == 'source':
            profiles, rejected, structural, defaults, jumps, graph = source_projection(raw, home, live=live)
            if defaults is not None and not profiles and not rejected:
                structural = True  # No literal scope can authorize shared settings alone.
            version = 1
            if any(k in CONNECTION for entries in profiles.values() for k, _ in entries):
                version = 5
            elif graph or any('proxyjump' in dict(entries) for entries in profiles.values()):
                version = 4
            elif defaults is not None or any(
                    'hostname' not in dict(entries) or any(k in EVERYDAY for k, _ in entries)
                    for entries in profiles.values()):
                version = 3
            elif any(k in EXTENDED for entries in profiles.values() for k, _ in entries):
                version = 2
        else:
            raise Invalid('invalid mode')
        Path(args[1]).write_bytes(encode_body(profiles, graph, jumps))
        print(len(profiles), len(rejected), int(structural), version)
    elif command == 'validate' and len(args) == 2:
        version, status, excluded, profiles = snapshot(read_snapshot(args[0]))
        Path(args[1]).write_bytes(payload(profiles))
        paths = [identity_path(value) for entries in profiles.values() for key, value in entries if key == 'identityfile']
        print(version, status, excluded, len(profiles), paths.count('portable'), paths.count('unresolved'))
    elif command == 'graph' and len(args) == 1:
        home = os.environ['HOME']
        print(source_projection(live_root(home), home)[-1] or '-')
    elif command == 'assess' and len(args) == 4:
        try:
            print(*assess(read_file(args[0]), args[1], int(args[2]),
                          annotations(read_snapshot(args[3]))[1] if int(args[2]) >= 4 else None))
        except (Unsafe, NotADirectoryError):
            print('external unsafe 0')
            return 1
        except OSError as exc:
            if exc.errno == errno.ELOOP:
                print('external unsafe 0')
                return 1
            raise
    else:
        raise Invalid('invalid request')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (Invalid, Unsafe, OSError, ValueError):
        sys.exit(2)  # Never expose file contents or paths in errors.
