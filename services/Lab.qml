pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs

// Homelab reachability + wake. Read by the controls pocket (Lab tile) and the notch dot.
//   up       = the configured healthUrl answered (any HTTP status counts)
//   checking = a probe is in flight
//   waking   = wake() was sent and we are polling fast until it answers (or give up after ~3 min)
// Stays completely idle (zero subprocesses / timers) when modules.lab is false or healthUrl is empty.
Singleton {
    id: root

    readonly property bool enabled: Config.modules.lab && Config.homelab.healthUrl !== ""
    readonly property string name: Config.homelab.name || "Lab"
    readonly property string url: Config.homelab.healthUrl

    property bool up: false
    property bool checking: probe.running
    property bool waking: false
    property bool known: false          // at least one probe finished

    function refresh(force) {
        if (!enabled || probe.running) return;
        if (!force && !waking && DayPlan.lastPushMs > 0 && (Date.now() - DayPlan.lastPushMs) < 45000) {
            up = true;
            known = true;
            return;
        }
        probe.running = true;
    }

    // Wake-on-LAN magic packet (if wolMac configured) + optional HTTP relay (if wakeUrl configured).
    function wake() {
        if (!enabled || up) return;
        if (Config.homelab.wolMac !== "")
            Quickshell.execDetached(["wakeonlan", Config.homelab.wolMac]);
        if (Config.homelab.wakeUrl !== "")
            Quickshell.execDetached(["curl", "-s", "-o", "/dev/null", "--max-time", "10", "-X", "POST",
                                     Config.homelab.wakeUrl]);
        waking = true;
        wakeDeadline.restart();
        refresh();
    }

    onEnabledChanged: {
        if (!enabled) { up = false; waking = false; known = false; }
    }

    Process {
        id: probe
        command: ["curl", "-s", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", "3", root.url]
        stdout: StdioCollector {
            onStreamFinished: {
                const code = text.trim();
                root.up = code.length === 3 && code !== "000";
                root.known = true;
                if (root.up) root.waking = false;
            }
        }
    }

    property bool _bootProbed: false
    Timer {
        interval: 2000
        running: root.enabled && !root._bootProbed && (!BarState.perfMode || root.waking)
        repeat: false
        onTriggered: {
            root._bootProbed = true;
            root.refresh();
        }
    }

    Timer {
        interval: root.waking ? 5000 : 60000
        running: root.enabled && (!BarState.perfMode || root.waking)   // paused under fullscreen apps
        repeat: true
        onTriggered: root.refresh()
    }
    Timer { id: wakeDeadline; interval: 180000; onTriggered: root.waking = false }
}
