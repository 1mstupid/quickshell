import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"

// A hairline around one screen in the notch's colour, with rounded inner corners, so
// the notch reads as part of the screen's edge. Only with the notch style: a pill
// floats clear of the edge and the filled bar has an edge of its own. Hidden while
// the overview is open. Clicks pass through.
PanelWindow {
    id: root

    property var modelData
    screen: modelData

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "quickshell-border"
    visible: Theme.barStateReady && UserSettings.barStyle === "notch" && !UserSettings.islands && !Overview.open
    // an empty region: every click goes through
    mask: Region {}

    readonly property int thickness: 1
    // the inner corners' radius
    readonly property int corner: 12

    // A rectangle's border, larger than the screen by the corner radius, so that only
    // its straight inner part and its inner corners are on screen
    Rectangle {
        anchors.fill: parent
        anchors.margins: -root.corner
        color: "transparent"
        radius: 2 * root.corner + root.thickness
        border.width: root.corner + root.thickness
        // as translucent as the notch under the Liquid glass setting
        border.color: Qt.alpha(Theme.bg, UserSettings.liquidGlass ? 0.72 : 1)
    }
}
