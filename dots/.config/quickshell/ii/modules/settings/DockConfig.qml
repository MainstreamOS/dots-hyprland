import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.settings.bar
import qs.modules.settings.services

ContentPage {
    id: root
    forceWidth: true

    ContentSection {
        icon: "call_to_action"
        title: Translation.tr("Behavior")

        // Same row form as the hot corner's Trigger overview: icon, label,
        // dropdown on the right. A saved edge the bar later takes renders
        // flipped to the opposite side. The Hug dock is only offered the edge
        // facing the bar, the one edge it can run the length of.
        ConfigRow {
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            OptionalMaterialSymbol {
                icon: "dock_to_bottom"
                Layout.alignment: Qt.AlignVCenter
            }
            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 6
                text: Translation.tr("Position")
                color: Appearance.colors.colOnSecondaryContainer
            }
            StyledComboBox {
                textRole: "displayName"
                Layout.fillWidth: false
                Layout.preferredWidth: 220 * Appearance.font.textGrowth
                model: [
                    { displayName: Translation.tr("Disabled"), icon: "close", value: "disabled" },
                    { displayName: Translation.tr("Top"), icon: "keyboard_arrow_up", value: "top" },
                    { displayName: Translation.tr("Bottom"), icon: "keyboard_arrow_down", value: "bottom" },
                    { displayName: Translation.tr("Left"), icon: "keyboard_arrow_left", value: "left" },
                    { displayName: Translation.tr("Right"), icon: "keyboard_arrow_right", value: "right" }
                ].map(item => Object.assign({ enabled: item.value === "disabled" || Appearance.sizes.dockEdgeAllowed(item.value) }, item))
                currentIndex: {
                    // Name the edge the dock actually occupies, not the saved
                    // one: the resolver already flips an edge the bar holds and
                    // already falls back for an unrecognised value.
                    const current = Config.options.dock.enable ? Appearance.sizes.dockEdge : "disabled";
                    const idx = model.findIndex(item => item.value === current);
                    return idx !== -1 ? idx : 0;
                }
                onActivated: index => {
                    const value = model[index].value;
                    if (value === "disabled") {
                        Config.options.dock.enable = false;
                        return;
                    }
                    Appearance.sizes.placeDock(value);
                }
            }
        }

        ConfigRow {
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            OptionalMaterialSymbol {
                icon: "counter_1"
                Layout.alignment: Qt.AlignVCenter
            }
            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 6
                text: Translation.tr("Window indicators")
                color: Appearance.colors.colOnSecondaryContainer
            }
            StyledComboBox {
                textRole: "displayName"
                Layout.fillWidth: false
                Layout.preferredWidth: 220 * Appearance.font.textGrowth
                model: [
                    { displayName: Translation.tr("None"), icon: "block", value: "none" },
                    { displayName: Translation.tr("Minimal"), icon: "fiber_manual_record", value: "minimal" },
                    { displayName: Translation.tr("Dashes"), icon: "remove", value: "dashes" },
                    { displayName: Translation.tr("Dots"), icon: "more_horiz", value: "dots" },
                    { displayName: Translation.tr("Minimal and badges"), icon: "fiber_manual_record", value: "minimal-badge" },
                    { displayName: Translation.tr("Count badge"), icon: "counter_2", value: "badge" },
                    { displayName: Translation.tr("Dashes and badges"), icon: "line_end_circle", value: "dashes-badge" },
                    { displayName: Translation.tr("Dots and badges"), icon: "pending", value: "dots-badge" }
                ]
                currentIndex: {
                    const idx = model.findIndex(item => item.value === Config.options.dock.indicatorStyle);
                    return idx !== -1 ? idx : 1;
                }
                onActivated: index => { Config.options.dock.indicatorStyle = model[index].value; }
            }
        }

        ConfigRow {
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            OptionalMaterialSymbol {
                icon: "animation"
                Layout.alignment: Qt.AlignVCenter
            }
            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 6
                text: Translation.tr("Launch animation")
                color: Appearance.colors.colOnSecondaryContainer
            }
            StyledComboBox {
                textRole: "displayName"
                Layout.fillWidth: false
                Layout.preferredWidth: 220 * Appearance.font.textGrowth
                model: [
                    { displayName: Translation.tr("None"), icon: "block", value: DockLaunchAnims.AnimType.None },
                    { displayName: Translation.tr("Bounce"), icon: "swap_vert", value: DockLaunchAnims.AnimType.Bounce },
                    { displayName: Translation.tr("Pulse"), icon: "open_in_new", value: DockLaunchAnims.AnimType.Pulse },
                    { displayName: Translation.tr("Pop"), icon: "adjust", value: DockLaunchAnims.AnimType.Pop },
                    { displayName: Translation.tr("Wobble"), icon: "360", value: DockLaunchAnims.AnimType.Wobble }
                ]
                currentIndex: {
                    const idx = model.findIndex(item => item.value === Config.options.dock.launchAnimation);
                    return idx !== -1 ? idx : 1;
                }
                onActivated: index => { Config.options.dock.launchAnimation = model[index].value; }
            }
        }

        ConfigRow {
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            OptionalMaterialSymbol {
                icon: "mouse"
                Layout.alignment: Qt.AlignVCenter
            }
            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 6
                text: Translation.tr("Hover animation")
                color: Appearance.colors.colOnSecondaryContainer
            }
            StyledComboBox {
                textRole: "displayName"
                Layout.fillWidth: false
                Layout.preferredWidth: 220 * Appearance.font.textGrowth
                model: [
                    { displayName: Translation.tr("None"), icon: "block", value: "off" },
                    { displayName: Translation.tr("Magnify"), icon: "zoom_in", value: "magnify" },
                    { displayName: Translation.tr("Glow"), icon: "blur_on", value: "glow" },
                    { displayName: Translation.tr("Bubble"), icon: "bubble_chart", value: "bubble" },
                ]
                currentIndex: {
                    const idx = model.findIndex(item => item.value === Config.options.dock.hoverEffect);
                    return idx !== -1 ? idx : 1; // fall back to magnify
                }
                onActivated: index => { Config.options.dock.hoverEffect = model[index].value; }
            }
        }

        ConfigRow {
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            OptionalMaterialSymbol {
                icon: "move_item"
                Layout.alignment: Qt.AlignVCenter
            }
            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 6
                text: Translation.tr("Move to workspace shows")
                color: Appearance.colors.colOnSecondaryContainer
            }
            StyledComboBox {
                textRole: "displayName"
                Layout.fillWidth: false
                Layout.preferredWidth: 220 * Appearance.font.textGrowth
                model: [
                    { displayName: Translation.tr("Workspace numbers"), icon: "tag", value: "numbers" },
                    { displayName: Translation.tr("Named workspaces"), icon: "label", value: "named" },
                    { displayName: Translation.tr("Both"), icon: "stacks", value: "both" }
                ]
                currentIndex: Math.max(0, model.findIndex(item => item.value === Config.options.dock.moveToWorkspaceShows))
                onActivated: index => Config.options.dock.moveToWorkspaceShows = model[index].value
            }
        }

        // The glow's strength is what that effect is chosen for, so it leads.
        ConfigSlider {
            visible: Appearance.sizes.dockHoverEffect === "glow"
            text: Translation.tr("Glow intensity")
            buttonIcon: "flare"
            stopIndicatorValues: [Appearance.sizes.dockGlowIntensityStock]
            from: 0
            to: 100
            value: Appearance.sizes.dockGlowIntensity
            onMoved: {
                const stepped = Math.round(value);
                if (stepped === Config.options.dock.glowIntensity)
                    return;
                Config.options.dock.glowIntensity = stepped;
            }
        }

        // How far the hovered icon grows. Each effect carries its own stock
        // and range: the wave has room to be dramatic, the glow's lift is an
        // accent and the track keeps it one.
        ConfigSlider {
            visible: ["magnify", "glow"].includes(Appearance.sizes.dockHoverEffect)
            text: Translation.tr("Magnify amount")
            buttonIcon: "zoom_in"
            stopIndicatorValues: [Appearance.sizes.dockHoverMagnifyStock]
            from: 0
            to: Appearance.sizes.dockHoverMagnifyMax
            value: Appearance.sizes.dockHoverMagnify
            onMoved: {
                const stepped = Math.round(value);
                const key = Config.options.dock.hoverEffect === "glow" ? "glowMagnify" : "hoverMagnify";
                if (stepped === Config.options.dock[key])
                    return;
                Config.options.dock[key] = stepped;
            }
        }

        ConfigRow {
            uniform: true
            ConfigSwitch {
                buttonIcon: "highlight_mouse_cursor"
                text: Translation.tr("Hover to reveal")
                checked: Config.options.dock.hoverToReveal
                onCheckedChanged: {
                    Config.options.dock.hoverToReveal = checked;
                }
            }
            ConfigSwitch {
                buttonIcon: "apps"
                text: Translation.tr("Show overview button")
                checked: Config.options.dock.showOverviewButton
                onCheckedChanged: {
                    Config.options.dock.showOverviewButton = checked;
                }
            }
        }

        ConfigRow {
            uniform: true
            ConfigSwitch {
                buttonIcon: "keep"
                text: Translation.tr("Pinned on startup")
                checked: Config.options.dock.pinnedOnStartup
                onCheckedChanged: {
                    Config.options.dock.pinnedOnStartup = checked;
                }
            }
            ConfigSwitch {
                buttonIcon: "keep"
                text: Translation.tr("Show pin button")
                checked: Config.options.dock.showPinButton
                onCheckedChanged: {
                    Config.options.dock.showPinButton = checked;
                }
            }
        }

        ConfigRow {
            uniform: true
            ConfigSwitch {
                buttonIcon: "colors"
                text: Translation.tr("Tint app icons")
                checked: Config.options.dock.monochromeIcons
                onCheckedChanged: {
                    Config.options.dock.monochromeIcons = checked;
                }
            }
            ConfigSwitch {
                buttonIcon: "splitscreen_left"
                text: Translation.tr("Icon separators")
                checked: Config.options.dock.showIconSeparators
                onCheckedChanged: Config.options.dock.showIconSeparators = checked
            }
        }

        ConfigRow {
            uniform: true
            Layout.fillWidth: true
            ConfigSwitch {
                buttonIcon: "volume_up"
                text: Translation.tr("Right-click volume control")
                checked: Config.options.dock.contextMenuVolume.enable
                onCheckedChanged: {
                    Config.options.dock.contextMenuVolume.enable = checked;
                }
                StyledToolTip {
                    text: Translation.tr("Shows a volume slider and mute toggle in the dock context menu for apps currently outputting audio.")
                }
            }

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                implicitHeight: groupingSelector.implicitHeight

                ConfigSelectionArray {
                    id: groupingSelector
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    enabled: Config.options.dock.contextMenuVolume.enable
                    opacity: enabled ? 1.0 : 0.4
                    Behavior on opacity { NumberAnimation { duration: 150 } }
                    currentValue: Config.options.dock.contextMenuVolume.grouping
                    onSelected: newValue => {
                        Config.options.dock.contextMenuVolume.grouping = newValue;
                    }
                    options: [
                        { displayName: Translation.tr("Per app"),    value: "perApp"    },
                        { displayName: Translation.tr("Per window"), value: "perStream" },
                    ]
                }
            }
        }
    }

    ContentSection {
        icon: "rounded_corner"
        title: Translation.tr("Shape")

        ContentSubsection {
            title: Translation.tr("Corner style")
            DockStyleChoices {}
        }

        ConfigSlider {
            text: Translation.tr("Icon size")
            stopIndicatorValues: [Appearance.sizes.dockIconDefault]
            buttonIcon: "apps"
            from: 16
            to: 64
            value: Appearance.sizes.dockIconSize
            // Whole pixels only. The raw slider value is continuous, so every
            // frame of a drag would otherwise re-decode every icon on the dock
            // at a new fractional size and recommit the layer-shell surface.
            onMoved: {
                const stepped = Math.round(value);
                if (stepped === Config.options.dock.iconSize)
                    return;
                Config.options.dock.iconSize = stepped;
            }
        }

        ConfigSlider {
            visible: Config.options.dock.showOverviewButton
            text: Translation.tr("Launcher icon size")
            buttonIcon: "apps"
            from: 0.4
            to: 3
            stopIndicatorValues: [1]
            value: Appearance.sizes.dockLauncherScale
            onMoved: {
                const stepped = Math.round(value * 20) / 20;
                const wanted = stepped === 1 ? -1 : stepped;
                if (wanted !== Config.options.dock.launcherScale) Config.options.dock.launcherScale = wanted;
            }
        }

        ConfigSlider {
            visible: Config.options.dock.showOverviewButton
            text: Translation.tr("Launcher dot spacing")
            buttonIcon: "space_bar"
            from: 0
            to: 0.4
            stopIndicatorValues: [Appearance.sizes.dockLauncherDotGapStock]
            value: Appearance.sizes.dockLauncherDotGap
            onMoved: {
                const stepped = Math.round(value * 200) / 200;
                const wanted = stepped === Appearance.sizes.dockLauncherDotGapStock ? -1 : stepped;
                if (wanted !== Config.options.dock.launcherDotGap) Config.options.dock.launcherDotGap = wanted;
            }
        }

        ConfigSlider {
            visible: Config.options.dock.cornerStyle === "float"
            text: Translation.tr("Screen-edge padding")
            buttonIcon: "padding"
            from: 0
            to: Appearance.sizes.dockEdgePaddingMax
            stopIndicatorValues: [Appearance.sizes.dockEdgePaddingStock]
            value: Config.options.dock.edgePadding >= 0
                ? Appearance.sizes.dockEdgeGap : Appearance.sizes.dockEdgePaddingStock
            onMoved: {
                const stepped = Math.round(value);
                const wanted = stepped === Appearance.sizes.dockEdgePaddingStock ? -1 : stepped;
                if (wanted !== Config.options.dock.edgePadding) Config.options.dock.edgePadding = wanted;
            }
        }

        ConfigSlider {
            text: Translation.tr("Top roundness")
            visible: Config.options.dock.cornerStyle !== "float" && Config.options.dock.cornerStyle !== "span"
            stopIndicatorValues: [Appearance.rounding.dockTopStock]
            buttonIcon: "border_top"
            from: 0
            to: Appearance.rounding.dockRoundMax
            value: Appearance.rounding.dockTop
            // A radius is whole pixels; a fractional one discards the cached
            // shadow texture and re-triangulates the corner shapes per frame.
            // Landing on the stop indicator hands the choice back to the corner
            // style rather than pinning the number it happens to show, which is
            // the only way back to a roundness that answers to the style.
            onMoved: {
                const stepped = Math.round(value);
                const wanted = stepped === Math.round(Appearance.rounding.dockTopStock)
                    ? -1 : stepped;
                if (wanted === Config.options.dock.topRadius)
                    return;
                Config.options.dock.topRadius = wanted;
            }
        }

        ConfigSlider {
            text: Translation.tr("Corner roundness")
            visible: Config.options.dock.cornerStyle !== "rect" && Config.options.dock.cornerStyle !== "span"
            stopIndicatorValues: [Appearance.rounding.dockCornerStock]
            buttonIcon: "rounded_corner"
            from: 0
            to: Appearance.rounding.dockFlareMax
            value: Appearance.rounding.dock
            onMoved: {
                const stepped = Math.round(value);
                const wanted = stepped === Math.round(Appearance.rounding.dockCornerStock)
                    ? -1 : stepped;
                if (wanted === Config.options.dock.radius)
                    return;
                Config.options.dock.radius = wanted;
            }
        }



        // Hug shows neither roundness, so what those two hold belongs to
        // the style it was last left for and is no reason to offer a reset.
        ConfigResetButton {
            visible: ((Config.options.dock.cornerStyle === "float" && Config.options.dock.edgePadding >= 0)
                || Config.options.dock.iconSize >= 0
                || Config.options.dock.launcherScale >= 0 || Config.options.dock.launcherDotGap >= 0
                || (Config.options.dock.cornerStyle !== "span"
                    && (Config.options.dock.radius >= 0 || Config.options.dock.topRadius >= 0)))
            Layout.leftMargin: 8
            Layout.topMargin: 2
            buttonText: Translation.tr("Reset to default shape")
            onClicked: {
                Config.options.dock.iconSize = -1
                Config.options.dock.launcherScale = -1
                Config.options.dock.launcherDotGap = -1
                Config.options.dock.edgePadding = -1
                Config.options.dock.radius = -1
                Config.options.dock.topRadius = -1
            }
        }
    }

    BackdropSection {
        surface: Config.options.dock
    }

    ContentSection {
        icon: "opacity"
        title: Translation.tr("Transparency")

        ConfigSwitch {
            buttonIcon: "background_replace"
            text: Translation.tr("Show background")
            checked: Config.options.dock.showBackground
            // A blur preset turns the background back on, so the switch goes back to following it.
            onCheckedChanged: {
                Config.options.dock.showBackground = checked;
                checked = Qt.binding(() => Config.options.dock.showBackground);
            }
        }

        ConfigSlider {
            text: Translation.tr("Background")
            visible: Appearance.sizes.dockShowBackground
            stopIndicatorValues: [Appearance.colors.dockStockAlpha]
            buttonIcon: "wallpaper"
            // The track stops where the dock stops being frosted rather than at
            // nothing, so every point along it answers the same way. Running it
            // to zero put a step partway down that no setting explains.
            from: Appearance.colors.surfaceOpacityFloor
            to: 1
            value: Math.max(Appearance.colors.surfaceOpacityFloor,
                Config.options.dock.backgroundOpacity < 0
                    ? Appearance.colors.dockStockAlpha : Config.options.dock.backgroundOpacity)
            onMoved: {
                if (Math.abs(value - Config.options.dock.backgroundOpacity) < 0.005)
                    return;
                Config.options.dock.backgroundOpacity = value;
            }
        }

        ConfigResetButton {
            visible: Config.options.dock.backgroundOpacity >= 0
            Layout.leftMargin: 8
            Layout.topMargin: 2
            buttonText: Translation.tr("Reset to default transparency")
            onClicked: Config.options.dock.backgroundOpacity = -1
        }
    }

    ContentSection {
        icon: "palette"
        title: Translation.tr("Colors")

        ColorField {
            text: Translation.tr("Dock background")
            allowEmpty: true
            buttonIcon: "wallpaper"
            // Edits the slot for the mode on screen; the other mode keeps its
            // own pick, or the palette where none was made.
            value: Appearance.colors.dockPick
            fallback: String(Appearance.colors.colLayer0)
            onEdited: newValue => {
                if (Appearance.m3colors.darkmode) Config.options.dock.backgroundColorDark = newValue
                else Config.options.dock.backgroundColorLight = newValue
            }
        }

        ColorField {
            visible: ["badge", "minimal-badge", "dashes-badge", "dots-badge"].includes(Config.options.dock.indicatorStyle)
            text: Translation.tr("Badge text")
            allowEmpty: true
            buttonIcon: "format_color_text"
            value: Appearance.colors.dockBadgeTextPick
            fallback: String(Appearance.m3colors.m3onPrimary)
            onEdited: newValue => {
                if (Appearance.m3colors.darkmode) Config.options.dock.badgeTextColorDark = newValue
                else Config.options.dock.badgeTextColorLight = newValue
            }
        }

        ColorField {
            visible: ["badge", "minimal-badge", "dashes-badge", "dots-badge"].includes(Config.options.dock.indicatorStyle)
            text: Translation.tr("Badge background")
            allowEmpty: true
            buttonIcon: "counter_2"
            value: Appearance.colors.dockBadgePick
            fallback: String(Appearance.colors.colPrimary)
            onEdited: newValue => {
                if (Appearance.m3colors.darkmode) Config.options.dock.badgeColorDark = newValue
                else Config.options.dock.badgeColorLight = newValue
            }
        }

        ColorField {
            visible: Appearance.sizes.dockHoverEffect === "glow"
            text: Translation.tr("Glow color")
            allowEmpty: true
            buttonIcon: "blur_on"
            value: Appearance.colors.dockGlowPick
            fallback: String(Appearance.m3colors.m3primaryFixed)
            onEdited: newValue => {
                if (Appearance.m3colors.darkmode) Config.options.dock.glowColorDark = newValue
                else Config.options.dock.glowColorLight = newValue
            }
        }

        ConfigResetButton {
            visible: Config.options.dock.backgroundColorDark !== ""
                || Config.options.dock.backgroundColorLight !== ""
                || Config.options.dock.badgeColorDark !== ""
                || Config.options.dock.badgeColorLight !== ""
                || Config.options.dock.badgeTextColorDark !== ""
                || Config.options.dock.badgeTextColorLight !== ""
                || Config.options.dock.glowColorDark !== ""
                || Config.options.dock.glowColorLight !== ""
            Layout.leftMargin: 8
            Layout.topMargin: 2
            buttonText: Translation.tr("Reset to default colors")
            onClicked: {
                Config.options.dock.backgroundColorDark = ""
                Config.options.dock.backgroundColorLight = ""
                Config.options.dock.badgeColorDark = ""
                Config.options.dock.badgeColorLight = ""
                Config.options.dock.badgeTextColorDark = ""
                Config.options.dock.badgeTextColorLight = ""
                Config.options.dock.glowColorDark = ""
                Config.options.dock.glowColorLight = ""
            }
        }

        SubtleNoticeBox {
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            Layout.topMargin: 4
            Layout.bottomMargin: 4
            text: Translation.tr("Dark mode and light mode each keep their own colors.")
        }
    }
}
