import QtQuick
import QtQuick.Effects
import "../../services"
import "../common"

// Dual-mode music item: big square cover-art card (Grid mode, inspired by record-crate
// browsing) or compact horizontal row (List & Queue modes). Lazily requests MPD cover
// art via MusicService and generates a subtle deterministic tint fallback when art is absent.
Item {
    id: tile

    required property string kind         // "track" | "folder" | "playlist" | "artist"
    required property string title
    required property string subtitle
    required property string duration
    required property string artUri       // track URI used for cover-art lookup
    required property string badgeText    // optional corner badge (e.g. "12" tracks)
    required property bool listMode
    required property bool focused
    required property bool selected
    required property bool playing

    signal clicked()
    signal toggleSelect()
    signal queueNextRequested()

    readonly property bool isTrack: kind === "track"
    readonly property string artSrc: artUri !== "" ? MusicService.artFor(artUri) : ""
    readonly property bool hovered: mainMa.containsMouse

    // Deterministic subtle tint for untagged tracks / folders without cover art
    readonly property color fallbackTint: {
        const s = title + "|" + subtitle
        let h = 0
        for (let i = 0; i < s.length; i++)
            h = (h * 31 + s.charCodeAt(i)) % 360
        return Qt.hsla(h / 360, Theme.light ? 0.30 : 0.36, Theme.light ? 0.86 : 0.20, 1.0)
    }

    readonly property string fallbackGlyph: kind === "folder" ? "󰉋"
        : kind === "playlist" ? "󰲸"
        : kind === "artist" ? "󰠃"
        : "󰝚"

    function ensureArt() {
        if (artUri !== "" && MusicService.artMap[artUri] === undefined)
            MusicService.requestArt([artUri])
    }
    onArtUriChanged: ensureArt()
    Component.onCompleted: ensureArt()

    Accessible.role: Accessible.Button
    Accessible.name: title + (subtitle !== "" ? (", " + subtitle) : "") + (selected ? ", selected" : "")

    // ── 1. GRID COVER CARD MODE ────────────────────────────────────────────
    Item {
        visible: !tile.listMode
        anchors.fill: parent
        anchors.margins: 4

        readonly property real artSize: Math.max(64, Math.min(width, height - 38))

        // Rounded square album cover
        Rectangle {
            id: coverBox
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.artSize
            height: parent.artSize
            radius: Theme.r(12)
            color: tile.fallbackTint
            scale: tile.focused ? 1.02 : 1.0
            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

            Item {
                id: coverMask
                anchors.fill: parent
                visible: false
                layer.enabled: true
                Rectangle { anchors.fill: parent; radius: coverBox.radius; color: "white" }
            }

            Image {
                id: coverImg
                anchors.fill: parent
                source: tile.artSrc
                sourceSize.width: 320
                sourceSize.height: 320
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                visible: status === Image.Ready
                layer.enabled: true
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: coverMask
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1.0
                }
            }

            // Fallback glyph when no cover art exists
            Text {
                anchors.centerIn: parent
                visible: coverImg.status !== Image.Ready
                text: tile.fallbackGlyph
                color: Qt.alpha(Theme.fg, Theme.light ? 0.50 : 0.45)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(30)
            }

            // Selection wash
            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                visible: tile.selected
                color: Qt.alpha(Theme.accent, 0.24)
            }

            // Container badge (folder / playlist / artist track count)
            Rectangle {
                visible: tile.badgeText !== ""
                x: 6
                y: 6
                height: 19
                width: badgeRow.implicitWidth + 10
                radius: Theme.full(height)
                color: Qt.rgba(0.05, 0.05, 0.07, 0.76)
                border.width: 1
                border.color: Qt.alpha("#ffffff", 0.16)

                Row {
                    id: badgeRow
                    anchors.centerIn: parent
                    spacing: 4
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: tile.fallbackGlyph
                        color: Theme.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: tile.badgeText
                        color: "#f2f4f7"
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(9.5)
                        font.weight: Font.Medium
                        font.features: ({ "tnum": 1 })
                    }
                }
            }

            // Now-playing live equalizer badge (bottom-left)
            Rectangle {
                visible: tile.playing
                x: 6
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 6
                height: 20
                width: 24
                radius: Theme.full(height)
                color: Theme.accent

                EqBars {
                    anchors.centerIn: parent
                    playing: tile.playing
                    tint: Theme.onAccent
                }
            }

            // Multi-select state badge (top-right, tracks only)
            Rectangle {
                z: 5
                visible: tile.isTrack && tile.selected
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                width: 20
                height: 20
                radius: Theme.full(width)
                color: Theme.accent
                border.width: 1
                border.color: Theme.accent

                Text {
                    anchors.centerIn: parent
                    text: "󰄬"
                    color: Theme.onAccent
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                }
            }

            // Focus / Playing / Selected outline ring
            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                color: "transparent"
                border.width: (tile.focused || tile.selected || tile.playing) ? Theme.bw(2) : Theme.bw(1)
                border.color: tile.focused ? Theme.accent
                    : tile.playing ? Qt.alpha(Theme.accent, 0.85)
                    : tile.selected ? Qt.alpha(Theme.accent, 0.75)
                    : Theme.surfaceBorder
            }
        }

        // Title + artist underneath the cover (matching the reference layout)
        Column {
            anchors.top: coverBox.bottom
            anchors.topMargin: 5
            anchors.left: coverBox.left
            anchors.right: coverBox.right
            spacing: 1

            Text {
                width: parent.width
                text: tile.title
                elide: Text.ElideRight
                color: tile.playing ? Theme.accent : Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11.5)
                font.weight: (tile.focused || tile.playing) ? Font.DemiBold : Font.Medium
            }

            Text {
                width: parent.width
                visible: tile.subtitle !== ""
                text: tile.subtitle
                elide: Text.ElideRight
                color: Theme.fgMuted
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10)
            }
        }
    }

    // ── 2. COMPACT LIST / QUEUE ROW MODE ───────────────────────────────────
    Rectangle {
        visible: tile.listMode
        anchors.fill: parent
        anchors.leftMargin: 2
        anchors.rightMargin: 2
        anchors.topMargin: 2
        anchors.bottomMargin: 2
        radius: Theme.r(10)
        color: tile.focused && tile.selected
            ? Qt.alpha(Theme.accent, Theme.light ? 0.26 : 0.30)
            : tile.focused
                ? Qt.alpha(Theme.accent, Theme.light ? 0.20 : 0.24)
                : tile.selected
                    ? Qt.alpha(Theme.accent, Theme.light ? 0.14 : 0.18)
                    : tile.hovered ? Qt.alpha(Theme.fg, 0.07) : "transparent"
        border.width: tile.focused ? Theme.bw(1.5) : (tile.selected ? Theme.bw(1) : 0)
        border.color: tile.focused ? Theme.accent : Qt.alpha(Theme.accent, 0.55)
        Behavior on color { ColorAnimation { duration: 100 } }

        // Crisp left accent bar while keyboard-focused
        Rectangle {
            visible: tile.focused
            anchors.left: parent.left
            anchors.leftMargin: 3
            anchors.verticalCenter: parent.verticalCenter
            width: 3
            height: parent.height - 14
            radius: Theme.full(width)
            color: Theme.accent
        }

        // Left square thumbnail
        Rectangle {
            id: rowArt
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 34
            height: 34
            radius: Theme.r(7)
            color: tile.fallbackTint

            Item {
                id: rowArtMask
                anchors.fill: parent
                visible: false
                layer.enabled: true
                Rectangle { anchors.fill: parent; radius: rowArt.radius; color: "white" }
            }

            Image {
                id: rowCoverImg
                anchors.fill: parent
                source: tile.artSrc
                sourceSize.width: 72
                sourceSize.height: 72
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                visible: status === Image.Ready
                layer.enabled: true
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: rowArtMask
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1.0
                }
            }

            Text {
                anchors.centerIn: parent
                visible: rowCoverImg.status !== Image.Ready
                text: tile.fallbackGlyph
                color: Qt.alpha(Theme.fg, 0.55)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(15)
            }
        }

        Column {
            anchors.left: rowArt.right
            anchors.leftMargin: 10
            anchors.right: rowRight.left
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1

            Text {
                width: parent.width
                text: tile.title
                elide: Text.ElideRight
                color: tile.playing ? Theme.accent : Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
                font.weight: (tile.focused || tile.playing) ? Font.DemiBold : Font.Normal
            }

            Text {
                width: parent.width
                visible: tile.subtitle !== ""
                text: tile.subtitle
                elide: Text.ElideRight
                color: tile.focused ? Qt.alpha(Theme.fg, 0.78) : Theme.fgMuted
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10)
            }
        }

        Row {
            id: rowRight
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 7

            EqBars {
                visible: tile.playing
                anchors.verticalCenter: parent.verticalCenter
                playing: tile.playing
            }

            Text {
                visible: tile.selected
                anchors.verticalCenter: parent.verticalCenter
                text: "󰄬"
                color: Theme.accent
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(12)
            }

            Text {
                visible: tile.duration !== "" || tile.badgeText !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: tile.duration !== "" ? tile.duration : tile.badgeText
                color: tile.focused ? Theme.fgMuted : Theme.fgFaint
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(10)
                font.features: ({ "tnum": 1 })
            }
        }
    }

    // Unified click & right-click handler (sits beneath the small grid check MouseArea)
    MouseArea {
        id: mainMa
        z: -1
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton)
                tile.queueNextRequested()
            else
                tile.clicked()
        }
    }
}
