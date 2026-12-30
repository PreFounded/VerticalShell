pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import QtQuick
import qs

// Our own music: Navidrome songs through scripts/music/musicd.py (verticalshell-music.service), which plays
// on when the bar reloads. It is an ordinary MPRIS player too, so the card, the visualizer, the
// media keys and the notch treat it like any other; this adds the library, the queue and lyrics.
// With modules.music off nothing here runs: no socket, no timer, no service.
Singleton {
    id: root

    readonly property bool enabled: Config.modules.music
    readonly property bool ready: enabled && sock.connected && songs.length > 0
    property var songs: []
    property var byId: ({})
    property var state: ({ status: "stopped", id: "", pos: 0, dur: 0, next: [], online: null, error: "" })
    property real stateAt: 0
    // what stands in the way, in a few words
    readonly property string notice: stale ? "Old player still running: restart verticalshell-music"
        : state.error || (state.online === false ? "Server offline" : "")
    readonly property var current: byId[state.id] ?? null
    readonly property bool playing: state.status === "playing" || state.status === "loading"
    readonly property MprisPlayer player: Mpris.players.values.find(p => String(p.dbusName).endsWith(".verticalshell_music")) ?? null

    // Whose song the media card shows: whoever plays, else whoever played last. A browser tab that
    // was paused hours ago doesn't push our own song off the card.
    readonly property MprisPlayer sounding: Mpris.players.values.find(p => p.isPlaying) ?? null
    property MprisPlayer other: null            // the last one to play, when it wasn't ours
    onSoundingChanged: if (sounding) other = sounding === player ? null : sounding
    Connections {
        target: Mpris.players
        function onValuesChanged() {
            if (root.other && !Mpris.players.values.includes(root.other)) root.other = null;
        }
    }
    readonly property MprisPlayer shown: {
        if (sounding) return sounding;
        const liveOther = other && Mpris.players.values.includes(other) ? other : null;
        if (liveOther && (liveOther.trackTitle ?? "") !== "") return liveOther;
        return player ?? (ready && current ? null : Mpris.players.values[0] ?? null);
    }

    // sorted once per library message, not per binding
    property var favorites: []
    property var mostPlayed: []
    property var newest: []

    // ------------------------------------------------------------ commands
    function send(cmd, extra) {
        if (!sock.connected) return;
        sock.write(JSON.stringify(Object.assign({ cmd: cmd }, extra ?? {})) + "\n");
        sock.flush();
    }
    // starting a song here quiets whatever else is playing, like on a phone
    function hush() {
        if (!sock.connected) return;
        for (const p of Mpris.players.values)
            if (p !== root.player && p.isPlaying && p.canPause) p.pause();
    }
    function play(id, list) { hush(); send("play", list ? { id: id, list: list } : { id: id }); }
    function skip(n) { hush(); send("skip", { n: n }); }
    function playNext(id) { send("playNext", { id: id }); }
    function shuffle() { hush(); send("shuffle"); }
    function toggle() { if (!playing) hush(); send("toggle"); }
    function next() { hush(); send("next"); }
    function prev() { hush(); send("prev"); }
    function star(id) { send("star", { id: id }); }
    function refresh() { reconnect(); send("refresh"); }
    function remove(n) { send("remove", { n: n }); }
    function toggleRepeat() { send("repeat", { on: !state.repeat }); }

    // ------------------------------------------------------------ its own volume
    // Beside the system volume: 1 = as loud as everything else. Ctrl + the volume keys, the shelf, the card.
    property real volume: 1
    property double _volumeAt: 0            // while it is being turned, the answers lag behind
    signal volumeStepped()
    function setVolume(v) {
        if (!enabled) return;
        volume = Math.max(0, Math.min(1, Math.round(v * 100) / 100));
        _volumeAt = Date.now();
        send("volume", { v: volume });
    }
    // whole steps of 5, wherever the slider left it
    function stepVolume(dir) {
        if (!enabled) return;
        const n = volume * 20;
        setVolume((dir > 0 ? Math.floor(n + 0.01) + 1 : Math.ceil(n - 0.01) - 1) / 20);
        volumeStepped();
    }

    // a song starts (not when the bar has just connected to one that was already on)
    signal introduced(var song)
    property bool _met: false

    // ------------------------------------------------------------ the line being sung
    property var lyrics: []             // [[ms, text], ...]
    property string line: ""
    readonly property bool singing: enabled && lyricsOn && line !== "" && state.status === "playing"
    readonly property alias lyricsOn: ui.lyrics
    function toggleLyrics() { ui.lyrics = !ui.lyrics; }
    FileView {
        path: root.enabled ? Quickshell.env("HOME") + "/.local/state/verticalshell/music-ui.json" : ""
        blockLoading: false
        printErrors: false
        onAdapterUpdated: writeAdapter()
        JsonAdapter { id: ui; property bool lyrics: true }
    }
    readonly property int breakMs: 9000 // a line isn't held through a long instrumental
    readonly property int breathMs: 5000    // but through a short gap it is, or the notch would fold and unfold

    function position() {
        return (state.pos ?? 0) + (state.status === "playing" ? (Date.now() - stateAt) / 1000 : 0);
    }
    function syncLine() {
        lineTimer.stop();
        if (!lyrics.length || state.status !== "playing") { line = state.status === "paused" ? line : ""; return; }
        const now = position() * 1000;
        let i = -1;
        while (i + 1 < lyrics.length && lyrics[i + 1][0] <= now + 30) i++;
        const upTo = i + 1 < lyrics.length ? lyrics[i + 1][0] : Infinity;
        if (i > 0 && lyrics[i][1] === "" && upTo - lyrics[i][0] < breathMs) {
            line = lyrics[i - 1][1];
            lineTimer.interval = Math.max(20, upTo - now);
            lineTimer.start();
            return;
        }
        const until = i + 1 < lyrics.length ? lyrics[i + 1][0] : Infinity;
        const held = i >= 0 ? lyrics[i][0] + breakMs : 0;
        const over = i < 0 || (until - lyrics[i][0] > breakMs && now >= held);
        line = over ? "" : lyrics[i][1];
        // sleep until the next change exactly; nothing ticks in between
        const wake = !over && held < until ? held : until;
        if (wake !== Infinity) { lineTimer.interval = Math.max(20, wake - now); lineTimer.start(); }
    }
    Timer { id: lineTimer; onTriggered: root.syncLine() }

    // ------------------------------------------------------------ the socket
    function take(m) {
        if (m.t === "state") {
            const same = m.id === state.id;
            stateAt = Date.now();
            state = m;
            if (Date.now() - _volumeAt > 400) volume = m.volume ?? 1;
            if (!same) {
                line = "";
                lyrics = [];
                if (_met && current && playing) introduced(current);
            }
            _met = true;
            syncLine();
        } else if (m.t === "lyrics") {
            lyrics = m.id === state.id ? m.lines : [];
            syncLine();
        } else if (m.t === "library") {
            const map = {};
            for (const s of m.songs) map[s.id] = s;
            byId = map;
            songs = m.songs;
            const ids = l => l.map(s => s.id);
            favorites = ids(m.songs.filter(s => s.star).sort((a, b) => b.plays - a.plays));
            mostPlayed = ids(m.songs.filter(s => s.plays > 0).sort((a, b) => b.plays - a.plays));
            newest = ids(m.songs.slice().sort((a, b) => a.added < b.added ? 1 : -1));
        }
    }
    Socket {
        id: sock
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/verticalshell-music.sock"
        // set by hand, not bound: the retries below write it too, which would end a binding
        Component.onCompleted: connected = root.enabled
        parser: SplitParser {
            onRead: data => {
                try { root.take(JSON.parse(data)); } catch (e) { console.warn("[Music] " + e.message); }
            }
        }
        onConnectedChanged: {
            if (connected) { root._misses = 0; return; }
            root.line = "";
            root.miss();
        }
        onError: root.miss()
    }
    // Nobody there: start the service once, then look less and less often (4 s up to a minute).
    // Opening the launcher, the library or the shelf looks at once.
    property int _misses: 0
    property bool _started: false
    function miss() {
        if (!enabled || retry.running) return;
        if (!_started) {
            _started = true;
            if (!Quickshell.env("VERTICALSHELL_SANDBOX"))
                Quickshell.execDetached(["systemctl", "--user", "start", "--no-block", "verticalshell-music.service"]);
            retry.interval = 1200;
        } else {
            retry.interval = Math.min(60000, 4000 * Math.pow(2, _misses));
            _misses++;
        }
        retry.start();
    }
    function reconnect() {
        if (!enabled || sock.connected) return;
        _misses = 0;
        retry.stop();
        sock.connected = true;
    }
    onEnabledChanged: {
        _started = false; _misses = 0;
        retry.stop();
        sock.connected = enabled;
        if (enabled) return;
        songs = []; byId = {}; lyrics = []; line = "";
        favorites = []; mostPlayed = []; newest = [];
        state = { status: "stopped", id: "", pos: 0, dur: 0, next: [], online: null, error: "" };
        _met = false;
    }
    Timer { id: retry; onTriggered: if (root.enabled && !sock.connected) sock.connected = true }

    // The player outlives updates of this shell. If musicd.py on disk isn't the one that is running,
    // commands it doesn't know do nothing, silently: say so instead.
    property string _onDisk: ""
    readonly property bool stale: enabled && sock.connected && _onDisk !== "" && (state.build ?? "?") !== "?" && state.build !== _onDisk
        || enabled && sock.connected && _met && state.build === undefined
    onStaleChanged: if (stale) console.warn("[Music] musicd.py was updated but the old player is still running: systemctl --user restart verticalshell-music.service")
    FileView {
        path: root.enabled ? Quickshell.shellDir + "/scripts/music/musicd.py" : ""
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root._onDisk = Qt.md5(text())
    }

    IpcHandler {
        target: "music"
        function toggle(): void { root.toggle() }
        function next(): void { root.next() }
        function prev(): void { root.prev() }
        function shuffle(): void { root.shuffle() }
        function lyrics(): void { root.toggleLyrics() }
        // up | down | 0..100
        function volume(to: string): void {
            if (to === "up" || to === "down") root.stepVolume(to === "up" ? 1 : -1);
            else if (isFinite(parseFloat(to))) root.setVolume(parseFloat(to) / 100);
        }
        function status(): string {
            return JSON.stringify({ ready: root.ready, songs: root.songs.length, status: root.state.status,
                                    title: root.current?.title ?? "", line: root.line, next: root.state.next.length,
                                    online: root.state.online, error: root.state.error, stale: root.stale, repeat: root.state.repeat ?? false,
                                    lined: root.state.lined ?? 0, lyrics: root.lyricsOn, volume: root.volume });
        }
    }
}
