pragma Singleton
import qs.modules.common
import Quickshell
import Quickshell.Services.UPower
import QtQuick
import Quickshell.Io
import qs.services.core

Singleton {
    id: root
    // Test mode lets desktop users (no laptop battery) preview the bar
    // indicator with configurable synthetic values. See Config.options.battery.
    readonly property bool testMode: Config.options.battery.testMode
    property bool available: testMode || UPower.displayDevice.isLaptopBattery
    property var chargeState: testMode
        ? (Config.options.battery.testCharging ? UPowerDeviceState.Charging : UPowerDeviceState.Discharging)
        : UPower.displayDevice.state
    property bool isCharging: chargeState == UPowerDeviceState.Charging
    property bool isPluggedIn: isCharging || chargeState == UPowerDeviceState.PendingCharge
    // On battery power. isPluggedIn cannot say this: it is false for a full battery on the charger.
    readonly property bool onBattery: UPower.onBattery
    property real percentage: testMode
        ? (Config.options.battery.testPercentage / 100)
        : (UPower.displayDevice?.percentage ?? 1)
    readonly property bool allowAutomaticSuspend: Config.options.battery.automaticSuspend
    readonly property bool soundEnabled: Config.options.sounds.battery

    // UPower reports 0% when it can't read the battery. It then calls the battery empty, a
    // state no battery reports itself, or gone.
    readonly property bool readable: available && chargeState !== UPowerDeviceState.Empty
    // One bad reading can still get past that, so a low one has to last until UPower has
    // read the battery again, which it does every 30 seconds.
    readonly property int confirmDelay: testMode ? 0 : 35000

    property bool isLow: readable && (percentage <= Config.options.battery.low / 100)
    property bool isCritical: readable && (percentage <= Config.options.battery.critical / 100)
    property bool isSuspending: readable && (percentage <= Config.options.battery.suspend / 100)
    property bool isFull: available && (percentage >= Config.options.battery.full / 100)

    property bool isLowAndNotCharging: isLow && !isCharging
    property bool isCriticalAndNotCharging: isCritical && !isCharging
    // Never on a made-up reading: test mode exists so a desktop with no battery
    // can see what the indicator looks like, and putting the machine to sleep
    // over a number someone typed to preview the low state is not a preview.
    property bool isSuspendingAndNotCharging: !testMode && allowAutomaticSuspend && isSuspending && !isCharging
    property bool isFullAndCharging: isFull && isCharging

    property real energyRate: testMode
        ? Config.options.battery.testPowerWatts
        : UPower.displayDevice.changeRate
    // UPower reports times in seconds; testTimeMinutes is human-friendly, convert.
    property real timeToEmpty: testMode
        ? (isCharging ? 0 : Config.options.battery.testTimeMinutes * 60)
        : UPower.displayDevice.timeToEmpty
    property real timeToFull: testMode
        ? (isCharging ? Config.options.battery.testTimeMinutes * 60 : 0)
        : UPower.displayDevice.timeToFull

    property real health: testMode ? Config.options.battery.testHealthPercentage : (function() {
        const devList = UPower.devices.values;
        for (let i = 0; i < devList.length; ++i) {
            const dev = devList[i];
            if (dev.isLaptopBattery && dev.healthSupported) {
                const health = dev.healthPercentage;
                if (health === 0) {
                    return 0.01;
                } else if (health < 1) {
                    return health * 100;
                } else {
                    return health;
                }
            }
        }
        return 0;
    })()


    Timer {
        running: root.isLowAndNotCharging
        interval: root.confirmDelay
        onTriggered: {
            Quickshell.execDetached([
                "notify-send", 
                Translation.tr("Low battery"), 
                Translation.tr("Consider plugging in your device"), 
                "-u", "critical",
                "-a", "Shell",
                "--hint=int:transient:1",
                "--hint=int:x-mainstream-over-fullscreen:1",
            ])

            if (root.soundEnabled) Audio.playSystemSound("dialog-warning");
        }
    }

    Timer {
        running: root.isCriticalAndNotCharging
        interval: root.confirmDelay
        onTriggered: {
            Quickshell.execDetached([
                "notify-send", 
                Translation.tr("Critically low battery"), 
                Translation.tr("Please charge!\nAutomatic suspend triggers at %1%").arg(Config.options.battery.suspend), 
                "-u", "critical",
                "-a", "Shell",
                "--hint=int:transient:1",
                "--hint=int:x-mainstream-over-fullscreen:1",
            ]);

            if (root.soundEnabled) Audio.playSystemSound("suspend-error");
        }
    }

    Timer {
        running: root.isSuspendingAndNotCharging
        interval: root.confirmDelay
        onTriggered: suspender.running = true
    }

    onIsSuspendingAndNotChargingChanged: {
        if (!isSuspendingAndNotCharging) suspendRetry.stop();
    }

    // Refused while an update holds sleep off, so it's asked again for as long as the
    // battery is this low. Once it has worked, the next one waits for a new low.
    Process {
        id: suspender
        command: ["bash", "-c", "systemctl suspend || loginctl suspend"]
        onExited: exitCode => {
            if (exitCode !== 0 && root.isSuspendingAndNotCharging)
                suspendRetry.restart();
        }
    }
    Timer {
        id: suspendRetry
        interval: 30000
        onTriggered: suspender.running = true
    }

    onIsFullAndChargingChanged: {
        if (!root.available || !isFullAndCharging) return;
        Quickshell.execDetached([
            "notify-send",
            Translation.tr("Battery full"),
            Translation.tr("Please unplug the charger"),
            "-a", "Shell",
            "--hint=int:transient:1",
        ]);

        if (root.soundEnabled) Audio.playSystemSound("complete");
    }

    onIsPluggedInChanged: {
        if (!root.available || !root.soundEnabled) return;
        if (isPluggedIn) {
            Audio.playSystemSound("power-plug")
        } else {
            Audio.playSystemSound("power-unplug")
        }
    }
}
