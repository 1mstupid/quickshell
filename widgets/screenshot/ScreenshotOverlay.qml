pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"

// One frozen screen for Screenshot. Supports full keyboard control (quadrant
// grid bisect `g` + `1-4`, vim/arrow move + Alt resize, Tab window cycling,
// monitor switching `m`) alongside mouse drag/hover, plus a locked bottom-center
// modular pill toolbar with an inline Ophelia Ask trigger (`a`).
PanelWindow {
    id: root

    required property var modelData
    required property var screenshot

    readonly property bool current: modelData.name === screenshot.activeName
    readonly property color scrim: Qt.alpha(Theme.bg, 0.58)
    readonly property bool cut: current && screenshot.hasSelection

    // Quadrant bisect (`g`): lets keyboard users pinpoint any region in 2-3 keypresses
    property bool gridActive: false
    property var gridStack: []

    // Inline custom question prompt (`a`) right beneath the selection
    property bool askOpen: false

    // Smooth visual easing for keyboard moves/resizes/window cycling (instant during mouse drag)
    readonly property bool smoothBox: !screenshot.dragging

    screen: modelData
    visible: true
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    // the frozen screen must not slide in over the live one
    WlrLayershell.namespace: "qs_screenshot"
    WlrLayershell.keyboardFocus: root.current ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    color: "transparent"

    // Bounds currently divided by the 2x2 quadrant grid
    readonly property real gridX: cut ? screenshot.selX : 0
    readonly property real gridY: cut ? screenshot.selY : 0
    readonly property real gridW: cut ? screenshot.selW : width
    readonly property real gridH: cut ? screenshot.selH : height

    // Moves the selection onto this screen, so keys and capture act on it
    function claim() {
        if (root.current)
            return;
        root.screenshot.activeName = root.modelData.name;
        gridActive = false;
        gridStack = [];
        askOpen = false;
        if (root.screenshot.mode === "screen")
            root.screenshot.setRegion(0, 0, root.width, root.height);
        else if (root.screenshot.mode === "window")
            root.screenshot.selectWindowIndex(root.modelData.name, 0);
        else
            root.screenshot.resetSelection();
    }

    // Window mode: the selection becomes the window under the pointer, if any
    function hover(x: real, y: real) {
        const win = root.screenshot.windowAt(root.modelData.name, x, y);
        if (win)
            root.screenshot.setRegion(win.x, win.y, win.x + win.w, win.y + win.h);
        else
            root.screenshot.resetSelection();
    }

    function clampX(v: real): real { return Math.max(0, Math.min(v, root.width)); }
    function clampY(v: real): real { return Math.max(0, Math.min(v, root.height)); }

    // Ensures a selection box exists before keyboard move/resize (spawns centered box if empty).
    function ensureBox() {
        if (root.screenshot.mode !== "region")
            root.screenshot.mode = "region";
        if (!root.screenshot.hasSelection) {
            const w = Math.min(460, Math.round(root.width * 0.32));
            const h = Math.min(280, Math.round(root.height * 0.28));
            const x = Math.round((root.width - w) / 2);
            const y = Math.round((root.height - h) / 2);
            root.screenshot.setRegion(x, y, x + w, y + h);
        }
    }

    // Moves or resizes the selection box via keyboard (`dx`, `dy` in logical px).
    function adjustBox(dx: real, dy: real, resizing: bool) {
        ensureBox();
        let x = root.screenshot.selX;
        let y = root.screenshot.selY;
        let w = root.screenshot.selW;
        let h = root.screenshot.selH;
        if (resizing) {
            w = Math.max(24, Math.min(root.width - x, w + dx));
            h = Math.max(24, Math.min(root.height - y, h + dy));
        } else {
            x = Math.max(0, Math.min(root.width - w, x + dx));
            y = Math.max(0, Math.min(root.height - h, y + dy));
        }
        root.screenshot.setRegion(x, y, x + w, y + h);
    }

    // Narrows the selection to quadrant `q` (1=TL, 2=TR, 3=BL, 4=BR) during grid bisect.
    function pickQuadrant(q: int) {
        if (root.screenshot.mode !== "region")
            root.screenshot.mode = "region";
        const bx = root.gridX;
        const by = root.gridY;
        const bw = root.gridW;
        const bh = root.gridH;
        const prev = root.cut ? { x: bx, y: by, w: bw, h: bh } : null;
        gridStack = gridStack.concat([prev]);

        const hw = bw / 2;
        const hh = bh / 2;
        const nx = (q === 2 || q === 4) ? bx + hw : bx;
        const ny = (q === 3 || q === 4) ? by + hh : by;
        root.screenshot.setRegion(nx, ny, nx + hw, ny + hh);
        Sounds.play("slide");
    }

    // Pops one level of quadrant bisect (or exits grid mode when already at root).
    function popQuadrant() {
        if (gridStack.length === 0) {
            gridActive = false;
            return;
        }
        const next = gridStack.slice();
        const prev = next.pop();
        gridStack = next;
        if (prev)
            root.screenshot.setRegion(prev.x, prev.y, prev.x + prev.w, prev.y + prev.h);
        else
            root.screenshot.resetSelection();
        Sounds.play("slide");
    }

    function openAskInput() {
        if (!root.screenshot.hasSelection)
            return;
        gridActive = false;
        askOpen = true;
        askInput.text = "";
        askInput.forceActiveFocus();
    }

    function closeAskInput() {
        askOpen = false;
        keyRoot.forceActiveFocus();
    }

    Component.onCompleted: {
        if (current)
            keyRoot.forceActiveFocus();
    }

    onCurrentChanged: {
        if (current) {
            keyRoot.forceActiveFocus();
        } else {
            gridActive = false;
            gridStack = [];
            askOpen = false;
        }
    }

    Connections {
        target: root.screenshot
        function onModeChanged() {
            if (root.current && root.screenshot.mode === "screen")
                root.screenshot.setRegion(0, 0, root.width, root.height);
            if (root.screenshot.mode !== "region") {
                root.gridActive = false;
                root.gridStack = [];
            }
        }
    }

    // Root keyboard handler (active on whichever screen currently owns the selection).
    Item {
        id: keyRoot
        anchors.fill: parent
        focus: root.current && !root.askOpen

        Keys.onPressed: event => {
            if (!root.current || root.askOpen)
                return;
            const k = event.key;
            const shift = (event.modifiers & Qt.ShiftModifier) !== 0;
            const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
            const alt = (event.modifiers & Qt.AltModifier) !== 0;

            if (k === Qt.Key_Escape) {
                if (root.gridActive) root.gridActive = false;
                else root.screenshot.cancel();
                event.accepted = true;
                return;
            }

            // Quadrant bisect mode (`g`): 1-4 narrow, Backspace pops, g/Enter exits keeping box
            if (root.gridActive) {
                if (k === Qt.Key_1) { root.pickQuadrant(1); event.accepted = true; return; }
                if (k === Qt.Key_2) { root.pickQuadrant(2); event.accepted = true; return; }
                if (k === Qt.Key_3) { root.pickQuadrant(3); event.accepted = true; return; }
                if (k === Qt.Key_4) { root.pickQuadrant(4); event.accepted = true; return; }
                if (k === Qt.Key_Backspace) { root.popQuadrant(); event.accepted = true; return; }
                if (k === Qt.Key_G || k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
                    root.gridActive = false;
                    event.accepted = true;
                    return;
                }
            }

            // Directional keys: cycle windows in window mode, or move/resize box in region mode
            const step = shift ? 8 : ctrl ? 96 : 24;
            const left = k === Qt.Key_Left || k === Qt.Key_H;
            const right = k === Qt.Key_Right || k === Qt.Key_L;
            const up = k === Qt.Key_Up || k === Qt.Key_K;
            const down = k === Qt.Key_Down || k === Qt.Key_J;
            if (left || right || up || down) {
                if (root.screenshot.mode === "window") {
                    root.screenshot.cycleWindow(right || down ? 1 : -1);
                } else {
                    const dx = left ? -step : right ? step : 0;
                    const dy = up ? -step : down ? step : 0;
                    root.adjustBox(dx, dy, alt);
                }
                event.accepted = true;
                return;
            }

            // Window cycling via Tab / Shift+Tab
            if (k === Qt.Key_Tab) {
                root.screenshot.cycleWindow(1);
                event.accepted = true;
                return;
            }
            if (k === Qt.Key_Backtab) {
                root.screenshot.cycleWindow(-1);
                event.accepted = true;
                return;
            }

            // Mode & monitor switches
            if (k === Qt.Key_R) { root.screenshot.setMode("region"); event.accepted = true; return; }
            if (k === Qt.Key_W) { root.screenshot.setMode("window"); event.accepted = true; return; }
            if (k === Qt.Key_S) { root.screenshot.setMode("screen"); event.accepted = true; return; }
            if (k === Qt.Key_G) {
                if (root.screenshot.mode !== "region")
                    root.screenshot.setMode("region");
                root.gridActive = true;
                root.gridStack = [];
                Sounds.play("slide");
                event.accepted = true;
                return;
            }
            if (k === Qt.Key_M || k === Qt.Key_BracketRight) {
                root.screenshot.switchScreen(1);
                event.accepted = true;
                return;
            }
            if (k === Qt.Key_BracketLeft) {
                root.screenshot.switchScreen(-1);
                event.accepted = true;
                return;
            }

            // Actions requiring an active selection
            if (!root.screenshot.hasSelection)
                return;

            if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                root.screenshot.finish("save");
            } else if (k === Qt.Key_C || k === Qt.Key_Y) {
                root.screenshot.finish("copy");
            } else if (k === Qt.Key_E) {
                root.screenshot.finish("edit");
            } else if (k === Qt.Key_A || k === Qt.Key_Question || k === Qt.Key_Slash) {
                root.openAskInput();
            } else {
                return;
            }
            event.accepted = true;
        }
    }

    // Frozen screen backdrop
    Image {
        anchors.fill: parent
        source: "file://" + root.screenshot.tempPath(root.modelData.name)
        fillMode: Image.Stretch
        cache: false
    }

    // Animated selection geometry (smooth for keyboard moves/bisects, instant for mouse drag)
    property real visX: root.screenshot.selX
    property real visY: root.screenshot.selY
    property real visW: root.screenshot.selW
    property real visH: root.screenshot.selH
    Behavior on visX { enabled: root.smoothBox && root.cut; NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
    Behavior on visY { enabled: root.smoothBox && root.cut; NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
    Behavior on visW { enabled: root.smoothBox && root.cut; NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
    Behavior on visH { enabled: root.smoothBox && root.cut; NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

    // Scrim around the selection cutout
    Rectangle {
        anchors.fill: parent
        color: root.scrim
        visible: !root.cut
    }
    Rectangle {
        visible: root.cut
        color: root.scrim
        x: 0; y: 0
        width: root.width
        height: Math.max(0, root.visY)
    }
    Rectangle {
        visible: root.cut
        color: root.scrim
        x: 0; y: root.visY + root.visH
        width: root.width
        height: Math.max(0, root.height - y)
    }
    Rectangle {
        visible: root.cut
        color: root.scrim
        x: 0; y: root.visY
        width: Math.max(0, root.visX)
        height: root.visH
    }
    Rectangle {
        visible: root.cut
        color: root.scrim
        x: root.visX + root.visW; y: root.visY
        width: Math.max(0, root.width - x)
        height: root.visH
    }

    // Selection frame + tactile corner brackets
    Item {
        visible: root.cut
        x: root.visX
        y: root.visY
        width: root.visW
        height: root.visH

        Rectangle {
            anchors.fill: parent
            color: "transparent"
            border.width: Theme.bw(1)
            border.color: Qt.alpha(Theme.accent, 0.85)
        }

        // Four crisp corner brackets for tactile framing
        readonly property real arm: Math.min(14, Math.max(6, Math.min(width, height) / 4))
        readonly property real thick: Math.max(2, Theme.bw(2))

        // Top-left
        Rectangle { x: -1; y: -1; width: parent.arm; height: parent.thick; color: Theme.accent }
        Rectangle { x: -1; y: -1; width: parent.thick; height: parent.arm; color: Theme.accent }
        // Top-right
        Rectangle { x: parent.width - parent.arm + 1; y: -1; width: parent.arm; height: parent.thick; color: Theme.accent }
        Rectangle { x: parent.width - parent.thick + 1; y: -1; width: parent.thick; height: parent.arm; color: Theme.accent }
        // Bottom-left
        Rectangle { x: -1; y: parent.height - parent.thick + 1; width: parent.arm; height: parent.thick; color: Theme.accent }
        Rectangle { x: -1; y: parent.height - parent.arm + 1; width: parent.thick; height: parent.arm; color: Theme.accent }
        // Bottom-right
        Rectangle { x: parent.width - parent.arm + 1; y: parent.height - parent.thick + 1; width: parent.arm; height: parent.thick; color: Theme.accent }
        Rectangle { x: parent.width - parent.thick + 1; y: parent.height - parent.arm + 1; width: parent.thick; height: parent.arm; color: Theme.accent }
    }

    // 2x2 Quadrant Bisect overlay (`g` mode): crosshairs + tactile 1/2/3/4 badges
    Item {
        visible: root.current && root.gridActive
        x: root.gridX
        y: root.gridY
        width: root.gridW
        height: root.gridH

        Rectangle {
            anchors.fill: parent
            color: "transparent"
            border.width: Theme.bw(1)
            border.color: Qt.alpha(Theme.accent, 0.55)
        }
        // Vertical & horizontal bisectors
        Rectangle {
            x: Math.round(parent.width / 2)
            y: 0
            width: 1
            height: parent.height
            color: Qt.alpha(Theme.accent, 0.65)
        }
        Rectangle {
            x: 0
            y: Math.round(parent.height / 2)
            width: parent.width
            height: 1
            color: Qt.alpha(Theme.accent, 0.65)
        }

        Repeater {
            model: [
                { num: "1", cx: 0.25, cy: 0.25 },
                { num: "2", cx: 0.75, cy: 0.25 },
                { num: "3", cx: 0.25, cy: 0.75 },
                { num: "4", cx: 0.75, cy: 0.75 }
            ]

            Rectangle {
                required property var modelData
                width: 30
                height: 30
                radius: Theme.r(9)
                x: Math.round(parent.width * modelData.cx - width / 2)
                y: Math.round(parent.height * modelData.cy - height / 2)
                color: Qt.alpha(Theme.notchBg, 0.9)
                border.width: Theme.bw(1.5)
                border.color: Theme.accent

                Text {
                    anchors.centerIn: parent
                    text: modelData.num
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(13)
                    font.bold: true
                    color: Theme.fg
                }
            }
        }
    }

    // Pointer interaction (declared before the floating dock so dock chips receive clicks cleanly)
    MouseArea {
        id: pointer

        property real startX: 0
        property real startY: 0
        property bool drawing: false

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: root.screenshot.mode === "region" ? Qt.CrossCursor : Qt.ArrowCursor

        function follow(x: real, y: real) {
            if (root.screenshot.mode === "screen") {
                root.claim();
            } else if (root.screenshot.mode === "window" && !root.screenshot.pinned) {
                root.claim();
                root.hover(x, y);
            }
        }

        onEntered: follow(mouseX, mouseY)
        onPositionChanged: mouse => {
            follow(mouse.x, mouse.y);
            if (drawing)
                root.screenshot.setRegion(startX, startY, root.clampX(mouse.x), root.clampY(mouse.y));
        }
        onPressed: mouse => {
            if (root.askOpen)
                root.closeAskInput();
            root.gridActive = false;
            if (root.screenshot.mode === "region") {
                root.claim();
                startX = root.clampX(mouse.x);
                startY = root.clampY(mouse.y);
                drawing = true;
                root.screenshot.dragging = true;
                root.screenshot.setRegion(startX, startY, startX, startY);
            } else if (root.screenshot.mode === "window") {
                root.claim();
                root.hover(mouse.x, mouse.y);
                root.screenshot.pinned = root.screenshot.hasSelection;
            }
        }
        onReleased: {
            drawing = false;
            root.screenshot.dragging = false;
        }
        onDoubleClicked: root.screenshot.finish("save")
    }

    // Tactile modular capsule surface matching the pill toolbar aesthetic (Soft + 16-bit).
    component HudPill: Rectangle {
        id: pill
        property bool highlighted: false
        property bool dimmed: false

        implicitHeight: 42
        radius: Theme.full(height)
        color: Theme.outlined
            ? Theme.notchBg
            : Qt.alpha(Theme.surfaceElevated, Theme.light ? 0.94 : 0.92)
        border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
        border.color: highlighted
            ? Qt.alpha(Theme.accent, 0.62)
            : (Theme.outlined ? Theme.outlineColor : Qt.alpha(Theme.fg, Theme.light ? 0.16 : 0.11))
        opacity: dimmed ? 0.42 : 1.0
        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutQuad } }
        Behavior on border.color { ColorAnimation { duration: 110 } }

        // Shield HUD pills from falling through to the background selection MouseArea
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.ArrowCursor
        }

        // Subtle inner top specular rim on Soft dark skin
        Rectangle {
            visible: Theme.softSkin && !Theme.outlined && !Theme.light
            anchors {
                top: parent.top
                left: parent.left
                right: parent.right
                topMargin: 1
                leftMargin: Math.min(parent.width * 0.25, parent.radius * 0.65)
                rightMargin: Math.min(parent.width * 0.25, parent.radius * 0.65)
            }
            height: 1
            color: Theme.surfaceHighlight
        }
    }

    // Segmented text option inside a HudPill (active option sits in an elevated inner capsule).
    component SegItem: Rectangle {
        id: seg
        property string label: ""
        property bool active: false
        property bool enabledAction: true
        signal clicked()

        implicitWidth: segText.implicitWidth + 20
        implicitHeight: 30
        radius: Theme.full(height)
        color: active
            ? (Theme.outlined ? root.activeSegFill : Qt.alpha(Theme.fg, Theme.light ? 0.11 : 0.12))
            : (segHover.hovered && enabledAction ? Qt.alpha(Theme.fg, Theme.light ? 0.06 : 0.07) : "transparent")
        border.width: (active && Theme.outlined) ? Theme.bw(1) : 0
        border.color: Theme.outlineColor
        Behavior on color { ColorAnimation { duration: 95 } }

        Text {
            id: segText
            anchors.centerIn: parent
            text: seg.label
            textFormat: Text.PlainText
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(11.5)
            font.weight: seg.active ? Font.Medium : Font.Normal
            color: seg.active ? Theme.fg
                : (segHover.hovered && seg.enabledAction ? Theme.fg : Theme.fgFaint)
            Behavior on color { ColorAnimation { duration: 95 } }
        }

        HoverHandler { id: segHover }
        TapHandler {
            enabled: seg.enabledAction
            onTapped: seg.clicked()
        }
    }

    // Recessed circular icon button nested inside a HudPill (optional primary accent fill).
    component CircleBtn: Rectangle {
        id: cbtn
        property string glyph: ""
        property bool primary: false
        property bool active: false
        property bool enabledAction: true
        signal clicked()

        implicitWidth: 30
        implicitHeight: 30
        radius: Theme.full(height)
        color: (primary || active)
            ? (cHover.hovered && enabledAction ? Qt.lighter(Theme.accent, 1.08) : Theme.accent)
            : (cHover.hovered && enabledAction
                ? Qt.alpha(Theme.fg, Theme.light ? 0.13 : 0.15)
                : Qt.alpha(Theme.fg, Theme.light ? 0.07 : 0.08))
        border.width: Theme.outlined ? Theme.bw(1) : 0
        border.color: (primary || active) ? Theme.accent : Theme.outlineColor
        Behavior on color { ColorAnimation { duration: 95 } }

        Text {
            anchors.centerIn: parent
            text: cbtn.glyph
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(13)
            color: (cbtn.primary || cbtn.active) ? Theme.onAccent
                : (cHover.hovered && cbtn.enabledAction ? Theme.fg : Theme.fgMuted)
        }

        HoverHandler { id: cHover }
        TapHandler {
            enabled: cbtn.enabledAction
            onTapped: cbtn.clicked()
        }
    }

    // Compact icon + label action button inside the Capture Actions capsule.
    component ActionItem: Rectangle {
        id: act
        property string glyph: ""
        property string label: ""
        property bool primary: false
        property bool enabledAction: true
        signal clicked()

        implicitWidth: actRow.implicitWidth + (primary ? 20 : 16)
        implicitHeight: 30
        radius: Theme.full(height)
        color: primary
            ? (actHover.hovered && enabledAction ? Qt.lighter(Theme.accent, 1.08) : Theme.accent)
            : (actHover.hovered && enabledAction ? Qt.alpha(Theme.fg, Theme.light ? 0.09 : 0.10) : "transparent")
        border.width: (primary && Theme.outlined) ? Theme.bw(1) : 0
        border.color: Theme.accent
        Behavior on color { ColorAnimation { duration: 95 } }

        Row {
            id: actRow
            anchors.centerIn: parent
            spacing: 6

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: act.glyph
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(12)
                color: act.primary ? Theme.onAccent
                    : (actHover.hovered && act.enabledAction ? Theme.fg : Theme.fgMuted)
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: act.label
                textFormat: Text.PlainText
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11.5)
                font.weight: act.primary ? Font.Medium : Font.Normal
                color: act.primary ? Theme.onAccent
                    : (actHover.hovered && act.enabledAction ? Theme.fg : Theme.fgMuted)
            }
        }

        HoverHandler { id: actHover }
        TapHandler {
            enabled: act.enabledAction
            onTapped: act.clicked()
        }
    }

    readonly property color activeSegFill: Qt.alpha(Theme.fg, Theme.light ? 0.12 : 0.14)

    // Locked bottom-center modular horizontal HUD toolbar (stays fixed in place, never follows the region).
    Item {
        id: bottomHud

        visible: root.current
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.edgeInset * 3 + 4
        implicitWidth: root.askOpen ? askPill.implicitWidth : hudRow.implicitWidth
        implicitHeight: 42
        width: Math.min(root.width - 24, implicitWidth)
        height: implicitHeight
        opacity: pointer.drawing ? 0.28 : 1.0
        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutQuad } }

        // Main horizontal toolbar of modular pills
        Row {
            id: hudRow
            visible: !root.askOpen
            anchors.centerIn: parent
            spacing: 8

            // 1. Mode segmented control + Quadrant Grid bisect toggle
            HudPill {
                implicitWidth: modeRow.implicitWidth + 12 + 2 * border.width

                Row {
                    id: modeRow
                    anchors.centerIn: parent
                    spacing: 2

                    SegItem {
                        label: "Region"
                        active: root.screenshot.mode === "region" && !root.gridActive
                        onClicked: {
                            root.gridActive = false;
                            root.screenshot.setMode("region");
                        }
                    }
                    SegItem {
                        label: "Window"
                        active: root.screenshot.mode === "window"
                        onClicked: {
                            root.gridActive = false;
                            root.screenshot.setMode("window");
                        }
                    }
                    SegItem {
                        label: "Screen"
                        active: root.screenshot.mode === "screen"
                        onClicked: {
                            root.gridActive = false;
                            root.screenshot.setMode("screen");
                        }
                    }

                    Item { width: 4; height: 1 }

                    CircleBtn {
                        glyph: "󰕰"
                        active: root.gridActive
                        onClicked: {
                            if (root.gridActive) {
                                root.gridActive = false;
                            } else {
                                if (root.screenshot.mode !== "region")
                                    root.screenshot.setMode("region");
                                root.gridActive = true;
                                root.gridStack = [];
                            }
                            Sounds.play("slide");
                        }
                    }
                }
            }

            // 2. Live readout pill (selection dimensions, bisect step-back, or multi-monitor switcher)
            HudPill {
                implicitWidth: readoutRow.implicitWidth + 20 + 2 * border.width

                Row {
                    id: readoutRow
                    anchors.centerIn: parent
                    spacing: 8

                    // Status dot (accent when selection active, muted when idle)
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 6
                        height: 6
                        radius: Theme.full(height)
                        color: root.cut ? Theme.accent : Qt.alpha(Theme.fg, 0.28)
                        Behavior on color { ColorAnimation { duration: 110 } }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.cut
                            ? (Math.round(root.screenshot.selW) + " × " + Math.round(root.screenshot.selH))
                            : (root.gridActive ? "Bisect" : "Select")
                        textFormat: Text.PlainText
                        font.family: root.cut ? Theme.fontFamilyNum : Theme.fontFamilySans
                        font.features: root.cut ? ({ "tnum": 1 }) : ({})
                        font.pixelSize: Theme.fs(11.5)
                        font.weight: Font.Medium
                        color: root.cut ? Theme.fg : Theme.fgFaint
                    }

                    // Step back one quadrant during bisect
                    CircleBtn {
                        visible: root.gridActive && root.gridStack.length > 0
                        anchors.verticalCenter: parent.verticalCenter
                        implicitWidth: 24
                        implicitHeight: 24
                        glyph: "󰕌"
                        onClicked: root.popQuadrant()
                    }

                    // Multi-monitor pill switcher (only shown when > 1 screen)
                    Rectangle {
                        visible: Quickshell.screens.length > 1
                        anchors.verticalCenter: parent.verticalCenter
                        implicitWidth: monLabel.implicitWidth + 12
                        implicitHeight: 24
                        radius: Theme.full(height)
                        color: monHover.hovered ? Qt.alpha(Theme.fg, 0.12) : Qt.alpha(Theme.fg, 0.06)

                        Text {
                            id: monLabel
                            anchors.centerIn: parent
                            text: root.modelData.name
                            textFormat: Text.PlainText
                            font.family: Theme.fontFamilyAlt
                            font.pixelSize: Theme.fs(10)
                            color: Theme.fgMuted
                        }

                        HoverHandler { id: monHover }
                        TapHandler { onTapped: root.screenshot.switchScreen(1) }
                    }
                }
            }

            // 3. Capture actions pill (Save primary + Copy + Edit)
            HudPill {
                dimmed: !root.cut
                implicitWidth: capRow.implicitWidth + 12 + 2 * border.width

                Row {
                    id: capRow
                    anchors.centerIn: parent
                    spacing: 3

                    ActionItem {
                        glyph: "󰆓"
                        label: "Save"
                        primary: true
                        enabledAction: root.cut
                        onClicked: root.screenshot.finish("save")
                    }
                    ActionItem {
                        glyph: "󰆏"
                        label: "Copy"
                        enabledAction: root.cut
                        onClicked: root.screenshot.finish("copy")
                    }
                    ActionItem {
                        glyph: "󰏫"
                        label: "Edit"
                        enabledAction: root.cut
                        onClicked: root.screenshot.finish("edit")
                    }
                }
            }

            // 4. Icon-only Ophelia Ask capsule (6x6 OpheliaSpark inside a circular button)
            HudPill {
                dimmed: !root.cut
                implicitWidth: 42

                Rectangle {
                    anchors.centerIn: parent
                    width: 30
                    height: 30
                    radius: Theme.full(height)
                    color: opheliaAskHover.hovered && root.cut
                        ? Qt.alpha(Theme.accent, 0.22)
                        : Qt.alpha(Theme.fg, Theme.light ? 0.07 : 0.08)
                    border.width: Theme.outlined ? Theme.bw(1) : 0
                    border.color: Theme.outlineColor
                    Behavior on color { ColorAnimation { duration: 95 } }

                    OpheliaSpark {
                        anchors.centerIn: parent
                        size: 16
                        ready: root.cut
                    }

                    HoverHandler { id: opheliaAskHover }
                    TapHandler {
                        enabled: root.cut
                        onTapped: root.openAskInput()
                    }
                }
            }

            // 5. Cancel circular capsule
            HudPill {
                implicitWidth: 42

                CircleBtn {
                    anchors.centerIn: parent
                    glyph: "󰅖"
                    onClicked: root.screenshot.cancel()
                }
            }
        }

        // Focused inline Ask capsule (replaces the toolbar in the same locked bottom-center spot)
        HudPill {
            id: askPill
            visible: root.askOpen
            anchors.centerIn: parent
            highlighted: true
            implicitWidth: Math.min(root.width - 32, 460)
            implicitHeight: 44

            Row {
                id: askRow
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    leftMargin: 12 + askPill.border.width
                    rightMargin: 7 + askPill.border.width
                }
                spacing: 10

                OpheliaSpark {
                    anchors.verticalCenter: parent.verticalCenter
                    size: 18
                    waiting: true
                }

                TextInput {
                    id: askInput
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(120, askRow.width - 18 - 30 - 30 - 30)
                    color: Theme.fg
                    selectionColor: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.25)
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    clip: true

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: askInput.text === ""
                        text: "Ask Ophelia about this selection…"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(12)
                        color: Theme.fgFaint
                    }

                    Keys.onReturnPressed: {
                        const q = askInput.text.trim();
                        if (q !== "")
                            root.screenshot.finishOphelia("ask", q);
                        else
                            root.screenshot.finishOphelia("explain", "");
                    }
                    Keys.onEnterPressed: {
                        const q = askInput.text.trim();
                        if (q !== "")
                            root.screenshot.finishOphelia("ask", q);
                        else
                            root.screenshot.finishOphelia("explain", "");
                    }
                    Keys.onEscapePressed: event => {
                        event.accepted = true;
                        root.closeAskInput();
                    }
                }

                CircleBtn {
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "󰁔"
                    primary: true
                    onClicked: {
                        const q = askInput.text.trim();
                        if (q !== "")
                            root.screenshot.finishOphelia("ask", q);
                        else
                            root.screenshot.finishOphelia("explain", "");
                    }
                }

                CircleBtn {
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "󰅖"
                    onClicked: root.closeAskInput()
                }
            }
        }
    }
}
