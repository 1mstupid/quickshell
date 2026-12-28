import QtQuick
import QtQuick.Layouts
import "../../services"

// Feedly-inspired article card list: rounded thumbnail, bold/muted title, source + relative time + reading time, 2-line excerpt.
Item {
    id: root

    property var entries: []
    property int currentIndex: 0
    property bool focusedPane: true

    signal activateEntry(var entry)
    signal selectIndex(int index)
    signal toggleStar(var entry)
    signal toggleRead(var entry)

    function ensureVisible(idx) {
        if (idx >= 0 && idx < cardList.count)
            cardList.positionViewAtIndex(idx, ListView.Contain)
    }

    ListView {
        id: cardList
        anchors.fill: parent
        clip: true
        spacing: 8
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
            height: 98
            radius: Theme.r(12)
            color: isFocused
                ? (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.10))
                : (cardMa.containsMouse
                    ? Theme.surfaceHover
                    : (Theme.softSkin ? Qt.alpha(Theme.surfaceElevated, 0.58) : Qt.alpha(Theme.fg, 0.04)))
            border.width: isFocused ? Theme.bw(1.5) : (Theme.outlined ? Theme.outlineWidth : Theme.bw(1))
            border.color: isFocused
                ? Theme.accent
                : (Theme.outlined ? Theme.outlineColor : Theme.surfaceBorder)

            RowLayout {
                anchors.fill: parent
                anchors.margins: 10
                spacing: 12

                // Rounded thumbnail or calm tonal placeholder.
                Rectangle {
                    width: 112
                    height: 76
                    Layout.alignment: Qt.AlignVCenter
                    radius: Theme.r(9)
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
                        font.pixelSize: Theme.fs(22)
                        color: modelData.isYouTube ? Qt.alpha(Theme.alert, 0.7) : Theme.fgFaint
                    }

                    // Subtle YouTube play pill in corner of thumbnail.
                    Rectangle {
                        visible: modelData.isYouTube && thumb.visible
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.margins: 5
                        width: 22
                        height: 16
                        radius: Theme.r(5)
                        color: Qt.rgba(0, 0, 0, 0.72)

                        Text {
                            anchors.centerIn: parent
                            text: "󰐊"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            color: "#ffffff"
                        }
                    }
                }

                // Article details column.
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 4

                    // Meta line: unread dot + source + relative time + reading time + indicators.
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Rectangle {
                            visible: isUnread
                            width: 6
                            height: 6
                            radius: Theme.full(6)
                            color: Theme.accent
                        }

                        Text {
                            text: modelData.feedTitle
                            elide: Text.ElideRight
                            Layout.maximumWidth: 190
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.Medium
                            color: isUnread ? Theme.accent : Theme.fgFaint
                        }

                        Text {
                            text: "·"
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                            color: Theme.fgFaint
                        }

                        Text {
                            text: relTime
                            font.family: Theme.fontFamilyNum
                            font.features: ({ "tnum": 1 })
                            font.pixelSize: Theme.fs(11)
                            color: Theme.fgFaint
                        }

                        Text {
                            visible: modelData.readingTime > 0
                            text: "· " + modelData.readingTime + "m"
                            font.family: Theme.fontFamilyNum
                            font.features: ({ "tnum": 1 })
                            font.pixelSize: Theme.fs(11)
                            color: Theme.fgFaint
                        }

                        Item { Layout.fillWidth: true }

                        // Annotation indicator dot.
                        Text {
                            visible: hasNote
                            text: "󰠮"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(12)
                            color: Theme.accent
                        }

                        // Read Later star button.
                        Text {
                            text: modelData.starred ? "󰃀" : "󰃃"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(13)
                            color: modelData.starred ? Theme.accent : (starMa.containsMouse ? Theme.fg : Theme.fgFaint)
                            opacity: modelData.starred || cardMa.containsMouse || isFocused ? 1.0 : 0.45

                            MouseArea {
                                id: starMa
                                anchors.fill: parent
                                anchors.margins: -4
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: mouse => {
                                    mouse.accepted = true
                                    root.toggleStar(modelData)
                                }
                            }
                        }
                    }

                    // Title.
                    Text {
                        Layout.fillWidth: true
                        text: modelData.title
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(13)
                        font.weight: isUnread ? Font.DemiBold : Font.Normal
                        color: isUnread ? Theme.fg : Theme.fgMuted
                    }

                    // 2-line plain-text excerpt.
                    Text {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        text: modelData.excerpt || modelData.url
                        wrapMode: Text.WordWrap
                        elide: Text.ElideRight
                        maximumLineCount: 2
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                        lineHeight: 1.25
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
