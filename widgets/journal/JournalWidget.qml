import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../../services/data"
import "../common"
import "../focus_notch"

// The journal on the wallpaper layer, bottom-right: two buttons to start today's note or a
// loose one, then a plain text editor for it. Writing needs the keyboard, so while a note is
// open the card asks for keyboard focus on demand; with no note open it takes none. The
// note itself is in Journal. Hidden while the overview is open. Only the card takes pointer
// events.
PanelWindow {
    id: root

    screen: PillState.primaryScreen
    anchors {
        left: WidgetLayout.hasLeft("journal")
        right: WidgetLayout.hasRight("journal")
        top: WidgetLayout.hasTop("journal")
        bottom: WidgetLayout.hasBottom("journal")
    }
    margins {
        left: WidgetLayout.insetX("journal")
        right: WidgetLayout.insetX("journal")
        top: WidgetLayout.insetY("journal")
        bottom: WidgetLayout.insetY("journal")
    }
    implicitWidth: 240
    implicitHeight: card.height

    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-journal"
    // on demand, so a click in the editor takes the keyboard and nothing else does
    WlrLayershell.keyboardFocus: Journal.path !== "" ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    mask: Region { item: card }

    Component.onCompleted: WidgetLayout.register("journal", root)

    visible: WidgetLayout.shown("journal") && !Overview.open
    // Hiding (e.g. Overview) saves clean edits while keeping the note and any conflict intact.
    onVisibleChanged: {
        if (!visible)
            Journal.flush()
        else if (Journal.path !== "" && area.text !== Journal.body)
            area.text = Journal.body
    }

    IpcHandler {
        target: "journal"
        function toggle(): void { WidgetLayout.toggle("journal") }
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    // a note opened from a button takes the keyboard
    Connections {
        target: Journal
        function onPathChanged() {
            if (Journal.path !== "")
                area.forceActiveFocus()
        }
        function onBodyChanged() {
            if (area.text !== Journal.body)
                area.text = Journal.body
        }
    }

    WidgetCard {
        id: card
        width: root.width
        glyph: WidgetLayout.glyphs.journal
        title: "JOURNAL"
        note: Qt.formatDate(clock.date, "ddd, MMM d")
        spacing: 8

        // ── start: today's note or a loose one ─────────────────────
        Row {
            visible: Journal.path === ""
            spacing: 8

            PillButton {
                label: "Daily"
                main: true
                onClicked: Journal.openDaily()
            }
            PillButton {
                label: "New note"
                onClicked: Journal.openNew()
            }
        }

        // ── editor: the note's name, back, and the way out to nvim ──
        Item {
            id: head
            visible: Journal.path !== ""
            width: card.contentWidth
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
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: Journal.path.split("/").pop()
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10)
                elide: Text.ElideMiddle
                horizontalAlignment: Text.AlignRight
            }
        }

        // shown only when the file changed under unsaved edits
        Item {
            id: conflictRow
            visible: Journal.conflict
            width: card.contentWidth
            height: 28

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
                anchors.rightMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                text: "Changed on disk"
                color: Theme.red
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10)
                elide: Text.ElideRight
            }
        }

        // the text wraps to the width and scrolls down; it never scrolls sideways
        ScrollView {
            id: scroll
            visible: Journal.path !== ""
            width: card.contentWidth
            height: 240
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
                font.pixelSize: Theme.fs(12)
                onTextChanged: if (text !== Journal.body) Journal.body = text
                // Escape goes back to the two buttons, and saves on the way
                Keys.onEscapePressed: Journal.leave()
            }
        }
    }
}
