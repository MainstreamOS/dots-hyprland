#!/usr/bin/env python3
"""The Update page's launcher and the automatic update's user-level scripts
(dots/.config/quickshell/ii/scripts/update), run against stub tools.

Nothing here reaches the system: sudo, notify-send, systemd-inhibit, checkupdates,
qs, pacman, pidof and busctl are stubs, the scripts' PATH holds only those and a
short list of harmless tools, and the tests refuse to run when a stub is not what
the scripts would find. The system's own files are read from a folder of the
test's through MAINSTREAM_AUTO_UPDATE_TEST_ROOT.
"""
import fcntl
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / 'dots/.config/quickshell/ii/scripts/update'

# What the scripts may really run. Everything that changes the system is absent.
TOOLS = ('bash sh env cat sed awk grep head tail sleep date mkdir rm mv cp touch dirname basename readlink '
         'stat flock setsid cmp tr sort id python3 true false ls wc cut uniq chmod ln mktemp').split()

STUBS = {
    # `sudo -n <entry> --check` and `sudo -n|-S <command>`: runs the command, as sudo would,
    # or refuses with the code in sudo.rc. -S takes the password line, as sudo does.
    'sudo': r'''#!/usr/bin/bash
printf '%s\n' "$*" >> "$STUB/sudo.log"
[[ -e "$STUB/sudo.rc" ]] && exit "$(cat "$STUB/sudo.rc")"
while [[ "${1:-}" == -* ]]; do
    if [[ "$1" == -S ]]; then IFS= read -r line; printf '%s\n' "$line" > "$STUB/sudo.password"; fi
    shift
done
exec "$@"
''',
    # Waits like the real one when given buttons or -w; answers from notify.answer.
    'notify-send': r'''#!/usr/bin/python3
import json, os, signal, sys, time
ctl, me, argv = os.environ["STUB"], os.getpid(), sys.argv[1:]
def log(event, **extra):
    with open(os.path.join(ctl, "notify.log"), "a") as out:
        out.write(json.dumps(dict(pid=me, event=event, **extra)) + "\n")
ignored = int([l for l in open("/proc/self/status") if l.startswith("SigIgn")][0].split()[1], 16)
log("start", argv=argv, int_ignored=bool(ignored & 2), fd8=os.path.exists("/proc/self/fd/8"),
    sid=os.getsid(0), ppid=os.getppid(), comm=open("/proc/self/comm").read().strip())
def stop(number, frame):
    log(signal.Signals(number).name)
    sys.exit(0)
signal.signal(signal.SIGINT, stop)
signal.signal(signal.SIGTERM, stop)
if "-A" not in argv and "-w" not in argv:
    sys.exit(0)
deadline = time.time() + 60
while time.time() < deadline:
    for path in (os.path.join(ctl, "notify.answer.%d" % me), os.path.join(ctl, "notify.answer")):
        if os.path.exists(path):
            answer = open(path).read().strip()
            os.unlink(path)
            if answer != "dismiss":
                print(answer, flush=True)
            log("answered", answer=answer)
            sys.exit(0)
    time.sleep(0.05)
''',
    # Fails qs.fail times, then succeeds.
    'qs': r'''#!/usr/bin/bash
printf '%s|%s|%s\n' "$*" "${XDG_RUNTIME_DIR:-}" "${SESSION_MARK:-}" >> "$STUB/qs.log"
left=$(cat "$STUB/qs.fail" 2>/dev/null || echo 0)
if (( left > 0 )); then echo $((left - 1)) > "$STUB/qs.fail"; exit 1; fi
exit 0
''',
    # Runs what it is given, as the real one does while it holds the block.
    'systemd-inhibit': r'''#!/usr/bin/bash
opts=()
while [[ "${1:-}" == --* ]]; do opts+=("$1"); shift; done
printf '%s\n' "${opts[*]}" > "$STUB/inhibit.args"
echo "$$ $(sed 's/^[^)]*) //' /proc/$$/stat | awk '{print $4}') $PPID" > "$STUB/inhibit.pid"
"$@"
echo ended > "$STUB/inhibit.ended"
''',
    'checkupdates': r'''#!/usr/bin/bash
echo run >> "$STUB/checkupdates.log"
if [[ -e "$STUB/checkupdates.hang" ]]; then
    sleep 300 &
    echo "$$ $!" > "$STUB/checkupdates.pids"
    wait
fi
cat "$STUB/checkupdates.out" 2>/dev/null
exit "$(cat "$STUB/checkupdates.rc" 2>/dev/null || echo 0)"
''',
    # The precheck's two minutes, cut to a second unless timeout.patient asks for the wait.
    'timeout': r'''#!/usr/bin/bash
printf '%s\n' "$*" >> "$STUB/timeout.log"
if [[ "$1 $2 $3" == "-k 10 120" && ! -e "$STUB/timeout.patient" ]]; then shift 3; exec /usr/bin/timeout -k 1 1 "$@"; fi
exec /usr/bin/timeout "$@"
''',
    'pidof': r'''#!/usr/bin/bash
[[ "$*" == pacman && -e "$STUB/pacman.live" ]] && { echo 4242; exit 0; }
exit 1
''',
    # The session bus as far as the notifier asks it: whether a notification server is
    # running, and as which process. bus.down is a bus that cannot be reached at all.
    'busctl': r'''#!/usr/bin/bash
printf '%s\n' "$*" >> "$STUB/busctl.log"
[[ -e "$STUB/bus.down" ]] && exit 1
case "$*" in
    *" NameHasOwner s org.freedesktop.Notifications")
        [[ -e "$STUB/server.pid" ]] && echo "b true" || echo "b false" ;;
    *" GetConnectionUnixProcessID s org.freedesktop.Notifications")
        [[ -e "$STUB/server.pid" ]] || exit 1
        echo "u $(cat "$STUB/server.pid")" ;;
    *" org.freedesktop.UPower.Device Percentage State")
        echo look >> "$STUB/battery.looks"
        read -r charge state < "$STUB/battery" && printf 'd %s\nu %s\n' "$charge" "$state" ;;
    *) exit 1 ;;
esac
''',
}
# Never to be reached by these scripts; a call is recorded and fails the test.
FORBIDDEN = ('pacman', 'pkexec', 'run0', 'systemctl', 'makepkg', 'nmcli', 'ffplay', 'pw-play', 'pkill', 'pgrep')

# Stands in for the passwordless entry and for the update helper behind sudo. Runs until
# run.release appears, prints run.output and exits with run.rc; --check exits with check.rc.
FAKE_RUN = r'''#!/usr/bin/bash
printf '%s\n' "$*" >> "$STUB/run.args"
if [[ "${1:-}" == --check ]]; then exit "$(cat "$STUB/check.rc" 2>/dev/null || echo 0)"; fi
[[ -e /proc/$$/fd/9 ]] && echo open > "$STUB/run.fd9" || echo closed > "$STUB/run.fd9"
echo "$$" > "$STUB/run.pid"
[[ "$0" == */auto-update ]] && echo "@@MAINSTREAM-AUTO-UPDATE-START"
echo "@@MAINSTREAM-UPDATE-HELPER-START"
trap 'echo "@@MAINSTREAM-UPDATE-REBOOT 0"; exit 143' INT TERM HUP
if [[ -e "$STUB/run.daemon" ]]; then
    setsid -f bash -c 'echo $$ > "$STUB/run.daemon.pid"; exec sleep 30'
fi
for ((i = 0; i < 300; i++)); do
    [[ -e "$STUB/run.release" ]] && break
    sleep 0.1
done
cat "$STUB/run.output" 2>/dev/null
exit "$(cat "$STUB/run.rc" 2>/dev/null || echo 0)"
'''

# In place of the real sound: says what was on disk when it was called, then takes its time.
FAKE_SOUND = r'''#!/usr/bin/bash
echo "$$" >> "$STUB/sound.pids"
{
    echo "rc=$1"
    [[ -e /proc/$$/fd/9 ]] && echo fd9=open || echo fd9=closed
    for name in update.exit update.pid update.success auto-update.result; do
        [[ -e "$STATE/$name" ]] && echo "$name=present" || echo "$name=absent"
    done
} > "$STUB/sound.log"
sleep "$(cat "$STUB/sound.sleep" 2>/dev/null || echo 0)"
echo done >> "$STUB/sound.log"
'''

# In place of the real result writer, for the order things happen in.
FAKE_RESULT = r'''#!/usr/bin/bash
{
    echo "args=$*"
    echo "tag=${MAINSTREAM_UPDATE_RESULT_TAG:-}"
    [[ -e /proc/$$/fd/9 ]] && echo fd9=open || echo fd9=closed
    for name in update.exit update.pid update.success; do
        [[ -e "$STATE/$name" ]] && echo "$name=present" || echo "$name=absent"
    done
} > "$STUB/result.log"
echo written > "$MAINSTREAM_UPDATE_RESULT"
'''


def start_tick(pid):
    stat = Path(f'/proc/{pid}/stat').read_text()
    return stat.rsplit(') ', 1)[1].split()[19]


def alive(pid):
    try:
        os.kill(int(pid), 0)
    except (OSError, ValueError):
        return False
    # A zombie still answers; it is not a running process.
    try:
        return Path(f'/proc/{pid}/stat').read_text().rsplit(') ', 1)[1].split()[0] != 'Z'
    except OSError:
        return False


def until(test, seconds=10, step=0.05):
    deadline = time.time() + seconds
    while time.time() < deadline:
        value = test()
        if value:
            return value
        time.sleep(step)
    return test()


class Sandbox(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix='auto-update-test.'))
        self.addCleanup(self.remove_tmp)
        self.stub = self.tmp / 'ctl'
        self.state = self.tmp / 'home/.local/state/mainstream'
        self.sysroot = self.tmp / 'root'
        self.scripts = self.tmp / 'scripts/update'
        bins, tools = self.tmp / 'stubs', self.tmp / 'tools'
        for folder in (self.stub, self.tmp / 'home', self.sysroot, bins, tools, self.tmp / 'run'):
            folder.mkdir(parents=True)
        for name in TOOLS:
            (tools / name).symlink_to(shutil.which(name, path='/usr/bin:/bin'))
        for name, text in STUBS.items():
            self.executable(bins / name, text)
        for name in FORBIDDEN:
            self.executable(bins / name, '#!/usr/bin/bash\necho "%s $*" >> "$STUB/forbidden.log"\nexit 99\n' % name)
        self.path = f'{bins}:{tools}'
        for name in list(STUBS) + list(FORBIDDEN):
            found = shutil.which(name, path=self.path)
            if found != str(bins / name):
                self.fail(f'refusing to run: {name} resolves to {found}, not the stub')
        for real in ('notify-send', 'systemd-inhibit', 'checkupdates', 'sudo'):
            self.assertIsNone(shutil.which(real, path=str(tools)))

        shutil.copytree(SCRIPTS, self.scripts)
        self.executable(self.scripts / 'finished-sound.sh', FAKE_SOUND)
        self.entry = self.sysroot / 'usr/lib/mainstream/auto-update'
        self.helper = self.sysroot / 'usr/local/bin/mainstream-update-helper'
        for path in (self.entry, self.helper):
            path.parent.mkdir(parents=True, exist_ok=True)
            self.executable(path, FAKE_RUN)
        self.env = {
            'PATH': self.path, 'HOME': str(self.tmp / 'home'), 'STUB': str(self.stub), 'STATE': str(self.state),
            'XDG_RUNTIME_DIR': str(self.tmp / 'run'), 'SESSION_MARK': 'from-the-session',
            'MAINSTREAM_AUTO_UPDATE_TEST_ROOT': str(self.sysroot), 'LC_ALL': 'C.UTF-8',
        }
        self.addCleanup(self.reap)
        self.addCleanup(self.no_forbidden_calls)

    def executable(self, path, text):
        path.write_text(text)
        path.chmod(0o755)

    def remove_tmp(self):
        # Something a test ended may still be writing its last line.
        for _ in range(30):
            shutil.rmtree(self.tmp, ignore_errors=True)
            if not self.tmp.exists():
                return
            time.sleep(0.1)

    def no_forbidden_calls(self):
        log = self.stub / 'forbidden.log'
        self.assertFalse(log.exists(), log.read_text() if log.exists() else '')

    def reap(self):
        """Ends whatever a test left running, by pid."""
        self.ctl('run.release', '')
        pids = set(self.read('checkupdates.pids').split() + self.read('sound.pids').split())
        for name in ('run.pid', 'run.daemon.pid', 'inhibit.pid'):
            pids.update(self.read(name).split()[:1])
        for line in self.read('notify.log').splitlines():
            pids.add(str(json.loads(line)['pid']))
        pid_file = self.state / 'update.pid'
        if pid_file.exists():
            pids.update(pid_file.read_text().split()[:1])
        for pid in pids:
            if pid.isdigit() and alive(pid):
                try:
                    os.kill(int(pid), signal.SIGKILL)
                except OSError:
                    pass
        for extra in getattr(self, 'spawned', []):
            extra.kill()
            extra.wait()

    def spawn(self, *command):
        process = subprocess.Popen(command, env=self.env, stdin=subprocess.DEVNULL,
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.spawned = getattr(self, 'spawned', []) + [process]
        return process

    def ctl(self, name, text):
        (self.stub / name).write_text(str(text))

    def read(self, name):
        path = self.stub / name
        return path.read_text() if path.exists() else ''

    def run_script(self, name, *args, stdin='', env=None, timeout=60):
        # Output goes to files: a pipe would stay open for as long as anything the
        # script leaves running, and reading it would wait for that to end.
        with open(self.tmp / 'stdout', 'w+') as out, open(self.tmp / 'stderr', 'w+') as err:
            done = subprocess.run(['bash', str(self.scripts / name), *map(str, args)], input=stdin, text=True,
                                  stdout=out, stderr=err, env={**self.env, **(env or {})}, timeout=timeout)
            out.seek(0)
            err.seek(0)
            done.stdout, done.stderr = out.read(), err.read()
        return done

    def page_start(self, password='hunter2', command=None):
        """What the Update page runs: the launcher, sudo -S and the helper, the password on stdin."""
        return self.run_script('run-detached.sh', self.state,
                               *(command or ['sudo', '-S', self.helper, '--skip-aur']), stdin=password + '\n')

    def automatic_start(self, tag='1765000000000', *flags):
        return self.run_script('auto-update-launch.sh', self.state, tag, *flags)

    def end_run(self, rc=0, output=''):
        self.ctl('run.rc', rc)
        self.ctl('run.output', output)
        self.ctl('run.release', '')
        self.assertTrue(until(lambda: (self.state / 'update.exit').exists()), 'the run never ended')

    def running(self):
        return until(lambda: (self.state / 'update.pid').exists() and self.read('run.pid'))

    def lock_free(self):
        """Whether a launch would get the lock, asked the way the launcher asks."""
        with open(self.state / 'update.launch.lock', 'a') as handle:
            try:
                fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                return False
            fcntl.flock(handle, fcntl.LOCK_UN)
            return True

    def snapshot(self, folder=None):
        folder = folder or self.state
        if not folder.exists():
            return None
        return {str(p.relative_to(folder)): (p.read_bytes(), p.stat().st_mtime_ns, p.stat().st_ino)
                for p in sorted(folder.rglob('*')) if p.is_file()}


class RunDetachedTests(Sandbox):
    def test_page_run_is_recorded(self):
        self.assertEqual(self.page_start().returncode, 0)
        self.assertTrue(self.running())
        pid, tick = (self.state / 'update.pid').read_text().split()
        self.assertEqual(start_tick(pid), tick)
        self.assertEqual(os.getsid(int(pid)), int(pid))
        self.assertEqual(self.read('sudo.password'), 'hunter2\n')
        self.assertEqual(self.read('run.args'), '--skip-aur\n')
        self.assertFalse((self.state / 'update.exit').exists())
        self.end_run(0, 'all done\n')
        self.assertEqual((self.state / 'update.exit').read_text(), '0\n')
        self.assertTrue(until(lambda: not (self.state / 'update.pid').exists()))
        log = (self.state / 'update.log').read_text()
        self.assertIn('@@MAINSTREAM-UPDATE-HELPER-START\nall done\n\n@@MAINSTREAM-UPDATE-EXIT 0\n', log)
        self.assertNotIn('hunter2', log)
        # The page's own runs report no result.
        self.assertFalse((self.state / 'auto-update.result').exists())
        self.assertTrue(until(lambda: 'done' in self.read('sound.log')))
        self.assertIn('rc=0\n', self.read('sound.log'))

    def test_launch_errors_keep_their_code(self):
        self.assertEqual(self.run_script('run-detached.sh', self.state).returncode, 2)
        self.assertEqual(self.run_script('run-detached.sh', self.state, 'true', stdin='').returncode, 2)

    def test_page_then_automatic_is_refused_and_nothing_is_touched(self):
        self.assertEqual(self.page_start().returncode, 0)
        self.assertTrue(self.running())
        (self.state / 'auto-update.result').write_text('tag=earlier\n')
        before = self.snapshot()
        self.assertEqual(self.automatic_start().returncode, 3)
        self.assertEqual(self.snapshot(), before)
        self.assertFalse((self.stub / 'inhibit.args').exists())
        # The first run is still the one on record, and still stoppable.
        self.assertTrue(alive((self.state / 'update.pid').read_text().split()[0]))
        self.end_run(0)
        self.assertEqual((self.state / 'update.exit').read_text(), '0\n')
        self.assertEqual((self.state / 'auto-update.result').read_text(), 'tag=earlier\n')

    def test_automatic_then_page_is_refused_and_nothing_is_touched(self):
        self.assertEqual(self.automatic_start('slot-7', '--skip-aur').returncode, 0)
        self.assertTrue(self.running())
        before = self.snapshot()
        refused = self.page_start('secret-word')
        self.assertEqual(refused.returncode, 3)
        self.assertEqual(self.snapshot(), before)
        # The password went nowhere: the refusal comes before it is read.
        self.assertEqual(self.read('sudo.password'), '')
        self.assertNotIn('secret-word', (self.state / 'update.log').read_text())
        self.end_run(100)
        result = until(lambda: (self.state / 'auto-update.result').exists() and (self.state / 'auto-update.result').read_text())
        self.assertIn('tag=slot-7\n', result)
        self.assertIn('rc=100\n', result)

    def test_lock_lasts_exactly_as_long_as_the_run(self):
        self.ctl('run.daemon', '')
        self.ctl('sound.sleep', 4)
        self.assertEqual(self.page_start().returncode, 0)
        self.assertTrue(self.running())
        self.assertFalse(self.lock_free())
        # The command itself never held the lock, so nothing it starts can keep it.
        self.assertEqual(self.read('run.fd9'), 'closed\n')
        left_running = until(lambda: self.read('run.daemon.pid')).strip()
        leader = int((self.state / 'update.pid').read_text().split()[0])
        self.end_run(0)
        self.assertTrue(until(lambda: 'rc=0' in self.read('sound.log')))
        # The sound is still playing and the wrapper still alive, yet the lock is free
        # and the next launch goes through.
        self.assertNotIn('done', self.read('sound.log'))
        self.assertTrue(alive(leader))
        self.assertIn('fd9=closed', self.read('sound.log'))
        self.assertIn('update.pid=absent', self.read('sound.log'))
        self.assertTrue(self.lock_free())
        self.assertTrue(alive(left_running))
        (self.stub / 'run.release').unlink()
        (self.stub / 'run.pid').unlink()
        self.assertEqual(self.page_start().returncode, 0)
        self.assertTrue(self.running())
        self.assertFalse(self.lock_free())
        self.end_run(1)
        self.assertTrue(until(self.lock_free))

    def test_launch_in_progress_is_refused_before_the_log_exists(self):
        self.state.mkdir(parents=True)
        with open(self.state / 'update.launch.lock', 'w') as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            before = self.snapshot()
            self.assertEqual(self.page_start().returncode, 3)
            self.assertEqual(self.snapshot(), before)
            self.assertEqual(self.read('sudo.log'), '')

    def test_run_from_a_launcher_without_the_lock_is_refused(self):
        self.state.mkdir(parents=True)
        (self.state / 'update.log').write_text('an older run\n')
        leader = self.spawn('setsid', 'bash', '-c',
                            'echo "$$ $(sed "s/^[^)]*) //" /proc/$$/stat | awk "{print \\$20}")" > "$1"; sleep 30',
                            'bash', self.state / 'update.pid')
        self.assertTrue(until(lambda: (self.state / 'update.pid').exists() and (self.state / 'update.pid').read_text()))
        before = self.snapshot()
        self.assertEqual(self.page_start().returncode, 3)
        self.assertEqual({k: v for k, v in self.snapshot().items() if k != 'update.launch.lock'}, before)
        leader.kill()

    def test_lock_that_cannot_be_opened_does_not_stop_updates(self):
        self.state.mkdir(parents=True)
        (self.state / 'update.launch.lock').mkdir()
        self.assertEqual(self.page_start().returncode, 0)
        self.assertTrue(self.running())
        # The run's pid file still keeps a second launch out.
        before = self.snapshot()
        self.assertEqual(self.page_start('another').returncode, 3)
        self.assertEqual(self.snapshot(), before)
        self.end_run(0)
        self.assertEqual((self.state / 'update.exit').read_text(), '0\n')

    def test_stale_pid_file_does_not_hold_a_launch_back(self):
        self.state.mkdir(parents=True)
        (self.state / 'update.pid').write_text('999999999 1\n')
        self.assertEqual(self.page_start().returncode, 0)
        self.assertTrue(self.running())
        self.end_run(0)

    def test_success_stamp_for_0_and_100_only(self):
        stamp = self.state / 'update.success'
        for rc, written in ((0, True), (100, True), (1, False), (3, False), (4, False), (101, False),
                            (105, False), (130, False)):
            with self.subTest(rc=rc):
                for name in ('run.release', 'run.pid'):
                    (self.stub / name).unlink(missing_ok=True)
                self.state.mkdir(parents=True, exist_ok=True)
                stamp.write_text('1\n')
                self.assertTrue(until(lambda: self.state.exists() and self.lock_free()))
                self.assertEqual(self.page_start().returncode, 0)
                self.assertTrue(self.running())
                started = int(time.time())
                self.end_run(rc)
                self.assertTrue(until(lambda: not (self.state / 'update.pid').exists()))
                if written:
                    self.assertTrue(started - 1 <= int(stamp.read_text()) <= int(time.time()) + 1)
                    self.assertRegex(stamp.read_text(), r'^\d+\n$')
                else:
                    self.assertEqual(stamp.read_text(), '1\n')
                self.assertEqual([p.name for p in self.state.glob('*.tmp*')], [])

    def test_result_hook_runs_after_the_exit_code_and_before_the_sound(self):
        self.executable(self.scripts / 'auto-update-result.sh', FAKE_RESULT)
        self.assertEqual(self.automatic_start('slot-3').returncode, 0)
        self.assertTrue(self.running())
        started = int(time.time())
        self.end_run(0)
        self.assertTrue(until(lambda: 'done' in self.read('sound.log')))
        hook = self.read('result.log')
        args = hook.splitlines()[0].split()
        self.assertEqual(args[0], f'args={self.state}/update.log')
        self.assertEqual(args[1], '0')
        self.assertTrue(started - 5 <= int(args[2]) <= started + 1)
        self.assertIn('tag=slot-3\n', hook)
        self.assertIn('fd9=closed\n', hook)
        self.assertIn('update.exit=present\n', hook)
        self.assertIn('update.success=present\n', hook)
        # Still on record as running while the result is written, so nothing reads
        # "ended, no result" in between.
        self.assertIn('update.pid=present\n', hook)
        sound = self.read('sound.log')
        self.assertIn('auto-update.result=present\n', sound)
        self.assertIn('update.pid=absent\n', sound)

    def test_uncollected_result_does_not_outlive_the_next_automatic_launch(self):
        self.state.mkdir(parents=True)
        (self.state / 'auto-update.result').write_text('tag=slot-1\nrc=0\n')
        self.assertEqual(self.automatic_start('slot-2').returncode, 0)
        self.assertTrue(self.running())
        self.assertFalse((self.state / 'auto-update.result').exists())
        self.end_run(0)
        self.assertTrue(until(lambda: (self.state / 'auto-update.result').exists()))
        self.assertIn('tag=slot-2\n', (self.state / 'auto-update.result').read_text())

    def test_run_cut_short_records_143_and_stays_quiet(self):
        self.assertEqual(self.automatic_start('slot-9').returncode, 0)
        self.assertTrue(self.running())
        leader = int((self.state / 'update.pid').read_text().split()[0])
        # A shutdown signals the session leader and the helper alike.
        os.kill(leader, signal.SIGTERM)
        os.kill(int(self.read('run.pid')), signal.SIGTERM)
        self.assertTrue(until(lambda: (self.state / 'update.exit').exists()))
        self.assertEqual((self.state / 'update.exit').read_text(), '143\n')
        self.assertTrue(until(lambda: not alive(leader)))
        self.assertEqual(self.read('sound.log'), '')
        self.assertFalse((self.state / 'update.pid').exists())
        self.assertIn('rc=143\n', (self.state / 'auto-update.result').read_text())
        self.assertIn('reboot=0\n', (self.state / 'auto-update.result').read_text())
        self.assertTrue(self.lock_free())


class ResultTests(Sandbox):
    FIELDS = ['tag', 'rc', 'started', 'ended', 'boot', 'entry', 'helper', 'reboot', 'bootbroken', 'packages', 'relogin']

    def result(self, log, rc=0, started=None, tag='slot-1', pacman=None):
        self.state.mkdir(parents=True, exist_ok=True)
        (self.state / 'update.log').write_text(log)
        if pacman is not None:
            (self.sysroot / 'var/log').mkdir(parents=True, exist_ok=True)
            (self.sysroot / 'var/log/pacman.log').write_text(pacman)
        out = self.state / 'auto-update.result'
        started = int(time.time()) - 60 if started is None else started
        done = self.run_script('auto-update-result.sh', self.state / 'update.log', rc, started,
                               env={'MAINSTREAM_UPDATE_RESULT': str(out), 'MAINSTREAM_UPDATE_RESULT_TAG': tag})
        self.assertEqual(done.returncode, 0, done.stderr)
        lines = out.read_text().splitlines()
        self.assertEqual([line.split('=', 1)[0] for line in lines], self.FIELDS)
        self.assertEqual([p.name for p in self.state.glob('auto-update.result.*')], [])
        return dict(line.split('=', 1) for line in lines)

    def test_full_run(self):
        started = int(time.time()) - 600
        got = self.result('@@MAINSTREAM-AUTO-UPDATE-START\n@@MAINSTREAM-UPDATE-HELPER-START\n'
                          '@@MAINSTREAM-UPDATE-REBOOT-PLAN 1 linux\nstuff\n'
                          '@@MAINSTREAM-UPDATE-REBOOT 1 linux nvidia-utils\n\n@@MAINSTREAM-UPDATE-EXIT 0\n',
                          rc=0, started=started, tag='1765000000000')
        self.assertEqual(got['tag'], '1765000000000')
        self.assertEqual(got['rc'], '0')
        self.assertEqual(got['started'], str(started))
        self.assertTrue(int(time.time()) - 5 <= int(got['ended']) <= int(time.time()))
        self.assertEqual(got['boot'], Path('/proc/sys/kernel/random/boot_id').read_text().strip())
        self.assertEqual((got['entry'], got['helper']), ('1', '1'))
        self.assertEqual(got['reboot'], '1 linux nvidia-utils')
        self.assertEqual(got['bootbroken'], '')
        self.assertEqual(got['packages'], '0')
        self.assertEqual(got['relogin'], '0')

    def test_plan_line_is_not_the_verdict(self):
        got = self.result('@@MAINSTREAM-UPDATE-HELPER-START\n@@MAINSTREAM-UPDATE-REBOOT-PLAN 1 linux linux-firmware\n')
        self.assertEqual(got['reboot'], '')
        got = self.result('@@MAINSTREAM-UPDATE-REBOOT 0\n@@MAINSTREAM-UPDATE-REBOOT-PLAN 1 linux\n')
        self.assertEqual(got['reboot'], '0')

    def test_last_verdict_wins(self):
        got = self.result('@@MAINSTREAM-UPDATE-REBOOT 0\nmore\n@@MAINSTREAM-UPDATE-REBOOT 1 glibc\r\n')
        self.assertEqual(got['reboot'], '1 glibc')

    def test_boot_menu_warning(self):
        self.assertEqual(self.result('@@MAINSTREAM-UPDATE-BOOT-BROKEN 1\n')['bootbroken'], '1')
        self.assertEqual(self.result('@@MAINSTREAM-UPDATE-BOOT-BROKEN 1\nx\n@@MAINSTREAM-UPDATE-BOOT-BROKEN 3\n')['bootbroken'], '3')
        self.assertEqual(self.result('@@MAINSTREAM-UPDATE-REBOOT 1 linux\n')['bootbroken'], '')
        # A warning that lost its code still has to stop a restart.
        self.assertEqual(self.result('@@MAINSTREAM-UPDATE-BOOT-BROKEN\n')['bootbroken'], '1')

    def test_missing_markers(self):
        got = self.result('sudo: a password is required\n\n@@MAINSTREAM-UPDATE-EXIT 1\n', rc=1)
        self.assertEqual((got['entry'], got['helper'], got['reboot'], got['bootbroken']), ('0', '0', '', ''))
        self.assertEqual(got['rc'], '1')
        # The entry let the run through and the helper never started.
        got = self.result('@@MAINSTREAM-AUTO-UPDATE-START\n\n@@MAINSTREAM-UPDATE-EXIT 78\n', rc=78)
        self.assertEqual((got['entry'], got['helper']), ('1', '0'))

    def test_marker_sharing_a_line_with_a_prompt(self):
        got = self.result('[sudo] password for someone: @@MAINSTREAM-UPDATE-HELPER-START\n')
        self.assertEqual((got['entry'], got['helper']), ('0', '1'))

    def test_log_already_gone(self):
        self.state.mkdir(parents=True)
        out = self.state / 'auto-update.result'
        done = self.run_script('auto-update-result.sh', self.state / 'update.log', 143, 5,
                               env={'MAINSTREAM_UPDATE_RESULT': str(out)})
        self.assertEqual(done.returncode, 0)
        got = dict(line.split('=', 1) for line in out.read_text().splitlines())
        self.assertEqual((got['tag'], got['rc'], got['entry'], got['helper'], got['packages']), ('', '143', '0', '0', '0'))

    def test_writes_nothing_unless_asked(self):
        self.state.mkdir(parents=True)
        (self.state / 'update.log').write_text('x\n')
        done = self.run_script('auto-update-result.sh', self.state / 'update.log', 0, 5)
        self.assertEqual(done.returncode, 0)
        self.assertEqual([p.name for p in self.state.iterdir()], ['update.log'])

    def test_packages_counted_since_the_start_by_the_clock(self):
        # 2026-11-01 06:30:00 UTC: 01:30 CDT, half an hour before clocks in Chicago go back.
        start = 1793514600
        pacman = '\n'.join([
            '[2026-10-31 20:00] [ALPM] upgraded ancient (1 -> 2)',
            '[2026-11-01T01:29:59-0500] [ALPM] upgraded before (1 -> 2)',
            '[2026-11-01T01:30:00-0500] [PACMAN] Running \'pacman -Syu --noconfirm\'',
            '[2026-11-01T01:30:00-0500] [ALPM] transaction started',
            '[2026-11-01T01:30:00-0500] [ALPM] upgraded at-the-start (1 -> 2)',
            '[2026-11-01T01:45:00-0500] [ALPM] installed new-dependency (1-1)',
            '[2026-11-01T01:45:01-0500] [ALPM] reinstalled same (1-1)',
            '[2026-11-01T01:45:02-0500] [ALPM] removed gone (1-1)',
            # After the change the wall clock reads earlier than the start did.
            '[2026-11-01T01:10:00-0600] [ALPM] upgraded after-clocks-went-back (1 -> 2)',
            '[2026-11-01T01:10:01-0600] [ALPM-SCRIPTLET] [ALPM] upgraded not a package line',
            '[2026-11-01T08:10:02+0100] [ALPM] upgraded in-another-zone (1 -> 2)',
            '[2026-11-01T07:29:59+0100] [ALPM] upgraded earlier-in-another-zone (1 -> 2)',
            '',
        ])
        self.assertEqual(self.result('x\n', started=start, pacman=pacman)['packages'], '4')
        self.assertEqual(self.result('x\n', started=start + 100000, pacman=pacman)['packages'], '0')
        self.assertEqual(self.result('x\n', started='soon', pacman=pacman)['packages'], '0')

    def test_relogin_note(self):
        self.state.mkdir(parents=True)
        (self.state / 'relogin-needed').touch()
        self.assertEqual(self.result('x\n')['relogin'], '1')


class LaunchTests(Sandbox):
    def seed_state(self):
        self.state.mkdir(parents=True)
        for name, text in (('update.log', 'the last run\n\n@@MAINSTREAM-UPDATE-EXIT 106\n'), ('update.exit', '106\n'),
                           ('update.seen', ''), ('update.reboot', ''), ('update.success', '1764000000\n'),
                           ('auto-update.result', 'tag=old\n'), ('auto-update.json', '{}\n')):
            (self.state / name).write_text(text)
        return self.snapshot()

    def test_usage(self):
        self.assertEqual(self.run_script('auto-update-launch.sh', self.state).returncode, 2)
        self.assertFalse(self.state.exists())

    def test_entry_missing_is_70_and_touches_nothing(self):
        self.entry.unlink()
        self.assertEqual(self.automatic_start().returncode, 70)
        self.assertFalse(self.state.exists())
        self.assertEqual(self.read('sudo.log'), '')
        before = self.seed_state()
        self.assertEqual(self.automatic_start().returncode, 70)
        self.assertEqual(self.snapshot(), before)

    def test_each_refusal_keeps_its_code_and_touches_nothing(self):
        before = self.seed_state()
        for code, expected in ((3, 3), (75, 75), (76, 76), (77, 77), (78, 78), (64, 64), (5, 5), (1, 70), (126, 70), (127, 70)):
            with self.subTest(entry_says=code):
                self.ctl('check.rc', code)
                self.assertEqual(self.automatic_start().returncode, expected)
                self.assertEqual(self.snapshot(), before)
        # sudo itself wanting a password.
        (self.stub / 'check.rc').unlink()
        self.ctl('sudo.rc', 1)
        self.assertEqual(self.automatic_start().returncode, 70)
        self.assertEqual(self.snapshot(), before)
        self.assertEqual(set(self.read('sudo.log').splitlines()), {f'-n {self.entry} --check'})
        self.assertFalse((self.stub / 'inhibit.args').exists())
        self.assertEqual(self.read('run.pid'), '')

    def test_start(self):
        began = time.time()
        started = self.automatic_start('1765000000000', '--skip-aur', '--skip-firmware', '--auto-rebuild-quickshell')
        self.assertEqual(started.returncode, 0)
        self.assertEqual((started.stdout, started.stderr), ('', ''))
        # Returned at once, with nothing of the caller's held open by the run.
        self.assertLess(time.time() - began, 5)
        self.assertTrue(self.running())
        self.assertEqual(self.read('sudo.log').splitlines(), [
            f'-n {self.entry} --check',
            f'-n {self.entry} --skip-aur --skip-firmware --auto-rebuild-quickshell'])
        self.assertEqual(self.read('run.args').splitlines(), ['--check', '--skip-aur --skip-firmware --auto-rebuild-quickshell'])
        self.assertEqual(self.read('run.fd9'), 'closed\n')
        self.assertIn('@@MAINSTREAM-AUTO-UPDATE-START\n@@MAINSTREAM-UPDATE-HELPER-START\n', (self.state / 'update.log').read_text())

        self.assertTrue(until(lambda: self.read('inhibit.pid')))
        self.assertEqual(self.read('inhibit.args'),
                         '--no-ask-password --what=sleep --mode=block --who=Mainstream OS --why=Installing updates\n')
        inhibitor, inhibitor_session, inhibitor_parent = map(int, self.read('inhibit.pid').split())
        leader = int((self.state / 'update.pid').read_text().split()[0])
        # In a session of its own and nobody's child in the run, so Stop cannot reach it.
        self.assertNotEqual(inhibitor_session, leader)
        self.assertNotEqual(inhibitor_parent, leader)
        self.assertEqual(inhibitor_session, inhibitor)
        self.assertTrue(alive(inhibitor))

        self.end_run(0, '@@MAINSTREAM-UPDATE-REBOOT 1 linux\n')
        result = dict(line.split('=', 1) for line in until(
            lambda: (self.state / 'auto-update.result').exists() and (self.state / 'auto-update.result').read_text()).splitlines())
        self.assertEqual((result['tag'], result['rc'], result['entry'], result['helper'], result['reboot']),
                         ('1765000000000', '0', '1', '1', '1 linux'))
        self.assertTrue(until(lambda: self.read('inhibit.ended'), 15), 'the sleep block outlived the run')
        self.assertTrue(until(lambda: not alive(inhibitor)))

    def test_stop_reaches_the_helper_and_not_the_sleep_block(self):
        self.assertEqual(self.automatic_start().returncode, 0)
        self.assertTrue(self.running())
        self.assertTrue(until(lambda: self.read('inhibit.pid')))
        inhibitor = int(self.read('inhibit.pid').split()[0])
        leader = int((self.state / 'update.pid').read_text().split()[0])
        # The page's Stop: TERM to each child of the session leader.
        children = [int(p.name) for p in Path('/proc').iterdir() if p.name.isdigit()
                    and self.parent_of(p.name) == leader]
        self.assertEqual(children, [int(self.read('run.pid'))])
        for child in children:
            os.kill(child, signal.SIGTERM)
        self.assertTrue(until(lambda: (self.state / 'update.exit').exists()))
        self.assertEqual((self.state / 'update.exit').read_text(), '143\n')
        # Ended by its own loop: a signal would have cut it off before it said so.
        self.assertTrue(until(lambda: self.read('inhibit.ended'), 15), 'the sleep block outlived the run')
        self.assertTrue(until(lambda: not alive(inhibitor)))

    @staticmethod
    def parent_of(pid):
        try:
            return int(Path(f'/proc/{pid}/stat').read_text().rsplit(') ', 1)[1].split()[1])
        except (OSError, IndexError, ValueError):
            return None

    def test_sleep_block_outlasts_a_check_that_fails_once(self):
        self.assertEqual(self.automatic_start().returncode, 0)
        self.assertTrue(self.running())
        self.assertTrue(until(lambda: self.read('inhibit.pid')))
        inhibitor = int(self.read('inhibit.pid').split()[0])
        # An update replaces these scripts as it runs, and a check can land mid-copy.
        live = self.scripts / 'update-live.sh'
        shutil.copy(live, self.scripts / 'update-live.real.sh')
        self.executable(self.scripts / 'update-live.new', '#!/usr/bin/bash\n'
                        '[[ -e "$STUB/live.missed" ]] || { touch "$STUB/live.missed"; exit 1; }\n'
                        'exec bash "$(dirname "$0")/update-live.real.sh" "$@"\n')
        os.replace(self.scripts / 'update-live.new', live)
        self.assertTrue(until(lambda: (self.stub / 'live.missed').exists(), 8))
        time.sleep(3)
        self.assertTrue(alive(inhibitor), 'one failed check ended the sleep block mid-run')
        self.assertEqual(self.read('inhibit.ended'), '')
        self.end_run(0)
        self.assertTrue(until(lambda: self.read('inhibit.ended'), 15), 'the sleep block outlived the run')

    def battery_run(self, charge, state):
        """A run on battery that suspends at 3%, with the waits between looks cut short."""
        self.executable(self.tmp / 'stubs/sleep', f'#!/usr/bin/bash\nexec {self.tmp}/tools/sleep 0.1\n')
        self.battery(charge, state)
        done = self.run_script('auto-update-launch.sh', self.state, '1765000000000', env={'MAINSTREAM_SUSPEND_LEVEL': '3'})
        self.assertEqual(done.returncode, 0)
        self.assertTrue(self.running())

    def battery(self, charge, state):
        self.ctl('battery.new', f'{charge} {state}\n')
        os.replace(self.stub / 'battery.new', self.stub / 'battery')

    def looks(self, more):
        seen = len(self.read('battery.looks').split())
        self.assertTrue(until(lambda: len(self.read('battery.looks').split()) >= seen + more, 20))

    def test_low_battery_ends_the_sleep_block_mid_run(self):
        self.ctl('pacman.live', '')
        self.battery_run(3, 2)
        self.looks(12)
        self.assertEqual(self.read('inhibit.ended'), '', 'sleep was allowed while pacman installed')
        (self.stub / 'pacman.live').unlink()
        self.assertTrue(until(lambda: self.read('inhibit.ended'), 10), 'kept awake on an empty battery')
        self.assertFalse((self.state / 'update.exit').exists())
        self.end_run(0)

    def test_failed_battery_readings_do_not_end_the_sleep_block(self):
        self.battery_run(94, 2)
        self.looks(2)
        self.battery(0, 2)
        self.looks(3)
        self.battery(94, 2)
        self.looks(3)
        # Unreadable for good: UPower calls it empty (3), or unknown (0) once it is gone.
        for state in (3, 0):
            self.battery(0, state)
            self.looks(12)
        self.assertEqual(self.read('inhibit.ended'), '', 'a failed reading ended the sleep block mid-run')
        self.end_run(0)
        self.assertTrue(until(lambda: self.read('inhibit.ended'), 15), 'the sleep block outlived the run')

    def test_run_over_before_its_pid_was_seen_does_not_hold_the_block(self):
        self.ctl('run.release', '')
        self.assertEqual(self.automatic_start().returncode, 0)
        # At most one more look at a run it caught alive, then the two that end it; waiting
        # out the pid file instead would take 15 seconds longer.
        self.assertTrue(until(lambda: self.read('inhibit.ended'), 12), 'waited for a pid file that had come and gone')


class PrecheckTests(Sandbox):
    def precheck(self, *args):
        done = self.run_script('auto-update-precheck.sh', *args)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(self.left_behind(), [])
        return done.stdout

    def left_behind(self):
        return [p.name for p in (self.tmp / 'run').iterdir()]

    def test_updates_waiting(self):
        self.ctl('checkupdates.rc', 0)
        self.ctl('checkupdates.out', 'firefox 1-1 -> 2-1\nlibfoo 3-1 -> 3-2\n\nvlc 1 -> 2\n')
        self.assertEqual(self.precheck(), 'updates=3\nrestart=0\nleftover=none\n')
        self.ctl('checkupdates.out', 'firefox 1-1 -> 2-1\nlinux 7.3.6 -> 7.3.7\n')
        self.assertEqual(self.precheck(), 'updates=2\nrestart=1\nleftover=none\n')
        self.assertEqual(self.read('timeout.log').splitlines()[0], '-k 10 120 checkupdates')

    def test_nothing_waiting_is_exit_2(self):
        self.ctl('checkupdates.rc', 2)
        self.assertEqual(self.precheck(), 'updates=0\nrestart=0\nleftover=none\n')

    def test_failure_is_unknown_not_nothing(self):
        for code in (1, 3, 127):
            with self.subTest(code=code):
                self.ctl('checkupdates.rc', code)
                self.ctl('checkupdates.out', 'half 1 -> 2\n')
                self.assertEqual(self.precheck(), 'updates=unknown\nrestart=unknown\nleftover=none\n')

    def test_hung_check_is_ended_with_everything_it_started(self):
        self.ctl('checkupdates.hang', '')
        began = time.time()
        self.assertEqual(self.precheck(), 'updates=unknown\nrestart=unknown\nleftover=none\n')
        self.assertLess(time.time() - began, 6)
        script, child = self.read('checkupdates.pids').split()
        self.assertTrue(until(lambda: not alive(script) and not alive(child), 3))

    def test_stopped_while_it_waits_takes_the_check_with_it(self):
        self.ctl('checkupdates.hang', '')
        self.ctl('timeout.patient', '')
        waiting = self.spawn('bash', str(self.scripts / 'auto-update-precheck.sh'))
        self.assertTrue(until(lambda: len(self.read('checkupdates.pids').split()) == 2))
        script, child = self.read('checkupdates.pids').split()
        self.assertEqual(len(self.left_behind()), 1)
        # The shell reloading ends whatever it was running.
        waiting.terminate()
        self.assertIsNotNone(until(lambda: waiting.poll() is not None or None, 5))
        self.assertTrue(until(lambda: not alive(script) and not alive(child), 5), 'the check was left running')
        self.assertEqual(self.left_behind(), [])

    def tools(self, system='one\n', helper='two\n'):
        clone = self.tmp / 'home/.cache/dots-hyprland'
        (clone / 'sdata/update').mkdir(parents=True, exist_ok=True)
        (clone / 'sdata/update/updatems-system').write_text('one\n')
        (clone / 'sdata/update/mainstream-update-helper').write_text('two\n')
        (self.sysroot / 'usr/local/bin/updatems-system').write_text(system)
        self.helper.write_text(helper)
        return clone

    def test_leftover(self):
        self.ctl('checkupdates.rc', 2)
        # No clone that has been applied: nothing can be left over.
        clone = self.tools(system='old\n')
        self.assertEqual(self.precheck('leftover'), 'leftover=none\n')
        (clone / '.updatems-applied-tag').write_text('v5.0\n')
        self.assertEqual(self.precheck('leftover'), 'leftover=system\n')
        self.assertEqual(self.precheck(), 'updates=0\nrestart=0\nleftover=system\n')
        self.tools(helper='old\n')
        self.assertEqual(self.precheck('leftover'), 'leftover=system\n')
        self.tools()
        self.assertEqual(self.precheck('leftover'), 'leftover=none\n')
        (self.sysroot / 'usr/local/bin/updatems-system').unlink()
        self.assertEqual(self.precheck('leftover'), 'leftover=system\n')

    def test_leftover_alone_asks_no_repository(self):
        self.assertEqual(self.precheck('leftover'), 'leftover=none\n')
        self.assertEqual(self.read('checkupdates.log'), '')


class BlockedTests(Sandbox):
    def setUp(self):
        super().setUp()
        self.state.mkdir(parents=True)
        self.pid_file = self.state / 'update.pid'
        self.dots_lock = self.tmp / 'home/.cache/dots-hyprland/.update-lock'
        self.dots_lock.parent.mkdir(parents=True)
        self.helper_lock = self.sysroot / 'run/lock/mainstream-update.lock'
        self.helper_lock.parent.mkdir(parents=True)
        (self.sysroot / 'var/lib/pacman').mkdir(parents=True)

    def blocked(self):
        done = self.run_script('update-blocked.sh', self.pid_file, self.dots_lock)
        return done.returncode, done.stdout

    def test_nothing_running(self):
        self.assertEqual(self.blocked(), (1, ''))
        # Asking must not leave the helper's lock file behind.
        self.assertFalse(self.helper_lock.exists())

    def test_usage_is_not_an_answer(self):
        self.assertEqual(self.run_script('update-blocked.sh').returncode, 2)
        self.assertEqual(self.run_script('update-blocked.sh', self.pid_file).returncode, 2)

    def test_update_run(self):
        self.assertEqual(self.page_start().returncode, 0)
        self.assertTrue(self.running())
        self.assertEqual(self.blocked(), (0, 'update\n'))
        self.end_run(0)
        self.assertTrue(until(lambda: not self.pid_file.exists()))
        self.assertEqual(self.blocked(), (1, ''))

    def test_dotfiles_update(self):
        holder = self.spawn('bash', '-c', 'exec -a exp-update sleep 30')
        self.dots_lock.write_text(f'{holder.pid}\n')
        self.assertTrue(until(lambda: 'exp-update' in Path(f'/proc/{holder.pid}/cmdline').read_text()))
        self.assertEqual(self.blocked(), (0, 'update\n'))
        holder.kill()
        holder.wait()
        self.assertEqual(self.blocked(), (1, ''))

    def test_package_manager(self):
        (self.sysroot / 'var/lib/pacman/db.lck').touch()
        # The lock alone can be left from a crash.
        self.assertEqual(self.blocked(), (1, ''))
        self.ctl('pacman.live', '')
        self.assertEqual(self.blocked(), (0, 'pacman\n'))
        (self.sysroot / 'var/lib/pacman/db.lck').unlink()
        self.assertEqual(self.blocked(), (1, ''))

    def test_helper_lock(self):
        # As on the system: root's file, which this account can read and not write.
        self.helper_lock.touch()
        self.helper_lock.chmod(0o444)
        self.helper_lock.parent.chmod(0o555)
        self.addCleanup(self.helper_lock.parent.chmod, 0o755)
        before = (self.helper_lock.stat().st_mtime_ns, self.helper_lock.stat().st_size)
        self.assertEqual(self.blocked(), (1, ''))
        with open(self.helper_lock) as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            self.assertEqual(self.blocked(), (0, 'helper\n'))
            fcntl.flock(held, fcntl.LOCK_UN)
            # Another check's hold is shared and blocks nobody.
            fcntl.flock(held, fcntl.LOCK_SH)
            self.assertEqual(self.blocked(), (1, ''))
        self.assertEqual(self.blocked(), (1, ''))
        self.assertEqual((self.helper_lock.stat().st_mtime_ns, self.helper_lock.stat().st_size), before)

    def test_check_does_not_keep_the_lock(self):
        self.helper_lock.touch()
        self.assertEqual(self.blocked(), (1, ''))
        with open(self.helper_lock) as wanted:
            fcntl.flock(wanted, fcntl.LOCK_EX | fcntl.LOCK_NB)


class NotifyTests(Sandbox):
    HEADS_UP = ('normal', 'default', 'Mainstream will update at 12:00 PM',
                "You can keep working while it runs. Mainstream won't restart your PC on its own.",
                'now=Update now', 'skip=Skip this one')

    def setUp(self):
        super().setUp()
        self.state.mkdir(parents=True)
        self.notice = self.state / 'auto-update.notice'
        # The notification server: this process, far older than any notice sent here.
        self.ctl('server.pid', os.getpid())

    def send(self, *args, notice=None, slot='1765000000000'):
        began = time.time()
        done = self.run_script('auto-update-notify.sh', self.notice if notice is None else notice, slot, *args)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertLess(time.time() - began, 3, 'sending waited on the notice')
        return done

    def events(self, pid=None):
        found = [json.loads(line) for line in self.read('notify.log').splitlines()]
        return [e for e in found if pid is None or e['pid'] == pid]

    def shown(self, count=1):
        self.assertTrue(until(lambda: len([e for e in self.events() if e['event'] == 'start']) >= count))
        return [e for e in self.events() if e['event'] == 'start'][count - 1]

    def waiter_of(self, start):
        return start['ppid']

    def test_heads_up_arguments_and_notice_file(self):
        self.send(*self.HEADS_UP)
        start = self.shown()
        self.assertEqual(start['argv'], ['-a', 'Mainstream updates', '-i', 'mainstream-update', '-u', 'normal',
                                         '-A', 'now=Update now', '-A', 'skip=Skip this one', '--',
                                         self.HEADS_UP[2], self.HEADS_UP[3]])
        self.assertEqual(start['comm'], 'notify-send')
        # INT has to reach it, and the folder's lock must not travel with it.
        self.assertFalse(start['int_ignored'])
        self.assertFalse(start['fd8'])
        # Its own session, so the shell reloading does not take the waiter along.
        self.assertNotEqual(start['sid'], os.getsid(0))
        self.assertEqual(start['sid'], self.waiter_of(start))
        self.assertTrue(until(self.notice.exists))
        self.assertEqual(self.notice.read_text(), f"{start['pid']} {start_tick(start['pid'])} 1765000000000\n")
        self.assertEqual([p.name for p in self.state.iterdir()], ['auto-update.notice'])

    def test_expire_0_and_critical(self):
        self.send('critical', '0', "Don't restart your PC yet", 'Body.', 'open=See what happened')
        self.assertEqual(self.shown()['argv'], ['-a', 'Mainstream updates', '-i', 'mainstream-update', '-u', 'critical',
                                                '-t', '0', '-A', 'open=See what happened', '--',
                                                "Don't restart your PC yet", 'Body.'])

    def test_button_reaches_the_shell_with_the_session_environment(self):
        self.ctl('qs.fail', 3)
        self.send(*self.HEADS_UP)
        start = self.shown()
        self.assertTrue(until(self.notice.exists))
        began = time.time()
        self.ctl('notify.answer', 'now')
        self.assertTrue(until(lambda: len(self.read('qs.log').splitlines()) == 4, 15))
        # Three calls found no shell; each was tried again about a second later.
        self.assertGreater(time.time() - began, 2.5)
        self.assertEqual(set(self.read('qs.log').splitlines()),
                         {f"-c ii ipc call autoUpdate act now 1765000000000|{self.tmp / 'run'}|from-the-session"})
        self.assertTrue(until(lambda: not alive(self.waiter_of(start))))
        self.assertEqual(len(self.read('qs.log').splitlines()), 4)
        self.assertFalse(self.notice.exists())
        self.assertFalse(Path(f"/proc/{start['pid']}").exists(), 'notify-send was left unreaped')

    def test_shell_that_never_answers_is_given_up_on(self):
        self.ctl('qs.fail', 50)
        self.send(*self.HEADS_UP)
        start = self.shown()
        self.ctl('notify.answer', 'skip')
        self.assertTrue(until(lambda: not alive(self.waiter_of(start)), 20))
        calls = self.read('qs.log').splitlines()
        self.assertEqual(len(calls), 10)
        self.assertTrue(all(call.startswith('-c ii ipc call autoUpdate act skip 1765000000000|') for call in calls))

    def test_dismissed_or_unknown_answer_calls_nothing(self):
        for answer in ('dismiss', 'bogus', 'now; rm -rf x'):
            with self.subTest(answer=answer):
                (self.stub / 'notify.log').unlink(missing_ok=True)
                self.send(*self.HEADS_UP)
                start = self.shown()
                self.assertTrue(until(self.notice.exists))
                self.ctl('notify.answer', answer)
                self.assertTrue(until(lambda: not alive(self.waiter_of(start))))
                self.assertEqual(self.read('qs.log'), '')
                self.assertFalse(self.notice.exists())

    def test_close(self):
        self.send(*self.HEADS_UP)
        start = self.shown()
        self.assertTrue(until(self.notice.exists))
        closed = self.run_script('auto-update-notify.sh', '--close', self.notice)
        self.assertEqual(closed.returncode, 0, closed.stderr)
        self.assertFalse(self.notice.exists())
        self.assertTrue(until(lambda: [e['event'] for e in self.events(start['pid'])] == ['start', 'SIGINT']))
        self.assertTrue(until(lambda: not alive(self.waiter_of(start)) and not Path(f"/proc/{start['pid']}").exists()))
        self.assertEqual(self.read('qs.log'), '')
        self.assertEqual([p.name for p in self.state.iterdir()], [])
        # Nothing left to close.
        self.assertEqual(self.run_script('auto-update-notify.sh', '--close', self.notice).returncode, 1)

    def test_close_after_the_server_restarted_does_not_close_by_number(self):
        self.send(*self.HEADS_UP)
        start = self.shown()
        self.assertTrue(until(self.notice.exists))
        time.sleep(0.05)
        newer = self.spawn('sleep', '30')
        self.ctl('server.pid', newer.pid)
        self.assertEqual(self.run_script('auto-update-notify.sh', '--close', self.notice).returncode, 0)
        self.assertTrue(until(lambda: [e['event'] for e in self.events(start['pid'])] == ['start', 'SIGTERM']))
        self.assertFalse(self.notice.exists())
        # No server at all is the same: nothing to ask to close.
        (self.stub / 'notify.log').unlink()
        (self.stub / 'server.pid').unlink()
        self.send(*self.HEADS_UP)
        start = self.shown()
        self.assertTrue(until(self.notice.exists))
        self.assertEqual(self.run_script('auto-update-notify.sh', '--close', self.notice).returncode, 0)
        self.assertTrue(until(lambda: [e['event'] for e in self.events(start['pid'])] == ['start', 'SIGTERM']))
        # A bus that cannot be asked proves nothing, so the notice is closed the usual way.
        (self.stub / 'notify.log').unlink()
        self.ctl('bus.down', '')
        self.send(*self.HEADS_UP)
        start = self.shown()
        self.assertTrue(until(self.notice.exists))
        self.assertEqual(self.run_script('auto-update-notify.sh', '--close', self.notice).returncode, 0)
        self.assertTrue(until(lambda: [e['event'] for e in self.events(start['pid'])] == ['start', 'SIGINT']))

    def test_close_works_when_the_sender_was_started_with_int_ignored(self):
        with open(self.tmp / 'stdout', 'w') as out:
            done = subprocess.run(['bash', str(self.scripts / 'auto-update-notify.sh'), str(self.notice), '7', *self.HEADS_UP],
                                  env=self.env, stdin=subprocess.DEVNULL, stdout=out, stderr=out,
                                  preexec_fn=lambda: signal.signal(signal.SIGINT, signal.SIG_IGN))
        self.assertEqual(done.returncode, 0)
        start = self.shown()
        self.assertFalse(start['int_ignored'], 'notify-send would never hear the request to close')
        self.assertTrue(until(self.notice.exists))
        self.assertEqual(self.run_script('auto-update-notify.sh', '--close', self.notice).returncode, 0)
        self.assertTrue(until(lambda: [e['event'] for e in self.events(start['pid'])] == ['start', 'SIGINT']))
        self.assertTrue(until(lambda: not alive(self.waiter_of(start))))

    def test_close_never_signals_a_stranger(self):
        stranger = self.spawn('sleep', '30')
        time.sleep(0.1)
        self.send(*self.HEADS_UP, notice=self.state / 'other.notice')
        start = self.shown()
        self.assertTrue(until((self.state / 'other.notice').exists))
        cases = {
            'the number passed on to another process': f'{stranger.pid} {start_tick(stranger.pid)} 5\n',
            'the right number, another start': f"{start['pid']} {int(start_tick(start['pid'])) + 1} 5\n",
            'nobody': '999999999 12 5\n',
            'not numbers': 'abc def 5\n',
            'a negative number': f"-{start['pid']} {start_tick(start['pid'])} 5\n",
            'empty': '',
        }
        for what, record in cases.items():
            with self.subTest(what):
                self.notice.write_text(record)
                self.assertEqual(self.run_script('auto-update-notify.sh', '--close', self.notice).returncode, 1)
                self.assertFalse(self.notice.exists(), 'a stale notice file was left')
        time.sleep(0.3)
        self.assertIsNone(stranger.poll(), 'a process that is not the notice was signaled')
        self.assertEqual([e['event'] for e in self.events(start['pid'])], ['start'])
        self.assertTrue(alive(start['pid']))

    def test_sending_again_replaces_the_open_notice(self):
        self.send(*self.HEADS_UP, slot='1')
        first = self.shown()
        self.assertTrue(until(self.notice.exists))
        self.send(*self.HEADS_UP, slot='2')
        second = self.shown(2)
        self.assertTrue(until(lambda: [e['event'] for e in self.events(first['pid'])] == ['start', 'SIGINT']))
        self.assertTrue(until(lambda: not alive(self.waiter_of(first))))
        # The first notice ending must not take the second one's record with it.
        self.assertEqual(self.notice.read_text(), f"{second['pid']} {start_tick(second['pid'])} 2\n")
        self.assertTrue(alive(second['pid']))
        self.ctl('notify.answer', 'skip')
        self.assertTrue(until(lambda: self.read('qs.log')))
        self.assertEqual(self.read('qs.log').split('|')[0], '-c ii ipc call autoUpdate act skip 2')

    def test_notice_without_buttons(self):
        # Nothing to wait for and nothing to close later.
        self.send('normal', 'default', 'Mainstream is up to date', 'Packages updated: 12', notice='-')
        start = self.shown()
        self.assertEqual(start['argv'], ['-a', 'Mainstream updates', '-i', 'mainstream-update', '-u', 'normal',
                                         '--', 'Mainstream is up to date', 'Packages updated: 12'])
        self.assertTrue(until(lambda: not alive(self.waiter_of(start))))
        self.assertEqual([p.name for p in self.state.iterdir()], [])
        # With a file it stays closable, so it is waited on.
        self.send('normal', 'default', 'The update is taking longer than usual', '')
        start = self.shown(2)
        self.assertEqual(start['argv'], ['-a', 'Mainstream updates', '-i', 'mainstream-update', '-u', 'normal',
                                         '-w', '--', 'The update is taking longer than usual'])
        self.assertTrue(until(self.notice.exists))
        self.assertEqual(self.run_script('auto-update-notify.sh', '--close', self.notice).returncode, 0)
        self.assertTrue(until(lambda: not alive(self.waiter_of(start))))

    def test_waiter_stopped_from_outside_takes_the_notice_down(self):
        self.send(*self.HEADS_UP)
        start = self.shown()
        self.assertTrue(until(self.notice.exists))
        os.kill(self.waiter_of(start), signal.SIGTERM)
        self.assertTrue(until(lambda: [e['event'] for e in self.events(start['pid'])] == ['start', 'SIGTERM']))
        self.assertTrue(until(lambda: not alive(self.waiter_of(start))))
        self.assertFalse(self.notice.exists())
        self.assertEqual(self.read('qs.log'), '')

    def test_usage(self):
        for args in ((), ('file',), ('file', 'slot', 'loud', 'default', 'T', 'B'), ('file', 'slot', 'normal', '20000', 'T', 'B'),
                     ('file', 'slot', 'normal', 'default', 'T', 'B', 'nolabel'), ('--close',), ('--close', '-'),
                     ('--close', 'a', 'b')):
            with self.subTest(args=args):
                self.assertEqual(self.run_script('auto-update-notify.sh', *args).returncode, 2)
        time.sleep(0.3)
        self.assertEqual(self.read('notify.log'), '')


class SyntaxTests(unittest.TestCase):
    def test_bash_n(self):
        for script in sorted(SCRIPTS.glob('*.sh')):
            with self.subTest(script=script.name):
                self.assertEqual(subprocess.run(['bash', '-n', str(script)], capture_output=True).returncode, 0)

    def test_shellcheck_when_installed(self):
        shellcheck = shutil.which('shellcheck')
        if not shellcheck:
            self.skipTest('shellcheck is not installed')
        names = ['run-detached.sh', 'auto-update-result.sh', 'auto-update-launch.sh', 'auto-update-precheck.sh',
                 'update-blocked.sh', 'auto-update-notify.sh']
        done = subprocess.run([shellcheck, '-x', '-S', 'warning', *(str(SCRIPTS / name) for name in names)], capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stdout)


if __name__ == '__main__':
    unittest.main()
