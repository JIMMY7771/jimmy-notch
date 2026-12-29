import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import "../components"

Item {
    id: root

    property int playerIdx: -1
    property bool lyricsOpen: false
    property bool searchOpen: false
    property string searchSource: "ytmusic"
    property bool outputOpen: false
    property list<PwNode> _allSinks: []
    property list<PwNode> audioSinks: []
    readonly property PwNode defaultSink: Pipewire.defaultAudioSink
    readonly property bool searchInputFocused: spSearchInput.activeFocus
    signal prevPageRequested()
    signal nextPageRequested()
    property bool lyricsLoading: false
    property bool lyricsSynced: false
    property bool searching: false
    property bool hasSearched: false
    property var searchResults: []
    property var lyricLines: []
    property int currentLineIdx: -1
    property string loadedTrackKey: ""
    property real posSec: 0
    property real lastMprisPos: 0
    property double lastMprisStampMs: 0

    property bool spotifyOffline: false
    property color artAccent: "#bd95ff"
    property string _lastArtUrl: ""
    property var _artColorCache: ({})
    property string resolvedArtUrl: ""
    property string resolvedArtist: ""
    property string resolvedTitle: ""
    property string _lastMediaArtKey: ""
    property int _flipDir: 1
    property double _lastFlipMs: 0
    readonly property string helperPath: String(Qt.resolvedUrl("../helper.py")).replace(/^file:\/\//, "")

    function triggerArtFlip(dir) {
        root._flipDir = (dir < 0) ? -1 : 1;
        root._lastFlipMs = Date.now();
        artFlipAnim.restart();
    }

    Behavior on artAccent { ColorAnimation { duration: 140; easing.type: Easing.OutCubic } }

    function fetchArtColor() {
        if (root.isAdhanTrack) {
            root._lastArtUrl = root.artUrl || "";
            root.artAccent = "#e5e5ea";
            artColorProc.pendingUrl = "";
            artColorProc.running = false;
            return;
        }
        var u = root.artUrl || "";
        if (u === root._lastArtUrl) return;
        root._lastArtUrl = u;
        if (!u) {
            root.artAccent = "#bd95ff";
            artColorProc.pendingUrl = "";
            artColorProc.running = false;
            return;
        }
        if (root._artColorCache[u]) {
            root.artAccent = root._artColorCache[u];
            return;
        }
        if (artColorProc.running) {
            artColorProc.pendingUrl = u;
            artColorProc.running = false;
        } else {
            artColorProc.pendingUrl = "";
            artColorProc.reqUrl = u;
            artColorProc.command = ["python3", root.helperPath, "art-color", u];
            artColorProc.running = true;
        }
    }

    function _isLiveStreamMeta(t, u) {
        return /\bKICK\b/i.test(t) || /[-–—]\s*Twitch\s*$/i.test(t)
            || /kick\.com\/|twitch\.tv\//i.test(u);
    }

    function _clearResolvedArt() {
        root.resolvedArtUrl = "";
        root.resolvedArtist = "";
        root.resolvedTitle = "";
        root._lastMediaArtKey = "";
        mediaArtProc.pendingCmd = [];
        mediaArtProc.pendingKey = "";
        mediaArtProc.running = false;
    }

    function resolveMissingArt() {
        if (!player) {
            _clearResolvedArt();
            return;
        }
        var t = root.trackTitle || "";
        var a = root.trackArtist || "";
        var u = (player.metadata && player.metadata["xesam:url"]) ? String(player.metadata["xesam:url"]) : "";
        if (root.isAdhanTrack || (player.trackArtUrl && !_isLiveStreamMeta(t, u)) || (!t && !u)) {
            _clearResolvedArt();
            return;
        }
        var key = t + "|" + a + "|" + u;
        if (key === root._lastMediaArtKey) return;
        root._lastMediaArtKey = key;
        root.resolvedArtUrl = "";
        root.resolvedArtist = "";
        root.resolvedTitle = "";
        var cmd = ["python3", root.helperPath, "media-art", "--artist", a, "--url", u, "--", t];
        if (mediaArtProc.running) {
            mediaArtProc.pendingCmd = cmd;
            mediaArtProc.pendingKey = key;
            mediaArtProc.running = false;
        } else {
            mediaArtProc.pendingCmd = [];
            mediaArtProc.pendingKey = "";
            mediaArtProc.reqKey = key;
            mediaArtProc.command = cmd;
            mediaArtProc.running = true;
        }
    }

    onArtUrlChanged: fetchArtColor()
    onResolvedArtUrlChanged: fetchArtColor()
    onPlayerChanged: {
        resolveMissingArt();
        fetchArtColor();
        syncPosFromPlayer();
    }
    onIsPlayingChanged: syncPosFromPlayer()

    Connections {
        target: root.player
        function onTrackArtUrlChanged() {
            root.resolveMissingArt();
            root.fetchArtColor();
        }
        function onMetadataChanged() {
            root.resolveMissingArt();
        }
    }

    FileView {
        id: spPrefsFile
        path: Quickshell.env("HOME") + "/.config/spotify/prefs"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: spPrefsFile.reload()
        onLoaded: {
            var t = spPrefsFile.text() || "";
            root.spotifyOffline = t.indexOf("app.force-offline-mode=true") >= 0;
        }
    }
    readonly property var players: Mpris.players.values
    readonly property MprisPlayer spotifyPlayer: {
        if (!players) return null;
        for (var i = 0; i < players.length; i++) {
            if ((players[i].identity || "").toLowerCase().indexOf("spotify") >= 0) return players[i];
        }
        return null;
    }
    readonly property MprisPlayer player: {
        if (!players || players.length === 0) return null;
        if (playerIdx >= 0 && playerIdx < players.length) return players[playerIdx];
        if (spotifyPlayer && spotifyPlayer.playbackState === MprisPlaybackState.Playing) return spotifyPlayer;
        for (var i = 0; i < players.length; i++) {
            if (players[i].playbackState === MprisPlaybackState.Playing) return players[i];
        }
        return spotifyPlayer || players[0];
    }
    readonly property bool isPlaying: player !== null && player.playbackState === MprisPlaybackState.Playing
    readonly property bool hasSpotify: spotifyPlayer !== null
    readonly property string trackTitle: (player && player.trackTitle) ? player.trackTitle : ""
    readonly property bool isAdhanTrack: {
        if (!player) return false;
        var t = (root.trackTitle || "").toLowerCase();
        var u = (player.metadata && player.metadata["xesam:url"]) ? String(player.metadata["xesam:url"]).toLowerCase() : "";
        return /^adhan\b/.test(t) || t.indexOf("adhan_dosari") >= 0 || u.indexOf("adhan_dosari") >= 0;
    }
    readonly property string displayTitle: {
        var t = root.trackTitle || "";
        if (!t) return "";
        if (root.isAdhanTrack) {
            if (/^adhan\b/i.test(t)) return t;
            return t.toLowerCase().indexOf("fajr") >= 0 ? "Adhan Fajr" : "Adhan";
        }
        var mKick = t.match(/^(.+?)\s+(?:Live\s+Stream\s*[-–—]\s*)?(?:Watch\s+Live\s+on\s+)?KICK\b/i);
        if (mKick) {
            if (root.resolvedArtist) {
                var kp = root.resolvedArtist.split(" · ");
                if (kp[0]) return kp[0].trim();
            }
            return mKick[1].trim();
        }
        var mTw = t.match(/^(.+?)\s*[-–—]\s*Twitch\s*$/i);
        if (mTw) return mTw[1].trim();
        if (root.isLive) {
            if (root.resolvedArtist) {
                var lp = root.resolvedArtist.split(" · ");
                if (lp[0]) return lp[0].trim();
            }
            return t;
        }
        if (root.resolvedTitle) return root.resolvedTitle;
        var mYt = t.match(/^(?:\(\d+\)\s*)?(.+?)\s*[-–—]\s*YouTube\s*$/i);
        if (mYt) return mYt[1].trim();
        return t;
    }
    readonly property string displaySubtitle: {
        if (root.isAdhanTrack) return "Yasser Al-Dosari";
        if (root.isLive && root.resolvedArtist) {
            var sp = root.resolvedArtist.split(" · ");
            if (sp.length > 1 && sp[1]) return sp[1].trim();
        }
        return root.resolvedArtist || root.trackArtist || (root.isLive ? "Live broadcast" : (root.player ? "Ready" : "Start music or open Spotify"));
    }
    readonly property bool isMusicTrack: {
        if (!player || root.isLive || root.isAdhanTrack) return false;
        var id = (player.identity || "").toLowerCase();
        if (id.indexOf("spotify") >= 0 || id.indexOf("mpv") >= 0 || id.indexOf("music") >= 0 || id.indexOf("rhythmbox") >= 0 || id.indexOf("amberol") >= 0 || id.indexOf("elisa") >= 0 || id.indexOf("mpd") >= 0) return true;
        var t = (root.trackTitle || "").toLowerCase();
        if (t.indexOf("youtube") >= 0 || t.indexOf("kick") >= 0 || t.indexOf("twitch") >= 0) return false;
        return Boolean(root.trackAlbum || root.trackArtist);
    }
    readonly property string trackArtist: (player && player.trackArtist) ? player.trackArtist : ""
    readonly property string trackAlbum: (player && player.trackAlbum) ? player.trackAlbum : ""
    readonly property bool isExplicit: {
        if (!player || !player.metadata) return false;
        var cr = player.metadata["xesam:contentRating"] || player.metadata["spotify:explicit"] || "";
        if (cr === true || String(cr).toLowerCase() === "explicit") return true;
        return false;
    }
    readonly property real rawLength: (player && player.length) ? player.length : 0
    readonly property bool isLive: player !== null && (rawLength <= 0 || rawLength > 86400)
    readonly property real trackLength: isLive ? 0 : rawLength
    readonly property bool showLyricsPane: !searchOpen && !outputOpen && lyricsOpen && !isLive

    function sinkKind(node) {
        if (!node) return "speaker";
        var n = (node.name || "").toLowerCase();
        var d = (node.description || "").toLowerCase();
        var k = (node.nickname || "").toLowerCase();
        if (n.indexOf("bluez") === 0 || /airpods|bluetooth|buds|earbud/.test(d)) return "bt";
        if (/headphone|headset/.test(n + " " + d + " " + k)) return "headphone";
        if (/hdmi|displayport|pro-output/.test(n + " " + d + " " + k)) return "hdmi";
        return "speaker";
    }

    function sinkLabel(node) {
        if (!node) return "";
        var kind = sinkKind(node);
        var d = node.description || "";
        var k = node.nickname || "";
        if (kind === "bt") return d || k || node.name || "Bluetooth";
        if (kind === "speaker") {
            if (k.toLowerCase() === "speaker" || d.indexOf("HD Audio Speaker") >= 0) return "Speaker";
            return k || d || "Speaker";
        }
        if (kind === "hdmi") return k || d.replace("GA104 High Definition Audio Controller ", "HDMI ");
        return k || d || node.name || "Audio Output";
    }

    function sinkSubtitle(node) {
        if (!node) return "";
        var muted = Boolean(node.audio && node.audio.muted);
        var vol = node.audio ? Math.round(Math.max(0, Math.min(1.5, node.audio.volume)) * 100) : -1;
        if (muted) return "Muted";
        return vol >= 0 ? (vol + "%") : "";
    }

    function refreshAudioSinks() {
        var all = [];
        var list = [];
        var vals = Pipewire.nodes ? Pipewire.nodes.values : [];
        for (var i = 0; i < vals.length; i++) {
            var nd = vals[i];
            if (!nd || nd.isStream || !nd.isSink) continue;
            if (nd.ready && !nd.audio) continue;
            all.push(nd);
            if (sinkKind(nd) !== "hdmi") list.push(nd);
        }
        var rank = function(nd) {
            var k = sinkKind(nd);
            if (k === "speaker") return 0;
            if (k === "bt") return 1;
            return 2;
        };
        list.sort(function(a, b) {
            var ra = rank(a), rb = rank(b);
            if (ra !== rb) return ra - rb;
            return sinkLabel(a).localeCompare(sinkLabel(b));
        });
        root._allSinks = all;
        root.audioSinks = list;
    }

    function selectAudioSink(node) {
        if (!node) return;
        Pipewire.preferredDefaultAudioSink = node;
        if (node.audio) {
            if (node.audio.muted) node.audio.muted = false;
            if (node.audio.volume <= 0.01) node.audio.volume = 0.40;
        }
        root.outputOpen = false;
    }

    PwObjectTracker {
        objects: [root.defaultSink, ...root._allSinks].filter(n => n)
    }

    Connections {
        target: Pipewire.nodes
        function onValuesChanged() { root.refreshAudioSinks(); }
    }
    readonly property string artUrl: {
        if (!player) return "";
        if (root.isAdhanTrack) return Qt.resolvedUrl("../assets/notifs/adhan-cover.png");
        var u = (player.metadata && player.metadata["xesam:url"]) ? String(player.metadata["xesam:url"]) : "";
        var isLiveMeta = _isLiveStreamMeta(root.trackTitle || "", u);
        if (player.trackArtUrl && !isLiveMeta) return player.trackArtUrl;
        if (root.resolvedArtUrl) return root.resolvedArtUrl;
        if (player.trackArtUrl) return player.trackArtUrl;
        var m = u.match(/[?&]v=([\w-]{11})/);
        return m ? ("https://img.youtube.com/vi/" + m[1] + "/hqdefault.jpg") : "";
    }

    function pauseIfPlaying() {
        if (player && isPlaying && player.canPause) player.pause();
    }

    function runSpotify(args) {
        root.playerIdx = -1;
        spotifyProc.running = false;
        spotifyProc.command = ["python3", helperPath, "spotify"].concat(args);
        spotifyProc.running = true;
    }

    function playYtMusic(target, title, artist, art) {
        root.playerIdx = -1;
        spotifyProc.running = false;
        spotifyProc.command = [
            "python3", helperPath, "ytmusic-play", target,
            "--title", title || "",
            "--artist", artist || "",
            "--art", art || ""
        ];
        spotifyProc.running = true;
    }

    function searchSpotify(query) {
        var q = (query || "").trim();
        if (!q) return;
        if (q.indexOf("spotify:") === 0 || q.indexOf("open.spotify.com/") >= 0) {
            runSpotify(["open-uri", q]);
            searchOpen = false;
            return;
        }
        if (/music\.youtube\.com\/|youtube\.com\/watch|youtu\.be\//.test(q)) {
            playYtMusic(q, "", "", "");
            searchOpen = false;
            return;
        }
        searching = true;
        hasSearched = true;
        searchResults = [];
        spSearchProc.running = false;
        spSearchProc.command = ["python3", helperPath, root.searchSource === "ytmusic" ? "ytmusic-search" : "spotify-search", q];
        spSearchProc.running = true;
    }

    function fmtTime(s) {
        var sec = Math.max(0, Math.floor(s));
        var h = Math.floor(sec / 3600);
        var m = Math.floor((sec % 3600) / 60);
        var r = sec % 60;
        if (h > 0) return h + ":" + (m < 10 ? "0" : "") + m + ":" + (r < 10 ? "0" : "") + r;
        return m + ":" + (r < 10 ? "0" : "") + r;
    }

    component SkipTriangles : Shape {
        property bool forward: true
        property color iconColor: "#f5f5f7"
        width: 31; height: 18
        preferredRendererType: Shape.CurveRenderer
        antialiasing: true
        transform: Rotation {
            origin.x: 15.5; origin.y: 9
            angle: forward ? 180 : 0
        }
        ShapePath {
            fillColor: iconColor; strokeColor: iconColor; strokeWidth: 3.3; joinStyle: ShapePath.RoundJoin
            startX: 2.8; startY: 9; PathLine { x: 15.4; y: 2.3 } PathLine { x: 15.4; y: 15.7 } PathLine { x: 2.8; y: 9 }
        }
        ShapePath {
            fillColor: iconColor; strokeColor: iconColor; strokeWidth: 3.3; joinStyle: ShapePath.RoundJoin
            startX: 15.2; startY: 9; PathLine { x: 27.8; y: 2.3 } PathLine { x: 27.8; y: 15.7 } PathLine { x: 15.2; y: 9 }
        }
    }

    function syncPosFromPlayer() {
        var p = (root.player && root.player.position >= 0 && root.player.position <= 86400) ? root.player.position : 0;
        root.lastMprisPos = p;
        root.lastMprisStampMs = Date.now();
        root.posSec = p;
    }

    function seekToRatio(ratio) {
        if (player && player.canSeek && !isLive && trackLength > 0) {
            var r = Math.max(0, Math.min(1, ratio));
            var target = r * trackLength;
            player.position = target;
            lastMprisPos = target;
            lastMprisStampMs = Date.now();
            posSec = target;
            if (lyricsOpen) updateLyricIndex(true);
        }
    }

    function fetchLyrics() {
        var t = root.displayTitle || trackTitle;
        var a = root.resolvedArtist || trackArtist;
        if (!t || isLive) {
            lyricLines = [];
            lyricsSynced = false;
            return;
        }
        var key = a + "\0" + t + "\0" + trackAlbum;
        if (key === loadedTrackKey && lyricLines.length > 0) return;
        loadedTrackKey = key;
        lyricsLoading = true;
        lyricLines = [];
        currentLineIdx = -1;

        lyricsProc.command = [
            "python3", helperPath, "lyrics",
            "--title", t,
            "--artist", a,
            "--album", trackAlbum,
            "--duration", String(Math.round(trackLength))
        ];
        lyricsProc.running = true;
    }

    function updateLyricIndex(snapNow) {
        if (lyricLines.length === 0) return;
        var idx = -1;
        if (lyricsSynced) {
            for (var i = 0; i < lyricLines.length; i++) {
                if (lyricLines[i].t <= posSec + 0.25) idx = i;
                else break;
            }
            if (idx < 0) idx = 0;
        } else if (trackLength > 0) {
            idx = Math.max(0, Math.min(lyricLines.length - 1, Math.floor((posSec / trackLength) * lyricLines.length)));
        }
        if (idx !== currentLineIdx) {
            currentLineIdx = idx;
            if (snapNow && idx >= 0) lyricsList.positionViewAtIndex(idx, ListView.Center);
        } else if (snapNow && idx >= 0) {
            lyricsList.positionViewAtIndex(idx, ListView.Center);
        }
    }

    onTrackTitleChanged: {
        loadedTrackKey = "";
        syncPosFromPlayer();
        resolveMissingArt();
        fetchArtColor();
        if (root.visible && trackTitle && (Date.now() - root._lastFlipMs) > 650) {
            triggerArtFlip(1);
        }
        if (lyricsOpen) Qt.callLater(fetchLyrics);
    }

    Component.onCompleted: {
        refreshAudioSinks();
        syncPosFromPlayer();
        resolveMissingArt();
        fetchArtColor();
        if (lyricsOpen && trackTitle) fetchLyrics();
    }
    onVisibleChanged: {
        if (visible) {
            refreshAudioSinks();
            syncPosFromPlayer();
            resolveMissingArt();
            if (lyricsOpen && trackTitle && lyricLines.length === 0 && !lyricsLoading) fetchLyrics();
            else if (lyricsOpen && lyricLines.length > 0) updateLyricIndex(true);
        } else {
            outputOpen = false;
        }
    }
    onLyricsOpenChanged: {
        if (lyricsOpen) {
            syncPosFromPlayer();
            fetchLyrics();
            if (lyricLines.length > 0) Qt.callLater(function() { updateLyricIndex(true); });
        }
    }
    onSearchOpenChanged: {
        if (searchOpen) {
            outputOpen = false;
            searchFocusTimer.restart();
        }
    }
    onOutputOpenChanged: {
        if (outputOpen) {
            searchOpen = false;
            refreshAudioSinks();
        }
    }

    Timer {
        id: searchFocusTimer
        interval: 40; repeat: false
        onTriggered: spSearchInput.forceActiveFocus()
    }

    Timer {
        interval: (root.visible && root.isPlaying && root.lyricsOpen) ? 120 : 380
        running: root.player !== null && root.visible && (root.isPlaying || root.lyricsOpen)
        repeat: true
        onTriggered: {
            if (root.player) {
                var rawP = root.player.position;
                var validP = (rawP >= 0 && rawP <= 86400) ? rawP : 0;
                var now = Date.now();
                if (!root.isPlaying || root.lastMprisStampMs === 0 || Math.abs(validP - root.lastMprisPos) > 0.08) {
                    root.lastMprisPos = validP;
                    root.lastMprisStampMs = now;
                    root.posSec = validP;
                } else {
                    var est = root.lastMprisPos + (now - root.lastMprisStampMs) / 1000.0;
                    root.posSec = (root.trackLength > 0) ? Math.min(root.trackLength, est) : est;
                }
                if (root.lyricsOpen && root.lyricLines.length > 0) root.updateLyricIndex(false);
            }
        }
    }

    Process { id: spotifyProc }

    Process {
        id: mediaArtProc
        property string buf: ""
        property string reqKey: ""
        property var pendingCmd: []
        property string pendingKey: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { mediaArtProc.buf += l; } }
        onExited: {
            if (pendingCmd && pendingCmd.length > 0) {
                var nextCmd = pendingCmd;
                var nextKey = pendingKey;
                pendingCmd = [];
                pendingKey = "";
                reqKey = nextKey;
                command = nextCmd;
                running = true;
                return;
            }
            if (reqKey !== root._lastMediaArtKey) return;
            var curU = (root.player && root.player.metadata && root.player.metadata["xesam:url"]) ? String(root.player.metadata["xesam:url"]) : "";
            if (root.player && root.player.trackArtUrl && !root._isLiveStreamMeta(root.trackTitle || "", curU)) {
                root._clearResolvedArt();
                return;
            }
            var ok = false;
            try {
                var d = JSON.parse(mediaArtProc.buf || "{}");
                if (d && d.ok) {
                    ok = true;
                    if (d.color && d.url) {
                        var cm = root._artColorCache;
                        cm[String(d.url)] = String(d.color);
                        root._artColorCache = cm;
                        root.artAccent = String(d.color);
                    }
                    if (d.url) root.resolvedArtUrl = String(d.url);
                    if (d.artist) root.resolvedArtist = String(d.artist);
                    if (d.title) root.resolvedTitle = String(d.title);
                }
            } catch (e) {}
            if (!ok) root._lastMediaArtKey = "";
        }
    }

    Process {
        id: spSearchProc
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { spSearchProc.buf += l; } }
        onExited: {
            root.searching = false;
            try {
                var d = JSON.parse(spSearchProc.buf || "{}");
                root.searchResults = d.tracks || [];
            } catch (e) {
                root.searchResults = [];
            }
        }
    }

    Process {
        id: artColorProc
        property string buf: ""
        property string reqUrl: ""
        property string pendingUrl: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { artColorProc.buf += l; } }
        onExited: {
            if (pendingUrl) {
                var nu = pendingUrl;
                pendingUrl = "";
                reqUrl = nu;
                command = ["python3", root.helperPath, "art-color", nu];
                running = true;
                return;
            }
            if (reqUrl !== root._lastArtUrl) return;
            try {
                var parsed = JSON.parse(artColorProc.buf || "{}");
                if (parsed.color) {
                    var cm = root._artColorCache;
                    cm[reqUrl] = String(parsed.color);
                    root._artColorCache = cm;
                    root.artAccent = parsed.color;
                }
            } catch (e) {}
        }
    }

    Process {
        id: lyricsProc
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { lyricsProc.buf += l; } }
        onExited: {
            root.lyricsLoading = false;
            try {
                var parsed = JSON.parse(lyricsProc.buf);
                root.lyricsSynced = Boolean(parsed.synced);
                root.lyricLines = parsed.lines || [];
                root.currentLineIdx = -1;
                root.updateLyricIndex(true);
            } catch (e) {
                root.lyricsSynced = false;
                root.lyricLines = [];
            }
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 4
        anchors.rightMargin: 4
        anchors.topMargin: 2
        anchors.bottomMargin: 2
        spacing: 12

        ColumnLayout {
            Layout.fillHeight: true
            Layout.preferredWidth: root.showLyricsPane ? 210 : parent.width
            Layout.fillWidth: !root.showLyricsPane
            spacing: 5

            // Top Track Info OR Inline Spotify Search Bar / Audio Output Picker
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                visible: !root.searchOpen && !root.outputOpen

                // Apple-Grade Borderless Floating Artwork Card (Droppy 64x64 Smooth Squircle)
                Item {
                    width: 64; height: 64

                    // Floating Card with Artwork (3D Y-axis cover flip on Next/Prev track)
                    ClippingRectangle {
                        id: artCard
                        anchors.fill: parent; radius: 15
                        color: Qt.rgba(1, 1, 1, 0.07)
                        transform: Rotation {
                            id: artFlipRot
                            origin.x: artCard.width * 0.5
                            origin.y: artCard.height * 0.5
                            axis { x: 0; y: 1; z: 0 }
                            angle: 0
                        }

                        SequentialAnimation {
                            id: artFlipAnim
                            ParallelAnimation {
                                NumberAnimation { target: artFlipRot; property: "angle"; from: 0; to: 90 * root._flipDir; duration: 150; easing.type: Easing.InCubic }
                                NumberAnimation { target: artCard; property: "scale"; from: 1.0; to: 0.86; duration: 150; easing.type: Easing.InCubic }
                                NumberAnimation { target: artCard; property: "opacity"; from: 1.0; to: 0.72; duration: 150; easing.type: Easing.InCubic }
                            }
                            PropertyAction { target: artFlipRot; property: "angle"; value: -90 * root._flipDir }
                            ParallelAnimation {
                                NumberAnimation { target: artFlipRot; property: "angle"; to: 0; duration: 240; easing.type: Easing.OutBack; easing.overshoot: 1.15 }
                                NumberAnimation { target: artCard; property: "scale"; to: 1.0; duration: 240; easing.type: Easing.OutCubic }
                                NumberAnimation { target: artCard; property: "opacity"; to: 1.0; duration: 180; easing.type: Easing.OutCubic }
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: albumImg.status !== Image.Ready
                            text: root.isLive ? "podcasts" : "music_note"
                            font.family: "Material Symbols Rounded"
                            font.pixelSize: 24
                            color: root.isLive ? "#f4b2e2" : (root.isPlaying ? root.artAccent : Qt.rgba(1, 1, 1, 0.85))
                        }

                        Image {
                            id: albumImg
                            anchors.fill: parent
                            source: root.artUrl
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            mipmap: true
                            smooth: true
                        }
                    }

                    // Scroll wheel on cover art controls volume
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.NoButton
                        onWheel: wheel => {
                            if (root.player && root.player.volumeSupported) {
                                var step = wheel.angleDelta.y > 0 ? 0.06 : -0.06;
                                root.player.volume = Math.max(0, Math.min(1, root.player.volume + step));
                            } else {
                                root.runSpotify(["vol", wheel.angleDelta.y > 0 ? "up" : "down"]);
                            }
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 3

                    RowLayout {
                        id: titleBadgeRow
                        Layout.fillWidth: true
                        spacing: 7

                        Text {
                            id: titleLbl
                            text: root.displayTitle || "Nothing playing"
                            color: "#ffffff"
                            font.family: "SF Pro Text"; font.pixelSize: 16; font.weight: Font.Bold; font.letterSpacing: -0.25
                            elide: Text.ElideRight
                            Layout.fillWidth: false
                            Layout.maximumWidth: Math.max(60, root.width - (root.showLyricsPane ? 260 : 145))
                        }

                        // Spotify-style Explicit [ E ] Badge (click toggles Lyrics)
                        Rectangle {
                            id: badgeRect
                            visible: !!root.displayTitle && root.isMusicTrack
                            width: 17; height: 17; radius: 3.5
                            color: root.lyricsOpen ? Qt.lighter(root.artAccent, 1.2) : (badgeH.hovered ? "#ffffff" : Qt.rgba(1, 1, 1, 0.80))
                            scale: badgeMa.pressed ? 0.86 : (badgeH.hovered ? 1.12 : 1.0)
                            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: 140 } }
                            Layout.alignment: Qt.AlignVCenter
                            HoverHandler { id: badgeH }

                            Text {
                                anchors.centerIn: parent
                                text: "E"
                                font.family: "SF Pro Text"
                                font.pixelSize: 10
                                font.weight: Font.Black
                                color: "#121216"
                            }

                            MouseArea {
                                id: badgeMa
                                anchors.fill: parent
                                anchors.margins: -5
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.lyricsOpen = !root.lyricsOpen
                            }
                        }

                        Item { Layout.fillWidth: true }

                        // Cover-accent 6-bar equalizer waves
                        Row {
                            id: eqRow
                            visible: !!root.trackTitle
                            spacing: 3
                            height: 15
                            opacity: root.isPlaying ? 1.0 : 0.45
                            Behavior on opacity { NumberAnimation { duration: 220 } }
                            Layout.alignment: Qt.AlignVCenter
                            Repeater {
                                model: [
                                    { delay: 0,   restH: 3.5, minH: 2.5, maxH: 10, dur: 270 },
                                    { delay: 75,  restH: 6,   minH: 3,   maxH: 14, dur: 310 },
                                    { delay: 140, restH: 9,   minH: 4,   maxH: 15, dur: 250 },
                                    { delay: 95,  restH: 7,   minH: 3,   maxH: 13, dur: 290 },
                                    { delay: 40,  restH: 5,   minH: 2.5, maxH: 11, dur: 265 },
                                    { delay: 165, restH: 3.5, minH: 2.5, maxH: 9,  dur: 300 }
                                ]
                                delegate: Rectangle {
                                    required property var modelData
                                    width: 2.5; radius: 1.25
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: Qt.lighter(root.artAccent, 1.15)
                                    height: modelData.restH
                                    SequentialAnimation on height {
                                        running: root.visible && root.isPlaying
                                        loops: Animation.Infinite
                                        PauseAnimation { duration: modelData.delay }
                                        NumberAnimation { from: modelData.minH; to: modelData.maxH; duration: modelData.dur; easing.type: Easing.InOutSine }
                                        NumberAnimation { from: modelData.maxH; to: modelData.minH; duration: modelData.dur; easing.type: Easing.InOutSine }
                                    }
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        Text {
                            Layout.fillWidth: true
                            text: root.displaySubtitle
                            color: "#8E8E93"
                            font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.Medium
                            elide: Text.ElideRight
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 5
                        visible: root.spotifyOffline || !root.hasSpotify
                        Rectangle {
                            visible: root.spotifyOffline
                            height: 16; width: spOnLbl.implicitWidth + 10; radius: 8
                            color: Qt.rgba(0.96, 0.70, 0.89, 0.20)
                            border.width: 1; border.color: Qt.rgba(0.96, 0.70, 0.89, 0.35)
                            Text { id: spOnLbl; anchors.centerIn: parent; text: "Go Online"; color: "#f4b2e2"; font.family: "SF Pro Text"; font.pixelSize: 8; font.weight: Font.Bold }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.runSpotify(["online"]) }
                        }
                        Rectangle {
                            visible: !root.player
                            height: 18; width: spOpenRow.implicitWidth + 12; radius: 9
                            color: spBtnH.hovered ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.08)
                            border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.12)
                            HoverHandler { id: spBtnH }
                            Row {
                                id: spOpenRow
                                anchors.centerIn: parent; spacing: 3
                                Text { text: "search"; color: "#ffffff"; font.family: "Material Symbols Rounded"; font.pixelSize: 11; anchors.verticalCenter: parent.verticalCenter }
                                Text { text: "Search Music"; color: "#ffffff"; font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter }
                            }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.searchSource = root.hasSpotify ? "spotify" : "ytmusic";
                                    root.searchOpen = true;
                                }
                            }
                        }
                    }
                }
            }

            // iPhone / iOS 26 Liquid Glass Spotify Search + Spacious Apple Music Results
            ColumnLayout {
                visible: root.searchOpen
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    // iPhone iOS 26 Crystal Water Liquid Glass Search Capsule
                    Rectangle {
                        Layout.fillWidth: true
                        height: 38
                        radius: 19
                        color: Qt.rgba(1, 1, 1, spSearchInput.activeFocus ? 0.06 : 0.035)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, spSearchInput.activeFocus ? 0.34 : 0.20)
                        Behavior on color { ColorAnimation { duration: 150 } }
                        Behavior on border.color { ColorAnimation { duration: 150 } }

                        // Optical water meniscus refraction (top specular catchlight + subtle bottom bounce)
                        Rectangle {
                            anchors.fill: parent; anchors.margins: 1; radius: 18
                            color: "transparent"
                            gradient: Gradient {
                                GradientStop { position: 0.00; color: Qt.rgba(1, 1, 1, spSearchInput.activeFocus ? 0.16 : 0.11) }
                                GradientStop { position: 0.28; color: "transparent" }
                                GradientStop { position: 0.80; color: "transparent" }
                                GradientStop { position: 1.00; color: Qt.rgba(1, 1, 1, 0.07) }
                            }
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 13; anchors.rightMargin: 10; spacing: 8

                            SearchIcon {
                                Layout.preferredWidth: 17; Layout.preferredHeight: 17
                                Layout.alignment: Qt.AlignVCenter
                                iconColor: Qt.rgba(1, 1, 1, spSearchInput.activeFocus ? 0.94 : 0.72)
                            }

                            TextInput {
                                id: spSearchInput
                                Layout.fillWidth: true; Layout.fillHeight: true
                                color: "#ffffff"; selectionColor: Qt.rgba(1, 1, 1, 0.24); selectedTextColor: "#ffffff"
                                selectByMouse: true
                                inputMethodHints: Qt.ImhNoPredictiveText
                                font.family: "SF Pro Text"; font.pixelSize: 14; font.weight: Font.Normal
                                verticalAlignment: TextInput.AlignVCenter; clip: true

                                Text {
                                    anchors.fill: parent; verticalAlignment: TextInput.AlignVCenter
                                    text: root.searchSource === "ytmusic" ? "Search YT Music..." : "Search Spotify..."
                                    color: Qt.rgba(1, 1, 1, 0.50)
                                    font: spSearchInput.font
                                    visible: !spSearchInput.text
                                    elide: Text.ElideRight
                                }

                                Keys.onPressed: event => {
                                    if (event.key === Qt.Key_Left && (spSearchInput.text.length === 0 || (event.modifiers & Qt.AltModifier))) {
                                        root.prevPageRequested();
                                        event.accepted = true;
                                    } else if (event.key === Qt.Key_Right && (spSearchInput.text.length === 0 || (event.modifiers & Qt.AltModifier))) {
                                        root.nextPageRequested();
                                        event.accepted = true;
                                    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                        var q = spSearchInput.text.trim();
                                        if (q) root.searchSpotify(q);
                                        event.accepted = true;
                                    } else if (event.key === Qt.Key_Escape) {
                                        root.searchOpen = false;
                                        event.accepted = true;
                                    }
                                }
                            }

                            Rectangle {
                                visible: spSearchInput.text.length > 0
                                width: 20; height: 20; radius: 10
                                color: Qt.rgba(1, 1, 1, clrH.hovered ? 0.22 : 0.12)
                                border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.22)
                                HoverHandler { id: clrH }
                                Text { anchors.centerIn: parent; text: "close"; font.family: "Material Symbols Rounded"; font.pixelSize: 13; color: "#ffffff" }
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        spSearchInput.text = "";
                                        root.searchResults = [];
                                        root.hasSearched = false;
                                        spSearchInput.forceActiveFocus();
                                    }
                                }
                            }

                            // Borderless Spotify / YT Music switcher melted into search bar
                            Row {
                                id: srcSwitchRow
                                spacing: 4
                                Layout.alignment: Qt.AlignVCenter

                                Repeater {
                                    model: [
                                        { id: "spotify", label: "Spotify", dot: "#1DB954" },
                                        { id: "ytmusic", label: "YT Music", dot: "#FF0033" }
                                    ]
                                    delegate: Rectangle {
                                        required property var modelData
                                        readonly property bool active: root.searchSource === modelData.id
                                        height: 24
                                        width: pillInner.implicitWidth + 8
                                        color: "transparent"
                                        scale: pillH.hovered ? 1.05 : 1.0
                                        Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                                        HoverHandler { id: pillH }

                                        Row {
                                            id: pillInner
                                            anchors.centerIn: parent
                                            spacing: 5
                                            Rectangle {
                                                width: 6; height: 6; radius: 3
                                                anchors.verticalCenter: parent.verticalCenter
                                                color: modelData.dot
                                                opacity: active ? 1.0 : 0.35
                                                Behavior on opacity { NumberAnimation { duration: 130 } }
                                            }
                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: modelData.label
                                                color: active ? "#ffffff" : Qt.rgba(1, 1, 1, pillH.hovered ? 0.72 : 0.42)
                                                font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: active ? Font.Bold : Font.Medium
                                                Behavior on color { ColorAnimation { duration: 130 } }
                                            }
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (root.searchSource !== modelData.id) {
                                                    root.searchSource = modelData.id;
                                                    var q = spSearchInput.text.trim();
                                                    if (q) root.searchSpotify(q);
                                                    else {
                                                        root.searchResults = [];
                                                        root.hasSearched = false;
                                                    }
                                                }
                                                spSearchInput.forceActiveFocus();
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // iOS 26 Crystal Water Cancel Pill
                    Rectangle {
                        height: 36
                        width: cancelLbl.implicitWidth + 22
                        radius: 18
                        color: Qt.rgba(1, 1, 1, cancelH.hovered ? 0.09 : 0.035)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, cancelH.hovered ? 0.34 : 0.20)
                        scale: cancelMa.pressed ? 0.94 : 1.0
                        Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                        Behavior on color { ColorAnimation { duration: 140 } }
                        Behavior on border.color { ColorAnimation { duration: 140 } }
                        HoverHandler { id: cancelH }

                        Rectangle {
                            anchors.fill: parent; anchors.margins: 1; radius: 17
                            color: "transparent"
                            gradient: Gradient {
                                GradientStop { position: 0.00; color: Qt.rgba(1, 1, 1, 0.12) }
                                GradientStop { position: 0.38; color: "transparent" }
                                GradientStop { position: 1.00; color: Qt.rgba(1, 1, 1, 0.05) }
                            }
                        }

                        Text {
                            id: cancelLbl
                            anchors.centerIn: parent
                            text: "Cancel"
                            color: "#ffffff"
                            font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.DemiBold
                        }
                        MouseArea { id: cancelMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.searchOpen = false }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    Column {
                        anchors.centerIn: parent
                        spacing: 6
                        visible: root.searching || root.searchResults.length === 0

                        SearchIcon {
                            visible: !root.searching && !root.hasSearched
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 26; height: 26
                            strokeW: 2.3
                            iconColor: Qt.rgba(1, 1, 1, 0.44)
                        }
                        Text {
                            visible: root.searching || root.hasSearched
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.searching ? "graphic_eq" : "music_off"
                            font.family: "Material Symbols Rounded"; font.pixelSize: 26
                            color: Qt.rgba(1, 1, 1, root.searching ? 0.85 : 0.40)
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.searching
                                ? (root.searchSource === "ytmusic" ? "Searching YouTube Music..." : "Searching Spotify...")
                                : (root.hasSearched ? "No songs found" : "Type a song or artist and press Enter")
                            color: Qt.rgba(1, 1, 1, 0.58)
                            font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.Medium
                        }
                    }

                    ListView {
                        anchors.fill: parent
                        visible: !root.searching && root.searchResults.length > 0
                        spacing: 6
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        model: root.searchResults

                        delegate: Rectangle {
                            required property var modelData
                            width: ListView.view.width
                            height: 52
                            radius: 15
                            color: Qt.rgba(1, 1, 1, srH.hovered ? 0.075 : 0.02)
                            border.width: 1
                            border.color: Qt.rgba(1, 1, 1, srH.hovered ? 0.28 : 0.10)
                            scale: srMa.pressed ? 0.985 : 1.0
                            Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: 140 } }
                            Behavior on border.color { ColorAnimation { duration: 140 } }
                            HoverHandler { id: srH }

                            Rectangle {
                                anchors.fill: parent; anchors.margins: 1; radius: 14
                                color: "transparent"
                                opacity: srH.hovered ? 1.0 : 0.45
                                Behavior on opacity { NumberAnimation { duration: 140 } }
                                gradient: Gradient {
                                    GradientStop { position: 0.00; color: Qt.rgba(1, 1, 1, 0.12) }
                                    GradientStop { position: 0.35; color: "transparent" }
                                    GradientStop { position: 1.00; color: Qt.rgba(1, 1, 1, 0.05) }
                                }
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8; anchors.rightMargin: 10; spacing: 11

                                Item {
                                    width: 38; height: 38

                                    ClippingRectangle {
                                        anchors.fill: parent; radius: 9
                                        color: Qt.rgba(1, 1, 1, 0.06)

                                        Text {
                                            anchors.centerIn: parent
                                            visible: resArt.status !== Image.Ready
                                            text: "music_note"
                                            font.family: "Material Symbols Rounded"; font.pixelSize: 18
                                            color: Qt.rgba(1, 1, 1, 0.55)
                                        }

                                        Image {
                                            id: resArt
                                            anchors.fill: parent
                                            source: modelData.art || ""
                                            fillMode: Image.PreserveAspectCrop
                                            asynchronous: true
                                            mipmap: true
                                            smooth: true
                                        }
                                    }

                                    Rectangle {
                                        anchors.fill: parent; radius: 9
                                        color: "transparent"
                                        border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.18)
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    Text {
                                        Layout.fillWidth: true
                                        text: modelData.title || ""
                                        color: "#ffffff"
                                        font.family: "SF Pro Text"; font.pixelSize: 14; font.weight: Font.Bold
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        visible: !!modelData.artist
                                        text: modelData.artist || ""
                                        color: Qt.rgba(1, 1, 1, 0.66)
                                        font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.Normal
                                        elide: Text.ElideRight
                                    }
                                }

                                Rectangle {
                                    width: 28; height: 28; radius: 14
                                    color: "transparent"
                                    scale: srH.hovered ? 1.12 : 1.0
                                    Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
                                    Text {
                                        anchors.centerIn: parent
                                        anchors.horizontalCenterOffset: 1
                                        text: "play_arrow"
                                        font.family: "Material Symbols Rounded"; font.pixelSize: 20
                                        color: srH.hovered ? "#ffffff" : Qt.rgba(1, 1, 1, 0.62)
                                        Behavior on color { ColorAnimation { duration: 130 } }
                                    }
                                }
                            }

                            MouseArea {
                                id: srMa
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.playerIdx = -1;
                                    if (modelData.source === "ytmusic") {
                                        root.playYtMusic(modelData.uri, modelData.title || "", modelData.artist || "", modelData.art || "");
                                    } else {
                                        root.runSpotify(["open-uri", modelData.uri]);
                                    }
                                    root.searchOpen = false;
                                }
                            }
                        }
                    }
                }
            }

            // Compact Apple Liquid Glass Audio Output Tiles (Speaker vs AirPods only)
            ColumnLayout {
                visible: root.outputOpen
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 2
                    Layout.rightMargin: 2

                    Text {
                        text: "Audio Output"
                        color: Qt.rgba(1, 1, 1, 0.56)
                        font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.DemiBold; font.letterSpacing: 0.1
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        width: 24; height: 24; radius: 12
                        color: "transparent"
                        scale: outDoneMa.pressed ? 0.86 : (outDoneH.hovered ? 1.12 : 1.0)
                        Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
                        HoverHandler { id: outDoneH }

                        Text {
                            anchors.centerIn: parent
                            text: "close"
                            font.family: "Material Symbols Rounded"; font.pixelSize: 15
                            color: Qt.rgba(1, 1, 1, outDoneH.hovered ? 1.0 : 0.55)
                            Behavior on color { ColorAnimation { duration: 130 } }
                        }
                        MouseArea { id: outDoneMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.outputOpen = false }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 12

                    Repeater {
                        model: root.audioSinks

                        delegate: Item {
                            required property var modelData
                            readonly property bool isCurrent: modelData === root.defaultSink
                            readonly property string kind: root.sinkKind(modelData)

                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            scale: outRowMa.pressed ? 0.92 : (outRowH.hovered ? 1.07 : 1.0)
                            Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
                            HoverHandler { id: outRowH }

                            Column {
                                anchors.centerIn: parent
                                spacing: 6

                                Item {
                                    width: 38; height: 32
                                    anchors.horizontalCenter: parent.horizontalCenter

                                    // Crisp Laptop vector for Speaker (pure borderless floating icon)
                                    Shape {
                                        id: tileLapShape
                                        visible: kind === "speaker"
                                        width: 34; height: 26
                                        anchors.centerIn: parent
                                        preferredRendererType: Shape.CurveRenderer
                                        antialiasing: true
                                        readonly property color col: isCurrent ? "#ffffff" : (outRowH.hovered ? Qt.rgba(1, 1, 1, 0.88) : Qt.rgba(1, 1, 1, 0.36))
                                        ShapePath {
                                            fillColor: "transparent"; strokeColor: tileLapShape.col; strokeWidth: 2.0
                                            capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                                            PathSvg { path: "M6.5 18.2 V6.0 C6.5 4.5 7.7 3.3 9.2 3.3 H24.8 C26.3 3.3 27.5 4.5 27.5 6.0 V18.2" }
                                        }
                                        ShapePath {
                                            fillColor: "transparent"; strokeColor: tileLapShape.col; strokeWidth: 2.2
                                            capStyle: ShapePath.RoundCap
                                            startX: 3.2; startY: 20.8; PathLine { x: 30.8; y: 20.8 }
                                        }
                                    }

                                    // Crisp AirPods icon for Bluetooth (pure borderless floating icon)
                                    Image {
                                        visible: kind === "bt"
                                        anchors.centerIn: parent
                                        width: 31; height: 31
                                        source: Qt.resolvedUrl("../assets/notifs/airpods.png")
                                        sourceSize: Qt.size(64, 64)
                                        fillMode: Image.PreserveAspectFit
                                        mipmap: true; smooth: true
                                        opacity: isCurrent ? 1.0 : (outRowH.hovered ? 0.86 : 0.36)
                                        Behavior on opacity { NumberAnimation { duration: 140 } }
                                    }

                                    // Wired headphones fallback
                                    Text {
                                        visible: kind !== "speaker" && kind !== "bt"
                                        anchors.centerIn: parent
                                        text: "headphones"
                                        font.family: "Material Symbols Rounded"; font.pixelSize: 29
                                        color: isCurrent ? "#ffffff" : (outRowH.hovered ? Qt.rgba(1, 1, 1, 0.88) : Qt.rgba(1, 1, 1, 0.36))
                                    }
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: root.sinkLabel(modelData)
                                    color: isCurrent ? "#ffffff" : Qt.rgba(1, 1, 1, outRowH.hovered ? 0.82 : 0.44)
                                    font.family: "SF Pro Text"; font.pixelSize: 14; font.weight: isCurrent ? Font.Bold : Font.Medium
                                    elide: Text.ElideRight
                                    width: Math.min(implicitWidth, 170)
                                    horizontalAlignment: Text.AlignHCenter
                                }

                                Row {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    spacing: 5
                                    visible: isCurrent || root.sinkSubtitle(modelData).length > 0

                                    Rectangle {
                                        visible: isCurrent
                                        width: 5; height: 5; radius: 2.5
                                        anchors.verticalCenter: parent.verticalCenter
                                        color: Qt.lighter(root.artAccent, 1.25)
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: root.sinkSubtitle(modelData)
                                        color: isCurrent ? Qt.lighter(root.artAccent, 1.35) : Qt.rgba(1, 1, 1, 0.32)
                                        font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Medium
                                        font.features: ({ "tnum": 1 })
                                    }
                                }
                            }

                            MouseArea {
                                id: outRowMa
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.selectAudioSink(modelData)
                            }
                        }
                    }
                }
            }

            // Droppy Clean Capsule Scrubber (No Knob — Pure Pill Progress Bar)
            RowLayout {
                visible: !root.searchOpen && !root.outputOpen
                Layout.fillWidth: true
                Layout.topMargin: 8
                spacing: 10

                Text {
                    text: root.fmtTime(root.posSec)
                    color: "#8E8E93"
                    font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.DemiBold
                    font.features: ({ "tnum": 1 })
                }

                Item {
                    id: scrubArea
                    Layout.fillWidth: true
                    height: 16

                    readonly property real ratio: root.isLive ? 1.0 : (root.trackLength > 0 ? Math.max(0, Math.min(1, root.posSec / root.trackLength)) : 0)

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: (scrubHover.hovered || scrubMa.pressed) ? 8 : 6
                        radius: height / 2
                        color: Qt.rgba(1, 1, 1, 0.14)
                        Behavior on height { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                        Rectangle {
                            visible: scrubArea.ratio > 0
                            height: parent.height; radius: height / 2
                            width: Math.max(height, parent.width * scrubArea.ratio)
                            color: scrubMa.pressed ? "#FFFFFF" : (scrubHover.hovered ? "#C7C7CC" : "#8E8E93")
                            Behavior on color { ColorAnimation { duration: 140 } }
                        }
                    }

                    HoverHandler { id: scrubHover }

                    MouseArea {
                        id: scrubMa
                        anchors.fill: parent
                        cursorShape: (!root.isLive && root.trackLength > 0) ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: mouse => root.seekToRatio(mouse.x / width)
                        onPositionChanged: mouse => { if (pressed) root.seekToRatio(mouse.x / width); }
                    }
                }

                Row {
                    id: liveRow
                    visible: root.isLive
                    spacing: 5
                    Layout.alignment: Qt.AlignVCenter
                    Rectangle {
                        width: 6; height: 6; radius: 3
                        color: "#FF3B30"
                        anchors.verticalCenter: parent.verticalCenter
                        SequentialAnimation on opacity {
                            running: root.visible && root.isLive && root.isPlaying
                            loops: Animation.Infinite
                            NumberAnimation { from: 1.0; to: 0.35; duration: 750; easing.type: Easing.InOutSine }
                            NumberAnimation { from: 0.35; to: 1.0; duration: 750; easing.type: Easing.InOutSine }
                        }
                    }
                    Text {
                        text: "LIVE"
                        color: "#FFFFFF"
                        font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Bold; font.letterSpacing: 0.6
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }

                Text {
                    visible: !root.isLive
                    text: root.trackLength > 0 ? ("-" + root.fmtTime(Math.max(0, root.trackLength - root.posSec))) : "--:--"
                    color: "#8E8E93"
                    font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.DemiBold
                    font.features: ({ "tnum": 1 })
                }
            }

            // Apple macOS / iOS 26 Liquid Glass Media Controls Row
            Item {
                visible: !root.searchOpen && !root.outputOpen
                Layout.fillWidth: true
                Layout.topMargin: 6
                Layout.preferredHeight: 42

                // Left utility cluster: Source Switcher (Music <-> Live) + Hover-revealed Search
                Row {
                    id: leftControlsCluster
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6
                    HoverHandler { id: leftClusterHover }

                    Rectangle {
                        width: 32; height: 32; radius: 16
                        anchors.verticalCenter: parent.verticalCenter
                        color: srcMa.pressed ? Qt.rgba(1, 1, 1, 0.14) : (srcH.hovered ? Qt.rgba(1, 1, 1, 0.08) : "transparent")
                        scale: srcMa.pressed ? 0.88 : (srcH.hovered ? 1.07 : 1.0)
                        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                        Behavior on color { ColorAnimation { duration: 130 } }
                        HoverHandler { id: srcH }
                        Text {
                            anchors.centerIn: parent
                            text: "format_list_bulleted"
                            font.family: "Material Symbols Rounded"
                            font.pixelSize: 21
                            color: root.playerIdx >= 0 ? Qt.lighter(root.artAccent, 1.2) : (srcH.hovered ? "#ffffff" : Qt.rgba(1, 1, 1, 0.78))
                        }
                        MouseArea {
                            id: srcMa
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.players && root.players.length > 1) {
                                    var cur = root.players.indexOf(root.player);
                                    root.playerIdx = ((cur < 0 ? 0 : cur) + 1) % root.players.length;
                                    root.triggerArtFlip(1);
                                }
                            }
                        }
                    }

                    Item {
                        width: 28; height: 28
                        anchors.verticalCenter: parent.verticalCenter
                        opacity: (root.searchOpen || srchH2.hovered || leftClusterHover.hovered) ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                        scale: srchMa.pressed ? 0.86 : (srchH2.hovered ? 1.12 : 1.0)
                        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                        HoverHandler { id: srchH2 }
                        SearchIcon {
                            anchors.centerIn: parent
                            width: 18; height: 18
                            iconColor: root.searchOpen ? Qt.lighter(root.artAccent, 1.2) : (srchH2.hovered ? "#ffffff" : Qt.rgba(1, 1, 1, 0.78))
                        }
                        MouseArea { id: srchMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.searchOpen = !root.searchOpen }
                    }
                }

                // Dead-Center Apple Music Transport Controls (Borderless floating icons; soft frosted hover)
                Row {
                    anchors.centerIn: parent
                    spacing: 22

                    // 3) Skip Previous (Solid Apple SF-Symbol backward.fill ◀◀)
                    Rectangle {
                        width: 40; height: 40; radius: 20
                        anchors.verticalCenter: parent.verticalCenter
                        color: prevMa.pressed ? Qt.rgba(1, 1, 1, 0.14) : (prevH.hovered ? Qt.rgba(1, 1, 1, 0.08) : "transparent")
                        scale: prevMa.pressed ? 0.86 : (prevH.hovered ? 1.07 : 1.0)
                        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                        Behavior on color { ColorAnimation { duration: 130 } }
                        HoverHandler { id: prevH }
                        SkipTriangles {
                            anchors.centerIn: parent
                            anchors.horizontalCenterOffset: -0.5
                            forward: false
                            iconColor: prevH.hovered ? "#ffffff" : "#f5f5f7"
                        }
                        MouseArea {
                            id: prevMa
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.triggerArtFlip(-1);
                                if (root.player && root.player.canGoPrevious) root.player.previous();
                                else root.runSpotify(["prev"]);
                            }
                        }
                    }

                    // 4) Center Play / Pause
                    Rectangle {
                        width: 44; height: 44; radius: 22
                        anchors.verticalCenter: parent.verticalCenter
                        color: playMa.pressed ? Qt.rgba(1, 1, 1, 0.15) : (playH.hovered ? Qt.rgba(1, 1, 1, 0.085) : "transparent")
                        scale: playMa.pressed ? 0.88 : (playH.hovered ? 1.08 : 1.0)
                        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                        Behavior on color { ColorAnimation { duration: 130 } }
                        HoverHandler { id: playH }
                        Row {
                            visible: root.isPlaying
                            anchors.centerIn: parent
                            spacing: 5.5
                            Rectangle { width: 6.5; height: 24; radius: 2.2; color: "#ffffff" }
                            Rectangle { width: 6.5; height: 24; radius: 2.2; color: "#ffffff" }
                        }
                        Shape {
                            visible: !root.isPlaying
                            width: 22; height: 23
                            anchors.centerIn: parent
                            anchors.horizontalCenterOffset: 2
                            preferredRendererType: Shape.CurveRenderer
                            antialiasing: true
                            ShapePath {
                                fillColor: "#ffffff"
                                strokeColor: "#ffffff"
                                strokeWidth: 3.1
                                joinStyle: ShapePath.RoundJoin
                                startX: 3.4; startY: 2.6
                                PathLine { x: 18.6; y: 11.5 }
                                PathLine { x: 3.4; y: 20.4 }
                                PathLine { x: 3.4; y: 2.6 }
                            }
                        }
                        MouseArea {
                            id: playMa
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.player) {
                                    if (root.player.canTogglePlaying) root.player.togglePlaying();
                                    else if (root.isPlaying && root.player.canPause) root.player.pause();
                                    else if (root.player.canPlay) root.player.play();
                                    else root.runSpotify(["toggle"]);
                                } else if (root.hasSpotify) {
                                    root.runSpotify(["toggle"]);
                                } else {
                                    root.searchSource = "ytmusic";
                                    root.searchOpen = true;
                                }
                            }
                        }
                    }

                    // 5) Skip Next (Solid Apple SF-Symbol forward.fill ▶▶)
                    Rectangle {
                        width: 40; height: 40; radius: 20
                        anchors.verticalCenter: parent.verticalCenter
                        color: nextMa.pressed ? Qt.rgba(1, 1, 1, 0.14) : (nextH.hovered ? Qt.rgba(1, 1, 1, 0.08) : "transparent")
                        scale: nextMa.pressed ? 0.86 : (nextH.hovered ? 1.07 : 1.0)
                        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                        Behavior on color { ColorAnimation { duration: 130 } }
                        HoverHandler { id: nextH }
                        SkipTriangles {
                            anchors.centerIn: parent
                            anchors.horizontalCenterOffset: 0.5
                            forward: true
                            iconColor: nextH.hovered ? "#ffffff" : "#f5f5f7"
                        }
                        MouseArea {
                            id: nextMa
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.triggerArtFlip(1);
                                if (root.player && root.player.canGoNext) root.player.next();
                                else root.runSpotify(["next"]);
                            }
                        }
                    }
                }

                // 6) Audio Output Picker Icon (Laptop / AirPods / HDMI — click picks Speaker vs AirPods)
                Rectangle {
                    readonly property string activeKind: root.sinkKind(root.defaultSink)
                    width: 34; height: 32; radius: 16
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    color: devMa.pressed ? Qt.rgba(1, 1, 1, 0.14) : ((devH.hovered || root.outputOpen) ? Qt.rgba(1, 1, 1, 0.08) : "transparent")
                    scale: devMa.pressed ? 0.88 : (devH.hovered ? 1.07 : 1.0)
                    Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    Behavior on color { ColorAnimation { duration: 130 } }
                    HoverHandler { id: devH }

                    // Laptop icon when Speaker is active
                    Shape {
                        id: devShape
                        visible: parent.activeKind === "speaker"
                        width: 24; height: 18
                        anchors.centerIn: parent
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true
                        readonly property color devCol: devH.hovered ? "#ffffff" : Qt.rgba(1, 1, 1, 0.76)
                        ShapePath {
                            fillColor: "transparent"
                            strokeColor: devShape.devCol
                            strokeWidth: 1.7
                            capStyle: ShapePath.RoundCap
                            joinStyle: ShapePath.RoundJoin
                            PathSvg { path: "M4.6 12.6 V4.2 C4.6 3.1 5.5 2.2 6.6 2.2 H17.4 C18.5 2.2 19.4 3.1 19.4 4.2 V12.6" }
                        }
                        ShapePath {
                            fillColor: "transparent"
                            strokeColor: devShape.devCol
                            strokeWidth: 1.9
                            capStyle: ShapePath.RoundCap
                            startX: 2.2; startY: 14.2
                            PathLine { x: 21.8; y: 14.2 }
                        }
                    }

                    // AirPods / Bluetooth icon when Bluetooth audio is active
                    Image {
                        visible: parent.activeKind === "bt"
                        anchors.centerIn: parent
                        width: 19; height: 19
                        source: Qt.resolvedUrl("../assets/notifs/airpods.png")
                        sourceSize: Qt.size(48, 48)
                        fillMode: Image.PreserveAspectFit
                        mipmap: true; smooth: true
                        opacity: devH.hovered ? 1.0 : 0.86
                    }

                    // Headphones / HDMI fallback icon
                    Text {
                        visible: parent.activeKind !== "speaker" && parent.activeKind !== "bt"
                        anchors.centerIn: parent
                        text: parent.activeKind === "hdmi" ? "tv" : "headphones"
                        font.family: "Material Symbols Rounded"
                        font.pixelSize: 19
                        color: devH.hovered ? "#ffffff" : Qt.rgba(1, 1, 1, 0.80)
                    }

                    MouseArea {
                        id: devMa
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: root.outputOpen = !root.outputOpen
                    }
                }
            }
        }

        // Seamless Apple Music Floating Lyrics Pane (Large, Crisp, Auto-Synced to Track)
        Item {
            visible: root.showLyricsPane
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            // Subtle vertical hairline divider tinted with cover accent
            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top; anchors.topMargin: 10
                anchors.bottom: parent.bottom; anchors.bottomMargin: 10
                width: 1
                color: Qt.rgba(root.artAccent.r, root.artAccent.g, root.artAccent.b, 0.24)
            }

            Column {
                anchors.centerIn: parent
                spacing: 6
                visible: root.lyricsLoading || root.lyricLines.length === 0
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: root.lyricsLoading ? "graphic_eq" : "music_off"
                    font.family: "Material Symbols Rounded"; font.pixelSize: 24
                    color: root.lyricsLoading ? root.artAccent : Qt.rgba(1, 1, 1, 0.42)
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: root.lyricsLoading ? "Syncing lyrics..." : (root.trackTitle ? "No lyrics found" : "Play music for lyrics")
                    color: Qt.rgba(1, 1, 1, 0.65)
                    font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.DemiBold
                }
            }

            ListView {
                id: lyricsList
                anchors.fill: parent
                anchors.leftMargin: 10
                clip: true
                spacing: 10
                topMargin: 28; bottomMargin: 44
                leftMargin: 2; rightMargin: 6
                visible: root.lyricLines.length > 0
                model: root.lyricLines
                currentIndex: root.currentLineIdx
                preferredHighlightBegin: height * 0.34
                preferredHighlightEnd: height * 0.56
                highlightRangeMode: ListView.StrictlyEnforceRange
                highlightMoveDuration: 340
                boundsBehavior: Flickable.StopAtBounds

                delegate: Item {
                    required property var modelData
                    required property int index
                    readonly property bool isCurrent: index === root.currentLineIdx
                    readonly property int dist: root.currentLineIdx >= 0 ? Math.abs(index - root.currentLineIdx) : 1

                    width: lyricsList.width - 8
                    height: lyricTxt.implicitHeight + 6

                    // Glowing cover-colored accent bar beside active lyric line
                    Rectangle {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: 3; height: Math.max(16, parent.height - 4); radius: 1.5
                        color: Qt.lighter(root.artAccent, 1.25)
                        opacity: isCurrent ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                    }

                    Text {
                        id: lyricTxt
                        anchors.left: parent.left; anchors.leftMargin: isCurrent ? 11 : 6
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.text
                        wrapMode: Text.Wrap
                        lineHeight: 1.22
                        opacity: isCurrent ? 1.0 : (dist === 1 ? 0.54 : (dist === 2 ? 0.26 : 0.14))
                        color: isCurrent ? "#ffffff" : Qt.lighter(root.artAccent, 1.65)
                        font.family: "SF Pro Text"
                        font.pixelSize: isCurrent ? 17 : (dist === 1 ? 14 : 13)
                        font.weight: isCurrent ? Font.Bold : (dist === 1 ? Font.DemiBold : Font.Medium)

                        Behavior on opacity { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                        Behavior on font.pixelSize { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                        Behavior on color { ColorAnimation { duration: 220 } }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: (root.lyricsSynced && modelData.t >= 0) ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: {
                            if (root.lyricsSynced && modelData.t >= 0 && root.player && root.player.canSeek) {
                                root.player.position = modelData.t;
                                root.lastMprisPos = modelData.t;
                                root.lastMprisStampMs = Date.now();
                                root.posSec = modelData.t;
                                root.updateLyricIndex(true);
                            }
                        }
                    }
                }
            }
        }
    }
}
