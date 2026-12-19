"""Private, per-invocation sink for logger.sh. No Protocol V1 output."""

import ctypes
import errno
import fcntl
import hashlib
import os
import re
import select
import signal
import stat
import sys
import time
import uuid
from contextlib import ExitStack

DIRECTORY = os.O_DIRECTORY | os.O_RDONLY | os.O_NOFOLLOW
CREATE = os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_RDWR
LIMIT = 8 * 1024 * 1024
LATEST = 'latest.log'
HEADER = b'Macseed technical log v1 '
MODES = {'bootstrap': 'Bootstrap', 'discover': 'Discovery', 'blueprint': 'Blueprint',
         'check': 'Check', 'preview': 'Preview', 'compare': 'Environment Comparison',
         'verification': 'Verification', 'unknown': 'Unknown'}
SOURCES = frozenset("""
    appstore blueprint bootstrap brew-casks brew-packages commands common comparison config
    defaults dock extensions finder folders git homebrew inventory keyboard launcher macos
    preflight records repositories-helpers repositories screenshots-observation screenshots
    selector settings ssh terminal trackpad verification vscode windows workspace zsh
""".split())

# Preserve approved static labels and bounded diagnostics. Never persist an arbitrary
# message, a quoted identifier, an observed setting, or the value following a plan.
SAFE = re.compile(
    r'|'.join([
        r'^$|={42}|-{42}|Applications|Workspace|Settings|Result',
        r'(?:\[MODULE\] START: | )(?:Summary|Preflight Checks|Global Verification|Environment Comparison|'
        r'Blueprint Validation|Homebrew|Git|SSH|Terminal|bs Launcher|Restore SSH Prerequisites|Workspace|'
        r'Homebrew Packages|Homebrew Casks|App Store|Git Configuration|VS Code Extensions|VS Code Settings|'
        r'Zsh Configuration|SSH Configuration|Workspace Folders|Workspace Repositories|macOS Settings|'
        r'VS Code|macOS|Zsh)(?: Discovery| Preview)?',
        r'\[MODULE\] (?:Changed: (?:Yes|No|true|false)|RESULT: (?:SUCCESS|WARNING|ERROR|UNKNOWN \([0-9]{1,3}\)))',
        r'\[BLUEPRINT\] (?:START|Generated configuration: Ready|Existing configuration: Valid|RESULT: (?:SAVED|CANCELLED))',
        r'(?:Modules (?:Processed|Inspected|Checked)|Warnings|Errors|Installed|Skipped) +: [0-9]{1,10}',
        r'Duration +: [0-9]{1,10}s',
        r'  (?:Homebrew packages|Homebrew casks|App Store|VS Code extensions|Folders|Git repositories) +[0-9]+ / [0-9]+ selected',
        r'  (?:Git Configuration|SSH Configuration|VS Code Settings|Shell / Zsh|Finder|Dock|Window Management|Keyboard|Trackpad|Screenshots) +(?:Enabled|Skipped)',
        r'  (?:Warnings|Errors) +[0-9]{1,10}',
        r'\[(?: OK |WARN|ERROR)\] (?:System check|Bootstrap|Discovery|Preview|Comparison) '
        r'(?:completed (?:successfully|with warnings|with errors)|observation (?:completed|incomplete))',
        r'\[INFO\] Verdict: (?:Verification incomplete|Selected requirements verified|No managed requirements|'
        r'Differences detected|Comparison incomplete|No differences detected|No comparable requirements)',
        r'\[INFO\] Resolved: [0-9]+; verified: [0-9]+; mismatch: [0-9]+; unverified: [0-9]+',
        r'\[INFO\] Matching: [0-9]+; missing: [0-9]+; differing: [0-9]+; unverified: [0-9]+',
        r'\[INFO\] Unsupported subset: [0-9]+; unresolved (?:selected )?references: [0-9]+',
        r'\[INFO\] Diagnostics: [0-9]+ warning\(s\), [0-9]+ error\(s\)',
        r'\[INFO\] VS Code CLI result: exit_code=[0-9]{1,3} reason=(?:network_reset|unknown|cancelled|'
        r'vscode_(?:install_deadline|process_observation_failed|quiescence_unconfirmed|lifecycle_state_failed|'
        r'lifecycle_pending|cli_delegation_unsupported|process_interrupted))',
        r'\[INFO\] Zsh (?:Function|alias) restoration: shell_(?:preflight_completion_install_unverified|'
        r'(?:preflight|staging|exchange|verification)_(?:observation_failed|target_changed|target_conflict|'
        r'publication_uncertain|metadata_copy_failed|metadata_copy_mismatch|unsupported_metadata|'
        r'document_identity_unavailable|verification_failed|script_consent_required))',
        r'\[INFO\] Clone failure: git_clone_(?:authentication_failed|host_key_failed|branch_unavailable|'
        r'remote_unavailable|deadline|no_progress|ssh_configuration_unavailable|admission_failed|failed|'
        r'worker_interrupted|observation_failed|quiescence_unconfirmed|state_failed)(?:; native exit [0-9]{1,3})?',
    ]))
PLAN = re.compile(
    r'\[\.\.\.\.\] Would (?:install Homebrew (?:formula|cask)(?: after setup)?|repair Homebrew cask|'
    r'install VS Code extension|set Git setting|update VS Code settings|create workspace folder|'
    r'switch repository branch|clone repository|change macOS setting|restart process|'
    r'(?:hide|show) (?:Desktop items|window screenshot shadow|floating screenshot thumbnail)|'
    r'restore the preceding Shell dependency|restore selected Shell state|'
    r'add (?:the selected Zsh declaration|a selected Zsh alias) to its qualified source|'
    r'create screenshots directory|add SSH configuration|restore SSH configuration|restore Zsh configuration|'
    r'offer to install Homebrew during Restore)(?=:|$)')
SETTINGS = re.compile(
    r'\((vscode_settings_(?:recovery_pending|target_changed|unsafe_backup_permissions|unsupported_metadata|'
    r'publication_uncertain|staging_target_changed|staging_metadata_copy_failed|staging_metadata_copy_mismatch|'
    r'staging_uncertain|exchange_uncertain|verification_uncertain|verification_target_changed))\)$')


def project(source, number, value):
    if SAFE.fullmatch(value):
        return value
    plan = PLAN.match(value)
    if plan:
        return plan.group() + (' [item omitted]' if plan.end() < len(value) else '')
    level = re.match(r'\[(?:INFO|WARN|ERROR| OK |\.\.\.\.)\]', value)
    code = SETTINGS.search(value) if source == 'settings' else None
    site = f'{source}.sh:{number}' if source in SOURCES and re.fullmatch('[0-9]{1,6}', number) else 'core'
    return '{} {} {}'.format(level.group() if level else '[INFO]', site,
                            code.group(1) if code else '[details omitted]')


def require(condition):
    if not condition:
        raise ValueError('unsafe or incomplete technical log')


def no_acl(fd):
    if sys.platform != 'darwin':
        return
    lib = ctypes.CDLL(None, use_errno=True)
    lib.acl_get_fd_np.argtypes = [ctypes.c_int, ctypes.c_int]
    lib.acl_get_fd_np.restype = ctypes.c_void_p
    ctypes.set_errno(0)
    acl = lib.acl_get_fd_np(fd, 0x100)  # ACL_TYPE_EXTENDED
    if not acl:
        require(ctypes.get_errno() == errno.ENOENT)
        return
    try:
        lib.acl_get_entry.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.POINTER(ctypes.c_void_p)]
        ctypes.set_errno(0)
        require(lib.acl_get_entry(acl, 0, ctypes.byref(ctypes.c_void_p())) == -1 and ctypes.get_errno() == errno.EINVAL)
    finally:
        lib.acl_free.argtypes = [ctypes.c_void_p]
        lib.acl_free(acl)


def attached(parent, name, fd):
    info = os.fstat(fd)
    require(os.path.samestat(info, os.stat(name, dir_fd=parent, follow_symlinks=False)))
    return info


def regular(parent, name, fd):
    info = attached(parent, name, fd)
    require(info.st_mode == stat.S_IFREG | 0o600 and info.st_uid == os.getuid() and info.st_nlink == 1)
    return info


def write_all(fd, data):
    while data:
        count = os.write(fd, data)
        require(count > 0)
        data = data[count:]


def hold(stack, fd):
    stack.callback(os.close, fd)
    return fd


def private_parent(stack, directory):
    # The system /var and /tmp are aliases on macOS. No operator symlink is followed.
    require('..' not in directory.split('/'))
    path = os.path.abspath(directory)
    if sys.platform == 'darwin' and path.startswith(('/var/', '/tmp/')):
        path = '/private' + path
    names = path.split('/')
    require(names[-1] == 'logs')
    parent = hold(stack, os.open('/', DIRECTORY))
    chain = []
    for name in names[1:-1]:
        fd = hold(stack, os.open(name, DIRECTORY, dir_fd=parent))
        info = attached(parent, name, fd)
        require(info.st_uid in (0, os.getuid()) and
                (not info.st_mode & 0o022 or (info.st_uid == 0 and info.st_mode & stat.S_ISVTX)))
        chain.append((parent, name, fd))
        parent = fd
    info = os.fstat(parent)
    require(info.st_uid == os.getuid() and not info.st_mode & 0o022)
    no_acl(parent)
    return parent, chain


def subdirectory(stack, parent, name, legacy=False):
    try:
        os.mkdir(name, 0o700, dir_fd=parent)
        os.fsync(parent)
    except FileExistsError:
        pass
    fd = hold(stack, os.open(name, DIRECTORY, dir_fd=parent))
    info = attached(parent, name, fd)
    require(info.st_uid == os.getuid() and not info.st_mode & 0o022 and
            (legacy or stat.S_IMODE(info.st_mode) == 0o700))
    no_acl(fd)
    return fd


def previous(stack, parent, history=None):
    try:
        info = os.stat(LATEST, dir_fd=parent, follow_symlinks=False)
    except FileNotFoundError:
        return None, False
    require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1 and info.st_uid == os.getuid()
            and not info.st_mode & 0o022)
    fd = hold(stack, os.open(LATEST, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent))
    require(os.path.samestat(info, attached(parent, LATEST, fd)))
    prefix = os.read(fd, 256)
    if history is None and re.match(rb'[0-9-]{10} [0-9:]{8} ={42}\n[0-9-]{10} [0-9:]{8}  Macseed ', prefix):
        return fd, True
    regular(parent, LATEST, fd)
    no_acl(fd)
    header = prefix.split(b'\n', 1)[0]
    require(header.startswith(HEADER) and info.st_size <= LIMIT)
    name = header[len(HEADER):].decode('ascii')
    require(re.fullmatch(r'[a-z]+-[0-9-]{10}_[0-9-]{8}-[0-9a-f]{32}\.log', name)
            and name.partition('-')[0] in MODES)
    if history is not None:
        # A marker alone never grants replacement authority. Require a complete,
        # inactive, separately retained history file with exactly these bytes.
        original = hold(stack, os.open(name, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=history))
        require(regular(history, name, original).st_size == info.st_size)
        no_acl(original)
        fcntl.flock(original, fcntl.LOCK_SH | fcntl.LOCK_NB)
        for offset in range(0, info.st_size, 65536):
            size = min(65536, info.st_size - offset)
            part = os.pread(fd, size, offset)
            require(len(part) == size and part == os.pread(original, size, offset))
        tail = os.pread(fd, 96, max(0, info.st_size - 96))
        require(re.search(rb'\n[0-9-]{10} [0-9:]{8} Status   : (Completed|Warning|Failed|Interrupted|Aborted)\n\Z', tail))
    return fd, False


def install(root, temp, replace):
    # Use Darwin's exclusive create or atomic exchange. An unexpected displaced
    # inode remains intact at the private temporary name for manual inspection.
    native = ctypes.CDLL(None, use_errno=True)
    rename = getattr(native, 'renameatx_np', None)
    require(rename is not None)
    rename.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
    # RENAME_SWAP or RENAME_EXCL with NOFOLLOW_ANY and RESOLVE_BENEATH.
    if rename(root, os.fsencode(temp), root, os.fsencode(LATEST), (2 if replace else 4) | 0x30):
        raise OSError(ctypes.get_errno(), 'technical log publication failed')


class History:
    def __init__(self, stack, directory, mode):
        self.parent, self.chain = private_parent(stack, directory)
        self.root = subdirectory(stack, self.parent, 'logs', legacy=True)
        self.chain.append((self.parent, 'logs', self.root))
        # Never chmod or replace a legacy object on first use after upgrade.
        with ExitStack() as check:
            fcntl.flock(self.root, fcntl.LOCK_SH)
            check.callback(fcntl.flock, self.root, fcntl.LOCK_UN)
            _, legacy = previous(check, self.root)
            try:
                info = os.stat('history', dir_fd=self.root, follow_symlinks=False)
            except FileNotFoundError:
                info = None
            if info:
                require(stat.S_ISDIR(info.st_mode) and info.st_uid == os.getuid() and not info.st_mode & 0o022)
            self.managed = bool(legacy or os.fstat(self.root).st_mode & 0o077 or (info and info.st_mode & 0o077))
        if self.managed:
            old = self.root
            self.root = subdirectory(stack, old, 'managed')
            self.chain.append((old, 'managed', self.root))
        self.history = subdirectory(stack, self.root, 'history')
        self.chain.append((self.root, 'history', self.history))
        self.invocation = uuid.uuid4().hex
        self.name = f'{mode}-{time.strftime("%Y-%m-%d_%H-%M-%S")}-{self.invocation}.log'
        self.fd = hold(stack, os.open(self.name, CREATE | os.O_APPEND, 0o600, dir_fd=self.history))
        fcntl.flock(self.fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        no_acl(self.fd)
        self.digest = hashlib.sha256()
        self.size = 0
        self.append(HEADER + self.name.encode() + b'\n')
        self.line('Mode     : ' + MODES[mode])
        version = os.getenv('LOGGER_VERSION', '')
        if re.fullmatch(r'[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}', version):
            self.line('Version  : ' + version)
        self.line('Verbose  : ' + ('Yes' if os.getenv('LOGGER_VERBOSE') == 'true' else 'No'))
        operation = os.getenv('MACSEED_APPLICATION_OPERATION_ID', '')
        if os.getenv('MACSEED_APPLICATION_EXECUTION') == 'true' and re.fullmatch(
                r'[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}', operation):
            self.line('Operation: ' + operation)
        os.fsync(self.fd)
        os.fsync(self.history)

    def check(self):
        for parent, name, fd in self.chain:
            info = attached(parent, name, fd)
            require(info.st_uid in (0, os.getuid()) and
                    (not info.st_mode & 0o022 or (info.st_uid == 0 and info.st_mode & stat.S_ISVTX)))
        for fd in (self.root, self.history):
            require(os.fstat(fd).st_mode == stat.S_IFDIR | 0o700)
        require(regular(self.history, self.name, self.fd).st_size == self.size)

    def append(self, data):
        require(self.size + len(data) <= LIMIT)
        self.check()
        write_all(self.fd, data)
        self.digest.update(data)
        self.size += len(data)

    def line(self, value):
        self.append((time.strftime('%Y-%m-%d %H:%M:%S ') + value + '\n').encode('ascii'))

    def publish(self):
        self.check()
        # Serialize only the final replacement. Never write through latest.log.
        fcntl.flock(self.root, fcntl.LOCK_EX)
        temp = '.' + self.invocation + '.partial'
        with ExitStack() as stack:
            old, _ = previous(stack, self.root, self.history)
            prior = os.fstat(old) if old is not None else None
            target = hold(stack, os.open(temp, CREATE, 0o600, dir_fd=self.root))
            no_acl(target)
            try:
                digest = hashlib.sha256()
                os.lseek(self.fd, 0, os.SEEK_SET)
                remaining = self.size
                while remaining:
                    data = os.read(self.fd, min(65536, remaining))
                    require(data)
                    remaining -= len(data)
                    digest.update(data)
                    regular(self.root, temp, target)
                    write_all(target, data)
                require(digest.digest() == self.digest.digest())
                os.fsync(target)
                self.check()
                require(regular(self.root, temp, target).st_size == self.size)
                if prior:
                    current = regular(self.root, LATEST, old)
                    require(current.st_ctime_ns == prior.st_ctime_ns and current.st_size == prior.st_size)
                install(self.root, temp, replace=prior is not None)
                regular(self.root, LATEST, target)
                if prior:
                    displaced = regular(self.root, temp, old)
                    require(displaced.st_size == prior.st_size and displaced.st_mtime_ns == prior.st_mtime_ns)
                    os.unlink(temp, dir_fd=self.root)
                os.fsync(self.root)
            finally:
                try:
                    regular(self.root, temp, target)
                except (FileNotFoundError, ValueError):
                    pass
                else:
                    os.unlink(temp, dir_fd=self.root)


def mark_failure():
    """Private operation-scoped availability only. Never open an arbitrary path."""
    path = os.getenv('MACSEED_OBSERVATION_REPORT', '')
    if os.getenv('MACSEED_APPLICATION_EXECUTION') != 'true' or not re.fullmatch(
            r'/private/tmp/macseed-observation-[a-zA-Z0-9_-]+/failures\.jsonl', path):
        return
    with ExitStack() as stack:
        root = hold(stack, os.open(os.path.dirname(path), DIRECTORY))
        info = os.fstat(root)
        require(info.st_uid == os.getuid() and stat.S_IMODE(info.st_mode) == 0o700)
        no_acl(root)
        report = hold(stack, os.open('failures.jsonl', os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=root))
        regular(root, 'failures.jsonl', report)
        os.close(os.open('failures.jsonl.logger-failed', CREATE, 0o600, dir_fd=root))


def serve():
    stage = 'initialization'
    try:
        # Keep only the two anonymous channels and /dev/null. In particular do
        # not delay EOF on private verification, report or mutation descriptors.
        for name in os.listdir('/dev/fd'):
            if name.isdigit() and int(name) > 2:
                try:
                    os.close(int(name))
                except OSError as exc:
                    if exc.errno != errno.EBADF:
                        raise
        os.umask(0o077)
        if sys.argv[1] == 'mark':
            mark_failure()
            return 0
        parent = os.getppid()
        require(parent != 1)
        for fd in (0, 1):
            info = os.fstat(fd)
            require(info.st_mode == stat.S_IFIFO | 0o600 and info.st_uid == os.getuid() and info.st_nlink == 0)
        # Bash owns handled interruption and sends the terminal status. Parent
        # disappearance never constitutes successful completion.
        signal.signal(signal.SIGINT, signal.SIG_IGN)
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        with ExitStack() as stack:
            store = History(stack, os.environ['LOGGER_DIRECTORY'], sys.argv[1])
            print(('managed/' if store.managed else '') + 'history/' + store.name, flush=True)
            frame = bytearray()
            while os.getppid() == parent:
                if not select.select([0], [], [], 0.25)[0]:
                    continue
                stage = 'write'
                frame.extend(os.read(0, 512))
                require(len(frame) <= 512)
                if not frame.endswith(b'\n'):
                    continue
                require(frame.count(b'\n') == 1)
                command, _, body = frame[:-1].decode('ascii', 'replace').partition(' ')
                frame.clear()
                if command == 'record':
                    source, number, value = body.split(' ', 2)
                    store.line(project(source, number, value))
                    print('ok', flush=True)
                    continue
                require(command == 'finish' and body in ('Completed', 'Warning', 'Failed', 'Interrupted', 'Aborted'))
                store.line('Status   : ' + body)
                stage = 'sync'
                os.fsync(store.fd)
                stage = 'latest'
                store.publish()
                stage = 'close'
                break
            else:
                raise ValueError('owner lost')
        print('closed', flush=True)
        return 0
    except (OSError, ValueError, KeyError, IndexError):
        print(stage, flush=True)
        return 1


if __name__ == '__main__':
    sys.exit(serve())
