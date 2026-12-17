import QtQuick

QtObject {
    id: root

    property var command: []
    property bool running: false
    property bool stdinEnabled: false
    property var stdout: null
    property var stderr: null
    property int exitCode: 0
    property var _runner: null
    property bool _active: false
    property bool _updating: false

    signal started()
    signal exited(int exitCode)

    function _ensureRunner() {
        if (_runner || typeof backend === "undefined" || !backend) return _runner;
        _runner = backend.createRunner();
        if (_runner) {
            _runner.outReady.connect(function(chunk) {
                var so = root.stdout;
                if (chunk && so && typeof so === "object" && typeof so.push === "function") {
                    so.push(chunk);
                }
            });
            _runner.errReady.connect(function(chunk) {
                var se = root.stderr;
                if (chunk && se && typeof se === "object" && typeof se.push === "function") {
                    se.push(chunk);
                }
            });
            _runner.finished.connect(function(code) {
                root._active = false;
                var so = root.stdout;
                if (so && typeof so === "object") {
                    if (typeof so.flush === "function") so.flush();
                    else if (typeof so.finish === "function") so.finish();
                }
                var se = root.stderr;
                if (se && typeof se === "object") {
                    if (typeof se.flush === "function") se.flush();
                    else if (typeof se.finish === "function") se.finish();
                }
                root.exitCode = code;
                root._updating = true;
                root.running = false;
                root._updating = false;
                root.exited(code);
            });
        }
        return _runner;
    }

    function _launch() {
        if (!running || _active) return;
        var cmdList = Array.isArray(command) ? command : (command ? [command] : []);
        if (cmdList.length === 0) {
            _updating = true;
            running = false;
            _updating = false;
            return;
        }
        _active = true;
        if (stdout && typeof stdout === "object" && typeof stdout.reset === "function") stdout.reset();
        if (stderr && typeof stderr === "object" && typeof stderr.reset === "function") stderr.reset();
        var r = _ensureRunner();
        root.started();
        if (r) {
            r.start(cmdList);
        } else {
            _active = false;
            _updating = true;
            running = false;
            _updating = false;
            root.exited(0);
        }
    }

    function write(data) {
        if (_runner) _runner.write(String(data));
    }

    function signal(sig) {
        _active = false;
        if (_runner) _runner.stop();
    }

    onRunningChanged: {
        if (_updating) return;
        if (running) {
            if (!_active) Qt.callLater(_launch);
        } else {
            _active = false;
            if (_runner) _runner.stop();
            Qt.callLater(function() {
                if (!root.running && !root._active) root.exited(root.exitCode);
            });
        }
    }

    Component.onCompleted: {
        if (running && !_active) Qt.callLater(_launch);
    }

    Component.onDestruction: {
        _active = false;
        if (_runner) _runner.stop();
    }
}
