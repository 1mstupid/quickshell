import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"

// Today's app time on the wallpaper layer: above the wallpaper, below every
// window. The day's total, one bar split by each app's share of it, and a row each
// for the four most used apps and "other" for the rest. Hovering a section of the
// bar, or its row, marks the row and dims the other sections.
PanelWindow {
    id: root

    screen: PillState.primaryScreen
    anchors {
        left: WidgetLayout.hasLeft("usage")
        right: WidgetLayout.hasRight("usage")
        top: WidgetLayout.hasTop("usage")
        bottom: WidgetLayout.hasBottom("usage")
    }
    margins {
        left: WidgetLayout.insetX("usage")
        right: WidgetLayout.insetX("usage")
        top: WidgetLayout.insetY("usage")
        bottom: WidgetLayout.insetY("usage")
    }
    implicitWidth: 240
    implicitHeight: card.height

    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-usage"
    // only the card takes pointer events, for the hover; the rest of the
    // wallpaper stays clickable
    mask: Region { item: card }

    Component.onCompleted: WidgetLayout.register("usage", root)

    // passing AppUsage.revision makes this re-evaluate when the numbers change
    readonly property var allRows: AppUsage.totals(AppUsage.dayKey(), AppUsage.revision)
    readonly property real totalSec: allRows.reduce((s, r) => s + r.sec, 0)

    // the bar's sections: top four apps, then "other" for the rest
    readonly property var segs: {
        const out = allRows.slice(0, 4).map(r => ({ name: r.app, sec: r.sec }))
        const rest = allRows.slice(4).reduce((s, r) => s + r.sec, 0)
        if (rest > 0)
            out.push({ name: "other", sec: rest })
        return out
    }

    // index of the hovered section, or -1
    property int hovered: -1

    // hidden while the overview is open, or when switched off
    visible: WidgetLayout.shown("usage") && !Overview.open && allRows.length > 0
    // a hidden window may never hear that the pointer left
    onVisibleChanged: hovered = -1

    function colorOf(i) {
        if (!segs[i])
            return "transparent"
        if (segs[i].name === "other")
            return Qt.alpha(Theme.fg, 0.25)
        return Qt.alpha(Theme.accent, Math.max(0.35, 1 - i * 0.2))
    }

    WidgetCard {
        id: card
        width: root.width
        glyph: WidgetLayout.glyphs.usage
        title: "SCREEN TIME"
        note: "today"

        Text {
            text: AppUsage.fmt(root.totalSec)
            color: Theme.fg
            font.family: Theme.fontFamilyDisplay
            font.pixelSize: Theme.fs(28)
            font.bold: true
            font.features: ({ "tnum": 1 })
        }

        // the slots are fixed, here and in the rows, so a tick that changes the
        // numbers updates them in place and keeps the hover
        Row {
            id: bar

            // every section is at least this wide, so a few seconds still show
            readonly property int minW: 5
            // what is left to share out by time, once the minimums and gaps are taken
            readonly property real spare: width - root.segs.length * (minW + spacing) + spacing

            width: card.contentWidth
            height: 10
            spacing: 2

            Repeater {
                model: 5

                Rectangle {
                    id: section
                    required property int index

                    readonly property bool present: index < root.segs.length
                    readonly property real share: present && root.totalSec > 0
                        ? root.segs[index].sec / root.totalSec : 0

                    visible: present
                    width: bar.minW + share * bar.spare
                    height: bar.height
                    // only the bar's two ends are rounded
                    topLeftRadius: index === 0 ? height / 2 : 0
                    bottomLeftRadius: topLeftRadius
                    topRightRadius: index === root.segs.length - 1 ? height / 2 : 0
                    bottomRightRadius: topRightRadius
                    color: root.colorOf(index)
                    opacity: root.hovered >= 0 && root.hovered !== index ? 0.35 : 1

                    Behavior on opacity { NumberAnimation { duration: 120 } }

                    MouseArea {
                        anchors.fill: parent
                        // the bar is thin, so the hover reaches past it
                        anchors.topMargin: -5
                        anchors.bottomMargin: -5
                        hoverEnabled: true
                        onEntered: root.hovered = section.index
                        onExited: root.hovered = -1
                    }
                }
            }
        }

        Column {
            width: card.contentWidth

            Repeater {
                model: 5

                Item {
                    id: legend
                    required property int index

                    readonly property bool present: index < root.segs.length
                    readonly property var seg: present ? root.segs[index] : ({ name: "", sec: 0 })
                    readonly property int limit: AppUsage.limits[seg.name] ?? 0
                    readonly property bool over: limit > 0 && seg.sec >= limit * 60

                    visible: present
                    width: card.contentWidth
                    height: 21

                    // reaches into the card's padding, so the dot stays in line with the bar
                    Rectangle {
                        anchors.fill: parent
                        anchors.leftMargin: -6
                        anchors.rightMargin: -6
                        radius: Theme.r(6)
                        visible: root.hovered === legend.index
                        color: Qt.alpha(Theme.fg, 0.08)
                    }
                    Rectangle {
                        id: dot
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: 8
                        height: 8
                        radius: Theme.r(4)
                        color: root.colorOf(legend.index)
                    }
                    Text {
                        anchors.left: dot.right
                        anchors.leftMargin: 8
                        anchors.right: time.left
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: legend.seg.name
                        color: Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(12)
                        elide: Text.ElideRight
                    }
                    Text {
                        id: time
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: AppUsage.fmt(legend.seg.sec)
                            + (legend.limit > 0 ? " / " + AppUsage.fmt(legend.limit * 60) : "")
                        color: legend.over ? Theme.alert : Qt.alpha(Theme.fg, 0.6)
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(11)
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: root.hovered = legend.index
                        onExited: root.hovered = -1
                    }
                }
            }
        }
    }
}
