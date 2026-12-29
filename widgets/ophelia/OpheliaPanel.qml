import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"

// Hosts Ophelia in either its default overlay `PanelWindow` (positioned by `UserSettings.opheliaPos`)
// or an on-demand Hyprland-managed `FloatingWindow` (`title: "Ophelia"`) when popped out via
// the header button, `Ctrl+D`, or `qs ipc call ophelia toggleWindow`.
Scope {
    id: opheliaHost

    // ── 1. Overlay panel host (`PanelWindow` + `PanelFrame`) ──
    PanelWindow {
        id: panel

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
        WlrLayershell.keyboardFocus: panel.visible && PillState.owner === "ophelia"
            ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        WlrLayershell.namespace: "quickshell-ophelia"

        property real t: 0
        readonly property bool isSide: UserSettings.opheliaPos === "left" || UserSettings.opheliaPos === "right"
        readonly property real screenH: screen ? screen.height : 900
        readonly property real panelW: isSide ? 430 : 540
        readonly property real panelH: isSide
            ? Math.min(740, Math.max(480, Math.round(screenH * 0.74)))
            : Math.min(560, Math.max(430, Math.round(screenH * 0.64)))

        function openPanel() {
            if (!PillState.claim("ophelia"))
                return
            Sounds.play("open")
            panelView.resetTransientState()
            Ophelia.markRead()
            visible = true
            morph.stop()
            morph.from = panel.t
            morph.to = 1
            morph.start()
            Qt.callLater(() => panelView.focusPrompt())
        }

        function closePanel() {
            if (!visible)
                return
            Sounds.play("close")
            panelView.contextOpen = false
            morph.stop()
            morph.from = panel.t
            morph.to = 0
            morph.start()
        }

        NumberAnimation {
            id: morph
            target: panel
            property: "t"
            duration: to > 0.5 ? PillState.morphMs : PillState.closeMs
            easing.type: to > 0.5 ? (frame.flush ? PillState.openEase : Easing.OutCubic) : PillState.closeEase
            easing.period: PillState.easePeriod
            onFinished: {
                if (panel.t < 0.5) {
                    panel.visible = false
                    if (PillState.owner === "ophelia")
                        PillState.owner = ""
                }
            }
        }

        Connections {
            target: Ophelia
            function onPanelOpenChanged() {
                if (Ophelia.panelOpen) panel.openPanel()
                else panel.closePanel()
            }
        }

        Connections {
            target: PillState
            function onOwnerChanged() {
                if (PillState.owner !== "ophelia" && panel.visible)
                    Ophelia.closePanel()
            }
            function onLockingChanged() {
                if (PillState.locking && panel.visible)
                    Ophelia.closePanel()
            }
        }

        // Click outside closes the overlay panel cleanly.
        MouseArea {
            anchors.fill: parent
            onClicked: Ophelia.closePanel()
        }

        PanelFrame {
            id: frame
            position: UserSettings.opheliaPos
            contentW: panel.panelW
            contentH: panel.panelH
            progress: panel.t

            OpheliaView {
                id: panelView
                anchors.fill: parent
                detached: false
                activeHost: panel.visible
                onCloseRequested: Ophelia.closePanel()
                onToggleDetachRequested: Ophelia.detach()
            }
        }
    }

    // ── 2. Detached Hyprland window (`FloatingWindow` instantiated only while detached) ──
    // Created/destroyed on demand via `Variants` so no hidden ghost window sits in `hyprctl clients`.
    Variants {
        model: Ophelia.detached ? [1] : []

        FloatingWindow {
            id: win
            property var modelData

            title: "Ophelia"
            implicitWidth: 460
            implicitHeight: 680
            minimumSize: Qt.size(360, 420)
            color: Qt.alpha(Theme.notchBg, Theme.barAlpha)
            visible: true

            // Keep Ophelia.detached in sync if Hyprland closes the window directly.
            onVisibleChanged: {
                if (!visible && Ophelia.detached)
                    Ophelia.detached = false
            }

            OpheliaView {
                id: winView
                anchors.fill: parent
                detached: true
                activeHost: win.visible
                onCloseRequested: Ophelia.closeWindow()
                onToggleDetachRequested: Ophelia.dock()
                onStartDrag: win.startSystemMove()
            }

            Component.onCompleted: Qt.callLater(() => winView.focusPrompt())
        }
    }
}
