import QtQuick

QtObject {
    required property var lastIpcObject
    readonly property string ssid: lastIpcObject.ssid
    readonly property string bssid: lastIpcObject.bssid
    readonly property int strength: lastIpcObject.strength
    readonly property int frequency: lastIpcObject.frequency
    readonly property bool active: lastIpcObject.active
    readonly property string security: lastIpcObject.security
    readonly property bool isSecure: security.length > 0
    readonly property bool isSaved: lastIpcObject.isSaved ?? false  // Has saved connection profile
    // The saved profile has connected at least once, so its password is known to work.
    readonly property bool hasConnected: lastIpcObject.hasConnected ?? false
    readonly property bool frameProfile: lastIpcObject.frameProfile ?? false
    readonly property bool onFrameAdapter: lastIpcObject.onFrameAdapter ?? false

    property bool askingPassword: false
    property string connectionError: ""  // Stores error message for UI display
}
