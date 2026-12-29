import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"
import "../bar/media"
import "../wallpaper/Fuzzy.js" as Fuzzy

// Standalone MPD Music Crate & Library panel (`qs ipc call music toggle`), positioned via
// `UserSettings.musicPos` (default: "right"). Adapts cleanly across vertical (`left`/`right`),
// horizontal (`top`/`bottom`), and `center` placements using one unified component:
//   - Crate: visual "slot machine" cover-art roll (`r` re-rolls fresh forgotten tracks!)
//   - Folders: MPD folders + saved playlists
//   - Artists: visual artist cards -> artist tracks
//   - Queue: live MPD queue synced with MpcQueue (reorder `J`/`K`, delete `x`, jump `.`)
//   - Bottom docked Now Playing + wavy scrubber + transport controls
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
    WlrLayershell.namespace: "quickshell-music"
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "music"
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // ── Responsive Orientation Geometry (vertical / horizontal / center) ───
    readonly property int screenW: root.width > 0 ? root.width : (root.screen ? root.screen.width : 1920)
    readonly property int screenH: root.height > 0 ? root.height : (root.screen ? root.screen.height : 1080)
    readonly property string pos: UserSettings.musicPos
    readonly property bool isVertical: pos === "left" || pos === "right"
    readonly property bool isHorizontal: pos === "top" || pos === "bottom"

    readonly property real panelW: isVertical
        ? Math.min(screenW - 24, 396)
        : isHorizontal
            ? Math.min(screenW - 24, Math.max(700, Math.round(screenW * 0.64)))
            : Math.min(screenW - 32, 650)

    readonly property real panelH: isVertical
        ? Math.min(820, Math.max(540, Math.round(screenH * 0.82)))
        : isHorizontal
            ? Math.min(360, Math.max(300, Math.round(screenH * 0.36)))
            : Math.min(screenH - 48, 560)

    readonly property int gridCols: isVertical ? 2 : isHorizontal ? Math.max(4, Math.floor((panelW - 28) / 146)) : 4

    property real t: 0

    // ── View & Selection State ─────────────────────────────────────────────
    // "crate" | "folders" | "artists" | "queue"
    property string activeTab: "crate"
    readonly property var tabs: [
        { key: "crate", label: "Crate", glyph: "󰐾" },
        { key: "folders", label: "Folders", glyph: "󰉋" },
        { key: "artists", label: "Artists", glyph: "󰠃" },
        { key: "queue", label: "Queue", glyph: "󰲸" }
    ]

    property bool gridMode: pos !== "top" && pos !== "bottom"
    onPosChanged: gridMode = (pos !== "top" && pos !== "bottom")
    readonly property bool effectiveListMode: (activeTab === "queue" && selectedAlbum === "") || !gridMode
    property string searchQuery: ""
    property string folderPath: ""          // "" = root (playlists + top-level dirs)
    property string selectedArtist: ""      // "" = artist list, non-empty = tracks by artist
    property string selectedAlbum: ""       // non-empty = drill-in album view (Backspace/Esc returns)
    property string selectedAlbumArtist: ""
    property string selectedAlbumFolder: ""
    property int _preAlbumIndex: 0
    property int focusedIndex: 0

    // Multi-track selection (URIs) for marking multiple songs across Crate rolls / folders
    property var selectedUris: []
    property var selectedMap: ({})

    // Two-tap arming for Clear Queue (`Shift+X`)
    property bool clearQueueArmed: false
    Timer {
        id: clearQueueTimer
        interval: 3000
        onTriggered: root.clearQueueArmed = false
    }

    // Inline status toast inside sub-bar
    property string statusText: ""
    Timer {
        id: statusTimer
        interval: 2200
        onTriggered: root.statusText = ""
    }
    function showStatus(msg) {
        statusText = msg
        statusTimer.restart()
    }

    // Subtle tactile slot-machine pulse when `r` rolls a fresh Crate
    property real rollFade: 1.0
    SequentialAnimation {
        id: rollAnim
        NumberAnimation { target: root; property: "rollFade"; to: 0.45; duration: 75; easing.type: Easing.OutQuad }
        NumberAnimation { target: root; property: "rollFade"; to: 1.0; duration: 150; easing.type: Easing.OutCubic }
    }

    // Keep MpcQueue live while MusicPanel is open
    Binding {
        target: MpcQueue
        property: "watching"
        value: root.visible
    }

    // Live MPRIS now-playing state for the bottom bar & wavy scrubber
    MediaState {
        id: media
        active: root.visible
    }

    readonly property var currentQueueTrack: (MpcQueue.currentIndex >= 0 && MpcQueue.currentIndex < MpcQueue.tracks.length)
        ? MpcQueue.tracks[MpcQueue.currentIndex] : null
    readonly property string currentFile: currentQueueTrack ? currentQueueTrack.file : ""

    // ── Derived View Models ────────────────────────────────────────────────
    readonly property var folderItems: {
        const lib = MusicService.library || []
        const prefix = folderPath !== "" ? (folderPath + "/") : ""
        const dirCounts = {}
        const dirRep = {}
        const directTracks = []

        for (let i = 0; i < lib.length; i++) {
            const tr = lib[i]
            const f = tr.file || ""
            if (prefix !== "" && f.indexOf(prefix) !== 0)
                continue
            const rel = prefix !== "" ? f.slice(prefix.length) : f
            const slash = rel.indexOf("/")
            if (slash < 0) {
                directTracks.push(tr)
            } else {
                const sub = rel.slice(0, slash)
                const subPath = prefix + sub
                dirCounts[subPath] = (dirCounts[subPath] || 0) + 1
                if (!dirRep[subPath])
                    dirRep[subPath] = tr.file
            }
        }

        const out = []
        // At root, show saved MPD playlists first
        if (folderPath === "") {
            for (const pl of (MusicService.playlists || [])) {
                out.push({
                    kind: "playlist",
                    id: "pl:" + pl,
                    title: pl,
                    subtitle: "Playlist",
                    duration: "",
                    artUri: "",
                    badgeText: "List",
                    file: "",
                    playlistName: pl
                })
            }
        }
        const dirKeys = Object.keys(dirCounts).sort((a, b) => a.toLowerCase().localeCompare(b.toLowerCase()))
        for (const dp of dirKeys) {
            const name = dp.slice(dp.lastIndexOf("/") + 1)
            const c = dirCounts[dp]
            out.push({
                kind: "folder",
                id: "dir:" + dp,
                title: name,
                subtitle: c + (c === 1 ? " track" : " tracks"),
                duration: "",
                artUri: dirRep[dp] || "",
                badgeText: String(c),
                file: "",
                dirPath: dp
            })
        }
        directTracks.sort((a, b) => a.title.toLowerCase().localeCompare(b.title.toLowerCase()))
        for (const tr of directTracks) {
            out.push({
                kind: "track",
                id: "tr:" + tr.file,
                title: tr.title,
                subtitle: tr.artist || tr.album || "",
                duration: tr.duration || "",
                artUri: tr.file,
                badgeText: "",
                file: tr.file
            })
        }
        return out
    }

    readonly property var artistItems: {
        const lib = MusicService.library || []
        if (selectedArtist !== "") {
            const want = selectedArtist.toLowerCase()
            return lib.filter(t => (t.artist || "Unknown Artist").toLowerCase() === want)
                .sort((a, b) => a.title.toLowerCase().localeCompare(b.title.toLowerCase()))
                .map(tr => ({
                    kind: "track",
                    id: "tr:" + tr.file,
                    title: tr.title,
                    subtitle: tr.album || tr.artist || "",
                    duration: tr.duration || "",
                    artUri: tr.file,
                    badgeText: "",
                    file: tr.file
                }))
        }
        const map = {}
        const rep = {}
        const display = {}
        for (let i = 0; i < lib.length; i++) {
            const tr = lib[i]
            const name = tr.artist && tr.artist !== "" ? tr.artist : "Unknown Artist"
            const key = name.toLowerCase()
            map[key] = (map[key] || 0) + 1
            if (!display[key]) {
                display[key] = name
                rep[key] = tr.file
            }
        }
        return Object.keys(map)
            .sort((a, b) => (map[b] - map[a]) || a.localeCompare(b))
            .map(k => ({
                kind: "artist",
                id: "ar:" + k,
                title: display[k],
                subtitle: map[k] + (map[k] === 1 ? " track" : " tracks"),
                duration: "",
                artUri: rep[k] || "",
                badgeText: String(map[k]),
                file: "",
                artistName: display[k]
            }))
    }

    readonly property var albumItems: {
        if (selectedAlbum === "")
            return []
        const lib = MusicService.library || []
        const wantAlb = selectedAlbum.toLowerCase()
        let matches = lib.filter(t => (t.album || "").trim().toLowerCase() === wantAlb)
        if (matches.length > 1 && selectedAlbumFolder !== "") {
            const folders = {}
            for (let i = 0; i < matches.length; i++)
                folders[matches[i].folder || ""] = true
            if (Object.keys(folders).length > 1) {
                const wantArt = selectedAlbumArtist.toLowerCase()
                const narrowed = matches.filter(t =>
                    (t.folder || "") === selectedAlbumFolder
                    || (wantArt !== "" && (t.artist || "").toLowerCase() === wantArt)
                )
                if (narrowed.length > 0)
                    matches = narrowed
            }
        }
        matches.sort((a, b) => (a.file || "").localeCompare(b.file || "", undefined, { numeric: true }))
        return matches.map(tr => ({
            kind: "track",
            id: "al:" + tr.file,
            title: tr.title,
            subtitle: tr.artist || tr.album || "",
            duration: tr.duration || "",
            artUri: tr.file,
            badgeText: "",
            file: tr.file
        }))
    }

    readonly property var shownItems: {
        const q = searchQuery.trim()

        if (activeTab === "queue" && selectedAlbum === "") {
            const qList = (MpcQueue.tracks || []).map(tr => ({
                kind: "track",
                id: "q:" + tr.pos + ":" + tr.file,
                title: tr.title,
                subtitle: tr.artist || "",
                duration: tr.duration || "",
                artUri: tr.file,
                badgeText: "",
                file: tr.file,
                pos: tr.pos
            }))
            if (q === "")
                return qList
            return Fuzzy.rank(qList, q, x => x.title + " " + x.subtitle)
        }

        // Global instant search across the entire MPD library whenever search has text
        if (q !== "") {
            const ranked = Fuzzy.rank(MusicService.library || [], q,
                t => t.title + " " + t.artist + " " + t.album + " " + t.folder)
            return ranked.slice(0, 80).map(tr => ({
                kind: "track",
                id: "tr:" + tr.file,
                title: tr.title,
                subtitle: tr.artist || tr.album || "",
                duration: tr.duration || "",
                artUri: tr.file,
                badgeText: "",
                file: tr.file
            }))
        }

        if (selectedAlbum !== "")
            return albumItems

        if (activeTab === "crate") {
            return (MusicService.crateTracks || []).map(tr => ({
                kind: "track",
                id: "cr:" + tr.file,
                title: tr.title,
                subtitle: tr.artist || tr.album || "",
                duration: tr.duration || "",
                artUri: tr.file,
                badgeText: "",
                file: tr.file
            }))
        }
        if (activeTab === "folders")
            return folderItems
        return artistItems
    }

    property bool _pendingQueueJump: false

    // Persistent ListModel for ListView so queue updates / reorders mutate rows in-place
    // without resetting ListView.contentY or destroying visible delegates.
    ListModel {
        id: listModel
    }

    function syncListModel() {
        const items = root.effectiveListMode ? root.shownItems : []
        const targetLen = items.length
        const curLen = listModel.count
        const common = Math.min(curLen, targetLen)
        for (let i = 0; i < common; i++) {
            const it = items[i]
            const row = listModel.get(i)
            const pos = it.pos || 0
            if (row.itemId !== (it.id || "") || row.title !== (it.title || "")
                || row.subtitle !== (it.subtitle || "") || row.duration !== (it.duration || "")
                || row.artUri !== (it.artUri || "") || row.badgeText !== (it.badgeText || "")
                || row.kind !== (it.kind || "track") || row.file !== (it.file || "")
                || row.pos !== pos) {
                listModel.set(i, {
                    itemId: it.id || "",
                    kind: it.kind || "track",
                    title: it.title || "",
                    subtitle: it.subtitle || "",
                    duration: it.duration || "",
                    artUri: it.artUri || "",
                    badgeText: it.badgeText || "",
                    file: it.file || "",
                    pos: pos
                })
            }
        }
        if (targetLen > curLen) {
            for (let i = curLen; i < targetLen; i++) {
                const it = items[i]
                listModel.append({
                    itemId: it.id || "",
                    kind: it.kind || "track",
                    title: it.title || "",
                    subtitle: it.subtitle || "",
                    duration: it.duration || "",
                    artUri: it.artUri || "",
                    badgeText: it.badgeText || "",
                    file: it.file || "",
                    pos: it.pos || 0
                })
            }
        } else if (curLen > targetLen) {
            listModel.remove(targetLen, curLen - targetLen)
        }
    }

    onEffectiveListModeChanged: syncListModel()
    Component.onCompleted: syncListModel()

    onShownItemsChanged: {
        if (focusedIndex >= shownItems.length)
            focusedIndex = Math.max(0, shownItems.length - 1)
        syncListModel()
        if (effectiveListMode)
            Qt.callLater(ensureFocusedVisible)
    }

    Connections {
        target: MpcQueue
        function onLoadedChanged() {
            if (MpcQueue.loaded && root._pendingQueueJump && root.visible && root.activeTab === "queue") {
                root._pendingQueueJump = false
                Qt.callLater(root.jumpToCurrentQueue)
            }
        }
    }

    // ── Open / Close Lifecycle ─────────────────────────────────────────────
    function openPanel() {
        if (!PillState.claim("music"))
            return
        Sounds.play("open")
        clearQueueArmed = false
        clearQueueTimer.stop()
        if (MusicService.requestedTab && MusicService.requestedTab !== "") {
            selectedAlbum = ""
            selectedAlbumArtist = ""
            selectedAlbumFolder = ""
            activeTab = MusicService.requestedTab
        }
        searchInput.text = ""
        searchQuery = ""
        focusedIndex = 0
        visible = true
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
        Qt.callLater(() => {
            keyHost.forceActiveFocus()
            if (activeTab === "queue") {
                if (MpcQueue.loaded)
                    jumpToCurrentQueue()
                else
                    _pendingQueueJump = true
            }
        })
    }

    function closePanel() {
        if (!visible)
            return
        Sounds.play("close")
        clearQueueArmed = false
        clearQueueTimer.stop()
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
                if (PillState.owner === "music")
                    PillState.owner = ""
            }
        }
    }

    onVisibleChanged: {
        if (visible)
            keyHost.forceActiveFocus()
    }

    Connections {
        target: MusicService
        function onOpenChanged() {
            if (MusicService.open) root.openPanel()
            else root.closePanel()
        }
        function onRollRevisionChanged() {
            rollAnim.restart()
        }
        function onFeedback(msg) {
            root.showStatus(msg)
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "music" && root.visible)
                MusicService.hide()
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                MusicService.hide()
        }
    }

    Connections {
        target: FocusMode
        function onActiveChanged() {
            if (FocusMode.active && root.visible)
                MusicService.hide()
        }
    }

    // ── Selection & Action Helpers ─────────────────────────────────────────
    function toggleSelectUri(uri) {
        if (!uri)
            return
        if (selectedMap[uri]) {
            const next = selectedUris.filter(u => u !== uri)
            const m = {}
            for (const u of next) m[u] = true
            selectedUris = next
            selectedMap = m
        } else {
            const next = selectedUris.concat([uri])
            const m = Object.assign({}, selectedMap)
            m[uri] = true
            selectedUris = next
            selectedMap = m
        }
        Sounds.play("toggle")
    }

    function clearSelection() {
        selectedUris = []
        selectedMap = ({})
    }

    function tracksInFolder(dirPath) {
        const prefix = dirPath !== "" ? (dirPath + "/") : ""
        return (MusicService.library || [])
            .filter(t => prefix === "" || (t.file || "").indexOf(prefix) === 0)
            .map(t => t.file)
    }

    function tracksByArtist(artistName) {
        const want = String(artistName || "").toLowerCase()
        return (MusicService.library || [])
            .filter(t => (t.artist || "Unknown Artist").toLowerCase() === want)
            .map(t => t.file)
    }

    function targetUrisForAction() {
        if (selectedUris.length > 0)
            return selectedUris.slice()
        const cur = shownItems[focusedIndex]
        if (!cur)
            return []
        if (cur.kind === "track" && cur.file)
            return [cur.file]
        if (cur.kind === "folder")
            return tracksInFolder(cur.dirPath)
        if (cur.kind === "artist")
            return tracksByArtist(cur.artistName)
        return []
    }

    function libraryTrackByUri(uri) {
        if (!uri)
            return null
        const lib = MusicService.library || []
        for (let i = 0; i < lib.length; i++) {
            if (lib[i].file === uri)
                return lib[i]
        }
        return null
    }

    // Resolves the track for Jump-to-Artist / Album / Folder:
    // - `usePlaying === true`: always targets the currently playing song.
    // - `usePlaying === false`: targets the focused track, falling back to the playing song
    //   when the cursor is on a non-track card (folder, playlist, artist) or empty list.
    function resolveJumpTrack(usePlaying, allowArtistCard) {
        if (!usePlaying) {
            const cur = shownItems[focusedIndex]
            if (cur && cur.kind === "track" && cur.file) {
                const found = libraryTrackByUri(cur.file)
                if (found) return found
                return { file: cur.file, title: cur.title || "", artist: cur.subtitle || "", album: "", folder: "" }
            }
            if (allowArtistCard && cur && cur.kind === "artist" && cur.artistName)
                return { file: "", title: "", artist: cur.artistName, album: "", folder: "" }
        }
        if (currentFile !== "") {
            const found = libraryTrackByUri(currentFile)
            if (found) return found
        }
        if (currentQueueTrack) {
            return {
                file: currentQueueTrack.file || "",
                title: currentQueueTrack.title || "",
                artist: currentQueueTrack.artist || (media.artistText || ""),
                album: "",
                folder: ""
            }
        }
        if (media.present && media.artistText !== "") {
            return { file: "", title: media.player?.trackTitle || "", artist: media.artistText, album: "", folder: "" }
        }
        return null
    }

    function _focusTrackByUri(uri) {
        if (!uri) {
            focusedIndex = 0
            return
        }
        const idx = shownItems.findIndex(it => it.file === uri)
        focusedIndex = idx >= 0 ? idx : 0
        Qt.callLater(ensureFocusedVisible)
    }

    function jumpToArtist(usePlaying) {
        const tr = resolveJumpTrack(usePlaying, true)
        if (!tr) {
            showStatus("No song to jump from")
            return
        }
        const artist = (tr.artist && tr.artist !== "") ? tr.artist : "Unknown Artist"
        selectedAlbum = ""
        selectedAlbumArtist = ""
        selectedAlbumFolder = ""
        if (searchInput.text !== "") searchInput.text = ""
        searchQuery = ""
        activeTab = "artists"
        selectedArtist = artist
        Sounds.play("open")
        showStatus("Artist · " + artist)
        _focusTrackByUri(tr.file)
    }

    function jumpToFolder(usePlaying, customStatus) {
        const tr = resolveJumpTrack(usePlaying)
        if (!tr || !tr.file) {
            showStatus("No folder for song")
            return
        }
        const dir = tr.folder !== undefined && tr.folder !== ""
            ? tr.folder
            : (tr.file.lastIndexOf("/") >= 0 ? tr.file.slice(0, tr.file.lastIndexOf("/")) : "")
        selectedAlbum = ""
        selectedAlbumArtist = ""
        selectedAlbumFolder = ""
        if (searchInput.text !== "") searchInput.text = ""
        searchQuery = ""
        activeTab = "folders"
        folderPath = dir
        Sounds.play("open")
        const label = dir !== "" ? dir.slice(dir.lastIndexOf("/") + 1) : "Library"
        showStatus(customStatus || ("Folder · " + label))
        _focusTrackByUri(tr.file)
    }

    function jumpToAlbum(usePlaying) {
        const tr = resolveJumpTrack(usePlaying)
        if (!tr) {
            showStatus("No song to jump from")
            return
        }
        const album = (tr.album || "").trim()
        if (album === "") {
            if (tr.file)
                jumpToFolder(usePlaying, "No album tag · Folder")
            else
                showStatus("No album info")
            return
        }
        if (selectedAlbum === "")
            _preAlbumIndex = focusedIndex
        if (searchInput.text !== "") searchInput.text = ""
        searchQuery = ""
        selectedAlbumArtist = tr.artist || ""
        selectedAlbumFolder = tr.folder || ""
        selectedAlbum = album
        Sounds.play("open")
        showStatus("Album · " + album)
        _focusTrackByUri(tr.file)
    }

    function triggerRoll() {
        selectedAlbum = ""
        selectedAlbumArtist = ""
        selectedAlbumFolder = ""
        if (activeTab !== "crate")
            activeTab = "crate"
        searchInput.text = ""
        searchQuery = ""
        focusedIndex = 0
        Sounds.play("slide")
        MusicService.rollCrate(isHorizontal ? 15 : 16)
        showStatus("Rolled fresh crate")
    }

    function triggerShuffleContext() {
        if (selectedUris.length > 0) {
            MusicService.shuffleUris(selectedUris.slice(), selectedUris.length + " selected")
            clearSelection()
            return
        }
        if (selectedAlbum !== "" && albumItems.length > 0) {
            MusicService.shuffleUris(albumItems.map(x => x.file), selectedAlbum)
            return
        }
        const cur = shownItems[focusedIndex]
        if (activeTab === "folders") {
            if (cur && cur.kind === "playlist") {
                MusicService.shufflePlaylist(cur.playlistName)
                return
            }
            if (cur && cur.kind === "folder") {
                MusicService.shuffleUris(tracksInFolder(cur.dirPath), cur.title)
                return
            }
            if (folderPath !== "") {
                const name = folderPath.slice(folderPath.lastIndexOf("/") + 1)
                MusicService.shuffleUris(tracksInFolder(folderPath), name)
                return
            }
        }
        if (activeTab === "artists") {
            if (cur && cur.kind === "artist") {
                MusicService.shuffleUris(tracksByArtist(cur.artistName), cur.title)
                return
            }
            if (selectedArtist !== "") {
                MusicService.shuffleUris(tracksByArtist(selectedArtist), selectedArtist)
                return
            }
        }
        // Default: roll & shuffle a fresh 30-track rediscovery mix!
        MusicService.shuffleRediscovery(30)
    }

    function activateItem(item) {
        if (!item)
            return
        if (item.kind === "folder") {
            Sounds.play("open")
            folderPath = item.dirPath
            focusedIndex = 0
            return
        }
        if (item.kind === "playlist") {
            MusicService.shufflePlaylist(item.playlistName)
            return
        }
        if (item.kind === "artist") {
            Sounds.play("open")
            selectedArtist = item.artistName
            focusedIndex = 0
            return
        }
        // Track activation
        if (activeTab === "queue" && selectedAlbum === "" && item.pos > 0 && selectedUris.length === 0) {
            Sounds.play("toggle")
            MpcQueue.playPos(item.pos)
            return
        }
        const batch = selectedUris.length > 0 ? selectedUris.slice() : (item.file ? [item.file] : [])
        if (batch.length > 0) {
            MusicService.playTracks(batch)
            clearSelection()
        }
    }

    function goUp() {
        if (selectedAlbum !== "") {
            selectedAlbum = ""
            selectedAlbumArtist = ""
            selectedAlbumFolder = ""
            focusedIndex = Math.max(0, Math.min(_preAlbumIndex, shownItems.length - 1))
            Sounds.play("page")
            Qt.callLater(ensureFocusedVisible)
            return true
        }
        if (activeTab === "folders" && folderPath !== "") {
            const slash = folderPath.lastIndexOf("/")
            folderPath = slash >= 0 ? folderPath.slice(0, slash) : ""
            focusedIndex = 0
            Sounds.play("page")
            return true
        }
        if (activeTab === "artists" && selectedArtist !== "") {
            selectedArtist = ""
            focusedIndex = 0
            Sounds.play("page")
            return true
        }
        return false
    }

    function switchTab(key) {
        const hadAlbum = selectedAlbum !== ""
        selectedAlbum = ""
        selectedAlbumArtist = ""
        selectedAlbumFolder = ""
        if (activeTab === key && !hadAlbum)
            return
        activeTab = key
        focusedIndex = 0
        clearQueueArmed = false
        Sounds.play("page")
        if (key === "queue") {
            if (MpcQueue.loaded)
                Qt.callLater(jumpToCurrentQueue)
            else
                _pendingQueueJump = true
        } else {
            _pendingQueueJump = false
        }
    }

    function stepTab(delta) {
        const cur = tabs.findIndex(tb => tb.key === activeTab)
        const next = (Math.max(0, cur) + delta + tabs.length) % tabs.length
        switchTab(tabs[next].key)
    }

    function jumpToCurrentQueue() {
        if (activeTab !== "queue")
            return
        const cur = MpcQueue.currentIndex
        if (cur >= 0 && cur < shownItems.length) {
            focusedIndex = cur
            ensureFocusedVisible()
        }
    }

    function ensureFocusedVisible() {
        if (focusedIndex < 0 || focusedIndex >= shownItems.length)
            return
        if (effectiveListMode) {
            const itemH = 46
            const viewH = trackListView.height
            const contentH = trackListView.contentHeight
            if (viewH > 0 && contentH > viewH) {
                const margin = Math.min(itemH, Math.floor(viewH / 4))
                const itemTop = focusedIndex * itemH
                const itemBottom = itemTop + itemH
                const maxY = Math.max(0, contentH - viewH)
                if (itemTop - margin < trackListView.contentY)
                    trackListView.contentY = Math.max(0, itemTop - margin)
                else if (itemBottom + margin > trackListView.contentY + viewH)
                    trackListView.contentY = Math.min(maxY, itemBottom + margin - viewH)
            } else {
                trackListView.positionViewAtIndex(focusedIndex, ListView.Contain)
            }
        } else {
            trackGridView.positionViewAtIndex(focusedIndex, GridView.Contain)
        }
    }
    onFocusedIndexChanged: ensureFocusedVisible()

    // Click outside dismisses
    MouseArea {
        anchors.fill: parent
        onClicked: MusicService.hide()
    }

    // ── Main Responsive PanelFrame ─────────────────────────────────────────
    PanelFrame {
        id: frame
        position: root.pos
        contentW: root.panelW
        contentH: root.panelH
        progress: root.t

        Item {
            id: keyHost
            anchors.fill: parent
            focus: true

            Keys.onPressed: event => {
                if (searchInput.activeFocus)
                    return

                const k = event.key
                const mods = event.modifiers
                const ctrl = (mods & Qt.ControlModifier) !== 0
                const shift = (mods & Qt.ShiftModifier) !== 0
                const plain = mods === Qt.NoModifier

                // Escape hierarchy: clear search -> go up (preserving selection) -> clear selection -> close
                if (k === Qt.Key_Escape) {
                    if (root.clearQueueArmed) {
                        root.clearQueueArmed = false
                        clearQueueTimer.stop()
                    } else if (root.searchQuery !== "") {
                        searchInput.text = ""
                        root.searchQuery = ""
                        Sounds.play("toggle")
                    } else if (root.goUp()) {
                        // stepped up while preserving multi-track selection
                    } else if (root.selectedUris.length > 0) {
                        root.clearSelection()
                        Sounds.play("toggle")
                    } else {
                        MusicService.hide()
                    }
                    event.accepted = true
                    return
                }

                // Focus search (`/` or `^f`)
                if ((plain && k === Qt.Key_Slash) || (ctrl && k === Qt.Key_F)) {
                    searchInput.forceActiveFocus()
                    searchInput.selectAll()
                    event.accepted = true
                    return
                }

                // Tab switching (`Tab` / `Shift+Tab` / `1`–`4`)
                if (k === Qt.Key_Tab || k === Qt.Key_Backtab) {
                    root.stepTab((k === Qt.Key_Backtab || shift) ? -1 : 1)
                    event.accepted = true
                    return
                }
                if (plain && k >= Qt.Key_1 && k <= Qt.Key_4) {
                    root.switchTab(root.tabs[k - Qt.Key_1].key)
                    event.accepted = true
                    return
                }

                // SLOT MACHINE RE-ROLL (`r`), UPDATE + RE-INDEX (`^r`) & SHUFFLE MIX (`S`)
                if (ctrl && k === Qt.Key_R) {
                    MusicService.refreshLibrary(true)
                    root.showStatus("Updating MPD library…")
                    Sounds.play("slide")
                    event.accepted = true
                    return
                }
                if (plain && k === Qt.Key_R) {
                    root.triggerRoll()
                    event.accepted = true
                    return
                }
                if (shift && !ctrl && k === Qt.Key_S) {
                    root.triggerShuffleContext()
                    event.accepted = true
                    return
                }

                // Quick jump to focused track's Artist (`Shift+A`), Album (`b`), Folder (`f`)
                // — or currently playing song's Artist (`Ctrl+a`), Album (`Shift+B`), Folder (`Shift+F`)
                if (shift && !ctrl && k === Qt.Key_A) {
                    root.jumpToArtist(false)
                    event.accepted = true
                    return
                }
                if (ctrl && !shift && k === Qt.Key_A) {
                    root.jumpToArtist(true)
                    event.accepted = true
                    return
                }
                if (plain && k === Qt.Key_B) {
                    root.jumpToAlbum(false)
                    event.accepted = true
                    return
                }
                if (shift && !ctrl && k === Qt.Key_B) {
                    root.jumpToAlbum(true)
                    event.accepted = true
                    return
                }
                if (plain && k === Qt.Key_F) {
                    root.jumpToFolder(false)
                    event.accepted = true
                    return
                }
                if (shift && !ctrl && k === Qt.Key_F) {
                    root.jumpToFolder(true)
                    event.accepted = true
                    return
                }

                // View toggle (`v`: Grid <-> List)
                if (plain && k === Qt.Key_V && (root.activeTab !== "queue" || root.selectedAlbum !== "")) {
                    root.gridMode = !root.gridMode
                    Sounds.play("toggle")
                    event.accepted = true
                    return
                }

                // Backspace / `-`: up folder or artist
                if (plain && (k === Qt.Key_Backspace || k === Qt.Key_Minus)) {
                    if (root.goUp()) {
                        event.accepted = true
                        return
                    }
                }

                // Space: multi-select track & advance cursor!
                if (plain && k === Qt.Key_Space) {
                    const cur = root.shownItems[root.focusedIndex]
                    if (cur && cur.kind === "track" && cur.file) {
                        root.toggleSelectUri(cur.file)
                        if (root.focusedIndex < root.shownItems.length - 1)
                            root.focusedIndex++
                    } else if (cur) {
                        root.activateItem(cur)
                    }
                    event.accepted = true
                    return
                }

                // Clear selection (`u`)
                if (plain && k === Qt.Key_U && root.selectedUris.length > 0) {
                    root.clearSelection()
                    Sounds.play("toggle")
                    event.accepted = true
                    return
                }

                // Queue next (`a` or `Shift+Enter`) / Append (`e`)
                if ((plain && k === Qt.Key_A) || (shift && (k === Qt.Key_Return || k === Qt.Key_Enter))) {
                    const uris = root.targetUrisForAction()
                    if (uris.length > 0) {
                        MusicService.queueNext(uris)
                        root.clearSelection()
                    }
                    event.accepted = true
                    return
                }
                if (plain && k === Qt.Key_E) {
                    const uris = root.targetUrisForAction()
                    if (uris.length > 0) {
                        MusicService.queueAdd(uris)
                        root.clearSelection()
                    }
                    event.accepted = true
                    return
                }

                // Activate (`Enter` / `o`)
                if (k === Qt.Key_Return || k === Qt.Key_Enter || (plain && k === Qt.Key_O)) {
                    root.activateItem(root.shownItems[root.focusedIndex])
                    event.accepted = true
                    return
                }

                // Transport controls: `p` play/pause, `[`/`]` prev/next, `<`/`>` seek ±10s, `z` random, `R` repeat
                if (plain && k === Qt.Key_P) {
                    MpcQueue.togglePlay()
                    Sounds.play("toggle")
                    event.accepted = true
                    return
                }
                if (plain && k === Qt.Key_BracketLeft) {
                    if (media.player?.canGoPrevious) media.player.previous()
                    else Quickshell.execDetached(["mpc", "-q", "prev"])
                    Sounds.play("slide")
                    event.accepted = true
                    return
                }
                if (plain && k === Qt.Key_BracketRight) {
                    if (media.player?.canGoNext) media.player.next()
                    else Quickshell.execDetached(["mpc", "-q", "next"])
                    Sounds.play("slide")
                    event.accepted = true
                    return
                }
                if (k === Qt.Key_Greater || (shift && k === Qt.Key_Period)) {
                    if (media.seekBy(10)) Sounds.play("slide")
                    event.accepted = true
                    return
                }
                if (k === Qt.Key_Less || (shift && k === Qt.Key_Comma)) {
                    if (media.seekBy(-10)) Sounds.play("slide")
                    event.accepted = true
                    return
                }
                if (plain && k === Qt.Key_Z) {
                    MpcQueue.toggleRandom()
                    Sounds.play("toggle")
                    event.accepted = true
                    return
                }
                if (shift && !ctrl && k === Qt.Key_R) {
                    MpcQueue.toggleRepeat()
                    Sounds.play("toggle")
                    event.accepted = true
                    return
                }

                // Queue-specific actions: `.`/`c` current, `x`/`d`/`Del` remove, `X` clear queue, `J`/`K` reorder
                if (root.activeTab === "queue" && root.selectedAlbum === "") {
                    if (plain && (k === Qt.Key_Period || k === Qt.Key_C)) {
                        root.jumpToCurrentQueue()
                        Sounds.play("slide")
                        event.accepted = true
                        return
                    }
                    if ((plain && (k === Qt.Key_X || k === Qt.Key_D)) || k === Qt.Key_Delete) {
                        if (!event.isAutoRepeat) {
                            const cur = root.shownItems[root.focusedIndex]
                            if (cur && cur.pos > 0) {
                                MpcQueue.removePos(cur.pos)
                                Sounds.play("slide")
                            }
                        }
                        event.accepted = true
                        return
                    }
                    if (shift && !ctrl && k === Qt.Key_X) {
                        if (!event.isAutoRepeat) {
                            if (root.clearQueueArmed) {
                                root.clearQueueArmed = false
                                clearQueueTimer.stop()
                                MusicService.clearQueue()
                            } else {
                                root.clearQueueArmed = true
                                clearQueueTimer.restart()
                                root.showStatus("Press Shift+X again to clear queue")
                                Sounds.play("toggle")
                            }
                        }
                        event.accepted = true
                        return
                    }
                    if (shift && !ctrl && (k === Qt.Key_J || k === Qt.Key_Down) && root.searchQuery === "") {
                        const cur = root.shownItems[root.focusedIndex]
                        if (cur && cur.pos > 0 && root.focusedIndex < root.shownItems.length - 1) {
                            if (MpcQueue.movePos(cur.pos, cur.pos + 1)) {
                                root.focusedIndex++
                                Sounds.play("slide")
                            }
                        }
                        event.accepted = true
                        return
                    }
                    if (shift && !ctrl && (k === Qt.Key_K || k === Qt.Key_Up) && root.searchQuery === "") {
                        const cur = root.shownItems[root.focusedIndex]
                        if (cur && cur.pos > 1 && root.focusedIndex > 0) {
                            if (MpcQueue.movePos(cur.pos, cur.pos - 1)) {
                                root.focusedIndex--
                                Sounds.play("slide")
                            }
                        }
                        event.accepted = true
                        return
                    }
                }

                // ── Navigation (2D in Grid mode, 1D in List/Queue) ──
                const list = root.shownItems
                if (list.length === 0)
                    return
                const cols = root.effectiveListMode ? 1 : root.gridCols
                let next = root.focusedIndex

                if (k === Qt.Key_Left || (!ctrl && plain && k === Qt.Key_H))
                    next = Math.max(0, root.focusedIndex - 1)
                else if (k === Qt.Key_Right || (!ctrl && plain && k === Qt.Key_L))
                    next = Math.min(list.length - 1, root.focusedIndex + 1)
                else if (k === Qt.Key_Up || (!ctrl && plain && k === Qt.Key_K))
                    next = Math.max(0, root.focusedIndex - cols)
                else if (k === Qt.Key_Down || (!ctrl && plain && k === Qt.Key_J))
                    next = Math.min(list.length - 1, root.focusedIndex + cols)
                else if (k === Qt.Key_PageUp || (ctrl && k === Qt.Key_U))
                    next = Math.max(0, root.focusedIndex - cols * 3)
                else if (k === Qt.Key_PageDown || (ctrl && k === Qt.Key_D))
                    next = Math.min(list.length - 1, root.focusedIndex + cols * 3)
                else if (k === Qt.Key_Home || (plain && k === Qt.Key_G))
                    next = 0
                else if (k === Qt.Key_End || (shift && !ctrl && k === Qt.Key_G))
                    next = list.length - 1
                else
                    return

                if (next !== root.focusedIndex) {
                    root.focusedIndex = next
                    Sounds.play("slide")
                }
                event.accepted = true
            }

            // ── Panel Interior ─────────────────────────────────────────────
            Item {
                anchors.fill: parent
                anchors.margins: 12

                // ── 1. Top Segmented Tabs (`Crate | Folders | Artists | Queue`) ──
                Rectangle {
                    id: tabBar
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    height: 30
                    radius: Theme.full(height)
                    color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.07)
                    border.width: Theme.bw(1)
                    border.color: Theme.surfaceBorder

                    Row {
                        anchors.fill: parent
                        anchors.margins: 3
                        spacing: 3

                        Repeater {
                            model: root.tabs

                            delegate: Rectangle {
                                required property int index
                                required property var modelData
                                readonly property bool on: root.activeTab === modelData.key

                                width: Math.floor((tabBar.width - 6 - 9) / 4)
                                height: parent.height
                                radius: Theme.full(height)
                                color: on ? Theme.accent
                                    : tbMa.containsMouse ? Qt.alpha(Theme.fg, 0.09) : "transparent"
                                Behavior on color { ColorAnimation { duration: 120 } }

                                Accessible.role: Accessible.Button
                                Accessible.name: modelData.label + " tab"

                                Row {
                                    anchors.centerIn: parent
                                    spacing: 4

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: modelData.glyph
                                        color: on ? Theme.onAccent : Theme.fgMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(11)
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: modelData.label
                                        color: on ? Theme.onAccent : Theme.fgMuted
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(10.5)
                                        font.weight: on ? Font.DemiBold : Font.Normal
                                    }
                                    Rectangle {
                                        visible: modelData.key === "queue" && MpcQueue.tracks.length > 0
                                        anchors.verticalCenter: parent.verticalCenter
                                        height: 15
                                        width: qCnt.implicitWidth + 8
                                        radius: Theme.full(height)
                                        color: on ? Qt.alpha(Theme.onAccent, 0.22) : Qt.alpha(Theme.accent, 0.25)

                                        Text {
                                            id: qCnt
                                            anchors.centerIn: parent
                                            text: MpcQueue.tracks.length > 999 ? "999+" : String(MpcQueue.tracks.length)
                                            color: on ? Theme.onAccent : Theme.accent
                                            font.family: Theme.fontFamilyNum
                                            font.pixelSize: Theme.fs(9)
                                            font.weight: Font.DemiBold
                                            font.features: ({ "tnum": 1 })
                                        }
                                    }
                                }

                                MouseArea {
                                    id: tbMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.switchTab(modelData.key)
                                        keyHost.forceActiveFocus()
                                    }
                                }
                            }
                        }
                    }
                }

                // ── 2. Search Pill ─────────────────────────────────────────
                Rectangle {
                    id: searchBar
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: tabBar.bottom
                    anchors.topMargin: 8
                    height: 30
                    radius: Theme.full(height)
                    color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)
                    border.width: Theme.bw(1)
                    border.color: searchInput.activeFocus ? Theme.accent : Theme.surfaceBorder

                    Text {
                        id: searchIcon
                        anchors.left: parent.left
                        anchors.leftMargin: 11
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰍉"
                        color: searchInput.activeFocus ? Theme.accent : Theme.fgFaint
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(13)
                    }

                    TextInput {
                        id: searchInput
                        anchors.left: searchIcon.right
                        anchors.leftMargin: 7
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        clip: true
                        selectByMouse: true
                        color: Theme.fg
                        selectionColor: Qt.alpha(Theme.accent, 0.35)
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11.5)

                        onTextChanged: {
                            root.searchQuery = text
                            root.focusedIndex = 0
                        }

                        Keys.onReturnPressed: event => {
                            searchInput.focus = false
                            keyHost.forceActiveFocus()
                            event.accepted = true
                        }
                        Keys.onEnterPressed: event => {
                            searchInput.focus = false
                            keyHost.forceActiveFocus()
                            event.accepted = true
                        }
                        Keys.onDownPressed: event => {
                            searchInput.focus = false
                            keyHost.forceActiveFocus()
                            event.accepted = true
                        }
                        Keys.onEscapePressed: event => {
                            if (text !== "") {
                                text = ""
                                Sounds.play("toggle")
                            } else {
                                searchInput.focus = false
                                keyHost.forceActiveFocus()
                            }
                            event.accepted = true
                        }
                    }

                    Text {
                        visible: searchInput.text === ""
                        anchors.left: searchIcon.right
                        anchors.leftMargin: 7
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.activeTab === "queue" ? "Filter queue…" : "Search songs and artists"
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11.5)
                    }
                }

                // ── 3. Context Status Bar (Breadcrumb / Confirm / Status / Selection) ──
                Item {
                    id: subBar
                    readonly property bool hasContent: ((root.selectedAlbum !== "" || root.activeTab === "folders" || root.activeTab === "artists") && root.searchQuery === "")
                        || (root.activeTab === "queue" && root.selectedAlbum === "" && root.clearQueueArmed)
                        || root.statusText !== ""
                        || root.selectedUris.length > 0
                    visible: hasContent
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: searchBar.bottom
                    anchors.topMargin: hasContent ? 8 : 0
                    height: hasContent ? 24 : 0

                    // Left context state & feedback
                    Row {
                        anchors.left: parent.left
                        anchors.right: subRight.visible ? subRight.left : parent.right
                        anchors.rightMargin: subRight.visible ? 8 : 0
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        // Album / Folders / Artists navigation breadcrumb
                        Text {
                            visible: (root.selectedAlbum !== "" || root.activeTab === "folders" || root.activeTab === "artists") && root.searchQuery === ""
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.min(implicitWidth, 160)
                            elide: Text.ElideRight
                            text: root.selectedAlbum !== ""
                                ? ("󰀥 " + root.selectedAlbum)
                                : root.activeTab === "folders"
                                    ? (root.folderPath !== "" ? root.folderPath : "Library")
                                    : (root.selectedArtist !== "" ? root.selectedArtist : (root.shownItems.length + " artists"))
                            color: root.selectedAlbum !== "" ? Theme.fg : Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10.5)
                        }

                        // Armed clear queue confirmation pill
                        Rectangle {
                            visible: root.activeTab === "queue" && root.selectedAlbum === "" && root.clearQueueArmed
                            anchors.verticalCenter: parent.verticalCenter
                            height: 22
                            width: clrQLbl.implicitWidth + 14
                            radius: Theme.full(height)
                            color: Theme.alert

                            Text {
                                id: clrQLbl
                                anchors.centerIn: parent
                                text: "Confirm clear"
                                color: Theme.onAlert
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.DemiBold
                            }
                        }

                        // Transient feedback pill
                        Text {
                            visible: root.statusText !== ""
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.min(implicitWidth, 180)
                            elide: Text.ElideRight
                            text: root.statusText
                            color: Theme.accent
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Medium
                        }
                    }

                    // Right state: Multi-select badge when >= 1 track is marked (`Space`)
                    Rectangle {
                        id: subRight
                        visible: root.selectedUris.length > 0
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        height: 22
                        width: selPillLbl.implicitWidth + 14
                        radius: Theme.full(height)
                        color: Qt.alpha(Theme.accent, 0.22)
                        border.width: Theme.bw(1)
                        border.color: Theme.accent

                        Text {
                            id: selPillLbl
                            anchors.centerIn: parent
                            text: root.selectedUris.length + " selected"
                            color: Theme.fg
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Medium
                        }
                    }
                }

                // ── 4. Main Visual Cover Grid / List Content ───────────────
                Item {
                    id: contentArea
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: subBar.bottom
                    anchors.topMargin: 8
                    anchors.bottom: nowPlayingDock.top
                    anchors.bottomMargin: 8
                    opacity: root.activeTab === "crate" ? root.rollFade : 1.0

                    // Empty / loading / error state
                    Column {
                        anchors.centerIn: parent
                        visible: root.shownItems.length === 0
                        spacing: 4

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: MusicService.loading ? "Indexing MPD library…"
                                : MusicService.error !== "" ? MusicService.error
                                : root.searchQuery !== "" ? "No matching songs"
                                : root.activeTab === "queue" ? "Queue is empty"
                                : "No tracks found"
                            color: Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(12)
                        }
                    }

                    // Cover-art GridView (2 cols vertical, 4 center, 5+ horizontal)
                    GridView {
                        id: trackGridView
                        visible: !root.effectiveListMode
                        anchors.fill: parent
                        clip: true
                        model: !root.effectiveListMode ? root.shownItems : []
                        currentIndex: root.focusedIndex
                        highlightFollowsCurrentItem: false
                        keyNavigationEnabled: false
                        cellWidth: Math.floor(width / root.gridCols)
                        cellHeight: cellWidth + 36
                        boundsBehavior: Flickable.StopAtBounds
                        reuseItems: false

                        delegate: MusicTile {
                            required property int index
                            required property var modelData

                            width: trackGridView.cellWidth
                            height: trackGridView.cellHeight
                            kind: modelData.kind
                            title: modelData.title
                            subtitle: modelData.subtitle
                            duration: modelData.duration
                            artUri: modelData.artUri
                            badgeText: modelData.badgeText
                            listMode: false
                            focused: root.focusedIndex === index
                            selected: modelData.file !== "" && root.selectedMap[modelData.file] === true
                            playing: modelData.file !== "" && modelData.file === root.currentFile && MpcQueue.playing

                            onClicked: {
                                root.focusedIndex = index
                                root.activateItem(modelData)
                                keyHost.forceActiveFocus()
                            }
                            onToggleSelect: {
                                root.focusedIndex = index
                                if (modelData.file)
                                    root.toggleSelectUri(modelData.file)
                                keyHost.forceActiveFocus()
                            }
                            onQueueNextRequested: {
                                root.focusedIndex = index
                                if (modelData.file)
                                    MusicService.queueNext([modelData.file])
                            }
                        }
                    }

                    // Compact ListView (List mode & Queue tab)
                    ListView {
                        id: trackListView
                        visible: root.effectiveListMode
                        anchors.fill: parent
                        clip: true
                        model: listModel
                        currentIndex: root.focusedIndex
                        highlightFollowsCurrentItem: false
                        keyNavigationEnabled: false
                        boundsBehavior: Flickable.StopAtBounds

                        delegate: MusicTile {
                            id: listTile
                            required property int index
                            required property string file
                            required property int pos

                            width: trackListView.width
                            height: 46
                            listMode: true
                            focused: root.focusedIndex === index
                            selected: listTile.file !== "" && root.selectedMap[listTile.file] === true
                            playing: ((root.activeTab === "queue" && root.selectedAlbum === "")
                                ? (listTile.pos === MpcQueue.currentPos)
                                : (listTile.file !== "" && listTile.file === root.currentFile))
                                && MpcQueue.playing

                            onClicked: {
                                root.focusedIndex = index
                                root.activateItem(root.shownItems[index])
                                keyHost.forceActiveFocus()
                            }
                            onToggleSelect: {
                                root.focusedIndex = index
                                if (listTile.file)
                                    root.toggleSelectUri(listTile.file)
                                keyHost.forceActiveFocus()
                            }
                            onQueueNextRequested: {
                                root.focusedIndex = index
                                if (listTile.file)
                                    MusicService.queueNext([listTile.file])
                            }
                        }
                    }
                }

                // ── 5. Bottom Docked Now-Playing + Wavy Scrubber + Playback State ──
                Rectangle {
                    id: nowPlayingDock
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: root.isHorizontal ? 50 : 76
                    radius: Theme.r(14)
                    color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.06)
                    border.width: Theme.bw(1)
                    border.color: Theme.surfaceBorder

                    readonly property string npTitle: media.present && media.player?.trackTitle
                        ? media.player.trackTitle
                        : (root.currentQueueTrack ? root.currentQueueTrack.title : "Nothing playing")
                    readonly property string npArtist: media.present && media.artistText !== ""
                        ? media.artistText
                        : (root.currentQueueTrack ? root.currentQueueTrack.artist : "")
                    readonly property string npArt: (media.player?.trackArtUrl && media.player.trackArtUrl !== "")
                        ? media.player.trackArtUrl
                        : MusicService.artFor(root.currentFile)
                    readonly property bool npPlaying: media.playing || MpcQueue.playing

                    // ── Vertical / Center Stacked Layout ──
                    Column {
                        visible: !root.isHorizontal
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 7

                        // Track info row + playback state indicators
                        Item {
                            width: parent.width
                            height: 32

                            Rectangle {
                                id: npArtBox
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                width: 32
                                height: 32
                                radius: Theme.r(8)
                                color: Qt.alpha(Theme.fg, 0.10)

                                Item {
                                    id: npArtMask
                                    anchors.fill: parent
                                    visible: false
                                    layer.enabled: true
                                    Rectangle { anchors.fill: parent; radius: npArtBox.radius; color: "white" }
                                }
                                Image {
                                    anchors.fill: parent
                                    source: nowPlayingDock.npArt
                                    sourceSize.width: 64
                                    sourceSize.height: 64
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    visible: status === Image.Ready
                                    layer.enabled: true
                                    layer.effect: MultiEffect {
                                        maskEnabled: true
                                        maskSource: npArtMask
                                        maskThresholdMin: 0.5
                                        maskSpreadAtMin: 1.0
                                    }
                                }
                                Text {
                                    anchors.centerIn: parent
                                    visible: nowPlayingDock.npArt === ""
                                    text: "󰝚"
                                    color: Theme.fgFaint
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(14)
                                }
                            }

                            Column {
                                anchors.left: npArtBox.right
                                anchors.leftMargin: 9
                                anchors.right: npStateRow.left
                                anchors.rightMargin: npStateRow.width > 0 ? 8 : 0
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 1

                                Text {
                                    width: parent.width
                                    text: nowPlayingDock.npTitle
                                    elide: Text.ElideRight
                                    color: npTitleMa.containsMouse ? Theme.accent : Theme.fg
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(11.5)
                                    font.weight: Font.DemiBold
                                    Behavior on color { ColorAnimation { duration: 100 } }
                                    MouseArea {
                                        id: npTitleMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: root.currentFile !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: {
                                            if (root.currentFile !== "") {
                                                root.jumpToAlbum(true)
                                                keyHost.forceActiveFocus()
                                            }
                                        }
                                    }
                                }
                                Text {
                                    width: parent.width
                                    visible: text !== ""
                                    text: nowPlayingDock.npArtist
                                    elide: Text.ElideRight
                                    color: npArtistMa.containsMouse ? Theme.fg : Theme.fgMuted
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                    Behavior on color { ColorAnimation { duration: 100 } }
                                    MouseArea {
                                        id: npArtistMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.jumpToArtist(true)
                                            keyHost.forceActiveFocus()
                                        }
                                    }
                                }
                            }

                            Row {
                                id: npStateRow
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 7

                                Text {
                                    visible: MpcQueue.random
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "󰒟"
                                    color: Theme.accent
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(12)
                                }
                                Text {
                                    visible: MpcQueue.repeat
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "󰑖"
                                    color: Theme.accent
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(12)
                                }
                                EqBars {
                                    visible: nowPlayingDock.npPlaying
                                    anchors.verticalCenter: parent.verticalCenter
                                    playing: nowPlayingDock.npPlaying
                                }
                                Text {
                                    visible: !nowPlayingDock.npPlaying && (root.currentQueueTrack !== null || media.present)
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Paused"
                                    color: Theme.fgFaint
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(9.5)
                                }
                            }
                        }

                        // Wavy scrubber row (`1:03 ~~~|--- 4:06`)
                        Item {
                            id: scrubRow
                            width: parent.width
                            height: 16

                            property bool scrubbing: false
                            property real scrubFrac: 0
                            readonly property real shownPos: scrubbing ? scrubFrac * media.len : media.pos
                            readonly property real frac: media.timed ? Math.max(0, Math.min(1, shownPos / media.len)) : 0

                            Text {
                                id: elapsedLbl
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                text: media.timed ? media.fmt(scrubRow.shownPos) : "0:00"
                                color: Theme.fgMuted
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(9.5)
                                font.features: ({ "tnum": 1 })
                            }

                            Text {
                                id: totalLbl
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                text: media.timed ? media.fmt(media.len) : "--:--"
                                color: Theme.fgMuted
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(9.5)
                                font.features: ({ "tnum": 1 })
                            }

                            Canvas {
                                id: waveTrack
                                anchors.left: elapsedLbl.right
                                anchors.right: totalLbl.left
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                height: 14

                                property real phase: 0
                                readonly property real progress: scrubRow.frac
                                readonly property bool wavy: nowPlayingDock.npPlaying && root.visible && !root.isHorizontal
                                readonly property color accCol: Theme.accent
                                readonly property color bgCol: Qt.alpha(Theme.fg, 0.22)

                                NumberAnimation on phase {
                                    from: 0
                                    to: Math.PI * 2
                                    duration: 1800
                                    loops: Animation.Infinite
                                    running: waveTrack.wavy
                                }

                                onPhaseChanged: requestPaint()
                                onProgressChanged: requestPaint()
                                onWavyChanged: requestPaint()
                                onAccColChanged: requestPaint()
                                onWidthChanged: requestPaint()

                                onPaint: {
                                    const ctx = getContext("2d")
                                    ctx.reset()
                                    ctx.clearRect(0, 0, width, height)
                                    if (width <= 4)
                                        return
                                    const midY = height / 2
                                    const splitX = Math.max(2, Math.min(width - 2, width * progress))

                                    // Unplayed track
                                    ctx.beginPath()
                                    ctx.moveTo(splitX, midY)
                                    ctx.lineTo(width, midY)
                                    ctx.lineWidth = 2.5
                                    ctx.lineCap = "round"
                                    ctx.strokeStyle = String(bgCol)
                                    ctx.stroke()

                                    // Played wavy/flat track
                                    ctx.beginPath()
                                    const amp = wavy ? 2.6 : 0
                                    const freq = 0.28
                                    for (let x = 0; x <= splitX; x += 2) {
                                        const y = midY + (amp > 0 ? Math.sin(x * freq - phase) * amp : 0)
                                        if (x === 0) ctx.moveTo(x, y)
                                        else ctx.lineTo(x, y)
                                    }
                                    ctx.lineWidth = 2.8
                                    ctx.lineCap = "round"
                                    ctx.strokeStyle = String(accCol)
                                    ctx.stroke()

                                    // Vertical playhead thumb (matching screenshot!)
                                    ctx.beginPath()
                                    ctx.moveTo(splitX, midY - 5)
                                    ctx.lineTo(splitX, midY + 5)
                                    ctx.lineWidth = 2.5
                                    ctx.lineCap = "round"
                                    ctx.strokeStyle = String(accCol)
                                    ctx.stroke()
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    anchors.margins: -6
                                    enabled: media.timed && (media.player?.canSeek ?? false)
                                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                    function fracAt(mx) {
                                        const x = mapToItem(waveTrack, mx, 0).x
                                        return Math.max(0, Math.min(1, x / waveTrack.width))
                                    }
                                    onPressed: mouse => { scrubRow.scrubFrac = fracAt(mouse.x); scrubRow.scrubbing = true }
                                    onPositionChanged: mouse => { if (scrubRow.scrubbing) scrubRow.scrubFrac = fracAt(mouse.x) }
                                    onReleased: { media.seek(scrubRow.scrubFrac); scrubRow.scrubbing = false }
                                    onCanceled: scrubRow.scrubbing = false
                                }
                            }
                        }
                    }

                    // ── Horizontal Strip Single-Line Footer (`top` / `bottom` position) ──
                    Item {
                        visible: root.isHorizontal
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10

                        Row {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8

                            Rectangle {
                                id: hArtBox
                                width: 32; height: 32; radius: Theme.r(7)
                                color: Qt.alpha(Theme.fg, 0.10)
                                Item {
                                    id: hArtMask; anchors.fill: parent; visible: false; layer.enabled: true
                                    Rectangle { anchors.fill: parent; radius: hArtBox.radius; color: "white" }
                                }
                                Image {
                                    anchors.fill: parent; source: nowPlayingDock.npArt
                                    sourceSize.width: 64; sourceSize.height: 64
                                    fillMode: Image.PreserveAspectCrop; asynchronous: true
                                    visible: status === Image.Ready
                                    layer.enabled: true
                                    layer.effect: MultiEffect { maskEnabled: true; maskSource: hArtMask; maskThresholdMin: 0.5; maskSpreadAtMin: 1.0 }
                                }
                            }

                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 220
                                spacing: 1
                                Text {
                                    width: parent.width; text: nowPlayingDock.npTitle; elide: Text.ElideRight
                                    color: hTitleMa.containsMouse ? Theme.accent : Theme.fg; font.family: Theme.fontFamilySans; font.pixelSize: Theme.fs(11.5); font.weight: Font.DemiBold
                                    Behavior on color { ColorAnimation { duration: 100 } }
                                    MouseArea {
                                        id: hTitleMa; anchors.fill: parent; hoverEnabled: true
                                        cursorShape: root.currentFile !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: { if (root.currentFile !== "") { root.jumpToAlbum(true); keyHost.forceActiveFocus() } }
                                    }
                                }
                                Text {
                                    width: parent.width; visible: text !== ""; text: nowPlayingDock.npArtist; elide: Text.ElideRight
                                    color: hArtistMa.containsMouse ? Theme.fg : Theme.fgMuted; font.family: Theme.fontFamilySans; font.pixelSize: Theme.fs(10)
                                    Behavior on color { ColorAnimation { duration: 100 } }
                                    MouseArea {
                                        id: hArtistMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: { root.jumpToArtist(true); keyHost.forceActiveFocus() }
                                    }
                                }
                            }
                        }

                        Row {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 9

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: media.timed
                                text: media.fmt(media.pos) + " / " + media.fmt(media.len)
                                color: Theme.fgFaint
                                font.family: Theme.fontFamilyNum; font.pixelSize: Theme.fs(10); font.features: ({ "tnum": 1 })
                            }
                            Text {
                                visible: MpcQueue.random
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰒟"
                                color: Theme.accent
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(12)
                            }
                            Text {
                                visible: MpcQueue.repeat
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰑖"
                                color: Theme.accent
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(12)
                            }
                            EqBars {
                                visible: nowPlayingDock.npPlaying
                                anchors.verticalCenter: parent.verticalCenter
                                playing: nowPlayingDock.npPlaying
                            }
                            Text {
                                visible: !nowPlayingDock.npPlaying && (root.currentQueueTrack !== null || media.present)
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Paused"
                                color: Theme.fgFaint
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                            }
                        }
                    }
                }
            }
        }
    }
}
