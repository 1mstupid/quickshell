import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Notifications
import "../../services"
import "../common"

// Lightweight notification history panel (`qs ipc call notifications toggle`), positioned
// via `UserSettings.notifyPos`. Displays newest-first tracked notifications with DND mute,
// keyboard navigation, default-action invoke, per-item dismiss, and two-tap clear all.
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
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "notify"
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-notify"

    readonly property int screenW: root.width > 0 ? root.width : (root.screen ? root.screen.width : 1920)
    readonly property int screenH: root.height > 0 ? root.height : (root.screen ? root.screen.height : 1080)
    readonly property int panelW: Math.min(screenW - 24, 360)
    readonly property int rowH: 50
    readonly property int rowGap: 6
    readonly property int headerH: 46
    readonly property int bottomPad: 14

    readonly property var items: Notifications.notifications.values.slice().reverse()
    readonly property int maxListH: Math.max(180, Math.min(380, screenH - 120))
    readonly property int listH: items.length === 0
        ? 56
        : Math.min(maxListH, items.length * rowH + Math.max(0, items.length - 1) * rowGap)

    property real panelH: headerH + listH + bottomPad
    Behavior on panelH {
        enabled: root.visible
        NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
    }

    property real t: 0
    property int selectedIndex: 0
    property bool clearArmed: false

    Timer {
        id: clearArmTimer
        interval: 3000
        onTriggered: root.clearArmed = false
    }

    function disarmClear() {
        clearArmed = false
        clearArmTimer.stop()
    }

    function oneLine(s) {
        return String(s ?? "").replace(/\s*\n+\s*/g, " ").trim()
    }

    function invokeItem(n) {
        if (!n)
            return
        const acts = n.actions
        let defAct = null
        if (acts && acts.length > 0) {
            for (let i = 0; i < acts.length; i++) {
                if (acts[i].identifier === "default") {
                    defAct = acts[i]
                    break
                }
            }
        }
        if (defAct)
            defAct.invoke()
        n.dismiss()
    }

    function openPanel() {
        if (!PillState.claim("notify")) {
            Notifications.hidePanel()
            return
        }
        Sounds.play("open")
        disarmClear()
        selectedIndex = 0
        visible = true
        keyHost.forceActiveFocus()
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function closePanel() {
        if (!visible)
            return
        Sounds.play("close")
        disarmClear()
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
                if (PillState.owner === "notify")
                    PillState.owner = ""
            }
        }
    }

    Connections {
        target: Notifications
        function onPanelOpenChanged() {
            if (Notifications.panelOpen)
                root.openPanel()
            else
                root.closePanel()
        }
        function onCountChanged() {
            if (Notifications.count === 0) {
                root.disarmClear()
                root.selectedIndex = 0
            } else if (root.selectedIndex >= Notifications.count) {
                root.selectedIndex = Notifications.count - 1
            }
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "notify" && root.visible)
                Notifications.hidePanel()
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                Notifications.hidePanel()
        }
    }

    // Keyboard controls:
    //   j/k/Up/Down select, g/G top/bottom, Enter/Space invoke default + dismiss,
    //   d/x/Del dismiss selected, c×2 clear all, m toggle DND mute, Esc disarm/close.
    function handleKey(event): bool {
        const k = event.key
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
        const plain = !ctrl && !shift
        const n = items.length

        if (plain && k === Qt.Key_C && n > 0) {
            if (event.isAutoRepeat)
                return true
            if (clearArmed) {
                disarmClear()
                Sounds.play("close")
                Notifications.clearAll()
            } else {
                clearArmed = true
                clearArmTimer.restart()
                Sounds.play("slide")
            }
            return true
        }
        if (clearArmed)
            disarmClear()

        if (plain && k === Qt.Key_M) {
            if (!event.isAutoRepeat) {
                Notifications.muted = !Notifications.muted
                Sounds.play("toggle")
            }
            return true
        }
        if (n === 0)
            return false

        if (k === Qt.Key_Down || (plain && k === Qt.Key_J)) {
            selectedIndex = Math.min(n - 1, selectedIndex + 1)
            noteList.positionViewAtIndex(selectedIndex, ListView.Contain)
            return true
        }
        if (k === Qt.Key_Up || (plain && k === Qt.Key_K)) {
            selectedIndex = Math.max(0, selectedIndex - 1)
            noteList.positionViewAtIndex(selectedIndex, ListView.Contain)
            return true
        }
        if (k === Qt.Key_Home || (plain && k === Qt.Key_G)) {
            selectedIndex = 0
            noteList.positionViewAtIndex(0, ListView.Beginning)
            return true
        }
        if (k === Qt.Key_End || (shift && !ctrl && k === Qt.Key_G)) {
            selectedIndex = n - 1
            noteList.positionViewAtIndex(selectedIndex, ListView.End)
            return true
        }
        if ((plain && (k === Qt.Key_D || k === Qt.Key_X)) || k === Qt.Key_Delete || k === Qt.Key_Backspace) {
            if (!event.isAutoRepeat) {
                const cur = items[Math.max(0, Math.min(n - 1, selectedIndex))]
                if (cur) {
                    Sounds.play("slide")
                    cur.dismiss()
                }
            }
            return true
        }
        if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
            if (!event.isAutoRepeat) {
                const cur = items[Math.max(0, Math.min(n - 1, selectedIndex))]
                if (cur) {
                    Sounds.play("toggle")
                    invokeItem(cur)
                }
            }
            return true
        }
        return false
    }

    MouseArea {
        anchors.fill: parent
        onClicked: Notifications.hidePanel()
    }

    PanelFrame {
        id: frame
        position: UserSettings.notifyPos
        contentW: root.panelW
        contentH: root.panelH
        progress: root.t

        Item {
            id: keyHost
            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: event => {
                if (event.isAutoRepeat) {
                    event.accepted = true
                    return
                }
                if (root.clearArmed)
                    root.disarmClear()
                else
                    Notifications.hidePanel()
                event.accepted = true
            }
            Keys.onPressed: event => {
                if (root.handleKey(event))
                    event.accepted = true
            }

            // ── Header ─────────────────────────────────────────────────────
            Item {
                id: header
                x: 16
                y: 12
                width: parent.width - 32
                height: 24

                Row {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 7

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Notifications.muted ? "󰂛" : "󰂚"
                        color: Notifications.muted ? Theme.fgFaint : Theme.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconSm
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Notifications"
                        color: Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.DemiBold
                    }
                    Rectangle {
                        visible: Notifications.count > 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(18, countLbl.implicitWidth + 10)
                        height: 18
                        radius: Theme.full(height)
                        color: Theme.surfaceRecessed

                        Text {
                            id: countLbl
                            anchors.centerIn: parent
                            text: String(Notifications.count)
                            color: Theme.fgMuted
                            font.family: Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.DemiBold
                        }
                    }
                }

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    // Do Not Disturb toggle chip
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: dndRow.implicitWidth + 14
                        height: 22
                        radius: Theme.full(height)
                        color: Notifications.muted
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                            : (dndMa.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)
                        border.width: Theme.bw(1)
                        border.color: Notifications.muted ? Qt.alpha(Theme.accent, 0.5) : Theme.surfaceBorder
                        Behavior on color { ColorAnimation { duration: 100 } }

                        Row {
                            id: dndRow
                            anchors.centerIn: parent
                            spacing: 4

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Notifications.muted ? "󰂛" : "󰂚"
                                color: Notifications.muted ? Theme.accent : Theme.fgMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Notifications.muted ? "Muted" : "Mute"
                                color: Notifications.muted ? Theme.fg : Theme.fgMuted
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                                font.weight: Notifications.muted ? Font.DemiBold : Font.Normal
                            }
                        }

                        MouseArea {
                            id: dndMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                Notifications.muted = !Notifications.muted
                                Sounds.play("toggle")
                            }
                            Accessible.role: Accessible.Button
                            Accessible.name: Notifications.muted ? "Unmute notifications" : "Mute notifications"
                        }
                    }

                    // Clear all button
                    Rectangle {
                        visible: Notifications.count > 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: clearLbl.implicitWidth + 14
                        height: 22
                        radius: Theme.full(height)
                        color: root.clearArmed
                            ? Qt.rgba(Theme.alert.r, Theme.alert.g, Theme.alert.b, 0.20)
                            : (clearMa.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)
                        border.width: Theme.bw(1)
                        border.color: root.clearArmed ? Theme.alert : Theme.surfaceBorder
                        Behavior on color { ColorAnimation { duration: 100 } }

                        Text {
                            id: clearLbl
                            anchors.centerIn: parent
                            text: root.clearArmed ? "Clear all?" : "Clear"
                            color: root.clearArmed ? Theme.alert : Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                            font.weight: root.clearArmed ? Font.DemiBold : Font.Normal
                        }

                        MouseArea {
                            id: clearMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.disarmClear()
                                Sounds.play("close")
                                Notifications.clearAll()
                            }
                            Accessible.role: Accessible.Button
                            Accessible.name: "Clear all notifications"
                        }
                    }
                }
            }

            // ── Empty state ────────────────────────────────────────────────
            Text {
                visible: root.items.length === 0
                x: 16
                y: root.headerH
                width: parent.width - 32
                height: root.listH
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: Notifications.muted ? "No notifications · Muted" : "All caught up"
                color: Theme.fgFaint
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
            }

            // ── Notification list ──────────────────────────────────────────
            ListView {
                id: noteList
                visible: root.items.length > 0
                x: 14
                y: root.headerH
                width: parent.width - 28
                height: root.listH
                clip: true
                spacing: root.rowGap
                boundsBehavior: Flickable.StopAtBounds
                model: root.items

                delegate: Rectangle {
                    id: noteRow
                    required property var modelData
                    required property int index
                    readonly property bool sel: root.selectedIndex === index
                    readonly property bool critical: modelData.urgency === NotificationUrgency.Critical

                    width: ListView.view.width
                    height: root.rowH
                    radius: Theme.r(12)
                    color: sel
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, Theme.light ? 0.12 : 0.14)
                        : (noteHover.hovered ? Theme.surfaceHover : Theme.surfaceElevated)
                    border.width: sel ? Theme.bw(1) : (Theme.softSkin ? Theme.bw(1) : 0)
                    border.color: sel ? Theme.accent : Theme.surfaceBorder
                    Behavior on color { ColorAnimation { duration: 100 } }

                    HoverHandler { id: noteHover }

                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            root.selectedIndex = noteRow.index
                            if (mouse.button === Qt.RightButton) {
                                Sounds.play("slide")
                                noteRow.modelData.dismiss()
                            } else {
                                Sounds.play("toggle")
                                root.invokeItem(noteRow.modelData)
                            }
                        }
                    }

                    // Urgency bar
                    Rectangle {
                        x: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: 3
                        height: 26
                        radius: Theme.r(2)
                        color: noteRow.critical ? Theme.red : Theme.accent
                    }

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: dismissBtn.left
                        anchors.leftMargin: 22
                        anchors.rightMargin: 8
                        spacing: 2

                        Text {
                            width: parent.width
                            text: root.oneLine(noteRow.modelData.summary || noteRow.modelData.appName)
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: Theme.fg
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(12)
                            font.weight: Font.DemiBold
                        }

                        Text {
                            width: parent.width
                            text: {
                                const body = root.oneLine(noteRow.modelData.body)
                                return body !== "" ? body : (noteRow.modelData.appName || "")
                            }
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                        }
                    }

                    // Time readout, swapping to dismiss glyph on hover
                    Item {
                        id: dismissBtn
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(22, dismissLbl.implicitWidth + 4)
                        height: 24

                        Text {
                            id: dismissLbl
                            anchors.centerIn: parent
                            text: noteHover.hovered ? "󰅖" : Notifications.timeOf(noteRow.modelData)
                            color: noteHover.hovered ? Theme.fg : Theme.fgFaint
                            font.family: noteHover.hovered ? Theme.fontFamily : Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(noteHover.hovered ? 13 : 10)
                        }

                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -4
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                Sounds.play("slide")
                                noteRow.modelData.dismiss()
                            }
                            Accessible.role: Accessible.Button
                            Accessible.name: "Dismiss " + (noteRow.modelData.summary || "notification")
                        }
                    }
                }
            }
        }
    }
}
