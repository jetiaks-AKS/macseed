"""Read the bounded user SSH Include graph through pinned directory descriptors."""
from contextlib import ExitStack
import hashlib
import json
import os
import re
import stat

import ssh_merge as merge

MAX_BYTES = 1024 * 1024
MAX_FILES = 32
MAX_DEPTH = 4
MAX_ENTRIES = 1024
COMPONENT = re.compile(r'[A-Za-z0-9_-][A-Za-z0-9._-]{0,127}\Z')


class Unsupported(ValueError):
    pass


def observe(home, expected):
    """Expand only live, user-owned .conf inputs. Never resolve an imported path."""
    records, checks, directories = [], [], {}
    size = files = visits = 0
    boundary = home + '/.ssh/'
    with merge.target(home) as (root, recheck, ancestors), ExitStack() as stack:
        if root is None:
            raise OSError('SSH directory changed')
        directories[()] = root

        def directory(parts):
            if parts in directories:
                return directories[parts]
            parent = directory(parts[:-1])
            fd = open_entry(parent, parts[-1], True)
            directories[parts] = fd
            return fd

        listings = {}
        def listing(fd):
            if fd not in listings:
                with os.scandir(fd) as entries:
                    names = []
                    for entry in entries:
                        if len(names) >= MAX_ENTRIES:
                            raise Unsupported('SSH Include directory limit')
                        names.append(entry.name)
                listings[fd] = names
            return listings[fd]

        def open_entry(parent, name, is_dir):
            # Reject alternate spelling even on case-insensitive volumes.
            matches = [item for item in listing(parent) if item.casefold() == name.casefold()]
            if matches != [name]:
                raise Unsupported('SSH Include path unavailable')
            before = os.stat(name, dir_fd=parent, follow_symlinks=False)
            if not (stat.S_ISDIR(before.st_mode) if is_dir else stat.S_ISREG(before.st_mode)):
                raise Unsupported('unsafe SSH Include entry')
            flags = os.O_DIRECTORY if is_dir else os.O_NONBLOCK
            fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | flags, dir_fd=parent)
            stack.callback(os.close, fd)
            info = os.fstat(fd)
            if merge.file_evidence(info) != merge.file_evidence(before):
                raise OSError('SSH Include changed')
            if is_dir:
                records.append([name, merge.identity(info)])
            if (info.st_uid != os.getuid() or info.st_mode & 0o022 or
                    (not is_dir and (not stat.S_ISREG(info.st_mode) or info.st_nlink != 1))):
                raise Unsupported('unsafe SSH Include entry')
            merge.check_acl(fd)
            checks.append((fd, parent, name, merge.file_evidence(info)))
            return fd

        def paths(word):
            nonlocal visits
            visits += 1
            if visits > 64:
                raise Unsupported('SSH Include pattern limit')
            if word.startswith('~/.ssh/'):
                word = word[len('~/.ssh/'):]
            elif word.startswith(boundary):
                word = word[len(boundary):]
            parts = word.split('/')
            if (len(parts) > 8 or not all(COMPONENT.fullmatch(p) for p in parts[:-1])
                    or (parts[-1] != '*.conf' and not (COMPONENT.fullmatch(parts[-1]) and parts[-1].endswith('.conf')))):
                raise Unsupported('unsupported SSH Include path')
            parent = directory(tuple(parts[:-1]))
            names = [parts[-1]]
            if parts[-1] == '*.conf':
                names = sorted(n for n in listing(parent) if not n.startswith('.') and n.endswith('.conf'))
                if any(not COMPONENT.fullmatch(n) for n in names):
                    raise Unsupported('ambiguous SSH Include name')
            records.append([parts, merge.identity(os.fstat(parent)), names])
            return [(*parts[:-1], n) for n in names]

        def expand(parts, scope, active):
            nonlocal size, files
            files += 1
            if files > MAX_FILES or len(active) > MAX_DEPTH or parts in active:
                raise Unsupported('SSH Include cycle or limit')
            fd = open_entry(directory(parts[:-1]), parts[-1], False)
            info = os.fstat(fd)
            if info.st_size > MAX_BYTES - size:
                raise Unsupported('SSH Include size limit')
            with os.fdopen(os.dup(fd), 'rb') as stream:
                raw = stream.read(info.st_size + 1)
            if len(raw) != info.st_size or (not active and raw != expected):
                raise OSError('SSH Include changed')
            size += len(raw)
            records.append([parts, merge.file_evidence(info), hashlib.sha256(raw).hexdigest()])
            output = []
            initial = scope
            for line in raw.split(b'\n'):
                line = line.removesuffix(b'\r')
                if b'\r' in line or b'\0' in line:
                    raise Unsupported('unsupported SSH Include syntax')
                stripped = line.strip(b' \t')
                if not stripped or stripped.startswith(b'#'):
                    continue
                if any(c < 32 and c != 9 or c > 126 for c in stripped):
                    raise Unsupported('unsupported SSH Include syntax')
                fields = stripped.split()
                key = fields[0].lower()
                if key == b'match' or re.match(rb'^(match|host|include)=', key):
                    raise Unsupported('unsupported SSH Include context')
                if key == b'host':
                    if (len(fields) != 2 or not re.fullmatch(rb'\*|[A-Za-z0-9][A-Za-z0-9._-]*', fields[1])
                            or initial not in (None, b'*')):
                        raise Unsupported('unsupported conditional SSH Include')
                    scope = fields[1]
                if key != b'include':
                    output.append(line + b'\n')
                    continue
                if not 2 <= len(fields) <= 17:
                    raise Unsupported('unsupported SSH Include arguments')
                for field in fields[1:]:
                    for child in paths(field.decode('ascii')):
                        fragment, ended = expand(child, scope, (*active, parts))
                        output.append(fragment)
                        # OpenSSH restores the caller's active state after EACH file.
                        if ended != scope:
                            output.append(b'Host *\n')
            return b''.join(output), scope

        root_info = merge.file_evidence(os.fstat(root))
        flattened, _ = expand(('config',), None, ())
        if len(flattened) > MAX_BYTES:
            raise Unsupported('SSH Include expansion limit')
        for fd, parent, name, before in checks:
            if (merge.file_evidence(os.fstat(fd)) != before or
                    merge.file_evidence(os.stat(name, dir_fd=parent, follow_symlinks=False)) != before):
                raise OSError('SSH Include changed')
        if merge.file_evidence(os.fstat(root)) != root_info:
            raise OSError('SSH directory changed')
        recheck()
        digest = hashlib.sha256(json.dumps([ancestors, records], separators=(',', ':')).encode()).hexdigest()
        return flattened, digest
