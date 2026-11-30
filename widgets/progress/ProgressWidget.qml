import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../../services/menu/ProgressMath.js" as ProgressMath

// How far along the way to your dates, on the wallpaper: two to a row, each with its
// percentage, a block of dots that fill up and the time left. The dates are written by
// hand in config.toml:
//   [progress]
//   "Birthday" = "03-14"                        # every year
//   "Semester" = ["2026-08-03", "2026-12-18"]   # from one day to another
// An entry written any other way is left out. Off until switched on in the layout edit
// mode, or with `qs ipc call progress toggle`. Nothing on it is clickable. Hidden
// while the overview is open.
PanelWindow {
    id: root

    screen: PillState.originScreen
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
    implicitWidth: 240
    implicitHeight: card.height

    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "quickshell-progress"
    // an empty region: clicks go through to the wallpaper
    mask: Region {}

    Component.onCompleted: WidgetLayout.register("progress", root)

    visible: WidgetLayout.shown("progress") && !Overview.open

    readonly property int dotCount: 26
    readonly property int dotsPerRow: 13
    readonly property int dotSize: 5

    // worked out again each minute
    readonly property var items: ProgressMath.items(Config.data.progress, clock.date)

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    IpcHandler {
        target: "progress"
        function toggle(): void { WidgetLayout.toggle("progress") }
    }

    Rectangle {
        id: card

        readonly property int pad: 14

        width: root.width
        height: col.implicitHeight + 2 * pad
        radius: Theme.cardRadius
        // translucent under the Liquid glass setting, so a compositor blur shows through the card
        color: Qt.alpha(Theme.bg, UserSettings.liquidGlass ? 0.72 : 0.92)

        Column {
            id: col
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: card.pad
            spacing: 12

            Row {
                spacing: 7

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: WidgetLayout.glyphs.progress
                    color: Qt.alpha(Theme.fg, 0.6)
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "PROGRESS"
                    color: Qt.alpha(Theme.fg, 0.6)
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                    font.bold: true
                    font.letterSpacing: 1.5
                }
            }

            Text {
                visible: root.items.length === 0
                width: col.width
                wrapMode: Text.WordWrap
                text: "No dates yet.\nAdd them under [progress] in ~/.config/lumin/config.toml"
                color: Theme.disabled
                font.family: Theme.fontFamily
                font.pixelSize: 11
            }

            Grid {
                id: grid

                readonly property int cellW: Math.floor((col.width - columnSpacing) / 2)

                visible: root.items.length > 0
                columns: 2
                columnSpacing: 16
                rowSpacing: 14

                // the model is a count, so a tick updates the entries in place
                Repeater {
                    model: root.items.length

                    Column {
                        id: entry
                        required property int index
                        readonly property var item: root.items[index]
                            ?? ({ name: "", fraction: 0, percent: 0, note: "" })

                        width: grid.cellW
                        spacing: 6

                        Item {
                            width: parent.width
                            height: percent.implicitHeight

                            Text {
                                anchors.left: parent.left
                                anchors.right: percent.left
                                anchors.rightMargin: 4
                                anchors.baseline: percent.baseline
                                // names are typed by hand, so never read them as markup
                                textFormat: Text.PlainText
                                text: entry.item.name
                                elide: Text.ElideRight
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: 12
                                font.bold: true
                            }
                            Text {
                                id: percent
                                anchors.right: parent.right
                                text: entry.item.percent + "%"
                                color: Theme.fg
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: 12
                                font.bold: true
                            }
                        }

                        // the dots fill left to right, then the next row; the one being
                        // filled is as bright as it is full
                        Item {
                            id: dots

                            // from one dot to the next, the outer ones flush with the edges
                            readonly property real pitch: (width - root.dotSize) / (root.dotsPerRow - 1)
                            readonly property real filled: entry.item.fraction * root.dotCount

                            width: parent.width
                            height: (Math.ceil(root.dotCount / root.dotsPerRow) - 1) * pitch + root.dotSize

                            Repeater {
                                model: root.dotCount

                                Rectangle {
                                    id: dot
                                    required property int index

                                    x: (index % root.dotsPerRow) * dots.pitch
                                    y: Math.floor(index / root.dotsPerRow) * dots.pitch
                                    width: root.dotSize
                                    height: root.dotSize
                                    radius: width / 2
                                    color: Qt.alpha(Theme.fg, 0.12)

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: parent.radius
                                        color: Theme.accent
                                        opacity: Math.max(0, Math.min(1, dots.filled - dot.index))
                                    }
                                }
                            }
                        }

                        Text {
                            width: parent.width
                            elide: Text.ElideRight
                            text: entry.item.note
                            color: Qt.alpha(Theme.fg, 0.5)
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                        }
                    }
                }
            }
        }
    }
}
