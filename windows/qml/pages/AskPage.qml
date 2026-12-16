import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import "../components"

Item {
    id: root

    property int modelIdx: 0
    property bool modelPickerOpen: false
    property bool skillsOpen: false
    property bool sessionsOpen: false
    property bool accountsOpen: false
    property string sessionId: ""
    property string sessionKey: ""
    property string currentReqId: ""
    property string statusText: ""
    property string lastRoute: ""
    property string liveReply: ""
    property string errorText: ""
    property string lastPrompt: ""
    property var promptHistory: []
    property int historyIdx: -1
    property string historyDraft: ""
    property bool streaming: false
    property bool ttsOn: false
    property bool recording: false
    property bool transcribing: false
    readonly property bool speaking: false
    readonly property bool capturingScreen: false
    property string ctxWin: ""
    property string ctxText: ""
    property string ctxImage: ""
    property var messages: []

    property var skillsList: []
    property bool skillsLoading: false
    property var sessionsList: []
    property bool sessionsLoading: false
    property var accountsData: ({ active_email: "", plan: "", quota_summary: "", accounts: [] })
    property bool accountsLoading: false

    readonly property string helperPath: Quickshell.env("HOME") + "/.config/quickshell/jimmy/helper.py"
    readonly property string agyAccountsPath: Quickshell.env("HOME") + "/.local/bin/agy-accounts"

    readonly property color accent: "#f5f5f7"
    readonly property color softAccent: "#ffffff"
    readonly property color geminiGlow: "#93c5fd"
    readonly property color liveGreen: "#30D158"
    readonly property color recRed: "#FF453A"

    readonly property bool hasCtx: ctxText.length > 0 || ctxWin.length > 0 || ctxImage.length > 0
    readonly property bool inputFocused: promptInput.activeFocus
    readonly property bool hasError: errorText.length > 0
    readonly property bool hasChat: messages.length > 0 || liveReply.length > 0 || errorText.length > 0 || streaming
    readonly property bool anyPanelOpen: modelPickerOpen || skillsOpen || sessionsOpen || accountsOpen
    readonly property bool showBody: hasChat || anyPanelOpen || (paletteOpen && filteredPalette.length > 0)

    readonly property var models: [
        { label: "G4 Neon", tag: "Fast · High", id: "gemini-4-neon-high", engine: "auto" },
        { label: "G4 Carbon", tag: "Light · Low", id: "gemini-4-carbon-low", engine: "auto" },
        { label: "G4 Hydrogen", tag: "Deep Pro", id: "gemini-4-hydrogen-high", engine: "auto" },
        { label: "Claude Sonnet", tag: "5.5 High", id: "claude-sonnet-5-5-high", engine: "auto" },
        { label: "Claude Opus", tag: "5.5 High", id: "claude-opus-5-5-high", engine: "auto" },
        { label: "Free Auto", tag: "FCC · chain", id: "claude-sonnet-5-5", engine: "fcc" },
        { label: "Kimi K3", tag: "NVIDIA NIM", id: "nvidia_nim/moonshotai/kimi-k3.1-pro", engine: "fcc" },
        { label: "Gemini 3.5", tag: "Google", id: "gemini/models/gemini-3.5-flash", engine: "fcc" },
        { label: "Groq OSS", tag: "Fast", id: "groq/openai/gpt-oss-120b", engine: "fcc" },
        { label: "CF OSS", tag: "Cloudflare", id: "cloudflare/@cf/openai/gpt-oss-120b", engine: "fcc" },
        { label: "Big Pickle", tag: "OpenCode Zen", id: "opencode_zen/big-pickle", engine: "fcc" }
    ]

    readonly property var paletteCommands: [
        { cmd: "/new", title: "New Chat", icon: "edit_square", desc: "Start a fresh session", badge: "RESET" },
        { cmd: "/skills", title: "Skills", icon: "tune", desc: "Toggle skills ON / OFF", badge: "TOGGLE" },
        { cmd: "/session", title: "History", icon: "history", desc: "Browse past chats", badge: "CHATS" },
        { cmd: "/account", title: "Gemini Account", icon: "switch_account", desc: "Switch Google account", badge: "AUTH" },
        { cmd: "/exit", title: "Close", icon: "close", desc: "Hide the notch", badge: "ESC" }
    ]

    property int paletteSelectedIdx: 0
    property bool paletteNavigated: false
    readonly property bool paletteOpen: !root.anyPanelOpen && !root.streaming && promptInput.text.indexOf("/") === 0 && promptInput.text.indexOf(" ") < 0
    readonly property var filteredPalette: {
        var q = promptInput.text.toLowerCase().trim();
        if (!q || q.indexOf("/") !== 0) return [];
        var out = [];
        for (var i = 0; i < paletteCommands.length; i++) {
            var item = paletteCommands[i];
            var sub = q.substring(1);
            if (item.cmd.toLowerCase().indexOf(q) >= 0 || item.title.toLowerCase().indexOf(sub) >= 0 || item.desc.toLowerCase().indexOf(sub) >= 0) {
                out.push(item);
            }
        }
        return out;
    }

    signal closeRequested()
    signal pageSwitchRequested(int idx)
    signal prevPageRequested()
    signal nextPageRequested()
    signal toastRequested(string title, string sub, string icon, color accent)
    signal prefsDirty()

    function closePanels() {
        modelPickerOpen = false;
        skillsOpen = false;
        sessionsOpen = false;
        accountsOpen = false;
    }

    function focusInput() {
        if (!promptInput.activeFocus) promptInput.forceActiveFocus();
    }

    function blurInput() {
        promptInput.focus = false;
    }

    function setInputText(t) {
        if (String(t || "").length > 0) closePanels();
        promptInput.text = String(t || "");
        promptInput.cursorPosition = promptInput.text.length;
        focusInput();
    }

    function formatAgo(ts) {
        var sec = Math.max(0, Math.floor(Date.now() / 1000 - Number(ts || 0)));
        if (sec < 60) return "now";
        if (sec < 3600) return Math.floor(sec / 60) + "m";
        if (sec < 86400) return Math.floor(sec / 3600) + "h";
        return Math.floor(sec / 86400) + "d";
    }

    function openSkillsPanel() {
        closePanels();
        promptInput.text = "";
        skillsOpen = true;
        refreshSkills();
    }

    function openSessionsPanel() {
        closePanels();
        promptInput.text = "";
        sessionsOpen = true;
        refreshSessions();
    }

    function openAccountsPanel() {
        closePanels();
        promptInput.text = "";
        accountsOpen = true;
        refreshAccounts();
    }

    function refreshSkills() {
        if (skillsProc.running) skillsProc.running = false;
        skillsLoading = true;
        skillsProc.buf = "";
        skillsProc.command = ["python3", root.helperPath, "plugins"];
        skillsProc.running = true;
    }

    function toggleSkill(name, nextEnabled) {
        if (skillToggleProc.running) skillToggleProc.running = false;
        skillToggleProc.targetName = name;
        skillToggleProc.targetState = nextEnabled;
        skillToggleProc.buf = "";
        skillToggleProc.command = ["python3", root.helperPath, "skill-toggle", name, nextEnabled ? "on" : "off"];
        skillToggleProc.running = true;
    }

    function refreshSessions() {
        if (sessionsProc.running) sessionsProc.running = false;
        sessionsLoading = true;
        sessionsProc.buf = "";
        sessionsProc.command = ["python3", root.helperPath, "sessions-list"];
        sessionsProc.running = true;
    }

    function loadSession(skey) {
        if (!skey) return;
        if (sessionLoadProc.running) sessionLoadProc.running = false;
        sessionLoadProc.targetKey = skey;
        sessionLoadProc.buf = "";
        sessionLoadProc.command = ["python3", root.helperPath, "sessions-load", skey];
        sessionLoadProc.running = true;
    }

    function refreshAccounts() {
        if (accountsProc.running) accountsProc.running = false;
        accountsLoading = true;
        accountsProc.buf = "";
        accountsProc.command = [root.agyAccountsPath, "list"];
        accountsProc.running = true;
    }

    function switchAccount(email) {
        if (!email || accountSwitchProc.running) return;
        accountSwitchProc.targetEmail = email;
        accountSwitchProc.buf = "";
        accountSwitchProc.command = [root.agyAccountsPath, "switch", email];
        accountSwitchProc.running = true;
    }

    function addAccount() {
        Quickshell.execDetached([root.agyAccountsPath, "add"]);
        root.toastRequested("AI Account", "Enter your API key in popup or /key", "person_add", root.geminiGlow);
    }

    function toggleMic() {
        if (root.transcribing) return;
        if (!root.recording) {
            if (voiceStartProc.running) voiceStartProc.running = false;
            root.recording = true;
            voiceStartProc.command = ["python3", root.helperPath, "voice-start"];
            voiceStartProc.running = true;
        } else {
            root.recording = false;
            root.transcribing = true;
            if (voiceStopProc.running) voiceStopProc.running = false;
            voiceStopProc.buf = "";
            voiceStopProc.command = ["python3", root.helperPath, "voice-stop"];
            voiceStopProc.running = true;
        }
    }

    function newSession() {
        if (askProc.running) askProc.running = false;
        streaming = false;
        closePanels();
        sessionId = "";
        sessionKey = "";
        lastRoute = "";
        statusText = "";
        liveReply = "";
        errorText = "";
        ctxWin = "";
        ctxText = "";
        ctxImage = "";
        messages = [];
        promptInput.text = "";
        if (!promptInput.activeFocus) promptInput.forceActiveFocus();
    }

    function appendMessage(role, text) {
        var next = messages.slice();
        next.push({ role: role, text: text });
        if (next.length > 24) next = next.slice(next.length - 24);
        messages = next;
        scrollBottomTimer.restart();
    }

    function submitPrompt(text) {
        promptInput.text = text;
        submit();
    }

    function attachDropped(urls) {
        if (!urls || urls.length === 0) return;
        var paths = [];
        var names = [];
        var imgPath = "";
        for (var i = 0; i < urls.length; i++) {
            var p = String(urls[i] || "").trim();
            if (!p) continue;
            if (p.indexOf("file://") === 0) p = decodeURIComponent(p.substring(7));
            paths.push(p);
            var nm = p.split("/").pop() || p;
            names.push(nm);
            if (!imgPath && /\.(png|jpe?g|webp|gif|bmp)$/i.test(p)) imgPath = p;
        }
        if (paths.length === 0) return;
        root.ctxWin = "Dropped: " + names.join(", ");
        root.ctxText = "Attached file(s):\n" + paths.join("\n");
        root.ctxImage = imgPath;
        appendMessage("assistant", "Attached: " + names.join(", ") + "\nChnou bghiti ndir bih?");
        if (!promptInput.activeFocus) promptInput.forceActiveFocus();
    }

    function submit() {
        var q = promptInput.text.trim();
        if (!q) return;
        var low = q.toLowerCase();
        if (low === "/clear" || low === "/new") {
            newSession();
            return;
        }
        if (low === "/skills") {
            openSkillsPanel();
            return;
        }
        if (low === "/session" || low === "/sessions" || low === "/history") {
            openSessionsPanel();
            return;
        }
        if (low === "/account" || low === "/accounts" || low === "/gemini") {
            openAccountsPanel();
            return;
        }
        if (low === "/exit") {
            promptInput.text = "";
            closeRequested();
            return;
        }
        if (askProc.running) askProc.running = false;
        closePanels();
        lastPrompt = q;
        var nextHist = promptHistory.slice();
        if (nextHist.length === 0 || nextHist[nextHist.length - 1] !== q) {
            nextHist.push(q);
            if (nextHist.length > 50) nextHist = nextHist.slice(nextHist.length - 50);
        }
        promptHistory = nextHist;
        historyIdx = -1;
        historyDraft = "";
        promptInput.text = "";
        if (!promptInput.activeFocus) promptInput.forceActiveFocus();
        var fullQ = q;
        var displayQ = q;
        var attachedImg = root.ctxImage;
        if (root.hasCtx) {
            var hdr = root.ctxWin ? ("[Window: " + root.ctxWin + "]") : "[Context]";
            fullQ = hdr + (root.ctxText ? ("\n" + root.ctxText) : "") + "\n\n" + q;
            displayQ = q + (attachedImg ? " · [vision]" : " · [ctx]");
            root.ctxWin = "";
            root.ctxText = "";
            root.ctxImage = "";
        }
        if (!root.sessionKey) root.sessionKey = "ask_" + Date.now();
        appendMessage("user", displayQ);
        liveReply = "";
        errorText = "";
        statusText = "Gemini AI...";
        streaming = true;

        var selModel = root.models[root.modelIdx] || root.models[0];
        root.currentReqId = "req_" + Date.now();
        var cmd = [
            "python3", root.helperPath, "ask",
            "--req-id", root.currentReqId,
            "--mode", "ask",
            "--engine", (selModel.engine || "auto"),
            "--model", selModel.id,
            "--agy-model", selModel.id,
            "--session-key", root.sessionKey
        ];
        if (attachedImg) {
            cmd.push("--image");
            cmd.push(attachedImg);
        }
        if (root.sessionId) {
            cmd.push("--session");
            cmd.push(root.sessionId);
        }
        if (root.messages.length > 0) {
            cmd.push("--history");
            cmd.push(JSON.stringify(root.messages.slice(-6)));
        }
        cmd.push(fullQ);
        askProc.command = cmd;
        askProc.running = true;
        askWatchdog.restart();
    }

    Timer {
        id: askWatchdog
        interval: 125000; repeat: false
        onTriggered: {
            if (root.streaming) {
                if (askProc.running) askProc.running = false;
                root.streaming = false;
                root.statusText = "";
                root.errorText = "Request timed out (125s UI guard)";
            }
        }
    }

    Timer {
        id: scrollBottomTimer
        interval: 20; repeat: false
        onTriggered: chatFlick.contentY = Math.max(0, chatFlick.contentHeight - chatFlick.height)
    }

    Process {
        id: askProc
        stdout: SplitParser {
            onRead: line => {
                var s = line.trim();
                if (!s) return;
                try {
                    var msg = JSON.parse(s);
                    if (msg.req_id && root.currentReqId && String(msg.req_id) !== root.currentReqId) return;
                    if (msg.session) root.sessionId = String(msg.session);
                    if (msg.route) root.lastRoute = String(msg.route);
                    if (msg.status) {
                        root.statusText = String(msg.status);
                    } else if (msg.delta !== undefined) {
                        root.statusText = "";
                        root.liveReply += msg.delta;
                        scrollBottomTimer.restart();
                    } else if (msg.error) {
                        askWatchdog.stop();
                        root.statusText = "";
                        root.errorText = msg.error;
                        root.streaming = false;
                    } else if (msg.done) {
                        askWatchdog.stop();
                        root.statusText = "";
                        if (root.liveReply.trim().length > 0) {
                            root.appendMessage("assistant", root.liveReply.trim());
                            root.liveReply = "";
                        }
                        root.streaming = false;
                    }
                } catch (e) {}
            }
        }
        onExited: {
            askWatchdog.stop();
            if (root.liveReply.trim().length > 0) {
                root.appendMessage("assistant", root.liveReply.trim());
                root.liveReply = "";
            }
            root.streaming = false;
            root.statusText = "";
        }
    }

    Process { id: copyProc }

    Process { id: voiceStartProc }

    Process {
        id: voiceStopProc
        property string buf: ""
        stdout: SplitParser { onRead: l => { voiceStopProc.buf += l; } }
        onExited: {
            root.transcribing = false;
            try {
                var res = JSON.parse(voiceStopProc.buf || "{}");
                if (res.text && String(res.text).trim().length > 0) {
                    var spoken = String(res.text).trim();
                    promptInput.text = promptInput.text.trim().length > 0
                        ? (promptInput.text.trim() + " " + spoken)
                        : spoken;
                    promptInput.cursorPosition = promptInput.text.length;
                    promptInput.forceActiveFocus();
                } else if (res.error) {
                    root.toastRequested("Mic", String(res.error), "mic_off", root.recRed);
                }
            } catch (e) {
                root.toastRequested("Mic", "Could not transcribe audio", "mic_off", root.recRed);
            }
        }
    }

    Process {
        id: skillsProc
        property string buf: ""
        stdout: SplitParser { onRead: l => { skillsProc.buf += l; } }
        onExited: {
            root.skillsLoading = false;
            try {
                var arr = JSON.parse(skillsProc.buf || "[]");
                if (Array.isArray(arr)) root.skillsList = arr;
            } catch (e) {}
        }
    }

    Process {
        id: skillToggleProc
        property string targetName: ""
        property bool targetState: true
        property string buf: ""
        stdout: SplitParser { onRead: l => { skillToggleProc.buf += l; } }
        onExited: {
            try {
                var res = JSON.parse(skillToggleProc.buf || "{}");
                if (res.ok) {
                    var updated = [];
                    for (var i = 0; i < root.skillsList.length; i++) {
                        var it = Object.assign({}, root.skillsList[i]);
                        if (it.name === skillToggleProc.targetName) it.enabled = skillToggleProc.targetState;
                        updated.push(it);
                    }
                    root.skillsList = updated;
                    root.toastRequested("Skill", skillToggleProc.targetName + (skillToggleProc.targetState ? " ON" : " OFF"), "tune", skillToggleProc.targetState ? root.liveGreen : "#9ca3af");
                }
            } catch (e) {}
        }
    }

    Process {
        id: sessionsProc
        property string buf: ""
        stdout: SplitParser { onRead: l => { sessionsProc.buf += l; } }
        onExited: {
            root.sessionsLoading = false;
            try {
                var arr = JSON.parse(sessionsProc.buf || "[]");
                if (Array.isArray(arr)) root.sessionsList = arr;
            } catch (e) {}
        }
    }

    Process {
        id: sessionLoadProc
        property string targetKey: ""
        property string buf: ""
        stdout: SplitParser { onRead: l => { sessionLoadProc.buf += l; } }
        onExited: {
            try {
                var arr = JSON.parse(sessionLoadProc.buf || "[]");
                if (Array.isArray(arr)) {
                    var loaded = [];
                    for (var i = 0; i < arr.length; i++) {
                        loaded.push({ role: arr[i].role || "user", text: arr[i].content || "" });
                    }
                    root.messages = loaded;
                    root.sessionKey = sessionLoadProc.targetKey;
                    root.sessionId = "";
                    root.errorText = "";
                    root.liveReply = "";
                    root.sessionsOpen = false;
                    scrollBottomTimer.restart();
                    promptInput.forceActiveFocus();
                }
            } catch (e) {}
        }
    }

    Process {
        id: accountsProc
        property string buf: ""
        stdout: SplitParser { onRead: l => { accountsProc.buf += l; } }
        onExited: {
            root.accountsLoading = false;
            try {
                var d = JSON.parse(accountsProc.buf || "{}");
                if (d && d.ok) root.accountsData = d;
            } catch (e) {}
        }
    }

    Process {
        id: accountSwitchProc
        property string targetEmail: ""
        property string buf: ""
        stdout: SplitParser { onRead: l => { accountSwitchProc.buf += l; } }
        onExited: {
            try {
                var res = JSON.parse(accountSwitchProc.buf || "{}");
                if (res.ok) {
                    root.sessionId = "";
                    root.toastRequested("Gemini Account", res.active_email || accountSwitchProc.targetEmail, "switch_account", root.liveGreen);
                    root.refreshAccounts();
                } else {
                    root.toastRequested("Account Error", res.error || "Switch failed", "error", root.recRed);
                }
            } catch (e) {}
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: root.showBody ? 7 : 8

        // 1) Sleek Seamless Dark WaterGlass Prompt Capsule (blends directly into obsidian Notch!)
        WaterGlass {
            id: promptCapsule
            Layout.fillWidth: true
            Layout.preferredHeight: root.showBody ? 38 : 42
            radius: Layout.preferredHeight * 0.5
            borderless: !root.recording
            active: promptInput.activeFocus || root.streaming || root.recording
            hovered: capsuleHover.hovered
            tintColor: root.recording ? root.recRed : "#ffffff"
            baseAlpha: 0.05
            hoverAlpha: 0.08
            activeAlpha: root.recording ? 0.16 : 0.09

            HoverHandler { id: capsuleHover }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.IBeamCursor
                onClicked: promptInput.forceActiveFocus()
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 15
                anchors.rightMargin: 7
                spacing: 6

                TextInput {
                    id: promptInput
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    leftPadding: 1
                    color: "#ffffff"
                    selectionColor: "#6366f1"
                    selectedTextColor: "#ffffff"
                    selectByMouse: true
                    inputMethodHints: Qt.ImhNoPredictiveText
                    font.family: "SF Pro Text"
                    font.pixelSize: 13
                    font.weight: Font.Medium
                    clip: true
                    verticalAlignment: TextInput.AlignVCenter
                    onTextChanged: {
                        if (text.length > 0 && root.anyPanelOpen) root.closePanels();
                        root.paletteSelectedIdx = 0;
                        root.paletteNavigated = false;
                    }

                    Text {
                        anchors.fill: parent
                        leftPadding: 1
                        verticalAlignment: Text.AlignVCenter
                        text: root.recording
                            ? "Listening... click mic to stop"
                            : (root.transcribing ? "Transcribing voice..." : "Ask Gemini anything...")
                        color: root.recording ? "#fca5a5" : (promptInput.activeFocus ? Qt.rgba(1, 1, 1, 0.34) : Qt.rgba(1, 1, 1, 0.48))
                        font.family: promptInput.font.family
                        font.pixelSize: promptInput.font.pixelSize
                        font.weight: Font.Normal
                        visible: !promptInput.text
                        elide: Text.ElideRight
                    }

                    Keys.onPressed: event => {
                        if (root.paletteOpen && root.filteredPalette.length > 0) {
                            if (event.key === Qt.Key_Down || event.key === Qt.Key_Right) {
                                root.paletteSelectedIdx = (root.paletteSelectedIdx + 1) % root.filteredPalette.length;
                                root.paletteNavigated = true;
                                event.accepted = true;
                                return;
                            } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Left) {
                                root.paletteSelectedIdx = (root.paletteSelectedIdx - 1 + root.filteredPalette.length) % root.filteredPalette.length;
                                root.paletteNavigated = true;
                                event.accepted = true;
                                return;
                            } else if (event.key === Qt.Key_Escape) {
                                promptInput.text = "";
                                event.accepted = true;
                                return;
                            } else if (event.key === Qt.Key_Tab) {
                                var tidx = Math.max(0, Math.min(root.paletteSelectedIdx, root.filteredPalette.length - 1));
                                var tsel = root.filteredPalette[tidx];
                                if (tsel) {
                                    promptInput.text = tsel.cmd;
                                    promptInput.cursorPosition = promptInput.text.length;
                                    event.accepted = true;
                                    return;
                                }
                            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                var idx = Math.max(0, Math.min(root.paletteSelectedIdx, root.filteredPalette.length - 1));
                                var sel = root.filteredPalette[idx];
                                if (sel) {
                                    root.submitPrompt(sel.cmd);
                                    event.accepted = true;
                                    return;
                                }
                            }
                        }
                        if (event.key === Qt.Key_Left && (promptInput.text.length === 0 || (event.modifiers & Qt.AltModifier))) {
                            root.prevPageRequested();
                            event.accepted = true;
                            return;
                        } else if (event.key === Qt.Key_Right && (promptInput.text.length === 0 || (event.modifiers & Qt.AltModifier))) {
                            root.nextPageRequested();
                            event.accepted = true;
                            return;
                        }
                        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_K) {
                            promptInput.text = "/";
                            promptInput.cursorPosition = 1;
                            root.closePanels();
                            event.accepted = true;
                        } else if ((event.modifiers & Qt.ControlModifier) && event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
                            root.pageSwitchRequested(event.key - Qt.Key_1);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Up && root.promptHistory.length > 0) {
                            if (root.historyIdx === -1) {
                                root.historyDraft = promptInput.text;
                                root.historyIdx = root.promptHistory.length - 1;
                            } else if (root.historyIdx > 0) {
                                root.historyIdx = root.historyIdx - 1;
                            }
                            promptInput.text = root.promptHistory[root.historyIdx];
                            promptInput.cursorPosition = promptInput.text.length;
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Down && root.historyIdx >= 0) {
                            if (root.historyIdx < root.promptHistory.length - 1) {
                                root.historyIdx = root.historyIdx + 1;
                                promptInput.text = root.promptHistory[root.historyIdx];
                            } else {
                                root.historyIdx = -1;
                                promptInput.text = root.historyDraft;
                            }
                            promptInput.cursorPosition = promptInput.text.length;
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Escape) {
                            if (root.anyPanelOpen) root.closePanels();
                            else { promptInput.focus = false; root.closeRequested(); }
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            root.submit();
                            event.accepted = true;
                        }
                    }
                }

                // Mic Voice-to-Text Button
                Item {
                    visible: !root.streaming
                    Layout.preferredWidth: 26
                    Layout.preferredHeight: 26
                    Layout.alignment: Qt.AlignVCenter
                    scale: micMa.pressed ? 0.86 : (micH.hovered ? 1.1 : 1.0)
                    Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                    HoverHandler { id: micH }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 24; height: 24; radius: 12
                        color: root.recording
                            ? Qt.rgba(1, 0.27, 0.23, 0.28)
                            : (root.transcribing ? Qt.rgba(0.58, 0.77, 0.99, 0.20) : (micH.hovered ? Qt.rgba(1, 1, 1, 0.11) : "transparent"))
                        border.width: root.recording ? 1 : 0
                        border.color: root.recRed
                        Behavior on color { ColorAnimation { duration: 140 } }

                        SequentialAnimation on opacity {
                            running: root.visible && (root.recording || root.transcribing)
                            loops: Animation.Infinite
                            NumberAnimation { from: 1.0; to: 0.45; duration: 480; easing.type: Easing.InOutSine }
                            NumberAnimation { from: 0.45; to: 1.0; duration: 480; easing.type: Easing.InOutSine }
                        }
                    }

                    // GPU-Bezier Apple SF Microphone (Shape.CurveRenderer)
                    Shape {
                        id: micShape
                        visible: !root.recording && !root.transcribing
                        anchors.centerIn: parent
                        width: 16; height: 17
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true
                        readonly property color col: micH.hovered ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.78)
                        ShapePath {
                            fillColor: "transparent"; strokeColor: micShape.col
                            strokeWidth: 1.65; capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                            PathSvg { path: "M5.4 4.8 C5.4 3.2 6.6 2.0 8.0 2.0 C9.4 2.0 10.6 3.2 10.6 4.8 V8.2 C10.6 9.8 9.4 11.0 8.0 11.0 C6.6 11.0 5.4 9.8 5.4 8.2 Z" }
                        }
                        ShapePath {
                            fillColor: "transparent"; strokeColor: micShape.col
                            strokeWidth: 1.65; capStyle: ShapePath.RoundCap
                            PathSvg { path: "M3.4 8.2 C3.4 10.9 5.4 13.0 8.0 13.0 C10.6 13.0 12.6 10.9 12.6 8.2 M8.0 13.0 V15.4 M5.8 15.4 H10.2" }
                        }
                    }

                    Text {
                        visible: root.recording || root.transcribing
                        anchors.centerIn: parent
                        text: root.recording ? "graphic_eq" : "hourglass_top"
                        font.family: "Material Symbols Rounded"
                        font.pixelSize: 15
                        color: root.recording ? "#ff6961" : root.geminiGlow
                    }

                    MouseArea {
                        id: micMa
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.toggleMic()
                    }
                }

                // Send / Stop Droplet
                Item {
                    readonly property bool isLit: promptInput.text.length > 0 || root.streaming
                    Layout.preferredWidth: 28
                    Layout.preferredHeight: 28
                    Layout.alignment: Qt.AlignVCenter
                    scale: sendMa.pressed ? 0.86 : (sendH.hovered ? 1.08 : 1.0)
                    Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutBack; easing.overshoot: 1.1 } }
                    HoverHandler { id: sendH }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 26; height: 26; radius: 13
                        color: root.streaming ? root.recRed : (promptInput.text.length > 0 ? "#ffffff" : (sendH.hovered ? Qt.rgba(1, 1, 1, 0.14) : "transparent"))
                        Behavior on color { ColorAnimation { duration: 140 } }
                    }

                    Shape {
                        visible: !root.streaming
                        anchors.centerIn: parent
                        width: 15; height: 15
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true; smooth: true
                        ShapePath {
                            fillColor: "transparent"
                            strokeWidth: 2.0
                            strokeColor: promptInput.text.length > 0 ? "#09090d" : (sendH.hovered ? "#ffffff" : Qt.rgba(1, 1, 1, 0.56))
                            capStyle: ShapePath.RoundCap
                            joinStyle: ShapePath.RoundJoin
                            PathSvg { path: "M7.5 12.2 L7.5 3.3 M3.9 6.9 L7.5 3.2 L11.1 6.9" }
                        }
                    }

                    Rectangle {
                        visible: root.streaming
                        anchors.centerIn: parent
                        width: 9; height: 9; radius: 2.5
                        color: "#ffffff"
                    }

                    MouseArea {
                        id: sendMa
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.streaming) {
                                askWatchdog.stop();
                                askProc.running = false;
                                root.streaming = false;
                                root.statusText = "";
                            } else {
                                root.submit();
                            }
                        }
                    }
                }
            }
        }

        // 2) Dynamic Content Stage (Chat / Slash Commands / Skills / Sessions / Accounts / Models)
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: root.showBody
            visible: root.showBody
            clip: true

            // A) Chat Conversation View
            Flickable {
                id: chatFlick
                anchors.fill: parent
                visible: root.hasChat && !root.anyPanelOpen && !root.paletteOpen
                clip: true
                contentWidth: width
                contentHeight: chatCol.implicitHeight + 6
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: chatCol
                    width: chatFlick.width
                    spacing: 7

                    Repeater {
                        model: root.messages
                        delegate: WaterGlass {
                            id: msgBubble
                            required property var modelData
                            readonly property bool isUser: modelData.role === "user"
                            readonly property real maxBubbleW: Math.max(100, Math.round(chatCol.width * (isUser ? 0.84 : 0.96)))
                            width: Math.min(maxBubbleW, Math.ceil(msgTxt.contentWidth) + (isUser ? 24 : 30))
                            height: Math.ceil(msgTxt.contentHeight) + 16
                            anchors.right: isUser ? parent.right : undefined
                            radius: 15
                            borderless: !isUser
                            active: isUser
                            hovered: msgHov.hovered
                            tintColor: "#ffffff"
                            baseAlpha: 0.055
                            hoverAlpha: 0.105
                            activeAlpha: 0.15
                            HoverHandler { id: msgHov }

                            Rectangle {
                                visible: !msgBubble.isUser
                                width: 2.2
                                height: Math.max(12, parent.height - 16)
                                radius: 1.1
                                anchors.left: parent.left
                                anchors.leftMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                color: root.geminiGlow
                                opacity: 0.72
                            }

                            Text {
                                id: msgTxt
                                x: msgBubble.isUser ? 12 : 16
                                y: 8
                                width: msgBubble.maxBubbleW - (msgBubble.isUser ? 24 : 30)
                                wrapMode: Text.Wrap
                                textFormat: Text.PlainText
                                lineHeight: 1.3
                                text: modelData.text
                                color: "#ffffff"
                                font.family: "SF Pro Text"
                                font.pixelSize: 12
                            }

                            Text {
                                visible: !msgBubble.isUser
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.topMargin: 5
                                anchors.rightMargin: 7
                                text: "content_copy"
                                font.family: "Material Symbols Rounded"
                                font.pixelSize: 11
                                color: Qt.rgba(1, 1, 1, 0.72)
                                opacity: msgHov.hovered ? 0.85 : 0.0
                                Behavior on opacity { NumberAnimation { duration: 130 } }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    copyProc.command = ["wl-copy", modelData.text];
                                    copyProc.running = true;
                                    root.toastRequested("Copied", "Message copied", "content_copy", root.softAccent);
                                }
                            }
                        }
                    }

                    // Live Streaming / Thinking / Error Card
                    WaterGlass {
                        readonly property real maxBubbleW: Math.max(100, Math.round(chatCol.width * 0.96))
                        readonly property bool thinkingOnly: root.streaming && root.liveReply.length === 0 && root.errorText.length === 0
                        visible: root.streaming || root.liveReply.length > 0 || root.errorText.length > 0
                        width: thinkingOnly
                            ? Math.min(maxBubbleW, thinkRow.implicitWidth + 24)
                            : Math.min(maxBubbleW, Math.ceil(liveTxt.contentWidth) + 30)
                        height: thinkingOnly ? 32 : (Math.ceil(liveTxt.contentHeight) + 16)
                        radius: 15
                        borderless: root.errorText.length === 0
                        active: root.errorText.length > 0
                        tintColor: root.errorText.length > 0 ? root.recRed : root.geminiGlow
                        baseAlpha: 0.06
                        activeAlpha: 0.16

                        Row {
                            id: thinkRow
                            visible: parent.thinkingOnly
                            anchors.centerIn: parent
                            spacing: 7

                            Row {
                                spacing: 4
                                anchors.verticalCenter: parent.verticalCenter
                                Repeater {
                                    model: 3
                                    delegate: Rectangle {
                                        required property int index
                                        width: 5; height: 5; radius: 2.5
                                        color: root.geminiGlow
                                        opacity: 0.35
                                        SequentialAnimation on opacity {
                                            running: root.visible && root.streaming && root.liveReply.length === 0
                                            loops: Animation.Infinite
                                            PauseAnimation { duration: index * 140 }
                                            NumberAnimation { from: 0.28; to: 1.0; duration: 360; easing.type: Easing.InOutSine }
                                            NumberAnimation { from: 1.0; to: 0.28; duration: 360; easing.type: Easing.InOutSine }
                                            PauseAnimation { duration: (2 - index) * 140 }
                                        }
                                    }
                                }
                            }

                            Text {
                                text: root.statusText || "Gemini AI..."
                                color: Qt.rgba(1, 1, 1, 0.78)
                                font.family: "SF Pro Text"
                                font.pixelSize: 11
                                font.weight: Font.Medium
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }

                        Rectangle {
                            visible: !parent.thinkingOnly
                            width: 2.2
                            height: Math.max(12, parent.height - 16)
                            radius: 1.1
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            color: root.errorText.length > 0 ? "#ff6961" : root.geminiGlow
                            opacity: 0.8
                        }

                        Text {
                            id: liveTxt
                            visible: !parent.thinkingOnly
                            x: 16; y: 8
                            width: parent.maxBubbleW - 30
                            wrapMode: Text.Wrap
                            textFormat: Text.PlainText
                            lineHeight: 1.3
                            text: root.errorText.length > 0
                                ? ("Error: " + root.errorText)
                                : (root.liveReply + (root.streaming ? " ▍" : ""))
                            color: root.errorText.length > 0 ? "#ffb4ab" : "#ffffff"
                            font.family: "SF Pro Text"
                            font.pixelSize: 12
                        }
                    }
                }
            }

            // B) Redesigned Apple Spotlight Slash Command Grid ('/' or Ctrl+K)
            WaterGlass {
                visible: root.paletteOpen && root.filteredPalette.length > 0
                anchors.fill: parent
                radius: 17
                borderless: true
                baseAlpha: 0.04
                z: 10

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 9
                    spacing: 7

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 16

                        Text {
                            text: "COMMANDS"
                            color: Qt.rgba(1, 1, 1, 0.48)
                            font.family: "SF Pro Text"
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            font.letterSpacing: 1.1
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: "↑↓ select · ↵ run"
                            color: Qt.rgba(1, 1, 1, 0.34)
                            font.family: "SF Pro Text"
                            font.pixelSize: 9
                        }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        columns: 2
                        rowSpacing: 6
                        columnSpacing: 6

                        Repeater {
                            model: root.filteredPalette
                            delegate: WaterGlass {
                                required property var modelData
                                required property int index
                                readonly property bool isSel: index === root.paletteSelectedIdx || palCardH.hovered
                                Layout.fillWidth: true
                                Layout.preferredHeight: 40
                                radius: 13
                                borderless: !isSel
                                active: isSel
                                hovered: palCardH.hovered
                                tintColor: isSel ? root.geminiGlow : "#ffffff"
                                baseAlpha: 0.045
                                hoverAlpha: 0.12
                                activeAlpha: 0.18
                                scale: palCardMa.pressed ? 0.96 : 1.0
                                Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
                                HoverHandler {
                                    id: palCardH
                                    onHoveredChanged: if (hovered) root.paletteSelectedIdx = index
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 9
                                    anchors.rightMargin: 9
                                    spacing: 8

                                    Rectangle {
                                        Layout.preferredWidth: 24
                                        Layout.preferredHeight: 24
                                        radius: 8
                                        color: isSel ? Qt.rgba(0.58, 0.77, 0.99, 0.24) : Qt.rgba(1, 1, 1, 0.08)
                                        Text {
                                            anchors.centerIn: parent
                                            text: modelData.icon
                                            font.family: "Material Symbols Rounded"
                                            font.pixelSize: 14
                                            color: isSel ? "#ffffff" : Qt.rgba(1, 1, 1, 0.78)
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 0
                                        RowLayout {
                                            spacing: 5
                                            Text {
                                                text: modelData.cmd
                                                color: "#ffffff"
                                                font.family: "SF Pro Text"
                                                font.pixelSize: 11
                                                font.weight: Font.Bold
                                            }
                                            Text {
                                                text: modelData.title
                                                color: Qt.rgba(1, 1, 1, 0.62)
                                                font.family: "SF Pro Text"
                                                font.pixelSize: 10
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: modelData.desc
                                            color: isSel ? Qt.rgba(1, 1, 1, 0.74) : Qt.rgba(1, 1, 1, 0.44)
                                            font.family: "SF Pro Text"
                                            font.pixelSize: 9
                                            elide: Text.ElideRight
                                        }
                                    }

                                    Rectangle {
                                        Layout.preferredHeight: 16
                                        Layout.preferredWidth: bdgTxt.implicitWidth + 8
                                        radius: 5
                                        color: isSel ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.06)
                                        Text {
                                            id: bdgTxt
                                            anchors.centerIn: parent
                                            text: modelData.badge
                                            color: isSel ? "#ffffff" : Qt.rgba(1, 1, 1, 0.50)
                                            font.family: "SF Pro Text"
                                            font.pixelSize: 8
                                            font.weight: Font.Bold
                                        }
                                    }
                                }

                                MouseArea {
                                    id: palCardMa
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.submitPrompt(modelData.cmd)
                                }
                            }
                        }
                    }
                }
            }

            // C) Interactive Skills Toggle Panel (/skills)
            WaterGlass {
                visible: root.skillsOpen
                anchors.fill: parent
                radius: 17
                borderless: true
                baseAlpha: 0.04

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 9
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 18
                        spacing: 6

                        Text {
                            text: "SKILLS"
                            color: Qt.rgba(1, 1, 1, 0.55)
                            font.family: "SF Pro Text"
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            font.letterSpacing: 1.0
                        }
                        Text {
                            text: {
                                var onCount = 0;
                                for (var i = 0; i < root.skillsList.length; i++) if (root.skillsList[i].enabled) onCount++;
                                return root.skillsLoading ? "Loading..." : (onCount + "/" + root.skillsList.length + " ON");
                            }
                            color: root.liveGreen
                            font.family: "SF Pro Text"
                            font.pixelSize: 9
                            font.weight: Font.DemiBold
                        }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            width: 18; height: 18; radius: 9
                            color: skClsH.hovered ? Qt.rgba(1, 1, 1, 0.14) : "transparent"
                            HoverHandler { id: skClsH }
                            Text { anchors.centerIn: parent; text: "close"; font.family: "Material Symbols Rounded"; font.pixelSize: 12; color: Qt.rgba(1, 1, 1, 0.72) }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.skillsOpen = false }
                        }
                    }

                    Flickable {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: width
                        contentHeight: skCol.implicitHeight + 4
                        boundsBehavior: Flickable.StopAtBounds

                        Column {
                            id: skCol
                            width: parent.width
                            spacing: 5

                            Repeater {
                                model: root.skillsList
                                delegate: WaterGlass {
                                    required property var modelData
                                    readonly property bool isOn: Boolean(modelData.enabled)
                                    width: skCol.width
                                    height: 34
                                    radius: 11
                                    borderless: true
                                    hovered: skRowH.hovered
                                    baseAlpha: isOn ? 0.065 : 0.03
                                    hoverAlpha: 0.11
                                    HoverHandler { id: skRowH }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 8

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 0
                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.name || ""
                                                color: isOn ? "#ffffff" : Qt.rgba(1, 1, 1, 0.50)
                                                font.family: "SF Pro Text"
                                                font.pixelSize: 11
                                                font.weight: Font.DemiBold
                                                elide: Text.ElideRight
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.description || modelData.category || ""
                                                color: Qt.rgba(1, 1, 1, isOn ? 0.52 : 0.32)
                                                font.family: "SF Pro Text"
                                                font.pixelSize: 9
                                                elide: Text.ElideRight
                                            }
                                        }

                                        // Apple-style Toggle Switch
                                        Rectangle {
                                            Layout.preferredWidth: 32
                                            Layout.preferredHeight: 18
                                            radius: 9
                                            color: isOn ? root.liveGreen : Qt.rgba(1, 1, 1, 0.16)
                                            Behavior on color { ColorAnimation { duration: 150 } }

                                            Rectangle {
                                                width: 14; height: 14; radius: 7
                                                y: 2
                                                x: isOn ? 16 : 2
                                                color: "#ffffff"
                                                Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                                            }
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.toggleSkill(modelData.name, !isOn)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // D) Interactive Session History Panel (/session)
            WaterGlass {
                visible: root.sessionsOpen
                anchors.fill: parent
                radius: 17
                borderless: true
                baseAlpha: 0.04

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 9
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 18
                        spacing: 6

                        Text {
                            text: "CONVERSATIONS"
                            color: Qt.rgba(1, 1, 1, 0.55)
                            font.family: "SF Pro Text"
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            font.letterSpacing: 1.0
                        }
                        Text {
                            text: root.sessionsLoading ? "Loading..." : (root.sessionsList.length + " saved")
                            color: root.geminiGlow
                            font.family: "SF Pro Text"
                            font.pixelSize: 9
                            font.weight: Font.DemiBold
                        }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            width: 18; height: 18; radius: 9
                            color: ssClsH.hovered ? Qt.rgba(1, 1, 1, 0.14) : "transparent"
                            HoverHandler { id: ssClsH }
                            Text { anchors.centerIn: parent; text: "close"; font.family: "Material Symbols Rounded"; font.pixelSize: 12; color: Qt.rgba(1, 1, 1, 0.72) }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.sessionsOpen = false }
                        }
                    }

                    Text {
                        visible: !root.sessionsLoading && root.sessionsList.length === 0
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: "No saved conversations yet."
                        color: Qt.rgba(1, 1, 1, 0.45)
                        font.family: "SF Pro Text"
                        font.pixelSize: 11
                    }

                    Flickable {
                        visible: root.sessionsList.length > 0
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: width
                        contentHeight: ssCol.implicitHeight + 4
                        boundsBehavior: Flickable.StopAtBounds

                        Column {
                            id: ssCol
                            width: parent.width
                            spacing: 5

                            Repeater {
                                model: root.sessionsList
                                delegate: WaterGlass {
                                    required property var modelData
                                    readonly property bool isCur: root.sessionKey === modelData.session_key
                                    width: ssCol.width
                                    height: 36
                                    radius: 11
                                    borderless: !isCur
                                    active: isCur
                                    hovered: ssRowH.hovered
                                    tintColor: isCur ? root.geminiGlow : "#ffffff"
                                    baseAlpha: 0.05
                                    hoverAlpha: 0.11
                                    activeAlpha: 0.16
                                    HoverHandler { id: ssRowH }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 8

                                        Text {
                                            text: "forum"
                                            font.family: "Material Symbols Rounded"
                                            font.pixelSize: 14
                                            color: isCur ? root.geminiGlow : Qt.rgba(1, 1, 1, 0.55)
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 0
                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.title || modelData.session_key
                                                color: "#ffffff"
                                                font.family: "SF Pro Text"
                                                font.pixelSize: 11
                                                font.weight: Font.DemiBold
                                                elide: Text.ElideRight
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: (modelData.turns || 0) + " msgs · " + (modelData.preview || "")
                                                color: Qt.rgba(1, 1, 1, 0.48)
                                                font.family: "SF Pro Text"
                                                font.pixelSize: 9
                                                elide: Text.ElideRight
                                            }
                                        }

                                        Text {
                                            text: root.formatAgo(modelData.last_ts)
                                            color: Qt.rgba(1, 1, 1, 0.44)
                                            font.family: "SF Pro Text"
                                            font.pixelSize: 9
                                            font.weight: Font.Medium
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.loadSession(modelData.session_key)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // E) Interactive Gemini Account Switcher Panel (/account)
            WaterGlass {
                visible: root.accountsOpen
                anchors.fill: parent
                radius: 17
                borderless: true
                baseAlpha: 0.04

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 9
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 18
                        spacing: 6

                        Text {
                            text: "GEMINI ACCOUNTS"
                            color: Qt.rgba(1, 1, 1, 0.55)
                            font.family: "SF Pro Text"
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            font.letterSpacing: 1.0
                        }
                        Text {
                            text: root.accountsLoading ? "Loading..." : (root.accountsData.quota_summary || "")
                            color: root.geminiGlow
                            font.family: "SF Pro Text"
                            font.pixelSize: 9
                            font.weight: Font.DemiBold
                        }
                        Item { Layout.fillWidth: true }

                        WaterGlass {
                            Layout.preferredHeight: 18
                            Layout.preferredWidth: addAccTxt.implicitWidth + 12
                            radius: 9
                            borderless: true
                            hovered: addAccH.hovered
                            baseAlpha: 0.08
                            hoverAlpha: 0.16
                            HoverHandler { id: addAccH }
                            Text {
                                id: addAccTxt
                                anchors.centerIn: parent
                                text: "+ Add"
                                color: "#ffffff"
                                font.family: "SF Pro Text"
                                font.pixelSize: 9
                                font.weight: Font.DemiBold
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.addAccount() }
                        }

                        Rectangle {
                            width: 18; height: 18; radius: 9
                            color: accClsH.hovered ? Qt.rgba(1, 1, 1, 0.14) : "transparent"
                            HoverHandler { id: accClsH }
                            Text { anchors.centerIn: parent; text: "close"; font.family: "Material Symbols Rounded"; font.pixelSize: 12; color: Qt.rgba(1, 1, 1, 0.72) }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.accountsOpen = false }
                        }
                    }

                    Flickable {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: width
                        contentHeight: accCol.implicitHeight + 4
                        boundsBehavior: Flickable.StopAtBounds

                        Column {
                            id: accCol
                            width: parent.width
                            spacing: 5

                            Repeater {
                                model: (root.accountsData && Array.isArray(root.accountsData.accounts)) ? root.accountsData.accounts : []
                                delegate: WaterGlass {
                                    required property var modelData
                                    readonly property bool isAct: Boolean(modelData.active)
                                    width: accCol.width
                                    height: 36
                                    radius: 11
                                    borderless: !isAct
                                    active: isAct
                                    hovered: accRowH.hovered
                                    tintColor: isAct ? root.liveGreen : "#ffffff"
                                    baseAlpha: 0.05
                                    hoverAlpha: 0.11
                                    activeAlpha: 0.15
                                    HoverHandler { id: accRowH }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 8

                                        Rectangle {
                                            width: 7; height: 7; radius: 3.5
                                            color: isAct ? root.liveGreen : Qt.rgba(1, 1, 1, 0.28)
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 0
                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.email || modelData.id || ""
                                                color: "#ffffff"
                                                font.family: "SF Pro Text"
                                                font.pixelSize: 11
                                                font.weight: isAct ? Font.Bold : Font.Medium
                                                elide: Text.ElideRight
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.plan || (isAct ? "Active account" : "Click to switch")
                                                color: Qt.rgba(1, 1, 1, 0.48)
                                                font.family: "SF Pro Text"
                                                font.pixelSize: 9
                                                elide: Text.ElideRight
                                            }
                                        }

                                        Text {
                                            text: isAct ? "check_circle" : "swap_horiz"
                                            font.family: "Material Symbols Rounded"
                                            font.pixelSize: 14
                                            color: isAct ? root.liveGreen : Qt.rgba(1, 1, 1, accRowH.hovered ? 0.9 : 0.42)
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: isAct ? Qt.ArrowCursor : Qt.PointingHandCursor
                                        onClicked: if (!isAct) root.switchAccount(modelData.email || modelData.id)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // F) Model Picker Panel (click Model Pill at bottom)
            WaterGlass {
                visible: root.modelPickerOpen
                anchors.fill: parent
                radius: 17
                borderless: true
                baseAlpha: 0.04

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 9
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 18
                        spacing: 6

                        Text {
                            text: "TASK MODEL"
                            color: Qt.rgba(1, 1, 1, 0.55)
                            font.family: "SF Pro Text"
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            font.letterSpacing: 1.0
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: "CHAT = GEMINI AI LITE"
                            color: root.geminiGlow
                            font.family: "SF Pro Text"
                            font.pixelSize: 9
                            font.weight: Font.DemiBold
                        }
                        Rectangle {
                            width: 18; height: 18; radius: 9
                            color: mpClsH.hovered ? Qt.rgba(1, 1, 1, 0.14) : "transparent"
                            HoverHandler { id: mpClsH }
                            Text { anchors.centerIn: parent; text: "close"; font.family: "Material Symbols Rounded"; font.pixelSize: 12; color: Qt.rgba(1, 1, 1, 0.68) }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.modelPickerOpen = false }
                        }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        columns: 3
                        rowSpacing: 6
                        columnSpacing: 6

                        Repeater {
                            model: root.models
                            delegate: WaterGlass {
                                required property var modelData
                                required property int index
                                readonly property bool sel: root.modelIdx === index
                                Layout.fillWidth: true
                                Layout.preferredHeight: 36
                                radius: 13
                                borderless: !sel
                                active: sel
                                hovered: cardH.hovered
                                tintColor: sel ? root.geminiGlow : "#ffffff"
                                baseAlpha: 0.045
                                hoverAlpha: 0.11
                                activeAlpha: 0.18
                                scale: cardMa.pressed ? 0.95 : 1.0
                                Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                                HoverHandler { id: cardH }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 9
                                    spacing: 6

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 0
                                        Text {
                                            Layout.fillWidth: true
                                            text: modelData.label
                                            color: "#ffffff"
                                            font.family: "SF Pro Text"
                                            font.pixelSize: 11
                                            font.weight: sel ? Font.Bold : Font.DemiBold
                                            elide: Text.ElideRight
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: modelData.tag
                                            color: sel ? Qt.rgba(1, 1, 1, 0.80) : Qt.rgba(1, 1, 1, 0.46)
                                            font.family: "SF Pro Text"
                                            font.pixelSize: 9
                                            elide: Text.ElideRight
                                        }
                                    }

                                    Text {
                                        visible: sel
                                        text: "check_circle"
                                        font.family: "Material Symbols Rounded"
                                        font.pixelSize: 13
                                        color: root.geminiGlow
                                    }
                                }

                                MouseArea {
                                    id: cardMa
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.modelIdx = index;
                                        root.modelPickerOpen = false;
                                        root.prefsDirty();
                                        root.toastRequested("Model", modelData.label, "auto_awesome", root.geminiGlow);
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Flexible spacer pushes the bottom control strip all the way down when idle!
        Item {
            Layout.fillHeight: true
            visible: !root.showBody
        }

        // 3) Bottom Control Strip (pinned all the way to the bottom — NO Engine Pill, NO Theme Dot)
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 24
            spacing: 6

            // Model Selector Pill (pinned bottom-left)
            WaterGlass {
                Layout.preferredHeight: 24
                Layout.preferredWidth: modPillRow.implicitWidth + 16
                radius: 12
                borderless: true
                active: root.modelPickerOpen
                hovered: modBtnH.hovered
                tintColor: "#ffffff"
                baseAlpha: 0.045
                hoverAlpha: 0.10
                activeAlpha: 0.14
                scale: modMa.pressed ? 0.96 : 1.0
                Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                HoverHandler { id: modBtnH }

                Row {
                    id: modPillRow
                    anchors.centerIn: parent
                    spacing: 6

                    Rectangle {
                        width: 6; height: 6; radius: 3
                        anchors.verticalCenter: parent.verticalCenter
                        color: root.hasError ? root.recRed : (root.recording ? root.recRed : (root.streaming ? root.geminiGlow : root.liveGreen))
                        SequentialAnimation on opacity {
                            running: root.visible && (root.streaming || root.recording)
                            loops: Animation.Infinite
                            NumberAnimation { from: 1.0; to: 0.35; duration: 600; easing.type: Easing.InOutSine }
                            NumberAnimation { from: 0.35; to: 1.0; duration: 600; easing.type: Easing.InOutSine }
                        }
                    }

                    Text {
                        text: (root.models[root.modelIdx] || root.models[0]).label
                        color: Qt.rgba(1, 1, 1, 0.90)
                        font.family: "SF Pro Text"
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Shape {
                        width: 9; height: 9
                        anchors.verticalCenter: parent.verticalCenter
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true; smooth: true
                        rotation: root.modelPickerOpen ? 180 : 0
                        Behavior on rotation { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                        ShapePath {
                            fillColor: "transparent"
                            strokeWidth: 1.6; capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                            strokeColor: Qt.rgba(1, 1, 1, 0.50)
                            PathSvg { path: "M2.0 3.3 L4.5 6.0 L7.0 3.3" }
                        }
                    }
                }

                MouseArea {
                    id: modMa
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        var next = !root.modelPickerOpen;
                        root.closePanels();
                        root.modelPickerOpen = next;
                    }
                }
            }

            // Active Route Badge (gemini-ai / antigravity / skill)
            WaterGlass {
                visible: root.lastRoute.length > 0
                Layout.preferredHeight: 24
                Layout.preferredWidth: Math.min(routeRow.implicitWidth + 14, 124)
                radius: 12
                borderless: true
                tintColor: root.lastRoute === "antigravity" ? "#c084fc" : root.liveGreen
                baseAlpha: 0.09
                clip: true

                Row {
                    id: routeRow
                    anchors.centerIn: parent
                    spacing: 4
                    Text {
                        text: root.lastRoute === "antigravity" ? "rocket_launch" : "auto_awesome"
                        font.family: "Material Symbols Rounded"
                        font.pixelSize: 11
                        color: root.lastRoute === "antigravity" ? "#d8b4fe" : "#6ee7b7"
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                        text: root.lastRoute
                        font.family: "SF Pro Text"
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        color: root.lastRoute === "antigravity" ? "#f3e8ff" : "#d1fae5"
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        width: Math.min(implicitWidth, 88)
                    }
                }
            }

            // Attached Context / Vision Pill
            WaterGlass {
                visible: root.hasCtx
                Layout.preferredHeight: 24
                Layout.preferredWidth: ctxRow.implicitWidth + 14
                radius: 12
                borderless: true
                active: true
                hovered: ctxH.hovered
                tintColor: root.geminiGlow
                activeAlpha: 0.18
                HoverHandler { id: ctxH }

                Row {
                    id: ctxRow
                    anchors.centerIn: parent
                    spacing: 4
                    Text {
                        text: root.ctxImage ? "image" : "description"
                        font.family: "Material Symbols Rounded"
                        font.pixelSize: 11
                        color: root.geminiGlow
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                        text: (root.ctxImage ? "Vision" : "Ctx") + " ×"
                        color: "#ffffff"
                        font.family: "SF Pro Text"
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { root.ctxWin = ""; root.ctxText = ""; root.ctxImage = ""; }
                }
            }

            Item { Layout.fillWidth: true }

            // New Chat Pill
            WaterGlass {
                Layout.preferredHeight: 24
                Layout.preferredWidth: newRow.implicitWidth + 14
                radius: 12
                borderless: true
                hovered: newHover.hovered
                baseAlpha: root.hasChat ? 0.06 : 0.0
                hoverAlpha: 0.10
                scale: newMa.pressed ? 0.94 : 1.0
                Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                HoverHandler { id: newHover }

                Row {
                    id: newRow
                    anchors.centerIn: parent
                    spacing: 5

                    Shape {
                        width: 11; height: 11
                        anchors.verticalCenter: parent.verticalCenter
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true; smooth: true
                        ShapePath {
                            fillColor: "transparent"
                            strokeWidth: 1.4; capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                            strokeColor: (root.hasChat || newHover.hovered) ? "#ffffff" : Qt.rgba(1, 1, 1, 0.56)
                            PathSvg { path: "M6.0 1.8 H3.0 C2.3 1.8 1.7 2.4 1.7 3.1 V8.1 C1.7 8.8 2.3 9.4 3.0 9.4 H8.0 C8.7 9.4 9.3 8.8 9.3 8.1 V5.1" }
                        }
                        ShapePath {
                            strokeWidth: -1
                            fillColor: (root.hasChat || newHover.hovered) ? "#ffffff" : Qt.rgba(1, 1, 1, 0.65)
                            PathSvg { path: "M8.2 1.3 L9.7 2.8 L5.6 6.9 L3.9 7.1 L4.1 5.4 Z" }
                        }
                    }
                    Text {
                        text: "New"
                        color: (root.hasChat || newHover.hovered) ? "#ffffff" : Qt.rgba(1, 1, 1, 0.62)
                        font.family: "SF Pro Text"
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }

                MouseArea {
                    id: newMa
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.newSession()
                }
            }
        }
    }
}
