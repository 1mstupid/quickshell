pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import ".."

// The task timer: one task from Planner in focus at a time, counting elapsed time.
// Tracks by stable task ID (with due+title fallback so renaming/rescheduling never
// drops a running session). Stopping or finishing banks tracked minutes onto both the
// task and Planner's history log (feeding "hours" Projects & StudyWidget via AppUsage).
Singleton {
    id: root

    readonly property string stateFile: Quickshell.env("HOME") + "/.local/state/lumin/task-focus"

    property string taskId: ""
    property string due: ""
    property string title: ""
    property double startMs: 0    // set while running
    property double accMs: 0      // time banked before the current run
    property double now: Date.now()

    readonly property bool active: title !== ""
    readonly property bool running: startMs > 0
    readonly property bool paused: active && !running
    readonly property double elapsedMs: accMs + (running ? Math.max(0, now - startMs) : 0)

    // The task in focus, while it is still open in Planner.
    readonly property var item: {
        if (!active)
            return null
        const t = Planner.findTask(due, title, taskId)
        return t !== null && !t.done ? t : null
    }

    function sameTask(task) {
        if (!active || !task)
            return false
        const tid = task.id || (task.task ? task.task.id : "")
        if (taskId !== "" && tid !== "" && taskId === tid)
            return true
        return task.due === due && task.title === title
    }

    function persist() {
        store.setText(due + "\t" + title + "\t" + Math.round(startMs) + "\t" + Math.round(accMs) + "\t" + taskId + "\n")
    }

    function logRun() {
        if (running)
            AppUsage.addStudyRun(title, startMs, Date.now())
    }

    function clear() {
        logRun()
        taskId = ""
        due = ""
        title = ""
        startMs = 0
        accMs = 0
        persist()
    }

    // Puts a task in focus and starts counting; any currently active task is banked first.
    function focus(task) {
        if (!task)
            return
        if (sameTask(task)) {
            resume()
            return
        }
        if (active)
            commit(false)
        const resolved = task.task ? task.task : task
        taskId = resolved.id || ""
        due = resolved.due || Planner.today
        title = String(resolved.title || "").replace(/\t/g, " ")
        accMs = 0
        now = Date.now()
        startMs = now
        persist()
    }

    function pause() {
        if (!running)
            return
        logRun()
        accMs = elapsedMs
        startMs = 0
        persist()
    }

    function resume() {
        if (!paused)
            return
        now = Date.now()
        startMs = now
        persist()
    }

    function toggle() {
        if (running)
            pause()
        else
            resume()
    }

    function commit(finish) {
        const t = Planner.findTask(due, title, taskId)
        const minutes = Math.round(elapsedMs / 60000)
        clear()
        if (t !== null)
            Planner.addSpent(t.id, minutes, finish)
    }

    function stop() {
        if (active)
            commit(false)
    }

    function complete() {
        if (active) {
            Sounds.play("done")
            commit(true)
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.running
        onTriggered: root.now = Date.now()
    }

    // Keep focus synced when tasks are ticked, renamed, or deleted in Planner.
    Connections {
        target: Planner
        function onRevisionChanged() {
            if (!root.active || !Planner.loaded)
                return
            const t = Planner.findTask(root.due, root.title, root.taskId)
            if (t === null) {
                root.clear()
            } else if (t.done) {
                root.commit(false)
            } else {
                if (root.taskId === "" && t.id)
                    root.taskId = t.id
                if (t.title !== root.title || t.due !== root.due) {
                    root.title = t.title.replace(/\t/g, " ")
                    root.due = t.due
                    root.persist()
                }
            }
        }
    }

    FileView {
        id: store
        path: root.stateFile
        atomicWrites: true
        onLoaded: {
            const p = text().replace(/\n$/, "").split("\t")
            if (p.length < 4 || p[1] === "")
                return
            root.due = p[0]
            root.title = p[1]
            root.startMs = Number(p[2]) || 0
            root.accMs = Number(p[3]) || 0
            root.taskId = p.length >= 5 ? p[4] : ""
            root.now = Date.now()
        }
        onLoadFailed: {}
    }
}
