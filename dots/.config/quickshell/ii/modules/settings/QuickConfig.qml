import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Io
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.settings.services

ContentPage {
    id: page
    forceWidth: true
    // As wide as the color styles less the one Auto stands in for, when that
    // is Tonal Spot. They are spread to meet both edges, which also fits the
    // wider eight left when Auto picks Neutral, and the choices on the right
    // sit against the right edge, so every row ends on the same line. A
    // narrower window shrinks it rather than cutting it off.
    baseWidth: Math.max(600 * Appearance.font.roomGrowth, Math.min(page.width - 40, 695 * Appearance.font.roomGrowth))
    // Everything here fits the window at its usual size, so the longer pages'
    // extra room at the bottom would only let it scroll into empty space.
    bottomContentPadding: 20

    Process {
        id: randomWallProc
        property string scriptPath: `${Directories.scriptPath}/colors/random/set_default_wall.sh`
        // In a session of its own and writing nowhere, so it outlives this page as
        // applyTheme's run below does; --wait keeps the buttons busy meanwhile.
        // It waits on applyTheme's lock but takes no ticket: a new picture is never skipped.
        command: ["setsid", "--fork", "--wait", "bash", "-c",
            'd="${XDG_RUNTIME_DIR:-/tmp}/quickshell-ii-theme"; mkdir -p "$d" && exec 9>"$d/lock" && flock 9; "$0" > /dev/null 2>&1 9>&-',
            FileUtils.trimFileProtocol(randomWallProc.scriptPath)]
    }

    // Picking a folder turns the slideshow on and shows one straight away, so
    // the button does something visible rather than leaving the desktop
    // unchanged until the first interval is up. The rotation lives in the main
    // shell, so it is asked over IPC rather than run here.
    Process {
        id: slideshowFolderProc
        stdout: StdioCollector { id: slideshowFolderText }
        onExited: exitCode => {
            if (exitCode !== 0) return;
            const picked = slideshowFolderText.text.trim();
            if (picked.length === 0) return;
            Config.options.background.slideshow.folder = picked;
            Config.options.background.slideshow.enable = true;
            Quickshell.execDetached(["qs", "-c", "ii", "ipc", "call", "slideshow", "nextIn", picked]);
        }
    }

    // Auto settles on one of the other color styles for each wallpaper, and
    // that one is left off the row: picking it would look exactly like Auto.
    // switchwall.sh keeps the answer per picture, keyed on its path, mtime and
    // size; a picture it has not measured yet is measured the same way here.
    property string autoScheme: "scheme-tonal-spot"
    readonly property string autoSchemeWallpaper: FileUtils.trimFileProtocol(Config.options.background.wallpaperPath)
    readonly property string autoSchemeCachePath: FileUtils.trimFileProtocol(`${Directories.state}/user/generated/scheme-for-image.cache`)
    property bool _autoSchemeCacheReady: false
    property string _autoSchemeCacheText: ""
    property string _autoSchemeRequestedWall: ""

    function lookupCachedAutoScheme(wall, cacheText) {
        if (!wall || !cacheText) return "";
        const safeWall = wall.replace(/[\t\n]/g, " ");
        const prefix = safeWall + ":";
        const isVideo = /\.(mp4|webm|mkv|avi|mov|m4v|ogv)$/i.test(wall);
        const lines = cacheText.split("\n");
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            const tab = line.indexOf("\t");
            if (tab <= 0) continue;
            let key = line.slice(0, tab);
            const scheme = line.slice(tab + 1).trim();
            if (!scheme.startsWith("scheme-")) continue;
            if (isVideo) {
                if (!key.endsWith("|frame")) continue;
                key = key.slice(0, -6);
            } else if (key.endsWith("|frame")) {
                continue;
            }
            if (!key.startsWith(prefix)) continue;
            if (/^\d+:\d+$/.test(key.slice(prefix.length)))
                return scheme;
        }
        return "";
    }

    function resolveAutoScheme() {
        if (!page._autoSchemeCacheReady) return;
        const wall = page.autoSchemeWallpaper;
        if (!wall) {
            autoSchemeProc.running = false;
            page._autoSchemeRequestedWall = "";
            page.autoScheme = "scheme-tonal-spot";
            return;
        }
        const cached = page.lookupCachedAutoScheme(wall, page._autoSchemeCacheText);
        if (cached.length > 0) {
            autoSchemeProc.running = false;
            page._autoSchemeRequestedWall = wall;
            page.autoScheme = cached;
            return;
        }
        if (page._autoSchemeRequestedWall === wall && autoSchemeProc.running)
            return;
        page._autoSchemeRequestedWall = wall;
        autoSchemeProc.running = false;
        autoSchemeProc.running = true;
    }

    onAutoSchemeWallpaperChanged: {
        if (page._autoSchemeCacheReady)
            autoSchemeCache.reload();
    }

    FileView {
        id: autoSchemeCache
        path: page.autoSchemeCachePath
        watchChanges: true
        printErrors: false
        onLoaded: {
            page._autoSchemeCacheText = autoSchemeCache.text();
            page._autoSchemeCacheReady = true;
            page.resolveAutoScheme();
        }
        onLoadFailed: {
            page._autoSchemeCacheText = "";
            page._autoSchemeCacheReady = true;
            page.resolveAutoScheme();
        }
        onFileChanged: autoSchemeCache.reload()
    }

    Process {
        id: autoSchemeProc
        // Fallback only on a cache miss (or missing cache file): measures the
        // wallpaper once without spawning a shell on cached opens.
        command: ["bash", "-c", `
            wall="$1"; cache="$2"; detect="$3"; detect_on="$1"
            [ -f "$wall" ] || { echo scheme-tonal-spot; exit 0; }
            key="$wall:$(stat -c '%Y:%s' "$wall")"
            # switchwall keeps a video's answer under a key of its own, measured on its first frame.
            case "\${wall,,}" in *.mp4|*.webm|*.mkv|*.avi|*.mov|*.m4v|*.ogv) key="$key|frame"; detect_on="\${4:-$wall}" ;; esac
            # Through the environment: awk -v would read a backslash in the path as an escape.
            scheme="$(CACHE_KEY="$key" awk -F '\\t' '$1 == ENVIRON["CACHE_KEY"] { print $2; exit }' "$cache" 2>/dev/null)"
            venv="\${ILLOGICAL_IMPULSE_VIRTUAL_ENV/#\\~/$HOME}"
            [ -n "$scheme" ] || scheme="$("$venv/bin/python" "$detect" "$detect_on" 2>/dev/null)"
            printf '%s\\n' "\${scheme:-scheme-tonal-spot}"
        `, "auto-scheme", page.autoSchemeWallpaper,
            page.autoSchemeCachePath,
            `${FileUtils.trimFileProtocol(Directories.scriptPath)}/colors/scheme_for_image.py`,
            FileUtils.trimFileProtocol(Config.options.background.thumbnailPath)]
        stdout: StdioCollector {
            onStreamFinished: {
                const scheme = text.trim();
                if (scheme.startsWith("scheme-"))
                    page.autoScheme = scheme;
            }
        }
    }

    // Started detached: this page is rebuilt as soon as the new colors land,
    // and a run it owned would be killed along with it, before the steps that
    // follow the colors (terminal colors, the login background, the portal).
    // The new colors reach this page through MaterialThemeLoader's file watch.
    //
    // Runs wait their turn, since two at once race each other to the same
    // files and the slower one wins. A mode pick is kept until a run takes it,
    // so a Light click cannot be lost behind a palette pick queued after it.
    // The lock stays with the wrapper: whatever switchwall leaves running
    // must not hold it.
    //
    // Each click takes a ticket, and a run that gets its turn only goes ahead
    // if no click came after it: switchwall reads the config as it starts, so
    // the newest waiting run carries every pick before it, and clicking
    // through the styles costs one regeneration rather than one each.
    function applyTheme(mode) {
        Quickshell.execDetached(["bash", "-c",
            'd="${XDG_RUNTIME_DIR:-/tmp}/quickshell-ii-theme"; mkdir -p "$d" || exit 1;'
            + ' if [ -n "$1" ]; then printf "%s\\n" "$1" > "$d/mode"; fi;'
            + ' exec 8>"$d/ticket.lock"; flock 8 || exit 1;'
            + ' t=$(( $(cat "$d/ticket" 2>/dev/null || echo 0) + 1 )); printf "%s" "$t" > "$d/ticket"; exec 8>&-;'
            + ' exec 9>"$d/lock"; flock 9 || exit 1;'
            + ' [ "$(cat "$d/ticket" 2>/dev/null)" = "$t" ] || exit 0;'
            + ' m=""; if [ -e "$d/mode" ]; then m=$(cat "$d/mode"); rm -f "$d/mode"; fi;'
            + ' "$0" --noswitch ${m:+--mode "$m"} 9>&-',
            Directories.wallpaperSwitchScriptPath, mode ?? ""]);
    }

    component SmallLightDarkPreferenceButton: RippleButton {
        id: smallLightDarkPreferenceButton
        required property bool dark
        property color colText: toggled ? Appearance.colors.colOnPrimary : Appearance.colors.colOnLayer2
        padding: 5
        Layout.fillWidth: true
        toggled: Appearance.m3colors.darkmode === dark
        colBackground: Appearance.colors.colLayer2
        onClicked: {
            applyTheme(dark ? "dark" : "light");
        }
        contentItem: Item {
            anchors.centerIn: parent
            ColumnLayout {
                anchors.centerIn: parent
                spacing: 0
                MaterialSymbol {
                    Layout.alignment: Qt.AlignHCenter
                    iconSize: 30
                    text: dark ? "dark_mode" : "light_mode"
                    color: smallLightDarkPreferenceButton.colText
                }
                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    text: dark ? Translation.tr("Dark") : Translation.tr("Light")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: smallLightDarkPreferenceButton.colText
                }
            }
        }
    }

    // Wallpaper selection
    ContentSection {
        icon: "format_paint"
        title: Translation.tr("Wallpaper & Colors")
        Layout.fillWidth: true

        RowLayout {
            Layout.fillWidth: true

            Item {
                id: wallpaperPreviewBox
                implicitWidth: 340
                implicitHeight: 200
                readonly property bool isVideo: Appearance._wallpaperIsVideo
                
                ThumbnailImage {
                    id: wallpaperPreviewImage
                    visible: !wallpaperPreviewBox.isVideo
                    anchors.fill: parent
                    fillMode: Image.PreserveAspectCrop
                    // Reads the cached thumbnail rather than the wallpaper.
                    // sourceSize caps how large the pixmap ends up, not how much
                    // work it takes to get there — PNG has no scaled-decode
                    // path, so a 4K wallpaper was decoded at 4K and thrown away
                    // down to this size every time the page was rebuilt.
                    sourcePath: wallpaperPreviewBox.isVideo ? "" : Config.options.background.wallpaperPath
                    sourceSize: Images.wallpaperPreviewSourceSize
                    layer.enabled: visible
                    layer.effect: OpacityMask {
                        maskSource: Rectangle {
                            width: wallpaperPreviewImage.width
                            height: wallpaperPreviewImage.height
                            radius: Appearance.rounding.normal
                        }
                    }
                }
                
                Loader {
                    id: videoPreviewLoader
                    active: wallpaperPreviewBox.isVideo
                    anchors.fill: parent
                    source: wallpaperPreviewBox.isVideo ? "VideoWallpaperPreview.qml" : ""
                }
            }

            ColumnLayout {                
                RippleButtonWithIcon {
                    enabled: !randomWallProc.running
                    Layout.fillWidth: true
                    buttonRadius: Appearance.rounding.small
                    centerContent: true
                    materialIcon: "wallpaper"
                    mainText: randomWallProc.running ? Translation.tr("Applying...") : Translation.tr("Default Wallpaper")
                    onClicked: {
                        randomWallProc.scriptPath = `${Directories.scriptPath}/colors/random/set_default_wall.sh`;
                        randomWallProc.running = true;
                    }

                    StyledToolTip {
                        text: Translation.tr("Reset to the default theme wallpaper")
                    }
                }
                RippleButtonWithIcon {
                    enabled: !randomWallProc.running
                    visible: Config.options.policies.weeb === 1
                    Layout.fillWidth: true
                    buttonRadius: Appearance.rounding.small
                    centerContent: true
                    materialIcon: "ifl"
                    mainText: randomWallProc.running ? Translation.tr("Be patient...") : Translation.tr("Random: osu! seasonal")
                    onClicked: {
                        randomWallProc.scriptPath = `${Directories.scriptPath}/colors/random/random_osu_wall.sh`;
                        randomWallProc.running = true;
                    }
                    StyledToolTip {
                        text: Translation.tr("Random osu! seasonal background\nImage is saved to ~/Pictures/Wallpapers")
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    uniformCellSizes: true

                    RippleButtonWithIcon {
                        Layout.fillWidth: true
                        centerContent: true
                        materialIcon: "wallpaper"
                        mainText: Translation.tr("Wallpaper")
                        StyledToolTip {
                            text: Translation.tr("Pick wallpaper image on your system")
                        }
                        onClicked: {
                            Quickshell.execDetached(`${Directories.wallpaperSwitchScriptPath}`);
                        }
                    }
                    RippleButtonWithIcon {
                        Layout.fillWidth: true
                        centerContent: true
                        materialIcon: "slideshow"
                        mainText: Translation.tr("Slideshow")
                        StyledToolTip {
                            text: Translation.tr("Rotate the wallpaper through a folder's images")
                        }
                        onClicked: {
                            const configured = (Config.options?.background?.slideshow?.folder ?? "").trim();
                            const slideshowDir = configured.length > 0
                                ? CF.FileUtils.trimFileProtocol(configured)
                                : `${CF.FileUtils.trimFileProtocol(Directories.pictures)}/Wallpapers`;
                            slideshowFolderProc.command = ["bash", "-c",
                                'zenity --file-selection --directory --filename="$1/" --title="$2"',
                                "--", slideshowDir, Translation.tr("Choose slideshow folder")];
                            slideshowFolderProc.running = false;
                            slideshowFolderProc.running = true;
                        }
                    }
                }
                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    uniformCellSizes: true

                    SmallLightDarkPreferenceButton {
                        Layout.fillHeight: true
                        dark: false
                    }
                    SmallLightDarkPreferenceButton {
                        Layout.fillHeight: true
                        dark: true
                    }
                }
            }
        }

        // A style chosen outright that matches what Auto gives this wallpaper
        // shows as Auto, since its button is the one left off.
        ConfigSelectionArray {
            justify: true
            currentValue: Config.options.appearance.palette.type === page.autoScheme
                ? "auto" : Config.options.appearance.palette.type
            onSelected: newValue => {
                Config.options.appearance.palette.type = newValue;
                paletteApplyTimer.restart();
            }

            Timer {
                id: paletteApplyTimer
                interval: 150
                repeat: false
                onTriggered: {
                    applyTheme("");
                }
            }
            options: [
                {
                    "value": "auto",
                    "displayName": Translation.tr("Auto")
                },
                {
                    "value": "scheme-content",
                    "displayName": Translation.tr("Content")
                },
                {
                    "value": "scheme-expressive",
                    "displayName": Translation.tr("Expressive")
                },
                {
                    "value": "scheme-fidelity",
                    "displayName": Translation.tr("Fidelity")
                },
                {
                    "value": "scheme-fruit-salad",
                    "displayName": Translation.tr("Fruit Salad")
                },
                {
                    "value": "scheme-monochrome",
                    "displayName": Translation.tr("Monochrome")
                },
                {
                    "value": "scheme-neutral",
                    "displayName": Translation.tr("Neutral")
                },
                {
                    "value": "scheme-rainbow",
                    "displayName": Translation.tr("Rainbow")
                },
                {
                    "value": "scheme-tonal-spot",
                    "displayName": Translation.tr("Tonal Spot")
                }
            ].filter(option => option.value !== page.autoScheme)
        }

        // The choices on the right of each row sit against the right edge at
        // their own width, so every row ends on the same line.
        ConfigRow {
            ConfigSwitch {
                Layout.fillWidth: false
                Layout.preferredWidth: (page.baseWidth - 4) / 2
                Layout.alignment: Qt.AlignBottom
                buttonIcon: "ev_shadow"
                text: Translation.tr("Transparency")
                checked: Config.options.appearance.transparency.enable
                onCheckedChanged: {
                    Config.options.appearance.transparency.enable = checked;
                }
            }

            Item {
                Layout.fillWidth: true
            }

            ContentSubsection {
                title: Translation.tr("Screen round corner")

                Layout.fillWidth: false


                Layout.preferredWidth: screenCornerChoices.naturalWidth

                ConfigSelectionArray {
                    id: screenCornerChoices
                    currentValue: Config.options.appearance.fakeScreenRounding
                    onSelected: newValue => {
                        Config.options.appearance.fakeScreenRounding = newValue;
                    }
                    options: [
                        {
                            displayName: Translation.tr("No"),
                            icon: "close",
                            value: 0
                        },
                        {
                            displayName: Translation.tr("Yes"),
                            icon: "check",
                            value: 1
                        },
                        {
                            displayName: Translation.tr("When not fullscreen"),
                            icon: "fullscreen_exit",
                            value: 2
                        }
                    ]
                }
            }
        }
    }

    // Laid out as the Bar and Dock pages lay out the same choices, and saved
    // through the same shared rules, so a Hug dock keeps facing the bar
    // whichever page moves it.
    ContentSection {
        icon: "screenshot_monitor"
        title: Translation.tr("Bar & Dock")

        BarModeChoices {}

        ConfigRow {
            ContentSubsection {
                title: Appearance.sizes.barIsIsland ? Translation.tr("Island position") : Translation.tr("Bar position")

                BarPositionChoices {}
            }

            ContentSubsection {
                title: Translation.tr("Island style")
                visible: Appearance.sizes.barIsIsland
                Layout.fillWidth: false
                Layout.preferredWidth: islandStyleChoices.naturalWidth

                IslandStyleChoices { id: islandStyleChoices }
            }

            ContentSubsection {
                title: Translation.tr("Corner style")
                visible: !Appearance.sizes.barIsIsland

                Layout.fillWidth: false


                Layout.preferredWidth: barStyleChoices.naturalWidth

                BarStyleChoices { id: barStyleChoices }
            }
        }

        ConfigRow {
            ContentSubsection {
                title: Translation.tr("Dock position")

                // The edge the dock actually occupies, not the saved one: the
                // resolver already flips an edge the bar holds. The bar's own
                // edge is dimmed, since asking for it only sends the bar to the
                // far side, which Bar position above does directly, and so are
                // the edges a Hug dock can't run the length of.
                ConfigSelectionArray {
                    currentValue: Config.options.dock.enable ? Appearance.sizes.dockEdge : "off"
                    onSelected: newValue => {
                        if (newValue === "off") {
                            Config.options.dock.enable = false;
                            return;
                        }
                        Appearance.sizes.placeDock(newValue);
                    }
                    options: [
                        { displayName: Translation.tr("Off"), icon: "close", value: "off" },
                        { displayName: Translation.tr("Top"), icon: "arrow_upward", value: "top" },
                        { displayName: Translation.tr("Left"), icon: "arrow_back", value: "left" },
                        { displayName: Translation.tr("Bottom"), icon: "arrow_downward", value: "bottom" },
                        { displayName: Translation.tr("Right"), icon: "arrow_forward", value: "right" }
                    ].map(option => Object.assign({ enabled: option.value === "off"
                        || (Appearance.sizes.dockEdgeAllowed(option.value)
                            && !(Appearance.sizes.barShown && option.value === Appearance.sizes.barEdge)) }, option))
                }
            }

            ContentSubsection {
                title: Translation.tr("Dock style")

                Layout.fillWidth: false


                Layout.preferredWidth: dockStyleChoices.naturalWidth

                DockStyleChoices { id: dockStyleChoices }
            }
        }
    }
}
