pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick
import qs

// Antigravity (agy) usage: Gemini + Claude/GPT 5h session & weekly limits via remote cache or `agy usage --json`.
Singleton {
    id: root

    readonly property bool enabled: Config.modules.agyUsage
    property bool ready: false
    property var data: ({})
    property real lastUpdate: 0

    readonly property var limits: data.limits ?? ({})
    readonly property bool limitsOk: limits.ok === true
    readonly property var gemini: limits.gemini ?? ({})
    readonly property var models3p: limits.models_3p ?? ({})

    readonly property string fetchedAt: typeof limits.fetched_at === "string" ? limits.fetched_at : ""
    readonly property real fetchedAtMs: {
        if (typeof limits.fetched_at === "number") return limits.fetched_at * 1000;
        if (fetchedAt !== "") {
            const t = new Date(fetchedAt).getTime();
            if (!isNaN(t)) return t;
        }
        return 0;
    }
    readonly property bool isStale: Boolean(limits.stale) || (limitsOk && fetchedAtMs > 0 && (root.now - fetchedAtMs) > 900000)

    readonly property real geminiSessionPct: gemini.session?.pct ?? 0
    readonly property real geminiWeeklyPct: gemini.weekly?.pct ?? 0
    readonly property string geminiSessionReset: gemini.session?.resets_at ?? ""
    readonly property string geminiWeeklyReset: gemini.weekly?.resets_at ?? ""

    readonly property real thirdPartySessionPct: models3p.session?.pct ?? 0
    readonly property real thirdPartyWeeklyPct: models3p.weekly?.pct ?? 0
    readonly property string thirdPartySessionReset: models3p.session?.resets_at ?? ""
    readonly property string thirdPartyWeeklyReset: models3p.weekly?.resets_at ?? ""

    readonly property string activeModel: data.model ?? ""
    readonly property int runningLocal: data.running_local ?? 0
    readonly property int runningRemote: data.running_remote ?? 0
    readonly property int running: data.running ?? (runningLocal + runningRemote)
    readonly property var heavySessions: Array.isArray(data.heavy_sessions) ? data.heavy_sessions : []
    readonly property string error: limits.error ?? (typeof limits.stale === "string" ? limits.stale : "")

    // Ticks every 30s while LeftPocket is open so reset countdowns stay fresh
    property bool watching: false
    property real now: Date.now()
    onWatchingChanged: if (watching) now = Date.now()

    function refresh() {
        if (!enabled || proc.running) return;
        proc.running = true;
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
        if (sameDay) return Qt.formatDateTime(t, "h:mm AP").replace(":00", "");
        // Weekly windows sit days out; round to nearest hour to match ClaudeTile's "Sun 2 PM" rhythm
        const rounded = new Date(t.getTime() + 1800000);
        rounded.setMinutes(0, 0, 0);
        return Qt.formatDateTime(rounded, "ddd h AP");
    }

    function projectedPct(pct, iso, windowHours) {
        if (!iso || pct <= 0) return 0;
        const end = new Date(iso).getTime();
        const span = windowHours * 3600000;
        const elapsed = root.now - (end - span);
        if (elapsed <= 60000) return pct;
        return pct * span / elapsed;
    }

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

    // Headline pace tracks whichever 5h pool is burning hotter (or the selected model's pool when idle)
    function headlinePace() {
        if (!limitsOk) return "";
        const gProj = geminiSessionPct >= 100 ? 1e6 : projectedPct(geminiSessionPct, geminiSessionReset, 5);
        const cProj = thirdPartySessionPct >= 100 ? 1e6 : projectedPct(thirdPartySessionPct, thirdPartySessionReset, 5);
        const prefer3p = /claude|gpt/i.test(activeModel);
        const use3p = cProj > gProj || (cProj === gProj && prefer3p && thirdPartySessionReset !== "");
        const raw = use3p
            ? pace(thirdPartySessionPct, thirdPartySessionReset, 5)
            : pace(geminiSessionPct, geminiSessionReset, 5);
        return raw;
    }

    // Seed immediately from disk cache (<15ms) so shell reloads don't flash dashes while `agy` runs
    Process {
        id: seedProc
        command: ["python3", Quickshell.shellPath("scripts/agy/agy_usage.py"), "--cached"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.length === 0 || root.ready) return;
                try {
                    const parsed = JSON.parse(text);
                    if (parsed.limits?.ok) {
                        root.data = parsed;
                        root.ready = true;
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: proc
        command: ["python3", Quickshell.shellPath("scripts/agy/agy_usage.py")]
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.length === 0) return;
                try {
                    root.data = JSON.parse(text);
                    root.ready = true;
                    root.lastUpdate = Date.now();
                } catch (e) {
                    console.error("[AgyUsage] " + e.message);
                }
            }
        }
    }

    Component.onCompleted: if (root.enabled) seedProc.running = true

    Timer {
        running: root.enabled && !BarState.perfMode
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
