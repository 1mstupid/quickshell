import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"

// The pomodoro on the wallpaper, bottom-left, beside the usage widget. Shows the
// session time and phase beside a button to start, pause or resume, with one to
// stop while a session is on, and the four cycle dots in the header. Scrolling
// changes the length while idle. Hidden while the overview is open. Only the card
// takes pointer events.
PanelWindow {
    id: root

    screen: PillState.primaryScreen
    anchors {
        left: WidgetLayout.hasLeft("focus")
        right: WidgetLayout.hasRight("focus")
        top: WidgetLayout.hasTop("focus")
        bottom: WidgetLayout.hasBottom("focus")
    }
    margins {
        left: WidgetLayout.insetX("focus")
        right: WidgetLayout.insetX("focus")
        top: WidgetLayout.insetY("focus")
        bottom: WidgetLayout.insetY("focus")
    }
    implicitWidth: 240
    implicitHeight: card.height

    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-focus"
    mask: Region { item: card }

    Component.onCompleted: WidgetLayout.register("focus", root)

    // passing AppUsage.revision makes this re-evaluate when the numbers change
    readonly property int pomos: AppUsage.pomodoros(AppUsage.dayKey(), AppUsage.revision)
    // four dots per cycle; the set shows full through the long break
    readonly property int setFilled: Pomodoro.phase === "long" ? 4 : pomos % 4
    readonly property string phaseLabel: Pomodoro.phase === "work" ? "focus"
        : Pomodoro.phase === "short" ? "short break" : "long break"

    function fmt(secs) {
        const m = Math.floor(secs / 60)
        const s = secs % 60
        return String(m).padStart(2, "0") + ":" + String(s).padStart(2, "0")
    }

    readonly property string readout: Pomodoro.done ? "00:00"
        : fmt(Pomodoro.active ? Pomodoro.remaining : Pomodoro.minutes * 60)

    visible: WidgetLayout.shown("focus") && !Overview.open

    // five minutes longer or shorter, from 5 to 90; Pomodoro ignores it mid-session
    function step(delta) {
        if (delta > 0 ? Pomodoro.minutes < 90 : Pomodoro.minutes > 5)
            Pomodoro.adjust(delta)
    }

    // a round button with an icon
    component RoundButton: Rectangle {
        id: button

        property alias glyph: icon.text
        property alias glyphColor: icon.color
        property color hoverColor
        property color restColor
        signal clicked

        anchors.verticalCenter: parent.verticalCenter
        height: width
        radius: Theme.full(width)
        color: mouse.containsMouse ? hoverColor : restColor
        Behavior on color { ColorAnimation { duration: 120 } }

        Text {
            id: icon
            anchors.centerIn: parent
            font.family: Theme.fontFamily
            font.pixelSize: Math.round(button.width * 0.4)
        }
        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: button.clicked()
        }
    }

    // around the card, so the wheel works anywhere on it, the header included
    Item {
        anchors.fill: parent

        // up for longer; the sum keeps a touchpad from running through the lengths
        WheelHandler {
            property real sum: 0
            onWheel: event => {
                sum += event.angleDelta.y
                if (Math.abs(sum) < 120)
                    return
                root.step(sum > 0 ? 5 : -5)
                sum = 0
            }
        }

        WidgetCard {
            id: card
            width: root.width
            glyph: WidgetLayout.glyphs.focus
            title: "POMODORO"

            // the cycle: four dots, filled as work sessions finish
            aside: Repeater {
                model: 4

                Rectangle {
                    required property int index
                    width: 6
                    height: 6
                    radius: Theme.r(3)
                    color: index < root.setFilled ? Theme.accent : Qt.alpha(Theme.fg, 0.15)
                    Behavior on color { ColorAnimation { duration: 150 } }
                }
            }

            Item {
                width: card.contentWidth
                height: clock.implicitHeight

                Column {
                    id: clock
                    anchors.left: parent.left

                    Text {
                        text: root.readout
                        color: Pomodoro.done ? Theme.red : Theme.fg
                        font.family: Theme.fontFamilyDisplay
                        font.pixelSize: Theme.fs(32)
                        font.bold: true
                        font.features: ({ "tnum": 1 })
                    }
                    Text {
                        text: root.phaseLabel
                        color: Qt.alpha(Theme.fg, 0.6)
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                    }
                }

                // start, pause or resume
                RoundButton {
                    id: mainButton
                    anchors.right: parent.right
                    width: 44
                    glyph: Pomodoro.running ? "󰏤" : "󰐊"
                    glyphColor: Theme.bg
                    restColor: Theme.accent
                    hoverColor: Qt.lighter(Theme.accent, 1.1)
                    onClicked: Pomodoro.toggle()
                }

                // stop, while a session is on
                RoundButton {
                    visible: Pomodoro.active || Pomodoro.done
                    anchors.right: mainButton.left
                    anchors.rightMargin: 8
                    width: 32
                    glyph: "󰓛"
                    glyphColor: Theme.fg
                    restColor: Qt.alpha(Theme.fg, 0.1)
                    hoverColor: Qt.alpha(Theme.alert, 0.25)
                    onClicked: Pomodoro.stop()
                }
            }
        }
    }
}
