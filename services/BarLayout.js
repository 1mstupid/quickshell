.pragma library

// Where the bar's modules go. Each is placed left, center or right (the `<name>Side`
// settings, which the module order editor sets by dragging), and "auto" keeps the spot its
// style gives it. Within a side they go in the order of the `barOrder` setting, or by default
// with the clock at the outer end. No QML types, so it can be tested with plain node.
//
// With `pinned` (the notch style's islands) media keeps to the left edge of the center island and
// its album art to the right edge, and what else is in the center sits between them, centered.
//
// `widths` holds each module's width, 0 for one with nothing to show; `sides` its side;
// `m` the bar's measures: { pad, innerGap, gap, tight, minW, order }, where `order` is the
// names in the order the user set (empty for the default one).

// the recorder, the pomodoro and media's album art, which sits apart from the wave: they keep to
// the right end of the notch's center. In a corner the art goes right after the wave, and it has
// no chip in the order editor: it is on the side of the wave and is not placed on its own.
const ACTIVITY = ["recording", "pomo", "ophelia", "waveArt"]
// in the center, media is first and these two last, whatever the order says
const FIXED_CENTER = ["wave"].concat(ACTIVITY)
// the modules that take no click of their own
const PASSIVE = ["clock", "network", "bluetooth", "stats", "quota", "battery"]

function sideOf(name, chosen, style) {
    if (chosen === "left" || chosen === "center" || chosen === "right")
        return chosen
    if (name === "workspaces")
        return "left"
    if (name === "wave" || name === "ophelia")
        return "center"
    if (name === "clock")
        return style === "pill" ? "center" : "right"
    if (ACTIVITY.includes(name))
        return style === "pill" ? "right" : "center"
    return "right"
}

// left to right
function orderOf(side, style) {
    if (side === "left")
        return ["clock", "battery", "network", "bluetooth", "stats", "quota", "tray", "workspaces", "wave", "waveArt", "recording", "pomo", "ophelia"]
    if (side === "center")
        return ["wave", "workspaces", "tray", "network", "bluetooth", "stats", "quota", "battery", "clock", "recording", "pomo", "ophelia", "waveArt"]
    // in a corner the modules that take no click stay together beside the clock
    return style === "pill"
        ? ["workspaces", "wave", "waveArt", "tray", "network", "bluetooth", "stats", "quota", "battery", "recording", "pomo", "ophelia", "clock"]
        : ["workspaces", "wave", "waveArt", "recording", "pomo", "ophelia", "tray", "network", "bluetooth", "stats", "quota", "battery", "clock"]
}

// the order of a side: the user's where they set one, then what they did not name as default
function ordered(side, style, order) {
    const base = orderOf(side, style)
    const set = (order ?? []).filter(n => base.includes(n))
    const all = set.concat(base.filter(n => !set.includes(n)))
    // the art follows the wave wherever the saved order put it; in the center it ends the row
    if (side === "center" || !all.includes("waveArt"))
        return all
    const rest = all.filter(n => n !== "waveArt")
    rest.splice(rest.indexOf("wave") + 1, 0, "waveArt")
    return rest
}

function shownOn(side, widths, sides, style, m) {
    return ordered(side, style, m.order).filter(n => sides[n] === side && widths[n] > 0)
}

// whether the order cannot move `name`: in the center media leads, and what is running ends
function fixed(name, side) {
    return side === "center" && FIXED_CENTER.includes(name)
}

// The modules that are on, per side, in the order they are laid out. `on` says which are on.
function lanes(sides, on, style, order) {
    const out = { left: [], center: [], right: [] }
    for (const side in out)
        out[side] = ordered(side, style, order).filter(n => sides[n] === side && on[n])
    return out
}

// `names` (a lane) with `name` in it, moved to the movable position `k` (or added there, if it
// came from another lane). The fixed ones stay put, and take no position.
function reordered(names, side, name, k) {
    const all = names.includes(name) ? names : names.concat([name])
    const free = all.filter(n => !fixed(n, side) && n !== name)
    if (!fixed(name, side))
        free.splice(Math.max(0, Math.min(free.length, k)), 0, name)
    const lead = side === "center" && all.includes("wave") ? ["wave"] : []
    const tail = side === "center" ? ACTIVITY.filter(n => all.includes(n)) : []
    return lead.concat(free, tail)
}

// The saved order, with the modules that are on in `side` set to `names`. A module that is off
// keeps its place among the others, so turning it on again puts it back where it was.
function withLane(sides, on, style, order, side, names) {
    const rest = ordered(side, style, order).filter(n => sides[n] === side)
    let k = 0
    const mine = rest.map(n => on[n] ? names[k++] : n)
    // plain loops: the engine in QML has no flatMap
    let all = []
    for (const s of ["left", "center", "right"])
        all = all.concat(s === side ? mine : ordered(s, style, order).filter(n => sides[n] === s))
    return all.join(",")
}

// the modules in a row from 0: its width, and where each starts
function row(names, widths, gap) {
    let w = 0
    const at = {}
    for (const n of names) {
        if (w > 0)
            w += gap
        at[n] = w
        w += widths[n]
    }
    return { w: w, at: at }
}

// The saved order after `name`, which is on, is dropped on `side` at the movable position `k`:
// it joins that side if it was on another. The side itself is the caller's to save.
function placed(sides, on, style, order, name, side, k) {
    const after = {}
    for (const n in sides)
        after[n] = sides[n]
    after[name] = side
    const names = lanes(after, on, style, order)[side]
    return withLane(after, on, style, order, side, reordered(names, side, name, k))
}

// the center in its three parts: media, then the rest, then what is running
function center(widths, sides, style, m) {
    const names = shownOn("center", widths, sides, style, m)
    const gap = style === "pill" ? m.gap : m.tight
    return {
        start: names.includes("wave") ? widths.wave : 0,
        tail: names.includes("waveArt") ? widths.waveArt : 0,
        // what is running, without the art: between the pinned media and art
        run: row(names.filter(n => ACTIVITY.includes(n) && n !== "waveArt"), widths, gap),
        mid: row(names.filter(n => n !== "wave" && !ACTIVITY.includes(n)), widths, m.gap),
        end: row(names.filter(n => ACTIVITY.includes(n)), widths, style === "pill" ? m.gap : m.tight)
    }
}

// what sits between the pinned media and art
function pinnedRest(c, m) {
    return c.mid.w + (c.mid.w > 0 && c.run.w > 0 ? m.gap : 0) + c.run.w
}

// what follows media in the pill style's center
function pillRest(c, m) {
    return c.mid.w + (c.mid.w > 0 && c.end.w > 0 ? m.gap : 0) + c.end.w
}

// Individual floating module pills for a side in Notch/Pill + Island mode:
// each enabled module gets its own rounded pill (or perfect circle for compact icons),
// while self-styled modules (e.g. MediaPill, Network signal ring) keep their own width.
function sideChips(names, widths, m) {
    const gap = m.chipGap ?? m.gap
    const pad = m.chipPad ?? m.pad
    const chipH = m.chipH ?? 26
    const stackedClock = !!m.stackedClock
    const stackedH = m.stackedH ?? chipH
    const selfStyled = m.selfStyled ?? []
    const circleModules = m.circleModules ?? ["network", "bluetooth", "recording", "pomo", "ophelia", "waveArt"]
    let w = 0
    const at = {}
    const chips = []
    for (const n of names) {
        if (w > 0)
            w += gap
        const self = selfStyled.includes(n)
        const h = (n === "clock" && stackedClock) ? stackedH : chipH
        const circle = !self && circleModules.includes(n) && widths[n] <= h - 4
        const chipW = self ? widths[n] : (circle ? h : widths[n] + 2 * pad)
        const offset = self ? 0 : Math.round((chipW - widths[n]) / 2)
        chips.push({ name: n, x: w, w: chipW, h: h, circle: circle, selfStyled: self })
        at[n] = w + offset
        w += chipW
    }
    return { w: w, at: at, chips: chips }
}

// The widths of the two ends, padding included (0 with nothing there), and of the
// center pill. `islands` only matters in the pill style.
function sizes(widths, sides, style, islands, m) {
    const leftNames = shownOn("left", widths, sides, style, m)
    const rightNames = shownOn("right", widths, sides, style, m)
    const leftChipsData = m.sideIslands ? sideChips(leftNames, widths, m) : null
    const rightChipsData = m.sideIslands ? sideChips(rightNames, widths, m) : null
    const left = leftChipsData ? leftChipsData.w : row(leftNames, widths, m.gap).w
    const right = rightChipsData ? rightChipsData.w : row(rightNames, widths, m.gap).w
    const padded = w => w > 0 ? w + 2 * m.pad : 0
    const c = center(widths, sides, style, m)
    let pill
    if (style === "pill" && m.pinned) {
        // the same room at both edges, so the middle is centered and the island does not lean
        const rest = pinnedRest(c, m)
        const wing = Math.max(c.start, c.tail)
        pill = (rest > 0 ? rest + 2 * (wing + (wing > 0 ? m.pad : 0)) : 2 * wing) + 2 * m.pad
        if (!(sides.clock === "center" && widths.clock > 0))
            pill = Math.max(pill, m.minW)
    } else if (style === "pill") {
        const rest = pillRest(c, m)
        const content = c.start + (c.start > 0 && rest > 0 ? m.pad : 0) + rest
        // a joined pill holds both ends, with the same room for each, so its center stays put
        const side = islands ? 0 : Math.max(left > 0 ? left + m.innerGap : 0,
                                            right > 0 ? right + m.innerGap : 0)
        pill = content + 2 * (m.pad + side)
        // without the clock it keeps enough width to be hovered and grown from
        if (!(sides.clock === "center" && widths.clock > 0))
            pill = Math.max(pill, m.minW + 2 * side)
    } else {
        let content = c.start + c.end.w + (c.start > 0 && c.end.w > 0 ? 2 * m.innerGap : 0)
        // anything in the middle is centered, so the wider wing is allowed for on both sides
        if (c.mid.w > 0) {
            const wing = Math.max(c.start, c.end.w)
            content = c.mid.w + (wing > 0 ? 2 * (wing + 2 * m.innerGap) : 0)
        }
        pill = Math.max(m.minW, content + 2 * m.pad)
    }
    return {
        left: leftChipsData ? left : padded(left),
        right: rightChipsData ? right : padded(right),
        pill: pill,
        leftChips: leftChipsData ? leftChipsData.chips : [],
        rightChips: rightChipsData ? rightChipsData.chips : []
    }
}

// Each shown module's x: in its end, or in the center pill at the width it has now.
// `waveW` is media's width, and `waveIn` (0 to 1) how far the pill style has made room for it.
function positions(widths, sides, style, m, pillW, waveW, waveIn) {
    const x = {}
    const put = (r, from) => {
        for (const n in r.at)
            x[n] = from + r.at[n]
    }
    if (m.sideIslands) {
        put(sideChips(shownOn("left", widths, sides, style, m), widths, m), 0)
        put(sideChips(shownOn("right", widths, sides, style, m), widths, m), 0)
    } else {
        put(row(shownOn("left", widths, sides, style, m), widths, m.gap), m.pad)
        put(row(shownOn("right", widths, sides, style, m), widths, m.gap), m.pad)
    }
    const c = center(widths, sides, style, m)
    if (style === "pill" && m.pinned) {
        if (c.start > 0)
            x.wave = m.pad
        if (c.tail > 0)
            x.waveArt = pillW - m.pad - c.tail
        const from = (pillW - pinnedRest(c, m)) / 2
        put(c.mid, from)
        put(c.run, from + c.mid.w + (c.mid.w > 0 && c.run.w > 0 ? m.gap : 0))
    } else if (style === "pill") {
        // media and the rest are centered together
        const rest = pillRest(c, m)
        const room = waveW + (rest > 0 ? m.pad : 0)
        const lead = room * waveIn
        const from = (pillW - lead - rest) / 2
        if (c.start > 0)
            x.wave = from + lead - room
        put(c.mid, from + lead)
        put(c.end, from + lead + rest - c.end.w)
    } else {
        if (c.start > 0)
            x.wave = m.pad
        put(c.mid, (pillW - c.mid.w) / 2)
        put(c.end, pillW - m.pad - c.end.w)
    }
    return x
}

// How much of a corner, from the screen's edge inwards, opens the control drawer on a
// click: as far as the modules that take no click of their own reach.
function buttonWidth(widths, sides, style, side, m) {
    const names = shownOn(side, widths, sides, style, m)
    const r = row(names, widths, m.gap)
    const whole = r.w > 0 ? r.w + 2 * m.pad : 0
    const inwards = side === "right" ? names.slice().reverse() : names
    let n = 0
    while (n < inwards.length && PASSIVE.includes(inwards[n]))
        n++
    if (n === inwards.length)
        return whole
    if (n === 0)
        return 0
    const last = inwards[n - 1]
    return side === "right" ? whole - r.at[last] : r.at[last] + widths[last] + 2 * m.pad
}
