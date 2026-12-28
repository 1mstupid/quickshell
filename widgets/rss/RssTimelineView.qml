import QtQuick
import QtQuick.Layouts
import "../../services"

// Clean vertical Timeline view with Day / Week / Month toggle, Today / Yesterday / date group headers,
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
    signal toggleStar(var entry)
    signal toggleRead(var entry)

    readonly property var flatRows: {
        RssService.revision
        return RssService.flatTimeline(root.entries, root.range)
    }

    // Flat list of entry objects in timeline order for keyboard indexing.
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

    spacing: 10

    // Top bar: Day / Week / Month segmented control + range count.
    RowLayout {
        Layout.fillWidth: true
        spacing: 10

        Rectangle {
            width: rangeRow.implicitWidth + 6
            height: 28
            radius: Theme.r(9)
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
                        width: rLbl.implicitWidth + 20
                        height: 22
                        radius: Theme.r(7)
                        color: active ? Theme.accent : (rMa.containsMouse ? Theme.surfaceHover : "transparent")

                        Text {
                            id: rLbl
                            anchors.centerIn: parent
                            text: modelData.label
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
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

        Text {
            text: root.timelineEntries.length + (root.timelineEntries.length === 1 ? " item" : " items")
            font.family: Theme.fontFamilyNum
            font.features: ({ "tnum": 1 })
            font.pixelSize: Theme.fs(11)
            color: Theme.fgFaint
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
            height: isHeader ? 34 : 58

            // Date group header ("Today", "Yesterday", "Dec 26").
            RowLayout {
                visible: isHeader
                anchors.fill: parent
                anchors.topMargin: index === 0 ? 0 : 8
                spacing: 8

                Text {
                    text: isHeader ? modelData.label : ""
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.DemiBold
                    color: Theme.fg
                }

                Rectangle {
                    implicitWidth: Math.max(20, grpCount.implicitWidth + 10)
                    height: 17
                    radius: Theme.full(17)
                    color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)

                    Text {
                        id: grpCount
                        anchors.centerIn: parent
                        text: isHeader ? String(modelData.count) : ""
                        font.family: Theme.fontFamilyNum
                        font.features: ({ "tnum": 1 })
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Medium
                        color: Theme.fgMuted
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: Theme.surfaceBorder
                }
            }

            // Timeline entry row: [timestamp] [vertical line + circular node] [highlighted card row].
            Item {
                visible: !isHeader
                anchors.fill: parent

                // Time column (tabular figures).
                Text {
                    id: timeTxt
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: UserSettings.clock24 ? 44 : 62
                    text: !isHeader ? modelData.timeLabel : ""
                    horizontalAlignment: Text.AlignRight
                    font.family: Theme.fontFamilyNum
                    font.features: ({ "tnum": 1 })
                    font.pixelSize: Theme.fs(11)
                    color: isFocused ? Theme.accent : (isUnread ? Theme.fgMuted : Theme.fgFaint)
                }

                // Vertical timeline rail + node marker.
                Item {
                    id: railCol
                    anchors.left: timeTxt.right
                    anchors.leftMargin: 10
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: 18

                    // Top half of vertical line.
                    Rectangle {
                        visible: !isHeader && !modelData.isFirstInGroup
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        anchors.bottom: nodeDot.top
                        width: 2
                        color: Theme.surfaceBorderStrong
                    }

                    // Bottom half of vertical line.
                    Rectangle {
                        visible: !isHeader && !modelData.isLastInGroup
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: nodeDot.bottom
                        anchors.bottom: parent.bottom
                        width: 2
                        color: Theme.surfaceBorderStrong
                    }

                    // Subtle focus halo.
                    Rectangle {
                        visible: isFocused || rowMa.containsMouse
                        anchors.centerIn: nodeDot
                        width: 16
                        height: 16
                        radius: Theme.full(16)
                        color: Qt.alpha(Theme.accent, 0.22)
                    }

                    // Circular node marker.
                    Rectangle {
                        id: nodeDot
                        anchors.centerIn: parent
                        width: 9
                        height: 9
                        radius: Theme.full(9)
                        color: isUnread || isFocused ? Theme.accent : Theme.surfaceBg
                        border.width: Theme.bw(1.5)
                        border.color: isUnread || isFocused ? Theme.accent : Theme.fgFaint
                    }
                }

                // Highlighted hover/focused content row.
                Rectangle {
                    anchors.left: railCol.right
                    anchors.leftMargin: 8
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    height: 50
                    radius: Theme.r(10)
                    color: isFocused
                        ? (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.11))
                        : (rowMa.containsMouse ? Theme.surfaceHover : "transparent")
                    border.width: isFocused ? Theme.bw(1) : (rowMa.containsMouse ? Theme.bw(1) : 0)
                    border.color: isFocused ? Theme.accent : Theme.surfaceBorder

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 10

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Text {
                                    text: !isHeader ? modelData.entry.feedTitle : ""
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: 160
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.Medium
                                    color: isUnread ? Theme.accent : Theme.fgFaint
                                }

                                Text {
                                    visible: !isHeader && modelData.entry.isYouTube
                                    text: "󰗃"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(11)
                                    color: Theme.alert
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: !isHeader ? modelData.entry.title : ""
                                    elide: Text.ElideRight
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: isUnread ? Font.DemiBold : Font.Normal
                                    color: isUnread ? Theme.fg : Theme.fgMuted
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: !isHeader ? (modelData.entry.excerpt || modelData.entry.url) : ""
                                elide: Text.ElideRight
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)
                                color: Theme.fgFaint
                            }
                        }

                        // Subtle indicators.
                        Row {
                            spacing: 6
                            Layout.alignment: Qt.AlignVCenter

                            Text {
                                visible: hasNote
                                text: "󰠮"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(12)
                                color: Theme.accent
                            }

                            Text {
                                visible: !isHeader && (modelData.entry.starred || rowMa.containsMouse || isFocused)
                                text: !isHeader && modelData.entry.starred ? "󰃀" : "󰃃"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(12)
                                color: !isHeader && modelData.entry.starred ? Theme.accent : Theme.fgFaint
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
