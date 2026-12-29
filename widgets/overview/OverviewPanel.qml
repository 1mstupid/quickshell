import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "../../services"
import "../../services/OverviewCore.js" as OverviewCore

// Full-screen native Umbriel-style Workspace & Window Overview overlay.
// Renders scaled wallpaper-backed workspace canvases with live ScreencopyView window
// previews, instant single-letter shortcut badges (`a`–`z`), 2D arrow/Tab navigation,
// workspace jumps (`1`–`9`), window moves (`Ctrl+1`–`9` or drag-and-drop), and closing (`Del`).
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
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "overview"
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-overview"

    // 0 = closed, 1 = open
    property real animT: 0
    readonly property bool panelActive: root.visible && (Overview.open || root.animT > 0.02)

    readonly property int screenW: root.width > 0 ? root.width : (root.screen ? root.screen.width : 1920)
    readonly property int screenH: root.height > 0 ? root.height : (root.screen ? root.screen.height : 1080)

    readonly property var workspaces: {
        Overview.revision
        return Overview.workspaces || []
    }
    readonly property var flatWindows: {
        Overview.revision
        return Overview.flatWindows || []
    }
    readonly property real monitorAspect: {
        Overview.revision
        const m = Overview.monitorInfo
        return (m && m.width > 0 && m.height > 0) ? (m.width / m.height) : (screenW / Math.max(1, screenH))
    }
    readonly property var gridLayout: OverviewCore.computeGridLayout(
        Math.max(1, workspaces.length),
        screenW,
        screenH,
        monitorAspect
    )

    // Map lowercase hex window address -> Quickshell Wayland Toplevel for ScreencopyView.
    readonly property var waylandByHex: {
        Overview.revision
        const map = {}
        const list = (typeof Hyprland !== "undefined" && Hyprland.toplevels)
            ? (Hyprland.toplevels.values || []) : []
        for (let i = 0; i < list.length; i++) {
            const t = list[i]
            if (!t) continue
            const hex = OverviewCore.cleanHex(t.address)
            if (hex && t.wayland)
                map[hex] = t.wayland
        }
        return map
    }

    // Current keyboard selection (`selectedAddr === ""` selects the workspace card itself).
    property string selectedAddr: ""
    property int selectedWsIdx: 0

    // Drag-and-drop state for moving windows across workspace cards with the pointer.
    property var dragWin: null
    property real dragX: 0
    property real dragY: 0
    property int dragTargetWsIdx: -1

    readonly property var kanjiDigits: ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]

    function workspaceLabel(ws) {
        if (!ws) return ""
        if (ws.isSpecial)
            return ws.displayName || "special"
        if (UserSettings.workspaceStyle === "kanji" && ws.id >= 1 && ws.id <= 10)
            return kanjiDigits[ws.id - 1]
        return String(ws.displayName || ws.id)
    }

    function resolveIcon(appClass) {
        if (!appClass || typeof DesktopEntries === "undefined" || !DesktopEntries.applications)
            return ""
        const target = String(appClass).toLowerCase()
        const entries = DesktopEntries.applications.values || []
        for (let i = 0; i < entries.length; i++) {
            const e = entries[i]
            if (!e) continue
            const id = (e.id || "").toLowerCase()
            const sc = (e.startupClass || "").toLowerCase()
            if (id === target || sc === target)
                return e.icon || ""
        }
        // Fallback: match last dotted segment (e.g. org.keepassxc.KeePassXC -> keepassxc)
        const parts = target.split(".")
        const tail = parts[parts.length - 1]
        if (tail && tail.length >= 3) {
            for (let i = 0; i < entries.length; i++) {
                const e = entries[i]
                if (!e) continue
                const id = (e.id || "").toLowerCase()
                if (id === tail || id.endsWith("." + tail))
                    return e.icon || ""
            }
        }
        return ""
    }

    // Reconciles selection whenever the workspace/window snapshot refreshes.
    function syncSelection(preferActive) {
        const wsList = root.workspaces
        const flat = root.flatWindows
        if (wsList.length === 0) {
            selectedAddr = ""
            selectedWsIdx = 0
            return
        }

        if (!preferActive && selectedAddr !== "") {
            const existing = flat.find(w => w.address === selectedAddr)
            if (existing) {
                selectedWsIdx = existing.wsIndex
                return
            }
        }

        // Prefer the currently focused Hyprland window when opening Overview.
        const focusedHex = (typeof Hyprland !== "undefined" && Hyprland.activeToplevel)
            ? OverviewCore.cleanHex(Hyprland.activeToplevel.address) : ""
        if (focusedHex) {
            const activeHit = flat.find(w => w.address === focusedHex)
            if (activeHit) {
                selectedAddr = activeHit.address
                selectedWsIdx = activeHit.wsIndex
                return
            }
        }

        // Next, prefer the first window on the active workspace (or the active workspace itself).
        const activeWsIdx = wsList.findIndex(w => w.active)
        if (activeWsIdx >= 0) {
            selectedWsIdx = activeWsIdx
            const firstInActive = flat.find(w => w.wsIndex === activeWsIdx)
            selectedAddr = firstInActive ? firstInActive.address : ""
            return
        }

        if (flat.length > 0) {
            selectedAddr = flat[0].address
            selectedWsIdx = flat[0].wsIndex
        } else {
            selectedAddr = ""
            selectedWsIdx = 0
        }
    }

    function openOverlay() {
        Sounds.play("open")
        dragWin = null
        dragTargetWsIdx = -1
        visible = true
        syncSelection(true)
        keyHost.forceActiveFocus()
        Qt.callLater(() => keyHost.forceActiveFocus())
        morph.stop()
        morph.from = root.animT
        morph.to = 1
        morph.start()
    }

    function closeOverlay() {
        dragWin = null
        dragTargetWsIdx = -1
        if (!visible) {
            if (PillState.owner === "overview")
                PillState.owner = ""
            return
        }
        Sounds.play("close")
        morph.stop()
        morph.from = root.animT
        morph.to = 0
        morph.start()
    }

    // Computes which workspace card index lies under `(px, py)` in root coordinates during drag.
    function workspaceIndexAt(px, py) {
        const g = root.gridLayout
        const originX = Math.round((root.screenW - g.gridW) / 2)
        const originY = Math.round((root.screenH - g.gridH) / 2)
        const count = root.workspaces.length
        for (let i = 0; i < count; i++) {
            const col = i % g.cols
            const row = Math.floor(i / g.cols)
            const cx = originX + col * (g.cellW + g.gapX)
            const cy = originY + row * (g.cellH + g.gapY)
            if (px >= cx && px <= cx + g.cellW && py >= cy && py <= cy + g.cellH)
                return i
        }
        return -1
    }

    // Parses numeric workspace target (1..9) from key events including Shift+1..9 symbols.
    function digitFromKey(key) {
        if (key >= Qt.Key_1 && key <= Qt.Key_9)
            return key - Qt.Key_0
        if (key === Qt.Key_Exclam) return 1
        if (key === Qt.Key_At) return 2
        if (key === Qt.Key_NumberSign) return 3
        if (key === Qt.Key_Dollar) return 4
        if (key === Qt.Key_Percent) return 5
        if (key === Qt.Key_AsciiCircum) return 6
        if (key === Qt.Key_Ampersand) return 7
        if (key === Qt.Key_Asterisk) return 8
        if (key === Qt.Key_ParenLeft) return 9
        return 0
    }

    NumberAnimation {
        id: morph
        target: root
        property: "animT"
        duration: to > 0.5 ? 210 : 145
        easing.type: Easing.OutCubic
        onFinished: {
            if (root.animT < 0.05) {
                root.visible = false
                if (PillState.owner === "overview")
                    PillState.owner = ""
            }
        }
    }

    Connections {
        target: Overview
        function onOpenChanged() {
            if (Overview.open) root.openOverlay()
            else root.closeOverlay()
        }
        function onRevisionChanged() {
            if (root.visible)
                root.syncSelection(false)
        }
    }

    // ── Full-screen atmospheric blurred wallpaper backdrop ────────────────────
    Item {
        id: backdropLayer
        anchors.fill: parent
        opacity: root.animT

        Image {
            id: bgWall
            anchors.fill: parent
            visible: false
            source: root.panelActive && Overview.wallpaperPath !== ""
                ? ("file://" + Overview.wallpaperPath) : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            sourceSize.width: Math.min(960, root.screenW)
        }

        MultiEffect {
            anchors.fill: parent
            source: bgWall
            visible: bgWall.status === Image.Ready && Theme.softSkin
            blurEnabled: true
            blur: 0.85
            blurMax: 48
            autoPaddingEnabled: false
        }

        // Atmospheric tint scrim (darker in dark mode, frosted in light mode)
        Rectangle {
            anchors.fill: parent
            color: Qt.alpha(Theme.notchBg, Theme.light ? 0.68 : 0.74)
        }
    }

    // Click anywhere on the backdrop outside a workspace card closes Overview.
    MouseArea {
        anchors.fill: parent
        onClicked: Overview.hide()
    }

    // ── Keyboard Focus Host & Umbriel Hotkey Navigation ───────────────────────
    Item {
        id: keyHost
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: event => {
            Overview.hide()
            event.accepted = true
        }

        Keys.onPressed: event => {
            const k = event.key
            const mods = event.modifiers
            const ctrl = (mods & Qt.ControlModifier) !== 0
            const shift = (mods & Qt.ShiftModifier) !== 0
            const alt = (mods & Qt.AltModifier) !== 0
            const meta = (mods & Qt.MetaModifier) !== 0

            if (k === Qt.Key_Escape) {
                Overview.hide()
                event.accepted = true
                return
            }

            // Enter / Space: activate selected window, or switch to selected workspace card.
            if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
                if (root.selectedAddr !== "") {
                    Overview.activateWindow(root.selectedAddr)
                } else {
                    const ws = root.workspaces[root.selectedWsIdx]
                    if (ws)
                        Overview.activateWorkspace(ws.isSpecial ? ws.name : ws.id)
                }
                event.accepted = true
                return
            }

            // Tab / Shift+Tab: cycle windows across all workspaces.
            if (k === Qt.Key_Tab || k === Qt.Key_Backtab) {
                const delta = (k === Qt.Key_Backtab || shift) ? -1 : 1
                const next = OverviewCore.stepWindow(root.flatWindows, root.selectedAddr, delta)
                if (next) {
                    root.selectedAddr = next.address
                    root.selectedWsIdx = next.wsIndex
                    Sounds.play("slide")
                }
                event.accepted = true
                return
            }

            // Delete / Backspace / Ctrl+x: close focused window (stays in Overview for rapid tidying).
            if (k === Qt.Key_Delete || k === Qt.Key_Backspace || (ctrl && !shift && !alt && !meta && k === Qt.Key_X)) {
                if (!event.isAutoRepeat && root.selectedAddr !== "")
                    Overview.closeWindow(root.selectedAddr)
                event.accepted = true
                return
            }

            // Home-row Ctrl+h/j/k/l (2D navigation) & Ctrl+Shift+h/l (move window across workspaces).
            if (ctrl && !alt && !meta && (k === Qt.Key_H || k === Qt.Key_J || k === Qt.Key_K || k === Qt.Key_L)) {
                if (shift && (k === Qt.Key_H || k === Qt.Key_L) && root.selectedAddr !== "") {
                    const wsList = root.workspaces
                    if (wsList.length > 1) {
                        const delta = k === Qt.Key_L ? 1 : -1
                        const targetIdx = (root.selectedWsIdx + delta + wsList.length) % wsList.length
                        const targetWs = wsList[targetIdx]
                        if (targetWs && !targetWs.isSpecial)
                            Overview.moveWindow(root.selectedAddr, targetWs.id)
                    }
                    event.accepted = true
                    return
                }
                const dir = k === Qt.Key_H ? "left"
                    : k === Qt.Key_L ? "right"
                    : k === Qt.Key_K ? "up" : "down"
                const res = OverviewCore.navigateDirection(
                    root.workspaces,
                    root.selectedWsIdx,
                    root.selectedAddr,
                    dir,
                    root.gridLayout.cols
                )
                if (res.wsIndex !== root.selectedWsIdx || res.address !== root.selectedAddr) {
                    root.selectedWsIdx = res.wsIndex
                    root.selectedAddr = res.address
                    Sounds.play("slide")
                }
                event.accepted = true
                return
            }

            // Arrow keys: 2D spatial navigation (or Ctrl+Left/Right to move window across workspaces).
            if (k === Qt.Key_Left || k === Qt.Key_Right || k === Qt.Key_Up || k === Qt.Key_Down) {
                if (ctrl && (k === Qt.Key_Left || k === Qt.Key_Right) && root.selectedAddr !== "") {
                    const wsList = root.workspaces
                    if (wsList.length > 1) {
                        const delta = k === Qt.Key_Right ? 1 : -1
                        const targetIdx = (root.selectedWsIdx + delta + wsList.length) % wsList.length
                        const targetWs = wsList[targetIdx]
                        if (targetWs && !targetWs.isSpecial)
                            Overview.moveWindow(root.selectedAddr, targetWs.id)
                    }
                    event.accepted = true
                    return
                }
                const dir = k === Qt.Key_Left ? "left"
                    : k === Qt.Key_Right ? "right"
                    : k === Qt.Key_Up ? "up" : "down"
                const res = OverviewCore.navigateDirection(
                    root.workspaces,
                    root.selectedWsIdx,
                    root.selectedAddr,
                    dir,
                    root.gridLayout.cols
                )
                if (res.wsIndex !== root.selectedWsIdx || res.address !== root.selectedAddr) {
                    root.selectedWsIdx = res.wsIndex
                    root.selectedAddr = res.address
                    Sounds.play("slide")
                }
                event.accepted = true
                return
            }

            // 1–9: jump straight to workspace; Ctrl+1–9 or Shift+1–9 moves selected window there.
            const digit = root.digitFromKey(k)
            if (digit >= 1 && digit <= 9 && !alt && !meta) {
                if (ctrl || shift) {
                    if (root.selectedAddr !== "")
                        Overview.moveWindow(root.selectedAddr, digit)
                } else {
                    Overview.activateWorkspace(digit)
                }
                event.accepted = true
                return
            }

            // Umbriel instant letter hints (`a`–`z`, unmodified): jump straight to matching window.
            if (!ctrl && !alt && !meta && k >= Qt.Key_A && k <= Qt.Key_Z) {
                const letter = String.fromCharCode(97 + (k - Qt.Key_A))
                const target = OverviewCore.findHintTarget(Overview.hintMap, letter)
                if (target) {
                    Overview.activateWindow(target.address)
                    event.accepted = true
                    return
                }
            }
        }
    }

    // ── Centered Workspace Grid ───────────────────────────────────────────────
    Item {
        id: gridStage
        width: root.gridLayout.gridW
        height: root.gridLayout.gridH
        anchors.centerIn: parent
        opacity: root.animT
        scale: 0.94 + 0.06 * root.animT
        visible: root.panelActive

        Repeater {
            model: root.workspaces

            Item {
                id: wsCell
                required property var modelData
                required property int index

                readonly property var ws: modelData
                readonly property int col: index % root.gridLayout.cols
                readonly property int row: Math.floor(index / root.gridLayout.cols)
                readonly property bool isEmptySelected: root.selectedWsIdx === index && root.selectedAddr === ""
                readonly property bool isDragTarget: root.dragWin !== null
                    && root.dragTargetWsIdx === index
                    && !ws.isSpecial
                    && root.dragWin.workspaceId !== ws.id

                x: col * (root.gridLayout.cellW + root.gridLayout.gapX)
                y: row * (root.gridLayout.cellH + root.gridLayout.gapY)
                width: root.gridLayout.cellW
                height: root.gridLayout.cellH

                // ── Workspace Header Strip ────────────────────────────────────
                Item {
                    id: wsHeader
                    width: parent.width
                    height: root.gridLayout.headerH - 4

                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: 2
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8

                        // Workspace ID / Kanji / + / Special badge
                        Rectangle {
                            height: 22
                            width: Math.max(26, wsBadgeRow.implicitWidth + 14)
                            radius: Theme.r(7)
                            color: wsCell.ws.active
                                ? Theme.accent
                                : (wsCell.isEmptySelected || wsCell.isDragTarget
                                    ? Qt.alpha(Theme.accent, 0.25)
                                    : Qt.alpha(Theme.surfaceElevated, 0.92))
                            border.width: wsCell.ws.active ? 0 : Theme.bw(1)
                            border.color: (wsCell.isEmptySelected || wsCell.isDragTarget)
                                ? Theme.accent
                                : (Theme.outlined ? Theme.outlineColor : Theme.surfaceBorderStrong)

                            Row {
                                id: wsBadgeRow
                                anchors.centerIn: parent
                                spacing: 4

                                Text {
                                    visible: wsCell.ws.isNewEmpty || wsCell.ws.isSpecial
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: wsCell.ws.isNewEmpty ? "󰐕" : "󰖲"
                                    color: wsCell.ws.active ? Theme.onAccent : Theme.accent
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(11)
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.workspaceLabel(wsCell.ws)
                                    color: wsCell.ws.active ? Theme.onAccent : Theme.fg
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: Font.DemiBold
                                    font.features: ({ "tnum": 1 })
                                }
                            }
                        }

                        // Subtle window count or "Empty" caption
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: {
                                const n = wsCell.ws.windows ? wsCell.ws.windows.length : 0
                                if (wsCell.ws.isNewEmpty) return "New workspace"
                                if (n === 0) return "Empty"
                                return n === 1 ? "1 window" : (n + " windows")
                            }
                            color: wsCell.ws.active ? Theme.fg : Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                            font.weight: wsCell.ws.active ? Font.Medium : Font.Normal
                        }
                    }

                    // Right-side layout indicator (master / dwindle / scrolling) when present
                    Text {
                        visible: (wsCell.ws.layout || "") !== ""
                        anchors.right: parent.right
                        anchors.rightMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        text: wsCell.ws.layout || ""
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(10)
                    }
                }

                // ── Scaled Workspace Desktop Canvas ───────────────────────────
                Item {
                    id: wsCanvas
                    y: root.gridLayout.headerH
                    width: root.gridLayout.cardW
                    height: root.gridLayout.cardH

                    // Click on empty desktop area activates that workspace
                    MouseArea {
                        id: wsMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            Overview.activateWorkspace(wsCell.ws.isSpecial ? wsCell.ws.name : wsCell.ws.id)
                        }
                    }

                    // Rounded mask for the wallpaper canvas
                    Rectangle {
                        id: canvasMask
                        anchors.fill: parent
                        radius: Theme.r(14)
                        visible: false
                        layer.enabled: true
                    }

                    Item {
                        id: canvasBackdrop
                        anchors.fill: parent
                        visible: false

                        Rectangle {
                            anchors.fill: parent
                            color: Theme.surfaceRecessed
                        }

                        Image {
                            anchors.fill: parent
                            source: root.panelActive && Overview.wallpaperPath !== ""
                                ? ("file://" + Overview.wallpaperPath) : ""
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: true
                            sourceSize.width: Math.max(320, Math.ceil(wsCanvas.width))
                            opacity: wsCell.ws.isNewEmpty ? 0.35 : 0.86
                        }

                        // Subtle Umbriel-style workspace tint so window previews read sharply
                        Rectangle {
                            anchors.fill: parent
                            color: wsCell.isDragTarget
                                ? Qt.alpha(Theme.accent, 0.22)
                                : Qt.alpha(Theme.notchBg, wsCell.ws.isNewEmpty ? 0.48 : 0.24)
                        }
                    }

                    MultiEffect {
                        anchors.fill: parent
                        source: canvasBackdrop
                        maskEnabled: true
                        maskSource: canvasMask
                    }

                    // Empty "+" workspace centerpiece
                    Column {
                        visible: !wsCell.ws.windows || wsCell.ws.windows.length === 0
                        anchors.centerIn: parent
                        spacing: 6
                        opacity: (wsCell.isEmptySelected || wsMouse.containsMouse || wsCell.isDragTarget) ? 1.0 : 0.65

                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 40
                            height: 40
                            radius: Theme.full(40)
                            color: (wsCell.isEmptySelected || wsCell.isDragTarget)
                                ? Qt.alpha(Theme.accent, 0.25)
                                : Qt.alpha(Theme.surfaceElevated, 0.72)
                            border.width: Theme.bw(1)
                            border.color: (wsCell.isEmptySelected || wsCell.isDragTarget)
                                ? Theme.accent : Theme.surfaceBorderStrong

                            Text {
                                anchors.centerIn: parent
                                text: wsCell.ws.isNewEmpty ? "󰐕" : "󰍹"
                                color: (wsCell.isEmptySelected || wsCell.isDragTarget) ? Theme.accent : Theme.fgMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(18)
                            }
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: wsCell.isDragTarget
                                ? ("Drop onto " + root.workspaceLabel(wsCell.ws))
                                : (wsCell.ws.isNewEmpty ? ("Workspace " + root.workspaceLabel(wsCell.ws)) : "No windows")
                            color: Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.Medium
                        }
                    }

                    // ── Scaled Live Window Previews ───────────────────────────
                    Item {
                        id: windowLayer
                        anchors.fill: parent
                        anchors.margins: 4

                        Repeater {
                            model: wsCell.ws.windows || []

                            Item {
                                id: winTile
                                required property var modelData

                                readonly property var win: modelData
                                readonly property var waylandToplevel: root.waylandByHex[win.address] || null
                                readonly property string iconName: root.resolveIcon(win.appClass)
                                readonly property bool isSelected: root.selectedAddr === win.address
                                readonly property bool isHovered: winMouse.containsMouse && root.dragWin === null
                                readonly property bool isDragged: root.dragWin !== null && root.dragWin.address === win.address
                                readonly property real tilePad: 2

                                x: Math.round(win.relX * windowLayer.width) + tilePad
                                y: Math.round(win.relY * windowLayer.height) + tilePad
                                width: Math.max(36, Math.round(win.relW * windowLayer.width) - tilePad * 2)
                                height: Math.max(28, Math.round(win.relH * windowLayer.height) - tilePad * 2)
                                z: win.z + (isSelected ? 50 : 0) + (isHovered ? 40 : 0)
                                opacity: isDragged ? 0.32 : 1.0

                                // Window tile body with fallback surface + live ScreencopyView
                                Rectangle {
                                    id: winFrame
                                    anchors.fill: parent
                                    radius: Theme.r(8)
                                    color: Theme.surfaceElevated
                                    clip: true

                                    // Fallback app icon + title while ScreencopyView initializes (or if unavailable)
                                    Column {
                                        visible: !livePreview.hasContent
                                        anchors.centerIn: parent
                                        width: Math.max(24, parent.width - 16)
                                        spacing: 6

                                        Item {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            width: 28
                                            height: 28

                                            Image {
                                                anchors.fill: parent
                                                visible: winTile.iconName !== ""
                                                source: winTile.iconName !== "" ? ("image://icon/" + winTile.iconName) : ""
                                                smooth: true
                                                mipmap: true
                                            }

                                            Text {
                                                anchors.centerIn: parent
                                                visible: winTile.iconName === ""
                                                text: "󰖯"
                                                color: Theme.fgMuted
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fs(20)
                                            }
                                        }

                                        Text {
                                            visible: winTile.height >= 64
                                            width: parent.width
                                            horizontalAlignment: Text.AlignHCenter
                                            text: winTile.win.title
                                            color: Theme.fgMuted
                                            font.family: Theme.fontFamilySans
                                            font.pixelSize: Theme.fs(11)
                                            elide: Text.ElideRight
                                            maximumLineCount: 1
                                        }
                                    }

                                    // Live Wayland window preview via hyprland-toplevel-export-v1
                                    ScreencopyView {
                                        id: livePreview
                                        anchors.fill: parent
                                        captureSource: root.panelActive && winTile.waylandToplevel
                                            ? winTile.waylandToplevel : null
                                        live: Overview.open
                                        paintCursor: false
                                    }

                                    // Subtle frosted bottom title strip (hidden on tiny windows)
                                    Rectangle {
                                        visible: winTile.height >= 48 && winTile.width >= 76
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.margins: 5
                                        height: 24
                                        radius: Theme.r(6)
                                        color: Qt.alpha(Theme.notchBg, (winTile.isSelected || winTile.isHovered) ? 0.90 : 0.78)
                                        border.width: Theme.bw(1)
                                        border.color: Qt.alpha(Theme.fg, (winTile.isSelected || winTile.isHovered) ? 0.18 : 0.08)

                                        Row {
                                            anchors.fill: parent
                                            anchors.leftMargin: 6
                                            anchors.rightMargin: 6
                                            spacing: 5

                                            Item {
                                                width: 14
                                                height: 14
                                                anchors.verticalCenter: parent.verticalCenter

                                                Image {
                                                    anchors.fill: parent
                                                    visible: winTile.iconName !== ""
                                                    source: winTile.iconName !== "" ? ("image://icon/" + winTile.iconName) : ""
                                                    smooth: true
                                                    mipmap: true
                                                }

                                                Text {
                                                    anchors.centerIn: parent
                                                    visible: winTile.iconName === ""
                                                    text: "󰖯"
                                                    color: Theme.fgMuted
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fs(11)
                                                }
                                            }

                                            Text {
                                                width: Math.max(0, parent.width - 20 - (floatDot.visible ? 10 : 0))
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: winTile.win.title
                                                color: Theme.fg
                                                font.family: Theme.fontFamilySans
                                                font.pixelSize: Theme.fs(10)
                                                font.weight: winTile.isSelected ? Font.DemiBold : Font.Normal
                                                elide: Text.ElideRight
                                                maximumLineCount: 1
                                            }

                                            Rectangle {
                                                id: floatDot
                                                visible: winTile.win.floating || winTile.win.urgent
                                                width: 5
                                                height: 5
                                                radius: Theme.full(5)
                                                anchors.verticalCenter: parent.verticalCenter
                                                color: winTile.win.urgent ? Theme.alert : Theme.accent
                                            }
                                        }
                                    }

                                    // Umbriel-style direct shortcut letter badge (top-left)
                                    Rectangle {
                                        visible: (winTile.win.hint || "") !== ""
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.margins: 6
                                        width: 24
                                        height: 24
                                        radius: Theme.r(7)
                                        color: (winTile.isSelected || winTile.isHovered)
                                            ? Theme.accent
                                            : Qt.alpha(Theme.notchBg, 0.90)
                                        border.width: Theme.bw(1.5)
                                        border.color: (winTile.isSelected || winTile.isHovered)
                                            ? Theme.accent
                                            : Qt.alpha(Theme.accent, 0.85)

                                        Text {
                                            anchors.centerIn: parent
                                            text: (winTile.win.hint || "").toUpperCase()
                                            color: (winTile.isSelected || winTile.isHovered)
                                                ? Theme.onAccent : Theme.fg
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(12)
                                            font.weight: Font.Bold
                                        }
                                    }
                                }

                                // Crisp selection / hover / urgency ring drawn cleanly above preview
                                Rectangle {
                                    anchors.fill: parent
                                    radius: Theme.r(8)
                                    color: "transparent"
                                    border.width: (winTile.isSelected || winTile.isHovered)
                                        ? Theme.bw(2)
                                        : Theme.bw(1)
                                    border.color: winTile.win.urgent
                                        ? Theme.alert
                                        : (winTile.isSelected
                                            ? Theme.accent
                                            : (winTile.isHovered
                                                ? Qt.alpha(Theme.accent, 0.78)
                                                : Qt.alpha(Theme.fg, 0.16)))
                                }

                                // Click to focus, middle-click to close, drag to move across workspaces.
                                MouseArea {
                                    id: winMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                    cursorShape: root.dragWin !== null ? Qt.ClosedHandCursor : Qt.PointingHandCursor

                                    property real pressRootX: 0
                                    property real pressRootY: 0
                                    property bool startedDrag: false

                                    onEntered: {
                                        if (root.dragWin === null) {
                                            root.selectedAddr = winTile.win.address
                                            root.selectedWsIdx = wsCell.index
                                        }
                                    }

                                    onPressed: mouse => {
                                        if (mouse.button === Qt.MiddleButton) {
                                            Overview.closeWindow(winTile.win.address)
                                            mouse.accepted = true
                                            return
                                        }
                                        const pt = winMouse.mapToItem(backdropLayer, mouse.x, mouse.y)
                                        pressRootX = pt.x
                                        pressRootY = pt.y
                                        startedDrag = false
                                    }

                                    onPositionChanged: mouse => {
                                        if ((mouse.buttons & Qt.LeftButton) === 0)
                                            return
                                        const pt = winMouse.mapToItem(backdropLayer, mouse.x, mouse.y)
                                        if (!startedDrag) {
                                            const dist = Math.hypot(pt.x - pressRootX, pt.y - pressRootY)
                                            if (dist >= 10) {
                                                startedDrag = true
                                                root.dragWin = {
                                                    address: winTile.win.address,
                                                    title: winTile.win.title,
                                                    icon: winTile.iconName,
                                                    hint: winTile.win.hint,
                                                    workspaceId: wsCell.ws.id
                                                }
                                            }
                                        }
                                        if (startedDrag) {
                                            root.dragX = pt.x
                                            root.dragY = pt.y
                                            root.dragTargetWsIdx = root.workspaceIndexAt(pt.x, pt.y)
                                        }
                                    }

                                    onReleased: mouse => {
                                        if (mouse.button !== Qt.LeftButton)
                                            return
                                        if (startedDrag && root.dragWin !== null) {
                                            const targetIdx = root.dragTargetWsIdx
                                            const addr = root.dragWin.address
                                            const fromId = root.dragWin.workspaceId
                                            root.dragWin = null
                                            root.dragTargetWsIdx = -1
                                            startedDrag = false
                                            if (targetIdx >= 0 && targetIdx < root.workspaces.length) {
                                                const dest = root.workspaces[targetIdx]
                                                if (dest && !dest.isSpecial && dest.id !== fromId)
                                                    Overview.moveWindow(addr, dest.id)
                                            }
                                        } else {
                                            Overview.activateWindow(winTile.win.address)
                                        }
                                    }

                                    onCanceled: {
                                        startedDrag = false
                                        root.dragWin = null
                                        root.dragTargetWsIdx = -1
                                    }
                                }
                            }
                        }
                    }

                    // Workspace canvas border ring
                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.r(14)
                        color: "transparent"
                        border.width: (wsCell.isDragTarget || wsCell.isEmptySelected || wsCell.ws.active)
                            ? Theme.bw(2)
                            : Theme.bw(1)
                        border.color: wsCell.isDragTarget
                            ? Theme.accent
                            : (wsCell.isEmptySelected
                                ? Theme.accent
                                : (wsCell.ws.active
                                    ? Qt.alpha(Theme.accent, 0.65)
                                    : (wsMouse.containsMouse
                                        ? Qt.alpha(Theme.fg, 0.32)
                                        : (Theme.outlined ? Theme.outlineColor : Theme.surfaceBorderStrong))))
                    }
                }
            }
        }
    }

    // ── Floating Drag Ghost Chip ──────────────────────────────────────────────
    Rectangle {
        visible: root.dragWin !== null
        x: Math.max(8, Math.min(root.screenW - width - 8, root.dragX - width / 2))
        y: Math.max(8, Math.min(root.screenH - height - 8, root.dragY - height / 2))
        z: 999
        height: 36
        width: Math.min(260, dragRow.implicitWidth + 24)
        radius: Theme.r(10)
        color: Qt.alpha(Theme.notchBg, 0.94)
        border.width: Theme.bw(1.5)
        border.color: Theme.accent

        Row {
            id: dragRow
            anchors.centerIn: parent
            spacing: 8

            Item {
                width: 18
                height: 18
                anchors.verticalCenter: parent.verticalCenter

                Image {
                    anchors.fill: parent
                    visible: root.dragWin && root.dragWin.icon !== ""
                    source: root.dragWin && root.dragWin.icon !== "" ? ("image://icon/" + root.dragWin.icon) : ""
                    smooth: true
                    mipmap: true
                }

                Text {
                    anchors.centerIn: parent
                    visible: !root.dragWin || root.dragWin.icon === ""
                    text: "󰖯"
                    color: Theme.accent
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(14)
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(180, implicitWidth)
                text: root.dragWin ? root.dragWin.title : ""
                color: Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
                font.weight: Font.Medium
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }
    }
}
