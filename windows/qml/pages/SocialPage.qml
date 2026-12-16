import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import "../components"

Item {
    id: root
    clip: true

    property string activeFilter: "WhatsApp" // "WhatsApp" | "Telegram"
    property var allItems: []
    property var selectedItem: null
    property var activeChat: null
    readonly property bool needsTallView: unlocked && activeChat !== null
    property var chatList: []
    property var chatMessages: []
    property var chatPresence: ({ state: "", lastSeen: 0 })
    property bool showArchived: false
    property string waListTab: "All" // "All" | "Unread" | "Groups"
    property bool photoPickerOpen: false
    property bool threadSearchOpen: false
    property var recentPhotos: []
    property bool sending: false
    property bool renamingChat: false
    property bool recordingVoice: false
    property double recordStartMs: 0
    property int recordElapsedSec: 0
    property string playingAudioUrl: ""
    property string playingAudioKey: ""
    property real audioElapsed: 0
    property real audioDuration: 1
    property double audioStartMs: 0
    property bool hasPin: true
    property bool pinLoaded: false
    property int pinLen: 4
    property bool unlocked: false
    property string pinError: ""
    property var waStatus: ({ status: "stopped", qrPath: "", ts: 0 })
    property var tgStatus: ({ status: "stopped", user: "", error: "" })
    property var gmailStatus: ({ connected: false, email: "", accounts: [] })
    property string gmailError: ""
    property bool gmailAccountsOpen: false
    property bool gmailAddOpen: false
    property bool tgLoginOpen: false
    property bool tgAutoStarted: false
    property var chatsByPlatform: ({ "WhatsApp": [], "Telegram": [], "Gmail": [] })
    property string lastGmailTopId: ""
    readonly property bool replyFocused: replyInput.activeFocus || pinInput.activeFocus || tgApiIdIn.activeFocus || tgApiHashIn.activeFocus || tg2faIn.activeFocus || renameInput.activeFocus || chatSearchIn.activeFocus || threadSearchIn.activeFocus || gmailEmailIn.activeFocus || gmailPassIn.activeFocus
    readonly property string helperPath: Quickshell.env("HOME") + "/.config/quickshell/jimmy/helper.py"

    signal toastRequested(string title, string sub, string icon, color accent)
    signal emailArrived(string sender, string subject)
    signal closeRequested()
    signal prevPageRequested()
    signal nextPageRequested()

    function focusPin() {
        if (!root.unlocked) pinInput.forceActiveFocus();
    }

    readonly property var platforms: [
        { id: "WhatsApp", label: "WA", color: "#30D158", url: "https://web.whatsapp.com" },
        { id: "Telegram", label: "TG", color: "#0A84FF", url: "https://web.telegram.org" },
        { id: "Gmail", label: "Mail", color: "#FF453A", url: "https://mail.google.com" }
    ]

    function detectPlatform(item) {
        var raw = String((item && (item.platform || item.title || item.body)) || "").toLowerCase();
        if (raw.indexOf("whatsapp") >= 0 || raw.indexOf("zapzap") >= 0) return "WhatsApp";
        if (raw.indexOf("instagram") >= 0 || raw.indexOf("insta") >= 0) return "Instagram";
        if (raw.indexOf("twitter") >= 0 || raw.indexOf("x.com") >= 0 || raw === "x") return "Twitter";
        if (raw.indexOf("telegram") >= 0) return "Telegram";
        return String((item && item.platform) || "Social");
    }

    function platformColor(plat) {
        var p = String(plat || "").toLowerCase();
        if (p === "whatsapp") return "#25D366";
        if (p === "instagram") return "#E4405F";
        if (p === "twitter") return "#1DA1F2";
        if (p === "telegram") return "#26A5E4";
        return "#bd95ff";
    }

    readonly property var filteredItems: {
        var out = [];
        for (var i = 0; i < allItems.length; i++) {
            var it = allItems[i];
            var plat = detectPlatform(it);
            var isSocial = (it.kind === "social") || (plat === "WhatsApp" || plat === "Instagram" || plat === "Twitter" || plat === "Telegram");
            if (!isSocial) continue;
            if (activeFilter !== "All" && plat !== activeFilter) continue;
            out.push(it);
        }
        return out;
    }

    function refresh() {
        if (isNativeChatMode()) {
            if (root.activeChat) {
                if (root.activeChat.platform === "gmail" && root.chatMessages.length > 0) return;
                if (!msgsProc.running) {
                    msgsProc.command = ["python3", helperPath, "social-messages", root.activeChat.platform, root.activeChat.id];
                    msgsProc.running = true;
                }
                return;
            } else {
                fetchChatsOnly(false);
            }
        }
        if (!listProc.running) {
            listProc.command = ["python3", helperPath, "notif-list", "--limit", "40"];
            listProc.running = true;
        }
        if (!waStatusProc.running) {
            waStatusProc.command = ["python3", helperPath, "wa-bridge-status"];
            waStatusProc.running = true;
        }
        if (!tgStatusProc.running) {
            tgStatusProc.command = ["python3", helperPath, "tg-bridge-status"];
            tgStatusProc.running = true;
        }
        if (!gmailStatusProc.running) {
            gmailStatusProc.command = ["python3", helperPath, "gmail-status"];
            gmailStatusProc.running = true;
        }
    }

    readonly property int archivedCount: {
        var src = root.chatList || [];
        var cnt = 0;
        for (var i = 0; i < src.length; i++) {
            if (Boolean(src[i].archived)) cnt++;
        }
        return cnt;
    }

    readonly property int unreadChatCount: {
        var src = root.chatList || [];
        var cnt = 0;
        for (var i = 0; i < src.length; i++) {
            var c = src[i];
            if (Boolean(c.archived)) continue;
            if (Number(c.unreadCount || 0) > 0 || Boolean(c.unread)) cnt++;
        }
        return cnt;
    }

    function avatarInitials(rawName) {
        var s = String(rawName || "?").replace(/\s*\(You\)\s*$/i, "").replace(/[^\w\s\u0600-\u06FF]/g, " ").trim();
        if (!s) return "?";
        var parts = s.split(/\s+/);
        if (parts.length >= 2 && parts[0].length > 0 && parts[1].length > 0) {
            return (parts[0].charAt(0) + parts[1].charAt(0)).toUpperCase();
        }
        return s.charAt(0).toUpperCase();
    }

    function avatarBg(rawName) {
        var palette = ["#892252", "#006d5b", "#1f5c87", "#6b3fa0", "#8a4b08", "#2d6a4f"];
        var s = String(rawName || "?");
        var h = 0;
        for (var i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) % 997;
        return palette[h % palette.length];
    }

    function isSelfJid(jid) {
        var u = String((root.waStatus && root.waStatus.user) || "").split(":")[0].split("@")[0];
        var cid = String(jid || "").split("@")[0];
        return u.length > 0 && cid === u;
    }

    function chatDisplayName(c) {
        if (!c) return "";
        var nm = String(c.name || c.id || "").replace(/\s+/g, " ").trim();
        if (isSelfJid(c.id) && nm.toLowerCase().indexOf("(you)") < 0) return nm + " (You)";
        return nm;
    }

    function fmtPreview(raw) {
        var s = String(raw || "").replace(/\s+/g, " ").trim();
        if (s === "Image") return "Photo";
        if (s.indexOf("Image:") === 0) return s.substring(6).trim() || "Photo";
        if (s === "Audio") return "0:00";
        if (s.indexOf("Audio:") === 0) {
            var sec = parseInt(s.substring(6), 10) || 0;
            var mm = Math.floor(sec / 60);
            var ss = sec % 60;
            return mm + ":" + (ss < 10 ? "0" : "") + ss;
        }
        if (s === "Video") return "Video";
        if (s.indexOf("Video:") === 0) return s.substring(6).trim() || "Video";
        if (s === "Sticker") return "Sticker";
        if (s === "Voice call") return "Voice call";
        if (s === "Video call") return "Video call";
        if (s.indexOf("File:") === 0) return s.substring(5).trim();
        return s;
    }

    function previewIcon(raw) {
        var s = String(raw || "").replace(/\s+/g, " ").trim();
        if (s === "Image" || s.indexOf("Image:") === 0) return "photo";
        if (s === "Audio" || s.indexOf("Audio:") === 0) return "mic";
        if (s === "Video" || s.indexOf("Video:") === 0 || s.indexOf("Video call") === 0) return "videocam";
        if (s === "Sticker") return "sticky_note_2";
        if (s.indexOf("Missed") === 0 && s.indexOf("call") >= 0) return "phone_missed";
        if (s.indexOf("Voice call") === 0) return "call";
        if (s.indexOf("File:") === 0) return "description";
        return "";
    }

    function calcBubbleWidth(rawText, maxW) {
        var lines = String(rawText || "").split("\n");
        var maxLen = 0;
        for (var i = 0; i < lines.length; i++) {
            if (lines[i].length > maxLen) maxLen = lines[i].length;
        }
        return Math.max(76, Math.min(maxW, maxLen * 6.8 + 26));
    }

    function fmtDayLabel(tsSec) {
        var t = Number(tsSec || 0);
        if (t <= 0) return "";
        var d = new Date(t * 1000);
        var now = new Date();
        if (d.toDateString() === now.toDateString()) return "Today";
        var yest = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1);
        if (d.toDateString() === yest.toDateString()) return "Yesterday";
        return Qt.formatDate(d, "dd/MM/yyyy");
    }

    readonly property var filteredChats: {
        var q = String(chatSearchIn.text || "").toLowerCase().trim();
        var src = root.chatList || [];
        var out = [];
        for (var i = 0; i < src.length; i++) {
            var c = src[i];
            if (Boolean(c.archived) !== root.showArchived) continue;
            if (root.activeFilter === "WhatsApp" && !root.showArchived) {
                if (root.waListTab === "Unread" && !(Number(c.unreadCount || 0) > 0 || Boolean(c.unread))) continue;
                if (root.waListTab === "Groups" && String(c.id || "").indexOf("@g.us") < 0) continue;
            }
            if (!q) {
                if (Number(c.lastTs || 0) <= 0 && !Boolean(c.pinned)) continue;
                out.push(c);
                continue;
            }
            var nm = String(c.name || c.id || "").toLowerCase();
            var lt = String(c.lastText || "").toLowerCase();
            if (nm.indexOf(q) >= 0 || lt.indexOf(q) >= 0) out.push(c);
        }
        return out;
    }

    readonly property var filteredMessages: {
        var msgs = root.chatMessages || [];
        if (!root.threadSearchOpen) return msgs;
        var q = String(threadSearchIn.text || "").toLowerCase().trim();
        if (!q) return msgs;
        var out = [];
        for (var i = 0; i < msgs.length; i++) {
            var m = msgs[i];
            var txt = String(m.text || "").toLowerCase();
            var snd = String(m.sender || "").toLowerCase();
            if (txt.indexOf(q) >= 0 || snd.indexOf(q) >= 0) out.push(m);
        }
        return out;
    }

    function isNativeChatMode() {
        if (root.activeFilter === "WhatsApp" && root.waStatus.status === "connected") return true;
        if (root.activeFilter === "Telegram" && root.tgStatus.status === "connected") return true;
        if (root.activeFilter === "Gmail" && root.gmailStatus.connected) return true;
        return false;
    }

    readonly property string viewMode: {
        if (root.activeFilter === "Telegram" && (root.tgLoginOpen || root.tgStatus.status === "qr" || root.tgStatus.status === "needs_2fa") && root.tgStatus.status !== "connected") return "tg_login";
        if (root.activeFilter === "Gmail" && (!root.gmailStatus.connected || root.gmailAddOpen)) return "gmail_login";
        if (root.waStatus.status === "qr" && Boolean(root.waStatus.qrPath) && (root.activeFilter === "All" || root.activeFilter === "WhatsApp")) return "wa_qr";
        if (root.isNativeChatMode()) return root.activeChat !== null ? "chat_thread" : "chat_list";
        if (root.filteredItems.length === 0) return "empty";
        return "notifs";
    }

    function linkify(raw) {
        var s = String(raw || "");
        s = s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
        s = s.replace(/(https?:\/\/[^\s<]+)/g, function(url) {
            var label = url;
            if (url.length > 44) {
                var m = url.match(/^https?:\/\/(?:www\.)?([^\/]+)/i);
                label = m ? (m[1] + "/…") : (url.substring(0, 40) + "…");
            }
            return "<a href=\"" + url + "\"><font color=\"#5AC8FA\"><u>" + label + "</u></font></a>";
        });
        return s.replace(/\n/g, "<br/>");
    }

    function fmtClock(tsSec) {
        var t = Number(tsSec || 0);
        if (t <= 0) return "";
        return Qt.formatTime(new Date(t * 1000), "HH:mm");
    }

    function fmtChatTime(tsSec) {
        var t = Number(tsSec || 0);
        if (t <= 0) return "";
        var d = new Date(t * 1000);
        var now = new Date();
        if (d.toDateString() === now.toDateString()) return Qt.formatTime(d, "HH:mm");
        var yest = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1);
        if (d.toDateString() === yest.toDateString()) return "Yesterday";
        return Qt.formatDate(d, "dd/MM");
    }

    function sendTgQr() {
        var aid = tgApiIdIn.text.trim();
        var ah = tgApiHashIn.text.trim();
        if (tgActionProc.running) return;
        tgActionProc.command = (aid && ah)
            ? ["python3", helperPath, "tg-bridge-qr", aid, ah]
            : ["python3", helperPath, "tg-bridge-qr"];
        tgActionProc.running = true;
    }

    function sendTg2fa() {
        var pw = tg2faIn.text;
        if (!pw || tgActionProc.running) return;
        tgActionProc.command = ["python3", helperPath, "tg-bridge-verify", "", "--password", pw];
        tgActionProc.running = true;
    }

    function sendGmailLogin() {
        var em = gmailEmailIn.text.trim();
        var pw = gmailPassIn.text.trim();
        if (!em || !pw) {
            root.gmailError = "Enter Gmail & 16-char App Password";
            return;
        }
        if (gmailActionProc.running) return;
        root.gmailError = "";
        gmailActionProc.actionKind = "login";
        gmailActionProc.command = ["python3", helperPath, "gmail-login", em, pw];
        gmailActionProc.running = true;
    }

    function switchGmailAccount(emailAddr) {
        if (!emailAddr || gmailActionProc.running) return;
        root.gmailAccountsOpen = false;
        root.gmailAddOpen = false;
        root.activeChat = null;
        root.gmailError = "";
        gmailActionProc.actionKind = "switch";
        gmailActionProc.command = ["python3", helperPath, "gmail-switch", String(emailAddr)];
        gmailActionProc.running = true;
    }

    function removeGmailAccount(emailAddr) {
        if (!emailAddr || gmailActionProc.running) return;
        root.activeChat = null;
        root.gmailError = "";
        gmailActionProc.actionKind = "remove";
        gmailActionProc.command = ["python3", helperPath, "gmail-remove", String(emailAddr)];
        gmailActionProc.running = true;
    }

    function startWaBridge() {
        if (waStartProc.running) return;
        waStartProc.command = ["python3", helperPath, "wa-bridge-start"];
        waStartProc.running = true;
    }

    function startTgBridge() {
        if (tgStartProc.running) return;
        tgStartProc.command = ["python3", helperPath, "tg-bridge-start"];
        tgStartProc.running = true;
    }

    function sendReply() {
        if (sending) return;
        var txt = replyInput.text.trim();
        if (!txt) return;
        if (root.activeChat) {
            sending = true;
            if (root.activeChat.platform === "gmail") {
                replyProc.command = ["python3", helperPath, "gmail-reply", String(root.activeChat.replyTo || ""), String(root.activeChat.subject || ""), txt];
            } else {
                replyProc.command = ["python3", helperPath, "social-send", root.activeChat.platform, root.activeChat.id, txt];
            }
            replyProc.running = true;
            replyInput.text = "";
            return;
        }
        if (!selectedItem) return;
        var plat = detectPlatform(selectedItem);
        var sender = String(selectedItem.sender || selectedItem.title || "").replace(/^\(\d+\)\s*/, "").trim();
        var nid = String(selectedItem.notif_id || "");
        if (!nid) {
            root.toastRequested(plat, "No notification ID to reply", "error", "#ffb4ab");
            return;
        }
        var cmd = ["python3", helperPath, "notif-reply", nid, txt, "--platform", plat.toLowerCase(), "--sender", sender];
        if (Boolean(selectedItem.hasInlineReply)) cmd.push("--inline");
        sending = true;
        replyProc.command = cmd;
        replyProc.running = true;
        replyInput.text = "";
        root.toastRequested(plat, "Sending to " + (sender || plat) + "...", "send", platformColor(plat));
    }

    function submitPin() {
        var code = pinInput.text.trim();
        if (!code || pinActionProc.running) return;
        pinError = "";
        pinActionProc.mode = root.hasPin ? "verify" : "set";
        pinActionProc.command = ["python3", helperPath, root.hasPin ? "social-pin-verify" : "social-pin-set", code];
        pinActionProc.running = true;
    }

    Component.onCompleted: {
        pinStatusProc.command = ["python3", helperPath, "social-pin-status"];
        pinStatusProc.running = true;
    }

    onVisibleChanged: {
        if (visible) {
            pinStatusProc.command = ["python3", helperPath, "social-pin-status"];
            pinStatusProc.running = true;
            refresh();
            if (!unlocked) pinInput.forceActiveFocus();
        } else {
            unlocked = false;
            selectedItem = null;
            activeChat = null;
            photoPickerOpen = false;
            threadSearchOpen = false;
            threadSearchIn.text = "";
            if (recordingVoice) cancelVoiceRecord();
            pinInput.text = "";
            pinError = "";
        }
    }

    Process {
        id: pinStatusProc
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { pinStatusProc.buf += l; } }
        onExited: {
            try {
                var d = JSON.parse(pinStatusProc.buf || "{}");
                root.hasPin = Boolean(d.hasPin);
                if (d.pinLen) root.pinLen = Number(d.pinLen);
                root.pinLoaded = true;
            } catch (e) {}
        }
    }

    Process {
        id: pinActionProc
        property string mode: "verify"
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { pinActionProc.buf += l; } }
        onExited: {
            try {
                var d = JSON.parse(pinActionProc.buf || "{}");
                if (d.ok) {
                    root.hasPin = true;
                    if (d.pinLen) root.pinLen = Number(d.pinLen);
                    root.unlocked = true;
                    root.pinError = "";
                    pinInput.text = "";
                    root.refresh();
                } else {
                    root.pinError = String(d.error || "Wrong code");
                    pinInput.text = "";
                    pinShakeAnim.restart();
                    pinInput.forceActiveFocus();
                }
            } catch (e) {
                root.pinError = "Failed";
            }
        }
    }

    Process {
        id: listProc
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { listProc.buf += l; } }
        onExited: {
            try {
                var d = JSON.parse(listProc.buf || "{}");
                var items = d.items || [];
                if (JSON.stringify(items) !== JSON.stringify(root.allItems)) {
                    root.allItems = items;
                }
            } catch (e) {}
        }
    }

    Process {
        id: chatsProc
        property string buf: ""
        property string reqPlatform: ""
        property bool pendingRefetch: false
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { chatsProc.buf += l; } }
        onExited: {
            var plat = chatsProc.reqPlatform;
            try {
                var d = JSON.parse(chatsProc.buf || "{}");
                if (d.chats && plat) {
                    var copy = Object.assign({}, root.chatsByPlatform);
                    copy[plat] = d.chats;
                    root.chatsByPlatform = copy;
                    if (plat === root.activeFilter) {
                        root.chatList = d.chats;
                    }
                    if (plat === "Gmail" && d.chats.length > 0) {
                        var topMail = d.chats[0];
                        var topId = String(topMail.id || topMail.chatId || "");
                        if (topId && root.lastGmailTopId !== "" && topId !== root.lastGmailTopId && (Boolean(topMail.unread) || Number(topMail.unreadCount || 0) > 0)) {
                            root.emailArrived(String(topMail.name || topMail.sender || "Gmail"), String(topMail.lastMessage || topMail.subject || "New email"));
                        }
                        if (topId) root.lastGmailTopId = topId;
                    }
                }
            } catch (e) {}
            if (chatsProc.pendingRefetch) {
                chatsProc.pendingRefetch = false;
                root.fetchChatsOnly(false);
            }
        }
    }

    Process {
        id: msgsProc
        property string buf: ""
        property string lastBuf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { msgsProc.buf += l; } }
        onExited: {
            try {
                if (msgsProc.buf === msgsProc.lastBuf) return;
                var d = JSON.parse(msgsProc.buf || "{}");
                if (d.messages) {
                    msgsProc.lastBuf = msgsProc.buf;
                    if (JSON.stringify(d.messages) !== JSON.stringify(root.chatMessages)) {
                        root.chatMessages = d.messages;
                    }
                }
                if (d.presence) root.chatPresence = d.presence;
            } catch (e) {}
        }
    }

    Process {
        id: replyProc
        onExited: (code) => {
            root.sending = false;
            if (code === 0) {
                if (!root.activeChat) root.selectedItem = null;
                root.refresh();
            } else {
                root.toastRequested("Social", "Reply failed", "error", "#ffb4ab");
            }
        }
    }

    Process { id: actionProc }

    Process {
        id: audioPlayProc
        property string activeUrl: ""
        property string activeKey: ""
        stdout: SplitParser {
            onRead: line => {
                var s = String(line || "").trim();
                if (s.indexOf("DUR:") === 0) {
                    var d = parseFloat(s.substring(4));
                    if (d > 0) root.audioDuration = d;
                }
            }
        }
        onExited: {
            if (root.playingAudioKey === activeKey) {
                root.playingAudioUrl = "";
                root.playingAudioKey = "";
                root.audioElapsed = 0;
            }
        }
    }

    Timer {
        id: audioTimer
        interval: 33
        repeat: true
        running: root.playingAudioKey.length > 0
        onTriggered: root.audioElapsed = Math.min(root.audioDuration, Math.max(0, (Date.now() - root.audioStartMs) / 1000.0))
    }

    Timer {
        id: audioStartTimer
        interval: 30
        repeat: false
        onTriggered: audioPlayProc.running = true
    }

    Process {
        id: voiceRecProc
        onExited: {
            if (root.recordingVoice) {
                root.recordingVoice = false;
            }
        }
    }

    Process {
        id: photoPickProc
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { photoPickProc.buf += l; } }
        onExited: {
            try {
                var arr = JSON.parse(photoPickProc.buf || "[]");
                if (Array.isArray(arr)) root.recentPhotos = arr;
            } catch (e) {}
        }
    }

    function sendPhotoPath(p) {
        if (!p || !root.activeChat) return;
        root.photoPickerOpen = false;
        root.sending = true;
        replyProc.command = ["python3", root.helperPath, "social-send-media", root.activeChat.platform, root.activeChat.id, p, "--kind", "image"];
        replyProc.running = true;
    }

    function pickPhoto() {
        if (!root.activeChat) return;
        root.photoPickerOpen = !root.photoPickerOpen;
        if (root.photoPickerOpen && !photoPickProc.running) {
            photoPickProc.command = [
                "python3", "-c",
                "import os, json; exts=('.png','.jpg','.jpeg','.gif'); dirs=[os.path.expanduser(d) for d in ('~/Pictures','~/Downloads','~/Desktop')]; files=[p for d in dirs if os.path.isdir(d) for r,_,fs in os.walk(d) for f in fs if f.lower().endswith(exts) for p in (os.path.join(r,f),)]; files.sort(key=lambda x: os.path.getmtime(x), reverse=True); print(json.dumps(files[:24]))"
            ];
            photoPickProc.running = true;
        }
    }

    Timer {
        id: recTimer
        interval: 250
        repeat: true
        running: root.recordingVoice
        onTriggered: root.recordElapsedSec = Math.max(0, Math.floor((Date.now() - root.recordStartMs) / 1000))
    }

    function cancelVoiceRecord() {
        root.recordingVoice = false;
        root.recordElapsedSec = 0;
        voiceRecProc.running = false;
    }

    function toggleVoiceRecord() {
        if (!root.activeChat) return;
        var wavPath = (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/jimmy/social_voice.wav";
        if (root.recordingVoice) {
            root.recordingVoice = false;
            root.recordElapsedSec = 0;
            voiceRecProc.running = false;
            root.sending = true;
            replyProc.command = ["python3", root.helperPath, "social-send-media", root.activeChat.platform, root.activeChat.id, wavPath, "--kind", "audio"];
            replyProc.running = true;
        } else {
            root.photoPickerOpen = false;
            root.recordStartMs = Date.now();
            root.recordElapsedSec = 0;
            root.recordingVoice = true;
            voiceRecProc.command = ["pw-record", "--rate=16000", "--channels=1", "--format=s16", wavPath];
            voiceRecProc.running = true;
        }
    }

    function toggleAudio(url, durSec, audioKey) {
        var u = String(url || "");
        if (!u) return;
        var key = String(audioKey || u);
        var path = u.indexOf("file://") === 0 ? u.substring(7) : u;
        var wasSame = (root.playingAudioKey === key);
        var wasRunning = audioPlayProc.running;
        audioStartTimer.stop();
        if (wasRunning || root.playingAudioKey.length > 0) {
            root.playingAudioUrl = "";
            root.playingAudioKey = "";
            root.audioElapsed = 0;
            audioPlayProc.running = false;
            if (wasSame) {
                Quickshell.execDetached(["pkill", "-f", "^mpv --no-config --no-video"]);
                return;
            }
        }
        root.audioElapsed = 0;
        root.audioDuration = (durSec && durSec > 0) ? durSec : 10;
        root.audioStartMs = Date.now();
        audioPlayProc.activeUrl = u;
        audioPlayProc.activeKey = key;
        root.playingAudioUrl = u;
        root.playingAudioKey = key;
        audioPlayProc.command = [
            "sh", "-c",
            "pkill -f '^mpv --no-config --no-video' 2>/dev/null || true; dur=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 \"$1\" 2>/dev/null); echo \"DUR:${dur:-0}\"; exec mpv --no-config --no-video --really-quiet --volume-max=200 --volume=160 \"$1\"",
            "_", path
        ];
        if (wasRunning) {
            audioStartTimer.start();
        } else {
            audioPlayProc.running = true;
        }
    }

    function fetchChatsOnly(forceRefetch) {
        if (!isNativeChatMode() || root.activeChat) return;
        if (chatsProc.running) {
            if (forceRefetch || chatsProc.reqPlatform !== root.activeFilter) {
                chatsProc.pendingRefetch = true;
            }
            return;
        }
        chatsProc.reqPlatform = root.activeFilter;
        chatsProc.command = ["python3", helperPath, "social-chats", root.activeFilter.toLowerCase()];
        chatsProc.running = true;
    }

    Process {
        id: waStatusProc
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { waStatusProc.buf += l; } }
        onExited: {
            try {
                var prev = root.waStatus ? root.waStatus.status : "stopped";
                var next = JSON.parse(waStatusProc.buf || "{}");
                root.waStatus = next;
                if (next.status === "stopped" && root.activeFilter === "WhatsApp") {
                    root.startWaBridge();
                } else if (next.status === "connected" && prev !== "connected" && root.activeFilter === "WhatsApp") {
                    root.fetchChatsOnly();
                }
            } catch (e) {}
        }
    }

    Process {
        id: waStartProc
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { waStartProc.buf += l; } }
        onExited: {
            try {
                var next = JSON.parse(waStartProc.buf || "{}");
                root.waStatus = next;
                if (next.status === "connected" && root.activeFilter === "WhatsApp") {
                    root.fetchChatsOnly();
                }
            } catch (e) {}
        }
    }

    Process {
        id: tgStartProc
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { tgStartProc.buf += l; } }
        onExited: {
            try {
                var next = JSON.parse(tgStartProc.buf || "{}");
                if (next && next.status) root.tgStatus = next;
                if (next.status === "connected" && root.activeFilter === "Telegram") {
                    root.fetchChatsOnly(true);
                }
            } catch (e) {}
        }
    }

    Process {
        id: tgStatusProc
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { tgStatusProc.buf += l; } }
        onExited: {
            try {
                var prev = root.tgStatus ? root.tgStatus.status : "stopped";
                var next = JSON.parse(tgStatusProc.buf || "{}");
                root.tgStatus = next;
                if (next.status === "stopped" && !root.tgAutoStarted) {
                    root.tgAutoStarted = true;
                    root.startTgBridge();
                } else if (next.status === "connected") {
                    root.tgLoginOpen = false;
                    if (prev !== "connected" && root.activeFilter === "Telegram") {
                        root.fetchChatsOnly(true);
                    }
                }
            } catch (e) {}
        }
    }

    Process {
        id: tgActionProc
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { tgActionProc.buf += l; } }
        onExited: {
            try {
                var d = JSON.parse(tgActionProc.buf || "{}");
                if (d.status) root.tgStatus = d;
                if (d.status === "connected") {
                    root.tgLoginOpen = false;
                    tg2faIn.text = "";
                    root.toastRequested("Telegram", "Connected!", "check_circle", "#26A5E4");
                } else if (d.error) {
                    root.toastRequested("Telegram", String(d.error), "error", "#ffb4ab");
                }
            } catch (e) {}
            root.refresh();
        }
    }

    Process {
        id: gmailStatusProc
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { gmailStatusProc.buf += l; } }
        onExited: {
            try {
                var prev = Boolean(root.gmailStatus && root.gmailStatus.connected);
                var next = JSON.parse(gmailStatusProc.buf || "{}");
                root.gmailStatus = next;
                if (next.connected && !prev && root.activeFilter === "Gmail") {
                    root.fetchChatsOnly();
                }
            } catch (e) {}
        }
    }

    Process {
        id: gmailActionProc
        property string actionKind: "login"
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { gmailActionProc.buf += l; } }
        onExited: {
            try {
                var d = JSON.parse(gmailActionProc.buf || "{}");
                if (d.ok) {
                    root.gmailStatus = { connected: Boolean(d.connected), email: String(d.email || ""), accounts: d.accounts || [] };
                    root.gmailError = "";
                    root.gmailAddOpen = false;
                    root.gmailAccountsOpen = false;
                    gmailEmailIn.text = "";
                    gmailPassIn.text = "";
                    var copy = Object.assign({}, root.chatsByPlatform);
                    copy["Gmail"] = [];
                    root.chatsByPlatform = copy;
                    if (root.activeFilter === "Gmail") root.chatList = [];
                    if (gmailActionProc.actionKind === "switch") {
                        root.toastRequested("Mail", String(d.email || "Switched"), "mail", "#0A84FF");
                    } else if (gmailActionProc.actionKind === "remove") {
                        root.toastRequested("Mail", "Account removed", "mail", "#FF453A");
                    } else {
                        root.toastRequested("Mail", String(d.email || "Connected"), "mail", "#30D158");
                    }
                    if (root.activeFilter === "Gmail" && root.gmailStatus.connected) {
                        root.fetchChatsOnly(true);
                    }
                } else {
                    root.gmailError = String(d.error || "Login failed (use App Password)");
                }
            } catch (e) {
                root.gmailError = "Action error";
            }
            root.refresh();
        }
    }

    Timer {
        interval: (root.tgStatus.status === "qr" || root.waStatus.status === "qr") ? 2000 : ((root.activeChat !== null) ? 4500 : 7000)
        running: root.visible && root.unlocked
        repeat: true
        onTriggered: root.refresh()
    }

    // Pure Apple iPhone / macOS Passcode Lock Screen
    Item {
        id: lockScreen
        anchors.fill: parent
        visible: !root.unlocked

        onVisibleChanged: {
            if (visible && root.visible) pinInput.forceActiveFocus();
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: pinInput.forceActiveFocus()
        }

        // Hidden numeric passcode input (instant zero-click focus)
        TextInput {
            id: pinInput
            width: 1; height: 1; opacity: 0
            echoMode: TextInput.Password
            inputMethodHints: Qt.ImhDigitsOnly
            validator: RegularExpressionValidator { regularExpression: /^[0-9]{0,6}$/ }
            onTextChanged: {
                if (root.pinError.length > 0 && text.length > 0) root.pinError = "";
                if (root.hasPin && text.length === root.pinLen) {
                    root.submitPin();
                }
            }
            Keys.onReturnPressed: root.submitPin()
            Keys.onEnterPressed: root.submitPin()
            Keys.onEscapePressed: {
                if (pinInput.text.length > 0) pinInput.text = "";
                else root.closeRequested();
            }
            Keys.onLeftPressed: event => {
                if (pinInput.text.length === 0 || (event.modifiers & Qt.AltModifier)) {
                    root.prevPageRequested();
                    event.accepted = true;
                } else {
                    event.accepted = false;
                }
            }
            Keys.onRightPressed: event => {
                if (pinInput.text.length === 0 || (event.modifiers & Qt.AltModifier)) {
                    root.nextPageRequested();
                    event.accepted = true;
                } else {
                    event.accepted = false;
                }
            }
        }

        Column {
            id: lockCol
            anchors.centerIn: parent
            spacing: 12

            // Pure Seamless Borderless Apple Padlock directly on background
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 36; height: 36; radius: 18
                scale: pinInput.text.length > 0 ? 1.06 : 1.0
                Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                HoverHandler { id: lockBadgeH }
                color: root.pinError.length > 0
                    ? Qt.rgba(1.0, 0.27, 0.23, 0.16)
                    : (lockBadgeH.hovered ? Qt.rgba(1, 1, 1, 0.07) : "transparent")
                border.width: 0
                Behavior on color { ColorAnimation { duration: 150 } }

                Item {
                    id: padlockIcon
                    anchors.centerIn: parent
                    width: 20; height: 22
                    readonly property color icoCol: root.pinError.length > 0 ? "#FF5247" : "#F5F5F7"

                    // Precision Apple SF-Symbols vector padlock
                    Shape {
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true
                        smooth: true
                        ShapePath {
                            fillColor: "transparent"
                            strokeColor: padlockIcon.icoCol
                            strokeWidth: 1.9
                            capStyle: ShapePath.RoundCap
                            startX: 6.0; startY: 10.2
                            PathLine { x: 6.0; y: 6.8 }
                            PathArc { x: 14.0; y: 6.8; radiusX: 4.0; radiusY: 4.0; useLargeArc: false; direction: PathArc.Clockwise }
                            PathLine { x: 14.0; y: 10.2 }
                        }
                        ShapePath {
                            strokeWidth: -1
                            strokeColor: "transparent"
                            fillColor: padlockIcon.icoCol
                            PathSvg { path: "M 6.2 9.4 L 13.8 9.4 Q 16.8 9.4 16.8 12.4 L 16.8 17.2 Q 16.8 20.2 13.8 20.2 L 6.2 20.2 Q 3.2 20.2 3.2 17.2 L 3.2 12.4 Q 3.2 9.4 6.2 9.4 Z" }
                        }
                        ShapePath {
                            strokeWidth: -1
                            strokeColor: "transparent"
                            fillColor: "#0e0f14"
                            PathAngleArc { centerX: 10.0; centerY: 13.8; radiusX: 1.3; radiusY: 1.3; startAngle: 0; sweepAngle: 360 }
                        }
                        ShapePath {
                            fillColor: "transparent"
                            strokeColor: "#0e0f14"
                            strokeWidth: 1.6
                            capStyle: ShapePath.RoundCap
                            startX: 10.0; startY: 14.2
                            PathLine { x: 10.0; y: 16.9 }
                        }
                    }
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.pinError.length > 0 ? root.pinError : ((!root.pinLoaded || root.hasPin) ? "Enter Passcode" : "Set Passcode")
                color: root.pinError.length > 0 ? "#FF5247" : Qt.rgba(1, 1, 1, 0.44)
                font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.Medium
            }

            // Ultra-Clean Minimal Apple Passcode Dots
            Item {
                anchors.horizontalCenter: parent.horizontalCenter
                width: pinDotsRow.implicitWidth
                height: 18

                Row {
                    id: pinDotsRow
                    y: (parent.height - height) / 2
                    x: 0
                    spacing: 11

                    SequentialAnimation {
                        id: pinShakeAnim
                        NumberAnimation { target: pinDotsRow; property: "x"; to: -8; duration: 48; easing.type: Easing.InOutQuad }
                        NumberAnimation { target: pinDotsRow; property: "x"; to: 8; duration: 48; easing.type: Easing.InOutQuad }
                        NumberAnimation { target: pinDotsRow; property: "x"; to: -6; duration: 44; easing.type: Easing.InOutQuad }
                        NumberAnimation { target: pinDotsRow; property: "x"; to: 6; duration: 44; easing.type: Easing.InOutQuad }
                        NumberAnimation { target: pinDotsRow; property: "x"; to: 0; duration: 40; easing.type: Easing.OutQuad }
                    }

                    Repeater {
                        model: root.hasPin ? Math.max(4, root.pinLen) : Math.max(4, Math.min(6, pinInput.text.length))
                        delegate: Item {
                            id: pinDot
                            required property int index
                            readonly property bool filled: index < pinInput.text.length
                            anchors.verticalCenter: parent.verticalCenter
                            width: 9; height: 9
                            scale: filled ? 1.18 : 1.0
                            Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

                            Rectangle {
                                anchors.fill: parent
                                radius: 4.5
                                color: pinDot.filled
                                    ? "#FFFFFF"
                                    : (root.pinError.length > 0 ? Qt.rgba(1, 0.32, 0.28, 0.30) : Qt.rgba(1, 1, 1, 0.16))
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                        }
                    }

                    WaterGlass {
                        visible: !root.hasPin && pinInput.text.length >= 4
                        anchors.verticalCenter: parent.verticalCenter
                        width: 24; height: 24; radius: 12
                        borderless: true
                        active: true
                        hovered: savePinH.hovered
                        activeAlpha: 0.22
                        scale: savePinMa.pressed ? 0.88 : 1.0
                        Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                        HoverHandler { id: savePinH }
                        Text {
                            anchors.centerIn: parent
                            text: "arrow_forward"
                            font.family: "Material Symbols Rounded"
                            font.pixelSize: 14
                            font.variableAxes: ({ "FILL": 1, "wght": 500 })
                            color: "#FFFFFF"
                        }
                        MouseArea {
                            id: savePinMa
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.submitPin()
                        }
                    }
                }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        visible: root.unlocked
        spacing: 8

        // Seamless Apple Liquid Glass Platform Segmented Control (Real Logos, Zero Outer Border Frame)
        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Rectangle {
                height: 28
                implicitWidth: segRow.implicitWidth + 4
                radius: 14
                color: "transparent"
                border.width: 0

                Row {
                    id: segRow
                    anchors.centerIn: parent
                    spacing: 4

                    Repeater {
                        model: root.platforms
                        delegate: Rectangle {
                            id: platTab
                            required property var modelData
                            readonly property bool isAct: root.activeFilter === modelData.id
                            readonly property bool isLive: (modelData.id === "WhatsApp" && root.waStatus.status === "connected")
                                                        || (modelData.id === "Telegram" && root.tgStatus.status === "connected")
                                                        || Boolean(modelData.id === "Gmail" && root.gmailStatus && root.gmailStatus.connected)
                            readonly property color brandCol: modelData.id === "WhatsApp" ? "#30D158" : (modelData.id === "Telegram" ? "#0A84FF" : "#FF453A")
                            height: 24
                            width: segItemRow.implicitWidth + 14
                            radius: 12
                            border.width: 0
                            color: chipH.hovered ? Qt.rgba(1, 1, 1, 0.07) : "transparent"
                            Behavior on color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }
                            HoverHandler { id: chipH }

                            Row {
                                id: segItemRow
                                anchors.centerIn: parent
                                spacing: 6

                                // Crisp GPU-rendered vector brand logos (WhatsApp / Telegram / Mail)
                                Item {
                                    id: platLogoBox
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 14; height: 14
                                    readonly property color logoCol: (platTab.isAct || platTab.isLive) ? platTab.brandCol : Qt.rgba(1, 1, 1, 0.45)

                                    // WhatsApp logo (speech bubble + handset)
                                    Shape {
                                        visible: platTab.modelData.id === "WhatsApp"
                                        anchors.fill: parent
                                        preferredRendererType: Shape.CurveRenderer
                                        antialiasing: true
                                        smooth: true
                                        ShapePath {
                                            strokeWidth: -1; strokeColor: "transparent"
                                            fillColor: platLogoBox.logoCol
                                            PathSvg { path: "M 7 1.1 C 3.74 1.1 1.1 3.7 1.1 6.92 C 1.1 8.05 1.43 9.1 2.0 9.99 L 1.25 12.85 L 4.2 12.1 C 5.04 12.56 6.0 12.82 7 12.82 C 10.26 12.82 12.9 10.22 12.9 6.96 C 12.9 3.7 10.26 1.1 7 1.1 Z" }
                                        }
                                        ShapePath {
                                            strokeWidth: -1; strokeColor: "transparent"
                                            fillColor: "#0c0c10"
                                            PathSvg { path: "M 5.45 4.45 C 5.25 4.45 5.05 4.55 4.9 4.72 C 4.68 4.97 4.4 5.38 4.4 6.05 C 4.4 6.82 4.95 7.62 5.45 8.15 C 6.0 8.72 6.85 9.3 7.82 9.52 C 8.45 9.66 8.92 9.52 9.25 9.22 C 9.48 9.0 9.6 8.7 9.62 8.48 C 9.64 8.32 9.55 8.22 9.42 8.15 L 8.55 7.72 C 8.4 7.65 8.28 7.68 8.18 7.8 L 7.85 8.18 C 7.76 8.28 7.65 8.3 7.52 8.24 C 7.05 8.02 6.32 7.42 5.95 6.82 C 5.88 6.7 5.9 6.58 5.98 6.48 L 6.28 6.14 C 6.36 6.04 6.38 5.92 6.33 5.8 L 5.92 4.72 C 5.85 4.55 5.68 4.45 5.45 4.45 Z" }
                                        }
                                    }

                                    // Telegram paper-plane logo
                                    Shape {
                                        visible: platTab.modelData.id === "Telegram"
                                        anchors.fill: parent
                                        preferredRendererType: Shape.CurveRenderer
                                        antialiasing: true
                                        smooth: true
                                        ShapePath {
                                            strokeWidth: -1; strokeColor: "transparent"
                                            fillColor: platLogoBox.logoCol
                                            PathSvg { path: "M 12.75 2.15 L 1.45 6.52 C 0.95 6.72 0.98 7.38 1.48 7.55 L 4.35 8.48 L 5.45 11.72 C 5.6 12.15 6.15 12.26 6.48 11.94 L 8.02 10.42 L 10.95 12.56 C 11.38 12.88 12.0 12.64 12.12 12.1 L 13.52 2.98 C 13.62 2.38 13.25 1.96 12.75 2.15 Z" }
                                        }
                                        ShapePath {
                                            fillColor: "transparent"
                                            strokeColor: "#0c0c10"
                                            strokeWidth: 1.05
                                            capStyle: ShapePath.RoundCap
                                            startX: 11.3; startY: 3.9
                                            PathLine { x: 5.75; y: 8.75 }
                                        }
                                    }

                                    // Apple Mail / Gmail envelope logo
                                    Shape {
                                        visible: platTab.modelData.id === "Gmail"
                                        anchors.fill: parent
                                        preferredRendererType: Shape.CurveRenderer
                                        antialiasing: true
                                        smooth: true
                                        ShapePath {
                                            strokeWidth: -1; strokeColor: "transparent"
                                            fillColor: platLogoBox.logoCol
                                            PathSvg { path: "M 2.5 2.6 L 11.5 2.6 Q 13.2 2.6 13.2 4.3 L 13.2 9.7 Q 13.2 11.4 11.5 11.4 L 2.5 11.4 Q 0.8 11.4 0.8 9.7 L 0.8 4.3 Q 0.8 2.6 2.5 2.6 Z" }
                                        }
                                        ShapePath {
                                            fillColor: "transparent"
                                            strokeColor: "#0c0c10"
                                            strokeWidth: 1.35
                                            capStyle: ShapePath.RoundCap
                                            joinStyle: ShapePath.RoundJoin
                                            startX: 2.1; startY: 4.3
                                            PathLine { x: 7.0; y: 7.8 }
                                            PathLine { x: 11.9; y: 4.3 }
                                        }
                                    }
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.label
                                    color: platTab.isAct ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.56)
                                    font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: platTab.isAct ? Font.DemiBold : Font.Medium
                                }
                            }

                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (root.activeFilter === modelData.id && !root.activeChat) return;
                                    root.activeFilter = modelData.id;
                                    root.selectedItem = null;
                                    root.activeChat = null;
                                    root.gmailAccountsOpen = false;
                                    root.gmailAddOpen = false;
                                    root.chatMessages = [];
                                    root.chatPresence = ({ state: "", lastSeen: 0 });
                                    root.chatList = root.chatsByPlatform[modelData.id] || [];
                                    root.fetchChatsOnly(true);
                                }
                            }
                        }
                    }
                }
            }

            Item { Layout.fillWidth: true }

            // Link / Connect icon button (for WA or TG when not yet connected)
            Rectangle {
                visible: (root.activeFilter === "WhatsApp" && root.waStatus.status !== "connected")
                      || (root.activeFilter === "Telegram" && root.tgStatus.status !== "connected")
                width: 28; height: 28; radius: 14
                color: linkBtnH.hovered ? Qt.rgba(1, 1, 1, 0.10) : "transparent"
                scale: linkBtnMa.pressed ? 0.88 : 1.0
                Behavior on color { ColorAnimation { duration: 130 } }
                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                HoverHandler { id: linkBtnH }
                Text {
                    anchors.centerIn: parent
                    text: "qr_code_2"
                    font.family: "Material Symbols Rounded"; font.pixelSize: 15
                    font.variableAxes: ({ "FILL": 1, "wght": 500 })
                    color: root.activeFilter === "WhatsApp" ? "#30D158" : "#0A84FF"
                }
                MouseArea {
                    id: linkBtnMa
                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.activeFilter === "WhatsApp") {
                            if (root.waStatus.status === "stopped") root.startWaBridge();
                            else root.refresh();
                        } else if (root.activeFilter === "Telegram") {
                            root.tgLoginOpen = !root.tgLoginOpen;
                            if (root.tgLoginOpen) tgApiIdIn.forceActiveFocus();
                        }
                    }
                }
            }

            // Switch Telegram account (logout + fresh QR)
            Rectangle {
                visible: root.activeFilter === "Telegram" && root.tgStatus.status === "connected"
                width: 28; height: 28; radius: 14
                color: tgSwH.hovered ? Qt.rgba(1, 1, 1, 0.10) : "transparent"
                scale: tgSwMa.pressed ? 0.88 : 1.0
                Behavior on color { ColorAnimation { duration: 130 } }
                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                HoverHandler { id: tgSwH }
                Text {
                    anchors.centerIn: parent
                    text: "switch_account"
                    font.family: "Material Symbols Rounded"; font.pixelSize: 15
                    font.variableAxes: ({ "FILL": 1, "wght": 500 })
                    color: "#0A84FF"
                }
                MouseArea {
                    id: tgSwMa
                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (tgActionProc.running) return;
                        root.tgLoginOpen = true;
                        tgActionProc.command = ["python3", helperPath, "tg-bridge-logout"];
                        tgActionProc.running = true;
                    }
                }
            }

            // Crisp Vector Refresh Button (borderless hover-only Apple style)
            Rectangle {
                width: 26; height: 26; radius: 13
                color: socRefH.hovered ? Qt.rgba(1, 1, 1, 0.12) : "transparent"
                scale: socRefMa.pressed ? 0.88 : 1.0
                Behavior on color { ColorAnimation { duration: 130 } }
                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                HoverHandler { id: socRefH }
                Shape {
                    anchors.centerIn: parent
                    width: 13; height: 13
                    preferredRendererType: Shape.CurveRenderer
                    antialiasing: true
                    smooth: true
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: socRefH.hovered ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.62)
                        strokeWidth: 1.45
                        capStyle: ShapePath.RoundCap
                        PathAngleArc { centerX: 6.5; centerY: 6.5; radiusX: 4.3; radiusY: 4.3; startAngle: -40; sweepAngle: 285 }
                    }
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: socRefH.hovered ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.62)
                        strokeWidth: 1.45
                        capStyle: ShapePath.RoundCap
                        joinStyle: ShapePath.RoundJoin
                        startX: 9.2; startY: 2.0
                        PathLine { x: 10.2; y: 4.2 }
                        PathLine { x: 7.8; y: 4.4 }
                    }
                }
                MouseArea { id: socRefMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.refresh() }
            }

            // Crisp Vector Apple Padlock Button (borderless hover-only)
            Rectangle {
                width: 26; height: 26; radius: 13
                color: socLockH.hovered ? Qt.rgba(1, 1, 1, 0.12) : "transparent"
                scale: socLockMa.pressed ? 0.88 : 1.0
                Behavior on color { ColorAnimation { duration: 130 } }
                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                HoverHandler { id: socLockH }
                Shape {
                    anchors.centerIn: parent
                    width: 12; height: 13
                    preferredRendererType: Shape.CurveRenderer
                    antialiasing: true
                    smooth: true
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: socLockH.hovered ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.62)
                        strokeWidth: 1.4
                        capStyle: ShapePath.RoundCap
                        startX: 3.6; startY: 6.0
                        PathLine { x: 3.6; y: 4.2 }
                        PathArc { x: 8.4; y: 4.2; radiusX: 2.4; radiusY: 2.4; useLargeArc: false; direction: PathArc.Clockwise }
                        PathLine { x: 8.4; y: 6.0 }
                    }
                    ShapePath {
                        strokeWidth: -1; strokeColor: "transparent"
                        fillColor: socLockH.hovered ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.62)
                        PathSvg { path: "M 3.8 5.6 L 8.2 5.6 Q 10.0 5.6 10.0 7.4 L 10.0 10.4 Q 10.0 12.2 8.2 12.2 L 3.8 12.2 Q 2.0 12.2 2.0 10.4 L 2.0 7.4 Q 2.0 5.6 3.8 5.6 Z" }
                    }
                }
                MouseArea { id: socLockMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.unlocked = false; root.selectedItem = null; } }
            }
        }

        // Messages List (or WhatsApp QR Code inside Notch when pairing)
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            // Apple Mail App-Password Login / Add Account inside Notch
            ColumnLayout {
                anchors.centerIn: parent
                width: Math.min(parent.width - 24, 390)
                spacing: 8
                visible: root.viewMode === "gmail_login"

                RowLayout {
                    Layout.fillWidth: true; spacing: 8
                    WaterGlass {
                        visible: Boolean(root.gmailStatus && root.gmailStatus.connected)
                        width: 24; height: 24; radius: 12
                        borderless: true; baseAlpha: 0.06; hoverAlpha: 0.14
                        hovered: gmBackH.hovered
                        HoverHandler { id: gmBackH }
                        Text { anchors.centerIn: parent; text: "chevron_left"; font.family: "Material Symbols Rounded"; font.pixelSize: 16; color: "#FFFFFF" }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.gmailAddOpen = false; root.gmailError = ""; } }
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.gmailStatus.connected ? "Add Gmail Account" : "Connect Gmail"
                        color: "#F5F5F7"; font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.DemiBold
                    }
                    Text {
                        text: "App Password"
                        color: Qt.rgba(1, 1, 1, 0.45); font.family: "SF Pro Text"; font.pixelSize: 10
                    }
                }

                RowLayout {
                    Layout.fillWidth: true; spacing: 6
                    WaterGlass {
                        Layout.fillWidth: true; height: 32; radius: 11
                        active: gmailEmailIn.activeFocus
                        baseAlpha: 0.06; activeAlpha: 0.10
                        border.color: gmailEmailIn.activeFocus ? Qt.rgba(0.04, 0.52, 1.0, 0.72) : Qt.rgba(1, 1, 1, 0.12)
                        MouseArea { anchors.fill: parent; cursorShape: Qt.IBeamCursor; onClicked: gmailEmailIn.forceActiveFocus() }
                        TextInput {
                            id: gmailEmailIn
                            anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10
                            verticalAlignment: TextInput.AlignVCenter
                            color: "#F5F5F7"; font.family: "SF Pro Text"; font.pixelSize: 11; clip: true; selectByMouse: true
                            Text { anchors.fill: parent; verticalAlignment: TextInput.AlignVCenter; text: "name@gmail.com"; color: Qt.rgba(1, 1, 1, 0.38); font: gmailEmailIn.font; visible: !gmailEmailIn.text }
                        }
                    }
                    WaterGlass {
                        Layout.preferredWidth: 124; height: 32; radius: 11
                        active: gmailPassIn.activeFocus
                        baseAlpha: 0.06; activeAlpha: 0.10
                        border.color: gmailPassIn.activeFocus ? Qt.rgba(0.04, 0.52, 1.0, 0.72) : Qt.rgba(1, 1, 1, 0.12)
                        MouseArea { anchors.fill: parent; cursorShape: Qt.IBeamCursor; onClicked: gmailPassIn.forceActiveFocus() }
                        TextInput {
                            id: gmailPassIn
                            anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10
                            verticalAlignment: TextInput.AlignVCenter
                            color: "#F5F5F7"; font.family: "SF Pro Text"; font.pixelSize: 11; echoMode: TextInput.Password; clip: true
                            Keys.onReturnPressed: root.sendGmailLogin()
                            Text { anchors.fill: parent; verticalAlignment: TextInput.AlignVCenter; text: "App Password"; color: Qt.rgba(1, 1, 1, 0.38); font: gmailPassIn.font; visible: !gmailPassIn.text }
                        }
                    }
                    Rectangle {
                        height: 32; width: 68; radius: 16
                        color: gmLoginH.hovered ? "#2B95FF" : "#0A84FF"
                        scale: gmLoginMa.pressed ? 0.94 : 1.0
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Behavior on scale { NumberAnimation { duration: 110 } }
                        HoverHandler { id: gmLoginH }
                        Text { anchors.centerIn: parent; text: gmailActionProc.running ? "..." : "Add"; color: "#FFFFFF"; font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.DemiBold }
                        MouseArea { id: gmLoginMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.sendGmailLogin() }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: root.gmailError.length > 0 || gmailActionProc.running
                    text: gmailActionProc.running ? "Verifying with Gmail..." : root.gmailError
                    color: gmailActionProc.running ? Qt.rgba(1, 1, 1, 0.65) : "#FF453A"; font.family: "SF Pro Text"; font.pixelSize: 10; elide: Text.ElideRight
                }
            }

            // Telegram QR Login inside Notch
            ColumnLayout {
                anchors.centerIn: parent
                width: Math.min(parent.width - 20, 360)
                spacing: 6
                visible: root.viewMode === "tg_login"

                Text {
                    Layout.fillWidth: true
                    text: "Telegram QR · get API ID & Hash from my.telegram.org"
                    color: Qt.rgba(1,1,1,0.70); font.family: "SF Pro Text"; font.pixelSize: 10; elide: Text.ElideRight
                }

                RowLayout {
                    Layout.fillWidth: true; spacing: 6
                    visible: root.tgStatus.status !== "qr" && root.tgStatus.status !== "needs_2fa"
                    Rectangle {
                        Layout.preferredWidth: 85; height: 28; radius: 8; color: Qt.rgba(0.11, 0.09, 0.16, 0.95); border.width: 1; border.color: tgApiIdIn.activeFocus ? "#ffffff" : "#26A5E4"
                        MouseArea { anchors.fill: parent; cursorShape: Qt.IBeamCursor; onClicked: tgApiIdIn.forceActiveFocus() }
                        TextInput { id: tgApiIdIn; anchors.fill: parent; anchors.margins: 6; color: "#ffffff"; font.pixelSize: 10; clip: true; selectByMouse: true
                            Text { anchors.fill: parent; verticalAlignment: Text.AlignVCenter; text: "API ID"; color: Qt.rgba(1,1,1,0.4); font.pixelSize: 10; visible: !tgApiIdIn.text } }
                    }
                    Rectangle {
                        Layout.fillWidth: true; height: 28; radius: 8; color: Qt.rgba(0.11, 0.09, 0.16, 0.95); border.width: 1; border.color: tgApiHashIn.activeFocus ? "#ffffff" : "#26A5E4"
                        MouseArea { anchors.fill: parent; cursorShape: Qt.IBeamCursor; onClicked: tgApiHashIn.forceActiveFocus() }
                        TextInput { id: tgApiHashIn; anchors.fill: parent; anchors.margins: 6; color: "#ffffff"; font.pixelSize: 10; clip: true; selectByMouse: true; Keys.onReturnPressed: root.sendTgQr()
                            Text { anchors.fill: parent; verticalAlignment: Text.AlignVCenter; text: "API Hash"; color: Qt.rgba(1,1,1,0.4); font.pixelSize: 10; visible: !tgApiHashIn.text } }
                    }
                    Rectangle {
                        height: 28; width: 64; radius: 14; color: "#26A5E4"
                        Text { anchors.centerIn: parent; text: "Get QR"; color: "#0d0b14"; font.pixelSize: 10; font.weight: Font.Bold }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.sendTgQr() }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true; spacing: 6
                    visible: root.tgStatus.status === "needs_2fa"
                    Rectangle {
                        Layout.fillWidth: true; height: 28; radius: 8; color: Qt.rgba(0.11, 0.09, 0.16, 0.95); border.width: 1; border.color: tg2faIn.activeFocus ? "#ffffff" : "#26A5E4"
                        MouseArea { anchors.fill: parent; cursorShape: Qt.IBeamCursor; onClicked: tg2faIn.forceActiveFocus() }
                        TextInput { id: tg2faIn; anchors.fill: parent; anchors.margins: 6; color: "#ffffff"; font.pixelSize: 10; echoMode: TextInput.Password; clip: true; selectByMouse: true; Keys.onReturnPressed: root.sendTg2fa()
                            Text { anchors.fill: parent; verticalAlignment: Text.AlignVCenter; text: "Telegram 2FA Password"; color: Qt.rgba(1,1,1,0.4); font.pixelSize: 10; visible: !tg2faIn.text } }
                    }
                    Rectangle {
                        height: 28; width: 64; radius: 14; color: "#26A5E4"
                        Text { anchors.centerIn: parent; text: "Unlock"; color: "#0d0b14"; font.pixelSize: 10; font.weight: Font.Bold }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.sendTg2fa() }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: Boolean(root.tgStatus.error)
                    text: String(root.tgStatus.error || "")
                    color: "#ffb4ab"; font.family: "SF Pro Text"; font.pixelSize: 9; elide: Text.ElideRight
                }

                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: 12
                    visible: root.tgStatus.status === "qr" && Boolean(root.tgStatus.qrPath)

                    Rectangle {
                        width: 118; height: 118; radius: 12; color: "#ffffff"
                        Image {
                            anchors.fill: parent; anchors.margins: 6
                            source: root.tgStatus.qrPath ? ("file://" + root.tgStatus.qrPath + "?t=" + Math.round(root.tgStatus.ts || 0)) : ""
                            fillMode: Image.PreserveAspectFit; cache: false
                        }
                    }
                    ColumnLayout {
                        spacing: 4
                        Text { text: "Telegram QR"; color: "#26A5E4"; font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.Bold }
                        Text { text: "Telegram -> Settings -> Devices\n-> Link Desktop Device"; color: Qt.rgba(1,1,1,0.80); font.family: "SF Pro Text"; font.pixelSize: 10 }
                    }
                }
            }

            RowLayout {
                anchors.centerIn: parent
                spacing: 12
                visible: root.viewMode === "wa_qr"

                Rectangle {
                    width: 128; height: 128; radius: 12
                    color: "#ffffff"
                    Image {
                        anchors.fill: parent; anchors.margins: 6
                        source: root.waStatus.qrPath ? ("file://" + root.waStatus.qrPath + "?t=" + Math.round(root.waStatus.ts || 0)) : ""
                        fillMode: Image.PreserveAspectFit
                        cache: false
                    }
                }

                ColumnLayout {
                    spacing: 4
                    Text { text: "WhatsApp QR"; color: "#25D366"; font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.Bold }
                    Text { text: "Open WhatsApp on phone\nLinked Devices -> Link a Device\nand scan this code"; color: Qt.rgba(1, 1, 1, 0.80); font.family: "SF Pro Text"; font.pixelSize: 10 }
                }
            }

            Column {
                anchors.centerIn: parent; spacing: 4
                visible: root.viewMode === "empty"
                Text { anchors.horizontalCenter: parent.horizontalCenter; text: "forum"; font.family: "Material Symbols Rounded"; font.pixelSize: 22; color: Qt.rgba(1, 1, 1, 0.36) }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "No " + root.activeFilter + " messages yet"
                    horizontalAlignment: Text.AlignHCenter
                    color: Qt.rgba(1, 1, 1, 0.55); font.family: "SF Pro Text"; font.pixelSize: 11
                }
            }

            // macOS Messages-inspired Scrollable Chat List + Glass Search
            ColumnLayout {
                anchors.fill: parent
                spacing: 6
                visible: root.viewMode === "chat_list"

                // Unified Apple Search + Inline Gmail Account Switcher Row
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    // Seamless Borderless Search Pill
                    Rectangle {
                        Layout.fillWidth: true
                        height: 28
                        radius: 14
                        border.width: 0
                        color: chatSearchIn.activeFocus ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(1, 1, 1, 0.055)
                        Behavior on color { ColorAnimation { duration: 130 } }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.IBeamCursor; onClicked: chatSearchIn.forceActiveFocus() }
                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; spacing: 6
                            Text { text: "search"; font.family: "Material Symbols Rounded"; font.pixelSize: 14; color: Qt.rgba(1, 1, 1, 0.45) }
                            TextInput {
                                id: chatSearchIn
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                verticalAlignment: TextInput.AlignVCenter
                                inputMethodHints: Qt.ImhNoPredictiveText
                                color: "#F5F5F7"; font.family: "SF Pro Text"; font.pixelSize: 11; clip: true; selectByMouse: true
                                Text { anchors.fill: parent; verticalAlignment: TextInput.AlignVCenter; text: root.showArchived ? "Search archived" : "Search"; color: Qt.rgba(1, 1, 1, 0.40); font: chatSearchIn.font; visible: !chatSearchIn.text }
                            }
                            Text {
                                visible: chatSearchIn.text.length > 0
                                text: "cancel"; font.family: "Material Symbols Rounded"; font.pixelSize: 14; font.variableAxes: ({ "FILL": 1, "wght": 400 }); color: Qt.rgba(1, 1, 1, 0.45)
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: chatSearchIn.text = "" }
                            }
                        }
                    }

                    // Inline Gmail Account Pill (same row as Search — clean snug Apple pill, zero binding loop)
                    Rectangle {
                        visible: root.activeFilter === "Gmail" && Boolean(root.gmailStatus && root.gmailStatus.connected)
                        height: 28; radius: 14
                        Layout.preferredWidth: gmPillRow.implicitWidth + 18
                        border.width: 0
                        color: root.gmailAccountsOpen ? Qt.rgba(1, 1, 1, 0.13) : (gmAccBarH.hovered ? Qt.rgba(1, 1, 1, 0.095) : Qt.rgba(1, 1, 1, 0.055))
                        Behavior on color { ColorAnimation { duration: 130 } }
                        HoverHandler { id: gmAccBarH }

                        Row {
                            id: gmPillRow
                            anchors.centerIn: parent
                            spacing: 5
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 6; height: 6; radius: 3; color: "#FF453A"
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: String(root.gmailStatus.email || "Gmail").replace(/@gmail\.com$/i, "")
                                color: "#F5F5F7"; font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Medium
                                width: Math.min(implicitWidth, 118)
                                elide: Text.ElideRight
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.gmailAccountsOpen ? "expand_less" : "expand_more"
                                font.family: "Material Symbols Rounded"; font.pixelSize: 15; color: Qt.rgba(1, 1, 1, 0.58)
                            }
                        }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: root.gmailAccountsOpen = !root.gmailAccountsOpen
                        }
                    }

                    // Inline Add Gmail Account button
                    Rectangle {
                        visible: root.activeFilter === "Gmail" && Boolean(root.gmailStatus && root.gmailStatus.connected)
                        width: 28; height: 28; radius: 14
                        border.width: 0
                        color: gmAddBtnH.hovered ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(1, 1, 1, 0.055)
                        scale: gmAddBtnMa.pressed ? 0.88 : 1.0
                        Behavior on color { ColorAnimation { duration: 130 } }
                        Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                        HoverHandler { id: gmAddBtnH }
                        Text { anchors.centerIn: parent; text: "add"; font.family: "Material Symbols Rounded"; font.pixelSize: 16; color: gmAddBtnH.hovered ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.72) }
                        MouseArea {
                            id: gmAddBtnMa
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.gmailAccountsOpen = false;
                                root.gmailError = "";
                                root.gmailAddOpen = true;
                                gmailEmailIn.forceActiveFocus();
                            }
                        }
                    }
                }

                // Inline Borderless Apple Mail Account Switcher Sheet (opens under Search+Account row)
                Rectangle {
                    Layout.fillWidth: true
                    visible: root.activeFilter === "Gmail" && Boolean(root.gmailStatus && root.gmailStatus.connected) && root.gmailAccountsOpen
                    implicitHeight: gmAccCol.implicitHeight + 10
                    radius: 13
                    border.width: 0
                    color: Qt.rgba(1, 1, 1, 0.065)

                    ColumnLayout {
                        id: gmAccCol
                        anchors.fill: parent; anchors.margins: 5
                        spacing: 2

                        Repeater {
                            model: (root.gmailStatus && root.gmailStatus.accounts && root.gmailStatus.accounts.length > 0)
                                   ? root.gmailStatus.accounts
                                   : (root.gmailStatus && root.gmailStatus.email ? [root.gmailStatus.email] : [])
                            delegate: Rectangle {
                                required property string modelData
                                readonly property bool isCur: modelData.toLowerCase() === String(root.gmailStatus.email || "").toLowerCase()
                                Layout.fillWidth: true
                                height: 28; radius: 9
                                color: isCur ? Qt.rgba(0.04, 0.52, 1.0, 0.18) : (gmRowH.hovered ? Qt.rgba(1, 1, 1, 0.08) : "transparent")
                                HoverHandler { id: gmRowH }

                                RowLayout {
                                    anchors.fill: parent; anchors.leftMargin: 9; anchors.rightMargin: 6; spacing: 6
                                    Text {
                                        text: isCur ? "check_circle" : "mail"
                                        font.family: "Material Symbols Rounded"; font.pixelSize: 14
                                        font.variableAxes: ({ "FILL": 1, "wght": 500 })
                                        color: isCur ? "#0A84FF" : Qt.rgba(1, 1, 1, 0.48)
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: modelData
                                        color: isCur ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.78)
                                        font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: isCur ? Font.Medium : Font.Normal
                                        elide: Text.ElideRight
                                    }
                                    Rectangle {
                                        width: 20; height: 20; radius: 10
                                        color: gmRmH.hovered ? Qt.rgba(1, 0.27, 0.23, 0.25) : "transparent"
                                        HoverHandler { id: gmRmH }
                                        Text { anchors.centerIn: parent; text: "delete"; font.family: "Material Symbols Rounded"; font.pixelSize: 13; color: gmRmH.hovered ? "#FF453A" : Qt.rgba(1, 1, 1, 0.36) }
                                        MouseArea {
                                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                            onClicked: root.removeGmailAccount(modelData)
                                        }
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent; anchors.rightMargin: 28
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (!isCur) root.switchGmailAccount(modelData);
                                        else root.gmailAccountsOpen = false;
                                    }
                                }
                            }
                        }
                    }
                }

                // Apple Pill Filter Chips (All | Unread | Groups) + Archived
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 5
                    visible: root.activeFilter === "WhatsApp"

                    Rectangle {
                        visible: root.showArchived
                        height: 22
                        width: backArchRow.implicitWidth + 14
                        radius: 11
                        color: Qt.rgba(0.19, 0.82, 0.35, 0.16)
                        border.width: 1; border.color: Qt.rgba(0.19, 0.82, 0.35, 0.38)
                        Row {
                            id: backArchRow
                            anchors.centerIn: parent; spacing: 3
                            Text { anchors.verticalCenter: parent.verticalCenter; text: "arrow_back"; font.family: "Material Symbols Rounded"; font.pixelSize: 12; color: "#30D158" }
                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Archived"; color: "#30D158"; font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.Medium }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.showArchived = false }
                    }

                    Repeater {
                        model: root.showArchived ? [] : [
                            { id: "All", label: "All" },
                            { id: "Unread", label: root.unreadChatCount > 0 ? ("Unread · " + root.unreadChatCount) : "Unread" },
                            { id: "Groups", label: "Groups" }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool active: root.waListTab === modelData.id
                            height: 22
                            width: fChipLbl.implicitWidth + 16
                            radius: 11
                            color: active ? Qt.rgba(0.19, 0.82, 0.35, 0.18) : (fChipH.hovered ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(1, 1, 1, 0.055))
                            Behavior on color { ColorAnimation { duration: 130 } }
                            HoverHandler { id: fChipH }
                            Text {
                                id: fChipLbl
                                anchors.centerIn: parent
                                text: modelData.label
                                color: active ? "#30D158" : Qt.rgba(1, 1, 1, 0.62)
                                font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: active ? Font.DemiBold : Font.Medium
                            }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: root.waListTab = modelData.id
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        visible: !root.showArchived && root.archivedCount > 0
                        height: 22
                        width: archRow.implicitWidth + 14
                        radius: 11
                        color: archH.hovered ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(1, 1, 1, 0.055)
                        Behavior on color { ColorAnimation { duration: 130 } }
                        HoverHandler { id: archH }
                        Row {
                            id: archRow
                            anchors.centerIn: parent; spacing: 4
                            Text { anchors.verticalCenter: parent.verticalCenter; text: "archive"; font.family: "Material Symbols Rounded"; font.pixelSize: 12; color: Qt.rgba(1, 1, 1, 0.58) }
                            Text { anchors.verticalCenter: parent.verticalCenter; text: String(root.archivedCount); color: "#30D158"; font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold; font.features: ({ "tnum": 1 }) }
                        }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: root.showArchived = true
                        }
                    }
                }

                ListView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 2
                    clip: true
                    cacheBuffer: 0
                    model: root.filteredChats

                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        readonly property bool isWa: root.activeFilter === "WhatsApp"
                        readonly property bool isGmail: root.activeFilter === "Gmail"
                        readonly property color pCol: isWa ? "#30D158" : root.platformColor(root.activeFilter)
                        readonly property int unreadCount: Number(modelData.unreadCount || (modelData.unread ? 1 : 0))
                        readonly property bool isUnread: unreadCount > 0
                        readonly property bool isSelf: isWa && root.isSelfJid(modelData.id)
                        readonly property string dispName: isWa ? root.chatDisplayName(modelData) : String(modelData.name || modelData.id).replace(/\s+/g, " ").trim()
                        width: ListView.view ? ListView.view.width : parent.width
                        height: 50
                        radius: 12
                        clip: true
                        color: cH.hovered ? Qt.rgba(1, 1, 1, 0.085) : "transparent"
                        Behavior on color { ColorAnimation { duration: 120 } }
                        HoverHandler { id: cH }

                        // Subtle macOS Messages inset hairline divider
                        Rectangle {
                            visible: index > 0 && !cH.hovered
                            anchors.top: parent.top
                            anchors.left: parent.left; anchors.leftMargin: 54
                            anchors.right: parent.right; anchors.rightMargin: 10
                            height: 1
                            color: Qt.rgba(1, 1, 1, 0.055)
                        }

                        ClippingRectangle {
                            id: rowAvBox
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            width: 36; height: 36; radius: 18
                            color: (isGmail && chatAv.status === Image.Ready) ? "#FFFFFF" : (isWa ? root.avatarBg(dispName) : Qt.rgba(pCol.r, pCol.g, pCol.b, 0.22))
                            Image {
                                id: chatAv
                                anchors.fill: parent
                                visible: Boolean(modelData.avatar)
                                source: modelData.avatar || ""
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: false; mipmap: true; smooth: true; cache: true
                                sourceSize: Qt.size(128, 128)
                            }
                            Text {
                                anchors.centerIn: parent
                                visible: chatAv.status !== Image.Ready
                                text: root.avatarInitials(dispName)
                                color: "#FFFFFF"; font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.DemiBold
                            }
                        }

                        Item {
                            anchors.left: rowAvBox.right
                            anchors.leftMargin: 10
                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom

                            Text {
                                id: rowTimeTxt
                                anchors.top: parent.top
                                anchors.topMargin: 8
                                anchors.right: parent.right
                                visible: Boolean(modelData.lastTs)
                                text: root.fmtChatTime(modelData.lastTs)
                                color: isUnread ? pCol : Qt.rgba(1, 1, 1, 0.42)
                                font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: isUnread ? Font.DemiBold : Font.Normal
                                font.features: ({ "tnum": 1 })
                            }

                            Text {
                                anchors.top: parent.top
                                anchors.topMargin: 7
                                anchors.left: parent.left
                                anchors.right: rowTimeTxt.visible ? rowTimeTxt.left : parent.right
                                anchors.rightMargin: rowTimeTxt.visible ? 6 : 0
                                text: dispName
                                color: "#F5F5F7"
                                font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: isUnread ? Font.Bold : Font.Medium
                                maximumLineCount: 1; elide: Text.ElideRight
                            }

                            Row {
                                id: rowRightBadges
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 8
                                anchors.right: parent.right
                                spacing: 5
                                Text {
                                    visible: Boolean(modelData.pinned)
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "keep"
                                    rotation: 35
                                    font.family: "Material Symbols Rounded"; font.pixelSize: 12; color: Qt.rgba(1, 1, 1, 0.40)
                                }
                                Rectangle {
                                    visible: isUnread
                                    anchors.verticalCenter: parent.verticalCenter
                                    height: 16
                                    width: Math.max(16, unreadLbl.implicitWidth + 8)
                                    radius: 8
                                    color: pCol
                                    Text {
                                        id: unreadLbl
                                        anchors.centerIn: parent
                                        text: unreadCount > 99 ? "99+" : String(unreadCount)
                                        color: isWa ? "#061a0e" : "#FFFFFF"
                                        font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.Bold
                                        font.features: ({ "tnum": 1 })
                                    }
                                }
                            }

                            Row {
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 8
                                anchors.left: parent.left
                                anchors.right: rowRightBadges.left
                                anchors.rightMargin: 6
                                spacing: 3
                                clip: true
                                Text {
                                    visible: Boolean(modelData.lastFromMe)
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: (isSelf || modelData.lastAck === undefined || Number(modelData.lastAck || 0) >= 3 || Boolean(modelData.lastRead)) ? "done_all" : "done"
                                    font.family: "Material Symbols Rounded"; font.pixelSize: 12
                                    color: (isSelf || Boolean(modelData.lastRead) || Number(modelData.lastAck || 0) >= 4) ? "#5AC8FA" : Qt.rgba(1, 1, 1, 0.42)
                                }
                                Text {
                                    id: prevIcoTxt
                                    readonly property string pIco: root.previewIcon(modelData.lastText)
                                    visible: pIco.length > 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: pIco
                                    font.family: "Material Symbols Rounded"; font.pixelSize: 12
                                    color: pIco === "mic" ? "#30D158" : Qt.rgba(1, 1, 1, 0.48)
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.max(20, parent.width - (Boolean(modelData.lastFromMe) ? 15 : 0) - (prevIcoTxt.visible ? 15 : 0))
                                    text: root.fmtPreview(modelData.lastText)
                                    color: isUnread ? Qt.rgba(1, 1, 1, 0.88) : Qt.rgba(1, 1, 1, 0.50)
                                    font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: isUnread ? Font.Medium : Font.Normal
                                    maximumLineCount: 1; elide: Text.ElideRight
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                msgsProc.lastBuf = "";
                                msgsProc.buf = "";
                                root.photoPickerOpen = false;
                                root.threadSearchOpen = false;
                                threadSearchIn.text = "";
                                root.renamingChat = false;
                                root.activeChat = {
                                    id: modelData.id,
                                    name: modelData.name,
                                    avatar: modelData.avatar || "",
                                    replyTo: modelData.replyTo || "",
                                    subject: modelData.subject || "",
                                    platform: root.activeFilter.toLowerCase()
                                };
                                root.chatMessages = [];
                                root.chatPresence = ({ state: "", lastSeen: 0 });
                                root.refresh();
                                replyInput.forceActiveFocus();
                            }
                        }
                    }
                }
            }

            // macOS Messages-inspired Conversation Thread
            ColumnLayout {
                id: chatThreadCol
                anchors.fill: parent
                spacing: 6
                visible: root.viewMode === "chat_thread"
                readonly property bool isWa: Boolean(root.activeChat && root.activeChat.platform === "whatsapp")
                readonly property bool isGmail: Boolean(root.activeChat && root.activeChat.platform === "gmail")
                readonly property bool isSelf: isWa && Boolean(root.activeChat && root.isSelfJid(root.activeChat.id))
                readonly property bool isGroup: isWa && Boolean(root.activeChat && String(root.activeChat.id || "").indexOf("@g.us") >= 0)
                readonly property string dispHeaderName: root.activeChat ? (isWa ? root.chatDisplayName(root.activeChat) : (root.activeChat.name || root.activeChat.id)) : ""

                RowLayout {
                    Layout.fillWidth: true; spacing: 8
                    WaterGlass {
                        width: 26; height: 26; radius: 13
                        borderless: true; baseAlpha: 0.06; hoverAlpha: 0.14
                        hovered: backChatH.hovered
                        scale: backChatMa.pressed ? 0.88 : 1.0
                        Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                        HoverHandler { id: backChatH }
                        Text { anchors.centerIn: parent; text: "chevron_left"; font.family: "Material Symbols Rounded"; font.pixelSize: 17; color: "#FFFFFF" }
                        MouseArea {
                            id: backChatMa
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.activeChat = null;
                                root.photoPickerOpen = false;
                                root.threadSearchOpen = false;
                                threadSearchIn.text = "";
                                root.renamingChat = false;
                                if (root.recordingVoice) root.cancelVoiceRecord();
                                root.chatPresence = ({ state: "", lastSeen: 0 });
                                root.refresh();
                            }
                        }
                    }
                    ClippingRectangle {
                        width: 28; height: 28; radius: 14
                        color: (chatThreadCol.isGmail && hdrAv.status === Image.Ready) ? "#FFFFFF" : (root.activeChat ? (chatThreadCol.isWa ? root.avatarBg(chatThreadCol.dispHeaderName) : Qt.rgba(root.platformColor(root.activeChat.platform).r, root.platformColor(root.activeChat.platform).g, root.platformColor(root.activeChat.platform).b, 0.25)) : "#0A84FF")
                        Image {
                            id: hdrAv
                            anchors.fill: parent
                            visible: Boolean(root.activeChat && root.activeChat.avatar)
                            source: root.activeChat ? (root.activeChat.avatar || "") : ""
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: false; mipmap: true; smooth: true; cache: true
                            sourceSize: Qt.size(128, 128)
                        }
                        Text {
                            anchors.centerIn: parent
                            visible: hdrAv.status !== Image.Ready
                            text: root.avatarInitials(chatThreadCol.dispHeaderName)
                            color: "#FFFFFF"; font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true; spacing: 0
                        visible: !root.renamingChat
                        Text {
                            Layout.fillWidth: true
                            text: chatThreadCol.dispHeaderName
                            color: "#F5F5F7"; font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.DemiBold; elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: true
                            readonly property bool isSelfChat: chatThreadCol.isSelf
                            readonly property string st: String((root.chatPresence && root.chatPresence.state) || "")
                            readonly property bool isLive: st === "available" || st === "composing" || st === "recording"
                            visible: chatThreadCol.isWa && (isSelfChat || Boolean(root.chatPresence && root.chatPresence.state))
                            text: {
                                if (st === "composing") return "typing...";
                                if (st === "recording") return "recording audio...";
                                if (isSelfChat) return "Message yourself";
                                if (st === "available") return "online";
                                if (root.chatPresence && Number(root.chatPresence.lastSeen || 0) > 0) return "last seen " + root.fmtChatTime(root.chatPresence.lastSeen);
                                return "offline";
                            }
                            color: isLive ? "#30D158" : Qt.rgba(1, 1, 1, 0.45)
                            font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: isLive ? Font.Medium : Font.Normal
                            elide: Text.ElideRight
                        }
                    }
                    WaterGlass {
                        Layout.fillWidth: true; height: 24; radius: 12
                        visible: root.renamingChat
                        active: true; baseAlpha: 0.08; activeAlpha: 0.10
                        border.color: Qt.rgba(0.19, 0.82, 0.35, 0.55)
                        TextInput {
                            id: renameInput
                            anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10
                            color: "#F5F5F7"; font.family: "SF Pro Text"; font.pixelSize: 11; verticalAlignment: TextInput.AlignVCenter; clip: true
                            Keys.onEscapePressed: root.renamingChat = false
                            Keys.onReturnPressed: {
                                var nm = renameInput.text.trim();
                                if (nm && root.activeChat) {
                                    Quickshell.execDetached(["python3", root.helperPath, "social-rename", root.activeChat.platform, root.activeChat.id, nm]);
                                    root.activeChat = { id: root.activeChat.id, name: nm, avatar: root.activeChat.avatar || "", platform: root.activeChat.platform };
                                    root.renamingChat = false;
                                    root.refresh();
                                }
                            }
                        }
                    }
                    WaterGlass {
                        visible: Boolean(root.activeChat && root.activeChat.platform !== "gmail")
                        width: 24; height: 24; radius: 12
                        borderless: true; baseAlpha: 0.06; hoverAlpha: 0.14; activeAlpha: 0.20
                        active: root.threadSearchOpen; hovered: tSrchH.hovered
                        HoverHandler { id: tSrchH }
                        Text { anchors.centerIn: parent; text: "search"; font.family: "Material Symbols Rounded"; font.pixelSize: 13; color: root.threadSearchOpen ? "#30D158" : Qt.rgba(1, 1, 1, 0.72) }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.threadSearchOpen = !root.threadSearchOpen;
                                if (root.threadSearchOpen) threadSearchIn.forceActiveFocus();
                                else threadSearchIn.text = "";
                            }
                        }
                    }
                    WaterGlass {
                        visible: chatThreadCol.isGmail && Boolean(mailReaderFlick.mailMsg && mailReaderFlick.mailMsg.htmlPath)
                        width: 24; height: 24; radius: 12
                        borderless: true; baseAlpha: 0.06; hoverAlpha: 0.14
                        hovered: gmOpenH.hovered
                        HoverHandler { id: gmOpenH }
                        Text { anchors.centerIn: parent; text: "open_in_new"; font.family: "Material Symbols Rounded"; font.pixelSize: 13; color: Qt.rgba(1, 1, 1, 0.78) }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: if (mailReaderFlick.mailMsg && mailReaderFlick.mailMsg.htmlPath) Qt.openUrlExternally(mailReaderFlick.mailMsg.htmlPath)
                        }
                    }
                    WaterGlass {
                        visible: chatThreadCol.isWa
                        width: 24; height: 24; radius: 12
                        borderless: true; baseAlpha: 0.06; hoverAlpha: 0.14
                        hovered: tRenH.hovered
                        HoverHandler { id: tRenH }
                        Text { anchors.centerIn: parent; text: root.renamingChat ? "close" : "edit"; font.family: "Material Symbols Rounded"; font.pixelSize: 12; color: Qt.rgba(1, 1, 1, 0.72) }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.renamingChat = !root.renamingChat;
                                if (root.renamingChat) {
                                    renameInput.text = root.activeChat ? (root.activeChat.name || "") : "";
                                    renameInput.forceActiveFocus();
                                    renameInput.selectAll();
                                }
                            }
                        }
                    }
                }

                // Inline Message Search inside Conversation
                WaterGlass {
                    Layout.fillWidth: true
                    height: 26
                    radius: 13
                    visible: root.threadSearchOpen
                    active: threadSearchIn.activeFocus
                    baseAlpha: 0.06; activeAlpha: 0.10
                    border.color: threadSearchIn.activeFocus ? Qt.rgba(0.19, 0.82, 0.35, 0.55) : Qt.rgba(1, 1, 1, 0.10)
                    RowLayout {
                        anchors.fill: parent; anchors.leftMargin: 9; anchors.rightMargin: 9; spacing: 5
                        Text { text: "search"; font.family: "Material Symbols Rounded"; font.pixelSize: 13; color: Qt.rgba(1, 1, 1, 0.45) }
                        TextInput {
                            id: threadSearchIn
                            Layout.fillWidth: true; Layout.fillHeight: true
                            verticalAlignment: TextInput.AlignVCenter
                            color: "#F5F5F7"; font.family: "SF Pro Text"; font.pixelSize: 11; clip: true
                            Keys.onEscapePressed: { root.threadSearchOpen = false; threadSearchIn.text = ""; }
                            Text { anchors.fill: parent; verticalAlignment: TextInput.AlignVCenter; text: "Search messages..."; color: Qt.rgba(1, 1, 1, 0.40); font: threadSearchIn.font; visible: !threadSearchIn.text }
                        }
                        Text {
                            visible: threadSearchIn.text.length > 0
                            text: "cancel"; font.family: "Material Symbols Rounded"; font.pixelSize: 13; font.variableAxes: ({ "FILL": 1, "wght": 400 }); color: Qt.rgba(1, 1, 1, 0.45)
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: threadSearchIn.text = "" }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumHeight: 40
                    radius: 14
                    clip: true
                    color: Qt.rgba(1, 1, 1, 0.036)
                    border.width: 0

                    // Dedicated Apple Mail Reader View (Column inside Flickable for rock-solid wrap & scroll)
                    Flickable {
                        id: mailReaderFlick
                        visible: chatThreadCol.isGmail
                        anchors.fill: parent
                        anchors.margins: 10
                        clip: true
                        contentWidth: width
                        contentHeight: mailReaderCol.height + 10
                        boundsBehavior: Flickable.StopAtBounds
                        flickableDirection: Flickable.VerticalFlick
                        onVisibleChanged: if (visible) contentY = 0

                        readonly property var mailMsg: (root.chatMessages && root.chatMessages.length > 0) ? root.chatMessages[0] : null
                        readonly property string mailRenderImg: (mailMsg && mailMsg.renderImage) ? String(mailMsg.renderImage) : ""
                        readonly property bool hasRenderImg: mailRenderImg.length > 0 && mailRenderImage.status !== Image.Error
                        readonly property string mailSubj: {
                            if (root.activeChat && root.activeChat.subject) return String(root.activeChat.subject);
                            var raw = mailMsg ? String(mailMsg.text || "") : "";
                            var idx = raw.indexOf("\n\n");
                            return idx > 0 ? raw.substring(0, idx).trim() : "(No subject)";
                        }
                        readonly property string mailBody: {
                            var raw = mailMsg ? String(mailMsg.text || "") : "";
                            if (!raw) return msgsProc.running ? "Loading email..." : "";
                            var idx = raw.indexOf("\n\n");
                            return idx > 0 ? raw.substring(idx + 2).trim() : raw;
                        }

                        Column {
                            id: mailReaderCol
                            width: mailReaderFlick.width
                            spacing: 7

                            Text {
                                width: mailReaderCol.width
                                text: mailReaderFlick.mailSubj
                                color: "#FFFFFF"
                                font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.DemiBold
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                maximumLineCount: 2
                                elide: Text.ElideRight
                            }

                            Item {
                                width: mailReaderCol.width
                                height: Math.max(mailFromTxt.implicitHeight, mailDateTxt.implicitHeight)
                                Text {
                                    id: mailDateTxt
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: Boolean(mailReaderFlick.mailMsg && mailReaderFlick.mailMsg.ts)
                                    text: mailReaderFlick.mailMsg ? root.fmtChatTime(mailReaderFlick.mailMsg.ts) : ""
                                    color: Qt.rgba(1, 1, 1, 0.42)
                                    font.family: "SF Pro Text"; font.pixelSize: 10
                                    font.features: ({ "tnum": 1 })
                                }
                                Text {
                                    id: mailFromTxt
                                    anchors.left: parent.left
                                    anchors.right: mailDateTxt.visible ? mailDateTxt.left : parent.right
                                    anchors.rightMargin: mailDateTxt.visible ? 8 : 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: (mailReaderFlick.mailMsg ? String(mailReaderFlick.mailMsg.sender || "") : (root.activeChat ? String(root.activeChat.name || "") : ""))
                                          + ((root.activeChat && root.activeChat.replyTo) ? (" · " + root.activeChat.replyTo) : "")
                                    color: Qt.rgba(1, 1, 1, 0.50)
                                    font.family: "SF Pro Text"; font.pixelSize: 10
                                    elide: Text.ElideRight
                                }
                            }

                            Rectangle {
                                width: mailReaderCol.width
                                height: 1
                                color: Qt.rgba(1, 1, 1, 0.07)
                            }

                            ClippingRectangle {
                                visible: mailReaderFlick.hasRenderImg
                                width: mailReaderCol.width
                                height: (mailRenderImage.status === Image.Ready && mailRenderImage.implicitWidth > 0)
                                        ? Math.round(width * mailRenderImage.implicitHeight / mailRenderImage.implicitWidth)
                                        : 160
                                radius: 10
                                color: "#FFFFFF"
                                Image {
                                    id: mailRenderImage
                                    anchors.fill: parent
                                    source: mailReaderFlick.mailRenderImg
                                    fillMode: Image.PreserveAspectFit
                                    asynchronous: false; mipmap: true; smooth: true; cache: true
                                }
                            }

                            Text {
                                visible: !mailReaderFlick.hasRenderImg
                                width: mailReaderCol.width
                                text: root.linkify(mailReaderFlick.mailBody)
                                textFormat: Text.StyledText
                                color: Qt.rgba(1, 1, 1, 0.88)
                                font.family: "SF Pro Text"; font.pixelSize: 11
                                lineHeight: 1.42
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                onLinkActivated: link => Qt.openUrlExternally(link)
                            }
                        }
                    }

                    ListView {
                        id: msgListView
                        visible: !chatThreadCol.isGmail
                        anchors.fill: parent
                        anchors.margins: 7
                        spacing: 5; clip: true
                        cacheBuffer: 0
                        model: root.threadSearchOpen ? root.filteredMessages : root.chatMessages
                        onCountChanged: Qt.callLater(msgListView.positionViewAtEnd)
                        onVisibleChanged: if (visible) Qt.callLater(msgListView.positionViewAtEnd)

                        delegate: Item {
                            required property var modelData
                            required property int index
                            readonly property bool isWa: Boolean(root.activeChat && root.activeChat.platform === "whatsapp")
                            readonly property bool isSelf: isWa && Boolean(root.activeChat && root.isSelfJid(root.activeChat.id))
                            readonly property bool isGroup: isWa && Boolean(root.activeChat && String(root.activeChat.id || "").indexOf("@g.us") >= 0)
                            readonly property bool hasImg: Boolean(modelData.image) && String(modelData.image).toLowerCase().indexOf(".webp") < 0
                            readonly property bool isSticker: hasImg && String(modelData.text) === "Sticker"
                            readonly property bool hasAud: Boolean(modelData.audio)
                            readonly property bool hasVid: Boolean(modelData.video)
                            readonly property bool hasDoc: Boolean(modelData.file)
                            readonly property bool hasTxt: String(modelData.text || "").length > 0 && !(hasAud && (String(modelData.text) === "Audio" || String(modelData.text).indexOf("Audio:") === 0)) && !(hasImg && (String(modelData.text) === "Image" || String(modelData.text) === "Sticker")) && !(hasVid && String(modelData.text) === "Video") && !(hasDoc && String(modelData.text).indexOf("File:") === 0)
                            readonly property string dayLbl: root.fmtDayLabel(modelData.ts)
                            readonly property var msgSrc: root.threadSearchOpen ? root.filteredMessages : root.chatMessages
                            readonly property bool showDay: dayLbl.length > 0 && (index === 0 || root.fmtDayLabel(msgSrc[index - 1] ? msgSrc[index - 1].ts : 0) !== dayLbl)
                            readonly property color bubCol: isSticker ? "transparent" : (isWa ? (modelData.fromMe ? "#1D7A46" : Qt.rgba(1, 1, 1, 0.10)) : (modelData.fromMe ? "#0A84FF" : Qt.rgba(1, 1, 1, 0.10)))
                            readonly property bool tickRead: isSelf || modelData.ack === undefined || Boolean(modelData.read) || Number(modelData.ack || 0) >= 4
                            readonly property bool tickDouble: isSelf || modelData.ack === undefined || Number(modelData.ack || 0) >= 3 || Boolean(modelData.read)
                            width: msgListView.width
                            height: bubbleRect.height + 2 + (showDay ? 22 : 0)

                            Rectangle {
                                visible: showDay
                                anchors.top: parent.top
                                anchors.topMargin: 2
                                anchors.horizontalCenter: parent.horizontalCenter
                                height: 17
                                width: dayTxt.implicitWidth + 14
                                radius: 8.5
                                color: Qt.rgba(1, 1, 1, 0.08)
                                Text {
                                    id: dayTxt
                                    anchors.centerIn: parent
                                    text: dayLbl
                                    color: Qt.rgba(1, 1, 1, 0.56); font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.Medium
                                }
                            }

                            Rectangle {
                                id: bubbleRect
                                anchors.top: parent.top
                                anchors.topMargin: showDay ? 22 : 0
                                anchors.right: modelData.fromMe ? parent.right : undefined
                                anchors.left: modelData.fromMe ? undefined : parent.left
                                width: isSticker
                                    ? 104
                                    : (hasImg
                                        ? Math.max(150, Math.min(parent.width * 0.78, 236))
                                        : (hasAud
                                            ? Math.min(parent.width * 0.80, 240)
                                            : ((hasVid || hasDoc)
                                                ? Math.max(150, Math.min(parent.width * 0.78, 232))
                                                : root.calcBubbleWidth(modelData.text, parent.width * 0.80))))
                                height: isSticker ? 104 : (bubbleCol.implicitHeight + 11)
                                radius: 14
                                color: bubCol
                                border.width: 0

                                Column {
                                    id: bubbleCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.topMargin: isSticker ? 0 : 5
                                    anchors.leftMargin: isSticker ? 0 : 8
                                    anchors.rightMargin: isSticker ? 0 : 8
                                    spacing: 3

                                    Text {
                                        visible: !modelData.fromMe && isGroup && Boolean(modelData.sender)
                                        width: parent.width
                                        text: String(modelData.sender || "")
                                        color: "#53bdeb"; font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.Bold
                                        elide: Text.ElideRight
                                    }

                                    ClippingRectangle {
                                        visible: hasImg
                                        width: isSticker ? 96 : parent.width
                                        height: visible ? (isSticker ? 96 : 112) : 0
                                        radius: 8
                                        color: isSticker ? "transparent" : Qt.rgba(0, 0, 0, 0.30)
                                        Image {
                                            anchors.fill: parent
                                            source: hasImg ? (modelData.image || "") : ""
                                            fillMode: isSticker ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                                            asynchronous: false
                                            mipmap: true
                                            smooth: true
                                            cache: true
                                            sourceSize: Qt.size(480, 480)
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: if (modelData.image) Qt.openUrlExternally(modelData.image)
                                        }
                                    }

                                    // Voice Note Bubble (1:1 match with Brave web.whatsapp.com)
                                    Item {
                                        id: audRow
                                        visible: hasAud
                                        width: parent.width
                                        height: visible ? 38 : 0
                                        readonly property string audKey: (modelData.id ? String(modelData.id) : (String(modelData.ts || 0) + "_" + index)) + "|" + String(modelData.audio || "")
                                        readonly property bool isPlaying: root.playingAudioKey === audKey && root.playingAudioKey.length > 0
                                        readonly property int audDurSec: {
                                            var t = String(modelData.text || "");
                                            return t.indexOf("Audio:") === 0 ? (parseInt(t.substring(6), 10) || 0) : 0;
                                        }
                                        readonly property real audProg: isPlaying ? Math.max(0, Math.min(1, root.audioElapsed / Math.max(1, root.audioDuration))) : 0

                                        Item {
                                            id: audAvBox
                                            anchors.left: parent.left
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 30; height: 30
                                            ClippingRectangle {
                                                anchors.fill: parent; radius: 15
                                                color: modelData.fromMe ? "#c23b75" : root.avatarBg(root.activeChat ? root.activeChat.name : "?")
                                                Image {
                                                    id: audAv
                                                    anchors.fill: parent
                                                    visible: !modelData.fromMe && Boolean(root.activeChat && root.activeChat.avatar)
                                                    source: (!modelData.fromMe && root.activeChat) ? (root.activeChat.avatar || "") : ""
                                                    fillMode: Image.PreserveAspectCrop
                                                    asynchronous: false; mipmap: true; smooth: true; cache: true
                                                    sourceSize: Qt.size(128, 128)
                                                }
                                                Text {
                                                    anchors.centerIn: parent
                                                    visible: audAv.status !== Image.Ready || Boolean(modelData.fromMe)
                                                    text: modelData.fromMe ? "person" : root.avatarInitials(root.activeChat ? root.activeChat.name : "?")
                                                    font.family: modelData.fromMe ? "Material Symbols Rounded" : "SF Pro Text"
                                                    color: "#ffffff"; font.pixelSize: modelData.fromMe ? 17 : 10; font.weight: Font.Bold
                                                }
                                            }
                                            Rectangle {
                                                anchors.right: parent.right; anchors.bottom: parent.bottom
                                                width: 13; height: 13; radius: 6.5
                                                color: bubCol
                                                Text {
                                                    anchors.centerIn: parent
                                                    text: "mic"
                                                    font.family: "Material Symbols Rounded"; font.pixelSize: 10
                                                    color: (Boolean(modelData.read) || audRow.isPlaying) ? "#53bdeb" : "#21c063"
                                                }
                                            }
                                        }

                                        Item {
                                            id: audPlayBox
                                            anchors.left: audAvBox.right
                                            anchors.leftMargin: 4
                                            y: 2
                                            width: 22; height: 24
                                            Text {
                                                anchors.centerIn: parent
                                                text: audRow.isPlaying ? "pause" : "play_arrow"
                                                font.family: "Material Symbols Rounded"; font.pixelSize: 21; color: "#e9edef"
                                            }
                                            MouseArea {
                                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                                onClicked: root.toggleAudio(modelData.audio, audRow.audDurSec, audRow.audKey)
                                            }
                                        }

                                        Item {
                                            anchors.left: audPlayBox.right
                                            anchors.leftMargin: 4
                                            anchors.right: parent.right
                                            anchors.top: parent.top
                                            anchors.bottom: parent.bottom

                                            Rectangle {
                                                y: 13
                                                width: parent.width
                                                height: 2
                                                radius: 1
                                                color: Qt.rgba(1, 1, 1, 0.25)
                                            }
                                            Rectangle {
                                                y: 13
                                                width: Math.max(0, (parent.width - 10) * audRow.audProg)
                                                height: 2
                                                radius: 1
                                                color: "#53bdeb"
                                            }
                                            Rectangle {
                                                y: 9
                                                width: 10; height: 10; radius: 5
                                                x: Math.max(0, (parent.width - 10) * audRow.audProg)
                                                color: "#53bdeb"
                                            }

                                            Text {
                                                anchors.left: parent.left
                                                anchors.bottom: parent.bottom
                                                text: audRow.isPlaying
                                                    ? root.fmtPreview("Audio:" + Math.floor(root.audioElapsed))
                                                    : root.fmtPreview(String(modelData.text || "Audio"))
                                                color: Qt.rgba(0.91, 0.93, 0.94, 0.72); font.family: "SF Pro Text"; font.pixelSize: 8
                                            }

                                            Row {
                                                visible: Boolean(modelData.ts)
                                                anchors.right: parent.right
                                                anchors.bottom: parent.bottom
                                                spacing: 2
                                                Text {
                                                    text: root.fmtClock(modelData.ts)
                                                    color: Qt.rgba(0.91, 0.93, 0.94, 0.72)
                                                    font.family: "SF Pro Text"; font.pixelSize: 8
                                                }
                                                Text {
                                                    visible: Boolean(modelData.fromMe)
                                                    text: tickDouble ? "done_all" : "done"
                                                    font.family: "Material Symbols Rounded"; font.pixelSize: 10
                                                    color: isWa ? (tickRead ? "#53bdeb" : Qt.rgba(0.91, 0.93, 0.94, 0.72)) : "#26A5E4"
                                                }
                                            }
                                        }
                                    }

                                    Row {
                                        visible: hasVid
                                        width: parent.width
                                        spacing: 6
                                        Rectangle {
                                            width: 24; height: 24; radius: 12
                                            color: isWa ? "#21c063" : "#26A5E4"
                                            Text {
                                                anchors.centerIn: parent
                                                text: "play_arrow"
                                                font.family: "Material Symbols Rounded"; font.pixelSize: 14; color: "#0b141a"
                                            }
                                            MouseArea {
                                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    var u = String(modelData.video || "");
                                                    var p = u.indexOf("file://") === 0 ? u.substring(7) : u;
                                                    if (p) Quickshell.execDetached(["mpv", "--really-quiet", p]);
                                                }
                                            }
                                        }
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width - 30
                                            text: "Video"
                                            color: "#e9edef"; font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                                        }
                                    }

                                    Row {
                                        visible: hasDoc
                                        width: parent.width
                                        spacing: 6
                                        Rectangle {
                                            width: 24; height: 24; radius: 12
                                            color: isWa ? "#21c063" : "#26A5E4"
                                            Text {
                                                anchors.centerIn: parent
                                                text: "description"
                                                font.family: "Material Symbols Rounded"; font.pixelSize: 14; color: "#0b141a"
                                            }
                                            MouseArea {
                                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                                onClicked: if (modelData.file) Qt.openUrlExternally(modelData.file)
                                            }
                                        }
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width - 30
                                            text: String(modelData.text || "Document").replace(/^File:\s*/, "")
                                            color: "#e9edef"; font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }
                                    }

                                    readonly property bool isCallMsg: hasTxt && (/^(Voice|Video|Missed voice|Missed video)\s+call/i.test(String(modelData.text || "")))
                                    readonly property bool isMissedCall: isCallMsg && /^Missed/i.test(String(modelData.text || ""))
                                    readonly property bool isVideoCall: isCallMsg && /video/i.test(String(modelData.text || ""))

                                    Row {
                                        visible: bubbleCol.isCallMsg
                                        spacing: 7
                                        width: parent.width

                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 22; height: 22; radius: 11
                                            color: bubbleCol.isMissedCall ? Qt.rgba(1.0, 0.27, 0.23, 0.20) : Qt.rgba(0.19, 0.82, 0.35, 0.20)
                                            Text {
                                                anchors.centerIn: parent
                                                text: bubbleCol.isMissedCall ? "phone_missed" : (bubbleCol.isVideoCall ? "videocam" : "call")
                                                font.family: "Material Symbols Rounded"; font.pixelSize: 13
                                                font.variableAxes: ({ "FILL": 1, "wght": 500 })
                                                color: bubbleCol.isMissedCall ? "#FF453A" : "#30D158"
                                            }
                                        }

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: String(modelData.text || "")
                                            color: bubbleCol.isMissedCall ? "#FF6961" : "#F5F5F7"
                                            font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Medium
                                            font.features: ({ "tnum": 1 })
                                        }
                                    }

                                    Text {
                                        id: bubbleTxt
                                        visible: hasTxt && !bubbleCol.isCallMsg
                                        width: parent.width
                                        text: root.linkify(modelData.text || "")
                                        textFormat: Text.StyledText
                                        color: "#F5F5F7"; font.family: "SF Pro Text"; font.pixelSize: 11
                                        wrapMode: Text.WrapAnywhere
                                        onLinkActivated: link => Qt.openUrlExternally(link)
                                    }

                                    Row {
                                        visible: Boolean(modelData.ts) && !hasAud && !isSticker
                                        anchors.right: parent.right
                                        spacing: 2
                                        Text {
                                            text: root.fmtClock(modelData.ts)
                                            color: Qt.rgba(1, 1, 1, 0.52)
                                            font.family: "SF Pro Text"; font.pixelSize: 9
                                            font.features: ({ "tnum": 1 })
                                        }
                                        Text {
                                            visible: Boolean(modelData.fromMe)
                                            text: tickDouble ? "done_all" : "done"
                                            font.family: "Material Symbols Rounded"; font.pixelSize: 10
                                            color: isWa ? (tickRead ? "#5AC8FA" : Qt.rgba(1, 1, 1, 0.52)) : "#5AC8FA"
                                        }
                                    }
                                }

                                // Compact timestamp pill for Stickers
                                Rectangle {
                                    visible: isSticker && Boolean(modelData.ts)
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    height: 15
                                    width: stkMetaRow.implicitWidth + 8
                                    radius: 7.5
                                    color: "#1d1f1f"
                                    Row {
                                        id: stkMetaRow
                                        anchors.centerIn: parent; spacing: 2
                                        Text { text: root.fmtClock(modelData.ts); color: "#aebac1"; font.family: "SF Pro Text"; font.pixelSize: 8 }
                                        Text {
                                            visible: Boolean(modelData.fromMe)
                                            text: tickDouble ? "done_all" : "done"
                                            font.family: "Material Symbols Rounded"; font.pixelSize: 9
                                            color: tickRead ? "#53bdeb" : "#aebac1"
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            ListView {
                anchors.fill: parent
                visible: root.viewMode === "notifs"
                spacing: 5; clip: true
                model: root.filteredItems

                delegate: Rectangle {
                    required property var modelData
                    readonly property string plat: root.detectPlatform(modelData)
                    readonly property color pCol: root.platformColor(plat)
                    readonly property bool isSel: root.selectedItem && root.selectedItem.id === modelData.id
                    width: ListView.view ? ListView.view.width : parent.width
                    height: 44
                    radius: 11
                    clip: true
                    color: isSel ? Qt.rgba(pCol.r, pCol.g, pCol.b, 0.22) : (rowH.hovered ? Qt.rgba(0.66, 0.46, 1.0, 0.16) : Qt.rgba(0.11, 0.09, 0.16, 0.78))
                    border.width: 1
                    border.color: isSel ? pCol : Qt.rgba(0.74, 0.58, 1.0, 0.14)
                    HoverHandler { id: rowH }

                    RowLayout {
                        anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8; spacing: 8

                        Rectangle {
                            width: 8; height: 8; radius: 4
                            color: pCol
                        }

                        ColumnLayout {
                            Layout.fillWidth: true; spacing: 1
                            RowLayout {
                                Layout.fillWidth: true; spacing: 5
                                Text {
                                    Layout.fillWidth: true
                                    text: String(modelData.sender || modelData.title || "Message").replace(/^\(\d+\)\s*/, "")
                                    color: "#ffffff"; font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Bold
                                    elide: Text.ElideRight
                                }
                                Text {
                                    text: plat + " · " + (modelData.relTime || "now")
                                    color: Qt.rgba(1, 1, 1, 0.52); font.family: "SF Pro Text"; font.pixelSize: 9
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: modelData.body || ""
                                visible: text.length > 0
                                color: Qt.rgba(1, 1, 1, 0.78); font.family: "SF Pro Text"; font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }

                        Rectangle {
                            height: 22; width: 46; radius: 11
                            color: isSel ? pCol : "#a875ff"
                            Text { anchors.centerIn: parent; text: isSel ? "Replying" : "Reply"; color: "#ffffff"; font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.Bold }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.selectedItem = modelData;
                                    replyInput.forceActiveFocus();
                                }
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent; z: -1
                        onClicked: {
                            root.selectedItem = modelData;
                            replyInput.forceActiveFocus();
                        }
                    }
                }
            }
        }

        // Inline Recent Photos Strip (+ button)
        Rectangle {
            Layout.fillWidth: true
            height: 52
            radius: 12
            visible: root.photoPickerOpen && root.activeChat !== null
            color: "#242626"
            clip: true

            Text {
                anchors.centerIn: parent
                visible: root.recentPhotos.length === 0
                text: photoPickProc.running ? "Loading photos..." : "No recent photos in Pictures/Downloads"
                color: "#8696a0"; font.family: "SF Pro Text"; font.pixelSize: 10
            }

            ListView {
                anchors.fill: parent; anchors.margins: 4
                orientation: ListView.Horizontal
                spacing: 4; clip: true; cacheBuffer: 0
                visible: root.recentPhotos.length > 0
                model: root.recentPhotos
                delegate: ClippingRectangle {
                    required property string modelData
                    width: 44; height: 44; radius: 8
                    color: "#161717"
                    Image {
                        anchors.fill: parent
                        source: "file://" + modelData
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: false; mipmap: true; smooth: true; cache: true
                        sourceSize: Qt.size(160, 160)
                    }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: root.sendPhotoPath(modelData)
                    }
                }
            }
        }

        // iOS 26 Crystal Water Reply Bar
        WaterGlass {
            Layout.fillWidth: true
            height: 36
            radius: 18
            visible: root.selectedItem !== null || root.activeChat !== null
            active: replyInput.activeFocus || root.recordingVoice
            baseAlpha: 0.045
            activeAlpha: 0.085
            border.color: root.recordingVoice ? Qt.rgba(1.0, 0.27, 0.23, 0.72)
                        : replyInput.activeFocus ? ((root.activeChat && root.activeChat.platform === "whatsapp") ? Qt.rgba(0.19, 0.82, 0.35, 0.65) : Qt.rgba(1, 1, 1, 0.34))
                        : Qt.rgba(1, 1, 1, 0.16)

            RowLayout {
                anchors.fill: parent; anchors.leftMargin: 6; anchors.rightMargin: 6; spacing: 4

                // Voice Recording Bar (when recordingVoice)
                Rectangle {
                    visible: root.recordingVoice
                    Layout.alignment: Qt.AlignVCenter
                    width: 24; height: 24; radius: 12
                    color: delRecH.hovered ? Qt.rgba(1, 1, 1, 0.08) : "transparent"
                    HoverHandler { id: delRecH }
                    Text { anchors.centerIn: parent; text: "delete"; font.family: "Material Symbols Rounded"; font.pixelSize: 16; color: "#ff6961" }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.cancelVoiceRecord() }
                }

                Row {
                    visible: root.recordingVoice
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 6
                    Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 7; height: 7; radius: 3.5; color: "#ff453a" }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.fmtPreview("Audio:" + root.recordElapsedSec)
                        color: Qt.rgba(1, 1, 1, 0.94); font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.DemiBold
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Recording..."
                        color: Qt.rgba(1, 1, 1, 0.50); font.family: "SF Pro Text"; font.pixelSize: 11
                    }
                }

                Rectangle {
                    visible: root.recordingVoice
                    Layout.alignment: Qt.AlignVCenter
                    width: 26; height: 26; radius: 13
                    color: "#30d158"
                    Text { anchors.centerIn: parent; text: "send"; font.family: "Material Symbols Rounded"; font.pixelSize: 15; color: "#0b1a10" }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleVoiceRecord() }
                }

                // Normal Composer Bar
                Rectangle {
                    visible: !root.recordingVoice && root.activeChat !== null && root.activeChat.platform !== "gmail"
                    Layout.alignment: Qt.AlignVCenter
                    width: 24; height: 24; radius: 12
                    color: root.photoPickerOpen ? Qt.rgba(0.19, 0.82, 0.35, 0.20) : (imgBtnH.hovered ? Qt.rgba(1, 1, 1, 0.09) : "transparent")
                    HoverHandler { id: imgBtnH }
                    Text { anchors.centerIn: parent; text: root.photoPickerOpen ? "close" : "add"; font.family: "Material Symbols Rounded"; font.pixelSize: 17; color: root.photoPickerOpen ? "#30d158" : Qt.rgba(1, 1, 1, 0.72) }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.pickPhoto() }
                }

                TextInput {
                    id: replyInput
                    visible: !root.recordingVoice
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    height: 24
                    verticalAlignment: TextInput.AlignVCenter
                    color: "#F5F5F7"
                    font.family: "SF Pro Text"; font.pixelSize: 12
                    clip: true
                    selectByMouse: true
                    Keys.onReturnPressed: root.sendReply()
                    Keys.onEscapePressed: { root.selectedItem = null; root.activeChat = null; root.photoPickerOpen = false; }
                    Keys.onLeftPressed: event => {
                        if (replyInput.text.length === 0 || (event.modifiers & Qt.AltModifier)) {
                            root.prevPageRequested();
                            event.accepted = true;
                        } else {
                            event.accepted = false;
                        }
                    }
                    Keys.onRightPressed: event => {
                        if (replyInput.text.length === 0 || (event.modifiers & Qt.AltModifier)) {
                            root.nextPageRequested();
                            event.accepted = true;
                        } else {
                            event.accepted = false;
                        }
                    }

                    Text {
                        anchors.fill: parent
                        verticalAlignment: Text.AlignVCenter
                        text: root.activeChat ? "Message" : (root.selectedItem ? ("Reply to " + String(root.selectedItem.sender || root.selectedItem.title || "").replace(/^\(\d+\)\s*/, "") + "...") : "")
                        color: Qt.rgba(1, 1, 1, 0.40)
                        font: replyInput.font
                        visible: replyInput.text.length === 0
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    visible: !root.recordingVoice && root.activeChat !== null && root.activeChat.platform !== "gmail" && replyInput.text.trim().length === 0
                    Layout.alignment: Qt.AlignVCenter
                    width: 26; height: 26; radius: 13
                    color: micBtnH.hovered ? Qt.rgba(1, 1, 1, 0.10) : "transparent"
                    HoverHandler { id: micBtnH }
                    Text { anchors.centerIn: parent; text: "mic"; font.family: "Material Symbols Rounded"; font.pixelSize: 16; font.variableAxes: ({ "FILL": 1, "wght": 500 }); color: Qt.rgba(1, 1, 1, 0.72) }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleVoiceRecord() }
                }

                Rectangle {
                    visible: !root.recordingVoice && (replyInput.text.trim().length > 0 || root.activeChat === null || (root.activeChat && root.activeChat.platform === "gmail"))
                    Layout.alignment: Qt.AlignVCenter
                    width: 26; height: 26; radius: 13
                    color: replyInput.text.trim().length > 0 ? ((root.activeChat && root.activeChat.platform === "whatsapp") ? "#30D158" : "#0A84FF") : (sendBtnH.hovered ? Qt.rgba(1, 1, 1, 0.10) : "transparent")
                    Behavior on color { ColorAnimation { duration: 120 } }
                    HoverHandler { id: sendBtnH }
                    Text { anchors.centerIn: parent; text: "arrow_upward"; font.family: "Material Symbols Rounded"; font.pixelSize: 15; font.variableAxes: ({ "FILL": 1, "wght": 600 }); color: replyInput.text.trim().length > 0 ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.58) }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.sendReply() }
                }
            }
        }
    }
}
