import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"

// Reworked AI Quota edge-docked widget:
//   - In `notch` bar style: attaches flush to the left or right screen border with concave shoulders.
//   - In `pill` and `bar` styles: floats beside the edge as a rounded vertical capsule.
//   - Supports 3-way layer mode (`UserSettings.edgeWidgetLayer`: "desktop" | "top" | "reserved")
//     and is repositionable along Left/Right edges inside LayoutEditor.
//   - Displays each `agy /quota` model group as a circular % Used ring; hovering a ring or
//     triggering `qs ipc call quota inspect` / `next` opens a floating speech-bubble callout
//     with per-window reset countdowns and usage bars.
PanelWindow {
    id: root

    readonly property string edge: WidgetLayout.edgeOf("quota")
    readonly property string layerMode: UserSettings.edgeWidgetLayer
    readonly property bool isDesktop: layerMode === "desktop"
    readonly property bool isReserved: layerMode === "reserved"

    // Exposed to LayoutEditor so outlines & edge-snapping hug the slim dock rather than the callout host.
    readonly property real dockWidth: 62
    readonly property real dockHeight: Math.max(82, ringCol.implicitHeight + 28)

    screen: PillState.primaryScreen
    anchors {
        left: edge === "left"
        right: edge === "right"
        top: true
        bottom: true
    }
    // Wide enough to host the edge dock + float gap + speech-bubble callout + GPU shadow room.
    implicitWidth: 404

    color: "transparent"
    exclusionMode: isReserved ? ExclusionMode.Normal : ExclusionMode.Ignore
    exclusiveZone: (visible && isReserved) ? Math.round(edgeFrame.reserveWidth) : 0
    WlrLayershell.layer: isDesktop ? WlrLayer.Bottom : WlrLayer.Top
    WlrLayershell.namespace: "quickshell-quota"
    WlrLayershell.keyboardFocus: kbInspect ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    visible: WidgetLayout.shown("quota") && !Overview.open

    // Compensate when Hyprland shrinks our vertical window below a top bar in "reserved" mode
    // so the dock stays on the exact same screen pixel across all 3 layer modes.
    readonly property real screenH: root.screen ? root.screen.height : (root.height > 0 ? root.height : 1080)
    readonly property real windowTopOffset: !UserSettings.atBottom ? Math.max(0, screenH - root.height) : 0
    readonly property real targetScreenDockY: WidgetLayout.edgeY("quota", screenH, dockHeight)
    property real screenDockY: targetScreenDockY
    Behavior on screenDockY {
        enabled: root.visible
        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
    }
    readonly property real localDockY: Math.round(screenDockY - windowTopOffset)

    // Interaction state (pointer hover + keyboard-first IPC inspection).
    property int hoveredIndex: -1
    property bool ringPointerInside: false
    property bool calloutHovered: false
    property bool kbInspect: false
    property int kbIndex: 0
    property int lastShownIndex: 0

    readonly property bool hasGroups: Quota.groups.length > 0
    readonly property int slotCount: hasGroups ? Quota.groups.length : 1
    readonly property bool layoutActive: PillState.owner === "layout"
    readonly property bool calloutOpen: root.visible && !Overview.open && !layoutActive
        && (kbInspect || hoveredIndex >= 0 || calloutHovered)
    readonly property int activeIndex: {
        const raw = kbInspect ? kbIndex : (hoveredIndex >= 0 ? hoveredIndex : lastShownIndex)
        return Math.max(0, Math.min(slotCount - 1, raw))
    }
    readonly property var activeGroup: hasGroups ? Quota.groups[activeIndex] : null

    // Aim the callout pointer directly at the vertical center of the active circular ring (y = 19 inside 54px slot).
    readonly property real activeRingCenterY: localDockY + 14 + activeIndex * (54 + 14) + 19

    onHoveredIndexChanged: {
        if (hoveredIndex >= 0) {
            lastShownIndex = hoveredIndex
            dismissTimer.stop()
        }
    }
    onCalloutHoveredChanged: {
        if (calloutHovered)
            dismissTimer.stop()
        else if (!ringPointerInside)
            dismissTimer.restart()
    }
    onKbIndexChanged: lastShownIndex = kbIndex
    onVisibleChanged: {
        if (!visible) {
            kbInspect = false
            hoveredIndex = -1
            ringPointerInside = false
            calloutHovered = false
            dismissTimer.stop()
        }
    }
    onLayoutActiveChanged: {
        if (layoutActive) {
            kbInspect = false
            hoveredIndex = -1
            ringPointerInside = false
            calloutHovered = false
            dismissTimer.stop()
        }
    }

    function openKeyboardInspect(stepNext) {
        if (FocusMode.active)
            return
        if (!WidgetLayout.shown("quota"))
            WidgetLayout.toggle("quota")
        if (stepNext) {
            if (!kbInspect) {
                kbIndex = 0
                kbInspect = true
            } else {
                kbIndex = (kbIndex + 1) % slotCount
            }
        } else {
            if (kbInspect) {
                kbInspect = false
                return
            }
            kbIndex = Math.max(0, Math.min(lastShownIndex, slotCount - 1))
            kbInspect = true
        }
        Sounds.play("slide")
        Qt.callLater(() => scene.forceActiveFocus())
    }

    Timer {
        id: dismissTimer
        interval: 160
        onTriggered: {
            if (!root.calloutHovered && !root.ringPointerInside)
                root.hoveredIndex = -1
        }
    }

    Connections {
        target: Quota
        function onInspectRequested() { root.openKeyboardInspect(false) }
        function onNextRequested() { root.openKeyboardInspect(true) }
    }

    Connections {
        target: PillState
        function onLockingChanged() {
            if (PillState.locking && root.kbInspect)
                root.kbInspect = false
        }
    }

    Connections {
        target: FocusMode
        function onActiveChanged() {
            if (FocusMode.active) {
                root.kbInspect = false
                root.hoveredIndex = -1
                root.ringPointerInside = false
                root.calloutHovered = false
                dismissTimer.stop()
            }
        }
    }

    // Input mask: full window only while keyboard-inspecting (so outside click dismisses);
    // otherwise strictly the slim edge dock + (while open) the speech-bubble callout + hover bridge.
    mask: Region {
        item: root.kbInspect ? scene : null
        Region {
            x: Math.round(edgeFrame.dockX)
            y: Math.round(root.localDockY)
            width: root.kbInspect ? 0 : Math.round(root.dockWidth)
            height: root.kbInspect ? 0 : Math.round(root.dockHeight)
        }
        Region {
            x: Math.round(callout.maskX)
            y: Math.round(callout.maskY)
            width: (!root.kbInspect && callout.visible) ? Math.round(callout.maskW) : 0
            height: (!root.kbInspect && callout.visible) ? Math.round(callout.maskH) : 0
        }
    }

    Component.onCompleted: WidgetLayout.register("quota", root)

    Item {
        id: scene
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: {
            if (root.kbInspect) {
                root.kbInspect = false
                Sounds.play("close")
            }
        }
        Keys.onPressed: event => {
            if (!root.kbInspect)
                return
            const k = event.key
            const shift = (event.modifiers & Qt.ShiftModifier) !== 0
            if (k === Qt.Key_Down || k === Qt.Key_J || (k === Qt.Key_Tab && !shift)) {
                root.kbIndex = (root.kbIndex + 1) % root.slotCount
                Sounds.play("slide")
                event.accepted = true
            } else if (k === Qt.Key_Up || k === Qt.Key_K || k === Qt.Key_Backtab || (k === Qt.Key_Tab && shift)) {
                root.kbIndex = (root.kbIndex - 1 + root.slotCount) % root.slotCount
                Sounds.play("slide")
                event.accepted = true
            } else if (k === Qt.Key_R) {
                Quota.refresh()
                Sounds.play("toggle")
                event.accepted = true
            } else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Q) {
                root.kbInspect = false
                Sounds.play("close")
                event.accepted = true
            } else if (k >= Qt.Key_1 && k <= Qt.Key_9) {
                const idx = k - Qt.Key_1
                if (idx < root.slotCount) {
                    root.kbIndex = idx
                    Sounds.play("slide")
                }
                event.accepted = true
            }
        }

        // Click outside to dismiss keyboard inspection.
        MouseArea {
            anchors.fill: parent
            enabled: root.kbInspect
            z: -2
            onClicked: root.kbInspect = false
        }

        EdgeWidgetFrame {
            id: edgeFrame
            edge: root.edge
            dockW: root.dockWidth
            dockH: root.dockHeight
            screenDockY: root.screenDockY
            localDockY: root.localDockY
            active: root.visible
            cutScreenBorder: !root.isDesktop
            screenName: root.screen ? root.screen.name : ""

            // Absorbs clicks between rings while keyboard-inspecting so they don't dismiss.
            MouseArea {
                anchors.fill: parent
                enabled: root.kbInspect
                z: -1
            }

            Column {
                id: ringCol
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.horizontalCenterOffset: edgeFrame.opticalOffsetX
                y: 14
                spacing: 14

                // Placeholder ring while initial quota fetch runs or if unavailable.
                QuotaRing {
                    visible: !root.hasGroups
                    anchors.horizontalCenter: parent.horizontalCenter
                    iconKind: "spark"
                    usedFraction: 0
                    usedPct: 0
                    pulsing: Quota.loading
                    errorState: !Quota.loading && Quota.error !== ""
                    labelText: Quota.loading ? "…" : (Quota.error !== "" ? "err" : "–")
                    active: root.calloutOpen && root.activeIndex === 0
                    accessibleLabel: Quota.loading ? "Checking AI quota" : "AI quota status"
                    onRingHovered: entered => {
                        if (entered) {
                            root.ringPointerInside = true
                            root.hoveredIndex = 0
                            dismissTimer.stop()
                        } else if (root.hoveredIndex === 0) {
                            root.ringPointerInside = false
                            dismissTimer.restart()
                        }
                    }
                    onActivated: Quota.refresh()
                }

                // One circular % Used ring per `agy /quota` model group.
                Repeater {
                    model: Quota.groups

                    QuotaRing {
                        id: ringSlot
                        required property var modelData
                        required property int index

                        readonly property var leadBucket: modelData.fiveHour ?? (modelData.buckets.length > 0 ? modelData.buckets[0] : null)
                        readonly property real usedFrac: leadBucket ? (leadBucket.used ?? (1 - leadBucket.remaining)) : 0
                        readonly property int usedPctVal: leadBucket ? (leadBucket.usedPct ?? Math.round(usedFrac * 100)) : 0

                        anchors.horizontalCenter: parent.horizontalCenter
                        iconKind: Quota.iconKind(modelData)
                        usedFraction: usedFrac
                        usedPct: usedPctVal
                        labelText: leadBucket ? (usedPctVal + "%") : "–"
                        active: root.calloutOpen && root.activeIndex === ringSlot.index
                        accessibleLabel: modelData.shortName + " " + usedPctVal + "% used"

                        onRingHovered: entered => {
                            if (entered) {
                                root.ringPointerInside = true
                                root.hoveredIndex = ringSlot.index
                                dismissTimer.stop()
                            } else if (root.hoveredIndex === ringSlot.index) {
                                root.ringPointerInside = false
                                dismissTimer.restart()
                            }
                        }
                        onActivated: {
                            if (root.kbInspect && root.kbIndex === ringSlot.index) {
                                root.kbInspect = false
                            } else {
                                root.kbIndex = ringSlot.index
                                root.kbInspect = true
                                Qt.callLater(() => scene.forceActiveFocus())
                            }
                        }
                    }
                }
            }
        }

        QuotaCallout {
            id: callout
            group: root.activeGroup
            errorMode: !root.hasGroups && !Quota.loading && Quota.error !== ""
            edge: root.edge
            anchorX: edgeFrame.inwardX
            targetCenterY: root.activeRingCenterY
            minY: Math.max(8, WidgetLayout.edgeClearTop - root.windowTopOffset)
            maxY: Math.max(120, root.height - Math.max(8, WidgetLayout.edgeClearBottom - (UserSettings.atBottom ? Math.max(0, root.screenH - root.height) : 0)))
            open: root.calloutOpen

            onCalloutHovered: entered => { root.calloutHovered = entered }
            onRefreshClicked: Quota.refresh()
        }
    }
}
