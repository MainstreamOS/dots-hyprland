//@ pragma UseQApplication
//@ pragma Env QS_NO_RELOAD_POPUP=1
//@ pragma Env QT_QUICK_CONTROLS_STYLE=Basic
//@ pragma Env QT_QUICK_FLICKABLE_WHEEL_DECELERATION=10000

// Adjust this to make the app smaller or larger
//@ pragma Env QT_SCALE_FACTOR=1

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import Quickshell
import Quickshell.Io
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions as CF
import "modules/settings/settings-search.js" as SettingsSearch
import "modules/settings/keybinds/capture-state.js" as CaptureState
ApplicationWindow {
    id: root
    property real contentPadding: 8
    property var pages: [
        {
            group: 1,
            name: Translation.tr("Quick"),
            icon: "instant_mix",
            component: "modules/settings/QuickConfig.qml"
        },
        {
            group: 1,
            name: "Wi-Fi",
            icon: "wifi",
            component: "modules/settings/WifiConfig.qml",
            cacheable: false
        },
        {
            group: 1,
            name: Translation.tr("Bluetooth"),
            icon: "bluetooth",
            component: "modules/settings/BluetoothConfig.qml",
            cacheable: false
        },
        {
            group: 2,
            name: Translation.tr("Bar"),
            icon: "toast",
            iconRotation: 180,
            component: "modules/settings/BarConfig.qml"
        },
        {
            group: 2,
            name: Translation.tr("Dock"),
            // The bar's glyph the other way up, so the two entries are one
            // shape distinguished only by which edge it sits on.
            icon: "toast",
            component: "modules/settings/DockConfig.qml"
        },
        {
            group: 2,
            name: Translation.tr("Interface"),
            icon: "bottom_app_bar",
            component: "modules/settings/InterfaceConfig.qml"
        },
        {
            group: 2,
            name: Translation.tr("Background"),
            icon: "texture",
            component: "modules/settings/BackgroundConfig.qml"
        },
        {
            group: 2,
            name: Translation.tr("Decorations"),
            icon: "palette",
            component: "modules/settings/DecorationsConfig.qml"
        },
        {
            group: 2,
            name: Translation.tr("Themes"),
            icon: "style",
            component: "modules/settings/ThemesConfig.qml"
        },
        {
            group: 3,
            name: Translation.tr("Display"),
            icon: "monitor",
            component: "modules/settings/DisplayConfig.qml",
            // The Display page is by far the heaviest entry in this settings
            // app — multiple monitors × per-monitor sections × ~400 widgets
            // each. Synchronous load froze the page-swap animation while
            // every monitor section materialised. Loader.asynchronous offloads
            // the page's QML compilation + initial binding pass to a worker
            // thread so the swap stays smooth. Only this page is opted-in;
            // other pages stay sync because their layouts don't tolerate
            // having a 0-width parent during the brief async-loading window.
            asynchronous: true,
            cacheable: false
        },
        {
            group: 3,
            name: Translation.tr("Layouts"),
            icon: "view_quilt",
            component: "modules/settings/LayoutsConfig.qml"
        },
        {
            group: 3,
            name: Translation.tr("Keyboard"),
            icon: "keyboard",
            component: "modules/settings/KeyboardConfig.qml"
        },
        {
            group: 3,
            name: Translation.tr("Mouse"),
            icon: "mouse",
            component: "modules/settings/MouseConfig.qml"
        },
        {
            group: 3,
            name: Translation.tr("Power"),
            icon: "bolt",
            component: "modules/settings/PowerConfig.qml"
        },
        {
            group: 3,
            name: Translation.tr("Gaming"),
            icon: "sports_esports",
            component: "modules/settings/GamingConfig.qml",
            cacheable: false
        },
        {
            group: 4,
            name: Translation.tr("Accounts"),
            icon: "manage_accounts",
            component: "modules/settings/AccountsConfig.qml",
            cacheable: false
        },
        {
            group: 4,
            name: Translation.tr("Services"),
            icon: "settings",
            component: "modules/settings/ServicesConfig.qml"
        },
        {
            group: 4,
            name: Translation.tr("Sharing"),
            icon: "folder_shared",
            component: "modules/settings/SharingConfig.qml",
            cacheable: false
        },
        {
            group: 4,
            name: Translation.tr("Manage"),
            icon: "apps",
            component: "modules/settings/ManageAppsConfig.qml"
        },
        {
            group: 4,
            name: Translation.tr("Storage"),
            icon: "hard_drive",
            component: "modules/settings/StorageConfig.qml",
            cacheable: false
        },
        {
            group: 4,
            name: Translation.tr("Update@@page"),
            icon: "system_update_alt",
            component: "modules/settings/UpdateConfig.qml",
            cacheable: false
        },
        {
            group: 4,
            name: Translation.tr("Recovery"),
            icon: "healing",
            component: "modules/settings/RecoverConfig.qml",
            cacheable: false
        },
        {
            group: 5,
            name: Translation.tr("About"),
            icon: "info",
            component: "modules/settings/About.qml"
        }
    ]
    
    function pageIndex(name) {
        return root.pages.findIndex(page => page.component.endsWith(name));
    }
    // By file or by position, so a new window and one already open read a page alike.
    function resolvePage(name) {
        const named = root.pageIndex(name);
        const position = parseInt(name);
        return named !== -1 ? named : (position >= 0 && position < root.pages.length ? position : -1);
    }
    function showPage(name) {
        root.requestPage(root.pageIndex(name));
    }

    readonly property Item activePageItem: pageHost.activeItem
    readonly property bool activePageReady: pageHost.activeReady

    // A page whose run would die with it sets holdsWindow, and stays until the
    // run ends. Its leaveRefused lets it say why.
    function pageHeld() {
        const page = root.activePageItem;
        if (page?.holdsWindow !== true)
            return false;
        page.leaveRefused = true;
        return true;
    }

    // Every page change asks first whether an update has replaced this
    // window's files, since the page would load from them. If a clean check
    // landed within the last 5 seconds and neither the applied-tag file nor
    // .update-lock changed since, switch immediately without blocking on a
    // full tree scan.
    function requestPage(index, setting) {
        if (root.restarting || index < 0 || index >= root.pages.length)
            return;
        if (index !== root.currentPage && root.pageHeld()) {
            root.closeSearch();
            root.pendingSettingsSection = "";
            return;
        }
        root.pendingSetting = setting ?? null;
        root.closeSearch();
        if (root.filesCheckFresh()) {
            root.pendingPage = -1;
            if (root.restartRefused && !root.restartBlocked())
                root.restartRefused = false;
            if (index !== root.currentPage)
                root.currentPage = index;
            else
                root.revealSearchResult();
            return;
        }
        root.pendingPage = index;
        root.checkFiles();
    }

    property var pendingSetting: {
        const label = Quickshell.env("QS_SETTINGS_SEARCH_LABEL");
        const sections = Quickshell.env("QS_SETTINGS_SEARCH_SECTIONS");
        return label ? {page: root.initialPage, sourceLabel: label, sourceSections: sections ? sections.split("\n") : []} : null;
    }
    property var settingsIndex: ({})
    property bool settingsIndexLoaded: false
    property bool settingsIndexFailed: false
    property bool searching: false
    property bool searchOpened: false
    property Item searchReturnFocus: null
    readonly property var searchEntries: root.searchOpened ? SettingsSearch.prepareEntries(root.pages, root.settingsIndex, label => Translation.tr(label)) : []
    readonly property var searchMatches: SettingsSearch.search(root.searchEntries, searchField.text)

    function openSearch() {
        if (root.restarting) return;
        if (!root.searching) {
            const focused = root.activeFocusItem;
            root.searchReturnFocus = focused !== searchField && root.isTextEntry(focused) ? focused : null;
        }
        root.pendingSetting = null;
        root.searchOpened = true;
        root.searching = true;
        if (!searchIndex.running && !root.settingsIndexLoaded) {
            root.settingsIndexFailed = false;
            searchIndex.running = true;
        }
        searchField.forceActiveFocus(Qt.ShortcutFocusReason);
        searchField.selectAll();
    }

    function closeSearch() {
        if (!root.searching) return;
        root.searching = false;
        searchField.clear();
        searchField.focus = false;
        const previous = root.searchReturnFocus;
        root.searchReturnFocus = null;
        if (previous?.visible && previous.enabled)
            previous.forceActiveFocus(Qt.OtherFocusReason);
        else
            searchNavButton.forceActiveFocus(Qt.OtherFocusReason);
    }

    function openSearchResult(result) {
        if (!result) return;
        root.pendingSettingsSection = "";
        root.requestPage(result.page, result.pageOnly ? null : result);
    }

    function revealSearchResult() {
        const result = root.pendingSetting;
        const page = root.activePageItem;
        if (root.searching || !result || result.page !== root.currentPage
                || !root.activePageReady || pageHost.displayedPage !== result.page)
            return;
        Qt.callLater(() => {
            if (root.searching || root.pendingSetting !== result || root.activePageItem !== page) return;
            root.pendingSetting = null;
            page.revealSetting?.(Translation.tr(result.sourceLabel), result.sourceSections.map(label => Translation.tr(label)));
        });
    }

    Process {
        id: searchIndex
        running: false
        command: ["python3", "-I", Quickshell.shellPath("scripts/settings/search-index.py"), ...root.pages.map(page => page.component)]
        stdout: StdioCollector {
            onStreamFinished: {
                const index = {};
                for (const line of text.trim().split("\n")) {
                    if (!line) continue;
                    try {
                        const row = JSON.parse(line);
                        if (Array.isArray(row.entries))
                            index[row.page] = row.entries;
                    } catch (error) {
                        console.warn("Could not read a Settings search entry:", error);
                    }
                }
                root.settingsIndex = index;
                root.settingsIndexLoaded = root.pages.every(page => Object.prototype.hasOwnProperty.call(index, page.component));
                root.settingsIndexFailed = !root.settingsIndexLoaded;
            }
        }
    }

    Shortcut {
        sequences: [StandardKey.Find]
        onActivated: root.openSearch()
    }

    Shortcut {
        sequence: "Escape"
        enabled: root.searching
        onActivated: root.closeSearch()
    }

    // Set once an update has replaced the code this window runs. A page loaded
    // after that could mix versions, so Settings starts again instead.
    property bool filesReplaced: false
    // The tree as this window found it, read from the files rather than the
    // clock, which can be hours off after a dual boot or before a time sync.
    property string filesBaseline: ""
    // The update that replaced them is still running and may still be copying.
    property bool updateLive: false
    property bool restarting: false
    property bool restartRefused: false
    // The new window never came up, so this one stays and stops restarting unasked.
    property bool restartFailed: false
    property int pendingPage: -1
    property bool restartAsked: false
    // Services a page here has started. Asking one that never started would
    // start it, and its startup work with it.
    property bool sharingUsed: !!Quickshell.env("QS_SHARING_FOLDER")
    property bool appsUsed: false
    property bool securityUsed: false

    property double lastFilesSameMs: 0
    property int filesWatchGen: 0
    property int checkedWatchGen: -1

    function filesCheckFresh() {
        return !root.filesReplaced
            && !root.updateLive
            && !filesCheck.running
            && root.filesBaseline.length > 0
            && root.checkedWatchGen === root.filesWatchGen
            && (Date.now() - root.lastFilesSameMs) < 5000;
    }

    function checkFiles() {
        // A check under way answers this request too.
        if (!filesCheck.running) {
            filesCheck.startGen = root.filesWatchGen;
            filesCheck.running = true;
        }
        checkWatchdog.restart();
    }

    function requestRestart() {
        root.restartAsked = true;
        root.checkFiles();
    }

    function takeCheck(answer) {
        checkWatchdog.stop();
        if (answer.startsWith("base ")) {
            root.filesBaseline = answer.slice(5);
            answer = "same";
        }
        if (answer === "same") {
            root.updateLive = false;
            if (filesCheck.startGen === root.filesWatchGen) {
                root.lastFilesSameMs = Date.now();
                root.checkedWatchGen = filesCheck.startGen;
            }
        } else if (answer === "replaced" || answer === "updating") {
            root.updateLive = answer === "updating";
            if (!root.updateLive)
                root.filesReplaced = true;
        }
        const target = root.pendingPage;
        const asked = root.restartAsked;
        root.pendingPage = -1;
        root.restartAsked = false;
        if (root.restarting)
            return;
        // Held again here for a run that started while the files were checked.
        const moving = target !== -1 && target !== root.currentPage && !root.pageHeld();
        // Only a page change or the Restart button restarts. Focus or the end
        // of a run raises the banner alone, since the user may be typing.
        if (root.filesReplaced && (asked || (moving && !root.restartFailed))) {
            if (!root.restartBlocked()) {
                root.restartInto(moving ? target : root.currentPage);
                return;
            }
            if (asked)
                root.restartRefused = true;
        } else if (root.restartRefused && !root.restartBlocked()) {
            root.restartRefused = false;
        }
        if (moving)
            root.currentPage = target;
        else if (target !== -1)
            root.revealSearchResult();
    }

    // Flags the pages already keep for work under way, some on rows inside
    // the page, and for an open editor or prompt whose input would be lost.
    readonly property var busyFlags: ["isRunning", "busy", "working", "applying", "applyInFlight",
        "ioBusy", "countingDown", "revertPending", "countryApplying", "isConnecting",
        "show", "editorOpen", "saveDialogOpen", "exportDialogOpen", "changingPassword", "renaming",
        "showChangePassword", "showChangeName", "isAskingPassword"]

    function isTextEntry(item) {
        return !!item && typeof item.cursorPosition === "number" && item.readOnly === false
            && typeof item.text === "string";
    }

    function restartBlocked() {
        if (root.updateLive || Config.writePending || Config.themeApplyInProgress)
            return true;
        if (root.sharingUsed && FileSharing.busy)
            return true;
        if (root.appsUsed && (DefaultApps.busyRole !== "" || AutostartApps.busyId !== ""))
            return true;
        if (root.securityUsed && (SystemSecurity.busy || SystemKernels.busy || GamingTuning.busy))
            return true;
        const focused = root.activeFocusItem;
        if (focused !== searchField && root.isTextEntry(focused) && focused.text.length > 0)
            return true;
        // A typed password is kept nowhere a new window could read it back.
        return root.anyItem(pageHost.loadedPageItems(), item => root.busyFlags.some(flag => item[flag] === true)
            || (root.isTextEntry(item) && item.echoMode !== undefined
                && item.echoMode !== TextInput.Normal && item.text.length > 0));
    }

    function anyItem(items, test) {
        const stack = items.slice();
        const entered = new Set();
        while (stack.length > 0) {
            const item = stack.pop();
            if (!item)
                continue;
            if (test(item))
                return true;
            for (const list of [item.children, item.resources]) {
                for (let i = 0; i < (list?.length ?? 0); i++)
                    stack.push(list[i]);
            }
            // A popup's content sits in the window overlay, not under the page. It's
            // the only way back up the tree, so the only one that could go in circles.
            const content = item.contentItem;
            if (content && content.parent !== item && !entered.has(content)) {
                entered.add(content);
                stack.push(content);
            }
        }
        return false;
    }

    function restartInto(index) {
        root.restarting = true;
        const signalPath = `${Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"}/mainstream-settings-restart-${Date.now()}-${Math.floor(Math.random() * 1e9)}`;
        Quickshell.execDetached({
            command: ["qs", "-p", Quickshell.shellPath("settings.qml")],
            // Of what this window was opened for, only a section not yet shown goes with it.
            environment: ({
                "QS_SETTINGS_PAGE": root.pages[index].component.split("/").pop(),
                "QS_SETTINGS_SECTION": root.pendingSettingsSection || null,
                "QS_SETTINGS_SEARCH_LABEL": root.pendingSetting?.sourceLabel || null,
                "QS_SETTINGS_SEARCH_SECTIONS": root.pendingSetting?.sourceSections.join("\n") || null,
                "QS_SHARING_FOLDER": null,
                "QS_SETTINGS_SIZE": `${Math.round(root.width)}x${Math.round(root.height)}`,
                "QS_SETTINGS_RESTART_SIGNAL": signalPath
            })
        });
        restartWait.command = ["bash", "-c",
            'for i in $(seq 150); do [ -e "$0" ] && { rm -f "$0"; echo up; exit 0; }; sleep 0.1; done; echo timeout',
            signalPath];
        restartWait.running = true;
    }

    // This window stays until the new one is up, so a version that cannot
    // start leaves Settings open, still showing what it showed.
    Process {
        id: restartWait
        stdout: StdioCollector {
            onStreamFinished: {
                if (this.text.trim() === "up") {
                    Qt.quit();
                    return;
                }
                root.restarting = false;
                root.restartFailed = true;
            }
        }
    }

    // A window a restart opened tells the old one, once it is up, to go.
    property bool restartSignalSent: false
    function signalRestarted() {
        const signalPath = Quickshell.env("QS_SETTINGS_RESTART_SIGNAL");
        if (!signalPath || !Config.ready || root.restartSignalSent)
            return;
        root.restartSignalSent = true;
        Quickshell.execDetached(["touch", signalPath]);
    }
    Connections {
        target: Config
        function onReadyChanged() {
            root.signalRestarted();
            root.takeWindowGrowth();
        }
    }

    readonly property string updatePidPath: Directories.updateStateDir + "/update.pid"

    // Invalidate the short freshness window immediately if an update touches
    // the applied tag or lock file.
    FileView {
        id: appliedTagWatch
        path: Directories.appliedTagPath
        watchChanges: true
        printErrors: false
        onFileChanged: {
            root.filesWatchGen += 1;
            reload();
        }
    }
    FileView {
        id: updateLockWatch
        path: Directories.dotfilesClone + "/.update-lock"
        watchChanges: true
        printErrors: false
        onFileChanged: {
            root.filesWatchGen += 1;
            reload();
        }
    }

    // Whether the tree differs from the one this window started on, and whether an update
    // is still copying it. Once replaced it cannot match again, so only the update is asked.
    Process {
        id: filesCheck
        property int startGen: 0
        command: ["bash", "-c",
            '[ "$1" = replaced ] || {'
            + ' h=$(find -H "$0" -type f \\( -name "*.qml" -o -name "*.js" -o -name qmldir \\) -printf "%i %C@ %P\\n" 2>/dev/null | md5sum);'
            + ' h=${h%% *}; [ -z "$1" ] && { echo "base $h"; exit 0; }; [ "$h" = "$1" ] && { echo same; exit 0; }; };'
            + ' bash "$2" "$3" "$4" && { echo updating; exit 0; }; echo replaced',
            Quickshell.shellPath(""), root.filesReplaced ? "replaced" : root.filesBaseline,
            Quickshell.shellPath("scripts/update/update-busy.sh"),
            root.updatePidPath,
            Directories.dotfilesClone + "/.update-lock"]
        stdout: StdioCollector {
            onStreamFinished: root.takeCheck(this.text.trim())
        }
    }

    // A check that never answers must not leave a page change waiting.
    Timer {
        id: checkWatchdog
        interval: 1000
        onTriggered: root.takeCheck("")
    }

    onActiveChanged: {
        if (active)
            root.checkFiles();
        if (root.securityUsed) {
            SystemSecurity.paused = !active;
            SystemKernels.paused = !active;
        }
    }
    onCurrentPageChanged: root.restartRefused = false

    // Here rather than on the page, which can be rebuilt before it could put the old value back.
    Binding {
        target: Appearance
        property: "_judgeSidesEnabled"
        value: root.activePageItem?.showsPillColor ?? false
    }

    Connections {
        target: root.activePageItem
        ignoreUnknownSignals: true
        // The end of a run is when an update has just replaced these files. The
        // pause lets the update's own processes exit before the check.
        function onIsRunningChanged() {
            if (root.activePageItem && !root.activePageItem.isRunning)
                runEndCheck.restart();
        }
        // The Display page's scale apply has fully landed, which Screen.* does
        // not reliably report on Wayland.
        function onScaleApplied() { recenterTimer.restart() }
    }
    Timer {
        id: runEndCheck
        interval: 1500
        onTriggered: root.checkFiles()
    }

    // Read deep-linking from environment variables (set by dialogs)
    // A page may be named by its component file (UpdateConfig.qml) instead of
    // its position, so callers don't have to track this list's ordering.
    property int initialPage: {
        const envPage = Quickshell.env("QS_SETTINGS_PAGE");
        return envPage ? Math.max(root.resolvePage(envPage), 0) : 0;
    }
    // Handed to the next page loaded and cleared once it has looked, so later
    // page visits start at the top as usual.
    property string pendingSettingsSection: Quickshell.env("QS_SETTINGS_SECTION") || ""
    property int currentPage: initialPage

    visible: true
    // A successful run's record goes once the Update page has marked it seen and the window
    // closes (not restarts); a run still going, or one that failed, has no mark and stays.
    onClosing: close => {
        if (root.pageHeld()) {
            close.accepted = false;
            return;
        }
        // Closing now would cut short a change to the boot files or a kernel install.
        // A scheduler switch changes no boot files, so it doesn't hold the window.
        const kernelOpts = root.securityUsed && GamingTuning.busyKind === "kernelopt";
        if (kernelOpts || (root.securityUsed && (SystemSecurity.busy || SystemKernels.busy))) {
            close.accepted = false;
            const section = SystemKernels.busy ? "kernel"
                : kernelOpts ? "kernelOptions"
                : SystemSecurity.busyAction.startsWith("ac-") ? "antiCheat" : "secureBoot";
            if (SystemKernels.busy)
                SystemKernels.closeRefused = true;
            if (kernelOpts)
                GamingTuning.closeRefused = true;
            if (SystemSecurity.busy)
                SystemSecurity.closeRefused = true;
            const gaming = root.pageIndex("GamingConfig.qml");
            if (gaming === root.currentPage && pageHost.displayedPage === gaming && root.activePageReady) {
                root.activePageItem.scrollToSection(section);
            } else {
                root.pendingSettingsSection = section;
                root.requestPage(gaming);
            }
            return;
        }
        if (!root.restarting) {
            Quickshell.execDetached(["bash", "-c",
                '[ -f "$0/update.seen" ] && rm -f "$0/update.log" "$0/update.exit" "$0/update.seen"',
                Directories.updateStateDir]);
        }
        // Left on, the recording submap would keep every shortcut off.
        if (CaptureState.isCapturing())
            Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.submap("reset")']);
        Qt.quit();
    }
    title: Translation.tr("Mainstream Settings")

    // Re-center on the active screen after a monitor scale apply.
    //
    // Why hyprctl instead of Screen.*: on Hyprland/Wayland the QScreen
    // attached properties don't reliably notify when the compositor changes
    // a per-monitor scale at runtime, so reading Screen.width/height after a
    // reload returns the *previous* logical size. That made a 167%→100%
    // change land the window at the old (smaller) centre — visibly up-left
    // of the new true centre — and a 167%→200% change overshoot down-right.
    //
    // hyprctl monitors -j is the source of truth: pixel `width`/`height`
    // plus `scale` give the logical compositor size (width/scale), and
    // `x`/`y` give the monitor origin in the multi-monitor virtual desktop.
    function recenter() {
        recenterProc.running = false;
        recenterProc.running = true;
    }

    Process {
        id: recenterProc
        command: ["hyprctl", "monitors", "-j"]
        // Collected whole. A parser with an empty marker hands over each raw
        // pipe read as it arrives, so on a machine with several screens the
        // JSON arrived in pieces and every piece failed to parse.
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    let mons = JSON.parse(this.text);
                    if (!mons || mons.length === 0) return;
                    let mon = mons.find(m => m.focused) || mons[0];
                    let scale = mon.scale || 1.0;
                    // Hyprland's transform values 1, 3, 5, 7 are 90°/270°
                    // rotations — swap width/height in those cases so the
                    // logical orientation matches the visible one.
                    let rot = (mon.transform || 0) % 2 === 1;
                    let pxW = rot ? mon.height : mon.width;
                    let pxH = rot ? mon.width  : mon.height;
                    let logicalW = pxW / scale;
                    let logicalH = pxH / scale;
                    let tx = Math.round(mon.x + (logicalW - root.width)  / 2);
                    let ty = Math.round(mon.y + (logicalH - root.height) / 2);
                    // Asking for a position it already asked for is what let a
                    // resize become a move become another resize, forking two
                    // hyprctl processes each time round.
                    if (tx === root.lastRecenterX && ty === root.lastRecenterY)
                        return;
                    root.lastRecenterX = tx;
                    root.lastRecenterY = ty;
                    // Wayland xdg-shell does not allow clients to set their
                    // own x/y after creation — assigning root.x/root.y is a
                    // no-op on Hyprland. Ask the compositor to move us via
                    // a hyprctl dispatch keyed on our (translated) title.
                    let titleRegex = (root.title || "")
                        .replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
                    if (!titleRegex) return;
                    recenterMoveProc.command = [
                        "hyprctl", "dispatch",
                        `hl.dsp.window.move({ x = ${tx}, y = ${ty}, window = [[title:^${titleRegex}$]] })`
                    ];
                    recenterMoveProc.running = false;
                    recenterMoveProc.running = true;
                } catch (e) {
                    console.log("settings: could not read monitors for recenter:", e);
                }
            }
        }
    }

    Process { id: recenterMoveProc; command: [] }

    // Where the last move asked for, so the same request is not made twice.
    property int lastRecenterX: -100000
    property int lastRecenterY: -100000

    // Debounce — give hyprctl reload a beat to land before we query so we
    // don't read the pre-apply geometry.
    Timer {
        id: recenterTimer
        interval: 220
        repeat: false
        onTriggered: root.recenter()
    }

    // Not on the window's own size changes: Settings floats, so the user can
    // resize it, and it stays where they put it.
    Screen.onWidthChanged:  recenterTimer.restart()
    Screen.onHeightChanged: recenterTimer.restart()

    Component.onCompleted: {
        // Off so an update copying this tree cannot reload the window and kill its child
        // processes, the update among them; filesCheck restarts onto the new version instead.
        Quickshell.watchFiles = false
        root.checkFiles()
        root.signalRestarted()
        Config.readWriteDelay = 0 // Settings app always only sets one var at a time so delay isn't needed
        root.takeWindowGrowth()
        recenterTimer.restart()
        // Files opens the Sharing page naming the folder that should be
        // shared once sharing is set up.
        const sharingFolder = Quickshell.env("QS_SHARING_FOLDER")
        if (sharingFolder)
            FileSharing.requestFolder(sharingFolder)
    }

    // By pid, since a restart's two windows share the title until the old one goes.
    function bringForward() {
        Quickshell.execDetached(["hyprctl", "dispatch",
            `hl.dsp.focus({ window = "pid:${Quickshell.processId}" })`]);
    }

    IpcHandler {
        target: "settings"
        // QS_SETTINGS_PAGE and QS_SETTINGS_SECTION for a window already open.
        // "restarting" has the caller ask again, reaching the window that stays.
        function openPage(page: string, section: string): string {
            if (root.restarting)
                return "restarting";
            const index = page ? root.resolvePage(page) : -1;
            if (index !== -1) {
                const alreadyLoaded = index === root.currentPage
                    && pageHost.displayedPage === index
                    && root.activePageReady;
                root.pendingSettingsSection = section;
                // Even for the page shown, so it overrides an earlier request still being checked.
                root.requestPage(index);
                if (alreadyLoaded) {
                    // A page still loading takes the section on activation/load instead.
                    if (section && root.activePageItem?.scrollToSection)
                        root.activePageItem.scrollToSection(section);
                    root.pendingSettingsSection = "";
                }
            }
            root.bringForward();
            return "ok";
        }
        // For callers that bring the window forward themselves, such as the welcome installer.
        function showPage(name: string): void {
            root.showPage(name);
        }
        // What QS_SHARING_FOLDER does for a new window, for one already open:
        // qs ipc -p <this file> call settings shareFolder <absolute path>
        // It exits nonzero when no Settings window is running. The window is
        // brought forward here, since the caller has no address for it. It
        // stays void: Files takes any output as an older Settings without
        // this function and opens a new window instead.
        function shareFolder(path: string): void {
            root.sharingUsed = true;
            FileSharing.requestFolder(path);
            root.showPage("SharingConfig.qml");
            root.bringForward();
        }
    }

    // An update under way is what the person opening Settings most likely
    // wants to see, so it is shown unless a page was asked for by name.
    // Check update.pid via FileView first so cold launches with no active
    // update avoid spawning bash.
    FileView {
        id: updatePidView
        path: !Quickshell.env("QS_SETTINGS_PAGE") ? root.updatePidPath : ""
        printErrors: false
        onLoaded: {
            if (text().trim().length > 0)
                updateLiveCheck.running = true;
        }
    }
    Process {
        id: updateLiveCheck
        running: false
        // The pid has to name a live process. A run that was killed, or a
        // machine that lost power, leaves the file behind for good, and
        // existence alone would then force this page open on every launch
        // for the rest of the machine's life.
        command: ["bash", "-c",
            'bash "$0" "$1" >/dev/null 2>&1 && [ ! -f "$2" ]',
            Quickshell.shellPath("scripts/update/update-live.sh"),
            root.updatePidPath,
            Directories.updateStateDir + "/update.exit"]
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) root.showPage("UpdateConfig.qml")
        }
    }

    // The window, side menu and page column grow with UI text size, as far as their labels need.
    // The window takes its size once, when the settings are read: following the slider resized it
    // at every step, which flickered and left the desktop showing past it as it shrank.
    property real windowGrowth: 1
    function takeWindowGrowth() {
        if (Config.ready) {
            root.windowGrowth = Appearance.font.roomGrowth;
            // The one resize Settings makes itself.
            recenterTimer.restart();
        }
    }
    minimumWidth: Math.round(750 * root.windowGrowth)
    minimumHeight: Math.round(500 * root.windowGrowth)
    // A restart opens the new window at the old one's size.
    readonly property var startSize: (Quickshell.env("QS_SETTINGS_SIZE") || "").split("x").map(Number)
    width: root.startSize[0] >= root.minimumWidth ? root.startSize[0] : Math.round(1100 * root.windowGrowth)
    height: root.startSize[1] >= root.minimumHeight ? root.startSize[1] : Math.round(750 * root.windowGrowth)
    color: Appearance.m3colors.m3background

    ColumnLayout {
        anchors {
            fill: parent
            margins: contentPadding
        }

        Keys.onPressed: (event) => {
            // Shift is allowed through: Ctrl+Shift+Tab arrives as Backtab with it held.
            if ((event.modifiers & ~Qt.ShiftModifier) === Qt.ControlModifier) {
                // From a page change still being checked, so quick presses add up.
                const from = root.pendingPage !== -1 ? root.pendingPage : root.currentPage;
                if (event.key === Qt.Key_PageDown) {
                    root.requestPage(Math.min(from + 1, root.pages.length - 1))
                    event.accepted = true;
                } 
                else if (event.key === Qt.Key_PageUp) {
                    root.requestPage(Math.max(from - 1, 0))
                    event.accepted = true;
                }
                else if (event.key === Qt.Key_Tab) {
                    root.requestPage((from + 1) % root.pages.length);
                    event.accepted = true;
                }
                else if (event.key === Qt.Key_Backtab) {
                    root.requestPage((from - 1 + root.pages.length) % root.pages.length);
                    event.accepted = true;
                }
            }
        }

        Item { // Titlebar
            visible: Config.options?.windows.showTitlebar
            Layout.fillWidth: true
            Layout.fillHeight: false
            implicitHeight: titleText.implicitHeight
            StyledText {
                id: titleText
                anchors {
                    left: Config.options.windows.centerTitle ? undefined : parent.left
                    horizontalCenter: Config.options.windows.centerTitle ? parent.horizontalCenter : undefined
                    verticalCenter: parent.verticalCenter
                    leftMargin: 12
                }
                color: Appearance.colors.colOnLayer0
                text: Translation.tr("Settings")
                font {
                    family: Appearance.font.family.title
                    pixelSize: Appearance.font.pixelSize.title
                    variableAxes: Appearance.font.variableAxes.title
                }
            }
        }

        NoticeBox {
            Layout.fillWidth: true
            visible: root.filesReplaced
            materialIcon: "update"
            text: root.restarting ? Translation.tr("Restarting Settings…")
                : root.restartRefused ? Translation.tr("Something is still running or unsaved. Finish it, then restart Settings.")
                : root.restartFailed ? Translation.tr("Settings could not restart. You can keep using this window, or try again.")
                : Translation.tr("Settings was updated. Restart it to use the new version.")

            Item {
                Layout.fillWidth: true
            }
            RippleButtonWithIcon {
                Layout.fillWidth: false
                buttonRadius: Appearance.rounding.small
                colBackground: CF.ColorUtils.transparentize(Appearance.colors.colPrimaryContainer)
                colBackgroundHover: Appearance.colors.colPrimaryContainerHover
                colRipple: Appearance.colors.colPrimaryContainerActive
                enabled: !root.restarting
                materialIcon: "restart_alt"
                mainText: Translation.tr("Restart")
                onClicked: root.requestRestart()
            }
        }

        RowLayout { // Window content with navigation rail and content pane
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: contentPadding
            Item {
                id: navRailWrapper
                Layout.fillHeight: true
                Layout.margins: 5
                implicitWidth: Math.max(150 * Appearance.font.roomGrowth, navRail.implicitWidth, searchNavButton.visualWidth)

                SettingsNavButton {
                    id: searchNavButton
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: implicitHeight
                    toggled: root.searching
                    buttonIcon: "search"
                    buttonText: Translation.tr("Search")
                    Accessible.name: buttonText
                    onClicked: root.openSearch()
                }
                Flickable {
                    id: navRailFlickable
                    anchors.top: searchNavButton.bottom
                    anchors.topMargin: 8
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    clip: true
                    contentWidth: width
                    contentHeight: navRail.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AlwaysOff }

                ColumnLayout {
                    id: navRail
                    width: navRailFlickable.width
                    spacing: 0

                    Repeater {
                        model: root.pages
                        delegate: ColumnLayout {
                            required property int index
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 0

                            // Divider whenever the group changes — driven off each
                            // page's `group`, so pages can be added, removed, or
                            // reordered without touching hardcoded indices.
                            Rectangle {
                                visible: index > 0 && root.pages[index - 1].group !== modelData.group
                                Layout.fillWidth: true
                                Layout.margins: 12
                                implicitHeight: 1
                                opacity: 0.3
                                color: Appearance.m3colors.m3outlineVariant
                            }

                            SettingsNavButton {
                                toggled: !root.searching && root.currentPage === index
                                onPressed: root.requestPage(index)
                                buttonIcon: modelData.icon
                                buttonIconRotation: modelData.iconRotation ?? 0
                                buttonText: modelData.name
                            }
                        }
                    }
                } // ColumnLayout navRail
                } // Flickable
            }
            Rectangle { // Content container
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: Appearance.m3colors.m3surfaceContainerLow
                radius: Appearance.rounding.windowRounding - root.contentPadding

                MaterialTextField {
                    id: searchField
                    visible: root.searching
                    anchors.top: parent.top
                    anchors.topMargin: 12
                    anchors.left: searchResults.left
                    anchors.right: searchResults.right
                    implicitHeight: Math.round(48 * Appearance.font.roomGrowth)
                    leftPadding: 36 * Appearance.font.roomGrowth
                    rightPadding: clearSearch.visible ? clearSearch.width + 8 : 12
                    placeholderText: Translation.tr("Search")
                    Accessible.name: placeholderText
                    selectByMouse: true
                    wrapMode: TextInput.NoWrap
                    onAccepted: root.openSearchResult(root.searchMatches[Math.max(0, searchResults.currentIndex)])
                    Keys.onDownPressed: searchResults.incrementCurrentIndex()
                    Keys.onUpPressed: searchResults.decrementCurrentIndex()

                    MaterialSymbol {
                        anchors.left: parent.left
                        anchors.leftMargin: 10 * Appearance.font.roomGrowth
                        anchors.verticalCenter: parent.verticalCenter
                        iconSize: Appearance.font.scaled(20)
                        color: Appearance.colors.colSubtext
                        text: "search"
                    }

                    RippleButton {
                        id: clearSearch
                        visible: searchField.text.length > 0
                        anchors.right: parent.right
                        anchors.rightMargin: 5
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.round(32 * Appearance.font.roomGrowth)
                        height: width
                        buttonRadius: Appearance.rounding.full
                        Accessible.name: Translation.tr("Clear search")
                        onClicked: {
                            searchField.clear();
                            searchField.forceActiveFocus();
                        }
                        contentItem: MaterialSymbol {
                            text: "close"
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            iconSize: Appearance.font.scaled(17)
                            color: Appearance.colors.colSubtext
                        }
                    }
                }

                ListView {
                    id: searchResults
                    visible: root.searching
                    anchors.top: searchField.bottom
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 12
                    anchors.leftMargin: Math.max(12, (parent.width - 680 * Appearance.font.roomGrowth) / 2)
                    anchors.rightMargin: anchors.leftMargin
                    clip: true
                    spacing: 4
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.searching ? root.searchMatches : []
                    onModelChanged: currentIndex = model.length ? 0 : -1
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    delegate: RippleButton {
                        required property var modelData
                        required property int index
                        width: Math.max(0, ListView.view.width - 8)
                        implicitHeight: contentItem.implicitHeight + 2 * verticalPadding
                        horizontalPadding: 14
                        verticalPadding: 10
                        buttonRadius: Appearance.rounding.small
                        colBackground: ListView.isCurrentItem ? Appearance.colors.colSecondaryContainer : Appearance.colors.colLayer1
                        Accessible.name: modelData.label
                        Accessible.description: modelData.breadcrumb
                        onClicked: root.openSearchResult(modelData)
                        contentItem: RowLayout {
                            spacing: 12
                            MaterialSymbol {
                                text: modelData.icon
                                rotation: modelData.iconRotation
                                iconSize: Appearance.font.scaled(22)
                                color: Appearance.colors.colOnLayer1
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2
                                StyledText {
                                    Layout.fillWidth: true
                                    text: modelData.label
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                }
                                StyledText {
                                    visible: modelData.breadcrumb.length > 0
                                    Layout.fillWidth: true
                                    text: modelData.breadcrumb
                                    textFormat: Text.PlainText
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: Appearance.colors.colSubtext
                                    elide: Text.ElideRight
                                }
                            }
                            MaterialSymbol {
                                text: "chevron_right"
                                iconSize: Appearance.font.scaled(18)
                                color: Appearance.colors.colSubtext
                            }
                        }
                    }
                }

                StyledText {
                    anchors.centerIn: parent
                    visible: root.searching && searchField.text.trim().length > 0
                        && !searchIndex.running && searchResults.count === 0
                    text: root.settingsIndexFailed ? Translation.tr("Unavailable") : Translation.tr("No results")
                    color: Appearance.colors.colSubtext
                }

                Item {
                    id: pageContainer
                    anchors.fill: parent
                    visible: !root.searching
                    clip: true

                    Item {
                        id: pageHost
                        anchors.fill: parent
                        opacity: 1.0
                        transform: Translate {
                            id: pageSlide
                            y: 0
                        }

                        // Gate on both Config and MaterialThemeLoader so the initial page
                        // loads once with real theme colors instead of loading twice on cold start.
                        // Referencing MaterialThemeLoader.ready also instantiates the singleton.
                        readonly property bool ready: Config.ready && MaterialThemeLoader.ready
                        // Bounded LRU cache cap for static/config-backed pages (oldest -> newest).
                        readonly property int maxCachedPages: 7
                        property int displayedPage: -1
                        property var cachedPages: []

                        readonly property Loader activeLoader: displayedPage >= 0 && pageRepeater.count > displayedPage
                            ? pageRepeater.itemAt(displayedPage)
                            : null
                        readonly property Item activeItem: activeLoader?.item ?? null
                        readonly property bool activeReady: activeLoader?.status === Loader.Ready && activeItem !== null

                        function isCacheable(index) {
                            return index >= 0 && index < root.pages.length && root.pages[index].cacheable !== false;
                        }

                        function isPageCachedAndReady(index) {
                            if (index < 0 || index >= pageRepeater.count || cachedPages.indexOf(index) === -1)
                                return false;
                            const loader = pageRepeater.itemAt(index);
                            return loader?.status === Loader.Ready && loader.item !== null;
                        }

                        function loadedPageItems() {
                            const items = [];
                            for (let i = 0; i < pageRepeater.count; i++) {
                                const loader = pageRepeater.itemAt(i);
                                if (loader?.active && loader.item)
                                    items.push(loader.item);
                            }
                            return items;
                        }

                        function evictToCapacity(limit, keepIndex) {
                            if (cachedPages.length <= limit)
                                return;
                            const next = cachedPages.slice();
                            while (next.length > limit) {
                                const victimPos = next.findIndex(i => {
                                    if (i === keepIndex || i === displayedPage)
                                        return false;
                                    const loader = pageRepeater.itemAt(i);
                                    return loader?.item?.holdsWindow !== true;
                                });
                                if (victimPos === -1)
                                    break;
                                next.splice(victimPos, 1);
                            }
                            cachedPages = next;
                        }

                        function commitPageSwitch(target) {
                            if (!ready || target < 0 || target >= root.pages.length)
                                return;
                            const cacheable = isCacheable(target);
                            const alreadyCached = cachedPages.indexOf(target) !== -1;
                            const wasReady = isPageCachedAndReady(target);

                            // Evict the oldest unheld entry before creating a new cacheable
                            // page so peak cached instances never exceed maxCachedPages.
                            if (cacheable && !alreadyCached)
                                evictToCapacity(Math.max(0, maxCachedPages - 1), target);

                            // A picker or editor lives in the window, so a kept page would leave its own open
                            // over the next one. Its items are only searched when the overlay shows something.
                            const left = displayedPage;
                            if (left !== target && cachedPages.includes(left) && (activeItem?.editorOpen === true
                                    || (root.Overlay.overlay.visibleChildren.length > 0
                                        && root.anyItem([activeItem], item => item.opened === true || item.item?.opened === true))))
                                cachedPages = cachedPages.filter(i => i !== left);

                            displayedPage = target;

                            if (cacheable) {
                                const next = cachedPages.filter(i => i !== target);
                                next.push(target);
                                cachedPages = next;
                                evictToCapacity(maxCachedPages, target);
                            }

                            // Cache hits do not re-emit Loader.onLoaded, so run activation hooks now.
                            if (wasReady)
                                handlePageReady(target, activeItem);
                        }

                        function handlePageReady(index, item) {
                            if (index !== displayedPage || !item)
                                return;
                            const loadedPage = root.pages[index].component;
                            if (loadedPage.endsWith("SharingConfig.qml"))
                                root.sharingUsed = true;
                            else if (loadedPage.endsWith("ManageAppsConfig.qml"))
                                root.appsUsed = true;
                            else if (loadedPage.endsWith("GamingConfig.qml"))
                                root.securityUsed = true;
                            root.revealSearchResult();
                            if (!root.pendingSettingsSection)
                                return;
                            if (!item.scrollToSection) {
                                root.pendingSettingsSection = "";
                                return;
                            }
                            const name = root.pendingSettingsSection;
                            // After layout: section positions are not final inside onLoaded.
                            Qt.callLater(() => {
                                if (item !== root.activePageItem)
                                    return;
                                item.scrollToSection(name);
                                // A request that came in meanwhile keeps its own section.
                                if (root.pendingSettingsSection === name)
                                    root.pendingSettingsSection = "";
                            });
                        }

                        function loadInitialPage() {
                            if (ready && displayedPage === -1 && root.currentPage >= 0 && root.currentPage < root.pages.length)
                                commitPageSwitch(root.currentPage);
                        }

                        function transitionToCurrentPage() {
                            if (!ready)
                                return;
                            const target = root.currentPage;
                            if (target < 0 || target >= root.pages.length)
                                return;
                            if (target === displayedPage) {
                                switchAnim.stop();
                                enterAnim.stop();
                                pageHost.opacity = 1.0;
                                pageSlide.y = 0;
                                handlePageReady(target, activeItem);
                                return;
                            }
                            switchAnim.stop();
                            enterAnim.stop();
                            if (isPageCachedAndReady(target)) {
                                // Cache hit: page already exists — swap immediately and slide in.
                                commitPageSwitch(target);
                                pageHost.opacity = 0.0;
                                pageSlide.y = 20;
                                enterAnim.start();
                            } else {
                                switchAnim.start();
                            }
                        }

                        function evictCachedPagesForThemeChange() {
                            // Drop all cached pages except any holding the window so subsequent
                            // revisits rebuild against the updated palette.
                            cachedPages = cachedPages.filter(i => {
                                const loader = pageRepeater.itemAt(i);
                                return loader?.item?.holdsWindow === true;
                            });
                        }

                        function reloadCurrentPage() {
                            if (!ready || displayedPage < 0)
                                return;
                            const loader = activeLoader;
                            if (!loader || !loader.active)
                                return;
                            const current = displayedPage;
                            cachedPages = cachedPages.filter(i => i !== current);
                            loader.reloadPage();
                            if (isCacheable(current))
                                cachedPages = [...cachedPages, current];
                        }

                        onReadyChanged: loadInitialPage()
                        Component.onCompleted: loadInitialPage()

                        Repeater {
                            id: pageRepeater
                            model: root.pages
                            delegate: Loader {
                                id: pageSlot
                                required property int index
                                required property var modelData

                                readonly property bool isCurrent: pageHost.displayedPage === index
                                readonly property bool isCached: pageHost.cachedPages.indexOf(index) !== -1
                                property bool reloading: false

                                anchors.fill: parent
                                // Hidden cached pages stay dormant (no visible-gated timers, focus, or input).
                                visible: isCurrent
                                enabled: isCurrent
                                active: pageHost.ready && !reloading && (isCurrent || isCached)
                                // Per-page opt-in (see the page entries above) — currently
                                // only DisplayConfig flips this on. Async loads avoid the
                                // page-swap stutter on heavy pages but break layouts that
                                // assume the Loader's content is sized synchronously, so
                                // we don't apply it as a blanket setting.
                                asynchronous: active && (modelData.asynchronous ?? false)
                                source: active ? modelData.component : ""

                                function reloadPage() {
                                    reloading = true;
                                    reloading = false;
                                }

                                onLoaded: pageHost.handlePageReady(index, item)
                            }
                        }

                        Connections {
                            target: Appearance
                            function onThemeRevisionChanged() {
                                // Skip cold-start initial palette load (0 -> 1) and pre-ready state;
                                // evict cached pages on live theme changes (themeRevision > 1).
                                if (!pageHost.ready || pageHost.displayedPage < 0 || Appearance.themeRevision <= 1)
                                    return;
                                const current = pageHost.displayedPage;
                                // The Update page is left standing: its colors
                                // follow Appearance on their own, and rebuilding it
                                // replays the whole run record and asks for the
                                // pending list again, on every wallpaper change.
                                // A page holding the window would lose its run.
                                const keepCurrent = root.pages[current].component.endsWith("UpdateConfig.qml")
                                    || root.activePageItem?.holdsWindow === true;
                                pageHost.evictCachedPagesForThemeChange();
                                if (!keepCurrent)
                                    pageHost.reloadCurrentPage();
                            }
                        }

                        Connections {
                            target: root
                            function onCurrentPageChanged() {
                                pageHost.transitionToCurrentPage();
                            }
                        }

                        ParallelAnimation {
                            id: enterAnim
                            NumberAnimation {
                                target: pageHost
                                properties: "opacity"
                                from: 0
                                to: 1
                                duration: 200
                                easing.type: Appearance.animation.elementMoveEnter.type
                                easing.bezierCurve: Appearance.animationCurves.emphasizedLastHalf
                            }
                            NumberAnimation {
                                target: pageSlide
                                property: "y"
                                from: 20
                                to: 0
                                duration: 200
                                easing.type: Appearance.animation.elementMoveEnter.type
                                easing.bezierCurve: Appearance.animationCurves.emphasizedLastHalf
                            }
                        }

                        SequentialAnimation {
                            id: switchAnim

                            NumberAnimation {
                                target: pageHost
                                properties: "opacity"
                                to: 0
                                duration: 100
                                easing.type: Appearance.animation.elementMoveExit.type
                                easing.bezierCurve: Appearance.animationCurves.emphasizedFirstHalf
                            }
                            ParallelAnimation {
                                ScriptAction {
                                    script: pageHost.commitPageSwitch(root.currentPage)
                                }
                                PropertyAction {
                                    target: pageSlide
                                    property: "y"
                                    value: 20
                                }
                            }
                            ParallelAnimation {
                                NumberAnimation {
                                    target: pageHost
                                    properties: "opacity"
                                    from: 0
                                    to: 1
                                    duration: 200
                                    easing.type: Appearance.animation.elementMoveEnter.type
                                    easing.bezierCurve: Appearance.animationCurves.emphasizedLastHalf
                                }
                                NumberAnimation {
                                    target: pageSlide
                                    property: "y"
                                    to: 0
                                    duration: 200
                                    easing.type: Appearance.animation.elementMoveEnter.type
                                    easing.bezierCurve: Appearance.animationCurves.emphasizedLastHalf
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // Inline nav button for settings — same visual style as NavigationRailButton
    // in expanded mode but without states/transitions to avoid animation on first open.
    component SettingsNavButton: TabButton {
        id: navBtn
        property bool toggled: false
        property string buttonIcon
        // A glyph that only reads correctly one way up, the bar's among them,
        // is turned here. NavigationRailButton has carried this for its own
        // rows all along; this one had the value passed to it and nowhere to
        // put it, so the bar's icon sat upside down.
        property real buttonIconRotation: 0
        property string buttonText

        readonly property real baseSize: 56 * Appearance.font.roomGrowth
        readonly property real visualWidth: baseSize + 20 + navBtnText.implicitWidth

        Layout.fillWidth: true
        implicitHeight: baseSize
        padding: 0
        background: null
        PointingHandInteraction {}

        contentItem: Item {
            anchors {
                top: parent.top
                bottom: parent.bottom
                left: parent.left
            }
            implicitWidth: navBtn.visualWidth

            Rectangle {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                implicitWidth: navBtn.visualWidth
                radius: Appearance.rounding.full
                color: navBtn.toggled ?
                    (navBtn.down ? Appearance.colors.colSecondaryContainerActive : navBtn.hovered ? Appearance.colors.colSecondaryContainerHover : Appearance.colors.colSecondaryContainer) :
                    (navBtn.down ? Appearance.colors.colLayer1Active : navBtn.hovered ? Appearance.colors.colLayer1Hover : CF.ColorUtils.transparentize(Appearance.colors.colLayer1Hover, 1))

                Behavior on color {
                    FastColorAnimation {}
                }
            }

            Item {
                id: navBtnIconArea
                implicitWidth: navBtn.baseSize
                implicitHeight: 32 * Appearance.font.roomGrowth
                anchors {
                    left: parent.left
                    verticalCenter: parent.verticalCenter
                }
                MaterialSymbol {
                    anchors.centerIn: parent
                    iconSize: 24 * Appearance.font.roomGrowth
                    fill: navBtn.toggled ? 1 : 0
                    font.weight: (navBtn.toggled || navBtn.hovered) ? Font.DemiBold : Font.Normal
                    text: navBtn.buttonIcon
                    rotation: navBtn.buttonIconRotation
                    color: navBtn.toggled ? Appearance.m3colors.m3onSecondaryContainer : Appearance.colors.colOnLayer1

                    Behavior on color {
                        FastColorAnimation {}
                    }
                }
            }

            StyledText {
                id: navBtnText
                anchors {
                    left: navBtnIconArea.right
                    verticalCenter: navBtnIconArea.verticalCenter
                }
                text: navBtn.buttonText
                font.pixelSize: Appearance.font.scaled(14)
                color: Appearance.colors.colOnLayer1
            }
        }
    }
}
