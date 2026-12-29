import QtQuick
import QtQuick.Layouts
import "../../services"

// Compact Feedly-inspired article card list: rounded thumbnail, title, source + relative time + reading time, 2-line excerpt.
Item {
    id: root

    property var entries: []
    property int currentIndex: 0
    property bool focusedPane: true

    signal activateEntry(var entry)
    signal selectIndex(int index)
    signal toggleRead(var entry)

    function ensureVisible(idx) {
        if (idx >= 0 && idx < cardList.count)
            cardList.positionViewAtIndex(idx, ListView.Contain)
    }

    ListView {
        id: cardList
        anchors.fill: parent
        clip: true
        spacing: 5
        model: root.entries

        delegate: Rectangle {
            required property var modelData
            required property int index

            readonly property bool isFocused: root.focusedPane && root.currentIndex === index
            readonly property bool isUnread: modelData.status !== "read"
            readonly property bool hasNote: {
                RssService.revision
                return RssService.annotationFor(modelData.id) !== ""
            }
            readonly property string relTime: {
                RssService.revision
                return RssService.relativeTime(modelData.publishedAt)
            }

            width: cardList.width
            height: 74
            radius: Theme.r(10)
            color: isFocused
                ? (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.10))
                : (cardMa.containsMouse
                    ? Theme.surfaceHover
                    : (Theme.softSkin ? Qt.alpha(Theme.surfaceElevated, 0.55) : Qt.alpha(Theme.fg, 0.04)))
            border.width: isFocused ? Theme.bw(1.5) : (Theme.outlined ? Theme.outlineWidth : Theme.bw(1))
            border.color: isFocused
                ? Theme.accent
                : (Theme.outlined ? Theme.outlineColor : Theme.surfaceBorder)

            RowLayout {
                anchors.fill: parent
                anchors.margins: 7
                spacing: 9

                // Compact rounded thumbnail or calm tonal placeholder.
                Rectangle {
                    width: 86
                    height: 58
                    Layout.alignment: Qt.AlignVCenter
                    radius: Theme.r(7)
                    clip: true
                    color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)
                    border.width: Theme.outlined ? Theme.bw(1) : 0
                    border.color: Theme.surfaceBorder

                    Image {
                        id: thumb
                        anchors.fill: parent
                        source: modelData.thumbnailUrl || ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        smooth: true
                        visible: source !== "" && status === Image.Ready
                        opacity: isUnread ? 1.0 : 0.72
                    }

                    Text {
                        visible: !thumb.visible
                        anchors.centerIn: parent
                        text: modelData.isYouTube ? "󰗃" : "󰑫"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(18)
                        color: modelData.isYouTube ? Qt.alpha(Theme.alert, 0.7) : Theme.fgFaint
                    }

                    Rectangle {
                        visible: modelData.isYouTube && thumb.visible
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.margins: 4
                        width: 18
                        height: 14
                        radius: Theme.r(4)
                        color: Qt.rgba(0, 0, 0, 0.72)

                        Text {
                            anchors.centerIn: parent
                            text: "󰐊"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            color: "#ffffff"
                        }
                    }
                }

                // Article details column.
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 5

                        Rectangle {
                            visible: isUnread
                            width: 5
                            height: 5
                            radius: Theme.full(5)
                            color: Theme.accent
                        }

                        Text {
                            text: modelData.feedTitle
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            Layout.maximumWidth: 165
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Medium
                            color: isUnread ? Theme.accent : Theme.fgFaint
                        }

                        Text {
                            text: "·"
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                            color: Theme.fgFaint
                        }

                        Text {
                            text: relTime
                            font.family: Theme.fontFamilyNum
                            font.features: ({ "tnum": 1 })
                            font.pixelSize: Theme.fs(10)
                            color: Theme.fgFaint
                        }

                        Text {
                            visible: modelData.readingTime > 0
                            text: "· " + modelData.readingTime + "m"
                            font.family: Theme.fontFamilyNum
                            font.features: ({ "tnum": 1 })
                            font.pixelSize: Theme.fs(10)
                            color: Theme.fgFaint
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            visible: hasNote
                            text: "󰠮"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            color: Theme.accent
                        }

                        Text {
                            visible: modelData.starred
                            text: "󰃀"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            color: Theme.accent
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: modelData.title
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                        font.weight: isUnread ? Font.DemiBold : Font.Normal
                        color: isUnread ? Theme.fg : Theme.fgMuted
                    }

                    Text {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        text: modelData.excerpt || modelData.url
                        textFormat: Text.PlainText
                        wrapMode: Text.WordWrap
                        elide: Text.ElideRight
                        maximumLineCount: 2
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(10)
                        lineHeight: 1.18
                        color: isUnread ? Theme.fgMuted : Theme.fgFaint
                    }
                }
            }

            MouseArea {
                id: cardMa
                anchors.fill: parent
                z: -1
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: mouse => {
                    root.selectIndex(index)
                    if (mouse.button === Qt.RightButton)
                        root.toggleRead(modelData)
                    else
                        root.activateEntry(modelData)
                }
            }
        }
    }
}
