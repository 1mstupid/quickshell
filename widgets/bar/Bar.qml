import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "./media"
import "../notch"
import "../../services/data"
import "../common"
import "../border"
import "../../services/BarLayout.js" as BarLayout

Scope {
    id: barScope

    property var modelData

    // Dedicated click-through spacer that reserves the bar's exclusive zone for tiled windows
    // while allowing the visual Bar + ScreenBorder (`root`) to run with ExclusionMode.Ignore
    // so the desktop border and centered notch never shift inward when an edge widget is set
    // to `reserved` (even across shell restarts or Focus Mode toggles).
    PanelWindow {
        id: barSpacer

        screen: barScope.modelData
        anchors {
            top: !UserSettings.atBottom
            bottom: UserSettings.atBottom
            left: true
            right: true
        }
        implicitHeight: 1
        color: "transparent"
        exclusionMode: ExclusionMode.Normal
        exclusiveZone: root.reserveBar ? root.topGap + Theme.barClearHeight : 0
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "qs-bar-spacer"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        mask: Region {}
        visible: Theme.barStateReady && root.reserveBar
    }

    PanelWindow {
    id: root

    readonly property var modelData: barScope.modelData
    screen: barScope.modelData

    // Shared bar visibility across all monitors, toggled by `qs ipc call bar toggle` in PillState.
    readonly property bool shown: PillState.barShown

    anchors { top: !UserSettings.atBottom; bottom: UserSettings.atBottom; left: true; right: true }

    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Top
    // its own name, so a compositor blur rule can target the bar and the strip in it alone
    WlrLayershell.namespace: "qs-bar"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // notch: the bar sits flush with the top edge; pill: it floats a little below it; bar: the
    // notch sits in a filled strip across the top. Every panel grows from the center one,
    // through PillState.pillTop, but for the clock's own (the control drawer and the power
    // menu), which grow from wherever the clock is. Each module is placed left, center or
    // right (see BarLayout.js). In notch and bar the ends are the top corners; in the pill
    // style they sit beside the center, as one pill or as three islands close together.
    readonly property real topGap: UserSettings.pill ? 8 : UserSettings.barGap
    // the top of something `h` tall that sits `off` in from the bar's edge, whichever edge that is
    function fromEdge(off, h) { return UserSettings.atBottom ? root.height - h - off : off }

    // the pointer area of the pill also takes a margin below and around it (hoverZone)
    readonly property int hoverPad: 10
    // the origin bar (and any screen in notch style for ScreenBorder) spans the screen;
    // its input is masked strictly to the pill and ends so the rest passes through
    implicitHeight: (root.isOrigin || UserSettings.barStyle === "notch")
        ? (modelData ? modelData.height : 0)
        : topGap + Math.max(pill.height, leftEnd.height, rightEnd.height) + hoverPad

    // Visual bar hides during Overview and Focus Mode; `barSpacer` stays reserved during Overview
    // so tiled windows do not jump/relayout underneath live ScreencopyView previews.
    readonly property bool reserveBar: shown && !FocusMode.active
    readonly property bool showBar: shown && !Overview.open && !FocusMode.active

    color: "transparent"
    visible: Theme.barStateReady && shown && !FocusMode.active

    // ── Modules ─────────────────────────────────────────────────────────────
    // True in Notch or Pill style with Floating islands when Side style is "island":
    // each side module floats as its own individual rounded pill/circle beside the center.
    readonly property bool sideIslands: !UserSettings.filledBar && pill.islands && UserSettings.sideStyle === "island"
    readonly property bool clockStacked: UserSettings.clockModule && UserSettings.clockShows === "stacked"
    readonly property int sidePillH: UserSettings.pill
        ? Theme.effectiveBarHeight
        : Math.max(24, Theme.effectiveBarHeight - 4)
    readonly property int sideStackedH: UserSettings.pill
        ? Theme.stackedBarHeight
        : Math.max(32, Theme.stackedBarHeight - 4)
    readonly property int sideEdgeClear: UserSettings.pill ? 0 : Math.round(Theme.notchFrameT + 2)
    // Auto keeps the classic Wave (+ Art) look on the center notch/pill and uses the compact
    // MediaPill on individual side islands; Wave or Pill forces one variant everywhere.
    readonly property bool useMediaPill: UserSettings.mediaBarStyle === "pill"
        || (UserSettings.mediaBarStyle === "auto" && root.sideIslands && root.sides.wave !== "center")
    readonly property Item activeWave: useMediaPill ? mediaPill : wave

    function chipYFor(endHeight, chipH) {
        const zoneStart = UserSettings.atBottom ? 0 : root.sideEdgeClear
        const zoneH = Math.max(chipH, endHeight - root.sideEdgeClear)
        return Math.round(zoneStart + (zoneH - chipH) / 2)
    }

    function moduleY(modParent, modH, isClock) {
        if (modParent !== middle && root.sideIslands) {
            const ch = (isClock && root.clockStacked) ? root.sideStackedH : root.sidePillH
            return Math.round(chipYFor(modParent.height, ch) + (ch - modH) / 2)
        }
        return Math.round((modParent.height - modH) / 2)
    }

    function sideFor(name, chosen) { return BarLayout.sideOf(name, chosen, UserSettings.barStyle) }
    readonly property var sides: ({
        workspaces: sideFor("workspaces", UserSettings.workspacesSide),
        wave: sideFor("wave", UserSettings.waveSide),
        waveArt: sideFor("wave", UserSettings.waveSide),
        recording: sideFor("recording", UserSettings.recordingSide),
        pomo: sideFor("pomo", UserSettings.pomoSide),
        ophelia: sideFor("ophelia", UserSettings.opheliaSide),
        tray: sideFor("tray", UserSettings.traySide),
        network: sideFor("network", UserSettings.networkSide),
        bluetooth: sideFor("bluetooth", UserSettings.bluetoothSide),
        stats: sideFor("stats", UserSettings.statsSide),
        quota: sideFor("quota", UserSettings.quotaSide),
        battery: sideFor("battery", UserSettings.batterySide),
        clock: sideFor("clock", UserSettings.clockSide)
    })
    // whether each has something to show; media, the recorder and the pomodoro fade out first.
    // The pill always has its clock.
    readonly property var has: ({
        workspaces: UserSettings.workspaces,
        wave: UserSettings.wave && activeWave.opacity > 0,
        waveArt: UserSettings.wave && !root.useMediaPill && UserSettings.mediaArt && waveArt.opacity > 0,
        recording: UserSettings.recording && recording.opacity > 0,
        pomo: UserSettings.pomo && pomo.opacity > 0,
        // In notch/pill styles when centered, Ophelia takes over the whole center island instead
        // of crowding next to the other center modules.
        ophelia: UserSettings.opheliaModule && ophelia.opacity > 0 && !pill.opheliaTakeover,
        tray: tray.shown,
        network: UserSettings.network,
        bluetooth: UserSettings.bluetoothModule && Net.btPresent,
        stats: UserSettings.statsModule && stats.shown,
        quota: UserSettings.quotaModule,
        battery: UserSettings.battery && battery.hasBattery,
        clock: UserSettings.clockModule
    })
    readonly property var widths: ({
        workspaces: has.workspaces ? workspaces.implicitWidth : 0,
        wave: has.wave ? activeWave.width : 0,
        waveArt: has.waveArt ? waveArt.width : 0,
        recording: has.recording ? recording.width : 0,
        pomo: has.pomo ? pomo.width : 0,
        ophelia: has.ophelia ? ophelia.width : 0,
        tray: has.tray ? tray.width : 0,
        network: has.network ? network.width : 0,
        bluetooth: has.bluetooth ? bluetooth.width : 0,
        stats: has.stats ? stats.width : 0,
        quota: has.quota ? quota.width : 0,
        battery: has.battery ? battery.width : 0,
        clock: has.clock ? clock.width : 0
    })
    readonly property var measures: ({
        pad: pill.pad,
        innerGap: pill.innerGap,
        gap: Theme.moduleGap,
        tight: Math.round(4 * Theme.barScale),
        minW: pill.minW,
        // the notch's center island keeps media at its left edge and its art at the right one
        pinned: UserSettings.barStyle === "notch" && pill.islands,
        sideIslands: root.sideIslands,
        stackedClock: root.clockStacked,
        chipGap: Math.round((UserSettings.pill ? Math.max(4, UserSettings.islandGap) : Math.max(6, UserSettings.islandGap)) * Theme.barScale),
        chipPad: Math.round(10 * Theme.barScale),
        chipH: root.sidePillH,
        stackedH: root.sideStackedH,
        selfStyled: root.useMediaPill ? ["network", "wave"] : ["network"],
        order: UserSettings.barOrder === "auto" ? [] : UserSettings.barOrder.split(",")
    })
    // the notch's islands lay out as the pill style does, with the island flag
    readonly property string layoutStyle: UserSettings.pill || pill.islands ? "pill" : UserSettings.barStyle
    // whether the two ends sit in the centre pill (pill style, or islands) rather than the corners
    readonly property bool endsInPill: UserSettings.pill || pill.islands
    readonly property var plan: BarLayout.sizes(widths, sides, layoutStyle,
        pill.islands, measures)
    // each module's x within its end, or within the center pill as wide as it is now
    readonly property var spots: BarLayout.positions(widths, sides, layoutStyle,
        measures, pill.width, activeWave.implicitWidth, waveIn)
    // the pill style eases its center aside for media
    property real waveIn: has.wave && sides.wave === "center" ? 1 : 0
    Behavior on waveIn { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

    function hostOf(name) {
        return sides[name] === "left" ? leftEnd : sides[name] === "right" ? rightEnd : middle
    }

    mask: Region {
        item: PillState.active && !root.isOrigin ? null : hoverZone
        // the corners and what is in them; nothing in the pill style, where the ends are
        // beside the center. By numbers, as an item's region does not follow its parent moving
        Region {
            x: UserSettings.barInset
            y: root.fromEdge(UserSettings.barGap, height)
            width: UserSettings.cornerModules && !pill.islands ? leftEnd.width : 0
            height: Overview.open ? 0 : corners.height
        }
        Region {
            x: root.width - width - UserSettings.barInset
            y: root.fromEdge(UserSettings.barGap, height)
            width: UserSettings.cornerModules && !pill.islands ? rightEnd.width : 0
            height: Overview.open ? 0 : corners.height
        }
        // the side islands, which are outside the centre one, and stay where a panel pushed them
        Region {
            x: pill.x - pill.islandGap - pill.leftIsland - pill.pushLeft
            y: pill.y + leftEnd.y
            width: pill.leftIsland
            height: leftEnd.height
        }
        Region {
            x: pill.x + pill.width + pill.islandGap + pill.pushRight
            y: pill.y + rightEnd.y
            width: pill.rightIsland
            height: rightEnd.height
        }
    }

    // the focus notch's pointer area: the pill with a margin, so a near miss still opens it
    Item {
        id: hoverZone
        anchors.fill: pill
        anchors.margins: -root.hoverPad
        // not over the side islands
        anchors.leftMargin: pill.islands ? -pill.islandGap : -root.hoverPad
        anchors.rightMargin: pill.islands ? -pill.islandGap : -root.hoverPad
        HoverHandler {
            id: pillHover
            enabled: root.isOrigin && !FocusMode.active
        }
        // the strip would open over the tray's icons: with the tray in the center pill, the
        // pointer on it does not count, nor on the whole end of a joined pill that holds it
        readonly property bool overTray: {
            if (!root.has.tray)
                return false
            const at = pillHover.point.position.x + hoverZone.x - pill.x
            if (root.sides.tray === "center")
                return at >= tray.x - pill.innerGap && at <= tray.x + tray.width + pill.innerGap
            if (!UserSettings.pill || pill.islands)
                return false
            return root.sides.tray === "left" ? at <= leftEnd.width - pill.pad + pill.innerGap
                : at >= rightEnd.x + pill.pad - pill.innerGap
        }
    }

    // the picker card grows out of the origin bar's pill, so publish its geometry
    readonly property bool isOrigin: root.modelData?.name === PillState.originName

    Binding { target: PillState; property: "pillTop"; value: root.topGap; when: root.isOrigin }
    Binding { target: PillState; property: "pillWidth"; value: pill.width; when: root.isOrigin }
    Binding { target: PillState; property: "pillHeight"; value: pill.height; when: root.isOrigin }
    // the end the clock's panels grow from, when it is not the center
    readonly property Item clockEnd: PillState.clockPlace === "left" ? leftEnd : rightEnd
    // where the clock's centre is across the screen: its host's x, then its own within it
    readonly property real clockX: {
        const host = sides.clock === "left" ? leftEnd : sides.clock === "right" ? rightEnd : null
        const from = host === null ? pill.x : (root.endsInPill ? pill.x : corners.x) + host.x
        // with the clock module off, the middle of where it would be
        return from + (has.clock ? clock.x + clock.width / 2 : (host ?? pill).width / 2)
    }
    Binding { target: PillState; property: "clockX"; value: root.clockX; when: root.isOrigin }
    Binding { target: PillState; property: "cornerWidth"; value: Math.max(2 * pill.pad, root.clockEnd.width); when: root.isOrigin }
    // by the center's resting width: a drawer open at an island must not slide about when the
    // volume readout, which its own slider brings up, widens the center
    Binding {
        target: PillState
        property: "clockEdge"
        value: !pill.islands ? UserSettings.barInset : Math.round((root.width - root.plan.pill) / 2) - pill.islandGap
            - root.clockEnd.width
        when: root.isOrigin
    }

    // Desktop screen border painted strictly behind the bar and islands
    // inside the same PanelWindow so Hyprland can never stack it above the notch.
    ScreenBorder {
        anchors.fill: parent
        z: -10
        isOrigin: root.isOrigin
        screenName: root.modelData ? root.modelData.name : ""
        barSpans: root.notchSpans
        leftCornerHeight: root.leftCornerHeight
        rightCornerHeight: root.rightCornerHeight
    }

    // notch and bar: the filled strip, and the two ends in the top corners. They stay put
    // while the volume readout is up or a center panel is open.
    Item {
        id: corners
        visible: UserSettings.cornerModules && !pill.islands
        x: UserSettings.barInset
        width: parent.width - 2 * UserSettings.barInset
        height: (UserSettings.filledBar && root.clockStacked) ? Theme.stackedBarHeight : Theme.effectiveBarHeight
        readonly property real flushExtra: UserSettings.barStyle === "notch" && !pill.islands ? Theme.r(10) : 0
        y: root.fromEdge(Overview.open ? -(height + flushExtra + UserSettings.barGap) : UserSettings.barGap, height)
        Behavior on y { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

        // Where an open panel sits, the strip steps aside: two pieces around a gap as wide as the card,
        // so the strip's glow does not run under the panel or get cut by it, and a see-through panel
        // shows the wallpaper there, not the strip. The lock screen covers it all, so it keeps it.
        readonly property bool gapped: root.isOrigin && PillState.stripGap
        // the gap, from this item's left edge: where the card is on the screen, less the strip's inset
        readonly property real gapStart: Math.max(0, Math.min(width,
            PillState.cardX(PillState.owner, PillState.cardWidth, root.width) - x))
        readonly property real gapEnd: Math.min(width, gapStart + PillState.cardWidth)

        // the filled strip of the bar style, which the center notch sits in too: one piece, or the
        // two either side of the gap (the second only exists then)
        Repeater {
            model: 2

            Rectangle {
                id: seg

                readonly property bool first: index === 0
                // the ends facing the gap are square, flush with the panel
                readonly property bool leftEnd: seg.first
                readonly property bool rightEnd: !seg.first || !corners.gapped
                // a corner rounds once both its sides are clear of the screen
                readonly property real inner: UserSettings.barInset > 0
                    ? Math.min(Theme.r(UserSettings.cornerRadius), height / 2) : 0
                readonly property real outer: UserSettings.barGap > 0 ? inner : 0
                // the corner by an open drawer or power menu is square: the panel carries on from it
                // (this only shows when the strip stays whole, under a see-through panel)
                readonly property real innerLeft: seg.leftEnd && PillState.cornerSide !== "left" ? inner : 0
                readonly property real innerRight: seg.rightEnd && PillState.cornerSide !== "right" ? inner : 0
                readonly property real outerLeft: seg.leftEnd ? outer : 0
                readonly property real outerRight: seg.rightEnd ? outer : 0

                visible: UserSettings.filledBar && width > 0
                x: seg.first || !corners.gapped ? 0 : corners.gapEnd
                width: !corners.gapped ? (seg.first ? corners.width : 0)
                    : seg.first ? corners.gapStart : corners.width - corners.gapEnd
                height: corners.height
                topLeftRadius: UserSettings.atBottom ? innerLeft : outerLeft
                topRightRadius: UserSettings.atBottom ? innerRight : outerRight
                bottomLeftRadius: UserSettings.atBottom ? outerLeft : innerLeft
                bottomRightRadius: UserSettings.atBottom ? outerRight : innerRight
                color: Qt.alpha(Theme.notchBg, Theme.barAlpha)

                // a ring round it, except along the screen's edges: the far side once it floats
                // off the edge, the sides once it is inset, and the ends at the gap
                GlowRing {
                    topLeft: parent.topLeftRadius
                    topRight: parent.topRightRadius
                    bottomLeft: parent.bottomLeftRadius
                    bottomRight: parent.bottomRightRadius
                    edgeLeft: seg.leftEnd && UserSettings.barInset > 0
                    edgeRight: seg.rightEnd && UserSettings.barInset > 0
                    edgeTop: UserSettings.atBottom || UserSettings.barGap > 0
                    edgeBottom: !UserSettings.atBottom || UserSettings.barGap > 0
                    // it thins out toward the gap, so it does not stop dead at the panel
                    fadeLeft: seg.leftEnd ? 0 : 28
                    fadeRight: seg.rightEnd ? 0 : 28
                    strength: 0.2
                    spread: 6
                }
            }
        }

        // a click on a corner clock opens or closes the control drawer (origin screen only)
        MouseArea {
            x: PillState.clockPlace === "left" ? 0 : parent.width - width
            width: PillState.clockPlace === "center" ? 0 : BarLayout.buttonWidth(root.widths,
                root.sides, UserSettings.barStyle, PillState.clockPlace, root.measures)
            height: parent.height
            enabled: root.isOrigin && width > 0
            cursorShape: Qt.PointingHandCursor
            onClicked: DrawerState.toggle()
            // keyboard hint tools find a target by its role
            Accessible.role: Accessible.Button
            Accessible.name: "Control panel"
        }

        // the two ends move into the pill in its style; either gives way to the drawer or the
        // power menu growing from it. Declared after the button, so a module's click is its own.
        BarEnd {
            id: leftEnd
            parent: root.endsInPill ? pill : corners
            x: pill.islands ? -pill.islandGap - width - pill.pushLeft : 0
            y: !root.endsInPill ? 0
                : (UserSettings.pill && !root.sideIslands && pill.height >= height)
                    ? Math.round((pill.height - height) / 2)
                : UserSettings.atBottom ? pill.height - height : 0
            width: Math.ceil(root.plan.left)
            dimmed: (root.isOrigin && PillState.cornerSide === "left" && !PillState.returning)
                || (UserSettings.pill && !pill.islands && pill.contentHidden)
        }
        BarEnd {
            id: rightEnd
            atRight: true
            parent: root.endsInPill ? pill : corners
            x: !root.endsInPill ? corners.width - width
                : pill.islands ? pill.width + pill.islandGap + pill.pushRight : pill.width - width
            y: !root.endsInPill ? 0
                : (UserSettings.pill && !root.sideIslands && pill.height >= height)
                    ? Math.round((pill.height - height) / 2)
                : UserSettings.atBottom ? pill.height - height : 0
            width: Math.ceil(root.plan.right)
            dimmed: (root.isOrigin && PillState.cornerSide === "right" && !PillState.returning)
                || (UserSettings.pill && !pill.islands && pill.contentHidden)
        }
    }

    Rectangle {
        id: pill

        readonly property int pad: Math.round(10 * Theme.barScale)
        readonly property int innerGap: Math.round(6 * Theme.barScale)
        // between the islands; the user's setting, where innerGap is the fixed spacing inside them
        // notch nudges keep at least 20 px apart for shoulders; floating side pills sit closer
        readonly property int islandGap: Math.round((UserSettings.pill ? UserSettings.islandGap
            : root.sideIslands ? Math.max(12, UserSettings.islandGap + 6)
            : Math.max(20, UserSettings.islandGap)) * Theme.barScale)
        // the narrowest the center notch gets without the clock: with no module to show it is
        // still what the strip is hovered and the panels grow from
        readonly property int minW: Math.round(120 * Theme.barScale)

        // panels hide the center contents while keeping the pill's own background;
        // a panel shrinking back into the pill no longer holds the content
        readonly property bool panelOwns: PillState.centreOwned && !PillState.returning
        // lock readout, shown while Caps or Num Lock is on
        readonly property bool lockOn: Locks.shown && !panelOwns
        // transient confirmation flash (e.g. "Copied" for 1 s after launcher/clipboard copy)
        readonly property bool flashOn: PillState.flashShown && !panelOwns && !Locks.shown
        // Ophelia takes over the whole center island in notch/pill styles while thinking or unread
        // in the background (hidden when OpheliaPanel is already open so animations never duplicate).
        readonly property bool opheliaTakeover: UserSettings.opheliaModule
            && !UserSettings.filledBar
            && root.sides.ophelia === "center"
            && (Ophelia.busy || Ophelia.waitingForUser || Ophelia.unread)
            && !Ophelia.panelOpen
            && !panelOwns && !Locks.shown && !PillState.flashShown
        readonly property bool contentHidden: panelOwns || Locks.shown || PillState.flashShown || opheliaTakeover

        // the pill style as islands: this one holds the center, and the two ends sit beside
        // it, each as wide as its modules (0 with none to show)
        readonly property bool islands: UserSettings.islands && !UserSettings.filledBar
        readonly property real leftIsland: islands ? leftEnd.width : 0
        readonly property real rightIsland: islands ? rightEnd.width : 0
        // a center panel's card grows past the pill, and each island is pushed out by half of that
        // so it stays in view beside the card. It stops at the screen's margin: no further.
        readonly property real activeCardW: PillState.owner === "focus" ? PillState.cardWidth : PillState.barEdgePanelW
        readonly property real grown: islands && PillState.centreOwned
            ? Math.max(0, (activeCardW - width) / 2) : 0
        readonly property real pushLeft: Math.min(grown,
            Math.max(0, x - islandGap - leftIsland - root.topGap))
        readonly property real pushRight: Math.min(grown,
            Math.max(0, root.width - root.topGap - (x + width + islandGap + rightIsland)))

        y: root.fromEdge(Overview.open ? -(height + root.topGap)
           // the strip's contents stay in it on unlock; the other styles drop and bounce back
           : root.topGap + (PillState.pillDropped && !UserSettings.filledBar ? PillState.lockDrop : 0), height)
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
        width: lockOn ? lockRow.implicitWidth + 4 * pad
             : flashOn ? flashRow.implicitWidth + 4 * pad
             : opheliaTakeover ? Math.max(minW, opheliaOverlay.implicitWidth + 4 * pad + opheliaOverlay.outlineInset)
             : root.plan.pill
        height: opheliaTakeover ? Math.max(
                Math.round(48 * Theme.barScale / 0.95),
                opheliaOverlay.implicitHeight + Math.round(12 * Theme.barScale / 0.95) + opheliaOverlay.outlineInset
            )
            : (root.clockStacked && root.sides.clock === "center") ? Theme.stackedBarHeight
            : Theme.effectiveBarHeight

        // the notch is painted by the Canvas below, so the rectangle itself stays clear
        color: "transparent"

        Behavior on width {
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }
        Behavior on height {
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }

        // notch outline; the shoulders reach past the pill onto the screen edge (not in pill mode)
        // it fades while a panel holds the center; the islands do not, as they are in this pill
        Notch {
            // in the filled bar the strip behind already fills and borders this area
            visible: !UserSettings.filledBar
            x: -bodyX
            ofStrip: true
            shadow: pill.islands && !UserSettings.pill
            glow: pill.islands && Theme.glow
            highlight: pill.islands && Theme.glow
            island: pill.islands
            bodyWidth: pill.width
            bodyHeight: pill.height
            opacity: pill.panelOwns ? 0 : 1
            Behavior on opacity {
                enabled: !PillState.returning
                NumberAnimation { duration: 120; easing.type: Easing.OutQuad }
            }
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

        // the center, which every module is declared in and leaves for an end when placed there
        Item {
            id: middle
            anchors.fill: parent

            opacity: pill.contentHidden ? 0 : 1
            Behavior on opacity { enabled: !PillState.returning; NumberAnimation { duration: 120 } }

            Workspaces {
                id: workspaces
                parent: root.hostOf("workspaces")
                x: Math.round(root.spots.workspaces ?? 0)
                y: root.moduleY(parent, height)
                visible: root.has.workspaces
                outputName: root.modelData.name
            }
            MediaWave {
                id: wave
                parent: root.hostOf("wave")
                x: Math.round(root.spots.wave ?? 0)
                y: root.moduleY(parent, height)
                visible: !root.useMediaPill && root.has.wave
            }
            MediaPill {
                id: mediaPill
                parent: root.hostOf("wave")
                x: Math.round(root.spots.wave ?? 0)
                y: root.moduleY(parent, height)
                visible: root.useMediaPill && root.has.wave
                pillHeight: (root.sideIslands && root.sides.wave !== "center")
                    ? root.sidePillH
                    : Math.max(24, Theme.effectiveBarHeight - 4)
                compact: root.sides.wave === "center"
            }
            MediaArt {
                id: waveArt
                parent: root.hostOf("waveArt")
                x: Math.round(root.spots.waveArt ?? 0)
                y: root.moduleY(parent, height)
                visible: root.has.waveArt
            }
            RecordingDot {
                id: recording
                parent: root.hostOf("recording")
                x: Math.round(root.spots.recording ?? 0)
                y: root.moduleY(parent, height)
                visible: root.has.recording
                source: Recorder
            }
            PomodoroRing {
                id: pomo
                parent: root.hostOf("pomo")
                x: Math.round(root.spots.pomo ?? 0)
                y: root.moduleY(parent, height)
                visible: root.has.pomo
            }
            OpheliaModule {
                id: ophelia
                parent: root.hostOf("ophelia")
                x: Math.round(root.spots.ophelia ?? 0)
                y: root.moduleY(parent, height)
                visible: root.has.ophelia
            }
            Tray {
                id: tray
                parent: root.hostOf("tray")
                x: Math.round(root.spots.tray ?? 0)
                y: root.moduleY(parent, height)
                visible: root.has.tray
            }
            Network {
                id: network
                parent: root.hostOf("network")
                x: Math.round(root.spots.network ?? 0)
                y: root.moduleY(parent, height)
                visible: root.has.network
                ringMode: root.sideIslands && root.sides.network !== "center"
                ringSize: root.sidePillH
            }
            BluetoothIcon {
                id: bluetooth
                parent: root.hostOf("bluetooth")
                x: Math.round(root.spots.bluetooth ?? 0)
                y: root.moduleY(parent, height)
                visible: root.has.bluetooth
            }
            Stats {
                id: stats
                parent: root.hostOf("stats")
                x: Math.round(root.spots.stats ?? 0)
                y: root.moduleY(parent, height)
                visible: root.has.stats
            }
            QuotaModule {
                id: quota
                parent: root.hostOf("quota")
                x: Math.round(root.spots.quota ?? 0)
                y: root.moduleY(parent, height)
                visible: root.has.quota
            }
            Battery {
                id: battery
                parent: root.hostOf("battery")
                x: Math.round(root.spots.battery ?? 0)
                y: root.moduleY(parent, height)
                visible: root.has.battery
                showPercentage: false // set to true if you want "85%" next to the icon
            }
            Clock {
                id: clock
                parent: root.hostOf("clock")
                x: Math.round(root.spots.clock ?? 0)
                y: root.moduleY(parent, height, true)
                visible: root.has.clock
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

        // transient confirmation readout (e.g. "Copied")
        Row {
            id: flashRow
            anchors.centerIn: parent
            spacing: Math.round(5 * Theme.barScale)

            opacity: pill.flashOn ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutQuad } }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "󰄬"
                color: Theme.accent
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconSm
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: PillState.flashText
                color: Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fontSize
                font.bold: true
            }
        }

        // Ophelia center-island takeover (notch & pill styles): shows the active prompt/summary
        // above the glowing 3x3 pixel mosaic and status label. Left-click opens `?`, right-click cancels.
        Item {
            id: opheliaOverlay
            anchors.centerIn: parent
            readonly property int outlineInset: Theme.outlined ? Math.ceil(2 * Theme.outlineWidth) : 0
            readonly property int scaledMaxW: Math.round(260 * Theme.barScale / 0.95)
            readonly property int maxW: root.width > 0
                ? Math.max(80, Math.min(scaledMaxW, root.width - 2 * root.topGap - 4 * pill.pad - outlineInset))
                : scaledMaxW
            implicitWidth: Math.min(
                maxW,
                Math.max(opheliaTopLine.implicitWidth, opheliaSpark.width + opheliaStatusRow.spacing + opheliaStatusText.implicitWidth)
            )
            implicitHeight: opheliaTakeoverCol.implicitHeight
            width: Math.min(implicitWidth, Math.max(0, pill.width - 4 * pill.pad - outlineInset))
            height: Math.min(implicitHeight, Math.max(0, pill.height - outlineInset))
            clip: true

            opacity: pill.opheliaTakeover ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutQuad } }

            Column {
                id: opheliaTakeoverCol
                anchors.centerIn: parent
                width: parent.width
                spacing: 3

                Text {
                    id: opheliaTopLine
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(parent.width, implicitWidth)
                    horizontalAlignment: Text.AlignHCenter
                    text: String((Ophelia.watching ? "Click to send · right-click cancel"
                        : Ophelia.waitingForUser ? (Ophelia.activeStepReason || Ophelia.prompt)
                        : Ophelia.busy ? (Ophelia.activeStepReason || Ophelia.prompt)
                        : (Ophelia.error !== "" ? Ophelia.error : (Ophelia.result?.summary || Ophelia.prompt))) || "")
                        .replace(/\s+/g, " ").trim()
                    textFormat: Text.PlainText
                    maximumLineCount: 1
                    elide: Text.ElideRight
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(Math.round(10 * Theme.barScale / 0.95))
                    color: Qt.alpha(Theme.fg, 0.45)
                }

                Row {
                    id: opheliaStatusRow
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 7

                    OpheliaSpark {
                        id: opheliaSpark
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
                        id: opheliaStatusText
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(Math.max(0, opheliaTakeoverCol.width - opheliaSpark.width - opheliaStatusRow.spacing), implicitWidth)
                        text: Ophelia.watching ? ("Watching · " + Ophelia.watchLeftSec + "s")
                            : Ophelia.waitingForUser ? "Confirm"
                            : Ophelia.runningStep ? "Working"
                            : Ophelia.busy ? "Thinking"
                            : (Ophelia.error !== "" ? "Error" : "Ready")
                        fontFamily: Theme.fontFamilySans
                        pixelSize: Theme.fs(Math.round(13 * Theme.barScale / 0.95))
                        fontWeight: Font.Medium
                        shimmering: Ophelia.busy && !Ophelia.watching
                        color: Ophelia.watching ? Theme.alert
                            : Ophelia.waitingForUser ? Theme.primary
                            : Ophelia.busy ? Theme.fg
                            : (Ophelia.error !== "" ? Theme.alert : Theme.primary)
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                anchors.margins: -8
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
    }

    // one end of the bar: its corner notch or island, with the modules placed there
    component BarEnd: Item {
        id: end

        property bool atRight
        property bool dimmed

        readonly property bool hasStackedClock: root.clockStacked
            && root.sides.clock === (end.atRight ? "right" : "left")
        readonly property int naturalH: hasStackedClock ? Theme.stackedBarHeight : Theme.effectiveBarHeight

        height: root.sideIslands ? Math.max(pill.height, naturalH) : naturalH
        opacity: dimmed ? 0 : 1
        Behavior on opacity { enabled: !PillState.returning; NumberAnimation { duration: 120 } }

        // a joined pill and the filled strip are behind it already
        Notch {
            z: -2
            visible: end.width > 0 && !UserSettings.filledBar
                && (!UserSettings.pill || UserSettings.islands)
                && !root.sideIslands
            x: -bodyX
            y: -bodyY
            bodyWidth: end.width
            bodyHeight: end.height
            shadow: pill.islands && !UserSettings.pill
            glow: pill.islands && Theme.glow
            highlight: pill.islands && Theme.glow
            island: pill.islands
            // an island has the inverse corner on both sides where it meets the top
            leftShoulder: end.atRight || pill.islands
            rightShoulder: !end.atRight || pill.islands
            bottomLeftSquare: !end.atRight && !pill.islands
            bottomRightSquare: end.atRight && !pill.islands
        }

        // Individual floating module pills in Notch / Pill + Island mode.
        Repeater {
            model: root.sideIslands
                ? (end.atRight ? (root.plan.rightChips ?? []) : (root.plan.leftChips ?? []))
                : []

            Rectangle {
                required property var modelData
                readonly property int chipH: modelData.h ?? root.sidePillH
                z: -1
                visible: !modelData.selfStyled
                x: modelData.x
                y: root.chipYFor(end.height, chipH)
                width: modelData.w
                height: chipH
                radius: modelData.circle
                    ? Theme.full(height)
                    : Theme.r(Math.min(UserSettings.cornerRadius, height / 2))
                color: Qt.alpha(Theme.notchBg, Theme.barAlpha)

                GlowRing {
                    topLeft: parent.radius
                    topRight: parent.radius
                    bottomLeft: parent.radius
                    bottomRight: parent.radius
                    strength: 0.22
                    spread: 6
                }
            }
        }

        // with islands the drawer opens from the clock's island, as the corner did
        MouseArea {
            z: -1
            anchors.fill: parent
            enabled: root.isOrigin && pill.islands && PillState.clockSide === (end.atRight ? "right" : "left")
            cursorShape: Qt.PointingHandCursor
            onClicked: DrawerState.toggle()
            Accessible.role: Accessible.Button
            Accessible.name: "Control panel"
        }
    }

    readonly property real leftCornerHeight: (UserSettings.barStyle === "notch"
        && !Overview.open && !pill.islands && leftEnd.width > 0 && leftEnd.opacity > 0)
        ? Math.round(leftEnd.height + Theme.r(10)) : 0
    readonly property real rightCornerHeight: (UserSettings.barStyle === "notch"
        && !Overview.open && !pill.islands && rightEnd.width > 0 && rightEnd.opacity > 0)
        ? Math.round(rightEnd.height + Theme.r(10)) : 0

    // screen-edge spans (including concave shoulders) covered by notch islands and open bar-edge
    // panels, so ScreenBorder clears cleanly where each Notch's shoulder curve takes over.
    readonly property var notchSpans: {
        if (UserSettings.barStyle !== "notch" || Overview.open)
            return []
        const spans = []
        const sh = Theme.r(10)
        if (!root.sideIslands && leftEnd.width > 0 && leftEnd.opacity > 0) {
            const lx = root.endsInPill ? pill.x + leftEnd.x : corners.x + leftEnd.x
            if (pill.islands)
                spans.push([lx - sh, leftEnd.width + 2 * sh])
            else
                spans.push([0, lx + leftEnd.width + sh])
        }
        if (pill.width > 0)
            spans.push([pill.x - sh, pill.width + 2 * sh])
        if (!root.sideIslands && rightEnd.width > 0 && rightEnd.opacity > 0) {
            const rx = root.endsInPill ? pill.x + rightEnd.x : corners.x + rightEnd.x
            if (pill.islands)
                spans.push([rx - sh, rightEnd.width + 2 * sh])
            else
                spans.push([rx - sh, root.width - (rx - sh)])
        }
        if (root.isOrigin && PillState.centreOwned && pill.activeCardW > 0) {
            const cw = Math.round(pill.activeCardW)
            const cx = Math.round((root.width - cw) / 2)
            spans.push([cx - sh, cw + 2 * sh])
        }
        return spans
    }
    onNotchSpansChanged: if (root.modelData) PillState.setBarCuts(root.modelData.name, notchSpans)
    Component.onCompleted: if (root.modelData) PillState.setBarCuts(root.modelData.name, notchSpans)
    }
}
