import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
import Quickshell.Widgets
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import "components"
import "pages"

Window {
    id: root

    visible: (!root.hasFullscreen || root.expanded || root.peekActive || root.hasCard || root.screenRecording || root.callActive) && !root.askCapturingScreen
    width: 680
    height: 368
    color: "transparent"
    flags: Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.Tool

    property int pageIdx: 12 // 0=Music, 1=Ask, 2=Agents, 3=Calendar, 4=Weather, 5=System, 6=Mirror, 7=Prayer, 8=Social, 9=Monitor, 10=Stocks, 11=Termi-Notch, 12=Hub, 13=AlienFX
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
    property bool stayAwake: (typeof backend !== "undefined" && backend) ? backend.stayAwake : false
    property bool camActive: false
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
        if (typeof backend !== "undefined" && backend) stayAwake = Boolean(backend.stayAwake);
    }
    function setStayAwake(v) {
        var next = Boolean(v);
        stayAwake = next;
        if (typeof backend !== "undefined" && backend) backend.setStayAwakeState(next);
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
    onNotchRetractedChanged: Qt.callLater(syncMask)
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
        Qt.callLater(syncMask);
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

    readonly property string helperPath: Quickshell.env("HOME") + "/.config/quickshell/jimmy/helper.py"
    readonly property bool hasPerm: pendingPerm !== null
    readonly property bool hasSocial: socialNotif !== null
    readonly property bool hasCard: hasPerm || hasSocial
    readonly property var permOptions: (pendingPerm && Array.isArray(pendingPerm.options)) ? pendingPerm.options : []
    readonly property bool hasFullscreen: (typeof backend !== "undefined" && backend) ? Boolean(backend.fullscreenHidden) : false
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

    readonly property bool hasTextInputFocused: (root.pageIdx === 1 && root.askInputFocused)
        || (root.pageIdx === 0 && musicPage.searchInputFocused)
        || (root.pageIdx === 8 && root.socialReplyFocused)
        || (root.pageIdx === 9 && root.monitorInputFocused)
        || (root.pageIdx === 11 && root.termiFocused)
        || (root.pageIdx === 3 && root.agendaInputFocused)
        || (root.pageIdx === 12 && root.hubInputFocused)

    function syncMask() {
        if (typeof backend === "undefined" || !backend) return;
        if (root.notchRetracted) {
            var ew = 180;
            var ex = Math.max(0, Math.round((winContent.width - ew) * 0.5));
            backend.updateHitRegion(ex, 0, ew, 4, false);
            return;
        }
        var padX = 28;
        var padBot = 24;
        var totalW = notchBox.width + (root.dualAgentSplit ? 46 : 0);
        var nx = Math.round(notchBox.x) - padX;
        var nw = Math.round(totalW + padX * 2);
        var nh = Math.round(notchBox.y + notchBox.height + padBot);
        backend.updateHitRegion(Math.max(0, nx), 0, nw, nh, root.expanded || root.socialReplyOpen);
    }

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

    function isTyping() {
        return root.hasTextInputFocused || (root.pageIdx === 8 && !root.socialUnlocked);
    }

    function stepPage(delta) {
        if (!root.expanded || root.hasCard) return;
        closeTimer.stop();
        if (root.pageIdx === 11 && termiLoader.item) termiLoader.item.blurInput();
        if (root.pageIdx === 1 && root.askItem) root.askItem.blurInput();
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
        root.requestActivate();
        if (typeof backend !== "undefined" && backend) backend.activateWindow();
    }

    onSocialReplyOpenChanged: {
        if (socialReplyOpen) requestKeyboardFocus();
        syncMask();
    }

    onActiveChanged: {
        if (!root.active && root.expanded && !root.askRecording && !root.dragHover && !root.askCapturingScreen) {
            if (root.socialReplyOpen) {
                root.socialReplyOpen = false;
            } else if (musicPage.searchOpen) {
                musicPage.searchOpen = false;
            } else if (musicPage.outputOpen) {
                musicPage.outputOpen = false;
            } else if (!notchHover.hovered) {
                root.closeNotch();
            }
        }
    }

    function playChime(kind) {
        if ((root.dnd && kind !== "timer") || root.notifMuted || root.notifVolume <= 0) return;
        if (typeof backend !== "undefined" && backend) backend.playChime(String(kind || "complete"));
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
        syncMask();
    }

    function dismissPeek() {
        peekHideTimer.stop();
        peekQueue = [];
        peekActive = false;
        peekCategory = "";
        syncMask();
    }

    function triggerPeek(title, sub, icon, accent, trailing, ringPct, sqBadge, pw, ph, pmode, image) {
        var cat = _peekCategory(title, icon, trailing, pmode);
        var now = Date.now();
        var sig = cat + "|" + String(title || "") + "|" + String(sub || "");
        if (cat !== "hud") {
            var prevSigMs = _lastNotifStamp[sig] || 0;
            if (prevSigMs > 0 && (now - prevSigMs) < 4000) return;
            if (cat === "email") {
                var prevEmailMs = _lastNotifStamp["__email__"] || 0;
                if (prevEmailMs > 0 && (now - prevEmailMs) < 8000) return;
                _lastNotifStamp["__email__"] = now;
            }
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

    function socialKindLabel(notif) {
        if (!notif) return "Notification";
        var body = String(notif.body || "");
        if (!body) return "Notification";
        return body;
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
        socialActionProc.running = true;
        socialInput.text = "";
        socialNotif = null;
        socialReplyOpen = false;
        socialAutoHide.stop();
        triggerPeek(plat, "Reply sent", "send", "#4ade80", "");
    }

    function openSocialNotif() {
        socialNotif = null;
        socialAutoHide.stop();
        root.openPage(8, false);
    }

    function dismissSocialNotif() {
        socialNotif = null;
        socialReplyOpen = false;
        socialAutoHide.stop();
    }

    function sendPermDecision(behavior, answer) {
        pendingPerm = null;
    }

    function openPage(idx, focusAsk) {
        pageIdx = Math.max(0, Math.min(pageCount - 1, idx));
        if (pageIdx === 1 && !askLoaded) askLoaded = true;
        expanded = true;
        closeTimer.stop();
        requestKeyboardFocus();
        if (pageIdx === 1 && focusAsk) {
            askFocusDelay.restart();
        } else if (pageIdx === 8 && !socialUnlocked) {
            socialPinFocusDelay.restart();
        } else if (pageIdx === 11) {
            termiLoaded = true;
            termiFocusDelay.restart();
        } else {
            expandedContent.forceActiveFocus();
        }
        syncMask();
    }

    function openNamedPage(name) {
        var n = String(name || "").toLowerCase();
        var map = {
            "music": 0, "audio": 0, "output": 0, "music-search": 0,
            "ask": 1,
            "agents": 2, "usage": 2,
            "calendar": 3, "widgets": 3,
            "weather": 4,
            "system": 5,
            "mirror": 6,
            "prayer": 7,
            "social": 8,
            "monitor": 9, "cpu": 9, "ram": 9, "remove": 9, "clean": 9,
            "stocks": 10, "gold": 10, "nasdaq": 10, "us30": 10,
            "term": 11, "terminal": 11, "terminotch": 11,
            "hub": 12, "controls": 12, "wifi": 12, "bluetooth": 12, "notifs": 12, "timer": 12, "drop": 12,
            "alienfx": 13, "alien": 13
        };
        var idx = map[n];
        if (idx === undefined) idx = 12;
        if (n === "notifs") root.hubTab = 1;
        else if (n === "timer") root.hubTab = 2;
        else if (n === "drop") root.hubTab = 3;
        else if (idx === 12) root.hubTab = 0;
        root.openPage(idx, idx === 1);
    }

    function closeNotch() {
        expanded = false;
        focusGrabRequested = false;
        if (askItem) askItem.blurInput();
        if (termiLoader.item) termiLoader.item.blurInput();
        hoverOpenTimer.stop();
        closeTimer.stop();
        if (root.autoHide) autoHideTimer.restart();
        syncMask();
    }

    Timer {
        id: autoHideTimer
        interval: 1200
        repeat: false
        onTriggered: {
            if (root.autoHide && !root.expanded && !notchHover.hovered && !edgeHover.hovered) {
                root.edgeRevealed = false;
                root.syncMask();
            }
        }
    }

    function toggleExpanded() {
        if (root.expanded) closeNotch();
        else openPage(root.pageIdx, root.pageIdx === 1);
    }

    function triggerTestPeek(kind) {
        var k = String(kind || "charge");
        if (k === "bt") {
            root.triggerPeek("AirPods Pro", "Connected · 85%", "headphones", "#5ec2ff", "85%", 85, false, 342, 58, "bt");
        } else if (k === "prayer") {
            root.triggerPeek("Maghrib", "It's time to pray", "bedtime", "#ffffff", "17:30", -1, false, 310, 58, "prayer");
        } else {
            root.triggerPeek("Charging", "Charger connected", "bolt", "#4ade80", "100%", 100, false, 330, 54, "charge");
        }
    }

    Connections {
        target: (typeof backend !== "undefined" && backend) ? backend : null
        function onCursorUpdated(gx, gy, near) {
            root.gazeX = gx;
            root.gazeY = gy;
            root.cursorNear = near;
            if (near) {
                if (root.sleepy) root.sleepy = false;
                sleepTimer.restart();
            }
        }
        function onStateChanged() {
            root.stayAwake = Boolean(backend.stayAwake);
            if (backend.brightness >= 0) {
                if (!root.briHudInit) {
                    root.briHudInit = true;
                    root.lastBriVal = backend.brightness;
                } else if (backend.brightness !== root.lastBriVal) {
                    root.lastBriVal = backend.brightness;
                    root.showHud(backend.brightness < 40 ? "brightness_low" : "brightness_high", backend.brightness, "#ffffff", "");
                }
            }
            Qt.callLater(root.syncMask);
        }
        function onPeekRequested(title, subtitle, accent) {
            var isCharge = /charg|battery/i.test(title);
            root.triggerPeek(
                title,
                subtitle,
                isCharge ? "bolt" : "notifications",
                accent || "#4ade80",
                "",
                -1,
                false,
                330,
                54,
                isCharge ? "charge" : "default"
            );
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
                root.openPage(root.pageIdx, false);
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
                root.syncMask();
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
                root.syncMask();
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

    Timer {
        id: sleepTimer
        interval: 26000
        running: !root.expanded && !root.peekActive && !root.hasCard
        repeat: false
        onTriggered: root.sleepy = true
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
        target: root.socialItem
        function onUnlockedChanged() {
            if (!root.socialUnlocked && root.expanded && root.pageIdx === 8) {
                root.requestKeyboardFocus();
                socialPinFocusDelay.restart();
            }
        }
        function onToastRequested(t, s, i, c) { root.triggerPeek(t, s, i, c, ""); }
        function onEmailArrived(sender, subj) {
            root.triggerPeek(sender || "Gmail", subj || "New email", "mail", "#EA4335", "Gmail");
            root.playChime("email");
        }
        function onCloseRequested() { root.closeNotch(); }
        function onPrevPageRequested() { root.stepPage(-1); }
        function onNextPageRequested() { root.stepPage(1); }
    }

    function showPowerPeek() {
        var pctNum = Math.round(UPower.displayDevice.percentage * 100);
        var pct = pctNum + "%";
        if (!UPower.onBattery) {
            var st = UPower.displayDevice.state;
            var title = (st === UPowerDeviceState.FullyCharged || pctNum >= 100) ? "Fully Charged" : "Charging";
            root.triggerPeek(title, "Charger connected", "bolt", "#4ade80", pct, pctNum, false, 330, 54, "charge");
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

    FileView {
        id: salatBarFile
        path: Quickshell.env("HOME") + "/.local/share/caelestia-athan/bar.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: salatBarFile.reload()
        onLoaded: {
            try {
                var d = JSON.parse(salatBarFile.text() || "{}");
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
        if (typeof backend !== "undefined" && backend) {
            backend.setMascotTracking(!root.expanded && !root.peekActive && !root.hasCard);
        }
        if (root.expanded && root.pageIdx === 8 && !root.socialUnlocked) {
            root.requestKeyboardFocus();
            socialPinFocusDelay.restart();
        } else if (root.expanded && root.pageIdx === 11) {
            if (!root.termiLoaded) root.termiLoaded = true;
            root.requestKeyboardFocus();
            termiFocusDelay.restart();
        } else if (root.expanded && !root.hasCard) {
            root.requestKeyboardFocus();
            expandedContent.forceActiveFocus();
        }
        syncMask();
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

    Process { id: prefsSaveProc }
    Process { id: socialActionProc }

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

    Timer {
        interval: 1000; running: root.screenRecording || root.callActive; repeat: true
        onTriggered: {
            if (root.screenRecording) root.recElapsedSec = Math.max(0, Math.floor((Date.now() - root.recStartMs) / 1000));
            if (root.callActive) root.callElapsedSec = Math.max(0, Math.floor((Date.now() - root.callStartMs) / 1000));
        }
    }

    function stopScreenRecording() {
        root.recTestMode = false;
        root.screenRecording = false;
        root.recBackend = "";
        root.recElapsedSec = 0;
    }

    Component.onCompleted: {
        batteryInit = true;
        lastOnBattery = UPower.onBattery;
        lastBatState = UPower.displayDevice.state;
        prefsLoadProc.running = true;
        Qt.callLater(syncMask);
    }

    Item {
        id: winContent
        anchors.fill: parent

        Item {
            id: edgeTrigger
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            width: 180
            height: 4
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
                        root.syncMask();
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
                    case 13: return (alienLoader.item && alienLoader.item.lightsOn) ? alienLoader.item.tint : "#00D4FF";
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

            onXChanged: root.syncMask()
            onYChanged: root.syncMask()
            onWidthChanged: root.syncMask()
            onHeightChanged: root.syncMask()

            Behavior on anchors.horizontalCenterOffset {
                enabled: !root.reducedAnimation
                NumberAnimation {
                    duration: 180
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
                }
            }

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
                            if (u.indexOf("file:///") === 0 && u.charAt(9) === ":") list.push(decodeURIComponent(u.substring(8)));
                            else if (u.indexOf("file://") === 0) list.push(decodeURIComponent(u.substring(7)));
                            else list.push(u);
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

            // Countdown timer live activity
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

            // Camera privacy dot + Focus/DND indicator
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

            // Closed media live activity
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

            // Screen recording live activity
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

            // Call live activity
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
            }

            // Coding agents live activity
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

                Image {
                    Layout.preferredWidth: 20; Layout.preferredHeight: 20
                    Layout.alignment: Qt.AlignVCenter
                    source: Qt.resolvedUrl(agentActivityRow.isAgyPill ? "assets/antigravity.png" : "assets/opencode.png")
                    sourceSize: Qt.size(80, 80)
                    fillMode: Image.PreserveAspectFit
                    mipmap: true; smooth: true
                }

                Item { Layout.fillWidth: true }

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

                Item {
                    visible: !agentsPage.showDoneBadge
                    Layout.preferredWidth: 20; Layout.preferredHeight: 20
                    Layout.alignment: Qt.AlignVCenter
                    Shape {
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true; smooth: true
                        ShapePath {
                            fillColor: "transparent"
                            strokeColor: Qt.rgba(root.agentPillAccent.r, root.agentPillAccent.g, root.agentPillAccent.b, 0.28)
                            strokeWidth: 2.6
                            PathAngleArc { centerX: 10; centerY: 10; radiusX: 7.5; radiusY: 7.5; startAngle: 0; sweepAngle: 360 }
                        }
                    }
                    Shape {
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true; smooth: true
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

            // Peek pill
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

            // Social notification + inline reply card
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
                z: 19

                readonly property string plat: root.socialNotif ? (root.socialNotif.platform || "Messages") : "Messages"
                readonly property string senderName: {
                    var s = root.socialNotif ? String(root.socialNotif.summary || root.socialNotif.sender || plat) : plat;
                    return s.replace(/^\(\d+\)\s*/, "").trim() || plat;
                }
                readonly property string bodyPreview: root.socialKindLabel(root.socialNotif)
                readonly property color platColor: "#30D158"

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    ClippingRectangle {
                        Layout.preferredWidth: 34; Layout.preferredHeight: 34
                        radius: 17; color: "#1C1C1F"
                        Text {
                            anchors.centerIn: parent
                            text: socialCard.senderName.charAt(0).toUpperCase()
                            color: "#FFFFFF"
                            font.family: "SF Pro Text"; font.pixelSize: 14; font.weight: Font.DemiBold
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true; spacing: 1
                        Text { text: socialCard.senderName; color: "#FFFFFF"; font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.Bold; elide: Text.ElideRight; Layout.fillWidth: true }
                        Text { text: socialCard.bodyPreview; color: Qt.rgba(1, 1, 1, 0.80); font.family: "SF Pro Text"; font.pixelSize: 11; elide: Text.ElideRight; Layout.fillWidth: true }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    visible: root.socialReplyOpen
                    spacing: 8
                    Rectangle {
                        Layout.fillWidth: true; height: 28; radius: 14
                        color: Qt.rgba(1, 1, 1, 0.12)
                        TextInput {
                            id: socialInput
                            anchors.fill: parent
                            anchors.leftMargin: 12; anchors.rightMargin: 12
                            color: "#FFFFFF"
                            font.family: "SF Pro Text"; font.pixelSize: 12
                            verticalAlignment: TextInput.AlignVCenter; clip: true
                            Keys.onReturnPressed: root.sendSocialReply()
                            Keys.onEscapePressed: root.dismissSocialNotif()
                        }
                    }
                }
            }

            // Expanded content stage across ALL 14 pages
            Item {
                anchors.fill: parent
                clip: true
                visible: root.expanded && !root.hasCard

                // Invisible top 12px wheel strip so mouse-wheel scrolling at top edge steps pages effortlessly
                MouseArea {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 12
                    z: 25
                    acceptedButtons: Qt.NoButton
                    onWheel: wheel => {
                        var delta = Math.abs(wheel.angleDelta.x) > Math.abs(wheel.angleDelta.y) ? wheel.angleDelta.x : wheel.angleDelta.y;
                        if (delta > 0) root.stepPage(-1);
                        else if (delta < 0) root.stepPage(1);
                    }
                }

                WheelHandler {
                    acceptedModifiers: Qt.AltModifier | Qt.ShiftModifier
                    onWheel: event => {
                        var d = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y) ? event.angleDelta.x : event.angleDelta.y;
                        if (d > 0) root.stepPage(-1);
                        else if (d < 0) root.stepPage(1);
                        event.accepted = true;
                    }
                }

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

                        // 1: Ask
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
                                root.playChime("message");
                            }
                            onOpenCenterRequested: root.openPage(1, false)
                        }

                        // 3=Calendar, 4=Weather, 5=System, 6=Mirror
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

                        // 7: Prayer
                        Loader {
                            id: prayerLoader
                            anchors.fill: parent
                            active: root.expanded && root.pageIdx === 7
                            visible: active
                            source: "pages/PrayerPage.qml"
                        }

                        // 8: Social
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

                        // 9: Monitor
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

                        // 10: Stocks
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

                        // 11: Termi-Notch
                        Loader {
                            id: termiLoader
                            anchors.fill: parent
                            active: root.termiLoaded
                            visible: root.expanded && root.pageIdx === 11
                            source: "pages/TermiNotchPage.qml"
                            onLoaded: {
                                item.requestFocus.connect(() => {
                                    root.requestKeyboardFocus();
                                    termiFocusDelay.restart();
                                });
                                item.prevPageRequested.connect(() => root.stepPage(-1));
                                item.nextPageRequested.connect(() => root.stepPage(1));
                                item.inputFocusedChanged.connect(() => {
                                    if (item.inputFocused) root.requestKeyboardFocus();
                                    else if (root.expanded) expandedContent.forceActiveFocus();
                                });
                                if (root.expanded && root.pageIdx === 11) {
                                    root.requestKeyboardFocus();
                                    termiFocusDelay.restart();
                                }
                            }
                        }

                        // 12: Control Hub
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

                        // 13: AlienFX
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

            // Bottom edge swipe-up close gesture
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
                        startY = bottomGrabMa.mapToItem(winContent, mouse.x, mouse.y).y;
                        closed = false;
                        notchBox.swipeUpY = 0;
                    }
                    onPositionChanged: mouse => {
                        if (!pressed || closed) return;
                        var curY = bottomGrabMa.mapToItem(winContent, mouse.x, mouse.y).y;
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

        // Detached True-Circle Music Cover Bubble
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
