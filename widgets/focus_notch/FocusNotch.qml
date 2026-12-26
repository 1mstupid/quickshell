import QtQuick
import Quickshell
import "../../services"
import "../../services/Format.js" as Format
import "../../services/data"
import "../notch"
import "../bar"

// The focus notch: grows straight out of the bar's center pill into a clean 4-tab
// utility panel (`Home`, `Usage`, `Share`, `Record`) via `qs ipc call focusnotch toggle`
// or clicking media/recording modules in the bar. Closes on Escape or clicking outside.
Item {
    id: root

    // hosted by the origin bar's window, like the pickers, so it grows out of the pill
    visible: false
    anchors.fill: parent
    onTChanged: if (morph.running && morph.to === 0 && t <= 0) visible = false

    // the bar's mask reads this to take input over the whole screen while open
    readonly property Item maskItem: root.stage === "open" ? catcher : card

    // ── Geometry ───────────────────────────────────────────────────────────
    readonly property int openW: 580
    readonly property int openH: 260
    // "" closed, "open" the panel
    property string stage: ""

    readonly property var pages: ["home", "usage", "share", "record"].filter(FocusNotchState.pageOn)
    readonly property string tab: FocusNotchState.pageOn(FocusNotchState.page)
        ? FocusNotchState.page : (pages[0] ?? "home")
    readonly property var tabList: [
        { key: "home",   glyph: "󰋜", name: "Home" },
        { key: "usage",  glyph: "󰄧", name: "Usage" },
        { key: "share",  glyph: "󰈔", name: "Share" },
        { key: "record", glyph: "󰑊", name: "Record" }
    ].filter(t => FocusNotchState.pageOn(t.key))
    readonly property int pageIndex: Math.max(0, pages.indexOf(tab))

    // Steps across Usage subperiods (Day/Week/Month) and top-level tabs cleanly.
    function stepPage(delta) {
        if (tab === "usage" && usagePage.stepPeriod(delta))
            return
        const n = pages.length
        if (n === 0)
            return
        const target = pages[(pageIndex + delta + n) % n]
        if (target === "usage")
            usagePage.setPeriodIndex(delta < 0 ? usagePage.periodTabs.length - 1 : 0)
        FocusNotchState.setPage(target)
    }

    function focusKeys() { keyHost.forceActiveFocus() }

    // Recent recordings list refreshes lazily while the Record page is on screen
    Binding {
        target: Recorder
        property: "watching"
        value: root.stage === "open" && root.tab === "record"
    }

    onStageChanged: if (stage === "open") keyHost.forceActiveFocus()

    // 0 = pill size (closed), 1 = open panel
    property real t: 0
    readonly property real grow: Math.min(1, Math.max(0, t))
    property bool chimeDue: false
    property real takeW: 0
    property real takeH: 0

    // ── Live Focus & Agenda Summary (consumed by HomePage) ────────────────
    readonly property var rows: Schedule.agenda
    readonly property bool focusOn: TaskFocus.active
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
    readonly property real ringFraction: focusOn ? (TaskFocus.elapsedMs % 3600000) / 3600000 : 0
    readonly property string ringLabel: !focusOn ? "" : elapsedMin < 60 ? String(elapsedMin) : Math.floor(elapsedMin / 60) + "h"
    readonly property color tint: TaskFocus.paused ? Theme.disabled : Theme.accent
    readonly property string stripLabel: !focusOn ? "Nothing in focus" : TaskFocus.paused ? "Paused" : "Focus"
    readonly property string clockText: fmtClock(TaskFocus.elapsedMs)
    readonly property double totalMs: (TaskFocus.item ? TaskFocus.item.spent * 60000 : 0) + TaskFocus.elapsedMs
    readonly property int totalMin: Math.floor(totalMs / 60000)
    readonly property string totalText: fmtMin(totalMin)
    readonly property int plannedMin: {
        if (!focusOn) return 0
        if (TaskFocus.item && TaskFocus.item.estimate > 0)
            return TaskFocus.item.estimate
        return Schedule.minutesFor(TaskFocus.title)
    }
    readonly property double leftMs: plannedMin * 60000 - totalMs
    readonly property real planFraction: plannedMin > 0 ? Math.min(1, totalMs / (plannedMin * 60000)) : 0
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
        return m <= 0 ? "no time free" : fmtMin(m) + " free"
    }
    readonly property string leftText: rows.length + " left" + (freeText !== "" ? "  ·  " + freeText : "")

    function fmtClock(ms) {
        const secs = Math.floor(ms / 1000)
        const h = Math.floor(secs / 3600)
        const m = Math.floor(secs / 60) % 60
        const s = secs % 60
        const mm = String(m).padStart(2, "0")
        const ss = String(s).padStart(2, "0")
        return h > 0 ? h + ":" + mm + ":" + ss : mm + ":" + ss
    }
    function fmtMin(m) { return Format.fmtMinutes(m) }

    function whenText(r) {
        if (!r) return ""
        if (r.late)
            return Qt.formatDate(Todo.toDate(r.due), "d MMM")
        if (r.time !== "")
            return Format.fmtTimeStr(r.time, UserSettings.clock24)
        const est = r.task && r.task.estimate > 0 ? r.task.estimate : Schedule.minutesFor(r.title)
        return est > 0 ? fmtMin(est) : ""
    }

    function focusRow(r) {
        if (!r) return
        if (r.kind === "slot")
            TaskFocus.focus(Todo.materialize(r, false, Schedule.subtasksFor(r.title)))
        else
            TaskFocus.focus(r.task)
    }

    // ── Open / Close Morph ─────────────────────────────────────────────────
    readonly property bool canTake: (PillState.owner === "" || PillState.owner === "focus")
        && !Overview.open && !FocusMode.active && FocusNotchState.available

    function chime() {
        if (chimeDue && stage === "open" && t >= 0.999) {
            chimeDue = false
            Sounds.play("open-notch")
        }
    }

    function show() {
        if (!PillState.claim("focus"))
            return
        if (stage === "")
            chimeDue = true
        const from = PillState.takeOver()
        takeW = from.taken ? from.w : 0
        takeH = from.taken ? from.h : 0
        if (from.taken)
            t = 0
        visible = true
        stage = "open"
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function giveWay() {
        PillState.takeoverW = card.width
        PillState.takeoverH = card.height
        takeW = 0
        takeH = 0
        morph.stop()
        t = 0
        chimeDue = false
        stage = ""
        FocusNotchState.openRequested = false
        visible = false
    }

    function close() {
        if (stage === "")
            return
        Sounds.play("close-notch")
        chimeDue = false
        stage = ""
        FocusNotchState.openRequested = false
        if (PillState.owner === "focus")
            PillState.returning = true
        takeW = 0
        takeH = 0
        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
    }

    NumberAnimation {
        id: morph
        target: root
        property: "t"
        duration: to > 0.5 ? PillState.morphMs : PillState.closeMs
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
        function onOpenRequestedChanged() {
            if (FocusNotchState.openRequested && !FocusNotchState.available) {
                FocusNotchState.openRequested = false
            } else if (FocusNotchState.openRequested) {
                if (root.stage !== "open" && (root.canTake || PillState.owner === "drawer"))
                    root.show()
                if (root.stage === "")
                    FocusNotchState.openRequested = false
            } else if (root.stage !== "") {
                root.close()
            }
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "focus" && root.stage !== "") {
                if (PillState.handsOver("focus")) root.giveWay()
                else root.close()
            }
        }
    }

    property var holes: []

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
        bodyHeight: card.height + (UserSettings.filledBar ? 0 : 18 * root.grow)
        x: card.x - bodyX
        y: card.y
        fillColor: Qt.alpha(Theme.notchBg, Theme.barAlpha)
    }

    Binding {
        target: PillState
        property: "cardWidth"
        value: card.width
        when: PillState.owner === "focus"
    }

    Rectangle {
        id: card

        readonly property real startW: root.takeW > 0 ? root.takeW : PillState.pillWidth
        readonly property real startH: root.takeH > 0 ? root.takeH : PillState.pillHeight
        readonly property real p: Math.max(0, root.t)

        width: startW + (root.openW - startW) * p
        height: startH + (root.openH - startH) * p
        x: Math.round((root.width - width) / 2)
        y: UserSettings.filledBar
            ? (UserSettings.atBottom
                ? root.height - (Theme.effectiveBarHeight + UserSettings.barGap + 8) - height
                : Theme.effectiveBarHeight + UserSettings.barGap + 8)
            : PillState.cardY(height, root.height)
        color: "transparent"
        clip: root.t < 0.999

        MouseArea {
            anchors.fill: parent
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
            Keys.onLeftPressed: event => {
                if ((root.tab === "home" && homePage.handleKey(event))
                        || (root.tab === "share" && sharePage.handleKey(event))) {
                    event.accepted = true
                }
            }
            Keys.onRightPressed: event => {
                if ((root.tab === "home" && homePage.handleKey(event))
                        || (root.tab === "share" && sharePage.handleKey(event))) {
                    event.accepted = true
                }
            }
            Keys.onReturnPressed: event => {
                if ((root.tab === "home" && homePage.handleKey(event))
                        || (root.tab === "share" && sharePage.handleKey(event))
                        || (root.tab === "record" && recordPage.handleKey(event))) {
                    event.accepted = true
                }
            }
            Keys.onPressed: event => {
                if (event.modifiers === Qt.NoModifier
                        && (event.key === Qt.Key_1 || event.key === Qt.Key_2 || event.key === Qt.Key_3)
                        && root.tab === "usage") {
                    usagePage.setPeriodIndex(event.key - Qt.Key_1)
                    event.accepted = true
                    return
                }
                if (root.tab === "home"
                        && (event.modifiers === Qt.NoModifier || event.modifiers === Qt.ShiftModifier)
                        && homePage.handleKey(event)) {
                    event.accepted = true
                    return
                }
                if ((root.tab === "share" || root.tab === "record")
                        && (event.modifiers === Qt.NoModifier
                            || event.modifiers === Qt.ShiftModifier
                            || event.modifiers === Qt.ControlModifier
                            || event.modifiers === (Qt.ControlModifier | Qt.ShiftModifier))
                        && (root.tab === "share" ? sharePage.handleKey(event) : recordPage.handleKey(event))) {
                    event.accepted = true
                    return
                }
            }
            Keys.onUpPressed: event => {
                if ((root.tab === "home" && homePage.handleKey(event))
                        || (root.tab === "share" && sharePage.handleKey(event))
                        || (root.tab === "record" && recordPage.handleKey(event))) {
                    event.accepted = true
                }
            }
            Keys.onDownPressed: event => {
                if ((root.tab === "home" && homePage.handleKey(event))
                        || (root.tab === "share" && sharePage.handleKey(event))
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

        // ── The open panel ─────────────────────────────────────────────────
        Item {
            id: panel
            width: root.openW
            height: root.openH
            x: (card.width - width) / 2
            opacity: Math.max(0, Math.min(1, (root.t - 0.35) / 0.65))
            visible: opacity > 0

            // Header: 4 compact pill tabs (Home, Usage, Share, Record)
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
                            readonly property bool on: root.tab === modelData.key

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
                                    FocusNotchState.setPage(tabButton.modelData.key)
                                    keyHost.forceActiveFocus()
                                }
                            }
                        }
                    }
                }
            }

            HomePage {
                id: homePage
                notch: root
                visible: root.tab === "home"
                y: 46
                width: panel.width
                height: panel.height - y
            }

            UsagePage {
                id: usagePage
                visible: root.tab === "usage"
                y: 40
                width: panel.width
                height: panel.height - y
            }

            SharePage {
                id: sharePage
                visible: root.tab === "share"
                y: 40
                width: panel.width
                height: panel.height - y
            }

            RecordPage {
                id: recordPage
                notch: root
                visible: root.tab === "record"
                y: 44
                width: panel.width
                height: panel.height - y
            }
        }
    }
}
