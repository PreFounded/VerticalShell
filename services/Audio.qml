pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

// Pipewire bits the controls pocket needs: default sink volume, the output list, and whether
// any app is recording from the default mic right now.
Singleton {
    id: root

    readonly property PwNode sink: Pipewire.defaultAudioSink
    readonly property PwNode source: Pipewire.defaultAudioSource
    PwObjectTracker { objects: [root.sink, root.source] }

    readonly property real volume: sink?.audio?.volume ?? 0
    readonly property bool muted: sink?.audio?.muted ?? false
    function setVolume(v) {
        if (!sink?.audio) return;
        sink.audio.muted = false;
        sink.audio.volume = Math.max(0, Math.min(1, v));
    }
    function toggleMute() { if (sink?.audio) sink.audio.muted = !sink.audio.muted }

    // ------------------------------------------------------------ outputs
    // hardware sinks only (no app streams, no virtual monitor nodes without audio)
    readonly property var sinks: Pipewire.nodes.values.filter(n => n.isSink && !n.isStream && n.audio)
    function setSink(node) { if (node) Pipewire.preferredDefaultAudioSink = node }
    function sinkName(n) { return n ? (n.description || n.nickname || n.name) : "" }
    function sinkIcon(n) {
        if (!n) return "speaker";
        const s = `${n.name} ${n.description}`.toLowerCase();
        if (s.includes("hdmi") || s.includes("displayport")) return "tv";
        if (s.includes("bluez") || s.includes("bluetooth")) return "headphones";
        if (s.includes("headphone") || s.includes("headset") || s.includes("usb")) return "headphones";
        return "speaker";
    }

    // ------------------------------------------------------------ mic
    readonly property bool micMuted: source?.audio?.muted ?? false
    function toggleMic() { if (source?.audio) source.audio.muted = !source.audio.muted }

    // Links out of the default source into app streams = someone is listening. Sink monitors
    // (cava, visualisers) hang off the sink, not the source, so they don't count.
    PwNodeLinkTracker { id: micLinks; node: root.source }
    readonly property var micUsers: {
        const seen = [];
        for (const g of micLinks.linkGroups) {
            const t = g?.target;
            if (!t || !t.isStream) continue;
            const p = t.properties ?? {};
            const n = p["application.name"] || t.description || t.name || "App";
            if (!seen.includes(n)) seen.push(n);
        }
        return seen;
    }
    readonly property bool micInUse: micUsers.length > 0
}
