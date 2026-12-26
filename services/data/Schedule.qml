pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import ".."

// Backward-compatible reactive Schedule facade backed by the unified `Planner` store.
// Reflects UI routine edits, per-day overrides/skips, dated events, and time-blocked tasks
// live inside FocusNotch (DayPage / WeekPage) and StudyWidget.
Singleton {
    id: root

    readonly property string path: Planner.path
    readonly property bool fromFile: Planner.loaded
    readonly property var errors: []

    readonly property int nowMin: Planner.nowMin
    readonly property int weekday: Planner.weekday

    readonly property var plan: Planner.todayPlan
    readonly property var slots: Planner.todaySlots
    readonly property var week: Planner.weekView

    readonly property var current: Planner.currentBlock
    readonly property string currentTitle: Planner.currentBlockTitle
    readonly property var agenda: Planner.agenda

    function fmt(min) { return Planner.fmtTime(min) }
    function subtasksFor(title) { return Planner.subtasksFor(title, weekday) }
    function writeStarted() { Planner.writeStartedRoutine() }
    function minutesFor(title) { return Planner.minutesFor(title) }
    function init() { Planner.show("schedule", "") }

    IpcHandler {
        target: "schedule"
        function init(): void { root.init() }
    }
}
