import QtQuick
import "../../services"

// Pomodoro ring, shown while a timer runs or has finished; a click pauses or resumes it, or
// dismisses a finished one.
Item {
    id: root

    width: 14
    height: 14
    opacity: Pomodoro.active || Pomodoro.done ? 1 : 0
    visible: UserSettings.pomo && opacity > 0

    Behavior on opacity {
        NumberAnimation { duration: 150; easing.type: Easing.OutQuad }
    }

    Canvas {
        id: ring
        anchors.centerIn: parent
        width: 13
        height: 13

        readonly property color ringColor: Pomodoro.done ? Theme.red
            : Pomodoro.paused ? Theme.disabled : Theme.accent

        // the track follows the theme too, or it keeps the old tint until the arc next moves
        readonly property color trackColor: Qt.alpha(Theme.fg, 0.15)

        onRingColorChanged: requestPaint()
        onTrackColorChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d")
            const c = width / 2
            const r = c - 1.5
            const f = Pomodoro.fraction
            ctx.reset()
            ctx.lineWidth = 1.75

            ctx.strokeStyle = String(trackColor)
            ctx.beginPath()
            ctx.arc(c, c, r, 0, 2 * Math.PI)
            ctx.stroke()

            ctx.strokeStyle = String(ringColor)
            ctx.beginPath()
            ctx.arc(c, c, r, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * f)
            ctx.stroke()
        }
    }

    // repaint on every tick while the arc moves
    Connections {
        target: Pomodoro
        function onFractionChanged() { ring.requestPaint() }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: Pomodoro.done ? Pomodoro.stop() : Pomodoro.toggle()
    }
}
