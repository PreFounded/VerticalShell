pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick
import qs

// Chrono: Notch-native Timer & Stopwatch backend service.
// Pure state/logic singleton (100% VerticalShell-ready — no TUF-only imports).
// Zero idle CPU: the internal tick timer is stopped whenever no timer or stopwatch is ticking.
Singleton {
    id: root

    // ---- Public State --------------------------------------------------------------------
    property bool open: false
    property bool tucked: false
    property string inputText: ""
    property var timers: []           // [{ id, label, durationMs, remainingMs, endAtMs, state }]
    property string swState: "idle"   // "idle" | "running" | "paused"
    property real swStartedAtMs: 0
    property real swAccumulatedMs: 0
    property var swLaps: []           // [{ index, splitMs, totalMs }]
    property var recentDurations: []  // up to 2 recent custom timer durations in ms
    property real nowMs: Date.now()
    property bool highPrecision: false
    property int dialMinutes: 15      // last dialed duration on the hardware ruler (1..180)
    property string viewMode: "auto"  // "auto" | "dial" | "live"

    // ---- Computed Readonly Properties ----------------------------------------------------
    readonly property bool anyTicking: {
        if (swState === "running") return true;
        for (let i = 0; i < timers.length; i++) {
            const s = timers[i].state;
            if (s === "running" || s === "ringing") return true;
        }
        return false;
    }

    readonly property var primaryRinging: {
        for (let i = 0; i < timers.length; i++) {
            if (timers[i].state === "ringing") return timers[i];
        }
        return null;
    }

    readonly property bool hasRinging: primaryRinging !== null
    readonly property bool hasActive: timers.length > 0 || swState !== "idle"

    readonly property real swElapsedMs: swState === "running"
        ? swAccumulatedMs + Math.max(0, nowMs - swStartedAtMs)
        : swAccumulatedMs

    readonly property var activePill: {
        if (!hasActive) return null;
        const totalActive = timers.length + (swState !== "idle" ? 1 : 0);
        const extra = Math.max(0, totalActive - 1);

        // 1. Ringing timer first
        if (primaryRinging !== null) {
            const t = primaryRinging;
            const overMs = Math.max(0, nowMs - t.endAtMs);
            const overStr = "+" + formatMs(overMs, false);
            return {
                kind: "ringing",
                id: t.id,
                label: t.label,
                clock: overStr,
                subClock: overStr,
                fraction: 0,
                paused: false,
                extraCount: extra,
                overtime: overStr,
                urgent: true,
                endAtMs: t.endAtMs,
                finishText: formatClockTime(t.endAtMs)
            };
        }

        // 2. Soonest-to-finish running timer
        let bestRun = null;
        let bestRem = Infinity;
        for (let i = 0; i < timers.length; i++) {
            const t = timers[i];
            if (t.state === "running") {
                const r = timerRemainingMs(t);
                if (r < bestRem) {
                    bestRem = r;
                    bestRun = t;
                }
            }
        }
        if (bestRun !== null) {
            const rem = Math.max(0, bestRem);
            const dispMs = rem > 0 ? Math.ceil(rem / 1000) * 1000 : 0;
            const clk = formatMs(dispMs, false);
            return {
                kind: "timer",
                id: bestRun.id,
                label: bestRun.label,
                clock: clk,
                subClock: clk,
                fraction: bestRun.durationMs > 0 ? Math.max(0, Math.min(1, rem / bestRun.durationMs)) : 0,
                paused: false,
                extraCount: extra,
                overtime: "",
                urgent: rem <= 60000,
                endAtMs: bestRun.endAtMs,
                finishText: formatClockTime(bestRun.endAtMs)
            };
        }

        // 3. Running stopwatch
        if (swState === "running") {
            const el = swElapsedMs;
            const clk = formatMs(el, false);
            return {
                kind: "stopwatch",
                id: "stopwatch",
                label: "",
                clock: clk,
                subClock: highPrecision ? formatMs(el, true) : clk,
                fraction: 0,
                paused: false,
                extraCount: extra,
                overtime: "",
                urgent: false,
                endAtMs: 0,
                finishText: ""
            };
        }

        // 4. Paused timer
        let bestPaused = null;
        let bestPausedRem = Infinity;
        for (let i = 0; i < timers.length; i++) {
            const t = timers[i];
            if (t.state === "paused") {
                const r = Math.max(0, t.remainingMs);
                if (r < bestPausedRem) {
                    bestPausedRem = r;
                    bestPaused = t;
                }
            }
        }
        if (bestPaused !== null) {
            const rem = Math.max(0, bestPaused.remainingMs);
            const dispMs = rem > 0 ? Math.ceil(rem / 1000) * 1000 : 0;
            const clk = formatMs(dispMs, false);
            return {
                kind: "timer",
                id: bestPaused.id,
                label: bestPaused.label,
                clock: clk,
                subClock: clk,
                fraction: bestPaused.durationMs > 0 ? Math.max(0, Math.min(1, rem / bestPaused.durationMs)) : 0,
                paused: true,
                extraCount: extra,
                overtime: "",
                urgent: false,
                endAtMs: 0,
                finishText: formatClockTime(nowMs + rem)
            };
        }

        // 5. Paused stopwatch
        if (swState === "paused") {
            const el = swElapsedMs;
            const clk = formatMs(el, false);
            return {
                kind: "stopwatch",
                id: "stopwatch",
                label: "",
                clock: clk,
                subClock: highPrecision ? formatMs(el, true) : clk,
                fraction: 0,
                paused: true,
                extraCount: extra,
                overtime: "",
                urgent: false,
                endAtMs: 0,
                finishText: ""
            };
        }

        return null;
    }

    readonly property bool showAmbientPill: hasRinging || (activePill !== null && (!tucked || activePill.urgent))
    readonly property bool showTuckedGlyph: hasActive && !showAmbientPill

    // ---- Signals -------------------------------------------------------------------------
    signal opened()
    signal nudge(string reason)
    signal timerFinished(var timer)

    // ---- Internal State ------------------------------------------------------------------
    readonly property string _statePath: Config.expandPath("~/.local/state/verticalshell/chrono.json")
    readonly property var _presetMs: [300000, 600000, 1500000, 2700000]
    property int _seq: 0
    property int _lapSfxToggle: 0
    property int _nextSecDelay: 1000
    property bool _loading: false

    onDialMinutesChanged: {
        const clamped = Math.max(1, Math.min(180, Math.round(root.dialMinutes)));
        if (root.dialMinutes !== clamped) {
            root.dialMinutes = clamped;
            return;
        }
        if (!root._loading) root._scheduleSave();
    }

    function setDialMinutes(mins) {
        const n = Math.round(Number(mins));
        if (!isFinite(n)) return;
        root.dialMinutes = Math.max(1, Math.min(180, n));
    }

    function _sfx(name, group) {
        if (!Notifs.dnd) Sfx.play(name, group ?? "chrono");
    }

    function playDialTick() {
        Sfx.nb("chrono_tick", 3, { vol: 0.92, gap: 32, cat: "chrono_dial", group: "chrono_dial" });
    }

    // ---- Card Visibility -----------------------------------------------------------------
    function show() {
        root.nowMs = Date.now();
        root.viewMode = "auto";
        if (!root.open) {
            root.open = true;
            root._sfx("chrono_open");
            root.opened();
        }
    }

    function hide() {
        if (root.open) {
            root.open = false;
        }
    }

    function toggle() {
        if (root.open) root.hide();
        else root.show();
    }

    // ---- Input & Pure JS Parser ----------------------------------------------------------
    function setInput(t) {
        root.inputText = String(t ?? "");
    }

    function _humanDuration(ms) {
        const totalSec = Math.max(1, Math.round(ms / 1000));
        const h = Math.floor(totalSec / 3600);
        const m = Math.floor((totalSec % 3600) / 60);
        const s = totalSec % 60;
        const parts = [];
        if (h > 0) parts.push(h + "h");
        if (m > 0) parts.push(m + "m");
        if (s > 0 && h === 0) parts.push(s + "s");
        return parts.length > 0 ? parts.join(" ") : "0s";
    }

    function parseInput(text) {
        const raw = String(text ?? "").trim();
        const invalid = (msg) => ({
            kind: "invalid",
            valid: false,
            durationMs: 0,
            label: "",
            summary: "",
            error: msg || "Try 15m, 1h30, @17:00, or sw"
        });

        // Empty or stopwatch keyword
        if (raw === "" || /^(sw|stopwatch)$/i.test(raw)) {
            return {
                kind: "stopwatch",
                valid: true,
                durationMs: 0,
                label: "",
                summary: "Start stopwatch",
                error: ""
            };
        }

        const MIN_MS = 1000;
        const MAX_MS = 24 * 3600 * 1000;

        // Target clock time: @16:30, @5pm, @5:15pm, until 16:30, until 5pm (+ optional label)
        const atMatch = raw.match(/^(?:@|until\s+)(\d{1,2})(?::(\d{2}))?\s*(am|pm)?(?:\s+(.*))?$/i);
        if (atMatch) {
            let hh = parseInt(atMatch[1], 10);
            const mm = atMatch[2] !== undefined ? parseInt(atMatch[2], 10) : 0;
            const mer = atMatch[3] ? atMatch[3].toLowerCase() : "";
            const lbl = (atMatch[4] ?? "").trim();

            if (mm < 0 || mm > 59) return invalid();
            if (mer) {
                if (hh < 1 || hh > 12) return invalid();
                if (mer === "am") hh = (hh === 12 ? 0 : hh);
                else hh = (hh === 12 ? 12 : hh + 12);
            } else {
                if (hh < 0 || hh > 23) return invalid();
            }

            const now = Date.now();
            const target = new Date(now);
            target.setHours(hh, mm, 0, 0);
            if (target.getTime() <= now + 1000) {
                target.setDate(target.getDate() + 1);
            }
            const durMs = Math.round(target.getTime() - now);
            if (durMs < MIN_MS || durMs > MAX_MS) return invalid();

            const hhStr = String(hh).padStart(2, "0");
            const mmStr = String(mm).padStart(2, "0");
            const sum = "Until " + hhStr + ":" + mmStr + " (" + _humanDuration(durMs) + ")" + (lbl ? " · " + lbl : "");
            return {
                kind: "timer",
                valid: true,
                durationMs: durMs,
                label: lbl,
                summary: sum,
                error: ""
            };
        }

        // Colon duration: M:SS or H:MM:SS (+ optional label)
        const colonMatch = raw.match(/^(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\s+(.*))?$/);
        if (colonMatch) {
            let totalSec = 0;
            if (colonMatch[3] !== undefined) {
                const h = parseInt(colonMatch[1], 10);
                const m = parseInt(colonMatch[2], 10);
                const s = parseInt(colonMatch[3], 10);
                if (m > 59 || s > 59) return invalid();
                totalSec = h * 3600 + m * 60 + s;
            } else {
                const m = parseInt(colonMatch[1], 10);
                const s = parseInt(colonMatch[2], 10);
                if (s > 59) return invalid();
                totalSec = m * 60 + s;
            }
            const durMs = totalSec * 1000;
            if (durMs < MIN_MS) return invalid("Minimum timer is 1s");
            if (durMs > MAX_MS) return invalid("Maximum timer is 24h");
            const lbl = (colonMatch[4] ?? "").trim();
            const sum = _humanDuration(durMs) + (lbl ? " · " + lbl : "");
            return {
                kind: "timer",
                valid: true,
                durationMs: durMs,
                label: lbl,
                summary: sum,
                error: ""
            };
        }

        // Compound / unit duration: 30m, 90s, 1h30, 1h 30m, 1h30m deep work, 1.5h, etc.
        let rest = raw;
        let totalMs = 0;
        let matchedAny = false;
        let lastUnit = "";
        while (rest.length > 0) {
            const m = rest.match(/^(\d+(?:\.\d+)?)\s*(h(?:ours?|rs?)?|m(?:in(?:ute)?s?)?|s(?:ec(?:ond)?s?)?)(?=\s|$|\d)/i);
            if (m) {
                const val = parseFloat(m[1]);
                const u = m[2].charAt(0).toLowerCase();
                if (u === "h") totalMs += val * 3600000;
                else if (u === "m") totalMs += val * 60000;
                else if (u === "s") totalMs += val * 1000;
                matchedAny = true;
                lastUnit = u;
                rest = rest.slice(m[0].length).replace(/^\s+/, "");
                continue;
            }
            // Bare minutes immediately following an hour token, e.g. "1h30" or "1h30 tea"
            if (lastUnit === "h") {
                const bm = rest.match(/^(\d{1,2})(?=\s|$)/);
                if (bm) {
                    const mins = parseInt(bm[1], 10);
                    if (mins <= 59) {
                        totalMs += mins * 60000;
                        lastUnit = "m";
                        rest = rest.slice(bm[0].length).replace(/^\s+/, "");
                        continue;
                    }
                }
            }
            break;
        }
        if (matchedAny) {
            const durMs = Math.round(totalMs);
            if (durMs < MIN_MS) return invalid("Minimum timer is 1s");
            if (durMs > MAX_MS) return invalid("Maximum timer is 24h");
            const lbl = rest.trim();
            const sum = _humanDuration(durMs) + (lbl ? " · " + lbl : "");
            return {
                kind: "timer",
                valid: true,
                durationMs: durMs,
                label: lbl,
                summary: sum,
                error: ""
            };
        }

        // Bare number = minutes (+ optional label): "30", "30 yt"
        const bareMatch = raw.match(/^(\d+(?:\.\d+)?)(?:\s+(.*))?$/);
        if (bareMatch) {
            const mins = parseFloat(bareMatch[1]);
            const durMs = Math.round(mins * 60000);
            if (durMs < MIN_MS) return invalid("Minimum timer is 1s");
            if (durMs > MAX_MS) return invalid("Maximum timer is 24h");
            const lbl = (bareMatch[2] ?? "").trim();
            const sum = _humanDuration(durMs) + (lbl ? " · " + lbl : "");
            return {
                kind: "timer",
                valid: true,
                durationMs: durMs,
                label: lbl,
                summary: sum,
                error: ""
            };
        }

        return invalid();
    }

    function submitInput() {
        const p = parseInput(root.inputText);
        if (!p.valid) {
            root.nudge(p.error);
            return false;
        }
        if (p.kind === "stopwatch") {
            root.swStart();
        } else {
            root.startTimer(p.durationMs, p.label);
        }
        root.inputText = "";
        root.open = false;
        return true;
    }

    // ---- Timer Operations ----------------------------------------------------------------
    function startTimer(durationMs, label) {
        const dur = Math.max(1000, Math.min(24 * 3600 * 1000, Math.round(Number(durationMs) || 0)));
        const now = Date.now();
        root.nowMs = now;
        root._seq += 1;
        const id = "t" + now + "_" + root._seq;
        const item = {
            id: id,
            label: String(label ?? "").trim(),
            durationMs: dur,
            remainingMs: dur,
            endAtMs: now + dur,
            state: "running"
        };

        const hadTimers = root.timers.length > 0;
        const next = root.timers.slice();
        next.push(item);
        root.timers = next;

        if (!hadTimers) {
            root.tucked = false;
        }

        // Save to recentDurations (max 2) if not a built-in preset
        if (root._presetMs.indexOf(dur) < 0) {
            const rec = root.recentDurations.filter(x => x !== dur);
            rec.unshift(dur);
            root.recentDurations = rec.slice(0, 2);
        }

        root._recalcNextDelay(now);
        root._sfx("chrono_start");
        root._scheduleSave();
        return id;
    }

    function pauseTimer(id) {
        const now = Date.now();
        root.nowMs = now;
        let changed = false;
        const next = root.timers.map(t => {
            if (t.id !== id || t.state !== "running") return t;
            changed = true;
            const rem = Math.max(0, Math.round(t.endAtMs - now));
            return {
                id: t.id,
                label: t.label,
                durationMs: t.durationMs,
                remainingMs: rem,
                endAtMs: 0,
                state: "paused"
            };
        });
        if (!changed) return;
        root.timers = next;
        root._sfx("chrono_pause");
        root._scheduleSave();
    }

    function resumeTimer(id) {
        const now = Date.now();
        root.nowMs = now;
        let changed = false;
        const next = root.timers.map(t => {
            if (t.id !== id || t.state !== "paused") return t;
            changed = true;
            const rem = Math.max(1000, t.remainingMs);
            return {
                id: t.id,
                label: t.label,
                durationMs: t.durationMs,
                remainingMs: rem,
                endAtMs: now + rem,
                state: "running"
            };
        });
        if (!changed) return;
        root.timers = next;
        root._recalcNextDelay(now);
        root._sfx("chrono_start");
        root._scheduleSave();
    }

    function toggleTimer(id) {
        for (let i = 0; i < root.timers.length; i++) {
            const t = root.timers[i];
            if (t.id === id) {
                if (t.state === "running") root.pauseTimer(id);
                else if (t.state === "paused") root.resumeTimer(id);
                return;
            }
        }
    }

    function addTime(id, deltaMs) {
        const delta = Math.round(Number(deltaMs) || 0);
        if (delta === 0) return;
        const now = Date.now();
        root.nowMs = now;
        let changed = false;
        let wasRinging = false;
        const next = root.timers.map(t => {
            if (t.id !== id) return t;
            changed = true;
            if (t.state === "ringing") {
                wasRinging = true;
                const rem = Math.max(1000, delta);
                return {
                    id: t.id,
                    label: t.label,
                    durationMs: Math.max(t.durationMs, rem),
                    remainingMs: rem,
                    endAtMs: now + rem,
                    state: "running"
                };
            }
            if (t.state === "running") {
                const newEnd = Math.max(now + 1000, t.endAtMs + delta);
                const newRem = newEnd - now;
                return {
                    id: t.id,
                    label: t.label,
                    durationMs: Math.max(t.durationMs, Math.round(newRem)),
                    remainingMs: Math.round(newRem),
                    endAtMs: newEnd,
                    state: "running"
                };
            }
            const newRem = Math.max(1000, t.remainingMs + delta);
            return {
                id: t.id,
                label: t.label,
                durationMs: Math.max(t.durationMs, newRem),
                remainingMs: newRem,
                endAtMs: 0,
                state: "paused"
            };
        });
        if (!changed) return;
        root.timers = next;
        if (wasRinging && !root.hasRinging) {
            root._stopRingRepeat();
        }
        root._recalcNextDelay(now);
        root._sfx("chrono_start");
        root._scheduleSave();
    }

    function restartTimer(id) {
        const now = Date.now();
        root.nowMs = now;
        let changed = false;
        const next = root.timers.map(t => {
            if (t.id !== id) return t;
            changed = true;
            return {
                id: t.id,
                label: t.label,
                durationMs: t.durationMs,
                remainingMs: t.durationMs,
                endAtMs: now + t.durationMs,
                state: "running"
            };
        });
        if (!changed) return;
        root.timers = next;
        if (!root.hasRinging) root._stopRingRepeat();
        root._recalcNextDelay(now);
        root._sfx("chrono_start");
        root._scheduleSave();
    }

    function removeTimer(id) {
        const next = root.timers.filter(t => t.id !== id);
        if (next.length === root.timers.length) return;
        root.timers = next;
        if (!root.hasRinging) root._stopRingRepeat();
        if (!root.hasActive) root.tucked = false;
        root._sfx("chrono_dismiss");
        root._scheduleSave();
    }

    function dismissRinging(id) {
        const next = id
            ? root.timers.filter(t => !(t.id === id && t.state === "ringing"))
            : root.timers.filter(t => t.state !== "ringing");
        if (next.length === root.timers.length) return;
        root.timers = next;
        if (!root.hasRinging) root._stopRingRepeat();
        if (!root.hasActive) root.tucked = false;
        root._sfx("chrono_dismiss");
        root._scheduleSave();
    }

    // ---- Stopwatch Operations ------------------------------------------------------------
    function swStart() {
        const now = Date.now();
        root.nowMs = now;
        if (root.swState === "running") return;
        if (root.swState === "idle") {
            root.swAccumulatedMs = 0;
            root.swLaps = [];
            if (root.timers.length === 0) root.tucked = false;
        }
        root.swStartedAtMs = now;
        root.swState = "running";
        root._recalcNextDelay(now);
        root._sfx("chrono_start");
        root._scheduleSave();
    }

    function swPause() {
        if (root.swState !== "running") return;
        const now = Date.now();
        root.nowMs = now;
        root.swAccumulatedMs = root.swAccumulatedMs + Math.max(0, now - root.swStartedAtMs);
        root.swStartedAtMs = 0;
        root.swState = "paused";
        root._sfx("chrono_pause");
        root._scheduleSave();
    }

    function swToggle() {
        if (root.swState === "running") root.swPause();
        else root.swStart();
    }

    function swLap() {
        if (root.swState === "idle") return;
        const now = Date.now();
        root.nowMs = now;
        const totalMs = Math.round(root.swState === "running"
            ? root.swAccumulatedMs + Math.max(0, now - root.swStartedAtMs)
            : root.swAccumulatedMs);
        const prevTotal = root.swLaps.length > 0 ? root.swLaps[root.swLaps.length - 1].totalMs : 0;
        const splitMs = Math.max(0, totalMs - prevTotal);
        const next = root.swLaps.slice();
        next.push({
            index: next.length + 1,
            splitMs: splitMs,
            totalMs: totalMs
        });
        root.swLaps = next;
        root._lapSfxToggle = (root._lapSfxToggle + 1) % 2;
        root._sfx(root._lapSfxToggle === 1 ? "chrono_lap_1" : "chrono_lap_2");
        root._scheduleSave();
    }

    function swReset() {
        if (root.swState === "idle" && root.swLaps.length === 0 && root.swAccumulatedMs === 0) return;
        root.swState = "idle";
        root.swStartedAtMs = 0;
        root.swAccumulatedMs = 0;
        root.swLaps = [];
        if (!root.hasActive) root.tucked = false;
        root._sfx("chrono_dismiss");
        root._scheduleSave();
    }

    function copyLaps() {
        if (root.swLaps.length === 0) return;
        const lines = root.swLaps.map(lap =>
            "Lap " + lap.index + ": " + formatMs(lap.splitMs, true) + " (total " + formatMs(lap.totalMs, true) + ")"
        );
        Quickshell.execDetached(["wl-copy", "--", lines.join("\n") + "\n"]);
    }

    // ---- Relaxed / Tucked Mode -----------------------------------------------------------
    function setTucked(v) {
        const next = Boolean(v);
        if (root.tucked === next) return;
        root.tucked = next;
        root._sfx(next ? "chrono_pause" : "chrono_open");
        root._scheduleSave();
    }

    function toggleTuck() {
        root.setTucked(!root.tucked);
    }

    // ---- Formatting & Time Helpers -------------------------------------------------------
    function timerRemainingMs(t) {
        if (!t) return 0;
        if (t.state === "running" || t.state === "ringing") {
            return t.endAtMs - root.nowMs;
        }
        return t.remainingMs;
    }

    function formatMs(ms, showTenths) {
        const clamped = Math.max(0, Number(ms) || 0);
        const totalTenths = Math.floor(clamped / 100);
        const tenths = totalTenths % 10;
        const totalSec = Math.floor(totalTenths / 10);
        const h = Math.floor(totalSec / 3600);
        const m = Math.floor((totalSec % 3600) / 60);
        const s = totalSec % 60;
        const base = h > 0
            ? h + ":" + String(m).padStart(2, "0") + ":" + String(s).padStart(2, "0")
            : String(m).padStart(2, "0") + ":" + String(s).padStart(2, "0");
        return showTenths ? base + "." + tenths : base;
    }

    function formatClockTime(epochMs) {
        const ms = Number(epochMs);
        if (!isFinite(ms) || ms <= 0) return "";
        const d = new Date(ms);
        return String(d.getHours()).padStart(2, "0") + ":" + String(d.getMinutes()).padStart(2, "0");
    }

    // ---- Tick & Ring Repeat Engine (0% idle CPU) -----------------------------------------
    function _recalcNextDelay(now) {
        let d = 1000 - (now % 1000) + 15;
        for (let i = 0; i < root.timers.length; i++) {
            const t = root.timers[i];
            if (t.state === "running") {
                const rem = t.endAtMs - now;
                if (rem > 0 && rem + 15 < d) d = Math.max(20, Math.ceil(rem + 15));
            }
        }
        root._nextSecDelay = d;
    }

    function _stopRingRepeat() {
        ringRepeatTimer.stop();
        ringRepeatTimer.step = 0;
        Sfx.stop("chrono_ring");
    }

    function _startRingRepeat() {
        ringRepeatTimer.step = 1;
        ringRepeatTimer.interval = 4000;
        ringRepeatTimer.restart();
    }

    function _onTick() {
        const now = Date.now();
        root.nowMs = now;
        root._recalcNextDelay(now);

        let finished = [];
        let changed = false;
        const next = root.timers.map(t => {
            if (t.state === "running" && now >= t.endAtMs) {
                changed = true;
                const updated = {
                    id: t.id,
                    label: t.label,
                    durationMs: t.durationMs,
                    remainingMs: 0,
                    endAtMs: t.endAtMs,
                    state: "ringing"
                };
                finished.push(updated);
                return updated;
            }
            return t;
        });

        if (changed) {
            root.timers = next;
            root.tucked = false;
            root._sfx("chrono_done", "chrono_ring");
            root._startRingRepeat();
            for (let i = 0; i < finished.length; i++) {
                root.timerFinished(finished[i]);
            }
            root._scheduleSave();
        }
    }

    onAnyTickingChanged: {
        if (root.anyTicking) {
            const now = Date.now();
            root.nowMs = now;
            root._recalcNextDelay(now);
        }
    }

    Timer {
        id: tickTimer
        running: root.anyTicking
        repeat: true
        interval: (root.highPrecision && root.swState === "running" && root.open && !BarState.perfMode) ? 50 : root._nextSecDelay
        onTriggered: root._onTick()
    }

    Timer {
        id: ringRepeatTimer
        repeat: false
        property int step: 0
        onTriggered: {
            if (!root.hasRinging) {
                step = 0;
                return;
            }
            root._sfx("chrono_done", "chrono_ring");
            if (step === 1) {
                step = 2;
                interval = 5000; // +4s then +5s = +9s total
                restart();
            } else {
                step = 0;
            }
        }
    }

    // ---- Atomic Persistence (~/.local/state/verticalshell/chrono.json) ----------------------------
    Timer {
        id: saveTimer
        interval: 400
        repeat: false
        onTriggered: root._writeState()
    }

    function _scheduleSave() {
        saveTimer.restart();
    }

    function _writeState() {
        const payload = JSON.stringify({
            version: 1,
            tucked: root.tucked,
            timers: root.timers,
            swState: root.swState,
            swStartedAtMs: root.swStartedAtMs,
            swAccumulatedMs: root.swAccumulatedMs,
            swLaps: root.swLaps,
            recentDurations: root.recentDurations,
            dialMinutes: Math.max(1, Math.min(180, Math.round(root.dialMinutes)))
        });
        stateFile.setText(payload);
    }

    function _loadState(raw) {
        if (!raw || raw.trim() === "") return;
        root._loading = true;
        try {
            const data = JSON.parse(raw);
            if (!data || typeof data !== "object") return;
            const now = Date.now();
            root.nowMs = now;

            let loadedTimers = [];
            let anyExpired = false;
            if (Array.isArray(data.timers)) {
                for (let i = 0; i < data.timers.length; i++) {
                    const t = data.timers[i];
                    if (!t || typeof t.id !== "string") continue;
                    let st = (t.state === "running" || t.state === "paused" || t.state === "ringing") ? t.state : "paused";
                    let endAt = Number(t.endAtMs) || 0;
                    let rem = Math.max(0, Number(t.remainingMs) || 0);
                    const dur = Math.max(1000, Number(t.durationMs) || 60000);
                    if (st === "running" && now >= endAt) {
                        st = "ringing";
                        rem = 0;
                        anyExpired = true;
                    }
                    loadedTimers.push({
                        id: t.id,
                        label: String(t.label ?? ""),
                        durationMs: dur,
                        remainingMs: rem,
                        endAtMs: endAt,
                        state: st
                    });
                }
            }
            root.timers = loadedTimers;

            if (data.swState === "running" || data.swState === "paused" || data.swState === "idle") {
                root.swState = data.swState;
            }
            root.swStartedAtMs = Number(data.swStartedAtMs) || 0;
            root.swAccumulatedMs = Math.max(0, Number(data.swAccumulatedMs) || 0);

            if (Array.isArray(data.swLaps)) {
                root.swLaps = data.swLaps.map((l, idx) => ({
                    index: Number(l.index) || (idx + 1),
                    splitMs: Math.max(0, Number(l.splitMs) || 0),
                    totalMs: Math.max(0, Number(l.totalMs) || 0)
                }));
            }

            if (Array.isArray(data.recentDurations)) {
                root.recentDurations = data.recentDurations
                    .map(x => Math.round(Number(x) || 0))
                    .filter(x => x >= 1000 && x <= 24 * 3600 * 1000)
                    .slice(0, 2);
            }

            if (data.dialMinutes !== undefined) {
                const dm = Math.round(Number(data.dialMinutes));
                if (isFinite(dm)) root.dialMinutes = Math.max(1, Math.min(180, dm));
            }

            root.tucked = anyExpired ? false : Boolean(data.tucked);
            root._recalcNextDelay(now);
        } catch (e) {
            // corrupt state file: ignore safely
        } finally {
            root._loading = false;
        }
    }

    FileView {
        id: stateFile
        path: root._statePath
        blockLoading: false
        atomicWrites: true
        blockWrites: false
        printErrors: false
        onLoaded: root._loadState(text())
    }

    // ---- Shortcuts & IPC -----------------------------------------------------------------
    GlobalShortcut {
        appid: "verticalshell"
        name: "chrono"
        description: "Timer & stopwatch in the notch"
        onPressed: root.toggle()
    }

    IpcHandler {
        target: "chrono"

        function toggle(): void { root.toggle() }
        function show(): void { root.show() }
        function hide(): void { root.hide() }

        function start(expr: string): string {
            const p = root.parseInput(expr);
            if (!p.valid) return "error: " + p.error;
            if (p.kind === "stopwatch") {
                root.swStart();
                return "stopwatch started";
            }
            root.startTimer(p.durationMs, p.label);
            return "timer started: " + p.summary;
        }

        function stopwatch(): void {
            root.swToggle();
        }

        function lap(): void {
            root.swLap();
        }

        function pause(): void {
            const pill = root.activePill;
            if (!pill) return;
            if (pill.kind === "timer") root.toggleTimer(pill.id);
            else if (pill.kind === "stopwatch") root.swToggle();
        }

        function add(seconds: int): void {
            const deltaMs = seconds * 1000;
            if (root.primaryRinging !== null) {
                root.addTime(root.primaryRinging.id, deltaMs);
                return;
            }
            const pill = root.activePill;
            if (pill && pill.kind === "timer") {
                root.addTime(pill.id, deltaMs);
                return;
            }
            if (root.timers.length > 0) {
                root.addTime(root.timers[0].id, deltaMs);
            }
        }

        function tuck(): void { root.setTucked(true) }
        function untuck(): void { root.setTucked(false) }
        function toggleTuck(): void { root.toggleTuck() }

        function dismiss(): void { root.dismissRinging("") }

        function clear(): void {
            root._stopRingRepeat();
            root.timers = [];
            root.swState = "idle";
            root.swStartedAtMs = 0;
            root.swAccumulatedMs = 0;
            root.swLaps = [];
            root.tucked = false;
            root._sfx("chrono_dismiss");
            root._scheduleSave();
        }

        function status(): string {
            root.nowMs = Date.now();
            return JSON.stringify({
                open: root.open,
                tucked: root.tucked,
                showAmbientPill: root.showAmbientPill,
                showTuckedGlyph: root.showTuckedGlyph,
                hasRinging: root.hasRinging,
                timers: root.timers,
                swState: root.swState,
                swElapsedMs: root.swElapsedMs,
                swLaps: root.swLaps,
                activePill: root.activePill
            });
        }
    }
}
