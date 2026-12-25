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

// The Day page of the focus notch: what is left to do today, tasks and schedule blocks
// together, with expandable ordered subtasks (sets/reps or checklist steps) and an add-task box.
// Its state and actions come from the notch, passed in as `notch`.
Item {
    id: page

    // the notch that owns the state and the actions this page shows
    required property var notch

    property int selectedIndex: 0
    // "due\ttitle" of the currently expanded task (empty = none expanded)
    property string expandedKey: ""
    // Brief inline refusal notice when Space/x is pressed before half the planned time is spent.
    property string refusedKey: ""
    property string refusedText: ""

    Timer {
        id: refusedTimer
        interval: 2200
        onTriggered: {
            page.refusedKey = ""
            page.refusedText = ""
        }
    }

    onSelectedIndexChanged: {
        if (refusedKey !== "") {
            refusedTimer.stop()
            refusedKey = ""
            refusedText = ""
        }
    }

    function rowKey(r) { return r ? (r.due + "\t" + r.title) : "" }

    // Flattened model combining top-level rows with expanded subtasks and an inline add-step row.
    readonly property var displayRows: {
        const out = []
        const rows = notch.rows
        for (let i = 0; i < rows.length; i++) {
            const r = rows[i]
            const key = rowKey(r)
            const exp = expandedKey !== "" && expandedKey === key
            const info = notch.rowSubInfo(r)
            out.push({ kind: "parent", row: r, key: key, expanded: exp, subInfo: info })
            if (exp) {
                const subs = r.task && Array.isArray(r.task.subtasks) ? r.task.subtasks : []
                for (let j = 0; j < subs.length; j++) {
                    out.push({
                        kind: "sub",
                        parentRow: r,
                        parentTask: r.task,
                        sub: subs[j],
                        subIdx: j,
                        subCount: subs.length,
                        key: key
                    })
                }
                out.push({ kind: "addSub", parentRow: r, parentTask: r.task, key: key })
            }
        }
        return out
    }

    onDisplayRowsChanged: {
        if (selectedIndex >= displayRows.length)
            selectedIndex = Math.max(0, displayRows.length - 1)
    }

    onVisibleChanged: {
        if (visible) {
            selectedIndex = 0
            refusedTimer.stop()
            refusedKey = ""
            refusedText = ""
        }
    }

    function focusInput() { input.forceActiveFocus() }

    function toggleExpand(r) {
        if (!r)
            return
        const k = rowKey(r)
        if (expandedKey === k) {
            expandedKey = ""
            Sounds.play("slide")
            return
        }
        // Materialize schedule slots on expand so template subtasks become live editable items
        if (r.kind === "slot")
            notch.ensureTask(r)
        expandedKey = k
        Sounds.play("page")
    }

    // Emitted by Shift+A / `s` to jump keyboard focus straight into the expanded task's "+ Add step" box.
    signal focusSubRequested()

    // Keyboard navigation for Day tasks and expanded subtasks:
    //   j/k or Up/Down : move selection
    //   Right/l/e      : expand/collapse subtasks of selected task
    //   Left/h         : collapse expanded subtasks
    //   Enter          : focus parent task, or toggle subtask
    //   Space/x        : tick parent (when clearable) or toggle subtask
    //   +/= and -      : step subtask sets/count up/down
    //   Shift+J/K or [ ]: reorder selected subtask up/down
    //   a or /         : focus add-task box
    //   Shift+A or s   : expand selected task and focus "+ Add step" box
    function handleKey(event): bool {
        if (input.activeFocus)
            return false
        const items = displayRows
        const n = items.length
        const k = event.key
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0

        if (n > 0) {
            const idx = Math.max(0, Math.min(n - 1, selectedIndex))
            const cur = items[idx]

            // Subtask reordering with Shift+Up/Down, Shift+K/J, or [ / ]
            if (cur.kind === "sub") {
                if ((shift && (k === Qt.Key_Up || k === Qt.Key_K)) || k === Qt.Key_BracketLeft) {
                    if (cur.subIdx > 0 && Todo.moveSubtask(cur.parentTask, cur.subIdx, -1)) {
                        selectedIndex = Math.max(0, idx - 1)
                        dayList.positionViewAtIndex(selectedIndex, ListView.Contain)
                    }
                    return true
                }
                if ((shift && (k === Qt.Key_Down || k === Qt.Key_J)) || k === Qt.Key_BracketRight) {
                    if (cur.subIdx + 1 < cur.subCount && Todo.moveSubtask(cur.parentTask, cur.subIdx, 1)) {
                        selectedIndex = Math.min(n - 1, idx + 1)
                        dayList.positionViewAtIndex(selectedIndex, ListView.Contain)
                    }
                    return true
                }
                if (k === Qt.Key_Plus || k === Qt.Key_Equal) {
                    Todo.stepSubtask(cur.sub, 1)
                    return true
                }
                if (k === Qt.Key_Minus) {
                    Todo.stepSubtask(cur.sub, -1)
                    return true
                }
                if (k === Qt.Key_Backspace || k === Qt.Key_Delete) {
                    Todo.removeSubtask(cur.sub)
                    return true
                }
            }

            if (k === Qt.Key_Right || k === Qt.Key_L || k === Qt.Key_E) {
                if (cur.kind === "parent") {
                    toggleExpand(cur.row)
                    return true
                }
            }
            if (k === Qt.Key_Left || k === Qt.Key_H) {
                if (expandedKey !== "") {
                    const pIdx = items.findIndex(it => it.kind === "parent" && it.key === expandedKey)
                    expandedKey = ""
                    if (pIdx >= 0)
                        selectedIndex = pIdx
                    Sounds.play("slide")
                    return true
                }
            }
            if (k === Qt.Key_Down || k === Qt.Key_J) {
                selectedIndex = Math.min(n - 1, idx + 1)
                dayList.positionViewAtIndex(selectedIndex, ListView.Contain)
                return true
            }
            if (k === Qt.Key_Up || k === Qt.Key_K) {
                selectedIndex = Math.max(0, idx - 1)
                dayList.positionViewAtIndex(selectedIndex, ListView.Contain)
                return true
            }
            if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                if (cur.kind === "parent") {
                    Sounds.play("toggle")
                    notch.focusRow(cur.row)
                    return true
                }
                if (cur.kind === "sub") {
                    Todo.toggleSubtask(cur.sub)
                    return true
                }
            }
            if (k === Qt.Key_Space || k === Qt.Key_X) {
                if (cur.kind === "parent") {
                    if (notch.rowClearable(cur.row)) {
                        Sounds.play("done")
                        notch.tickRow(cur.row)
                    } else {
                        const planned = cur.row.task && cur.row.task.estimate > 0
                            ? cur.row.task.estimate
                            : Schedule.minutesFor(cur.row.title)
                        const needed = Math.ceil(planned / 2)
                        const spent = Math.floor(notch.rowSpentMin(cur.row))
                        page.refusedKey = cur.key
                        page.refusedText = (spent > 0 ? notch.fmtMin(spent) : "0m") + " of " + notch.fmtMin(needed) + " needed"
                        refusedTimer.restart()
                    }
                    return true
                }
                if (cur.kind === "sub") {
                    Todo.toggleSubtask(cur.sub)
                    return true
                }
            }
        }
        if ((shift && k === Qt.Key_A) || k === Qt.Key_S) {
            if (n > 0) {
                const idx = Math.max(0, Math.min(n - 1, selectedIndex))
                const cur = items[idx]
                const parentRow = cur.kind === "parent" ? cur.row : cur.parentRow
                const parentKey = cur.kind === "parent" ? cur.key : cur.parentKey
                if (parentRow && expandedKey !== parentKey) {
                    if (parentRow.kind === "slot")
                        notch.ensureTask(parentRow)
                    expandedKey = parentKey
                }
                Qt.callLater(() => {
                    const addIdx = page.displayRows.findIndex(it => it.kind === "addSub")
                    if (addIdx >= 0)
                        dayList.positionViewAtIndex(addIdx, ListView.Contain)
                    page.focusSubRequested()
                })
                return true
            }
        }
        if (k === Qt.Key_A || k === Qt.Key_Slash) {
            focusInput()
            return true
        }
        return false
    }

    // what is left to do: tasks and the schedule's blocks, scrolling when long
    Item {
        id: todoList
        x: 12
        width: page.width - x - 18
        height: parent.height - 12

        Item {
            id: listHead
            width: parent.width
            height: 20

            Text {
                text: "Next"
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
            }
            Text {
                anchors.right: parent.right
                text: notch.leftText
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
            }
        }

        ListView {
            id: dayList
            y: listHead.height + 4
            width: parent.width
            height: todoList.height - y - addRow.height - 6
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: page.displayRows

            delegate: Item {
                id: delItem
                required property var modelData
                required property int index

                readonly property bool isParent: modelData.kind === "parent"
                readonly property bool isSub: modelData.kind === "sub"
                readonly property bool isAddSub: modelData.kind === "addSub"
                readonly property var rowObj: isParent ? modelData.row : null
                readonly property var subObj: isSub ? modelData.sub : null
                readonly property bool selected: page.selectedIndex === index

                width: dayList.width
                height: isParent ? 32 : 26

                // ── Top-level task or schedule slot ──────────────────────────
                Item {
                    id: parentBox
                    visible: delItem.isParent
                    anchors.fill: parent

                    readonly property bool isSlot: delItem.rowObj && delItem.rowObj.kind === "slot"
                    readonly property bool inFocus: delItem.rowObj !== null && TaskFocus.sameTask(delItem.rowObj)
                    readonly property bool isNow: delItem.rowObj !== null && delItem.rowObj.due === Todo.today && delItem.rowObj.title === Schedule.currentTitle
                    readonly property var subInfo: delItem.isParent ? delItem.modelData.subInfo : ({ done: 0, total: 0, progress: 0 })
                    readonly property bool expanded: delItem.isParent && delItem.modelData.expanded
                    readonly property color tint: !delItem.rowObj ? Theme.accent
                        : delItem.rowObj.late || delItem.rowObj.priority === 1 ? Theme.red
                        : delItem.rowObj.priority === 2 ? Theme.accent
                        : delItem.rowObj.priority === 3 ? Theme.secondary
                        : notch.titleTint(delItem.rowObj.title)
                    readonly property bool onScreen: delItem.y + delItem.height / 2 > dayList.contentY
                        && delItem.y + delItem.height / 2 < dayList.contentY + dayList.height

                    HoverHandler { id: rowHover }

                    Rectangle {
                        anchors.fill: parent
                        anchors.topMargin: 1
                        anchors.bottomMargin: 1
                        radius: Theme.r(8)
                        color: parentBox.inFocus ? Qt.alpha(Theme.accent, 0.14)
                             : parentBox.isNow ? Qt.alpha(Theme.accent, 0.07)
                             : rowHover.hovered || delItem.selected ? Qt.alpha(Theme.fg, 0.08) : "transparent"
                        border.width: delItem.selected ? Theme.bw(1) : 0
                        border.color: Qt.alpha(Theme.accent, 0.7)
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }

                    // clicking the row puts it in focus
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            page.selectedIndex = delItem.index
                            notch.focusRow(delItem.rowObj)
                        }
                        Accessible.role: Accessible.Button
                        Accessible.name: delItem.rowObj ? delItem.rowObj.title : ""
                        Accessible.ignored: !parentBox.onScreen
                    }

                    Rectangle {
                        id: dot
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        width: 16
                        height: 16
                        radius: Theme.r(8)
                        color: parentBox.inFocus ? parentBox.tint : "transparent"
                        border.width: Theme.bw(parentBox.isSlot ? 1.5 : 2)
                        border.color: parentBox.tint
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: dot.right
                        anchors.leftMargin: 12
                        anchors.right: subToggle.left
                        anchors.rightMargin: 8
                        text: delItem.rowObj ? delItem.rowObj.title : ""
                        color: Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                        font.weight: parentBox.inFocus || parentBox.isNow ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                    }

                    // Subtask progress pill / expand button (always shown if task has subtasks, else on hover)
                    Rectangle {
                        id: subToggle
                        readonly property bool hasSubs: parentBox.subInfo.total > 0
                        readonly property bool shown: hasSubs || parentBox.expanded || rowHover.hovered || delItem.selected
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.right: whenLabel.left
                        anchors.rightMargin: 8
                        width: shown ? (subToggleRow.implicitWidth + 10) : 0
                        height: 18
                        radius: Theme.r(6)
                        opacity: shown ? 1 : 0
                        color: parentBox.expanded ? Qt.alpha(Theme.accent, 0.22)
                             : subToggleMa.containsMouse ? Qt.alpha(Theme.fg, 0.14)
                             : hasSubs ? Qt.alpha(Theme.fg, 0.08) : "transparent"
                        Behavior on opacity { NumberAnimation { duration: 110 } }

                        Row {
                            id: subToggleRow
                            anchors.centerIn: parent
                            spacing: 4

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: parentBox.expanded ? "⌄" : (subToggle.hasSubs ? "›" : "+")
                                color: parentBox.expanded || parentBox.subInfo.done > 0 ? Theme.accent : Qt.alpha(Theme.fg, 0.65)
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                            }
                            Text {
                                visible: subToggle.hasSubs
                                anchors.verticalCenter: parent.verticalCenter
                                text: parentBox.subInfo.done + "/" + parentBox.subInfo.total
                                color: parentBox.subInfo.done > 0 ? Theme.accent : Qt.alpha(Theme.fg, 0.65)
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                                font.bold: true
                            }
                        }

                        MouseArea {
                            id: subToggleMa
                            anchors.fill: parent
                            anchors.margins: -3
                            enabled: subToggle.shown
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                page.selectedIndex = delItem.index
                                page.toggleExpand(delItem.rowObj)
                            }
                        }
                    }

                    Text {
                        id: whenLabel
                        readonly property bool refused: page.refusedKey !== "" && delItem.modelData && page.refusedKey === delItem.modelData.key
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.right: tick.left
                        anchors.rightMargin: 6
                        text: {
                            if (refused)
                                return page.refusedText
                            if (!delItem.rowObj)
                                return ""
                            const spent = notch.rowSpentMin(delItem.rowObj)
                            const planned = delItem.rowObj.task && delItem.rowObj.task.estimate > 0
                                ? delItem.rowObj.task.estimate
                                : Schedule.minutesFor(delItem.rowObj.title)
                            if (spent > 0 || planned > 0)
                                return (spent > 0 ? notch.fmtMin(Math.floor(spent)) : "0m") + (planned > 0 ? " / " + notch.fmtMin(planned) : "")
                            return notch.whenText(delItem.rowObj)
                        }
                        color: refused ? Theme.alert : (delItem.rowObj && delItem.rowObj.late ? Theme.red : Theme.fgFaint)
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(11)
                        font.features: ({ "tnum": 1 })
                    }

                    // nf-md-check: ticks parent task, shown on hover when clearable
                    Text {
                        id: tick
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        width: 16
                        horizontalAlignment: Text.AlignHCenter
                        text: "󰄬"
                        opacity: delItem.rowObj && rowHover.hovered && notch.rowClearable(delItem.rowObj) ? 1 : 0
                        color: tickMouse.containsMouse ? Theme.accent : Qt.alpha(Theme.fg, 0.7)
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconSize
                        Behavior on opacity { NumberAnimation { duration: 120 } }

                        MouseArea {
                            id: tickMouse
                            anchors.fill: parent
                            anchors.margins: -5
                            enabled: delItem.rowObj !== null && rowHover.hovered && notch.rowClearable(delItem.rowObj)
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: notch.tickRow(delItem.rowObj)
                        }
                    }

                    Item {
                        anchors.fill: tick
                        visible: parentBox.onScreen && delItem.rowObj !== null && notch.rowClearable(delItem.rowObj)
                        Accessible.role: Accessible.Button
                        Accessible.name: delItem.rowObj ? ("Done: " + delItem.rowObj.title) : ""
                    }
                }

                // ── Ordered Subtask Row ──────────────────────────────────────
                Item {
                    id: subBox
                    visible: delItem.isSub
                    anchors.fill: parent
                    anchors.leftMargin: 24

                    HoverHandler { id: subHover }

                    Rectangle {
                        anchors.fill: parent
                        anchors.topMargin: 1
                        anchors.bottomMargin: 1
                        radius: Theme.r(6)
                        color: subHover.hovered || delItem.selected ? Qt.alpha(Theme.fg, 0.07) : "transparent"
                        border.width: delItem.selected ? Theme.bw(1) : 0
                        border.color: Qt.alpha(Theme.accent, 0.6)
                    }

                    // Step order number (1., 2., 3...)
                    Text {
                        id: stepNum
                        anchors.left: parent.left
                        anchors.leftMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16
                        text: delItem.subObj ? ((delItem.subObj.order + 1) + ".") : ""
                        color: Qt.alpha(Theme.fg, 0.35)
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10)
                    }

                    Rectangle {
                        id: subCheck
                        anchors.left: stepNum.right
                        anchors.leftMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        width: 13
                        height: 13
                        radius: Theme.r(4)
                        color: delItem.subObj && delItem.subObj.done ? Theme.accent : "transparent"
                        border.width: Theme.bw(1.4)
                        border.color: delItem.subObj && delItem.subObj.done ? Theme.accent : Qt.alpha(Theme.fg, 0.4)
                        Behavior on color { ColorAnimation { duration: 110 } }
                    }

                    MouseArea {
                        anchors.left: parent.left
                        anchors.right: subRightRow.left
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            page.selectedIndex = delItem.index
                            Todo.toggleSubtask(delItem.subObj)
                        }
                    }

                    Text {
                        anchors.left: subCheck.right
                        anchors.leftMargin: 8
                        anchors.right: subRightRow.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: delItem.subObj ? delItem.subObj.displayTitle : ""
                        elide: Text.ElideRight
                        color: delItem.subObj && delItem.subObj.done ? Qt.alpha(Theme.fg, 0.38) : Qt.alpha(Theme.fg, 0.9)
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                        font.strikeout: delItem.subObj ? delItem.subObj.done : false
                    }

                    Row {
                        id: subRightRow
                        anchors.right: parent.right
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        // Reorder up/down + delete buttons (visible on hover or keyboard selection)
                        Row {
                            visible: subHover.hovered || delItem.selected
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Text {
                                width: 14
                                horizontalAlignment: Text.AlignHCenter
                                text: "↑"
                                opacity: delItem.isSub && delItem.modelData.subIdx > 0 ? 1 : 0.25
                                color: upMa.containsMouse ? Theme.accent : Qt.alpha(Theme.fg, 0.65)
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                MouseArea {
                                    id: upMa
                                    anchors.fill: parent
                                    anchors.margins: -2
                                    enabled: delItem.isSub && delItem.modelData.subIdx > 0
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Todo.moveSubtask(delItem.modelData.parentTask, delItem.modelData.subIdx, -1)
                                }
                            }
                            Text {
                                width: 14
                                horizontalAlignment: Text.AlignHCenter
                                text: "↓"
                                opacity: delItem.isSub && delItem.modelData.subIdx + 1 < delItem.modelData.subCount ? 1 : 0.25
                                color: dnMa.containsMouse ? Theme.accent : Qt.alpha(Theme.fg, 0.65)
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                MouseArea {
                                    id: dnMa
                                    anchors.fill: parent
                                    anchors.margins: -2
                                    enabled: delItem.isSub && delItem.modelData.subIdx + 1 < delItem.modelData.subCount
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Todo.moveSubtask(delItem.modelData.parentTask, delItem.modelData.subIdx, 1)
                                }
                            }
                            Text {
                                width: 14
                                horizontalAlignment: Text.AlignHCenter
                                text: "×"
                                color: rmMa.containsMouse ? Theme.red : Qt.alpha(Theme.fg, 0.55)
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(13)
                                MouseArea {
                                    id: rmMa
                                    anchors.fill: parent
                                    anchors.margins: -2
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Todo.removeSubtask(delItem.subObj)
                                }
                            }
                        }

                        // Set / count stepper pill (left-click +1, right-click -1)
                        Rectangle {
                            visible: delItem.subObj !== null && delItem.subObj.countTotal > 0
                            anchors.verticalCenter: parent.verticalCenter
                            width: stepPillTxt.implicitWidth + 10
                            height: 17
                            radius: Theme.r(5)
                            color: delItem.subObj && delItem.subObj.done
                                ? Qt.alpha(Theme.accent, 0.22)
                                : Qt.alpha(Theme.fg, stepPillMa.containsMouse ? 0.16 : 0.09)

                            Text {
                                id: stepPillTxt
                                anchors.centerIn: parent
                                text: delItem.subObj ? (delItem.subObj.countDone + "/" + delItem.subObj.countTotal) : ""
                                color: delItem.subObj && delItem.subObj.countDone > 0 ? Theme.accent : Qt.alpha(Theme.fg, 0.7)
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                                font.bold: true
                            }
                            MouseArea {
                                id: stepPillMa
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: mouse => Todo.stepSubtask(delItem.subObj, mouse.button === Qt.RightButton ? -1 : 1)
                            }
                        }
                    }
                }

                // ── Inline "+ Add step" row under expanded parent ────────────
                Rectangle {
                    id: addSubBox
                    visible: delItem.isAddSub
                    anchors.fill: parent
                    anchors.leftMargin: 24
                    anchors.topMargin: 1
                    anchors.bottomMargin: 1
                    radius: Theme.r(6)
                    color: subInput.activeFocus ? Qt.alpha(Theme.fg, 0.08) : Qt.alpha(Theme.fg, 0.03)

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.IBeamCursor
                        onClicked: subInput.forceActiveFocus()
                    }

                    Text {
                        id: subPlus
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: "+"
                        color: Qt.alpha(Theme.fg, 0.45)
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(12)
                    }

                    TextInput {
                        id: subInput
                        anchors.left: subPlus.right
                        anchors.leftMargin: 8
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        clip: true
                        selectByMouse: true
                        color: Theme.fg
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.bg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)

                        onAccepted: {
                            const clean = text.trim()
                            if (clean === "")
                                return
                            const target = delItem.modelData.parentTask || notch.ensureTask(delItem.modelData.parentRow)
                            if (target && Todo.addSubtask(target, clean)) {
                                text = ""
                                Sounds.play("toggle")
                            }
                        }
                        Keys.onEscapePressed: {
                            text = ""
                            notch.focusKeys()
                        }

                        Connections {
                            target: page
                            function onFocusSubRequested() {
                                if (delItem.isAddSub)
                                    subInput.forceActiveFocus()
                            }
                        }

                        Text {
                            visible: subInput.text === ""
                            text: "Add step (e.g. Supino 4x8 or Lista 0/15)"
                            color: Theme.fgFaint
                            font: subInput.font
                        }
                    }
                }
            }
        }

        // Subtle scroll cue when more tasks lie below the visible viewport.
        Rectangle {
            visible: dayList.contentHeight > dayList.height + 1
            anchors.right: dayList.right
            y: dayList.y + (dayList.contentY / Math.max(1, dayList.contentHeight)) * dayList.height
            width: 2
            height: Math.max(18, (dayList.height / Math.max(1, dayList.contentHeight)) * dayList.height)
            radius: 1
            color: Qt.alpha(Theme.fg, 0.28)
        }
        Rectangle {
            visible: dayList.contentHeight > dayList.height + 1 && !dayList.atYEnd
            x: dayList.x
            y: dayList.y + dayList.height - 16
            width: dayList.width
            height: 16
            gradient: Gradient {
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 1.0; color: Qt.alpha(Theme.notchBg, 0.9) }
            }
        }

        Text {
            visible: notch.rows.length === 0
            y: listHead.height + 12
            text: "Nothing left today"
            color: Theme.fgFaint
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(12)
        }

        // adds a task to today, typed in todo.md's own syntax: Call mom @16:30 =45m p2
        Rectangle {
            id: addRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 30
            radius: Theme.r(8)
            color: input.activeFocus ? Qt.alpha(Theme.fg, 0.08) : "transparent"
            Behavior on color { ColorAnimation { duration: 120 } }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.IBeamCursor
                onClicked: input.forceActiveFocus()
            }

            // the plus sits under the row dots
            Text {
                id: plus
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: 8
                width: 16
                horizontalAlignment: Text.AlignHCenter
                text: "󰐕"
                color: Theme.fgFaint
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconMd
            }
            TextInput {
                id: input
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: plus.right
                anchors.leftMargin: 12
                anchors.right: parent.right
                anchors.rightMargin: 10
                clip: true
                selectByMouse: true
                color: Theme.fg
                selectionColor: Theme.accent
                selectedTextColor: Theme.bg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)

                onAccepted: {
                    if (Todo.addTask(text))
                        text = ""
                }
                // Escape empties the box and gives the keys back; a second one closes the panel
                Keys.onEscapePressed: {
                    text = ""
                    notch.focusKeys()
                }

                Text {
                    visible: input.text === ""
                    text: "Add a task"
                    color: Theme.fgFaint
                    font: input.font
                }
            }
            // the syntax, faint, while the box is empty
            Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                anchors.rightMargin: 10
                visible: input.text === ""
                text: "@16:30  =45m  p2"
                color: Theme.fgFaint
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(11)
            }
        }
    }
}
