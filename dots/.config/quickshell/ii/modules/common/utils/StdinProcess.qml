import Quickshell.Io

// Runs a command with text on its stdin, such as a secret kept off the command
// line. The text is dropped and stdin closed as soon as the child has it.
Process {
    id: root

    property string input: ""

    function execWith(command, text) {
        root.input = text;
        root.stdinEnabled = true;
        root.exec(command);
    }

    onRunningChanged: {
        if (!running)
            return;
        write(input);
        input = "";
        stdinEnabled = false;
    }
}
