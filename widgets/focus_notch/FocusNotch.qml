import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Notifications
import Quickshell.Services.Pipewire
import Quickshell.Services.Mpris
import "../../services"
import "../../services/data"
import "../notch"
import "../bar/media"
import "../bar"

// The focus notch: the bar's center pill grows into the task timer and, on a
// click, into a panel with a row of page buttons along the top. Hover the pill
// and it widens into a strip. With a task in focus the strip shows it, the time
// spent on it so far (or, for a block of the schedule, what is left of it and
// when it ends), and pause and done. With nothing in focus it shows the clock,
// the date, the now-playing track and the workspaces. Click the strip (or run
// `qs ipc call focusnotch toggle`) and it opens further. A header switches between
// Home, Work, Ports and Usage; Work holds the Day, Week and Focus pages, and a small
// switch on a row under the tabs picks between them:
//   Home   the now-playing card on the left, and the day on the right: the date,
//          what is on now and what comes next. The card's two buttons next to the
//          transport switch it to the playing sources, or to the audio output.
//   Day    what is left to do: todo.md's tasks together with today's blocks from
//          schedule.md. A click puts a row in focus (it does not tick it), the
//          check on a hovered row ticks it, and the box at the bottom adds a task
//          to today, typed the way todo.md has it.
//   Week   the schedule's grid, with today and the block that is on now marked.
//   Focus  the task in hand: its timer, pause, stop and done, and the time tracked today.
//   Ports  what is listening on this machine, and which of it the network can reach.
//   Usage  time per app for today, this week or this month, charted by hour or by day.
//   Buds   the battery of the Galaxy Buds, left, right and case, and how they are worn.
//   Tray   favourite files as a carousel: a search, a click opens one with xdg-open, and a
//          file dropped on the page is kept. Kept apart from the queue of the Share page.
// The strip closes when the pointer leaves it; the open panel closes on Escape
// or a click outside.
Item {
    id: root

    // hosted by the origin bar's window, like the pickers, so it grows out of the pill
    visible: false

    // the whole screen, as the bar's window is
    anchors.fill: parent
    onTChanged: if (morph.running && morph.to === 0 && t <= 0) visible = false

    // the strip and the open panel hold the keys (the bar's window takes them while this
    // item is shown); the bar's mask reads this to take input only on the card, or on the
    // band around it while the panel is open, to catch a click outside
    readonly property Item maskItem: root.stage === "open" ? catcher : card

    // ── Geometry ───────────────────────────────────────────────────────────
    readonly property int hoverW: 560
    readonly property int hoverH: 88
    readonly property int openW: 580
    readonly property int openH: 260
    // "" closed, "hover" the strip, "open" the full panel
    property string stage: ""
    // the open panel's page: "home", "day", "week", "focus", "ports", "usage", "share", "buds" or
    // "tray", remembered across openings
    // a page the settings turn off is not shown; the first one that is on takes its place
    readonly property string tab: FocusNotchState.pageOn(FocusNotchState.page) ? FocusNotchState.page : (pages[0] ?? "home")
    readonly property var pages: ["home", "day", "week", "focus", "ports", "usage", "share", "buds", "tray", "record"].filter(FocusNotchState.pageOn)
    // the strip's tabs, minus the pages the settings turn off
    readonly property var tabList: [{ key: "home", glyph: "󰋜", name: "Home" },
                                    { key: "work", glyph: "󰸗", name: "Work" },
                                    { key: "ports", glyph: "󰈀", name: "Ports" },
                                    { key: "usage", glyph: "󰄧", name: "Usage" },
                                    { key: "share", glyph: "󰈔", name: "Share" },
                                    { key: "buds", glyph: "󰋋", name: "Buds" },
                                    { key: "tray", glyph: "󰉋", name: "Tray" },
                                    { key: "record", glyph: "󰑊", name: "Record" }].filter(t => FocusNotchState.pageOn(t.key))
    readonly property int pageIndex: Math.max(0, pages.indexOf(tab))
    // Work is Day or Week; the Work tab returns to the one last shown
    property string lastWork: "day"
    readonly property bool onWork: tab === "day" || tab === "week" || tab === "focus"
    // reads `tab` itself and not `onWork`: this handler can run before onWork has been
    // re-evaluated, and then leaving Work for Home would store "home" as the Work page
    onTabChanged: if (tab === "day" || tab === "week" || tab === "focus") lastWork = tab
    // Steps across subpages on both Work (Day/Week/Focus) and Usage (Day/Week/Month),
    // wrapping cleanly across top-level tabs at either boundary.
    function stepPage(delta) {
        if (tab === "usage" && usagePage.stepPeriod(delta))
            return
        const n = pages.length
        const target = pages[(pageIndex + delta + n) % n]
        if (target === "usage")
            usagePage.setPeriodIndex(delta < 0 ? usagePage.periodTabs.length - 1 : 0)
        FocusNotchState.setPage(target)
    }
    // pages hand focus back through these: the Day page's add box, and the panel's keys
    function focusDayInput() { dayPage.focusInput() }
    function focusKeys() { keyHost.forceActiveFocus() }

    // the header's now-playing chip reads this; the Home page has its own copy of the state
    MediaState { id: media; active: root.visible }
    // ss only runs while the Ports page is on screen
    Binding {
        target: Ports
        property: "watching"
        value: root.stage === "open" && root.tab === "ports"
    }
    // GalaxyBudsClient only runs while the Buds page is on screen
    Binding {
        target: Buds
        property: "watching"
        value: root.stage === "open" && root.tab === "buds"
    }
    // Recent recordings list refreshes lazily while the Record page is on screen
    Binding {
        target: Recorder
        property: "watching"
        value: root.stage === "open" && root.tab === "record"
    }
    onStageChanged: if (stage === "open") keyHost.forceActiveFocus()
    // 0 = the bar pill, 1 = the strip; 0 = the strip, 1 = the full panel
    // one morph, as the other panels have: 0 = the pill, 1 = the hover strip, 2 = the full panel.
    // grow is the first half and expand the second; both clamp, so the elastic overshoot stays in range
    property real t: 0
    // a close from the open panel shrinks the card straight to the pill: t would pass the strip size
    property bool shrinking: false
    property real shrinkP: 0
    readonly property int hoverMs: PillState.morphMs * 2
    readonly property real grow: Math.min(1, Math.max(0, t))
    readonly property real expand: Math.min(1, Math.max(0, t - 1))
    // a fresh opening owes its sound until the strip has fully opened (see chime)
    property bool chimeDue: false
    // the card the previous panel gave up; the panel grows from it instead of from the strip
    property real takeW: 0
    property real takeH: 0

    // ── Data ───────────────────────────────────────────────────────────────
    // what is left to do: overdue and today's tasks from todo.md, together with
    // the blocks of today's schedule that have no task yet (see Schedule)
    readonly property var rows: Schedule.agenda
    readonly property bool focusOn: TaskFocus.active
    // what the strip and the focus card offer with nothing in focus
    readonly property var nextRow: {
        let best = null
        let bestGap = Infinity
        for (const r of rows) {
            if (TaskFocus.sameTask(r))
                continue
            const gap = r.late ? -1 : r.time === "" ? 100000 : Math.abs(minutesOf(r.time) - Schedule.nowMin)
            if (gap < bestGap) {
                bestGap = gap
                best = r
            }
        }
        return best
    }
    function minutesOf(hhmm) {
        const p = hhmm.split(":")
        return parseInt(p[0]) * 60 + parseInt(p[1])
    }
    readonly property int elapsedMin: Math.floor(TaskFocus.elapsedMs / 60000)
    // the ring goes round once an hour
    readonly property real ringFraction: focusOn ? (TaskFocus.elapsedMs % 3600000) / 3600000 : 0
    readonly property string ringLabel: !focusOn ? "" : elapsedMin < 60 ? String(elapsedMin) : Math.floor(elapsedMin / 60) + "h"
    readonly property color tint: TaskFocus.paused ? Theme.disabled : Theme.accent
    readonly property string stripLabel: !focusOn ? "Nothing in focus" : TaskFocus.paused ? "Paused" : "Focus"
    readonly property string clockText: fmtClock(TaskFocus.elapsedMs)
    // time banked on the task before this run, plus this run
    readonly property double totalMs: (TaskFocus.item ? TaskFocus.item.spent * 60000 : 0) + TaskFocus.elapsedMs
    readonly property int totalMin: Math.floor(totalMs / 60000)
    readonly property string totalText: fmtMin(totalMin)
    // The minutes the schedule planned for the task in focus: 0 when it is not
    // a block of the schedule, and then the strip counts up instead of down.
    readonly property int plannedMin: {
    if (!focusOn) return 0;
    // Check if the focused task has an explicit estimate (e.g. from =45m), otherwise check schedule
    if (TaskFocus.item && TaskFocus.item.estimate > 0)
        return TaskFocus.item.estimate;
    return Schedule.minutesFor(TaskFocus.title);
    }
    readonly property double leftMs: plannedMin * 60000 - totalMs
    readonly property real planFraction: plannedMin > 0 ? Math.min(1, totalMs / (plannedMin * 60000)) : 0
    // the strip's time line; the end time only means something while the clock runs
    readonly property string timeText: {
        if (!focusOn)
            return ""
        if (plannedMin <= 0)
            return clockText + "  ·  total " + totalText
        if (leftMs <= 0)
            return fmtMin(Math.ceil(-leftMs / 60000)) + " over"
        return fmtClock(leftMs) + " left" + (TaskFocus.running
            ? "  ·  ends " + Qt.formatTime(new Date(TaskFocus.now + leftMs), UserSettings.clockFormat) : "")
    }
    readonly property var focusSubtasks: TaskFocus.item && Array.isArray(TaskFocus.item.subtasks) ? TaskFocus.item.subtasks : []
    readonly property int focusSubTotal: focusSubtasks.length
    readonly property int focusSubDone: TaskFocus.item ? (TaskFocus.item.subDone || 0) : 0
    readonly property real focusSubProgress: TaskFocus.item ? (TaskFocus.item.subProgress || 0) : 0
    readonly property var focusNextSub: focusSubtasks.find(s => !s.done) ?? null

    readonly property string nextText: {
        if (focusOn && focusSubTotal > 0) {
            if (focusNextSub)
                return focusSubDone + "/" + focusSubTotal + "  ·  " + (focusNextSub.order + 1) + ". " + focusNextSub.displayTitle
            return focusSubDone + "/" + focusSubTotal + " steps done"
        }
        return nextRow !== null
            ? "Next: " + nextRow.title + (nextRow.time !== "" && !nextRow.late ? "  " + nextRow.time : "")
            : "Nothing else today"
    }
    // The time tracked: tasks due today with time on them (and the one in focus,
    // live), against the minutes the schedule planned for them, and the total for
    // today and for this week, Monday to Sunday like the Usage page. The
    // time sits on the day the task is due, so work on an overdue task counts there.
    readonly property var tracked: {
        const monday = Todo.addDays(Todo.today, -((Todo.toDate(Todo.today).getDay() + 6) % 7))
        const sunday = Todo.addDays(monday, 6)
        const out = []
        let today = 0
        let week = 0
        for (const t of Todo.items) {
            const on = TaskFocus.sameTask(t)
            const spent = t.spent + (on ? elapsedMin : 0)
            if (t.due >= monday && t.due <= sunday)
                week += spent
            if (t.due !== Todo.today)
                continue
            today += spent
            if (spent > 0 || on)
                out.push({ title: t.title, spent: spent, planned: Schedule.minutesFor(t.title),
                           done: t.done, focused: on })
        }
        out.sort((a, b) => b.spent - a.spent)
        return { rows: out, today: today, week: week }
    }

    // Free time: what is left before bedtime (the `bed` key of the [sleep] table) once the
    // open rows are done. A block of the schedule counts what is left of its length after
    // the time spent on it; a block that has run over counts nothing, so it never makes
    // the total negative. No bedtime, or past it, and there is nothing to show.
    readonly property int bedMin: SleepReminder.bedAt !== "" ? minutesOf(SleepReminder.bedAt) : -1
    readonly property int plannedLeftMin: {
        let sum = 0
        for (const r of rows) {
            if (r.end < 0)
                continue
            const spent = (r.task ? r.task.spent : 0) + (TaskFocus.sameTask(r) ? elapsedMin : 0)
            sum += Math.max(0, r.end - r.start - spent)
        }
        return sum
    }
    readonly property string freeText: {
        if (bedMin < 0 || Schedule.nowMin >= bedMin)
            return ""
        const m = bedMin - Schedule.nowMin - plannedLeftMin
        return m <= 0 ? "no time free" : fmtHours(m) + " free"
    }
    readonly property string leftText: rows.length + " left" + (freeText !== "" ? "  ·  " + freeText : "")

    function fmtHours(m) {
        const h = Math.floor(m / 60)
        return h > 0 ? h + " h" + (m % 60 > 0 ? " " + m % 60 + " m" : "") : m + " m"
    }

    // A colour of its own for a row without a priority: the hue comes from the title, so
    // it stays the same from one refresh to the next, with the accent's saturation and lightness.
    function titleTint(title) {
        let h = 0
        for (let i = 0; i < title.length; i++)
            h = (h * 31 + title.charCodeAt(i)) % 360
        return Qt.hsla(h / 360, Theme.accent.hslSaturation, Theme.accent.hslLightness, 1)
    }

    function fmtClock(ms) {
        const secs = Math.floor(ms / 1000)
        const h = Math.floor(secs / 3600)
        const m = Math.floor(secs / 60) % 60
        const s = secs % 60
        const mm = String(m).padStart(2, "0")
        const ss = String(s).padStart(2, "0")
        return h > 0 ? h + ":" + mm + ":" + ss : mm + ":" + ss
    }

    function fmtMin(m) {
        const h = Math.floor(m / 60)
        return h > 0 ? h + "h" + String(m % 60).padStart(2, "0") + "m" : m + "m"
    }

    // the right-hand label of a row: the hour for today's, the date for overdue
// the right-hand label of a row: the hour for today's, the date for overdue, or the estimate if no time is set
    function whenText(r) {
        if (r.late) 
            return Qt.formatDate(Todo.toDate(r.due), "d MMM")
        if (r.time !== "") 
            return r.time
        // Fall back to showing the task's estimate/duration if it exists
        const est = r.task && r.task.estimate > 0 ? r.task.estimate : Schedule.minutesFor(r.title)
        return est > 0 ? fmtMin(est) : ""
    }

    // ensures a row (task or unmaterialized schedule slot) exists in todo.md and returns its task
    function ensureTask(r) {
        if (r.task)
            return r.task
        return Todo.materialize(r, false, Schedule.subtasksFor(r.title))
    }

    // subtask summary for a row (materialized task, or preview from schedule.md ## Subtasks)
    function rowSubInfo(r) {
        if (r.task && r.task.subTotal > 0)
            return { done: r.task.subDone, total: r.task.subTotal, progress: r.task.subProgress, template: false }
        if (r.kind === "slot") {
            const tmpl = Schedule.subtasksFor(r.title)
            if (tmpl.length > 0)
                return { done: 0, total: tmpl.length, progress: 0, template: true }
        }
        return { done: 0, total: 0, progress: 0, template: false }
    }

    // starts timing a row; a block of the schedule becomes a task first (with any template subtasks)
    function focusRow(r) {
        if (r.kind === "slot")
            Todo.materialize(r, false, Schedule.subtasksFor(r.title))
        TaskFocus.focus(r)
    }

    // A task clears once half its expected time is spent OR half its subtasks/sets are done.
    // Expected time is the =estimate typed on the task, else the length of its schedule block;
    // a task with neither clears at any time.
    function clearableAt(planned, spentMin, subTotal, subProgress) {
        if (subTotal > 0 && subProgress >= 0.5)
            return true
        return planned === 0 || spentMin >= planned / 2
    }

    // time spent on a row, including the live run when it is the task in focus
    function rowSpentMin(r) {
        return (r.task ? r.task.spent : 0) + (TaskFocus.sameTask(r) ? TaskFocus.elapsedMs / 60000 : 0)
    }

    function rowClearable(r) {
        const planned = r.task && r.task.estimate > 0 ? r.task.estimate : Schedule.minutesFor(r.title)
        const subTotal = r.task ? (r.task.subTotal || 0) : 0
        const subProgress = r.task ? (r.task.subProgress || 0) : 0
        return clearableAt(planned, rowSpentMin(r), subTotal, subProgress)
    }

    readonly property bool focusClearable: focusOn && clearableAt(
        TaskFocus.item && TaskFocus.item.estimate > 0 ? TaskFocus.item.estimate : Schedule.minutesFor(TaskFocus.title),
        (TaskFocus.item ? TaskFocus.item.spent : 0) + TaskFocus.elapsedMs / 60000,
        focusSubTotal,
        focusSubProgress)

    // ticks a row; a block of the schedule is added to the file already ticked
    function tickRow(r) {
        if (!rowClearable(r))
            return
        if (r.kind === "slot")
            Todo.materialize(r, true, Schedule.subtasksFor(r.title))
        else
            Todo.toggle(r.task)
    }

    // ── Open / close ───────────────────────────────────────────────────────
    // the pill is free, or still ours while the strip closes, so a reopen is not held back
    readonly property bool canTake: (PillState.owner === "" || PillState.owner === "focus")
        && !Overview.open && !FocusMode.active && FocusNotchState.available

    // The open sound plays when the strip reaches full size for its stage, not when it starts,
    // so a pointer that leaves early makes no sound: a stopped animation never finishes.
    function chime() {
        if (chimeDue && stage !== "" && t >= (stage === "hover" ? 0.999 : 1.999)) {
            chimeDue = false
            Sounds.play("open-notch")
        }
    }

    function goTo(target) {
        morph.stop()
        morph.from = root.t
        morph.to = target
        morph.start()
    }

    // A hovered strip closes when the pointer leaves it after having been in it, or after a
    // moment when the pointer never reaches it (an accidental hover over the pill). A new
    // surface gets no pointer until it moves, so a leave before any entry is not a leave.
    property bool stripEntered: false
    Timer {
        id: hoverLeave
        interval: 120
        onTriggered: if (root.stage === "hover" && !cardHover.hovered) root.close()
    }
    Timer {
        id: hoverIdle
        interval: 1200
        onTriggered: if (root.stage === "hover" && !root.stripEntered) root.close()
    }
    // a pointer that only crosses the pill does not open the strip: it has to stay for a moment
    Timer {
        id: hoverDwell
        interval: 100
        onTriggered: if (FocusNotchState.pillHovered && root.stage === "" && root.canTake && !PillState.returning) root.show("hover")
    }

    function show(next) {
        if (!PillState.claim("focus"))
            return
        shrinkAnim.stop()
        shrinking = false
        // only a fresh open chimes, and only once it has fully opened (see chime)
        if (stage === "")
            chimeDue = true
        stripEntered = cardHover.hovered
        hoverIdle.stop()
        hoverLeave.stop()
        if (next === "hover")
            hoverIdle.restart()
        // a card the previous panel gave up: grow from it, with the strip kept hidden
        const from = PillState.takeOver()
        takeW = from.taken ? from.w : 0
        takeH = from.taken ? from.h : 0
        // taken over from another panel, the card starts at the size of the strip it would show
        // (an open takes over at the strip's size, a hover at the pill's), so nothing jumps
        if (from.taken)
            t = next === "open" ? 1 : 0
        // the strip's clock fades in on open
        if (!focusOn)
            fadeIn.restart()
        visible = true
        stage = next
        goTo(next === "open" ? 2 : 1)
    }

    // another panel took the pill: hand this card over and step aside at once
    function giveWay() {
        PillState.takeoverW = card.width
        PillState.takeoverH = card.height
        takeW = 0
        takeH = 0
        morph.stop()
        shrinkAnim.stop()
        shrinking = false
        t = 0
        chimeDue = false
        stage = ""
        FocusNotchState.openRequested = false
        hoverIdle.stop()
        hoverLeave.stop()
        visible = false
    }

    function close() {
        if (stage === "")
            return
            
        if (stage === "open") {
            Sounds.play("close-notch")
            const from = Math.max(0, Math.min(1, (card.width - PillState.pillWidth) / (openW - PillState.pillWidth)))
            shrinkAnim.stop()
            shrinkP = from
            shrinking = true
            shrinkAnim.from = from
            shrinkAnim.to = 0
            shrinkAnim.start()
        }
            
        chimeDue = false
        stage = ""
        FocusNotchState.openRequested = false
        hoverIdle.stop()
        hoverLeave.stop()
        
        if (PillState.owner === "focus")
            PillState.returning = true

        fadeIn.stop()
        if (!focusOn)
            fadeOut.restart()

        // Keep these 0 so it collapses correctly through the strip size
        takeW = 0
        takeH = 0

        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
    }

    // the open panel's size on a close, eased with the morph so both end at the pill together
    NumberAnimation {
        id: shrinkAnim
        target: root
        property: "shrinkP"
        duration: PillState.closeMs
        easing.type: PillState.closeEase
    }

    // the same morph as the other panels: elastic on open, shorter OutCubic on close
    NumberAnimation {
        id: morph
        target: root
        property: "t"
        duration: to > 0.5 ? (root.stage === "hover" ? root.hoverMs : PillState.morphMs) : PillState.closeMs
        easing.type: to > 0.5 ? PillState.openEase : PillState.closeEase
        easing.period: PillState.easePeriod
        onFinished: {
            root.chime()
            if (root.t < 0.5) {
                root.visible = false
                if (PillState.owner === "focus")
                    PillState.owner = ""
            }
        }
    }


    Connections {
        target: FocusNotchState
        function onPillHoveredChanged() {
            if (FocusNotchState.pillHovered) {
                // not while the strip is shrinking back into the pill, or the close morph is cut short
                if (root.stage === "" && root.canTake && !PillState.returning)
                    hoverDwell.restart()
                return
            }
            // leaving the pill before the strip is open: it retreats, unless the pointer went into it
            hoverDwell.stop()
            if (root.stage === "hover")
                hoverLeave.restart()
        }
        function onOpenRequestedChanged() {
            // the notch is off or has no page on: a request to open it is dropped
            if (FocusNotchState.openRequested && !FocusNotchState.available) {
                FocusNotchState.openRequested = false
            } else if (FocusNotchState.openRequested) {
                // asked by name, it also takes over from the control drawer
                if (root.stage !== "open" && (root.canTake || root.stage === "hover"
                        || PillState.owner === "drawer"))
                    root.show("open")
                // refused (another panel or the overview has the pill): drop the request,
                // or the next toggle only undoes it
                if (root.stage === "")
                    FocusNotchState.openRequested = false
            } else if (root.stage !== "") {
                root.close()
            }
        }
    }

    // another panel took the pill, so this one gives way
    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "focus" && root.stage !== "") {
                // a panel took the pill: hand our card over, or shrink back when nothing did
                if (PillState.handsOver("focus")) root.giveWay()
                else root.close()
            }
        }
    }

    // the bar modules the catcher leaves alone, set by the bar: a click on one of them reaches it
    // instead of closing the panel, so they stay usable while it is open
    property var holes: []

    // a click anywhere outside the card closes the open panel; the card sits above it
    MouseArea {
        id: catcher
        anchors.fill: parent
        onClicked: root.close()
        containmentMask: QtObject {
            function contains(point: point): bool {
                for (let i = 0; i < root.holes.length; i++) {
                    const h = root.holes[i]
                    const at = h.mapFromItem(catcher, point.x, point.y)
                    if (at.x >= 0 && at.y >= 0 && at.x < h.width && at.y < h.height)
                        return false
                }
                return true
            }
        }
    }

    Notch {
        glow: true
        highlight: true
        shadow: true
        floating: UserSettings.filledBar
        bodyWidth: card.width
        // the band grows with the card, so it is nothing at the pill (no block under it) and full once open
        bodyHeight: card.height + (UserSettings.filledBar ? 0 : 18 * root.grow)
        x: card.x - bodyX
        y: card.y
        // Unified base fill matching the bar and floating panels.
        fillColor: Qt.alpha(Theme.notchBg, Theme.barAlpha)
    }

    // the side islands give way to the card's width
    Binding {
        target: PillState
        property: "cardWidth"
        value: card.width
        when: PillState.owner === "focus"
    }

    Rectangle {
        id: card

        // grow overshoots past 1 and dips below 0 on the way; the strip never draws below the pill
        readonly property real stripW: PillState.pillWidth + (root.hoverW - PillState.pillWidth) * Math.max(0, root.grow)
        readonly property real stripH: PillState.pillHeight + (root.hoverH - PillState.pillHeight) * Math.max(0, root.grow)

        readonly property real startW: root.takeW > 0 ? root.takeW : stripW
        readonly property real startH: root.takeH > 0 ? root.takeH : stripH

        width: root.shrinking
            ? PillState.pillWidth + (root.openW - PillState.pillWidth) * Math.max(0, root.shrinkP)
            : startW + (root.openW - startW) * Math.max(0, root.expand)
        height: root.shrinking
            ? PillState.pillHeight + (root.openH - PillState.pillHeight) * Math.max(0, root.shrinkP)
            : startH + (root.openH - startH) * Math.max(0, root.expand)
        x: Math.round((root.width - width) / 2)
        // In filled-bar style, float cleanly clear of the bar strip so there is no overlapping seam line.
        y: UserSettings.filledBar
            ? (UserSettings.atBottom
                ? root.height - (Theme.effectiveBarHeight + UserSettings.barGap + 8) - height
                : Theme.effectiveBarHeight + UserSettings.barGap + 8)
            : PillState.cardY(height, root.height)
        color: "transparent"
        // open at full size the card holds its content, so the shadow below it can show
        clip: root.expand < 1

        HoverHandler {
            id: cardHover
            onHoveredChanged: {
                if (hovered) {
                    root.stripEntered = true
                    hoverIdle.stop()
                    hoverLeave.stop()
                } else if (root.stage === "hover") {
                    hoverLeave.restart()
                }
            }
        }

        // a click on the hovered strip opens the panel; one on the open panel stays on it
        MouseArea {
            anchors.fill: parent
            onClicked: if (root.stage === "hover") root.show("open")
        }

        // wheel over the strip steps the page; summed so a touchpad does not skip pages
        WheelHandler {
            enabled: root.stage === "hover"
            property real sum: 0
            onWheel: event => {
                sum += event.angleDelta.y
                if (Math.abs(sum) < 120)
                    return
                root.stepPage(sum < 0 ? 1 : -1)
                sum = 0
            }
        }

        Item {
            id: keyHost
            anchors.fill: parent
            focus: true
            Keys.onEscapePressed: {
                if (root.tab === "home" && homePage.leaveSubView())
                    return
                root.close()
            }
            // Left, Right, Up, Down, Enter, X and S are the tray's, on its page; Tab and Shift+Tab move between pages
            Keys.onLeftPressed: event => {
                if (root.tab === "tray") {
                    trayPage.stepBy(-1)
                    event.accepted = true
                } else if ((root.tab === "home" && homePage.handleKey(event))
                        || (root.tab === "day" && dayPage.handleKey(event))) {
                    event.accepted = true
                }
            }
            Keys.onRightPressed: event => {
                if (root.tab === "tray") {
                    trayPage.stepBy(1)
                    event.accepted = true
                } else if ((root.tab === "home" && homePage.handleKey(event))
                        || (root.tab === "day" && dayPage.handleKey(event))) {
                    event.accepted = true
                }
            }
            Keys.onReturnPressed: event => {
                if (root.tab === "tray") {
                    trayPage.openCurrent()
                    event.accepted = true
                } else if ((root.tab === "home" && homePage.handleKey(event))
                        || (root.tab === "day" && dayPage.handleKey(event))
                        || (root.tab === "focus" && focusPage.handleKey(event))
                        || (root.tab === "ports" && portsPage.handleKey(event))
                        || (root.tab === "record" && recordPage.handleKey(event))) {
                    event.accepted = true
                }
            }
            // X takes the centre favourite off the tray, S cycles its sort, Backspace goes up a
            // folder, Home and End jump to the ends; typing in the search box never reaches here.
            // On Work and Usage, 1/2/3 jump directly to the 1st/2nd/3rd subpage.
            Keys.onPressed: event => {
                if (event.modifiers === Qt.NoModifier
                        && (event.key === Qt.Key_1 || event.key === Qt.Key_2 || event.key === Qt.Key_3)) {
                    const idx = event.key - Qt.Key_1
                    if (root.onWork) {
                        const workPages = ["day", "week", "focus"]
                        FocusNotchState.setPage(workPages[idx])
                        event.accepted = true
                        return
                    }
                    if (root.tab === "usage") {
                        usagePage.setPeriodIndex(idx)
                        event.accepted = true
                        return
                    }
                }
                if ((root.tab === "home" || root.tab === "day")
                        && (event.modifiers === Qt.NoModifier || event.modifiers === Qt.ShiftModifier)
                        && (root.tab === "home" ? homePage.handleKey(event) : dayPage.handleKey(event))) {
                    event.accepted = true
                    return
                }
                if (event.modifiers === Qt.NoModifier) {
                    if ((root.tab === "focus" && focusPage.handleKey(event))
                            || (root.tab === "ports" && portsPage.handleKey(event))
                            || (root.tab === "record" && recordPage.handleKey(event))) {
                        event.accepted = true
                        return
                    }
                }
                if (root.tab !== "tray" || event.modifiers !== Qt.NoModifier)
                    return
                if (event.key === Qt.Key_Backspace) {
                    trayPage.up()
                    event.accepted = true
                } else if (event.key === Qt.Key_Home) {
                    trayPage.stepTo(0)
                    event.accepted = true
                } else if (event.key === Qt.Key_End) {
                    trayPage.stepTo(trayPage.shown.length - 1)
                    event.accepted = true
                } else if (event.key === Qt.Key_X) {
                    trayPage.removeCurrent()
                    event.accepted = true
                } else if (event.key === Qt.Key_S) {
                    trayPage.cycleSort()
                    event.accepted = true
                // "/" or a printable key opens the search; control keys (Enter, Escape, Tab) have no printable text
                } else if (event.text.length === 1 && event.text >= " " && event.text !== "\x7f") {
                    trayPage.startSearch(event.key === Qt.Key_Slash ? "" : event.text)
                    event.accepted = true
                }
            }
            Keys.onUpPressed: event => {
                if (root.tab === "tray") {
                    trayPage.up()
                    event.accepted = true
                } else if ((root.tab === "home" && homePage.handleKey(event))
                        || (root.tab === "day" && dayPage.handleKey(event))
                        || (root.tab === "ports" && portsPage.handleKey(event))
                        || (root.tab === "record" && recordPage.handleKey(event))) {
                    event.accepted = true
                }
            }
            Keys.onDownPressed: event => {
                if (root.tab === "tray") {
                    trayPage.enterCurrent()
                    event.accepted = true
                } else if ((root.tab === "home" && homePage.handleKey(event))
                        || (root.tab === "day" && dayPage.handleKey(event))
                        || (root.tab === "ports" && portsPage.handleKey(event))
                        || (root.tab === "record" && recordPage.handleKey(event))) {
                    event.accepted = true
                }
            }
            Keys.onTabPressed: event => {
                root.stepPage(1)
                event.accepted = true
            }
            Keys.onBacktabPressed: event => {
                root.stepPage(-1)
                event.accepted = true
            }
        }

        // ── The strip ──────────────────────────────────────────────────────
        Item {
            id: strip
            width: root.hoverW
            height: root.hoverH
            x: (card.width - width) / 2
            opacity: root.grow * Math.max(0, 1 - root.expand * 2) * (root.focusOn ? 1 : 0)
            visible: opacity > 0

            Row {
                anchors.fill: parent
                anchors.leftMargin: 18
                anchors.rightMargin: 18
                spacing: 14

                Ring {
                    anchors.verticalCenter: parent.verticalCenter
                    fraction: root.ringFraction
                    label: root.ringLabel
                    tint: root.tint
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: strip.width - 36 - 48 - 14 - 14 - buttons.width
                    spacing: 4

                    Row {
                        spacing: 6

                        Text {
                            text: root.stripLabel
                            color: Qt.alpha(Theme.fg, 0.55)
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                        }
                        // live dot: lit while the clock runs, grey while it is paused
                        Rectangle {
                            visible: root.focusOn
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6
                            height: 6
                            radius: Theme.r(3)
                            color: TaskFocus.running ? Theme.green : Theme.disabled
                        }
                    }
                    Text {
                        width: parent.width
                        text: root.focusOn ? TaskFocus.title : root.nextRow !== null ? root.nextRow.title : "Nothing left today"
                        color: Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(14)
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    // progress through planned time or subtasks
                    Rectangle {
                        visible: root.plannedMin > 0 || root.focusSubTotal > 0
                        width: parent.width
                        height: 3
                        radius: Theme.r(1.5)
                        color: Qt.alpha(Theme.fg, 0.15)

                        Rectangle {
                            width: parent.width * (root.focusSubTotal > 0 && root.plannedMin <= 0
                                ? root.focusSubProgress
                                : root.focusSubTotal > 0 ? Math.max(root.planFraction, root.focusSubProgress)
                                : root.planFraction)
                            height: parent.height
                            radius: parent.radius
                            color: root.tint
                        }
                    }
                    Item {
                        width: parent.width
                        height: 14

                        Text {
                            id: spentLine
                            anchors.left: parent.left
                            text: root.timeText
                            color: Qt.alpha(Theme.fg, 0.5)
                            font.family: Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(11)
                            font.features: ({ "tnum": 1 })
                        }
                        Text {
                            anchors.right: parent.right
                            anchors.left: root.focusOn ? spentLine.right : parent.left
                            anchors.leftMargin: root.focusOn ? 12 : 0
                            horizontalAlignment: root.focusOn ? Text.AlignRight : Text.AlignLeft
                            text: root.focusOn ? root.nextText : root.nextRow !== null ? root.whenText(root.nextRow) : ""
                            color: Qt.alpha(Theme.fg, 0.5)
                            font.family: root.focusOn ? Theme.fontFamilySans : Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(11)
                            elide: Text.ElideRight
                        }
                    }
                }

                Row {
                    id: buttons
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    IconButton {
                        visible: root.focusOn
                        glyph: TaskFocus.running ? "󰏤" : "󰐊"
                        Accessible.name: TaskFocus.running ? "Pause" : "Resume"
                        onClicked: TaskFocus.toggle()
                    }
                    IconButton {
                        visible: root.focusClearable
                        glyph: "󰄬"
                        main: true
                        Accessible.name: "Done"
                        onClicked: TaskFocus.complete()
                    }
                }
            }
        }

        // ── The idle strip: shown on hover while nothing is in focus ───────
        Item {
            id: idleStrip
            anchors.horizontalCenter: parent.horizontalCenter
            width: root.hoverW
            height: root.hoverH + 10
            x: (card.width - width) / 2
            opacity: root.grow * Math.max(0, 1 - root.expand * 2) * (root.focusOn ? 0 : 1)
            visible: opacity > 0

            // the clock ticks on the minute, not every second: no polling
            SystemClock {
                id: idleClock
                precision: SystemClock.Minutes
            }
            // the same MPRIS state the bar's media wave and the Home page read
            // only the title, artist and art show, so the position tick stays off
            MediaState { id: idleMedia; active: false }

            Column {
                anchors.left: parent.left
                anchors.leftMargin: 22
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                opacity: root.clockShown

                Text {
                    text: Qt.formatDateTime(idleClock.date, UserSettings.clockFormat)
                    color: Theme.fg
                    // SF Rounded bold, as the bar's and the lock's clock, so the two read as one clock
                    font.family: Theme.fontFamilyRounded
                    font.pixelSize: Theme.fs(34)
                    font.bold: true
                }
                Text {
                    text: Qt.formatDate(idleClock.date, "dddd, MMMM d")
                    color: Qt.alpha(Theme.fg, 0.55)
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                }
            }

            Row {
                id: idleMediaRow
                anchors.right: parent.right
                anchors.rightMargin: 22
                anchors.top: parent.top
                anchors.topMargin: 14
                spacing: 10

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 130
                    spacing: 2

                    Text {
                        width: parent.width
                        text: idleMedia.present ? (idleMedia.player?.trackTitle ?? "") : "Nothing playing"
                        horizontalAlignment: Text.AlignRight
                        color: idleMedia.present ? Theme.fg : Qt.alpha(Theme.fg, 0.5)
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(13)
                        font.weight: idleMedia.present ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        visible: idleMedia.present
                        text: idleMedia.artistText
                        horizontalAlignment: Text.AlignRight
                        color: Qt.alpha(Theme.fg, 0.6)
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    id: idleArt
                    anchors.verticalCenter: parent.verticalCenter
                    width: 36
                    height: 36
                    radius: Theme.r(8)
                    color: Qt.alpha(Theme.fg, 0.08)

                    // rounding by mask, since clip only cuts square corners
                    Item {
                        id: idleArtMask
                        anchors.fill: parent
                        visible: false
                        layer.enabled: true
                        Rectangle { anchors.fill: parent; radius: idleArt.radius; color: "white" }
                    }
                    Image {
                        anchors.fill: parent
                        source: idleMedia.player?.trackArtUrl ?? ""
                        fillMode: Image.PreserveAspectCrop
                        visible: status === Image.Ready
                        layer.enabled: true
                        layer.effect: MultiEffect {
                            maskEnabled: true
                            maskSource: idleArtMask
                        }
                    }
                }
            }

            // a thin rule under the media, the horizontal counterpart of the old vertical divider
            Rectangle {
                anchors.right: parent.right
                anchors.rightMargin: 22
                anchors.top: idleMediaRow.bottom
                anchors.topMargin: 8
                width: idleMediaRow.width
                height: 1
                color: Qt.alpha(Theme.fg, 0.12)
            }

            // the workspaces as dots for this screen; the focused one stretches into a bar
            Wm {
                id: dotWm
                outputName: PillState.originName
            }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: 22
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 14
                spacing: 6

                Repeater {
                    model: dotWm.workspaces
                        .slice()
                        .sort((a, b) => a.index - b.index)
                        .slice(0, Math.max(1, Math.min(10, Math.round(UserSettings.workspaceCount))))

                    Rectangle {
                        id: dot

                        required property var modelData
                        readonly property bool focused: modelData.focused

                        anchors.verticalCenter: parent.verticalCenter
                        width: focused ? 16 : 6
                        height: 6
                        radius: Theme.r(3)
                        color: focused ? Theme.accent
                            : modelData.occupied ? Qt.alpha(Theme.accent, 0.6)
                            : Qt.alpha(Theme.fg, 0.22)

                        Behavior on width { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                        Behavior on color { ColorAnimation { duration: 150 } }

                        // the dot is small, so the hit area runs a few pixels past it
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -4
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Hyprland.dispatch('hl.dsp.focus({ workspace = "' + dot.modelData.id + '" })')
                        }
                    }
                }
            }
        }

        // ── The open panel ─────────────────────────────────────────────────
        Item {
            id: panel
            width: root.openW
            height: root.openH
            x: (card.width - width) / 2
            opacity: Math.max(0, (root.expand - 0.5) * 2)
            visible: opacity > 0

            // header: the Home and Work tabs and, on Work, the Day | Week switch. The
            // tab that is on grows into a pill with its name; the other stays an icon.
            Item {
                x: 18
                y: 8
                width: panel.width - 36
                height: 30

                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Repeater {
                        model: root.tabList

                        Rectangle {
                            id: tabButton
                            required property var modelData
                            // Work is on for all three of its pages
                            readonly property bool on: modelData.key === "work"
                                ? root.onWork : root.tab === modelData.key

                            // a square slot for the icon, then the name while the tab is on
                            width: on ? 32 + tabName.implicitWidth + 12 : 32
                            height: 24
                            radius: Theme.full(height)
                            clip: true
                            color: Theme.softSkin
                                 ? (on ? Theme.surfaceElevated : tabMouse.containsMouse ? Qt.alpha(Theme.fg, 0.06) : "transparent")
                                 : (on ? Qt.alpha(Theme.fg, 0.12) : tabMouse.containsMouse ? Qt.alpha(Theme.fg, 0.06) : "transparent")
                            border.width: Theme.softSkin && on ? Theme.bw(1) : 0
                            border.color: Theme.surfaceBorder
                            Behavior on width { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: 120 } }
                            Accessible.role: Accessible.Button
                            Accessible.name: modelData.name

                            Text {
                                width: 32
                                height: parent.height
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                text: tabButton.modelData.glyph
                                color: tabButton.on ? Theme.fg : Qt.alpha(Theme.fg, 0.55)
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.iconSm
                            }
                            Text {
                                id: tabName
                                x: 32
                                height: parent.height
                                verticalAlignment: Text.AlignVCenter
                                text: tabButton.modelData.name
                                opacity: tabButton.on ? 1 : 0
                                color: Theme.fg
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(12)
                                font.weight: Font.DemiBold
                                Behavior on opacity { NumberAnimation { duration: 150 } }
                            }
                            MouseArea {
                                id: tabMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    FocusNotchState.setPage(tabButton.modelData.key === "work" ? root.lastWork : tabButton.modelData.key)
                                    keyHost.forceActiveFocus()
                                }
                            }
                        }
                    }
                }

                // on Work: what is playing
                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6
                    opacity: root.onWork ? 1 : 0
                    visible: opacity > 0
                    Behavior on opacity { NumberAnimation { duration: 150 } }

                    Rectangle {
                        visible: media.present
                        anchors.verticalCenter: parent.verticalCenter
                        height: 24
                        width: chipRow.implicitWidth + 18
                        radius: Theme.full(height)
                        color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.08)
                        border.width: Theme.softSkin ? Theme.bw(1) : 0
                        border.color: Theme.surfaceBorder

                        Row {
                            id: chipRow
                            anchors.centerIn: parent
                            spacing: 7

                            // the cover as a small dot, rounded by mask like the player's
                            Item {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 14
                                height: 14

                                Rectangle { anchors.fill: parent; radius: Theme.r(7); color: Qt.alpha(Theme.accent, 0.5) }
                                Item {
                                    id: chipMask
                                    anchors.fill: parent
                                    visible: false
                                    layer.enabled: true
                                    Rectangle { anchors.fill: parent; radius: Theme.r(7); color: "white" }
                                }
                                Image {
                                    anchors.fill: parent
                                    source: media.player?.trackArtUrl ?? ""
                                    fillMode: Image.PreserveAspectCrop
                                    visible: status === Image.Ready
                                    layer.enabled: true
                                    layer.effect: MultiEffect {
                                        maskEnabled: true
                                        maskSource: chipMask
                                    }
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, 120)
                                text: media.player?.trackTitle ?? ""
                                color: Theme.fg
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)
                                elide: Text.ElideRight
                            }
                            EqBars {
                                anchors.verticalCenter: parent.verticalCenter
                                playing: media.playing
                            }
                        }
                    }
                }
            }

            // the two pages of Work, shown only there
            Rectangle {
                id: workSwitch
                x: 18
                y: 40
                width: segments.implicitWidth + 4
                height: 24
                radius: Theme.softSkin ? Theme.full(height) : Theme.r(7)
                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)
                border.width: Theme.softSkin ? Theme.bw(1) : 0
                border.color: Theme.surfaceBorder
                opacity: root.onWork ? 1 : 0
                visible: opacity > 0
                Behavior on opacity { NumberAnimation { duration: 150 } }

                Row {
                    id: segments
                    x: 2
                    y: 2
                    spacing: 2

                    Repeater {
                        model: [{ key: "day", name: "Day" }, { key: "week", name: "Week" }, { key: "focus", name: "Focus" }]

                        Rectangle {
                            id: segment
                            required property var modelData
                            readonly property bool on: root.tab === modelData.key

                            width: segName.implicitWidth + 20
                            height: 20
                            radius: Theme.softSkin ? Theme.full(height) : Theme.r(5)
                            color: Theme.softSkin
                                 ? (on ? Theme.surfaceElevated : segMouse.containsMouse ? Qt.alpha(Theme.fg, 0.06) : "transparent")
                                 : (on ? Qt.alpha(Theme.fg, 0.14) : segMouse.containsMouse ? Qt.alpha(Theme.fg, 0.06) : "transparent")
                            border.width: Theme.softSkin && on ? Theme.bw(1) : 0
                            border.color: Theme.surfaceBorderStrong
                            Behavior on color { ColorAnimation { duration: 120 } }
                            Accessible.role: Accessible.Button
                            Accessible.name: modelData.name

                            Text {
                                id: segName
                                anchors.centerIn: parent
                                text: segment.modelData.name
                                color: segment.on ? Theme.fg : Qt.alpha(Theme.fg, 0.6)
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)
                            }
                            MouseArea {
                                id: segMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    FocusNotchState.setPage(segment.modelData.key)
                                    keyHost.forceActiveFocus()
                                }
                            }
                        }
                    }
                }
            }

            // ── Home: now playing ──────────────────────────────────────────
            HomePage {
                id: homePage
                notch: root
                visible: root.tab === "home"
                y: 46
                width: panel.width
                height: panel.height - y
            }

            // ── Day: what is left to do ────────────────────────────────────
            DayPage {
                id: dayPage
                notch: root
                visible: root.tab === "day"
                y: 72
                width: panel.width
                height: panel.height - y
            }

            // ── Focus: the task in hand and the time tracked today ──────────
            FocusPage {
                id: focusPage
                notch: root
                visible: root.tab === "focus"
                y: 72
                width: panel.width
                height: panel.height - y
            }

            // ── Ports: what is listening, and what the network can reach ───
            PortsPage {
                id: portsPage
                notch: root
                visible: root.tab === "ports"
                y: 46
                width: panel.width
                height: panel.height - y
            }

            // ── Usage: time per app, from the usage data ───────────────────
            UsagePage {
                id: usagePage
                visible: root.tab === "usage"
                y: 40
                width: panel.width
                height: panel.height - y
            }

            // ── Share: the files queued for a Taildrop send ────────────────
            SharePage {
                visible: root.tab === "share"
                y: 40
                width: panel.width
                height: panel.height - y
            }

            // ── Buds: the battery of the Galaxy Buds ───────────────────────
            BudsPage {
                visible: root.tab === "buds"
                y: 40
                width: panel.width
                height: panel.height - y
            }

            // ── Tray: favourite files, a carousel to open them from ───────
            TrayPage {
                onSearchLeft: keyHost.forceActiveFocus()
                id: trayPage
                visible: root.tab === "tray"
                y: 40
                width: panel.width
                height: panel.height - y
            }

            // ── Record: GPU screen, isolated window (portal) & region capture ──
            RecordPage {
                id: recordPage
                notch: root
                visible: root.tab === "record"
                y: 44
                width: panel.width
                height: panel.height - y
            }

            // ── Week: the schedule's grid ──────────────────────────────────
            WeekGrid {
                visible: root.tab === "week"
                x: 12
                y: 72
                width: panel.width - 24
                height: panel.height - y - 10
            }
        }
    }

    // the strip's clock fades in on open and out on close
    property real clockShown: 0
    NumberAnimation {
        id: fadeIn
        target: root
        property: "clockShown"
        to: 1
        duration: 150
        easing.type: Easing.OutCubic
    }
    NumberAnimation {
        id: fadeOut
        target: root
        property: "clockShown"
        to: 0
        duration: 150
        easing.type: Easing.OutCubic
    }
}
