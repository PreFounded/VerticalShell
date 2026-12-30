pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick
import qs

// VerticalShell App Launcher service: search state, providers, frecency, shortcuts, and IPC.
// Pure backend/state singleton — the UI binds to open, query, prefix, prefixLabel,
// prefixIcon, results, selectedIndex, inlineCalc, busy, and statusHint.
//
// Prefixes:
//   ""   Apps (DesktopEntries) + commands.tsv + songs (Music) + inline math
//   ":"  Emoji (/usr/share/rofi-emoji/all_emojis.txt)
//   ";"  Open windows (Hyprland.toplevels)
//   "="  Calculator (providers/calc.sh, live)
//   "?"  Web search (providers/web.sh, live)
//   "@"  Clipboard history (providers/clip.sh, cached per session)
//   "/"  Files in ~ (providers/files.sh, live)
//   "!"  Today: habits, todos, sleep (providers/today.sh, cached per session)
//   ">"  Run shell command (providers/run.sh, live)
//   "\"  Songs only, with modules.music (shuffle, up next, favorites, most played, new)
Singleton {
    id: root

    // ---- Public API ----------------------------------------------------------------------
    property bool open: false
    property string query: ""
    property string prefix: ""
    readonly property string prefixLabel: _prefixMeta[prefix]?.label ?? ""
    readonly property string prefixIcon: _prefixMeta[prefix]?.icon ?? ""
    property var results: []
    property int selectedIndex: 0
    property string inlineCalc: ""
    property bool busy: false
    property string statusHint: ""

    signal launched()
    signal chipSnapped()

    // ---- Constants & paths ---------------------------------------------------------------
    readonly property string _home: Quickshell.env("HOME")
    readonly property string _hubDir: _home + "/.config/rofi/hub"
    readonly property string _providersDir: _hubDir + "/providers"
    readonly property string _commandsPath: _hubDir + "/commands.tsv"
    readonly property string _frecencyPath: _home + "/.local/state/verticalshell/launcher-frecency.json"
    readonly property string _emojiPath: "/usr/share/rofi-emoji/all_emojis.txt"

    readonly property var _prefixMeta: ({
        ":": { label: "Emoji",     icon: "mood",          hint: "Enter to copy",     kind: "emoji" },
        ";": { label: "Windows",   icon: "select_window", hint: "Enter to focus",    kind: "windows" },
        "=": { label: "Calc",      icon: "calculate",     hint: "Enter to copy",     kind: "provider", script: "calc.sh",  live: true },
        "?": { label: "Web",       icon: "public",        hint: "Enter to search",   kind: "provider", script: "web.sh",   live: true },
        "@": { label: "Clipboard", icon: "content_paste", hint: "Enter to copy",     kind: "provider", script: "clip.sh",  live: false },
        "/": { label: "Files",     icon: "folder_open",   hint: "Enter to open",     kind: "provider", script: "files.sh", live: true },
        "!": { label: "Today",     icon: "checklist",     hint: "Enter to complete", kind: "provider", script: "today.sh", live: false },
        "\\": { label: "Songs",    icon: "music_note",    hint: "Enter to play",     kind: "songs" },
        ">": { label: "Run",       icon: "terminal",      hint: "Enter to run",      kind: "provider", script: "run.sh",   live: true }
    })

    readonly property var _popularEmojis: [
        "😂", "❤️", "🔥", "👍", "✨", "🙏", "😭", "😊", "🎉", "✅",
        "🚀", "👀", "💀", "🤔", "😅", "💯", "🙌", "😎", "🤝", "💡",
        "📌", "⚡", "🛠️", "🧠", "🎯"
    ]

    // ---- Internal state ------------------------------------------------------------------
    property var _commands: []
    property var _frecency: ({})
    property var _emojis: []
    property var _emojiByGlyph: ({})
    property bool _emojisLoaded: false
    property bool _emojisRequested: false
    property var _songsIndex: []
    property var _iconCache: ({})
    property int _launchSeq: 0

    property int _reqGen: 0
    property var _activeProc: null
    property string _cachedProviderPrefix: ""
    property var _cachedProviderRows: []

    function _rebuildSongsIndex() {
        const list = Music.songs ?? [];
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const s = list[i];
            const titleLower = String(s.title ?? "").toLowerCase();
            const artistLower = String(s.artist ?? "").toLowerCase();
            const albumLower = String(s.album ?? "").toLowerCase();
            out.push({
                s: s,
                titleLower: titleLower,
                artistLower: artistLower,
                albumLower: albumLower,
                allLower: titleLower + " " + artistLower + " " + albumLower,
                playBoost: Math.min(40, Math.log2((s.plays ?? 0) + 1) * 8)
            });
        }
        _songsIndex = out;
    }

    Connections {
        target: Music
        function onSongsChanged() { root._rebuildSongsIndex(); }
    }
    Connections {
        target: DesktopEntries.applications
        function onValuesChanged() { root._iconCache = ({}); }
    }
    Component.onCompleted: _rebuildSongsIndex()

    // Launch an argv in its own transient systemd user scope so GUI apps never live inside
    // quickshell-verticalshell.service's cgroup.
    function _launchInScope(argv, workDir, unitTag) {
        if (!argv || argv.length === 0) return false;
        const cmd = ["systemd-run", "--user", "--scope", "--quiet"];
        if (unitTag) {
            const safe = String(unitTag).replace(/[^a-zA-Z0-9._-]/g, "_").slice(0, 48);
            if (safe !== "") cmd.push("--unit=verticalshell-app-" + safe + "-" + Date.now() + "-" + (++_launchSeq));
        }
        if (workDir && String(workDir).trim() !== "") {
            cmd.push("--working-directory=" + String(workDir));
        }
        cmd.push("--");
        for (let i = 0; i < argv.length; i++) cmd.push(String(argv[i]));
        Quickshell.execDetached(cmd);
        return true;
    }

    function _launchDesktopEntry(entry) {
        if (!entry) return;
        const raw = entry.command;
        if (raw && raw.length > 0) {
            const argv = [];
            for (let i = 0; i < raw.length; i++) {
                const tok = String(raw[i]);
                if (/^%[fFuUdDnNickvm]$/.test(tok)) continue;
                argv.push(tok);
            }
            if (argv.length > 0) {
                const finalArgv = entry.runInTerminal
                    ? [Config.commands.terminal || "kitty", "-e"].concat(argv)
                    : argv;
                if (_launchInScope(finalArgv, entry.workingDirectory ?? "", entry.id || entry.name || "app")) {
                    return;
                }
            }
        }
        if (typeof entry.execute === "function") entry.execute();
    }

    // ---- Public methods ------------------------------------------------------------------
    function toggle() {
        if (open) hide();
        else show();
    }

    function show() {
        _cancelProvider();
        _cachedProviderPrefix = "";
        _cachedProviderRows = [];
        prefix = "";
        query = "";
        results = [];
        selectedIndex = 0;
        inlineCalc = "";
        busy = false;
        statusHint = "";
        if (Music.enabled) {
            Music.reconnect();
            if (!Music.ready) Music.refresh();
        }
        open = true;
    }

    // open right in a mode, with the first letters already typed
    function showIn(p, text) {
        show();
        setInput(p + text);
    }

    function hide() {
        _cancelProvider();
        _cachedProviderPrefix = "";
        _cachedProviderRows = [];
        busy = false;
        open = false;
    }

    function setInput(text) {
        const t = String(text ?? "");
        if (prefix === "" && t.length > 0 && _prefixMeta[t[0]] !== undefined && (t[0] !== "\\" || Music.enabled)) {
            const p = t[0];
            prefix = p;
            query = t.slice(1);
            _cachedProviderPrefix = "";
            _cachedProviderRows = [];
            if (p === "\\" && Music.enabled) Music.refresh();
            chipSnapped();
            _refresh(true);
            return;
        }
        query = t;
        _refresh(false);
    }

    function clearPrefix() {
        if (prefix === "") return;
        _cancelProvider();
        _cachedProviderPrefix = "";
        _cachedProviderRows = [];
        prefix = "";
        busy = false;
        _refresh(false);
    }

    function moveSelection(delta) {
        const n = results.length;
        if (n === 0) {
            selectedIndex = 0;
            return;
        }
        selectedIndex = ((selectedIndex + delta) % n + n) % n;
    }

    function activate(index, alternate) {
        const idx = (index === undefined || index === null) ? selectedIndex : index;
        if (idx < 0 || idx >= results.length) return;
        const item = results[idx];
        if (!item) return;

        // Placeholder / info rows (e.g. empty command from calc/files/today) are no-ops.
        if (item.actionKind === "shell" && (!item.actionData || String(item.actionData).trim() === "")) {
            return;
        }

        // Built-in rofi-launch --filter "<p>" commands switch this launcher's prefix in-place.
        if (item.actionKind === "prefix") {
            const p = String(item.actionData ?? "");
            if (_prefixMeta[p] !== undefined) {
                prefix = p;
                query = "";
                _cachedProviderPrefix = "";
                _cachedProviderRows = [];
                if (p === "\\" && Music.enabled) Music.refresh();
                chipSnapped();
                _refresh(true);
                return;
            }
        }

        if (item.actionKind === "app") {
            const entry = item.actionData;
            _bumpFrecency(item.id);
            try {
                _launchDesktopEntry(entry);
            } catch (e) {
                if (entry && entry.command && entry.command.length > 0) {
                    _launchInScope(entry.command, entry.workingDirectory ?? "", entry.id || "app");
                }
            }
        } else if (item.actionKind === "shell") {
            if (item.id && item.id.startsWith("cmd:")) _bumpFrecency(item.id);
            _launchInScope(["sh", "-c", String(item.actionData)], "", "cmd");
        } else if (item.actionKind === "song") {
            if (item.actionData === "") Music.shuffle();
            else if (alternate) Music.playNext(item.actionData);
            else Music.play(item.actionData);
        } else if (item.actionKind === "copy") {
            Quickshell.execDetached(["wl-copy", "--", String(item.actionData)]);
        } else if (item.actionKind === "window") {
            const addr = _normAddr(item.actionData);
            if (addr !== "") {
                Hyprland.dispatch(`hl.dsp.focus({ window = "address:0x${addr}" })`);
            }
        } else if (item.actionKind === "chrono" || item.kind === "chrono") {
            const expr = String(item.expr ?? item.actionData ?? "");
            if (expr === "sw" || expr === "stopwatch") {
                Chrono.swStart();
            } else {
                const p = Chrono.parseInput(expr);
                if (p && p.valid) {
                    if (p.kind === "stopwatch") Chrono.swStart();
                    else Chrono.startTimer(p.durationMs, p.label ?? "");
                }
            }
        }

        launched();
        hide();
    }

    // ---- Refresh / Dispatch --------------------------------------------------------------
    function _refresh(immediate) {
        const meta = _prefixMeta[prefix];
        if (!meta) {
            _cancelProvider();
            busy = false;
            _refreshDefault();
            return;
        }

        inlineCalc = "";
        statusHint = meta.hint ?? "";

        if (meta.kind === "windows") {
            _cancelProvider();
            busy = false;
            _refreshWindows();
        } else if (meta.kind === "songs") {
            _cancelProvider();
            busy = false;
            _refreshSongs();
        } else if (meta.kind === "emoji") {
            _cancelProvider();
            _refreshEmoji();
        } else if (meta.kind === "provider") {
            if (!meta.live && _cachedProviderPrefix === prefix && _cachedProviderRows.length > 0) {
                busy = false;
                _applyFilteredProviderRows(_cachedProviderRows, query.trim());
            } else if (meta.live && !immediate) {
                providerDebounce.restart();
            } else {
                providerDebounce.stop();
                _runProvider(prefix, query.trim());
            }
        }
    }

    // ---- Default mode: Apps + commands.tsv + inline math ---------------------------------
    function _refreshDefault() {
        const q = query.trim();
        if (q === "") {
            results = [];
            inlineCalc = "";
            selectedIndex = 0;
            statusHint = "";
            return;
        }

        const qLower = q.toLowerCase();
        let chronoItem = null;
        if (qLower === "sw" || qLower === "stopwatch") {
            chronoItem = {
                id: "chrono:sw",
                kind: "chrono",
                title: "Start stopwatch",
                subtitle: "Chrono · live in notch",
                icon: "timer",
                iconKind: "symbol",
                badge: "Chrono",
                actionKind: "chrono",
                actionData: "sw",
                expr: "sw"
            };
        } else if (qLower.startsWith("t ") || qLower.startsWith("timer ")) {
            const rest = q.replace(/^(?:timer|t)\s+/i, "").trim();
            if (rest !== "") {
                const p = Chrono.parseInput(rest);
                if (p && p.valid) {
                    chronoItem = {
                        id: "chrono:" + rest,
                        kind: "chrono",
                        title: p.summary,
                        subtitle: "Chrono · live in notch",
                        icon: "timer",
                        iconKind: "symbol",
                        badge: "Chrono",
                        actionKind: "chrono",
                        actionData: rest,
                        expr: rest
                    };
                }
            }
        }
        const calcVal = _evalInlineMath(q);
        inlineCalc = calcVal;

        const now = Date.now();
        const scored = [];
        const entries = DesktopEntries.applications.values;
        for (let i = 0; i < entries.length; i++) {
            const entry = entries[i];
            if (!entry || entry.noDisplay || !entry.name) continue;
            const name = String(entry.name);
            const nameLower = name.toLowerCase();
            const id = String(entry.id ?? "");
            const idLower = id.toLowerCase();
            const generic = String(entry.genericName ?? "");
            const comment = String(entry.comment ?? "");
            const kw = Array.isArray(entry.keywords) ? entry.keywords.join(" ") : "";

            const nameScore = _matchScoreLower(qLower, nameLower);
            const sec = Math.max(
                _substrScoreLower(qLower, idLower) * 0.70,
                _substrScore(qLower, generic) * 0.60,
                _substrScore(qLower, comment) * 0.48,
                _substrScore(qLower, kw) * 0.62
            );
            const base = Math.max(nameScore, sec);
            if (base <= 0) continue;

            let score = base + _frecencyBoost("app:" + id, now);

            scored.push({
                score: score,
                titleLower: nameLower,
                item: {
                    id: "app:" + id,
                    title: name,
                    subtitle: generic || comment,
                    icon: String(entry.icon ?? ""),
                    iconKind: entry.icon ? "app" : "symbol",
                    badge: "",
                    actionKind: "app",
                    actionData: entry
                }
            });
        }

        for (let i = 0; i < _commands.length; i++) {
            const c = _commands[i];
            const base = Math.max(
                _matchScoreLower(qLower, c.titleLower),
                _matchScoreLower(qLower, c.keywordsLower) * 0.75,
                _matchScoreLower(qLower, c.subtitleLower) * 0.50
            );
            if (base <= 0) continue;
            const score = base + _frecencyBoost("cmd:" + c.title, now);

            scored.push({
                score: score,
                titleLower: c.titleLower,
                item: {
                    id: "cmd:" + c.title,
                    title: c.title,
                    subtitle: c.subtitle,
                    icon: c.icon || "terminal",
                    iconKind: c.icon ? "app" : "symbol",
                    badge: "Cmd",
                    actionKind: c.prefixTarget ? "prefix" : "shell",
                    actionData: c.prefixTarget ? c.prefixTarget : c.cmd
                }
            });
        }

        // a song never takes Enter from an app or command whose name starts with what was typed
        let ceiling = Infinity;
        for (let i = 0; i < scored.length; i++) {
            if (scored[i].titleLower.startsWith(qLower)) ceiling = Math.min(ceiling, scored[i].score);
        }
        const songs = _songMatches(qLower);
        for (let i = 0; i < songs.length; i++) {
            const s = songs[i];
            s.score = Math.min(s.score, ceiling - 1 - i * 0.01);
            scored.push(s);
        }

        scored.sort((a, b) => b.score - a.score || (a.titleLower < b.titleLower ? -1 : a.titleLower > b.titleLower ? 1 : 0));
        const out = [];
        if (chronoItem !== null) out.push(chronoItem);
        if (calcVal !== "") {
            out.push({
                id: "calc:" + calcVal,
                title: "= " + calcVal,
                subtitle: q + "  ·  Enter to copy",
                icon: "calculate",
                iconKind: "symbol",
                badge: "Calc",
                actionKind: "copy",
                actionData: calcVal
            });
        }
        const limit = Math.min(scored.length, 24);
        for (let i = 0; i < limit; i++) out.push(scored[i].item);

        results = out;
        selectedIndex = 0;
        statusHint = chronoItem !== null ? "Enter to start" : calcVal !== "" ? "Enter to copy" : "";
    }

    // ---- Songs mode (\) ------------------------------------------------------------------
    // Only songs. Nothing typed: what comes next, favorites, most played, then the newest. Typed:
    // every word has to be somewhere in the title, the artist or the album.
    function _songItem(s) {
        const now = s.id === Music.state.id;
        return { id: "song:" + s.id, title: s.title, subtitle: s.artist, icon: s.art || "music_note", iconKind: s.art ? "cover" : "symbol",
                 badge: now ? (Music.playing ? "Playing" : "Paused") : "", hint: "\u21b5 play  \u21e7\u21b5 next", actionKind: "song", actionData: s.id };
    }
    function _refreshSongs() {
        const q = query.trim().toLowerCase();
        selectedIndex = 0;
        if (!Music.ready) {
            results = [{ id: "song:none", title: Music.enabled ? "No music yet" : "Music is off", subtitle: Music.notice || "Waiting for the player",
                         icon: "music_off", iconKind: "symbol", badge: "", actionKind: "shell", actionData: "" }];
            return;
        }
        const shuffle = { id: "song:shuffle", title: "Shuffle everything", subtitle: Music.songs.length + " songs", icon: "shuffle",
                          iconKind: "symbol", badge: "", actionKind: "song", actionData: "" };
        if (q === "") {
            const seen = {}, out = [shuffle];
            for (const l of [Music.state.next ?? [], Music.favorites, Music.mostPlayed, Music.newest])
                for (const id of l) if (!seen[id] && Music.byId[id]) { seen[id] = true; out.push(_songItem(Music.byId[id])); }
            results = out;
            return;
        }
        const words = q.split(/\s+/), scored = [];
        for (let i = 0; i < _songsIndex.length; i++) {
            const e = _songsIndex[i];
            let allOk = true;
            for (let j = 0; j < words.length; j++) {
                if (!e.allLower.includes(words[j])) { allOk = false; break; }
            }
            if (!allOk) continue;
            const base = Math.max(_substrScoreLower(q, e.titleLower) * 1.2, _substrScoreLower(q, e.artistLower), _substrScoreLower(words[0], e.titleLower) * 0.6, 100);
            scored.push({ score: base + e.playBoost, titleLower: e.titleLower, s: e.s });
        }
        scored.sort((a, b) => b.score - a.score || (a.titleLower < b.titleLower ? -1 : a.titleLower > b.titleLower ? 1 : 0));
        const out = scored.map(x => _songItem(x.s));
        if ("shuffle".startsWith(q)) out.push(shuffle);
        results = out;
    }

    // Songs from our own library: by title or artist, never by loose letters (that would put a song
    // under every app). A little below apps, so typing an app's name still starts the app.
    function _songMatches(q) {
        if (!Music.ready || q.length < 2) return [];
        const out = [];
        for (let i = 0; i < _songsIndex.length; i++) {
            const e = _songsIndex[i];
            const s = e.s;
            let base = Math.max(_substrScoreLower(q, e.titleLower), _substrScoreLower(q, e.artistLower) * 0.8);
            if (e.titleLower === q) base = 900;
            else if (base <= 0 && q.length > 4 && e.allLower.includes(q)) base = 400;
            if (base <= 0) continue;
            out.push({ score: base * 0.9 + e.playBoost, titleLower: e.titleLower, item: {
                id: "song:" + s.id, title: s.title, subtitle: s.artist,
                icon: s.art || "music_note", iconKind: s.art ? "cover" : "symbol",
                badge: "Song", hint: "\u21b5 play  \u21e7\u21b5 next", actionKind: "song", actionData: s.id } });
        }
        out.sort((a, b) => b.score - a.score);
        out.length = Math.min(out.length, 6);
        if ("shuffle music".startsWith(q) || "music".startsWith(q))
            out.push({ score: q === "shuffle" || q === "music" ? 950 : 420, titleLower: "shuffle music", item: {
                id: "song:shuffle", title: "Shuffle music", subtitle: Music.songs.length + " songs",
                icon: "shuffle", iconKind: "symbol", badge: "", actionKind: "song", actionData: "" } });
        return out;
    }

    // ---- Windows mode (;) ----------------------------------------------------------------
    function _refreshWindows() {
        const q = query.trim().toLowerCase();
        const toplevels = Hyprland.toplevels.values;
        const activeAddr = _normAddr(Hyprland.activeToplevel?.address);
        const scored = [];

        for (let i = 0; i < toplevels.length; i++) {
            const t = toplevels[i];
            if (!t) continue;
            const addr = _normAddr(t.address);
            if (addr === "") continue;
            const title = String(t.title ?? "").trim();
            const cls = String(t.wayland?.appId ?? t.lastIpcObject?.class ?? "").trim();
            const wsId = t.workspace?.id ?? 0;
            const wsName = String(t.workspace?.name ?? (wsId > 0 ? String(wsId) : "")).trim();
            const badge = wsName !== "" ? ("WS " + wsName) : "";

            let score = 100 - wsId;
            if (q !== "") {
                const s = Math.max(
                    _matchScore(q, title),
                    _matchScore(q, cls) * 0.85,
                    _matchScore(q, badge) * 0.50
                );
                if (s <= 0) continue;
                score = s;
            }
            // Slightly demote the currently focused window when browsing with empty query
            if (q === "" && addr === activeAddr) score -= 50;

            const iconName = _resolveAppIcon(cls);
            scored.push({
                score: score,
                wsId: wsId,
                item: {
                    id: "win:" + addr,
                    title: title || cls || "Window",
                    subtitle: cls,
                    icon: iconName || "select_window",
                    iconKind: iconName ? "app" : "symbol",
                    badge: badge,
                    actionKind: "window",
                    actionData: addr
                }
            });
        }

        if (q === "") {
            scored.sort((a, b) => a.wsId - b.wsId || b.score - a.score);
        } else {
            scored.sort((a, b) => b.score - a.score);
        }

        results = scored.map(x => x.item);
        selectedIndex = 0;
    }

    // ---- Emoji mode (:) ------------------------------------------------------------------
    function _refreshEmoji() {
        if (!_emojisLoaded) {
            if (!_emojisRequested) {
                _emojisRequested = true;
                emojiFile.path = _emojiPath;
            }
            busy = true;
            return;
        }
        busy = false;
        const q = query.trim().toLowerCase();

        if (q === "") {
            const out = [];
            for (let i = 0; i < _popularEmojis.length; i++) {
                const g = _popularEmojis[i];
                const e = _emojiByGlyph[g];
                out.push({
                    id: "emoji:" + g,
                    title: e ? e.name : g,
                    subtitle: e ? e.group : "Popular",
                    icon: g,
                    iconKind: "glyph",
                    badge: "",
                    actionKind: "copy",
                    actionData: g
                });
            }
            results = out;
            selectedIndex = 0;
            return;
        }

        const tokens = q.split(/\s+/).filter(Boolean);
        const scored = [];
        for (let i = 0; i < _emojis.length; i++) {
            const e = _emojis[i];
            let total = 0;
            let ok = true;
            for (let j = 0; j < tokens.length; j++) {
                const tok = tokens[j];
                let s = 0;
                if (e.nameLower === tok) s = 1000;
                else if (e.nameLower.startsWith(tok)) s = 600;
                else if (e.nameLower.includes(" " + tok)) s = 420;
                else if (e.nameLower.includes(tok)) s = 260;
                else if (e.kwLower.includes(tok)) s = 180;
                else if (e.groupLower.includes(tok)) s = 90;
                if (s === 0) { ok = false; break; }
                total += s;
            }
            if (!ok) continue;
            scored.push({ score: total - Math.min(60, e.nameLower.length), e: e });
        }

        scored.sort((a, b) => b.score - a.score);
        const out = [];
        const limit = Math.min(scored.length, 25);
        for (let i = 0; i < limit; i++) {
            const e = scored[i].e;
            out.push({
                id: "emoji:" + e.glyph,
                title: e.name,
                subtitle: e.group,
                icon: e.glyph,
                iconKind: "glyph",
                badge: "",
                actionKind: "copy",
                actionData: e.glyph
            });
        }
        results = out;
        selectedIndex = 0;
    }

    // ---- External providers (= ? @ / ! >) ------------------------------------------------
    function _cancelProvider() {
        _reqGen++;
        providerDebounce.stop();
        if (_activeProc) {
            try { _activeProc.running = false; } catch (e) {}
            _activeProc = null;
        }
    }

    function _runProvider(pfx, q) {
        const meta = _prefixMeta[pfx];
        if (!meta || meta.kind !== "provider") return;

        _cancelProvider();
        const gen = _reqGen;
        const scriptPath = _providersDir + "/" + meta.script;
        const cmd = meta.live ? [scriptPath, q] : [scriptPath];

        busy = true;
        const proc = providerProcComp.createObject(root, {
            gen: gen,
            pfx: pfx,
            cacheable: !meta.live,
            command: cmd
        });
        if (!proc) {
            busy = false;
            return;
        }
        _activeProc = proc;
        proc.running = true;
    }

    function _onProviderFinished(proc) {
        const isCurrent = (proc.gen === _reqGen && proc.pfx === prefix);
        if (_activeProc === proc) _activeProc = null;

        if (isCurrent) {
            busy = false;
            const rows = _parseProviderOutput(proc.pfx, proc.output);
            if (proc.cacheable) {
                _cachedProviderPrefix = proc.pfx;
                _cachedProviderRows = rows;
                _applyFilteredProviderRows(rows, query.trim());
            } else {
                results = rows.map(r => r.item);
                selectedIndex = 0;
            }
        }
        proc.destroy();
    }

    function _parseProviderOutput(pfx, text) {
        const meta = _prefixMeta[pfx];
        const fallbackIcon = meta?.icon ?? "apps";
        const lines = String(text ?? "").split(/\r?\n/);
        const rows = [];

        for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            if (line.length === 0) continue;
            const cols = line.split("\t");
            const title = cols[0] ?? "";
            if (title === "") continue;
            const subtitle = cols[1] ?? "";
            const icon = (cols[2] ?? "").trim();
            const cmd = cols[3] ?? "";
            const keywords = cols[4] ?? "";

            rows.push({
                title: title,
                subtitle: subtitle,
                keywords: keywords,
                item: {
                    id: "prov:" + pfx + ":" + i,
                    title: title,
                    subtitle: subtitle,
                    icon: icon !== "" ? icon : fallbackIcon,
                    iconKind: icon !== "" ? "app" : "symbol",
                    badge: "",
                    actionKind: "shell",
                    actionData: cmd
                }
            });
        }
        return rows;
    }

    function _applyFilteredProviderRows(rows, q) {
        const qLower = q.toLowerCase();
        if (qLower === "") {
            results = rows.map(r => r.item);
            selectedIndex = 0;
            return;
        }
        const scored = [];
        for (let i = 0; i < rows.length; i++) {
            const r = rows[i];
            const s = Math.max(
                _matchScore(qLower, r.title),
                _matchScore(qLower, r.subtitle) * 0.70,
                _matchScore(qLower, r.keywords) * 0.65
            );
            if (s <= 0) continue;
            scored.push({ score: s, idx: i, item: r.item });
        }
        scored.sort((a, b) => b.score - a.score || a.idx - b.idx);
        results = scored.map(x => x.item);
        selectedIndex = 0;
    }

    // ---- Matching, math, frecency, and icon helpers --------------------------------------
    function _substrScoreLower(qLower, t) {
        if (!qLower || !t) return 0;
        const idx = t.indexOf(qLower);
        if (idx < 0) return 0;
        if (idx === 0) return 450;
        const prev = t[idx - 1];
        if (prev === " " || prev === "-" || prev === "_" || prev === "." || prev === "/") return 350;
        return 220;
    }

    function _substrScore(qLower, text) {
        if (!qLower || !text) return 0;
        return _substrScoreLower(qLower, String(text).toLowerCase());
    }

    function _matchScoreLower(qLower, t) {
        if (!t) return 0;
        if (t === qLower) return 1000;
        if (t.startsWith(qLower)) return 600 - Math.min(100, t.length - qLower.length);

        const idx = t.indexOf(qLower);
        if (idx > 0) {
            const prev = t[idx - 1];
            if (prev === " " || prev === "-" || prev === "_" || prev === "." || prev === "/") {
                return 380 - Math.min(60, idx);
            }
            return 220 - Math.min(80, idx);
        }

        if (qLower.length < 2) return 0;
        // Fuzzy subsequence match
        let qi = 0;
        let streak = 0;
        let bonus = 0;
        for (let ti = 0; ti < t.length && qi < qLower.length; ti++) {
            if (t[ti] === qLower[qi]) {
                streak++;
                bonus += streak * 10;
                if (ti === 0 || t[ti - 1] === " " || t[ti - 1] === "-" || t[ti - 1] === "_") {
                    bonus += 18;
                }
                qi++;
            } else {
                streak = 0;
            }
        }
        if (qi === qLower.length) {
            return Math.min(180, 45 + bonus - Math.min(35, t.length - qLower.length));
        }
        return 0;
    }

    function _matchScore(qLower, text) {
        if (!text) return 0;
        return _matchScoreLower(qLower, String(text).toLowerCase());
    }

    function _evalInlineMath(raw) {
        const s = String(raw ?? "").trim();
        if (s.length < 2 || s.length > 120) return "";
        if (!/[0-9]/.test(s)) return "";
        if (/^[+-]?\d+(?:\.\d+)?$/.test(s)) return "";
        if (!/[+\-*/^%(]/.test(s)) return "";

        // Support "15% of 240"
        let expr = s.replace(/(\d+(?:\.\d+)?)\s*%\s*of\s+/gi, "(($1)/100)*");
        expr = expr.replace(/\^/g, "**");

        const mathMap = {
            pi: "Math.PI",
            e: "Math.E",
            sqrt: "Math.sqrt",
            abs: "Math.abs",
            sin: "Math.sin",
            cos: "Math.cos",
            tan: "Math.tan",
            asin: "Math.asin",
            acos: "Math.acos",
            atan: "Math.atan",
            log: "Math.log10",
            log10: "Math.log10",
            ln: "Math.log",
            exp: "Math.exp",
            pow: "Math.pow",
            floor: "Math.floor",
            ceil: "Math.ceil",
            round: "Math.round",
            min: "Math.min",
            max: "Math.max"
        };

        // Strict tokenizer: only numbers, operators, parens, commas, whitespace, and whitelisted Math names.
        const tokenRe = /\s+|(?:\d+(?:\.\d+)?|\.\d+)|[+\-*/%(),]|[a-zA-Z_][a-zA-Z0-9_]*/g;
        let rebuilt = "";
        let lastIndex = 0;
        let match;
        while ((match = tokenRe.exec(expr)) !== null) {
            if (match.index !== lastIndex) return "";
            lastIndex = tokenRe.lastIndex;
            const tok = match[0];
            if (/^[a-zA-Z_]/.test(tok)) {
                const mapped = mathMap[tok.toLowerCase()];
                if (!mapped) return "";
                rebuilt += mapped;
            } else {
                rebuilt += tok;
            }
        }
        if (lastIndex !== expr.length) return "";

        try {
            const fn = Function('"use strict"; return (' + rebuilt + ');');
            const val = fn();
            if (typeof val !== "number" || !isFinite(val)) return "";
            const rounded = Math.abs(val - Math.round(val)) < 1e-10
                ? Math.round(val)
                : Number(val.toPrecision(12));
            return String(rounded);
        } catch (e) {
            return "";
        }
    }

    function _frecencyBoost(id, nowMs) {
        const rec = _frecency[id];
        if (!rec || !rec.count) return 0;
        const now = nowMs ?? Date.now();
        const ageDays = Math.max(0, (now - (rec.last ?? 0)) / 86400000);
        const decay = 1 / (1 + ageDays / 14);
        return Math.min(260, Math.log2(rec.count + 1) * 50 * decay);
    }

    function _bumpFrecency(id) {
        if (!id) return;
        const next = Object.assign({}, _frecency);
        const prev = next[id] ?? { count: 0, last: 0 };
        next[id] = { count: (prev.count ?? 0) + 1, last: Date.now() };
        _frecency = next;
        frecencyFile.setText(JSON.stringify(_frecency));
    }

    function _normAddr(a) {
        return String(a ?? "").replace(/^0x/i, "").toLowerCase();
    }

    function _resolveAppIcon(appId) {
        if (!appId) return "";
        if (appId in _iconCache) return _iconCache[appId];
        const lower = appId.toLowerCase();
        const candidates = [
            DesktopEntries.byId(appId)?.icon,
            DesktopEntries.byId(lower)?.icon,
            DesktopEntries.heuristicLookup(appId)?.icon,
            appId,
            lower
        ];
        let resolved = "";
        for (let i = 0; i < candidates.length; i++) {
            const name = candidates[i];
            if (!name) continue;
            if (Quickshell.iconPath(name, true).length > 0) { resolved = name; break; }
        }
        _iconCache[appId] = resolved;
        return resolved;
    }

    function _parseCommands(text) {
        const lines = String(text ?? "").split(/\r?\n/);
        const list = [];
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i].trim();
            if (line === "" || line.startsWith("#")) continue;
            const cols = lines[i].split("\t");
            const title = (cols[0] ?? "").trim();
            const cmd = (cols[3] ?? "").trim();
            if (title === "" || cmd === "") continue;
            const subtitle = (cols[1] ?? "").trim();
            const keywords = (cols[4] ?? "").trim();
            const filterMatch = cmd.match(/rofi-launch\s+--filter\s+"([:;=?@/!>])"/);
            list.push({
                title: title,
                titleLower: title.toLowerCase(),
                subtitle: subtitle,
                subtitleLower: subtitle.toLowerCase(),
                icon: (cols[2] ?? "").trim(),
                cmd: cmd,
                keywords: keywords,
                keywordsLower: keywords.toLowerCase(),
                prefixTarget: filterMatch ? filterMatch[1] : ""
            });
        }
        _commands = list;
        if (open && prefix === "" && query.trim() !== "") _refreshDefault();
    }

    function _parseEmojis(text) {
        const lines = String(text ?? "").split(/\r?\n/);
        const list = [];
        const byGlyph = {};
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            if (line.length === 0) continue;
            const cols = line.split("\t");
            const glyph = cols[0] ?? "";
            const group = cols[1] ?? "";
            const name = cols[3] ?? "";
            const kw = cols[4] ?? "";
            if (glyph === "" || name === "") continue;
            const entry = {
                glyph: glyph,
                group: group,
                groupLower: group.toLowerCase(),
                name: name,
                nameLower: name.toLowerCase(),
                kwLower: kw.toLowerCase()
            };
            list.push(entry);
            byGlyph[glyph] = entry;
        }
        _emojis = list;
        _emojiByGlyph = byGlyph;
        _emojisLoaded = true;
        if (open && prefix === ":") _refreshEmoji();
    }

    // ---- Async file I/O, timers, and process factory -------------------------------------
    FileView {
        id: commandsFile
        path: root._commandsPath
        blockLoading: false
        watchChanges: true
        printErrors: false
        onLoaded: root._parseCommands(text())
        onFileChanged: reload()
    }

    FileView {
        id: frecencyFile
        path: root._frecencyPath
        blockLoading: false
        atomicWrites: true
        blockWrites: false
        printErrors: false
        onLoaded: {
            try {
                const parsed = JSON.parse(text());
                if (parsed && typeof parsed === "object") root._frecency = parsed;
            } catch (e) {}
        }
    }

    FileView {
        id: emojiFile
        blockLoading: false
        watchChanges: false
        printErrors: false
        onLoaded: root._parseEmojis(text())
        onLoadFailed: {
            root._emojisLoaded = true;
            if (root.open && root.prefix === ":") root._refreshEmoji();
        }
    }

    Timer {
        id: providerDebounce
        interval: 70
        repeat: false
        onTriggered: {
            if (root.open && root._prefixMeta[root.prefix]?.kind === "provider") {
                root._runProvider(root.prefix, root.query.trim());
            }
        }
    }

    Component {
        id: providerProcComp
        Process {
            id: proc
            property int gen: 0
            property string pfx: ""
            property bool cacheable: false
            property string output: ""
            property bool streamDone: false
            property bool exited: false
            property bool finished: false

            function maybeFinish() {
                if (finished) return;
                if (streamDone && exited) {
                    finished = true;
                    root._onProviderFinished(proc);
                }
            }

            stdout: StdioCollector {
                onStreamFinished: {
                    proc.output = text;
                    proc.streamDone = true;
                    proc.maybeFinish();
                }
            }

            onExited: {
                proc.exited = true;
                proc.maybeFinish();
            }

            property Timer guard: Timer {
                interval: 8000
                running: true
                onTriggered: {
                    if (!proc.finished) {
                        proc.streamDone = true;
                        proc.exited = true;
                        proc.maybeFinish();
                    }
                }
            }
        }
    }

    // ---- Shortcuts & IPC -----------------------------------------------------------------
    GlobalShortcut {
        appid: "verticalshell"
        name: "launch"
        description: "VerticalShell App Launcher"
        onPressed: root.toggle()
    }

    IpcHandler {
        target: "launcher"
        function toggle(): void { root.toggle() }
        function show(): void { root.show() }
        function hide(): void { root.hide() }
    }
}
