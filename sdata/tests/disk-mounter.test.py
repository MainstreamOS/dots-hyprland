#!/usr/bin/env python3
"""disk-mounter gives a folder under /mnt to one drive or share only, and changes nothing when
another one is mounted there or has a startup entry for it.

Runs in a sandbox with an /etc of its own and plain files for drives. mount, mkfs, blkid and every
other tool that touches a drive is a stand-in, and nothing starts unless they are.
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import re
import shutil
import subprocess
import tempfile
import unittest

import qs_harness
from qs_harness import ROOT

BWRAP = shutil.which('bwrap', path='/usr/bin')
TOOLS = ['mount', 'umount', 'mountpoint', 'findmnt', 'findfs', 'blkid', 'lsblk', 'wipefs', 'mkfs.ext4', 'e2label',
         'fatlabel', 'ntfslabel', 'exfatlabel', 'xfs_admin', 'btrfs', 'cryptsetup', 'udevadm', 'mount.cifs',
         'mount.nfs', 'chown', 'sudo', 'pkexec', 'run0', 'systemctl', 'passwd', 'chpasswd', 'pacman']
TOOL = '''#!/usr/bin/python3
import json, sys
from pathlib import Path
name, args = Path(sys.argv[0]).name, sys.argv[1:]
place = Path("/var/lib/test/state")
state = json.loads(place.read_text())
drives, mounts = state["drives"], state["mounts"]
def by(tag):
    key, _, value = tag.partition("=")
    if not value: return key if Path(key).exists() else ""
    return next((d for d, has in drives.items() if has.get(key) == value and Path(d).exists()), "")
def done(text="", code=0):
    place.write_text(json.dumps(state))
    if text: print(text)
    sys.exit(code)
if name not in ("findmnt", "findfs", "blkid", "lsblk", "mountpoint", "udevadm"):
    with open("/var/lib/test/calls", "a") as f: f.write(" ".join([name, *args]) + "\\n")
if name == "blkid":
    found = by("UUID=" + args[1]) if args[0] == "-U" else drives.get(args[-1], {}).get(args[args.index("-s") + 1], "")
    done(found, 0 if found else 2)
if name == "findfs": done(by(args[0]), 0 if by(args[0]) else 1)
if name == "mountpoint": done(code=0 if args[-1] in [m[0] for m in mounts] else 1)
if name == "findmnt":
    if "-M" in args: found = [m[1] for m in mounts if m[0] == args[args.index("-M") + 1]]
    elif "-S" in args: found = [m[0] for m in mounts if by(args[args.index("-S") + 1]) == m[1]]
    else: found = []
    done("\\n".join(found), 0 if found else 1)
if name == "lsblk":
    done(drives.get(args[-1], {}).get("LABEL", "") if "LABEL" in args else "" if "MOUNTPOINT" in args else Path(args[-1]).name)
if name == "mount": mounts.append([args[-1], by(args[-2]) or args[-2]])
if name == "mkfs.ext4": drives[args[-1]] = {"TYPE": "ext4", "UUID": "fresh", "LABEL": args[2]}
if name == "cryptsetup" and args[0] == "open":
    sys.stdin.read()
    Path("/dev/mapper").mkdir(exist_ok=True)
    Path("/dev/mapper", args[-1]).touch()
    drives["/dev/mapper/" + args[-1]] = {"TYPE": "ext4", "UUID": "inside"}
done()
'''
GUARD = 'for t in ' + ' '.join(TOOLS) + '''; do [[ "$(command -v "$t")" == "/opt/stand-ins/$t" ]] || exit 99; done
grep -q "^# made up" /etc/fstab && [[ -f /opt/drives/a ]] || exit 99
mkdir /dev/mapper; [[ -z "$OPENED" ]] || : > /dev/mapper/luks-vault
exec "$@"
'''
A, B = '/opt/drives/a', '/opt/drives/b'
DRIVES = {
    A: {'TYPE': 'ext4', 'UUID': 'aaaa', 'LABEL': 'Linux Drive'},
    B: {'TYPE': 'ext4', 'UUID': 'bbbb'},
    '/opt/drives/blank': {},
    '/opt/drives/raid1': {'TYPE': 'btrfs', 'UUID': 'pool'},
    '/opt/drives/raid2': {'TYPE': 'btrfs', 'UUID': 'pool'},
    '/opt/drives/locked': {'TYPE': 'crypto_LUKS', 'UUID': 'vault'},
    '/opt/drives/windows': {'TYPE': 'ntfs', 'UUID': 'wwww', 'LABEL': 'Windows'},
}
AT = '/mnt/Linux_Drive'
MOUNT_B = ['mount-block', B, 'ext4', 'bbbb', AT, 'Linux Drive', 'fstab']
FORMAT = ['format-mount', '/opt/drives/blank', AT, 'Linux Drive', 'fstab']
SMB = ['mount-smb', 'nas', 'My Files', AT, 'Files', 'sam', 'fstab']
NFS = ['mount-nfs', 'nas', '/srv/files', AT, 'Files', 'fstab']
NTFS = ['mount-block', '/opt/drives/windows', 'ntfs', 'wwww', AT, 'Windows', 'fstab']
UNLOCK = ['unlock-mount', '/opt/drives/locked', AT, 'Linux Drive', 'fstab']


def row(source, folder=AT):
    return f'{source} {folder} ext4 defaults 0 2\n'


@unittest.skipUnless(BWRAP, 'bwrap is not installed')
class DiskMounterTests(unittest.TestCase):
    # What is asked for, the fstab rows and mounts already there, and whether it goes ahead.
    CASES = {
        'free': (MOUNT_B, '', [], True),
        'another drive mounted': (MOUNT_B, '', [[AT, A]], False),
        'another drive in fstab': (MOUNT_B, row('UUID=aaaa'), [], False),
        'a drive that is gone': (MOUNT_B, row('UUID=gone'), [], False),
        'a row with a slash at the end': (MOUNT_B, row('UUID=aaaa', AT + '/'), [], False),
        'a row that is off': (MOUNT_B, '#' + row('UUID=aaaa'), [], True),
        'another folder': (MOUNT_B, row('UUID=aaaa', AT + '_2'), [[AT + '_2', A]], True),
        'its own row': (MOUNT_B, row('UUID=bbbb'), [], True),
        'its own device': (MOUNT_B, row(B), [], True),
        'its own label': (['mount-block', A, 'ext4', 'aaaa', AT, 'Linux Drive', 'fstab'], row('LABEL=Linux\\040Drive'), [], True),
        'the same btrfs': (['mount-block', '/opt/drives/raid1', 'btrfs', 'pool', AT, '', 'fstab'], '',
                           [[AT, '/opt/drives/raid2']], True),
        'format, free': (FORMAT, '', [], True),
        'format, its own row': (FORMAT, row('/opt/drives/blank'), [], True),
        'format, another in fstab': (FORMAT, row('UUID=aaaa'), [], False),
        'format, another mounted': (FORMAT, '', [[AT, A]], False),
        'Windows share, free': (SMB, '', [], True),
        'Windows share, its own row': (SMB, row('//NAS/my\\040files'), [[AT, '//nas/My Files']], True),
        'Windows share, another in fstab': (SMB, row('//nas/Other'), [], False),
        'Windows share, a drive mounted': (SMB, '', [[AT, A]], False),
        'NFS, free': (NFS, '', [], True),
        'NFS, its own row': (NFS, row('nas:/srv/files/'), [], True),
        'NFS, another in fstab': (NFS, row('nas:/srv/Files'), [], False),
        'NTFS': (NTFS, '', [], True),
        'NTFS, no helper': (NTFS, '', [], True),
        'unlock, free': (UNLOCK, '', [], True),
        'unlock, its own row': (UNLOCK, row('UUID=inside'), [], True),
        'unlock, another in fstab': (UNLOCK, row('UUID=aaaa'), [], False),
        'unlock, open already': (UNLOCK, row('UUID=aaaa'), [], False),
    }

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='disk-mounter-')
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.base = Path(cls.tmp.name)
        script = (ROOT / 'sdata/polkit/disk-mounter').read_text()
        cls.script = cls.base / 'disk-mounter'
        script = script.replace('/usr/bin/mount.mainstream-ntfs', '/opt/stand-ins/mount.mainstream-ntfs')
        # The drives here are plain files.
        qs_harness.executable(cls.script, re.sub(r'(\[\[ (?:! )?|&& )-b ', r'\1-f ', script))
        assert ' -b ' not in cls.script.read_text()
        with ThreadPoolExecutor(8) as pool:
            cls.runs = dict(zip(cls.CASES, pool.map(cls.run_case, cls.CASES)))

    @classmethod
    def run_case(cls, name):
        command, rows, mounts, _ = cls.CASES[name]
        place = cls.base / re.sub(r'\W+', '-', name)
        for folder in ('etc', 'stand-ins', 'drives', 'state'):
            (place / folder).mkdir(parents=True)
        for tool in TOOLS:
            qs_harness.executable(place / 'stand-ins' / tool, TOOL)
        if 'no helper' not in name:
            qs_harness.executable(place / 'stand-ins/mount.mainstream-ntfs', TOOL)
        for drive in DRIVES:
            (place / 'drives' / Path(drive).name).touch()
        opened = 'open already' in name
        drives = DRIVES | ({'/dev/mapper/luks-vault': {'TYPE': 'ext4', 'UUID': 'inside'}} if opened else {})
        (place / 'state/state').write_text(json.dumps({'drives': drives, 'mounts': mounts}))
        (place / 'state/calls').touch()
        (place / 'etc/fstab').write_text('# made up\nUUID=root / btrfs rw 0 0\n' + rows)
        (place / 'etc/passwd').write_text('root:x:0:0::/root:/bin/bash\nsam:x:1000:1000::/home/sam:/bin/bash\n')
        (place / 'etc/group').write_text('root:x:0:\nsam:x:1000:\n')
        box = [BWRAP, '--unshare-user', '--unshare-net', '--uid', '0', '--gid', '0', '--die-with-parent',
               '--ro-bind', '/usr', '/usr', '--symlink', 'usr/lib', '/lib', '--symlink', 'usr/lib', '/lib64',
               '--symlink', 'usr/bin', '/bin', '--dev', '/dev', '--proc', '/proc', '--tmpfs', '/mnt', '--tmpfs', '/tmp',
               '--bind', str(place / 'etc'), '/etc', '--bind', str(place / 'state'), '/var/lib/test',
               '--ro-bind', str(place / 'stand-ins'), '/opt/stand-ins', '--ro-bind', str(place / 'drives'), '/opt/drives',
               '--ro-bind', str(cls.script), '/opt/disk-mounter', '--chdir', '/']
        env = {'PATH': '/opt/stand-ins:/usr/bin', 'PKEXEC_UID': '1000', 'LANG': 'C.UTF-8', 'OPENED': 'yes' if opened else ''}
        out = subprocess.run([*box, '/usr/bin/bash', '-c', GUARD, 'guard', '/opt/disk-mounter', *command],
                             input='a secret\n', env=env, capture_output=True, text=True, timeout=60)
        return out, (place / 'etc/fstab').read_text().splitlines(), (place / 'state/calls').read_text().splitlines(), \
            (place / 'etc/disk-mounter-credentials').exists()

    def test_ntfs_uses_the_helper(self):
        for name, kind in {'NTFS': 'mainstream-ntfs', 'NTFS, no helper': 'ntfs3'}.items():
            with self.subTest(name):
                _, fstab, calls, _ = self.runs[name]
                self.assertTrue(any(line.startswith(f'mount -t {kind} ') for line in calls), calls)
                self.assertEqual(fstab[-1].split()[:3], ['UUID=wwww', AT, kind])

    def test_one_drive_per_folder(self):
        for name, (command, rows, mounts, goes) in self.CASES.items():
            with self.subTest(name):
                out, fstab, calls, credentials = self.runs[name]
                before = ['# made up', 'UUID=root / btrfs rw 0 0', *rows.splitlines()]
                changes = [line for line in calls if not line.startswith('cryptsetup')]
                if goes:
                    self.assertEqual(out.returncode, 0, out.stderr)
                    self.assertTrue(any(line.startswith('mount ') for line in changes), calls)
                    self.assertGreater(len(fstab), 2)
                    self.assertEqual(credentials, command is SMB)
                else:
                    self.assertEqual(out.returncode, 22, out.stderr)
                    # The window shows the last line.
                    self.assertRegex(out.stderr.splitlines()[-1], f'is already using {AT}, so nothing was changed')
                    self.assertEqual((fstab, changes, credentials), (before, [], False))

    def test_the_first_drive_keeps_its_row(self):
        self.assertIn(row('UUID=aaaa', AT + '_2').strip(), self.runs['another folder'][1])

    def test_a_refused_drive_is_locked_again(self):
        self.assertIn('cryptsetup close luks-vault', self.runs['unlock, another in fstab'][2])
        self.assertEqual(self.runs['unlock, open already'][2], [])

    def test_the_secret_stays_out_of_arguments_and_messages(self):
        for name, (out, _, calls, _) in self.runs.items():
            self.assertNotIn('a secret', out.stdout + out.stderr + '\n'.join(calls), name)


if __name__ == '__main__':
    unittest.main()
