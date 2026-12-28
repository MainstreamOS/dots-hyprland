#!/usr/bin/env python3
"""Regression tests for phone-wake silent notifications, reactive alert suppression,
IslandState message-list emptying, traditional-bar automaticAlerts=false, what the Island
shows moving to pop-ups on a screen without it, and only a low battery warning showing over a
fullscreen window.
Also finding the window of the app a notification came from.

Runs the real Notifications.qml and IslandState.qml services inside an offscreen
Quickshell instance wired to a private, empty, test-owned dbus-daemon socket in a
temporary directory (never touching the live session or system D-Bus) and a sealed
PATH of stand-ins via qs_harness.
"""
from pathlib import Path
import json
import os
import re
import shutil
import subprocess
import tempfile
import textwrap
import time
import unittest

import qs_harness
from qs_harness import QS, REAL

DBUS_DAEMON = shutil.which('dbus-daemon', path='/usr/bin:/usr/local/bin')
try:
    import dbus
except ImportError:
    dbus = None

# Never allowed to run for real inside a test; stand-ins log to ctl/refused.log and fail.
REFUSED = ['sudo', 'pkexec', 'run0', 'su', 'systemctl', 'iw', 'gsettings', 'kwriteconfig6',
           'notify-send', 'dbus-send', 'busctl', 'quickshell', 'qs', 'pkill', 'pgrep',
           'loginctl', 'flock', 'setsid', 'systemd-inhibit', 'pacman', 'checkupdates']
# Background probes started by unrelated shell singletons; return cleanly with no output.
QUIET = ['hyprctl', 'nmcli', 'curl', 'xdg-open', 'pacman-conf', 'which', 'python3', 'fc-list',
         'jq', 'upower', 'git', 'pidof', 'cava', 'lscpu', 'ddcutil', 'brightnessctl',
         'nvidia-smi', 'lspci', 'intel_gpu_top', 'pw-play', 'paplay', 'ffplay', 'wpctl',
         'pactl', 'setxkbmap', 'id', 'df']

WATCHED = re.compile(r'notiftest|Notifications\.qml|IslandState\.qml|IslandPhoneHistory|IslandNotificationPolicy')
EXPECTED = re.compile(r'Read of .* failed: File does not exist')

REFUSED_SCRIPT = textwrap.dedent('''\
    #!/usr/bin/env bash
    printf '%s %s\\n' "$(basename "$0")" "$*" >> "${TEST_CTL:?}/refused.log"
    exit 1
''')
QUIET_SCRIPT = '#!/usr/bin/env bash\nexit 0\n'

NOTIFICATION_IMAGE_CACHE_STUB = textwrap.dedent('''\
    pragma Singleton
    import Quickshell

    Singleton {
        signal stored(int notificationId, string original, string cached)
        function store(notificationId, source, hash) {}
        function prune(keep) {}
        function historySource(image, hash) { return image || ""; }
    }
''')

DRIVER_QML = textwrap.dedent('''\
    import QtQuick
    import Quickshell
    import Quickshell.Io
    import qs
    import qs.services
    import qs.modules.common
    import qs.modules.ii.notificationPopup

    ShellRoot {
        id: t

        FloatingWindow {
            visible: true
            implicitWidth: 400
            implicitHeight: 600
            // Clear of the pointer, which would keep a card up.
            PhoneAlertStack { id: stack; y: 300; width: 400 }
        }

        readonly property string ctl: Quickshell.env("TEST_CTL") || ""
        property int seq: 0
        property int checks: 0
        property bool readyWritten: false
        property bool quitting: false
        property var notifyEvents: []
        property var messageReceivedEvents: []
        property var messageReceivedTimes: []

        function emitJson(tag, payload) {
            console.log(`TEST ${tag} ${JSON.stringify(payload)}`);
        }

        Connections {
            target: Notifications
            function onNotify(notification) {
                t.notifyEvents = t.notifyEvents.concat([{
                    notificationId: notification?.notificationId ?? -1,
                    summary: notification?.summary ?? "",
                    body: notification?.body ?? "",
                    phoneKey: notification?.phoneKey ?? "",
                    islandPanel: notification?.islandPanel ?? "",
                    suppressAlert: !!notification?.suppressAlert,
                }]);
            }
        }

        Connections {
            target: IslandState
            function onMessageReceived(id) {
                t.messageReceivedEvents = t.messageReceivedEvents.concat([String(id || "")]);
                t.messageReceivedTimes = t.messageReceivedTimes.concat([Number(IslandState.messages[0]?.time || 0)]);
            }
        }

        function snapshot() {
            return {
                barIsIsland: Appearance.sizes.barIsIsland,
                automaticAlerts: Config.options.bar.island.automaticAlerts,
                phoneIntegration: Config.options.bar.island.phoneIntegration,
                popupInhibited: Notifications.popupInhibited,
                list: Notifications.list.map(n => ({
                    notificationId: n.notificationId,
                    dbusId: n.notification?.id ?? -1,
                    hasLiveNotification: !!n.notification,
                    summary: n.summary,
                    body: n.body,
                    sourceApp: n.sourceApp,
                    phoneKey: n.phoneKey,
                    phoneOrigin: n.phoneOrigin,
                    islandPanel: n.islandPanel,
                    popup: n.popup,
                    suppressAlert: n.suppressAlert,
                    phoneSilenced: n.phoneSilenced,
                    phoneCardOwned: n.phoneCardOwned,
                    islandOwned: n.islandOwned,
                })),
                popupList: Notifications.popupList.map(n => ({
                    notificationId: n.notificationId,
                    summary: n.summary,
                    body: n.body,
                    islandPanel: n.islandPanel,
                })),
                notifyEvents: t.notifyEvents,
                unread: Notifications.unread,
                stack: { calls: stack.calls.length, cards: stack.hasCards },
                island: {
                    enabled: IslandState.enabled,
                    alertOpen: IslandState.alertOpen,
                    selected: IslandState.selected,
                    lastMessage: IslandState.lastMessage,
                    callAvailable: IslandState.callAvailable,
                    textAvailable: IslandState.textAvailable,
                    callsCount: IslandState.calls.length,
                    messages: IslandState.messages.map(m => ({
                        id: m.id,
                        name: m.name,
                        body: m.body,
                        live: m.live !== false,
                        mirrored: !!m.mirrored,
                    })),
                    recentMessagesCount: IslandState.recentMessages.length,
                    messageReceivedEvents: t.messageReceivedEvents,
                    messageReceivedTimes: t.messageReceivedTimes,
                },
            };
        }

        function handleCommand(cmd) {
            t.checks += 1;
            if (cmd.op === "configure") {
                if (cmd.barMode !== undefined) {
                    Config.options.bar.mode = cmd.barMode;
                    Config.options.bar.cornerStyle = cmd.barMode === "island" ? 4 : 0;
                    Config.options.bar.vertical = false;
                }
                if (cmd.phoneIntegration !== undefined)
                    Config.options.bar.island.phoneIntegration = cmd.phoneIntegration;
                if (cmd.automaticAlerts !== undefined)
                    Config.options.bar.island.automaticAlerts = cmd.automaticAlerts;
                Config.options.bar.island.showMessage = cmd.showMessage ?? true;
                Config.options.bar.island.alertSeconds = 3;
                Config.options.bar.island.desktopNotifications = cmd.desktopNotifications ?? true;
                Config.options.bar.screenList = cmd.screenList ?? [];
                Config.options.notifications.forceMonitor.enable = !!cmd.popupsOn;
                Config.options.notifications.forceMonitor.name = cmd.popupsOn ?? "";
                GlobalStates.barOpen = cmd.barOpen ?? true;
                HyprlandData.testFullscreen = cmd.fullscreen ?? false;
                if (cmd.phoneConnected) {
                    Phone.devices = [{
                        id: "dev1",
                        name: "Test Phone",
                        reachable: true,
                        plugins: ["kdeconnect_telephony", "kdeconnect_sms"],
                    }];
                }
                GlobalStates.sidebarRightOpen = false;
                Notifications.silent = false;
                IslandState.alertOpen = false;
                return { ok: true, state: t.snapshot() };
            }
            if (cmd.op === "reset") {
                Notifications.discardAllNotifications();
                Notifications.unread = 0;
                t.notifyEvents = [];
                t.messageReceivedEvents = [];
                t.messageReceivedTimes = [];
                IslandState.alertOpen = false;
                IslandState.lastCall = "";
                IslandState.lastMessage = "";
                IslandState.lastMessageEntry = null;
                IslandState.seenMessageKeys = [];
                IslandState.seenMessageEntries = [];
                IslandPhoneHistory.clearMessages();
                IslandPhoneHistory.clearCalls();
                IslandPhoneHistory.seenMessages = [];
                IslandPhoneHistory.messagesClearedAt = 0;
                return { ok: true, state: t.snapshot() };
            }
            if (cmd.op === "screen") {
                if (cmd.fullscreen !== undefined) HyprlandData.testFullscreen = cmd.fullscreen;
                if (cmd.barOpen !== undefined) GlobalStates.barOpen = cmd.barOpen;
                if (cmd.replying !== undefined) stack.replyingCards = cmd.replying ? 1 : 0;
                return { ok: true, state: t.snapshot() };
            }
            if (cmd.op === "iphone") {
                PhoneCalls.notifications = cmd.notifications ?? [];
                PhoneCalls.messages = cmd.messages ?? [];
                return { ok: true, state: t.snapshot() };
            }
            if (cmd.op === "battery") {
                Config.options.sounds.battery = false;
                Config.options.battery.full = 95;
                Config.options.battery.testCharging = !!cmd.charging;
                Config.options.battery.testPercentage = cmd.percentage;
                Config.options.battery.testMode = true;
                return { ok: true, state: { low: Battery.isLow, critical: Battery.isCritical } };
            }
            if (cmd.op === "hold") {
                Notifications.popupList.forEach(n => Notifications.cancelTimeout(n.notificationId));
                return { ok: true, state: t.snapshot() };
            }
            if (cmd.op === "window") {
                HyprlandData.windowList = cmd.classes.map((name, i) => ({ address: "0x" + i, class: name, initialClass: name, title: "" }));
                const found = Notifications.findWindowForNotification(Notifications.list.find(n => n.appName === cmd.app));
                return { ok: true, state: found?.class ?? "" };
            }
            if (cmd.op === "clearAlertOpen") {
                IslandState.alertOpen = false;
                return { ok: true, state: t.snapshot() };
            }
            if (cmd.op === "backdateNotif") {
                const target = Notifications.list.find(n => n.phoneKey === cmd.phoneKey || n.summary === cmd.summary);
                if (target) target.time = Number(cmd.time);
                return { ok: !!target, state: t.snapshot() };
            }
            if (cmd.op === "snapshot") {
                return { ok: true, state: t.snapshot() };
            }
            if (cmd.op === "quit") {
                t.quitting = true;
                console.log(`TEST DONE phone-notif-silent checks=${t.checks} failures=0`);
                quitTimer.start();
                return { ok: true };
            }
            return { ok: false, error: `unknown op ${cmd.op}` };
        }

        Timer {
            id: quitTimer
            interval: 10
            onTriggered: Qt.quit()
        }

        Timer {
            interval: 15
            repeat: true
            running: !t.quitting
            onTriggered: {
                if (!t.readyWritten) {
                    if (Config.ready && Notifications.historyReady && IslandPhoneHistory.ready) {
                        t.readyWritten = true;
                        t.emitJson("READY", { ready: true });
                    }
                    return;
                }
                const nextSeq = t.seq + 1;
                const req = new XMLHttpRequest();
                req.open("GET", `file://${t.ctl}/cmd.${nextSeq}.json`, false);
                try {
                    req.send();
                } catch (_) {
                    return;
                }
                if (!req.responseText)
                    return;
                let cmd;
                try {
                    cmd = JSON.parse(req.responseText);
                } catch (_) {
                    return;
                }
                t.seq = nextSeq;
                let result;
                try {
                    result = t.handleCommand(cmd);
                } catch (e) {
                    result = { ok: false, error: String(e) };
                }
                t.emitJson(`RES ${nextSeq}`, result);
            }
        }

        Timer {
            interval: 45000
            running: true
            onTriggered: {
                console.log("TEST FAIL phone-notif-silent: driver timed out");
                Qt.quit();
            }
        }
    }
''')


def fdo_hints(raw):
    """Convert Python dict to dbus.Dictionary(signature='sv') with strict types."""
    out = dbus.Dictionary({}, signature='sv')
    for k, v in raw.items():
        if isinstance(v, bool):
            out[dbus.String(k)] = dbus.Boolean(v)
        elif isinstance(v, int):
            out[dbus.String(k)] = dbus.Int64(v)
        else:
            out[dbus.String(k)] = dbus.String(v)
    return out


@unittest.skipUnless(QS and DBUS_DAEMON and dbus,
                     'Requires Quickshell (qs), dbus-daemon, and python-dbus')
class PhoneNotifSilentTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='phone-notif-')
        cls.base = Path(cls.tmp.name)
        cls.tree = qs_harness.copy_shell(cls.base)
        (cls.tree / 'services/NotificationImageCache.qml').write_text(NOTIFICATION_IMAGE_CACHE_STUB)
        (cls.tree / 'notiftest.qml').write_text(DRIVER_QML)
        # There are no windows here, so the test says when one is fullscreen, or on which screen.
        hypr = cls.tree / 'services/settings/HyprlandData.qml'
        head = 'function activeWorkspaceHasFullscreen(monitorName = "") {'
        text = hypr.read_text()
        if text.count(head) != 1:
            raise RuntimeError('HyprlandData.qml changed; nothing was started')
        hypr.write_text(text.replace(head, f'property var testFullscreen: false\n    {head}\n'
                                           '        if (root.testFullscreen === true || (monitorName && root.testFullscreen === monitorName)) return true;'))

        stand_ins = {**dict.fromkeys(REFUSED, REFUSED_SCRIPT),
                     **dict.fromkeys(QUIET, QUIET_SCRIPT),
                     # Only the battery's own notices reach the test's notification server.
                     'notify-send': '#!/bin/bash\n[[ "$1" != *attery* ]] || exec /usr/bin/notify-send "$@"\n' + REFUSED_SCRIPT}
        cls.bin = qs_harness.build_bin(cls.base, REAL, stand_ins, guarded=REFUSED)

        cls.place = cls.base / 'runenv'
        for sub in ('home', 'config/illogical-impulse', 'state', 'cache', 'data', 'run', 'ctl'):
            (cls.place / sub).mkdir(parents=True)
        (cls.place / 'run').chmod(0o700)
        cls.ctl = cls.place / 'ctl'
        apps = cls.place / 'data/applications'
        apps.mkdir()
        for name, wm_class in (('OBS Studio', 'obs'), ('DaVinci Resolve', 'resolve')):
            (apps / f'test-{wm_class}.desktop').write_text(
                f'[Desktop Entry]\nType=Application\nName={name}\nExec=/usr/bin/true\nStartupWMClass={wm_class}\n')
        (cls.place / 'config/illogical-impulse/config.json').write_text(json.dumps({
            'bar': {
                'mode': 'bar',
                'cornerStyle': 0,
                'vertical': False,
                'island': {
                    'phoneIntegration': True,
                    'automaticAlerts': True,
                },
            },
        }) + '\n')

        # Private, empty session bus strictly inside our temp directory.
        sock = cls.base / 'bus'
        cls.dbus_proc = subprocess.Popen(
            [DBUS_DAEMON, '--session', f'--address=unix:path={sock}',
             '--nofork', '--nopidfile', '--print-address'],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        cls.bus_address = cls.dbus_proc.stdout.readline().strip()
        if not cls.bus_address or str(cls.base) not in cls.bus_address:
            raise RuntimeError(f'Private dbus-daemon failed to start cleanly: {cls.bus_address!r}')
        if cls.bus_address == os.environ.get('DBUS_SESSION_BUS_ADDRESS'):
            raise RuntimeError('Refusing to connect to live session bus')

        env = qs_harness.sealed_env(
            cls.bin, cls.place / 'home', cls.place / 'run', xdg=cls.place,
            DBUS_SESSION_BUS_ADDRESS=cls.bus_address,
            GSETTINGS_BACKEND='memory',
            QML_XHR_ALLOW_FILE_READ='1',
            TEST_CTL=str(cls.ctl),
        )
        cls.out_file = cls.base / 'qs.out'
        cls.out_handle = open(cls.out_file, 'w+')
        cls.qs_proc = subprocess.Popen(
            [QS, '-p', str(cls.tree / 'notiftest.qml')],
            env=env, stdin=subprocess.DEVNULL,
            stdout=cls.out_handle, stderr=subprocess.STDOUT,
        )
        cls.seq = 0
        cls.bus = dbus.bus.BusConnection(cls.bus_address)

        # Wait for both the QML driver and org.freedesktop.Notifications on the private bus.
        deadline = time.monotonic() + 20.0
        cls.notif_iface = None
        while time.monotonic() < deadline:
            if cls.qs_proc.poll() is not None:
                cls.out_handle.flush()
                raise RuntimeError(f'Quickshell exited early:\n{cls.out_file.read_text()}')
            cls.out_handle.flush()
            out_text = cls.out_file.read_text()
            if 'TEST READY ' in out_text and cls.notif_iface is None:
                try:
                    proxy = cls.bus.get_object('org.freedesktop.Notifications', '/org/freedesktop/Notifications')
                    cls.notif_iface = dbus.Interface(proxy, 'org.freedesktop.Notifications')
                    cls.notif_iface.GetCapabilities()
                    break
                except dbus.DBusException:
                    cls.notif_iface = None
            time.sleep(0.05)
        if cls.notif_iface is None:
            cls._stop_procs()
            raise RuntimeError(f'Driver or NotificationServer did not become ready:\n{cls.out_file.read_text()}')

    @classmethod
    def _stop_procs(cls):
        if getattr(cls, 'qs_proc', None) and cls.qs_proc.poll() is None:
            cls.qs_proc.terminate()
            try:
                cls.qs_proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                cls.qs_proc.kill()
                cls.qs_proc.wait(timeout=5)
        if getattr(cls, 'dbus_proc', None) and cls.dbus_proc.poll() is None:
            cls.dbus_proc.terminate()
            try:
                cls.dbus_proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                cls.dbus_proc.kill()
                cls.dbus_proc.wait(timeout=5)

    @classmethod
    def tearDownClass(cls):
        try:
            if getattr(cls, 'qs_proc', None) and cls.qs_proc.poll() is None:
                try:
                    cls._rpc({'op': 'quit'}, timeout=5.0)
                    cls.qs_proc.wait(timeout=5)
                except Exception:
                    pass
        finally:
            cls._stop_procs()
            if getattr(cls, 'out_handle', None):
                cls.out_handle.close()
            out = cls.out_file.read_text() if getattr(cls, 'out_file', None) and cls.out_file.exists() else ''
            refused = qs_harness.logged(cls.ctl) if getattr(cls, 'ctl', None) else []
            _, problems, _ = qs_harness.read_run(out, 'TEST DONE phone-notif-silent ', WATCHED, expected=EXPECTED)
            cls.tmp.cleanup()
            if refused:
                raise AssertionError('Refused stand-ins were called:\n' + '\n'.join(refused))
            if problems:
                raise AssertionError('Quickshell driver reported problems:\n' + '\n'.join(problems))

    @classmethod
    def _rpc(cls, cmd, timeout=5.0):
        cls.seq += 1
        n = cls.seq
        tmp_path = cls.ctl / f'.cmd.{n}.tmp'
        cmd_path = cls.ctl / f'cmd.{n}.json'
        tmp_path.write_text(json.dumps(cmd))
        tmp_path.rename(cmd_path)
        marker = f'TEST RES {n} '
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            cls.out_handle.flush()
            for line in cls.out_file.read_text().splitlines():
                idx = line.find(marker)
                if idx >= 0:
                    data = json.loads(line[idx + len(marker):])
                    if not data.get('ok'):
                        raise AssertionError(f'RPC {cmd} failed: {data}')
                    return data.get('state')
            time.sleep(0.015)
        raise TimeoutError(f'Timed out waiting for RPC {cmd}')

    def rpc(self, **cmd):
        return self._rpc(cmd)

    def send_notify(self, app_name='KDE Connect', replaces_id=0, app_icon='',
                    summary='', body='', actions=None, hints=None, timeout=5000):
        return int(self.notif_iface.Notify(
            dbus.String(app_name),
            dbus.UInt32(replaces_id),
            dbus.String(app_icon),
            dbus.String(summary),
            dbus.String(body),
            dbus.Array(actions or [], signature='s'),
            fdo_hints(hints or {}),
            dbus.Int32(timeout),
        ))

    def close_notify(self, nid):
        self.notif_iface.CloseNotification(dbus.UInt32(nid))

    def wait_state(self, predicate, timeout=4.0, settle=0.08):
        deadline = time.monotonic() + timeout
        last = None
        while time.monotonic() < deadline:
            last = self.rpc(op='snapshot')
            if predicate(last):
                if settle:
                    time.sleep(settle)
                    last = self.rpc(op='snapshot')
                return last
            time.sleep(0.025)
        self.fail(f'State condition not met before timeout; last state:\n{json.dumps(last, indent=2)}')

    def setUp(self):
        self.rpc(op='reset')
        self.rpc(op='configure', barMode='bar', phoneIntegration=True,
                 automaticAlerts=True, phoneConnected=True)

    def test_1_silent_phone_notifications_do_not_popup_or_alert(self):
        """Silent phone notifications (x-mainstream-silent and suppress-sound) with no previous
        still land in Notifications.list and Island history, with 0 popups, 0 notify signals,
        and 0 Island alerts."""
        self.rpc(op='configure', barMode='bar', phoneIntegration=True, automaticAlerts=True)

        # (a) x-mainstream-silent: true, no previous
        self.send_notify(
            summary='Gmail',
            body='Daily digest from wake sync',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'Gmail',
                'x-mainstream-notification-key': 'dev1:gmail-wake-1',
                'x-mainstream-silent': True,
            },
        )
        state = self.wait_state(lambda s: len(s['list']) == 1)
        entry = state['list'][0]
        self.assertTrue(entry['phoneOrigin'])
        self.assertTrue(entry['suppressAlert'])
        self.assertFalse(entry['popup'])
        self.assertEqual(state['popupList'], [])
        self.assertEqual(state['notifyEvents'], [])
        self.assertFalse(state['island']['alertOpen'])

        # (b) suppress-sound: true on a mirrored SMS in Island mode, no previous
        self.rpc(op='configure', barMode='island', phoneIntegration=True, automaticAlerts=True)
        self.send_notify(
            summary='Alice',
            body='Synced SMS while asleep',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'Messages',
                'x-mainstream-notification-key': 'dev1:sms-wake-1',
                'x-mainstream-phone-time': int(time.time() * 1000),
                'suppress-sound': True,
            },
        )
        state = self.wait_state(lambda s: len(s['list']) == 2 and len(s['island']['messages']) == 1)
        sms_notif = [n for n in state['list'] if n['phoneKey'] == 'dev1:sms-wake-1'][0]
        self.assertTrue(sms_notif['suppressAlert'])
        self.assertFalse(sms_notif['popup'])
        self.assertEqual(state['popupList'], [])
        self.assertEqual(state['notifyEvents'], [])
        self.assertFalse(state['island']['messages'][0]['live'])
        self.assertGreaterEqual(state['island']['recentMessagesCount'], 1)
        self.assertFalse(state['island']['alertOpen'])
        self.assertEqual(state['island']['messageReceivedEvents'], [])

        # (c) Relaxed content-replay match when phoneKey is absent and iconHash differs
        self.rpc(op='configure', barMode='bar', phoneIntegration=True, automaticAlerts=True)
        self.send_notify(
            summary='Stock App',
            body='Identical wake repost',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'Discord',
                'x-mainstream-icon-hash': 'hash-v1',
            },
        )
        state = self.wait_state(lambda s: len(s['notifyEvents']) == 1)
        self.assertEqual(len(state['popupList']), 1)

        # Re-send identical (sourceApp, summary, body) without phoneKey and with a different iconHash
        self.send_notify(
            summary='Stock App',
            body='Identical wake repost',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'Discord',
                'x-mainstream-icon-hash': 'hash-v2',
            },
        )
        state = self.wait_state(
            lambda s: any(n['summary'] == 'Stock App' and n['suppressAlert'] for n in s['list']),
        )
        # Replaced previous entry without triggering a second popup or notify signal.
        self.assertEqual(len(state['notifyEvents']), 1)
        self.assertEqual(state['popupList'], [])

    def test_2_live_update_to_previously_silent_chat_clears_suppress_alert_and_pops_up(self):
        """A chat synced silently on wake that later receives a live (silent: false)
        replaces_id update clears suppressAlert and pops up visually."""
        self.rpc(op='configure', barMode='bar', phoneIntegration=True, automaticAlerts=True)

        nid = self.send_notify(
            summary='Alice',
            body='Earlier message from sleep',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'WhatsApp',
                'x-mainstream-notification-key': 'dev1:wa-thread-1',
                'x-mainstream-silent': True,
                'suppress-sound': True,
            },
        )
        state = self.wait_state(lambda s: len(s['list']) == 1)
        self.assertTrue(state['list'][0]['suppressAlert'])
        self.assertEqual(state['popupList'], [])
        self.assertEqual(state['notifyEvents'], [])

        # A subsequent silent update with changed text must stay suppressed.
        self.send_notify(
            replaces_id=nid,
            summary='Alice',
            body='Earlier message from sleep\nStill syncing silently',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'WhatsApp',
                'x-mainstream-notification-key': 'dev1:wa-thread-1',
                'x-mainstream-silent': True,
            },
        )
        state = self.wait_state(lambda s: 'Still syncing silently' in s['list'][0]['body'])
        self.assertTrue(state['list'][0]['suppressAlert'])
        self.assertEqual(state['popupList'], [])
        self.assertEqual(state['notifyEvents'], [])

        # Now a live reply updates the same replaces_id with silent cleared -> MUST pop up!
        self.send_notify(
            replaces_id=nid,
            summary='Alice',
            body='Earlier message from sleep\nStill syncing silently\nAre you free right now?',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'WhatsApp',
                'x-mainstream-notification-key': 'dev1:wa-thread-1',
                'x-mainstream-silent': False,
                'suppress-sound': False,
            },
        )
        state = self.wait_state(lambda s: 'Are you free right now?' in s['list'][0]['body']
                                and not s['list'][0]['suppressAlert'])
        self.assertFalse(state['list'][0]['suppressAlert'])
        self.assertTrue(state['list'][0]['popup'])
        self.assertEqual(len(state['popupList']), 1)
        self.assertEqual(len(state['notifyEvents']), 1)

        # Also verify the same live-update transition for mirrored SMS in IslandState.
        self.rpc(op='reset')
        self.rpc(op='configure', barMode='island', phoneIntegration=True, automaticAlerts=True)
        sms_nid = self.send_notify(
            summary='Bob',
            body='Offline SMS',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'Messages',
                'x-mainstream-notification-key': 'dev1:sms-thread-2',
                'x-mainstream-silent': True,
            },
        )
        state = self.wait_state(lambda s: len(s['island']['messages']) == 1)
        self.assertFalse(state['island']['messages'][0]['live'])
        self.assertFalse(state['island']['alertOpen'])
        self.assertEqual(state['island']['messageReceivedEvents'], [])

        # Backdate notif.time by 5 minutes (> PhoneAlertStack.newestAlertAge = 120s)
        # to verify notif.time refreshes BEFORE shownText flips settled=true and emits messageReceived.
        stale_time = int(time.time() * 1000) - 300_000
        self.rpc(op='backdateNotif', phoneKey='dev1:sms-thread-2', time=stale_time)
        before_live_ms = int(time.time() * 1000) - 1000

        self.send_notify(
            replaces_id=sms_nid,
            summary='Bob',
            body='Offline SMS\nJust sent a live reply!',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'Messages',
                'x-mainstream-notification-key': 'dev1:sms-thread-2',
            },
        )
        state = self.wait_state(lambda s: len(s['island']['messageReceivedEvents']) == 1)
        self.assertFalse(state['list'][0]['suppressAlert'])
        self.assertTrue(state['island']['messages'][0]['live'])
        self.assertTrue(state['island']['alertOpen'])
        self.assertEqual(state['island']['selected'], 'text')
        # The message time observed synchronously inside onMessageReceived must be fresh, not stale_time.
        self.assertGreaterEqual(state['island']['messageReceivedTimes'][0], before_live_ms)

        # Reverse transition: a subsequent silent replaces_id update with new text
        # on that now-live SMS must re-enable suppressAlert and NOT re-alert IslandState.
        self.rpc(op='clearAlertOpen')
        self.send_notify(
            replaces_id=sms_nid,
            summary='Bob',
            body='Offline SMS\nJust sent a live reply!\nSilent wake sync line',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'Messages',
                'x-mainstream-notification-key': 'dev1:sms-thread-2',
                'x-mainstream-silent': True,
            },
        )
        state = self.wait_state(lambda s: 'Silent wake sync line' in s['list'][0]['body']
                                and s['list'][0]['suppressAlert'])
        self.assertTrue(state['list'][0]['suppressAlert'])
        self.assertFalse(state['island']['messages'][0]['live'])
        self.assertFalse(state['island']['alertOpen'])
        self.assertEqual(len(state['island']['messageReceivedEvents']), 1)

    def test_3_brand_new_live_phone_notification_and_incoming_call_pop_up(self):
        """Brand-new silent:false phone notifications and incoming calls always pop up/alert."""
        # Brand-new phone notification on traditional bar -> pops up in popupList.
        self.rpc(op='configure', barMode='bar', phoneIntegration=True, automaticAlerts=True)
        self.send_notify(
            summary='Slack',
            body='New live message in #general',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'Slack',
                'x-mainstream-notification-key': 'dev1:slack-live-1',
            },
        )
        state = self.wait_state(lambda s: len(s['popupList']) == 1)
        self.assertFalse(state['list'][0]['suppressAlert'])
        self.assertTrue(state['list'][0]['popup'])
        self.assertEqual(len(state['notifyEvents']), 1)

        # Incoming phone call in Island mode -> NEVER suppressed even if silent hints are set.
        self.rpc(op='configure', barMode='island', phoneIntegration=True, automaticAlerts=True)
        self.send_notify(
            summary='Mom',
            body='Incoming call from Mom',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-eventId': 'callReceived',
                'x-mainstream-notification-key': 'dev1:call-1',
                'x-mainstream-silent': True,
                'suppress-sound': True,
            },
        )
        state = self.wait_state(lambda s: s['island']['callsCount'] == 1 and s['island']['alertOpen'])
        call_notif = [n for n in state['list'] if n['islandPanel'] == 'call'][0]
        self.assertFalse(call_notif['suppressAlert'])
        self.assertEqual(state['island']['selected'], 'call')
        self.assertEqual(len(state['notifyEvents']), 2)

    def test_4_temporary_empty_island_messages_does_not_retrigger_alert(self):
        """Closing desktop notifications (as settle_notifications does) temporarily empties
        IslandState.messages; re-inserting the same message must NOT re-trigger alert/messageReceived."""
        self.rpc(op='configure', barMode='island', phoneIntegration=True, automaticAlerts=True)
        now_ms = int(time.time() * 1000)

        nid = self.send_notify(
            summary='Bob',
            body='On my way',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'Messages',
                'x-mainstream-notification-key': 'dev1:sms-settle-1',
                'x-mainstream-phone-time': now_ms,
            },
        )
        state = self.wait_state(lambda s: len(s['island']['messageReceivedEvents']) == 1)
        self.assertTrue(state['island']['alertOpen'])
        remembered_id = state['island']['lastMessage']
        self.assertTrue(bool(remembered_id))

        # Close the desktop notification (simulating disconnect settle_notifications).
        self.rpc(op='clearAlertOpen')
        self.close_notify(nid)
        state = self.wait_state(lambda s: len(s['island']['messages']) == 0)
        # lastMessage must NOT have been wiped when messages temporarily emptied.
        self.assertEqual(state['island']['lastMessage'], remembered_id)

        # Re-post the exact same message under a brand new D-Bus ID (even without silent hints).
        self.send_notify(
            summary='Bob',
            body='On my way',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'Messages',
                'x-mainstream-notification-key': 'dev1:sms-settle-1',
                'x-mainstream-phone-time': now_ms,
            },
        )
        state = self.wait_state(lambda s: len(s['island']['messages']) == 1)
        self.assertEqual(len(state['island']['messageReceivedEvents']), 1)
        self.assertFalse(state['island']['alertOpen'])

        # A genuinely new message afterwards MUST still alert.
        self.send_notify(
            summary='Bob',
            body='I am outside now',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'Messages',
                'x-mainstream-notification-key': 'dev1:sms-settle-2',
                'x-mainstream-phone-time': now_ms + 5000,
            },
        )
        state = self.wait_state(lambda s: len(s['island']['messageReceivedEvents']) == 2)
        self.assertTrue(state['island']['alertOpen'])

    def test_5_automatic_alerts_false_traditional_bar_does_not_spill_into_popup_list(self):
        """With automaticAlerts=false on traditional bar, call and text phone notifications
        stay phoneSilenced instead of falling through into NotificationPopup (popupList)."""
        self.rpc(op='configure', barMode='bar', phoneIntegration=True, automaticAlerts=False)

        self.send_notify(
            summary='Cara',
            body='Quick text message',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': 'Messages',
                'x-mainstream-notification-key': 'dev1:sms-autooff-1',
            },
        )
        self.send_notify(
            summary='Cara',
            body='Incoming call from Cara',
            hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-eventId': 'callReceived',
                'x-mainstream-notification-key': 'dev1:call-autooff-1',
            },
        )
        state = self.wait_state(lambda s: len(s['list']) == 2)
        self.assertFalse(state['barIsIsland'])
        self.assertFalse(state['automaticAlerts'])
        for entry in state['list']:
            self.assertIn(entry['islandPanel'], ('text', 'call'))
            self.assertTrue(entry['phoneSilenced'])
            self.assertFalse(entry['phoneCardOwned'])
            self.assertFalse(entry['popup'])
        self.assertEqual(state['popupList'], [])

        # Control check: a normal desktop notification still pops up on traditional bar.
        self.send_notify(
            app_name='Firefox',
            summary='Download finished',
            body='archive.tar.gz',
            hints={},
        )
        state = self.wait_state(lambda s: len(s['popupList']) == 1)
        self.assertEqual(state['popupList'][0]['summary'], 'Download finished')

    def test_6_same_text_at_a_later_phone_time_stays_quiet(self):
        """After a long sleep the phone's apps post what was already there again with a new time,
        and rust-connect no longer remembers it to mark it silent. New words still alert."""
        now_ms = int(time.time() * 1000)

        def post(app, body, phone_time):
            self.send_notify(summary='Inbox', body=body, hints={
                'x-kde-appname': 'kdeconnect',
                'x-kde-display-appname': app,
                'x-mainstream-notification-key': f'dev1:{app}',
                'x-mainstream-phone-time': phone_time,
            })

        apps = ['Mail', 'News', 'Store']
        for app in apps:
            post(app, 'Two new items', now_ms)
        self.wait_state(lambda s: len(s['notifyEvents']) == 3)
        for app in apps:
            post(app, 'Two new items', now_ms + 3600000)
        state = self.wait_state(lambda s: len(s['list']) == 3 and all(n['suppressAlert'] for n in s['list']))
        self.assertEqual(len(state['notifyEvents']), 3)
        self.assertEqual(state['popupList'], [])
        post('Mail', 'Three new items', now_ms + 3700000)
        self.wait_state(lambda s: len(s['notifyEvents']) == 4)

    def send_phone(self, key, app='WhatsApp', summary='Alice', body='Hello there', **hints):
        return self.send_notify(summary=summary, body=body, hints={
            'x-kde-appname': 'kdeconnect',
            'x-kde-display-appname': app,
            'x-mainstream-notification-key': f'dev1:{key}',
            'x-mainstream-phone-time': int(time.time() * 1000),
            **hints,
        })

    def send_call(self, key):
        return self.send_phone(key, app='Phone', summary='Mom', body='Incoming call from Mom',
                               **{'x-kde-eventId': 'callReceived'})

    def island(self, **kw):
        self.rpc(op='reset')
        self.rpc(op='configure', **{'barMode': 'island', 'phoneIntegration': True, 'automaticAlerts': True, **kw})

    def send_all(self):
        """A desktop notification, one from the phone, a message and a call."""
        self.send_notify(app_name='Clock', summary='Timer', body='Time is up', hints={'transient': True})
        self.send_phone('wa-1')
        self.wait_state(lambda s: len(s['list']) == 2 and len(s['notifyEvents']) == 2)
        self.send_phone('sms-1', app='Messages')
        self.wait_state(lambda s: len(s['island']['messageReceivedEvents']) == 1)
        self.send_call('call-1')
        return self.wait_state(lambda s: s['island']['callsCount'] == 1)

    def test_7_a_screen_without_the_island_gets_pop_ups(self):
        """With the bar hidden or turned off on that screen the Island can't open, so
        notifications pop up and calls and messages get their cards."""
        for case in ({}, {'barOpen': False}, {'screenList': ['DP-9']}):
            with self.subTest(case=case):
                self.island(**case)
                state = self.send_all()
                self.assertEqual(len(state['popupList']), 2 if case else 0)
                self.assertEqual(state['stack']['cards'], bool(case))
                self.assertEqual(state['stack']['calls'], 1 if case else 0)
                # The cards are the calls' and messages' own; neither pops up as well.
                self.assertFalse([n for n in state['popupList'] if n['islandPanel'] in ('call', 'text')])

    def test_7b_nothing_shows_over_a_fullscreen_window(self):
        """Whichever bar is used, and where it is hidden or turned off, they only go to the list."""
        for case in ({}, {'barOpen': False}, {'screenList': ['DP-9']}, {'desktopNotifications': False}, {'barMode': 'bar'}):
            with self.subTest(case=case):
                self.island(fullscreen=True, **case)
                state = self.send_all()
                self.assertEqual(state['popupList'], [])
                self.assertEqual(state['stack'], {'calls': 0, 'cards': False})
                self.assertEqual(len(state['list']), 4)
                self.assertEqual(state['unread'], 4)

    def test_7c_a_call_turns_notifications_into_pop_ups_but_not_over_a_fullscreen_window(self):
        for fullscreen in (False, True):
            with self.subTest(fullscreen=fullscreen):
                self.island(fullscreen=fullscreen)
                self.send_call('call-7c')
                self.wait_state(lambda s: s['island']['callsCount'] == 1)
                self.send_notify(app_name='Claude', summary='Finished', body='The task is done')
                state = self.wait_state(lambda s: len(s['notifyEvents']) == 2)
                self.assertEqual(len(state['popupList']), 0 if fullscreen else 1)

    def test_7d_only_a_low_battery_warning_shows_over_a_fullscreen_window(self):
        """Low and critically low, sent by the battery service itself. A full battery can wait."""
        self.addCleanup(self.rpc, op='battery', percentage=50)
        self.rpc(op='battery', percentage=50)
        self.island(barMode='bar', fullscreen=True)
        self.send_notify(app_name='Claude', summary='Finished', body='The task is done')
        self.rpc(op='battery', percentage=15)
        self.wait_state(lambda s: [n['summary'] for n in s['popupList']] == ['Low battery'])
        self.rpc(op='battery', percentage=4)
        self.wait_state(lambda s: {n['summary'] for n in s['popupList']} == {'Low battery', 'Critically low battery'})
        self.island(barMode='bar', fullscreen=True)
        self.rpc(op='battery', percentage=100, charging=True)
        state = self.wait_state(lambda s: any(n['summary'] == 'Battery full' for n in s['list']))
        self.assertEqual(state['popupList'], [])

    def test_7e_pop_ups_kept_on_one_screen_go_by_the_window_there(self):
        for screen, popups in (('DP-9', 0), ('DP-8', 1)):
            with self.subTest(fullscreen_on=screen):
                self.island(barOpen=False, popupsOn='DP-9', fullscreen=screen)
                self.send_notify(app_name='Claude', summary='Finished', body='The task is done')
                state = self.wait_state(lambda s: len(s['notifyEvents']) == 1)
                self.assertEqual(len(state['popupList']), popups)

    def test_7f_a_short_lived_notice_still_goes_away_over_a_fullscreen_window(self):
        for mode in ('island', 'bar'):
            with self.subTest(mode=mode):
                self.island(barMode=mode, fullscreen=True)
                self.send_notify(app_name='Clock', summary='Timer', body='Time is up', timeout=300, hints={'transient': True})
                self.send_notify(app_name='Firefox', summary='Download finished', body='archive.tar.gz', timeout=300)
                self.wait_state(lambda s: s['unread'] == 2 and [n['summary'] for n in s['list']] == ['Download finished'])

    def test_7g_with_the_island_a_low_battery_warning_stays_in_the_list(self):
        """A call holding the Island's panel changes nothing. With its notifications turned off, it pops up."""
        self.addCleanup(self.rpc, op='battery', percentage=50)
        for name, case, up in (('plain', {}, []), ('in a call', {}, []),
                               ('notifications off', {'desktopNotifications': False}, ['Low battery'])):
            with self.subTest(name):
                self.rpc(op='battery', percentage=50)
                self.island(fullscreen=True, **case)
                if name == 'in a call':
                    self.send_call('call-7g')
                    self.wait_state(lambda s: s['island']['callsCount'] == 1)
                self.rpc(op='battery', percentage=15)
                state = self.wait_state(lambda s: any(n['summary'] == 'Low battery' for n in s['list']))
                self.assertEqual([n['summary'] for n in state['popupList']], up)

    def test_8_a_window_going_fullscreen_clears_what_is_up(self):
        for case in ({'barOpen': False}, {'barMode': 'bar'}):
            with self.subTest(case=case):
                self.island(**case)
                self.send_notify(app_name='Firefox', summary='Download finished', body='archive.tar.gz', timeout=0)
                self.send_call('call-2')
                self.wait_state(lambda s: s['popupList'] and s['stack']['calls'] == 1)
                state = self.rpc(op='screen', fullscreen=True)
                self.assertEqual(state['popupList'], [])
                self.assertEqual(state['stack']['calls'], 0)
                # The phone may still be ringing afterwards; the pop-up is over.
                state = self.rpc(op='screen', fullscreen=False)
                self.assertEqual(state['popupList'], [])
                self.assertEqual(state['stack']['calls'], 1)
                self.assertEqual(len(state['list']), 2)

    def test_8a_a_reply_being_typed_stays(self):
        self.island(barMode='bar')
        self.send_phone('sms-8a', app='Messages')
        self.wait_state(lambda s: s['stack']['cards'])
        self.rpc(op='screen', replying=True)
        self.assertTrue(self.rpc(op='screen', fullscreen=True)['stack']['cards'])
        self.assertFalse(self.rpc(op='screen', replying=False)['stack']['cards'])

    def test_8b_a_pop_up_the_island_took_over_stays_gone(self):
        """One that never times out, or whose timer the pointer stopped, would return each time."""
        self.island(barOpen=False)
        self.send_phone('wa-8b')
        self.send_notify(app_name='Calendar', summary='Meeting', body='At noon', timeout=0)
        self.wait_state(lambda s: len(s['popupList']) == 2)
        self.rpc(op='hold')
        self.assertEqual(self.rpc(op='screen', barOpen=True)['popupList'], [])
        state = self.rpc(op='screen', barOpen=False)
        self.assertEqual(state['popupList'], [])
        self.assertEqual(len(state['list']), 2)

    def test_8c_an_iphone_s_alert_waits_for_the_fullscreen_window_to_go(self):
        """It is in no list, so it would be lost. One that came late, or is in the list, doesn't show up afterwards."""
        self.addCleanup(self.rpc, op='iphone')
        now = int(time.time() * 1000)
        alert = {'name': 'Alice', 'body': 'Hello there', 'appName': 'WhatsApp', 'time': now}
        for name, sent, waits in (('alert', {'notifications': [{**alert, 'id': 'i-1'}]}, True),
                                  ('text', {'messages': [{**alert, 'id': 'i-2', 'number': '+15550100'}]}, True),
                                  ('late alert', {'notifications': [{**alert, 'id': 'i-3', 'time': now - 3600000}]}, False),
                                  ('text in the list', None, False)):
            with self.subTest(name):
                self.rpc(op='iphone')
                self.island(barMode='bar', fullscreen=True)
                if sent:
                    state = self.rpc(op='iphone', **sent)
                    self.assertEqual(state['list'], [])
                else:
                    self.send_phone('sms-8c', app='Messages')
                    state = self.wait_state(lambda s: len(s['island']['messageReceivedEvents']) == 1)
                self.assertFalse(state['stack']['cards'])
                if name == 'alert':
                    # Longer than a card stays up, which only counts once it shows.
                    time.sleep(3.5)
                self.assertEqual(self.rpc(op='screen', fullscreen=False)['stack']['cards'], waits)
                self.assertFalse(self.rpc(op='screen', fullscreen=True)['stack']['cards'])
                self.assertFalse(self.rpc(op='screen', fullscreen=False)['stack']['cards'])

    def test_9_what_the_island_keeps_quiet_stays_quiet_on_a_screen_without_it(self):
        """Phone alerts turned off, or phone text the Island hides, never turn into pop-ups."""
        for case in ({'automaticAlerts': False}, {'showMessage': False}):
            with self.subTest(case=case):
                self.island(barOpen=False, **case)
                self.send_phone('wa-9')
                state = self.wait_state(lambda s: len(s['list']) == 1 and len(s['notifyEvents']) == 1)
                self.assertEqual(state['popupList'], [])
                self.assertEqual(state['unread'], 1)
        self.island(barOpen=False, automaticAlerts=False)
        self.send_phone('sms-9', app='Messages')
        self.send_call('call-9')
        state = self.wait_state(lambda s: len(s['list']) == 2)
        self.assertEqual(state['popupList'], [])
        self.assertFalse(state['stack']['cards'])

    def test_a_window_is_found_through_the_app_s_desktop_entry(self):
        """An app that only gives its name is matched to its window's class by its desktop entry."""
        for app, wm_class in (('OBS Studio', 'obs'), ('DaVinci Resolve', 'resolve'), ('Unknown Thing', '')):
            self.send_notify(app_name=app, summary='Done', body='Recording saved')
            self.wait_state(lambda s: any(n['sourceApp'] == app for n in s['list']))
            self.assertEqual(self.rpc(op='window', app=app, classes=['firefox', 'resolve', 'obs']), wm_class)


if __name__ == '__main__':
    unittest.main()
