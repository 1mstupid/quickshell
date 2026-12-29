import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"

// Standalone screen recorder panel (`qs ipc call recorder panel` / `show`), positioned via
// `UserSettings.recordPos`. Hosts GPU-accelerated Screen, isolated Window, Workspace, and
// Region capture via `gpu-screen-recorder`, an in-shell Hyprland target picker, and a recent
// clips browser.
PanelWindow {
    id: root

    screen: PillState.originScreen
    visible: false

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "record"
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-record"

    readonly property int screenW: root.width > 0 ? root.width : (root.screen ? root.screen.width : 1920)
    readonly property int panelW: Math.min(screenW - 24, 592)
    readonly property int panelH: 252

    property real t: 0

    // Right pane view: "targets" (live monitors/windows/workspaces) or "clips" (recent recordings).
    property string rightTab: Recorder.mode === "region" ? "clips" : "targets"
    property int targetIdx: 0
    property int clipIdx: -1
    property string feedback: ""

    readonly property var currentTargets: Recorder.mode === "window" ? Recorder.windows
        : Recorder.mode === "workspace" ? Recorder.workspaces
        : Recorder.mode === "screen" ? Recorder.monitors
        : []

    Binding {
        target: Recorder
        property: "watching"
        value: root.visible
    }

    function openPanel() {
        if (!PillState.claim("record")) {
            Recorder.hidePanel()
            return
        }
        Sounds.play("open")
        rightTab = Recorder.mode === "region" ? "clips" : "targets"
        targetIdx = 0
        clipIdx = -1
        feedback = ""
        visible = true
        keyHost.forceActiveFocus()
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function closePanel() {
        if (!visible)
            return
        Sounds.play("close")
        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
    }

    NumberAnimation {
        id: morph
        target: root
        property: "t"
        duration: to > 0.5 ? PillState.morphMs : PillState.closeMs
        easing.type: to > 0.5 ? (frame.flush ? PillState.openEase : Easing.OutCubic) : PillState.closeEase
        easing.period: PillState.easePeriod
        onFinished: {
            if (root.t < 0.5) {
                root.visible = false
                if (PillState.owner === "record")
                    PillState.owner = ""
            }
        }
    }

    Connections {
        target: Recorder
        function onPanelOpenChanged() {
            if (Recorder.panelOpen)
                root.openPanel()
            else
                root.closePanel()
        }
        function onModeChanged() {
            root.targetIdx = 0
            root.rightTab = Recorder.mode === "region" ? "clips" : "targets"
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "record" && root.visible)
                Recorder.hidePanel()
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                Recorder.hidePanel()
        }
    }

    function flash(msg) {
        feedback = msg
        fbTimer.restart()
    }

    function selectTargetAt(idx) {
        const list = currentTargets
        if (idx < 0 || idx >= list.length)
            return
        targetIdx = idx
        const item = list[idx]
        if (Recorder.mode === "window")
            Recorder.selectWindow(item)
        else if (Recorder.mode === "workspace")
            Recorder.selectWorkspace(item.id)
        else if (Recorder.mode === "screen")
            Recorder.selectMonitor(item.name)
    }

    function isTargetSelected(item) {
        if (!item) return false
        if (Recorder.mode === "window") {
            const cur = Recorder._resolvedWindow()
            return cur !== null && cur.address === item.address
        }
        if (Recorder.mode === "workspace")
            return Recorder._resolvedWorkspace() === item.id
        if (Recorder.mode === "screen")
            return Recorder._resolvedMonitor() === item.name
        return false
    }

    Timer {
        id: fbTimer
        interval: 1800
        onTriggered: root.feedback = ""
    }

    // Keyboard controls:
    //   1/2/3/4 mode (Screen/Window/Workspace/Region), t toggle Targets/Clips,
    //   a sys audio, m mic, c cursor, f fps, q quality, e format, d delay, o folder,
    //   Space/r start or stop, j/k navigate target or clip, Enter record target or open clip,
    //   y/^y copy clip file, Y/^⇧Y copy clip path, l send clip to Ophelia, x×2 armed delete clip.
    function handleKey(event): bool {
        const k = event.key
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0
        const plain = !ctrl && !shift
        const locked = Recorder.recording || Recorder.countingDown

        if (plain) {
            if (k === Qt.Key_1 && !locked) { Recorder.setMode("screen"); return true }
            if (k === Qt.Key_2 && !locked) { Recorder.setMode("window"); return true }
            if (k === Qt.Key_3 && !locked) { Recorder.setMode("workspace"); return true }
            if (k === Qt.Key_4 && !locked) { Recorder.setMode("region"); return true }

            if (k === Qt.Key_T) {
                rightTab = rightTab === "targets" ? "clips" : "targets"
                Sounds.play("slide")
                return true
            }
            if (k === Qt.Key_A && !locked) {
                Recorder.systemAudio = !Recorder.systemAudio
                Sounds.play("toggle")
                return true
            }
            if (k === Qt.Key_M && !locked) {
                Recorder.micAudio = !Recorder.micAudio
                Sounds.play("toggle")
                return true
            }
            if (k === Qt.Key_C && !locked) {
                Recorder.showCursor = !Recorder.showCursor
                Sounds.play("toggle")
                return true
            }
            if (k === Qt.Key_F && !locked) { Recorder.cycleFps(); return true }
            if (k === Qt.Key_Q && !locked) { Recorder.cycleQuality(); return true }
            if (k === Qt.Key_E && !locked) { Recorder.cycleContainer(); return true }
            if (k === Qt.Key_D && !locked) { Recorder.cycleDelay(); return true }
            if (k === Qt.Key_O) { Recorder.openFolder(); return true }

            if (k === Qt.Key_Space || k === Qt.Key_R) {
                if (event.isAutoRepeat)
                    return true
                if (!locked && Recorder.mode === "window" && currentTargets.length === 0)
                    return true
                Recorder.toggle()
                return true
            }
        }

        if (rightTab === "targets") {
            if (!plain)
                return false
            const n = currentTargets.length
            if (k === Qt.Key_Down || k === Qt.Key_J) {
                if (n > 0) {
                    const next = Math.min(n - 1, targetIdx + 1)
                    selectTargetAt(next)
                    targetList.positionViewAtIndex(next, ListView.Contain)
                }
                return true
            }
            if (k === Qt.Key_Up || k === Qt.Key_K) {
                if (n > 0) {
                    const prev = Math.max(0, targetIdx - 1)
                    selectTargetAt(prev)
                    targetList.positionViewAtIndex(prev, ListView.Contain)
                }
                return true
            }
            if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                if (!event.isAutoRepeat)
                    Recorder.toggle()
                return true
            }
            return false
        }

        // Clips pane navigation & actions
        const clips = Recorder.recentClips
        const nClips = clips.length
        if (plain && (k === Qt.Key_Down || k === Qt.Key_J)) {
            if (nClips > 0) {
                clipIdx = Math.min(nClips - 1, clipIdx + 1)
                clipList.positionViewAtIndex(clipIdx, ListView.Contain)
            }
            return true
        }
        if (plain && (k === Qt.Key_Up || k === Qt.Key_K)) {
            if (clipIdx > 0) {
                clipIdx -= 1
                clipList.positionViewAtIndex(clipIdx, ListView.Contain)
            } else {
                clipIdx = -1
            }
            return true
        }
        if (plain && (k === Qt.Key_Return || k === Qt.Key_Enter)) {
            if (event.isAutoRepeat)
                return true
            if (clipIdx >= 0 && clipIdx < nClips)
                Recorder.openClip(clips[clipIdx].path)
            else
                Recorder.toggle()
            return true
        }

        const activeClip = (clipIdx >= 0 && clipIdx < nClips) ? clips[clipIdx]
            : (nClips > 0 ? clips[0] : null)
        if (!activeClip)
            return false

        if (k === Qt.Key_Y) {
            if (shift) {
                Recorder.copyPath(activeClip.path)
                flash("Copied path")
            } else {
                Recorder.copyFile(activeClip.path)
                flash("Copied file")
            }
            return true
        }
        if (plain && k === Qt.Key_L) {
            Recorder.sendToOphelia(activeClip.path)
            return true
        }
        if (plain && (k === Qt.Key_X || k === Qt.Key_Delete)) {
            Recorder.armOrDelete(activeClip.path)
            return true
        }
        return false
    }

    MouseArea {
        anchors.fill: parent
        onClicked: Recorder.hidePanel()
    }

    component OptPill: Rectangle {
        id: pill
        property string glyph: ""
        property string label: ""
        property bool active: false
        property bool locked: false
        signal tapped()

        border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
        border.color: active ? Qt.alpha(Theme.accent, 0.55) : Theme.surfaceBorder
        implicitWidth: pillRow.implicitWidth + 12 + 2 * border.width
        implicitHeight: Math.max(24, pillRow.implicitHeight + 6 + 2 * border.width)
        radius: Theme.full(height)
        color: active ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
            : (pillMouse.containsMouse && !locked ? Theme.surfaceHover : Theme.surfaceElevated)
        opacity: locked ? 0.45 : 1
        Behavior on color { ColorAnimation { duration: 100 } }

        Row {
            id: pillRow
            anchors.centerIn: parent
            spacing: 4

            Text {
                visible: pill.glyph !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: pill.glyph
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
                color: pill.active ? Theme.accent : Qt.alpha(Theme.fg, 0.6)
            }
            Text {
                visible: pill.label !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: pill.label
                textFormat: Text.PlainText
                font.family: Theme.fontFamilyAlt
                font.pixelSize: Theme.fs(10)
                font.weight: pill.active ? Font.Medium : Font.Normal
                color: pill.active ? Theme.fg : Qt.alpha(Theme.fg, 0.72)
            }
        }

        MouseArea {
            id: pillMouse
            anchors.fill: parent
            enabled: !pill.locked
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: pill.tapped()
        }
    }

    PanelFrame {
        id: frame
        position: UserSettings.recordPos
        contentW: root.panelW
        contentH: root.panelH
        progress: root.t

        Item {
            id: keyHost
            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: event => {
                if (event.isAutoRepeat) {
                    event.accepted = true
                    return
                }
                Recorder.hidePanel()
                event.accepted = true
            }
            Keys.onPressed: event => {
                if (root.handleKey(event))
                    event.accepted = true
            }

            // ── Header ─────────────────────────────────────────────────────
            Item {
                id: header
                x: 16
                y: 12
                width: parent.width - 32
                height: 22

                Row {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 7

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰑊"
                        color: Recorder.recording ? Theme.alert : Theme.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconSm
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Record"
                        color: Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.DemiBold
                    }
                }

                Text {
                    visible: Recorder.errorMsg !== "" || root.feedback !== ""
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, header.width - 110)
                    elide: Text.ElideRight
                    text: Recorder.errorMsg !== "" ? Recorder.errorMsg : root.feedback
                    textFormat: Text.PlainText
                    font.family: Theme.fontFamilyAlt
                    font.pixelSize: Theme.fs(10)
                    color: Recorder.errorMsg !== "" ? Theme.alert : Theme.primary
                }
            }

            // ── Left Column: Capture Controls ──────────────────────────────
            ColumnLayout {
                id: leftCol
                x: 16
                y: header.y + header.height + 10
                width: 268
                height: parent.height - y - 14
                spacing: 8

                Rectangle {
                    Layout.fillWidth: true
                    height: 28
                    radius: Theme.full(height)
                    color: Theme.surfaceRecessed
                    border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
                    border.color: Theme.surfaceBorder
                    opacity: (Recorder.recording || Recorder.countingDown) ? 0.55 : 1

                    Row {
                        anchors.fill: parent
                        anchors.margins: 2
                        spacing: 2

                        Repeater {
                            model: [
                                { id: "screen", glyph: "󰍹", label: "Scr" },
                                { id: "window", glyph: "󰖯", label: "Win" },
                                { id: "workspace", glyph: "󰍺", label: "WS" },
                                { id: "region", glyph: "󰆞", label: "Reg" }
                            ]

                            Rectangle {
                                id: seg
                                required property var modelData
                                readonly property bool on: Recorder.mode === modelData.id

                                width: (parent.width - 6) / 4
                                height: parent.height
                                radius: Theme.full(height)
                                color: on ? Theme.surfaceElevated
                                    : (segMa.containsMouse && !Recorder.recording ? Qt.alpha(Theme.fg, 0.05) : "transparent")
                                border.width: on ? Theme.bw(1) : 0
                                border.color: Theme.surfaceBorderStrong
                                Behavior on color { ColorAnimation { duration: 100 } }

                                Row {
                                    anchors.centerIn: parent
                                    spacing: 3

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: seg.modelData.glyph
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(11)
                                        color: seg.on ? Theme.accent : Qt.alpha(Theme.fg, 0.55)
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: seg.modelData.label
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(10)
                                        font.weight: seg.on ? Font.DemiBold : Font.Normal
                                        color: seg.on ? Theme.fg : Qt.alpha(Theme.fg, 0.62)
                                    }
                                }

                                MouseArea {
                                    id: segMa
                                    anchors.fill: parent
                                    enabled: !Recorder.recording && !Recorder.countingDown
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Recorder.setMode(seg.modelData.id)
                                }
                            }
                        }
                    }
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 5

                    OptPill {
                        glyph: "󰕾"
                        label: "Sys audio"
                        active: Recorder.systemAudio
                        locked: Recorder.recording || Recorder.countingDown
                        onTapped: { Recorder.systemAudio = !Recorder.systemAudio; Sounds.play("toggle") }
                    }
                    OptPill {
                        glyph: "󰍬"
                        label: "Mic"
                        active: Recorder.micAudio
                        locked: Recorder.recording || Recorder.countingDown
                        onTapped: { Recorder.micAudio = !Recorder.micAudio; Sounds.play("toggle") }
                    }
                    OptPill {
                        glyph: "󰇀"
                        label: "Cursor"
                        active: Recorder.showCursor
                        locked: Recorder.recording || Recorder.countingDown
                        onTapped: { Recorder.showCursor = !Recorder.showCursor; Sounds.play("toggle") }
                    }
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 5

                    OptPill {
                        label: Recorder.fps + " fps"
                        active: Recorder.fps === 60
                        locked: Recorder.recording || Recorder.countingDown
                        onTapped: Recorder.cycleFps()
                    }
                    OptPill {
                        label: Recorder.qualityLabels[Recorder.quality] || Recorder.quality
                        locked: Recorder.recording || Recorder.countingDown
                        onTapped: Recorder.cycleQuality()
                    }
                    OptPill {
                        label: Recorder.container.toUpperCase()
                        locked: Recorder.recording || Recorder.countingDown
                        onTapped: Recorder.cycleContainer()
                    }
                    OptPill {
                        glyph: "󰔛"
                        label: Recorder.delaySec > 0 ? (Recorder.delaySec + "s") : "0s"
                        active: Recorder.delaySec > 0
                        locked: Recorder.recording || Recorder.countingDown
                        onTapped: Recorder.cycleDelay()
                    }
                }

                Item { Layout.fillHeight: true }

                Rectangle {
                    id: recBtn
                    readonly property bool noTarget: !Recorder.recording && !Recorder.countingDown
                        && Recorder.mode === "window" && root.currentTargets.length === 0
                    Layout.fillWidth: true
                    height: 36
                    radius: Theme.full(height)
                    opacity: noTarget ? 0.5 : 1.0
                    color: Recorder.recording || Recorder.countingDown
                        ? Qt.rgba(Theme.alert.r, Theme.alert.g, Theme.alert.b, recBtnMa.containsMouse ? 0.28 : 0.20)
                        : noTarget ? Qt.alpha(Theme.fg, 0.14)
                        : (recBtnMa.containsMouse ? Qt.alpha(Theme.accent, 0.92) : Theme.accent)
                    border.width: (Recorder.recording || Recorder.countingDown) ? Theme.bw(1.5) : 0
                    border.color: Theme.alert
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 7

                        Rectangle {
                            visible: Recorder.recording
                            anchors.verticalCenter: parent.verticalCenter
                            width: 7
                            height: 7
                            radius: Theme.full(width)
                            color: Theme.alert

                            SequentialAnimation on opacity {
                                running: Recorder.recording && root.visible
                                loops: Animation.Infinite
                                NumberAnimation { to: 0.25; duration: 550 }
                                NumberAnimation { to: 1.0; duration: 550 }
                            }
                        }

                        Text {
                            visible: !Recorder.recording
                            anchors.verticalCenter: parent.verticalCenter
                            text: Recorder.countingDown ? "󰅖" : "󰑊"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.iconMd
                            color: Recorder.countingDown ? Theme.alert : recBtn.noTarget ? Theme.fgMuted : Theme.onAccent
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.min(implicitWidth, 210)
                            elide: Text.ElideRight
                            text: Recorder.recording
                                ? ("Stop  ·  " + Recorder.fmt(Recorder.elapsed))
                                : Recorder.countingDown
                                ? ("Starting in " + Recorder.countdownLeft + "s…  Cancel")
                                : recBtn.noTarget
                                ? "Select a window"
                                : ("Record  ·  " + Recorder.targetLabel)
                            textFormat: Text.PlainText
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(12)
                            font.weight: Font.DemiBold
                            color: (Recorder.recording || Recorder.countingDown) ? Theme.fg
                                : recBtn.noTarget ? Theme.fgMuted : Theme.onAccent
                        }
                    }

                    MouseArea {
                        id: recBtnMa
                        anchors.fill: parent
                        enabled: !recBtn.noTarget
                        hoverEnabled: true
                        cursorShape: recBtn.noTarget ? Qt.ArrowCursor : Qt.PointingHandCursor
                        onClicked: Recorder.toggle()
                        Accessible.role: Accessible.Button
                        Accessible.name: Recorder.recording ? "Stop recording" : Recorder.countingDown ? "Cancel countdown" : "Start recording"
                    }
                }
            }

            // Divider
            Rectangle {
                x: 298
                y: leftCol.y
                width: 1
                height: leftCol.height
                color: Theme.surfaceBorder
            }

            // ── Right Column: Live Target Picker | Recent Clips ────────────
            ColumnLayout {
                x: 312
                y: leftCol.y
                width: parent.width - x - 16
                height: leftCol.height
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 5

                    OptPill {
                        label: Recorder.mode === "window" ? ("Windows (" + Recorder.windows.length + ")")
                            : Recorder.mode === "workspace" ? ("Workspaces (" + Recorder.workspaces.length + ")")
                            : Recorder.mode === "screen" ? ("Monitors (" + Recorder.monitors.length + ")")
                            : "Region"
                        active: root.rightTab === "targets"
                        onTapped: { root.rightTab = "targets"; Sounds.play("slide") }
                    }

                    OptPill {
                        label: "Clips" + (Recorder.recentClips.length > 0 ? (" (" + Recorder.recentClips.length + ")") : "")
                        active: root.rightTab === "clips"
                        onTapped: { root.rightTab = "clips"; Sounds.play("slide") }
                    }

                    Item { Layout.fillWidth: true }

                    OptPill {
                        visible: root.rightTab === "clips"
                        glyph: "󰉋"
                        label: ""
                        onTapped: Recorder.openFolder()
                    }
                }

                Item {
                    visible: root.rightTab === "targets"
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    Text {
                        anchors.centerIn: parent
                        visible: root.currentTargets.length === 0
                        horizontalAlignment: Text.AlignHCenter
                        text: Recorder.mode === "region"
                            ? "Select a region with slurp\nwhen recording starts"
                            : Recorder.mode === "window"
                            ? "No open windows found"
                            : "No targets available"
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                        color: Qt.alpha(Theme.fg, 0.45)
                    }

                    ListView {
                        id: targetList
                        anchors.fill: parent
                        visible: root.currentTargets.length > 0
                        clip: true
                        spacing: 3
                        boundsBehavior: Flickable.StopAtBounds
                        model: root.currentTargets

                        delegate: Rectangle {
                            id: tRow
                            required property var modelData
                            required property int index
                            readonly property bool picked: root.isTargetSelected(modelData)

                            width: ListView.view.width
                            height: 36
                            radius: Theme.r(8)
                            color: picked ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                : (tHover.hovered ? Theme.surfaceElevated : "transparent")
                            border.width: picked ? Theme.bw(1) : 0
                            border.color: Theme.accent

                            HoverHandler { id: tHover }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.selectTargetAt(tRow.index)
                                onDoubleClicked: {
                                    root.selectTargetAt(tRow.index)
                                    if (!Recorder.recording)
                                        Recorder.start()
                                }
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 6

                                Column {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    Text {
                                        width: parent.width
                                        text: Recorder.mode === "window" ? tRow.modelData.appClass
                                            : Recorder.mode === "workspace" ? ("Workspace " + tRow.modelData.name)
                                            : tRow.modelData.name
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(11)
                                        font.weight: tRow.picked ? Font.DemiBold : Font.Normal
                                        color: tRow.picked ? Theme.accent : Theme.fg
                                    }
                                    Text {
                                        width: parent.width
                                        text: Recorder.mode === "window"
                                            ? (tRow.modelData.title || "Untitled")
                                            : Recorder.mode === "workspace"
                                            ? (tRow.modelData.count + (tRow.modelData.count === 1 ? " window" : " windows")
                                                + (tRow.modelData.monitor ? (" · " + tRow.modelData.monitor) : ""))
                                            : (tRow.modelData.width + "×" + tRow.modelData.height
                                                + (tRow.modelData.focused ? " · focused" : ""))
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        font.family: Theme.fontFamilyNum
                                        font.pixelSize: Theme.fs(9)
                                        color: Qt.alpha(Theme.fg, 0.48)
                                    }
                                }

                                Rectangle {
                                    visible: Recorder.mode === "window"
                                        || (Recorder.mode === "workspace" && tRow.modelData.active)
                                        || (Recorder.mode === "screen" && tRow.modelData.focused)
                                    implicitWidth: tagLbl.implicitWidth + 10
                                    implicitHeight: Math.max(18, tagLbl.implicitHeight + 4)
                                    radius: Theme.full(height)
                                    color: tRow.picked ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.2) : Theme.surfaceRecessed

                                    Text {
                                        id: tagLbl
                                        anchors.centerIn: parent
                                        text: Recorder.mode === "window" ? ("WS " + tRow.modelData.workspace)
                                            : Recorder.mode === "workspace" ? "active" : "focused"
                                        font.family: Theme.fontFamilyNum
                                        font.pixelSize: Theme.fs(9)
                                        color: tRow.picked ? Theme.accent : Qt.alpha(Theme.fg, 0.55)
                                    }
                                }
                            }
                        }
                    }
                }

                Item {
                    visible: root.rightTab === "clips"
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    Text {
                        anchors.centerIn: parent
                        visible: Recorder.recentClips.length === 0
                        horizontalAlignment: Text.AlignHCenter
                        text: "No recordings yet\n~/Videos/Recordings"
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                        color: Theme.fgFaint
                    }

                    ListView {
                        id: clipList
                        anchors.fill: parent
                        visible: Recorder.recentClips.length > 0
                        clip: true
                        spacing: 3
                        boundsBehavior: Flickable.StopAtBounds
                        model: Recorder.recentClips

                        delegate: Rectangle {
                            id: clipRow
                            required property var modelData
                            required property int index
                            readonly property bool sel: root.clipIdx === index
                            readonly property bool armed: Recorder.armedPath === modelData.path

                            width: ListView.view.width
                            height: 36
                            radius: Theme.r(8)
                            color: armed ? Qt.rgba(Theme.alert.r, Theme.alert.g, Theme.alert.b, 0.16)
                                : (clipHover.hovered || sel ? Theme.surfaceElevated : "transparent")
                            border.width: sel || armed ? Theme.bw(1) : 0
                            border.color: armed ? Theme.alert : Theme.accent

                            HoverHandler { id: clipHover }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.clipIdx = clipRow.index
                                    Recorder.openClip(clipRow.modelData.path)
                                }
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 6
                                spacing: 6

                                Column {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    Text {
                                        width: parent.width
                                        text: clipRow.modelData.name.replace(/^rec_/, "")
                                        textFormat: Text.PlainText
                                        elide: Text.ElideMiddle
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(11)
                                        font.weight: clipRow.sel ? Font.DemiBold : Font.Normal
                                        color: Theme.fg
                                    }
                                    Text {
                                        text: clipRow.modelData.size + " · " + clipRow.modelData.age + " ago"
                                        font.family: Theme.fontFamilyNum
                                        font.pixelSize: Theme.fs(9)
                                        color: Theme.fgFaint
                                    }
                                }

                                Row {
                                    visible: clipHover.hovered || clipRow.sel || clipRow.armed
                                    spacing: 4

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "󰓎"
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.iconSm
                                        color: opheliaMa.containsMouse ? Theme.primary : Theme.fgMuted
                                        MouseArea {
                                            id: opheliaMa
                                            anchors.fill: parent
                                            anchors.margins: -3
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Recorder.sendToOphelia(clipRow.modelData.path)
                                        }
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "󰆏"
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.iconSm
                                        color: copyMa.containsMouse ? Theme.accent : Theme.fgMuted
                                        MouseArea {
                                            id: copyMa
                                            anchors.fill: parent
                                            anchors.margins: -3
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                Recorder.copyFile(clipRow.modelData.path)
                                                root.flash("Copied file")
                                            }
                                        }
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: clipRow.armed ? "Del?" : "󰅖"
                                        font.family: clipRow.armed ? Theme.fontFamilyAlt : Theme.fontFamily
                                        font.pixelSize: clipRow.armed ? Theme.fs(10) : Theme.iconSm
                                        font.weight: clipRow.armed ? Font.DemiBold : Font.Normal
                                        color: clipRow.armed || delMa.containsMouse ? Theme.alert : Qt.alpha(Theme.fg, 0.55)
                                        MouseArea {
                                            id: delMa
                                            anchors.fill: parent
                                            anchors.margins: -3
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Recorder.armOrDelete(clipRow.modelData.path)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
