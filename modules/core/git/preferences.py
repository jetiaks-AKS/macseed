"""Git configuration relationships with closed command grammars and local provider evidence."""
import base64
import collections
import functools
import hashlib
import importlib.util
import json
import os
import platform
import plistlib
from pathlib import Path
import re
import shlex
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import unicodedata

spec = importlib.util.spec_from_file_location('git_profile_contract', Path(__file__).with_name('profiles.py'))
profiles = importlib.util.module_from_spec(spec)
spec.loader.exec_module(profiles)

KNOWN_ALIASES = {'st', 'co', 'br', 'ci', 'lg'}
ALIAS_COMMANDS = set('add blame branch checkout cherry-pick clean commit describe diff fetch grep log ls-files merge pull push rebase reflog remote reset restore rev-parse revert rm show stash status switch tag worktree'.split())
FLAGS = set('oneline graph decorate all branches remotes tags stat short branch show-current list verbose quiet amend no-edit fixup autosquash ff-only rebase no-rebase prune no-tags left-right cherry-pick name-only name-status cached staged color no-color patch interactive intent-to-add force-with-lease set-upstream no-patch first-parent reverse date-order topo-order abbrev-commit no-merges merged no-merged track detach orphan keep-index include-untracked show-stash ignore-space-change ignore-all-space porcelain parents boundary follow show-toplevel abbrev-ref verify hard soft mixed dry-run'.split())
EDITORS = {'vi': 'vi', 'vim': 'vim', 'nvim': 'nvim', 'nano': 'nano', 'emacs': 'emacs',
           'emacsclient -c': 'emacsclient', 'code --wait': 'code', 'subl -w': 'subl', 'mate -w': 'mate'}
TOOLS = {'vimdiff': 'vim', 'nvimdiff': 'nvim', 'opendiff': 'opendiff', 'meld': 'meld',
         'kdiff3': 'kdiff3', 'bc': 'bcompare', 'p4merge': 'p4merge', 'tkdiff': 'tkdiff'}
FORMULAE = {'gh':'gh', 'delta':'git-delta', 'nvim':'neovim', 'emacsclient':'emacs',
            'gpg':'gnupg', 'git-credential-osxkeychain':'git',
            'git-credential-manager':'git-credential-manager', 'git-credential-manager-core':'git-credential-manager-core'}
APP_TOOLS = {'code':'Visual Studio Code.app/Contents/Resources/app/bin/code',
             'subl':'Sublime Text.app/Contents/SharedSupport/bin/subl', 'mate':'TextMate.app/Contents/Resources/mate',
             'p4merge':'p4merge.app/Contents/MacOS/p4merge', 'bcomp':'Beyond Compare.app/Contents/MacOS/bcomp',
             'kdiff3':'kdiff3.app/Contents/MacOS/kdiff3', 'meld':'Meld.app/Contents/MacOS/Meld'}
GROUPS = {'macseed.sequenceEditor', 'macseed.pagers', 'macseed.diffTool', 'macseed.mergeTool',
          'macseed.signing', 'macseed.credentials'}
SIGN_KEYS = {'gpg.format', 'user.signingkey', 'commit.gpgsign', 'tag.gpgsign',
             'gpg.program', 'gpg.openpgp.program', 'gpg.ssh.program'}
CREDENTIAL = re.compile(r'credential(?:\.https://[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?(?::[0-9]{1,5})?)?\.helper')
ALIAS_ID = re.compile(r'macseed\.alias-[a-z0-9-]{1,42}-[0-9a-f]{24}')


def alias_id(key):
    name = key[6:-8] if key.endswith('.command') else key[6:]
    if not name or len(name.encode()) > 512 or any(unicodedata.category(c).startswith('C') for c in name) or profiles.global_ignore.EXCLUDED_CONTENT.search(name.encode()):
        raise ValueError('invalid alias name')
    slug = re.sub('[^a-z0-9]+', '-', name.lower()).strip('-')[:42] or 'alias'
    return 'macseed.alias-' + slug + '-' + hashlib.sha256(key.encode()).hexdigest()[:24]


def alias_value(value):
    if (not isinstance(value, str) or not re.match(r'[a-z]+(?:-|\s|$)', value)
            or len(value.encode()) > 2048 or any(ord(c) < 32 or ord(c) == 127 for c in value)
            or profiles.global_ignore.EXCLUDED_CONTENT.search(value.encode())):
        raise ValueError('invalid alias')
    words = shlex.split(value)
    if not words or words[0] not in ALIAS_COMMANDS or len(words) > 48:
        raise ValueError('unknown command')
    for word in words[1:]:
        if (words[0] == 'commit' and word in ('-m', '-am', '-ma') or
                words[0] == 'switch' and word in ('-c', '-C') or
                words[0] == 'cherry-pick' and word == '-x' or
                word in ('@{u}', '@{upstream}')):
            continue
        if word == '--' or re.fullmatch(r'-(?:[0-9]{1,4}|[abdfilnpqrsuvzAUBMD]{1,6})', word):
            continue
        if word.startswith('--') and '%G' not in word and (word[2:] in FLAGS or re.fullmatch(
                r'--(?:max-count=[0-9]{1,4}|color=(?:auto|always|never)|date=(?:short|iso|relative)|'
                r'(?:pretty|format)=[%A-Za-z0-9 .,():_/-]{1,160}|decorate=(?:short|full|auto)|'
                r'sort=-?(?:refname|committerdate)|abbrev=[0-9]{1,2})', word)):
            continue
        if word.startswith(('-', '/','~')) or not re.fullmatch(r'[\w .@^/+*:-]{1,160}', word) or ':' in word:
            raise ValueError('unsupported argument')
    return value


@functools.lru_cache(maxsize=1)
def subsection_alias_supported(git='git'):
    # Probe the configured Git's alias inventory using a constant inert entry.
    # No user configuration, repository or alias invocation participates.
    result = subprocess.run([git, '-c', 'alias.Macseed Probe.command=status', '--list-cmds=alias'],
                            cwd='/', env={'PATH': os.environ.get('PATH', os.defpath), 'HOME':'/dev/null',
                                          'GIT_CONFIG_NOSYSTEM':'1', 'GIT_CONFIG_GLOBAL':'/dev/null'},
                            capture_output=True, timeout=5)
    return result.returncode == 0 and b'Macseed Probe' in result.stdout.splitlines()


def group(key):
    if key.startswith('alias.'):
        tail = key[6:]
        if tail.endswith('.command') and tail[:-8] or re.fullmatch(r'[a-z][a-z0-9-]*', tail):
            try:
                return alias_id(key)
            except ValueError:
                return None
    if key == 'sequence.editor':
        return 'macseed.sequenceEditor'
    if key == 'core.pager' or key.startswith('pager.'):
        return 'macseed.pagers'
    if key in ('diff.tool', 'diff.guitool') or key.startswith('difftool.'):
        return 'macseed.diffTool'
    if key in ('merge.tool', 'merge.guitool') or key.startswith('mergetool.'):
        return 'macseed.mergeTool'
    if key in SIGN_KEYS or key.startswith('gpg.') or key == 'tag.forcesignannotated':
        return 'macseed.signing'
    if key.startswith('credential.'):
        return 'macseed.credentials'
    return None


class ProviderUnavailable(ValueError):
    pass


class XcodeMetadataOwnerMismatch(ProviderUnavailable):
    """The selected Xcode's Info.plist is not root-owned."""


@functools.lru_cache(maxsize=1)
def provider_files():
    spec = importlib.util.spec_from_file_location('git_provider_files', Path(__file__).resolve().parents[2] / 'shell/providers.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


CLT = Path('/Library/Developer/CommandLineTools')
APPLE_DEVELOPER_TOOLS = {'git-credential-osxkeychain': 'usr/libexec/git-core/git-credential-osxkeychain',
                         'opendiff': 'usr/bin/opendiff'}


def developer_tool_location(name, developer, reported):
    # Both inputs are canonical observations from system tools, independent of PATH.
    bundle = developer.parent.parent
    xcode = (bundle.parent == Path('/Applications') and bundle.suffix == '.app' and
             developer == bundle / 'Contents/Developer')
    if not xcode and not (developer == CLT and name == 'git-credential-osxkeychain'):
        raise ProviderUnavailable('unqualified developer directory')
    if reported != developer / APPLE_DEVELOPER_TOOLS[name]:
        raise ProviderUnavailable('unexpected developer tool')
    return reported


def apple_developer_tool(name, original, real, evidence):
    env = {'PATH': '/usr/bin:/bin', 'HOME': '/dev/null', 'LC_ALL': 'C'}
    def locate(command):
        raw = subprocess.check_output(command, cwd='/', env=env, stderr=subprocess.DEVNULL, timeout=5)
        path = Path(os.fsdecode(raw.rstrip(b'\n')))
        if not path.is_absolute():
            raise ProviderUnavailable('developer tool unavailable')
        return path

    try:
        # CLT also has an independent, fixed installation when Xcode is selected.
        if real == CLT / APPLE_DEVELOPER_TOOLS[name] and name == 'git-credential-osxkeychain':
            selected, reported = CLT, real
        else:
            selected = locate(['/usr/bin/xcode-select', '-p'])
            reported = (locate(['/usr/bin/git', '--exec-path']) / name if name == 'git-credential-osxkeychain'
                        else locate(['/usr/bin/xcrun', '--find', name]))
        developer = selected.resolve(strict=True)
        target = developer_tool_location(name, developer, reported.resolve(strict=True))
        if developer != CLT:
            info = developer.parent / 'Info.plist'
            st = info.lstat()
            if st.st_uid != 0:
                # The canonical runner records exception types without paths or values.
                raise XcodeMetadataOwnerMismatch('Xcode metadata is not root-owned')
            metadata = plistlib.loads(provider_files()._bytes(info, evidence, 262144))
            if (st.st_mode & 0o022 or not isinstance(metadata, dict) or
                    metadata.get('CFBundleIdentifier') != 'com.apple.dt.Xcode'):
                raise ProviderUnavailable('unqualified Xcode installation')
        shim = name == 'opendiff' and original == real == Path('/usr/bin/opendiff')
        if os.environ.get('DEVELOPER_DIR'):
            override = Path(os.environ['DEVELOPER_DIR']).resolve(strict=True)
            if override != developer and (developer == CLT or override != developer.parent.parent):
                raise ProviderUnavailable('redirected developer selection')
        if not shim:
            launchers = {target, selected / APPLE_DEVELOPER_TOOLS[name]}
            if developer != CLT:
                launchers.add(Path('/Applications/Xcode.app/Contents/Developer') / APPLE_DEVELOPER_TOOLS[name])
            if real != target or original not in launchers or original.parent.resolve(strict=True) != target.parent:
                raise ProviderUnavailable('unexpected developer launcher')
        for path in (target, *target.parents):
            st = path.lstat()
            if st.st_uid != 0 or st.st_mode & 0o002 or st.st_mode & 0o020 and not (path == Path('/Applications') and st.st_gid == 80):
                raise ProviderUnavailable('untrusted developer tool')
        files = provider_files()
        st = files._checked(target, evidence, executable=True)
        files._verify_code(target, st, ('-R', f'=anchor apple and identifier "com.apple.{name}"'))
    except ProviderUnavailable:
        raise
    except (OSError, subprocess.SubprocessError, plistlib.InvalidFileException, ValueError) as exc:
        raise ProviderUnavailable('developer tool unavailable') from exc


def trusted_program(name, spelling=None, *, credential=False):
    """Bind the effective executable to the platform, a named app or a matching installed formula."""
    search = os.environ.get('PATH', os.defpath)
    if name == 'bcompare' and ((spelling and Path(spelling).name == 'bcomp') or
                                (not spelling and shutil.which('bcomp', path=search))):
        name = 'bcomp'
    if credential:
        if os.environ.get('GIT_EXEC_PATH'):
            raise ProviderUnavailable('external Git executable path')
        result = subprocess.run(['git', '--exec-path'], env={'PATH':search,'HOME':'/dev/null'}, cwd='/',
                                capture_output=True, timeout=5, check=True)
        search = os.fsdecode(result.stdout.strip()) + ':' + search
    choice = spelling if spelling and '/' in spelling else shutil.which(name, path=search)
    if not choice or Path(choice).name != name or not os.path.isabs(choice):
        raise ProviderUnavailable('provider unavailable')
    original = Path(choice)
    real = original.resolve(strict=True)
    obj = real.stat()
    if not stat.S_ISREG(obj.st_mode) or not os.access(real, os.X_OK):
        raise ProviderUnavailable('provider unavailable')
    rel = str(real)
    apple = (str(original) in ('/usr/bin/' + name, '/bin/' + name) or
             any(rel.startswith(root) for root in ('/Applications/Xcode.app/Contents/Developer/',
                                                    '/Library/Developer/CommandLineTools/')))
    app = name in APP_TOOLS and rel == '/Applications/' + APP_TOOLS[name]
    packaged = name.startswith('git-credential-manager') and rel in (
        '/usr/local/share/gcm-core/' + name, '/usr/local/share/gcm/' + name)
    brew = False
    evidence = {}
    for prefix in ('/opt/homebrew', '/usr/local'):
        base = Path(prefix) / 'Cellar' / FORMULAE.get(name, name)
        if real.is_relative_to(base):
            rest = real.relative_to(base).parts
            if len(rest) >= 3:
                receipt = base / rest[0] / 'INSTALL_RECEIPT.json'
                data = json.loads(provider_files()._bytes(receipt, evidence, 262144))
                brew = (isinstance(data, dict) and isinstance(data.get('source'), dict) and
                        data['source'].get('tap') == 'homebrew/core' and data.get('arch') == platform.machine())
    developer_provider = name == 'opendiff' or (name == 'git-credential-osxkeychain' and not brew)
    if developer_provider:
        apple_developer_tool(name, original, real, evidence)
        apple = True
    if not (apple or app or packaged or brew):
        raise ProviderUnavailable('unqualified provider')
    # Inspect the resolved installation and the visible launcher directory.
    # A writable launcher could be replaced independently of its real target.
    for path in dict.fromkeys((real, *real.parents, *original.parents)):
        st = path.stat()
        if st.st_uid not in ((0, os.getuid()) if brew or app else (0,)) or st.st_mode & 0o002:
            raise ProviderUnavailable('untrusted provider location')
        if st.st_mode & 0o020 and not (st.st_gid == 80 and (brew or app or path == Path('/Applications'))):
            raise ProviderUnavailable('writable provider location')
    # A PATH shim or unrelated symlink to a valid installation is not an
    # authorized launcher. Bind both spelling and resolved package entry.
    allowed_launchers = {'/usr/bin/'+name, '/bin/'+name, '/usr/local/bin/'+name, '/opt/homebrew/bin/'+name}
    if brew and credential:
        for prefix in ('/opt/homebrew', '/usr/local'):
            allowed_launchers.add(prefix + '/opt/git/libexec/git-core/' + name)
    if (not developer_provider and str(original) not in allowed_launchers and str(original)!=rel and
            not str(original).startswith(('/Applications/Xcode.app/Contents/Developer/', '/Library/Developer/CommandLineTools/'))):
        raise ProviderUnavailable('untrusted launcher')
    if real.name!=name and not (str(original)=='/usr/bin/vi' and rel=='/usr/bin/vim'):
        raise ProviderUnavailable('unexpected executable')
    provider_files()._checked(real, evidence, executable=True)
    if original.resolve(strict=True) != real:
        raise ProviderUnavailable('changed launcher')
    return str(original), rel, profiles.digest(evidence)


def boolean(value):
    return value is None or value.lower() in ('true','false','yes','no','on','off','0','1','')


def provider_ref(value, name):
    if name == 'bcompare' and isinstance(value, str) and Path(value).name == 'bcomp':
        name = 'bcomp'
    if value == name:
        return
    if value not in (f'/usr/bin/{name}', f'/usr/local/bin/{name}', f'/opt/homebrew/bin/{name}',
                     '/Applications/' + APP_TOOLS.get(name, '\0')):
        raise ValueError('unknown executable spelling')


def helper(key, value):
    if not CREDENTIAL.fullmatch(key) or value is None:
        raise ValueError('unsupported credential context')
    if value == '':
        return None
    if value in ('osxkeychain', 'manager', 'manager-core'):
        return 'git-credential-' + value, None, True
    if value in ('/usr/local/share/gcm-core/git-credential-manager','/usr/local/share/gcm/git-credential-manager',
                 '/usr/local/bin/git-credential-manager','/opt/homebrew/bin/git-credential-manager'):
        return 'git-credential-manager',value,False
    if value.startswith('!') and key in ('credential.https://github.com.helper', 'credential.https://gist.github.com.helper'):
        match = re.fullmatch(r'!(gh|/opt/homebrew/bin/gh|/usr/local/bin/gh) auth git-credential', value)
        if match:
            return 'gh', match[1], False
    raise ValueError('unsupported credential helper')


def public_ssh(data):
    line = data.rstrip(b'\r\n')
    if b'\n' in line or b'\r' in line or b'\0' in line or profiles.global_ignore.EXCLUDED_CONTENT.search(line):
        raise ValueError('invalid public identity')
    fields = line.split()
    if len(fields) < 2 or fields[0] not in (b'ssh-ed25519', b'ssh-rsa', b'ecdsa-sha2-nistp256', b'ecdsa-sha2-nistp384', b'ecdsa-sha2-nistp521'):
        raise ValueError('invalid public identity')
    blob = base64.b64decode(fields[1], validate=True)
    offset = 0
    values = []
    while offset < len(blob):
        if len(blob)-offset < 4:
            raise ValueError('invalid public identity')
        n = struct.unpack_from('>I', blob, offset)[0]
        offset += 4
        if n == 0 or n > len(blob)-offset:
            raise ValueError('invalid public identity')
        values.append(blob[offset:offset+n])
        offset += n
    if not values or values[0] != fields[0]:
        raise ValueError('invalid public identity')
    if values[0] == b'ssh-ed25519':
        valid = len(values)==2 and len(values[1])==32
    elif values[0] == b'ssh-rsa':
        valid = len(values)==3 and len(values[1]) <= 8 and 256 <= len(values[2]) <= 2049
    else:
        valid = len(values)==3 and values[0] == b'ecdsa-sha2-' + values[1] and values[2].startswith(b'\x04') and len(values[2]) == {b'nistp256':65,b'nistp384':97,b'nistp521':133}.get(values[1])
    if not valid:
        raise ValueError('invalid public key fields')
    return hashlib.sha256(blob).hexdigest()


def public_file(home, directory, name, limit):
    fs = profiles.global_ignore.guards()
    with fs.base.home_directory(home) as (root, recheck):
        fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=root)
        try:
            st = os.fstat(fd)
            if st.st_uid != os.getuid() or st.st_mode & 0o022:
                raise ValueError('unsafe public reference directory')
            fs.base.acl_safe(fd)
            data = fs.base.read_file(name, fd, limit=limit)
            if not os.path.samestat(st, os.stat(directory, dir_fd=root, follow_symlinks=False)):
                raise ValueError('target_changed')
            recheck()
            return data
        finally:
            os.close(fd)


def keybox_has(raw, fingerprint):
    """Match both the public-key packet fingerprint and its KBX v1 index entry."""
    if len(raw)<32 or raw[4:6]!=b'\x01\x01' or raw[8:12]!=b'KBXf':
        raise ValueError('invalid public keybox')
    start = 0
    matches = 0
    while start < len(raw):
        size = int.from_bytes(raw[start:start+4],'big')
        if not 8 <= size <= len(raw)-start:
            raise ValueError('invalid keybox record')
        blob = raw[start:start+size]
        start += size
        if blob[4]!=2:
            continue
        if len(blob)<48 or blob[5]!=1 or blob[6:8]!=b'\0\0':
            raise ValueError('unsupported public record')
        offset,length,count,stride = struct.unpack_from('>IIHH',blob,8)
        if (not count or stride<28 or offset<20+count*stride or offset+length>size-20
                or hashlib.sha1(blob[:-20]).digest()!=blob[-20:]):
            raise ValueError('invalid keybox bounds')
        pos,end,index = offset,offset+length,0
        while pos<end:
            header = blob[pos]
            pos += 1
            if not header & 128 or pos>=end:
                raise ValueError('invalid packet')
            if header & 64:
                tag = header & 63
                first = blob[pos]
                pos += 1
                if first<192:
                    n = first
                elif first<224 and pos<end:
                    n = ((first-192)<<8)+blob[pos]+192
                    pos += 1
                elif first==255 and pos+4<=end:
                    n = int.from_bytes(blob[pos:pos+4],'big')
                    pos += 4
                else:
                    raise ValueError('partial key packet')
            else:
                tag = (header>>2) & 15
                width = 1 << (header & 3)
                if width>4 or pos+width>end:
                    raise ValueError('invalid packet length')
                n = int.from_bytes(blob[pos:pos+width],'big')
                pos += width
            if n>end-pos or tag in (5,7):
                raise ValueError('invalid public packet')
            if tag in (6,14):
                body = blob[pos:pos+n]
                if not 8<=n<=65535 or body[0]!=4 or index>=count or (index==0)!=(tag==6):
                    raise ValueError('unsupported public packet')
                actual = hashlib.sha1(b'\x99'+n.to_bytes(2,'big')+body).digest()
                if actual!=blob[20+index*stride:40+index*stride]:
                    raise ValueError('keybox index mismatch')
                matches += actual.hex().upper()==fingerprint
                index += 1
            pos += n
        if index != count:
            raise ValueError('incomplete keybox')
    return matches==1


def default_public_keybox(home):
    # GnuPG can select a different database through system configuration,
    # keyboxd, an alternate home or keyring/options directives.
    if os.environ.get('GNUPGHOME') not in (None, home + '/.gnupg'):
        raise ValueError('external key store')
    for prefix in ('/etc/gnupg', '/opt/homebrew/etc/gnupg', '/usr/local/etc/gnupg'):
        if any(os.path.lexists(Path(prefix) / name) for name in ('common.conf', 'gpg.conf')):
            raise ValueError('system keyring policy')
    directory = Path(home) / '.gnupg'
    if any(os.path.lexists(directory / name) for name in ('public-keys.d', 'pubring.gpg')):
        raise ValueError('competing public key store')
    for name in ('common.conf', 'gpg.conf'):
        try:
            raw = public_file(home, '.gnupg', name, 65536)
        except FileNotFoundError:
            continue
        for line in raw.splitlines():
            option = line.strip()
            if option and not option.startswith(b'#') and not re.fullmatch(
                    rb'with-fingerprint|keyid-format (?:none|short|long|0xshort|0xlong)', option):
                raise ValueError('unqualified keyring configuration')
    return public_file(home, '.gnupg', 'pubring.kbx', 4 * 1024 * 1024)


def signing_identity(rows, check_local):
    values = dict(rows)
    fmt = values.get('gpg.format','openpgp')
    key = values.get('user.signingkey','')
    enabled = any(k in values and (values[k] is None or values[k].lower() in ('true','yes','on','1')) for k in ('commit.gpgsign','tag.gpgsign'))
    if fmt not in ('ssh','openpgp') or (enabled or 'user.signingkey' in values) and not key:
        raise ValueError('unqualified signing identity')
    programs = []
    for k,v in rows:
        if k not in SIGN_KEYS or (k in ('commit.gpgsign','tag.gpgsign') and not boolean(v)):
            raise ValueError('unsupported signing directive')
        if k.endswith('.program'):
            expected = 'ssh-keygen' if k == 'gpg.ssh.program' else 'gpg'
            if (fmt=='ssh') != (expected=='ssh-keygen'):
                raise ValueError('inconsistent signing program')
            provider_ref(v, expected)
            programs.append((expected,v,False))
    if key or enabled or 'gpg.format' in values:
        programs.append(('ssh-keygen' if fmt=='ssh' else 'gpg', None, False))
    proof = ''
    if key and fmt=='ssh':
        if key.startswith('key::') and len(key.split())==2:
            proof = public_ssh(key[5:].encode())
        elif re.fullmatch(r'~/\.ssh/[\w.-]{1,120}\.pub',key):
            if check_local:
                proof = public_ssh(public_file(os.environ['HOME'], '.ssh', key[7:], 16384))
        else:
            raise ValueError('public SSH reference required')
    if key and fmt=='openpgp':
        if not re.fullmatch('[A-Fa-f0-9]{40}!?',key):
            raise ValueError('full OpenPGP fingerprint required')
        if check_local:
            raw = default_public_keybox(os.environ['HOME'])
            if not keybox_has(raw,key.rstrip('!').upper()):
                raise ValueError('unverified public fingerprint')
        proof = key.rstrip('!').upper()
    return programs, proof


def validate(key, rows, proof='', *, local=False, capture=False):
    if (not isinstance(rows,list) or not 1 <= len(rows) <= 64 or not isinstance(proof,str)
            or any(not isinstance(row,list) or len(row)!=2 or not isinstance(row[0],str)
                   or (row[1] is not None and not isinstance(row[1],str)) or group(row[0])!=key
                   for row in rows)):
        raise ValueError('invalid relationship')
    keys = [k for k,_ in rows]
    if key != 'macseed.credentials' and len(set(keys)) != len(keys):
        raise ValueError('duplicate directive')
    programs = []
    actual = ''
    if any(v is not None and (len(v.encode())>4096 or any(ord(c)<32 for c in v)) for _,v in rows):
        raise ValueError('invalid value')
    if ALIAS_ID.fullmatch(key):
        if len(rows)!=1 or rows[0][0] in {'alias.'+a for a in KNOWN_ALIASES}:
            raise ValueError('ambiguous alias')
        alias_value(rows[0][1])
        if (local or capture) and rows[0][0].endswith('.command') and not subsection_alias_supported():
            raise ValueError('subsection aliases unavailable')
    elif key == 'macseed.signing':
        programs, actual = signing_identity(rows, local or capture)
        if not (local or capture):
            signingkey = dict(rows).get('user.signingkey','')
            if signingkey:
                pattern = r'[0-9a-f]{64}' if dict(rows).get('gpg.format')=='ssh' else r'[0-9A-F]{40}'
                if not re.fullmatch(pattern,proof) or actual and actual!=proof:
                    raise ValueError('missing public identity evidence')
            elif proof:
                raise ValueError()
        elif not capture and actual != proof:
            raise ValueError('different public identity')
    elif key == 'macseed.credentials':
        if local and 'GCM_CREDENTIAL_STORE' in os.environ and any(v and 'manager' in v for _,v in rows):
            raise ValueError('external credential provider environment')
        for k,v in rows:
            if k.endswith('.usehttppath') and CREDENTIAL.fullmatch(k[:-len('usehttppath')] + 'helper'):
                if not boolean(v) or keys.count(k) != 1:
                    raise ValueError('unsupported credential path policy')
                continue
            if k=='credential.credentialstore':
                if v not in ('keychain','none') or keys.count(k)!=1 or not any(
                        x and x.endswith(('manager','manager-core')) for _,x in rows):
                    raise ValueError('unsupported credential store')
                continue
            ref = helper(k,v)
            if ref:
                programs.append(ref)
    elif key in ('macseed.diffTool','macseed.mergeTool'):
        kind = 'diff' if key=='macseed.diffTool' else 'merge'
        choices = {v for k,v in rows if k in (kind+'.tool',kind+'.guitool')}
        if not choices or choices - TOOLS.keys():
            raise ValueError('unsupported comparison tool')
        values = dict(rows)
        for k,v in rows:
            if k in (kind+'.tool',kind+'.guitool'):
                programs.append((TOOLS[v], values.get(kind+'tool.'+v+'.path'), False))
            elif (k in {kind + 'tool.prompt', 'difftool.trustexitcode', 'mergetool.keeptemporaries',
                        'mergetool.keepbackup', 'mergetool.writetotemp', 'mergetool.hideresolved'} or
                  kind == 'merge' and any(k == f'mergetool.{tool}.{setting}' for tool in choices
                                          for setting in ('trustexitcode', 'hideresolved'))):
                if not boolean(v):
                    raise ValueError()
            elif k.endswith('.path') and k[len(kind+'tool.'):-5] in choices:
                provider_ref(v,TOOLS[k[len(kind+'tool.'):-5]])
            else:
                raise ValueError('custom tool command or unbound override')
    elif key == 'macseed.sequenceEditor':
        if rows[0][1] not in EDITORS:
            raise ValueError('unknown editor')
        programs.append((EDITORS[rows[0][1]],None,False))
    elif key == 'macseed.pagers':
        for k,v in rows:
            if k!='core.pager' and not re.fullmatch(r'pager\.(?:log|diff|show|branch|tag|blame|reflog|status|grep|config)',k):
                raise ValueError('unknown pager context')
            if k.startswith('pager.') and boolean(v):
                continue
            if v == '':
                continue
            if v not in ('cat','less','less -FRX','less -R','more','delta'):
                raise ValueError('unknown pager')
            programs.append((v.split()[0],None,False))
    else:
        raise ValueError('unknown preference')
    if key != 'macseed.signing' and proof:
        raise ValueError('unexpected proof')
    evidence = tuple(trusted_program(*ref[:2], credential=ref[2]) for ref in dict.fromkeys(programs)) if local else ()
    return actual, evidence


def encode(rows, proof):
    return base64.b64encode(json.dumps([rows,proof],ensure_ascii=True,separators=(',',':')).encode())


def decode(key, record):
    if len(record)>65536:
        raise ValueError('oversized relationship')
    try:
        rows,proof = json.loads(base64.b64decode(record,validate=True))
        validate(key,rows,proof)
    except (RecursionError,KeyError,AttributeError,TypeError) as exc:
        raise ValueError('invalid preference') from exc
    if encode(rows,proof)!=record:
        raise ValueError('noncanonical relationship')
    return rows,proof


def physical(alias):
    return alias[6:-8] if alias.endswith('.command') else alias[6:]


def groups(rows):
    result = collections.defaultdict(list)
    for k,v in rows:
        item = group(k)
        if item:
            result[item].append([k,v])
    return result


def conflicting_alias(rows, selected):
    key = selected[0][0]
    for other, _ in rows:
        if other == key or not other.startswith('alias.'):
            continue
        if key.endswith('.command') and other.endswith('.command'):
            continue  # Subsections are case-sensitive and distinct here.
        if physical(other).casefold() == physical(key).casefold():
            return True
    return False


def competing_tool_fallback(key, rows, direct, system):
    """Git's difftool can inherit both tool choice and execution from mergetool."""
    if key not in ('macseed.diffTool', 'macseed.mergeTool'):
        return False
    existing = {k for k, _ in direct} | set(system)
    own = dict(rows)
    if key == 'macseed.diffTool':
        if any('diff.' + option not in own and 'merge.' + option in existing for option in ('tool', 'guitool')):
            return True
        for tool in (own.get('diff.tool'), own.get('diff.guitool')):
            if tool and (f'mergetool.{tool}.cmd' in existing or
                         f'difftool.{tool}.path' not in own and f'mergetool.{tool}.path' in existing):
                return True
    else:
        for option in ('tool', 'guitool'):
            tool = own.get('merge.' + option)
            if tool and 'diff.' + option not in existing and any(
                    f'difftool.{tool}.{field}' in existing for field in ('cmd', 'path')):
                return True
    return False


def competing_system(system, key, rows):
    reset = False
    if key == 'macseed.credentials':
        first = {}
        for name, value in rows:
            if name.endswith('.helper'):
                first.setdefault(name, value)
        reset = (rows[0] == ['credential.helper', ''] or
                 bool(first) and all(v == '' for v in first.values()) and all(k.endswith('.helper') for k, _ in rows))
    return any(k.startswith(('include.', 'includeif.')) or
               (group(k) == key and not (reset and k.endswith('.helper'))) for k in system)


def append_records(raw, previous, rows, *, limit=profiles.ROOT_LIMIT):
    extra = bytearray()
    for key, value in rows:
        section, rest = key.split('.', 1)
        if '.' in rest:
            subsection, variable = rest.rsplit('.', 1)
            header = section + ' ' + profiles.quoted(subsection)
        else:
            header, variable = section, rest
        setting = variable if value is None else variable + ' = ' + profiles.quoted(value)
        extra.extend(('[' + header + ']\n\t' + setting + '\n').encode())
    candidate = raw + b'\n' + extra
    if len(candidate) > limit or profiles.entries(candidate) != previous + [tuple(row) for row in rows]:
        raise ValueError('invalid insertion')
    return candidate


class Preferences:
    def __init__(self, *, scalar=False):
        home = self.home = os.environ['HOME']
        xdg = Path(os.environ.get('XDG_CONFIG_HOME') or home+'/.config')
        self.origins = ((xdg / 'git/config').relative_to(home).as_posix(), '.gitconfig')
        self.limit = 1024 * 1024 if scalar else profiles.ROOT_LIMIT
        if (not scalar and (xdg != Path(home)/'.config' or 'GIT_CONFIG_SYSTEM' in os.environ) or
                any(k in os.environ for k in ('GIT_CONFIG','GIT_CONFIG_GLOBAL','GIT_CONFIG_COUNT','GIT_CONFIG_PARAMETERS'))):
            raise ValueError('external configuration')
        self.fs = profiles.global_ignore.guards()

    def read(self):
        files = {}
        for path in self.origins:
            parent, missing = profiles.global_ignore.paths.destination(self.fs,self.home,path)
            raw = b''
            stamp = None
            if not missing:
                with self.fs.parent(self.home,path) as (fd,leaf,check):
                    try:
                        raw, info, attrs = self.fs.mutable_file(fd,leaf,limit=self.limit)
                        if set(attrs)-{b'com.apple.provenance'} or stat.S_IMODE(info.st_mode) not in (0o600,0o640,0o644):
                            raise ValueError('unsafe config')
                        stamp = self.fs.base.stamp(info)
                    except FileNotFoundError:
                        pass
                    check()
            files[path] = (raw, stamp, parent, profiles.entries(raw))
        if any(k.startswith(('include.','includeif.')) for f in files.values() for k,v in f[3]):
            profiles.Graph().observe([])
        return files

    def system(self):
        if os.environ.get('GIT_CONFIG_NOSYSTEM')=='1':
            return []
        rows = []
        for executable in sorted({profiles.GIT, shutil.which('git') or profiles.GIT}):
            run = subprocess.run([executable,'config','--system','--no-includes','--null','--name-only','--get-regexp',
                                  r'^(include\.|includeif\.|alias\.|gpg\.|credential\.|user\.signingkey|commit\.gpgsign|tag\.|merge\.|diff\.|difftool\.|mergetool\.|sequence\.|core\.pager|pager\.)'],
                                 cwd='/',env={'PATH':'/usr/bin:/bin','HOME':self.home},capture_output=True,timeout=5)
            if run.returncode not in (0,1) or len(run.stdout)>profiles.ROOT_LIMIT:
                raise ValueError('system configuration unavailable')
            rows.extend(k.decode() for k in run.stdout.split(b'\0') if k)
        return rows

    def assess(self,key,rows,proof,files,system, *, held_lock=False):
        direct = [row for f in files.values() for row in f[3]]
        if (competing_system(system, key, rows) or competing_tool_fallback(key, rows, direct, system) or
                ALIAS_ID.fullmatch(key) and conflicting_alias(direct+[(k,None) for k in system],rows)):
            raise ValueError('competing origin')
        origins = [path for path,f in files.items() if any(group(k)==key for k,v in f[3])]
        path = origins[0] if origins else next((p for p in reversed(files) if files[p][1]),'.gitconfig')
        found = groups(direct).get(key,[])
        actual, deps = validate(key,rows,proof,local=True)
        if len(origins)>1 or found and found!=rows:
            return 'different','-',path
        if not found:
            append_records(files[path][0], files[path][3], rows)
            with self.fs.parent(self.home,path) as (fd,leaf,check):
                if not held_lock:
                    try:
                        os.stat(leaf + '.lock', dir_fd=fd, follow_symlinks=False)
                    except FileNotFoundError:
                        pass
                    else:
                        raise ValueError('Git lock unavailable')
                self.fs.swap_supported(fd)
                if files[path][1]:
                    self.fs.publication_source(fd,leaf,limit=profiles.ROOT_LIMIT)
                if not os.access('.',os.W_OK|os.X_OK,dir_fd=fd):
                    raise ValueError('unwritable origin')
                check()
        evidence = profiles.digest((path,files[path][2],origins,found,deps,actual,system))
        return ('match' if found else 'create'),evidence,path

    def apply(self,key,rows,proof,expected):
        files = self.read()
        state,token,path = self.assess(key,rows,proof,files,self.system())
        if state!='create' or token!=expected:
            raise ValueError('stale preference')
        # A Git lock and the guarded exchange protect the chosen physical origin.
        with profiles.Graph.lock(self,path):
            before = self.read()
            if before!=files or self.assess(key,rows,proof,before,self.system(),held_lock=True) != (state,token,path):
                raise ValueError('target_changed')
            raw = files[path][0]
            candidate = append_records(raw, files[path][3], rows)
            def check(*_):
                current = self.read()
                if current!=before or self.assess(key,rows,proof,current,self.system(),held_lock=True)!=(state,token,path):
                    raise ValueError('target_changed')
            self.fs.publish_content(self.home,path,candidate,check,limit=profiles.ROOT_LIMIT)
            if self.assess(key,rows,proof,self.read(),self.system())[0]!='match':
                raise ValueError('publication_uncertain')


def scalar(engine, mode, origin, key, action, old, new):
    path = Path(origin).relative_to(engine.home).as_posix()
    name = key.lower()
    files = engine.read()
    found = [(p, v) for p, f in files.items() for k, v in f[3] if k == name]
    chosen = next((p for p in reversed(files) if files[p][1]), '.gitconfig')
    if action == 'restore':
        if found != [(path, old)] or name.startswith('alias.'):
            raise ValueError('target_changed')
    elif action != 'create' or found or path != chosen:
        raise ValueError('target_changed')
    if name.startswith('alias.') and conflicting_alias([row for f in files.values() for row in f[3]], [(name, new)]):
        raise ValueError('competing alias')
    raw, stamp, _, rows = files[path]
    with engine.fs.parent(engine.home, path) as (fd, leaf, recheck):
        if not os.access('.', os.W_OK | os.X_OK, dir_fd=fd):
            raise ValueError('unwritable origin')
        if stamp:
            engine.fs.publication_source(fd, leaf, limit=engine.limit)
        engine.fs.swap_supported(fd)
        try:
            os.stat(leaf+'.lock', dir_fd=fd, follow_symlinks=False)
        except FileNotFoundError:
            pass
        else:
            raise ValueError('Git lock unavailable')
        recheck()
    if action == 'restore':
        # Git adds a key when --replace-all finds no old value. Give it only a
        # private frozen copy in which the unique observed value was proved.
        with tempfile.TemporaryDirectory(prefix='macseed-git-scalar-') as tmp:
            copy = Path(tmp)/'config'
            copy.write_bytes(raw)
            if profiles.git(['config', '--file', str(copy), '--no-includes', '--replace-all', key, new]).returncode:
                raise ValueError('invalid replacement')
            candidate = copy.read_bytes()
        if profiles.entries(candidate) != [(k, new if k == name else v) for k,v in rows]:
            raise ValueError('invalid replacement')
    else:
        candidate = append_records(raw, rows, [(name, new)], limit=engine.limit)
    if len(candidate) > engine.limit:
        raise ValueError('config exceeds size limit')
    if mode == 'scalar-plan':
        return
    with profiles.Graph.lock(engine, path):
        def validate(*_):
            if engine.read() != files:
                raise ValueError('target_changed')
        validate()
        engine.fs.publish_content(engine.home, path, candidate, validate, limit=engine.limit,
                                  create_only=stamp is None, replace_original=raw if action == 'restore' else None)
        if engine.read()[path][0] != candidate:
            raise ValueError('publication_uncertain')


def main():
    mode, *args = sys.argv[1:]
    limit = 1024 * 1024 if mode == 'plan' else 262144
    raw = sys.stdin.buffer.read(limit + 1)
    if len(raw) > limit:
        raise ValueError('request too large')
    if mode=='alias':
        alias_value(raw.decode())
        return
    if mode=='validate':
        decode(args[0],raw)
        return
    if mode=='editor':
        print(profiles.digest(trusted_program(EDITORS[raw.decode()])))
        return
    engine = Preferences()
    files = engine.read()
    system = engine.system()
    if mode=='capture':
        direct = [row for f in files.values() for row in f[3]]
        output = []
        partial = any(k.startswith('alias.') and group(k) is None for k, _ in direct)
        for key,rows in groups(direct).items():
            if ALIAS_ID.fullmatch(key) and rows[0][0] in {'alias.'+a for a in KNOWN_ALIASES}:
                continue
            try:
                if ((ALIAS_ID.fullmatch(key) and conflicting_alias(direct+[(k,None) for k in system],rows))
                        or competing_tool_fallback(key, rows, direct, system)
                        or competing_system(system, key, rows)
                        or sum(any(group(k)==key for k,v in f[3]) for f in files.values())!=1):
                    raise ValueError()
                proof,_ = validate(key,rows,capture=True)
                encoded = encode(rows,proof)
                decode(key,encoded)
                output.append((key,encoded.decode()))
            except (ValueError,TypeError,FileNotFoundError,KeyError):
                partial = True
                continue
        if engine.read()!=files or system!=engine.system():
            raise ValueError('target_changed')
        for key,encoded in output:
            print(key,encoded,sep='\t')
        if partial:
            sys.exit(1)
    elif mode=='plan':
        for line in raw.splitlines():
            name,record = line.split(b'\t')
            key = name.decode()
            rows,proof = decode(key,record)
            try:
                state,token,_ = engine.assess(key,rows,proof,files,system)
            except (ProviderUnavailable,FileNotFoundError):
                state,token = 'unavailable','-'
            except ValueError:
                state,token = 'blocked','-'
            print(key,state,token)
        if engine.read()!=files:
            raise ValueError('target_changed')
    elif mode=='apply':
        key,expected = args
        engine.apply(key,*decode(key,raw),expected)
    else:
        raise ValueError()


if __name__ == '__main__':
    try:
        main()
    except (ValueError,TypeError,KeyError,RecursionError,FileNotFoundError) as exc:
        sys.exit(2 if str(exc) in ('target_changed', 'observation_failed') else 1)
    except (OSError,subprocess.SubprocessError):
        sys.exit(2)
