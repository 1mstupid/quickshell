.pragma library

// Pure JS helpers for Focus Mode & DNS shield:
//   - effective browser restart list (only apps not already closed by [focus] apps)
//   - arm confirmation copy
//   - break budget formatting and 04:00 focus-day rollover key
// Zero QML imports so this runs directly under Node (`tests/focus_logic.test.mjs`).

function normalizeAppList(raw) {
    if (!Array.isArray(raw))
        return []
    const out = []
    for (let i = 0; i < raw.length; i++) {
        const s = String(raw[i] ?? "").trim()
        if (s !== "" && out.indexOf(s) < 0)
            out.push(s)
    }
    return out
}

// Apps to restart on Focus lock start and DNS break end.
// Per spec: a browser not in [focus] apps is simply closed when [focus] apps is non-empty.
function effectiveRestartApps(focusApps, restartApps) {
    const allowed = normalizeAppList(focusApps)
    const restart = normalizeAppList(restartApps)
    if (restart.length === 0)
        return []
    if (allowed.length === 0)
        return restart
    return restart.filter(a => allowed.indexOf(a) >= 0)
}

function displayNameForApp(appId, nameMap) {
    const id = String(appId ?? "").trim()
    if (id === "")
        return ""
    if (nameMap && typeof nameMap[id] === "string" && nameMap[id].trim() !== "")
        return nameMap[id].trim()
    const base = id.includes(".") ? id.split(".").pop() : id
    const clean = base.replace(/[-_]+/g, " ").trim()
    if (clean === "")
        return id
    return clean.charAt(0).toUpperCase() + clean.slice(1)
}

// Builds the arm-row confirmation text describing exactly what will happen on second Enter:
//   "Press again: lock 29m, close other apps, restart Firefox"
//   "Press again: lock 29m, no apps blocked"
function buildArmSubtitle(cooldownMin, focusApps, restartApps, nameMap) {
    const mins = Math.max(1, Math.round(Number(cooldownMin) || 29))
    const allowed = normalizeAppList(focusApps)
    const restart = effectiveRestartApps(allowed, restartApps)

    const parts = ["lock " + mins + "m"]
    parts.push(allowed.length > 0 ? "close other apps" : "no apps blocked")
    if (restart.length > 0) {
        const names = restart.map(a => displayNameForApp(a, nameMap))
        parts.push("restart " + names.join(", "))
    }
    return "Press again: " + parts.join(", ")
}

function formatBreaksLeft(breaksLeft) {
    const n = Math.max(0, Math.floor(Number(breaksLeft) || 0))
    return n === 1 ? "1 break left" : (n + " breaks left")
}

// Focus day key with 04:00 local rollover: 03:59 belongs to the previous calendar date.
function focusDayKey(date) {
    const d = date instanceof Date ? new Date(date.getTime()) : new Date(date)
    d.setHours(d.getHours() - 4)
    const y = d.getFullYear()
    const m = String(d.getMonth() + 1).padStart(2, "0")
    const day = String(d.getDate()).padStart(2, "0")
    return y + "-" + m + "-" + day
}

// Clamps requested break duration to the hard 10-minute ceiling.
function clampBreakMinutes(mins) {
    const n = Math.round(Number(mins) || 10)
    return Math.max(1, Math.min(10, n))
}
