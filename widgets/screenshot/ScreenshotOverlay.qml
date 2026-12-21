pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"

// One frozen screen for Screenshot. Supports full keyboard control (quadrant
// grid bisect `g` + `1-4`, vim/arrow move + Alt resize, Tab window cycling,
// monitor switching `m`) alongside mouse drag/hover, plus a floating tactile
// action dock with direct Luma Study Lens triggers (`1` Hint, `2` Explain,
// `3` LaTeX/Text, `a` custom question).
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
            } else if (k === Qt.Key_C) {
                root.screenshot.finish("copy");
            } else if (k === Qt.Key_E) {
                root.screenshot.finish("edit");
            } else if (k === Qt.Key_1) {
                root.screenshot.finishLuma("hint", "");
            } else if (k === Qt.Key_2) {
                root.screenshot.finishLuma("explain", "");
            } else if (k === Qt.Key_3) {
                root.screenshot.finishLuma("latex", "");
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

    // Tactile clickable chip used inside the floating selection dock
    component DockChip: Rectangle {
        id: chip
        property string keyLabel: ""
        property string text: ""
        property bool accent: false
        signal clicked()

        implicitWidth: chipRow.implicitWidth + 14 + 2 * border.width
        implicitHeight: Math.max(26, chipRow.implicitHeight + 10 + 2 * border.width)
        radius: Theme.full(height)
        color: chipHover.hovered
            ? (accent ? Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.28) : Qt.alpha(Theme.fg, 0.14))
            : (accent ? Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15) : Qt.alpha(Theme.fg, 0.06))
        border.width: Theme.bw(1)
        border.color: accent ? Qt.alpha(Theme.primary, 0.35) : Qt.alpha(Theme.fg, 0.08)
        Behavior on color { ColorAnimation { duration: 90 } }

        Row {
            id: chipRow
            anchors.centerIn: parent
            spacing: 4

            Text {
                visible: chip.keyLabel !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: chip.keyLabel
                font.family: Theme.fontFamilyAlt
                font.pixelSize: Theme.fs(10)
                font.bold: true
                color: chip.accent ? Theme.primary : Qt.alpha(Theme.fg, 0.55)
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: chip.text
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                font.weight: chip.accent ? Font.Medium : Font.Normal
                color: Theme.fg
            }
        }

        HoverHandler { id: chipHover }
        TapHandler { onTapped: chip.clicked() }
    }

    // Floating tactile action dock anchored right under (or above) the active selection
    Rectangle {
        id: dock

        readonly property bool shown: root.cut && !pointer.drawing && !root.gridActive
        readonly property real pad: 10
        readonly property real belowY: root.visY + root.visH + pad
        readonly property real aboveY: root.visY - height - pad
        // Avoid overlapping the bottom hint card
        readonly property real maxY: root.height - hintCard.height - Theme.edgeInset * 4 - height - 6

        visible: shown
        width: Math.min(root.width - 24, (root.askOpen ? askRow.implicitWidth : dockRow.implicitWidth) + 20 + 2 * border.width)
        height: Math.max(38, (root.askOpen ? askRow.implicitHeight : dockRow.implicitHeight) + 12 + 2 * border.width)
        radius: Theme.full(height)
        x: Math.max(12, Math.min(root.width - width - 12, Math.round(root.visX + (root.visW - width) / 2)))
        y: belowY <= maxY ? belowY : (aboveY >= 12 ? aboveY : Math.max(12, maxY))
        color: Qt.alpha(Theme.notchBg, 0.94)
        border.width: Theme.bw(1)
        border.color: root.askOpen ? Qt.alpha(Theme.accent, 0.65) : Qt.alpha(Theme.fg, 0.14)

        Behavior on width { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

        // Standard actions + Luma Study Lens chips
        Row {
            id: dockRow
            visible: !root.askOpen
            anchors.centerIn: parent
            spacing: 5

            DockChip { keyLabel: "↵"; text: "Save"; onClicked: root.screenshot.finish("save") }
            DockChip { keyLabel: "C"; text: "Copy"; onClicked: root.screenshot.finish("copy") }
            DockChip { keyLabel: "E"; text: "Edit"; onClicked: root.screenshot.finish("edit") }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 16
                color: Qt.alpha(Theme.fg, 0.15)
            }

            LumaSpark {
                anchors.verticalCenter: parent.verticalCenter
                size: 11
            }

            DockChip { keyLabel: "1"; text: "Hint"; accent: true; onClicked: root.screenshot.finishLuma("hint", "") }
            DockChip { keyLabel: "2"; text: "Explain"; accent: true; onClicked: root.screenshot.finishLuma("explain", "") }
            DockChip { keyLabel: "3"; text: "LaTeX"; accent: true; onClicked: root.screenshot.finishLuma("latex", "") }
            DockChip { keyLabel: "A"; text: "Ask"; accent: true; onClicked: root.openAskInput() }
        }

        // Inline custom prompt input (`a`) right over the frozen screen
        Row {
            id: askRow
            visible: root.askOpen
            anchors.centerIn: parent
            spacing: 8

            LumaSpark {
                anchors.verticalCenter: parent.verticalCenter
                size: 12
                ready: true
            }

            TextInput {
                id: askInput
                anchors.verticalCenter: parent.verticalCenter
                width: 280
                color: Theme.fg
                selectionColor: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.25)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(12)
                clip: true

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: askInput.text === ""
                    text: "Ask Luma about this selection…"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    color: Qt.alpha(Theme.fg, 0.4)
                }

                Keys.onReturnPressed: {
                    const q = askInput.text.trim();
                    if (q !== "")
                        root.screenshot.finishLuma("ask", q);
                    else
                        root.screenshot.finishLuma("explain", "");
                }
                Keys.onEnterPressed: {
                    const q = askInput.text.trim();
                    if (q !== "")
                        root.screenshot.finishLuma("ask", q);
                    else
                        root.screenshot.finishLuma("explain", "");
                }
                Keys.onEscapePressed: root.closeAskInput()
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "↵ ask · esc back"
                font.family: Theme.fontFamilyAlt
                font.pixelSize: Theme.fs(10)
                color: Qt.alpha(Theme.fg, 0.45)
            }
        }
    }

    // Hint card at the bottom centre, on the screen the selection is on
    Rectangle {
        id: hintCard
        visible: root.current
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.edgeInset * 3
        width: Math.min(root.width - 24, hint.implicitWidth + Theme.edgeInset * 3 + 2 * border.width)
        height: hint.implicitHeight + Theme.edgeInset * 2 + 2 * border.width
        radius: Theme.cardRadius
        color: Qt.alpha(Theme.notchBg, 0.92)
        border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
        border.color: Theme.outlined ? Theme.outlineColor : Qt.alpha(Theme.fg, 0.14)

        Text {
            id: hint
            anchors.centerIn: parent
            width: Math.min(implicitWidth, root.width - 48)
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(12)
            text: {
                const multi = Quickshell.screens.length > 1 ? " · M monitor" : "";
                if (root.gridActive)
                    return "1–4 quadrant · ⌫ back · ↵/G done · esc exit grid";
                if (root.screenshot.hasSelection)
                    return Math.round(root.screenshot.selW) + " × " + Math.round(root.screenshot.selH)
                        + "   hjkl move · Alt+hjkl resize · G grid · 1–3/A Luma" + multi;
                if (root.screenshot.mode === "window")
                    return "Tab / hjkl cycle windows · R region · S screen" + multi + " · esc cancel";
                if (root.screenshot.mode === "screen")
                    return "↵ save · 1–3/A Luma · R region · W window" + multi + " · esc cancel";
                return "drag or G grid · hjkl box · W window · S screen" + multi + " · esc cancel";
            }
        }
    }
}
