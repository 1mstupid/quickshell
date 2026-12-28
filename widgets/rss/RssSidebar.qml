import QtQuick
import QtQuick.Layouts
import "../../services"

// Collapsible grouped feeds sidebar with category unread rollups and feed favicons.
Rectangle {
    id: root

    property bool focusedPane: false
    property string activeView: "today"
    property int activeFeedId: 0
    property int activeCategoryId: 0
    property var collapsedMap: ({})
    property int cursorIndex: 0

    signal selectCategory(int categoryId, string title)
    signal selectFeed(int feedId, string title)
    signal toggleCollapse(int categoryId)
    signal markFeedReadRequested(int feedId)
    signal paneActivated()

    // Flat navigable model of category headers and visible child feeds.
    readonly property var flatRows: {
        RssService.revision
        const groups = RssService.feedGroups || []
        const collapsed = root.collapsedMap || {}
        const rows = []
        for (let i = 0; i < groups.length; i++) {
            const g = groups[i]
            const isCollapsed = Boolean(collapsed[String(g.id)])
            rows.push({
                kind: "category",
                id: g.id,
                title: g.title,
                unreadCount: g.unreadCount,
                collapsed: isCollapsed,
                feedCount: g.feeds.length
            })
            if (!isCollapsed) {
                for (let j = 0; j < g.feeds.length; j++) {
                    const f = g.feeds[j]
                    rows.push({
                        kind: "feed",
                        id: f.id,
                        categoryId: g.id,
                        title: f.title,
                        unreadCount: f.unreadCount,
                        iconId: f.iconId,
                        isYouTube: f.isYouTube
                    })
                }
            }
        }
        return rows
    }

    onFlatRowsChanged: {
        if (cursorIndex >= flatRows.length)
            cursorIndex = Math.max(0, flatRows.length - 1)
    }

    function moveCursor(delta) {
        if (flatRows.length === 0)
            return
        cursorIndex = Math.max(0, Math.min(flatRows.length - 1, cursorIndex + delta))
        sidebarList.positionViewAtIndex(cursorIndex, ListView.Contain)
        Sounds.play("slide")
    }

    function activateCurrent() {
        if (cursorIndex < 0 || cursorIndex >= flatRows.length)
            return
        const row = flatRows[cursorIndex]
        if (row.kind === "category")
            selectCategory(row.id, row.title)
        else
            selectFeed(row.id, row.title)
    }

    function toggleCurrentCollapse() {
        if (cursorIndex < 0 || cursorIndex >= flatRows.length)
            return
        const row = flatRows[cursorIndex]
        if (row.kind === "category")
            toggleCollapse(row.id)
        else
            selectFeed(row.id, row.title)
    }

    function focusedFeedId() {
        if (cursorIndex < 0 || cursorIndex >= flatRows.length)
            return 0
        const row = flatRows[cursorIndex]
        return row.kind === "feed" ? row.id : 0
    }

    color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.04)
    radius: Theme.r(12)
    border.width: Theme.outlined ? Theme.outlineWidth : (focusedPane ? Theme.bw(1) : Theme.bw(1))
    border.color: focusedPane ? Qt.alpha(Theme.accent, 0.65)
        : (Theme.outlined ? Theme.outlineColor : Theme.surfaceBorder)

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Text {
                text: "FEEDS"
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10)
                font.weight: Font.DemiBold
                font.letterSpacing: 1.1
                color: root.focusedPane ? Theme.accent : Theme.fgFaint
                Layout.fillWidth: true
            }

            Text {
                visible: RssService.totalUnread > 0
                text: String(RssService.totalUnread)
                font.family: Theme.fontFamilyNum
                font.features: ({ "tnum": 1 })
                font.pixelSize: Theme.fs(10)
                font.weight: Font.DemiBold
                color: Theme.fgMuted
            }
        }

        ListView {
            id: sidebarList
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 2
            model: root.flatRows

            delegate: Rectangle {
                required property var modelData
                required property int index

                readonly property bool isCategory: modelData.kind === "category"
                readonly property bool isSelected: isCategory
                    ? (root.activeView === "category" && root.activeCategoryId === modelData.id)
                    : (root.activeView === "feed" && root.activeFeedId === modelData.id)
                readonly property bool isFocused: root.focusedPane && root.cursorIndex === index
                readonly property string feedIconUri: {
                    RssService.revision
                    return isCategory ? "" : RssService.iconForFeed(modelData.id)
                }

                width: sidebarList.width
                height: isCategory ? 28 : 30
                radius: Theme.r(8)
                color: isSelected
                    ? Qt.alpha(Theme.accent, 0.16)
                    : (isFocused
                        ? (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.10))
                        : (rowMa.containsMouse ? Theme.surfaceHover : "transparent"))
                border.width: isFocused ? Theme.bw(1) : 0
                border.color: Qt.alpha(Theme.accent, 0.6)

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: isCategory ? 6 : 14
                    anchors.rightMargin: 8
                    spacing: 6

                    // Category chevron or feed favicon / fallback glyph.
                    Item {
                        width: 16
                        height: 16
                        Layout.alignment: Qt.AlignVCenter

                        Text {
                            visible: isCategory
                            anchors.centerIn: parent
                            text: modelData.collapsed ? "󰅂" : "󰅀"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(12)
                            color: isSelected ? Theme.accent : Theme.fgFaint

                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -4
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.paneActivated()
                                    root.cursorIndex = index
                                    root.toggleCollapse(modelData.id)
                                }
                            }
                        }

                        Image {
                            id: favImg
                            visible: !isCategory && feedIconUri !== "" && status === Image.Ready
                            anchors.centerIn: parent
                            width: 14
                            height: 14
                            source: feedIconUri
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            mipmap: true
                        }

                        Text {
                            visible: !isCategory && (!favImg.visible)
                            anchors.centerIn: parent
                            text: modelData.isYouTube ? "󰗃" : "󰑫"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(12)
                            color: isSelected ? Theme.accent : (modelData.isYouTube ? Theme.alert : Theme.fgMuted)
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: modelData.title
                        elide: Text.ElideRight
                        font.family: Theme.fontFamilySans
                        font.pixelSize: isCategory ? Theme.fs(11) : Theme.fs(12)
                        font.weight: isCategory ? Font.DemiBold : (modelData.unreadCount > 0 ? Font.Medium : Font.Normal)
                        color: isSelected
                            ? Theme.accent
                            : (isCategory ? Theme.fgMuted : (modelData.unreadCount > 0 ? Theme.fg : Theme.fgFaint))
                    }

                    Rectangle {
                        visible: modelData.unreadCount > 0
                        implicitWidth: Math.max(20, countTxt.implicitWidth + 8)
                        height: 16
                        radius: Theme.full(16)
                        color: isSelected ? Theme.accent : Qt.alpha(Theme.fg, 0.08)

                        Text {
                            id: countTxt
                            anchors.centerIn: parent
                            text: modelData.unreadCount > 99 ? "99+" : String(modelData.unreadCount)
                            font.family: Theme.fontFamilyNum
                            font.features: ({ "tnum": 1 })
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.DemiBold
                            color: isSelected ? Theme.onAccent : Theme.fgMuted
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
                        root.paneActivated()
                        root.cursorIndex = index
                        if (mouse.button === Qt.RightButton) {
                            if (isCategory)
                                root.toggleCollapse(modelData.id)
                            else
                                root.markFeedReadRequested(modelData.id)
                            return
                        }
                        if (isCategory)
                            root.selectCategory(modelData.id, modelData.title)
                        else
                            root.selectFeed(modelData.id, modelData.title)
                    }
                }
            }

            // Calm empty state when no feeds exist yet.
            Text {
                visible: root.flatRows.length === 0
                anchors.centerIn: parent
                width: parent.width - 12
                text: RssService.configured ? "No feeds yet" : "Not connected"
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                color: Theme.fgFaint
            }
        }
    }
}
