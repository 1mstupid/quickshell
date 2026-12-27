import QtQuick
import "../../services"
import "../../services/data"

// Bluetooth tab: the power switch, the paired devices (click to connect or
// disconnect) and, after a scan, the nearby devices to pair. Without an
// adapter the tab says so. The lists follow Quickshell's Bluetooth service;
// the actions go through bluetoothctl, which reports errors and pairs.
Item {
    id: panel

    // the Loader in the drawer sizes this panel
    anchors.fill: parent

    readonly property bool btPresent: Net.btPresent
    readonly property bool btOn: Net.btOn
    readonly property bool btScanning: scan.running
    // unpaired devices are only listed once this panel has looked for them
    property bool scanned: false
    property int selectedIndex: 0

    onRowsChanged: {
        if (selectedIndex >= rows.length)
            selectedIndex = Math.max(0, rows.length - 1)
    }

    // Keyboard navigation for Bluetooth list (j/k or arrows, Enter/Space connect/pair, s scan, p power).
    function handleKey(event): bool {
        const k = event.key
        if (k === Qt.Key_Down || k === Qt.Key_J) {
            if (rows.length > 0) {
                selectedIndex = Math.min(rows.length - 1, selectedIndex + 1)
                btList.positionViewAtIndex(selectedIndex, ListView.Contain)
            }
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_K) {
            if (rows.length > 0) {
                selectedIndex = Math.max(0, selectedIndex - 1)
                btList.positionViewAtIndex(selectedIndex, ListView.Contain)
            }
            return true
        }
        if ((k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) && rows.length > 0) {
            if (event.isAutoRepeat)
                return true
            const d = rows[selectedIndex]
            if (d) {
                if (!d.paired) btPairNew(d)
                else btToggleDevice(d)
            }
            return true
        }
        if (k === Qt.Key_S && btPresent && btOn) {
            if (event.isAutoRepeat)
                return true
            btScan()
            return true
        }
        if (k === Qt.Key_P && btPresent) {
            if (event.isAutoRepeat)
                return true
            Net.run(["bluetoothctl", "power", btOn ? "off" : "on"], btOn ? "bluetooth off" : "bluetooth on")
            return true
        }
        return false
    }

    // one list: paired devices, then the new ones found by a scan. A device
    // with no name of its own is called by its address, and is left out.
    readonly property var rows: {
        if (!btOn)
            return []
        const paired = Net.btDevices.filter(d => d.paired)
        const found = scanned
            ? Net.btDevices.filter(d => !d.paired && !/^([0-9A-F]{2}-){5}[0-9A-F]{2}$/i.test(d.name))
            : []
        return paired.concat(found)
    }

    // closing the panel ends a scan it started
    Component.onDestruction: if (scan.running && Net.btAdapter) Net.btAdapter.discovering = false

    function btScan() {
        if (btScanning || !Net.btAdapter)
            return
        scanned = true
        Net.btAdapter.discovering = true
        scan.start()
    }

    function btToggleDevice(d) {
        Net.run(["bluetoothctl", d.connected ? "disconnect" : "connect", d.address],
            (d.connected ? "disconnecting " : "connecting ") + d.name + "…")
    }

    function btPairNew(d) {
        Net.run(["sh", "-c",
            "bluetoothctl pair " + d.address + " && bluetoothctl trust " + d.address
            + " && bluetoothctl connect " + d.address],
            "pairing " + d.name + "…")
    }

    Timer {
        id: scan
        interval: 8000
        onTriggered: if (Net.btAdapter) Net.btAdapter.discovering = false
    }

    // header: title, then pair new and the power switch
    Item {
        id: header
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 10
        height: 24

        Text {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: "Bluetooth"
            color: Theme.accent
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(12)
            font.bold: true
        }

        Rectangle {
            id: powerPill
            visible: panel.btPresent
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: 34
            height: 18
            radius: Theme.r(9)
            color: panel.btOn ? Theme.accent : Qt.alpha(Theme.fg, 0.15)
            Behavior on color { ColorAnimation { duration: 150 } }

            Rectangle {
                x: panel.btOn ? parent.width - width - 2 : 2
                anchors.verticalCenter: parent.verticalCenter
                width: 14
                height: 14
                radius: Theme.r(7)
                color: panel.btOn ? Theme.bg : Qt.alpha(Theme.fg, 0.7)
                Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: Net.run(["bluetoothctl", "power", panel.btOn ? "off" : "on"],
                    panel.btOn ? "bluetooth off" : "bluetooth on")
            }
        }

        Rectangle {
            visible: panel.btPresent && panel.btOn
            anchors.right: powerPill.left
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 74
            height: 22
            radius: Theme.r(7)
            color: Qt.alpha(Theme.fg, pairMa.containsMouse ? 0.18 : 0.1)

            Text {
                anchors.centerIn: parent
                text: panel.btScanning ? "scanning…" : "pair new"
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
            }
            MouseArea {
                id: pairMa
                anchors.fill: parent
                hoverEnabled: true
                onClicked: panel.btScan()
            }
        }
    }

    Text {
        anchors.centerIn: parent
        visible: !panel.btPresent
        text: "no bluetooth adapter"
        color: Theme.disabled
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fs(11)
    }

    ListView {
        id: btList
        anchors.top: header.bottom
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
        model: panel.rows

        delegate: Rectangle {
            id: btRow
            required property var modelData
            required property int index
            readonly property bool connected: modelData?.connected ?? false
            readonly property bool isNew: !(modelData?.paired ?? false)
            readonly property bool selected: panel.selectedIndex === index
            width: ListView.view.width
            height: 30
            radius: Theme.r(8)
            color: btRow.connected ? Qt.alpha(Theme.accent, 0.25)
                 : btMa.containsMouse || btRow.selected ? Qt.alpha(Theme.fg, 0.1)
                 : "transparent"
            border.width: btRow.selected ? Theme.bw(1) : 0
            border.color: Theme.accent
            Behavior on color { ColorAnimation { duration: 120 } }

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.right: btTag.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: (btRow.isNew ? "󰂱  " : "󰂯  ") + (btRow.modelData?.name ?? "")
                color: btRow.isNew ? Qt.alpha(Theme.fg, 0.7)
                     : btRow.connected ? Theme.accent : Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconSm
                font.bold: btRow.connected
                elide: Text.ElideRight
            }

            Text {
                id: btTag
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: btRow.isNew ? "pair"
                    : !btRow.connected ? "paired"
                    : btRow.modelData.batteryAvailable ? Math.round(btRow.modelData.battery * 100) + "%"
                    : "connected"
                color: btRow.connected ? Theme.green : Theme.disabled
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
            }

            MouseArea {
                id: btMa
                anchors.fill: parent
                hoverEnabled: true
                onClicked: btRow.isNew ? panel.btPairNew(btRow.modelData) : panel.btToggleDevice(btRow.modelData)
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
