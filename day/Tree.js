.pragma library

// The sunrise tree: one deterministic tree (fixed seed), revealed leaf by leaf. One leaf per on-time morning.
// The skeleton is generated once (BFS, apical leader + laterals). Leaf slots are ordered so the tree fills in
// from the trunk outward; a branch appears a few leaves before its first leaf (LEAD) and thickens with the
// leaves it carries (pipe model). Same history = same tree, every day, plus growth.
//
//   layout(history, w, h, vigour, extra)   geometry in px for a w x h box (base at bottom centre)
//   paint(ctx, L, look)                    draws it; look "dark" (pre-dawn silhouette) or "lit"
//
// history: day_wake chars (o on time, l late, m miss, L/M freeze-covered, r rest). extra: leaves to add on top
// (the leaf being awarded right now). Misses (m, M) lie on the ground as fallen leaves. vigour 0.15..1 droops
// the branches and leaves and drains the green.

const SEED = 0x6A45;
const MAXD = 7;
const LEAD = 3;          // a branch starts growing this many leaves before its first leaf
const W0 = 0.0105;        // branch width per sqrt(leaf) in trunk units

function rng(seed) {
    let a = seed >>> 0;
    return function () {
        a = (a + 0x6D2B79F5) | 0;
        let t = Math.imul(a ^ (a >>> 15), 1 | a);
        t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
        return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
}

let _sk = null;

function skeleton() {
    if (_sk) return _sk;
    const r = rng(SEED);
    const B = [];
    function add(p, d, rel, len, attach, leader) {
        const b = { i: B.length, p: p, d: d, rel: rel, len: len, at: attach, leader: leader,
                    bend: (r() - 0.5) * 0.9, kids: [] };
        B.push(b);
        if (p >= 0) B[p].kids.push(b.i);
        return b;
    }
    add(-1, 0, 0.03, 0.78, 0, true);
    for (let q = 0; q < B.length; q++) {
        const b = B[q];
        if (b.d >= MAXD || b.len < 0.1) continue;
        if (b.d === 0) {
            add(b.i, 1, -0.50 - r() * 0.1, 0.95 + r() * 0.08, 0.92, false);
            add(b.i, 1, 0.47 + r() * 0.1, 0.92 + r() * 0.08, 1.0, false);
            add(b.i, 1, 0.06 + (r() - 0.5) * 0.1, 0.98, 0.98, true);
            continue;
        }
        add(b.i, b.d + 1, (r() - 0.5) * 0.34, b.len * (0.80 + r() * 0.07), 1.0, true);
        const side = r() < 0.5 ? -1 : 1;
        add(b.i, b.d + 1, side * (0.50 + r() * 0.32), b.len * (0.64 + r() * 0.1), 0.55 + r() * 0.4, false);
        if (r() < (b.leader ? 0.6 : 0.32))
            add(b.i, b.d + 1, -side * (0.44 + r() * 0.3), b.len * (0.58 + r() * 0.1), 0.45 + r() * 0.45, false);
    }
    // leaf slots: outer branches carry more; the key orders the reveal (BFS index plus jitter)
    const slots = [];
    for (const b of B) {
        if (b.d < 1) continue;
        const n = b.d < 2 ? 1 : b.d < 4 ? 3 : 4;
        for (let j = 0; j < n; j++) {
            slots.push({ b: b.i, t: 0.38 + 0.62 * ((j + 0.5 + (r() - 0.5) * 0.6) / n),
                         side: r() < 0.5 ? -1 : 1, size: 0.85 + r() * 0.4, spin: (r() - 0.5) * 0.7,
                         hue: r(), key: b.i + r() * 7 });
        }
    }
    slots.sort((a, c) => a.key - c.key);
    const need = B.map(() => 1e9);
    slots.forEach((s, rank) => { if (rank < need[s.b]) need[s.b] = rank; });
    for (let i = B.length - 1; i > 0; i--) need[B[i].p] = Math.min(need[B[i].p], need[i]);
    need[0] = 0;
    _sk = { B: B, slots: slots, need: need };
    return _sk;
}

function slotCount() { return skeleton().slots.length; }

function counts(history) {
    const h = String(history ?? "");
    let o = 0, miss = 0;
    for (const ch of h) {
        if (ch === "o") o++;
        else if (ch === "m" || ch === "M") miss++;
    }
    return { leaves: o, misses: miss };
}

function clamp(x, a, b) { return Math.max(a, Math.min(b, x)); }

function bez(p0, c, p1, t) {
    const u = 1 - t;
    return { x: u * u * p0.x + 2 * u * t * c.x + t * t * p1.x, y: u * u * p0.y + 2 * u * t * c.y + t * t * p1.y };
}

// Geometry for `n` leaves at `vigour`, in unit space (trunk = 1, y up, base at 0,0)
function grow(n, vigour) {
    const sk = skeleton();
    const B = sk.B;
    const v = clamp(vigour ?? 1, 0, 1);
    const L = slotCount();
    const cnt = B.map(() => 0);
    for (let k = 0; k < Math.min(n, L); k++) cnt[sk.slots[k].b] += 1;
    for (let i = B.length - 1; i > 0; i--) cnt[B[i].p] += cnt[i];
    const extraBlooms = Math.max(0, n - L);
    const g = B.map((b, i) => clamp((n - sk.need[i] + LEAD) / LEAD, 0, 1));
    // a sapling trunk grows out of the ground with the first leaves
    g[0] = clamp(0.45 + n * 0.11, 0.45, 1);
    const seg = new Array(B.length);
    for (const b of B) {
        let abs, start;
        if (b.p < 0) {
            abs = b.rel;
            start = { x: 0, y: 0 };
        } else {
            const ps = seg[b.p];
            abs = ps.abs + b.rel;
            abs *= 0.9;                                     // reach for the light
            const sag = (1 - v) * (0.08 + 0.065 * b.d);     // tired branches sag outward and down
            abs += (abs >= 0 ? 1 : -1) * sag;
            abs = clamp(abs, -2.1, 2.1);
            start = bez(ps.a, ps.c, ps.b, b.at * Math.min(1, ps.g / Math.max(0.001, b.at)));
            if (ps.g < b.at) start = ps.b;
        }
        const len = b.len * g[b.i] * (b.p < 0 ? 1.0 : 1.0);
        const end = { x: start.x + Math.sin(abs) * len, y: start.y + Math.cos(abs) * len };
        const mx = (start.x + end.x) / 2, my = (start.y + end.y) / 2;
        const bend = b.bend * len * 0.16;
        const c = { x: mx + Math.cos(abs) * bend, y: my - Math.sin(abs) * bend };
        const w = W0 * Math.sqrt(1 + cnt[b.i]) * (b.p < 0 ? 1.25 : 1);
        seg[b.i] = { a: start, b: end, c: c, abs: abs, g: g[b.i], w0: w, w1: w * 0.6, d: b.d, on: g[b.i] > 0.001 };
    }
    // the tip of a branch is as wide as its widest child that is showing
    for (const b of B) {
        let wk = 0;
        for (const k of b.kids) if (seg[k].on) wk = Math.max(wk, seg[k].w0);
        if (wk > 0) seg[b.i].w1 = Math.max(seg[b.i].w0 * 0.55, Math.min(seg[b.i].w0, wk));
    }
    const leaves = [];
    for (let k = 0; k < Math.min(n, L); k++) {
        const s = sk.slots[k];
        const sg = seg[s.b];
        const p = bez(sg.a, sg.c, sg.b, s.t);
        let ang = sg.abs + s.side * (0.95 + s.spin * 0.6);
        const down = s.side * Math.PI * 0.92;
        ang = ang + (down - ang) * (1 - v) * 0.5;               // leaves hang when the tree is tired
        leaves.push({ x: p.x, y: p.y, ang: ang, size: 0.13 * s.size, hue: s.hue, rank: k, bloom: false });
    }
    for (let k = 0; k < extraBlooms; k++) {
        const s = sk.slots[(k * 7) % L];
        const sg = seg[s.b];
        const p = bez(sg.a, sg.c, sg.b, Math.min(1, s.t + 0.08));
        leaves.push({ x: p.x, y: p.y, ang: sg.abs, size: 0.05 * s.size, hue: s.hue, rank: L + k, bloom: true });
    }
    return { seg: seg, leaves: leaves };
}

function bounds(G) {
    let x0 = -0.3, x1 = 0.3, y1 = 0.6;
    for (const s of G.seg) {
        if (!s.on) continue;
        x0 = Math.min(x0, s.b.x); x1 = Math.max(x1, s.b.x); y1 = Math.max(y1, s.b.y);
    }
    for (const l of G.leaves) {
        const tx = l.x + Math.sin(l.ang) * l.size * 1.4, ty = l.y + Math.cos(l.ang) * l.size * 1.4;
        x0 = Math.min(x0, tx); x1 = Math.max(x1, tx); y1 = Math.max(y1, ty);
    }
    return { x0: x0, x1: x1, y1: y1 };
}

// Layout in px. The scale is fitted to the grown tree (`fitN` leaves, default the shown count), so a sapling
// is drawn large and the camera pulls back as the tree fills in; capped so day one is not a giant twig.
function layout(history, w, h, vigour, extra, fitN) {
    const c = counts(history);
    const n = c.leaves + (extra ?? 0);
    const G = grow(n, vigour);
    const F = fitN !== undefined && fitN !== n ? grow(fitN, vigour) : G;
    const bb = bounds(F);
    const half = Math.max(-bb.x0, bb.x1);
    // the base sits GROUND px above the bottom so the fallen leaves have ground to lie on
    const ground = Math.round(h * 0.05);
    const ppu = Math.min((h - ground) * 0.95 / bb.y1, (w * 0.47) / half, (h - ground) / 3.5);
    const ox = w / 2, oy = h - ground;
    const fallen = [];
    const fr = rng(SEED ^ 0x51ab);
    for (let m = 0; m < c.misses; m++) {
        const sgn = m % 2 === 0 ? 1 : -1;
        const dx = sgn * (0.22 + fr() * 1.15);
        fallen.push({ x: dx, y: -0.006 - fr() * 0.02, ang: sgn * (1.35 + fr() * 0.4), size: 0.115 * (0.9 + fr() * 0.3),
                      hue: fr() });
    }
    return { ppu: ppu, ox: ox, oy: oy, G: G, fallen: fallen, n: n, misses: c.misses, vigour: clamp(vigour ?? 1, 0, 1) };
}

// px position of leaf `rank` (the newest: n - 1)
function leafPx(L, rank) {
    const l = L.G.leaves.find(q => q.rank === rank);
    if (!l) return null;
    return { x: L.ox + l.x * L.ppu, y: L.oy - l.y * L.ppu, ang: l.ang, size: l.size * L.ppu };
}

function hsl(h, s, l, a) {
    return "hsla(" + Math.round(h) + "," + Math.round(s * 100) + "%," + Math.round(l * 100) + "%," + (a ?? 1) + ")";
}

function leafColor(l, L, look) {
    const v = L.vigour;
    if (look === "dark") {
        const k = 0.022 + l.hue * 0.02;
        return "rgba(" + Math.round(k * 255 * 0.85) + "," + Math.round(k * 255 * 0.95) + "," + Math.round(k * 255 * 1.9) + ",1)";
    }
    if (l.bloom) return hsl(340 + l.hue * 20, 0.75, 0.82);
    const age = L.n - 1 - l.rank;
    const fresh = age < 7 ? (1 - age / 7) : 0;
    let hue = 128 - l.hue * 34 - fresh * 22;
    let sat = 0.46 + l.hue * 0.14 + fresh * 0.1;
    let lig = 0.34 + l.hue * 0.12 + fresh * 0.14;
    const tired = 1 - v;
    hue = hue + (52 - hue) * tired * 0.65;
    sat = sat * (1 - tired * 0.35);
    if (((l.rank * 2654435761) >>> 0) / 4294967296 < tired * 0.45) { hue = 34 + l.hue * 10; sat = 0.55; lig = 0.42; }
    return hsl(hue, sat, lig);
}

function leafPath(ctx, x, y, ang, size) {
    // a leaf from its base at (x, y) pointing along ang (0 = up, screen space y down)
    const dx = Math.sin(ang), dy = -Math.cos(ang);
    const nx = -dy, ny = dx;
    const len = size * 1.55, wid = size * 0.55;
    const tx = x + dx * len, ty = y + dy * len;
    ctx.moveTo(x, y);
    ctx.quadraticCurveTo(x + dx * len * 0.45 + nx * wid, y + dy * len * 0.45 + ny * wid, tx, ty);
    ctx.quadraticCurveTo(x + dx * len * 0.45 - nx * wid, y + dy * len * 0.45 - ny * wid, x, y);
}

function paintLeaf(ctx, x, y, ang, size, color, vein) {
    ctx.beginPath();
    leafPath(ctx, x, y, ang, size);
    ctx.fillStyle = color;
    ctx.fill();
    if (vein) {
        const dx = Math.sin(ang), dy = -Math.cos(ang);
        ctx.beginPath();
        ctx.moveTo(x, y);
        ctx.lineTo(x + dx * size * 1.2, y + dy * size * 1.2);
        ctx.strokeStyle = vein;
        ctx.lineWidth = Math.max(0.6, size * 0.06);
        ctx.stroke();
    }
}

function paint(ctx, L, look) {
    const X = x => L.ox + x * L.ppu;
    const Y = y => L.oy - y * L.ppu;
    const dark = look === "dark";
    const bark = dark ? "rgb(6,6,15)" : "rgb(58,40,34)";
    const barkLit = dark ? null : "rgba(255,196,140,0.28)";
    // fallen leaves first (on the ground, behind the trunk)
    for (const f of L.fallen) {
        const col = dark ? "rgb(14,13,26)" : hsl(28 + f.hue * 14, 0.5, 0.36 + f.hue * 0.08);
        paintLeaf(ctx, X(f.x), Y(f.y), f.ang, f.size * L.ppu, col, null);
    }
    // branches as tapered, slightly curved bodies
    ctx.fillStyle = bark;
    for (const s of L.G.seg) {
        if (!s.on) continue;
        const a = { x: X(s.a.x), y: Y(s.a.y) }, b = { x: X(s.b.x), y: Y(s.b.y) }, c = { x: X(s.c.x), y: Y(s.c.y) };
        const w0 = Math.max(0.8, s.w0 * L.ppu), w1 = Math.max(0.6, s.w1 * L.ppu);
        const dx = b.x - a.x, dy = b.y - a.y;
        const len = Math.max(0.001, Math.hypot(dx, dy));
        const nx = -dy / len, ny = dx / len;
        ctx.beginPath();
        ctx.moveTo(a.x + nx * w0 / 2, a.y + ny * w0 / 2);
        ctx.quadraticCurveTo(c.x + nx * (w0 + w1) / 4, c.y + ny * (w0 + w1) / 4, b.x + nx * w1 / 2, b.y + ny * w1 / 2);
        ctx.lineTo(b.x - nx * w1 / 2, b.y - ny * w1 / 2);
        ctx.quadraticCurveTo(c.x - nx * (w0 + w1) / 4, c.y - ny * (w0 + w1) / 4, a.x - nx * w0 / 2, a.y - ny * w0 / 2);
        ctx.closePath();
        ctx.fill();
        ctx.beginPath();
        ctx.arc(b.x, b.y, w1 / 2, 0, Math.PI * 2);
        ctx.fill();
    }
    // the trunk flares into the ground
    const t0 = L.G.seg[0];
    if (t0) {
        const w = Math.max(1, t0.w0 * L.ppu);
        ctx.beginPath();
        ctx.moveTo(X(0) - w * 1.6, Y(0) + 2);
        ctx.quadraticCurveTo(X(0) - w * 0.55, Y(0) - w * 0.2, X(0) - w * 0.5, Y(0) - w * 1.4);
        ctx.lineTo(X(0) + w * 0.5, Y(0) - w * 1.4);
        ctx.quadraticCurveTo(X(0) + w * 0.55, Y(0) - w * 0.2, X(0) + w * 1.6, Y(0) + 2);
        ctx.closePath();
        ctx.fill();
    }
    // a warm rim on the sun side (lit look only)
    if (barkLit) {
        ctx.fillStyle = barkLit;
        for (const s of L.G.seg) {
            if (!s.on || s.w0 * L.ppu < 2.5) continue;
            const a = { x: X(s.a.x), y: Y(s.a.y) }, b = { x: X(s.b.x), y: Y(s.b.y) }, c = { x: X(s.c.x), y: Y(s.c.y) };
            const w0 = s.w0 * L.ppu, w1 = s.w1 * L.ppu;
            ctx.beginPath();
            ctx.moveTo(a.x + w0 * 0.5, a.y);
            ctx.quadraticCurveTo(c.x + (w0 + w1) / 4, c.y, b.x + w1 * 0.5, b.y);
            ctx.lineTo(b.x + w1 * 0.15, b.y);
            ctx.quadraticCurveTo(c.x + (w0 + w1) / 12, c.y, a.x + w0 * 0.15, a.y);
            ctx.closePath();
            ctx.fill();
        }
    }
    for (const l of L.G.leaves) {
        if (l.skip) continue;
        const col = leafColor(l, L, look);
        if (l.bloom) {
            ctx.beginPath();
            ctx.arc(X(l.x), Y(l.y), Math.max(1.5, l.size * L.ppu * 0.5), 0, Math.PI * 2);
            ctx.fillStyle = dark ? "rgb(16,16,30)" : col;
            ctx.fill();
            continue;
        }
        paintLeaf(ctx, X(l.x), Y(l.y), l.ang, l.size * L.ppu, col, dark ? null : "rgba(255,255,230,0.16)");
    }
}

// mark leaves at rank >= from as hidden (drawn by the overlay instead)
function hideFrom(L, from) {
    for (const l of L.G.leaves) l.skip = l.rank >= from;
    return L;
}
