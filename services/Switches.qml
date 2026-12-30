pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import qs
import "wsdial.js" as Recency

// Where you were on the main monitor, for wsdial/WsDial.qml, and a log to learn from later.
// Suggestion: the most recently used other workspace. Leaving a workspace moves it to the front,
// unless it was only passed through (under passMs and not picked from the panel).
// Log: ~/.local/share/verticalshell/wsdial/events-YYYY-MM.jsonl, one JSON object per line, v = 1, mode 600.
//   e "focus"  every change of workspace or app in front: from, to, addr, dwellMs, awayMs, via
//   e "panel"  every panel opening, cancelled ones too (written by WsDial)
//   both carry context() below. App keys and ids only: never titles, message text or typed text.
Singleton {
    id: root

    readonly property string dir: Quickshell.env("HOME") + "/.local/share/verticalshell/wsdial"
    readonly property int passMs: 250

    readonly property string mainScreen: BarState.mainScreens[0] ?? ""
    readonly property int mainWs: mainWorkspace()
    property var recent: []         // workspace ids, most recently left first
    property var seen: ({})         // ws -> when it was last left, ms
    property int _ws: 0             // the workspace recent/seen are up to date with
    property real _since: 0         // when it was entered; 0 = before the shell started
    property bool _picked: false    // entered from the panel
    property var cur: null          // {ws, app, addr, t} last logged place
    property string _addr: ""       // focused window, from the event stream
    property var _via: null         // {ws, kind, at} while a jump from the panel is landing
    property real _at: 0            // time of the first event not yet logged
    property int _retries: 0
    property real _awayFrom: 0      // focus went to another monitor at
    property real _awayMs: 0

    // window -> app key. Browsers and terminals are split by what they are showing, from a fixed
    // list, so WhatsApp in a tab or Claude in a terminal are their own "app".
    readonly property var sites: ["whatsapp", "youtube", "gmail", "github", "claude", "chatgpt", "instagram", "discord"]
    function appKey(t) {
        if (!t) return "";
        const cls = String(t.wayland?.appId || t.lastIpcObject?.class || "");
        const title = String(t.title ?? "");
        if (/^(kitty|foot|alacritty|org\.wezfurlong\.wezterm|com\.mitchellh\.ghostty)$/i.test(cls)) {
            if (/claude|^[\u25d0-\u25d3\u2722-\u273f\u2800-\u28ff] /i.test(title)) return cls + ":claude";
            if (/codex/i.test(title)) return cls + ":codex";
            if (/opencode|^OC \|/i.test(title)) return cls + ":opencode";
            return cls;
        }
        if (/^(zen|zen-browser|firefox|librewolf|chromium|google-chrome|brave-browser|vivaldi-stable)$/i.test(cls)) {
            const low = title.toLowerCase();
            const hit = sites.find(s => low.includes(s));
            return hit ? cls + ":" + hit : cls;
        }
        return cls;
    }

    // Quickshell leaves workspace unset for a window opened on a workspace it had not seen yet, so
    // fall back to what Hyprland last reported (refreshed on every new or moved window, below)
    function windowsOn(ws) {
        return Hyprland.toplevels.values.filter(t => (t.workspace?.id ?? t.lastIpcObject?.workspace?.id) === ws);
    }
    function appsOn(ws) {
        return windowsOn(ws).map(t => appKey(t)).filter((a, i, all) => a !== "" && all.indexOf(a) === i);
    }
    function mainMonitor() { return Hyprland.monitors.values.find(x => x.name === mainScreen) ?? null; }
    function mainWorkspace() { return mainMonitor()?.activeWorkspace?.id ?? 0; }
    function _norm(a) { return String(a ?? "").replace(/^0x/, ""); }

    // the window in front on workspace ws: null if it is empty, undefined if it cannot be told yet
    function frontWindow(ws) {
        const here = windowsOn(ws);
        if (here.length === 0) return null;
        return here.find(x => _norm(x.address) === _addr) ?? (here.length === 1 ? here[0] : undefined);
    }

    // ------------------------------------------------------------ recency
    // ranked workspace ids for "where next", excluding the current one
    function recommend(ids) { return Recency.order(recent, ids, mainWorkspace()); }
    function secondsSince(ws) { return seen[ws] ? Math.round((Date.now() - seen[ws]) / 1000) : null; }

    // the panel calls this as it jumps
    function jumped(ws, kind) { _via = { ws: ws, kind: kind, at: Date.now() }; }

    function moved() {
        const ws = mainWs, now = Date.now();
        if (ws <= 0 || ws === _ws) return;
        if (_ws > 0) {
            if (_picked || _since === 0 || now - _since >= passMs) recent = Recency.visit(recent, _ws);
            seen[_ws] = now;
            _since = now;
        }
        _picked = _via !== null && _via.ws === ws && now - _via.at < 1500;
        _ws = ws;
        remember();
    }
    onMainWsChanged: { moved(); changed(); }

    // carried over a hot reload; after a restart Hyprland's focus history fills in (seeding, below)
    function remember() { keep.state = JSON.stringify({ recent: recent, seen: seen, ws: _ws, since: _since }); }
    function restore() {
        let s = null;
        try { s = JSON.parse(keep.state); } catch (e) { return; }
        recent = Recency.merge(s.recent, recent);
        seen = s.seen;
        if (_ws <= 0) { _ws = s.ws; _since = s.since; moved(); }
        else if (s.ws === _ws) _since = s.since;
        else recent = Recency.visit(recent, s.ws);
    }
    PersistentProperties {
        id: keep
        reloadableId: "verticalshell-wsdial-recency"
        property string state: ""
        onReloaded: root.restore()
    }
    Process {
        id: seeding
        running: Config.modules.wsdial
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try { root.recent = Recency.merge(root.recent, Recency.fromClients(JSON.parse(text))); } catch (e) {}
            }
        }
    }

    // ------------------------------------------------------------ context
    property var _notif: null       // {app, t} of the latest notification
    property var _agents: []        // Agents.waiting as last seen
    property var _answered: []      // {address, at}: focusing an agent's terminal clears it before we log
    property real _idleFrom: 0
    property real _idleTo: 0

    IdleMonitor {
        id: idle
        timeout: 30
        respectInhibitors: false
        onIsIdleChanged: {
            if (isIdle) root._idleFrom = Date.now() - timeout * 1000;
            else root._idleTo = Date.now();
        }
    }
    Connections {
        target: Notifs
        function onListChanged() {
            const w = Notifs.list[0];
            if (w && w.time > (root._notif?.t ?? 0)) root._notif = { app: w.appName, t: w.time };
        }
    }
    Connections {
        target: Agents
        function onWaitingChanged() {
            const now = Date.now();
            const gone = root._agents.filter(a => !Agents.waiting.includes(a)).map(a => ({ address: a.address, at: now }));
            root._answered = root._answered.filter(a => now - a.at < 1000).concat(gone);
            root._agents = Agents.waiting.slice();
        }
    }

    // what was going on at time t (ms): cheap, all of it already known to the shell
    function context(t) {
        const d = new Date(t);
        const waiting = Agents.waiting.concat(_answered.filter(a => t - a.at < 1000));
        const spaces = waiting.map(a => {
            const w = Hyprland.toplevels.values.find(x => _norm(x.address) === a.address);
            return w?.workspace?.id ?? w?.lastIpcObject?.workspace?.id ?? null;
        });
        const player = Music.sounding;
        return {
            h: d.getHours(), wd: d.getDay(),
            fs: mainMonitor()?.activeWorkspace?.hasFullscreen ?? false,
            // length of the pause that is on or just ended; 0 = no pause of 30 s or more
            idleMs: idle.isIdle ? t - _idleFrom : t - _idleTo < 3000 ? _idleTo - _idleFrom : 0,
            notif: _notif && t - _notif.t < 60000 ? { app: _notif.app, ageS: Math.max(0, Math.round((t - _notif.t) / 1000)) } : null,
            agent: waiting.length > 0 ? { n: waiting.length, ws: spaces } : null,
            media: player ? (player.identity || player.desktopEntry || "unknown") : null
        };
    }

    // ------------------------------------------------------------ log
    property var _queue: []
    property int _reviveMisses: 0
    readonly property var _reviveBackoff: [5000, 15000, 60000]
    function write(row) {
        if (!Config.modules.wsdial) return;
        const d = new Date(row.t);
        const month = d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0");
        if (_queue.length >= 500) _queue.shift();
        _queue.push(month + "\t" + JSON.stringify(row) + "\n");
        drain();
    }
    function drain() {
        if (!writer.running) return;
        for (const line of _queue) writer.write(line);
        _queue = [];
    }
    Process {
        id: writer
        running: Config.modules.wsdial
        stdinEnabled: true
        command: ["sh", Quickshell.shellPath("scripts/wsdial/write.sh"), root.dir]
        onStarted: {
            root._reviveMisses = 0;
            root.drain();
        }
        onExited: {
            if (!Config.modules.wsdial) return;
            const delay = root._reviveBackoff[Math.min(root._reviveMisses, root._reviveBackoff.length - 1)];
            root._reviveMisses += 1;
            revive.interval = delay;
            revive.restart();
        }
    }
    Timer { id: revive; interval: 5000; onTriggered: if (Config.modules.wsdial) writer.running = true }

    // Title updates only matter for terminals and browsers whose appKey depends on window title.
    function _isTitleTracked(addr) {
        if (!addr || addr !== _addr) return false;
        const win = Hyprland.toplevels.values.find(t => _norm(t.address) === addr);
        if (!win) return true;
        const cls = String(win.wayland?.appId || win.lastIpcObject?.class || "");
        return /^(kitty|foot|alacritty|org\.wezfurlong\.wezterm|com\.mitchellh\.ghostty|zen|zen-browser|firefox|librewolf|chromium|google-chrome|brave-browser|vivaldi-stable)$/i.test(cls);
    }

    // one row per change; events of one switch arrive together, so wait a moment for all of them
    function changed(delayMs) {
        if (!Config.modules.wsdial) return;
        if (_at === 0) _at = Date.now();
        const want = delayMs ?? 30;
        if (!settle.running || want <= settle.interval) {
            settle.interval = want;
            settle.restart();
        }
    }
    Timer { id: settle; interval: 30; onTriggered: root.log() }
    Timer {
        id: refreshToplevelsDebounce
        interval: 100
        repeat: false
        onTriggered: Hyprland.refreshToplevels()
    }
    function log() {
        const t = _at, ws = mainWorkspace();
        const focused = Hyprland.focusedMonitor?.name === mainScreen;
        if (!focused && _awayFrom === 0) _awayFrom = t;
        if (focused && _awayFrom > 0) { _awayMs += t - _awayFrom; _awayFrom = 0; }
        if (ws <= 0 || (!focused && cur?.ws === ws)) { _at = 0; return; }
        let win = frontWindow(ws);
        if (win === undefined) {
            if (_retries++ < 5) { settle.interval = 30; settle.restart(); return; }
            if (cur?.ws === ws) { _retries = 0; _at = 0; return; }
            win = null;
        }
        _retries = 0;
        _at = 0;
        const app = appKey(win);
        if (cur && cur.ws === ws && cur.app === app) return;
        const next = { ws: ws, app: app, addr: win ? _norm(win.address) : "", t: t };
        if (cur) {
            const panel = _via !== null && _via.ws === ws && t - _via.at < 1500;
            write(Object.assign({ v: 1, e: "focus", t: t, from: { ws: cur.ws, app: cur.app }, to: { ws: ws, app: app },
                                  addr: next.addr, dwellMs: cur.t > 0 ? t - cur.t : null, awayMs: _awayMs,
                                  via: panel ? "panel-" + _via.kind : "other" }, context(t)));
            if (panel) _via = null;
        } else {
            next.t = 0;     // there since before the shell started
        }
        _awayMs = 0;
        cur = next;
    }

    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (!Config.modules.wsdial) return;
            if (e.name === "openwindow" || e.name === "movewindowv2") {
                refreshToplevelsDebounce.restart();
                return;
            }
            if (e.name === "activewindowv2") {
                root._addr = root._norm(e.data);
                root.changed(30);
            } else if (e.name === "windowtitlev2") {
                const addr = root._norm(String(e.data).split(",")[0]);
                if (!root._isTitleTracked(addr)) return;
                root.changed(300);
            } else if (e.name === "workspacev2" || e.name === "focusedmonv2") {
                root.changed(30);
            }
        }
    }

    Component.onCompleted: {
        Hyprland.refreshToplevels();
        _addr = _norm(Hyprland.activeToplevel?.address);
        moved();
        changed();
    }

    IpcHandler {
        target: "switches"
        function status(): string {
            return JSON.stringify({ main: root.mainScreen, cur: root.cur, recent: root.recent,
                                    suggest: root.recommend(Hyprland.workspaces.values
                                        .filter(w => w.id > 0 && w.monitor?.name === root.mainScreen && root.windowsOn(w.id).length > 0)
                                        .map(w => w.id)),
                                    writing: writer.running, context: root.context(Date.now()) });
        }
    }
}
