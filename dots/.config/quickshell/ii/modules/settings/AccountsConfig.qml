import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Io
import qs.services.core
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import "session-cache.js" as SessionCache

ContentPage {
    id: root
    forceWidth: true

    readonly property var _cachedState: SessionCache.getAccountsState()
    property var accounts: _cachedState ? _cachedState.accounts : []
    property string _accountsJson: _cachedState ? _cachedState.accountsJson : ""
    property string currentUser: Quickshell.env("USER") ?? ""
    readonly property string passwordScript: `${FileUtils.trimFileProtocol(Directories.scriptPath)}/keyring/change_password.sh`
    property string statusMessage: ""
    // Closing the window would end the script between the password and the login keyring.
    property bool changingOwnPassword: false
    readonly property bool holdsWindow: root.changingOwnPassword
    // Set by the window when it refused to leave this page.
    property bool leaveRefused: false
    onLeaveRefusedChanged: if (leaveRefused) root.showStatus(Translation.tr("Still working. Leaving this page now could cut it short, so wait until it finishes."), false)
    // Provisioning a home runs a font cache rebuild and a pile of xdg-mime
    // calls, which outlasts the banner's own four-second timeout, so the
    // banner is held open for as long as something is actually working.
    readonly property bool busy: createAccountProc.running || adminProc.running || repairProc.running || root.leaveRefused
    // The clear timer can fire mid-run, which would otherwise leave the last
    // message pinned forever, so it is restarted the moment work finishes.
    onBusyChanged: if (!busy) statusClearTimer.restart()
    property bool statusIsError: false
    // user-manager comes with the root half of an update, after the dotfiles
    // that bring this page, and a command that cannot start never reports
    // back, so without this check the page would sit empty and say nothing.
    property bool helperMissing: _cachedState ? _cachedState.helperMissing : false
    // Holds "No accounts found" back until the first list has answered.
    property bool listed: _cachedState !== null
    // change-own-password arrives the same way. Until it has, your own
    // password goes through user-manager, behind an administrator.
    property bool ownPasswordHelper: _cachedState ? _cachedState.ownPasswordHelper : false
    // Off with an older user-manager, which has no autologin-status to answer.
    property bool autologinAvailable: _cachedState ? _cachedState.autologinAvailable : false
    property bool autologinLoaded: _cachedState !== null
    property string autologinUser: _cachedState ? _cachedState.autologinUser : ""
    property string gamingBootUser: _cachedState ? _cachedState.gamingBootUser : ""
    readonly property string autologinTip: root.autologinAvailable
        ? Translation.tr("Apps that keep saved passwords may ask for this account's password after it starts.")
        : Translation.tr("Automatic login isn't available on your PC. It needs Mainstream's login screen and Gaming Mode.")

    function _saveCache() {
        SessionCache.setAccountsState({
            accounts: root.accounts,
            accountsJson: root._accountsJson,
            helperMissing: root.helperMissing,
            ownPasswordHelper: root.ownPasswordHelper,
            autologinAvailable: root.autologinAvailable,
            autologinUser: root.autologinUser,
            gamingBootUser: root.gamingBootUser
        })
    }

    function _applyAccountList(rawText) {
        let parsed = []
        try { parsed = JSON.parse(rawText) } catch (e) {
            root.showStatus(Translation.tr("Could not read the account list."), true)
            return false
        }
        parsed = parsed.map(a => Object.assign({}, a, { isCurrent: a.name === root.currentUser }))
        parsed.sort((a, b) => a.isCurrent ? -1 : (b.isCurrent ? 1 : a.name.localeCompare(b.name)))
        const serialized = JSON.stringify(parsed)
        if (serialized !== root._accountsJson) {
            root._accountsJson = serialized
            root.accounts = parsed
        }
        return true
    }

    Component.onCompleted: {
        if (root.currentUser.length > 0)
            accountsProbe.running = true
        else
            currentUserProc.running = true
    }

    // Setting running on a check or list in flight lets it finish, then runs
    // it again. Stopping it first would report the SIGTERM as a failure.
    function refresh() {
        accountsProbe.running = true
    }

    // Single combined probe (helper presence + account list + autologin status)
    // so initial load lands in one pass and revisits refresh silently without
    // rebuilding unchanged cards.
    Process {
        id: accountsProbe
        command: ["sh", "-c",
            "if [ ! -x /usr/local/bin/user-manager ]; then echo '@@MISSING@@'; exit 0; fi; " +
            "if [ -x /usr/local/bin/change-own-password ]; then echo '@@OWNPW=1@@'; else echo '@@OWNPW=0@@'; fi; " +
            "echo '@@LIST@@'; " +
            "err_file=$(mktemp); " +
            "/usr/local/bin/user-manager list 2>\"$err_file\"; rc=$?; " +
            "printf '\\n@@LIST_RC=%s@@\\n' \"$rc\"; " +
            "if [ \"$rc\" -ne 0 ]; then echo '@@LIST_ERR@@'; cat \"$err_file\"; fi; " +
            "rm -f \"$err_file\"; " +
            "echo '@@AUTOLOGIN@@'; " +
            "/usr/local/bin/user-manager autologin-status 2>/dev/null || true"
        ]
        stdout: StdioCollector { id: probeOut }
        onExited: {
            const raw = probeOut.text
            if (raw.indexOf("@@MISSING@@") !== -1) {
                root.helperMissing = true
                root.ownPasswordHelper = false
                root.accounts = []
                root._accountsJson = "[]"
                root.listed = true
                root.autologinAvailable = false
                root.autologinUser = ""
                root.gamingBootUser = ""
                root.autologinLoaded = true
                root._saveCache()
                return
            }
            root.helperMissing = false
            root.ownPasswordHelper = raw.indexOf("@@OWNPW=1@@") !== -1
            root.listed = true

            const listIdx = raw.indexOf("@@LIST@@\n")
            const rcMatch = raw.match(/\n@@LIST_RC=(\d+)@@\n/)
            const autoIdx = raw.indexOf("@@AUTOLOGIN@@\n")
            const listRc = rcMatch ? parseInt(rcMatch[1], 10) : 1

            if (listRc !== 0) {
                const errIdx = raw.indexOf("@@LIST_ERR@@\n")
                const errEnd = autoIdx > errIdx ? autoIdx : raw.length
                const errText = errIdx >= 0 ? raw.slice(errIdx + 13, errEnd).trim() : ""
                root.showStatus(Translation.tr("Could not load accounts: ") + errText, true)
            } else if (listIdx >= 0 && rcMatch) {
                const listJson = raw.slice(listIdx + 9, rcMatch.index)
                root._applyAccountList(listJson)
            }

            let status = { available: false, user: "", bootUser: "" }
            if (autoIdx >= 0) {
                const autoJson = raw.slice(autoIdx + 14).trim()
                if (autoJson.length > 0) {
                    try { status = JSON.parse(autoJson) } catch (e) {}
                }
            }
            root.autologinAvailable = !!status.available
            root.autologinUser = status.user ?? ""
            root.gamingBootUser = status.bootUser ?? ""
            root.autologinLoaded = true
            root._saveCache()
        }
    }

    // What a switch for this account does, said beside it because the choice
    // gives up the password at startup and can take the setting from someone else.
    function autologinNote(name) {
        const notes = [Translation.tr("When this computer starts, it opens this account without asking for a password.")]
        if (root.autologinUser.length > 0 && root.autologinUser !== name)
            notes.push(Translation.tr("Only one account can do this, so this turns it off for %1.").arg(root.autologinUser))
        if (root.gamingBootUser.length > 0)
            notes.push(Translation.tr("This computer starts in Gaming Mode as %1 without a password, whichever account is set here. Gaming Mode Setup changes that.").arg(root.gamingBootUser))
        return notes.join(" ")
    }

    // The helper writes "ERROR: <reason>" to stderr before it exits, and that
    // reason is the only thing that distinguishes a taken login name from a
    // refused password.
    //
    // The LAST such line is the one that ended the run: the provisioning
    // library logs to the same stream, so an earlier warning would otherwise
    // win.
    function helperError(raw) {
        const all = String(raw ?? "").match(/ERROR:\s*([^\n]+)/g)
        if (!all || all.length === 0) return ""
        return all[all.length - 1].replace(/^ERROR:\s*/, "").trim()
    }

    // The reason is shown beside the translated sentence rather than in place
    // of it, because it comes back in English whatever the locale.
    function helperReason(raw, fallback) {
        const last = root.helperError(raw)
        return last.length > 0 ? fallback + " (" + last + ")" : fallback
    }

    // A dismissed or failed password prompt is pkexec's own exit, with no
    // helper reason behind it.
    function failure(code, raw, fallback) {
        return HelperUtils.pkexecRefusal(code) || root.helperReason(raw, fallback)
    }

    // What a password change didn't cover, from the lines change_password.sh
    // and user-manager print.
    function passwordNotes(raw) {
        const notes = []
        if (raw.includes("keyring=kept"))
            notes.push(Translation.tr("Your saved passwords are locked with a different password, so it wasn't changed."))
        if (raw.includes("keyring=failed"))
            notes.push(Translation.tr("Mainstream couldn't update your saved passwords, so apps will still ask for your old password to unlock them."))
        if (raw.includes("root=changed"))
            notes.push(Translation.tr("The root account used the same password, so Mainstream updated it too."))
        if (raw.includes("root=kept"))
            notes.push(Translation.tr("The root account uses a different password, so it wasn't changed."))
        if (raw.includes("root=failed"))
            notes.push(Translation.tr("Mainstream couldn't change the root account's password. It's still set to the old one."))
        return notes
    }

    // useradd and usermod refuse a colon, the passwd field separator, and the
    // account list keeps only what comes before the first comma.
    function fullNameProblem(name) {
        return /[:,]/.test(name) ? Translation.tr("A full name can't contain a colon or a comma.") : ""
    }

    // What still stops Create, or "". One copy for the hint under the form
    // and for the button, so the two cannot disagree.
    function createProblem() {
        const login = newUserField.text.trim()
        if (login.length === 0) return Translation.tr("Choose a login name to continue.")
        if (login.includes(" ")) return Translation.tr("A login name cannot contain spaces.")
        if (!/^[a-z_][a-z0-9_-]*$/.test(login)) return Translation.tr("A login name can use lowercase letters, digits, dashes and underscores, and cannot start with a digit.")
        if (login.length > 31) return Translation.tr("That login name is too long.")
        const nameProblem = root.fullNameProblem(fullNameField.text)
        if (nameProblem.length > 0) return nameProblem
        if (newUserPassField.text.length === 0) return Translation.tr("Set a password so they can sign in.")
        return ""
    }

    function showStatus(msg, isError) {
        root.statusMessage = msg
        root.statusIsError = isError
        statusClearTimer.restart()
    }

    Timer {
        id: statusClearTimer
        interval: Math.max(4000, root.statusMessage.length * 60)
        running: false
        onTriggered: if (!root.busy) root.statusMessage = ""
    }

    Process {
        id: currentUserProc
        command: ["id", "-un"]
        stdout: StdioCollector { id: currentUserOut }
        onExited: {
            root.currentUser = currentUserOut.text.trim()
            accountsProbe.running = true
        }
    }

    Process {
        id: accountListProc
        // The helper knows what the passwd file alone cannot say: whether an
        // account is an administrator. Same command the create path uses, so
        // the list can never describe accounts by different rules than the
        // ones that made them.
        command: ["/usr/local/bin/user-manager", "list"]
        stdout: StdioCollector { id: listOut }
        stderr: StdioCollector { id: listErr }
        onExited: (code) => {
            root.listed = true
            if (code !== 0) {
                root.showStatus(Translation.tr("Could not load accounts: ") + listErr.text.trim(), true)
                return
            }
            if (root._applyAccountList(listOut.text))
                root._saveCache()
        }
    }

    // An action pill on an account card. A selected one shows its form is open.
    component CardAction: RippleButton {
        id: pill
        property string symbol
        property string label
        property bool selected: false
        property color selectedColor: Appearance.colors.colPrimary
        property color selectedHoverColor: Appearance.colors.colPrimaryHover
        property color selectedTextColor: Appearance.colors.colOnPrimary
        property color textColor: Appearance.colors.colOnLayer2
        readonly property color contentColor: selected ? selectedTextColor : textColor
        implicitWidth: pillContent.implicitWidth + 28
        implicitHeight: 34
        buttonRadius: Appearance.rounding.full
        colBackground: selected ? selectedColor : Appearance.colors.colLayer2
        colBackgroundHover: selected ? selectedHoverColor : Appearance.colors.colLayer2Hover
        contentItem: ButtonContentRow {
            id: pillContent
            spacing: 5
            MaterialSymbol {
                text: pill.symbol
                iconSize: 14
                color: pill.contentColor
            }
            StyledText {
                text: pill.label
                font.pixelSize: Appearance.font.pixelSize.small
                color: pill.contentColor
            }
        }
    }

    // ── Account card ──────────────────────────────────────────────────────────
    component AccountItem: Rectangle {
        id: accountCard
        required property var account

        property bool expanded: false
        property int avatarVersion: SessionCache.getAvatarVersion(account.name)
        // "password", "name", "remove" or "": one form open at a time.
        property string openForm: ""
        // settings.qml reads these two to hold a restart over typed input.
        readonly property bool showChangePassword: openForm === "password"
        readonly property bool showChangeName: openForm === "name"
        readonly property bool showRemove: openForm === "remove"
        property bool working: actionProc.running || imageApplyProc.running

        function toggleForm(form) {
            accountCard.openForm = accountCard.openForm === form ? "" : form
        }

        Layout.fillWidth: true
        implicitHeight: itemColumn.implicitHeight + 24
        radius: Appearance.rounding.normal
        color: account.isCurrent
            ? Qt.rgba(Appearance.colors.colPrimary.r, Appearance.colors.colPrimary.g, Appearance.colors.colPrimary.b, 0.08)
            : (hoverArea.containsMouse ? Appearance.colors.colLayer2Hover : Appearance.colors.colLayer2)

        Behavior on implicitHeight { animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this) }
        Behavior on color          { animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this) }

        MouseArea {
            id: hoverArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                accountCard.expanded = !accountCard.expanded
                accountCard.openForm = ""
            }
        }

        Process {
            id: actionProc
            property string pendingPassword: ""
            stdout: StdioCollector { id: actionOut }
            stderr: StdioCollector { id: actionErr }
            // A password handed over as an argument is readable in ps by
            // anyone on the machine for as long as the command runs, so it
            // goes down stdin instead. stdinEnabled must be on before running
            // flips, or the write lands after the helper has already read.
            Component.onDestruction: if (running && accountCard.account.isCurrent) root.changingOwnPassword = false
            onRunningChanged: {
                if (running && pendingPassword.length > 0) {
                    write(pendingPassword + "\n")
                    pendingPassword = ""
                    stdinEnabled = false
                }
                if (!running && accountCard.account.isCurrent) root.changingOwnPassword = root.leaveRefused = false
            }
            onExited: (code) => {
                if (code === 0) {
                    root.showStatus([Translation.tr("Done! Changes have been saved.")]
                        .concat(root.passwordNotes(actionOut.text)).join(" "), false)
                    accountCard.openForm = ""
                    root.refresh()
                    accountCard.expanded = false
                } else if (root.helperError(actionErr.text) === "the current password is not correct") {
                    // user-manager exits 22 for every refusal, so its reason is
                    // the only thing that tells a mistyped password apart.
                    root.showStatus(Translation.tr("Incorrect password"), true)
                } else {
                    root.showStatus(root.failure(code, actionErr.text,
                        Translation.tr("Something went wrong. Please try again.")), true)
                }
            }
        }


        Process {
            id: autologinProc
            property bool wantOn: false
            stderr: StdioCollector { id: autologinErr }
            onExited: (code) => {
                if (code === 0) {
                    root.showStatus(Translation.tr("Done! Changes have been saved."), false)
                    // Set now so the switch doesn't swing back until the status
                    // read below answers. The helper keeps one account at most.
                    root.autologinUser = autologinProc.wantOn ? account.name : ""
                } else {
                    root.showStatus(root.failure(code, autologinErr.text,
                        Translation.tr("Could not change automatic login.")), true)
                }
                // The click moved the switch, so it goes back to saying what the machine does.
                if (expandedLoader.item)
                    expandedLoader.item.resetAutologinSwitch()
                root.refresh()
            }
        }

        Process {
            id: imagePickerProc
            stdout: StdioCollector { id: imagePickerOut }
            onExited: (code) => {
                // zenity ends the path with one newline; a name can end in a space.
                const src = imagePickerOut.text.replace(/\n$/, "")
                if (code !== 0 || src.length === 0) return
                imageApplyProc.command = ["pkexec", "/usr/local/bin/user-manager",
                    "set-avatar", account.name, src]
                imageApplyProc.running = true
            }
        }

        Process {
            id: imageApplyProc
            // The helper reports the edge length it settled on, so the status
            // line can say when a picture is smaller than the login screen will
            // draw it instead of letting the result be a surprise at logout.
            stdout: StdioCollector { id: imageApplyOut }
            stderr: StdioCollector { id: imageApplyErr }
            onExited: (code) => {
                if (code === 0) {
                    const edge = parseInt(imageApplyOut.text.trim(), 10)
                    if (edge > 0 && edge < 512)
                        root.showStatus(Translation.tr("Login image updated. At %1 pixels it may look soft on the login screen.").arg(edge), false)
                    else
                        root.showStatus(Translation.tr("Login image updated!"), false)
                    accountCard.avatarVersion = SessionCache.bumpAvatarVersion(account.name)
                } else {
                    root.showStatus(root.failure(code, imageApplyErr.text,
                        Translation.tr("Could not update the login image.")), true)
                }
            }
        }

        function pickAndApplyLoginImage() {
            imagePickerProc.command = ["zenity", "--file-selection",
                "--filename=" + FileUtils.trimFileProtocol(Directories.home) + "/",
                "--file-filter=Image Files | *.png *.jpg *.jpeg *.webp *.bmp",
                "--title=" + Translation.tr("Choose login image")]
            imagePickerProc.running = true
        }

        ColumnLayout {
            id: itemColumn
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
            spacing: 10

            // ── Card header ───────────────────────────────────────────────────
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    id: avatarCircle
                    implicitWidth: 38; implicitHeight: 38
                    radius: 19
                    color: account.isCurrent ? Appearance.colors.colPrimary : Appearance.colors.colLayer3
                    layer.enabled: faceImage.status === Image.Ready
                    layer.effect: OpacityMask {
                        maskSource: Rectangle {
                            width: avatarCircle.width
                            height: avatarCircle.height
                            radius: avatarCircle.radius
                        }
                    }
                    StyledText {
                        anchors.centerIn: parent
                        visible: faceImage.status !== Image.Ready
                        text: (account.name.charAt(0) ?? "?").toUpperCase()
                        font.pixelSize: Appearance.font.pixelSize.normal
                        font.weight: Font.Medium
                        color: account.isCurrent ? Appearance.colors.colOnPrimary : Appearance.colors.colOnLayer2
                    }
                    Image {
                        id: faceImage
                        anchors.fill: parent
                        source: "file:///var/lib/AccountsService/icons/" + account.name
                            + (accountCard.avatarVersion > 0 ? "?v=" + accountCard.avatarVersion : "")
                        asynchronous: true
                        sourceSize: Qt.size(76, 76)
                        fillMode: Image.PreserveAspectCrop
                        visible: status === Image.Ready
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    RowLayout {
                        spacing: 8
                        StyledText {
                            text: account.name
                            font.pixelSize: Appearance.font.pixelSize.normal
                            font.weight: Font.Medium
                            color: Appearance.colors.colOnLayer1
                        }
                        Rectangle {
                            visible: account.isCurrent
                            implicitWidth: youLabel.implicitWidth + 12
                            implicitHeight: 18
                            radius: Appearance.rounding.full
                            color: Appearance.colors.colPrimary
                            StyledText {
                                id: youLabel
                                anchors.centerIn: parent
                                text: Translation.tr("You")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.Medium
                                color: Appearance.colors.colOnPrimary
                            }
                        }
                    }
                    StyledText {
                        text: account.isCurrent
                            ? (account.admin ? Translation.tr("Signed in, administrator") : Translation.tr("Signed in"))
                            : (account.admin ? Translation.tr("Administrator") : Translation.tr("Standard account"))
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colSubtext
                    }
                }

                MaterialSymbol {
                    visible: accountCard.working
                    text: "sync"
                    iconSize: 18
                    color: Appearance.colors.colPrimary
                    RotationAnimation on rotation {
                        running: accountCard.working
                        loops: Animation.Infinite
                        from: 0; to: 360; duration: 900
                    }
                }

                MaterialSymbol {
                    text: "keyboard_arrow_down"
                    iconSize: 20
                    color: Appearance.colors.colSubtext
                    rotation: accountCard.expanded ? 180 : 0
                    Behavior on rotation { FastNumberAnimation {} }
                }
            }

            // ── Expanded actions ──────────────────────────────────────────────
            Loader {
                id: expandedLoader
                active: accountCard.expanded
                visible: active
                Layout.fillWidth: true
                Layout.leftMargin: 50

                sourceComponent: ColumnLayout {
                    spacing: 10

                    function resetAutologinSwitch() {
                        autologinSwitch.checked = Qt.binding(() => root.autologinUser === account.name)
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Appearance.colors.colOutlineVariant; opacity: 0.4 }

                    // Action buttons, wrapping: there are more of them than fit
                    // one line at this card width.
                    Flow {
                        Layout.fillWidth: true
                        spacing: 8

                        CardAction {
                            enabled: !accountCard.working
                            symbol: "lock"
                            label: Translation.tr("Change Password")
                            selected: accountCard.showChangePassword
                            onClicked: accountCard.toggleForm("password")
                        }

                        CardAction {
                            enabled: !accountCard.working
                            symbol: "edit"
                            label: Translation.tr("Change Full Name")
                            selected: accountCard.showChangeName
                            onClicked: accountCard.toggleForm("name")
                        }
                    }

                    Flow {
                        Layout.fillWidth: true
                        spacing: 8

                        CardAction {
                            enabled: !accountCard.working && !imagePickerProc.running
                            symbol: "account_circle"
                            label: Translation.tr("Change Login Image")
                            onClicked: accountCard.pickAndApplyLoginImage()
                        }

                        // An account with no administrator rights is asked for
                        // somebody else's password to use its own machine, so the
                        // state is shown here rather than left to be discovered.
                        CardAction {
                            enabled: !accountCard.working && !adminProc.running && !account.isCurrent
                            symbol: account.admin ? "shield_person" : "person"
                            label: account.admin ? Translation.tr("Administrator") : Translation.tr("Standard")
                            textColor: account.admin ? Appearance.m3colors.m3primary : Appearance.colors.colOnLayer2
                            onClicked: {
                                adminProc.command = ["pkexec", "/usr/local/bin/user-manager",
                                    "set-admin", account.name, account.admin ? "no" : "yes"]
                                adminProc.running = true
                                root.showStatus(account.admin
                                    ? Translation.tr("Removing administrator rights from %1…").arg(account.name)
                                    : Translation.tr("Making %1 an administrator…").arg(account.name), false)
                            }
                            StyledToolTip {
                                text: account.isCurrent
                                    ? Translation.tr("You cannot change your own administrator rights.")
                                    : Translation.tr("An administrator can install software, change system settings and manage other accounts.")
                            }
                        }

                        // Repairing and creating are the same code path, so an
                        // account made before that path existed can be brought up
                        // to what a fresh install would have given it.
                        CardAction {
                            enabled: !accountCard.working && !repairProc.running
                            symbol: repairProc.running && repairProc.target === account.name ? "hourglass_top" : "healing"
                            label: Translation.tr("Repair Account")
                            onClicked: {
                                repairProc.target = account.name
                                repairProc.command = ["pkexec", "/usr/local/bin/user-manager",
                                    "provision", account.name]
                                repairProc.running = true
                                root.showStatus(Translation.tr("Setting up %1's desktop…").arg(account.name), false)
                            }
                            StyledToolTip {
                                text: Translation.tr("Give this account the groups, settings and first-run setup a newly installed system gives its first user. Safe to run more than once.")
                            }
                        }

                        CardAction {
                            enabled: !accountCard.working && !account.isCurrent
                            opacity: account.isCurrent ? 0.35 : 1.0
                            symbol: "person_remove"
                            label: Translation.tr("Remove Account")
                            selected: accountCard.showRemove
                            selectedColor: Appearance.colors.colError
                            selectedHoverColor: Qt.rgba(0.9, 0.2, 0.2, 0.9)
                            selectedTextColor: Appearance.colors.colOnError
                            onClicked: accountCard.toggleForm("remove")
                        }
                    }

                    ConfigSwitch {
                        id: autologinSwitch
                        enabled: root.autologinAvailable && !accountCard.working && !autologinProc.running
                        buttonIcon: "login"
                        text: Translation.tr("Log in automatically")
                        tooltipText: root.autologinTip
                        checked: root.autologinUser === account.name
                        animateChanges: root.autologinLoaded
                        onClicked: {
                            autologinProc.wantOn = root.autologinUser !== account.name
                            autologinProc.command = ["pkexec", "/usr/local/bin/user-manager",
                                "set-autologin", account.name, autologinProc.wantOn ? "on" : "off"]
                            autologinProc.running = true
                        }
                    }

                    StyledText {
                        visible: root.autologinAvailable
                        text: root.autologinNote(account.name)
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colSubtext
                        wrapMode: Text.WordWrap
                        Layout.fillWidth: true
                    }

                    // Can't remove yourself note
                    StyledText {
                        visible: account.isCurrent
                        text: Translation.tr("You cannot remove the account you are currently signed in to.")
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colSubtext
                        wrapMode: Text.WordWrap
                        Layout.fillWidth: true
                    }

                    // ── Change password form ──────────────────────────────────────
                    Loader {
                        active: accountCard.showChangePassword
                        visible: active
                        Layout.fillWidth: true
                        sourceComponent: ColumnLayout {
                            spacing: 8

                            MaterialTextField {
                                id: oldPassField
                                visible: account.isCurrent
                                Layout.fillWidth: true
                                placeholderText: Translation.tr("Current password")
                                echoMode: TextInput.Password
                                inputMethodHints: Qt.ImhSensitiveData
                            }
                            MaterialTextField {
                                id: newPassField
                                Layout.fillWidth: true
                                placeholderText: Translation.tr("New password")
                                echoMode: TextInput.Password
                                inputMethodHints: Qt.ImhSensitiveData
                            }
                            MaterialTextField {
                                id: confirmPassField
                                Layout.fillWidth: true
                                placeholderText: Translation.tr("Type the new password again to confirm")
                                echoMode: TextInput.Password
                                inputMethodHints: Qt.ImhSensitiveData
                            }
                            StyledText {
                                visible: newPassField.text.length > 0
                                         && confirmPassField.text.length > 0
                                         && newPassField.text !== confirmPassField.text
                                text: Translation.tr("The passwords don't match — please check and try again.")
                                font.pixelSize: Appearance.font.pixelSize.small
                                color: Appearance.colors.colError
                                wrapMode: Text.WordWrap
                                Layout.fillWidth: true
                            }
                            StyledText {
                                visible: !account.isCurrent
                                text: Translation.tr("Apps will still ask %1 for the old password to unlock their saved passwords.").arg(account.name)
                                font.pixelSize: Appearance.font.pixelSize.small
                                color: Appearance.colors.colSubtext
                                wrapMode: Text.WordWrap
                                Layout.fillWidth: true
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                Item { Layout.fillWidth: true }
                                RippleButton {
                                    implicitWidth: 80; implicitHeight: 32
                                    buttonRadius: Appearance.rounding.full
                                    colBackground: Appearance.colors.colLayer3
                                    colBackgroundHover: Appearance.colors.colLayer3Hover
                                    onClicked: { accountCard.openForm = ""; oldPassField.text = ""; newPassField.text = ""; confirmPassField.text = "" }
                                    contentItem: StyledText { horizontalAlignment: Text.AlignHCenter; text: Translation.tr("Cancel"); color: Appearance.colors.colOnLayer2; font.pixelSize: Appearance.font.pixelSize.small }
                                }
                                RippleButton {
                                    implicitWidth: savePassContent.implicitWidth + 28; implicitHeight: 32
                                    buttonRadius: Appearance.rounding.full
                                    enabled: newPassField.text.length >= 1
                                             && newPassField.text === confirmPassField.text
                                             && (!account.isCurrent || oldPassField.text.length >= 1)
                                             && !accountCard.working
                                    colBackground: Appearance.colors.colPrimary
                                    colBackgroundHover: Appearance.colors.colPrimaryHover
                                    onClicked: {
                                        const user = account.name
                                        // Changing your own password sends the current
                                        // one first, on its own line, for the helper to
                                        // check against the stored hash and for the
                                        // login keyring, which is locked with it.
                                        const pass = account.isCurrent
                                            ? oldPassField.text + "\n" + newPassField.text
                                            : newPassField.text
                                        oldPassField.text = ""; newPassField.text = ""; confirmPassField.text = ""
                                        actionProc.pendingPassword = pass
                                        const helper = !account.isCurrent
                                            ? ["pkexec", "/usr/local/bin/user-manager", "set-password", user]
                                            : root.ownPasswordHelper
                                                ? ["pkexec", "/usr/local/bin/change-own-password"]
                                                : ["pkexec", "/usr/local/bin/user-manager", "set-password", user, "verify"]
                                        actionProc.command = account.isCurrent
                                            ? ["bash", root.passwordScript].concat(helper) : helper
                                        root.changingOwnPassword = account.isCurrent
                                        actionProc.stdinEnabled = true
                                        actionProc.running = true
                                    }
                                    contentItem: ButtonContentRow {
                                        id: savePassContent
                                        spacing: 4
                                        MaterialSymbol { text: "lock_reset"; iconSize: 14; color: Appearance.colors.colOnPrimary }
                                        StyledText { text: Translation.tr("Save New Password"); color: Appearance.colors.colOnPrimary; font.pixelSize: Appearance.font.pixelSize.small }
                                    }
                                }
                            }
                        }
                    }

                    // ── Change display name form ──────────────────────────────────
                    Loader {
                        active: accountCard.showChangeName
                        visible: active
                        Layout.fillWidth: true
                        sourceComponent: ColumnLayout {
                            spacing: 8

                            StyledText {
                                text: Translation.tr("The name shown on the login screen. The name used to sign in does not change.")
                                font.pixelSize: Appearance.font.pixelSize.small
                                color: Appearance.colors.colSubtext
                                wrapMode: Text.WordWrap
                                Layout.fillWidth: true
                            }
                            MaterialTextField {
                                id: newNameField
                                Layout.fillWidth: true
                                placeholderText: Translation.tr("Full name")
                                text: account.fullName ?? ""
                                inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
                            }
                            StyledText {
                                visible: text.length > 0
                                text: root.fullNameProblem(newNameField.text)
                                font.pixelSize: Appearance.font.pixelSize.small
                                color: Appearance.colors.colError
                                wrapMode: Text.WordWrap
                                Layout.fillWidth: true
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                Item { Layout.fillWidth: true }
                                RippleButton {
                                    implicitWidth: 80; implicitHeight: 32
                                    buttonRadius: Appearance.rounding.full
                                    colBackground: Appearance.colors.colLayer3
                                    colBackgroundHover: Appearance.colors.colLayer3Hover
                                    onClicked: { accountCard.openForm = ""; newNameField.text = account.fullName ?? "" }
                                    contentItem: StyledText { horizontalAlignment: Text.AlignHCenter; text: Translation.tr("Cancel"); color: Appearance.colors.colOnLayer2; font.pixelSize: Appearance.font.pixelSize.small }
                                }
                                RippleButton {
                                    implicitWidth: 80; implicitHeight: 32
                                    buttonRadius: Appearance.rounding.full
                                    enabled: newNameField.text.trim().length >= 1
                                             && newNameField.text.trim() !== (account.fullName ?? "")
                                             && root.fullNameProblem(newNameField.text).length === 0
                                             && !accountCard.working
                                    colBackground: Appearance.colors.colPrimary
                                    colBackgroundHover: Appearance.colors.colPrimaryHover
                                    onClicked: {
                                        const oldName = account.name
                                        const newName = newNameField.text.trim()
                                        actionProc.command = ["pkexec", "/usr/local/bin/user-manager", "rename", oldName, newName]
                                        actionProc.running = true
                                    }
                                    contentItem: ButtonContentRow {
                                        spacing: 4
                                        MaterialSymbol { text: "check"; iconSize: 14; color: Appearance.colors.colOnPrimary }
                                        StyledText { text: Translation.tr("Save"); color: Appearance.colors.colOnPrimary; font.pixelSize: Appearance.font.pixelSize.small }
                                    }
                                }
                            }
                        }
                    }

                    // ── Remove account confirmation ────────────────────────────────
                    Loader {
                        active: accountCard.showRemove
                        visible: active
                        Layout.fillWidth: true
                        sourceComponent: ColumnLayout {
                            spacing: 8

                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: removeWarnRow.implicitHeight + 14
                                radius: Appearance.rounding.normal
                                color: Qt.rgba(0.85, 0.2, 0.2, 0.1)
                                border.width: 1
                                border.color: Qt.rgba(0.85, 0.2, 0.2, 0.3)
                                RowLayout {
                                    id: removeWarnRow
                                    anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 10 }
                                    spacing: 8
                                    MaterialSymbol { text: "warning"; iconSize: 14; color: Appearance.colors.colError }
                                    StyledText {
                                        Layout.fillWidth: true
                                        text: Translation.tr("Are you sure you want to remove the account \"%1\"? This can't be undone.").arg(account.name)
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        color: Appearance.colors.colError
                                        wrapMode: Text.WordWrap
                                    }
                                }
                            }

                            ConfigSwitch {
                                id: deleteFilesSwitch
                                text: Translation.tr("Also delete their files and folders")
                                checked: false
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                Item { Layout.fillWidth: true }
                                RippleButton {
                                    implicitWidth: 80; implicitHeight: 32
                                    buttonRadius: Appearance.rounding.full
                                    colBackground: Appearance.colors.colLayer3
                                    colBackgroundHover: Appearance.colors.colLayer3Hover
                                    onClicked: accountCard.openForm = ""
                                    contentItem: StyledText { horizontalAlignment: Text.AlignHCenter; text: Translation.tr("Cancel"); color: Appearance.colors.colOnLayer2; font.pixelSize: Appearance.font.pixelSize.small }
                                }
                                RippleButton {
                                    implicitWidth: 150; implicitHeight: 32
                                    buttonRadius: Appearance.rounding.full
                                    enabled: !accountCard.working
                                    colBackground: Appearance.colors.colError
                                    colBackgroundHover: Qt.rgba(0.9, 0.2, 0.2, 0.9)
                                    onClicked: {
                                        actionProc.command = deleteFilesSwitch.checked
                                            ? ["pkexec", "/usr/local/bin/user-manager", "delete", account.name, "remove-home"]
                                            : ["pkexec", "/usr/local/bin/user-manager", "delete", account.name, "keep-home"]
                                        actionProc.running = true
                                    }
                                    contentItem: ButtonContentRow {
                                        spacing: 4
                                        MaterialSymbol { text: "delete_forever"; iconSize: 14; color: Appearance.colors.colOnError }
                                        StyledText { text: Translation.tr("Yes"); color: Appearance.colors.colOnError; font.pixelSize: Appearance.font.pixelSize.small }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ── User accounts list ────────────────────────────────────────────────────
    ContentSection {
        icon: "manage_accounts"
        title: Translation.tr("User Accounts")

        headerExtra: [
            RippleButtonWithIcon {
                materialIcon: "refresh"
                mainText: Translation.tr("Refresh")
                onClicked: root.refresh()
            }
        ]

        // Status banner
        Rectangle {
            visible: root.statusMessage.length > 0
            Layout.fillWidth: true
            implicitHeight: statusMsgRow.implicitHeight + 12
            radius: Appearance.rounding.normal
            color: root.busy ? ColorUtils.transparentize(Appearance.m3colors.m3primary, 0.88)
                : (root.statusIsError ? Qt.rgba(0.85, 0.2, 0.2, 0.12) : Qt.rgba(0.2, 0.75, 0.3, 0.12))
            border.width: 1
            border.color: root.busy ? ColorUtils.transparentize(Appearance.m3colors.m3primary, 0.6)
                : (root.statusIsError ? Qt.rgba(0.85, 0.2, 0.2, 0.3) : Qt.rgba(0.2, 0.75, 0.3, 0.3))
            RowLayout {
                id: statusMsgRow
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 10 }
                spacing: 8
                MaterialSymbol {
                    id: statusIcon
                    text: root.busy ? "progress_activity" : (root.statusIsError ? "error" : "check_circle")
                    iconSize: 14
                    color: root.busy ? Appearance.m3colors.m3primary
                        : (root.statusIsError ? Appearance.colors.colError : "#4caf50")
                    RotationAnimator on rotation {
                        running: root.busy
                        loops: Animation.Infinite
                        from: 0; to: 360; duration: 1100
                        // A stop keeps the angle it reached, which would tilt
                        // the check or error icon that replaces the spinner.
                        onStopped: statusIcon.rotation = 0
                    }
                }
                StyledText {
                    Layout.fillWidth: true
                    text: root.statusMessage
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: root.busy ? Appearance.m3colors.m3primary
                        : (root.statusIsError ? Appearance.colors.colError : "#4caf50")
                    wrapMode: Text.WordWrap
                }
            }
        }

        StyledText {
            Layout.fillWidth: true
            visible: root.helperMissing
            wrapMode: Text.Wrap
            font.pixelSize: Appearance.font.pixelSize.smaller
            color: Appearance.colors.colSubtext
            text: Translation.tr("Account management is not fully installed on this machine. Run an update, then come back.")
        }

        ColumnLayout {
            visible: root.listed && root.accounts.length === 0 && !root.helperMissing
            Layout.fillWidth: true
            Layout.topMargin: 20; Layout.bottomMargin: 20
            spacing: 8
            MaterialSymbol { Layout.alignment: Qt.AlignHCenter; text: "person_off"; iconSize: 40; color: Appearance.colors.colLayer3 }
            StyledText { Layout.alignment: Qt.AlignHCenter; text: Translation.tr("No accounts found"); font.pixelSize: Appearance.font.pixelSize.normal; color: Appearance.colors.colSubtext }
        }

        // Keyed by login name: a reload updates cards in place, where a rebuild
        // would kill their running commands and clear their open forms.
        Repeater {
            model: ScriptModel {
                values: root.accounts
                objectProp: "name"
            }
            AccountItem {
                required property var modelData
                account: modelData
                Layout.fillWidth: true
            }
        }
    }

    // ── Add an account ────────────────────────────────────────────────────────
    ContentSection {
        // Every step of making an account goes through the helper.
        visible: !root.helperMissing
        icon: "person_add"
        title: Translation.tr("Add an Account")

        ConfigRow {
            uniform: true
            // Held while a create runs, because its success clears the form and
            // would take anything typed in the meantime with it.
            enabled: !createAccountProc.running
            MaterialTextField {
                id: fullNameField
                Layout.fillWidth: true
                placeholderText: Translation.tr("Full name")
            }
            MaterialTextField {
                id: newUserField
                Layout.fillWidth: true
                placeholderText: Translation.tr("Login name (no spaces)")
                inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
            }
            MaterialTextField {
                id: newUserPassField
                Layout.fillWidth: true
                placeholderText: Translation.tr("Password")
                echoMode: TextInput.Password
                inputMethodHints: Qt.ImhSensitiveData
            }
        }

        ConfigSwitch {
            id: makeAdminSwitch
            enabled: !createAccountProc.running
            buttonIcon: "shield_person"
            text: Translation.tr("Let this person administer the computer")
            checked: false
        }

        ConfigSwitch {
            id: newAutologinSwitch
            enabled: root.autologinAvailable && !createAccountProc.running
            buttonIcon: "login"
            text: Translation.tr("Log in automatically")
            tooltipText: root.autologinTip
            checked: false
        }

        StyledText {
            Layout.fillWidth: true
            visible: root.autologinAvailable && newAutologinSwitch.checked
            text: root.autologinNote("")
            font.pixelSize: Appearance.font.pixelSize.smaller
            color: Appearance.colors.colSubtext
            wrapMode: Text.WordWrap
        }

        // Says what is still missing instead of leaving the button dead and
        // silent, which reads as the page being broken.
        StyledText {
            Layout.fillWidth: true
            visible: text.length > 0
            text: createAccountProc.running ? "" : root.createProblem()
            font.pixelSize: Appearance.font.pixelSize.smaller
            color: Appearance.colors.colSubtext
            wrapMode: Text.WordWrap
        }

        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            RippleButton {
                implicitWidth: 150; implicitHeight: 40
                buttonRadius: Appearance.rounding.full
                enabled: !createAccountProc.running
                colBackground: Appearance.colors.colPrimary
                colBackgroundHover: Appearance.colors.colPrimaryHover
                onClicked: {
                    const problem = root.createProblem()
                    if (problem.length > 0) {
                        root.showStatus(problem, true); return
                    }
                    const username = newUserField.text.trim()
                    // Nothing is copied out of this account. useradd -m seeds the new
                    // home from /etc/skel, and the helper provisions it the same way
                    // the installer provisions the first user, so the person who
                    // signs in gets a fresh desktop rather than a copy of this one.
                    createAccountProc.pendingPassword = newUserPassField.text
                    // Asked for as part of create, so there is no second
                    // authentication to dismiss and no window in which the
                    // account is usable but not an administrator.
                    createAccountProc.command = ["pkexec", "/usr/local/bin/user-manager",
                        "create", username, fullNameField.text.trim(),
                        makeAdminSwitch.checked ? "admin" : "",
                        root.autologinAvailable && newAutologinSwitch.checked ? "autologin" : ""]
                    createAccountProc.stdinEnabled = true
                    createAccountProc.running = true
                    root.showStatus(Translation.tr("Creating %1 and setting up their desktop…").arg(username), false)
                }
                contentItem: ButtonContentRow {
                    spacing: 6
                    MaterialSymbol {
                        text: createAccountProc.running ? "hourglass_top" : "person_add"
                        iconSize: 18
                        color: Appearance.colors.colOnPrimary
                    }
                    StyledText {
                        text: createAccountProc.running
                            ? Translation.tr("Creating…")
                            : Translation.tr("Create Account")
                        color: Appearance.colors.colOnPrimary
                    }
                }
            }
        }
    }

    Process {
        id: adminProc
        stderr: StdioCollector { id: adminErr }
        onExited: (code) => {
            if (code !== 0)
                root.showStatus(root.failure(code, adminErr.text,
                    Translation.tr("Could not change who administers this computer.")), true)
            else
                root.showStatus(Translation.tr("Done! Changes have been saved."), false)
            accountListProc.running = true
        }
    }

    Process {
        id: repairProc
        property string target: ""
        stderr: StdioCollector { id: repairErr }
        onExited: (code) => {
            root.showStatus(code === 0
                ? Translation.tr("Account repaired. The desktop finishes setting itself up the next time they sign in.")
                : root.failure(code, repairErr.text, Translation.tr("Could not repair that account.")), code !== 0)
            accountListProc.running = true
        }
    }

    Process {
        id: createAccountProc
        property string pendingPassword: ""
        stderr: StdioCollector { id: createErr }
        // stdinEnabled has to be on before running goes true, or the write
        // lands after the helper has already read. Closing the stream is what
        // lets the helper's read return instead of blocking.
        onRunningChanged: {
            if (running && pendingPassword.length > 0) {
                write(pendingPassword + "\n")
                pendingPassword = ""
                stdinEnabled = false
            }
        }
        onExited: (code) => {
            if (code === 0) {
                root.showStatus(Translation.tr("Account created. They can sign in now, and the desktop finishes setting itself up the first time they do."), false)
                // Cleared only once it worked, so a dismissed prompt or a taken name
                // needs no retyping.
                newUserField.text = ""
                newUserPassField.text = ""
                fullNameField.text = ""
                makeAdminSwitch.checked = false
                newAutologinSwitch.checked = false
            } else {
                root.showStatus(root.failure(code, createErr.text,
                    Translation.tr("Could not create the account. That login name may already be taken, or it contained invalid characters.")), true)
            }
            root.refresh()
        }
    }
}
