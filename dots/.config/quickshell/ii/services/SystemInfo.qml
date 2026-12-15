pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

/**
 * Provides some system info: distro, username.
 */
Singleton {
    id: root
    property string distroName: "Unknown"
    property string distroId: "unknown"
    property string distroIcon: "linux-symbolic"
    property string username: Quickshell.env("USER") || "user"
    property string homeUrl: ""
    property string documentationUrl: ""
    property string supportUrl: ""
    property string bugReportUrl: ""
    property string privacyPolicyUrl: ""
    property string logo: ""
    property string desktopEnvironment: (Quickshell.env("XDG_CURRENT_DESKTOP") || "").trim()
    property string windowingSystem: (Quickshell.env("WAYLAND_DISPLAY") || "").trim().length > 0 ? "Wayland" : "X11"

    function parseOsRelease() {
        const textOsRelease = fileOsRelease.text()

        // Extract the friendly name (PRETTY_NAME field, fallback to NAME)
        const prettyNameMatch = textOsRelease.match(/^PRETTY_NAME="(.+?)"/m)
        const nameMatch = textOsRelease.match(/^NAME="(.+?)"/m)
        distroName = prettyNameMatch ? prettyNameMatch[1] : (nameMatch ? nameMatch[1].replace(/Linux/i, "").trim() : "Unknown")

        // Extract the ID
        const idMatch = textOsRelease.match(/^ID="?(.+?)"?$/m)
        distroId = idMatch ? idMatch[1] : "unknown"

        // Extract additional URLs and logo
        const homeUrlMatch = textOsRelease.match(/^HOME_URL="(.+?)"/m)
        homeUrl = homeUrlMatch ? homeUrlMatch[1] : ""
        const documentationUrlMatch = textOsRelease.match(/^DOCUMENTATION_URL="(.+?)"/m)
        documentationUrl = documentationUrlMatch ? documentationUrlMatch[1] : ""
        const supportUrlMatch = textOsRelease.match(/^SUPPORT_URL="(.+?)"/m)
        supportUrl = supportUrlMatch ? supportUrlMatch[1] : ""
        const bugReportUrlMatch = textOsRelease.match(/^BUG_REPORT_URL="(.+?)"/m)
        bugReportUrl = bugReportUrlMatch ? bugReportUrlMatch[1] : ""
        const privacyPolicyUrlMatch = textOsRelease.match(/^PRIVACY_POLICY_URL="(.+?)"/m)
        privacyPolicyUrl = privacyPolicyUrlMatch ? privacyPolicyUrlMatch[1] : ""
        const logoFieldMatch = textOsRelease.match(/^LOGO="?(.+?)"?$/m)
        logo = logoFieldMatch ? logoFieldMatch[1] : ""

        // Update the distroIcon property based on distroId
        switch (distroId) {
            case "artix":
            case "arch": distroIcon = "arch-symbolic"; break;
            case "endeavouros": distroIcon = "endeavouros-symbolic"; break;
            case "cachyos": distroIcon = "cachyos-symbolic"; break;
            case "nixos": distroIcon = "nixos-symbolic"; break;
            case "fedora": distroIcon = "fedora-symbolic"; break;
            case "linuxmint":
            case "ubuntu":
            case "zorin":
            case "popos": distroIcon = "ubuntu-symbolic"; break;
            case "debian":
            case "raspbian":
            case "kali": distroIcon = "debian-symbolic"; break;
            case "funtoo":
            case "gentoo": distroIcon = "gentoo-symbolic"; break;
            default: distroIcon = "linux-symbolic"; break;
        }
        if (textOsRelease.toLowerCase().includes("nyarch")) {
            distroIcon = "nyarch-symbolic"
        }

        if (logo.trim().length === 0) {
            logo = distroIcon
        }
    }

    // Only fall back to `whoami` if USER is unset in the environment.
    Process {
        id: getUsername
        running: !Quickshell.env("USER")
        command: ["whoami"]
        stdout: SplitParser {
            onRead: data => {
                if (data.trim().length > 0)
                    root.username = data.trim()
            }
        }
    }

    FileView {
        id: fileOsRelease
        path: "/etc/os-release"
        preload: true
        onLoaded: root.parseOsRelease()
    }
}
