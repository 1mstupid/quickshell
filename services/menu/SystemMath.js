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

// the share of the memory that is not available to a new program, from /proc/meminfo
function memShare(meminfo) {
    const total = /^MemTotal:\s+(\d+)/m.exec(meminfo)
    const available = /^MemAvailable:\s+(\d+)/m.exec(meminfo)
    if (!total || !available || Number(total[1]) === 0)
        return null
    return clamp(1 - Number(available[1]) / Number(total[1]))
}

// whole degrees from a hwmon temperature file, which counts in thousandths
function degrees(text) {
    const t = String(text).trim()
    return /^-?\d+$/.test(t) ? Math.round(Number(t) / 1000) : null
}
