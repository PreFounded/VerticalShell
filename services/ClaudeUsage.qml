pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick
import qs

// Claude usage: 5h session + weekly limits (Anthropic usage API) and local transcript stats.
Singleton {
    id: root

    readonly property bool enabled: Config.modules.claudeUsage
    property bool ready: false
    property var data: ({})
    property real lastUpdate: 0

    readonly property var limits: data.limits ?? ({})
    readonly property var local: data.local ?? null
    readonly property bool limitsOk: limits.ok === true
    readonly property real sessionPct: limits.session?.pct ?? 0
    readonly property real weeklyPct: limits.weekly?.pct ?? 0
    readonly property string sessionReset: limits.session?.resets_at ?? ""
    readonly property string weeklyReset: limits.weekly?.resets_at ?? ""
    readonly property string plan: limits.plan ?? ""
    readonly property int running: data.running ?? 0
    readonly property string error: limits.error ?? limits.stale ?? ""

    // Ticks every 30s while LeftPocket is open so "resets in" labels stay fresh
    property bool watching: false
    property real now: Date.now()
    onWatchingChanged: if (watching) now = Date.now()

    function refresh() {
        if (!enabled || proc.running) return;
        proc.running = true;
    }

    function fmtTokens(n) {
        if (n === undefined || n === null) return "–";
        if (n >= 1e9) return (n / 1e9).toFixed(1) + "B";
        if (n >= 1e6) return (n / 1e6).toFixed(n >= 1e7 ? 0 : 1) + "M";
        if (n >= 1e3) return (n / 1e3).toFixed(n >= 1e4 ? 0 : 1) + "K";
        return String(n);
    }

    function untilText(iso) {
        if (!iso) return "";
        const ms = new Date(iso).getTime() - root.now;
        if (ms <= 0) return "now";
        const m = Math.round(ms / 60000);
        if (m < 60) return m + "m";
        const h = Math.floor(m / 60);
        if (h < 24) return h + "h " + (m % 60) + "m";
        const d = Math.floor(h / 24);
        return d + "d " + (h % 24) + "h";
    }

    function resetClock(iso) {
        if (!iso) return "";
        const t = new Date(iso);
        const sameDay = t.toDateString() === new Date(root.now).toDateString();
        return Qt.formatDateTime(t, sameDay ? "h:mm AP" : "ddd h:mm AP");
    }

    // Projection based on how far through the window we are
    function pace(pct, iso, windowHours) {
        if (!iso) return "";
        if (pct >= 100) return "Limit reached";
        const end = new Date(iso).getTime();
        const span = windowHours * 3600000;
        const elapsed = root.now - (end - span);
        if (elapsed <= 60000 || pct <= 0) return "Fresh window";
        const projected = pct * span / elapsed;
        if (projected > 100) {
            const msTo100 = elapsed * (100 / pct) - elapsed;
            const m = Math.max(1, Math.round(msTo100 / 60000));
            return "At this pace, maxed in " + (m < 60 ? m + "m" : Math.floor(m / 60) + "h " + (m % 60) + "m");
        }
        return "On pace for ~" + Math.round(projected) + "% by reset";
    }

    Process {
        id: proc
        command: ["python3", Quickshell.shellPath("scripts/claude/claude_usage.py")]
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.length === 0) return;
                try {
                    root.data = JSON.parse(text);
                    root.ready = true;
                    root.lastUpdate = Date.now();
                } catch (e) {
                    console.error("[ClaudeUsage] " + e.message);
                }
            }
        }
    }

    // Staggered warm boot seed (hits api.json cache in ~30ms so first LeftPocket open shows real data immediately)
    Timer {
        running: root.enabled && !BarState.perfMode
        repeat: false
        interval: 2000
        onTriggered: root.refresh()
    }

    Timer {
        running: root.enabled && !BarState.perfMode   // paused when disabled or under fullscreen apps
        repeat: true
        interval: root.watching ? 60000 : 900000
        onTriggered: root.refresh()
    }

    Timer {
        running: root.enabled && root.watching && !BarState.perfMode
        repeat: true
        interval: 30000
        onTriggered: root.now = Date.now()
    }
}
