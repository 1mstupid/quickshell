import QtQuick
import QtQuick.Controls
import "../../services"
import "../../services/data"

// The Journal page of the focus notch: two buttons to start a note, then a plain text editor
// for it. The note itself is in Journal; `notch` is passed in for the keys to come back.
Item {
    id: page

    // the notch that owns this page; Escape hands the keyboard back through focusKeys()
    required property var notch

    readonly property bool editing: Journal.path !== ""

    // a note opened from a button takes the keyboard
    onEditingChanged: if (editing) area.forceActiveFocus()
    // a tab change or a closed notch keeps what was typed
    onVisibleChanged: if (!visible) Journal.leave()

    // ── start: today's note or a new one ───────────────────────────
    Column {
        visible: !page.editing
        anchors.centerIn: parent
        spacing: 12

        PillButton {
            anchors.horizontalCenter: parent.horizontalCenter
            label: "Daily"
            main: true
            onClicked: Journal.openDaily()
        }
        PillButton {
            anchors.horizontalCenter: parent.horizontalCenter
            label: "New note"
            onClicked: Journal.openNew()
        }
    }

    // ── editor: the note's name, back, the way out to nvim, and the text ──
    Item {
        id: editor
        visible: page.editing
        anchors.fill: parent
        anchors.leftMargin: 18
        anchors.rightMargin: 18
        anchors.bottomMargin: 12

        Item {
            id: head
            width: parent.width
            height: 28

            PillButton {
                id: back
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                label: "Back"
                onClicked: Journal.leave()
            }
            IconButton {
                id: nvim
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 28
                height: 28
                glyph: "󰏫"
                Accessible.name: "Open in nvim"
                onClicked: Journal.openInNvim()
            }
            Text {
                anchors.left: back.right
                anchors.right: nvim.left
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: Journal.path.split("/").pop()
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilySans
                font.pixelSize: 11
                elide: Text.ElideMiddle
                horizontalAlignment: Text.AlignRight
            }
        }

        // shown only when the file changed under unsaved edits
        Item {
            id: conflictRow
            visible: Journal.conflict
            anchors.top: head.bottom
            anchors.topMargin: visible ? 8 : 0
            width: parent.width
            height: visible ? 28 : 0

            PillButton {
                id: cancelEdits
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                label: "Cancel"
                onClicked: Journal.cancel()
            }
            PillButton {
                id: overwriteFile
                anchors.right: cancelEdits.left
                anchors.rightMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                label: "Overwrite"
                onClicked: Journal.overwrite()
            }
            Text {
                anchors.left: parent.left
                anchors.right: overwriteFile.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: "Changed on disk"
                color: Theme.red
                font.family: Theme.fontFamilySans
                font.pixelSize: 11
                elide: Text.ElideRight
            }
        }

        // the text wraps to the width and scrolls down; it never scrolls sideways
        ScrollView {
            id: scroll
            anchors.top: conflictRow.bottom
            anchors.topMargin: 8
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            clip: true

            TextArea {
                id: area
                width: scroll.availableWidth
                wrapMode: TextArea.Wrap
                selectByMouse: true
                background: Item {}
                color: Theme.fg
                selectionColor: Theme.accent
                selectedTextColor: Theme.bg
                font.family: Theme.fontFamilySans
                font.pixelSize: 13
                onTextChanged: if (text !== Journal.body) Journal.body = text
                // Escape hands the keys back, as on the Day page; a second one closes the notch
                Keys.onEscapePressed: page.notch.focusKeys()
            }
        }
    }

    // the note changes under the editor on a load, a cancel, or when nvim saves the same file
    Connections {
        target: Journal
        function onBodyChanged() {
            if (area.text !== Journal.body)
                area.text = Journal.body
        }
    }
}
