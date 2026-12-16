import QtQuick

QtObject {
    id: root
    signal read(string data)
    property string _buffer: ""

    function reset() {
        _buffer = "";
    }

    function push(chunk) {
        _buffer += String(chunk);
        var idx;
        while ((idx = _buffer.indexOf("\n")) >= 0) {
            var line = _buffer.substring(0, idx).replace(/\r$/, "");
            _buffer = _buffer.substring(idx + 1);
            root.read(line);
        }
    }

    function flush() {
        if (_buffer.length > 0) {
            var line = _buffer.replace(/\r$/, "");
            _buffer = "";
            root.read(line);
        }
    }
}
