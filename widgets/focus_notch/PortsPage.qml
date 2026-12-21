import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Notifications
import Quickshell.Services.Pipewire
import Quickshell.Services.Mpris
import "../../services"
import "../../services/data"
import "../notch"
import "../bar/media"
import "../bar"

// The Ports page of the focus notch: what is listening on this machine and what the network
// can reach, with a two-tap close for a process. Its state comes from Ports, passed in as `notch`.
Item {
    id: page

    // the notch that owns the state and the actions this page shows
    required property var notch

    property int selectedIndex: 0
    onVisibleChanged: if (visible) selectedIndex = 0

    // Keyboard navigation for Ports (j/k or arrows, c/Enter copy, o open web, x twice arm & close).
    function handleKey(event): bool {
        const n = Ports.ports.length
        const k = event.key
        if (k === Qt.Key_Down || k === Qt.Key_J) {
            if (n > 0) {
                selectedIndex = Math.min(n - 1, selectedIndex + 1)
                portsList.positionViewAtIndex(selectedIndex, ListView.Contain)
            }
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_K) {
            if (n > 0) {
                selectedIndex = Math.max(0, selectedIndex - 1)
                portsList.positionViewAtIndex(selectedIndex, ListView.Contain)
            }
            return true
        }
        if (n === 0)
            return false
        const p = Ports.ports[Math.max(0, Math.min(n - 1, selectedIndex))]
        if (!p)
            return false
        if (k === Qt.Key_C || k === Qt.Key_Return || k === Qt.Key_Enter) {
            Ports.copy(p)
            return true
        }
        if (k === Qt.Key_O && Ports.isWeb(p)) {
            Ports.openWeb(p)
            return true
        }
        if (k === Qt.Key_X && p.pid > 0) {
            if (Ports.armed === p.key) Ports.close(p)
            else Ports.arm(p)
            return true
        }
        return false
    }

    // the headline: how many, and how many are open to the network
    Item {
        id: portsHead
        x: 18
        width: page.width - 36
        height: 38

        Column {
            spacing: 2

            Text {
                text: Ports.ports.length + " listening"
                color: Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(15)
                font.weight: Font.DemiBold
            }
            Text {
                text: Ports.exposedCount > 0 ? Ports.exposedCount + " open to the network"
                                             : "None reachable from the network"
                color: Ports.exposedCount > 0 ? Theme.red : Theme.green
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
            }
        }
        Text {
            anchors.right: parent.right
            text: Ports.note !== "" ? Ports.note : Ports.loaded ? "" : "looking…"
            color: Ports.note !== "" ? Theme.green : Qt.alpha(Theme.fg, 0.4)
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(11)
        }
    }

    // a click copies the address; the buttons on a hovered row open it or close its process
    ListView {
        id: portsList
        x: 12
        y: portsHead.height + 6
        width: page.width - 30
        height: parent.height - y - 12
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: Ports.ports

        delegate: Item {
            id: portRow
            required property var modelData
            required property int index
            // waiting for the second tap that closes its process
            readonly property bool armed: Ports.armed === modelData.key
            readonly property bool selected: page.selectedIndex === index
            // scrolled out of the list, a row gets no hint
            readonly property bool onScreen: y + height / 2 > portsList.contentY
                && y + height / 2 < portsList.contentY + portsList.height

            width: portsList.width
            height: 34

            HoverHandler { id: portHover }

            Rectangle {
                anchors.fill: parent
                anchors.topMargin: 1
                anchors.bottomMargin: 1
                radius: Theme.r(8)
                color: portRow.armed ? Qt.alpha(Theme.red, 0.16)
                     : portHover.hovered || portRow.selected ? Qt.alpha(Theme.fg, 0.08) : "transparent"
                border.width: portRow.selected && !portRow.armed ? Theme.bw(1) : 0
                border.color: Qt.alpha(Theme.accent, 0.7)
                Behavior on color { ColorAnimation { duration: 120 } }
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: Ports.copy(portRow.modelData)
                Accessible.role: Accessible.Button
                Accessible.name: "Copy port " + portRow.modelData.port
                Accessible.ignored: !portRow.onScreen
            }

            // red when the network can reach it, grey when only this machine can
            Rectangle {
                id: portDot
                anchors.verticalCenter: parent.verticalCenter
                x: 10
                width: 8
                height: 8
                radius: Theme.r(4)
                color: portRow.modelData.exposed ? Theme.red : Qt.alpha(Theme.fg, 0.25)
            }
            Text {
                id: portNumber
                anchors.verticalCenter: parent.verticalCenter
                x: 28
                width: 56
                text: ":" + portRow.modelData.port
                color: Theme.fg
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(13)
                font.bold: true
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: portNumber.right
                anchors.right: portConns.visible ? portConns.left : portDetail.left
                anchors.rightMargin: 10
                text: portRow.modelData.process !== "" ? portRow.modelData.process : "unknown owner"
                color: portRow.modelData.process !== "" ? Theme.fg : Qt.alpha(Theme.fg, 0.4)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
                elide: Text.ElideRight
            }
            // live connections to it: what turns "open" into "in use"
            Rectangle {
                id: portConns
                visible: portRow.modelData.conns > 0
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: portDetail.left
                anchors.rightMargin: 8
                width: connCount.implicitWidth + 12
                height: 20
                radius: Theme.r(10)
                color: Qt.alpha(Theme.fg, 0.1)

                Text {
                    id: connCount
                    anchors.centerIn: parent
                    text: portRow.modelData.conns
                    color: Theme.fg
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(11)
                }
            }
            Text {
                id: portDetail
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: portActions.left
                anchors.rightMargin: 8
                // armed, the detail stops describing and asks
                text: portRow.armed ? "press again to close  ·  pid " + portRow.modelData.pid
                    : portRow.modelData.proto
                      + (portRow.modelData.pid > 0 ? "  ·  pid " + portRow.modelData.pid : "")
                      + (portRow.modelData.exposed ? "  ·  " + portRow.modelData.host : "")
                color: portRow.armed ? Theme.red : Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(10)
            }
            // open and close, only under the pointer (or armed): fixed buttons on every
            // row would be noise. Without a pid there is nothing to close.
            Row {
                id: portActions
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                anchors.rightMargin: 8
                spacing: 4
                opacity: portHover.hovered || portRow.armed || portRow.selected ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 120 } }

                IconButton {
                    width: 26
                    height: 26
                    visible: Ports.isWeb(portRow.modelData) && !portRow.armed
                    enabled: portActions.opacity > 0
                    glyph: "󰏌"
                    Accessible.name: "Open in browser"
                    onClicked: Ports.openWeb(portRow.modelData)
                }
                IconButton {
                    width: 26
                    height: 26
                    visible: portRow.modelData.pid > 0
                    enabled: portActions.opacity > 0
                    danger: portRow.armed
                    glyph: "󰙦"
                    Accessible.name: "Close process"
                    onClicked: portRow.armed ? Ports.close(portRow.modelData) : Ports.arm(portRow.modelData)
                }
            }
        }
    }

    Text {
        visible: Ports.loaded && Ports.ports.length === 0
        y: portsHead.height + 14
        x: 18
        text: "Nothing is listening, or ss is not installed"
        color: Qt.alpha(Theme.fg, 0.5)
        font.family: Theme.fontFamilySans
        font.pixelSize: Theme.fs(12)
    }
}
