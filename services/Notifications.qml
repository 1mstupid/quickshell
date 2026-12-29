pragma Singleton

import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import QtQuick
import "NotificationMeta.js" as Meta

// Notifications. A notification is kept until it is dismissed; its toast is a
// shorter life: a pill card under the notch (widgets/notify/NotifyStack.qml). The toast
// ends when it times out, and the notification stays in NotifyPanel until dismissed there.
// While `muted`, new notifications skip the toast and go straight to that list.
Singleton {
    id: root

    // Notification history panel visibility (widgets/notify/NotifyPanel.qml)
    property bool panelOpen: false

    function showPanel() {
        if (!FocusMode.active)
            panelOpen = true
    }

    function hidePanel() {
        panelOpen = false
    }

    function togglePanel() {
        if (FocusMode.active) {
            panelOpen = false
            return
        }
        panelOpen = !panelOpen
    }

    // everything not dismissed, oldest first
    property var notifications: server.trackedNotifications

    // how many are kept; the oldest are dismissed first
    readonly property int maxKept: 50

    // do not disturb: no toasts, except for critical notifications
    property bool muted: false

    // how long the toasts stay after the last notification arrived
    readonly property int toastLifetime: 5000

    // { time, quiet } by notification id, see NotificationMeta.js
    property var meta: ({})

    readonly property int count: server.trackedNotifications.values.length

    function isToast(n) { return Meta.isToast(meta, n.id) }
    function timeOf(n) { return Meta.timeOf(meta, n.id) }
    function expire(n) {
        meta = Meta.expired(meta, n.id)
        delete deadlines[n.id]
        delete pausedRemaining[n.id]
    }

    // when each toast ends, by id: a toast's own lifetime runs from its arrival, so a later one
    // does not hold the earlier ones back, and they do not all end together
    property var deadlines: ({})
    // Remaining ms for toasts currently paused by pointer hover.
    property var pausedRemaining: ({})
    property double _lastSoundMs: 0

    function pauseToast(id) {
        if (deadlines[id] === undefined)
            return
        pausedRemaining[id] = Math.max(1000, deadlines[id] - Date.now())
        delete deadlines[id]
        scheduleToasts()
    }

    function resumeToast(id) {
        if (pausedRemaining[id] === undefined)
            return
        deadlines[id] = Date.now() + pausedRemaining[id]
        delete pausedRemaining[id]
        scheduleToasts()
    }

    // one timer, set to the next deadline (no polling)
    Timer {
        id: toastTimer
        onTriggered: root.expireDue()
    }

    function scheduleToasts() {
        let next = Infinity
        for (const id in deadlines)
            next = Math.min(next, deadlines[id])
        toastTimer.stop()
        if (next !== Infinity) {
            toastTimer.interval = Math.max(0, next - Date.now())
            toastTimer.start()
        }
    }

    function expireDue() {
        const now = Date.now()
        for (const id in deadlines)
            if (deadlines[id] <= now)
                expire({ id: Number(id) })
        scheduleToasts()
    }

    function clearAll() {
        const list = server.trackedNotifications.values.slice()
        for (const n of list)
            n.dismiss()
    }

    function newestToast() {
        const list = server.trackedNotifications.values
        for (let i = list.length - 1; i >= 0; i--) {
            if (root.isToast(list[i]))
                return list[i]
        }
        return null
    }

    // Invokes only the notification's explicit "default" action (never falling back to
    // actions[0], which may be a secondary or destructive button) and dismisses the toast.
    function invokeNewestToast() {
        const n = newestToast()
        if (!n)
            return
        const acts = n.actions
        let act = null
        if (acts && acts.length > 0) {
            for (let i = 0; i < acts.length; i++) {
                if (acts[i].identifier === "default") {
                    act = acts[i]
                    break
                }
            }
        }
        if (act)
            act.invoke()
        expire(n)
    }

    function dismissNewestToast() {
        const n = newestToast()
        if (n)
            expire(n)
    }

    NotificationServer {
        id: server

        actionsSupported: true
        bodySupported: true
        imageSupported: true

        onNotification: n => {
            // decided before tracking, so a muted notification never flashes a toast
            const quiet = root.muted && n.urgency !== NotificationUrgency.Critical
            const live = server.trackedNotifications.values.map(x => x.id)
            root.meta = Meta.arrived(root.meta, live, n.id, Qt.formatTime(new Date(), UserSettings.clockFormat), quiet)
            n.tracked = true
            AppUsage.countNotification()
            if (!quiet) {
                // a critical toast never times out: it has no deadline and stays until clicked
                if (n.urgency !== NotificationUrgency.Critical)
                    root.deadlines[n.id] = Date.now() + root.toastLifetime
                root.scheduleToasts()
                const now = Date.now()
                if (now - root._lastSoundMs >= 400) {
                    root._lastSoundMs = now
                    Sounds.play("notify")
                }
            }

            // nothing times out of the list, so cap it
            const all = server.trackedNotifications.values
            const extra = all.length - root.maxKept
            if (extra > 0)
                all.slice(0, extra).forEach(x => x.dismiss())
        }
    }

    // qs ipc call notifications toggle | show | hide | toggleMute | clear | invoke | dismiss
    IpcHandler {
        target: "notifications"
        function toggle(): void { root.togglePanel() }
        function show(): void { root.showPanel() }
        function hide(): void { root.hidePanel() }
        function toggleMute(): void { root.muted = !root.muted }
        function clear(): void { root.clearAll() }
        function invoke(): void { root.invokeNewestToast() }
        function dismiss(): void { root.dismissNewestToast() }
    }
}
