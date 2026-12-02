import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.services
import qs.modules.common
import qs.modules.common.functions as CF
import qs.modules.common.widgets

ContentPage {
    forceWidth: true

    property string powerProfile: "balanced"
    property string powerButtonAction: "suspend"
    property bool screenBlankEnabled: true
    property int screenBlankSecs: 300
    property bool autoSuspendEnabled: true
    property int autoSuspendSecs: 900
    property bool _readersFinished: false

    readonly property string hyprIdleConf: `${CF.FileUtils.trimFileProtocol(Directories.config)}/hypr/hypridle.conf`

    Component.onCompleted: {
        powerProfileReader.running = true
        logindReader.running = true
        screenBlankReader.running = true
        autoSuspendReader.running = true
    }

    // ── Readers ──────────────────────────────────────────────────────────────

    Process {
        id: powerProfileReader
        command: ["powerprofilesctl", "get"]
        property string buf: ""
        onRunningChanged: if (running) buf = ""
        stdout: SplitParser { onRead: data => powerProfileReader.buf += data }
        onExited: (code) => {
            if (code === 0) {
                const v = powerProfileReader.buf.trim()
                if (["performance", "balanced", "power-saver"].includes(v))
                    powerProfile = v
            }
        }
    }

    // Read HandlePowerKey from logind drop-in
    Process {
        id: logindReader
        command: ["bash", "-c",
            "awk -F= '/HandlePowerKey/{gsub(/[[:space:]]/,\"\",$2); print $2}' /etc/systemd/logind.conf.d/10-power-key.conf 2>/dev/null; true"
        ]
        property string buf: ""
        onRunningChanged: if (running) buf = ""
        stdout: SplitParser { onRead: data => logindReader.buf += data }
        onExited: (code) => {
            const v = logindReader.buf.trim()
            if (v.length > 0) powerButtonAction = v
        }
    }

    // Read DPMS timeout from hypridle.conf (targets the listener containing
    // dpms disable). Pattern is loose enough to match both hyprlang
    // `dpms off` (legacy) and the Lua-form `hl.dsp.dpms({ action = "disable" })`
    // by alternating between "off" and "disable" in the on-timeout line.
    Process {
        id: screenBlankReader
        command: ["awk",
            "/timeout[[:space:]]*=/{for(i=1;i<=NF;i++)if($i~/^[0-9]+$/){t=$i;break}} /on-timeout.*dpms.*(off|disable)/{print t; exit}",
            hyprIdleConf
        ]
        property string buf: ""
        onRunningChanged: if (running) buf = ""
        stdout: SplitParser { onRead: data => screenBlankReader.buf += data }
        onExited: (code) => {
            const v = parseInt(screenBlankReader.buf.trim())
            if (!isNaN(v)) {
                if (v === 0 || v >= 599940) {
                    screenBlankEnabled = false
                } else {
                    screenBlankEnabled = true
                    screenBlankSecs = v
                }
            }
            if (!autoSuspendReader.running) _readersFinished = true
        }
    }

    // Read suspend timeout from hypridle.conf (targets the listener containing suspend)
    Process {
        id: autoSuspendReader
        command: ["awk",
            "/timeout[[:space:]]*=/{for(i=1;i<=NF;i++)if($i~/^[0-9]+$/){t=$i;break}} /on-timeout.*suspend/{print t; exit}",
            hyprIdleConf
        ]
        property string buf: ""
        onRunningChanged: if (running) buf = ""
        stdout: SplitParser { onRead: data => autoSuspendReader.buf += data }
        onExited: (code) => {
            const v = parseInt(autoSuspendReader.buf.trim())
            if (!isNaN(v)) {
                if (v === 0 || v >= 599940) {
                    autoSuspendEnabled = false
                } else {
                    autoSuspendEnabled = true
                    autoSuspendSecs = v
                }
            }
            if (!screenBlankReader.running) _readersFinished = true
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

    // Update timeout for a specific listener block in hypridle.conf, identified
    // by a keyword in its on-timeout line (e.g. "dpms off" or "suspend").
    // Uses awk to find the matching block and only change the timeout there.
    function applyHyprIdleTimeout(keyword, enabled, secs) {
        const timeout = enabled ? secs : 599940 // ~7 days; hypridle treats 0 as "immediate"
        // mawk-compatible: no \s, no [[:space:]] in //, use $0 ~ for regex tests
        const awkProg = [
            "BEGIN{il=0; m=0}",
            "/^listener/ && /\\{/{il=1; m=0; block=$0; next}",
            "il{block=block\"\\n\"$0; if($0 ~ /on-timeout.*" + keyword + "/){m=1}; if($0 ~ /\\}/){if(m){sub(/timeout[ \\t]*=[ \\t]*[0-9]+/,\"timeout = " + timeout + "\",block)}; print block; il=0; next}}",
            "il==0{print}",
        ].join("; ")
        Quickshell.execDetached(["bash", "-c",
            "awk '" + awkProg + "' '" + hyprIdleConf + "' > '" + hyprIdleConf + ".tmp' && mv '" + hyprIdleConf + ".tmp' '" + hyprIdleConf + "' && pkill -x hypridle; hypridle &"
        ])
    }

    function applyScreenBlank(enabled, secs) {
        // Loose keyword matches both hyprlang (`dpms off`, legacy) and
        // Lua-form (`hl.dsp.dpms({ action = "disable" })`) entries in
        // hypridle.conf — the `(off|disable)` alternation covers both.
        applyHyprIdleTimeout("dpms.*(off|disable)", enabled, secs)
    }

    function applyAutoSuspend(enabled, secs) {
        applyHyprIdleTimeout("suspend", enabled, secs)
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
                        { displayName: Translation.tr("Hibernate"),  value: "hibernate" },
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
                checked: Config.options.session.simpleMenu
                onCheckedChanged: {
                    Config.options.session.simpleMenu = checked
                }
                StyledToolTip {
                    text: Translation.tr("Lock, Logout, Reboot and Shutdown in one row of large buttons. Turn it off for the full menu, with Sleep, Hibernate, Task Manager and Reboot to firmware settings.")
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

            // Screen Blank column
            ColumnLayout {
                spacing: 4
                ConfigSwitch {
                    Layout.fillWidth: true
                    buttonIcon: "monitor"
                    text: Translation.tr("Automatic Screen Blank")
                    checked: screenBlankEnabled
                    onCheckedChanged: {
                        screenBlankEnabled = checked
                        if (_readersFinished) applyScreenBlank(checked, screenBlankSecs)
                    }
                }
                ConfigRow {
                    enabled: screenBlankEnabled
                    StyledText {
                        text: Translation.tr("Delay")
                        font.pixelSize: Appearance.font.pixelSize.normal
                        color: screenBlankEnabled ? Appearance.colors.colOnLayer1 : Appearance.colors.colSubtext
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                    }
                    StyledComboBox {
                        enabled: screenBlankEnabled
                        textRole: "displayName"
                        model: [
                            { displayName: Translation.tr("1 minute"),   seconds: 60   },
                            { displayName: Translation.tr("2 minutes"),  seconds: 120  },
                            { displayName: Translation.tr("5 minutes"),  seconds: 300  },
                            { displayName: Translation.tr("10 minutes"), seconds: 600  },
                            { displayName: Translation.tr("15 minutes"), seconds: 900  },
                            { displayName: Translation.tr("30 minutes"), seconds: 1800 }
                        ]
                        currentIndex: {
                            const idx = model.findIndex(item => item.seconds === screenBlankSecs)
                            return idx !== -1 ? idx : 2
                        }
                        onActivated: index => {
                            screenBlankSecs = model[index].seconds
                            applyScreenBlank(screenBlankEnabled, model[index].seconds)
                        }
                    }
                }
            }

            // Auto Suspend column
            ColumnLayout {
                spacing: 4
                ConfigSwitch {
                    Layout.fillWidth: true
                    buttonIcon: "bedtime"
                    text: Translation.tr("Automatic Suspend")
                    checked: autoSuspendEnabled
                    onCheckedChanged: {
                        autoSuspendEnabled = checked
                        if (_readersFinished) applyAutoSuspend(checked, autoSuspendSecs)
                    }
                }
                ConfigRow {
                    enabled: autoSuspendEnabled
                    StyledText {
                        text: Translation.tr("Delay")
                        font.pixelSize: Appearance.font.pixelSize.normal
                        color: autoSuspendEnabled ? Appearance.colors.colOnLayer1 : Appearance.colors.colSubtext
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                    }
                    StyledComboBox {
                        enabled: autoSuspendEnabled
                        textRole: "displayName"
                        model: [
                            { displayName: Translation.tr("5 minutes"),  seconds: 300  },
                            { displayName: Translation.tr("10 minutes"), seconds: 600  },
                            { displayName: Translation.tr("15 minutes"), seconds: 900  },
                            { displayName: Translation.tr("30 minutes"), seconds: 1800 },
                            { displayName: Translation.tr("1 hour"),     seconds: 3600 }
                        ]
                        currentIndex: {
                            const idx = model.findIndex(item => item.seconds === autoSuspendSecs)
                            return idx !== -1 ? idx : 2
                        }
                        onActivated: index => {
                            autoSuspendSecs = model[index].seconds
                            applyAutoSuspend(autoSuspendEnabled, model[index].seconds)
                        }
                    }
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
                        text: Translation.tr("How often a video wallpaper is redrawn, on the desktop and on the lock and login screens. A lower rate costs less power.")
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
                    Quickshell.execDetached(["bash", "-c",
                        `command -v pixie-sddm-set-state >/dev/null 2>&1 && pixie-sddm-set-state videoFrameRate ${JSON.stringify(String(newValue))}; :`]);
                    if (Wallpapers.isVideoFile(Config.options.background.wallpaperPath))
                        Quickshell.execDetached(["bash", "-c",
                            `VIDEO_FPS_CAP_OVERRIDE=${newValue} "$HOME/.config/quickshell/ii/scripts/colors/switchwall.sh" --noswitch --picture-only --keep-slideshow`]);
                }
                options: [
                    { displayName: Translation.tr("15 fps"),    value: 15 },
                    { displayName: Translation.tr("30 fps"),    value: 30 },
                    { displayName: Translation.tr("Unlimited"), value: 0 },
                ]
            }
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
                checked: Config.options.battery.automaticSuspend
                onCheckedChanged: {
                    Config.options.battery.automaticSuspend = checked
                }
                StyledToolTip {
                    text: Translation.tr("Automatically suspends the system when battery is low")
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

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            ColumnLayout {
                spacing: 4
                ConfigSwitch {
                    Layout.fillWidth: true
                    buttonIcon: "battery_android_full"
                    text: Translation.tr("Battery")
                    checked: Config.options.sounds.battery
                    onCheckedChanged: {
                        Config.options.sounds.battery = checked
                    }
                }
            }

            Item { Layout.fillWidth: true }
        }
    }

    // ── Window Restore ────────────────────────────────────────────────────────
    // Backed by scripts/session/{snapshot,restore}.sh. The shutdown hook in
    // hypr/custom/execs.lua writes a snapshot of mapped toplevels; the
    // matching start hook re-spawns each entry and dispatches placement via
    // movetoworkspacesilent + setfloating once Hyprland emits openwindow.
    // Userspace shim until Hyprland implements xdg-session-management-v1.
    ContentSection {
        icon: "restore_page"
        title: Translation.tr("Window Restore")

        ConfigRow {
            uniform: false
            ConfigSwitch {
                buttonIcon: "restore"
                text: Translation.tr("Restore windows on login")
                checked: Config.options.session.restoreEnabled
                onCheckedChanged: {
                    Config.options.session.restoreEnabled = checked
                }
                StyledToolTip {
                    text: Translation.tr("Snapshots open windows at logout and relaunches them on next login, sent back to their original workspaces. Best-effort — apps that don't expose a relaunchable command line, or that join an existing process, may be skipped.")
                }
            }
        }
    }
}
