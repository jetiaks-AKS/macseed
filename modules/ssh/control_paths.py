"""Private filesystem prerequisites for declarative ControlPath recovery on Darwin."""
from contextlib import ExitStack
import hashlib
import os
import stat

import config
import ssh_merge as merge


def names(fd):
    observed = merge.file_evidence(os.fstat(fd))
    with os.scandir(fd) as entries:
        result = []
        for entry in entries:
            if len(result) >= 1024:
                raise merge.Refused('control_path_unavailable')
            result.append(entry.name)
    if merge.file_evidence(os.fstat(fd)) != observed:
        raise merge.Refused('target_changed')
    return result


def namespaces(home, profiles, jumps):
    selected = dict(profiles)
    external = set(jumps) - profiles.keys()
    if external:
        raw, graph = config.live_graph(config.live_root(home), home)
        existing, _, structural, _ = config.parse_config(raw, 5, included=bool(graph), home=home)
        if structural:
            raise merge.Refused('control_path_unavailable')
        for host in external:
            if host not in existing or config.profile_digest(existing[host]) != jumps[host]:
                raise merge.Refused('jump_dependency')
            selected[host] = existing[host]
    parents = {}
    for entries in selected.values():
        template = config.CONTROL.fullmatch(dict(entries).get('controlpath', ''))
        if template:
            parent = template['parent'] or ''
            prefix = template['prefix']
            # Darwin sun_path[104], NUL, 40 hex digits, and OpenSSH's temporary
            # master listener suffix (dot plus sixteen characters).
            full = os.path.join(home, '.ssh', parent, prefix + '0' * 40)
            if len(os.fsencode(full)) + 17 >= 104:
                raise merge.Refused('control_path_unavailable')
            parents.setdefault(parent, set()).add(prefix.lower())
    return parents


def import_reservations(snapshot, digest, home):
    raw = config.read_snapshot(snapshot)
    if hashlib.sha256(raw).hexdigest() != digest:
        raise merge.Refused('target_changed')
    version, _, _, profiles = config.snapshot(raw)
    if version != 5:
        raise merge.Refused('target_changed')
    parents = namespaces(home, profiles, config.annotations(raw)[1])
    if not parents:
        raise merge.Refused('target_changed')
    return {name.casefold(): prefixes for name, prefixes in parents.items()}


def observe(home, profiles, *, jumps=(), allow_create=False):
    """Compare names only. Never open a potential control socket, even for inspection."""
    parents = namespaces(home, profiles, jumps)
    if not parents:
        return {}
    if len(parents) > config.MAX_CONTROL_PARENTS or len({p.lower() for p in parents}) != len(parents):
        raise merge.Refused('control_path_unavailable')
    result = {}
    with merge.target(home) as (root, recheck, _), ExitStack() as stack:
        stamps = {root: merge.file_evidence(os.fstat(root))} if root is not None else {}
        root_names = names(root) if root is not None else []
        pinned = []
        for parent, prefixes in parents.items():
            fd = root
            if parent:
                spelling = [n for n in root_names if n.casefold() == parent.casefold()]
                if not spelling:
                    if not allow_create or parent not in ('cm', 'controlmasters', 'sockets'):
                        raise merge.Refused('control_path_unavailable')
                    result[parent] = None
                    continue
                if spelling != [parent]:
                    raise merge.Refused('control_path_unavailable')
                named = os.stat(parent, dir_fd=root, follow_symlinks=False)
                if not stat.S_ISDIR(named.st_mode):
                    raise merge.Refused('control_path_unavailable')
                try:
                    fd = os.open(parent, os.O_DIRECTORY | os.O_RDONLY | os.O_NOFOLLOW, dir_fd=root)
                except OSError as exc:
                    raise merge.Refused('control_path_unavailable') from exc
                stack.callback(os.close, fd)
                info = os.fstat(fd)
                if merge.identity(info) != merge.identity(named):
                    raise merge.Refused('target_changed')
                stamps[fd] = merge.file_evidence(info)
                if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700 or info.st_flags:
                    raise merge.Refused('control_path_unavailable')
                merge.check_acl(fd)
                pinned.append((parent, merge.identity(info)))
                result[parent] = list(merge.identity(info))
            elif fd is None and not allow_create:
                raise merge.Refused('control_path_unavailable')
            else:
                result[''] = 'ssh-directory'  # Its identity is bound by the shared target observer.
            if fd is not None and (os.fstatvfs(fd).f_flag & os.ST_RDONLY or not os.access('.', os.W_OK | os.X_OK, dir_fd=fd)):
                raise merge.Refused('control_path_unavailable')
            listing = names(fd) if parent else root_names
            for name in listing:
                if config.control_prefix(name) in prefixes:
                    raise merge.Refused('control_path_unavailable')
        for parent, identity in pinned:
            if merge.identity(os.stat(parent, dir_fd=root, follow_symlinks=False)) != identity:
                raise merge.Refused('target_changed')
        if any(merge.file_evidence(os.fstat(fd)) != stamp for fd, stamp in stamps.items()):
            raise merge.Refused('target_changed')
        recheck()
    return result
