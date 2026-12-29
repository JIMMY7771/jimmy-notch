//@ pragma DefaultEnv QSG_RENDER_LOOP=threaded
//@ pragma DefaultEnv QML_DISABLE_DISTANCEFIELD=1

import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import "components"
import "pages"

ShellRoot {
    id: root

    readonly property string shellDir: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, "")

    // Load bundled fonts automatically so Material Symbols icons and SF Pro typography render cleanly on any Arch PC
    FontLoader { source: Qt.resolvedUrl("assets/fonts/MaterialSymbolsRounded.ttf") }
    FontLoader { source: Qt.resolvedUrl("assets/fonts/SFProText-Regular.otf") }
    FontLoader { source: Qt.resolvedUrl("assets/fonts/SFProDisplay-Regular.otf") }
    FontLoader { source: Qt.resolvedUrl("assets/fonts/SFProDisplay-Bold.otf") }

    property int pageIdx: 0 // 0=Music, 1=Ask, 2=Agents, 3=Calendar, 4=Weather, 5=System, 6=Mirror, 7=Prayer, 8=Social, 9=Monitor, 10=Stocks, 11=Termi-Notch, 12=Hub, 13=AlienFX
    readonly property int pageCount: 14
    property bool askLoaded: false
    readonly property var askItem: askLoader.item
    readonly property var widgetsItem: widgetsLoader.item
    readonly property var monitorItem: monitorLoader.item
    readonly property var hubItem: hubLoader.item
    readonly property var alienItem: alienLoader.item
    property int savedModelIdx: 0
    property bool savedTtsOn: false
    property string pendingAskText: ""
    property string pendingAskPrompt: ""
    property var pendingAskDrop: null
    property bool termiLoaded: false
    readonly property var termiItem: termiLoader.item
    readonly property bool termiFocused: termiItem ? Boolean(termiItem.inputFocused) : false
    readonly property bool termiRunning: termiItem ? Boolean(termiItem.running) : false
    readonly property bool termiHasOutput: termiItem ? Boolean(termiItem.hasOutput) : false
    property int hubTab: 0
    property string pendingHubPicker: ""
    property string pendingRamTab: ""
    property bool dnd: false
    property bool stayAwake: false
    property bool camActive: false
    property string backlightDir: ""
    property var notifHistory: []
    property double timerEndMs: 0
    property double timerTotalMs: 0
    property int timerRemainSec: 0
    readonly property string timerRemainStr: {
        var s = Math.max(0, timerRemainSec);
        var m = Math.floor(s / 60);
        var r = s % 60;
        return m + ":" + (r < 10 ? "0" : "") + r;
    }
    property bool swRunning: false
    property double swStartMs: 0
    property double swAccumMs: 0
    function setDnd(v) { dnd = Boolean(v); savePrefs(); }
    function refreshStayAwake() {
        if (!stayAwakeCheckProc.running) stayAwakeCheckProc.running = true;
    }
    readonly property string keepAwakeScript: root.shellDir + "/scripts/keep-awake"
    function setStayAwake(v) {
        var next = Boolean(v);
        stayAwake = next;
        stayAwakeSetProc.running = false;
        stayAwakeSetProc.command = ["bash", root.keepAwakeScript, next ? "on" : "off"];
        stayAwakeSetProc.running = true;
    }

    Process {
        id: stayAwakeCheckProc
        command: ["bash", root.keepAwakeScript, "active"]
        onExited: code => { root.stayAwake = (code === 0); }
    }
    Process {
        id: stayAwakeSetProc
        onExited: root.refreshStayAwake()
    }
    Timer {
        interval: 3000
        running: root.expanded && root.pageIdx === 12
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refreshStayAwake()
    }
    function pushNotifHistory(title, sub, icon, accent, app, image) {
        var arr = notifHistory.slice();
        arr.unshift({ title: String(title || app || "Notification"), sub: String(sub || ""), icon: String(icon || "notifications"), accent: String(accent || "#A875FF"), app: String(app || ""), image: String(image || ""), ts: Date.now() });
        if (arr.length > 50) arr.length = 50;
        notifHistory = arr;
    }
    function removeNotif(idx) {
        if (idx < 0 || idx >= notifHistory.length) return;
        var arr = notifHistory.slice();
        arr.splice(idx, 1);
        notifHistory = arr;
    }
    function clearNotifHistory() { notifHistory = []; }
    function startTimer(secs) {
        var ms = Math.max(1, Math.round(secs)) * 1000;
        timerTotalMs = ms;
        timerEndMs = Date.now() + ms;
        timerRemainSec = Math.ceil(ms / 1000);
    }
    function cancelTimer() { timerEndMs = 0; timerTotalMs = 0; timerRemainSec = 0; }
    function toggleStopwatch() {
        if (swRunning) { swAccumMs += Math.max(0, Date.now() - swStartMs); swRunning = false; }
        else { swStartMs = Date.now(); swRunning = true; }
    }
    function resetStopwatch() { swRunning = false; swStartMs = 0; swAccumMs = 0; }
    property bool expanded: false
    property bool floatingIslandMode: true
    property bool minimalMode: false
    property bool autoHide: false
    property bool edgeRevealed: false
    property bool reducedAnimation: false
    readonly property bool notchRetracted: root.autoHide && !root.edgeRevealed && !root.expanded && !root.peekActive && !root.hasCard && !root.dragHover
    function setAutoHide(v) {
        autoHide = Boolean(v);
        if (!autoHide) {
            edgeRevealed = false;
            autoHideTimer.stop();
        } else {
            edgeRevealed = true;
            autoHideTimer.restart();
        }
        savePrefs();
    }
    property bool sleepy: false
    property real gazeX: 0.0
    property real gazeY: 0.25
    property bool cursorNear: false
    property int notifVolume: 35
    property bool notifMuted: false
    property int hoverDelayMs: 240
    property bool screenRecording: false
    property bool recTestMode: false
    property string recBackend: ""
    property double recStartMs: 0
    property int recElapsedSec: 0
    readonly property string recTimeStr: {
        var s = Math.max(0, recElapsedSec);
        var m = Math.floor(s / 60);
        var r = s % 60;
        return m + ":" + (r < 10 ? "0" : "") + r;
    }
    property bool callActive: false
    property bool callTestMode: false
    property double callStartMs: 0
    property int callElapsedSec: 0
    readonly property string callTimeStr: {
        var s = Math.max(0, callElapsedSec);
        var m = Math.floor(s / 60);
        var r = s % 60;
        return m + ":" + (r < 10 ? "0" : "") + r;
    }
    property bool agentTestMode: false
    readonly property bool showAgentPill: (agentsPage.hasAgyWorking || agentsPage.hasOcWorking || agentsPage.showDoneBadge || root.agentTestMode) && !root.screenRecording && !root.callActive
    readonly property bool pillIsAgy: (agentsPage.hasAgyWorking && (!agentsPage.hasOcWorking || agentsPage.lastActiveAgent !== "opencode"))
        || (!agentsPage.hasAgyWorking && !agentsPage.hasOcWorking && agentsPage.lastActiveAgent !== "opencode")
    readonly property color agentPillAccent: agentsPage.showDoneBadge ? "#22C55E" : (pillIsAgy ? "#7B8CFF" : "#D4D4D8")
    property bool prefsLoaded: false
    property bool dragHover: false
    property bool focusGrabRequested: false
    property int pendingStockAsset: -1
    property bool peekActive: false
    property string peekTitle: ""
    property string peekSub: ""
    property string peekTrailing: ""
    property string peekIcon: "bolt"
    property string peekImage: ""
    property color peekAccent: "#bd95ff"
    property string peekMode: "default"
    property int peekRing: -1
    property bool peekSquare: false
    property real peekW: 320
    property real peekH: 52
    property bool socialReplyOpen: false

    property bool lastOnBattery: UPower.onBattery
    property int lastBatState: UPower.displayDevice.state
    property bool batteryInit: false
    property bool lowBatWarned: false
    property bool critBatWarned: false
    property double lastChargeChimeMs: 0
    property bool askWasStreaming: false
    property var pendingPerm: null
    property var socialNotif: null
    property string lastSocialId: ""
    property double lastSocialTs: 0
    property string lastSocialBody: ""
    property bool flowRecording: false
    property double lastFlowId: -1
    property var btPendingDev: null
    property string lastSalatAlertKey: ""
    property var peekQueue: []
    property bool volHudInit: false
    property real lastSinkVol: -1
    property bool lastSinkMuted: false
    property bool briHudInit: false
    property int lastBriVal: -1
    property int maxBriVal: 100

    function showHud(icon, pct, accent, label) {
        if (root.expanded || root.hasCard) return;
        peekQueue = [];
        applyPeekItem({
            title: label || "",
            sub: "",
            icon: icon || "volume_up",
            accent: accent || "#ffffff",
            trailing: label || (Math.max(0, Math.min(100, Math.round(pct))) + "%"),
            ringPct: Math.max(0, Math.min(100, Math.round(pct))),
            sqBadge: false,
            pw: 320,
            ph: 58,
            pmode: "hud",
            image: ""
        });
    }

    readonly property string helperPath: root.shellDir + "/helper.py"
    readonly property bool hasPerm: pendingPerm !== null
    readonly property bool hasSocial: socialNotif !== null
    readonly property bool hasCard: hasPerm || hasSocial
    readonly property var permOptions: (pendingPerm && Array.isArray(pendingPerm.options)) ? pendingPerm.options : []
    readonly property bool hasFullscreen: {
        var ws = Hyprland.focusedWorkspace;
        if (!ws || !ws.toplevels || !ws.toplevels.values) return false;
        return ws.toplevels.values.some(function(t) {
            if (!t || !t.lastIpcObject) return false;
            var obj = t.lastIpcObject;
            var fs = Number(obj.fullscreen || 0);
            var fsClient = Number(obj.fullscreenClient || 0);
            if (fs >= 2 || fsClient >= 2) return true;
            if (fs >= 1 || fsClient >= 1) {
                var cls = String(obj["class"] || obj.initialClass || "").toLowerCase();
                return cls.indexOf("steam_app_") === 0 || cls === "gamescope" || cls.slice(-4) === ".exe";
            }
            return false;
        });
    }
    onHasFullscreenChanged: { if (hasFullscreen) closeNotch(); }
    readonly property bool musicPlaying: musicPage.isPlaying
    readonly property bool hasMediaTrack: musicPage.trackTitle.length > 0
    readonly property bool showActiveMediaPill: musicPlaying && hasMediaTrack
    readonly property bool dualAgentSplit: !root.expanded && !root.peekActive && !root.hasCard && !root.screenRecording && !root.callActive && showActiveMediaPill && showAgentPill
    readonly property bool agentActive: agentsPage.hasClaudeWorking || agentsPage.hasAgyWorking || agentsPage.hasOcWorking
    readonly property var socialItem: socialLoader.item
    readonly property bool socialUnlocked: socialItem ? Boolean(socialItem.unlocked) : false
    readonly property bool socialReplyFocused: socialItem ? Boolean(socialItem.replyFocused) : false
    readonly property bool socialNeedsTall: socialItem ? Boolean(socialItem.needsTallView) : false
    readonly property bool askInputFocused: askItem ? Boolean(askItem.inputFocused) : false
    readonly property bool askRecording: askItem ? Boolean(askItem.recording) : false
    readonly property bool askCapturingScreen: askItem ? Boolean(askItem.capturingScreen) : false
    readonly property bool askShowBody: askItem ? Boolean(askItem.showBody) : false
    readonly property bool askHasChat: askItem ? Boolean(askItem.hasChat) : false
    readonly property bool agendaInputFocused: widgetsItem ? Boolean(widgetsItem.agendaInputFocused) : false
    readonly property bool monitorInputFocused: monitorItem ? Boolean(monitorItem.inputFocused) : false
    readonly property bool hubInputFocused: hubItem ? Boolean(hubItem.inputFocused) : false
    readonly property bool prayerInputFocused: (prayerLoader.item && prayerLoader.item.inputFocused) ? Boolean(prayerLoader.item.inputFocused) : false
    readonly property bool needsKeyboard: expanded || socialReplyOpen
    readonly property bool wantFocusGrab: !dragHover && !askCapturingScreen && (expanded || socialReplyOpen)

    readonly property bool hasTextInputFocused: (root.pageIdx === 1 && root.askInputFocused)
        || (root.pageIdx === 0 && musicPage.searchInputFocused)
        || (root.pageIdx === 7 && root.prayerInputFocused)
        || (root.pageIdx === 8 && root.socialReplyFocused)
        || (root.pageIdx === 9 && root.monitorInputFocused)
        || (root.pageIdx === 11 && root.termiFocused)
        || (root.pageIdx === 3 && root.agendaInputFocused)
        || (root.pageIdx === 12 && root.hubInputFocused)

    function isTyping() {
        return root.hasTextInputFocused || (root.pageIdx === 8 && !root.socialUnlocked);
    }

    function stepPage(delta) {
        if (!root.expanded || root.hasCard) return;
        closeTimer.stop();
        root.pageIdx = (root.pageIdx + root.pageCount + delta) % root.pageCount;
        if (root.pageIdx === 11 && !root.termiLoaded) root.termiLoaded = true;
        if (root.pageIdx === 8 && !root.socialUnlocked) {
            socialPinFocusDelay.restart();
        } else if (root.pageIdx === 11) {
            termiFocusDelay.restart();
        } else {
            expandedContent.forceActiveFocus();
        }
    }

    function requestKeyboardFocus() {
        focusGrabRequested = true;
    }

    onSocialReplyOpenChanged: if (socialReplyOpen) requestKeyboardFocus()

    property string lastNotifiedPermId: ""

    function playChime(kind) {
        var k = String(kind || "complete").toLowerCase();
        if ((root.dnd && k !== "timer") || root.notifMuted || root.notifVolume <= 0) return;
        var sdir = Quickshell.env("HOME") + "/.local/share/jimmy/sounds/";
        var wav = "";
        if (k === "email" || k === "gmail" || k === "mail" || k === "rebound" || k === "permission" || k === "perm") {
            wav = "rebound.wav";
        } else if (k === "charge" || k === "droplet") {
            wav = "droplet.wav";
        } else if (k === "error" || k === "warning" || k === "warn" || k === "lowbat" || k === "pulse") {
            wav = "pulse.wav";
        } else if (k === "whatsapp" || k === "telegram" || k === "tritone" || k === "message" || k === "notif") {
            wav = "tritone.wav";
        } else if (k === "complete" || k === "done" || k === "ai_done" || k === "cheers") {
            wav = "cheers.wav";
        }
        var vol = Math.max(0.01, Math.min(1.0, root.notifVolume / 100.0)).toFixed(2);
        if (wav) {
            Quickshell.execDetached([
                "sh", "-c",
                "if [ -f \"$1\" ] && command -v pw-play >/dev/null 2>&1; then exec pw-play --media-role Notification --volume \"$2\" \"$1\"; "
                + "elif command -v canberra-gtk-play >/dev/null 2>&1; then exec canberra-gtk-play -i complete; fi",
                "_", sdir + wav, vol
            ]);
            return;
        }
        Quickshell.execDetached(["sh", "-c", "command -v canberra-gtk-play >/dev/null 2>&1 && exec canberra-gtk-play -i complete"]);
    }

    function readPendingPerm() {
        var raw = (permFile.text() || "").trim();
        if (!raw) {
            pendingPerm = null;
            return;
        }
        try {
            var d = JSON.parse(raw);
            if (d && d.id && Math.abs(Date.now() / 1000 - Number(d.ts || 0)) < 110) {
                var isNew = (lastNotifiedPermId !== String(d.id));
                lastNotifiedPermId = String(d.id);
                pendingPerm = d;
                if (isNew) {
                    playChime("permission");
                    remotePermProc.command = ["python3", root.helperPath, "remote-perm-notify", JSON.stringify(d)];
                    remotePermProc.running = true;
                }
            } else {
                pendingPerm = null;
            }
        } catch (e) {
            pendingPerm = null;
        }
    }

    function sendPermDecision(behavior, answer) {
        if (!pendingPerm || !pendingPerm.id) return;
        var cmd;
        var pid = String(pendingPerm.id);
        if (pid.indexOf("power:") === 0) {
            cmd = ["python3", root.helperPath, "power-do", String(pendingPerm.action || "shutdown"), behavior];
        } else if (pid.indexOf("clean:") === 0) {
            cmd = ["python3", root.helperPath, "clean-do", behavior];
        } else if (pid.indexOf("cmd:") === 0) {
            cmd = ["python3", root.helperPath, "cmd-do", String(pendingPerm.action || ""), behavior];
        } else {
            cmd = ["python3", root.helperPath, "claude-decide", pid, behavior];
            if (answer) {
                cmd.push("--answer", String(answer), "--question", String(pendingPerm.question || ""));
            }
        }
        playChime(behavior === "allow" ? "complete" : "error");
        permDecideProc.command = cmd;
        permDecideProc.running = true;
        pendingPerm = null;
    }

    function readPowerPending() {
        var raw = (powerFile.text() || "").trim();
        if (!raw) {
            if (pendingPerm && pendingPerm.id) {
                var pid = String(pendingPerm.id);
                if (pid.indexOf("power:") === 0 || pid.indexOf("clean:") === 0 || pid.indexOf("cmd:") === 0) {
                    pendingPerm = null;
                }
            }
            return;
        }
        try {
            var d = JSON.parse(raw);
            if (d && d.id && Math.abs(Date.now() / 1000 - Number(d.ts || 0)) < 110)
                pendingPerm = d;
        } catch (e) {}
    }

    function readFlowState() {
        var raw = (flowFile.text() || "").trim();
        if (!raw) return;
        try {
            var d = JSON.parse(raw);
            if (!d || d.id === undefined || d.id === lastFlowId) return;
            lastFlowId = d.id;
            if (Math.abs(Date.now() / 1000 - Number(d.id)) > 30) return;
            if (d.state === "recording") {
                flowRecording = true;
                triggerPeek("Flow Listening", "Ctrl+Alt+M to paste", "graphic_eq", "#f4b2e2", "");
            } else if (d.state === "transcribing") {
                flowRecording = false;
                triggerPeek("Flow", "Transcribing...", "bolt", "#bd95ff", "");
            } else if (d.state === "done") {
                flowRecording = false;
                triggerPeek("Flow Pasted", d.text || "Copied & pasted", "check_circle", "#bd95ff", "");
            } else if (d.state === "error") {
                flowRecording = false;
                triggerPeek("Flow", d.error || "Failed", "mic_off", "#f4b2e2", "");
            }
        } catch (e) {}
    }

    property string peekCategory: ""
    property var _lastNotifStamp: ({})
    property var dropTransfer: null
    property string _dropTid: ""
    property int _dropSeq: -1

    Timer {
        id: dropTransferClearTimer
        interval: 5000; repeat: false
        onTriggered: root.dropTransfer = null
    }

    function _peekCategory(title, icon, trailing, pmode) {
        var m = String(pmode || "default");
        if (m === "charge" || m === "prayer" || m === "hud" || m === "timer" || m === "transfer") return m;
        if (m === "bt") return "bt:" + String(title || "").toLowerCase();
        var t = String(title || "");
        if (t.indexOf("Flow") === 0) return "flow";
        var hay = (String(icon || "") + " " + String(trailing || "") + " " + t).toLowerCase();
        if (/\b(gmail|mail|email)\b/.test(hay)) return "email";
        return "notif:" + String(trailing || t).toLowerCase();
    }

    function applyPeekItem(item) {
        peekTitle = item.title || "";
        peekSub = item.sub || "";
        peekIcon = item.icon || "info";
        peekImage = item.image || "";
        peekAccent = item.accent || "#bd95ff";
        peekTrailing = item.trailing || "";
        peekRing = (item.ringPct !== undefined && item.ringPct !== null) ? Number(item.ringPct) : -1;
        peekSquare = Boolean(item.sqBadge);
        peekMode = item.pmode || "default";
        peekCategory = item.cat || _peekCategory(peekTitle, peekIcon, peekTrailing, peekMode);
        peekW = item.pw || 320;
        peekH = item.ph || 52;
        peekActive = true;
        peekHideTimer.interval = (peekMode === "transfer" && root.dropTransfer && root.dropTransfer.status === "transferring")
            ? 6000
            : ((peekMode === "hud") ? 1400 : 3800);
        peekHideTimer.restart();
    }

    function dismissPeek() {
        peekHideTimer.stop();
        peekQueue = [];
        peekActive = false;
        peekCategory = "";
    }

    function triggerPeek(title, sub, icon, accent, trailing, ringPct, sqBadge, pw, ph, pmode, image) {
        var cat = _peekCategory(title, icon, trailing, pmode);
        var now = Date.now();
        var sig = cat + "|" + String(title || "") + "|" + String(sub || "");
        // Deduplicate: skip exact repeats within 4s & duplicate email sources within 8s
        if (cat !== "hud") {
            var prevSigMs = _lastNotifStamp[sig] || 0;
            if (prevSigMs > 0 && (now - prevSigMs) < 4000) return;
            if (cat === "email") {
                var prevEmailMs = _lastNotifStamp["__email__"] || 0;
                if (prevEmailMs > 0 && (now - prevEmailMs) < 8000) return;
                _lastNotifStamp["__email__"] = now;
            }
            // Prune stale dedup timestamps so map never grows unbounded
            var stampKeys = Object.keys(_lastNotifStamp);
            if (stampKeys.length > 40) {
                var freshMap = {};
                for (var sk = 0; sk < stampKeys.length; sk++) {
                    if ((now - _lastNotifStamp[stampKeys[sk]]) < 60000) freshMap[stampKeys[sk]] = _lastNotifStamp[stampKeys[sk]];
                }
                _lastNotifStamp = freshMap;
            }
            _lastNotifStamp[sig] = now;
            if (cat !== "flow") {
                pushNotifHistory(title, sub, icon, accent, trailing, image || "");
            }
            if (root.dnd && cat !== "timer" && cat !== "flow") return;
        }
        var item = {
            title: title, sub: sub, icon: icon, accent: accent, trailing: trailing,
            ringPct: ringPct, sqBadge: sqBadge, pw: pw, ph: ph, pmode: pmode, image: image || "", cat: cat
        };
        if (peekActive && peekCategory !== cat) {
            var q = peekQueue.slice();
            var replaced = false;
            for (var i = 0; i < q.length; i++) {
                if (q[i].cat === cat) { q[i] = item; replaced = true; break; }
            }
            if (!replaced) {
                if (q.length >= 10) q.shift();
                q.push(item);
            }
            peekQueue = q;
            return;
        }
        applyPeekItem(item);
    }

    function showBtDevice(dev) {
        if (!dev || !dev.connected) return;
        var nm = String(dev.name || "Bluetooth Device");
        var ic = String(dev.icon || "").toLowerCase();
        var low = nm.toLowerCase();
        var isAudio = ic.indexOf("head") >= 0 || ic.indexOf("audio") >= 0 || /airpods|buds|pod|head|sony|bose|jbl|beat|ear|soundcore/.test(low);
        var ring = dev.batteryAvailable ? Math.round(dev.battery * 100) : -1;
        var pct = ring >= 0 ? (ring + "%") : "ON";
        var sub = ring >= 0 ? ("Connected · " + ring + "%") : "Connected";
        triggerPeek(nm, sub, isAudio ? "headphones" : "bluetooth_connected", "#5ec2ff", pct, ring, false, 342, 58, "bt");
    }

    function readSocialNotif() {
        applySocialJson(socialFile.text() || "");
    }

    function socialKindLabel(notif) {
        if (!notif) return "Notification";
        var body = String(notif.body || "").toLowerCase();
        if (/\b(audio|voice|ptt|vocal|ogg|mp3|wav)\b|🎤|🎵|voice message|audio message/.test(body)) return "Voice Message";
        if (/\b(video)\b|🎬/.test(body)) return "Video";
        if (/\b(sticker)\b/.test(body)) return "Sticker";
        if (/\b(photo|image|picture|pic|img|gif)\b|📷|🖼|sent a photo|sent an image/.test(body)) return "Photo";
        return "Notification";
    }

    function applySocialJson(rawText) {
        var raw = (rawText || "").trim();
        if (!raw) return;
        try {
            var d = JSON.parse(raw);
            if (!d || !d.notifId) return;
            if (String(d.platform || "") === "WhatsApp" && /incoming\s+(voice|video)\s+call/i.test(String(d.body || ""))) return;
            var ts = Number(d.ts || 0);
            if (Math.abs(Date.now() / 1000 - ts) > 30) return;
            var sameId = String(d.notifId) === lastSocialId;
            var bodyStr = String(d.body || "");
            // Only suppress rapid avatar-update re-emissions of the EXACT same notification;
            // wa-bridge reuses "wa:<jid>" across separate messages from the same contact!
            if (sameId && Math.abs(ts - lastSocialTs) < 2.5 && bodyStr === lastSocialBody) {
                if (socialNotif && String(socialNotif.notifId) === String(d.notifId)) {
                    socialNotif = d;
                }
                return;
            }
            lastSocialId = String(d.notifId);
            lastSocialTs = ts;
            lastSocialBody = bodyStr;
            socialReplyOpen = false;
            var platLow = String(d.platform || "").toLowerCase();
            var sIcon = (platLow.indexOf("gmail") >= 0 || platLow.indexOf("mail") >= 0) ? "mail" : "chat_bubble";
            var sAcc = (platLow.indexOf("gmail") >= 0) ? "#EA4335" : (platLow.indexOf("telegram") >= 0 ? "#2AABEE" : "#30D158");
            var rawSImg = String(d.image || "").trim();
            var sImg = "";
            if (rawSImg) {
                if (rawSImg.indexOf("image://") === 0 || rawSImg.indexOf("file://") === 0 || rawSImg.indexOf("http://") === 0 || rawSImg.indexOf("https://") === 0) sImg = rawSImg;
                else if (rawSImg.indexOf("/") === 0) sImg = "file://" + rawSImg;
            }
            pushNotifHistory(String(d.summary || d.sender || d.platform || "Message"), bodyStr, sIcon, sAcc, String(d.platform || ""), sImg);
            if (root.dnd) return;
            if (platLow.indexOf("gmail") >= 0 || platLow.indexOf("mail") >= 0) playChime("email");
            else if (platLow.indexOf("telegram") >= 0) playChime("telegram");
            else if (platLow.indexOf("whatsapp") >= 0) playChime("whatsapp");
            else playChime("message");
            socialNotif = d;
            socialInput.text = "";
            socialAutoHide.restart();
        } catch (e) {}
    }

    function sendSocialReply() {
        if (!socialNotif || !socialNotif.notifId) return;
        var txt = socialInput.text.trim();
        if (!txt) {
            openSocialNotif();
            return;
        }
        var plat = socialNotif.platform || "Message";
        var sender = socialCard.senderName || "";
        var isInline = Boolean(socialNotif.hasInlineReply);
        var cmd = ["python3", root.helperPath, "notif-reply", String(socialNotif.notifId), txt, "--platform", String(plat), "--sender", String(sender)];
        if (isInline) cmd.push("--inline");
        socialActionProc.command = cmd;
        socialActionProc.openFallback = false;
        socialActionProc.running = true;
        socialInput.text = "";
        socialNotif = null;
        socialReplyOpen = false;
        socialAutoHide.stop();
        triggerPeek(plat, isInline ? "Reply sent" : "Sending reply...", "send", "#4ade80", "");
    }

    function openSocialNotif() {
        if (!socialNotif || !socialNotif.notifId) return;
        socialActionProc.command = ["qs", "ipc", "-c", "caelestia", "call", "notifs", "open", String(socialNotif.notifId)];
        socialActionProc.openFallback = true;
        socialActionProc.running = true;
        socialNotif = null;
        socialAutoHide.stop();
    }

    function dismissSocialNotif() {
        if (!socialNotif) return;
        if (socialNotif.notifId) {
            socialActionProc.command = ["qs", "ipc", "-c", "caelestia", "call", "notifs", "dismiss", String(socialNotif.notifId)];
            socialActionProc.openFallback = false;
            socialActionProc.running = true;
        }
        socialNotif = null;
        socialAutoHide.stop();
    }

    function openPage(idx, focusAsk) {
        pageIdx = Math.max(0, Math.min(pageCount - 1, idx));
        if (pageIdx === 1 && !askLoaded) askLoaded = true;
        expanded = true;
        closeTimer.stop();
        if (pageIdx === 1 && focusAsk) {
            requestKeyboardFocus();
            askFocusDelay.restart();
        } else if (pageIdx === 8 && !socialUnlocked) {
            requestKeyboardFocus();
            socialPinFocusDelay.restart();
        } else if (pageIdx === 11) {
            termiLoaded = true;
            requestKeyboardFocus();
            termiFocusDelay.restart();
        } else {
            expandedContent.forceActiveFocus();
        }
    }

    function closeNotch() {
        expanded = false;
        focusGrabRequested = false;
        if (askItem) askItem.blurInput();
        if (termiLoader.item) termiLoader.item.blurInput();
        hoverOpenTimer.stop();
        closeTimer.stop();
        if (root.autoHide) autoHideTimer.restart();
    }

    Timer {
        id: autoHideTimer
        interval: 1200
        repeat: false
        onTriggered: {
            if (root.autoHide && !root.expanded && !notchHover.hovered && !edgeHover.hovered) {
                root.edgeRevealed = false;
            }
        }
    }

    Timer {
        id: countdownTicker
        interval: 1000; running: root.timerEndMs > 0; repeat: true
        onTriggered: {
            var rem = root.timerEndMs - Date.now();
            if (rem <= 0) {
                root.timerEndMs = 0;
                root.timerTotalMs = 0;
                root.timerRemainSec = 0;
                root.triggerPeek("Timer", "Time is up!", "timer", "#FF9F0A", "DONE", -1, false, 332, 54, "timer");
                root.playChime("timer");
            } else {
                root.timerRemainSec = Math.ceil(rem / 1000);
            }
        }
    }

    Timer {
        id: hoverOpenTimer
        interval: Math.max(80, root.hoverDelayMs); repeat: false
        onTriggered: {
            if (notchHover.hovered && !root.expanded && !root.hasCard) {
                root.expanded = true;
            }
        }
    }

    Timer {
        id: closeTimer
        interval: 1200; repeat: false
        onTriggered: {
            if (!notchHover.hovered && !root.askInputFocused && !root.askRecording && !musicPage.searchOpen && !root.termiFocused && !root.termiRunning && !root.dragHover && !root.socialReplyOpen && !(root.pageIdx === 8 && root.socialReplyFocused) && !root.agendaInputFocused && !root.monitorInputFocused && !root.hubInputFocused) {
                root.expanded = false;
                root.focusGrabRequested = false;
            }
        }
    }

    Timer {
        id: peekHideTimer
        interval: 3800; repeat: false
        onTriggered: {
            if (root.peekQueue.length > 0) {
                var q = root.peekQueue.slice();
                var nextItem = q.shift();
                root.peekQueue = q;
                root.applyPeekItem(nextItem);
            } else {
                root.peekActive = false;
                root.peekImage = "";
            }
        }
    }

    Timer {
        id: btDelayTimer
        interval: 600; repeat: false
        onTriggered: {
            if (root.btPendingDev) {
                root.showBtDevice(root.btPendingDev);
                root.btPendingDev = null;
            }
        }
    }

    Timer {
        id: socialAutoHide
        interval: 14000; repeat: false
        onTriggered: {
            if (!root.socialReplyOpen && !socialInput.activeFocus && !notchHover.hovered && socialInput.text.length === 0) {
                root.socialNotif = null;
            } else {
                socialAutoHide.restart();
            }
        }
    }

    Timer {
        id: socialFocusTimer
        interval: 60; repeat: false
        onTriggered: socialInput.forceActiveFocus()
    }

    HyprlandFocusGrab {
        id: focusGrab
        active: root.wantFocusGrab
        windows: [win]
        onCleared: {
            root.focusGrabRequested = false;
            if (!root.askRecording && !root.dragHover && !root.askCapturingScreen) {
                if (root.socialReplyOpen) {
                    root.socialReplyOpen = false;
                } else if (musicPage.searchOpen) {
                    musicPage.searchOpen = false;
                } else if (musicPage.outputOpen) {
                    musicPage.outputOpen = false;
                } else {
                    root.closeNotch();
                }
            }
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            var n = event.name;
            if (n.endsWith("v2")) return;
            if (n === "workspace" || n === "moveworkspace" || n === "activespecial" || n === "focusedmon") {
                if (typeof Hyprland.refreshWorkspaces === "function") Hyprland.refreshWorkspaces();
                if (typeof Hyprland.refreshToplevels === "function") Hyprland.refreshToplevels();
            } else if (n === "fullscreen" || n === "openwindow" || n === "closewindow" || n === "movewindow" || n === "activewindow" || n === "changefloatingmode") {
                if (typeof Hyprland.refreshToplevels === "function") Hyprland.refreshToplevels();
            }
        }
    }

    Connections {
        target: musicPage
        function onSearchOpenChanged() {
            if (musicPage.searchOpen) root.requestKeyboardFocus();
        }
        function onPrevPageRequested() { root.stepPage(-1); }
        function onNextPageRequested() { root.stepPage(1); }
    }

    Connections {
        target: root.askItem
        function onInputFocusedChanged() {
            if (!root.askInputFocused && root.pageIdx === 1 && root.expanded && !notchHover.hovered) closeTimer.restart();
        }
        function onStreamingChanged() {
            if (!root.askItem) return;
            if (root.askWasStreaming && !root.askItem.streaming) {
                if (root.askItem.hasError) root.playChime("error");
                else if (root.askItem.messages && root.askItem.messages.length > 0) root.playChime("complete");
            }
            root.askWasStreaming = Boolean(root.askItem.streaming);
        }
    }

    Timer {
        id: askFocusDelay
        interval: 50; repeat: false
        onTriggered: if (root.askItem) root.askItem.focusInput()
    }

    Timer {
        id: socialPinFocusDelay
        interval: 45; repeat: false
        onTriggered: {
            if (root.expanded && root.pageIdx === 8 && root.socialItem && !root.socialUnlocked) {
                root.socialItem.focusPin();
            }
        }
    }

    Timer {
        id: termiFocusDelay
        interval: 50; repeat: false
        onTriggered: {
            if (root.expanded && root.pageIdx === 11 && termiLoader.item) {
                termiLoader.item.focusInput();
            }
        }
    }

    Connections {
        target: termiLoader.item
        function onRequestFocus() {
            root.requestKeyboardFocus();
            termiFocusDelay.restart();
        }
        function onPrevPageRequested() {
            root.stepPage(-1);
        }
        function onNextPageRequested() {
            root.stepPage(1);
        }
    }

    Connections {
        target: root.socialItem
        function onUnlockedChanged() {
            if (!root.socialUnlocked && root.expanded && root.pageIdx === 8) {
                root.requestKeyboardFocus();
                socialPinFocusDelay.restart();
            }
        }
        function onToastRequested(t, s, i, c) {
            root.triggerPeek(t, s, i, c, "");
        }
        function onEmailArrived(sender, subj) {
            root.triggerPeek(sender || "Gmail", subj || "New email", "mail", "#EA4335", "Gmail");
            root.playChime("email");
        }
        function onCloseRequested() {
            root.closeNotch();
        }
        function onPrevPageRequested() {
            root.stepPage(-1);
        }
        function onNextPageRequested() {
            root.stepPage(1);
        }
    }

    function showPowerPeek() {
        var pctNum = Math.round(UPower.displayDevice.percentage * 100);
        var pct = pctNum + "%";
        if (!UPower.onBattery) {
            var st = UPower.displayDevice.state;
            var ttf = Number(UPower.displayDevice.timeToFull || 0);
            var info = [];
            var title = "Plugged In";
            var icon = "power";
            var color = "#93c5fd";
            if (st === UPowerDeviceState.Charging) {
                title = "Charging";
                icon = "bolt";
                color = "#4ade80";
                info = [ttf > 60 && pctNum < 100 ? ("Charger connected · " + Math.round(ttf / 60) + "m") : "Charger connected"];
            } else if (st === UPowerDeviceState.FullyCharged || pctNum >= 100) {
                title = "Fully Charged";
                icon = "bolt";
                color = "#4ade80";
                info = ["Charger connected"];
            } else {
                info = ["Not charging"];
            }
            root.triggerPeek(title, info.join(" · "), icon, color, pct, pctNum, false, 330, 54, "charge");
            root.lowBatWarned = false;
            root.critBatWarned = false;
            if (Date.now() - root.lastChargeChimeMs > 3000) {
                root.lastChargeChimeMs = Date.now();
                root.playChime("charge");
            }
        } else {
            root.triggerPeek("On Battery", "Unplugged", "battery_5_bar", "#c8b5f5", pct, pctNum, false, 330, 54, "charge");
        }
    }

    Connections {
        target: UPower
        function onOnBatteryChanged() {
            if (!root.batteryInit) {
                root.batteryInit = true;
                root.lastOnBattery = UPower.onBattery;
                root.lastBatState = UPower.displayDevice.state;
                return;
            }
            if (!UPower.displayDevice.isLaptopBattery) return;
            root.lastOnBattery = UPower.onBattery;
            root.lastBatState = UPower.displayDevice.state;
            root.showPowerPeek();
        }
    }

    Connections {
        target: UPower.displayDevice
        function onStateChanged() {
            if (!root.batteryInit || !UPower.displayDevice.isLaptopBattery || UPower.onBattery) return;
            var st = UPower.displayDevice.state;
            if (st === root.lastBatState) return;
            root.lastBatState = st;
            if (st === UPowerDeviceState.Charging || st === UPowerDeviceState.FullyCharged) {
                root.showPowerPeek();
            }
        }
        function onPercentageChanged() {
            if (!root.batteryInit || !UPower.displayDevice.isLaptopBattery) return;
            var pctNum = Math.round(UPower.displayDevice.percentage * 100);
            if (!UPower.onBattery || pctNum > 25) {
                root.lowBatWarned = false;
                root.critBatWarned = false;
                return;
            }
            if (pctNum <= 10 && !root.critBatWarned) {
                root.critBatWarned = true;
                root.lowBatWarned = true;
                root.triggerPeek("Critical Battery · " + pctNum + "%", "Plug in charger now", "battery_alert", "#ff6961", pctNum + "%", pctNum, false, 330, 54, "charge");
                root.playChime("error");
            } else if (pctNum <= 20 && !root.lowBatWarned) {
                root.lowBatWarned = true;
                root.triggerPeek("Low Battery · " + pctNum + "%", "Plug in charger", "battery_alert", "#ff9f0a", pctNum + "%", pctNum, false, 330, 54, "charge");
                root.playChime("error");
            }
        }
    }

    Instantiator {
        model: Bluetooth.devices
        delegate: QtObject {
            id: btWatch
            required property BluetoothDevice modelData
            property bool ready: false
            property bool prevConnected: false

            Component.onCompleted: {
                prevConnected = modelData.connected;
                ready = true;
            }

            readonly property Connections conn: Connections {
                target: btWatch.modelData
                function onConnectedChanged() {
                    if (!btWatch.ready) return;
                    if (btWatch.modelData.connected && !btWatch.prevConnected) {
                        btWatch.prevConnected = true;
                        if (btWatch.modelData.batteryAvailable) {
                            root.showBtDevice(btWatch.modelData);
                        } else {
                            root.btPendingDev = btWatch.modelData;
                            btDelayTimer.restart();
                        }
                    } else if (!btWatch.modelData.connected) {
                        btWatch.prevConnected = false;
                    }
                }
                function onBatteryChanged() {
                    if (btWatch.ready && btWatch.modelData.connected && root.peekActive && root.peekTitle === btWatch.modelData.name) {
                        root.showBtDevice(btWatch.modelData);
                    }
                }
            }
        }
    }

    function savePrefs() {
        if (!prefsLoaded) return;
        prefsSaveTimer.restart();
    }

    onMinimalModeChanged: savePrefs()
    onReducedAnimationChanged: savePrefs()
    onNotifVolumeChanged: savePrefs()
    onNotifMutedChanged: savePrefs()
    onHoverDelayMsChanged: savePrefs()
    onPageIdxChanged: {
        savePrefs();
        if (root.pageIdx === 1 && !root.askLoaded) root.askLoaded = true;
        if (root.pageIdx === 11 && !root.termiLoaded) root.termiLoaded = true;
        if (root.expanded && root.pageIdx === 8 && !root.socialUnlocked) {
            root.requestKeyboardFocus();
            socialPinFocusDelay.restart();
        } else if (root.expanded && root.pageIdx === 11) {
            root.requestKeyboardFocus();
            termiFocusDelay.restart();
        } else if (root.expanded) {
            expandedContent.forceActiveFocus();
        }
    }
    onExpandedChanged: {
        if (root.expanded && root.pageIdx === 8 && !root.socialUnlocked) {
            root.requestKeyboardFocus();
            socialPinFocusDelay.restart();
        } else if (root.expanded && root.pageIdx === 11) {
            if (!root.termiLoaded) root.termiLoaded = true;
            root.requestKeyboardFocus();
            termiFocusDelay.restart();
        } else if (root.expanded && !root.hasCard) {
            expandedContent.forceActiveFocus();
        }
    }

    Timer {
        id: prefsSaveTimer
        interval: 200; repeat: false
        onTriggered: {
            var payload = JSON.stringify({
                minimalMode: root.minimalMode,
                reducedAnimation: root.reducedAnimation,
                pageIdx: root.pageIdx,
                modelIdx: root.askItem ? root.askItem.modelIdx : root.savedModelIdx,
                ttsOn: root.askItem ? root.askItem.ttsOn : root.savedTtsOn,
                notifVolume: root.notifVolume,
                notifMuted: root.notifMuted,
                dnd: root.dnd,
                autoHide: root.autoHide,
                hoverDelayMs: root.hoverDelayMs
            });
            prefsSaveProc.command = ["python3", root.helperPath, "prefs-set", payload];
            prefsSaveProc.running = true;
        }
    }

    Process {
        id: cursorWatchProc
        // Only track cursor while the mascot eyes are actually visible & awake
        running: !root.expanded && !root.peekActive && !root.hasCard && !root.screenRecording && !root.callActive && !root.showAgentPill && !root.showActiveMediaPill && !root.minimalMode && !root.hasFullscreen && !root.reducedAnimation && !root.sleepy && !root.notchRetracted
        command: ["python3", root.helperPath, "cursor-watch"]
        stdout: SplitParser {
            onRead: line => {
                var s = line.trim();
                if (!s) return;
                try {
                    var d = JSON.parse(s);
                    root.gazeX = Number(d.gx || 0);
                    root.gazeY = Number(d.gy || 0);
                    var isNear = Boolean(d.near);
                    root.cursorNear = isNear;
                    if (isNear) {
                        if (root.sleepy) root.sleepy = false;
                        sleepTimer.restart();
                    }
                } catch (e) {}
            }
        }
    }

    Timer {
        id: sleepTimer
        interval: 26000
        running: !root.expanded && !root.peekActive && !root.hasCard
        repeat: false
        onTriggered: root.sleepy = true
    }

    Process { id: prefsSaveProc }

    Process { id: recStopProc }

    Process {
        id: recCheckProc
        property string buf: ""
        // Single check every 3s for screen recorder (comm truncated to 15 chars) + active webcam (/dev/video*)
        command: ["sh", "-c", "r=$(pgrep -l -x 'gpu-screen-reco|wf-recorder' 2>/dev/null); c=$(fuser /dev/video* 2>/dev/null); printf '%s|%s\\n' \"$r\" \"$c\""]
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { recCheckProc.buf += l + "\n"; } }
        onExited: {
            var parts = recCheckProc.buf.trim().split("|");
            var out = parts[0] || "";
            var camPids = (parts[1] || "").trim();
            var b = out.indexOf("gpu-screen-reco") >= 0 ? "gsr" : (out.indexOf("wf-recorder") >= 0 ? "wf" : "");
            root.camActive = camPids.length > 0;
            if (!root.recTestMode) {
                var active = b.length > 0;
                if (active && !root.screenRecording) {
                    root.recStartMs = Date.now();
                    root.recElapsedSec = 0;
                } else if (!active && root.screenRecording) {
                    root.recElapsedSec = 0;
                }
                root.recBackend = b;
                root.screenRecording = active;
            }
        }
    }

    // Mic-in-use (call pill): event-driven via `pactl subscribe` instead of polling every 2s
    Process {
        id: micCheckProc
        property string buf: ""
        command: ["sh", "-c", "pactl list source-outputs 2>/dev/null | awk '/Source Output #/{if(ok && !cork) f=1; ok=1; cork=0} /Corked: yes/{cork=1} /application\\.name = \"(cava|Easy Effects|pw-record)/{ok=0} END{if(ok && !cork) f=1; if(f) print 1}'"]
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { micCheckProc.buf += l; } }
        onExited: {
            var c = micCheckProc.buf.trim() === "1";
            if (!root.callTestMode) {
                if (c && !root.callActive) {
                    root.callStartMs = Date.now();
                    root.callElapsedSec = 0;
                } else if (!c && root.callActive) {
                    root.callElapsedSec = 0;
                }
                root.callActive = c;
            }
        }
    }

    Timer {
        interval: 3000; running: true; repeat: true; triggeredOnStart: true
        onTriggered: if (!recCheckProc.running) recCheckProc.running = true
    }

    Timer {
        id: micCheckDebounce
        interval: 150; repeat: false
        onTriggered: if (!micCheckProc.running) micCheckProc.running = true; else restart()
    }

    Process {
        id: micEventWatcher
        command: ["pactl", "subscribe"]
        running: true
        onStarted: micCheckDebounce.restart()
        stdout: SplitParser { onRead: l => { if (l.indexOf("source-output") >= 0) micCheckDebounce.restart(); } }
        onExited: micWatcherRestart.restart()
    }

    Timer { id: micWatcherRestart; interval: 3000; repeat: false; onTriggered: micEventWatcher.running = true }

    Timer {
        interval: 1000; running: root.screenRecording || root.callActive; repeat: true
        onTriggered: {
            if (root.screenRecording) root.recElapsedSec = Math.max(0, Math.floor((Date.now() - root.recStartMs) / 1000));
            if (root.callActive) root.callElapsedSec = Math.max(0, Math.floor((Date.now() - root.callStartMs) / 1000));
        }
    }

    // Gmail background poll while Social page is closed (SocialPage only polls while open).
    // gmail-poll writes social-notif.json -> picked up by socialFile watcher.
    Process { id: gmailPollProc; command: ["python3", root.helperPath, "gmail-poll"] }
    Timer {
        interval: 90000; running: !socialLoader.active; repeat: true
        onTriggered: if (!gmailPollProc.running) gmailPollProc.running = true
    }

    function stopScreenRecording() {
        if (root.recTestMode) {
            root.recTestMode = false;
            root.screenRecording = false;
            root.recBackend = "";
            root.recElapsedSec = 0;
            return;
        }
        recStopProc.running = false;
        recStopProc.command = (root.recBackend === "wf") ? ["pkill", "-INT", "-x", "wf-recorder"] : ["sh", "-c", "caelestia record || pkill -INT -x gpu-screen-recorder"];
        recStopProc.running = true;
    }

    Process {
        id: prefsLoadProc
        property string buf: ""
        command: ["python3", root.helperPath, "prefs-get"]
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { prefsLoadProc.buf += l; } }
        onExited: {
            try {
                var p = JSON.parse(prefsLoadProc.buf || "{}");
                if (p && typeof p === "object") {
                    if (typeof p.minimalMode === "boolean") root.minimalMode = p.minimalMode;
                    if (typeof p.reducedAnimation === "boolean") root.reducedAnimation = p.reducedAnimation;
                    if (typeof p.pageIdx === "number" && p.pageIdx >= 0 && p.pageIdx < root.pageCount) root.pageIdx = Math.floor(p.pageIdx);
                    if (typeof p.modelIdx === "number" && p.modelIdx >= 0) {
                        root.savedModelIdx = Math.floor(p.modelIdx);
                        if (root.askItem && root.savedModelIdx < root.askItem.models.length) root.askItem.modelIdx = root.savedModelIdx;
                    }
                    if (typeof p.ttsOn === "boolean") {
                        root.savedTtsOn = p.ttsOn;
                        if (root.askItem) root.askItem.ttsOn = p.ttsOn;
                    }
                    if (typeof p.notifVolume === "number" && p.notifVolume >= 0 && p.notifVolume <= 100) root.notifVolume = Math.floor(p.notifVolume);
                    if (typeof p.notifMuted === "boolean") root.notifMuted = p.notifMuted;
                    if (typeof p.dnd === "boolean") root.dnd = p.dnd;
                    if (typeof p.autoHide === "boolean") root.autoHide = p.autoHide;
                    if (typeof p.hoverDelayMs === "number" && p.hoverDelayMs >= 0 && p.hoverDelayMs <= 1200) root.hoverDelayMs = Math.floor(p.hoverDelayMs);
                }
            } catch (e) {}
            root.prefsLoaded = true;
        }
    }

    Component.onCompleted: {
        batteryInit = true;
        lastOnBattery = UPower.onBattery;
        lastBatState = UPower.displayDevice.state;
        prefsLoadProc.running = true;
        if (typeof Hyprland.refreshWorkspaces === "function") Hyprland.refreshWorkspaces();
        if (typeof Hyprland.refreshToplevels === "function") Hyprland.refreshToplevels();
    }

    IpcHandler {
        target: "notch"

        function testPower(mode: string): void {
            var pctNum = UPower.displayDevice.isLaptopBattery ? Math.round(UPower.displayDevice.percentage * 100) : 78;
            if (mode === "charge") {
                root.triggerPeek("Charging", "Charger connected", "bolt", "#4ade80", pctNum + "%", pctNum, false, 330, 54, "charge");
            } else if (mode === "full") {
                root.triggerPeek("Fully Charged", "Charger connected", "bolt", "#4ade80", "100%", 100, false, 330, 54, "charge");
            } else if (mode === "unplug") {
                root.triggerPeek("On Battery", "Unplugged", "battery_5_bar", "#c8b5f5", pctNum + "%", pctNum, false, 330, 54, "charge");
            } else {
                root.triggerPeek("Plugged In", "Not charging", "power", "#93c5fd", pctNum + "%", pctNum, false, 330, 54, "charge");
            }
        }

        function testBt(): void {
            root.triggerPeek("AirBuds Pro", "Connected · 70%", "headphones", "#5ec2ff", "70%", 70, false, 342, 58, "bt");
        }

        function testNotif(): void {
            root.triggerPeek("Sam", "Coffee after the sound review?", "chat_bubble", "#30D158", "Messages", -1, true, 320, 52, "default");
        }

        function testSocial(openReply: bool): void {
            root.socialNotif = {
                notifId: "test-social-1",
                platform: "Messages",
                summary: "Sam",
                body: "Coffee after the sound review?",
                image: "",
                ts: Date.now() / 1000,
                hasInlineReply: true
            };
            root.socialReplyOpen = Boolean(openReply);
            if (root.socialReplyOpen) {
                root.requestKeyboardFocus();
                socialFocusTimer.restart();
            } else {
                socialAutoHide.restart();
            }
        }

        function testAdhan(): void {
            root.triggerPeek("Maghrib", "It's time to pray", "bedtime", "#ffffff", "17:48", -1, false, 310, 58, "prayer");
        }

        function toggleIsland(): void {
            if (root.expanded) root.closeNotch();
            else root.openPage(root.pageIdx, root.pageIdx === 1);
        }

        function toggleFloating(): void {
            root.floatingIslandMode = !root.floatingIslandMode;
        }

        function toggleAutoHide(): void {
            root.setAutoHide(!root.autoHide);
        }

        function setHoverDelay(ms: int): void {
            root.hoverDelayMs = Math.max(0, Math.min(1200, ms));
        }

        function testRec(): void {
            root.recTestMode = !root.recTestMode;
            root.screenRecording = root.recTestMode;
            root.recBackend = root.recTestMode ? "gsr" : "";
            root.recStartMs = Date.now();
            root.recElapsedSec = 0;
        }

        function testCall(): void {
            root.callTestMode = !root.callTestMode;
            root.callActive = root.callTestMode;
            root.callStartMs = Date.now();
            root.callElapsedSec = 0;
        }

        function testAgent(): void {
            root.agentTestMode = !root.agentTestMode;
        }

        function openAsk(): void {
            if (root.expanded && root.pageIdx === 1) {
                root.requestKeyboardFocus();
                askFocusDelay.restart();
            } else {
                root.openPage(1, true);
            }
        }

        function setInput(text: string): void {
            root.openPage(1, true);
            if (root.askItem) root.askItem.setInputText(text);
            else root.pendingAskText = text;
        }

        function ask(prompt: string): void {
            root.openPage(1, false);
            if (root.askItem) root.askItem.submitPrompt(prompt);
            else root.pendingAskPrompt = prompt;
        }

        function toggleModels(): void {
            root.openPage(1, false);
            if (root.askItem) root.askItem.modelPickerOpen = !root.askItem.modelPickerOpen;
        }

        function openPage(name: string): void {
            var n = name.toLowerCase();
            var map = {
                "music": 0, "audio": 0, "output": 0, "music-search": 0,
                "ask": 1,
                "agents": 2, "usage": 2, "agents-usage": 2, "usage-agy": 2, "usage-oc": 2,
                "calendar": 3, "widgets": 3,
                "weather": 4,
                "system": 5,
                "mirror": 6,
                "prayer": 7,
                "social": 8,
                "monitor": 9, "cpu": 9, "ram": 9, "remove": 9, "clean": 9, "cleaner": 9,
                "stocks": 10, "stock": 10, "markets": 10, "gold": 10, "nasdaq": 10, "us30": 10, "dow": 10,
                "term": 11, "terminal": 11, "terminotch": 11, "termi-notch": 11, "shell": 11, "sh": 11,
                "hub": 12, "controls": 12, "wifi": 12, "bluetooth": 12, "bt": 12, "notifs": 12, "notifications": 12, "timer": 12, "stopwatch": 12, "drop": 12,
                "alienfx": 13, "alien": 13, "rgb": 13, "fx": 13, "aliencenter": 13
            };
            var idx = map[n];
            if (idx === undefined) idx = 1;
            if (n === "controls" || n === "wifi" || n === "bluetooth" || n === "bt") {
                root.hubTab = 0;
                var pk = (n === "wifi") ? "wifi" : ((n === "bluetooth" || n === "bt") ? "bt" : "");
                if (hubLoader.item) {
                    if (pk === "wifi") hubLoader.item.openWifiPicker();
                    else if (pk === "bt") hubLoader.item.openBtPicker();
                    else hubLoader.item.closePicker();
                } else {
                    root.pendingHubPicker = pk;
                }
            } else if (n === "notifs" || n === "notifications") root.hubTab = 1;
            else if (n === "timer" || n === "stopwatch") root.hubTab = 2;
            else if (n === "drop") root.hubTab = 3;
            if (n === "agents" || n === "usage" || n === "agents-usage") agentsPage.expandedUsageId = "";
            else if (n === "usage-agy") agentsPage.expandedUsageId = "agy";
            else if (n === "usage-oc") agentsPage.expandedUsageId = "opencode";
            if (n === "ram" || n === "remove" || n === "clean" || n === "cleaner") {
                var rt = (n === "remove") ? "remove" : ((n === "clean" || n === "cleaner") ? "clean" : "apps");
                if (monitorLoader.item) { monitorLoader.item.openRamDetail(); monitorLoader.item.setRamTab(rt); }
                else root.pendingRamTab = rt;
            }
            var asset = (n === "gold") ? 0 : (n === "nasdaq" ? 1 : ((n === "us30" || n === "dow") ? 2 : -1));
            if (asset >= 0) {
                if (stocksLoader.item) stocksLoader.item.selectAsset(asset);
                else root.pendingStockAsset = asset;
            }
            root.openPage(idx, idx === 1);
            if (n === "audio" || n === "output") musicPage.outputOpen = true;
            else if (n === "music-search") musicPage.searchOpen = true;
        }

        function close(): void {
            root.closeNotch();
        }

        function toggleFlow(): void {
            flowProc.command = ["python3", root.helperPath, "flow-toggle"];
            flowProc.running = true;
        }

        function showSocial(payload: string): void {
            root.applySocialJson(payload);
        }

        function showNotif(payload: string): void {
            try {
                var d = JSON.parse(payload || "{}");
                var title = String(d.summary || d.appName || "Notification").trim();
                var sub = String(d.body || "").replace(/\s+/g, " ").trim();
                var app = String(d.appName || "").trim();
                // Dedicated Droppy "prayer" pill is already shown by salatBarFile — skip duplicate notify-send copy!
                if (app.toLowerCase() === "adhan") return;
                var isWaCallNotif = String(d.notifId || "").indexOf("wa-call:") === 0 || (app === "WhatsApp" && /incoming\s+(voice|video)\s+call/i.test(sub));
                var urg = Number(d.urgency || 1);
                var isGmailNotif = /\b(gmail|google\s*mail)\b/i.test(app + " " + title);
                var isMailNotif = /\b(mail|email|thunderbird|outlook|proton|inbox)\b/i.test(app + " " + title);
                var isMsgNotif = /\b(whatsapp|telegram|messages|signal|discord)\b/i.test(app + " " + title);
                var accent = isWaCallNotif ? "#30D158"
                    : (urg >= 2 ? "#FF453A"
                    : (isGmailNotif ? "#EA4335"
                    : (isMailNotif ? "#0A84FF"
                    : (isMsgNotif ? "#30D158" : "#A875FF"))));
                var icon = isWaCallNotif ? "call"
                    : (urg >= 2 ? "warning"
                    : (isGmailNotif ? "gmail"
                    : (isMailNotif ? "mail"
                    : (isMsgNotif ? "chat_bubble" : "notifications"))));
                var rawImg = String(d.image || "").trim();
                var imgUrl = "";
                if (rawImg) {
                    if (rawImg.indexOf("image://icon/") === 0 || rawImg.indexOf("file://") === 0 || rawImg.indexOf("http://") === 0 || rawImg.indexOf("https://") === 0) imgUrl = rawImg;
                    else if (rawImg.indexOf("/") === 0) imgUrl = "file://" + rawImg;
                    else imgUrl = "image://icon/" + rawImg;
                }
                root.triggerPeek(title, sub, icon, accent, isWaCallNotif ? "CALL" : app, -1, !isWaCallNotif, 344, 54, "default", imgUrl);
                if (!isWaCallNotif) {
                    var appLow = (app + " " + title).toLowerCase();
                    var fullLow = (app + " " + title + " " + sub).toLowerCase();
                    if (/\b(gmail|mail|email|thunderbird|geary|outlook|proton|inbox)\b/.test(appLow)) {
                        root.playChime("email");
                    } else if (appLow.indexOf("telegram") >= 0) {
                        root.playChime("telegram");
                    } else if (appLow.indexOf("whatsapp") >= 0) {
                        root.playChime("whatsapp");
                    } else if (urg >= 2 || /\b(error|failed|failure|crash|warning|critical|low battery|overheat|disk.*full|denied|problem)\b/.test(fullLow)) {
                        root.playChime("error");
                    }
                }
            } catch (e) {}
        }

        function showTimer(title: string, sub: string): void {
            root.triggerPeek(title || "Timer", sub || "Time is up!", "timer", "#FF9F0A", "DONE", -1, false, 332, 54, "default");
        }

        function playChime(kind: string): void {
            root.playChime(kind);
        }

        function showHud(icon: string, pct: int, accent: string, label: string): void {
            root.showHud(icon, pct, accent, label);
        }

        function showTransfer(payload: string): void {
            try {
                var d = JSON.parse(payload || "{}");
                if (!d || !d.id) return;
                var seq = Number(d.seq || 0);
                if (d.id === root._dropTid && seq < root._dropSeq) return;
                root._dropTid = String(d.id);
                root._dropSeq = seq;
                root.dropTransfer = d;
                var isUp = String(d.dir || "up") === "up";
                var st = String(d.status || "transferring");
                var pct = Math.max(0, Math.min(100, Number(d.pct || 0)));
                var name = String(d.name || "file");
                var eta = String(d.eta || "");
                var sub = String(d.sub || "");
                var icon = st === "done" ? "check_circle"
                    : (st === "error" ? "error" : (isUp ? "download" : "upload"));
                var accent = st === "done" ? "#30D158" : (st === "error" ? "#FF453A" : "#0A84FF");
                var trail = st === "done" ? "Done"
                    : (st === "error" ? "Failed"
                    : (eta ? (pct + "% · " + eta) : (pct + "%")));
                if (st === "transferring") {
                    dropTransferClearTimer.stop();
                } else {
                    dropTransferClearTimer.restart();
                    if (st === "done") root.pushNotifHistory(name, sub, "check_circle", "#30D158", "Drop", "");
                }
                root.applyPeekItem({
                    title: name, sub: "", icon: icon, accent: accent, trailing: trail,
                    ringPct: pct, sqBadge: false, pw: 328, ph: 50, pmode: "transfer", image: "", cat: "transfer"
                });
            } catch (e) {}
        }
    }

    // Native PipeWire Volume HUD Watcher (zero polling)
    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink].filter(n => n)
    }

    Connections {
        target: Pipewire.defaultAudioSink ? Pipewire.defaultAudioSink.audio : null
        function onVolumeChanged() {
            var s = Pipewire.defaultAudioSink;
            if (!s || !s.audio) return;
            var v = Math.round(Math.max(0, Math.min(1.5, s.audio.volume)) * 100);
            if (!root.volHudInit) { root.volHudInit = true; root.lastSinkVol = v; root.lastSinkMuted = Boolean(s.audio.muted); return; }
            if (Math.abs(v - root.lastSinkVol) >= 1) {
                root.lastSinkVol = v;
                var ico = s.audio.muted || v === 0 ? "volume_off" : (v < 40 ? "volume_down" : "volume_up");
                root.showHud(ico, Math.min(100, v), s.audio.muted ? "#FF453A" : "#ffffff", s.audio.muted ? "Mute" : (v + "%"));
            }
        }
        function onMutedChanged() {
            var s = Pipewire.defaultAudioSink;
            if (!s || !s.audio) return;
            var m = Boolean(s.audio.muted);
            if (!root.volHudInit) { root.volHudInit = true; root.lastSinkMuted = m; return; }
            if (m !== root.lastSinkMuted) {
                root.lastSinkMuted = m;
                var v = Math.round(Math.max(0, Math.min(1.5, s.audio.volume)) * 100);
                root.showHud(m ? "volume_off" : "volume_up", m ? 0 : Math.min(100, v), m ? "#FF453A" : "#ffffff", m ? "Mute" : (v + "%"));
            }
        }
    }

    // Auto-detect active backlight sysfs device (works on nvidia_0, intel_backlight, amdgpu_bl0, etc.)
    Process {
        id: backlightDetectProc
        command: ["sh", "-c", "d=$(brightnessctl -m -c backlight 2>/dev/null | head -n1 | cut -d, -f1); [ -n \"$d\" ] && echo \"/sys/class/backlight/$d\" || ls -d /sys/class/backlight/* 2>/dev/null | head -n1"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                var p = this.text.trim();
                if (p) {
                    root.backlightDir = p;
                    maxBriFile.reload();
                    briFile.reload();
                }
            }
        }
    }

    // Native Backlight Brightness HUD Watcher (event-driven via kernel udevadm — sysfs does not emit inotify)
    FileView {
        id: maxBriFile
        path: root.backlightDir ? (root.backlightDir + "/max_brightness") : ""
        blockLoading: true; printErrors: false
        onLoaded: {
            var mv = parseInt((maxBriFile.text() || "").trim(), 10);
            if (mv > 0) root.maxBriVal = mv;
        }
    }

    FileView {
        id: briFile
        path: root.backlightDir ? (root.backlightDir + "/brightness") : ""
        blockLoading: true; printErrors: false
        onLoaded: {
            var cur = parseInt((briFile.text() || "").trim(), 10);
            if (isNaN(cur) || root.maxBriVal <= 0) return;
            if (!root.briHudInit) { root.briHudInit = true; root.lastBriVal = cur; return; }
            if (cur !== root.lastBriVal) {
                root.lastBriVal = cur;
                var pct = Math.round((cur / root.maxBriVal) * 100);
                root.showHud(pct < 40 ? "brightness_low" : "brightness_high", pct, "#ffffff", "");
            }
        }
    }

    Process {
        id: briUdevWatcher
        command: ["udevadm", "monitor", "--kernel", "--subsystem-match=backlight"]
        running: true
        stdout: SplitParser {
            onRead: line => {
                if (line.indexOf("change") >= 0) briFile.reload();
            }
        }
        onExited: briUdevRestart.restart()
    }

    Timer {
        id: briUdevRestart
        interval: 2000
        repeat: false
        onTriggered: briUdevWatcher.running = true
    }

    function _handleSalatBar(raw) {
        try {
            var d = JSON.parse(raw || "{}");
            if (d.playing) {
                var pName = d.prev || d.next || "Salat";
                var pTime = d.prevTime || d.nextTime || "";
                var k1 = "play:" + pName;
                if (k1 !== root.lastSalatAlertKey) {
                    root.lastSalatAlertKey = k1;
                    root.triggerPeek(pName, "It's time to pray", "bedtime", "#ffffff", pTime, -1, false, 310, 58, "prayer");
                }
            } else if (d.headsUp && d.headsPrayer) {
                var k2 = "heads:" + d.headsPrayer + ":" + (d.gregorian || "");
                if (k2 !== root.lastSalatAlertKey) {
                    root.lastSalatAlertKey = k2;
                    root.triggerPeek(d.headsPrayer, d.headsTime || "Soon", "bedtime", "#ffffff", d.nextTime || "", -1, false, 310, 58, "prayer");
                }
            }
        } catch (e) {}
    }

    FileView {
        id: salatBarFile
        path: Quickshell.env("HOME") + "/.local/share/jimmy/athan/bar.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: salatBarFile.reload()
        onLoaded: root._handleSalatBar(salatBarFile.text())
    }

    FileView {
        id: caelestiaSalatBarFile
        path: Quickshell.env("HOME") + "/.local/share/caelestia-athan/bar.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: caelestiaSalatBarFile.reload()
        onLoaded: if (!salatBarFile.text()) root._handleSalatBar(caelestiaSalatBarFile.text())
    }

    Process { id: permDecideProc
        stdout: SplitParser {
            onRead: line => {
                var s = line.trim();
                if (!s) return;
                try {
                    var msg = JSON.parse(s);
                    if (msg.delta) {
                        root.triggerPeek("Confirmed", msg.delta.trim(), "task_alt", "#7ef5a2", "");
                        if (root.askItem) root.askItem.appendMessage("assistant", msg.delta.trim());
                    } else if (msg.error) {
                        root.triggerPeek("Failed", msg.error, "error", "#ffb4ab", "");
                        if (root.askItem) root.askItem.appendMessage("assistant", "Error: " + msg.error);
                    }
                } catch (e) {}
            }
        }
    }
    Process { id: remotePermProc }
    Process { id: flowProc }
    Process {
        id: socialActionProc
        property bool openFallback: false
        // caelestia shell may not be running (or the id is ours, e.g. gm:*) -> open our Social page instead
        onExited: code => { if (openFallback && code !== 0) root.openPage(8, false); openFallback = false; }
    }

    FileView {
        id: socialFile
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/jimmy/social-notif.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: socialFile.reload()
        onLoaded: root.readSocialNotif()
    }

    FileView {
        id: flowFile
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/jimmy/flow-state.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: flowFile.reload()
        onLoaded: root.readFlowState()
    }

    FileView {
        id: permFile
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/jimmy/claude-pending.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: permFile.reload()
        onLoaded: root.readPendingPerm()
        onLoadFailed: {
            if (root.pendingPerm && root.pendingPerm.id) {
                var pid = String(root.pendingPerm.id);
                if (pid.indexOf("power:") !== 0 && pid.indexOf("clean:") !== 0 && pid.indexOf("cmd:") !== 0)
                    root.pendingPerm = null;
            }
        }
    }

    FileView {
        id: powerFile
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/jimmy/power-pending.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: powerFile.reload()
        onLoaded: root.readPowerPending()
        onLoadFailed: {
            if (root.pendingPerm && root.pendingPerm.id) {
                var pid = String(root.pendingPerm.id);
                if (pid.indexOf("power:") === 0 || pid.indexOf("clean:") === 0 || pid.indexOf("cmd:") === 0)
                    root.pendingPerm = null;
            }
        }
    }

    // Safety fallback only — permFile & powerFile already use watchChanges: true
    Timer {
        interval: 5000
        running: root.agentActive || root.hasPerm
        repeat: true
        onTriggered: { permFile.reload(); powerFile.reload(); }
    }

    // Brightness <=15% => progressive black dim, 0% => true black (panel backlight never fully turns off). Click at 0% to restore.
    PanelWindow {
        id: blackout
        readonly property real briPct: root.maxBriVal > 0 && root.lastBriVal >= 0 ? root.lastBriVal * 100 / root.maxBriVal : 100
        property real dim: briPct < 15 ? Math.pow((15 - briPct) / 15, 1.6) : 0
        Behavior on dim { NumberAnimation { duration: 450; easing.type: Easing.InOutQuad } }
        visible: dim > 0.001
        anchors { top: true; bottom: true; left: true; right: true }
        color: Qt.rgba(0, 0, 0, dim)
        WlrLayershell.namespace: "jimmy-blackout"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        mask: Region { item: root.lastBriVal === 0 ? blackoutMa : null }
        MouseArea {
            id: blackoutMa
            anchors.fill: parent
            cursorShape: root.lastBriVal === 0 ? Qt.BlankCursor : Qt.ArrowCursor
            onClicked: Quickshell.execDetached(["brightnessctl", "set", "30%"])
        }
    }

    PanelWindow {
        id: win

        anchors.top: true
        implicitWidth: Math.min(680, screen ? screen.width : 680)
        implicitHeight: Math.min(360, screen ? screen.height : 360)
        color: "transparent"

        WlrLayershell.namespace: "jimmy-notch"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: root.needsKeyboard ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

        visible: (!root.hasFullscreen || root.expanded) && !root.askCapturingScreen

        mask: Region {
            readonly property real totalMaskW: root.notchRetracted ? 180 : (notchBox.targetW + (root.dualAgentSplit ? 46 : 0))
            x: Math.max(0, Math.round((win.width - totalMaskW) * 0.5))
            y: 0
            width: Math.min(win.width, Math.round(totalMaskW))
            height: root.notchRetracted
                ? 3
                : Math.min(win.height, Math.max(11, Math.round(notchBox.targetH) + (root.floatingIslandMode ? 8 : 0)))
        }

        // Ultra-thin 3px top-edge hover strip when Auto-Hide is active (clicks below y=3 pass straight through!)
        Item {
            id: edgeTrigger
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            width: 180
            height: 3
            visible: root.autoHide
            z: 20

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                width: 96
                height: 3
                radius: 1.5
                visible: root.notchRetracted
                color: Qt.rgba(1, 1, 1, edgeHover.hovered ? 0.55 : 0.22)
                Behavior on color { ColorAnimation { duration: 140 } }
            }

            HoverHandler {
                id: edgeHover
                onHoveredChanged: {
                    if (hovered) {
                        autoHideTimer.stop();
                        root.edgeRevealed = true;
                    } else if (root.autoHide && !root.expanded && !notchHover.hovered) {
                        autoHideTimer.restart();
                    }
                }
            }
        }

        Item {
            id: notchBox

            Shortcut {
                enabled: root.expanded && !root.hasCard && !root.hasTextInputFocused
                context: Qt.WindowShortcut
                sequences: ["Left"]
                autoRepeat: true
                onActivated: root.stepPage(-1)
            }
            Shortcut {
                enabled: root.expanded && !root.hasCard && !root.hasTextInputFocused
                context: Qt.WindowShortcut
                sequences: ["Right"]
                autoRepeat: true
                onActivated: root.stepPage(1)
            }
            Shortcut {
                enabled: root.expanded && !root.hasCard
                context: Qt.WindowShortcut
                sequences: ["Alt+Left"]
                autoRepeat: true
                onActivated: root.stepPage(-1)
            }
            Shortcut {
                enabled: root.expanded && !root.hasCard
                context: Qt.WindowShortcut
                sequences: ["Alt+Right"]
                autoRepeat: true
                onActivated: root.stepPage(1)
            }

            property real swipeUpY: 0
            transform: Translate { y: Math.min(0, notchBox.swipeUpY) }
            Behavior on swipeUpY { enabled: !notchSwipeHandler.active && !bottomGrabMa.pressed; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

            readonly property bool pureMusicMode: root.expanded && !root.hasCard && root.pageIdx === 0
            readonly property color pageAccentColor: {
                if (!root.expanded || root.hasCard) return "transparent";
                switch (root.pageIdx) {
                    case 0: return root.hasMediaTrack ? musicPage.artAccent : "transparent";
                    case 1: return "#a875ff";
                    case 2: return "transparent";
                    case 3: return "#FF5247";
                    case 4: return root.widgetsItem ? root.widgetsItem.weatherColor : "#38BDF8";
                    case 5: return (root.widgetsItem && root.widgetsItem.sysData && Number(root.widgetsItem.sysData.cpuTemp || 0) >= 85) ? "#FF453A" : "#38BDF8";
                    case 6: return "#94A3B8";
                    case 7: return prayerLoader.item ? prayerLoader.item.prayerAccent : "#38BDF8";
                    case 8: return "transparent";
                    case 9: return "#818CF8";
                    case 10: return stocksLoader.item ? stocksLoader.item.trendColor : "#2ED058";
                    case 11: return "transparent";
                    case 12: return "#0A84FF";
                    case 13: return "#00D4FF";
                    default: return "transparent";
                }
            }
            readonly property real pageAccentStrength: {
                if (!root.expanded || root.hasCard) return 0.0;
                if (root.pageIdx === 0) return root.hasMediaTrack ? (musicPage.isPlaying ? 0.68 : 0.48) : 0.0;
                if (root.pageIdx === 2 || root.pageIdx === 3 || root.pageIdx === 8 || root.pageIdx === 9 || root.pageIdx === 11 || root.pageIdx === 12) return 0.0;
                if (root.pageIdx === 6) return 0.30;
                if (root.pageIdx === 13) return 0.45;
                return 0.60;
            }
            readonly property bool canBodySwipeClose: root.expanded && !root.hasCard && root.pageIdx !== 2 && root.pageIdx !== 8 && root.pageIdx !== 11 && root.pageIdx !== 12 && root.pageIdx !== 13 && !(root.pageIdx === 1 && root.askHasChat) && !(root.pageIdx === 0 && (musicPage.lyricsOpen || musicPage.searchOpen)) && !(root.pageIdx === 9 && root.monitorItem && root.monitorItem.ramDetailOpen)

            PointHandler {
                id: notchSwipeHandler
                enabled: notchBox.canBodySwipeClose
                acceptedButtons: Qt.LeftButton
                grabPermissions: PointerHandler.TakeOverForbidden
                property real startX: 0
                property real startY: 0
                property bool closed: false
                onActiveChanged: {
                    if (active) {
                        startX = point.scenePosition.x;
                        startY = point.scenePosition.y;
                        closed = false;
                        notchBox.swipeUpY = 0;
                    } else {
                        notchBox.swipeUpY = 0;
                    }
                }
                onPointChanged: {
                    if (!active || closed) return;
                    var dx = point.scenePosition.x - startX;
                    var dy = point.scenePosition.y - startY;
                    if (dy < -6 && Math.abs(dy) > Math.abs(dx) * 1.35) {
                        notchBox.swipeUpY = dy * 0.65;
                        if (dy <= -24) {
                            closed = true;
                            notchBox.swipeUpY = 0;
                            root.closeNotch();
                        }
                    }
                }
            }

            readonly property real expandedTargetW: {
                if (!root.floatingIslandMode) return 590;
                if (root.pageIdx === 0 && (musicPage.lyricsOpen || musicPage.searchOpen)) return 460;
                return 440;
            }

            readonly property real expandedTargetH: {
                if (root.pageIdx === 9 && root.monitorItem && root.monitorItem.ramDetailOpen && (root.monitorItem.ramTab === "remove" || root.monitorItem.ramTab === "clean")) {
                    return 304;
                }
                if ((root.pageIdx === 0 && (musicPage.searchOpen || musicPage.lyricsOpen))
                    || (root.pageIdx === 8 && root.socialNeedsTall)
                    || (root.pageIdx === 1 && root.askShowBody)
                    || (root.pageIdx === 9 && root.monitorItem && root.monitorItem.ramDetailOpen)
                    || (root.pageIdx === 12 && root.hubItem && root.hubItem.needsTallView)) {
                    return 218;
                }
                return root.floatingIslandMode ? 186 : 200;
            }

            readonly property real targetW: {
                if (root.hasPerm) return 320;
                if (root.hasSocial) return root.socialReplyOpen ? 352 : 320;
                if (root.expanded) return expandedTargetW;
                if (root.peekActive) return 320;
                if (root.dualAgentSplit) return 142;
                if (root.minimalMode && !root.showActiveMediaPill && !root.screenRecording && !root.callActive && !root.showAgentPill && root.timerEndMs <= 0) return 116;
                return 196;
            }

            readonly property real targetH: {
                if (root.hasPerm) return root.permOptions.length > 0 ? 96 : 52;
                if (root.hasSocial) return root.socialReplyOpen ? 100 : 52;
                if (root.expanded) return expandedTargetH;
                if (root.peekActive) return 52;
                if (root.minimalMode && !root.showActiveMediaPill && !root.screenRecording && !root.callActive && !root.showAgentPill && root.timerEndMs <= 0) return 11;
                return 38;
            }

            width: targetW
            height: targetH
            anchors.top: parent.top
            anchors.topMargin: root.notchRetracted ? -(notchBox.height + 16) : (root.floatingIslandMode ? 8 : 0)
            opacity: root.notchRetracted ? 0.0 : 1.0
            Behavior on opacity { enabled: !root.reducedAnimation; NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.horizontalCenterOffset: root.dualAgentSplit ? -23 : 0

            Behavior on anchors.horizontalCenterOffset {
                enabled: !root.reducedAnimation
                NumberAnimation {
                    duration: 180
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
                }
            }

            // Ultra-snappy synced 165Hz ProMotion curve [0.22, 1.0, 0.36, 1.0] (synced with NotchFrame cornerRadius)
            Behavior on width {
                enabled: !root.reducedAnimation
                NumberAnimation {
                    duration: root.expanded ? 145 : 120
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
                }
            }
            Behavior on height {
                enabled: !root.reducedAnimation
                NumberAnimation {
                    duration: root.expanded ? 145 : 120
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
                }
            }
            Behavior on anchors.topMargin {
                enabled: !root.reducedAnimation
                NumberAnimation {
                    duration: 130
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
                }
            }

            HoverHandler {
                id: notchHover
                onHoveredChanged: {
                    if (hovered) {
                        closeTimer.stop();
                        autoHideTimer.stop();
                        if (root.autoHide) root.edgeRevealed = true;
                        root.sleepy = false;
                        sleepTimer.restart();
                        // Pause auto-hide while reading a peek instead of expanding & wiping it
                        if (!root.expanded && root.peekActive) {
                            peekHideTimer.stop();
                        } else if (!root.expanded && !root.hasCard) {
                            hoverOpenTimer.restart();
                        }
                    } else {
                        hoverOpenTimer.stop();
                        if (!root.expanded && root.peekActive) {
                            peekHideTimer.interval = 1600;
                            peekHideTimer.restart();
                        }
                        if (root.expanded && !root.askInputFocused && !root.askRecording && !musicPage.searchOpen && !root.termiFocused && !root.termiRunning && !root.dragHover && !root.hasCard && !root.agendaInputFocused && !root.monitorInputFocused && !root.hubInputFocused) {
                            closeTimer.restart();
                        }
                        if (root.autoHide && !root.expanded) {
                            autoHideTimer.restart();
                        }
                    }
                }
            }

            DropArea {
                anchors.fill: parent
                onEntered: drag => {
                    root.dragHover = true;
                    if (!root.expanded || root.pageIdx !== 1) {
                        root.openPage(1, false);
                    }
                    drag.acceptProposedAction();
                }
                onExited: root.dragHover = false
                onDropped: drop => {
                    root.dragHover = false;
                    var list = [];
                    if (drop.hasUrls && drop.urls) {
                        for (var i = 0; i < drop.urls.length; i++) {
                            var u = drop.urls[i].toString();
                            list.push(u.indexOf("file://") === 0 ? decodeURIComponent(u.substring(7)) : u);
                        }
                    } else if (drop.hasText && drop.text) {
                        list.push(drop.text);
                    }
                    if (list.length > 0) {
                        root.openPage(1, false);
                        if (root.askItem) root.askItem.attachDropped(list);
                        else root.pendingAskDrop = list;
                    }
                }
            }

            NotchFrame {
                id: notchFrame
                anchors.fill: parent
                // Dual-mode proportions: Droppy Floating Island (4-corner G2 squircle) or Attached Bezel Notch
                floatingMode: root.floatingIslandMode
                cornerRadius: root.floatingIslandMode
                    ? (root.expanded ? 32 : ((root.hasSocial && root.socialReplyOpen) ? 26 : ((root.peekActive || root.hasCard) ? 22 : 19)))
                    : (root.expanded ? 26 : ((root.peekActive || root.hasCard) ? 20 : (root.minimalMode ? 5 : 18)))
                earRadius: root.expanded ? 11 : ((root.peekActive || root.hasCard) ? 10 : (root.minimalMode ? 4 : 10))
                activeGlow: !root.minimalMode || root.expanded || root.peekActive || root.hasCard
                dragHover: root.dragHover
                pureBlack: !root.expanded && !root.peekActive && !root.hasCard && !root.dragHover
                cleanEdge: true
                specularX: 0.0
                glowStrength: 0.14
                accentTint: notchBox.pageAccentColor
                accentStrength: notchBox.pageAccentStrength
            }

            // Quiet idle eyes: white capsules that blink, follow the cursor, doze off, hide with media/peek/expanded
            AnimeMascot {
                anchors.centerIn: parent
                visible: !root.expanded && !root.peekActive && !root.hasCard && !root.screenRecording && !root.callActive && !root.showAgentPill && !root.showActiveMediaPill && root.timerEndMs <= 0 && !root.minimalMode && notchBox.height >= 26
                opacity: notchHover.hovered ? 0.98 : 0.90
                Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                hovered: notchHover.hovered
                sleepy: root.sleepy
                gazeX: root.gazeX
                gazeY: root.gazeY
                cursorNear: root.cursorNear
                reducedAnimation: root.reducedAnimation
            }

            // 1e) COUNTDOWN TIMER LIVE ACTIVITY (orange timer icon + mm:ss when running and no higher-priority pill)
            RowLayout {
                readonly property bool showTimerPill: !root.expanded && !root.peekActive && !root.hasCard && !root.screenRecording && !root.callActive && !root.showAgentPill && !root.showActiveMediaPill && root.timerEndMs > 0 && notchBox.height < 72
                anchors.fill: parent
                anchors.leftMargin: 15
                anchors.rightMargin: 15
                spacing: 8
                visible: opacity > 0.01
                opacity: showTimerPill ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                Text {
                    text: "timer"
                    font.family: "Material Symbols Rounded"
                    font.pixelSize: 16
                    color: "#FF9F0A"
                    Layout.alignment: Qt.AlignVCenter
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: root.timerRemainStr
                    color: "#FF9F0A"
                    font.family: "SF Pro Display"; font.pixelSize: 13; font.weight: Font.DemiBold
                    font.features: ({ "tnum": 1 })
                    Layout.alignment: Qt.AlignVCenter
                }
            }

            // macOS-style Camera privacy dot (green) + Focus/DND indicator (purple) on collapsed pill
            Row {
                visible: !root.expanded && !root.peekActive && !root.hasCard && (root.camActive || root.dnd)
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.top: parent.top
                anchors.topMargin: 6
                spacing: 4
                z: 25

                Rectangle {
                    visible: root.dnd
                    width: 6; height: 6; radius: 3
                    color: "#BF5AF2"
                    antialiasing: true
                }
                Rectangle {
                    visible: root.camActive
                    width: 6; height: 6; radius: 3
                    color: "#30D158"
                    antialiasing: true
                    SequentialAnimation on opacity {
                        running: root.camActive && !root.reducedAnimation
                        loops: Animation.Infinite
                        NumberAnimation { from: 1.0; to: 0.45; duration: 900; easing.type: Easing.InOutSine }
                        NumberAnimation { from: 0.45; to: 1.0; duration: 900; easing.type: Easing.InOutSine }
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                enabled: !root.expanded && !root.peekActive && !root.hasCard
                visible: enabled
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: {
                    if (root.dualAgentSplit) root.openPage(2, false);
                    else root.openPage(root.pageIdx, root.pageIdx === 1);
                }
                onWheel: wheel => {
                    if (wheel.angleDelta.y > 0) root.openPage((root.pageIdx + root.pageCount - 1) % root.pageCount, false);
                    else if (wheel.angleDelta.y < 0) root.openPage((root.pageIdx + 1) % root.pageCount, false);
                }
            }

            // 1a) CLOSED MEDIA LIVE ACTIVITY (squircle album art + title + animated equalizer ONLY while playing)
            RowLayout {
                readonly property bool showMediaPill: !root.expanded && !root.peekActive && !root.hasCard && !root.screenRecording && !root.callActive && !root.showAgentPill && root.showActiveMediaPill && notchBox.height < 72
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 14
                spacing: 10
                visible: opacity > 0.01
                opacity: showMediaPill ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

                RoundedArt {
                    Layout.preferredWidth: 26; Layout.preferredHeight: 26
                    Layout.alignment: Qt.AlignVCenter
                    radius: 7
                    source: musicPage.artUrl
                    fallbackSize: 14
                }

                Text {
                    id: miniPillTitle
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: musicPage.displayTitle
                    color: "#FFFFFF"
                    font.family: "SF Pro Text"
                    font.pixelSize: 12
                    font.weight: Font.Bold
                    font.letterSpacing: -0.15
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Row {
                    spacing: 2.2
                    height: 14
                    opacity: root.musicPlaying ? 1.0 : 0.55
                    Layout.alignment: Qt.AlignVCenter
                    Repeater {
                        model: [
                            { delay: 0,   restH: 3.5, minH: 2.5, maxH: 9,  dur: 270 },
                            { delay: 75,  restH: 6,   minH: 3,   maxH: 13, dur: 310 },
                            { delay: 140, restH: 9,   minH: 4,   maxH: 14, dur: 250 },
                            { delay: 95,  restH: 7,   minH: 3,   maxH: 12, dur: 290 },
                            { delay: 40,  restH: 5,   minH: 2.5, maxH: 11, dur: 265 },
                            { delay: 165, restH: 3.5, minH: 2.5, maxH: 8,  dur: 300 }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            width: 2.2; radius: 1.1
                            anchors.verticalCenter: parent.verticalCenter
                            color: Qt.lighter(musicPage.artAccent, 1.15)
                            height: modelData.restH
                            SequentialAnimation on height {
                                running: root.musicPlaying && !root.expanded && !root.peekActive && !root.hasCard
                                loops: Animation.Infinite
                                PauseAnimation { duration: modelData.delay }
                                NumberAnimation { from: modelData.minH; to: modelData.maxH; duration: modelData.dur; easing.type: Easing.InOutSine }
                                NumberAnimation { from: modelData.maxH; to: modelData.minH; duration: modelData.dur; easing.type: Easing.InOutSine }
                            }
                        }
                    }
                }
            }

            // 1b) SCREEN RECORDING LIVE ACTIVITY (Droppy minimalist: red dot left + red timer right, Stop on hover)
            RowLayout {
                readonly property bool showRecPill: !root.expanded && !root.peekActive && !root.hasCard && root.screenRecording && notchBox.height < 72
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 14
                spacing: 8
                visible: opacity > 0.01
                opacity: showRecPill ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                Rectangle {
                    width: 8; height: 8; radius: 4
                    color: "#FF453A"
                    antialiasing: true
                    Layout.alignment: Qt.AlignVCenter
                    SequentialAnimation on opacity {
                        running: root.screenRecording && !root.reducedAnimation
                        loops: Animation.Infinite
                        NumberAnimation { from: 1.0; to: 0.35; duration: 750; easing.type: Easing.InOutSine }
                        NumberAnimation { from: 0.35; to: 1.0; duration: 750; easing.type: Easing.InOutSine }
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    visible: !notchHover.hovered && !stopRecMa.containsMouse
                    text: root.recTimeStr
                    color: "#FF453A"
                    font.family: "SF Pro Text"
                    font.pixelSize: 13
                    font.weight: Font.Medium
                    font.letterSpacing: 0.4
                    Layout.alignment: Qt.AlignVCenter
                }

                Rectangle {
                    visible: notchHover.hovered || stopRecMa.containsMouse
                    width: 50; height: 22; radius: 11
                    Layout.alignment: Qt.AlignVCenter
                    color: stopRecMa.pressed ? Qt.rgba(1, 0.27, 0.23, 0.48) : (stopRecMa.containsMouse ? Qt.rgba(1, 0.27, 0.23, 0.34) : Qt.rgba(1, 0.27, 0.23, 0.22))
                    border.width: 1; border.color: Qt.rgba(1, 0.27, 0.23, 0.42)
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 4
                        Rectangle { width: 6.5; height: 6.5; radius: 1.5; color: "#FF453A"; anchors.verticalCenter: parent.verticalCenter }
                        Text { text: "Stop"; color: "#FFFFFF"; font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.Bold; anchors.verticalCenter: parent.verticalCenter }
                    }

                    MouseArea {
                        id: stopRecMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: hoverOpenTimer.stop()
                        onClicked: {
                            hoverOpenTimer.stop();
                            root.stopScreenRecording();
                        }
                    }
                }
            }

            // 1c) CALL / VOICE LIVE ACTIVITY (Droppy: green phone + green timer left, white-to-orange waveform right)
            RowLayout {
                readonly property bool showCallPill: !root.expanded && !root.peekActive && !root.hasCard && !root.screenRecording && root.callActive && notchBox.height < 72
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                spacing: 6
                visible: opacity > 0.01
                opacity: showCallPill ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                Text {
                    text: "call"
                    font.family: "Material Symbols Rounded"
                    font.pixelSize: 15
                    font.variableAxes: ({ "FILL": 1, "wght": 600 })
                    color: "#30D158"
                    Layout.alignment: Qt.AlignVCenter
                }

                Text {
                    text: root.callTimeStr
                    color: "#30D158"
                    font.family: "SF Pro Text"
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.3
                    Layout.alignment: Qt.AlignVCenter
                }

                Item { Layout.fillWidth: true }

                Row {
                    spacing: 2
                    height: 16
                    Layout.alignment: Qt.AlignVCenter
                    Repeater {
                        model: [
                            { delay: 0,   restH: 3,  minH: 3, maxH: 7,  dur: 280 },
                            { delay: 60,  restH: 5,  minH: 3, maxH: 10, dur: 250 },
                            { delay: 110, restH: 7,  minH: 4, maxH: 12, dur: 310 },
                            { delay: 40,  restH: 10, minH: 5, maxH: 15, dur: 260 },
                            { delay: 150, restH: 12, minH: 6, maxH: 16, dur: 290 },
                            { delay: 85,  restH: 9,  minH: 5, maxH: 14, dur: 240 },
                            { delay: 130, restH: 11, minH: 5, maxH: 15, dur: 270 },
                            { delay: 30,  restH: 8,  minH: 4, maxH: 13, dur: 300 },
                            { delay: 95,  restH: 6,  minH: 3, maxH: 11, dur: 260 },
                            { delay: 145, restH: 4,  minH: 3, maxH: 8,  dur: 290 }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            width: 2; radius: 1
                            anchors.verticalCenter: parent.verticalCenter
                            color: "#30D158"
                            height: modelData.restH
                            SequentialAnimation on height {
                                running: root.callActive && !root.expanded && !root.peekActive && !root.hasCard && !root.reducedAnimation
                                loops: Animation.Infinite
                                PauseAnimation { duration: modelData.delay }
                                NumberAnimation { from: modelData.minH; to: modelData.maxH; duration: modelData.dur; easing.type: Easing.InOutSine }
                                NumberAnimation { from: modelData.maxH; to: modelData.minH; duration: modelData.dur; easing.type: Easing.InOutSine }
                            }
                        }
                    }
                }
            }

            // 1d) CODING AGENTS LIVE ACTIVITY (Exact Droppy closed pill: logo left, pure black center, spinner or green check badge right)
            RowLayout {
                id: agentActivityRow
                readonly property bool showAgentActivity: !root.expanded && !root.peekActive && !root.hasCard && root.showAgentPill && notchBox.height < 72
                readonly property bool isAgyPill: root.pillIsAgy
                anchors.fill: parent
                anchors.leftMargin: 15
                anchors.rightMargin: 14
                spacing: 8
                visible: opacity > 0.01
                opacity: showAgentActivity ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                // Official full-color Retina Antigravity or OpenCode logo (matches Droppy closed agent pill)
                Image {
                    Layout.preferredWidth: 20; Layout.preferredHeight: 20
                    Layout.alignment: Qt.AlignVCenter
                    source: Qt.resolvedUrl("assets/" + (agentActivityRow.isAgyPill ? "antigravity.png" : "opencode.png"))
                    sourceSize: Qt.size(80, 80)
                    fillMode: Image.PreserveAspectFit
                    mipmap: true; smooth: true
                }

                Item { Layout.fillWidth: true }

                // Droppy green check badge (briefly when finished)
                Rectangle {
                    visible: agentsPage.showDoneBadge
                    Layout.preferredWidth: 20; Layout.preferredHeight: 20
                    radius: 10
                    color: "#22C55E"
                    Layout.alignment: Qt.AlignVCenter
                    Shape {
                        anchors.centerIn: parent
                        width: 11; height: 11
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true
                        ShapePath {
                            fillColor: "transparent"
                            strokeColor: "#06210E"
                            strokeWidth: 2.2
                            capStyle: ShapePath.RoundCap
                            joinStyle: ShapePath.RoundJoin
                            PathSvg { path: "M 2.0 5.8 L 4.6 8.3 L 9.2 3.0" }
                        }
                    }
                }

                // Chunky Droppy 4x SSAA + 8x MSAA circular spinner ring (matches Droppy Agents video)
                Item {
                    visible: !agentsPage.showDoneBadge
                    Layout.preferredWidth: 20; Layout.preferredHeight: 20
                    Layout.alignment: Qt.AlignVCenter
                    Shape {
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true; smooth: true
                        layer.enabled: true; layer.samples: 8; layer.smooth: true; layer.mipmap: true
                        layer.textureSize: Qt.size(80, 80)
                        ShapePath {
                            fillColor: "transparent"
                            strokeColor: Qt.rgba(root.agentPillAccent.r, root.agentPillAccent.g, root.agentPillAccent.b, 0.28)
                            strokeWidth: 2.6
                            PathAngleArc { centerX: 10; centerY: 10; radiusX: 7.5; radiusY: 7.5; startAngle: 0; sweepAngle: 360 }
                        }
                    }
                    Shape {
                        id: agentRingArc
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true; smooth: true
                        layer.enabled: true; layer.samples: 8; layer.smooth: true; layer.mipmap: true
                        layer.textureSize: Qt.size(80, 80)
                        ShapePath {
                            fillColor: "transparent"
                            strokeColor: root.agentPillAccent
                            strokeWidth: 2.6
                            capStyle: ShapePath.RoundCap
                            PathAngleArc { centerX: 10; centerY: 10; radiusX: 7.5; radiusY: 7.5; startAngle: -90; sweepAngle: 68 }
                        }
                        RotationAnimator on rotation {
                            running: root.showAgentPill && !root.expanded && !root.peekActive && !root.hasCard && !root.reducedAnimation
                            from: 0; to: 360; duration: 1050; loops: Animation.Infinite
                        }
                    }
                }
            }

            // 1) PEEK PILL
            PeekPill {
                id: peekPill
                property real dragY: 0
                anchors.fill: parent
                clip: true
                visible: !root.expanded && root.peekActive && !root.hasCard
                onVisibleChanged: if (!visible) dragY = 0
                transform: Translate { y: Math.min(0, peekPill.dragY) }
                opacity: Math.max(0.15, 1.0 + Math.min(0, peekPill.dragY) / 42.0)
                Behavior on dragY { enabled: !peekSwipeMa.pressed; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                mode: root.peekMode
                title: root.peekTitle
                subtitle: root.peekSub
                trailing: root.peekTrailing
                iconText: root.peekIcon
                imageSource: root.peekImage
                accentColor: root.peekAccent
                ringPercent: root.peekRing
                squareBadge: root.peekSquare

                MouseArea {
                    id: peekSwipeMa
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    property real startY: 0
                    property bool swiped: false
                    onPressed: mouse => {
                        hoverOpenTimer.stop();
                        startY = peekSwipeMa.mapToItem(notchBox, mouse.x, mouse.y).y;
                        swiped = false;
                        peekPill.dragY = 0;
                    }
                    onPositionChanged: mouse => {
                        if (!pressed || swiped) return;
                        var curY = peekSwipeMa.mapToItem(notchBox, mouse.x, mouse.y).y;
                        var dy = curY - startY;
                        if (dy < 0) {
                            peekPill.dragY = dy;
                            if (dy <= -10) {
                                swiped = true;
                                root.dismissPeek();
                            }
                        }
                    }
                    onReleased: mouse => {
                        peekPill.dragY = 0;
                        if (swiped) return;
                        if (mouse.button === Qt.RightButton) {
                            root.dismissPeek();
                        } else if (mouse.button === Qt.LeftButton) {
                            var cat = root.peekCategory;
                            root.dismissPeek();
                            if (cat === "email") root.openPage(8, false);
                            else if (cat === "timer") { root.hubTab = 2; root.openPage(12, false); }
                            else if (cat.indexOf("notif:") === 0) { root.hubTab = 1; root.openPage(12, false); }
                            else root.openPage(root.pageIdx, root.pageIdx === 1);
                        }
                    }
                    onCanceled: peekPill.dragY = 0
                    onWheel: wheel => {
                        if (wheel.angleDelta.y > 0) root.dismissPeek();
                    }
                }
            }

            // 2a) Exact Droppy Notification + Inline Reply Card (34px Avatar + App Badge | Bold Name + Body | "now" | Droppy Glass Reply Bar)
            ColumnLayout {
                id: socialCard
                property real dragY: 0
                property bool emojiOpen: false
                anchors.fill: parent
                anchors.leftMargin: root.socialReplyOpen ? 14 : 12
                anchors.rightMargin: root.socialReplyOpen ? 14 : 14
                anchors.topMargin: root.socialReplyOpen ? 12 : 9
                anchors.bottomMargin: root.socialReplyOpen ? 12 : 9
                spacing: 12
                visible: root.hasSocial && !root.hasPerm
                onVisibleChanged: if (!visible) { dragY = 0; emojiOpen = false; }
                transform: Translate { y: Math.min(0, socialCard.dragY) }
                opacity: Math.max(0.15, 1.0 + Math.min(0, socialCard.dragY) / 42.0)
                Behavior on dragY { enabled: !socialSwipeMa.pressed; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                z: 19

                readonly property string plat: root.socialNotif ? (root.socialNotif.platform || "Messages") : "Messages"
                readonly property string senderName: {
                    var s = root.socialNotif ? String(root.socialNotif.summary || root.socialNotif.sender || plat) : plat;
                    return s.replace(/^\(\d+\)\s*/, "").trim() || plat;
                }
                readonly property string senderInitials: {
                    var parts = senderName.split(/\s+/).filter(function(p) { return p.length > 0; });
                    if (parts.length >= 2) return (parts[0][0] + parts[1][0]).toUpperCase();
                    return senderName.substring(0, 2).toUpperCase();
                }
                readonly property string bodyPreview: root.socialKindLabel(root.socialNotif)
                readonly property string avatarUrl: {
                    var raw = root.socialNotif ? String(root.socialNotif.image || "") : "";
                    if (!raw) return "";
                    var img = raw.trim();
                    if (img.indexOf("image://icon/") === 0) {
                        var sub = img.substring(13);
                        if (sub.indexOf("file://") === 0) return sub;
                        if (sub.indexOf("/") === 0) return "file://" + sub;
                        return img;
                    }
                    if (img.indexOf("file://") === 0 || img.indexOf("http://") === 0 || img.indexOf("https://") === 0) return img;
                    if (img.indexOf("/") === 0) return "file://" + img;
                    return "image://icon/" + img;
                }
                readonly property color platColor: {
                    if (plat === "WhatsApp" || plat === "Messages" || plat === "iMessage") return "#30D158";
                    if (plat === "Instagram") return "#FF375F";
                    if (plat === "X") return "#1C1C1E";
                    if (plat === "Telegram") return "#0A84FF";
                    if (plat === "Gmail") return "#FF453A";
                    if (plat === "Discord") return "#5865F2";
                    return "#30D158";
                }
                readonly property string platGlyph: {
                    if (plat === "Telegram") return "send";
                    if (plat === "Gmail") return "mail";
                    return "chat_bubble";
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    // 34px Circular Avatar (Original dark circle / contact photo, clean no badge)
                    ClippingRectangle {
                        Layout.preferredWidth: 34
                        Layout.preferredHeight: 34
                        Layout.alignment: Qt.AlignVCenter
                        radius: 17
                        color: "#1C1C1F"

                        Image {
                            id: socialAvatarImg
                            anchors.fill: parent
                            visible: socialCard.avatarUrl.length > 0 && status === Image.Ready
                            source: socialCard.avatarUrl
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: false
                            mipmap: true
                            smooth: true
                            cache: true
                            sourceSize: Qt.size(128, 128)
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: socialCard.avatarUrl.length === 0 || socialAvatarImg.status !== Image.Ready
                            text: socialCard.senderName.charAt(0).toUpperCase()
                            color: "#FFFFFF"
                            font.family: "SF Pro Text"; font.pixelSize: 14; font.weight: Font.DemiBold
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        implicitHeight: socialMsgCol.implicitHeight

                        ColumnLayout {
                            id: socialMsgCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            spacing: 1

                            RowLayout {
                                Layout.fillWidth: true; spacing: 8
                                Text {
                                    text: socialCard.senderName
                                    color: "#FFFFFF"; font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.Bold; font.letterSpacing: -0.1
                                    elide: Text.ElideRight; Layout.fillWidth: true
                                }
                                Text {
                                    text: "now"
                                    color: Qt.rgba(1, 1, 1, 0.44)
                                    font.family: "SF Pro Text"; font.pixelSize: 10
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: socialCard.bodyPreview
                                color: Qt.rgba(1, 1, 1, 0.80)
                                font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Normal
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            id: socialSwipeMa
                            anchors.fill: parent
                            anchors.leftMargin: -44
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: Qt.PointingHandCursor
                            property real startY: 0
                            property bool swiped: false
                            onPressed: mouse => {
                                hoverOpenTimer.stop();
                                startY = socialSwipeMa.mapToItem(notchBox, mouse.x, mouse.y).y;
                                swiped = false;
                                socialCard.dragY = 0;
                            }
                            onPositionChanged: mouse => {
                                if (!pressed || swiped) return;
                                var curY = socialSwipeMa.mapToItem(notchBox, mouse.x, mouse.y).y;
                                var dy = curY - startY;
                                if (dy < 0) {
                                    socialCard.dragY = dy;
                                    if (dy <= -10) {
                                        swiped = true;
                                        root.dismissSocialNotif();
                                    }
                                }
                            }
                            onReleased: mouse => {
                                var curY = socialSwipeMa.mapToItem(notchBox, mouse.x, mouse.y).y;
                                socialCard.dragY = 0;
                                if (swiped) return;
                                if (mouse.button === Qt.RightButton) {
                                    root.dismissSocialNotif();
                                    return;
                                }
                                if (Math.abs(curY - startY) < 8) {
                                    if (!root.socialReplyOpen) {
                                        root.socialReplyOpen = true;
                                        root.requestKeyboardFocus();
                                        socialAutoHide.stop();
                                        socialFocusTimer.restart();
                                    } else {
                                        root.socialNotif = null;
                                        root.socialReplyOpen = false;
                                        socialAutoHide.stop();
                                        root.openPage(8, false);
                                    }
                                }
                            }
                            onCanceled: socialCard.dragY = 0
                            onWheel: wheel => {
                                if (wheel.angleDelta.y > 0) root.dismissSocialNotif();
                            }
                        }
                    }
                }

                // Exact Droppy Floating Island Inline Reply Row ([ + ] | [ iMessage...  |||/↑ ] | [ ☺ ])
                RowLayout {
                    Layout.fillWidth: true
                    visible: root.socialReplyOpen
                    spacing: 8

                    // 1) Circular Glass "+" Button (opens full chat / app)
                    Rectangle {
                        Layout.preferredWidth: 28; Layout.preferredHeight: 28; radius: 14
                        color: plusH.hovered ? Qt.rgba(1, 1, 1, 0.24) : Qt.rgba(1, 1, 1, 0.14)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.08)
                        HoverHandler { id: plusH }
                        Text {
                            anchors.centerIn: parent
                            text: "add"
                            color: "#FFFFFF"
                            font.family: "Material Symbols Rounded"; font.pixelSize: 16
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.openSocialNotif()
                        }
                    }

                    // 2) Wide Smoked-Glass Reply Pill with trailing waveform / live send arrow inside
                    Rectangle {
                        Layout.fillWidth: true; height: 28; radius: 14
                        color: Qt.rgba(1, 1, 1, 0.12)
                        border.width: 1
                        border.color: socialInput.activeFocus ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(1, 1, 1, 0.08)

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8; anchors.rightMargin: 8
                            visible: socialCard.emojiOpen
                            spacing: 2
                            Repeater {
                                model: ["👍", "❤️", "😂", "🔥", "👌", "🙏", "😊"]
                                delegate: Item {
                                    required property string modelData
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData
                                        font.pixelSize: 14
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            socialInput.text += modelData;
                                            socialInput.cursorPosition = socialInput.text.length;
                                            socialCard.emojiOpen = false;
                                            socialInput.forceActiveFocus();
                                        }
                                    }
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            visible: !socialCard.emojiOpen
                            cursorShape: Qt.IBeamCursor
                            onClicked: socialInput.forceActiveFocus()
                        }

                        TextInput {
                            id: socialInput
                            visible: !socialCard.emojiOpen
                            anchors.fill: parent
                            anchors.leftMargin: 12; anchors.rightMargin: 32
                            color: "#FFFFFF"; selectionColor: "#0A84FF"; selectedTextColor: "#FFFFFF"
                            selectByMouse: true
                            inputMethodHints: Qt.ImhNoPredictiveText
                            font.family: "SF Pro Text"; font.pixelSize: 12
                            verticalAlignment: TextInput.AlignVCenter; clip: true
                            onTextChanged: if (text.length > 0) socialAutoHide.stop()

                            cursorDelegate: Rectangle {
                                width: 1.8
                                height: 14
                                radius: 1
                                color: "#0A84FF"
                                visible: socialInput.activeFocus
                                SequentialAnimation on opacity {
                                    running: socialInput.activeFocus
                                    loops: Animation.Infinite
                                    PauseAnimation { duration: 500 }
                                    PropertyAction { value: 0.0 }
                                    PauseAnimation { duration: 480 }
                                    PropertyAction { value: 1.0 }
                                }
                            }

                            Text {
                                anchors.fill: parent; verticalAlignment: TextInput.AlignVCenter
                                text: socialCard.plat + "..."
                                color: Qt.rgba(1, 1, 1, 0.42)
                                font: socialInput.font
                                visible: !socialInput.text
                                elide: Text.ElideRight
                            }

                            Keys.onPressed: event => {
                                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                    root.sendSocialReply();
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Escape) {
                                    root.dismissSocialNotif();
                                    event.accepted = true;
                                }
                            }
                        }

                        // Right edge inside pill: subtle waveform when empty -> solid iOS Send arrow when typing!
                        Item {
                            visible: !socialCard.emojiOpen
                            anchors.right: parent.right
                            anchors.rightMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            width: 22; height: 22

                            Text {
                                anchors.centerIn: parent
                                visible: socialInput.text.trim().length === 0
                                text: "graphic_eq"
                                color: Qt.rgba(1, 1, 1, 0.56)
                                font.family: "Material Symbols Rounded"; font.pixelSize: 15
                            }

                            Rectangle {
                                anchors.centerIn: parent
                                visible: socialInput.text.trim().length > 0
                                width: 20; height: 20; radius: 10
                                color: sendSocH.hovered ? "#2E9AFF" : socialCard.platColor
                                HoverHandler { id: sendSocH }
                                Text {
                                    anchors.centerIn: parent
                                    text: "arrow_upward"
                                    color: "#FFFFFF"
                                    font.family: "Material Symbols Rounded"; font.pixelSize: 13
                                    font.weight: Font.Bold
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.sendSocialReply()
                                }
                            }
                        }
                    }

                    // 3) Circular Glass Emoji Button
                    Rectangle {
                        Layout.preferredWidth: 28; Layout.preferredHeight: 28; radius: 14
                        color: (socialCard.emojiOpen || emojiH.hovered) ? Qt.rgba(1, 1, 1, 0.24) : Qt.rgba(1, 1, 1, 0.14)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.08)
                        HoverHandler { id: emojiH }
                        Text {
                            anchors.centerIn: parent
                            text: "sentiment_satisfied"
                            color: "#FFFFFF"
                            font.family: "Material Symbols Rounded"; font.pixelSize: 16
                            font.variableAxes: ({ "FILL": 1 })
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: socialCard.emojiOpen = !socialCard.emojiOpen
                        }
                    }
                }
            }

            // 2b) CLAUDE PERMISSION APPROVAL CARD IN NOTCH (Allow / Deny)
            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                anchors.topMargin: 10
                anchors.bottomMargin: 10
                spacing: 6
                visible: root.hasPerm
                z: 20

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Image {
                        Layout.preferredWidth: 22; Layout.preferredHeight: 22
                        Layout.alignment: Qt.AlignVCenter
                        source: Qt.resolvedUrl("assets/notifs/shield.png")
                        sourceSize: Qt.size(64, 64)
                        fillMode: Image.PreserveAspectFit
                        mipmap: true; smooth: true
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Text {
                            text: root.pendingPerm ? ((root.pendingPerm.label || "Claude") + " · " + (root.pendingPerm.project || "Session") + " (" + (root.pendingPerm.tool || "Tool") + ")") : ""
                            color: "#ffffff"
                            font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Bold
                            elide: Text.ElideRight; Layout.fillWidth: true
                        }
                        Text {
                            text: root.pendingPerm ? (root.pendingPerm.preview || "") : ""
                            color: "#c8b5f5"
                            font.family: "SF Pro Text"; font.pixelSize: 10
                            elide: Text.ElideRight; Layout.fillWidth: true
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    visible: root.permOptions.length > 0

                    Repeater {
                        model: root.permOptions
                        delegate: Rectangle {
                            required property string modelData
                            Layout.fillWidth: true; height: 26; radius: 13
                            color: optH.hovered ? "#bd95ff" : "#a875ff"
                            HoverHandler { id: optH }
                            Text {
                                anchors.centerIn: parent
                                width: parent.width - 10
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideRight
                                text: modelData
                                color: "#ffffff"; font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.Bold
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.sendPermDecision("allow", modelData) }
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 52; height: 26; radius: 13
                        color: termH.hovered ? Qt.rgba(1, 0.45, 0.55, 0.35) : Qt.rgba(1, 0.45, 0.55, 0.18)
                        HoverHandler { id: termH }
                        Text {
                            anchors.centerIn: parent
                            text: {
                                var pid = (root.pendingPerm && root.pendingPerm.id) ? String(root.pendingPerm.id) : "";
                                return (pid.indexOf("power:") === 0 || pid.indexOf("clean:") === 0 || pid.indexOf("cmd:") === 0) ? "Cancel" : "Term";
                            }
                            color: "#ffb4ab"; font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.Bold
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.sendPermDecision("deny") }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    visible: root.permOptions.length === 0
                    Rectangle {
                        Layout.fillWidth: true; height: 24; radius: 12
                        color: denyH.hovered ? Qt.rgba(1, 0.45, 0.55, 0.35) : Qt.rgba(1, 0.45, 0.55, 0.18)
                        HoverHandler { id: denyH }
                        Text { anchors.centerIn: parent; text: "Deny"; color: "#ffb4ab"; font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Bold }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.sendPermDecision("deny") }
                    }
                    Rectangle {
                        Layout.fillWidth: true; height: 24; radius: 12
                        color: allowH.hovered ? "#bd95ff" : "#a875ff"
                        HoverHandler { id: allowH }
                        Text { anchors.centerIn: parent; text: "Allow"; color: "#ffffff"; font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Bold }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.sendPermDecision("allow") }
                    }
                }
            }

            // 3) EXPANDED CONTENT (Zero-reflow fixed-stage Droppy HUD across ALL 7 pages)
            Item {
                anchors.fill: parent
                clip: true
                visible: root.expanded && !root.hasCard

                Item {
                    id: expandedContent
                    width: Math.max(360, notchBox.expandedTargetW) - 36
                    height: Math.max(140, notchBox.expandedTargetH) - 24
                    anchors.top: parent.top
                    anchors.topMargin: 12
                    anchors.horizontalCenter: parent.horizontalCenter
                    focus: root.expanded && !root.hasCard
                    onVisibleChanged: {
                        if (!visible) return;
                        if (root.pageIdx === 8 && !root.socialUnlocked) {
                            root.requestKeyboardFocus();
                            socialPinFocusDelay.restart();
                        } else if (root.pageIdx === 11) {
                            if (!root.termiLoaded) root.termiLoaded = true;
                            root.requestKeyboardFocus();
                            termiFocusDelay.restart();
                        } else {
                            expandedContent.forceActiveFocus();
                        }
                    }
                    Keys.onEscapePressed: {
                        if (root.pageIdx === 0 && musicPage.outputOpen) {
                            musicPage.outputOpen = false;
                        } else if (root.pageIdx === 9 && root.monitorItem && root.monitorItem.ramDetailOpen) {
                            root.monitorItem.ramDetailOpen = false;
                        } else {
                            root.closeNotch();
                        }
                    }
                    // 1..9,0 jump to pages (QWERTY digits or AZERTY unshifted row), Left/Right step pages, Space = play/pause on Music
                    Keys.onPressed: event => {
                        if (root.isTyping()) return;
                        if (event.key === Qt.Key_Left) { root.stepPage(-1); event.accepted = true; return; }
                        if (event.key === Qt.Key_Right) { root.stepPage(1); event.accepted = true; return; }
                        var azerty = [Qt.Key_Ampersand, Qt.Key_Eacute, Qt.Key_QuoteDbl, Qt.Key_Apostrophe, Qt.Key_ParenLeft, Qt.Key_Minus, Qt.Key_Egrave, Qt.Key_Underscore, Qt.Key_Ccedilla, Qt.Key_Agrave];
                        var n = azerty.indexOf(event.key);
                        if (n < 0 && event.key >= Qt.Key_1 && event.key <= Qt.Key_9) n = event.key - Qt.Key_1;
                        if (n < 0 && event.key === Qt.Key_0) n = 9;
                        if (n >= 0) { root.openPage(n, false); event.accepted = true; return; }
                        if (event.key === Qt.Key_Space && root.pageIdx === 0 && musicPage.player && musicPage.player.canTogglePlaying) {
                            musicPage.player.togglePlaying();
                            event.accepted = true;
                        }
                    }
                    opacity: (root.expanded && !root.hasCard) ? 1 : 0
                    scale: root.expanded ? 1.0 : 0.96
                    transformOrigin: Item.Top
                    Behavior on opacity { NumberAnimation { duration: root.reducedAnimation ? 0 : 90; easing.type: Easing.OutCubic } }
                    Behavior on scale {
                        NumberAnimation {
                            duration: root.reducedAnimation ? 0 : 135
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
                        }
                    }

                    // Silky Droppy Page Stage (165ms smooth crossfade + micro-lift between all 11 pages)
                    Item {
                        id: pageStage
                        anchors.fill: parent
                        property real slideY: 0
                        transform: Translate { y: pageStage.slideY }

                        readonly property int activeViewKey: root.pageIdx
                        onActiveViewKeyChanged: {
                            if (!root.reducedAnimation && root.expanded) {
                                pageSwitchAnim.restart();
                            }
                        }

                        ParallelAnimation {
                            id: pageSwitchAnim
                            NumberAnimation {
                                target: pageStage; property: "opacity"
                                from: 0.40; to: 1.0; duration: 170
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                            }
                            NumberAnimation {
                                target: pageStage; property: "slideY"
                                from: 4.5; to: 0.0; duration: 190
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
                            }
                        }

                        // 0: Music
                        MusicPage {
                            id: musicPage
                            anchors.fill: parent
                            visible: root.pageIdx === 0
                        }

                        // 1: Ask (lazy loaded on first visit — frees 1,911 lines from startup RAM, keeps chat alive)
                        Loader {
                            id: askLoader
                            anchors.fill: parent
                            active: root.askLoaded || (root.expanded && root.pageIdx === 1)
                            visible: root.pageIdx === 1
                            source: "pages/AskPage.qml"
                            onLoaded: {
                                if (root.savedModelIdx >= 0 && root.savedModelIdx < item.models.length) item.modelIdx = root.savedModelIdx;
                                item.ttsOn = root.savedTtsOn;
                                item.closeRequested.connect(root.closeNotch);
                                item.pageSwitchRequested.connect(idx => root.openPage(idx, idx === 1));
                                item.prevPageRequested.connect(() => root.stepPage(-1));
                                item.nextPageRequested.connect(() => root.stepPage(1));
                                item.toastRequested.connect((t, s, i, c) => root.triggerPeek(t, s, i, c, ""));
                                item.prefsDirty.connect(() => {
                                    root.savedModelIdx = item.modelIdx;
                                    root.savedTtsOn = item.ttsOn;
                                    root.savePrefs();
                                });
                                item.inputFocusedChanged.connect(() => {
                                    if (item.inputFocused) root.requestKeyboardFocus();
                                    else if (root.expanded) expandedContent.forceActiveFocus();
                                });
                                if (root.pendingAskDrop) { item.attachDropped(root.pendingAskDrop); root.pendingAskDrop = null; }
                                if (root.pendingAskText) { item.setInputText(root.pendingAskText); root.pendingAskText = ""; }
                                if (root.pendingAskPrompt) { item.submitPrompt(root.pendingAskPrompt); root.pendingAskPrompt = ""; }
                                if (root.expanded && root.pageIdx === 1) askFocusDelay.restart();
                            }
                        }

                        // 2: Agents
                        AgentsPage {
                            id: agentsPage
                            anchors.fill: parent
                            visible: root.pageIdx === 2
                            onCloseRequested: root.closeNotch()
                            onAgentAlert: (t, s, i, c) => {
                                root.triggerPeek(t, s, i, c, "");
                                var ch = (i === "check_circle") ? "complete"
                                    : ((i === "thermostat" || i === "hard_drive" || i === "error" || i === "warning" || i === "bolt") ? "error"
                                    : (i === "shield" ? "permission" : "message"));
                                root.playChime(ch);
                            }
                            onOpenCenterRequested: root.openPage(1, false)
                        }

                        // 3=Calendar, 4=Weather, 5=System, 6=Mirror (lazy loaded — frees 1,405 lines + releases /dev/video0 when closed!)
                        Loader {
                            id: widgetsLoader
                            anchors.fill: parent
                            active: root.expanded && root.pageIdx >= 3 && root.pageIdx <= 6
                            visible: active
                            source: "pages/WidgetsPage.qml"
                            onLoaded: {
                                item.pageSwitchRequested.connect(idx => root.openPage(idx, idx === 1));
                                if (item.agendaInputFocusedChanged) {
                                    item.agendaInputFocusedChanged.connect(() => {
                                        if (item.agendaInputFocused) root.requestKeyboardFocus();
                                        else if (root.expanded) expandedContent.forceActiveFocus();
                                    });
                                }
                            }
                            Binding {
                                target: widgetsLoader.item
                                property: "rightMode"
                                value: root.pageIdx === 3 ? "calendar" : (root.pageIdx === 4 ? "weather" : (root.pageIdx === 5 ? "system" : "mirror"))
                                when: widgetsLoader.item !== null
                            }
                        }

                        // 7: Prayer (lazy loaded)
                        Loader {
                            id: prayerLoader
                            anchors.fill: parent
                            active: root.expanded && root.pageIdx === 7
                            visible: active
                            source: "pages/PrayerPage.qml"
                        }

                        // 8: Social (lazy loaded — frees 2,900 lines from RAM when closed)
                        Loader {
                            id: socialLoader
                            anchors.fill: parent
                            active: root.expanded && root.pageIdx === 8
                            visible: active
                            source: "pages/SocialPage.qml"
                            onLoaded: {
                                if (root.expanded && root.pageIdx === 8 && !root.socialUnlocked) {
                                    root.requestKeyboardFocus();
                                    socialPinFocusDelay.restart();
                                }
                            }
                        }

                        // 9: Monitor (lazy loaded)
                        Loader {
                            id: monitorLoader
                            anchors.fill: parent
                            active: root.expanded && root.pageIdx === 9
                            visible: active
                            source: "pages/MonitorPage.qml"
                            onLoaded: {
                                item.prevPageRequested.connect(() => root.stepPage(-1));
                                item.nextPageRequested.connect(() => root.stepPage(1));
                                item.inputFocusedChanged.connect(() => {
                                    if (item.inputFocused) root.requestKeyboardFocus();
                                    else if (root.expanded) expandedContent.forceActiveFocus();
                                });
                                if (root.pendingRamTab !== "") {
                                    item.openRamDetail();
                                    item.setRamTab(root.pendingRamTab);
                                    root.pendingRamTab = "";
                                }
                            }
                        }

                        // 10: Stocks (lazy loaded)
                        Loader {
                            id: stocksLoader
                            anchors.fill: parent
                            active: root.expanded && root.pageIdx === 10
                            visible: active
                            source: "pages/StocksPage.qml"
                            onLoaded: {
                                if (root.pendingStockAsset >= 0) {
                                    item.selectAsset(root.pendingStockAsset);
                                    root.pendingStockAsset = -1;
                                }
                            }
                        }

                        // 11: Termi-Notch (lazy loaded on first visit, keeps cwd & history alive)
                        Loader {
                            id: termiLoader
                            anchors.fill: parent
                            active: root.termiLoaded
                            visible: root.expanded && root.pageIdx === 11
                            source: "pages/TermiNotchPage.qml"
                            onLoaded: {
                                if (root.expanded && root.pageIdx === 11) {
                                    root.requestKeyboardFocus();
                                    termiFocusDelay.restart();
                                }
                            }
                        }

                        // 12: Control Hub (Controls + Wi-Fi/BT pickers, Notifs, Timer — lazy loaded)
                        Loader {
                            id: hubLoader
                            anchors.fill: parent
                            active: root.expanded && root.pageIdx === 12
                            visible: active
                            source: "pages/HubPage.qml"
                            onLoaded: {
                                item.shell = root;
                                item.inputFocusedChanged.connect(() => {
                                    if (item.inputFocused) root.requestKeyboardFocus();
                                    else if (root.expanded) expandedContent.forceActiveFocus();
                                });
                                if (root.pendingHubPicker === "wifi") { item.openWifiPicker(); root.pendingHubPicker = ""; }
                                else if (root.pendingHubPicker === "bt") { item.openBtPicker(); root.pendingHubPicker = ""; }
                            }
                        }

                        // 13: AlienFX (RGB lighting + Thermal/G-Mode — lazy loaded)
                        Loader {
                            id: alienLoader
                            anchors.fill: parent
                            active: root.expanded && root.pageIdx === 13
                            visible: active
                            source: "pages/AlienFXPage.qml"
                        }
                    }
                }
            }

            // Invisible bottom edge swipe-up close gesture (no visible grey line clutter, pure Droppy glass edge!)
            Item {
                visible: root.expanded && !root.hasCard
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: 8
                z: 30

                MouseArea {
                    id: bottomGrabMa
                    anchors.fill: parent
                    property real startY: 0
                    property bool closed: false
                    onPressed: mouse => {
                        startY = bottomGrabMa.mapToItem(win.contentItem, mouse.x, mouse.y).y;
                        closed = false;
                        notchBox.swipeUpY = 0;
                    }
                    onPositionChanged: mouse => {
                        if (!pressed || closed) return;
                        var curY = bottomGrabMa.mapToItem(win.contentItem, mouse.x, mouse.y).y;
                        var dy = curY - startY;
                        if (dy < 0) {
                            notchBox.swipeUpY = dy * 0.75;
                            if (dy <= -12) {
                                closed = true;
                                notchBox.swipeUpY = 0;
                                root.closeNotch();
                            }
                        }
                    }
                    onReleased: notchBox.swipeUpY = 0
                    onCanceled: notchBox.swipeUpY = 0
                }
            }
        }

        // Detached True-Circle Music Cover Bubble (uses same GPU NotchFrame true-circle + 4-tap RGSS RoundedArt)
        Item {
            id: dualMusicPill
            width: 38
            height: 38
            x: notchBox.x + notchBox.width + (root.dualAgentSplit ? 8 : -18)
            y: notchBox.anchors.topMargin
            visible: opacity > 0.01
            opacity: (root.dualAgentSplit && !root.notchRetracted) ? 1.0 : 0.0
            scale: dualMusicMa.pressed ? 0.90 : (dualMusicHov.hovered ? 1.08 : (root.dualAgentSplit ? 1.0 : 0.68))

            Behavior on x {
                enabled: !root.reducedAnimation
                NumberAnimation { duration: 180; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0] }
            }
            Behavior on opacity {
                enabled: !root.reducedAnimation
                NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
            }
            Behavior on scale {
                enabled: !root.reducedAnimation
                NumberAnimation { duration: 170; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0] }
            }

            NotchFrame {
                anchors.fill: parent
                floatingMode: true
                cornerRadius: 19
                earRadius: 0
                pureBlack: true
                cleanEdge: true
                activeGlow: false
            }

            RoundedArt {
                anchors.centerIn: parent
                width: 24; height: 24
                radius: 6.5
                source: musicPage.artUrl
            }

            HoverHandler { id: dualMusicHov }
            MouseArea {
                id: dualMusicMa
                anchors.fill: parent
                enabled: root.dualAgentSplit
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openPage(0, false)
            }
        }
    }
}
