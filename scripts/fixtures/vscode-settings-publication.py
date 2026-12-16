"""Inject failures only in the disposable VS Code settings lifecycle fixture."""
import importlib.util
import os
from pathlib import Path
import sys

mode, calls, option, script, *args = sys.argv[1:]
assert option == '-B'
spec = importlib.util.spec_from_file_location('settings', script)
settings = importlib.util.module_from_spec(spec)
spec.loader.exec_module(settings)
mkdir, write, rename = os.mkdir, settings.fs.write_file, settings.fs.rename


def record(label):
    with open(calls, 'a') as stream:
        print(label, file=stream)


def directory(name, *args, **kwargs):
    record('mkdir')
    if mode == 'mkdir-fail' or (mode == 'mkdir-partial' and name != 'Library'):
        raise PermissionError()
    return mkdir(name, *args, **kwargs)


def stage(directory, name, data, *args, **kwargs):
    record('copy')
    if name == 'swap' and ((mode == 'backup-fail' and data == b'old settings\n') or
                           (mode == 'copy-fail' and data.startswith(b'// preserved comment'))):
        write(directory, name, b'partial')
        raise OSError()
    return write(directory, name, data, *args, **kwargs)


def exchange(a, source, b, destination, flag):
    record('publish')
    if mode == 'publish-fail':
        raise OSError()
    if destination == settings.NAME and mode == 'concurrent-save':
        with os.fdopen(os.open(destination, os.O_WRONLY | os.O_TRUNC, dir_fd=b), 'wb') as stream:
            stream.write(b'user edit')
    rename(a, source, b, destination, flag)
    if destination == settings.NAME:
        Path(calls + '.copied').touch()


os.mkdir, settings.fs.write_file, settings.fs.rename = directory, stage, exchange
try:
    sys.exit(settings.main(*args))
except (OSError, ValueError) as exc:
    print(settings.diagnostic(exc))
    sys.exit(2)
