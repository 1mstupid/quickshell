import QtQuick
import Quickshell.Io
import "../../services"
import "../../services/data"

// VPN tab: the saved VPN and WireGuard profiles with a switch each, and the
// external tunnels, which are shown but not controlled here. Polls while open.
Item {
    id: panel

    // the Loader in the drawer sizes this panel
    anchors.fill: parent

    property var vpns: []
    property var _vpns: []
    property int selectedIndex: 0

    onVpnsChanged: {
        if (selectedIndex >= vpns.length)
            selectedIndex = Math.max(0, vpns.length - 1)
    }

    // Keyboard navigation for VPN profiles (j/k or arrows, Enter/Space toggles profile).
    function handleKey(event): bool {
        const k = event.key
        if (k === Qt.Key_Down || k === Qt.Key_J) {
            if (vpns.length > 0) {
                selectedIndex = Math.min(vpns.length - 1, selectedIndex + 1)
                vpnList.positionViewAtIndex(selectedIndex, ListView.Contain)
            }
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_K) {
            if (vpns.length > 0) {
                selectedIndex = Math.max(0, selectedIndex - 1)
                vpnList.positionViewAtIndex(selectedIndex, ListView.Contain)
            }
            return true
        }
        if ((k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) && vpns.length > 0) {
            if (event.isAutoRepeat)
                return true
            const v = vpns[selectedIndex]
            if (v && !v.external) {
                Net.run(["nmcli", "c", v.active ? "down" : "up", "id", v.name],
                    (v.active ? "disconnecting " : "connecting ") + v.name + "…")
            }
            return true
        }
        return false
    }

    Component.onCompleted: refresh()

    Connections {
        target: Net
        function onFinished() { panel.refresh() }
    }

    Timer {
        interval: 5000
        repeat: true
        running: true
        onTriggered: panel.refresh()
    }

    function refresh() {
        savedProc.running = true
    }

    Process {
        id: savedProc

        command: ["nmcli", "-t", "-f", "NAME,TYPE,ACTIVE", "c", "show"]

        stdout: SplitParser {
            onRead: line => {
                const p = line.split(":")
                if (p.length < 3)
                    return
                const active = p[p.length - 1] === "yes"
                const type = p[p.length - 2]
                // nmcli escapes a colon in a name as "\:", and `nmcli c up id` needs the plain name
                const name = p.slice(0, p.length - 2).join(":").replace(/\\:/g, ":")

                if (type === "vpn" || type === "wireguard")
                    panel._vpns.push({ name: name, active: active, external: false })
                else if (type === "tun")
                    panel._vpns.push({ name: name, active: active, external: true })
            }
        }

        onRunningChanged: {
            if (running)
                panel._vpns = []
            else
                panel.vpns = panel._vpns
        }
    }

    Text {
        id: title
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.margins: 10
        text: "VPN"
        color: Theme.accent
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fs(12)
        font.bold: true
    }

    Text {
        anchors.centerIn: parent
        visible: panel.vpns.length === 0
        text: "no VPN profiles"
        color: Theme.disabled
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fs(11)
    }

    ListView {
        id: vpnList
        anchors.top: title.bottom
        anchors.topMargin: 6
        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 22
        clip: true
        spacing: 2
        boundsBehavior: Flickable.StopAtBounds
        model: panel.vpns

        delegate: Rectangle {
            id: vpnRow
            required property var modelData
            required property int index
            readonly property bool selected: panel.selectedIndex === index
            width: ListView.view.width
            height: 30
            radius: Theme.r(8)
            color: selected ? Qt.alpha(Theme.fg, 0.08) : "transparent"
            border.width: selected ? Theme.bw(1) : 0
            border.color: Theme.accent

            Text {
                id: vpnName
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: "󰦝  " + vpnRow.modelData.name
                color: vpnRow.modelData.active ? Theme.green : Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconSm
            }

            Text {
                visible: vpnRow.modelData.external
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: vpnRow.modelData.active ? "on · external" : "external"
                color: vpnRow.modelData.active ? Theme.green : Theme.disabled
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
            }

            Rectangle {
                visible: !vpnRow.modelData.external
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 34
                height: 18
                radius: Theme.r(9)
                color: vpnRow.modelData.active ? Theme.green : Qt.alpha(Theme.fg, 0.15)
                Behavior on color { ColorAnimation { duration: 150 } }

                Rectangle {
                    x: vpnRow.modelData.active ? parent.width - width - 2 : 2
                    anchors.verticalCenter: parent.verticalCenter
                    width: 14
                    height: 14
                    radius: Theme.r(7)
                    color: vpnRow.modelData.active ? Theme.bg : Qt.alpha(Theme.fg, 0.7)
                    Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: Net.run(["nmcli", "c", vpnRow.modelData.active ? "down" : "up",
                        "id", vpnRow.modelData.name],
                        (vpnRow.modelData.active ? "disconnecting " : "connecting ") + vpnRow.modelData.name + "…")
                }
            }
        }
    }

    Text {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        anchors.bottomMargin: 4
        visible: Net.status !== ""
        elide: Text.ElideRight
        text: Net.status
        color: Net.status.indexOf("fail") !== -1 || Net.status.indexOf("Error") !== -1
            ? Theme.alert : Theme.disabled
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fs(11)
    }
}
