"""Portable Git data destinations and descriptor-relative parent creation."""
import hashlib
import os
import re
import stat


def portable(path, kind):
    if not isinstance(path, str) or len(path.encode()) > 384:
        return False
    parts = path.split('/')
    if (len(parts) > 12 or any(not re.fullmatch(r'[\w. -]{1,96}', p) or p != p.strip()
                               or p in ('.', '..') or p.endswith('.') for p in parts)):
        return False
    lower = [p.casefold() for p in parts]
    # Only Git-owned namespaces may accept general filenames. Elsewhere require
    # a Git data filename and exclude application, startup and executable trees.
    if any(p in {'.git', '.ssh', '.gnupg', '.aws', 'library', 'hooks', 'bin', 'sbin',
                 '.local', '.config', '.gitconfig'} for p in lower[:-1]
           if p != '.config') or ('.config' in lower and lower[:2] != ['.config', 'git']):
        return False
    leaf = lower[-1]
    if leaf in {'config', '.gitconfig', 'head', 'credentials', '.git-credentials'} or leaf.endswith('.lock'):
        return False
    namespace = lower[:2] == ['.config', 'git'] or lower[0] in {'.gitconfig.d', '.gitconfigs'} or 'git' in lower[:-1]
    if kind == 'profile':
        return (leaf.startswith('.gitconfig-') or leaf.endswith('.gitconfig') or
                namespace and leaf not in {'attributes', 'ignore', 'gitignore', 'gitattributes'} and ('.' not in leaf or leaf.endswith(('.inc', '.conf', '.cfg'))))
    if kind == 'ignore':
        return re.fullmatch(r'\.?gitignore(?:[-_.][\w.-]+)?', leaf) or leaf.endswith(('.gitignore', '.ignore')) or namespace and re.fullmatch(r'(?:ignore|exclude)s?(?:[-_.][\w.-]+)?', leaf)
    if kind == 'attributes':
        return re.fullmatch(r'\.?gitattributes(?:[-_.][\w.-]+)?', leaf) or leaf.endswith('.gitattributes') or namespace and re.fullmatch(r'attributes?(?:[-_.][\w.-]+)?', leaf)
    return False


def destination(fs, home, path):
    parts = path.split('/')
    for n in range(len(parts), 0, -1):
        try:
            with fs.parent(home, '/'.join(parts[:n])) as (fd, leaf, check):
                if n != len(parts):
                    try:
                        os.stat(leaf, dir_fd=fd, follow_symlinks=False)
                    except FileNotFoundError:
                        return check(), tuple('/'.join(parts[:i]) for i in range(n, len(parts)))
                    raise ValueError('unsafe destination parent')
                return check(), ()
        except FileNotFoundError:
            continue
    raise ValueError('unavailable HOME')


def create_parent(fs, home, path, expected):
    with fs.parent(home, path) as (fd, leaf, check):
        if check() != expected:
            raise ValueError('target_changed')
        os.mkdir(leaf, 0o700, dir_fd=fd)
        obj = os.stat(leaf, dir_fd=fd, follow_symlinks=False)
        if not stat.S_ISDIR(obj.st_mode) or obj.st_uid != os.getuid() or stat.S_IMODE(obj.st_mode) != 0o700:
            raise ValueError('publication_uncertain')
        check()
        inode = fs.base.stamp(obj)[:6]
        if 'MACSEED_GIT_CREATED_DIRS' in os.environ:
            print(receipt(path, expected[0] + (inode,)))
        return inode


def receipt(path, chain):
    return hashlib.sha256(repr((path, chain)).encode()).hexdigest()


def prepared_parent(path, stamp, missing):
    # Reconstruct only directory transitions made by this invocation. The
    # actual publication continues to use the current held directory chain.
    receipts = set(os.environ.get('MACSEED_GIT_CREATED_DIRS','').split())
    chain, markers = stamp[0]
    parts = path.split('/')
    while len(chain)>1:
        directory = '/'.join(parts[:len(chain)-1])
        if receipt(directory,chain) not in receipts:
            break
        missing = (directory, *missing)
        chain = chain[:-1]
    return ((chain,markers),stamp[1]), missing
