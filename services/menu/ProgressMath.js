.pragma library

// The arithmetic behind the progress widget, from the [progress] table of config.toml.
// No QML types and no side effects, so it can be tested with plain node. An entry is
//   name = "MM-DD"                          every year: from the last one to the next
//   name = ["YYYY-MM-DD", "YYYY-MM-DD"]     once: from the first day to the second
// and each day counts from its start, at midnight.

const MINUTE = 60000

// local midnight of a day, or null for one that is not in the calendar
function dayOf(year, month, day) {
    const d = new Date(year, month - 1, day)
    return d.getMonth() === month - 1 && d.getDate() === day ? d : null
}

function dateOf(s) {
    const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(s))
    return m ? dayOf(Number(m[1]), Number(m[2]), Number(m[3])) : null
}

// a time to go in its two largest units, rounded up to the minute
function left(ms) {
    const total = Math.max(1, Math.ceil(ms / MINUTE))
    const d = Math.floor(total / 1440)
    const h = Math.floor(total / 60) % 24
    const m = total % 60
    return d > 0 ? d + " d " + h + " h" : h > 0 ? h + " h " + m + " m" : m + " m"
}

// { fraction, note } for a span between two moments
function span(from, to, now) {
    if (now >= to)
        return { fraction: 1, note: "Completed" }
    if (now < from)
        return { fraction: 0, note: "starts in " + left(from - now) }
    return { fraction: (now - from) / (to - from), note: left(to - now) + " left" }
}

// the same for a day that comes round every year. On the day itself it is full; a
// 29 February falls on 1 March in other years.
function yearly(month, day, now) {
    const at = year => new Date(year, month - 1, day)
    const year = now.getFullYear()
    const today = new Date(year, now.getMonth(), now.getDate())
    if (at(year).getTime() === today.getTime())
        return { fraction: 1, note: "Today" }
    const next = at(year) > now ? year : year + 1
    return span(at(next - 1), at(next), now)
}

// one entry's { fraction, note }, or null when it is not written as above
function read(value, now) {
    if (Array.isArray(value)) {
        const from = dateOf(value[0])
        const to = dateOf(value[1])
        return value.length === 2 && from && to && from < to ? span(from, to, now) : null
    }
    const m = /^(\d{2})-(\d{2})$/.exec(String(value))
    // checked in a leap year, so that 29 February is accepted
    return m && dayOf(2000, Number(m[1]), Number(m[2]))
        ? yearly(Number(m[1]), Number(m[2]), now) : null
}

// the entries to show, in the file's order: { name, fraction, percent, note }
function items(table, now) {
    const out = []
    for (const name in table || {}) {
        const r = read(table[name], now)
        if (r === null)
            continue
        // rounded down, so that 100 means done
        out.push({ name: name, fraction: r.fraction, percent: Math.floor(r.fraction * 100),
                   note: r.note })
    }
    return out
}
