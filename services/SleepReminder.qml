pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Bedtime reminders, from the [sleep] table of config.toml:
//   warn = "20:00"
//   bed = "21:00"
// Each one fires one notification a day when the clock reaches it. No table,
// or a missing key, turns that reminder off.
Singleton {
    id: root

    property string warnAt: ""
    property string bedAt: ""
    // the day each reminder last fired, so it fires once per day
    property var sent: ({ warn: "", bed: "" })

    function dayKey() { return Qt.formatDate(new Date(), "yyyy-MM-dd") }

    function apply(table) {
        warnAt = typeof table?.warn === "string" ? table.warn : ""
        bedAt = typeof table?.bed === "string" ? table.bed : ""
    }

    // minutes after midnight for "HH:mm", or -1 for anything else
    function minutesOf(t) {
        const m = /^(\d{2}):(\d{2})$/.exec(t)
        return m ? Number(m[1]) * 60 + Number(m[2]) : -1
    }

    // a reminder still fires if its minute was missed by a little (the machine was asleep, or
    // the shell was busy), but not for a time long past, such as waking up the next morning
    readonly property int graceMin: 10

    function due(at) {
        const t = minutesOf(at)
        if (t < 0)
            return false
        const d = new Date()
        const late = d.getHours() * 60 + d.getMinutes() - t
        return late >= 0 && late <= graceMin
    }

    function tick() {
        const day = dayKey()
        if (due(warnAt) && sent.warn !== day) {
            sent.warn = day
            Quickshell.execDetached(["notify-send", "-u", "normal", "Sleep",
                "Wind down, bedtime at " + bedAt])
        }
        if (due(bedAt) && sent.bed !== day) {
            sent.bed = day
            Quickshell.execDetached(["notify-send", "-u", "critical", "Sleep",
                "Time for bed"])
        }
    }

    // 30 s is shorter than a minute, so every minute gets at least one tick
    Timer {
        interval: 30000
        repeat: true
        running: true
        onTriggered: root.tick()
    }

    Connections {
        target: Config
        function onDataChanged() { root.apply(Config.data.sleep) }
    }
}
