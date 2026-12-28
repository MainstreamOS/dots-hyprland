import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets

ContentPage {
    id: page
    forceWidth: true
    baseWidth: Math.max(0, Math.min(600 * Appearance.font.roomGrowth, width - 40))

    // Read here rather than from ReleaseUpdates, which would also check for releases from this process.
    property string version: ""
    FileView {
        // An account that hasn't updated yet has the release it was made from, or else the image's.
        readonly property var paths: [Directories.appliedTagPath, Directories.accountTagPath, "/etc/mainstream-dotfiles-tag"]
        property int at: 0
        function next() { if (at < paths.length - 1) at++; }
        path: paths[at]
        printErrors: false
        // Later, since a FileView drops a new path given while it reports the old one.
        onLoaded: {
            page.version = text().trim();
            if (page.version === "") Qt.callLater(next);
        }
        onLoadFailed: Qt.callLater(next)
    }

    // Avatar cropped to a circle at a fixed size so every card in the
    // credits grid renders uniformly regardless of source image shape.
    component CircleAvatar: ClippingRectangle {
        id: avatar
        property real size: 80
        property url source: ""
        Layout.alignment: Qt.AlignHCenter
        Layout.preferredWidth: size
        Layout.preferredHeight: size
        radius: size / 2
        color: "transparent"

        Image {
            anchors.fill: parent
            source: avatar.source
            asynchronous: true
            sourceSize.width: avatar.size
            sourceSize.height: avatar.size
            fillMode: Image.PreserveAspectCrop
            smooth: true
            mipmap: true
        }
    }

    component ForkCard: Item {
        id: forkCard
        property string image
        property string name
        property string subtitle
        property string link
        property string donateLink: ""
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.preferredWidth: 1
        Layout.alignment: Qt.AlignTop
        Layout.preferredHeight: forkCardColumn.implicitHeight
        ColumnLayout {
            id: forkCardColumn
            width: forkCard.width
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 8
            CircleAvatar {
                source: forkCard.image
            }
            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: forkCard.name
                font.pixelSize: Appearance.font.pixelSize.title
            }
            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: forkCard.subtitle
                font.pixelSize: Appearance.font.pixelSize.normal
            }
            GridLayout {
                Layout.alignment: Qt.AlignHCenter
                Layout.maximumWidth: forkCard.width
                columns: donateButtonLoader.active && donateButtonLoader.item
                    && projectButton.implicitWidth + donateButtonLoader.item.implicitWidth + columnSpacing > forkCard.width ? 1 : 2
                columnSpacing: 8
                rowSpacing: 8
                RippleButtonWithIcon {
                    id: projectButton
                    Layout.maximumWidth: forkCard.width
                    Layout.alignment: Qt.AlignHCenter
                    materialIcon: "code"
                    mainText: Translation.tr("Original Project")
                    onClicked: Qt.openUrlExternally(forkCard.link)
                }
                Loader {
                    id: donateButtonLoader
                    active: forkCard.donateLink !== ""
                    visible: active
                    Layout.maximumWidth: forkCard.width
                    Layout.alignment: Qt.AlignHCenter
                    sourceComponent: RippleButtonWithIcon {
                        Layout.maximumWidth: forkCard.width
                        Layout.alignment: Qt.AlignHCenter
                        materialIcon: "favorite"
                        mainText: Translation.tr("Donate")
                        onClicked: Qt.openUrlExternally(forkCard.donateLink)
                    }
                }
            }
        }
    }

    component BuiltWithCard: Item {
        id: builtWithCard
        property string image
        property string name
        property string link
        Layout.fillWidth: true
        Layout.preferredHeight: builtWithColumn.implicitHeight
        ColumnLayout {
            id: builtWithColumn
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 6
            CircleAvatar {
                size: 48
                source: builtWithCard.image
            }
            StyledText {
                Layout.alignment: Qt.AlignHCenter
                horizontalAlignment: Text.AlignHCenter
                text: builtWithCard.name
                font.pixelSize: Appearance.font.pixelSize.normal
            }
        }
        MouseArea {
            anchors.fill: builtWithColumn
            cursorShape: Qt.PointingHandCursor
            onClicked: Qt.openUrlExternally(builtWithCard.link)
        }
    }

    ContentSection {
        icon: "box"
        title: Translation.tr("Distro")

        // Mainstream branding is inlined here rather than overlaying
        // /etc/os-release so the About panel renders the same info on any
        // distro without an installer step. SystemInfo stays generic so
        // anything else keyed off os-release (package managers, tools that
        // read ID/ID_LIKE) keeps working.
        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: 20
            Layout.topMargin: 10
            Layout.bottomMargin: 10
            IconImage {
                implicitSize: 80
                source: Quickshell.iconPath("mainstream-logo")
            }
            ColumnLayout {
                Layout.alignment: Qt.AlignVCenter
                RowLayout {
                    spacing: 8
                    StyledText {
                        // Two literal backslashes are part of the brand name.
                        text: "Mainstream OS\\\\"
                        font.pixelSize: Appearance.font.pixelSize.title
                    }
                    StyledText {
                        // Empty until the release marker has been read, and on
                        // an install that has no marker at all.
                        visible: page.version.length > 0
                        text: page.version
                        font.pixelSize: Appearance.font.pixelSize.normal
                        color: Appearance.colors.colSubtext
                        Layout.alignment: Qt.AlignBaseline
                    }
                }
                StyledText {
                    font.pixelSize: Appearance.font.pixelSize.normal
                    text: "https://mainstreamos.org/"
                    textFormat: Text.MarkdownText
                    onLinkActivated: (link) => {
                        Qt.openUrlExternally(link)
                    }
                    PointingHandLinkHover {}
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 5

            RippleButtonWithIcon {
                materialIcon: "auto_stories"
                mainText: Translation.tr("Documentation")
                onClicked: Qt.openUrlExternally("https://mainstreamos.org/docs#desktop")
            }
            RippleButtonWithIcon {
                materialIcon: "adjust"
                materialIconFill: false
                mainText: Translation.tr("Issues")
                onClicked: Qt.openUrlExternally("https://github.com/MainstreamOS/dots-hyprland/issues")
            }
            RippleButtonWithIcon {
                materialIcon: "forum"
                mainText: Translation.tr("Discord")
                onClicked: Qt.openUrlExternally("https://discord.gg/WJ3AUK5Aqd")
            }
            RippleButtonWithIcon {
                materialIcon: "policy"
                materialIconFill: false
                mainText: Translation.tr("Privacy Policy")
                onClicked: Qt.openUrlExternally("https://mainstreamos.org/privacy")
            }
            RippleButtonWithIcon {
                materialIcon: "favorite"
                mainText: Translation.tr("Donate")
                onClicked: Qt.openUrlExternally("https://github.com/sponsors/MainstreamOS")
            }
        }

    }
    ContentSection {
        Layout.topMargin: 40
        icon: "fork_right"
        title: Translation.tr("Forked Projects")

        GridLayout {
            Layout.fillWidth: true
            columns: Math.max(1, Math.min(3, Math.floor((width + columnSpacing) / (180 + columnSpacing))))
            columnSpacing: 30
            rowSpacing: 30
            Layout.topMargin: 10
            Layout.bottomMargin: 10

            ForkCard {
                image: `${Directories.home}/.local/share/icons/illogical-impulse.svg`
                name: Translation.tr("illogical-impulse")
                subtitle: Translation.tr("end-4 - Desktop shell")
                link: "https://github.com/end-4/dots-hyprland"
                donateLink: "https://github.com/sponsors/end-4"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-pctrade.png`
                name: "end4-pC"
                subtitle: Translation.tr("pctrade - Widgets, Media tab")
                link: "https://github.com/pctrade/end4-pC"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-georgeglarson.jpg`
                name: "Rust Connect"
                subtitle: Translation.tr("George Larson - Phone integration")
                link: "https://github.com/georgeglarson/rust-connect"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-yayuuu.png`
                name: Translation.tr("Scroll Overview")
                subtitle: Translation.tr("yayuuu - Hyprland plugin")
                link: "https://github.com/yayuuu/hyprland-scroll-overview"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-outfoxxed.png`
                name: "Quickshell"
                subtitle: Translation.tr("outfoxxed - Shell framework")
                link: "https://git.outfoxxed.me/quickshell/quickshell"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-calamares.png`
                name: "Calamares"
                subtitle: Translation.tr("Calamares Team - Installer")
                link: "https://calamares.io"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-ful1e5.png`
                name: "Bibata Cursor"
                subtitle: Translation.tr("ful1e5 - Cursor theme")
                link: "https://github.com/ful1e5/Bibata_Cursor"
                donateLink: "https://github.com/sponsors/ful1e5"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/xcaptain09.png`
                name: "Pixie"
                subtitle: Translation.tr("xCaptaiN09 - SDDM theme")
                link: "https://github.com/xCaptaiN09/pixie-sddm"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-diolinux.png`
                name: "PhotoGIMP"
                subtitle: Translation.tr("Diolinux - Photoshop-style GIMP setup")
                link: "https://github.com/Diolinux/PhotoGIMP"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-bluemancz.png`
                name: "hyprmod"
                subtitle: Translation.tr("BlueManCZ - Keybinds Settings")
                link: "https://github.com/BlueManCZ/hyprmod"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-gloriouseggroll.png`
                name: "GE-Proton"
                subtitle: Translation.tr("GloriousEggroll - Base of Proton Mainstream")
                link: "https://github.com/GloriousEggroll/proton-ge-custom"
                donateLink: "https://www.patreon.com/gloriouseggroll"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-firelzrd.png`
                name: "BORE"
                subtitle: Translation.tr("Masahito Suzuki - CPU scheduler")
                link: "https://github.com/firelzrd/bore-scheduler"
                donateLink: "https://ko-fi.com/firelzrd"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-cachyos.png`
                name: "CachyOS"
                subtitle: Translation.tr("Kernel and Proton patches")
                link: "https://cachyos.org"
                donateLink: "https://www.patreon.com/CachyOS"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-t2linux.png`
                name: "t2linux"
                subtitle: Translation.tr("Patches for T2 Macs")
                link: "https://github.com/t2linux/linux-t2-patches"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-omarchy.png`
                name: "Omarchy"
                subtitle: Translation.tr("Hardware fixes")
                link: "https://github.com/omacom/omarchy-pkgs"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-asahilinux.png`
                name: "Asahi Linux"
                subtitle: Translation.tr("Apple hardware drivers")
                link: "https://github.com/AsahiLinux/linux"
                donateLink: "https://github.com/sponsors/AsahiLinux"
            }
            ForkCard {
                image: `${Directories.home}/.local/share/icons/about-archlinux.png`
                name: "Arch Linux"
                subtitle: Translation.tr("Base distribution")
                link: "https://archlinux.org"
                donateLink: "https://github.com/sponsors/archlinux"
            }
        }
    }

    ContentSection {
        Layout.topMargin: 40
        icon: "construction"
        title: Translation.tr("Built With")

        GridLayout {
            Layout.fillWidth: true
            columns: Math.max(1, Math.min(4, Math.floor((width + columnSpacing) / (110 + columnSpacing))))
            columnSpacing: 20
            rowSpacing: 20
            Layout.topMargin: 10
            Layout.bottomMargin: 10

            BuiltWithCard {
                image: `${Directories.home}/.local/share/icons/about-hyprwm.png`
                name: "Hyprland"
                link: "https://hypr.land"
            }
            BuiltWithCard {
                image: `${Directories.home}/.local/share/icons/about-valve.png`
                name: "gamescope"
                link: "https://github.com/ValveSoftware/gamescope"
            }
            BuiltWithCard {
                image: `${Directories.home}/.local/share/icons/about-kde.png`
                name: "KDE Connect"
                link: "https://kdeconnect.kde.org"
            }
            BuiltWithCard {
                image: `${Directories.home}/.local/share/icons/about-iniox.png`
                name: "Matugen"
                link: "https://github.com/InioX/matugen"
            }
            BuiltWithCard {
                image: `${Directories.home}/.local/share/icons/about-papirus.png`
                name: "Papirus"
                link: "https://github.com/PapirusDevelopmentTeam/papirus-icon-theme"
            }
            BuiltWithCard {
                image: `${Directories.home}/.local/share/icons/about-limine.png`
                name: "Limine"
                link: "https://github.com/Limine-Bootloader/Limine"
            }
            BuiltWithCard {
                image: `${Directories.home}/.local/share/icons/about-zesko.png`
                name: Translation.tr("Limine tools")
                link: "https://gitlab.com/Zesko/limine-entry-tool"
            }
            BuiltWithCard {
                image: `${Directories.home}/.local/share/icons/about-opensuse.png`
                name: "Snapper"
                link: "https://github.com/openSUSE/snapper"
            }
        }
    }
}
