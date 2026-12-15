import QtQuick
import Quickshell.Io

// Tells sudo refusing this account apart from a wrong password.
Process {
    id: root
    // sudo names a refused account only in the session's language; Mainstream's administrators are the wheel group.
    property bool isAdmin: true

    function notAllowed(output: string): bool {
        return !root.isAdmin
            || output.indexOf("is not in the sudoers file") !== -1
            || output.indexOf("is not allowed to run sudo") !== -1;
    }

    running: true
    command: ["id", "-nG"]
    stdout: StdioCollector {
        onStreamFinished: {
            const groups = this.text.trim();
            if (groups.length > 0)
                root.isAdmin = groups.split(/\s+/).indexOf("wheel") !== -1;
        }
    }
}
