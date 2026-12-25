import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "../../services"

// The time and date on the wallpaper, as bare type with no card: two lines need no
// container. The layout edit mode has two other shapes: minimal, the time alone, and
// square, a card the size of the other square widgets with the hours over the minutes,
// to sit flush among them. It starts top-left, beside the todo widget. Nothing on it
// is clickable. Hidden while the overview is open.
PanelWindow {
    id: root

    screen: PillState.primaryScreen
    anchors {
        left: WidgetLayout.hasLeft("clock")
        right: WidgetLayout.hasRight("clock")
        top: WidgetLayout.hasTop("clock")
        bottom: WidgetLayout.hasBottom("clock")
    }
    margins {
        left: WidgetLayout.insetX("clock")
        right: WidgetLayout.insetX("clock")
        top: WidgetLayout.insetY("clock")
        bottom: WidgetLayout.insetY("clock")
    }
    // room around the text for its shadow, and the same inset as the text in the cards
    readonly property int pad: 16
    implicitWidth: square ? sizeFor("square")[0] : Math.ceil(col.implicitWidth) + 2 * pad
    implicitHeight: square ? sizeFor("square")[1] : Math.ceil(col.implicitHeight) + 2 * pad

    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-clock"
    // an empty region: clicks go through to the wallpaper
    mask: Region {}

    Component.onCompleted: WidgetLayout.register("clock", root)

    visible: WidgetLayout.shown("clock") && !Overview.open

    // the lines sit against the side the widget is anchored to, so they do not shift
    // as the digits change width: 0 left, 1 right, 0.5 centred
    readonly property real align: WidgetLayout.hasLeft("clock") ? 0
        : WidgetLayout.hasRight("clock") ? 1 : 0.5

    // set in the layout edit mode; the type is sized by it, so it stays sharp
    readonly property real zoom: WidgetLayout.scaleOf("clock")
    readonly property bool minimal: WidgetLayout.shapeOf("clock") === "minimal"
    readonly property bool square: WidgetLayout.shapeOf("clock") === "square"
    readonly property string clockFontFamily: Theme.skin.font !== "" ? Theme.fontFamilyDisplay : Theme.fontFamilyRounded

    // a length of the square card's design at scale 1, in pixels at this size
    function px(v) { return Math.round(v * zoom) }

    // the window's size in a shape, for the edit mode to check that it fits
    function sizeFor(shape) {
        // the shapes have their own scale ranges, so another one may come out at another size
        const to = WidgetLayout.scaleOf("clock", shape)
        if (shape === "square")
            return WidgetLayout.shapes.square.map(v => Math.round(v * to))
        const full = shape !== "minimal"
        const w = full ? Math.max(time.implicitWidth, date.implicitWidth) : time.implicitWidth
        const h = time.implicitHeight + (full ? date.implicitHeight : 0)
        const k = to / zoom
        return [Math.ceil(w * k) + 2 * pad, Math.ceil(h * k) + 2 * pad]
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    Column {
        id: col
        visible: !root.square
        x: root.pad
        y: root.pad

        // a halo in the background colour keeps the text readable on any wallpaper
        layer.enabled: true
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: Theme.bg
            shadowBlur: 1.0
            blurMax: 16
        }

        Text {
            id: time
            x: (col.width - width) * root.align
            text: Qt.formatDateTime(clock.date, UserSettings.clockFormat)
            color: Theme.fg
            // SF Rounded bold (or skin display font when overridden, e.g. 16-bit)
            font.family: root.clockFontFamily
            font.pixelSize: Math.round(64 * root.zoom)
            font.bold: true
            font.features: ({ "tnum": 1 })
        }

        Text {
            id: date
            visible: !root.minimal
            x: (col.width - width) * root.align
            text: Qt.formatDate(clock.date, "dddd, MMMM d")
            color: Qt.alpha(Theme.fg, 0.8)
            font.family: Theme.fontFamilySans
            font.pixelSize: Math.round(15 * root.zoom)
        }
    }

    // the square shape. Each line is placed by its baseline, so the digits sit evenly
    // in the card whatever line height the font has.
    Rectangle {
        visible: root.square
        anchors.fill: parent
        radius: Theme.cardRadius
        // Match WidgetCard surface and border styling across skins and translucency modes.
        color: Qt.alpha(Theme.surfaceBg, Theme.surfaceAlpha)
        border.width: Theme.outlined ? Theme.outlineWidth : (Theme.softSkin || Theme.glass ? Theme.bw(1) : 0)
        border.color: Theme.outlined ? Theme.outlineColor
            : Theme.glass ? Qt.alpha("#ffffff", Theme.light ? 0.55 : 0.22)
            : Theme.surfaceBorder

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: root.px(100) - baselineOffset
            // padded to two digits only on the 24-hour clock, as clockFormat has it
            text: UserSettings.clock24 ? Qt.formatDateTime(clock.date, "HH")
                : String(clock.date.getHours() % 12 || 12)
            color: Theme.fg
            font.family: root.clockFontFamily
            font.pixelSize: root.px(100)
            font.bold: true
            font.features: ({ "tnum": 1 })
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: root.px(182) - baselineOffset
            text: Qt.formatDateTime(clock.date, "mm")
            color: Theme.fg
            font.family: root.clockFontFamily
            font.pixelSize: root.px(100)
            font.bold: true
            font.features: ({ "tnum": 1 })
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: root.px(212) - baselineOffset
            // the short date, which fits the card in every month
            text: (UserSettings.clock24 ? "" : Qt.formatDateTime(clock.date, "AP") + " · ")
                + Qt.formatDate(clock.date, "ddd, MMM d")
            color: Qt.alpha(Theme.fg, 0.8)
            font.family: Theme.fontFamilySans
            font.pixelSize: root.px(15)
        }
    }
}
