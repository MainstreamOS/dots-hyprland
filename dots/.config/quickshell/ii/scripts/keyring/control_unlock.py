#!/usr/bin/env python3
"""Unlock the login keyring of the running gnome-keyring-daemon.

Reads the password on stdin and sends it over the daemon's control socket,
the request pam_gnome_keyring makes at a password login. A missing login
keyring is created with that password. Exit status: 0 unlocked, 1 wrong
password, 2 the daemon could not do it, 3 no daemon answered.
"""

import os
import socket
import struct
import sys

OP_UNLOCK = 1


def main():
    password = sys.stdin.buffer.read()
    if not password:
        return 1
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    control = os.environ.get("GNOME_KEYRING_CONTROL") or os.path.join(runtime, "keyring")
    # A credentials byte, then a request that starts with its own length:
    # the operation and the password as a length-prefixed string.
    body = struct.pack(">II", OP_UNLOCK, len(password)) + password
    request = b"\0" + struct.pack(">I", 4 + len(body)) + body
    reply = b""
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
            sock.settimeout(10)
            sock.connect(os.path.join(control, "control"))
            sock.sendall(request)
            while len(reply) < 8:
                chunk = sock.recv(8 - len(reply))
                if not chunk:
                    break
                reply += chunk
    except OSError:
        return 3
    if len(reply) != 8:
        return 2
    return struct.unpack(">II", reply)[1]


if __name__ == "__main__":
    sys.exit(main())
