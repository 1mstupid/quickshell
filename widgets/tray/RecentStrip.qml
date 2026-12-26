import QtQuick
import QtQuick.Effects
import "../../services"
import "../focus_notch/TrayGlyphs.js" as TrayGlyphs
import "../app_launcher"

// Horizontal RECENT thumbnail strip at the bottom of TrayPanel.
// Shows newest files merged across all pinned folders with keyboard focus,
// multi-select badges, hover quick actions, and multi-URI Wayland drag-out.
Item {
    id: strip

    required property var items             // [{ path, name, folderName, size, mtime, isImage, isMedia }]
    required property var selectedMap       // { [path]: true }
    required property var selectedList      // [path, ...]
    required property bool zoneFocused
    required property int focusedIndex
    required property bool mediaOnly

    signal tileClicked(int index, int modifiers)
    signal tileDoubleClicked(int index)
    signal tileToggleSelect(int index)
    signal tileToggleDrops(string path)
    signal dragStateChanged(bool dragging)

    readonly property int tileSize: 52
    readonly property int tileGap: 8

    implicitHeight: 82

    function ensureVisible(idx) {
        if (idx < 0 || idx >= items.length)
            return
        const x0 = idx * (tileSize + tileGap)
        const x1 = x0 + tileSize
        const pad = 12
        if (x0 < flick.contentX + pad)
            flick.contentX = Math.max(0, x0 - pad)
        else if (x1 > flick.contentX + flick.width - pad)
            flick.contentX = Math.min(Math.max(0, flick.contentWidth - flick.width), x1 - flick.width + pad)
    }

    onFocusedIndexChanged: if (zoneFocused) ensureVisible(focusedIndex)
    onZoneFocusedChanged: if (zoneFocused) ensureVisible(focusedIndex)

    // Header: RECENT + live focused/hovered file caption + right scroll pill
    Item {
        id: headerRow
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 18

        Row {
            anchors.left: parent.left
            anchors.right: scrollPillTrack.left
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "RECENT"
                color: strip.zoneFocused ? Theme.accent : Theme.fgMuted
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10)
                font.weight: Font.DemiBold
                font.letterSpacing: 1.1
            }

            Text {
                readonly property var activeItem: (strip.zoneFocused && strip.focusedIndex >= 0 && strip.focusedIndex < strip.items.length)
                    ? strip.items[strip.focusedIndex] : null
                visible: activeItem !== null
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - 70)
                text: activeItem ? ("·  " + activeItem.name + (activeItem.folderName ? ("  (" + activeItem.folderName + ")") : "")) : ""
                elide: Text.ElideMiddle
                color: Theme.fgFaint
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10)
            }
        }

        // Minimal right-aligned scroll thumb pill matching the mockup
        Rectangle {
            id: scrollPillTrack
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: 38
            height: 6
            radius: Theme.full(height)
            color: Qt.alpha(Theme.fg, 0.14)
            visible: flick.contentWidth > flick.width + 2

            Rectangle {
                readonly property real ratio: flick.contentWidth > 0 ? Math.min(1, flick.width / flick.contentWidth) : 1
                readonly property real maxScroll: Math.max(1, flick.contentWidth - flick.width)
                readonly property real pos: Math.max(0, Math.min(1, flick.contentX / maxScroll))
                width: Math.max(12, Math.round(parent.width * ratio))
                height: parent.height
                x: Math.round((parent.width - width) * pos)
                radius: parent.radius
                color: strip.zoneFocused ? Theme.accent : Qt.alpha(Theme.fg, 0.42)
            }
        }
    }

    // Empty state
    Text {
        visible: strip.items.length === 0
        anchors.left: parent.left
        anchors.top: headerRow.bottom
        anchors.topMargin: 22
        text: strip.mediaOnly ? "No recent media files across pinned folders" : "No recent files found"
        color: Theme.fgFaint
        font.family: Theme.fontFamilySans
        font.pixelSize: Theme.fs(11)
    }

    // Horizontal thumbnail strip
    Flickable {
        id: flick
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: headerRow.bottom
        anchors.topMargin: 8
        height: strip.tileSize + 6
        contentWidth: tileRow.implicitWidth + 4
        contentHeight: height
        clip: true
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds

        Behavior on contentX {
            NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
        }

        // Translate vertical mouse wheel into horizontal strip scrolling
        WheelHandler {
            onWheel: event => {
                const delta = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y)
                    ? event.angleDelta.x : event.angleDelta.y
                const maxX = Math.max(0, flick.contentWidth - flick.width)
                flick.contentX = Math.max(0, Math.min(maxX, flick.contentX - delta * 0.75))
            }
        }

        Row {
            id: tileRow
            x: 2
            y: 3
            spacing: strip.tileGap

            Repeater {
                model: strip.items

                delegate: Item {
                    id: tile
                    required property int index
                    required property var modelData

                    readonly property string path: modelData.path
                    readonly property bool isImage: modelData.isImage === true
                    readonly property bool hasThumb: modelData.hasThumb === true || modelData.isMedia === true
                    readonly property bool selected: strip.selectedMap[path] === true
                    readonly property bool focused: strip.zoneFocused && strip.focusedIndex === index
                    readonly property bool inDrops: TrayService.inDrops(path)
                    readonly property string clipState: TrayService.clipMap[path] || ""
                    readonly property bool hovered: tileHover.hovered || dropsBtnMa.containsMouse || selBtnMa.containsMouse

                    Component.onCompleted: {
                        if (hasThumb)
                            Thumbs.request(path)
                    }

                    readonly property string thumbSrc: isImage ? TrayService.fileUrl(path)
                        : (hasThumb && Thumbs.done[path] === true) ? Thumbs.urlOf(path) : ""

                    width: strip.tileSize
                    height: strip.tileSize
                    scale: focused ? 1.05 : 1.0
                    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.name + (selected ? ", selected" : "")

                    // Multi-file Wayland drag-out
                    DragHandler {
                        id: dragHandler
                        target: null
                        onActiveChanged: strip.dragStateChanged(active)
                    }

                    Drag.active: dragHandler.active
                    Drag.dragType: Drag.Automatic
                    Drag.supportedActions: Qt.CopyAction | Qt.MoveAction
                    Drag.mimeData: {
                        const batch = (tile.selected && strip.selectedList.length > 0)
                            ? strip.selectedList : [tile.path]
                        return { "text/uri-list": batch.map(TrayService.fileUrl).join("\r\n") + "\r\n" }
                    }
                    Drag.hotSpot.x: tile.width / 2
                    Drag.hotSpot.y: tile.height / 2

                    HoverHandler {
                        id: tileHover
                    }

                    Rectangle {
                        id: frameRect
                        anchors.fill: parent
                        radius: Theme.r(12)
                        color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.08)
                        opacity: dragHandler.active ? 0.45 : (tile.clipState === "cut" ? 0.58 : 1.0)
                        Behavior on opacity { NumberAnimation { duration: 100 } }

                        Item {
                            id: tileMask
                            anchors.fill: parent
                            visible: false
                            layer.enabled: true
                            Rectangle { anchors.fill: parent; radius: frameRect.radius; color: "white" }
                        }

                        Image {
                            id: img
                            anchors.fill: parent
                            source: tile.thumbSrc
                            sourceSize.width: 108
                            sourceSize.height: 108
                            fillMode: Image.PreserveAspectCrop
                            autoTransform: true
                            asynchronous: true
                            visible: status === Image.Ready
                            layer.enabled: true
                            layer.effect: MultiEffect {
                                maskEnabled: true
                                maskSource: tileMask
                                maskThresholdMin: 0.5
                                maskSpreadAtMin: 1.0
                            }
                        }

                        // Fallback glyph + extension label for documents, archives, code, etc.
                        Column {
                            anchors.centerIn: parent
                            visible: img.status !== Image.Ready
                            spacing: 2

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: TrayGlyphs.glyphFor(tile.path, false)
                                color: Theme.fgMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(18)
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                readonly property string ext: {
                                    const d = tile.modelData.name.lastIndexOf(".")
                                    return d > 0 ? tile.modelData.name.slice(d + 1, d + 5).toUpperCase() : ""
                                }
                                visible: ext !== ""
                                text: ext
                                color: Theme.fgFaint
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(8)
                                font.weight: Font.DemiBold
                            }
                        }

                        // Subtle tint wash when selected
                        Rectangle {
                            anchors.fill: parent
                            radius: parent.radius
                            visible: tile.selected
                            color: Qt.alpha(Theme.accent, 0.22)
                        }

                        // Click / Double-click target (TapHandler cooperates cleanly with DragHandler)
                        TapHandler {
                            id: tileTap
                            onTapped: {
                                if (tileTap.tapCount >= 2)
                                    strip.tileDoubleClicked(tile.index)
                                else
                                    strip.tileClicked(tile.index, tileTap.point.modifiers)
                            }
                        }

                        // Hover quick action 1 (top-left): add/remove from Drops
                        Rectangle {
                            z: 5
                            visible: tile.hovered || tile.inDrops
                            x: 4
                            y: 4
                            width: 18
                            height: 18
                            radius: Theme.r(6)
                            color: tile.inDrops ? Theme.accent : Qt.rgba(0.05, 0.05, 0.07, 0.78)
                            border.width: 1
                            border.color: tile.inDrops ? Theme.accent : Qt.alpha("#ffffff", 0.18)

                            Text {
                                anchors.centerIn: parent
                                text: tile.inDrops ? "󰄬" : "󰐕"
                                color: tile.inDrops ? Theme.onAccent : "#ffffff"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                            }

                            MouseArea {
                                id: dropsBtnMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: strip.tileToggleDrops(tile.path)
                            }
                        }

                        // Hover quick action 2 (bottom-left): toggle multi-select
                        Rectangle {
                            z: 5
                            visible: tile.hovered || tile.selected
                            x: 4
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 4
                            width: 18
                            height: 18
                            radius: Theme.r(6)
                            color: tile.selected ? Theme.accent : Qt.rgba(0.05, 0.05, 0.07, 0.78)
                            border.width: 1
                            border.color: tile.selected ? Theme.accent : Qt.alpha("#ffffff", 0.18)

                            Text {
                                anchors.centerIn: parent
                                text: tile.selected ? "󰄬" : "󰄰"
                                color: tile.selected ? Theme.onAccent : "#ffffff"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                            }

                            MouseArea {
                                id: selBtnMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: strip.tileToggleSelect(tile.index)
                            }
                        }

                        // Yank / Cut register badge (bottom-right)
                        Rectangle {
                            z: 5
                            visible: tile.clipState !== ""
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: 4
                            width: 16
                            height: 16
                            radius: Theme.r(5)
                            color: tile.clipState === "cut" ? Theme.alert : Theme.green

                            Text {
                                anchors.centerIn: parent
                                text: tile.clipState === "cut" ? "󰆐" : "󰆏"
                                color: tile.clipState === "cut" ? Theme.onAlert : Theme.onAccent
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(9)
                            }
                        }

                        // Focus / selection / yank-cut border
                        Rectangle {
                            anchors.fill: parent
                            radius: parent.radius
                            color: "transparent"
                            border.width: (tile.focused || tile.selected || tile.clipState !== "") ? Theme.bw(2) : Theme.bw(1)
                            border.color: tile.focused ? Theme.accent
                                : tile.clipState === "cut" ? Theme.alert
                                : tile.clipState === "copy" ? Theme.green
                                : tile.selected ? Qt.alpha(Theme.accent, 0.8)
                                : Theme.surfaceBorder
                        }
                    }
                }
            }
        }
    }
}
