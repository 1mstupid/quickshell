.pragma library

// Where the bar's modules go. Each is placed left, center or right (the `<name>Side`
// settings), and "auto" keeps the spot its style gives it. A side has a fixed order, with
// the clock at its outer end. No QML types, so it can be tested with plain node.
//
// `widths` holds each module's width, 0 for one with nothing to show; `sides` its side;
// `m` the bar's measures: { pad, innerGap, gap, tight, minW }.

// the recorder and the pomodoro: they keep to the right end of the notch's center
const ACTIVITY = ["recording", "pomo"]
// the modules that take no click of their own
const PASSIVE = ["clock", "network", "battery"]

function sideOf(name, chosen, style) {
    if (chosen === "left" || chosen === "center" || chosen === "right")
        return chosen
    if (name === "workspaces")
        return "left"
    if (name === "wave")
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
        return ["clock", "battery", "network", "tray", "workspaces", "wave", "recording", "pomo"]
    if (side === "center")
        return ["wave", "workspaces", "tray", "network", "battery", "clock", "recording", "pomo"]
    // in a corner the modules that take no click stay together beside the clock
    return style === "pill"
        ? ["workspaces", "wave", "tray", "network", "battery", "recording", "pomo", "clock"]
        : ["workspaces", "wave", "recording", "pomo", "tray", "network", "battery", "clock"]
}

function shownOn(side, widths, sides, style) {
    return orderOf(side, style).filter(n => sides[n] === side && widths[n] > 0)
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

// the center in its three parts: media, then the rest, then what is running
function center(widths, sides, style, m) {
    const names = shownOn("center", widths, sides, style)
    return {
        start: names.includes("wave") ? widths.wave : 0,
        mid: row(names.filter(n => n !== "wave" && !ACTIVITY.includes(n)), widths, m.gap),
        end: row(names.filter(n => ACTIVITY.includes(n)), widths, style === "pill" ? m.gap : m.tight)
    }
}

// what follows media in the pill style's center
function pillRest(c, m) {
    return c.mid.w + (c.mid.w > 0 && c.end.w > 0 ? m.gap : 0) + c.end.w
}

// The widths of the two ends, padding included (0 with nothing there), and of the
// center pill. `islands` only matters in the pill style.
function sizes(widths, sides, style, islands, m) {
    const left = row(shownOn("left", widths, sides, style), widths, m.gap).w
    const right = row(shownOn("right", widths, sides, style), widths, m.gap).w
    const padded = w => w > 0 ? w + 2 * m.pad : 0
    const c = center(widths, sides, style, m)
    let pill
    if (style === "pill") {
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
    return { left: padded(left), right: padded(right), pill: pill }
}

// Each shown module's x: in its end, or in the center pill at the width it has now.
// `waveW` is media's width, and `waveIn` (0 to 1) how far the pill style has made room for it.
function positions(widths, sides, style, m, pillW, waveW, waveIn) {
    const x = {}
    const put = (r, from) => {
        for (const n in r.at)
            x[n] = from + r.at[n]
    }
    put(row(shownOn("left", widths, sides, style), widths, m.gap), m.pad)
    put(row(shownOn("right", widths, sides, style), widths, m.gap), m.pad)
    const c = center(widths, sides, style, m)
    if (style === "pill") {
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
    const names = shownOn(side, widths, sides, style)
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
