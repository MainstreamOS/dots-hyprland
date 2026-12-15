import Quickshell.Io
import qs.modules.common
import qs.modules.common.functions

// A hypr/custom/<name>.enabled switch that the Lua config also reads: "0" is
// off, anything else or no file is on.
FileView {
    id: root

    required property string name
    property bool flagOn: true
    property bool flagRead: false

    path: `${FileUtils.trimFileProtocol(Directories.config)}/hypr/custom/${root.name}.enabled`
    printErrors: false
    onLoaded: {
        root.flagOn = text().trim() !== "0";
        root.flagRead = true;
    }
    onLoadFailed: {
        root.flagOn = true;
        root.flagRead = true;
    }
}
