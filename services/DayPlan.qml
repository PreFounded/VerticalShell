pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import qs

// Day structure: bridge between the UI (Board, Gate) and the tested Python CLI scripts/day/day.py.
// The CLI owns all rules. This singleton only polls `state`, patches optimistically, and runs actions.
//
// Safety rules (the gate must never trap the user):
//   - gateMode is "none" until a good snapshot arrived.
//   - a `state` reply with ok:false (the DISABLE failsafe only works on ok replies) means no gate.
//   - two failed polls in a row (empty output, bad JSON, crash) also mean no gate; the last good
//     snapshot is still exposed for display.
// The singleton is lazy: it starts polling when something first references it.
Singleton {
    id: root

    readonly property bool enabled: Config.modules.board || Config.modules.gate
    function _env() {
        const e = {};
        if (Config.homelab.lifeApiHost) e.LIFE_HOST = Config.homelab.lifeApiHost;
        if (Config.homelab.sshHost) e.VERTICALSHELL_LAB_SSH_HOST = Config.homelab.sshHost;
        return e;
    }

    // ---- snapshot state -------------------------------------------------------------------
    property var snap: null          // last good snapshot (snapshot object from `day.py state`), null until ready
    property bool ready: false       // true once a good snapshot has arrived
    property string lastError: ""    // last CLI failure; a good state clears a state error, a good action clears any
    property bool errorFromState: false
    property string lastWarning: ""  // `warning` from the last good state reply (non-fatal)
    property bool stateOk: false     // false when the latest state reply was ok:false
    property int failCount: 0        // consecutive failed state polls
    property real lastUpdate: 0

    // Set true by anything that needs a 15 s poll and a 1 s clock (nothing does by default).
    property bool fastPoll: false
    // Set true by the Board while it is on screen (nothing tiled over it): polls every 30 s instead of 60 s.
    // The 15 s rate is kept for a live gate or a snoozed/praying prayer (see pollInterval).
    property bool boardVisible: false
    // Wall clock in ms. Ticks every second ONLY while fastPoll or a prayer is praying/snoozed, and is
    // refreshed on every snapshot, so idle cost stays near zero. Use secondsUntil() for countdowns.
    property real nowMs: Date.now()

    // ---- derived, read-only (Task 7 reads these) -------------------------------------------
    readonly property string phase: snap?.phase ?? "free"
    readonly property string phaseLabel: snap?.phaseLabel ?? ""
    readonly property var progress: snap?.progress ?? ({ "done": 0, "total": 0 })
    readonly property var items: snap?.items ?? []
    readonly property int moreCount: snap?.moreCount ?? 0
    // Todos are phase-independent: their own section in the snapshot, never part of `items` or progress.
    readonly property var todoBlock: snap?.todoBlock ?? ({ "items": [], "count": 0, "doneCount": 0 })
    readonly property var todoItems: todoBlock.items ?? []
    // whole-day habits from the tracker: kept over the habits it lists (exempt left out); total 0 = unknown
    readonly property var habitsToday: snap?.habitsToday ?? ({ "kept": 0, "total": 0 })
    readonly property var prayers: snap?.prayers ?? []
    readonly property var nextPrayer: snap?.nextPrayer ?? null
    readonly property var wake: snap?.wake ?? null
    readonly property bool restdayOn: snap?.restday ?? false   // function restday() owns the plain name
    readonly property var errors: snap?.errors ?? ({})
    readonly property bool gateTrusted: ready && stateOk && failCount < 2
    // The dawn fails open: once Space was pressed today the dawn never holds the screen again, even when the
    // `wake` call failed (then the morning gate, with its bypass, stands in for it).
    property string dawnPassedDay: ""
    readonly property string rawGateMode: gateTrusted ? (snap?.gate?.mode ?? "none") : "none"
    readonly property string gateMode: rawGateMode === "dawn" && dawnPassedDay !== "" && dawnPassedDay === (snap?.day ?? "")
        ? (snap?.phase === "morning" ? "morning" : "none") : rawGateMode
    readonly property string gateReason: gateTrusted ? (snap?.gate?.reason ?? "") : ""
    // engine self-check: morning list open after fajr but the gate is off (should not happen)
    readonly property bool gateMissing: gateTrusted ? (snap?.gateMissing ?? false) : false
    // morning bypasses left today (each is a 5-minute laptop window; the list stays open)
    readonly property int morningBypassesLeft: snap?.morningBypassesLeft ?? 0
    readonly property var bypassUntil: snap?.gate?.bypassUntil ?? null

    readonly property bool prayerTiming: prayers.some(p => p.status === "praying" || p.status === "snoozed")
    readonly property bool needsClock: fastPoll || prayerTiming || gateMode === "dawn"
    // 15 s while a gate is up, a prayer is snoozed/praying or fastPoll is set; 30 s while the board is on
    // screen; else 60 s. Each poll spawns python and reads the tracker, so the idle rate stays low.
    readonly property int pollInterval: (fastPoll || gateMode !== "none" || prayerTiming) ? 15000
                                        : boardVisible ? 30000 : 60000

    // Whole seconds from nowMs until an ISO timestamp (never negative). Reads nowMs, so bindings update.
    function secondsUntil(iso) {
        const t = Date.parse(iso ?? "");
        return isNaN(t) ? 0 : Math.max(0, Math.ceil((t - root.nowMs) / 1000));
    }

    // ---- actions -----------------------------------------------------------------------------
    function refresh() {
        if (!enabled) return;
        if (stateProc.running) {
            root.refreshPending = true;   // re-poll as soon as the running one ends
            return;
        }
        root.stateGen = root.gen;
        root.stateStartMs = Date.now();
        stateProc.running = true;
    }

    function tick(id) {
        root.patch(s => {
            const it = (s.items ?? []).find(x => x.id === id);
            if (it && !it.done) {
                it.done = true;
                if (s.progress) s.progress.done = Math.min(s.progress.total, s.progress.done + 1);
            }
        });
        root.runAction(["tick", String(id)]);
    }

    // Complete a todo from the board. The CLI completes it through life_action and, only when the backend
    // confirms, records it so the row stays on the board as a done row for the rest of the day. The patch is
    // optimistic; a failed call is rolled back by the refresh in actionDone. `tid` has no "todo:" prefix.
    function todoDone(tid, title) {
        root.patch(s => {
            const it = (s.todoBlock?.items ?? []).find(x => x.id === "todo:" + tid);
            if (it && !it.done) it.done = true;
        });
        root.runAction(["todo-done", String(tid), String(title ?? "")]);
    }

    // Undo a completed todo: reopen it in the todo backend and drop its done row. Available all day, not a toast.
    function todoUndo(tid, title) {
        root.patch(s => {
            const it = (s.todoBlock?.items ?? []).find(x => x.id === "todo:" + tid);
            if (it && it.done) it.done = false;
        });
        root.runAction(["todo-undo", String(tid), String(title ?? "")]);
    }

    function untick(id) {
        root.patch(s => {
            const it = (s.items ?? []).find(x => x.id === id);
            if (it && it.done) {
                it.done = false;
                if (s.progress) s.progress.done = Math.max(0, s.progress.done - 1);
            }
        });
        root.runAction(["untick", String(id)]);
    }

    function snooze(prayer, what) {
        root.patch(s => {
            const p = root.findPrayer(s, prayer);
            if (p) {
                p.snoozesLeft = Math.max(0, p.snoozesLeft - 1);
                p.status = "snoozed";
                p.snoozeOffered = false;
                p.snoozeUntil = new Date(Date.now() + 15 * 60000).toISOString();
            }
        });
        root.runAction(["snooze", String(prayer), String(what)]);
    }

    function praying(prayer) {
        root.patch(s => {
            const p = root.findPrayer(s, prayer);
            if (p) {
                p.status = "praying";
                p.snoozeOffered = false;
                p.snoozeUntil = null;   // [praying] during a snooze ends the snooze
                // Same as the engine: a running praying timer keeps the gate up (mode prayer).
                s.gate = { "mode": "prayer", "reason": p.name + " prayer: praying", "bypassUntil": null };
            }
        });
        root.runAction(["praying", String(prayer)]);
    }

    function prayed(prayer, status) {
        // No optimistic patch: it would make the Gate's prayer disappear for the ~0.3 s the CLI needs, and the
        // action row with it. The row stays until the reply (actionDone refreshes the snapshot).
        root.runAction(["prayed", String(prayer), String(status ?? "prayed")]);
    }

    function bypass(scope, reason) {
        root.patch(s => {
            s.gate = { "mode": "none", "reason": "", "bypassUntil": s.gate?.bypassUntil ?? null };
            const m = /^prayer:(.+)$/i.exec(String(scope));
            const p = m ? root.findPrayer(s, m[1]) : null;
            if (p) p.status = "bypassed";
        });
        root.runAction(["bypass", String(scope), String(reason)]);
    }

    // The Space press on the dawn. `done(ok, wakeResult)` gets the CLI's tree numbers (outcome, run, total,
    // best, freezes, freezeUsed, vigour, history) or null on failure. The dawn is passed for today either way.
    function wakePress(done) {
        root.dawnPassedDay = root.snap?.day ?? root.engineDay();
        root.runAction(["wake"], (ok, reply) => {
            if (done) done(ok, ok ? (reply?.wake ?? null) : null);
        });
    }

    function restday(on, reason) {
        const mode = (on === true || String(on).toLowerCase() === "on") ? "on" : "off";
        root.runAction(["restday", mode, String(reason ?? "")]);
    }

    // ---- internals ----------------------------------------------------------------------------
    property int gen: 0               // bumped when an action starts; polls from an older gen are discarded
    property int stateGen: 0
    property real stateStartMs: 0
    property bool refreshPending: false
    property int actionsInFlight: 0
    property real lastActionMs: 0
    property bool restartSent: false  // gate-restart: once per process start
    property string activityDay: ""   // engine day (03:00 rollover) for which `activity` was last confirmed
    property bool activityInFlight: false

    // The engine's logical day: days roll over at 03:00 local time, so a night session past
    // midnight still belongs to the previous day. Same rule as day_core.day_key.
    function engineDay() {
        return Qt.formatDate(new Date(Date.now() - 3 * 3600 * 1000), "yyyy-MM-dd");
    }

    function findPrayer(s, name) {
        const n = String(name).toLowerCase();
        return (s.prayers ?? []).find(p => p.name.toLowerCase() === n) ?? null;
    }

    // Deep-copy the snapshot, let fn mutate the copy, publish it. No-op without a snapshot.
    function patch(fn) {
        if (root.snap === null) return;
        const s = JSON.parse(JSON.stringify(root.snap));
        try {
            fn(s);
        } catch (e) {
            console.error("[DayPlan] patch failed: " + e.message);
            return;
        }
        root.snap = s;
    }

    // `done` (optional) is called with (ok, reply): ok is true when the CLI replied ok:true; reply is the parsed JSON or null.
    function runAction(args, done) {
        if (!enabled) { if (done) done(false, null); return; }
        root.gen += 1;
        root.actionsInFlight += 1;
        root.lastActionMs = Date.now();
        actionComp.createObject(root, {
            command: ["python3", Quickshell.shellPath("scripts/day/day.py")].concat(args),
            environment: root._env(),
            done: done ?? null,
            running: true
        });
    }

    function actionDone(ok, error) {
        root.actionsInFlight = Math.max(0, root.actionsInFlight - 1);
        root.lastError = ok ? "" : error;   // survives the refresh below so the UI can show a rejected action
        root.errorFromState = false;
        root.refresh();   // refresh from the CLI after every action; this also rolls back failed patches
    }

    function stateFailed(msg) {
        root.failCount += 1;
        root.lastError = msg;
        root.errorFromState = true;
    }

    // Parse one `state` reply. Exposed as a function so the logic is one place.
    function applyState(text) {
        if (!text || text.trim().length === 0) {
            root.stateFailed("state: empty output");
            return;
        }
        let r;
        try {
            r = JSON.parse(text.trim().split("\n").pop());
        } catch (e) {
            root.stateFailed("state: invalid JSON");
            return;
        }
        if (!r || r.ok !== true) {
            // ok:false: keep the last snapshot for display, but never trust its gate (failsafe).
            root.stateOk = false;
            root.stateFailed((r && r.error) ? String(r.error) : "state failed");
            return;
        }
        if (!r.snapshot || typeof r.snapshot !== "object") {
            root.stateFailed("state: no snapshot");
            return;
        }
        root.snap = r.snapshot;
        root.stateOk = true;
        root.failCount = 0;
        if (root.errorFromState) root.lastError = "";
        root.lastWarning = r.warning ?? "";
        root.nowMs = Date.now();
        root.lastUpdate = root.nowMs;
        const first = !root.ready;
        root.ready = true;
        if (first && !root.restartSent) {
            // once per process start, and only when a gate was actually up as the shell came back
            root.restartSent = true;
            if ((root.snap.gate?.mode ?? "none") !== "none") root.runAction(["gate-restart"]);
        }
    }

    // `activity` once per engine day. activityDay is set only after the CLI confirmed AND the activity counted
    // (changed:true, or the snapshot already has a wake time). The engine ignores activity before the wake
    // floor (changed:false), which stays unlatched so the next idle-to-active transition retries. A failed
    // call is retried the same way.
    function sendActivityOncePerDay() {
        const day = root.engineDay();
        if (root.activityDay === day || root.activityInFlight) return;
        root.activityInFlight = true;
        root.runAction(["activity"], (ok, reply) => {
            root.activityInFlight = false;
            if (ok && (reply?.changed === true || root.snap?.wake?.firstActivity)) root.activityDay = day;
        });
    }

    onFastPollChanged: if (fastPoll) root.refresh()
    onBoardVisibleChanged: if (boardVisible) root.refresh()

    Component {
        id: actionComp
        Process {
            id: ap
            property var done: null
            stdout: StdioCollector {
                onStreamFinished: {
                    let ok = false;
                    let error = "action failed";
                    let reply = null;
                    try {
                        const r = JSON.parse(text.trim().split("\n").pop());
                        reply = r;
                        ok = r.ok === true;
                        if (!ok) error = r.error ?? error;
                    } catch (e) {
                        error = "action: empty or invalid output";
                    }
                    root.actionDone(ok, error);
                    if (ap.done) ap.done(ok, reply);
                    ap.destroy();
                }
            }
        }
    }

    Process {
        id: stateProc
        environment: root._env()
        command: ["python3", Quickshell.shellPath("scripts/day/day.py"), "state"]
        stdout: StdioCollector {
            onStreamFinished: {
                const stale = root.stateGen !== root.gen
                    || (root.actionsInFlight > 0 && Date.now() - root.lastActionMs < 15000);
                if (stale) {
                    // An action started after this poll began: its result may predate the action.
                    root.refreshPending = true;
                } else {
                    root.applyState(text);
                }
                if (root.refreshPending && !stateProc.running) {
                    // running flips false right after the stream ends; defer one tick.
                    rePoll.restart();
                }
            }
        }
        onExited: (code, status) => {
            // QProcess::ExitStatus: 0 NormalExit, 1 CrashExit (the enum is not reachable as Process.X)
            if (status !== 0) root.stateFailed("state: process crashed");
            if (root.refreshPending) rePoll.restart();
        }
    }

    Timer {
        id: rePoll
        interval: 50
        onTriggered: {
            if (root.refreshPending && !stateProc.running) {
                root.refreshPending = false;
                root.refresh();
            }
        }
    }

    // Poll every pollInterval (15 s gate/prayer timing, 30 s board on screen, else 60 s). A tick while a poll
    // is still running is skipped, not queued: only actions and fastPoll/board changes ask for an immediate
    // re-poll. A hung poll (>45 s) is killed and retried.
    Timer {
        running: root.enabled
        repeat: true
        triggeredOnStart: true
        interval: root.pollInterval
        onTriggered: {
            if (stateProc.running) {
                if (Date.now() - root.stateStartMs <= 45000) return;
                stateProc.running = false;
                root.stateFailed("state: timed out");
            }
            root.refresh();
        }
    }

    // Re-poll right at the wake window's edges (dawn on at the floor, screen-on, deadline, the 10:00 miss) instead
    // of up to a poll interval late. Times come from the snapshot (fake clock aware); capped at 30 min a wait.
    Timer {
        id: wakeEdge
        repeat: false
        onTriggered: root.refresh()
    }
    function armWakeEdge() {
        const w = root.snap?.wake;
        const base = Date.parse(root.snap?.now ?? "");
        wakeEdge.stop();
        if (!w || isNaN(base)) return;
        let next = Infinity;
        for (const k of ["floorAt", "screenOnAt", "deadlineAt", "cutoffAt"]) {
            const t = Date.parse(w[k] ?? "");
            if (!isNaN(t) && t > base) next = Math.min(next, t - base);
        }
        if (next === Infinity) return;
        wakeEdge.interval = Math.min(next + 1500, 30 * 60000);
        wakeEdge.start();
    }
    onSnapChanged: armWakeEdge()

    // Local countdown clock, only while something on screen needs it.
    Timer {
        running: root.enabled && root.needsClock
        repeat: true
        interval: 1000
        onTriggered: root.nowMs = Date.now()
    }

    // 5 minutes without input. `idle-seen` is sent on BOTH edges: idle start and idle end (the moment he
    // sits down again, which is when the morning gate may engage; the engine compares it with fajr).
    // Idle end then also sends `activity`, at most once per engine day. The two run one after the other:
    // both rewrite state.json, so they must not overlap.
    IdleMonitor {
        timeout: 300
        enabled: root.enabled
        onIsIdleChanged: {
            if (!root.enabled) return;
            if (isIdle) root.runAction(["idle-seen"]);
            else root.runAction(["idle-seen"], () => root.sendActivityOncePerDay());
        }
    }
}
