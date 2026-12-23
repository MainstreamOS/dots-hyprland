pragma ComponentBehavior: Bound

import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.widgets.widgetCanvas
import qs.modules.common.functions as CF
import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import QtMultimedia
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Mpris

import qs.modules.ii.background.widgets
import qs.modules.ii.background.widgets.clock
import qs.modules.ii.background.widgets.weather
import qs.modules.ii.background.widgets.media
import qs.modules.ii.background.widgets.images
import qs.modules.ii.background.widgets.resources
import qs.modules.ii.background.widgets.visualizer
import qs.modules.ii.background.widgets.calendar
import qs.modules.ii.background.widgets.worldclock
import qs.modules.ii.background.widgets.notes
import qs.modules.ii.background.widgets.todo
import qs.modules.ii.background.widgets.timers
import qs.modules.ii.background.transitions

Variants {
    id: root
    model: Quickshell.screens

    PanelWindow {
        id: bgRoot

        required property var modelData

        // Hide when fullscreen
        property list<HyprlandWorkspace> workspacesForMonitor: Hyprland.workspaces.values.filter(workspace => workspace.monitor && workspace.monitor.name == monitor?.name)
        property bool hasFullscreenWindow: HyprlandData.activeWorkspaceHasFullscreen(modelData.name)
        visible: GlobalStates.screenLocked || !hasFullscreenWindow || !Config?.options.background.hideWhenFullscreen

        // Workspaces
        property HyprlandMonitor monitor: Hyprland.monitorFor(modelData)
        property list<var> relevantWindows: HyprlandData.windowList.filter(win => win.monitor == monitor?.id && win.workspace.id >= 0).sort((a, b) => a.workspace.id - b.workspace.id)
        property int firstWorkspaceId: relevantWindows[0]?.workspace.id || 1
        // Take the max of: last workspace containing a window, any visited
        // workspace on this monitor, and the active workspace. Using only
        // window-bearing workspaces caps lastWorkspaceId at 10 when workspaces
        // 11+ are empty, which then pins parallax fraction to 1 past workspace 10.
        property int lastWorkspaceId: Math.max(
            relevantWindows[relevantWindows.length - 1]?.workspace.id || 1,
            workspacesForMonitor.reduce((m, w) => Math.max(m, w.id), 1),
            monitor?.activeWorkspace?.id ?? 1
        )
        property int workspaceChunkSize: Config?.options.bar.workspaces.shown ?? 10
        property int totalWorkspaces: Math.ceil(lastWorkspaceId / workspaceChunkSize) * workspaceChunkSize
        // Wallpaper
        // A monitor other than the default one can be given a picture of its
        // own from the desktop menu. The default monitor always draws the main
        // wallpaper, the one the colors come from, so it is never handed one.
        readonly property string screenName: bgRoot.modelData?.name ?? ""
        // Pictures this screen could not load, so a moved or deleted file gives
        // way to the main wallpaper instead of leaving the screen bare.
        property var failedPicturePaths: ({})
        readonly property var monitorPicture: {
            const picture = MonitorWallpapers.pictureFor(bgRoot.screenName);
            return (picture && !bgRoot.failedPicturePaths[picture.path]) ? picture : null;
        }
        readonly property bool mainWallpaperIsVideo: Wallpapers.isVideoFile(Config.options.background.wallpaperPath)
        property bool wallpaperIsVideo: !bgRoot.monitorPicture && bgRoot.mainWallpaperIsVideo
        property string wallpaperPath: bgRoot.monitorPicture ? bgRoot.monitorPicture.path
            : (bgRoot.mainWallpaperIsVideo ? Config.options.background.thumbnailPath : Config.options.background.wallpaperPath)
        // Preserve a minimum 10% headroom so parallax has range to move through even when
        // workspaceZoom is 1. Matches pre-refactor behavior which had a hardcoded 1.1 baseline.
        readonly property real parallaxRation: Math.max(1.1, Config.options.background.parallax.workspaceZoom)
        property int wallpaperWidth: modelData.width // Some reasonable init value, to be updated
        property int wallpaperHeight: modelData.height // Some reasonable init value, to be updated
        // What the picture on its way in decodes to. Its place on screen stays
        // the old picture's until the swap starts, so nothing moves under the effect.
        property int decodeWidth: modelData.width
        property int decodeHeight: modelData.height
        readonly property real decodeScale: Math.max(logicalScreenWidth / Math.max(1, decodeWidth),
            logicalScreenHeight / Math.max(1, decodeHeight)) * parallaxRation
        // monitor.width/height are the monitor's physical mode and monitor.scale is the Hyprland
        // scale factor, so dividing gives the two logical edge lengths. Hyprland states a mode in
        // the panel's own orientation, which makes that pair right as a set of magnitudes and
        // wrong as an assignment to horizontal and vertical the moment an output is turned;
        // HyprlandMonitor carries no transform, so it cannot tell them apart on its own.
        // ShellScreen has the rotation applied and decides which magnitude is which. Only the
        // orientation is taken from it, because a scale change cannot turn a monitor, so the axis
        // choice stays good between ShellScreen notifications, which a PanelWindow does not emit
        // reliably on live reconfigure. The magnitudes stay with monitor.scale, the property that
        // does fire on a live scale change, so the new size is right on the first pass.
        readonly property bool screenIsPortrait: {
            // Read for its change signal alone. HyprlandData.monitors is reassigned on every
            // Hyprland event, so a rotation that alters neither the mode nor the scale still
            // re-runs this and re-reads the geometry below.
            const _ = HyprlandData.monitors;
            return bgRoot.modelData.height > bgRoot.modelData.width;
        }
        readonly property real logicalMonitorEdgeA: bgRoot.monitor && bgRoot.monitor.scale > 0 ? bgRoot.monitor.width / bgRoot.monitor.scale : 0
        readonly property real logicalMonitorEdgeB: bgRoot.monitor && bgRoot.monitor.scale > 0 ? bgRoot.monitor.height / bgRoot.monitor.scale : 0
        readonly property real logicalScreenWidth: (logicalMonitorEdgeA > 0 && logicalMonitorEdgeB > 0) ? (bgRoot.screenIsPortrait ? Math.min(logicalMonitorEdgeA, logicalMonitorEdgeB) : Math.max(logicalMonitorEdgeA, logicalMonitorEdgeB)) : bgRoot.width
        readonly property real logicalScreenHeight: (logicalMonitorEdgeA > 0 && logicalMonitorEdgeB > 0) ? (bgRoot.screenIsPortrait ? Math.max(logicalMonitorEdgeA, logicalMonitorEdgeB) : Math.min(logicalMonitorEdgeA, logicalMonitorEdgeB)) : bgRoot.height
        readonly property real minSuitableScale: (wallpaperWidth > 0 && wallpaperHeight > 0 && logicalScreenWidth > 0 && logicalScreenHeight > 0)
            ? Math.max(logicalScreenWidth / wallpaperWidth, logicalScreenHeight / wallpaperHeight)
            : 1
        readonly property real effectiveWallpaperScale: minSuitableScale * parallaxRation
        property real scaledWallpaperWidth: wallpaperWidth * effectiveWallpaperScale
        property real scaledWallpaperHeight: wallpaperHeight * effectiveWallpaperScale
        property real parallaxTotalPixelsX: Math.max(0, scaledWallpaperWidth - logicalScreenWidth)
        property real parallaxTotalPixelsY: Math.max(0, scaledWallpaperHeight - logicalScreenHeight)
        // Which axis the cover fit actually left room on. Comparing the picture against itself
        // answers that on a landscape screen and inverts it on a portrait one, where a wide
        // picture is the one with spare width, so the pan would crawl along the axis holding
        // only the parallax headroom. Kept as it was where it already agrees, so no ordinary
        // screen changes how it moves.
        readonly property bool verticalParallax: (Config.options.background.parallax.autoVertical && (bgRoot.screenIsPortrait ? (parallaxTotalPixelsY > parallaxTotalPixelsX) : (wallpaperHeight > wallpaperWidth))) || Config.options.background.parallax.vertical
        // Position
        property real clockX: (modelData.width / 2)
        property real clockY: (modelData.height / 2)
        property var textHorizontalAlignment: {
            if (Config.options.lock.centerClock && GlobalStates.screenLocked)
                return Text.AlignHCenter;
            if (clockX < screen.width / 3)
                return Text.AlignLeft;
            if (clockX > screen.width * 2 / 3)
                return Text.AlignRight;
            return Text.AlignHCenter;
        }
        // Colors
        property bool shouldBlur: (GlobalStates.screenLocked && Config.options.lock.blur.enable)
        property color dominantColor: Appearance.colors.colPrimary // Default, to be changed
        property bool dominantColorIsDark: dominantColor.hslLightness < 0.5
        property color colText: {
            return (GlobalStates.screenLocked && shouldBlur) ? Appearance.colors.colOnLayer0 : CF.ColorUtils.colorWithLightness(Appearance.colors.colPrimary, (dominantColorIsDark ? 0.8 : 0.12));
        }
        Behavior on colText {
            animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
        }

        // Layer props
        screen: modelData
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: (GlobalStates.screenLocked && !scaleAnim.running) ? WlrLayer.Overlay : WlrLayer.Bottom
        // WlrLayershell.layer: WlrLayer.Bottom
        WlrLayershell.namespace: "quickshell:background"
        WlrLayershell.keyboardFocus: GlobalStates.desktopWidgetKeyboardFocus ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        color: "transparent"

        onWallpaperPathChanged: {
            bgRoot.updateZoomScale();
            // Clock position gets updated after zoom scale is updated
        }

        // The picture on screen, remembered so the next one can be brought
        // in over it. It is set only once a picture has loaded, so a path
        // that never loads is never the one being carried off.
        property url shownWallpaper: ""
        property bool wallpaperSwapPending: false
        // The picture being drawn, which follows wallpaperPath once its size is
        // known and the old picture is ready to cover the change.
        property string displayedPath: ""
        property var pendingPicture: null
        // True for the moment a new size lands, so the picture goes straight to
        // its place, under the old one, rather than gliding there during the effect.
        property bool placingPicture: false
        property bool holdingPlace: false
        property bool backdropsHeld: false
        property real heldX: 0
        property real heldY: 0

        // A screen's own picture is known a moment after the shell starts or
        // the monitor is plugged in. Until then a change lands without an
        // effect, so the picture comes up directly instead of animating in
        // over the main wallpaper. The timer lets effects through should that
        // moment never come.
        property bool pictureSettled: false
        readonly property bool pictureKnown: MonitorWallpapers.ready && MonitorWallpapers.knows(bgRoot.screenName)
        onPictureKnownChanged: if (bgRoot.pictureKnown) Qt.callLater(() => bgRoot.pictureSettled = true)
        Timer {
            running: !bgRoot.pictureSettled
            interval: 3000
            onTriggered: bgRoot.pictureSettled = true
        }
        // A screen plugged in after the wallpaper was set has no change to
        // react to, so it is measured once here.
        Component.onCompleted: {
            if (bgRoot.pictureKnown) bgRoot.pictureSettled = true;
            bgRoot.updateZoomScale();
        }
        Connections {
            target: MonitorWallpapers
            // A new pick may be the same file put back, so it gets another try.
            function onAssigned(monitorName) {
                if (monitorName === bgRoot.screenName) bgRoot.failedPicturePaths = ({});
            }
        }
        property string swapEffect: "fade"
        // The knobs the effects turn. Every one is animated on every run
        // and the effects differ only in where each ends, so switching the
        // effect between two changes cannot leave a knob stranded.
        property real incomingShift: 0    // px the new picture still sits to the right
        property real incomingZoom: 1     // scale the new picture settles down from
        property real outgoingShift: 0    // px the old picture has moved left
        property real outgoingRevealed: 0 // px of the old picture uncovered from the left

        // Slide has to carry a picture its own width, not the screen's. The
        // parallax leaves both pictures wider than the screen and sitting at a
        // negative x, so a screen's worth of travel stops with a column of the
        // old one still on show, and clearing it at the end of the run swaps
        // that column for the new picture in a single frame. Both pictures use
        // the one distance so they stay a pair, and the leaving one only has
        // to reach the left edge for the arriving one to be clear of the right.
        readonly property real slideDistance: Math.max(
            outgoing.x + outgoing.width,
            bgRoot.logicalScreenWidth - wallpaper.x)

        function resetSwapKnobs() {
            incomingShift = 0;
            incomingZoom = 1;
            outgoingShift = 0;
            outgoingRevealed = 0;
        }

        function holdBackdrops() {
            if (backdropsHeld) return;
            backdropsHeld = true;
            wallpaper.backdropFreeze();
            WallpaperPlacement.freeze(screenName);
        }

        function letGoBackdrops(fadeMs) {
            backdropStep.stop();
            if (!backdropsHeld) return;
            backdropsHeld = false;
            wallpaper.backdropRelease(fadeMs);
            WallpaperPlacement.release(screenName, fadeMs);
        }

        // What sits at the screen's edges changes partway through the effect, about
        // when the effect gets there, and is finished changing when the effect is.
        Timer {
            id: backdropStep
            onTriggered: bgRoot.letGoBackdrops(bgRoot.swapRunDuration * 0.65)
        }

        function placePicture(width, height) {
            placingPicture = true;
            wallpaperWidth = width;
            wallpaperHeight = height;
            decodeWidth = width;
            decodeHeight = height;
            Qt.callLater(() => placingPicture = false);
        }

        // A picture of known size. With nothing to carry off it comes up at
        // once. Otherwise the old picture is copied over itself first, so the
        // new one can load unseen underneath.
        function pictureMeasured(path, width, height) {
            if (path === displayedPath) {
                placePicture(width, height);
                return;
            }
            const effect = Config.options.background.wallpaperTransition;
            swapAnimation.stop();
            if (shownWallpaper == "" || !pictureSettled || effect === "none" || wallpaperIsVideo) {
                finishSwap();
                wallpaperSwapPending = false;
                pendingPicture = null;
                placePicture(width, height);
                displayedPath = path;
                return;
            }
            resetSwapKnobs();
            backdropStep.stop();
            holdBackdrops();
            pendingPicture = { "path": path, "width": width, "height": height };
            wallpaperSwapPending = true;
            if (outgoing.source != shownWallpaper) {
                outgoing.x = wallpaper.x;
                outgoing.y = wallpaper.y;
                outgoing.width = wallpaper.width;
                outgoing.height = wallpaper.height;
                outgoing.source = shownWallpaper;
            }
            outgoing.opacity = 1;
            advanceSwap();
        }

        // Each step waits on the one before: the old picture decoded, then the
        // new one decoded underneath it. Only then does the new one take its
        // place and the effect start, so no frame shows either picture out of place.
        function advanceSwap() {
            if (!wallpaperSwapPending || outgoing.status !== Image.Ready) return;
            if (pendingPicture && displayedPath !== pendingPicture.path) {
                decodeWidth = pendingPicture.width;
                decodeHeight = pendingPicture.height;
                displayedPath = pendingPicture.path;
            }
            if (wallpaper.status !== Image.Ready) return;
            // A pan already under way stops where it is, unless a new size moves the picture anyway.
            const resized = pendingPicture && (pendingPicture.width !== wallpaperWidth || pendingPicture.height !== wallpaperHeight);
            if (pendingPicture) placePicture(pendingPicture.width, pendingPicture.height);
            pendingPicture = null;
            wallpaperSwapPending = false;
            heldX = resized ? wallpaper.pannedX : wallpaper.x;
            heldY = resized ? wallpaper.pannedY : wallpaper.y;
            holdingPlace = true;
            swapEffect = TransitionEffects.resolve(Config.options.background.wallpaperTransition);
            backdropStep.interval = swapRunDuration * 0.35;
            backdropStep.restart();
            swapAnimation.restart();
        }

        function finishSwap() {
            shaderRunning = false;
            shaderProgress = 0;
            shaderTime = 0;
            outgoing.source = "";
            outgoing.opacity = 0;
            pendingPicture = null;
            holdingPlace = false;
            letGoBackdrops(0);
            resetSwapKnobs();
        }

        // A shader run keeps the native knobs at rest and drives these
        // two instead; the shader draws both pictures while it is on.
        property bool shaderRunning: false
        property real shaderProgress: 0
        property real shaderTime: 0
        readonly property bool swapIsShader: TransitionEffects.isShader(swapEffect)
        readonly property int swapRunDuration: TransitionEffects.durationFor(swapEffect)

        SequentialAnimation {
            id: swapAnimation
            ScriptAction {
                script: {
                    bgRoot.incomingShift = bgRoot.swapEffect === "slide" ? bgRoot.slideDistance : 0;
                    bgRoot.incomingZoom = bgRoot.swapEffect === "zoom" ? 1.08 : 1;
                    bgRoot.outgoingShift = 0;
                    bgRoot.outgoingRevealed = 0;
                    bgRoot.shaderProgress = 0;
                    bgRoot.shaderTime = 0;
                    outgoing.opacity = 1;
                    bgRoot.shaderRunning = bgRoot.swapIsShader;
                }
            }
            ParallelAnimation {
                NumberAnimation {
                    target: outgoing
                    property: "opacity"
                    to: (bgRoot.swapEffect === "fade" || bgRoot.swapEffect === "zoom") ? 0 : 1
                    duration: bgRoot.swapRunDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveEffects
                }
                NumberAnimation {
                    target: bgRoot
                    property: "outgoingShift"
                    to: bgRoot.swapEffect === "slide" ? -bgRoot.slideDistance : 0
                    duration: bgRoot.swapRunDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveEffects
                }
                NumberAnimation {
                    target: bgRoot
                    property: "incomingShift"
                    to: 0
                    duration: bgRoot.swapRunDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveEffects
                }
                NumberAnimation {
                    target: bgRoot
                    property: "incomingZoom"
                    to: 1
                    duration: bgRoot.swapRunDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveEffects
                }
                NumberAnimation {
                    target: bgRoot
                    property: "outgoingRevealed"
                    to: bgRoot.swapEffect === "wipe" ? bgRoot.logicalScreenWidth : 0
                    duration: bgRoot.swapRunDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveEffects
                }
                // A shader's progress is its timeline: the ring, peel or glitch
                // sweeps the whole screen at one speed, so an easing that settles
                // early would park the effect at the corners for the rest of the run.
                NumberAnimation {
                    target: bgRoot
                    property: "shaderProgress"
                    to: bgRoot.swapIsShader ? 1 : 0
                    duration: bgRoot.swapRunDuration
                    easing.type: Easing.Linear
                }
                NumberAnimation {
                    target: bgRoot
                    property: "shaderTime"
                    to: bgRoot.swapIsShader ? bgRoot.swapRunDuration / 1000 : 0
                    duration: bgRoot.swapRunDuration
                }
            }
            ScriptAction { script: bgRoot.finishSwap() }
        }

        // Wallpaper zoom scale
        // A picture given to this screen carries the size it was measured at
        // when picked. Anything else is measured one run at a time, and a
        // change that lands during a run is measured once that run ends, so a
        // late answer can never size the wrong picture.
        function updateZoomScale() {
            const picture = bgRoot.monitorPicture;
            if (picture && picture.path === bgRoot.wallpaperPath && picture.width > 0 && picture.height > 0) {
                bgRoot.pictureMeasured(picture.path, picture.width, picture.height);
                return;
            }
            // With no path yet, magick would wait on input that never comes.
            if (bgRoot.wallpaperPath.length === 0) {
                getWallpaperSizeProc.path = "";
                getWallpaperSizeProc.running = false;
                bgRoot.pictureMeasured(bgRoot.fallbackWallpaper, bgRoot.modelData.width, bgRoot.modelData.height);
                return;
            }
            // Ending a run measures again from its exit, so the newest path is the one sized.
            if (getWallpaperSizeProc.running) {
                if (getWallpaperSizeProc.path !== bgRoot.wallpaperPath) {
                    getWallpaperSizeProc.path = "";
                    getWallpaperSizeProc.running = false;
                }
                return;
            }
            getWallpaperSizeProc.path = bgRoot.wallpaperPath;
            getWallpaperSizeProc.running = true;
            measureDeadline.restart();
        }
        // A picture is never kept off the screen by a measurement that hangs.
        // It comes up sized to the screen, and a late answer sizes it properly.
        Timer {
            id: measureDeadline
            interval: 3000
            onTriggered: {
                bgRoot.pictureMeasured(bgRoot.wallpaperPath || bgRoot.fallbackWallpaper, bgRoot.modelData.width, bgRoot.modelData.height);
            }
        }
        readonly property string fallbackWallpaper: Quickshell.shellPath("assets/images/default_wallpaper.webp")
        Process {
            id: getWallpaperSizeProc
            property string path
            // One line per frame for an animated picture; the first is enough.
            // -ping reads the size from the header instead of decoding the
            // whole picture.
            command: ["magick", "identify", "-ping", "-format", "%w %h\n", getWallpaperSizeProc.path]
            stdout: StdioCollector {
                id: wallpaperSizeOutputCollector
            }
            onExited: {
                if (getWallpaperSizeProc.path !== bgRoot.wallpaperPath) {
                    bgRoot.updateZoomScale();
                    return;
                }
                const [width, height] = wallpaperSizeOutputCollector.text.split("\n")[0].split(" ").map(Number);
                // A picture that cannot be measured is sized to the screen
                // rather than to whatever was shown before it.
                const measured = width > 0 && height > 0;
                measureDeadline.stop();
                bgRoot.pictureMeasured(bgRoot.wallpaperPath || bgRoot.fallbackWallpaper,
                    measured ? width : bgRoot.modelData.width, measured ? height : bgRoot.modelData.height);
            }
        }

        // Wallpaper
        Item {
            anchors.fill: parent

            // Lowest in the stack, so a widget that takes right clicks of its
            // own still gets them and only bare desktop opens the menu.
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.RightButton
                onClicked: event => {
                    if (GlobalStates.screenLocked) return;
                    GlobalStates.desktopMenuScreen = bgRoot.screen;
                    GlobalStates.desktopMenuX = event.x;
                    GlobalStates.desktopMenuY = event.y;
                    GlobalStates.desktopMenuOpen = true;
                }
            }

            // Wallpaper
            StyledImage {
                id: wallpaper
                visible: opacity > 0 && !blurLoader.active
                // Once a picture has shown, the layer stays opaque through
                // every later load: the last frame is retained while the next
                // decodes, and the transition above needs a complete picture
                // underneath from its first frame.
                opacity: bgRoot.wallpaperIsVideo ? 0 : ((status === Image.Ready || bgRoot.shownWallpaper != "") ? 1 : 0)
                cache: false
                // Slide brings the new picture in from the right and zoom
                // settles it down from slightly larger; both leave x and y,
                // which the parallax owns, untouched.
                transform: [
                    Translate { x: bgRoot.incomingShift },
                    Scale {
                        origin.x: wallpaper.width / 2
                        origin.y: wallpaper.height / 2
                        xScale: bgRoot.incomingZoom
                        yScale: bgRoot.incomingZoom
                    }
                ]
                onStatusChanged: {
                    if (status === Image.Ready) {
                        bgRoot.shownWallpaper = source;
                        bgRoot.advanceSwap();
                    } else if (status === Image.Error) {
                        // This screen's own picture would not load (moved,
                        // deleted, or on a drive not mounted yet), so it gives
                        // way to the main wallpaper. Marking it moves the
                        // source on at once, and the change handler sets up
                        // whatever comes next from there.
                        const picture = bgRoot.monitorPicture;
                        if (picture) {
                            bgRoot.failedPicturePaths = Object.assign({}, bgRoot.failedPicturePaths, { [picture.path]: true });
                            return;
                        }
                        swapAnimation.stop();
                        bgRoot.finishSwap();
                        bgRoot.wallpaperSwapPending = false;
                    }
                }
                // Bilinear filtering + mipmap chain. The wallpaper is
                // continuously resampled by parallax animation and per-monitor
                // scaling, so nearest-neighbor sampling (smooth: false) with
                // no mip chain produced the visible "diminished quality" look
                // even on 4K source images. mipmap costs ~33% extra VRAM on
                // the wallpaper texture only, which is trivial on any current
                // GPU and gives correct trilinear downscale during parallax.
                smooth: true
                mipmap: true

                property int effectiveWorkspaceId: GlobalStates.screenLocked ? 1 : (bgRoot.monitor?.activeWorkspace?.id ?? 1)
                property int workspaceIndex: effectiveWorkspaceId - 1
                property real middleFraction: 0.5
                property real fraction: {
                    // middleFraction (0.5) - centered
                    // 1 - end of the picture
                    // Cycle every `workspaceChunkSize` (the visible group size,
                    // typically 10) so that ws 1, 1+N, 1+2N, ... all start
                    // centered, then pan rightward across the remaining
                    // (1 - middleFraction) range until the end of the chunk,
                    // at which point the next chunk re-centers. We deliberately
                    // anchor on chunkSize rather than totalWorkspaces because
                    // totalWorkspaces grows with the highest used workspace id.
                    let cycleSize = bgRoot.workspaceChunkSize;
                    if (cycleSize <= 1) {
                        return middleFraction;
                    }
                    let cycleIdx = ((workspaceIndex % cycleSize) + cycleSize) % cycleSize;
                    return Math.max(0, Math.min(1,
                        middleFraction + (1 - middleFraction) * cycleIdx / (cycleSize - 1)));
                }

                property real usedFractionX: {
                    let usedFraction = middleFraction;
                    if (Config.options.background.parallax.enableWorkspace && !bgRoot.verticalParallax) {
                        usedFraction = fraction;
                    }
                    if (!GlobalStates.screenLocked && Config.options.background.parallax.enableSidebar) {
                        let sidebarFraction = bgRoot.parallaxRation / bgRoot.workspaceChunkSize / 2;
                        // Which way the wallpaper leans follows the edge a panel
                        // occupies rather than its name: a vertical bar can put
                        // both on one side, where they must not cancel out.
                        let openOnRight = (Appearance.sizes.sidebarRightEdge === "right" && GlobalStates.sidebarRightOpen)
                            || (Appearance.sizes.sidebarLeftEdge === "right" && GlobalStates.sidebarLeftOpen);
                        let openOnLeft = (Appearance.sizes.sidebarRightEdge === "left" && GlobalStates.sidebarRightOpen)
                            || (Appearance.sizes.sidebarLeftEdge === "left" && GlobalStates.sidebarLeftOpen);
                        usedFraction += sidebarFraction * (openOnRight - openOnLeft);
                    }
                    return Math.max(0, Math.min(1, usedFraction));
                }
                property real usedFractionY: {
                    let usedFraction = middleFraction;
                    if (Config.options.background.parallax.enableWorkspace && bgRoot.verticalParallax) {
                        usedFraction = fraction;
                    }
                    return Math.max(0, Math.min(1, usedFraction));
                }

                readonly property real pannedX: {
                    if (bgRoot.logicalScreenWidth > width) {
                        // Center the picture
                        return (bgRoot.logicalScreenWidth - width) / 2;
                    }
                    return - bgRoot.parallaxTotalPixelsX * usedFractionX;
                }
                readonly property real pannedY: {
                    if (bgRoot.logicalScreenHeight > height) {
                        // Center the picture
                        return (bgRoot.logicalScreenHeight - height) / 2;
                    }
                    return - bgRoot.parallaxTotalPixelsY * usedFractionY;
                }
                // Still under a transition. A panel closing as the picture is chosen
                // would pan it mid-effect, by far the most on a very wide picture.
                x: bgRoot.holdingPlace ? bgRoot.heldX : pannedX
                y: bgRoot.holdingPlace ? bgRoot.heldY : pannedY

                // Fall back to the bundled default wallpaper when no path is set
                // (e.g. a fresh install before a wallpaper has been chosen), so the
                // background is never blank.
                source: bgRoot.displayedPath
                fillMode: Image.PreserveAspectCrop
                Behavior on x {
                    enabled: !bgRoot.placingPicture
                    NumberAnimation {
                        duration: 600
                        easing.type: Easing.OutCubic
                    }
                }
                Behavior on y {
                    enabled: !bgRoot.placingPicture
                    NumberAnimation {
                        duration: 600
                        easing.type: Easing.OutCubic
                    }
                }
                // For what samples this picture: the widgets over it move after it does.
                signal backdropMoved()
                signal backdropFreeze()
                signal backdropRelease(real fadeMs)
                sourceSize {
                    // Decode at physical pixels on HiDPI displays. The Image's
                    // width/height (logical px) and all parallax math stay
                    // unchanged — only the pixel buffer gets denser, which
                    // costs proportional VRAM but keeps detail when the GPU
                    // resamples during pan.
                    width: Math.min(bgRoot.decodeWidth, bgRoot.decodeWidth * bgRoot.decodeScale * Math.max(1, bgRoot.monitor?.scale ?? 1))
                    height: Math.min(bgRoot.decodeHeight, bgRoot.decodeHeight * bgRoot.decodeScale * Math.max(1, bgRoot.monitor?.scale ?? 1))
                }
                width: bgRoot.scaledWallpaperWidth
                height: bgRoot.scaledWallpaperHeight
            }

            QtObject {
                readonly property var placement: ({
                    "path": bgRoot.displayedPath,
                    "video": bgRoot.wallpaperIsVideo,
                    "x": wallpaper.x,
                    "y": wallpaper.y,
                    "width": wallpaper.width,
                    "height": wallpaper.height,
                })
                onPlacementChanged: WallpaperPlacement.publish(bgRoot.modelData.name, placement)
                Component.onCompleted: WallpaperPlacement.publish(bgRoot.modelData.name, placement)
                Component.onDestruction: WallpaperPlacement.publish(bgRoot.modelData.name, null)
            }

            // mpvpaper draws a video wallpaper on its own surface, which this
            // panel cannot sample and which the compositor hides once a session
            // lock is up, leaving the lock nothing live to blur.
            Loader {
                id: lockVideo
                anchors.fill: wallpaper
                active: bgRoot.wallpaperIsVideo
                    && (GlobalStates.screenLocked || scaleAnim.running)
                visible: !blurLoader.active
                sourceComponent: VideoOutput {
                    // Named rather than reached through `parent`: the player
                    // still drives a VideoOutput found that way, but the frames
                    // never reach an effect reading the same item, which is why
                    // the lock blurred a still of the video instead of the video.
                    id: lockVideoOutput
                    readonly property bool showing: lockVideoPlayer.playbackState === MediaPlayer.PlayingState
                    fillMode: VideoOutput.PreserveAspectCrop
                    MediaPlayer {
                        id: lockVideoPlayer
                        videoOutput: lockVideoOutput
                        source: Config.options.background.wallpaperPath
                        loops: MediaPlayer.Infinite
                        Component.onCompleted: play()
                        // A wallpaper swapped while the screen is locked arrives
                        // after construction, so it needs starting the same way
                        // the first one did.
                        onSourceChanged: if (source != "") play()
                        onErrorOccurred: stop()
                    }
                }
            }

            // The picture being replaced, over the new one until the effect
            // has carried it off, and empty the rest of the time. It keeps
            // the place the old picture had when the change came, so nothing
            // shifts under the effect. The window it sits in is what the wipe
            // narrows from the left; the picture inside holds still so the
            // new one shows through the uncovered part.
            Item {
                id: outgoingClip
                visible: outgoing.source != "" && !blurLoader.active
                clip: true
                x: bgRoot.outgoingRevealed
                y: 0
                width: Math.max(0, parent.width - bgRoot.outgoingRevealed)
                height: parent.height

                Image {
                    id: outgoing
                    asynchronous: true
                    cache: false
                    smooth: true
                    mipmap: true
                    fillMode: Image.PreserveAspectCrop
                    opacity: 0
                    sourceSize: {
                        const dpr = Math.max(1, bgRoot.monitor?.scale ?? 1);
                        return Qt.size(width * dpr, height * dpr);
                    }
                    transform: Translate { x: bgRoot.outgoingShift - bgRoot.outgoingRevealed }
                    // An old picture that no longer decodes (a slideshow can
                    // delete it) is simply not shown leaving; the new one is
                    // already underneath.
                    onStatusChanged: {
                        if (status === Image.Ready) bgRoot.advanceSwap();
                        else if (status === Image.Error) {
                            bgRoot.wallpaperSwapPending = false;
                            bgRoot.finishSwap();
                        }
                    }
                }
            }

            Loader {
                active: bgRoot.shaderRunning
                anchors.fill: parent
                sourceComponent: TransitionShader {
                    fromItem: outgoing
                    toItem: wallpaper
                    fromRect: Qt.rect(-outgoing.x, -outgoing.y, bgRoot.logicalScreenWidth, bgRoot.logicalScreenHeight)
                    toRect: Qt.rect(-wallpaper.x, -wallpaper.y, bgRoot.logicalScreenWidth, bgRoot.logicalScreenHeight)
                    effect: bgRoot.swapEffect
                    progress: bgRoot.shaderProgress
                    time: bgRoot.shaderTime
                }
            }

            Loader {
                id: blurLoader
                active: Config.options.lock.blur.enable && (GlobalStates.screenLocked || scaleAnim.running)
                anchors.fill: wallpaper
                scale: GlobalStates.screenLocked ? Config.options.lock.blur.extraZoom : 1
                Behavior on scale {
                    NumberAnimation {
                        id: scaleAnim
                        duration: 400
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.expressiveEffects
                    }
                }
                sourceComponent: Item {
                    id: lockBlur
                    // The still until the video is really running, so a file
                    // the decoder cannot open leaves the blur something to read.
                    readonly property Item liveSource: (lockVideo.item?.showing ?? false) ? lockVideo.item : wallpaper
                    readonly property bool capped: (lockVideo.item?.showing ?? false)
                        && Config.options.background.videoFrameRate > 0
                    readonly property real dpr: Math.max(1, bgRoot.monitor?.scale ?? 1)
                    property real radius: GlobalStates.screenLocked ? Config.options.lock.blur.radius : 0
                    Behavior on radius {
                        NumberAnimation {
                            duration: Appearance.animation.elementMoveFast.duration
                            easing.type: Appearance.animation.elementMoveFast.type
                            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                        }
                    }
                    // A blur this wide keeps no detail a quarter-size copy loses, so the
                    // Gaussian runs on one with its radius scaled to match: the same look
                    // for a sixteenth of the pixels. A capped video is copied on a timer.
                    ShaderEffectSource {
                        id: lockBlurSource
                        anchors.fill: parent
                        visible: false
                        sourceItem: lockBlur.liveSource
                        hideSource: false
                        live: !lockBlur.capped
                        smooth: true
                        textureSize: Qt.size(
                            Math.max(1, Math.ceil(parent.width * lockBlur.dpr / 4)),
                            Math.max(1, Math.ceil(parent.height * lockBlur.dpr / 4))
                        )
                    }
                    Timer {
                        running: lockBlur.capped
                        interval: Math.max(16, Math.round(1000 / Config.options.background.videoFrameRate))
                        repeat: true
                        triggeredOnStart: true
                        onTriggered: lockBlurSource.scheduleUpdate()
                    }
                    Item {
                        width: parent.width / 4
                        height: parent.height / 4
                        scale: 4
                        transformOrigin: Item.TopLeft
                        visible: lockBlur.radius > 0
                        GaussianBlur {
                            anchors.fill: parent
                            source: lockBlurSource
                            radius: lockBlur.radius / 4
                            samples: Math.ceil(Config.options.lock.blur.radius / 4) * 2 + 1
                        }
                    }
                    // A light blur still shows detail the copy lacks, so the full-size
                    // picture fades in over it as the blur winds down and is all that
                    // shows once it reaches 0.
                    ShaderEffectSource {
                        anchors.fill: parent
                        sourceItem: lockBlur.liveSource
                        hideSource: false
                        opacity: Math.max(0, 1 - lockBlur.radius / 32)
                        visible: opacity > 0
                    }

                    Rectangle {
                        anchors.fill: parent
                        opacity: GlobalStates.screenLocked ? 1 : 0
                        color: CF.ColorUtils.transparentize(Appearance.colors.colLayer0, 0.7)
                        Behavior on opacity {
                            NumberAnimation {
                                duration: Appearance.animation.elementMoveFast.duration
                                easing.type: Appearance.animation.elementMoveFast.type
                                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                            }
                        }
                    }
                }
            }

            // This spans the screen rather than following wallpaper parallax.
            // Keep it below the movable cards, in screen coordinates.
            FadeLoader {
                shown: Config.options.background.widgets.visualizer.enable
                sourceComponent: VisualizerWidget {
                    screenWidth: bgRoot.screen.width
                    screenHeight: bgRoot.screen.height
                    scaledScreenWidth: bgRoot.screen.width
                    scaledScreenHeight: bgRoot.screen.height
                    wallpaperScale: 1
                    wallpaperItem: bgRoot.wallpaperIsVideo ? null : wallpaper
                }
            }

            WidgetCanvas {
                id: widgetCanvas
                width: parent.width
                height: parent.height
                readonly property real parallaxFactor: {
                    var f = Config.options.background.parallax.widgetsFactor;
                    return f / bgRoot.parallaxRation;

                }

                // Music
                property bool hasActiveMusic: GlobalStates.screenLocked && MprisController.activePlayer && MprisController.activePlayer.isPlaying
                property real musicOffset: hasActiveMusic ? -80 : 0

                readonly property real baseWallpaperOffsetX: (bgRoot.logicalScreenWidth - wallpaper.width) / 2
                readonly property real baseWallpaperOffsetY: (bgRoot.logicalScreenHeight - wallpaper.height) / 2
                readonly property real wallpaperTotalOffsetX: wallpaper.x - baseWallpaperOffsetX
                readonly property real wallpaperTotalOffsetY: wallpaper.y - baseWallpaperOffsetY
                readonly property bool locked: GlobalStates.screenLocked
                // How far through its pan the picture is, carried over at the distance a
                // picture the screen's shape pans. A very wide picture pans several times
                // further, and that isn't a reason for the widgets to move with it.
                readonly property real panShareX: bgRoot.parallaxTotalPixelsX > 0 ? wallpaperTotalOffsetX / bgRoot.parallaxTotalPixelsX : 0
                readonly property real panShareY: bgRoot.parallaxTotalPixelsY > 0 ? wallpaperTotalOffsetY / bgRoot.parallaxTotalPixelsY : 0
                x: panShareX * bgRoot.logicalScreenWidth * (bgRoot.parallaxRation - 1) * parallaxFactor * !locked
                y: panShareY * bgRoot.logicalScreenHeight * (bgRoot.parallaxRation - 1) * parallaxFactor * !locked
                onXChanged: wallpaper.backdropMoved()
                onYChanged: wallpaper.backdropMoved()

                transitions: Transition {
                    PropertyAnimation {
                        properties: "width,height"
                        duration: Appearance.animation.elementMove.duration
                        easing.type: Appearance.animation.elementMove.type
                        easing.bezierCurve: Appearance.animation.elementMove.bezierCurve
                    }
                    AnchorAnimation {
                        duration: Appearance.animation.elementMove.duration
                        easing.type: Appearance.animation.elementMove.type
                        easing.bezierCurve: Appearance.animation.elementMove.bezierCurve
                    }
                }

                FadeLoader {
                    shown: Config.options.background.widgets.customImage.enable
                    sourceComponent: CustomImage {
                        screenWidth: bgRoot.screen.width
                        screenHeight: bgRoot.screen.height
                        scaledScreenWidth: bgRoot.screen.width
                        scaledScreenHeight: bgRoot.screen.height
                        wallpaperScale: 1
                        wallpaperItem: bgRoot.wallpaperIsVideo ? null : wallpaper
                    }
                }

                // Before the other widgets, so the depth cutout above it goes over the clock alone.
                FadeLoader {
                    id: clockLoader
                    shown: Config.options.background.widgets.clock.enable
                    sourceComponent: ClockWidget {
                        screenWidth: bgRoot.screen.width
                        screenHeight: bgRoot.screen.height
                        scaledScreenWidth: bgRoot.screen.width
                        scaledScreenHeight: bgRoot.screen.height
                        wallpaperScale: 1
                        wallpaperItem: bgRoot.wallpaperIsVideo ? null : wallpaper
                        hasActiveMusic: widgetCanvas.hasActiveMusic
                    }
                }

                ClockDepthCutout {
                    x: wallpaper.x - widgetCanvas.x
                    y: wallpaper.y - widgetCanvas.y
                    width: wallpaper.width
                    height: wallpaper.height
                    sourceSize.width: wallpaper.sourceSize.width
                    sourceSize.height: wallpaper.sourceSize.height
                    picture: CF.FileUtils.trimFileProtocol(wallpaper.source.toString())
                    allowed: !bgRoot.wallpaperSwapPending && !swapAnimation.running && !GlobalStates.screenLocked
                    wanted: Config.options.background.widgets.clock.depthEffect
                        && Config.options.background.widgets.clock.enable
                        && !Config.options.background.widgets.clock.showOnlyWhenLocked
                        && !bgRoot.wallpaperIsVideo
                    // Measured against the centered picture, so parallax doesn't move it.
                    region: {
                        const clock = clockLoader.item;
                        if (!clock || wallpaper.width <= 0 || wallpaper.height <= 0)
                            return Qt.rect(0, 0, 0, 0);
                        return Qt.rect((clock.x - widgetCanvas.baseWallpaperOffsetX) / wallpaper.width,
                            (clock.y - widgetCanvas.baseWallpaperOffsetY) / wallpaper.height,
                            clock.width / wallpaper.width, clock.height / wallpaper.height);
                    }
                }

                FadeLoader {
                    shown: Config.options.background.widgets.calendar.enable
                    sourceComponent: CalendarWidget {
                        screenWidth: bgRoot.screen.width
                        screenHeight: bgRoot.screen.height
                        scaledScreenWidth: bgRoot.screen.width
                        scaledScreenHeight: bgRoot.screen.height
                        wallpaperScale: 1
                        wallpaperItem: bgRoot.wallpaperIsVideo ? null : wallpaper
                    }
                }

                FadeLoader {
                    shown: Config.options.background.widgets.weather.enable
                    sourceComponent: WeatherWidget {
                        screenWidth: bgRoot.screen.width
                        screenHeight: bgRoot.screen.height
                        scaledScreenWidth: bgRoot.screen.width
                        scaledScreenHeight: bgRoot.screen.height
                        wallpaperScale: 1
                        wallpaperItem: bgRoot.wallpaperIsVideo ? null : wallpaper
                    }
                }

                FadeLoader {
                    shown: Config.options.background.widgets.notes.enable
                    sourceComponent: NotesWidget {
                        screenWidth: bgRoot.screen.width
                        screenHeight: bgRoot.screen.height
                        scaledScreenWidth: bgRoot.screen.width
                        scaledScreenHeight: bgRoot.screen.height
                        wallpaperScale: 1
                        wallpaperItem: bgRoot.wallpaperIsVideo ? null : wallpaper
                    }
                }

                FadeLoader {
                    shown: Config.options.background.widgets.media.enable
                    sourceComponent: MediaWidget {
                        screenWidth: bgRoot.screen.width
                        screenHeight: bgRoot.screen.height
                        scaledScreenWidth: bgRoot.screen.width
                        scaledScreenHeight: bgRoot.screen.height
                        wallpaperScale: 1
                        wallpaperItem: bgRoot.wallpaperIsVideo ? null : wallpaper
                    }
                }

                FadeLoader {
                    shown: Config.options.background.widgets.resources.enable
                    sourceComponent: ResourcesWidget {
                        screenWidth: bgRoot.screen.width
                        screenHeight: bgRoot.screen.height
                        scaledScreenWidth: bgRoot.screen.width
                        scaledScreenHeight: bgRoot.screen.height
                        wallpaperScale: 1
                        wallpaperItem: bgRoot.wallpaperIsVideo ? null : wallpaper
                    }
                }

                FadeLoader {
                    shown: Config.options.background.widgets.worldClock.enable
                    sourceComponent: WorldClockWidget {
                        screenWidth: bgRoot.screen.width
                        screenHeight: bgRoot.screen.height
                        scaledScreenWidth: bgRoot.screen.width
                        scaledScreenHeight: bgRoot.screen.height
                        wallpaperScale: 1
                        wallpaperItem: bgRoot.wallpaperIsVideo ? null : wallpaper
                    }
                }

                FadeLoader {
                    shown: Config.options.background.widgets.todo.enable
                    sourceComponent: TodoWidget {
                        screenWidth: bgRoot.screen.width
                        screenHeight: bgRoot.screen.height
                        scaledScreenWidth: bgRoot.screen.width
                        scaledScreenHeight: bgRoot.screen.height
                        wallpaperScale: 1
                        wallpaperItem: bgRoot.wallpaperIsVideo ? null : wallpaper
                    }
                }

                FadeLoader {
                    shown: Config.options.background.widgets.timers.enable
                    sourceComponent: TimerWidget {
                        screenWidth: bgRoot.screen.width
                        screenHeight: bgRoot.screen.height
                        scaledScreenWidth: bgRoot.screen.width
                        scaledScreenHeight: bgRoot.screen.height
                        wallpaperScale: 1
                        wallpaperItem: bgRoot.wallpaperIsVideo ? null : wallpaper
                    }
                }
            }
        }
    }
}
