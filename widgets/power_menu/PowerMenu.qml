import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import QtQuick
import "../../services"
import "../common"

// Power menu: standalone Overlay window positioned by `UserSettings.powerMenuPos`
// (default: left). Uses the launcher's row grammar: every action is named upfront,
// Lock triggers immediately, and Suspend/Reboot/Power off fill the row while held.
// Toggled by `qs ipc call powermenu toggle`.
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
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "powermenu" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "qs-powermenu-noanim"

    readonly property int pad: 12
    readonly property int rowH: 42
    readonly property int rowGap: 4
    readonly property int panelW: 248
    // 4 rows + gaps + divider + footer + vertical padding
    readonly property int panelH: pad * 2 + actions.length * rowH + (actions.length - 1) * rowGap + 8 + 1 + 8 + 16

    // 0 = closed, 1 = open
    property real t: 0

    // Where the pointer was last seen so a still cursor never steals keyboard selection.
    property var pointer: null

    // ── Actions ──────────────────────────────────────────────────────────────
    readonly property var actions: [
        { label: "Suspend",   icon: "󰒲", hold: true,  danger: false },
        { label: "Lock",      icon: "󰌾", hold: false, danger: false },
        { label: "Reboot",    icon: "󰜉", hold: true,  danger: false },
        { label: "Power off", icon: "󰐥", hold: true,  danger: true  }
    ]
    property int selectedIndex: 0
    readonly property int buttonCount: actions.length
    readonly property var currentAction: actions[selectedIndex]

    // Hold state for destructive actions: active row index and 0..1 fill progress.
    property int holdIndex: -1
    property real holdProgress: 0
    readonly property int holdMs: 1000

    function activate(i) {
        switch (i) {
            case 0: runAndClose(procSuspend); break
            case 1: runAndClose(procLock); break
            case 2: runAndClose(procReboot); break
            case 3: runAndClose(procShutdown); break
        }
    }

    function startHold(i) {
        if (!actions[i].hold) {
            activate(i)
            return
        }
        holdIndex = i
        holdAnim.restart()
    }

    function cancelHold() {
        holdAnim.stop()
        holdIndex = -1
        holdProgress = 0
    }

    function moveSelection(delta) {
        cancelHold()
        selectedIndex = (selectedIndex + delta + buttonCount) % buttonCount
        Sounds.play("slide")
    }

    NumberAnimation {
        id: holdAnim
        target: root
        property: "holdProgress"
        from: 0
        to: 1
        duration: root.holdMs
        onFinished: {
            const i = root.holdIndex
            root.cancelHold()
            root.activate(i)
        }
    }

    IpcHandler {
        target: "powermenu"
        function toggle(): void { PowerMenuState.toggle() }
    }

    // ── Open / close ─────────────────────────────────────────────────────────
    function openMenu() {
        if (!PillState.claim("powermenu"))
            return
        Sounds.play("open")
        selectedIndex = 0
        pointer = null
        cancelHold()
        visible = true
        uptimeProc.running = true
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function closeMenu() {
        if (root.visible)
            Sounds.play("close")
        cancelHold()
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
                if (PillState.owner === "powermenu")
                    PillState.owner = ""
            }
        }
    }

    Connections {
        target: PowerMenuState
        function onPowerVisibleChanged() {
            if (PowerMenuState.powerVisible)
                root.openMenu()
            else
                root.closeMenu()
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "powermenu" && root.visible)
                PowerMenuState.hide()
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                PowerMenuState.hide()
        }
    }

    onVisibleChanged: {
        if (visible)
            keyHost.forceActiveFocus()
    }

    // ── Uptime, read each time the menu opens ───────────────────────────────
    property string uptimeText: ""

    Process {
        id: uptimeProc
        command: ["cat", "/proc/uptime"]
        stdout: StdioCollector {
            onStreamFinished: {
                const s = Math.floor(parseFloat(text) || 0)
                const h = Math.floor(s / 3600)
                const m = Math.floor((s % 3600) / 60)
                root.uptimeText = (h > 0 ? h + "h " : "") + m + "m"
            }
        }
    }

    // ── Process runners ──────────────────────────────────────────────────────
    Process { id: procSuspend; command: ["systemctl", "suspend"] }
    Process { id: procLock; command: ["quickshell", "-p", Quickshell.shellDir, "ipc", "call", "lock", "lock"] }
    Process { id: procReboot; command: ["systemctl", "reboot"] }
    Process { id: procShutdown; command: ["systemctl", "poweroff"] }

    function runAndClose(proc) {
        PowerMenuState.hide()
        proc.running = true
    }

    // Click outside closes the menu.
    MouseArea {
        anchors.fill: parent
        onClicked: PowerMenuState.hide()
    }

    PanelFrame {
        id: frame
        position: UserSettings.powerMenuPos
        contentW: root.panelW
        contentH: root.panelH
        progress: root.t

        Item {
            id: keyHost
            anchors.fill: parent
            focus: true

            Keys.onPressed: function (event) {
                const k = event.key
                if (k === Qt.Key_Up || k === Qt.Key_Left || k === Qt.Key_K || k === Qt.Key_H || k === Qt.Key_Backtab) {
                    root.moveSelection(-1)
                    event.accepted = true
                } else if (k === Qt.Key_Down || k === Qt.Key_Right || k === Qt.Key_J || k === Qt.Key_L || k === Qt.Key_Tab) {
                    root.moveSelection(1)
                    event.accepted = true
                } else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
                    if (!event.isAutoRepeat && root.holdIndex < 0)
                        root.startHold(root.selectedIndex)
                    event.accepted = true
                }
            }
            Keys.onReleased: function (event) {
                if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space)
                        && !event.isAutoRepeat)
                    root.cancelHold()
            }
            Keys.onEscapePressed: PowerMenuState.hide()
        }

        Column {
            anchors {
                fill: parent
                margins: root.pad
            }
            spacing: 0

            Column {
                width: parent.width
                spacing: root.rowGap

                Repeater {
                    model: root.actions

                    PowerRow {
                        required property var modelData
                        required property int index
                        width: parent.width
                        height: root.rowH
                        label: modelData.label
                        icon: modelData.icon
                        hold: modelData.hold
                        danger: modelData.danger
                        selected: root.selectedIndex === index
                        holding: root.holdIndex === index
                        progress: root.holdIndex === index ? root.holdProgress : 0
                        onHoverMoved: {
                            if (root.holdIndex < 0 && root.selectedIndex !== index)
                                root.selectedIndex = index
                        }
                        onPressStarted: {
                            root.selectedIndex = index
                            root.startHold(index)
                        }
                        onPressEnded: if (hold) root.cancelHold()
                    }
                }
            }

            Item { width: 1; height: 8 }

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.surfaceBorder
            }

            Item { width: 1; height: 8 }

            Item {
                width: parent.width
                height: 16

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.uptimeText !== ""
                    text: "up " + root.uptimeText
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(11)
                    font.features: ({ "tnum": 1 })
                }

                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.currentAction.hold ? "hold ↵" : "↵"
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilyAlt
                    font.pixelSize: Theme.fs(11)
                }
            }
        }
    }

    // ── Inner component: one action row with left-to-right hold fill ─────────
    component PowerRow: Item {
        id: row
        required property string label
        required property string icon
        required property bool hold
        required property bool danger
        property bool selected: false
        property bool holding: false
        property real progress: 0

        signal hoverMoved()
        signal pressStarted()
        signal pressEnded()

        readonly property color tintColor: row.danger ? Theme.alert : Theme.primary
        readonly property color selectedBg: Qt.alpha(tintColor, Theme.light ? 0.16 : 0.18)
        readonly property color progressBg: Qt.alpha(tintColor, Theme.light ? 0.28 : 0.36)

        Rectangle {
            id: rowBg
            anchors.fill: parent
            radius: Theme.r(10)
            color: row.selected ? row.selectedBg : "transparent"
            Behavior on color { ColorAnimation { duration: 100 } }
        }

        // Clipped rounded progress fill sweeping left-to-right across the row while held.
        Item {
            anchors.left: rowBg.left
            anchors.top: rowBg.top
            anchors.bottom: rowBg.bottom
            width: Math.round(rowBg.width * row.progress)
            clip: true
            visible: row.progress > 0

            Rectangle {
                width: rowBg.width
                height: rowBg.height
                radius: rowBg.radius
                color: row.progressBg
            }
        }

        Item {
            id: iconBox
            anchors.left: parent.left
            anchors.leftMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            width: 20
            height: 20

            Text {
                anchors.centerIn: parent
                text: row.icon
                color: row.selected ? row.tintColor : Qt.alpha(Theme.fg, 0.72)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(15)
                Behavior on color { ColorAnimation { duration: 100 } }
            }
        }

        Text {
            anchors.left: iconBox.right
            anchors.leftMargin: 10
            anchors.right: holdHint.visible ? holdHint.left : parent.right
            anchors.rightMargin: holdHint.visible ? 8 : 12
            anchors.verticalCenter: parent.verticalCenter
            text: row.label
            elide: Text.ElideRight
            color: Theme.fg
            opacity: row.selected ? 1.0 : 0.8
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(13)
            font.weight: row.selected ? Font.Medium : Font.Normal
        }

        Text {
            id: holdHint
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            visible: row.hold
            text: row.holding ? "holding…" : "hold"
            color: row.holding ? Theme.fgMuted : Theme.fgFaint
            font.family: Theme.fontFamilyAlt
            font.pixelSize: Theme.fs(11)
        }

        Accessible.role: Accessible.Button
        Accessible.name: row.label

        HoverHandler {
            cursorShape: Qt.PointingHandCursor
            onPointChanged: {
                if (!hovered)
                    return
                const p = point.scenePosition
                const last = root.pointer
                root.pointer = Qt.point(p.x, p.y)
                if (last !== null && (last.x !== p.x || last.y !== p.y))
                    row.hoverMoved()
            }
        }

        MouseArea {
            id: ma
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onPressed: row.pressStarted()
            onReleased: row.pressEnded()
            onCanceled: row.pressEnded()
            onContainsMouseChanged: {
                if (!containsMouse && pressed && row.hold)
                    row.pressEnded()
            }
        }
    }
}
