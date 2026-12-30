.pragma library
// Recency order for the workspace panel: the suggestion is where you were last.

// ws moves to the front of recent (most recently left first)
function visit(recent, ws) {
    return [ws].concat(recent.filter(function (x) { return x !== ws; }));
}

// ids without the current one, most recently visited first; never visited ones last, by number
function order(recent, ids, here) {
    function rank(id) { const i = recent.indexOf(id); return i < 0 ? 1000 : i; }
    return ids.filter(function (id) { return id !== here; })
              .sort(function (a, b) { return rank(a) - rank(b) || a - b; });
}

// workspace ids from `hyprctl clients -j`, by the latest focus of any window on each
function fromClients(clients) {
    const out = [];
    clients.filter(function (c) { return c.workspace && c.workspace.id > 0 && c.focusHistoryID >= 0; })
           .sort(function (a, b) { return a.focusHistoryID - b.focusHistoryID; })
           .forEach(function (c) { if (out.indexOf(c.workspace.id) < 0) out.push(c.workspace.id); });
    return out;
}

// what is known first, then anything only in the older list
function merge(recent, older) {
    return recent.concat(older.filter(function (x) { return recent.indexOf(x) < 0; }));
}
