pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import qs.services.core
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.settings.storage
import "storage/storage_cache.js" as StorageCache

ContentPage {
    id: root
    forceWidth: true
    baseWidth: Math.max(0, Math.min(600 * Appearance.font.roomGrowth, width - 40))

    readonly property string script: `${FileUtils.trimFileProtocol(Directories.scriptPath)}/storage/storage.py`
    readonly property string homePath: FileUtils.trimFileProtocol(Directories.home)
    // Below this share free, the page says so at the top.
    readonly property real lowSpaceShare: 0.1
    readonly property real smallestCleanup: 1024 * 1024
    readonly property int shownEntries: 15
    readonly property var lowPriority: ["nice", "-n", "10", "ionice", "-c", "3"]

    property var disks: StorageCache.hasData() ? StorageCache.snapshot().disks : []
    property var efi: StorageCache.hasData() ? StorageCache.snapshot().efi : null
    readonly property bool efiLow: root.efi !== null && root.efi.free < 150 * 1024 * 1024
    property var usage: StorageCache.hasData() ? StorageCache.snapshot().usage : ({})
    property var cleanups: StorageCache.hasData() ? StorageCache.snapshot().cleanups : ({})
    property string cleaningId: ""
    property string cleanError: ""
    // Cleanups done since the saved scan was last written, so its copy of them is out of date.
    property var cleanedIds: StorageCache.hasData() ? StorageCache.snapshot().cleanedIds : []
    // Kept here rather than in the rows, which are rebuilt whenever an update reorders a list.
    property string confirmingCleanup: ""
    property string confirmingEntry: ""
    property string browsePath: root.homePath
    property var browseResult: StorageCache.getBrowse(root.homePath)
    property var largeFiles: StorageCache.hasData() ? StorageCache.snapshot().largeFiles : []
    property var games: StorageCache.hasData() ? StorageCache.snapshot().games : []
    property string entryError: ""
    property bool _pendingFollowUpFiles: false

    // What each part of the disk is called, in the order a tie falls. Flatpak's two places read as one.
    readonly property var usageParts: [
        { key: "apps", ids: ["apps"], icon: "apps", name: Translation.tr("Apps") },
        { key: "flatpak", ids: ["flatpak", "flatpakSystem"], icon: "package_2", name: Translation.tr("Flatpak apps") },
        { key: "appimages", ids: ["appimages"], icon: "install_desktop", name: Translation.tr("AppImages") },
        { key: "games", ids: ["games"], icon: "sports_esports", name: Translation.tr("Games") },
        { key: "documents", ids: ["documents"], icon: "description", name: Translation.tr("Documents") },
        { key: "downloads", ids: ["downloads"], icon: "download", name: Translation.tr("Downloads") },
        { key: "pictures", ids: ["pictures"], icon: "image", name: Translation.tr("Pictures") },
        { key: "videos", ids: ["videos"], icon: "movie", name: Translation.tr("Videos") },
        { key: "music", ids: ["music"], icon: "music_note", name: Translation.tr("Music") },
        { key: "cache", ids: ["cache"], icon: "cached", name: Translation.tr("App caches") },
        { key: "trash", ids: ["trash"], icon: "delete", name: Translation.tr("Trash") },
        { key: "otherHome", ids: ["otherHome"], icon: "folder", name: Translation.tr("Other files in Home") }
    ]

    readonly property var cleanupRows: [
        {
            id: "trash", icon: "delete", name: Translation.tr("Trash"), action: Translation.tr("Empty"),
            detail: Translation.tr("Files you already deleted."),
            warning: Translation.tr("Empty the Trash? These files can't be brought back.")
        },
        {
            id: "toolCaches", icon: "deployed_code", name: Translation.tr("Build and download caches"), action: Translation.tr("Clean"),
            detail: Translation.tr("Kept by yay, uv, npm and similar tools. They download again when needed."),
            warning: Translation.tr("Clear these caches? The next build may take longer.")
        },
        {
            id: "resolve", icon: "movie_edit", name: Translation.tr("DaVinci Resolve install files"), action: Translation.tr("Remove"),
            detail: Translation.tr("Saved copies of Resolve for reinstalling it or going back a version, and any leftover download."),
            warning: Translation.tr("Remove them? Reinstalling Resolve or going back a version then means downloading and building it again.")
        },
        {
            id: "packages", icon: "inventory_2", name: Translation.tr("Old package versions"), action: Translation.tr("Clean"), admin: true,
            detail: Translation.tr("Older copies of updates. The newest copy of each stays."),
            warning: Translation.tr("Remove the older copies? You won't be able to roll back to them without downloading them again.")
        },
        {
            id: "coredumps", icon: "bug_report", name: Translation.tr("Crash reports"), action: Translation.tr("Clean"), admin: true,
            detail: Translation.tr("Memory saved when an app crashes. Only useful for debugging."),
            warning: Translation.tr("Delete the crash reports? Saved crashes can no longer be investigated.")
        },
        {
            id: "orphans", icon: "extension_off", name: Translation.tr("Unused packages"), action: Translation.tr("Remove"), admin: true,
            detail: Translation.tr("Installed for something that no longer needs them."),
            warning: Translation.tr("Remove these packages? Anything you installed by hand and still use can be installed again.")
        },
        {
            id: "logs", icon: "receipt_long", name: Translation.tr("System logs"), action: Translation.tr("Clean"), admin: true,
            detail: Translation.tr("Older log entries. The newest 200 MB stay."),
            warning: Translation.tr("Delete the older log entries?")
        },
        {
            id: "thumbnails", icon: "photo_library", name: Translation.tr("Thumbnails"), action: Translation.tr("Clean"),
            detail: Translation.tr("Small previews of your files. They are made again when needed."),
            warning: Translation.tr("Clear the thumbnails? Folders may take a moment to fill in next time.")
        },
        {
            id: "shaderCaches", icon: "texture", name: Translation.tr("Shader caches"), action: Translation.tr("Clean"),
            detail: Translation.tr("Saved by your graphics driver so games load faster. Games build them again, and may stutter at first."),
            warning: Translation.tr("Clear the shader caches? Games may stutter for a while as they build them again.")
        },
        {
            id: "flatpaks", icon: "package_2", name: Translation.tr("Unused Flatpak runtimes"), action: Translation.tr("Remove"),
            detail: Translation.tr("Shared parts no installed Flatpak app needs."),
            warning: Translation.tr("Remove these runtimes?")
        }
    ]

    readonly property var shownCleanups: root.cleanupRows
        .filter(row => {
            const found = root.cleanups[row.id];
            return found && (found.size >= root.smallestCleanup || (found.size === 0 && found.items.length > 0));
        })
        .sort((a, b) => root.cleanups[b.id].size - root.cleanups[a.id].size)
    readonly property real cleanupTotal: root.shownCleanups.reduce((sum, row) => sum + root.cleanups[row.id].size, 0)

    function formatSize(bytes) {
        if (bytes < 1024 * 1024)
            return Translation.tr("%1 KB").arg(Math.round(bytes / 1024));
        if (bytes < 1024 * 1024 * 1024)
            return Translation.tr("%1 MB").arg(Math.round(bytes / 1048576));
        const gigabytes = bytes / 1073741824;
        return Translation.tr("%1 GB").arg(gigabytes < 100 ? gigabytes.toFixed(1) : Math.round(gigabytes));
    }

    // One themed hue per part, so the bar stays readable with a dozen of them.
    function partColor(index) {
        const primary = Appearance.colors.colPrimary;
        const hue = (primary.hslHue + index * 0.13) % 1;
        return Qt.hsla(hue, Math.max(0.45, primary.hslSaturation), Math.min(0.72, Math.max(0.52, primary.hslLightness)), 1);
    }

    // A disk's parts by size, then whatever nothing was measured for, which includes recovery snapshots.
    function partsOf(disk) {
        const parts = [];
        let measured = 0;
        for (const part of root.usageParts) {
            let size = 0;
            let path = "";
            for (const id of part.ids) {
                const found = root.usage[id];
                if (found && found.device === disk.device) {
                    size += found.size;
                    path = path || found.path;
                }
            }
            measured += size;
            if (size > 0)
                parts.push({ name: part.name, icon: part.icon, size: size, path: path, key: part.key });
        }
        if (parts.length === 0)
            return parts;
        parts.sort((a, b) => b.size - a.size);
        parts.forEach((part, index) => part.color = root.partColor(index));
        if (disk.used > measured)
            parts.push({ name: Translation.tr("System and other"), icon: "settings_applications", size: disk.used - measured,
                path: "", key: "system", color: Appearance.colors.colOutline });
        return parts;
    }

    function _barePath(path) {
        return String(path ?? "").replace(/\/+$/, "");
    }

    function rescan() {
        // The scan measures the cleanups again, and an older answer must not land after it.
        cleanupsFinder.running = false;
        scanner.running = false;
        scanner.running = true;
    }

    function browse(path, forceFetch) {
        root.browsePath = path;
        root.entryError = "";
        const cached = !forceFetch ? StorageCache.getBrowse(path) : null;
        if (cached && StorageCache.isFresh()) {
            root.browseResult = cached;
            return;
        }
        root.browseResult = cached;
        browser.command = ["python3", "-I", root.script, "list", path];
        browser.running = false;
        browser.running = true;
    }

    function refreshFiles(skipHomeBrowse) {
        if (!skipHomeBrowse || root._barePath(root.browsePath) !== root._barePath(root.homePath))
            root.browse(root.browsePath, true);
        largeFinder.running = false;
        largeFinder.running = true;
        gamesFinder.running = false;
        gamesFinder.running = true;
    }

    function refreshAll() {
        StorageCache.invalidate();
        // Run scanner first (which also derives ~ top-level browse from its du walk),
        // then start largeFiles & games once scanner finishes to avoid 4 concurrent Home walks.
        root._pendingFollowUpFiles = true;
        if (root._barePath(root.browsePath) !== root._barePath(root.homePath))
            root.browse(root.browsePath, true);
        root.rescan();
    }

    function clean(id) {
        root.cleaningId = id;
        root.cleanError = "";
        cleaner.command = ["python3", "-I", root.script, "clean", id];
        cleaner.running = true;
    }

    function moveToTrash(path) {
        root.entryError = "";
        trasher.command = ["python3", "-I", root.script, "trash", path];
        trasher.running = true;
    }

    Component.onCompleted: {
        if (!StorageCache.isFresh()) {
            root._pendingFollowUpFiles = true;
            root.rescan();
        } else {
            // Only the walks over Home are skipped. The rest is quick, and may have changed since.
            cleanupsFinder.running = true;
            gamesFinder.running = true;
            if (!StorageCache.snapshot().hasLarge)
                largeFinder.running = true;
            if (!root.browseResult)
                root.browse(root.browsePath, true);
        }
    }

    Process {
        id: scanner
        command: [...root.lowPriority, "python3", "-I", root.script, "scan"]
        property var freshDisks: []
        // Usage and cleanups land in batches, the saved scan and then the fresh one, so the bar doesn't
        // reshuffle with every folder measured and the cleanup rows aren't rebuilt with every line.
        property var freshUsage: ({})
        property var pendingCleanups: ({})
        property bool replayed: false
        property bool receivedBrowseHome: false
        property var cleanedAtStart: []
        function publishUsage() {
            root.usage = Object.assign({}, root.usage, scanner.freshUsage);
            StorageCache.setUsage(root.usage);
        }
        function publishCleanups() {
            if (Object.keys(scanner.pendingCleanups).length === 0)
                return;
            root.cleanups = Object.assign({}, root.cleanups, scanner.pendingCleanups);
            StorageCache.setCleanups(root.cleanups);
            scanner.pendingCleanups = {};
        }
        stdout: SplitParser {
            onRead: data => {
                let entry;
                try { entry = JSON.parse(data); } catch (e) { return; }
                if (entry.kind === "disk") {
                    scanner.freshDisks = scanner.freshDisks.concat([entry]);
                    root.disks = scanner.freshDisks;
                    StorageCache.setDisks(root.disks);
                } else if (entry.kind === "efi") {
                    root.efi = entry;
                    StorageCache.setEfi(entry);
                } else if (entry.kind === "usage") {
                    // Every fresh cleanup comes before the first fresh usage line.
                    if (scanner.replayed)
                        scanner.publishCleanups();
                    scanner.freshUsage[entry.id] = entry;
                } else if (entry.kind === "browseHome") {
                    const browseObj = { path: entry.path, size: entry.size, entries: entry.entries || [] };
                    StorageCache.setBrowse(entry.path, browseObj);
                    if (scanner.replayed)
                        scanner.receivedBrowseHome = true;
                    if (root._barePath(root.browsePath) === root._barePath(entry.path))
                        root.browseResult = browseObj;
                } else if (entry.kind === "cached") {
                    scanner.replayed = true;
                    scanner.publishUsage();
                    scanner.publishCleanups();
                } else if (entry.kind === "clean") {
                    // The saved scan is never newer than what is already shown.
                    if (!scanner.replayed && entry.id in root.cleanups)
                        return;
                    // Only a scan started after a cleanup finished measures it as it is now.
                    if (!root.cleanedIds.includes(entry.id) || (scanner.replayed && scanner.cleanedAtStart.includes(entry.id)))
                        scanner.pendingCleanups[entry.id] = entry;
                }
            }
        }
        onRunningChanged: {
            if (running) {
                scanner.freshDisks = [];
                scanner.freshUsage = {};
                scanner.pendingCleanups = {};
                scanner.replayed = false;
                scanner.receivedBrowseHome = false;
                scanner.cleanedAtStart = root.cleanedIds;
            }
        }
        onExited: (exitCode, exitStatus) => {
            scanner.publishUsage();
            scanner.publishCleanups();
            // A scan that finished saved fresh sizes for the cleanups done before it started.
            if (exitCode === 0 && exitStatus === 0) {
                root.cleanedIds = root.cleanedIds.filter(id => !scanner.cleanedAtStart.includes(id));
                StorageCache.setCleanedIds(root.cleanedIds);
                StorageCache.markScanCompleted();
            }
            const needsHomeBrowse = !scanner.receivedBrowseHome && root._barePath(root.browsePath) === root._barePath(root.homePath);
            if (root._pendingFollowUpFiles) {
                root._pendingFollowUpFiles = false;
                root.refreshFiles(!needsHomeBrowse);
            } else if (needsHomeBrowse) {
                root.browse(root.homePath, true);
            }
        }
    }

    Process {
        id: cleanupsFinder
        command: [...root.lowPriority, "python3", "-I", root.script, "cleanups"]
        stdout: StdioCollector {
            id: cleanupsOutput
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0 || exitStatus !== 0)
                return;
            const entries = cleanupsOutput.text.trim().split("\n").map(line => JSON.parse(line));
            const cleanups = {};
            for (const entry of entries.filter(entry => entry.kind === "clean"))
                cleanups[entry.id] = entry;
            root.disks = entries.filter(entry => entry.kind === "disk");
            StorageCache.setDisks(root.disks);
            root.cleanups = cleanups;
            StorageCache.setCleanups(root.cleanups);
        }
    }

    Process {
        id: browser
        stdout: StdioCollector {
            id: browserOutput
        }
        onExited: (exitCode, exitStatus) => {
            // A run stopped for a newer one has no output, which would read as an empty folder.
            if (exitStatus !== 0)
                return;
            let result;
            try {
                result = JSON.parse(browserOutput.text);
            } catch (e) {
                result = { path: root.browsePath, size: 0, entries: [] };
            }
            StorageCache.setBrowse(result.path, result);
            // A run that ended just as another folder was asked for lists the folder before it.
            if (root._barePath(result.path) === root._barePath(root.browsePath))
                root.browseResult = result;
        }
    }

    component ListFinder: Process {
        id: finder
        required property string mode
        signal entriesLoaded(var entries)
        command: [...root.lowPriority, "python3", "-I", root.script, finder.mode]
        stdout: StdioCollector {
            id: finderOutput
        }
        onExited: (exitCode, exitStatus) => {
            // A run stopped for a newer one keeps the list it had.
            if (exitStatus !== 0)
                return;
            try { finder.entriesLoaded(JSON.parse(finderOutput.text).entries || []); } catch (e) { finder.entriesLoaded([]); }
        }
    }

    ListFinder {
        id: largeFinder
        mode: "large"
        onEntriesLoaded: entries => {
            root.largeFiles = entries;
            StorageCache.setLargeFiles(entries);
        }
    }

    ListFinder {
        id: gamesFinder
        mode: "games"
        onEntriesLoaded: entries => {
            root.games = entries;
            StorageCache.setGames(entries);
        }
    }

    Process {
        id: cleaner
        stderr: StdioCollector {
            id: cleanerErrors
        }
        onExited: exitCode => {
            const id = root.cleaningId;
            if (exitCode !== 0) {
                root.cleanError = HelperUtils.failureMessage(exitCode, HelperUtils.helperReason(cleanerErrors.text, "storage"));
            } else {
                // Freed at once, while the rescan replays the saved scan and its old size.
                delete scanner.pendingCleanups[id];
                root.cleanedIds = root.cleanedIds.concat([id]);
                root.cleanups = Object.assign({}, root.cleanups, { [id]: Object.assign({}, root.cleanups[id], { size: 0, items: [] }) });
                StorageCache.setCleanedIds(root.cleanedIds);
                StorageCache.setCleanups(root.cleanups);
            }
            root.cleaningId = "";
            StorageCache.invalidate();
            root.rescan();
            if (root._barePath(root.browsePath) !== root._barePath(root.homePath))
                root.browse(root.browsePath, true);
        }
    }

    Process {
        id: trasher
        stderr: StdioCollector {
            id: trasherErrors
        }
        onExited: exitCode => {
            const error = exitCode === 0 ? ""
                : HelperUtils.helperReason(trasherErrors.text, "gio") || Translation.tr("The change could not be applied.");
            // Set after the refresh, since browsing clears it.
            root.refreshAll();
            root.entryError = error;
        }
    }

    component DiskHeadline: RowLayout {
        id: headline
        property real free
        property real used
        property real total
        property string mount
        Layout.fillWidth: true
        spacing: 8
        StyledText {
            text: Translation.tr("%1 free").arg(root.formatSize(headline.free))
            font.pixelSize: Appearance.font.pixelSize.title
            color: Appearance.colors.colOnLayer1
        }
        DiskUsageLabel {
            text: Translation.tr("%1 of %2 used on %3").arg(root.formatSize(headline.used))
                .arg(root.formatSize(headline.total)).arg(headline.mount)
        }
    }

    component ShareLine: ColumnLayout {
        id: share
        required property string name
        property int nameElide: Text.ElideRight
        property string caption: ""
        required property real size
        required property real largest
        Layout.fillWidth: true
        spacing: 4
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            StyledText {
                Layout.fillWidth: true
                text: share.name
                elide: share.nameElide
                color: Appearance.colors.colOnLayer1
            }
            StyledText {
                visible: share.caption.length > 0
                text: share.caption
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colSubtext
            }
            StyledText {
                text: root.formatSize(share.size)
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colSubtext
            }
        }
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 4
            radius: 2
            color: Appearance.surfaces.row
            Rectangle {
                width: parent.width * Math.min(1, share.size / Math.max(1, share.largest))
                height: parent.height
                radius: 2
                color: Appearance.colors.colPrimary
            }
        }
    }

    component DiskUsageLabel: StyledText {
        id: label
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.alignment: Qt.AlignBottom
        horizontalAlignment: Text.AlignRight
        textFormat: Text.PlainText
        elide: Text.ElideMiddle
        font.pixelSize: Appearance.font.pixelSize.small
        color: Appearance.colors.colSubtext

        HoverHandler { id: hover }
        StyledToolTip {
            text: label.text
            extraVisibleCondition: label.truncated && hover.hovered
        }
    }

    component RowIconButton: RippleButton {
        id: iconButton
        property string iconName
        property string tip
        buttonRadius: Appearance.rounding.full
        implicitWidth: 34
        implicitHeight: 34
        contentItem: MaterialSymbol {
            anchors.centerIn: parent
            horizontalAlignment: Text.AlignHCenter
            text: iconButton.iconName
            iconSize: Appearance.font.pixelSize.large
            color: Appearance.colors.colSubtext
        }
        StyledToolTip {
            text: iconButton.tip
        }
    }

    // A warning and the two ways out, shown in a row once its action is pressed.
    component ConfirmStrip: ColumnLayout {
        id: strip
        property string warning
        property string action
        property string list: ""
        signal confirmed
        signal canceled
        Layout.fillWidth: true
        Layout.leftMargin: 14
        Layout.rightMargin: 14
        Layout.bottomMargin: 10
        spacing: 8

        StyledText {
            Layout.fillWidth: true
            text: strip.warning
            wrapMode: Text.Wrap
            font.pixelSize: Appearance.font.pixelSize.small
            color: Appearance.colors.colOnLayer1
        }
        Caption {
            wrapMode: Text.Wrap
            visible: strip.list.length > 0
            text: strip.list
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Item { Layout.fillWidth: true }
            RippleButton {
                implicitWidth: 90
                implicitHeight: 32
                buttonRadius: Appearance.rounding.full
                onClicked: strip.canceled()
                contentItem: StyledText {
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    text: Translation.tr("Cancel")
                    color: Appearance.colors.colOnLayer1
                }
            }
            RippleButton {
                implicitWidth: Math.max(90, confirmLabel.implicitWidth + 28)
                implicitHeight: 32
                buttonRadius: Appearance.rounding.full
                colBackground: Appearance.colors.colError
                colBackgroundHover: Appearance.colors.colErrorHover
                colRipple: Appearance.colors.colErrorActive
                onClicked: strip.confirmed()
                contentItem: StyledText {
                    id: confirmLabel
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    text: strip.action
                    color: Appearance.colors.colOnError
                }
            }
        }
    }

    // A file or folder with its size, and a bar of its share of the biggest one listed.
    component EntryRow: Rectangle {
        id: entryRow
        required property var entry
        required property real largest
        // With the list in the key, a file shown in both lists opens one strip.
        required property string listName
        readonly property string confirmKey: `${entryRow.listName}:${entryRow.entry.path}`
        readonly property bool confirming: root.confirmingEntry === entryRow.confirmKey

        Layout.fillWidth: true
        implicitHeight: entryColumn.implicitHeight
        radius: Appearance.rounding.small
        color: entryMouse.containsMouse && !confirming ? Appearance.colors.colLayer1Hover : Appearance.colors.colLayer1

        MouseArea {
            id: entryMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (entryRow.entry.folder)
                    root.browse(entryRow.entry.path);
                else
                    Qt.openUrlExternally(FileUtils.fileUrl(entryRow.entry.path));
            }
        }

        ColumnLayout {
            id: entryColumn
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 0

            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 52
                Layout.leftMargin: 14
                Layout.rightMargin: 6
                spacing: 12

                MaterialSymbol {
                    text: entryRow.entry.folder ? "folder" : "draft"
                    iconSize: Appearance.font.pixelSize.hugeass
                    color: Appearance.colors.colOnLayer1
                }

                ShareLine {
                    name: entryRow.entry.name
                    nameElide: Text.ElideMiddle
                    size: entryRow.entry.size
                    largest: entryRow.largest
                }

                RowIconButton {
                    iconName: "folder_open"
                    tip: Translation.tr("Show in Files")
                    onClicked: Qt.openUrlExternally(FileUtils.fileUrl(entryRow.entry.folder ? entryRow.entry.path : FileUtils.parentDirectory(entryRow.entry.path)))
                }
                RowIconButton {
                    iconName: "delete"
                    enabled: !entryRow.entry.protected
                    tip: Translation.tr("Move to Trash")
                    onClicked: root.confirmingEntry = entryRow.confirmKey
                }
            }

            Loader {
                Layout.fillWidth: true
                active: entryRow.confirming
                visible: active
                sourceComponent: ConfirmStrip {
                    warning: Translation.tr("Move %1 to the Trash? Its space comes back once the Trash is emptied.").arg(entryRow.entry.name)
                    action: Translation.tr("Move to Trash")
                    onCanceled: root.confirmingEntry = ""
                    onConfirmed: {
                        root.confirmingEntry = "";
                        root.moveToTrash(entryRow.entry.path);
                    }
                }
            }
        }
    }

    // A game is removed through its launcher, so the row offers no Trash.
    component GameRow: Rectangle {
        id: gameRow
        required property var game
        required property real largest
        // Reading the list first makes this update once the desktop entries finish loading.
        readonly property var launcherEntry: {
            DesktopEntries.applications.values;
            return (gameRow.game.apps ?? []).map(id => DesktopEntries.byId(id)).find(entry => !!entry) ?? null;
        }

        Layout.fillWidth: true
        implicitHeight: 52
        radius: Appearance.rounding.small
        color: Appearance.colors.colLayer1

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 14
            anchors.rightMargin: 6
            spacing: 12

            Item {
                implicitWidth: Appearance.font.pixelSize.hugeass
                implicitHeight: Appearance.font.pixelSize.hugeass
                IconImage {
                    id: gameIcon
                    anchors.fill: parent
                    source: gameRow.game.icon ? Quickshell.iconPath(gameRow.game.icon, true) : ""
                    visible: source != ""
                }
                MaterialSymbol {
                    anchors.centerIn: parent
                    visible: !gameIcon.visible
                    text: "sports_esports"
                    iconSize: Appearance.font.pixelSize.hugeass
                    color: Appearance.colors.colOnLayer1
                }
            }

            ShareLine {
                name: gameRow.game.name
                caption: gameRow.game.launcher || Translation.tr("Not in a launcher")
                size: gameRow.game.size
                largest: gameRow.largest
            }

            RowIconButton {
                iconName: "folder_open"
                tip: Translation.tr("Show in Files")
                onClicked: Qt.openUrlExternally(FileUtils.fileUrl(gameRow.game.path))
            }
            RowIconButton {
                iconName: "open_in_new"
                enabled: !!gameRow.launcherEntry
                tip: !gameRow.game.launcher ? Translation.tr("No launcher lists this game.")
                    : !enabled ? Translation.tr("%1 isn't installed").arg(gameRow.game.launcher)
                    : gameRow.game.url ? Translation.tr("Open in %1").arg(gameRow.game.launcher)
                    : Translation.tr("Open %1").arg(gameRow.game.launcher)
                onClicked: {
                    if (gameRow.game.url)
                        Qt.openUrlExternally(gameRow.game.url);
                    else
                        gameRow.launcherEntry.execute();
                }
            }
        }
    }

    ContentSection {
        icon: "hard_drive"
        title: Translation.tr("Disks")

        headerExtra: [
            RowIconButton {
                iconName: "refresh"
                tip: Translation.tr("Measure again")
                onClicked: root.refreshAll()
            }
        ]

        NoticeBox {
            Layout.fillWidth: true
            visible: root.disks.some(disk => disk.free / disk.total < root.lowSpaceShare)
            materialIcon: "warning"
            text: Translation.tr("A disk is almost full. Updates can fail and apps can misbehave when it runs out, so free up some space below.")
        }

        Repeater {
            model: root.disks
            ColumnLayout {
                id: diskCard
                required property var modelData
                readonly property var parts: root.partsOf(modelData)
                readonly property var segments: parts.length > 0 ? parts
                    : [{ size: modelData.used, color: Appearance.colors.colPrimary }]
                // Measured sizes are before compression, so they can add up past what is used.
                readonly property real segmentTotal: Math.max(segments.reduce((sum, part) => sum + part.size, 0), modelData.used)
                Layout.fillWidth: true
                Layout.bottomMargin: 8
                spacing: 8

                DiskHeadline {
                    free: diskCard.modelData.free
                    used: diskCard.modelData.used
                    total: diskCard.modelData.total
                    mount: diskCard.modelData.mount
                }

                // The whole disk, with what is free left as the track.
                Item {
                    id: diskBar
                    Layout.fillWidth: true
                    implicitHeight: 22
                    Rectangle {
                        anchors.fill: parent
                        radius: 8
                        color: Appearance.surfaces.row
                    }
                    Row {
                        anchors.fill: parent
                        spacing: 2
                        Repeater {
                            model: diskCard.segments
                            Rectangle {
                                required property var modelData
                                required property int index
                                readonly property bool first: index === 0
                                readonly property bool last: index === diskCard.segments.length - 1
                                readonly property real share: modelData.size / diskCard.segmentTotal
                                    * diskCard.modelData.used / diskCard.modelData.total
                                width: Math.max(0, diskBar.width * share - 2)
                                visible: width > 1
                                height: diskBar.height
                                topLeftRadius: first ? 8 : 2
                                bottomLeftRadius: first ? 8 : 2
                                topRightRadius: last ? 8 : 2
                                bottomRightRadius: last ? 8 : 2
                                color: modelData.color
                            }
                        }
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    visible: diskCard.parts.length > 0
                    columns: 2
                    columnSpacing: 12
                    rowSpacing: 2
                    Repeater {
                        model: diskCard.parts
                        RippleButton {
                            id: legendRow
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            implicitHeight: 32
                            buttonRadius: Appearance.rounding.small
                            colBackground: "transparent"
                            onClicked: {
                                if (modelData.path.length === 0)
                                    return;
                                root.browse(modelData.path);
                                root.scrollToSection("browse");
                            }
                            contentItem: RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 8
                                Rectangle {
                                    implicitWidth: 10
                                    implicitHeight: 10
                                    radius: 3
                                    color: legendRow.modelData.color
                                }
                                StyledText {
                                    Layout.fillWidth: true
                                    text: legendRow.modelData.name
                                    elide: Text.ElideRight
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: Appearance.colors.colOnLayer1
                                }
                                StyledText {
                                    text: root.formatSize(legendRow.modelData.size)
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: Appearance.colors.colSubtext
                                }
                            }
                            StyledToolTip {
                                extraVisibleCondition: legendRow.modelData.key === "system"
                                text: Translation.tr("Includes recovery snapshots, which can't be measured quickly. Manage them from Recovery.")
                            }
                        }
                    }
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            visible: scanner.running
            spacing: 4
            StyledIndeterminateProgressBar {
                Layout.fillWidth: true
            }
            StyledText {
                text: Object.keys(root.usage).length > 0 ? Translation.tr("Updating these numbers. Your disk is measured in the background.")
                    : Translation.tr("Measuring your disk. This can take a minute the first time.")
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colSubtext
            }
        }
    }

    ContentSection {
        icon: "cleaning_services"
        title: Translation.tr("Free up space")

        titleExtra: [
            StyledText {
                visible: root.cleanupTotal > 0
                text: Translation.tr("Up to %1").arg(root.formatSize(root.cleanupTotal))
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colSubtext
            }
        ]

        StyledText {
            Layout.fillWidth: true
            visible: !scanner.running && root.shownCleanups.length === 0
            text: Translation.tr("Nothing to clean up right now.")
            color: Appearance.colors.colSubtext
        }

        ErrorCaption {
            wrapMode: Text.Wrap
            text: root.cleanError
        }

        Repeater {
            model: root.shownCleanups
            Rectangle {
                id: cleanRow
                required property var modelData
                readonly property string searchLabel: modelData.name
                readonly property var found: root.cleanups[modelData.id]
                readonly property bool cleaning: root.cleaningId === modelData.id
                readonly property bool confirming: root.confirmingCleanup === modelData.id
                Layout.fillWidth: true
                implicitHeight: cleanColumn.implicitHeight
                radius: Appearance.rounding.small
                color: Appearance.colors.colLayer1

                ColumnLayout {
                    id: cleanColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    spacing: 0

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 60
                        Layout.leftMargin: 14
                        Layout.rightMargin: 10
                        spacing: 12

                        MaterialSymbol {
                            text: cleanRow.modelData.icon
                            iconSize: Appearance.font.pixelSize.hugeass
                            color: Appearance.colors.colOnLayer1
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            RowLayout {
                                spacing: 4
                                StyledText {
                                    text: cleanRow.modelData.name
                                    font.weight: Font.Medium
                                    color: Appearance.colors.colOnLayer1
                                }
                                MaterialSymbol {
                                    visible: cleanRow.modelData.admin ?? false
                                    text: "lock"
                                    iconSize: Appearance.font.pixelSize.normal
                                    color: Appearance.colors.colSubtext
                                }
                            }
                            Caption {
                                wrapMode: Text.Wrap
                                text: cleanRow.modelData.detail
                            }
                        }

                        StyledText {
                            text: cleanRow.found.size > 0 ? root.formatSize(cleanRow.found.size)
                                : cleanRow.found.items.length === 1 ? Translation.tr("1 item")
                                : Translation.tr("%1 items").arg(cleanRow.found.items.length)
                            font.pixelSize: Appearance.font.pixelSize.small
                            color: Appearance.colors.colOnLayer1
                        }

                        RippleButton {
                            implicitWidth: Math.max(72, actionLabel.implicitWidth + 24)
                            implicitHeight: Math.max(32, actionLabel.implicitHeight + 12)
                            buttonRadius: Appearance.rounding.full
                            enabled: root.cleaningId.length === 0 && !cleanRow.confirming
                            colBackground: Appearance.colors.colSecondaryContainer
                            colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                            colRipple: Appearance.colors.colSecondaryContainerActive
                            onClicked: root.confirmingCleanup = cleanRow.modelData.id
                            contentItem: StyledText {
                                id: actionLabel
                                anchors.centerIn: parent
                                horizontalAlignment: Text.AlignHCenter
                                text: cleanRow.cleaning ? Translation.tr("Working") : cleanRow.modelData.action
                                color: Appearance.colors.colOnSecondaryContainer
                            }
                        }
                    }

                    Loader {
                        Layout.fillWidth: true
                        active: cleanRow.confirming
                        visible: active
                        sourceComponent: ConfirmStrip {
                            warning: cleanRow.modelData.warning
                            action: cleanRow.modelData.action
                            list: cleanRow.found.items.join(", ")
                            onCanceled: root.confirmingCleanup = ""
                            onConfirmed: {
                                root.confirmingCleanup = "";
                                root.clean(cleanRow.modelData.id);
                            }
                        }
                    }
                }
            }
        }

        ConfigSwitch {
            buttonIcon: "notifications"
            text: Translation.tr("Remind me when space can be freed")
            checked: Config.options.storage.reminder
            onCheckedChanged: Config.options.storage.reminder = checked
        }
    }

    ContentSection {
        objectName: "browse"
        icon: "folder_managed"
        title: Translation.tr("Browse Home")

        RowLayout {
            Layout.fillWidth: true
            spacing: 4
            RowIconButton {
                iconName: "arrow_upward"
                tip: Translation.tr("Go up to parent folder")
                enabled: root.browsePath !== root.homePath
                onClicked: root.browse(FileUtils.parentDirectory(root.browsePath))
            }
            StyledText {
                Layout.fillWidth: true
                text: root.browsePath.replace(root.homePath, "~")
                elide: Text.ElideMiddle
                color: Appearance.colors.colOnLayer1
            }
            StyledText {
                visible: !!root.browseResult
                text: root.formatSize(root.browseResult?.size ?? 0)
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colSubtext
            }
        }

        StyledIndeterminateProgressBar {
            Layout.fillWidth: true
            visible: !root.browseResult
        }

        ErrorCaption {
            wrapMode: Text.Wrap
            text: root.entryError
        }

        StyledText {
            Layout.fillWidth: true
            visible: !!root.browseResult && root.browseResult.entries.length === 0
            text: Translation.tr("This folder is empty.")
            color: Appearance.colors.colSubtext
        }

        Repeater {
            model: (root.browseResult?.entries ?? []).slice(0, root.shownEntries)
            EntryRow {
                required property var modelData
                entry: modelData
                listName: "browse"
                largest: root.browseResult?.entries[0]?.size ?? 1
            }
        }

        Caption {
            wrapMode: Text.Wrap
            visible: (root.browseResult?.entries.length ?? 0) > root.shownEntries
            text: Translation.tr("Showing the largest %1.").arg(root.shownEntries)
        }
    }

    Loader {
        Layout.fillWidth: true
        active: root.largeFiles.length > 0
        visible: active
        sourceComponent: ContentSection {
            icon: "description"
            title: Translation.tr("Largest files")

            Caption {
                wrapMode: Text.Wrap
                text: Translation.tr("The biggest files in Home, leaving out games and the hidden folders apps keep their data in.")
            }

            Repeater {
                model: root.largeFiles
                EntryRow {
                    required property var modelData
                    entry: modelData
                    listName: "large"
                    largest: root.largeFiles[0]?.size ?? 1
                }
            }
        }
    }

    Loader {
        Layout.fillWidth: true
        active: root.games.length > 0
        visible: active
        sourceComponent: ContentSection {
            icon: "sports_esports"
            title: Translation.tr("Games")

            Caption {
                wrapMode: Text.Wrap
                text: Translation.tr("Sizes include each game's Proton or Wine prefix, plus Steam's shader cache and Workshop items. Uninstall games from their launcher so it knows they're gone.")
            }

            Repeater {
                model: root.games
                GameRow {
                    required property var modelData
                    game: modelData
                    largest: root.games[0]?.size ?? 1
                }
            }
        }
    }

    Loader {
        objectName: "efiBootSection"
        Layout.fillWidth: true
        active: root.efi !== null
        visible: active
        sourceComponent: ContentSection {
            id: efiSection
            icon: "developer_board"
            title: Translation.tr("EFI Boot Partition")

            StyledText {
                Layout.fillWidth: true
                text: Translation.tr("Holds bootloader binaries, Unified Kernel Images (UKIs), and system recovery files.")
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colSubtext
                wrapMode: Text.WordWrap
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.bottomMargin: 8
                spacing: 8

                DiskHeadline {
                    free: root.efi?.free ?? 0
                    used: root.efi?.used ?? 0
                    total: root.efi?.part_bytes ?? 0
                    mount: root.efi?.mount ?? "/boot/efi"
                }

                Item {
                    id: efiBar
                    Layout.fillWidth: true
                    implicitHeight: 22

                    Rectangle {
                        anchors.fill: parent
                        radius: 8
                        color: Appearance.surfaces.row
                    }

                    Rectangle {
                        readonly property real usedRatio: root.efi?.total > 0 ? root.efi.used / root.efi.total : 0
                        width: Math.max(14, efiBar.width * usedRatio)
                        height: parent.height
                        radius: 8
                        color: root.efiLow ? Appearance.colors.colWarning : Appearance.colors.colPrimary
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    StyledText {
                        Layout.alignment: Qt.AlignVCenter
                        text: `${root.efi?.device ?? ""} • FAT32 (ESP)`
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colSubtext
                    }

                    Item { Layout.fillWidth: true }

                    RippleButtonWithIcon {
                        visible: root.efi?.planner_available !== false
                        Layout.alignment: Qt.AlignVCenter
                        materialIcon: "aspect_ratio"
                        mainText: Translation.tr("Expand size...")
                        onClicked: {
                            if (efiResizeDialogLoader.item)
                                efiResizeDialogLoader.item.open();
                            else
                                efiResizeDialogLoader.active = true;
                        }
                    }
                }

                NoticeBox {
                    Layout.fillWidth: true
                    visible: root.efiLow
                    materialIcon: "warning"
                    text: Translation.tr("Low space on EFI partition. Kernel updates and Unified Kernel Images (UKIs) may fail if this runs out.")
                }
            }
        }
    }

    Loader {
        id: efiResizeDialogLoader
        active: false
        onLoaded: item.open()
        sourceComponent: EfiResizeDialog {
            targetArea: root
            efiData: root.efi
            onResizeCompleted: {
                StorageCache.invalidate();
                root.rescan();
            }
            onClosed: Qt.callLater(() => {
                if (efiResizeDialogLoader.item && !efiResizeDialogLoader.item.opened)
                    efiResizeDialogLoader.active = false;
            })
        }
    }
}
