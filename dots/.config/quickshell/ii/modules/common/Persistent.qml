pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root
    property alias states: persistentStatesJsonAdapter
    property string fileDir: Directories.state
    property string fileName: "states.json"
    property string filePath: `${root.fileDir}/${root.fileName}`

    property bool ready: false
    property string previousHyprlandInstanceSignature: ""
    property bool isNewHyprlandInstance: previousHyprlandInstanceSignature !== states.hyprlandInstanceSignature

    onReadyChanged: {
        root.previousHyprlandInstanceSignature = root.states.hyprlandInstanceSignature
        root.states.hyprlandInstanceSignature = Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || ""
    }

    property bool _writing: false
    property bool _writeAgain: false
    property bool _reloadAgain: false

    // Calling setText while a write runs would block the GUI thread until it
    // ends, so a change made meanwhile is written once that write is done.
    function writeStates() {
        if (root._writing) {
            root._writeAgain = true;
            return;
        }
        persistentStatesAdapterView.writeAdapter();
        const text = persistentStatesAdapterView.text();
        // setText skips text the file already holds, and then no saved signal comes.
        if (text === persistentStatesFileView.text())
            return;
        root._writing = true;
        persistentStatesFileView.setText(text);
    }

    function writeDone() {
        root._writing = false;
        if (root._writeAgain) {
            root._writeAgain = false;
            root.writeStates();
        }
        if (root._reloadAgain && !root._writing) {
            root._reloadAgain = false;
            persistentStatesFileView.reload();
        }
    }

    Timer {
        id: fileReloadTimer
        interval: 100
        repeat: false
        onTriggered: {
            if (root._writing)
                root._reloadAgain = true;
            else
                persistentStatesFileView.reload();
        }
    }

    Timer {
        id: fileWriteTimer
        interval: 100
        repeat: false
        onTriggered: {
            root.writeStates()
        }
    }

    // Writes run off the GUI thread, since their fsync can stall for seconds
    // under heavy disk I/O. The adapter is not attached here, so a write landing
    // never reloads its older snapshot over a change made while it ran.
    FileView {
        id: persistentStatesFileView
        path: root.filePath

        watchChanges: true
        onFileChanged: fileReloadTimer.restart()
        onLoaded: {
            // A read of our own write equals the last serialization, so setText skips it.
            persistentStatesAdapterView.setText(persistentStatesFileView.text());
            root.ready = true;
        }
        // The FileView counts the finished write as live until these signals return,
        // so a write or reload started inside them would be dropped.
        onSaved: Qt.callLater(root.writeDone)
        onSaveFailed: Qt.callLater(root.writeDone)
        onLoadFailed: error => {
            console.log("Failed to load persistent states file:", error);
            if (error == FileViewError.FileNotFound) {
                // No file means there is nothing to wait for: the defaults
                // are the truth. Readers gate on this to avoid acting on a
                // default that a saved state is about to replace, and a
                // machine with no state file would otherwise leave them
                // waiting for a load that never comes.
                root.ready = true;
                fileWriteTimer.restart();
            }
        }
    }

    // Holds the adapter in memory: its blocking writes go to /dev/null and only
    // serialize the adapter, while setText hands it the file's content.
    FileView {
        id: persistentStatesAdapterView
        preload: false
        printErrors: false
        path: "/dev/null"
        blockWrites: true
        atomicWrites: false
        onAdapterUpdated: fileWriteTimer.restart()

        adapter: JsonAdapter {
            id: persistentStatesJsonAdapter

            property string hyprlandInstanceSignature: ""

            property JsonObject launcher: JsonObject {
                property list<string> recentApps: []
            }

            property JsonObject bluetooth: JsonObject {
                // Explicit Disconnect stays in effect across shell reloads.
                property list<string> manualDisconnects: []
            }

            property JsonObject phone: JsonObject {
                property bool introducedServices: false
                property bool introducedBluetooth: false
            }

            property JsonObject ai: JsonObject {
                property string model: "local-ai-setup"
                property real temperature: 0.5
                property string thinkingLevel: ""
                property var modelThinkingLevels: ({})
            }

            property JsonObject cheatsheet: JsonObject {
                property int tabIndex: 0
            }

            property JsonObject sidebar: JsonObject {
                property JsonObject bottomGroup: JsonObject {
                    property bool collapsed: false
                    property int tab: 0
                }
            }

            property JsonObject booru: JsonObject {
                property bool allowNsfw: false
                property string provider: "yandere"
            }

            property JsonObject idle: JsonObject {
                property bool inhibit: false
            }

            // The power profile Game mode switched away from, or -1.
            property JsonObject gameMode: JsonObject {
                property int previousPowerProfile: -1
            }

            // Names given to workspaces from the bar, keyed by workspace id.
            // A workspace with no entry shows its window titles as usual.
            property JsonObject workspaces: JsonObject {
                property var names: ({})
            }

            // Pictures picked for single monitors from the desktop menu, keyed
            // by "desc:" and the monitor's description, or by its connector
            // name when that is all that tells it apart. Drawn only on
            // monitors other than the default one; the colors never read them.
            property JsonObject monitors: JsonObject {
                property var wallpapers: ({})
            }

            property JsonObject overlay: JsonObject {
                property list<string> open: ["crosshair", "recorder", "volumeMixer", "resources"]
                property JsonObject crosshair: JsonObject {
                    property bool pinned: false
                    property bool clickthrough: true
                    property real x: 827
                    property real y: 441
                    property real width: 250
                    property real height: 100
                }
                property JsonObject floatingImage: JsonObject {
                    property bool pinned: false
                    property bool clickthrough: false
                    property real x: 1650
                    property real y: 390
                    property real width: 0
                    property real height: 0
                }
                property JsonObject fpsLimiter: JsonObject {
                    property bool pinned: false
                    property bool clickthrough: false
                    property real x: 1570
                    property real y: 615
                    property real width: 280
                    property real height: 80
                }
                property JsonObject recorder: JsonObject {
                    property bool pinned: false
                    property bool clickthrough: false
                    property real x: 80
                    property real y: 80
                    property real width: 350
                    property real height: 130
                }
                property JsonObject resources: JsonObject {
                    property bool pinned: false
                    property bool clickthrough: true
                    property real x: 1500
                    property real y: 770
                    property real width: 350
                    property real height: 200
                    property int tabIndex: 0
                }
                property JsonObject volumeMixer: JsonObject {
                    property bool pinned: false
                    property bool clickthrough: false
                    property real x: 80
                    property real y: 280
                    property real width: 350
                    property real height: 600
                    property int tabIndex: 0
                }
                property JsonObject notes: JsonObject {
                    property bool pinned: false
                    property bool clickthrough: true
                    property real x: 1400
                    property real y: 42
                    property real width: 460
                    property real height: 330
                }
            }

            property JsonObject timer: JsonObject {
                // The tab the sidebar and the Island's panel both open on: "timer", "focus" or "stopwatch".
                property string tab: "timer"
                property JsonObject pomodoro: JsonObject {
                    property bool running: false
                    property int start: 0
                    property bool isBreak: false
                    property int cycle: 0
                }
                property JsonObject stopwatch: JsonObject {
                    property bool running: false
                    property int start: 0
                    property list<var> laps: []
                }
                property JsonObject countdown: JsonObject {
                    property bool running: false
                    property int start: 0
                    property int duration: 600
                    // "length" counts the duration down, "clock" counts down to endTime, a 24-hour "H:MM".
                    property string mode: "length"
                    property string endTime: ""
                }
            }
        }
    }
}
