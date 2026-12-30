pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import qs
import qs.services
import "ink.js" as Ink

// One half of a day's spread. Items live in spread coordinates (2*pageW x pageH) and are
// drawn through a scaled, offset "world" item, so anything crossing the gutter shows in both
// halves. Both halves read and write the same NotebookStore document.
//
// Keys (while focused): P pen, H highlighter, E eraser, T text, A arrow, V select,
//   1-5 ink colour, [ ] size, Ctrl+Z / Ctrl+Shift+Z undo / redo, Ctrl+V paste, Delete, Esc.
// Select tool: drag to move, corner handle resizes (text: width), upper handle (or Shift+wheel) rotates images.
Item {
    id: root

    property string day: ""
    property string half: "left"          // "left" | "right"
    property bool interactive: true
    readonly property real pageW: NotebookStore.pageW
    readonly property real pageH: NotebookStore.pageH

    implicitWidth: pageW
    implicitHeight: pageH
    clip: true
    activeFocusOnTab: true

    readonly property real s: width / pageW
    readonly property real offX: half === "right" ? pageW : 0

    function toWorld(px, py) { return { x: px / s + offX, y: py / s }; }
    function focusCanvas() { forceActiveFocus(); }
    property alias editorText: editor.text

    // ------------------------------------------------------------------ model sync
    ListModel { id: lm }
    readonly property int count: lm.count
    function sync() {
        const n = NotebookStore.idsFor(day);
        for (let i = lm.count - 1; i >= 0; i--)
            if (n.indexOf(lm.get(i).iid) < 0) lm.remove(i);
        for (let j = 0; j < n.length; j++)
            if (j >= lm.count || lm.get(j).iid !== n[j]) lm.insert(j, { iid: n[j] });
        while (lm.count > n.length) lm.remove(lm.count - 1);
        selTick++;
    }
    property int selTick: 0
    property string _shownDay: ""
    onDayChanged: {
        if (_shownDay !== "" && _shownDay !== day) commitEdit(_shownDay);
        _shownDay = day;
        lm.clear();
        if (day !== "") sync();
    }
    Component.onCompleted: { _shownDay = day; if (day !== "") sync(); }
    Component.onDestruction: commitEdit(_shownDay)

    Connections {
        target: NotebookStore
        function onStructureChanged(d) { if (d === root.day) root.sync(); }
        function onItemChanged(d, id) { if (d === root.day) root.selTick++; }
    }

    // ------------------------------------------------------------------ world
    Item {
        id: world
        x: -root.offX * root.s
        width: root.pageW * 2
        height: root.pageH
        scale: root.s
        transformOrigin: Item.TopLeft

        Repeater {
            model: lm
            delegate: Loader {
                id: ld
                required property string iid
                property var d: NotebookStore.getItem(root.day, iid)
                readonly property string t: d ? d.type : ""
                sourceComponent: t === "stroke" ? strokeC : t === "text" ? textC
                               : t === "image" ? imageC : t === "arrow" ? arrowC : null
                Connections {
                    target: NotebookStore
                    function onItemChanged(day, id) {
                        if (day === root.day && (id === ld.iid || ld.t === "arrow"))
                            ld.d = NotebookStore.getItem(root.day, ld.iid);
                    }
                }
            }
        }

        // live stroke
        Shape {
            visible: root.liveOn
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                id: livePath
                readonly property bool hl: NotebookStore.tool === "hl"
                readonly property color col: root.liveColor
                fillRule: ShapePath.WindingFill
                strokeColor: root.liveVar ? "transparent" : livePath.col
                strokeWidth: root.liveVar ? -1 : root.liveWidth
                fillColor: root.liveVar ? livePath.col : "transparent"
                capStyle: hl ? ShapePath.FlatCap : ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                PathPolyline { path: root.livePoly }
            }
        }

        // live arrow
        Shape {
            visible: root.arrowDraft !== null
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: root.arrowDraft ? root.arrowDraft.color : "transparent"
                strokeWidth: 2.6
                capStyle: ShapePath.RoundCap
                fillColor: "transparent"
                PathPolyline { path: root.arrowDraftLine }
            }
        }

        // selection tint + handles
        Item {
            id: selBox
            visible: root.selGeom !== null
            readonly property var g: root.selGeom
            x: g ? g.x : 0; y: g ? g.y : 0
            width: g ? g.w : 0; height: g ? g.h : 0
            rotation: g ? g.rot : 0
            Rectangle {
                anchors.fill: parent
                anchors.margins: -5
                radius: 8
                color: Qt.rgba(WallPalette.a.r, WallPalette.a.g, WallPalette.a.b, 0.13)
            }
            Rectangle {
                visible: selBox.g && selBox.g.corner
                x: selBox.width - 6; y: selBox.height - 6
                width: 22; height: 22; radius: 11
                color: WallPalette.a
            }
            Rectangle {
                visible: selBox.g && selBox.g.rotate
                x: selBox.width / 2 - 10; y: -42
                width: 20; height: 20; radius: 10
                color: WallPalette.b
            }
        }

        // text editor (one per canvas, only the half that started the edit shows it)
        TextEdit {
            id: editor
            visible: NotebookStore.editing && root._editHere
            enabled: visible
            wrapMode: TextEdit.Wrap
            selectByMouse: true
            persistentSelection: false
            font { family: Theme.font; pixelSize: root._editSize; weight: Font.Normal }
            color: root._editColor
            selectionColor: Qt.rgba(1, 1, 1, 0.25)
            selectedTextColor: color
            Keys.onPressed: event => root.typeSound(event)       // sound only, never accepts
            Keys.onEscapePressed: root.commitEdit(root.day)
            onHeightChanged: if (root._editHere && root._editId !== "") NotebookStore.reportHeight(root._editId, height)
        }
    }

    // ------------------------------------------------------------------ item delegates
    Component {
        id: strokeC
        Item {
            id: st
            readonly property var d: parent.d
            property var poly: []
            property bool varW: false
            Component.onCompleted: {
                varW = Ink.variable(d.pts);
                poly = varW ? Ink.outline(d.pts, d.width) : Ink.centerline(d.pts);
            }
            x: d.dx ?? 0
            y: d.dy ?? 0
            Shape {
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    readonly property color c: Qt.color(st.d.color)
                    readonly property bool hl: st.d.tool === "hl"
                    readonly property color col: hl ? Qt.rgba(c.r, c.g, c.b, 0.45) : c
                    fillRule: ShapePath.WindingFill
                    strokeColor: st.varW ? "transparent" : col
                    strokeWidth: st.varW ? -1 : st.d.width
                    fillColor: st.varW ? col : "transparent"
                    capStyle: hl ? ShapePath.FlatCap : ShapePath.RoundCap
                    joinStyle: ShapePath.RoundJoin
                    PathPolyline { path: st.poly }
                }
            }
        }
    }

    Component {
        id: textC
        Text {
            id: tx
            readonly property var d: parent.d
            x: d.x; y: d.y
            width: d.w
            text: d.text
            color: d.color
            wrapMode: Text.Wrap
            font { family: Theme.font; pixelSize: d.size; weight: Font.Normal }
            visible: !(NotebookStore.editing && NotebookStore.editId === d.id && NotebookStore.editDay === root.day)
            onHeightChanged: NotebookStore.reportHeight(d.id, height)
        }
    }

    Component {
        id: imageC
        Image {
            id: im
            readonly property var d: parent.d
            x: d.x; y: d.y
            width: d.w; height: d.h
            rotation: d.rot ?? 0
            source: NotebookStore.imgUrl(root.day, d.file)
            sourceSize.width: Math.min(2400, Math.max(64, d.w * 2))
            fillMode: Image.Stretch
            smooth: true
            mipmap: true
            asynchronous: true
            cache: false
        }
    }

    Component {
        id: arrowC
        Item {
            id: ar
            readonly property var d: parent.d
            readonly property var e: {
                root.selTick;
                return Ink.arrowEnds(d, id => NotebookStore.rawItem(root.day, id), id => NotebookStore.textH(id));
            }
            readonly property real ang: Math.atan2(e.y2 - e.y1, e.x2 - e.x1)
            readonly property real hs: 8 + (d.width ?? 2.6) * 2.4
            Shape {
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: ar.d.color
                    strokeWidth: ar.d.width ?? 2.6
                    capStyle: ShapePath.RoundCap
                    fillColor: "transparent"
                    startX: ar.e.x1; startY: ar.e.y1
                    PathLine { x: ar.e.x2 - Math.cos(ar.ang) * ar.hs * 0.6; y: ar.e.y2 - Math.sin(ar.ang) * ar.hs * 0.6 }
                }
                ShapePath {
                    strokeColor: "transparent"
                    strokeWidth: -1
                    fillColor: ar.d.color
                    startX: ar.e.x2; startY: ar.e.y2
                    PathLine { x: ar.e.x2 - Math.cos(ar.ang - 0.42) * ar.hs; y: ar.e.y2 - Math.sin(ar.ang - 0.42) * ar.hs }
                    PathLine { x: ar.e.x2 - Math.cos(ar.ang + 0.42) * ar.hs; y: ar.e.y2 - Math.sin(ar.ang + 0.42) * ar.hs }
                }
            }
        }
    }

    // ------------------------------------------------------------------ live stroke state
    property bool liveOn: false
    property var livePts: []
    property var livePoly: []
    property bool liveVar: false
    property real liveWidth: 3
    property color liveColor: "white"

    function _updateLive() {
        liveVar = Ink.variable(livePts);
        livePoly = liveVar ? Ink.outline(livePts, liveWidth) : Ink.centerline(livePts);
    }

    // ------------------------------------------------------------------ sound
    // thocks (services/Sfx.qml nb()): only while this canvas is interactive (book out, not hidden
    // under a fullscreen app); Sfx itself adds the per-category throttle and the focus-mode mute
    function snd(base, variants, opts) { if (interactive && day !== "") Sfx.nb(base, variants, opts); }
    readonly property var _toolIdx: ({ pen: 0, hl: 1, erase: 2, text: 3, arrow: 4, select: 5 })
    function pickTool(t) { snd("nb_tool_" + _toolIdx[t], 2, { cat: "nb_ui", gap: 60 }); NotebookStore.setTool(t); }
    function pickColor(i) { snd("nb_color_" + i, 2, { cat: "nb_ui", gap: 60 }); NotebookStore.colorIndex = i; }
    function stepSize(d) {
        const to = Math.max(0, Math.min(4, NotebookStore.sizeStep + d));
        if (to !== NotebookStore.sizeStep) snd("nb_size_" + to, 2, { cat: "nb_ui", gap: 60 });
        NotebookStore.cycleSize(d);
    }
    // typing in the text editor: soft key thock, deeper for space / enter / backspace / delete
    function typeSound(e) {
        if (e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return;
        const k = e.key, gap = e.isAutoRepeat ? 80 : 35;
        if (k === Qt.Key_Space || k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Backspace || k === Qt.Key_Delete)
            snd("nb_key_deep", 3, { cat: "nb_keyd", gap: gap });
        else if (e.text.length > 0 && e.text >= " ")
            snd("nb_key", 5, { cat: "nb_key", gap: gap });
    }

    // public: also what the pointer handlers call (kept callable so it can be driven without a pointer)
    function strokeBegin(x, y, p) {
        const hl = NotebookStore.tool === "hl";
        snd(hl ? "nb_hl_down" : "nb_pen_down", hl ? 3 : 4, { cat: "nb_pdown", gap: 90 });
        liveWidth = hl ? NotebookStore.strokeWidth * 4 + 6 : NotebookStore.strokeWidth;
        const c = Qt.color(NotebookStore.ink);
        liveColor = hl ? Qt.rgba(c.r, c.g, c.b, 0.45) : c;
        livePts = [x, y, p];
        liveOn = true;
        NotebookStore.drawing = true;
        _updateLive();
    }
    function strokeMove(x, y, p) {
        if (!liveOn) return;
        const n = livePts.length;
        if (Math.hypot(x - livePts[n - 3], y - livePts[n - 2]) < 1.2) return;
        livePts.push(x, y, p);
        _updateLive();
    }
    function strokeEnd() {
        if (!liveOn) return;
        liveOn = false;
        NotebookStore.drawing = false;
        snd(NotebookStore.tool === "hl" ? "nb_hl_up" : "nb_pen_up", NotebookStore.tool === "hl" ? 2 : 3, { cat: "nb_pup", gap: 60 });
        const pts = livePts.map(v => Math.round(v * 10) / 10);
        // pressure: collapse to constant unless it really varied
        if (!Ink.variable(livePts)) for (let i = 2; i < pts.length; i += 3) pts[i] = 1;
        else for (let i = 2; i < pts.length; i += 3) pts[i] = Math.round(livePts[i] * 100) / 100;
        NotebookStore.addItem(day, {
            type: "stroke", tool: NotebookStore.tool === "hl" ? "hl" : "pen",
            color: NotebookStore.ink, width: Math.round(liveWidth * 10) / 10, pts: pts
        });
        livePts = [];
        livePoly = [];
    }

    // ------------------------------------------------------------------ arrow draft
    property var arrowDraft: null
    readonly property var arrowDraftLine: arrowDraft
        ? [Qt.point(arrowDraft.x1, arrowDraft.y1), Qt.point(arrowDraft.x2, arrowDraft.y2)] : []

    function _snap(x, y) {
        return Ink.snapTarget(NotebookStore.itemsFor(day), x, y, id => NotebookStore.textH(id), 14);
    }
    function arrowBegin(x, y) {
        arrowDraft = { x1: x, y1: y, x2: x, y2: y, from: _snap(x, y), color: NotebookStore.ink };
        NotebookStore.drawing = true;
    }
    function arrowMove(x, y) {
        if (!arrowDraft) return;
        arrowDraft = Object.assign({}, arrowDraft, { x2: x, y2: y });
    }
    function arrowEnd(x, y) {
        if (!arrowDraft) return;
        const a = arrowDraft;
        arrowDraft = null;
        NotebookStore.drawing = false;
        if (Math.hypot(x - a.x1, y - a.y1) < 8) return;
        let to = _snap(x, y);
        if (to === a.from) to = "";
        NotebookStore.addItem(day, { type: "arrow", x1: a.x1, y1: a.y1, x2: x, y2: y, color: a.color,
                                     from: a.from, to: to, width: 2.6 });
        snd("nb_arrow", 2);
    }

    // ------------------------------------------------------------------ erase
    function eraseAt(x, y) {
        const r = NotebookStore.eraseRadius;
        const hits = [];
        for (const it of NotebookStore.itemsFor(day))
            if (it.type === "stroke") {
                const b = Ink.bounds(it);
                if (x < b.x - r || y < b.y - r || x > b.x + b.w + r || y > b.y + b.h + r) continue;
                if (Ink.strokeDist(it, x, y) <= r + (it.width || 3) / 2) hits.push(it.id);
            }
        for (const id of hits) NotebookStore.removeItem(day, id);
        if (hits.length) snd("nb_erase", 4, { gap: 80 });      // one tick per sweep step, ~12/s at most
    }

    // ------------------------------------------------------------------ text editing
    property real _editSize: 20
    property color _editColor: "white"
    property string _editId: ""
    property bool _editHere: false
    property var _editDraft: null

    function startEdit(id, x, y) {
        if (NotebookStore.editing) commitEdit(day);
        let size, col, w, text;
        if (id !== "") {
            const it = NotebookStore.rawItem(day, id);
            if (!it) return;
            x = it.x; y = it.y; size = it.size; col = it.color; w = it.w; text = it.text;
        } else {
            size = NotebookStore.textSize; col = NotebookStore.ink; text = "";
            w = Math.min(NotebookStore.pageW * 0.7, NotebookStore.spreadW - x - 24);
            w = Math.max(120, w);
        }
        if (id === "") snd("nb_place", 2);
        _editId = id; _editSize = size; _editColor = col; _editHere = true;
        _editDraft = { x: x, y: y, w: w, size: size, color: String(col) };
        editor.x = x; editor.y = y; editor.width = w;
        editor.text = text;
        NotebookStore.editId = id;
        NotebookStore.editDay = day;
        NotebookStore.editing = true;
        editor.forceActiveFocus();
        editor.cursorPosition = editor.length;
    }
    function commitEdit(forDay) {
        if (!_editHere || !NotebookStore.editing) return;
        const dd = forDay || day;
        const t = editor.text.replace(/\s+$/, "");
        const id = _editId;
        _editHere = false;
        NotebookStore.editing = false;
        NotebookStore.editId = "";
        if (id !== "") {
            if (t === "") NotebookStore.removeItem(dd, id);
            else if (t !== (NotebookStore.rawItem(dd, id)?.text ?? "")) NotebookStore.updateItem(dd, id, { text: t });
            else NotebookStore.itemChanged(dd, id);
        } else if (t !== "") {
            const dr = _editDraft;
            NotebookStore.addItem(dd, { type: "text", x: dr.x, y: dr.y, w: dr.w, text: t, size: dr.size, color: dr.color });
        }
        _editDraft = null;
        root.forceActiveFocus();
    }

    // ------------------------------------------------------------------ selection geometry
    // image: rotated rect; others: bounds. corner = resize handle, rotate = rotate handle
    readonly property var selGeom: {
        selTick;
        if (NotebookStore.selId === "" || NotebookStore.selDay !== day) return null;
        const it = NotebookStore.rawItem(day, NotebookStore.selId);
        if (!it) return null;
        if (it.type === "image") return { x: it.x, y: it.y, w: it.w, h: it.h, rot: it.rot ?? 0, corner: true, rotate: true };
        const b = Ink.bounds(it, NotebookStore.textH(it.id));
        return { x: b.x, y: b.y, w: Math.max(4, b.w), h: Math.max(4, b.h), rot: 0, corner: it.type === "text", rotate: false };
    }

    function _handleAt(x, y) {
        const g = selGeom;
        if (!g) return "";
        const r = g.rot * Math.PI / 180, c = Math.cos(r), sn = Math.sin(r);
        const cx = g.x + g.w / 2, cy = g.y + g.h / 2;
        const at = (lx, ly) => ({ x: cx + lx * c - ly * sn, y: cy + lx * sn + ly * c });
        if (g.corner) { const p = at(g.w / 2 + 5, g.h / 2 + 5); if (Math.hypot(x - p.x, y - p.y) < 18) return "resize"; }
        if (g.rotate) { const p = at(0, -g.h / 2 - 32); if (Math.hypot(x - p.x, y - p.y) < 18) return "rotate"; }
        return "";
    }

    function _topHit(x, y, onlyType) {
        const items = NotebookStore.itemsFor(day);
        for (let i = items.length - 1; i >= 0; i--) {
            const it = items[i];
            if (onlyType && it.type !== onlyType) continue;
            if (Ink.hit(it, x, y, NotebookStore.textH(it.id), 7)) return it;
        }
        return null;
    }

    // drag state for the select tool
    property var _drag: null
    property bool _moved: false

    function selBegin(x, y) {
        _moved = false;
        const h = _handleAt(x, y);
        if (h !== "") {
            const it = NotebookStore.getItem(day, NotebookStore.selId);
            NotebookStore.beginGroup(day);
            _drag = { mode: h, orig: it, sx: x, sy: y, was: true };
            return;
        }
        const it = _topHit(x, y, "");
        if (!it) { NotebookStore.select("", ""); _drag = null; return; }
        const was = NotebookStore.selId === it.id && NotebookStore.selDay === day;
        NotebookStore.select(day, it.id);
        NotebookStore.beginGroup(day);
        _drag = { mode: "move", orig: Object.assign({}, it), sx: x, sy: y, was: was };
    }
    function selMove(x, y) {
        const d = _drag;
        if (!d) return;
        const o = d.orig;
        if (!_moved && Math.hypot(x - d.sx, y - d.sy) * s < 3) return;
        _moved = true;
        const id = o.id;
        if (d.mode === "move") {
            const dx = x - d.sx, dy = y - d.sy;
            if (o.type === "stroke") NotebookStore.updateItem(day, id, { dx: (o.dx ?? 0) + dx, dy: (o.dy ?? 0) + dy });
            else if (o.type === "arrow")
                NotebookStore.updateItem(day, id, { x1: o.x1 + dx, y1: o.y1 + dy, x2: o.x2 + dx, y2: o.y2 + dy, from: "", to: "" });
            else NotebookStore.updateItem(day, id, { x: o.x + dx, y: o.y + dy });
        } else if (d.mode === "rotate") {
            const cx = o.x + o.w / 2, cy = o.y + o.h / 2;
            let a = Math.atan2(y - cy, x - cx) * 180 / Math.PI + 90;
            if (Qt.application.keyboardModifiers & Qt.ShiftModifier) a = Math.round(a / 15) * 15;
            NotebookStore.updateItem(day, id, { rot: Math.round(a * 10) / 10 });
        } else if (d.mode === "resize") {
            if (o.type === "text") {
                NotebookStore.updateItem(day, id, { w: Math.max(80, Math.round(o.w + (x - d.sx))) });
            } else {
                const r = (o.rot ?? 0) * Math.PI / 180, c = Math.cos(r), sn = Math.sin(r);
                const cx = o.x + o.w / 2, cy = o.y + o.h / 2;
                const tlx = cx + (-o.w / 2) * c - (-o.h / 2) * sn, tly = cy + (-o.w / 2) * sn + (-o.h / 2) * c;
                const dx = x - tlx, dy = y - tly;
                const lx = dx * c + dy * sn;                 // pointer in the image's own axes, from its top-left
                const w2 = Math.max(32, lx), sc = w2 / o.w, h2 = o.h * sc;
                const ncx = tlx + (w2 / 2) * c - (h2 / 2) * sn, ncy = tly + (w2 / 2) * sn + (h2 / 2) * c;
                NotebookStore.updateItem(day, id, { x: ncx - w2 / 2, y: ncy - h2 / 2, w: w2, h: h2 });
            }
        }
    }
    function selEnd() {
        const d = _drag;
        _drag = null;
        if (!d) return;
        NotebookStore.endGroup(day);
        if (_moved) snd("nb_drop", 2);
        if (!_moved && d.mode === "move" && d.was && d.orig.type === "text")
            startEdit(d.orig.id, 0, 0);
    }

    // ------------------------------------------------------------------ input
    PointHandler {
        id: ptr
        enabled: root.interactive
        acceptedButtons: Qt.LeftButton
        property bool down: false
        onActiveChanged: {
            if (active) {
                if (down) return;
                down = true;
                const w = root.toWorld(point.position.x, point.position.y);
                root.pressAt(w.x, w.y, point.pressure);
            } else if (down) {
                down = false;
                const w = root.toWorld(point.position.x, point.position.y);
                root.releaseAt(w.x, w.y);
            }
        }
        onPointChanged: {
            if (!down || !active) return;
            const w = root.toWorld(point.position.x, point.position.y);
            root.moveAt(w.x, w.y, point.pressure);
        }
    }
    HoverHandler {
        enabled: root.interactive
        cursorShape: NotebookStore.tool === "text" ? Qt.IBeamCursor
                   : NotebookStore.tool === "select" ? Qt.ArrowCursor : Qt.CrossCursor
    }
    WheelHandler {
        enabled: root.interactive
        acceptedModifiers: Qt.ShiftModifier
        onWheel: event => {
            const it = NotebookStore.selDay === root.day ? NotebookStore.rawItem(root.day, NotebookStore.selId) : null;
            if (!it || it.type !== "image") return;
            const dy = event.angleDelta.y !== 0 ? event.angleDelta.y : event.angleDelta.x;
            NotebookStore.updateItem(root.day, it.id, { rot: Math.round(((it.rot ?? 0) + (dy > 0 ? 3 : -3)) * 10) / 10 });
        }
    }

    property string _mode: ""     // what the current press is doing
    function _pr(p) { return p > 0 && p < 1 ? p : (p >= 1 ? 1 : 0.5); }

    function pressAt(x, y, p) {
        if (!interactive || day === "") return;
        if (NotebookStore.editing && _editHere) {
            const ex = editor.x, ey = editor.y;
            if (x >= ex - 4 && x <= ex + editor.width + 4 && y >= ey - 4 && y <= ey + editor.height + 4) return;
            commitEdit(day);
        }
        forceActiveFocus();
        const t = NotebookStore.tool;
        _mode = t;
        if (t === "pen" || t === "hl") strokeBegin(x, y, _pr(p));
        else if (t === "erase") { NotebookStore.beginGroup(day); NotebookStore.drawing = true; eraseAt(x, y); }
        else if (t === "arrow") arrowBegin(x, y);
        else if (t === "text") {
            const it = _topHit(x, y, "text");
            if (it) startEdit(it.id, 0, 0);
            else startEdit("", x, y);
            _mode = "";
        } else if (t === "select") selBegin(x, y);
    }
    function moveAt(x, y, p) {
        if (_mode === "pen" || _mode === "hl") strokeMove(x, y, _pr(p));
        else if (_mode === "erase") eraseAt(x, y);
        else if (_mode === "arrow") arrowMove(x, y);
        else if (_mode === "select") selMove(x, y);
    }
    function releaseAt(x, y) {
        const m = _mode;
        _mode = "";
        if (m === "pen" || m === "hl") strokeEnd();
        else if (m === "erase") { NotebookStore.endGroup(day); NotebookStore.drawing = false; }
        else if (m === "arrow") arrowEnd(x, y);
        else if (m === "select") selEnd();
    }

    // Book forwards keys here too (via handleKey), so the tools answer the moment the spread is
    // open, before any page was clicked
    onActiveFocusChanged: if (activeFocus) NotebookStore.lastHalf = half
    Keys.onPressed: event => root.handleKey(event)
    function handleKey(event) {
        if (!interactive) return;
        const k = event.key, mod = event.modifiers;
        const ctrl = (mod & Qt.ControlModifier) !== 0, shift = (mod & Qt.ShiftModifier) !== 0;
        if (mod & (Qt.AltModifier | Qt.MetaModifier)) return;
        event.accepted = true;
        if (ctrl) {
            if (k === Qt.Key_Z) {
                if (shift) { if (NotebookStore.canRedo(day)) snd("nb_redo", 2, { cat: "nb_undo", gap: 70 }); NotebookStore.redo(day); }
                else { if (NotebookStore.canUndo(day)) snd("nb_undo", 2, { cat: "nb_undo", gap: 70 }); NotebookStore.undo(day); }
            }
            else if (k === Qt.Key_Y) { if (NotebookStore.canRedo(day)) snd("nb_redo", 2, { cat: "nb_undo", gap: 70 }); NotebookStore.redo(day); }
            else if (k === Qt.Key_V) NotebookStore.pasteClipboard(day, half);
            else event.accepted = false;
            return;
        }
        switch (k) {
        case Qt.Key_P: pickTool("pen"); break;
        case Qt.Key_H: pickTool("hl"); break;
        case Qt.Key_E: pickTool("erase"); break;
        case Qt.Key_T: pickTool("text"); break;
        case Qt.Key_A: pickTool("arrow"); break;
        case Qt.Key_V: pickTool("select"); break;
        case Qt.Key_1: pickColor(0); break;
        case Qt.Key_2: pickColor(1); break;
        case Qt.Key_3: pickColor(2); break;
        case Qt.Key_4: pickColor(3); break;
        case Qt.Key_5: pickColor(4); break;
        case Qt.Key_BracketLeft: stepSize(-1); break;
        case Qt.Key_BracketRight: stepSize(1); break;
        case Qt.Key_Delete: case Qt.Key_Backspace:
            if (NotebookStore.selId !== "" && NotebookStore.selDay === day) {
                snd("nb_del", 2);
                NotebookStore.removeItem(day, NotebookStore.selId);
            }
            break;
        case Qt.Key_Escape:
            if (NotebookStore.selId !== "") NotebookStore.select("", "");
            else event.accepted = false;
            break;
        default: event.accepted = false;
        }
    }
}
