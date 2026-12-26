import QtQuick
import QtQuick.Effects
import "../../services"
import "../../services/Format.js" as Format
import "../focus_notch/TrayGlyphs.js" as TrayGlyphs
import "../app_launcher"
import "../app_launcher/FileSearch.js" as FileSearch

// Virtualized 2D multi-select file grid for drilling into a pinned folder or virtual Drop shelf.
// Supports full keyboard navigation (2D grid + Space mark + Shift range), multi-URI drag-out,
// and dropping external files directly into the open folder or shelf.
Item {
    id: grid

    required property var entries          // [{ path, name, dir, size, mtime, missing, isImage, isMedia }]
    required property var selectedMap      // { [path]: true }
    required property var selectedList     // [path, ...]
    required property int focusedIndex
    required property bool isShelf
    required property string emptyTitle
    required property string emptySubtitle
    required property bool loading

    signal itemClicked(int index, int modifiers)
    signal itemDoubleClicked(int index)
    signal itemToggleSelect(int index)
    signal dragStateChanged(bool dragging)
    signal filesDropped(var urls, bool moveMode)

    readonly property int gap: 8
    readonly property int cols: Math.max(3, Math.floor((width + gap) / 136))

    function ensureVisible(idx) {
        if (idx >= 0 && idx < entries.length)
            view.positionViewAtIndex(idx, GridView.Contain)
    }

    onFocusedIndexChanged: ensureVisible(focusedIndex)
    onEntriesChanged: Qt.callLater(() => ensureVisible(focusedIndex))

    function formatMeta(entry) {
        if (entry.missing)
            return "Missing"
        if (entry.dir)
            return "Folder"
        const parts = []
        if (entry.size > 0)
            parts.push(FileSearch.fmtSize(entry.size))
        if (entry.mtime > 0) {
            const d = new Date(entry.mtime * 1000)
            const now = new Date()
            if (d.toDateString() === now.toDateString()) {
                parts.push(Format.fmtDateTime(d, UserSettings.clock24))
            } else {
                const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
                parts.push(d.getDate() + " " + months[d.getMonth()])
            }
        }
        return parts.join(" · ")
    }

    // Empty / loading state
    Column {
        anchors.centerIn: parent
        visible: !grid.loading && grid.entries.length === 0
        spacing: 4

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: grid.emptyTitle
            color: Theme.fgMuted
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(12)
            font.weight: Font.Medium
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: text !== ""
            text: grid.emptySubtitle
            color: Theme.fgFaint
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(10)
        }
    }

    Text {
        anchors.centerIn: parent
        visible: grid.loading && grid.entries.length === 0
        text: "Loading…"
        color: Theme.fgFaint
        font.family: Theme.fontFamilySans
        font.pixelSize: Theme.fs(12)
    }

    GridView {
        id: view
        anchors.fill: parent
        anchors.rightMargin: scrollTrack.visible ? 8 : 0
        clip: true
        model: grid.entries
        cellWidth: Math.floor(width / grid.cols)
        cellHeight: 112
        boundsBehavior: Flickable.StopAtBounds
        reuseItems: false

        delegate: Item {
            id: cellWrap
            required property int index
            required property var modelData

            width: view.cellWidth
            height: view.cellHeight

            readonly property string path: modelData.path
            readonly property bool isDir: modelData.dir === true
            readonly property bool isImage: modelData.isImage === true
            readonly property bool hasThumb: modelData.hasThumb === true || modelData.isMedia === true
            readonly property bool missing: modelData.missing === true
            readonly property bool selected: grid.selectedMap[path] === true
            readonly property bool focused: grid.focusedIndex === index
            readonly property bool inDrops: !grid.isShelf && TrayService.inDrops(path)
            readonly property string clipState: TrayService.clipMap[path] || ""
            readonly property bool hovered: cellHover.hovered || selBadgeMa.containsMouse

            Component.onCompleted: {
                if (hasThumb && !missing)
                    Thumbs.request(path)
            }

            readonly property string thumbSrc: (isImage && !missing) ? TrayService.fileUrl(path)
                : (hasThumb && !missing && Thumbs.done[path] === true) ? Thumbs.urlOf(path) : ""

            Accessible.role: Accessible.Button
            Accessible.name: modelData.name + (isDir ? ", folder" : "") + (selected ? ", selected" : "")

            // Multi-file Wayland drag-out
            DragHandler {
                id: dragHandler
                enabled: !cellWrap.missing
                target: null
                onActiveChanged: grid.dragStateChanged(active)
            }

            Drag.active: dragHandler.active
            Drag.dragType: Drag.Automatic
            Drag.supportedActions: Qt.CopyAction | Qt.MoveAction
            Drag.mimeData: {
                const batch = (cellWrap.selected && grid.selectedList.length > 0)
                    ? grid.selectedList : [cellWrap.path]
                return { "text/uri-list": batch.map(TrayService.fileUrl).join("\r\n") + "\r\n" }
            }
            Drag.hotSpot.x: cardRect.width / 2
            Drag.hotSpot.y: cardRect.height / 2

            HoverHandler {
                id: cellHover
            }

            Rectangle {
                id: cardRect
                anchors.fill: parent
                anchors.margins: 4
                radius: Theme.r(12)
                opacity: cellWrap.missing ? 0.5
                    : dragHandler.active ? 0.45
                    : cellWrap.clipState === "cut" ? 0.58 : 1.0
                color: cellWrap.selected
                    ? Qt.alpha(Theme.accent, Theme.light ? 0.16 : 0.20)
                    : cellWrap.clipState === "cut"
                        ? Qt.alpha(Theme.alert, Theme.light ? 0.10 : 0.14)
                        : cellWrap.clipState === "copy"
                            ? Qt.alpha(Theme.green, Theme.light ? 0.10 : 0.14)
                            : cellWrap.focused
                                ? (Theme.softSkin ? Theme.surfaceHover : Qt.alpha(Theme.fg, 0.11))
                                : cellWrap.hovered
                                    ? (Theme.softSkin ? Theme.surfaceHover : Qt.alpha(Theme.fg, 0.08))
                                    : (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.05))
                border.width: (cellWrap.focused || cellWrap.selected || cellWrap.clipState !== "") ? Theme.bw(1.8) : Theme.bw(1)
                border.color: cellWrap.focused ? Theme.accent
                    : cellWrap.clipState === "cut" ? Theme.alert
                    : cellWrap.clipState === "copy" ? Theme.green
                    : cellWrap.selected ? Qt.alpha(Theme.accent, 0.75)
                    : Theme.surfaceBorder
                Behavior on color { ColorAnimation { duration: 100 } }

                // TapHandler cooperates cleanly with DragHandler
                TapHandler {
                    id: cellTap
                    onTapped: {
                        if (cellTap.tapCount >= 2)
                            grid.itemDoubleClicked(cellWrap.index)
                        else
                            grid.itemClicked(cellWrap.index, cellTap.point.modifiers)
                    }
                }

                // Upper thumbnail / glyph surface
                Rectangle {
                    id: previewBox
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 5
                    height: 60
                    radius: Theme.r(8)
                    color: Theme.light ? Qt.alpha(Theme.fg, 0.05) : Qt.alpha("#000000", 0.28)

                    Item {
                        id: pMask
                        anchors.fill: parent
                        visible: false
                        layer.enabled: true
                        Rectangle { anchors.fill: parent; radius: previewBox.radius; color: "white" }
                    }

                    Image {
                        id: previewImg
                        anchors.fill: parent
                        source: cellWrap.thumbSrc
                        sourceSize.width: 240
                        sourceSize.height: 120
                        fillMode: Image.PreserveAspectCrop
                        autoTransform: true
                        asynchronous: true
                        visible: status === Image.Ready
                        layer.enabled: true
                        layer.effect: MultiEffect {
                            maskEnabled: true
                            maskSource: pMask
                            maskThresholdMin: 0.5
                            maskSpreadAtMin: 1.0
                        }
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: previewImg.status !== Image.Ready
                        text: TrayGlyphs.glyphFor(cellWrap.path, cellWrap.isDir)
                        color: cellWrap.isDir ? Theme.accent : Theme.fgMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(24)
                    }

                    // Yank / Cut register badge (top-left, takes precedence over Drops dot)
                    Rectangle {
                        z: 5
                        visible: cellWrap.clipState !== ""
                        x: 4
                        y: 4
                        width: 18
                        height: 18
                        radius: Theme.r(6)
                        color: cellWrap.clipState === "cut" ? Theme.alert : Theme.green

                        Text {
                            anchors.centerIn: parent
                            text: cellWrap.clipState === "cut" ? "󰆐" : "󰆏"
                            color: cellWrap.clipState === "cut" ? Theme.onAlert : Theme.onAccent
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                        }
                    }

                    // Staged-in-Drops indicator dot (top-left)
                    Rectangle {
                        visible: cellWrap.inDrops && cellWrap.clipState === ""
                        x: 5
                        y: 5
                        width: 8
                        height: 8
                        radius: Theme.full(width)
                        color: Theme.accent
                        border.width: 1
                        border.color: Theme.notchBg
                    }

                    // Multi-select checkbox badge (top-right, works on files and folders)
                    Rectangle {
                        z: 5
                        visible: !cellWrap.missing && (cellWrap.hovered || cellWrap.selected)
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 4
                        width: 18
                        height: 18
                        radius: Theme.r(6)
                        color: cellWrap.selected ? Theme.accent : Qt.rgba(0.05, 0.05, 0.07, 0.72)
                        border.width: 1
                        border.color: cellWrap.selected ? Theme.accent : Qt.alpha("#ffffff", 0.22)

                        Text {
                            anchors.centerIn: parent
                            text: cellWrap.selected ? "󰄬" : "󰄰"
                            color: cellWrap.selected ? Theme.onAccent : "#ffffff"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                        }

                        MouseArea {
                            id: selBadgeMa
                            anchors.fill: parent
                            anchors.margins: -3
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: grid.itemToggleSelect(cellWrap.index)
                        }
                    }
                }

                // Filename & size/time line
                Column {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: 7
                    anchors.rightMargin: 7
                    anchors.bottomMargin: 5
                    spacing: 1

                    Text {
                        width: parent.width
                        text: cellWrap.modelData.name
                        elide: Text.ElideMiddle
                        color: Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                        font.weight: (cellWrap.focused || cellWrap.selected) ? Font.DemiBold : Font.Normal
                    }

                    Text {
                        width: parent.width
                        text: grid.formatMeta(cellWrap.modelData)
                        elide: Text.ElideRight
                        color: cellWrap.missing ? Theme.alert : Theme.fgFaint
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(9)
                        font.features: ({ "tnum": 1 })
                    }
                }
            }
        }
    }

    // Minimal slim vertical scrollbar indicator
    Rectangle {
        id: scrollTrack
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.topMargin: 4
        anchors.bottomMargin: 4
        width: 4
        radius: Theme.full(width)
        color: Qt.alpha(Theme.fg, 0.08)
        visible: view.contentHeight > view.height + 2

        Rectangle {
            readonly property real ratio: view.contentHeight > 0 ? Math.min(1, view.height / view.contentHeight) : 1
            readonly property real maxY: Math.max(1, view.contentHeight - view.height)
            readonly property real pos: Math.max(0, Math.min(1, view.contentY / maxY))
            width: parent.width
            height: Math.max(20, Math.round(parent.height * ratio))
            y: Math.round((parent.height - height) * pos)
            radius: parent.radius
            color: Qt.alpha(Theme.fg, 0.35)
        }
    }

    // Drop target over the entire open folder/shelf grid
    Rectangle {
        anchors.fill: parent
        radius: Theme.r(12)
        visible: gridDrop.containsDrag
        color: Qt.alpha(Theme.accent, 0.14)
        border.width: Theme.bw(1.5)
        border.color: Theme.accent
        z: 10

        Rectangle {
            anchors.centerIn: parent
            height: 28
            width: dropLbl.implicitWidth + 24
            radius: Theme.full(height)
            color: Theme.accent

            Text {
                id: dropLbl
                anchors.centerIn: parent
                text: grid.isShelf ? "Drop files to add to shelf" : "Drop files to copy here"
                color: Theme.onAccent
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                font.weight: Font.DemiBold
            }
        }
    }

    DropArea {
        id: gridDrop
        anchors.fill: parent
        keys: ["text/uri-list"]
        onDropped: drop => {
            const moveMode = (drop.proposedAction === Qt.MoveAction)
            grid.filesDropped(drop.urls, moveMode)
            drop.accept(moveMode ? Qt.MoveAction : Qt.CopyAction)
        }
    }
}
