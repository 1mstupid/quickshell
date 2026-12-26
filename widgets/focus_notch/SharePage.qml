import QtQuick
import Quickshell
import "../../services"

// The Share page of the focus notch: the files queued for a Taildrop send, each with a
// remove x, target device switcher, and cancel/send under them. A file dropped on the page joins the queue.
Item {
    id: page

    readonly property int pad: 18
    readonly property int actionsH: 28
    property int selectedIndex: 0

    onVisibleChanged: {
        if (visible) {
            selectedIndex = 0
            ShareService.refreshTargets()
        }
    }

    Connections {
        target: ShareService
        function onQueuedFilesChanged() {
            if (page.selectedIndex >= ShareService.queuedFiles.length)
                page.selectedIndex = Math.max(0, ShareService.queuedFiles.length - 1)
        }
    }

    function openPicker() {
        Quickshell.execDetached([Quickshell.shellDir + "/lumin-share-picker"])
    }

    // Keyboard controls: j/k/h/l/arrows select queued file, y/^y copy file, Y/^⇧Y copy path,
    // x/Del remove, a add files, t cycle target, Enter send/pick.
    function handleKey(event): bool {
        const k = event.key
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0
        const plain = !ctrl && !shift
        const n = ShareService.queuedFiles.length
        if (k === Qt.Key_Y && n > 0) {
            const f = ShareService.queuedFiles[Math.max(0, Math.min(n - 1, selectedIndex))]
            if (f) {
                if (shift) TrayService.copyPaths([f])
                else TrayService.copyFiles([f])
            }
            return true
        }
        if (!plain)
            return false
        if (k === Qt.Key_A) {
            openPicker()
            return true
        }
        if (k === Qt.Key_T && ShareService.targets.length > 1) {
            ShareService.cycleTarget()
            Sounds.play("slide")
            return true
        }
        if (k === Qt.Key_Down || k === Qt.Key_J || k === Qt.Key_Right || k === Qt.Key_L) {
            if (n > 0) {
                selectedIndex = Math.min(n - 1, selectedIndex + 1)
                return true
            }
            return false
        }
        if (k === Qt.Key_Up || k === Qt.Key_K || k === Qt.Key_Left || k === Qt.Key_H) {
            if (n > 0) {
                selectedIndex = Math.max(0, selectedIndex - 1)
                return true
            }
            return false
        }
        if ((k === Qt.Key_X || k === Qt.Key_Delete || k === Qt.Key_Backspace) && n > 0) {
            const f = ShareService.queuedFiles[Math.max(0, Math.min(n - 1, selectedIndex))]
            if (f) {
                Sounds.play("slide")
                ShareService.removeFile(f)
            }
            return true
        }
        if (k === Qt.Key_Return || k === Qt.Key_Enter) {
            if (n > 0 && !ShareService.sending && !ShareService.expanding && ShareService.selectedDevice !== "") {
                ShareService.send()
            } else if (n === 0) {
                openPicker()
            }
            return true
        }
        return false
    }

    // the queued files as scrollable tiles, wrapping cleanly past 2 rows
    Flickable {
        id: queue
        x: page.pad
        y: 12
        width: page.width - 2 * page.pad
        height: page.height - y - page.actionsH - 24
        contentWidth: width
        contentHeight: tileFlow.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        Flow {
            id: tileFlow
            width: queue.width
            spacing: 8

            Repeater {
                model: ShareService.queuedFiles

                Rectangle {
                    id: tile
                    required property string modelData
                    required property int index
                    readonly property bool selected: page.selectedIndex === index

                    width: 150
                    height: 40
                    radius: Theme.r(10)
                    color: selected ? Qt.alpha(Theme.accent, 0.14) : Qt.alpha(Theme.fg, 0.06)
                    border.width: selected ? Theme.bw(1) : 0
                    border.color: Theme.accent

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.right: parent.right
                        anchors.rightMargin: 22
                        anchors.verticalCenter: parent.verticalCenter
                        text: tile.modelData.split("/").pop()
                        elide: Text.ElideRight
                        color: Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                    }

                    // the remove x, in the tile's top-right corner
                    Text {
                        id: removeGlyph
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.topMargin: 3
                        anchors.rightMargin: 6
                        text: "󰅖"
                        color: Qt.alpha(Theme.fg, removeMouse.containsMouse ? 0.9 : 0.4)
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(9)
                    }
                    MouseArea {
                        id: removeMouse
                        anchors.right: parent.right
                        anchors.top: parent.top
                        width: 18
                        height: 18
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShareService.removeFile(tile.modelData)
                        Accessible.role: Accessible.Button
                        Accessible.name: "Remove " + tile.modelData.split("/").pop()
                        // not for a tile cut off below the area
                        Accessible.ignored: tile.y + tile.height / 2 < queue.contentY
                            || tile.y + tile.height / 2 > queue.contentY + queue.height
                    }
                }
            }
        }

        Text {
            visible: ShareService.queuedFiles.length === 0
            anchors.centerIn: parent
            text: "Drop files here or press a to pick"
            color: Theme.fgFaint
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(12)
        }
    }

    // Subtle scrollbar when the queue grows beyond the visible rows.
    Rectangle {
        visible: queue.contentHeight > queue.height + 1
        anchors.right: queue.right
        y: queue.y + (queue.contentY / Math.max(1, queue.contentHeight)) * queue.height
        width: 2
        height: Math.max(16, (queue.height / Math.max(1, queue.contentHeight)) * queue.height)
        radius: 1
        color: Qt.alpha(Theme.fg, 0.28)
    }

    // target device switcher + status: shown bottom-left, beside the actions
    Row {
        anchors.left: parent.left
        anchors.leftMargin: page.pad
        anchors.right: actions.left
        anchors.rightMargin: 10
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 10
        height: page.actionsH
        spacing: 8

        Rectangle {
            id: targetChip
            visible: ShareService.selectedDevice !== ""
            anchors.verticalCenter: parent.verticalCenter
            height: 22
            width: Math.min(180, targetRow.implicitWidth + 16)
            radius: Theme.full(height)
            color: Qt.alpha(Theme.fg, targetMa.containsMouse && ShareService.targets.length > 1 ? 0.14 : 0.08)
            Behavior on color { ColorAnimation { duration: 120 } }

            Row {
                id: targetRow
                anchors.centerIn: parent
                spacing: 6

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 6
                    height: 6
                    radius: Theme.full(width)
                    color: ShareService.selectedTarget && ShareService.selectedTarget.online
                        ? Theme.green : Theme.disabled
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(148, implicitWidth)
                    elide: Text.ElideRight
                    text: ShareService.selectedTargetLabel
                    color: Qt.alpha(Theme.fg, 0.8)
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(10)
                }
            }

            MouseArea {
                id: targetMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: ShareService.targets.length > 1 ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: ShareService.cycleTarget()
                Accessible.role: Accessible.Button
                Accessible.name: "Target device " + ShareService.selectedTargetLabel
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, parent.width - (targetChip.visible ? targetChip.width + 8 : 0))
            elide: Text.ElideRight
            text: ShareService.expanding ? "Preparing files…"
                : ShareService.sending ? "Sending…"
                : ShareService.selectedDevice === "" ? "no Taildrop peer"
                : ShareService.lastError !== "" ? ShareService.lastError
                : ShareService.queuedFiles.length > 0 ? ShareService.totalFileCount + " files (" + ShareService.formatSize(ShareService.totalSize) + ")"
                : ""
            color: ShareService.lastError !== "" ? Theme.alert : Theme.fgFaint
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(11)
        }
    }

    Row {
        id: actions
        anchors.right: parent.right
        anchors.rightMargin: page.pad
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 10
        spacing: 8
        visible: ShareService.queuedFiles.length > 0

        PillButton {
            label: "Cancel"
            enabled: !ShareService.sending && !ShareService.expanding
            onClicked: ShareService.clearQueue()
        }
        PillButton {
            label: "Send"
            main: true
            enabled: !ShareService.sending && !ShareService.expanding
            onClicked: ShareService.send()
        }
    }

    // a file dropped anywhere on the page joins the queue
    DropArea {
        anchors.fill: parent
        keys: ["text/uri-list"]
        onDropped: drop => {
            ShareService.addUrls(drop.urls)
            drop.accept(Qt.CopyAction)
        }
    }
}
