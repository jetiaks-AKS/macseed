"""Authorized native Homebrew lifecycle, under the managing user's identity.

No credential is received by Core. sudo communicates directly with a fixed
askpass helper. A durable private journal prevents overlap after interruption;
unknown privileged consequences are never cleared by payload Verification.
"""
import fcntl
import json
import os
from pathlib import Path
import signal
import stat
import subprocess
import sys

sys.dont_write_bytecode = True
import uuid

# This adapter is both a direct CLI and a package import from brew_items.py.
sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'core/application-interface'))
from item_execution import ItemExecutor, CANCELLED, STALLED, OBSERVATION_FAILED, ProcessTree

UNKNOWN = 129
DENIED = 131
JOURNAL_FD = 'MACSEED_HOMEBREW_JOURNAL_FD'


def state_directory():
    return Path.home().resolve() / 'Library/Application Support/Macseed/Homebrew'


def state_directory_fd(directory, create=False, home=None):
    """Walk beneath HOME without following links or writing through foreign parents."""
    home = Path.home() if home is None else Path(home)
    parts = directory.relative_to(home.resolve()).parts
    descriptor = os.open(home, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        for index, component in enumerate(('', *parts)):
            if component:
                made = False
                if create:
                    try:
                        os.mkdir(component, 0o700, dir_fd=descriptor)
                        made = True
                    except FileExistsError:
                        pass
                child = os.open(component, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=descriptor)
                if made:
                    try:
                        os.fsync(child)
                        os.fsync(descriptor)
                    except BaseException:
                        os.close(child)
                        raise
                os.close(descriptor)
                descriptor = child
            info = os.fstat(descriptor)
            if info.st_uid != os.getuid() or info.st_mode & (0o077 if index == len(parts) else 0o022):
                raise PermissionError('unsafe state directory')
        return descriptor
    except BaseException:
        os.close(descriptor)
        raise


def private_directory(directory):
    os.close(state_directory_fd(directory, create=True))


def private_file(info):
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077 or info.st_nlink != 1:
        raise PermissionError('unsafe lifecycle state')


def bind_owner(lock, owner):
    if os.pwrite(lock, owner.encode('ascii'), 0) != 32:
        raise OSError('incomplete lifecycle owner')
    os.fsync(lock)


def read_state(directory_fd, name='active.json'):
    descriptor = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory_fd)
    try:
        private_file(os.fstat(descriptor))
        data = os.read(descriptor, 4097)
        if len(data) > 4096:
            raise ValueError('oversized lifecycle state')
        try:
            value = json.loads(data)
        except (RecursionError, UnicodeError) as exc:
            raise ValueError('invalid lifecycle state') from exc
        if not isinstance(value, dict):
            raise ValueError('invalid lifecycle state')
        return value
    finally:
        os.close(descriptor)


def inherited_owner(directory_fd, value):
    raw = os.environ.get(JOURNAL_FD, '')
    if not raw.isascii() or not raw.isdigit() or int(raw) <= 2:
        return None
    descriptor = int(raw)
    try:
        info = os.fstat(descriptor)
        private_file(info)
        current = os.stat('lifecycle.lock', dir_fd=directory_fd, follow_symlinks=False)
        if (info.st_dev, info.st_ino) != (current.st_dev, current.st_ino):
            return None
        owner = os.pread(descriptor, 64, 0).decode('ascii')
        if len(owner) == 32 and value.get('owner') == owner:
            return descriptor
    except (OSError, ValueError, UnicodeError):
        pass
    return None


def quiescent(value):
    return (type(value.get('contract')) is int and value['contract'] == 1 and value.get('state') == 'quiescent' and
            value.get('quiescence_confirmed') is True and value.get('outcome') in ('success', 'failure') and
            value.get('kind') in ('formula', 'cask') and isinstance(value.get('owner'), str) and
            len(value['owner']) == 32 and all(c in '0123456789abcdef' for c in value['owner']))


def resource_decision(directory_fd, lock, record):
    import cask_resources
    try:
        private_file(os.fstat(lock))
        current = os.stat('lifecycle.lock', dir_fd=directory_fd, follow_symlinks=False)
        held = os.fstat(lock)
        if (held.st_dev, held.st_ino) != (current.st_dev, current.st_ino):
            return 'foreign', 'lifecycle_lock_changed'
        live = state_directory_fd(state_directory())
        try:
            if not os.path.samestat(os.fstat(live), os.fstat(directory_fd)):
                return 'foreign', 'resource_parent_changed'
            decision = cask_resources.assess(directory_fd, lock, record, state_directory())
            if decision in FRESH_CASK:
                if read_state(directory_fd) != record:
                    return 'unknown', 'lifecycle_changed'
                try:
                    archived = read_state(directory_fd, 'predecessor-' + record['owner'] + '.json')
                except FileNotFoundError:
                    pass
                else:
                    if archived != record:
                        return 'foreign', 'operation_resource_changed'
                scope = cask_resources.open_scope(directory_fd, record['owner'])
                try:
                    if cask_resources.directory_id(scope) != record['scope']:
                        return 'foreign', 'resource_directory_changed'
                finally:
                    os.close(scope)
            return decision
        finally:
            os.close(live)
    except PermissionError:
        return 'foreign', 'unsafe_resource_owner'
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        return 'unknown', 'resource_observation_failed'


def orphaned_cask(directory_fd):
    """Absence of the pointer is insufficient if private v2 evidence survives."""
    with os.scandir(directory_fd) as entries:
        for index, entry in enumerate(entries):
            if index >= 4096:
                return True
            name = entry.name
            if not name.startswith(('cask-', 'terminal-', 'launch-')):
                continue
            owner = name.partition('-')[2].removesuffix('.json')
            if len(owner) != 32 or any(ch not in '0123456789abcdef' for ch in owner):
                return True
            try:
                archived = read_state(directory_fd, 'predecessor-' + owner + '.json')
            except FileNotFoundError:
                return True
            from cask_resources import valid_record
            if not valid_record(archived) or archived['owner'] != owner:
                return True
            lock = os.open('lifecycle.lock', os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=directory_fd)
            try:
                private_file(os.fstat(lock))
                last_owner = os.pread(lock, 65, 0)
                if (len(last_owner) != 32 or any(ch not in b'0123456789abcdef' for ch in last_owner)
                        or last_owner == owner.encode()):
                    return True
            finally:
                os.close(lock)
    return False


def inspect_lifecycle():
    try:
        try:
            descriptor = state_directory_fd(state_directory())
        except FileNotFoundError:
            return 'clear', 'no_lifecycle'
        try:
            def current():
                try:
                    return read_state(descriptor)
                except FileNotFoundError:
                    return None
            value = current()
            if (value and value.get('contract') == 1 and value.get('state') == 'active'
                    and inherited_owner(descriptor, value) is not None):
                return 'clear', 'inherited_lifecycle'
            try:
                lock = os.open('lifecycle.lock', os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=descriptor)
            except FileNotFoundError:
                if value is None and not orphaned_cask(descriptor):
                    return 'clear', 'no_lifecycle'
                return 'unknown', 'resource_record_missing'
            try:
                private_file(os.fstat(lock))
                try:
                    fcntl.flock(lock, fcntl.LOCK_SH | fcntl.LOCK_NB)
                except BlockingIOError:
                    if value and value.get('contract') == 2 and os.pread(lock, 65, 0).decode('ascii') != value.get('owner'):
                        return 'foreign', 'lifecycle_owner_changed'
                    return 'active', 'lifecycle_lock_held'
                if current() != value:
                    return 'unknown', 'lifecycle_changed'
                if value is None:
                    return ('unknown', 'resource_record_missing') if orphaned_cask(descriptor) else ('clear', 'no_lifecycle')
                if value.get('contract') != 2:
                    if not quiescent(value):
                        return 'unknown', 'historical_evidence_insufficient'
                    if os.pread(lock, 65, 0) != value['owner'].encode():
                        return 'foreign', 'lifecycle_owner_changed'
                    return 'clear', 'confirmed_lifecycle'
                return resource_decision(descriptor, lock, value)
            finally:
                os.close(lock)
        finally:
            os.close(descriptor)
    except (OSError, ValueError):
        return 'unknown', 'lifecycle_unreadable'


def resource_binding():
    """Only a v2 predecessor extends the historical prepared-plan identity."""
    try:
        fd = state_directory_fd(state_directory())
        try:
            value = read_state(fd)
        finally:
            os.close(fd)
    except FileNotFoundError:
        return None
    except (OSError, ValueError):
        return 'unreadable'
    if value.get('contract') == 2:
        from cask_resources import digest
        return digest(value)
    return None


def pending():
    status, reason = inspect_lifecycle()
    return status != 'clear' and (status, reason) not in FRESH_CASK


FRESH_CASK = {('completed', 'owned_resources_released'), ('incomplete', 'launch_not_started'),
              ('incomplete', 'native_failed_resources_released')}


def admit_previous(directory_fd, lock, *, preserve=True):
    """Exclusive fresh admission retains the exact reconciled predecessor."""
    try:
        value = read_state(directory_fd)
    except FileNotFoundError:
        return not orphaned_cask(directory_fd)
    if value.get('contract') != 2:
        return quiescent(value) and os.pread(lock, 65, 0) == value['owner'].encode()
    if resource_decision(directory_fd, lock, value) not in FRESH_CASK:
        return False
    if not preserve:
        return True
    name = 'predecessor-' + value['owner'] + '.json'
    try:
        return read_state(directory_fd, name) == value
    except FileNotFoundError:
        journal(None, value, directory_fd, name, exclusive=True)
        return True


def retire_collected_cask(binding, successor):
    """Only the matching, exclusively reserved Bootstrap can consume this resource fence."""
    from cask_resources import digest, directory_id, workspace_metadata, open_scope
    fd = state_directory_fd(state_directory())
    try:
        lock = os.open('lifecycle.lock', os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd)
        try:
            private_file(os.fstat(lock))
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            value = read_state(fd)
            if digest(value) != binding or value.get('contract') != 2 or not admit_previous(fd, lock):
                raise ValueError('cask predecessor changed')
            # Keep the original receipt(s) and archive. Only an observed empty
            # workspace can be removed. rmdir also refuses a mounted directory.
            if resource_decision(fd, lock, value) not in FRESH_CASK:
                raise ValueError('cask resources changed')
            scope = open_scope(fd, value['owner'])
            try:
                name = 'cask-' + value['owner']
                if (directory_id(scope) != value['scope'] or
                        not os.path.samestat(os.fstat(scope), os.stat(name, dir_fd=fd, follow_symlinks=False))):
                    raise ValueError('cask workspace changed')
                if workspace_metadata(scope) == b'':
                    os.rmdir(name, dir_fd=fd)
            finally:
                os.close(scope)
            bind_owner(lock, successor)
            if read_state(fd) != value:
                raise ValueError('cask predecessor changed')
            os.unlink('active.json', dir_fd=fd)
            os.fsync(fd)
        finally:
            os.close(lock)
    finally:
        os.close(fd)


def same_journal(directory_fd, name, stamp):
    if stamp is None:
        return False
    current = os.stat(name, dir_fd=directory_fd, follow_symlinks=False)
    return os.path.samestat(stamp, current) and stamp.st_ctime_ns == current.st_ctime_ns


def journal(directory, value, directory_fd=None, name='active.json', *, exclusive=False):
    """Atomic publication, confirmed by both file and directory fsync."""
    owned_directory = directory_fd is None
    if owned_directory:
        directory_fd = state_directory_fd(directory, create=True)
    identity = None
    temporary = 'active.tmp' if name == 'active.json' else name + '.tmp'
    try:
        descriptor = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=directory_fd)
        info = os.fstat(descriptor)
        identity = info.st_dev, info.st_ino
        with os.fdopen(descriptor, 'w') as stream:
            json.dump(value, stream)
            stream.flush()
            os.fsync(stream.fileno())
        try:
            private_file(os.stat(name, dir_fd=directory_fd, follow_symlinks=False))
        except FileNotFoundError:
            pass
        if exclusive:
            # Keep the published inode pinned through link-count changes. The
            # creating operation alone can later dispose of this exact copy.
            with os.fdopen(os.open(temporary, os.O_RDONLY | os.O_NOFOLLOW, dir_fd=directory_fd), 'rb') as pinned:
                if not os.path.samestat(info, os.fstat(pinned.fileno())):
                    raise ValueError('journal changed')
                os.link(temporary, name, src_dir_fd=directory_fd, dst_dir_fd=directory_fd, follow_symlinks=False)
                os.unlink(temporary, dir_fd=directory_fd)
                os.fsync(directory_fd)
                return os.fstat(pinned.fileno())
        else:
            os.replace(temporary, name, src_dir_fd=directory_fd, dst_dir_fd=directory_fd)
        os.fsync(directory_fd)
    finally:
        try:
            if identity is not None:
                current = os.stat(temporary, dir_fd=directory_fd, follow_symlinks=False)
                if (current.st_dev, current.st_ino) == identity:
                    os.unlink(temporary, dir_fd=directory_fd)
        except FileNotFoundError:
            pass
        finally:
            if owned_directory:
                os.close(directory_fd)


def marker_fd():
    directory = os.environ.get('MACSEED_ITEM_STATE_DIR')
    if not directory:
        raise ValueError('missing operation state directory')
    descriptor = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    info = os.fstat(descriptor)
    if info.st_uid != os.getuid() or info.st_mode & 0o077:
        os.close(descriptor)
        raise PermissionError('unsafe operation state')
    return descriptor


def operation_unknown():
    try:
        marker = marker_fd()
        try:
            value = read_state(marker, 'external-tool-active.json')
        finally:
            os.close(marker)
    except FileNotFoundError:
        return False
    except (OSError, ValueError):
        return True
    try:
        descriptor = state_directory_fd(state_directory())
        try:
            record = read_state(descriptor)
            return (value.get('state') != 'active' or record.get('state') != 'active' or
                    value.get('owner') != record.get('owner') or
                    inherited_owner(descriptor, record) is None)
        finally:
            os.close(descriptor)
    except (OSError, ValueError, AttributeError):
        return True


class WriteAhead:
    """One existing Homebrew journal and lock, shared by nested Formula supervisors.

    Only the owning supervisor may publish confirmed quiescence. An inherited
    descriptor permits its children to use active state without clearing it.
    """
    def __init__(self, kind, token):
        self.kind, self.token = kind, token
        self.directory_fd = self.descriptor = None
        self.owner = False
        self.previous = os.environ.get(JOURNAL_FD)

    def __enter__(self):
        try:
            # Reject missing/unsafe operation state before creating durable state.
            marker = marker_fd()
            os.close(marker)
            self.directory_fd = state_directory_fd(state_directory(), create=True)
            try:
                self.value = read_state(self.directory_fd)
            except FileNotFoundError:
                self.value = {}
            self.descriptor = inherited_owner(self.directory_fd, self.value)
            if self.descriptor is not None and (self.value.get('contract') != 1 or self.value.get('state') != 'active'):
                raise OSError('inherited lifecycle is uncertain')
            if self.descriptor is None:
                self.descriptor = os.open('lifecycle.lock', os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK,
                                          0o600, dir_fd=self.directory_fd)
                self.owner = True
                private_file(os.fstat(self.descriptor))
                fcntl.flock(self.descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
                previous_owner = os.pread(self.descriptor, 65, 0)
                if previous_owner and (len(previous_owner) != 32 or any(c not in b'0123456789abcdef' for c in previous_owner)):
                    raise PermissionError('foreign lifecycle lock')
                # Re-read under the same lock used by native Cask lifecycles.
                if not admit_previous(self.directory_fd, self.descriptor):
                    raise OSError('lifecycle already pending')
                self.value = {'contract': 1, 'state': 'active', 'kind': self.kind,
                              'token': self.token, 'owner': uuid.uuid4().hex}
                bind_owner(self.descriptor, self.value['owner'])
                journal(state_directory(), self.value, self.directory_fd)
                marker = marker_fd()
                try:
                    try:
                        read_state(marker, 'external-tool-active.json')
                    except FileNotFoundError:
                        pass
                    else:
                        raise OSError('operation already pending')
                    journal(None, {'tool': 'homebrew', 'state': 'active', 'owner': self.value['owner']},
                            marker, name='external-tool-active.json')
                finally:
                    os.close(marker)
            os.environ[JOURNAL_FD] = str(self.descriptor)
            return self
        except BaseException:
            self.__exit__(None, None, None)
            raise

    def finish(self, status, confirmed):
        if not confirmed or status == UNKNOWN or operation_unknown():
            return quarantine(self.kind, self.token)
        if self.owner:
            current = read_state(self.directory_fd)
            if current != self.value:
                return quarantine(self.kind, self.token)
            # Only our own active marker may be removed. Unknown markers stay.
            marker = marker_fd()
            try:
                value = read_state(marker, 'external-tool-active.json')
                if value != {'tool': 'homebrew', 'state': 'active', 'owner': self.value['owner']}:
                    return quarantine(self.kind, self.token)
                journal(state_directory(), dict(self.value, state='quiescent', quiescence_confirmed=True,
                                                outcome='success' if status == 0 else 'failure'), self.directory_fd)
                if status == 0:
                    os.unlink('active.json', dir_fd=self.directory_fd)
                    os.fsync(self.directory_fd)
                os.unlink('external-tool-active.json', dir_fd=marker)
            finally:
                os.close(marker)
        return status

    def __exit__(self, *_):
        if self.previous is None:
            os.environ.pop(JOURNAL_FD, None)
        else:
            os.environ[JOURNAL_FD] = self.previous
        if self.owner and self.descriptor is not None:
            os.close(self.descriptor)
        if self.directory_fd is not None:
            os.close(self.directory_fd)
        self.descriptor = self.directory_fd = None


def quarantine(kind, token, cause=None):
    """Retain detected uncertainty across the current operation and fresh Restore.

    The durable active record remains blocking even if this update fails. Only
    our own record or a confirmed quiescent record may change; foreign or already
    uncertain lifecycle evidence is preserved.
    """
    if cause not in {'item_stalled_timeout', 'progress_observation_failed', 'cancelled', 'item_install_failed'}:
        cause = 'progress_observation_failed'
    value = {'contract': 1, 'tool': 'homebrew', 'state': 'unknown_consequences',
             'kind': kind, 'token': token, 'cause': cause}
    try:
        marker = marker_fd()
        try:
            try:
                current_marker = read_state(marker, 'external-tool-active.json')
            except FileNotFoundError:
                current_marker = None
            if current_marker is None or (current_marker.get('tool') == 'homebrew' and current_marker.get('state') == 'active'):
                journal(None, dict(current_marker or {}, **value), marker, name='external-tool-active.json')
        finally:
            os.close(marker)
        descriptor = state_directory_fd(state_directory(), create=True)
        lock = None
        try:
            try:
                current = read_state(descriptor)
            except FileNotFoundError:
                current = None
            inherited = inherited_owner(descriptor, current or {})
            if inherited is None:
                lock = os.open('lifecycle.lock', os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK,
                               0o600, dir_fd=descriptor)
                private_file(os.fstat(lock))
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                try:
                    current = read_state(descriptor)
                except FileNotFoundError:
                    current = None
            if (current is None or (current.get('contract') != 2 and (inherited is not None or
                    (quiescent(current) and os.pread(lock, 65, 0) == current['owner'].encode())))):
                journal(state_directory(), dict(current or {}, **value), descriptor)
        finally:
            if lock is not None:
                os.close(lock)
            os.close(descriptor)
    except (OSError, ValueError):
        # The write-ahead active record remains authoritative even when updating
        # its diagnostic state fails. No external launch preceded a failed begin.
        pass
    return UNKNOWN


def requalify(operation, token, qualification):
    from homebrew_cask import PublicObserver, classify
    observer = PublicObserver()
    prefix = Path(observer.read(['brew', '--prefix']).decode().strip())
    row = observer.cask(token)
    value = classify(row, prefix, observer, operation=operation)
    return value.get('qualification_id') == qualification and value.get('authorization_required') is True


def supervised_status(executor, status):
    """Only the supervisor can issue a control status across the Bash bridge."""
    if not status:
        return 0
    if status == 132 and executor.stopped_before_launch:
        return status
    reason = {STALLED: 'item_stalled_timeout', OBSERVATION_FAILED: 'progress_observation_failed',
              CANCELLED: 'cancelled'}.get(status)
    return status if reason and executor.reason == reason else 1


def authorized_run(operation, token, qualification):
    if os.getuid() == 0 or os.geteuid() != os.getuid() or operation not in ('install', 'reinstall'):
        return DENIED
    directory = state_directory()
    private_directory(directory)
    descriptor = os.open(directory / 'lifecycle.lock', os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
    with os.fdopen(descriptor, 'w') as lock:
        try:
            private_file(os.fstat(lock.fileno()))
        except PermissionError:
            return DENIED
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return UNKNOWN
        previous_owner = os.pread(lock.fileno(), 65, 0)
        if previous_owner and (len(previous_owner) != 32 or any(c not in b'0123456789abcdef' for c in previous_owner)):
            return UNKNOWN
        directory_fd = state_directory_fd(directory)
        try:
            if not admit_previous(directory_fd, lock.fileno(), preserve=False):
                return UNKNOWN
        finally:
            os.close(directory_fd)
        executor = ItemExecutor()
        signal.signal(signal.SIGTERM, executor.cancel)
        signal.signal(signal.SIGINT, executor.cancel)
        helper = Path(__file__).with_name('homebrew-askpass.sh').resolve()
        if not helper.is_file() or helper.stat().st_uid not in (0, os.getuid()) or helper.stat().st_mode & 0o022:
            return DENIED
        previous = dict(os.environ)
        try:
            # A secret never enters Python, JSON, environment values or a log.
            os.environ['SUDO_ASKPASS'] = str(helper)
            os.environ.pop('HOMEBREW_NO_SUDO', None)
            for name in ('SUDO_PROMPT', 'SUDO_USER', 'SUDO_UID', 'SUDO_GID'):
                os.environ.pop(name, None)
            status, _ = executor.run(['/usr/bin/sudo', '-A', '-v'])
            status = supervised_status(executor, status)
            if status:
                return status if status in (CANCELLED, STALLED, OBSERVATION_FAILED) else DENIED
            # Authorization can take arbitrarily long. It is not permission to
            # execute a changed definition, cleanup scope or target state.
            if not requalify(operation, token, qualification):
                return 128
            if executor.cancelled:
                return CANCELLED
            directory_fd = state_directory_fd(directory)
            marker = None
            try:
                def owns_lock():
                    return os.path.samestat(os.fstat(lock.fileno()), os.stat('lifecycle.lock', dir_fd=directory_fd, follow_symlinks=False))
                if not owns_lock() or not admit_previous(directory_fd, lock.fileno()):
                    return UNKNOWN
                marker = marker_fd()
                owner = uuid.uuid4().hex
                item = dict(tool='homebrew', state='active', owner=owner)
                record = dict(contract=1, state='active', operation=operation, owner=owner,
                              token=token, qualification_id=qualification)
                item_name = 'external-tool-active.json'
                item_stamp = journal(None, item, marker, item_name, exclusive=True)
                bind_owner(lock.fileno(), owner)
                journal(None, record, directory_fd)
                stamp = os.stat('active.json', dir_fd=directory_fd, follow_symlinks=False)
                status, _ = executor.run(['brew', operation, '--cask', token])
                status = supervised_status(executor, status)
                if (not owns_lock() or os.pread(lock.fileno(), 65, 0) != owner.encode()
                        or not os.path.samestat(os.fstat(directory_fd), os.stat(directory, follow_symlinks=False))
                        or not os.path.samestat(os.fstat(marker), os.stat(os.environ['MACSEED_ITEM_STATE_DIR'], follow_symlinks=False))
                        or not same_journal(directory_fd, 'active.json', stamp) or read_state(directory_fd) != record
                        or not same_journal(marker, item_name, item_stamp) or read_state(marker, item_name) != item):
                    return UNKNOWN
                stopped = status == 132 and executor.stopped_before_launch
                if not executor.unquiescent and ((status == 0 and executor.collected) or stopped):
                    os.unlink(item_name, dir_fd=marker)
                    os.fsync(marker)
                    os.unlink('active.json', dir_fd=directory_fd)
                    os.fsync(directory_fd)
                    return status
                # A nonzero native exit can leave installer-service work.
                cause = {124: 'item_stalled_timeout', 127: 'progress_observation_failed',
                         130: 'cancelled'}.get(status, 'item_install_failed')
                journal(None, dict(item, state='unknown_consequences', cause=cause), marker, item_name)
                journal(None, dict(record, state='unknown_consequences', cause=cause), directory_fd)
                return UNKNOWN
            finally:
                if marker is not None:
                    os.close(marker)
                os.close(directory_fd)
        finally:
            os.environ.clear()
            os.environ.update(previous)


def unprivileged_run(operation, token, qualification, prefix):
    import cask_resources as resources
    if os.environ.get('HOMEBREW_NO_SUDO') != '1' or os.getuid() == 0:
        return DENIED
    executor = ItemExecutor()
    signal.signal(signal.SIGTERM, executor.cancel)
    signal.signal(signal.SIGINT, executor.cancel)
    with WriteAhead('cask', token) as lease:
        if not lease.owner:
            return UNKNOWN
        fd = lease.directory_fd
        owner = lease.value['owner']
        name = 'cask-' + owner
        path = state_directory() / name
        try:
            initial_slot = resources.registration(prefix, token)
            baseline, mounted = resources.inventory(path)
        except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
            return lease.finish(OBSERVATION_FAILED, True)
        if mounted:
            return lease.finish(OBSERVATION_FAILED, True)
        os.mkdir(name, 0o700, dir_fd=fd)
        scope = resources.open_scope(fd, owner)
        try:
            identity = resources.directory_id(scope)
            initial_metadata = resources.workspace_metadata(scope)
            os.fsync(scope)
            value = dict(contract=2, kind='cask', owner=owner, token=token, operation=operation,
                         qualification=qualification, baseline=baseline, scope=identity, state='prepared',
                         prefix=prefix, registration=initial_slot)
            journal(None, value, fd)
            launch_name = 'launch-' + owner + '.json'
            launch_stamp = None
            def before_launch():
                nonlocal launch_stamp
                with os.scandir(scope) as entries:
                    if next(entries, None) is not None or resources.directory_id(scope) != identity:
                        raise ValueError('workspace changed before launch')
                live_scope = os.stat(path, follow_symlinks=False)
                if (read_state(fd) != value or not os.path.samestat(live_scope, os.fstat(scope))
                        or resources.registration(prefix, token) != initial_slot):
                    raise ValueError('resource admission changed')
                value['state'] = 'active'
                launch_stamp = journal(None, {'binding': resources.digest(value)}, fd, launch_name, exclusive=True)
                journal(None, value, fd)
            executor.before_launch = before_launch
            executor.child_env = dict(os.environ, HOMEBREW_TEMP=str(path))
            status, _ = executor.run(['brew', operation, '--cask', token])
            receipt_name = 'terminal-' + owner + '.json'
            if read_state(fd) != value:
                return UNKNOWN
            receipt = dict(binding=resources.digest(value), quiescent=True, status=status,
                           registration=resources.registration(prefix, token))
            receipt_stamp = None
            if value['state'] == 'active' and executor.collected and not executor.unquiescent:
                receipt_stamp = journal(None, receipt, fd, receipt_name, exclusive=True)
            if resource_decision(fd, lease.descriptor, value) not in FRESH_CASK:
                return UNKNOWN
            # The normal owner may retire only its own marker and empty workspace.
            # A crash leaves the v2 record and terminal receipt for fresh assessment.
            marker = marker_fd()
            try:
                if read_state(marker, 'external-tool-active.json') != dict(tool='homebrew', state='active', owner=owner):
                    return UNKNOWN
                if not os.path.samestat(os.fstat(scope), os.stat(name, dir_fd=fd, follow_symlinks=False)):
                    return UNKNOWN
                # rmdir also refuses new contents. Keep v2 blocking on any
                # failure before confirmed normal retirement.
                if value['state'] == 'active' and not (same_journal(fd, launch_name, launch_stamp) and same_journal(fd, receipt_name, receipt_stamp)):
                    return UNKNOWN
                if initial_metadata is None or resources.workspace_metadata(scope) != initial_metadata:
                    return UNKNOWN
                os.rmdir(name, dir_fd=fd)
                os.fsync(fd)
                completed = dict(lease.value, state='quiescent', quiescence_confirmed=True,
                                 outcome='success' if status == 0 else 'failure')
                journal(None, completed, fd)
                os.unlink('external-tool-active.json', dir_fd=marker)
                os.fsync(marker)
            finally:
                os.close(marker)
            if value['state'] == 'active':
                if same_journal(fd, receipt_name, receipt_stamp) and read_state(fd, receipt_name) == receipt:
                    os.unlink(receipt_name, dir_fd=fd)
                if same_journal(fd, launch_name, launch_stamp) and read_state(fd, launch_name) == {'binding': receipt['binding']}:
                    os.unlink(launch_name, dir_fd=fd)
            if status == 0 and read_state(fd) == completed:
                os.unlink('active.json', dir_fd=fd)
            os.fsync(fd)
            # Keep the actual exit in the private terminal receipt above.
            return supervised_status(executor, status)
        finally:
            os.close(scope)


def main():
    try:
        if len(sys.argv) == 3 and sys.argv[1] == '--formula':
            from homebrew_cask import NAME
            if not NAME.fullmatch(sys.argv[2]) or os.environ.get('MACSEED_APPLICATION_EXECUTION') != 'true':
                return DENIED
            if pending() or operation_unknown():
                return quarantine('formula', sys.argv[2])
            executor = ItemExecutor()
            signal.signal(signal.SIGTERM, executor.cancel)
            signal.signal(signal.SIGINT, executor.cancel)
            with WriteAhead('formula', sys.argv[2]) as lease:
                executor.inherited_fds = (lease.descriptor,)
                status, _ = executor.run(['brew', 'install', sys.argv[2]])
                if executor.unquiescent:
                    return quarantine('formula', sys.argv[2], executor.reason)
                return lease.finish(supervised_status(executor, status), True)
        if sys.argv[1:] == ['--inspect-cask-resources']:
            state, reason = inspect_lifecycle()
            print(json.dumps(dict(state=state, reason=reason)))
            return 0
        if sys.argv[1:] == ['--pending']:
            return 0 if pending() else 1
        from homebrew_cask import NAME
        operation, token, qualification, profile, *prefix = sys.argv[1:]
        if not NAME.fullmatch(token) or len(qualification) != 64 or any(c not in '0123456789abcdef' for c in qualification):
            return DENIED
        if profile == 'unprivileged' and len(prefix) == 1 and operation in ('install', 'reinstall'):
            return unprivileged_run(operation, token, qualification, prefix[0])
        if profile == 'authorized_native_lifecycle' and not prefix:
            return authorized_run(operation, token, qualification)
        return DENIED
    except (OSError, ValueError, subprocess.SubprocessError):
        return UNKNOWN if pending() else DENIED


if __name__ == '__main__':
    sys.exit(main())
