import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"

// Hosts Luma in either its default overlay `PanelWindow` (positioned by `UserSettings.lumaPos`)
// or an on-demand Hyprland-managed `FloatingWindow` (`title: "Luma"`) when popped out via
// the header button, `Ctrl+D`, or `qs ipc call luma toggleWindow`.
Scope {
    id: lumaHost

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
        WlrLayershell.keyboardFocus: panel.visible && PillState.owner === "luma"
            ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        WlrLayershell.namespace: "quickshell-luma"

        property real t: 0
        readonly property bool isSide: UserSettings.lumaPos === "left" || UserSettings.lumaPos === "right"
        readonly property real screenH: screen ? screen.height : 900
        readonly property real panelW: isSide ? 430 : 540
        readonly property real panelH: isSide
            ? Math.min(740, Math.max(480, Math.round(screenH * 0.74)))
            : Math.min(560, Math.max(430, Math.round(screenH * 0.64)))

        function openPanel() {
            if (!PillState.claim("luma"))
                return
            Sounds.play("open")
            panelView.resetTransientState()
            Luma.markRead()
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
                    if (PillState.owner === "luma")
                        PillState.owner = ""
                }
            }
        }

        Connections {
            target: Luma
            function onPanelOpenChanged() {
                if (Luma.panelOpen) panel.openPanel()
                else panel.closePanel()
            }
        }

        Connections {
            target: PillState
            function onOwnerChanged() {
                if (PillState.owner !== "luma" && panel.visible)
                    Luma.closePanel()
            }
            function onLockingChanged() {
                if (PillState.locking && panel.visible)
                    Luma.closePanel()
            }
        }

        // Click outside closes the overlay panel cleanly.
        MouseArea {
            anchors.fill: parent
            onClicked: Luma.closePanel()
        }

        PanelFrame {
            id: frame
            position: UserSettings.lumaPos
            contentW: panel.panelW
            contentH: panel.panelH
            progress: panel.t

            LumaView {
                id: panelView
                anchors.fill: parent
                detached: false
                activeHost: panel.visible
                onCloseRequested: Luma.closePanel()
                onToggleDetachRequested: Luma.detach()
            }
        }
    }

    // ── 2. Detached Hyprland window (`FloatingWindow` instantiated only while detached) ──
    // Created/destroyed on demand via `Variants` so no hidden ghost window sits in `hyprctl clients`.
    Variants {
        model: Luma.detached ? [1] : []

        FloatingWindow {
            id: win
            property var modelData

            title: "Luma"
            implicitWidth: 460
            implicitHeight: 680
            minimumSize: Qt.size(360, 420)
            color: Qt.alpha(Theme.notchBg, Theme.barAlpha)
            visible: true

            // Keep Luma.detached in sync if Hyprland closes the window directly.
            onVisibleChanged: {
                if (!visible && Luma.detached)
                    Luma.detached = false
            }

            LumaView {
                id: winView
                anchors.fill: parent
                detached: true
                activeHost: win.visible
                onCloseRequested: Luma.closeWindow()
                onToggleDetachRequested: Luma.dock()
                onStartDrag: win.startSystemMove()
            }

            Component.onCompleted: Qt.callLater(() => winView.focusPrompt())
        }
    }
}
