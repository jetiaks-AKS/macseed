"""Private ordinary-Cask workspace and read-only disk-image reconciliation."""
import ctypes
import errno
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import stat
from xml.parsers.expat import ExpatError

from item_execution import kernel_read


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()


def inventory(scope):
    """Keep only digests of foreign topology. Never open an image or mount."""
    def read(command):
        result = kernel_read(command, timeout=10)
        result.check_returncode()
        try:
            data = plistlib.loads(result.stdout)
        except (plistlib.InvalidFileException, ExpatError, TypeError, RecursionError) as exc:
            raise ValueError('invalid resource inventory') from exc
        if not isinstance(data, dict):
            raise ValueError('invalid resource inventory')
        return data

    def rows(value):
        if not isinstance(value, list) or len(value) > 4096:
            raise ValueError('invalid resource inventory')
        return value

    def under_scope(mount):
        if not isinstance(mount, str) or mount and (not Path(mount).is_absolute() or '..' in Path(mount).parts):
            raise ValueError('invalid mount point')
        return bool(mount and (Path(mount) == scope or scope in Path(mount).parents))

    disk_list = read(['/usr/sbin/diskutil', 'list', '-plist'])
    disks = rows(disk_list['AllDisks'])
    if not disks or any(not isinstance(d, str) or not re.fullmatch(r'disk[0-9]+(?:s[0-9]+)*', d) for d in disks):
        raise ValueError('invalid disk inventory')
    topology = []
    owned = False
    # Some attachments are reported by DiskManagement instead of DiskImages.
    # Include stable attachment fields only. CapacityInUse changes during normal writes.
    def collect(entries, depth=0):
        nonlocal owned
        for disk in rows(entries):
            if depth > 3 or len(topology) >= 4096 or not isinstance(disk, dict):
                raise ValueError('invalid disk topology')
            device = disk.get('DeviceIdentifier') or disk.get('SnapshotBSD')
            if not isinstance(device, str) or device not in disks:
                raise ValueError('invalid disk device')
            mount = disk.get('MountPoint', disk.get('SnapshotMountPoint', ''))
            owned |= under_scope(mount)
            identities = [disk.get(field, '') for field in ('DiskUUID', 'VolumeUUID', 'SnapshotUUID')]
            if not all(isinstance(value, str) for value in identities):
                raise ValueError('invalid disk identity')
            topology.append((device, mount, *identities))
            for children in ('Partitions', 'APFSVolumes', 'MountedSnapshots', 'APFSPhysicalStores'):
                collect(disk.get(children, []), depth + 1)
    if not rows(disk_list['AllDisksAndPartitions']):
        raise ValueError('missing disk topology')
    collect(disk_list['AllDisksAndPartitions'])
    images = []
    for image in rows(read(['/usr/bin/hdiutil', 'info', '-plist'])['images']):
        path = image['image-path']
        entities = image['system-entities']
        if not isinstance(path, str) or not path or not isinstance(entities, list) or not entities:
            raise ValueError('invalid image inventory')
        if Path(path).is_absolute():
            owned |= under_scope(path)
        volumes = []
        for entity in rows(entities):
            device, mount = entity['dev-entry'], entity.get('mount-point', '')
            if not isinstance(device, str) or not re.fullmatch(r'/dev/disk[0-9]+(?:s[0-9]+)*', device):
                raise ValueError('invalid image entity')
            owned |= under_scope(mount)
            volumes.append((device, mount))
        images.append((path, sorted(volumes)))
    return digest([sorted(disks), sorted(topology), sorted(images)]), owned


def registration(prefix, token):
    """Observe only the admitted token's Caskroom slot. Never follow entries."""
    from homebrew import SUPPORTED_PREFIXES
    if prefix not in SUPPORTED_PREFIXES or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9+_.@-]*', token):
        raise ValueError('invalid cask coordinate')
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fd = os.open('/', flags)
    chain = []
    try:
        for component in (*Path(prefix).parts[1:], 'Caskroom', token):
            try:
                child = os.open(component, flags, dir_fd=fd)
            except FileNotFoundError:
                return digest([chain, 'absent'])
            os.close(fd)
            fd = child
            info = os.fstat(fd)
            chain.append([info.st_dev, info.st_ino, info.st_uid, info.st_mode])
        children = []
        with os.scandir(fd) as entries:
            for entry in entries:
                if len(children) >= 256:
                    raise ValueError('registration observation limit')
                info = entry.stat(follow_symlinks=False)
                children.append((entry.name, info.st_dev, info.st_ino, info.st_mode, info.st_ctime_ns))
        return digest([chain, sorted(children)])
    finally:
        os.close(fd)


def directory_id(fd):
    info = os.fstat(fd)
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700:
        raise PermissionError('foreign resource directory')
    return [info.st_dev, info.st_ino]


def workspace_metadata(fd):
    """Fingerprint only absent or OS-origin metadata on an ordinary workspace."""
    lib = ctypes.CDLL(None, use_errno=True)
    lib.flistxattr.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int]
    lib.flistxattr.restype = ctypes.c_ssize_t
    origin = b'com.apple.provenance'
    names = ctypes.create_string_buffer(len(origin) + 1)
    size = lib.flistxattr(fd, names, len(names), 0)
    if os.fstat(fd).st_flags or size < 0:
        return None
    stamp = b''
    if size:
        if names.raw[:size] != origin + b'\0':
            return None
        lib.fgetxattr.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_void_p, ctypes.c_size_t,
                                  ctypes.c_uint, ctypes.c_int]
        lib.fgetxattr.restype = ctypes.c_ssize_t
        value = ctypes.create_string_buffer(256)
        size = lib.fgetxattr(fd, origin, value, len(value), 0, 0)
        if size < 0:
            return None
        stamp = hashlib.sha256(value.raw[:size]).digest()
    lib.acl_get_fd_np.argtypes = [ctypes.c_int, ctypes.c_int]
    lib.acl_get_fd_np.restype = ctypes.c_void_p
    acl = lib.acl_get_fd_np(fd, 0x100)
    if not acl:
        return stamp if ctypes.get_errno() == errno.ENOENT else None
    try:
        lib.acl_get_entry.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.POINTER(ctypes.c_void_p)]
        entry = ctypes.c_void_p()
        ctypes.set_errno(0)
        if lib.acl_get_entry(acl, 0, ctypes.byref(entry)) == -1 and ctypes.get_errno() == errno.EINVAL:
            return stamp
        return None
    finally:
        lib.acl_free.argtypes = [ctypes.c_void_p]
        lib.acl_free(acl)


def open_scope(parent, owner):
    return os.open('cask-' + owner, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent)


def valid_record(record):
    from homebrew import SUPPORTED_PREFIXES
    fields = {'contract', 'kind', 'operation', 'owner', 'token', 'qualification',
              'scope', 'baseline', 'prefix', 'registration', 'state'}
    if set(record) != fields:
        return False
    return (type(record['contract']) is int and record['contract'] == 2 and record['kind'] == 'cask'
            and record['state'] in ('prepared', 'active') and record['operation'] in ('install', 'reinstall')
            and record['prefix'] in SUPPORTED_PREFIXES
            and isinstance(record['owner'], str) and re.fullmatch('[a-f0-9]{32}', record['owner'])
            and isinstance(record['token'], str) and re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9+_.@-]*', record['token'])
            and all(isinstance(record[k], str) and re.fullmatch('[a-f0-9]{64}', record[k])
                    for k in ('qualification', 'baseline', 'registration'))
            and isinstance(record['scope'], list) and len(record['scope']) == 2
            and all(type(n) is int and n >= 0 for n in record['scope']))


def assess(parent, lock, record, directory):
    """Caller holds the lifecycle lock. Terminal process evidence and current
    resources are independent. This function never publishes a disposition.
    """
    from homebrew_lifecycle import read_state
    if not valid_record(record):
        return 'unknown', 'invalid_resource_record'
    owner = record['owner']
    if os.pread(lock, 65, 0) != owner.encode():
        return 'foreign', 'lifecycle_owner_changed'
    try:
        scope = open_scope(parent, owner)
    except FileNotFoundError:
        return 'unknown', 'resource_directory_missing'
    try:
        if directory_id(scope) != record['scope']:
            return 'foreign', 'resource_directory_changed'
        current, mounted = inventory(directory / ('cask-' + owner))
        if mounted:
            return 'incomplete', 'workspace_image_attached'
        if current != record['baseline']:
            return 'unknown', 'unattributed_disk_change'
        with os.scandir(scope) as entries:
            if next(entries, None) is not None:
                return 'incomplete', 'workspace_content_retained'
        slot = registration(record['prefix'], record['token'])
        binding = digest(dict(record, state='active'))
        try:
            intent = read_state(parent, 'launch-' + owner + '.json')
        except FileNotFoundError:
            if record['state'] == 'prepared':
                try:
                    read_state(parent, 'terminal-' + owner + '.json')
                except FileNotFoundError:
                    if slot != record['registration']:
                        return 'foreign', 'registration_changed_before_launch'
                    return 'incomplete', 'launch_not_started'
                return 'unknown', 'launch_evidence_inconsistent'
            return 'unknown', 'launch_receipt_missing'
        if intent != {'binding': binding} or record['state'] != 'active':
            return 'unknown', 'launch_evidence_inconsistent'
        try:
            receipt = read_state(parent, 'terminal-' + owner + '.json')
        except FileNotFoundError:
            return 'unknown', 'process_quiescence_unconfirmed'
        if set(receipt) != {'binding', 'quiescent', 'status', 'registration'} or receipt['binding'] != digest(record):
            return 'foreign', 'terminal_receipt_mismatch'
        if (receipt['quiescent'] is not True or type(receipt['status']) is not int
                or not -127 <= receipt['status'] <= 255):
            return 'unknown', 'process_quiescence_unconfirmed'
        if slot != receipt['registration']:
            return 'foreign', 'registration_changed_after_collection'
        if receipt['status'] != 0:
            if slot != record['registration']:
                return 'incomplete', 'partial_cask_registration'
            return 'incomplete', 'native_failed_resources_released'
        return 'completed', 'owned_resources_released'
    finally:
        os.close(scope)
