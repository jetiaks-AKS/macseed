"""Observe and publish opaque VS Code settings using the shared safe-save primitives."""
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import stat
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'shell'))
import sources as fs

PARTS = ('Library', 'Application Support', 'Code', 'User')
NAME = 'settings.json'
BACKUP = NAME + '.bootstrap.bak'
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
            return chain, None, None
        before = entry(directory, NAME)
        if before and stat.S_ISLNK(before.st_mode):
            current = matching_link(directory, before, candidate)
        else:
            current = file_state(directory, NAME)
        with os.scandir(directory) as entries:
            if any(row.name.startswith('.macseed-shell-pending-') and
                   (str(Path(*PARTS)), row.name) not in ignore for row in entries):
                raise Invalid('recovery_pending')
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
        return chain, current, backup


def evidence(candidate, state, depth=None):
    chain, current, backup = state
    depth = len(chain) if depth is None else depth
    # The lifecycle lease may create Library/Application Support after Preview.
    if depth != len(chain) and not 1 <= depth < len(chain) <= 3:
        raise Invalid('target_changed')
    digest = hashlib.sha256(candidate)
    digest.update(json.dumps(chain[:depth]).encode())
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
    chain, current, backup = state
    if len(chain) <= len(PARTS):
        with destination(home, changed, chain) as (_, check):
            full, _ = check()
            if full[:len(chain)] != chain:
                raise Invalid('target_changed')
        state = (full, None, None)

    def validate(ignore=()):
        if observe(home, candidate, ignore) != state:
            raise Invalid('target_changed')

    def replace(name, raw, original):
        scope = 'backup' if name == BACKUP else 'target'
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
            if updated[:2] != state[:2] or updated[2] is None or updated[2][0] != current[0]:
                raise Invalid('target_changed')
            state = updated
    replace(NAME, candidate, current)
    with postcheck(), destination(home) as (directory, check):
        published = file_state(directory, NAME)
        if (check()[0] != state[0] or published is None or published[0] != candidate or
                file_state(directory, BACKUP) != state[2]):
            raise Invalid('publication_uncertain')
        check()


def main(action, source, expected=''):
    home = os.environ['HOME']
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
