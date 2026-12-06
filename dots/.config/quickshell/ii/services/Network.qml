pragma Singleton
pragma ComponentBehavior: Bound

// Took many bits from https://github.com/caelestia-dots/shell (GPLv3)

import Quickshell
import Quickshell.Io
import QtQuick
import qs.modules.common
import qs.services.network
import "network-rates.js" as Rates

/**
 * Network service with nmcli.
 */
Singleton {
    id: root

    property bool wifi: true
    property bool ethernet: false

    property bool wifiEnabled: false
    property bool wifiScanning: false
    property bool wifiConnecting: connectProc.running
    property WifiAccessPoint wifiConnectTarget
    // nmcli saves a profile for a home network before its password is asked
    // for, so views hold their rows from the click until the join ends, as for a prompt.
    property WifiAccessPoint firstJoinTarget: null
    readonly property WifiAccessPoint firstJoin: root.wifiConnectTarget && root.wifiConnectTarget === root.firstJoinTarget ? root.wifiConnectTarget : null
    readonly property list<WifiAccessPoint> wifiNetworks: []
    // A network joined on a Steam Frame adapter is only shown when the computer's own card has none.
    readonly property WifiAccessPoint active: wifiNetworks.find(n => n.active && !n.onFrameAdapter)
        ?? wifiNetworks.find(n => n.active) ?? null

    // Steam's profile for the Steam Frame adapter's link to the headset, never the user's network.
    readonly property string frameProfileName: "Steam Frame Wireless Adapter"
    // Found by USB id, so even with Wi-Fi off or Steam closed.
    property var frameAdapters: []
    readonly property bool frameAdapterPresent: frameAdapters.length > 0
    // Wi-Fi devices on Steam's link, and Frame adapters left out because the
    // computer has a Wi-Fi card of its own.
    property var frameLinkDevices: []
    property var hiddenWifiDevices: []
    // Cards a scan may use while a Frame adapter is in: a scan takes the adapter
    // off the headset's channel, and back-to-back scans have hung it.
    property var scanDevices: []
    property WifiAccessPoint frameProfile: null
    // The headset's hotspot, from Steam's profile. Kept after a forget, since it
    // is still the headset and never a network to join.
    property string frameSsid: ""
    
    // Saved connection names (SSIDs with profiles)
    property var savedConnectionNames: new Set()
    // Saved profiles that have ever connected (NetworkManager's timestamp is 0
    // until then), plus any a card has reported connected since.
    property var connectedConnectionNames: new Set()
    property var cardConnectionNames: []
    
    // Sorted once per scan, not from a binding: a binding that sorts on
    // strength would rebuild the list, and every row with it, on every scan.
    property var friendlyWifiNetworks: []
    // Steam's profile is not named after its network, so no scan matches it. It is
    // added by name so it can be deleted, which has fixed a headset that would not pair.
    readonly property list<var> savedNetworks: friendlyWifiNetworks.filter(n => n.isSaved && !n.active)
        .concat(frameProfile ? [frameProfile] : [])
    readonly property list<var> availableNetworks: friendlyWifiNetworks.filter(n => !n.isSaved && !n.active)
    // The last scan as nmcli gave it, kept so the list can be redone when a
    // device joins or leaves Steam's link without asking nmcli again.
    property var scanRows: []
    // The list waits for the first status, which says which devices are Steam's.
    property bool devicesKnown: false
    // Kept from the last sort: the rows' own active flags are already the new ones.
    property string sortedActive: ""
    // Networks gone from the list. A view holds its rows still while one asks
    // for a password, so these may still be on screen until no prompt is open.
    property var retiredNetworks: []

    function reorderNetworks() {
        const before = root.friendlyWifiNetworks;
        // Only when the networks or the connected one change. Two networks a
        // few dBm apart swap on nearly every scan, and each swap cost a full
        // row rebuild. Signal bars still update live inside each row.
        const sameNetworks = before.length === wifiNetworks.length && before.every(n => wifiNetworks.includes(n));
        const activeNow = wifiNetworks.filter(n => n.active).map(n => n.ssid).join("\u0000");
        if (sameNetworks && activeNow === root.sortedActive)
            return;
        root.sortedActive = activeNow;
        root.friendlyWifiNetworks = [...wifiNetworks].sort((a, b) => {
            if (a.active && !b.active)
                return -1;
            if (!a.active && b.active)
                return 1;
            return b.strength - a.strength;
        });
    }

    function freeRetiredNetworks() {
        const all = [...root.wifiNetworks, ...root.retiredNetworks, ...(root.frameProfile ? [root.frameProfile] : [])];
        if (all.some(n => n.askingPassword) || root.firstJoin)
            return;
        for (const network of root.retiredNetworks)
            network.destroy();
        root.retiredNetworks = [];
    }
    
    property string wifiStatus: "disconnected"

    property string networkName: ""
    property int networkStrength: root.active?.strength ?? 0
    property string materialSymbol: root.ethernet
        ? "lan"
        : (root.wifiEnabled && root.wifiStatus === "connected")
            ? (
                (root.active?.strength ?? 0) > 83 ? "signal_wifi_4_bar" :
                (root.active?.strength ?? 0) > 67 ? "network_wifi" :
                (root.active?.strength ?? 0) > 50 ? "network_wifi_3_bar" :
                (root.active?.strength ?? 0) > 33 ? "network_wifi_2_bar" :
                (root.active?.strength ?? 0) > 17 ? "network_wifi_1_bar" :
                "signal_wifi_0_bar"
            )
            : (root.wifiStatus === "connecting")
                ? "signal_wifi_statusbar_not_connected"
                : (root.wifiStatus === "disconnected")
                    ? "wifi_find"
                    : (root.wifiStatus === "disabled")
                        ? "signal_wifi_off"
                        : "signal_wifi_bad"

    // Control
    // Settings shows this warning on the page, so it passes quiet.
    function enableWifi(enabled = true, quiet = false): void {
        const cmd = enabled ? "on" : "off";
        enableWifiProc.exec(["nmcli", "radio", "wifi", cmd]);
        if (!enabled && !quiet && root.frameAdapterPresent)
            Quickshell.execDetached(["notify-send", Translation.tr("Wi-Fi turned off"), Translation.tr("Turning Wi-Fi off also turns off the wireless adapter for the Steam Frame (experimental), so the headset cannot stream through it until Wi-Fi is back on."), "-a", "Shell"]);
    }

    function toggleWifi(): void {
        enableWifi(!wifiEnabled);
    }

    function rescanWifi(): void {
        wifiScanning = true;
        rescanProcess.running = true;
    }

    function connectToWifiNetwork(accessPoint: WifiAccessPoint): void {
        // Steam brings its link up by itself, on the adapter, when the headset is near.
        if (accessPoint.frameProfile)
            return;
        accessPoint.askingPassword = false;
        root.firstJoinTarget = accessPoint.isSecure && !accessPoint.isSaved ? accessPoint : null;
        root.wifiConnectTarget = accessPoint;
        // exec() ends an attempt still running, and that one's exit arrives after this target is set.
        connectProc.superseded = connectProc.running;
        // We use this instead of `nmcli connection up SSID` because this also creates a connection profile
        connectProc.exec(["nmcli", "dev", "wifi", "connect", accessPoint.ssid])

    }

    function disconnectWifiNetwork(): void {
        if (active) disconnectProc.exec(["nmcli", "connection", "down", active.ssid]);
    }

    function forgetWifiNetwork(accessPoint: WifiAccessPoint): void {
        // Use a proper process to ensure the deletion completes before refreshing
        forgetProc.exec(["nmcli", "connection", "delete", accessPoint.ssid]);
    }

    function openPublicWifiPortal() {
        Quickshell.execDetached(["xdg-open", "https://nmcheck.gnome.org/"]) // From some StackExchange thread, seems to work
    }

    function changePassword(network: WifiAccessPoint, password: string, username = ""): void {
        // TODO: enterprise wifi with username
        if (root.firstJoinTarget !== network)
            root.firstJoinTarget = null;
        network.askingPassword = false;
        network.connectionError = ""; // Clear previous errors
        root.wifiConnectTarget = network;
        // The password goes to the script on stdin, never on a command line.
        changePasswordProc.input = root.passwdLine("802-11-wireless-security.psk", password);
        changePasswordProc.stdinEnabled = true;
        changePasswordProc.exec(["bash", root.passwordScript, network.ssid]);
        connectionTimeoutTimer.restart(); // Start timeout
    }

    // Home networks (WPA2 or WPA3 Personal) with a typed password.
    readonly property string passwordScript: Quickshell.shellPath("scripts/network/wifi-password.sh")

    // nmcli's passwd-file unescapes backslashes and trims spaces, so those and
    // control characters go as three-digit octal escapes, exactly as typed.
    function passwdLine(key, value) {
        return key + ":" + String(value).replace(/[\x00-\x20\\\x7f]/g, c => "\\" + c.charCodeAt(0).toString(8).padStart(3, "0")) + "\n";
    }

    function cancelConnection(): void {
        if (root.wifiConnectTarget) {
            root.wifiConnectTarget.askingPassword = false;
            root.wifiConnectTarget.connectionError = "";
        }
        connectionTimeoutTimer.stop();
        connectProc.signal(15); // SIGTERM
        changePasswordProc.signal(15);
        root.wifiConnectTarget = null;
    }

    Process {
        id: enableWifiProc
    }

    Process {
        id: connectProc
        property bool superseded: false
        environment: ({
            LANG: "C",
            LC_ALL: "C"
        })
        stdout: SplitParser {
            onRead: line => {
                // print(line)
                getNetworks.running = true
            }
        }
        stderr: SplitParser {
            onRead: line => {
                // print("err:", line)
                if (line.includes("Secrets were required") && root.wifiConnectTarget && !connectProc.superseded) {
                    root.wifiConnectTarget.askingPassword = true
                }
            }
        }
        // Only for a network that plausibly wants one: a failure alone also
        // covers a network that is just out of range, which needs no password.
        onExited: (exitCode, exitStatus) => {
            if (superseded)
                return;
            const target = root.wifiConnectTarget;
            if (target && exitCode !== 0 && !target.askingPassword)
                target.askingPassword = target.isSecure && !target.isSaved;
            root.wifiConnectTarget = null
        }
        // onExited never fires if the command cannot start at all.
        onRunningChanged: {
            if (running)
                return;
            if (superseded)
                superseded = false;
            else if (root.wifiConnectTarget)
                root.wifiConnectTarget = null;
        }
    }

    Process {
        id: disconnectProc
        stdout: SplitParser {
            onRead: getNetworks.running = true
        }
    }

    Process {
        id: forgetProc
        onExited: {
            // Refresh saved connections and network list after deletion
            getSavedConnections.running = true;
        }
    }

    Process {
        id: changePasswordProc
        environment: ({
            LANG: "C",
            LC_ALL: "C"
        })
        property string input: ""
        onRunningChanged: {
            if (!running)
                return;
            write(input);
            input = "";
            stdinEnabled = false;
        }
        stderr: SplitParser {
            onRead: line => {
                // Capture common error messages
                if (root.wifiConnectTarget) {
                    if (line.includes("Secrets were required") || line.includes("No secrets")) {
                        root.wifiConnectTarget.connectionError = Translation.tr("Wrong password");
                        root.wifiConnectTarget.askingPassword = true;
                    } else if (line.includes("Not authorized") || line.includes("not authorized")) {
                        root.wifiConnectTarget.connectionError = Translation.tr("Not authorized");
                    } else if (line.includes("No network")) {
                        root.wifiConnectTarget.connectionError = Translation.tr("Network not found");
                    } else if (line.includes("timeout") || line.includes("Timeout")) {
                        root.wifiConnectTarget.connectionError = Translation.tr("Connection timed out");
                    }
                }
            }
        }
        onExited: (exitCode, exitStatus) => {
            connectionTimeoutTimer.stop();
            if (exitCode === 0 && root.wifiConnectTarget) {
                // Success - clear any error
                root.wifiConnectTarget.connectionError = "";
            }
            // Refresh networks after connection attempt
            getNetworks.running = true;
            root.wifiConnectTarget = null;
        }
    }

    Timer {
        id: connectionTimeoutTimer
        interval: 30000 // 30 seconds timeout
        onTriggered: {
            if (root.wifiConnectTarget) {
                root.wifiConnectTarget.connectionError = Translation.tr("Connection timed out");
                root.wifiConnectTarget.askingPassword = false;
            }
            changePasswordProc.signal(15); // SIGTERM
            root.wifiConnectTarget = null;
        }
    }

    Process {
        id: rescanProcess
        command: root.frameAdapterPresent
            ? ["sh", "-c", "for i in \"$@\"; do nmcli dev wifi list --rescan yes ifname \"$i\" > /dev/null & done; wait", "sh"].concat(root.scanDevices)
            : ["nmcli", "dev", "wifi", "list", "--rescan", "yes"]
        // Output unused: getNetworks reads the fields this service wants once
        // per scan, so the list is not rebuilt once per network in range.
        onExited: {
            wifiScanning = false;
            getNetworks.running = true;
        }
    }

    // Status update
    function update() {
        updateStatus.running = true;
    }

    Process {
        id: subscriber
        running: true
        command: ["nmcli", "monitor"]
        environment: ({
            LANG: "C",
            LC_ALL: "C"
        })
        stdout: SplitParser {
            onRead: line => root.monitorEvent(line)
        }
    }

    // A network joined or forgotten anywhere changes which rows offer Forget and Share.
    function monitorEvent(line) {
        if (/: connection profile (created|removed)$/.test(line))
            getSavedConnections.running = true;
        root.update();
    }

    function applyStatus(text) {
        const parts = text.split(/^--(?:devices|active|connectivity)--$/m);
        const adapters = (parts[0] ?? "").split("\n").filter(name => name.length > 0);
        const devices = Rates.terseRows(parts[1]).map(f => ({ device: f[0], type: f[1] ?? "", state: f[2] ?? "", connection: f[3] ?? "" }));
        const [connectivity, radio] = Rates.terseRows(parts[3])[0] ?? []; // none, limited, full
        root.wifiEnabled = radio === "enabled";
        const isAdapter = name => adapters.includes(name);
        const wifiDevices = devices.filter(d => d.type === "wifi");
        const ownCards = wifiDevices.filter(d => !isAdapter(d.device)).map(d => d.device);
        const frameLink = wifiDevices.filter(d => d.connection === root.frameProfileName).map(d => d.device);
        const hidden = wifiDevices.filter(d => ownCards.length > 0 && isAdapter(d.device)
            && (d.connection === "" || frameLink.includes(d.device))).map(d => d.device);
        const ignored = name => frameLink.includes(name) || hidden.includes(name);
        const scanDevices = wifiDevices.filter(d => !ignored(d.device)).map(d => d.device);
        // The saved list isn't reread when a network connects, so a first
        // connection counts once a card reports it connected.
        root.cardConnectionNames = wifiDevices.filter(d => /^connected\b/.test(d.state) && d.connection.length > 0)
            .map(d => d.connection);
        const newlyConnected = root.cardConnectionNames.filter(name => !root.connectedConnectionNames.has(name));
        for (const name of newlyConnected)
            root.connectedConnectionNames.add(name);
        if (scanDevices.join(" ") !== root.scanDevices.join(" "))
            root.scanDevices = scanDevices;

        const firstStatus = !root.devicesKnown;
        if (firstStatus || adapters.join(" ") !== root.frameAdapters.join(" ")
                || frameLink.join(" ") !== root.frameLinkDevices.join(" ")
                || hidden.join(" ") !== root.hiddenWifiDevices.join(" ")) {
            root.frameAdapters = adapters;
            root.frameLinkDevices = frameLink;
            root.hiddenWifiDevices = hidden;
            root.devicesKnown = true;
            root.applyScan();
            // Steam made its profile after the saved list was read, as on a first pairing.
            if (frameLink.length > 0 && !root.frameProfile)
                getSavedConnections.running = true;
        } else if (newlyConnected.length > 0) {
            root.applyScan();
        }
        // The first list waits for this, since it must not scan when a Frame adapter is in.
        if (firstStatus)
            getNetworks.running = true;

        // The best state of any card wins, so a second card that is idle or
        // retrying cannot cover a connected one.
        const rank = ["disabled", "disconnected", "connecting", "connected"];
        let best = -1;
        for (const d of wifiDevices) {
            if (ignored(d.device))
                continue;
            const state = d.state.includes("disconnected") ? "disconnected"
                : d.state.includes("connected") ? "connected"
                : d.state.includes("connecting") ? "connecting"
                : d.state.includes("unavailable") ? "disabled" : "";
            best = Math.max(best, rank.indexOf(state));
        }
        let wifiStatus = best >= 0 ? rank[best] : "disconnected";
        if (wifiStatus === "connected" && connectivity === "limited")
            wifiStatus = "limited";
        // A join or drop re-reads the list for its ACTIVE flags now rather than at the
        // next scan. NetworkManager already knows them, so this run starts no scan.
        if (wifiStatus !== root.wifiStatus) {
            getNetworks.rescan = "no";
            getNetworks.running = true;
        }
        root.wifiStatus = wifiStatus;
        root.wifi = wifiStatus === "connected";
        // Not includes(): "disconnected" contains "connected".
        root.ethernet = devices.some(d => d.type === "ethernet" && d.state.startsWith("connected"));

        const connections = Rates.parseConnections(parts[2])
            .filter(c => c.name !== root.frameProfileName && !ignored(c.device));
        const ownWifi = connections.find(c => ownCards.includes(c.device));
        const first = connections[0];
        root.networkName = (first && isAdapter(first.device) && ownWifi ? ownWifi.name : first?.name) ?? "";
    }

    // One pass for status and name, so both judge the same devices.
    Process {
        id: updateStatus
        running: true
        command: ["sh", "-c", "for d in /sys/class/net/*; do [ -r \"$d/device/uevent\" ] || continue; "
            + "while read -r l; do case \"$l\" in PRODUCT=28de/2432/*) echo \"${d##*/}\" ;; esac; done < \"$d/device/uevent\"; done; "
            + "echo --devices--; nmcli -t -f DEVICE,TYPE,STATE,CONNECTION d status; "
            + "echo --active--; nmcli -t -f DEVICE,TYPE,NAME c show --active; "
            + "echo --connectivity--; nmcli -t -f CONNECTIVITY,WIFI g"]
        environment: ({
            LANG: "C",
            LC_ALL: "C"
        })
        stdout: StdioCollector {
            onStreamFinished: root.applyStatus(this.text)
        }
    }

    // Fetch saved Wi-Fi connection names
    Process {
        id: getSavedConnections
        running: true
        command: ["nmcli", "-t", "-f", "NAME,TYPE,TIMESTAMP", "connection", "show"]
        environment: ({
            LANG: "C",
            LC_ALL: "C"
        })
        stdout: StdioCollector {
            onStreamFinished: {
                const savedNames = new Set();
                const connectedNames = new Set();
                Rates.terseRows(text).forEach(([name, type, timestamp]) => {
                    if (type === "802-11-wireless") {
                        savedNames.add(name);
                        if (Number(timestamp) > 0)
                            connectedNames.add(name);
                    }
                });
                // The list can predate a connection the cards have already reported.
                for (const name of root.cardConnectionNames)
                    connectedNames.add(name);
                root.savedConnectionNames = savedNames;
                root.connectedConnectionNames = connectedNames;
                root.syncFrameProfile();
                // Redone from the last scan: asking nmcli again could start a scan.
                root.applyScan();
            }
        }
    }

    function syncFrameProfile() {
        const saved = root.savedConnectionNames.has(root.frameProfileName);
        if (saved)
            getFrameSsid.running = true;
        if (saved && !root.frameProfile) {
            // The headset's hotspot is on 6 GHz, where Wi-Fi allows only WPA3. Marked
            // on the object, since a page held for a prompt can show it after a forget.
            root.frameProfile = apComp.createObject(root, {
                lastIpcObject: { active: false, strength: 0, frequency: 0, ssid: root.frameProfileName, bssid: "", security: "WPA3", isSaved: true, frameProfile: true }
            });
        } else if (!saved && root.frameProfile) {
            const gone = root.frameProfile;
            // Not saved anymore, so a page still showing it offers no Forget.
            gone.lastIpcObject = Object.assign({}, gone.lastIpcObject, { isSaved: false });
            root.retiredNetworks.push(gone);
            root.frameProfile = null;
            root.freeRetiredNetworks();
        }
    }

    Process {
        id: getFrameSsid
        command: ["nmcli", "-g", "802-11-wireless.ssid", "connection", "show", "id", root.frameProfileName]
        environment: ({
            LANG: "C",
            LC_ALL: "C"
        })
        stdout: StdioCollector {
            onStreamFinished: {
                const ssid = (Rates.terseRows(this.text)[0] ?? [""])[0];
                if (ssid.length > 0 && ssid !== root.frameSsid) {
                    root.frameSsid = ssid;
                    root.applyScan();
                }
            }
        }
    }

    // Networks only a hidden Frame adapter sees are left out, and so is the
    // headset's hotspot whichever card sees it, since only Steam can join it.
    function applyScan() {
        if (!root.devicesKnown)
            return;
        const hotspots = new Set(root.scanRows.filter(n => n.active && root.frameLinkDevices.includes(n.device)).map(n => n.ssid));
        if (root.frameSsid.length > 0)
            hotspots.add(root.frameSsid);
        const allNetworks = root.scanRows
            .filter(n => n.ssid && n.ssid.length > 0 && !root.hiddenWifiDevices.includes(n.device) && !hotspots.has(n.ssid))
            .map(n => Object.assign({}, n, {
                onFrameAdapter: root.frameAdapters.includes(n.device),
                isSaved: root.savedConnectionNames.has(n.ssid),
                hasConnected: root.connectedConnectionNames.has(n.ssid)
            }));

        // Group networks by SSID and prioritize connected ones
        const networkMap = new Map();
        for (const network of allNetworks) {
            const existing = networkMap.get(network.ssid);
            if (!existing) {
                networkMap.set(network.ssid, network);
            } else {
                // Prioritize active/connected networks
                if (network.active && !existing.active) {
                    networkMap.set(network.ssid, network);
                } else if (!network.active && !existing.active) {
                    // If both are inactive, keep the one with better signal
                    if (network.strength > existing.strength) {
                        networkMap.set(network.ssid, network);
                    }
                }
                // If existing is active and new is not, keep existing
            }
        }

        const wifiNetworks = Array.from(networkMap.values());

        const rNetworks = root.wifiNetworks;

        // Matched by name, since the list above is one entry per name. Radio
        // and band change whenever the strongest radio does, and matching on
        // them would rebuild the object, taking the password prompt with it.
        const stillThere = ssid => wifiNetworks.some(n => n.ssid === ssid);
        // A network being joined stays until it is done with.
        const inUse = ap => ap.askingPassword || ap === root.wifiConnectTarget;

        const gone = rNetworks.filter(rn => !stillThere(rn.ssid) && !inUse(rn));
        for (const network of gone) {
            rNetworks.splice(rNetworks.indexOf(network), 1);
            root.retiredNetworks.push(network);
        }

        for (const network of wifiNetworks) {
            let match = rNetworks.find(n => n.ssid === network.ssid);
            // Back while a view still shows it: the same object keeps that row.
            const retired = match ? -1 : root.retiredNetworks.findIndex(n => n.ssid === network.ssid);
            if (retired >= 0) {
                match = root.retiredNetworks.splice(retired, 1)[0];
                rNetworks.push(match);
            }
            if (match) {
                match.lastIpcObject = network;
            } else {
                rNetworks.push(apComp.createObject(root, {
                    lastIpcObject: network
                }));
            }
        }

        root.reorderNetworks();
        root.freeRetiredNetworks();
    }

    Process {
        id: getNetworks
        // --rescan auto scans every card once the list is 30 s old, the Frame
        // adapter included, so it is off while one is plugged in.
        property string rescan: "auto"
        command: ["nmcli", "-g", "ACTIVE,SIGNAL,FREQ,SSID,BSSID,SECURITY,DEVICE", "d", "w", "list", "--rescan", root.frameAdapterPresent ? "no" : getNetworks.rescan]
        environment: ({
            LANG: "C",
            LC_ALL: "C"
        })
        onRunningChanged: {
            if (!running)
                getNetworks.rescan = "auto";
        }
        stdout: StdioCollector {
            onStreamFinished: {
                const PLACEHOLDER = "STRINGWHICHHOPEFULLYWONTBEUSED";
                const rep = new RegExp("\\\\:", "g");
                const rep2 = new RegExp(PLACEHOLDER, "g");

                root.scanRows = text.trim().split("\n").map(n => {
                    const net = n.replace(rep, PLACEHOLDER).split(":");
                    return {
                        active: net[0] === "yes",
                        strength: parseInt(net[1]),
                        frequency: parseInt(net[2]),
                        ssid: net[3]?.replace(rep2, ":") ?? "",
                        bssid: net[4]?.replace(rep2, ":") ?? "",
                        security: net[5] || "",
                        device: net[6] ?? ""
                    };
                });
                root.applyScan();
            }
        }
    }

    Component {
        id: apComp

        WifiAccessPoint {}
    }
}
