pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import qs

// Left of the notch: live audio visualizer (cava, pipewire). cava only runs while the notch
// is open, something is playing, and Config.performance.lowPower is false. Click = play/pause, right = next, middle = previous,
// scroll = player volume. Idle = a calm flat line.
Chip {
    id: root
    readonly property MprisPlayer player: Mpris.players.values.find(p => p.isPlaying) ?? Mpris.players.values[0] ?? null
    readonly property bool playing: player?.isPlaying ?? false
    readonly property int bars: 14
    property var levels: new Array(bars).fill(0)
    padding: 8

    onClicked: player?.togglePlaying()
    onRightClicked: player?.next()
    onMiddleClicked: player?.previous()
    onScrolled: delta => { if (player?.volumeSupported) player.volume = Math.max(0, Math.min(1, player.volume + (delta > 0 ? 0.05 : -0.05))) }

    Process {
        id: cava
        // explicit want + retry, not a running: binding (a self-exit would leave it dead)
        readonly property bool want: root.playing && root.barShown && !BarState.perfMode && !Config.performance.lowPower
        onWantChanged: {
            if (want) {
                if (!running) cavaStart.restart();
            } else {
                cavaStart.stop();
                cavaRetry.stop();
                running = false;
            }
        }
        Component.onCompleted: if (want) cavaStart.restart()
        // wrapper: listens to the sink that's actually playing (not just the default one)
        command: [Quickshell.shellDir + "/scripts/cava-run.sh", Quickshell.shellDir + "/scripts/cava.conf"]
        stdout: SplitParser {
            onRead: line => {
                const v = line.split(";");
                const out = [];
                for (let i = 0; i < root.bars; i++) out.push(Math.min(100, Number(v[i]) || 0) / 100);
                root.levels = out;
            }
        }
        onRunningChanged: if (!running) { root.levels = new Array(root.bars).fill(0); if (want) cavaRetry.restart(); }
    }
    Timer { id: cavaStart; interval: 200; onTriggered: if (cava.want && !cava.running) cava.running = true }
    Timer { id: cavaRetry; interval: 1000; onTriggered: if (cava.want && !cava.running) cava.running = true }

    Row {
        anchors.verticalCenter: parent?.verticalCenter
        spacing: 2
        Repeater {
            model: root.bars
            Rectangle {
                id: barRect
                required property int index
                readonly property real level: root.levels[index] ?? 0
                anchors.verticalCenter: parent.verticalCenter
                width: 3
                radius: 1.5
                height: 3 + level * 18
                Behavior on height { SmoothedAnimation { velocity: 140 } }
                color: root.playing ? Theme.accent : "#FFFFFF"
                opacity: root.playing ? 0.55 + level * 0.45 : 0.20
            }
        }
    }
}
