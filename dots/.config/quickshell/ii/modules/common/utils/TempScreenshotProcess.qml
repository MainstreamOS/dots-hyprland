import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.modules.common.functions
import qs.services.core

Process {
    id: screenshotProc
    running: true
    property string screenshotDir: Directories.screenshotTemp
    required property ShellScreen screen
    property string screenshotPath: `${screenshotDir}/image-${screen?.name ?? ""}`
    command: ["bash", "-c", `mkdir -p '${StringUtils.shellSingleQuoteEscape(screenshotDir)}' && grim -o '${StringUtils.shellSingleQuoteEscape(screen?.name ?? "")}' '${StringUtils.shellSingleQuoteEscape(screenshotPath)}'`]

    function notifyFailed(): void {
        Quickshell.execDetached(["notify-send", "-a", "Shell", Translation.tr("Couldn't take a screenshot"),
            Translation.tr("Try again. If it keeps happening, restart your PC.")]);
    }
}
