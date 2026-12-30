pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs

// Which day-plan items are local-only, read from the same config the CLI uses
// (~/.config/verticalshell-day/config.json). The snapshot rows do not say whether an item is habit-backed,
// and the CLI rejects untick for habit-backed and required/locked items, so the Board and Gate only offer
// untick for ids listed here. Anything unreadable means nothing is untickable (safe default).
Singleton {
    id: root

    property var localIds: []
    // The dawn's look (config key "dawn_style"): "clean" (DawnClean.qml, default) or "sunrise" (Dawn.qml, the
    // sunrise tree). Anything else reads as "clean". VERTICALSHELL_DAWN_STYLE overrides it (test harness only).
    property string dawnStyleCfg: "clean"
    readonly property string dawnStyle: {
        const env = Quickshell.env("VERTICALSHELL_DAWN_STYLE") ?? "";
        const s = env !== "" ? env : root.dawnStyleCfg;
        return s === "sunrise" ? "sunrise" : "clean";
    }

    // Cached font-family lookups (Qt.fontFamilies() called once for Board, BoardTop, Gate)
    readonly property var _fontList: Qt.fontFamilies()
    readonly property bool _hasInterDisplay: _fontList.indexOf("Inter Display") >= 0
    readonly property bool _hasInter: _fontList.indexOf("Inter") >= 0
    readonly property string _wantClockFont: Quickshell.env("BOARD_CLOCK_FONT") || "Chicle"
    readonly property bool _hasClockFont: _fontList.indexOf(_wantClockFont) >= 0
    readonly property string fDisplay: _hasInterDisplay ? "Inter Display" : Theme.font
    readonly property string fText: _hasInter ? "Inter" : Theme.font
    readonly property string clockFont: _hasClockFont ? _wantClockFont : fDisplay

    function untickable(id) {
        return root.localIds.indexOf(String(id)) >= 0;
    }

    function _extractLocalIds(cfg) {
        const ids = [];
        for (const phase of (cfg?.phases ?? [])) {
            for (const item of (phase?.items ?? [])) {
                if (!item || typeof item.id !== "string") continue;
                if (item.source === "todo" || item.required === true || item.locked === true || item.untickable === false) continue;
                if (item.habit) continue;   // habit-backed: the tracker owns it, no untick
                ids.push(item.id);
            }
        }
        return ids;
    }

    function parse(text) {
        return _extractLocalIds(JSON.parse(text));
    }

    FileView {
        path: Quickshell.env("HOME") + "/.config/verticalshell-day/config.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const cfg = JSON.parse(text());
                root.localIds = root._extractLocalIds(cfg);
                const st = cfg?.dawn_style;
                root.dawnStyleCfg = typeof st === "string" ? st : "clean";
            } catch (e) {
                root.localIds = [];
                root.dawnStyleCfg = "clean";
            }
        }
        onLoadFailed: { root.localIds = []; root.dawnStyleCfg = "clean"; }
    }
}
