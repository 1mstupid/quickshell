import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import QtQuick
import "../../services"
import "../common"
import "../focus_notch"

// Power menu: standalone Overlay window positioned by `UserSettings.powerMenuPos`
// (default: vertical left sidebar). Switches automatically between a vertical column
// on left/right edges and a horizontal row on top/bottom/center.
// Reboot, Suspend, and Power off require a hold (Enter or mouse press) to trigger.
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

    // Left/right sidebar uses a slim vertical layout; top/bottom/center stays horizontal.
    readonly property bool vertical: UserSettings.powerMenuPos === "left" || UserSettings.powerMenuPos === "right"
    readonly property int panelW: vertical ? 96 : 236
    readonly property int panelH: vertical ? 276 : 104

    // 0 = closed, 1 = open
    property real t: 0

    // ── Actions ──────────────────────────────────────────────────────────────
    readonly property var actions: [
        { label: "Suspend", icon: "󰒲", hold: true },
        { label: "Lock", icon: "󰌾", hold: false },
        { label: "Reboot", icon: "󰜉", hold: true },
        { label: "Power off", icon: "󰐥", hold: true }
    ]
    property int selectedIndex: 0
    readonly property int buttonCount: actions.length

    // Hold state for destructive actions: active button index and 0..1 fill progress.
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
        selectedIndex = 0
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
        duration: PillState.morphMs
        easing.type: frame.flush ? PillState.openEase : Easing.OutCubic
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
                if (k === Qt.Key_Left || k === Qt.Key_Up || k === Qt.Key_H || k === Qt.Key_K) {
                    root.cancelHold()
                    root.selectedIndex = (root.selectedIndex - 1 + root.buttonCount) % root.buttonCount
                    event.accepted = true
                } else if (k === Qt.Key_Right || k === Qt.Key_Down || k === Qt.Key_L || k === Qt.Key_J) {
                    root.cancelHold()
                    root.selectedIndex = (root.selectedIndex + 1) % root.buttonCount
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
            anchors.centerIn: parent
            width: parent.width - 16
            spacing: 10

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Up " + root.uptimeText
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(10)
            }

            // Flips automatically between 1 column (left/right sidebar) and 4 columns (horizontal).
            Grid {
                anchors.horizontalCenter: parent.horizontalCenter
                columns: root.vertical ? 1 : root.buttonCount
                spacing: 10

                Repeater {
                    model: root.actions

                    PowerButton {
                        required property var modelData
                        required property int index
                        label: modelData.label
                        icon: modelData.icon
                        hold: modelData.hold
                        selected: root.selectedIndex === index
                        progress: root.holdIndex === index ? root.holdProgress : 0
                        onPressStarted: {
                            root.selectedIndex = index
                            root.startHold(index)
                        }
                        onPressEnded: if (hold) root.cancelHold()
                    }
                }
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: root.holdIndex >= 0
                    ? (root.vertical ? "Hold…" : "Hold to " + root.actions[root.holdIndex].label.toLowerCase())
                    : root.actions[root.selectedIndex].label
                color: Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                font.weight: Font.DemiBold
            }
        }
    }

    // ── Inner component: one round button ────────────────────────────────────
    component PowerButton: Item {
        id: btn
        required property string label
        required property string icon
        required property bool hold
        property bool selected: false
        property real progress: 0

        signal pressStarted()
        signal pressEnded()

        width: 40
        height: 40

        Rectangle {
            anchors.fill: parent
            radius: Theme.r(20)
            color: btn.selected ? Theme.primary
                 : Theme.softSkin ? (ma.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)
                 : (ma.containsMouse ? Qt.alpha(Theme.fg, 0.16) : Qt.alpha(Theme.fg, 0.1))
            border.width: Theme.softSkin && !btn.selected ? Theme.bw(1) : 0
            border.color: Theme.surfaceBorderStrong
            Behavior on color { ColorAnimation { duration: 140 } }

            Text {
                anchors.centerIn: parent
                text: btn.icon
                color: btn.selected ? Theme.bg : Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(17)
            }
        }

        Ring {
            anchors.centerIn: parent
            size: 46
            fraction: btn.progress
            tint: Theme.alert
            visible: btn.progress > 0
        }

        Accessible.role: Accessible.Button
        Accessible.name: btn.label

        MouseArea {
            id: ma
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onPressed: btn.pressStarted()
            onReleased: btn.pressEnded()
        }

        scale: ma.pressed ? 0.96 : 1.0
        Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }
    }
}
