import QtQuick
import QtTest
import "../../bar/notch.js" as Notch

// The notch's rules, without a compositor:
//   QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qmltestrunner -input tests/notch/tst_notch.qml
TestCase {
    name: "notch"

    function test_activity_priority() {
        const all = { recording: true, countdown: true, ringing: true, event: "osd", chrono: true };
        compare(Notch.activity(all), "rec");
        compare(Notch.activity(Object.assign({}, all, { recording: false })), "countdown");
        compare(Notch.activity(Object.assign({}, all, { recording: false, countdown: false })), "chronoRinging");
        compare(Notch.activity({ event: "osd", chrono: true }), "osd");
        compare(Notch.activity({ event: "", chrono: true }), "chrono");
        compare(Notch.activity({ event: "media", chrono: true, lyrics: true }), "media");
        compare(Notch.activity({ chrono: true, lyrics: true }), "chrono");      // a sung line gives way to everything
        compare(Notch.activity({ lyrics: true }), "lyrics");
        compare(Notch.activity({}), "");
    }
    function test_rank() {
        verify(Notch.rank("critical") > Notch.rank("claude"));
        verify(Notch.rank("claude") > Notch.rank("osd"));
        compare(Notch.rank("osd"), Notch.rank("state"));      // the volume knob answers at once
        verify(Notch.rank("media") < Notch.rank("osd"));
        verify(Notch.rank("state", { rank: 2.5 }) > Notch.rank("claude"));
        compare(Notch.rank("nonsense"), 0);
    }
    function test_key() {
        compare(Notch.key("state", { id: "focus", text: "On" }), Notch.key("state", { id: "focus", text: "Off" }));
        verify(Notch.key("state", { id: "focus" }) !== Notch.key("state", { id: "power" }));
        compare(Notch.key("osd", { kind: "volume", value: 0.1 }), Notch.key("osd", { kind: "volume", value: 0.9 }));
        verify(Notch.key("claude", { label: "a" }) !== Notch.key("claude", { label: "b" }));
        compare(Notch.key("rec"), "rec");
    }
    function test_rim_data() {
        return [
            { tag: "rec", kind: "rec", tint: "red" }, { tag: "critical", kind: "critical", tint: "red" },
            { tag: "claude", kind: "claude", tint: "claude" }, { tag: "ringing", kind: "chronoRinging", tint: "orange" },
            { tag: "media", kind: "media", tint: "art" }, { tag: "notebook", kind: "notebook", tint: "wall" },
            { tag: "muted", kind: "osd", info: { muted: true }, tint: "red" }, { tag: "volume", kind: "osd", tint: "text" },
            { tag: "music volume", kind: "osd", info: { kind: "music" }, tint: "art" },
            { tag: "focus", kind: "state", info: { tint: "focus" }, tint: "focus" }, { tag: "rec paused", kind: "rec", s: { paused: true }, tint: "text" }
        ];
    }
    function test_rim(d) {
        const r = Notch.pillRim(d.kind, d.info, d.s);
        compare(r.tint, d.tint);
        verify(r.energy > 0 && r.energy <= 1);
        // neutral light is always quieter than a colour
        if (r.tint === "text") verify(r.energy < 0.5);
    }
    function test_charge() {
        compare(Notch.pillRim("chrono", {}, { chronoTimer: true, fraction: 0.25 }).charge, 0.25);
        compare(Notch.pillRim("chrono", {}, { chronoTimer: false, fraction: 0 }).charge, 1);     // stopwatch
        fuzzyCompare(Notch.pillRim("countdown", {}, { countdown: 1, countdownFrom: 3 }).charge, 1 / 3, 0.001);
        compare(Notch.pillRim("countdown", {}, { countdown: 0, countdownFrom: 0 }).charge, 1);
        compare(Notch.rim("red", 1, 7).charge, 1);
    }
    function test_dark_at_rest() {
        compare(Notch.ambientRim({}).energy, 0);
        compare(Notch.ambientRim({ claude: true }).tint, "claude");
        compare(Notch.ambientRim({ claude: true, batteryCritical: true }).tint, "red");
        compare(Notch.ambientRim({ claude: true, batteryCritical: true, mic: true }).tint, "orange");
    }
    function test_power() {
        const ev = (a, la, b, lb) => Notch.powerEvent({ onBattery: a, level: la }, { onBattery: b, level: lb });
        compare(ev(true, 0.5, false, 0.5).tint, "green");
        compare(ev(false, 0.5, true, 0.5).tint, "text");
        compare(ev(false, 0.2, true, 0.2).tint, "orange");
        compare(ev(false, 0.1, true, 0.1).tint, "red");
        compare(ev(true, 0.5, true, 0.49), null);                 // ordinary drain says nothing
        compare(ev(true, 0.21, true, 0.20).tint, "orange");
        compare(ev(true, 0.11, true, 0.10).tint, "red");
        compare(ev(true, 0.10, true, 0.09), null);                // once per threshold
        compare(ev(true, 0.3, true, 0.04).tint, "red");           // woke from sleep nearly empty
        compare(ev(false, 0.10, false, 0.11), null);              // charging up again
    }
    function test_names() {
        compare(Notch.deviceName("Built-in Audio Analog Stereo"), "Speakers");
        compare(Notch.deviceName("GA107 High Definition Audio Controller Digital Stereo (HDMI)"), "HDMI");
        compare(Notch.deviceName("Wireless Headphones"), "Wireless Headphones");
        compare(Notch.deviceName(""), "Output");
        verify(Notch.deviceName("A very long name for a pair of headphones").length <= 24);
        compare(Notch.cleanTitle("Example Song (Official Video)"), "Example Song");
        compare(Notch.cleanArtist("Example Artist - Topic"), "Example Artist");
        compare(Notch.shorten("  a   b ", 10), "a b");
    }
    function test_same_app() {
        verify(Notch.sameApp("firefox", "zen"));                  // Zen reports itself as firefox
        verify(Notch.sameApp("spotify", "Spotify"));
        verify(!Notch.sameApp("spotify", "kitty"));
        verify(!Notch.sameApp("", "kitty"));
        verify(!Notch.sameApp("spotify", undefined));
    }
    function test_silhouette() {
        const er = 12, br = 20;
        for (const h of [0, 1, 4, 10, 20, 31.9, 32, 60, 300]) {
            const b = Notch.bend(h, er, br);
            fuzzyCompare(b.sin * b.sin + b.cos * b.cos, 1, 1e-9);
            const arcs = (er + br) * (1 - b.cos);
            // shallow: the arcs alone make the depth; deep: full quarters and a straight side
            if (h >= er + br) { fuzzyCompare(arcs, er + br, 1e-9); compare(b.cos, 0); }
            else fuzzyCompare(arcs, Math.max(0.01, h), 1e-9);
        }
        verify(Notch.bend(4, er, br).sin < 0.6);                  // the resting edge is never steep
    }
    function test_vivid() {
        compare(Notch.vivid([{ r: 0.5, g: 0.5, b: 0.5 }]), null);
        compare(Notch.vivid([]), null);
        const v = Notch.vivid([{ r: 0.4, g: 0.4, b: 0.4 }, { r: 0.5, g: 0.1, b: 0.1 }]);
        verify(v.r > v.g && v.r >= 0.99);
        verify(v.g > 0.15);                                       // lifted, never a pure primary
    }
}
