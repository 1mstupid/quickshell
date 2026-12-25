import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Notifications
import Quickshell.Services.Pipewire
import Quickshell.Services.Mpris
import "../../services"
import "../../services/data"
import "../notch"
import "../bar/media"
import "../bar"

// The Home page of the focus notch: the now-playing card (player, sources and output),
// the day's notes and today's focus card. Its state and actions come from the notch, passed in as `notch`.
Item {
    id: page

    // the notch that owns the state and the actions this page shows
    required property var notch

    // what the media card shows: the player, the MPC queue, or the
    // outputs; back to the player whenever the Home page is left
    property string mediaView: "player"
    property int listIdx: 0
    property bool _queueSynced: false
    // Two-tap arm state for destructive `c` clear-all notifications shortcut.
    property bool clearArmed: false

    Timer {
        id: clearArmTimer
        interval: 3000
        onTriggered: page.clearArmed = false
    }

    function disarmClear() {
        clearArmed = false
        clearArmTimer.stop()
    }

    onVisibleChanged: {
        if (!visible) {
            mediaView = "player"
            disarmClear()
        }
    }
    onMediaViewChanged: {
        listIdx = 0
        _queueSynced = false
        disarmClear()
        if (mediaView === "queue")
            syncQueueSelection(true)
    }

    Connections {
        target: Notifications
        function onCountChanged() {
            if (Notifications.count === 0)
                page.disarmClear()
        }
    }

    // Keeps MpcQueue polling ONLY while the queue subview is on screen.
    Binding {
        target: MpcQueue
        property: "watching"
        value: page.visible && page.mediaView === "queue"
    }

    // Jumps selection to the currently playing track once queue data arrives,
    // and clamps selection safely when tracks are deleted.
    function syncQueueSelection(center) {
        const list = MpcQueue.tracks
        if (list.length === 0) {
            listIdx = 0
            return
        }
        if (!_queueSynced) {
            const cur = MpcQueue.currentIndex
            listIdx = cur >= 0 ? cur : 0
            _queueSynced = true
            Qt.callLater(() => queueList.positionViewAtIndex(listIdx, center ? ListView.Center : ListView.Contain))
            return
        }
        if (listIdx >= list.length)
            listIdx = list.length - 1
    }

    function revealQueueIdx(mode) {
        if (MpcQueue.tracks.length === 0)
            return
        Qt.callLater(() => queueList.positionViewAtIndex(listIdx, mode ?? ListView.Contain))
    }

    Connections {
        target: MpcQueue
        function onTracksChanged() {
            if (page.mediaView === "queue")
                page.syncQueueSelection(true)
        }
    }

    // the outputs, bound only while their list is on screen
    readonly property var sinks: Pipewire.nodes.values.filter(n => n.isSink && !n.isStream)

    // Leaves the sources/output subview (or cancels armed notification clear); returns false when idle on player view.
    function leaveSubView(): bool {
        if (clearArmed) {
            disarmClear()
            return true
        }
        if (mediaView === "player")
            return false
        mediaView = "player"
        return true
    }

    // Keyboard controls for Home page:
    //   player: Space play/pause, n/Right next, p/Left prev, Shift+. (>)/Shift+, (<) seek ±10s, q/s queue, o output, a add task, f focus next, c clear notifs
    //   queue:  j/k move, J/K reorder, g/G top/bottom, . current, Enter play, Space toggle, d/x remove, r/z/y modes, Backspace/Esc back
    //   output: j/k select, Enter/Space apply, h/l volume, Backspace/Esc back
    function handleKey(event): bool {
        const k = event.key
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0
        if (mediaView === "queue") {
            const list = MpcQueue.tracks
            if (k === Qt.Key_Down || k === Qt.Key_J) {
                if (list.length === 0) return true
                if (shift) {
                    const cur = list[listIdx]
                    if (cur && listIdx < list.length - 1 && MpcQueue.movePos(cur.pos, cur.pos + 1)) {
                        listIdx = listIdx + 1
                        Sounds.play("slide")
                        revealQueueIdx(ListView.Contain)
                    }
                } else {
                    listIdx = Math.min(list.length - 1, listIdx + 1)
                    revealQueueIdx(ListView.Contain)
                }
                return true
            }
            if (k === Qt.Key_Up || k === Qt.Key_K) {
                if (list.length === 0) return true
                if (shift) {
                    const cur = list[listIdx]
                    if (cur && listIdx > 0 && MpcQueue.movePos(cur.pos, cur.pos - 1)) {
                        listIdx = listIdx - 1
                        Sounds.play("slide")
                        revealQueueIdx(ListView.Contain)
                    }
                } else {
                    listIdx = Math.max(0, listIdx - 1)
                    revealQueueIdx(ListView.Contain)
                }
                return true
            }
            if (k === Qt.Key_Home || (k === Qt.Key_G && !shift)) {
                if (list.length > 0) {
                    listIdx = 0
                    revealQueueIdx(ListView.Beginning)
                }
                return true
            }
            if (k === Qt.Key_End || (k === Qt.Key_G && shift)) {
                if (list.length > 0) {
                    listIdx = list.length - 1
                    revealQueueIdx(ListView.End)
                }
                return true
            }
            if (k === Qt.Key_Period || k === Qt.Key_C) {
                const cur = MpcQueue.currentIndex
                if (cur >= 0) {
                    listIdx = cur
                    revealQueueIdx(ListView.Center)
                }
                return true
            }
            if ((k === Qt.Key_Return || k === Qt.Key_Enter) && list.length > 0) {
                const track = list[Math.max(0, Math.min(list.length - 1, listIdx))]
                if (track) {
                    Sounds.play("toggle")
                    MpcQueue.playPos(track.pos)
                }
                return true
            }
            if (k === Qt.Key_Space) {
                MpcQueue.togglePlay()
                return true
            }
            if ((k === Qt.Key_D || k === Qt.Key_X || k === Qt.Key_Delete) && list.length > 0) {
                const track = list[Math.max(0, Math.min(list.length - 1, listIdx))]
                if (track) {
                    Sounds.play("slide")
                    MpcQueue.removePos(track.pos)
                }
                return true
            }
            if (k === Qt.Key_R) { Sounds.play("toggle"); MpcQueue.toggleRepeat(); return true }
            if (k === Qt.Key_Z) { Sounds.play("toggle"); MpcQueue.toggleRandom(); return true }
            if (k === Qt.Key_Y) { Sounds.play("toggle"); MpcQueue.toggleSingle(); return true }
            if (k === Qt.Key_Backspace) { mediaView = "player"; return true }
            return false
        }
        if (mediaView === "output") {
            const list = sinks
            if (k === Qt.Key_Down || k === Qt.Key_J) {
                if (list.length > 0) listIdx = Math.min(list.length - 1, listIdx + 1)
                return true
            }
            if (k === Qt.Key_Up || k === Qt.Key_K) {
                if (list.length > 0) listIdx = Math.max(0, listIdx - 1)
                return true
            }
            if ((k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) && list.length > 0) {
                Pipewire.preferredDefaultAudioSink = list[Math.max(0, Math.min(list.length - 1, listIdx))]
                return true
            }
            if ((k === Qt.Key_Left || k === Qt.Key_H) && Volume.audio) {
                Sounds.play("slide")
                Volume.audio.volume = Math.max(0, Volume.audio.volume - 0.05)
                return true
            }
            if ((k === Qt.Key_Right || k === Qt.Key_L) && Volume.audio) {
                Sounds.play("slide")
                Volume.audio.volume = Math.min(1, Volume.audio.volume + 0.05)
                return true
            }
            if (k === Qt.Key_Backspace) { mediaView = "player"; return true }
            return false
        }

        // Main player view
        if (k === Qt.Key_C && Notifications.count > 0) {
            if (clearArmed) {
                disarmClear()
                Sounds.play("close")
                Notifications.clearAll()
            } else {
                clearArmed = true
                clearArmTimer.restart()
                Sounds.play("slide")
            }
            return true
        }
        if (clearArmed)
            disarmClear()

        if (k === Qt.Key_Space && (media.player?.canTogglePlaying ?? false)) {
            media.player.togglePlaying()
            return true
        }
        // Shift+. (>) advances 10s, Shift+, (<) backtracks 10s (handles both symbol keys and shifted period/comma).
        if (k === Qt.Key_Greater || (shift && k === Qt.Key_Period)) {
            if (media.seekBy(10))
                Sounds.play("slide")
            return true
        }
        if (k === Qt.Key_Less || (shift && k === Qt.Key_Comma)) {
            if (media.seekBy(-10))
                Sounds.play("slide")
            return true
        }
        if ((k === Qt.Key_N || k === Qt.Key_Right) && (media.player?.canGoNext ?? false)) {
            media.player.next()
            return true
        }
        if ((k === Qt.Key_P || k === Qt.Key_Left) && (media.player?.canGoPrevious ?? false)) {
            media.player.previous()
            return true
        }
        if (k === Qt.Key_Q || k === Qt.Key_S) { mediaView = "queue"; return true }
        if (k === Qt.Key_O) { mediaView = "output"; return true }
        if (k === Qt.Key_A) {
            FocusNotchState.setPage("day")
            Qt.callLater(() => notch.focusDayInput())
            return true
        }
        if (k === Qt.Key_F && !notch.focusOn && notch.nextRow !== null) {
            Sounds.play("toggle")
            notch.focusRow(notch.nextRow)
            return true
        }
        return false
    }

    // now playing, laid out like the reference: art and title on top, the
    // progress under them, the transport centred at the bottom
    Item {
        id: mediaCard
        x: 12
        width: page.width - 36 - 200
        height: parent.height - 12

        // the same MPRIS state the bar's media wave reads; poll position only while Home is shown
        MediaState { id: media; active: page.visible }

        Row {
            id: mediaTop
            visible: page.mediaView === "player"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 14

            Rectangle {
                id: art
                width: 64
                height: 64
                radius: Theme.r(10)
                color: Qt.alpha(Theme.fg, 0.08)

                // rounding by mask, since clip only cuts square corners
                Item {
                    id: artMask
                    anchors.fill: parent
                    visible: false
                    layer.enabled: true
                    Rectangle { anchors.fill: parent; radius: art.radius; color: "white" }
                }
                Image {
                    anchors.fill: parent
                    source: media.player?.trackArtUrl ?? ""
                    fillMode: Image.PreserveAspectCrop
                    visible: status === Image.Ready
                    layer.enabled: true
                    layer.effect: MultiEffect {
                        maskEnabled: true
                        maskSource: artMask
                    }
                }
                Text {
                    anchors.centerIn: parent
                    visible: !media.present
                    text: "󰝚"
                    color: Qt.alpha(Theme.fg, 0.3)
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(24)
                }
            }

            Column {
                // leaves room on the right for the bars
                width: mediaTop.width - 64 - mediaTop.spacing - 24
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                Text {
                    width: parent.width
                    text: media.present ? (media.player?.trackTitle ?? "") : "Nothing playing"
                    color: media.present ? Theme.fg : Qt.alpha(Theme.fg, 0.5)
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(15)
                    font.weight: media.present ? Font.DemiBold : Font.Normal
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    visible: media.present
                    text: media.artistText
                    color: Qt.alpha(Theme.fg, 0.6)
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                    elide: Text.ElideRight
                }
            }
        }

        // fades out while the sources or output view is on, as the card's content does not
        EqBars {
            anchors.right: mediaTop.right
            anchors.verticalCenter: mediaTop.verticalCenter
            opacity: media.present && page.mediaView === "player" ? 1 : 0
            visible: opacity > 0
            playing: media.playing

            Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutQuad } }
        }

        // elapsed, a thin track, and the time left
        Item {
            id: progress
            visible: page.mediaView === "player"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: mediaTop.bottom
            anchors.leftMargin: 14
            anchors.rightMargin: 14
            anchors.topMargin: 18
            height: 14

            // while dragging the track shows the scrubbed spot; it seeks on release
            property bool scrubbing: false
            property real scrubFrac: 0
            readonly property real shownPos: scrubbing ? scrubFrac * media.len : media.pos
            readonly property real shownFrac: media.timed ? Math.min(1, shownPos / media.len) : 0

            Text {
                id: elapsed
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: media.present ? media.fmt(progress.shownPos) : ""
                color: Qt.alpha(Theme.fg, 0.6)
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(11)
                font.features: ({ "tnum": 1 })
            }
            Text {
                id: remaining
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                visible: media.timed
                text: media.timed ? "-" + media.fmt(media.len - progress.shownPos) : ""
                color: Qt.alpha(Theme.fg, 0.6)
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(11)
                font.features: ({ "tnum": 1 })
            }
            Rectangle {
                anchors.left: elapsed.right
                anchors.right: remaining.left
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                height: 4
                radius: Theme.r(2)
                color: Qt.alpha(Theme.fg, 0.15)

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    radius: parent.radius
                    color: Theme.fg
                    width: parent.width * progress.shownFrac
                }

                // the hit area runs a few pixels past the 4 px track, so it is easy to grab
                MouseArea {
                    id: seekArea
                    anchors.fill: parent
                    anchors.margins: -8
                    enabled: media.timed && (media.player?.canSeek ?? false)
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor

                    function fracAt(mx) {
                        const x = mapToItem(parent, mx, 0).x
                        return Math.max(0, Math.min(1, x / parent.width))
                    }
                    onPressed: mouse => {
                        progress.scrubFrac = fracAt(mouse.x)
                        progress.scrubbing = true
                    }
                    onPositionChanged: mouse => {
                        if (progress.scrubbing)
                            progress.scrubFrac = fracAt(mouse.x)
                    }
                    onReleased: {
                        media.seek(progress.scrubFrac)
                        progress.scrubbing = false
                    }
                    onCanceled: progress.scrubbing = false
                }
            }
        }

        // previous, play or pause, next: fixed cells, so the three share one centre line
        Row {
            visible: page.mediaView === "player"
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: progress.bottom
            anchors.topMargin: 12
            spacing: 10

            component Transport: Item {
                id: cell
                property string glyph: ""
                property bool allowed: true
                property int glyphSize: 24
                signal tapped()

                width: 40
                height: 40

                Accessible.role: Accessible.Button
                // a button that does nothing now gets no hint
                Accessible.ignored: !allowed

                Text {
                    anchors.centerIn: parent
                    text: cell.glyph
                    color: !cell.allowed ? Qt.alpha(Theme.fg, 0.25)
                         : ma.containsMouse ? Theme.accent : Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: cell.glyphSize
                }
                MouseArea {
                    id: ma
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (cell.allowed) cell.tapped()
                }
            }

            // MPC queue on the left, output on the right
            Transport {
                glyph: "≡"
                Accessible.name: "MPC queue"
                glyphSize: 18
                onTapped: page.mediaView = "queue"
            }
            Transport {
                glyph: "󰑟"
                Accessible.name: "Previous"
                allowed: media.player?.canGoPrevious ?? false
                onTapped: media.player.previous()
            }
            Transport {
                glyph: media.playing ? "󰏤" : "󰐊"
                Accessible.name: "Play or pause"
                glyphSize: 32
                allowed: media.player?.canTogglePlaying ?? false
                onTapped: media.player.togglePlaying()
            }
            Transport {
                glyph: "󰈑"
                Accessible.name: "Next"
                allowed: media.player?.canGoNext ?? false
                onTapped: media.player.next()
            }
            Transport {
                glyph: "󰕾"
                Accessible.name: "Output"
                glyphSize: 18
                onTapped: page.mediaView = "output"
            }
        }
    }

    // ── MPC Queue Visualizer: shows the MPD playlist with keyboard navigation,
    //    live playing bars, track reorder (J/K), delete (d), and mode toggles (r/z/y) ──
    Item {
        id: queueView
        visible: page.mediaView === "queue"
        x: mediaCard.x
        y: mediaCard.y
        width: mediaCard.width
        height: mediaCard.height

        Item {
            id: queueHeader
            x: 14
            y: 10
            width: parent.width - 28
            height: Math.max(queueBack.implicitHeight, modeRow.implicitHeight)

            Row {
                id: queueBack
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "‹  Queue"
                    color: backQueue.containsMouse ? Theme.accent : Theme.fg
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(13)
                    font.weight: Font.DemiBold

                    Accessible.role: Accessible.Button
                    Accessible.name: "Back to the player"

                    MouseArea {
                        id: backQueue
                        anchors.fill: parent
                        anchors.margins: -6
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: page.mediaView = "player"
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: MpcQueue.tracks.length > 0
                    text: MpcQueue.currentPos > 0
                        ? (MpcQueue.currentPos + "/" + MpcQueue.tracks.length)
                        : String(MpcQueue.tracks.length)
                    color: Qt.alpha(Theme.fg, 0.45)
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(11)
                }
            }

            // Playback mode toggles: Repeat (r), Random (z), Single (y)
            Row {
                id: modeRow
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                component ModePill: Rectangle {
                    id: mp
                    property string glyph: ""
                    property bool on: false
                    signal tapped()

                    implicitWidth: Math.max(22, mpIcon.implicitWidth + 8)
                    implicitHeight: Math.max(20, mpIcon.implicitHeight + 4)
                    radius: Theme.r(6)
                    color: on ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                        : (mpMa.containsMouse ? Qt.alpha(Theme.fg, 0.08) : "transparent")

                    Text {
                        id: mpIcon
                        anchors.centerIn: parent
                        text: mp.glyph
                        color: mp.on ? Theme.accent : Qt.alpha(Theme.fg, 0.4)
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconSm
                    }

                    MouseArea {
                        id: mpMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mp.tapped()
                    }
                }

                ModePill { glyph: "󰑖"; on: MpcQueue.repeat; onTapped: { Sounds.play("toggle"); MpcQueue.toggleRepeat() } }
                ModePill { glyph: "󰒟"; on: MpcQueue.random; onTapped: { Sounds.play("toggle"); MpcQueue.toggleRandom() } }
                ModePill { glyph: "󰑘"; on: MpcQueue.single; onTapped: { Sounds.play("toggle"); MpcQueue.toggleSingle() } }
            }
        }

        ListView {
            id: queueList
            x: 14
            y: queueHeader.y + queueHeader.height + 8
            width: parent.width - 28
            height: parent.height - y - queueHint.height - 10
            clip: true
            spacing: 2
            boundsBehavior: Flickable.StopAtBounds
            model: MpcQueue.tracks

            Text {
                anchors.centerIn: parent
                visible: parent.count === 0
                text: MpcQueue.error !== "" ? MpcQueue.error
                    : MpcQueue.loaded ? "Queue is empty" : "Loading queue…"
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
            }

            delegate: Rectangle {
                id: trackRow
                required property var modelData
                required property int index
                readonly property bool current: MpcQueue.currentPos === modelData.pos
                readonly property bool selected: page.mediaView === "queue" && page.listIdx === index

                width: ListView.view.width
                height: Math.max(38, trackTextCol.implicitHeight + 10)
                radius: Theme.r(8)
                color: current ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                     : trackMouse.containsMouse || selected ? Qt.alpha(Theme.fg, 0.06) : "transparent"
                border.width: selected ? Theme.bw(1) : 0
                border.color: Theme.accent
                Accessible.role: Accessible.Button
                Accessible.name: modelData.title
                Accessible.ignored: y + height / 2 < queueList.contentY
                    || y + height / 2 > queueList.contentY + queueList.height

                // Left indicator: live EqBars on currently playing track, pause glyph if paused, else position #
                Item {
                    id: posSlot
                    anchors.left: parent.left
                    anchors.leftMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    width: 22
                    height: 18

                    EqBars {
                        anchors.centerIn: parent
                        visible: trackRow.current && MpcQueue.playing
                        playing: true
                        scale: 0.72
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: trackRow.current && !MpcQueue.playing
                        text: MpcQueue.state === "paused" ? "󰏤" : "󰐊"
                        color: Theme.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconSm
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: !trackRow.current
                        text: String(trackRow.modelData.pos)
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10)
                    }
                }

                Column {
                    id: trackTextCol
                    anchors.left: posSlot.right
                    anchors.right: trackDur.left
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 1

                    Text {
                        width: parent.width
                        text: trackRow.modelData.title
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: trackRow.current ? Theme.accent : Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                        font.weight: trackRow.current ? Font.DemiBold : Font.Normal
                    }
                    Text {
                        width: parent.width
                        visible: trackRow.modelData.artist !== ""
                        text: trackRow.modelData.artist
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(10)
                    }
                }

                Text {
                    id: trackDur
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: trackRow.modelData.duration
                    color: trackRow.current ? Theme.fgMuted : Theme.fgFaint
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(10)
                }

                MouseArea {
                    id: trackMouse
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: mouse => {
                        page.listIdx = trackRow.index
                        if (mouse.button === Qt.RightButton) {
                            Sounds.play("slide")
                            MpcQueue.removePos(trackRow.modelData.pos)
                        } else {
                            Sounds.play("toggle")
                            MpcQueue.playPos(trackRow.modelData.pos)
                        }
                    }
                }
            }
        }

        Text {
            id: queueHint
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: 14
            anchors.rightMargin: 14
            anchors.bottomMargin: 4
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: "↵ play · J/K move · d del · . now · r/z/y"
            color: Theme.fgFaint
            font.family: Theme.fontFamilyAlt
            font.pixelSize: Theme.fs(10)
        }
    }

    // ── Output: the audio sinks, and the volume of the default one ──
    Item {
        id: outputView
        visible: page.mediaView === "output"
        x: mediaCard.x
        y: mediaCard.y
        width: mediaCard.width
        height: mediaCard.height

        // bound only while the list is shown, so the sinks report their names
        PwObjectTracker {
            objects: outputView.visible ? page.sinks : []
        }

        Text {
            id: outputBack
            x: 14
            y: 12
            text: "‹  Output"
            color: backOutput.containsMouse ? Theme.accent : Theme.fg
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(13)
            font.weight: Font.DemiBold

            Accessible.role: Accessible.Button
            Accessible.name: "Back to the player"

            MouseArea {
                id: backOutput
                anchors.fill: parent
                anchors.margins: -6
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: page.mediaView = "player"
            }
        }

        Column {
            id: sinkList
            x: 14
            y: outputBack.y + outputBack.height + 10
            width: outputView.width - 28
            spacing: 2

            Repeater {
                model: page.sinks

                Rectangle {
                    id: sinkRow
                    required property var modelData
                    required property int index
                    readonly property bool current: Pipewire.defaultAudioSink === modelData
                    readonly property bool selected: page.mediaView === "output" && page.listIdx === index

                    width: sinkList.width
                    height: 32
                    radius: Theme.r(8)
                    color: sinkMouse.containsMouse || selected ? Qt.alpha(Theme.fg, 0.06) : "transparent"
                    border.width: selected ? Theme.bw(1) : 0
                    border.color: Theme.accent
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.description || modelData.name

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 12
                        anchors.right: sinkCheck.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: sinkRow.modelData.description || sinkRow.modelData.name
                        elide: Text.ElideRight
                        color: sinkRow.current ? Theme.fg : Qt.alpha(Theme.fg, 0.7)
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(13)
                        font.weight: sinkRow.current ? Font.DemiBold : Font.Normal
                    }
                    Text {
                        id: sinkCheck
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: sinkRow.current ? "✓" : ""
                        color: Theme.accent
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(13)
                    }

                    MouseArea {
                        id: sinkMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Pipewire.preferredDefaultAudioSink = sinkRow.modelData
                    }
                }
            }
        }

        // the default output's volume, under the list
        Item {
            id: volumeRow
            x: 14
            width: outputView.width - 28
            height: 20
            y: outputView.height - height - 14
            visible: Volume.audio !== null

            Text {
                id: volIcon
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: "󰕾"
                color: Qt.alpha(Theme.fg, 0.6)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconMd
            }
            Rectangle {
                id: volTrack
                anchors.left: volIcon.right
                anchors.leftMargin: 10
                anchors.right: volReadout.left
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                height: 4
                radius: Theme.r(2)
                color: Qt.alpha(Theme.fg, 0.12)

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: parent.width * Math.max(0, Math.min(1, Volume.audio ? Volume.audio.volume : 0))
                    radius: parent.radius
                    color: Theme.accent
                }
                // taller than the track, so it is easy to hit
                MouseArea {
                    anchors.fill: parent
                    anchors.topMargin: -8
                    anchors.bottomMargin: -8
                    cursorShape: Qt.PointingHandCursor
                    function set(x) {
                        if (Volume.audio)
                            Volume.audio.volume = Math.max(0, Math.min(1, x / width))
                    }
                    onPressed: m => set(m.x)
                    onPositionChanged: m => { if (pressed) set(m.x) }
                }
            }
            Text {
                id: volReadout
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 28
                horizontalAlignment: Text.AlignRight
                text: Volume.volume.toString()
                color: Qt.alpha(Theme.fg, 0.6)
                font.family: Theme.fontFamilyAlt
                font.pixelSize: Theme.fs(11)
            }
        }
    }

    // a thin line between the player and the day, as in the reference
    Rectangle {
        x: mediaCard.x + mediaCard.width + 6
        y: 6
        width: 1
        height: parent.height - 24
        color: Qt.alpha(Theme.fg, 0.1)
    }

    // the day: the date, what is on now (or nearest) and the next task after today
    Column {
        id: dayColumn
        x: mediaCard.x + mediaCard.width + 18
        width: 194
        spacing: 8

        // the date, top left: the weekday small in red, the date large, and a
        // button that jumps to the Day page with the add box ready
        Item {
            width: parent.width
            height: dateText.height

            Column {
                id: dateText

                Text {
                    text: Qt.formatDate(Todo.toDate(Todo.today), "dddd").toUpperCase()
                    color: Theme.red
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1
                }
                Text {
                    text: Qt.formatDate(Todo.toDate(Todo.today), "d MMM")
                    color: Theme.fg
                    font.family: Theme.fontFamilyDisplay
                    font.pixelSize: Theme.fs(22)
                    font.weight: Font.DemiBold
                }
            }
            Rectangle {
                anchors.right: parent.right
                anchors.top: parent.top
                width: 26
                height: 26
                radius: Theme.r(8)
                color: plusMouse.containsMouse ? Qt.alpha(Theme.fg, 0.2) : Qt.alpha(Theme.fg, 0.1)
                Behavior on color { ColorAnimation { duration: 120 } }
                Accessible.role: Accessible.Button
                Accessible.name: "Add a task"

                Text {
                    anchors.centerIn: parent
                    text: "󰐕"
                    color: Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.iconSm
                }
                MouseArea {
                    id: plusMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        FocusNotchState.setPage("day")
                        // the Day page is not visible yet, so focus waits a tick
                        Qt.callLater(() => notch.focusDayInput())
                    }
                }
            }
        }

        // this week, Monday first: today is filled and a dot marks a day with an open task
        Row {
            id: weekStrip
            width: parent.width
            height: 32

            // the seven dates, from this week's Monday; today moves them at midnight
            readonly property var days: {
                const mon = Todo.addDays(Todo.today, -((Todo.toDate(Todo.today).getDay() + 6) % 7))
                const out = []
                for (let i = 0; i < 7; i++)
                    out.push(Todo.addDays(mon, i))
                return out
            }

            Repeater {
                model: weekStrip.days

                Item {
                    id: dayChip
                    required property string modelData
                    required property int index
                    readonly property bool isToday: modelData === Todo.today
                    readonly property bool busy: Todo.items.some(t => t.due === modelData && !t.done)

                    width: weekStrip.width / 7
                    height: weekStrip.height

                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 1
                        radius: Theme.r(8)
                        color: dayChip.isToday ? Qt.alpha(Theme.accent, 0.18) : "transparent"
                    }
                    Column {
                        anchors.centerIn: parent
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: ["M", "T", "W", "T", "F", "S", "S"][dayChip.index]
                            color: Qt.alpha(Theme.fg, 0.5)
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(9)
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: Todo.toDate(dayChip.modelData).getDate()
                            color: dayChip.isToday ? Theme.accent : Theme.fg
                            font.family: Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(12)
                            font.weight: dayChip.isToday ? Font.DemiBold : Font.Normal
                        }
                    }
                    Rectangle {
                        visible: dayChip.busy
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 1
                        width: 3
                        height: 3
                        radius: Theme.r(2)
                        color: dayChip.isToday ? Theme.accent : Qt.alpha(Theme.fg, 0.5)
                    }
                }
            }
        }

        // today: what is nearest, with a button that puts it in focus
        Rectangle {
            width: parent.width
            height: 50
            radius: Theme.r(10)
            color: Qt.alpha(Theme.fg, 0.06)

            Row {
                anchors.fill: parent
                anchors.margins: 10
                spacing: 10

                Rectangle {
                    id: dayTile
                    anchors.verticalCenter: parent.verticalCenter
                    width: 30
                    height: 30
                    radius: Theme.r(8)
                    color: Qt.alpha(Theme.accent, 0.18)

                    Text {
                        anchors.centerIn: parent
                        text: "󰃭"
                        color: Theme.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconMd
                    }
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - dayTile.width - parent.spacing
                           - (todayFocus.visible ? todayFocus.width + parent.spacing : 0)
                    spacing: 1

                    Text {
                        width: parent.width
                        text: notch.nextRow !== null ? notch.nextRow.title : "You're clear for today"
                        color: Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        text: notch.nextRow !== null ? notch.whenText(notch.nextRow) : "Enjoy your free time"
                        color: Qt.alpha(Theme.fg, 0.6)
                        font.family: notch.nextRow !== null ? Theme.fontFamilyNum : Theme.fontFamilySans
                        font.pixelSize: Theme.fs(10)
                        elide: Text.ElideRight
                    }
                }
                IconButton {
                    id: todayFocus
                    anchors.verticalCenter: parent.verticalCenter
                    width: 28
                    height: 28
                    visible: !notch.focusOn && notch.nextRow !== null
                    glyph: "󰐊"
                    main: true
                    Accessible.name: "Focus"
                    onClicked: notch.focusRow(notch.nextRow)
                }
            }
        }

        // notifications, newest first, in the room the day leaves; they scroll
        // when there are more. Clear sits in the label row.
        Item {
            width: parent.width
            height: noteLabel.height

            Text {
                id: noteLabel
                text: "Notifications"
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10)
            }
            Text {
                visible: Notifications.count > 0
                anchors.right: parent.right
                text: page.clearArmed ? "Clear all? (c)" : "Clear"
                color: page.clearArmed ? Theme.alert : Qt.alpha(Theme.fg, clearHit.containsMouse ? 0.9 : 0.65)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10)
                font.weight: page.clearArmed ? Font.DemiBold : Font.Normal

                Accessible.role: Accessible.Button
                Accessible.name: page.clearArmed ? "Confirm clear all notifications" : "Clear notifications"

                MouseArea {
                    id: clearHit
                    anchors.fill: parent
                    anchors.margins: -4
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        page.disarmClear()
                        Notifications.clearAll()
                    }
                }
            }
        }
        Text {
            visible: Notifications.count === 0
            text: "Nothing new"
            color: Qt.alpha(Theme.fg, 0.4)
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(12)
        }
        Flickable {
            id: noteList
            visible: Notifications.count > 0
            width: parent.width
            // down to the panel's bottom margin
            height: Math.max(0, page.height - 12 - dayColumn.y - y)
            contentWidth: width
            contentHeight: noteStack.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: noteStack
                width: noteList.width
                spacing: 4

                Repeater {
                    model: Notifications.notifications.values.slice().reverse()

                    Rectangle {
                        id: note

                        required property var modelData

                        width: noteStack.width
                        height: 36
                        radius: Theme.r(10)
                        color: Qt.alpha(Theme.fg, 0.06)

                        HoverHandler { id: noteHover }

                        // the bar is red for critical, the accent otherwise
                        Rectangle {
                            x: 8
                            anchors.verticalCenter: parent.verticalCenter
                            width: 3
                            height: 20
                            radius: Theme.r(2)
                            color: note.modelData.urgency === NotificationUrgency.Critical
                                ? Theme.red : Theme.accent
                        }
                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: 20
                            anchors.rightMargin: 34
                            spacing: 1

                            Text {
                                width: parent.width
                                text: note.modelData.summary
                                color: Theme.fg
                                textFormat: Text.PlainText
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(12)
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                            Text {
                                width: parent.width
                                // one line: the body if there is one, else the sender
                                text: note.modelData.body !== ""
                                    ? note.modelData.body.replace(/\s+/g, " ")
                                    : note.modelData.appName
                                color: Qt.alpha(Theme.fg, 0.6)
                                textFormat: Text.PlainText
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                                elide: Text.ElideRight
                            }
                        }
                        // the time, swapped for a dismiss while the pointer is here;
                        // no hoverEnabled, so the HoverHandler keeps the hover
                        Text {
                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            text: noteHover.hovered ? "󰅖" : Notifications.timeOf(note.modelData)
                            color: Qt.alpha(Theme.fg, noteHover.hovered ? 0.7 : 0.4)
                            font.family: noteHover.hovered ? Theme.fontFamily : Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(noteHover.hovered ? 13 : 10)

                            Accessible.role: Accessible.Button
                            Accessible.name: "Dismiss " + note.modelData.summary
                            // not for a note scrolled out of the list
                            Accessible.ignored: note.y + note.height / 2 < noteList.contentY
                                || note.y + note.height / 2 > noteList.contentY + noteList.height

                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -6
                                cursorShape: Qt.PointingHandCursor
                                onClicked: note.modelData.dismiss()
                            }
                        }
                    }
                }
            }
        }
    }
}
