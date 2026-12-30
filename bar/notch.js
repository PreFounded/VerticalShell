.pragma library

// What the notch says and in which colour. Pure functions only (no QML types), so
// tests/notch/tst_notch.qml can check every rule without a compositor.
// Colours are Theme token names; "wall" is the wallpaper palette, "text" is neutral light.

// a running event is only cut short by one of equal or higher rank
var RANK = { critical: 3, claude: 2, notebook: 2, state: 1.5, osd: 1.5, media: 1 };
function rank(kind, info) { return (info && info.rank) || RANK[kind] || 0; }

// recording > countdown > ringing timer > timed event > ambient timer > sung line
function activity(s) {
    return s.recording ? "rec"
        : s.countdown ? "countdown"
        : s.ringing ? "chronoRinging"
        : s.event ? s.event
        : s.chrono ? "chrono"
        : s.lyrics ? "lyrics" : "";
}

// Two pills with the same key are the same activity: it updates in place (text morphs).
// A different key hands over: the old content loses focus while the new one comes in.
function key(kind, info) {
    info = info || {};
    switch (kind) {
    case "state": return "state:" + (info.id || "");
    case "osd": return "osd:" + (info.kind || "");
    case "claude": return "claude:" + (info.label || "");
    case "critical": return "critical:" + (info.summary || "");
    default: return kind;
    }
}

// { tint, energy 0..1, charge 0..1 } for a pill
function pillRim(kind, info, s) {
    info = info || {};
    s = s || {};
    switch (kind) {
    case "rec": return s.paused ? rim("text", 0.4) : rim("red", 1);
    case "countdown": return rim("red", 0.9, s.countdownFrom > 0 ? s.countdown / s.countdownFrom : 1);
    case "critical": return rim("red", 1);
    case "claude": return rim("claude", 1);
    case "notebook": return rim("wall", 0.75);
    case "chronoRinging": return rim("orange", 1);
    case "chrono":
        if (s.chronoPaused) return rim("text", 0.35, s.chronoTimer ? s.fraction : 1);
        return rim("orange", 0.85, s.chronoTimer ? s.fraction : 1);
    case "state": return rim(info.tint || "text", info.tint && info.tint !== "text" ? 0.95 : 0.42);
    case "media": return rim("art", 0.8);
    case "lyrics": return rim("art", 0.42);
    case "osd": return info.kind === "music" ? rim("art", 0.6) : info.muted ? rim("red", 0.75) : rim("text", 0.38);
    }
    return rim("text", 0);
}
function rim(tint, energy, charge) {
    return { tint: tint, energy: energy, charge: charge === undefined ? 1 : Math.max(0, Math.min(1, charge)) };
}

// Notch Drop's result pill
function dropRim(phase) {
    return phase === "fail" ? rim("orange", 0.9) : phase === "ok" ? rim("accent", 0.95) : rim("accent", 0.55);
}

// At rest the notch is plain black. Only three things may leave a light on: an app is listening,
// the battery is about to die, an agent is waiting for an answer.
function ambientRim(s) {
    if (s.mic) return rim("orange", 0.6);
    if (s.batteryCritical) return rim("red", 0.6);
    if (s.claude) return rim("claude", 0.5);
    return rim("text", 0);
}

// ---------------------------------------------------------------- power
// prev / cur = { onBattery, level 0..1 }. Returns the state to announce or null.
function powerEvent(prev, cur) {
    var pct = Math.round(cur.level * 100);
    if (prev.onBattery && !cur.onBattery)
        return { id: "power", icon: "battery_charging_full", text: pct + "%", tint: "green" };
    if (!prev.onBattery && cur.onBattery)
        return { id: "power", icon: cur.level < 0.25 ? "battery_alert" : "battery_full", text: pct + "%",
                 tint: cur.level < 0.12 ? "red" : cur.level < 0.25 ? "orange" : "text" };
    if (cur.onBattery) {
        var steps = [0.05, 0.1, 0.2];
        for (var i = 0; i < steps.length; i++)
            if (prev.level > steps[i] && cur.level <= steps[i])
                return { id: "power", icon: "battery_alert", text: pct + "% left", tint: steps[i] > 0.1 ? "orange" : "red",
                         effect: "wiggle", rank: 2.5, ms: 4500 };
    }
    return null;
}

// ---------------------------------------------------------------- names
function shorten(s, n) {
    s = String(s || "").replace(/\s+/g, " ").trim();
    return s.length > n ? s.slice(0, n - 1).replace(/[\s\-,.]+$/, "") + "…" : s;
}
// "Built-in Audio Analog Stereo" / "AD107 High Definition Audio Controller Digital Stereo (HDMI 2)"
function deviceName(s) {
    var t = String(s || "");
    var hdmi = /\((HDMI|DisplayPort)[^)]*\)/i.exec(t);
    if (hdmi) return /displayport/i.test(hdmi[1]) ? "DisplayPort" : "HDMI";
    if (/built-?in audio/i.test(t)) return /headphone/i.test(t) ? "Headphones" : "Speakers";
    t = t.replace(/\b(analog|digital)\s+(stereo|surround[\s\d.]*|mono)\b/ig, "").replace(/\s*\([^)]*\)\s*$/, "");
    return shorten(t, 24) || "Output";
}
function cleanTitle(t) {
    return String(t || "")
        .replace(/\s*[\(\[][^\)\]]*\b(official|lyrics?|visuali[sz]er|audio|video|hd|4k|remaster(ed)?)\b[^\)\]]*[\)\]]/gi, "")
        .replace(/\s*\|\s*official.*$/i, "").replace(/\s{2,}/g, " ").trim();
}
function cleanArtist(a) { return String(a || "").replace(/\s*-\s*Topic$/i, "").replace(/VEVO$/, "").trim(); }

// ---------------------------------------------------------------- now playing
// Is the window in front the one that is playing? Then it is already in view. Firefox forks all
// report themselves as firefox over MPRIS.
function sameApp(player, appId) {
    var fam = function (s) {
        s = String(s || "").toLowerCase().replace(/\.desktop$/, "");
        if (/firefox|zen|librewolf|floorp|waterfox/.test(s)) return "gecko";
        if (/chrom|brave|vivaldi|edge/.test(s)) return "chromium";
        return s.replace(/^.*\./, "").replace(/[^a-z0-9]/g, "");
    };
    var a = fam(player), b = fam(appId);
    return a !== "" && b !== "" && (a === b || a.indexOf(b) >= 0 || b.indexOf(a) >= 0);
}

// most vivid of a list of { r, g, b } (0..1), lifted so it glows on black; null if all grey
function vivid(list) {
    var best = null, score = 0.12;
    for (var i = 0; i < (list ? list.length : 0); i++) {
        var c = list[i], mx = Math.max(c.r, c.g, c.b), mn = Math.min(c.r, c.g, c.b);
        var s = mx > 0 ? (mx - mn) / mx : 0;
        var v = s * (0.35 + 0.65 * mx);
        if (v > score) { score = v; best = { r: c.r / mx, g: c.g / mx, b: c.b / mx }; }
    }
    if (!best) return null;
    var lift = 0.18;                             // never a pure primary
    return { r: best.r + (1 - best.r) * lift, g: best.g + (1 - best.g) * lift, b: best.b + (1 - best.b) * lift };
}

// ------------------------------------------------------------------ silhouette
// The side of the notch is two arcs that touch: a concave ear (radius er) and a convex corner (br).
// They always keep their radius; depth h only decides how far they turn. Deep enough and both
// make the full quarter, with a straight side in between.
function bend(h, er, br) {
    const cos = Math.max(0, Math.min(1, 1 - Math.max(0.01, h) / Math.max(1, er + br)));
    return { sin: Math.sqrt(1 - cos * cos), cos: cos };
}
