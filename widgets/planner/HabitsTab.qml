import QtQuick
import "../../services"
import "../../services/data"
import "../../services/data/MonthGrid.js" as Month

// Habits tab of PlannerPanel:
// Master-detail habit tracker with left habit sidebar (today check, streak, 7-day dots)
// and right workspace featuring hero stats, SegmentedMeter monthly consistency bar,
// and an interactive Mon–Sun monthly calendar for toggling or backfilling any day.
Item {
    id: tab

    signal reclaimFocus()

    property string focusPane: "list" // "list" | "detail"
    property bool showArchived: false
    property int habitIdx: 0
    property string viewMonthDate: Planner.today
    property string focusedDate: Planner.today

    // Inline prompt: "" | "newHabit" | "editHabit"
    property string promptMode: ""
    readonly property bool textInputActive: promptInput.activeFocus

    readonly property var visibleHabits: {
        Planner.revision
        return Planner.habits.filter(h => tab.showArchived ? h.archived : !h.archived)
    }

    readonly property var selectedHabit: {
        if (visibleHabits.length === 0) return null
        return visibleHabits[Math.max(0, Math.min(visibleHabits.length - 1, habitIdx))] ?? null
    }

    readonly property var selectedStats: {
        Planner.revision
        return selectedHabit ? Planner.habitStatsOf(selectedHabit) : null
    }

    readonly property var currentWeekDates: {
        const td = Planner.toDate(Planner.today) || new Date()
        const monOff = (td.getDay() + 6) % 7
        const mon = Planner.addDays(Planner.today, -monOff)
        const out = []
        for (let i = 0; i < 7; i++)
            out.push(Planner.addDays(mon, i))
        return out
    }

    readonly property string activeMonthKey: (viewMonthDate || Planner.today).slice(0, 7)
    readonly property string todayMonthKey: Planner.today.slice(0, 7)
    readonly property bool onCurrentMonth: activeMonthKey === todayMonthKey
    readonly property var monthCells: Month.grid(viewMonthDate || Planner.today)
    readonly property int monthRows: Math.max(1, Math.ceil(monthCells.length / 7))

    onVisibleHabitsChanged: {
        if (habitIdx >= visibleHabits.length)
            habitIdx = Math.max(0, visibleHabits.length - 1)
    }

    function openPrompt(mode, initial) {
        promptMode = mode
        promptInput.text = initial || ""
        promptInput.forceActiveFocus()
        if (initial) promptInput.selectAll()
    }

    function cancelPrompt() {
        promptMode = ""
        promptInput.text = ""
        promptInput.focus = false
        reclaimFocus()
    }

    // Parses concise habit creation/edit syntax:
    //   "Meditate"        -> { name: "Meditate", targetPerWeek: 7 }
    //   "Workout 4/w"     -> { name: "Workout", targetPerWeek: 4 }
    //   "Read 20m 5x"     -> { name: "Read 20m", targetPerWeek: 5 }
    function parseHabitSpec(raw) {
        const tokens = raw.trim().split(/\s+/).filter(Boolean)
        const words = []
        let targetPerWeek = 7
        for (const tok of tokens) {
            const m = /^([1-7])(?:\/w(?:k)?|x)$/i.exec(tok)
            if (m) {
                targetPerWeek = Number(m[1])
                continue
            }
            words.push(tok)
        }
        return {
            name: words.join(" ").trim(),
            targetPerWeek: targetPerWeek
        }
    }

    function commitPrompt() {
        const raw = promptInput.text.trim()
        const mode = promptMode
        promptMode = ""
        promptInput.text = ""
        promptInput.focus = false
        reclaimFocus()
        if (!raw) return

        const spec = parseHabitSpec(raw)
        if (!spec.name) return

        if (mode === "newHabit") {
            const created = Planner.addHabit(spec.name, { targetPerWeek: spec.targetPerWeek })
            if (created) {
                showArchived = false
                const idx = visibleHabits.findIndex(h => h.id === created.id)
                if (idx >= 0) habitIdx = idx
            }
        } else if (mode === "editHabit" && selectedHabit) {
            Planner.updateHabit(selectedHabit.id, {
                name: spec.name,
                targetPerWeek: spec.targetPerWeek
            })
            Sounds.play("done")
        }
    }

    function stepMonth(delta) {
        const cur = Planner.toDate(viewMonthDate || Planner.today) || new Date()
        const td = Planner.toDate(Planner.today) || new Date()
        const next = new Date(cur.getFullYear(), cur.getMonth() + delta, 1)
        const maxMonth = td.getFullYear() * 12 + td.getMonth()
        const nextMonth = next.getFullYear() * 12 + next.getMonth()
        if (nextMonth > maxMonth)
            return
        const pad = n => (n < 10 ? "0" : "") + n
        const str = next.getFullYear() + "-" + pad(next.getMonth() + 1) + "-01"
        viewMonthDate = str
        if (str.slice(0, 7) === Planner.today.slice(0, 7))
            focusedDate = Planner.today
        else
            focusedDate = str
        Sounds.play("slide")
    }

    function jumpToCurrentMonth() {
        viewMonthDate = Planner.today
        focusedDate = Planner.today
        Sounds.play("slide")
    }

    function moveFocusedDate(deltaDays) {
        const base = focusedDate || Planner.today
        const next = Planner.addDays(base, deltaDays)
        if (next > Planner.today)
            return
        focusedDate = next
        if (next.slice(0, 7) !== activeMonthKey)
            viewMonthDate = next.slice(0, 7) + "-01"
    }

    function openEditCurrent() {
        if (!selectedHabit) return
        const init = selectedHabit.name + (selectedHabit.targetPerWeek < 7 ? (" " + selectedHabit.targetPerWeek + "/w") : "")
        openPrompt("editHabit", init)
    }

    function handleKey(event): bool {
        if (textInputActive)
            return false
        const k = event.key
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0

        if (k === Qt.Key_U && Planner.canUndo) {
            Planner.undo()
            return true
        }
        if ((shift && k === Qt.Key_N) || k === Qt.Key_A || k === Qt.Key_Slash) {
            openPrompt("newHabit", "")
            return true
        }
        if (k === Qt.Key_BracketLeft) {
            stepMonth(-1)
            return true
        }
        if (k === Qt.Key_BracketRight) {
            stepMonth(1)
            return true
        }
        if (k === Qt.Key_0) {
            jumpToCurrentMonth()
            return true
        }

        if (focusPane === "list") {
            if (k === Qt.Key_Down || k === Qt.Key_J) {
                if (visibleHabits.length > 0) {
                    habitIdx = Math.min(visibleHabits.length - 1, habitIdx + 1)
                    habitList.positionViewAtIndex(habitIdx, ListView.Contain)
                }
                return true
            }
            if (k === Qt.Key_Up || k === Qt.Key_K) {
                if (visibleHabits.length > 0) {
                    habitIdx = Math.max(0, habitIdx - 1)
                    habitList.positionViewAtIndex(habitIdx, ListView.Contain)
                }
                return true
            }
            if (!selectedHabit)
                return false
            if (k === Qt.Key_Space || k === Qt.Key_Return || k === Qt.Key_Enter) {
                Planner.toggleHabit(selectedHabit.id, Planner.today)
                return true
            }
            if (k === Qt.Key_Right || k === Qt.Key_L) {
                focusPane = "detail"
                if (focusedDate.slice(0, 7) !== activeMonthKey)
                    focusedDate = onCurrentMonth ? Planner.today : (activeMonthKey + "-01")
                Sounds.play("slide")
                return true
            }
            if (k === Qt.Key_E) {
                openEditCurrent()
                return true
            }
            if (shift && k === Qt.Key_A) {
                Planner.archiveHabit(selectedHabit.id, !selectedHabit.archived)
                Sounds.play("slide")
                return true
            }
            if (k === Qt.Key_D || k === Qt.Key_X || k === Qt.Key_Delete) {
                Planner.deleteHabit(selectedHabit.id)
                return true
            }
            return false
        }

        // Detail calendar pane navigation
        if (!selectedHabit) {
            focusPane = "list"
            return true
        }
        if (k === Qt.Key_Backspace) {
            focusPane = "list"
            Sounds.play("slide")
            return true
        }
        if (k === Qt.Key_Left || k === Qt.Key_H) {
            const d = Planner.toDate(focusedDate) || new Date()
            if ((d.getDay() + 6) % 7 === 0) {
                focusPane = "list"
                Sounds.play("slide")
            } else {
                moveFocusedDate(-1)
            }
            return true
        }
        if (k === Qt.Key_Right || k === Qt.Key_L) {
            moveFocusedDate(1)
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_K) {
            moveFocusedDate(-7)
            return true
        }
        if (k === Qt.Key_Down || k === Qt.Key_J) {
            moveFocusedDate(7)
            return true
        }
        if (k === Qt.Key_Space || k === Qt.Key_Return || k === Qt.Key_Enter) {
            if (focusedDate <= Planner.today)
                Planner.toggleHabit(selectedHabit.id, focusedDate)
            return true
        }
        if (k === Qt.Key_T) {
            Planner.toggleHabit(selectedHabit.id, Planner.today)
            return true
        }
        if (k === Qt.Key_E) {
            openEditCurrent()
            return true
        }
        if (shift && k === Qt.Key_A) {
            Planner.archiveHabit(selectedHabit.id, !selectedHabit.archived)
            focusPane = "list"
            Sounds.play("slide")
            return true
        }
        if (k === Qt.Key_D || k === Qt.Key_X || k === Qt.Key_Delete) {
            Planner.deleteHabit(selectedHabit.id)
            focusPane = "list"
            return true
        }
        return false
    }

    Row {
        anchors.fill: parent
        spacing: 12

        // ── Left Habit Rail ──────────────────────────────────────────────────
        Column {
            id: leftRail
            width: Math.min(230, Math.round(parent.width * 0.31))
            height: parent.height
            spacing: 8

            Item {
                width: parent.width
                height: 24

                Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: tab.showArchived ? "ARCHIVED" : "HABITS"
                    color: Theme.fgMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(9)
                    font.bold: true
                    font.letterSpacing: 1.2
                }

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4

                    Rectangle {
                        width: archTxt.implicitWidth + 10; height: 20; radius: Theme.r(6)
                        color: tab.showArchived ? Qt.alpha(Theme.accent, 0.2) : Qt.alpha(Theme.fg, archMa.containsMouse ? 0.14 : 0.06)
                        Text {
                            id: archTxt; anchors.centerIn: parent
                            text: tab.showArchived ? "Active" : "Arch"
                            color: tab.showArchived ? Theme.accent : Theme.fgFaint
                            font.pixelSize: Theme.fs(9)
                        }
                        MouseArea {
                            id: archMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: { tab.showArchived = !tab.showArchived; Sounds.play("slide") }
                        }
                    }

                    Rectangle {
                        width: 22; height: 20; radius: Theme.r(6)
                        color: Qt.alpha(Theme.accent, newHabMa.containsMouse ? 0.28 : 0.16)
                        Text { anchors.centerIn: parent; text: "+"; color: Theme.accent; font.pixelSize: Theme.fs(12); font.bold: true }
                        MouseArea {
                            id: newHabMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: tab.openPrompt("newHabit", "")
                        }
                    }
                }
            }

            Item {
                width: parent.width
                height: parent.height - 32

                Text {
                    visible: tab.visibleHabits.length === 0
                    anchors.centerIn: parent
                    width: parent.width - 12
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: tab.showArchived ? "No archived habits" : "No habits yet.\nClick + to start a streak."
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                }

                ListView {
                    id: habitList
                    anchors.fill: parent
                    clip: true
                    spacing: 5
                    boundsBehavior: Flickable.StopAtBounds
                    model: tab.visibleHabits

                    delegate: Rectangle {
                        id: hItem
                        required property var modelData
                        required property int index
                        readonly property bool chosen: tab.selectedHabit !== null && tab.selectedHabit.id === modelData.id
                        readonly property var st: { Planner.revision; return Planner.habitStatsOf(modelData) }

                        width: habitList.width
                        height: 58
                        radius: Theme.r(10)
                        color: chosen
                            ? Qt.alpha(Theme.primary, tab.focusPane === "list" ? 0.18 : 0.12)
                            : (hMa.containsMouse ? Qt.alpha(Theme.fg, 0.06) : Qt.alpha(Theme.fg, 0.03))
                        border.width: chosen ? Theme.bw(1) : 0
                        border.color: chosen ? Qt.alpha(modelData.color, 0.65) : "transparent"

                        MouseArea {
                            id: hMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                tab.habitIdx = index
                                Sounds.play("slide")
                            }
                        }

                        Column {
                            anchors.fill: parent
                            anchors.margins: 9
                            spacing: 7

                            // Top row: quick today checkbox + name + streak badge
                            Item {
                                width: parent.width
                                height: 18

                                Rectangle {
                                    id: hChk
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 17; height: 17; radius: Theme.full(width)
                                    color: hItem.st && hItem.st.doneToday ? modelData.color : "transparent"
                                    border.width: Theme.bw(1.5)
                                    border.color: hItem.st && hItem.st.doneToday ? modelData.color : Qt.alpha(Theme.fg, 0.32)

                                    Text {
                                        visible: hItem.st !== null && hItem.st.doneToday
                                        anchors.centerIn: parent
                                        text: "󰄬"
                                        color: Theme.onAccent
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(10)
                                        font.bold: true
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -3
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            tab.habitIdx = index
                                            Planner.toggleHabit(modelData.id, Planner.today)
                                        }
                                    }
                                }

                                Text {
                                    anchors.left: hChk.right
                                    anchors.leftMargin: 7
                                    anchors.right: streakBadge.visible ? streakBadge.left : parent.right
                                    anchors.rightMargin: streakBadge.visible ? 6 : 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    text: modelData.name
                                    color: hItem.chosen ? Theme.fg : Theme.fgMuted
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: hItem.chosen ? Font.Medium : Font.Normal
                                }

                                Row {
                                    id: streakBadge
                                    visible: hItem.st !== null && hItem.st.streak > 0
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 2

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "󰈸"
                                        color: modelData.color
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(10)
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: hItem.st ? String(hItem.st.streak) : ""
                                        color: hItem.chosen ? Theme.fg : Theme.fgMuted
                                        font.family: Theme.fontFamilyNum
                                        font.pixelSize: Theme.fs(10)
                                        font.features: ({ "tnum": 1 })
                                    }
                                }
                            }

                            // Bottom row: Mon–Sun 7-day dots + weekly tally
                            Item {
                                width: parent.width
                                height: 14

                                Row {
                                    anchors.left: parent.left
                                    anchors.leftMargin: 2
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 5

                                    Repeater {
                                        model: tab.currentWeekDates

                                        Rectangle {
                                            required property string modelData
                                            readonly property bool done: {
                                                Planner.revision
                                                return Planner.habitDoneOn(hItem.modelData, modelData)
                                            }
                                            readonly property bool isToday: modelData === Planner.today
                                            readonly property bool isFuture: modelData > Planner.today

                                            width: 9; height: 9; radius: Theme.full(width)
                                            color: done ? hItem.modelData.color
                                                : Qt.alpha(Theme.fg, isFuture ? 0.05 : 0.14)
                                            border.width: isToday && !done ? Theme.bw(1) : 0
                                            border.color: hItem.modelData.color
                                        }
                                    }
                                }

                                Text {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: hItem.st ? (hItem.st.weekDone + "/" + hItem.st.targetPerWeek) : ""
                                    color: Theme.fgFaint
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(9)
                                    font.features: ({ "tnum": 1 })
                                }
                            }
                        }
                    }
                }
            }
        }

        // Subtle vertical divider
        Rectangle {
            width: 1
            height: parent.height
            color: Theme.surfaceBorder
        }

        // ── Right Habit Detail & Interactive Monthly Calendar ────────────────
        Column {
            id: rightCol
            width: Math.max(220, parent.width - leftRail.width - 25)
            height: parent.height
            spacing: 8

            // Inline prompt bar
            Rectangle {
                visible: tab.promptMode !== ""
                width: parent.width
                height: 32
                radius: Theme.r(9)
                color: Qt.alpha(Theme.accent, 0.12)
                border.width: Theme.bw(1)
                border.color: Theme.accent

                Text {
                    id: prLbl
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: tab.promptMode === "editHabit" ? "Edit Habit:" : "New Habit:"
                    color: Theme.accent
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                    font.weight: Font.Medium
                }

                TextInput {
                    id: promptInput
                    anchors.left: prLbl.right
                    anchors.leftMargin: 8
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.fg
                    selectionColor: Qt.alpha(Theme.accent, 0.35)
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                    onAccepted: tab.commitPrompt()
                    Keys.onEscapePressed: event => { tab.cancelPrompt(); event.accepted = true }

                    Text {
                        visible: promptInput.text === ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Name [5/w]  (e.g. Workout 4/w, Read 20 pages)"
                        color: Theme.fgFaint
                        font: promptInput.font
                    }
                }
            }

            // Undo banner
            Rectangle {
                visible: Planner.canUndo
                width: parent.width
                height: 26
                radius: Theme.r(8)
                color: Qt.alpha(Theme.fg, 0.08)

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.right: undoBtn.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    elide: Text.ElideRight
                    text: "Deleted \"" + Planner.undoTitle + "\""
                    color: Theme.fgMuted
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                }

                Text {
                    id: undoBtn
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Undo"
                    color: Theme.accent
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                    font.weight: Font.Medium

                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -4
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Planner.undo()
                    }
                }
            }

            // Empty placeholder
            Item {
                visible: tab.selectedHabit === null
                width: parent.width
                height: Math.max(80, parent.height - y)

                Column {
                    anchors.centerIn: parent
                    spacing: 10

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "Build streaks and track daily or weekly consistency"
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                    }

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: chTxt.implicitWidth + 24; height: 28; radius: Theme.r(8)
                        color: Theme.accent
                        Text {
                            id: chTxt; anchors.centerIn: parent
                            text: "+ New Habit"
                            color: Theme.onAccent
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.Medium
                        }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: tab.openPrompt("newHabit", "")
                        }
                    }
                }
            }

            // ── Hero Habit Stats Card ────────────────────────────────────────
            Rectangle {
                visible: tab.selectedHabit !== null
                width: parent.width
                height: heroCol.implicitHeight + 20
                radius: Theme.r(14)
                color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.045)
                border.width: Theme.bw(1)
                border.color: Theme.surfaceBorder

                Column {
                    id: heroCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 11
                    spacing: 9

                    // Title + Today check pill + actions
                    Item {
                        width: parent.width
                        height: 24

                        Row {
                            anchors.left: parent.left
                            anchors.right: heroActs.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 7

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 8; height: 8; radius: Theme.full(width)
                                color: tab.selectedHabit ? tab.selectedHabit.color : Theme.accent
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, parent.width - 78)
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                text: tab.selectedHabit ? tab.selectedHabit.name : ""
                                color: Theme.fg
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(14)
                                font.weight: Font.DemiBold
                            }
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: freqTxt.implicitWidth + 10; height: 18; radius: Theme.r(5)
                                color: Qt.alpha(Theme.fg, 0.08)
                                Text {
                                    id: freqTxt; anchors.centerIn: parent
                                    text: tab.selectedHabit
                                        ? (tab.selectedHabit.targetPerWeek >= 7 ? "Daily" : (tab.selectedHabit.targetPerWeek + "×/wk"))
                                        : ""
                                    color: Theme.fgMuted
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(9)
                                    font.weight: Font.Medium
                                }
                            }
                        }

                        Row {
                            id: heroActs
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 5

                            Rectangle {
                                width: todayBtnRow.implicitWidth + 14; height: 22; radius: Theme.r(7)
                                color: tab.selectedStats && tab.selectedStats.doneToday
                                    ? (tab.selectedHabit ? tab.selectedHabit.color : Theme.accent)
                                    : Qt.alpha(Theme.fg, tdBtnMa.containsMouse ? 0.16 : 0.09)
                                Row {
                                    id: todayBtnRow
                                    anchors.centerIn: parent
                                    spacing: 4
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: tab.selectedStats && tab.selectedStats.doneToday ? "󰄬" : "󰄰"
                                        color: tab.selectedStats && tab.selectedStats.doneToday ? Theme.onAccent : Theme.fgMuted
                                        font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11)
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: tab.selectedStats && tab.selectedStats.doneToday ? "Done today" : "Mark today"
                                        color: tab.selectedStats && tab.selectedStats.doneToday ? Theme.onAccent : Theme.fg
                                        font.family: Theme.fontFamilySans; font.pixelSize: Theme.fs(10); font.weight: Font.Medium
                                    }
                                }
                                MouseArea {
                                    id: tdBtnMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (tab.selectedHabit) Planner.toggleHabit(tab.selectedHabit.id, Planner.today)
                                }
                            }

                            Rectangle {
                                width: 22; height: 22; radius: Theme.r(6)
                                color: Qt.alpha(Theme.fg, edMa.containsMouse ? 0.16 : 0.07)
                                Text { anchors.centerIn: parent; text: "󰏫"; color: Theme.fgMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11) }
                                MouseArea {
                                    id: edMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: tab.openEditCurrent()
                                }
                            }

                            Rectangle {
                                width: 22; height: 22; radius: Theme.r(6)
                                color: Qt.alpha(Theme.fg, arMa.containsMouse ? 0.16 : 0.07)
                                Text { anchors.centerIn: parent; text: "󰀼"; color: Theme.fgMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11) }
                                MouseArea {
                                    id: arMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (tab.selectedHabit) {
                                        Planner.archiveHabit(tab.selectedHabit.id, !tab.selectedHabit.archived)
                                        Sounds.play("slide")
                                    }
                                }
                            }

                            Rectangle {
                                width: 22; height: 22; radius: Theme.r(6)
                                color: Qt.alpha(Theme.alert, delMa.containsMouse ? 0.22 : 0.08)
                                Text { anchors.centerIn: parent; text: "󰆴"; color: delMa.containsMouse ? Theme.alert : Theme.fgFaint; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11) }
                                MouseArea {
                                    id: delMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (tab.selectedHabit) Planner.deleteHabit(tab.selectedHabit.id)
                                }
                            }
                        }
                    }

                    // 4 crisp stat columns
                    Row {
                        width: parent.width
                        spacing: 8

                        Repeater {
                            model: tab.selectedStats ? [
                                { label: "STREAK",    val: tab.selectedStats.streak + "d" },
                                { label: "BEST",      val: tab.selectedStats.bestStreak + "d" },
                                { label: "30D PACE",  val: tab.selectedStats.rate30Pct + "%" },
                                { label: "TOTAL",     val: String(tab.selectedStats.total) }
                            ] : []

                            Rectangle {
                                required property var modelData
                                width: Math.floor((heroCol.width - 24) / 4)
                                height: 38
                                radius: Theme.r(8)
                                color: Qt.alpha(Theme.fg, 0.04)

                                Column {
                                    anchors.centerIn: parent
                                    spacing: 1
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: modelData.val
                                        color: Theme.fg
                                        font.family: Theme.fontFamilyNum
                                        font.pixelSize: Theme.fs(14)
                                        font.weight: Font.DemiBold
                                        font.features: ({ "tnum": 1 })
                                    }
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: modelData.label
                                        color: Theme.fgFaint
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(8)
                                        font.bold: true
                                        font.letterSpacing: 1.0
                                    }
                                }
                            }
                        }
                    }

                    // This month's consistency bar
                    Column {
                        width: parent.width
                        spacing: 4

                        Item {
                            width: parent.width
                            height: 14
                            Text {
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                text: "This month · " + (tab.selectedStats ? tab.selectedStats.monthDone : 0) + " check-ins"
                                color: Theme.fgMuted
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                            }
                            Text {
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                text: (tab.selectedStats ? tab.selectedStats.monthPct : 0) + "%"
                                color: Theme.fg
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Medium
                                font.features: ({ "tnum": 1 })
                            }
                        }

                        SegmentedMeter {
                            width: parent.width
                            height: 18
                            segments: 28
                            value: tab.selectedStats ? tab.selectedStats.monthFraction : 0
                            fillColor: Theme.fg
                        }
                    }
                }
            }

            // ── Interactive Monthly Calendar Card ────────────────────────────
            Rectangle {
                id: calCard
                visible: tab.selectedHabit !== null
                width: parent.width
                height: Math.max(150, parent.height - y)
                radius: Theme.r(14)
                color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.04)
                border.width: Theme.bw(1)
                border.color: tab.focusPane === "detail" ? Qt.alpha(Theme.accent, 0.5) : Theme.surfaceBorder

                Column {
                    id: calCol
                    anchors.fill: parent
                    anchors.margins: 11
                    spacing: 7

                    // Month navigation header
                    Item {
                        width: parent.width
                        height: 24

                        Row {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 6

                            Rectangle {
                                width: 22; height: 22; radius: Theme.r(6)
                                color: Qt.alpha(Theme.fg, prevMoMa.containsMouse ? 0.16 : 0.07)
                                Text { anchors.centerIn: parent; text: "‹"; color: Theme.fg; font.pixelSize: Theme.fs(13) }
                                MouseArea {
                                    id: prevMoMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: tab.stepMonth(-1)
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Qt.formatDate(Planner.toDate(tab.viewMonthDate || Planner.today), "MMMM yyyy")
                                color: Theme.fg
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(12)
                                font.weight: Font.DemiBold
                            }

                            Rectangle {
                                width: 22; height: 22; radius: Theme.r(6)
                                opacity: tab.onCurrentMonth ? 0.35 : 1
                                color: Qt.alpha(Theme.fg, !tab.onCurrentMonth && nextMoMa.containsMouse ? 0.16 : 0.07)
                                Text { anchors.centerIn: parent; text: "›"; color: Theme.fg; font.pixelSize: Theme.fs(13) }
                                MouseArea {
                                    id: nextMoMa; anchors.fill: parent; hoverEnabled: true
                                    enabled: !tab.onCurrentMonth
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: tab.stepMonth(1)
                                }
                            }
                        }

                        Rectangle {
                            visible: !tab.onCurrentMonth
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: jumpTxt.implicitWidth + 12; height: 20; radius: Theme.r(6)
                            color: Qt.alpha(Theme.accent, jumpMa.containsMouse ? 0.25 : 0.15)
                            Text {
                                id: jumpTxt; anchors.centerIn: parent
                                text: "Today"
                                color: Theme.accent
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Medium
                            }
                            MouseArea {
                                id: jumpMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: tab.jumpToCurrentMonth()
                            }
                        }
                    }

                    // Mon–Sun weekday headers
                    Row {
                        width: parent.width
                        spacing: 4
                        readonly property int colW: Math.floor((width - 6 * 4) / 7)

                        Repeater {
                            model: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
                            Text {
                                required property string modelData
                                width: parent.colW
                                horizontalAlignment: Text.AlignHCenter
                                text: modelData
                                color: Theme.fgFaint
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(9)
                                font.bold: true
                            }
                        }
                    }

                    // 7-column day cell grid
                    Item {
                        id: gridBox
                        width: parent.width
                        height: Math.max(80, parent.height - y)

                        readonly property int cellW: Math.floor((width - 6 * 4) / 7)
                        readonly property int cellH: Math.max(20, Math.min(34,
                            Math.floor((height - (tab.monthRows - 1) * 4) / tab.monthRows)))

                        Grid {
                            anchors.horizontalCenter: parent.horizontalCenter
                            columns: 7
                            columnSpacing: 4
                            rowSpacing: 4

                            Repeater {
                                model: tab.monthCells

                                Rectangle {
                                    id: cell
                                    required property var modelData
                                    readonly property bool isDone: {
                                        Planner.revision
                                        return tab.selectedHabit !== null && Planner.habitDoneOn(tab.selectedHabit, modelData.date)
                                    }
                                    readonly property bool isToday: modelData.date === Planner.today
                                    readonly property bool isFuture: modelData.date > Planner.today
                                    readonly property bool isFocused: tab.focusPane === "detail" && tab.focusedDate === modelData.date
                                    readonly property color habitColor: tab.selectedHabit ? tab.selectedHabit.color : Theme.accent

                                    width: gridBox.cellW
                                    height: gridBox.cellH
                                    radius: Theme.r(7)
                                    opacity: isFuture ? 0.28 : (modelData.inMonth ? 1.0 : 0.48)
                                    color: isDone
                                        ? habitColor
                                        : (cMa.containsMouse && !isFuture ? Qt.alpha(Theme.fg, 0.14)
                                            : isToday ? Qt.alpha(Theme.accent, 0.14) : Qt.alpha(Theme.fg, 0.05))
                                    border.width: isFocused ? Theme.bw(1.5) : (isToday && !isDone ? Theme.bw(1) : 0)
                                    border.color: isFocused ? Theme.fg : habitColor

                                    Text {
                                        anchors.centerIn: parent
                                        text: String(Number(cell.modelData.date.slice(8)))
                                        color: cell.isDone ? Theme.onAccent
                                            : cell.isToday ? Theme.fg : Theme.fgMuted
                                        font.family: Theme.fontFamilyNum
                                        font.pixelSize: Theme.fs(11)
                                        font.weight: cell.isDone || cell.isToday ? Font.DemiBold : Font.Normal
                                        font.features: ({ "tnum": 1 })
                                    }

                                    MouseArea {
                                        id: cMa
                                        anchors.fill: parent
                                        enabled: !cell.isFuture
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (!tab.selectedHabit || cell.isFuture) return
                                            tab.focusPane = "detail"
                                            tab.focusedDate = cell.modelData.date
                                            Planner.toggleHabit(tab.selectedHabit.id, cell.modelData.date)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
