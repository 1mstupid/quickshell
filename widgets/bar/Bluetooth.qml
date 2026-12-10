import QtQuick
import "../../services"
import "../../services/data"

// The Bluetooth module on the bar: lit while the adapter is on, dim while it is off. It reads
// the state the drawer's tile reads, through Net, and polls it only while the module is on.
Item {
    id: root

    implicitWidth: label.implicitWidth
    implicitHeight: label.implicitHeight

    Timer {
        interval: 5000
        running: UserSettings.bluetoothModule
        repeat: true
        triggeredOnStart: true
        onTriggered: Net.refreshState()
    }

    Text {
        id: label
        anchors.centerIn: parent
        text: "󰂯"
        font.family: Theme.fontFamily
        font.pixelSize: 13
        color: Net.btOn ? Theme.fg : Qt.alpha(Theme.fg, 0.4)
    }
}
