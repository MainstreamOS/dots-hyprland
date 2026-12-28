//@ pragma UseQApplication
//@ pragma Env QS_NO_RELOAD_POPUP=1
//@ pragma Env QT_QUICK_CONTROLS_STYLE=Basic
//@ pragma Env QT_SCALE_FACTOR=1

// Feature-walkthrough tutorial. Launches as its own window via
//   qs -p $HOME/.config/quickshell/ii/welcome-tutorial.qml
// and walks the user through a few of the more discoverable features
// in card-by-card "next next next" form.
//
// To add a card later: drop a new component in the `cards` model below
// and bump `cardCount`. The card itself just needs a title, body, and a
// visual on the right; share the Card scaffold component for layout.

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import QtQuick.Shapes
import QtQuick.Effects
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import qs.services.core
import qs.modules.common
import qs.modules.common.models
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services.settings

ApplicationWindow {
    id: root
    visible: true
    // Fixed 1100×680: minimum and maximum match, so the window is
    // non-resizable. Hyprland reads the size hints and floats it.
    // The extra horizontal room (was 980) lets the first-run setup
    // page render the two Window Layout cards (layout picker + Title
    // Bars) side-by-side at the same width they have in Settings →
    // Layouts, rather than the squished half-width version they had
    // when the window matched the tutorial's other cards.
    width: 1100
    height: 680
    minimumWidth: 1100
    minimumHeight: 680
    maximumWidth: 1100
    maximumHeight: 680
    color: Appearance.m3colors.m3background
    title: Translation.tr("Welcome to Mainstream")

    property int currentCard: 0
    readonly property int cardCount: 14   // bump as you add more cards
    // The window's own title doubles as each page's heading, so a page that
    // names itself does not spend a line of its own saying so.
    readonly property string cardTitle: {
        switch (root.currentCard) {
        case 0: return Translation.tr("Welcome! Let's start with the basics");
        case 1: return Translation.tr("Pick your bar");
        case 2: return Translation.tr("Pick your desktop's style");
        case 3: return Translation.tr("Pick how your windows look");
        case root.installCardIndex: return Translation.tr("Get set up for what you do");
        case root.cardCount - 1: return Translation.tr("One last thing");
        }
        // The tour pages carry their own headline in the card, so the window
        // only needs to say which part of the welcome this is.
        return Translation.tr("Getting around");
    }

    // The footer shows the walkthrough as three parts, since the full list of
    // steps reads as a long way to go to someone new. The ranges come from the
    // apps page and the page count, so a tour page added later lands in Tour.
    readonly property var sections: [
        { label: Translation.tr("Setup"),  first: 0, count: root.installCardIndex + 1 },
        { label: Translation.tr("Tour"),   first: root.installCardIndex + 1, count: root.cardCount - root.installCardIndex - 2 },
        { label: Translation.tr("Finish"), first: root.cardCount - 1, count: 1 }
    ]
    readonly property int currentSection: currentCard <= installCardIndex ? 0 : (currentCard < cardCount - 1 ? 1 : 2)
    // Pages seen rather than the page shown, so a part jumped over still looks
    // unfinished and going back never empties one.
    property var visitedCards: [true]
    // The tour of the bar and the page on dragging a file over it, left out with the Dynamic Island.
    readonly property var skippedCards: Appearance.sizes.barIsIsland ? [5, 9] : []
    function sectionFill(section) {
        var seen = 0, shown = 0;
        for (var i = section.first; i < section.first + section.count; i++) {
            if (skippedCards.includes(i)) continue;
            shown++;
            if (visitedCards[i]) seen++;
        }
        return seen / shown;
    }
    // Every way of turning the page goes through here, so moving past the
    // apps page starts what was ticked there whether it was Next or a jump.
    function goToCard(index, step = 1) {
        while (skippedCards.includes(index)) index += step;
        if (index === currentCard || index < 0 || index >= cardCount) return;
        if (currentCard <= installCardIndex && index > installCardIndex) runInstalls();
        currentCard = index;
    }

    // Install page (card 2): which apps the user ticked to install in the background.
    readonly property int installCardIndex: 4
    property var installSelections: ({ "gaming": false, "gamescope": false, "resolve": false, "resolve-studio": false, "obs": false,
                                        "gimp": false, "krita": false, "libreoffice": false, "onlyoffice": false, "sunshine": false, "moonlight": false, "blender": false, "vr": false })
    function toggleInstall(key) {
        if (installLocked(key)) return;
        var s = Object.assign({}, installSelections); s[key] = !s[key];
        if (s[key] && (key === "resolve" || key === "resolve-studio"))
            s[key === "resolve" ? "resolve-studio" : "resolve"] = false;
        if (s[key] && (key === "gaming" || key === "gamescope"))
            s[key === "gaming" ? "gamescope" : "gaming"] = false;
        installSelections = s;
        // Whatever ends up unticked, by hand or by picking its partner,
        // forgets that it was sent, so ticking it again retries it after a
        // dismissed password prompt.
        var l = Object.assign({}, launchedInstalls), forgot = false;
        for (var k in l) if (!s[k]) { delete l[k]; forgot = true; }
        if (forgot) launchedInstalls = l;
    }

    // Which install row, if any, the installed Resolve package occupies. Prefix
    // matching so a beta claims its row without implying a version comparison —
    // the check deliberately refuses to compare betas against stable.
    function resolveRowFor(key) {
        const pkg = Updates.resolvePackage;
        if (pkg.length === 0) return false;
        return key === "resolve-studio"
            ? pkg.indexOf("davinci-resolve-studio") === 0
            : pkg.indexOf("davinci-resolve-studio") !== 0;
    }
    // Resolve aside, what each row's install puts in place (see mainstream-welcome-install),
    // or the Flatpak copy the ISO and ./setup may use; any one full set counts.
    readonly property var installedWhen: ({
        // Steam's own dependencies bring the Vulkan drivers and loaders.
        "gaming": [["steam", "mangohud", "lib32-mangohud", "lib32-gamemode", "lib32-mesa"]],
        "gamescope": [["steam", "mainstream-gaming"]],
        "sunshine": [["sunshine"]],
        "moonlight": [["moonlight-qt"], ["com.moonlight_stream.Moonlight"]],
        "vr": [["wivrn-server", "wivrn-dashboard", "xrizer", "lib32-xrizer", "xr-hardware", "wayvr", "openxr", "openvr"]],
        "obs": [["mainstream-obs"]],
        "blender": [["blender"], ["org.blender.Blender"]],
        "gimp": [["gimp"], ["org.gimp.GIMP"]],
        "krita": [["krita"], ["org.kde.krita"]],
        "libreoffice": [["libreoffice-fresh"], ["libreoffice-still"], ["org.libreoffice.LibreOffice"]],
        "onlyoffice": [["org.onlyoffice.desktopeditors"]]
    })
    // Null until the probe answers, so no row reads as installed before it is known.
    property var installedNames: null
    function appInstalled(key) {
        const sets = installedWhen[key];
        if (!installedNames || !sets) return false;
        return sets.some(names => names.every(n => installedNames[n] === true));
    }
    // Read again on arriving at the apps page, so an install that finished in
    // the background shows.
    Process {
        id: installedProbe
        running: true
        // pacman -T prints the names nothing installed provides, so gimp-git counts as
        // gimp and Flatpak IDs drop out; a missing pacman also exits 127, hence the check.
        command: {
            const names = [];
            for (const key in root.installedWhen)
                for (const set of root.installedWhen[key]) names.push(...set);
            return ["sh", "-c",
                "if command -v pacman >/dev/null; then missing=$(pacman -T \"$@\" 2>/dev/null);"
                + " case $? in 0|127) printf '%s\\n' \"$@\" | grep -vxF -e \"$missing\";; esac; fi;"
                + " flatpak list --app --columns=application 2>/dev/null",
                "sh"].concat(names);
        }
        stdout: StdioCollector {
            onStreamFinished: {
                const found = {};
                for (const line of this.text.split("\n"))
                    if (line.trim().length > 0) found[line.trim()] = true;
                root.installedNames = found;
            }
        }
    }
    function installLocked(key) {
        if (key !== "resolve" && key !== "resolve-studio") return appInstalled(key);
        return resolveRowFor(key) && !Updates.resolveUpdateAvailable;
    }
    function installStatus(key) {
        if (key !== "resolve" && key !== "resolve-studio")
            return appInstalled(key) ? Translation.tr("Installed") : "";
        if (!resolveRowFor(key)) return "";
        if (Updates.resolveUpdateAvailable && Updates.resolveLatest.length > 0)
            return Translation.tr("Update to %1").arg(Updates.resolveLatest);
        return Translation.tr("Installed");
    }
    // What has already gone to the installer, so moving past the apps page
    // again does not ask for the password twice for the same apps.
    property var launchedInstalls: ({})
    function pendingInstalls() {
        var opts = [];
        for (var k in installSelections)
            if (installSelections[k] && !installLocked(k) && !launchedInstalls[k]) opts.push(k);
        return opts;
    }
    function runInstalls() {
        var opts = pendingInstalls();
        if (opts.length === 0) return;
        var launched = Object.assign({}, launchedInstalls);
        for (var i = 0; i < opts.length; i++) launched[opts[i]] = true;
        launchedInstalls = launched;
        // The installer runs on after this window closes and is not safe to run
        // twice at once: two runs fight over the package database, and one
        // finishing removes the sudo grant the other's Resolve build still
        // needs. A later batch waits its turn behind the lock instead.
        Quickshell.execDetached(["sh", "-c",
            "flock \"${XDG_RUNTIME_DIR:-/tmp}/mainstream-welcome-install.lock\" pkexec /usr/bin/mainstream-welcome-install \"$@\"; :",
            "sh"].concat(opts));
    }

    // Shared asset dir for the cards' screenshots/icons.
    readonly property string imageDir: Quickshell.env("HOME") + "/.config/quickshell/ii/welcome-tutorial-images"

    // Scrolling-overview layout (plugin:scrolloverview:layout). Not a Config
    // option: it goes live through hl.config and is saved as a file under
    // hypr/custom/, the same file Settings writes and plugins.lua applies on
    // every reload.
    property string scrollOverviewLayout: "vertical" // "vertical" | "horizontal"
    function setScrollOverviewLayout(value) {
        if (value === root.scrollOverviewLayout) return;
        root.scrollOverviewLayout = value;
        // The plugin re-reads getLayout() on the next overview open.
        Quickshell.execDetached(["hyprctl", "eval",
            `hl.config({ plugin = { ["scrolloverview.layout"] = "${value}" } })`]);
        Quickshell.execDetached(["python3", "-c",
            "import sys\nopen(sys.argv[2], 'w').write(sys.argv[1] + '\\n')\n",
            value, Quickshell.env("HOME") + "/.config/hypr/custom/scrolloverview.layout"]);
    }
    // Starts from what is saved, as Settings does: shown as Vertical over a
    // saved Horizontal, picking Vertical would look like no change and write
    // nothing.
    Process {
        running: true
        command: ["cat", Quickshell.env("HOME") + "/.config/hypr/custom/scrolloverview.layout"]
        stdout: StdioCollector {
            onStreamFinished: {
                const saved = this.text.trim();
                if (saved === "vertical" || saved === "horizontal")
                    root.scrollOverviewLayout = saved;
            }
        }
    }

    // Shared mockup geometry — the feature cards render the same
    // 600x380 canvas and 560-wide bar, so these live here as one
    // source of truth. Constants that genuinely differ between cards
    // (barH, dock sizing) stay local to each card.
    readonly property int mockW: 600
    readonly property int mockH: 380
    readonly property int barW: 560
    readonly property int barSlotW: 12
    readonly property int barSlotH: 16
    readonly property int barSlotR: 2
    readonly property int barIconSize: 10
    readonly property int barIndicatorInset: 0

    // Shared 36-app drawer dataset and Dwindle-ish tile templates,
    // used by the mockup cards that render a drawer / tiled windows.
    readonly property var drawerApps: [
        "firefox", "google-chrome", "visual-studio-code", "spotify", "telegram",
        "vlc", "gimp", "blender", "krita", "obs",
        "thunderbird", "libreoffice-startcenter", "audacity", "godot",
        "inkscape", "brave-browser", "slack", "signal-desktop",
        "element-desktop", "zoom", "kdenlive", "transmission", "qbittorrent",
        "steam", "lutris", "heroic", "mpv",
        "handbrake", "openshot", "scribus", "ksnip", "virt-manager",
        "postman", "dbeaver", "joplin"
    ]
    function tileLayout(count) {
        switch (count) {
        case 0: return []
        case 1: return [{x:0,    y:0,   w:1,    h:1   }]
        case 2: return [{x:0,    y:0,   w:0.5,  h:1   },
                        {x:0.5,  y:0,   w:0.5,  h:1   }]
        case 3: return [{x:0,    y:0,   w:0.55, h:1   },
                        {x:0.55, y:0,   w:0.45, h:0.5 },
                        {x:0.55, y:0.5, w:0.45, h:0.5 }]
        case 4: return [{x:0,    y:0,   w:0.55, h:1   },
                        {x:0.55, y:0,   w:0.45, h:0.34},
                        {x:0.55, y:0.34,w:0.45, h:0.33},
                        {x:0.55, y:0.67,w:0.45, h:0.33}]
        default: return []
        }
    }

    // First-run state — mirrors welcome.qml so the "Show next startup"
    // switch toggles the same first_run.txt file the FirstRunExperience
    // service watches. Default OFF: the tutorial greets once on first
    // login and then stays skipped — the FirstRunExperience service
    // writes the marker before launching us, so leaving the switch alone
    // keeps it disabled. Toggling ON removes the marker so it shows
    // again at the next startup.
    property string firstRunFilePath: FileUtils.trimFileProtocol(`${Directories.state}/user/first_run.txt`)
    property string firstRunFileContent: "This file is just here to confirm you've been greeted :>"
    property bool showNextStartup: false

    // Closing hides the window straight away, and the process goes once a page
    // has finished what it started, such as a theme apply or a new wallpaper.
    onClosing: quitWhenIdle.request()
    QuitWhenIdle { id: quitWhenIdle }

    Component.onCompleted: {
        MaterialThemeLoader.reapplyTheme()
        Translation.scanLanguages()
        // The previews draw the bar, dock and Island, so their icons turn with the wallpaper as well.
        Appearance._judgeLauncherEnabled = true
        // No file work here: the marker is already written by the
        // FirstRunExperience service, so the tutorial is disabled by
        // default. Only an explicit toggle (below) changes that.

        // Resolve is a local pacman package, so the install button is also the
        // update button — but re-running it when nothing is newer used to mean
        // a silent ~50 GB rebuild. refreshResolve() shells out to
        // `install-davinci-resolve --check --json`, the same source of truth
        // the weekly notifier uses. Asynchronous and best-effort: until it
        // answers (or if it never does) every row reads as it did before.
        Updates.refreshResolve()
        layerBlurReader.running = true
    }

    // ── Frame ────────────────────────────────────────────────────────────
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 18
        spacing: 14

        // Titlebar — mirrors welcome.qml's titlebar so the tutorial
        // takes over the welcome window's role on first boot. Title
        // text and placement match welcome.qml; the Skip button is
        // replaced by a "Show next startup" StyledSwitch (default OFF)
        // that toggles the same first_run.txt marker the
        // FirstRunExperience service watches.
        Item {
            visible: Config.options?.windows.showTitlebar
            Layout.fillWidth: true
            implicitHeight: Math.max(welcomeText.implicitHeight, windowControlsRow.implicitHeight)

            StyledText {
                id: welcomeText
                anchors {
                    left: Config.options.windows.centerTitle ? undefined : parent.left
                    horizontalCenter: Config.options.windows.centerTitle ? parent.horizontalCenter : undefined
                    verticalCenter: parent.verticalCenter
                    leftMargin: 12
                }
                color: Appearance.colors.colOnLayer0
                text: root.cardTitle
                font {
                    family: Appearance.font.family.title
                    pixelSize: Appearance.font.pixelSize.title
                    variableAxes: Appearance.font.variableAxes.title
                }
            }

            RowLayout { // Window controls row
                id: windowControlsRow
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                StyledText {
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    text: Translation.tr("Show next startup")
                }
                StyledSwitch {
                    id: showNextStartupSwitch
                    checked: root.showNextStartup
                    scale: 0.6
                    Layout.alignment: Qt.AlignVCenter
                    onCheckedChanged: {
                        if (checked) {
                            Quickshell.execDetached(["rm", root.firstRunFilePath]);
                        } else {
                            Quickshell.execDetached(["bash", "-c", `echo '${StringUtils.shellSingleQuoteEscape(root.firstRunFileContent)}' > '${StringUtils.shellSingleQuoteEscape(root.firstRunFilePath)}'`]);
                        }
                    }
                }
                // Close button suppressed — use Super+Q (or the window
                // manager's own close gesture) to dismiss the window.
                RippleButton {
                    visible: false
                    buttonRadius: Appearance.rounding.full
                    implicitWidth: 35
                    implicitHeight: 35
                    onClicked: root.close()
                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        horizontalAlignment: Text.AlignHCenter
                        text: "close"
                        iconSize: 20
                    }

                    StyledToolTip {
                        text: Translation.tr("Tip: Close a window with Super+Q")
                    }
                }
            }
        }

        // Card stage
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            color: Appearance.m3colors.m3surfaceContainerLow
            radius: Appearance.rounding.normal

            StackLayout {
                anchors.fill: parent
                currentIndex: root.currentCard

                // Cards are built lazily — only the visited ones are
                // instantiated, so the welcome paints card 0 immediately
                // instead of constructing every card (with their timers and
                // animations) up front. Once shown, a card stays loaded so
                // navigating back to it is instant.
                LazyCard { sourceComponent: card0Comp }
                LazyCard { sourceComponent: cardBarChoiceComp }
                LazyCard { sourceComponent: cardStyleComp }
                LazyCard { sourceComponent: cardWindowsComp }
                LazyCard { sourceComponent: cardInstallComp }
                LazyCard { sourceComponent: card1Comp }
                LazyCard { sourceComponent: card2Comp }
                LazyCard { sourceComponent: card3Comp }
                LazyCard { sourceComponent: card4Comp }
                LazyCard { sourceComponent: card5Comp }
                LazyCard { sourceComponent: card6Comp }
                LazyCard { sourceComponent: cardDesktopMenuComp }
                LazyCard { sourceComponent: card7Comp }
                LazyCard { sourceComponent: card8Comp }
                // add more LazyCard { sourceComponent: cardNComp } here
            }

            Component { id: card0Comp; Card0Setup {} }
            Component { id: cardBarChoiceComp; CardBarChoice {} }
            Component { id: cardStyleComp; CardStyle {} }
            Component { id: cardWindowsComp; CardWindows {} }
            Component { id: cardInstallComp; Card1Install {} }
            Component { id: card1Comp; Card1BarTour {} }
            Component { id: card2Comp; Card2Workspaces {} }
            Component { id: card3Comp; Card3DockAndDrawer {} }
            Component { id: card4Comp; Card4MoveBetweenWorkspaces {} }
            Component { id: card5Comp; Card5FileDragViaBar {} }
            Component { id: card6Comp; Card6DockPreview {} }
            Component { id: cardDesktopMenuComp; CardDesktopMenu {} }
            Component { id: card7Comp; Card7AppShowcaseTabs {} }
            Component { id: card8Comp; Card8Contribute {} }
        }

        // Footer. Back and Next hold the two ends and the three parts sit in
        // the middle of the whole width, so they stay put when Next grows to
        // fit "Install / Next".
        Item {
            Layout.fillWidth: true
            implicitHeight: 38

            RippleButton {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                visible: root.currentCard > 0
                buttonRadius: Appearance.rounding.normal
                implicitWidth: 110
                implicitHeight: 38
                onClicked: root.goToCard(root.currentCard - 1, -1)
                contentItem: StyledText {
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: Translation.tr("Back")
                    color: Appearance.colors.colOnLayer0
                }
            }

            // Each part fills as its pages are seen, and any part other than
            // the open one takes you to its first page.
            Row {
                anchors.centerIn: parent
                spacing: 8

                Repeater {
                    model: root.sections
                    delegate: MouseArea {
                        id: sectionTab
                        required property var modelData
                        required property int index
                        readonly property bool current: index === root.currentSection
                        readonly property real fill: root.sectionFill(modelData)
                        readonly property bool finished: fill >= 1 && !current
                        width: 136
                        height: 38
                        enabled: !current
                        hoverEnabled: true
                        cursorShape: current ? Qt.ArrowCursor : Qt.PointingHandCursor
                        onClicked: root.goToCard(modelData.first)

                        Rectangle {
                            anchors.fill: parent
                            radius: Appearance.rounding.small
                            color: sectionTab.containsMouse ? Appearance.colors.colLayer1Hover : "transparent"
                            Behavior on color { ColorAnimation { duration: 150 } }
                        }

                        Column {
                            id: sectionColumn
                            anchors.centerIn: parent
                            width: parent.width - 16
                            spacing: 6

                            Row {
                                anchors.horizontalCenter: parent.horizontalCenter
                                spacing: 3
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: sectionTab.finished
                                    text: "check"
                                    iconSize: 14
                                    color: Appearance.m3colors.m3primary
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(implicitWidth, sectionColumn.width - (sectionTab.finished ? 17 : 0))
                                    elide: Text.ElideRight
                                    text: sectionTab.modelData.label
                                    font.pixelSize: Appearance.font.pixelSize.smallie
                                    font.variableAxes: sectionTab.current ? Appearance.font.variableAxes.title : Appearance.font.variableAxes.main
                                    color: sectionTab.current ? Appearance.m3colors.m3primary : Appearance.colors.colSubtext
                                }
                            }

                            Rectangle {
                                width: parent.width
                                height: 4
                                radius: 2
                                color: Appearance.m3colors.m3secondaryContainer
                                Rectangle {
                                    width: parent.width * sectionTab.fill
                                    height: parent.height
                                    radius: parent.radius
                                    color: Appearance.m3colors.m3primary
                                    Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                                }
                            }
                        }
                    }
                }
            }

            RippleButton {
                id: nextBtn
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                readonly property bool installMode: root.currentCard === root.installCardIndex && root.pendingInstalls().length > 0
                buttonRadius: Appearance.rounding.normal
                implicitWidth: installMode ? 152 : 110
                implicitHeight: 38
                colBackground: Appearance.m3colors.m3primary
                colBackgroundHover: Appearance.m3colors.m3primary
                onClicked: {
                    if (root.currentCard < root.cardCount - 1) root.goToCard(root.currentCard + 1)
                    else root.close()
                }
                contentItem: StyledText {
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: root.currentCard >= root.cardCount - 1
                        ? Translation.tr("Done")
                        : (nextBtn.installMode ? Translation.tr("Install / Next") : Translation.tr("Next"))
                    color: Appearance.m3colors.m3onPrimary
                }
            }
        }
    }


    // Whether the compositor frosts what sits behind the bar and the dock.
    // Read again on arriving at the pages that draw it, since the windows
    // page can turn blur off.
    property bool layerBlur: true
    Process {
        id: layerBlurReader
        command: root.decorationsCommand("read")
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const values = JSON.parse(text || "{}");
                    if (values.blur !== undefined) root.layerBlur = values.blur;
                } catch (e) {}
            }
        }
    }
    onCurrentCardChanged: {
        if (currentCard <= 2) {
            layerBlurReader.running = false;
            layerBlurReader.running = true;
        }
        if (currentCard === installCardIndex)
            installedProbe.running = true;
        if (!visitedCards[currentCard]) {
            var v = visitedCards.slice(); v[currentCard] = true; visitedCards = v;
        }
    }

    // ---- Style page ----
    // One pick sets both halves, so a tile reads the bar and speaks for the
    // pair. Settings can still move each on its own, and the bar carries a
    // fourth style, Rect, which none of these tiles offers and none lights.
    readonly property string barDockStyle: {
        switch (Config.options.bar.cornerStyle) {
        case 0: return "hug";
        case 1: return "float";
        case 3: return "notch";
        }
        return "";
    }

    // Only ever called from a click. Nothing here may run on load: the tour
    // opens while the first-boot theme pass may still be writing, and a write
    // from here would land in the middle of it.
    function applyBarStyle(v) {
        // A pinned roundness or width outranks whatever a style would draw, so
        // without this the shapes could all come out the same.
        Config.options.bar.floatRadius = -1;
        Config.options.bar.floatWidth = -1;
        Config.options.bar.notchWidth = -1;
        Config.options.bar.floatSplit = false;
        RoundedCorners.pickBarStyle(v);
    }

    function applyDockStyle(v) {
        Config.options.dock.radius = -1;
        Config.options.dock.topRadius = -1;
        // The dock hands each style back the roundness it last had the next
        // time Settings moves between them, which would undo this later on.
        Config.options.dock.radiusFloat = -2;
        Config.options.dock.radiusNotch = -2;
        Config.options.dock.topRadiusRect = -2;
        Config.options.dock.topRadiusNotch = -2;
        // Through the rule the Dock page uses, which sets a Hug dock down on
        // the edge facing the bar, the only edge it can run the length of.
        Appearance.sizes.setDockStyle(v);
    }

    // The pair a tile stands for. Each half is set through its own call above
    // so the roundness each one pins is let go of the same way either route in.
    // The Hug dock is stored as "span", since "hug" names the notch.
    function applyBarDockStyle(name) {
        if (name === "hug") {
            // The Hug dock only runs along the top or bottom, and it faces the bar.
            if (Config.options.bar.vertical) Appearance.sizes.placeBar(Config.options.bar.bottom, false);
            root.applyBarStyle(0);
            root.applyDockStyle("span");
        } else if (name === "notch") {
            root.applyBarStyle(3);
            root.applyDockStyle("hug");
        } else {
            root.applyBarStyle(1);
            root.applyDockStyle("float");
        }
        root.fitWindowsToHug(name === "hug");
    }

    // The Island's three shapes each go with the dock drawn the same way, stored
    // under the dock's own names.
    readonly property var islandDockStyles: ({ float: "float", notch: "hug", rect: "rect" })
    function applyIslandDockStyle(name) {
        Config.options.bar.island.shape = name;
        root.applyDockStyle(root.islandDockStyles[name]);
        root.fitWindowsToHug(false);
    }

    // Picking one sets its dock too, so the next page opens on a matched pair.
    function applyBarMode(mode) {
        if ((mode === "island") === Appearance.sizes.barIsIsland) return;
        if (mode === "island") {
            if (Config.options.bar.vertical) Appearance.sizes.placeBar(Config.options.bar.bottom, false);
            Config.pickBarMode("island");
            root.applyIslandDockStyle(Appearance.sizes.islandShape);
        } else {
            Config.pickBarMode("bar");
            root.applyBarDockStyle(root.barDockStyle || "float");
        }
    }

    // ---- Window corners under Hug ----
    // The Hug bar and dock carry the screen's rounding round where they meet
    // the desktop, and a window sits inside that curve by the outer gap. A
    // window corner of the screen's radius less that gap, drawn as a circle
    // (rounding power 2) rather than the stock squircle, reads as running
    // alongside it; taking the border off as well looks tighter than the bar.
    // Picking Hug writes that once as the user's own saved setting, the way
    // the windows page writes one, so Settings goes on moving it freely.
    // What the corners were before is kept for this session, so that leaving
    // Hug for another tile puts them back, but only where each still holds what
    // Hug set: anything changed since, here or in Settings, is the user's.
    property var hugFit: null // { before, set } while a fit is in place
    property bool hugFitWanted: false
    property bool hugFitBusy: false
    property bool hugFitAgain: false
    readonly property var hugFitKeys: ["rounding", "roundingPower"]
    // What the compositor draws for a key general.lua never names, which is
    // what the screen showed before Hug wrote it, and so what leaving Hug puts
    // back.
    readonly property var hugFitBuiltIn: ({ rounding: 0, roundingPower: 2 })
    // The rounding the latest Hug fit switched on from off, or -1. Kept after
    // leaving Hug switches it off again, so the windows page can tell Hug's
    // radius apart from one the user chose for Rounded Corners.
    property int hugFitRoundingOn: -1
    // The windows page reads its values once, so it is told when they move.
    signal decorationsRewritten()

    function decorationsCommand(verb, extra) {
        const config = FileUtils.trimFileProtocol(Directories.config);
        return ["python3", `${config}/quickshell/ii/scripts/themes/decorations.py`, verb,
                `${config}/hypr/hyprland/general.lua`, "--flag-dir", `${config}/hypr/custom`].concat(extra ?? []);
    }

    // One pick at a time: a tile clicked while the last one is still reading
    // or writing is taken up once it has finished, as the latest pick.
    function fitWindowsToHug(wanted) {
        root.hugFitWanted = wanted;
        if (root.hugFitBusy) {
            root.hugFitAgain = true;
            return;
        }
        if (!wanted && root.hugFit === null) return;
        root.hugFitBusy = true;
        hugFitReader.running = true;
    }

    // What to write for the latest pick, given the settings as they are now.
    function hugFitChanges(now) {
        const fitted = root.hugFit;
        const shown = k => now[k] ?? root.hugFitBuiltIn[k];
        if (!root.hugFitWanted) {
            root.hugFit = null;
            if (fitted === null) return [];
            return root.hugFitKeys
                .filter(k => shown(k) === fitted.set[k] && fitted.before[k] !== fitted.set[k])
                .map(k => `${k}=${fitted.before[k]}`);
        }
        // Without the gap there is nothing to measure from, and with no room
        // left for a curve the windows keep the corners they have rather than
        // a bar style switching their rounding off.
        if (typeof now.gapsOut !== "number") return [];
        const radius = Math.max(0, Appearance.rounding.screenRounding - now.gapsOut);
        if (radius === 0) return [];
        const set = { rounding: radius, roundingPower: 2 };
        // Hug picked again while its fit is still in place: what came before
        // that fit is still what leaving Hug puts back.
        const before = {};
        for (const k of root.hugFitKeys)
            before[k] = (fitted !== null && shown(k) === fitted.set[k]) ? fitted.before[k] : shown(k);
        root.hugFit = { before: before, set: set };
        root.hugFitRoundingOn = before.rounding > 0 ? -1 : set.rounding;
        return root.hugFitKeys.filter(k => shown(k) !== set[k]).map(k => `${k}=${set[k]}`);
    }

    function hugFitDone() {
        root.hugFitBusy = false;
        if (!root.hugFitAgain) return;
        root.hugFitAgain = false;
        root.fitWindowsToHug(root.hugFitWanted);
    }

    // Read at the moment of the pick, so the fit follows the gap and the border
    // the windows have now.
    Process {
        id: hugFitReader
        command: root.decorationsCommand("read")
        stdout: StdioCollector { id: hugFitRead }
        onExited: (exitCode, exitStatus) => {
            let now = null;
            try { now = JSON.parse(hugFitRead.text); } catch (e) {}
            const pairs = (exitCode === 0 && now) ? root.hugFitChanges(now) : [];
            if (pairs.length === 0) {
                root.hugFitDone();
                return;
            }
            hugFitWriter.command = root.decorationsCommand("set", pairs);
            hugFitWriter.running = true;
        }
    }

    // The same set call the windows page makes, which saves the file and hands
    // the values to the compositor together.
    Process {
        id: hugFitWriter
        onExited: (exitCode, exitStatus) => {
            root.decorationsRewritten();
            root.hugFitDone();
        }
    }

    // The bar and the dock each keep their own color and transparency, and the
    // app list draws on the dock's, so one move here reaches all three. The
    // dock's values stand for the set when reading back.
    readonly property real styleOpacity: Math.max(Appearance.colors.surfaceOpacityFloor,
        Config.options.dock.backgroundOpacity < 0
            ? Appearance.colors.layer0ChosenAlpha : Config.options.dock.backgroundOpacity)
    readonly property string styleColor: Appearance.colors.dockPick

    function applyStyleOpacity(v) {
        Config.options.bar.backgroundOpacity = v;
        Config.options.dock.backgroundOpacity = v;
    }

    // Written into the slot for the mode on screen, the way the settings pages
    // do it, so the other mode keeps whatever it was given.
    function applyStyleColor(v) {
        if (Appearance.m3colors.darkmode) {
            Config.options.bar.backgroundColorDark = v;
            Config.options.dock.backgroundColorDark = v;
        } else {
            Config.options.bar.backgroundColorLight = v;
            Config.options.dock.backgroundColorLight = v;
        }
    }

    // A way home is only worth showing while there is somewhere to go back
    // from, the same as the settings sections.
    readonly property bool styleIsCustom: Config.options.bar.backgroundOpacity >= 0
        || Config.options.dock.backgroundOpacity >= 0
        || Config.options.bar.backdrop.enable
        || Config.options.dock.backdrop.enable
        || root.styleHasColor
    readonly property bool styleHasColor: Config.options.bar.backgroundColorDark !== ""
        || Config.options.bar.backgroundColorLight !== ""
        || Config.options.dock.backgroundColorDark !== ""
        || Config.options.dock.backgroundColorLight !== ""

    // Both modes rather than the one on screen. The other mode's slot is still
    // a color chosen here, and leaving it filled would hand the custom look
    // straight back the first time the mode flips.
    function resetStyleAppearance() {
        // While Transparency is off only the colors reset, so the preset and opacity wait for it.
        if (Appearance.transparencyOn)
            BackdropPresets.apply(BackdropPresets.shipped[0]);
        Config.options.bar.backgroundColorDark = "";
        Config.options.bar.backgroundColorLight = "";
        Config.options.dock.backgroundColorDark = "";
        Config.options.dock.backgroundColorLight = "";
    }

    // ---- Apps page ----
    // One app to pick, lit and ticked when picked the way the other pages'
    // picture cards are, and dimmed with a badge when there is nothing left to
    // install. The short line fits the tile, and the full one waits in a
    // tooltip for anyone who rests on it.
    component InstallTile : MouseArea {
        id: tile
        required property var app
        readonly property bool locked: root.installLocked(tile.app.key)
        readonly property string status: root.installStatus(tile.app.key)
        readonly property bool selected: !tile.locked && root.installSelections[tile.app.key] === true

        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredWidth: 1
        hoverEnabled: true
        cursorShape: tile.locked ? Qt.ArrowCursor : Qt.PointingHandCursor
        onClicked: if (!tile.locked) root.toggleInstall(tile.app.key)

        // Held a moment before the tooltip opens, so sweeping across the grid
        // does not flash one over every tile on the way.
        property bool dwelled: false
        onContainsMouseChanged: if (!containsMouse) dwelled = false
        Timer {
            interval: 600
            running: tile.containsMouse && !tile.dwelled
            onTriggered: tile.dwelled = true
        }

        Item {
            anchors.fill: parent
            opacity: tile.locked ? 0.6 : 1

            PickFrame {
                anchors.fill: parent
                radius: Appearance.rounding.small
                selected: tile.selected
                hovered: tile.containsMouse && !tile.locked
            }

            // Only on a picked tile. A lit tile already reads as picked, and an
            // empty circle on every other one was noise.
            MaterialSymbol {
                anchors { top: parent.top; right: parent.right; margins: 6 }
                visible: tile.selected
                text: "check_circle"
                fill: 1
                iconSize: 18
                color: Appearance.colors.colPrimary
            }

            ColumnLayout {
                anchors.centerIn: parent
                width: parent.width - 16
                spacing: 4

                AppIcon {
                    Layout.alignment: Qt.AlignHCenter
                    source: tile.app.icon
                    fallback: "application-x-executable"
                    implicitSize: 32
                }
                StyledText {
                    id: tileName
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    text: tile.app.name
                    font.pixelSize: Appearance.font.pixelSize.smallie
                    font.variableAxes: Appearance.font.variableAxes.title
                    color: Appearance.colors.colOnLayer1
                }
                // The installed check or Resolve's version check, once either
                // has something to say, stands in for the line about the app.
                Rectangle {
                    id: statusPill
                    Layout.alignment: Qt.AlignHCenter
                    Layout.maximumWidth: parent.width
                    visible: tile.status.length > 0
                    implicitWidth: statusText.implicitWidth + 14
                    implicitHeight: statusText.implicitHeight + 4
                    radius: height / 2
                    color: tile.locked ? Appearance.colors.colLayer3 : Appearance.colors.colPrimaryContainer
                    StyledText {
                        id: statusText
                        anchors.centerIn: parent
                        width: Math.min(implicitWidth, statusPill.width - 14)
                        elide: Text.ElideRight
                        text: tile.status
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: tile.locked ? Appearance.colors.colSubtext : Appearance.colors.colOnPrimaryContainer
                    }
                }
                StyledText {
                    Layout.fillWidth: true
                    visible: tile.status.length === 0
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    // The tile's height is set by the grid, so a name that
                    // takes two lines leaves room for only one here.
                    maximumLineCount: tileName.lineCount > 1 ? 1 : 2
                    elide: Text.ElideRight
                    text: tile.app.blurb
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colSubtext
                }
            }
        }

        StyledToolTip {
            extraVisibleCondition: tile.dwelled
            maximumTextWidth: 280
            text: !tile.locked ? tile.app.desc
                : (tile.app.installedDesc ?? Translation.tr("Installed and ready to use."))
        }
    }

    component Card1Install : Item {
        id: installCard

        // Every app on the page, in the three rows it is shown in. A pair marked
        // either is one choice between two, which toggleInstall keeps to.
        readonly property var groups: [
            { title: Translation.tr("Play"), items: [
                { either: true, apps: [
                    { key: "gaming", icon: "steam", name: Translation.tr("Desktop Gaming"),
                      blurb: Translation.tr("Steam and Proton"),
                      desc: Translation.tr("Steam, Proton and GPU drivers — play on your desktop.") },
                    { key: "gamescope", icon: "steamdeck-gaming-return", name: Translation.tr("Desktop + Big Picture"),
                      blurb: Translation.tr("Adds a console mode"),
                      desc: Translation.tr("Everything in Desktop Gaming, plus a console style session on Super <font face='JetBrains Mono NF'>(󰖳)</font> + G."),
                      installedDesc: Translation.tr("Installed and ready. Press Super <font face='JetBrains Mono NF'>(󰖳)</font> + G to launch Gaming Mode.") }
                ] },
                { apps: [
                    { key: "sunshine", icon: root.imageDir + "/sunshine.svg", name: Translation.tr("Sunshine"),
                      blurb: Translation.tr("Stream this PC's games"),
                      desc: Translation.tr("Stream this PC's games to your other devices.") }
                ] },
                { apps: [
                    { key: "moonlight", icon: "com.moonlight_stream.Moonlight", name: Translation.tr("Moonlight"),
                      blurb: Translation.tr("Play another PC's games"),
                      desc: Translation.tr("Play games streamed from another PC.") }
                ] },
                { apps: [
                    { key: "vr", icon: "steamvr", name: Translation.tr("Extra VR Headset Support"),
                      blurb: Translation.tr("Quest, Pico and Vive Focus"),
                      desc: Translation.tr("Streams to standalone headsets like Quest, Pico and Vive Focus, open source and without SteamVR. Wired headsets use SteamVR.") }
                ] }
            ] },
            { title: Translation.tr("Create"), items: [
                { either: true, apps: [
                    { key: "resolve", icon: "davinci-resolve", name: Translation.tr("DaVinci Resolve"),
                      blurb: Translation.tr("Free, large download"),
                      desc: Translation.tr("Free edition. Large download.") },
                    { key: "resolve-studio", icon: "davinci-resolve", name: Translation.tr("DaVinci Resolve Studio"),
                      blurb: Translation.tr("Paid, needs a license"),
                      desc: Translation.tr("Paid edition (needs your license). Large download.") }
                ] },
                { apps: [
                    { key: "obs", icon: "com.obsproject.Studio", name: Translation.tr("OBS Studio"),
                      blurb: Translation.tr("Record and stream"),
                      desc: Translation.tr("mainstream-obs — record and stream.") }
                ] },
                { apps: [
                    { key: "blender", icon: "blender", name: Translation.tr("Blender"),
                      blurb: Translation.tr("3D and animation"),
                      desc: Translation.tr("3D modeling, animation and video editing.") }
                ] },
                { apps: [
                    { key: "gimp", icon: "gimp", name: Translation.tr("GIMP"),
                      blurb: Translation.tr("Photo editing"),
                      desc: Translation.tr("Photo editing and retouching.") }
                ] },
                { apps: [
                    { key: "krita", icon: "org.kde.krita", name: Translation.tr("Krita"),
                      blurb: Translation.tr("Digital painting"),
                      desc: Translation.tr("Digital painting and illustration.") }
                ] }
            ] },
            { title: Translation.tr("Work"), items: [
                { apps: [
                    { key: "libreoffice", icon: "libreoffice-startcenter", name: Translation.tr("LibreOffice"),
                      blurb: Translation.tr("Opens Office files"),
                      desc: Translation.tr("Writer, Calc and Impress. Opens Word, Excel and PowerPoint files.") }
                ] },
                { apps: [
                    { key: "onlyoffice", icon: "org.onlyoffice.desktopeditors", name: Translation.tr("OnlyOffice"),
                      blurb: Translation.tr("A Microsoft Office look"),
                      desc: Translation.tr("Editors with a familiar Microsoft Office look. Installs from Flathub.") }
                ] }
            ] }
        ]
        readonly property var picks: {
            const out = [];
            for (const g of installCard.groups)
                for (const item of g.items)
                    for (const a of item.apps)
                        if (root.installSelections[a.key] === true && !root.installLocked(a.key)) out.push(a);
            return out;
        }

        // Every tile is the same width, set by the fullest row, so the rows
        // line up as one grid and a short row simply ends early.
        readonly property real slotSpacing: 8
        readonly property real orGap: orMeasure.implicitWidth + 16
        readonly property real tileWidth: {
            const room = installCard.width - 48;
            let w = room;
            for (const g of installCard.groups) {
                let tiles = 0, gaps = (g.items.length - 1) * installCard.slotSpacing;
                for (const item of g.items) {
                    tiles += item.apps.length;
                    if (item.either) gaps += installCard.orGap;
                }
                w = Math.min(w, (room - gaps) / tiles);
            }
            return Math.floor(w);
        }
        StyledText {
            id: orMeasure
            visible: false
            text: Translation.tr("or")
            font.pixelSize: Appearance.font.pixelSize.smaller
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 24
            spacing: 12

            Repeater {
                model: installCard.groups
                delegate: ColumnLayout {
                    id: groupRow
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredHeight: 1
                    spacing: 6

                    StyledText {
                        Layout.leftMargin: 2
                        text: groupRow.modelData.title
                        font.pixelSize: Appearance.font.pixelSize.smallie
                        color: Appearance.colors.colSubtext
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: installCard.slotSpacing

                        Repeater {
                            model: groupRow.modelData.items
                            delegate: Item {
                                id: slot
                                required property var modelData
                                Layout.fillHeight: true
                                Layout.preferredWidth: slot.modelData.apps.length * installCard.tileWidth
                                    + (slot.modelData.either ? installCard.orGap : 0)

                                RowLayout {
                                    anchors.fill: parent
                                    spacing: slot.modelData.either ? installCard.orGap : 0
                                    Repeater {
                                        model: slot.modelData.apps
                                        delegate: InstallTile {
                                            required property var modelData
                                            app: modelData
                                        }
                                    }
                                }
                                // Sits in the gap between the two, which are
                                // one choice: picking either clears the other.
                                StyledText {
                                    anchors.centerIn: parent
                                    visible: slot.modelData.either === true
                                    text: Translation.tr("or")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: Appearance.colors.colSubtext
                                }
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }
                }
            }

            // Where the picks collect, on one line under the grid: what the
            // page is for until something is picked, then what is coming and
            // that nobody has to wait for it.
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 1
                color: Appearance.colors.colOutlineVariant
            }
            RowLayout {
                Layout.fillWidth: true
                Layout.minimumHeight: 28
                spacing: 10

                Rectangle {
                    visible: installCard.picks.length > 0
                    implicitWidth: Math.max(implicitHeight, countText.implicitWidth + 12)
                    implicitHeight: 22
                    radius: height / 2
                    color: Appearance.colors.colPrimary
                    StyledText {
                        id: countText
                        anchors.centerIn: parent
                        text: installCard.picks.length
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colOnPrimary
                    }
                }
                Row {
                    visible: installCard.picks.length > 0
                    spacing: 6
                    Repeater {
                        model: installCard.picks
                        delegate: AppIcon {
                            required property var modelData
                            source: modelData.icon
                            fallback: "application-x-executable"
                            implicitSize: 22
                        }
                    }
                }
                StyledText {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: installCard.picks.length > 0
                        ? Translation.tr("These install in the background — feel free to keep going through the tour. You'll get a notification when each one finishes.")
                        : Translation.tr("Pick anything you'd like installed — you can always add these later.")
                    font.pixelSize: Appearance.font.pixelSize.smallie
                    color: Appearance.colors.colSubtext
                }
            }
        }
    }

    // A little screen carrying the bar and the dock in one style, so a tile
    // shows the pair it sets.
    //
    // Every measurement is a literal on purpose: the interface's own roundness
    // tokens answer to whichever style is selected right now, so reading them
    // would make every picture change together and show one shape many times.
    component StyleMockup : Item {
        id: mock
        property string styleName: "float"   // "float" | "hug" | "notch" | "rect"
        property bool island: false

        readonly property bool isFloat: styleName === "float"
        readonly property bool isNotch: styleName === "notch"
        readonly property bool isHug: styleName === "hug"

        readonly property color screenColor: Appearance.m3colors.m3surfaceContainerLowest
        readonly property color surfaceColor: Appearance.m3colors.m3surfaceContainerHighest
        readonly property color markColor: ColorUtils.transparentize(Appearance.colors.colOnLayer0, 0.45)

        // A screen's own shape, so the picture reads as one rather than as a
        // letterbox with a strip in it.
        readonly property int gridW: 224
        readonly property int gridH: 126

        implicitWidth: gridW
        implicitHeight: gridH

        Rectangle {
            id: screen
            width: mock.gridW
            height: mock.gridH
            anchors.centerIn: parent
            scale: Math.min(mock.width / mock.gridW, mock.height / mock.gridH)
            radius: 8
            // No outline of its own: the tile around it is the frame, and a
            // second one inside it only doubles every edge on the page.
            color: mock.screenColor

            // ── The bar, along the top ──────────────────────────────────
            Rectangle {
                id: barBody
                readonly property int sideInset: mock.island ? 78 : (mock.isFloat ? 8 : (mock.isNotch ? 28 : 0))
                x: sideInset
                y: mock.isFloat ? 8 : 0
                width: parent.width - sideInset * 2
                height: 15
                color: mock.surfaceColor
                // Hug reaches the sides, so its top pair is the screen's own
                // corners. Notch stops short of them and the pieces beside it
                // make that turn instead, so its top pair is square: rounding
                // it as well would cut a wedge out of where the two meet.
                topLeftRadius: mock.isFloat ? 6 : (mock.isHug ? screen.radius : 0)
                topRightRadius: topLeftRadius
                bottomLeftRadius: mock.isFloat ? 6 : (mock.isNotch ? 8 : 0)
                bottomRightRadius: bottomLeftRadius

                Row {
                    anchors.centerIn: parent
                    spacing: 7
                    Repeater {
                        model: mock.island ? 1 : 3
                        delegate: Rectangle {
                            width: 20; height: 4; radius: 2
                            color: mock.markColor
                        }
                    }
                }
            }

            // Notch curves back into the edge with a piece at each end.
            NotchSwoops { piece: barBody; size: 8; color: mock.surfaceColor; visible: mock.isNotch }

            // Hug rounds the desktop's corners under it with the screen's own
            // radius, one at each end, the way the Hug bar does on screen.
            Repeater {
                model: mock.isHug ? 2 : 0
                delegate: RoundCorner {
                    required property int index
                    implicitSize: screen.radius
                    color: mock.surfaceColor
                    y: barBody.y + barBody.height
                    x: index === 0 ? 0 : screen.width - implicitSize
                    corner: index === 0 ? RoundCorner.CornerEnum.TopLeft
                        : RoundCorner.CornerEnum.TopRight
                }
            }

            // ── The dock, along the bottom ──────────────────────────────
            Rectangle {
                id: dockBody
                width: mock.isHug ? parent.width : 118
                height: 18
                anchors.horizontalCenter: parent.horizontalCenter
                y: parent.height - height - (mock.isFloat ? 9 : 0)
                color: mock.surfaceColor
                topLeftRadius: mock.isFloat ? 6 : (mock.isNotch ? 8 : 0)
                topRightRadius: topLeftRadius
                // Hug runs the whole edge, so its bottom pair is the screen's
                // own corners, as the bar's top pair is.
                bottomLeftRadius: mock.isFloat ? 6 : (mock.isHug ? screen.radius : 0)
                bottomRightRadius: bottomLeftRadius

                Row {
                    anchors.centerIn: parent
                    spacing: 6
                    Repeater {
                        model: 5
                        delegate: Rectangle {
                            width: 9; height: 9; radius: 2.5
                            color: mock.markColor
                        }
                    }
                }
            }

            Repeater {
                model: mock.isNotch ? 2 : 0
                delegate: RoundCorner {
                    required property int index
                    implicitSize: 8
                    color: mock.surfaceColor
                    y: dockBody.y + dockBody.height - implicitSize
                    x: index === 0 ? dockBody.x - implicitSize : dockBody.x + dockBody.width
                    corner: index === 0 ? RoundCorner.CornerEnum.BottomRight
                        : RoundCorner.CornerEnum.BottomLeft
                }
            }

            Repeater {
                model: mock.isHug ? 2 : 0
                delegate: RoundCorner {
                    required property int index
                    implicitSize: screen.radius
                    color: mock.surfaceColor
                    y: dockBody.y - implicitSize
                    x: index === 0 ? 0 : screen.width - implicitSize
                    corner: index === 0 ? RoundCorner.CornerEnum.BottomLeft
                        : RoundCorner.CornerEnum.BottomRight
                }
            }
        }
    }

    // The filled pill behind each group in the tour's bar, after the real
    // shell's BarGroup.qml.
    component PillBg : Rectangle {
        // The bar sets its groups apart by giving each one a filled pill. At a
        // third transparent they washed into the strip and the grouping, which
        // is the thing these panels are pointing at, stopped reading.
        color: Appearance.colors.colLayer1
        radius: 8
        border.width: 0
    }

    // Generic app-window mockup — matches Card10's launched-window
    // style (white body, light grey title bar with a rounded tab pill,
    // app icon centred). Title bar height + tab pill + icon all scale
    // proportionally so a single component works for full-mockup
    // windows AND small workspace tiles.
    component AppWindow : Rectangle {
        id: appWin
        property string appIcon: ""
        radius: 8
        color: "#FFFFFF"
        clip: true

        readonly property real titleBarH: Math.max(12, Math.min(32, height * 0.13))
        readonly property real iconSize:
            Math.max(16, Math.min(64, Math.min(width, height - titleBarH) * 0.5))

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: appWin.titleBarH
            color: "#F0F0F4"
            topLeftRadius: 8
            topRightRadius: 8
            bottomLeftRadius: 0
            bottomRightRadius: 0

            Rectangle {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Math.max(4, appWin.titleBarH * 0.35)
                width: Math.min(110, Math.max(28, parent.width * 0.22))
                height: parent.height - Math.max(3, parent.height * 0.27)
                radius: Math.max(2, height / 4)
                color: "#FFFFFF"
                border.color: "#D0D0D5"
                border.width: 1
            }
        }

        IconImage {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: appWin.titleBarH / 2
            source: appWin.appIcon !== "" ? Quickshell.iconPath(appWin.appIcon, "image-missing") : ""
            implicitSize: appWin.iconSize
            visible: appWin.appIcon !== ""
        }
    }

    // Nautilus "Home" window mockup. Used by both card 6's dock-
    // preview popup AND the Nautilus tile on workspace 3 so the
    // preview and its destination window show the exact same
    // contents — just at different sizes. Everything (title bar,
    // folder grid, icons) is sized proportionally to the host so
    // the mockup scales cleanly from preview size up to full tile.
    component NautilusWindow : Rectangle {
        id: nw
        radius: 8
        color: Appearance.m3colors.m3surfaceContainer
        border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.45)
        border.width: 1
        clip: true

        readonly property real titleBarH: Math.max(18, height * 0.18)
        // Folder cell width scales with overall width; cap so big
        // tiles don't end up with one massive folder.
        readonly property real cellW: Math.min(80, width * 0.18)
        readonly property real cellH: cellW * 1.08

        // Title bar — "Home" on the left, close X on the right.
        Item {
            id: nwTitleBar
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: nw.titleBarH

            StyledText {
                anchors.left: parent.left
                anchors.leftMargin: nw.titleBarH * 0.5
                anchors.verticalCenter: parent.verticalCenter
                text: "Home"
                font {
                    family: Appearance.font.family.title
                    pixelSize: Math.max(9, nw.titleBarH * 0.55)
                }
                color: Appearance.colors.colOnLayer0
            }
            MaterialSymbol {
                anchors.right: parent.right
                anchors.rightMargin: nw.titleBarH * 0.4
                anchors.verticalCenter: parent.verticalCenter
                text: "close"
                iconSize: Math.max(11, nw.titleBarH * 0.6)
                color: Appearance.colors.colOnLayer0
                opacity: 0.75
            }
        }

        // Content area — bordered card with a centred 4×2 folder grid.
        Rectangle {
            anchors.top: nwTitleBar.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: 8
            anchors.rightMargin: 8
            anchors.bottomMargin: 8
            anchors.topMargin: 2
            radius: 6
            color: ColorUtils.transparentize(Appearance.colors.colLayer2, 0.35)
            clip: true

            Grid {
                anchors.centerIn: parent
                columns: 4
                rows: 2
                columnSpacing: Math.max(6, nw.cellW * 0.18)
                rowSpacing: Math.max(4, nw.cellH * 0.16)
                Repeater {
                    model: 8
                    Item {
                        width: nw.cellW
                        height: nw.cellH
                        MaterialSymbol {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.top: parent.top
                            text: "folder"
                            iconSize: nw.cellW * 0.68
                            color: Appearance.m3colors.m3primary
                            opacity: 0.78
                        }
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            width: nw.cellW * 0.7
                            height: Math.max(2, nw.cellH * 0.08)
                            radius: 1
                            color: Appearance.colors.colOnLayer0
                            opacity: 0.32
                        }
                    }
                }
            }
        }
    }

    // A StackLayout slot that builds its card on first view and keeps
    // it loaded afterwards, so the unseen cards cost nothing at the
    // welcome's first paint. Animations stay gated on the card's
    // visibility, exactly as when the cards were instantiated eagerly.
    component LazyCard : Loader {
        property bool everShown: false
        active: StackLayout.isCurrentItem || everShown
        onLoaded: everShown = true
    }

    // The workspace strip's animated highlight: an AnimatedTabIndexPair
    // drives a rounded indicator that stretches between the previous and
    // current slot. Shared by every card that renders the bar.
    component WorkspaceIndicator : Item {
        required property var card
        AnimatedTabIndexPair {
            id: idxPair
            index: card.currentWs
        }
        Rectangle {
            z: 1
            readonly property real lo: Math.min(idxPair.idx1, idxPair.idx2)
            readonly property real hi: Math.max(idxPair.idx1, idxPair.idx2)
            x: lo * card.barSlotW + card.barIndicatorInset
            width: (hi - lo) * card.barSlotW + card.barSlotW - 2 * card.barIndicatorInset
            height: card.barSlotW - 2 * card.barIndicatorInset
            y: (card.barSlotH - height) / 2
            radius: height / 2
            color: Appearance.m3colors.m3primary
            opacity: 0.9
        }
    }

    // The monochrome glyphs apps publish for the tray, which is what the bar
    // shows. Taken by path because the active icon theme inherits from
    // Papirus-Dark, and only plain Papirus carries these panel icons. They are
    // drawn with fill:currentColor, so the mask recolors them cleanly.
    component TrayAppIcon : AppIcon {
        property string trayIcon
        source: "/usr/share/icons/Papirus/24x24/panel/" + trayIcon
        implicitSize: 11
        isMask: true
        color: Appearance.colors.colOnLayer1
    }

    // The "now playing" pill at the head of the bar's right-hand group, where
    // a Row places it. Shared by every card that renders the bar.
    component MediaPill : PillBg {
        required property var card
        anchors.verticalCenter: parent.verticalCenter
        height: card.barPillH
        width: mediaRow.implicitWidth + 12
        Row {
            id: mediaRow
            anchors.centerIn: parent
            spacing: 4
            Rectangle {
                width: 12; height: 12; radius: 6
                color: Appearance.m3colors.m3primary
                opacity: 0.9
                anchors.verticalCenter: parent.verticalCenter
                MaterialSymbol {
                    anchors.centerIn: parent
                    text: "music_note"
                    iconSize: 9
                    color: Appearance.m3colors.m3onPrimary
                }
            }
            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                text: "Subnautica 2 LAU…"
                font.pixelSize: 8
                color: Appearance.colors.colOnLayer1
                elide: Text.ElideRight
                width: 70
            }
        }
    }

    // The inside of the tour's bar, in the order the shipped layout uses: the
    // workspaces and the tray on the left, the utilities, clock and weather in
    // the middle, and what is playing with the status icons on the right.
    component MockBarContents : Item {
        id: mockBar
        required property var card
        property bool showAppIcon: true
        property alias workspacePill: wsPill
        property alias sysTrayPill: trayPill
        property alias barRight: rightRow
        property alias mediaPill: playingPill
        anchors.fill: parent

        PillBg {
            id: wsPill
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            height: mockBar.card.barPillH
            width: barWsStrip.implicitWidth + 10
            Item {
                id: barWsStrip
                anchors.centerIn: parent
                implicitWidth: mockBar.card.barSlotW * mockBar.card.totalWs
                implicitHeight: mockBar.card.barSlotH

                WorkspaceIndicator { anchors.fill: parent; z: 1; card: mockBar.card }

                Row {
                    z: 2
                    anchors.fill: parent
                    Repeater {
                        model: mockBar.card.totalWs
                        delegate: Item {
                            required property int index
                            width: mockBar.card.barSlotW
                            height: mockBar.card.barSlotH
                            Rectangle {
                                anchors.centerIn: parent
                                width: mockBar.card.barSlotR * 2
                                height: mockBar.card.barSlotR * 2
                                radius: width / 2
                                color: Appearance.colors.colOnLayer0
                                opacity: 0.35
                            }
                        }
                    }
                }

                IconImage {
                    z: 3
                    readonly property string primary: mockBar.showAppIcon ? mockBar.card.primaryAppFor(mockBar.card.currentWs) : ""
                    visible: primary !== ""
                    implicitSize: mockBar.card.barIconSize
                    x: mockBar.card.currentWs * mockBar.card.barSlotW + (mockBar.card.barSlotW - implicitSize) / 2
                    y: (mockBar.card.barSlotH - implicitSize) / 2
                    source: primary !== ""
                        ? Quickshell.iconPath(primary, "image-missing")
                        : ""
                }
            }
        }

        PillBg {
            id: trayPill
            anchors.left: wsPill.right
            anchors.leftMargin: 3
            anchors.verticalCenter: parent.verticalCenter
            height: mockBar.card.barPillH
            width: trayRow.implicitWidth + 12
            Row {
                id: trayRow
                anchors.centerIn: parent
                spacing: 6
                TrayAppIcon { anchors.verticalCenter: parent.verticalCenter; trayIcon: "discord-tray.svg" }
                TrayAppIcon { anchors.verticalCenter: parent.verticalCenter; trayIcon: "steam_tray_mono.svg" }
            }
        }

        // Center: the utility buttons, the clock, and the
        // weather beside it.
        Row {
            id: barCenter
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            PillBg {
                height: mockBar.card.barPillH
                width: utilRow.implicitWidth + 12
                anchors.verticalCenter: parent.verticalCenter
                Row {
                    id: utilRow
                    anchors.centerIn: parent
                    spacing: 5
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "screenshot_region"; iconSize: 10
                        color: Appearance.colors.colOnLayer1
                    }
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "videocam"; iconSize: 10
                        color: Appearance.colors.colOnLayer1
                    }
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "mic"; iconSize: 10
                        color: Appearance.colors.colOnLayer1
                    }
                }
            }
            PillBg {
                height: mockBar.card.barPillH
                width: clockText.implicitWidth + 16
                anchors.verticalCenter: parent.verticalCenter
                StyledText {
                    id: clockText
                    anchors.centerIn: parent
                    text: "9:41 AM"
                    font.pixelSize: 10
                    color: Appearance.colors.colOnLayer1
                }
            }
            PillBg {
                height: mockBar.card.barPillH
                width: weatherRow.implicitWidth + 10
                anchors.verticalCenter: parent.verticalCenter
                Row {
                    id: weatherRow
                    anchors.centerIn: parent
                    spacing: 2
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "clear_day"
                        iconSize: 11
                        color: Appearance.colors.colOnLayer1
                    }
                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "73°F"
                        font.pixelSize: 9
                        color: Appearance.colors.colOnLayer1
                    }
                }
            }
        }

        // Right: what is playing, then the status icons
        // against the screen edge.
        Row {
            id: rightRow
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 3
            MediaPill { id: playingPill; card: mockBar.card }
            PillBg {
                height: mockBar.card.barPillH
                width: indicatorRow.implicitWidth + 12
                anchors.verticalCenter: parent.verticalCenter
                Row {
                    id: indicatorRow
                    anchors.centerIn: parent
                    spacing: 6
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "volume_up"; iconSize: 10
                        color: Appearance.colors.colOnLayer1
                    }
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "lan"; iconSize: 10
                        color: Appearance.colors.colOnLayer1
                    }
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "bluetooth"; iconSize: 10
                        color: Appearance.colors.colOnLayer1
                    }
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "settings"; iconSize: 10
                        color: Appearance.colors.colOnLayer1
                    }
                }
            }
        }
    }

    // Shared left column for the simple feature cards: fixed-width
    // title + body stack, vertically centred. Card7 (tabbed) keeps its
    // own crossfading variant.

    component CardLeftColumn : ColumnLayout {
        property string title
        property string body
        Layout.minimumWidth: 280
        Layout.maximumWidth: 280
        Layout.preferredWidth: 280
        Layout.fillWidth: false
        Layout.fillHeight: true
        Layout.alignment: Qt.AlignVCenter
        spacing: 12

        Item { Layout.fillHeight: true }

        StyledText {
            Layout.fillWidth: true
            Layout.maximumWidth: 280
            text: title
            font {
                family: Appearance.font.family.title
                pixelSize: Appearance.font.pixelSize.huge
                variableAxes: Appearance.font.variableAxes.title
            }
            color: Appearance.colors.colOnLayer0
            wrapMode: Text.WordWrap
        }
        StyledText {
            Layout.fillWidth: true
            Layout.maximumWidth: 280
            text: body
            textFormat: Text.RichText
            font.pixelSize: Appearance.font.pixelSize.normal
            color: Appearance.colors.colOnLayer0
            opacity: 0.85
            wrapMode: Text.WordWrap
            lineHeight: 1.35
        }

        Item { Layout.fillHeight: true }
    }


    // ── Style ──────────────────────────────────────────────────────────
    // One tile sets the bar and the dock together, with the color the two
    // share underneath. Nothing is written until a tile is pressed, and the
    // lit one is read back from the settings.

    // The grouping the setup card beside this one uses, so the page reads as
    // part of the same tour rather than as its own thing.
    component StyleSection : Rectangle {
        id: section
        default property alias content: sectionColumn.data
        // Anything the section wants on its header line rather than under it,
        // held at the far end. A control that only sometimes applies belongs
        // here: it can come and go without the group changing height around it.
        property alias headerTrailing: headerTrailingRow.data
        property string title
        property string symbol

        Layout.fillWidth: true
        Layout.fillHeight: true
        // Sized to its contents when it is not taking the leftover height, or
        // it collapses onto whatever sits below it.
        implicitHeight: sectionColumn.implicitHeight + 24
        color: Appearance.colors.colLayer1
        radius: Appearance.rounding.normal
        border.width: 1
        border.color: Appearance.colors.colOutlineVariant

        ColumnLayout {
            id: sectionColumn
            anchors.fill: parent
            anchors.margins: 12
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                MaterialSymbol {
                    text: section.symbol
                    iconSize: 18
                    color: Appearance.colors.colOnLayer1
                }
                StyledText {
                    text: section.title
                    font.pixelSize: Appearance.font.pixelSize.normal
                    font.weight: Font.Medium
                    color: Appearance.colors.colOnLayer1
                }

                Item { Layout.fillWidth: true }

                RowLayout {
                    id: headerTrailingRow
                    spacing: 6
                }
            }
        }
    }

    // Says why the transparency choices beside a preview are dimmed. On the
    // preview's header line, so it costs the cards no height.
    component TransparencyOffCaption : StyledText {
        visible: !Appearance.transparencyOn
        Layout.maximumWidth: 280
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignRight
        text: Translation.tr("Transparency is off. You can turn it back on in Settings > Quick.")
        font.pixelSize: Appearance.font.pixelSize.small
        color: Appearance.colors.colSubtext
    }

    // The radio Settings → Layouts marks its picked card with.
    component RadioMark : Rectangle {
        property bool selected: false
        implicitWidth: 16
        implicitHeight: 16
        radius: 8
        border.width: 2
        border.color: selected ? Appearance.colors.colPrimary : Appearance.colors.colOutlineVariant
        color: selected ? Appearance.colors.colPrimary : "transparent"
        Rectangle {
            anchors.centerIn: parent
            width: 6; height: 6; radius: 3
            visible: parent.selected
            color: Appearance.colors.colOnPrimary
        }
    }

    // The card Settings → Layouts draws around a choice: tinted and outlined
    // in the accent when picked, lifted on hover otherwise.
    component PickFrame : Rectangle {
        property bool selected: false
        property bool hovered: false
        color: selected ? ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.1)
            : (hovered ? Appearance.colors.colLayer2Hover : Appearance.colors.colLayer2)
        border.width: selected ? 2 : 1
        border.color: selected ? Appearance.colors.colPrimary : Appearance.colors.colOutlineVariant
        Behavior on color { ColorAnimation { duration: 120 } }
        Behavior on border.color { ColorAnimation { duration: 120 } }
    }

    // One of the style page's three pictures, in the card Settings → Layouts
    // puts around each of its own: the picture framed, lit when picked, with
    // a radio and the style's name under it.
    component StyleTile : MouseArea {
        id: tile
        required property string styleName
        required property string label
        required property bool selected
        property bool island: false

        Layout.fillWidth: true
        Layout.preferredWidth: 1
        implicitHeight: tileColumn.implicitHeight
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: tile.picked()

        signal picked()

        ColumnLayout {
            id: tileColumn
            width: parent.width
            spacing: 6

            PickFrame {
                Layout.fillWidth: true
                implicitHeight: 92
                radius: Appearance.rounding.normal
                selected: tile.selected
                hovered: tile.containsMouse

                StyleMockup {
                    anchors.fill: parent
                    anchors.margins: 8
                    styleName: tile.styleName
                    island: tile.island
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                RadioMark { selected: tile.selected }
                StyledText {
                    Layout.fillWidth: true
                    text: tile.label
                    font.pixelSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colOnLayer1
                }
            }
        }
    }

    // A window layout's picture, lifted 1:1 from the cards Settings → Layouts
    // picks between, so the two show a layout the same way.
    component LayoutPicture : PickFrame {
        id: layoutPicture
        property string layout: "dwindle"
        selected: true
        // Tighter than the page's other cards: at this size the standard
        // rounding turns a small card into a pill.
        radius: Appearance.rounding.verysmall

        // Drawn at the size Settings → Layouts draws it and scaled to fit, so
        // a small card shows the same picture rather than a squeezed one.
        Item {
            width: 200
            height: 110
            anchors.centerIn: parent
            scale: Math.min((layoutPicture.width - 12) / width, (layoutPicture.height - 12) / height)

            // Dwindle
            Item {
                visible: layoutPicture.layout === "dwindle"
                anchors.fill: parent
                Rectangle {
                    x: 0; y: 0; width: parent.width * 0.54; height: parent.height
                    radius: 3; color: Appearance.colors.colLayer3
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                    Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2
                        Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 4; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.35 }
                    }
                    Column { x: 7; y: 15; spacing: 4
                        Repeater { model: [38, 28, 40, 24]
                            Rectangle { width: modelData; height: 5; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.22 }
                        }
                    }
                    StyledText { anchors { right: parent.right; bottom: parent.bottom; margins: 5 }
                        text: "1"; font.pixelSize: Appearance.font.pixelSize.small; color: Appearance.colors.colSubtext; opacity: 0.4 }
                }
                Rectangle {
                    x: parent.width * 0.54 + 3; y: 0
                    width: parent.width * 0.46 - 3; height: parent.height * 0.5 - 2
                    radius: 3; color: Appearance.colors.colLayer3
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                    Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2 }
                    StyledText { anchors { right: parent.right; bottom: parent.bottom; margins: 4 }
                        text: "2"; font.pixelSize: Appearance.font.pixelSize.small; color: Appearance.colors.colSubtext; opacity: 0.4 }
                }
                Rectangle {
                    x: parent.width * 0.54 + 3; y: parent.height * 0.5 + 2
                    width: (parent.width * 0.46 - 3) * 0.54; height: parent.height * 0.5 - 2
                    radius: 3; color: Appearance.colors.colLayer3
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                    Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2 }
                    StyledText { anchors { right: parent.right; bottom: parent.bottom; margins: 4 }
                        text: "3"; font.pixelSize: Appearance.font.pixelSize.small; color: Appearance.colors.colSubtext; opacity: 0.4 }
                }
                Rectangle {
                    x: parent.width * 0.54 + 3 + (parent.width * 0.46 - 3) * 0.54 + 2
                    y: parent.height * 0.5 + 2
                    width: (parent.width * 0.46 - 3) * 0.46 - 2; height: parent.height * 0.5 - 2
                    radius: 3; color: Appearance.colors.colLayer3
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                    Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2 }
                    StyledText { anchors { right: parent.right; bottom: parent.bottom; margins: 4 }
                        text: "4"; font.pixelSize: Appearance.font.pixelSize.small; color: Appearance.colors.colSubtext; opacity: 0.4 }
                }
            }

            // Master
            Item {
                visible: layoutPicture.layout === "master"
                anchors.fill: parent
                Rectangle {
                    x: 0; y: 0; width: parent.width * 0.57; height: parent.height
                    radius: 3
                    color: layoutPicture.layout === "master" ? Qt.rgba(Appearance.colors.colPrimary.r, Appearance.colors.colPrimary.g, Appearance.colors.colPrimary.b, 0.08) : Appearance.colors.colLayer3
                    border.width: 1
                    border.color: layoutPicture.layout === "master" ? Qt.rgba(Appearance.colors.colPrimary.r, Appearance.colors.colPrimary.g, Appearance.colors.colPrimary.b, 0.5) : Appearance.colors.colOutlineVariant
                    Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2
                        Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 4; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.35 }
                    }
                    Column { x: 7; y: 15; spacing: 4
                        Repeater { model: [38, 26, 42, 20, 36]
                            Rectangle { width: modelData; height: 5; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.22 }
                        }
                    }
                    StyledText { anchors { right: parent.right; bottom: parent.bottom; margins: 5 }
                        text: "M"; font.pixelSize: Appearance.font.pixelSize.small; color: Appearance.colors.colSubtext; opacity: 0.45 }
                }
                Rectangle {
                    x: parent.width * 0.57 + 3; y: 0
                    width: parent.width * 0.43 - 3; height: parent.height / 3 - 2
                    radius: 3; color: Appearance.colors.colLayer3
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                    Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2 }
                }
                Rectangle {
                    x: parent.width * 0.57 + 3; y: parent.height / 3 + 1
                    width: parent.width * 0.43 - 3; height: parent.height / 3 - 2
                    radius: 3; color: Appearance.colors.colLayer3
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                    Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2 }
                }
                Rectangle {
                    x: parent.width * 0.57 + 3; y: parent.height * 2 / 3 + 2
                    width: parent.width * 0.43 - 3; height: parent.height / 3 - 2
                    radius: 3; color: Appearance.colors.colLayer3
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                    Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2 }
                }
            }

            // Scrolling
            Item {
                visible: layoutPicture.layout === "scrolling"
                anchors.fill: parent
                clip: true
                Rectangle {
                    x: -18; y: 4; width: 24; height: parent.height - 8
                    radius: 3; opacity: 0.45; color: Appearance.colors.colLayer3
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                }
                Row {
                    x: 10; y: 0; width: parent.width - 14; height: parent.height; spacing: 4
                    Repeater {
                        model: 3
                        Rectangle {
                            width: (parent.width - 8) / 3; height: parent.height
                            radius: 3; color: Appearance.colors.colLayer3
                            border.width: 1; border.color: Appearance.colors.colOutlineVariant
                            Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2
                                Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 4; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.3 }
                            }
                            Column { x: 5; y: 14; spacing: 3
                                Repeater { model: [20, 14, 22, 12]
                                    Rectangle { width: modelData; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.22 }
                                }
                            }
                        }
                    }
                }
                Rectangle {
                    x: parent.width - 6; y: 4; width: 20; height: parent.height - 8
                    radius: 3; opacity: 0.5; color: Appearance.colors.colLayer3
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                }
                MaterialSymbol {
                    x: -2; anchors.verticalCenter: parent.verticalCenter
                    text: "chevron_left"; iconSize: 16; z: 3
                    color: layoutPicture.layout === "scrolling" ? Appearance.colors.colPrimary : Appearance.colors.colSubtext; opacity: 0.75
                }
                MaterialSymbol {
                    anchors.right: parent.right; anchors.rightMargin: -2
                    anchors.verticalCenter: parent.verticalCenter
                    text: "chevron_right"; iconSize: 16; z: 3
                    color: layoutPicture.layout === "scrolling" ? Appearance.colors.colPrimary : Appearance.colors.colSubtext; opacity: 0.75
                }
            }

            // Monocle
            Item {
                visible: layoutPicture.layout === "monocle"
                anchors.fill: parent
                Rectangle {
                    x: 10; y: 8; width: parent.width - 20; height: parent.height - 18
                    radius: 3; opacity: 0.38; color: Appearance.colors.colLayer3
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                }
                Rectangle {
                    x: 5; y: 4; width: parent.width - 10; height: parent.height - 10
                    radius: 3; opacity: 0.65; color: Appearance.colors.colLayer3
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                }
                Rectangle {
                    x: 0; y: 0; width: parent.width; height: parent.height
                    radius: 3; color: Appearance.colors.colLayer3
                    border.width: 1; border.color: Appearance.colors.colOutlineVariant
                    Rectangle { width: parent.width; height: 9; radius: 2; color: Appearance.colors.colLayer2
                        Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 4; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.35 }
                    }
                    Column { x: 8; y: 15; spacing: 4
                        Repeater { model: [55, 38, 60, 28, 50]
                            Rectangle { width: modelData; height: 5; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.22 }
                        }
                    }
                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom; anchors.bottomMargin: 6
                        spacing: 5
                        Repeater {
                            model: 4
                            Rectangle {
                                width: index === 0 ? 16 : 6; height: 4; radius: 2
                                color: index === 0 ? (layoutPicture.layout === "monocle" ? Appearance.colors.colPrimary : Appearance.colors.colSubtext) : Appearance.colors.colSubtext
                                opacity: index === 0 ? 0.85 : 0.3
                            }
                        }
                    }
                }
            }

            // Float — scattered windows at their own
            // sizes, overlapping rather than tiled.
            Item {
                visible: layoutPicture.layout === "float"
                anchors.fill: parent
                Repeater {
                    model: [
                        { fx: 0.02, fy: 0.10, fw: 0.46, fh: 0.52, n: "1" },
                        { fx: 0.40, fy: 0.00, fw: 0.40, fh: 0.44, n: "2" },
                        { fx: 0.22, fy: 0.46, fw: 0.44, fh: 0.50, n: "3" },
                        { fx: 0.62, fy: 0.38, fw: 0.36, fh: 0.46, n: "4" }
                    ]
                    Rectangle {
                        x: parent.width * modelData.fx
                        y: parent.height * modelData.fy
                        width: parent.width * modelData.fw
                        height: parent.height * modelData.fh
                        radius: 3
                        color: Appearance.colors.colLayer3
                        border.width: 1
                        border.color: Appearance.colors.colOutlineVariant
                        Rectangle {
                            width: parent.width; height: 9; radius: 2
                            color: Appearance.colors.colLayer2
                            Rectangle { x: 3; anchors.verticalCenter: parent.verticalCenter; width: 4; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.35 }
                        }
                        StyledText {
                            anchors { right: parent.right; bottom: parent.bottom; margins: 4 }
                            text: modelData.n
                            font.pixelSize: Appearance.font.pixelSize.small
                            color: Appearance.colors.colSubtext
                            opacity: 0.4
                        }
                    }
                }
            }
        }
    }

    // One workspace in the scrolling overview's strip: a whole desktop, with
    // the wallpaper, the bar and the dock, drawn at full size so it shrinks as
    // one piece the way the overview shrinks the real screen.
    component WorkspaceThumb : Item {
        id: thumb
        property Item wallpaperSource
        property int arrangement: 0
        property bool showWindows: true
        property string barShape: "float"
        property string dockShape: "float"
        clip: true

        ShaderEffectSource {
            anchors.fill: parent
            sourceItem: thumb.wallpaperSource
            hideSource: false
        }

        // The workspaces either side hold windows of their own, so the strip
        // reads as several desktops rather than one picture repeated.
        Repeater {
            model: thumb.showWindows ? [
                [[0.06, 0.12, 0.44, 0.68], [0.53, 0.12, 0.41, 0.68]],
                [[0.14, 0.16, 0.72, 0.62]],
                [[0.06, 0.12, 0.40, 0.68], [0.49, 0.12, 0.45, 0.32], [0.49, 0.48, 0.45, 0.32]]
            ][thumb.arrangement % 3] : []
            Rectangle {
                required property var modelData
                x: thumb.width * modelData[0]
                y: thumb.height * modelData[1]
                width: thumb.width * modelData[2]
                height: thumb.height * modelData[3]
                radius: 6
                color: Appearance.colors.colLayer3Base
                Rectangle {
                    width: parent.width
                    height: 14
                    topLeftRadius: 6
                    topRightRadius: 6
                    color: Appearance.colors.colLayer2Base
                }
            }
        }

        EdgeMount {
            edge: Appearance.sizes.barEdge
            BarPiece { shape: thumb.barShape }
        }
        EdgeMount {
            visible: Config.options.dock.enable
            edge: Appearance.sizes.dockEdge
            DockPiece { shape: thumb.dockShape }
        }
    }

    // What the top-left corner does, played over the first page's picture of
    // the desktop: the pointer goes into the corner, the corner answers the
    // way it is set to, and the desktop comes back. Nothing plays until a
    // corner setting is changed or asked to play.
    component HotCornerDemo : Item {
        id: demo
        property string trigger: "off"
        property string layout: "vertical"
        property Item wallpaperSource
        property int rows: 2
        property int columns: 5
        property string barShape: "float"
        property string dockShape: "float"

        property real cursorX: 0
        property real cursorY: 0
        property real cursorAlpha: 0
        property real rippleT: 0
        property real openT: 0

        function play() {
            timeline.stop();
            demo.openT = 0;
            demo.rippleT = 0;
            demo.cursorAlpha = 0;
            demo.cursorX = demo.width * 0.56;
            demo.cursorY = demo.height * 0.6;
            timeline.start();
        }

        SequentialAnimation {
            id: timeline
            NumberAnimation { target: demo; property: "cursorAlpha"; to: 1; duration: 160 }
            ParallelAnimation {
                NumberAnimation { target: demo; property: "cursorX"; to: 2; duration: 650; easing.type: Easing.InOutCubic }
                NumberAnimation { target: demo; property: "cursorY"; to: 2; duration: 650; easing.type: Easing.InOutCubic }
            }
            ParallelAnimation {
                NumberAnimation { target: demo; property: "rippleT"; from: 0; to: 1; duration: 450; easing.type: Easing.OutCubic }
                NumberAnimation {
                    target: demo; property: "openT"
                    to: demo.trigger === "off" ? 0 : 1
                    duration: demo.trigger === "off" ? 0 : 420
                    easing.type: Easing.OutCubic
                }
            }
            PauseAnimation { duration: 1700 }
            ParallelAnimation {
                NumberAnimation { target: demo; property: "openT"; to: 0; duration: 280; easing.type: Easing.InCubic }
                NumberAnimation { target: demo; property: "cursorAlpha"; to: 0; duration: 280 }
            }
        }

        // The desktop behind either overview, blurred out as it opens.
        WorkspaceThumb {
            id: desktopCopy
            anchors.fill: parent
            visible: false
            wallpaperSource: demo.wallpaperSource
            showWindows: false
            barShape: demo.barShape
            dockShape: demo.dockShape
        }
        // The left sidebar sliding in, for the corner set to open it.
        Rectangle {
            visible: demo.trigger === "sidebar" && demo.openT > 0
            y: 4
            x: 4 - (width + 4) * (1 - demo.openT)
            width: demo.width * 0.3
            height: demo.height - 8
            radius: 6
            color: Appearance.colors.colLayer1
            border.width: 1
            border.color: Appearance.colors.colOutlineVariant
        }

        FastBlur {
            anchors.fill: parent
            visible: (demo.trigger === "default" || demo.trigger === "scrolloverview") && demo.openT > 0
            source: desktopCopy
            radius: 64
            opacity: demo.openT
        }

        // ── The default overview, as the corner opens it: the workspace grid
        // alone at the top of the screen, with no search field, over the
        // desktop blurred and darkened. The dock is left standing sharp at its
        // edge, as it is on screen. ──
        Item {
            anchors.fill: parent
            visible: demo.trigger === "default" && demo.openT > 0

            Rectangle {
                anchors.fill: parent
                color: "black"
                opacity: 0.45 * demo.openT
            }
            EdgeMount {
                visible: Config.options.dock.enable
                edge: Appearance.sizes.dockEdge
                DockPiece { shape: demo.dockShape }
            }
        }
        Item {
            anchors.fill: parent
            visible: demo.trigger === "default" && demo.openT > 0
            opacity: demo.openT

            readonly property real tileW: demo.width * 0.9 / Math.max(demo.columns, demo.rows * demo.width / demo.height)
            readonly property real tileH: tileW * demo.height / demo.width
            readonly property real spacing: 3
            readonly property real gridTop: Appearance.sizes.barEdge === "top" ? demo.height * 0.1 : demo.height * 0.03

            Rectangle {
                id: gridPanel
                readonly property real pad: 5
                width: demo.columns * parent.tileW + (demo.columns - 1) * parent.spacing + 2 * pad
                height: demo.rows * parent.tileH + (demo.rows - 1) * parent.spacing + 2 * pad
                anchors.horizontalCenter: parent.horizontalCenter
                y: parent.gridTop - (1 - demo.openT) * 8
                scale: 0.94 + 0.06 * demo.openT
                radius: 8
                color: Appearance.colors.colBackgroundSurfaceContainer

                Grid {
                    x: gridPanel.pad
                    y: gridPanel.pad
                    columns: demo.columns
                    spacing: gridPanel.parent.spacing
                    Repeater {
                        model: demo.rows * demo.columns
                        Rectangle {
                            required property int index
                            width: gridPanel.parent.tileW
                            height: gridPanel.parent.tileH
                            radius: 4
                            color: Appearance.colors.colSurfaceContainerLow
                            border.width: index === 0 ? 2 : 0
                            border.color: Appearance.colors.colSecondary
                            StyledText {
                                anchors.centerIn: parent
                                text: index + 1
                                font.pixelSize: Math.max(8, parent.height * 0.45)
                                color: ColorUtils.transparentize(Appearance.colors.colOnLayer1, 0.8)
                            }
                            // A few workspaces hold windows, as they would.
                            Rectangle {
                                visible: index === 0 || index === 2 || index === 3
                                x: parent.width * 0.1; y: parent.height * 0.14
                                width: parent.width * (index === 2 ? 0.8 : 0.46); height: parent.height * 0.72
                                radius: 2
                                color: Appearance.colors.colLayer3Base
                            }
                            Rectangle {
                                visible: index === 0
                                x: parent.width * 0.6; y: parent.height * 0.14
                                width: parent.width * 0.3; height: parent.height * 0.72
                                radius: 2
                                color: Appearance.colors.colLayer3Base
                            }
                        }
                    }
                }
            }
        }

        // ── The scrolling overview: the screen shrinks to half into a strip of
        // workspaces. Behind it the whole desktop, bar and dock included, is
        // blurred right out. On screen the bar and the dock stay sharp, but
        // here they would only compete with the workspaces for attention. ──
        Item {
            id: strip
            anchors.fill: parent
            visible: demo.trigger === "scrolloverview" && demo.openT > 0
            readonly property bool vertical: demo.layout !== "horizontal"
            readonly property real s: 1 - 0.5 * demo.openT
            readonly property real gap: demo.width * 0.04 * demo.openT

            Repeater {
                model: [-1, 0, 1]
                WorkspaceThumb {
                    required property int modelData
                    width: demo.width
                    height: demo.height
                    scale: strip.s
                    x: strip.vertical ? 0 : modelData * (demo.width * strip.s + strip.gap)
                    y: strip.vertical ? modelData * (demo.height * strip.s + strip.gap) : 0
                    // The one in the middle is the desktop already on screen, so
                    // it starts identical to it and simply shrinks.
                    opacity: modelData === 0 ? 1 : demo.openT
                    wallpaperSource: demo.wallpaperSource
                    arrangement: modelData + 1
                    showWindows: modelData !== 0
                    barShape: demo.barShape
                    dockShape: demo.dockShape
                }
            }
        }
    }

    // The pointer and the corner's ripple, drawn over the demonstration they
    // belong to so whatever opens never hides them.
    component HotCornerPointer : Item {
        id: pointer
        required property HotCornerDemo demo

        // Where the corner fires.
        Rectangle {
            readonly property real size: 130 * pointer.demo.rippleT
            x: -size / 2
            y: -size / 2
            width: size
            height: size
            radius: size / 2
            color: pointer.demo.trigger === "off" ? Appearance.colors.colSubtext : Appearance.colors.colPrimary
            opacity: (1 - pointer.demo.rippleT) * 0.85 * pointer.demo.cursorAlpha
        }

        PointerShape {
            x: pointer.demo.cursorX
            y: pointer.demo.cursorY
            opacity: pointer.demo.cursorAlpha
        }
    }

    // The pointer, drawn rather than taken from the icon font.
    component PointerShape : Shape {
        width: 13
        height: 20
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            fillColor: "white"
            strokeColor: "black"
            strokeWidth: 1.2
            joinStyle: ShapePath.RoundJoin
            startX: 0; startY: 0
            PathLine { x: 0; y: 16 }
            PathLine { x: 4; y: 12.5 }
            PathLine { x: 7; y: 19 }
            PathLine { x: 9.5; y: 18 }
            PathLine { x: 6.5; y: 11.5 }
            PathLine { x: 11.5; y: 11.5 }
            PathLine { x: 0; y: 0 }
        }
    }

    // ── Picture pages ───────────────────────────────────────────────────
    // A wallpaper drawn in the theme's own tones, for the pictures to fall
    // back on while the real one has no still to show.
    component DrawnWallpaper : Item {
        id: paper
        LinearGradient {
            anchors.fill: parent
            start: Qt.point(0, 0)
            end: Qt.point(width, height)
            gradient: Gradient {
                GradientStop { position: 0; color: Appearance.m3colors.m3secondaryContainer }
                GradientStop { position: 1; color: Appearance.m3colors.m3primaryContainer }
            }
        }
        Rectangle {
            width: paper.height * 0.95
            height: width
            radius: width / 2
            x: -width * 0.32
            y: paper.height * 0.42
            color: Appearance.m3colors.m3tertiaryContainer
        }
        Rectangle {
            width: paper.width * 0.78
            height: paper.height * 0.2
            radius: height / 2
            x: paper.width * 0.4
            y: paper.height * 0.12
            rotation: -30
            color: Appearance.colors.colPrimary
            opacity: 0.55
        }
        Rectangle {
            width: paper.height * 0.28
            height: width
            radius: width / 2
            x: paper.width * 0.34
            y: paper.height * 0.2
            color: Appearance.m3colors.m3tertiary
            opacity: 0.6
        }
    }

    // The frame a page's picture sits in: the look Settings → Layouts gives a
    // picked card, around a rounded screen with the wallpaper on it. What a
    // page puts inside lands on that screen, above the wallpaper.
    component DesktopFrame : Rectangle {
        id: frame
        default property alias content: canvasItem.data
        property alias canvas: canvasItem
        property alias wallpaper: paperItem

        radius: Appearance.rounding.normal
        color: Qt.rgba(Appearance.colors.colPrimary.r, Appearance.colors.colPrimary.g, Appearance.colors.colPrimary.b, 0.1)
        border.width: 2
        border.color: Appearance.colors.colPrimary

        Item {
            id: canvasItem
            anchors.fill: parent
            anchors.margins: frame.border.width
            layer.enabled: true
            layer.smooth: true
            layer.effect: OpacityMask {
                maskSource: Rectangle {
                    width: canvasItem.width
                    height: canvasItem.height
                    radius: frame.radius - frame.border.width
                }
            }

            Item {
                id: paperItem
                anchors.fill: parent
                DrawnWallpaper {
                    anchors.fill: parent
                }
                // The wallpaper actually set, over the drawn one, which stays
                // in view while the thumbnail is made. A video shows its first
                // frame.
                ThumbnailImage {
                    anchors.fill: parent
                    fillMode: Image.PreserveAspectCrop
                    sourcePath: Config.options.background.wallpaperPath
                    sourceSize: Images.wallpaperPreviewSourceSize
                }
            }
        }
    }

    // ── Bar choice card ─────────────────────────────────────────────────────
    // Half the page for each kind of bar, with what it does under its picture.
    component BarChoiceTile : MouseArea {
        id: choice
        required property string label
        required property string description
        required property bool selected
        default property alias preview: previewSlot.data

        signal picked()

        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredWidth: 1
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: choice.picked()

        PickFrame {
            anchors.fill: parent
            radius: Appearance.rounding.normal
            selected: choice.selected
            hovered: choice.containsMouse

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 14
                spacing: 12

                Item {
                    id: previewSlot
                    Layout.fillWidth: true
                    Layout.preferredHeight: width * 9 / 16
                }
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    ColumnLayout {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 10
                        RowLayout {
                            Layout.alignment: Qt.AlignHCenter
                            spacing: 8
                            RadioMark { selected: choice.selected }
                            StyledText {
                                text: choice.label
                                font.pixelSize: Appearance.font.pixelSize.large
                                font.weight: Font.Medium
                                color: Appearance.colors.colOnLayer1
                            }
                        }
                        StyledText {
                            Layout.fillWidth: true
                            // Room for three lines, so the two radios stay level when
                            // one description runs longer.
                            Layout.minimumHeight: font.pixelSize * 4.5
                            verticalAlignment: Text.AlignTop
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.Wrap
                            color: Appearance.colors.colSubtext
                            text: choice.description
                        }
                    }
                }
            }
        }
    }

    component IsleSideButton : Rectangle {
        required property IslandPiece isle
        required property string symbol
        Layout.preferredWidth: 36 * isle.unit
        Layout.fillHeight: true
        radius: 10 * isle.unit
        color: isle.raised
        MaterialSymbol {
            anchors.centerIn: parent
            text: parent.symbol
            iconSize: 8
            color: parent.isle.ink
        }
    }

    component IsleArrow : Rectangle {
        required property IslandPiece isle
        required property string symbol
        property bool pointed: false
        readonly property bool pressed: pointed && isle.arrowPressed
        Layout.preferredWidth: 28 * isle.unit
        Layout.preferredHeight: 28 * isle.unit
        radius: 8 * isle.unit
        color: pressed ? isle.accent : (pointed ? isle.row : "transparent")
        scale: pressed ? 0.88 : 1
        Behavior on color { ColorAnimation { duration: 90 } }
        Behavior on scale { NumberAnimation { duration: 90 } }
        MaterialSymbol {
            anchors.centerIn: parent
            text: parent.symbol
            iconSize: 10
            color: parent.pressed ? Appearance.colors.colOnPrimary : parent.isle.ink
        }
    }

    component PointerMove : ParallelAnimation {
        id: move
        required property CardBarChoice demo
        required property real toX
        required property real toY
        property int moveTime: 600
        NumberAnimation { target: move.demo; property: "cursorX"; to: move.toX; duration: move.moveTime; easing.type: Easing.InOutCubic }
        NumberAnimation { target: move.demo; property: "cursorY"; to: move.toY; duration: move.moveTime; easing.type: Easing.InOutCubic }
    }

    component CardBarChoice : Item {
        id: cardBarChoice

        // Pointer and Island state for the looping demo, the pointer in shares
        // of the picture so it holds at any size.
        readonly property real restX: 0.74
        readonly property real restY: 0.7
        property real cursorX: restX
        property real cursorY: restY
        property bool demoExpanded: false
        property int demoPanel: 0
        property bool demoPointedArrow: false
        property bool demoArrowPressed: false

        SequentialAnimation {
            loops: Animation.Infinite
            running: cardBarChoice.visible
            onStopped: {
                cardBarChoice.demoExpanded = false;
                cardBarChoice.demoPanel = 0;
                cardBarChoice.demoPointedArrow = false;
                cardBarChoice.demoArrowPressed = false;
                cardBarChoice.cursorX = cardBarChoice.restX;
                cardBarChoice.cursorY = cardBarChoice.restY;
            }
            PauseAnimation { duration: 700 }
            PointerMove { demo: cardBarChoice; toX: 0.47; toY: 0.03; moveTime: 700 }
            ScriptAction { script: cardBarChoice.demoExpanded = true }
            PauseAnimation { duration: 1100 }
            PointerMove {
                demo: cardBarChoice
                toX: islandStage.islandNextArrow.x / islandStage.width
                toY: islandStage.islandNextArrow.y / islandStage.height
            }
            ScriptAction { script: cardBarChoice.demoPointedArrow = true }
            PauseAnimation { duration: 300 }
            ScriptAction { script: cardBarChoice.demoArrowPressed = true }
            PauseAnimation { duration: 170 }
            ScriptAction {
                script: {
                    cardBarChoice.demoArrowPressed = false;
                    cardBarChoice.demoPanel = 1;
                }
            }
            PauseAnimation { duration: 1500 }
            ScriptAction { script: cardBarChoice.demoArrowPressed = true }
            PauseAnimation { duration: 170 }
            ScriptAction {
                script: {
                    cardBarChoice.demoArrowPressed = false;
                    cardBarChoice.demoPanel = 2;
                }
            }
            PauseAnimation { duration: 1700 }
            ScriptAction { script: cardBarChoice.demoPointedArrow = false }
            PointerMove { demo: cardBarChoice; toX: cardBarChoice.restX; toY: cardBarChoice.restY; moveTime: 650 }
            PauseAnimation { duration: 450 }
            ScriptAction { script: cardBarChoice.demoExpanded = false }
            PauseAnimation { duration: 320 }
            ScriptAction { script: cardBarChoice.demoPanel = 0 }
            PauseAnimation { duration: 700 }
        }

        RowLayout {
            anchors.fill: parent
            anchors.margins: 24
            spacing: 16

            BarChoiceTile {
                label: Translation.tr("Traditional bar")
                description: Translation.tr("A bar along the edge of your screen, with your workspaces, clock, media, system tray and quick controls always in view")
                selected: !Appearance.sizes.barIsIsland
                onPicked: root.applyBarMode("bar")

                BarDockStage {
                    anchors.fill: parent
                    border.width: 1
                    border.color: Appearance.colors.colOutlineVariant
                    blur: root.layerBlur
                    island: false
                    barEdge: "top"
                    dockEdge: "bottom"
                    barShape: root.barDockStyle || "float"
                    dockShape: barShape
                }
            }

            BarChoiceTile {
                label: Translation.tr("Dynamic Island")
                description: Translation.tr("A small island that stays out of your way. Hover over it and it opens into panels for system controls, media, notifications, your calendar and more")
                selected: Appearance.sizes.barIsIsland
                onPicked: root.applyBarMode("island")

                BarDockStage {
                    id: islandStage
                    anchors.fill: parent
                    border.width: 1
                    border.color: Appearance.colors.colOutlineVariant
                    blur: root.layerBlur
                    island: true
                    barEdge: "top"
                    dockEdge: "bottom"
                    dockShape: Appearance.sizes.islandShape
                    islandExpanded: cardBarChoice.demoExpanded
                    islandPanel: cardBarChoice.demoPanel
                    islandPointedArrow: cardBarChoice.demoPointedArrow
                    islandArrowPressed: cardBarChoice.demoArrowPressed

                    PointerShape {
                        x: cardBarChoice.cursorX * islandStage.width
                        y: cardBarChoice.cursorY * islandStage.height
                        scale: cardBarChoice.demoArrowPressed ? 0.68 : 0.8
                        transformOrigin: Item.TopLeft
                        Behavior on scale { NumberAnimation { duration: 90 } }
                    }
                }
            }
        }
    }

    // ── Style card ──────────────────────────────────────────────────────────
    // Carries a bar or a dock drawn along the top of its own box and turns the
    // box to the edge the piece belongs on, so each piece is drawn once and
    // read at any of the four. A new edge is reached by sliding off the old
    // one and back in at the new, the way a panel moves.
    component EdgeMount : Item {
        id: mount
        required property string edge
        property string shownEdge: ""
        property real retract: 0

        readonly property bool sideways: mount.shownEdge === "left" || mount.shownEdge === "right"
        // Bottom and left are mirrored as well as turned, so the start of the
        // bar, where its workspaces sit, lands at the left or the top the way
        // it does on screen.
        readonly property bool mirrored: mount.shownEdge === "bottom" || mount.shownEdge === "left"
        readonly property real angle: ({ top: 0, right: 90, bottom: 180, left: 270 })[mount.shownEdge] ?? 0

        width: mount.sideways ? parent.height : parent.width
        height: mount.sideways ? parent.width : parent.height
        x: (parent.width - width) / 2
        y: (parent.height - height) / 2
        transform: [
            Scale {
                origin.x: mount.width / 2
                origin.y: mount.height / 2
                xScale: mount.mirrored ? -1 : 1
            },
            Rotation {
                origin.x: mount.width / 2
                origin.y: mount.height / 2
                angle: mount.angle
            }
        ]

        Component.onCompleted: mount.shownEdge = mount.edge
        onEdgeChanged: {
            if (mount.shownEdge !== "" && mount.edge !== mount.shownEdge)
                move.restart();
        }
        SequentialAnimation {
            id: move
            NumberAnimation {
                target: mount; property: "retract"; to: 1
                duration: 170
                easing.type: Easing.InCubic
            }
            ScriptAction { script: mount.shownEdge = mount.edge }
            NumberAnimation {
                target: mount; property: "retract"; to: 0
                duration: 280
                easing.type: Easing.OutCubic
            }
        }
    }

    // The swoops a notched piece curves back into its edge with, one at each
    // end of it.
    component NotchSwoops : Item {
        id: swoops
        required property Item piece
        property real edgeY: 0
        property real size: 10
        property color color
        Repeater {
            model: 2
            RoundCorner {
                required property int index
                implicitSize: swoops.size
                color: swoops.color
                y: swoops.edgeY
                x: index === 0 ? swoops.piece.x - implicitSize : swoops.piece.x + swoops.piece.width
                corner: index === 0 ? RoundCorner.CornerEnum.TopRight : RoundCorner.CornerEnum.TopLeft
            }
        }
    }

    // The bar along the top of its box, in any of the shapes the style page
    // offers, filled with the color and see-through the real bar is drawn
    // with. Plain white when it only stands in for the blur's mask. Moving
    // between shapes morphs one into the other rather than swapping them.
    component BarPiece : Item {
        id: bar
        property string shape: "float"
        property real retract: 0
        property bool maskOnly: false
        anchors.fill: parent

        readonly property real thick: 20
        // The Hug bar's two curves as the real bar draws them: the screen's
        // rounding, taken as a share of the bar's height.
        readonly property real hugRadius: bar.thick * Appearance.rounding.screenRounding / Appearance.sizes.baseBarHeight
        property real gap: bar.shape === "float" ? 8 : 0
        property real inset: bar.shape === "notch" ? bar.width * 0.14 : (bar.shape === "float" ? 8 : 0)
        property real edgeRadius: bar.shape === "float" ? 10 : 0
        property real farRadius: (bar.shape === "rect" || bar.shape === "hug") ? 0 : 10
        property real swoop: bar.shape === "notch" ? 1 : 0
        property real hug: bar.shape === "hug" ? 1 : 0
        Behavior on gap { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        Behavior on inset { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        Behavior on edgeRadius { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        Behavior on farRadius { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        Behavior on swoop { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        Behavior on hug { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

        // How far the piece has slid off its edge while it moves to another.
        readonly property real slide: bar.retract * (bar.thick + bar.gap + bar.hugRadius * bar.hug + 12)
        readonly property bool drawn: Config.options.bar.showBackground
        readonly property color fill: bar.maskOnly ? "white" : Appearance.colors.colBarBackground
        readonly property color markColor: ColorUtils.transparentize(Appearance.barStripContent.colOnLayer0, 0.45)

        Item {
            id: barBox
            x: bar.inset
            y: bar.gap - bar.slide
            width: bar.width - 2 * bar.inset
            height: bar.thick

            RectangularShadow {
                anchors.fill: parent
                // Float and Notch cast one, as on screen, and the strips that
                // run the whole edge do not.
                visible: !bar.maskOnly && bar.drawn && Config.options.bar.floatStyleShadow
                    && (bar.shape === "float" || bar.shape === "notch")
                radius: bar.farRadius
                blur: 8
                offset: Qt.vector2d(0, 1)
                color: Appearance.colors.colBarShadow
            }
            Rectangle {
                anchors.fill: parent
                visible: bar.drawn
                color: bar.fill
                topLeftRadius: bar.edgeRadius
                topRightRadius: bar.edgeRadius
                bottomLeftRadius: bar.farRadius
                bottomRightRadius: bar.farRadius
            }

            // Workspaces at the start, the clock in the middle, the tray at
            // the end, where the real bar keeps them.
            Row {
                visible: !bar.maskOnly
                x: Math.max(10, bar.farRadius)
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4
                Rectangle { width: 16; height: 6; radius: 3; color: Appearance.barStripContent.colPrimary }
                Repeater {
                    model: 3
                    Rectangle { width: 6; height: 6; radius: 3; color: bar.markColor }
                }
            }
            Row {
                visible: !bar.maskOnly
                anchors.centerIn: parent
                spacing: 4
                Rectangle { width: 20; height: 5; radius: 2.5; color: bar.markColor }
                Rectangle { width: 12; height: 5; radius: 2.5; color: bar.markColor }
            }
            Row {
                visible: !bar.maskOnly
                anchors.right: parent.right
                anchors.rightMargin: Math.max(10, bar.farRadius)
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4
                Repeater {
                    model: 3
                    Rectangle { width: 6; height: 6; radius: 3; color: bar.markColor }
                }
            }
        }

        NotchSwoops {
            piece: barBox
            edgeY: -bar.slide
            visible: bar.drawn
            opacity: bar.swoop
            color: bar.fill
        }

        // Hug rounds the desktop's corners where each end of the bar meets
        // it. They grow out of the bar's ends rather than fading in, so moving
        // to or from Hug reads as the same bar changing shape.
        Repeater {
            model: 2
            RoundCorner {
                required property int index
                implicitSize: Math.round(bar.hugRadius * bar.hug)
                visible: bar.drawn && implicitSize > 0
                color: bar.fill
                y: barBox.y + barBox.height
                x: index === 0 ? barBox.x : barBox.x + barBox.width - implicitSize
                corner: index === 0 ? RoundCorner.CornerEnum.TopLeft : RoundCorner.CornerEnum.TopRight
            }
        }
    }

    // The dock along the top of its box, the same way the bar is drawn.
    component DockPiece : Item {
        id: dock
        property string shape: "float"
        property real retract: 0
        property bool maskOnly: false
        anchors.fill: parent

        readonly property real thick: 30
        // Hug stretches the body out to both ends of its edge, and the rest
        // keep it to the middle.
        readonly property real restSpan: Math.min(dock.width * 0.54, 250)
        readonly property real span: dock.restSpan + (dock.width - dock.restSpan) * dock.hug
        // The notched dock's two curves as the real dock draws them, taken as
        // shares of its body's height: a long sweep leaving the edge, and a
        // body turned generously enough to meet it.
        readonly property real realBodyHeight: Math.max(1, Appearance.sizes.dockHeight - Appearance.sizes.elevationMargin)
        readonly property real notchFlare: dock.thick
            * Math.min(Appearance.rounding.dock, Appearance.rounding.dockFlareFit) / dock.realBodyHeight
        readonly property real notchCorner: dock.thick * Appearance.rounding.dockBody / dock.realBodyHeight
        // The Hug dock's two curves are the screen's rounding, the same share
        // of its body as the Hug bar's are of the bar.
        readonly property real hugRadius: dock.thick * Appearance.rounding.dockSpanCorner / dock.realBodyHeight
        property real gap: dock.shape === "float" ? 9 : 0
        property real edgeRadius: dock.shape === "float" ? 11 : 0
        property real farRadius: (dock.shape === "rect" || dock.shape === "hug") ? 0
            : (dock.shape === "notch" ? dock.notchCorner : 11)
        property real swoop: dock.shape === "notch" ? 1 : 0
        property real hug: dock.shape === "hug" ? 1 : 0
        Behavior on gap { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        Behavior on edgeRadius { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        Behavior on farRadius { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        Behavior on swoop { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        Behavior on hug { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        // Set down on the edge, the body reaches a pixel past it so the outline
        // it draws along the screen's own edge falls outside the picture.
        readonly property real edgeTuck: dock.shape === "float" ? 0 : 1

        readonly property real slide: dock.retract * (dock.thick + dock.gap + dock.hugRadius * dock.hug + 12)
        readonly property bool drawn: Config.options.dock.showBackground
        readonly property color fill: dock.maskOnly ? "white" : Appearance.colors.colDockBackground

        Item {
            id: dockBox
            x: (dock.width - dock.span) / 2
            y: dock.gap - dock.slide
            width: dock.span
            height: dock.thick

            Rectangle {
                y: -dock.edgeTuck
                width: parent.width
                height: parent.height + dock.edgeTuck
                visible: dock.drawn && opacity > 0
                opacity: Math.max(0, 1 - dock.swoop - dock.hug)
                color: dock.fill
                topLeftRadius: dock.edgeRadius
                topRightRadius: dock.edgeRadius
                bottomLeftRadius: dock.farRadius
                bottomRightRadius: dock.farRadius
                border.width: dock.maskOnly ? 0 : 1
                border.color: Appearance.colors.colDockBackgroundBorder
            }
            Row {
                visible: !dock.maskOnly
                anchors.centerIn: parent
                spacing: 7
                Repeater {
                    model: [Appearance.colors.colPrimary, Appearance.m3colors.m3tertiary,
                            Appearance.m3colors.m3secondary, Appearance.m3colors.m3primaryContainer,
                            Appearance.m3colors.m3tertiaryContainer]
                    Rectangle {
                        required property color modelData
                        width: 16; height: 16; radius: 5
                        color: modelData
                    }
                }
            }
        }

        // The notched dock as one outline rather than a body with a curve hung
        // at each end: the sweep leaving the edge turns straight into the
        // corner above it, so there is no seam where two pieces meet and no
        // sliver of either standing proud of the other. The two curves keep
        // the real dock's sizes and meet where their slopes match.
        Shape {
            id: notchOutline
            // Under the dock's contents, where the body it stands in for sits.
            z: -1
            visible: dock.drawn && dock.swoop > 0
            opacity: dock.swoop
            preferredRendererType: Shape.CurveRenderer

            readonly property real bx: dockBox.x
            readonly property real by: dockBox.y
            readonly property real w: dock.span
            readonly property real h: dock.thick
            readonly property real rf: dock.notchFlare
            readonly property real rb: dock.notchCorner
            // How far each curve turns before handing over to the other. When
            // the two together fall short of the height, they turn all the way
            // and a straight stretch of side makes up the rest.
            readonly property real turn: Math.acos(Math.max(0, 1 - h / Math.max(1, rf + rb)))
            readonly property real reachF: rf * Math.sin(turn)
            readonly property real reachB: rb * Math.sin(turn)
            readonly property real handover: rf * (1 - Math.cos(turn))
            readonly property real side: Math.max(0, h - (rf + rb))

            ShapePath {
                fillColor: dock.fill
                strokeColor: dock.maskOnly ? "transparent" : Appearance.colors.colDockBackgroundBorder
                strokeWidth: dock.maskOnly ? 0 : 1
                joinStyle: ShapePath.RoundJoin
                // Starts a pixel past the edge so the outline along the screen's
                // own edge falls outside the picture.
                startX: notchOutline.bx - notchOutline.reachF
                startY: notchOutline.by - 1
                PathLine { x: notchOutline.bx - notchOutline.reachF; y: notchOutline.by }
                PathArc {
                    x: notchOutline.bx; y: notchOutline.by + notchOutline.handover
                    radiusX: notchOutline.rf; radiusY: notchOutline.rf
                    direction: PathArc.Clockwise
                }
                PathLine { x: notchOutline.bx; y: notchOutline.by + notchOutline.handover + notchOutline.side }
                PathArc {
                    x: notchOutline.bx + notchOutline.reachB; y: notchOutline.by + notchOutline.h
                    radiusX: notchOutline.rb; radiusY: notchOutline.rb
                    direction: PathArc.Counterclockwise
                }
                PathLine { x: notchOutline.bx + notchOutline.w - notchOutline.reachB; y: notchOutline.by + notchOutline.h }
                PathArc {
                    x: notchOutline.bx + notchOutline.w; y: notchOutline.by + notchOutline.handover + notchOutline.side
                    radiusX: notchOutline.rb; radiusY: notchOutline.rb
                    direction: PathArc.Counterclockwise
                }
                PathLine { x: notchOutline.bx + notchOutline.w; y: notchOutline.by + notchOutline.handover }
                PathArc {
                    x: notchOutline.bx + notchOutline.w + notchOutline.reachF; y: notchOutline.by
                    radiusX: notchOutline.rf; radiusY: notchOutline.rf
                    direction: PathArc.Clockwise
                }
                PathLine { x: notchOutline.bx + notchOutline.w + notchOutline.reachF; y: notchOutline.by - 1 }
                PathLine { x: notchOutline.bx - notchOutline.reachF; y: notchOutline.by - 1 }
            }
        }

        // The Hug dock the way the real one is drawn: the strip and the curve
        // at each end as one outline, lined only along the side facing the
        // desktop and round both curves. The strip's ends and the edge it
        // lies on are the screen's own and carry no line.
        Shape {
            id: hugOutline
            z: -1
            visible: dock.drawn && dock.hug > 0
            opacity: dock.hug
            preferredRendererType: Shape.CurveRenderer

            readonly property real bx: dockBox.x
            readonly property real by: dockBox.y
            readonly property real w: dock.span
            readonly property real h: dock.thick
            readonly property real r: dock.hugRadius * dock.hug

            ShapePath {
                fillColor: dock.fill
                strokeWidth: -1
                strokeColor: "transparent"
                // A pixel past the ends and the edge, so no seam of the
                // background shows along the screen's own sides.
                startX: hugOutline.bx - 1
                startY: hugOutline.by - 1
                PathLine { x: hugOutline.bx - 1; y: hugOutline.by + hugOutline.h + hugOutline.r }
                PathLine { x: hugOutline.bx; y: hugOutline.by + hugOutline.h + hugOutline.r }
                PathArc {
                    x: hugOutline.bx + hugOutline.r; y: hugOutline.by + hugOutline.h
                    radiusX: hugOutline.r; radiusY: hugOutline.r
                    direction: PathArc.Clockwise
                }
                PathLine { x: hugOutline.bx + hugOutline.w - hugOutline.r; y: hugOutline.by + hugOutline.h }
                PathArc {
                    x: hugOutline.bx + hugOutline.w; y: hugOutline.by + hugOutline.h + hugOutline.r
                    radiusX: hugOutline.r; radiusY: hugOutline.r
                    direction: PathArc.Clockwise
                }
                PathLine { x: hugOutline.bx + hugOutline.w + 1; y: hugOutline.by + hugOutline.h + hugOutline.r }
                PathLine { x: hugOutline.bx + hugOutline.w + 1; y: hugOutline.by - 1 }
                PathLine { x: hugOutline.bx - 1; y: hugOutline.by - 1 }
            }
            ShapePath {
                fillColor: "transparent"
                strokeColor: dock.maskOnly ? "transparent" : Appearance.colors.colDockBackgroundBorder
                strokeWidth: dock.maskOnly ? 0 : 1
                capStyle: ShapePath.FlatCap
                startX: hugOutline.bx
                startY: hugOutline.by + hugOutline.h + hugOutline.r
                PathArc {
                    x: hugOutline.bx + hugOutline.r; y: hugOutline.by + hugOutline.h
                    radiusX: hugOutline.r; radiusY: hugOutline.r
                    direction: PathArc.Clockwise
                }
                PathLine { x: hugOutline.bx + hugOutline.w - hugOutline.r; y: hugOutline.by + hugOutline.h }
                PathArc {
                    x: hugOutline.bx + hugOutline.w; y: hugOutline.by + hugOutline.h + hugOutline.r
                    radiusX: hugOutline.r; radiusY: hugOutline.r
                    direction: PathArc.Clockwise
                }
            }
        }
    }

    // The style page's picture: the bar and the dock where they are, in the
    // shape, color and see-through they have right now, on the same desktop
    // the windows page draws. The blur behind them is the wallpaper's, cut to
    // their outline, the way the compositor frosts a layer.
    component BarDockStage : DesktopFrame {
        id: bds
        property bool blur: true
        property bool island: Appearance.sizes.barIsIsland
        property bool islandExpanded: false
        property int islandPanel: 0
        property bool islandPointedArrow: false
        readonly property point islandNextArrow: islandDrawn.nextArrow
        property bool islandArrowPressed: false
        property string barEdge: Appearance.sizes.barEdge
        property string dockEdge: Appearance.sizes.dockEdge

        // Named the way Settings names them, so the dock's stored "hug" is the
        // notch and its "span" is Hug. Anything else is drawn as rect, as the
        // bar and the dock themselves draw it.
        property string barShape: root.barDockStyle || "rect"
        property string dockShape: ({ float: "float", overview: "float", hug: "notch", span: "hug" })[Config.options.dock.cornerStyle] ?? "rect"
        readonly property bool dockShown: Config.options.dock.enable

        Item {
            id: pieceShapes
            anchors.fill: parent
            visible: false
            EdgeMount {
                edge: bds.barEdge
                BarPiece { visible: !bds.island; shape: bds.barShape; retract: parent.retract; maskOnly: true }
                IslandPiece {
                    visible: bds.island
                    shape: Appearance.sizes.islandShape
                    retract: parent.retract
                    expanded: bds.islandExpanded
                    maskOnly: true
                }
            }
            EdgeMount {
                visible: bds.dockShown
                edge: bds.dockEdge
                DockPiece { shape: bds.dockShape; retract: parent.retract; maskOnly: true }
            }
        }
        FastBlur {
            id: paperBlur
            anchors.fill: parent
            source: bds.wallpaper
            radius: 48
            cached: true
            visible: false
        }
        OpacityMask {
            anchors.fill: parent
            visible: bds.blur
            source: paperBlur
            maskSource: pieceShapes
        }

        EdgeMount {
            edge: bds.barEdge
            BarPiece { visible: !bds.island; shape: bds.barShape; retract: parent.retract }
            IslandPiece {
                id: islandDrawn
                visible: bds.island
                shape: Appearance.sizes.islandShape
                retract: parent.retract
                expanded: bds.islandExpanded
                panel: bds.islandPanel
                pointedArrow: bds.islandPointedArrow
                arrowPressed: bds.islandArrowPressed
            }
        }
        EdgeMount {
            visible: bds.dockShown
            edge: bds.dockEdge
            DockPiece { shape: bds.dockShape; retract: parent.retract }
        }
    }

    // The Dynamic Island along the top of its box, in the shapes Settings offers.
    // Open, it shows one of two panels under its tabs, growing the way the real
    // one does.
    component IslandPiece : Item {
        id: isle
        property string shape: "notch"
        property real retract: 0
        property bool maskOnly: false
        property bool expanded: false
        property int panel: 0
        // Whether the demo's pointer is on the next arrow, and clicking it.
        property bool pointedArrow: false
        property bool arrowPressed: false
        anchors.fill: parent

        readonly property real thick: 20
        readonly property real expandedWidth: isle.width * 0.36
        // Open, everything is the real Island's own measurements at this scale.
        readonly property real unit: isle.expandedWidth / 472
        readonly property real expandedHeight: 286 * isle.unit
        // Where the demo's pointer clicks.
        readonly property point nextArrow: Qt.point((isle.width + isle.expandedWidth) / 2 - 78 * isle.unit, isle.gap + 34 * isle.unit)
        readonly property real slide: isle.retract * (isle.thick + isle.gap + 12)
        property real gap: isle.shape === "float" ? 8 : 0
        property real edgeRadius: isle.shape === "float" ? 10 : 0
        property real farRadius: isle.shape === "rect" ? 0 : 10
        property real swoop: isle.shape === "notch" ? 1 : 0
        Behavior on gap { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        Behavior on edgeRadius { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        Behavior on farRadius { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
        Behavior on swoop { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

        readonly property color fill: isle.maskOnly ? "white" : Appearance.colors.colBarBackground
        readonly property color ink: Appearance.islandContent.colOnLayer0
        readonly property color raised: Appearance.surfaces.raised
        readonly property color row: Appearance.surfaces.row
        readonly property color mark: ColorUtils.transparentize(isle.ink, 0.45)
        readonly property color accent: Appearance.islandContent.colPrimary

        Item {
            id: isleBox
            anchors.horizontalCenter: parent.horizontalCenter
            y: isle.gap - isle.slide
            width: isle.expanded ? isle.expandedWidth : 92
            height: isle.expanded ? isle.expandedHeight : isle.thick
            Behavior on width { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
            Behavior on height { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }

            RectangularShadow {
                anchors.fill: parent
                visible: !isle.maskOnly && isle.shape === "float" && Config.options.bar.floatStyleShadow
                radius: isle.farRadius
                blur: 8
                offset: Qt.vector2d(0, 1)
                color: Appearance.colors.colBarShadow
            }
            Rectangle {
                anchors.fill: parent
                color: isle.fill
                topLeftRadius: isle.edgeRadius
                topRightRadius: isle.edgeRadius
                bottomLeftRadius: isle.farRadius
                bottomRightRadius: isle.farRadius
            }

            // The clock it rests on.
            Row {
                visible: !isle.maskOnly
                anchors.centerIn: parent
                spacing: 4
                opacity: isle.expanded ? 0 : 1
                Behavior on opacity { NumberAnimation { duration: 150 } }
                Rectangle { width: 22; height: 5; radius: 2.5; color: isle.mark }
                Rectangle { width: 12; height: 5; radius: 2.5; color: isle.mark }
            }

            // Held at full size and clipped by the box, so the morph reveals the
            // contents rather than squeezing them.
            Item {
                visible: !isle.maskOnly
                anchors.fill: parent
                clip: true
                opacity: isle.expanded ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 120 } }

                Item {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 16 * isle.unit
                    width: isle.expandedWidth - 32 * isle.unit
                    height: isle.expandedHeight - 32 * isle.unit

                    // The real Island's navigation row: a sidebar button at each end, and
                    // between them the arrows either side of the current panel's name.
                    RowLayout {
                        id: isleNav
                        anchors { left: parent.left; right: parent.right; top: parent.top }
                        height: 36 * isle.unit
                        spacing: 8 * isle.unit
                        IsleSideButton { isle: isle; symbol: "left_panel_open" }
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 12 * isle.unit
                            color: isle.raised
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 4 * isle.unit
                                anchors.rightMargin: 4 * isle.unit
                                spacing: 4 * isle.unit
                                IsleArrow { isle: isle; symbol: "chevron_left" }
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 28 * isle.unit
                                    radius: 8 * isle.unit
                                    color: isle.row
                                    Row {
                                        anchors.centerIn: parent
                                        anchors.verticalCenterOffset: 1
                                        spacing: 2
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: ["tune", "music_note", "notifications"][isle.panel]
                                            iconSize: 7
                                            color: isle.accent
                                        }
                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: [Translation.tr("System"), Translation.tr("Media"), Translation.tr("Notifications")][isle.panel]
                                            font.pixelSize: 7
                                            font.weight: Font.DemiBold
                                            color: isle.ink
                                        }
                                    }
                                }
                                IsleArrow { isle: isle; symbol: "chevron_right"; pointed: isle.pointedArrow }
                            }
                        }
                        IsleSideButton { isle: isle; symbol: "right_panel_open" }
                    }

                    // System: four tiles over the volume and microphone sliders and
                    // the tray, drawn in the proportions the real panel has.
                    ColumnLayout {
                        anchors { left: parent.left; right: parent.right; top: isleNav.bottom; topMargin: 10 * isle.unit }
                        spacing: 6 * isle.unit
                        opacity: isle.panel === 0 ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 160 } }
                        GridLayout {
                            Layout.fillWidth: true
                            columns: 2
                            uniformCellWidths: true
                            rowSpacing: 6 * isle.unit
                            columnSpacing: 6 * isle.unit
                            Repeater {
                                model: [["wifi", true], ["speaker", true], ["bluetooth", true], ["nightlight", false]]
                                Rectangle {
                                    id: isleTile
                                    required property var modelData
                                    readonly property bool on: modelData[1]
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 44 * isle.unit
                                    radius: isleTile.on ? 17 * isle.unit : height / 2
                                    color: isle.raised
                                    Rectangle {
                                        id: isleTileIcon
                                        anchors.verticalCenter: parent.verticalCenter
                                        x: 6 * isle.unit
                                        width: 32 * isle.unit
                                        height: width
                                        radius: isleTile.on ? 12 * isle.unit : width / 2
                                        color: isleTile.on ? isle.accent : isle.row
                                        MaterialSymbol {
                                            anchors.centerIn: parent
                                            text: isleTile.modelData[0]
                                            iconSize: 8
                                            color: isleTile.on ? Appearance.colors.colOnPrimary : isle.ink
                                        }
                                    }
                                    Column {
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.left: isleTileIcon.right
                                        anchors.leftMargin: 6 * isle.unit
                                        spacing: 2
                                        Rectangle { width: isleTile.width * 0.38; height: 2.5; radius: 1.25; color: isle.ink }
                                        Rectangle { width: isleTile.width * 0.26; height: 2; radius: 1; color: isle.mark }
                                    }
                                }
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2 * isle.unit
                            Repeater {
                                model: [["volume_up", 0.62], ["mic", 0.4]]
                                Rectangle {
                                    id: isleSlider
                                    required property var modelData
                                    required property int index
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 36 * isle.unit
                                    topLeftRadius: index === 0 ? 17 * isle.unit : 4 * isle.unit
                                    topRightRadius: topLeftRadius
                                    bottomLeftRadius: index === 1 ? 17 * isle.unit : 4 * isle.unit
                                    bottomRightRadius: bottomLeftRadius
                                    color: isle.raised
                                    MaterialSymbol {
                                        id: isleSliderIcon
                                        anchors.verticalCenter: parent.verticalCenter
                                        x: 12 * isle.unit
                                        text: isleSlider.modelData[0]
                                        iconSize: 8
                                        color: isle.ink
                                    }
                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.left: isleSliderIcon.right
                                        anchors.right: parent.right
                                        anchors.leftMargin: 8 * isle.unit
                                        anchors.rightMargin: 12 * isle.unit
                                        height: 3
                                        radius: 1.5
                                        color: isle.row
                                        Rectangle {
                                            width: parent.width * isleSlider.modelData[1]
                                            height: parent.height
                                            radius: 1.5
                                            color: isle.accent
                                        }
                                    }
                                }
                            }
                        }
                        Rectangle {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredHeight: 28 * isle.unit
                            Layout.preferredWidth: isleTray.width + 20 * isle.unit
                            radius: height / 2
                            color: isle.raised
                            Row {
                                id: isleTray
                                anchors.centerIn: parent
                                spacing: 3
                                Repeater {
                                    model: 4
                                    Rectangle { width: 4; height: 4; radius: 2; color: isle.mark }
                                }
                            }
                        }
                    }

                    // Media: the player card over the player selector.
                    ColumnLayout {
                        anchors { left: parent.left; right: parent.right; top: isleNav.bottom; topMargin: 10 * isle.unit }
                        spacing: 8 * isle.unit
                        opacity: isle.panel === 1 ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 160 } }
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 160 * isle.unit
                            radius: 23 * isle.unit
                            color: isle.raised
                            Rectangle {
                                id: isleCover
                                anchors.verticalCenter: parent.verticalCenter
                                x: 16 * isle.unit
                                width: 128 * isle.unit
                                height: width
                                radius: 17 * isle.unit
                                color: isle.accent
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "music_note"
                                    iconSize: 18
                                    color: Appearance.colors.colOnPrimary
                                }
                            }
                            ColumnLayout {
                                anchors { left: isleCover.right; right: parent.right; top: isleCover.top; bottom: isleCover.bottom; leftMargin: 14 * isle.unit; rightMargin: 16 * isle.unit }
                                spacing: 2
                                Rectangle { Layout.preferredWidth: parent.width * 0.8; implicitHeight: 3; radius: 1.5; color: isle.ink }
                                Rectangle { Layout.preferredWidth: parent.width * 0.5; implicitHeight: 2; radius: 1; color: isle.mark }
                                Item { Layout.fillHeight: true }
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: 2
                                    radius: 1
                                    color: isle.row
                                    Rectangle { width: parent.width * 0.4; height: parent.height; radius: 1; color: isle.accent }
                                }
                                Row {
                                    Layout.alignment: Qt.AlignHCenter
                                    spacing: 3
                                    Repeater {
                                        model: ["skip_previous", "pause", "skip_next"]
                                        MaterialSymbol {
                                            required property string modelData
                                            text: modelData
                                            iconSize: 9
                                            color: isle.ink
                                        }
                                    }
                                }
                            }
                        }
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32 * isle.unit
                            radius: 12 * isle.unit
                            color: isle.raised
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                x: 12 * isle.unit
                                width: parent.width * 0.3
                                height: 2.5
                                radius: 1.25
                                color: isle.mark
                            }
                        }
                    }

                    // Notifications: one notification, then stepping through them with
                    // its action beside the count.
                    ColumnLayout {
                        anchors { left: parent.left; right: parent.right; top: isleNav.bottom; topMargin: 10 * isle.unit }
                        spacing: 8 * isle.unit
                        opacity: isle.panel === 2 ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 160 } }
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 158 * isle.unit
                            radius: 17 * isle.unit
                            color: isle.raised
                            Rectangle {
                                id: isleNoteIcon
                                x: 12 * isle.unit
                                y: 12 * isle.unit
                                width: 32 * isle.unit
                                height: width
                                radius: width / 2
                                color: isle.accent
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "chat_bubble"
                                    iconSize: 7
                                    color: Appearance.colors.colOnPrimary
                                }
                            }
                            Column {
                                anchors { left: isleNoteIcon.right; verticalCenter: isleNoteIcon.verticalCenter; leftMargin: 8 * isle.unit }
                                spacing: 2
                                Rectangle { width: 46; height: 2.5; radius: 1.25; color: isle.ink }
                                Rectangle { width: 26; height: 2; radius: 1; color: isle.mark }
                            }
                            MaterialSymbol {
                                anchors { right: parent.right; rightMargin: 12 * isle.unit; verticalCenter: isleNoteIcon.verticalCenter }
                                text: "close"
                                iconSize: 8
                                color: isle.mark
                            }
                            Column {
                                anchors { left: parent.left; right: parent.right; top: isleNoteIcon.bottom; margins: 12 * isle.unit }
                                spacing: 3
                                Rectangle { width: parent.width; height: 2; radius: 1; color: isle.mark }
                                Rectangle { width: parent.width * 0.86; height: 2; radius: 1; color: isle.mark }
                                Rectangle { width: parent.width * 0.5; height: 2; radius: 1; color: isle.mark }
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34 * isle.unit
                            spacing: 6 * isle.unit
                            MaterialSymbol { text: "chevron_left"; iconSize: 8; color: isle.mark }
                            Rectangle {
                                Layout.preferredWidth: 42 * isle.unit
                                Layout.preferredHeight: 24 * isle.unit
                                radius: 6 * isle.unit
                                color: isle.row
                                StyledText {
                                    anchors.centerIn: parent
                                    text: "1 / 3"
                                    font.pixelSize: 6
                                    color: isle.ink
                                }
                            }
                            MaterialSymbol { text: "chevron_right"; iconSize: 8; color: isle.ink }
                            Item { Layout.fillWidth: true }
                            Rectangle {
                                Layout.preferredWidth: 96 * isle.unit
                                Layout.preferredHeight: 28 * isle.unit
                                radius: height / 2
                                color: isle.raised
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: parent.width * 0.5
                                    height: 2.5
                                    radius: 1.25
                                    color: isle.ink
                                }
                            }
                        }
                    }
                }
            }
        }

        NotchSwoops {
            piece: isleBox
            edgeY: -isle.slide
            opacity: isle.swoop
            color: isle.fill
        }
    }

    // ── Windows card ────────────────────────────────────────────────────────
    // A window in the windows card's picture, built from the same flat pieces
    // Settings → Layouts draws its layout pictures with, so a window looks the
    // same wherever the tour or the settings show one.
    component DemoWindow : Item {
        id: dw
        required property var host
        required property int number
        property bool focused: false

        readonly property real cornerRadius: dw.host.shownRadius

        // Focus moving from one window to the next plays the way the
        // compositor plays it: the see-through and the dim follow the fade
        // curve, the border color follows the border curve.
        property real surfaceOpacity: dw.focused ? dw.host.activeOpacity : dw.host.shownInactiveOpacity
        Behavior on surfaceOpacity {
            NumberAnimation {
                duration: dw.host.ms("fadeIn")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: dw.host.curve("fadeIn")
            }
        }
        property real dimAmount: dw.focused ? 0 : dw.host.dimStrength
        Behavior on dimAmount {
            NumberAnimation {
                duration: dw.host.ms("fadeIn")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: dw.host.curve("fadeIn")
            }
        }
        property color frameColor: dw.focused ? Appearance.colors.colPrimary : Appearance.colors.colOutlineVariant
        Behavior on frameColor {
            ColorAnimation {
                duration: dw.host.ms("border")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: dw.host.curve("border")
            }
        }

        Rectangle {
            id: surface
            anchors.fill: parent
            radius: dw.cornerRadius
            // The opaque tones the shell's layer colors are solved from: the
            // layer colors carry the shell's own transparency, and a window
            // here should be see-through only by the window settings.
            color: Appearance.colors.colLayer3Base
            opacity: dw.surfaceOpacity

            Rectangle {
                id: strip
                visible: dw.host.titleBars
                anchors { top: parent.top; left: parent.left; right: parent.right }
                height: 16
                topLeftRadius: surface.radius
                topRightRadius: surface.radius
                color: Appearance.colors.colLayer2Base

                Rectangle {
                    x: Math.max(7, surface.radius * 0.6)
                    anchors.verticalCenter: parent.verticalCenter
                    width: 5; height: 5; radius: 2.5
                    color: Appearance.colors.colSubtext
                    opacity: 0.35
                }
                Row {
                    visible: dw.host.titleBarButtons
                    anchors {
                        right: parent.right
                        rightMargin: Math.max(7, surface.radius * 0.6)
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 4
                    Repeater {
                        model: 3
                        Rectangle {
                            width: 5; height: 5; radius: 2.5
                            color: Appearance.colors.colSubtext
                            opacity: 0.35
                        }
                    }
                }
            }

            Column {
                x: Math.max(11, surface.radius * 0.7)
                y: (dw.host.titleBars ? strip.height : 0) + Math.max(11, surface.radius * 0.7)
                spacing: 5
                Repeater {
                    model: [0.62, 0.44, 0.68, 0.34, 0.54]
                    Rectangle {
                        required property real modelData
                        width: (dw.width - 24) * modelData
                        height: 5; radius: 2
                        color: Appearance.colors.colSubtext
                        opacity: 0.22
                    }
                }
            }

            StyledText {
                anchors {
                    right: parent.right
                    bottom: parent.bottom
                    margins: Math.max(7, surface.radius * 0.5)
                }
                text: dw.number
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colSubtext
                opacity: 0.4
            }

            Rectangle {
                anchors.fill: parent
                radius: surface.radius
                color: "black"
                opacity: dw.dimAmount
            }
        }

        // Apart from the surface, so it keeps its strength when the surface
        // is see-through.
        Rectangle {
            anchors.fill: parent
            visible: dw.host.shownBorder > 0
            radius: dw.cornerRadius
            color: "transparent"
            border.width: dw.host.shownBorder
            border.color: dw.frameColor
        }
    }

    // A window's outline in the picture's masks: where the blur shows through
    // it, and where the shadows are kept out from under it.
    component WindowTwin : Rectangle {
        required property DemoWindow modelData
        x: modelData.x
        y: modelData.y
        width: modelData.width
        height: modelData.height
        scale: modelData.scale
        opacity: modelData.opacity
        visible: modelData.visible
        radius: modelData.cornerRadius
        color: "white"
    }

    component WindowShadow : RectangularShadow {
        required property DemoWindow modelData
        x: modelData.x
        y: modelData.y
        width: modelData.width
        height: modelData.height
        scale: modelData.scale
        opacity: modelData.opacity
        visible: modelData.visible
        radius: modelData.cornerRadius
    }

    // A window's shadow as the compositor casts it: kept out from under the
    // window itself, and falling on whatever lies beside it. Each one sits
    // just below its own window, so a window drawn later shades the ones
    // drawn before it.
    component CastShadow : Item {
        id: cast
        required property DemoWindow window
        property real blurSize: 12
        property vector2d offsetBy: Qt.vector2d(0, 1)
        property color shadowColor: "black"
        anchors.fill: parent

        Item {
            id: castSource
            anchors.fill: parent
            visible: false
            WindowShadow {
                modelData: cast.window
                blur: cast.blurSize
                offset: cast.offsetBy
                color: cast.shadowColor
            }
        }
        Item {
            id: castHole
            anchors.fill: parent
            visible: false
            WindowTwin { modelData: cast.window }
        }
        OpacityMask {
            anchors.fill: parent
            source: castSource
            maskSource: castHole
            invert: true
        }
    }

    // The windows card's picture: three windows on the desktop. A third one
    // opens beside the second and closes again on a loop, moving to the
    // curves and timings of the animation profile the desktop is running.
    component WindowStage : DesktopFrame {
        id: stage

        property real rounding: 10
        property bool roundCorners: true
        property int borderSize: 4
        property bool borders: true
        property bool shadows: true
        property int shadowRange: 20
        property color shadowColor: Qt.rgba(0, 0, 0, 0.125)
        property var shadowOffset: [0, 2]
        property bool titleBars: true
        property bool titleBarButtons: true
        property bool blur: true
        property real activeOpacity: 1
        property real inactiveOpacity: 1
        property real dimStrength: 0
        property int gapsIn: 4
        property int gapsOut: 5
        property bool animations: true
        property var motion: ({})
        property bool live: false

        // Sizes true to a real screen read as nothing at this scale, so each
        // one is shown larger than life by the same factor, the shadow's
        // strength included.
        readonly property real lifeScale: 0.6
        readonly property color shownShadowColor: Qt.rgba(stage.shadowColor.r, stage.shadowColor.g,
            stage.shadowColor.b, Math.min(0.55, stage.shadowColor.a * 3))

        // Blur only shows through something see-through, and a window that is
        // solid, or only faintly see-through, leaves too little of it to see.
        // Flipping the switch, or resting the pointer on it, lets the unfocused
        // windows go see-through enough for the difference to read, and hands
        // them back afterwards.
        property bool blurPeek: false
        property bool blurHover: false
        readonly property bool showingBlur: stage.blurPeek || stage.blurHover
        readonly property real shownInactiveOpacity: stage.showingBlur && Appearance.transparencyOn
            ? Math.min(stage.inactiveOpacity, 0.72) : stage.inactiveOpacity
        function peekBlur() {
            stage.blurPeek = true;
            blurPeekTimer.restart();
        }
        Timer {
            id: blurPeekTimer
            interval: 2600
            onTriggered: stage.blurPeek = false
        }

        // A shadow this small, on dark windows, barely reads, and tiled windows
        // leave it no wallpaper to fall on. Flipping the switch lifts the
        // focused window out for a moment instead, floating over its neighbor
        // the way a window pulled out of tiling does, so its shadow falls on
        // both, then sets it back and lets the loop go on.
        property bool shadowPeek: false
        property real liftT: stage.shadowPeek ? 1 : 0
        Behavior on liftT { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
        function peekShadow() {
            stage.resetScene();
            stage.shadowPeek = true;
            shadowPeekTimer.restart();
        }
        Timer {
            id: shadowPeekTimer
            interval: 2600
            onTriggered: {
                stage.shadowPeek = false;
                stage.replay(700);
            }
        }
        readonly property real shownRadius: stage.roundCorners ? stage.rounding * stage.lifeScale : 0
        readonly property real shownBorder: stage.borders ? Math.max(1, Math.round(stage.borderSize * stage.lifeScale)) : 0
        readonly property real gapOut: Math.max(8, stage.gapsOut * stage.lifeScale)
        readonly property real gapIn: Math.max(5, stage.gapsIn * stage.lifeScale)

        // Dwindle's first two splits: side by side across the wide screen,
        // then one above the other in the tall column that leaves.
        readonly property real areaW: stage.canvas.width - 2 * stage.gapOut
        readonly property real areaH: stage.canvas.height - 2 * stage.gapOut
        readonly property real leftW: (stage.areaW - stage.gapIn) / 2
        readonly property real rightX: stage.gapOut + stage.leftW + stage.gapIn
        readonly property real rightW: stage.areaW - stage.leftW - stage.gapIn
        readonly property real halfH: (stage.areaH - stage.gapIn) / 2

        property real splitT: 0
        property real w2Scale: 1
        property real w2Shift: 0
        property real w2Alpha: 0
        property int focusIdx: 1
        property bool thirdOpen: false

        function leaf(name) {
            return stage.motion[name] ?? { enabled: true, speed: 3, curve: [0.05, 0.7, 0.1, 1], kind: "popin", from: 0.8 };
        }
        function ms(name) {
            const l = stage.leaf(name);
            return stage.animations && l.enabled ? Math.round(l.speed * 100) : 0;
        }
        function curve(name) {
            return stage.leaf(name).curve.concat([1, 1]);
        }
        function popFrom(name) {
            const l = stage.leaf(name);
            return l.kind === "popin" ? l.from : 1;
        }
        function slideFrom(name) {
            return stage.leaf(name).kind === "slide" ? stage.canvas.width - stage.rightX + 4 : 0;
        }

        function openThird() {
            closeAnim.stop();
            stage.thirdOpen = true;
            stage.focusIdx = 2;
            openAnim.restart();
        }
        function closeThird() {
            openAnim.stop();
            stage.thirdOpen = false;
            stage.focusIdx = 1;
            closeAnim.restart();
        }
        function resetScene() {
            openAnim.stop();
            closeAnim.stop();
            cycle.stop();
            stage.thirdOpen = false;
            stage.focusIdx = 1;
            stage.splitT = 0;
            stage.w2Alpha = 0;
            stage.w2Scale = 1;
            stage.w2Shift = 0;
        }
        // Back to two windows at once, with the loop picking up after `delay`.
        function replay(delay) {
            stage.resetScene();
            if (!stage.live) return;
            cycle.interval = delay;
            cycle.start();
        }

        onLiveChanged: stage.replay(700)
        onMotionChanged: stage.replay(300)
        onAnimationsChanged: stage.replay(300)

        Timer {
            id: cycle
            onTriggered: {
                if (stage.thirdOpen) stage.closeThird();
                else stage.openThird();
                cycle.interval = stage.thirdOpen ? 2600 : 1700;
                cycle.start();
            }
        }

        ParallelAnimation {
            id: openAnim
            NumberAnimation {
                target: stage; property: "splitT"; to: 1
                duration: stage.ms("windowsMove")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: stage.curve("windowsMove")
            }
            NumberAnimation {
                target: stage; property: "w2Scale"
                from: stage.popFrom("windowsIn"); to: 1
                duration: stage.ms("windowsIn")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: stage.curve("windowsIn")
            }
            NumberAnimation {
                target: stage; property: "w2Shift"
                from: stage.slideFrom("windowsIn"); to: 0
                duration: stage.ms("windowsIn")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: stage.curve("windowsIn")
            }
            NumberAnimation {
                target: stage; property: "w2Alpha"
                from: 0; to: 1
                duration: stage.ms("fadeIn")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: stage.curve("fadeIn")
            }
        }

        ParallelAnimation {
            id: closeAnim
            NumberAnimation {
                target: stage; property: "splitT"; to: 0
                duration: stage.ms("windowsMove")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: stage.curve("windowsMove")
            }
            NumberAnimation {
                target: stage; property: "w2Scale"
                from: 1; to: stage.popFrom("windowsOut")
                duration: stage.ms("windowsOut")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: stage.curve("windowsOut")
            }
            NumberAnimation {
                target: stage; property: "w2Shift"
                from: 0; to: stage.slideFrom("windowsOut")
                duration: stage.ms("windowsOut")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: stage.curve("windowsOut")
            }
            NumberAnimation {
                target: stage; property: "w2Alpha"
                from: 1; to: 0
                duration: stage.ms("fadeOut")
                easing.type: Easing.BezierSpline
                easing.bezierCurve: stage.curve("fadeOut")
            }
        }

        Item {
            id: shapes
            anchors.fill: parent
            visible: false
            Repeater {
                model: [w0, w1, w2]
                WindowTwin {}
            }
        }

        FastBlur {
            id: backdropBlur
            anchors.fill: parent
            source: stage.wallpaper
            radius: 64
            cached: true
            visible: false
        }
        OpacityMask {
            anchors.fill: parent
            visible: stage.blur
            source: backdropBlur
            maskSource: shapes
        }

        CastShadow {
            window: w0
            visible: stage.shadows
            blurSize: stage.shadowRange * stage.lifeScale
            offsetBy: Qt.vector2d(stage.shadowOffset[0] * stage.lifeScale, stage.shadowOffset[1] * stage.lifeScale)
            shadowColor: stage.shownShadowColor
        }
        DemoWindow {
            id: w0
            host: stage
            number: 1
            x: stage.gapOut
            y: stage.gapOut
            width: stage.leftW
            height: stage.areaH
            focused: stage.focusIdx === 0
        }
        CastShadow {
            window: w1
            visible: stage.shadows
            blurSize: stage.shadowRange * stage.lifeScale * (1 + 2.5 * stage.liftT)
            offsetBy: Qt.vector2d(stage.shadowOffset[0] * stage.lifeScale,
                                  stage.shadowOffset[1] * stage.lifeScale + 16 * stage.liftT)
            shadowColor: Qt.rgba(stage.shownShadowColor.r, stage.shownShadowColor.g, stage.shownShadowColor.b,
                                 Math.min(0.9, stage.shownShadowColor.a + 0.5 * stage.liftT))
        }
        DemoWindow {
            id: w1
            host: stage
            number: 2
            x: stage.rightX - stage.rightW * 0.3 * stage.liftT
            y: stage.gapOut
            width: stage.rightW
            height: stage.areaH + (stage.halfH - stage.areaH) * stage.splitT
            focused: stage.focusIdx === 1
            scale: 1 - 0.2 * stage.liftT
        }
        CastShadow {
            window: w2
            visible: stage.shadows
            blurSize: stage.shadowRange * stage.lifeScale
            offsetBy: Qt.vector2d(stage.shadowOffset[0] * stage.lifeScale, stage.shadowOffset[1] * stage.lifeScale)
            shadowColor: stage.shownShadowColor
        }
        DemoWindow {
            id: w2
            host: stage
            number: 3
            x: stage.rightX + stage.w2Shift
            y: stage.gapOut + stage.halfH + stage.gapIn
            width: stage.rightW
            height: stage.halfH
            scale: stage.w2Scale
            opacity: stage.w2Alpha
            visible: stage.w2Alpha > 0.001
            focused: stage.focusIdx === 2
        }
    }

    component CardWindows : Item {
        id: cardWindows

        readonly property string animationsDir: `${FileUtils.trimFileProtocol(Directories.config)}/hypr/hyprland/animations`

        property bool decoReady: false
        property bool animationsEnabled: true
        property bool blurEnabled: true
        property bool shadowsEnabled: true
        property bool bordersEnabled: true
        property bool roundCornersEnabled: true
        property int roundingValue: 10
        property int roundingWhileOff: 10
        property int borderSizeValue: 4
        property real activeOpacityValue: 1.0
        property real inactiveOpacityValue: 1.0
        // What the blur presets set, for telling which one is on.
        property var blurValues: ({})
        readonly property int blurPresetIndex: BackdropPresets.windowShipped.findIndex(preset => Object.keys(preset)
            .filter(key => key !== "displayName")
            .every(key => typeof preset[key] === "boolean" ? preset[key] === cardWindows.blurValues[key]
                : Math.abs(preset[key] - cardWindows.blurValues[key]) < 0.01))
        function applyBlurPreset(preset) {
            const pairs = [];
            const values = Object.assign({}, cardWindows.blurValues);
            for (const key of Object.keys(preset)) {
                if (key === "displayName") continue;
                values[key] = preset[key];
                pairs.push(`${key}=${preset[key]}`);
            }
            cardWindows.blurValues = values;
            cardWindows.blurEnabled = preset.blur;
            cardWindows.activeOpacityValue = preset.activeOpacity;
            cardWindows.inactiveOpacityValue = preset.inactiveOpacity;
            cardWindows.setDecoration(pairs);
        }
        property bool dimInactiveEnabled: true
        property real dimStrengthValue: 0.05
        property int gapsInValue: 4
        property int gapsOutValue: 5
        property int shadowRangeValue: 20
        property string shadowColorValue: "rgba(00000020)"
        property var shadowOffsetValue: [0, 2]
        property string animationProfileValue: "expressive"
        property var decoDefaults: ({})
        property var motion: ({})

        function defaultMark(key) {
            const value = cardWindows.decoDefaults[key]
            return value === undefined ? [] : [value]
        }

        function colorOf(rgba) {
            const m = String(rgba).match(/^rgba\(([0-9a-fA-F]{8})\)$/);
            if (!m) return Qt.rgba(0, 0, 0, 0.125);
            const channel = i => parseInt(m[1].slice(i, i + 2), 16) / 255;
            return Qt.rgba(channel(0), channel(2), channel(4), channel(6));
        }

        function setDecoration(pairs) {
            Quickshell.execDetached(root.decorationsCommand("set", pairs))
        }

        // A dragged slider would otherwise write on every frame.
        property var pendingDecoration: ({})
        function queueDecoration(key, value) {
            if (!cardWindows.decoReady) return;
            cardWindows.pendingDecoration[key] = value;
            decoFlush.restart();
        }
        Timer {
            id: decoFlush
            interval: 200
            onTriggered: {
                const pairs = Object.keys(cardWindows.pendingDecoration).map(k => `${k}=${cardWindows.pendingDecoration[k]}`);
                cardWindows.pendingDecoration = ({});
                if (pairs.length > 0) cardWindows.setDecoration(pairs);
            }
        }

        function applyDecoValues(values) {
            cardWindows.blurValues = values
            if (values.animations !== undefined) cardWindows.animationsEnabled = values.animations
            if (values.blur !== undefined) cardWindows.blurEnabled = values.blur
            if (values.shadow !== undefined) cardWindows.shadowsEnabled = values.shadow
            if (values.borderSize !== undefined) cardWindows.bordersEnabled = values.borderSize > 0
            if (values.borderSize !== undefined && values.borderSize > 0) cardWindows.borderSizeValue = values.borderSize
            if (values.rounding !== undefined) cardWindows.roundCornersEnabled = values.rounding > 0
            if (values.rounding !== undefined && values.rounding > 0) cardWindows.roundingValue = values.rounding
            if (values.activeOpacity !== undefined) cardWindows.activeOpacityValue = values.activeOpacity
            if (values.inactiveOpacity !== undefined) cardWindows.inactiveOpacityValue = values.inactiveOpacity
            if (values.dimInactive !== undefined) cardWindows.dimInactiveEnabled = values.dimInactive
            if (values.dimStrength !== undefined) cardWindows.dimStrengthValue = values.dimStrength
            if (values.gapsIn !== undefined) cardWindows.gapsInValue = values.gapsIn
            if (values.gapsOut !== undefined) cardWindows.gapsOutValue = values.gapsOut
            if (values.shadowRange !== undefined) cardWindows.shadowRangeValue = values.shadowRange
            if (values.shadowColor !== undefined) cardWindows.shadowColorValue = values.shadowColor
            if (values.shadowOffset !== undefined) cardWindows.shadowOffsetValue = values.shadowOffset
            if (values.animationProfile !== undefined) cardWindows.animationProfileValue = values.animationProfile
        }

        Process {
            id: decoDefaultsReader
            command: root.decorationsCommand("defaults")
            stdout: StdioCollector {
                onStreamFinished: {
                    try { cardWindows.decoDefaults = JSON.parse(text || "{}") }
                    catch (e) { cardWindows.decoDefaults = ({}) }
                }
            }
        }

        Process {
            id: decoReader
            command: root.decorationsCommand("read")
            stdout: StdioCollector { id: decoRead }
            onExited: {
                if (cardWindows.readAgain) {
                    cardWindows.readAgain = false
                    decoReader.running = true
                    return
                }
                let values = ({})
                try { values = JSON.parse(decoRead.text || "{}") } catch (e) { values = ({}) }
                // The radius Rounded Corners turns back on to is the user's,
                // not the one Hug switched on and leaving Hug switched off.
                const hugOn = root.hugFitRoundingOn
                if (!cardWindows.roundCornersEnabled && values.rounding === hugOn)
                    cardWindows.roundingWhileOff = cardWindows.roundingValue
                cardWindows.applyDecoValues(values)
                if (values.rounding === 0 && cardWindows.roundingValue === hugOn) {
                    cardWindows.roundingValue = cardWindows.roundingWhileOff
                    // Turned off while on Hug, the switch remembered Hug's radius.
                    const memory = Config.options.appearance.roundCornersRestore
                    if (memory.windowRounding === hugOn)
                        memory.windowRounding = cardWindows.roundingWhileOff
                }
                cardWindows.decoReady = true
            }
        }

        // The Hug tile on the style page can change the corners after this page
        // has read them. The page reads again with decoReady off meanwhile, so
        // the switches take the new values without writing them straight back,
        // and a read already under way when the write landed is not trusted.
        property bool readAgain: false
        Connections {
            target: root
            function onDecorationsRewritten() {
                cardWindows.decoReady = false
                if (decoReader.running) cardWindows.readAgain = true
                else decoReader.running = true
            }
        }

        // The shipped profiles keep their translated names and their order,
        // and anything else in the profile directory follows, named by its file.
        readonly property var shippedAnimationProfiles: [
            { displayName: Translation.tr("Expressive"), value: "expressive", icon: "animation" },
            { displayName: Translation.tr("Snappy"), value: "snappy", icon: "bolt" },
            { displayName: Translation.tr("Smooth"), value: "smooth", icon: "waves" },
            { displayName: Translation.tr("Bouncy"), value: "bouncy", icon: "sports_basketball" },
            { displayName: Translation.tr("Minimal"), value: "minimal", icon: "blur_on" },
        ]
        property var extraAnimationProfiles: []
        readonly property var animationProfiles: shippedAnimationProfiles.concat(extraAnimationProfiles)

        Process {
            id: animationProfilesScan
            command: ["bash", "-c", `ls '${cardWindows.animationsDir}'/*.lua 2>/dev/null`]
            stdout: StdioCollector {
                onStreamFinished: {
                    const shipped = new Set(cardWindows.shippedAnimationProfiles.map(p => p.value));
                    cardWindows.extraAnimationProfiles = text.split("\n")
                        .map(line => line.trim().split("/").pop().replace(/\.lua$/, ""))
                        .filter(name => /^[\w-]+$/.test(name) && !shipped.has(name))
                        .sort()
                        .map(name => ({
                            displayName: name.replace(/[-_]/g, " ").replace(/\b\w/g, c => c.toUpperCase()),
                            value: name,
                            icon: "tune"
                        }));
                }
            }
        }

        Component.onCompleted: {
            decoDefaultsReader.running = true
            decoReader.running = true
            animationProfilesScan.running = true
        }

        // The picture moves to the profile's own file rather than to an
        // imitation of it, so it plays the curves and timings the desktop
        // plays, a hand-written profile included.
        FileView {
            id: profileFile
            path: `${cardWindows.animationsDir}/${cardWindows.animationProfileValue}.lua`
            onLoaded: cardWindows.motion = cardWindows.parseProfile(profileFile.text())
            onLoadFailed: cardWindows.motion = cardWindows.parseProfile("")
        }

        function parseProfile(text) {
            const curves = { linear: [0, 0, 1, 1], default: [0, 0.75, 0.15, 1] };
            const curveRe = /hl\.curve\(\s*"([^"]+)"\s*,\s*\{[^}]*?points\s*=\s*\{\s*\{\s*([-\d.]+)\s*,\s*([-\d.]+)\s*\}\s*,\s*\{\s*([-\d.]+)\s*,\s*([-\d.]+)\s*\}/g;
            let m;
            while ((m = curveRe.exec(text)) !== null)
                curves[m[1]] = [m[2], m[3], m[4], m[5]].map(Number);

            const leaves = {};
            const animRe = /hl\.animation\(\s*\{([\s\S]*?)\}\s*\)/g;
            while ((m = animRe.exec(text)) !== null) {
                const body = m[1];
                const field = key => {
                    const f = body.match(new RegExp(`\\b${key}\\s*=\\s*"?([^",\\n}]+)"?`));
                    return f ? f[1].trim() : undefined;
                };
                const name = field("leaf");
                if (name)
                    leaves[name] = { enabled: field("enabled"), speed: field("speed"),
                                     bezier: field("bezier"), style: field("style") };
            }

            // A leaf the profile leaves out takes its parent's settings, the
            // way the compositor fills it in.
            const parents = { windowsIn: "windows", windowsOut: "windows", windowsMove: "windows",
                              fadeIn: "fade", fadeOut: "fade", windows: "global", fade: "global", border: "global" };
            const resolve = name => {
                let n = name;
                while (n && !leaves[n]) n = parents[n];
                const l = leaves[n] ?? {};
                const style = String(l.style ?? "");
                const pop = style.match(/popin\s*(\d+)%/);
                return {
                    enabled: l.enabled !== "false",
                    speed: Number(l.speed) || 3,
                    curve: curves[l.bezier] ?? curves.default,
                    kind: style.startsWith("slide") ? "slide" : "popin",
                    from: pop ? Number(pop[1]) / 100 : 0.8
                };
            };
            const out = {};
            for (const name of ["windowsIn", "windowsOut", "windowsMove", "fadeIn", "fadeOut", "border"])
                out[name] = resolve(name);
            return out;
        }

        readonly property string motionBlurb: {
            if (!cardWindows.animationsEnabled)
                return Translation.tr("Windows appear and leave without moving");
            switch (cardWindows.animationProfileValue) {
            case "expressive": return Translation.tr("Quick to arrive, gentle to settle");
            case "snappy": return Translation.tr("Quick and decisive, nothing lingers");
            case "smooth": return Translation.tr("Long, even glides that slide rather than pop");
            case "bouncy": return Translation.tr("Lands a little past its mark and springs back");
            case "minimal": return Translation.tr("Nothing moves, windows simply fade in");
            }
            return Translation.tr("A profile of your own, played from its file");
        }

        RowLayout {
            anchors.fill: parent
            anchors.margins: 24
            spacing: 16

            StyleSection {
                title: Translation.tr("Preview")
                symbol: "preview"
                Layout.fillWidth: true
                Layout.preferredWidth: 1

                headerTrailing: [
                    TransparencyOffCaption {
                        visible: !Appearance.transparencyOn && !windowStage.shadowPeek
                    },
                    // Says what the picture is doing while it demonstrates a
                    // switch rather than showing the desktop as it is.
                    StyledText {
                        text: windowStage.shadowPeek
                            ? Translation.tr("Showing shadows under a floating window")
                            : Translation.tr("Showing blur through a see-through window")
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colSubtext
                        opacity: ((windowStage.showingBlur && Appearance.transparencyOn) || windowStage.shadowPeek) ? 1 : 0
                        visible: opacity > 0
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                    },
                    RippleButton {
                        implicitWidth: 30
                        implicitHeight: 30
                        buttonRadius: Appearance.rounding.full
                        colBackground: Appearance.colors.colSecondaryContainer
                        colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                        onClicked: windowStage.replay(120)
                        contentItem: MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            text: "replay"
                            iconSize: 18
                            color: Appearance.colors.colOnSecondaryContainer
                        }
                        StyledToolTip {
                            text: Translation.tr("Play it again")
                        }
                    }
                ]

                WindowStage {
                    id: windowStage
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    rounding: cardWindows.roundingValue
                    roundCorners: cardWindows.roundCornersEnabled
                    borderSize: cardWindows.borderSizeValue
                    borders: cardWindows.bordersEnabled
                    shadows: cardWindows.shadowsEnabled
                    shadowRange: cardWindows.shadowRangeValue
                    shadowColor: cardWindows.colorOf(cardWindows.shadowColorValue)
                    shadowOffset: cardWindows.shadowOffsetValue
                    titleBars: TitleBars.enabled
                    titleBarButtons: TitleBars.buttonsEnabled
                    blur: cardWindows.blurEnabled
                    activeOpacity: Appearance.transparencyOn ? cardWindows.activeOpacityValue : 1
                    inactiveOpacity: Appearance.transparencyOn ? cardWindows.inactiveOpacityValue : 1
                    dimStrength: cardWindows.dimInactiveEnabled ? cardWindows.dimStrengthValue : 0
                    gapsIn: cardWindows.gapsInValue
                    gapsOut: cardWindows.gapsOutValue
                    animations: cardWindows.animationsEnabled
                    motion: cardWindows.motion
                    live: cardWindows.visible && cardWindows.decoReady
                }
            }

            // The sections share out whatever height the picture leaves, so
            // the column ends where the picture does.
            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                spacing: 0

                StyleSection {
                    title: Translation.tr("Window blur")
                    symbol: "blur_on"
                    Layout.fillHeight: false

                    ConfigSelectionArray {
                        id: windowPresetRow
                        Layout.fillWidth: true
                        enabled: Appearance.transparencyOn
                        opacity: enabled ? 1 : 0.5
                        buttonWidth: (width - spacing * 2) / 3 - 0.1
                        currentValue: cardWindows.blurPresetIndex
                        onSelected: newValue => cardWindows.applyBlurPreset(BackdropPresets.windowShipped[newValue])
                        options: BackdropPresets.windowShipped.map((preset, index) => ({ displayName: preset.displayName, icon: ["rectangle", "ac_unit", "window"][index], value: index }))
                    }
                }

                Item { Layout.fillHeight: true; Layout.minimumHeight: 6 }

                StyleSection {
                    title: Translation.tr("Window shape")
                    symbol: "rounded_corner"
                    Layout.fillHeight: false

                    ConfigSlider {
                        Layout.fillWidth: true
                        text: Translation.tr("Corner roundness")
                        stopIndicatorValues: cardWindows.defaultMark("rounding")
                        buttonIcon: "rounded_corner"
                        usePercentTooltip: false
                        enabled: cardWindows.roundCornersEnabled
                        from: 1
                        to: 24
                        value: cardWindows.roundingValue
                        onMoved: {
                            const stepped = Math.round(value);
                            if (stepped === cardWindows.roundingValue) return;
                            cardWindows.roundingValue = stepped;
                            cardWindows.queueDecoration("rounding", stepped);
                        }
                    }
                }

                Item { Layout.fillHeight: true; Layout.minimumHeight: 6 }

                StyleSection {
                    title: Translation.tr("Window animations")
                    symbol: "auto_awesome_motion"
                    Layout.fillHeight: false

                    headerTrailing: StyledComboBox {
                        Layout.fillWidth: false
                        Layout.preferredWidth: 190
                        enabled: cardWindows.animationsEnabled
                        opacity: cardWindows.animationsEnabled ? 1 : 0.5
                        textRole: "displayName"
                        model: cardWindows.animationProfiles
                        currentIndex: cardWindows.animationProfiles.findIndex(p => p.value === cardWindows.animationProfileValue)
                        onActivated: index => {
                            const chosen = cardWindows.animationProfiles[index].value;
                            if (chosen === cardWindows.animationProfileValue) return;
                            cardWindows.animationProfileValue = chosen;
                            cardWindows.setDecoration([`animationProfile=${chosen}`]);
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.leftMargin: 26
                        elide: Text.ElideRight
                        text: cardWindows.motionBlurb
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colSubtext
                    }
                }

                Item { Layout.fillHeight: true; Layout.minimumHeight: 6 }

                StyleSection {
                    title: Translation.tr("Window decorations")
                    symbol: "auto_awesome"
                    Layout.fillHeight: false

                    ConfigRow {
                        Layout.fillWidth: true
                        uniform: true
                        ConfigSwitch {
                            buttonIcon: "animation"
                            text: Translation.tr("Animations")
                            checked: cardWindows.animationsEnabled
                            animateChanges: cardWindows.decoReady
                            acceptsInput: cardWindows.decoReady
                            onCheckedChanged: {
                                if (!cardWindows.decoReady) return;
                                cardWindows.animationsEnabled = checked;
                                cardWindows.setDecoration(["animations=" + checked]);
                            }
                            StyledToolTip {
                                text: Translation.tr("Window open/close and workspace transition effects")
                            }
                        }
                        ConfigSwitch {
                            buttonIcon: "blur_on"
                            text: Translation.tr("Blur")
                            checked: cardWindows.blurEnabled
                            animateChanges: cardWindows.decoReady
                            acceptsInput: cardWindows.decoReady
                            onCheckedChanged: {
                                if (!cardWindows.decoReady) return;
                                cardWindows.blurEnabled = checked;
                                cardWindows.setDecoration(["blur=" + checked]);
                                windowStage.peekBlur();
                            }
                            onHoveredChanged: windowStage.blurHover = hovered
                            StyledToolTip {
                                text: Translation.tr("Background blur behind transparent windows and layers")
                            }
                        }
                    }
                    ConfigRow {
                        Layout.fillWidth: true
                        uniform: true
                        ConfigSwitch {
                            buttonIcon: "ev_shadow"
                            text: Translation.tr("Shadows")
                            checked: cardWindows.shadowsEnabled
                            animateChanges: cardWindows.decoReady
                            acceptsInput: cardWindows.decoReady
                            onCheckedChanged: {
                                if (!cardWindows.decoReady) return;
                                cardWindows.shadowsEnabled = checked;
                                cardWindows.setDecoration(["shadow=" + checked]);
                                windowStage.peekShadow();
                            }
                            StyledToolTip {
                                text: Translation.tr("Drop shadows underneath windows")
                            }
                        }
                        ConfigSwitch {
                            buttonIcon: "border_style"
                            text: Translation.tr("Borders")
                            checked: cardWindows.bordersEnabled
                            animateChanges: cardWindows.decoReady
                            acceptsInput: cardWindows.decoReady
                            onCheckedChanged: {
                                if (!cardWindows.decoReady) return;
                                cardWindows.bordersEnabled = checked;
                                cardWindows.setDecoration([`borderSize=${checked ? cardWindows.borderSizeValue : 0}`,
                                                           `resizeOnBorder=${checked}`]);
                            }
                            StyledToolTip {
                                text: Translation.tr("Colored borders around active and inactive windows")
                            }
                        }
                    }
                    ConfigRow {
                        Layout.fillWidth: true
                        uniform: true
                        ConfigSwitch {
                            buttonIcon: "rounded_corner"
                            text: Translation.tr("Rounded Corners")
                            checked: cardWindows.roundCornersEnabled
                            animateChanges: cardWindows.decoReady
                            acceptsInput: cardWindows.decoReady
                            onCheckedChanged: {
                                // Only a click moves the switch away from the
                                // card's value; a reread moves both together
                                // and must write nothing back. The bar's own
                                // corners and the screen's rounded corners
                                // follow the window rounding.
                                if (!cardWindows.decoReady || checked === cardWindows.roundCornersEnabled) return;
                                cardWindows.roundCornersEnabled = checked;
                                if (checked) {
                                    const radius = RoundedCorners.turnOn(cardWindows.roundingValue);
                                    if (radius > 0) {
                                        cardWindows.roundingValue = radius;
                                        cardWindows.setDecoration([`rounding=${radius}`]);
                                    } else {
                                        root.decorationsRewritten();
                                    }
                                } else {
                                    RoundedCorners.turnOff(cardWindows.roundingValue);
                                    cardWindows.setDecoration(["rounding=0"]);
                                }
                            }
                            StyledToolTip {
                                text: Translation.tr("Rounded corners on windows, the bar and the screen")
                            }
                        }
                        ConfigSwitch {
                            buttonIcon: "title"
                            text: Translation.tr("Title Bars")
                            checked: TitleBars.enabled
                            animateChanges: TitleBars.enabledLoaded
                            acceptsInput: cardWindows.decoReady
                            onCheckedChanged: {
                                if (!cardWindows.decoReady) return;
                                TitleBars.setEnabled(checked);
                            }
                            StyledToolTip {
                                text: Translation.tr("Show title bars on windows")
                            }
                        }
                    }
                }
            }
        }
    }

    component CardStyle : Item {
        id: cardStyle
        readonly property bool island: Appearance.sizes.barIsIsland

        RowLayout {
            anchors.fill: parent
            anchors.margins: 24
            spacing: 16

            StyleSection {
                title: Translation.tr("Preview")
                symbol: "preview"
                Layout.fillWidth: true
                Layout.preferredWidth: 1

                headerTrailing: [
                    TransparencyOffCaption {}
                ]

                BarDockStage {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    blur: root.layerBlur
                }
            }

            // The sections share out whatever height the picture leaves, so
            // the column ends where the picture does.
            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                spacing: 0

                StyleSection {
                    visible: cardStyle.island
                    title: Translation.tr("Island and Dock shape")
                    symbol: "screenshot_monitor"
                    Layout.fillHeight: false

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        uniformCellSizes: true

                        Repeater {
                            model: [["float", Translation.tr("Float")], ["notch", Translation.tr("Notch")], ["rect", Translation.tr("Rect")]]
                            StyleTile {
                                required property var modelData
                                island: true
                                styleName: modelData[0]
                                label: modelData[1]
                                selected: Appearance.sizes.islandShape === modelData[0]
                                onPicked: root.applyIslandDockStyle(modelData[0])
                            }
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.topMargin: 2
                        wrapMode: Text.Wrap
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colSubtext
                        text: ({
                            float: Translation.tr("The Island and the dock float clear of the screen's edges"),
                            notch: Translation.tr("Flush with the edge, curving back into it at either end"),
                            rect: Translation.tr("Flush with the edge, with square corners")
                        })[Appearance.sizes.islandShape]
                    }
                }

                StyleSection {
                    visible: !cardStyle.island
                    title: Translation.tr("Bar and Dock shape")
                    symbol: "screenshot_monitor"
                    Layout.fillHeight: false

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        uniformCellSizes: true

                        StyleTile {
                            styleName: "float"; label: Translation.tr("Float")
                            selected: root.barDockStyle === "float"
                            onPicked: root.applyBarDockStyle("float")
                        }
                        StyleTile {
                            styleName: "notch"; label: Translation.tr("Notch")
                            selected: root.barDockStyle === "notch"
                            onPicked: root.applyBarDockStyle("notch")
                        }
                        StyleTile {
                            styleName: "hug"; label: Translation.tr("Hug")
                            selected: root.barDockStyle === "hug"
                            onPicked: root.applyBarDockStyle("hug")
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.topMargin: 2
                        wrapMode: Text.Wrap
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colSubtext
                        text: ({
                            float: Translation.tr("The bar and the dock float clear of the screen's edges"),
                            hug: Translation.tr("The bar and the dock run end to end along opposite edges"),
                            notch: Translation.tr("Flush with the edge, curving back into it at either end")
                        })[root.barDockStyle] ?? Translation.tr("The bar keeps a shape of its own, picked in Settings")
                    }
                }

                Item { Layout.fillHeight: true; Layout.minimumHeight: 6 }

                StyleSection {
                    title: Translation.tr("Transparency and color")
                    symbol: "palette"
                    Layout.fillHeight: false
                    // On the header line rather than below the controls: the title
                    // already says what it resets, and a row of its own would make
                    // the group taller the moment anything here is touched.
                    headerTrailing: [
                        ConfigResetButton {
                            visible: Appearance.transparencyOn ? root.styleIsCustom : root.styleHasColor
                            buttonText: Translation.tr("Reset to default")
                            onClicked: root.resetStyleAppearance()
                        }
                    ]

                    // Laid out as the color field below is, so the buttons span
                    // from where its swatch starts to where its Pick button ends.
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: 8
                        Layout.rightMargin: 8
                        enabled: Appearance.transparencyOn
                        opacity: enabled ? 1 : 0.5
                        spacing: 10
                        OptionalMaterialSymbol {
                            icon: "auto_awesome"
                            iconSize: Appearance.font.pixelSize.larger
                        }
                        StyledText {
                            Layout.preferredWidth: 124
                            text: Translation.tr("Blur preset")
                            elide: Text.ElideRight
                            color: Appearance.colors.colOnSecondaryContainer
                        }
                        ConfigSelectionArray {
                            id: stylePresetRow
                            Layout.fillWidth: true
                            buttonWidth: (width - spacing * 2) / 3 - 0.1
                            currentValue: BackdropPresets.indexFor(Config.options.dock)
                            onSelected: newValue => BackdropPresets.apply(BackdropPresets.shipped[newValue])
                            options: BackdropPresets.shipped.map((preset, index) => ({ displayName: preset.displayName, icon: ["rectangle", "ac_unit", "window"][index], value: index }))
                        }
                    }

                    ColorField {
                        Layout.fillWidth: true
                        textWidth: 124 * Appearance.font.textGrowth
                        text: Translation.tr("Color")
                        buttonIcon: "wallpaper"
                        allowEmpty: true
                        value: root.styleColor
                        fallback: String(Appearance.colors.colLayer0)
                        onEdited: newValue => root.applyStyleColor(newValue)
                        showsOpacity: true
                        opacityEnabled: Appearance.transparencyOn
                        opacityValue: root.styleOpacity
                        defaultOpacity: BackdropPresets.shipped[0].opacity
                        opacityFrom: Appearance.colors.surfaceOpacityFloor
                        onOpacityEdited: newValue => root.applyStyleOpacity(newValue)
                    }
                }

                Item { Layout.fillHeight: true; Layout.minimumHeight: 6 }

                StyleSection {
                    title: cardStyle.island ? Translation.tr("Island and Dock position") : Translation.tr("Bar and Dock position")
                    symbol: "swap_horiz"
                    Layout.fillHeight: false

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: 12
                        rowSpacing: 6

                        StyledText {
                            Layout.preferredWidth: 44
                            text: cardStyle.island ? Translation.tr("Island") : Translation.tr("Bar")
                            color: Appearance.colors.colOnLayer1
                        }
                        ConfigSelectionArray {
                            Layout.fillWidth: true
                            currentValue: (Config.options.bar.bottom ? 1 : 0) | (Config.options.bar.vertical ? 2 : 0)
                            // Through the shared rule, which carries a Hug
                            // dock across to face the bar wherever it goes.
                            onSelected: newValue => Appearance.sizes.placeBar((newValue & 1) !== 0, (newValue & 2) !== 0)
                            // A bar on a side would carry a Hug dock onto the other side.
                            options: [
                                { displayName: Translation.tr("Top"),    icon: "arrow_upward",    value: 0 },
                                { displayName: Translation.tr("Left"),   icon: "arrow_back",      value: 2, enabled: !cardStyle.island && Appearance.sizes.barSidesAllowed },
                                { displayName: Translation.tr("Bottom"), icon: "arrow_downward",  value: 1 },
                                { displayName: Translation.tr("Right"),  icon: "arrow_forward",   value: 3, enabled: !cardStyle.island && Appearance.sizes.barSidesAllowed }
                            ]
                        }

                        StyledText {
                            Layout.preferredWidth: 44
                            text: Translation.tr("Dock")
                            color: Appearance.colors.colOnLayer1
                        }
                        ConfigSelectionArray {
                            Layout.fillWidth: true
                            // The edge the dock actually occupies rather than
                            // the saved one: the resolver already sends it
                            // away from whichever edge the bar holds.
                            currentValue: Appearance.sizes.dockEdge
                            // The same placement the Dock page makes: the
                            // bar's own edge sends the bar across, and a Hug
                            // dock stays on the edge facing the bar.
                            onSelected: newValue => Appearance.sizes.placeDock(newValue)
                            // The edges a Hug dock cannot take stay in the row,
                            // dimmed the way this page dims what does not apply,
                            // so the row keeps its shape as the style changes.
                            options: [
                                { displayName: Translation.tr("Top"),    icon: "arrow_upward",    value: "top" },
                                { displayName: Translation.tr("Left"),   icon: "arrow_back",      value: "left" },
                                { displayName: Translation.tr("Bottom"), icon: "arrow_downward",  value: "bottom" },
                                { displayName: Translation.tr("Right"),  icon: "arrow_forward",   value: "right" }
                            ].map(option => Object.assign({ enabled: Appearance.sizes.dockEdgeAllowed(option.value) }, option))
                        }
                    }
                }
            }
        }
    }

    // ── Card 8: Contribute ───────────────────────────────────────────────
    // The last page. The links that ask for money sit beside the ones that
    // ask only for time, because both are real ways to help and a reader who
    // cannot give one should not feel they have nothing to offer.
    component Card8Contribute : Item {
        id: card8

        RowLayout {
            anchors.fill: parent
            anchors.margins: 40
            spacing: 32

            CardLeftColumn {
                title: Translation.tr("Help keep Mainstream going")
                body: Translation.tr("Mainstream is free, open source, and independent. If it earned a place on your machine, there are a few ways to help it keep getting better.<br><br>Sponsoring pays for hardware to test on and the hours behind new features. Translating, reporting a bug, or telling a friend costs nothing at all and counts just as much.")
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 14

                Item { Layout.fillHeight: true }

                StyledText {
                    text: Translation.tr("Support the project")
                    font.pixelSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colOnLayer0
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 5
                    RippleButtonWithIcon {
                        materialIcon: "favorite"
                        mainText: Translation.tr("GitHub Sponsors")
                        onClicked: Qt.openUrlExternally("https://github.com/sponsors/MainstreamOS")
                    }
                    RippleButtonWithIcon {
                        materialIcon: "coffee"
                        mainText: Translation.tr("Ko-fi")
                        onClicked: Qt.openUrlExternally("https://ko-fi.com/mainstreamos")
                    }
                    RippleButtonWithIcon {
                        materialIcon: "card_membership"
                        mainText: Translation.tr("Patreon")
                        onClicked: Qt.openUrlExternally("https://www.patreon.com/cw/MainstreamOS")
                    }
                }

                StyledText {
                    text: Translation.tr("Give a little time instead")
                    font.pixelSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colOnLayer0
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 5
                    RippleButtonWithIcon {
                        materialIcon: "translate"
                        mainText: Translation.tr("Translate Mainstream")
                        onClicked: Qt.openUrlExternally("https://github.com/MainstreamOS/dots-hyprland/tree/mainstream/dots/.config/quickshell/ii/translations")
                    }
                    RippleButtonWithIcon {
                        nerdIcon: "󰊤"
                        mainText: Translation.tr("Contribute on GitHub")
                        onClicked: Qt.openUrlExternally("https://github.com/MainstreamOS/dots-hyprland")
                    }
                }

                StyledText {
                    Layout.fillWidth: true
                    text: Translation.tr("Thank you for helping make Linux mainstream.")
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colOnLayer0
                    opacity: 0.75
                    wrapMode: Text.WordWrap
                }

                Item { Layout.fillHeight: true }
            }
        }
    }

    // ── Card 2: Workspaces ───────────────────────────────────────────────
    component Card2Workspaces : Item {
        id: card2

        // Animation state. `currentWs` is the active workspace; the
        // tiled-background viewport slides to it via a Behavior on x.
        // `cycleDir` flips at the ends so the demo ping-pongs
        // (0→1→2→3→4→3→2→1→0…) instead of wrap-snapping.
        property int currentWs: 0
        property int cycleDir: 1

        // Demo content — each entry is the apps "open" on that
        // workspace. Window counts vary so each page reads differently
        // when the tiled background swaps.
        readonly property var workspaceApps: [
            ["google-chrome", "code-oss", "kitty"],
            ["spotify", "telegram"],
            ["firefox"],
            ["gimp", "vlc", "thunderbird", "blender"],
            ["discord", "obs"],
        ]
        readonly property int totalWs: 10
        readonly property int cycleLength: workspaceApps.length

        // The workspace widget (bar + magnified strip) only ever shows
        // a single icon — the workspace's first app — to mirror the
        // real shell. The full list of apps shows up tiled in the
        // background area below instead.
        function primaryAppFor(ws) {
            const list = workspaceApps[ws] || []
            return list.length > 0 ? list[0] : ""
        }

        // Mockup geometry — same 600×380 internal grid as card 1 so the
        // scale-to-fit container behaves identically.
        readonly property int mockW: root.mockW
        readonly property int mockH: root.mockH

        // ── Top bar ───────────────────────────────────────────────────
        // Closely mirrors the real bar: faint pill backgrounds on each
        // section (no defined border), workspace strip dead-centre,
        // active-window text + media pill on the left, clock+utils +
        // weather + sys-tray pill on the right.
        readonly property int barW: root.barW
        readonly property int barH: 30               // matches Card1BarTour (panel 1)
        readonly property int barX: (mockW - barW) / 2
        readonly property int barY: 12
        readonly property int barPillH: 22           // inset inside the bar
        readonly property int barPillRadius: 8
        // Workspace strip inside the bar: fixed-grid slots, a stretchy
        // indicator overlays them via AnimatedTabIndexPair so the
        // leading edge moves fast (100ms) and the trailing edge lags
        // (300ms) — same "trail catches up" feel as the real bar.
        readonly property int barSlotW: root.barSlotW
        readonly property int barSlotH: root.barSlotH
        readonly property int barSlotR: root.barSlotR            // smaller inactive dot, highlight + icon unchanged
        readonly property int barIconSize: root.barIconSize
        readonly property int barIndicatorInset: root.barIndicatorInset   // → 12×12 circle at rest, a ring wider than the 10px icon on it

        // ── Tiled-windows background ─────────────────────────────────
        // Same dimensions and position as Card6DockPreview's tile area
        // so panel 2 and panel 7 share the same window real estate.
        readonly property int tileX: 20
        readonly property int tileW: mockW - 2 * tileX
        readonly property int tileY: barY + barH + 12
        readonly property int tileH: Math.round(barW * 1034 / 1912)
        readonly property int tileGap: 6
        readonly property int tileBarH: 11

        RowLayout {
            anchors.fill: parent
            anchors.margins: 28
            spacing: 28

            // Left: title + body
            CardLeftColumn {
                title: Translation.tr("Workspaces keep your apps tidy")
                body: Appearance.sizes.barIsIsland
                    ? Translation.tr("Think of each workspace as its own desk: keep email on one, code on another, and a game on a third. Open the Dynamic Island and hover over the name at the top to see which desk you're on and which ones have apps open. Click a number, press <b>Super <font face='JetBrains Mono NF'>(󰖳)</font> + 1‑9</b>, or press <b>Super <font face='JetBrains Mono NF'>(󰖳)</font> + scroll the mouse wheel</b> to switch between them.")
                    : Translation.tr("Think of each workspace as its own desk — put email on one, code on another, a game on a third. The dots in your bar show which desk you're on and which have apps open. Click one, press <b>Super <font face='JetBrains Mono NF'>(󰖳)</font> + 1‑9</b>, or press <b>Super <font face='JetBrains Mono NF'>(󰖳)</font> + scroll the mouse wheel</b> to switch between them.")
            }

            // Right: animated mockup — same scale-to-fit shape as card 1
            Item {
                id: card2MockupHost
                Layout.fillWidth: true
                Layout.fillHeight: true

                Item {
                    id: card2MockupContainer
                    width: card2.mockW
                    height: card2.mockH
                    anchors.centerIn: parent
                    scale: Math.min(
                        1.0,
                        (card2MockupHost.width  - 8) / width,
                        (card2MockupHost.height - 8) / height
                    )

                    Rectangle {
                        id: card2Mockup
                        anchors.fill: parent
                        radius: 14
                        color: "#0e0e12"
                        border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.6)
                        border.width: 1
                        clip: true

                        // ─── Top bar ───
                        Rectangle {
                            id: barFrame
                            visible: !Appearance.sizes.barIsIsland
                            x: card2.barX
                            y: card2.barY
                            width: card2.barW
                            height: card2.barH
                            radius: card2.barH / 2
                            color: ColorUtils.transparentize(Appearance.colors.colLayer0, 0.45)
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.35)
                            border.width: 1

                            MockBarContents { card: card2 }
                        }
                        IslandPiece {
                            visible: Appearance.sizes.barIsIsland
                            shape: Appearance.sizes.islandShape
                        }

                        // ─── Tiled windows background ───
                        // Sliding viewport of workspace pages. Each
                        // page renders one workspace's tiled apps; the
                        // Row's x is bound to -currentWs * tileW so the
                        // current page sits at x=0 in the viewport. The
                        // Behavior on x reproduces Hyprland's actual
                        // workspace-switch animation:
                        //   hl.animation({ leaf="workspaces", speed=7,
                        //                  bezier="menu_decel",
                        //                  style="slide" })
                        // where menu_decel ≈ {{0.1, 1}, {0, 1}} — a
                        // sharp decel curve. Easing.OutQuint at 280ms
                        // matches the feel of speed 7 with that curve.
                        Item {
                            id: tileBackground
                            x: card2.tileX
                            y: card2.tileY
                            width: card2.tileW
                            height: card2.tileH
                            clip: true

                            // Live workspace label, fixed in the
                            // viewport (does not slide with pages).
                            StyledText {
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.rightMargin: 10
                                anchors.bottomMargin: 10
                                text: Translation.tr("Workspace %1").arg(card2.currentWs + 1)
                                font.pixelSize: 10
                                color: Appearance.colors.colOnLayer0
                                opacity: 0.55
                                z: 5
                            }

                            Row {
                                id: pageRow
                                x: -card2.currentWs * card2.tileW
                                Behavior on x {
                                    NumberAnimation { duration: 280; easing.type: Easing.OutQuint }
                                }
                                Repeater {
                                    model: card2.cycleLength
                                    delegate: Item {
                                        id: page
                                        required property int index
                                        width: card2.tileW
                                        height: card2.tileH

                                        Repeater {
                                            model: card2.workspaceApps[page.index] || []
                                            delegate: Rectangle {
                                                id: tile
                                                required property int index
                                                required property string modelData
                                                readonly property var apps: card2.workspaceApps[page.index] || []
                                                readonly property var rect: {
                                                    const rects = root.tileLayout(apps.length)
                                                    return rects[index] || {x:0, y:0, w:0, h:0}
                                                }
                                                x: Math.round(rect.x * card2.tileW) + (rect.x > 0 ? card2.tileGap / 2 : 0)
                                                y: Math.round(rect.y * card2.tileH) + (rect.y > 0 ? card2.tileGap / 2 : 0)
                                                width: (rect.x + rect.w >= 1)
                                                    ? card2.tileW - x
                                                    : Math.round(rect.w * card2.tileW) - (rect.x > 0 ? card2.tileGap / 2 : 0) - card2.tileGap / 2
                                                height: (rect.y + rect.h >= 1)
                                                    ? card2.tileH - y
                                                    : Math.round(rect.h * card2.tileH) - (rect.y > 0 ? card2.tileGap / 2 : 0) - card2.tileGap / 2
                                                radius: 8
                                                color: ColorUtils.transparentize(Appearance.colors.colLayer2, 0.18)
                                                border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.45)
                                                border.width: 1

                                                Rectangle {
                                                    width: parent.width
                                                    height: card2.tileBarH
                                                    radius: 4
                                                    color: ColorUtils.transparentize(Appearance.colors.colLayer1, 0.5)
                                                    Rectangle {
                                                        x: 4
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 26
                                                        height: 3
                                                        radius: 1.5
                                                        color: Appearance.colors.colOnLayer0
                                                        opacity: 0.35
                                                    }
                                                }

                                                IconImage {
                                                    anchors.centerIn: parent
                                                    anchors.verticalCenterOffset: card2.tileBarH / 2
                                                    implicitSize: Math.min(36, Math.min(tile.width, tile.height) - 18)
                                                    source: Quickshell.iconPath(tile.modelData, "image-missing")
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    } // end Rectangle (mockup)
                }     // end Item (mockupContainer)
            }         // end Item (mockupHost)
        }             // end RowLayout

        // Ping-pong through the demo workspaces. The Behavior on x on
        // pageRow handles the slide; the bar indicator's trail
        // animation is driven by AnimatedTabIndexPair off `currentWs`.
        Timer {
            interval: 1900
            running: card2.visible
            repeat: true
            onTriggered: {
                let next = card2.currentWs + card2.cycleDir
                if (next >= card2.cycleLength) {
                    card2.cycleDir = -1
                    next = card2.currentWs - 1
                } else if (next < 0) {
                    card2.cycleDir = 1
                    next = card2.currentWs + 1
                }
                card2.currentWs = next
            }
        }
    }

    // ── Card 6: Dock previews + click-to-jump ────────────────────────────
    component Card6DockPreview : Item {
        id: card6

        // ── State ──
        property int currentWs: 0          // active workspace, drives tile slide + bar indicator
        property int displayedWs: 0
        property real cursorX: 1000
        property real cursorY: 1000
        property bool dockHovered: false   // gates the magnify falloff
        property bool previewVisible: false

        // Phase 2 state — right-click chrome → context menu
        property bool spotifyFaded: false  // fade the ws-3 spotify window before phase 2
        property bool menuVisible: false
        property real cursorPulse: 1.0     // briefly scales the cursor on right-click
        readonly property int rightClickIdx: 0     // chrome's dock index
        readonly property real volume1: 0.91
        readonly property real volume2: 0.57

        // Demo workspaces. Workspace 3 has Spotify alone so the tile
        // fills the whole viewport — clicking the dock preview jumps
        // there and the destination window shows the same Spotify
        // screenshot the preview shows, just at full tile size.
        readonly property var workspaceApps: [
            ["google-chrome", "code-oss", "kitty"],
            ["telegram"],
            ["spotify"],
            ["gimp", "vlc", "blender"],
            ["discord", "obs"],
        ]

        readonly property string imageDir: root.imageDir
        readonly property int totalWs: 10
        readonly property int cycleLength: workspaceApps.length

        function primaryAppFor(ws) {
            const list = workspaceApps[ws] || []
            return list.length > 0 ? list[0] : ""
        }

        // ── Mockup geometry ──
        readonly property int mockW: root.mockW
        readonly property int mockH: root.mockH

        // Bar (same shape as card 2; numbers tightened a touch so the
        // dock fits below)
        readonly property int barW: root.barW
        readonly property int barH: 30
        readonly property int barX: (mockW - barW) / 2
        readonly property int barY: 12
        readonly property int barPillH: 22
        readonly property int barSlotW: root.barSlotW
        readonly property int barSlotH: root.barSlotH
        readonly property int barSlotR: root.barSlotR
        readonly property int barIconSize: root.barIconSize
        readonly property int barIndicatorInset: root.barIndicatorInset

        // Tile viewport — extended down to the same height as Card6
        // FileManager's window so the windows feel substantial. The
        // dock renders on top (higher z), so it intentionally covers
        // the bottom of the tiles. visibleTileH keeps the workspace
        // counter pinned just above the dock instead of being hidden.
        readonly property int tileX: 20
        readonly property int tileW: mockW - 2 * tileX
        readonly property int tileY: barY + barH + 12
        readonly property int tileH: Math.round(barW * 1034 / 1912)
        readonly property int visibleTileH: dockY - tileY - 12
        readonly property int tileGap: 5
        readonly property int tileBarH: 10

        // Dock — 80% bigger than card 1's (icon 16 → 29, gap 8 → 14,
        // padding 8 → 14). Pin button on the left, pinned apps in
        // the middle, drawer button on the right (matches card 1).
        readonly property var dockApps: [
            "google-chrome", "spotify", "org.gnome.Nautilus", "gimp", "discord"
        ]
        readonly property int dockIconSize: 29
        readonly property int dockGap: 14
        readonly property int dockPadding: 14
        readonly property int dockCellCount: dockApps.length + 2   // pin + apps + drawer
        readonly property real dockW: dockCellCount * dockIconSize + (dockCellCount - 1) * dockGap + 2 * dockPadding
        readonly property real dockH: dockIconSize + 2 * dockPadding
        readonly property real dockX: (mockW - dockW) / 2
        readonly property real dockY: mockH - dockH - 14
        readonly property real dockCenterY: dockY + dockH / 2

        // The pin button occupies cell 0; dockApps[i] sits in cell i+1.
        function dockIconCenterX(appIdx) {
            const cellIdx = appIdx + 1
            return dockX + dockPadding + cellIdx * (dockIconSize + dockGap) + dockIconSize / 2
        }

        // Gaussian magnify, mirroring DockApps.qml#scaleForPos. Numbers
        // dialled down slightly because the mockup runs at a smaller
        // scale than the real dock.
        readonly property real maxScale: 2.0
        readonly property real sigma: 50

        function scaleForIdx(appIdx) {
            if (!dockHovered || previewVisible || menuVisible) return 1.0
            const iconCenterX = dockIconCenterX(appIdx)
            const dist = iconCenterX - cursorX
            return 1.0 + (maxScale - 1.0) * Math.exp(-(dist * dist) / (2 * sigma * sigma))
        }

        // Demo: hover settles on Spotify (dock idx 1), preview opens,
        // click slides to ws 3 (where Spotify lives, alone).
        readonly property int demoAppIdx: 1
        readonly property int demoTargetWs: 2

        // Phase 2 menu geometry — same as Card4ContextMenu
        readonly property int menuW: 268
        readonly property int menuH: 282
        readonly property int menuX:
            Math.max(20, Math.min(mockW - menuW - 20, dockIconCenterX(rightClickIdx) - menuW / 2))
        readonly property int menuY: dockY - menuH - 14

        RowLayout {
            anchors.fill: parent
            anchors.margins: 28
            spacing: 28

            // Left: title + body
            CardLeftColumn {
                title: Translation.tr("Click and right-click your dock apps")
                body: Translation.tr("Hover the dock and the icons magnify. Click an open app to peek at its window — click the preview to jump straight to its workspace. Right-click to open a context menu with the app's most useful commands: a new window, control its audio, move to another workspace, pin or unpin, and close every window at once.")
            }

            // Right: animated mockup
            Item {
                id: card6MockupHost
                Layout.fillWidth: true
                Layout.fillHeight: true

                Item {
                    id: card6MockupContainer
                    width: card6.mockW
                    height: card6.mockH
                    anchors.centerIn: parent
                    scale: Math.min(
                        1.0,
                        (card6MockupHost.width  - 8) / width,
                        (card6MockupHost.height - 8) / height
                    )

                    Rectangle {
                        id: card6Mockup
                        anchors.fill: parent
                        radius: 14
                        color: "#0e0e12"
                        border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.6)
                        border.width: 1
                        clip: true

                        // ─── Bar at top (same shape as card 2's) ───
                        Rectangle {
                            id: barFrame3
                            x: card6.barX
                            y: card6.barY
                            width: card6.barW
                            height: card6.barH
                            radius: card6.barH / 2
                            color: ColorUtils.transparentize(Appearance.colors.colLayer0, 0.45)
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.35)
                            border.width: 1

                            MockBarContents { card: card6 }
                        }

                        // ─── Tile viewport with sliding pages ───
                        Item {
                            id: tileBackground3
                            x: card6.tileX
                            y: card6.tileY
                            width: card6.tileW
                            height: card6.tileH
                            clip: true

                            Row {
                                id: pageRow3
                                x: -card6.currentWs * card6.tileW
                                Behavior on x {
                                    NumberAnimation { duration: 280; easing.type: Easing.OutQuint }
                                }
                                Repeater {
                                    model: card6.cycleLength
                                    delegate: Item {
                                        id: page3
                                        required property int index
                                        width: card6.tileW
                                        height: card6.tileH

                                        Repeater {
                                            model: card6.workspaceApps[page3.index] || []
                                            delegate: Item {
                                                id: tile3
                                                required property int index
                                                required property string modelData
                                                readonly property bool isSpotify: modelData === "spotify"
                                                readonly property var apps: card6.workspaceApps[page3.index] || []
                                                readonly property var rect: {
                                                    const rects = root.tileLayout(apps.length)
                                                    return rects[index] || {x:0, y:0, w:0, h:0}
                                                }
                                                x: Math.round(rect.x * card6.tileW) + (rect.x > 0 ? card6.tileGap / 2 : 0)
                                                y: Math.round(rect.y * card6.tileH) + (rect.y > 0 ? card6.tileGap / 2 : 0)
                                                // Tiles at the right/bottom edge stretch to fill the
                                                // remaining viewport so the cumulative rounding error
                                                // doesn't push the last tile past the clip bounds (was
                                                // shaving ~1px off the kitty tile in ws1).
                                                width: (rect.x + rect.w >= 1)
                                                    ? card6.tileW - x
                                                    : Math.round(rect.w * card6.tileW) - (rect.x > 0 ? card6.tileGap / 2 : 0) - card6.tileGap / 2
                                                height: (rect.y + rect.h >= 1)
                                                    ? card6.tileH - y
                                                    : Math.round(rect.h * card6.tileH) - (rect.y > 0 ? card6.tileGap / 2 : 0) - card6.tileGap / 2

                                                // Spotify tile shows the same screenshot
                                                // the preview popup uses, so the
                                                // destination window literally matches
                                                // the preview content. Fades out before
                                                // phase 2 (the right-click demo) so the
                                                // workspace reads as empty under the menu.
                                                Item {
                                                    visible: tile3.isSpotify && opacity > 0.01
                                                    anchors.fill: parent
                                                    opacity: card6.spotifyFaded ? 0 : 1
                                                    Behavior on opacity {
                                                        NumberAnimation { duration: 360; easing.type: Easing.OutCubic }
                                                    }
                                                    Image {
                                                        anchors.fill: parent
                                                        source: card6.imageDir + "/spotify.webp"
                                                        sourceSize: Qt.size(Math.max(1, Math.ceil(tile3.width * Screen.devicePixelRatio)), Math.max(1, Math.ceil(tile3.height * Screen.devicePixelRatio)))
                                                        fillMode: Image.PreserveAspectFit
                                                        smooth: true
                                                        asynchronous: true
                                                        layer.enabled: parent.visible
                                                        layer.effect: OpacityMask {
                                                            maskSource: Rectangle {
                                                                width: tile3.width
                                                                height: tile3.height
                                                                radius: 8
                                                            }
                                                        }
                                                    }
                                                }

                                                // Generic tile (every other app):
                                                // small title bar + centred icon.
                                                Rectangle {
                                                    visible: !tile3.isSpotify
                                                    anchors.fill: parent
                                                    radius: 8
                                                    color: ColorUtils.transparentize(Appearance.colors.colLayer2, 0.18)
                                                    border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.45)
                                                    border.width: 1
                                                    Rectangle {
                                                        width: parent.width
                                                        height: card6.tileBarH
                                                        radius: 4
                                                        color: ColorUtils.transparentize(Appearance.colors.colLayer1, 0.5)
                                                        Rectangle {
                                                            x: 4
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            width: 24; height: 3; radius: 1.5
                                                            color: Appearance.colors.colOnLayer0
                                                            opacity: 0.35
                                                        }
                                                    }
                                                    IconImage {
                                                        anchors.centerIn: parent
                                                        anchors.verticalCenterOffset: card6.tileBarH / 2
                                                        implicitSize: Math.min(32, Math.min(tile3.width, tile3.height) - 16)
                                                        source: Quickshell.iconPath(tile3.modelData, "image-missing")
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // ─── Dock (80% bigger than card 1's) ───
                        Rectangle {
                            id: dockStrip3
                            x: card6.dockX
                            y: card6.dockY
                            width: card6.dockW
                            height: card6.dockH
                            radius: Appearance.rounding.large
                            // Solid black so the tiles extending behind the
                            // dock don't show through (tileH now reaches
                            // past the dock's y-range).
                            color: "#000000"
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.5)
                            border.width: 1
                            z: 2

                            Row {
                                anchors.left: parent.left
                                anchors.leftMargin: card6.dockPadding
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: card6.dockGap

                                // Pin button
                                Item {
                                    width: card6.dockIconSize
                                    height: card6.dockIconSize
                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "push_pin"
                                        iconSize: card6.dockIconSize - 6
                                        color: Appearance.colors.colOnLayer0
                                        opacity: 0.85
                                    }
                                }

                                // Pinned app icons — each magnifies
                                // based on Gaussian distance from
                                // cursor, exactly like the real dock.
                                Repeater {
                                    model: card6.dockApps
                                    delegate: Item {
                                        id: dockSlot
                                        required property int index
                                        required property string modelData
                                        width: card6.dockIconSize
                                        height: card6.dockIconSize
                                        IconImage {
                                            anchors.centerIn: parent
                                            implicitSize: card6.dockIconSize
                                            source: Quickshell.iconPath(dockSlot.modelData, "image-missing")
                                            scale: card6.scaleForIdx(dockSlot.index)
                                            transformOrigin: Item.Bottom
                                            Behavior on scale {
                                                NumberAnimation { duration: 60; easing.type: Easing.OutCubic }
                                            }
                                        }
                                        // Open-window indicator below
                                        // each icon — small bar that
                                        // shows when the workspace
                                        // demo includes this app.
                                        Rectangle {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            anchors.bottom: parent.bottom
                                            anchors.bottomMargin: -6
                                            width: 10
                                            height: 2
                                            radius: 1
                                            color: Appearance.colors.colOnLayer0
                                            opacity: 0.55
                                            visible: dockSlot.modelData !== ""
                                        }
                                    }
                                }

                                // App-drawer toggle on the far right
                                // (matches the dock in card 1).
                                Item {
                                    width: card6.dockIconSize
                                    height: card6.dockIconSize
                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "apps"
                                        iconSize: card6.dockIconSize - 6
                                        color: Appearance.colors.colOnLayer0
                                        opacity: 0.85
                                    }
                                }
                            }
                        }

                        // ─── Preview popup ───
                        // Matches the real DockApps.qml preview: a dark
                        // m3surfaceContainer rectangle with the window
                        // title at the top-left and the screenshot
                        // thumbnail beneath, rounded to elementMoveFast
                        // norm radii. Same Spotify image the destination
                        // tile on ws 3 renders.
                        Rectangle {
                            id: previewPopup
                            readonly property int popupW: 220
                            readonly property int popupH: 142
                            x: card6.dockIconCenterX(card6.demoAppIdx) - popupW / 2
                            y: card6.dockY - popupH - 14
                            width: popupW
                            height: popupH
                            color: Appearance.m3colors.m3surfaceContainer
                            radius: 12
                            clip: true
                            opacity: card6.previewVisible ? 1 : 0
                            visible: opacity > 0
                            z: 4
                            Behavior on opacity {
                                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                            }

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 5
                                spacing: 3

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 4
                                    Layout.rightMargin: 4
                                    text: "Spotify"
                                    font.pixelSize: 10
                                    color: Appearance.m3colors.m3onSurface
                                    elide: Text.ElideRight
                                }

                                Item {
                                    id: thumbContainer
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true

                                    Image {
                                        anchors.fill: parent
                                        source: card6.imageDir + "/spotify.webp"
                                        sourceSize: Qt.size(Math.max(1, Math.ceil(thumbContainer.width * Screen.devicePixelRatio)), Math.max(1, Math.ceil(thumbContainer.height * Screen.devicePixelRatio)))
                                        fillMode: Image.PreserveAspectFit
                                        smooth: true
                                        asynchronous: true
                                        layer.enabled: previewPopup.visible
                                        layer.effect: OpacityMask {
                                            maskSource: Rectangle {
                                                width: thumbContainer.width
                                                height: thumbContainer.height
                                                radius: 6
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // ─── Context menu popup (phase 2) ───
                        // Mirrors DockContextMenu.qml: m3surfaceContainer
                        // background, soft rounding, no border, items
                        // stacked with thin separators. Position pinned
                        // above the right-clicked Chrome icon.
                        Rectangle {
                            id: contextMenu3
                            x: card6.menuX
                            y: card6.menuY
                            width: card6.menuW
                            height: menuColumn3.implicitHeight + 12
                            radius: 12
                            color: Appearance.m3colors.m3surfaceContainer
                            opacity: card6.menuVisible ? 1 : 0
                            visible: opacity > 0
                            scale: card6.menuVisible ? 1.0 : 0.94
                            transformOrigin: Item.Bottom
                            z: 7
                            Behavior on opacity {
                                NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                            }
                            Behavior on scale {
                                NumberAnimation { duration: 240; easing.type: Easing.OutBack }
                            }

                            ColumnLayout {
                                id: menuColumn3
                                anchors {
                                    fill: parent
                                    margins: 6
                                }
                                spacing: 0

                                // 1. New Window
                                Item {
                                    Layout.fillWidth: true
                                    implicitHeight: 26
                                    StyledText {
                                        anchors.left: parent.left
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.leftMargin: 14
                                        text: "New Window"
                                        font.pixelSize: 11
                                        color: Appearance.m3colors.m3onSurface
                                    }
                                }
                                Item {
                                    Layout.fillWidth: true
                                    implicitHeight: 7
                                    Rectangle {
                                        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 10; rightMargin: 10 }
                                        implicitHeight: 1
                                        color: ColorUtils.transparentize(Appearance.m3colors.m3outline, 0.7)
                                    }
                                }

                                // 2. Open new instance
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 26
                                    spacing: 8
                                    MaterialSymbol {
                                        Layout.leftMargin: 10
                                        text: "open_in_new"
                                        iconSize: 13
                                        color: Appearance.m3colors.m3onSurface
                                    }
                                    StyledText {
                                        Layout.fillWidth: true
                                        Layout.rightMargin: 14
                                        text: "Open new instance"
                                        font.pixelSize: 11
                                        color: Appearance.m3colors.m3onSurface
                                    }
                                }
                                Item {
                                    Layout.fillWidth: true
                                    implicitHeight: 7
                                    Rectangle {
                                        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 10; rightMargin: 10 }
                                        implicitHeight: 1
                                        color: ColorUtils.transparentize(Appearance.m3colors.m3outline, 0.7)
                                    }
                                }

                                // 3. Volume row 1: Hulu, 91%
                                Item {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 10
                                    Layout.rightMargin: 10
                                    Layout.topMargin: 3
                                    implicitHeight: 36
                                    StyledText {
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.leftMargin: 2
                                        text: "Hulu | Watch"
                                        font.pixelSize: 9
                                        color: Appearance.m3colors.m3onSurface
                                    }
                                    RowLayout {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        spacing: 6
                                        MaterialSymbol {
                                            Layout.alignment: Qt.AlignVCenter
                                            text: card6.volume1 < 0.5 ? "volume_down" : "volume_up"
                                            iconSize: 13
                                            color: Appearance.m3colors.m3onSurface
                                        }
                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.alignment: Qt.AlignVCenter
                                            implicitHeight: 5
                                            radius: 2.5
                                            color: ColorUtils.transparentize(Appearance.m3colors.m3outline, 0.7)
                                            Rectangle {
                                                anchors.left: parent.left
                                                anchors.top: parent.top
                                                anchors.bottom: parent.bottom
                                                width: parent.width * card6.volume1
                                                radius: 2.5
                                                color: Appearance.m3colors.m3primary
                                            }
                                            Rectangle {
                                                x: parent.width * card6.volume1 - width / 2
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 12; height: 12; radius: 6
                                                color: Appearance.m3colors.m3primary
                                            }
                                        }
                                        StyledText {
                                            Layout.alignment: Qt.AlignVCenter
                                            Layout.preferredWidth: 26
                                            horizontalAlignment: Text.AlignRight
                                            text: Math.round(card6.volume1 * 100) + "%"
                                            font.pixelSize: 9
                                            color: Appearance.m3colors.m3onSurface
                                        }
                                    }
                                }

                                // 4. Volume row 2: PoE2, 57%
                                Item {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 10
                                    Layout.rightMargin: 10
                                    Layout.topMargin: 3
                                    implicitHeight: 36
                                    StyledText {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.leftMargin: 2
                                        text: "(179) PoE2 Made Me Rethink How I Play Path of Exile ..."
                                        elide: Text.ElideRight
                                        font.pixelSize: 9
                                        color: Appearance.m3colors.m3onSurface
                                    }
                                    RowLayout {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        spacing: 6
                                        MaterialSymbol {
                                            Layout.alignment: Qt.AlignVCenter
                                            text: card6.volume2 < 0.5 ? "volume_down" : "volume_up"
                                            iconSize: 13
                                            color: Appearance.m3colors.m3onSurface
                                        }
                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.alignment: Qt.AlignVCenter
                                            implicitHeight: 5
                                            radius: 2.5
                                            color: ColorUtils.transparentize(Appearance.m3colors.m3outline, 0.7)
                                            Rectangle {
                                                anchors.left: parent.left
                                                anchors.top: parent.top
                                                anchors.bottom: parent.bottom
                                                width: parent.width * card6.volume2
                                                radius: 2.5
                                                color: Appearance.m3colors.m3primary
                                            }
                                            Rectangle {
                                                x: parent.width * card6.volume2 - width / 2
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 12; height: 12; radius: 6
                                                color: Appearance.m3colors.m3primary
                                            }
                                        }
                                        StyledText {
                                            Layout.alignment: Qt.AlignVCenter
                                            Layout.preferredWidth: 26
                                            horizontalAlignment: Text.AlignRight
                                            text: Math.round(card6.volume2 * 100) + "%"
                                            font.pixelSize: 9
                                            color: Appearance.m3colors.m3onSurface
                                        }
                                    }
                                }
                                Item {
                                    Layout.fillWidth: true
                                    implicitHeight: 7
                                    Rectangle {
                                        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 10; rightMargin: 10 }
                                        implicitHeight: 1
                                        color: ColorUtils.transparentize(Appearance.m3colors.m3outline, 0.7)
                                    }
                                }

                                // 5. Move to workspace + numbered row
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 26
                                    spacing: 8
                                    MaterialSymbol {
                                        Layout.leftMargin: 10
                                        text: "logout"
                                        iconSize: 13
                                        color: Appearance.m3colors.m3outline
                                    }
                                    StyledText {
                                        Layout.fillWidth: true
                                        Layout.rightMargin: 14
                                        text: "Move to workspace"
                                        font.pixelSize: 11
                                        color: Appearance.m3colors.m3outline
                                    }
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 10
                                    Layout.rightMargin: 10
                                    Layout.bottomMargin: 2
                                    spacing: 0
                                    Repeater {
                                        model: 10
                                        delegate: Item {
                                            required property int index
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 22
                                            StyledText {
                                                anchors.centerIn: parent
                                                text: String(parent.index + 1)
                                                font.pixelSize: 10
                                                color: Appearance.m3colors.m3onSurface
                                            }
                                        }
                                    }
                                }

                                // 6. Pin to dock
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 26
                                    spacing: 8
                                    MaterialSymbol {
                                        Layout.leftMargin: 10
                                        text: "push_pin"
                                        iconSize: 13
                                        color: Appearance.m3colors.m3onSurface
                                    }
                                    StyledText {
                                        Layout.fillWidth: true
                                        Layout.rightMargin: 14
                                        text: "Pin to dock"
                                        font.pixelSize: 11
                                        color: Appearance.m3colors.m3onSurface
                                    }
                                }
                                Item {
                                    Layout.fillWidth: true
                                    implicitHeight: 7
                                    Rectangle {
                                        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 10; rightMargin: 10 }
                                        implicitHeight: 1
                                        color: ColorUtils.transparentize(Appearance.m3colors.m3outline, 0.7)
                                    }
                                }

                                // 7. Close all windows
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 26
                                    spacing: 8
                                    MaterialSymbol {
                                        Layout.leftMargin: 10
                                        text: "close"
                                        iconSize: 13
                                        color: Appearance.m3colors.m3onSurface
                                    }
                                    StyledText {
                                        Layout.fillWidth: true
                                        Layout.rightMargin: 14
                                        text: "Close all windows"
                                        font.pixelSize: 11
                                        color: Appearance.m3colors.m3onSurface
                                    }
                                }
                            }
                        }

                        // ─── Cursor cue ───
                        MaterialSymbol {
                            id: cursor3
                            z: 8
                            text: "arrow_selector_tool"
                            iconSize: 20
                            color: Appearance.colors.colOnLayer0
                            x: card6.cursorX - 4
                            y: card6.cursorY - 4
                            scale: card6.cursorPulse
                            transformOrigin: Item.TopLeft
                            Behavior on scale {
                                NumberAnimation { duration: 120; easing.type: Easing.OutBack }
                            }
                        }
                    }
                }
            }
        }

        // ── Animation timeline ──
        // Two phases per loop:
        //   1. Hover dock → click Spotify → preview pops up → click
        //      preview → workspace slides to ws 3 with full Spotify.
        //   2. Spotify fades, cursor drops down to Chrome → right-click
        //      → context menu opens with its full row of options.
        SequentialAnimation {
            id: demoCycle3
            running: card6.visible
            loops: Animation.Infinite

            // Reset
            ScriptAction {
                script: {
                    card6.cursorX = card6.mockW + 60
                    card6.cursorY = card6.dockCenterY
                    card6.dockHovered = false
                    card6.previewVisible = false
                    card6.spotifyFaded = false
                    card6.menuVisible = false
                    card6.cursorPulse = 1.0
                    card6.currentWs = 0
                }
            }
            PauseAnimation { duration: 700 }

            // ── Phase 1: click-preview → jump-to-workspace ──

            // Cursor swoops in toward the right edge of the dock
            ParallelAnimation {
                NumberAnimation { target: card6; property: "cursorX"; to: card6.dockX + card6.dockW - card6.dockPadding; duration: 500; easing.type: Easing.OutCubic }
                NumberAnimation { target: card6; property: "cursorY"; to: card6.dockCenterY; duration: 500; easing.type: Easing.OutCubic }
                ScriptAction { script: card6.dockHovered = true }
            }
            PauseAnimation { duration: 220 }

            // Sweep across the dock — Gaussian falloff bumps each icon
            NumberAnimation {
                target: card6; property: "cursorX"
                to: card6.dockIconCenterX(card6.demoAppIdx)
                duration: 1300
                easing.type: Easing.InOutQuad
            }
            PauseAnimation { duration: 320 }

            // Click → preview opens
            ScriptAction { script: card6.previewVisible = true }
            PauseAnimation { duration: 900 }

            // Cursor moves into the preview's centre
            ParallelAnimation {
                NumberAnimation { target: card6; property: "cursorX"; to: card6.dockIconCenterX(card6.demoAppIdx); duration: 380; easing.type: Easing.InOutQuad }
                NumberAnimation { target: card6; property: "cursorY"; to: card6.dockY - 75; duration: 380; easing.type: Easing.InOutQuad }
            }
            PauseAnimation { duration: 320 }

            // Click preview → workspace slides + preview fades.
            // dockHovered turns off here so the magnify falloff stops
            // re-bumping icons as the cursor descends in phase 2.
            ParallelAnimation {
                ScriptAction { script: card6.currentWs = card6.demoTargetWs }
                ScriptAction { script: card6.previewVisible = false }
                ScriptAction { script: card6.dockHovered = false }
            }
            PauseAnimation { duration: 2500 }

            // ── Phase 2: right-click chrome → context menu ──

            // Spotify window fades out so the workspace reads empty
            // under the menu. Fade takes ~0.36s; the rest of the hold
            // (≈1.1s) lets the empty workspace land before phase 2.
            ScriptAction { script: card6.spotifyFaded = true }
            PauseAnimation { duration: 1500 }

            // Cursor moves down to Chrome (dock idx 0)
            ParallelAnimation {
                NumberAnimation { target: card6; property: "cursorX"; to: card6.dockIconCenterX(card6.rightClickIdx); duration: 800; easing.type: Easing.InOutQuad }
                NumberAnimation { target: card6; property: "cursorY"; to: card6.dockCenterY; duration: 800; easing.type: Easing.InOutQuad }
            }
            PauseAnimation { duration: 280 }

            // Right-click → quick cursor pulse, menu opens
            ScriptAction { script: card6.cursorPulse = 0.78 }
            PauseAnimation { duration: 110 }
            ParallelAnimation {
                ScriptAction { script: card6.cursorPulse = 1.0 }
                ScriptAction { script: card6.menuVisible = true }
            }
            // Hold the menu open so the user can read every row
            PauseAnimation { duration: 4500 }

            // Close menu, cursor parks off-screen right for the loop
            ScriptAction { script: card6.menuVisible = false }
            PauseAnimation { duration: 280 }
            NumberAnimation { target: card6; property: "cursorX"; to: card6.mockW + 60; duration: 500; easing.type: Easing.InCubic }
            ScriptAction { script: card6.dockHovered = false }
            PauseAnimation { duration: 600 }
        }
    }


    // ── Desktop right-click menu ─────────────────────────────────────────
    // Picks up where the dock page leaves off: the same bar and dock over the
    // workspace that page emptied, so the only new thing is where the
    // right-click lands. The menu is DesktopMenu.qml's, row for row, drawn at
    // the size the dock page draws its own menu.
    component CardDesktopMenu : Item {
        id: cardDesk

        // ── State ──
        property real cursorX: 1000
        property real cursorY: 1000
        property real cursorPulse: 1.0     // briefly scales the cursor on right-click
        property bool menuVisible: false

        // The rows of DesktopMenu.qml, in its order. A divided row has the
        // menu's rule above it, and a flipped glyph is turned over the way
        // that menu turns the bar's.
        readonly property var menuRows: [
            { icon: "image", label: Translation.tr("Change Wallpaper") },
            { icon: "dashboard_customize", label: Translation.tr("Personalize Desktop") },
            { icon: "toast", flipped: true, divided: true, label: Translation.tr("Personalize Bar") },
            { icon: "toast", label: Translation.tr("Personalize Dock") },
            { icon: "display_settings", divided: true, label: Translation.tr("Display Settings") },
            { icon: "style", divided: true, label: Translation.tr("Switch Theme") }
        ]

        // ── Mockup geometry ──
        readonly property int mockW: root.mockW
        readonly property int mockH: root.mockH

        // Bar and dock as the dock page draws them, so turning the page from
        // there leaves both exactly where they were.
        readonly property int barW: root.barW
        readonly property int barH: 30
        readonly property int barX: (mockW - barW) / 2
        readonly property int barY: 12
        readonly property int barPillH: 22
        readonly property int barSlotW: root.barSlotW
        readonly property int barSlotH: root.barSlotH
        readonly property int barSlotR: root.barSlotR
        readonly property int barIconSize: root.barIconSize
        readonly property int barIndicatorInset: root.barIndicatorInset
        // Workspace 3, where the dock page's loop ends once Spotify fades.
        readonly property int currentWs: 2
        readonly property int totalWs: 10

        readonly property var dockApps: [
            "google-chrome", "spotify", "org.gnome.Nautilus", "gimp", "discord"
        ]
        readonly property int dockIconSize: 29
        readonly property int dockGap: 14
        readonly property int dockPadding: 14
        readonly property int dockCellCount: dockApps.length + 2   // pin + apps + drawer
        readonly property real dockW: dockCellCount * dockIconSize + (dockCellCount - 1) * dockGap + 2 * dockPadding
        readonly property real dockH: dockIconSize + 2 * dockPadding
        readonly property real dockX: (mockW - dockW) / 2
        readonly property real dockY: mockH - dockH - 14

        // The menu opens with its corner on the click and grows right and
        // down, as DesktopMenu.qml places it. This spot leaves the whole menu
        // room between the bar and the dock, so it never has to flip.
        readonly property int clickX: 220
        readonly property int clickY: 86
        readonly property int menuPad: 4
        readonly property int menuRowH: 26
        readonly property int menuSepH: 7
        readonly property int menuHoverX: clickX + 56

        function menuRowTop(i) {
            let top = menuPad
            for (let r = 0; r <= i; r++) {
                if (menuRows[r].divided) top += menuSepH
                if (r < i) top += menuRowH
            }
            return top
        }
        function menuRowCenterY(i) {
            return clickY + menuRowTop(i) + menuRowH / 2
        }

        // Worked out from where the pointer is rather than set by the
        // timeline, so a row lights the moment the pointer crosses into it,
        // as a real hover would.
        readonly property int hoveredRow: {
            if (!menuVisible) return -1
            const x = cursorX - clickX
            const y = cursorY - clickY
            if (x < menuPad || x > deskMenu.width - menuPad) return -1
            for (let i = 0; i < menuRows.length; i++) {
                const top = menuRowTop(i)
                if (y >= top && y < top + menuRowH) return i
            }
            return -1
        }

        RowLayout {
            anchors.fill: parent
            anchors.margins: 28
            spacing: 28

            // Left: title + body
            CardLeftColumn {
                title: Translation.tr("Right-click the desktop for quick settings")
                body: Translation.tr("Any empty spot works, wherever no window is in the way. Pick a new wallpaper, or open the Settings page for your desktop, bar, dock, displays, or theme.")
            }

            // Right: animated mockup
            Item {
                id: deskMockupHost
                Layout.fillWidth: true
                Layout.fillHeight: true

                Item {
                    id: deskMockupContainer
                    width: cardDesk.mockW
                    height: cardDesk.mockH
                    anchors.centerIn: parent
                    scale: Math.min(
                        1.0,
                        (deskMockupHost.width  - 8) / width,
                        (deskMockupHost.height - 8) / height
                    )

                    Rectangle {
                        id: deskMockup
                        anchors.fill: parent
                        radius: 14
                        color: "#0e0e12"
                        border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.6)
                        border.width: 1
                        clip: true

                        // ─── Bar at top (same as the dock page's) ───
                        Rectangle {
                            id: barFrameDesk
                            x: cardDesk.barX
                            y: cardDesk.barY
                            width: cardDesk.barW
                            height: cardDesk.barH
                            radius: cardDesk.barH / 2
                            color: ColorUtils.transparentize(Appearance.colors.colLayer0, 0.45)
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.35)
                            border.width: 1

                            MockBarContents { card: cardDesk; showAppIcon: false }
                        }

                        // ─── Dock (same as the dock page's) ───
                        Rectangle {
                            id: dockStripDesk
                            x: cardDesk.dockX
                            y: cardDesk.dockY
                            width: cardDesk.dockW
                            height: cardDesk.dockH
                            radius: Appearance.rounding.large
                            color: "#000000"
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.5)
                            border.width: 1
                            z: 2

                            Row {
                                anchors.left: parent.left
                                anchors.leftMargin: cardDesk.dockPadding
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: cardDesk.dockGap

                                // Pin button
                                Item {
                                    width: cardDesk.dockIconSize
                                    height: cardDesk.dockIconSize
                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "push_pin"
                                        iconSize: cardDesk.dockIconSize - 6
                                        color: Appearance.colors.colOnLayer0
                                        opacity: 0.85
                                    }
                                }

                                // Pinned apps, each with its open-window mark
                                Repeater {
                                    model: cardDesk.dockApps
                                    delegate: Item {
                                        id: deskDockSlot
                                        required property string modelData
                                        width: cardDesk.dockIconSize
                                        height: cardDesk.dockIconSize
                                        IconImage {
                                            anchors.centerIn: parent
                                            implicitSize: cardDesk.dockIconSize
                                            source: Quickshell.iconPath(deskDockSlot.modelData, "image-missing")
                                        }
                                        Rectangle {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            anchors.bottom: parent.bottom
                                            anchors.bottomMargin: -6
                                            width: 10
                                            height: 2
                                            radius: 1
                                            color: Appearance.colors.colOnLayer0
                                            opacity: 0.55
                                        }
                                    }
                                }

                                // App drawer toggle
                                Item {
                                    width: cardDesk.dockIconSize
                                    height: cardDesk.dockIconSize
                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "apps"
                                        iconSize: cardDesk.dockIconSize - 6
                                        color: Appearance.colors.colOnLayer0
                                        opacity: 0.85
                                    }
                                }
                            }
                        }

                        // ─── Desktop menu ───
                        // The dock page's menu card with DesktopMenu.qml's
                        // rows in it, sized like that page's rows.
                        Rectangle {
                            id: deskMenu
                            x: cardDesk.clickX
                            y: cardDesk.clickY
                            width: deskMenuColumn.implicitWidth + cardDesk.menuPad * 2
                            height: deskMenuColumn.implicitHeight + cardDesk.menuPad * 2
                            radius: 12
                            color: Appearance.m3colors.m3surfaceContainer
                            // Fade only, no grow: the real menu fades in
                            // right where the pointer already is.
                            opacity: cardDesk.menuVisible ? 1 : 0
                            visible: opacity > 0
                            z: 7
                            Behavior on opacity {
                                NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                            }

                            ColumnLayout {
                                id: deskMenuColumn
                                anchors {
                                    fill: parent
                                    margins: cardDesk.menuPad
                                }
                                spacing: 0

                                Repeater {
                                    model: cardDesk.menuRows
                                    delegate: ColumnLayout {
                                        id: deskMenuEntry
                                        required property var modelData
                                        required property int index
                                        Layout.fillWidth: true
                                        spacing: 0

                                        ContextMenuSeparator {
                                            visible: deskMenuEntry.modelData.divided === true
                                            implicitHeight: cardDesk.menuSepH
                                        }

                                        // Lit with a state layer rather than the real
                                        // row's hover color, which sits too close to
                                        // the card's own to read at this size.
                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: cardDesk.menuRowH
                                            implicitWidth: Math.max(deskMenuRow.implicitWidth + 24, 144)
                                            radius: 8
                                            color: ColorUtils.transparentize(Appearance.m3colors.m3onSurface,
                                                cardDesk.hoveredRow === deskMenuEntry.index ? 0.88 : 1)
                                            Behavior on color {
                                                animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
                                            }

                                            RowLayout {
                                                id: deskMenuRow
                                                anchors {
                                                    fill: parent
                                                    leftMargin: 10
                                                    rightMargin: 14
                                                }
                                                spacing: 8
                                                MaterialSymbol {
                                                    Layout.alignment: Qt.AlignVCenter
                                                    text: deskMenuEntry.modelData.icon
                                                    iconSize: 13
                                                    rotation: deskMenuEntry.modelData.flipped ? 180 : 0
                                                    color: Appearance.m3colors.m3onSurface
                                                }
                                                StyledText {
                                                    Layout.fillWidth: true
                                                    text: deskMenuEntry.modelData.label
                                                    font.pixelSize: 11
                                                    color: Appearance.m3colors.m3onSurface
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // ─── Cursor cue ───
                        MaterialSymbol {
                            id: deskCursor
                            z: 8
                            text: "arrow_selector_tool"
                            iconSize: 20
                            color: Appearance.colors.colOnLayer0
                            x: cardDesk.cursorX - 4
                            y: cardDesk.cursorY - 4
                            scale: cardDesk.cursorPulse
                            transformOrigin: Item.TopLeft
                            Behavior on scale {
                                NumberAnimation { duration: 120; easing.type: Easing.OutBack }
                            }
                        }
                    }
                }
            }
        }

        // ── Animation timeline ──
        // The pointer comes onto the empty workspace and right-clicks it, and
        // the menu opens at the click. It then runs down every row so each one
        // lights in turn, and comes back up to settle on Personalize Desktop
        // before the menu closes and the loop starts over.
        SequentialAnimation {
            id: deskCycle
            running: cardDesk.visible
            loops: Animation.Infinite

            // Reset
            ScriptAction {
                script: {
                    cardDesk.cursorX = cardDesk.mockW + 60
                    cardDesk.cursorY = cardDesk.mockH * 0.45
                    cardDesk.menuVisible = false
                    cardDesk.cursorPulse = 1.0
                }
            }
            PauseAnimation { duration: 700 }

            // Cursor drifts in onto the bare desktop
            ParallelAnimation {
                NumberAnimation { target: cardDesk; property: "cursorX"; to: cardDesk.clickX; duration: 900; easing.type: Easing.OutCubic }
                NumberAnimation { target: cardDesk; property: "cursorY"; to: cardDesk.clickY; duration: 900; easing.type: Easing.OutCubic }
            }
            PauseAnimation { duration: 350 }

            // Right-click: quick cursor pulse, menu opens at the pointer
            ScriptAction { script: cardDesk.cursorPulse = 0.78 }
            PauseAnimation { duration: 110 }
            ParallelAnimation {
                ScriptAction { script: cardDesk.cursorPulse = 1.0 }
                ScriptAction { script: cardDesk.menuVisible = true }
            }
            PauseAnimation { duration: 700 }

            // Onto the first row
            ParallelAnimation {
                NumberAnimation { target: cardDesk; property: "cursorX"; to: cardDesk.menuHoverX; duration: 380; easing.type: Easing.InOutQuad }
                NumberAnimation { target: cardDesk; property: "cursorY"; to: cardDesk.menuRowCenterY(0); duration: 380; easing.type: Easing.InOutQuad }
            }
            PauseAnimation { duration: 600 }

            // Down past every row to the last
            NumberAnimation { target: cardDesk; property: "cursorY"; to: cardDesk.menuRowCenterY(cardDesk.menuRows.length - 1); duration: 1800; easing.type: Easing.InOutQuad }
            PauseAnimation { duration: 700 }

            // Back up to settle on Personalize Desktop
            NumberAnimation { target: cardDesk; property: "cursorY"; to: cardDesk.menuRowCenterY(1); duration: 900; easing.type: Easing.InOutQuad }
            PauseAnimation { duration: 2200 }

            // Close menu, cursor parks off-screen right for the loop
            ScriptAction { script: cardDesk.menuVisible = false }
            PauseAnimation { duration: 280 }
            NumberAnimation { target: cardDesk; property: "cursorX"; to: cardDesk.mockW + 60; duration: 500; easing.type: Easing.InCubic }
            PauseAnimation { duration: 600 }
        }
    }


    // ── Card 4: Move open windows between workspaces ─────────────────────
    // Same scaffold as card 1 (bar, overview widget, drawer, dock) but
    // the demo starts with two windows already open on workspace 1 and
    // the cursor grabs the right one out of ws 1 and drops it on ws 2.
    component Card4MoveBetweenWorkspaces : Item {
        id: card4

        // Phase 1 state — moving telegram from ws 1 to ws 2
        property bool appPickedUp: false
        property bool appDropped: false
        property real cursorX: 0
        property real cursorY: 0
        property real dragX: 0
        property real dragY: 0
        property bool ws2Hovered: false

        // Phase 2 state — dragging chrome from the drawer onto ws 3
        property bool chromePickedUp: false
        property bool chromeDropped: false
        property real chromeDragX: 0
        property real chromeDragY: 0
        property bool ws3Hovered: false

        // ── Mockup geometry (identical to card 1) ──
        readonly property int mockW: root.mockW
        readonly property int mockH: root.mockH
        readonly property int barH: 22

        readonly property int wsTileW: 100
        readonly property int wsTileH: 60
        readonly property int wsGap: 8
        readonly property int wsCols: 5
        readonly property int wsRows: 2
        readonly property int wsPadding: 12
        readonly property int wsContainerW: wsCols * wsTileW + (wsCols - 1) * wsGap + 2 * wsPadding
        readonly property int wsContainerH: wsRows * wsTileH + (wsRows - 1) * wsGap + 2 * wsPadding
        readonly property int wsContainerX: (mockW - wsContainerW) / 2
        readonly property int wsContainerY: barH + 14
        readonly property int wsAreaX: wsContainerX + wsPadding
        readonly property int wsAreaY: wsContainerY + wsPadding

        // Drawer (visible but no drag-from-drawer happens here)
readonly property var drawerApps: root.drawerApps
        readonly property int drawerCols: 14
        readonly property int drawerRows: 3
        readonly property int drawerIconSize: 16
        readonly property int drawerGap: 8
        readonly property int drawerPadding: 10

        readonly property var dockApps: [
            "keepassxc", "evince", "kitty", "anki", "joplin"
        ]
        readonly property int dockIconSize: 16
        readonly property int dockGap: 8
        readonly property int dockPadding: 8
        readonly property int dockBottomMargin: 10
        readonly property int dockCellCount: dockApps.length + 2
        readonly property real dockW: dockCellCount * dockIconSize + (dockCellCount - 1) * dockGap + 2 * dockPadding
        readonly property real dockH: dockIconSize + 2 * dockPadding
        readonly property real dockLeftX:    (mockW - dockW) / 2
        readonly property real dockRightX:   dockLeftX + dockW
        readonly property real dockCenterY:  mockH - dockBottomMargin - dockH / 2
        readonly property real dockDrawerBtnRightX: dockRightX - dockPadding
        readonly property real cursorParkX: dockDrawerBtnRightX + 4
        readonly property real cursorParkY: dockCenterY
        readonly property int drawerInnerW: drawerCols * drawerIconSize + (drawerCols - 1) * drawerGap
        readonly property int drawerInnerH: drawerRows * drawerIconSize + (drawerRows - 1) * drawerGap
        readonly property int drawerW: drawerInnerW + 2 * drawerPadding
        readonly property int drawerH: drawerInnerH + 2 * drawerPadding
        readonly property int drawerX: (mockW - drawerW) / 2
        readonly property int drawerY: wsContainerY + wsContainerH + 16

        // Two demo apps already open on ws 1.
        //   appA stays on ws 1 — kept on the left half all the way through.
        //   appB is the one the cursor grabs and drops on ws 2.
        readonly property string appA: "spotify"
        readonly property string appB: "telegram"
        // Phase 2: app pulled fresh from the drawer onto ws 3.
        readonly property string chromeApp: "google-chrome"
        readonly property int chromeAppIdx: 1  // index of google-chrome in drawerApps
        readonly property color demoWindowColor: "#FFFFFF"
        readonly property color demoWindowBarColor: "#E8EAED"

        function wsCenter(idx) {
            const col = idx % wsCols
            const row = Math.floor(idx / wsCols)
            return Qt.point(
                wsAreaX + col * (wsTileW + wsGap) + wsTileW / 2,
                wsAreaY + row * (wsTileH + wsGap) + wsTileH / 2
            )
        }
        readonly property point ws1Center: wsCenter(0)
        readonly property point ws2Center: wsCenter(1)
        readonly property point ws3Center: wsCenter(2)
        // Pickup point — middle of ws 1's right half, where appB sits.
        readonly property real demoAppX: ws1Center.x + wsTileW / 4
        readonly property real demoAppY: ws1Center.y

        // Chrome's centre point inside the drawer, used as the
        // phase-2 cursor target / pickup origin.
        function chromeInDrawerX() {
            const col = chromeAppIdx % drawerCols
            return drawerX + drawerPadding + col * (drawerIconSize + drawerGap) + drawerIconSize / 2
        }
        function chromeInDrawerY() {
            const row = Math.floor(chromeAppIdx / drawerCols)
            return drawerY + drawerPadding + row * (drawerIconSize + drawerGap) + drawerIconSize / 2
        }

        RowLayout {
            anchors.fill: parent
            anchors.margins: 28
            spacing: 28

            // Left: title + body
            CardLeftColumn {
                title: Translation.tr("Drag apps to any workspace")
                body: Translation.tr("Open Overview with <b>Super <font face='JetBrains Mono NF'>(󰖳)</font></b>, then drag — move an already-open window from one workspace tile to another, or grab a fresh app from the drawer and drop it on any workspace. Either way, the app lands right where you want it.")
            }

            // Right: animated mockup
            Item {
                id: mockupHost7
                Layout.fillWidth: true
                Layout.fillHeight: true

                Item {
                    id: mockupContainer7
                    width: card4.mockW
                    height: card4.mockH
                    anchors.centerIn: parent
                    scale: Math.min(
                        1.0,
                        (mockupHost7.width  - 8) / width,
                        (mockupHost7.height - 8) / height
                    )

                    Rectangle {
                        id: mockup7
                        anchors.fill: parent
                        radius: 14
                        color: "#0e0e12"
                        border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.6)
                        border.width: 1
                        clip: true

                        // Top bar
                        Rectangle {
                            x: 10; y: 8
                            width: parent.width - 20
                            height: card4.barH - 6
                            radius: (height) / 2
                            color: ColorUtils.transparentize(Appearance.colors.colLayer1, 0.35)
                        }

                        // Overview widget container
                        Rectangle {
                            x: card4.wsContainerX
                            y: card4.wsContainerY
                            width: card4.wsContainerW
                            height: card4.wsContainerH
                            radius: 12
                            color: ColorUtils.transparentize(Appearance.colors.colLayer1, 0.22)
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.55)
                            border.width: 1
                        }

                        // Workspace tiles
                        Repeater {
                            model: card4.wsCols * card4.wsRows
                            delegate: Rectangle {
                                required property int index
                                readonly property int col: index % card4.wsCols
                                readonly property int row: Math.floor(index / card4.wsCols)
                                readonly property bool isActive: index === 0
                                readonly property bool isSource: index === 0   // ws 1 holds the two apps
                                readonly property bool isTarget: index === 1   // ws 2 receives appB
                                readonly property bool isChromeTarget: index === 2 // ws 3 receives chrome
                                x: card4.wsAreaX + col * (card4.wsTileW + card4.wsGap)
                                y: card4.wsAreaY + row * (card4.wsTileH + card4.wsGap)
                                width: card4.wsTileW
                                height: card4.wsTileH
                                radius: 8
                                color: ColorUtils.transparentize(Appearance.colors.colLayer1, 0.14)
                                border.width: isActive ? 2 : 1
                                border.color: isActive
                                    ? Appearance.colors.colOnLayer0
                                    : ((isTarget && card4.ws2Hovered) || (isChromeTarget && card4.ws3Hovered)
                                        ? Appearance.m3colors.m3primary
                                        : ColorUtils.transparentize(Appearance.colors.colOutline, 0.45))
                                Behavior on border.color { ColorAnimation { duration: 180 } }

                                // Workspace number watermark — hidden on
                                // ws 1 (already has apps) and on any
                                // workspace once its window lands.
                                StyledText {
                                    anchors.centerIn: parent
                                    text: (index + 1).toString()
                                    font.pixelSize: 22
                                    font.family: Appearance.font.family.title
                                    color: Appearance.colors.colOnLayer0
                                    opacity: (parent.isSource
                                              || (parent.isTarget && card4.appDropped)
                                              || (parent.isChromeTarget && card4.chromeDropped)) ? 0 : 0.35
                                    Behavior on opacity { NumberAnimation { duration: 220 } }
                                }

                                // ── WS 1 contents — two half-tile windows ──
                                // App A on the left. Spans half the tile
                                // initially; once appB has been dropped on
                                // ws 2, A expands to fill the whole tile,
                                // matching how a Dwindle layout reflows
                                // when its sibling window leaves.
                                Rectangle {
                                    visible: parent.isSource
                                    x: 3
                                    y: 3
                                    width: card4.appDropped ? parent.width - 6 : parent.width / 2 - 4
                                    height: parent.height - 6
                                    radius: 4
                                    color: card4.demoWindowColor
                                    Behavior on width {
                                        NumberAnimation { duration: 320; easing.type: Easing.InOutQuad }
                                    }

                                    Rectangle {
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        height: parent.height * 0.28
                                        color: card4.demoWindowBarColor
                                        topLeftRadius: 4
                                        topRightRadius: 4
                                        bottomLeftRadius: 0
                                        bottomRightRadius: 0
                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.top: parent.top
                                            anchors.leftMargin: 4
                                            anchors.topMargin: 2
                                            width: 12
                                            height: parent.height - 3
                                            radius: 2
                                            color: card4.demoWindowColor
                                        }
                                    }

                                    IconImage {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.verticalCenterOffset: 3
                                        source: Quickshell.iconPath(card4.appA, "image-missing")
                                        implicitSize: 18
                                    }
                                }

                                // App B on the right — dims when the
                                // cursor lifts it, disappears entirely
                                // once the drop completes.
                                Rectangle {
                                    visible: parent.isSource
                                    x: parent.width / 2 + 1
                                    y: 3
                                    width: parent.width / 2 - 4
                                    height: parent.height - 6
                                    radius: 4
                                    color: card4.demoWindowColor
                                    opacity: card4.appDropped
                                        ? 0
                                        : (card4.appPickedUp ? 0.2 : 1)
                                    Behavior on opacity {
                                        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                                    }

                                    Rectangle {
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        height: parent.height * 0.28
                                        color: card4.demoWindowBarColor
                                        topLeftRadius: 4
                                        topRightRadius: 4
                                        bottomLeftRadius: 0
                                        bottomRightRadius: 0
                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.top: parent.top
                                            anchors.leftMargin: 4
                                            anchors.topMargin: 2
                                            width: 12
                                            height: parent.height - 3
                                            radius: 2
                                            color: card4.demoWindowColor
                                        }
                                    }

                                    IconImage {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.verticalCenterOffset: 3
                                        source: Quickshell.iconPath(card4.appB, "image-missing")
                                        implicitSize: 18
                                    }
                                }

                                // ── WS 2 destination — appB appears
                                // here once the drop completes, full
                                // tile, scaling in like card 1's drop.
                                Rectangle {
                                    visible: parent.isTarget
                                    anchors.fill: parent
                                    anchors.margins: 3
                                    radius: 5
                                    color: card4.demoWindowColor
                                    transformOrigin: Item.Center
                                    opacity: (parent.isTarget && card4.appDropped) ? 1.0 : 0.0
                                    scale:   (parent.isTarget && card4.appDropped) ? 1.0 : 0.55
                                    Behavior on opacity { NumberAnimation { duration: 230 } }
                                    Behavior on scale   { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }

                                    Rectangle {
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        height: parent.height * 0.28
                                        color: card4.demoWindowBarColor
                                        topLeftRadius: 5
                                        topRightRadius: 5
                                        bottomLeftRadius: 0
                                        bottomRightRadius: 0
                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.top: parent.top
                                            anchors.leftMargin: 6
                                            anchors.topMargin: 3
                                            width: 18
                                            height: parent.height - 4
                                            radius: 3
                                            color: card4.demoWindowColor
                                        }
                                    }

                                    IconImage {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.verticalCenterOffset: 5
                                        source: Quickshell.iconPath(card4.appB, "image-missing")
                                        implicitSize: 24
                                    }
                                }

                                // ── WS 3 destination — chrome window
                                // appears here after the drawer-drag drop.
                                Rectangle {
                                    visible: parent.isChromeTarget
                                    anchors.fill: parent
                                    anchors.margins: 3
                                    radius: 5
                                    color: card4.demoWindowColor
                                    transformOrigin: Item.Center
                                    opacity: (parent.isChromeTarget && card4.chromeDropped) ? 1.0 : 0.0
                                    scale:   (parent.isChromeTarget && card4.chromeDropped) ? 1.0 : 0.55
                                    Behavior on opacity { NumberAnimation { duration: 230 } }
                                    Behavior on scale   { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }

                                    Rectangle {
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        height: parent.height * 0.28
                                        color: card4.demoWindowBarColor
                                        topLeftRadius: 5
                                        topRightRadius: 5
                                        bottomLeftRadius: 0
                                        bottomRightRadius: 0
                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.top: parent.top
                                            anchors.leftMargin: 6
                                            anchors.topMargin: 3
                                            width: 18
                                            height: parent.height - 4
                                            radius: 3
                                            color: card4.demoWindowColor
                                        }
                                    }

                                    IconImage {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.verticalCenterOffset: 5
                                        source: Quickshell.iconPath(card4.chromeApp, "image-missing")
                                        implicitSize: 24
                                    }
                                }
                            }
                        }

                        // Application drawer container (visual context)
                        Rectangle {
                            x: card4.drawerX
                            y: card4.drawerY
                            width: card4.drawerW
                            height: card4.drawerH
                            radius: 12
                            color: ColorUtils.transparentize(Appearance.colors.colLayer1, 0.28)
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.55)
                            border.width: 1
                        }

                        Repeater {
                            model: card4.drawerApps
                            delegate: IconImage {
                                required property int index
                                required property string modelData
                                function colOf(i) { return i % card4.drawerCols }
                                function rowOf(i) { return Math.floor(i / card4.drawerCols) }
                                x: card4.drawerX + card4.drawerPadding + colOf(index) * (card4.drawerIconSize + card4.drawerGap)
                                y: card4.drawerY + card4.drawerPadding + rowOf(index) * (card4.drawerIconSize + card4.drawerGap)
                                implicitSize: card4.drawerIconSize
                                source: Quickshell.iconPath(modelData, "image-missing")
                                opacity: (modelData === card4.chromeApp && card4.chromePickedUp) ? 0.15 : 1
                                Behavior on opacity { NumberAnimation { duration: 180 } }
                            }
                        }

                        // Dock
                        Rectangle {
                            id: dockStrip7
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: card4.dockBottomMargin
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: card4.dockW
                            height: card4.dockH
                            radius: Math.round(card4.dockH * Appearance.rounding.large / 70)
                            color: ColorUtils.transparentize(Appearance.colors.colLayer1, 0.55)
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.55)
                            border.width: 1

                            Row {
                                anchors.centerIn: parent
                                spacing: card4.dockGap

                                Item {
                                    width: card4.dockIconSize
                                    height: card4.dockIconSize
                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "push_pin"
                                        iconSize: card4.dockIconSize
                                        color: Appearance.colors.colOnLayer0
                                        opacity: 0.85
                                    }
                                }
                                Repeater {
                                    model: card4.dockApps
                                    delegate: IconImage {
                                        required property string modelData
                                        implicitSize: card4.dockIconSize
                                        source: Quickshell.iconPath(modelData, "image-missing")
                                    }
                                }
                                Item {
                                    width: card4.dockIconSize
                                    height: card4.dockIconSize
                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "apps"
                                        iconSize: card4.dockIconSize
                                        color: Appearance.colors.colOnLayer0
                                        opacity: 0.85
                                    }
                                }
                            }
                        }

                        // Drag ghost — appB while in flight
                        IconImage {
                            id: dragGhost7
                            visible: card4.appPickedUp
                            source: Quickshell.iconPath(card4.appB, "image-missing")
                            implicitSize: card4.drawerIconSize + 6
                            x: card4.dragX - implicitSize / 2
                            y: card4.dragY - implicitSize / 2
                            scale: card4.appPickedUp ? 1.08 : 1.0
                            opacity: 0.95
                            Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutBack } }
                        }

                        // Drag ghost — chrome while in flight (phase 2)
                        IconImage {
                            id: chromeDragGhost7
                            visible: card4.chromePickedUp
                            source: Quickshell.iconPath(card4.chromeApp, "image-missing")
                            implicitSize: card4.drawerIconSize + 6
                            x: card4.chromeDragX - implicitSize / 2
                            y: card4.chromeDragY - implicitSize / 2
                            scale: card4.chromePickedUp ? 1.08 : 1.0
                            opacity: 0.95
                            Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutBack } }
                        }

                        // Cursor cue
                        MaterialSymbol {
                            id: cursor7
                            text: "arrow_selector_tool"
                            iconSize: 22
                            color: Appearance.colors.colOnLayer0
                            x: card4.cursorX - 4
                            y: card4.cursorY - 4
                        }
                    }
                }
            }
        }

        // ── Animation timeline ──
        // Two phases per loop:
        //   1. Cursor moves appB (telegram) from ws 1's right half to ws 2.
        //   2. Cursor drops down to the drawer, grabs chrome, drags it
        //      up to ws 3.
        // ws 1 keeps appA after phase 1; ws 2 ends with appB; ws 3 ends
        // with chrome.
        SequentialAnimation {
            id: demoCycle7
            running: card4.visible
            loops: Animation.Infinite

            ScriptAction {
                script: {
                    card4.appPickedUp = false
                    card4.appDropped = false
                    card4.ws2Hovered = false
                    card4.chromePickedUp = false
                    card4.chromeDropped = false
                    card4.ws3Hovered = false
                    card4.cursorX = card4.cursorParkX
                    card4.cursorY = card4.cursorParkY
                    card4.dragX = card4.demoAppX
                    card4.dragY = card4.demoAppY
                    card4.chromeDragX = card4.chromeInDrawerX()
                    card4.chromeDragY = card4.chromeInDrawerY()
                }
            }
            PauseAnimation { duration: 700 }

            // ── Phase 1: move appB from ws 1 → ws 2 ──

            // Cursor approaches appB inside ws 1
            ParallelAnimation {
                NumberAnimation { target: card4; property: "cursorX"; to: card4.demoAppX; duration: 700; easing.type: Easing.OutCubic }
                NumberAnimation { target: card4; property: "cursorY"; to: card4.demoAppY; duration: 700; easing.type: Easing.OutCubic }
            }
            PauseAnimation { duration: 240 }

            // Pick up — ghost spawns at appB's position
            ScriptAction {
                script: {
                    card4.dragX = card4.demoAppX
                    card4.dragY = card4.demoAppY
                    card4.appPickedUp = true
                }
            }
            PauseAnimation { duration: 180 }

            // Drag right to ws 2 (cursor + ghost together)
            ParallelAnimation {
                NumberAnimation { target: card4; property: "cursorX"; to: card4.ws2Center.x; duration: 850; easing.type: Easing.InOutQuad }
                NumberAnimation { target: card4; property: "cursorY"; to: card4.ws2Center.y; duration: 850; easing.type: Easing.InOutQuad }
                NumberAnimation { target: card4; property: "dragX";   to: card4.ws2Center.x; duration: 850; easing.type: Easing.InOutQuad }
                NumberAnimation { target: card4; property: "dragY";   to: card4.ws2Center.y; duration: 850; easing.type: Easing.InOutQuad }
                // Light up ws 2 halfway through the drag
                SequentialAnimation {
                    PauseAnimation { duration: 420 }
                    ScriptAction { script: card4.ws2Hovered = true }
                }
            }
            PauseAnimation { duration: 320 }

            // Drop — ghost disappears, appB lands on ws 2, appB tile
            // on ws 1 fades out.
            ScriptAction {
                script: {
                    card4.appPickedUp = false
                    card4.appDropped = true
                }
            }
            PauseAnimation { duration: 1500 }

            // Fade the ws-2 hover highlight before phase 2
            ScriptAction { script: card4.ws2Hovered = false }
            PauseAnimation { duration: 400 }

            // ── Phase 2: drag chrome from drawer → ws 3 ──

            // Cursor descends to chrome in the drawer
            ParallelAnimation {
                NumberAnimation { target: card4; property: "cursorX"; to: card4.chromeInDrawerX(); duration: 800; easing.type: Easing.OutCubic }
                NumberAnimation { target: card4; property: "cursorY"; to: card4.chromeInDrawerY(); duration: 800; easing.type: Easing.OutCubic }
            }
            PauseAnimation { duration: 240 }

            // Pick up chrome
            ScriptAction {
                script: {
                    card4.chromeDragX = card4.chromeInDrawerX()
                    card4.chromeDragY = card4.chromeInDrawerY()
                    card4.chromePickedUp = true
                }
            }
            PauseAnimation { duration: 180 }

            // Drag chrome up to ws 3 (cursor + ghost together)
            ParallelAnimation {
                NumberAnimation { target: card4; property: "cursorX"; to: card4.ws3Center.x; duration: 950; easing.type: Easing.InOutQuad }
                NumberAnimation { target: card4; property: "cursorY"; to: card4.ws3Center.y; duration: 950; easing.type: Easing.InOutQuad }
                NumberAnimation { target: card4; property: "chromeDragX"; to: card4.ws3Center.x; duration: 950; easing.type: Easing.InOutQuad }
                NumberAnimation { target: card4; property: "chromeDragY"; to: card4.ws3Center.y; duration: 950; easing.type: Easing.InOutQuad }
                SequentialAnimation {
                    PauseAnimation { duration: 450 }
                    ScriptAction { script: card4.ws3Hovered = true }
                }
            }
            PauseAnimation { duration: 350 }

            // Drop — chrome lands on ws 3
            ScriptAction {
                script: {
                    card4.chromePickedUp = false
                    card4.chromeDropped = true
                }
            }
            PauseAnimation { duration: 1700 }

            // Fade the ws-3 hover highlight before reset
            ScriptAction { script: card4.ws3Hovered = false }
            PauseAnimation { duration: 400 }
        }
    }

    // ── Card 1: Tour of the bar ──────────────────────────────────────────
    // Mirrors the bar from card 4 (same anchored 3-zone layout, same
    // pills) but the only animation is a chevron pointer that walks
    // section to section while a callout below the bar fades in a name +
    // description for whichever section is "selected".
    component Card1BarTour : Item {
        id: card1

        // Index into sectionNames/Descs/Xs — drives both the pointer's
        // x position and the callout text.
        property int currentSection: 0
        readonly property int totalSections: 8

        // Walked left to right along the bar, then down to the dock, which is
        // the order someone reading the screen meets them in.
        readonly property var sectionNames: [
            Translation.tr("Now playing"),
            Translation.tr("System tray"),
            Translation.tr("Quick actions"),
            Translation.tr("Clock"),
            Translation.tr("Weather"),
            Translation.tr("Workspaces"),
            Translation.tr("Dock"),
            Translation.tr("App drawer")
        ]
        readonly property var sectionDescs: [
            Translation.tr("Whatever's playing right now. Click to open the full media controls."),
            Translation.tr("Apps running quietly in the background keep an icon here. Click one for its own menu."),
            Translation.tr("Grab a screenshot, pick a color off the screen, or bring up the on-screen keyboard."),
            Translation.tr("Current time. Click to open the calendar and notification feed."),
            Translation.tr("Local weather. Click for the full forecast."),
            Translation.tr("Every workspace at a glance. The highlight shows where you are; the icon shows the workspace's primary window. Click a dot to switch to it."),
            Translation.tr("Pinned apps along the bottom edge, available from every workspace. We'll cover pinning shortly."),
            Translation.tr("Opens the launcher, where all your installed apps are one click away.")
        ]
        // Centre-x of each pointer target. The three pills that move with the
        // bar layout are measured off the pills themselves, so the pointer
        // cannot drift away from what it is naming. The centre group and the
        // dock hold still, and stay tuned by eye.
        readonly property var sectionXs: [
            barX + mockBar8.barRight.x + mockBar8.mediaPill.x + mockBar8.mediaPill.width / 2,
            barX + mockBar8.sysTrayPill.x + mockBar8.sysTrayPill.width / 2,
            260, 310, 356,
            barX + mockBar8.workspacePill.x + mockBar8.workspacePill.width / 2,
            300, 360
        ]
        // Per-section pointer y + arrow direction. Bar sections point up
        // from just below the bar; dock sections point down from just
        // above the dock.
        readonly property var sectionYs: [
            barY + barH + 4,        // Now playing
            barY + barH + 4,        // System tray
            barY + barH + 4,        // Quick actions
            barY + barH + 4,        // Clock
            barY + barH + 4,        // Weather
            barY + barH + 4,        // Workspaces
            mockH - dockBottomMargin - dockH - 4 - 22, // Dock (above dock)
            mockH - dockBottomMargin - dockH - 4 - 22  // App drawer
        ]
        readonly property var sectionPointsDown: [
            false, false, false, false, false, false, true, true
        ]

        // Workspace state for the bar mockup — Chrome on ws 1 so the
        // strip has a recognisable app icon to point at.
        readonly property int currentWs: 0
        readonly property var workspaceApps: [
            ["google-chrome"],
            ["spotify", "telegram"],
            ["org.gnome.Nautilus"],
            ["gimp", "vlc", "blender"],
            ["discord", "obs"],
        ]
        readonly property int totalWs: 10
        function primaryAppFor(ws) {
            const list = workspaceApps[ws] || []
            return list.length > 0 ? list[0] : ""
        }

        // ── Mockup geometry ──
        readonly property int mockW: root.mockW
        readonly property int mockH: root.mockH

        // Bar (identical to card 4's)
        readonly property int barW: root.barW
        readonly property int barH: 30
        readonly property int barX: (mockW - barW) / 2
        readonly property int barY: 12
        readonly property int barPillH: 22
        readonly property int barSlotW: root.barSlotW
        readonly property int barSlotH: root.barSlotH
        readonly property int barSlotR: root.barSlotR
        readonly property int barIconSize: root.barIconSize
        readonly property int barIndicatorInset: root.barIndicatorInset

        // Dock at the bottom — sized like card 4's; joplin is intentionally
        // omitted here so a later card can demo adding it.
        readonly property var dockApps: [
            "keepassxc", "evince", "kitty", "anki"
        ]
        readonly property int dockIconSize: 16
        readonly property int dockGap: 8
        readonly property int dockPadding: 8
        readonly property int dockBottomMargin: 10
        readonly property int dockCellCount: dockApps.length + 2
        readonly property real dockW: dockCellCount * dockIconSize + (dockCellCount - 1) * dockGap + 2 * dockPadding
        readonly property real dockH: dockIconSize + 2 * dockPadding

        // Callout below the pointer
        readonly property int calloutW: 400
        readonly property int calloutH: 130
        readonly property int calloutX: (mockW - calloutW) / 2
        readonly property int calloutY: 120

        RowLayout {
            anchors.fill: parent
            anchors.margins: 28
            spacing: 28

            // Left: title + body
            CardLeftColumn {
                title: Translation.tr("Get to know your bar and dock")
                body: Translation.tr("Two surfaces always within reach. The bar across the top handles status — what's playing, background apps, quick actions, the time, the weather, and your workspaces. The dock at the bottom holds your pinned apps and the app drawer.")
            }

            // Right: animated mockup
            Item {
                id: mockupHost8
                Layout.fillWidth: true
                Layout.fillHeight: true

                Item {
                    id: mockupContainer8
                    width: card1.mockW
                    height: card1.mockH
                    anchors.centerIn: parent
                    scale: Math.min(
                        1.0,
                        (mockupHost8.width  - 8) / width,
                        (mockupHost8.height - 8) / height
                    )

                    Rectangle {
                        id: mockup8
                        anchors.fill: parent
                        radius: 14
                        color: "#0e0e12"
                        border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.6)
                        border.width: 1
                        clip: true

                        // ─── Bar (clone of card 4's) ───
                        Rectangle {
                            id: barFrame8
                            x: card1.barX
                            y: card1.barY
                            width: card1.barW
                            height: card1.barH
                            radius: card1.barH / 2
                            color: ColorUtils.transparentize(Appearance.colors.colLayer0, 0.45)
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.35)
                            border.width: 1
                            z: 2

                            MockBarContents { id: mockBar8; card: card1 }
                        }

                        // ─── Pointer ───
                        // A small primary-coloured chevron that slides
                        // along underneath the bar to whichever section
                        // currentSection is pointing at.
                        MaterialSymbol {
                            id: barPointer
                            text: card1.sectionPointsDown[card1.currentSection]
                                ? "keyboard_arrow_down"
                                : "keyboard_arrow_up"
                            iconSize: 22
                            color: Appearance.m3colors.m3primary
                            x: card1.sectionXs[card1.currentSection] - 11
                            y: card1.sectionYs[card1.currentSection]
                            z: 3
                            Behavior on x {
                                NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
                            }
                            Behavior on y {
                                NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
                            }
                        }

                        // ─── Callout ───
                        // Card centred below the bar; title + body
                        // bound to currentSection. Title font scales
                        // bigger so the section name reads as a heading.
                        Rectangle {
                            id: barCallout
                            x: card1.calloutX
                            y: card1.calloutY
                            width: card1.calloutW
                            height: card1.calloutH
                            radius: 12
                            color: Appearance.m3colors.m3surfaceContainer
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.45)
                            border.width: 1
                            z: 2

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 16
                                spacing: 6

                                StyledText {
                                    Layout.fillWidth: true
                                    text: card1.sectionNames[card1.currentSection]
                                    font {
                                        family: Appearance.font.family.title
                                        pixelSize: Appearance.font.pixelSize.large
                                        variableAxes: Appearance.font.variableAxes.title
                                    }
                                    color: Appearance.m3colors.m3onSurface
                                }
                                StyledText {
                                    Layout.fillWidth: true
                                    text: card1.sectionDescs[card1.currentSection]
                                    font.pixelSize: Appearance.font.pixelSize.normal
                                    color: Appearance.m3colors.m3onSurface
                                    opacity: 0.82
                                    wrapMode: Text.WordWrap
                                    lineHeight: 1.3
                                }
                            }
                        }

                        // ─── Dock (clone of card 4's) ───
                        Rectangle {
                            id: dockStrip8
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: card1.dockBottomMargin
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: card1.dockW
                            height: card1.dockH
                            radius: Math.round(card1.dockH * Appearance.rounding.large / 70)
                            color: ColorUtils.transparentize(Appearance.colors.colLayer1, 0.55)
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.55)
                            border.width: 1

                            Row {
                                anchors.centerIn: parent
                                spacing: card1.dockGap

                                Item {
                                    width: card1.dockIconSize
                                    height: card1.dockIconSize
                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "push_pin"
                                        iconSize: card1.dockIconSize
                                        color: Appearance.colors.colOnLayer0
                                        opacity: 0.85
                                    }
                                }
                                Repeater {
                                    model: card1.dockApps
                                    delegate: IconImage {
                                        required property string modelData
                                        implicitSize: card1.dockIconSize
                                        source: Quickshell.iconPath(modelData, "image-missing")
                                    }
                                }
                                Item {
                                    width: card1.dockIconSize
                                    height: card1.dockIconSize
                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "apps"
                                        iconSize: card1.dockIconSize
                                        color: Appearance.colors.colOnLayer0
                                        opacity: 0.85
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Walk through every section in order. Resets to 0 each time
        // the card becomes visible so the tour always starts at the
        // far-left section.
        Timer {
            interval: 4500
            running: card1.visible
            repeat: true
            onTriggered: card1.currentSection = (card1.currentSection + 1) % card1.totalSections
        }
        onVisibleChanged: if (visible) currentSection = 0
    }

    // ── Card 3: Dock + app drawer walkthrough ───────────────────────────
    // Teaches four mechanics in one loop:
    //   1. Hover the bottom edge to reveal the dock
    //   2. Click the apps button to open the drawer
    //   3. Right-click an app → "Pin to dock"
    //   4. Click an app to launch it on the active workspace
    //
    // Visual primitives + 200ms BezierSpline timings mirror the real
    // shell (Dock.qml elementMoveFast, Overview.qml contentFade,
    // DockContextMenu.qml). The animation cycle loops infinitely.
    component Card3DockAndDrawer : Item {
        id: card3

        // ── Animation state ───────────────────────────────────────────
        property int currentStep: 0
        property real cursorX: 0
        property real cursorY: 0
        property real dockReveal: 0           // 0 = offscreen-below, 1 = visible
        property real drawerOpen: 0           // 0 = hidden, 1 = visible
        property bool ctxMenuOpen: false
        property bool joplinPinned: false     // dock width grows once true
        property real joplinPopScale: 0       // pop-in scale for joplin's new dock slot
        property real clickPulse: 0           // brief cursor scale-up on click
        property bool appLaunched: false

        // ── Mockup geometry (mirrors Card1's layout) ──────────────────
        readonly property int mockW: root.mockW
        readonly property int mockH: root.mockH
        readonly property int barH: 22

        // Workspaces
        readonly property int wsTileW: 100
        readonly property int wsTileH: 60
        readonly property int wsGap: 8
        readonly property int wsCols: 5
        readonly property int wsRows: 2
        readonly property int wsPadding: 12
        readonly property int wsContainerW: wsCols * wsTileW + (wsCols - 1) * wsGap + 2 * wsPadding
        readonly property int wsContainerH: wsRows * wsTileH + (wsRows - 1) * wsGap + 2 * wsPadding
        readonly property int wsContainerX: (mockW - wsContainerW) / 2
        readonly property int wsContainerY: barH + 14
        readonly property int wsAreaX: wsContainerX + wsPadding
        readonly property int wsAreaY: wsContainerY + wsPadding
        readonly property int activeWsIdx: 0

        // Drawer (same 36-app grid as Card1/Card7; joplin at the end)
readonly property var drawerApps: root.drawerApps
        readonly property int joplinIdx: 34
        readonly property int firefoxIdx: 0
        readonly property int drawerCols: 14
        readonly property int drawerRows: 3
        readonly property int drawerIconSize: 16
        readonly property int drawerGap: 8
        readonly property int drawerPadding: 10
        readonly property int drawerInnerW: drawerCols * drawerIconSize + (drawerCols - 1) * drawerGap
        readonly property int drawerInnerH: drawerRows * drawerIconSize + (drawerRows - 1) * drawerGap
        readonly property int drawerW: drawerInnerW + 2 * drawerPadding
        readonly property int drawerH: drawerInnerH + 2 * drawerPadding
        readonly property int drawerX: (mockW - drawerW) / 2
        readonly property int drawerY: wsContainerY + wsContainerH + 16

        // Dock — 4 apps initially; joplinPinned adds a 5th and resizes
        readonly property var baseDockApps: ["keepassxc", "evince", "kitty", "anki"]
        readonly property var dockApps: joplinPinned
            ? baseDockApps.concat(["joplin"])
            : baseDockApps
        readonly property int dockIconSize: 16
        readonly property int dockGap: 8
        readonly property int dockPadding: 8
        readonly property int dockBottomMargin: 10
        readonly property int dockCellCount: dockApps.length + 2
        readonly property real dockW:
            dockCellCount * dockIconSize + (dockCellCount - 1) * dockGap + 2 * dockPadding
        readonly property real dockH: dockIconSize + 2 * dockPadding
        readonly property real dockLeftX: (mockW - dockW) / 2
        readonly property real dockTopY: mockH - dockBottomMargin - dockH
        readonly property real dockCenterY: dockTopY + dockH / 2
        readonly property real dockHiddenOffset: dockH + dockBottomMargin + 8
        readonly property real dockVisualY: dockTopY + (1 - dockReveal) * dockHiddenOffset
        // Drawer button = rightmost dock cell
        readonly property real dockDrawerBtnCenterX:
            dockLeftX + dockPadding + (dockCellCount - 1) * (dockIconSize + dockGap) + dockIconSize / 2

        // Joplin's drawer coords — used to park the cursor on the right
        // icon for the right-click + menu navigation animation.
        readonly property real joplinDrawerX: drawerIconCenterX(joplinIdx)
        readonly property real joplinDrawerY: drawerIconCenterY(joplinIdx)

        // Cursor park (idle, outside the action area)
        readonly property real cursorParkX: mockW - 40
        readonly property real cursorParkY: mockH - 40

        function drawerIconCenterX(idx) {
            const col = idx % drawerCols
            return drawerX + drawerPadding + col * (drawerIconSize + drawerGap) + drawerIconSize / 2
        }
        function drawerIconCenterY(idx) {
            const row = Math.floor(idx / drawerCols)
            return drawerY + drawerPadding + row * (drawerIconSize + drawerGap) + drawerIconSize / 2
        }

        // ── Layout ────────────────────────────────────────────────────
        RowLayout {
            anchors.fill: parent
            anchors.margins: 28
            spacing: 28

            // Left: title + body
            CardLeftColumn {
                title: Translation.tr("The dock and app drawer")
                body: Translation.tr("To see the dock, hover the bottom edge of the screen to get it to slide up. From there, click the app drawer button to open the drawer.<br><br>The dock can hold pinned apps for quick access — right-click any app in the drawer and choose <b>\"Pin to dock\"</b> to add it. The drawer is your launcher — click any app to open it on the active workspace.")
            }

            // Right: animated mockup
            Item {
                id: mockupHost
                Layout.fillWidth: true
                Layout.fillHeight: true

                Item {
                    id: mockupContainer
                    width: card3.mockW
                    height: card3.mockH
                    anchors.centerIn: parent
                    scale: Math.min(
                        1.0,
                        (mockupHost.width  - 8) / width,
                        (mockupHost.height - 8) / height
                    )

                    Rectangle {
                        id: mockup
                        anchors.fill: parent
                        radius: 14
                        color: "#0e0e12"
                        border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.6)
                        border.width: 1
                        clip: true

                        // Top bar
                        Rectangle {
                            x: 10; y: 8
                            width: parent.width - 20
                            height: card3.barH - 6
                            radius: height / 2
                            color: ColorUtils.transparentize(Appearance.colors.colLayer1, 0.35)
                        }

                        // Overview group — fades together with the drawer
                        // (matches Overview.qml's contentFade, which gates
                        // workspaces + drawer with a single opacity).
                        Item {
                            anchors.fill: parent
                            opacity: card3.drawerOpen

                            // Workspaces container
                            Rectangle {
                                x: card3.wsContainerX
                                y: card3.wsContainerY
                                width: card3.wsContainerW
                                height: card3.wsContainerH
                                radius: 12
                                color: ColorUtils.transparentize(Appearance.colors.colLayer1, 0.22)
                                border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.55)
                                border.width: 1
                            }

                            // Workspace tiles
                            Repeater {
                                model: card3.wsCols * card3.wsRows
                                delegate: Rectangle {
                                    required property int index
                                    readonly property int col: index % card3.wsCols
                                    readonly property int row: Math.floor(index / card3.wsCols)
                                    readonly property bool isActive: index === card3.activeWsIdx
                                    x: card3.wsAreaX + col * (card3.wsTileW + card3.wsGap)
                                    y: card3.wsAreaY + row * (card3.wsTileH + card3.wsGap)
                                    width: card3.wsTileW
                                    height: card3.wsTileH
                                    radius: 8
                                    color: ColorUtils.transparentize(Appearance.colors.colLayer1, 0.14)
                                    border.width: isActive ? 2 : 1
                                    border.color: isActive
                                        ? Appearance.colors.colOnLayer0
                                        : ColorUtils.transparentize(Appearance.colors.colOutline, 0.45)

                                    StyledText {
                                        anchors.centerIn: parent
                                        text: (index + 1).toString()
                                        font.pixelSize: 22
                                        font.family: Appearance.font.family.title
                                        color: Appearance.colors.colOnLayer0
                                        opacity: 0.35
                                    }
                                }
                            }
                        }

                        // Drawer container — opacity tracks drawerOpen
                        Rectangle {
                            x: card3.drawerX
                            y: card3.drawerY
                            width: card3.drawerW
                            height: card3.drawerH
                            radius: 12
                            color: ColorUtils.transparentize(Appearance.colors.colLayer1, 0.28)
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.55)
                            border.width: 1
                            opacity: card3.drawerOpen
                        }

                        // Drawer icons
                        Repeater {
                            model: card3.drawerApps
                            delegate: IconImage {
                                required property int index
                                required property string modelData
                                x: card3.drawerIconCenterX(index) - implicitSize / 2
                                y: card3.drawerIconCenterY(index) - implicitSize / 2
                                implicitSize: card3.drawerIconSize
                                source: Quickshell.iconPath(modelData, "image-missing")
                                opacity: card3.drawerOpen
                            }
                        }

                        // Desktop window — Firefox surfaces here after the
                        // overview + drawer fade out. Same OutBack scale
                        // feel as the real shell's window-open animation.
                        Rectangle {
                            id: desktopWindow
                            readonly property real topPad: card3.barH + 16
                            readonly property real bottomPad: card3.dockTopY - 14
                            x: 36
                            y: topPad
                            width: card3.mockW - 72
                            height: bottomPad - topPad
                            radius: 8
                            color: "#FFFFFF"
                            transformOrigin: Item.Center
                            visible: opacity > 0.01
                            opacity: card3.appLaunched ? 1 : 0
                            scale:   card3.appLaunched ? 1 : 0.55
                            Behavior on opacity { NumberAnimation { duration: 230 } }
                            Behavior on scale   { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }

                            // Firefox-ish title bar with a tab pill
                            Rectangle {
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                height: 30
                                color: "#F0F0F4"
                                topLeftRadius: 8
                                topRightRadius: 8
                                bottomLeftRadius: 0
                                bottomRightRadius: 0

                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 10
                                    width: 110
                                    height: parent.height - 8
                                    radius: 5
                                    color: "#FFFFFF"
                                    border.color: "#D0D0D5"
                                    border.width: 1
                                }
                            }

                            IconImage {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.verticalCenterOffset: 15
                                source: Quickshell.iconPath("firefox", "image-missing")
                                implicitSize: 64
                            }
                        }

                        // Dock strip — slides up via dockVisualY
                        Rectangle {
                            id: dockStrip
                            x: card3.dockLeftX
                            y: card3.dockVisualY
                            width: card3.dockW
                            height: card3.dockH
                            radius: Math.round(card3.dockH * Appearance.rounding.large / 70)
                            color: ColorUtils.transparentize(Appearance.colors.colLayer1, 0.55)
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.55)
                            border.width: 1

                            Row {
                                anchors.centerIn: parent
                                spacing: card3.dockGap

                                // Pin button
                                Item {
                                    width: card3.dockIconSize
                                    height: card3.dockIconSize
                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "push_pin"
                                        iconSize: card3.dockIconSize
                                        color: Appearance.colors.colOnLayer0
                                        opacity: 0.85
                                    }
                                }

                                // Pinned apps. Joplin's icon uses joplinPopScale
                                // so it can pop into existence in its new slot
                                // when the user pins it (timeline drives the
                                // overshoot-then-settle scale curve).
                                Repeater {
                                    model: card3.dockApps
                                    delegate: IconImage {
                                        required property string modelData
                                        implicitSize: card3.dockIconSize
                                        source: Quickshell.iconPath(modelData, "image-missing")
                                        scale: modelData === "joplin" ? card3.joplinPopScale : 1
                                        transformOrigin: Item.Center
                                    }
                                }

                                // Drawer toggle button
                                Item {
                                    width: card3.dockIconSize
                                    height: card3.dockIconSize
                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "apps"
                                        iconSize: card3.dockIconSize
                                        color: Appearance.colors.colOnLayer0
                                        opacity: 0.85
                                    }
                                }
                            }
                        }

                        // Right-click context menu — anchored above joplin.
                        // Only "Pin to dock" is shown so the user's eye
                        // tracks straight to the action being taught.
                        Rectangle {
                            id: ctxMenu
                            readonly property real menuW: 116
                            readonly property real menuH: 30
                            x: Math.min(card3.drawerIconCenterX(card3.joplinIdx) + 6,
                                        card3.mockW - menuW - 8)
                            y: card3.drawerIconCenterY(card3.joplinIdx) - menuH - 6
                            width: menuW
                            height: menuH
                            radius: 8
                            color: ColorUtils.transparentize(Appearance.m3colors.m3surfaceContainer, 0.05)
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.55)
                            border.width: 1
                            visible: opacity > 0.01
                            opacity: card3.ctxMenuOpen ? 1 : 0
                            scale:   card3.ctxMenuOpen ? 1 : 0.85
                            transformOrigin: Item.BottomLeft
                            Behavior on opacity {
                                NumberAnimation {
                                    duration: 200
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: [0.34, 0.80, 0.34, 1.00, 1, 1]
                                }
                            }
                            Behavior on scale {
                                NumberAnimation {
                                    duration: 200
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: [0.34, 0.80, 0.34, 1.00, 1, 1]
                                }
                            }

                            Column {
                                anchors.fill: parent
                                anchors.margins: 4
                                spacing: 0

                                Rectangle {
                                    width: parent.width
                                    height: 22
                                    radius: 4
                                    color: "transparent"
                                    Row {
                                        anchors.left: parent.left
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.leftMargin: 6
                                        spacing: 5
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "keep"
                                            iconSize: 12
                                            color: Appearance.colors.colOnLayer0
                                        }
                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: Translation.tr("Pin to dock")
                                            font.pixelSize: 10
                                            color: Appearance.colors.colOnLayer0
                                        }
                                    }
                                }
                            }
                        }

                        // Cursor cue (with brief click pulse)
                        MaterialSymbol {
                            text: "arrow_selector_tool"
                            iconSize: 22 + 6 * card3.clickPulse
                            color: Appearance.colors.colOnLayer0
                            x: card3.cursorX - 4
                            y: card3.cursorY - 4
                        }
                    }
                }
            }
        }

        // ── Animation timeline ────────────────────────────────────────
        // One full loop ≈ 12s. Reset → reveal dock → open drawer →
        // right-click joplin → pin → launch firefox → pause → repeat.
        SequentialAnimation {
            id: demoCycle10
            running: card3.visible
            loops: Animation.Infinite

            ScriptAction {
                script: {
                    card3.currentStep = 0
                    card3.cursorX = card3.cursorParkX
                    card3.cursorY = card3.cursorParkY
                    card3.dockReveal = 0
                    card3.drawerOpen = 0
                    card3.ctxMenuOpen = false
                    card3.joplinPinned = false
                    card3.joplinPopScale = 0
                    card3.appLaunched = false
                    card3.clickPulse = 0
                }
            }
            PauseAnimation { duration: 800 }

            // Step 1: hover the bottom edge → dock slides up
            ScriptAction { script: card3.currentStep = 1 }
            ParallelAnimation {
                NumberAnimation { target: card3; property: "cursorX"; to: card3.mockW / 2; duration: 800; easing.type: Easing.OutCubic }
                NumberAnimation { target: card3; property: "cursorY"; to: card3.mockH - 8; duration: 800; easing.type: Easing.OutCubic }
            }
            NumberAnimation {
                target: card3
                property: "dockReveal"
                to: 1
                duration: 200
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.34, 0.80, 0.34, 1.00, 1, 1]
            }
            PauseAnimation { duration: 1100 }

            // Step 2: click drawer button → drawer fades in
            ScriptAction { script: card3.currentStep = 2 }
            ParallelAnimation {
                NumberAnimation { target: card3; property: "cursorX"; to: card3.dockDrawerBtnCenterX; duration: 600; easing.type: Easing.OutCubic }
                NumberAnimation { target: card3; property: "cursorY"; to: card3.dockCenterY; duration: 600; easing.type: Easing.OutCubic }
            }
            SequentialAnimation {
                NumberAnimation { target: card3; property: "clickPulse"; to: 1; duration: 80 }
                NumberAnimation { target: card3; property: "clickPulse"; to: 0; duration: 140 }
            }
            NumberAnimation {
                target: card3
                property: "drawerOpen"
                to: 1
                duration: 200
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.34, 0.80, 0.34, 1.00, 1, 1]
            }
            PauseAnimation { duration: 1000 }

            // Step 3: right-click joplin → context menu → Pin to dock
            ScriptAction { script: card3.currentStep = 3 }
            ParallelAnimation {
                NumberAnimation { target: card3; property: "cursorX"; to: card3.joplinDrawerX; duration: 800; easing.type: Easing.OutCubic }
                NumberAnimation { target: card3; property: "cursorY"; to: card3.joplinDrawerY; duration: 800; easing.type: Easing.OutCubic }
            }
            SequentialAnimation {
                NumberAnimation { target: card3; property: "clickPulse"; to: 1; duration: 80 }
                NumberAnimation { target: card3; property: "clickPulse"; to: 0; duration: 140 }
            }
            ScriptAction { script: card3.ctxMenuOpen = true }
            PauseAnimation { duration: 750 }

            // Move cursor to the highlighted "Pin to dock" entry
            ParallelAnimation {
                NumberAnimation { target: card3; property: "cursorX"; to: card3.joplinDrawerX + 50; duration: 500; easing.type: Easing.OutCubic }
                NumberAnimation { target: card3; property: "cursorY"; to: card3.joplinDrawerY - 21; duration: 500; easing.type: Easing.OutCubic }
            }
            SequentialAnimation {
                NumberAnimation { target: card3; property: "clickPulse"; to: 1; duration: 80 }
                NumberAnimation { target: card3; property: "clickPulse"; to: 0; duration: 140 }
            }
            ScriptAction { script: card3.ctxMenuOpen = false }
            PauseAnimation { duration: 240 }

            // Pop joplin into its new dock slot: overshoot to 1.25 then
            // settle to 1.0. Mirrors the feel of pinning an app in the
            // real shell — the new icon appears right where it lands.
            ScriptAction {
                script: {
                    card3.joplinPinned = true
                    card3.joplinPopScale = 0
                }
            }
            NumberAnimation { target: card3; property: "joplinPopScale"; to: 1.25; duration: 180; easing.type: Easing.OutQuad }
            NumberAnimation { target: card3; property: "joplinPopScale"; to: 1.0;  duration: 220; easing.type: Easing.InOutQuad }
            PauseAnimation { duration: 1000 }

            // Step 4: click firefox → drawer closes, window opens on ws1
            ScriptAction { script: card3.currentStep = 4 }
            ParallelAnimation {
                NumberAnimation { target: card3; property: "cursorX"; to: card3.drawerIconCenterX(card3.firefoxIdx); duration: 800; easing.type: Easing.OutCubic }
                NumberAnimation { target: card3; property: "cursorY"; to: card3.drawerIconCenterY(card3.firefoxIdx); duration: 800; easing.type: Easing.OutCubic }
            }
            SequentialAnimation {
                NumberAnimation { target: card3; property: "clickPulse"; to: 1; duration: 80 }
                NumberAnimation { target: card3; property: "clickPulse"; to: 0; duration: 140 }
            }
            // Overview + drawer fade out first; only then does the
            // desktop window scale in — reads as "shell gets out of
            // the way, then the app appears."
            NumberAnimation {
                target: card3
                property: "drawerOpen"
                to: 0
                duration: 200
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.34, 0.80, 0.34, 1.00, 1, 1]
            }
            PauseAnimation { duration: 80 }
            ScriptAction { script: card3.appLaunched = true }
            PauseAnimation { duration: 1800 }
        }
    }

    // ── Card 5: Drag a file across workspaces via the bar ───────────────
    // The bar's workspace pill strip has a DropArea that scrolls workspaces
    // when a drag hovers near its edges (Workspaces.qml:108). Mock that:
    //   1. Lift a file out of a Nautilus window on ws1
    //   2. Hover the cursor over the right side of the bar's pill strip
    //   3. Active workspace scrolls ws1 → ws2 → ws3; canvas slides like
    //      real Hyprland's workspace transition
    //   4. Drop the file on a Downloads window now visible on ws3
    component Card5FileDragViaBar : Item {
        id: card5

        // ── State ─────────────────────────────────────────────────────
        property int currentStep: 0
        property real cursorX: 0
        property real cursorY: 0
        property real dragX: 0
        property real dragY: 0
        property real clickPulse: 0
        property bool filePickedUp: false
        property int activeWs: 0          // 0 = ws1 (src), 1 = ws2, 2 = ws3 (dest)
        property bool fileDropped: false
        // Drag-over-pill state — drives the BarGroup-style glow and the
        // dot-to-chevron swap on the workspace pill.
        property bool barDragActive: false

        // ── Mockup geometry ──────────────────────────────────────────
        readonly property int mockW: root.mockW
        readonly property int mockH: root.mockH

        // Bar — same compact sizing as Card8's bar tour, so the user
        // sees the workspace pill in the context of the full top bar
        // (active window, media, workspaces, clock, weather, tray).
        readonly property int barW: root.barW
        readonly property int barH: 30
        readonly property int barX: (mockW - barW) / 2
        readonly property int barY: 12

        // Workspace pill — Card8 PillBg dimensions. Slots are small but
        // the new feedback (glow, chevrons, next-pill preview, progress
        // fill) still reads at this scale.
        readonly property int pillCount: 10
        readonly property int barSlotW: root.barSlotW
        readonly property int barSlotH: root.barSlotH
        readonly property int barSlotR: root.barSlotR
        readonly property int barIconSize: root.barIconSize
        readonly property int barIndicatorInset: root.barIndicatorInset
        readonly property int barPillPadH: 5
        readonly property int barPillPadV: 3
        readonly property int barStripW: pillCount * barSlotW
        readonly property int barPillW: barStripW + 2 * barPillPadH
        readonly property int barPillH: barSlotH + 2 * barPillPadV
        // Where the workspace pill actually sits, which the cursor and the
        // dragged file are steered by. The pill anchors itself against the
        // right end of the bar off this same margin, so the two cannot drift
        // apart and leave the file dropping onto empty bar.
        readonly property int barPillRightMargin: 10
        readonly property int barPillLeftMargin: 10
        // The workspace pill is against the left edge, so the slots the drag
        // aims at are measured from there. Shared with the pill's own anchor
        // below so the two cannot drift apart.
        readonly property int barPillX: barX + barPillLeftMargin
        readonly property int barPillY: barY + (barH - barPillH) / 2
        readonly property int barStripX: barPillX + barPillPadH
        readonly property int barStripY: barPillY + barPillPadV
        function barSlotCenterX(idx) { return barStripX + idx * barSlotW + barSlotW / 2 }
        readonly property real barSlotCenterY: barStripY + barSlotH / 2

        // Workspace canvas (the filmstrip viewport below the bar)
        readonly property int canvasX: 16
        readonly property int canvasY: barY + barH + 12
        readonly property int canvasW: mockW - 32
        readonly property int canvasH: mockH - canvasY - 12

        // Nautilus window dimensions — same width as the bar so the
        // window fills the canvas like Card6FileManager's screenshot.
        // Height tracks the 1912×1034 aspect with no letterboxing.
        readonly property int winW: barW
        readonly property int winH: Math.round(winW * 1034 / 1912)
        readonly property int winLocalX: (canvasW - winW) / 2
        // Anchor the Nautilus window to the top of the canvas (= barY +
        // barH + 12) so it sits exactly where Card6FileManager's storeY
        // does, instead of being centred vertically.
        readonly property int winLocalY: 0

        // File icon position inside its workspace's window
        readonly property int sidebarW: 60
        readonly property int fileLocalX: winLocalX + sidebarW + (winW - sidebarW) / 2
        readonly property int fileLocalY: winLocalY + 22 + (winH - 22) * 0.45

        readonly property string imageDir: root.imageDir

        // Mockup-coordinate helpers for the cursor / ghost
        function fileMockX() { return canvasX + fileLocalX }
        function fileMockY() { return canvasY + fileLocalY }
        function destMockX() { return canvasX + winLocalX + sidebarW + (winW - sidebarW) / 2 }
        function destMockY() { return canvasY + winLocalY + 22 + (winH - 22) * 0.45 }

        // Cursor park
        readonly property real cursorParkX: mockW - 40
        readonly property real cursorParkY: canvasY + canvasH - 16

        // ── Layout ────────────────────────────────────────────────────
        RowLayout {
            anchors.fill: parent
            anchors.margins: 28
            spacing: 28

            // Left: title + body
            CardLeftColumn {
                title: Translation.tr("Drag files between workspaces with the bar")
                body: Translation.tr("Grab a file and hover the workspace pill in the bar — it lights up and the dots fan out into arrows showing the scroll direction. Slide right to advance workspaces, left to go back, and drop the file into any app on the new workspace without ever opening the overview.")
            }

            // Right: animated mockup
            Item {
                id: mockupHost11
                Layout.fillWidth: true
                Layout.fillHeight: true

                Item {
                    id: mockupContainer11
                    width: card5.mockW
                    height: card5.mockH
                    anchors.centerIn: parent
                    scale: Math.min(
                        1.0,
                        (mockupHost11.width  - 8) / width,
                        (mockupHost11.height - 8) / height
                    )

                    Rectangle {
                        anchors.fill: parent
                        radius: 14
                        color: "#0e0e12"
                        border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.6)
                        border.width: 1
                        clip: true

                        // ─── Bar (clone of Card8's bar layout) ───
                        // Full bar context: active window + media pill +
                        // workspace pill + clock + weather + system tray.
                        // The workspace pill weaves in the new feedback
                        // features (glow, chevrons, next-pill preview,
                        // progress fill) so the user sees those changes
                        // applied inside a real-feeling bar.
                        Rectangle {
                            id: barFrame11
                            x: card5.barX
                            y: card5.barY
                            width: card5.barW
                            height: card5.barH
                            radius: card5.barH / 2
                            color: ColorUtils.transparentize(Appearance.colors.colLayer0, 0.45)
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.35)
                            border.width: 1
                            z: 2

                            // The tray sits past the workspaces, the way the
                            // other panels draw it.
                            Rectangle {
                                id: sysTray11
                                anchors.left: workspacePill11.right
                                anchors.leftMargin: 3
                                anchors.verticalCenter: parent.verticalCenter
                                height: card5.barPillH
                                width: trayIcons11.implicitWidth + 12
                                radius: 8
                                color: Appearance.colors.colLayer1
                                Row {
                                    id: trayIcons11
                                    anchors.centerIn: parent
                                    spacing: 6
                                    TrayAppIcon { anchors.verticalCenter: parent.verticalCenter; trayIcon: "discord-tray.svg" }
                                    TrayAppIcon { anchors.verticalCenter: parent.verticalCenter; trayIcon: "steam_tray_mono.svg" }
                                }
                            }

                            // Now playing, in the right-hand group where the
                            // shipped layout puts it.
                            Rectangle {
                                id: mediaPill11
                                anchors.right: sysTrayPill11.left
                                anchors.rightMargin: 3
                                anchors.verticalCenter: parent.verticalCenter
                                height: card5.barPillH
                                width: mediaRow11.implicitWidth + 12
                                radius: 8
                                color: Appearance.colors.colLayer1
                                Row {
                                    id: mediaRow11
                                    anchors.centerIn: parent
                                    spacing: 4
                                    Rectangle {
                                        width: 12; height: 12; radius: 6
                                        color: "#FFFFFF"
                                        anchors.verticalCenter: parent.verticalCenter
                                        MaterialSymbol {
                                            anchors.centerIn: parent
                                            text: "music_note"
                                            iconSize: 9
                                            color: "#202024"
                                        }
                                    }
                                    StyledText {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "Subnautica 2 LAU…"
                                        font.pixelSize: 8
                                        color: Appearance.colors.colOnLayer1
                                        elide: Text.ElideRight
                                        width: 70
                                    }
                                }
                            }

                            // Workspace pill — with new feedback features
                            Rectangle {
                                id: workspacePill11
                                anchors.left: parent.left
                                anchors.leftMargin: card5.barPillLeftMargin
                                anchors.verticalCenter: parent.verticalCenter
                                height: card5.barPillH
                                width: card5.barPillW
                                radius: 8
                                color: card5.barDragActive
                                    ? ColorUtils.transparentize(Appearance.colors.colPrimary, 0.82)
                                    : Appearance.colors.colLayer1
                                border.color: card5.barDragActive
                                    ? Appearance.colors.colPrimary
                                    : "transparent"
                                border.width: card5.barDragActive ? 1.5 : 0
                                Behavior on color        { ColorAnimation  { duration: 220 } }
                                Behavior on border.color { ColorAnimation  { duration: 220 } }
                                Behavior on border.width { NumberAnimation { duration: 220 } }

                                Item {
                                    id: workspaceStrip11
                                    anchors.centerIn: parent
                                    implicitWidth: card5.barStripW
                                    implicitHeight: card5.barSlotH

                                    // Active indicator
                                    Rectangle {
                                        id: activeIndicator11
                                        x: card5.activeWs * card5.barSlotW + card5.barIndicatorInset
                                        y: (card5.barSlotH - height) / 2
                                        width: card5.barSlotW - 2 * card5.barIndicatorInset
                                        height: card5.barSlotW - 2 * card5.barIndicatorInset
                                        radius: height / 2
                                        color: Appearance.m3colors.m3primary
                                        opacity: 0.9
                                        z: 2
                                        Behavior on x { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }
                                    }

                                    // Dots / chevrons row
                                    Row {
                                        z: 3
                                        anchors.fill: parent
                                        Repeater {
                                            model: card5.pillCount
                                            delegate: Item {
                                                required property int index
                                                width: card5.barSlotW
                                                height: card5.barSlotH

                                                readonly property real centerIdx: (card5.pillCount - 1) / 2
                                                readonly property bool isLeft: index < centerIdx - 0.5
                                                readonly property bool isRight: index > centerIdx + 0.5
                                                readonly property bool isMiddle: !isLeft && !isRight
                                                readonly property bool isActive: index === card5.activeWs

                                                Rectangle {
                                                    anchors.centerIn: parent
                                                    width: card5.barSlotR * 2
                                                    height: card5.barSlotR * 2
                                                    radius: width / 2
                                                    color: parent.isActive
                                                        ? Appearance.m3colors.m3onPrimary
                                                        : Appearance.colors.colOnLayer0
                                                    opacity: card5.barDragActive && !parent.isMiddle
                                                        ? 0
                                                        : (parent.isActive ? 1 : 0.35)
                                                    Behavior on opacity { NumberAnimation { duration: 220 } }
                                                }

                                                MaterialSymbol {
                                                    anchors.centerIn: parent
                                                    text: parent.isLeft ? "chevron_left" : "chevron_right"
                                                    iconSize: card5.barSlotW * 0.85
                                                    color: parent.isActive
                                                        ? Appearance.m3colors.m3onPrimary
                                                        : Appearance.colors.colOnLayer0
                                                    visible: opacity > 0.01
                                                    opacity: card5.barDragActive
                                                             && !parent.isMiddle
                                                             && !parent.isActive ? 0.95 : 0
                                                    Behavior on opacity { NumberAnimation { duration: 220 } }
                                                }
                                            }
                                        }
                                    }

                                    // App icon overlay on active workspace
                                    IconImage {
                                        z: 4
                                        readonly property string app:
                                              card5.activeWs === 0 ? "org.gnome.Nautilus"
                                            : card5.activeWs === 2 ? "org.gnome.Nautilus"
                                            : ""
                                        visible: app !== ""
                                        implicitSize: card5.barIconSize
                                        x: card5.activeWs * card5.barSlotW + (card5.barSlotW - implicitSize) / 2
                                        y: (card5.barSlotH - implicitSize) / 2
                                        source: app !== "" ? Quickshell.iconPath(app, "image-missing") : ""
                                        Behavior on x { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }
                                    }
                                }
                            }

                            // The status icons against the right edge, past
                            // what is playing, the way the bar orders them.
                            Rectangle {
                                id: sysTrayPill11
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.rightMargin: card5.barPillRightMargin
                                height: card5.barPillH
                                width: trayRow11.implicitWidth + 12
                                radius: 8
                                color: Appearance.colors.colLayer1
                                Row {
                                    id: trayRow11
                                    anchors.centerIn: parent
                                    spacing: 6
                                    MaterialSymbol {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "volume_up"; iconSize: 10
                                        color: Appearance.colors.colOnLayer1
                                    }
                                    MaterialSymbol {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "lan"; iconSize: 10
                                        color: Appearance.colors.colOnLayer1
                                    }
                                    MaterialSymbol {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "bluetooth"; iconSize: 10
                                        color: Appearance.colors.colOnLayer1
                                    }
                                    MaterialSymbol {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "settings"; iconSize: 10
                                        color: Appearance.colors.colOnLayer1
                                    }
                                }
                            }

                            // Clock + weather row, in the middle of the bar
                            Row {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.verticalCenter: parent.verticalCenter
                                Rectangle {
                                    height: card5.barPillH
                                    width: utilRow11.implicitWidth + 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    radius: 8
                                    color: Appearance.colors.colLayer1
                                    Row {
                                        id: utilRow11
                                        anchors.centerIn: parent
                                        spacing: 5
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "screenshot_region"; iconSize: 10
                                            color: Appearance.colors.colOnLayer1
                                        }
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "videocam"; iconSize: 10
                                            color: Appearance.colors.colOnLayer1
                                        }
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "mic"; iconSize: 10
                                            color: Appearance.colors.colOnLayer1
                                        }
                                    }
                                }
                                spacing: 4
                                Rectangle {
                                    height: card5.barPillH
                                    width: clockText11.implicitWidth + 16
                                    anchors.verticalCenter: parent.verticalCenter
                                    radius: 8
                                    color: Appearance.colors.colLayer1
                                    StyledText {
                                        id: clockText11
                                        anchors.centerIn: parent
                                        text: "9:41 AM"
                                        font.pixelSize: 10
                                        color: Appearance.colors.colOnLayer1
                                    }
                                }
                                Rectangle {
                                    height: card5.barPillH
                                    width: weatherRow11.implicitWidth + 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    radius: 8
                                    color: Appearance.colors.colLayer1
                                    Row {
                                        id: weatherRow11
                                        anchors.centerIn: parent
                                        spacing: 2
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "clear_day"
                                            iconSize: 11
                                            color: Appearance.colors.colOnLayer1
                                        }
                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "73°F"
                                            font.pixelSize: 9
                                            color: Appearance.colors.colOnLayer1
                                        }
                                    }
                                }
                            }
                        }

                        // ─── Workspace canvas (filmstrip) ───
                        // 3 ws slots placed side-by-side; the strip's x
                        // translates left as activeWs advances, matching
                        // Hyprland's horizontal workspace transition.
                        Item {
                            id: canvas
                            x: card5.canvasX
                            y: card5.canvasY
                            width: card5.canvasW
                            height: card5.canvasH
                            clip: true

                            Item {
                                id: filmstrip
                                width: card5.canvasW * 3
                                height: card5.canvasH
                                x: -card5.activeWs * card5.canvasW
                                Behavior on x {
                                    NumberAnimation { duration: 400; easing.type: Easing.OutCubic }
                                }

                                // Source Nautilus on ws1 (slot 0)
                                Item {
                                    id: sourceNautilus
                                    x: card5.winLocalX
                                    y: card5.winLocalY
                                    width: card5.winW
                                    height: card5.winH

                                    Image {
                                        anchors.fill: parent
                                        source: card5.imageDir + "/files-downloads.webp"
                                        sourceSize: Qt.size(Math.max(1, Math.ceil(sourceNautilus.width * Screen.devicePixelRatio)), Math.max(1, Math.ceil(sourceNautilus.height * Screen.devicePixelRatio)))
                                        fillMode: Image.PreserveAspectFit
                                        smooth: true
                                        asynchronous: true
                                        layer.enabled: card5.visible
                                        layer.effect: OpacityMask {
                                            maskSource: Rectangle {
                                                width: sourceNautilus.width
                                                height: sourceNautilus.height
                                                radius: 8
                                            }
                                        }
                                    }

                                    // File icon (source) — dims while picked up
                                    Item {
                                        x: card5.sidebarW + (card5.winW - card5.sidebarW) / 2 - width / 2
                                        y: 22 + (card5.winH - 22) * 0.45 - height / 2
                                        width: 52
                                        height: 68
                                        opacity: card5.filePickedUp ? 0.2 : 1
                                        Behavior on opacity { NumberAnimation { duration: 180 } }

                                        Image {
                                            anchors.top: parent.top
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            width: 46
                                            height: 46
                                            source: card5.imageDir + "/generic-file.svg"
                                            sourceSize.width: 64
                                            sourceSize.height: 64
                                            smooth: true
                                            asynchronous: true
                                        }
                                        StyledText {
                                            anchors.bottom: parent.bottom
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: "notes.txt"
                                            font.pixelSize: 12
                                            color: "#FFFFFF"
                                        }
                                    }
                                }

                                // ws2 placeholder (slot 1) — just a faint
                                // empty workspace so the slide reads as
                                // moving across real workspaces.
                                Item {
                                    x: card5.canvasW + card5.winLocalX
                                    y: card5.winLocalY
                                    width: card5.winW
                                    height: card5.winH
                                    StyledText {
                                        anchors.centerIn: parent
                                        text: "2"
                                        font.pixelSize: 96
                                        font.family: Appearance.font.family.title
                                        color: Appearance.colors.colOnLayer0
                                        opacity: 0.08
                                    }
                                }

                                // Destination Nautilus on ws3 (slot 2)
                                Item {
                                    id: destNautilus
                                    x: card5.canvasW * 2 + card5.winLocalX
                                    y: card5.winLocalY
                                    width: card5.winW
                                    height: card5.winH

                                    Image {
                                        anchors.fill: parent
                                        source: card5.imageDir + "/files-documents.webp"
                                        sourceSize: Qt.size(Math.max(1, Math.ceil(destNautilus.width * Screen.devicePixelRatio)), Math.max(1, Math.ceil(destNautilus.height * Screen.devicePixelRatio)))
                                        fillMode: Image.PreserveAspectFit
                                        smooth: true
                                        asynchronous: true
                                        layer.enabled: card5.visible
                                        layer.effect: OpacityMask {
                                            maskSource: Rectangle {
                                                width: destNautilus.width
                                                height: destNautilus.height
                                                radius: 8
                                            }
                                        }
                                    }

                                    // Dropped file — scale-in OutBack
                                    Item {
                                        x: card5.sidebarW + (card5.winW - card5.sidebarW) / 2 - width / 2
                                        y: 22 + (card5.winH - 22) * 0.45 - height / 2
                                        width: 52
                                        height: 68
                                        transformOrigin: Item.Center
                                        visible: opacity > 0.01
                                        opacity: card5.fileDropped ? 1 : 0
                                        scale:   card5.fileDropped ? 1 : 0.55
                                        Behavior on opacity { NumberAnimation { duration: 230 } }
                                        Behavior on scale   { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }

                                        Image {
                                            anchors.top: parent.top
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            width: 46
                                            height: 46
                                            source: card5.imageDir + "/generic-file.svg"
                                            sourceSize.width: 64
                                            sourceSize.height: 64
                                            smooth: true
                                            asynchronous: true
                                        }
                                        StyledText {
                                            anchors.bottom: parent.bottom
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: "notes.txt"
                                            font.pixelSize: 12
                                            color: "#FFFFFF"
                                        }
                                    }
                                }
                            }
                        }

                        // Drag ghost (file follows the cursor while picked up)
                        Item {
                            visible: card5.filePickedUp
                            x: card5.dragX - width / 2
                            y: card5.dragY - height / 2
                            width: 52
                            height: 68
                            opacity: 0.92
                            scale: card5.filePickedUp ? 1.08 : 1
                            transformOrigin: Item.Center
                            Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutBack } }
                            z: 4

                            Image {
                                anchors.top: parent.top
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 46
                                height: 46
                                source: card5.imageDir + "/generic-file.svg"
                                sourceSize.width: 64
                                sourceSize.height: 64
                                smooth: true
                                asynchronous: true
                            }
                            StyledText {
                                anchors.bottom: parent.bottom
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "notes.txt"
                                font.pixelSize: 12
                                color: "#FFFFFF"
                            }
                        }

                        // Cursor cue
                        MaterialSymbol {
                            text: "arrow_selector_tool"
                            iconSize: 22 + 6 * card5.clickPulse
                            color: Appearance.colors.colOnLayer0
                            x: card5.cursorX - 4
                            y: card5.cursorY - 4
                            z: 5
                        }
                    }
                }
            }
        }

        // ── Animation timeline ────────────────────────────────────────
        // One loop ≈ 11s. Reset → grab file → drag up to right side of
        // pills → workspaces scroll ws1→ws2→ws3 → descend onto dest →
        // drop → pause → repeat.
        SequentialAnimation {
            id: demoCycle11
            running: card5.visible
            loops: Animation.Infinite

            ScriptAction {
                script: {
                    card5.currentStep = 0
                    card5.cursorX = card5.cursorParkX
                    card5.cursorY = card5.cursorParkY
                    card5.dragX = card5.fileMockX()
                    card5.dragY = card5.fileMockY()
                    card5.filePickedUp = false
                    card5.activeWs = 0
                    card5.barDragActive = false
                    card5.fileDropped = false
                    card5.clickPulse = 0
                }
            }
            PauseAnimation { duration: 700 }

            // Cursor approaches the file in the source Nautilus
            ParallelAnimation {
                NumberAnimation { target: card5; property: "cursorX"; to: card5.fileMockX(); duration: 700; easing.type: Easing.OutCubic }
                NumberAnimation { target: card5; property: "cursorY"; to: card5.fileMockY(); duration: 700; easing.type: Easing.OutCubic }
            }
            PauseAnimation { duration: 220 }

            // Pick up
            ScriptAction {
                script: {
                    card5.dragX = card5.fileMockX()
                    card5.dragY = card5.fileMockY()
                    card5.filePickedUp = true
                }
            }
            PauseAnimation { duration: 180 }

            // Drag up onto the bar pill — cursor lands on slot 8 (index 7,
            // right side). barDragActive flips on once the cursor reaches
            // the pill (the pill glows + dots fan into chevrons).
            ParallelAnimation {
                NumberAnimation { target: card5; property: "cursorX"; to: card5.barSlotCenterX(7); duration: 800; easing.type: Easing.InOutQuad }
                NumberAnimation { target: card5; property: "cursorY"; to: card5.barSlotCenterY; duration: 800; easing.type: Easing.InOutQuad }
                NumberAnimation { target: card5; property: "dragX"; to: card5.barSlotCenterX(7); duration: 800; easing.type: Easing.InOutQuad }
                NumberAnimation { target: card5; property: "dragY"; to: card5.barSlotCenterY; duration: 800; easing.type: Easing.InOutQuad }
                SequentialAnimation {
                    PauseAnimation { duration: 450 }
                    ScriptAction { script: card5.barDragActive = true }
                }
            }
            PauseAnimation { duration: 300 }

            // Scroll ws1 → ws2 → ws3
            PauseAnimation { duration: 480 }
            ScriptAction { script: card5.activeWs = 1 }
            PauseAnimation { duration: 480 }
            ScriptAction { script: card5.activeWs = 2 }
            PauseAnimation { duration: 500 }

            // Cursor + ghost descend onto the destination window. Glow
            // clears partway down as the cursor leaves the pill strip.
            ParallelAnimation {
                NumberAnimation { target: card5; property: "cursorX"; to: card5.destMockX(); duration: 850; easing.type: Easing.OutCubic }
                NumberAnimation { target: card5; property: "cursorY"; to: card5.destMockY(); duration: 850; easing.type: Easing.OutCubic }
                NumberAnimation { target: card5; property: "dragX"; to: card5.destMockX(); duration: 850; easing.type: Easing.OutCubic }
                NumberAnimation { target: card5; property: "dragY"; to: card5.destMockY(); duration: 850; easing.type: Easing.OutCubic }
                SequentialAnimation {
                    PauseAnimation { duration: 200 }
                    ScriptAction { script: card5.barDragActive = false }
                }
            }
            PauseAnimation { duration: 280 }

            // Drop on ws3 — ghost vanishes, file scales into the dest window
            ScriptAction {
                script: {
                    card5.filePickedUp = false
                    card5.fileDropped = true
                }
            }
            PauseAnimation { duration: 1800 }
        }
    }

    // ── Card 7: App Showcase (tabs version) ────────────────────────────
    // Combines Files / Settings / App Store into a single panel with
    // tab-style headers on the left column. Each tab's underline
    // doubles as a progress bar — it fills from 0 to full width over
    // sectionDuration, then snaps to the next tab.
    component Card7AppShowcaseTabs : Item {
        id: card7

        // State
        property int currentSection: 0
        property int currentImage: 0
        property real progressFraction: 0

        // Section content. Titles and bodies are the exact same strings
        // the standalone Files/Settings/App Store cards (Card6, Card9,
        // Card5) use, so this tabbed view reads identically to the
        // single-app pages.
        readonly property var sectionTabs: [
            Translation.tr("Files"),
            Translation.tr("Settings"),
            Translation.tr("App Store")
        ]
        readonly property var sectionTitles: [
            Translation.tr("Manage your files and downloads"),
            Translation.tr("Make it yours in Settings"),
            Translation.tr("Find new apps in the App Store")
        ]
        readonly property var sectionBodies: [
            Translation.tr("Open Files to browse your Home folder, Documents, Downloads, Pictures, and more. Drop any folder into the sidebar to bookmark it for quick access later."),
            Translation.tr("Settings is one place for everything you can tune — wallpaper, themes, what shows on the bar, workspace layout, keybinds, account info, OS updates, and system recovery. Tweak the small stuff or rebuild your workflow from scratch."),
            Translation.tr("Open the App Store to browse curated categories, search by name, and install — or uninstall — anything you find. It also keeps every installed app up to date for you.")
        ]
        readonly property var sectionImages: [
            ["files-home.webp", "files-home-custom.webp"],
            ["settings-1.webp", "settings-2.webp", "settings-3.webp", "settings-4.webp", "settings-5.webp", "settings-6.webp", "settings-7.webp"],
            ["store-1.webp", "store-2.webp", "store-3.webp"]
        ]
        readonly property var sectionIcons: [
            "system-file-manager.svg",
            "settings-icon.svg",
            "org.gnome.Software.svg"
        ]

        // Per-section timing. Each tab runs for as long as its
        // standalone card would: imageCount × imageCycleInterval. The
        // image-cycle interval also matches the standalone card, so
        // each screenshot rotation feels identical on a single tab
        // and on the merged view.
        //   Files     (Card6): 2 images × 4500ms =  9000ms
        //   Settings  (Card9): 7 images × 2500ms = 17500ms
        //   App Store (Card5): 3 images × 2400ms =  7200ms
        // Per-image intervals tuned so each section gets enough dwell
        // time on screen before auto-advancing. App Store has only 3
        // images, so its per-image interval is bumped to keep its
        // total section duration in line with the others.
        // Files     (2 images × 6750ms) = 13500ms
        // Settings  (7 images × 2750ms) = 19250ms
        // App Store (3 images × 4500ms) = 13500ms
        readonly property var sectionImageIntervals: [6750, 2750, 4500]
        readonly property var sectionDurations: [
            sectionImageIntervals[0] * sectionImages[0].length,
            sectionImageIntervals[1] * sectionImages[1].length,
            sectionImageIntervals[2] * sectionImages[2].length
        ]

        // Jump to a specific section in response to a tab click.
        // Stops the auto-cycle, swaps state, and restarts so the new
        // section runs for its full duration before auto-advancing.
        function selectSection(index) {
            if (index === card7.currentSection) return
            card7.currentSection = index
            card7.currentImage = 0
            card7.progressFraction = 0
            card7Cycle.restart()
            card7ImageTimer.restart()
        }

        // Mockup geometry — same as Card6/Card9/Card5
        readonly property int mockW: root.mockW
        readonly property int mockH: root.mockH
        readonly property int barW: root.barW
        readonly property int barH: 30
        readonly property int barX: (mockW - barW) / 2
        readonly property int barY: 12
        readonly property int storeY: 54
        readonly property int storeW: barW
        readonly property int storeX: barX
        readonly property int storeH: Math.round(storeW * 1034 / 1912)
        readonly property int iconSize: 78
        readonly property int iconLeftInset: 24
        readonly property int iconBottomInset: 28
        readonly property string imageDir: root.imageDir

        // Bar internals — same geometry as Card5/6/9 so the bar
        // contents render identically when reproduced here.
        readonly property int barPillH: 22
        readonly property int barSlotW: root.barSlotW
        readonly property int barSlotH: root.barSlotH
        readonly property int barSlotR: root.barSlotR
        readonly property int barIconSize: root.barIconSize
        readonly property int barIndicatorInset: root.barIndicatorInset

        // Workspace state for the bar mock — each section pretends the
        // current workspace's primary app is the one being showcased,
        // matching what its standalone card (Card5/6/9) does.
        readonly property int currentWs: 0
        readonly property int totalWs: 10
        readonly property var sectionPrimaryApps: [
            "org.gnome.Nautilus",   // Files     (Card6)
            "mainstream-settings",  // Settings  (Card9) — matches hicolor icon
            "org.gnome.Software"    // App Store (Card5)
        ]
        function primaryAppFor(ws) {
            if (ws === currentWs) return sectionPrimaryApps[currentSection]
            const others = [
                [],                              // ws 0 — handled above
                ["spotify", "telegram"],
                ["org.gnome.Nautilus"],
                ["gimp", "vlc", "blender"],
                ["discord", "obs"]
            ]
            const list = others[ws] || []
            return list.length > 0 ? list[0] : ""
        }

        RowLayout {
            anchors.fill: parent
            anchors.margins: 28
            spacing: 28

            ColumnLayout {
                Layout.minimumWidth: 280
                Layout.maximumWidth: 280
                Layout.preferredWidth: 280
                Layout.fillWidth: false
                Layout.fillHeight: true
                Layout.alignment: Qt.AlignVCenter
                // Match Card5/6/9 so the title/body sit at the same Y
                // as the standalone cards instead of being pushed down
                // by the tab row.
                spacing: 12

                // Top section hosts the tab row at its bottom edge.
                // Fixed (non-fillHeight) so the whole stack — tabs,
                // title, body — sits higher in the column than a
                // standalone card with two fill-height spacers would.
                // The bottom fill-height spacer below the body
                // absorbs the freed space, pulling everything up to
                // align the tabs with the title position on the
                // preceding panel.
                Item {
                    Layout.fillHeight: false
                    Layout.preferredHeight: 130
                    Layout.fillWidth: true

                    // ── Tab row ──
                    // ConfigSelectionArray gives us the same look as
                    // BarConfig.qml's Corner style / Bar position
                    // selectors — joined pill buttons that highlight
                    // the active option. Selecting one calls
                    // selectSection() to jump to that tab and let it
                    // run for its full animation duration.
                    Item {
                        id: tabRow
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 6
                        implicitHeight: tabSelector.implicitHeight

                        ConfigSelectionArray {
                            id: tabSelector
                            anchors.horizontalCenter: parent.horizontalCenter
                            currentValue: card7.currentSection
                            onSelected: newValue => card7.selectSection(newValue)
                            options: [
                                { displayName: Translation.tr("Files"),     icon: "folder",       value: 0 },
                                { displayName: Translation.tr("Settings"),  icon: "settings",     value: 1 },
                                { displayName: Translation.tr("App Store"), icon: "shopping_bag", value: 2 }
                            ]
                        }
                    }
                }

                // ── Title (crossfades between sections) ──
                // Slot height matches Card6's natural 2-line title
                // (Files / App Store both wrap to 2 lines at huge
                // pixel size with the 280-wide column). The slot top
                // is the rendered title's top, so this keeps the
                // title at the same Y as the standalone cards.
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 60
                    Repeater {
                        id: titleRepeater12
                        model: 3
                        delegate: StyledText {
                            required property int index
                            anchors.left: parent.left
                            anchors.right: parent.right
                            text: card7.sectionTitles[index]
                            font {
                                family: Appearance.font.family.title
                                pixelSize: Appearance.font.pixelSize.huge
                                variableAxes: Appearance.font.variableAxes.title
                            }
                            color: Appearance.colors.colOnLayer0
                            wrapMode: Text.WordWrap
                            opacity: index === card7.currentSection ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 250 } }
                        }
                    }
                }

                // ── Body (crossfades between sections) ──
                // Slot height matches Card6's natural body (Files wraps
                // to 5 lines at the normal pixel size with line-height
                // 1.35 ≈ 95px). The longer Settings/App Store bodies
                // overflow into the empty bottom-spacer area below,
                // which is visually empty anyway — and the title stays
                // aligned with the standalone cards regardless.
                //
                // The body's y is pulled up by however much the active
                // section's title is shorter than the 60-px title slot
                // — so Settings' 1-line title doesn't leave an awkward
                // empty line of space between its title and body.
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 95
                    Repeater {
                        model: 3
                        delegate: StyledText {
                            required property int index
                            anchors.left: parent.left
                            anchors.right: parent.right
                            text: card7.sectionBodies[index]
                            textFormat: Text.RichText
                            font.pixelSize: Appearance.font.pixelSize.normal
                            color: Appearance.colors.colOnLayer0
                            opacity: index === card7.currentSection ? 0.85 : 0
                            wrapMode: Text.WordWrap
                            lineHeight: 1.35
                            // Slide up to absorb the gap left by a
                            // shorter title (e.g. Settings' 1-liner).
                            y: -Math.max(0, 60 - (titleRepeater12.itemAt(card7.currentSection)?.implicitHeight ?? 60))
                            Behavior on opacity { NumberAnimation { duration: 250 } }
                            Behavior on y { NumberAnimation { duration: 250 } }
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }

            // Right: mockup
            Item {
                id: mockupHost12
                Layout.fillWidth: true
                Layout.fillHeight: true

                Item {
                    width: card7.mockW
                    height: card7.mockH
                    anchors.centerIn: parent
                    scale: Math.min(
                        1.0,
                        (mockupHost12.width  - 8) / width,
                        (mockupHost12.height - 8) / height
                    )

                    Rectangle {
                        anchors.fill: parent
                        radius: 14
                        color: "#0e0e12"
                        border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.6)
                        border.width: 1
                        clip: true

                        // ─── Bar at top — same layout as Card5/6/9, but
                        // the workspace icon swaps with the active tab.
                        Rectangle {
                            id: barFrame12
                            x: card7.barX
                            y: card7.barY
                            width: card7.barW
                            height: card7.barH
                            radius: card7.barH / 2
                            color: ColorUtils.transparentize(Appearance.colors.colLayer0, 0.45)
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutline, 0.35)
                            border.width: 1
                            z: 2

                            MockBarContents { card: card7 }
                        }

                        // Screenshot window — nested Repeater: section → images
                        Item {
                            id: appWindow12
                            x: card7.storeX
                            y: card7.storeY
                            width: card7.storeW
                            height: card7.storeH
                            z: 3

                            Repeater {
                                model: 3
                                delegate: Item {
                                    required property int index
                                    readonly property int sectionIdx: index
                                    anchors.fill: parent
                                    visible: opacity > 0.01
                                    opacity: card7.currentSection === sectionIdx ? 1 : 0
                                    Behavior on opacity { NumberAnimation { duration: 280 } }

                                    Repeater {
                                        model: card7.sectionImages[sectionIdx]
                                        delegate: Image {
                                            required property int index
                                            required property string modelData
                                            anchors.fill: parent
                                            source: card7.imageDir + "/" + modelData
                                            sourceSize: Qt.size(Math.max(1, Math.ceil(appWindow12.width * Screen.devicePixelRatio)), Math.max(1, Math.ceil(appWindow12.height * Screen.devicePixelRatio)))
                                            fillMode: Image.PreserveAspectFit
                                            smooth: true
                                            asynchronous: true
                                            visible: opacity > 0
                                            opacity: card7.currentImage === index ? 1 : 0
                                            Behavior on opacity {
                                                NumberAnimation { duration: 380; easing.type: Easing.InOutQuad }
                                            }
                                            layer.enabled: visible
                                            layer.effect: OpacityMask {
                                                maskSource: Rectangle {
                                                    width: appWindow12.width
                                                    height: appWindow12.height
                                                    radius: 10
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // App icon — crossfades between sections
                        Repeater {
                            model: 3
                            delegate: Image {
                                required property int index
                                x: card7.storeX + card7.iconLeftInset
                                y: card7.storeY + card7.storeH - card7.iconSize - card7.iconBottomInset
                                width: card7.iconSize
                                height: card7.iconSize
                                sourceSize.width: card7.iconSize * 2
                                sourceSize.height: card7.iconSize * 2
                                source: card7.imageDir + "/" + card7.sectionIcons[index]
                                smooth: true
                                asynchronous: true
                                z: 5
                                visible: opacity > 0.01
                                opacity: index === card7.currentSection ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 280 } }
                                layer.enabled: true
                                layer.effect: DropShadow {
                                    horizontalOffset: 0
                                    verticalOffset: 8
                                    radius: 26
                                    samples: 53
                                    color: "#cc000000"
                                }
                            }
                        }
                    }
                }
            }
        }

        // Section progress + advance — single animation drives the
        // tab underline AND triggers the section switch when full.
        // Duration follows the currently-selected section so each tab
        // runs as long as its standalone Card6/Card9/Card5 version
        // would, instead of a fixed 8s for all three.
        SequentialAnimation {
            id: card7Cycle
            running: card7.visible
            loops: Animation.Infinite

            ScriptAction { script: card7.progressFraction = 0 }
            NumberAnimation {
                target: card7; property: "progressFraction"
                to: 1
                duration: card7.sectionDurations[card7.currentSection]
                easing.type: Easing.Linear
            }
            ScriptAction {
                script: {
                    card7.currentSection = (card7.currentSection + 1) % 3
                    card7.currentImage = 0
                }
            }
        }

        // Cycle images within each section. Interval matches the
        // standalone card's image-cycle interval so each screenshot
        // rotation feels the same on a single tab and on the merged
        // view.
        Timer {
            id: card7ImageTimer
            interval: card7.sectionImageIntervals[card7.currentSection]
            running: card7.visible
            repeat: true
            onTriggered: {
                const count = card7.sectionImages[card7.currentSection].length
                card7.currentImage = (card7.currentImage + 1) % count
            }
        }

        onVisibleChanged: if (visible) {
            currentSection = 0
            currentImage = 0
            progressFraction = 0
        }
    }

    // ── Card 0: First-run setup ──────────────────────────────────────────
    // Settings-style page that runs before the feature tour. Mirrors the
    // most-used knobs from Settings → welcome / Layouts / Interface so the
    // user can tune the basics once, before the tutorial starts walking
    // them through the bar, dock, workspaces, etc.
    component Card0Setup : Item {
        id: card0

        // ── Window-Layout state ─────────────────────────────────────────
        // Mirrors what `hyprctl getoption general:layout` reports, except for
        // Float. Float is an overlay rather than a tiling layout: it leaves
        // general:layout alone and adds per-workspace float rules, exactly as
        // the picker in Settings → Layouts does. Per-workspace layouts are
        // still only offered there.
        property string currentLayout: "dwindle"
        readonly property string hyprlandConf: Quickshell.env("HOME") + "/.config/hypr/hyprland.lua"
        readonly property string hyprGeneralConf: Quickshell.env("HOME") + "/.config/hypr/hyprland/general.lua"
        readonly property string rulesConf: Quickshell.env("HOME") + "/.config/hypr/custom/rules.lua"
        // Settings → Layouts controls this many workspaces, and the rules it
        // writes are keyed by workspace number, so the same count has to be
        // used here or the two pickers would each see the other as partial.
        readonly property int floatWorkspaceCount: 10

        Component.onCompleted: {
            layoutProc.running = true
            readFloatRulesProc.running = true
            TitleBars.load()
        }

        Process {
            id: layoutProc
            command: ["hyprctl", "getoption", "general:layout"]
            stdout: SplitParser {
                onRead: data => {
                    const m = data.match(/str:\s*(\S+)/)
                    if (m) {
                        const l = m[1].toLowerCase()
                        if (l === "dwindle" || l === "master" || l === "scrolling" || l === "monocle")
                            card0.currentLayout = l
                    }
                }
            }
        }

        // Float leaves general:layout untouched, so getoption above cannot see
        // it. The rules file is the only record, read the same way and with the
        // same marker as Settings → Layouts, so both pickers agree on what is
        // currently set.
        Process {
            id: readFloatRulesProc
            property string buf: ""
            command: ["cat", card0.rulesConf]
            stdout: SplitParser { onRead: data => readFloatRulesProc.buf += data + "\n" }
            onExited: {
                const re = /hl\.window_rule\(\{\s*match\s*=\s*\{\s*workspace\s*=\s*"(\d+)"\s*\}\s*,\s*float\s*=\s*true\s*\}\)\s*--\s*ii-float-rule/g
                const seen = new Set()
                let m
                while ((m = re.exec(readFloatRulesProc.buf)) !== null) {
                    const idx = parseInt(m[1], 10) - 1
                    if (idx >= 0 && idx < card0.floatWorkspaceCount) seen.add(idx)
                }
                readFloatRulesProc.buf = ""
                // Only a wholly floating desktop counts as Float here, matching
                // the settings page. A partial set belongs to per-workspace,
                // which this picker does not offer and must not misreport.
                if (seen.size === card0.floatWorkspaceCount) card0.currentLayout = "float"
            }
        }

        Process { id: floatRulesProc }

        // Lifted from LayoutsConfig.setFloatRules so both write byte-identical
        // lines. The trailing marker is what lets either picker remove its own
        // rules without disturbing hand-written ones in the same file.
        function setFloatRules(floatArr) {
            const py =
                "import re, sys, json\n" +
                "conf = sys.argv[1]\n" +
                "floats = json.loads(sys.argv[2])\n" +
                "text = open(conf).read()\n" +
                "text = re.sub(r'(?m)^hl\\.window_rule\\(\\{.*?\\}\\)\\s*--\\s*ii-float-rule\\n?', '', text)\n" +
                "rules = []\n" +
                "for i, f in enumerate(floats):\n" +
                "    if f:\n" +
                "        rules.append('hl.window_rule({ match = { workspace = \"' + str(i + 1) + '\" }, float = true })  -- ii-float-rule')\n" +
                "if rules:\n" +
                "    text = text.rstrip() + '\\n' + '\\n'.join(rules) + '\\n'\n" +
                "else:\n" +
                "    text = text.rstrip() + '\\n'\n" +
                "open(conf, 'w').write(text)\n"
            floatRulesProc.command = ["python3", "-c", py, card0.rulesConf, JSON.stringify(floatArr)]
            floatRulesProc.running = false
            floatRulesProc.running = true
        }

        // Step 2 — fire the live `hyprctl keyword` after the conf rewrite
        // finished, so the in-memory layout matches the file on disk.
        Process { id: applyLayoutLiveProc }

        // Step 1 — rewrite hyprland/general.lua's `general = { layout = "..." }`
        // (and comment out the per-workspace tryRequire so we definitely
        // leave per-workspace mode), then chain into step 2.
        Process {
            id: editLayoutProc
            property string pendingLayout: ""
            onExited: {
                if (pendingLayout !== "") {
                    applyLayoutLiveProc.command = ["hyprctl", "keyword", "general:layout", pendingLayout]
                    applyLayoutLiveProc.running = false
                    applyLayoutLiveProc.running = true
                    pendingLayout = ""
                }
            }
        }

        function applyLayout(name) {
            card0.currentLayout = name
            if (name === "float") {
                // An overlay, so the tiling layout underneath is left as it is
                // and only the float rules are added. Same order as the
                // settings page, which returns here without touching general.
                card0.setFloatRules(new Array(card0.floatWorkspaceCount).fill(true))
                return
            }
            // Leaving Float has to lift the rules as well, or the chosen tiling
            // layout would be written while every window kept floating over it.
            card0.setFloatRules(new Array(card0.floatWorkspaceCount).fill(false))
            const py =
                "import sys, re\n" +
                "hy_lua, gen_lua, layout = sys.argv[1], sys.argv[2], sys.argv[3]\n" +
                "text = open(hy_lua).read()\n" +
                "text = re.sub(r'(?m)^(\\s*)(?!--)(tryRequire\\(\"workspaces\"\\))', r'\\1-- \\2', text)\n" +
                "open(hy_lua, 'w').write(text)\n" +
                "text = open(gen_lua).read()\n" +
                "new_text, count = re.subn(r'(^[ \\t]*general\\s*=\\s*\\{[^}]*?layout\\s*=\\s*\")[^\"]+(\")', r'\\g<1>' + layout + r'\\g<2>', text, count=1, flags=re.S|re.M)\n" +
                "if count == 0:\n" +
                "    new_text = re.sub(r'(?m)^([ \\t]*)general(\\s*=\\s*\\{)', r'\\1general\\2\\n        layout = \"' + layout + r'\",', text, count=1)\n" +
                "open(gen_lua, 'w').write(new_text)\n"
            editLayoutProc.pendingLayout = name
            editLayoutProc.command = ["python3", "-c", py, card0.hyprlandConf, card0.hyprGeneralConf, name]
            editLayoutProc.running = false
            editLayoutProc.running = true
        }

        Process {
            id: randomWallProc
            property string scriptPath: `${Directories.scriptPath}/colors/random/set_default_wall.sh`
            command: ["bash", "-c", FileUtils.trimFileProtocol(randomWallProc.scriptPath)]
        }

        // Re-runs the wallpaper-switch script in --noswitch mode to
        // re-derive theme colors from the current wallpaper when the
        // palette type changes. Mirrors QuickConfig.qml's themeApplyProc
        // + applyTheme() helper.
        Process {
            id: themeApplyProc
            onExited: MaterialThemeLoader.reapplyTheme()
        }
        function applyTheme(args) {
            if (themeApplyProc.running) return
            themeApplyProc.command = ["bash", "-c", `${Directories.wallpaperSwitchScriptPath} ${args}`]
            themeApplyProc.running = true
        }

        // Picking a folder turns the slideshow on and shows one straight away,
        // so the button does something visible rather than leaving the desktop
        // unchanged until the first interval is up. The rotation lives in the
        // main shell, so it is asked over IPC rather than run from this window.
        Process {
            id: slideshowFolderProc
            property string buf: ""
            onRunningChanged: if (running) buf = ""
            stdout: SplitParser { onRead: data => slideshowFolderProc.buf += data }
            onExited: exitCode => {
                if (exitCode !== 0) return;
                const picked = (slideshowFolderProc.buf || "").trim();
                if (picked.length === 0) return;
                Config.options.background.slideshow.folder = picked;
                Config.options.background.slideshow.enable = true;
                Quickshell.execDetached(["qs", "-c", "ii", "ipc", "call", "slideshow", "nextIn", picked]);
            }
        }

        // ── Layout ──────────────────────────────────────────────────────
        RowLayout {
            anchors.fill: parent
            anchors.margins: 24
            spacing: 16

            // The sections share out whatever height the picture leaves, so
            // the column ends where the picture does.
            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 6
                Layout.fillHeight: true
                spacing: 0

                StyleSection {
                    title: Translation.tr("Language")
                    symbol: "language"
                    Layout.fillHeight: false

                    headerTrailing: StyledComboBox {
                        Layout.fillWidth: false
                        Layout.preferredWidth: 220
                        textRole: "displayName"
                        model: {
                            const opts = [{ displayName: Translation.tr("Auto (System)"), value: "auto", icon: "language" }]
                            for (const l of Translation.allAvailableLanguages) {
                                opts.push({ displayName: l, value: l, icon: "language" })
                            }
                            return opts
                        }
                        currentIndex: {
                            const idx = model.findIndex(item => item.value === Config.options.language.ui)
                            return idx !== -1 ? idx : 0
                        }
                        onActivated: index => {
                            Config.options.language.ui = model[index].value
                        }
                    }
                }

                Item { Layout.fillHeight: true; Layout.minimumHeight: 6 }

                StyleSection {
                    title: Translation.tr("Window Layout")
                    symbol: "view_quilt"
                    Layout.fillHeight: false

                    // One picture per layout, the picture itself the button,
                    // lit the way Settings → Layouts lights the one in use.
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        uniformCellSizes: true

                        Repeater {
                            model: [
                                { value: "dwindle",   label: Translation.tr("Dwindle") },
                                { value: "master",    label: Translation.tr("Master") },
                                { value: "scrolling", label: Translation.tr("Scrolling") },
                                { value: "monocle",   label: Translation.tr("Monocle") },
                                { value: "float",     label: Translation.tr("Float") }
                            ]
                            delegate: MouseArea {
                                id: layoutCard
                                required property var modelData
                                readonly property bool picked: card0.currentLayout === modelData.value
                                Layout.fillWidth: true
                                implicitHeight: layoutCardColumn.implicitHeight
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (!layoutCard.picked)
                                        card0.applyLayout(modelData.value)
                                }

                                ColumnLayout {
                                    id: layoutCardColumn
                                    width: parent.width
                                    spacing: 5

                                    LayoutPicture {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 62
                                        layout: layoutCard.modelData.value
                                        selected: layoutCard.picked
                                        hovered: layoutCard.containsMouse
                                    }
                                    StyledText {
                                        Layout.fillWidth: true
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        text: layoutCard.modelData.label
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        font.weight: layoutCard.picked ? Font.Medium : Font.Normal
                                        color: Appearance.colors.colOnLayer1
                                        opacity: layoutCard.picked ? 1 : 0.75
                                    }
                                }
                            }
                        }
                    }

                    // The one line each Settings → Layouts card carries under
                    // its name, for the layout picked here.
                    StyledText {
                        Layout.fillWidth: true
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colSubtext
                        wrapMode: Text.WordWrap
                        text: {
                            switch (card0.currentLayout) {
                            case "dwindle":   return Translation.tr("Each new window splits the last in half")
                            case "master":    return Translation.tr("One main window with a side stack")
                            case "scrolling": return Translation.tr("Horizontally scrollable window columns")
                            case "monocle":   return Translation.tr("One fullscreen window at a time")
                            case "float":     return Translation.tr("All windows float freely on the desktop")
                            default: return ""
                            }
                        }
                    }
                }

                Item { Layout.fillHeight: true; Layout.minimumHeight: 6 }

                StyleSection {
                    title: Translation.tr("Left Hot Corner")
                    symbol: "ads_click"
                    Layout.fillHeight: false

                    // What the corner opens sits on the header line: the title
                    // reads as the question and the choice as its answer. The
                    // picture beside it plays whatever is picked, and plays it
                    // again on asking.
                    headerTrailing: [
                        RippleButton {
                            implicitWidth: 30
                            implicitHeight: 30
                            buttonRadius: Appearance.rounding.full
                            colBackground: Appearance.colors.colSecondaryContainer
                            colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                            onClicked: hotCornerDemo.play()
                            contentItem: MaterialSymbol {
                                anchors.centerIn: parent
                                horizontalAlignment: Text.AlignHCenter
                                text: "play_arrow"
                                iconSize: 18
                                color: Appearance.colors.colOnSecondaryContainer
                            }
                            StyledToolTip {
                                text: Translation.tr("Show me")
                            }
                        },
                        StyledComboBox {
                            Layout.fillWidth: false
                            Layout.preferredWidth: 220
                            textRole: "displayName"
                            model: [
                                { displayName: Translation.tr("Off"),                icon: "block",     value: "off" },
                                { displayName: Translation.tr("Default Overview"),   icon: "grid_view", value: "default" },
                                { displayName: Translation.tr("Scrolling Overview"), icon: "view_day",  value: "scrolloverview" },
                                { displayName: Translation.tr("Left sidebar"),       icon: "left_panel_open", value: "sidebar" }
                            ]
                            currentIndex: {
                                const idx = model.findIndex(item => item.value === Config.options.bar.hotCorners.trigger)
                                return idx !== -1 ? idx : 0
                            }
                            onActivated: index => {
                                Config.options.bar.hotCorners.trigger = model[index].value
                                hotCornerDemo.play()
                            }
                        }
                    ]

                    // Scrolling-overview layout — Vertical/Horizontal, shown
                    // only when the corner triggers the scrolling overview.
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: 8
                        spacing: 4
                        visible: Config.options.bar.hotCorners.trigger === "scrolloverview"
                        OptionalMaterialSymbol {
                            icon: "splitscreen"
                            Layout.alignment: Qt.AlignVCenter
                        }
                        StyledText {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            Layout.leftMargin: 6
                            text: Translation.tr("Scrolling Overview Layout")
                            color: Appearance.colors.colOnSecondaryContainer
                        }
                        StyledComboBox {
                            textRole: "displayName"
                            Layout.fillWidth: false
                            Layout.preferredWidth: 220
                            model: [
                                { displayName: Translation.tr("Vertical"),   icon: "view_day",  value: "vertical" },
                                { displayName: Translation.tr("Horizontal"), icon: "view_week", value: "horizontal" }
                            ]
                            currentIndex: {
                                const idx = model.findIndex(item => item.value === root.scrollOverviewLayout)
                                return idx !== -1 ? idx : 0
                            }
                            onActivated: index => {
                                root.setScrollOverviewLayout(model[index].value)
                                hotCornerDemo.play()
                            }
                        }
                    }

                    // What the corner does, in words, beside the picture that
                    // plays it.
                    StyledText {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colSubtext
                        text: ({
                            off: Translation.tr("Moving the pointer into the top-left corner does nothing"),
                            default: Translation.tr("Moving the pointer into the top-left corner opens the overview"),
                            scrolloverview: Translation.tr("Moving the pointer into the top-left corner opens the scrolling overview")
                        })[Config.options.bar.hotCorners.trigger] ?? ""
                    }
                }

                Item { Layout.fillHeight: true; Layout.minimumHeight: 6 }

                // Mirrors welcome.qml's Info + Useless-buttons sections
                // — quick links to the keybind cheatsheet, the project
                // wiki, the repo, and the sponsor link. Donate is the
                // same target as welcome.qml's "Funny number" button.
                StyleSection {
                    title: Translation.tr("Info")
                    symbol: "info"
                    Layout.fillHeight: false

                    Flow {
                        Layout.fillWidth: true
                        spacing: 5

                        RippleButtonWithIcon {
                            materialIcon: "keyboard_alt"
                            onClicked: {
                                Quickshell.execDetached(["qs", "-p", Quickshell.shellPath(""), "ipc", "call", "cheatsheet", "toggle"])
                            }
                            mainContentComponent: Component {
                                RowLayout {
                                    spacing: 10
                                    StyledText {
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        text: Translation.tr("Keybinds")
                                        color: Appearance.colors.colOnSecondaryContainer
                                    }
                                    RowLayout {
                                        spacing: 3
                                        KeyboardKey { key: "󰖳" }
                                        StyledText {
                                            Layout.alignment: Qt.AlignVCenter
                                            text: "+"
                                        }
                                        KeyboardKey { key: "Tab" }
                                    }
                                }
                            }
                        }
                        RippleButtonWithIcon {
                            materialIcon: "help"
                            mainText: Translation.tr("Docs")
                            onClicked: {
                                Qt.openUrlExternally("https://mainstreamos.org/docs#desktop")
                            }
                        }
                        RippleButtonWithIcon {
                            nerdIcon: "󰊤"
                            mainText: Translation.tr("GitHub")
                            onClicked: {
                                Qt.openUrlExternally("https://github.com/MainstreamOS")
                            }
                        }
                        RippleButtonWithIcon {
                            materialIcon: "favorite"
                            mainText: Translation.tr("Donate")
                            onClicked: {
                                Qt.openUrlExternally("https://github.com/sponsors/MainstreamOS")
                            }
                        }
                    }
                }
            }

            // 5:6 against the settings, so the links along the bottom of that
            // column fit on one line beside the keybind's keycaps.
            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 5
                Layout.fillHeight: true
                spacing: 14

                StyleSection {
                    title: Translation.tr("Time & Date")
                    symbol: "nest_clock_farsight_analog"
                    Layout.fillHeight: false

                    headerTrailing: [
                        StyledComboBox {
                            Layout.fillWidth: false
                            Layout.preferredWidth: 152
                            textRole: "displayName"
                            model: [
                                { displayName: Translation.tr("24h"),       value: "hh:mm" },
                                { displayName: Translation.tr("12h am/pm"), value: "h:mm ap" },
                                { displayName: Translation.tr("12h AM/PM"), value: "h:mm AP" }
                            ]
                            currentIndex: model.findIndex(item => item.value === Config.options.time.format)
                            onActivated: index => GreeterAppearance.pickTimeFormat(model[index].value)
                        },
                        StyledComboBox {
                            Layout.fillWidth: false
                            Layout.preferredWidth: 120
                            textRole: "displayName"
                            model: [
                                { displayName: Translation.tr("dd/MM"), value: "ddd, dd/MM" },
                                { displayName: Translation.tr("dd.MM"), value: "ddd, dd.MM" },
                                { displayName: Translation.tr("MM/dd"), value: "ddd, MM/dd" }
                            ]
                            currentIndex: model.findIndex(item => item.value === Config.options.time.dateFormat)
                            onActivated: index => GreeterAppearance.pickDateFormat(model[index].value)
                        }
                    ]
                }

                StyleSection {
                    title: Translation.tr("Style, wallpaper, & colors")
                    symbol: "format_paint"
                    Layout.fillWidth: true

                    // The desktop as it stands: the wallpaper that is set, with the
                    // bar and the dock in the colors the theme gives them, so each
                    // button under it answers in the picture. The hot corner plays
                    // on it too.
                    BarDockStage {
                        id: desktopPicture
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        blur: root.layerBlur

                        HotCornerDemo {
                            id: hotCornerDemo
                            anchors.fill: parent
                            trigger: Config.options.bar.hotCorners.trigger
                            layout: root.scrollOverviewLayout
                            wallpaperSource: desktopPicture.wallpaper
                            rows: Config.options.overview.rows
                            columns: Config.options.overview.columns
                            barShape: desktopPicture.barShape
                            dockShape: desktopPicture.dockShape
                        }
                        HotCornerPointer {
                            anchors.fill: parent
                            demo: hotCornerDemo
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        uniformCellSizes: true

                        RippleButtonWithIcon {
                            Layout.fillWidth: true
                            centerContent: true
                            buttonRadius: Appearance.rounding.small
                            materialIcon: "wallpaper"
                            mainText: Translation.tr("Wallpaper")
                            onClicked: {
                                Quickshell.execDetached([`${Directories.wallpaperSwitchScriptPath}`])
                            }
                            StyledToolTip {
                                text: Translation.tr("Pick wallpaper image on your system")
                            }
                        }

                        RippleButtonWithIcon {
                            Layout.fillWidth: true
                            centerContent: true
                            buttonRadius: Appearance.rounding.small
                            materialIcon: "slideshow"
                            mainText: Translation.tr("Slideshow")
                            onClicked: {
                                slideshowFolderProc.command = ["bash", "-c",
                                    'zenity --file-selection --directory --filename="$1/" --title="$2"',
                                    "--", WallpaperSlideshow.folder, Translation.tr("Choose slideshow folder")];
                                slideshowFolderProc.running = false;
                                slideshowFolderProc.running = true;
                            }
                            StyledToolTip {
                                text: Translation.tr("Rotate the wallpaper through a folder's images")
                            }
                        }

                        RippleButtonWithIcon {
                            Layout.fillWidth: true
                            enabled: !randomWallProc.running
                            centerContent: true
                            buttonRadius: Appearance.rounding.small
                            materialIcon: "restart_alt"
                            mainText: randomWallProc.running ? Translation.tr("Wait...") : Translation.tr("Default")
                            onClicked: {
                                randomWallProc.scriptPath = `${Directories.scriptPath}/colors/random/set_default_wall.sh`
                                randomWallProc.running = true
                            }
                            StyledToolTip {
                                text: Translation.tr("Reset to the default theme wallpaper")
                            }
                        }
                    }

                    RippleButtonWithIcon {
                        Layout.fillWidth: true
                        visible: Config.options.policies.weeb === 1
                        enabled: !randomWallProc.running
                        centerContent: true
                        buttonRadius: Appearance.rounding.small
                        materialIcon: "ifl"
                        mainText: randomWallProc.running ? Translation.tr("Be patient...") : Translation.tr("Random: osu! seasonal")
                        onClicked: {
                            randomWallProc.scriptPath = `${Directories.scriptPath}/colors/random/random_osu_wall.sh`
                            randomWallProc.running = true
                        }
                        StyledToolTip {
                            text: Translation.tr("Random osu! seasonal background\nImage is saved to ~/Pictures/Wallpapers")
                        }
                    }

                    // Light/Dark — compact two-button row. The
                    // full-fat LightDarkPreferenceButton from welcome.qml
                    // is ~260px wide and won't fit two-across in this
                    // column.
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        uniformCellSizes: true
                        Repeater {
                            model: [
                                { mode: false, icon: "light_mode", label: Translation.tr("Light") },
                                { mode: true,  icon: "dark_mode",  label: Translation.tr("Dark")  }
                            ]
                            delegate: RippleButton {
                                id: modeButton
                                required property var modelData
                                property color colText: toggled ? Appearance.colors.colOnPrimary : Appearance.colors.colOnLayer2
                                Layout.fillWidth: true
                                implicitHeight: 38
                                buttonRadius: Appearance.rounding.small
                                colBackground: Appearance.colors.colLayer2
                                toggled: Appearance.m3colors.darkmode === modelData.mode
                                onClicked: {
                                    Quickshell.execDetached(["bash", "-c",
                                        `${Directories.wallpaperSwitchScriptPath} --mode ${modelData.mode ? "dark" : "light"} --noswitch`])
                                }
                                // The layout goes inside a plain Item: as the
                                // contentItem itself it is stretched to the
                                // button's width and the icon and label drift
                                // apart to its two ends.
                                contentItem: Item {
                                    anchors.centerIn: parent
                                    RowLayout {
                                        anchors.centerIn: parent
                                        spacing: 6
                                        MaterialSymbol {
                                            text: modeButton.modelData.icon
                                            iconSize: 18
                                            color: modeButton.colText
                                        }
                                        StyledText {
                                            text: modeButton.modelData.label
                                            color: modeButton.colText
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Material colour palette — same options as
                    // Settings → Quick. Selecting one writes
                    // Config.options.appearance.palette.type and
                    // (debounced 150ms) re-derives the theme from
                    // the current wallpaper with the new palette.
                    ConfigSelectionArray {
                        Layout.fillWidth: true
                        currentValue: Config.options.appearance.palette.type
                        onSelected: newValue => {
                            Config.options.appearance.palette.type = newValue
                            paletteApplyTimer.restart()
                        }

                        Timer {
                            id: paletteApplyTimer
                            interval: 150
                            repeat: false
                            onTriggered: card0.applyTheme("--noswitch")
                        }
                        options: [
                            { value: "auto",              displayName: Translation.tr("Auto") },
                            { value: "scheme-content",    displayName: Translation.tr("Content") },
                            { value: "scheme-expressive", displayName: Translation.tr("Expressive") },
                            { value: "scheme-fidelity",   displayName: Translation.tr("Fidelity") },
                            { value: "scheme-fruit-salad",displayName: Translation.tr("Fruit Salad") },
                            { value: "scheme-monochrome", displayName: Translation.tr("Monochrome") },
                            { value: "scheme-neutral",    displayName: Translation.tr("Neutral") },
                            { value: "scheme-rainbow",    displayName: Translation.tr("Rainbow") },
                            { value: "scheme-tonal-spot", displayName: Translation.tr("Tonal Spot") }
                        ]
                    }
                }
            }
        }
    }

}
