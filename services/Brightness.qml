pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs

// Brightness for the external panels, over DDC/CI (ddcutil). Driven by Shift + the keyboard knob:
// Hyprland (custom/keybinds.lua) runs `qs -c verticalshell ipc call brightness up|down`. Every DDC panel
// steps only the panel on the focused monitor (the one the mouse is on). The notch OSD
// (bar/NotchActivity.qml) reads `active` live.
//
// DDC is slow (tens of ms a write), so writes chase a target: a fast knob turn only moves the
// target, and one write per panel is in flight at a time. A panel untouched for `idleMs` is read
// again before the next step, because fake-off/fake-on and monitor-grade change it behind our back.
//   qs -c verticalshell ipc call brightness status | rescan
Singleton {
    id: root

    readonly property int stepSize: 5      // raw VCP 10 points per knob click (panels report 0..100)
    readonly property int floorRaw: 5      // the knob never blanks a panel
    readonly property int idleMs: 1500

    // one BrightnessPanel per DDC panel, left to right by screen position
    property var panels: []
    // the panel the knob drives: the one on the monitor that has focus (follows the mouse here).
    // null when focus sits on a screen without DDC (the laptop panel, say)
    readonly property string focusedName: Hyprland.focusedMonitor?.name ?? ""
    readonly property var active: panels.find(p => p.name === focusedName) ?? null

    // emitted once per knob click, the notch listens and shows the OSD for the active panel
    signal stepped()

    readonly property bool enabled: Config.performance.ddcutil
    onEnabledChanged: {
        if (!enabled) {
            for (const old of root.panels) old.destroy();
            root.panels = [];
        } else if (!detect.running) {
            detect.running = true;
        }
    }

    function step(d) {
        if (!root.enabled) return;
        const p = active;
        if (!p) return;
        p.nudge(d);
        stepped();
    }

    // ------------------------------------------------------------ global DDC serialization
    // Only ONE ddcutil process (detect, getvcp, or setvcp) runs at a time across all monitors.
    property bool _ddcBusy: false
    property bool _detectQueued: false
    readonly property var _backoffMs: [2000, 5000, 15000]

    function requestDetect() {
        _detectQueued = true;
        _drainDdc();
    }

    function _drainDdc() {
        if (_ddcBusy) return;
        if (_detectQueued) {
            _detectQueued = false;
            _ddcBusy = true;
            detect._streamDone = false;
            detect._exited = false;
            detect._out = "";
            detect.running = true;
            return;
        }
        const now = Date.now();
        // Prioritize interactive writes, then reads; respect per-panel backoff
        for (let i = 0; i < panels.length; i++) {
            const p = panels[i];
            if (p._writeQueued && !p.writing && p.ready && p.target !== p.sent && now >= p._backoffUntil) {
                p._writeQueued = false;
                p.writing = true;
                p.writingValue = p.target;
                _ddcBusy = true;
                p.writeProc.running = true;
                return;
            }
        }
        for (let i = 0; i < panels.length; i++) {
            const p = panels[i];
            if (p._readQueued && !p.reading && now >= p._backoffUntil) {
                p._readQueued = false;
                p.reading = true;
                p._readStreamDone = false;
                p._readExited = false;
                p._readOut = "";
                _ddcBusy = true;
                p.readProc.running = true;
                return;
            }
        }
    }

    // ------------------------------------------------------------ detection
    // ddcutil detect --brief: one "Display N" block per DDC monitor, with its i2c bus and DRM connector
    Timer {
        id: startupDetect
        interval: 3000
        running: true
        repeat: false
        onTriggered: root.requestDetect()
    }
    Timer {
        id: screensDebounce
        interval: 1500
        repeat: false
        onTriggered: root.requestDetect()
    }
    Process {
        id: detect
        command: ["ddcutil", "detect", "--brief"]
        property string _out: ""
        property bool _streamDone: false
        property bool _exited: false
        function finish() {
            detectGuard.stop();
            root._ddcBusy = false;
            root.adopt(_out);
            Qt.callLater(root._drainDdc);
        }
        stdout: StdioCollector {
            onStreamFinished: {
                detect._out = text;
                detect._streamDone = true;
                if (detect._exited) detect.finish();
            }
        }
        onExited: {
            detect._exited = true;
            if (detect._streamDone) detect.finish();
            else detectGuard.restart();
        }
    }
    Timer {
        id: detectGuard
        interval: 80
        repeat: false
        onTriggered: if (detect._exited && root._ddcBusy) detect.finish()
    }
    function adopt(out) {
        const found = [];
        for (const block of out.split(/\n\s*\n/)) {
            if (!block.trim().startsWith("Display ")) continue;
            const bus = /i2c-(\d+)/.exec(block);
            const conn = /DRM[ _]connector:\s+card\d+-(\S+)/.exec(block);
            if (bus && conn) found.push({ name: conn[1], bus: Number(bus[1]) });
        }
        const screenX = n => Quickshell.screens.find(s => s.name === n)?.x ?? 0;
        found.sort((a, b) => screenX(a.name) - screenX(b.name));
        for (const old of root.panels) old.destroy();
        root.panels = found.map(f => panelComp.createObject(root, { name: f.name, bus: f.bus }));
        for (const p of root.panels) p.refresh();   // know the levels before the first knob click
    }
    Connections {
        target: Quickshell
        function onScreensChanged() { if (root.enabled) screensDebounce.restart() }
    }

    // ------------------------------------------------------------ one DDC panel
    component BrightnessPanel: QtObject {
        id: panel
        required property string name
        required property int bus

        property int max: 100
        property int target: 0          // where the panel should be; writes chase this
        property int sent: -1           // last value read from or written to the panel
        property int writingValue: 0    // value of the write in flight
        property bool ready: false      // read at least once
        property bool stale: true       // untouched for idleMs: re-read before the next step
        property int pending: 0         // knob steps taken while a read was in flight
        property bool reading: false
        property bool writing: false
        property bool _readQueued: false
        property bool _writeQueued: false
        property int _failCount: 0
        property real _backoffUntil: 0
        property string _readOut: ""
        property bool _readStreamDone: false
        property bool _readExited: false
        readonly property real fraction: ready && max > 0 ? target / max : 0

        function _recordFailure() {
            _failCount += 1;
            const delay = root._backoffMs[Math.min(_failCount - 1, root._backoffMs.length - 1)];
            _backoffUntil = Date.now() + delay;
        }
        function _recordSuccess() {
            _failCount = 0;
            _backoffUntil = 0;
        }

        readonly property Timer idle: Timer {
            interval: root.idleMs
            onTriggered: panel.stale = true
        }

        readonly property Timer writeCoalesce: Timer {
            interval: 80
            onTriggered: {
                if (!panel.ready || panel.target === panel.sent || panel.writing) return;
                panel._writeQueued = true;
                const wait = panel._backoffUntil - Date.now();
                if (wait > 0) {
                    backoffTimer.interval = Math.max(50, wait);
                    backoffTimer.restart();
                } else {
                    root._drainDdc();
                }
            }
        }

        readonly property Timer backoffTimer: Timer {
            repeat: false
            onTriggered: root._drainDdc()
        }

        readonly property Timer readGuard: Timer {
            interval: 80
            repeat: false
            onTriggered: if (panel._readExited && panel.reading) panel._finishRead()
        }

        function nudge(d) {
            idle.restart();
            if (stale || !ready) {
                pending += d;
                if (!reading && !_readQueued) refresh();
                return;
            }
            target = Math.max(root.floorRaw, Math.min(max, target + d));
            flush();
        }

        function refresh() {
            if (reading || _readQueued) return;
            _readQueued = true;
            const wait = _backoffUntil - Date.now();
            if (wait > 0) {
                backoffTimer.interval = Math.max(50, wait);
                backoffTimer.restart();
            } else {
                root._drainDdc();
            }
        }

        function flush() {
            if (!ready || target === sent) {
                writeCoalesce.stop();
                _writeQueued = false;
                return;
            }
            if (writing) return;
            writeCoalesce.restart();
        }

        function _finishRead() {
            readGuard.stop();
            panel.reading = false;
            root._ddcBusy = false;
            const m = /VCP 10 \S+ (\d+) (\d+)/.exec(panel._readOut);
            if (!m) {
                // read failed: forget the knob steps, back off before retrying
                panel.pending = 0;
                panel.ready = false;
                panel._recordFailure();
                Qt.callLater(root._drainDdc);
                return;
            }
            panel._recordSuccess();
            panel.max = Number(m[2]);
            panel.sent = Number(m[1]);
            panel.ready = true;
            panel.stale = false;
            panel.idle.restart();
            if (panel.pending !== 0) {
                panel.target = Math.max(root.floorRaw, Math.min(panel.max, panel.sent + panel.pending));
                panel.pending = 0;
            } else if (!panel.writing) {
                panel.target = panel.sent;
            }
            panel.flush();
            Qt.callLater(root._drainDdc);
        }

        readonly property Process readProc: Process {
            command: ["ddcutil", "-b", String(panel.bus), "--brief", "getvcp", "10"]
            stdout: StdioCollector {
                onStreamFinished: {
                    panel._readOut = text;
                    panel._readStreamDone = true;
                    if (panel._readExited) panel._finishRead();
                }
            }
            onExited: {
                panel._readExited = true;
                if (panel._readStreamDone) panel._finishRead();
                else readGuard.restart();
            }
        }

        readonly property Process writeProc: Process {
            command: ["ddcutil", "-b", String(panel.bus), "--noverify", "setvcp", "10", String(panel.writingValue)]
            onExited: exitCode => {
                panel.writing = false;
                root._ddcBusy = false;
                if (exitCode === 0) {
                    panel._recordSuccess();
                    panel.sent = panel.writingValue;
                } else {
                    // write failed: make the next step re-read the panel before trusting it
                    panel.ready = false;
                    panel.pending = 0;
                    panel._recordFailure();
                }
                panel.flush();
                Qt.callLater(root._drainDdc);
            }
        }
    }
    Component {
        id: panelComp
        BrightnessPanel {}
    }

    // ------------------------------------------------------------ external triggers
    IpcHandler {
        target: "brightness"
        function up(): void { root.step(root.stepSize) }
        function down(): void { root.step(-root.stepSize) }
        function rescan(): void { if (root.enabled) root.requestDetect() }
        function status(): string {
            if (!root.enabled) return "ddcutil disabled (performance.ddcutil=false)";
            if (root.panels.length === 0) return "no DDC panels";
            return root.panels.map(p => `${p.name} ${p.target}/${p.max}${p.ready ? "" : " (unread)"}`).join(", ");
        }
    }
}
