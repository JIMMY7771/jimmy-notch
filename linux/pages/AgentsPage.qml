import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io

// Dedicated Retina Droppy Agents Usage — Antigravity & OpenCode (Real Live Data, 8x MSAA + 2x SSAA)
Item {
    id: root

    property var claudeList: []
    property string expandedUsageId: "" // "" | "agy" | "opencode"
    property string detailTab: "sessions" // "sessions" | "usage"
    property var sessionsList: []
    property bool sessionsLoading: false
    property var ocData: ({})
    property var agyData: ({})
    property var recapData: ({})
    property var healthData: ({})
    property var centerData: ({})
    property double lastEventId: -1
    property double lastUpdatedMs: Date.now()
    property int nowTick: 0
    property bool overheatWarned: false
    property bool diskWarned: false
    property bool agyLowWarned: false
    property bool ocLowWarned: false

    // Live AGY & OpenCode state (feeds closed Notch live pill)
    property bool agyLiveActive: false
    property bool agyRecentlyDone: false
    property bool ocLiveActive: false
    property bool ocRecentlyDone: false
    property double ocWorkStartedMs: 0
    property string lastActiveAgent: "agy"
    property double agyLiveTouchMs: 0
    property double agyWorkStartedMs: 0
    property int agyLiveCtxUsed: -1
    property int agyLiveCtxLim: -1
    property int agyLiveCtxPct: -1

    readonly property bool hasClaudeWorking: {
        for (var i = 0; i < claudeList.length; i++) {
            var st = claudeList[i].status;
            if (st === "thinking" || st === "working" || st === "waiting") return true;
        }
        return false;
    }

    readonly property bool hasAgyWorking: agyLiveActive || Boolean(agyData && agyData.is_active)
    readonly property bool hasOcWorking: ocLiveActive || Boolean(ocData && ocData.is_active)
    readonly property bool showDoneBadge: (agyRecentlyDone || ocRecentlyDone) && !hasAgyWorking && !hasOcWorking

    readonly property int agyCtxUsed: agyLiveCtxUsed >= 0 ? agyLiveCtxUsed : Number(agyData.context_used || 0)
    readonly property int agyCtxLim: agyLiveCtxLim >= 0 ? agyLiveCtxLim : Number(agyData.context_limit || 0)
    readonly property int agyCtxPct: agyLiveCtxPct >= 0 ? agyLiveCtxPct : Number(agyData.context_pct || 0)

    readonly property string assetsDir: String(Qt.resolvedUrl("../assets/"))
    readonly property string helperPath: String(Qt.resolvedUrl("../helper.py")).replace(/^file:\/\//, "")

    signal agentAlert(string title, string sub, string icon, color accent)
    signal openCenterRequested()
    signal closeRequested()

    function refresh() {
        if (agentsProc.running) return;
        agentsProc.command = ["python3", helperPath, "agents"];
        agentsProc.running = true;
    }

    function loadSessions(agentId) {
        if (!agentId) {
            root.sessionsList = [];
            root.sessionsLoading = false;
            return;
        }
        root.sessionsLoading = true;
        sessionsProc.running = false;
        sessionsProc.buf = "";
        sessionsProc.reqAgent = String(agentId);
        sessionsProc.command = ["python3", helperPath, "agent-sessions", String(agentId)];
        sessionsProc.running = true;
    }

    function resumeSession(agentId, sessionId, dir) {
        Quickshell.execDetached(["python3", helperPath, "resume-session", String(agentId), String(sessionId || "__new__"), String(dir || "")]);
        root.closeRequested();
    }

    function relAgo(tsMs) {
        var ts = Number(tsMs || 0);
        if (ts <= 0) return "";
        var d = Math.max(0, Math.floor((Date.now() - ts) / 1000));
        if (d < 60) return "now";
        if (d < 3600) return Math.floor(d / 60) + "m";
        if (d < 86400) return Math.floor(d / 3600) + "h";
        return Math.floor(d / 86400) + "d";
    }

    onExpandedUsageIdChanged: {
        if (expandedUsageId !== "") {
            root.detailTab = "sessions";
            root.sessionsList = [];
            root.loadSessions(expandedUsageId);
        } else {
            root.sessionsList = [];
            root.sessionsLoading = false;
        }
    }

    function focusAgent(target) {
        focusProc.running = false;
        focusProc.command = ["python3", helperPath, "focus-agent", String(target)];
        focusProc.running = true;
    }

    function fmtNum(n) {
        n = Number(n) || 0;
        if (n >= 1e9) return (n / 1e9).toFixed(1).replace(/\.0$/, "") + "B";
        if (n >= 1e6) return (n / 1e6).toFixed(1).replace(/\.0$/, "") + "M";
        if (n >= 1e3) return (n / 1e3).toFixed(n >= 1e4 ? 0 : 1).replace(/\.0$/, "") + "k";
        return String(Math.round(n));
    }

    function findPool(key) {
        var pools = (agyData && Array.isArray(agyData.pools)) ? agyData.pools : [];
        for (var i = 0; i < pools.length; i++) {
            if (pools[i] && pools[i].key === key) return pools[i];
        }
        return null;
    }

    function fmtReset(raw, withIn) {
        var s = String(raw || "").trim();
        if (!s || s === "0m" || s === "--" || s.toLowerCase() === "ready") return "Ready";
        if (/^resets\s/i.test(s)) return s;
        return (withIn ? "Resets in " : "Resets ") + s.replace(/(\d+[dhms])(?=\d)/g, "$1 ");
    }

    function paceFrac(sec, windowSec) {
        sec = Number(sec || 0);
        if (sec <= 0 || windowSec <= 0) return -1;
        return Math.max(0.03, Math.min(0.97, sec / windowSec));
    }

    readonly property string updatedLabel: {
        var _t = nowTick;
        var diff = Math.max(0, Math.floor((Date.now() - lastUpdatedMs) / 1000));
        if (diff < 10) return "Updated just now";
        if (diff < 60) return "Updated " + diff + "s ago";
        return "Updated " + Math.floor(diff / 60) + "m ago";
    }

    readonly property var usageCards: {
        var pG5 = findPool("gemini-5h");
        var pGw = findPool("gemini-weekly");
        var p3w = findPool("3p-weekly");
        var agyInstalled = Boolean(agyData && agyData.installed);
        var agyHasQuota = Boolean(agyData && agyData.has_quota) || Boolean(pG5) || (agyData.model_remaining_pct !== undefined);

        var agyOuter = pG5 ? Number(pG5.remPct)
            : (agyData.model_remaining_pct !== undefined ? Number(agyData.model_remaining_pct)
            : (agyData.live_g5h_pct !== undefined ? Number(agyData.live_g5h_pct) : 0));
        var agyInner = pGw ? Number(pGw.remPct) : (agyHasQuota ? Math.max(0, 100 - agyCtxPct) : 0);
        var agyTierRaw = String(agyData.plan_tier || "").trim();
        var agyBadge = agyTierRaw ? agyTierRaw.replace(/^Google\s+AI\s+/i, "") : (agyInstalled ? "CLI" : "Off");
        var agyModelName = String(agyData.active_model || (agyData.model && agyData.model.display_name) || (agyInstalled ? "Antigravity CLI" : "Not installed"));
        var agySessCnt = Number(agyData.session_count || 0);
        var agySub = [
            String(agyData.email || ""),
            agyData.version ? ("v" + agyData.version) : "",
            (!agyData.email && agySessCnt > 0) ? (agySessCnt + " sessions") : ""
        ].filter(Boolean).join(" · ");

        var agyMetrics = [];
        if (agyHasQuota) {
            agyMetrics.push({
                label: "5-hour",
                pct: agyOuter,
                rightText: agyOuter + "% left",
                subText: fmtReset(pG5 ? pG5.reset : agyData.model_reset, true),
                col: agyOuter <= 15 ? "#FF6961" : "#5B9BFF",
                pace: pG5 ? paceFrac(pG5.reset_sec, 18000) : -1
            });
            if (pGw) {
                agyMetrics.push({
                    label: "Weekly",
                    pct: agyInner,
                    rightText: agyInner + "% left",
                    subText: fmtReset(pGw.reset, true),
                    col: agyInner <= 15 ? "#FF6961" : "#4B82EA",
                    pace: paceFrac(pGw.reset_sec, 604800)
                });
            }
            if (p3w) {
                var p3Pct = Number(p3w.remPct || 0);
                agyMetrics.push({
                    label: "3P Weekly",
                    pct: p3Pct,
                    rightText: p3Pct + "% left",
                    subText: fmtReset(p3w.reset, true),
                    col: p3Pct <= 15 ? "#FF6961" : "#F2995E",
                    pace: paceFrac(p3w.reset_sec, 604800)
                });
            }
            agyMetrics.push({
                label: "Context",
                pct: agyCtxLim > 0 ? Math.max(0, 100 - agyCtxPct) : 0,
                rightText: agyCtxLim > 0 ? (Math.max(0, 100 - agyCtxPct) + "% free") : "--",
                subText: (agyCtxLim > 0 ? (fmtNum(agyCtxUsed) + " / " + fmtNum(agyCtxLim)) : "No active session")
                    + (Number(agyData.output_tokens || 0) > 0 ? (" · Out " + fmtNum(agyData.output_tokens)) : ""),
                col: agyCtxPct >= 85 ? "#FF6961" : "#818CF8",
                pace: -1
            });
        } else {
            agyMetrics.push({
                label: "Status",
                pct: 0,
                rightText: agyInstalled ? "Idle" : "--",
                subText: agyInstalled ? "Run agy to sync live quota" : "Antigravity CLI not detected",
                col: "#5B9BFF",
                pace: -1
            });
            if (agySessCnt > 0) {
                agyMetrics.push({
                    label: "Sessions",
                    pct: Math.min(100, agySessCnt * 5),
                    rightText: String(agySessCnt),
                    subText: String(agyData.conversation_title || agyData.last_prompt || "Local history"),
                    col: "#818CF8",
                    pace: -1
                });
            }
        }

        var ocHasData = Boolean(ocData && (ocData.ok || (Array.isArray(ocData.sessions) && ocData.sessions.length > 0)));
        var ocOuter = ocHasData ? (ocData.left_pct !== undefined ? Number(ocData.left_pct) : 100) : 0;
        var ocCtx = Number(ocData.context_pct || 0);
        var ocInner = ocHasData ? Math.max(0, 100 - ocCtx) : 0;
        var ocModelFull = String(ocData.model || (ocHasData ? "OpenCode" : "Not detected"));
        var ocBadge = ocHasData ? ocModelFull.replace(/-free$/i, "").replace(/-flash$/i, "") : "Off";
        if (ocBadge.length > 16) ocBadge = ocBadge.slice(0, 16);

        var ocToday = ocData.today || ({});
        var ocTodayReqs = Number(ocToday.requests || 0);
        var ocTodayTok = Number(ocToday.total || 0);
        var ocTodayCache = Number(ocToday.cache || 0);
        var ocHourReqs = Number(ocData.hour_reqs || 0);
        var ocHourCeil = Number(ocData.hour_ceiling || 144);
        var ocDays = Array.isArray(ocData.days) ? ocData.days : [];
        var dReqs = 0, dTok = 0;
        for (var i = 0; i < ocDays.length; i++) {
            dReqs += Number(ocDays[i].requests || 0);
            dTok += Number(ocDays[i].total || 0);
        }

        var ocMetrics = [
            {
                label: "Hourly",
                pct: ocOuter,
                rightText: ocOuter + "% left",
                subText: ocHourReqs + " / " + ocHourCeil + " req/h · " + String(ocData.reset_str || "Ready"),
                col: ocOuter <= 15 ? "#FF6961" : "#A1A1AA",
                pace: -1
            },
            {
                label: "Context",
                pct: ocInner,
                rightText: ocInner + "% free",
                subText: (Number(ocData.contextLimit || 0) > 0
                    ? (fmtNum(ocData.contextUsed) + " / " + fmtNum(ocData.contextLimit) + " · " + ocCtx + "% used")
                    : (ocCtx + "% used")),
                col: ocCtx >= 85 ? "#FF6961" : "#71717A",
                pace: -1
            },
            {
                label: "Today",
                pct: Math.min(100, Math.round(100 * ocTodayReqs / Math.max(1, ocHourCeil))),
                rightText: ocTodayReqs + (ocTodayReqs === 1 ? " req" : " reqs"),
                subText: fmtNum(ocTodayTok) + " tok · Cache " + fmtNum(ocTodayCache),
                col: "#D4D4D8",
                pace: -1
            }
        ];

        return [
            {
                id: "agy",
                title: "Antigravity",
                badge: agyBadge,
                icon: assetsDir + "antigravity.png",
                outerPct: agyOuter,
                outerCol: "#5B9BFF",
                trackCol: Qt.rgba(0.36, 0.61, 1.0, 0.16),
                metrics: agyMetrics,
                footerTitle: agyModelName,
                footerSub: agySub || (String(agyData.steps || 0) + " steps")
            },
            {
                id: "opencode",
                title: "OpenCode",
                badge: ocBadge,
                icon: assetsDir + "opencode.png",
                outerPct: ocOuter,
                outerCol: "#9CA3AF",
                trackCol: Qt.rgba(1.0, 1.0, 1.0, 0.12),
                metrics: ocMetrics,
                footerTitle: ocModelFull,
                footerSub: dReqs > 0 ? ("7d: " + dReqs + " reqs · " + fmtNum(dTok) + " tok") : "No recent sessions"
            }
        ];
    }

    Timer {
        interval: 5000
        running: root.visible
        repeat: true
        onTriggered: root.nowTick++
    }

    Timer {
        id: doneBadgeTimer
        interval: 4500
        repeat: false
        onTriggered: {
            root.agyRecentlyDone = false;
            root.ocRecentlyDone = false;
        }
    }

    function readAgyLive(rawText) {
        var raw = (rawText !== undefined ? String(rawText || "") : (agyFile.text() || agyJimmyFile.text() || "")).trim();
        if (!raw) return;
        try {
            var d = JSON.parse(raw);
            if (!d || typeof d !== "object") return;
            if (d.context_window) {
                var u = Number(d.context_window.total_input_tokens || 0);
                var l = Number(d.context_window.context_window_size || 0);
                var p = d.context_window.used_percentage;
                root.agyLiveCtxUsed = u;
                root.agyLiveCtxLim = l;
                root.agyLiveCtxPct = (p !== undefined && p !== null)
                    ? Math.min(100, Math.round(Number(p)))
                    : (l > 0 ? Math.min(100, Math.round(100 * u / l)) : 0);
            }
            var st = String(d.agent_state || "idle").toLowerCase();
            var fresh = (root.agyLiveTouchMs > 0 && (Date.now() - root.agyLiveTouchMs) < 55000) || Boolean(root.agyData && root.agyData.is_active);
            var wasWorking = root.agyLiveActive;
            var nowWorking = fresh && st !== "idle";
            if (!wasWorking && nowWorking) {
                root.lastActiveAgent = "agy";
                root.agyWorkStartedMs = Date.now();
                root.agyRecentlyDone = false;
                doneBadgeTimer.stop();
                root.refresh();
            } else if (wasWorking && !nowWorking && root.agyWorkStartedMs > 0 && (Date.now() - root.agyWorkStartedMs) >= 3500) {
                root.lastActiveAgent = "agy";
                root.agyWorkStartedMs = 0;
                root.agyRecentlyDone = true;
                doneBadgeTimer.restart();
                root.agentAlert("AGY · Done", "Ready for next task", "check_circle", "#30D158");
                root.refresh();
            }
            root.agyLiveActive = nowWorking;
        } catch (e) {}
    }

    function readEvent() {
        var raw = (eventFile.text() || "").trim();
        if (!raw) return;
        try {
            var ev = JSON.parse(raw);
            if (!ev || ev.id === undefined || ev.id === lastEventId) return;
            lastEventId = ev.id;
            if (Math.abs(Date.now() / 1000 - Number(ev.id)) > 60) return;
            var icon = ev.kind === "permission" ? "shield" : (ev.kind === "done" ? "check_circle" : "smart_toy");
            var col = ev.kind === "permission" ? "#f4b2e2" : (ev.kind === "done" ? "#30D158" : "#bd95ff");
            agentAlert("Claude · " + (ev.project || "Session"), ev.detail || "Updated", icon, col);
            refresh();
        } catch (e) {}
    }

    Component.onCompleted: refresh()
    onVisibleChanged: if (visible) refresh()

    FileView {
        id: claudeFile
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/jimmy/claude-sessions.json"
        watchChanges: true; printErrors: false
        onFileChanged: root.refresh()
    }

    FileView {
        id: eventFile
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/jimmy/claude-event.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: eventFile.reload()
        onLoaded: root.readEvent()
    }

    FileView {
        id: agyJimmyFile
        path: Quickshell.env("HOME") + "/.local/state/jimmy/agy-statusline.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: {
            root.agyLiveTouchMs = Date.now();
            agyJimmyFile.reload();
        }
        onLoaded: root.readAgyLive(agyJimmyFile.text())
    }

    FileView {
        id: agyFile
        path: Quickshell.env("HOME") + "/.local/state/omarchy/agents/agy-statusline.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: {
            root.agyLiveTouchMs = Date.now();
            agyFile.reload();
        }
        onLoaded: root.readAgyLive(agyFile.text())
    }

    // Lightweight 2.5s OpenCode live busy/idle watcher (works even while notch is closed!)
    Timer {
        interval: 2500
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!ocLiveProc.running) ocLiveProc.running = true
    }

    Process {
        id: ocLiveProc
        property string out: ""
        onStarted: out = ""
        command: [
            "python3", "-c",
            "import os,sqlite3,time\np=os.path.expanduser('~/.local/share/opencode/opencode.db')\nif not os.path.exists(p): print(0); raise SystemExit\ncon=sqlite3.connect(f'file:{p}?mode=ro',uri=True,timeout=0.4)\nnow=int(time.time()*1000)\nrows=con.execute('SELECT time_busy,time_idle,time_updated FROM session_v2 ORDER BY time_updated DESC LIMIT 3').fetchall()\ncon.close()\nprint(1 if any(int(b or 0)>int(i or 0) and (now-max(int(b or 0),int(u or 0)))<120000 for b,i,u in rows) else 0)"
        ]
        stdout: SplitParser { onRead: l => { ocLiveProc.out += l.trim(); } }
        onExited: {
            var nowBusy = (ocLiveProc.out === "1");
            var wasBusy = root.ocLiveActive;
            if (!wasBusy && nowBusy) {
                root.lastActiveAgent = "opencode";
                root.ocWorkStartedMs = Date.now();
                root.ocRecentlyDone = false;
                doneBadgeTimer.stop();
                root.refresh();
            } else if (wasBusy && !nowBusy && root.ocWorkStartedMs > 0 && (Date.now() - root.ocWorkStartedMs) >= 2500) {
                root.lastActiveAgent = "opencode";
                root.ocWorkStartedMs = 0;
                root.ocRecentlyDone = true;
                doneBadgeTimer.restart();
                root.refresh();
            }
            root.ocLiveActive = nowBusy;
        }
    }

    Timer {
        interval: (root.visible || root.hasAgyWorking || root.hasOcWorking) ? 4000 : 15000
        running: root.visible || root.hasAgyWorking || root.hasOcWorking || root.hasClaudeWorking
        repeat: true
        onTriggered: {
            if (root.agyLiveActive && root.agyLiveTouchMs > 0 && (Date.now() - root.agyLiveTouchMs) > 60000) {
                root.agyLiveActive = false;
            }
            root.refresh();
            eventFile.reload();
        }
    }

    Process {
        id: agentsProc
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { agentsProc.buf += l; } }
        onExited: {
            try {
                var d = JSON.parse(agentsProc.buf);
                root.lastUpdatedMs = Date.now();
                root.nowTick++;
                root.claudeList = d.claude || [];
                root.ocData = d.opencode || ({});
                root.agyData = d.agy || ({});
                root.recapData = d.recap || ({});
                root.healthData = d.health || ({});
                root.centerData = d.center || ({});
                if (d.agy) {
                    root.agyLiveActive = Boolean(d.agy.is_active);
                    if (d.agy.is_active && root.agyWorkStartedMs === 0) root.agyWorkStartedMs = Date.now();
                    if (d.agy.model_remaining_pct !== undefined) {
                        var agyLeft = Number(d.agy.model_remaining_pct);
                        if (agyLeft <= 15 && !root.agyLowWarned) {
                            root.agyLowWarned = true;
                            root.agentAlert("AGY Quota · " + agyLeft + "%", "Open Accounts to switch", "bolt", "#ff6961");
                        } else if (agyLeft > 20) {
                            root.agyLowWarned = false;
                        }
                    }
                }
                if (d.opencode && d.opencode.left_pct !== undefined && d.opencode.used_pct !== undefined) {
                    var ocLeft = Number(d.opencode.left_pct);
                    if (ocLeft <= 15 && !root.ocLowWarned) {
                        root.ocLowWarned = true;
                        root.agentAlert("OpenCode · " + ocLeft + "% left", String(d.opencode.reset_str || "Rate limit close"), "bolt", "#ff6961");
                    } else if (ocLeft > 20) {
                        root.ocLowWarned = false;
                    }
                }
                if (d.health) {
                    if (Number(d.health.cpuTemp || 0) >= 88 && !root.overheatWarned) {
                        root.overheatWarned = true;
                        root.agentAlert("High CPU Temp · " + d.health.cpuTemp + "°C", "Type 'fan boost' in Jimmy Ask", "thermostat", "#f4b2e2");
                    } else if (Number(d.health.cpuTemp || 0) < 82) {
                        root.overheatWarned = false;
                    }
                    if (Number(d.health.diskPct || 0) >= 93 && !root.diskWarned) {
                        root.diskWarned = true;
                        root.agentAlert("Disk Almost Full · " + d.health.diskPct + "%", "Type '/clean' in Jimmy Ask", "hard_drive", "#f4b2e2");
                    }
                }
            } catch (e) {}
        }
    }

    Process { id: focusProc }

    Process {
        id: sessionsProc
        property string buf: ""
        property string reqAgent: ""
        stdout: SplitParser { onRead: l => { sessionsProc.buf += l; } }
        onExited: {
            root.sessionsLoading = false;
            if (reqAgent !== root.expandedUsageId) return;
            try {
                var d = JSON.parse(sessionsProc.buf || "{}");
                if (d && d.ok && Array.isArray(d.sessions)) {
                    root.sessionsList = d.sessions;
                }
            } catch (e) {}
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 6
        anchors.rightMargin: 6
        anchors.topMargin: 2
        anchors.bottomMargin: 4
        spacing: 4

        // ===================== TOP BAR: MINIMAL BORDERLESS REFRESH / BACK + TIMESTAMP =====================
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 22
            spacing: 8

            Rectangle {
                id: topLeftBtn
                readonly property bool isBack: root.expandedUsageId !== ""
                Layout.preferredWidth: 24
                Layout.preferredHeight: 24
                radius: 12
                color: Qt.rgba(1, 1, 1, refHov.hovered ? 0.12 : 0.0)
                scale: refMa.pressed ? 0.88 : 1.0
                Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 120 } }
                HoverHandler { id: refHov }

                Image {
                    visible: !topLeftBtn.isBack
                    anchors.centerIn: parent
                    width: 13; height: 13
                    sourceSize: Qt.size(52, 52)
                    source: root.assetsDir + "icon_refresh.png"
                    opacity: refHov.hovered ? 1.0 : 0.56
                    smooth: true; mipmap: true
                    NumberAnimation on rotation {
                        id: refreshSpin
                        from: 0; to: 360; duration: 480; easing.type: Easing.OutCubic
                        running: false
                    }
                }

                Image {
                    visible: topLeftBtn.isBack
                    anchors.centerIn: parent
                    anchors.horizontalCenterOffset: -1
                    width: 13; height: 13
                    sourceSize: Qt.size(52, 52)
                    source: root.assetsDir + "icon_back.png"
                    opacity: refHov.hovered ? 1.0 : 0.78
                    smooth: true; mipmap: true
                }

                MouseArea {
                    id: refMa
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (topLeftBtn.isBack) {
                            root.expandedUsageId = "";
                        } else {
                            refreshSpin.restart();
                            root.refresh();
                        }
                    }
                }
            }

            Item { Layout.fillWidth: true }

            Text {
                visible: root.expandedUsageId === ""
                text: root.updatedLabel
                color: Qt.rgba(1, 1, 1, 0.44)
                font.family: "SF Pro Text"
                font.pixelSize: 10
                font.weight: Font.Medium
                font.hintingPreference: Font.PreferNoHinting
                Layout.alignment: Qt.AlignVCenter
                Layout.rightMargin: 4
            }

            // Borderless Sessions / Usage toggle + New session button when inside an agent
            Row {
                visible: root.expandedUsageId !== ""
                spacing: 4
                Layout.alignment: Qt.AlignVCenter

                Repeater {
                    model: [
                        { id: "sessions", label: "Sessions" },
                        { id: "usage", label: "Usage" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool sel: root.detailTab === modelData.id
                        height: 20
                        width: dtLbl.implicitWidth + 14
                        radius: 10
                        color: sel ? Qt.rgba(1, 1, 1, 0.14) : (dtH.hovered ? Qt.rgba(1, 1, 1, 0.06) : "transparent")
                        Behavior on color { ColorAnimation { duration: 120 } }
                        HoverHandler { id: dtH }
                        Text {
                            id: dtLbl
                            anchors.centerIn: parent
                            text: modelData.label
                            color: sel ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.48)
                            font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: sel ? Font.DemiBold : Font.Medium
                        }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: root.detailTab = modelData.id
                        }
                    }
                }

                Rectangle {
                    height: 20; width: newLbl.implicitWidth + 14; radius: 10
                    color: newH.hovered ? "#0A84FF" : Qt.rgba(0.04, 0.52, 1.0, 0.18)
                    Behavior on color { ColorAnimation { duration: 120 } }
                    HoverHandler { id: newH }
                    Text {
                        id: newLbl
                        anchors.centerIn: parent
                        text: "+ New"
                        color: "#FFFFFF"
                        font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                    }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: root.resumeSession(root.expandedUsageId, "__new__", "")
                    }
                }
            }
        }

        // ===================== BODY: PURE-BLACK BOXLESS RETINA USAGE + SOLO SATIN-OBSIDIAN DETAIL =====================
        Item {
            id: usageRow
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            readonly property real gap: 8
            readonly property bool anyExpanded: root.expandedUsageId !== ""

            Repeater {
                model: root.usageCards
                delegate: Item {
                    id: uCard
                    required property var modelData
                    required property int index

                    readonly property int outerPct: Math.max(0, Math.min(100, Number(modelData.outerPct || 0)))
                    readonly property color outerCol: outerPct <= 15 ? "#FF6961" : modelData.outerCol
                    readonly property color trackCol: modelData.trackCol
                    readonly property bool isExp: root.expandedUsageId === modelData.id
                    readonly property bool isHidden: usageRow.anyExpanded && !isExp

                    height: usageRow.height
                    width: {
                        var w = Math.max(140, usageRow.width);
                        if (!usageRow.anyExpanded) return (w - usageRow.gap) / 2;
                        return isExp ? w : (w - usageRow.gap) / 2;
                    }
                    x: {
                        var w = Math.max(140, usageRow.width);
                        if (isExp) return 0;
                        if (index === 0) return 0;
                        return (w - usageRow.gap) / 2 + usageRow.gap;
                    }
                    z: isExp ? 2 : 1
                    visible: opacity > 0.01
                    opacity: isHidden ? 0.0 : 1.0
                    Behavior on width { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                    Behavior on x { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                    scale: (!isExp && cardMa.pressed) ? 0.96 : (!isExp && cardHov.hovered ? 1.03 : 1.0)
                    Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                    Rectangle {
                        anchors.fill: parent
                        radius: 16
                        clip: true
                        color: "transparent"

                        // ---- STATE 1: OVERVIEW (Boxless transparent icons floating directly inside 4x SSAA + 8x MSAA rings) ----
                        Column {
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: -2
                            width: parent.width - 8
                            spacing: 6
                            visible: !uCard.isExp
                            opacity: visible ? 1.0 : 0.0
                            Behavior on opacity { NumberAnimation { duration: 160 } }

                            Item {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 80; height: 80

                                // Subtle soft OLED luminance behind active ring
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 72; height: 72; radius: 36
                                    color: uCard.outerCol
                                    opacity: cardHov.hovered ? 0.12 : 0.04
                                    Behavior on opacity { NumberAnimation { duration: 180 } }
                                }

                                // 4x Supersampled + 8x MSAA GPU mipmapped ring (zero stair-stepping, zero 100% seam)
                                Shape {
                                    anchors.fill: parent
                                    preferredRendererType: Shape.CurveRenderer
                                    antialiasing: true
                                    smooth: true
                                    layer.enabled: true
                                    layer.samples: 8
                                    layer.smooth: true
                                    layer.mipmap: true
                                    layer.textureSize: Qt.size(320, 320)

                                    ShapePath {
                                        fillColor: "transparent"
                                        strokeColor: uCard.trackCol
                                        strokeWidth: 4.8
                                        capStyle: ShapePath.FlatCap
                                        PathAngleArc { centerX: 40; centerY: 40; radiusX: 34.4; radiusY: 34.4; startAngle: -90; sweepAngle: 360 }
                                    }
                                    ShapePath {
                                        fillColor: "transparent"
                                        strokeColor: uCard.outerPct > 0 ? uCard.outerCol : "transparent"
                                        strokeWidth: 4.8
                                        capStyle: uCard.outerPct >= 100 ? ShapePath.FlatCap : ShapePath.RoundCap
                                        PathAngleArc {
                                            centerX: 40; centerY: 40; radiusX: 34.4; radiusY: 34.4; startAngle: -90
                                            sweepAngle: uCard.outerPct >= 100 ? 360 : (uCard.outerPct * 3.6)
                                            Behavior on sweepAngle { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
                                        }
                                    }
                                }

                                // Pure boxless 512px transparent icon floating directly on pure black
                                Image {
                                    anchors.centerIn: parent
                                    width: 34; height: 34
                                    sourceSize: Qt.size(136, 136)
                                    source: uCard.modelData.icon
                                    smooth: true
                                    mipmap: true
                                    fillMode: Image.PreserveAspectFit
                                }
                            }

                            Column {
                                width: parent.width
                                spacing: 1
                                Text {
                                    width: parent.width; horizontalAlignment: Text.AlignHCenter
                                    text: uCard.modelData.title
                                    color: "#FFFFFF"
                                    font.family: "SF Pro Display"
                                    font.pixelSize: 14
                                    font.weight: Font.Bold
                                    font.letterSpacing: -0.2
                                    font.hintingPreference: Font.PreferNoHinting
                                    elide: Text.ElideRight
                                }
                                Text {
                                    width: parent.width; horizontalAlignment: Text.AlignHCenter
                                    text: uCard.outerPct + "% left"
                                    color: uCard.outerPct <= 15 ? "#FF6961" : Qt.rgba(1, 1, 1, 0.68)
                                    font.family: "SF Pro Text"
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                    font.hintingPreference: Font.PreferNoHinting
                                    font.features: ({ "tnum": 1 })
                                }
                            }
                        }

                        // ---- STATE 2: PURE OLED DETAIL (Left Ring + Right Sessions Picker / Usage Bars) ----
                        Item {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 4
                            anchors.topMargin: 2
                            anchors.bottomMargin: 2
                            visible: uCard.isExp
                            opacity: visible ? 1.0 : 0.0
                            Behavior on opacity { NumberAnimation { duration: 180 } }

                            // Left: Agent Ring + Title + % left (click goes back)
                            Item {
                                id: expRingCol
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                width: 84
                                height: expRingInner.implicitHeight

                                Column {
                                    id: expRingInner
                                    width: parent.width
                                    spacing: 4

                                    Item {
                                        id: expRingBox
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: 66; height: 66

                                        Shape {
                                            anchors.fill: parent
                                            preferredRendererType: Shape.CurveRenderer
                                            antialiasing: true; smooth: true
                                            layer.enabled: true
                                            layer.samples: 8
                                            layer.smooth: true
                                            layer.mipmap: true
                                            layer.textureSize: Qt.size(264, 264)

                                            ShapePath {
                                                fillColor: "transparent"
                                                strokeColor: uCard.trackCol
                                                strokeWidth: 4.4; capStyle: ShapePath.FlatCap
                                                PathAngleArc { centerX: 33; centerY: 33; radiusX: 28.4; radiusY: 28.4; startAngle: -90; sweepAngle: 360 }
                                            }
                                            ShapePath {
                                                fillColor: "transparent"
                                                strokeColor: uCard.outerPct > 0 ? uCard.outerCol : "transparent"
                                                strokeWidth: 4.4
                                                capStyle: uCard.outerPct >= 100 ? ShapePath.FlatCap : ShapePath.RoundCap
                                                PathAngleArc {
                                                    centerX: 33; centerY: 33; radiusX: 28.4; radiusY: 28.4; startAngle: -90
                                                    sweepAngle: uCard.outerPct >= 100 ? 360 : (uCard.outerPct * 3.6)
                                                }
                                            }
                                        }

                                        Image {
                                            anchors.centerIn: parent
                                            width: 28; height: 28
                                            sourceSize: Qt.size(112, 112)
                                            source: uCard.modelData.icon
                                            smooth: true; mipmap: true
                                            fillMode: Image.PreserveAspectFit
                                        }
                                    }

                                    Text {
                                        width: parent.width; horizontalAlignment: Text.AlignHCenter
                                        text: uCard.modelData.title
                                        color: "#FFFFFF"
                                        font.family: "SF Pro Display"; font.pixelSize: 12; font.weight: Font.Bold
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        width: parent.width; horizontalAlignment: Text.AlignHCenter
                                        text: uCard.outerPct + "% left"
                                        color: uCard.outerPct <= 15 ? "#FF6961" : Qt.rgba(1, 1, 1, 0.54)
                                        font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                                        font.features: ({ "tnum": 1 })
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.expandedUsageId = ""
                                }
                            }

                            // Right: Sessions Picker OR Usage Bars
                            Item {
                                anchors.left: expRingCol.right
                                anchors.leftMargin: 12
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom

                                // TAB A: RECENT SESSIONS PICKER
                                Item {
                                    anchors.fill: parent
                                    visible: root.detailTab === "sessions"

                                    ListView {
                                        id: sessList
                                        anchors.fill: parent
                                        visible: !root.sessionsLoading && root.sessionsList.length > 0
                                        clip: true
                                        spacing: 4
                                        boundsBehavior: Flickable.StopAtBounds
                                        model: root.sessionsList

                                        delegate: Rectangle {
                                            id: sRow
                                            required property var modelData
                                            width: sessList.width
                                            height: 29
                                            radius: 9
                                            color: sHov.hovered ? "#1D1D22" : "#121214"
                                            scale: sMa.pressed ? 0.98 : 1.0
                                            Behavior on color { ColorAnimation { duration: 110 } }
                                            Behavior on scale { NumberAnimation { duration: 90 } }
                                            HoverHandler { id: sHov }

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 10
                                                anchors.rightMargin: 9
                                                spacing: 6

                                                Text {
                                                    Layout.fillWidth: true
                                                    text: String(sRow.modelData.title || "Session")
                                                    color: sHov.hovered ? "#FFFFFF" : "#E5E5EA"
                                                    font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Medium
                                                    elide: Text.ElideRight
                                                }

                                                Text {
                                                    visible: String(sRow.modelData.dirLabel || "") !== ""
                                                    text: String(sRow.modelData.dirLabel || "")
                                                    color: Qt.rgba(1, 1, 1, 0.36)
                                                    font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.Medium
                                                    elide: Text.ElideRight
                                                    Layout.maximumWidth: 58
                                                }

                                                Text {
                                                    visible: !sHov.hovered
                                                    text: root.relAgo(sRow.modelData.ts)
                                                    color: Qt.rgba(1, 1, 1, 0.38)
                                                    font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.DemiBold
                                                    font.features: ({ "tnum": 1 })
                                                }

                                                Text {
                                                    visible: sHov.hovered
                                                    text: "chevron_right"
                                                    font.family: "Material Symbols Rounded"; font.pixelSize: 15
                                                    color: "#0A84FF"
                                                }
                                            }

                                            MouseArea {
                                                id: sMa
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.resumeSession(uCard.modelData.id, sRow.modelData.id, sRow.modelData.dir)
                                            }
                                        }
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        visible: root.sessionsLoading || root.sessionsList.length === 0
                                        text: root.sessionsLoading ? "Loading…" : "No recent sessions"
                                        color: Qt.rgba(1, 1, 1, 0.38)
                                        font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Medium
                                    }
                                }

                                // TAB B: USAGE QUOTA BARS
                                Item {
                                    anchors.fill: parent
                                    visible: root.detailTab === "usage"

                                    Flickable {
                                        id: expFlick
                                        anchors.fill: parent
                                        clip: true
                                        contentWidth: width
                                        contentHeight: expCol.implicitHeight + 6
                                        flickableDirection: Flickable.VerticalFlick
                                        boundsBehavior: Flickable.StopAtBounds

                                        WheelHandler {
                                            onWheel: event => {
                                                var maxY = Math.max(0, expFlick.contentHeight - expFlick.height);
                                                expFlick.contentY = Math.max(0, Math.min(maxY, expFlick.contentY - event.angleDelta.y * 0.35));
                                            }
                                        }

                                        Column {
                                            id: expCol
                                            width: expFlick.width
                                            spacing: 5

                                            Repeater {
                                                model: uCard.modelData.metrics || []
                                                delegate: Column {
                                                    id: mRow
                                                    required property var modelData
                                                    readonly property int pctVal: Math.max(0, Math.min(100, Number(modelData.pct || 0)))
                                                    readonly property real paceVal: Number(modelData.pace !== undefined ? modelData.pace : -1)
                                                    width: expCol.width
                                                    spacing: 2

                                                    Item {
                                                        width: parent.width
                                                        height: 15

                                                        Row {
                                                            anchors.left: parent.left
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            spacing: 6

                                                            Rectangle {
                                                                width: 6; height: 6; radius: 3
                                                                color: mRow.modelData.col
                                                                anchors.verticalCenter: parent.verticalCenter
                                                            }
                                                            Text {
                                                                text: String(mRow.modelData.label || "")
                                                                color: "#FFFFFF"
                                                                font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Bold
                                                                font.hintingPreference: Font.PreferNoHinting
                                                            }
                                                        }

                                                        Text {
                                                            anchors.right: parent.right
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: String(mRow.modelData.rightText || "")
                                                            color: mRow.pctVal <= 15 ? "#FF6961" : "#FFFFFF"
                                                            font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Bold
                                                            font.hintingPreference: Font.PreferNoHinting
                                                            font.features: ({ "tnum": 1 })
                                                        }
                                                    }

                                                    Item {
                                                        id: barTrack
                                                        width: parent.width
                                                        height: 8

                                                        Rectangle {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            width: parent.width; height: 4; radius: 2
                                                            color: Qt.rgba(1, 1, 1, 0.13)

                                                            Rectangle {
                                                                height: parent.height; radius: parent.radius
                                                                width: mRow.pctVal > 0 ? Math.max(4, parent.width * mRow.pctVal / 100.0) : 0
                                                                color: mRow.modelData.col
                                                                Behavior on width { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
                                                            }
                                                        }

                                                        Rectangle {
                                                            visible: mRow.paceVal >= 0
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            x: Math.max(0, Math.min(barTrack.width - 2, barTrack.width * mRow.paceVal - 1))
                                                            width: 2; height: 8; radius: 1
                                                            color: Qt.rgba(1, 1, 1, 0.85)
                                                        }
                                                    }

                                                    Text {
                                                        width: parent.width
                                                        text: String(mRow.modelData.subText || "")
                                                        color: Qt.rgba(1, 1, 1, 0.56)
                                                        font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.Medium
                                                        font.hintingPreference: Font.PreferNoHinting
                                                        font.features: ({ "tnum": 1 })
                                                        elide: Text.ElideRight
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    HoverHandler { id: cardHov }
                    MouseArea {
                        id: cardMa
                        anchors.fill: parent
                        enabled: !uCard.isExp && !uCard.isHidden
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.expandedUsageId = uCard.modelData.id
                    }
                }
            }
        }
    }
}
