pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import qs
import Quickshell
import Quickshell.Io

// Small system state the controls pocket needs that Quickshell has no service for:
// Wi-Fi (nmcli), backlight (brightnessctl), night light (hyprsunset, local sun schedule),
// and optional Atlas mode (input-leap-server user unit).
Singleton {
    id: root

    // set by the pocket while it's open: fast polls (recording, atlas) only run then
    property bool watching: false

    // ------------------------------------------------------------ Wi-Fi
    property bool wifiOn: false
    property string ssid: ""
    function setWifi(on) {
        wifiOn = on;
        Quickshell.execDetached(["nmcli", "radio", "wifi", on ? "on" : "off"]);
        wifiPoll.restart();
    }
    Process {
        id: wifiProc
        command: ["bash", "-c", "nmcli -t radio wifi; nmcli -t -f ACTIVE,SSID dev wifi 2>/dev/null | awk -F: '$1==\"yes\"{print $2; exit}'"]
        stdout: StdioCollector {
            onStreamFinished: {
                const l = text.trim().split("\n");
                root.wifiOn = l[0] === "enabled";
                root.ssid = root.wifiOn ? (l[1] ?? "").replace(/\\:/g, ":") : "";
            }
        }
    }
    Timer { id: wifiPoll; interval: 1500; onTriggered: wifiProc.running = true }

    // network list: [{ ssid, signal, secure, active, known }], strongest first, active on top
    property var networks: []
    property bool scanning: false
    // cached list first (instant), then a real rescan
    function scanWifi() {
        if (!wifiOn) { networks = []; return; }
        listProc.rescan = "no";
        listProc.running = true;
    }
    function connectWifi(net) {
        if (!net || net.active) return;
        Quickshell.execDetached(net.known ? ["nmcli", "con", "up", "id", net.ssid]
                                          : ["nmcli", "dev", "wifi", "connect", net.ssid]);
        connectPoll.restart();
    }
    Timer { id: connectPoll; interval: 4000; onTriggered: { wifiProc.running = true; root.scanWifi() } }
    // split an nmcli -t line on unescaped colons
    function splitTerse(line) {
        const out = [];
        let cur = "";
        for (let i = 0; i < line.length; i++) {
            const c = line[i];
            if (c === "\\" && i + 1 < line.length) { cur += line[++i]; continue; }
            if (c === ":") { out.push(cur); cur = ""; continue; }
            cur += c;
        }
        out.push(cur);
        return out;
    }
    Process {
        id: listProc
        property string rescan: "no"
        command: ["bash", "-c", `nmcli -t -f NAME,TYPE con show | awk -F: '$NF=="802-11-wireless"'; echo ---; nmcli -t -f IN-USE,SIGNAL,SECURITY,SSID dev wifi list --rescan ${rescan} 2>/dev/null`]
        onRunningChanged: root.scanning = running && rescan === "yes"
        stdout: StdioCollector {
            onStreamFinished: {
                const [knownPart, listPart] = text.split("---\n");
                const known = (knownPart ?? "").trim().split("\n").filter(l => l).map(l => {
                    const f = root.splitTerse(l);
                    return f.slice(0, -1).join(":");
                });
                const by = {};
                for (const l of (listPart ?? "").trim().split("\n")) {
                    if (!l) continue;
                    const f = root.splitTerse(l);
                    if (f.length < 4) continue;
                    const ssid = f.slice(3).join(":");
                    if (!ssid) continue;
                    const n = { ssid, signal: Number(f[1]) || 0, secure: f[2].length > 0 && f[2] !== "--",
                                active: f[0] === "*", known: known.includes(ssid) };
                    const o = by[ssid];
                    if (!o || n.active || (!o.active && n.signal > o.signal)) by[ssid] = n;
                }
                root.networks = Object.values(by).sort((a, b) => (b.active - a.active) || (b.known - a.known) || (b.signal - a.signal));
                if (listProc.rescan === "no") { listProc.rescan = "yes"; listProc.running = true; }
            }
        }
    }

    // ------------------------------------------------------------ backlight
    // Reuses Status.brightness (inotify-watched sysfs) instead of spawning brightnessctl -m.
    property real _optimisticBrightness: -1
    readonly property real brightness: _optimisticBrightness >= 0 ? _optimisticBrightness
        : (Status.brightness >= 0 ? Status.brightness : 1)
    Connections {
        target: Status
        function onBrightnessChanged() { root._optimisticBrightness = -1; }
    }
    function setBrightness(v) {
        const clamped = Math.max(0.01, Math.min(1, v));
        _optimisticBrightness = clamped;
        Quickshell.execDetached(["brightnessctl", "-q", "s", `${Math.round(clamped * 100)}%`]);
    }

    // ------------------------------------------------------------ night light
    // On from local sunset to sunrise when Config.location.{lat,lng} is configured
    // (SunCalc algorithm, no network). When location is unset, night light is manual-only.
    readonly property int nightTemp: 4300
    readonly property bool hasLocation: Config.location.lat !== null && Config.location.lng !== null
                                        && !isNaN(Number(Config.location.lat)) && !isNaN(Number(Config.location.lng))
    readonly property real lat: hasLocation ? Number(Config.location.lat) : 0
    readonly property real lng: hasLocation ? Number(Config.location.lng) : 0
    property bool nightOn: false            // what hyprsunset is doing (read back + optimistic)
    property bool nightAuto: false          // what the schedule says right now
    property date nextSunChange: new Date()
    property bool nightOverride: false
    property bool nightOverrideValue: false
    property real overrideUntil: 0
    readonly property bool nightWanted: nightOverride ? nightOverrideValue : nightAuto
    property bool _nightRead: false

    function setNight(on) {
        evalSchedule();
        if (!hasLocation) {
            nightOverride = true;
            nightOverrideValue = on;
            overrideUntil = Number.MAX_SAFE_INTEGER;
            applyNight(true);
            return;
        }
        if (on === nightAuto) {
            nightOverride = false;
        } else {
            nightOverride = true;
            nightOverrideValue = on;
            overrideUntil = nextSunChange.getTime();
        }
        applyNight(true);
    }
    function applyNight(force) {
        if (!_nightRead) return;
        const want = nightWanted;
        if (!force && want === nightOn) return;
        nightOn = want;
        Quickshell.execDetached(["bash", "-c", want
            ? `pgrep -x hyprsunset >/dev/null || (systemd-run --user --collect --quiet --property=Restart=no -- hyprsunset && sleep 0.4); hyprctl hyprsunset temperature ${nightTemp}`
            : "hyprctl hyprsunset identity"]);
    }

    function sunTimes(day) {
        const rad = Math.PI / 180, dayMs = 86400000, J1970 = 2440588, J2000 = 2451545, J0 = 0.0009;
        const e = rad * 23.4397;
        const d = day.valueOf() / dayMs - 0.5 + J1970 - J2000;
        const lw = rad * -lng, phi = rad * lat;
        const n = Math.round(d - J0 - lw / (2 * Math.PI));
        const approx = (ht) => J0 + (ht + lw) / (2 * Math.PI) + n;
        const ds = approx(0);
        const M = rad * (357.5291 + 0.98560028 * ds);
        const L = M + rad * (1.9148 * Math.sin(M) + 0.02 * Math.sin(2 * M) + 0.0003 * Math.sin(3 * M)) + rad * 102.9372 + Math.PI;
        const dec = Math.asin(Math.sin(L) * Math.sin(e));
        const transit = (a) => J2000 + a + 0.0053 * Math.sin(M) - 0.0069 * Math.sin(2 * L);
        const noon = transit(ds);
        const w = Math.acos((Math.sin(-0.833 * rad) - Math.sin(phi) * Math.sin(dec)) / (Math.cos(phi) * Math.cos(dec)));
        const set = transit(approx(w));
        const rise = noon - (set - noon);
        const toDate = (j) => new Date((j + 0.5 - J1970) * dayMs);
        return { rise: toDate(rise), set: toDate(set) };
    }
    function _armSunTimer() {
        sunTimer.stop();
        if (!hasLocation) return;
        const ms = nextSunChange.getTime() - Date.now() + 2000;
        sunTimer.interval = Math.max(5000, Math.min(3600000, isFinite(ms) ? ms : 3600000));
        sunTimer.start();
    }
    function evalSchedule() {
        if (!hasLocation) { nightAuto = false; sunTimer.stop(); return; }
        const now = new Date();
        const noon = new Date(now.getFullYear(), now.getMonth(), now.getDate(), 12);
        const today = sunTimes(noon);
        let next;
        if (now < today.rise) { nightAuto = true; next = today.rise; }
        else if (now < today.set) { nightAuto = false; next = today.set; }
        else {
            nightAuto = true;
            next = sunTimes(new Date(noon.getTime() + 86400000)).rise;
        }
        nextSunChange = next;
        if (nightOverride && now.getTime() >= overrideUntil) nightOverride = false;
        _armSunTimer();
    }
    onNightWantedChanged: applyNight(false)
    onHasLocationChanged: {
        if (!hasLocation) { nightAuto = false; sunTimer.stop(); }
        else evalSchedule();
    }
    Timer {
        id: sunTimer
        repeat: false
        onTriggered: root.evalSchedule()
    }
    Process {
        id: nightProc
        command: ["bash", "-c", "pgrep -x hyprsunset >/dev/null && hyprctl hyprsunset temperature 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                const v = Number(text.trim());
                root.nightOn = v > 0 && v < 6000;
                const first = !root._nightRead;
                root._nightRead = true;
                if (first) root.applyNight(false);   // bring hyprsunset in line with the schedule on start
            }
        }
    }

    // ------------------------------------------------------------ Atlas mode (optional)
    readonly property string atlasCmd: Config.expandPath(Config.commands.atlasToggle)
    readonly property bool atlasAvailable: atlasCmd !== ""
    property bool atlasOn: false
    function toggleAtlas() {
        if (!atlasAvailable) return;
        atlasOn = !atlasOn;
        Quickshell.execDetached([atlasCmd]);
        atlasPoll.restart();
    }
    Process {
        id: atlasProc
        command: ["systemctl", "--user", "is-active", "input-leap-server"]
        stdout: StdioCollector { onStreamFinished: root.atlasOn = text.trim() === "active" }
    }
    Timer { id: atlasPoll; interval: 1200; onTriggered: if (root.atlasAvailable) atlasProc.running = true }

    // Screen recording state lives in Status.qml / Capture.qml (single source of truth).
    Timer {
        interval: 3000; repeat: true; running: root.watching && root.atlasAvailable
        onTriggered: atlasProc.running = true
    }

    // everything refreshes when the pocket opens
    function refresh() {
        wifiProc.running = true;
        nightProc.running = true;
        if (atlasAvailable) atlasProc.running = true;
        Status.recCheckSoon();
        evalSchedule();
    }
    // At startup only check night light + sun schedule (staggered); Wi-Fi and Atlas wait for RightPocket.onOpened.
    Timer {
        id: startupNight
        interval: 1500
        running: true
        repeat: false
        onTriggered: {
            nightProc.running = true;
            root.evalSchedule();
        }
    }
}
