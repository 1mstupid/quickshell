.pragma library

// The arithmetic behind the metrics widget, from what the kernel says in /proc and /sys.
// No QML types and no side effects, so it can be tested with plain node. Each function
// gives null for text it cannot use.

function clamp(v) { return Math.max(0, Math.min(1, v)) }

// the processor's busy and total ticks since boot, from the first line of /proc/stat
function cpuTicks(stat) {
    const f = String(stat).split("\n")[0].trim().split(/\s+/)
    if (f[0] !== "cpu" || f.length < 6)
        return null
    // user nice system idle iowait irq softirq steal; guest time is already in user
    const n = f.slice(1, 9).map(Number)
    if (n.some(v => !isFinite(v)))
        return null
    const total = n.reduce((a, b) => a + b, 0)
    return { busy: total - n[3] - n[4], total: total }
}

// the share of the time between two readings that the processor was busy
function cpuShare(last, now) {
    if (!last || !now || now.total <= last.total)
        return null
    // the kernel's iowait count can step back, which would take this out of range
    return clamp((now.busy - last.busy) / (now.total - last.total))
}

// the memory that is not available to a new program, from /proc/meminfo; sizes in KiB
function memUse(meminfo) {
    const total = /^MemTotal:\s+(\d+)/m.exec(meminfo)
    const available = /^MemAvailable:\s+(\d+)/m.exec(meminfo)
    if (!total || !available || Number(total[1]) === 0)
        return null
    const used = Number(total[1]) - Number(available[1])
    return { share: clamp(used / Number(total[1])), used: used, total: Number(total[1]) }
}

// a filesystem's use from `df -kP`; the share leaves out the reserved blocks, as df's does
function diskUse(df) {
    const f = (String(df).trim().split("\n")[1] ?? "").split(/\s+/)
    const total = Number(f[1]), used = Number(f[2]), free = Number(f[3])
    if (![total, used, free].every(v => isFinite(v)) || used + free <= 0)
        return null
    return { share: clamp(used / (used + free)), used: used, total: total }
}

// "6.2/16 GB" from two sizes in KiB, in the unit that suits the total
function sizes(used, total) {
    const tb = total >= 1000 * 1048576
    const unit = tb ? 1073741824 : 1048576
    const short = v => v < 10 * unit ? (v / unit).toFixed(1) : String(Math.round(v / unit))
    return short(used) + "/" + short(total) + (tb ? " TB" : " GB")
}

// whole degrees from a hwmon temperature file, which counts in thousandths
function degrees(text) {
    const t = String(text).trim()
    return /^-?\d+$/.test(t) ? Math.round(Number(t) / 1000) : null
}

// the bytes received and sent since boot by every interface but the loopback, from /proc/net/dev
function netBytes(text) {
    let rx = 0, tx = 0, seen = false
    for (const line of String(text).split("\n")) {
        const i = line.indexOf(":")
        if (i < 0 || line.slice(0, i).trim() === "lo")
            continue
        const f = line.slice(i + 1).trim().split(/\s+/).map(Number)
        // receive bytes is the first column, transmit bytes the ninth
        if (f.length < 9 || !isFinite(f[0]) || !isFinite(f[8]))
            continue
        rx += f[0]
        tx += f[8]
        seen = true
    }
    return seen ? { rx: rx, tx: tx } : null
}

// bytes per second between two readings `ms` apart; a counter that stepped back counts as 0
function netRate(last, now, ms) {
    if (!last || !now || ms <= 0)
        return null
    return { rx: Math.max(0, now.rx - last.rx) * 1000 / ms, tx: Math.max(0, now.tx - last.tx) * 1000 / ms }
}

// a rate in bytes per second as short as the bar needs: "0K", "512K", "1.2M", "120M"
function fmtRate(b) {
    if (!isFinite(b) || b < 0)
        return "–"
    const k = b / 1024
    if (k < 1000)
        return Math.round(k) + "K"
    const m = k / 1024
    return (m < 100 ? m.toFixed(1) : Math.round(m)) + "M"
}

// a size in KiB as "412G" or "1.8T"
function fmtKiB(kib) {
    if (!isFinite(kib) || kib < 0)
        return "–"
    const g = kib / 1048576
    if (g >= 1000)
        return (g / 1024).toFixed(1) + "T"
    return (g < 10 ? g.toFixed(1) : Math.round(g)) + "G"
}
