"""Check the Unix GUI singleton without issuing a lifecycle command."""
import os
import socket
import stat


def require_idle_endpoint(path):
    try:
        node = path.lstat()
    except FileNotFoundError:
        return
    parent = path.parent.lstat()
    if (not stat.S_ISDIR(parent.st_mode) or parent.st_mode & 0o077
            or parent.st_uid != os.geteuid() or node.st_uid != os.geteuid()
            or not stat.S_ISSOCK(node.st_mode)):
        raise RuntimeError("Unexpected GUI endpoint ownership or type")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as probe:
        probe.settimeout(1)
        try:
            probe.connect(str(path))
        except (FileNotFoundError, ConnectionRefusedError):
            # The app validates and reclaims its own stale socket when it starts.
            return
    raise RuntimeError("An existing GUI owns the lifecycle endpoint")
