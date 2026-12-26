import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../../services/data"
import "../common"
import "../planner"

// Desktop Progress Indicator card: high-contrast segmented vertical-bar meter tracking
// active Goals (numeric, countdown, linked), Projects (with velocity forecast & 7-day delta),
// Weekly Task Pace, and legacy config.toml [progress] date countdowns. Supports "wide" (340 px, 30 bars) and
// "compact" (240 px, 20 bars) shapes via LayoutEditor (`s`). Click body to open the
// goal in PlannerPanel; click `…` or scroll wheel to cycle & pin goals.
PanelWindow {
    id: root

    screen: PillState.primaryScreen
    anchors {
        left: WidgetLayout.hasLeft("progress")
        right: WidgetLayout.hasRight("progress")
        top: WidgetLayout.hasTop("progress")
        bottom: WidgetLayout.hasBottom("progress")
    }
    margins {
        left: WidgetLayout.insetX("progress")
        right: WidgetLayout.insetX("progress")
        top: WidgetLayout.insetY("progress")
        bottom: WidgetLayout.insetY("progress")
    }

    readonly property string shape: WidgetLayout.shapeOf("progress")
    readonly property bool isCompact: shape === "compact"

    function sizeFor(name) {
        return name === "compact" ? [240, 148] : [340, 168]
    }

    implicitWidth: isCompact ? 240 : 340
    implicitHeight: card.height

    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-progress"
    mask: Region { item: card }

    Component.onCompleted: WidgetLayout.register("progress", root)

    visible: WidgetLayout.shown("progress") && !Overview.open

    IpcHandler {
        target: "progress"
        function toggle(): void { WidgetLayout.toggle("progress") }
    }

    property bool pickerOpen: false
    property real _lastWheelMs: 0

    readonly property var cards: Planner.progressCards || []
    readonly property int activeIndex: {
        if (cards.length === 0)
            return -1
        if (Planner.pinnedGoalKey !== "") {
            const idx = cards.findIndex(c => c.key === Planner.pinnedGoalKey)
            if (idx >= 0)
                return idx
        }
        return 0
    }
    readonly property var activeCard: activeIndex >= 0 ? cards[activeIndex] : ({
        key: "empty",
        kind: "weekly",
        title: "Progress Indicator",
        subtitle: "Add a project or tasks in Planner",
        percent: 0,
        fraction: 0,
        hasDelta: false,
        deltaPct: 0,
        deltaSign: 0,
        deltaLabel: "",
        accent: "",
        projectId: "",
        goalId: ""
    })

    function cycleCard(step) {
        if (cards.length <= 1)
            return
        const nextIdx = (activeIndex + step + cards.length) % cards.length
        Planner.pinGoal(cards[nextIdx].key)
        Sounds.play("toggle")
    }

    function openActiveInPlanner() {
        pickerOpen = false
        if (activeCard.kind === "goal" && activeCard.goalId)
            Planner.show("goals", activeCard.goalId)
        else if (activeCard.kind === "project" && activeCard.projectId)
            Planner.show("projects", activeCard.projectId)
        else
            Planner.show("today", "")
    }

    onVisibleChanged: {
        if (!visible)
            pickerOpen = false
    }

    Rectangle {
        id: card
        width: root.width
        height: col.implicitHeight + 2 * padY
        radius: Theme.cardRadius
        color: Qt.alpha(Theme.notchBg, Theme.barAlpha)
        border.width: Theme.bw(1)
        border.color: Theme.surfaceBorder

        readonly property int padX: root.isCompact ? 14 : 18
        readonly property int padY: root.isCompact ? 14 : 16

        Behavior on height {
            NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
        }

        GlowRing {
            topLeft: card.radius
            topRight: card.radius
            bottomLeft: card.radius
            bottomRight: card.radius
            strength: 0.26
            spread: 7
        }

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => {
                const now = Date.now()
                if (now - root._lastWheelMs < 180)
                    return
                if (event.angleDelta.y === 0)
                    return
                root._lastWheelMs = now
                root.cycleCard(event.angleDelta.y > 0 ? -1 : 1)
            }
        }

        Column {
            id: col
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: card.padX
            anchors.rightMargin: card.padX
            anchors.topMargin: card.padY
            spacing: 0

            // ── Header (Title + `…` goal menu) ─────────────────────────────
            Item {
                width: parent.width
                height: titleRow.implicitHeight

                MouseArea {
                    anchors.left: parent.left
                    anchors.right: menuBtn.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openActiveInPlanner()
                    Accessible.role: Accessible.Button
                    Accessible.name: "Open " + root.activeCard.title + " in Planner"
                }

                Row {
                    id: titleRow
                    anchors.left: parent.left
                    anchors.right: menuBtn.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 7

                    Rectangle {
                        visible: root.activeCard.accent !== ""
                        anchors.verticalCenter: parent.verticalCenter
                        width: 7
                        height: 7
                        radius: 4
                        color: root.activeCard.accent || Theme.accent
                    }

                    Text {
                        width: parent.width - (root.activeCard.accent !== "" ? 14 : 0)
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: root.activeCard.title
                        elide: Text.ElideRight
                        color: Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(root.isCompact ? 13 : 15)
                        font.weight: Font.DemiBold
                    }
                }

                // Top-right `…` button (toggles inline goal switcher)
                Rectangle {
                    id: menuBtn
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 24
                    height: 20
                    radius: Theme.r(6)
                    color: root.pickerOpen
                        ? Qt.alpha(Theme.accent, 0.2)
                        : menuMa.containsMouse ? Qt.alpha(Theme.fg, 0.1) : "transparent"

                    Row {
                        anchors.centerIn: parent
                        spacing: 2.5
                        Repeater {
                            model: 3
                            Rectangle {
                                width: 2.5
                                height: 2.5
                                radius: 1.5
                                color: root.pickerOpen ? Theme.accent : Theme.fgMuted
                            }
                        }
                    }

                    MouseArea {
                        id: menuMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.cards.length > 1)
                                root.pickerOpen = !root.pickerOpen
                            else
                                root.openActiveInPlanner()
                        }
                        Accessible.role: Accessible.Button
                        Accessible.name: "Switch progress goal"
                    }
                }
            }

            // ── Forecast / Pace Subtitle ───────────────────────────────────
            Item {
                width: parent.width
                height: root.isCompact ? 5 : 6
            }

            Text {
                width: parent.width
                textFormat: Text.PlainText
                text: root.activeCard.subtitle
                elide: Text.ElideRight
                maximumLineCount: root.isCompact ? 2 : 1
                wrapMode: root.isCompact ? Text.WordWrap : Text.NoWrap
                color: Theme.fgMuted
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(root.isCompact ? 11 : 12)

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openActiveInPlanner()
                }
            }

            // ── Hairline Divider ───────────────────────────────────────────
            Item {
                width: parent.width
                height: root.isCompact ? 10 : 12
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.surfaceBorder
            }

            Item {
                width: parent.width
                height: root.isCompact ? 10 : 12
            }

            // ── Main Stat Row (Big % + Outlined Delta Pill + Period Label) ─
            Item {
                width: parent.width
                height: statRow.implicitHeight

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openActiveInPlanner()
                }

                Row {
                    id: statRow
                    width: parent.width
                    spacing: root.isCompact ? 7 : 10

                    Text {
                        id: pctTxt
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.activeCard.percent + "%"
                        color: Theme.fg
                        font.family: Theme.fontFamilyDisplay
                        font.pixelSize: Theme.fs(root.isCompact ? 22 : 28)
                        font.weight: Font.Bold
                        font.features: ({ "tnum": 1 })
                    }

                    Rectangle {
                        id: deltaPill
                        visible: root.activeCard.hasDelta
                        anchors.verticalCenter: parent.verticalCenter
                        width: deltaPillRow.implicitWidth + (root.isCompact ? 12 : 16)
                        height: root.isCompact ? 20 : 22
                        radius: Theme.full(height)
                        color: "transparent"
                        border.width: Theme.bw(1)
                        border.color: root.activeCard.deltaSign < 0
                            ? Qt.alpha(Theme.alert, 0.7)
                            : Qt.alpha(Theme.fg, 0.45)

                        Row {
                            id: deltaPillRow
                            anchors.centerIn: parent
                            spacing: 3

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.activeCard.deltaSign > 0 ? "↗"
                                    : root.activeCard.deltaSign < 0 ? "↘" : "→"
                                color: root.activeCard.deltaSign < 0 ? Theme.alert : Theme.fg
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(root.isCompact ? 10 : 11)
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.activeCard.deltaPct + "%"
                                color: root.activeCard.deltaSign < 0 ? Theme.alert : Theme.fg
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(root.isCompact ? 10 : 11)
                                font.weight: Font.Medium
                                font.features: ({ "tnum": 1 })
                            }
                        }
                    }

                    Text {
                        visible: root.activeCard.hasDelta && root.activeCard.deltaLabel !== ""
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(0, parent.width - pctTxt.implicitWidth
                            - (deltaPill.visible ? deltaPill.width + statRow.spacing * 2 : statRow.spacing))
                        text: root.activeCard.deltaLabel
                        elide: Text.ElideRight
                        color: Theme.fgMuted
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(root.isCompact ? 10 : 12)
                    }
                }
            }

            Item {
                width: parent.width
                height: root.isCompact ? 10 : 12
            }

            // ── Segmented Vertical-Bar Progress Meter ──────────────────────
            Item {
                width: parent.width
                height: root.isCompact ? 28 : 36

                SegmentedMeter {
                    anchors.fill: parent
                    segments: root.isCompact ? 20 : 30
                    gap: root.isCompact ? 2.5 : 3
                    barRadius: Theme.r(2.5)
                    value: root.activeCard.fraction
                    fillColor: Theme.fg
                    emptyColor: Qt.alpha(Theme.fg, Theme.light ? 0.14 : 0.22)
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openActiveInPlanner()
                }
            }

            // ── Inline Goal Switcher Drawer (opened by `…`) ────────────────
            Column {
                visible: root.pickerOpen
                width: parent.width
                spacing: 2

                Item { width: 1; height: 10 }
                Rectangle { width: parent.width; height: 1; color: Theme.surfaceBorder }
                Item { width: 1; height: 6 }

                Repeater {
                    model: root.cards

                    Rectangle {
                        required property var modelData
                        required property int index
                        readonly property bool isCurrent: index === root.activeIndex

                        width: col.width
                        height: 24
                        radius: Theme.r(6)
                        color: isCurrent
                            ? Qt.alpha(Theme.accent, 0.16)
                            : goalMa.containsMouse ? Qt.alpha(Theme.fg, 0.08) : "transparent"

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            spacing: 6

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 6
                                height: 6
                                radius: 3
                                color: modelData.accent !== "" ? modelData.accent
                                    : modelData.kind === "weekly" ? Theme.accent : Theme.fgMuted
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 44
                                textFormat: Text.PlainText
                                text: modelData.title
                                elide: Text.ElideRight
                                color: isCurrent ? Theme.fg : Theme.fgMuted
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)
                                font.weight: isCurrent ? Font.DemiBold : Font.Normal
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 30
                                horizontalAlignment: Text.AlignRight
                                text: modelData.percent + "%"
                                color: isCurrent ? Theme.accent : Theme.fgFaint
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                                font.features: ({ "tnum": 1 })
                            }
                        }

                        MouseArea {
                            id: goalMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                Planner.pinGoal(modelData.key)
                                root.pickerOpen = false
                                Sounds.play("toggle")
                            }
                        }
                    }
                }
            }
        }
    }
}
