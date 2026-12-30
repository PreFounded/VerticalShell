.pragma library

// Formatting helpers for the day surfaces (Board, Gate). Pure functions, no QML state.

// "08:41" from seconds (minutes may run past 60: "74:05").
function mmss(sec) {
    const s = Math.max(0, Math.round(sec));
    const m = Math.floor(s / 60);
    const r = s % 60;
    return m + ":" + (r < 10 ? "0" : "") + r;
}

// "now", "12m", "1h 05m" from seconds.
function span(sec) {
    const m = Math.max(0, Math.round(sec / 60));
    if (m < 1) return "now";
    if (m < 60) return m + "m";
    const h = Math.floor(m / 60);
    const r = m % 60;
    return h + "h " + (r < 10 ? "0" : "") + r + "m";
}

// "15:10" from a CLI timestamp. The CLI writes local-offset ISO strings, so the wall time
// is the text itself; no timezone maths.
function hhmm(iso) {
    const s = String(iso ?? "");
    return s.length >= 16 ? s.slice(11, 16) : "";
}
