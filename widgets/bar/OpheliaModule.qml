import QtQuick
import "../../services"
import "../common"

// Activity-only bar module for Ophelia: appears while Ophelia is thinking or holding
// an unread reply, then fades back out once opened. Left-click opens the
// launcher straight into `?` mode; right-click cancels an active run.
Item {
    id: root

    readonly property bool active: (Ophelia.busy || Ophelia.waitingForUser || Ophelia.unread) && !Ophelia.panelOpen
    readonly property int maxWidth: Math.round(140 * Theme.barScale / 0.95)

    implicitWidth: Math.min(maxWidth, spark.width + contentRow.spacing + statusText.implicitWidth)
    implicitHeight: contentRow.implicitHeight
    width: implicitWidth
    height: implicitHeight
    clip: true
    opacity: active ? 1 : 0
    visible: UserSettings.opheliaModule && opacity > 0

    Behavior on opacity {
        NumberAnimation { duration: 160; easing.type: Easing.OutQuad }
    }

    Row {
        id: contentRow
        anchors.verticalCenter: parent.verticalCenter
        spacing: Math.round(6 * Theme.barScale / 0.95)

        OpheliaSpark {
            id: spark
            anchors.verticalCenter: parent.verticalCenter
            size: Math.round(15 * Theme.barScale / 0.95)
            watching: Ophelia.watching
            runningStep: Ophelia.runningStep && !Ophelia.watching
            thinking: Ophelia.busy && !Ophelia.watching && !Ophelia.runningStep
            waiting: Ophelia.waitingForUser
            ready: !Ophelia.busy && !Ophelia.waitingForUser && Ophelia.unread && Ophelia.error === ""
            errored: !Ophelia.busy && !Ophelia.waitingForUser && Ophelia.error !== ""
        }

        ShimmerText {
            id: statusText
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(Math.max(0, root.maxWidth - spark.width - contentRow.spacing), implicitWidth)
            text: Ophelia.watching ? ("Watching · " + Ophelia.watchLeftSec + "s")
                : Ophelia.waitingForUser ? "Confirm"
                : Ophelia.runningStep ? "Working"
                : Ophelia.busy ? "Thinking"
                : (Ophelia.error !== "" ? "Ophelia !" : "Ready")
            fontFamily: Theme.fontFamilyAlt
            pixelSize: Theme.fs(Math.round(11 * Theme.barScale / 0.95))
            fontWeight: Font.Medium
            shimmering: Ophelia.busy && !Ophelia.watching
            color: Ophelia.watching ? Theme.alert
                : Ophelia.waitingForUser ? Theme.primary
                : Ophelia.busy ? Theme.fg
                : (Ophelia.error !== "" ? Theme.alert : Theme.primary)
        }
    }

    MouseArea {
        anchors.fill: parent
        anchors.margins: -4
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton && (Ophelia.busy || Ophelia.taskActive))
                Ophelia.cancel()
            else if (Ophelia.watching)
                Ophelia.stopWatchEarly()
            else
                Ophelia.openInLauncher()
        }
    }
}
