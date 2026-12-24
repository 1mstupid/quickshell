pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import ".."
import "TodoMd.js" as TodoMd

// Todo data layer, kept in todo.md in the config directory and edited by hand.
// The format and the parsing live in TodoMd.js:
//   ## 2026-11-04
//   - [ ] Send the weekly update
// The widget only ticks and deletes; it rewrites that one line of the file.
Singleton {
    id: root

    readonly property string path: Quickshell.env("HOME") + "/.local/xdg/config/todo.md"

    // parsed tasks, in file order; empty while the file is missing
    property var items: []
    // true once the file has been read (or found missing), so an empty list means empty
    property bool loaded: false
    // the file's text as last read or written; adding works from it because the file may not exist yet
    property string fileText: ""

    // the minute clock rolls this over at midnight, so nothing has to poll
    readonly property string today: Qt.formatDate(clock.date, "yyyy-MM-dd")

    // open tasks due today or overdue, in the order to do them
    readonly property var upcoming: TodoMd.upcoming(items, today)

    function toDate(s) {
        const p = s.split("-").map(Number)
        return new Date(p[0], p[1] - 1, p[2])
    }
    function addDays(s, n) {
        const d = toDate(s)
        d.setDate(d.getDate() + n)
        return Qt.formatDate(d, "yyyy-MM-dd")
    }

    // Recent deletion snapshot so TodoWidget can offer "Deleted · Undo" for a few seconds.
    property string undoText: ""
    property string undoTitle: ""
    readonly property bool canUndo: undoText !== ""

    Timer {
        id: undoTimer
        interval: 5000
        onTriggered: root.clearUndo()
    }

    function clearUndo() {
        undoTimer.stop()
        undoText = ""
        undoTitle = ""
    }

    function undoDelete() {
        if (undoText === "")
            return false
        const prev = undoText
        clearUndo()
        Sounds.play("toggle")
        return _apply(prev)
    }

    // `to` is the replacement line, or null to delete it. A line that no longer
    // matches what was parsed is left alone; the file watch refreshes the list.
    // The list is updated here too, so a tick shows without waiting for the watch.
    function edit(item, to) {
        const next = TodoMd.edit(file.text(), item.line, item.raw, to)
        if (next === null)
            return
        clearUndo()
        file.setText(next)
        fileText = next
        items = TodoMd.parse(next)
    }

    // adds task lines under the day's heading, which is created when it is missing
    function addLines(due, lines) {
        if (lines.length === 0)
            return
        clearUndo()
        const next = TodoMd.add(fileText, due, lines)
        file.setText(next)
        fileText = next
        items = TodoMd.parse(next)
    }

    // adds a task typed by hand to today, in the file's own syntax ("Call mom @16:30 p2");
    // false when there is nothing to add
    function addTask(text) {
        const title = text.trim()
        if (title === "")
            return false
        const line = "- [ ] " + title
        if (TodoMd.parse("## " + today + "\n" + line).length !== 1)
            return false
        addLines(today, [line])
        return true
    }

    // a schedule slot becomes a task in its day, so it can be timed, ticked, and hold subtasks
    function materialize(row, done, templateSubtasks) {
        const lines = ["- [" + (done ? "x" : " ") + "] " + row.title + (row.time !== "" ? " @" + row.time : "")]
        if (Array.isArray(templateSubtasks)) {
            for (const s of templateSubtasks) {
                const clean = String(s || "").trim()
                if (clean !== "")
                    lines.push("  - [" + (done ? "x" : " ") + "] " + clean)
            }
        }
        addLines(row.due, lines)
        return find(row.due, row.title)
    }

    function _apply(next) {
        if (next === null)
            return false
        file.setText(next)
        fileText = next
        items = TodoMd.parse(next)
        return true
    }

    function addSubtask(item, text) {
        if (!item)
            return false
        clearUndo()
        return _apply(TodoMd.addSubtask(fileText, item, text))
    }

    function toggleSubtask(sub) {
        if (!sub)
            return false
        clearUndo()
        if (!sub.done)
            Sounds.play("done")
        else
            Sounds.play("toggle")
        return _apply(TodoMd.toggleSubtask(fileText, sub))
    }

    function stepSubtask(sub, delta) {
        if (!sub)
            return false
        clearUndo()
        const willFinish = sub.countTotal > 0 && sub.countDone + delta >= sub.countTotal && !sub.done
        Sounds.play(willFinish ? "done" : "toggle")
        return _apply(TodoMd.stepSubtask(fileText, sub, delta))
    }

    function moveSubtask(item, index, delta) {
        if (!item)
            return false
        clearUndo()
        if (_apply(TodoMd.moveSubtask(fileText, item, index, delta))) {
            Sounds.play("slide")
            return true
        }
        return false
    }

    function removeSubtask(sub) {
        if (!sub)
            return false
        clearUndo()
        if (_apply(TodoMd.removeSubtask(fileText, sub))) {
            Sounds.play("slide")
            return true
        }
        return false
    }

    function toggle(item) {
        if (!item.done)
            Sounds.play("done")
        edit(item, TodoMd.toggled(item.raw))
    }

    // adds tracked minutes to the task's ~ token, and ticks it when `finish` is set
    function addSpent(item, minutes, finish) {
        let raw = item.raw
        if (minutes > 0)
            raw = TodoMd.withSpent(raw, item.spent + minutes)
        if (finish && !item.done)
            raw = TodoMd.toggled(raw)
        if (raw !== item.raw)
            edit(item, raw)
    }

    // the task with this date and title, an open one in preference to a ticked one
    function find(due, title) {
        return items.find(t => t.due === due && t.title === title && !t.done)
            ?? items.find(t => t.due === due && t.title === title) ?? null
    }

    function remove(item) {
        if (!item)
            return
        const prev = fileText
        const next = TodoMd.removeTask(fileText, item)
        if (_apply(next)) {
            undoText = prev
            undoTitle = item.title
            undoTimer.restart()
            Sounds.play("slide")
        }
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    FileView {
        id: file
        path: root.path
        atomicWrites: true
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            const incoming = text()
            if (root.loaded && incoming !== root.fileText)
                root.clearUndo()
            root.fileText = incoming
            root.items = TodoMd.parse(root.fileText)
            root.loaded = true
        }
        onLoadFailed: {
            root.fileText = ""
            root.items = []
            root.loaded = true
        }
    }
}
