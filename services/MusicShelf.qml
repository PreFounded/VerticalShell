pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick
import qs

// The music shelf: our songs as a row of covers in the notch, for the keyboard, from anywhere.
//   Super+\                      opens it on the current song; again closes it
//   hold Super, keep tapping \   flips on like Alt+Tab, letting go of Super plays the one in front
//   Super+Shift+\                the same, backwards
// To the right: what comes next, then favorites, most played, everything else. To the left: what
// came before. The row is a ring and stands still while it is open. Look: bar/NotchShelf.qml.
// Letting go of Super is seen through the transparent bind on verticalshell:super (docs/CUSTOMIZATION.md);
// without it Enter plays and Esc closes.
Singleton {
    id: root

    property bool open: false
    property var order: []              // song ids, order[0] is the song it opened on
    property int pos: 0                 // which one is in front; unbounded, the row is a ring
    readonly property int n: order.length
    readonly property int sel: n > 0 ? ((pos % n) + n) % n : 0
    readonly property string selId: order[sel] ?? ""
    readonly property var song: Music.byId[selId] ?? null
    property var _ends: ({ next: 0, fav: 0, most: 0, rest: 0 })

    property bool held: false           // Super has been down since it opened
    property bool _moved: false
    property bool handover: false       // typing goes on into the launcher until that has the keyboard

    signal stepped(int dir)
    signal picked()                     // the song in front was started
    signal linedUp()
    signal refused(string why)

    readonly property string section: {
        if (sel === 0 && selId === Music.state.id) return Music.playing ? "Playing" : "Last played";
        if (sel < _ends.next) return "Up next";
        if (sel < _ends.fav) return "Favorites";
        if (sel < _ends.most) return "Most played";
        return sel < _ends.rest ? "All songs" : "Earlier";
    }

    function show(byKey) {
        if (open) return;
        if (!Music.ready) {
            Music.reconnect();
            if (Music.enabled) refused("No music yet");
            return;
        }
        const seen = {}, out = [], ends = {};
        const add = ids => { for (const id of ids) if (id && Music.byId[id] && !seen[id]) { seen[id] = true; out.push(id); } };
        // the songs before this one end the ring, so they lie to the left; claim them first
        const cur = Music.byId[Music.state.id] ? Music.state.id : "";
        const next = Music.state.next ?? [];
        const past = (Music.state.past ?? []).filter((id, i, l) => id !== cur && !next.includes(id) && l.lastIndexOf(id) === i && Music.byId[id]);
        for (const id of past) seen[id] = true;
        add([cur]);
        add(next); ends.next = out.length;
        add(Music.favorites); ends.fav = out.length;
        add(Music.mostPlayed); ends.most = out.length;
        add(Music.newest); ends.rest = out.length;
        for (const id of past) out.push(id);
        _ends = ends;
        order = out;
        pos = 0;
        held = byKey === true;
        _moved = false;
        handover = false;
        open = true;
    }
    function hide() { open = false; held = false; }

    function step(d) {
        if (!open || n < 2) return;
        pos += d;
        _moved = true;
        stepped(d);
    }
    function goTo(p) {
        if (p === pos) return;
        const d = p > pos ? 1 : -1;
        pos = p;
        _moved = true;
        stepped(d);
    }

    // play what is in front; a song from the queue takes the queue along
    function commit() {
        if (!open) return;
        const id = selId, at = (Music.state.next ?? []).indexOf(id);
        if (id === Music.state.id) { if (!Music.playing) Music.toggle(); }
        else if (sel < _ends.next && at >= 0) Music.skip(at);
        else if (id !== "") Music.play(id);
        picked();
        hide();
    }
    function lineUp() {
        if (!open || selId === "" || selId === Music.state.id) return;
        Music.playNext(selId);
        linedUp();
    }

    function shortcut(d) {
        if (!Music.enabled) return;
        if (!open) show(true);
        else if (held) step(d);
        else hide();
    }
    // from the notch's own Super shortcut (NotchTriggers.qml)
    function superReleased() {
        if (!held) return;
        held = false;
        if (open && _moved) commit();
    }

    // typing looks for a song: on into the launcher, which has the search
    function search(text) {
        if (handover) { Launcher.setInput(Launcher.query + text); return; }
        handover = true;
        handoverTimer.restart();
        hide();
        Launcher.showIn("\\", text);
    }
    Timer { id: handoverTimer; interval: 450; onTriggered: root.handover = false }

    GlobalShortcut {
        appid: "verticalshell"
        name: "shelf"
        description: "Music shelf in the notch"
        onPressed: root.shortcut(1)
    }
    GlobalShortcut {
        appid: "verticalshell"
        name: "shelfBack"
        description: "Music shelf, backwards"
        onPressed: root.shortcut(-1)
    }
    IpcHandler {
        target: "shelf"
        function toggle(): void { if (root.open) root.hide(); else root.show(false) }
        function close(): void { root.hide() }
        function next(): void { root.step(1) }
        function prev(): void { root.step(-1) }
        function play(): void { root.commit() }
        function status(): string {
            return JSON.stringify({ open: root.open, sel: root.sel, n: root.n, title: root.song?.title ?? "", section: root.section, held: root.held });
        }
    }
}
