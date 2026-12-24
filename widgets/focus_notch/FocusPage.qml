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

// The Focus page of the focus notch: the task in hand with its timer, and the time tracked
// today and this week. Its state and actions come from the notch, passed in as `notch`.
Item {
    id: page

    // the notch that owns the state and the actions this page shows
    required property var notch

    // Right pane mode: "" = auto (Steps when focused task has subtasks, else Tracked), "steps" | "tracked"
    property string rightView: ""
    readonly property bool showSteps: notch.focusOn && TaskFocus.item !== null
        && (rightView === "steps" || (rightView === "" && notch.focusSubTotal > 0))

    onVisibleChanged: if (visible) rightView = ""

    // Keyboard controls for Focus page: Space pauses/resumes (or starts next task),
    // d/Enter completes focused task (or starts next), x stops the timer.
    function handleKey(event): bool {
        if (stepInput.activeFocus)
            return false
        const k = event.key
        if (k === Qt.Key_Space) {
            if (notch.focusOn) {
                Sounds.play("toggle")
                TaskFocus.toggle()
            } else if (notch.nextRow !== null) {
                Sounds.play("toggle")
                notch.focusRow(notch.nextRow)
            }
            return true
        }
        if (k === Qt.Key_D || k === Qt.Key_Return || k === Qt.Key_Enter) {
            if (notch.focusOn && notch.focusClearable) {
                Sounds.play("done")
                TaskFocus.complete()
            } else if (!notch.focusOn && notch.nextRow !== null) {
                Sounds.play("toggle")
                notch.focusRow(notch.nextRow)
            }
            return true
        }
        if (k === Qt.Key_X && notch.focusOn) {
            Sounds.play("close")
            TaskFocus.stop()
            return true
        }
        return false
    }

    // the task in focus: its timer and controls; with none, what the schedule offers
    Rectangle {
        id: focusCard
        x: 12
        width: 232
        height: parent.height - 12
        radius: Theme.r(14)
        color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.06)
        border.width: Theme.softSkin ? Theme.bw(1) : 0
        border.color: Theme.surfaceBorder

        // Soft skin ambient wash inside the elevated focus card (Needt notch look):
        // a subtle radial accent bloom from the upper-right corner, clipped to the card's shape.
        Canvas {
            id: cardWash
            anchors.fill: parent
            visible: Theme.softSkin

            readonly property color bloomColor: Theme.accent
            readonly property color rimColor: Theme.surfaceHighlight
            readonly property bool isLight: Theme.light
            readonly property real cardRadius: focusCard.radius
            onBloomColorChanged: requestPaint()
            onRimColorChanged: requestPaint()
            onIsLightChanged: requestPaint()
            onCardRadiusChanged: requestPaint()
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onVisibleChanged: if (visible) requestPaint()

            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                if (width <= 0 || height <= 0)
                    return
                const r = Math.min(cardRadius, width / 2, height / 2)
                ctx.save()
                ctx.beginPath()
                ctx.moveTo(r, 0)
                ctx.lineTo(width - r, 0)
                ctx.quadraticCurveTo(width, 0, width, r)
                ctx.lineTo(width, height - r)
                ctx.quadraticCurveTo(width, height, width - r, height)
                ctx.lineTo(r, height)
                ctx.quadraticCurveTo(0, height, 0, height - r)
                ctx.lineTo(0, r)
                ctx.quadraticCurveTo(0, 0, r, 0)
                ctx.closePath()
                ctx.clip()

                // Soft atmospheric tint from top-right fading cleanly into the charcoal card.
                const cx = width * 0.85
                const cy = height * 0.15
                const rad = Math.max(width, height) * 0.95
                const g = ctx.createRadialGradient(cx, cy, 0, cx, cy, rad)
                g.addColorStop(0, String(Qt.alpha(bloomColor, Theme.light ? 0.12 : 0.20)))
                g.addColorStop(0.55, String(Qt.alpha(bloomColor, Theme.light ? 0.04 : 0.06)))
                g.addColorStop(1, "#00000000")
                ctx.fillStyle = g
                ctx.fillRect(0, 0, width, height)

                // Delicate top specular catch-light.
                const gTop = ctx.createLinearGradient(0, 0, width, 0)
                gTop.addColorStop(0, "#00000000")
                gTop.addColorStop(0.15, String(rimColor))
                gTop.addColorStop(0.85, String(rimColor))
                gTop.addColorStop(1, "#00000000")
                ctx.strokeStyle = gTop
                ctx.lineWidth = 1
                ctx.beginPath()
                ctx.moveTo(0, 1.5)
                ctx.lineTo(width, 1.5)
                ctx.stroke()
                ctx.restore()
            }
        }

        Column {
            visible: notch.focusOn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 8

            Row {
                spacing: 12

                Ring {
                    fraction: notch.ringFraction
                    label: notch.ringLabel
                    size: 52
                    tint: notch.tint
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Row {
                        spacing: 6

                        Text {
                            text: notch.stripLabel
                            color: Qt.alpha(Theme.fg, 0.55)
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                        }
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6
                            height: 6
                            radius: Theme.r(3)
                            color: TaskFocus.running ? Theme.green : Theme.disabled
                        }
                    }
                    Text {
                        text: notch.clockText
                        color: Theme.fg
                        font.family: Theme.fontFamilyDisplay
                        font.pixelSize: Theme.fs(22)
                        font.bold: true
                        font.features: ({ "tnum": 1 })
                    }
                }
            }

            Text {
                width: parent.width
                text: TaskFocus.title
                color: Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(13)
                font.weight: Font.DemiBold
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            // a block of the schedule counts down, any other task shows its total; subtasks show step count
            Text {
                width: parent.width
                text: {
                    const subPart = notch.focusSubTotal > 0 ? (notch.focusSubDone + "/" + notch.focusSubTotal + " steps") : ""
                    const timePart = notch.plannedMin > 0 ? notch.timeText
                        : "total " + notch.totalText + (TaskFocus.item && TaskFocus.item.time !== "" ? "  ·  due " + TaskFocus.item.time : "")
                    return subPart !== "" ? (subPart + "  ·  " + timePart) : timePart
                }
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: notch.plannedMin > 0 || notch.focusSubTotal > 0 ? Theme.fontFamilyNum : Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                font.features: ({ "tnum": 1 })
                elide: Text.ElideRight
            }
            Rectangle {
                visible: notch.focusSubTotal > 0
                width: parent.width
                height: 3
                radius: Theme.r(1.5)
                color: Qt.alpha(Theme.fg, 0.14)

                Rectangle {
                    width: parent.width * notch.focusSubProgress
                    height: parent.height
                    radius: parent.radius
                    color: notch.tint
                    Behavior on width { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                }
            }
        }

        Row {
            visible: notch.focusOn
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.margins: 12
            spacing: 8

            PillButton {
                label: TaskFocus.running ? "Pause" : "Resume"
                glyph: TaskFocus.running ? "󰏤" : "󰐊"
                onClicked: TaskFocus.toggle()
            }
            PillButton {
                visible: notch.focusClearable
                label: "Done"
                glyph: "󰄬"
                main: true
                onClicked: TaskFocus.complete()
            }
            IconButton {
                width: 28
                height: 28
                glyph: "󰓛"
                Accessible.name: "Stop"
                onClicked: TaskFocus.stop()
            }
        }

        // nothing in focus
        Column {
            visible: !notch.focusOn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 8

            Text {
                text: "Nothing in focus"
                color: Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(13)
                font.weight: Font.DemiBold
            }
            Text {
                width: parent.width
                text: notch.nextRow !== null ? "Next: " + notch.nextRow.title : "Nothing left today"
                color: Qt.alpha(Theme.fg, 0.6)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            PillButton {
                visible: notch.nextRow !== null
                label: "Focus"
                glyph: "󰐊"
                main: true
                onClicked: notch.focusRow(notch.nextRow)
            }
        }
    }

    // the time tracked today, most first, against the planned minutes where there are any
    Item {
        id: trackedList
        x: focusCard.x + focusCard.width + 14
        width: page.width - x - 18
        height: parent.height - 12

        Item {
            id: trackedHead
            width: parent.width
            height: 20

            Row {
                spacing: 10
                anchors.verticalCenter: parent.verticalCenter

                Text {
                    visible: notch.focusOn && TaskFocus.item !== null
                    text: notch.focusSubTotal > 0
                        ? ("Steps " + notch.focusSubDone + "/" + notch.focusSubTotal)
                        : "Steps"
                    color: page.showSteps ? Theme.fg : Qt.alpha(Theme.fg, stepsTabMa.containsMouse ? 0.7 : 0.4)
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                    font.weight: page.showSteps ? Font.DemiBold : Font.Normal

                    MouseArea {
                        id: stepsTabMa
                        anchors.fill: parent
                        anchors.margins: -3
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: page.rightView = "steps"
                    }
                }

                Text {
                    text: "Tracked today"
                    color: !page.showSteps ? (notch.focusOn && TaskFocus.item !== null ? Theme.fg : Qt.alpha(Theme.fg, 0.5))
                        : Qt.alpha(Theme.fg, trackedTabMa.containsMouse ? 0.7 : 0.4)
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                    font.weight: !page.showSteps && notch.focusOn && TaskFocus.item !== null ? Font.DemiBold : Font.Normal

                    MouseArea {
                        id: trackedTabMa
                        anchors.fill: parent
                        anchors.margins: -3
                        enabled: notch.focusOn && TaskFocus.item !== null
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: page.rightView = "tracked"
                    }
                }
            }
            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                visible: !page.showSteps
                text: notch.fmtMin(notch.tracked.today) + " today  ·  " + notch.fmtMin(notch.tracked.week) + " this week"
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(11)
            }
        }

        // Ordered checklist for the active focused task (sets/reps stepper + reorder + add step)
        Item {
            visible: page.showSteps
            y: trackedHead.height + 4
            width: parent.width
            height: trackedList.height - y

            ListView {
                id: stepList
                width: parent.width
                height: parent.height - stepAddRow.height - 4
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: notch.focusSubtasks

                delegate: Item {
                    id: fSub
                    required property var modelData
                    required property int index

                    width: stepList.width
                    height: 26

                    HoverHandler { id: fSubHover }

                    Rectangle {
                        anchors.fill: parent
                        anchors.topMargin: 1
                        anchors.bottomMargin: 1
                        radius: Theme.r(6)
                        color: fSubHover.hovered ? Qt.alpha(Theme.fg, 0.07) : "transparent"
                    }

                    Text {
                        id: fNum
                        anchors.left: parent.left
                        anchors.leftMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16
                        text: (fSub.modelData.order + 1) + "."
                        color: Qt.alpha(Theme.fg, 0.35)
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10)
                    }

                    Rectangle {
                        id: fChk
                        anchors.left: fNum.right
                        anchors.leftMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        width: 13
                        height: 13
                        radius: Theme.r(4)
                        color: fSub.modelData.done ? Theme.accent : "transparent"
                        border.width: Theme.bw(1.4)
                        border.color: fSub.modelData.done ? Theme.accent : Qt.alpha(Theme.fg, 0.4)
                    }

                    MouseArea {
                        anchors.left: parent.left
                        anchors.right: fRight.left
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Todo.toggleSubtask(fSub.modelData)
                    }

                    Text {
                        anchors.left: fChk.right
                        anchors.leftMargin: 8
                        anchors.right: fRight.left
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: fSub.modelData.displayTitle
                        elide: Text.ElideRight
                        color: fSub.modelData.done ? Qt.alpha(Theme.fg, 0.38) : Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                        font.strikeout: fSub.modelData.done
                    }

                    Row {
                        id: fRight
                        anchors.right: parent.right
                        anchors.rightMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Row {
                            visible: fSubHover.hovered
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Text {
                                width: 14
                                horizontalAlignment: Text.AlignHCenter
                                text: "↑"
                                opacity: fSub.index > 0 ? 1 : 0.25
                                color: fUpMa.containsMouse ? Theme.accent : Qt.alpha(Theme.fg, 0.65)
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                MouseArea {
                                    id: fUpMa
                                    anchors.fill: parent
                                    anchors.margins: -2
                                    enabled: fSub.index > 0
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Todo.moveSubtask(TaskFocus.item, fSub.index, -1)
                                }
                            }
                            Text {
                                width: 14
                                horizontalAlignment: Text.AlignHCenter
                                text: "↓"
                                opacity: fSub.index + 1 < notch.focusSubTotal ? 1 : 0.25
                                color: fDnMa.containsMouse ? Theme.accent : Qt.alpha(Theme.fg, 0.65)
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                MouseArea {
                                    id: fDnMa
                                    anchors.fill: parent
                                    anchors.margins: -2
                                    enabled: fSub.index + 1 < notch.focusSubTotal
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Todo.moveSubtask(TaskFocus.item, fSub.index, 1)
                                }
                            }
                            Text {
                                width: 14
                                horizontalAlignment: Text.AlignHCenter
                                text: "×"
                                color: fRmMa.containsMouse ? Theme.red : Qt.alpha(Theme.fg, 0.55)
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(13)
                                MouseArea {
                                    id: fRmMa
                                    anchors.fill: parent
                                    anchors.margins: -2
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Todo.removeSubtask(fSub.modelData)
                                }
                            }
                        }

                        Rectangle {
                            visible: fSub.modelData.countTotal > 0
                            anchors.verticalCenter: parent.verticalCenter
                            width: fStepTxt.implicitWidth + 10
                            height: 17
                            radius: Theme.r(5)
                            color: fSub.modelData.done
                                ? Qt.alpha(Theme.accent, 0.22)
                                : Qt.alpha(Theme.fg, fStepMa.containsMouse ? 0.16 : 0.09)

                            Text {
                                id: fStepTxt
                                anchors.centerIn: parent
                                text: fSub.modelData.countDone + "/" + fSub.modelData.countTotal
                                color: fSub.modelData.countDone > 0 ? Theme.accent : Qt.alpha(Theme.fg, 0.7)
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                                font.bold: true
                            }
                            MouseArea {
                                id: fStepMa
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: mouse => Todo.stepSubtask(fSub.modelData, mouse.button === Qt.RightButton ? -1 : 1)
                            }
                        }
                    }
                }
            }

            Text {
                visible: notch.focusSubTotal === 0
                y: 8
                text: "No steps yet — add sets, reps, or checklist items below"
                color: Theme.fgFaint
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
            }

            Rectangle {
                id: stepAddRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 26
                radius: Theme.r(6)
                color: stepInput.activeFocus ? Qt.alpha(Theme.fg, 0.08) : Qt.alpha(Theme.fg, 0.03)

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.IBeamCursor
                    onClicked: stepInput.forceActiveFocus()
                }

                Text {
                    id: stepPlus
                    anchors.left: parent.left
                    anchors.leftMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: "+"
                    color: Theme.fgFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                }

                TextInput {
                    id: stepInput
                    anchors.left: stepPlus.right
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
                        if (TaskFocus.item && Todo.addSubtask(TaskFocus.item, text)) {
                            text = ""
                            Sounds.play("toggle")
                        }
                    }
                    Keys.onEscapePressed: {
                        text = ""
                        notch.focusKeys()
                    }

                    Text {
                        visible: stepInput.text === ""
                        text: "Add step (e.g. Supino 4x8)"
                        color: Theme.fgFaint
                        font: stepInput.font
                    }
                }
            }
        }

        Column {
            visible: !page.showSteps
            y: trackedHead.height + 4
            width: parent.width

            Repeater {
                model: notch.tracked.rows.slice(0, 5)

                Item {
                    id: trackedRow
                    required property var modelData
                    width: parent.width
                    height: 28

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - amount.implicitWidth - 12
                        text: trackedRow.modelData.title
                        color: trackedRow.modelData.focused ? Theme.fg : Qt.alpha(Theme.fg, 0.8)
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                        font.weight: trackedRow.modelData.focused ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                    }
                    Text {
                        id: amount
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: {
                            let p = trackedRow.modelData.planned
                            if (p <= 0) {
                                // Look up the task in notch.rows to grab its =estimate
                                const match = notch.rows.find(r => r.title === trackedRow.modelData.title)
                                if (match && match.task && match.task.estimate > 0)
                                    p = match.task.estimate
                            }
                            return notch.fmtMin(trackedRow.modelData.spent) + (p > 0 ? " / " + notch.fmtMin(p) : "")
                        }
                        color: Theme.fgMuted
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(11)
                    }
                }
            }
        }

        Text {
            visible: !page.showSteps && notch.tracked.rows.length === 0
            y: trackedHead.height + 12
            text: "No time tracked today"
            color: Theme.fgFaint
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(12)
        }
    }
}
