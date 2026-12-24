import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../../services"
import "../common"

// Clipboard history: standalone Overlay window positioned dynamically by
// `UserSettings.clipboardPos` (default: center). Toggled with `qs ipc call clipboard toggle`.
// Enter copies the entry and closes; Ctrl+Delete forgets it.
PanelWindow {
    id: root

    screen: PillState.originScreen
    visible: false

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "clipboard" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-clipboard"

    IpcHandler {
        target: "clipboard"
        function toggle(): void { ClipboardHistory.toggle() }
    }

    // ── Geometry ───────────────────────────────────────────────────────────
    readonly property int maxVisible: 8
    readonly property int itemH: 38
    readonly property int panelW: 400
    // 12 top + 34 search + 8 gap + 8 gap + 14 hint + 14 bottom, plus the rows
    readonly property int chromeH: 90
    readonly property int maxPanelH: chromeH + maxVisible * itemH

    property real t: 0

    property real panelH: chromeH + Math.max(1, Math.min(shown.length, maxVisible)) * itemH
    Behavior on panelH {
        NumberAnimation { duration: 250; easing.type: Easing.OutCubic }
    }

    // ── State ──────────────────────────────────────────────────────────────
    property string searchQuery: ""
    property int selectedIndex: 0
    // where the pointer was last seen: rows that appear under a still pointer do not take the
    // selection, only a pointer that moves does
    property var pointer: null

    readonly property var shown: {
        const q = searchQuery.trim().toLowerCase()
        const all = ClipboardHistory.entries
        return q === "" ? all : all.filter(e => e.preview.toLowerCase().indexOf(q) !== -1)
    }

    // a new search starts at the top; a forgotten or newly read entry keeps the place
    onSearchQueryChanged: selectedIndex = 0
    onShownChanged: {
        selectedIndex = Math.max(0, Math.min(selectedIndex, shown.length - 1))
        Qt.callLater(reveal)
    }

    readonly property color accentFill: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.18)

    // ── Open / close ───────────────────────────────────────────────────────
    function openPanel() {
        if (!PillState.claim("clipboard")) return
        Sounds.play("open")
        searchInput.text = ""
        selectedIndex = 0
        pointer = null
        ClipboardHistory.reload()
        visible = true
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function close() {
        if (!visible) return
        Sounds.play("close")
        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
    }

    NumberAnimation {
        id: morph
        target: root
        property: "t"
        duration: to > 0.5 ? PillState.morphMs : PillState.closeMs
        easing.type: to > 0.5 ? (frame.flush ? PillState.openEase : Easing.OutCubic) : PillState.closeEase
        easing.period: PillState.easePeriod
        onFinished: {
            if (root.t < 0.5) {
                root.visible = false
                if (PillState.owner === "clipboard") PillState.owner = ""
            }
        }
    }

    Connections {
        target: ClipboardHistory
        function onOpenChanged() {
            if (ClipboardHistory.open) root.openPanel()
            else root.close()
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "clipboard" && root.visible)
                ClipboardHistory.hide()
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                ClipboardHistory.hide()
        }
    }

    onVisibleChanged: {
        if (visible) searchInput.forceActiveFocus()
    }

    // ── Actions ────────────────────────────────────────────────────────────
    function copyEntry(entry) {
        if (!entry) return
        ClipboardHistory.copy(entry)
        PillState.flash("Copied")
        ClipboardHistory.hide()
    }

    function forgetEntry(entry) {
        if (entry) ClipboardHistory.remove(entry)
    }

    function reveal() {
        listView.positionViewAtIndex(selectedIndex, ListView.Contain)
    }

    function navigate(delta) {
        const next = Math.max(0, Math.min(shown.length - 1, selectedIndex + delta))
        if (shown.length === 0 || next === selectedIndex) return
        selectedIndex = next
        Sounds.play("slide")
        reveal()
    }

    // Click outside closes the clipboard panel.
    MouseArea {
        anchors.fill: parent
        onClicked: ClipboardHistory.hide()
    }

    // ── Card ───────────────────────────────────────────────────────────────
    PanelFrame {
        id: frame
        position: UserSettings.clipboardPos
        contentW: root.panelW
        contentH: root.panelH
        anchorH: root.maxPanelH
        progress: root.t

        Column {
            anchors {
                top: parent.top
                topMargin: 12
                left: parent.left
                leftMargin: 12
                right: parent.right
                rightMargin: 12
            }
            spacing: 8

            // ── Search line, with the match count on the right ─────────────
            Item {
                width: parent.width
                height: 34

                Text {
                    id: searchGlyph
                    anchors.left: parent.left
                    anchors.leftMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰅍"
                    color: Theme.primary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.iconLg
                }

                TextInput {
                    id: searchInput
                    anchors.left: searchGlyph.right
                    anchors.leftMargin: 10
                    anchors.right: countText.left
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    color: Theme.fg
                    selectionColor: root.accentFill
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(13)
                    clip: true

                    onTextChanged: root.searchQuery = text

                    Keys.onPressed: function (event) {
                        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0

                        if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab
                                || (ctrl && (event.key === Qt.Key_P || event.key === Qt.Key_K))) {
                            root.navigate(-1)
                        } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab
                                || (ctrl && (event.key === Qt.Key_N || event.key === Qt.Key_J))) {
                            root.navigate(1)
                        } else if (ctrl && event.key === Qt.Key_U) {
                            root.navigate(-root.maxVisible)
                        } else if (ctrl && event.key === Qt.Key_D) {
                            root.navigate(root.maxVisible)
                        } else if (event.key === Qt.Key_Home) {
                            root.navigate(-root.shown.length)
                        } else if (event.key === Qt.Key_End) {
                            root.navigate(root.shown.length)
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            root.copyEntry(root.shown[root.selectedIndex])
                        } else if (ctrl && (event.key === Qt.Key_Delete
                                || (event.key === Qt.Key_Backspace && searchInput.text === ""))) {
                            root.forgetEntry(root.shown[root.selectedIndex])
                        } else if (event.key === Qt.Key_Escape) {
                            ClipboardHistory.hide()
                        } else {
                            return
                        }
                        event.accepted = true
                    }
                }

                Text {
                    id: countText
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.shown.length + " / " + ClipboardHistory.entries.length
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilyAlt
                    font.pixelSize: Theme.fs(11)
                    font.features: ({ "tnum": 1 })
                }
            }

            // ── History rows ───────────────────────────────────────────────
            ListView {
                id: listView
                width: parent.width
                height: Math.max(1, Math.min(root.shown.length, root.maxVisible)) * root.itemH
                model: root.shown
                clip: true
                interactive: false

                Text {
                    anchors.centerIn: parent
                    visible: root.shown.length === 0
                    text: ClipboardHistory.entries.length === 0 ? "Nothing copied yet" : "No matches"
                    color: Theme.fgFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(13)
                }

                MouseArea {
                    anchors.fill: parent
                    property real wheelSum: 0
                    onWheel: wheel => {
                        wheelSum += wheel.angleDelta.y
                        while (Math.abs(wheelSum) >= 120) {
                            root.navigate(wheelSum < 0 ? 1 : -1)
                            wheelSum += wheelSum < 0 ? 120 : -120
                        }
                    }
                }

                delegate: Rectangle {
                    id: row
                    required property var modelData
                    required property int index
                    readonly property bool sel: root.selectedIndex === row.index

                    width: listView.width
                    height: root.itemH
                    radius: Theme.r(10)
                    color: sel ? root.accentFill : "transparent"

                    Text {
                        anchors.left: parent.left
                        anchors.right: hint.left
                        anchors.leftMargin: 12
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.modelData.preview
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        color: Theme.fg
                        opacity: row.sel ? 1 : 0.8
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(13)
                    }

                    Text {
                        id: hint
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: "↵"
                        visible: row.sel
                        color: Theme.fg
                        opacity: 0.7
                        font.family: Theme.fontFamilyAlt
                        font.pixelSize: Theme.fs(12)
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onPositionChanged: mouse => {
                            const p = mapToItem(null, mouse.x, mouse.y)
                            const last = root.pointer
                            root.pointer = p
                            if (last !== null && (last.x !== p.x || last.y !== p.y))
                                root.selectedIndex = row.index
                        }
                        onClicked: root.copyEntry(row.modelData)
                    }
                }
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: "↵ copy    ^⌫ delete    esc close"
                color: Theme.fgFaint
                font.family: Theme.fontFamilyAlt
                font.pixelSize: Theme.fs(10)
            }
        }
    }
}
