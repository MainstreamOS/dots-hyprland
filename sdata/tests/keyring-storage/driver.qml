import QtQuick
import Quickshell
import qs.services

// Runs $KEYS_STEPS, a list of calls on the real KeyringStorage, each once the one before has settled.
ShellRoot {
    id: t
    property var steps: JSON.parse(Quickshell.env("KEYS_STEPS"))
    property int leftLocked: 0
    property var answers: []

    Connections {
        target: KeyringStorage
        function onFetchLeftLocked() {
            t.leftLocked += 1;
        }
    }
    Timer {
        interval: 1000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            const step = t.steps.shift();
            if (step === undefined) {
                console.log("TEST DONE " + JSON.stringify({ loaded: KeyringStorage.loaded, leftLocked: t.leftLocked, answers: t.answers, data: KeyringStorage.keyringData }));
                Qt.quit();
            } else if (step === "read") {
                KeyringStorage.fetchKeyringData();
            } else {
                for (const name of step)
                    KeyringStorage.setNestedField(["apiKeys", name], `key-${name}`, saved => t.answers.push(`${name} ${saved}`));
            }
        }
    }
}
