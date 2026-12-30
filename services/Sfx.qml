pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick

// UI sounds for the whole shell: short quiet WAVs in sfx/ (made by a stdlib Python generator,
// 16-bit mono 44.1 kHz, peak about -18 dBFS), played with `pw-play --volume 0.6`.
//   Sfx.play("bubble_fill")            fire and forget; never blocks, never throws
//   Sfx.play("blink", "eyes")          tagged with a group ...
//   Sfx.stop("eyes")                   ... so a group can be cut off (eye break Skip)
// The same sound within 120 ms is dropped (fast repeated clicks stay snappy, not a machine gun).
// If pw-play is missing or fails, the process just ends: silence, no error in the UI.
Singleton {
    id: root

    property bool enabled: true
    readonly property string dir: Quickshell.shellPath("sfx")
    readonly property int minGapMs: 120

    property var _last: ({})
    property var _live: []

    function play(name, group) {
        if (!root.enabled || !name) return;
        if (root._live.length >= root.nbMaxLive) return;
        const now = Date.now();
        if (now - (root._last[name] ?? 0) < root.minGapMs) return;
        root._last[name] = now;
        try {
            const p = player.createObject(root, {
                command: ["pw-play", "--volume", "0.6", root.dir + "/" + name + ".wav"],
                group: group ?? ""
            });
            if (!p) return;
            root._live.push(p);
            p.running = true;
        } catch (e) {
            // a sound is never worth an error
        }
    }

    // Notebook thocks: Sfx.nb("nb_pen_down", 4) picks nb_pen_down_1..4 at random (never the same
    // twice in a row) with a little volume jitter. Own throttle per category (default 45 ms; the
    // 120 ms same-name rule above does not apply), a cap on live processes so a burst can never
    // pile up, and silent in focus mode (Notifs.dnd). Callers gate on the book being visible and
    // interactive. opts: { vol (default 0.8), gap ms, cat, group (default "nb"; Sfx.stop(group) cuts
    // it: the book uses "nbopen" / "nbclose" so an interrupted launch or close never stacks) }
    readonly property int nbMaxLive: 8
    property var _nbLast: ({})
    property var _nbPick: ({})
    function nb(base, variants, opts) {
        if (!root.enabled || Notifs.dnd || !base) return;
        const o = opts ?? {};
        const cat = o.cat ?? base;
        const now = Date.now();
        if (now - (root._nbLast[cat] ?? 0) < (o.gap ?? 45)) return;
        if (root._live.length >= root.nbMaxLive) return;
        root._nbLast[cat] = now;
        let name = base;
        const n = variants ?? 1;
        if (n > 1) {
            let k = 1 + Math.floor(Math.random() * n);
            if (k === root._nbPick[base]) k = (k % n) + 1;
            root._nbPick[base] = k;
            name = base + "_" + k;
        }
        const v = (o.vol ?? 0.8) * (0.88 + Math.random() * 0.24);
        try {
            const p = player.createObject(root, {
                command: ["pw-play", "--volume", v.toFixed(3), root.dir + "/" + name + ".wav"],
                group: o.group ?? "nb"
            });
            if (!p) return;
            root._live.push(p);
            p.running = true;
        } catch (e) {
            // a sound is never worth an error
        }
    }

    function stop(group) {
        for (const p of root._live.slice()) {
            try {
                if (!group || p.group === group) p.running = false;
            } catch (e) {}
        }
    }

    function _done(p) {
        if (!p || p._cleaned) return;
        p._cleaned = true;
        root._live = root._live.filter(x => x !== p);
        p.destroy();
    }

    Component {
        id: player
        Process {
            id: proc
            property string group: ""
            property bool started: false
            property bool _cleaned: false
            onRunningChanged: {
                if (running) proc.started = true;
                else if (proc.started) root._done(proc);
            }
            // failed to start (pw-play missing): running never turns true (Process has no default
            // property, so the guard timer hangs off a property)
            property Timer guard: Timer {
                interval: 3000
                running: true
                onTriggered: if (!proc.running) root._done(proc)
            }
            // hard kill timeout for hung pw-play (e.g. stalled PipeWire sink)
            property Timer killGuard: Timer {
                interval: 8000
                running: true
                onTriggered: {
                    if (proc.running) proc.running = false;
                    else root._done(proc);
                }
            }
        }
    }
}
