pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs

// Abnormal / invisible state for the notch: screen recording, battery, brightness + volume
// changes (for the in-notch OSD) and critical notifications. Mic, lab and DND come from
// Audio, Lab and Notifs directly.
Singleton {
    id: root

    // In-notch volume/brightness OSD. Enabled by default; set to false here or run
    // `qs -c verticalshell ipc call bar osd false` to disable.
    property bool osdEnabled: true

    signal osd(string kind, real value, bool muted)
    signal critical(var w)

    // ------------------------------------------------------------ recording
    // ps prints the recorder's elapsed seconds (exit 1 = not running), so the timer is exact
    // even with event-driven polling (2s while recording/starting, 15s idle, 30s in perfMode).
    // gpu-screen-recorder's comm is truncated to 15 chars by the kernel, hence both spellings.
    // Tracks gpu-screen-recorder, wf-recorder, and wl-screenrec.
    readonly property var recorders: ["wf-recorder", "wl-screenrec", "gpu-screen-recorder", "gpu-screen-reco"]
    property bool recording: false
    property bool gsr: false        // the running recorder is gpu-screen-recorder
    property real recStart: 0
    property int recSeconds: 0
    readonly property string recText: {
        const s = recSeconds;
        const mm = String(Math.floor(s / 60) % 60).padStart(2, "0");
        const ss = String(s % 60).padStart(2, "0");
        return s >= 3600 ? `${Math.floor(s / 3600)}:${mm}:${ss}` : `${mm}:${ss}`;
    }
    function recCheckSoon() { recCheck.restart(); }
    function stopRecording() {
        // SIGINT lets gpu-screen-recorder finalise the output file cleanly.
        if (gsr) {
            Quickshell.execDetached(["pkill", "-INT", "-x", "gpu-screen-reco"]);
            Quickshell.execDetached(["rm", "-f", "/tmp/recording.lock"]);
        }
        Quickshell.execDetached(["pkill", "-INT", "-x", "wf-recorder"]);
        Quickshell.execDetached(["pkill", "-INT", "-x", "wl-screenrec"]);
        recording = false;   // optimistic; the next probe confirms
        recCheck.restart();
    }
    Process {
        id: recProbe
        command: ["ps", "-o", "etimes=,comm=", "-C", root.recorders.join(",")]
        stdout: StdioCollector {
            onStreamFinished: {
                const rows = text.trim().split("\n").map(l => l.trim().split(/\s+/)).filter(r => /^\d+$/.test(r[0] ?? ""));
                const secs = rows.map(r => Number(r[0]));
                if (secs.length === 0) { root.recording = false; root.gsr = false; return; }
                root.gsr = rows.some(r => String(r[1] ?? "").startsWith("gpu-screen"));
                const el = Math.min(...secs);
                if (!root.recording) root.recStart = Date.now() - el * 1000;
                root.recording = true;
                root.recSeconds = Math.floor((Date.now() - root.recStart) / 1000);
            }
        }
    }
    // Event-driven recording probe: fast (2s) only while recording or starting; gentle fallback
    // (180s, 300s in perfMode or lowPower) when idle to catch externally started recordings.
    property bool recStarting: false
    Timer {
        interval: 2000
        running: root.recording || root.recStarting
        repeat: true
        onTriggered: if (!recProbe.running) recProbe.running = true
    }
    Timer {
        interval: (BarState.perfMode || Config.performance.lowPower) ? 300000 : 180000
        running: !root.recording && !root.recStarting
        repeat: true
        onTriggered: if (!recProbe.running) recProbe.running = true
    }
    Timer { id: recCheck; interval: 400; onTriggered: if (!recProbe.running) recProbe.running = true }
    Timer {
        interval: 1000; running: root.recording; repeat: true
        onTriggered: root.recSeconds = Math.floor((Date.now() - root.recStart) / 1000)
    }

    // ------------------------------------------------------------ battery
    readonly property var bat: UPower.displayDevice
    readonly property bool hasBattery: (bat?.isLaptopBattery ?? false) && (bat?.isPresent ?? false)
    readonly property real batLevel: {
        const p = bat?.percentage ?? 1;
        return p > 1 ? p / 100 : p;
    }
    readonly property bool onBattery: UPower.onBattery
    readonly property bool charging: bat?.state === UPowerDeviceState.Charging
    // the only battery states worth a glyph: running low on battery, or still low but charging
    readonly property bool batteryLow: hasBattery && onBattery && batLevel < 0.25
    readonly property bool batteryRecovering: hasBattery && !onBattery && charging && batLevel < 0.25

    // ------------------------------------------------------------ OSD sources
    // ignore the burst of changes while things bind at startup
    property bool armed: false
    Timer { interval: 2500; running: true; onTriggered: root.armed = true }

    Connections {
        target: Audio
        function onVolumeChanged() { root.fireVolume() }
        function onMutedChanged() { root.fireVolume() }
    }
    function fireVolume() { if (armed && osdEnabled) osd("volume", Audio.volume, Audio.muted) }

    // brightness: watch the sysfs node (writes from brightnessctl fire inotify)
    property string blDir: ""
    property real blMax: 0
    Process {
        running: true
        command: ["sh", "-c", "d=$(ls -d /sys/class/backlight/* 2>/dev/null | head -1); [ -n \"$d\" ] && echo \"$d\" && cat \"$d/max_brightness\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const l = text.trim().split("\n");
                if (l.length >= 2) { root.blMax = Number(l[1]) || 0; root.blDir = l[0]; }
            }
        }
    }
    property real brightness: -1
    FileView {
        path: root.blDir ? root.blDir + "/brightness" : ""
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            if (root.blMax <= 0) return;
            const v = Math.max(0, Math.min(1, Number(text().trim()) / root.blMax));
            const changed = root.brightness >= 0 && Math.abs(v - root.brightness) > 0.001;
            root.brightness = v;
            if (changed && root.armed && root.osdEnabled) root.osd("brightness", v, false);
        }
    }

    // ------------------------------------------------------------ critical notifications
    property var seenNotifs: []
    Connections {
        target: Notifs
        function onListChanged() {
            const list = Notifs.list;
            for (const w of list)
                if (!root.seenNotifs.includes(w) && w.critical) root.critical(w);
            root.seenNotifs = list.slice();
        }
    }
    Component.onCompleted: { seenNotifs = Notifs.list.slice(); if (!recProbe.running) recProbe.running = true; }
}
