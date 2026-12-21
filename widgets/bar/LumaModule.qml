import QtQuick
import "../../services"
import "../common"

// Activity-only bar module for Luma: appears while Luma is thinking or holding
// an unread reply, then fades back out once opened. Left-click opens the
// launcher straight into `?` mode; right-click cancels an active run.
Item {
    id: root

    readonly property bool active: (Luma.busy || Luma.unread) && !Luma.panelOpen

    implicitWidth: contentRow.implicitWidth
    implicitHeight: contentRow.implicitHeight
    opacity: active ? 1 : 0
    visible: UserSettings.lumaModule && opacity > 0

    Behavior on opacity {
        NumberAnimation { duration: 160; easing.type: Easing.OutQuad }
    }

    Row {
        id: contentRow
        spacing: 6

        LumaSpark {
            anchors.verticalCenter: parent.verticalCenter
            size: Math.round(12 * Theme.barScale / 0.95)
            watching: Luma.watching
            thinking: Luma.busy && !Luma.watching
            ready: !Luma.busy && Luma.unread && Luma.error === ""
            errored: !Luma.busy && Luma.error !== ""
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: Luma.watching ? ("Watching · " + Luma.watchLeftSec + "s")
                : Luma.busy ? "Thinking"
                : (Luma.error !== "" ? "Luma !" : "Ready")
            font.family: Theme.fontFamilyAlt
            font.pixelSize: Theme.fs(Math.round(11 * Theme.barScale / 0.95))
            font.weight: Font.Medium
            color: Luma.watching ? Theme.alert
                : Luma.busy ? Theme.fg
                : (Luma.error !== "" ? Theme.alert : Theme.primary)
        }
    }

    MouseArea {
        anchors.fill: parent
        anchors.margins: -4
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton && Luma.busy)
                Luma.cancel()
            else if (Luma.watching)
                Luma.stopWatchEarly()
            else
                Luma.openInLauncher()
        }
    }
}
