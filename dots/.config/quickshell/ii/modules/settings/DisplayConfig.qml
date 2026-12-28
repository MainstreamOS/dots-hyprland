import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.services.core
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.settings.display
import "display/display_cache.js" as DisplayCache
import qs.services.settings

ContentPage {
    id: displayConfigPage
    forceWidth: true

    // Emitted after the apply chain (writeProc → reloadProc) has finished —
    // the parent settings.qml listens for this and recenters its window so
    // the user doesn't have to drag it back to true centre after every
    // scale change. Wayland's QScreen change signals aren't reliable here.
    signal scaleApplied()

    // Laptops have an internal display panel (eDP/LVDS/DSI) or battery present.
    // UPower is read directly, since touching Battery starts that service in Settings.
    readonly property bool isLaptop: (displayConfigPage.monitors && displayConfigPage.monitors.some(m => /^(eDP|LVDS|DSI)/.test(m.name))) || (UPower.displayDevice.isLaptopBattery && !Config.options.battery.testMode)

    property var monitors: []
    property var pendingChanges: ({})
    // True for the duration of a canvas drag (see the arrangement-canvas
    // MouseArea), so the offset boxes don't mistake the re-clamping a drag
    // causes for the user typing.
    property bool draggingMonitor: false

    // Revert-after-apply state. Wayland gives no recovery if the user
    // applies a mode the panel can't drive (black screen, no TTY hint
    // back to the settings window). Each Apply takes the file's pre-
    // apply content as `revertSnapshot`, shows a banner with 15s
    // countdown after the reload completes, and writes the snapshot
    // back if the user doesn't click Keep. Closing settings or
    // navigating to another page is treated as "didn't see / can't
    // see" — Component.onDestruction triggers the revert too.
    property string lastReadMonitorsConf: ""
    property string revertSnapshot: ""
    // Commands a revert of the last Apply runs before it writes the file.
    property var revertSteps: []
    property bool revertPending: false
    property int revertSecondsRemaining: 0
    // Set true in applyAllChanges, consumed by reloadProc.onExited
    // to know whether the reload it just observed was an Apply (banner)
    // or a side-effect (no banner — e.g., the revertChanges() write,
    // setDefaultMonitor's general.lua cursor-table rewrite).
    property bool _showBannerAfterNextReload: false

    // Palette of colours for distinguishing monitors on the canvas
    readonly property var monitorColors: [
        Appearance.colors.colPrimary,
        Appearance.m3colors.m3tertiary,
        Appearance.m3colors.m3secondary,
        Appearance.m3colors.m3error,
    ]

    // Targets the Lua-config tree introduced in Hyprland 0.55.
    // monitors.lua holds per-monitor hl.monitor({...}) calls;
    // hyprlandGeneralPath holds the cursor block (default_monitor).
    property string monitorsConfPath: `${Quickshell.env("HOME")}/.config/hypr/monitors.lua`
    property string hyprlandGeneralPath: `${Quickshell.env("HOME")}/.config/hypr/hyprland/general.lua`
    property string defaultMonitor: ""
    // monitors.lua as last read, keyed by monitor name, in pendingChanges'
    // field names. hdrMode and the position offset come from the ii_* comments.
    property var conf: ({})
    // The fields of each block in monitors.lua as they are written there, keyed by monitor name.
    // Only blocks made of plain values: a hand-written one may need other parts of that file.
    property var confBlocks: ({})
    readonly property var confFields: ({
        bitdepth: ["bitdepth", parseInt],
        scale: ["scale", parseFloat],
        vrr: ["vrr", parseInt],
        mirror: ["mirror", String],
        cm: ["colorMode", String],
        max_luminance: ["maxLuminance", parseFloat],
        max_avg_luminance: ["maxAvgLuminance", parseFloat],
        min_luminance: ["minLuminance", parseFloat],
        sdr_max_luminance: ["sdrMaxLuminance", parseFloat],
        sdr_min_luminance: ["sdrMinLuminance", parseFloat],
        sdrbrightness: ["sdrBrightness", parseFloat],
        sdrsaturation: ["sdrSaturation", parseFloat],
        icc: ["iccProfile", String],
    })
    // Set to true for a monitor name once the calibration wizard has been completed
    // (this session through the wizard, or earlier when conf has a maxLuminance)
    property var hdrCalibratedMonitors: ({})

    // ICC profile state. iccProfileDir is the on-disk library; the import
    // flow copies user-picked .icc/.icm files into this dir so paths in
    // monitors.lua stay stable. iccProfiles is rescanned whenever a file
    // is added or removed.
    property string iccProfileDir: `${Quickshell.env("HOME")}/.icc-profiles`
    property var iccProfiles: []

    // Workspace-to-monitor bindings
    // "default" = Hyprland decides, "custom" = user assigns workspaces to monitors
    property string wsBindingMode: "default"
    // Map of workspace number (1–10) → monitor name. Empty string = unassigned.
    property var workspaceAssignments: ({})
    // Per-monitor count of 10-workspace rows shown (default 1 = workspaces 1–10)
    property var wsRowCounts: ({})

    // Centralized HDR default values — used by initPending, buildMonitorBlock,
    // hdrCalLoader, and fine-tune sliders so they stay in sync.
    readonly property var hdrDefaults: ({
        maxLuminance: 600, maxAvgLuminance: 400, minLuminance: 0,
        sdrMaxLuminance: 250, sdrMinLuminance: 0.005,
        sdrBrightness: 1.0, sdrSaturation: 1.0,
    })

    // Helper: update a single key in pendingChanges for a monitor and trigger bindings.
    function updatePending(monName, key, value) {
        let p = Object.assign({}, pendingChanges[monName] ?? {});
        p[key] = value;
        pendingChanges[monName] = p;
        pendingChanges = Object.assign({}, pendingChanges);
    }

    // Helper: merge multiple keys into pendingChanges for a monitor.
    function updatePendingBatch(monName, obj) {
        let p = Object.assign({}, pendingChanges[monName] ?? {}, obj);
        pendingChanges[monName] = p;
        pendingChanges = Object.assign({}, pendingChanges);
    }

    function assignWorkspace(wsNum, monName) {
        let a = Object.assign({}, workspaceAssignments);
        // If already assigned to this monitor, unassign
        if (a[wsNum] === monName) {
            delete a[wsNum];
        } else {
            a[wsNum] = monName;
        }
        workspaceAssignments = a;
    }

    function setDefaultMonitor(monitorName) {
        // The outgoing default becomes an ordinary monitor, and an ordinary
        // monitor without a mode has no flush position to offset from: its
        // bounds fall through to the unrestricted branch and it can be nudged
        // straight over whatever took its place. Hand it the same mode a
        // freshly seen monitor gets so it is bounded like any other.
        let previous = displayConfigPage.defaultMonitor;
        if (previous && previous !== monitorName) {
            let q = Object.assign({}, pendingChanges[previous] ?? {});
            if (!q.positionMode) {
                q.positionMode = "auto-center-right";
                pendingChanges[previous] = q;
            }
        }
        displayConfigPage.defaultMonitor = monitorName;
        // Force the new default to position 0x0
        let p = Object.assign({}, pendingChanges[monitorName] ?? {});
        p.x = 0;
        p.y = 0;
        p.offsetX = 0;
        p.offsetY = 0;
        delete p.positionMode;
        pendingChanges[monitorName] = p;
        pendingChanges = Object.assign({}, pendingChanges);

        displayConfigPage.monitors = defaultFirst(displayConfigPage.monitors);

        // Persist cursor.default_monitor into hyprland/general.lua's
        // `cursor = { ... }` table. We update the existing key if present,
        // otherwise insert it right after `cursor = {`. The rest of the
        // cursor table (zoom_factor, hotspot_padding, etc.) stays intact.
        let py =
            "import re\n" +
            "path = " + JSON.stringify(displayConfigPage.hyprlandGeneralPath) + "\n" +
            "name = " + JSON.stringify(monitorName) + "\n" +
            "try:\n" +
            "    content = open(path, 'r').read()\n" +
            "except FileNotFoundError:\n" +
            "    content = ''\n" +
            "# Rewrite existing default_monitor key inside the cursor table.\n" +
            "new_text, count = re.subn(\n" +
            "    r'(cursor\\s*=\\s*\\{[^}]*?default_monitor\\s*=\\s*\")[^\"]*(\")',\n" +
            "    r'\\g<1>' + name + r'\\g<2>',\n" +
            "    content, count=1, flags=re.S)\n" +
            "if count == 0:\n" +
            "    # No existing key — insert right after `cursor = {`.\n" +
            "    new_text = re.sub(\n" +
            "        r'(cursor\\s*=\\s*\\{)',\n" +
            "        r'\\1\\n        default_monitor = \"' + name + r'\",',\n" +
            "        content, count=1)\n" +
            "open(path, 'w').write(new_text)\n";
        // The reload only picks up the cursor setting: monitors.lua is unchanged, so the page
        // keeps its staged edits rather than re-reading them away.
        writeHyprlandProc.command = ["sh", "-c", 'python3 -c "$1" && hyprctl reload', "sh", py];
        writeHyprlandProc.running = false;
        writeHyprlandProc.running = true;
    }

    function defaultFirst(list) {
        return list.slice().sort((a, b) => (b.name === defaultMonitor) - (a.name === defaultMonitor));
    }

    function clearAllAssignments() {
        workspaceAssignments = ({});
    }

    // Keyed by monitor name (e.g. "DP-1").
    // Each entry: { vrr, tenBit, hdr, hdr*Luminance, colorBT2020 }
    // Populated from DisplayCache on revisits, then by capabilitiesProc on every visit.
    property var monitorCapabilities: ({})

    // Parallel startup barrier: general.lua (FileView), monitors.lua (FileView),
    // GPU/EDID capabilities (python3 -I, or the last visit's answer), and `hyprctl monitors all -j`
    // all run in 1 parallel pass. Once all four settle, applyParsedMonitors() builds
    // pendingChanges BEFORE assigning monitors so disabled switches snap without animating.
    property bool _generalReady: false
    property bool _monitorsConfReady: false
    property bool _capsReady: false
    property bool _monitorsReady: false
    property bool _startupComplete: false
    property bool _reloadPendingMonitorsConf: false
    property var _rawMonitors: null

    function tryFinalizeStartup() {
        if (_startupComplete) return;
        if (!_generalReady || !_monitorsConfReady || !_capsReady || !_monitorsReady) return;
        _startupComplete = true;
        if (_rawMonitors !== null)
            applyParsedMonitors(_rawMonitors);
    }

    // What a display suggests for HDR (its EDID), or our own values where it doesn't say.
    function capLuminance(caps, name) {
        const c = caps[name];
        return {
            maxLuminance: c?.hdrMaxLuminance ?? hdrDefaults.maxLuminance,
            maxAvgLuminance: c?.hdrMaxAvgLuminance ?? hdrDefaults.maxAvgLuminance,
            minLuminance: c?.hdrMinLuminance ?? hdrDefaults.minLuminance
        };
    }

    // Takes newly read capabilities, and moves the HDR values that came from the
    // old ones along. Anything edited or saved in monitors.lua stays.
    function updateCapabilities(caps) {
        const before = monitorCapabilities;
        if (JSON.stringify(caps) === JSON.stringify(before)) return;
        monitorCapabilities = caps;
        for (const name in pendingChanges) {
            const was = capLuminance(before, name), now = capLuminance(caps, name);
            const changed = {};
            for (const key in now) {
                if (now[key] !== was[key] && conf[name]?.[key] === undefined && pendingChanges[name][key] === was[key])
                    changed[key] = now[key];
            }
            if (Object.keys(changed).length > 0) updatePendingBatch(name, changed);
        }
    }

    function parseMonitorsConf() {
        _reloadPendingMonitorsConf = true;
        monitorsConfView.reload();
    }

    function parseGeneralLua(text) {
        let defaultMon = "";
        let inCursorBlock = false;
        (text || "").split("\n").forEach(line => {
            if (/^\s*cursor\s*=\s*\{/.test(line)) inCursorBlock = true;
            if (inCursorBlock) {
                let m = line.match(/^\s*default_monitor\s*=\s*"([^"]+)"/);
                if (m) defaultMon = m[1];
            }
            if (/^\s*\}/.test(line)) inCursorBlock = false;
        });
        if (defaultMon) displayConfigPage.defaultMonitor = defaultMon;
    }

    function parseMonitorsLua(text) {
        text = text || "";
        // Cache the raw file content so applyAllChanges can
        // snapshot it for the revert-after-apply banner. Stored
        // before any parsing so a revert restores the file byte-
        // for-byte (preserving comments, ordering, etc.).
        displayConfigPage.lastReadMonitorsConf = text;
        let result = {};
        const entry = name => (result[name] = result[name] ?? {});
        let wsAssignments = {};
        let hasAnyWsBinding = false;

        // Lua format: each monitor is `hl.monitor({ output = "DP-1", ... })`
        // and workspace bindings are `hl.workspace_rule({ workspace = "1", monitor = "DP-1" })`.
        // HDR-mode metadata is persisted as a Lua comment `-- ii_hdr_mode:NAME = N`.
        //
        // Strip surrounding quotes/trailing-comma from a captured Lua value.
        const stripLua = v => String(v).replace(/^\s*"/, "").replace(/"?,?\s*$/, "").trim();
        const plainField = /^(\w+\s*=\s*("[^"]*"|-?[\d.]+|true|false)\s*,?\s*)?(--.*)?$/;
        let blocks = {};
        let blockLines = null;
        let currentBlock = null;
        text.split("\n").forEach(line => {
            let trimmed = line.trim();

            // ── hl.monitor({ block start ──────────────────────────────
            if (/^hl\.monitor\s*\(\s*\{/.test(trimmed)) {
                currentBlock = {};
                blockLines = /\{\s*(--.*)?$/.test(trimmed) ? [] : null;
                return;
            }
            if (currentBlock !== null) {
                if (/^\}\s*\)/.test(trimmed) || trimmed === "}") {
                    // End of block: commit parsed values. The ii_* comments
                    // come before their block and already sit in the entry.
                    let name = currentBlock["output"];
                    if (name) {
                        const e = entry(name);
                        for (const k in displayConfigPage.confFields) {
                            const f = displayConfigPage.confFields[k];
                            if (currentBlock[k]) e[f[0]] = f[1](currentBlock[k]);
                        }
                        let pos = currentBlock["position"] ?? "";
                        if (pos.startsWith("auto-center-")) e.positionMode = pos;
                        if (blockLines) blocks[name] = blockLines;
                    }
                    currentBlock = null;
                } else {
                    if (!plainField.test(trimmed)) blockLines = null;
                    else if (blockLines) blockLines.push(line);
                    let kv = trimmed.match(/^(\w+)\s*=\s*(.+?),?\s*$/);
                    if (kv) currentBlock[kv[1]] = stripLua(kv[2]);
                }
                return;
            }

            // ── HDR mode metadata (persisted as a Lua comment) ────────
            let mh = trimmed.match(/^--\s*ii_hdr_mode:(\S+)\s*=\s*(\d+)/);
            if (mh) entry(mh[1]).hdrMode = parseInt(mh[2]);

            // ── Position offset metadata (persisted as a Lua comment) ──
            // Format: -- ii_position_offset:NAME = mode,offsetX,offsetY
            // Written whenever buildMonitorBlock writes a literal "XxY"
            // position, which can't carry the mode or offset on its own.
            let mo = trimmed.match(/^--\s*ii_position_offset:(\S+)\s*=\s*([\w-]+),(-?\d+),(-?\d+)/);
            if (mo) {
                const e = entry(mo[1]);
                e.positionMode = mo[2];
                e.offsetX = parseInt(mo[3], 10);
                e.offsetY = parseInt(mo[4], 10);
            }

            // ── Workspace bindings — hl.workspace_rule({ workspace = "N", monitor = "DP-1" })
            let mw = line.match(/hl\.workspace_rule\(\{\s*workspace\s*=\s*"(\d+)"\s*,\s*monitor\s*=\s*"([^"]+)"/);
            if (mw) {
                wsAssignments[parseInt(mw[1])] = mw[2];
                hasAnyWsBinding = true;
            }
        });

        displayConfigPage.conf = result;
        displayConfigPage.confBlocks = blocks;
        // Any monitor that already has max_luminance in conf has been calibrated before
        let calibrated = Object.assign({}, displayConfigPage.hdrCalibratedMonitors);
        for (const n in result)
            if (result[n].maxLuminance !== undefined) calibrated[n] = true;
        displayConfigPage.hdrCalibratedMonitors = calibrated;
        displayConfigPage.workspaceAssignments = wsAssignments;
        // Show the extra 10-workspace rows for any binding beyond 10 so
        // reopened pages don't hide (and Apply doesn't drop) them.
        let rc = Object.assign({}, displayConfigPage.wsRowCounts);
        for (const ws in wsAssignments) {
            const mon = wsAssignments[ws];
            rc[mon] = Math.max(rc[mon] ?? 1, Math.ceil(parseInt(ws) / 10));
        }
        displayConfigPage.wsRowCounts = rc;
        displayConfigPage.wsBindingMode = hasAnyWsBinding ? "custom" : "default";
    }

    function applyParsedMonitors(parsed) {
        // Ensure a default monitor is always set: with no cursor
        // block in general.lua, fall back to whichever monitor is
        // at 0x0, or the first monitor.
        if (!displayConfigPage.defaultMonitor ||
            !parsed.find(m => m.name === displayConfigPage.defaultMonitor)) {
            let atOrigin = parsed.find(m => m.x === 0 && m.y === 0);
            displayConfigPage.defaultMonitor = atOrigin
                ? atOrigin.name
                : (parsed.length > 0 ? parsed[0].name : "");
        }
        // Drop the sections first: with pendingChanges empty, a live one's
        // offset box falls to 0 and stores that as its display's only entry.
        displayConfigPage.monitors = [];
        // Populate pendingChanges before assigning monitors so each
        // monitor section mounts with its real enabled/settings state
        // instead of falling back to defaults and animating afterward.
        displayConfigPage.pendingChanges = ({});
        lidClosedPanelView.reload();
        parsed.forEach(m => displayConfigPage.initPending(m));
        displayConfigPage.pendingChanges = Object.assign({}, displayConfigPage.pendingChanges);
        displayConfigPage.monitors = displayConfigPage.defaultFirst(parsed);
    }

    // Capability detection for VRR and 10-bit, from the GPU driver alone:
    //
    // - amdgpu, i915, xe: safe, features allowed
    // - nvidia >= 581: modern nvidia-open, safe
    // - nvidia < 581: legacy (580xx/470xx/390xx), features blocked
    // - nouveau, radeon, unknown: features blocked
    Process {
        id: capabilitiesProc
        command: ["python3", "-I", "-c", `
import os, json, glob

def card_driver(card):
    try:
        return os.path.basename(os.readlink(os.path.join(card, 'device', 'driver')))
    except Exception:
        return ''

def nvidia_is_legacy():
    # nvidia-580xx-dkms is frozen at 580.x and will never exceed it.
    # nvidia-open will only increase from here. >= 581 means modern safe driver.
    try:
        v = open('/sys/module/nvidia/version').read().strip()
        return int(v.split('.')[0]) < 581
    except Exception:
        return True   # cannot confirm — treat as legacy to be safe

result = {}
for card in sorted(glob.glob('/sys/class/drm/card[0-9]')):
    driver  = card_driver(card)
    card_id = os.path.basename(card)

    if driver in ('amdgpu', 'i915', 'xe'):
        allowed = True
    elif driver == 'nvidia':
        allowed = not nvidia_is_legacy()
    else:
        # nouveau, radeon, unknown: conservatively disabled
        allowed = False

    for conn_dir in sorted(glob.glob(f'/sys/class/drm/{card_id}-*/')):
        conn_full = os.path.basename(conn_dir.rstrip('/'))
        name = '-'.join(conn_full.split('-')[1:])
        if 'Writeback' in name:
            continue

        # HDR + Colorimetry: walk the EDID's CTA-861 extension blocks
        # once, picking out two extended-tag blocks we care about:
        #
        #   ext-tag 6: HDR Static Metadata Data Block (CTA-861-G § 7.5.13)
        #     desired_max_luminance     = 50 * 2 ** (byte / 32)   cd/m²
        #     desired_max_frame_avg     = 50 * 2 ** (byte / 32)   cd/m²
        #     desired_min_luminance     = (max * (byte/255)**2) / 100
        #     Layout: pos+1 ext_tag=6, pos+2 eotf, pos+3 SM, pos+4..6 lum
        #
        #   ext-tag 5: Colorimetry Data Block (CTA-861-G § 7.5.5)
        #     pos+2 bits encode panel-supported colorspaces:
        #       bit 0: xvYCC601    bit 4: opRGB (Adobe RGB)
        #       bit 1: xvYCC709    bit 5: BT2020 cYCC
        #       bit 2: sYCC601     bit 6: BT2020 YCC
        #       bit 3: opYCC601    bit 7: BT2020 RGB
        #     The BT2020 bits drive the BT2020 pill: panels that don't
        #     advertise that gamut shouldn't be silently mapped to it.
        hdr = False
        hdr_max = None
        hdr_avg = None
        hdr_min = None
        color_bt2020 = False
        try:
            edid = open(os.path.join(conn_dir, 'edid'), 'rb').read()
            for blk in range(1, len(edid) // 128):
                b = edid[blk*128:(blk+1)*128]
                if len(b) < 128 or b[0] != 0x02:
                    continue
                dtd_off = b[2]
                pos = 4
                while pos < dtd_off and pos < 128:
                    t = (b[pos] >> 5) & 0x07
                    ln = b[pos] & 0x1F
                    if pos + 1 + ln > 128:
                        break
                    if t == 7 and ln >= 2 and b[pos+1] == 6:
                        hdr = True
                        if ln >= 4:
                            hdr_max = round(50 * (2 ** (b[pos+4] / 32.0)))
                        if ln >= 5:
                            hdr_avg = round(50 * (2 ** (b[pos+5] / 32.0)))
                        if ln >= 6 and hdr_max is not None:
                            hdr_min = round(hdr_max * ((b[pos+6] / 255.0) ** 2) / 100, 4)
                    elif t == 7 and ln >= 2 and b[pos+1] == 5:
                        f = b[pos+2]
                        color_bt2020 = bool(f & 0xE0)   # bits 5/6/7
                    pos += 1 + ln
        except Exception:
            pass

        result[name] = {
            'vrr': allowed,
            'tenBit': allowed,
            'hdr': hdr,
            'hdrMaxLuminance':    hdr_max,
            'hdrMaxAvgLuminance': hdr_avg,
            'hdrMinLuminance':    hdr_min,
            'colorBT2020': color_bt2020,
        }

print(json.dumps(result))
`]
        stdout: StdioCollector { id: capabilitiesOut }
        onExited: {
            try {
                const parsed = JSON.parse(capabilitiesOut.text.trim());
                DisplayCache.setCapabilities(parsed);
                displayConfigPage.updateCapabilities(parsed);
            } catch(e) {
                console.warn("Failed to parse monitor capabilities:", e);
            }
            displayConfigPage._capsReady = true;
            displayConfigPage.tryFinalizeStartup();
        }
    }

    // Read monitors.lua via FileView in parallel with general.lua, capabilities, and hyprctl.
    FileView {
        id: monitorsConfView
        path: displayConfigPage.monitorsConfPath
        printErrors: false
        onLoaded: {
            displayConfigPage.parseMonitorsLua(text());
            displayConfigPage._monitorsConfReady = true;
            if (displayConfigPage._reloadPendingMonitorsConf) {
                displayConfigPage._reloadPendingMonitorsConf = false;
                displayConfigPage.refreshMonitors();
            } else {
                displayConfigPage.tryFinalizeStartup();
            }
        }
        onLoadFailed: {
            displayConfigPage.parseMonitorsLua("");
            displayConfigPage._monitorsConfReady = true;
            if (displayConfigPage._reloadPendingMonitorsConf) {
                displayConfigPage._reloadPendingMonitorsConf = false;
                displayConfigPage.refreshMonitors();
            } else {
                displayConfigPage.tryFinalizeStartup();
            }
        }
    }

    // Named while a closed lid is what turned the built-in screen off, which clamshell.sh undoes
    // when it opens, so the page never saves that as a choice.
    FileView {
        id: lidClosedPanelView
        path: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/mainstream/clamshell-internal-monitor"
        printErrors: false
        blockAllReads: true
    }
    function offForLid(name) {
        return /^(eDP|LVDS|DSI)-/.test(name) && lidClosedPanelView.text().trim().length > 0;
    }

    // Read hyprland/general.lua via FileView to get cursor.default_monitor.
    FileView {
        id: generalConfView
        path: displayConfigPage.hyprlandGeneralPath
        printErrors: false
        onLoaded: {
            displayConfigPage.parseGeneralLua(text());
            displayConfigPage._generalReady = true;
            displayConfigPage.tryFinalizeStartup();
        }
        onLoadFailed: {
            displayConfigPage._generalReady = true;
            displayConfigPage.tryFinalizeStartup();
        }
    }

    function refreshMonitors() {
        monitorProc.running = false;
        monitorProc.running = true;
    }

    // Snap scale to the nearest 1/120 to avoid floating point drift —
    // Wayland's fractional-scale protocol expresses every scale in 120ths,
    // so this is the finest grid a scale can actually take effect at.
    function snapScale(scale) {
        return Math.round(scale * 120) / 120;
    }

    // A profile path goes into monitors.lua between Lua quotes, so one that can't sit there
    // is never written (imports are renamed to avoid these; a file dropped in by hand isn't).
    function iccPathWritable(path) {
        return !/["\\\x00-\x1f]/.test(path);
    }

    function buildMonitorBlock(name, m, layout, literalAuto) {
        let snapped = snapScale(m.scale);
        let scale = (Math.round(snapped * 1e6) / 1e6).toString();
        let isDefault = name === displayConfigPage.defaultMonitor;
        // Clamped through the same bounds as the UI/canvas so this can
        // never persist (or apply) an offset that would overlap another display.
        let off = clampOffset(m.positionMode, m.offsetX ?? 0, m.offsetY ?? 0);
        let hasOffset = !isDefault && (off.x !== 0 || off.y !== 0);
        // The auto-center-* keyword carries no offset, and Hyprland can order several auto-placed
        // displays unlike the canvas, so those get the drawn position plus an ii_position_offset comment.
        let literal = !isDefault && (hasOffset || (literalAuto && !!m.positionMode && isArranged(m)));
        let pos;
        if (isDefault) {
            pos = "0x0";
        } else if (literal) {
            let resolved = layout[name] ?? { x: m.x ?? 0, y: m.y ?? 0 };
            pos = `${resolved.x}x${resolved.y}`;
        } else {
            pos = m.positionMode ?? `${m.x}x${m.y}`;
        }
        // A display that has never been on has no mode of its own yet.
        let mode = m.width > 0 ? `${m.width}x${m.height}@${m.refreshRate.toFixed(6)}` : "preferred";
        // An ICC profile replaces Hyprland's color management, HDR included.
        let icc = iccPathWritable(m.iccProfile ?? "") ? (m.iccProfile ?? "") : "";
        let colorMode = m.colorMode ?? "srgb";
        let isHdr = !icc && (colorMode === "hdr" || colorMode === "hdredid");
        let hdrMode = isHdr ? (m.hdrMode ?? 0) : 0;  // 0=none, 1=Fullscreen Only, 2=Always On
        // HDR forces 10-bit; otherwise use the stored bitdepth
        let bitdepth = isHdr ? 10 : (m.bitdepth ?? 8);

        let lines = [];
        // Persist HDR mode as a Lua comment so it survives reloads.
        if (hdrMode > 0)
            lines.push(`-- ii_hdr_mode:${name} = ${hdrMode}`);
        if (literal && m.positionMode)
            lines.push(`-- ii_position_offset:${name} = ${m.positionMode},${off.x},${off.y}`);
        // Lua hl.monitor({...}) call. Strings get quoted, numbers and booleans bare.
        // A display that's off keeps the rest of its settings for when it's back on.
        lines.push(`hl.monitor({`);
        lines.push(`    output = "${name}",`);
        if (!m.enabled)
            lines.push(`    disabled = true,`);
        lines.push(`    mode = "${mode}",`);
        lines.push(`    position = "${pos}",`);
        lines.push(`    scale = "${scale}",`);
        lines.push(`    transform = ${m.transform},`);
        if (bitdepth !== 8)          lines.push(`    bitdepth = ${bitdepth},`);
        if ((m.vrr ?? 0) !== 0)      lines.push(`    vrr = ${m.vrr},`);
        if (m.mirror)                lines.push(`    mirror = "${m.mirror}",`);
        // "Fullscreen Only" (1, default): don't write cm=hdr. Hyprland's
        // render:cm_auto_hdr, which general.lua turns on for this mode, handles
        // fullscreen HDR switching.
        // "Always On" (2): write cm=hdr/hdredid as usual.
        if (icc)
            lines.push(`    icc = "${icc}",`);
        else if (colorMode !== "auto" && !(isHdr && hdrMode === 1))
            lines.push(`    cm = "${colorMode}",`);
        if (isHdr) {
            let d = displayConfigPage.hdrDefaults;
            lines.push(`    sdrbrightness = ${(m.sdrBrightness   ?? d.sdrBrightness).toFixed(3)},`);
            lines.push(`    sdrsaturation = ${(m.sdrSaturation   ?? d.sdrSaturation).toFixed(3)},`);
            lines.push(`    sdr_min_luminance = ${(m.sdrMinLuminance ?? d.sdrMinLuminance).toFixed(4)},`);
            lines.push(`    sdr_max_luminance = ${Math.round(m.sdrMaxLuminance ?? d.sdrMaxLuminance)},`);
            if (colorMode === "hdr") {
                lines.push(`    min_luminance = ${(m.minLuminance    ?? d.minLuminance).toFixed(4)},`);
                lines.push(`    max_luminance = ${Math.round(m.maxLuminance    ?? d.maxLuminance)},`);
                lines.push(`    max_avg_luminance = ${Math.round(m.maxAvgLuminance ?? d.maxAvgLuminance)},`);
            }
            lines.push(`    sdr_eotf = "srgb",`);
        }
        lines.push(`})`);
        return lines.join("\n");
    }

    // What monitors.lua already has for a display that isn't connected now. Its fixed position goes
    // back to a side: as the default it was at 0x0, where the display that stands in for it is.
    function buildAwayBlock(name) {
        const c = conf[name] ?? {};
        const side = (c.positionMode ?? "").startsWith("auto-center-") ? c.positionMode : "auto-center-right";
        let lines = [];
        if (c.hdrMode > 0)
            lines.push(`-- ii_hdr_mode:${name} = ${c.hdrMode}`);
        if (c.offsetX !== undefined)
            lines.push(`-- ii_position_offset:${name} = ${side},${c.offsetX},${c.offsetY}`);
        lines.push(`hl.monitor({`);
        for (const line of confBlocks[name])
            lines.push(line.replace(/^(\s*position\s*=\s*)"-?\d+x-?\d+"/, `$1"${side}"`));
        lines.push(`})`);
        return lines.join("\n");
    }

    // Writes the entire monitors.lua from current pendingChanges for
    // every monitor at once, then reloads once.
    function applyAllChanges() {
        if (monitors.length === 0) return;
        // Clicking Apply again shows the screen is readable, and a countdown left running
        // would write the previous file back over this one.
        if (revertPending) keepChanges();
        // Snapshot the file's pre-apply content so the revert banner can
        // restore it. lastReadMonitorsConf is updated whenever
        // readConfProc finishes (page load + every successful apply
        // chain), so it always reflects the most recent on-disk state.
        revertSnapshot = lastReadMonitorsConf;
        _showBannerAfterNextReload = true;
        // Build full monitors.lua content from all pending changes
        const layout = displayConfigPage.arrangedLayout;
        const literalAuto = monitors.filter(mon => {
            const p = pendingChanges[mon.name] ?? {};
            return mon.name !== defaultMonitor && !!p.positionMode && isArranged(p);
        }).length > 1;
        // First in the file, since the last block that fits a display is the one that counts.
        const connected = name => monitors.some(mon => mon.name === name
            || (name.startsWith("desc:") && (mon.description ?? "").startsWith(name.slice(5).trim())));
        let blocks = Object.keys(confBlocks).filter(name => !connected(name)).map(buildAwayBlock);
        monitors.forEach(mon => {
            blocks.push(buildMonitorBlock(mon.name, pendingChanges[mon.name] ?? {}, layout, literalAuto));
        });
        // Append workspace-monitor bindings if in custom mode (Lua syntax).
        if (wsBindingMode === "custom") {
            let wsLines = [];
            const bound = Object.keys(workspaceAssignments).map(Number).filter(n => n >= 1).sort((a, b) => a - b);
            for (const ws of bound) {
                wsLines.push(`hl.workspace_rule({ workspace = "${ws}", monitor = "${workspaceAssignments[ws]}" })`);
            }
            if (wsLines.length > 0) blocks.push(wsLines.join("\n"));
        }
        let fileContent = blocks.join("\n\n") + "\n";
        // An output that stops duplicating another has to reconnect before the reload,
        // or Hyprland leaves it without a wl_output and the shell cannot draw on it.
        const standalone = monitors.map(mon => mon.name).filter(name => {
            const source = pendingChanges[name]?.mirror ?? "";
            return source === "" || pendingChanges[source]?.enabled === false;
        });
        const steps = [[lidScript, "detach"].concat(standalone)];
        // Turned off here by choice, so opening the lid mustn't turn it back on.
        if (monitors.some(mon => pendingChanges[mon.name]?.enabled === false && offForLid(mon.name)))
            steps.push(["rm", "-f", lidClosedPanelView.path]);
        // Reloading with an output newly off and others still set to duplicate it, or newly on
        // together with its duplicates, leaves clients without any screen for a moment. Such an
        // output is turned off or on before the reload, here and in a revert.
        const duplicatesAfter = source => monitors.map(mon => mon.name).filter(name =>
            pendingChanges[name]?.enabled && pendingChanges[name]?.mirror === source);
        const duplicatesBefore = source => monitors.filter(mon => !mon.disabled && conf[mon.name]?.mirror === source).map(mon => mon.name);
        const revert = [];
        monitors.forEach(mon => {
            const on = !!pendingChanges[mon.name]?.enabled;
            if (on === !mon.disabled) return;
            const after = duplicatesAfter(mon.name);
            const before = duplicatesBefore(mon.name);
            if (after.length > 0) steps.push(on ? [lidScript, "on", mon.name].concat(after) : [lidScript, "off", mon.name]);
            if (before.length === 0) return;
            if (on) revert.push([lidScript, "detach"].concat(before), [lidScript, "off", mon.name]);
            else revert.push([lidScript, "on", mon.name].concat(before));
        });
        revertSteps = revert;
        runWrite(writeConfScript(steps, fileContent));
    }

    readonly property string lidScript: `${Quickshell.env("HOME")}/.config/hypr/hyprland/scripts/clamshell.sh`

    // Python that runs each command in turn before the file is written; a missing script is skipped.
    function stepsScript(steps) {
        return "import subprocess\n" +
            "for step in " + JSON.stringify(steps) + ":\n" +
            "    try:\n" +
            "        subprocess.run(step)\n" +
            "    except OSError:\n" +
            "        pass\n";
    }

    // A JSON string is also a valid Python string literal.
    function writeConfScript(steps, content) {
        return stepsScript(steps) +
            "open(" + JSON.stringify(monitorsConfPath) + ", 'w').write(" + JSON.stringify(content) + ")\n";
    }

    function runWrite(py) {
        writeProc.command = ["python3", "-c", py];
        writeProc.running = false;
        writeProc.running = true;
    }

    // User clicked "Keep" on the revert banner — accept the new config.
    // The next applyAllChanges() call will snapshot the now-current
    // file contents (lastReadMonitorsConf was already refreshed by the
    // Apply chain's parseMonitorsConf), so subsequent reverts go to
    // *this* state, not the older one.
    function keepChanges() {
        revertCountdownTimer.stop();
        revertPending = false;
        revertSecondsRemaining = 0;
    }

    // User clicked "Revert", the 15s timer expired, or the page is
    // about to be destroyed. Writes the snapshot back through the
    // existing writeProc → reloadProc chain. _showBannerAfterNextReload
    // is already false at this point (cleared when the original Apply's
    // banner came up), so this reload won't trigger a fresh banner.
    // An empty snapshot is a real state too: monitors.lua was missing or empty.
    function revertChanges() {
        revertCountdownTimer.stop();
        revertPending = false;
        revertSecondsRemaining = 0;
        runWrite(writeConfScript(revertSteps, revertSnapshot));
    }

    // Fires the revert via Quickshell.execDetached so it survives the
    // page being destroyed (e.g. user navigates to another settings tab
    // or closes the settings window without clicking Keep). Mirrors
    // revertChanges() but doesn't need any QML state afterward — the
    // page is going away.
    function revertChangesDetached() {
        let py = writeConfScript(revertSteps, revertSnapshot) +
            "subprocess.run(['hyprctl', 'reload'])\n" +
            "subprocess.run(" + JSON.stringify(inViewCommand) + ")\n";
        Quickshell.execDetached(["python3", "-c", py]);
    }

    Timer {
        id: revertCountdownTimer
        interval: 1000
        repeat: true
        onTriggered: {
            displayConfigPage.revertSecondsRemaining--;
            if (displayConfigPage.revertSecondsRemaining <= 0)
                displayConfigPage.revertChanges();
        }
    }

    function parseMode(modeStr) {
        let match = modeStr.match(/^(\d+)x(\d+)@([\d.]+)Hz$/);
        if (!match) return null;
        return {
            width: parseInt(match[1]),
            height: parseInt(match[2]),
            refreshRate: parseFloat(match[3]),
            label: `${match[1]}x${match[2]} @ ${parseFloat(match[3]).toFixed(2)} Hz`
        };
    }

    function initPending(monitor) {
        let name = monitor.name;
        if (!pendingChanges[name]) {
            let isDefault = name === displayConfigPage.defaultMonitor;
            const c = conf[name] ?? {};
            const suggested = capLuminance(monitorCapabilities, name);
            pendingChanges[name] = {
                width: monitor.width,
                height: monitor.height,
                refreshRate: monitor.refreshRate,
                x: monitor.x,
                y: monitor.y,
                // monitors.lua holds the exact value; hyprctl's JSON rounds
                // scale to 2 decimals, which corrupts 1.875 and friends.
                scale: c.scale ?? monitor.scale,
                transform: monitor.transform,
                enabled: !monitor.disabled || offForLid(name),
                bitdepth: c.bitdepth ?? 8,
                vrr: c.vrr ?? 0,
                mirror: c.mirror ?? "",
                positionMode: isDefault ? undefined : (c.positionMode ?? "auto-center-right"),
                offsetX: isDefault ? 0 : (c.offsetX ?? 0),
                offsetY: isDefault ? 0 : (c.offsetY ?? 0),
                // If hdrMode is "Fullscreen Only" (1), cm=hdr isn't in the config file,
                // but the UI still needs to show HDR as the active color mode.
                colorMode: (c.hdrMode === 1 && !c.colorMode)
                    ? "hdr" : (c.colorMode ?? "auto"),
                hdrMode: c.hdrMode ?? ((c.colorMode === "hdr" || c.colorMode === "hdredid") ? 2 : 0),
                iccProfile: c.iccProfile ?? "",
                // HDR luminance fallback chain: existing user value
                // from monitors.lua → manufacturer-suggested defaults
                // from EDID (CTA-861 HDR Static Metadata block, parsed
                // by capabilitiesProc) → hardcoded fallback. Means most
                // HDR users won't need to run the calibration wizard
                // at all to get sensible starting values; the wizard
                // becomes "fine-tune" rather than "set up from scratch".
                maxLuminance:    c.maxLuminance    ?? suggested.maxLuminance,
                maxAvgLuminance: c.maxAvgLuminance ?? suggested.maxAvgLuminance,
                minLuminance:    c.minLuminance    ?? suggested.minLuminance,
                sdrMaxLuminance: c.sdrMaxLuminance ?? hdrDefaults.sdrMaxLuminance,
                sdrMinLuminance: c.sdrMinLuminance ?? hdrDefaults.sdrMinLuminance,
                sdrBrightness:   c.sdrBrightness   ?? hdrDefaults.sdrBrightness,
                sdrSaturation:   c.sdrSaturation   ?? hdrDefaults.sdrSaturation,
            };
        }
    }

    // The logical footprint a monitor occupies in Hyprland's coordinate space,
    // which is what x/y are expressed in.  Mode width/height are pixels, so
    // rotate (transforms 1/3/5/7 are 90°/270°) and divide by the scale.
    // Uses the pending/monitors.lua scale, never hyprctl's 2-decimal rounding.
    function logicalSize(monName, p, mon) {
        let scale = p.scale ?? conf[monName]?.scale ?? mon.scale;
        if (!(scale > 0)) scale = 1;
        let rot   = ((p.transform ?? mon.transform ?? 0) % 2) === 1;
        let pxW   = p.width  ?? mon.width;
        let pxH   = p.height ?? mon.height;
        return {
            width:  Math.round((rot ? pxH : pxW) / scale),
            height: Math.round((rot ? pxW : pxH) / scale)
        };
    }

    // Safe offsetX/offsetY range for a position mode. The axis the mode
    // already snaps flush against the displays placed before it on (X for
    // left/right, Y for up/down) can only move further away from them:
    // moving back the other way re-enters their footprint and Hyprland
    // rejects the whole layout as overlapping. The perpendicular axis never
    // touches them regardless of value, so it's left unrestricted.
    // An offset held inside what its mode allows. Every place that reads or
    // writes one goes through here, so a value can only enter the config,
    // the canvas or the file already inside its bounds.
    function clampOffset(mode, x, y) {
        let b = offsetBoundsFor(mode);
        return { x: Math.max(b.xMin, Math.min(b.xMax, Math.round(x || 0))),
                 y: Math.max(b.yMin, Math.min(b.yMax, Math.round(y || 0))) };
    }

    function offsetBoundsFor(mode) {
        const FAR = 10000;
        switch (mode) {
            case "auto-center-right": return { xMin: 0,    xMax: FAR,  yMin: -FAR, yMax: FAR  };
            case "auto-center-left":  return { xMin: -FAR, xMax: 0,    yMin: -FAR, yMax: FAR  };
            case "auto-center-up":    return { xMin: -FAR, xMax: FAR,  yMin: -FAR, yMax: 0    };
            case "auto-center-down":  return { xMin: -FAR, xMax: FAR,  yMin: 0,    yMax: FAR  };
            // No mode means no flush position to measure an offset from, so
            // there is nothing an offset could safely mean: it stays put.
            default:                  return { xMin: 0,    xMax: 0,    yMin: 0,    yMax: 0    };
        }
    }

    // The flush (zero-offset) spot for an auto-center-* mode against the extents placed so
    // far, centered the way Hyprland does it; null for no mode (callers use raw x/y).
    function basePosFor(mode, ext, size) {
        const midX = ext.left + Math.round((ext.right - ext.left - size.width) / 2);
        const midY = ext.up + Math.round((ext.down - ext.up - size.height) / 2);
        switch (mode) {
            case "auto-center-right": return { x: ext.right,              y: midY };
            case "auto-center-left":  return { x: ext.left - size.width,  y: midY };
            case "auto-center-up":    return { x: midX, y: ext.up - size.height };
            case "auto-center-down":  return { x: midX, y: ext.down };
            default:                  return null;
        }
    }

    // Displays that are off or duplicating another take no room in the layout.
    function isArranged(p) {
        return p.enabled !== false && !p.mirror;
    }

    // Where each display lands, as Hyprland places them: the default at 0x0, then the rest in
    // id order against the extents of those placed before (kept as ext for dragMonitorTo).
    function arrange() {
        const out = {};
        const defName = displayConfigPage.defaultMonitor;
        const defMon = monitors.find(m => m.name === defName);
        const ext = { left: 0, right: 0, up: 0, down: 0 };
        if (defMon) {
            const dp = pendingChanges[defName] ?? {};
            const s = logicalSize(defName, dp, defMon);
            ext.right = s.width;
            ext.down = s.height;
            out[defName] = { x: dp.x ?? defMon.x, y: dp.y ?? defMon.y, ext: null };
        }
        const rest = monitors.filter(m => m.name !== defName).sort((a, b) => a.id - b.id);
        for (const mon of rest) {
            const p = pendingChanges[mon.name] ?? {};
            const before = Object.assign({}, ext);
            const size = logicalSize(mon.name, p, mon);
            // Clamped here (not just at input time) so a stale or hand-edited
            // offset can never resolve to an overlapping position.
            const off = clampOffset(p.positionMode, p.offsetX ?? 0, p.offsetY ?? 0);
            const base = defMon ? basePosFor(p.positionMode, before, size) : null;
            const x = (base ? base.x : (p.x ?? mon.x)) + off.x;
            const y = (base ? base.y : (p.y ?? mon.y)) + off.y;
            out[mon.name] = { x: x, y: y, ext: before };
            if (isArranged(p)) {
                ext.left = Math.min(ext.left, x);
                ext.up = Math.min(ext.up, y);
                ext.right = Math.max(ext.right, x + size.width);
                ext.down = Math.max(ext.down, y + size.height);
            }
        }
        return out;
    }

    // Cached output of arrange(), recomputed once whenever monitors,
    // defaultMonitor, pendingChanges, or conf changes instead of N+2 times
    // per drag frame across dragMonitorTo, canvasLayout, and each monRect.
    readonly property var arrangedLayout: {
        const _m = displayConfigPage.monitors;
        const _d = displayConfigPage.defaultMonitor;
        const _p = displayConfigPage.pendingChanges;
        const _c = displayConfigPage.conf;
        return displayConfigPage.arrange();
    }

    // Compute canvas scale factor and offset so all monitors fit
    function canvasLayout(canvasWidth, canvasHeight, padding) {
        if (monitors.length === 0) return { scale: 1, offsetX: 0, offsetY: 0 };

        const placed = displayConfigPage.arrangedLayout;
        let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
        for (const mon of monitors) {
            let pos = placed[mon.name];
            if (!pos) return { scale: 1, offsetX: 0, offsetY: 0 };
            let sz  = logicalSize(mon.name, pendingChanges[mon.name] ?? {}, mon);
            minX = Math.min(minX, pos.x);
            minY = Math.min(minY, pos.y);
            maxX = Math.max(maxX, pos.x + sz.width);
            maxY = Math.max(maxY, pos.y + sz.height);
        }

        let totalW = maxX - minX;
        let totalH = maxY - minY;
        if (totalW <= 0 || totalH <= 0) return { scale: 1, offsetX: 0, offsetY: 0 };

        let scaleX = (canvasWidth  - padding * 2) / totalW;
        let scaleY = (canvasHeight - padding * 2) / totalH;
        let s = Math.min(scaleX, scaleY);

        let scaledW = totalW * s;
        let scaledH = totalH * s;

        return {
            scale: s,
            offsetX: padding + (canvasWidth  - padding * 2 - scaledW) / 2 - minX * s,
            offsetY: padding + (canvasHeight - padding * 2 - scaledH) / 2 - minY * s
        };
    }

    // Called on every pointer move while a canvas rectangle is being
    // dragged (see the MouseArea in the arrangement-canvas Repeater
    // delegate). desiredX/desiredY are the *unclamped* logical top-left
    // position implied by the raw mouse movement so far this gesture,
    // tracked locally by the MouseArea rather than read back from
    // pendingChanges, so that dragging past the overlap boundary and back doesn't leave the
    // rectangle lagging behind the cursor; desiredX/Y just runs ahead of
    // what offsetBoundsFor allows until the drag crosses back, which is how
    // a clamped drag is expected to feel.
    //
    // Picks whichever side of the displays placed before this one the
    // dragged position is furthest past, right and left compared on X, up
    // and down on Y, with a small bonus for staying on the side it is
    // already on so the mode doesn't flicker back and forth when dragging
    // near the diagonal between two sides. Then backs out the
    // offsetX/offsetY that makes arrange reproduce desiredX/desiredY
    // exactly, clamped through the same offsetBoundsFor as manual entry, so
    // the rectangle never fights the binding that positions it.
    function dragMonitorTo(monName, desiredX, desiredY) {
        if (monName === displayConfigPage.defaultMonitor) return;
        let mon = displayConfigPage.monitors.find(m => m.name === monName);
        let hasDefault = displayConfigPage.monitors.some(m => m.name === displayConfigPage.defaultMonitor);
        if (!mon || !hasDefault) return;

        let p   = displayConfigPage.pendingChanges[monName] ?? {};
        let ext = displayConfigPage.arrangedLayout[monName]?.ext;
        if (!ext) return;
        let thisSize = logicalSize(monName, p, mon);

        let centerX = desiredX + thisSize.width  / 2;
        let centerY = desiredY + thisSize.height / 2;
        const STICKY_BONUS = 40; // logical px of margin against flicker, see above
        let excess = {
            "auto-center-right": centerX - ext.right,
            "auto-center-left":  ext.left - centerX,
            "auto-center-down":  centerY - ext.down,
            "auto-center-up":    ext.up - centerY,
        };
        if (p.positionMode in excess) excess[p.positionMode] += STICKY_BONUS;
        let mode = Object.keys(excess).reduce((best, k) => excess[k] > excess[best] ? k : best);

        let base = basePosFor(mode, ext, thisSize);
        if (!base) return;
        let off = clampOffset(mode, desiredX - base.x, desiredY - base.y);

        // A move that lands on the same clamped answer as the last one has
        // nothing to say. Writing it anyway replaces the whole pending map and
        // wakes every monitor's bindings over a value that did not change.
        if (mode === p.positionMode && off.x === (p.offsetX ?? 0) && off.y === (p.offsetY ?? 0))
            return;
        displayConfigPage.updatePendingBatch(monName,
            { positionMode: mode, offsetX: off.x, offsetY: off.y });
    }

    Process {
        id: monitorProc
        command: ["hyprctl", "monitors", "all", "-j"]
        stdout: StdioCollector { id: monitorOut }
        onExited: (exitCode, exitStatus) => {
            // A run stopped by a newer refreshMonitors() read nothing; the newer one follows.
            if (exitStatus === 1) return;
            try {
                let parsed = JSON.parse(monitorOut.text.trim());
                displayConfigPage._rawMonitors = parsed;
                displayConfigPage._monitorsReady = true;
                if (displayConfigPage._startupComplete) {
                    displayConfigPage.applyParsedMonitors(parsed);
                    if (parsed.some(m => !(m.name in displayConfigPage.monitorCapabilities)) && !capabilitiesProc.running)
                        capabilitiesProc.running = true;
                } else {
                    displayConfigPage.tryFinalizeStartup();
                }
            } catch (e) {
                console.warn("Failed to parse monitor data:", e);
                displayConfigPage._monitorsReady = true;
                displayConfigPage.tryFinalizeStartup();
            }
        }
    }

    // Write monitors.lua then reload Hyprland
    Process {
        id: writeProc
        command: []
        onExited: {
            reloadProc.running = false;
            reloadProc.running = true;
        }
    }

    // Write general.lua cursor table (default_monitor), then reload; see setDefaultMonitor
    Process {
        id: writeHyprlandProc
        command: []
    }

    // ── ICC profile management ─────────────────────────────────────────────

    // Scan ~/.icc-profiles/ for profiles, sorted by name.
    Process {
        id: iccScanProc
        command: ["bash", "-c",
            `find "$1" -maxdepth 1 -type f \\( -iname '*.icc' -o -iname '*.icm' \\) 2>/dev/null | sort`,
            "--", displayConfigPage.iccProfileDir]
        stdout: StdioCollector { id: iccScanOut }
        onExited: (exitCode, exitStatus) => {
            // A scan stopped by a newer one read nothing; the newer one follows.
            if (exitStatus === 1) return;
            let profiles = [];
            iccScanOut.text.split("\n").forEach(line => {
                let p = line.trim();
                if (!p) return;
                let filename = p.split("/").pop();
                let stem = filename.replace(/\.[^.]+$/, "");
                // Files imported via Settings are named `<monitor>__<original>.icc`
                // so two monitors can each have their own profile.icc without
                // collision. Split that prefix back off for display, but
                // keep it on disk so the source-monitor info survives.
                let importedFor = "";
                let displayName = stem;
                let sep = stem.indexOf("__");
                if (sep > 0) {
                    importedFor = stem.substring(0, sep);
                    displayName = stem.substring(sep + 2);
                }
                profiles.push({ name: displayName, path: p, importedFor: importedFor });
            });
            displayConfigPage.iccProfiles = profiles;
        }
    }

    function rescanIccProfiles() {
        iccScanProc.running = false;
        iccScanProc.running = true;
    }

    function importIccProfile(monName) {
        // A second click while the picker is open would drop the first.
        if (iccImportProc.running) return;
        iccImportProc.targetMonitor = monName;
        iccImportProc.running = true;
    }

    function deleteIccProfile(path) {
        iccDeleteProc.deletedPath = path;
        iccDeleteProc.command = ["rm", "--", path];
        iccDeleteProc.running = false;
        iccDeleteProc.running = true;
    }

    // Copies the picked profile in as `<monitor>__<file>`, so two displays can import the same
    // file name, with "_" for characters a Lua string can't hold. Prints the copied path.
    Process {
        id: iccImportProc
        property string targetMonitor: ""
        command: ["bash", "-c",
            'f=$(zenity --file-selection --filename="$HOME/" --file-filter="ICC Profiles | *.icc *.icm" --title="$2") || exit 0\n' +
            'n=$(printf \'%s\' "${f##*/}" | tr \'"\\\\\\000-\\037\' _)\n' +
            'mkdir -p -- "$1" && d="$1/${3}__$n" && cp -- "$f" "$d" && printf \'%s\\n\' "$d"',
            "--", displayConfigPage.iccProfileDir, Translation.tr("Import ICC Profile"),
            targetMonitor.replace(/[^A-Za-z0-9_-]/g, "_")]
        stdout: StdioCollector { id: iccImportOut }
        onExited: (exitCode) => {
            let dest = iccImportOut.text.trim();
            if (exitCode === 0 && dest !== "")
                displayConfigPage.updatePending(iccImportProc.targetMonitor, "iccProfile", dest);
            iccImportProc.targetMonitor = "";
            displayConfigPage.rescanIccProfiles();
        }
    }

    // Delete a profile file (called after user confirms).
    Process {
        id: iccDeleteProc
        property string deletedPath: ""
        command: []
        onExited: (exitCode) => {
            // The library is shared, so clear the profile from every display using it.
            if (exitCode === 0) {
                for (const name in displayConfigPage.pendingChanges)
                    if (displayConfigPage.pendingChanges[name].iccProfile === iccDeleteProc.deletedPath)
                        displayConfigPage.updatePending(name, "iccProfile", "");
            }
            iccDeleteProc.deletedPath = "";
            displayConfigPage.rescanIccProfiles();
        }
    }

    Process {
        id: reloadProc
        command: ["hyprctl", "reload"]
        onExited: {
            displayConfigPage.parseMonitorsConf();
            displayConfigPage.scaleApplied();
            inViewProc.running = false;
            inViewProc.running = true;
            // If this reload was the tail of an Apply chain, raise the
            // revert banner now that the new mode is on screen. The
            // flag is consumed (cleared) here so the reload after a
            // revertChanges() doesn't trigger a banner.
            if (displayConfigPage._showBannerAfterNextReload) {
                displayConfigPage._showBannerAfterNextReload = false;
                displayConfigPage.revertSecondsRemaining = 15;
                displayConfigPage.revertPending = true;
                revertCountdownTimer.start();
                // Scroll to the top so the banner is unmissable: Apply sits at the bottom.
                displayConfigPage.contentY = 0;
            }
        }
    }

    // An output that goes off or starts duplicating another leaves this window, and the
    // banner with it, on a workspace no screen shows. The script shows that workspace again.
    readonly property var inViewCommand: ["bash", Quickshell.shellPath("scripts/settings/window-in-view.sh"), `${Quickshell.processId}`]
    Process {
        id: inViewProc
        command: displayConfigPage.inViewCommand
    }

    // Start all startup probes in parallel (general.lua + monitors.lua via FileView,
    // python3 -I EDID/driver capabilities, hyprctl monitors, and ICC scan).
    Component.onCompleted: {
        if (DisplayCache.hasCapabilities()) {
            displayConfigPage.monitorCapabilities = DisplayCache.getCapabilities();
            displayConfigPage._capsReady = true;
        }
        // Read again even so: another display may be on the same connector by now.
        capabilitiesProc.running = true;
        monitorProc.running = true;
        iccScanProc.running = true;
        displayConfigPage.tryFinalizeStartup();
    }

    // If the page is destroyed (settings tab change, settings window
    // close, full quickshell reload) while a revert is still pending,
    // assume the user can't see / respond to the banner and revert.
    // execDetached so the python+hyprctl chain finishes after our QML
    // state is gone — a normal Process tied to this component would
    // be killed mid-write.
    Component.onDestruction: {
        if (displayConfigPage.revertPending)
            displayConfigPage.revertChangesDetached();
    }

    // ── Revert-after-apply banner ──────────────────────────────────────────
    // Visible for 15s after each Apply. "Keep" clicks accept the new
    // configuration; "Revert" or timeout (or page navigation, via
    // Component.onDestruction above) restores monitors.lua from the
    // pre-apply snapshot and reloads. Sits at the top of the page so a
    // user who can't see clearly still sees the banner where it always
    // appears in similar settings tools.
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 60
        visible: displayConfigPage.revertPending
        color: Appearance.colors.colSecondaryContainer
        radius: Appearance.rounding.normal

        RowLayout {
            anchors {
                fill: parent
                leftMargin: 16
                rightMargin: 12
                topMargin: 8
                bottomMargin: 8
            }
            spacing: 12

            MaterialSymbol {
                text: "schedule"
                iconSize: Appearance.font.pixelSize.larger
                color: Appearance.colors.colOnSecondaryContainer
                Layout.alignment: Qt.AlignVCenter
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0

                StyledText {
                    Layout.fillWidth: true
                    text: Translation.tr("Keep these display settings?")
                    font.pixelSize: Appearance.font.pixelSize.normal
                    font.weight: Font.Medium
                    color: Appearance.colors.colOnSecondaryContainer
                }

                StyledText {
                    Layout.fillWidth: true
                    text: Translation.tr("Reverting in %1 s — leaving the page also reverts.").arg(displayConfigPage.revertSecondsRemaining)
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colOnSecondaryContainer
                    opacity: 0.85
                }
            }

            RippleButton {
                Layout.alignment: Qt.AlignVCenter
                implicitHeight: 32
                implicitWidth: 88
                buttonRadius: Appearance.rounding.full
                colBackground: Appearance.m3colors.m3surfaceContainerHigh
                colBackgroundHover: Appearance.colors.colLayer2Hover
                colRipple: Appearance.colors.colLayer2Active
                contentItem: StyledText {
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    text: Translation.tr("Revert")
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colOnSecondaryContainer
                }
                onClicked: displayConfigPage.revertChanges()
            }

            RippleButton {
                Layout.alignment: Qt.AlignVCenter
                implicitHeight: 32
                implicitWidth: 88
                buttonRadius: Appearance.rounding.full
                colBackground: Appearance.colors.colPrimary
                colBackgroundHover: Qt.lighter(Appearance.colors.colPrimary, 1.1)
                colRipple: Qt.lighter(Appearance.colors.colPrimary, 1.2)
                contentItem: StyledText {
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    text: Translation.tr("Keep")
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colOnPrimary
                }
                onClicked: displayConfigPage.keepChanges()
            }
        }
    }

    // ── Arrangement canvas ─────────────────────────────────────────────────
    ContentSection {
        icon: "monitor"
        title: Translation.tr("Display Arrangement")

        // Canvas area
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 220
            // A dragged monitor is placed by the frozen fit, so it can reach
            // past the card it belongs to before the fit is recomputed.
            clip: true
            color: Appearance.m3colors.m3surfaceContainer
            radius: Appearance.rounding.normal

            id: canvasContainer
            // Fit-to-content, recomputed whenever pendingChanges or size changes.
            property var fitLayout: displayConfigPage.canvasLayout(width, height, 16)
            // The fit as it was when a drag started, held until release:
            // re-fitting around the monitor being dragged would change the
            // very scale the drag converts pointer movement with.
            property var dragLayout: null
            readonly property var layout: dragLayout ?? fitLayout

            StyledText {
                visible: displayConfigPage.monitors.length === 0
                anchors.centerIn: parent
                text: Translation.tr("No monitors detected")
                color: Appearance.colors.colSubtext
            }

            Repeater {
                model: displayConfigPage.monitors

                delegate: Item {
                    id: monRect
                    required property var modelData
                    required property int index

                    property var mon: modelData
                    property string monName: mon.name
                    property var pending: displayConfigPage.pendingChanges[monName] ?? {}
                    property var layout: canvasContainer.layout
                    property color monColor: displayConfigPage.monitorColors[index % displayConfigPage.monitorColors.length]

                    // Position and size on canvas
                    property var effectivePos: displayConfigPage.arrangedLayout[monName] ?? ({ x: 0, y: 0 })
                    property var effectiveSize: displayConfigPage.logicalSize(monName, pending, mon)
                    x: effectivePos.x * layout.scale + layout.offsetX
                    y: effectivePos.y * layout.scale + layout.offsetY
                    width:  effectiveSize.width  * layout.scale
                    height: effectiveSize.height * layout.scale

                    Rectangle {
                        anchors.fill: parent
                        color: Qt.alpha(monRect.monColor, (pending.enabled ?? true) ? 0.35 : 0.15)
                        border.color: Qt.alpha(monRect.monColor, 0.8)
                        border.width: 1
                        radius: Appearance.rounding.small

                        Behavior on color { ColorAnimation { duration: 100 } }
                        Behavior on border.color { ColorAnimation { duration: 100 } }

                        // Monitor name
                        StyledText {
                            anchors {
                                top: parent.top
                                left: parent.left
                                right: parent.right
                                margins: 6
                            }
                            text: monRect.monName
                            font.pixelSize: Math.max(9, Math.min(14, parent.height * 0.16))
                            color: monRect.monColor
                            elide: Text.ElideRight
                            horizontalAlignment: Text.AlignHCenter
                        }

                        // Resolution
                        StyledText {
                            anchors.centerIn: parent
                            text: `${pending.width ?? mon.width}×${pending.height ?? mon.height}`
                            font.pixelSize: Math.max(8, Math.min(12, parent.height * 0.13))
                            color: Appearance.m3colors.m3onSurface
                            opacity: 0.7
                            horizontalAlignment: Text.AlignHCenter
                        }

                        // Disabled badge
                        Rectangle {
                            visible: !(pending.enabled ?? true)
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: parent.height * 0.18
                            color: Qt.alpha(Appearance.m3colors.m3error, 0.8)
                            radius: Appearance.rounding.small
                            implicitWidth: disabledLabel.implicitWidth + 8
                            implicitHeight: disabledLabel.implicitHeight + 4
                            StyledText {
                                id: disabledLabel
                                anchors.centerIn: parent
                                text: Translation.tr("OFF")
                                font.pixelSize: Appearance.font.scaled(9)
                                color: Appearance.m3colors.m3onError
                            }
                        }
                    }

                    // Drag to reposition. Only non-default monitors are
                    // draggable: the default is always pinned to 0x0, see
                    // setDefaultMonitor) and has nothing to drag relative to.
                    MouseArea {
                        id: dragArea
                        anchors.fill: parent
                        enabled: monRect.monName !== displayConfigPage.defaultMonitor
                        hoverEnabled: true
                        // Take the grab away from an ancestor Flickable (this
                        // settings page scrolls) once a drag has started, so
                        // it doesn't turn into scrolling the page instead.
                        preventStealing: true
                        cursorShape: !enabled ? Qt.ArrowCursor
                            : (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor)

                        // Unclamped running position for the current
                        // gesture, in logical (Hyprland) pixels. See
                        // dragMonitorTo for why this is kept separate from
                        // pendingChanges' clamped offsetX/offsetY.
                        property real desiredX: 0
                        property real desiredY: 0
                        // Last processed pointer position, in
                        // canvasContainer's coordinate space rather than
                        // this MouseArea's own. canvasContainer never moves
                        // during a drag (only monRect inside it does), so
                        // this is a stable frame to measure movement in.
                        // Measuring in dragArea's own frame instead (i.e.
                        // mouse.x/y directly) works only until
                        // offsetBoundsFor clamps something: once monRect's
                        // rendered position stops keeping up with desiredX,
                        // dragArea's frame stops moving to match too, so the
                        // next mouse.x/y jumps by the pointer's real movement
                        // plus the gap the clamp introduced, and desiredX then
                        // runs ahead of the pointer, and it never recovers
                        // for the rest of the gesture. monRect.x/y are always
                        // exactly where the rectangle actually is on screen,
                        // so monRect.x + mouse.x is an absolute position
                        // that's correct however monRect got there.
                        property real lastCanvasX: 0
                        property real lastCanvasY: 0

                        onPressed: (mouse) => {
                            canvasContainer.dragLayout = canvasContainer.fitLayout;
                            displayConfigPage.draggingMonitor = true;
                            desiredX = monRect.effectivePos.x;
                            desiredY = monRect.effectivePos.y;
                            lastCanvasX = monRect.x + mouse.x;
                            lastCanvasY = monRect.y + mouse.y;
                        }

                        onPositionChanged: (mouse) => {
                            if (!pressed) return;
                            let canvasX = monRect.x + mouse.x;
                            let canvasY = monRect.y + mouse.y;
                            let scale = monRect.layout.scale > 0 ? monRect.layout.scale : 1;
                            desiredX += (canvasX - lastCanvasX) / scale;
                            desiredY += (canvasY - lastCanvasY) / scale;
                            lastCanvasX = canvasX;
                            lastCanvasY = canvasY;
                            displayConfigPage.dragMonitorTo(monRect.monName, desiredX, desiredY);
                        }

                        function endDrag() {
                            canvasContainer.dragLayout = null;
                            displayConfigPage.draggingMonitor = false;
                        }
                        onReleased: endDrag()
                        onCanceled: endDrag()
                    }
                }
            }
        }

        StyledText {
            Layout.alignment: Qt.AlignHCenter
            text: Translation.tr("Drag a display to reposition it, or use the Position setting below for precise control")
            font.pixelSize: Appearance.font.pixelSize.small
            color: Appearance.colors.colSubtext
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
            Layout.fillWidth: true
        }

        RippleButtonWithIcon {
            Layout.alignment: Qt.AlignRight
            buttonRadius: Appearance.rounding.full
            nerdIcon: ""
            mainText: Translation.tr("Refresh")
            onClicked: displayConfigPage.refreshMonitors()
        }
    }

    // ── Per-monitor settings ───────────────────────────────────────────────
    Repeater {
        model: displayConfigPage.monitors

        delegate: Loader {
            id: monitorLoader
            required property var modelData
            required property int index
            Layout.fillWidth: true
            // Build each per-monitor section asynchronously from its own
            // compiled QML file so DisplayConfig stays compact on tab switch
            // and initial properties arrive during incubation (preventing
            // double binding evaluation and ensuring disabled switches snap).
            asynchronous: true
            Component.onCompleted: setSource("display/MonitorSection.qml", {
                displayConfigPage: displayConfigPage,
                modelData: monitorLoader.modelData,
                index: monitorLoader.index,
            })
            onLoaded: {
                item.displayConfigPage = displayConfigPage;
                item.modelData = monitorLoader.modelData;
                item.index = monitorLoader.index;
            }
            onModelDataChanged: if (item) item.modelData = monitorLoader.modelData
            onIndexChanged: if (item) item.index = monitorLoader.index
        }
    }

    // ── Apply changes ──────────────────────────────────────────────────────
    // One Apply for the whole page, so a change across monitors costs a
    // single reload (each reload flashes the outputs).
    RowLayout {
        Layout.fillWidth: true

        Item { Layout.fillWidth: true }

        RippleButton {
            implicitHeight: 36
            implicitWidth: Math.max(160, applyLabel.implicitWidth + 32)
            buttonRadius: Appearance.rounding.full
            colBackground: Appearance.colors.colPrimary
            colBackgroundHover: Qt.lighter(Appearance.colors.colPrimary, 1.1)
            colRipple: Qt.lighter(Appearance.colors.colPrimary, 1.2)

            contentItem: StyledText {
                id: applyLabel
                anchors.centerIn: parent
                horizontalAlignment: Text.AlignHCenter
                font.pixelSize: Appearance.font.pixelSize.normal
                text: Translation.tr("Apply changes")
                color: Appearance.colors.colOnPrimary
            }

            onClicked: displayConfigPage.applyAllChanges()
        }
    }

    // ── Section divider ─────────────────────────────────────────────────────
    // Separates the staged monitor settings above from the instant ones below.
    Rectangle {
        Layout.fillWidth: true
        Layout.topMargin: 8
        Layout.bottomMargin: 8
        implicitHeight: 1
        color: Appearance.colors.colOutlineVariant
    }

    // ── Text size ───────────────────────────────────────────────────────────
    // Apart from the display scale: none of it changes how much fits on screen.
    ContentSection {
        icon: "format_size"
        title: Translation.tr("Text size")

        ConfigSlider {
            buttonIcon: "format_size"
            text: Translation.tr("UI text size")
            from: 80
            to: 130
            stepSize: 10
            stopIndicatorValues: [100]
            tooltipContent: `${Math.round(value)}%`
            value: Math.round((Config.options.appearance.uiTextScale ?? 1) * 100)
            // A drag applies once the handle is let go: this row grows with the text, so a live
            // change would slide the track under the pointer and set off another, back and forth.
            onMoved: if (!pressed) apply()
            onPressedChanged: if (!pressed) apply()
            function apply() {
                const stepped = Math.round(value / 10) / 10;
                if (Math.abs(stepped - (Config.options.appearance.uiTextScale ?? 1)) < 0.001)
                    return;
                Config.options.appearance.uiTextScale = stepped;
            }
            StyledToolTip {
                text: Translation.tr("Text in the desktop's sidebars, menus, notifications and Settings. The bar and Island follow their own Size.")
            }
        }
        ConfigSlider {
            buttonIcon: "font_download"
            text: Translation.tr("App font size")
            from: 80
            to: 200
            stepSize: 10
            stopIndicatorValues: [100]
            tooltipContent: `${Math.round(value)}%`
            value: Math.round((Config.options.appearance.appFontScale ?? 1) * 100)
            onMoved: {
                const stepped = Math.round(value / 10) / 10;
                if (Math.abs(stepped - (Config.options.appearance.appFontScale ?? 1)) < 0.001)
                    return;
                Config.options.appearance.appFontScale = stepped;
                Config.queueAppFontApply();
            }
            StyledToolTip {
                text: Translation.tr("Text in apps, without changing the display scale. GTK and Qt apps and Firefox follow it; Electron apps keep their own zoom.")
            }
        }
        ConfigResetButton {
            visible: Math.abs((Config.options.appearance.uiTextScale ?? 1) - 1) > 0.01
                || Math.abs((Config.options.appearance.appFontScale ?? 1) - 1) > 0.01
            Layout.leftMargin: 8
            Layout.topMargin: 2
            buttonText: Translation.tr("Reset to default text size")
            onClicked: {
                Config.options.appearance.uiTextScale = 1;
                if (Math.abs((Config.options.appearance.appFontScale ?? 1) - 1) > 0.01) {
                    Config.options.appearance.appFontScale = 1;
                    Config.queueAppFontApply();
                }
            }
        }
    }

    // ── Laptop Clamshell & Lid Behavior ─────────────────────────────────────
    ContentSection {
        objectName: "lidBehaviorSection"
        visible: displayConfigPage.isLaptop
        icon: "laptop"
        title: Translation.tr("Lid Behavior")

        StyledText {
            Layout.fillWidth: true
            text: Translation.tr("Configure display and power actions when closing your laptop lid.")
            font.pixelSize: Appearance.font.pixelSize.small
            color: Appearance.colors.colSubtext
            wrapMode: Text.WordWrap
        }

        ConfigSwitch {
            buttonIcon: "dock"
            text: Translation.tr("Clamshell mode")
            tooltipText: Translation.tr("With an external display connected, closing the lid turns the built-in screen off. Turned off, the laptop sleeps instead.")
            checked: Config.options.display.clamshellMode
            onCheckedChanged: {
                if (checked === Config.options.display.clamshellMode) return;
                Config.options.display.clamshellMode = checked;
                Config.queueLidReconcile();
            }
        }

        ConfigSwitch {
            buttonIcon: "bedtime"
            text: Translation.tr("Sleep on lid close")
            tooltipText: Translation.tr("Suspend the laptop when the lid is closed without an external display connected.")
            checked: Config.options.display.sleepOnLidClose
            onCheckedChanged: {
                if (checked === Config.options.display.sleepOnLidClose) return;
                Config.options.display.sleepOnLidClose = checked;
                Config.queueLidReconcile();
            }
        }
    }

    // ── Section divider ─────────────────────────────────────────────────────
    // Material 3 full-bleed Divider (1dp at outline-variant) marking the
    // hard break between the display-output settings above and the Night
    // Light filter below — these are unrelated enough that the eye should
    // register them as separate pages of intent rather than a continuous
    // flow. Same divider treatment ThemesConfig uses between Themes and
    // Day/Night Themes.
    Rectangle {
        Layout.fillWidth: true
        Layout.topMargin: 24
        Layout.bottomMargin: 12
        implicitHeight: 1
        color: Appearance.m3colors.m3outlineVariant
    }

    // ── Night Light ────────────────────────────────────────────────────────
    // Mirrors Windows' "Night Light" panel: an instant Enable toggle, a
    // Schedule toggle, and (when scheduling is on) a pair of "Turn on" /
    // "Turn off" times. Backed by the existing Hyprsunset service +
    // Config.options.light.night JsonObject; the Hyprsunset service
    // re-evaluates the schedule once a minute via a clock binding, so
    // changes here take effect on the next minute boundary at the
    // latest (or immediately when toggling Enable now).
    ContentSection {
        objectName: "nightLightSection"
        icon: "nightlight"
        title: Translation.tr("Night Light")

        StyledText {
            Layout.fillWidth: true
            text: Translation.tr("Reduce blue light by warming the screen — easier on your eyes in the evening or at night.")
            font.pixelSize: Appearance.font.pixelSize.small
            color: Appearance.colors.colSubtext
            wrapMode: Text.WordWrap
        }

        // Single dropdown rolls the old "Enable now" toggle and the
        // schedule mode picker into one control:
        //   Disabled  → filter off, schedule off
        //   Automatic → schedule on, sunrise/sunset window
        //   Set hours → schedule on, user-defined from/to (pickers below)
        //   Enabled   → filter on, schedule off (always-on override)
        //
        // currentIndex is derived from the existing backend state so
        // configs from before this change still resolve cleanly.
        ConfigRow {
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            OptionalMaterialSymbol {
                icon: "schedule"
                Layout.alignment: Qt.AlignVCenter
            }
            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 6
                text: Translation.tr("Schedule night light")
                color: Appearance.colors.colOnSecondaryContainer
            }
            StyledComboBox {
                Layout.preferredWidth: 180 * Appearance.font.textGrowth
                Layout.fillWidth: false
                model: [
                    Translation.tr("Disabled"),
                    Translation.tr("Automatic"),
                    Translation.tr("Set hours"),
                    Translation.tr("Enabled"),
                ]
                // Source of truth is Config.options.light.night.mode —
                // a persistent string the user picked. The runtime
                // automatic/scheduleMode/Hyprsunset state is derived FROM
                // this, not the other way around, so the dropdown can't
                // drift out of sync with the user's intent.
                readonly property var indexMode: [
                    "disabled", "automatic", "manual", "enabled"
                ]
                currentIndex: Math.max(0, indexMode.indexOf(Config.options.light.night.mode))
                onActivated: index => Hyprsunset.applyNightLightMode(indexMode[index])
            }
        }

        // "Automatic" follows the sun where this machine is, so the hours are
        // not the user's to set and are shown rather than offered. They are
        // read off Hyprsunset, which falls back to the stored pair until a
        // location is known, so this line always names the window in force.
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 32
            Layout.topMargin: visible ? 8 : 0
            visible: Config.options.light.night.mode === "automatic"

            StyledText {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                text: {
                    if (Hyprsunset.solarOverride === false)
                        return Translation.tr("The sun does not set today");
                    if (Hyprsunset.solarOverride === true)
                        return Translation.tr("The sun does not rise today");
                    if (!Hyprsunset.usingSolar)
                        return Translation.tr("Waiting for your location, using %1 to %2 meanwhile").arg(DateTime.formatTimeOfDay(Hyprsunset.from)).arg(DateTime.formatTimeOfDay(Hyprsunset.to));
                    return Translation.tr("Sunset %1, sunrise %2").arg(DateTime.formatTimeOfDay(Hyprsunset.from)).arg(DateTime.formatTimeOfDay(Hyprsunset.to));
                }
                color: Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.smaller
                wrapMode: Text.WordWrap
            }
        }

        // Schedule details: revealed only when the mode is "manual"
        // ("Set hours"). Visibility flip is the "drop-down" reveal —
        // the time-pickers slide in beneath the Schedule dropdown and
        // back out when it switches to "Automatic".
        //
        // The pickers read on whichever clock the bar is set to, so a
        // 24-hour system is not asked about AM or PM here either, while
        // Config.options.light.night.{from,to} stay stored as "HH:mm"
        // 24-hour throughout because the Hyprsunset service parses them
        // with Number(...split(":")).
        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 32
            // Slight extra breathing room above so "Turn on" doesn't
            // sit flush against the Schedule dropdown row — only
            // applied when the pickers are actually visible (manual
            // mode), otherwise the section just collapses.
            Layout.topMargin: visible ? 8 : 0
            spacing: 8
            visible: Config.options.light.night.mode === "manual"

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                StyledText {
                    Layout.preferredWidth: 80
                    Layout.alignment: Qt.AlignVCenter
                    text: Translation.tr("Turn on")
                    color: Appearance.colors.colOnLayer1
                }

                TimeField {
                    value: Config.options.light.night.from
                    onEdited: next => Config.options.light.night.from = next
                }

                Item { Layout.fillWidth: true }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                StyledText {
                    Layout.preferredWidth: 80
                    Layout.alignment: Qt.AlignVCenter
                    text: Translation.tr("Turn off")
                    color: Appearance.colors.colOnLayer1
                }

                TimeField {
                    value: Config.options.light.night.to
                    onEdited: next => Config.options.light.night.to = next
                }

                Item { Layout.fillWidth: true }
            }
        }

        // Intensity (colour temperature) — sits below the schedule
        // section (incl. the conditional Turn on/off pickers) so it
        // reads as a separate axis: the schedule controls *when* the
        // filter fires, this controls *how warm* it gets when it
        // does. Range 6500K (no warming) → 1200K (deepest amber);
        // stop indicators at 5000K (mid-warmth default) and the
        // lower bound. Hyprsunset.onColorTemperatureChanged dispatches
        // `hyprctl hyprsunset temperature` live whenever the filter
        // is currently active, so dragging here updates the screen
        // tint immediately if night light is on; otherwise it just
        // persists in Config and applies on the next on-cycle.
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            spacing: 10

            MaterialSymbol {
                text: "wb_sunny"
                iconSize: Appearance.font.pixelSize.larger
                color: Appearance.colors.colOnSecondaryContainer
                Layout.alignment: Qt.AlignVCenter
            }

            StyledText {
                Layout.preferredWidth: 120
                Layout.alignment: Qt.AlignVCenter
                text: Translation.tr("Intensity")
                color: Appearance.colors.colOnSecondaryContainer
            }

            StyledSlider {
                Layout.fillWidth: true
                configuration: StyledSlider.Configuration.XS
                from: 6500
                to: 1200
                stopIndicatorValues: [5000, 1200]
                value: Config.options.light.night.colorTemperature
                onMoved: Config.options.light.night.colorTemperature = value
                usePercentTooltip: false
                tooltipContent: `${Math.round(value)}K`
            }
        }
    }
}
