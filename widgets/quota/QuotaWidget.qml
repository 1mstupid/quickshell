import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"

// Antigravity model quota card on the wallpaper layer: shows each model group's
// 5-hour and weekly remaining capacity with animated progress tracks and reset
// countdowns. Clicking the header refresh icon forces an immediate poll.
PanelWindow {
    id: root

    screen: PillState.primaryScreen
    anchors {
        left: WidgetLayout.hasLeft("quota")
        right: WidgetLayout.hasRight("quota")
        top: WidgetLayout.hasTop("quota")
        bottom: WidgetLayout.hasBottom("quota")
    }
    margins {
        left: WidgetLayout.insetX("quota")
        right: WidgetLayout.insetX("quota")
        top: WidgetLayout.insetY("quota")
        bottom: WidgetLayout.insetY("quota")
    }
    implicitWidth: 240
    implicitHeight: card.height

    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-quota"
    // Only the card intercepts clicks (for the refresh button); wallpaper clicks pass through.
    mask: Region { item: card }

    Component.onCompleted: WidgetLayout.register("quota", root)

    visible: WidgetLayout.shown("quota") && !Overview.open

    // Picks the progress fill colour for a quota bucket: alert when low, full accent
    // for the tighter 5h window, and softer accent for the weekly window.
    function barColor(bucket) {
        if (!bucket)
            return Qt.alpha(Theme.fg, 0.2)
        if (bucket.pct <= 20)
            return Theme.alert
        return bucket.window === "5h" ? Theme.accent : Qt.alpha(Theme.accent, 0.6)
    }

    WidgetCard {
        id: card
        width: root.width
        glyph: WidgetLayout.glyphs.quota
        title: "QUOTA"

        // Manual refresh trigger in the card header.
        aside: Rectangle {
            width: 20
            height: 20
            radius: Theme.full(height)
            color: refreshArea.containsMouse ? Qt.alpha(Theme.fg, 0.12) : "transparent"
            Behavior on color { ColorAnimation { duration: 120 } }

            Text {
                id: refreshIcon
                anchors.centerIn: parent
                text: "󰑐"
                color: Quota.loading ? Theme.accent : Qt.alpha(Theme.fg, 0.6)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconSm

                // Gentle pulse while a CLI fetch is in flight.
                SequentialAnimation on opacity {
                    running: Quota.loading
                    loops: Animation.Infinite
                    NumberAnimation { to: 0.35; duration: 450; easing.type: Easing.InOutQuad }
                    NumberAnimation { to: 1.0; duration: 450; easing.type: Easing.InOutQuad }
                    onRunningChanged: if (!running) refreshIcon.opacity = 1
                }
            }

            MouseArea {
                id: refreshArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Quota.refresh()
            }
        }

        // Initial loading or error state before any quota snapshot has arrived.
        Text {
            visible: Quota.groups.length === 0
            width: card.contentWidth
            text: Quota.loading ? "Checking quota…"
                : Quota.error !== "" ? "Unavailable (" + Quota.error + ")"
                : "No quota data"
            color: !Quota.loading && Quota.error !== "" ? Theme.alert : Qt.alpha(Theme.fg, 0.55)
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(12)
            wrapMode: Text.WordWrap
        }

        // One section per model group (Gemini, Claude & GPT, etc.).
        Column {
            visible: Quota.groups.length > 0
            width: card.contentWidth
            spacing: 12

            Repeater {
                model: Quota.groups

                Column {
                    id: groupBlock
                    required property var modelData
                    required property int index

                    width: card.contentWidth
                    spacing: 7

                    // Thin separator between groups.
                    Rectangle {
                        visible: groupBlock.index > 0
                        width: parent.width
                        height: 1
                        color: Qt.alpha(Theme.fg, 0.08)
                    }

                    Text {
                        text: groupBlock.modelData.shortName
                        color: Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                        font.weight: Font.DemiBold
                    }

                    // Each quota window (5h, Weekly) with its reset time and animated track.
                    Repeater {
                        model: groupBlock.modelData.buckets

                        Column {
                            id: bucketRow
                            required property var modelData

                            width: groupBlock.width
                            spacing: 4

                            Item {
                                width: parent.width
                                height: labelRow.implicitHeight

                                Row {
                                    id: labelRow
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 6

                                    Text {
                                        text: bucketRow.modelData.label
                                        color: Qt.alpha(Theme.fg, 0.72)
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(11)
                                    }

                                    Text {
                                        text: Quota.fmtReset(bucketRow.modelData)
                                        color: Qt.alpha(Theme.fg, 0.42)
                                        font.family: Theme.fontFamilyNum
                                        font.pixelSize: Theme.fs(10)
                                        font.features: ({ "tnum": 1 })
                                    }
                                }

                                Text {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: bucketRow.modelData.pct + "%"
                                    color: bucketRow.modelData.pct <= 20 ? Theme.alert : Theme.fg
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(11)
                                    font.bold: true
                                    font.features: ({ "tnum": 1 })
                                }
                            }

                            // Pill-shaped capacity track (squares off automatically under 16-bit skin).
                            Rectangle {
                                width: parent.width
                                height: 6
                                radius: Theme.full(height)
                                color: Qt.alpha(Theme.fg, 0.10)
                                clip: true

                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    width: Math.max(bucketRow.modelData.remaining > 0 ? height : 0,
                                        parent.width * bucketRow.modelData.remaining)
                                    radius: parent.radius
                                    color: root.barColor(bucketRow.modelData)

                                    Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                                    Behavior on color { ColorAnimation { duration: 150 } }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Non-destructive notice if a background refresh failed while showing cached numbers.
        Text {
            visible: Quota.groups.length > 0 && Quota.error !== ""
            width: card.contentWidth
            text: "Refresh failed: " + Quota.error
            color: Qt.alpha(Theme.alert, 0.85)
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(10)
            elide: Text.ElideRight
        }
    }
}
