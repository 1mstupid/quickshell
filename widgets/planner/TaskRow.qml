import QtQuick
import "../../services"
import "../../services/Format.js" as Format
import "../../services/data"
import "../../services/data/NoteFormat.js" as NoteFormat

// Reusable task row shared by TodayTab, ProjectsTab, and InboxTab:
// renders tick checkbox, project dot/pill, title, tags, schedule/recurrence/priority/subtask badges,
// optional collapsible note, and optional inline expandable subtasks (with sets/count steppers).
Rectangle {
    id: row

    required property var task       // Planner task object (or null for unmaterialized routine slot)
    property var slot: null          // Optional routine slot when task === null
    property bool selected: false
    property bool showProject: true
    property bool showDue: false
    property bool subExpanded: false
    property bool noteExpanded: false
    property int selectedSubIdx: -1  // >= 0 highlights a specific subtask inside this row
    property bool focusActive: false
    property string refusedText: ""

    signal activated()
    signal openRequested()
    signal toggleTick(bool force)
    signal focusRequested()
    signal toggleExpandSub()
    signal toggleNote()
    signal editNoteRequested()
    signal editTaskRequested()
    signal deleteRequested()
    signal addSubRequested(string text)
    signal subInputFocusChanged(bool active)
    signal reclaimFocus()

    readonly property string titleText: task ? task.title : (slot ? slot.title : "")
    readonly property bool isDone: task ? task.done : false
    readonly property bool isLate: task !== null && !task.done && task.due !== "" && task.due < Planner.today
    readonly property var projectObj: task && task.projectId !== "" ? Planner.projectById(task.projectId) : null
    readonly property string timeLabel: {
        const s = task ? task.time : (slot ? slot.time : "")
        const e = task ? task.endTime : (slot ? slot.endTime : "")
        if (!s) return ""
        const fs = Format.fmtTimeStr(s, UserSettings.clock24)
        return e ? (fs + "–" + Format.fmtTimeStr(e, UserSettings.clock24)) : fs
    }
    readonly property int estMin: task ? task.estimate : (slot ? slot.minutes : 0)
    readonly property int subTotal: {
        if (task) return task.subTotal || 0
        if (slot) return Planner.subtasksFor(slot.title).length
        return 0
    }
    // Convert QML color to CSS string for Qt RichText note preview.
    function _cssColor(c) {
        const r = Math.round(c.r * 255)
        const g = Math.round(c.g * 255)
        const b = Math.round(c.b * 255)
        if (c.a < 0.999)
            return "rgba(" + r + "," + g + "," + b + "," + c.a.toFixed(3) + ")"
        return "#" + ((1 << 24) | (r << 16) | (g << 8) | b).toString(16).slice(1)
    }

    function _toArray(v) {
        if (!v || typeof v === "string")
            return []
        if (Array.isArray(v))
            return v
        if (typeof v.length === "number") {
            const out = []
            for (let i = 0; i < v.length; i++)
                out.push(v[i])
            return out
        }
        return []
    }

    readonly property int subDone: task ? (task.subDone || 0) : 0
    readonly property var subList: task ? _toArray(task.subtasks) : []
    readonly property bool hasNote: !!(task && task.notes)
    readonly property bool isRecurring: !!(task && task.recurrence)
    readonly property var tags: task ? _toArray(task.tags) : []

    width: parent ? parent.width : 300
    height: mainCol.implicitHeight + 8
    radius: Theme.r(10)
    color: row.selected
        ? Qt.alpha(Theme.primary, Theme.light ? 0.13 : 0.16)
        : (rowHover.hovered ? Qt.alpha(Theme.fg, Theme.light ? 0.05 : 0.06) : "transparent")
    border.width: row.selected ? Theme.bw(1) : 0
    border.color: Qt.alpha(Theme.primary, 0.45)
    Behavior on color { ColorAnimation { duration: 100 } }

    HoverHandler { id: rowHover }

    Column {
        id: mainCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.topMargin: 4
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        spacing: 4

        // ── Main single-line task header ─────────────────────────────────────
        Item {
            width: parent.width
            height: 28

            MouseArea {
                anchors.left: tickBox.right
                anchors.right: metaRow.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                cursorShape: Qt.PointingHandCursor
                onClicked: row.activated()
                onDoubleClicked: row.openRequested()
            }

            // Checkbox / active focus ring
            Rectangle {
                id: tickBox
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: 16
                height: 16
                radius: Theme.full(width)
                color: row.isDone ? Theme.accent : "transparent"
                border.width: Theme.bw(row.focusActive ? 2 : 1.5)
                border.color: row.isDone || row.focusActive ? Theme.accent
                    : (row.task && row.task.priority === 1 ? Theme.alert
                        : row.task && row.task.priority === 2 ? Theme.primary
                        : Qt.alpha(Theme.fg, 0.38))
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    visible: row.isDone
                    anchors.centerIn: parent
                    text: "󰄬"
                    color: Theme.onAccent
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                }

                Rectangle {
                    visible: !row.isDone && row.focusActive
                    anchors.centerIn: parent
                    width: 6
                    height: 6
                    radius: Theme.full(width)
                    color: Theme.accent
                }

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    cursorShape: Qt.PointingHandCursor
                    onClicked: mouse => row.toggleTick((mouse.modifiers & Qt.ShiftModifier) !== 0)
                }
            }

            // Project color dot + Title + Tag pills
            Row {
                id: titleWrap
                anchors.left: tickBox.right
                anchors.leftMargin: 9
                anchors.right: metaRow.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Rectangle {
                    visible: row.showProject && row.projectObj !== null
                    anchors.verticalCenter: parent.verticalCenter
                    width: 6
                    height: 6
                    radius: Theme.full(width)
                    color: row.projectObj ? row.projectObj.color : Theme.accent
                }

                Text {
                    id: titleLbl
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, Math.max(60, titleWrap.width - (row.showProject && row.projectObj ? 12 : 0) - tagRow.width - (row.tags.length > 0 ? 6 : 0)))
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    text: row.refusedText !== "" ? row.refusedText : row.titleText
                    color: row.refusedText !== "" ? Theme.alert
                        : row.isDone ? Theme.fgFaint : Theme.fg
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                    font.weight: row.selected || row.focusActive ? Font.Medium : Font.Normal
                    font.strikeout: row.isDone && row.refusedText === ""
                }

                Row {
                    id: tagRow
                    visible: row.tags.length > 0 && row.refusedText === ""
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4

                    Repeater {
                        model: row.tags.slice(0, 2)

                        Rectangle {
                            required property string modelData
                            anchors.verticalCenter: parent.verticalCenter
                            width: tagTxt.implicitWidth + 8
                            height: 15
                            radius: Theme.r(5)
                            color: Qt.alpha(Theme.fg, 0.07)

                            Text {
                                id: tagTxt
                                anchors.centerIn: parent
                                text: "+" + modelData
                                color: Theme.fgFaint
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(9)
                            }
                        }
                    }
                }
            }

            // Right-hand metadata strip (project name, note dot, subtask pill, recurrence, time, due, priority)
            Row {
                id: metaRow
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Rectangle {
                    visible: row.showProject && row.projectObj !== null
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(82, prjTxt.implicitWidth + 10)
                    height: 16
                    radius: Theme.r(5)
                    color: row.projectObj ? Qt.alpha(row.projectObj.color, 0.14) : "transparent"

                    Text {
                        id: prjTxt
                        anchors.centerIn: parent
                        width: parent.width - 8
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: row.projectObj ? row.projectObj.name : ""
                        color: row.projectObj ? row.projectObj.color : Theme.fgMuted
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(9)
                        font.weight: Font.Medium
                    }
                }

                Text {
                    visible: row.hasNote
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰎞"
                    color: row.noteExpanded ? Theme.accent : Theme.fgFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)

                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -3
                        cursorShape: Qt.PointingHandCursor
                        onClicked: row.toggleNote()
                    }
                }

                Rectangle {
                    visible: row.task !== null && !row.isDone && row.subTotal === 0 && (row.task.progress || 0) > 0
                    anchors.verticalCenter: parent.verticalCenter
                    width: progBadgeTxt.implicitWidth + 10
                    height: 16
                    radius: Theme.r(5)
                    color: Qt.alpha(Theme.accent, progPillMa.containsMouse ? 0.24 : 0.14)

                    Text {
                        id: progBadgeTxt
                        anchors.centerIn: parent
                        text: row.task ? (row.task.progress + "%") : ""
                        color: Theme.accent
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(9)
                        font.bold: true
                        font.features: ({ "tnum": 1 })
                    }

                    MouseArea {
                        id: progPillMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: row.openRequested()
                    }
                }

                Rectangle {
                    visible: row.subTotal > 0
                    anchors.verticalCenter: parent.verticalCenter
                    width: subBadgeTxt.implicitWidth + 10
                    height: 16
                    radius: Theme.r(5)
                    color: row.subExpanded
                        ? Qt.alpha(Theme.accent, 0.20)
                        : Qt.alpha(Theme.fg, subPillMa.containsMouse ? 0.14 : 0.08)

                    Text {
                        id: subBadgeTxt
                        anchors.centerIn: parent
                        text: row.subDone + "/" + row.subTotal
                        color: row.subDone > 0 || row.subExpanded ? Theme.accent : Theme.fgMuted
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(9)
                        font.bold: true
                        font.features: ({ "tnum": 1 })
                    }

                    MouseArea {
                        id: subPillMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: row.toggleExpandSub()
                    }
                }

                Text {
                    visible: row.isRecurring
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰑖"
                    color: Theme.fgFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                }

                Text {
                    visible: row.timeLabel !== ""
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.timeLabel
                    color: row.focusActive ? Theme.accent : Theme.fgMuted
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(10)
                    font.features: ({ "tnum": 1 })
                }

                Text {
                    visible: row.timeLabel === "" && row.estMin > 0
                    anchors.verticalCenter: parent.verticalCenter
                    text: Format.fmtMinutes(row.estMin)
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(10)
                }

                Text {
                    visible: row.isLate || (row.showDue && row.task && row.task.due !== "")
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.task && row.task.due !== ""
                        ? (row.task.due === Planner.today ? "Today" : Qt.formatDate(Planner.toDate(row.task.due), "d MMM"))
                        : ""
                    color: row.isLate ? Theme.alert : Theme.fgFaint
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(10)
                }

                Text {
                    visible: row.task !== null && row.task.priority > 0
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.task ? ("p" + row.task.priority) : ""
                    color: row.task && row.task.priority === 1 ? Theme.alert : Theme.accent
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(10)
                    font.bold: true
                }
            }
        }

        // ── Collapsible Notes Drawer (bounded & scrollable for long notes) ───
        Rectangle {
            id: noteDrawer
            visible: row.noteExpanded && row.hasNote
            readonly property bool overflows: noteText.implicitHeight > 118
            width: parent.width - 24
            x: 24
            height: Math.min(144, noteText.implicitHeight + 14 + (overflows ? 20 : 0))
            radius: Theme.r(8)
            color: Qt.alpha(Theme.fg, 0.045)
            border.width: Theme.bw(1)
            border.color: Theme.surfaceBorder
            clip: true

            Flickable {
                id: noteFlick
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: noteDrawer.overflows ? noteMoreBar.top : parent.bottom
                anchors.margins: 7
                anchors.bottomMargin: noteDrawer.overflows ? 2 : 7
                clip: true
                flickableDirection: Flickable.VerticalFlick
                boundsBehavior: Flickable.StopAtBounds
                contentWidth: width
                contentHeight: noteText.implicitHeight + 2

                MouseArea {
                    width: noteFlick.width
                    height: Math.max(noteFlick.height, noteText.implicitHeight)
                    cursorShape: Qt.PointingHandCursor
                    onClicked: row.editNoteRequested()
                }

                Text {
                    id: noteText
                    width: noteFlick.width
                    textFormat: Text.RichText
                    wrapMode: Text.WordWrap
                    text: row.hasNote ? NoteFormat.toRichHtml(row.task.notes, {
                        fg: row._cssColor(Theme.fg),
                        fgMuted: row._cssColor(Theme.fgMuted),
                        fgFaint: row._cssColor(Theme.fgFaint),
                        accent: row._cssColor(Theme.accent),
                        codeBg: row._cssColor(Qt.alpha(Theme.fg, 0.09))
                    }) : ""
                    color: Theme.fgMuted
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                    onLinkActivated: link => Qt.openUrlExternally(link)
                }
            }

            // Compact footer cue when note exceeds inline drawer height
            Rectangle {
                id: noteMoreBar
                visible: noteDrawer.overflows
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 20
                color: Qt.alpha(Theme.bg, 0.35)

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Scroll or press Enter to read full note"
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(9.5)
                }
                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Open →"
                    color: Theme.accent
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(9.5)
                    font.weight: Font.Medium
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: row.openRequested()
                }
            }
        }

        // ── Expandable Ordered Subtasks ──────────────────────────────────────
        Column {
            visible: row.subExpanded
            width: parent.width - 24
            x: 24
            spacing: 2

            Repeater {
                model: row.subList

                Rectangle {
                    id: subItem
                    required property var modelData
                    required property int index
                    readonly property bool subSel: row.selectedSubIdx === index

                    width: parent ? parent.width : 0
                    height: Math.max(24, subTitle.implicitHeight + 8)
                    radius: Theme.r(6)
                    color: subSel ? Qt.alpha(Theme.accent, 0.16)
                        : (subHover.hovered ? Qt.alpha(Theme.fg, 0.05) : "transparent")
                    border.width: subSel ? Theme.bw(1) : 0
                    border.color: Qt.alpha(Theme.accent, 0.45)

                    HoverHandler { id: subHover }

                    Text {
                        id: subNum
                        anchors.left: parent.left
                        anchors.leftMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        width: 14
                        text: (subItem.index + 1) + "."
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(9)
                    }

                    Rectangle {
                        id: subCheck
                        anchors.left: subNum.right
                        anchors.leftMargin: 2
                        anchors.verticalCenter: parent.verticalCenter
                        width: 12
                        height: 12
                        radius: Theme.r(3)
                        color: subItem.modelData.done ? Theme.accent : "transparent"
                        border.width: Theme.bw(1.2)
                        border.color: subItem.modelData.done ? Theme.accent : Qt.alpha(Theme.fg, 0.4)

                        Text {
                            visible: subItem.modelData.done
                            anchors.centerIn: parent
                            text: "󰄬"
                            color: Theme.onAccent
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(8)
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Planner.toggleSubtask(subItem.modelData.id, row.task ? row.task.id : "")
                    }

                    Text {
                        id: subTitle
                        anchors.left: subCheck.right
                        anchors.leftMargin: 7
                        anchors.right: subRight.visible ? subRight.left : parent.right
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        wrapMode: Text.WordWrap
                        maximumLineCount: 3
                        elide: Text.ElideRight
                        text: subItem.modelData.displayTitle || subItem.modelData.title
                        color: subItem.modelData.done ? Theme.fgFaint : Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                        font.strikeout: subItem.modelData.done
                    }

                    Text {
                        id: subRight
                        visible: subItem.modelData.countTotal > 0
                        anchors.right: parent.right
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        text: subItem.modelData.countDone + "/" + subItem.modelData.countTotal
                        color: subItem.modelData.done ? Theme.accent : Theme.fgMuted
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10)
                        font.features: ({ "tnum": 1 })
                    }
                }
            }

            // Inline "+ Add step" row inside expanded subtasks
            Rectangle {
                width: parent ? parent.width : 0
                height: 24
                radius: Theme.r(6)
                color: subAddInput.activeFocus ? Qt.alpha(Theme.fg, 0.08) : Qt.alpha(Theme.fg, 0.03)

                TextInput {
                    id: subAddInput
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.fg
                    selectionColor: Qt.alpha(Theme.accent, 0.35)
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                    onActiveFocusChanged: row.subInputFocusChanged(activeFocus)
                    onAccepted: {
                        if (text.trim() !== "") {
                            row.addSubRequested(text.trim())
                            text = ""
                        }
                        focus = false
                        row.reclaimFocus()
                    }
                    Keys.onEscapePressed: event => {
                        text = ""
                        focus = false
                        row.reclaimFocus()
                        event.accepted = true
                    }

                    Text {
                        visible: subAddInput.text === ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: "+ Add step (e.g. Bench 4x8, Exercises 0/10)…"
                        color: Theme.fgFaint
                        font: subAddInput.font
                    }
                }
            }
        }
    }
}
