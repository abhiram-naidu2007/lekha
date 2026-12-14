const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const sys = app.sys;
const layout = app.layout;
const ink = app.ink;
const icons = app.icons;
const graph_mod = app.graph_mod;
const table = app.table;
const Color = app.Color;
const Rect = app.Rect;
const Mods = app.Mods;
const formatDate = app.formatDate;
const deinit = App.deinit;
const u = App.u;
const sidebarW = App.sidebarW;
const canvasRect = App.canvasRect;
const headerH = App.headerH;
const importInbox = App.importInbox;
const title = App.title;
const refilter = App.refilter;
const saveNow = App.saveNow;
const open = App.open;
const text = App.text;
const cachedLine = App.cachedLine;
const textW = App.textW;
const frame = App.frame;
const closeQuick = App.closeQuick;
const noteTitle = App.noteTitle;
const ensureVisible = App.ensureVisible;
const headBtnRect = App.headBtnRect;
const cursor = App.cursor;
const button = App.button;
const pinRect = App.pinRect;

// ------------------------------------------------------------ graph view

/// Where the graph's pins live: a file in the notes folder, so they travel with the notes.
pub fn pinsPath(a: *const App, buf: []u8) []const u8 {
    return std.fmt.bufPrint(buf, "{s}/.graph-pins", .{a.st.root}) catch "";
}

pub fn savePins(a: *App) void {
    const g = &(a.gv orelse return);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a.gpa);
    g.writePins(&out) catch return;
    var pb: [1024]u8 = undefined;
    sys.writeAtomic(a.pinsPath(&pb), out.items) catch |e| a.ioFail("save the graph layout", e);
}

pub fn openGraph(a: *App, local: bool) void {
    a.saveNow();
    a.closeQuick();
    if (a.gv == null) {
        a.gv = .{ .gpa = a.gpa };
        var pb: [1024]u8 = undefined;
        if (sys.readFile(a.gpa, a.pinsPath(&pb), 1 << 20)) |data| {
            defer a.gpa.free(data);
            a.gv.?.readPins(data);
        } else |_| {}
    }
    const g = &a.gv.?;
    const was_local = g.local;
    g.local = local;
    a.rebuildGraph();
    if (!a.graph_on or was_local != local) g.fitted = false;
    a.graph_on = true;
    a.drag = .none;
    a.needs_frame = true;
}

pub fn closeGraph(a: *App) void {
    if (a.gv) |*g| g.keep(&a.st);
    a.graph_on = false;
    a.drag = .none;
    defer a.importInbox();
    a.needs_frame = true;
}

pub fn rebuildGraph(a: *App) void {
    const g = &a.gv.?;
    const n = a.st.notes.items.len;
    const titles = a.gpa.alloc([]u8, n) catch return;
    var made: usize = 0;
    defer {
        for (titles[0..made]) |t| a.gpa.free(t);
        a.gpa.free(titles);
    }
    for (0..n) |i| {
        const t = a.noteTitle(i);
        titles[i] = a.gpa.alloc(u8, t.len) catch return;
        made += 1;
        for (t, 0..) |ch, k| titles[i][k] = std.ascii.toLower(ch);
    }
    g.build(&a.st, @ptrCast(titles)) catch return;
    g.markNear(if (a.note) |i| @intCast(i) else null);
    a.lightGraph();
    // settle most of the layout before the first frame (about 8 ms at most), then let the
    // rest play out as a short animation
    const t0 = sys.nowNs();
    var k: u32 = 0;
    while (k < 400 and g.alpha > 0.08 and sys.nowNs() - t0 < 8_000_000) : (k += 1) _ = g.step();
}

/// Search dims the notes that do not match.
pub fn lightGraph(a: *App) void {
    const g = if (a.gv) |*x| x else return;
    const filtering = a.search.text.items.len > 0 or a.folder != null;
    var on = a.gpa.alloc(bool, a.st.notes.items.len) catch return;
    defer a.gpa.free(on);
    @memset(on, !filtering);
    if (filtering) for (a.visible.items) |vi| {
        if (vi < on.len) on[vi] = true;
    };
    for (g.nodes.items, 0..) |*nd, i| {
        if (nd.note) |ni| {
            nd.lit = ni < on.len and on[ni];
        } else {
            nd.lit = !filtering;
            for (g.neighbours(@intCast(i))) |nb| if (g.nodes.items[nb].note) |ni| if (ni < on.len and on[ni]) {
                nd.lit = true;
            };
        }
    }
}

pub fn graphArea(a: *const App) Rect {
    const cv = a.canvasRect();
    const hh = a.headerH();
    return .{ .x = cv.x, .y = cv.y + hh, .w = cv.w, .h = cv.h - hh };
}

pub fn toScreen(a: *const App, g: *const graph_mod.Graph, wx: f32, wy: f32) [2]f32 {
    const ar = a.graphArea();
    const k = g.zoom * a.u(1);
    return .{ (wx - g.cam_x) * k + ar.x + ar.w / 2, (wy - g.cam_y) * k + ar.y + ar.h / 2 };
}

pub fn graphNodePub(a: *App, name: []const u8) ?[2]f32 {
    const g = &(a.gv orelse return null);
    for (g.nodes.items) |nd| if (nd.note) |ni| if (std.mem.eql(u8, a.noteTitle(ni), name)) return a.toScreen(g, nd.x, nd.y);
    return null;
}

pub fn toWorld(a: *const App, g: *const graph_mod.Graph, sx: f32, sy: f32) [2]f32 {
    const ar = a.graphArea();
    const k = g.zoom * a.u(1);
    return .{ (sx - ar.x - ar.w / 2) / k + g.cam_x, (sy - ar.y - ar.h / 2) / k + g.cam_y };
}

pub fn nodeAt(a: *const App, x: f32, y: f32) ?u32 {
    const g = &(a.gv orelse return null);
    var best: ?u32 = null;
    var best_d: f32 = std.math.inf(f32);
    const k = g.zoom * a.u(1);
    for (g.nodes.items, 0..) |*nd, i| {
        if (!nd.near) continue;
        const p = a.toScreen(g, nd.x, nd.y);
        const d = @sqrt((p[0] - x) * (p[0] - x) + (p[1] - y) * (p[1] - y));
        const reach = @max(nd.radius() * k, a.u(5)) + a.u(4);
        if (d < reach and d < best_d) {
            best_d = d;
            best = @intCast(i);
        }
    }
    return best;
}

pub fn graphMove(a: *App, x: f32, y: f32) void {
    const g = &a.gv.?;
    const dx = x - g.last_x;
    const dy = y - g.last_y;
    g.last_x = x;
    g.last_y = y;
    switch (a.drag) {
        .graph_node => {
            g.moved += @abs(dx) + @abs(dy);
            const nd = &g.nodes.items[g.drag.?];
            const w = a.toWorld(g, x, y);
            nd.x = w[0];
            nd.y = w[1];
            if (g.moved > 3) g.alpha = @max(g.alpha, 0.25);
        },
        .graph_pan => {
            g.moved += @abs(dx) + @abs(dy);
            g.user_cam = true;
            const k = g.zoom * a.u(1);
            g.cam_x -= dx / k;
            g.cam_y -= dy / k;
        },
        else => g.hover = if (a.graphArea().contains(x, y) and x >= a.sidebarW()) a.nodeAt(x, y) else null,
    }
}

pub fn graphPress(a: *App, x: f32, y: f32) void {
    const g = &a.gv.?;
    // header switches
    for (a.graphButtons(), 0..) |rc, i| if (rc.contains(x, y)) {
        switch (i) {
            0 => a.openGraph(!g.local),
            1 => {
                g.show_tags = !g.show_tags;
                a.rebuildGraph();
                g.user_cam = false;
            },
            else => g.fitted = false,
        }
        return;
    };
    if (!a.graphArea().contains(x, y)) return;
    g.last_x = x;
    g.last_y = y;
    g.moved = 0;
    if (a.nodeAt(x, y)) |ni| {
        g.drag = ni;
        g.nodes.items[ni].fixed = true;
        a.drag = .graph_node;
    } else a.drag = .graph_pan;
}

pub fn graphRelease(a: *App, mods: Mods) void {
    const g = &a.gv.?;
    const was = a.drag;
    a.drag = .none;
    if (was != .graph_node) return;
    const ni = g.drag orelse return;
    g.drag = null;
    const nd = &g.nodes.items[ni];
    // dragged somewhere: it stays there (saved); Alt+click lets it float again
    if (g.moved > 4) {
        g.pin(&a.st, ni, true);
        a.savePins();
        return;
    }
    nd.fixed = nd.pinned;
    if (mods.alt) {
        if (nd.pinned) {
            g.pin(&a.st, ni, false);
            a.savePins();
            g.alpha = @max(g.alpha, 0.3);
        }
        return;
    }
    // a click: a note opens (Ctrl keeps the graph, centred on it); a tag filters the notes
    if (nd.note) |note| {
        g.keep(&a.st);
        if (mods.ctrl) {
            if (a.note != note) a.open(note);
            g.local = true;
            g.markNear(@intCast(note));
            g.fitted = false;
            g.alpha = @max(g.alpha, 0.5);
        } else {
            a.closeGraph();
            if (a.note != note) a.open(note);
            a.ensureVisible(note);
        }
    } else if (nd.tag) |t| {
        const tag = a.gpa.dupe(u8, t) catch return;
        defer a.gpa.free(tag);
        if (std.ascii.eqlIgnoreCase(a.search.text.items, tag)) a.search.clear() else {
            a.search.clear();
            a.search.insert(a.gpa, tag);
        }
        a.refilter();
    }
}

pub fn graphZoom(a: *App, x: f32, y: f32, f: f32) void {
    const g = &a.gv.?;
    const before = a.toWorld(g, x, y);
    g.zoom = std.math.clamp(g.zoom * f, 0.08, 6);
    g.user_cam = true;
    const after = a.toWorld(g, x, y);
    g.cam_x += before[0] - after[0];
    g.cam_y += before[1] - after[1];
    a.needs_frame = true;
}

pub fn graphKey(a: *App, sym: u32, m: Mods) void {
    const g = &a.gv.?;
    if (m.ctrl or m.alt) return;
    const ar = a.graphArea();
    switch (sym) {
        c.XKB_KEY_Escape => a.closeGraph(),
        c.XKB_KEY_l => a.openGraph(!g.local),
        c.XKB_KEY_t => {
            g.show_tags = !g.show_tags;
            a.rebuildGraph();
            g.user_cam = false;
        },
        c.XKB_KEY_f, c.XKB_KEY_0 => g.fitted = false,
        c.XKB_KEY_plus, c.XKB_KEY_equal => a.graphZoom(ar.x + ar.w / 2, ar.y + ar.h / 2, 1.25),
        c.XKB_KEY_minus => a.graphZoom(ar.x + ar.w / 2, ar.y + ar.h / 2, 0.8),
        c.XKB_KEY_Return => if (a.note) |ni| {
            a.closeGraph();
            a.ensureVisible(ni);
        },
        else => {},
    }
}

/// "Local", "Tags" and "Fit" in the header.
pub fn graphButtons(a: *App) [3]Rect {
    const cv = a.canvasRect();
    const hh = a.headerH();
    const f = a.fonts.fileForWeight(.sans, .medium);
    const sz = a.u(10.5);
    const names = [_][]const u8{ "Local", "Tags", "Fit" };
    var out: [3]Rect = undefined;
    var x = a.headBtnRect(0).x - a.u(8);
    var i: usize = names.len;
    while (i > 0) {
        i -= 1;
        const w = a.textW(names[i], f, sz) + a.u(18);
        x -= w + a.u(4);
        out[i] = .{ .x = x, .y = cv.y + (hh - a.u(22)) / 2, .w = w, .h = a.u(22) };
    }
    return out;
}

pub fn edgeQuad(out: *std.ArrayList([2]f32), gpa: std.mem.Allocator, p: [2]f32, q: [2]f32, w: f32) void {
    const dx = q[0] - p[0];
    const dy = q[1] - p[1];
    const len = @sqrt(dx * dx + dy * dy);
    if (len < 0.5) return;
    const nx = -dy / len * w / 2;
    const ny = dx / len * w / 2;
    out.appendSlice(gpa, &.{
        .{ p[0] + nx, p[1] + ny }, .{ p[0] - nx, p[1] - ny }, .{ q[0] + nx, q[1] + ny },
        .{ q[0] + nx, q[1] + ny }, .{ p[0] - nx, p[1] - ny }, .{ q[0] - nx, q[1] - ny },
    }) catch {};
}

pub fn drawGraph(a: *App) void {
    const tdraw0 = sys.nowNs();
    defer app.gtrace_draw += sys.nowNs() - tdraw0;
    const r = a.r;
    const th = &a.th;
    const g = &a.gv.?;
    const cv = a.canvasRect();
    const ar = a.graphArea();
    const hh = a.headerH();
    const tg0 = sys.nowNs();
    const moving = g.step();
    app.gtrace_step += sys.nowNs() - tg0;
    if (moving) a.anim = true;
    if (!g.fitted) {
        g.fit(ar.w / a.u(1), ar.h / a.u(1));
        g.fitted = true;
        g.user_cam = false;
    } else if (moving and !g.user_cam) g.fitSmooth(ar.w / a.u(1), ar.h / a.u(1), 0.2);
    const k = g.zoom * a.u(1);
    r.clip(ar);
    // focus: the hovered node (or the one being dragged) and its neighbours
    const focus: ?u32 = g.drag orelse g.hover;
    const lit_hi = a.gpa.alloc(bool, g.nodes.items.len) catch {
        r.clip(null);
        return;
    };
    defer a.gpa.free(lit_hi);
    @memset(lit_hi, false);
    if (focus) |f| {
        lit_hi[f] = true;
        for (g.neighbours(f)) |nb| lit_hi[nb] = true;
    }
    // edges, in two batches: quiet and focused
    a.gverts.clearRetainingCapacity();
    a.gverts_hi.clearRetainingCapacity();
    const ew = @max(1, a.u(0.8) * @min(g.zoom, 1.6));
    for (g.edges.items) |e| {
        const p = &g.nodes.items[e[0]];
        const q = &g.nodes.items[e[1]];
        if (!p.near or !q.near) continue;
        const ps = a.toScreen(g, p.x, p.y);
        const qs = a.toScreen(g, q.x, q.y);
        if (@max(ps[0], qs[0]) < ar.x or @min(ps[0], qs[0]) > ar.x + ar.w or @max(ps[1], qs[1]) < ar.y or @min(ps[1], qs[1]) > ar.y + ar.h) continue;
        const hi = focus != null and (e[0] == focus.? or e[1] == focus.?);
        if (hi) edgeQuad(&a.gverts_hi, a.gpa, ps, qs, ew * 1.6) else a.gverts.appendSlice(a.gpa, &.{ ps, qs }) catch {};
    }
    const dim_all = focus != null;
    r.streamLines(a.gverts.items, th.subtext.alpha(if (dim_all) 0.12 else 0.3));
    r.streamMesh(a.gverts_hi.items, 0, 0, 1, th.ink(.accent).alpha(0.75), .solid);
    // nodes
    for (g.nodes.items, 0..) |*nd, i| {
        if (!nd.near) continue;
        const p = a.toScreen(g, nd.x, nd.y);
        const rad = @max(nd.radius() * k, a.u(2.5));
        if (p[0] + rad < ar.x or p[0] - rad > ar.x + ar.w or p[1] + rad < ar.y or p[1] - rad > ar.y + ar.h) continue;
        var col = if (nd.note == null) th.ink(.accent) else if (nd.color == .ink) th.subtext else th.ink(nd.color);
        var alpha: f32 = 1;
        if (!nd.lit) alpha = 0.18;
        if (dim_all and !lit_hi[i]) alpha *= 0.3;
        col = col.alpha(alpha);
        const current = nd.note != null and a.note == nd.note.?;
        if (nd.note == null) {
            // tags: a hollow ring
            r.border(.{ .x = p[0] - rad, .y = p[1] - rad, .w = rad * 2, .h = rad * 2 }, th.bg, col, @max(1.5, rad * 0.3), rad);
        } else r.rect(p[0] - rad, p[1] - rad, rad * 2, rad * 2, col, rad);
        // pinned: a small pin dot above the node
        if (nd.pinned) r.rect(p[0] - a.u(1.6), p[1] - rad - a.u(4.5), a.u(3.2), a.u(3.2), th.fg.alpha(0.7 * alpha), a.u(1.6));
        if (current) {
            const rr = rad + a.u(3);
            r.border(.{ .x = p[0] - rr, .y = p[1] - rr, .w = rr * 2, .h = rr * 2 }, th.bg.alpha(0), th.ink(.accent).alpha(alpha), a.u(1.5), rr);
        }
    }
    // labels: fade in with zoom; always for the focus, its neighbours and the open note
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    const f_med = a.fonts.fileForWeight(.sans, .medium);
    const zoom_alpha = std.math.clamp((g.zoom - 0.55) / 0.35, 0, 1);
    const sz = a.u(10) * std.math.clamp(g.zoom, 0.85, 1.25);
    for (g.nodes.items, 0..) |*nd, i| {
        if (!nd.near) continue;
        const current = nd.note != null and a.note == nd.note.?;
        const strong = lit_hi[i] or current;
        var alpha = if (strong) 1 else zoom_alpha;
        if (!nd.lit) alpha *= 0.3;
        if (dim_all and !lit_hi[i]) alpha *= 0.25;
        if (alpha < 0.03) continue;
        const p = a.toScreen(g, nd.x, nd.y);
        if (p[0] < ar.x - a.u(80) or p[0] > ar.x + ar.w + a.u(80) or p[1] < ar.y - a.u(20) or p[1] > ar.y + ar.h + a.u(20)) continue;
        const name = if (nd.tag) |t| t else a.noteTitle(nd.note.?);
        const label = if (name.len == 0) "Untitled" else name;
        const f = if (focus != null and focus.? == i) f_med else f_reg;
        const max_w = a.u(150);
        const rad = @max(nd.radius() * k, a.u(2.5));
        const lcol = (if (strong) th.fg else th.subtext).alpha(alpha);
        if (a.cachedLine(label, f, sz)) |ln| if (ln.width <= max_w) {
            a.fonts.draw(a.r, ln.glyphs.items, p[0] - ln.width / 2, p[1] + rad + sz * 1.25, lcol);
            continue;
        };
        const w = @min(a.textW(label, f, sz), max_w);
        _ = a.text(label, p[0] - w / 2, p[1] + rad + sz * 1.25, f, sz, lcol, max_w);
    }
    r.clip(null);

    // header
    if (true) {
        const f = a.fonts.fileForWeight(.sans, .medium);
        const sz2 = a.u(10.5);
        var cb: [64]u8 = undefined;
        var shown: usize = 0;
        for (g.nodes.items) |nd| if (nd.near and nd.note != null) {
            shown += 1;
        };
        var links: usize = 0;
        for (g.edges.items) |e| if (g.nodes.items[e[0]].near and g.nodes.items[e[1]].near and g.nodes.items[e[0]].note != null and g.nodes.items[e[1]].note != null) {
            links += 1;
        };
        const head = std.fmt.bufPrint(&cb, "{s} · {d} notes · {d} links", .{ if (g.local) "Local graph" else "Graph", shown, links }) catch "Graph";
        const tw = a.textW(head, f, sz2);
        const btns = a.graphButtons();
        const hx = cv.x + (cv.w - tw) / 2;
        if (hx + tw + a.u(10) < btns[0].x) _ = a.text(head, hx, cv.y + hh * 0.5 + sz2 * 0.36, f, sz2, th.dim, null);
        const on = [_]bool{ g.local, g.show_tags, false };
        const names = [_][]const u8{ "Local", "Tags", "Fit" };
        for (btns, 0..) |rc, i| {
            if (on[i]) r.rectR(rc, th.ink(.accent).alpha(0.18), a.u(6)) else if (a.hover(rc)) r.rectR(rc, th.surface.alpha(0.9), a.u(6));
            _ = a.text(names[i], rc.x + a.u(9), rc.y + rc.h / 2 + sz2 * 0.36, f, sz2, if (on[i]) th.ink(.accent) else th.subtext, null);
        }
        a.icon(.sidebar, cv.x + a.u(10), cv.y + (hh - a.u(22)) / 2, a.u(22), th.subtext, a.hover(a.toggleRect()));
        a.icon(.compose, cv.x + cv.w - a.u(32), cv.y + (hh - a.u(22)) / 2, a.u(22), th.subtext, a.hover(a.newRect()));
    }
    // the hovered note's preview, as a card by the cursor
    if (g.hover) |hv| if (g.drag == null) if (g.nodes.items[hv].note) |ni| {
        const m = &a.st.notes.items[ni];
        if (m.preview.len > 0) {
            const cw = a.u(230);
            var x = a.mx + a.u(14);
            var y = a.my + a.u(14);
            if (x + cw > ar.x + ar.w) x = a.mx - cw - a.u(14);
            const ch = a.u(58);
            if (y + ch > ar.y + ar.h) y = a.my - ch - a.u(14);
            const rc: Rect = .{ .x = x, .y = y, .w = cw, .h = ch };
            r.shadow(rc, th.crust.alpha(0.35), a.u(10), a.u(14));
            r.border(rc, th.mantle, th.surface1.alpha(0.8), 1, a.u(10));
            _ = a.text(a.noteTitle(ni), x + a.u(12), y + a.u(20), f_med, a.u(11.5), th.fg, cw - a.u(24));
            _ = a.text(m.preview, x + a.u(12), y + a.u(40), f_reg, a.u(10.5), th.subtext, cw - a.u(24));
        }
    };
}

pub fn toggleRect(a: *const App) Rect {
    const cv = a.canvasRect();
    const hh = @round(a.u(34));
    return .{ .x = cv.x + a.u(10), .y = cv.y + (hh - a.u(22)) / 2, .w = a.u(22), .h = a.u(22) };
}

pub fn newRect(a: *const App) Rect {
    const cv = a.canvasRect();
    const hh = @round(a.u(34));
    return .{ .x = cv.x + cv.w - a.u(32), .y = cv.y + (hh - a.u(22)) / 2, .w = a.u(22), .h = a.u(22) };
}

pub fn hover(a: *const App, rc: Rect) bool {
    return rc.contains(a.mx, a.my);
}

/// A line icon centred in a square button; `inner` is the drawn size as a share of it.
pub fn icon(a: *App, which: icons.Icon, x: f32, y: f32, size: f32, col: Color, hot: bool) void {
    if (hot) a.r.rect(x, y, size, size, a.th.surface1.alpha(0.8), size * 0.25);
    const inner = @round(size * 0.78);
    const o = @round((size - inner) / 2);
    a.painter.draw(a.r, which, x + o, y + o, inner, col, 1.55);
}

/// "Aa", the text tool.
pub fn textIcon(a: *App, x: f32, y: f32, size: f32, col: Color) void {
    const f = a.fonts.fileForWeight(.sans, .semibold);
    const sz = size * 0.5;
    a.line.set(a.fonts, "Aa", f, sz);
    a.fonts.draw(a.r, a.line.glyphs.items, @round(x + (size - a.line.width) / 2), @round(y + size / 2 + sz * 0.36), col);
}

// sidebar geometry
pub fn searchRect(a: *const App) Rect {
    return .{ .x = a.u(10), .y = a.u(10), .w = a.sidebarW() - a.u(20), .h = a.u(26) };
}

pub fn folderRowH(a: *const App) f32 {
    return @round(a.u(24));
}

pub fn filterBarTop(a: *const App) f32 {
    return a.u(42);
}

pub fn foldersTop(a: *const App) f32 {
    return a.u(70);
}

pub fn tagsShown(a: *const App) usize {
    return if (a.show_all_tags) a.tag_list.items.len else @min(a.tag_list.items.len, 6);
}

pub fn tagsTop(a: *const App) f32 {
    return a.foldersTop() + @as(f32, @floatFromInt(a.st.folders.items.len + 5)) * a.folderRowH() + a.u(6);
}

pub fn notesHeaderTop(a: *const App) f32 {
    const n = a.tagsShown();
    const tags_h = if (n > 0) a.u(22) + @as(f32, @floatFromInt(n)) * a.folderRowH() else 0;
    return a.tagsTop() + tags_h + a.u(4);
}

pub fn notesTop(a: *const App) f32 {
    return a.notesHeaderTop() + a.u(22);
}

pub fn noteRowH(a: *const App) f32 {
    return @round(a.u(if (a.compact_list) 30 else 52));
}

pub fn drawSidebar(a: *App) void {
    const r = a.r;
    const th = &a.th;
    const sw = a.sidebarW();
    r.rect(0, 0, sw, a.height, th.mantle, 0);
    r.rect(sw - 1, 0, 1, a.height, th.surface.alpha(0.9), 0);

    // search
    const sr = a.searchRect();
    r.border(sr, th.surface.alpha(0.9), if (a.search_focus) th.ink(.accent).alpha(0.7) else th.surface1.alpha(0.0), 1.2, a.u(7));
    a.icon(.search, sr.x + a.u(3), sr.y + (sr.h - a.u(20)) / 2, a.u(20), th.dim, false);
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    const f_med = a.fonts.fileForWeight(.sans, .medium);
    const f_semi = a.fonts.fileForWeight(.sans, .semibold);
    const sz = a.u(11.5);
    const tx = sr.x + a.u(25);
    const base = sr.y + sr.h / 2 + sz * 0.36;
    if (a.search.text.items.len == 0) {
        _ = a.text("Search", tx, base, f_reg, sz, th.dim, null);
        if (a.search_focus) r.rect(tx, sr.y + a.u(6), 1.5, sr.h - a.u(12), th.fg, 0);
    } else {
        const w = a.text(a.search.text.items, tx, base, f_reg, sz, th.fg, sr.w - a.u(54));
        if (a.search_focus) r.rect(tx + @min(w, a.textW(a.search.text.items[0..a.search.caret], f_reg, sz)), sr.y + a.u(6), 1.5, sr.h - a.u(12), th.fg, 0);
    }
    // Search-all-notes button on right edge of search bar
    {
        const far: Rect = .{ .x = sr.x + sr.w - a.u(26), .y = sr.y + a.u(3), .w = a.u(22), .h = sr.h - a.u(6) };
        if (a.hover(far)) r.rectR(far, th.surface1.alpha(0.9), a.u(4));
        const fw = a.textW("All", f_reg, a.u(9.5));
        _ = a.text("All", far.x + (far.w - fw) / 2, far.y + far.h / 2 + a.u(9.5) * 0.36, f_reg, a.u(9.5), if (a.hover(far)) th.fg else th.dim, null);
    }

    // smart filter pills
    {
        const fy = a.filterBarTop();
        const fh = a.u(20);
        const pills = [_]struct { lbl: []const u8, q: []const u8 }{
            .{ .lbl = "All", .q = "" },
            .{ .lbl = "Pinned", .q = "is:pinned" },
            .{ .lbl = "Tasks", .q = "todo:" },
            .{ .lbl = "Ink", .q = "has:ink" },
        };
        const gap = a.u(4);
        const pw = (sw - a.u(20) - gap * 3) / 4;
        for (pills, 0..) |p, pi| {
            const pr: Rect = .{ .x = a.u(10) + @as(f32, @floatFromInt(pi)) * (pw + gap), .y = fy, .w = pw, .h = fh };
            const active = std.mem.eql(u8, a.search.text.items, p.q);
            r.rectR(pr, if (active) th.ink(.accent).alpha(0.22) else if (a.hover(pr)) th.surface1.alpha(0.9) else th.surface.alpha(0.7), a.u(5));
            const lw = a.textW(p.lbl, f_reg, a.u(10));
            _ = a.text(p.lbl, pr.x + (pr.w - lw) / 2, pr.y + pr.h / 2 + a.u(10) * 0.36, f_reg, a.u(10), if (active) th.ink(.accent) else th.subtext, null);
        }
    }

    // folders
    var y = a.foldersTop();
    const rh = a.folderRowH();
    const names_count = a.st.folders.items.len + 1;
    var i: usize = 0;
    while (i < names_count) : (i += 1) {
        const sel = if (i == 0) a.folder == null else a.folder == i - 1;
        const full_name = if (i == 0) "All Notes" else a.st.folders.items[i - 1];
        const depth: f32 = if (i == 0) 0 else @floatFromInt(@min(4, std.mem.count(u8, full_name, "/")));
        const indent = depth * a.u(12);
        const name = if (i == 0) full_name else if (std.mem.lastIndexOfScalar(u8, full_name, '/')) |sl| full_name[sl + 1 ..] else full_name;
        const row: Rect = .{ .x = a.u(6), .y = y, .w = sw - a.u(12), .h = rh };
        if (sel) r.rectR(row, th.surface1.alpha(0.85), a.u(6)) else if (a.hover(row)) r.rectR(row, th.surface.alpha(0.8), a.u(6));
        a.icon(if (i == 0) .notes else .folder, row.x + a.u(4) + indent, y + (rh - a.u(18)) / 2, a.u(18), if (sel) th.ink(.accent) else th.dim, false);
        if (a.folder_edit != null and i > 0 and a.folder_edit.?.fi == i - 1) {
            const fe = &a.folder_edit.?.field;
            const box: Rect = .{ .x = row.x + a.u(22) + indent, .y = y + a.u(3), .w = row.w - a.u(28) - indent, .h = rh - a.u(6) };
            r.border(box, th.bg, th.ink(.accent).alpha(0.8), 1.5, a.u(5));
            if (a.folder_edit.?.fresh and fe.text.items.len > 0) r.rect(box.x + a.u(4), box.y + a.u(4), @min(box.w - a.u(8), a.textW(fe.text.items, f_med, sz) + a.u(2)), box.h - a.u(8), th.selection(), a.u(2));
            _ = a.text(fe.text.items, box.x + a.u(5), y + rh / 2 + sz * 0.36, f_med, sz, th.fg, box.w - a.u(10));
            r.rect(box.x + a.u(5) + @min(box.w - a.u(10), a.textW(fe.text.items[0..fe.caret], f_med, sz)), box.y + a.u(4), 1.5, box.h - a.u(8), th.fg, 0);
            y += rh;
            continue;
        }
        _ = a.text(name, row.x + a.u(26) + indent, y + rh / 2 + sz * 0.36, if (sel) f_semi else f_med, sz, th.fg, row.w - a.u(60) - indent);
        var cnt: usize = 0;
        for (a.st.notes.items) |m| {
            if (i == 0 or app.app_notes.inFolder(m.folder, a.st.folders.items[i - 1])) cnt += 1;
        }
        var nb: [16]u8 = undefined;
        const ns = std.fmt.bufPrint(&nb, "{d}", .{cnt}) catch "";
        const nw = a.textW(ns, f_reg, a.u(10.5));
        _ = a.text(ns, row.x + row.w - nw - a.u(8), y + rh / 2 + a.u(10.5) * 0.36, f_reg, a.u(10.5), th.dim, null);
        y += rh;
    }
    // new folder
    {
        const row: Rect = .{ .x = a.u(6), .y = y, .w = sw - a.u(12), .h = rh };
        const hot = a.hover(row);
        a.icon(.plus, row.x + a.u(4), y + (rh - a.u(18)) / 2, a.u(18), if (hot) th.subtext else th.dim, false);
        _ = a.text("New Folder", row.x + a.u(26), y + rh / 2 + sz * 0.36, f_reg, sz, if (hot) th.subtext else th.dim, null);
        y += rh;
    }
    // recently deleted
    {
        const row: Rect = .{ .x = a.u(6), .y = y, .w = sw - a.u(12), .h = rh };
        const hot = a.hover(row);
        a.icon(.trash, row.x + a.u(4), y + (rh - a.u(18)) / 2, a.u(18), if (hot) th.ink(.red) else th.dim, false);
        _ = a.text("Recently Deleted", row.x + a.u(26), y + rh / 2 + sz * 0.36, f_reg, sz, if (hot) th.fg else th.dim, null);
        y += rh;
    }
    // templates
    {
        const row: Rect = .{ .x = a.u(6), .y = y, .w = sw - a.u(12), .h = rh };
        const hot = a.hover(row);
        a.icon(.notes, row.x + a.u(4), y + (rh - a.u(18)) / 2, a.u(18), if (hot) th.ink(.accent) else th.dim, false);
        _ = a.text("Templates", row.x + a.u(26), y + rh / 2 + sz * 0.36, f_reg, sz, if (hot) th.fg else th.dim, null);
        y += rh;
    }
    // attachments
    {
        const row: Rect = .{ .x = a.u(6), .y = y, .w = sw - a.u(12), .h = rh };
        const hot = a.hover(row);
        a.icon(.folder, row.x + a.u(4), y + (rh - a.u(18)) / 2, a.u(18), if (hot) th.ink(.accent) else th.dim, false);
        _ = a.text("Attachments", row.x + a.u(26), y + rh / 2 + sz * 0.36, f_reg, sz, if (hot) th.fg else th.dim, null);
    }

    // the most used tags: click to list their notes
    if (a.tagsShown() > 0) {
        y = a.tagsTop();
        _ = a.text(if (a.show_all_tags) "Tags (all)" else if (a.tag_list.items.len > 6) "Tags (more…)" else "Tags", a.u(16), y + a.u(14), f_semi, a.u(10), th.dim, null);
        y += a.u(22);
        for (a.tag_list.items[0..a.tagsShown()]) |tg| {
            const row: Rect = .{ .x = a.u(6), .y = y, .w = sw - a.u(12), .h = rh };
            const on = std.ascii.eqlIgnoreCase(a.search.text.items, tg.name);
            if (on) r.rectR(row, th.surface1.alpha(0.85), a.u(6)) else if (a.hover(row)) r.rectR(row, th.surface.alpha(0.8), a.u(6));
            _ = a.text(tg.name, row.x + a.u(10), y + rh / 2 + sz * 0.36, f_med, sz, th.ink(.accent), row.w - a.u(50));
            var nb: [16]u8 = undefined;
            const ns = std.fmt.bufPrint(&nb, "{d}", .{tg.count}) catch "";
            const nw = a.textW(ns, f_reg, a.u(10.5));
            _ = a.text(ns, row.x + row.w - nw - a.u(8), y + rh / 2 + a.u(10.5) * 0.36, f_reg, a.u(10.5), th.dim, null);
            y += rh;
        }
    }

    // notes header + compact + sort order
    {
        const nht = a.notesHeaderTop();
        _ = a.text("Notes", a.u(16), nht + a.u(14), f_semi, a.u(10), th.dim, null);
        const sort_lbl = switch (a.st.order) {
            .edited => "Sort: Edited",
            .created => "Sort: Created",
            .title => "Sort: Title",
        };
        const sw_lbl = a.textW(sort_lbl, f_reg, a.u(10));
        const srect: Rect = .{ .x = sw - sw_lbl - a.u(18), .y = nht + a.u(2), .w = sw_lbl + a.u(10), .h = a.u(18) };
        if (a.hover(srect)) r.rectR(srect, th.surface.alpha(0.9), a.u(4));
        _ = a.text(sort_lbl, srect.x + a.u(5), nht + a.u(14), f_reg, a.u(10), if (a.hover(srect)) th.fg else th.dim, null);
        const clbl = if (a.compact_list) "Cards" else "Compact";
        const cw_lbl = a.textW(clbl, f_reg, a.u(10));
        const crect: Rect = .{ .x = srect.x - cw_lbl - a.u(14), .y = nht + a.u(2), .w = cw_lbl + a.u(10), .h = a.u(18) };
        if (a.hover(crect)) r.rectR(crect, th.surface.alpha(0.9), a.u(4));
        _ = a.text(clbl, crect.x + a.u(5), nht + a.u(14), f_reg, a.u(10), if (a.hover(crect)) th.fg else th.dim, null);
    }

    // notes
    const nt = a.notesTop();
    const list_bot = if (a.tabBarRect()) |tbr| tbr.y else a.height;
    r.rect(a.u(14), nt - a.u(5), sw - a.u(28), 1, th.surface.alpha(0.9), 0);
    r.clip(.{ .x = 0, .y = nt, .w = sw, .h = list_bot - nt });
    const nh = a.noteRowH();
    const max_list = @max(0, @as(f32, @floatFromInt(a.visible.items.len)) * nh - (list_bot - nt) + a.u(20));
    a.list_scroll = std.math.clamp(a.list_scroll, 0, max_list);
    y = nt - a.list_scroll;
    for (a.visible.items) |ni| {
        if (y + nh < nt) {
            y += nh;
            continue;
        }
        if (y > a.height) break;
        const m = &a.st.notes.items[ni];
        const sel = a.note == ni;
        const row: Rect = .{ .x = a.u(6), .y = y + 1, .w = sw - a.u(12), .h = nh - 2 };
        if (sel) r.rectR(row, th.surface1.alpha(if (a.search_focus) 0.6 else 0.9), a.u(7)) else if (a.hover(row)) r.rectR(row, th.surface.alpha(0.7), a.u(7));
        const live_title = if (sel) a.d.title() else m.title;
        const t = if (live_title.len == 0) "New Note" else live_title;
        const tsz = a.u(12);
        const pr = a.pinRect(row);
        const show_pin = m.pinned or a.hover(row);
        _ = a.text(t, row.x + a.u(10), y + a.u(19), f_semi, tsz, th.fg, row.w - a.u(20) - (if (show_pin) a.u(22) else 0));
        if (show_pin) {
            const pin_col = if (m.pinned) th.ink(.accent) else if (a.hover(pr)) th.subtext else th.dim.alpha(0.7);
            a.painter.draw(r, .pin, pr.x + a.u(1), pr.y + a.u(1), a.u(16), pin_col, 1.45);
        }
        if (!a.compact_list) {
            var db: [64]u8 = undefined;
            const date = formatDate(&db, m.modified, false);
            const ssz = a.u(10.5);
            const dw = a.text(date, row.x + a.u(10), y + a.u(37), f_med, ssz, th.subtext, null);
            const live_prev = if (sel) a.livePreview() else m.preview;
            const strokes = if (sel) a.d.strokes.items.len else m.strokes;
            const prev = if (live_prev.len > 0) live_prev else if (strokes > 0) "Handwriting" else "No additional text";
            _ = a.text(prev, row.x + a.u(10) + dw + a.u(7), y + a.u(37), f_reg, ssz, th.dim, row.w - dw - a.u(30));
        }
        y += nh;
    }
    r.clip(null);
    if (a.tabBarRect()) |tbr| {
        r.rect(tbr.x, tbr.y, tbr.w, tbr.h, th.mantle, 0);
        r.rect(tbr.x, tbr.y, tbr.w, 1, th.surface1.alpha(0.8), 0);
        const f_tab = a.fonts.fileForWeight(.sans, .medium);
        const sz_t = a.u(10);
        const n_tabs: f32 = @floatFromInt(@max(1, a.tabs.items.len));
        const tw_max = @min(a.u(110), (tbr.w - a.u(8)) / n_tabs);
        const cur_dir = if (a.note) |ci| a.st.notes.items[ci].dir else "";
        for (a.tabs.items, 0..) |tdir, ti| {
            const tr: Rect = .{ .x = tbr.x + a.u(4) + @as(f32, @floatFromInt(ti)) * tw_max, .y = tbr.y + a.u(4), .w = tw_max - a.u(3), .h = tbr.h - a.u(7) };
            const act = std.mem.eql(u8, tdir, cur_dir);
            if (act) r.rectR(tr, th.surface1.alpha(0.95), a.u(4)) else if (a.hover(tr)) r.rectR(tr, th.surface.alpha(0.85), a.u(4));
            const lbl: []const u8 = if (a.noteByDir(tdir)) |ni| (if (a.st.notes.items[ni].title.len > 0) a.st.notes.items[ni].title else "New") else "Note";
            _ = a.text(lbl, tr.x + a.u(5), tr.y + tr.h / 2 + sz_t * 0.36, f_tab, sz_t, if (act) th.fg else th.subtext, @max(a.u(10), tr.w - a.u(18)));
            const xr: Rect = .{ .x = tr.x + tr.w - a.u(14), .y = tr.y + (tr.h - a.u(12)) / 2, .w = a.u(12), .h = a.u(12) };
            if (a.hover(xr)) r.rectR(xr, th.surface2, a.u(3));
            _ = a.text("×", xr.x + a.u(2.5), xr.y + xr.h / 2 + sz_t * 0.36, f_tab, sz_t, if (a.hover(xr)) th.fg else th.dim, null);
        }
    }
}

/// The first non-empty line after the title, for the open note's list entry.
pub fn livePreview(a: *App) []const u8 {
    if (a.d.blocks.items.len < 2) return "";
    for (a.d.blocks.items[1..]) |*b| {
        const t = std.mem.trim(u8, b.text.items, " \t\n");
        if (t.len == 0) continue;
        var n = @min(t.len, 160);
        while (n < t.len and n > 0 and (t[n] & 0xC0) == 0x80) n -= 1;
        // table cells and code lines read as words
        for (t[0..n], 0..) |ch, k| a.live_buf[k] = if (ch == '\n' or ch == '\t') ' ' else ch;
        return a.live_buf[0..n];
    }
    return "";
}
