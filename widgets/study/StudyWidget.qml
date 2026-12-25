import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../../services/Format.js" as Format
import "../common"
import "../../services/data"
import "../../services/data/StudyMath.js" as StudyMath

// Today's study on the wallpaper: the total, and a row per hour in six 10-minute
// cells, filled where the task timer ran, one colour per subject. Hovering a block
// names its task and the length of that run, where the legend is. The timer itself
// is worked from the focus strip. Hidden while the overview is open.
PanelWindow {
    id: root

    screen: PillState.primaryScreen
    anchors {
        left: WidgetLayout.hasLeft("study")
        right: WidgetLayout.hasRight("study")
        top: WidgetLayout.hasTop("study")
        bottom: WidgetLayout.hasBottom("study")
    }
    margins {
        left: WidgetLayout.insetX("study")
        right: WidgetLayout.insetX("study")
        top: WidgetLayout.insetY("study")
        bottom: WidgetLayout.insetY("study")
    }
    implicitWidth: 240
    implicitHeight: card.height

    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-study"
    // only the card takes pointer events, so the rest of the wallpaper stays clickable
    mask: Region { item: card }

    Component.onCompleted: {
        WidgetLayout.register("study", root)
        rev = AppUsage.revision
    }

    visible: WidgetLayout.shown("study") && !Overview.open

    // Track AppUsage.revision only while visible so hidden StudyWidget never recomputes at 1Hz.
    property int rev: 0
    onVisibleChanged: if (visible) rev = AppUsage.revision
    Connections {
        target: AppUsage
        enabled: root.visible
        function onRevisionChanged() { root.rev = AppUsage.revision }
    }

    readonly property string today: {
        rev
        return AppUsage.dayKey()
    }
    readonly property double now: {
        rev
        return Math.max(Date.now(), TaskFocus.now)
    }
    // the saved runs, and the one on the clock now
    readonly property var runs: {
        const out = AppUsage.studyOf(today, rev)
        if (TaskFocus.running)
            out.push({ title: TaskFocus.title, start: TaskFocus.startMs, end: now })
        return out
    }
    readonly property var day: StudyMath.grid(runs, now)
    readonly property int rows: day.last - day.first + 1
    readonly property var pieces: StudyMath.pieces(day.segments)

    // every subject the schedule can ask for, so colours hold from day to day
    readonly property var scheduled: {
        const out = []
        for (const row of Schedule.week.rows)
            for (const c of row.cells)
                if (c !== "")
                    out.push(c)
        return out
    }
    readonly property var order: StudyMath.subjectOrder(scheduled, runs)
    // today's subjects, in the order first studied: the legend
    readonly property var studied: {
        const out = []
        for (const s of day.segments) {
            const name = StudyMath.subjectOf(s.title)
            if (out.indexOf(name) < 0)
                out.push(name)
        }
        return out
    }

    // the hovered segment's place in the grid, or -1 for the row when none
    property int hoverHour: -1
    property real hoverAt: 0
    // looked up on each change, so the length of a running block keeps counting
    readonly property var hovered: hoverHour < 0 ? null
        : StudyMath.segmentAt(day.segments, hoverHour, hoverAt)

    // the accent's saturation and lightness, held where hues can still be told apart
    function colorOf(title) {
        const i = Math.max(0, order.indexOf(StudyMath.subjectOf(title)))
        return Qt.hsla(StudyMath.hueAt(Theme.accent.hslHue, i),
            Math.max(0.5, Theme.accent.hslSaturation),
            Math.min(0.7, Math.max(0.5, Theme.accent.hslLightness)), 1)
    }

    WidgetCard {
        id: card
        width: root.width
        glyph: WidgetLayout.glyphs.study
        title: "STUDY"
        note: AppUsage.fmt(root.day.totalMs / 1000)
        strongNote: true

        Item {
            id: chart

            readonly property int cellH: 12
            readonly property int gap: 3
            readonly property int rowH: cellH + gap
            readonly property real corner: Theme.r(4)
            // whole pixels, so the cells stay sharp; leave room for 12h labels like "12p"
            readonly property int gutterW: UserSettings.clock24 ? 22 : 28
            readonly property int cellW: Math.floor((width - gutterW - 5 * gap) / 6)
            readonly property int gridX: width - 6 * cellW - 5 * gap

            function xOf(cell) { return gridX + cell * (cellW + gap) }

            width: card.contentWidth
            height: root.rows * rowH - gap

            Repeater {
                model: root.rows

                Text {
                    required property int index
                    y: index * chart.rowH
                    height: chart.cellH
                    verticalAlignment: Text.AlignVCenter
                    text: Format.fmtHourAxis(root.day.first + index, UserSettings.clock24)
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(10)
                }
            }

            // the empty cells
            Repeater {
                model: root.rows * 6

                Rectangle {
                    required property int index
                    x: chart.xOf(index % 6)
                    y: Math.floor(index / 6) * chart.rowH
                    width: chart.cellW
                    height: chart.cellH
                    radius: chart.corner
                    color: Qt.alpha(Theme.fg, 0.08)
                }
            }

            // the filled parts. The model is a count, so a tick moves them in
            // place instead of building them again.
            Repeater {
                model: root.pieces.length

                Rectangle {
                    required property int index
                    readonly property var piece: root.pieces[index] ?? null
                    // from the cell's left edge
                    readonly property real inset: piece
                        ? Math.min(piece.from * chart.cellW, chart.cellW - width) : 0

                    visible: piece !== null
                    x: piece ? chart.xOf(piece.cell) + inset : 0
                    y: piece ? (piece.hour - root.day.first) * chart.rowH : 0
                    // a run of seconds still shows as a sliver
                    width: piece ? Math.max(2, (piece.to - piece.from) * chart.cellW) : 0
                    height: chart.cellH
                    // rounded only where it reaches the cell's own corners
                    topLeftRadius: inset < 0.5 ? chart.corner : 0
                    bottomLeftRadius: topLeftRadius
                    topRightRadius: inset + width > chart.cellW - 0.5 ? chart.corner : 0
                    bottomRightRadius: topRightRadius
                    color: piece ? root.colorOf(piece.title) : "transparent"
                }
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onPositionChanged: m => {
                    root.hoverAt = StudyMath.fractionAt(m.x - chart.gridX, chart.cellW, chart.gap)
                    root.hoverHour = root.day.first + Math.floor(m.y / chart.rowH)
                }
                onExited: root.hoverHour = -1
            }
        }

        // today's subjects and their colours. The hovered block takes their place,
        // so the card keeps its height.
        Item {
            visible: root.studied.length > 0
            width: card.contentWidth
            height: legend.height

            Flow {
                id: legend
                width: parent.width
                spacing: 10
                opacity: root.hovered === null ? 1 : 0

                Repeater {
                    model: root.studied

                    Row {
                        id: entry
                        required property string modelData
                        spacing: 5

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 8
                            height: 8
                            radius: Theme.r(4)
                            color: root.colorOf(entry.modelData)
                        }
                        Text {
                            width: Math.min(implicitWidth, card.contentWidth - 13)
                            text: entry.modelData
                            color: Qt.alpha(Theme.fg, 0.85)
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            Text {
                visible: root.hovered !== null
                anchors.left: parent.left
                anchors.right: runLength.left
                anchors.rightMargin: 10
                // titles are typed by hand, so never read them as markup
                textFormat: Text.PlainText
                text: root.hovered !== null ? root.hovered.title : ""
                elide: Text.ElideRight
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
            }
            Text {
                id: runLength
                visible: root.hovered !== null
                anchors.right: parent.right
                text: root.hovered !== null ? AppUsage.fmt(root.hovered.ms / 1000) : ""
                color: Theme.fg
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(11)
                font.bold: true
            }
        }
    }
}
