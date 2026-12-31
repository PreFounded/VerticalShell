pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.Notifications

// verticalshell owns org.freedesktop.Notifications (end4's server is switched off).
// Public API (stable, other verticalshell parts may read it):
//   dnd         = focus mode: no popups except critical
//   list        = everything not dismissed, newest first (wrappers, see Wrapper below)
//   popups      = what the top-right pocket is showing right now (wrappers)
//   count       = list.length
//   groups      = list grouped by app (Group objects: key, items newest first, latest, size),
//                 newest group first; popupGroups = the same for popups. Group objects keep
//                 their identity while the app has notifications, so views animate in place.
//   activate(w) = what a click does: invoke the "default" action, else focus the app's window;
//                 then the notification is dismissed
//   dismiss(w), dismissAll(ws), hidePopup(w), hidePopups(ws), clearAll()
Singleton {
    id: root

    property bool dnd: false
    property var list: []
    property var popups: []
    property real popupLife: 1          // time left of the only popup showing (1 with several, or none)
    readonly property int count: list.length
    readonly property int maxList: 100
    readonly property int maxPopups: 4
    readonly property int defaultTimeout: 6000

    property var groups: []
    property var popupGroups: []
    property var _listCache: ({})
    property var _popupCache: ({})
    onListChanged: groups = regroup(list, _listCache)
    onPopupsChanged: popupGroups = regroup(popups, _popupCache)

    function groupKey(w) { return (w.desktopEntry.length ? w.desktopEntry : w.appName).toLowerCase() }
    // src (newest first) -> groups (newest first), reusing cached Group objects per app
    function regroup(src, cache) {
        const byKey = {};
        const order = [];
        for (const w of src) {
            const k = groupKey(w);
            if (!byKey[k]) { byKey[k] = []; order.push(k); }
            byKey[k].push(w);
        }
        const out = [];
        for (const k of order) {
            let g = cache[k];
            if (!g) { g = groupComp.createObject(root, { key: k }); cache[k] = g; }
            g.gen += 1;
            g.emptyScheduled = false;
            const items = byKey[k];
            const same = g.items.length === items.length && items.every((w, i) => g.items[i] === w);
            if (!same) g.items = items;
            out.push(g);
        }
        // Groups that just became empty keep their last items through the exit animation (~800 ms),
        // then clear g.items = [] after 1000 ms so destroyed Wrapper references do not linger.
        for (const k in cache) {
            const g = cache[k];
            if (!byKey[k] && g && g.items.length > 0 && !g.emptyScheduled) {
                g.emptyScheduled = true;
                clearGroupLater.createObject(root, { target: g, expectedGen: g.gen });
            }
        }
        return out;
    }

    // left click: default action if it has one, else raise the app's window. Acted on = done.
    function activate(w) {
        if (!w) return;
        const def = w.actions.find(a => a.identifier === "default");
        if (def) {
            def.invoke();        // closes it unless resident (Quickshell)
            if (w.notif) dismiss(w);
            return;
        }
        focusApp(w);
        dismiss(w);
    }
    // focuswindow by class: desktop entry id, its StartupWMClass, then the app name. Exact
    // (case-insensitive) class match first, most recently focused wins; then a substring match.
    // Looks up Hyprland.toplevels.values directly (zero subprocesses), falling back to hyprctl+jq only if needed.
    function focusApp(w) {
        const e = w.desktopEntry.length ? DesktopEntries.byId(w.desktopEntry) : null;
        const cands = [w.desktopEntry, e?.startupClass ?? "", w.appName, w.appName.replace(/\s+/g, "-")]
            .map(s => s.replace(/\.desktop$/, "").toLowerCase())
            .filter((s, i, a) => s.length > 0 && a.indexOf(s) === i);
        if (cands.length === 0) return;

        const toplevels = Hyprland.toplevels.values;
        const findMatch = exact => {
            for (const cand of cands) {
                let best = null;
                let bestHistory = Infinity;
                for (let i = 0; i < toplevels.length; i++) {
                    const t = toplevels[i];
                    if (!t) continue;
                    const ipc = t.lastIpcObject;
                    if (ipc && ipc.mapped === false) continue;
                    const cls = String(t.wayland?.appId ?? ipc?.class ?? "").toLowerCase();
                    const initCls = String(ipc?.initialClass ?? "").toLowerCase();
                    const hit = exact
                        ? (cls === cand || initCls === cand)
                        : ((cls !== "" && cls.includes(cand)) || (initCls !== "" && initCls.includes(cand)));
                    if (!hit) continue;
                    const fh = typeof ipc?.focusHistoryID === "number" ? ipc.focusHistoryID : 999999;
                    if (fh < bestHistory) {
                        bestHistory = fh;
                        best = t;
                    }
                }
                if (best) return best;
            }
            return null;
        };

        const hit = findMatch(true) ?? findMatch(false);
        if (hit && hit.address) {
            const addr = String(hit.address).replace(/^0x/i, "");
            if (addr !== "") {
                Hyprland.dispatch(`hl.dsp.focus({ window = "address:0x${addr}" })`);
                return;
            }
        }
        focusProc.createObject(root, { command: ["sh", "-c", root.focusScript, "focus", ...cands] });
    }
    readonly property string focusScript: `
c=$(hyprctl clients -j) || exit 1
pick() {
  printf '%s' "$c" | jq -r --arg w "$1" --arg m "$2" '
    [.[] | select(.mapped) | select(
      ([.class, .initialClass] | map(ascii_downcase)) as $k |
      if $m == "exact" then any($k[]; . == $w)
      else any($k[]; contains($w)) end)]
    | sort_by(.focusHistoryID) | .[0].address // empty'
}
for mode in exact loose; do
  for w in "$@"; do
    a=$(pick "$w" "$mode")
    [ -n "$a" ] && exec hyprctl dispatch 'hl.dsp.focus({ window = "address:'"$a"'" })'
  done
done`

    function hidePopups(ws) { popups = popups.filter(p => !ws.includes(p)) }
    function dismissAll(ws) { ws.slice().forEach(w => dismiss(w)) }

    // ticks so "now / 3m / 1h" labels stay fresh — gated on active popups or open inbox
    property bool ageActive: false
    property real now: Date.now()
    onAgeActiveChanged: if (ageActive) now = Date.now()
    Timer {
        interval: 30000
        running: root.popups.length > 0 || root.ageActive
        repeat: true
        onTriggered: root.now = Date.now()
    }

    function ago(t) {
        const s = Math.max(0, (root.now - t) / 1000);
        if (s < 60) return "now";
        if (s < 3600) return `${Math.floor(s / 60)}m`;
        if (s < 86400) return `${Math.floor(s / 3600)}h`;
        return `${Math.floor(s / 86400)}d`;
    }

    function hidePopup(w) { popups = popups.filter(p => p !== w) }
    function dismiss(w) {
        if (!w) return;
        if (w.notif) w.notif.dismiss();   // fires closed, which calls drop()
        else drop(w);
    }
    property var _undoStash: []
    readonly property int undoCount: _undoStash.length
    Timer {
        id: undoTimer
        interval: 5000
        onTriggered: root._commitUndoStash()
    }
    function _commitUndoStash() {
        const stashed = _undoStash;
        _undoStash = [];
        stashed.forEach(w => {
            if (w.notif) w.notif.dismiss();
            else Qt.callLater(() => destroyLater.createObject(root, { target: w }));
        });
    }
    function clearAll() {
        if (list.length === 0) return;
        _commitUndoStash();
        _undoStash = list.slice();
        popups = [];
        list = [];
        undoTimer.restart();
    }
    function undoClear() {
        if (_undoStash.length === 0) return;
        undoTimer.stop();
        const restored = _undoStash;
        _undoStash = [];
        list = [...list, ...restored];
    }
    function drop(w) {
        w.freeze();
        popups = popups.filter(p => p !== w);
        list = list.filter(p => p !== w);
        // let the exit animation finish before the object goes
        Qt.callLater(() => destroyLater.createObject(root, { target: w }));
    }

    NotificationServer {
        id: server
        keepOnReload: false
        actionsSupported: true
        bodySupported: true
        bodyMarkupSupported: false
        bodyHyperlinksSupported: false
        imageSupported: true
        persistenceSupported: true

        onNotification: n => {
            n.tracked = true;
            const ts = Date.now();
            root.now = ts;
            const w = wrapper.createObject(root, { notif: n, time: ts });
            n.closed.connect(() => root.drop(w));
            const nextList = [w, ...root.list];
            if (nextList.length > root.maxList) {
                const overflow = nextList.slice(root.maxList);
                root.list = nextList.slice(0, root.maxList);
                for (const old of overflow) root.dismiss(old);
            } else {
                root.list = nextList;
            }
            if (!root.dnd || w.critical)
                root.popups = [w, ...root.popups].slice(0, root.maxPopups);
        }
    }

    component Wrapper: QtObject {
        id: w
        property Notification notif
        property real time
        // live while the notification exists; frozen to plain values when it closes, so the
        // exit animation still has something to show
        property string appName: notif?.appName ?? ""
        property string desktopEntry: notif?.desktopEntry ?? ""
        property string summary: notif?.summary ?? ""
        property string body: notif?.body ?? ""
        property string image: notif?.image ?? ""
        property string icon: {
            const i = notif?.appIcon ?? "";
            if (i.length === 0) {
                const e = DesktopEntries.byId(notif?.desktopEntry ?? "");
                return e?.icon ? Quickshell.iconPath(e.icon, true) : "";
            }
            return i.startsWith("/") || i.includes("://") ? i : Quickshell.iconPath(i, true);
        }
        property bool critical: notif?.urgency === NotificationUrgency.Critical
        property int timeout: {
            const t = notif?.expireTimeout ?? -1;
            return critical ? 0 : (t > 0 ? t : root.defaultTimeout);
        }
        property var actions: notif?.actions ?? []

        function freeze() {
            appName = appName; desktopEntry = desktopEntry; summary = summary; body = body; image = image;
            icon = icon; critical = critical; timeout = timeout; actions = [];
            notif = null;
        }
    }
    Component { id: wrapper; Wrapper {} }

    // one app's notifications (see groups / popupGroups)
    component Group: QtObject {
        property string key
        property var items: []                 // wrappers, newest first, never empty while listed
        property int gen: 0
        property bool emptyScheduled: false
        readonly property var latest: items.length > 0 ? items[0] : null
        readonly property int size: items.length
    }
    Component { id: groupComp; Group {} }
    Component {
        id: clearGroupLater
        Timer {
            property QtObject target
            property int expectedGen: 0
            interval: 1000
            running: true
            onTriggered: {
                if (target && target.gen === expectedGen) {
                    target.items = [];
                    target.emptyScheduled = false;
                }
                destroy();
            }
        }
    }
    Component {
        id: focusProc
        Process {
            running: true
            onExited: destroy()
        }
    }
    Component {
        id: destroyLater
        Timer {
            property QtObject target
            interval: 800; running: true
            onTriggered: { target?.destroy(); destroy() }
        }
    }
}
