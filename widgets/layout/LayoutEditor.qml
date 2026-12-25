import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../common"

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

    screen: PillState.primaryScreen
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

    // how far the picker has opened: 0 = closed, 1 = open
    property real grow: 0
    readonly property bool verticalDock: UserSettings.layoutPos === "left" || UserSettings.layoutPos === "right"

    // Keyboard editing state: "canvas" (moving/sizing widgets) or "dock" (toggling widgets).
    property string focusArea: "canvas"
    property string selectedId: ""
    property int dockIndex: 0
    readonly property var dockKeys: Object.keys(WidgetLayout.defaults).concat(["__add_frame__"])
    readonly property var shownIds: WidgetLayout.ids.filter(id => {
        const w = WidgetLayout.windows[id]
        return w !== null && w !== undefined && w.visible
    })

    function ensureSelection() {
        if (shownIds.length === 0) {
            selectedId = ""
            focusArea = "dock"
            return
        }
        if (!shownIds.includes(selectedId))
            selectedId = shownIds[0]
    }

    // Undo buffer for removed ImageFrames (5s window before orphaned copied images are cleaned up).
    property var removedFrame: null
    readonly property string frameCachePrefix: Quickshell.env("HOME") + "/.local/state/lumin/frames/"

    Timer {
        id: frameUndoTimer
        interval: 5000
        onTriggered: root.commitRemovedFrame()
    }

    function commitRemovedFrame() {
        if (!removedFrame)
            return
        const img = removedFrame.entry && typeof removedFrame.entry.image === "string"
            ? removedFrame.entry.image : ""
        removedFrame = null
        frameUndoTimer.stop()
        if (img.startsWith(frameCachePrefix)) {
            const stillUsed = Object.keys(WidgetLayout.entries)
                .some(k => WidgetLayout.entries[k] && WidgetLayout.entries[k].image === img)
            if (!stillUsed)
                Quickshell.execDetached(["rm", "-f", img])
        }
    }

    function removeFrameWithUndo(id) {
        if (!WidgetLayout.isFrame(id))
            return
        commitRemovedFrame()
        const snap = WidgetLayout.entries[id] ? Object.assign({}, WidgetLayout.entries[id]) : null
        WidgetLayout.remove(id)
        if (snap) {
            removedFrame = { id: id, entry: snap }
            frameUndoTimer.restart()
        }
    }

    function undoRemovedFrame(): bool {
        if (!removedFrame)
            return false
        const snap = removedFrame
        removedFrame = null
        frameUndoTimer.stop()
        WidgetLayout.restoreFrame(snap.id, snap.entry)
        selectedId = snap.id
        focusArea = "canvas"
        Sounds.play("toggle")
        return true
    }

    function ensureDockVisible() {
        if (root.verticalDock) {
            const itemH = 62
            const top = dockIndex * itemH
            if (top < dockFlick.contentY)
                dockFlick.contentY = top
            else if (top + itemH > dockFlick.contentY + dockFlick.height)
                dockFlick.contentY = Math.max(0, top + itemH - dockFlick.height)
        } else {
            const itemW = 56
            const left = dockIndex * itemW
            if (left < dockFlick.contentX)
                dockFlick.contentX = left
            else if (left + itemW > dockFlick.contentX + dockFlick.width)
                dockFlick.contentX = Math.max(0, left + itemW - dockFlick.width)
        }
    }

    onDockIndexChanged: ensureDockVisible()

    onEditingChanged: {
        morph.stop()
        if (editing) {
            PillState.claim("layout")
            visible = true
            ensureSelection()
            if (shownIds.length > 0)
                focusArea = "canvas"
            scene.forceActiveFocus()
        } else {
            commitRemovedFrame()
            guideClear.stop()
            guideX = -1
            guideY = -1
        }
        morph.to = editing ? 1 : 0
        morph.start()
    }

    // Mutual exclusion: another overlay took focus, so leave edit mode cleanly.
    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "layout" && root.editing)
                root.editing = false
        }
        function onLockingChanged() {
            if (PillState.locking && root.editing)
                root.editing = false
        }
    }

    NumberAnimation {
        id: morph
        target: root
        property: "grow"
        duration: to > 0.5 ? PillState.morphMs : PillState.closeMs
        easing.type: to > 0.5 ? (picker.flush ? PillState.openEase : Easing.OutCubic) : PillState.closeEase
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
        function toggle(): void {
            if (FocusMode.active) {
                root.editing = false
                return
            }
            root.editing = !root.editing
        }
    }

    // Effective layout footprint of a widget window: edge-docked widgets expose their
    // slim dock dimensions separately from their wider callout-capable PanelWindow.
    function widgetW(id, win) {
        if (!win)
            return 0
        if (WidgetLayout.isEdge(id) && typeof win.dockWidth === "number" && win.dockWidth > 0)
            return win.dockWidth
        return win.implicitWidth
    }
    function widgetH(id, win) {
        if (!win)
            return 0
        if (WidgetLayout.isEdge(id) && typeof win.dockHeight === "number" && win.dockHeight > 0)
            return win.dockHeight
        return win.implicitHeight
    }

    // Current screen-space top-left of any widget (corner-anchored or edge-docked).
    function boxOf(id, win) {
        const w = widgetW(id, win)
        const h = widgetH(id, win)
        if (WidgetLayout.isEdge(id)) {
            return {
                x: WidgetLayout.edgeX(id, root.width, w),
                y: WidgetLayout.edgeY(id, root.height, h)
            }
        }
        return boxAt(WidgetLayout.anchor(id), WidgetLayout.cells(id, "x"), WidgetLayout.cells(id, "y"), w, h)
    }

    // Snaps an edge widget's dragged top-left (px, py) to the Left or Right edge and clamps vertically,
    // with a gentle center snap along the vertical axis.
    function edgeSnap(id, px, py, w, h) {
        const targetEdge = (px + w / 2) < root.width / 2 ? "left" : "right"
        const flush = UserSettings.barStyle === "notch"
        const gap = flush ? 0 : WidgetLayout.edgeFloatGap
        const tx = targetEdge === "left" ? gap : Math.round(root.width - w - gap)
        const minY = WidgetLayout.edgeClearTop
        const maxY = Math.max(minY, root.height - WidgetLayout.edgeClearBottom - h)
        let ty = Math.min(maxY, Math.max(minY, py))
        let gy = -1
        const centerY = Math.round((root.height - h) / 2)
        if (Math.abs((ty + h / 2) - root.height / 2) <= Math.round(10 * Theme.autoScale)
                && centerY >= minY && centerY <= maxY) {
            ty = centerY
            gy = root.height / 2
        }
        const pos = maxY > minY ? (ty - minY) / (maxY - minY) : 0.5
        return { edge: targetEdge, pos: Math.max(0, Math.min(1, pos)), px: tx, py: Math.round(ty), gy: gy }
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
            y: top ? WidgetLayout.topInset + cy * cell : root.height - h - WidgetLayout.bottomInset - cy * cell
        }
    }

    // whether a box at (x, y) would come closer than the gap to a shown widget other
    // than `id`. A drop or a resize that would is refused.
    function overlapsOther(id, x, y, w, h) {
        // half a pixel of grace, so a box exactly one gap away is not lost to rounding
        const gap = WidgetLayout.gap - 0.5
        const movingEdge = WidgetLayout.isEdge(id)
        for (const other of WidgetLayout.ids) {
            const win = WidgetLayout.windows[other]
            if (other === id || !win || !WidgetLayout.shown(other) || WidgetLayout.isSticker(other))
                continue
            const otherEdge = WidgetLayout.isEdge(other)
            // Edge widgets only collide with other edge widgets; desktop cards only collide
            // with edge widgets when edge widgets share the desktop layer.
            if (movingEdge && !otherEdge)
                continue
            if (!movingEdge && otherEdge && UserSettings.edgeWidgetLayer !== "desktop")
                continue
            const ow = widgetW(other, win)
            const oh = widgetH(other, win)
            const b = boxOf(other, win)
            if (x < b.x + ow + gap && b.x < x + w + gap
                    && y < b.y + oh + gap && b.y < y + h + gap)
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
    function rescale(id, step): bool {
        const win = WidgetLayout.windows[id]
        const from = WidgetLayout.scaleOf(id)
        const to = WidgetLayout.clampScale(id, from + step * WidgetLayout.scaleStep)
        if (to === from)
            return false
        if (to > from && !canResize(id, win.implicitWidth * to / from,
                win.implicitHeight * to / from, WidgetLayout.shapeOf(id)))
            return false
        WidgetLayout.resize(id, to)
        return true
    }

    // a widget's next shape, passing over one that does not fit
    function reshape(id): bool {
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
                return true
            }
        }
        return false
    }

    // the free place for a w x h box nearest the middle of the screen, as an anchor
    // and whole cells in from it, or null when there is none
    function freeSpot(id, w, h) {
        const cell = WidgetLayout.cell
        const inset = Theme.edgeInset
        const maxX = Math.floor((root.width - w - 2 * inset) / cell)
        const maxY = Math.floor((root.height - h - WidgetLayout.topInset - WidgetLayout.bottomInset) / cell)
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

    // Creates a new frame at the nearest free spot, pre-filling `imgPath` if provided.
    function addFrameWithImage(imgPath) {
        const id = WidgetLayout.nextFrameId()
        const size = WidgetLayout.shapes.square
        const spot = freeSpot(id, size[0], size[1])
        if (spot === null)
            return
        const patch = { anchor: spot.anchor, x: spot.x, y: spot.y }
        if (imgPath && imgPath !== "")
            patch.image = imgPath
        WidgetLayout.save(id, patch)
        Sounds.play("done")
        selectedId = id
        focusArea = "canvas"
    }

    function addFrame() {
        addFrameFromPrimary("")
    }

    // Reads the Wayland primary selection and checks whether it points to a valid local
    // image/MP4 path (or raw image/* bytes). If `targetId` is empty, creates a new frame
    // pre-filled with that image (or empty if none); otherwise updates `targetId` in place.
    property string _primaryTarget: ""
    function addFrameFromPrimary(targetId) {
        if (primaryProc.running)
            return
        _primaryTarget = targetId
        primaryProc.running = true
    }

    // Reads primary selection first, then falls back to the regular clipboard (text/uri-list,
    // plain path, or raw image/* bytes). Strips CR from text/uri-list and percent-decodes URIs.
    Process {
        id: primaryProc
        command: ["sh", "-c",
            "try_path() { "
            + "  raw=\"$1\"; [ -z \"$raw\" ] && return 1; "
            + "  p=$(printf '%s' \"$raw\" | sed -e \"s/^[[:space:]'\\\"]*//\" -e \"s/[[:space:]'\\\"]*$//\" -e 's|^file://||' -e \"s|^~/|$HOME/|\"); "
            + "  p=$(python3 -c 'import sys,urllib.parse; print(urllib.parse.unquote(sys.argv[1]))' \"$p\" 2>/dev/null || printf '%s' \"$p\"); "
            + "  case \"$p\" in "
            + "    *.png|*.PNG|*.jpg|*.JPG|*.jpeg|*.JPEG|*.webp|*.WEBP|*.gif|*.GIF|*.bmp|*.BMP|*.mp4|*.MP4) "
            + "      [ -f \"$p\" ] && printf '%s' \"$p\" && return 0 ;; "
            + "  esac; "
            + "  return 1; "
            + "}; "
            + "for flag in --primary \"\"; do "
            + "  for extra in \"--type text/uri-list\" \"\"; do "
            + "    raw=$(wl-paste $flag $extra --no-newline 2>/dev/null | head -n 1 | tr -d '\\r' || true); "
            + "    try_path \"$raw\" && exit 0; "
            + "  done; "
            + "  types=$(wl-paste $flag --list-types 2>/dev/null || true); "
            + "  for mime in image/png image/webp image/jpeg image/gif; do "
            + "    if printf '%s\\n' \"$types\" | grep -qx \"$mime\"; then "
            + "      ext=${mime#image/}; [ \"$ext\" = jpeg ] && ext=jpg; "
            + "      dir=\"$HOME/.local/state/lumin/frames\"; mkdir -p \"$dir\"; "
            + "      out=\"$dir/frame-$(date +%s%N).$ext\"; "
            + "      wl-paste $flag --type \"$mime\" > \"$out\" 2>/dev/null && [ -s \"$out\" ] && printf '%s' \"$out\" && exit 0; "
            + "      rm -f \"$out\"; "
            + "    fi; "
            + "  done; "
            + "done"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                const img = text.trim()
                if (root._primaryTarget === "") {
                    root.addFrameWithImage(img)
                } else if (img !== "") {
                    WidgetLayout.save(root._primaryTarget, { image: img })
                    Sounds.play("done")
                }
            }
        }
    }

    // Clears keyboard-triggered alignment rulers shortly after the last nudge.
    Timer {
        id: guideClear
        interval: 900
        onTriggered: {
            root.guideX = -1
            root.guideY = -1
        }
    }

    // Converts a screen pixel top-left (px, py) to nearest corner + cell offset and saves it.
    // Preserves fractional cells along axes locked to a guide line (matching mouse drag snap).
    function placeAtPixel(id, px, py, w, h, snapX, snapY) {
        const cell = WidgetLayout.cell
        const inset = Theme.edgeInset
        const sticker = WidgetLayout.isSticker(id)
        const left = px + w / 2 < root.width / 2
        const top = py + h / 2 < root.height / 2
        const insetY = top ? WidgetLayout.topInset : WidgetLayout.bottomInset
        const vertSpan = root.height - h - WidgetLayout.topInset - WidgetLayout.bottomInset
        const maxX = Math.max(0, (sticker || snapX) ? (root.width - w - 2 * inset) / cell : Math.floor((root.width - w - 2 * inset) / cell))
        const maxY = Math.max(0, (sticker || snapY) ? vertSpan / cell : Math.floor(vertSpan / cell))
        const gx = left ? px - inset : root.width - px - w - inset
        const gy = top ? py - insetY : root.height - py - h - insetY
        const cx = Math.min(maxX, Math.max(0, (sticker || snapX) ? gx / cell : Math.round(gx / cell)))
        const cy = Math.min(maxY, Math.max(0, (sticker || snapY) ? gy / cell : Math.round(gy / cell)))
        const anchorName = (top ? "top" : "bottom") + "-" + (left ? "left" : "right")
        WidgetLayout.place(id, anchorName, cx, cy)
    }

    // Flashes alignment rulers for any guide line matching the widget's landed box.
    function flashGuides(gx, gy) {
        root.guideX = gx
        root.guideY = gy
        if (gx >= 0 || gy >= 0)
            guideClear.restart()
        else
            guideClear.stop()
    }

    // Moves the selected widget by (dxCells, dyCells). Snaps to alignment guides along the move
    // direction (flashing the rulers), and hops cleanly past blocking neighbours.
    function nudge(id, dxCells, dyCells) {
        const win = WidgetLayout.windows[id]
        if (!win)
            return
        if (WidgetLayout.isEdge(id)) {
            const w = widgetW(id, win)
            const h = widgetH(id, win)
            const curEdge = WidgetLayout.edgeOf(id)
            if (dxCells !== 0) {
                const targetEdge = dxCells < 0 ? "left" : "right"
                if (targetEdge !== curEdge) {
                    const pos = WidgetLayout.edgePosOf(id)
                    const flush = UserSettings.barStyle === "notch"
                    const gap = flush ? 0 : WidgetLayout.edgeFloatGap
                    const tx = targetEdge === "left" ? gap : Math.round(root.width - w - gap)
                    const ty = WidgetLayout.edgeY(id, root.height, h)
                    if (!overlapsOther(id, tx, ty, w, h)) {
                        WidgetLayout.placeEdge(id, targetEdge, pos)
                        Sounds.play("slide")
                    }
                }
                return
            }
            if (dyCells !== 0) {
                const minY = WidgetLayout.edgeClearTop
                const maxY = Math.max(minY, root.height - WidgetLayout.edgeClearBottom - h)
                const curY = WidgetLayout.edgeY(id, root.height, h)
                let ty = Math.min(maxY, Math.max(minY, curY + dyCells * WidgetLayout.cell))
                let gy = -1
                const centerY = Math.round((root.height - h) / 2)
                if (Math.abs((ty + h / 2) - root.height / 2) <= Math.round(10 * Theme.autoScale)
                        && centerY >= minY && centerY <= maxY) {
                    ty = centerY
                    gy = root.height / 2
                }
                if (Math.abs(ty - curY) < 0.5)
                    return
                const tx = WidgetLayout.edgeX(id, root.width, w)
                if (!overlapsOther(id, tx, ty, w, h)) {
                    const pos = maxY > minY ? (ty - minY) / (maxY - minY) : 0.5
                    WidgetLayout.placeEdge(id, curEdge, pos)
                    flashGuides(-1, gy)
                    Sounds.play("slide")
                }
            }
            return
        }
        const w = win.implicitWidth
        const h = win.implicitHeight
        const cell = WidgetLayout.cell
        const inset = Theme.edgeInset
        const sticker = WidgetLayout.isSticker(id)
        const cur = boxAt(WidgetLayout.anchor(id), WidgetLayout.cells(id, "x"), WidgetLayout.cells(id, "y"), w, h)
        const minX = inset, maxX = Math.max(inset, root.width - w - inset)
        const minY = inset, maxY = Math.max(inset, root.height - h - inset)

        const stepX = Math.sign(dxCells)
        const stepY = Math.sign(dyCells)
        const startMult = Math.max(Math.abs(dxCells), Math.abs(dyCells))
        const maxSteps = Math.ceil(Math.max(root.width, root.height) / cell)

        for (let k = startMult; k <= maxSteps; k++) {
            const tx = Math.min(maxX, Math.max(minX, cur.x + stepX * k * cell))
            const ty = Math.min(maxY, Math.max(minY, cur.y + stepY * k * cell))
            if (Math.abs(tx - cur.x) < 0.5 && Math.abs(ty - cur.y) < 0.5)
                return
            if (sticker || !overlapsOther(id, tx, ty, w, h)) {
                const a = align(id, tx, ty, w, h)
                // Only pull onto a guide if it does not reverse the keypress direction or leave screen bounds.
                const useX = a.gx >= 0 && a.x >= minX && a.x <= maxX
                    && (stepX === 0 ? Math.abs(a.x - tx) <= 1.5 : (a.x - cur.x) * stepX > 0.5)
                const useY = a.gy >= 0 && a.y >= minY && a.y <= maxY
                    && (stepY === 0 ? Math.abs(a.y - ty) <= 1.5 : (a.y - cur.y) * stepY > 0.5)
                const fx = useX ? a.x : tx
                const fy = useY ? a.y : ty
                placeAtPixel(id, fx, fy, w, h, useX, useY)
                flashGuides(useX ? a.gx : -1, useY ? a.gy : -1)
                Sounds.play("slide")
                return
            }
            // Stop scanning once we've hit the screen boundary along the move axis.
            if ((stepX < 0 && tx <= minX) || (stepX > 0 && tx >= maxX)
                    || (stepY < 0 && ty <= minY) || (stepY > 0 && ty >= maxY))
                return
        }
    }

    // Snaps the selected widget to the nearest free cell at `cornerName`.
    function anchorCorner(id, cornerName) {
        const win = WidgetLayout.windows[id]
        if (!win)
            return
        if (WidgetLayout.isEdge(id)) {
            const targetEdge = cornerName.endsWith("left") ? "left" : "right"
            const targetPos = cornerName.startsWith("top") ? 0 : 1
            WidgetLayout.placeEdge(id, targetEdge, targetPos)
            flashGuides(-1, -1)
            Sounds.play("slide")
            return
        }
        const w = win.implicitWidth
        const h = win.implicitHeight
        const sticker = WidgetLayout.isSticker(id)
        const cell = WidgetLayout.cell
        const inset = Theme.edgeInset
        const maxX = Math.max(0, Math.floor((root.width - w - 2 * inset) / cell))
        const maxY = Math.max(0, Math.floor((root.height - h - 2 * inset) / cell))
        for (let dist = 0; dist <= maxX + maxY; dist++) {
            for (let cx = 0; cx <= Math.min(dist, maxX); cx++) {
                const cy = dist - cx
                if (cy > maxY)
                    continue
                const b = boxAt(cornerName, cx, cy, w, h)
                if (sticker || !overlapsOther(id, b.x, b.y, w, h)) {
                    WidgetLayout.place(id, cornerName, cx, cy)
                    const a = align(id, b.x, b.y, w, h)
                    flashGuides(a.gx >= 0 && Math.abs(a.x - b.x) <= 1.5 ? a.gx : -1,
                                a.gy >= 0 && Math.abs(a.y - b.y) <= 1.5 ? a.gy : -1)
                    Sounds.play("slide")
                    return
                }
            }
        }
    }

    // Handles all keyboard-only editing shortcuts for Canvas and Dock modes.
    function handleKey(event): bool {
        const k = event.key
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0

        if (((ctrl && k === Qt.Key_Z) || k === Qt.Key_U) && removedFrame !== null) {
            return undoRemovedFrame()
        }

        if (k === Qt.Key_D) {
            if (focusArea === "dock" && shownIds.length > 0) {
                ensureSelection()
                focusArea = "canvas"
            } else {
                focusArea = "dock"
            }
            Sounds.play("page")
            return true
        }
        if (k === Qt.Key_F) {
            addFrameFromPrimary("")
            return true
        }

        if (focusArea === "dock") {
            const n = dockKeys.length
            if (k === Qt.Key_Right || k === Qt.Key_Down || k === Qt.Key_L || k === Qt.Key_J || k === Qt.Key_Tab) {
                dockIndex = (dockIndex + 1) % n
                return true
            }
            if (k === Qt.Key_Left || k === Qt.Key_Up || k === Qt.Key_H || k === Qt.Key_K || k === Qt.Key_Backtab) {
                dockIndex = (dockIndex - 1 + n) % n
                return true
            }
            if (k === Qt.Key_C && shownIds.length > 0) {
                ensureSelection()
                focusArea = "canvas"
                return true
            }
            if (k === Qt.Key_Space || k === Qt.Key_Return || k === Qt.Key_Enter) {
                const key = dockKeys[dockIndex]
                if (key === "__add_frame__") {
                    addFrameFromPrimary("")
                } else {
                    const willShow = !WidgetLayout.shown(key)
                    Sounds.play("toggle")
                    WidgetLayout.toggle(key)
                    if (willShow)
                        selectedId = key
                }
                return true
            }
            return false
        }

        // Canvas mode
        const list = shownIds
        if (list.length === 0) {
            focusArea = "dock"
            return false
        }
        if (!list.includes(selectedId))
            selectedId = list[0]

        if (k === Qt.Key_Tab || k === Qt.Key_Backtab) {
            const i = list.indexOf(selectedId)
            const delta = (k === Qt.Key_Backtab || shift) ? -1 : 1
            selectedId = list[(i + delta + list.length) % list.length]
            Sounds.play("slide")
            return true
        }

        const step = shift ? 5 : 1
        if (k === Qt.Key_Left || k === Qt.Key_H) { nudge(selectedId, -step, 0); return true }
        if (k === Qt.Key_Right || k === Qt.Key_L) { nudge(selectedId, step, 0); return true }
        if (k === Qt.Key_Up || k === Qt.Key_K) { nudge(selectedId, 0, -step); return true }
        if (k === Qt.Key_Down || k === Qt.Key_J) { nudge(selectedId, 0, step); return true }

        if (k === Qt.Key_1) { anchorCorner(selectedId, "top-left"); return true }
        if (k === Qt.Key_2) { anchorCorner(selectedId, "top-right"); return true }
        if (k === Qt.Key_3) { anchorCorner(selectedId, "bottom-left"); return true }
        if (k === Qt.Key_4) { anchorCorner(selectedId, "bottom-right"); return true }

        if ((k === Qt.Key_Plus || k === Qt.Key_Equal) && WidgetLayout.canScale(selectedId)) {
            if (rescale(selectedId, 1))
                Sounds.play("slide")
            return true
        }
        if ((k === Qt.Key_Minus || k === Qt.Key_Underscore) && WidgetLayout.canScale(selectedId)) {
            if (rescale(selectedId, -1))
                Sounds.play("slide")
            return true
        }
        if (k === Qt.Key_S && WidgetLayout.shapeNames(selectedId).length > 0) {
            if (reshape(selectedId))
                Sounds.play("toggle")
            return true
        }
        if (k === Qt.Key_P && WidgetLayout.isFrame(selectedId)) {
            addFrameFromPrimary(selectedId)
            return true
        }
        if (k === Qt.Key_X || k === Qt.Key_Delete) {
            const id = selectedId
            const nextList = list.filter(x => x !== id)
            Sounds.play("close")
            if (WidgetLayout.isFrame(id))
                removeFrameWithUndo(id)
            else
                WidgetLayout.toggle(id)
            selectedId = nextList.length > 0 ? nextList[0] : ""
            if (selectedId === "")
                focusArea = "dock"
            return true
        }
        return false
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
            if (WidgetLayout.isEdge(other) && UserSettings.edgeWidgetLayer !== "desktop")
                continue
            const ow = widgetW(other, win)
            const oh = widgetH(other, win)
            const b = boxOf(other, win)
            const right = b.x + ow
            const bottom = b.y + oh
            xs.push(b.x, b.x + ow / 2, right)
            ys.push(b.y, b.y + oh / 2, bottom)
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
        Keys.onPressed: event => {
            if (root.handleKey(event))
                event.accepted = true
        }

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
                for (let y = WidgetLayout.topInset; y < height / 2; y += cell) ys.push(y)
                for (let y = height - WidgetLayout.bottomInset; y >= height / 2; y -= cell) ys.push(y)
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
                readonly property bool isEdge: WidgetLayout.isEdge(modelData)
                readonly property string edgeSide: isEdge ? WidgetLayout.edgeOf(modelData) : ""
                readonly property bool edgeFlush: isEdge && UserSettings.barStyle === "notch"
                readonly property bool present: win !== null && win.visible
                readonly property real w: root.widgetW(modelData, win)
                readonly property real h: root.widgetH(modelData, win)

                readonly property var home: root.boxOf(modelData, win)
                readonly property real homeX: home.x
                readonly property real homeY: home.y

                readonly property bool sticker: WidgetLayout.isSticker(modelData)
                // stacked as on the wallpaper, so where they overlap the widget is grabbed
                z: sticker ? -1 : 0

                // how far the outline is dragged from home
                property real dx: 0
                property real dy: 0

                readonly property bool dragging: pointer.pressed
                readonly property var landing: dragging
                    ? (isEdge ? root.edgeSnap(modelData, frame.x, frame.y, w, h) : snap(frame.x, frame.y))
                    : null
                readonly property bool blocked: landing !== null && !sticker
                    && root.overlapsOther(modelData, landing.px, landing.py, w, h)

                readonly property real outlineR: isEdge
                    ? (edgeFlush ? Theme.r(Math.min(24, w * 0.45)) : Theme.r(Math.min(UserSettings.cornerRadius, w / 2)))
                    : Theme.cardRadius

                // nearest corner for a top-left position, then whole cells in
                // from it, never past the opposite edge. Where the nearest cell
                // would cover a widget, the nearest free cell around it is used. A
                // sticker lands on the pixel it was dropped on
                function snap(px, py) {
                    const cell = WidgetLayout.cell
                    const inset = Theme.edgeInset
                    const left = px + w / 2 < root.width / 2
                    const top = py + h / 2 < root.height / 2
                    const insetY = top ? WidgetLayout.topInset : WidgetLayout.bottomInset
                    const room = v => Math.max(0, sticker ? v / cell : Math.floor(v / cell))
                    const maxX = room(root.width - w - 2 * inset)
                    const maxY = room(root.height - h - WidgetLayout.topInset - WidgetLayout.bottomInset)
                    const gx = left ? px - inset : root.width - px - w - inset
                    const gy = top ? py - insetY : root.height - py - h - insetY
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
                    topLeftRadius: slot.edgeFlush && slot.landing && slot.landing.edge === "left" ? 0 : slot.outlineR
                    bottomLeftRadius: topLeftRadius
                    topRightRadius: slot.edgeFlush && slot.landing && slot.landing.edge === "right" ? 0 : slot.outlineR
                    bottomRightRadius: topRightRadius
                    color: "transparent"
                    border.width: Theme.bw(1)
                    border.color: slot.blocked ? Theme.alert : Qt.alpha(Theme.fg, 0.35)
                }

                Rectangle {
                    id: frame
                    readonly property bool kbSelected: root.focusArea === "canvas" && root.selectedId === slot.modelData

                    visible: root.editing && slot.present
                    x: slot.homeX + slot.dx
                    y: slot.homeY + slot.dy
                    width: slot.w
                    height: slot.h
                    topLeftRadius: slot.edgeFlush && slot.edgeSide === "left" ? 0 : slot.outlineR
                    bottomLeftRadius: topLeftRadius
                    topRightRadius: slot.edgeFlush && slot.edgeSide === "right" ? 0 : slot.outlineR
                    bottomRightRadius: topRightRadius
                    color: Qt.alpha(Theme.accent, slot.dragging || kbSelected ? 0.14 : 0.05)
                    border.width: Theme.bw(kbSelected ? 2.5 : 1)
                    border.color: kbSelected ? Theme.accent : Qt.alpha(Theme.accent, 0.55)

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
                            root.selectedId = slot.modelData
                            root.focusArea = "canvas"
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
                            if (slot.isEdge) {
                                const es = root.edgeSnap(slot.modelData, slot.homeX + nx, slot.homeY + ny, slot.w, slot.h)
                                slot.dx = nx
                                slot.dy = es.py - slot.homeY
                                root.guideX = -1
                                root.guideY = es.gy
                                return
                            }
                            // settled on a guide: lined up, or one gap from a neighbour
                            const a = root.align(slot.modelData, slot.homeX + nx, slot.homeY + ny, slot.w, slot.h)
                            slot.dx = a.x - slot.homeX
                            slot.dy = a.y - slot.homeY
                            root.guideX = a.gx
                            root.guideY = a.gy
                        }
                        onReleased: {
                            const moved = slot.dx !== 0 || slot.dy !== 0
                            const id = slot.modelData
                            if (slot.isEdge) {
                                const es = root.edgeSnap(id, frame.x, frame.y, slot.w, slot.h)
                                root.guideX = -1
                                root.guideY = -1
                                slot.dx = 0
                                slot.dy = 0
                                if (root.overlapsOther(id, es.px, es.py, slot.w, slot.h))
                                    return
                                if (moved && (es.edge !== WidgetLayout.edgeOf(id)
                                        || Math.abs(es.pos - WidgetLayout.edgePosOf(id)) > 0.0005)) {
                                    WidgetLayout.placeEdge(id, es.edge, es.pos)
                                    Sounds.play("slide")
                                }
                                return
                            }
                            const t = slot.snap(frame.x, frame.y)
                            root.guideX = -1
                            root.guideY = -1
                            slot.dx = 0
                            slot.dy = 0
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
                                onToggled: root.removeFrameWithUndo(slot.modelData)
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

        // Minimal floating undo pill shown briefly after deleting an ImageFrame.
        Rectangle {
            id: undoPill
            visible: root.editing && root.removedFrame !== null
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: root.verticalDock ? 24 : picker.contentH + 28
            width: undoRow.implicitWidth + 24
            height: 32
            radius: Theme.full(height)
            color: Qt.alpha(Theme.notchBg, 0.94)
            border.width: Theme.bw(1)
            border.color: Theme.accent

            Row {
                id: undoRow
                anchors.centerIn: parent
                spacing: 10

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Frame removed"
                    color: Theme.fgMuted
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Undo (^z)"
                    color: Theme.accent
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                    font.weight: Font.DemiBold
                }
            }
            Accessible.role: Accessible.Button
            Accessible.name: "Undo remove frame"
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.undoRemovedFrame()
            }
        }

        // Widget toggle dock positioned dynamically by `UserSettings.layoutPos` (default: bottom drawer).
        // Switches automatically to a vertical column on left/right edges.
        PanelFrame {
            id: picker

            readonly property int padX: root.verticalDock ? 10 : 16
            readonly property int padY: root.verticalDock ? 14 : 10
            readonly property real maxH: Math.max(120, root.height - 96)
            readonly property real maxW: Math.max(120, root.width - 48)

            position: UserSettings.layoutPos
            contentW: Math.min(maxW, dockGrid.implicitWidth + 2 * padX)
            contentH: Math.min(maxH, dockGrid.implicitHeight + 2 * padY)
            progress: root.grow

            // Keeps clicks and wheel events between buttons off the widget outlines underneath.
            MouseArea {
                anchors.fill: parent
                onWheel: e => e.accepted = true
            }

            Flickable {
                id: dockFlick
                anchors.fill: parent
                anchors.leftMargin: picker.padX
                anchors.rightMargin: picker.padX
                anchors.topMargin: picker.padY
                anchors.bottomMargin: picker.padY
                contentWidth: dockGrid.implicitWidth
                contentHeight: dockGrid.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height || contentWidth > width

                Grid {
                    id: dockGrid
                    columns: root.verticalDock ? 1 : 100
                    spacing: 4

                    Repeater {
                        model: Object.keys(WidgetLayout.defaults)

                        WidgetGlyph {
                            required property string modelData
                            required property int index

                            glyph: WidgetLayout.glyphs[modelData] ?? ""
                            label: modelData
                            caption: modelData.charAt(0).toUpperCase() + modelData.slice(1)
                            checked: WidgetLayout.shown(modelData)
                            focused: root.focusArea === "dock" && root.dockIndex === index
                            onToggled: WidgetLayout.toggle(modelData)
                        }
                    }

                    // Visual divider separating widget toggles from "Add Frame".
                    Item {
                        width: root.verticalDock ? 40 : 17
                        height: root.verticalDock ? 13 : 40

                        Rectangle {
                            anchors.centerIn: parent
                            width: root.verticalDock ? 24 : 1
                            height: root.verticalDock ? 1 : 24
                            color: Qt.alpha(Theme.fg, 0.15)
                        }
                    }

                    WidgetGlyph {
                        glyph: "󰐕"
                        label: "add frame"
                        caption: "Frame"
                        focused: root.focusArea === "dock" && root.dockIndex === root.dockKeys.length - 1
                        onToggled: root.addFrame()
                    }
                }
            }
        }
    }
}
