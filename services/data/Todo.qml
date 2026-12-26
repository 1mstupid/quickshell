pragma Singleton
import QtQuick
import Quickshell
import ".."

// Backward-compatible reactive Todo facade backed by the unified `Planner` JSON store.
// Keeps FocusNotch, DayPage, TaskFocus, and TodoWidget live-synced with PlannerPanel.
Singleton {
    id: root

    readonly property string path: Planner.path
    readonly property var items: Planner.tasks
    readonly property bool loaded: Planner.loaded
    readonly property string today: Planner.today
    readonly property var upcoming: Planner.upcoming

    readonly property string undoTitle: Planner.undoTitle
    readonly property bool canUndo: Planner.canUndo

    function toDate(s) { return Planner.toDate(s) }
    function addDays(s, n) { return Planner.addDays(s, n) }
    function clearUndo() { Planner.clearUndo() }
    function undoDelete() { return Planner.undo() }

    function addTask(text) {
        return Planner.addTaskFromText(text, Planner.today) !== null
    }

    function materialize(row, done, templateSubtasks) {
        return Planner.materializeSlot(row, done, templateSubtasks)
    }

    function addSubtask(item, text) { return Planner.addSubtask(item, text) }
    function toggleSubtask(sub) { return Planner.toggleSubtask(sub) }
    function stepSubtask(sub, delta) { return Planner.stepSubtask(sub, delta) }
    function moveSubtask(item, index, delta) { return Planner.moveSubtask(item, index, delta) }
    function removeSubtask(sub) { return Planner.removeSubtask(sub) }

    function toggle(item) { Planner.toggleTask(item) }
    function addSpent(item, minutes, finish) { Planner.addSpent(item, minutes, finish) }
    function find(due, title, id) { return Planner.findTask(due, title, id) }
    function remove(item) { Planner.removeTask(item) }
}
