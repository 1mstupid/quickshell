pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Where the corner widgets sit, how big they are and whether they show, kept in
// ~/.local/state/lumin/layout.json:
//   {"todo": {"anchor": "top-left", "x": 0, "y": 0, "visible": true}}
// anchor is one of top-left, top-right, bottom-left, bottom-right, or
// bottom-center (centred, with no side margin); x and y are grid cells
// (20 px at scale 1), fractional where a smart guide lined the widget up, further
// in from that corner, on top of the usual edge
// inset. scale (1 when missing) sizes the widgets listed in `scalable` and the
// image frames. A frame is an entry named frame-N, as many as were added, with a
// shape (one of `shapes` or "sticker", square when missing) and the path of its file:
//   {"frame-1": {"anchor": "top-left", "x": 20, "y": 4, "shape": "wide", "image": "/…"}}
// The media player takes one of `shapes` too, and the clock "full", "square" (a card
// of that shape, with a narrower scale range) or "minimal" (the time alone).
// A missing file, entry or key keeps the default place,
// so with no file the widgets sit where they always did. `visible` wins over
// the widget keys in config.toml's [settings] table once it is set. The edit mode writes this
// file; it can also be edited by hand.
Singleton {
    id: root

    readonly property string path: Quickshell.env("HOME") + "/.local/state/lumin/layout.json"

    // Fixed 20px logical grid cell: desktop widgets stay 240px logical wide across scales,
    // so shrinking `cell` below 20px on 720p/1.5x screens would overlap neighbouring slots.
    readonly property int cell: 20
    // the least room between two widgets, and where the edit mode's guides settle them
    readonly property int gap: cell
    readonly property var corners: ["top-left", "top-right", "bottom-left", "bottom-right", "bottom-center"]
    readonly property var defaults: ({
        todo: "top-left",
        journal: "bottom-right",
        habits: "top-right",
        focus: "bottom-left",
        usage: "bottom-right",
        study: "bottom-right",
        clock: "top-left",
        progress: "top-right",
        metrics: "bottom-left",
        quota: "bottom-left",
        media: "bottom-center",
        lyrics: "bottom-center"
    })
    // the glyph each widget is listed under in the layout bar
    readonly property var glyphs: ({
        todo: "󰄬",
        journal: "󰏫",
        habits: "󰄳",
        focus: "󰔟",
        usage: "󰄪",
        study: "󰑴",
        clock: "󰅐",
        progress: "󰦖",
        metrics: "󰓅",
        quota: "󱜙",
        media: "󰝚",
        lyrics: "󰎈"
    })

    property var entries: ({})

    // Edge-docked widgets: stick flush to the left/right border in `notch` style
    // and float beside the edge in `pill` and `bar` styles. Stored in layout.json as
    // `{ "edge": "left"|"right", "edgePos": 0..1, "visible": true }`.
    readonly property var edgeWidgets: ["quota"]
    readonly property var edgeDefaults: ({
        quota: { edge: "right", pos: 0.42 }
    })
    readonly property int edgeFloatGap: 10

    // the widgets that draw themselves at their scale, and the range it is held to
    readonly property var scalable: ["clock", "lyrics", "media"]
    readonly property real minScale: 0.75
    readonly property real maxScale: 2
    readonly property real scaleStep: 0.25

    // the image frames in the file, and every id there is to place
    property var frames: []
    readonly property var ids: Object.keys(defaults).concat(frames)
    // the shapes of the frames and the media player, width and height at scale 1. Wide
    // spans two 240 px widgets set side by side, one gap apart.
    readonly property var shapes: ({
        square: [240, 240],
        wide: [2 * 240 + gap, 240],
        tall: [240, 360]
    })

    // the widget windows by id, so the edit mode can see which are showing
    property var windows: ({})

    // what config.toml says, for a widget with no `visible` of its own
    readonly property var legacy: ({
        todo: UserSettings.todoWidget,
        journal: UserSettings.journalWidget,
        habits: UserSettings.habitsWidget,
        focus: UserSettings.focusWidget,
        usage: UserSettings.usageRing,
        study: UserSettings.studyWidget,
        clock: UserSettings.clockWidget,
        progress: UserSettings.progressWidget,
        metrics: UserSettings.metricsWidget,
        quota: UserSettings.quotaWidget,
        media: UserSettings.mediaWidget,
        lyrics: UserSettings.lyricsWidget
    })

    function parse(t) {
        let d = null
        try {
            d = JSON.parse(t)
        } catch (e) {
            d = null
        }
        entries = typeof d === "object" && d !== null && !Array.isArray(d) ? d : {}
    }

    function isFrame(id) { return /^frame-[0-9]+$/.test(id) }
    function isEdge(id) { return edgeWidgets.includes(id) }

    function edgeOf(id) {
        const e = entries[id]
        if (e && (e.edge === "left" || e.edge === "right"))
            return e.edge
        return edgeDefaults[id]?.edge ?? "right"
    }

    function edgePosOf(id) {
        const e = entries[id]
        if (e && typeof e.edgePos === "number" && isFinite(e.edgePos))
            return Math.max(0, Math.min(1, e.edgePos))
        return edgeDefaults[id]?.pos ?? 0.42
    }

    // `frames` only changes when one is added or removed, so that moving or
    // resizing a widget does not build the frame windows and outlines again
    onEntriesChanged: {
        const next = Object.keys(entries)
            .filter(id => isFrame(id) && typeof entries[id] === "object" && entries[id] !== null)
            .sort((a, b) => Number(a.slice(6)) - Number(b.slice(6)))
        if (next.join() === frames.join())
            return
        // a removed frame's window goes with it
        for (const id of frames.filter(id => !next.includes(id)))
            unregister(id)
        frames = next
    }

    // the functions read `entries`, so bindings on them follow the file
    function anchor(id) {
        const e = entries[id]
        return e && corners.includes(e.anchor) ? e.anchor : defaults[id] ?? "top-left"
    }

    function cells(id, key) {
        const e = entries[id]
        if (e && typeof e[key] === "number" && isFinite(e[key]) && e[key] >= 0)
            return e[key]
        // Until explicitly placed, co-located corner widgets get non-overlapping default slots:
        // horizontal neighbours sit one cell past a 240px widget; vertical stack neighbours
        // (journal above usage, metrics above focus) sit cleanly clear of the card below them.
        if (!(e && e.anchor)) {
            if (key === "x" && ["study", "clock", "progress", "quota"].includes(id))
                return Math.ceil(240 / cell) + 1
            if (key === "y" && (id === "journal" || id === "metrics"))
                return Math.ceil(190 / cell)
        }
        return 0
    }

    // The media player stops at its standard sizes, the frames' own at scale 1. The
    // square clock is a card like the others, so it is never narrower than they are, and
    // stops sooner. `shape` is the one the widget has, unless another is asked about.
    function clampScale(id, v, shape) {
        const squareClock = id === "clock" && (shape ?? shapeOf(id)) === "square"
        const low = squareClock ? 1 : minScale
        const high = id === "media" ? 1 : squareClock ? 1.5 : maxScale
        return Math.min(high, Math.max(low, v))
    }

    function scaleOf(id, shape) {
        const e = entries[id]
        const v = e && typeof e.scale === "number" && isFinite(e.scale) ? e.scale : 1
        return clampScale(id, v, shape)
    }

    function canScale(id) { return isFrame(id) || scalable.includes(id) }

    // the shapes a widget can take, the first being its default; none for a single shape
    function shapeNames(id) {
        return isFrame(id) ? Object.keys(shapes).concat("sticker")
            : id === "media" ? Object.keys(shapes)
            : id === "clock" ? ["full", "square", "minimal"] : []
    }

    function shapeOf(id) {
        const e = entries[id]
        const names = shapeNames(id)
        return e && names.includes(e.shape) ? e.shape : names[0] ?? ""
    }

    // a sticker lies under the other widgets, so it takes no room from them
    function isSticker(id) { return isFrame(id) && shapeOf(id) === "sticker" }

    function imageOf(id) {
        const e = entries[id]
        return e && typeof e.image === "string" ? e.image : ""
    }

    // raw visibility from layout.json / legacy settings, ignoring FocusMode suppression
    function shownRaw(id) {
        const e = entries[id]
        if (e && typeof e.visible === "boolean")
            return e.visible
        return isFrame(id) ? e !== undefined : legacy[id]
    }

    // a frame shows for as long as it has an entry; all desktop widgets hide during FocusMode
    function shown(id) {
        if (FocusMode.active)
            return false
        return shownRaw(id)
    }

    function register(id, win) {
        const next = Object.assign({}, windows)
        next[id] = win
        windows = next
    }

    function unregister(id) {
        const next = Object.assign({}, windows)
        delete next[id]
        windows = next
    }

    // the lowest frame-N not in use
    function nextFrameId() {
        let n = 1
        while (entries["frame-" + n] !== undefined)
            n++
        return "frame-" + n
    }

    // the watcher reloads the same content afterwards, which changes nothing
    function write(next) {
        entries = next
        file.setText(JSON.stringify(next, null, 2) + "\n")
    }

    // merge into one widget's entry and write the file
    function save(id, patch) {
        const next = Object.assign({}, entries)
        next[id] = Object.assign({}, next[id], patch)
        write(next)
    }

    // drops a frame; its image file is left alone
    function remove(id) {
        const next = Object.assign({}, entries)
        delete next[id]
        write(next)
    }

    // restores a previously removed frame entry (used by LayoutEditor undo)
    function restoreFrame(id, entry) {
        if (!id || !entry)
            return
        const next = Object.assign({}, entries)
        next[id] = Object.assign({}, entry)
        write(next)
    }

    function place(id, anchor, x, y) { save(id, { anchor: anchor, x: x, y: y }) }
    function placeEdge(id, edge, pos) {
        save(id, {
            edge: edge === "left" ? "left" : "right",
            edgePos: Math.max(0, Math.min(1, Number(pos.toFixed(4))))
        })
    }
    function toggle(id) { if (!FocusMode.active) save(id, { visible: !shownRaw(id) }) }
    function resize(id, scale) { save(id, { scale: clampScale(id, scale) }) }

    function hasLeft(id) { return anchor(id).endsWith("left") }
    function hasRight(id) { return anchor(id).endsWith("right") }
    function hasCenter(id) { return anchor(id) === "bottom-center" }
    function hasTop(id) { return anchor(id).startsWith("top") }
    function hasBottom(id) { return anchor(id).startsWith("bottom") }

    // Clearance reserved on whichever edge holds the bar so desktop widgets
    // (which use ExclusionMode.Ignore on the Bottom layer) never sit underneath it.
    readonly property int barClearance: {
        if (!PillState.barShown)
            return 0
        const gap = UserSettings.pill ? 8 : UserSettings.barGap
        return Math.round(gap + Theme.effectiveBarHeight)
    }
    readonly property int topInset: Theme.edgeInset + (!UserSettings.atBottom ? barClearance : 0)
    readonly property int bottomInset: Theme.edgeInset + (UserSettings.atBottom ? barClearance : 0)
    function edgeInsetYForAnchor(anchorName) {
        return anchorName.startsWith("top") ? topInset : bottomInset
    }

    // Safe top/bottom clearance for edge-docked widgets so concave notch shoulders
    // never collide with the bar, its corner notches, or the screen border's inner radius.
    readonly property int edgeClearTop: Math.max(topInset + 8, Math.round(Theme.r(12) + Theme.r(16) + 12))
    readonly property int edgeClearBottom: Math.max(bottomInset + 8, Math.round(Theme.r(12) + Theme.r(16) + 12))

    function edgeX(id, screenW, dockW) {
        const flush = UserSettings.barStyle === "notch"
        const gap = flush ? 0 : edgeFloatGap
        return edgeOf(id) === "left" ? gap : Math.round(screenW - dockW - gap)
    }

    function edgeY(id, screenH, dockH) {
        const minY = edgeClearTop
        const maxY = Math.max(minY, screenH - edgeClearBottom - dockH)
        return Math.round(minY + edgePosOf(id) * (maxY - minY))
    }

    // margin from the anchored edges (the other two are ignored by the compositor)
    function insetX(id) { return Math.round(Theme.edgeInset + cells(id, "x") * cell) }
    function insetY(id) { return Math.round(edgeInsetYForAnchor(anchor(id)) + cells(id, "y") * cell) }

    FileView {
        id: file
        path: root.path
        atomicWrites: true
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.parse(text())
        onLoadFailed: root.parse("")
    }
}
