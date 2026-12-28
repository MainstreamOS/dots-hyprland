pragma Singleton
pragma ComponentBehavior: Bound

import qs
import qs.modules.common
import qs.modules.common.functions
import Quickshell;
import Quickshell.Io;
import QtQuick;
import qs.services.core

/**
 * For storing sensitive data in the keyring.
 * Use this for small data only, since it stores a JSON of the contents directly and doesn't use a database.
 */
Singleton {
    id: root

    signal dataChanged()
    // A read ended with the keyring still locked, as when its unlock prompt is dismissed.
    signal fetchLeftLocked()

    property bool loaded: false
    // Set on request, since the process signals running only once it has started.
    // Set before starting it: a failed start clears it from inside that call.
    property bool _fetching: false
    readonly property bool fetching: root._fetching
    property var keyringData: ({})
    // Set before the stored entry was read. A save writes the whole entry, so these wait
    // for that read, or it would drop everything else in there.
    property var _unreadFields: []
    // A save asked for while another is still at its unlock prompt.
    property bool _saveAgain: false
    // What setNestedField's callers want to hear once their change is saved, or isn't.
    property var _waiting: []

    property var properties: {
        "application": "illogical-impulse",
        "explanation": Translation.tr("For storing API keys and other sensitive information"),
    }
    property var propertiesAsArgs: Object.keys(root.properties).reduce(
        function(arr, key) {
            return arr.concat([key, root.properties[key]]);
        }, []
    )
    property string keyringLabel: Translation.tr("%1 Safe Storage").arg("illogical-impulse")

    // onDone gets whether the change was saved.
    function setNestedField(path, value, onDone = null) {
        if (onDone) root._waiting.push(onDone);
        if (!root.loaded) {
            root._unreadFields.push({ path: path, value: value });
            root.fetchKeyringData();
            return;
        }
        root._applyField(path, value);
        saveKeyringData();
    }

    function _applyField(path, value) {
        if (!root.keyringData) root.keyringData = {};
        let keys = path;
        let obj = root.keyringData;
        let parents = [obj];

        // Traverse and collect parent objects
        for (let i = 0; i < keys.length - 1; ++i) {
            if (!obj[keys[i]] || typeof obj[keys[i]] !== "object") {
                obj[keys[i]] = {};
            }
            obj = obj[keys[i]];
            parents.push(obj);
        }

        // Set the value at the innermost key
        obj[keys[keys.length - 1]] = value;

        // Reassign each parent object from the bottom up to trigger change notifications
        for (let i = keys.length - 2; i >= 0; --i) {
            let parent = parents[i];
            let key = keys[i];
            // Shallow clone to change object identity (spread replaced with Object.assign)
            parent[key] = Object.assign({}, parent[key]);
        }

        // Finally, reassign root.keyringData to trigger top-level change
        root.keyringData = Object.assign({}, root.keyringData);
    }

    function _settle(saved) {
        const waiting = root._waiting;
        root._waiting = [];
        if (!saved) Quickshell.execDetached(["notify-send", "-a", "Mainstream", "-i", "dialog-password",
            Translation.tr("Couldn't save the key"),
            Translation.tr("The login keyring is still locked. Add the key again and enter the keyring password when asked.")]);
        waiting.forEach(onDone => onDone(saved));
    }

    function fetchKeyringData(afterUnlock = false) {
        // console.log("[KeyringStorage] Fetching keyring data...");
        // console.log("[KeyringStorage] getData command:'" + getData.command.join("' '") + "'");
        // A lookup asked for while one runs would run again after it, with a second
        // unlock prompt. Right after an unlock it runs again, since the keyring is open.
        if (getData.running && !afterUnlock) return;
        root._fetching = true;
        getData.running = true;
    }

    // Reads the stored data only when the login keyring is already open. The
    // read itself brings up the keyring's unlock prompt, and an autologin start
    // (or a return from Gaming Mode) has nobody who typed the password; whatever
    // needs a key reads it when it is actually used.
    function fetchKeyringDataIfUnlocked() {
        unlockedCheck.running = true;
    }

    function saveKeyringData() {
        if (saveData.running) {
            root._saveAgain = true;
            return;
        }
        saveData.stdinEnabled = true;
        saveData.running = true;
    }

    Process {
        id: saveData
        command: [
            "secret-tool", "store", "--label=" + keyringLabel,
            ...propertiesAsArgs,
        ]
        onRunningChanged: {
            if (saveData.running) {
                // console.log("[KeyringStorage] Saving with command: '" + saveData.command.join("' '") + "'");
                saveData.write(JSON.stringify(root.keyringData));
                root.dataChanged()
                stdinEnabled = false // End input stream
            }
        }
        onExited: (exitCode, exitStatus) => {
            if (root._saveAgain) {
                root._saveAgain = false;
                root.saveKeyringData();
            } else {
                root._settle(exitCode === 0);
            }
        }
    }

    Process {
        id: unlockedCheck
        command: ["bash", "-c", `${Directories.scriptPath}/keyring/is_unlocked.sh 2> /dev/null`]
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) root.fetchKeyringData();
        }
    }

    Process {
        id: getData
        onRunningChanged: root._fetching = getData.running
        command: [ // We need to use echo for a newline so splitparser does parse
            "bash", "-c", `${Directories.scriptPath}/keyring/try_lookup.sh 2> /dev/null`,
        ]
        stdout: StdioCollector {
            id: keyringDataOutputCollector
            onStreamFinished: {
                const data = keyringDataOutputCollector.text;
                // A save still at its unlock prompt has something newer than the stored entry.
                if (saveData.running) return;
                if (data.length === 0 || !data.startsWith("{")) return;
                try {
                    root.keyringData = JSON.parse(data);
                    // console.log("[KeyringStorage] Keyring data fetched:", JSON.stringify(root.keyringData));
                } catch (e) {
                    console.error("[KeyringStorage] Failed to get keyring data, reinitializing.");
                    root.keyringData = {};
                }
            }
        }
        onExited: (exitCode, exitStatus) => {
            // console.log("[KeyringStorage] Keyring data fetch process exited with code:", exitCode);
            const fields = root._unreadFields;
            root._unreadFields = [];
            if (exitCode !== 0 && exitCode !== 1) {
                if (fields.length > 0) root._settle(false);
                root.fetchLeftLocked();
                return;
            }
            if (exitCode === 1 && !saveData.running) root.keyringData = {};
            fields.forEach(field => root._applyField(field.path, field.value));
            root.loaded = true;
            if (fields.length > 0) root.saveKeyringData();
        }
    }
    
}
