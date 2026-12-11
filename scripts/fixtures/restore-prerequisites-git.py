#!/usr/bin/env python3
"""Git child for the disposable CLI Restore ordering tests."""
import os
from pathlib import Path
import shlex
import stat
import sys

# Derive paths from the installed executable, independently of child arguments.
root = Path(__file__).resolve().parents[1]
home = root / "home"
target = home / "Work/demo"
origin = root / "origin"
remote = "git@bundle-host:demo"
args = sys.argv[1:]


def event(name):
    with (root / "events").open("a") as stream:
        print(name, file=stream)


def reject():
    event("rejected_git")
    sys.exit(99)


def local_command():
    if args in (["--version"], ["check-ref-format", "--branch", "main"],
                ["config", "--no-includes", "--null", "--list"],
                ["config", "--global", "--no-includes", "--null", "--name-only", "--list", "--show-origin", "--show-scope"]):
        return True
    if args[:2] == ["-C", str(target)]:
        return args[2:] in (["rev-parse", "--is-inside-work-tree"], ["remote", "get-url", "origin"],
                            ["branch", "--show-current"], ["config", "--local", "--get", "remote.origin.url"])
    if args[:2] == ["config", "--file"] and len(args) > 3:
        if args[3:] in (["--no-includes", "--name-only", "--list"], ["--no-includes", "--null", "--list"],
                        ["--no-includes", "--null", "--list", "--show-origin", "--show-scope"]):
            return True
        path = Path(args[2]).resolve()
        if path in (home / ".gitconfig", home / ".config/git/config") and len(args) == 9:
            return (args[3:8] == ["--no-includes", "--null", "--show-origin", "--show-scope", "--get-regexp"]
                    and args[8].startswith("^(include") and args[8].endswith(")$"))
        return (path.is_relative_to(root) and path.name == "selected"
                and args[3:] == ["user.name", "Restored User"])
    return False


def clone_command():
    event("clone")
    settings = ("credential.helper=", "credential.interactive=false", "core.hooksPath=/dev/null",
                "core.fsmonitor=false", "core.attributesFile=/dev/null", "gc.auto=0", "maintenance.auto=false", "submodule.recurse=false",
                "protocol.allow=never", "protocol.https.allow=always", "protocol.ssh.allow=always",
                "protocol.file.allow=always")
    expected = [arg for setting in settings for arg in ("-c", setting)]
    expected += ["clone", "--progress", "--no-local", "--no-recurse-submodules", "--template=",
                 "--", remote, str(target)]
    if args != expected or os.environ.get("AUDIT_ALLOW_CLONE") != "1":
        reject()
    if any(key in os.environ for key in ("GIT_EXEC_PATH", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT",
                                         "GIT_PROXY_COMMAND", "GIT_TEMPLATE_DIR", "GIT_DIR", "GIT_WORK_TREE")):
        reject()
    options = ("BatchMode=yes", "StrictHostKeyChecking=yes", "CanonicalizeHostname=no", "AddKeysToAgent=no", "UpdateHostKeys=no",
               "CheckHostIP=no", "ControlMaster=no", "ControlPath=none", "ControlPersist=no",
               "ProxyCommand=none", "ProxyJump=none", "PermitLocalCommand=no", "ClearAllForwardings=yes",
               "ForwardAgent=no")
    ssh = shlex.split(os.environ.get("GIT_SSH_COMMAND", ""))
    if (len(ssh) < 3 or ssh[:2] != ["/usr/bin/ssh", "-F"]
            or ssh[3:] != [arg for option in options for arg in ("-o", option)]
            or os.environ.get("GIT_CONFIG_GLOBAL") != "/dev/null"
            or os.environ.get("GIT_CONFIG_SYSTEM") != "/dev/null"
            or os.environ.get("GIT_CONFIG_NOSYSTEM") != "1"
            or os.environ.get("GIT_TERMINAL_PROMPT") != "0"
            or os.environ.get("GIT_ATTR_NOSYSTEM") != "1" or os.environ.get("GIT_PAGER") != "cat"
            or os.environ.get("GIT_EDITOR") != "/usr/bin/false" or os.environ.get("GIT_SEQUENCE_EDITOR") != "/usr/bin/false"
            or os.environ.get("GIT_ASKPASS") != "/usr/bin/false"
            or os.environ.get("SSH_ASKPASS") != "/usr/bin/false"
            or os.environ.get("GIT_SSH_VARIANT") != "ssh"
            or os.environ.get("SSH_ASKPASS_REQUIRE") != "never"):
        reject()
    config = home / ".ssh/config"
    if os.environ["AUDIT_REQUIRE_CONFIG"] == "1":
        snapshot = Path(ssh[2])
        if (snapshot.name != "ssh_config" or snapshot.parent.parent != Path("/private/tmp")
                or not snapshot.parent.name.startswith("macseed-clone-")
                or snapshot.is_symlink() or stat.S_IMODE(snapshot.stat().st_mode) != 0o600
                or snapshot.read_bytes() != config.read_bytes()
                or [line.strip() for line in config.read_text().splitlines() if line.strip()]
                != ["Host bundle-host", "HostName example.invalid", "User git"]):
            reject()
    elif ssh[2] != "/dev/null" or config.exists():
        reject()
    if os.environ["AUDIT_REQUIRE_KEY"] == "1":
        for name in ("id_ed25519", "id_ed25519.pub"):
            saved = root / "source/.ssh" / name
            if (home / ".ssh" / name).read_bytes() != saved.read_bytes():
                reject()
    # Git records the original URL. The exact rewrite is process-local and
    # only file transport is enabled in the independently constructed env.
    return ["-c", f"url.{origin.as_uri()}.insteadOf={remote}", *args]


env = dict(HOME=str(home), PATH="/usr/bin:/bin", XDG_CONFIG_HOME=str(home / ".config"),
           GIT_CONFIG_NOSYSTEM="1", GIT_ALLOW_PROTOCOL="file", GIT_TERMINAL_PROMPT="0",
           GIT_SSH_COMMAND="/usr/bin/false", LC_ALL="C")
if "clone" in args:
    args = clone_command()
    env.update(GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_SYSTEM="/dev/null")
elif not local_command():
    reject()
os.execve("/usr/bin/git", ["git", *args], env)
