import QtQuick

QtObject {
    property string identity: "Windows Media"
    property string desktopEntry: "media"
    property int playbackState: 2
    property string trackTitle: ""
    property string trackArtist: ""
    property string trackAlbum: ""
    property string trackArtUrl: ""
    property string trackArtColor: ""
    property bool _syncingPos: false
    property real _backendPos: 0
    property real position: 0
    property real length: 0
    property real volume: 1.0
    property bool volumeSupported: false
    property bool canControl: true
    property bool canPlay: true
    property bool canPause: true
    property bool canTogglePlaying: true
    property bool canGoNext: true
    property bool canGoPrevious: true
    property bool canSeek: false
    property bool shuffle: false
    property bool shuffleSupported: false
    property int loopState: 0
    property var metadata: ({})

    onPositionChanged: {
        if (!_syncingPos && typeof backend !== "undefined" && backend && Math.abs(position - _backendPos) > 0.75) {
            _backendPos = position;
            backend.mediaSeek(position);
        }
    }

    function togglePlaying() {
        if (typeof backend !== "undefined" && backend) backend.mediaAction("play_pause");
    }
    function play() {
        if (typeof backend !== "undefined" && backend) backend.mediaAction("play_pause");
    }
    function pause() {
        if (typeof backend !== "undefined" && backend) backend.mediaAction("play_pause");
    }
    function next() {
        if (typeof backend !== "undefined" && backend) backend.mediaAction("next");
    }
    function previous() {
        if (typeof backend !== "undefined" && backend) backend.mediaAction("prev");
    }
}
