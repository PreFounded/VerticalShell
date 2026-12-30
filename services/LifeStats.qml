pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick
import qs

// Optional habit tracker, todo API, and sleep cache integration (with local todos fallback).
Singleton {
    id: root

    readonly property bool enabled: Config.modules.lifeStats
    readonly property bool localTodos: !enabled && Config.modules.todos
    function _env() {
        const e = {};
        if (Config.homelab.lifeApiHost) e.LIFE_HOST = Config.homelab.lifeApiHost;
        if (Config.location.lat !== null && Config.location.lng !== null) {
            e.VERTICALSHELL_LAT = String(Config.location.lat);
            e.VERTICALSHELL_LNG = String(Config.location.lng);
        }
        return e;
    }

    property bool ready: false
    property var data: ({})
    property real lastUpdate: 0
    property bool watching: false
    property real _lastRefreshStartMs: 0

    readonly property var habits: data.habits ?? null
    readonly property var todos: data.todos ?? null
    readonly property var sleep: data.sleep ?? null
    readonly property var errors: data.errors ?? ({})
    readonly property bool habitsOk: habits !== null && (habits.total ?? 0) > 0

    readonly property var kept: ["done", "prayed", "masjid", "qada", "partial"]

    function statusColor(s) {
        switch (s) {
        case "done": case "prayed": case "masjid": return "#30D158";
        case "qada": return "#FF9F0A";
        case "partial": return "#64D2FF";
        case "missed": return "#FF453A";
        case "exempt": return Qt.rgba(1, 1, 1, 0.35);
        default: return Qt.rgba(1, 1, 1, 0.10);
        }
    }

    function sleepColor(score) {
        if (score === undefined || score === null) return Qt.rgba(1, 1, 1, 0.3);
        return score >= 80 ? "#30D158" : score >= 60 ? "#7D7AFF" : "#FF9F0A";
    }

    function refresh(force) {
        if (enabled) {
            if (proc.running) return;
            const now = Date.now();
            if (!force && now - _lastRefreshStartMs < 2000) return;
            _lastRefreshStartMs = now;
            proc.running = true;
            return;
        }
        if (localTodos && !localProc.running) {
            const now = Date.now();
            if (!force && now - _lastRefreshStartMs < 500) return;
            _lastRefreshStartMs = now;
            localProc.running = true;
        }
    }

    // Click cycles: prayers done > masjid > qada > missed > clear; others done > partial > missed > clear
    function nextStatus(h) {
        const cycle = h.prayer ? ["null", "done", "masjid", "qada", "missed"] : ["null", "done", "partial", "missed"];
        const i = cycle.indexOf(h.status);
        return cycle[(i + 1) % cycle.length];
    }

    property string lastError: ""

    function setHabit(h, status) {
        // Optimistic: patch local copy so the card reacts instantly
        const d = JSON.parse(JSON.stringify(root.data));
        const item = d.habits.list.find(x => x.id === h.id);
        if (item) {
            item.status = status;
            if (item.week.length) item.week[item.week.length - 1] = status;
            d.habits.kept = d.habits.list.filter(x => root.kept.includes(x.status)).length;
            d.habits.pct = Math.round(d.habits.kept * 100 / Math.max(1, d.habits.total));
            root.data = d;
        }
        runAction(["habit", h.id, status === "null" ? "clear" : status]);
    }

    function completeTodo(t) {
        const d = JSON.parse(JSON.stringify(root.data));
        d.todos.list = d.todos.list.filter(x => x.id !== t.id);
        d.todos.count = Math.max(0, d.todos.count - 1);
        root.data = d;
        const ids = (t.ids ?? [t.id]).map(String);
        if (localTodos) {
            const p = actionComp.createObject(root, {
                command: ["python3", Quickshell.shellPath("scripts/life/local_todos.py"), "complete"].concat(ids)
            });
            p.running = true;
            return;
        }
        runAction(["todo"].concat(ids));
    }

    function runAction(args) {
        if (!enabled) return;
        const p = actionComp.createObject(root, {
            command: ["python3", Quickshell.shellPath("scripts/life/life_action.py")].concat(args),
            environment: root._env()
        });
        p.running = true;
    }

    Component {
        id: actionComp
        Process {
            id: ap
            property string outText: ""
            property bool streamDone: false
            property bool exited: false
            property bool settled: false
            function finish() {
                if (settled) return;
                settled = true;
                guard.stop();
                try {
                    const r = JSON.parse(outText);
                    root.lastError = r.ok ? "" : (r.error ?? "action failed");
                } catch (e) {
                    root.lastError = "action failed";
                }
                root.refresh(true);
                ap.destroy();
            }
            stdout: StdioCollector {
                onStreamFinished: {
                    ap.outText = text;
                    ap.streamDone = true;
                    if (ap.exited) ap.finish();
                }
            }
            onExited: {
                ap.exited = true;
                if (ap.streamDone) ap.finish();
                else guard.restart();
            }
            property Timer guard: Timer {
                interval: 100
                onTriggered: ap.finish()
            }
        }
    }

    Process {
        id: proc
        environment: root._env()
        command: ["python3", Quickshell.shellPath("scripts/life/life_stats.py")]
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.length === 0) return;
                try {
                    root.data = JSON.parse(text);
                    root.ready = true;
                    root.lastUpdate = Date.now();
                } catch (e) {
                    console.error("[LifeStats] " + e.message);
                }
            }
        }
    }

    Process {
        id: localProc
        command: ["python3", Quickshell.shellPath("scripts/life/local_todos.py"), "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.length === 0) return;
                try {
                    const todos = JSON.parse(text);
                    const next = Object.assign({}, root.data);
                    next.todos = todos;
                    next.errors = Object.assign({}, next.errors ?? ({}));
                    delete next.errors.todos;
                    root.data = next;
                    root.ready = true;
                    root.lastUpdate = Date.now();
                } catch (e) {
                    console.error("[LifeStats:localTodos] " + e.message);
                }
            }
        }
    }

    // One staggered fetch at start even under a fullscreen app: the timer below is paused then,
    // and the day Board would otherwise show no sleep/habit tiles until the app closes.
    property bool _bootFetched: false
    Timer {
        interval: 1500
        running: (root.enabled || root.localTodos) && !root._bootFetched
        repeat: false
        onTriggered: {
            root._bootFetched = true;
            root.refresh(true);
        }
    }

    Timer {
        running: root.enabled && !BarState.perfMode   // paused when disabled or under fullscreen apps
        repeat: true
        interval: (root.watching || DayPlan.boardVisible) ? 120000 : 600000
        onTriggered: root.refresh()
    }
}
