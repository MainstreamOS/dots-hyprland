pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

/**
 * Automatically reloads generated material colors.
 * It is necessary to run reapplyTheme() on startup because Singletons are lazily loaded.
 */
Singleton {
    id: root
    property string filePath: Directories.generatedMaterialThemePath
    // True once the initial colors.json read has settled (loaded or failed),
    // so windows can activate their initial page once with real theme colors.
    property bool ready: false

    function reapplyTheme() {
        themeFileView.reload()
    }

    function applyColors(fileContent) {
        const json = JSON.parse(fileContent)
        // Every color here lands on its own, and what is judged from the
        // palette as a whole would otherwise be worked out again after each.
        // It is held from the first color that changes, since holding it
        // costs a full pass of its own, and the same palette read again
        // changes nothing. It is let go before the revision moves, since what
        // rebuilds on that reads the finished palette.
        let changed = false
        try {
            for (const key in json) {
                if (json.hasOwnProperty(key)) {
                    // Convert snake_case to CamelCase
                    const camelCaseKey = key.replace(/_([a-z])/g, (g) => g[1].toUpperCase())
                    const m3Key = `m3${camelCaseKey}`
                    if (String(Appearance.m3colors[m3Key]) !== String(json[key]).toLowerCase()) {
                        Appearance.paletteSettling = true
                        changed = true
                    }
                    Appearance.m3colors[m3Key] = json[key]
                }
            }

            Appearance.m3colors.darkmode = (Appearance.m3colors.m3background.hslLightness < 0.5)
        } finally {
            Appearance.paletteSettling = false
        }
        // What follows the revision rebuilds whole pages (Settings recreates
        // the one on screen), so a write that left every colour as it was,
        // such as re-applying the theme already on, doesn't move it.
        if (changed)
            Appearance.themeRevision += 1
    }

    function resetFilePathNextTime() {
        resetFilePathNextWallpaperChange.enabled = true
    }

    // Colours are regenerated partway through a theme apply, while the rest of
    // the desktop is still being rewritten. Painting them the moment they land
    // shows an intermediate state that is replaced again a moment later, so
    // hold them back and repaint with everything else once the run reports
    // itself finished.
    property bool colorsHeld: false

    function applyColorsWhenSettled(fileContent) {
        if (Config.themeApplyInProgress) {
            root.colorsHeld = true
            return
        }
        root.applyColors(fileContent)
    }

    Connections {
        target: Config
        function onThemeApplyInProgressChanged() {
            if (Config.themeApplyInProgress || !root.colorsHeld) return
            root.colorsHeld = false
            root.applyColors(themeFileView.text())
        }
    }

    Connections {
        id: resetFilePathNextWallpaperChange
        enabled: false
        target: Config.options.background
        function onWallpaperPathChanged() {
            root.filePath = ""
            root.filePath = Directories.generatedMaterialThemePath
            resetFilePathNextWallpaperChange.enabled = false
        }
    }

    Timer {
        id: delayedFileRead
        interval: Config.options?.hacks?.arbitraryRaceConditionDelay ?? 100
        repeat: false
        running: false
        onTriggered: {
            root.applyColorsWhenSettled(themeFileView.text())
        }
    }

	FileView { 
        id: themeFileView
        path: Qt.resolvedUrl(root.filePath)
        watchChanges: true
        onFileChanged: {
            this.reload()
            delayedFileRead.start()
        }
        onLoadedChanged: {
            if (!themeFileView.loaded) return
            try {
                const fileContent = themeFileView.text()
                root.applyColorsWhenSettled(fileContent)
            } finally {
                root.ready = true
            }
        }
        onLoadFailed: {
            root.ready = true
            root.resetFilePathNextTime()
        }
    }

    // Re-entrancy guard: upstream's execDetached double-fires on rapid
    // presses and races applycolor.sh. Drop presses while a run is in
    // flight; refresh the theme on exit. Matches QuickConfig.qml's path.
    Process {
        id: toggleLightDarkProc
        onExited: root.reapplyTheme()
    }

    function toggleLightDark() {
        // A theme apply owns config.json until it finishes, and the toggle's
        // own rewrite of it would put the previous theme's file back.
        if (toggleLightDarkProc.running || Config.themeApplyInProgress) return;
        const currentlyDark = Appearance.m3colors.darkmode;
        toggleLightDarkProc.command = [
            Directories.wallpaperSwitchScriptPath,
            "--mode", currentlyDark ? "light" : "dark",
            "--noswitch",
        ];
        toggleLightDarkProc.running = true;
    }

    GlobalShortcut {
        name: "toggleLightDark"
        description: "Toggles between dark theme and light theme"

        onPressed: {
            root.toggleLightDark();
        }
    }

    IpcHandler {
        target: "theme"

        // Fork-side: reapply theme on demand (used by external triggers
        // that need to refresh after a colors regen).
        function reload(): void {
            root.reapplyTheme()
        }

        // Upstream addition: hooked up to CTRL+SUPER+SHIFT+D via the
        // GlobalShortcut above. Also callable over IPC for symmetry.
        function toggleLightDark(): void {
            root.toggleLightDark();
        }
    }
}
