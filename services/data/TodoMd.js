.pragma library

// Parsing and line edits for todo.md. No QML types and no side effects, so it
// can be tested with plain node.
//
//   ## 2026-11-04
//   - [ ] Send the weekly update
//   - [ ] Call mom @16:30
//   - [x] Pick up groceries  p1
//   - [ ] Write the report @15:00 p2 ~1h05m
//   - [ ] Academia + Cardio @10:30
//     - [x] Supino reto 4x8 (4/4)
//     - [ ] Remada curvada 4x10 (2/4)
//     - [ ] Esteira 30m
//
// A "## YYYY-MM-DD" heading sets the due date of the tasks under it; text after
// the date is ignored. Any other heading ends that day, so tasks under it, or
// above the first date heading, have no due date and are skipped. After the
// title come optional tokens, in any order: @HH:MM is the hour of the day it is
// due, p1 to p3 is the priority, ~1h05m (or ~45m) is the time spent on it,
// which the task timer writes, and =1h05m (or =45m) is the expected time the
// task needs, typed by hand. Indented checklist lines under a task are its
// ordered subtasks; `NxM` (e.g. `4x8`, with optional `(k/N)`) or a trailing
// `k/N` (e.g. `0/15`) adds a set/rep or count stepper to that subtask.

const dateRe = /^##\s+(\d{4}-\d{2}-\d{2})(?:\s|$)/
const headingRe = /^#{1,6}(?:\s|$)/
const taskRe = /^- \[( |x|X)\]\s+(\S.*?)\s*$/
const subTaskRe = /^([ \t]+)(?:-|\*|\d+\.)\s+\[( |x|X)\]\s+(\S.*?)\s*$/
const timeRe = /\s+@([01]?\d|2[0-3]):([0-5]\d)$/
const prioRe = /\s+p([1-3])$/
const spentRe = /\s+~(?:(\d+)h)?(?:(\d+)m)?$/
const estimateRe = /\s+=(?:(\d+)h)?(?:(\d+)m)?$/
const setsRe = /(?:^|\s)(\d{1,2})\s*[x×]\s*(\d{1,3})(?=\s|$|[.,;:])/i
const setsProgressRe = /\s+\((\d{1,3})\/(\d{1,3})\)$/
const trailingRatioRe = /\s+(\d{1,3})\/(\d{1,3})$/

// the trailing token on s, or null: { kind, index } with `index` where its
// leading whitespace starts, plus time, priority or minutes by kind
function peel(s) {
    let m = s.match(timeRe)
    if (m)
        return { kind: "time", index: m.index, time: m[1].padStart(2, "0") + ":" + m[2] }
    m = s.match(prioRe)
    if (m)
        return { kind: "priority", index: m.index, priority: parseInt(m[1]) }
    m = s.match(spentRe)
    if (m && (m[1] !== undefined || m[2] !== undefined))
        return { kind: "spent", index: m.index, minutes: (parseInt(m[1]) || 0) * 60 + (parseInt(m[2]) || 0) }
    m = s.match(estimateRe)
    if (m && (m[1] !== undefined || m[2] !== undefined))
        return { kind: "estimate", index: m.index, minutes: (parseInt(m[1]) || 0) * 60 + (parseInt(m[2]) || 0) }
    return null
}

// Parses optional set/rep (`4x8`, `4x8 (2/4)`) or trailing count (`0/15`) metadata on a subtask.
function parseSubMeta(title, done) {
    // 1. Explicit sets×reps pattern (e.g. "Supino reto 4x8" or "Supino reto 4x8 (2/4)")
    let base = title
    let explicitDone = -1
    const pm = base.match(setsProgressRe)
    if (pm) {
        const d = parseInt(pm[1])
        const tot = parseInt(pm[2])
        const smCheck = base.slice(0, pm.index).match(setsRe)
        if (smCheck && parseInt(smCheck[1]) === tot && tot >= 1) {
            explicitDone = Math.max(0, Math.min(tot, d))
            base = base.slice(0, pm.index)
        }
    }
    const sm = base.match(setsRe)
    if (sm) {
        const sets = parseInt(sm[1])
        if (sets >= 1 && sets <= 99) {
            const countDone = explicitDone >= 0 ? explicitDone : (done ? sets : 0)
            return {
                displayTitle: base,
                countKind: "sets",
                countDone: countDone,
                countTotal: sets
            }
        }
    }
    // 2. Trailing ratio counter (e.g. "Lista 4 0/15", "Capítulos 2/5")
    const rm = title.match(trailingRatioRe)
    if (rm) {
        const d = parseInt(rm[1])
        const tot = parseInt(rm[2])
        if (tot >= 2 && tot <= 999 && d <= tot) {
            return {
                displayTitle: title.slice(0, rm.index),
                countKind: "ratio",
                countDone: done ? tot : d,
                countTotal: tot
            }
        }
    }
    return {
        displayTitle: title,
        countKind: "",
        countDone: 0,
        countTotal: 0
    }
}

// Recomputes aggregate subtask metrics on a parsed parent task.
function finalizeTask(task) {
    const subs = task.subtasks
    task.subTotal = subs.length
    let doneCount = 0
    let fracSum = 0
    for (const s of subs) {
        if (s.done) {
            doneCount++
            fracSum += 1
        } else if (s.countTotal > 0 && s.countDone > 0) {
            fracSum += Math.min(1, s.countDone / s.countTotal)
        }
    }
    task.subDone = doneCount
    task.subProgress = subs.length > 0 ? fracSum / subs.length : 0
    return task
}

// text in, tasks out:
//   { done, title, due, priority, time, spent, estimate, line, endLine, raw,
//     subtasks, subDone, subTotal, subProgress }.
// `time` is "HH:MM" or "", `spent` is minutes. `line` and `raw` address the
// task for edit() below; indented checklist lines belong to the preceding task.
function parse(text) {
    const out = []
    const lines = text.split("\n")
    let due = ""
    let current = null
    for (let i = 0; i < lines.length; i++) {
        const clean = lines[i].replace(/\r$/, "")
        const h = clean.match(dateRe)
        if (h) {
            due = h[1]
            current = null
            continue
        }
        if (headingRe.test(clean)) {
            due = ""
            current = null
            continue
        }
        if (due === "")
            continue
        const m = clean.match(taskRe)
        if (m) {
            let title = m[2]
            const got = {}
            for (;;) {
                const p = peel(title)
                // a second token of a kind stays in the title
                if (p === null || p.kind in got)
                    break
                got[p.kind] = p
                title = title.slice(0, p.index)
            }
            current = {
                done: m[1] !== " ",
                title: title,
                due: due,
                priority: got.priority ? got.priority.priority : 0,
                time: got.time ? got.time.time : "",
                spent: got.spent ? got.spent.minutes : 0,
                estimate: got.estimate ? got.estimate.minutes : 0,
                line: i,
                endLine: i,
                raw: lines[i],
                subtasks: [],
                subDone: 0,
                subTotal: 0,
                subProgress: 0
            }
            out.push(current)
            continue
        }
        const sm = current !== null ? clean.match(subTaskRe) : null
        if (sm) {
            const done = sm[2] !== " "
            const subTitle = sm[3]
            const meta = parseSubMeta(subTitle, done)
            current.subtasks.push({
                done: done,
                title: subTitle,
                displayTitle: meta.displayTitle,
                countKind: meta.countKind,
                countDone: meta.countDone,
                countTotal: meta.countTotal,
                indent: sm[1],
                order: current.subtasks.length,
                line: i,
                raw: lines[i]
            })
            current.endLine = i
            continue
        }
        if (clean.trim() !== "")
            current = null
    }
    for (const t of out)
        finalizeTask(t)
    return out
}

// the task line with its box flipped
function toggled(raw) {
    return raw.replace(/^- \[[ xX]\]/, m => m === "- [ ]" ? "- [x]" : "- [ ]")
}

// Replaces line `line` with `to`, or removes it when `to` is null. Returns
// null when that line no longer reads `raw`, meaning the file changed since it
// was parsed. Addressing by position keeps identical tasks on different days apart.
function edit(text, line, raw, to) {
    const lines = text.split("\n")
    if (lines[line] !== raw)
        return null
    if (to === null)
        lines.splice(line, 1)
    else
        lines[line] = to
    return lines.join("\n")
}

// Removes a parent task and all of its indented subtasks atomically.
function removeTask(text, item) {
    const lines = text.split("\n")
    if (lines[item.line] !== item.raw)
        return null
    const end = item.endLine >= item.line ? item.endLine : item.line
    if (Array.isArray(item.subtasks)) {
        for (const s of item.subtasks)
            if (lines[s.line] !== s.raw)
                return null
    }
    lines.splice(item.line, end - item.line + 1)
    return lines.join("\n")
}

// Formats a subtask raw line with a given done state and optional count progress.
function formatSubLine(raw, sub, nextDone, nextCount) {
    const cr = raw.endsWith("\r") ? "\r" : ""
    const clean = cr ? raw.slice(0, -1) : raw
    const m = clean.match(/^([ \t]+(?:-|\*|\d+\.)\s+\[)[ xX](\]\s+)(.*)$/)
    if (!m)
        return raw
    let body = m[3].trimEnd()
    if (sub.countKind === "sets" && sub.countTotal > 0) {
        body = body.replace(setsProgressRe, "")
        if (nextCount > 0 && nextCount <= sub.countTotal)
            body += " (" + nextCount + "/" + sub.countTotal + ")"
    } else if (sub.countKind === "ratio" && sub.countTotal > 0) {
        body = body.replace(trailingRatioRe, " " + nextCount + "/" + sub.countTotal)
    }
    return m[1] + (nextDone ? "x" : " ") + m[2] + body + cr
}

// Flips a subtask's checkbox (and syncs set/ratio count to total or 0).
function toggleSubtask(text, sub) {
    const nextDone = !sub.done
    const nextCount = sub.countTotal > 0 ? (nextDone ? sub.countTotal : 0) : 0
    return edit(text, sub.line, sub.raw, formatSubLine(sub.raw, sub, nextDone, nextCount))
}

// Steps a subtask's set/ratio counter by `delta` (+1 / -1), auto-checking when full.
function stepSubtask(text, sub, delta) {
    if (!sub || sub.countTotal <= 0)
        return toggleSubtask(text, sub)
    const nextCount = Math.max(0, Math.min(sub.countTotal, sub.countDone + delta))
    const nextDone = nextCount >= sub.countTotal
    return edit(text, sub.line, sub.raw, formatSubLine(sub.raw, sub, nextDone, nextCount))
}

// Appends a new indented subtask under `parentItem` (after its existing subtasks).
function addSubtask(text, parentItem, subTitle) {
    const clean = String(subTitle || "").trim()
    if (clean === "")
        return null
    const lines = text.split("\n")
    if (lines[parentItem.line] !== parentItem.raw)
        return null
    const cr = text.indexOf("\r\n") >= 0 ? "\r" : ""
    const at = (parentItem.endLine >= parentItem.line ? parentItem.endLine : parentItem.line) + 1
    lines.splice(at, 0, "  - [ ] " + clean + cr)
    return lines.join("\n")
}

// Swaps `parentItem.subtasks[index]` with `parentItem.subtasks[index + delta]` (-1 up, +1 down).
function moveSubtask(text, parentItem, index, delta) {
    const subs = parentItem && Array.isArray(parentItem.subtasks) ? parentItem.subtasks : []
    const other = index + delta
    if (index < 0 || index >= subs.length || other < 0 || other >= subs.length)
        return null
    const a = subs[index]
    const b = subs[other]
    const lines = text.split("\n")
    if (lines[a.line] !== a.raw || lines[b.line] !== b.raw)
        return null
    lines[a.line] = b.raw
    lines[b.line] = a.raw
    return lines.join("\n")
}

// Removes a single subtask line.
function removeSubtask(text, sub) {
    return edit(text, sub.line, sub.raw, null)
}

// minutes as "45m" or "1h05m"
function fmtSpent(minutes) {
    const h = Math.floor(minutes / 60)
    const m = minutes % 60
    return h > 0 ? h + "h" + String(m).padStart(2, "0") + "m" : m + "m"
}

// the task line with its time spent set to `minutes`: the ~ token is replaced
// where it stands, or added at the end when there is none
function withSpent(raw, minutes) {
    const trail = raw.match(/\s*$/)[0]
    const s = raw.slice(0, raw.length - trail.length)
    let t = s
    for (;;) {
        const p = peel(t)
        if (p === null)
            break
        if (p.kind === "spent")
            return s.slice(0, p.index) + " ~" + fmtSpent(minutes) + s.slice(t.length) + trail
        t = t.slice(0, p.index)
    }
    return s + " ~" + fmtSpent(minutes) + trail
}

// What is left to do by `today`: open tasks due today or overdue, overdue first
// (oldest day first). Within a day the ones with an hour come first, earliest
// first, then the rest with p1 before p2 before p3 and unprioritised last, then
// file order. Returns the same objects parse() gave, so they can still be edited.
function upcoming(items, today) {
    const rank = t => (t.priority === 0 ? 4 : t.priority)
    return items
        .filter(t => !t.done && t.due !== "" && t.due <= today)
        .sort((a, b) => {
            const aLate = a.due < today, bLate = b.due < today
            if (aLate !== bLate)
                return aLate ? -1 : 1
            if (a.due !== b.due)
                return a.due < b.due ? -1 : 1
            if (a.time !== b.time) {
                if (a.time === "" || b.time === "")
                    return a.time === "" ? 1 : -1
                return a.time < b.time ? -1 : 1
            }
            return (rank(a) - rank(b)) || (a.line - b.line)
        })
}

// Adds task lines under the "## due" heading, after the day's last line, or in a
// new section at the end of the file when the day has none. Existing lines are
// left as they are; new ones follow the file's line endings.
function add(text, due, taskLines) {
    const cr = text.indexOf("\r\n") >= 0 ? "\r" : ""
    const lines = text === "" ? [] : text.split("\n")
    const fresh = taskLines.map(l => l + cr)
    let at = -1
    for (let i = 0; i < lines.length; i++) {
        const h = lines[i].match(dateRe)
        if (h && h[1] === due) {
            at = i
            break
        }
    }
    if (at < 0) {
        while (lines.length > 0 && lines[lines.length - 1].trim() === "")
            lines.pop()
        if (lines.length > 0)
            lines.push(cr)
        lines.push("## " + due + cr)
        for (const l of fresh)
            lines.push(l)
        lines.push("")
        return lines.join("\n")
    }
    let end = at + 1
    while (end < lines.length && !headingRe.test(lines[end]))
        end++
    // after the last line with something on it, so blank lines between days stay
    while (end > at + 1 && lines[end - 1].trim() === "")
        end--
    lines.splice.apply(lines, [end, 0].concat(fresh))
    return lines.join("\n")
}
