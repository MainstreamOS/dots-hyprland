import QtQuick
import qs.services.core
// One confirmation open at a time, closed when a watched service starts a change.
QtObject {
    id: root
    property string openPanel: ""
    property bool watchSecurity: false
    property bool watchKernels: false

    function toggle(name) {
        root.openPanel = root.openPanel === name ? "" : name;
    }

    function close() {
        root.openPanel = "";
    }

    readonly property Connections _securityBusy: Connections {
        target: root.watchSecurity ? SystemSecurity : null
        function onBusyChanged() {
            if (SystemSecurity.busy)
                root.close();
        }
    }

    readonly property Connections _kernelsBusy: Connections {
        target: root.watchKernels ? SystemKernels : null
        function onBusyChanged() {
            if (SystemKernels.busy)
                root.close();
        }
    }
}
