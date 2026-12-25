pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "QuotaParse.js" as QuotaParse

// Antigravity CLI quota state, shared between the Quota desktop widget and bar module.
// Polls `agy -p "/quota" --output-format json` (zero turns, zero tokens) every few minutes
// only while either surface is enabled, and ticks countdown labels locally once a minute.
Singleton {
    id: root

    // Active when either the bar module or the wallpaper widget is turned on.
    readonly property bool active: UserSettings.quotaModule || WidgetLayout.shown("quota")

    property var groups: []
    property bool loaded: false
    property bool loading: false
    property string error: ""
    // Current wall clock in ms, ticked once a minute so reset countdowns stay accurate.
    property real nowMs: Date.now()
    property real updatedMs: 0

    // Keyboard inspection signals forwarded from IPC to the Quota edge widget.
    signal inspectRequested()
    signal nextRequested()

    // Triggers a non-overlapping quota fetch with a hang guard.
    function refresh() {
        if (probe.running)
            return
        loading = true
        probe._parsed = false
        probe.running = true
        guard.restart()
    }

    // Convenience helper for QML views to format a bucket's reset countdown reactively.
    function fmtReset(bucket) {
        const now = root.nowMs
        if (!bucket)
            return ""
        return QuotaParse.fmtReset(bucket.resetMs, bucket.remaining, now)
    }

    // Callout-style reset string ("Resets in 51 min" / "Resets Thu 12:00 AM"), respecting clock24.
    function fmtResetCallout(bucket) {
        const now = root.nowMs
        const c24 = UserSettings.clock24
        if (!bucket)
            return ""
        return QuotaParse.fmtResetCallout(bucket.resetMs, bucket.remaining, now, c24)
    }

    function iconKind(group) {
        return QuotaParse.iconKind(group ? group.name : "")
    }

    onActiveChanged: if (active && !loaded) refresh()

    // Poll every 3 minutes while either surface is enabled.
    Timer {
        interval: 180000
        repeat: true
        running: root.active
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    // Refresh countdown text without respawning the CLI.
    Timer {
        interval: 60000
        repeat: true
        running: root.active && root.loaded
        onTriggered: root.nowMs = Date.now()
    }

    // Kills a stalled fetch so future polls are never blocked.
    Timer {
        id: guard
        interval: 20000
        onTriggered: {
            if (probe.running) {
                probe.running = false
                root.loading = false
                root.error = "timed out"
            }
        }
    }

    Process {
        id: probe

        // Tracks whether stdout produced a valid payload during this run.
        property bool _parsed: false

        command: ["agy", "-p", "/quota", "--output-format", "json"]
        stdout: StdioCollector {
            onStreamFinished: {
                const res = QuotaParse.parse(text)
                if (res.ok) {
                    probe._parsed = true
                    root.groups = res.groups
                    root.loaded = true
                    root.error = ""
                    root.nowMs = Date.now()
                    root.updatedMs = root.nowMs
                } else if (text.trim() !== "") {
                    root.error = res.error
                }
            }
        }
        onExited: (code, status) => {
            guard.stop()
            root.loading = false
            if (!probe._parsed && root.error === "")
                root.error = code === 0 ? "no quota data" : "agy failed (" + code + ")"
        }
    }

    // qs ipc call quota refresh | toggle | inspect | next
    IpcHandler {
        target: "quota"
        function refresh(): void { root.refresh() }
        function toggle(): void { WidgetLayout.toggle("quota") }
        function inspect(): void { root.inspectRequested() }
        function next(): void { root.nextRequested() }
    }
}
