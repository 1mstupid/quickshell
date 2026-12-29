import QtQuick
import "../../services"
import "../../services/data/NoteFormat.js" as NoteFormat

// Reusable scrollable markdown-lite Notes card + in-place multi-line TextEdit editor.
// Shared across TaskFocusView (full split/expanded workbench) and compact note cards
// in Today, Inbox, and Projects/Goals.
Rectangle {
    id: card

    property string text: ""
    property string title: "NOTES"
    property string placeholder: "Write notes, ingredients, checklists, or links…"
    property bool showHeader: true
    property bool expandable: false
    property bool expanded: false
    property bool compact: false
    property bool editing: false

    readonly property bool editActive: editing || plainEdit.activeFocus
    readonly property var stats: NoteFormat.noteStats(text)
    readonly property real padX: compact ? 10 : 12
    readonly property real headerH: showHeader ? (compact ? 24 : 28) : 0
    readonly property real footerH: editing ? 30 : 0
    readonly property real preferredHeight: {
        if (editing)
            return headerH + Math.max(92, plainEdit.implicitHeight + 22) + footerH + (compact ? 10 : 14)
        return headerH + Math.max(24, richView.implicitHeight + (compact ? 14 : 20))
    }

    signal committed(string newText)
    signal cancelled()
    signal toggleExpandRequested()
    signal editRequested()

    radius: Theme.r(compact ? 9 : 12)
    color: editing
        ? Qt.alpha(Theme.accent, Theme.light ? 0.09 : 0.08)
        : (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.04))
    border.width: Theme.bw(1)
    border.color: editing ? Theme.accent : Theme.surfaceBorder
    Behavior on border.color { ColorAnimation { duration: 120 } }
    Behavior on color { ColorAnimation { duration: 120 } }

    // Convert QML color to CSS string safe for Qt RichText HTML.
    function _cssColor(c) {
        const r = Math.round(c.r * 255)
        const g = Math.round(c.g * 255)
        const b = Math.round(c.b * 255)
        if (c.a < 0.999)
            return "rgba(" + r + "," + g + "," + b + "," + c.a.toFixed(3) + ")"
        const hex = ((1 << 24) | (r << 16) | (g << 8) | b).toString(16).slice(1)
        return "#" + hex
    }

    readonly property string renderedHtml: NoteFormat.toRichHtml(text, {
        fg: _cssColor(Theme.fg),
        fgMuted: _cssColor(Theme.fgMuted),
        fgFaint: _cssColor(Theme.fgFaint),
        accent: _cssColor(Theme.accent),
        codeBg: _cssColor(Qt.alpha(Theme.fg, 0.09))
    })

    function startEdit(initialText) {
        const seed = initialText !== undefined ? String(initialText) : String(card.text || "")
        editing = true
        plainEdit.text = seed
        editFlick.contentY = 0
        Qt.callLater(() => {
            plainEdit.forceActiveFocus()
            plainEdit.cursorPosition = plainEdit.text.length
        })
    }

    function commitEdit() {
        if (!editing) return
        const value = plainEdit.text.trim()
        editing = false
        plainEdit.focus = false
        committed(value)
    }

    function cancelEdit() {
        if (!editing) return
        editing = false
        plainEdit.focus = false
        plainEdit.text = ""
        cancelled()
    }

    function scrollBy(delta) {
        const flick = editing ? editFlick : viewFlick
        const maxY = Math.max(0, flick.contentHeight - flick.height)
        flick.contentY = Math.max(0, Math.min(maxY, flick.contentY + delta))
    }

    function scrollToTop() {
        viewFlick.contentY = 0
        editFlick.contentY = 0
    }

    // Keep edit cursor visible inside editFlick as the user types or navigates lines.
    function _ensureCursorVisible(r) {
        if (!editFlick || editFlick.height <= 0) return
        const pad = 10
        if (editFlick.contentY > r.y - pad)
            editFlick.contentY = Math.max(0, r.y - pad)
        else if (editFlick.contentY + editFlick.height < r.y + r.height + pad)
            editFlick.contentY = Math.max(0, r.y + r.height + pad - editFlick.height)
    }

    // ── Header Bar ───────────────────────────────────────────────────────────
    Item {
        id: headerBar
        visible: card.showHeader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: card.padX
        anchors.rightMargin: card.padX
        anchors.topMargin: card.compact ? 4 : 6
        height: card.showHeader ? (card.compact ? 22 : 24) : 0

        Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: 7

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "󰠮"
                color: card.editing ? Theme.accent : Theme.fgMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: card.title
                color: card.editing ? Theme.accent : Theme.fgMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(9)
                font.bold: true
                font.letterSpacing: 1.2
            }

            Text {
                visible: !card.editing && card.stats.lines > 0
                anchors.verticalCenter: parent.verticalCenter
                text: card.stats.lines === 1
                    ? (card.stats.words + " words")
                    : (card.stats.lines + " lines")
                color: Theme.fgFaint
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(9.5)
                font.features: ({ "tnum": 1 })
            }
        }

        // Right-side tactile action pills (Expand + Edit)
        Row {
            visible: !card.editing
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 5

            Rectangle {
                visible: card.expandable
                width: expRow.implicitWidth + 12
                height: 20
                radius: Theme.r(6)
                color: card.expanded
                    ? Qt.alpha(Theme.accent, 0.20)
                    : Qt.alpha(Theme.fg, expMa.containsMouse ? 0.13 : 0.06)
                Behavior on color { ColorAnimation { duration: 100 } }

                Row {
                    id: expRow
                    anchors.centerIn: parent
                    spacing: 4
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: card.expanded ? "󰁌" : "󰊓"
                        color: card.expanded ? Theme.accent : Theme.fgMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: card.expanded ? "Split" : "Expand"
                        color: card.expanded ? Theme.accent : Theme.fgMuted
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(9.5)
                        font.weight: Font.Medium
                    }
                }

                MouseArea {
                    id: expMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.toggleExpandRequested()
                }
            }

            Rectangle {
                width: editRow.implicitWidth + 12
                height: 20
                radius: Theme.r(6)
                color: Qt.alpha(Theme.fg, editBtnMa.containsMouse ? 0.14 : 0.06)
                Behavior on color { ColorAnimation { duration: 100 } }

                Row {
                    id: editRow
                    anchors.centerIn: parent
                    spacing: 4
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰏫"
                        color: Theme.fgMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Edit"
                        color: Theme.fgMuted
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(9.5)
                        font.weight: Font.Medium
                    }
                }

                MouseArea {
                    id: editBtnMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        card.editRequested()
                        card.startEdit(card.text)
                    }
                }
            }
        }
    }

    Rectangle {
        id: headerRule
        visible: card.showHeader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: headerBar.bottom
        anchors.topMargin: card.compact ? 4 : 5
        anchors.leftMargin: card.padX
        anchors.rightMargin: card.padX
        height: 1
        color: Theme.surfaceBorder
    }

    // ── Read-Only Styled RichText Viewer ─────────────────────────────────────
    Flickable {
        id: viewFlick
        visible: !card.editing
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: card.showHeader ? headerRule.bottom : parent.top
        anchors.bottom: parent.bottom
        anchors.leftMargin: card.padX
        anchors.rightMargin: card.padX + (viewScrollBar.visible ? 6 : 0)
        anchors.topMargin: card.compact ? 6 : 8
        anchors.bottomMargin: card.compact ? 6 : 8
        clip: true
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: richView.implicitHeight + 4

        TextEdit {
            id: richView
            width: viewFlick.width
            readOnly: true
            activeFocusOnPress: false
            selectByMouse: true
            wrapMode: TextEdit.WordWrap
            textFormat: TextEdit.RichText
            text: card.renderedHtml
            color: Theme.fgMuted
            selectionColor: Qt.alpha(Theme.accent, 0.32)
            selectedTextColor: Theme.fg
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(card.compact ? 11 : 12)
            onLinkActivated: link => Qt.openUrlExternally(link)
        }
    }

    // Subtle slim scrollbar indicator for read mode
    Item {
        id: viewScrollBar
        visible: !card.editing && viewFlick.contentHeight > viewFlick.height + 2
        anchors.right: parent.right
        anchors.rightMargin: 4
        anchors.top: viewFlick.top
        anchors.bottom: viewFlick.bottom
        width: 3

        Rectangle {
            readonly property real ratio: Math.min(1, viewFlick.height / Math.max(1, viewFlick.contentHeight))
            readonly property real thumbH: Math.max(22, parent.height * ratio)
            readonly property real maxY: Math.max(1, viewFlick.contentHeight - viewFlick.height)
            y: Math.round((parent.height - thumbH) * Math.max(0, Math.min(1, viewFlick.contentY / maxY)))
            width: parent.width
            height: thumbH
            radius: Theme.full(width)
            color: Qt.alpha(Theme.fg, 0.24)
        }
    }

    // Soft bottom cue when more note content scrolls below the fold
    Rectangle {
        visible: !card.editing && viewFlick.contentHeight > viewFlick.height + 6 && !viewFlick.atYEnd
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: 1
        anchors.rightMargin: 1
        anchors.bottomMargin: 1
        height: 18
        radius: card.radius
        gradient: Gradient {
            GradientStop { position: 0.0; color: "transparent" }
            GradientStop { position: 1.0; color: Qt.alpha(Theme.bg, 0.55) }
        }
    }

    // ── Multi-Line In-Place Editor ───────────────────────────────────────────
    Flickable {
        id: editFlick
        visible: card.editing
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: card.showHeader ? headerRule.bottom : parent.top
        anchors.bottom: editFooter.top
        anchors.leftMargin: card.padX
        anchors.rightMargin: card.padX + (editScrollBar.visible ? 6 : 0)
        anchors.topMargin: card.compact ? 6 : 8
        anchors.bottomMargin: 6
        clip: true
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: Math.max(height, plainEdit.implicitHeight + 12)

        TextEdit {
            id: plainEdit
            width: editFlick.width
            height: Math.max(editFlick.height, implicitHeight + 8)
            wrapMode: TextEdit.WordWrap
            textFormat: TextEdit.PlainText
            selectByMouse: true
            color: Theme.fg
            selectionColor: Qt.alpha(Theme.accent, 0.35)
            selectedTextColor: Theme.fg
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(card.compact ? 11.5 : 12)

            onCursorRectangleChanged: card._ensureCursorVisible(cursorRectangle)

            Keys.onPressed: event => {
                if ((event.modifiers & Qt.ControlModifier) !== 0
                    && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                    card.commitEdit()
                    event.accepted = true
                    return
                }
                if (event.key === Qt.Key_Escape) {
                    card.cancelEdit()
                    event.accepted = true
                    return
                }
            }

            Text {
                visible: plainEdit.text === ""
                anchors.left: parent.left
                anchors.top: parent.top
                width: parent.width
                wrapMode: Text.WordWrap
                text: card.placeholder
                color: Theme.fgFaint
                font: plainEdit.font
            }
        }
    }

    // Slim scrollbar for edit mode
    Item {
        id: editScrollBar
        visible: card.editing && editFlick.contentHeight > editFlick.height + 2
        anchors.right: parent.right
        anchors.rightMargin: 4
        anchors.top: editFlick.top
        anchors.bottom: editFlick.bottom
        width: 3

        Rectangle {
            readonly property real ratio: Math.min(1, editFlick.height / Math.max(1, editFlick.contentHeight))
            readonly property real thumbH: Math.max(22, parent.height * ratio)
            readonly property real maxY: Math.max(1, editFlick.contentHeight - editFlick.height)
            y: Math.round((parent.height - thumbH) * Math.max(0, Math.min(1, editFlick.contentY / maxY)))
            width: parent.width
            height: thumbH
            radius: Theme.full(width)
            color: Qt.alpha(Theme.accent, 0.38)
        }
    }

    // Edit footer action bar
    Item {
        id: editFooter
        visible: card.editing
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: card.padX
        anchors.rightMargin: card.padX
        anchors.bottomMargin: 5
        height: card.editing ? 24 : 0

        Text {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: card.width < 380 ? "Ctrl+Enter save · Esc" : "Enter newline  ·  Ctrl+Enter save  ·  Esc cancel"
            color: Theme.fgFaint
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(9.5)
        }

        Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6

            Rectangle {
                width: cancelTxt.implicitWidth + 14
                height: 20
                radius: Theme.r(6)
                color: Qt.alpha(Theme.fg, cancelMa.containsMouse ? 0.14 : 0.07)
                Text {
                    id: cancelTxt
                    anchors.centerIn: parent
                    text: "Cancel"
                    color: Theme.fgMuted
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(10)
                }
                MouseArea {
                    id: cancelMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.cancelEdit()
                }
            }

            Rectangle {
                width: saveTxt.implicitWidth + 16
                height: 20
                radius: Theme.r(6)
                color: saveMa.containsMouse ? Qt.lighter(Theme.accent, 1.08) : Theme.accent
                Text {
                    id: saveTxt
                    anchors.centerIn: parent
                    text: "Save"
                    color: Theme.onAccent
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Medium
                }
                MouseArea {
                    id: saveMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.commitEdit()
                }
            }
        }
    }
}
