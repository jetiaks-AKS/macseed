"""One level of literal global gitdir scopes, with identity-only fragments."""
import base64
from contextlib import ExitStack, contextmanager
import errno
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unicodedata

spec = importlib.util.spec_from_file_location('git_file_guards', Path(__file__).with_name('global_ignore.py'))
global_ignore = importlib.util.module_from_spec(spec)
spec.loader.exec_module(global_ignore)

ROLES = ('personal', 'work')
KEYS = {role: 'macseed.' + role + 'Profile' for role in ROLES}
ROOT = '.gitconfig'
ROOT_LIMIT = 65536
FRAGMENT_LIMIT = 8192
GIT = '/usr/bin/git'


# Direct file consumers can share a profile destination even when their paths
# have different spellings. System-file references have no portable owner.
FILE_CONSUMERS = {'core.excludesfile', 'core.attributesfile', 'mailmap.file',
                  'commit.template', 'blame.ignorerevsfile'}


def profile_name(path):
    return re.sub(r'(?:^\.gitconfig-|\.(?:gitconfig|inc|conf|cfg)$)', '', Path(path).name, flags=re.I)


def role_of(path):
    if not isinstance(path, str) or global_ignore.EXCLUDED_CONTENT.search(path.encode()):
        raise ValueError('unsupported profile path')
    for role in ROLES:
        if path in ('.gitconfig-' + role, '.config/git/' + role + '.inc',
                    '.config/git/' + role + '.gitconfig'):
            return role
    if not global_ignore.paths.portable(path, 'profile'):
        raise ValueError('unsupported profile path')
    name = profile_name(path)
    slug = re.sub(r'[^a-z0-9]+', '-', name.lower()).strip('-')[:42] or 'identity'
    return 'profile-' + slug + '-' + hashlib.sha256(path.encode()).hexdigest()[:24]


def key_for(role):
    return KEYS.get(role, 'macseed.' + role)



def identity(value):
    if (not isinstance(value, str) or not value.strip() or len(value.encode()) > 512 or global_ignore.EXCLUDED_CONTENT.search(value.encode())
            or any(unicodedata.category(c).startswith('C') for c in value)):
        raise ValueError('invalid identity')
    return value


def default_identity(value):
    # Direct defaults keep the historical Git scalar contract. Fragment bounds
    # apply only to the independently selectable profile records.
    if (not isinstance(value, str) or not value.strip() or global_ignore.EXCLUDED_CONTENT.search(value.encode())
            or any(unicodedata.category(c) == 'Cc' for c in value)):
        raise ValueError('invalid global identity')
    return value


def scope_parts(scope):
    if not isinstance(scope, str) or len(scope) > 256 or global_ignore.EXCLUDED_CONTENT.search(scope.encode()):
        raise ValueError('invalid scope')
    parts = scope.split('/')
    if len(parts) > 8 or any(not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_ .-]{0,62}', p)
                             or p.endswith((' ', '.')) for p in parts):
        raise ValueError('invalid scope')
    return parts


def encode(profile):
    order, scope, path, name, email = profile
    if type(order) != int or not 0 <= order < 32:
        raise ValueError('invalid order')
    scope_parts(scope)
    role_of(path)
    identity(name)
    identity(email)
    return base64.b64encode(json.dumps([order, scope, path, name, email], ensure_ascii=True,
                                       separators=(',', ':')).encode())


def decode(key, record):
    if len(record) > 12000:
        raise ValueError('oversized profile')
    try:
        profile = json.loads(base64.b64decode(record, validate=True))
    except RecursionError as exc:
        raise ValueError('invalid profile') from exc
    if (not isinstance(profile, list) or len(profile) != 5 or encode(profile) != record
            or key_for(role_of(profile[2])) != key):
        raise ValueError('invalid profile')
    return profile


def compatible(profiles, *, ordered=True):
    scopes, orders, roles = [], set(), set()
    files = set()
    for order, scope, path, _, _ in profiles:
        parts = scope.casefold().split('/')
        if ((ordered and order in orders) or role_of(path) in roles or path.casefold() in files or
                any(s[:len(parts)] == parts or parts[:len(s)] == s for s in scopes)):
            raise ValueError('ambiguous profiles')
        scopes.append(parts)
        files.add(path.casefold())
        orders.add(order)
        roles.add(role_of(path))


def git(args, *, raw=None, home=None):
    env = dict(PATH='/usr/bin:/bin', LC_ALL='C', HOME=home or '/dev/null',
               XDG_CONFIG_HOME=str(Path(home or '/dev/null') / '.config'),
               GIT_CONFIG_NOSYSTEM='1', GIT_TERMINAL_PROMPT='0')
    return subprocess.run([GIT, *args], input=raw, cwd='/', env=env, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, timeout=10)


def entries(raw):
    if b'\0' in raw:
        raise ValueError('invalid Git configuration')
    result = git(['config', '--file', '-', '--no-includes', '--null', '--list'], raw=raw)
    if result.returncode:
        raise ValueError('invalid Git configuration')
    data = []
    for record in result.stdout.split(b'\0')[:-1]:
        key, sep, value = record.partition(b'\n')
        data.append((key.decode(), value.decode() if sep else None))
    return data


def quoted(value):
    return '"' + value.replace('\\', '\\\\').replace('"', '\\"') + '"'


def fragment(name, email):
    return f'[user]\n\tname = {quoted(name)}\n\temail = {quoted(email)}\n'.encode()


def declaration(profile):
    order, scope, path, _, _ = profile
    return f'[includeIf "gitdir:~/{scope}/"] # macseed-git-order={order}\n\tpath = ~/{path}\n'.encode()


def pair(raw):
    rows = entries(raw)
    if len(rows) != 2 or {k for k, _ in rows} != {'user.name', 'user.email'}:
        raise ValueError('fragment must contain one identity pair')
    values = dict(rows)
    return identity(values['user.name']), identity(values['user.email'])


def native_origins(defaults, profiles):
    """Probe only the admitted projection. Never give Git an operator include graph."""
    with tempfile.TemporaryDirectory(prefix='macseed-git-origins-') as tmp:
        home = Path(tmp).resolve()
        primary = home / ROOT
        raw = b''.join(('[user]\n' + k[5:] + ' = ' + quoted(v) + '\n').encode()
                       for k, v in defaults.items())
        cases = [('.macseed-outside', primary, defaults)]
        for profile in profiles:
            _, scope, path, name, email = profile
            origin = home / path
            origin.parent.mkdir(parents=True, exist_ok=True)
            origin.write_bytes(fragment(name, email))
            raw += declaration(profile)
            cases.append((scope, origin, {'user.name': name, 'user.email': email}))
        primary.write_bytes(raw)
        for scope, origin, expected in cases:
            repo = home / scope / 'probe'
            if git(['init', '--quiet', '--bare', '--template=', str(repo)], home=tmp).returncode:
                raise ValueError('Git scope unavailable')
            for key in ('user.name', 'user.email'):
                result = git(['--git-dir', str(repo), 'config', '--null', '--show-origin',
                              '--show-scope', '--get', key], home=str(home))
                if key not in expected:
                    if result.returncode != 1 or result.stdout:
                        raise ValueError('ambiguous fallback')
                elif result.returncode or result.stdout != (
                    b'global\0file:' + os.fsencode(origin) + b'\0' + expected[key].encode() + b'\0'
                ):
                    raise ValueError('unqualified Git origin')


def digest(value):
    return hashlib.sha256(repr(value).encode()).hexdigest()


class Graph:
    def __init__(self):
        self.home = os.environ['HOME']
        self.fs = global_ignore.guards()
        self.published = False
        if (any(c in self.home for c in '*?[]\\') or os.environ.get('XDG_CONFIG_HOME') not in (None, '', self.home + '/.config')
                or any(k in os.environ for k in ('GIT_CONFIG_GLOBAL', 'GIT_CONFIG_SYSTEM', 'GIT_CONFIG',
                                                  'GIT_CONFIG_COUNT', 'GIT_CONFIG_PARAMETERS'))):
            raise ValueError('external global config')
        if os.environ.get('GIT_CONFIG_NOSYSTEM') != '1':
            # Desktop probes Apple Git. The CLI may resolve another native Git with
            # a different installation-wide config. Qualify both without following includes.
            consumers = '|'.join(re.escape(key) for key in sorted(FILE_CONSUMERS))
            pattern = rf'^(include\.|includeif\.|user\.(name|email)$|({consumers})$)'
            for executable in {GIT, shutil.which('git') or GIT}:
                probe = subprocess.run([executable, 'config', '--system', '--no-includes', '--name-only', '--get-regexp',
                                        pattern], cwd='/',
                                       env={'HOME': self.home, 'PATH': '/usr/bin:/bin', 'LC_ALL': 'C'},
                                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
                if probe.returncode == 0:
                    raise ValueError('unqualified system configuration')
                if probe.returncode != 1:
                    raise OSError('system observation failed')

    def chain(self, path, *, read_only=False):
        # Check existing ancestors even when the remaining suffix does not exist.
        parts = path.split('/')
        for n in range(len(parts), 0, -1):
            try:
                with self.fs.parent(self.home, '/'.join(parts[:n]), read_only=read_only) as (fd, leaf, check):
                    try:
                        info = os.stat(leaf, dir_fd=fd, follow_symlinks=False)
                    except FileNotFoundError:
                        return check(), n - 1
                    if n < len(parts) or not stat.S_ISDIR(info.st_mode):
                        raise ValueError('unsafe scope directory')
                    with self.fs.parent(self.home, path + '/probe', read_only=read_only) as (_, _, checked):
                        return checked(), n
            except FileNotFoundError:
                continue
        raise ValueError('unqualified path')

    def scope_chain(self, scope):
        (chain, markers), existing = self.chain(scope, read_only=True)
        receipts = dict(item.split(':') for item in os.environ.get('MACSEED_GIT_SCOPE_RECEIPTS', '').split())
        if not receipts:
            return (chain, markers), existing
        # Reconstruct only the missing suffix from Preview. Every consumed
        # directory must still match Workspace's receipt for its full live chain.
        parts = scope.split('/')
        prepared = existing
        for depth in range(1, len(parts) + 1):
            prefix = '/'.join(parts[:depth])
            proof = receipts.get(hashlib.sha256(prefix.encode()).hexdigest())
            if proof is not None:
                if depth > existing or global_ignore.paths.receipt(prefix, chain[:depth+1]) != proof:
                    raise ValueError('workspace directory changed')
                prepared = min(prepared, depth - 1)
            elif prepared < depth <= existing:
                raise ValueError('unbound workspace directory')
        # A new management boundary has its own identity and needs fresh Preview.
        if any(depth > prepared for depth, _, _ in markers):
            raise ValueError('workspace management changed')
        return (chain[:prepared+1], markers), prepared

    def file(self, path, limit, *, candidate=False):
        if candidate:
            parent, missing = global_ignore.paths.destination(self.fs, self.home, path)
            if missing:
                return None, (parent, None, missing)
        with self.fs.parent(self.home, path) as (fd, leaf, check):
            try:
                raw, info, attrs = self.fs.mutable_file(fd, leaf, limit=limit)
            except FileNotFoundError:
                return None, (check(), None)
            if set(attrs) - {b'com.apple.provenance'} or stat.S_IMODE(info.st_mode) not in (0o600, 0o640, 0o644):
                raise ValueError('unsafe file')
            return raw, (check(), self.fs.base.stamp(info))

    def check_file_references(self, unrelated, paths):
        # A missing profile must not become the backing file for another Git
        # setting through an existing symlink. Inspect directory entries only.
        leaves = {Path(p).name.casefold() for p in paths}
        for key, value in unrelated:
            if any(leaf in value.casefold() for leaf in leaves):
                raise ValueError('shared fragment reference')
            if key not in FILE_CONSUMERS or not value:
                continue
            if value.startswith('~/'):
                ref = value[2:]
            elif value.startswith(self.home + '/'):
                ref = value[len(self.home) + 1:]
            else:
                raise ValueError('unqualified Git file reference')
            if not self.fs.portable(ref):
                raise ValueError('unqualified Git file reference')
            parts = ref.split('/')
            if len(parts) > 1:
                self.chain('/'.join(parts[:-1]))
            try:
                with self.fs.parent(self.home, ref) as (fd, leaf, check):
                    info = os.stat(leaf, dir_fd=fd, follow_symlinks=False)
                    if not stat.S_ISREG(info.st_mode):
                        raise ValueError('indirect Git file reference')
                    check()
            except FileNotFoundError:
                continue

    def observe(self, wanted):
        xdg = '.config/git/config'
        self.chain('.config/git')
        try:
            alternative, _ = self.file(xdg, ROOT_LIMIT)
        except FileNotFoundError:
            alternative = None
        if alternative is not None:
            raise ValueError('multiple or alternative global origins')
        raw, root_stamp = self.file(ROOT, ROOT_LIMIT)
        if raw and raw.startswith(b'\xef\xbb\xbf'):
            raise ValueError('unsupported global encoding')
        rows = entries(raw or b'')
        current, defaults, evidence = {}, {}, {}
        unrelated = []
        for key, value in rows:
            if key in ('user.name', 'user.email'):
                if current or key in defaults:
                    raise ValueError('ambiguous default identity')
                defaults[key] = default_identity(value)
            elif key.startswith(('include.', 'includeif.')):
                match = re.fullmatch(r'includeif\.gitdir:~/(.+)/\.path', key)
                if not match or not value or len(current) >= 32:
                    raise ValueError('unsupported include')
                scope = match[1]
                scope_parts(scope)
                path = value.removeprefix('~/') if value.startswith('~/') else value
                role = role_of(path)
                if role in current:
                    raise ValueError('shared role')
                data, stamp = self.file(path, FRAGMENT_LIMIT)
                if data is None:
                    raise ValueError('active fragment missing')
                profile = [len(current), scope, path, *pair(data)]
                current[role] = profile
                evidence[path] = stamp
            else:
                unrelated.append((key, value or ''))
        compatible(current.values())
        merged = dict(current)
        states = {}
        for profile in wanted:
            _, scope, path, name, email = profile
            role = role_of(path)
            data, stamp = self.file(path, FRAGMENT_LIMIT, candidate=True)
            evidence[path] = stamp
            if role in current:
                state = 'match' if current[role][1:] == profile[1:] else 'different'
            else:
                state = 'create' if data is None else 'bind' if pair(data) == (name, email) else 'different'
                merged[role] = profile
            states[role] = state
        anchors = {p[2]: p[0] for p in wanted}
        selected_ranks = [anchors[p[2]] for p in current.values() if p[2] in anchors]
        if selected_ranks != sorted(selected_ranks):
            raise ValueError('conflicting profile declaration order')
        compatible(merged.values(), ordered=False)
        combined = [*current.values(), *wanted]
        for _, scope, _, _, _ in combined:
            evidence['gitdir:' + scope] = self.scope_chain(scope)
        self.check_file_references(unrelated, {p[2] for p in combined})
        # Preserve evidence for the entire qualified graph, including inactive candidates.
        return raw, root_stamp, current, defaults, evidence, states

    @contextmanager
    def lock(self, path=ROOT):
        with self.fs.parent(self.home, path) as (fd, name, check):
            lock = name + '.lock'
            handle = os.open(lock, os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o600, dir_fd=fd)
            try:
                check()
                yield
            finally:
                try:
                    if os.path.samestat(os.fstat(handle), os.stat(lock, dir_fd=fd, follow_symlinks=False)):
                        os.unlink(lock, dir_fd=fd)
                finally:
                    os.close(handle)

    def prepare_publication(self, raw, current, wanted, additions):
        candidate = root_candidate(raw or b'', current, additions, wanted)
        paths = {p[2] for p in [*current.values(), *wanted]}
        for path in sorted(paths | {ROOT}):
            _, missing = global_ignore.paths.destination(self.fs, self.home, path)
            with self.fs.parent(self.home, missing[0] if missing else path) as (fd, name, check):
                if not os.access('.', os.W_OK | os.X_OK, dir_fd=fd):
                    raise ValueError('parent unavailable')
                self.fs.swap_supported(fd)
                if path == ROOT and raw is not None:
                    self.fs.publication_source(fd, name, limit=ROOT_LIMIT, tracked=bool(candidate[1]))
                check()
        return candidate

    def publish(self, wanted, expected):
        self.published = False
        with ExitStack() as locks:
            locks.enter_context(self.lock())
            raw, stamp, current, defaults, evidence, states = self.observe(wanted)
            if digest((raw, stamp, current, defaults, evidence, states)) != expected or 'different' in states.values():
                raise ValueError('stale profile plan')
            additions = [p for p in sorted(wanted) if states[role_of(p[2])] in ('create', 'bind')]
            if additions:
                candidate, insertions = self.prepare_publication(raw, current, wanted, additions)

            def validate(*_):
                latest = self.observe(wanted)
                if (latest[:4] != (raw, stamp, current, defaults) or latest[4] != evidence or latest[5] != states):
                    raise ValueError('target changed')
            paths = sorted({p[2] for p in [*current.values(), *wanted]})
            validate()
            for path in paths:
                while len(evidence[path]) == 3:
                    parent, _, missing = evidence[path]
                    created = global_ignore.paths.create_parent(self.fs, self.home, missing[0], parent)
                    self.published = True
                    for other in paths:
                        seen = evidence[other]
                        if len(seen) == 3 and seen[0] == parent and seen[2][0] == missing[0]:
                            chain, markers = parent
                            suffix = (seen[2][1:],) if len(seen[2]) > 1 else ()
                            evidence[other] = ((chain + (created,), markers), None, *suffix)
                    validate()
                locks.enter_context(self.lock(path))
            validate()
            for p in wanted:
                _, _, path, name, email = p
                role = role_of(path)
                if states[role] == 'create':
                    self.fs.publish_content(self.home, path, fragment(name, email), validate,
                                            limit=FRAGMENT_LIMIT, create_only=True)
                    self.published = True
                    data, evidence[path] = self.file(path, FRAGMENT_LIMIT)
                    if data != fragment(name, email):
                        raise ValueError('fragment publication uncertain')
                    states[role] = 'bind'
                    validate()
            if additions:
                self.fs.publish_content(self.home, ROOT, candidate, validate, limit=ROOT_LIMIT,
                                        tracked=bool(insertions), insertions=insertions)
                self.published = True
            result = self.observe(wanted)
            after, _, active, defaults, final_evidence, final = result
            if ((additions and after != candidate) or final_evidence != evidence
                    or any(v != 'match' for v in final.values())):
                raise ValueError('publication uncertain')
            native_origins(defaults, active.values())
            if self.observe(wanted) != result:
                raise ValueError('target changed')


def root_candidate(raw, current, additions, wanted):
    """Keep source order when a later selected declaration was restored first."""
    # Insert relative to selected source ranks. A Macseed-created declaration
    # retains its source rank so independent, out-of-order selections converge.
    positions = []
    ranks = {p[2]: p[0] for p in wanted}
    for existing in current.values():
        scope = re.escape(existing[1].encode())
        header = rb'(?m)^[ \t]*\[(?i:includeif)[ \t]+"gitdir:~/' + scope + rb'/"\][ \t]*(?:[#;][^\n]*)?\r?$'
        matches = list(re.finditer(header, raw))
        if len(matches) != 1:
            raise ValueError('unqualified insertion point')
        hint = re.search(rb'# macseed-git-order=([0-9]{1,2})\s*$', matches[0][0])
        rank = ranks.get(existing[2], int(hint[1]) if hint else existing[0])
        positions.append((rank, matches[0].start()))
    chunks = {}
    for p in additions:
        offset = next((pos for rank, pos in positions if rank >= p[0]), len(raw))
        chunks[offset] = chunks.get(offset, b'') + declaration(p)
    if raw and len(raw) in chunks:
        chunks[len(raw)] = b'\n' + chunks[len(raw)]
    insertions = sorted(chunks.items())
    candidate = raw
    for offset, chunk in reversed(insertions):
        candidate = candidate[:offset] + chunk + candidate[offset:]
    if len(candidate) > ROOT_LIMIT or len(entries(candidate)) != len(entries(raw)) + len(additions):
        raise ValueError('invalid declaration order')
    # Boundary validation must preserve every original parsed entry.
    expected = []
    start = 0
    for offset, chunk in insertions:
        expected.extend(entries(raw[start:offset]))
        expected.extend(entries(chunk))
        start = offset
    expected.extend(entries(raw[start:]))
    if entries(candidate) != expected:
        raise ValueError('invalid insertion boundary')
    if all(offset == len(raw) for offset, _ in insertions):
        insertions = None
    return candidate, insertions


def main():
    mode, *args = sys.argv[1:]
    if mode == 'snapshot':
        import snapshot
        raw = sys.stdin.buffer.read(1048577)
        if len(raw) > 1048576:
            raise ValueError()
        snapshot.records(raw)
        return
    data = sys.stdin.buffer.read(262145)
    if len(data) > 262144:
        raise ValueError('oversized request')
    if mode == 'validate':
        decode(args[0], data)
        return
    graph = Graph()
    if mode == 'default':
        key, expected = args
        if key not in ('user.name', 'user.email'):
            raise ValueError()
        value = default_identity(data.decode())
        with graph.lock():
            original = graph.observe([])
            raw, stamp, active, defaults, evidence, _ = original
            if not active or key in defaults or digest((raw, stamp, active, evidence)) != expected:
                raise ValueError('default changed')
            prefix = ('[user]\n\t' + key[5:] + ' = ' + quoted(value) + '\n').encode()
            def validate(*_):
                if graph.observe([]) != original:
                    raise ValueError('target changed')
            if entries(prefix + raw) != entries(prefix) + entries(raw):
                raise ValueError('invalid global default insertion')
            graph.fs.publish_content(graph.home, ROOT, prefix + raw, validate, limit=ROOT_LIMIT,
                                     tracked=True, insertions=[(0, prefix)])
        return
    wanted = []
    for line in data.splitlines():
        key, record = line.split(b'\t')
        wanted.append(decode(key.decode(), record))
    compatible(wanted)
    if mode == 'apply':
        try:
            graph.publish(wanted, *args)
        except (OSError, ValueError, subprocess.SubprocessError):
            if graph.published:
                # A completed file publication remains observable even when a
                # subsequent guard rejects activation or final verification.
                sys.exit(3)
            raise
        return
    raw, stamp, current, defaults, evidence, states = graph.observe(wanted)
    if current:
        native_origins(defaults, current.values())
    if mode == 'scan':
        if not current or graph.observe(wanted) != (raw, stamp, current, defaults, evidence, states):
            raise ValueError('target changed')
        print(digest((raw, stamp, current, evidence)))
        for role, p in current.items():
            print(key_for(role), encode(p).decode(), sep='\t')
    elif mode in ('plan', 'check'):
        merged = dict(current)
        for p in wanted:
            merged[role_of(p[2])] = p
        if merged != current or not current:
            native_origins(defaults, merged.values())
        additions = [p for p in sorted(wanted) if states[role_of(p[2])] in ('create', 'bind')]
        selected = [role_of(p[2]) for p in sorted(wanted) if role_of(p[2]) in current]
        if [role for role in current if role in selected] != selected:
            raise ValueError('target order differs')
        if mode == 'plan' and additions:
            graph.prepare_publication(raw, current, wanted, additions)
            for path in {ROOT, *(p[2] for p in [*current.values(), *wanted])}:
                if os.path.lexists(Path(graph.home) / (path + '.lock')):
                    raise ValueError('Git lock unavailable')
        if graph.observe(wanted) != (raw, stamp, current, defaults, evidence, states):
            raise ValueError('target changed')
        print(digest((raw, stamp, current, defaults, evidence, states)))
        for role, state in states.items():
            print(key_for(role), state)
    else:
        raise ValueError()


if __name__ == '__main__':
    try:
        main()
    except OSError as exc:
        sys.exit(1 if exc.errno in (errno.ENOENT, errno.ENOTDIR, errno.ELOOP, errno.EEXIST) else 2)
    except (ValueError, TypeError) as exc:
        sys.exit(2 if str(exc) in ('target changed', 'target_changed', 'observation_failed', 'publication_uncertain') else 1)
    except subprocess.SubprocessError:
        sys.exit(2)
