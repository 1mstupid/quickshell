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
