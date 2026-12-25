pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * Whether this PC calls for a touch keyboard: it has a touchscreen, or no keyboard is
 * plugged in. The script decides, since the login screen asks it the same thing.
 */
Singleton {
    id: root

    property bool offered: false
    readonly property bool onBar: Config.options.bar.utilButtons.showKeyboardToggle
        || (root.offered && Config.options.bar.utilButtons.autoKeyboardToggle)
    readonly property string scriptPath: `${FileUtils.trimFileProtocol(Directories.scriptPath)}/keyboard/touch-keyboard.py`

    Process {
        id: check
        running: true
        command: ["python3", "-I", root.scriptPath, "offered"]
        stdout: StdioCollector {
            onStreamFinished: root.offered = text.trim() === "1"
        }
    }

    // One keyboard comes and goes as several devices.
    Timer {
        id: settle
        interval: 300
        onTriggered: {
            check.running = false;
            check.running = true;
        }
    }

    Process {
        running: true
        command: ["udevadm", "monitor", "--kernel", "--subsystem-match=input"]
        stdout: SplitParser {
            onRead: line => {
                if (line.startsWith("KERNEL["))
                    settle.restart();
            }
        }
    }
}
