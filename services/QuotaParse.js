.pragma library

// Parses the JSON output of `agy -p "/quota" --output-format json` and formats
// reset countdowns for the Quota desktop widget and bar module.
// Kept free of QML types so it can be checked and tested with plain node.

// Shortens verbose upstream group names for compact card headers and bar slots.
function shortGroupName(name) {
    if (!name || typeof name !== "string")
        return "Models"
    const lower = name.toLowerCase()
    if (lower.includes("gemini"))
        return "Gemini"
    if (lower.includes("claude") && lower.includes("gpt"))
        return "Claude & GPT"
    return name.replace(/\s+models$/i, "").trim() || name
}

// Clamps a fraction to [0, 1], returning 0 for invalid numbers.
function clampFraction(v) {
    if (typeof v !== "number" || !isFinite(v))
        return 0
    return Math.max(0, Math.min(1, v))
}

// Converts an ISO reset timestamp to epoch ms, returning 0 for missing, invalid,
// or Unix epoch 0 timestamps (which `agy` emits for untouched 100% buckets).
function parseResetMs(iso) {
    if (typeof iso !== "string" || iso === "")
        return 0
    const ms = Date.parse(iso)
    if (!isFinite(ms) || ms <= 0)
        return 0
    return ms
}

// Normalizes a single quota bucket into UI-ready fields.
function normalizeBucket(b) {
    const remaining = clampFraction(b?.remaining_fraction)
    const win = typeof b?.window === "string" ? b.window : ""
    return {
        id: typeof b?.id === "string" ? b.id : win,
        window: win,
        label: win === "5h" ? "5h" : win === "weekly" ? "Weekly" : (b?.name ?? win),
        remaining: remaining,
        pct: Math.round(remaining * 100),
        resetMs: parseResetMs(b?.reset_time)
    }
}

// Parses raw stdout from `agy -p "/quota" --output-format json`.
// Returns `{ ok: true, groups }` on success or `{ ok: false, error, groups: [] }`.
function parse(text) {
    if (typeof text !== "string" || text.trim() === "")
        return { ok: false, error: "empty output", groups: [] }

    let doc
    try {
        doc = JSON.parse(text)
    } catch (e) {
        return { ok: false, error: "invalid json", groups: [] }
    }

    if (doc?.status !== "SUCCESS")
        return { ok: false, error: doc?.status ? "status " + doc.status : "request failed", groups: [] }

    const rawGroups = doc?.command?.data?.groups
    if (!Array.isArray(rawGroups))
        return { ok: false, error: "missing quota groups", groups: [] }

    const groups = rawGroups.map((g, idx) => {
        const buckets = Array.isArray(g?.buckets) ? g.buckets.map(normalizeBucket) : []
        // Put the 5-hour rolling window first so the tightest limit leads visually.
        buckets.sort((a, b) => {
            const rank = w => w === "5h" ? 0 : w === "weekly" ? 1 : 2
            return rank(a.window) - rank(b.window)
        })
        const fiveHour = buckets.find(b => b.window === "5h") ?? buckets[0] ?? null
        const weekly = buckets.find(b => b.window === "weekly") ?? null
        const name = typeof g?.name === "string" ? g.name : ("Group " + (idx + 1))
        return {
            id: (fiveHour?.id ?? name).toLowerCase(),
            name: name,
            shortName: shortGroupName(name),
            fiveHour: fiveHour,
            weekly: weekly,
            buckets: buckets
        }
    })

    return { ok: true, error: "", groups: groups }
}

// Formats the time left until `resetMs` relative to `nowMs`.
// Full buckets (or epoch-0 reset times) display "Full" instead of a bogus date.
function fmtReset(resetMs, remaining, nowMs) {
    if (remaining >= 0.999 || !resetMs || resetMs <= 0)
        return "Full"
    const diffMs = resetMs - nowMs
    if (diffMs <= 0)
        return "Refreshing"

    const totalMin = Math.floor(diffMs / 60000)
    if (totalMin < 1)
        return "<1m"

    const days = Math.floor(totalMin / 1440)
    const hours = Math.floor((totalMin % 1440) / 60)
    const mins = totalMin % 60

    if (days > 0)
        return hours > 0 ? days + "d " + hours + "h" : days + "d"
    if (hours > 0)
        return mins > 0 ? hours + "h " + mins + "m" : hours + "h"
    return mins + "m"
}
