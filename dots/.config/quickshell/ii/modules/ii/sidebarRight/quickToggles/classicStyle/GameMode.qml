import qs.modules.common.models.quickToggles
import qs.modules.common.widgets
import qs.services

QuickToggleButton {
    id: root
    buttonIcon: "gamepad"
    toggled: gameMode.toggled
    onClicked: gameMode.mainAction()

    GameModeToggle {
        id: gameMode
    }
    StyledToolTip {
        text: Translation.tr("Game mode")
    }
}
