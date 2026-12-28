"""What the tests of root's scripts share: a sealed namespace that has this PC's /usr and nothing
else of it. Needs bwrap and a subuid range."""
import subprocess

NAMESPACE = ['unshare', '--user', '--map-root-user', '--map-auto', '--mount']
# Each test adds its own folders after these.
BOX = [*NAMESPACE, 'bwrap', '--unshare-net', '--unshare-pid', '--unshare-ipc', '--die-with-parent',
       '--ro-bind', '/usr', '/usr', '--symlink', 'usr/bin', '/bin', '--symlink', 'usr/lib', '/lib',
       '--symlink', 'usr/lib', '/lib64', '--proc', '/proc', '--dev', '/dev']


def available():
    try:
        return subprocess.run([*NAMESPACE, 'bwrap', '--ro-bind', '/', '/', 'true'], capture_output=True).returncode == 0
    except FileNotFoundError:
        return False


def write_stubs(folder, stubs):
    folder.mkdir(exist_ok=True)
    for name, body in stubs.items():
        (folder / name).write_text(f'#!/usr/bin/bash\n{body}\n')
        (folder / name).chmod(0o755)
