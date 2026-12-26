import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../services"

// The Record page of the focus notch: GPU-accelerated Screen, isolated Window, Workspace,
// and Region capture via `gpu-screen-recorder`, with an in-shell Hyprland target picker
// (zero-popup via `lumin-share-picker` XDPH handoff) and a recent clips browser.
Item {
    id: page

    required property var notch

    // Right pane view: "targets" (live monitors/windows/workspaces) or "clips" (recent recordings).
    property string rightTab: Recorder.mode === "region" ? "clips" : "targets"
    property int targetIdx: 0
    property int clipIdx: -1
    property string feedback: ""

    readonly property var currentTargets: Recorder.mode === "window" ? Recorder.windows
        : Recorder.mode === "workspace" ? Recorder.workspaces
        : Recorder.mode === "screen" ? Recorder.monitors
        : []

    onVisibleChanged: {
        if (visible) {
            rightTab = Recorder.mode === "region" ? "clips" : "targets"
            targetIdx = 0
            clipIdx = -1
            feedback = ""
        }
    }

    Connections {
        target: Recorder
        function onModeChanged() {
            page.targetIdx = 0
            page.rightTab = Recorder.mode === "region" ? "clips" : "targets"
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
        onTriggered: page.feedback = ""
    }

    // Keyboard controls for Record page:
    //   1/2/3/4 mode (Screen/Window/Workspace/Region), t toggle Targets/Clips,
    //   a sys audio, m mic, c cursor, f fps, q quality, e format, d delay, o folder,
    //   Space/r start or stop, j/k navigate target or clip, Enter record target or open clip,
    //   y/^y copy clip file, Y/^⇧Y copy clip path, l send clip to Luma, x×2 armed delete clip.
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
            Recorder.sendToLuma(activeClip.path)
            return true
        }
        if (plain && (k === Qt.Key_X || k === Qt.Key_Delete)) {
            Recorder.armOrDelete(activeClip.path)
            return true
        }
        return false
    }

    // Compact toggle chip styled via Lumin's tonal ladder (safe for Default & 16-bit skins).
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

    // ── Left Column: Capture Controls ──────────────────────────────────────
    ColumnLayout {
        id: leftCol
        x: 16
        y: 6
        width: 268
        height: page.height - 14
        spacing: 8

        // Segmented target mode bar: Screen (1) | Window (2) | Workspace (3) | Region (4)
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

        // Audio & cursor toggles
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

        // Encoding & delay controls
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

        // Tactile Record / Stop / Countdown primary button showing the exact active target
        Rectangle {
            id: recBtn
            readonly property bool noTarget: !Recorder.recording && !Recorder.countingDown
                && Recorder.mode === "window" && page.currentTargets.length === 0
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
                        running: Recorder.recording && page.visible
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

        // Status / error / hint footer
        Text {
            Layout.fillWidth: true
            text: Recorder.errorMsg !== "" ? Recorder.errorMsg
                : page.feedback !== "" ? page.feedback
                : "1-4 mode · t targets/clips · a/m audio · Space rec"
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontFamilyAlt
            font.pixelSize: Theme.fs(10)
            color: Recorder.errorMsg !== "" ? Theme.alert
                : page.feedback !== "" ? Theme.primary : Qt.alpha(Theme.fg, 0.42)
        }
    }

    // Subtle vertical divider between controls and right pane
    Rectangle {
        x: 296
        y: 8
        width: 1
        height: page.height - 20
        color: Theme.surfaceBorder
    }

    // ── Right Column: Live Target Picker | Recent Clips ────────────────────
    ColumnLayout {
        x: 308
        y: 6
        width: page.width - 324
        height: page.height - 14
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            spacing: 5

            OptPill {
                label: Recorder.mode === "window" ? ("Windows (" + Recorder.windows.length + ")")
                    : Recorder.mode === "workspace" ? ("Workspaces (" + Recorder.workspaces.length + ")")
                    : Recorder.mode === "screen" ? ("Monitors (" + Recorder.monitors.length + ")")
                    : "Region"
                active: page.rightTab === "targets"
                onTapped: { page.rightTab = "targets"; Sounds.play("slide") }
            }

            OptPill {
                label: "Clips" + (Recorder.recentClips.length > 0 ? (" (" + Recorder.recentClips.length + ")") : "")
                active: page.rightTab === "clips"
                onTapped: { page.rightTab = "clips"; Sounds.play("slide") }
            }

            Item { Layout.fillWidth: true }

            OptPill {
                visible: page.rightTab === "clips"
                glyph: "󰉋"
                label: ""
                onTapped: Recorder.openFolder()
            }
        }

        // Pane A: Live Hyprland Target Picker (Monitors / Windows / Workspaces)
        Item {
            visible: page.rightTab === "targets"
            Layout.fillWidth: true
            Layout.fillHeight: true

            Text {
                anchors.centerIn: parent
                visible: page.currentTargets.length === 0
                horizontalAlignment: Text.AlignHCenter
                text: Recorder.mode === "region"
                    ? "Press Space / Record\nto select a region with slurp"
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
                visible: page.currentTargets.length > 0
                clip: true
                spacing: 3
                boundsBehavior: Flickable.StopAtBounds
                model: page.currentTargets

                delegate: Rectangle {
                    id: tRow
                    required property var modelData
                    required property int index
                    readonly property bool picked: page.isTargetSelected(modelData)

                    width: ListView.view.width
                    height: 36
                    radius: Theme.r(8)
                    color: picked ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                        : (tHover.hovered ? Theme.surfaceElevated : "transparent")
                    border.width: picked ? Theme.bw(1) : 0
                    border.color: Theme.accent

                    HoverHandler { id: tHover }

                    // Single click selects target; double click starts recording it immediately.
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: page.selectTargetAt(tRow.index)
                        onDoubleClicked: {
                            page.selectTargetAt(tRow.index)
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

                        // Compact workspace / active tag on the right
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

        // Pane B: Recent Recordings Browser
        Item {
            visible: page.rightTab === "clips"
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
                    readonly property bool sel: page.clipIdx === index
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
                            page.clipIdx = clipRow.index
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
                                text: "󱜙"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.iconSm
                                color: lumaMa.containsMouse ? Theme.primary : Theme.fgMuted
                                MouseArea {
                                    id: lumaMa
                                    anchors.fill: parent
                                    anchors.margins: -3
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Recorder.sendToLuma(clipRow.modelData.path)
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
                                        page.flash("Copied file")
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

        Text {
            Layout.fillWidth: true
            text: page.rightTab === "targets"
                ? "j/k pick · ↵ or 2×click record · t clips"
                : "j/k pick · ↵ play · y copy · l Luma · x×2 del"
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontFamilyAlt
            font.pixelSize: Theme.fs(10)
            color: Theme.fgFaint
        }
    }
}
