import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"

// The control drawer: standalone Overlay window hosting ControlPage in a dynamic PanelFrame
// positioned by `UserSettings.drawerPos` (default: right sidebar). Floats in bar/pill styles
// and attaches flush with notch shoulders in notch style. Toggled via clock click or
// `qs ipc call drawer toggle`. Escape leaves an open sub-list first, then closes.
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
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "drawer" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-drawer"

    readonly property int topPad: 14
    property real panelH: topPad + page.implicitHeight
    Behavior on panelH {
        enabled: root.t > 0.99
        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
    }

    // 0 = closed, 1 = open
    property real t: 0

    function openPanel() {
        if (!PillState.claim("drawer"))
            return
        Sounds.play("open")
        visible = true
        keyHost.forceActiveFocus()
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function close() {
        if (!visible)
            return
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
                if (PillState.owner === "drawer")
                    PillState.owner = ""
            }
        }
    }

    Connections {
        target: DrawerState
        function onOpenChanged() {
            if (DrawerState.open)
                root.openPanel()
            else
                root.close()
        }
    }

    // Mutual exclusion: another overlay opened, so this one closes cleanly.
    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "drawer" && root.visible)
                DrawerState.hide()
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                DrawerState.hide()
        }
    }

    // Click outside the panel closes the drawer.
    MouseArea {
        anchors.fill: parent
        onClicked: DrawerState.hide()
    }

    PanelFrame {
        id: frame
        position: UserSettings.drawerPos
        contentW: page.cardWidth
        contentH: root.panelH
        progress: root.t

        Item {
            id: keyHost
            anchors.fill: parent
            focus: true
            Keys.onPressed: event => {
                if (page.handleKey(event))
                    event.accepted = true
            }
            Keys.onEscapePressed: event => {
                if (event.isAutoRepeat) {
                    event.accepted = true
                    return
                }
                if (!page.leaveView())
                    DrawerState.hide()
            }

            ControlPage {
                id: page
                anchors.horizontalCenter: parent.horizontalCenter
                y: root.topPad
                onViewChanged: keyHost.forceActiveFocus()
                onReclaimFocus: keyHost.forceActiveFocus()
            }
        }
    }
}
