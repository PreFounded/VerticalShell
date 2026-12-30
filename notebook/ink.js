.pragma library

// Geometry helpers for the notebook: stroke smoothing + outlines, bounds, hit tests, arrow ends.
// Pure functions, no QML types. Item shapes are documented in services/NotebookStore.qml.

// ------------------------------------------------------------------ strokes
// pts is flat [x, y, p, x, y, p, ...]. Returns dense [{x, y, p}] along a Catmull-Rom spline.
function dense(pts) {
    const n = Math.floor(pts.length / 3);
    const out = [];
    if (n === 0) return out;
    const P = i => {
        i = Math.max(0, Math.min(n - 1, i));
        return { x: pts[i * 3], y: pts[i * 3 + 1], p: pts[i * 3 + 2] };
    };
    if (n === 1) { out.push(P(0)); return out; }
    for (let i = 0; i < n - 1; i++) {
        const p0 = P(i - 1), p1 = P(i), p2 = P(i + 1), p3 = P(i + 2);
        const d = Math.hypot(p2.x - p1.x, p2.y - p1.y);
        const steps = Math.max(1, Math.min(12, Math.ceil(d / 3)));
        for (let s = 0; s < steps; s++) {
            const t = s / steps, t2 = t * t, t3 = t2 * t;
            const f = (a, b, c, e) => 0.5 * (2 * b + (-a + c) * t + (2 * a - 5 * b + 4 * c - e) * t2 + (-a + 3 * b - 3 * c + e) * t3);
            out.push({ x: f(p0.x, p1.x, p2.x, p3.x), y: f(p0.y, p1.y, p2.y, p3.y), p: p1.p + (p2.p - p1.p) * t });
        }
    }
    out.push(P(n - 1));
    return out;
}

// pressure counts only when it actually varies; mouse input (constant) collapses to 1
function variable(pts) {
    let lo = 9, hi = -9;
    for (let i = 2; i < pts.length; i += 3) { lo = Math.min(lo, pts[i]); hi = Math.max(hi, pts[i]); }
    return hi - lo >= 0.04 && hi > 0.01;
}

function widthAt(width, p) { return width * (0.3 + 0.9 * Math.max(0, Math.min(1, p))); }

// the polyline for a constant-width stroke (stroked path with round caps)
function centerline(pts) {
    const d = dense(pts);
    const out = d.map(q => ({ x: q.x, y: q.y }));
    if (out.length === 1) out.push({ x: out[0].x + 0.01, y: out[0].y });
    return out.map(q => Qt.point(q.x, q.y));
}

// the closed outline for a pressure-varying stroke (filled path)
function outline(pts, width) {
    return outlineRaw(pts, width).map(q => Qt.point(q.x, q.y));
}

function outlineRaw(pts, width) {
    const d = dense(pts);
    const n = d.length;
    const poly = [];
    if (n === 0) return poly;
    if (n === 1) {
        const r = widthAt(width, d[0].p) / 2;
        for (let k = 0; k < 16; k++) {
            const a = k / 16 * Math.PI * 2;
            poly.push({ x: d[0].x + Math.cos(a) * r, y: d[0].y + Math.sin(a) * r });
        }
        return poly;
    }
    const left = [], right = [];
    let lastA = 0;
    for (let i = 0; i < n; i++) {
        const a = d[Math.max(0, i - 1)], b = d[Math.min(n - 1, i + 1)];
        let tx = b.x - a.x, ty = b.y - a.y;
        const len = Math.hypot(tx, ty);
        if (len < 1e-6) { tx = Math.cos(lastA); ty = Math.sin(lastA); } else { tx /= len; ty /= len; lastA = Math.atan2(ty, tx); }
        const r = widthAt(width, d[i].p) / 2;
        left.push({ x: d[i].x - ty * r, y: d[i].y + tx * r });
        right.push({ x: d[i].x + ty * r, y: d[i].y - tx * r });
    }
    for (const q of left) poly.push(q);
    // end cap: left -> around the tip -> right (angles decrease by pi)
    {
        const c = d[n - 1], r = widthAt(width, c.p) / 2, a0 = lastA + Math.PI / 2;
        for (let k = 1; k < 8; k++) poly.push({ x: c.x + Math.cos(a0 - k * Math.PI / 8) * r, y: c.y + Math.sin(a0 - k * Math.PI / 8) * r });
    }
    for (let i = n - 1; i >= 0; i--) poly.push(right[i]);
    // start cap
    {
        const a = d[0], b = d[Math.min(n - 1, 1)];
        const ang = Math.atan2(b.y - a.y, b.x - a.x);
        const r = widthAt(width, a.p) / 2, a0 = ang + Math.PI / 2 - Math.PI;
        for (let k = 1; k < 8; k++) poly.push({ x: a.x + Math.cos(a0 - k * Math.PI / 8) * r, y: a.y + Math.sin(a0 - k * Math.PI / 8) * r });
    }
    return poly;
}

// ------------------------------------------------------------------ bounds
const _bb = {};

function bounds(it, textH) {
    if (!it) return null;
    switch (it.type) {
    case "stroke": {
        const key = it.id + ":" + it.pts.length;
        let b = _bb[key];
        if (!b) {
            let x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9;
            for (let i = 0; i < it.pts.length; i += 3) {
                x0 = Math.min(x0, it.pts[i]); x1 = Math.max(x1, it.pts[i]);
                y0 = Math.min(y0, it.pts[i + 1]); y1 = Math.max(y1, it.pts[i + 1]);
            }
            const hw = (it.width || 3) / 2;
            b = { x: x0 - hw, y: y0 - hw, w: x1 - x0 + hw * 2, h: y1 - y0 + hw * 2 };
            _bb[key] = b;
        }
        return { x: b.x + (it.dx || 0), y: b.y + (it.dy || 0), w: b.w, h: b.h };
    }
    case "text":
        return { x: it.x, y: it.y, w: it.w, h: textH || (it.size || 20) * 1.4 };
    case "image": {
        const cx = it.x + it.w / 2, cy = it.y + it.h / 2, r = (it.rot || 0) * Math.PI / 180;
        const c = Math.cos(r), s = Math.sin(r);
        const hw = (Math.abs(c) * it.w + Math.abs(s) * it.h) / 2, hh = (Math.abs(s) * it.w + Math.abs(c) * it.h) / 2;
        return { x: cx - hw, y: cy - hh, w: hw * 2, h: hh * 2 };
    }
    case "arrow": {
        const x0 = Math.min(it.x1, it.x2), y0 = Math.min(it.y1, it.y2);
        return { x: x0, y: y0, w: Math.abs(it.x2 - it.x1), h: Math.abs(it.y2 - it.y1) };
    }
    }
    return null;
}

function center(b) { return { x: b.x + b.w / 2, y: b.y + b.h / 2 }; }

// ------------------------------------------------------------------ hit tests
function distSeg(px, py, ax, ay, bx, by) {
    const dx = bx - ax, dy = by - ay;
    const l2 = dx * dx + dy * dy;
    let t = l2 > 0 ? ((px - ax) * dx + (py - ay) * dy) / l2 : 0;
    t = Math.max(0, Math.min(1, t));
    return Math.hypot(px - (ax + t * dx), py - (ay + t * dy));
}

function strokeDist(it, x, y) {
    x -= it.dx || 0; y -= it.dy || 0;
    const p = it.pts;
    if (p.length < 6) return Math.hypot(x - p[0], y - p[1]);
    let best = 1e9;
    for (let i = 0; i + 5 < p.length; i += 3)
        best = Math.min(best, distSeg(x, y, p[i], p[i + 1], p[i + 3], p[i + 4]));
    return best;
}

function hit(it, x, y, textH, tol) {
    tol = tol ?? 6;
    switch (it.type) {
    case "stroke": {
        const b = bounds(it);
        if (x < b.x - tol || y < b.y - tol || x > b.x + b.w + tol || y > b.y + b.h + tol) return false;
        return strokeDist(it, x, y) <= (it.width || 3) / 2 + tol;
    }
    case "text": {
        const b = bounds(it, textH);
        return x >= b.x - 4 && y >= b.y - 4 && x <= b.x + b.w + 4 && y <= b.y + b.h + 4;
    }
    case "image": {
        const cx = it.x + it.w / 2, cy = it.y + it.h / 2, r = -(it.rot || 0) * Math.PI / 180;
        const dx = x - cx, dy = y - cy;
        const lx = dx * Math.cos(r) - dy * Math.sin(r), ly = dx * Math.sin(r) + dy * Math.cos(r);
        return Math.abs(lx) <= it.w / 2 && Math.abs(ly) <= it.h / 2;
    }
    case "arrow":
        return distSeg(x, y, it.x1, it.y1, it.x2, it.y2) <= tol + 2;
    }
    return false;
}

// ------------------------------------------------------------------ arrows
function _edgePoint(b, c, toward, gap) {
    let dx = toward.x - c.x, dy = toward.y - c.y;
    const len = Math.hypot(dx, dy);
    if (len < 1e-6) return { x: c.x, y: c.y };
    const tx = Math.abs(dx) > 1e-6 ? (b.w / 2) / Math.abs(dx) : 1e9;
    const ty = Math.abs(dy) > 1e-6 ? (b.h / 2) / Math.abs(dy) : 1e9;
    const t = Math.min(tx, ty);
    const ux = dx / len, uy = dy / len;
    return { x: c.x + dx * t + ux * gap, y: c.y + dy * t + uy * gap };
}

// endpoints of an arrow, following linked objects. byId(id) -> raw item or null; textH(id) -> number
function arrowEnds(a, byId, textH) {
    let p1 = { x: a.x1, y: a.y1 }, p2 = { x: a.x2, y: a.y2 };
    const f = a.from ? byId(a.from) : null, t = a.to ? byId(a.to) : null;
    const fb = f ? bounds(f, textH(f.id)) : null, tb = t ? bounds(t, textH(t.id)) : null;
    const c1 = fb ? center(fb) : p1, c2 = tb ? center(tb) : p2;
    if (fb) p1 = _edgePoint(fb, c1, c2, 5);
    if (tb) p2 = _edgePoint(tb, c2, c1, 5);
    return { x1: p1.x, y1: p1.y, x2: p2.x, y2: p2.y };
}

// topmost non-arrow item whose bounds (grown by `grow`) contain the point, or ""
function snapTarget(items, x, y, textH, grow) {
    for (let i = items.length - 1; i >= 0; i--) {
        const it = items[i];
        if (it.type === "arrow") continue;
        const b = bounds(it, textH(it.id));
        if (b && x >= b.x - grow && y >= b.y - grow && x <= b.x + b.w + grow && y <= b.y + b.h + grow) return it.id;
    }
    return "";
}
