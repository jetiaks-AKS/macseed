"""Fail-closed Execute fence for unconfirmed external-process consequences.

Inspection is read-only. Only a fresh Execute can consume a bound collection
receipt, under the same exclusive lock that admits native execution.
"""
import fcntl
import os
import json
import re
from pathlib import Path
import sys
import stat
import uuid

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'apps/adapters'))
import homebrew_lifecycle as brew
from homebrew_lifecycle import state_directory_fd, read_state, journal, private_file
from cask_resources import digest, valid_record

KEY = 'MACSEED_EXTERNAL_JOURNAL_FD'
UNBOUND = object()


class ExternalStateUnavailable(Exception):
    """No mutation may launch without durable, exclusively owned admission."""


class AdmissionChanged(Exception):
    """Another owner completed since this Execute recomputed its plan."""


def completed(value):
    return (set(value) == {'contract', 'tool', 'state', 'owner', 'quiescence_confirmed'} and
            type(value['contract']) is int and value['contract'] == 1 and
            value['tool'] == 'external_process' and value['state'] == 'quiescent' and
            value['quiescence_confirmed'] is True and isinstance(value['owner'], str) and
            len(value['owner']) == 32 and all(c in '0123456789abcdef' for c in value['owner']))


def inherited_owner(descriptor, value):
    raw = os.environ.get(KEY, '')
    if not raw.isascii() or not raw.isdigit() or int(raw) <= 2 or value.get('state') != 'active':
        return False
    try:
        info = os.fstat(int(raw))
        private_file(info)
        current = os.stat('lifecycle.lock', dir_fd=descriptor, follow_symlinks=False)
        return ((info.st_dev, info.st_ino) == (current.st_dev, current.st_ino) and
                os.pread(int(raw), 65, 0).decode('ascii') == value.get('owner'))
    except (OSError, ValueError, UnicodeError):
        return False


def directory(home=None):
    return (Path.home() if home is None else Path(home)).resolve() / 'Library/Application Support/Macseed/ExternalProcesses'


def traversal_marker(directory_fd, name):
    """Only the owning Bootstrap's empty, single-link file records a boundary."""
    info = os.stat(name, dir_fd=directory_fd, follow_symlinks=False)
    if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1
            or info.st_size != 0 or info.st_mode & 0o022):
        raise ValueError('invalid traversal marker')


def collected_cask(home, item_directory, original):
    """Only the sole Homebrew marker from this Bootstrap can narrow its fence."""
    item = os.open(item_directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        # Bootstrap reaches this boundary after domain traversal, before final
        # Verification. Its presence says nothing about the verification result.
        if not os.path.samestat(os.fstat(item), original):
            return None
        marker = read_state(item, 'external-tool-active.json')
        traversal_marker(item, 'verification-active')
    finally:
        os.close(item)
    fd = state_directory_fd(brew.state_directory() if home is None else Path(home).resolve() /
                            'Library/Application Support/Macseed/Homebrew', home=home)
    try:
        record = read_state(fd)
        if not valid_record(record):
            return None
        active = dict(tool='homebrew', state='active', owner=record['owner'])
        failed = dict(active, state='unknown_consequences', contract=1, kind='cask', token=record['token'])
        cause = marker.get('cause')
        if marker == active or (cause in ('progress_observation_failed', 'cancelled', 'item_stalled_timeout',
                                         'item_install_failed') and marker == dict(failed, cause=cause)):
            return digest(record)
    finally:
        os.close(fd)


def target_identity(home, fd, lock):
    live = state_directory_fd(directory(home), home=home)
    try:
        if (not os.path.samestat(os.fstat(live), os.fstat(fd)) or
                not os.path.samestat(os.fstat(lock), os.stat('lifecycle.lock', dir_fd=live, follow_symlinks=False))):
            raise ValueError('recovery directory changed')
        stats = (os.stat(home or Path.home(), follow_symlinks=False), os.fstat(live), os.fstat(lock))
        return [[info.st_dev, info.st_ino] for info in stats]
    finally:
        os.close(live)


def collection(directory_fd, lock, value, home=None):
    """Classify a journal under the lock. Return a private binding only on proof."""
    owner = value.get('owner')
    if not isinstance(owner, str) or not re.fullmatch('[a-f0-9]{32}', owner):
        return 'operation_evidence_incomplete', None
    if (os.pread(lock, 65, 0) != owner.encode() or
            not os.path.samestat(os.fstat(lock), os.stat('lifecycle.lock', dir_fd=directory_fd, follow_symlinks=False))):
        return 'operation_owner_changed', None
    expected = dict(contract=2, tool='external_process', state='collected', owner=owner, quiescence_confirmed=True)
    if type(value.get('contract')) is not int or value.get('quiescence_confirmed') is not True:
        return 'operation_collection_missing', None
    expected['target'] = target_identity(home, directory_fd, lock)
    target = value.get('target')
    if (target != expected['target'] or any(type(number) is not int for pair in target for number in pair)):
        return 'operation_owner_changed', None
    if 'cask' in value:
        binding = value['cask']
        if not isinstance(binding, str) or not re.fullmatch('[a-f0-9]{64}', binding):
            return 'operation_evidence_incomplete', None
        expected['cask'] = binding
        if brew.resource_binding() != binding:
            return 'operation_resource_changed', None
        state, reason = brew.inspect_lifecycle()
        if brew.resource_binding() != binding:
            return 'operation_resource_changed', None
        if (state, reason) not in brew.FRESH_CASK:
            return reason, None
    if value != expected:
        return 'operation_evidence_incomplete', None
    try:
        archived = read_state(directory_fd, 'recovery-' + owner + '.json')
    except FileNotFoundError:
        pass
    else:
        if archived != value:
            return 'operation_resource_changed', None
    return 'operation_collected', digest(value)


def inspect(*, allow_inherited=False, include_completed_owner=False):
    """Never creates a lock, releases a marker or derives proof from a PID."""
    try:
        try:
            fd = state_directory_fd(directory())
        except FileNotFoundError:
            return 'clear', None
        try:
            try:
                value = read_state(fd)
            except FileNotFoundError:
                # The normal owner always leaves its terminal record in place.
                with os.scandir(fd) as entries:
                    return ('operation_record_missing' if next(entries, None) else 'clear'), None
            if allow_inherited and inherited_owner(fd, value):
                return 'clear', None
            lock = os.open('lifecycle.lock', os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=fd)
            try:
                private_file(os.fstat(lock))
                try:
                    fcntl.flock(lock, fcntl.LOCK_SH | fcntl.LOCK_NB)
                except BlockingIOError:
                    return 'operation_active', None
                if read_state(fd) != value:
                    return 'operation_owner_changed', None
                if completed(value) and os.pread(lock, 65, 0) == value['owner'].encode():
                    return 'clear', value['owner'] if include_completed_owner else None
                return collection(fd, lock, value)
            finally:
                os.close(lock)
        finally:
            os.close(fd)
    except (OSError, ValueError):
        return 'operation_evidence_unreadable', None


def pending(*, allow_inherited=False):
    reason, binding = inspect(allow_inherited=allow_inherited)
    return reason != 'clear' and binding is None


class Lifecycle:
    def __init__(self, home=None, *, expected_completed_owner=UNBOUND):
        self.home = home
        self.expected_completed_owner = expected_completed_owner
        self.directory_fd = self.descriptor = None
        self.archive_stamp = None
        self.new_lock = False
        self.value = self.expected = self.target = self.predecessor = None

    def lock(self, create):
        self.directory_fd = state_directory_fd(directory(self.home), create=create, home=self.home)
        flags = os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK
        if create:
            try:
                self.descriptor = os.open('lifecycle.lock', flags | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=self.directory_fd)
                self.new_lock = True
            except FileExistsError:
                pass
        if self.descriptor is None:
            self.descriptor = os.open('lifecycle.lock', flags, dir_fd=self.directory_fd)
        private_file(os.fstat(self.descriptor))
        fcntl.flock(self.descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        self.target = target_identity(self.home, self.directory_fd, self.descriptor)

    def reserve(self, expected):
        """Hold the predecessor through publication. Cancellation before admission preserves it."""
        try:
            self.lock(False)
            self.expected = expected
            self.check_reserved()
            return self
        except (OSError, ValueError) as exc:
            self.__exit__(None, None, None)
            raise ExternalStateUnavailable() from exc

    def check_reserved(self):
        value = read_state(self.directory_fd)
        if self.expected is None or collection(self.directory_fd, self.descriptor, value, self.home)[1] != self.expected:
            raise ValueError('recovery evidence changed')
        return value

    def __enter__(self):
        try:
            previous_cask = None
            if self.descriptor is not None:
                self.predecessor = self.check_reserved()
                previous_cask = self.predecessor.get('cask')
                name = 'recovery-' + self.predecessor['owner'] + '.json'
                try:
                    archived = read_state(self.directory_fd, name)
                except FileNotFoundError:
                    self.archive_stamp = journal(None, self.predecessor, self.directory_fd, name, exclusive=True)
                else:
                    if archived != self.predecessor:
                        raise ValueError('conflicting predecessor evidence')
            else:
                self.lock(True)
                previous = os.pread(self.descriptor, 65, 0)
                try:
                    current = read_state(self.directory_fd)
                except FileNotFoundError:
                    current = None
                    with os.scandir(self.directory_fd) as entries:
                        if not self.new_lock or any(entry.name != 'lifecycle.lock' for entry in entries):
                            raise ValueError('external lifecycle record missing')
                if (current is None and previous or current is not None and
                        (not completed(current) or previous != current['owner'].encode())):
                    raise ValueError('external lifecycle pending')
                completed_owner = current['owner'] if current else None
                if self.expected_completed_owner is not UNBOUND and completed_owner != self.expected_completed_owner:
                    raise AdmissionChanged()
            self.value = dict(contract=1, tool='external_process', state='active', owner=uuid.uuid4().hex)
            if previous_cask is not None:
                brew.retire_collected_cask(previous_cask, self.value['owner'])
            os.ftruncate(self.descriptor, 0)
            os.write(self.descriptor, self.value['owner'].encode('ascii'))
            os.fsync(self.descriptor)
            journal(None, self.value, self.directory_fd)
            return self
        except BaseException as exc:
            self.__exit__(None, None, None)
            if isinstance(exc, (OSError, ValueError)):
                raise ExternalStateUnavailable() from exc
            raise

    def owns_active(self):
        return (target_identity(self.home, self.directory_fd, self.descriptor) == self.target and
                read_state(self.directory_fd) == self.value and
                os.pread(self.descriptor, 65, 0) == self.value['owner'].encode() and
                os.path.samestat(os.fstat(self.descriptor), os.stat('lifecycle.lock', dir_fd=self.directory_fd,
                                                                   follow_symlinks=False)))

    def finish(self, confirmed, *, cask=None, traversed=False, verified=False):
        if not self.owns_active():
            raise ValueError('external lifecycle owner changed')
        if (confirmed and traversed) or cask is not None:
            receipt = dict(self.value, contract=2, state='collected', quiescence_confirmed=True, target=self.target)
            if cask is not None:
                receipt['cask'] = cask
            journal(None, receipt, self.directory_fd)
            if not confirmed:
                return True
        value = (dict(self.value, state='quiescent', quiescence_confirmed=True) if confirmed else
                 dict(self.value, state='unknown_consequences', cause='external_execution_unconfirmed'))
        journal(None, value, self.directory_fd)
        if confirmed and verified and self.predecessor is not None:
            name = 'recovery-' + self.predecessor['owner'] + '.json'
            try:
                if (read_state(self.directory_fd, name) != self.predecessor or read_state(self.directory_fd) != value
                        or not brew.same_journal(self.directory_fd, name, self.archive_stamp)):
                    return False
                os.unlink(name, dir_fd=self.directory_fd)
                os.fsync(self.directory_fd)
            except (OSError, ValueError):
                return False
        return True

    def __exit__(self, *_):
        for descriptor in (self.descriptor, self.directory_fd):
            if descriptor is not None:
                os.close(descriptor)
        self.descriptor = self.directory_fd = None


if __name__ == '__main__':
    if sys.argv[1:] == ['--inspect-recovery']:
        reason, binding = inspect()
        print(json.dumps(dict(reason=reason, eligible=binding is not None)))
    elif not sys.argv[1:]:
        sys.exit(0 if pending(allow_inherited=True) else 1)
    else:
        sys.exit(2)
