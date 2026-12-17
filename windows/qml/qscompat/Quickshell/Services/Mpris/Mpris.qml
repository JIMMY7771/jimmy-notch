pragma Singleton
import QtQuick

QtObject {
    id: mprisRoot

    property MprisPlayer _livePlayer: MprisPlayer {}

    property var players: QtObject {
        property var values: []
    }

    readonly property Connections _conn: Connections {
        target: (typeof backend !== "undefined" && backend) ? backend : null
        function onMediaChanged() {
            mprisRoot._sync();
        }
    }

    function _sync() {
        if (typeof backend === "undefined" || !backend) return;
        try {
            var m = JSON.parse(backend.mediaJson || "{}");
            if (m && m.hasMedia) {
                _livePlayer.identity = String(m.app || "Windows Media");
                _livePlayer.desktopEntry = String(m.app || "").toLowerCase();
                _livePlayer.playbackState = m.playing ? 1 : 2;
                _livePlayer.trackTitle = String(m.title || "");
                _livePlayer.trackArtist = String(m.artist || "");
                _livePlayer.trackAlbum = String(m.album || "");
                _livePlayer.trackArtUrl = String(m.artUrl || "");
                _livePlayer.trackArtColor = String(m.artColor || "");
                _livePlayer.canSeek = Boolean(m.canSeek);
                if (typeof m.length === "number") _livePlayer.length = m.length;
                if (typeof m.position === "number") {
                    _livePlayer._syncingPos = true;
                    _livePlayer._backendPos = m.position;
                    _livePlayer.position = m.position;
                    _livePlayer._syncingPos = false;
                }
                if (players.values.length === 0) {
                    players.values = [_livePlayer];
                }
            } else if (players.values.length > 0) {
                players.values = [];
            }
        } catch (e) {}
    }

    Component.onCompleted: Qt.callLater(_sync)
}
