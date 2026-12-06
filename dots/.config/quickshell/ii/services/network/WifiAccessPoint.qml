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
    // Signs each person in with a user name (WPA-Enterprise, 802.1X), as eduroam does.
    readonly property bool isEnterprise: /802\.1X|WPA-EAP/.test(security)
    // WPA3-Enterprise 192-bit, which signs in with a certificate only.
    readonly property bool isSuiteB: /WPA-EAP-SUITE-B-192/.test(security) && !/802\.1X/.test(security)
    readonly property string device: lastIpcObject.device ?? ""

    property bool askingPassword: false
    property string connectionError: ""  // Stores error message for UI display
    // The sign-in form's last settings, or the saved profile's. Never a secret.
    property var signInDetails: null
    property bool signInMoreOptions: false
    // A profile that signs in to this network is saved, under any name.
    property bool signInSaved: false
}
