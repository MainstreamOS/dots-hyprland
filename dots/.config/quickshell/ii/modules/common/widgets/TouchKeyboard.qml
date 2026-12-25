import QtQuick

// Types straight into a password box and starts no process, so nothing typed shows in the process list.
// Plain QtQuick only: the login theme carries a copy of this file and can't import the shell.
Item {
    id: root

    // The TextInput or TextField it types into.
    required property Item field
    property var layouts: []
    property int layoutIndex: 0
    // Pixel sizes. The keyboard fills its width up to maxKeyWidth a key and grows from there.
    required property real keyHeight
    property real maxKeyWidth: 84
    property real gap: 6
    required property real textSize
    required property real hintSize
    required property real radius
    required property string fontFamily
    required property string iconFamily
    required property var icons
    required property color keyColor
    required property color actionColor
    required property color downColor
    required property color activeColor
    required property color textColor
    required property color activeTextColor
    required property color hintColor

    signal accepted()
    signal dismissed()
    // Any key at all, for a clear timer that waits on activity.
    signal touched()

    readonly property var fallback: {
        const rows = (plain, shifted) => plain.map((row, r) => [...row].map((c, i) => [c, shifted[r][i], "", ""]));
        return { code: "us", rows: rows(["1234567890-=`", "qwertyuiop[]\\", "asdfghjkl;'", "zxcvbnm,./"],
                                        ["!@#$%^&*()_+~", "QWERTYUIOP{}|", "ASDFGHJKL:\"", "ZXCVBNM<>?"]) };
    }
    readonly property var layout: {
        const chosen = layouts[layoutIndex % Math.max(1, layouts.length)];
        return chosen?.rows.length ? chosen : fallback;
    }
    readonly property bool hasAltGr: layout.rows.some(row => row.some(cells => cells[2] || cells[3]))

    property int shiftMode: 0 // 0 off, 1 for the next character, 2 locked
    property bool altGr: false
    property var dead: null
    property real lastShift: 0

    function reset() {
        shiftMode = 0;
        altGr = false;
        dead = null;
        repeat.stop();
        down = ({});
    }
    onLayoutChanged: reset()
    onVisibleChanged: reset()
    onEnabledChanged: reset()

    // Rows of { action, cells, width } in key widths. The digits sit above the letters as on
    // a phone, Enter and the two bottom corners take what the letters leave.
    readonly property var rows: {
        const [digits, top, home, bottom] = layout.rows;
        const columns = Math.max(13, digits.length, top.length, home.length + 1, bottom.length + 2);
        const chars = row => row.map(cells => ({ action: "", cells: cells, width: 1 }));
        const key = (action, width) => ({ action: action, cells: [], width: width });
        // A row a key short is stretched to the edges; one with few keys sits in the middle.
        const spread = row => {
            const share = Math.min(1.2, columns / row.length);
            const side = (columns - share * row.length) / 2;
            const keys = row.map(cells => ({ action: "", cells: cells, width: share }));
            return side > 0.01 ? [key("none", side), ...keys, key("none", side)] : keys;
        };
        const homeRest = columns - home.length;
        const inset = homeRest > 1 ? Math.min(0.5, homeRest - 1) : 0;
        const corner = (columns - bottom.length) / 2;
        const extras = [...(hasAltGr ? [key("altgr", 1.5)] : []), ...(layouts.length > 1 ? [key("layout", 1.5)] : [])];
        const taken = extras.reduce((sum, k) => sum + k.width, 0) + 3;
        return [
            spread(digits),
            spread(top),
            [...(inset ? [key("none", inset)] : []), ...chars(home), key("enter", homeRest - inset)],
            [key("shift", corner), ...chars(bottom), key("backspace", corner)],
            [...extras, key("space", columns - taken), key("left", 1), key("right", 1), key("hide", 1)]
        ];
    }
    readonly property real columns: rows[4].reduce((sum, k) => sum + k.width, 0)
    readonly property real keyWidth: Math.min(maxKeyWidth, width / columns)

    implicitHeight: rows.length * keyHeight

    function cellOf(key) {
        const level = altGr ? 2 : 0;
        const plain = key.cells[level] ?? "";
        const shifted = key.cells[level + 1] ?? "";
        if (shiftMode === 1)
            return shifted || (altGr ? plain : "");
        // Caps Lock only changes letters.
        if (shiftMode === 2 && typeof plain === "string" && plain.toUpperCase() !== plain.toLowerCase())
            return plain.toUpperCase().length === 1 ? plain.toUpperCase() : plain;
        return plain;
    }
    function labelOf(cell) {
        return typeof cell === "string" ? cell : cell.l;
    }
    function isLetter(cells) {
        const text = labelOf(cells[0] ?? "");
        return text.toUpperCase() !== text.toLowerCase() && labelOf(cells[1] ?? "") === text.toUpperCase();
    }
    // What the physical keycap prints beside its main character: the shifted one, and the
    // AltGr one when it's a plain symbol somebody would look for.
    function hintOf(key, level) {
        if (key.action || altGr || shiftMode === 1)
            return "";
        if (level === 1)
            return isLetter(key.cells) ? "" : labelOf(key.cells[1] ?? "");
        const text = labelOf(key.cells[2] ?? "");
        return /^[!-~€]$/.test(text) && !/[0-9A-Za-z]/.test(text) ? text : "";
    }

    function insert(text) {
        field.remove(field.selectionStart, field.selectionEnd);
        field.insert(field.cursorPosition, text);
    }
    function erase() {
        if (field.selectionStart !== field.selectionEnd)
            field.remove(field.selectionStart, field.selectionEnd);
        else if (field.cursorPosition > 0)
            field.remove(field.cursorPosition - 1, field.cursorPosition);
    }
    function move(step) {
        field.cursorPosition = Math.max(0, Math.min(field.length, field.cursorPosition + step));
    }
    function send(cell) {
        if (!cell)
            return;
        if (dead) {
            // Same outcome as the real key: a pair the compose table doesn't know types nothing.
            const text = cell.l === dead.l ? cell.l : dead.d[cell.t ?? cell] ?? "";
            dead = null;
            if (text)
                insert(text);
        } else if (cell.d) {
            dead = cell;
            return;
        } else {
            insert(cell.t ?? cell);
        }
        altGr = false;
        if (shiftMode === 1)
            shiftMode = 0;
    }

    function press(key) {
        touched();
        switch (key.action) {
        case "": send(cellOf(key)); break;
        case "space": send(" "); break;
        case "enter": accepted(); break;
        case "hide": dismissed(); break;
        case "left": move(-1); break;
        case "right": move(1); break;
        case "altgr": altGr = !altGr; break;
        case "layout": layoutIndex = (layoutIndex + 1) % layouts.length; break;
        case "backspace":
            if (dead) {
                dead = null;
                break;
            }
            erase();
            repeat.interval = 450;
            repeat.start();
            break;
        case "shift": {
            const now = Date.now();
            shiftMode = shiftMode === 1 && now - lastShift < 350 ? 2 : shiftMode ? 0 : 1;
            lastShift = now;
            break;
        }
        }
    }

    Timer {
        id: repeat
        repeat: true
        onTriggered: {
            interval = 60;
            root.touched();
            root.erase();
        }
    }

    // Fingers on the keys: point id to "row:key".
    property var down: ({})
    function keyAt(x, y) {
        const r = Math.max(0, Math.min(rows.length - 1, Math.floor(y / keyHeight)));
        let at = (x - (width - columns * keyWidth) / 2) / keyWidth;
        for (let k = 0; k < rows[r].length; k++) {
            at -= rows[r][k].width;
            if (at < 0 || k === rows[r].length - 1)
                return [r, k];
        }
    }

    // One area for the whole keyboard rather than one per key: Qt turns only the first finger
    // into a mouse, so with a MouseArea in each key a quick second finger is lost.
    MultiPointTouchArea {
        anchors.fill: parent
        maximumTouchPoints: 10
        onPressed: points => {
            for (const point of points) {
                const [r, k] = root.keyAt(point.x, point.y);
                const key = root.rows[r][k];
                if (key.action === "none")
                    continue;
                root.down = Object.assign({}, root.down, { [point.pointId]: r + ":" + k });
                root.press(key);
            }
        }
        onReleased: points => lift(points)
        onCanceled: points => lift(points)
        function lift(points) {
            const left = Object.assign({}, root.down);
            for (const point of points) {
                const at = left[point.pointId];
                delete left[point.pointId];
                if (at && root.actionAt(at) === "backspace")
                    repeat.stop();
            }
            root.down = left;
        }
    }
    function actionAt(at) {
        const [r, k] = at.split(":");
        return rows[r]?.[k]?.action;
    }

    Column {
        anchors.horizontalCenter: parent.horizontalCenter

        Repeater {
            model: root.rows
            delegate: Row {
                id: rowItem
                required property var modelData
                required property int index

                Repeater {
                    model: rowItem.modelData
                    delegate: Item {
                        id: keyItem
                        required property var modelData
                        required property int index
                        readonly property string action: modelData.action
                        readonly property bool pressed: Object.values(root.down).includes(rowItem.index + ":" + index)
                        readonly property bool active: action === "shift" ? root.shiftMode > 0
                            : action === "altgr" ? root.altGr : !action && root.dead !== null && root.cellOf(modelData)?.l === root.dead.l
                        readonly property bool icon: root.icons[action] !== undefined
                        width: modelData.width * root.keyWidth
                        height: root.keyHeight

                        Accessible.role: Accessible.Button
                        Accessible.name: label.text
                        Accessible.onPressAction: root.press(modelData)

                        Rectangle {
                            // Only the cap: a hidden item would lose its place in the row.
                            visible: keyItem.action !== "none"
                            anchors.fill: parent
                            anchors.margins: root.gap / 2
                            radius: Math.min(root.radius, height / 2)
                            color: keyItem.pressed ? root.downColor : keyItem.active ? root.activeColor
                                : keyItem.action && keyItem.action !== "space" ? root.actionColor : root.keyColor
                            // Shown at once and gone with the finger: a slow fade would leave the
                            // last keys of a password readable on the glass.
                            Behavior on color {
                                enabled: !keyItem.pressed
                                ColorAnimation { duration: 80 }
                            }

                            Text {
                                id: label
                                anchors.centerIn: parent
                                text: {
                                    switch (keyItem.action) {
                                    case "": return root.labelOf(root.cellOf(keyItem.modelData));
                                    case "shift": return root.shiftMode === 2 ? root.icons.caps : root.icons.shift;
                                    case "altgr": return "AltGr";
                                    case "space": return root.layouts.length > 1 ? root.layout.code.toUpperCase() : "";
                                    default: return root.icons[keyItem.action] ?? "";
                                    }
                                }
                                textFormat: Text.PlainText
                                color: keyItem.active && !keyItem.pressed ? root.activeTextColor
                                    : keyItem.action === "space" ? root.hintColor : root.textColor
                                font.family: keyItem.icon ? root.iconFamily : root.fontFamily
                                font.pixelSize: keyItem.action === "altgr" || keyItem.action === "space" ? root.textSize * 0.7 : root.textSize
                            }
                            Repeater {
                                model: [1, 2]
                                delegate: Text {
                                    required property int modelData
                                    anchors {
                                        right: parent.right
                                        rightMargin: 6
                                        top: modelData === 1 ? parent.top : undefined
                                        bottom: modelData === 2 ? parent.bottom : undefined
                                        topMargin: 3
                                        bottomMargin: 3
                                    }
                                    text: root.hintOf(keyItem.modelData, modelData)
                                    textFormat: Text.PlainText
                                    color: root.hintColor
                                    font.family: root.fontFamily
                                    font.pixelSize: root.hintSize
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
