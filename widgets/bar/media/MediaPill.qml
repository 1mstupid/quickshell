import QtQuick
import QtQuick.Effects
import "../../../services"

// Compact bar now-playing pill: rounded album art thumbnail and 2-line title & artist
// over a GPU-blurred cover-tinted backdrop.
// Left click opens FocusNotch Home; right click stops the player.
Item {
    id: root

    property int pillHeight: Math.max(24, Theme.effectiveBarHeight - 4)
    property bool compact: false

    MediaState { id: media; active: false }

    readonly property string coverUrl: media.player?.trackArtUrl ?? ""
    readonly property bool artReady: coverImg.status === Image.Ready && coverUrl !== ""
    readonly property color fgMain: artReady ? "#ffffff" : Theme.fg
    readonly property color fgSub: artReady ? Qt.alpha("#ffffff", 0.72) : Theme.fgMuted

    implicitWidth: Math.round((compact ? 148 : 176) * Theme.barScale / 0.95)
    implicitHeight: pillHeight
    width: implicitWidth
    height: implicitHeight

    opacity: media.present ? 1 : 0
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutQuad } }

    readonly property real pillRadius: Theme.r(Math.min(UserSettings.cornerRadius, height / 2))

    // Rounded mask for the blurred cover-art backdrop.
    Item {
        id: pillMask
        anchors.fill: parent
        visible: false
        layer.enabled: true
        Rectangle {
            anchors.fill: parent
            radius: root.pillRadius
            color: "white"
        }
    }

    // Album-art-tinted pill backdrop (falls back cleanly to Theme.notchBg when no cover art).
    Item {
        anchors.fill: parent
        layer.enabled: true
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: pillMask
        }

        Rectangle {
            anchors.fill: parent
            color: Qt.alpha(Theme.notchBg, Theme.barAlpha)
        }

        Image {
            id: bgBlurArt
            anchors.fill: parent
            visible: root.artReady
            source: root.coverUrl
            sourceSize: Qt.size(64, 64)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            layer.enabled: root.artReady
            layer.effect: MultiEffect {
                blurEnabled: true
                blur: 1.0
                blurMax: 48
                saturation: 0.35
            }
        }

        // Balanced dark scrim so white track text & buttons stay crisp over any album cover.
        Rectangle {
            anchors.fill: parent
            visible: root.artReady
            color: Qt.alpha("#14100c", 0.48)
        }
    }

    // Subtle hairline / skin border.
    Rectangle {
        anchors.fill: parent
        radius: root.pillRadius
        color: "transparent"
        border.width: Theme.outlined ? Theme.outlineWidth : 1
        border.color: Theme.outlined
            ? Theme.outlineColor
            : (root.artReady ? Qt.alpha("#ffffff", 0.18) : Theme.surfaceBorder)
    }

    // Click on cover/title opens FocusNotch Home; right click stops playback.
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: m => {
            if (m.button === Qt.RightButton)
                media.kill()
            else
                FocusNotchState.toggleHome()
        }
        Accessible.role: Accessible.Button
        Accessible.name: "Now playing"
    }

    // Left: rounded square cover thumbnail.
    Item {
        id: thumb
        readonly property int sz: Math.max(18, root.height - 6)
        anchors.left: parent.left
        anchors.leftMargin: 3
        anchors.verticalCenter: parent.verticalCenter
        width: sz
        height: sz

        Rectangle {
            anchors.fill: parent
            radius: Theme.r(Math.min(6, width / 2))
            color: Qt.alpha(Theme.fg, 0.12)

            Text {
                anchors.centerIn: parent
                visible: !root.artReady
                text: "󰎆"
                color: Qt.alpha(Theme.fg, 0.55)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconSm
            }
        }

        Item {
            id: thumbMask
            anchors.fill: parent
            visible: false
            layer.enabled: true
            Rectangle {
                anchors.fill: parent
                radius: Theme.r(Math.min(6, width / 2))
                color: "white"
            }
        }

        Image {
            id: coverImg
            anchors.fill: parent
            source: root.coverUrl
            sourceSize: Qt.size(width * 2, height * 2)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            visible: root.artReady
            layer.enabled: root.artReady
            layer.effect: MultiEffect {
                maskEnabled: true
                maskSource: thumbMask
            }
        }
    }

    // 2-line title & artist.
    Column {
        anchors.left: thumb.right
        anchors.leftMargin: 7
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        spacing: -1

        Text {
            width: parent.width
            text: media.player?.trackTitle || "Playing"
            color: root.fgMain
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(Math.round(10.5 * Theme.barScale / 0.95))
            font.weight: Font.DemiBold
            elide: Text.ElideRight
        }

        Text {
            visible: text !== ""
            width: parent.width
            text: media.artistText
            color: root.fgSub
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(Math.round(9 * Theme.barScale / 0.95))
            elide: Text.ElideRight
        }
    }
}
