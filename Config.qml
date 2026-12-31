pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// User configuration for VerticalShell, loaded from ~/.config/verticalshell/config.json with live reload.
// Generic defaults live here so anyone can clone VerticalShell and get a working desktop shell
// out of the box without personal hosts, coordinates, or bespoke scripts.
Singleton {
    id: root

    readonly property string configPath: Quickshell.env("VERTICALSHELL_CONFIG") || (Quickshell.env("HOME") + "/.config/verticalshell/config.json")
    property bool loaded: false

    // Helper: expand leading "~/" to $HOME
    function expandPath(p) {
        const s = String(p ?? "").trim();
        if (s === "") return "";
        if (s === "~") return Quickshell.env("HOME");
        if (s.startsWith("~/")) return Quickshell.env("HOME") + s.slice(1);
        return s;
    }

    // ---- Defaults (generic, portable, zero personal values) ------------------------------
    readonly property var _defaultModules: ({
        // Core desktop shell features: ON by default
        frame: true,
        desktop: true,
        notifs: true,
        leftPocket: true,
        rightPocket: true,
        todos: true,
        wsdial: true,
        capture: true,
        notebook: true,
        // Personal / bespoke integrations: OFF by default
        board: false,  // Optional portrait-monitor dashboard (OFF by default for single-screen laptops)
        gate: false,
        water: false,
        eyes: false,
        lab: false,
        lifeStats: false,
        claudeUsage: false,
        agyUsage: false,
        music: false
    })

    readonly property var _defaultTheme: ({
        font: "",
        fontMono: "",
        accent: "",
        frame: -1,
        frameRadius: -1,
        barHeight: -1,
        rounding: -1,
        reducedMotion: false,
        pockets: "smooth",     // how the bottom pockets open: "smooth" or "classic"
        dayStart: "06:00",
        dayEnd: "22:00"
    })

    // the notch: glow = strength of the light on its edge (0 = off), states = the two-second
    // "it switched" moments (focus, charger, output, mic, lab), media = new track
    readonly property var _defaultNotch: ({
        glow: 1,
        states: true,
        media: true
    })

    // songs from a Navidrome (Subsonic) server, played by scripts/music/musicd.py; only with
    // modules.music. The player reads this section itself.
    readonly property var _defaultMusic: ({
        url: "",
        loginFile: "~/.config/verticalshell/music-login.json",
        loginCommand: "",
        cacheMB: 2048
    })

    readonly property var _defaultLocation: ({
        lat: null,
        lng: null
    })

    readonly property var _defaultMonitors: ({
        primary: "",
        board: ""
    })

    readonly property var _defaultHomelab: ({
        name: "",
        healthUrl: "",
        wakeUrl: "",
        wolMac: "",
        sshHost: "",
        lifeApiHost: ""
    })

    readonly property var _defaultWallpaper: ({
        path: "",
        dir: "~/Pictures/Wallpapers"
    })

    readonly property var _defaultPerformance: ({
        softwareRenderer: false,
        lowPower: false,
        desktopWhenOccupied: false,
        ddcutil: false
    })

    readonly property var _defaultCommands: ({
        terminal: "kitty",
        setWallpaper: "",
        atlasToggle: "",
        haven: ""
    })

    // ---- Live merged properties ----------------------------------------------------------
    property var modules: _mergeBools(_defaultModules, null, "modules")
    readonly property bool leftPocketActive: modules.leftPocket && (modules.todos || modules.lifeStats || modules.claudeUsage || modules.agyUsage)
    property var performance: _mergeBools(_defaultPerformance, null, "performance")
    property var theme: _merge(_defaultTheme, null)
    property var notch: _merge(_defaultNotch, null)
    property var music: _merge(_defaultMusic, null)
    property var location: _merge(_defaultLocation, null)
    property var monitors: _merge(_defaultMonitors, null)
    property var homelab: _merge(_defaultHomelab, null)
    property var wallpaper: _merge(_defaultWallpaper, null)
    property var commands: _merge(_defaultCommands, null)

    function _toBool(v, fallback, key, section) {
        if (typeof v === "boolean") return v;
        if (typeof v === "number") return v !== 0;
        if (typeof v === "string") {
            const s = v.trim().toLowerCase();
            if (s === "true" || s === "1" || s === "yes") return true;
            if (s === "false" || s === "0" || s === "no" || s === "") return false;
        }
        const prefix = section ? (section + ".") : "modules.";
        console.warn("[Config] invalid boolean for " + prefix + key + ": " + JSON.stringify(v) + " (using " + fallback + ")");
        return fallback;
    }

    function _mergeBools(defaults, override, section) {
        const out = {};
        const hasOverride = override && typeof override === "object";
        if (hasOverride) {
            for (const k in override) {
                if (k.startsWith("_")) continue;
                if (!(k in defaults))
                    console.warn("[Config] unknown key in config.json: " + section + "." + k);
            }
        }
        for (const k in defaults) {
            out[k] = (hasOverride && override[k] !== undefined)
                ? _toBool(override[k], defaults[k], k, section)
                : defaults[k];
        }
        return out;
    }

    function _merge(defaults, override, section, allowedLegacy) {
        const out = {};
        const hasOverride = override && typeof override === "object";
        if (hasOverride && section) {
            for (const k in override) {
                if (k.startsWith("_")) continue;
                if (!(k in defaults) && !(allowedLegacy && allowedLegacy.indexOf(k) !== -1))
                    console.warn("[Config] unknown key in config.json: " + section + "." + k);
            }
        }
        for (const k in defaults) {
            out[k] = (hasOverride && override[k] !== undefined)
                ? override[k]
                : defaults[k];
        }
        return out;
    }

    function _reset() {
        modules = _mergeBools(_defaultModules, null, "modules");
        performance = _mergeBools(_defaultPerformance, null, "performance");
        theme = _merge(_defaultTheme, null);
        notch = _merge(_defaultNotch, null);
        music = _merge(_defaultMusic, null);
        location = _merge(_defaultLocation, null);
        monitors = _merge(_defaultMonitors, null);
        homelab = _merge(_defaultHomelab, null);
        wallpaper = _merge(_defaultWallpaper, null);
        commands = _merge(_defaultCommands, null);
    }

    function _apply(raw) {
        try {
            const parsed = JSON.parse(raw);
            if (!parsed || typeof parsed !== "object") { _reset(); return; }
            const knownSections = ["modules", "performance", "theme", "notch", "music", "location", "monitors", "homelab", "wallpaper", "commands"];
            for (const k in parsed) {
                if (k.startsWith("_")) continue;
                if (knownSections.indexOf(k) === -1)
                    console.warn("[Config] unknown top-level key in config.json: " + k);
            }
            modules = _mergeBools(_defaultModules, parsed.modules, "modules");
            performance = _mergeBools(_defaultPerformance, parsed.performance, "performance");
            theme = _merge(_defaultTheme, parsed.theme, "theme");
            notch = _merge(_defaultNotch, parsed.notch, "notch");
            music = _merge(_defaultMusic, parsed.music, "music");
            location = _merge(_defaultLocation, parsed.location, "location");
            monitors = _merge(_defaultMonitors, parsed.monitors, "monitors");
            homelab = _merge(_defaultHomelab, parsed.homelab, "homelab");
            wallpaper = _merge(_defaultWallpaper, parsed.wallpaper, "wallpaper", ["command"]);
            const cmds = _merge(_defaultCommands, parsed.commands, "commands");
            // Backward-compat fallback: if legacy wallpaper.command is set without commands.setWallpaper
            if (!cmds.setWallpaper && parsed.wallpaper && typeof parsed.wallpaper === "object" && parsed.wallpaper.command)
                cmds.setWallpaper = parsed.wallpaper.command;
            commands = cmds;
            loaded = true;
        } catch (e) {
            console.warn("[Config] failed to parse " + configPath + ": " + e.message);
            _reset();
        }
    }

    FileView {
        id: cfgFile
        path: root.configPath
        blockLoading: true
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root._apply(text())
        onLoadFailed: root._reset()
    }
}
