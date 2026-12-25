.pragma library

// Shared time and duration formatters so every widget and notch page honors
// `UserSettings.clock24` and speaks one consistent duration grammar.

// Formats an "HH:mm" string (e.g. "14:30", "08:00") according to `clock24`.
function fmtTimeStr(hhmm, clock24) {
    if (!hhmm || typeof hhmm !== "string")
        return ""
    const m = hhmm.match(/^(\d{1,2}):(\d{2})$/)
    if (!m)
        return hhmm
    const h = parseInt(m[1], 10)
    const min = m[2]
    if (clock24)
        return String(h).padStart(2, "0") + ":" + min
    const ap = h >= 12 ? "PM" : "AM"
    const h12 = h % 12 === 0 ? 12 : h % 12
    return h12 + ":" + min + " " + ap
}

// Formats an integer hour (0..23) for compact chart axes according to `clock24`.
function fmtHourAxis(hour, clock24) {
    const h = ((hour % 24) + 24) % 24
    if (clock24)
        return String(h).padStart(2, "0")
    if (h === 0) return "12a"
    if (h === 12) return "12p"
    return h < 12 ? (h + "a") : ((h - 12) + "p")
}

// Formats a JS Date's wall-clock time according to `clock24`.
function fmtDateTime(d, clock24) {
    const h = d.getHours()
    const min = String(d.getMinutes()).padStart(2, "0")
    if (clock24)
        return String(h).padStart(2, "0") + ":" + min
    const ap = h >= 12 ? "PM" : "AM"
    const h12 = h % 12 === 0 ? 12 : h % 12
    return h12 + ":" + min + " " + ap
}

// Unified compact duration from minutes: "2h 05m", "2h", "35m", "0m".
function fmtMinutes(totalMin) {
    const m = Math.max(0, Math.round(totalMin || 0))
    const h = Math.floor(m / 60)
    const r = m % 60
    if (h > 0)
        return r > 0 ? (h + "h " + String(r).padStart(2, "0") + "m") : (h + "h")
    return r + "m"
}

// Unified compact duration from seconds: "<1m", "35m", "2h 05m".
function fmtSeconds(totalSec) {
    const s = Math.max(0, Math.round(totalSec || 0))
    if (s < 60)
        return s > 0 ? "<1m" : "0m"
    return fmtMinutes(Math.floor(s / 60))
}
