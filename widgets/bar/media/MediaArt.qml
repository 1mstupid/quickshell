import QtQuick
import QtQuick.Effects
import "../../../services"

// The playing track's cover in a frame, with a ring round it that fills as the track plays
// (circular by default; square outline in outlined skins like 16-bit). It is the bar's media
// module's other half (see "Album art" in the settings): the bar places it beside the wave, or
// at the other end of the notch. A track with no cover, or one still loading, shows a note on
// a dim backdrop. Left click opens the focus notch on Home, as the wave does.
Item {
    id: root

    // the whole thing, ring included; slightly larger inside a taller stacked-clock center notch
    readonly property bool tallHost: UserSettings.clockModule && UserSettings.clockShows === "stacked"
    readonly property int size: Math.round((tallHost ? 26 : 24) * Theme.barScale)
    readonly property real ringWidth: 2
    readonly property real fraction: media.timed ? Math.max(0, Math.min(1, media.pos / media.len)) : 0
    readonly property bool square: Theme.skin.outline

    implicitWidth: size
    implicitHeight: size

    // read only while it shows: the position ticks four times a second while a track plays
    MediaState {
        id: media
        active: root.visible
    }

    opacity: media.present ? 1 : 0
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutQuad } }

    onFractionChanged: ring.requestPaint()
    onSquareChanged: ring.requestPaint()

    Item {
        id: frame
        anchors.centerIn: parent
        width: root.size - 2 * (root.ringWidth + 1.5)
        height: width

        Rectangle {
            anchors.fill: parent
            radius: Theme.full(width)
            color: Qt.alpha(Theme.fg, 0.1)

            Text {
                anchors.centerIn: parent
                visible: cover.status !== Image.Ready
                text: "󰎆"
                color: Qt.alpha(Theme.fg, Theme.iconOff)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconSm
            }
        }

        // rounding by mask, since clip only cuts square corners
        Item {
            id: coverMask
            anchors.fill: parent
            visible: false
            layer.enabled: true
            Rectangle { anchors.fill: parent; radius: Theme.full(width); color: "white" }
        }
        Image {
            id: cover
            anchors.fill: parent
            source: media.player?.trackArtUrl ?? ""
            // twice the size, so the cover is sharp on a scaled screen
            sourceSize: Qt.size(width * 2, height * 2)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            visible: status === Image.Ready
            layer.enabled: true
            layer.effect: MultiEffect {
                maskEnabled: true
                maskSource: coverMask
            }
        }
    }

    Canvas {
        id: ring
        anchors.fill: parent
        // bound here, so a colorscheme change repaints it
        readonly property color accent: Theme.accent
        readonly property color track: Qt.alpha(Theme.fg, 0.15)
        onAccentChanged: requestPaint()
        onTrackChanged: requestPaint()
        onWidthChanged: requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.lineWidth = root.ringWidth
            ctx.lineCap = root.square ? "butt" : "round"
            ctx.lineJoin = "miter"

            if (root.square) {
                const inset = root.ringWidth / 2
                const left = inset
                const top = inset
                const right = width - inset
                const bottom = height - inset
                const perimeter = 2 * ((right - left) + (bottom - top))

                ctx.strokeStyle = String(track)
                ctx.beginPath()
                ctx.rect(left, top, right - left, bottom - top)
                ctx.stroke()

                if (root.fraction > 0) {
                    const segments = [
                        [left, top, right, top],
                        [right, top, right, bottom],
                        [right, bottom, left, bottom],
                        [left, bottom, left, top]
                    ]

                    ctx.strokeStyle = String(accent)
                    ctx.beginPath()
                    ctx.moveTo(left, top)

                    let remaining = perimeter * Math.min(1, root.fraction)
                    for (const [x1, y1, x2, y2] of segments) {
                        if (remaining <= 0)
                            break

                        const dx = x2 - x1
                        const dy = y2 - y1
                        const length = Math.abs(dx) + Math.abs(dy)
                        const used = Math.min(remaining, length)

                        ctx.lineTo(x1 + dx * used / length, y1 + dy * used / length)
                        remaining -= used
                    }

                    if (root.fraction >= 1)
                        ctx.closePath()
                    ctx.stroke()
                }
            } else {
                const c = width / 2
                const r = c - root.ringWidth / 2

                ctx.strokeStyle = String(track)
                ctx.beginPath()
                ctx.arc(c, c, r, 0, 2 * Math.PI)
                ctx.stroke()
                if (root.fraction > 0) {
                    ctx.strokeStyle = String(accent)
                    ctx.beginPath()
                    ctx.arc(c, c, r, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * root.fraction)
                    ctx.stroke()
                }
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: FocusNotchState.toggleHome()
    }
}
