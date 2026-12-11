import QtQuick
import "../../services"
import "../../services/data"

// The Bluetooth module on the bar: lit while the adapter is on, dim while it is off.
Text {
    text: "󰂯"
    color: Net.btOn ? Theme.fg : Qt.alpha(Theme.fg, 0.4)
    font.family: Theme.fontFamily
    font.pixelSize: 13
}
