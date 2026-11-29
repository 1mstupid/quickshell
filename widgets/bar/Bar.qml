import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "./media"
import "../notch"
import "../../services/menu"
import "../wallpaper"
import "../colorscheme"
import "../app_launcher"
import "../clipboard"
import "../focus_notch"
import "../drawer"

PanelWindow {
    id: root

    property var modelData
    screen: modelData

    // toggled by: qs ipc call bar toggle
    property bool shown: true
    IpcHandler {
        target: "bar"
        function toggle(): void { root.shown = !root.shown }
    }

    anchors { top: true; left: true; right: true }

    WlrLayershell.layer: WlrLayer.Top
    // its own name, so a compositor blur rule can target the bar and the strip in it alone
    WlrLayershell.namespace: "qs-bar"
    WlrLayershell.keyboardFocus: openBand !== null ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // notch: the bar sits flush with the top edge; pill: it floats a little below it; bar: the
    // notch sits in a filled strip across the top. Every panel grows from the centre one,
    // through PillState.pillTop, but for the clock's own (the control drawer and the power
    // menu). In notch and bar the workspaces are in the top-left corner and the tray, Wi-Fi,
    // battery and the clock in the top-right. The pill keeps them all in the middle: media and
    // the clock at the centre, workspaces to the left and the other modules to the right, as one
    // pill or as three islands close together.
    readonly property real topGap: UserSettings.pill ? 8 : 0

    // the pointer area of the pill also takes a margin below and around it (hoverZone)
    readonly property int hoverPad: 10
    // the origin bar spans the screen, so the wallpaper picker can drop from the pill inside it;
    // its input is masked to the pill, or to the picker's band, so the rest passes through
    implicitHeight: root.isOrigin ? (modelData ? modelData.height : 0) : topGap + pill.height + hoverPad

    // hidden bar gives its space back to windows
    readonly property bool showBar: shown && !Overview.open
    exclusiveZone: showBar ? topGap + Theme.effectiveBarHeight : 0

    color: "transparent"
    visible: Theme.barStateReady && shown

    // while the picker is open the pill is non-interactive, so clicks pass through
    // the band of whichever picker is open on the origin screen, or null
    readonly property Item openBand: drawerLoader.item?.visible && PillState.owner === "drawer"
            ? drawerLoader.item.maskItem
        : pickerLoader.item?.visible ? pickerLoader.item.maskItem
        : colorLoader.item?.visible ? colorLoader.item.maskItem
        : launcherLoader.item?.visible ? launcherLoader.item.maskItem
        : clipboardLoader.item?.visible ? clipboardLoader.item.maskItem
        : focusLoader.item?.visible ? focusLoader.item.maskItem : null
    mask: Region {
        item: root.openBand ? root.openBand : (PillState.active && !root.isOrigin ? null : hoverZone)
        // the workspaces in the corner; nothing in the pill style, which holds them itself
        Region { item: cornerWorkspaces }
        // the top-right corner, which opens the control drawer
        Region { item: root.isOrigin && UserSettings.cornerModules ? cornerButton : null }
        // the tray at that corner's left end, on every screen; by numbers, as an item's region
        // does not follow its parent moving
        Region {
            x: root.width - pill.pad - cornerEnd.width
            width: UserSettings.cornerModules && cornerTray.shown ? cornerTray.width : 0
            height: Overview.open ? 0 : Theme.effectiveBarHeight
        }
        // the side islands, which are outside the centre one; none while a panel covers them
        Region {
            x: pill.x - pill.innerGap - pill.leftIsland
            y: pill.y
            width: pill.panelOwns ? 0 : pill.leftIsland
            height: pill.height
        }
        Region {
            x: pill.x + pill.width + pill.innerGap
            y: pill.y
            width: pill.panelOwns ? 0 : pill.rightIsland
            height: pill.height
        }
    }

    // the focus notch's pointer area: the pill with a margin, so a near miss still opens it
    Item {
        id: hoverZone
        anchors.fill: pill
        anchors.margins: -root.hoverPad
        // not over the side islands
        anchors.leftMargin: pill.islands ? -pill.innerGap : -root.hoverPad
        anchors.rightMargin: pill.islands ? -pill.innerGap : -root.hoverPad
        HoverHandler {
            id: pillHover
            enabled: root.isOrigin
        }
        // a joined pill holds the tray too, and the strip would open over its icons: with the
        // tray there, the pointer on the pill's right-hand modules does not count
        readonly property bool overTray: !UserSettings.cornerModules && !pill.islands && pillTray.shown
            && pillHover.point.position.x - root.hoverPad >= rightRow.x - pill.innerGap
    }

    // the picker card grows out of the origin bar's pill, so publish its geometry
    readonly property bool isOrigin: root.modelData?.name === PillState.originName

    Binding { target: PillState; property: "pillTop"; value: root.topGap; when: root.isOrigin }
    Binding { target: PillState; property: "pillWidth"; value: pill.width; when: root.isOrigin }
    Binding { target: PillState; property: "pillHeight"; value: pill.height; when: root.isOrigin }
    Binding { target: PillState; property: "clockInset"; value: pill.pad + cornerClock.width / 2; when: root.isOrigin }
    Binding { target: PillState; property: "clockShift"; value: pill.mediaShift / 2; when: root.isOrigin }
    Binding { target: PillState; property: "cornerWidth"; value: cornerEnd.width + 2 * pill.pad; when: root.isOrigin }

    Recorder {
        id: recorder
    }

    // notch and bar: the workspaces in the top-left corner, and Wi-Fi, battery and the clock
    // in the top-right, on the filled strip or each end on a notch of its own. They stay put
    // while the volume readout is up or a centre panel is open.
    Item {
        visible: UserSettings.cornerModules
        width: parent.width
        height: Theme.effectiveBarHeight
        y: Overview.open ? -height : 0
        Behavior on y { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

        // the filled strip of the bar style, which the centre notch sits in too
        Rectangle {
            visible: UserSettings.filledBar
            anchors.fill: parent
            color: Qt.alpha(Theme.bg, UserSettings.liquidGlass ? 0.72 : 1)
        }

        Notch {
            visible: !UserSettings.filledBar && cornerWorkspaces.active
            leftShoulder: false
            bottomLeftSquare: true
            bodyWidth: cornerWorkspaces.width + 2 * pill.pad
            bodyHeight: parent.height
        }
        Loader {
            id: cornerWorkspaces
            active: UserSettings.cornerModules && UserSettings.workspaces
            anchors.left: parent.left
            anchors.leftMargin: pill.pad
            anchors.verticalCenter: parent.verticalCenter
            sourceComponent: Workspaces { outputName: root.modelData.name }
        }
        // the top-right end; it gives way to the drawer and the power menu, which grow from it
        Item {
            anchors.fill: parent
            opacity: root.isOrigin && PillState.cornerOwned && !PillState.returning ? 0 : 1
            Behavior on opacity { enabled: !PillState.returning; NumberAnimation { duration: 120 } }

            Notch {
                visible: !UserSettings.filledBar && cornerEnd.width > 0
                x: parent.width - width
                rightShoulder: false
                bottomRightSquare: true
                bodyWidth: cornerEnd.width + 2 * pill.pad
                bodyHeight: parent.height
            }

            // a click opens or closes the control drawer (origin screen only)
            MouseArea {
                id: cornerButton
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                // all of the corner but the tray, whose icons take their own clicks
                width: cornerEnd.width + 2 * pill.pad
                    - (cornerTray.shown ? cornerTray.width + cornerEnd.spacing : 0)
                enabled: root.isOrigin
                cursorShape: Qt.PointingHandCursor
                onClicked: DrawerState.toggle()
                // keyboard hint tools find a target by its role
                Accessible.role: Accessible.Button
                Accessible.name: "Control panel"
            }

            Row {
                id: cornerEnd
                anchors.right: parent.right
                anchors.rightMargin: pill.pad
                anchors.verticalCenter: parent.verticalCenter
                spacing: pill.innerGap

                Tray {
                    id: cornerTray
                    anchors.verticalCenter: parent.verticalCenter
                }
                Network {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: UserSettings.network
                }
                Battery {
                    anchors.verticalCenter: parent.verticalCenter
                    showPercentage: false
                    visible: hasBattery && UserSettings.battery
                }
                Clock {
                    id: cornerClock
                    anchors.verticalCenter: parent.verticalCenter
                    visible: UserSettings.clockModule
                }
            }
        }
    }

    Rectangle {
        id: pill

        readonly property int pad: Math.round(10 * Theme.barScale)
        readonly property int innerGap: Math.round(6 * Theme.barScale)
        // the narrowest the centre notch gets with the clock gone to the corner: with no module
        // to show it is still what the strip is hovered and the panels grow from
        readonly property int minW: Math.round(120 * Theme.barScale)
        // media is in the centre: at the left end of the notch and bar styles' notch, with what
        // is running at the right, and just left of the clock in the pill style
        readonly property real waveW: centreWave.visible ? centreWave.implicitWidth : 0
        // the room media takes beside the pill style's clock
        readonly property real mediaShift: !UserSettings.cornerModules && waveW > 0 ? waveW + pad : 0
        readonly property real splitW: waveW + activity.width
            + (waveW > 0 && activity.width > 0 ? 2 * innerGap : 0)

        // volume readout replaces the contents while it is shown; panels
        // also hide the contents, but they keep the pill's own background
        // a panel that is shrinking back into the pill no longer holds the content
        readonly property bool panelOwns: PillState.centreOwned && !PillState.returning
        readonly property bool volumeOn: Volume.shown && !panelOwns
        // lock readout, shown while Caps or Num Lock is on and the volume readout is not
        readonly property bool lockOn: Locks.shown && !panelOwns && !Volume.shown
        readonly property bool contentHidden: panelOwns || Volume.shown || Locks.shown

        // Only count width + innerGap if that side actually has visible content
        readonly property int leftW: (workspaces.visible && workspaces.implicitWidth > 0)
            ? workspaces.implicitWidth + innerGap : 0
        readonly property int rightW: (rightRow.visible && rightRow.implicitWidth > 0)
            ? rightRow.implicitWidth + innerGap : 0

        // Symmetrical side width keeps the clock dead-center; collapses to 0 when only the clock is shown
        readonly property int side: Math.max(leftW, rightW)

        // the pill style as islands: this one holds media and the clock, and the other two sit
        // beside it, each as wide as its modules (0 with none to show)
        readonly property bool islands: UserSettings.pill && UserSettings.islands
        readonly property real leftIsland: islands && leftW > 0 ? workspaces.implicitWidth + 2 * pad : 0
        readonly property real rightIsland: islands && rightW > 0 ? rightRow.implicitWidth + 2 * pad : 0

        y: Overview.open ? -(height + root.topGap)
           // the strip's contents stay in it on unlock; the other styles drop and bounce back
           : root.topGap + (PillState.pillDropped && !UserSettings.filledBar ? PillState.lockDrop : 0)
        Behavior on y {
            NumberAnimation {
                // in the filled strip the contents move with it, without the bounce
                duration: Overview.open || UserSettings.filledBar ? 150 : PillState.lockMs
                easing.type: Overview.open || UserSettings.filledBar ? Easing.OutCubic : PillState.openEase
                easing.period: PillState.easePeriod
                easing.amplitude: PillState.pillAmplitude
            }
        }
        anchors.horizontalCenter: parent.horizontalCenter
        width: volumeOn ? volumeRow.implicitWidth + 4 * pad
             : lockOn ? lockRow.implicitWidth + 4 * pad
             : UserSettings.cornerModules ? Math.max(minW, splitW + 2 * pad)
             : islands ? clock.implicitWidth + mediaShift + 2 * pad
             : clock.implicitWidth + mediaShift + 2 * (pad + side)
        height: Theme.effectiveBarHeight

        // the notch is painted by the Canvas below, so the rectangle itself stays clear
        color: "transparent"

        // non-origin bars fade the whole pill; the origin keeps its background
        // so the picker card can take over from the same spot
        opacity: pill.panelOwns ? 0 : 1
        Behavior on opacity {
            enabled: !PillState.returning
            NumberAnimation { duration: 120; easing.type: Easing.OutQuad }
        }
        Behavior on width {
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }

        // the focus notch opens when the pointer is on the pill (origin screen only)
        Binding {
            target: FocusNotchState
            property: "pillHovered"
            value: pillHover.hovered && !hoverZone.overTray
            when: root.isOrigin
        }

        // notch outline; the shoulders reach past the pill onto the screen edge (not in pill mode)
        Notch {
            x: -bodyX
            bodyWidth: pill.width
            bodyHeight: pill.height
        }

        // the side islands, children of the centre one: they move and give way to a panel with it
        Notch {
            visible: pill.leftIsland > 0
            x: -pill.innerGap - width
            bodyWidth: pill.leftIsland
            bodyHeight: pill.height
        }
        Notch {
            visible: pill.rightIsland > 0
            x: pill.width + pill.innerGap
            bodyWidth: pill.rightIsland
            bodyHeight: pill.height
        }

        // a file dragged onto the pill opens the share panel and joins its queue (origin screen only)
        DropArea {
            anchors.fill: parent
            enabled: root.isOrigin
            keys: ["text/uri-list"]
            onEntered: ShareService.open()
            onExited: ShareService.scheduleClose()
            onDropped: drop => {
                ShareService.addUrls(drop.urls)
                drop.accept(Qt.CopyAction)
            }
        }

        // left: workspace dots
        Workspaces {
            id: workspaces
            anchors.verticalCenter: parent.verticalCenter
            x: pill.islands ? pill.pad - pill.innerGap - pill.leftIsland : pill.pad
            outputName: root.modelData.name

            // an island of its own stays up under the volume readout
            opacity: pill.contentHidden && !pill.islands ? 0 : 1
            Behavior on opacity { enabled: !PillState.returning; NumberAnimation { duration: 120 } }
            // in notch and bar they are in the corner instead
            visible: UserSettings.workspaces && !UserSettings.cornerModules
        }

        // pill style, at the right: tray, network, battery, recorder, pomodoro ring
        Row {
            id: rightRow
            anchors.verticalCenter: parent.verticalCenter
            x: pill.islands ? pill.width + pill.innerGap + pill.pad : pill.width - width - pill.pad
            spacing: Math.round(4 * Theme.barScale)
            visible: !UserSettings.cornerModules

            opacity: pill.contentHidden && !pill.islands ? 0 : 1
            Behavior on opacity { enabled: !PillState.returning; NumberAnimation { duration: 120 } }

            Tray {
                id: pillTray
                anchors.verticalCenter: parent.verticalCenter
            }
            Network {
                anchors.verticalCenter: parent.verticalCenter
                visible: UserSettings.network ?? true
            }
            Battery {
                anchors.verticalCenter: parent.verticalCenter
                showPercentage: false // set to true if you want "85%" next to the icon
                visible: hasBattery && (UserSettings.battery ?? true)
            }
            RecordingDot {
                anchors.verticalCenter: parent.verticalCenter
                source: recorder
            }
            PomodoroRing {
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        // the centre: media in every style; in notch and bar also the recorder and pomodoro
        Item {
            anchors.fill: parent

            opacity: pill.contentHidden ? 0 : 1
            Behavior on opacity { enabled: !PillState.returning; NumberAnimation { duration: 120 } }

            MediaWave {
                id: centreWave
                x: UserSettings.cornerModules ? pill.pad : clock.x - pill.pad - width
                anchors.verticalCenter: parent.verticalCenter
                visible: UserSettings.wave && opacity > 0
            }
            Row {
                id: activity
                visible: UserSettings.cornerModules
                anchors.right: parent.right
                anchors.rightMargin: pill.pad
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.round(4 * Theme.barScale)

                RecordingDot {
                    anchors.verticalCenter: parent.verticalCenter
                    source: recorder
                }
                PomodoroRing {
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }

        // volume readout: icon, track, number; "MU" when muted
        Row {
            id: volumeRow
            anchors.centerIn: parent
            spacing: Math.round(8 * Theme.barScale)

            opacity: pill.volumeOn ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutQuad } }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                // nf-md-volume_high / nf-md-volume_off
                text: Volume.muted ? "󰝟" : "󰕾"
                color: Volume.muted ? Qt.alpha(Theme.fg, 0.5) : Theme.accent
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconSize
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.round(72 * Theme.barScale)
                height: 4
                radius: 2
                color: Qt.alpha(Theme.fg, 0.12)

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: parent.width * (Volume.muted ? 0 : Volume.volume / 100)
                    radius: parent.radius
                    color: Volume.muted ? Qt.alpha(Theme.fg, 0.4) : Theme.accent
                    Behavior on width { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
                }
            }
            // sizes the number slot to "100" so the readout never overflows
            Text {
                id: volumeWidest
                visible: false
                text: "100"
                font.family: Theme.fontFamilyAlt
                font.pixelSize: Theme.fontSize
                font.bold: true
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: volumeWidest.implicitWidth
                horizontalAlignment: Text.AlignRight
                text: Volume.muted ? "MU" : Volume.volume.toString()
                color: Volume.muted ? Qt.alpha(Theme.fg, 0.5) : Theme.fg
                font.family: Theme.fontFamilyAlt
                font.pixelSize: Theme.fontSize
                font.bold: true
            }
        }

        // lock readout: "CAPS LOCK"; replaces the contents while Caps Lock is on
        Text {
            id: lockRow
            anchors.centerIn: parent

            opacity: pill.lockOn ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutQuad } }

            text: Locks.label
            color: Theme.alert
            font.family: Theme.fontFamilyAlt
            font.pixelSize: Theme.fontSize
            font.bold: true
        }

        Clock {
            id: clock
            visible: !UserSettings.cornerModules
            anchors.horizontalCenter: parent.horizontalCenter
            // media and the clock are centred together; eased along with the pill's width
            anchors.horizontalCenterOffset: pill.mediaShift / 2
            Behavior on anchors.horizontalCenterOffset {
                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
            }
            anchors.verticalCenter: parent.verticalCenter

            opacity: pill.contentHidden ? 0 : 1
            Behavior on opacity { enabled: !PillState.returning; NumberAnimation { duration: 120 } }
        }
    }

    // the pickers live in the origin bar's window, so they drop from the pill with no seam
    Loader {
        id: pickerLoader
        active: root.isOrigin
        anchors.fill: parent
        sourceComponent: WallpaperPicker {}
    }
    Loader {
        id: colorLoader
        active: root.isOrigin
        anchors.fill: parent
        sourceComponent: ColorschemePicker {}
    }
    Loader {
        id: launcherLoader
        active: root.isOrigin
        anchors.fill: parent
        sourceComponent: AppLauncher {}
    }
    Loader {
        id: clipboardLoader
        active: root.isOrigin
        anchors.fill: parent
        sourceComponent: ClipboardPanel {}
    }
    // the focus strip grows out of the pill, so it lives here too
    Loader {
        id: focusLoader
        active: root.isOrigin
        anchors.fill: parent
        sourceComponent: FocusNotch {}
    }
    // the control drawer grows out of the clock; declared last, so it is over the others
    Loader {
        id: drawerLoader
        active: root.isOrigin
        anchors.fill: parent
        sourceComponent: Drawer {}
    }
}
