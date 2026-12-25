import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick

CircleUtilButton {
    id: root
    Accessible.name: Translation.tr("On-screen keyboard")
    onClicked: GlobalStates.oskOpen = !GlobalStates.oskOpen
    MaterialSymbol {
        horizontalAlignment: Qt.AlignHCenter
        fill: 0
        text: "keyboard"
        iconSize: Appearance.font.basePixelSize.large * root.uiScale
        color: root.contentColors.colOnLayer2
    }
}
