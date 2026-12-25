import QtQuick
import "../../services"

// One setting, from its entry in Settings.js (`def`): a switch for a bool, a slider with its
// value for a number, a field for a text, the options side by side for a choice. The value is
// read from UserSettings, or from WidgetLayout for a widget (which layout.json can override),
// so the row follows the file when it is edited by hand.
Item {
    id: row

    required property var def
    property bool focused: false
    signal editDone()

    readonly property bool isBool: def.type === "bool"
    readonly property bool isText: def.type === "text"
    readonly property bool isNumber: def.type === "number"
    readonly property bool isChoice: def.type === "choice"
    readonly property var value: def.layout ? WidgetLayout.shown(def.layout) : UserSettings[def.key]

    // a style in which this module is always there, so it has no switch
    readonly property bool alwaysOn: (def.alwaysOn ?? []).includes(UserSettings.barStyle)

    // True when the setting's current value differs from its schema default.
    readonly property bool modified: {
        if (alwaysOn)
            return false
        if (isNumber)
            return Math.abs(Number(value) - Number(def.def)) > 0.0005
        return value !== def.def
    }

    implicitHeight: isNumber ? 66 : 44

    // Focuses the inline text input when activated from the keyboard.
    function focusField() {
        if (isText)
            field.forceActiveFocus()
    }

    // Resets this setting back to its schema default (`def.def`).
    function resetToDefault() {
        if (!modified)
            return false
        Sounds.play("toggle")
        if (def.layout) {
            if (WidgetLayout.shown(def.layout) !== def.def)
                WidgetLayout.toggle(def.layout)
        } else {
            UserSettings.set(def.key, def.def)
        }
        return true
    }

    // Subtle highlight + left accent bar while keyboard-focused.
    Rectangle {
        anchors.fill: parent
        radius: Theme.r(10)
        visible: row.focused
        color: Qt.alpha(Theme.accent, 0.10)

        Rectangle {
            x: 3
            y: 8
            width: 3
            height: parent.height - 16
            radius: Theme.full(width)
            color: Theme.accent
        }
    }

    // a number from the position on the track, held to the range and the step
    function at(x, w) {
        const f = Math.max(0, Math.min(1, x / w))
        const stepped = Number((Math.round((def.min + f * (def.max - def.min)) / def.step) * def.step).toFixed(3))
        return Math.max(def.min, Math.min(def.max, stepped))
    }

    Row {
        id: labelRow
        x: 14
        y: row.isNumber ? 12 : (row.height - height) / 2
        spacing: 6

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: row.def.label
            color: Theme.fg
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(13)
        }

        // Accent dot indicating a non-default value; click to reset to default.
        Rectangle {
            visible: row.modified
            anchors.verticalCenter: parent.verticalCenter
            width: 6
            height: 6
            radius: Theme.full(width)
            color: dotMa.containsMouse ? Theme.fg : Theme.accent
            Behavior on color { ColorAnimation { duration: 120 } }

            MouseArea {
                id: dotMa
                anchors.fill: parent
                anchors.margins: -6
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: row.resetToDefault()
                Accessible.role: Accessible.Button
                Accessible.name: "Reset " + row.def.label + " to default"
            }
        }
    }

    PillToggle {
        visible: row.isBool && !row.alwaysOn
        anchors.right: parent.right
        anchors.rightMargin: 14
        anchors.verticalCenter: parent.verticalCenter
        checked: row.value === true
        Accessible.name: row.def.label
        onToggled: {
            if (row.def.layout)
                WidgetLayout.toggle(row.def.layout)
            else
                UserSettings.set(row.def.key, !row.value)
        }
    }

    SegmentedChoice {
        visible: row.isChoice
        anchors.right: parent.right
        anchors.rightMargin: 14
        anchors.verticalCenter: parent.verticalCenter
        name: row.def.label
        options: row.def.options ?? []
        value: row.isChoice ? row.value : ""
        onPicked: choice => UserSettings.set(row.def.key, choice)
    }

    // the text is written when the field is left or Enter is pressed, not at every key, and
    // Escape puts the old text back; a text that is not accepted (empty) does the same
    Rectangle {
        visible: row.isText
        anchors.right: parent.right
        anchors.rightMargin: 14
        anchors.verticalCenter: parent.verticalCenter
        width: Math.round(parent.width * 0.5)
        height: 28
        radius: Theme.r(8)
        color: Qt.alpha(Theme.fg, 0.08)
        border.width: Theme.bw(field.activeFocus ? 1 : 0)
        border.color: Theme.accent

        TextInput {
            id: field
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            verticalAlignment: TextInput.AlignVCenter
            clip: true
            selectByMouse: true
            text: row.isText ? row.value : ""
            color: Theme.fg
            selectionColor: Theme.accent
            selectedTextColor: Theme.bg
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(12)

            function revert() { text = Qt.binding(() => row.isText ? row.value : "") }
            onAccepted: {
                if (text.trim() !== row.value)
                    UserSettings.set(row.def.key, text)
                revert()
                row.editDone()
            }
            onEditingFinished: {
                if (text.trim() !== row.value)
                    UserSettings.set(row.def.key, text)
                revert()
            }
            Keys.onEscapePressed: event => {
                revert()
                row.editDone()
                event.accepted = true
            }
        }
    }

    Text {
        visible: row.isNumber
        anchors.right: parent.right
        anchors.rightMargin: 14
        y: 12
        text: row.value + " " + (row.def.unit ?? "")
        color: Theme.fgMuted
        font.family: Theme.fontFamilyNum
        font.pixelSize: Theme.fs(12)
        font.features: ({ "tnum": 1 })
    }

    Rectangle {
        id: track
        visible: row.isNumber
        x: 14
        y: 40
        width: parent.width - 28
        height: 10
        radius: Theme.r(5)
        color: Qt.alpha(Theme.fg, 0.10)
        clip: true

        Rectangle {
            width: !row.isNumber ? 0 : parent.width * (row.value - row.def.min) / (row.def.max - row.def.min)
            height: parent.height
            radius: parent.radius
            color: Theme.accent
        }
    }

    // Dragging changes the running value, so the shell follows the hand; the file is written
    // once, when the button goes up.
    MouseArea {
        enabled: row.isNumber
        anchors.fill: track
        anchors.topMargin: -10
        anchors.bottomMargin: -10
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => {
            Sounds.play("slide")
            UserSettings[row.def.key] = row.at(mouse.x, width)
        }
        onPositionChanged: mouse => {
            if (pressed)
                UserSettings[row.def.key] = row.at(mouse.x, width)
        }
        onReleased: UserSettings.set(row.def.key, UserSettings[row.def.key])
        onCanceled: UserSettings.set(row.def.key, UserSettings[row.def.key])
    }
}
