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
    WlrLayershell.keyboardFocus: root.open && PillState.owner === "powermenu" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "qs-powermenu-noanim"

    property bool open: false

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
    // Keep action order intact: activate(i) dispatches positionally by index.
    readonly property var actions: [
        { label: "Suspend",   icon: "󰒲", hold: true,  danger: false },
        { label: "Lock",      icon: "󰌾", hold: false, danger: false },
        { label: "Reboot",    icon: "󰜉", hold: true,  danger: true  },
        { label: "Power off", icon: "󰐥", hold: true,  danger: true  }
    ]
    // Default to index 1 (Lock) so opening the menu never pre-selects Suspend.
    property int selectedIndex: 1
    readonly property int buttonCount: actions.length
    readonly property var currentAction: actions[selectedIndex]

    // Hold & two-tap confirm state for gated actions: active row index, 0..1 fill progress,
    // and armed row index (short tap / Neru single-click arms; second tap confirms).
    property int holdIndex: -1
    property real holdProgress: 0
    readonly property int holdMs: 1000
    property int pressedIndex: -1
    property int armedIndex: -1

    Timer {
        id: armTimer
        interval: 3000
        onTriggered: root.armedIndex = -1
    }

    function activate(i) {
        switch (i) {
            case 0: runAndClose(procSuspend); break
            case 1: runAndClose(procLock); break
            case 2: runAndClose(procReboot); break
            case 3: runAndClose(procShutdown); break
        }
    }

    function disarm() {
        armTimer.stop()
        armedIndex = -1
    }

    function startPress(i) {
        if (!actions[i].hold) {
            disarm()
            pressedIndex = i
            return
        }
        // Second tap on an already-armed hold action confirms on release (supports Neru single clicks).
        if (armedIndex === i) {
            pressedIndex = i
            return
        }
        disarm()
        holdIndex = i
        Sounds.play("slide")
        holdAnim.restart()
    }

    function endPress(allowActivate) {
        if (pressedIndex >= 0) {
            const i = pressedIndex
            pressedIndex = -1
            if (allowActivate) {
                disarm()
                activate(i)
            }
            return
        }
        if (holdIndex >= 0) {
            const i = holdIndex
            cancelHold()
            if (allowActivate) {
                armedIndex = i
                armTimer.restart()
                Sounds.play("slide")
            }
        }
    }

    function cancelHold() {
        holdAnim.stop()
        holdIndex = -1
        holdProgress = 0
    }

    function moveSelection(delta) {
        pressedIndex = -1
        cancelHold()
        disarm()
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
            root.disarm()
            Sounds.play("toggle")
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
        selectedIndex = 1
        pointer = null
        pressedIndex = -1
        cancelHold()
        disarm()
        open = true
        visible = true
        uptimeProc.running = true
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function closeMenu() {
        open = false
        if (root.visible)
            Sounds.play("close")
        pressedIndex = -1
        cancelHold()
        disarm()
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
                const d = Math.floor(s / 86400)
                const h = Math.floor((s % 86400) / 3600)
                const m = Math.floor((s % 3600) / 60)
                root.uptimeText = d > 0 ? (d + "d " + h + "h") : ((h > 0 ? h + "h " : "") + m + "m")
            }
        }
    }

    // ── Process runners ──────────────────────────────────────────────────────
    function reportPowerError(label, errText, exitCode) {
        const msg = (errText || "").trim().split("\n")[0] || ("Exited with code " + exitCode)
        Quickshell.execDetached(["notify-send", "-a", "Power", "-u", "critical", label + " failed", msg])
    }

    Process {
        id: procSuspend
        property string errOut: ""
        command: ["systemctl", "suspend"]
        stderr: StdioCollector { onStreamFinished: procSuspend.errOut = text }
        onExited: code => { if (code !== 0) root.reportPowerError("Suspend", errOut, code) }
    }
    Process { id: procLock; command: ["quickshell", "-p", Quickshell.shellDir, "ipc", "call", "lock", "lock"] }
    Process {
        id: procReboot
        property string errOut: ""
        command: ["systemctl", "reboot"]
        stderr: StdioCollector { onStreamFinished: procReboot.errOut = text }
        onExited: code => { if (code !== 0) root.reportPowerError("Reboot", errOut, code) }
    }
    Process {
        id: procShutdown
        property string errOut: ""
        command: ["systemctl", "poweroff"]
        stderr: StdioCollector { onStreamFinished: procShutdown.errOut = text }
        onExited: code => { if (code !== 0) root.reportPowerError("Power off", errOut, code) }
    }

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
                if (k === Qt.Key_Up || k === Qt.Key_K || k === Qt.Key_Backtab) {
                    root.moveSelection(-1)
                    event.accepted = true
                } else if (k === Qt.Key_Down || k === Qt.Key_J || k === Qt.Key_Tab) {
                    root.moveSelection(1)
                    event.accepted = true
                } else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
                    if (!event.isAutoRepeat && root.holdIndex < 0 && root.pressedIndex < 0)
                        root.startPress(root.selectedIndex)
                    event.accepted = true
                }
            }
            Keys.onReleased: function (event) {
                if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space)
                        && !event.isAutoRepeat)
                    root.endPress(true)
            }
            Keys.onEscapePressed: {
                if (root.armedIndex >= 0) {
                    root.disarm()
                    return
                }
                PowerMenuState.hide()
            }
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
                        armed: root.armedIndex === index
                        progress: root.holdIndex === index ? root.holdProgress : 0
                        onHoverMoved: {
                            if (root.holdIndex < 0 && root.pressedIndex < 0 && root.selectedIndex !== index) {
                                root.disarm()
                                root.selectedIndex = index
                            }
                        }
                        onPressStarted: {
                            root.selectedIndex = index
                            root.startPress(index)
                        }
                        onPressEnded: inside => root.endPress(inside)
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
                    text: root.armedIndex === root.selectedIndex ? "↵ confirm" : (root.currentAction.hold ? "hold ↵" : "↵")
                    color: root.armedIndex === root.selectedIndex ? Theme.alert : Theme.fgFaint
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
        property bool armed: false
        property real progress: 0

        signal hoverMoved()
        signal pressStarted()
        signal pressEnded(bool inside)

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
            text: row.holding ? "holding…" : row.armed ? "tap again" : "hold"
            color: row.armed ? row.tintColor : row.holding ? Theme.fgMuted : Theme.fgFaint
            font.family: Theme.fontFamilyAlt
            font.pixelSize: Theme.fs(11)
            font.weight: row.armed ? Font.DemiBold : Font.Normal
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
            onReleased: row.pressEnded(containsMouse)
            onCanceled: row.pressEnded(false)
            onContainsMouseChanged: {
                if (!containsMouse && pressed)
                    row.pressEnded(false)
            }
        }
    }
}
