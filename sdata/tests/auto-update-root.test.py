#!/usr/bin/env python3
"""Runs the root side of automatic updates (auto-update-setup and auto-update) without
privileges, under a root of its own and with stand-ins as the only tools the scripts can
find there. Nothing here reaches sudo, pkexec, the system's sudo rules, logind or the update
helper; the one real question a script asks is "id -u", before it takes the test root."""
from pathlib import Path
import fcntl
import json
import os
import re
import shutil
import stat
import subprocess
import tempfile
import time
import unittest
import xml.etree.ElementTree as ET

from bash_lift import function

ROOT = Path(__file__).resolve().parents[2]
PKG = ROOT / 'sdata/dist-arch/mainstream-system'
ENTRY = PKG / 'auto-update'
SETUP = PKG / 'auto-update-setup'
USER_MANAGER = ROOT / 'sdata/polkit/user-manager'
BASH = '/usr/bin/bash'

START = '@@MAINSTREAM-AUTO-UPDATE-START'
INSTALLED_ENTRY = '/usr/lib/mainstream/auto-update'
FLAGS = ['--skip-system', '--skip-aur', '--skip-flatpak', '--skip-snap', '--skip-dotfiles', '--skip-extras',
         '--skip-firmware', '--skip-resolve', '--edge', '--auto-rebuild-quickshell']
STAND_IN_MARK = '# auto-update test stand-in'
# Never the real ones, whatever a script under test does.
MUST_BE_STAND_INS = ('getent', 'id', 'visudo', 'setpriv', 'sudo', 'loginctl', 'pgrep')
# Harmless on files under the test root, so the real ones are linked in.
REAL_TOOLS = ('rm', 'mv', 'chmod', 'mkdir', 'mktemp', 'touch', 'stat', 'flock', 'env', 'date', 'jq')

PASSWD = '''root:x:0:0::/root:/usr/bin/bash
alice:x:1000:1000:Alice:/home/alice:/usr/bin/bash
bob:x:1001:1001:Bob:/home/bob:/usr/bin/bash
carol:x:1002:1002:Carol:/home/carol:/usr/bin/bash
dave:x:1003:998:Dave:/home/dave:/usr/bin/bash
'''
# carol is in a group whose name only contains the word, and whose number only contains wheel's.
GROUP = '''root:x:0:
wheel:x:998:alice,bob
big wheel:x:19980:carol
users:x:984:alice,bob,carol,dave
'''

STAND_INS = {
    'getent': r'''
[[ -f $R/fixture/getent-fails ]] && exit 1
db=${1:-}; shift
[[ ${1:-} == -- ]] && shift
key=${1:-}
case $db in
    passwd)
        while IFS=: read -r name pw uid rest; do
            if [[ $key =~ ^[0-9]+$ ]]; then [[ $uid == "$key" ]] || continue; else [[ $name == "$key" ]] || continue; fi
            printf '%s:%s:%s:%s\n' "$name" "$pw" "$uid" "$rest"
            exit 0
        done <"$R/fixture/passwd"
        exit 2 ;;
    group)
        while IFS=: read -r name pw rest; do
            [[ $name == "$key" ]] || continue
            printf '%s:%s:%s\n' "$name" "$pw" "$rest"
            exit 0
        done <"$R/fixture/group"
        exit 2 ;;
esac
exit 97
''',
    'id': r'''
[[ $# == 3 && $1 == -G && $2 == -- ]] || exit 97
gids=()
while IFS=: read -r name pw uid gid rest; do
    [[ $name == "$3" ]] && gids+=("$gid")
done <"$R/fixture/passwd"
(( ${#gids[@]} )) || { echo "id: '$3': no such user" >&2; exit 1; }
while IFS=: read -r name pw gid members; do
    [[ ",$members," == *",$3,"* ]] && gids+=("$gid")
done <"$R/fixture/group"
echo "${gids[*]}"
''',
    # Writes down what sudo would have seen while the rule was being checked.
    'visudo': r'''
[[ $# == 2 && $1 == -cf ]] || exit 97
{
    printf 'path=%s\n' "$2"
    printf 'content=%s\n' "$(<"$2")"
    printf 'others='
    for f in "$R"/etc/sudoers.d/* "$R"/etc/sudoers.d/.[!.]*; do
        [[ -e $f && $f != "$2" ]] && printf '%s ' "${f##*/}"
    done
    printf '\n'
} >>"$R/log/visudo"
[[ -e $R/fixture/visudo-rejects ]] && { echo "visudo: syntax error" >&2; exit 1; }
[[ $(<"$2") =~ ^#[0-9]+\ ALL=\(root\)\ NOPASSWD:\ /usr/lib/mainstream/auto-update$ ]] || exit 1
echo "$2: parsed OK"
''',
    'setpriv': r'''
[[ ${1:-} =~ ^--reuid=([0-9]+)$ ]] || exit 97
uid=${BASH_REMATCH[1]}
[[ ${2:-} =~ ^--regid=([0-9]+)$ ]] || exit 97
gid=${BASH_REMATCH[1]}
[[ ${3:-} == --init-groups && ${4:-} == -- ]] || exit 97
shift 4
STAND_IN_UID=$uid STAND_IN_GID=$gid exec "$@"
''',
    # Lets the account through only as sudo would: its rule is in place, whole, and 0440.
    'sudo': r'''
[[ $# == 3 && $1 == -n && $2 == /usr/lib/mainstream/auto-update && $3 == --check ]] || exit 97
uid=${STAND_IN_UID:?}
rule=$R/etc/sudoers.d/zz-mainstream-auto-update-$uid
if [[ -e $R/fixture/sudo-asks || ! -f $rule || $(/usr/bin/stat -c %a -- "$rule") != 440
      || $(<"$rule") != "#$uid ALL=(root) NOPASSWD: /usr/lib/mainstream/auto-update" ]]; then
    echo "sudo: a password is required" >&2
    exit 1
fi
exec /usr/bin/env -i SUDO_UID="$uid" SUDO_GID="$STAND_IN_GID" SUDO_USER=someone LANG=C.UTF-8 \
    MAINSTREAM_AUTO_UPDATE_TEST_ROOT="$R" /usr/bin/bash -p "$ENTRY_SOURCE" --check
''',
    'loginctl': r'''
case "$*" in
    "show-user $2 -p Sessions") f=$R/fixture/logind/user-$2 ;;
    "show-session $2 -p User -p Active -p Remote -p Class") f=$R/fixture/logind/session-$2 ;;
    *) exit 97 ;;
esac
[[ -f $f ]] || { echo "Failed to get: not logged in" >&2; exit 1; }
printf '%s\n' "$(<"$f")"
''',
    'pgrep': r'''
[[ "$*" == "-x pacman" ]] || exit 97
[[ -e $R/fixture/pacman-running ]]
''',
}

# Every stand-in first writes down its arguments and the names in its environment, which
# /proc has as exec handed it over.
RECORDS = r'''
printf '%s\n' "NAME $*" >>"$R/log/calls"
{
    printf NAME
    while IFS= read -r -d '' pair; do printf ' %s' "${pair%%=*}"; done </proc/$$/environ
    echo
} >>"$R/log/env"
'''

# Reports exactly what it was started with.
HELPER = r'''
for arg in "$@"; do printf 'arg=%s\n' "$arg"; done
while IFS= read -r -d '' pair; do printf 'env=%s\n' "$pair"; done </proc/$$/environ
printf 'cwd=%s\n' "$PWD"
printf 'umask=%s\n' "$(umask)"
for n in {3..63}; do [[ -e /proc/$$/fd/$n ]] && printf 'fd=%s\n' "$n"; done
code=0
[[ -f $R/fixture/helper-exit ]] && code=$(<"$R/fixture/helper-exit")
exit "$code"
'''


def setUpModule():
    # As root the scripts take their real paths, by design.
    if os.geteuid() == 0:
        raise unittest.SkipTest('these tests must not run as root: the scripts would act on the real system')


class Machine:
    """A root for the scripts: accounts, logind's answers, the lock and state directories, and
    a bin directory that is the scripts' whole PATH."""

    def __init__(self, tmp):
        self.root = Path(tmp) / 'root'
        self.bin = self.root / 'bin'
        self.fixture = self.root / 'fixture'
        self.sudoers = self.root / 'etc/sudoers.d'
        self.state = self.root / 'var/lib/mainstream/auto-update'
        self.lock = self.root / 'run/lock/mainstream-update.lock'
        self.pacman_lock = self.root / 'var/lib/pacman/db.lck'
        self.helper = self.root / 'usr/local/bin/mainstream-update-helper'
        self.calls = self.root / 'log/calls'
        for d in (self.bin, self.fixture / 'logind', self.sudoers, self.state, self.lock.parent,
                  self.pacman_lock.parent, self.helper.parent, self.calls.parent):
            d.mkdir(parents=True)
        # alice's home is under the root, where auto-update looks for the schedule it adopts.
        self.home = self.root / 'home/alice'
        (self.home / '.config/illogical-impulse').mkdir(parents=True)
        self.boot(1)
        (self.fixture / 'passwd').write_text(PASSWD.replace('/home/alice', str(self.home)))
        (self.fixture / 'group').write_text(GROUP)
        for name, body in STAND_INS.items():
            self.write_tool(self.bin / name, RECORDS.replace('NAME', name) + body)
        for name in REAL_TOOLS:
            (self.bin / name).symlink_to(f'/usr/bin/{name}')
        self.write_tool(self.helper, HELPER)
        # Session 1 is alice at the screen; 2 is her service manager, which logind also calls active.
        self.session(1, 1000)
        self.session(2, 1000, klass='manager')
        self.logged_in(1000, 2, 1)

    def write_tool(self, path, body):
        path.write_text(f'#!{BASH}\n{STAND_IN_MARK}\nR={self.root}\nENTRY_SOURCE={ENTRY}\n{body}')
        path.chmod(0o755)

    def boot(self, n):
        """The computer's n-th boot, as the kernel names it."""
        f = self.root / 'proc/sys/kernel/random/boot_id'
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(f'0000000{n}-aaaa-4bbb-8ccc-dddddddddddd\n')

    def session(self, sid, uid, active='yes', remote='no', klass='user'):
        (self.fixture / f'logind/session-{sid}').write_text(
            f'Id={sid}\nUser={uid}\nName=x\nRemote={remote}\nClass={klass}\nActive={active}\nState=active\n')

    def logged_in(self, uid, *sids):
        (self.fixture / f'logind/user-{uid}').write_text('Sessions=' + ' '.join(map(str, sids)) + '\n')

    def rule(self, uid):
        return self.sudoers / f'zz-mainstream-auto-update-{uid}'

    def marker(self, uid):
        return self.state / str(uid)

    def stamp(self, uid):
        return self.state / f'{uid}.last'

    def grant(self, uid=1000, name='alice'):
        """The state auto-update-setup on leaves behind, with a slot whose notice hour has begun."""
        self.rule(uid).write_text(f'#{uid} ALL=(root) NOPASSWD: {INSTALLED_ENTRY}\n')
        self.rule(uid).chmod(0o440)
        self.marker(uid).write_text(name + '\n')
        self.slot_in(uid)

    def schedule_file(self, uid):
        return self.state / f'{uid}.schedule'

    def schedule(self, uid=1000, frequency='once', day=1, hhmm='03:00', set_ago=3 * 86400):
        """The schedule auto-update-setup writes, as if written `set_ago` seconds ago."""
        f = self.schedule_file(uid)
        f.write_text(f'frequency={frequency}\nday={day}\ntime={hhmm}\n')
        when = time.time() - set_ago
        os.utime(f, (when, when))

    def slot_in(self, uid=1000, seconds=3000, set_ago=3 * 86400):
        """A weekly slot `seconds` from now by the local clock (negative: ago)."""
        at = time.localtime(time.time() + seconds)
        self.schedule(uid, 'once', (at.tm_wday + 1) % 7, time.strftime('%H:%M', at), set_ago)

    def stamp_aged(self, uid, seconds):
        when = time.time() - seconds
        self.stamp(uid).touch()
        os.utime(self.stamp(uid), (when, when))

    def granted(self, uid):
        return [p.exists() or p.is_symlink() for p in (self.rule(uid), self.marker(uid), self.stamp(uid))]

    def called(self, tool=None):
        lines = self.calls.read_text().splitlines() if self.calls.exists() else []
        return [line for line in lines if tool is None or line.split(' ', 1)[0] == tool]

    def tool_environments(self):
        """The names each stand-in found in its environment, by tool."""
        seen = {}
        log = self.root / 'log/env'
        for line in log.read_text().splitlines() if log.exists() else []:
            tool, *names = line.split(' ')
            seen.setdefault(tool, set()).add(tuple(sorted(names)))
        return seen

    def check_stand_ins(self):
        """Refuses to run a script when one of the tools it must never really reach would resolve
        to anything but this fixture's stand-in."""
        for name in MUST_BE_STAND_INS:
            found = shutil.which(name, path=str(self.bin))
            if found != str(self.bin / name) or Path(found).is_symlink() \
                    or STAND_IN_MARK not in Path(found).read_text():
                raise RuntimeError(f'refusing to run: {name} does not resolve to the test stand-in ({found})')

    def run(self, script, *args, env=None, cwd=None, umask=0o022, check_stand_ins=True):
        if check_stand_ins:
            self.check_stand_ins()
        full = {'PATH': f'{self.bin}:/usr/bin', 'MAINSTREAM_AUTO_UPDATE_TEST_ROOT': str(self.root)}
        full.update(env or {})
        return subprocess.run([BASH, '-p', str(script), *args], capture_output=True, text=True, env=full,
                              cwd=cwd or str(self.root), timeout=60, preexec_fn=lambda: os.umask(umask))

    def entry(self, *args, uid='1000', env=None, **kw):
        base = {'SUDO_UID': uid, 'SUDO_USER': 'alice', 'SUDO_GID': '1000', 'LANG': 'en_US.UTF-8'}
        base.update(env or {})
        return self.run(ENTRY, *args, env=base, **kw)

    def setup(self, *args, uid='1000', env=None, **kw):
        base = {'PKEXEC_UID': uid}
        base.update(env or {})
        return self.run(SETUP, *args, env=base, **kw)

    def unlock_dirs(self):
        for d in (self.sudoers, self.state):
            if d.is_dir() and not d.is_symlink():
                d.chmod(0o755)


def own_stderr(out):
    """stderr without what bash itself says, before the script's first line, about a locale in
    its environment that is not installed."""
    return ''.join(line for line in out.stderr.splitlines(True)
                   if not line.startswith(f'{BASH}: warning: setlocale: '))


# What a caller could put in the environment to steer bash or a tool, with two names bash
# cannot hold as variables and so cannot unset.
HOSTILE = {
    'HOME': '/home/alice', 'USER': 'alice', 'LOGNAME': 'alice', 'SHELL': '/bin/zsh', 'TERM': 'xterm', 'DISPLAY': ':0',
    'XDG_RUNTIME_DIR': '/run/user/1000', 'FOO': 'bar', 'TZ': 'Mars/Phobos', 'LC_ALL': 'tr_TR.UTF-8', 'LANGUAGE': 'tr',
    'LC_COLLATE': 'en_US.UTF-8', 'GLOBIGNORE': '*', 'POSIXLY_CORRECT': '1', 'TMOUT': '1', 'EXECIGNORE': '*',
    'FUNCNEST': '1', 'BASH_COMPAT': '3.1', 'SHELLOPTS': 'xtrace:noglob', 'BASHOPTS': 'nullglob:extglob', 'IFS': 'x',
    'EUID': '0', 'UID': '0', 'EPOCHSECONDS': '1', 'BASH_FUNC_id%%': '() { echo 0; }', 'foo.bar': '1',
    'SYSTEMD_LOG_LEVEL': 'debug', 'GETCONF_DIR': '/x', 'LD_LIBRARY_PATH': '/x',
}


def helper_report(stdout):
    """What the stand-in helper printed, as (arguments, environment, the rest)."""
    args, env, rest = [], {}, {}
    for line in stdout.splitlines():
        key, _, value = line.partition('=')
        if key == 'arg':
            args.append(value)
        elif key == 'env':
            name, _, val = value.partition('=')
            assert name not in env, f'{name} is in the environment twice'
            env[name] = val
        elif key in ('cwd', 'umask', 'fd'):
            rest.setdefault(key, []).append(value)
    return args, env, rest


class MachineCase(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.m = Machine(self._tmp.name)

    def tearDown(self):
        self.m.unlock_dirs()
        self._tmp.cleanup()

    def assertRefused(self, out, code, started=None, tools_may_speak=False):
        """A refusal: the code, one reason on stderr (after what a failing tool said, where
        that is let through), the helper never started."""
        self.assertEqual(out.returncode, code, out.stderr)
        self.assertRegex(out.stderr, r'auto-update(-setup)?: [^\n]+\n\Z' if tools_may_speak
                         else r'\Aauto-update(-setup)?: [^\n]+\n\Z')
        self.assertNotIn('arg=', out.stdout)
        self.assertNotIn('env=', out.stdout)
        if started is not None:
            self.assertEqual(out.stdout, START + '\n' if started else '')


class EntryStartTests(MachineCase):
    def setUp(self):
        super().setUp()
        self.m.grant()

    def test_start_hands_the_helper_its_flags_and_a_built_environment(self):
        out = self.m.entry('--skip-aur', '--edge')
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(out.stderr, '')
        self.assertEqual(out.stdout.splitlines()[0], START)
        self.assertEqual(out.stdout.count(START), 1)
        args, env, rest = helper_report(out.stdout)
        self.assertEqual(args, ['--skip-aur', '--edge'])
        self.assertEqual(env, {
            'PATH': str(self.m.bin), 'HOME': '/root', 'USER': 'root', 'LOGNAME': 'root', 'SHELL': '/usr/bin/bash',
            'LANG': 'en_US.UTF-8', 'SUDO_USER': 'alice', 'SUDO_UID': '1000', 'SUDO_GID': '1000',
            'MAINSTREAM_AUTO_UPDATE': '1',
        })
        self.assertEqual(rest, {'cwd': ['/'], 'umask': ['0022']})

    def test_start_without_flags_is_a_full_update(self):
        out = self.m.entry()
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(helper_report(out.stdout)[0], [])

    def test_every_listed_flag_passes_alone_and_all_together(self):
        for flags in [[f] for f in FLAGS] + [FLAGS, FLAGS[::-1]]:
            with self.subTest(flags=flags):
                self.m.stamp(1000).unlink(missing_ok=True)
                out = self.m.entry(*flags)
                self.assertEqual(out.returncode, 0, out.stderr)
                self.assertEqual(helper_report(out.stdout)[0], flags)

    def test_the_flag_list_is_the_helpers_own(self):
        helper = (ROOT / 'sdata/update/mainstream-update-helper').read_text()
        for flag in FLAGS:
            self.assertRegex(helper, rf'(?m)^\s+{re.escape(flag)}\)', flag)
        self.assertIn(' '.join(FLAGS[:4]), ' '.join(ENTRY.read_text().split()))

    def test_anything_else_is_refused_before_a_start(self):
        for args in (['--'], ['--', '--edge'], ['--edge', '--'], ['word'], ['--edge', 'word'], ['--unknown'],
                     ['--edge', '--edge'], ['--skip-aur', '--edge', '--skip-aur'], ['--check', '--edge'],
                     ['--edge', '--check'], ['--check', '--check'], ['--off', '--off'], ['--off', 'x'], [''],
                     ['--edge', ''], ['--skip-system=1'], ['--EDGE'], [' --edge'], ['--edge '], ['-edge'],
                     ['--edge --skip-aur'], ['--edge\n--skip-aur'], ['--help'], ['--skip-*'], ['*']):
            with self.subTest(args=args):
                out = self.m.entry(*args)
                self.assertRefused(out, 64, started=True)
                self.assertEqual(self.m.granted(1000), [True, True, False])

    def test_the_helpers_exit_code_is_the_runs(self):
        for code in (3, 4, 100, 105, 106, 130):
            with self.subTest(code=code):
                self.m.stamp(1000).unlink(missing_ok=True)
                (self.m.fixture / 'helper-exit').write_text(str(code))
                self.assertEqual(self.m.entry().returncode, code)

    def test_a_start_is_stamped_and_the_next_one_refused(self):
        before = time.time()
        self.assertEqual(self.m.entry().returncode, 0)
        stamp = self.m.stamp(1000)
        self.assertGreaterEqual(stamp.stat().st_mtime, before - 2)
        self.assertEqual(stat.S_IMODE(stamp.stat().st_mode), 0o644)
        self.assertRefused(self.m.entry(), 75, started=True)
        self.assertRefused(self.m.entry('--check'), 75, started=False)

    def test_stamp_ages(self):
        for age, code in ((60, 75), (1790, 75), (1810, 0), (86400, 0), (-3600, 0), (-10 * 365 * 86400, 0)):
            with self.subTest(age=age):
                self.m.stamp_aged(1000, age)
                was = self.m.stamp(1000).stat().st_mtime
                check = self.m.entry('--check')
                self.assertEqual(check.returncode, code, check.stderr)
                self.assertEqual(self.m.stamp(1000).stat().st_mtime, was)
                out = self.m.entry()
                self.assertEqual(out.returncode, code, out.stderr)
                if code == 0:
                    # A stamp from the future is brought back to now as well.
                    self.assertLess(abs(self.m.stamp(1000).stat().st_mtime - time.time()), 30)
                else:
                    self.assertEqual(self.m.stamp(1000).stat().st_mtime, was)

    def test_a_start_that_cannot_be_stamped_is_not_made(self):
        self.m.state.chmod(0o555)
        self.assertEqual(self.m.entry('--check').returncode, 0)
        self.assertRefused(self.m.entry(), 5, started=True)

    def test_the_helper_gets_the_database_name_not_the_callers(self):
        out = self.m.entry(env={'SUDO_USER': 'root', 'SUDO_GID': '0', 'USER': 'root', 'LOGNAME': 'root'})
        env = helper_report(out.stdout)[1]
        self.assertEqual((env['SUDO_USER'], env['SUDO_UID'], env['SUDO_GID']), ('alice', '1000', '1000'))

    def test_only_a_plain_locale_name_is_passed_on(self):
        for lang, want in (('de_DE.UTF-8', 'de_DE.UTF-8'), ('sr_RS@latin', 'sr_RS@latin'), ('C', 'C'),
                           ('', 'C.UTF-8'), ('en_US.UTF-8 FOO=1', 'C.UTF-8'), ('../../etc', 'C.UTF-8'),
                           ('en_US.UTF-8\nLD_PRELOAD=/x', 'C.UTF-8'), ('$(id)', 'C.UTF-8'), ('a;b', 'C.UTF-8')):
            with self.subTest(lang=lang):
                self.m.stamp(1000).unlink(missing_ok=True)
                out = self.m.entry(env={'LANG': lang})
                self.assertEqual(out.returncode, 0, out.stderr)
                self.assertEqual(helper_report(out.stdout)[1]['LANG'], want)

    def test_without_a_locale_the_helper_gets_a_utf8_one(self):
        self.m.check_stand_ins()
        env = {'SUDO_UID': '1000', 'MAINSTREAM_AUTO_UPDATE_TEST_ROOT': str(self.m.root)}
        out = subprocess.run([BASH, '-p', str(ENTRY)], capture_output=True, text=True, env=env, timeout=60)
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(helper_report(out.stdout)[1]['LANG'], 'C.UTF-8')

    def test_nothing_of_the_callers_environment_gets_through(self):
        evil = Path(self._tmp.name) / 'evil'
        evil.mkdir()
        for name in ('id', 'getent', 'rm', 'env', 'stat', 'touch', 'flock', 'loginctl', 'pgrep', 'bash',
                     'mainstream-update-helper'):
            (evil / name).write_text(f'#!{BASH}\necho "$0" >>{evil}/ran\n')
            (evil / name).chmod(0o755)
        hostile = dict(HOSTILE, **{
            'PATH': f'{evil}:/usr/bin', 'BASH_ENV': str(evil / 'id'), 'ENV': str(evil / 'id'), 'CDPATH': str(evil),
            'TMPDIR': str(evil), 'PS4': f'$(echo ps4 >>{evil}/ran)',
            'BASH_FUNC_getent%%': f'() {{ echo func >>{evil}/ran; }}',
            # Names the script uses for its own variables.
            'uid': '0', 'gid': '0', 'login': 'root', 'ROOT': str(evil), 'RULE': '/x', 'MARKER': '/x', 'STAMP': '/x',
            'HELPER': str(evil / 'mainstream-update-helper'), 'STATE_DIR': '/x', 'UPDATE_LOCK': '/x',
            'PACMAN_LOCK': '/x', 'mode': 'check', 'lang': 'x', 'caller_lang': 'x', 'test_root': str(evil),
            'FLAGS': '--evil', 'START_GAP_SECS': '0', 'v': 'x',
            'SCHEDULE': '/x', 'frequency': 'once', 'day': '9', 'time': '99:99', 'set_at': '0', 'now': '0',
            'today': 'x', 'noon': '0', 'home': str(evil), 'BOOT_ID': '/x', 'retry': '1', 'start': 'x',
        })
        for args in ([], ['--check']):
            with self.subTest(args=args):
                self.m.stamp(1000).unlink(missing_ok=True)
                out = self.m.entry(*args, env=hostile, cwd=str(evil), umask=0o000)
                self.assertEqual(out.returncode, 0, out.stderr)
                self.assertEqual(own_stderr(out), '')
                self.assertEqual(sorted(p.name for p in evil.iterdir()), sorted(
                    ['id', 'getent', 'rm', 'env', 'stat', 'touch', 'flock', 'loginctl', 'pgrep', 'bash',
                     'mainstream-update-helper']), 'nothing of the caller\'s ran, and nothing was written beside it')
                if not args:
                    args_seen, env, rest = helper_report(out.stdout)
                    self.assertEqual(args_seen, [])
                    self.assertEqual(sorted(env), ['HOME', 'LANG', 'LOGNAME', 'MAINSTREAM_AUTO_UPDATE', 'PATH', 'SHELL',
                                                   'SUDO_GID', 'SUDO_UID', 'SUDO_USER', 'USER'])
                    self.assertEqual(env['PATH'], str(self.m.bin))
                    self.assertEqual(rest, {'cwd': ['/'], 'umask': ['0022']})
                    self.assertEqual(stat.S_IMODE(self.m.stamp(1000).stat().st_mode), 0o644)
        out = self.m.entry('--skip-aur', '--skip-aur', env=hostile)
        self.assertEqual((out.returncode, out.stdout), (64, START + '\n'))
        self.assertRegex(own_stderr(out), r'\Aauto-update: [^\n]+\n\Z')
        seen = self.m.tool_environments()
        self.assertEqual(set(seen), {'getent', 'id', 'loginctl'}, 'pgrep is not asked without a database lock')
        for tool, environments in seen.items():
            self.assertEqual(environments, {('LC_ALL', 'PATH')}, tool)


class EntryCheckTests(MachineCase):
    def setUp(self):
        super().setUp()
        self.m.grant()

    def snapshot(self):
        return sorted((str(p.relative_to(self.m.root)), p.lstat().st_mtime_ns, p.lstat().st_mode)
                      for top in ('etc', 'var', 'run', 'usr') for p in (self.m.root / top).rglob('*'))

    def test_check_passes_and_changes_nothing(self):
        before = self.snapshot()
        out = self.m.entry('--check')
        self.assertEqual((out.returncode, out.stdout, out.stderr), (0, '', ''))
        self.assertEqual(self.snapshot(), before)
        self.assertEqual(self.m.called('loginctl'), [
            'loginctl show-user 1000 -p Sessions',
            'loginctl show-session 2 -p User -p Active -p Remote -p Class',
            'loginctl show-session 1 -p User -p Active -p Remote -p Class',
        ])

    def test_every_refusal_of_a_check_changes_nothing_but_the_grant_it_removes(self):
        self.m.helper.unlink()
        before = self.snapshot()
        self.assertRefused(self.m.entry('--check'), 78, started=False)
        self.m.stamp_aged(1000, 5)
        self.m.lock.write_text('')
        before = self.snapshot()
        with open(self.m.lock) as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            self.assertRefused(self.m.entry('--check'), 3, started=False)
        self.assertRefused(self.m.entry('--check'), 75, started=False)
        (self.m.fixture / 'logind/user-1000').unlink()
        self.assertRefused(self.m.entry('--check'), 76, started=False)
        self.assertEqual(self.snapshot(), before)

    def test_a_user_database_that_does_not_answer_keeps_the_grant(self):
        (self.m.fixture / 'getent-fails').write_text('')
        for args in (('--check',), ()):
            with self.subTest(args=args):
                self.assertRefused(self.m.entry(*args), 3, started=not args)
                self.assertEqual(self.m.granted(1000), [True, True, False])

    def test_no_active_session_at_this_computer(self):
        cases = {
            'not logged in': lambda: (self.m.fixture / 'logind/user-1000').unlink(),
            'only the service manager': lambda: self.m.logged_in(1000, 2),
            'no sessions': lambda: self.m.logged_in(1000),
            'in the background': lambda: self.m.session(1, 1000, active='no'),
            'over the network': lambda: self.m.session(1, 1000, remote='yes'),
            'the login screen': lambda: self.m.session(1, 1000, klass='greeter'),
            'a background job': lambda: self.m.session(1, 1000, klass='background'),
            "someone else's session": lambda: self.m.session(1, 1001),
            'a session logind no longer has': lambda: (self.m.fixture / 'logind/session-1').unlink(),
            'an ID that is no ID': lambda: (self.m.fixture / 'logind/user-1000').write_text('Sessions=-p ../1 *\n'),
            'no answer': lambda: (self.m.bin / 'loginctl').write_text(f'#!{BASH}\n{STAND_IN_MARK}\nexit 1\n'),
        }
        for name, arrange in cases.items():
            with self.subTest(case=name):
                fresh = Machine(tempfile.mkdtemp(dir=self._tmp.name))
                fresh.grant()
                self.m = fresh
                arrange()
                self.assertRefused(self.m.entry('--check'), 76, started=False)
                self.assertRefused(self.m.entry(), 76, started=True)
                self.assertEqual(self.m.granted(1000), [True, True, False])

    def test_one_session_at_the_screen_is_enough(self):
        self.m.session(3, 1000, remote='yes')
        self.m.session(4, 1000, active='no')
        self.m.logged_in(1000, 3, 4, 2, 1)
        self.assertEqual(self.m.entry('--check').returncode, 0)

    def test_the_helpers_lock_is_probed_without_writing(self):
        self.assertEqual(self.m.entry('--check').returncode, 0)
        self.assertFalse(self.m.lock.exists())
        self.m.lock.write_text('')
        self.m.lock.chmod(0o444)
        with open(self.m.lock) as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            self.assertRefused(self.m.entry('--check'), 3, started=False)
            self.assertRefused(self.m.entry(), 3, started=True)
            fcntl.flock(held, fcntl.LOCK_UN)
            # Another probe at the same moment is not an update.
            fcntl.flock(held, fcntl.LOCK_SH)
            self.assertEqual(self.m.entry('--check').returncode, 0)
        self.assertEqual(self.m.entry('--check').returncode, 0)
        with open(self.m.lock) as free:
            fcntl.flock(free, fcntl.LOCK_EX | fcntl.LOCK_NB)
        self.assertEqual(self.m.lock.read_text(), '')
        self.assertFalse(self.m.stamp(1000).exists())

    def test_the_helper_can_take_its_lock_after_the_probe(self):
        self.m.lock.write_text('')
        self.m.write_tool(self.m.helper, 'exec 9>"$R/run/lock/mainstream-update.lock"\n'
                                         '/usr/bin/flock -n 9 || exit 3\necho locked\n')
        out = self.m.entry()
        self.assertEqual((out.returncode, out.stdout), (0, START + '\nlocked\n'))

    def test_a_package_manager_at_work(self):
        self.m.pacman_lock.write_text('')
        self.assertEqual(self.m.entry('--check').returncode, 0, 'a lock nobody holds is left to the helper')
        self.m.pacman_lock.unlink()
        (self.m.fixture / 'pacman-running').write_text('')
        self.assertEqual(self.m.entry('--check').returncode, 0, 'pacman without the database lock only reads')
        self.m.pacman_lock.write_text('')
        self.assertRefused(self.m.entry('--check'), 3, started=False)
        self.assertRefused(self.m.entry(), 3, started=True)
        self.assertEqual(self.m.called('pgrep')[-1], 'pgrep -x pacman')

    def test_helper_missing_or_not_runnable(self):
        self.m.helper.chmod(0o644)
        self.assertRefused(self.m.entry('--check'), 78, started=False)
        self.assertRefused(self.m.entry(), 78, started=True)
        self.m.helper.unlink()
        self.assertRefused(self.m.entry('--check'), 78, started=False)
        self.m.helper.mkdir()
        self.assertRefused(self.m.entry(), 78, started=True)
        self.assertFalse(self.m.stamp(1000).exists())

    def test_refusals_come_in_a_fixed_order(self):
        """77, then 64 for a start, then 76, 3, 75, 78."""
        self.m.helper.unlink()
        self.assertEqual(self.m.entry('--check').returncode, 78)
        self.m.stamp_aged(1000, 5)
        self.assertEqual(self.m.entry('--check').returncode, 75)
        self.m.pacman_lock.write_text('')
        (self.m.fixture / 'pacman-running').write_text('')
        self.assertEqual(self.m.entry('--check').returncode, 3)
        self.m.logged_in(1000, 2)
        self.assertEqual(self.m.entry('--check').returncode, 76)
        self.assertEqual(self.m.entry('--bogus').returncode, 64)
        self.m.marker(1000).write_text('bob\n')
        self.assertEqual(self.m.entry('--bogus').returncode, 77)


class EntryAllowedTests(MachineCase):
    def test_an_account_that_never_turned_it_on(self):
        for args, started in ((['--check'], False), ([], True), (['--edge'], True), (['--bogus'], True)):
            with self.subTest(args=args):
                self.assertRefused(self.m.entry(*args), 77, started=started)
                self.assertEqual(self.m.granted(1000), [False, False, False])

    def refused_and_forgotten(self, uid=1000):
        for args, started in ((['--check'], False), ([], True)):
            with self.subTest(args=args):
                self.m.stamp_aged(uid, 7200)
                self.assertEqual(self.m.granted(uid), [True, True, True])
                self.assertRefused(self.m.entry(*args, uid=str(uid)), 77, started=started)
                self.assertEqual(self.m.granted(uid), [False, False, False])
                self.m.grant(uid, self.name)

    def test_the_number_now_belongs_to_another_account(self):
        self.name = 'erin'
        self.m.grant(1001, 'erin')
        self.refused_and_forgotten(1001)

    def test_the_account_lost_its_administrator_rights(self):
        self.name = 'alice'
        self.m.grant()
        (self.m.fixture / 'group').write_text(GROUP.replace('wheel:x:998:alice,bob', 'wheel:x:998:bob'))
        self.refused_and_forgotten()

    def test_the_account_no_longer_exists(self):
        self.name = 'alice'
        self.m.grant()
        (self.m.fixture / 'passwd').write_text(PASSWD.replace('alice:x:1000:', 'alice:x:1010:'))
        self.refused_and_forgotten()

    def test_no_wheel_group_at_all(self):
        self.name = 'alice'
        self.m.grant()
        (self.m.fixture / 'group').write_text('users:x:984:alice\n')
        self.refused_and_forgotten()

    def test_a_group_that_only_sounds_like_wheel(self):
        self.name = 'carol'
        self.m.grant(1002, 'carol')
        self.m.logged_in(1002, 1)
        self.m.session(1, 1002)
        self.refused_and_forgotten(1002)

    def test_wheel_as_the_primary_group_counts(self):
        self.m.grant(1003, 'dave')
        self.m.logged_in(1003, 1)
        self.m.session(1, 1003)
        out = self.m.entry('--check', uid='1003')
        self.assertEqual(out.returncode, 0, out.stderr)

    def test_rule_and_marker_only_count_together(self):
        for missing, args, started in ((self.m.rule, ['--check'], False), (self.m.marker, [], True)):
            with self.subTest(missing=missing.__name__):
                self.m.grant()
                self.m.stamp_aged(1000, 7200)
                missing(1000).unlink()
                self.assertRefused(self.m.entry(*args), 77, started=started)
                self.assertEqual(self.m.granted(1000), [False, False, False])

    def test_the_marker_must_hold_exactly_the_name(self):
        for content in ('', '\n', 'alice2\n', 'alic\n', 'alice extra\n', ' alice\n', 'alice \n', 'ALICE\n', '*\n',
                        'bob\nalice\n', 'alice\nbob\n', '1000\n'):
            with self.subTest(content=content):
                self.m.grant()
                self.m.marker(1000).write_text(content)
                self.assertRefused(self.m.entry('--check'), 77, started=False)
                self.assertEqual(self.m.granted(1000), [False, False, False])

    def test_a_marker_that_is_a_link_or_a_directory(self):
        elsewhere = Path(self._tmp.name) / 'elsewhere'
        elsewhere.write_text('alice\n')
        self.m.grant()
        self.m.marker(1000).unlink()
        self.m.marker(1000).symlink_to(elsewhere)
        self.assertRefused(self.m.entry('--check'), 77, started=False)
        self.assertEqual(self.m.granted(1000), [False, False, False])
        self.assertEqual(elsewhere.read_text(), 'alice\n')
        self.m.grant()
        self.m.marker(1000).unlink()
        self.m.marker(1000).mkdir()
        self.assertRefused(self.m.entry('--check'), 77, started=False)
        self.assertFalse(self.m.rule(1000).exists())

    def test_a_refusal_leaves_other_accounts_alone(self):
        self.m.grant(1000, 'alice')
        self.m.grant(1001, 'erin')
        self.m.stamp_aged(1000, 7200)
        self.assertRefused(self.m.entry('--check', uid='1001'), 77, started=False)
        self.assertEqual(self.m.granted(1000), [True, True, True])
        self.assertEqual(self.m.granted(1001), [False, False, False])

    def test_who_is_asking_comes_from_sudo_uid_alone(self):
        self.m.grant()
        for uid in ('', 'alice', '0', '1', '999', '01000', '0x3e8', '1000 ', ' 1000', '1000\n', '-1000', '+1000',
                    '1000;id', '../1000', '1e3', '99999999999', '١٠٠٠', '1000/../1001'):
            with self.subTest(uid=uid):
                for args in (['--check'], ['--off'], []):
                    out = self.m.entry(*args, uid=uid)
                    self.assertRefused(out, 64, started=False)
                self.assertEqual(self.m.granted(1000), [True, True, False])
        self.assertEqual(self.m.called(), [], 'no tool is asked about a number that is no account number')
        self.m.check_stand_ins()
        env = {'MAINSTREAM_AUTO_UPDATE_TEST_ROOT': str(self.m.root), 'SUDO_USER': 'alice', 'PKEXEC_UID': '1000'}
        out = subprocess.run([BASH, '-p', str(ENTRY), '--check'], capture_output=True, text=True, env=env)
        self.assertRefused(out, 64, started=False)


class EntryOffTests(MachineCase):
    def test_off_removes_rule_marker_and_stamp(self):
        self.m.grant()
        self.m.grant(1001, 'bob')
        self.m.stamp_aged(1000, 5)
        out = self.m.entry('--off')
        self.assertEqual((out.returncode, out.stdout, out.stderr), (0, '', ''))
        self.assertEqual(self.m.granted(1000), [False, False, False])
        self.assertEqual(self.m.granted(1001), [True, True, False])
        self.assertEqual(self.m.entry('--off').returncode, 0, 'off twice is still off')
        self.assertEqual(self.m.called(), [], 'off asks no tool anything')

    def test_off_needs_nothing_of_the_account(self):
        """Not an administrator any more, another name, no session, an update running: off still is off."""
        self.m.grant(1002, 'someone')
        self.m.lock.write_text('')
        with open(self.m.lock) as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            self.assertEqual(self.m.entry('--off', uid='1002').returncode, 0)
        self.assertEqual(self.m.granted(1002), [False, False, False])
        self.m.grant(1050, 'gone')
        self.assertEqual(self.m.entry('--off', uid='1050').returncode, 0)
        self.assertEqual(self.m.granted(1050), [False, False, False])

    def test_off_that_cannot_remove_the_rule_says_so(self):
        self.m.grant()
        self.m.stamp_aged(1000, 5)
        self.m.sudoers.chmod(0o555)
        out = self.m.entry('--off')
        self.assertRefused(out, 5, started=False)
        self.assertEqual(self.m.granted(1000), [True, False, False])

    def test_a_refusal_that_cannot_remove_the_rule_still_refuses(self):
        self.m.grant(1000, 'erin')
        self.m.sudoers.chmod(0o555)
        self.assertRefused(self.m.entry('--check'), 77, started=False)
        self.assertEqual(self.m.granted(1000), [True, False, False])


class SetupTests(MachineCase):
    def visudo_log(self):
        log = self.m.root / 'log/visudo'
        return dict(line.split('=', 1) for line in log.read_text().splitlines()) if log.exists() else {}

    def no_leftovers(self):
        self.assertEqual([p.name for p in self.m.sudoers.iterdir() if '.' in p.name], [])
        self.assertEqual([p.name for p in self.m.state.iterdir() if p.name.startswith('.')], [])

    def test_on_writes_the_rule_and_the_marker_and_proves_the_rule(self):
        self.m.stamp_aged(1000, 5)
        out = self.m.setup('on', umask=0o077)
        self.assertEqual((out.returncode, out.stdout, out.stderr), (0, '', ''))
        rule, marker = self.m.rule(1000), self.m.marker(1000)
        self.assertEqual(rule.read_text(), f'#1000 ALL=(root) NOPASSWD: {INSTALLED_ENTRY}\n')
        self.assertEqual(stat.S_IMODE(rule.stat().st_mode), 0o440)
        self.assertEqual(marker.read_text(), 'alice\n')
        self.assertEqual(stat.S_IMODE(marker.stat().st_mode), 0o644)
        self.assertFalse(self.m.stamp(1000).exists(), 'turning it on anew allows a start right away')
        self.no_leftovers()
        self.assertEqual(self.m.called('setpriv'),
                         [f'setpriv --reuid=1000 --regid=1000 --init-groups -- sudo -n {INSTALLED_ENTRY} --check'])
        self.assertEqual(self.m.called('sudo'), [f'sudo -n {INSTALLED_ENTRY} --check'])
        # The stand-in sudo ran the real entry, which agreed.
        self.assertIn('loginctl show-user 1000 -p Sessions', self.m.called('loginctl'))
        self.assertEqual(self.m.schedule_file(1000).read_text(), 'frequency=twice\nday=1\ntime=03:00\n')
        self.assertEqual(stat.S_IMODE(self.m.schedule_file(1000).stat().st_mode), 0o644)
        self.assertEqual(self.m.entry('--check').returncode, 74, 'no slot is due right after turning it on')

    def test_sudo_never_sees_the_rule_before_visudo_has(self):
        self.m.grant(1001, 'bob')
        self.assertEqual(self.m.setup('on').returncode, 0)
        seen = self.visudo_log()
        path = Path(seen['path'])
        self.assertEqual(path.parent, self.m.sudoers)
        self.assertIn('.', path.name, 'sudo reads every file in the directory whose name has no dot')
        self.assertFalse(path.name.endswith('~'))
        self.assertEqual(seen['content'], f'#1000 ALL=(root) NOPASSWD: {INSTALLED_ENTRY}')
        self.assertEqual(seen['others'].split(), ['zz-mainstream-auto-update-1001'])
        self.assertFalse(path.exists())

    def test_the_real_visudo_reads_the_rule_as_one_rule(self):
        visudo = shutil.which('visudo', path='/usr/bin:/usr/sbin')
        if not visudo:
            self.skipTest('visudo is not installed')
        self.assertEqual(self.m.setup('on').returncode, 0)
        copy = Path(self._tmp.name) / 'rule'
        shutil.copy(self.m.rule(1000), copy)
        out = subprocess.run([visudo, '-cf', str(copy)], capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        cvtsudoers = shutil.which('cvtsudoers', path='/usr/bin:/usr/sbin')
        if cvtsudoers:
            parsed = subprocess.run([cvtsudoers, '-f', 'json', str(copy)], capture_output=True, text=True).stdout
            self.assertIn('"userid": 1000', parsed)
            self.assertIn(INSTALLED_ENTRY, parsed)
            self.assertIn('"authenticate": false', parsed)

    def test_on_twice_and_for_two_accounts(self):
        self.m.session(5, 1001)
        self.m.logged_in(1001, 5)
        for _ in range(2):
            self.assertEqual(self.m.setup('on').returncode, 0)
        self.assertEqual(self.m.setup('on', uid='1001').returncode, 0)
        self.assertEqual(self.m.marker(1001).read_text(), 'bob\n')
        self.assertEqual(self.m.granted(1000), [True, True, False])
        self.assertEqual(self.m.rule(1001).read_text(), f'#1001 ALL=(root) NOPASSWD: {INSTALLED_ENTRY}\n')
        self.no_leftovers()

    def test_on_makes_the_state_directory_when_it_is_missing(self):
        self.m.state.rmdir()
        self.assertEqual(self.m.setup('on', umask=0o077).returncode, 0)
        self.assertEqual(stat.S_IMODE(self.m.state.stat().st_mode), 0o755)

    def test_only_an_administrator_can_turn_it_on(self):
        for uid in ('1002',):
            self.m.grant(int(uid), 'carol')
            self.m.stamp_aged(int(uid), 5)
            out = self.m.setup('on', uid=uid)
            self.assertRefused(out, 3)
            self.assertEqual(self.m.granted(int(uid)), [False, False, False], 'and a rule from before goes')
        self.assertEqual(self.m.called('visudo') + self.m.called('setpriv') + self.m.called('sudo'), [])
        (self.m.fixture / 'group').write_text(GROUP.replace('wheel:x:998:alice,bob', 'wheel:x:998:bob'))
        self.assertRefused(self.m.setup('on'), 3)
        self.assertEqual(self.m.granted(1000), [False, False, False])

    def test_a_rule_that_does_not_take_effect_is_rolled_back(self):
        (self.m.fixture / 'sudo-asks').write_text('')
        self.m.stamp_aged(1000, 5)
        out = self.m.setup('on')
        self.assertRefused(out, 4, tools_may_speak=True)
        self.assertEqual(out.stderr.splitlines()[0], 'sudo: a password is required')
        self.assertIn('the check ended with 1)', out.stderr)
        self.assertEqual(self.m.granted(1000), [False, False, False])
        self.no_leftovers()

    def test_rolled_back_when_the_entry_itself_refuses_the_account(self):
        # The entry finds another name behind the number than the one just written.
        self.m.write_tool(self.m.bin / 'sudo', f'exec /usr/bin/env -i SUDO_UID=1001 '
                          f'MAINSTREAM_AUTO_UPDATE_TEST_ROOT="$R" {BASH} -p "$ENTRY_SOURCE" --check\n')
        self.m.marker(1001).write_text('not-bob\n')
        out = self.m.setup('on')
        self.assertRefused(out, 4, tools_may_speak=True)
        self.assertIn('the check ended with 77)', out.stderr)
        self.assertEqual(self.m.granted(1000), [False, False, False])

    def test_rolled_back_when_sudo_or_setpriv_is_missing(self):
        for tool in ('sudo', 'setpriv'):
            with self.subTest(tool=tool):
                fresh = Machine(tempfile.mkdtemp(dir=self._tmp.name))
                (fresh.bin / tool).unlink()
                out = fresh.setup('on', check_stand_ins=False)
                self.assertRefused(out, 4, tools_may_speak=True)
                self.assertIn('the check ended with 127)', out.stderr)
                self.assertEqual(fresh.granted(1000), [False, False, False])

    def test_the_rule_counts_as_working_whatever_keeps_a_start_waiting(self):
        """An update that is running or no helper yet: sudo let it through."""
        cases = {
            'busy': lambda m: (m.pacman_lock.write_text(''), (m.fixture / 'pacman-running').write_text('')),
            'helper missing': lambda m: m.helper.unlink(),
        }
        for name, arrange in cases.items():
            with self.subTest(case=name):
                fresh = Machine(tempfile.mkdtemp(dir=self._tmp.name))
                arrange(fresh)
                out = fresh.setup('on')
                self.assertEqual(out.returncode, 0, out.stderr)
                self.assertEqual(fresh.granted(1000), [True, True, False])
                self.assertNotEqual(fresh.entry('--check').returncode, 0)

    def test_a_rule_visudo_rejects_is_never_installed(self):
        (self.m.fixture / 'visudo-rejects').write_text('')
        out = self.m.setup('on')
        self.assertRefused(out, 5, tools_may_speak=True)
        self.assertEqual(out.stderr.splitlines()[0], 'visudo: syntax error')
        self.assertEqual(self.m.granted(1000), [False, False, False])
        self.no_leftovers()
        self.assertEqual(self.m.called('setpriv'), [])

    def test_could_not_write(self):
        cases = {
            'rules directory read-only': lambda m: m.sudoers.chmod(0o555),
            'rules directory missing': lambda m: m.sudoers.rmdir(),
            'rules directory is a link': lambda m: (m.sudoers.rmdir(), m.sudoers.symlink_to(m.state)),
            'state directory read-only': lambda m: m.state.chmod(0o555),
            'state directory is a file': lambda m: (m.state.rmdir(), m.state.write_text('')),
            'state directory is a link': lambda m: (m.state.rmdir(), m.state.symlink_to(m.sudoers)),
            'no visudo': lambda m: (m.bin / 'visudo').unlink(),
        }
        for name, arrange in cases.items():
            with self.subTest(case=name):
                fresh = Machine(tempfile.mkdtemp(dir=self._tmp.name))
                arrange(fresh)
                out = fresh.setup('on', check_stand_ins=False)
                fresh.unlock_dirs()
                self.assertRefused(out, 5, tools_may_speak=True)
                self.assertFalse(fresh.rule(1000).exists(), 'no rule without its marker')
                self.assertEqual(fresh.called('setpriv'), [])
                if fresh.sudoers.is_dir():
                    self.assertEqual([p.name for p in fresh.sudoers.iterdir()], [])

    def test_off_removes_everything_and_needs_no_administrator(self):
        self.m.grant()
        self.m.grant(1002, 'carol')
        self.m.grant(1050, 'gone')
        self.m.stamp_aged(1000, 5)
        for uid in (1000, 1002, 1050):
            out = self.m.setup('off', uid=str(uid))
            self.assertEqual((out.returncode, out.stdout, out.stderr), (0, '', ''))
            self.assertEqual(self.m.granted(uid), [False, False, False])
        self.assertEqual(self.m.setup('off').returncode, 0, 'off twice is still off')
        self.assertEqual(self.m.called(), [], 'off asks no tool anything')

    def test_off_that_cannot_remove_the_rule_says_so(self):
        self.m.grant()
        self.m.stamp_aged(1000, 5)
        self.m.sudoers.chmod(0o555)
        self.assertRefused(self.m.setup('off'), 5)
        self.assertEqual(self.m.granted(1000), [True, False, False])

    def test_usage(self):
        self.m.grant(1001, 'bob')
        for args in ([], ['on', 'off'], ['on', 'on'], ['enable'], ['ON'], ['--on'], [''], ['on '], ['off', '1001'],
                     ['on', '--'], ['status']):
            with self.subTest(args=args):
                self.assertRefused(self.m.setup(*args), 2)
        self.assertEqual(self.m.granted(1000), [False, False, False])
        self.assertEqual(self.m.granted(1001), [True, True, False])
        self.assertEqual(self.m.called(), [])

    def test_who_is_asking_comes_from_pkexec_uid_alone(self):
        self.m.grant()
        for uid in ('', 'alice', '0', '999', '01000', '1000 ', '1000\n', '-1000', '1000;id', '../1000', '99999999999',
                    '1000/../1001'):
            with self.subTest(uid=uid):
                for verb in ('on', 'off'):
                    self.assertRefused(self.m.setup(verb, uid=uid), 2)
        self.assertEqual(self.m.granted(1000), [True, True, False])
        self.assertEqual(self.m.called(), [])
        out = self.m.setup('on', uid='1050')
        self.assertRefused(out, 2)
        self.assertEqual(self.m.granted(1050), [False, False, False])
        # sudo's names for the caller mean nothing here.
        self.m.check_stand_ins()
        env = {'MAINSTREAM_AUTO_UPDATE_TEST_ROOT': str(self.m.root), 'SUDO_UID': '1000', 'USER': 'alice'}
        out = subprocess.run([BASH, '-p', str(SETUP), 'on'], capture_output=True, text=True, env=env)
        self.assertRefused(out, 2)

    def test_nothing_of_the_callers_environment_gets_through(self):
        evil = Path(self._tmp.name) / 'evil'
        evil.mkdir()
        for name in ('id', 'getent', 'rm', 'mv', 'chmod', 'mkdir', 'mktemp', 'visudo', 'setpriv', 'sudo'):
            (evil / name).write_text(f'#!{BASH}\necho "$0" >>{evil}/ran\n')
            (evil / name).chmod(0o755)
        hostile = dict(HOSTILE, **{
            'PATH': f'{evil}:/usr/bin', 'BASH_ENV': str(evil / 'id'), 'TMPDIR': str(evil),
            'PS4': f'$(echo ps4 >>{evil}/ran)', 'BASH_FUNC_getent%%': f'() {{ echo func >>{evil}/ran; }}',
            # Names the script uses for its own variables, and sudo's names for a caller.
            'uid': '0', 'gid': '0', 'login': 'root', 'ROOT': str(evil), 'ENTRY': str(evil / 'id'), 'TMP': '/x',
            'SUDOERS_DIR': str(evil), 'STATE_DIR': str(evil), 'RULE': '/x', 'MARKER': '/x', 'STAMP': '/x',
            'test_root': str(evil), 'v': 'x', 'check_rc': '0', 'SUDO_UID': '1001', 'SUDO_USER': 'bob',
        })
        out = self.m.setup('on', env=hostile, cwd=str(evil), umask=0o000)
        self.assertEqual((out.returncode, own_stderr(out)), (0, ''))
        self.assertEqual(self.m.rule(1000).read_text(), f'#1000 ALL=(root) NOPASSWD: {INSTALLED_ENTRY}\n')
        self.assertEqual(stat.S_IMODE(self.m.rule(1000).stat().st_mode), 0o440)
        self.assertEqual(stat.S_IMODE(self.m.marker(1000).stat().st_mode), 0o644)
        self.assertEqual(self.m.granted(1001), [False, False, False])
        seen = self.m.tool_environments()
        self.assertEqual(set(seen), {'getent', 'id', 'visudo', 'setpriv', 'sudo', 'loginctl'})
        for tool, environments in seen.items():
            # sudo is started by the stand-in for setpriv, a shell that adds names of its own.
            if tool != 'sudo':
                self.assertEqual(environments, {('LC_ALL', 'PATH')}, tool)
        out = self.m.setup('off', env=hostile, cwd=str(evil), umask=0o000)
        self.assertEqual((out.returncode, own_stderr(out)), (0, ''))
        self.assertEqual(self.m.granted(1000), [False, False, False])
        self.assertEqual(sorted(p.name for p in evil.iterdir()), sorted(
            ['id', 'getent', 'rm', 'mv', 'chmod', 'mkdir', 'mktemp', 'visudo', 'setpriv', 'sudo']),
            'nothing of the caller\'s ran, and nothing was written beside it')


class ScheduleTests(MachineCase):
    """Root keeps each account's schedule, and the entry starts only the slot that is due on it."""

    def setUp(self):
        super().setUp()
        self.m.grant()

    def week_day(self, seconds):
        """The schedule's weekday (0 Sunday) of the local time `seconds` from now."""
        return (time.localtime(time.time() + seconds).tm_wday + 1) % 7

    def due(self):
        return self.m.entry('--check').returncode

    def test_the_slot_whose_notice_hour_has_begun_is_due_and_started_once(self):
        self.assertEqual(self.due(), 0)
        out = self.m.entry()
        self.assertEqual(out.returncode, 0, out.stderr)
        self.m.stamp_aged(1000, 1810)
        self.assertEqual(self.due(), 0, 'a start before the notice hour began does not cover the slot')
        self.m.slot_in(seconds=1200)
        self.assertRefused(self.m.entry('--check'), 74, started=False)
        self.assertRefused(self.m.entry(), 74, started=True)

    def start_cut_off(self, minutes_ago=40, ended=False):
        """A start whose helper left the stamp as it was, or with the end it writes itself."""
        out = self.m.entry()
        self.assertEqual(out.returncode, 0, out.stderr)
        if ended:
            with self.m.stamp(1000).open('a') as f:
                f.write('ended\n')
        self.m.stamp_aged(1000, minutes_ago * 60)

    def test_a_run_a_restart_cut_off_starts_once_more_and_only_after_the_restart(self):
        self.m.slot_in(seconds=-600)
        self.start_cut_off()
        self.assertRefused(self.m.entry('--check'), 74, started=False)
        self.m.boot(2)
        self.assertEqual(self.due(), 0)
        self.assertEqual(self.due(), 0, 'asking uses nothing up')
        self.start_cut_off()
        self.m.boot(3)
        self.assertRefused(self.m.entry('--check'), 74, started=False)
        self.assertRefused(self.m.entry(), 74, started=True)

    def test_a_run_that_ended_is_not_started_again_after_a_restart(self):
        self.m.slot_in(seconds=-600)
        self.start_cut_off(ended=True)
        self.m.boot(2)
        self.assertRefused(self.m.entry(), 74, started=True)

    def test_the_start_after_a_cut_off_one_still_waits_out_the_gap(self):
        self.m.slot_in(seconds=-600)
        self.start_cut_off(minutes_ago=10)
        self.m.boot(2)
        self.assertRefused(self.m.entry(), 75, started=True)

    def test_a_cut_off_run_does_not_use_up_the_next_slots_second_start(self):
        self.m.slot_in(seconds=-4 * 86400, set_ago=6 * 86400)
        self.start_cut_off()
        self.m.stamp_aged(1000, 4 * 86400)
        self.m.boot(2)
        self.start_cut_off()
        self.assertIn('retry', self.m.stamp(1000).read_text())
        self.m.stamp_aged(1000, 3 * 86400)
        self.m.slot_in(seconds=-600)
        self.start_cut_off()
        self.assertNotIn('retry', self.m.stamp(1000).read_text())
        self.m.boot(3)
        self.assertEqual(self.due(), 0)

    def test_a_stamp_from_before_boots_were_noted_or_an_unreadable_boot_changes_nothing(self):
        self.m.slot_in(seconds=-600)
        self.m.stamp_aged(1000, 2400)
        self.m.boot(2)
        self.assertRefused(self.m.entry(), 74, started=True)
        self.m.stamp(1000).unlink()
        self.start_cut_off()
        (self.m.root / 'proc/sys/kernel/random/boot_id').unlink()
        self.assertRefused(self.m.entry(), 74, started=True)

    def test_a_slot_more_than_an_hour_away_is_not_due(self):
        self.m.slot_in(seconds=3600 + 180)
        self.assertRefused(self.m.entry('--check'), 74, started=False)
        self.assertFalse(self.m.stamp(1000).exists())

    def test_a_missed_slot_is_still_due_days_later(self):
        self.m.slot_in(seconds=-2 * 86400, set_ago=5 * 86400)
        self.assertEqual(self.due(), 0)

    def test_a_schedule_set_after_the_notice_hour_began_waits_for_the_next_slot(self):
        self.m.slot_in(seconds=-1800, set_ago=60)
        self.assertRefused(self.m.entry('--check'), 74, started=False)
        self.m.slot_in(seconds=-1800, set_ago=3 * 3600)
        self.assertEqual(self.due(), 0)

    def test_twice_a_week_is_the_day_and_the_one_three_days_after(self):
        slot_day = self.week_day(1800)
        at = time.strftime('%H:%M', time.localtime(time.time() + 1800))
        self.m.schedule(1000, 'twice', (slot_day - 3) % 7, at)
        self.assertEqual(self.due(), 0)
        self.m.schedule(1000, 'once', (slot_day - 3) % 7, at)
        self.assertRefused(self.m.entry('--check'), 74, started=False)

    def test_a_schedule_it_cannot_read_is_replaced_by_one_from_settings_or_the_default(self):
        for text in ('frequency=daily\nday=1\ntime=03:00\n', 'frequency=once\nday=7\ntime=03:00\n',
                     'frequency=once\nday=1\ntime=3:00\n', '', 'garbage'):
            with self.subTest(text=text):
                self.m.schedule_file(1000).write_text(text)
                self.m.entry('--check')
                self.assertEqual(self.m.schedule_file(1000).read_text(), 'frequency=twice\nday=1\ntime=03:00\n')
        self.m.schedule_file(1000).unlink()
        target = self.m.root / 'elsewhere'
        target.write_text('frequency=once\nday=1\ntime=03:00\n')
        self.m.schedule_file(1000).symlink_to(target)
        self.m.entry('--check')
        self.assertFalse(self.m.schedule_file(1000).is_symlink())
        self.assertEqual(target.read_text(), 'frequency=once\nday=1\ntime=03:00\n', 'a link is replaced, never written through')

    @unittest.skipUnless(os.getuid() == 1000, 'the fixture account alice is uid 1000, and her settings must be the runner\'s own')
    def test_adopts_the_schedule_settings_shows_once_dated_by_the_marker(self):
        self.m.schedule_file(1000).unlink()
        when = time.time() - 4 * 86400
        os.utime(self.m.marker(1000), (when, when))
        conf = self.m.home / '.config/illogical-impulse/config.json'
        conf.write_text(json.dumps({'updates': {'automatic': {'frequency': 'once', 'day': 5, 'time': '22:30'}}}))
        self.m.entry('--check')
        self.assertEqual(self.m.schedule_file(1000).read_text(), 'frequency=once\nday=5\ntime=22:30\n')
        self.assertEqual(int(self.m.schedule_file(1000).stat().st_mtime), int(when))
        conf.write_text(json.dumps({'updates': {'automatic': {'frequency': 'twice', 'day': 2, 'time': '01:00'}}}))
        self.m.entry('--check')
        self.assertEqual(self.m.schedule_file(1000).read_text(), 'frequency=once\nday=5\ntime=22:30\n',
                         "from then on root's copy rules")

    def test_adoption_takes_only_plain_values(self):
        conf = self.m.home / '.config/illogical-impulse/config.json'
        for automatic in ({'frequency': 'weekly', 'day': 9, 'time': '3:00'}, {'frequency': ['once'], 'day': '1; id'},
                          'nonsense', None):
            with self.subTest(automatic=automatic):
                self.m.schedule_file(1000).unlink(missing_ok=True)
                conf.write_text(json.dumps({'updates': {'automatic': automatic}}))
                self.m.entry('--check')
                self.assertEqual(self.m.schedule_file(1000).read_text(), 'frequency=twice\nday=1\ntime=03:00\n')
        self.m.schedule_file(1000).unlink()
        conf.unlink()
        real = self.m.root / 'real-config.json'
        real.write_text(json.dumps({'updates': {'automatic': {'frequency': 'once', 'day': 4, 'time': '05:00'}}}))
        conf.symlink_to(real)
        self.m.entry('--check')
        self.assertEqual(self.m.schedule_file(1000).read_text(), 'frequency=twice\nday=1\ntime=03:00\n',
                         'a settings file that is a link is not read')


class SetupScheduleTests(MachineCase):
    def test_on_takes_the_schedule_it_is_given(self):
        out = self.m.setup('on', 'once', '6', '23:59')
        self.assertEqual((out.returncode, out.stderr), (0, ''))
        self.assertEqual(self.m.schedule_file(1000).read_text(), 'frequency=once\nday=6\ntime=23:59\n')

    def test_schedule_changes_only_the_schedule(self):
        self.m.grant()
        rule, marker = self.m.rule(1000).read_text(), self.m.marker(1000).read_text()
        out = self.m.setup('schedule', 'once', '4', '18:45', umask=0o077)
        self.assertEqual((out.returncode, out.stdout, out.stderr), (0, '', ''))
        self.assertEqual(self.m.schedule_file(1000).read_text(), 'frequency=once\nday=4\ntime=18:45\n')
        self.assertEqual(stat.S_IMODE(self.m.schedule_file(1000).stat().st_mode), 0o644)
        self.assertLess(abs(self.m.schedule_file(1000).stat().st_mtime - time.time()), 30)
        self.assertEqual((self.m.rule(1000).read_text(), self.m.marker(1000).read_text()), (rule, marker))
        self.assertEqual(self.m.called('sudo'), [], 'nothing is started to prove the rule again')
        self.assertEqual([p.name for p in self.m.state.iterdir() if p.name.startswith('.')], [])

    def test_schedule_needs_automatic_updates_on_for_this_account(self):
        self.assertRefused(self.m.setup('schedule', 'once', '4', '18:45'), 7)
        self.m.grant()
        before = self.m.schedule_file(1000).read_text()
        self.m.marker(1000).write_text('someone-else\n')
        self.assertRefused(self.m.setup('schedule', 'once', '4', '18:45'), 7)
        self.m.marker(1000).write_text('alice\n')
        self.m.rule(1000).unlink()
        self.assertRefused(self.m.setup('schedule', 'once', '4', '18:45'), 7)
        self.assertEqual(self.m.schedule_file(1000).read_text(), before)

    def test_schedule_from_an_account_no_longer_an_administrator_turns_it_off(self):
        self.m.grant()
        (self.m.fixture / 'group').write_text(GROUP.replace('wheel:x:998:alice,bob', 'wheel:x:998:bob'))
        self.assertRefused(self.m.setup('schedule', 'once', '4', '18:45'), 3)
        self.assertEqual(self.m.granted(1000), [False, False, False])
        self.assertFalse(self.m.schedule_file(1000).exists())

    def test_schedule_values_are_checked(self):
        self.m.grant()
        before = self.m.schedule_file(1000).read_text()
        for args in (['schedule', 'daily', '1', '03:00'], ['schedule', 'once', '7', '03:00'], ['schedule', 'once', '-1', '03:00'],
                     ['schedule', 'once', '1', '3:00'], ['schedule', 'once', '1', '24:00'], ['schedule', 'once', '1', '03:60'],
                     ['schedule', 'once', '1', '03:00 '], ['schedule', 'once', '1'], ['schedule'], ['off', 'once', '1', '03:00'],
                     ['on', 'once', '1'], ['schedule', 'once', '01', '03:00']):
            with self.subTest(args=args):
                self.assertRefused(self.m.setup(*args), 2)
        self.assertEqual(self.m.schedule_file(1000).read_text(), before)

    def test_off_removes_the_schedule(self):
        self.m.grant()
        self.assertEqual(self.m.setup('off').returncode, 0)
        self.assertFalse(self.m.schedule_file(1000).exists())


class TestRootTests(MachineCase):
    """The root the tests hand the scripts must stay a test's: unreachable for root, and never
    a way to the real system's paths."""

    def test_the_fixture_refuses_to_run_without_its_stand_ins(self):
        for name in MUST_BE_STAND_INS:
            with self.subTest(tool=name):
                fresh = Machine(tempfile.mkdtemp(dir=self._tmp.name))
                (fresh.bin / name).unlink()
                with self.assertRaises(RuntimeError):
                    fresh.entry('--check')
                (fresh.bin / name).symlink_to(f'/usr/bin/{name}')
                with self.assertRaises(RuntimeError):
                    fresh.setup('off')

    def test_a_tool_without_a_stand_in_is_missing_not_real(self):
        self.m.grant()
        (self.m.bin / 'loginctl').unlink()
        self.assertRefused(self.m.entry('--check', check_stand_ins=False), 76, started=False)
        for script in (ENTRY, SETUP):
            source = script.read_text()
            self.assertIn('\n        PATH=$ROOT/bin\n', source)

    def test_without_a_test_root_an_account_gets_nothing(self):
        for script, code, env in ((ENTRY, 64, {'SUDO_UID': '1000'}), (SETUP, 2, {'PKEXEC_UID': '1000'})):
            for root in (None, '', 'relative/root', '/', '//', '///', str(self.m.root / 'missing'),
                         str(self.m.fixture)):
                with self.subTest(script=script.name, root=root):
                    env = dict(env, PATH='/usr/bin')
                    if root is not None:
                        env['MAINSTREAM_AUTO_UPDATE_TEST_ROOT'] = root
                    for args in (['--check'], ['--off'], ['on'], ['off'], []):
                        out = subprocess.run([BASH, '-p', str(script), *args], capture_output=True, text=True,
                                             env=env, cwd=str(self.m.root))
                        self.assertRefused(out, code, started=False)
                        self.assertIn('must run as root', out.stderr)

    def test_who_runs_the_script_is_asked_of_id_not_of_the_environment(self):
        self.m.grant()
        out = self.m.entry('--check', env={'EUID': '0', 'UID': '0'})
        self.assertEqual(out.returncode, 0, out.stderr)
        for script in (ENTRY, SETUP):
            code = [line for line in script.read_text().splitlines() if not line.lstrip().startswith('#')]
            self.assertFalse([line for line in code if re.search(r'\$\{?E?UID\b', line)], script.name)
            body = '\n'.join(code)
            self.assertLess(body.index('PATH=/usr/local/sbin:/usr/local/bin:/usr/bin; export PATH'),
                            body.index('case $(tool id -u 2>/dev/null) in'))
            self.assertLess(body.index('case $(tool id -u 2>/dev/null) in'), body.index('PATH=$ROOT/bin'))

    def test_every_path_the_scripts_touch_is_under_the_root(self):
        """Every path written out in the code hangs off $ROOT, or is one of the few that are
        meant to be the system's own: the interpreter, the search path, /, /dev/null, what
        the helper is told, and the entry's installed name in the rule."""
        system = {'/usr/bin/bash', '/usr/local/sbin', '/usr/local/bin', '/usr/bin', '/', '/dev/null'}
        allowed = {ENTRY.name: system | {'/root'}, SETUP.name: system | {INSTALLED_ENTRY}}
        for script in (ENTRY, SETUP):
            found = set()
            for number, line in enumerate(script.read_text().splitlines(), 1):
                if line.lstrip().startswith('#') and number > 1:
                    continue
                # A slash after a name or a closing brace continues a path built from a variable.
                for path in re.findall(r'(?<![\w}])/[\w./-]*', line.split('  # ')[0]):
                    found.add(path)
                    with self.subTest(script=script.name, line=number, path=path):
                        self.assertIn(path, allowed[script.name], line)
            self.assertEqual(found, allowed[script.name], 'the list above names a path the script no longer has')
            source = script.read_text()
            for name in ('SUDOERS_DIR', 'STATE_DIR', 'HELPER', 'RULE', 'MARKER', 'STAMP', 'UPDATE_LOCK', 'PACMAN_LOCK'):
                assigned = re.findall(rf'(?m)^{name}=(\S+)', source)
                self.assertEqual(len(assigned), 1 if f'${name}' in source else 0, name)
                for value in assigned:
                    self.assertTrue(value.startswith(('$ROOT/', '$SUDOERS_DIR/', '$STATE_DIR/')), value)
            self.assertEqual(re.findall(r'(?m)^ROOT=(.*)$', source), ['""'])
            self.assertEqual(re.findall(r'(?m)^\s+ROOT=(.*)$', source), ['${test_root%/}'])

    def sandbox(self, script, *args, env):
        """The script as root sees itself, in a user namespace where the whole system is
        read-only and the directories the scripts write are this test's own."""
        bwrap = shutil.which('bwrap', path='/usr/bin')
        if not bwrap:
            self.skipTest('bwrap is not installed')
        etc, var = Path(self._tmp.name) / 'as-root-etc', Path(self._tmp.name) / 'as-root-var'
        (var / 'auto-update').mkdir(parents=True, exist_ok=True)
        etc.mkdir(exist_ok=True)
        box = [bwrap, '--unshare-user', '--uid', '0', '--gid', '0', '--die-with-parent', '--ro-bind', '/', '/',
               '--dev', '/dev', '--proc', '/proc', '--bind', str(etc), '/etc/sudoers.d',
               '--bind', str(var), '/var/lib/mainstream', '--tmpfs', '/run/lock', '--tmpfs', '/usr/local/bin',
               '--tmpfs', '/usr/local/sbin', '--chdir', '/']
        if subprocess.run([*box, '/usr/bin/id', '-u'], capture_output=True, text=True).stdout.strip() != '0':
            self.skipTest('this system does not allow an unprivileged user namespace')
        out = subprocess.run([*box, BASH, '-p', str(script), *args], capture_output=True, text=True, env=env,
                             timeout=60)
        return out, etc / 'zz-mainstream-auto-update-1000', var / 'auto-update/1000', var / 'auto-update/1000.last'

    def test_as_root_the_test_root_is_ignored(self):
        """With everything in the test root saying yes, root still reads the system's own paths
        (here a marker in another account's name), and no stand-in is started."""
        self.m.grant()
        base = {'PATH': f'{self.m.bin}:/usr/bin', 'MAINSTREAM_AUTO_UPDATE_TEST_ROOT': str(self.m.root)}
        for spoof in ({}, {'EUID': '1000', 'UID': '1000'}):
            with self.subTest(script='auto-update', spoof=spoof):
                self.assertEqual(self.m.entry('--check').returncode, 0, 'the same call without privileges passes')
                etc, var = Path(self._tmp.name) / 'as-root-etc', Path(self._tmp.name) / 'as-root-var'
                (var / 'auto-update').mkdir(parents=True, exist_ok=True)
                etc.mkdir(exist_ok=True)
                (etc / 'zz-mainstream-auto-update-1000').write_text('x\n')
                (var / 'auto-update/1000').write_text('nobody-by-this-name\n')
                (var / 'auto-update/1000.last').write_text('')
                self.m.calls.unlink(missing_ok=True)
                out, rule, marker, stamp = self.sandbox(ENTRY, '--check', env=dict(base, SUDO_UID='1000', **spoof))
                self.assertRefused(out, 77, started=False)
                self.assertEqual([rule.exists(), marker.exists(), stamp.exists()], [False, False, False])
                self.assertEqual(self.m.called(), [])
                self.assertEqual(self.m.granted(1000), [True, True, False])
            with self.subTest(script='auto-update-setup', spoof=spoof):
                (etc / 'zz-mainstream-auto-update-1000').write_text('x\n')
                (var / 'auto-update/1000').write_text('nobody-by-this-name\n')
                self.m.calls.unlink(missing_ok=True)
                out, rule, marker, stamp = self.sandbox(SETUP, 'off', env=dict(base, PKEXEC_UID='1000', **spoof))
                self.assertEqual((out.returncode, out.stderr), (0, ''))
                self.assertEqual([rule.exists(), marker.exists()], [False, False])
                self.assertEqual(self.m.called(), [])
                self.assertEqual(self.m.granted(1000), [True, True, False])


class StaticTests(unittest.TestCase):
    def test_bash_syntax(self):
        for script in (ENTRY, SETUP, USER_MANAGER):
            out = subprocess.run([BASH, '-n', str(script)], capture_output=True, text=True)
            self.assertEqual((out.returncode, out.stderr), (0, ''), script.name)

    def test_shellcheck(self):
        shellcheck = shutil.which('shellcheck')
        if not shellcheck:
            self.skipTest('shellcheck is not installed')
        out = subprocess.run([shellcheck, '-s', 'bash', '-S', 'warning', str(ENTRY), str(SETUP)], capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stdout)

    def test_both_scripts_start_the_same_guarded_way(self):
        opening = ['#!/usr/bin/bash -p', 'set -u', 'set +o posix', 'umask 022',
                   'PATH=/usr/local/sbin:/usr/local/bin:/usr/bin; export PATH']
        for script in (ENTRY, SETUP):
            lines = script.read_text().splitlines()
            code = [lines[0]] + [line for line in lines[1:] if line and not line.startswith('#')]
            self.assertEqual(code[:5], opening, script.name)
            self.assertRegex(code[5], r'^cd / \|\| exit \d+$')
            self.assertTrue(os.access(script, os.X_OK), script.name)
            self.assertNotRegex(script.read_text(), r'(?m)^\s*(source|\.) ')
            self.assertNotIn('eval', script.read_text())

    def test_the_three_places_that_remove_a_grant_name_the_same_files(self):
        for source in (ENTRY, SETUP):
            text = source.read_text()
            self.assertIn('/etc/sudoers.d', text)
            self.assertIn('zz-mainstream-auto-update-$uid', text)
            self.assertIn('STATE_DIR=$ROOT/var/lib/mainstream/auto-update\n', text)
            self.assertIn('MARKER=$STATE_DIR/$uid\n', text)
            self.assertIn('STAMP=$STATE_DIR/$uid.last\n', text)
        manager = USER_MANAGER.read_text()
        self.assertIn('AUTO_UPDATE_RULE=/etc/sudoers.d/zz-mainstream-auto-update-\n', manager)
        self.assertIn('AUTO_UPDATE_STATE_DIR=/var/lib/mainstream/auto-update\n', manager)

    def test_policy(self):
        tree = ET.parse(PKG / 'org.mainstreamos.auto-update.policy')
        actions = tree.getroot().findall('action')
        self.assertEqual([a.get('id') for a in actions], ['org.mainstreamos.auto-update'])
        action = actions[0]
        self.assertEqual(action.findtext('description'), 'Turn on automatic updates')
        self.assertEqual(action.findtext('message'),
                         'Authentication is required to turn on automatic updates. After that, updates will start '
                         'without asking for your password.')
        self.assertEqual({d.tag: d.text for d in action.find('defaults')},
                         {'allow_any': 'no', 'allow_inactive': 'no', 'allow_active': 'auth_admin'})
        self.assertEqual({a.get('key'): a.text for a in action.findall('annotate')},
                         {'org.freedesktop.policykit.exec.path': '/usr/lib/mainstream/auto-update-setup'})
        # No rules file may hand this out without the password.
        for rules in list((ROOT / 'sdata').rglob('*.rules')):
            self.assertNotIn('org.mainstreamos.auto-update', rules.read_text(errors='replace'), rules.name)

    def test_tmpfiles(self):
        lines = [line for line in (PKG / 'auto-update.tmpfiles').read_text().splitlines()
                 if line and not line.startswith('#')]
        self.assertEqual(lines, ['d /var/lib/mainstream/auto-update 0755 root root -'])

    def test_package_installs_the_four_files(self):
        pkgbuild = (PKG / 'PKGBUILD').read_text()
        sources = re.search(r'(?s)\nsource=\((.*?)\n\)', pkgbuild).group(1).split()
        sums = re.search(r'(?s)\nsha256sums=\((.*?)\n\)', pkgbuild).group(1).split()
        self.assertEqual(len(sources), len(sums))
        self.assertEqual(len(sources), len(set(sources)))
        installs = ' '.join(pkgbuild.split())
        for source, mode, dest in (
                ('auto-update', '755', '/usr/lib/mainstream/auto-update'),
                ('auto-update-setup', '755', '/usr/lib/mainstream/auto-update-setup'),
                ('org.mainstreamos.auto-update.policy', '644',
                 '/usr/share/polkit-1/actions/org.mainstreamos.auto-update.policy'),
                ('auto-update.tmpfiles', '644', '/usr/lib/tmpfiles.d/mainstream-auto-update.conf')):
            self.assertIn(source, sources)
            self.assertTrue((PKG / source).is_file())
            self.assertIn(f'install -Dm{mode} "$srcdir/{source}" "$pkgdir{dest}"',
                          installs.replace('\\ ', ''))


class UserManagerTests(unittest.TestCase):
    """The account helper's own removal, lifted out of it; the helper itself is not run."""

    def setUp(self):
        source = USER_MANAGER.read_text()
        self.function = function(source, '_auto_update_forget')
        self.source = source
        self._tmp = tempfile.TemporaryDirectory()
        self.rules = Path(self._tmp.name) / 'sudoers.d'
        self.state = Path(self._tmp.name) / 'auto-update'
        self.rules.mkdir()
        self.state.mkdir()

    def tearDown(self):
        self.rules.chmod(0o755)
        self._tmp.cleanup()

    def forget(self, uid):
        script = ('set -euo pipefail\nlog() { echo "LOG $*"; }\n'
                  f'AUTO_UPDATE_RULE={self.rules}/zz-mainstream-auto-update-\nAUTO_UPDATE_STATE_DIR={self.state}\n'
                  + self.function + '\n_auto_update_forget "$1"\necho survived\n')
        return subprocess.run([BASH, '-c', script, 'fixture', uid], capture_output=True, text=True,
                              env={'PATH': '/usr/bin'}, cwd=self._tmp.name)

    def files(self, uid):
        return [self.rules / f'zz-mainstream-auto-update-{uid}', self.state / str(uid), self.state / f'{uid}.last',
                self.state / f'{uid}.schedule']

    def test_removes_one_accounts_rule_marker_and_stamp(self):
        for uid in (1001, 1002, 10010):
            for f in self.files(uid):
                f.write_text('x\n')
        out = self.forget('1001')
        self.assertEqual((out.returncode, out.stdout), (0, 'survived\n'))
        self.assertEqual([f.exists() for f in self.files(1001)], [False, False, False, False])
        for uid in (1002, 10010):
            self.assertEqual([f.exists() for f in self.files(uid)], [True, True, True, True])
        self.assertEqual(self.forget('1001').stdout, 'survived\n', 'nothing to remove is not an error')

    def test_a_failure_is_logged_and_never_stops_the_account_change(self):
        for f in self.files(1001):
            f.write_text('x\n')
        self.rules.chmod(0o555)
        out = self.forget('1001')
        self.assertEqual(out.returncode, 0)
        self.assertIn('LOG WARN: could not turn automatic updates off for uid 1001', out.stdout)
        self.assertIn('survived', out.stdout)
        self.assertEqual([f.exists() for f in self.files(1001)], [True, False, False, False])

    def test_only_a_number_names_an_account(self):
        for f in self.files(1001):
            f.write_text('x\n')
        for uid in ('', '*', '1001 1002', '../1001', '100?'):
            with self.subTest(uid=uid):
                self.assertEqual(self.forget(uid).stdout, 'survived\n')
        self.assertEqual([f.exists() for f in self.files(1001)], [True, True, True, True])

    def test_called_when_an_account_is_deleted_or_demoted(self):
        delete = self.source[self.source.index('cmd_delete() {'):]
        delete = delete[:delete.index('\n}\n')]
        self.assertIn('    _auto_update_forget "$uid"\n', delete)
        # Before userdel, which can exit non-zero after the account is gone.
        self.assertLess(delete.index('uid="$(id -u "$u")"'), delete.index('_auto_update_forget "$uid"'))
        self.assertLess(delete.index('_auto_update_forget "$uid"'), delete.index('userdel -r "$u"'))
        self.assertEqual(delete.count('_auto_update_forget'), 1)
        admin = self.source[self.source.index('cmd_set_admin() {'):]
        admin = admin[:admin.index('\n}\n')]
        demote = admin[admin.index('        no)'):admin.index('        *)')]
        self.assertIn('_auto_update_forget "$(id -u "$u")"', demote)
        self.assertLess(demote.index('gpasswd -d "$u" wheel'), demote.index('_auto_update_forget'))
        self.assertNotIn('_auto_update_forget', admin[:admin.index('        no)')])


if __name__ == '__main__': unittest.main()
