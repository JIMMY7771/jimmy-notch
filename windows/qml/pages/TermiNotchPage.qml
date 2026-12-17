import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

Item {
    id: root

    signal requestFocus()
    signal prevPageRequested()
    signal nextPageRequested()

    readonly property string homeDir: Quickshell.env("HOME") || "/tmp"
    readonly property string ptyScript: homeDir + "/.config/quickshell/jimmy/term_pty.py"
    property string cwd: homeDir
    property string activeCmd: ""
    property bool inTui: false
    property bool _hasTyped: false
    property bool promptEmpty: true
    onInTuiChanged: {
        if (!inTui) _hasTyped = false;
        Qt.callLater(computeGrid);
    }
    readonly property bool _isIdleShell: {
        var c = (activeCmd || "").toLowerCase();
        return c === "" || c === "fish" || c === "bash" || c === "zsh" || c === "sh"
            || c === "powershell" || c === "powershell.exe" || c === "pwsh" || c === "pwsh.exe"
            || c === "cmd" || c === "cmd.exe";
    }
    property bool running: inTui || !_isIdleShell
    property bool inputFocused: termScope.activeFocus
    property bool hasOutput: true

    property int termCols: 68
    property int termRows: 14

    readonly property string shortCwd: {
        var c = cwd || homeDir;
        if (c === homeDir) return "~";
        if (c.indexOf(homeDir + "/") === 0) c = "~" + c.substring(homeDir.length);
        var parts = c.split("/");
        if (parts.length > 3) return "…/" + parts.slice(-2).join("/");
        return c;
    }

    function focusInput() {
        termScope.forceActiveFocus();
    }

    function blurInput() {
        termScope.focus = false;
    }

    function sendMsg(obj) {
        if (!ptyProc.running) return;
        ptyProc.write(JSON.stringify(obj) + "\n");
    }

    function bytesToHex(bytes) {
        var out = [];
        for (var i = 0; i < bytes.length; i++) {
            var h = (bytes[i] & 0xFF).toString(16);
            out.push(h.length < 2 ? ("0" + h) : h);
        }
        return out.join(" ");
    }

    function utf8ToHex(str) {
        var bytes = [];
        for (var i = 0; i < str.length; i++) {
            var code = str.charCodeAt(i);
            if (code >= 0xD800 && code <= 0xDBFF && i + 1 < str.length) {
                var lo = str.charCodeAt(++i);
                code = 0x10000 + ((code - 0xD800) << 10) + (lo - 0xDC00);
            }
            if (code < 0x80) {
                bytes.push(code);
            } else if (code < 0x800) {
                bytes.push(0xC0 | (code >> 6), 0x80 | (code & 0x3F));
            } else if (code < 0x10000) {
                bytes.push(0xE0 | (code >> 12), 0x80 | ((code >> 6) & 0x3F), 0x80 | (code & 0x3F));
            } else {
                bytes.push(0xF0 | (code >> 18), 0x80 | ((code >> 12) & 0x3F), 0x80 | ((code >> 6) & 0x3F), 0x80 | (code & 0x3F));
            }
        }
        return bytesToHex(bytes);
    }

    function sendHex(hexStr) {
        if (!hexStr) return;
        sendMsg({ type: "key", hex: hexStr });
    }

    function sendStr(str) {
        if (!str) return;
        sendHex(utf8ToHex(str));
    }

    function pasteClipboard() {
        if (pasteProc.running) return;
        pasteProc.buf = "";
        pasteProc.running = true;
    }

    function resetSession() {
        root.inTui = false;
        root._hasTyped = false;
        sendMsg({ type: "reset" });
        termScope.forceActiveFocus();
    }

    function handoffToFoot() {
        Quickshell.execDetached(["foot", "-e", "tmux", "attach", "-t", "jimmy_notch_term"]);
    }

    function computeGrid() {
        var cw = Math.max(5.6, fm.averageCharacterWidth);
        var lh = Math.max(11.5, fm.height * 1.12);
        var availW = Math.max(200, termBox.width - 8);
        var availH = Math.max(90, termBox.height - 4);
        var c = Math.max(40, Math.min(110, Math.floor(availW / cw)));
        var r = Math.max(8, Math.min(24, Math.floor(availH / lh)));
        if (c !== root.termCols || r !== root.termRows) {
            root.termCols = c;
            root.termRows = r;
            resizeDebounce.restart();
        }
    }

    FontMetrics {
        id: fm
        font.family: "Noto Sans Mono"
        font.pixelSize: root.inTui ? 10 : 11
    }

    Timer {
        id: resizeDebounce
        interval: 90
        repeat: false
        onTriggered: root.sendMsg({ type: "resize", cols: root.termCols, rows: root.termRows })
    }

    Process {
        id: pasteProc
        property string buf: ""
        command: ["wl-paste", "-n"]
        stdout: SplitParser { onRead: l => { pasteProc.buf += (pasteProc.buf ? "\n" : "") + l; } }
        onExited: {
            if (pasteProc.buf) root.sendMsg({ type: "paste", text: pasteProc.buf });
        }
    }

    Process {
        id: ptyProc
        running: root.visible
        command: ["python3", "-u", root.ptyScript, String(root.termCols), String(root.termRows)]
        stdout: SplitParser {
            onRead: line => {
                if (!line) return;
                try {
                    var d = JSON.parse(line);
                    if (d.html !== undefined) screenText.text = d.html;
                    if (d.alt !== undefined) root.inTui = Boolean(d.alt);
                    if (d.cmd !== undefined) root.activeCmd = String(d.cmd);
                    if (d.empty !== undefined) {
                        root.promptEmpty = Boolean(d.empty);
                        root._hasTyped = !root.promptEmpty;
                    }
                    if (d.cwd) root.cwd = String(d.cwd);
                } catch (e) {}
            }
        }
        onStarted: resizeDebounce.restart()
    }

    onVisibleChanged: {
        if (visible) {
            root._hasTyped = false;
            computeGrid();
            resizeDebounce.restart();
            Qt.callLater(function() { if (root.visible) termScope.forceActiveFocus(); });
        } else {
            root._hasTyped = false;
            termScope.focus = false;
        }
    }

    Item {
        id: termScope
        anchors.fill: parent
        focus: true
        onActiveFocusChanged: if (activeFocus) root.requestFocus()

        HoverHandler { cursorShape: Qt.IBeamCursor }
        TapHandler {
            onTapped: {
                root.requestFocus();
                termScope.forceActiveFocus();
            }
        }

        Keys.onPressed: event => {
            var ctrl = Boolean(event.modifiers & Qt.ControlModifier);
            var alt = Boolean(event.modifiers & Qt.AltModifier);
            var shift = Boolean(event.modifiers & Qt.ShiftModifier);

            // Alt+Left / Alt+Right switches notch pages cleanly
            if (alt && !ctrl && event.key === Qt.Key_Left) {
                root.prevPageRequested();
                event.accepted = true;
                return;
            }
            if (alt && !ctrl && event.key === Qt.Key_Right) {
                root.nextPageRequested();
                event.accepted = true;
                return;
            }
            // Ctrl+Shift+V pastes clipboard
            if (ctrl && shift && event.key === Qt.Key_V) {
                root._hasTyped = true;
                root.pasteClipboard();
                event.accepted = true;
                return;
            }
            // Ctrl+A..Z control codes (Ctrl+C, Ctrl+D, Ctrl+L, Ctrl+R, etc.)
            if (ctrl && !alt && event.key >= Qt.Key_A && event.key <= Qt.Key_Z) {
                var code = (event.key - Qt.Key_A) + 1;
                if (code === 3 || code === 4 || code === 12 || code === 21) root._hasTyped = false;
                var h = code.toString(16);
                root.sendHex(h.length < 2 ? ("0" + h) : h);
                event.accepted = true;
                return;
            }
            if (ctrl && event.key === Qt.Key_BracketLeft) { root.sendHex("1b"); event.accepted = true; return; }
            if (ctrl && event.key === Qt.Key_Backslash) { root.sendHex("1c"); event.accepted = true; return; }
            if (ctrl && event.key === Qt.Key_BracketRight) { root.sendHex("1d"); event.accepted = true; return; }
            if (ctrl && event.key === Qt.Key_Space) { root.sendHex("00"); event.accepted = true; return; }

            // Special keys
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                if (!shift) root._hasTyped = false;
                root.sendHex(shift ? "1b 0d" : "0d");
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Backspace) { root.sendHex("7f"); event.accepted = true; return; }
            if (event.key === Qt.Key_Tab) { root.sendHex("09"); event.accepted = true; return; }
            if (event.key === Qt.Key_Backtab) { root.sendStr("\x1b[Z"); event.accepted = true; return; }
            if (event.key === Qt.Key_Escape) {
                if (root.inTui || root.running) {
                    root.sendHex("1b");
                    event.accepted = true;
                } else if (root._hasTyped || !root.promptEmpty) {
                    // Clear current draft line & unfocus so Left/Right immediately switch pages
                    root._hasTyped = false;
                    root.sendHex("15");
                    termScope.focus = false;
                    event.accepted = true;
                } else {
                    termScope.focus = false;
                    event.accepted = false;
                }
                return;
            }
            if (event.key === Qt.Key_Up) { root.sendStr("\x1b[A"); event.accepted = true; return; }
            if (event.key === Qt.Key_Down) { root.sendStr("\x1b[B"); event.accepted = true; return; }
            if (event.key === Qt.Key_Right) {
                if (!root.inTui && !root.running && !root._hasTyped) {
                    root.nextPageRequested();
                } else {
                    root.sendStr("\x1b[C");
                }
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Left) {
                if (!root.inTui && !root.running && !root._hasTyped) {
                    root.prevPageRequested();
                } else {
                    root.sendStr("\x1b[D");
                }
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Home) { root.sendStr("\x1b[H"); event.accepted = true; return; }
            if (event.key === Qt.Key_End) { root.sendStr("\x1b[F"); event.accepted = true; return; }
            if (event.key === Qt.Key_Delete) { root.sendStr("\x1b[3~"); event.accepted = true; return; }
            if (event.key === Qt.Key_Insert) { root.sendStr("\x1b[2~"); event.accepted = true; return; }
            if (event.key === Qt.Key_PageUp) { root.sendStr("\x1b[5~"); event.accepted = true; return; }
            if (event.key === Qt.Key_PageDown) { root.sendStr("\x1b[6~"); event.accepted = true; return; }

            // Printable text (handles AZERTY, Shift, AltGr, UTF-8)
            if (event.text && event.text.length > 0 && !ctrl) {
                root._hasTyped = true;
                if (alt && event.text.length === 1 && event.text.charCodeAt(0) < 128) {
                    root.sendStr("\x1b" + event.text);
                } else {
                    root.sendStr(event.text);
                }
                event.accepted = true;
            }
        }

        Item {
            id: termBox
            anchors.fill: parent
            anchors.leftMargin: 4
            anchors.rightMargin: 4
            anchors.topMargin: 2
            anchors.bottomMargin: 2
            clip: true
            onWidthChanged: root.computeGrid()
            onHeightChanged: root.computeGrid()

            Text {
                id: screenText
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: 4
                anchors.rightMargin: 4
                anchors.topMargin: 2
                textFormat: Text.RichText
                wrapMode: Text.NoWrap
                color: "#E5E7EB"
                font.family: "Noto Sans Mono"
                font.pixelSize: root.inTui ? 10 : 11
                lineHeight: 1.12
                text: ""
            }
        }
    }

    // Subtle hover-only corner actions (reset / pop out to Foot)
    Row {
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: 2
        anchors.rightMargin: 4
        spacing: 4
        opacity: cornerHover.hovered ? 1.0 : 0.0
        Behavior on opacity { NumberAnimation { duration: 130 } }
        HoverHandler { id: cornerHover }

        Rectangle {
            width: 20; height: 20; radius: 10
            color: rstMa.containsMouse ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.06)
            Text {
                anchors.centerIn: parent
                text: "refresh"
                font.family: "Material Symbols Rounded"; font.pixelSize: 12
                color: rstMa.containsMouse ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.72)
            }
            MouseArea {
                id: rstMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                onClicked: root.resetSession()
            }
        }

        Rectangle {
            width: 20; height: 20; radius: 10
            color: extMa.containsMouse ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.06)
            Text {
                anchors.centerIn: parent
                text: "open_in_new"
                font.family: "Material Symbols Rounded"; font.pixelSize: 12
                color: extMa.containsMouse ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.72)
            }
            MouseArea {
                id: extMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                onClicked: root.handoffToFoot()
            }
        }
    }
}
