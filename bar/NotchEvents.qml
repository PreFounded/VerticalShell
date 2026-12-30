pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import qs
import qs.services
import "notch.js" as Notch

// Live-activity event queue for the notch pill (rules and ranks in notch.js):
//   rec = countdown > ringing timer > critical > claude = notebook > state = osd > track > timer > sung line
// "state" is the phone's Silent moment: something switched, the notch says so for two seconds.
//   focus on/off, charger in/out, battery at 20/10/5 %, sound moved to another output,
//   mic muted/unmuted, the lab going away or coming back
// "lyrics" is the line being sung, for our own songs that have synced lyrics (services/Music.qml)
Item {
    id: root
    visible: false
    width: 0
    height: 0

    required property bool isMain
    required property bool fullscreenActive
    required property bool bookActive

    property string evKind: ""      // the current timed event
    // focus and performance mode keep the sung line away, like the new-track pill
    readonly property bool sung: isMain && Music.singing && !Notifs.dnd && !BarState.perfMode
    property var evData: ({})

    readonly property string activity: Notch.activity({
        recording: Status.recording,
        countdown: Capture.countdown > 0 || Capture.starting,
        ringing: Chrono.hasRinging,
        event: evKind,
        chrono: Chrono.showAmbientPill,
        lyrics: sung
    })
    readonly property bool swell: activity !== "" && !fullscreenActive
    // What the pill shows. Latched: it keeps the last activity while it retracts, and it changes
    // as one object so kind and data never disagree for a frame.
    property var current: ({ kind: "", key: "", info: {} })
    readonly property string pillKind: current.kind
    property bool _batch: false
    onActivityChanged: if (!_batch) publish()
    function publish() {
        if (activity === "") return;
        const info = activity === evKind ? evData : {};
        current = { kind: activity, key: Notch.key(activity, info), info: info };
    }

    readonly property var rim: {
        const cp = pillKind === "chrono" ? Chrono.activePill : null;
        return Notch.pillRim(pillKind, current.info, {
            paused: pillKind === "rec" ? Capture.paused : false,
            countdown: pillKind === "countdown" ? Capture.countdown : 0,
            countdownFrom: pillKind === "countdown" ? Capture.countdownFrom : 0,
            chronoPaused: Boolean(cp?.paused),
            chronoTimer: cp?.kind === "timer",
            fraction: Number(cp?.fraction ?? 1)
        });
    }

    signal bump()                    // the level hit its end stop

    Timer { id: evTimer; onTriggered: root.evKind = "" }

    function pushEvent(kind, data, ms) {
        // a lower-priority event doesn't cut a higher one short (Claude keeps its dot)
        if (evKind !== "" && evTimer.running && Notch.rank(evKind, evData) > Notch.rank(kind, data)) return;
        _batch = true;
        evData = data;
        evKind = kind;
        _batch = false;
        publish();
        evTimer.interval = ms;
        evTimer.restart();
    }
    function pushState(s) {
        if (s && Config.notch.states && root.isMain) pushEvent("state", s, s.ms ?? 2200);
    }

    function pillClicked() {
        const k = activity;
        // rec uses explicit Pause/Stop buttons so an accidental pill tap never kills a recording
        if (k === "rec") return;
        if (k === "countdown") { Capture.cancelCountdown(); return; }
        if (k === "chrono") { Chrono.show(); return; }
        if (k === "chronoRinging") { Chrono.dismissRinging(""); return; }
        if (k === "claude") Agents.focus(evData.entry);
        if (k === "media") evData.player?.togglePlaying();
        evTimer.stop();
        evKind = "";
    }

    Connections {
        target: Agents
        // DND keeps the dot but skips the swell
        function onArrived(e) { if (!Notifs.dnd) root.pushEvent("claude", { entry: e, label: e.label }, 4500); }
    }
    Connections {
        target: Status
        function onCritical(w) { root.pushEvent("critical", { summary: w.summary, body: w.body, app: w.appName }, 5000); }
        function onOsd(kind, value, muted) {
            root.pushEvent("osd", { kind: kind, value: value, muted: muted }, 1600);
            if (value <= 0.001 || value >= 0.999) root.bump();
        }
    }
    // Shift + knob (services/Brightness.qml): the notch shows the DDC panels' levels
    Connections {
        target: Brightness
        function onStepped() {
            root.pushEvent("osd", { kind: "brightness" }, 1600);
            const f = Brightness.active?.fraction ?? 0.5;
            if (f >= 0.999 || f <= Brightness.floorRaw / 100 + 0.001) root.bump();
        }
    }
    Connections {
        target: NotebookStore
        // a shot / paste landed in the notebook somewhere you cannot see it: say so in the
        // notch (on the open spread it shows up in view and the book gives a little bump)
        function onImageAdded(day, thumbPath) {
            if (root.isMain && !(root.bookActive && day === Notebook.currentDay))
                root.pushEvent("notebook", { thumb: thumbPath, day: day, text: "Added to notebook" }, 2800);
        }
    }
    Connections {
        target: Notebook
        // open() refused (day gate): a nudge instead of silence
        function onRefused(why) {
            if (root.isMain) root.pushEvent("notebook", { thumb: "", text: why, icon: "lock" }, 2600);
        }
    }

    // ------------------------------------------------------------ state changes
    // Everything binds in a burst at startup; Status.armed opens the gate once that is over.
    Connections {
        target: Notifs
        function onDndChanged() {
            if (!Status.armed) return;
            root.pushState(Notifs.dnd ? { id: "focus", icon: "do_not_disturb_on", text: "Focus On", tint: "focus" }
                                      : { id: "focus", icon: "notifications", text: "Focus Off", tint: "text" });
        }
    }

    property var _power: null
    readonly property string _powerKey: `${Status.hasBattery}|${Status.onBattery}|${Math.round(Status.batLevel * 100)}`
    on_PowerKeyChanged: powerSettle.restart()
    Timer {
        // a charger being pushed in chatters; look once it has settled
        id: powerSettle
        interval: 700
        onTriggered: {
            const cur = { onBattery: Status.onBattery, level: Status.batLevel };
            const prev = root._power;
            root._power = cur;
            if (prev && Status.armed && Status.hasBattery) root.pushState(Notch.powerEvent(prev, cur));
        }
    }

    property string _sink: ""
    readonly property string _sinkNow: Audio.sink?.name ?? ""
    on_SinkNowChanged: sinkSettle.restart()
    Timer {
        // Bluetooth sinks appear, vanish and come back within a second of connecting
        id: sinkSettle
        interval: 900
        onTriggered: {
            const now = root._sinkNow;
            if (now === "" || now === root._sink) return;
            const first = root._sink === "";
            root._sink = now;
            if (!first && Status.armed)
                root.pushState({ id: "output", icon: Audio.sinkIcon(Audio.sink), text: Notch.deviceName(Audio.sinkName(Audio.sink)), tint: "text" });
        }
    }

    property string _micOf: ""
    Connections {
        target: Audio
        function onMicMutedChanged() {
            // a different source with a different mute state is not somebody pressing mute
            const same = root._micOf === (Audio.source?.name ?? "");
            root._micOf = Audio.source?.name ?? "";
            if (!Status.armed || !same) return;
            root.pushState(Audio.micMuted ? { id: "mic", icon: "mic_off", text: "Mic Off", tint: "red" }
                                          : { id: "mic", icon: "mic", text: "Mic On", tint: "orange" });
        }
        function onSourceChanged() { Qt.callLater(() => root._micOf = Audio.source?.name ?? ""); }
    }

    // one missed probe is not an outage: speak after the state has held for two probes
    property int _lab: -1            // -1 unknown, 0 down, 1 up: last state that was settled
    readonly property int _labNow: !Lab.enabled || !Lab.known ? -1 : Lab.up ? 1 : 0
    on_LabNowChanged: {
        if (_labNow === -1) { labSettle.stop(); _lab = -1; return; }
        if (_lab === -1) { _lab = _labNow; return; }
        if (_labNow === _lab) labSettle.stop();
        else { labSettle.interval = _labNow === 1 ? 500 : 45000; labSettle.restart(); }
    }
    Timer {
        id: labSettle
        onTriggered: {
            root._lab = root._labNow;
            root.pushState(root._lab === 1 ? { id: "lab", icon: "dns", text: Notch.shorten(Lab.name, 16) + " is back", tint: "green" }
                                           : { id: "lab", icon: "dns", text: Notch.shorten(Lab.name, 16) + " offline", tint: "red", ms: 3500 });
        }
    }

    // ------------------------------------------------------------ now playing
    // A new track, only when the player isn't the window in front (there it is in plain sight).
    readonly property MprisPlayer player: Mpris.players.values.find(p => p.isPlaying) ?? null
    readonly property string _track: player && (player.trackTitle ?? "") !== "" ? `${player.trackTitle}\n${player.trackArtist}` : ""
    property string _lastTrack: ""
    on_TrackChanged: if (_track !== "" && _track !== _lastTrack) trackSettle.restart()
    Timer {
        // title, artist and cover arrive one after another
        id: trackSettle
        interval: 700
        onTriggered: {
            const p = root.player, t = root._track;
            if (!p || t === "" || t === root._lastTrack) return;
            root._lastTrack = t;
            if (!Status.armed || !root.isMain || !Config.notch.media || Notifs.dnd || BarState.perfMode) return;
            if (Notch.sameApp(p.desktopEntry || p.identity, Hyprland.activeToplevel?.wayland?.appId)) return;
            root.pushMedia(p.trackTitle, p.trackArtist, p.trackArtUrl, p);
        }
    }
    // our own songs come complete: their name is up the moment they start
    Connections {
        target: Music
        function onIntroduced(song) {
            if (!Status.armed || !root.isMain) return;
            root._lastTrack = `${song.title}\n${song.artist}`;
            if (!Config.notch.media || Notifs.dnd || BarState.perfMode) return;
            root.pushMedia(song.title, song.artist, song.art !== "" ? "file://" + song.art : "", Music.player);
        }
    }
    Connections {
        target: Music
        // the music's own level, in the light of its cover (the shelf shows it itself)
        function onVolumeStepped() {
            if (!root.isMain || MusicShelf.open) return;
            const art = Music.current?.art ?? "";
            if (art !== "") artColors.source = "file://" + art;
            root.pushEvent("osd", { kind: "music", value: Music.volume, muted: false }, 1600);
            if (Music.volume <= 0.001 || Music.volume >= 0.999) root.bump();
        }
    }
    Connections {
        target: MusicShelf
        function onRefused(why) { if (root.isMain) root.pushState({ id: "music", icon: "music_off", text: why, tint: "text" }); }
    }
    // the light under a sung line is the cover's, also when the new-track pill is off
    readonly property string _songArt: sung ? Music.current?.art ?? "" : ""
    on_SongArtChanged: if (_songArt !== "") artColors.source = "file://" + _songArt
    function pushMedia(title, artist, art, p) {
        artColors.source = String(art ?? "").startsWith("file:") || String(art ?? "").startsWith("/") ? art : "";
        pushEvent("media", { title: Notch.cleanTitle(title), artist: Notch.cleanArtist(artist), art: art ?? "", player: p ?? null }, 3200);
    }
    ColorQuantizer { id: artColors; depth: 3; rescaleSize: 48 }
    readonly property color artTint: {
        const v = Notch.vivid(artColors.colors);
        return v ? Qt.rgba(v.r, v.g, v.b, 1) : WallPalette.a;
    }

    // ------------------------------------------------------------ previews
    // qs -c verticalshell ipc call notch demo <name>: show an activity without its cause
    readonly property var demos: ({
        "focus": () => pushState({ id: "focus", icon: "do_not_disturb_on", text: "Focus On", tint: "focus" }),
        "focusoff": () => pushState({ id: "focus", icon: "notifications", text: "Focus Off", tint: "text" }),
        "charge": () => pushState(Notch.powerEvent({ onBattery: true, level: 0.65 }, { onBattery: false, level: 0.65 })),
        "unplug": () => pushState(Notch.powerEvent({ onBattery: false, level: 0.65 }, { onBattery: true, level: 0.65 })),
        "low": () => pushState(Notch.powerEvent({ onBattery: true, level: 0.11 }, { onBattery: true, level: 0.10 })),
        "output": () => pushState({ id: "output", icon: "headphones", text: "Wireless headphones", tint: "text" }),
        "micoff": () => pushState({ id: "mic", icon: "mic_off", text: "Mic Off", tint: "red" }),
        "micon": () => pushState({ id: "mic", icon: "mic", text: "Mic On", tint: "orange" }),
        "laboff": () => pushState({ id: "lab", icon: "dns", text: "homelab offline", tint: "red" }),
        "labon": () => pushState({ id: "lab", icon: "dns", text: "homelab is back", tint: "green" }),
        "volume": () => pushEvent("osd", { kind: "volume", value: 0.64, muted: false }, 1600),
        "volumemax": () => { pushEvent("osd", { kind: "volume", value: 1, muted: false }, 1600); bump(); },
        "mute": () => pushEvent("osd", { kind: "volume", value: 0.64, muted: true }, 1600),
        "critical": () => pushEvent("critical", { summary: "Disk almost full", body: "4 GB left on /home" }, 5000),
        "claude": () => pushEvent("claude", { entry: null, label: "my project" }, 4500),
        "notebook": () => pushEvent("notebook", { thumb: "", text: "Added to notebook" }, 2800),
        "media": () => pushMedia("Example Song (Official Video)", "Example Artist", Mpris.players.values[0]?.trackArtUrl ?? "", null)
    })
    Connections {
        target: BarState
        function onNotchDemo(name) { if (root.isMain && root.demos[name]) root.demos[name](); }
    }

    Component.onCompleted: publish()
}
