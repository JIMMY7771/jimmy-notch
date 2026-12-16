import QtQuick

QtObject {
    id: root

    property string path: ""
    property bool watchChanges: false
    property bool blockLoading: false
    property bool printErrors: true
    property string _text: ""
    property bool _ready: false

    signal loaded()
    signal loadFailed(string error)
    signal fileChanged()

    function text() {
        return _text;
    }

    function reload() {
        if (!path || typeof backend === "undefined" || !backend) {
            _text = "";
            return;
        }
        var res = backend.readFileView(path);
        if (res && res.ok) {
            _text = String(res.text || "");
            if (watchChanges) backend.watchFileView(path);
            root.loaded();
        } else {
            _text = "";
            if (watchChanges) backend.watchFileView(path);
            root.loadFailed("not found");
        }
    }

    readonly property Connections _conn: Connections {
        target: (typeof backend !== "undefined" && backend) ? backend : null
        enabled: root.watchChanges && root.path.length > 0
        function onWatchedFileChanged(changedPath) {
            if (changedPath === root.path) {
                root.fileChanged();
            }
        }
    }

    onPathChanged: {
        if (_ready && path.length > 0) reload();
    }

    Component.onCompleted: {
        _ready = true;
        if (path.length > 0) Qt.callLater(reload);
    }
}
