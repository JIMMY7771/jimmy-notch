import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import QtMultimedia
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import "../components"

Item {
    id: root

    property string rightMode: "calendar" // "calendar" | "weather" | "system" | "mirror"
    signal pageSwitchRequested(int idx)

    function isoWeek(d) {
        var dt = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
        var dayNum = dt.getUTCDay() || 7;
        dt.setUTCDate(dt.getUTCDate() + 4 - dayNum);
        var yearStart = new Date(Date.UTC(dt.getUTCFullYear(), 0, 1));
        return Math.ceil((((dt - yearStart) / 86400000) + 1) / 7);
    }

    // System HUD state (with instant optimistic updates)
    property var sysData: ({})
    property int sysVolPct: 70
    property bool sysVolMuted: false
    property int sysBriPct: 80
    property string sysThermal: "quiet"
    property string sysFan: "auto"
    property bool sysAwAvail: false
    property double sysLockUntilMs: 0
    readonly property string helperPath: Quickshell.env("HOME") + "/.config/quickshell/jimmy/helper.py"

    function refreshSystem() {
        if (sysProc.running) return;
        if (Date.now() < root.sysLockUntilMs) return;
        sysProc.command = ["python3", helperPath, "sys-hud"];
        sysProc.running = true;
    }

    function applyVol(pct) {
        var p = Math.max(0, Math.min(100, Math.round(pct)));
        root.sysVolPct = p;
        root.sysVolMuted = (p === 0);
        root.sysLockUntilMs = Date.now() + 1800;
        volDebounce.pending = p;
        volDebounce.restart();
    }

    function toggleMute() {
        root.sysVolMuted = !root.sysVolMuted;
        root.sysLockUntilMs = Date.now() + 1800;
        Quickshell.execDetached(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"]);
    }

    function applyBri(pct) {
        var p = Math.max(0, Math.min(100, Math.round(pct)));
        root.sysBriPct = p;
        root.sysLockUntilMs = Date.now() + 1800;
        briDebounce.pending = p;
        briDebounce.restart();
    }

    function setThermal(mode) {
        root.sysThermal = mode;
        root.sysLockUntilMs = Date.now() + 2500;
        sysActProc.running = false;
        sysActProc.command = ["python3", helperPath, "quick-set", "thermal", mode];
        sysActProc.running = true;
    }

    function toggleFan() {
        var next = (root.sysFan === "boost") ? "auto" : "boost";
        root.sysFan = next;
        root.sysLockUntilMs = Date.now() + 2500;
        sysActProc.running = false;
        sysActProc.command = ["python3", helperPath, "quick-set", "fan", next];
        sysActProc.running = true;
    }

    // Full Interactive Calendar state (past & future navigation)
    property int viewYear: new Date().getFullYear()
    property int viewMonth: new Date().getMonth()
    property string selectedKey: Qt.formatDate(new Date(), "yyyy-MM-dd")
    property string selectedWeekday: Qt.formatDate(new Date(), "dddd").toUpperCase()
    property string selectedDayNum: String(new Date().getDate())
    property string selectedMonthYear: Qt.formatDate(new Date(), "MMMM yyyy")
    property int selectedWeekNum: isoWeek(new Date())
    property string selectedRel: "Today"
    property string hijriLabel: ""
    property string nextPrayerName: ""
    property string nextPrayerTime: ""
    property string nextPrayerRem: ""
    property bool weekStartsSunday: true
    property var monthCells: []
    property string monthTitle: ""
    property string monthShort: Qt.formatDate(new Date(), "MMM").toUpperCase()
    property var agendaEvents: []
    property var agendaDays: ({})
    property bool showAddEvent: false
    readonly property bool agendaInputFocused: agendaInput.activeFocus
    readonly property var selectedDayEvents: {
        var out = [];
        for (var i = 0; i < agendaEvents.length; i++) {
            if (agendaEvents[i].date === root.selectedKey) out.push(agendaEvents[i]);
        }
        return out;
    }

    function applyAgendaList(raw) {
        try {
            var d = JSON.parse(raw || "[]");
            var evs = Array.isArray(d) ? d : (Array.isArray(d.events) ? d.events : []);
            var map = {};
            for (var i = 0; i < evs.length; i++) map[evs[i].date] = true;
            root.agendaEvents = evs;
            root.agendaDays = map;
        } catch (e) {}
    }

    function refreshAgenda() {
        agendaFile.reload();
    }

    function addAgendaEvent(txt) {
        var t = (txt || "").trim();
        if (!t) return;
        agendaProc.running = false;
        agendaProc.command = ["python3", helperPath, "agenda-add", root.selectedKey, t];
        agendaProc.running = true;
    }

    function delAgendaEvent(eid) {
        if (!eid) return;
        agendaProc.running = false;
        agendaProc.command = ["python3", helperPath, "agenda-del", String(eid)];
        agendaProc.running = true;
    }

    FileView {
        id: agendaFile
        path: Quickshell.env("HOME") + "/.local/share/jimmy/agenda.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: agendaFile.reload()
        onLoaded: root.applyAgendaList(agendaFile.text())
    }

    Process {
        id: agendaProc
        stdout: StdioCollector { onStreamFinished: root.applyAgendaList(this.text) }
    }

    // Weather state (real live Open-Meteo WMO data)
    property bool useFahrenheit: false
    property string weatherCity: ""
    property string weatherLat: ""
    property string weatherLon: ""
    readonly property string athanScript: String(Qt.resolvedUrl("../scripts/athan.py")).replace(/^file:\/\//, "")
    property bool athanBootstrapped: false
    property int weatherTempC: -999
    property int weatherFeelsC: -999
    property string weatherWind: ""
    property string weatherHumidity: "--%"
    property string weatherDesc: "Loading..."
    property string weatherSvg: "clear-day"
    property bool weatherIsDay: true
    property int weatherCode: 0
    property color weatherColor: "#3F7FD6"
    property var weatherForecast: []
    property var weatherHourlySlots: []
    property string weatherTab: "hourly" // "hourly" | "daily"
    readonly property color skyTop: {
        if (!weatherIsDay) return "#16223E";
        var c = weatherCode;
        if (c >= 95) return "#273754";
        if ((c >= 51 && c <= 67) || (c >= 80 && c <= 82)) return "#334C70";
        if (c === 3 || c === 45 || c === 48) return "#4A6E9E";
        return "#3B7CD4";
    }
    readonly property color skyBot: {
        if (!weatherIsDay) return "#2A3E6A";
        var c = weatherCode;
        if (c >= 95) return "#3D4F70";
        if ((c >= 51 && c <= 67) || (c >= 80 && c <= 82)) return "#506D94";
        if (c === 3 || c === 45 || c === 48) return "#6D8FB8";
        return "#5FA0EB";
    }
    function weatherGlyph(svg) {
        switch (String(svg || "clear-day")) {
            case "clear-day": return "wb_sunny";
            case "clear-night": return "bedtime";
            case "partly-cloudy-day": return "partly_cloudy_day";
            case "partly-cloudy-night": return "nights_stay";
            case "overcast": return "cloud";
            case "fog": return "foggy";
            case "drizzle": case "rain": return "rainy";
            case "snow": return "ac_unit";
            case "thunderstorms-rain": return "thunderstorm";
            default: return "wb_sunny";
        }
    }
    property double lastWeatherFetch: 0
    property bool weatherLoading: false
    readonly property string prefsPath: Quickshell.env("HOME") + "/.local/share/jimmy/today-prefs.json"

    function fmtTemp(cVal) {
        if (cVal === -999 || isNaN(cVal)) return root.useFahrenheit ? "--°" : "--°";
        return (root.useFahrenheit ? Math.round(cVal * 9 / 5 + 32) : Math.round(cVal)) + "°";
    }

    function savePrefs() {
        var data = JSON.stringify({ useFahrenheit: root.useFahrenheit, weekStartsSunday: root.weekStartsSunday });
        Quickshell.execDetached(["python3", "-c", "import pathlib,sys; p=pathlib.Path(sys.argv[1]); p.parent.mkdir(parents=True,exist_ok=True); p.write_text(sys.argv[2])", root.prefsPath, data]);
    }

    function dateKey(d) {
        var m = d.getMonth() + 1, day = d.getDate();
        return d.getFullYear() + "-" + (m < 10 ? "0" : "") + m + "-" + (day < 10 ? "0" : "") + day;
    }

    function isAtToday() {
        var now = new Date();
        return root.viewYear === now.getFullYear() && root.viewMonth === now.getMonth() && root.selectedKey === dateKey(now);
    }

    function selectDateObj(d) {
        root.selectedKey = dateKey(d);
        root.selectedWeekday = Qt.formatDate(d, "dddd").toUpperCase();
        root.selectedDayNum = String(d.getDate());
        root.selectedMonthYear = Qt.formatDate(d, "MMMM yyyy");
        root.selectedWeekNum = isoWeek(d);
        var now = new Date();
        var todayMid = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
        var targetMid = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
        var diff = Math.round((targetMid - todayMid) / 86400000);
        if (diff === 0) root.selectedRel = "Today";
        else if (diff === 1) root.selectedRel = "Tomorrow";
        else if (diff === -1) root.selectedRel = "Yesterday";
        else if (diff > 0) root.selectedRel = "In " + diff + " days";
        else root.selectedRel = Math.abs(diff) + " days ago";
    }

    function shiftMonth(delta) {
        var d = new Date(root.viewYear, root.viewMonth + delta, 1);
        root.viewYear = d.getFullYear();
        root.viewMonth = d.getMonth();
        buildMonth();
    }

    function jumpToday() {
        var now = new Date();
        root.viewYear = now.getFullYear();
        root.viewMonth = now.getMonth();
        selectDateObj(now);
        buildMonth();
    }

    function buildMonth() {
        var now = new Date();
        var todayStr = dateKey(now);
        var first = new Date(root.viewYear, root.viewMonth, 1);
        root.monthTitle = Qt.formatDate(first, "MMMM yyyy");
        root.monthShort = Qt.formatDate(first, "MMM").toUpperCase();
        var firstDow = first.getDay();
        var offset = root.weekStartsSunday ? firstDow : ((firstDow === 0) ? 6 : (firstDow - 1));
        var startDate = new Date(root.viewYear, root.viewMonth, 1 - offset);
        var cells = [];
        for (var i = 0; i < 42; i++) {
            var d = new Date(startDate.getFullYear(), startDate.getMonth(), startDate.getDate() + i);
            var k = dateKey(d);
            var dow = d.getDay();
            cells.push({
                num: d.getDate(),
                key: k,
                y: d.getFullYear(),
                m: d.getMonth(),
                inMonth: d.getMonth() === root.viewMonth,
                isToday: k === todayStr,
                isWeekend: dow === 0 || dow === 6
            });
        }
        if (cells.length === 42 && !cells[35].inMonth) cells = cells.slice(0, 35);
        root.monthCells = cells;
    }

    function wmoMeta(code, isDay) {
        var c = Number(code || 0);
        var day = Boolean(isDay);
        if (c === 0) return { desc: day ? "Sunny" : "Clear", svg: day ? "clear-day" : "clear-night", color: day ? "#FFBA42" : "#A78BFA" };
        if (c === 1) return { desc: day ? "Mostly Clear" : "Clear", svg: day ? "partly-cloudy-day" : "partly-cloudy-night", color: day ? "#FFBA42" : "#A78BFA" };
        if (c === 2) return { desc: "Partly Cloudy", svg: day ? "partly-cloudy-day" : "partly-cloudy-night", color: day ? "#FFBA42" : "#93C5FD" };
        if (c === 3) return { desc: "Cloudy", svg: "overcast", color: "#93C5FD" };
        if (c === 45 || c === 48) return { desc: "Fog", svg: "fog", color: "#94A3B8" };
        if (c >= 51 && c <= 57) return { desc: "Drizzle", svg: "drizzle", color: "#38BDF8" };
        if ((c >= 61 && c <= 67) || (c >= 80 && c <= 82)) return { desc: "Rain", svg: "rain", color: "#38BDF8" };
        if ((c >= 71 && c <= 77) || c === 85 || c === 86) return { desc: "Snow", svg: "snow", color: "#E2E8F0" };
        if (c >= 95) return { desc: "Storm", svg: "thunderstorms-rain", color: "#A78BFA" };
        return { desc: day ? "Clear" : "Clear", svg: day ? "clear-day" : "clear-night", color: "#FFBA42" };
    }

    function refreshWeather(force) {
        var now = Date.now();
        if (!force && lastWeatherFetch > 0 && (now - lastWeatherFetch) < 600000) return;
        if (weatherProc.running) return;
        if (!root.weatherCity && !root.weatherLat) {
            if (!root.athanBootstrapped) {
                root.athanBootstrapped = true;
                athanBootProc.running = true;
            }
            return;
        }
        root.weatherLoading = true;
        weatherProc.command = [
            "python3", "-c",
            "import json,sys,urllib.request,urllib.parse,datetime; " +
            "city,lat,lon = sys.argv[1],sys.argv[2],sys.argv[3]; " +
            "if lat and lon: r={'latitude':float(lat),'longitude':float(lon)}\n" +
            "else:\n" +
            "  g=json.loads(urllib.request.urlopen('https://geocoding-api.open-meteo.com/v1/search?name='+urllib.parse.quote(city or 'Casablanca')+'&count=1',timeout=6).read()); " +
            "  r=(g.get('results') or [{'latitude':33.5731,'longitude':-7.5898}])[0]\n" +
            "u=f\"https://api.open-meteo.com/v1/forecast?latitude={r['latitude']}&longitude={r['longitude']}&current=temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m&hourly=temperature_2m,precipitation_probability,weather_code,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max&timezone=auto&forecast_days=5\"; " +
            "d=json.loads(urllib.request.urlopen(u,timeout=6).read()); " +
            "cur=d['current']; h=d['hourly']; dl=d['daily']; " +
            "now_s=cur['time'][:13]; " +
            "idx=next((i for i,t in enumerate(h['time']) if t[:13]>=now_s),0); " +
            "slots=[{'lbl':'Now' if k==0 else h['time'][idx+k*2][11:13]+'h','tempC':round(cur['temperature_2m'] if k==0 else h['temperature_2m'][idx+k*2]),'code':int(cur['weather_code'] if k==0 else h['weather_code'][idx+k*2]),'isDay':int(cur['is_day'] if k==0 else h['is_day'][idx+k*2]),'rain':int(h['precipitation_probability'][idx+k*2] or 0)} for k in range(6) if idx+k*2<len(h['time'])]; " +
            "days=[{'day':'Today' if i==0 else datetime.date.fromisoformat(dl['time'][i]).strftime('%a'),'max':round(dl['temperature_2m_max'][i]),'min':round(dl['temperature_2m_min'][i]),'code':int(dl['weather_code'][i]),'rain':int(dl['precipitation_probability_max'][i] or 0)} for i in range(min(5,len(dl['time'])))]; " +
            "print(json.dumps({'tempC':round(cur['temperature_2m']),'feelsC':round(cur['apparent_temperature']),'hum':str(int(cur['relative_humidity_2m']))+'%','wind':str(round(cur['wind_speed_10m']))+' km/h','code':int(cur['weather_code']),'isDay':int(cur['is_day']),'slots':slots,'days':days}))",
            root.weatherCity, root.weatherLat, root.weatherLon
        ];
        weatherProc.running = true;
    }

    Process {
        id: athanBootProc
        property string buf: ""
        command: ["python3", root.athanScript, "--once"]
        stdout: SplitParser { onRead: l => { athanBootProc.buf += l; } }
        onExited: {
            if (athanBootProc.buf.trim().length > 0) root._applyAthanMeta(athanBootProc.buf.trim());
            metaAthanFile.reload();
        }
    }

    FileView {
        id: prefsFile
        path: root.prefsPath
        blockLoading: true; printErrors: false
        onLoaded: {
            try {
                var p = JSON.parse(prefsFile.text() || "{}");
                if (typeof p.useFahrenheit === "boolean") root.useFahrenheit = p.useFahrenheit;
                if (typeof p.weekStartsSunday === "boolean") root.weekStartsSunday = p.weekStartsSunday;
                root.buildMonth();
            } catch (e) {}
        }
    }

    function _applyAthanMeta(raw) {
        try {
            var d = JSON.parse(raw || "{}");
            if (d.hijri) root.hijriLabel = String(d.hijri);
            if (d.next) root.nextPrayerName = String(d.next);
            if (d.nextTime) root.nextPrayerTime = String(d.nextTime);
            if (d.remaining) root.nextPrayerRem = String(d.remaining);
            var changed = false;
            if (d.lat !== undefined && d.lat !== null && String(d.lat) !== root.weatherLat) {
                root.weatherLat = String(d.lat);
                changed = true;
            }
            if (d.lon !== undefined && d.lon !== null && String(d.lon) !== root.weatherLon) {
                root.weatherLon = String(d.lon);
                changed = true;
            }
            if (d.city && String(d.city) !== root.weatherCity) {
                root.weatherCity = String(d.city);
                changed = true;
            }
            if (changed) root.refreshWeather(true);
        } catch (e) {}
    }

    FileView {
        id: metaAthanFile
        path: Quickshell.env("HOME") + "/.local/share/jimmy/athan/bar.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: metaAthanFile.reload()
        onLoaded: root._applyAthanMeta(metaAthanFile.text())
    }

    FileView {
        id: metaCaelestiaAthanFile
        path: Quickshell.env("HOME") + "/.local/share/caelestia-athan/bar.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: metaCaelestiaAthanFile.reload()
        onLoaded: if (!metaAthanFile.text()) root._applyAthanMeta(metaCaelestiaAthanFile.text())
    }

    Process {
        id: weatherProc
        onExited: root.weatherLoading = false
        stdout: SplitParser {
            onRead: line => {
                try {
                    var d = JSON.parse(line.trim());
                    if (typeof d.tempC === "number") root.weatherTempC = d.tempC;
                    if (typeof d.feelsC === "number") root.weatherFeelsC = d.feelsC;
                    root.weatherWind = String(d.wind || "");
                    root.weatherHumidity = String(d.hum || "--%");
                    var meta = root.wmoMeta(d.code, Number(d.isDay) === 1);
                    root.weatherIsDay = (Number(d.isDay) === 1);
                    root.weatherCode = Number(d.code || 0);
                    root.weatherDesc = meta.desc;
                    root.weatherSvg = meta.svg;
                    root.weatherColor = meta.color;

                    var fList = [];
                    var arr = d.days || [];
                    for (var i = 0; i < arr.length; i++) {
                        var it = arr[i];
                        var dm = root.wmoMeta(it.code, true);
                        fList.push({
                            day: String(it.day || ""),
                            maxC: Number(it.max || 0),
                            minC: Number(it.min || 0),
                            rain: Number(it.rain || 0),
                            svg: dm.svg,
                            color: dm.color
                        });
                    }
                    root.weatherForecast = fList;

                    var sList = [];
                    var slArr = d.slots || [];
                    for (var si = 0; si < slArr.length; si++) {
                        var sl = slArr[si];
                        var sm = root.wmoMeta(sl.code, Number(sl.isDay) === 1);
                        sList.push({
                            lbl: String(sl.lbl || ""),
                            tempC: Number(sl.tempC || 0),
                            rain: Number(sl.rain || 0),
                            svg: sm.svg,
                            color: sm.color
                        });
                    }
                    root.weatherHourlySlots = sList;
                    root.lastWeatherFetch = Date.now();
                } catch (e) {}
            }
        }
    }

    Process {
        id: sysProc
        property string buf: ""
        onStarted: buf = ""
        stdout: SplitParser { onRead: l => { sysProc.buf += l; } }
        onExited: {
            try {
                var d = JSON.parse(sysProc.buf || "{}") || ({});
                root.sysData = d;
                if (Date.now() >= root.sysLockUntilMs) {
                    if (d.volPct !== undefined) root.sysVolPct = Math.min(100, Number(d.volPct));
                    if (d.volMuted !== undefined) root.sysVolMuted = Boolean(d.volMuted);
                    if (d.briPct !== undefined) root.sysBriPct = Math.min(100, Number(d.briPct));
                    if (d.alienware) {
                        root.sysAwAvail = Boolean(d.alienware.available);
                        if (d.alienware.thermal) root.sysThermal = String(d.alienware.thermal);
                        if (d.alienware.fan) root.sysFan = String(d.alienware.fan);
                    }
                }
            } catch (e) {}
        }
    }

    Process { id: sysActProc }

    Timer {
        id: volDebounce
        property int pending: 70
        interval: 45; repeat: false
        onTriggered: Quickshell.execDetached(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", pending + "%"])
    }

    Timer {
        id: briDebounce
        property int pending: 80
        interval: 45; repeat: false
        onTriggered: Quickshell.execDetached(["brightnessctl", "set", pending + "%"])
    }

    Timer {
        interval: 4500
        running: root.visible && root.rightMode === "system"
        repeat: true
        onTriggered: root.refreshSystem()
    }

    CaptureSession {
        camera: Camera {
            id: mirrorCam
            active: root.visible && root.rightMode === "mirror"
        }
        videoOutput: mirrorOut
    }

    Component.onCompleted: {
        jumpToday();
        refreshAgenda();
        refreshWeather(true);
        refreshSystem();
    }

    onVisibleChanged: {
        if (visible) {
            buildMonth();
            if (root.rightMode === "calendar") refreshAgenda();
            metaAthanFile.reload();
            refreshWeather(false);
            if (root.rightMode === "system") refreshSystem();
        }
    }

    onRightModeChanged: {
        if (rightMode === "system") refreshSystem();
        else if (rightMode === "calendar") refreshAgenda();
    }

    // ONE Seamless Apple OLED + Crystal Liquid Glass Canvas (matching PrayerPage & StocksPage grammar)
    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        anchors.topMargin: 2
        anchors.bottomMargin: 4
        spacing: 8

        // ============================================================
        // VIEW 1: DROPPY MINIMAL OLED CALENDAR (Pure #000000, Zero Dividers, Hollow-Ring Pills)
        // ============================================================
        RowLayout {
            visible: root.rightMode === "calendar"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 14

            // Left: Compact Single-Line Header + Event Pills
            ColumnLayout {
                Layout.fillWidth: false
                Layout.preferredWidth: Math.min(188, Math.max(158, Math.round(parent.width * 0.44)))
                Layout.maximumWidth: Math.min(188, Math.max(158, Math.round(parent.width * 0.44)))
                Layout.fillHeight: true
                Layout.topMargin: 6
                Layout.bottomMargin: 6
                spacing: 7

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 5

                    Text {
                        text: root.selectedWeekday.slice(0, 3)
                        color: "#FF453A"
                        font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Bold; font.letterSpacing: 0.4
                    }
                    Text {
                        text: root.selectedDayNum
                        color: "#FFFFFF"
                        font.family: "SF Pro Display"; font.pixelSize: 12; font.weight: Font.Bold
                        font.features: ({ "tnum": 1 })
                    }
                    Text {
                        visible: root.isAtToday()
                        text: "W" + root.selectedWeekNum
                        color: Qt.rgba(1.0, 0.27, 0.23, 0.56)
                        font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                        font.features: ({ "tnum": 1 })
                    }
                    Rectangle {
                        visible: !root.isAtToday()
                        height: 16; width: calTodayTxt.implicitWidth + 10; radius: 8
                        color: calTodayH.hovered ? Qt.rgba(1, 0.27, 0.23, 0.28) : Qt.rgba(1, 0.27, 0.23, 0.16)
                        HoverHandler { id: calTodayH }
                        Text {
                            id: calTodayTxt
                            anchors.centerIn: parent
                            text: "Today"
                            color: "#FF6961"
                            font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.Bold
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.jumpToday() }
                    }

                    Item { Layout.fillWidth: true }

                    // Minimal circular "+" button (toggles inline event input cleanly)
                    Rectangle {
                        width: 20; height: 20; radius: 10
                        color: root.showAddEvent ? "#FF453A" : (addBtnH.hovered ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.08))
                        Behavior on color { ColorAnimation { duration: 130 } }
                        HoverHandler { id: addBtnH }
                        Text {
                            anchors.centerIn: parent
                            text: root.showAddEvent ? "close" : "add"
                            font.family: "Material Symbols Rounded"; font.pixelSize: 13
                            color: root.showAddEvent ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.80)
                        }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.showAddEvent = !root.showAddEvent;
                                if (root.showAddEvent) agendaInput.forceActiveFocus();
                                else { agendaInput.text = ""; agendaInput.focus = false; }
                            }
                        }
                    }
                }

                // Inline add-event capsule (only shown when user taps +)
                Rectangle {
                    visible: root.showAddEvent || agendaInput.activeFocus
                    Layout.fillWidth: true
                    Layout.preferredHeight: 24
                    radius: 8
                    color: Qt.rgba(1, 1, 1, 0.08)
                    MouseArea { anchors.fill: parent; cursorShape: Qt.IBeamCursor; onClicked: agendaInput.forceActiveFocus() }
                    Item {
                        anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8
                        clip: true
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: agendaInput.text.length === 0
                            text: "14:30 Event…"
                            color: Qt.rgba(1, 1, 1, 0.36)
                            font.family: "SF Pro Text"; font.pixelSize: 10
                        }
                        TextInput {
                            id: agendaInput
                            anchors.fill: parent
                            verticalAlignment: TextInput.AlignVCenter
                            color: "#FFFFFF"
                            selectionColor: Qt.rgba(1, 0.27, 0.23, 0.4)
                            font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.Medium
                            Keys.onReturnPressed: {
                                root.addAgendaEvent(text);
                                text = "";
                                focus = false;
                                root.showAddEvent = false;
                            }
                            Keys.onEnterPressed: {
                                root.addAgendaEvent(text);
                                text = "";
                                focus = false;
                                root.showAddEvent = false;
                            }
                            Keys.onEscapePressed: {
                                text = "";
                                focus = false;
                                root.showAddEvent = false;
                            }
                        }
                    }
                }

                // Selected day's event pills (Droppy hollow-ring pill cards)
                ListView {
                    id: agendaList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 5
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.selectedDayEvents
                    delegate: Rectangle {
                        id: evRow
                        required property var modelData
                        required property int index
                        readonly property var ringPalette: ["#FF9F0A", "#FF453A", "#38BDF8", "#30D158"]
                        width: agendaList.width
                        height: 26
                        radius: 8
                        color: evH.hovered ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(1, 1, 1, 0.055)
                        Behavior on color { ColorAnimation { duration: 120 } }
                        HoverHandler { id: evH }
                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8
                            spacing: 7
                            Rectangle {
                                width: 11; height: 11; radius: 5.5
                                color: "transparent"
                                border.width: 2
                                border.color: evRow.ringPalette[evRow.index % evRow.ringPalette.length]
                            }
                            Text {
                                Layout.fillWidth: true
                                text: evRow.modelData.title || ""
                                color: "#FFFFFF"; elide: Text.ElideRight; maximumLineCount: 1
                                font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.DemiBold
                            }
                            Text {
                                visible: !evH.hovered && (evRow.modelData.time || "") !== ""
                                text: evRow.modelData.time || ""
                                color: Qt.rgba(1, 1, 1, 0.48)
                                font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.Medium
                                font.features: ({ "tnum": 1 })
                            }
                            Text {
                                visible: evH.hovered
                                text: "close"
                                font.family: "Material Symbols Rounded"; font.pixelSize: 13
                                color: evDelH.hovered ? "#FF453A" : Qt.rgba(1, 1, 1, 0.55)
                                HoverHandler { id: evDelH }
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: root.delAgendaEvent(evRow.modelData.id)
                                }
                            }
                        }
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: root.selectedDayEvents.length === 0 && !root.showAddEvent
                        text: "No events"
                        color: Qt.rgba(1, 1, 1, 0.28)
                        font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Medium
                    }
                }
            }

            // Right: Seamless Pure-Black Month Grid (Zero divider, Droppy proportions)
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 2
                    anchors.rightMargin: 4
                    anchors.topMargin: 6
                    anchors.bottomMargin: 6
                    spacing: 4

                    // Month Header Row (prev/next micro-buttons + bold red MON)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 5

                        // Prev month
                        Rectangle {
                            width: 19; height: 19; radius: 9.5
                            color: mPrevH.hovered ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.06)
                            Behavior on color { ColorAnimation { duration: 120 } }
                            HoverHandler { id: mPrevH }
                            Shape {
                                anchors.centerIn: parent; width: 9; height: 9
                                preferredRendererType: Shape.CurveRenderer; antialiasing: true
                                ShapePath {
                                    fillColor: "transparent"
                                    strokeColor: mPrevH.hovered ? "#FFFFFF" : "#8E8E93"
                                    strokeWidth: 1.5; capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                                    PathSvg { path: "M 6.0,1.8 L 3.0,4.5 L 6.0,7.2" }
                                }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.shiftMonth(-1) }
                        }

                        // Next month
                        Rectangle {
                            width: 19; height: 19; radius: 9.5
                            color: mNextH.hovered ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.06)
                            Behavior on color { ColorAnimation { duration: 120 } }
                            HoverHandler { id: mNextH }
                            Shape {
                                anchors.centerIn: parent; width: 9; height: 9
                                preferredRendererType: Shape.CurveRenderer; antialiasing: true
                                ShapePath {
                                    fillColor: "transparent"
                                    strokeColor: mNextH.hovered ? "#FFFFFF" : "#8E8E93"
                                    strokeWidth: 1.5; capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                                    PathSvg { path: "M 3.0,1.8 L 6.0,4.5 L 3.0,7.2" }
                                }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.shiftMonth(1) }
                        }

                        Item { Layout.fillWidth: true }

                        Item {
                            implicitWidth: monLblRow.implicitWidth
                            implicitHeight: monLblRow.implicitHeight
                            Row {
                                id: monLblRow
                                spacing: 5
                                Text {
                                    text: root.monthShort
                                    color: "#FF453A"
                                    font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Bold; font.letterSpacing: 0.6
                                }
                                Text {
                                    text: String(root.viewYear)
                                    color: "#636366"
                                    font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.DemiBold
                                    font.features: ({ "tnum": 1 })
                                }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.jumpToday() }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Repeater {
                            model: root.weekStartsSunday ? ["S", "M", "T", "W", "T", "F", "S"] : ["M", "T", "W", "T", "F", "S", "S"]
                            delegate: Text {
                                required property string modelData
                                required property int index
                                readonly property bool isWknd: root.weekStartsSunday ? (index === 0 || index === 6) : (index >= 5)
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                horizontalAlignment: Text.AlignHCenter
                                text: modelData
                                color: isWknd ? "#545458" : "#AEAEB2"
                                font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.Bold
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: { root.weekStartsSunday = !root.weekStartsSunday; root.buildMonth(); root.savePrefs(); }
                                }
                            }
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.NoButton
                            onWheel: wheel => {
                                if (wheel.angleDelta.y > 0) root.shiftMonth(-1);
                                else if (wheel.angleDelta.y < 0) root.shiftMonth(1);
                            }
                        }

                        GridLayout {
                            anchors.fill: parent
                            columns: 7
                            rowSpacing: 0
                            columnSpacing: 0

                            Repeater {
                                model: root.monthCells
                                delegate: Item {
                                    required property var modelData
                                    readonly property bool isSel: modelData.key === root.selectedKey
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: 1
                                    Layout.fillHeight: true

                                    Rectangle {
                                        visible: modelData.inMonth
                                        anchors.centerIn: parent
                                        width: 22; height: 22; radius: 11
                                        color: modelData.isToday
                                            ? "#FF453A"
                                            : (isSel ? Qt.rgba(1, 1, 1, 0.16) : (dH.hovered ? Qt.rgba(1, 1, 1, 0.08) : "transparent"))
                                        HoverHandler { id: dH }
                                        Text {
                                            anchors.centerIn: parent
                                            text: String(modelData.num)
                                            color: modelData.isToday ? "#FFFFFF" : (modelData.isWeekend ? "#636366" : "#F5F5F7")
                                            font.family: "SF Pro Text"; font.pixelSize: 11
                                            font.weight: Font.Bold
                                            font.features: ({ "tnum": 1 })
                                        }
                                        Rectangle {
                                            visible: Boolean(root.agendaDays[modelData.key])
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            anchors.bottom: parent.bottom
                                            anchors.bottomMargin: 1
                                            width: 3; height: 3; radius: 1.5
                                            color: modelData.isToday ? "#FFFFFF" : "#FF9F0A"
                                        }
                                    }

                                    MouseArea {
                                        enabled: modelData.inMonth
                                        visible: enabled
                                        anchors.fill: parent; cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: {
                                            var picked = new Date(modelData.y, modelData.m, modelData.num);
                                            root.selectDateObj(picked);
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // ============================================================
        // VIEW 2: UNIFIED WEATHER (Clean Minimal Layout directly on Notch Canvas)
        // ============================================================
        Item {
            visible: root.rightMode === "weather"
            Layout.fillWidth: true
            Layout.fillHeight: true

            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                anchors.topMargin: 6
                anchors.bottomMargin: 6
                spacing: 6

                // TOP: Left [City ↗ + Ultra-Light 10°C]  |  Right [3D Icon + Condition + H/L]
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Column {
                        Layout.alignment: Qt.AlignVCenter
                        spacing: -4

                        Row {
                            spacing: 4
                            Text {
                                text: root.weatherCity
                                color: "#FFFFFF"
                                font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.Bold
                            }
                            Shape {
                                width: 10; height: 10
                                anchors.verticalCenter: parent.verticalCenter
                                preferredRendererType: Shape.CurveRenderer
                                antialiasing: true
                                ShapePath {
                                    fillColor: "#FFFFFF"; strokeColor: "transparent"
                                    PathSvg { path: "M 1.0,4.8 L 9.0,1.2 L 5.4,9.2 L 4.6,5.6 Z" }
                                }
                            }
                        }

                        Text {
                            text: root.fmtTemp(root.weatherTempC) + (root.weatherTempC !== -999 ? (root.useFahrenheit ? "F" : "C") : "")
                            color: "#FFFFFF"
                            font.family: "SF Pro Display"
                            font.pixelSize: 42
                            font.weight: Font.ExtraLight
                            font.letterSpacing: -1.6
                            font.features: ({ "tnum": 1 })
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: { root.useFahrenheit = !root.useFahrenheit; root.savePrefs(); }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    Row {
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 10

                        Image {
                            width: 44; height: 44
                            anchors.verticalCenter: parent.verticalCenter
                            fillMode: Image.PreserveAspectFit
                            source: Qt.resolvedUrl("../assets/weather/" + root.weatherSvg + ".png")
                            sourceSize: Qt.size(128, 128)
                            mipmap: true; smooth: true
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.refreshWeather(true) }
                        }

                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Text {
                                anchors.right: parent.right
                                text: root.weatherDesc
                                color: "#FFFFFF"
                                font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.DemiBold
                            }

                            Text {
                                anchors.right: parent.right
                                visible: root.weatherForecast.length > 0
                                text: root.weatherForecast.length > 0
                                    ? ("H:" + root.fmtTemp(root.weatherForecast[0].maxC) + "  L:" + root.fmtTemp(root.weatherForecast[0].minC))
                                    : ""
                                color: Qt.rgba(1, 1, 1, 0.72)
                                font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.DemiBold
                                font.features: ({ "tnum": 1 })
                            }
                        }
                    }
                }

                // BOTTOM: Clean 6-Hour or 5-Day Forecast Strip (click strip to toggle Hourly <-> 5 Days)
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    // Hourly 6 slots
                    RowLayout {
                        visible: root.weatherTab === "hourly"
                        anchors.fill: parent
                        spacing: 2

                        Repeater {
                            model: root.weatherHourlySlots
                            delegate: Column {
                                required property var modelData
                                required property int index
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                spacing: 4

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: String(modelData.lbl || "").replace(/h$/, "")
                                    color: index === 0 ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.58)
                                    font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                                    font.features: ({ "tnum": 1 })
                                }

                                Image {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 26; height: 26
                                    fillMode: Image.PreserveAspectFit
                                    source: Qt.resolvedUrl("../assets/weather/" + (modelData.svg || "clear-day") + ".png")
                                    sourceSize: Qt.size(96, 96)
                                    mipmap: true; smooth: true
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: root.fmtTemp(modelData.tempC)
                                    color: "#FFFFFF"
                                    font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.Bold
                                    font.features: ({ "tnum": 1 })
                                }
                            }
                        }
                    }

                    // 5-Day slots
                    RowLayout {
                        visible: root.weatherTab === "daily"
                        anchors.fill: parent
                        spacing: 4

                        Repeater {
                            model: root.weatherForecast
                            delegate: Column {
                                required property var modelData
                                required property int index
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                spacing: 4

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: modelData.day
                                    color: index === 0 ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.58)
                                    font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                                }

                                Image {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 26; height: 26
                                    fillMode: Image.PreserveAspectFit
                                    source: Qt.resolvedUrl("../assets/weather/" + (modelData.svg || "clear-day") + ".png")
                                    sourceSize: Qt.size(96, 96)
                                    mipmap: true; smooth: true
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: root.fmtTemp(modelData.minC) + " / " + root.fmtTemp(modelData.maxC)
                                    color: "#FFFFFF"
                                    font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Bold
                                    font.features: ({ "tnum": 1 })
                                }
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.weatherTab = (root.weatherTab === "hourly" ? "daily" : "hourly")
                    }
                }
            }
        }

        // ============================================================
        // VIEW 3: ULTRA-CLEAN LIQUID GLASS SYSTEM CONTROLS
        // ============================================================
        ColumnLayout {
            visible: root.rightMode === "system"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            Item { Layout.fillHeight: true }

            // Row 1: Seamless Borderless Liquid Glass Telemetry Pill
            WaterGlass {
                Layout.fillWidth: true
                height: 40
                radius: 15
                borderless: true
                baseAlpha: 0.045
                hoverAlpha: 0.075

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    spacing: 0

                    // 1. CPU
                    Item {
                        id: cpuCell
                        Layout.fillWidth: true; Layout.fillHeight: true
                        readonly property int t: Number(root.sysData.cpuTemp || 0)
                        Row {
                            anchors.centerIn: parent; spacing: 6
                            Shape {
                                width: 15; height: 15; anchors.verticalCenter: parent.verticalCenter
                                preferredRendererType: Shape.CurveRenderer; antialiasing: true
                                ShapePath {
                                    fillColor: "transparent"
                                    strokeColor: cpuCell.t >= 85 ? "#FF453A" : "#F2F2F7"
                                    strokeWidth: 1.5; capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                                    PathSvg { path: "M 4.7 3.3 L 10.3 3.3 Q 11.7 3.3 11.7 4.7 L 11.7 10.3 Q 11.7 11.7 10.3 11.7 L 4.7 11.7 Q 3.3 11.7 3.3 10.3 L 3.3 4.7 Q 3.3 3.3 4.7 3.3 Z M 5.8 5.8 L 9.2 5.8 L 9.2 9.2 L 5.8 9.2 Z M 5.6 1.4 L 5.6 3.1 M 9.4 1.4 L 9.4 3.1 M 5.6 11.9 L 5.6 13.6 M 9.4 11.9 L 9.4 13.6 M 1.4 5.6 L 3.1 5.6 M 1.4 9.4 L 3.1 9.4 M 11.9 5.6 L 13.6 5.6 M 11.9 9.4 L 13.6 9.4" }
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: cpuCell.t + "°"
                                color: cpuCell.t >= 85 ? "#FF453A" : "#FFFFFF"
                                font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.DemiBold; font.features: ({ "tnum": 1 })
                            }
                        }
                    }

                    Rectangle { width: 1; height: 14; color: Qt.rgba(1, 1, 1, 0.08); Layout.alignment: Qt.AlignVCenter }

                    // 2. RAM
                    Item {
                        id: ramCell
                        Layout.fillWidth: true; Layout.fillHeight: true
                        readonly property int rp: Number(root.sysData.ramPct || 0)
                        Row {
                            anchors.centerIn: parent; spacing: 6
                            Shape {
                                width: 15; height: 15; anchors.verticalCenter: parent.verticalCenter
                                preferredRendererType: Shape.CurveRenderer; antialiasing: true
                                ShapePath {
                                    fillColor: "transparent"
                                    strokeColor: ramCell.rp >= 88 ? "#FF9F0A" : "#F2F2F7"
                                    strokeWidth: 1.5; capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                                    PathSvg { path: "M 2.3 3.8 L 12.7 3.8 Q 13.6 3.8 13.6 4.7 L 13.6 9.4 Q 13.6 10.3 12.7 10.3 L 2.3 10.3 Q 1.4 10.3 1.4 9.4 L 1.4 4.7 Q 1.4 3.8 2.3 3.8 Z M 4.5 6.0 L 4.5 8.1 M 7.5 6.0 L 7.5 8.1 M 10.5 6.0 L 10.5 8.1 M 4.2 10.6 L 4.2 12.6 M 7.5 10.6 L 7.5 12.6 M 10.8 10.6 L 10.8 12.6" }
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: (root.sysData.ramUsedGb || 0) + "G"
                                color: ramCell.rp >= 88 ? "#FF9F0A" : "#FFFFFF"
                                font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.DemiBold; font.features: ({ "tnum": 1 })
                            }
                        }
                    }

                    Rectangle { width: 1; height: 14; color: Qt.rgba(1, 1, 1, 0.08); Layout.alignment: Qt.AlignVCenter }

                    // 3. SSD
                    Item {
                        id: diskCell
                        Layout.fillWidth: true; Layout.fillHeight: true
                        readonly property int dp: Number(root.sysData.diskPct || 0)
                        Row {
                            anchors.centerIn: parent; spacing: 6
                            Shape {
                                width: 15; height: 15; anchors.verticalCenter: parent.verticalCenter
                                preferredRendererType: Shape.CurveRenderer; antialiasing: true
                                ShapePath {
                                    fillColor: "transparent"
                                    strokeColor: diskCell.dp >= 92 ? "#FF453A" : "#F2F2F7"
                                    strokeWidth: 1.5; capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                                    PathSvg { path: "M 3.0 3.8 L 12.0 3.8 Q 13.1 3.8 13.3 4.9 L 13.6 9.8 Q 13.6 11.2 12.2 11.2 L 2.8 11.2 Q 1.4 11.2 1.4 9.8 L 1.7 4.9 Q 1.9 3.8 3.0 3.8 Z M 1.7 8.4 L 13.3 8.4 M 10.8 9.8 L 11.2 9.8" }
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: diskCell.dp + "%"
                                color: diskCell.dp >= 92 ? "#FF453A" : "#FFFFFF"
                                font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.DemiBold; font.features: ({ "tnum": 1 })
                            }
                        }
                    }

                    Rectangle { width: 1; height: 14; color: Qt.rgba(1, 1, 1, 0.08); Layout.alignment: Qt.AlignVCenter }

                    // 4. Battery (Crisp Pure White)
                    Item {
                        id: batCell
                        Layout.fillWidth: true; Layout.fillHeight: true
                        readonly property int bp: Number(root.sysData.batPct) >= 0 ? Number(root.sysData.batPct) : 100
                        readonly property bool ac: Boolean(root.sysData.batAc)
                        readonly property color bCol: bp <= 15 && !ac ? "#FF453A" : "#FFFFFF"
                        Row {
                            anchors.centerIn: parent; spacing: 6
                            Item {
                                width: 23; height: 12; anchors.verticalCenter: parent.verticalCenter
                                Rectangle {
                                    x: 0; y: 0; width: 20; height: 12; radius: 3
                                    color: "transparent"
                                    border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.88)
                                    Rectangle {
                                        x: 2; y: 2; height: 8; radius: 1.5
                                        width: Math.max(3, Math.round(16 * Math.max(0, Math.min(1, batCell.bp / 100.0))))
                                        color: batCell.bCol
                                        Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                                    }
                                    Shape {
                                        visible: batCell.ac
                                        width: 10; height: 10; anchors.centerIn: parent
                                        preferredRendererType: Shape.CurveRenderer; antialiasing: true
                                        ShapePath {
                                            fillColor: "#141418"; strokeColor: "transparent"
                                            PathSvg { path: "M 6.0 0.8 L 2.2 5.4 L 5.0 5.4 L 3.9 9.2 L 7.8 4.6 L 5.0 4.6 Z" }
                                        }
                                    }
                                }
                                Rectangle { x: 21; y: 4; width: 2; height: 4; radius: 1; color: Qt.rgba(1, 1, 1, 0.82) }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: batCell.bp + "%"
                                color: batCell.bp <= 15 && !batCell.ac ? "#FF453A" : "#FFFFFF"
                                font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.DemiBold; font.features: ({ "tnum": 1 })
                            }
                        }
                    }
                }
            }

            // Row 2: Sleek Borderless Liquid Glass Sliders (matching MusicPage scrubber style)
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                // Volume Slider Card
                WaterGlass {
                    id: volSlider
                    readonly property real ratio: root.sysVolMuted ? 0.0 : (root.sysVolPct / 100.0)
                    Layout.fillWidth: true
                    height: 30
                    radius: 15
                    borderless: true
                    hovered: volHover.hovered
                    baseAlpha: 0.045
                    hoverAlpha: 0.09
                    HoverHandler { id: volHover }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8

                        Item {
                            width: 16; height: 16; Layout.alignment: Qt.AlignVCenter
                            Shape {
                                anchors.centerIn: parent; width: 15; height: 15
                                preferredRendererType: Shape.CurveRenderer; antialiasing: true
                                ShapePath {
                                    fillColor: root.sysVolMuted ? Qt.rgba(1, 1, 1, 0.45) : "#F5F5F7"
                                    strokeColor: "transparent"
                                    PathSvg { path: "M 2.0 5.5 L 4.4 5.5 L 7.6 3.0 L 7.6 12.0 L 4.4 9.5 L 2.0 9.5 Q 1.3 9.5 1.3 8.8 L 1.3 6.2 Q 1.3 5.5 2.0 5.5 Z" }
                                }
                                ShapePath {
                                    fillColor: "transparent"
                                    strokeColor: root.sysVolMuted ? "#FF453A" : "#F5F5F7"
                                    strokeWidth: 1.45; capStyle: ShapePath.RoundCap
                                    PathSvg {
                                        path: root.sysVolMuted
                                            ? "M 9.8 5.2 L 13.4 9.8 M 13.4 5.2 L 9.8 9.8"
                                            : (root.sysVolPct >= 45
                                                ? "M 9.6 5.3 Q 11.2 7.5 9.6 9.7 M 11.6 3.7 Q 13.9 7.5 11.6 11.3"
                                                : "M 9.6 5.3 Q 11.2 7.5 9.6 9.7")
                                    }
                                }
                            }
                            MouseArea {
                                anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor
                                onClicked: root.toggleMute()
                            }
                        }

                        Item {
                            id: volTrack
                            Layout.fillWidth: true; height: 18
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width
                                height: volHover.hovered || volMa.pressed ? 8 : 7
                                radius: height / 2
                                color: Qt.rgba(1, 1, 1, 0.14)
                                Behavior on height { NumberAnimation { duration: 100 } }
                                Rectangle {
                                    visible: volSlider.ratio > 0
                                    height: parent.height; radius: height / 2
                                    width: Math.max(height, parent.width * volSlider.ratio)
                                    color: volHover.hovered || volMa.pressed ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.78)
                                    Behavior on width { enabled: !volMa.pressed; NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
                                    Behavior on color { ColorAnimation { duration: 100 } }
                                }
                            }
                            MouseArea {
                                id: volMa
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                function setFromX(mx) { root.applyVol((mx / Math.max(1, volTrack.width)) * 100); }
                                onPressed: mouse => setFromX(mouse.x)
                                onPositionChanged: mouse => { if (pressed) setFromX(mouse.x); }
                            }
                        }

                        Text {
                            text: root.sysVolMuted ? "Mute" : (root.sysVolPct + "%")
                            color: Qt.rgba(1, 1, 1, 0.72)
                            font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.DemiBold; font.features: ({ "tnum": 1 })
                            Layout.preferredWidth: 30; horizontalAlignment: Text.AlignRight
                        }
                    }
                }

                // Brightness Slider Card
                WaterGlass {
                    id: briSlider
                    readonly property real ratio: root.sysBriPct / 100.0
                    Layout.fillWidth: true
                    height: 30
                    radius: 15
                    borderless: true
                    hovered: briHover.hovered
                    baseAlpha: 0.045
                    hoverAlpha: 0.09
                    HoverHandler { id: briHover }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8

                        Item {
                            width: 16; height: 16; Layout.alignment: Qt.AlignVCenter
                            Shape {
                                anchors.centerIn: parent; width: 15; height: 15
                                preferredRendererType: Shape.CurveRenderer; antialiasing: true
                                ShapePath {
                                    fillColor: "#F5F5F7"; strokeColor: "transparent"
                                    PathSvg { path: "M 7.5 4.7 A 2.8 2.8 0 1 0 7.5 10.3 A 2.8 2.8 0 1 0 7.5 4.7 Z" }
                                }
                                ShapePath {
                                    fillColor: "transparent"; strokeColor: "#F5F5F7"
                                    strokeWidth: 1.45; capStyle: ShapePath.RoundCap
                                    PathSvg { path: "M 7.5 1.5 L 7.5 3.0 M 7.5 12.0 L 7.5 13.5 M 1.5 7.5 L 3.0 7.5 M 12.0 7.5 L 13.5 7.5 M 3.3 3.3 L 4.3 4.3 M 10.7 10.7 L 11.7 11.7 M 11.7 3.3 L 10.7 4.3 M 4.3 10.7 L 3.3 11.7" }
                                }
                            }
                        }

                        Item {
                            id: briTrack
                            Layout.fillWidth: true; height: 18
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width
                                height: briHover.hovered || briMa.pressed ? 8 : 7
                                radius: height / 2
                                color: Qt.rgba(1, 1, 1, 0.14)
                                Behavior on height { NumberAnimation { duration: 100 } }
                                Rectangle {
                                    height: parent.height; radius: height / 2
                                    width: Math.max(height, parent.width * briSlider.ratio)
                                    color: briHover.hovered || briMa.pressed ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.78)
                                    Behavior on width { enabled: !briMa.pressed; NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
                                    Behavior on color { ColorAnimation { duration: 100 } }
                                }
                            }
                            MouseArea {
                                id: briMa
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                function setFromX(mx) { root.applyBri((mx / Math.max(1, briTrack.width)) * 100); }
                                onPressed: mouse => setFromX(mouse.x)
                                onPositionChanged: mouse => { if (pressed) setFromX(mouse.x); }
                            }
                        }

                        Text {
                            text: root.sysBriPct + "%"
                            color: Qt.rgba(1, 1, 1, 0.72)
                            font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.DemiBold; font.features: ({ "tnum": 1 })
                            Layout.preferredWidth: 30; horizontalAlignment: Text.AlignRight
                        }
                    }
                }
            }

            // Row 3: Borderless Liquid Glass Segmented Power + Fan + Wake
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                WaterGlass {
                    visible: root.sysAwAvail
                    Layout.fillWidth: true
                    height: 28; radius: 14
                    borderless: true; baseAlpha: 0.045; hoverAlpha: 0.065

                    RowLayout {
                        anchors.fill: parent; anchors.margins: 2; spacing: 2
                        Repeater {
                            model: [
                                { id: "quiet", label: "Quiet" },
                                { id: "balanced", label: "Balanced" },
                                { id: "performance", label: "Perf" }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool sel: root.sysThermal === modelData.id
                                Layout.fillWidth: true; Layout.fillHeight: true; radius: 12
                                color: sel ? Qt.rgba(1, 1, 1, 0.16) : (segP.hovered ? Qt.rgba(1, 1, 1, 0.07) : "transparent")
                                Behavior on color { ColorAnimation { duration: 140 } }
                                HoverHandler { id: segP }
                                Text {
                                    anchors.centerIn: parent; text: modelData.label
                                    color: sel ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.56)
                                    font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: sel ? Font.DemiBold : Font.Medium
                                }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.setThermal(modelData.id) }
                            }
                        }
                    }
                }

                WaterGlass {
                    id: fanPill
                    visible: root.sysAwAvail
                    readonly property bool boosted: root.sysFan === "boost"
                    Layout.preferredWidth: 82; height: 28; radius: 14
                    borderless: true; active: boosted; hovered: fanH.hovered
                    baseAlpha: 0.045; hoverAlpha: 0.10; activeAlpha: 0.16
                    HoverHandler { id: fanH }
                    Row {
                        anchors.centerIn: parent; spacing: 6
                        Item {
                            width: 13; height: 13; anchors.verticalCenter: parent.verticalCenter
                            Repeater {
                                model: [0, 120, 240]
                                delegate: Shape {
                                    required property int modelData
                                    anchors.fill: parent; rotation: modelData; transformOrigin: Item.Center
                                    preferredRendererType: Shape.CurveRenderer; antialiasing: true
                                    ShapePath {
                                        fillColor: fanPill.boosted ? "#64D2FF" : "#F2F2F7"; strokeColor: "transparent"
                                        PathSvg { path: "M 6.5 6.0 C 5.2 4.6 4.4 2.4 5.9 1.4 C 7.4 0.5 9.1 2.0 8.5 3.9 C 8.1 5.0 7.3 5.6 6.5 6.0 Z" }
                                    }
                                }
                            }
                            Rectangle { anchors.centerIn: parent; width: 3; height: 3; radius: 1.5; color: fanPill.boosted ? "#64D2FF" : "#FFFFFF" }
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: fanPill.boosted ? "Boost" : "Auto"
                            color: fanPill.boosted ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.82)
                            font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                        }
                    }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleFan() }
                }
            }

            Item { Layout.fillHeight: true }
        }

        // ============================================================
        // VIEW 5: FULL-WIDTH APPLE MIRROR (Webcam Peek)
        // ============================================================
        ClippingRectangle {
            visible: root.rightMode === "mirror"
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: 16
            color: Qt.rgba(1, 1, 1, 0.03)

            VideoOutput {
                id: mirrorOut
                anchors.fill: parent
                fillMode: VideoOutput.PreserveAspectCrop
                transform: Scale { xScale: -1; origin.x: mirrorOut.width / 2 }
            }

            Rectangle {
                anchors.top: parent.top; anchors.right: parent.right; anchors.margins: 8
                height: 20; width: 46; radius: 10
                color: Qt.rgba(0, 0, 0, 0.55)
                Row {
                    anchors.centerIn: parent; spacing: 4
                    Rectangle { width: 6; height: 6; radius: 3; color: "#30D158"; anchors.verticalCenter: parent.verticalCenter }
                    Text { text: "LIVE"; color: "#ffffff"; font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.Bold }
                }
            }
        }
    }
}
