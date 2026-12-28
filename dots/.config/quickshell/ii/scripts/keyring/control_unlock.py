#!/usr/bin/env python3
"""Unlock the login keyring of the running gnome-keyring-daemon, or give it
a new password.

Reads the password on stdin and sends it over the daemon's control socket,
the request pam_gnome_keyring makes at a password login. With "change", stdin
is the current password and the new one, a line each, the request it makes
when a password is changed. A missing login keyring is created with that
password. Exit status: 0 done, 1 wrong password, 2 the daemon could not do
it, 3 no daemon answered.
"""

import os
import socket
import struct
import sys

OP_UNLOCK = 1
OP_CHANGE = 2


def main():
    typed = sys.stdin.buffer.read()
    if sys.argv[1:] == ["change"]:
        operation, passwords = OP_CHANGE, typed.removesuffix(b"\n").split(b"\n")
        if len(passwords) != 2:
            return 2
    else:
        operation, passwords = OP_UNLOCK, [typed]
    if not all(passwords):
        return 1
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    control = os.environ.get("GNOME_KEYRING_CONTROL") or os.path.join(runtime, "keyring")
    # A credentials byte, then a request that starts with its own length:
    # the operation and each password as a length-prefixed string.
    body = struct.pack(">I", operation)
    for password in passwords:
        body += struct.pack(">I", len(password)) + password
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
