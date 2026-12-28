#!/usr/bin/env python3
"""Whose password the password prompt asks for.

The shipped rule makes polkit offer only the administrator who is asking. For the rest this
runs the real service and prompt in Quickshell, offscreen, inside bubblewrap: a bus of its own
with a made-up polkit on it, made-up accounts, and a stand-in over polkit's helper. Nothing
reaches this PC's polkit. Skipped when qs, bwrap or the D-Bus tools are not installed.
"""
from pathlib import Path
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

import qs_harness
from qs_harness import QS, REAL, ROOT

RULE = ROOT / 'sdata/polkit/50-admin-self.rules'
HELPER = Path('/usr/lib/polkit-1/polkit-agent-helper-1')
SOCKETS = Path('/run/polkit')
STAND_IN = '''#!/usr/bin/bash
# stand-in for the test: says yes to one word and touches nothing
read -r cookie
echo "$1 $cookie" >> "$TEST_LOG/asked"
echo "PAM_PROMPT_ECHO_OFF Password: "
read -r answer || exit 1
[[ $answer == right ]] && echo SUCCESS || echo FAILURE
'''
# Each request: the accounts polkit offers, in its order, and what is typed (None cancels).
REQUESTS = {
    'only-me': (['me'], ['right']),
    'wrong-first': (['me'], ['no', 'right']),
    'cancelled': (['me'], [None]),
    'before-the-rule': (['anna', 'me'], ['no', 'right']),
    'only-anna': (['anna'], ['no', 'right']),
    'two-others': (['anna', 'ben'], ['right']),
}

DRIVER = '''import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.ii.polkit

ShellRoot {
    id: t
    readonly property var requests: JSON.parse(Quickshell.env("TEST_REQUESTS"))
    property int checks: 0
    property int typed: 0
    property string last: ""
    function all(item, wants, found = []) {
        if (!item) return found;
        if (wants(item)) found.push(item);
        for (const child of item.children ?? []) all(child, wants, found);
        return found;
    }
    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 700
        Loader {
            id: prompt
            anchors.fill: parent
            active: PolkitService.active
            sourceComponent: PolkitContent {}
        }
    }
    // The shipped rule, given an administrator and a standard account the way polkit does it.
    FileView {
        path: Quickshell.env("TEST_RULE")
        onLoaded: {
            const rules = [];
            new Function("polkit", text())({ addAdminRule: rule => rules.push(rule) });
            const offers = groups => rules.map(rule => rule({ id: "some.action" }, { user: "me", isInGroup: group => groups.includes(group) }));
            console.log("TEST RULE " + JSON.stringify([offers(["me", "wheel"]), offers(["me"]).map(offer => offer ?? null)]));
        }
    }
    Timer {
        interval: 400
        running: true
        repeat: true
        onTriggered: {
            const flow = PolkitService.flow;
            if (!prompt.item || !flow || !flow.isResponseRequired) return;
            const name = flow.message;
            if (name !== t.last) { t.last = name; t.typed = 0; }
            const box = t.all(prompt.item, i => typeof i.echoMode === "number" && typeof i.insert === "function")[0];
            const lines = t.all(prompt.item, i => i.visible && typeof i.text === "string" && i.text.startsWith("Enter the password"));
            t.checks++;
            console.log("TEST SAW " + JSON.stringify([name, lines.map(i => i.text).join("|"), box.enabled, box.text, box.placeholderText]));
            const answer = t.requests[name][1][t.typed++];
            if (answer === null) return PolkitService.cancel();
            box.text = answer;
            box.accepted();
        }
    }
    Timer {
        interval: 200
        running: true
        repeat: true
        onTriggered: if (Quickshell.env("TEST_LOG") && done.text().trim() === "done") {
            console.log("TEST DONE checks=" + t.checks + " ");
            Qt.quit();
        }
    }
    FileView {
        id: done
        path: Quickshell.env("TEST_LOG") + "/done"
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
    }
}
'''


def inside(folder):
    """In the sandbox: polkit's part, then the shell's."""
    if HELPER.read_text() != STAND_IN or any(SOCKETS.iterdir()) or os.path.exists('/run/dbus/system_bus_socket'):
        raise SystemExit("this PC's polkit is still reachable; nothing was started")
    import dbus
    import dbus.mainloop.glib
    import dbus.service
    from gi.repository import GLib

    log = folder / 'log'
    address = f'unix:path={folder}/bus'
    (folder / 'bus.conf').write_text(
        '<busconfig><type>custom</type><listen>' + address + '</listen><auth>EXTERNAL</auth>'
        '<policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/>'
        '<allow own="*"/></policy></busconfig>')
    daemon = subprocess.Popen(['dbus-daemon', f'--config-file={folder}/bus.conf', '--nofork', '--print-address'],
                              stdout=subprocess.PIPE)
    daemon.stdout.readline()
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.bus.BusConnection(address)
    loop = GLib.MainLoop()
    name = 'org.freedesktop.PolicyKit1'
    uids = {line.split(':')[0]: int(line.split(':')[2]) for line in Path('/etc/passwd').read_text().splitlines()}
    results = {}

    class Polkit(dbus.service.Object):
        @dbus.service.method(name + '.Authority', in_signature='(sa{sv})ss', sender_keyword='sender')
        def RegisterAuthenticationAgent(self, _subject, _locale, path, sender=None):
            agent = dbus.Interface(bus.get_object(sender, path, introspect=False), name + '.AuthenticationAgent')
            waiting = list(REQUESTS)

            def ask():
                if not waiting:
                    (log / 'results').write_text(json.dumps(results))
                    (log / 'done').write_text('done\n')
                    return
                case = waiting.pop(0)
                who = dbus.Array([dbus.Struct(('unix-user', dbus.Dictionary({'uid': dbus.UInt32(uids[n])}, signature='sv')))
                                  for n in REQUESTS[case][0]], signature='(sa{sv})')

                def answered(*error):
                    results[case] = 'refused' if error else 'allowed'
                    GLib.timeout_add(100, ask)
                agent.BeginAuthentication('test.' + case, case, '', dbus.Dictionary({}, signature='ss'), case, who,
                                          reply_handler=answered, error_handler=answered, timeout=20)
            GLib.timeout_add(1000, ask)

        @dbus.service.method(name + '.Authority', in_signature='(sa{sv})s')
        def UnregisterAuthenticationAgent(self, _subject, _path):
            pass

        @dbus.service.method('org.freedesktop.DBus.Properties', in_signature='s', out_signature='a{sv}')
        def GetAll(self, _interface):
            return {'BackendName': 'test', 'BackendVersion': '1', 'BackendFeatures': dbus.UInt32(0)}

    # Held until the end; the bus goes with the sandbox.
    kept = dbus.service.BusName(name, bus), Polkit(bus, '/org/freedesktop/PolicyKit1/Authority')
    env = {**json.loads((folder / 'env.json').read_text()), 'DBUS_SYSTEM_BUS_ADDRESS': address}
    with open(log / 'shell', 'w') as said:
        shell = subprocess.Popen([QS, '-p', str(folder / 'quickshell/ii/polkittest.qml')], env=env,
                                 stdin=subprocess.DEVNULL, stdout=said, stderr=subprocess.STDOUT)
        GLib.child_watch_add(GLib.PRIORITY_DEFAULT, shell.pid, lambda _pid, status: (
            (log / 'status').write_text(str(status)), loop.quit()))
        GLib.timeout_add_seconds(40, loop.quit)
        loop.run()
    del kept


def missing():
    try:
        import dbus  # noqa: F401
        from gi.repository import GLib  # noqa: F401
    except ImportError:
        return 'the D-Bus modules for Python are not installed'
    for tool in ('bwrap', 'dbus-daemon'):
        if not shutil.which(tool):
            return f'{tool} is not installed'
    if not QS or not HELPER.exists() or not SOCKETS.is_dir():
        return 'Quickshell (qs) or polkit is not installed'
    return ''


@unittest.skipIf(missing(), missing())
class PolkitPromptTest(unittest.TestCase):
    maxDiff = None

    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory(prefix='polkit-prompt-')
        cls.addClassCleanup(tmp.cleanup)
        base = Path(tmp.name)
        tree = qs_harness.copy_shell(base)
        (tree / 'polkittest.qml').write_text(DRIVER)
        refuse = '#!/bin/bash\nexit 1\n'
        bin_dir = qs_harness.build_bin(base, REAL, dict.fromkeys(
            ['hyprctl', 'sudo', 'pkexec', 'run0', 'systemctl', 'notify-send', 'busctl', 'gsettings', 'qs', 'loginctl'],
            refuse), guarded=('sudo', 'pkexec', 'run0'))
        for folder in ('home', 'log'):
            (base / folder).mkdir()
        (base / 'home/run').mkdir(mode=0o700)
        uid = os.getuid()
        (base / 'passwd').write_text(f'root:x:0:0::/root:/bin/sh\nme:x:{uid}:{uid}:Me:/home:/bin/sh\n'
                                     f'anna:x:{uid + 1}:{uid}:Anna:/home:/bin/sh\nben:x:{uid + 2}:{uid}::/home:/bin/sh\n')
        (base / 'nsswitch.conf').write_text('passwd: files\ngroup: files\n')
        qs_harness.executable(base / 'helper', STAND_IN)
        (base / 'env.json').write_text(json.dumps(qs_harness.sealed_env(
            bin_dir, base / 'home', base / 'home/run', USER='me', TEST_LOG=str(base / 'log'),
            TEST_REQUESTS=json.dumps(REQUESTS), TEST_RULE=str(RULE))))
        with open(base / 'log/sandbox', 'w') as said:
            subprocess.run(['bwrap', '--unshare-net', '--unshare-pid', '--die-with-parent', '--ro-bind', '/', '/', '--dev', '/dev', '--proc', '/proc',
                            '--bind', str(base), str(base), '--tmpfs', str(SOCKETS), '--tmpfs', '/run/dbus',
                            '--ro-bind', str(base / 'helper'), str(HELPER),
                            '--ro-bind', str(base / 'passwd'), '/etc/passwd',
                            '--ro-bind', str(base / 'nsswitch.conf'), '/etc/nsswitch.conf',
                            sys.executable, '-B', str(Path(__file__).resolve()), '--inside', str(base)],
                           env={'PATH': '/usr/bin', 'HOME': str(base / 'home')}, stdin=subprocess.DEVNULL,
                           stdout=said, stderr=subprocess.STDOUT, timeout=60, check=False)
        cls.log = {name: (base / 'log' / name).read_text() if (base / 'log' / name).exists() else ''
                   for name in ('sandbox', 'shell', 'asked', 'results', 'status')}
        lines, cls.problems, _ = qs_harness.read_run(cls.log['shell'], 'TEST DONE', re.compile(r'PolkitService|PolkitContent|polkittest'))
        cls.saw = {}
        cls.rule = [json.loads(line.split('TEST RULE ', 1)[1]) for line in lines if 'TEST RULE ' in line]
        for line in lines:
            if 'TEST SAW ' in line:
                case, *seen = json.loads(line.split('TEST SAW ', 1)[1])
                cls.saw.setdefault(case, []).append(seen)

    def asked(self, case):
        """The accounts the helper was started for, in order."""
        return [line.split()[0] for line in self.log['asked'].splitlines() if line.split()[1] == case]

    def test_every_request_ends_and_the_shell_lives(self):
        self.assertEqual(self.log['sandbox'], '')
        self.assertEqual(self.problems, [])
        self.assertEqual(self.log['status'], '0')
        self.assertEqual(json.loads(self.log['results']),
                         {case: 'refused' if case == 'cancelled' else 'allowed' for case in REQUESTS})

    def test_polkit_offers_the_administrator_who_asks(self):
        """A standard account's request still goes to polkit's own rule, the next one."""
        self.assertEqual(self.rule, [[[['unix-user:me']], [None]]])
        self.assertLess(RULE.name, '50-default.rules')
        entry = f'sdata/polkit/{RULE.name}|/usr/share/polkit-1/rules.d/{RULE.name}"'
        self.assertIn(entry, (ROOT / 'sdata/update/updatems-system').read_text())
        self.assertIn(f'/usr/share/polkit-1/rules.d/{RULE.name}\n', (ROOT / 'sdata/subcmd-install/2.setups.sh').read_text())

    def test_the_signed_in_account_is_asked(self):
        ready = ['', True, '', 'Password']
        for case, times in (('only-me', 1), ('wrong-first', 2), ('cancelled', 1)):
            with self.subTest(case=case):
                self.assertEqual(self.saw.get(case), [ready] * times)
                self.assertEqual(set(self.asked(case)), {'me'})

    def test_another_account_is_named(self):
        ready = ['Enter the password for anna.', True, '', 'Password']
        # A login that is started and given up counts as a wrong password for that account.
        for case, times in (('only-anna', 2), ('two-others', 1), ('before-the-rule', 2)):
            with self.subTest(case=case):
                self.assertEqual(self.saw.get(case), [ready] * times)
                self.assertEqual(set(self.asked(case)), {'anna'})


if __name__ == '__main__':
    if sys.argv[1:2] == ['--inside']:
        inside(Path(sys.argv[2]))
    else:
        unittest.main()
