"""Observe and publish opaque VS Code settings using the shared safe-save primitives."""
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'shell'))
import sources as fs

PARTS = ('Library', 'Application Support', 'Code', 'User')
NAME = 'settings.json'
BACKUP = NAME + '.bootstrap.bak'
PENDING = '.macseed-shell-pending-'
ARCHIVE = '.macseed-vscode-recovered-'
LIMIT = 33 * 1024 * 1024
Invalid = fs.base.Invalid
stamp = fs.base.stamp


def entry(directory, name):
    try:
        return os.stat(name, dir_fd=directory, follow_symlinks=False)
    except FileNotFoundError:
        return None


@contextmanager
def destination(home, changed=None, expected=()):
    """Stop only at confirmed absence. Recheck the entire chain after each mkdir."""
    previous = ()
    for depth in range(len(PARTS) + 1):
        relative = '/'.join((*PARTS[:depth], NAME))
        with fs.parent(home, relative, allow_hidden_library=True) as (directory, _, check):
            chain, _ = check()
            if chain[:len(previous)] != previous:
                raise Invalid('target_changed')
            previous = chain
            if depth == len(PARTS):
                yield directory, check
                return
            child = PARTS[depth]
            present = entry(directory, child) is not None
            if changed and (chain[:len(expected)] != expected[:len(chain)] or
                            present != (len(chain) < len(expected))):
                raise Invalid('target_changed')
            if present:
                continue
            fs.swap_supported(directory)
            if not os.access('.', os.W_OK | os.X_OK, dir_fd=directory):
                raise Invalid('unsafe_directory')
            if changed is None:
                yield directory, check
                return
            check()
            os.mkdir(child, 0o700, dir_fd=directory)
            changed('directory_created')
            previous += (stamp(os.stat(child, dir_fd=directory, follow_symlinks=False))[:6],)
            check()


def file_state(directory, name):
    before = entry(directory, name)
    if before is None:
        return None
    if not stat.S_ISREG(before.st_mode) or before.st_mode & 0o7000:
        raise Invalid('unsafe_file')
    raw = fs.base.read_file(name, directory, limit=LIMIT)
    data, info, metadata = fs.publication_source(directory, name, limit=LIMIT, created_content=raw)
    if data != raw or stamp(info) != stamp(before):
        raise Invalid('target_changed')
    return raw, stamp(info), tuple(sorted(metadata.items()))


def matching_link(directory, before, candidate):
    # The sole link exception is read-only byte equality. Never publish through it.
    target = os.stat(NAME, dir_fd=directory)
    if not stat.S_ISREG(target.st_mode) or target.st_size != len(candidate):
        raise Invalid('unsafe_link')
    fd = os.open(NAME, os.O_RDONLY | os.O_NONBLOCK, dir_fd=directory)
    with os.fdopen(fd, 'rb') as stream:
        if (stamp(os.fstat(fd)) != stamp(target) or stream.read(len(candidate) + 1) != candidate
                or stamp(os.fstat(fd)) != stamp(target) or stamp(os.stat(NAME, dir_fd=directory)) != stamp(target)
                or stamp(os.stat(NAME, dir_fd=directory, follow_symlinks=False)) != stamp(before)):
            raise Invalid('unsafe_link')
    return candidate, stamp(before), stamp(target)


def observe(home, candidate, ignore=()):
    with destination(home) as (directory, check):
        chain, _ = check()
        if len(chain) <= len(PARTS):
            return chain, None, None, ()
        before = entry(directory, NAME)
        if before and stat.S_ISLNK(before.st_mode):
            current = matching_link(directory, before, candidate)
        else:
            current = file_state(directory, NAME)
        archives = []
        with os.scandir(directory) as entries:
            for row in entries:
                if row.name.startswith(PENDING) and (str(Path(*PARTS)), row.name) not in ignore:
                    raise Invalid('recovery_pending')
                if row.name.startswith(ARCHIVE):
                    archives.append(row.name)
        backup = None
        if current is None or current[0] != candidate:
            fs.swap_supported(directory)
            if not os.access('.', os.W_OK | os.X_OK, dir_fd=directory):
                raise Invalid('unsafe_directory')
            backup = file_state(directory, BACKUP)
            if current and backup and current[0] != backup[0]:
                # Safe-save preserves each destination's mode. Reusing an older
                # backup must never grant wider access to the settings bytes.
                current_mode, backup_mode = current[1][2], backup[1][2]
                if backup_mode & ~current_mode & 0o077:
                    raise Invalid('unsafe_backup_permissions')
        check()
        return chain, current, backup, tuple(sorted(archives))


def evidence(candidate, state, depth=None):
    chain, current, backup, archives = state
    depth = len(chain) if depth is None else depth
    # The lifecycle lease may create Library/Application Support after Preview.
    if depth != len(chain) and not 1 <= depth < len(chain) <= 3:
        raise Invalid('target_changed')
    digest = hashlib.sha256(candidate)
    digest.update(json.dumps(chain[:depth]).encode())
    if archives:
        digest.update(json.dumps(archives).encode())
    for item in (current, backup):
        if item is None:
            digest.update(b'-')
        else:
            digest.update(hashlib.sha256(item[0]).digest())
            digest.update(repr(item[1:]).encode())
    return str(depth) + ':' + digest.hexdigest()


def require(candidate, state, expected):
    if evidence(candidate, state, int(expected.partition(':')[0])) != expected:
        raise Invalid('target_changed')


def publish(home, candidate, state, changed):
    chain, current, backup, archives = state
    if len(chain) <= len(PARTS):
        with destination(home, changed, chain) as (_, check):
            full, _ = check()
            if full[:len(chain)] != chain:
                raise Invalid('target_changed')
        state = (full, None, None, archives)

    def validate(ignore=()):
        if observe(home, candidate, ignore) != state:
            raise Invalid('target_changed')

    def replace(name, raw, original):
        scope = 'backup' if name == BACKUP else 'target'
        owner = os.environ.get('MACSEED_PUBLICATION_OWNER')
        if original is not None and owner and os.environ.get('MACSEED_APPLICATION_EXECUTION') == 'true':
            # Private Bootstrap scratch only. The collecting owner publishes
            # durable evidence only for a proven interrupted replacement.
            with private_directory(os.environ.get('MACSEED_ITEM_STATE_DIR', '')) as items:
                fs.write_file(items, 'vscode-before-' + scope, evidence(owner.encode(), state).encode())
        print(scope + '_attempt', flush=True)
        try:
            fs.publish_content(home, '/'.join((*PARTS, name)), raw, validate, limit=LIMIT,
                               create_only=original is None, opaque=True,
                               replace_original=original[0] if original else None)
        except fs.base.PublicationUncertain as exc:
            if exc.phase == 'verification':
                # The exchange returned. The postcondition is still uncertain.
                changed(scope + '_published')
                print('postcheck_failed', flush=True)
            raise
        changed(scope + '_published')

    @contextmanager
    def postcheck():
        # This read is outside the safe-save primitive. Its publication receipt
        # already exists and does not imply the next exchange ever started.
        try:
            yield
        except (OSError, ValueError) as exc:
            print('postcheck_failed', flush=True)
            if isinstance(exc, Invalid) and str(exc) in {
                    'recovery_pending', 'unsafe_backup_permissions', 'unsupported_metadata'}:
                raise
            failure = fs.base.PublicationUncertain('verification_failed')
            failure.phase = 'verification'
            raise failure from exc

    validate()
    if current is not None and (backup is None or backup[0] != current[0]):
        replace(BACKUP, current[0], backup)
        with postcheck():
            updated = observe(home, candidate)
            if updated[:2] != state[:2] or updated[3] != archives or updated[2] is None or updated[2][0] != current[0]:
                raise Invalid('target_changed')
            state = updated
    replace(NAME, candidate, current)
    with postcheck(), destination(home) as (directory, check):
        published = file_state(directory, NAME)
        if (check()[0] != state[0] or published is None or published[0] != candidate or
                file_state(directory, BACKUP) != state[2]):
            raise Invalid('publication_uncertain')
        check()


@contextmanager
def private_directory(name, parent=None):
    fd = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent)
    try:
        info = os.fstat(fd)
        if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700 or info.st_flags:
            raise Invalid('recovery_pending')
        fs.require_empty_acl(fd)
        yield fd
    finally:
        os.close(fd)


def pending_entries(directory):
    with os.scandir(directory) as entries:
        return {row.name for row in entries if row.name.startswith(PENDING)}


@contextmanager
def interruption(home):
    with fs.parent(home, '/'.join((*PARTS, NAME)), allow_hidden_library=True) as (directory, _, check):
        names = pending_entries(directory)
        if len(names) != 1:
            raise Invalid('recovery_pending')
        name = names.pop()
        if not re.fullmatch('[a-f0-9]{32}', name[len(PENDING):]):
            raise Invalid('recovery_pending')
        with private_directory(name, directory) as workspace:
            yield directory, check, workspace, name


def observation_binding(context, lease, owner, scope, *, moved_from=None, archived=None):
    directory, check, workspace, name = context
    info = stamp(os.fstat(workspace))
    metadata = fs.attributes(workspace)
    if (os.listdir(workspace) != ['observed'] or set(metadata) - {b'com.apple.provenance'}
            or entry(directory, '.macseed-shell-predecessor-' + name[len(PENDING):]) is not None):
        raise Invalid('recovery_pending')
    current, backup = file_state(directory, NAME), file_state(directory, BACKUP)
    observed = file_state(workspace, 'observed')
    if (not current or not backup or not observed or
            (current[0] == backup[0]) != (scope == 'target')):
        raise Invalid('recovery_pending')
    original = current if scope == 'target' else backup
    if observed[0] != original[0] or observed[1][2:5] != original[1][2:5]:
        raise Invalid('recovery_pending')
    # The observed copy can have incomplete metadata. Preserve and bind it
    # exactly as collected. It is never a source of replacement bytes.
    with os.scandir(directory) as entries:
        archives = tuple(sorted(r.name for r in entries if r.name.startswith(ARCHIVE) and r.name != archived))
    before = evidence(owner.encode(), (check()[0], current, backup, archives))
    if (stamp(os.fstat(workspace)) != info or
            stamp(os.stat(name, dir_fd=directory if moved_from is None else moved_from[0],
                          follow_symlinks=False)) != info):
        raise Invalid('target_changed')
    if moved_from is not None:
        # Only the workspace ctime can change during its exclusive rename.
        info = (*info[:-1], moved_from[1])
    binding = (owner, lease.target, name, scope, before, info, metadata, observed[1:])
    digest = hashlib.sha256(repr(binding).encode()).hexdigest()
    return before.encode(), f'v1 {scope} {digest}'.encode()


def collect_interruption(lease, item_path, item_identity, failure):
    """Run after child collection, while the same Restore still owns admission."""
    scope = failure.get('effect_scope')
    # A writer interrupted after flushing its attempt can only report the
    # generic target_conflict. No diagnostic alone establishes non-publication.
    if (scope not in ('backup', 'target') or failure.get('item_id') != NAME
            or failure.get('action') != 'replace_with_backup' or failure.get('outcome') != 'failure'
            or failure.get(scope + '_published') or failure.get('postcheck_failed')
            or failure.get('reason') not in ('vscode_settings_staging_metadata_copy_failed',
                'vscode_settings_staging_metadata_copy_mismatch', 'vscode_settings_staging_uncertain', 'target_conflict')):
        return
    owner = lease.value['owner']
    with interruption(str(lease.home or Path.home())) as context, private_directory(item_path) as items:
        before, record = observation_binding(context, lease, owner, scope)
        if (not os.path.samestat(item_identity, os.fstat(items)) or
                fs.base.read_file('vscode-before-' + scope, items, private=True, limit=66) != before or
                pending_entries(context[0]) != {context[3]} or not lease.owns_active()):
            return
        fs.write_file(lease.directory_fd, 'vscode-observed-' + owner, record)
        os.fsync(lease.directory_fd)


def archive_observation(context, lease, owner, proof):
    directory, _, workspace, name = context
    archive = ARCHIVE + name[len(PENDING):]
    record = proof()
    match = re.fullmatch(rb'v1 (target|backup) [a-f0-9]{64}', record)
    if not match or entry(directory, archive) is not None:
        raise Invalid('recovery_pending')
    scope = match[1].decode()
    ctime = os.fstat(workspace).st_ctime_ns

    def verify(expected, moved_from=None, archived=None):
        _, binding = observation_binding(context, lease, owner, scope, moved_from=moved_from, archived=archived)
        if binding != record or pending_entries(directory) != expected or proof() != record:
            raise Invalid('recovery_pending')

    verify({name})
    # A second pending name keeps Preview fenced across both the move
    # and its postcheck. Never remove an unfinished archive or overwrite it.
    guard = name + '.recovering'
    os.mkdir(guard, 0o700, dir_fd=directory)
    with private_directory(guard, directory) as wrapper:
        def verify_wrapper(path, contents):
            if (os.listdir(wrapper) != contents or
                    not os.path.samestat(os.fstat(wrapper), os.stat(path, dir_fd=directory, follow_symlinks=False))):
                raise Invalid('recovery_pending')

        os.fsync(directory)
        verify({name, guard})
        verify_wrapper(guard, [])
        fs.rename(directory, name, wrapper, name, 4)
        os.fsync(wrapper)
        os.fsync(directory)
        verify({guard}, (wrapper, ctime))
        verify_wrapper(guard, [name])
        fs.rename(directory, guard, directory, archive, 4)
        try:
            os.fsync(directory)
            verify(set(), (wrapper, ctime), archive)
            verify_wrapper(archive, [name])
        except (OSError, ValueError):
            # Keep the archive and fence a last-gap edit before releasing admission.
            os.mkdir(guard, 0o700, dir_fd=directory)
            os.fsync(directory)
            raise


def recover(home):
    """Archive one pre-exchange observation. Never restore bytes from it."""
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'core/application-interface'))
    import core
    from external_state import Lifecycle, completed, read_state, target_identity
    bundle = core.bundle
    lease = Lifecycle(home)
    try:
        with bundle.directory_lock(bundle.CONFIG), bundle.directory_lock(Path(home)):
            if os.path.lexists(bundle.RECOVERY) or core.retained_tool_reason() or core.homebrew_lifecycle.pending():
                raise Invalid('recovery_pending')
            lease.lock(False)
            active = read_state(lease.directory_fd)
            if not completed(active):
                raise Invalid('recovery_pending')
            owner = active['owner']

            def proof():
                if (read_state(lease.directory_fd) != active or os.pread(lease.descriptor, 65, 0) != owner.encode()
                        or target_identity(home, lease.directory_fd, lease.descriptor) != lease.target):
                    raise Invalid('recovery_pending')
                return fs.base.read_file('vscode-observed-' + owner, lease.directory_fd, private=True, limit=128)

            with interruption(home) as context:
                archive_observation(context, lease, owner, proof)
    except bundle.Invalid as exc:
        raise Invalid('recovery_pending') from exc
    finally:
        lease.__exit__(None, None, None)


def main(action, source=None, expected=''):
    home = os.environ['HOME']
    if action == 'recover' and source is None:
        recover(home)
        print('vscode_settings_observation_archived')
        return 0
    if source is None:
        raise Invalid('recovery_pending')
    candidate = fs.base.read_file(source, limit=LIMIT)
    state = observe(home, candidate)
    token = evidence(candidate, state)
    if expected:
        require(candidate, state, expected)
    same = state[1] is not None and state[1][0] == candidate
    if action == 'inspect':
        print(token)
        return 0 if same else 1
    if action != 'apply' or not expected or same:
        raise Invalid('target_changed')
    publish(home, candidate, state, lambda step: print(step, flush=True))
    return 0


def diagnostic(exc):
    """Only fixed codes cross the helper boundary, never exception or path text."""
    if isinstance(exc, fs.base.PublicationUncertain):
        mapped = fs.base.failure_diagnostic(exc)
        if mapped in {'shell_staging_metadata_copy_failed', 'shell_staging_metadata_copy_mismatch',
                      'shell_staging_target_changed', 'shell_verification_target_changed'}:
            return 'vscode_settings_' + mapped.removeprefix('shell_')
        return {'staging': 'vscode_settings_staging_uncertain', 'exchange': 'vscode_settings_exchange_uncertain',
                'verification': 'vscode_settings_verification_uncertain'}.get(
                    getattr(exc, 'phase', None), 'vscode_settings_publication_uncertain')
    if isinstance(exc, Invalid) and str(exc) in {'recovery_pending', 'target_changed', 'unsafe_backup_permissions',
                                                 'unsupported_metadata', 'publication_uncertain'}:
        return 'vscode_settings_' + str(exc)
    return 'target_conflict'


if __name__ == '__main__':
    try:
        sys.exit(main(*sys.argv[1:]))
    except (OSError, ValueError) as exc:
        print(diagnostic(exc))
        sys.exit(2)
