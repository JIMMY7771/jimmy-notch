import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io

Item {
    id: root

    property int activeIdx: 0 // 0 = Gold CFD (XAU/USD), 1 = Nasdaq 100 (USATECH.IDX/USD), 2 = US30 CFD (USA30.IDX/USD)
    property bool loading: false
    property real orbPulse: 0.0
    property color priceFlashColor: "#FFFFFF"

    property var gold: ({
        name: "Gold CFD",
        price: 0, prev: 0, chg: 0, pct: 0, hi: 0, lo: 0, pts: []
    })
    property var nasdaq: ({
        name: "Nasdaq 100",
        price: 0, prev: 0, chg: 0, pct: 0, hi: 0, lo: 0, pts: []
    })
    property var us30: ({
        name: "US30 CFD",
        price: 0, prev: 0, chg: 0, pct: 0, hi: 0, lo: 0, pts: []
    })

    readonly property var cur: activeIdx === 0 ? gold : (activeIdx === 1 ? nasdaq : us30)
    readonly property bool isUp: Number(cur.chg || 0) >= 0
    readonly property color trendColor: isUp ? "#2ED058" : "#FF453A"
    readonly property string trendHex: isUp ? "#2ED058" : "#FF453A"
    readonly property string trendCoreHex: isUp ? "#7BFF9E" : "#FF8A82"
    readonly property string trendGlowRgba: isUp ? "rgba(46, 208, 88, 0.72)" : "rgba(255, 69, 58, 0.72)"
    readonly property string trendFillTop: isUp ? "rgba(46, 208, 88, 0.28)" : "rgba(255, 69, 58, 0.28)"
    readonly property string trendHaloRgba: isUp ? "rgba(46, 208, 88, 0.34)" : "rgba(255, 69, 58, 0.34)"
    readonly property color trendPillBg: isUp ? "#0C2918" : "#2D1114"

    // Persistent 1-second Dukascopy institutional Bid CFD streamer (XAU/USD, USATECH.IDX/USD, USA30.IDX/USD)
    readonly property string streamScript: "
import http.client, json, time, sys, re, urllib.parse

oneshot = (len(sys.argv) > 1 and sys.argv[1] == '--once')
hdr = {
    'User-Agent': 'Mozilla/5.0',
    'Referer': 'https://www.dukascopy.com/swiss/russian/cfd/range-of-markets/gold/',
    'Connection': 'keep-alive',
}
conn = None
state = {
    'XAU/USD':         {'key': 'gold',   'name': 'Gold CFD',   'prev': 0.0, 'hi': 0.0, 'lo': 0.0, 'pts': []},
    'USATECH.IDX/USD': {'key': 'nasdaq', 'name': 'Nasdaq 100', 'prev': 0.0, 'hi': 0.0, 'lo': 0.0, 'pts': []},
    'USA30.IDX/USD':   {'key': 'us30',   'name': 'US30 CFD',   'prev': 0.0, 'hi': 0.0, 'lo': 0.0, 'pts': []},
}

def get_jsonp(path):
    global conn
    for _ in range(2):
        try:
            if conn is None:
                conn = http.client.HTTPSConnection('freeserv.dukascopy.com', timeout=6)
            conn.request('GET', path, headers=hdr)
            r = conn.getresponse()
            raw = r.read().decode('utf-8', 'ignore').strip()
            if r.status != 200 or not raw:
                conn.close(); conn = None
                continue
            m = re.search(r'[\\[\\{].*[\\]\\}]', raw, re.S)
            if not m:
                continue
            return json.loads(m.group(0))
        except Exception:
            try:
                if conn: conn.close()
            except Exception:
                pass
            conn = None
    return None

def load_history():
    now_ms = int(time.time() * 1000)
    today_ms = int(time.time() // 86400) * 86400 * 1000
    for inst, st in state.items():
        q = urllib.parse.quote(inst)
        # Official Dukascopy previous completed daily Bid close
        d1 = get_jsonp(f'/2.0/index.php?path=chart/json3&splits=true&stocks=true&time_direction=P&last_update={now_ms}&offer_side=B&interval=1DAY&limit=3&jsonp=cb&instrument={q}')
        if isinstance(d1, list) and len(d1) >= 1:
            if d1[0][0] >= today_ms and len(d1) >= 2:
                st['prev'] = float(d1[1][4])
            else:
                st['prev'] = float(d1[0][4])
        # High-resolution 5-minute Bid candles (72 bars = 6h precision intraday)
        c5 = get_jsonp(f'/2.0/index.php?path=chart/json3&splits=true&stocks=true&time_direction=P&last_update={now_ms}&offer_side=B&interval=5MIN&limit=72&jsonp=cb&instrument={q}')
        if isinstance(c5, list) and len(c5) >= 2:
            chron = list(reversed(c5))
            closes = [float(c[4]) for c in chron]
            today_bars = [c for c in chron if c[0] >= today_ms]
            range_bars = today_bars if len(today_bars) >= 2 else chron
            st['pts'] = closes
            st['hi'] = max(float(c[2]) for c in range_bars)
            st['lo'] = min(float(c[3]) for c in range_bars)
            if st['prev'] <= 0:
                st['prev'] = closes[0]

tick = 0
while True:
    t0 = time.time()
    if tick % 30 == 0 or any(not st['pts'] for st in state.values()):
        load_history()

    mw = get_jsonp('/2.0/index.php?path=marketwatch/getQuotes&pipsType=0&jsonp=cb')
    out = {}
    if isinstance(mw, list):
        for item in mw:
            if not isinstance(item, dict):
                continue
            inst = item.get('instrument')
            if inst not in state:
                continue
            bid = float(item.get('bid') or 0)
            if bid <= 0:
                continue
            st = state[inst]
            prev = st['prev'] if st['prev'] > 0 else bid
            hi = max(st['hi'] or bid, bid)
            lo = min(st['lo'] or bid, bid)
            st['hi'] = hi
            st['lo'] = lo
            pts = list(st['pts']) if st['pts'] else [prev]
            pts.append(bid)
            chg = bid - prev
            pct = (chg / prev * 100.0) if prev > 0 else 0.0
            out[st['key']] = {
                'name': st['name'],
                'price': round(bid, 2),
                'prev': round(prev, 2),
                'chg': round(chg, 2),
                'pct': round(pct, 2),
                'hi': round(hi, 2),
                'lo': round(lo, 2),
                'pts': pts,
            }

    if out:
        sys.stdout.write(json.dumps(out) + '\\n')
        sys.stdout.flush()

    if oneshot:
        break
    tick += 1
    dt = time.time() - t0
    time.sleep(max(0.15, 1.0 - dt))
"

    function fmtPrice(val) {
        var v = Number(val || 0);
        if (!isFinite(v) || v === 0) return "$—";
        var s = v.toFixed(2);
        var parts = s.split(".");
        parts[0] = parts[0].replace(/\B(?=(\d{3})+(?!\d))/g, ",");
        return "$" + parts[0] + "." + parts[1];
    }

    function fmtPct(val) {
        var v = Number(val || 0);
        if (!isFinite(v)) return "+0.00%";
        return (v >= 0 ? "+" : "") + v.toFixed(2) + "%";
    }

    function applyTick(line) {
        try {
            var d = JSON.parse(line.trim());
            var prevCurPrice = Number(root.cur.price || 0);
            if (d && d.gold && d.gold.price > 0) root.gold = d.gold;
            if (d && d.nasdaq && d.nasdaq.price > 0) root.nasdaq = d.nasdaq;
            if (d && d.us30 && d.us30.price > 0) root.us30 = d.us30;
            var nextCurPrice = Number(root.cur.price || 0);
            if (prevCurPrice > 0 && nextCurPrice !== prevCurPrice) {
                root.priceFlashColor = nextCurPrice > prevCurPrice ? "#7BFF9E" : "#FF8078";
                flashReset.restart();
            }
            root.loading = false;
            chartCanvas.requestPaint();
        } catch (e) {}
    }

    function selectAsset(idx) {
        if (idx < 0 || idx > 2 || root.activeIdx === idx) return;
        root.activeIdx = idx;
        root.priceFlashColor = "#FFFFFF";
        chartCanvas.requestPaint();
    }

    function manualRefresh() {
        root.loading = true;
        if (streamProc.running) {
            streamProc.running = false;
            streamRestart.restart();
        } else if (!seedProc.running) {
            seedProc.running = true;
        }
    }

    Component.onCompleted: {
        seedProc.running = true;
    }

    onVisibleChanged: {
        if (visible) {
            if (!streamProc.running) streamProc.running = true;
            chartCanvas.requestPaint();
        } else {
            streamRestart.stop();
            if (streamProc.running) streamProc.running = false;
        }
    }

    onOrbPulseChanged: if (visible) chartCanvas.requestPaint()

    Behavior on priceFlashColor { ColorAnimation { duration: 280; easing.type: Easing.OutCubic } }

    Timer {
        id: flashReset
        interval: 350
        repeat: false
        onTriggered: root.priceFlashColor = "#FFFFFF"
    }

    // One-shot startup seed so all 3 Dukascopy prices are ready immediately
    Process {
        id: seedProc
        command: ["python3", "-u", "-c", root.streamScript, "--once"]
        stdout: SplitParser { onRead: l => root.applyTick(l) }
    }

    // Persistent 1-second Dukascopy live stream (active ONLY while Stocks page is visible)
    Process {
        id: streamProc
        command: ["python3", "-u", "-c", root.streamScript]
        running: false
        property double startedMs: 0
        onStarted: startedMs = Date.now()
        stdout: SplitParser { onRead: l => root.applyTick(l) }
        onExited: {
            // quick crash (offline) => exponential backoff up to 30s; long healthy run => reset
            streamRestart.interval = (Date.now() - startedMs) < 5000 ? Math.min(30000, streamRestart.interval * 2) : 500;
            if (root.visible) streamRestart.restart();
        }
    }

    Timer {
        id: streamRestart
        interval: 500
        repeat: false
        onTriggered: if (root.visible && !streamProc.running) streamProc.running = true
    }

    // Breathing pulse on the live glowing orb tip
    SequentialAnimation {
        running: root.visible
        loops: Animation.Infinite
        NumberAnimation { target: root; property: "orbPulse"; from: 0.0; to: 1.0; duration: 900; easing.type: Easing.InOutSine }
        NumberAnimation { target: root; property: "orbPulse"; from: 1.0; to: 0.0; duration: 900; easing.type: Easing.InOutSine }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        anchors.topMargin: 2
        anchors.bottomMargin: 4
        spacing: 6

        // ROW 1: Clean Brave Header ($3,659.66 / Gold CFD  ▬ · ·  |  ↗ +0.49%  [↻])
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 54
            spacing: 10

            Column {
                Layout.alignment: Qt.AlignVCenter
                spacing: 0

                Text {
                    text: root.fmtPrice(root.cur.price)
                    color: root.priceFlashColor
                    font.family: "SF Pro Display"
                    font.pixelSize: 34
                    font.weight: Font.Bold
                    font.letterSpacing: -0.7
                    font.features: ({ "tnum": 1 })
                }

                Row {
                    spacing: 8

                    Text {
                        text: root.cur.name
                        color: "#A4A4AC"
                        font.family: "SF Pro Text"
                        font.pixelSize: 13
                        font.weight: Font.Medium
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    // 3 Minimal Clickable Switcher Dots (0 = Gold CFD, 1 = Nasdaq 100, 2 = US30 CFD)
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2

                        Repeater {
                            model: 3
                            delegate: Item {
                                id: dotHit
                                required property int index
                                readonly property bool isSel: root.activeIdx === index
                                width: isSel ? 20 : 14
                                height: 18
                                Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                                HoverHandler { id: dotHov }

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: dotHit.isSel ? 14 : 5
                                    height: 5
                                    radius: 2.5
                                    color: dotHit.isSel ? root.trendColor : (dotHov.hovered ? Qt.rgba(1, 1, 1, 0.58) : Qt.rgba(1, 1, 1, 0.28))
                                    Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                    Behavior on color { ColorAnimation { duration: 160 } }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.selectAsset(dotHit.index)
                                }
                            }
                        }
                    }
                }
            }

            Item { Layout.fillWidth: true }

            // Seamless Borderless Trend Indicator ("↗ +0.49%") directly on background
            Row {
                id: trendRow
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: 10
                spacing: 5

                Shape {
                    width: 12; height: 12
                    anchors.verticalCenter: parent.verticalCenter
                    preferredRendererType: Shape.CurveRenderer
                    antialiasing: true
                    smooth: true

                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: root.trendColor
                        strokeWidth: 1.9
                        capStyle: ShapePath.RoundCap
                        joinStyle: ShapePath.RoundJoin
                        PathSvg {
                            path: root.isUp
                                ? "M2.5 9.5 L9.5 2.5 M4.2 2.5 H9.5 V7.8"
                                : "M2.5 2.5 L9.5 9.5 M4.2 9.5 H9.5 V4.2"
                        }
                    }
                }

                Text {
                    text: root.fmtPct(root.cur.pct)
                    color: root.trendColor
                    font.family: "SF Pro Text"
                    font.pixelSize: 13
                    font.weight: Font.Bold
                    font.features: ({ "tnum": 1 })
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            // Seamless Borderless Refresh Icon (↻ — hover-only subtle glow, no dark circle!)
            Rectangle {
                width: 28
                height: 28
                radius: 14
                color: refMa.pressed ? Qt.rgba(1, 1, 1, 0.14) : (refHov.hovered ? Qt.rgba(1, 1, 1, 0.09) : "transparent")
                scale: refMa.pressed ? 0.90 : 1.0
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: 6
                Behavior on color { ColorAnimation { duration: 140 } }
                Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                HoverHandler { id: refHov }

                Shape {
                    anchors.centerIn: parent
                    width: 24; height: 24
                    scale: 14.5 / 24.0
                    transformOrigin: Item.Center
                    preferredRendererType: Shape.CurveRenderer
                    antialiasing: true
                    smooth: true

                    RotationAnimation on rotation {
                        running: root.loading
                        from: 0; to: 360
                        duration: 850
                        loops: Animation.Infinite
                    }
                    onRotationChanged: if (!root.loading && rotation !== 0) rotation = 0

                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: "#D8D8DE"
                        strokeWidth: 2.2
                        capStyle: ShapePath.RoundCap
                        PathSvg { path: "M19.5 12 A7.5 7.5 0 1 1 17.3 6.7" }
                    }
                    ShapePath {
                        strokeWidth: -1
                        fillColor: "#D8D8DE"
                        PathSvg { path: "M18.6 3.5 L19.2 8.2 L14.5 7.6 Z" }
                    }
                }

                MouseArea {
                    id: refMa
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.manualRefresh()
                }
            }
        }

        // ROW 2: Full-Width Real-Time High-Res Dukascopy 5-Min + 1s Live Chart
        Canvas {
            id: chartCanvas
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 82
            antialiasing: true
            renderStrategy: Canvas.Cooperative

            onPaint: {
                var ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                if (width < 40 || height < 24) return;

                var padT = 10;
                var padB = 10;
                var plotH = height - padT - padB;
                var liveEndX = width * 0.78;

                // 3 subtle vertical guide lines + tiny bottom tick markers (exact Brave look)
                for (var g = 1; g <= 3; g++) {
                    var gx = Math.round(width * (g / 4.0)) + 0.5;
                    ctx.strokeStyle = "rgba(255, 255, 255, 0.045)";
                    ctx.lineWidth = 1.0;
                    ctx.beginPath();
                    ctx.moveTo(gx, padT);
                    ctx.lineTo(gx, height - 2);
                    ctx.stroke();

                    ctx.strokeStyle = "rgba(255, 255, 255, 0.24)";
                    ctx.beginPath();
                    ctx.moveTo(gx, height - 6);
                    ctx.lineTo(gx, height - 1);
                    ctx.stroke();
                }

                var pts = root.cur.pts;
                if (!pts || pts.length < 2) return;

                var minV = pts[0], maxV = pts[0];
                for (var i = 1; i < pts.length; i++) {
                    if (pts[i] < minV) minV = pts[i];
                    if (pts[i] > maxV) maxV = pts[i];
                }
                var span = Math.max(0.0001, maxV - minV);
                minV -= span * 0.10;
                maxV += span * 0.16;
                span = maxV - minV;

                var n = pts.length;
                var coords = [];
                for (var k = 0; k < n; k++) {
                    var x = (k / (n - 1)) * liveEndX;
                    var y = padT + plotH * (1.0 - (pts[k] - minV) / span);
                    coords.push({ x: x, y: y });
                }

                var tip = coords[n - 1];

                // Soft ghost trail extending gently past live orb into the dark right side
                var slope = n >= 4 ? (tip.y - coords[n - 4].y) * 0.45 : 0;
                var projEndY = Math.max(padT, Math.min(height - padB, tip.y + slope));
                var ghostGrad = ctx.createLinearGradient(tip.x, 0, width, 0);
                ghostGrad.addColorStop(0.0, "rgba(255, 255, 255, 0.22)");
                ghostGrad.addColorStop(0.55, "rgba(255, 255, 255, 0.08)");
                ghostGrad.addColorStop(1.0, "rgba(255, 255, 255, 0.0)");
                ctx.beginPath();
                ctx.moveTo(tip.x, tip.y);
                ctx.quadraticCurveTo(tip.x + (width - tip.x) * 0.45, tip.y + slope * 0.5, width, projEndY);
                ctx.strokeStyle = ghostGrad;
                ctx.lineWidth = 1.4;
                ctx.stroke();

                // Vertical gradient glow beneath active curve
                var fillGrad = ctx.createLinearGradient(0, Math.min(padT, tip.y), 0, height);
                fillGrad.addColorStop(0.0, root.trendFillTop);
                fillGrad.addColorStop(0.78, "rgba(0, 0, 0, 0.0)");
                fillGrad.addColorStop(1.0, "rgba(0, 0, 0, 0.0)");

                ctx.beginPath();
                ctx.moveTo(coords[0].x, height);
                ctx.lineTo(coords[0].x, coords[0].y);
                for (var f = 1; f < n; f++) {
                    var fmx = (coords[f - 1].x + coords[f].x) * 0.5;
                    var fmy = (coords[f - 1].y + coords[f].y) * 0.5;
                    ctx.quadraticCurveTo(coords[f - 1].x, coords[f - 1].y, fmx, fmy);
                }
                ctx.lineTo(tip.x, tip.y);
                ctx.lineTo(tip.x, height);
                ctx.closePath();
                ctx.fillStyle = fillGrad;
                ctx.fill();

                // Luminous neon stroke with outer bloom
                ctx.save();
                ctx.shadowColor = root.trendGlowRgba;
                ctx.shadowBlur = 12;
                ctx.beginPath();
                ctx.moveTo(coords[0].x, coords[0].y);
                for (var s = 1; s < n; s++) {
                    var smx = (coords[s - 1].x + coords[s].x) * 0.5;
                    var smy = (coords[s - 1].y + coords[s].y) * 0.5;
                    ctx.quadraticCurveTo(coords[s - 1].x, coords[s - 1].y, smx, smy);
                }
                ctx.lineTo(tip.x, tip.y);
                ctx.strokeStyle = root.trendHex;
                ctx.lineWidth = 2.4;
                ctx.lineCap = "round";
                ctx.lineJoin = "round";
                ctx.stroke();
                ctx.restore();

                // Breathing glowing orb at the live 1-second Dukascopy Bid price tip
                var haloR = 8.5 + root.orbPulse * 4.5;
                var orbGrad = ctx.createRadialGradient(tip.x, tip.y, 1.0, tip.x, tip.y, haloR);
                orbGrad.addColorStop(0.0, root.trendHaloRgba);
                orbGrad.addColorStop(1.0, "rgba(0, 0, 0, 0.0)");
                ctx.beginPath();
                ctx.arc(tip.x, tip.y, haloR, 0, Math.PI * 2);
                ctx.fillStyle = orbGrad;
                ctx.fill();

                ctx.save();
                ctx.shadowColor = root.trendGlowRgba;
                ctx.shadowBlur = 10;
                ctx.beginPath();
                ctx.arc(tip.x, tip.y, 4.0, 0, Math.PI * 2);
                ctx.fillStyle = root.trendCoreHex;
                ctx.fill();
                ctx.restore();
            }
        }
    }
}
