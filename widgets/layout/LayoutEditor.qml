import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../notch"

// Edit mode for the corner widgets: `qs ipc call layout toggle`. The screen
// dims, each showing widget gets an outline to drag, and a picker grows out of
// the bar's centre pill with a button per widget to switch it on or off. While you
// drag, only the outline moves and a second one shows where it will land; on
// release the widget goes to the nearest corner at that offset, and the choice is
// written to layout.json. The outline moves freely and settles on guides: lined up
// with a neighbour, or exactly one gap from it. A drop closer than that to another
// shown widget is refused: the preview turns red and the widget goes back. A dot
// grid marks the cell edges a widget can land on away from the guides. Scrolling
// over a widget that can be scaled resizes it a step at a time; a step that would
// leave the screen or cover another widget is refused. "Frame" in the picker adds
// an image frame at the free spot nearest the centre. The outline of a widget with
// more than one shape (a frame, the media player, the clock) has a button to
// change it, under the same rule as scrolling, and a frame's also has one to
// remove it. A sticker frame is outside those rules: it lies under the other
// widgets, may cover and be covered, and lands exactly where it is dropped.
// Nothing is written until a drop, a scroll or a button press. Escape or the same
// IPC call leaves.
PanelWindow {
    id: root

    property bool editing: false

    screen: PillState.originScreen
    anchors {
        left: true
        right: true
        top: true
        bottom: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-layout"
    // Escape is the way out from the keyboard, so it works without a click first
    WlrLayershell.keyboardFocus: root.editing ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // after leaving, the window stays up until the picker is back in the pill, and lets
    // clicks through meanwhile
    visible: false
    mask: Region { item: root.editing ? scene : null }

    // how far the picker has grown out of the pill: 0 is the pill, 1 open
    property real grow: 0
    // where the card grows from: the pill, or the card of the panel that gave way to it
    property real startW: 0
    property real startH: 0

    // the picker holds the pill like the other panels do, so opening one closes the other
    onEditingChanged: {
        morph.stop()
        if (editing) {
            PillState.claim("layout")
            const from = PillState.takeOver("layout")
            startW = from.w
            startH = from.h
            visible = true
            scene.forceActiveFocus()
        } else {
            if (PillState.owner === "layout")
                PillState.returning = true
            startW = PillState.pillWidth
            startH = PillState.pillHeight
        }
        morph.to = editing ? 1 : 0
        morph.start()
    }

    // another panel took the pill: hand it this card, if it grows from the same place, and leave
    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner === "layout" || !root.editing)
                return
            if (PillState.handsOver("layout")) {
                PillState.takeoverW = picker.width
                PillState.takeoverH = picker.height
                morph.stop()
                root.visible = false
                root.grow = 0
            }
            root.editing = false
        }
    }

    // the side islands give way to the card's width
    Binding {
        target: PillState
        property: "cardWidth"
        value: picker.width
        when: PillState.owner === "layout"
    }

    NumberAnimation {
        id: morph
        target: root
        property: "grow"
        duration: PillState.morphMs
        easing.type: PillState.openEase
        easing.period: PillState.easePeriod
        onFinished: {
            if (!root.editing) {
                root.visible = false
                if (PillState.owner === "layout")
                    PillState.owner = ""
            }
        }
    }

    IpcHandler {
        target: "layout"
        function toggle(): void { root.editing = !root.editing }
    }

    // where a w x h box sits for an anchor and cell offset, as the compositor
    // places it. The outlines and the overlap check both use it, so they agree.
    function boxAt(anchorName, cx, cy, w, h) {
        const inset = Theme.edgeInset
        const cell = WidgetLayout.cell
        const left = anchorName.endsWith("left")
        const top = anchorName.startsWith("top")
        const center = anchorName === "bottom-center"
        return {
            x: left ? inset + cx * cell : center ? (root.width - w) / 2 : root.width - w - inset - cx * cell,
            y: top ? inset + cy * cell : root.height - h - inset - cy * cell
        }
    }

    // whether a box at (x, y) would come closer than the gap to a shown widget other
    // than `id`. A drop or a resize that would is refused.
    function overlapsOther(id, x, y, w, h) {
        // half a pixel of grace, so a box exactly one gap away is not lost to rounding
        const gap = WidgetLayout.gap - 0.5
        for (const other of WidgetLayout.ids) {
            const win = WidgetLayout.windows[other]
            if (other === id || !win || !WidgetLayout.shown(other) || WidgetLayout.isSticker(other))
                continue
            const b = boxAt(WidgetLayout.anchor(other), WidgetLayout.cells(other, "x"),
                WidgetLayout.cells(other, "y"), win.implicitWidth, win.implicitHeight)
            if (x < b.x + win.implicitWidth + gap && b.x < x + w + gap
                    && y < b.y + win.implicitHeight + gap && b.y < y + h + gap)
                return true
        }
        return false
    }

    // whether a widget may become w x h, in `shape`, where it sits: on the screen, and
    // not covering another widget. One that already covers another is not held back,
    // unless it did so as a sticker. A sticker only has to stay on the screen.
    function canResize(id, w, h, shape) {
        const win = WidgetLayout.windows[id]
        const anchorName = WidgetLayout.anchor(id)
        const cx = WidgetLayout.cells(id, "x")
        const cy = WidgetLayout.cells(id, "y")
        const now = boxAt(anchorName, cx, cy, win.implicitWidth, win.implicitHeight)
        const next = boxAt(anchorName, cx, cy, w, h)
        if (next.x < 0 || next.y < 0 || next.x + w > root.width || next.y + h > root.height)
            return false
        if (shape === "sticker" || !overlapsOther(id, next.x, next.y, w, h))
            return true
        return !WidgetLayout.isSticker(id)
            && overlapsOther(id, now.x, now.y, win.implicitWidth, win.implicitHeight)
    }

    // one step bigger (1) or smaller (-1). The new size is estimated from the
    // current one, as the widget only has it once it has drawn itself again.
    function rescale(id, step) {
        const win = WidgetLayout.windows[id]
        const from = WidgetLayout.scaleOf(id)
        const to = WidgetLayout.clampScale(id, from + step * WidgetLayout.scaleStep)
        if (to === from)
            return
        if (to > from && !canResize(id, win.implicitWidth * to / from,
                win.implicitHeight * to / from, WidgetLayout.shapeOf(id)))
            return
        WidgetLayout.resize(id, to)
    }

    // a widget's next shape, passing over one that does not fit
    function reshape(id) {
        const win = WidgetLayout.windows[id]
        const names = WidgetLayout.shapeNames(id)
        const at = names.indexOf(WidgetLayout.shapeOf(id))
        const zoom = WidgetLayout.scaleOf(id)
        for (let i = 1; i < names.length; i++) {
            const name = names[(at + i) % names.length]
            // the clock and the frames say how big each of their shapes is
            const size = win.sizeFor ? win.sizeFor(name)
                : WidgetLayout.shapes[name].map(v => Math.round(v * zoom))
            if (canResize(id, size[0], size[1], name)) {
                WidgetLayout.save(id, { shape: name })
                return
            }
        }
    }

    // the free place for a w x h box nearest the middle of the screen, as an anchor
    // and whole cells in from it, or null when there is none
    function freeSpot(id, w, h) {
        const cell = WidgetLayout.cell
        const inset = Theme.edgeInset
        const maxX = Math.floor((root.width - w - 2 * inset) / cell)
        const maxY = Math.floor((root.height - h - 2 * inset) / cell)
        let best = null
        for (const anchorName of ["top-left", "top-right", "bottom-left", "bottom-right"]) {
            for (let cx = 0; cx <= maxX; cx++) {
                for (let cy = 0; cy <= maxY; cy++) {
                    const b = boxAt(anchorName, cx, cy, w, h)
                    const mx = b.x + w / 2
                    const my = b.y + h / 2
                    // the anchor a drag to this place would choose
                    if ((mx < root.width / 2) !== anchorName.endsWith("left")
                            || (my < root.height / 2) !== anchorName.startsWith("top"))
                        continue
                    const d = Math.hypot(mx - root.width / 2, my - root.height / 2)
                    if ((best === null || d < best.d) && !overlapsOther(id, b.x, b.y, w, h))
                        best = { anchor: anchorName, x: cx, y: cy, d: d }
                }
            }
        }
        return best
    }

    function addFrame() {
        const id = WidgetLayout.nextFrameId()
        const size = WidgetLayout.shapes.square
        const spot = freeSpot(id, size[0], size[1])
        if (spot !== null)
            WidgetLayout.save(id, { anchor: spot.anchor, x: spot.x, y: spot.y })
    }

    // the line a dragged box is lined up with on each axis, or -1 for none
    property real guideX: -1
    property real guideY: -1

    // the smallest move that lines one of `features` up with one of `lines`, or null
    function nearest(features, lines, reach) {
        let best = null
        for (const f of features)
            for (const l of lines) {
                const d = l - f
                if (Math.abs(d) <= reach && (best === null || Math.abs(d) < Math.abs(best.d)))
                    best = { d: d, line: l }
            }
        return best
    }

    // Where a dragged box settles. It lines up with the left, centre or right of another
    // shown widget or the screen's centre lines, or sits exactly one gap from a widget
    // beside, above or below it. The gap pulls from further off and wins over a line, so
    // that stacked widgets come out evenly spaced. Both axes are chosen together,
    // without coming too close to a widget: the pair that snaps on the most axes, then
    // keeps the most gaps, then moves the least.
    function align(id, x, y, w, h) {
        // a sticker is placed by eye, so nothing pulls on it
        if (WidgetLayout.isSticker(id))
            return { x: x, y: y, gx: -1, gy: -1 }
        const reach = Math.round(6 * Theme.autoScale)
        const gap = WidgetLayout.gap
        const xs = [root.width / 2]
        const ys = [root.height / 2]
        const lefts = [], rights = [], tops = [], bottoms = []
        for (const other of WidgetLayout.ids) {
            const win = WidgetLayout.windows[other]
            if (other === id || !win || !WidgetLayout.shown(other) || WidgetLayout.isSticker(other))
                continue
            const b = boxAt(WidgetLayout.anchor(other), WidgetLayout.cells(other, "x"),
                WidgetLayout.cells(other, "y"), win.implicitWidth, win.implicitHeight)
            const right = b.x + win.implicitWidth
            const bottom = b.y + win.implicitHeight
            xs.push(b.x, b.x + win.implicitWidth / 2, right)
            ys.push(b.y, b.y + win.implicitHeight / 2, bottom)
            if (y < bottom && b.y < y + h) {
                lefts.push(right + gap)
                rights.push(b.x - gap)
            }
            if (x < right && b.x < x + w) {
                tops.push(bottom + gap)
                bottoms.push(b.y - gap)
            }
        }
        // each axis may also stay where it is, the null
        const across = [nearest([x, x + w / 2, x + w], xs, reach),
            nearest([x], lefts, gap), nearest([x + w], rights, gap), null]
        const down = [nearest([y, y + h / 2, y + h], ys, reach),
            nearest([y], tops, gap), nearest([y + h], bottoms, gap), null]
        let best = null
        for (const hx of across) {
            for (const vy of down) {
                const ax = x + (hx ? hx.d : 0)
                const ay = y + (vy ? vy.d : 0)
                const snaps = (hx ? 1 : 0) + (vy ? 1 : 0)
                // the middle two of each list are the gap's
                const spaced = (hx && hx !== across[0] ? 1 : 0) + (vy && vy !== down[0] ? 1 : 0)
                const moved = Math.abs(ax - x) + Math.abs(ay - y)
                const rank = snaps * 1e8 + spaced * 1e6 - moved
                if ((best === null || rank > best.rank) && !overlapsOther(id, ax, ay, w, h))
                    best = { x: ax, y: ay, gx: hx ? hx.line : -1, gy: vy ? vy.line : -1,
                             rank: rank }
            }
        }
        return best ?? { x: x, y: y, gx: -1, gy: -1 }
    }

    Item {
        id: scene
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: root.editing = false

        // the dim and the dots stay under every outline, the stickers' too
        Rectangle {
            anchors.fill: parent
            z: -2
            color: Qt.alpha(Theme.bg, 0.55)
            opacity: root.editing ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 150 } }

            // swallows clicks, so nothing underneath is hit while editing
            MouseArea { anchors.fill: parent }
        }

        // a dot where each cell edge can fall: a box's left or top edge in the
        // left or top half of the screen, its right or bottom edge in the other
        // half. The same positions the snap uses, so the dots show where a widget
        // can land.
        Canvas {
            id: gridDots
            anchors.fill: parent
            z: -2
            visible: root.editing

            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onVisibleChanged: if (visible) requestPaint()

            onPaint: {
                const ctx = getContext("2d")
                const cell = WidgetLayout.cell
                const inset = Theme.edgeInset
                const xs = [], ys = []
                for (let x = inset; x < width / 2; x += cell) xs.push(x)
                for (let x = width - inset; x >= width / 2; x -= cell) xs.push(x)
                for (let y = inset; y < height / 2; y += cell) ys.push(y)
                for (let y = height - inset; y >= height / 2; y -= cell) ys.push(y)
                ctx.reset()
                ctx.fillStyle = String(Qt.alpha(Theme.fg, 0.3))
                for (const x of xs)
                    for (const y of ys)
                        ctx.fillRect(x - 1, y - 1, 2, 2)
            }
        }

        Repeater {
            model: WidgetLayout.ids

            Item {
                id: slot

                required property string modelData

                readonly property var win: WidgetLayout.windows[modelData] ? WidgetLayout.windows[modelData] : null
                // a widget with nothing to show (no apps yet) has no outline
                readonly property bool present: win !== null && win.visible
                readonly property real w: win ? win.implicitWidth : 0
                readonly property real h: win ? win.implicitHeight : 0

                readonly property var home: root.boxAt(WidgetLayout.anchor(modelData),
                    WidgetLayout.cells(modelData, "x"), WidgetLayout.cells(modelData, "y"), w, h)
                readonly property real homeX: home.x
                readonly property real homeY: home.y

                readonly property bool sticker: WidgetLayout.isSticker(modelData)
                // stacked as on the wallpaper, so where they overlap the widget is grabbed
                z: sticker ? -1 : 0

                // how far the outline is dragged from home
                property real dx: 0
                property real dy: 0

                readonly property bool dragging: pointer.pressed
                readonly property var landing: dragging ? snap(frame.x, frame.y) : null
                readonly property bool blocked: landing !== null && !sticker
                    && root.overlapsOther(modelData, landing.px, landing.py, w, h)

                // nearest corner for a top-left position, then whole cells in
                // from it, never past the opposite edge. Where the nearest cell
                // would cover a widget, the nearest free cell around it is used. A
                // sticker lands on the pixel it was dropped on
                function snap(px, py) {
                    const cell = WidgetLayout.cell
                    const inset = Theme.edgeInset
                    const left = px + w / 2 < root.width / 2
                    const top = py + h / 2 < root.height / 2
                    const room = v => Math.max(0, sticker ? v / cell : Math.floor(v / cell))
                    const maxX = room(root.width - w - 2 * inset)
                    const maxY = room(root.height - h - 2 * inset)
                    const gx = left ? px - inset : root.width - px - w - inset
                    const gy = top ? py - inset : root.height - py - h - inset
                    const anchorName = (top ? "top" : "bottom") + "-" + (left ? "left" : "right")
                    const clampX = v => Math.min(maxX, Math.max(0, v))
                    const clampY = v => Math.min(maxY, Math.max(0, v))
                    // the four whole cells around the drop point, nearest first
                    // an axis lined up with a guide keeps its exact spot; the others round to cells
                    // a sticker's whole pixels also make a click that moved nothing compare equal
                    const xs = sticker ? [Math.round(gx) / cell]
                        : root.guideX >= 0 ? [gx / cell] : [Math.floor(gx / cell), Math.ceil(gx / cell)]
                    const ys = sticker ? [Math.round(gy) / cell]
                        : root.guideY >= 0 ? [gy / cell] : [Math.floor(gy / cell), Math.ceil(gy / cell)]
                    const cands = []
                    for (const cx of xs.map(clampX))
                        for (const cy of ys.map(clampY))
                            cands.push({ x: cx, y: cy, d: Math.abs(cx * cell - gx) + Math.abs(cy * cell - gy) })
                    cands.sort((a, b) => a.d - b.d)
                    const fits = c => {
                        if (sticker)
                            return true
                        const b = root.boxAt(anchorName, c.x, c.y, w, h)
                        return !root.overlapsOther(modelData, b.x, b.y, w, h)
                    }
                    const c = cands.find(fits) ?? { x: clampX(Math.round(gx / cell)), y: clampY(Math.round(gy / cell)) }
                    const b = root.boxAt(anchorName, c.x, c.y, w, h)
                    return { anchor: anchorName, x: c.x, y: c.y, px: b.x, py: b.y }
                }

                Rectangle {
                    visible: root.editing && slot.present && slot.dragging
                    x: slot.landing ? slot.landing.px : 0
                    y: slot.landing ? slot.landing.py : 0
                    width: slot.w
                    height: slot.h
                    radius: Theme.cardRadius
                    color: "transparent"
                    border.width: Theme.bw(1)
                    border.color: slot.blocked ? Theme.alert : Qt.alpha(Theme.fg, 0.35)
                }

                Rectangle {
                    id: frame

                    visible: root.editing && slot.present
                    x: slot.homeX + slot.dx
                    y: slot.homeY + slot.dy
                    width: slot.w
                    height: slot.h
                    radius: Theme.cardRadius
                    color: Qt.alpha(Theme.accent, slot.dragging ? 0.14 : 0.05)
                    border.width: Theme.bw(1)
                    border.color: Theme.accent

                    MouseArea {
                        id: pointer

                        property real startX
                        property real startY
                        // scroll not yet worth a step: touchpads send it in small parts
                        property real scrolled: 0

                        anchors.fill: parent
                        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor

                        onWheel: e => {
                            if (pressed || !WidgetLayout.canScale(slot.modelData))
                                return
                            scrolled += e.angleDelta.y
                            // 120 is one notch of a wheel
                            const steps = Math.trunc(scrolled / 120)
                            if (steps === 0)
                                return
                            scrolled -= steps * 120
                            root.rescale(slot.modelData, Math.sign(steps))
                        }

                        onPressed: m => {
                            const p = mapToItem(scene, m.x, m.y)
                            startX = p.x
                            startY = p.y
                        }
                        onPositionChanged: m => {
                            if (!pressed)
                                return
                            const p = mapToItem(scene, m.x, m.y)
                            const nx = Math.max(-slot.homeX, Math.min(root.width - slot.w - slot.homeX, p.x - startX))
                            const ny = Math.max(-slot.homeY, Math.min(root.height - slot.h - slot.homeY, p.y - startY))
                            // settled on a guide: lined up, or one gap from a neighbour
                            const a = root.align(slot.modelData, slot.homeX + nx, slot.homeY + ny, slot.w, slot.h)
                            slot.dx = a.x - slot.homeX
                            slot.dy = a.y - slot.homeY
                            root.guideX = a.gx
                            root.guideY = a.gy
                        }
                        onReleased: {
                            const t = slot.snap(frame.x, frame.y)
                            const moved = slot.dx !== 0 || slot.dy !== 0
                            root.guideX = -1
                            root.guideY = -1
                            slot.dx = 0
                            slot.dy = 0
                            const id = slot.modelData
                            // a drop onto another widget is refused, so it goes back home
                            if (!slot.sticker && root.overlapsOther(id, t.px, t.py, slot.w, slot.h))
                                return
                            // a click that moved nothing writes nothing (snap only returns corners,
                            // so it would otherwise pull a bottom-center widget into one)
                            if (moved && (t.anchor !== WidgetLayout.anchor(id)
                                    || t.x !== WidgetLayout.cells(id, "x")
                                    || t.y !== WidgetLayout.cells(id, "y")))
                                WidgetLayout.place(id, t.anchor, t.x, t.y)
                        }
                        onCanceled: {
                            root.guideX = -1
                            root.guideY = -1
                            slot.dx = 0
                            slot.dy = 0
                        }
                    }

                    // a widget's own buttons, above the drag area so a press on
                    // them does not start a drag
                    Rectangle {
                        visible: WidgetLayout.shapeNames(slot.modelData).length > 0 && !slot.dragging
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.margins: 8
                        width: tools.implicitWidth + 8
                        height: tools.implicitHeight + 8
                        radius: Theme.full(height)
                        color: Qt.alpha(Theme.bg, 0.92)

                        Row {
                            id: tools
                            anchors.centerIn: parent
                            spacing: 4

                            WidgetGlyph {
                                glyph: "󰨤"
                                label: "change shape"
                                onToggled: root.reshape(slot.modelData)
                            }
                            WidgetGlyph {
                                visible: WidgetLayout.isFrame(slot.modelData)
                                glyph: "󰅖"
                                label: "remove frame"
                                onToggled: WidgetLayout.remove(slot.modelData)
                            }
                        }
                    }
                }
            }
        }

        // the guide lines a drag has lined up with, over the outlines
        Rectangle {
            visible: root.editing && root.guideX >= 0
            x: root.guideX
            y: 0
            width: 1
            height: root.height
            color: Theme.accent
        }
        Rectangle {
            visible: root.editing && root.guideY >= 0
            x: 0
            y: root.guideY
            width: root.width
            height: 1
            color: Theme.accent
        }

        // the picker, a notch (or a pill) like the shell's other panels. It hangs from the
        // top, clear of the widgets that start at the bottom centre.
        Item {
            id: picker

            readonly property real openW: row.implicitWidth + 2 * 18
            // in the bar style the filled strip's height is added, so the buttons sit below it
            // in the filled bar the strip takes the card's bar side, so the row keeps clear of it
            readonly property real stripPad: UserSettings.filledBar ? Theme.effectiveBarHeight + 6 : 12
            readonly property real topPad: UserSettings.atBottom ? 12 : stripPad
            readonly property real openH: topPad + row.implicitHeight + (UserSettings.atBottom ? stripPad : 12)
            // grow overshoots past 1 and dips below 0; the picker never draws below the pill
            readonly property real t: Math.max(0, root.grow)

            width: root.startW + (openW - root.startW) * t
            height: root.startH + (openH - root.startH) * t
            x: (root.width - width) / 2
            y: PillState.cardY(height, root.height)

            Notch {
                glow: true
                highlight: true
                shadow: true
                x: -bodyX
                bodyWidth: picker.width
                bodyHeight: picker.height
            }

            Item {
                anchors.fill: parent
                clip: true

                // keeps a click or a scroll between the buttons off the outlines underneath
                MouseArea {
                    anchors.fill: parent
                    onWheel: e => e.accepted = true
                }

                Row {
                    id: row
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: picker.topPad
                    spacing: 4
                    opacity: Math.min(1, picker.t)

                    Repeater {
                        model: Object.keys(WidgetLayout.defaults)

                        WidgetGlyph {
                            required property string modelData

                            glyph: WidgetLayout.glyphs[modelData] ?? ""
                            label: modelData
                            caption: modelData.charAt(0).toUpperCase() + modelData.slice(1)
                            checked: WidgetLayout.shown(modelData)
                            onToggled: WidgetLayout.toggle(modelData)
                        }
                    }

                    // sets adding apart from switching on and off
                    Item {
                        width: 17
                        height: 40

                        Rectangle {
                            anchors.centerIn: parent
                            width: 1
                            height: 24
                            color: Qt.alpha(Theme.fg, 0.15)
                        }
                    }

                    WidgetGlyph {
                        glyph: "󰐕"
                        label: "add frame"
                        caption: "Frame"
                        onToggled: root.addFrame()
                    }
                }
            }
        }
    }
}
