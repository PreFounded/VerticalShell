pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// VerticalShell's own screenshot + screen recorder (retires end4's regionSelector and record.sh).
// This singleton is the backend only; the overlay, pill and preview card live in capture/.
//
// Flow: open(mode) freezes every monitor (grim) -> `active` turns true and the overlay shows the
// frozen frames -> the overlay calls commit*() with a screen-local selection ->
//   shot: crop frozen frame, save to ~/Pictures/Screenshots, copy to clipboard, emit saved()
//   rec : optional countdown, then wl-screenrec / wf-recorder / gpu-screen-recorder on the
//         region; saved() fires when finalised (on-saved.sh -> `qs -c verticalshell ipc call capture saved`)
//
// Public API (stable, the UI reads/calls these):
//   active, mode ("shot"|"rec"), kind ("region"|"window"|"screen"), audio, busy
//   frozen    = { screenName: "file:///.../NAME.png" } valid while active
//   windows   = { screenName: [ {x, y, w, h, title, cls, addr} ] } screen-local logical px,
//               front-most first, only mapped windows on that screen's visible workspace
//   countdown = 3,2,1 while a recording is about to start, else 0
//   starting  = recorder launched, not yet detected (between countdown 0 and recording true)
//   recording / paused / recText = live recorder state (recording and recText come from Status)
//   lastPath, lastType ("shot"|"rec"), lastSerial (bumps on every saved capture)
//   open(mode), cancel(), setMode(m), setKind(k), toggleAudio()
//   commit(screenName, x, y, w, h)   selection in screen-local logical px
//   commitScreen(screenName)         whole screen
//   stopRecording(), togglePause(), cancelCountdown()
//   signal saved(path, type)
Singleton {
    id: root

    property bool active: false
    property string mode: "shot"
    property string kind: "region"
    property bool audio: true
    property bool busy: false
    property var frozen: ({})
    property var windows: ({})
    property int countdown: 0
    property int countdownFrom: 3         // seconds before a recording starts; 0 = immediately
    property bool paused: false
    readonly property bool recording: Status.recording
    readonly property string recText: Status.recText

    property string lastPath: ""
    property string lastType: ""
    property int lastSerial: 0
    signal saved(string path, string type)

    property var _monitors: []
    property string pointerScreen: ""     // screen under the cursor when the freeze ran (overlay starts here)
    property string _autoScreen: ""       // "focused" = commit the pointer's screen after freezing

    // logical box of a hyprctl monitor; 90/270 rotations swap width and height
    function _contains(m, x, y) {
        if (x === undefined || y === undefined) return false;
        const odd = m.transform % 2 === 1;
        const w = odd ? m.height : m.width, h = odd ? m.width : m.height;
        return x >= m.x && x < m.x + w && y >= m.y && y < m.y + h;
    }
    property var _pendingRec: null        // { geom } while counting down

    // true from the countdown's end until the recorder shows up (bridges the notch's countdown
    // pill into the rec pill without retracting in between); gives up after 4s
    property bool starting: false
    Binding { target: Status; property: "recStarting"; value: root.starting }
    Timer { id: startingTimeout; interval: 4000; onTriggered: root.starting = false }

    onRecordingChanged: { if (!recording) paused = false; else starting = false; }

    // ------------------------------------------------------------------ open / close
    function open(m) {
        if (m === "rec" && recording) { stopRecording(); return; }
        if (busy || countdown > 0) return;
        if (active) {
            if (m === mode) cancel(); else setMode(m);
            return;
        }
        mode = m;
        _autoScreen = "";
        freezer.running = true;
        busy = true;
    }
    // instant: freeze and commit the focused screen without showing the overlay (Print key)
    function shotScreen() {
        if (busy || active || countdown > 0) return;
        mode = "shot";
        kind = "screen";
        _autoScreen = "focused";
        freezer.running = true;
        busy = true;
    }
    function cancel() { active = false; }
    function setMode(m) { mode = m; }
    function setKind(k) { kind = k; }
    function toggleAudio() { audio = !audio; }

    // ------------------------------------------------------------------ commit
    function _screen(name) {
        for (const s of Quickshell.screens) if (s.name === name) return s;
        return null;
    }
    function commitScreen(name) {
        const s = _screen(name);
        if (s) commit(name, 0, 0, s.width, s.height);
    }
    function commit(name, x, y, w, h) {
        const s = _screen(name);
        if (!s || w < 2 || h < 2) { active = false; return; }
        x = Math.max(0, Math.round(x)); y = Math.max(0, Math.round(y));
        w = Math.min(Math.round(w), s.width - x); h = Math.min(Math.round(h), s.height - y);
        active = false;
        if (mode === "shot") {
            const full = (x === 0 && y === 0 && w === s.width && h === s.height);
            shooter.command = ["bash", Quickshell.shellDir + "/scripts/capture/shot.sh",
                (frozen[name] ?? "").replace("file://", ""), x, y, full ? 0 : w, full ? 0 : h, s.width];
            shooter.running = true;
        } else {
            // gsr wants global layout coordinates, rounded to even sizes (video encoders)
            const ew = w - (w % 2), eh = h - (h % 2);
            _pendingRec = { geom: `${ew}x${eh}+${s.x + x}+${s.y + y}` };
            if (countdownFrom > 0) {
                countdown = countdownFrom;
                tick.restart();
            } else {
                _startRec();
            }
        }
    }
    function _startRec() {
        if (!_pendingRec) return;
        starting = true;
        startingTimeout.restart();
        countdown = 0;
        Quickshell.execDetached(["bash", Quickshell.shellDir + "/scripts/capture/rec.sh",
            _pendingRec.geom, audio ? "1" : "0"]);
        _pendingRec = null;
        Status.recCheckSoon();
    }
    function cancelCountdown() { tick.stop(); countdown = 0; _pendingRec = null; }

    // ------------------------------------------------------------------ recorder control
    function stopRecording() {
        if (countdown > 0) { cancelCountdown(); return; }
        paused = false;
        Status.stopRecording();
    }
    function togglePause() {
        if (!recording || !Status.gsr) return;
        Quickshell.execDetached(["pkill", "-USR2", "-x", "gpu-screen-reco"]);
        paused = !paused;
    }

    Timer {
        id: tick
        interval: 1000; repeat: true
        onTriggered: {
            if (root.countdown > 1) root.countdown -= 1;
            else { stop(); root._startRec(); }
        }
    }

    // ------------------------------------------------------------------ processes
    Process {
        id: freezer
        command: ["bash", Quickshell.shellDir + "/scripts/capture/freeze.sh"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.busy = false;
                let j;
                try { j = JSON.parse(text); } catch (e) { console.warn("capture: freeze failed", e); return; }
                const frozen = {}, windows = {};
                for (const m of j.monitors) {
                    if (m.disabled) continue;
                    frozen[m.name] = "file://" + j.dir + "/" + m.name + ".png";
                    const ws = m.activeWorkspace?.id;
                    const list = j.clients.filter(c => c.mapped && !c.hidden && c.monitor === m.id
                            && c.workspace.id === ws && c.workspace.id > 0)
                        // floating windows sit above tiled ones, then most recently focused first
                        .sort((a, b) => (b.floating - a.floating) || (a.focusHistoryID - b.focusHistoryID))
                        .map(c => ({ x: c.at[0] - m.x, y: c.at[1] - m.y, w: c.size[0], h: c.size[1],
                                     title: c.title, cls: c.class, addr: c.address }));
                    windows[m.name] = list;
                }
                root._monitors = j.monitors;
                root.frozen = frozen;
                root.windows = windows;
                // where the pointer is, not Hyprland's focused monitor (those can differ)
                const c = j.cursor ?? {};
                const at = j.monitors.find(m => !m.disabled && root._contains(m, c.x, c.y));
                root.pointerScreen = (at ?? j.monitors.find(m => m.focused) ?? j.monitors[0]).name;
                if (root._autoScreen === "focused") {
                    root._autoScreen = "";
                    root.active = false;
                    root.commitScreen(root.pointerScreen);
                } else {
                    root.active = true;
                }
            }
        }
    }

    Process {
        id: shooter
        stdout: StdioCollector {
            onStreamFinished: {
                const p = text.trim();
                if (p !== "") root._saved(p, "shot");
            }
        }
    }

    function _saved(path, type) {
        lastPath = path;
        lastType = type;
        lastSerial += 1;
        // screenshots are copied by shot.sh; a finished recording goes to the clipboard as a
        // file (text/uri-list) so it pastes into file managers, chats and uploads
        if (type === "rec") {
            Status.recCheckSoon();
            Quickshell.execDetached(["wl-copy", "--type", "text/uri-list", "file://" + path]);
        }
        saved(path, type);
    }

    // ------------------------------------------------------------------ IPC + keys
    IpcHandler {
        target: "capture"
        function shot(): void { root.open("shot") }
        function record(): void { root.open("rec") }
        function screen(): void { root.shotScreen() }
        function cancel(): void { root.cancel() }
        function pause(): void { root.togglePause() }
        function stop(): void { root.stopRecording() }
        // gsr's -sc hook (scripts/capture/on-saved.sh)
        function saved(path: string, type: string): void { root._saved(path, type) }
    }
    GlobalShortcut {
        appid: "verticalshell"; name: "shot"
        description: "Screenshot overlay (region / window / screen)"
        onPressed: root.open("shot")
    }
    GlobalShortcut {
        appid: "verticalshell"; name: "record"
        description: "Screen recording overlay; stops a running recording"
        onPressed: root.open("rec")
    }
    GlobalShortcut {
        appid: "verticalshell"; name: "shotScreen"
        description: "Instant screenshot of the focused screen"
        onPressed: root.shotScreen()
    }
}
