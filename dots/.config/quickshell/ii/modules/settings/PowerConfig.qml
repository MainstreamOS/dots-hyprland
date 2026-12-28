import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import "hardware_cache.js" as HardwareCache
import qs.services.settings

ContentPage {
    id: root
    forceWidth: true

    property string powerButtonAction: "suspend"
    property bool screenBlankEnabled: true
    property int screenBlankSecs: 300
    property bool autoSuspendEnabled: true
    property int autoSuspendSecs: 900
    // Set once hypridle.conf has been read, so its values are not written back.
    property bool idleRead: false
    // hypridle.conf's $suspend_cmd skips RX 9000 cards, which often fail to wake.
    property bool idleSuspendSkipped: HardwareCache.hasRx9000() ? HardwareCache.getRx9000() : false

    readonly property string idleTimeoutScript: Quickshell.shellPath("scripts/hyprland/idle_timeout.py")
    readonly property string hypridleConfPath:
        (Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")) + "/hypr/hypridle.conf"

    // ── Readers ──────────────────────────────────────────────────────────────

    Component.onCompleted: Session.checkHibernate()

    // Read HandlePowerKey from logind drop-in
    FileView {
        id: powerKeyFile
        path: "/etc/systemd/logind.conf.d/10-power-key.conf"
        printErrors: false
        onLoaded: {
            for (const line of powerKeyFile.text().split("\n")) {
                if (line.trim().startsWith("#") || !line.includes("HandlePowerKey")) continue
                const eq = line.indexOf("=")
                if (eq < 0) continue
                const v = line.slice(eq + 1).replace(/\s+/g, "")
                if (v.length > 0) root.powerButtonAction = v
            }
        }
    }

    FileView {
        id: hypridleFile
        path: root.hypridleConfPath
        printErrors: false
        onLoaded: {
            const OFF = 599940
            const lines = hypridleFile.text().split("\n")
            const listenerRe = /^\s*listener\s*\{/
            const blockEndRe = /^\s*\}\s*(#.*)?$/
            const timeoutRe = /^\s*timeout\s*=\s*(\d+)/
            const blankRe = /on-timeout.*dpms.*(off|disable)/
            const suspendRe = /on-timeout.*suspend/
            let start = -1
            let seenBlank = false
            let seenSuspend = false
            for (let i = 0; i < lines.length; i++) {
                if (start < 0) {
                    if (listenerRe.test(lines[i])) start = i
                    continue
                }
                if (blockEndRe.test(lines[i])) {
                    let hasBlank = false
                    let hasSuspend = false
                    let secs = -1
                    for (let j = start + 1; j < i; j++) {
                        const line = lines[j]
                        if (secs < 0) {
                            const tm = line.match(timeoutRe)
                            if (tm) secs = parseInt(tm[1], 10)
                        }
                        if (!line.trim().startsWith("#")) {
                            if (blankRe.test(line)) hasBlank = true
                            if (suspendRe.test(line)) hasSuspend = true
                        }
                    }
                    if (secs >= 0) {
                        const off = secs === 0 || secs >= OFF
                        if (hasBlank && !seenBlank) {
                            seenBlank = true
                            root.screenBlankEnabled = !off
                            if (!off) root.screenBlankSecs = secs
                        }
                        if (hasSuspend && !seenSuspend) {
                            seenSuspend = true
                            root.autoSuspendEnabled = !off
                            if (!off) root.autoSuspendSecs = secs
                        }
                    }
                    start = -1
                }
            }
            root.idleRead = true
        }
        onLoadFailed: root.idleRead = true
    }

    Process {
        running: !HardwareCache.hasRx9000()
        command: ["sh", "-c", "lspci -nn 2>/dev/null | grep -qiE 'Navi 4[0-9]|RX 9[0-9]{3}'"]
        onExited: (code) => {
            const detected = (code === 0)
            HardwareCache.setRx9000(detected)
            root.idleSuspendSkipped = detected
        }
    }

    // ── Helpers ───────────────────────────────────────────────────────────────

    // Write HandlePowerKey to logind drop-in and reload via polkit helper
    Process {
        id: powerButtonWriter
        property string pendingAction: ""
        command: ["pkexec", "power-key-helper", pendingAction]
        onExited: (code) => {
            if (code !== 0) console.warn("power-key-helper exited with code", code)
        }
    }
    function applyPowerButton(action) {
        const allowed = ["suspend", "hibernate", "poweroff", "ignore"]
        if (!allowed.includes(action)) return
        powerButtonWriter.pendingAction = action
        powerButtonWriter.running = true
    }

    function applyIdleTimeout(kind, enabled, secs) {
        Quickshell.execDetached(["python3", "-I", idleTimeoutScript, "set", kind, enabled ? String(secs) : "off"])
    }

    component IdleTimeoutColumn: ColumnLayout {
        id: column
        property string icon
        property string text
        property bool active
        property int secs
        property var choices
        property bool available: true
        property string unavailableText: ""
        property bool ready: true
        signal edited(bool active, int secs)
        spacing: 4
        ConfigSwitch {
            Layout.fillWidth: true
            enabled: column.available
            animateChanges: column.ready
            acceptsInput: column.ready
            buttonIcon: column.icon
            text: column.text
            tooltipText: column.available ? "" : column.unavailableText
            checked: column.active
            onCheckedChanged: column.edited(checked, column.secs)
        }
        ConfigRow {
            enabled: column.active && column.available
            StyledText {
                text: Translation.tr("Delay")
                font.pixelSize: Appearance.font.pixelSize.normal
                color: column.active && column.available ? Appearance.colors.colOnLayer1 : Appearance.colors.colSubtext
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
            }
            StyledComboBox {
                textRole: "displayName"
                model: column.choices
                currentIndex: {
                    const idx = model.findIndex(item => item.seconds === column.secs)
                    return idx !== -1 ? idx : 2
                }
                onActivated: index => column.edited(column.active, model[index].seconds)
            }
        }
    }

    // ── Power Mode ────────────────────────────────────────────────────────────
    ContentSection {
        icon: "bolt"
        title: Translation.tr("Power Mode")

        ConfigRow {
            ConfigSelectionArray {
                currentValue: PowerProfiles.profile
                onSelected: newValue => PowerProfiles.profile = newValue
                options: [
                    { displayName: Translation.tr("Performance"), icon: "speed",        value: PowerProfile.Performance, enabled: PowerProfiles.hasPerformanceProfile },
                    { displayName: Translation.tr("Balanced"),    icon: "balance",       value: PowerProfile.Balanced    },
                    { displayName: Translation.tr("Power Saver"), icon: "battery_saver", value: PowerProfile.PowerSaver  }
                ]
            }
        }
    }

    // ── General ───────────────────────────────────────────────────────────────
    ContentSection {
        icon: "settings_power"
        title: Translation.tr("General")

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            ColumnLayout {
                spacing: 4
                ContentSubsectionLabel { text: Translation.tr("Power Button Behavior") }
                StyledComboBox {
                    textRole: "displayName"
                    model: [
                        { displayName: Translation.tr("Suspend"),    value: "suspend"   },
                        { displayName: Translation.tr("Hibernate"),  value: "hibernate", enabled: Session.canHibernate },
                        { displayName: Translation.tr("Shut Down"),  value: "poweroff"  },
                        { displayName: Translation.tr("Do Nothing"), value: "ignore"    }
                    ]
                    currentIndex: {
                        const idx = model.findIndex(item => item.value === powerButtonAction)
                        return idx !== -1 ? idx : 0
                    }
                    onActivated: index => {
                        powerButtonAction = model[index].value
                        applyPowerButton(model[index].value)
                    }
                }
            }

            Item { Layout.fillWidth: true }
        }

        ConfigSwitch {
            // Read from UPower, since the Battery service would also notify and suspend from here.
            visible: UPower.displayDevice.isLaptopBattery && !Config.options.battery.testMode
            buttonIcon: "bedtime"
            text: Translation.tr("Sleep on lid close")
            tooltipText: Translation.tr("Suspend the laptop when the lid is closed without an external display connected.")
            checked: Config.options.display.sleepOnLidClose
            onCheckedChanged: {
                if (checked === Config.options.display.sleepOnLidClose) return;
                Config.options.display.sleepOnLidClose = checked;
                Config.queueLidReconcile();
            }
        }
    }

    // ── Session Menu ──────────────────────────────────────────────────────────
    ContentSection {
        icon: "power_settings_new"
        title: Translation.tr("Session Menu")

        ConfigRow {
            uniform: false
            ConfigSwitch {
                buttonIcon: "view_week"
                text: Translation.tr("Simple session menu")
                tooltipText: Translation.tr("Lock, Logout, Reboot and Shutdown in one row of large buttons. Turn it off for the full menu, with Sleep, Hibernate, Task Manager and Reboot to firmware settings.")
                checked: Config.options.session.simpleMenu
                onCheckedChanged: {
                    Config.options.session.simpleMenu = checked
                }
            }
        }
        ConfigSpinBox {
            icon: "resize"
            text: Translation.tr("Size (%)")
            value: Config.options.session.menuSize
            from: 50
            to: 200
            stepSize: 5
            onValueChanged: Config.options.session.menuSize = value
        }
    }

    // ── Power Saving ──────────────────────────────────────────────────────────
    ContentSection {
        icon: "battery_charging_full"
        title: Translation.tr("Power Saving")

        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            uniformCellSizes: true

            IdleTimeoutColumn {
                icon: "monitor"
                text: Translation.tr("Automatic Screen Blank")
                active: screenBlankEnabled
                secs: screenBlankSecs
                ready: idleRead
                choices: [
                    { displayName: Translation.tr("1 minute"),   seconds: 60   },
                    { displayName: Translation.tr("2 minutes"),  seconds: 120  },
                    { displayName: Translation.tr("5 minutes"),  seconds: 300  },
                    { displayName: Translation.tr("10 minutes"), seconds: 600  },
                    { displayName: Translation.tr("15 minutes"), seconds: 900  },
                    { displayName: Translation.tr("30 minutes"), seconds: 1800 }
                ]
                onEdited: (active, secs) => {
                    screenBlankEnabled = active
                    screenBlankSecs = secs
                    if (idleRead) applyIdleTimeout("blank", active, secs)
                }
            }

            IdleTimeoutColumn {
                icon: "bedtime"
                text: Translation.tr("Automatic Suspend")
                active: autoSuspendEnabled
                secs: autoSuspendSecs
                ready: idleRead
                available: !idleSuspendSkipped
                unavailableText: Translation.tr("RX 9000 graphics cards often don't wake from sleep, so Mainstream doesn't suspend your PC when it's idle.")
                choices: [
                    { displayName: Translation.tr("5 minutes"),  seconds: 300  },
                    { displayName: Translation.tr("10 minutes"), seconds: 600  },
                    { displayName: Translation.tr("15 minutes"), seconds: 900  },
                    { displayName: Translation.tr("30 minutes"), seconds: 1800 },
                    { displayName: Translation.tr("1 hour"),     seconds: 3600 }
                ]
                onEdited: (active, secs) => {
                    autoSuspendEnabled = active
                    autoSuspendSecs = secs
                    if (idleRead) applyIdleTimeout("suspend", active, secs)
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            // Matches ConfigSwitch's vertical padding so the selector sits with
            // the same breathing room as the switches above it.
            Layout.topMargin: 8
            Layout.bottomMargin: 8
            OptionalMaterialSymbol {
                icon: "motion_photos_on"
                Layout.alignment: Qt.AlignVCenter
            }
            StyledText {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 6
                text: Translation.tr("Live wallpaper")
                color: Appearance.colors.colOnSecondaryContainer
                MouseArea {
                    id: videoFrameRateInfo
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.WhatsThisCursor
                    StyledToolTip {
                        extraVisibleCondition: false
                        alternativeVisibleCondition: videoFrameRateInfo.containsMouse
                        text: GreeterAppearance.formatsAvailable ? Translation.tr("How often a video wallpaper is redrawn, on the desktop and on the lock and login screens. A lower rate costs less power.") : Translation.tr("How often a video wallpaper is redrawn, on the desktop and on the lock screen. A lower rate costs less power.")
                    }
                }
            }
            ConfigSelectionArray {
                Layout.fillWidth: false
                Layout.alignment: Qt.AlignVCenter
                currentValue: Config.options.background.videoFrameRate
                onSelected: newValue => {
                    Config.options.background.videoFrameRate = newValue;
                    // The desktop's player reads its options once, when it starts,
                    // so the wallpaper goes back up for a new rate to take hold.
                    // The lock and the login screen read the number itself.
                    GreeterAppearance.setLoginFormat("videoFrameRate", newValue);
                    if (Wallpapers.isVideoFile(Config.options.background.wallpaperPath))
                        Quickshell.execDetached(["env", `VIDEO_FPS_CAP_OVERRIDE=${newValue}`, Directories.wallpaperSwitchScriptPath,
                            "--noswitch", "--picture-only", "--keep-slideshow"]);
                }
                options: [
                    { displayName: Translation.tr("15 fps"),    value: 15 },
                    { displayName: Translation.tr("30 fps"),    value: 30 },
                    { displayName: Translation.tr("Unlimited"), value: 0 },
                ]
            }
        }
        StyledText {
            Layout.fillWidth: true
            visible: !!GreeterAppearance.failedFormats.videoFrameRate
            wrapMode: Text.WordWrap
            color: Appearance.m3colors.m3error
            text: Translation.tr("Couldn't update the login screen. It will keep its old setting until you choose again.")
        }
    }

    // ── Battery ───────────────────────────────────────────────────────────────
    ContentSection {
        icon: "battery_android_full"
        title: Translation.tr("Battery")

        ConfigRow {
            uniform: true
            ConfigSpinBox {
                icon: "warning"
                text: Translation.tr("Low warning")
                value: Config.options.battery.low
                from: 0
                to: 100
                stepSize: 5
                onValueChanged: {
                    Config.options.battery.low = value
                }
            }
            ConfigSpinBox {
                icon: "dangerous"
                text: Translation.tr("Critical warning")
                value: Config.options.battery.critical
                from: 0
                to: 100
                stepSize: 5
                onValueChanged: {
                    Config.options.battery.critical = value
                }
            }
        }
        ConfigRow {
            uniform: false
            ConfigSwitch {
                buttonIcon: "pause"
                text: Translation.tr("Automatic suspend")
                tooltipText: Translation.tr("Automatically suspends the system when battery is low")
                checked: Config.options.battery.automaticSuspend
                onCheckedChanged: {
                    Config.options.battery.automaticSuspend = checked
                }
            }
            ConfigSpinBox {
                enabled: Config.options.battery.automaticSuspend
                text: Translation.tr("at")
                value: Config.options.battery.suspend
                from: 0
                to: 100
                stepSize: 5
                onValueChanged: {
                    Config.options.battery.suspend = value
                }
            }
        }
        ConfigRow {
            uniform: true
            ConfigSpinBox {
                icon: "charger"
                text: Translation.tr("Full warning")
                value: Config.options.battery.full
                from: 0
                to: 101
                stepSize: 5
                onValueChanged: {
                    Config.options.battery.full = value
                }
            }
        }

        ContentSubsectionLabel { text: Translation.tr("Battery Indicator Popup") }
        ConfigRow {
            uniform: true
            ConfigSwitch {
                buttonIcon: "schedule"
                text: Translation.tr("Time remaining")
                checked: Config.options.battery.popup.showTime
                onCheckedChanged: { Config.options.battery.popup.showTime = checked }
            }
            ConfigSwitch {
                buttonIcon: "bolt"
                text: Translation.tr("Battery drain")
                checked: Config.options.battery.popup.showPower
                onCheckedChanged: { Config.options.battery.popup.showPower = checked }
            }
        }
        ConfigRow {
            uniform: true
            ConfigSwitch {
                buttonIcon: "heart_check"
                text: Translation.tr("Battery health")
                checked: Config.options.battery.popup.showHealth
                onCheckedChanged: { Config.options.battery.popup.showHealth = checked }
            }
        }
    }

    // ── Sounds ────────────────────────────────────────────────────────────────
    ContentSection {
        icon: "notification_sound"
        title: Translation.tr("Sounds")

        ConfigRow {
            uniform: true
            ConfigSwitch {
                buttonIcon: "battery_android_full"
                text: Translation.tr("Battery")
                checked: Config.options.sounds.battery
                onCheckedChanged: {
                    Config.options.sounds.battery = checked
                }
            }
        }
    }

    // ── Window Restore ────────────────────────────────────────────────────────
    // end-session.sh and the session watcher record the windows; restore.sh relaunches them at login.
    ContentSection {
        icon: "restore_page"
        title: Translation.tr("Window Restore")

        ConfigRow {
            uniform: false
            ConfigSwitch {
                buttonIcon: "restore"
                text: Translation.tr("Restore windows on login")
                tooltipText: Translation.tr("Snapshots open windows at logout and relaunches them on next login, sent back to their original workspaces. Best-effort — apps that don't expose a relaunchable command line, or that join an existing process, may be skipped.")
                checked: Config.options.session.restoreEnabled
                onCheckedChanged: {
                    Config.options.session.restoreEnabled = checked
                }
            }
        }
    }
}
