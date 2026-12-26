import QtQuick
import "../../services"

// macOS Control Center-inspired tactile pill slider:
//   - Recessed rounded pill track with crisp hairline / keyboard-focus border
//   - Solid high-contrast pill fill (`Theme.fg`, contrasting `Theme.onColor` icon & tick)
//   - Optional left icon tucked inside the pill cap (supports click-to-mute & right-click)
//   - Subtle vertical handle tick near the right edge of the fill, fading smoothly before
//     meeting either the left icon or an optional right-aligned tabular readout
Item {
    id: root

    // Normalized slider value in [0, 1].
    property real value: 0
    // Optional Nerd Font glyph inside the left cap (e.g. brightness sun or volume speaker).
    property string glyph: ""
    // Optional compact right-aligned readout inside the track (e.g. "72%" or "MU").
    property string readout: ""
    // Muted / disabled visual state: collapses bright fill and dims icon/readout.
    property bool dim: false
    // Keyboard focus highlight ring.
    property bool focused: false
    // Enables left-click (`glyphClicked`) & right-click (`glyphRightClicked`) on the left icon cap.
    property bool iconActive: false
    // High-contrast pill fill color (white/near-white in dark mode, dark charcoal in light mode).
    property color fillColor: Theme.fg
    // Smooth fill easing for external/keyboard updates (automatically disabled while dragging).
    property bool animateFill: true
    // Normalized step increment per mouse wheel detent.
    property real wheelStep: 0.05
    property string accessibleLabel: ""

    signal moved(real v)
    signal released(real v)
    signal glyphClicked()
    signal glyphRightClicked()

    readonly property bool hasIcon: glyph !== ""
    readonly property bool hasReadout: readout !== ""
    readonly property real clamped: Math.max(0, Math.min(1, value))
    readonly property color onFill: Theme.onColor(fillColor)
    readonly property real capSize: Math.min(height, width)
    readonly property bool dragging: sliderMouse.dragging

    implicitWidth: 240
    implicitHeight: 28

    Accessible.role: Accessible.Slider
    Accessible.name: accessibleLabel

    // Target fill width:
    // - With an icon, spans [capSize .. width] so the bright pill cleanly encloses the left
    //   icon cap from 0% to 100% (matching macOS Control Center), and collapses to 0 when muted.
    // - Without an icon (e.g. Settings numeric sliders), sits cleanly empty at 0% and maintains
    //   a smooth pill width above 0%.
    readonly property real targetFillW: {
        if (dim || width <= 0)
            return 0
        if (hasIcon)
            return Math.round(capSize + Math.max(0, width - capSize) * clamped)
        if (clamped <= 0.0005)
            return 0
        return Math.round(Math.max(Math.min(height, width), width * clamped))
    }

    // Maps a track-local pointer X coordinate to a normalized [0, 1] fraction.
    function fracAt(mx) {
        if (width <= 0)
            return 0
        if (hasIcon && width > capSize)
            return Math.max(0, Math.min(1, (mx - capSize / 2) / (width - capSize)))
        return Math.max(0, Math.min(1, mx / width))
    }

    // Recessed pill track background.
    Rectangle {
        id: trackBg
        anchors.fill: parent
        radius: Theme.full(height)
        color: Theme.softSkin
            ? Theme.surfaceRecessed
            : Qt.alpha(Theme.fg, Theme.light ? 0.10 : 0.13)
    }

    // Solid high-contrast pill fill with signature vertical handle tick.
    Rectangle {
        id: fillRect
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: root.targetFillW
        visible: width > 0
        radius: Theme.full(Math.min(height, width))
        color: root.fillColor

        Behavior on width {
            enabled: root.animateFill && !root.dragging
            NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
        }
        Behavior on color { ColorAnimation { duration: 120 } }

        // Tactile vertical handle tick near the right tip of the fill (fades smoothly before
        // colliding with either the left icon cap or an optional right-side readout).
        Rectangle {
            id: handleTick
            readonly property real leftClear: root.hasIcon
                ? Math.max(0, Math.min(1, (fillRect.width - (root.capSize + 8)) / 10))
                : Math.max(0, Math.min(1, (fillRect.width - (root.height - 2)) / 8))
            readonly property real rightClear: root.hasReadout
                ? Math.max(0, Math.min(1, (root.width - fillRect.width - (readoutLabel.implicitWidth + 18)) / 12))
                : 1

            width: Math.max(2, Math.round(root.height * 0.105))
            height: Math.round(root.height * 0.44)
            radius: Theme.full(width)
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: parent.right
            anchors.rightMargin: Math.max(6, Math.round(root.height * 0.30))
            color: Qt.alpha(root.onFill, 0.56)
            opacity: root.dim ? 0 : Math.min(leftClear, rightClear)
            visible: opacity > 0.01

            Behavior on opacity { NumberAnimation { duration: 80 } }
        }
    }

    // Left icon tucked cleanly inside the pill cap; automatically flips contrast over the fill.
    Text {
        id: iconLabel
        visible: root.hasIcon
        x: Math.round((root.capSize - width) / 2)
        anchors.verticalCenter: parent.verticalCenter
        text: root.glyph
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fs(Math.max(12, Math.round(root.height * 0.52)))
        color: (!root.dim && fillRect.width >= root.capSize * 0.65)
            ? root.onFill
            : (root.dim ? Theme.fgFaint : Theme.fgMuted)

        Behavior on color { ColorAnimation { duration: 90 } }
    }

    // Optional compact right-aligned tabular readout inside the track; flips contrast when covered.
    Text {
        id: readoutLabel
        visible: root.hasReadout
        anchors.right: parent.right
        anchors.rightMargin: Math.max(8, Math.round(root.height * 0.36))
        anchors.verticalCenter: parent.verticalCenter
        text: root.readout
        font.family: Theme.fontFamilyNum
        font.pixelSize: Theme.fs(Math.max(10, Math.round(root.height * 0.39)))
        font.weight: Font.Medium
        font.features: ({ "tnum": 1 })
        color: (!root.dim && fillRect.width >= root.width - implicitWidth * 0.5 - anchors.rightMargin)
            ? Qt.alpha(root.onFill, 0.78)
            : (root.dim ? Theme.fgFaint : Theme.fgMuted)

        Behavior on color { ColorAnimation { duration: 90 } }
    }

    // Crisp outer rim / keyboard focus ring painted above both track and fill.
    Rectangle {
        z: 2
        anchors.fill: parent
        radius: trackBg.radius
        color: "transparent"
        border.width: root.focused ? Theme.bw(1.5)
            : Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
        border.color: root.focused ? Theme.accent
            : Theme.outlined ? Theme.outlineColor : Theme.surfaceBorder
        Behavior on border.color { ColorAnimation { duration: 110 } }
    }

    // Pointer scrubbing, wheel stepping, and click-vs-drag icon cap disambiguation.
    MouseArea {
        id: sliderMouse
        z: 3
        anchors.fill: parent
        anchors.topMargin: -4
        anchors.bottomMargin: -4
        acceptedButtons: root.iconActive ? (Qt.LeftButton | Qt.RightButton) : Qt.LeftButton
        cursorShape: Qt.PointingHandCursor

        property bool dragging: false
        property bool iconTapCandidate: false
        property real pressX: 0
        property real lastFrac: 0

        onPressed: mouse => {
            if (mouse.button === Qt.RightButton) {
                if (root.iconActive && mouse.x <= root.capSize + 4)
                    root.glyphRightClicked()
                return
            }
            pressX = mouse.x
            if (root.iconActive && mouse.x <= root.capSize + 2) {
                iconTapCandidate = true
                dragging = false
                return
            }
            iconTapCandidate = false
            dragging = true
            lastFrac = root.fracAt(mouse.x)
            Sounds.play("slide")
            root.moved(lastFrac)
        }

        onPositionChanged: mouse => {
            if ((mouse.buttons & Qt.LeftButton) === 0)
                return
            if (iconTapCandidate) {
                if (Math.abs(mouse.x - pressX) <= 4)
                    return
                iconTapCandidate = false
                dragging = true
                Sounds.play("slide")
            }
            if (dragging) {
                lastFrac = root.fracAt(mouse.x)
                root.moved(lastFrac)
            }
        }

        onReleased: mouse => {
            if (mouse.button === Qt.RightButton)
                return
            if (iconTapCandidate) {
                iconTapCandidate = false
                Sounds.play("toggle")
                root.glyphClicked()
                return
            }
            if (dragging) {
                dragging = false
                root.released(lastFrac)
            }
        }

        onCanceled: {
            iconTapCandidate = false
            if (dragging) {
                dragging = false
                root.released(lastFrac)
            }
        }

        onWheel: wheel => {
            const delta = wheel.angleDelta.y > 0 ? root.wheelStep : -root.wheelStep
            const next = Math.max(0, Math.min(1, root.clamped + delta))
            Sounds.play("slide")
            root.moved(next)
            root.released(next)
        }
    }
}
