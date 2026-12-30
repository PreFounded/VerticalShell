pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs

// Glow colours sampled from the live wallpaper (scripts/palette.py), for things that light up
// on the black: the desktop visualizer, accents.
//   a, b, c  three dominant vivid hues, lifted to glow on black (a = most present)
//   base     a deep tint of `a`
// Wallpaper path priority:
//   1. Config.wallpaper.path (explicit override in ~/.config/verticalshell/config.json)
//   2. ~/.cache/current-wallpaper (plain text file with path)
// Colours glide to the new palette instead of snapping.
Singleton {
    id: root

    property string _cacheWall: ""
    readonly property string _cfgWall: Config.expandPath(Config.wallpaper.path)
    readonly property string wallpaper: _cfgWall || _cacheWall

    // Non-animated target colors (for consumers like NotebookStore.inks that should not
    // recompute at 60 FPS during a wallpaper fade).
    property color rawA: "#9fb4ff"
    property color rawB: "#c6a8ff"
    property color rawC: "#ffb3c8"

    property color a: rawA
    property color b: rawB
    property color c: rawC
    property color base: "#151a2e"
    Behavior on a { ColorAnimation { duration: 900 } }
    Behavior on b { ColorAnimation { duration: 900 } }
    Behavior on c { ColorAnimation { duration: 900 } }
    Behavior on base { ColorAnimation { duration: 900 } }

    property bool _pending: false
    property bool _booted: false
    function _isVideo(path) {
        return /\.(mp4|mkv|webm|mov|m4v|avi|gif)$/i.test(String(path ?? ""));
    }
    function refresh() {
        if (wallpaper === "") return;
        if (sampler.running) _pending = true;
        else sampler.running = true;
    }
    onWallpaperChanged: {
        refresh();
        if (_booted && _isVideo(wallpaper)) again.restart();
        else again.stop();
        if (wallpaper !== "") _booted = true;
    }

    FileView {
        id: cacheWall
        path: Quickshell.env("HOME") + "/.cache/current-wallpaper"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            const p = text().trim();
            if (p !== "") root._cacheWall = p;
        }
    }

    // the mpvpaper thumbnail can land a moment after a video wallpaper flips: sample again shortly after
    Timer { id: again; interval: 2500; onTriggered: root.refresh() }

    Process {
        id: sampler
        command: ["python3", "-I", Quickshell.shellDir + "/scripts/palette.py", root.wallpaper]
        onRunningChanged: if (!running && root._pending) { root._pending = false; running = true; }
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const j = JSON.parse(text);
                    if (j.source !== root.wallpaper || !j.colors || j.colors.length < 3) return;
                    root.rawA = j.colors[0];
                    root.rawB = j.colors[1];
                    root.rawC = j.colors[2];
                    root.base = j.base;
                } catch (e) {}
            }
        }
    }
}
