import Quickshell
import QtQuick
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets

RippleButton {
    id: root
    property real uiScale: QsWindow.window?.uiScale ?? 1
    // Handed the strip's tones when this sits bare on it rather than in a group.
    property Appearance.SurfaceContent tones: Appearance.barContent

    property bool showPing: false

    visible: SidebarLeftTabs.buttonShown

    property real buttonPadding: 5 * root.uiScale
    implicitWidth: distroIcon.width + buttonPadding * 2
    implicitHeight: distroIcon.height + buttonPadding * 2
    buttonRadius: Appearance.rounding.full
    colBackgroundHover: root.tones.colLayer1Hover
    colRipple: root.tones.colLayer1Active
    colBackgroundToggled: root.tones.colSecondaryContainer
    colBackgroundToggledHover: root.tones.colSecondaryContainerHover
    colRippleToggled: root.tones.colSecondaryContainerActive
    toggled: GlobalStates.sidebarLeftOpen

    onPressed: {
        GlobalStates.sidebarLeftOpen = !GlobalStates.sidebarLeftOpen;
    }

    Connections {
        target: Ai
        function onResponseFinished() {
            if (GlobalStates.sidebarLeftOpen) return;
            root.showPing = true;
        }
    }

    Connections {
        target: Booru
        function onResponseFinished() {
            if (GlobalStates.sidebarLeftOpen) return;
            root.showPing = true;
        }
    }

    Connections {
        target: GlobalStates
        function onSidebarLeftOpenChanged() {
            root.showPing = false;
        }
    }

    CustomIcon {
        id: distroIcon
        anchors.centerIn: parent
        width: 19.5 * root.uiScale
        height: 19.5 * root.uiScale
        // The stock icon is the logo of the model picked in the AI Assistant tab: Ollama's
        // while local AI is still being looked up, the distro logo for a model without one.
        source: Config.options.bar.topLeftIcon == 'distro' ? SystemInfo.distroIcon
            : Config.options.bar.topLeftIcon === "spark" ? (Ai.currentModel ? (Ai.currentModel.icon || SystemInfo.distroIcon) : "ollama-symbolic")
            : `${Config.options.bar.topLeftIcon}-symbolic`
        colorize: true
        color: root.tones.colOnLayer0

        Rectangle {
            opacity: root.showPing ? 1 : 0
            visible: opacity > 0
            anchors {
                bottom: parent.bottom
                right: parent.right
                bottomMargin: -2 * root.uiScale
                rightMargin: -2 * root.uiScale
            }
            implicitWidth: 8 * root.uiScale
            implicitHeight: 8 * root.uiScale
            radius: Appearance.rounding.full
            color: root.tones.colTertiary

            Behavior on opacity {
                animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
            }
        }
    }
}
