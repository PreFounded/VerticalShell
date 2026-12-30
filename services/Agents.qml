pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// Tracks terminal coding-agent notifications (e.g. Claude Code via OSC 99) and matches them to
// their terminal window via `hyprctl clients -j`.
//   waiting = [{ w, address, label, time }]   cleared when dismissed, focused, or via focus()
//   arrived(entry) = a new agent started waiting (not emitted if its terminal is focused)
Singleton {
    id: root

    property var waiting: []
    readonly property int count: waiting.length
    readonly property var latest: waiting.length > 0 ? waiting[0] : null
    signal arrived(var entry)

    readonly property var stockBody: /^(claude is waiting|claude needs your|claude has finished|claude is done)/i
    readonly property var busyGlyph: /^[◐-◓⠀-⣿·✢✶✻✽]/

    function isClaude(w) {
        if (!w) return false;
        const who = `${w.appName} ${w.summary}`;
        const what = `${w.summary} ${w.body}`;
        return /claude/i.test(who) && /(waiting|permission|input|needs|attention)/i.test(what);
    }

    function norm(a) { return String(a ?? "").replace(/^0x/, "").toLowerCase() }

    // focus the agent's terminal and clear it (newest when no entry given)
    function focus(entry) {
        const e = entry ?? latest;
        if (!e) return;
        // kitty focuses its own window when its notification is activated; harmless elsewhere
        const act = (e.w?.actions ?? []).find(a => a.identifier === "default");
        if (act) act.invoke();
        if (e.address) Hyprland.dispatch(`hl.dsp.focus({ window = "address:0x${norm(e.address)}" })`);
        else if (!act && e.w) Notifs.focusApp(e.w);   // no matched window: newest window of that app
        resolve(e);
    }
    function resolve(e) {
        waiting = waiting.filter(x => x !== e);
        const w = e.w;
        // after the action fires the app may close it itself; only dismiss what's still there
        if (w) Qt.callLater(() => { if (Notifs.list.includes(w)) Notifs.dismiss(w) });
    }

    // ------------------------------------------------------------ intake
    property var seen: []
    property var queue: []
    Connections {
        target: Notifs
        function onListChanged() {
            const list = Notifs.list;
            // gone from the list (dismissed in the inbox, closed by the app) = no longer waiting
            const kept = root.waiting.filter(e => list.includes(e.w));
            if (kept.length !== root.waiting.length) root.waiting = kept;
            for (const w of list) {
                if (root.seen.includes(w)) continue;
                if (root.isClaude(w)) root.queue = [...root.queue, w];
            }
            root.seen = list.slice();
            root.drain();
        }
    }

    function drain() {
        if (resolver.running || queue.length === 0) return;
        resolver.pending = queue[0];
        resolver.outText = "";
        resolver.streamDone = false;
        resolver.exited = false;
        resolver.exitCode = -1;
        queue = queue.slice(1);
        resolver.running = true;
    }

    Process {
        id: resolver
        property var pending: null
        property string outText: ""
        property bool streamDone: false
        property bool exited: false
        property int exitCode: -1
        function finish() {
            guard.stop();
            const w = pending;
            pending = null;
            let clients = null;
            if (exitCode === 0 && outText.trim() !== "") {
                try {
                    const parsed = JSON.parse(outText);
                    if (Array.isArray(parsed)) clients = parsed;
                } catch (e) {}
            }
            if (w && clients && clients.length > 0) root.admit(w, clients);
            Qt.callLater(root.drain);
        }
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                resolver.outText = text;
                resolver.streamDone = true;
                if (resolver.exited) resolver.finish();
            }
        }
        onExited: code => {
            resolver.exitCode = code;
            resolver.exited = true;
            if (resolver.streamDone) resolver.finish();
            else guard.restart();
        }
        property Timer guard: Timer {
            interval: 100
            onTriggered: if (resolver.exited && resolver.pending) resolver.finish()
        }
    }

    function admit(w, clients) {
        if (!w || !Array.isArray(clients) || clients.length === 0 || !Notifs.list.includes(w)) return;
        const body = String(w.body ?? "").trim();
        const hint = body.length > 0 && !stockBody.test(body) ? body : "";
        const terms = clients.filter(c => /kitty|foot|alacritty|ghostty|wezterm|konsole/i.test(c.class ?? ""));
        let win = null;
        if (hint) win = clients.find(c => (c.title ?? "").toLowerCase().includes(hint.toLowerCase())) ?? null;
        if (!win) {
            const byRecent = (a, b) => a.focusHistoryID - b.focusHistoryID;
            const idle = terms.filter(c => !busyGlyph.test(c.title ?? "")).sort(byRecent);
            // an idle terminal you're not looking at is the likeliest one that just stopped
            win = idle.find(c => c.focusHistoryID !== 0) ?? idle[0] ?? null;
        }
        const title = String(win?.title ?? "").replace(/^\S{1,2}\s+/, "").trim();
        let label = hint || title || "terminal";
        if (label.length > 26) label = label.slice(0, 25) + "…";
        const e = { w: w, address: win ? norm(win.address) : "", label: label, time: Date.now() };
        // one entry per terminal: a newer notification replaces the older one
        const older = waiting.filter(x => e.address && x.address === e.address);
        waiting = [e, ...waiting.filter(x => !older.includes(x))];
        // already looking at it: nothing to tell
        if (e.address && e.address === norm(Hyprland.activeToplevel?.address)) { resolve(e); return; }
        arrived(e);
    }

    // focusing the terminal yourself counts as answering it
    Connections {
        target: Hyprland
        function onActiveToplevelChanged() {
            const a = root.norm(Hyprland.activeToplevel?.address);
            if (!a) return;
            const hit = root.waiting.filter(e => e.address === a);
            hit.forEach(e => root.resolve(e));
        }
    }

    Component.onCompleted: seen = Notifs.list.slice()
}
