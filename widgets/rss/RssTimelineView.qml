import QtQuick
import QtQuick.Layouts
import "../../services"

// Compact vertical Timeline view with Day / Week / Month toggle, Today / Yesterday / date group headers,
// continuous vertical line with circular nodes, tabular timestamps, and highlighted hover/focused rows.
ColumnLayout {
    id: root

    property var entries: []
    property string range: "week"
    property int currentEntryIndex: 0
    property bool focusedPane: true

    signal rangeSelected(string newRange)
    signal activateEntry(var entry)
    signal selectEntryIndex(int entryIdx)
    signal toggleRead(var entry)

    readonly property var flatRows: {
        RssService.revision
        return RssService.flatTimeline(root.entries, root.range)
    }

    readonly property var timelineEntries: {
        const out = []
        for (let i = 0; i < flatRows.length; i++) {
            if (flatRows[i].kind === "entry")
                out.push(flatRows[i].entry)
        }
        return out
    }

    function entryIndexForRow(rowIdx) {
        let count = 0
        for (let i = 0; i < rowIdx && i < flatRows.length; i++) {
            if (flatRows[i].kind === "entry")
                count++
        }
        return count
    }

    function rowIndexForEntry(entryIdx) {
        let count = 0
        for (let i = 0; i < flatRows.length; i++) {
            if (flatRows[i].kind === "entry") {
                if (count === entryIdx)
                    return i
                count++
            }
        }
        return 0
    }

    function ensureVisible(entryIdx) {
        const r = rowIndexForEntry(entryIdx)
        if (r >= 0 && r < tlList.count)
            tlList.positionViewAtIndex(r, ListView.Contain)
    }

    spacing: 6

    // Compact Day / Week / Month segmented toggle.
    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        Rectangle {
            width: rangeRow.implicitWidth + 4
            height: 24
            radius: Theme.r(7)
            color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)
            border.width: Theme.outlined ? Theme.bw(1) : 0
            border.color: Theme.outlineColor

            Row {
                id: rangeRow
                anchors.centerIn: parent
                spacing: 2

                Repeater {
                    model: [
                        { key: "day", label: "Day" },
                        { key: "week", label: "Week" },
                        { key: "month", label: "Month" }
                    ]

                    Rectangle {
                        required property var modelData
                        readonly property bool active: root.range === modelData.key
                        width: rLbl.implicitWidth + 16
                        height: 20
                        radius: Theme.r(5)
                        color: active ? Theme.accent : (rMa.containsMouse ? Theme.surfaceHover : "transparent")

                        Text {
                            id: rLbl
                            anchors.centerIn: parent
                            text: modelData.label
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                            font.weight: active ? Font.DemiBold : Font.Medium
                            color: active ? Theme.onAccent : Theme.fgMuted
                        }

                        MouseArea {
                            id: rMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.rangeSelected(modelData.key)
                        }
                    }
                }
            }
        }

        Item { Layout.fillWidth: true }
    }

    // Vertical timeline list.
    ListView {
        id: tlList
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        spacing: 0
        model: root.flatRows

        delegate: Item {
            required property var modelData
            required property int index

            readonly property bool isHeader: modelData.kind === "header"
            readonly property int entryIdx: isHeader ? -1 : root.entryIndexForRow(index)
            readonly property bool isFocused: !isHeader && root.focusedPane && root.currentEntryIndex === entryIdx
            readonly property bool isUnread: !isHeader && modelData.entry.status !== "read"
            readonly property bool hasNote: {
                RssService.revision
                return !isHeader && RssService.annotationFor(modelData.entry.id) !== ""
            }

            width: tlList.width
            height: isHeader ? 26 : 44

            // Date group header ("Today", "Yesterday", "Dec 26").
            RowLayout {
                visible: isHeader
                anchors.fill: parent
                anchors.topMargin: index === 0 ? 0 : 5
                spacing: 6

                Text {
                    text: isHeader ? modelData.label : ""
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                    font.weight: Font.DemiBold
                    color: Theme.fg
                }

                Text {
                    text: isHeader ? String(modelData.count) : ""
                    font.family: Theme.fontFamilyNum
                    font.features: ({ "tnum": 1 })
                    font.pixelSize: Theme.fs(10)
                    color: Theme.fgFaint
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: Theme.surfaceBorder
                }
            }

            // Timeline entry row: [timestamp] [vertical line + node] [highlighted row].
            Item {
                visible: !isHeader
                anchors.fill: parent

                Text {
                    id: timeTxt
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: UserSettings.clock24 ? 38 : 54
                    text: !isHeader ? modelData.timeLabel : ""
                    horizontalAlignment: Text.AlignRight
                    font.family: Theme.fontFamilyNum
                    font.features: ({ "tnum": 1 })
                    font.pixelSize: Theme.fs(10)
                    color: isFocused ? Theme.accent : (isUnread ? Theme.fgMuted : Theme.fgFaint)
                }

                Item {
                    id: railCol
                    anchors.left: timeTxt.right
                    anchors.leftMargin: 8
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: 14

                    Rectangle {
                        visible: !isHeader && !modelData.isFirstInGroup
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        anchors.bottom: nodeDot.top
                        width: 2
                        color: Theme.surfaceBorderStrong
                    }

                    Rectangle {
                        visible: !isHeader && !modelData.isLastInGroup
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: nodeDot.bottom
                        anchors.bottom: parent.bottom
                        width: 2
                        color: Theme.surfaceBorderStrong
                    }

                    Rectangle {
                        visible: isFocused || rowMa.containsMouse
                        anchors.centerIn: nodeDot
                        width: 13
                        height: 13
                        radius: Theme.full(13)
                        color: Qt.alpha(Theme.accent, 0.22)
                    }

                    Rectangle {
                        id: nodeDot
                        anchors.centerIn: parent
                        width: 7
                        height: 7
                        radius: Theme.full(7)
                        color: isUnread || isFocused ? Theme.accent : Theme.surfaceBg
                        border.width: Theme.bw(1.5)
                        border.color: isUnread || isFocused ? Theme.accent : Theme.fgFaint
                    }
                }

                Rectangle {
                    anchors.left: railCol.right
                    anchors.leftMargin: 6
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    height: 38
                    radius: Theme.r(8)
                    color: isFocused
                        ? (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.11))
                        : (rowMa.containsMouse ? Theme.surfaceHover : "transparent")
                    border.width: isFocused ? Theme.bw(1) : (rowMa.containsMouse ? Theme.bw(1) : 0)
                    border.color: isFocused ? Theme.accent : Theme.surfaceBorder

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 5

                                Text {
                                    text: !isHeader ? modelData.entry.feedTitle : ""
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: 140
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.Medium
                                    color: isUnread ? Theme.accent : Theme.fgFaint
                                }

                                Text {
                                    visible: !isHeader && modelData.entry.isYouTube
                                    text: "󰗃"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    color: Theme.alert
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: !isHeader ? modelData.entry.title : ""
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: isUnread ? Font.DemiBold : Font.Normal
                                    color: isUnread ? Theme.fg : Theme.fgMuted
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: !isHeader ? (modelData.entry.excerpt || modelData.entry.url) : ""
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                                color: Theme.fgFaint
                            }
                        }

                        Row {
                            spacing: 5
                            Layout.alignment: Qt.AlignVCenter

                            Text {
                                visible: hasNote
                                text: "󰠮"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                color: Theme.accent
                            }

                            Text {
                                visible: !isHeader && modelData.entry.starred
                                text: "󰃀"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                color: Theme.accent
                            }
                        }
                    }

                    MouseArea {
                        id: rowMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: mouse => {
                            if (isHeader)
                                return
                            root.selectEntryIndex(entryIdx)
                            if (mouse.button === Qt.RightButton)
                                root.toggleRead(modelData.entry)
                            else
                                root.activateEntry(modelData.entry)
                        }
                    }
                }
            }
        }
    }
}
