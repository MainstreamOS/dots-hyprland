pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common.functions
import QtCore
import QtQuick
import Quickshell

Singleton {
    // XDG Dirs, with "file://"
    readonly property string home: StandardPaths.standardLocations(StandardPaths.HomeLocation)[0]
    readonly property string config: StandardPaths.standardLocations(StandardPaths.ConfigLocation)[0]
    readonly property string state: StandardPaths.standardLocations(StandardPaths.StateLocation)[0]
    readonly property string cache: StandardPaths.standardLocations(StandardPaths.CacheLocation)[0]
    readonly property string genericCache: StandardPaths.standardLocations(StandardPaths.GenericCacheLocation)[0]
    readonly property string documents: StandardPaths.standardLocations(StandardPaths.DocumentsLocation)[0]
    readonly property string downloads: StandardPaths.standardLocations(StandardPaths.DownloadLocation)[0]
    readonly property string pictures: StandardPaths.standardLocations(StandardPaths.PicturesLocation)[0]
    readonly property string music: StandardPaths.standardLocations(StandardPaths.MusicLocation)[0]
    readonly property string videos: StandardPaths.standardLocations(StandardPaths.MoviesLocation)[0]

    // Other dirs used by the shell, without "file://"
    property string assetsPath: Quickshell.shellPath("assets")
    property string scriptPath: Quickshell.shellPath("scripts")
    // Private to each account and emptied at logout. A folder in /tmp belongs to whoever logged in first.
    readonly property string runtimeDir: `${Quickshell.env("XDG_RUNTIME_DIR") || FileUtils.trimFileProtocol(Directories.cache)}/quickshell`
    property string favicons: FileUtils.trimFileProtocol(`${Directories.cache}/media/favicons`)
    property string coverArt: FileUtils.trimFileProtocol(`${Directories.cache}/media/coverart`)
    property string tempImages: `${Directories.runtimeDir}/media/images`
    property string booruPreviews: FileUtils.trimFileProtocol(`${Directories.cache}/media/boorus`)
    property string booruDownloads: FileUtils.trimFileProtocol(Directories.pictures  + "/homework")
    property string booruDownloadsNsfw: FileUtils.trimFileProtocol(Directories.pictures + "/homework/🌶️")
    property string latexOutput: FileUtils.trimFileProtocol(`${Directories.cache}/media/latex`)
    property string shellConfig: FileUtils.trimFileProtocol(`${Directories.config}/illogical-impulse`)
    property string shellConfigName: "config.json"
    property string shellConfigPath: `${Directories.shellConfig}/${Directories.shellConfigName}`
	property string todoPath: FileUtils.trimFileProtocol(`${Directories.state}/user/todo.json`)
	property string emojiFrequencyPath: FileUtils.trimFileProtocol(`${Directories.state}/user/emoji-frequency.json`)
	property string notesPath: FileUtils.trimFileProtocol(`${Directories.state}/user/notes.txt`)
	property string desktopNotesPath: FileUtils.trimFileProtocol(`${Directories.state}/user/desktop-notes.json`)
	property string phoneSentPath: FileUtils.trimFileProtocol(`${Directories.state}/user/phone-sent.json`)
	property string islandPhoneHistoryPath: FileUtils.trimFileProtocol(`${Directories.state}/user/island-phone-history.json`)
	property string phoneGifs: FileUtils.trimFileProtocol(`${Directories.cache}/phone/gifs`)
	property string conflictCachePath: FileUtils.trimFileProtocol(`${Directories.cache}/conflict-killer`)
    property string notificationsPath: FileUtils.trimFileProtocol(`${Directories.cache}/notifications/notifications.json`)
    // updatems keeps its clone here and owns the applied-tag file, so this
    // follows its rule rather than the Qt cache location — see sdata/update/updatems.
    property string dotfilesClone: FileUtils.trimFileProtocol(
        Quickshell.env("MAINSTREAM_DOTFILES_DIR") || `${Directories.genericCache}/dots-hyprland`)
    property string appliedTagPath: `${Directories.dotfilesClone}/.updatems-applied-tag`
    // For an account that hasn't updated yet: the release it was made from, noted by provision-user.sh.
    property string accountTagPath: Quickshell.env("HOME") + "/.local/state/mainstream/dotfiles-tag"
    // Not in the clone beside the tag: updatems stashes untracked files and
    // resets that tree on every run, and re-clones it outright when it has to,
    // so a record of what has already been announced would not survive an
    // update — which is exactly when it matters.
    property string releaseManifestPath: FileUtils.trimFileProtocol(`${Directories.cache}/updates/release-manifest.json`)
    property string releaseNotifyStatePath: FileUtils.trimFileProtocol(`${Directories.state}/user/release-notify-state.json`)
    property string storageReminderStatePath: FileUtils.trimFileProtocol(`${Directories.state}/user/storage-reminder.json`)
    property string pluginNoticesStatePath: FileUtils.trimFileProtocol(`${Directories.state}/user/plugin-notices.json`)
    // Where the detached update writes its log, exit code and pid; read by the Update page and by Settings on close.
    property string updateStateDir: Quickshell.env("HOME") + "/.local/state/mainstream"
    // Automatic updates: the shell's own record, what the last automatic run left for it, and its open notice.
    property string autoUpdateStatePath: `${Directories.updateStateDir}/auto-update.json`
    property string autoUpdateResultPath: `${Directories.updateStateDir}/auto-update.result`
    property string autoUpdateNoticePath: `${Directories.updateStateDir}/auto-update.notice`
    // Installed by mainstream-system: what starts an automatic update, and where each account that turned them on is marked.
    property string autoUpdateEntry: "/usr/lib/mainstream/auto-update"
    property string autoUpdateMarkerDir: "/var/lib/mainstream/auto-update"
    property string generatedMaterialThemePath: FileUtils.trimFileProtocol(`${Directories.state}/user/generated/colors.json`)
    property string generatedWallpaperCategoryPath: FileUtils.trimFileProtocol(`${Directories.state}/user/generated/wallpaper/category.txt`)
    property string cliphistDecode: `${Directories.runtimeDir}/media/cliphist`
    property string screenshotTemp: `${Directories.runtimeDir}/media/screenshot`
    property string wallpaperSwitchScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/colors/switchwall.sh`)
    property string defaultAiPrompts: Quickshell.shellPath("defaults/ai/prompts")
    property string userAiPrompts: FileUtils.trimFileProtocol(`${Directories.shellConfig}/ai/prompts`)
    property string userActions: FileUtils.trimFileProtocol(`${Directories.shellConfig}/actions`)
    property string appFoldersPath: FileUtils.trimFileProtocol(`${Directories.state}/user/app-folders.json`)
    property string aiChats: FileUtils.trimFileProtocol(`${Directories.state}/user/ai/chats`)
    property string aiTranslationScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/ai/gemini-translate.sh`)
    property string aiGeminiUsageScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/ai/gemini-usage.py`)
    property string recordScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/videos/record.sh`)
    property string lensSearchScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/images/lens-search.sh`)
    property string userAvatarPathAccountsService: FileUtils.trimFileProtocol(`/var/lib/AccountsService/icons/${Quickshell.env("USER") || "user"}`)
    property string userAvatarPathRicersAndWeirdSystems: FileUtils.trimFileProtocol(`${Directories.home}/.face`)
    property string userAvatarPathRicersAndWeirdSystems2: FileUtils.trimFileProtocol(`${Directories.home}/.face.icon`)

    // Whatever writes into the folders below reads their paths from here
    // first, so nothing this shell writes there can be older than this.
    readonly property real startTime: Date.now()

    // Only the main shell sets this. Settings, the Welcome app and Uninstall
    // Apps load this too, as processes of their own, and clearing from those
    // would empty the folders under the shell that is showing what is in them.
    // Creating the shell's cache/state directories is gated here too so
    // auxiliary windows don't fork `mkdir -p` on every startup.
    property bool _clearCachesEnabled: false
    on_ClearCachesEnabledChanged: {
        if (!_clearCachesEnabled) return
        Quickshell.execDetached([
            "mkdir", "-p",
            `${shellConfig}`, `${favicons}`, `${coverArt}`, `${booruPreviews}`,
            `${latexOutput}`, `${cliphistDecode}`, `${aiChats}`, `${userActions}`
        ])
        // Media already playing at startup gets its art fetched straight
        // away, alongside this rather than after it, so only what an earlier
        // run left behind is taken and a fresh download never is. Each folder
        // goes on its own: one that cannot be made must not keep the rest full.
        // Once per login: a reload of the shell keeps what these hold, so art
        // fetched before shows at once rather than being fetched again. The
        // runtime folder empties at logout, which starts the next login clean.
        Quickshell.execDetached(["bash", "-c",
            'm="${XDG_RUNTIME_DIR:+$XDG_RUNTIME_DIR/quickshell-ii-caches-cleared}"; [ -n "$m" ] && [ -e "$m" ] && exit 0; before="$1"; shift; for d in "$@"; do mkdir -p -- "$d" && find "$d" -mindepth 1 -maxdepth 1 ! -newermt "@$before" -exec rm -rf -- {} +; done; [ -n "$m" ] && : > "$m"',
            "clear-caches", String(Math.floor(startTime / 1000)),
            coverArt, booruPreviews, latexOutput, cliphistDecode, tempImages])
    }
}
