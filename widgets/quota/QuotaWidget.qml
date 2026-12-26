import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"

// Reworked AI Quota edge-docked widget:
//   - Persistent `dockWin` (`Bottom`/`Top` layer, never grabs keyboard focus) hosts the slim
//     edge dock and pointer-hover callout, registered with `WidgetLayout` for LayoutEditor.
//   - Dedicated `inspectOverlay` (`Overlay` layer, `WlrKeyboardFocus.Exclusive`, `PillState.claim("quota")`)
//     maps cleanly (`visible: false -> true`) on keyboard inspection (`qs ipc call quota inspect` /
//     launcher action / ring click) so Hyprland reliably grants exclusive keyboard focus even when
//     handed off directly from AppLauncher, and renders the callout above all windows.
Scope {
    id: quotaScope

    // Shared interaction state across the persistent dock and the keyboard inspection overlay.
    property int hoveredIndex: -1
    property bool ringPointerInside: false
    property bool calloutHovered: false
    property bool kbInspect: false
    property int kbIndex: 0
    property int lastShownIndex: 0
    property double openedAtMs: 0

    readonly property bool hasGroups: Quota.groups.length > 0
    readonly property int slotCount: hasGroups ? Quota.groups.length : 1
    readonly property bool layoutActive: PillState.owner === "layout"
    readonly property bool hoverCalloutOpen: dockWin.visible && !Overview.open && !layoutActive
        && !kbInspect && (hoveredIndex >= 0 || calloutHovered)
    readonly property bool calloutOpen: hoverCalloutOpen || kbInspect
    readonly property int activeIndex: {
        const raw = kbInspect ? kbIndex : (hoveredIndex >= 0 ? hoveredIndex : lastShownIndex)
        return Math.max(0, Math.min(slotCount - 1, raw))
    }
    readonly property var activeGroup: hasGroups ? Quota.groups[activeIndex] : null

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
    onLayoutActiveChanged: {
        if (layoutActive) {
            kbInspect = false
            clearHover()
        }
    }

    function clearHover() {
        hoveredIndex = -1
        ringPointerInside = false
        calloutHovered = false
        dismissTimer.stop()
    }

    function closeKeyboardInspect() {
        if (!kbInspect)
            return
        kbInspect = false
        if (PillState.owner === "quota")
            PillState.owner = ""
    }

    function openKeyboardInspect(stepNext) {
        if (FocusMode.active || Overview.open)
            return
        if (!WidgetLayout.shown("quota"))
            WidgetLayout.toggle("quota")
        if (!stepNext && kbInspect) {
            closeKeyboardInspect()
            Sounds.play("close")
            return
        }
        if (!kbInspect && !PillState.claim("quota"))
            return
        clearHover()
        if (stepNext)
            kbIndex = kbInspect ? (kbIndex + 1) % slotCount : 0
        else
            kbIndex = Math.max(0, Math.min(lastShownIndex, slotCount - 1))
        openedAtMs = Date.now()
        kbInspect = true
        Sounds.play("slide")
        inspectKeyHost.forceActiveFocus()
        Qt.callLater(() => inspectKeyHost.forceActiveFocus())
    }

    function inspectIndex(idx) {
        if (FocusMode.active || Overview.open)
            return
        if (kbInspect && kbIndex === idx) {
            closeKeyboardInspect()
            Sounds.play("close")
            return
        }
        if (!kbInspect && !PillState.claim("quota"))
            return
        clearHover()
        kbIndex = Math.max(0, Math.min(idx, slotCount - 1))
        openedAtMs = Date.now()
        kbInspect = true
        Sounds.play("slide")
        inspectKeyHost.forceActiveFocus()
        Qt.callLater(() => inspectKeyHost.forceActiveFocus())
    }

    Timer {
        id: dismissTimer
        interval: 160
        onTriggered: {
            if (!quotaScope.calloutHovered && !quotaScope.ringPointerInside)
                quotaScope.hoveredIndex = -1
        }
    }

    Connections {
        target: Quota
        function onInspectRequested() { quotaScope.openKeyboardInspect(false) }
        function onNextRequested() { quotaScope.openKeyboardInspect(true) }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "quota" && quotaScope.kbInspect)
                quotaScope.kbInspect = false
        }
        function onLockingChanged() {
            if (PillState.locking && quotaScope.kbInspect)
                quotaScope.closeKeyboardInspect()
        }
    }

    Connections {
        target: FocusMode
        function onActiveChanged() {
            if (FocusMode.active) {
                quotaScope.closeKeyboardInspect()
                quotaScope.clearHover()
            }
        }
    }

    Connections {
        target: Overview
        function onOpenChanged() {
            if (Overview.open) {
                quotaScope.closeKeyboardInspect()
                quotaScope.clearHover()
            }
        }
    }

    // ── Persistent Edge Dock & Pointer-Hover Callout Window ──────────────────
    PanelWindow {
        id: dockWin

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
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        visible: WidgetLayout.shown("quota") && !Overview.open

        // Compensate when Hyprland shrinks our vertical window below a top bar in "reserved" mode
        // so the dock stays on the exact same screen pixel across all 3 layer modes.
        readonly property real screenH: dockWin.screen ? dockWin.screen.height : (dockWin.height > 0 ? dockWin.height : 1080)
        readonly property real windowTopOffset: !UserSettings.atBottom ? Math.max(0, screenH - dockWin.height) : 0
        readonly property real targetScreenDockY: WidgetLayout.edgeY("quota", screenH, dockHeight)
        property real screenDockY: targetScreenDockY
        Behavior on screenDockY {
            enabled: dockWin.visible
            NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
        }
        readonly property real localDockY: Math.round(screenDockY - windowTopOffset)

        // Aim the hover callout pointer directly at the vertical center of the active circular ring (y = 19 inside 54px slot).
        readonly property real activeRingCenterY: localDockY + 14 + quotaScope.activeIndex * (54 + 14) + 19

        onVisibleChanged: {
            if (!visible) {
                quotaScope.clearHover()
                if (!WidgetLayout.shown("quota"))
                    quotaScope.closeKeyboardInspect()
            }
        }

        // Input mask covers strictly the slim edge dock + (while pointer-hovering) the hover callout.
        mask: Region {
            Region {
                x: Math.round(edgeFrame.dockX)
                y: Math.round(dockWin.localDockY)
                width: Math.round(dockWin.dockWidth)
                height: Math.round(dockWin.dockHeight)
            }
            Region {
                x: Math.round(hoverCallout.maskX)
                y: Math.round(hoverCallout.maskY)
                width: hoverCallout.visible ? Math.round(hoverCallout.maskW) : 0
                height: hoverCallout.visible ? Math.round(hoverCallout.maskH) : 0
            }
        }

        Component.onCompleted: WidgetLayout.register("quota", dockWin)

        Item {
            id: dockScene
            anchors.fill: parent

            EdgeWidgetFrame {
                id: edgeFrame
                edge: dockWin.edge
                dockW: dockWin.dockWidth
                dockH: dockWin.dockHeight
                screenDockY: dockWin.screenDockY
                localDockY: dockWin.localDockY
                active: dockWin.visible
                cutScreenBorder: !dockWin.isDesktop
                screenName: dockWin.screen ? dockWin.screen.name : ""

                Column {
                    id: ringCol
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.horizontalCenterOffset: edgeFrame.opticalOffsetX
                    y: 14
                    spacing: 14

                    // Placeholder ring while initial quota fetch runs or if unavailable.
                    QuotaRing {
                        visible: !quotaScope.hasGroups
                        anchors.horizontalCenter: parent.horizontalCenter
                        iconKind: "spark"
                        usedFraction: 0
                        usedPct: 0
                        pulsing: Quota.loading
                        errorState: !Quota.loading && Quota.error !== ""
                        labelText: Quota.loading ? "…" : (Quota.error !== "" ? "err" : "–")
                        active: quotaScope.calloutOpen && quotaScope.activeIndex === 0
                        accessibleLabel: Quota.loading ? "Checking AI quota" : "AI quota status"
                        onRingHovered: entered => {
                            if (entered) {
                                quotaScope.ringPointerInside = true
                                quotaScope.hoveredIndex = 0
                                dismissTimer.stop()
                            } else if (quotaScope.hoveredIndex === 0) {
                                quotaScope.ringPointerInside = false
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
                            active: quotaScope.calloutOpen && quotaScope.activeIndex === ringSlot.index
                            accessibleLabel: modelData.shortName + " " + usedPctVal + "% used"

                            onRingHovered: entered => {
                                if (entered) {
                                    quotaScope.ringPointerInside = true
                                    quotaScope.hoveredIndex = ringSlot.index
                                    dismissTimer.stop()
                                } else if (quotaScope.hoveredIndex === ringSlot.index) {
                                    quotaScope.ringPointerInside = false
                                    dismissTimer.restart()
                                }
                            }
                            onActivated: quotaScope.inspectIndex(ringSlot.index)
                        }
                    }
                }
            }

            QuotaCallout {
                id: hoverCallout
                group: quotaScope.activeGroup
                errorMode: !quotaScope.hasGroups && !Quota.loading && Quota.error !== ""
                edge: dockWin.edge
                anchorX: edgeFrame.inwardX
                targetCenterY: dockWin.activeRingCenterY
                minY: Math.max(8, WidgetLayout.edgeClearTop - dockWin.windowTopOffset)
                maxY: Math.max(120, dockWin.height - Math.max(8, WidgetLayout.edgeClearBottom - (UserSettings.atBottom ? Math.max(0, dockWin.screenH - dockWin.height) : 0)))
                open: quotaScope.hoverCalloutOpen

                onCalloutHovered: entered => { quotaScope.calloutHovered = entered }
                onRefreshClicked: Quota.refresh()
            }
        }
    }

    // ── Dedicated Full-Screen Overlay for Keyboard Inspection ────────────────
    // Maps freshly (`visible: false -> true`) on WlrLayer.Overlay with Exclusive focus
    // under PillState.owner === "quota", guaranteeing reliable Hyprland keyboard capture
    // when invoked from AppLauncher or IPC, and floating the callout above all windows.
    PanelWindow {
        id: inspectOverlay

        screen: PillState.primaryScreen
        visible: quotaScope.kbInspect

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-quota-inspect"
        WlrLayershell.keyboardFocus: quotaScope.kbInspect && PillState.owner === "quota"
            ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        onVisibleChanged: {
            if (visible) {
                inspectKeyHost.forceActiveFocus()
                Qt.callLater(() => inspectKeyHost.forceActiveFocus())
            }
        }

        // Exact screen-space dock coordinates matching `dockWin` + `edgeFrame`.
        readonly property real screenDockX: dockWin.edge === "left"
            ? (edgeFrame.flush ? 0 : edgeFrame.floatGap)
            : Math.round(inspectOverlay.width - dockWin.dockWidth - (edgeFrame.flush ? 0 : edgeFrame.floatGap))
        readonly property real screenInwardX: dockWin.edge === "left"
            ? screenDockX + dockWin.dockWidth
            : screenDockX
        readonly property real screenRingCenterY: dockWin.screenDockY + 14 + quotaScope.activeIndex * (54 + 14) + 19

        Item {
            id: inspectKeyHost
            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: event => {
                if (quotaScope.kbInspect) {
                    quotaScope.closeKeyboardInspect()
                    Sounds.play("close")
                    event.accepted = true
                }
            }
            Keys.onPressed: event => {
                if (!quotaScope.kbInspect)
                    return
                const k = event.key
                const shift = (event.modifiers & Qt.ShiftModifier) !== 0
                if (k === Qt.Key_Down || k === Qt.Key_J || (k === Qt.Key_Tab && !shift)) {
                    quotaScope.kbIndex = (quotaScope.kbIndex + 1) % quotaScope.slotCount
                    Sounds.play("slide")
                    event.accepted = true
                } else if (k === Qt.Key_Up || k === Qt.Key_K || k === Qt.Key_Backtab || (k === Qt.Key_Tab && shift)) {
                    quotaScope.kbIndex = (quotaScope.kbIndex - 1 + quotaScope.slotCount) % quotaScope.slotCount
                    Sounds.play("slide")
                    event.accepted = true
                } else if (k === Qt.Key_R) {
                    Quota.refresh()
                    Sounds.play("toggle")
                    event.accepted = true
                } else if (k === Qt.Key_Q) {
                    if (!event.isAutoRepeat) {
                        quotaScope.closeKeyboardInspect()
                        Sounds.play("close")
                    }
                    event.accepted = true
                } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                    // Guard against a lingering Enter key-repeat immediately after launching from AppLauncher.
                    if (!event.isAutoRepeat && Date.now() - quotaScope.openedAtMs >= 180) {
                        quotaScope.closeKeyboardInspect()
                        Sounds.play("close")
                    }
                    event.accepted = true
                } else if (k >= Qt.Key_1 && k <= Qt.Key_9) {
                    const idx = k - Qt.Key_1
                    if (idx < quotaScope.slotCount) {
                        quotaScope.kbIndex = idx
                        Sounds.play("slide")
                    }
                    event.accepted = true
                }
            }

            // Click anywhere outside the callout or dock dismisses keyboard inspection.
            MouseArea {
                anchors.fill: parent
                z: -2
                onClicked: {
                    quotaScope.closeKeyboardInspect()
                    Sounds.play("close")
                }
            }

            // Clicking a ring on the edge dock while inspecting switches directly to that group.
            MouseArea {
                x: inspectOverlay.screenDockX
                y: dockWin.screenDockY
                width: dockWin.dockWidth
                height: dockWin.dockHeight
                z: -1
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => {
                    if (!quotaScope.hasGroups) {
                        Quota.refresh()
                        return
                    }
                    const slot = Math.floor((mouse.y - 14) / (54 + 14))
                    if (slot >= 0 && slot < quotaScope.slotCount)
                        quotaScope.inspectIndex(slot)
                }
            }

            QuotaCallout {
                id: inspectCallout
                group: quotaScope.activeGroup
                errorMode: !quotaScope.hasGroups && !Quota.loading && Quota.error !== ""
                edge: dockWin.edge
                anchorX: inspectOverlay.screenInwardX
                targetCenterY: inspectOverlay.screenRingCenterY
                minY: Math.max(8, WidgetLayout.edgeClearTop)
                maxY: Math.max(120, inspectOverlay.height - Math.max(8, WidgetLayout.edgeClearBottom))
                open: quotaScope.kbInspect

                onRefreshClicked: Quota.refresh()
            }
        }
    }
}
