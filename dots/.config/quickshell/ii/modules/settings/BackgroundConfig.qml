import QtQuick
import QtQuick.Layouts
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.ii.background.transitions
import Quickshell
import Quickshell.Io
import qs.services.settings

ContentPage {
    id: backgroundRoot
    forceWidth: true

    // The rotation itself lives in the main shell, so asking for one now goes
    // over IPC rather than calling into this process's passive copy.
    Process { id: slideshowNextProc }

    ContentSection {
        icon: "transition_fade"
        title: Translation.tr("Wallpaper transition")

        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            Layout.topMargin: 8
            Layout.bottomMargin: 8
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                OptionalMaterialSymbol {
                    icon: "animation"
                    Layout.alignment: Qt.AlignVCenter
                }
                StyledText {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    Layout.leftMargin: 6
                    text: Translation.tr("How one wallpaper transitions to the next")
                    color: Appearance.colors.colOnSecondaryContainer
                }
            }
            WallpaperTransitionPreview {
                id: transitionPreview
                Layout.fillWidth: true
                Layout.maximumHeight: 220
                effect: Config.options.background.wallpaperTransition
                // Each animated frame repaints the whole window, so the loop rests while scrolled out of view.
                running: backgroundRoot.contentY < transitionPreview.mapToItem(backgroundRoot.contentItem, 0, transitionPreview.height).y
            }
            ConfigSelectionArray {
                Layout.fillWidth: true
                currentValue: Config.options.background.wallpaperTransition
                onSelected: newValue => {
                    Config.options.background.wallpaperTransition = newValue;
                }
                options: TransitionEffects.options
            }
        }
    }

    ContentSection {
        icon: "gallery_thumbnail"
        title: Translation.tr("Slideshow")

        ConfigSwitch {
            buttonIcon: "slideshow"
            text: Translation.tr("Change the wallpaper automatically")
            tooltipText: Translation.tr("Rotate through the wallpapers in the slideshow folder automatically")
            checked: Config.options.background.slideshow.enable
            onCheckedChanged: {
                Config.options.background.slideshow.enable = checked;
            }
        }

        ConfigRow {
            uniform: true
            ConfigSwitch {
                buttonIcon: "shuffle"
                text: Translation.tr("Shuffle")
                tooltipText: Translation.tr("Off, wallpapers follow the folder in name order.")
                checked: Config.options.background.slideshow.shuffle
                onCheckedChanged: {
                    Config.options.background.slideshow.shuffle = checked;
                }
            }
            ConfigSwitch {
                buttonIcon: "palette"
                text: Translation.tr("Recolor the desktop each time")
                tooltipText: Translation.tr("Change the UI color for each new wallpaper.")
                checked: Config.options.background.slideshow.recolor
                onCheckedChanged: {
                    Config.options.background.slideshow.recolor = checked;
                }
            }
        }

        ConfigRow {
            uniform: true
            ConfigSpinBox {
                id: intervalSpin
                icon: "timer"
                text: Translation.tr("Change every")
                suffix: Translation.tr(" min")
                from: WallpaperSlideshow.minimumInterval
                value: WallpaperSlideshow.intervalMinutes
                to: 720
                stepSize: 5
                // The service applies Recolor's floor itself, so only a step taken
                // here is stored; the floor alone must not overwrite a shorter choice.
                onValueChanged: {
                    if (value === Math.max(WallpaperSlideshow.minimumInterval, Config.options.background.slideshow.intervalMinutes)) return;
                    Config.options.background.slideshow.intervalMinutes = value;
                }
                // The spin box's own text handler assigns its value, which drops the binding
                // above. Resynced once `from` has moved too, or the old floor clamps it.
                function resync() { intervalSpin.value = WallpaperSlideshow.intervalMinutes }
                Connections {
                    target: WallpaperSlideshow
                    function onIntervalMinutesChanged() { Qt.callLater(intervalSpin.resync) }
                }
            }
            // Holds the right half open at its own size so the spin box keeps
            // the left half, with the button sitting at its natural width
            // against the far edge rather than stretched across the gap.
            Item {
                Layout.fillWidth: true
                implicitHeight: showNextButton.implicitHeight

                RippleButtonWithIcon {
                    id: showNextButton
                    anchors.right: parent.right
                    anchors.rightMargin: 0
                    anchors.verticalCenter: parent.verticalCenter
                    materialIcon: "skip_next"
                    mainText: Translation.tr("Show next")
                    enabled: Config.options.background.slideshow.enable
                    onClicked: {
                        slideshowNextProc.command = ["qs", "-c", "ii", "ipc", "call", "slideshow", "next"]
                        slideshowNextProc.running = false
                        slideshowNextProc.running = true
                    }
                }
            }
        }
    }

    ContentSection {
        icon: "sync_alt"
        title: Translation.tr("Wallpaper panning")

        ConfigSwitch {
            buttonIcon: "unfold_more_double"
            text: Translation.tr("Vertical")
            checked: Config.options.background.parallax.vertical
            onCheckedChanged: {
                Config.options.background.parallax.vertical = checked;
            }
        }

        ConfigRow {
            uniform: true
            ConfigSwitch {
                buttonIcon: "counter_1"
                text: Translation.tr("Depends on workspace")
                checked: Config.options.background.parallax.enableWorkspace
                onCheckedChanged: {
                    Config.options.background.parallax.enableWorkspace = checked;
                }
            }
            ConfigSwitch {
                buttonIcon: "side_navigation"
                text: Translation.tr("Depends on sidebars")
                checked: Config.options.background.parallax.enableSidebar
                onCheckedChanged: {
                    Config.options.background.parallax.enableSidebar = checked;
                }
            }
        }
        ConfigSpinBox {
            icon: "loupe"
            text: Translation.tr("Preferred wallpaper zoom (%)")
            value: Math.round(Config.options.background.parallax.workspaceZoom * 100)
            from: 10
            to: 200
            stepSize: 1
            onValueChanged: {
                Config.options.background.parallax.workspaceZoom = value / 100;
            }
        }
    }

    ContentSection {
        id: settingsClock
        icon: "clock_loader_40"
        title: Translation.tr("Widget: Clock")

        // The clock last picked here, desktop or locked, shows its settings and no other's,
        // so the locked clock can still be tuned while the desktop wears a different one.
        property string shownStyle: Config.options.background.widgets.clock.showOnlyWhenLocked
            ? Config.options.background.widgets.clock.styleLocked : Config.options.background.widgets.clock.style
        // A clock that is switched off is wearing no style, so the panels that dress one go with it.
        function stylePresent(styleName) {
            return Config.options.background.widgets.clock.enable && settingsClock.shownStyle === styleName;
        }

        readonly property bool digitalPresent: stylePresent("digital")
        readonly property bool cookiePresent: stylePresent("cookie")

        ConfigRow {
            Layout.fillWidth: true

            ConfigSwitch {
                Layout.fillWidth: false
                buttonIcon: "check"
                text: Translation.tr("Enable")
                checked: Config.options.background.widgets.clock.enable
                onCheckedChanged: {
                    Config.options.background.widgets.clock.enable = checked;
                }
            }
            Item {
                Layout.fillWidth: true
            }
            ConfigSelectionArray {
                Layout.fillWidth: false
                visible: Config.options.background.widgets.clock.enable
                currentValue: Config.options.background.widgets.clock.placementStrategy
                onSelected: newValue => {
                    Config.options.background.widgets.clock.placementStrategy = newValue;
                }
                options: [
                    {
                        displayName: Translation.tr("Draggable"),
                        icon: "drag_pan",
                        value: "free"
                    },
                    {
                        displayName: Translation.tr("Least busy"),
                        icon: "category",
                        value: "leastBusy"
                    },
                    {
                        displayName: Translation.tr("Most busy"),
                        icon: "shapes",
                        value: "mostBusy"
                    },
                ]
            }
        }

        ConfigSwitch {
            buttonIcon: "lock_clock"
            visible: Config.options.background.widgets.clock.enable
            text: Translation.tr("Show only when locked")
            checked: Config.options.background.widgets.clock.showOnlyWhenLocked
            onCheckedChanged: {
                Config.options.background.widgets.clock.showOnlyWhenLocked = checked;
                settingsClock.shownStyle = checked ? Config.options.background.widgets.clock.styleLocked : Config.options.background.widgets.clock.style;
            }
        }

        ConfigSwitch {
            buttonIcon: "layers"
            visible: Config.options.background.widgets.clock.enable
            enabled: !Config.options.background.widgets.clock.showOnlyWhenLocked
                && !Wallpapers.isVideoFile(Config.options.background.wallpaperPath)
            text: Translation.tr("Depth effect")
            tooltipText: Translation.tr("Lets what is in front in your wallpaper pass in front of the clock. The first time downloads about 75 MB. Not available with video wallpapers.")
            checked: Config.options.background.widgets.clock.depthEffect
            onCheckedChanged: {
                Config.options.background.widgets.clock.depthEffect = checked;
            }
        }

        ConfigRow {
            visible: Config.options.background.widgets.clock.enable
            ContentSubsection {
                visible: !Config.options.background.widgets.clock.showOnlyWhenLocked
                title: Translation.tr("Clock style")
                Layout.fillWidth: true
                ConfigSelectionArray {
                    currentValue: Config.options.background.widgets.clock.style
                    onSelected: newValue => {
                        Config.options.background.widgets.clock.style = newValue;
                        settingsClock.shownStyle = newValue;
                    }
                    options: [
                        {
                            displayName: Translation.tr("Digital"),
                            icon: "timer_10",
                            value: "digital"
                        },
                        {
                            displayName: Translation.tr("Cookie"),
                            icon: "cookie",
                            value: "cookie"
                        },
                        {
                            displayName: Translation.tr("Pixel"),
                            icon: "grid_on",
                            value: "pixel"
                        }
                    ]
                }
            }

            ContentSubsection {
                title: Translation.tr("Clock style (locked)")
                Layout.fillWidth: false
                ConfigSelectionArray {
                    currentValue: Config.options.background.widgets.clock.styleLocked
                    onSelected: newValue => {
                        Config.options.background.widgets.clock.styleLocked = newValue;
                        settingsClock.shownStyle = newValue;
                    }
                    options: [
                        {
                            displayName: Translation.tr("Digital"),
                            icon: "timer_10",
                            value: "digital"
                        },
                        {
                            displayName: Translation.tr("Cookie"),
                            icon: "cookie",
                            value: "cookie"
                        },
                        {
                            displayName: Translation.tr("Pixel"),
                            icon: "grid_on",
                            value: "pixel"
                        }
                    ]
                }
            }
        }

        Loader {
            Layout.fillWidth: true
            active: settingsClock.digitalPresent || settingsClock.cookiePresent || settingsClock.stylePresent("pixel")
            visible: active
            sourceComponent: settingsClock.digitalPresent ? digitalClockSettingsComponent
                : settingsClock.cookiePresent ? cookieClockSettingsComponent
                : settingsClock.stylePresent("pixel") ? pixelClockSettingsComponent : null
        }

        Component {
            id: digitalClockSettingsComponent
            ColumnLayout {
                spacing: 4
                ContentSubsection {
                    title: Translation.tr("Digital clock settings")
                    tooltip: Translation.tr("Font width and roundness settings are only available for some fonts like Google Sans Flex")

                    ConfigRow {
                        uniform: true
                        ConfigSwitch {
                            buttonIcon: "vertical_distribute"
                            text: Translation.tr("Vertical")
                            checked: Config.options.background.widgets.clock.digital.vertical
                            onCheckedChanged: {
                                Config.options.background.widgets.clock.digital.vertical = checked;
                            }
                        }
                        ConfigSwitch {
                            buttonIcon: "animation"
                            text: Translation.tr("Animate time change")
                            checked: Config.options.background.widgets.clock.digital.animateChange
                            onCheckedChanged: {
                                Config.options.background.widgets.clock.digital.animateChange = checked;
                            }
                        }
                    }

                    ConfigRow {
                        uniform: true

                        ConfigSwitch {
                            buttonIcon: "date_range"
                            text: Translation.tr("Show date")
                            checked: Config.options.background.widgets.clock.digital.showDate
                            onCheckedChanged: {
                                Config.options.background.widgets.clock.digital.showDate = checked;
                            }
                        }
                        ConfigSwitch {
                            buttonIcon: "activity_zone"
                            text: Translation.tr("Use adaptive alignment")
                            tooltipText: Translation.tr("Aligns the date and quote to left, center or right depending on its position on the screen.")
                            checked: Config.options.background.widgets.clock.digital.adaptiveAlignment
                            onCheckedChanged: {
                                Config.options.background.widgets.clock.digital.adaptiveAlignment = checked;
                            }
                        }
                    }

                    ColorField {
                        text: Translation.tr("Color")
                        allowEmpty: true
                        buttonIcon: "palette"
                        value: Config.options.background.widgets.clock.digital.color
                        fallback: String(Appearance.colors.colOnLayer0)
                        onEdited: newValue => {
                            Config.options.background.widgets.clock.digital.color = newValue;
                        }
                    }

                    ConfigResetButton {
                        visible: Config.options.background.widgets.clock.digital.color !== ""
                        Layout.leftMargin: 8
                        buttonText: Translation.tr("Use the default color")
                        onClicked: {
                            Config.options.background.widgets.clock.digital.color = "";
                        }
                    }

                    FontPicker {
                        value: Config.options.background.widgets.clock.digital.font.family
                        onFontSelected: family => {
                            Config.options.background.widgets.clock.digital.font.family = family;
                        }
                    }

                    ConfigSlider {
                        text: Translation.tr("Font weight")
                        value: Config.options.background.widgets.clock.digital.font.weight
                        usePercentTooltip: false
                        buttonIcon: "format_bold"
                        from: 1
                        to: 1000
                        stopIndicatorValues: [350]
                        onMoved: {
                            Config.options.background.widgets.clock.digital.font.weight = value;
                        }
                    }

                    ConfigSlider {
                        text: Translation.tr("Font size")
                        value: Config.options.background.widgets.clock.digital.font.size
                        usePercentTooltip: false
                        buttonIcon: "format_size"
                        from: 50
                        to: 700
                        stopIndicatorValues: [90]
                        onMoved: {
                            Config.options.background.widgets.clock.digital.font.size = value;
                        }
                    }

                    ConfigSlider {
                        text: Translation.tr("Font width")
                        value: Config.options.background.widgets.clock.digital.font.width
                        usePercentTooltip: false
                        buttonIcon: "fit_width"
                        from: 25
                        to: 125
                        stopIndicatorValues: [100]
                        onMoved: {
                            Config.options.background.widgets.clock.digital.font.width = value;
                        }
                    }
                    ConfigSlider {
                        text: Translation.tr("Font roundness")
                        value: Config.options.background.widgets.clock.digital.font.roundness
                        usePercentTooltip: false
                        buttonIcon: "line_curve"
                        from: 0
                        to: 100
                        onMoved: {
                            Config.options.background.widgets.clock.digital.font.roundness = value;
                        }
                    }
                }
            }
        }

        Component {
            id: cookieClockSettingsComponent
            ColumnLayout {
                spacing: 4
                ContentSubsection {
                    title: Translation.tr("Cookie clock settings")

                    ConfigSlider {
                        text: Translation.tr("Size")
                        buttonIcon: "format_size"
                        value: Config.options.background.widgets.clock.cookie.size
                        from: 0.5
                        to: 3
                        stopIndicatorValues: [1]
                        onMoved: {
                            Config.options.background.widgets.clock.cookie.size = Math.round(value * 20) / 20;
                        }
                    }

                    ConfigSwitch {
                        buttonIcon: "wand_stars"
                        text: Translation.tr("Auto styling with Gemini")
                        // Only the Yes policy allows online models; this sends the wallpaper to Gemini.
                        enabled: Config.options.policies.ai === 1
                        tooltipText: Config.options.policies.ai === 1 ? Translation.tr("Uses Gemini to categorize the wallpaper then picks a preset based on it.\nYou'll need to set Gemini API key on the left sidebar first.\nImages are downscaled for performance, but just to be safe,\ndo not select wallpapers with sensitive information.")
                            : Translation.tr("AI is set to No or Local only in Settings > Interface. Switch it to Yes to style the clock with Gemini.")
                        checked: Config.options.background.widgets.clock.cookie.aiStyling
                        onCheckedChanged: {
                            Config.options.background.widgets.clock.cookie.aiStyling = checked;
                        }
                    }

                    ConfigSwitch {
                        buttonIcon: "airwave"
                        text: Translation.tr("Use old sine wave cookie implementation")
                        tooltipText: Translation.tr("Looks a bit softer and more consistent with different number of sides,\nbut has less impressive morphing")
                        checked: Config.options.background.widgets.clock.cookie.useSineCookie
                        onCheckedChanged: {
                            Config.options.background.widgets.clock.cookie.useSineCookie = checked;
                        }
                    }

                    ConfigSpinBox {
                        icon: "add_triangle"
                        text: Translation.tr("Sides")
                        value: Config.options.background.widgets.clock.cookie.sides
                        from: 0
                        to: 40
                        stepSize: 1
                        onValueChanged: {
                            Config.options.background.widgets.clock.cookie.sides = value;
                        }
                    }

                    ConfigSwitch {
                        buttonIcon: "autoplay"
                        text: Translation.tr("Constantly rotate")
                        tooltipText: Translation.tr("Makes the clock always rotate. This is extremely expensive\n(expect 50% usage on Intel UHD Graphics) and thus impractical.")
                        checked: Config.options.background.widgets.clock.cookie.constantlyRotate
                        onCheckedChanged: {
                            Config.options.background.widgets.clock.cookie.constantlyRotate = checked;
                        }
                    }

                    ConfigRow {

                        ConfigSwitch {
                            enabled: Config.options.background.widgets.clock.cookie.dialNumberStyle === "dots" || Config.options.background.widgets.clock.cookie.dialNumberStyle === "full"
                            buttonIcon: "brightness_7"
                            text: Translation.tr("Hour marks")
                            tooltipText: Translation.tr("Can only be turned on using the 'Dots' or 'Full' dial style for aesthetic reasons")
                            checked: Config.options.background.widgets.clock.cookie.hourMarks
                            onCheckedChanged: {
                                Config.options.background.widgets.clock.cookie.hourMarks = checked;
                            }
                        }

                        ConfigSwitch {
                            enabled: Config.options.background.widgets.clock.cookie.dialNumberStyle !== "numbers"
                            buttonIcon: "timer_10"
                            text: Translation.tr("Digits in the middle")
                            tooltipText: Translation.tr("Can't be turned on when using 'Numbers' dial style for aesthetic reasons")
                            checked: Config.options.background.widgets.clock.cookie.timeIndicators
                            onCheckedChanged: {
                                Config.options.background.widgets.clock.cookie.timeIndicators = checked;
                            }
                        }
                    }
                }

                ContentSubsection {
                    title: Translation.tr("Dial style")
                    ConfigSelectionArray {
                        currentValue: Config.options.background.widgets.clock.cookie.dialNumberStyle
                        onSelected: newValue => {
                            Config.options.background.widgets.clock.cookie.dialNumberStyle = newValue;
                            if (newValue !== "dots" && newValue !== "full") {
                                Config.options.background.widgets.clock.cookie.hourMarks = false;
                            }
                            if (newValue === "numbers") {
                                Config.options.background.widgets.clock.cookie.timeIndicators = false;
                            }
                        }
                        options: [
                            {
                                displayName: "",
                                icon: "block",
                                value: "none"
                            },
                            {
                                displayName: Translation.tr("Dots"),
                                icon: "graph_6",
                                value: "dots"
                            },
                            {
                                displayName: Translation.tr("Full"),
                                icon: "history_toggle_off",
                                value: "full"
                            },
                            {
                                displayName: Translation.tr("Numbers"),
                                icon: "counter_1",
                                value: "numbers"
                            }
                        ]
                    }
                }

                ContentSubsection {
                    title: Translation.tr("Hour hand")
                    ConfigSelectionArray {
                        currentValue: Config.options.background.widgets.clock.cookie.hourHandStyle
                        onSelected: newValue => {
                            Config.options.background.widgets.clock.cookie.hourHandStyle = newValue;
                        }
                        options: [
                            {
                                displayName: "",
                                icon: "block",
                                value: "hide"
                            },
                            {
                                displayName: Translation.tr("Classic"),
                                icon: "radio",
                                value: "classic"
                            },
                            {
                                displayName: Translation.tr("Hollow"),
                                icon: "circle",
                                value: "hollow"
                            },
                            {
                                displayName: Translation.tr("Fill"),
                                icon: "eraser_size_5",
                                value: "fill"
                            },
                        ]
                    }
                }

                ContentSubsection {
                    title: Translation.tr("Minute hand")

                    ConfigSelectionArray {
                        currentValue: Config.options.background.widgets.clock.cookie.minuteHandStyle
                        onSelected: newValue => {
                            Config.options.background.widgets.clock.cookie.minuteHandStyle = newValue;
                        }
                        options: [
                            {
                                displayName: "",
                                icon: "block",
                                value: "hide"
                            },
                            {
                                displayName: Translation.tr("Classic"),
                                icon: "radio",
                                value: "classic"
                            },
                            {
                                displayName: Translation.tr("Thin"),
                                icon: "line_end",
                                value: "thin"
                            },
                            {
                                displayName: Translation.tr("Medium"),
                                icon: "eraser_size_2",
                                value: "medium"
                            },
                            {
                                displayName: Translation.tr("Bold"),
                                icon: "eraser_size_4",
                                value: "bold"
                            },
                        ]
                    }
                }

                ContentSubsection {
                    title: Translation.tr("Second hand")

                    ConfigSelectionArray {
                        currentValue: Config.options.background.widgets.clock.cookie.secondHandStyle
                        onSelected: newValue => {
                            Config.options.background.widgets.clock.cookie.secondHandStyle = newValue;
                        }
                        options: [
                            {
                                displayName: "",
                                icon: "block",
                                value: "hide"
                            },
                            {
                                displayName: Translation.tr("Classic"),
                                icon: "radio",
                                value: "classic"
                            },
                            {
                                displayName: Translation.tr("Line"),
                                icon: "line_end",
                                value: "line"
                            },
                            {
                                displayName: Translation.tr("Dot"),
                                icon: "adjust",
                                value: "dot"
                            },
                        ]
                    }
                }

                ContentSubsection {
                    title: Translation.tr("Date style")

                    ConfigSelectionArray {
                        currentValue: Config.options.background.widgets.clock.cookie.dateStyle
                        onSelected: newValue => {
                            Config.options.background.widgets.clock.cookie.dateStyle = newValue;
                        }
                        options: [
                            {
                                displayName: "",
                                icon: "block",
                                value: "hide"
                            },
                            {
                                displayName: Translation.tr("Bubble"),
                                icon: "bubble_chart",
                                value: "bubble"
                            },
                            {
                                displayName: Translation.tr("Border"),
                                icon: "rotate_right",
                                value: "border"
                            },
                            {
                                displayName: Translation.tr("Rect"),
                                icon: "rectangle",
                                value: "rect"
                            }
                        ]
                    }
                }
            }
        }

        Component {
            id: pixelClockSettingsComponent
            ColumnLayout {
                spacing: 4
                ContentSubsection {
                    title: Translation.tr("Pixel clock settings")

                    ConfigSlider {
                        text: Translation.tr("Size")
                        buttonIcon: "format_size"
                        value: Config.options.background.widgets.clock.pixel.size
                        from: 0.5
                        to: 3
                        stopIndicatorValues: [1]
                        onMoved: {
                            Config.options.background.widgets.clock.pixel.size = Math.round(value * 20) / 20;
                        }
                    }

                    ConfigSelectionArray {
                        currentValue: Config.options.background.widgets.clock.pixel.orientation
                        onSelected: newValue => {
                            Config.options.background.widgets.clock.pixel.orientation = newValue;
                        }
                        options: [
                            { displayName: Translation.tr("Vertical"),   icon: "swap_vert",  value: "vertical" },
                            { displayName: Translation.tr("Horizontal"), icon: "swap_horiz", value: "horizontal" }
                        ]
                    }

                    ColorField {
                        text: Translation.tr("Accent color")
                        allowEmpty: true
                        buttonIcon: "palette"
                        value: Config.options.background.widgets.clock.pixel.accent
                        fallback: String(Appearance.colors.colPrimary)
                        onEdited: newValue => {
                            Config.options.background.widgets.clock.pixel.accent = newValue;
                        }
                    }

                    ConfigResetButton {
                        visible: Config.options.background.widgets.clock.pixel.accent !== ""
                        Layout.leftMargin: 8
                        buttonText: Translation.tr("Use the default color")
                        onClicked: {
                            Config.options.background.widgets.clock.pixel.accent = "";
                        }
                    }
                }
            }
        }

        Loader {
            active: Config.options.background.widgets.clock.enable
            visible: active
            Layout.fillWidth: true
            Layout.topMargin: 4
            sourceComponent: ContentSubsection {
                title: Translation.tr("Quote")

                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        buttonIcon: "check"
                        text: Translation.tr("Enable")
                        checked: Config.options.background.widgets.clock.quote.enable
                        onCheckedChanged: {
                            Config.options.background.widgets.clock.quote.enable = checked;
                        }
                    }
                    // Only the cookie clock's quote is drawn in a font of its own to swap out.
                    ConfigSwitch {
                        visible: settingsClock.cookiePresent
                        buttonIcon: "font_download"
                        text: Translation.tr("Use the clock's font")
                        checked: Config.options.background.widgets.clock.quote.followClock
                        onCheckedChanged: {
                            Config.options.background.widgets.clock.quote.followClock = checked;
                        }
                    }
                }
                MaterialTextArea {
                    Layout.fillWidth: true
                    placeholderText: Translation.tr("Quote")
                    text: Config.options.background.widgets.clock.quote.text
                    wrapMode: TextEdit.Wrap
                    onTextChanged: {
                        Config.options.background.widgets.clock.quote.text = text;
                    }
                }
            }
        }
    }

    ContentSection {
        icon: "weather_mix"
        title: Translation.tr("Widget: Weather")

        ConfigRow {
            Layout.fillWidth: true

            ConfigSwitch {
                Layout.fillWidth: false
                buttonIcon: "check"
                text: Translation.tr("Enable")
                checked: Config.options.background.widgets.weather.enable
                onCheckedChanged: {
                    Config.options.background.widgets.weather.enable = checked;
                }
            }
            Item {
                Layout.fillWidth: true
            }
            ConfigSelectionArray {
                Layout.fillWidth: false
                currentValue: Config.options.background.widgets.weather.placementStrategy
                onSelected: newValue => {
                    Config.options.background.widgets.weather.placementStrategy = newValue;
                }
                options: [
                    {
                        displayName: Translation.tr("Draggable"),
                        icon: "drag_pan",
                        value: "free"
                    },
                    {
                        displayName: Translation.tr("Least busy"),
                        icon: "category",
                        value: "leastBusy"
                    },
                    {
                        displayName: Translation.tr("Most busy"),
                        icon: "shapes",
                        value: "mostBusy"
                    },
                ]
            }
        }

        Loader {
            active: Config.options.background.widgets.weather.enable
            visible: active
            Layout.fillWidth: true
            sourceComponent: ColumnLayout {
                spacing: 4
                ConfigSlider {
                    text: Translation.tr("Size")
                    buttonIcon: "format_size"
                    value: Config.options.background.widgets.weather.size
                    from: 0.5
                    to: 3
                    stopIndicatorValues: [1]
                    onMoved: {
                        Config.options.background.widgets.weather.size = Math.round(value * 20) / 20;
                    }
                }

                ColorField {
                    text: Translation.tr("Accent color")
                    allowEmpty: true
                    buttonIcon: "palette"
                    value: Config.options.background.widgets.weather.accent
                    fallback: String(Appearance.colors.colPrimary)
                    onEdited: newValue => {
                        Config.options.background.widgets.weather.accent = newValue;
                    }
                }

                ConfigResetButton {
                    visible: Config.options.background.widgets.weather.accent !== ""
                    Layout.leftMargin: 8
                    buttonText: Translation.tr("Use the default color")
                    onClicked: {
                        Config.options.background.widgets.weather.accent = "";
                    }
                }
            }
        }
    }

    ContentSection {
        icon: "widgets"
        title: Translation.tr("More widgets")

        ConfigSwitch {
            buttonIcon: "lock"
            text: Translation.tr("Lock widget positions")
            tooltipText: Translation.tr("Draggable widgets stay where they are, and their resize handles hide.")
            checked: Config.options.background.widgetsLocked
            onCheckedChanged: {
                Config.options.background.widgetsLocked = checked;
            }
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            columns: 3
            rowSpacing: 8
            columnSpacing: 8
            Repeater {
                model: [
                    { key: "media",       icon: "music_note",     name: Translation.tr("Media player") },
                    { key: "calendar",    icon: "calendar_month", name: Translation.tr("Calendar") },
                    { key: "worldClock",  icon: "public",         name: Translation.tr("World clock") },
                    { key: "notes",       icon: "note_stack_add", name: Translation.tr("Notes") },
                    { key: "todo",        icon: "add_task",       name: Translation.tr("To do") },
                    { key: "timers",      icon: "timer",          name: Translation.tr("Timers") },
                    { key: "resources",   icon: "memory",         name: Translation.tr("Resources") },
                    { key: "visualizer",  icon: "graphic_eq",     name: Translation.tr("Visualizer") },
                    { key: "customImage", icon: "image",          name: Translation.tr("Picture") }
                ]
                delegate: Rectangle {
                    id: widgetCard
                    required property var modelData
                    readonly property bool on: Config.options.background.widgets[modelData.key].enable
                    Layout.fillWidth: true
                    Layout.preferredHeight: 96
                    radius: Appearance.rounding.normal
                    color: Appearance.colors.colLayer1
                    border.width: 1
                    border.color: Appearance.colors.colLayer0Border
                    ColumnLayout {
                        anchors {
                            top: parent.top
                            left: parent.left
                            right: parent.right
                            margins: 12
                        }
                        spacing: 0
                        RowLayout {
                            Layout.fillWidth: true
                            MaterialSymbol {
                                text: widgetCard.modelData.icon
                                iconSize: Appearance.font.pixelSize.normal + 5
                                color: Appearance.colors.colPrimary
                            }
                            Item { Layout.fillWidth: true }
                            ConfigSwitch {
                                Layout.fillWidth: false
                                checked: widgetCard.on
                                onCheckedChanged: {
                                    Config.options.background.widgets[widgetCard.modelData.key].enable = checked;
                                }
                            }
                        }
                        StyledText {
                            text: widgetCard.modelData.name
                            font.pixelSize: Appearance.font.pixelSize.normal
                            color: Appearance.colors.colOnLayer1
                        }
                        StyledText {
                            text: widgetCard.on ? Translation.tr("On") : Translation.tr("Off")
                            font.pixelSize: Appearance.font.pixelSize.small
                            color: Appearance.colors.colSubtext
                        }
                    }
                }
            }
        }

        Loader {
            active: Config.options.background.widgets.media.enable
            visible: active
            Layout.fillWidth: true
            Layout.topMargin: 4
            sourceComponent: ContentSubsection {
                title: Translation.tr("Media player")

                ConfigSwitch {
                    buttonIcon: "lyrics"
                    text: Translation.tr("Lyrics")
                    checked: Config.options.background.widgets.media.showLyrics
                    onCheckedChanged: Config.options.background.widgets.media.showLyrics = checked
                }
            }
        }

        Loader {
            active: Config.options.background.widgets.customImage.enable
            visible: active
            Layout.fillWidth: true
            Layout.topMargin: 4
            sourceComponent: ContentSubsection {
                title: Translation.tr("Picture")
                ConfigSpinBox {
                    icon: "photo_size_select_large"
                    text: Translation.tr("Size")
                    value: Config.options.background.widgets.customImage.size
                    from: 80
                    to: 800
                    stepSize: 10
                    onValueChanged: {
                        Config.options.background.widgets.customImage.size = value;
                    }
                }
                ConfigSelectionShapeArray {
                    currentValue: Config.options.background.widgets.customImage.shape
                    shapeColor: Appearance.colors.colPrimary
                    backgroundColor: Appearance.colors.colPrimaryContainer
                    options: [
                        "Circle", "Square", "Slanted", "Arch", "Arrow", "SemiCircle", "Oval", "Pill",
                        "Triangle", "Diamond", "ClamShell", "Pentagon", "Gem", "Sunny", "VerySunny",
                        "Cookie4Sided", "Cookie6Sided", "Cookie7Sided", "Cookie9Sided", "Cookie12Sided",
                        "Ghostish", "Clover4Leaf", "Clover8Leaf", "Burst", "SoftBurst", "Flower",
                        "Puffy", "PuffyDiamond", "PixelCircle", "Bun", "Heart"
                    ]
                    onSelected: newValue => {
                        Config.options.background.widgets.customImage.shape = newValue;
                    }
                }
                StyledText {
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    text: Translation.tr("Drop an image onto the widget to set the picture.")
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colSubtext
                    wrapMode: Text.WordWrap
                }
            }
        }

        Loader {
            active: Config.options.background.widgets.worldClock.enable
            visible: active
            Layout.fillWidth: true
            Layout.topMargin: 4
            sourceComponent: ContentSubsection {
                title: Translation.tr("World clock")
                ConfigSpinBox {
                    icon: "schedule"
                    text: Translation.tr("Clocks")
                    value: Config.options.background.widgets.worldClock.clockCount
                    from: 1
                    to: WorldClock.maxClocks
                    stepSize: 1
                    onValueChanged: {
                        Config.options.background.widgets.worldClock.clockCount = value;
                    }
                }
                StyledText {
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    text: Translation.tr("Pick each city on the widget itself.")
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colSubtext
                    wrapMode: Text.WordWrap
                }
            }
        }

        Loader {
            active: Config.options.background.widgets.resources.enable || Config.options.background.widgets.timers.enable
            visible: active
            Layout.fillWidth: true
            Layout.topMargin: 4
            sourceComponent: ContentSubsection {
                title: Translation.tr("Layout")
                ConfigRow {
                    uniform: true
                    ConfigSwitch {
                        visible: Config.options.background.widgets.resources.enable
                        buttonIcon: "memory"
                        text: Translation.tr("Resources stacked vertically")
                        checked: Config.options.background.widgets.resources.vertical
                        onCheckedChanged: {
                            Config.options.background.widgets.resources.vertical = checked;
                        }
                    }
                    ConfigSwitch {
                        visible: Config.options.background.widgets.timers.enable
                        buttonIcon: "timer"
                        text: Translation.tr("Timers stacked vertically")
                        checked: Config.options.background.widgets.timers.vertical
                        onCheckedChanged: {
                            Config.options.background.widgets.timers.vertical = checked;
                        }
                    }
                }
            }
        }
    }

    ContentSection {
        icon: "blur_on"
        title: Translation.tr("Widget appearance")

        TransparencyOffNotice {}

        ConfigRow {
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            enabled: Appearance.transparencyOn
            opacity: enabled ? 1 : 0.5
            OptionalMaterialSymbol {
                icon: "auto_awesome"
                Layout.alignment: Qt.AlignVCenter
            }
            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 6
                text: Translation.tr("Blur preset")
                color: Appearance.colors.colOnSecondaryContainer
            }
            StyledComboBox {
                textRole: "displayName"
                Layout.fillWidth: false
                Layout.preferredWidth: 240 * Appearance.font.textGrowth
                model: [
                    { displayName: Translation.tr("Follow UI blur preset"), icon: "link", value: "follow" },
                    { displayName: Translation.tr("Solid"), icon: "rectangle", value: "solid" },
                    { displayName: Translation.tr("Frost"), icon: "ac_unit", value: "frost" },
                    { displayName: Translation.tr("Glass"), icon: "window", value: "glass" },
                    { displayName: Translation.tr("Blur"), icon: "blur_on", value: "blur" }
                ]
                currentIndex: Math.max(0, model.findIndex(item => item.value === Config.options.background.widgets.blur.style))
                onActivated: index => Config.options.background.widgets.blur.style = model[index].value
                // A video wallpaper is drawn below the shell by another process, so
                // a card has nothing here to sample.
                StyledToolTip {
                    text: Wallpapers.isVideoFile(Config.options.background.wallpaperPath)
                        ? Translation.tr("Widgets show as Solid while a video wallpaper is set")
                        : Translation.tr("Every widget that is on blurs the wallpaper behind it on its own, so older graphics may prefer Solid.")
                }
            }
        }

        Loader {
            active: Config.options.background.widgets.blur.style === "blur"
            visible: active
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            sourceComponent: ConfigSlider {
                enabled: Appearance.transparencyOn
                text: Translation.tr("Blur amount")
                value: Config.options.background.widgets.blur.radius
                usePercentTooltip: false
                buttonIcon: "deblur"
                from: 4
                to: 48
                stopIndicatorValues: [24]
                onMoved: {
                    Config.options.background.widgets.blur.radius = value;
                }
            }
        }
    }
}
