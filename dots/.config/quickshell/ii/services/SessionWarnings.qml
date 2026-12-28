pragma Singleton

import qs.modules.common
import qs.modules.common.functions
import qs.services
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property bool packageManagerRunning: false
    property bool downloadRunning: false
    // An update started from Settings or on its own; AutoUpdate watches both.
    readonly property bool updateRunning: AutoUpdate.running
    // Packages are being installed, and the PC can't shut down or restart until they are in.
    property bool updateInstalling: false
    readonly property bool bootBroken: AutoUpdate.bootBroken

    function refresh() {
        AutoUpdate.tick();
        packageManagerRunning = false;
        downloadRunning = false;
        updateInstalling = false;
        detectPackageManagerProc.running = false;
        detectPackageManagerProc.running = true;
        detectDownloadProc.running = false;
        detectDownloadProc.running = true;
        detectInstallProc.running = false;
        detectInstallProc.running = true;
    }

    Process {
        id: detectPackageManagerProc
        command: ["bash", "-c", "pidof yay paru dnf zypper apt apx xbps snap apk yum epsi pikman || ls /var/lib/pacman/db.lck"]
        onExited: (exitCode, exitStatus) => {
            root.packageManagerRunning = (exitCode === 0);
        }
    }

    Process {
        id: detectDownloadProc
        command: ["bash", "-c", "pidof curl wget aria2c yt-dlp || ls ~/Downloads | grep -E '\.crdownload$|\.part$'"]
        onExited: (exitCode, exitStatus) => {
            root.downloadRunning = (exitCode === 0);
        }
    }

    Process {
        id: detectInstallProc
        command: ["bash", "-c", '[ "$(bash "$0" shutdown others)" = "Mainstream OS" ]', Quickshell.shellPath("scripts/session/blocked-by.sh")]
        onExited: (exitCode, exitStatus) => {
            root.updateInstalling = (exitCode === 0);
        }
    }
}
