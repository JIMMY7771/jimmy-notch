pragma Singleton
import QtQuick

QtObject {
    id: pwRoot
    property bool _syncing: false

    property PwNode defaultAudioSink: PwNode {
        id: sink
        nodeId: 1
        name: "windows_default_sink"
        description: "Speaker"
        nickname: "Speaker"
        isSink: true
        isStream: false
        ready: true
    }

    property var preferredDefaultAudioSink: defaultAudioSink

    property var nodes: QtObject {
        property var values: [pwRoot.defaultAudioSink]
    }

    readonly property Connections _audioOutConn: Connections {
        target: defaultAudioSink.audio
        function onVolumeChanged() {
            if (pwRoot._syncing || typeof backend === "undefined" || !backend) return;
            var pct = Math.round(Math.max(0, Math.min(1.0, defaultAudioSink.audio.volume)) * 100);
            if (pct !== backend.volume) backend.changeVolume(pct);
        }
        function onMutedChanged() {
            if (pwRoot._syncing || typeof backend === "undefined" || !backend) return;
            if (defaultAudioSink.audio.muted !== backend.muted) backend.toggleMute();
        }
    }

    readonly property Connections _backendConn: Connections {
        target: (typeof backend !== "undefined" && backend) ? backend : null
        function onAudioChanged() {
            pwRoot._syncFromBackend();
        }
    }

    function _syncFromBackend() {
        if (typeof backend === "undefined" || !backend) return;
        _syncing = true;
        defaultAudioSink.audio.volume = Math.max(0, Math.min(1.0, backend.volume / 100.0));
        defaultAudioSink.audio.muted = Boolean(backend.muted);
        _syncing = false;
    }

    Component.onCompleted: Qt.callLater(_syncFromBackend)
}
