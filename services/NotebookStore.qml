pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs
import "../notebook/ink.js" as Ink

// Notebook data: one two-page spread per day, plus the tool state shared by every canvas.
//
// Disk: ~/.local/state/verticalshell/notebook/YYYY-MM-DD/day.json  (+ img/*.png)
//   saved atomically (FileView writes a temp file and renames), debounced 400 ms after an edit.
//   a day is loaded lazily the first time something asks for it.
//
// Canvas space: the spread is 2*pageW x pageH logical px; the left page is x in [0, pageW),
// the right page [pageW, 2*pageW). Items (all coordinates in spread space):
//   stroke {id,type:"stroke",tool:"pen"|"hl",color,width,pts:[x,y,p,...], dx?,dy?}
//   text   {id,type:"text",x,y,w,text,size,color}
//   image  {id,type:"image",x,y,w,h,rot,file}      file = name inside <day>/img/
//   arrow  {id,type:"arrow",x1,y1,x2,y2,color,from:id|"",to:id|"", width?}
//
// Public API:
//   days (sorted "YYYY-MM-DD" with entries, always incl. today), keptCount, today(), prevDay(d), nextDay(d)
//   refresh(): reconcile days with the disk (on open, never polled)
//   signal imageAdded(day, thumbPath)   thumbPath = absolute path (no file://) of the stored image
//   pageW, pageH, spreadW
//   idsFor(day), getItem(day,id) (copy), rawItem(day,id), itemsFor(day) (live array, do not mutate)
//   addItem(day,item) -> id, updateItem(day,id,patch), removeItem(day,id)
//   beginGroup(day) / endGroup(day): one undo step for everything in between (updates coalesce)
//   undo(day), redo(day), canUndo(day), canRedo(day)
//   addImageFile(day,path), pasteClipboard(day, half) (alias pasteClipboardImage)
//   deleteDay(day)
//   tool ("pen"|"hl"|"erase"|"text"|"arrow"|"select"), colorIndex 0..4, sizeStep 0..4, inks[5],
//   ink (current colour as string), strokeWidth, textSize, eraseRadius, drawing (true while inking)
//   signals structureChanged(day), itemChanged(day,id)
//   imgDir(day), imgUrl(day,file)
Singleton {
    id: root

    readonly property real pageW: 620
    readonly property real pageH: 840
    readonly property real spreadW: pageW * 2
    readonly property string rootDir: Quickshell.env("VERTICALSHELL_NOTEBOOK_DIR") || (Quickshell.env("HOME") + "/.local/state/verticalshell/notebook")

    // ------------------------------------------------------------------ tool state
    property string tool: "pen"
    property int colorIndex: 0
    property int sizeStep: 1
    property bool drawing: false
    property bool captureToNotebook: false      // set by the capture flow (N): next saved shot goes to the notebook (Notebook.captureDay())

    // warm paper white, then the wallpaper's three hues and the complement of the main one, all
    // brought to one lightness so they read evenly on the dark paper and pushed apart in hue so no
    // two look alike (a green wallpaper gives a/b/c that are nearly the same green)
    readonly property var inks: _inkSet(WallPalette.rawA, WallPalette.rawB, WallPalette.rawC)
    function _inkSet(a, b, c) {
        const out = [Qt.rgba(0.96, 0.92, 0.85, 1)];
        const hues = [];
        const hueOf = col => col.hslHue < 0 ? 0.08 : col.hslHue;      // achromatic: a warm hue
        const src = [a, b, c, null];
        for (let i = 0; i < src.length; i++) {
            let h = src[i] ? hueOf(src[i]) : (hueOf(a) + 0.5) % 1;
            const s = src[i] ? src[i].hslSaturation : 0.6;
            const near = x => { const d = Math.abs(x - h); return Math.min(d, 1 - d) < 0.11; };
            for (let g = 0; g < 9 && hues.some(near); g++) h = (h + 0.14) % 1;
            hues.push(h);
            out.push(Qt.hsla(h, Math.max(0.45, Math.min(0.72, s)), 0.70, 1));
        }
        return out;
    }
    readonly property string ink: inks[colorIndex] !== undefined ? String(inks[colorIndex]) : "#f5ebd9"
    property string lastHalf: "right"           // the half that last had the keyboard (Book routes tool keys there)
    readonly property real strokeWidth: [1.5, 2.6, 4, 6, 9][sizeStep]
    readonly property real textSize: [15, 19, 25, 33, 45][sizeStep]
    readonly property real eraseRadius: 8 + sizeStep * 4

    function setTool(t) { tool = t; if (t !== "select") select("", ""); }
    function cycleSize(d) { sizeStep = Math.max(0, Math.min(4, sizeStep + d)); }

    // selection + text editing (shared so both halves of a spread agree)
    property string selDay: ""
    property string selId: ""
    function select(day, id) { selDay = day; selId = id; }
    property bool editing: false
    property string editId: ""        // "" while editing a not-yet-added draft
    property string editDay: ""

    // ------------------------------------------------------------------ days
    property string _today: today()
    property var _has: ({})
    property var days: [_today]
    property int keptCount: 0                   // days that really have something on them (today only if it does)
    signal imageAdded(string day, string thumbPath)
    signal structureChanged(string day)
    signal itemChanged(string day, string id)

    function today() { return Qt.formatDate(new Date(), "yyyy-MM-dd"); }

    function _rebuildDays() {
        const s = {};
        let n = 0;
        for (const k in _has) if (_has[k]) { s[k] = true; n++; }
        s[_today] = true;
        const arr = Object.keys(s).sort();
        if (JSON.stringify(arr) !== JSON.stringify(days)) days = arr;
        if (keptCount !== n) keptCount = n;
    }
    function prevDay(day) {
        let r = "";
        for (const d of days) if (d < day) r = d;
        return r;
    }
    function nextDay(day) {
        for (const d of days) if (d > day) return d;
        return "";
    }
    // Re-read which days exist from the disk (Notebook calls it on every open and at midnight while
    // the book is out; nothing polls). The disk wins: a day deleted behind the store's back drops out
    // of `days` and its cached document is forgotten, unless it holds edits not yet saved.
    function refresh() {
        const t = today();
        if (t !== _today) _today = t;
        _run(["bash", "-c",
            'cd "$1" 2>/dev/null || exit 0; for f in */day.json; do [ -s "$f" ] && grep -q \'"type"\' "$f" && echo "${f%/day.json}"; done',
            "_", rootDir], (code, out) => {
                const disk = {};
                for (const l of out.split("\n")) if (/^\d{4}-\d{2}-\d{2}$/.test(l.trim())) disk[l.trim()] = true;
                const h = {};
                for (const k in disk) h[k] = true;
                const gone = [];
                for (const day in root._docs) {
                    const d = root._docs[day];
                    if (d.dirty || d.group) { h[day] = d.items.length > 0; continue; }
                    if (!disk[day] && d.items.length > 0) gone.push(day);
                }
                for (const day of gone) {
                    const old = root._docs[day];
                    if (old) for (const it of old.items) delete root._textH[it.id];
                    delete root._docs[day];
                    delete root._dirReady[day];
                    const oi = root._docOrder.indexOf(day);
                    if (oi >= 0) root._docOrder.splice(oi, 1);
                }
                root._has = h;
                root._rebuildDays();
                for (const day of gone) root.structureChanged(day);
            });
    }
    Component.onDestruction: flush()

    Connections {
        target: Capture
        function onActiveChanged() { if (Capture.active) root.captureToNotebook = false; }
    }

    // ------------------------------------------------------------------ plumbing
    Component {
        id: procComp
        Process {
            id: p
            property string out: ""
            property int code: -1
            property bool _exited: false
            property bool _got: false
            signal done(int code, string out)
            stdout: StdioCollector { onStreamFinished: { p.out = text; p._got = true; p._check(); } }
            onExited: c => { p.code = c; p._exited = true; p._check(); }
            function _check() { if (_exited && _got) done(code, out); }
        }
    }
    function _run(cmd, cb) {
        const p = procComp.createObject(root, { command: cmd });
        p.done.connect((c, o) => { try { cb(c, o); } finally { p.destroy(); } });
        p.running = true;
    }
    Component { id: readerComp; FileView { blockLoading: true; printErrors: false } }
    Component { id: writerComp; FileView { blockWrites: true; atomicWrites: true; printErrors: true } }

    function imgDir(day) { return rootDir + "/" + day + "/img"; }
    function imgUrl(day, file) { return "file://" + imgDir(day) + "/" + file; }

    // ------------------------------------------------------------------ documents
    readonly property int maxCachedDays: 14
    property var _docs: ({})
    property var _docOrder: []
    property var _dirReady: ({})
    property var _textH: ({})
    property int _idn: 0

    function _newId() { return "i" + Date.now().toString(36) + (root._idn++).toString(36) + Math.floor(Math.random() * 1296).toString(36); }

    function _touchDoc(day) {
        const idx = _docOrder.indexOf(day);
        if (idx >= 0) _docOrder.splice(idx, 1);
        _docOrder.push(day);
        if (_docOrder.length <= maxCachedDays) return;
        for (let i = 0; i < _docOrder.length && _docOrder.length > maxCachedDays; ) {
            const oldDay = _docOrder[i];
            if (oldDay === day || oldDay === _today) { i++; continue; }
            const d = _docs[oldDay];
            if (d && (d.dirty || d.group)) { i++; continue; }
            if (d) for (const it of d.items) delete _textH[it.id];
            delete _docs[oldDay];
            delete _dirReady[oldDay];
            _docOrder.splice(i, 1);
        }
    }

    function _doc(day) {
        let d = _docs[day];
        if (d) {
            _touchDoc(day);
            return d;
        }
        d = { items: [], undo: [], redo: [], group: null, dirty: false, corrupt: false };
        const fv = readerComp.createObject(root, { path: rootDir + "/" + day + "/day.json" });
        let t = "";
        try { t = fv.text(); } catch (e) { t = ""; }
        fv.destroy();
        if (t && t.trim() !== "") {
            try {
                const j = JSON.parse(t);
                d.items = Array.isArray(j.items) ? j.items : [];
            } catch (e) {
                console.warn("[NotebookStore] " + day + " day.json unreadable, keeping a copy: " + e.message);
                d.corrupt = true;
                _run(["cp", "-f", rootDir + "/" + day + "/day.json", rootDir + "/" + day + "/day.json.corrupt"], () => {});
            }
        }
        _docs[day] = d;
        _has[day] = d.items.length > 0;
        _touchDoc(day);
        return d;
    }

    function itemsFor(day) { return _doc(day).items; }
    function idsFor(day) { return _doc(day).items.map(i => i.id); }
    function rawItem(day, id) {
        for (const i of _doc(day).items) if (i.id === id) return i;
        return null;
    }
    function getItem(day, id) {
        const it = rawItem(day, id);
        return it ? Object.assign({}, it) : null;
    }
    function textH(id) { return _textH[id] ?? 0; }
    function reportHeight(id, h) {
        if (Math.abs((_textH[id] ?? 0) - h) < 0.5) return;
        _textH[id] = h;
        for (const day in _docs) {
            if (rawItem(day, id)) { itemChanged(day, id); return; }
        }
    }

    // --- undo machinery
    function beginGroup(day) {
        const d = _doc(day);
        if (d.group) d.group.depth++;
        else d.group = { ops: [], depth: 1 };
    }
    function endGroup(day) {
        const d = _doc(day);
        if (!d.group) return;
        if (--d.group.depth > 0) return;
        const g = d.group;
        d.group = null;
        if (g.ops.length) {
            d.undo.push(g.ops);
            if (d.undo.length > 300) d.undo.shift();
            d.redo = [];
            _touched(day);
        }
    }
    function _record(day, op) {
        const d = _doc(day);
        const own = !d.group;
        if (own) beginGroup(day);
        const ops = d.group.ops;
        if (op.k === "upd") {
            const prev = ops.find(o => o.k === "upd" && o.id === op.id);
            if (prev) {
                for (const k in op.before) if (!(k in prev.before)) prev.before[k] = op.before[k];
                Object.assign(prev.after, op.after);
                if (own) endGroup(day);
                return;
            }
        }
        ops.push(op);
        if (own) endGroup(day);
    }
    function _touched(day) {
        const d = _doc(day);
        d.dirty = true;
        saveTimer.restart();
        const had = _has[day] === true;
        _has[day] = d.items.length > 0;
        if (had !== _has[day]) _rebuildDays();
    }
    function canUndo(day) { return _doc(day).undo.length > 0; }
    function canRedo(day) { return _doc(day).redo.length > 0; }

    function _unlink(day, id) {
        for (const a of _doc(day).items) {
            if (a.type !== "arrow") continue;
            const patch = {};
            if (a.from === id) { patch.from = ""; }
            if (a.to === id) { patch.to = ""; }
            if (Object.keys(patch).length) updateItem(day, a.id, patch);
        }
    }

    function addItem(day, item) {
        const d = _doc(day);
        if (!item.id) item.id = _newId();
        d.items.push(item);
        _record(day, { k: "add", item: item });
        if (!d.group) _touched(day);
        structureChanged(day);
        return item.id;
    }
    function updateItem(day, id, patch) {
        const it = rawItem(day, id);
        if (!it) return;
        const before = {};
        for (const k in patch) before[k] = it[k];
        Object.assign(it, patch);
        _record(day, { k: "upd", id: id, before: before, after: Object.assign({}, patch) });
        if (!_doc(day).group) _touched(day);
        itemChanged(day, id);
    }
    function removeItem(day, id) {
        const d = _doc(day);
        const idx = d.items.findIndex(i => i.id === id);
        if (idx < 0) return;
        beginGroup(day);
        const item = d.items[idx];
        d.items.splice(idx, 1);
        delete _textH[id];
        _record(day, { k: "del", item: item, index: idx });
        _unlink(day, id);
        if (selId === id && selDay === day) select("", "");
        endGroup(day);
        structureChanged(day);
    }

    function _apply(day, ops, undoing) {
        const d = _doc(day);
        const seq = undoing ? ops.slice().reverse() : ops;
        const touched = [];
        for (const o of seq) {
            if (o.k === "add") {
                if (undoing) { const i = d.items.findIndex(x => x.id === o.item.id); if (i >= 0) d.items.splice(i, 1); delete _textH[o.item.id]; }
                else d.items.push(o.item);
            } else if (o.k === "del") {
                if (undoing) d.items.splice(Math.min(o.index, d.items.length), 0, o.item);
                else { const i = d.items.findIndex(x => x.id === o.item.id); if (i >= 0) d.items.splice(i, 1); delete _textH[o.item.id]; }
            } else if (o.k === "upd") {
                const it = d.items.find(x => x.id === o.id);
                if (it) { Object.assign(it, undoing ? o.before : o.after); touched.push(o.id); }
            }
        }
        if (selId !== "" && selDay === day && !d.items.some(x => x.id === selId)) select("", "");
        _touched(day);
        structureChanged(day);
        for (const id of touched) itemChanged(day, id);
    }
    function undo(day) {
        const d = _doc(day);
        if (d.group || !d.undo.length) return;
        const ops = d.undo.pop();
        d.redo.push(ops);
        _apply(day, ops, true);
    }
    function redo(day) {
        const d = _doc(day);
        if (d.group || !d.redo.length) return;
        const ops = d.redo.pop();
        d.undo.push(ops);
        _apply(day, ops, false);
    }

    function deleteDay(day) {
        const old = _docs[day];
        if (old) for (const it of old.items) delete _textH[it.id];
        delete _docs[day];
        const oi = _docOrder.indexOf(day);
        if (oi >= 0) _docOrder.splice(oi, 1);
        _has[day] = false;
        delete _dirReady[day];
        _run(["rm", "-rf", "--", rootDir + "/" + day], () => {});
        _rebuildDays();
        structureChanged(day);
    }

    // ------------------------------------------------------------------ saving
    Timer { id: saveTimer; interval: 400; onTriggered: root.flush() }

    function flush() {
        saveTimer.stop();
        for (const day in _docs) if (_docs[day].dirty && !_docs[day].corrupt) _save(day);
    }
    function _save(day) {
        const d = _docs[day];
        if (!_dirReady[day]) {
            _run(["mkdir", "-p", "--", imgDir(day)], c => {
                if (c === 0) { root._dirReady[day] = true; root._save(day); }
            });
            return;
        }
        d.dirty = false;
        const fv = writerComp.createObject(root, { path: rootDir + "/" + day + "/day.json" });
        fv.setText(JSON.stringify({ v: 1, pageW: pageW, pageH: pageH, items: d.items }));
        fv.destroy();
    }

    // ------------------------------------------------------------------ images
    function _stamp() { return Date.now().toString(36) + Math.floor(Math.random() * 46656).toString(36); }

    Component { id: probeComp; Image { asynchronous: false; cache: false } }

    function _placeImage(day, file) {
        const path = imgDir(day) + "/" + file;
        const im = probeComp.createObject(root, { source: "file://" + path });
        let nw = im.implicitWidth, nh = im.implicitHeight;
        const ok = im.status === Image.Ready && nw > 0 && nh > 0;
        im.destroy();
        if (!ok) { nw = 600; nh = 400; console.warn("[NotebookStore] could not read image size: " + path); }
        const sc = Math.min(1, 0.8 * pageW / nw, 0.6 * pageH / nh);
        const w = Math.round(nw * sc), h = Math.round(nh * sc);
        const n = _doc(day).items.filter(i => i.type === "image").length;
        const x = (n % 2) * pageW + (pageW - w) / 2 + ((n >> 1) % 3) * 16 - 16;
        // (below the printed date header, which takes the top ~95 px of each page)
        const y = Math.min(pageH - h - 30, 104 + ((n >> 1) % 4) * 44);
        addItem(day, { type: "image", x: Math.round(x), y: Math.round(Math.max(20, y)), w: w, h: h, rot: 0, file: file });
        imageAdded(day, path);
    }

    function addImageFile(day, path) {
        path = String(path).replace(/^file:\/\//, "");
        const m = /\.([A-Za-z0-9]{2,5})$/.exec(path);
        const file = "img-" + _stamp() + "." + (m ? m[1].toLowerCase() : "png");
        _run(["bash", "-c", 'mkdir -p "$1" && cp -f -- "$2" "$1/$3"', "_", imgDir(day), path, file], c => {
            if (c === 0) root._placeImage(day, file);
            else console.warn("[NotebookStore] copy failed: " + path);
        });
    }

    // Ctrl+V: an image on the clipboard becomes an image item, otherwise text becomes a text item
    function pasteClipboard(day, half) {
        _run(["wl-paste", "--list-types"], (c, out) => {
            if (c !== 0) return;
            const types = out.split("\n").map(s => s.trim()).filter(s => s !== "");
            const img = types.find(t => t === "image/png") ?? types.find(t => t.startsWith("image/"));
            if (img) {
                const ext = img.split("/")[1].replace("jpeg", "jpg").replace(/[^a-z0-9].*$/, "");
                const file = "img-" + _stamp() + "." + ext;
                const dst = imgDir(day) + "/" + file;
                _run(["bash", "-c", 'mkdir -p "$1" && wl-paste --type "$2" > "$3" && [ -s "$3" ] || { rm -f "$3"; exit 1; }',
                      "_", imgDir(day), img, dst], c2 => { if (c2 === 0) root._placeImage(day, file); });
                return;
            }
            if (types.some(t => t.startsWith("text/") || t === "UTF8_STRING" || t === "STRING")) {
                _run(["wl-paste", "--no-newline"], (c3, txt) => {
                    if (c3 !== 0 || txt.trim() === "") return;
                    const n = root._doc(day).items.filter(i => i.type === "text").length;
                    const x0 = (half === "right" ? pageW : 0) + pageW * 0.1;
                    root.addItem(day, { type: "text", x: Math.round(x0), y: 104 + (n % 10) * 56, w: Math.round(pageW * 0.8),
                                        text: txt, size: root.textSize, color: root.ink });
                });
            }
        });
    }
    function pasteClipboardImage(day) { pasteClipboard(day, "left"); }
}
