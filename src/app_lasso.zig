const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const sys = app.sys;
const doc = app.doc;
const ink = app.ink;
const theme = app.theme;
const shapes = app.shapes;
const Rect = app.Rect;
const Tool = app.Tool;
const Mods = app.Mods;
const InkGrid = app.InkGrid;
const Xform = app.Xform;
const init = App.init;
const deinit = App.deinit;
const u = App.u;
const sidebarW = App.sidebarW;
const canvasRect = App.canvasRect;
const headerH = App.headerH;
const pageOrigin = App.pageOrigin;
const htrPath = App.htrPath;
const readInk = App.readInk;
const say = App.say;
const pg = App.pg;
const toPage = App.toPage;
const changed = App.changed;
const text = App.text;
const textW = App.textW;
const hover = App.hover;
const setTool = App.setTool;
const key = App.key;
const blk = App.blk;
const copy = App.copy;
const paste = App.paste;

// ------------------------------------------------------------ lasso

pub fn strokeBox(a: *App, i: usize) Rect {
    const s = &a.d.strokes.items[i];
    const o = a.pg().strokeOrigin(&a.d, s);
    return .{ .x = o[0] + s.bounds.x, .y = o[1] + s.bounds.y, .w = s.bounds.w, .h = s.bounds.h };
}

/// The box around the chosen strokes (page coordinates); drops ids that are gone.
pub fn inkSelBoxPub(a: *App) ?Rect {
    return a.inkSelBox();
}

pub fn inkSelBox(a: *App) ?Rect {
    var x0: f32 = std.math.inf(f32);
    var y0: f32 = std.math.inf(f32);
    var x1: f32 = -std.math.inf(f32);
    var y1: f32 = -std.math.inf(f32);
    var k: usize = 0;
    for (a.ink_sel.items) |id| {
        const i = a.d.strokeIndex(id) orelse continue;
        a.ink_sel.items[k] = id;
        k += 1;
        const b = a.strokeBox(i);
        x0 = @min(x0, b.x);
        y0 = @min(y0, b.y);
        x1 = @max(x1, b.x + b.w);
        y1 = @max(y1, b.y + b.h);
    }
    a.ink_sel.shrinkRetainingCapacity(k);
    if (k == 0) return null;
    const pad = a.u(6);
    return .{ .x = x0 - pad, .y = y0 - pad, .w = x1 - x0 + 2 * pad, .h = y1 - y0 + 2 * pad };
}

pub fn overInkSel(a: *App, x: f32, y: f32) bool {
    if (a.tool != .lasso or a.ink_sel.items.len == 0 or y < a.headerH() or x < a.sidebarW()) return false;
    const b = a.inkSelBox() orelse return false;
    const p = a.toPage(x, y);
    return b.contains(p[0], p[1]);
}

/// The grid of strokes, current with the ink and the text.
pub fn inkGrid(a: *App) *InkGrid {
    if (a.ink_grid == null) a.ink_grid = .{ .arena = .init(a.gpa) };
    const g = &a.ink_grid.?;
    if (g.ink_v == a.d.ink_version and g.v == a.d.version and g.width == a.pg().width) return g;
    g.ink_v = a.d.ink_version;
    g.v = a.d.version;
    g.width = a.pg().width;
    g.cells.clearRetainingCapacity();
    g.big = .empty;
    g.out = .empty;
    _ = g.arena.reset(.retain_capacity);
    const ar = g.arena.allocator();
    // wide enough for the eraser's reach around a marker stroke
    const pad = a.u(8) + 12;
    for (a.d.strokes.items, 0..) |*s, i| {
        if (!a.d.layerEditable(s.layer)) continue;
        const o = a.pg().strokeOrigin(&a.d, s);
        const extra = pad + ink.reach(s.tool, s.width);
        const cx0 = InkGrid.cellOf(o[0] + s.bounds.x - extra);
        const cx1 = InkGrid.cellOf(o[0] + s.bounds.x + s.bounds.w + extra);
        const cy0 = InkGrid.cellOf(o[1] + s.bounds.y - extra);
        const cy1 = InkGrid.cellOf(o[1] + s.bounds.y + s.bounds.h + extra);
        // a giant stroke (a page-long line) goes on the list checked everywhere
        if (@as(i64, cx1 - cx0 + 1) * @as(i64, cy1 - cy0 + 1) > 256) {
            g.big.append(ar, @intCast(i)) catch {};
            continue;
        }
        var cy = cy0;
        while (cy <= cy1) : (cy += 1) {
            var cx = cx0;
            while (cx <= cx1) : (cx += 1) {
                const gop = g.cells.getOrPut(a.gpa, InkGrid.key(cx, cy)) catch continue;
                if (!gop.found_existing) gop.value_ptr.* = .empty;
                gop.value_ptr.append(ar, @intCast(i)) catch {};
            }
        }
    }
    return g;
}

/// The topmost stroke under a page point.
pub fn strokeAtPage(a: *App, px: f32, py: f32) ?usize {
    const rad = a.u(5);
    const near = a.inkGrid().near(px, py);
    var best: ?usize = null;
    var k: usize = near.len;
    while (k > 0) {
        k -= 1;
        const i = near[k];
        const s = &a.d.strokes.items[i];
        const o = a.pg().strokeOrigin(&a.d, s);
        const lx = px - o[0];
        const ly = py - o[1];
        if (lx < s.bounds.x - rad or ly < s.bounds.y - rad or lx > s.bounds.x + s.bounds.w + rad or ly > s.bounds.y + s.bounds.h + rad) continue;
        const reach = ink.reach(s.tool, s.width);
        if (best) |b| if (a.d.strokes.items[b].layer >= s.layer) continue;
        if (ink.hits(s.points, reach, lx, ly, rad)) best = i;
    }
    return best;
}

/// Press with the lasso: grab the chosen ink, grab a stroke, or start a loop.
pub fn knobAt(a: *App, px: f32, py: f32) ?struct { rotate: bool, anchor: [2]f32 } {
    const b = a.inkSelBox() orelse return null;
    const r = a.u(9);
    const rot: [2]f32 = .{ b.x + b.w / 2, b.y - a.u(22) };
    if (@abs(px - rot[0]) < r and @abs(py - rot[1]) < r) return .{ .rotate = true, .anchor = .{ b.x + b.w / 2, b.y + b.h / 2 } };
    const cs = [_][2]f32{ .{ b.x, b.y }, .{ b.x + b.w, b.y }, .{ b.x, b.y + b.h }, .{ b.x + b.w, b.y + b.h } };
    for (cs, 0..) |cp, i| if (@abs(px - cp[0]) < r and @abs(py - cp[1]) < r) return .{ .rotate = false, .anchor = cs[3 - i] };
    return null;
}

pub fn xformPoint(xf: *const Xform, p: [2]f32) [2]f32 {
    const dx = p[0] - xf.anchor[0];
    const dy = p[1] - xf.anchor[1];
    if (!xf.rotate) return .{ xf.anchor[0] + dx * xf.k, xf.anchor[1] + dy * xf.k };
    const cs = @cos(xf.ang);
    const sn = @sin(xf.ang);
    return .{ xf.anchor[0] + dx * cs - dy * sn, xf.anchor[1] + dx * sn + dy * cs };
}

pub fn xformApply(a: *App, into_doc: bool) void {
    const xf = &a.xf.?;
    for (xf.orig.items) |o| {
        const i = a.d.strokeIndex(o.id) orelse continue;
        const s = &a.d.strokes.items[i];
        const org = a.pg().strokeOrigin(&a.d, s);
        for (o.points, 0..) |p, k| {
            const q = xformPoint(xf, .{ org[0] + p.x, org[1] + p.y });
            s.points[k] = .{ .x = q[0] - org[0], .y = q[1] - org[1], .p = p.p, .t = p.t };
        }
        s.width = if (xf.rotate) o.width else std.math.clamp(o.width * xf.k, 0.3, 60);
        s.computeBounds();
        s.mesh_dirty = true;
    }
    a.d.ink_version += 1;
    if (!into_doc) return;
    var moved: std.ArrayList(doc.SavedStroke) = .empty;
    defer {
        for (moved.items) |m| a.gpa.free(m.points);
        moved.deinit(a.gpa);
    }
    for (xf.orig.items) |o| {
        const i = a.d.strokeIndex(o.id) orelse continue;
        var sv = a.d.savedOf(i);
        sv.points = a.gpa.dupe(doc.Point, sv.points) catch continue;
        moved.append(a.gpa, sv) catch a.gpa.free(sv.points);
        const s = &a.d.strokes.items[i];
        @memcpy(s.points, o.points);
        s.width = o.width;
        s.computeBounds();
        s.mesh_dirty = true;
    }
    a.d.begin(a.sel, .other);
    for (moved.items) |m| {
        const i = a.d.strokeIndex(m.id) orelse continue;
        a.d.deleteStroke(i) catch continue;
        a.d.addStroke(m) catch {};
    }
    a.d.commit(a.sel);
    a.changed();
}

pub fn xformEnd(a: *App) void {
    if (a.xf) |*xf| {
        const changed_any = if (xf.rotate) @abs(xf.ang) > 0.001 else @abs(xf.k - 1) > 0.001;
        if (changed_any) a.xformApply(true);
        for (xf.orig.items) |o| a.gpa.free(o.points);
        xf.orig.deinit(a.gpa);
    }
    a.xf = null;
}

pub fn lassoPress(a: *App, px: f32, py: f32) void {
    a.lasso_last = .{ px, py };
    a.ink_move = .{ 0, 0 };
    if (a.knobAt(px, py)) |kn| {
        var xf: Xform = .{ .rotate = kn.rotate, .anchor = kn.anchor, .start = .{ px, py } };
        for (a.ink_sel.items) |id| {
            const i = a.d.strokeIndex(id) orelse continue;
            var sv = a.d.savedOf(i);
            sv.points = a.gpa.dupe(doc.Point, sv.points) catch continue;
            xf.orig.append(a.gpa, sv) catch a.gpa.free(sv.points);
        }
        a.xf = xf;
        a.drag = .xform_ink;
        return;
    }
    if (a.inkSelBox()) |b| if (b.contains(px, py)) {
        a.drag = .move_ink;
        return;
    };
    if (a.strokeAtPage(px, py)) |i| {
        a.ink_sel.clearRetainingCapacity();
        a.ink_sel.append(a.gpa, a.d.strokes.items[i].id) catch return;
        a.drag = .move_ink;
        return;
    }
    a.ink_sel.clearRetainingCapacity();
    a.lasso_pts.clearRetainingCapacity();
    a.lasso_pts.append(a.gpa, .{ px, py }) catch return;
    a.lasso_rect = a.held.shift;
    a.drag = .lasso;
}

pub fn lassoMove(a: *App, px: f32, py: f32) void {
    switch (a.drag) {
        .xform_ink => if (a.xf) |*xf| {
            if (xf.rotate) {
                const a0 = std.math.atan2(xf.start[1] - xf.anchor[1], xf.start[0] - xf.anchor[0]);
                const a1 = std.math.atan2(py - xf.anchor[1], px - xf.anchor[0]);
                var ang = a1 - a0;
                if (a.held.shift) ang = @round(ang / (std.math.pi / 12.0)) * (std.math.pi / 12.0);
                xf.ang = ang;
            } else {
                const d0 = @max(std.math.hypot(xf.start[0] - xf.anchor[0], xf.start[1] - xf.anchor[1]), 1);
                xf.k = std.math.clamp(std.math.hypot(px - xf.anchor[0], py - xf.anchor[1]) / d0, 0.1, 10);
            }
            a.xformApply(false);
        },
        .lasso => {
            if (a.lasso_rect) {
                const s0 = a.lasso_pts.items[0];
                a.lasso_pts.clearRetainingCapacity();
                a.lasso_pts.appendSlice(a.gpa, &.{ s0, .{ px, s0[1] }, .{ px, py }, .{ s0[0], py } }) catch {};
                return;
            }
            const l = a.lasso_pts.items[a.lasso_pts.items.len - 1];
            if (@abs(px - l[0]) + @abs(py - l[1]) >= 2) a.lasso_pts.append(a.gpa, .{ px, py }) catch {};
        },
        .move_ink => {
            // live: the strokes slide in place; finishMoveInk records the move
            const dx = px - a.lasso_last[0];
            const dy = py - a.lasso_last[1];
            a.lasso_last = .{ px, py };
            a.ink_move[0] += dx;
            a.ink_move[1] += dy;
            for (a.ink_sel.items) |id| {
                const i = a.d.strokeIndex(id) orelse continue;
                a.d.strokes.items[i].x += dx;
                a.d.strokes.items[i].y += dy;
            }
            a.d.ink_version += 1;
        },
        else => {},
    }
    a.needs_frame = true;
}

pub fn inside(poly: []const [2]f32, x: f32, y: f32) bool {
    var in = false;
    var j = poly.len - 1;
    for (poly, 0..) |p, i| {
        const q = poly[j];
        if ((p[1] > y) != (q[1] > y) and x < (q[0] - p[0]) * (y - p[1]) / (q[1] - p[1]) + p[0]) in = !in;
        j = i;
    }
    return in;
}

/// Chooses the strokes the loop holds: most of their points inside.
pub fn finishLasso(a: *App) void {
    defer a.lasso_pts.clearRetainingCapacity();
    const poly = a.lasso_pts.items;
    if (poly.len < 3) return;
    for (a.d.strokes.items, 0..) |*s, i| {
        if (!a.d.layerEditable(s.layer)) continue;
        const o = a.pg().strokeOrigin(&a.d, s);
        const step = @max(1, s.points.len / 64);
        var n: usize = 0;
        var in: usize = 0;
        var k: usize = 0;
        while (k < s.points.len) : (k += step) {
            n += 1;
            if (inside(poly, o[0] + s.points[k].x, o[1] + s.points[k].y)) in += 1;
        }
        if (n > 0 and in * 2 > n) a.ink_sel.append(a.gpa, a.d.strokes.items[i].id) catch return;
    }
}

/// Moves the chosen strokes by (dx, dy), each re-pinned to the block under its new top.
pub fn moveInkBy(a: *App, dx: f32, dy: f32) void {
    for (a.ink_sel.items) |id| {
        const i = a.d.strokeIndex(id) orelse continue;
        const s = &a.d.strokes.items[i];
        const o = a.pg().strokeOrigin(&a.d, s);
        const nx = o[0] + dx;
        const ny = o[1] + dy;
        const bi = a.pg().blockAt(@max(0, ny + s.bounds.y));
        a.d.pinStroke(i, a.d.blocks.items[bi].id, nx, ny - a.pg().tops.items[bi]);
    }
}

pub fn finishMoveInk(a: *App) void {
    const m = a.ink_move;
    if (@abs(m[0]) + @abs(m[1]) < 0.5) return;
    // undo the live slide, then record it as one step
    for (a.ink_sel.items) |id| {
        const i = a.d.strokeIndex(id) orelse continue;
        a.d.strokes.items[i].x -= m[0];
        a.d.strokes.items[i].y -= m[1];
    }
    a.d.begin(a.sel, .other);
    a.moveInkBy(m[0], m[1]);
    a.d.commit(a.sel);
    a.ink_move = .{ 0, 0 };
    a.changed();
}

pub fn noteRecentInk(a: *App, id: u64) void {
    const now = sys.nowMs();
    if (now - a.recent_end > 4000) a.recent_ink.clearRetainingCapacity();
    a.recent_ink.append(a.gpa, id) catch {};
    a.recent_end = now;
    a.chip_n = 0;
    a.chip_text.clearRetainingCapacity();
}

pub fn readRecent(a: *App) void {
    a.chip_n = a.recent_ink.items.len;
    a.chip_text.clearRetainingCapacity();
    var k: usize = 0;
    for (a.recent_ink.items) |id| if (a.d.strokeIndex(id) != null) {
        a.recent_ink.items[k] = id;
        k += 1;
    };
    a.recent_ink.shrinkRetainingCapacity(k);
    a.chip_n = k;
    if (k == 0) return;
    var pb: [1024]u8 = undefined;
    if (!sys.exists(htrPath(&pb))) return;
    var texts: std.ArrayList([]u8) = .empty;
    defer {
        for (texts.items) |t| a.gpa.free(t);
        texts.deinit(a.gpa);
    }
    var my: f32 = 0;
    if (!a.readInk(a.recent_ink.items, &texts, &my)) return;
    for (texts.items, 0..) |t, i| {
        if (i > 0) a.chip_text.append(a.gpa, ' ') catch {};
        a.chip_text.appendSlice(a.gpa, t) catch {};
    }
    a.needs_frame = true;
}

pub fn chipRect(a: *App) ?Rect {
    if (a.chip_text.items.len == 0 or a.recent_ink.items.len == 0 or a.chip_n != a.recent_ink.items.len) return null;
    if (a.tool != .pen or a.drag != .none) return null;
    const pv = a.pg();
    var x0: f32 = std.math.inf(f32);
    var y0: f32 = std.math.inf(f32);
    for (a.recent_ink.items) |id| {
        const i = a.d.strokeIndex(id) orelse return null;
        const s = &a.d.strokes.items[i];
        const o = pv.strokeOrigin(&a.d, s);
        x0 = @min(x0, o[0] + s.bounds.x);
        y0 = @min(y0, o[1] + s.bounds.y);
    }
    const po = a.originAt(y0);
    const f = a.fonts.fileForWeight(.sans, .medium);
    const w = @min(a.textW(a.chip_text.items, f, a.u(11.5)), a.u(320)) + a.u(56);
    return .{ .x = po[0] + x0, .y = po[1] + y0 - a.u(34), .w = w, .h = a.u(26) };
}

pub fn drawChip(a: *App) void {
    const rc = a.chipRect() orelse return;
    const th = &a.th;
    const hot = a.hover(rc);
    a.r.shadow(rc, th.crust.alpha(0.35), rc.h / 2, a.u(8));
    a.r.border(rc, if (hot) th.surface1 else th.surface, th.ink(.accent).alpha(0.6), 1, rc.h / 2);
    const f = a.fonts.fileForWeight(.sans, .medium);
    _ = a.text("Aa", rc.x + a.u(10), rc.y + rc.h / 2 + a.u(10.5) * 0.36, a.fonts.fileForWeight(.sans, .semibold), a.u(10.5), th.ink(.accent), null);
    _ = a.text(a.chip_text.items, rc.x + a.u(34), rc.y + rc.h / 2 + a.u(11.5) * 0.36, f, a.u(11.5), th.fg, rc.w - a.u(44));
}

pub fn convertRecent(a: *App) void {
    if (a.chip_text.items.len == 0) return;
    const pv = a.pg();
    var maxy: f32 = 0;
    for (a.recent_ink.items) |id| if (a.d.strokeIndex(id)) |i| {
        const s = &a.d.strokes.items[i];
        const o = pv.strokeOrigin(&a.d, s);
        maxy = @max(maxy, o[1] + s.bounds.y);
    };
    const bi = @min(pv.blockAt(maxy), @as(u32, @intCast(a.d.blocks.items.len - 1)));
    var texts: std.ArrayList([]u8) = .empty;
    defer {
        for (texts.items) |t| a.gpa.free(t);
        texts.deinit(a.gpa);
    }
    var my: f32 = 0;
    if (!a.readInk(a.recent_ink.items, &texts, &my) or texts.items.len == 0) return;
    a.d.begin(a.sel, .other);
    for (a.recent_ink.items) |id| if (a.d.strokeIndex(id)) |i| a.d.deleteStroke(i) catch {};
    const b = a.d.blocks.items[bi];
    var at: u32 = bi;
    for (texts.items, 0..) |txt, ti| {
        if (ti == 0 and b.len() == 0 and bi > 0) {
            a.d.replace(bi, 0, 0, txt, 0) catch {};
        } else {
            at += 1;
            _ = a.d.insertBlock(at, .{}, txt) catch {};
        }
    }
    a.sel = doc.Sel.caret(.{ .block = at, .off = a.blk(at).len() });
    a.d.commit(a.sel);
    a.recent_ink.clearRetainingCapacity();
    a.chip_text.clearRetainingCapacity();
    a.changed();
}

pub fn chipTextPub(a: *App) []const u8 {
    return a.chip_text.items;
}

pub fn diagramFromInk(a: *App) void {
    if (a.ink_sel.items.len == 0) return a.say("Circle the drawing with the lasso first (Alt L)");
    const Node = struct { x0: f32, y0: f32, x1: f32, y1: f32, kind: shapes.Kind, words: std.ArrayList(u64) = .empty, label: []u8 = &.{} };
    const Edge = struct { a: [2]f32, b: [2]f32, arrow: bool };
    var nodes: std.ArrayList(Node) = .empty;
    var edges: std.ArrayList(Edge) = .empty;
    var loose: std.ArrayList(u64) = .empty;
    defer {
        for (nodes.items) |*n| {
            n.words.deinit(a.gpa);
            a.gpa.free(n.label);
        }
        nodes.deinit(a.gpa);
        edges.deinit(a.gpa);
        loose.deinit(a.gpa);
    }
    const pv = a.pg();
    for (a.ink_sel.items) |id| {
        const i = a.d.strokeIndex(id) orelse continue;
        const s = &a.d.strokes.items[i];
        const o = pv.strokeOrigin(&a.d, s);
        const sh = shapes.recognize(a.gpa, s.points) orelse {
            loose.append(a.gpa, id) catch {};
            continue;
        };
        switch (sh.kind) {
            .line, .arrow => edges.append(a.gpa, .{ .a = .{ o[0] + sh.pts[0][0], o[1] + sh.pts[0][1] }, .b = .{ o[0] + sh.pts[1][0], o[1] + sh.pts[1][1] }, .arrow = sh.kind == .arrow }) catch {},
            else => {
                var x0: f32 = std.math.inf(f32);
                var y0: f32 = std.math.inf(f32);
                var x1: f32 = -std.math.inf(f32);
                var y1: f32 = -std.math.inf(f32);
                for (s.points) |p| {
                    x0 = @min(x0, o[0] + p.x);
                    y0 = @min(y0, o[1] + p.y);
                    x1 = @max(x1, o[0] + p.x);
                    y1 = @max(y1, o[1] + p.y);
                }
                if (x1 - x0 < a.u(14) or y1 - y0 < a.u(10)) {
                    loose.append(a.gpa, id) catch {};
                    continue;
                }
                nodes.append(a.gpa, .{ .x0 = x0, .y0 = y0, .x1 = x1, .y1 = y1, .kind = sh.kind }) catch {};
            },
        }
    }
    if (nodes.items.len == 0) return a.say("No boxes or circles found in the drawing");
    for (loose.items) |id| {
        const i = a.d.strokeIndex(id) orelse continue;
        const s = &a.d.strokes.items[i];
        const b = s.bounds;
        const o = pv.strokeOrigin(&a.d, s);
        const cx = o[0] + b.x + b.w / 2;
        const cy = o[1] + b.y + b.h / 2;
        var best: ?usize = null;
        var area: f32 = std.math.inf(f32);
        for (nodes.items, 0..) |n, k| if (cx > n.x0 and cx < n.x1 and cy > n.y0 and cy < n.y1) {
            const ar = (n.x1 - n.x0) * (n.y1 - n.y0);
            if (ar < area) {
                area = ar;
                best = k;
            }
        };
        if (best) |k| nodes.items[k].words.append(a.gpa, id) catch {};
    }
    std.mem.sort(Node, nodes.items, {}, struct {
        fn lt(_: void, x: Node, y: Node) bool {
            if (@abs(x.y0 - y.y0) > 20) return x.y0 < y.y0;
            return x.x0 < y.x0;
        }
    }.lt);
    for (nodes.items, 0..) |*n, k| {
        var texts: std.ArrayList([]u8) = .empty;
        defer {
            for (texts.items) |t| a.gpa.free(t);
            texts.deinit(a.gpa);
        }
        var my: f32 = 0;
        if (n.words.items.len > 0) _ = a.readInk(n.words.items, &texts, &my);
        var lb: std.ArrayList(u8) = .empty;
        for (texts.items, 0..) |t, ti| {
            if (ti > 0) lb.append(a.gpa, ' ') catch {};
            for (t) |ch| lb.append(a.gpa, if (ch == '[' or ch == ']' or ch == '(' or ch == ')' or ch == '{' or ch == '}' or ch == '"') ' ' else ch) catch {};
        }
        if (lb.items.len == 0) lb.print(a.gpa, "Box {d}", .{k + 1}) catch {};
        n.label = lb.toOwnedSlice(a.gpa) catch &.{};
    }
    const Near = struct {
        fn of(ns: []const Node, p: [2]f32, reach: f32) ?usize {
            var best: ?usize = null;
            var bd: f32 = reach;
            for (ns, 0..) |n, k| {
                const dx = @max(n.x0 - p[0], 0, p[0] - n.x1);
                const dy = @max(n.y0 - p[1], 0, p[1] - n.y1);
                const d = @sqrt(dx * dx + dy * dy);
                if (d < bd) {
                    bd = d;
                    best = k;
                }
            }
            return best;
        }
    };
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a.gpa);
    out.appendSlice(a.gpa, "flow") catch return;
    const reach = a.u(48);
    var linked = a.gpa.alloc(bool, nodes.items.len) catch return;
    defer a.gpa.free(linked);
    @memset(linked, false);
    const Fmt = struct {
        fn node(o: *std.ArrayList(u8), g: std.mem.Allocator, k: usize, n: Node) void {
            const shape: [2][]const u8 = switch (n.kind) {
                .ellipse => .{ "((", "))" },
                .diamond => .{ "{", "}" },
                else => .{ "[", "]" },
            };
            o.print(g, "n{d}{s}{s}{s}", .{ k + 1, shape[0], n.label, shape[1] }) catch {};
        }
    };
    var ne: usize = 0;
    for (edges.items) |e| {
        const ka = Near.of(nodes.items, e.a, reach) orelse continue;
        const kb = Near.of(nodes.items, e.b, reach) orelse continue;
        if (ka == kb) continue;
        out.append(a.gpa, '\n') catch return;
        Fmt.node(&out, a.gpa, ka, nodes.items[ka]);
        out.appendSlice(a.gpa, if (e.arrow) " -> " else " --- ") catch return;
        Fmt.node(&out, a.gpa, kb, nodes.items[kb]);
        linked[ka] = true;
        linked[kb] = true;
        ne += 1;
    }
    for (nodes.items, 0..) |n, k| if (!linked[k]) {
        out.append(a.gpa, '\n') catch return;
        Fmt.node(&out, a.gpa, k, n);
    };
    var top: f32 = std.math.inf(f32);
    for (nodes.items) |n| top = @min(top, n.y0);
    const bi = pv.blockAt(top);
    a.d.begin(a.sel, .other);
    for (a.ink_sel.items) |id| if (a.d.strokeIndex(id)) |i| a.d.deleteStroke(i) catch {};
    const reuse = bi > 0 and a.d.blocks.items[bi].len() == 0 and a.d.blocks.items[bi].attrs.kind == .p;
    const at_b: u32 = @intCast(if (reuse) bi else bi + 1);
    if (reuse) {
        a.d.replace(at_b, 0, 0, out.items, 0) catch {};
        a.d.setAttrs(at_b, .{ .kind = .chart });
    } else _ = a.d.insertBlock(at_b, .{ .kind = .chart }, out.items) catch {};
    a.sel = doc.Sel.caret(.{ .block = at_b, .off = 0 });
    a.d.commit(a.sel);
    a.ink_sel.clearRetainingCapacity();
    a.setTool(.text);
    a.changed();
    var mb: [96]u8 = undefined;
    a.say(std.fmt.bufPrint(&mb, "Diagram with {d} boxes and {d} links. Ctrl Z brings the ink back", .{ nodes.items.len, ne }) catch "Diagram made");
}

pub fn setDash(a: *App, d: u8) void {
    if (a.tool == .lasso and a.ink_sel.items.len > 0) {
        a.d.begin(a.sel, .other);
        for (a.ink_sel.items) |id| {
            const i = a.d.strokeIndex(id) orelse continue;
            var sv = a.d.savedOf(i);
            sv.points = a.gpa.dupe(doc.Point, sv.points) catch continue;
            defer a.gpa.free(sv.points);
            sv.dash = d;
            a.d.deleteStroke(i) catch continue;
            a.d.addStroke(sv) catch {};
        }
        a.d.commit(a.sel);
        a.changed();
    } else {
        a.dash = d;
        if (a.tool == .text or a.tool == .marker) a.setTool(.pen);
    }
    a.say(switch (d) {
        0 => "Solid lines",
        1 => "Dashed lines",
        else => "Dotted lines",
    });
}

pub fn restackInk(a: *App, front: bool) void {
    if (a.ink_sel.items.len == 0) return;
    var moving: std.ArrayList(doc.SavedStroke) = .empty;
    defer {
        for (moving.items) |m| a.gpa.free(m.points);
        moving.deinit(a.gpa);
    }
    for (a.d.strokes.items) |s| {
        const chosen = std.mem.indexOfScalar(u64, a.ink_sel.items, s.id) != null;
        if (chosen != front) continue;
        var sv = a.d.savedOf(a.d.strokeIndex(s.id).?);
        sv.points = a.gpa.dupe(doc.Point, sv.points) catch return;
        moving.append(a.gpa, sv) catch {
            a.gpa.free(sv.points);
            return;
        };
    }
    a.d.begin(a.sel, .other);
    for (moving.items) |m| if (a.d.strokeIndex(m.id)) |i| a.d.deleteStroke(i) catch {};
    for (moving.items) |m| a.d.addStroke(m) catch {};
    a.d.commit(a.sel);
    a.changed();
    a.say(if (front) "Brought to the front" else "Sent to the back");
}

pub fn deleteInkSel(a: *App) void {
    a.d.begin(a.sel, .other);
    for (a.ink_sel.items) |id| if (a.d.strokeIndex(id)) |i| a.d.deleteStroke(i) catch {};
    a.d.commit(a.sel);
    a.ink_sel.clearRetainingCapacity();
    a.changed();
}

/// The lasso's strokes drawn again with another brush and/or a width factor; one undo step.
pub fn restyleInk(a: *App, tool: ?doc.Tool, width_k: f32) void {
    if (a.ink_sel.items.len == 0) return;
    a.d.begin(a.sel, .other);
    for (a.ink_sel.items) |id| {
        const i = a.d.strokeIndex(id) orelse continue;
        var sv = a.d.savedOf(i);
        if (tool) |t| {
            // the highlighter stays a highlighter: it sits under the text
            if (sv.tool.under() != t.under()) continue;
            sv.tool = t;
        }
        sv.width = std.math.clamp(sv.width * width_k, 0.6, 16);
        sv.points = a.gpa.dupe(doc.Point, sv.points) catch continue;
        defer a.gpa.free(sv.points);
        a.d.deleteStroke(i) catch continue;
        a.d.addStroke(sv) catch {};
    }
    a.d.commit(a.sel);
    a.changed();
}

pub fn recolorInk(a: *App, ic: theme.Ink) void {
    a.d.begin(a.sel, .other);
    for (a.ink_sel.items) |id| {
        const i = a.d.strokeIndex(id) orelse continue;
        if (a.d.strokes.items[i].color == ic) continue;
        var sv = a.d.savedOf(i);
        sv.color = ic;
        sv.points = a.gpa.dupe(doc.Point, sv.points) catch continue;
        defer a.gpa.free(sv.points);
        a.d.deleteStroke(i) catch continue;
        a.d.addStroke(sv) catch {};
    }
    a.d.commit(a.sel);
    if (a.ink_sel.items.len > 0) a.color = ic;
    a.changed();
}

pub fn clearInkClip(a: *App) void {
    for (a.ink_clip.items) |s| a.gpa.free(s.points);
    a.ink_clip.clearRetainingCapacity();
}

/// Copies the chosen strokes, kept as page offsets from the selection's corner.
pub fn copyInk(a: *App) void {
    const b = a.inkSelBox() orelse return;
    a.clearInkClip();
    a.ink_pastes = 0;
    for (a.ink_sel.items) |id| {
        const i = a.d.strokeIndex(id) orelse continue;
        var sv = a.d.savedOf(i);
        const o = a.pg().strokeOrigin(&a.d, &a.d.strokes.items[i]);
        sv.x = o[0] - b.x;
        sv.y = o[1] - b.y;
        sv.points = a.gpa.dupe(doc.Point, sv.points) catch continue;
        a.ink_clip.append(a.gpa, sv) catch a.gpa.free(sv.points);
    }
}

/// Pastes copied ink (each paste a little further down and right); the copy becomes the
/// chosen ink. False when there is no ink to paste or the lasso is not out.
pub fn pasteInk(a: *App) bool {
    if (a.rewind != null) return true;
    if (a.tool != .lasso or a.ink_clip.items.len == 0 or a.graph_on) return false;
    a.ink_pastes += 1;
    const off = a.u(18) * @as(f32, @floatFromInt(a.ink_pastes));
    var base: [2]f32 = .{ off, off };
    if (a.ink_clip_box) |b| base = .{ b[0] + off, b[1] + off };
    a.d.begin(a.sel, .other);
    a.ink_sel.clearRetainingCapacity();
    for (a.ink_clip.items) |sv| {
        const ox = base[0] + sv.x;
        const oy = base[1] + sv.y;
        var miny: f32 = std.math.inf(f32);
        for (sv.points) |p| miny = @min(miny, p.y);
        const bi = a.pg().blockAt(@max(0, oy + miny));
        var n = sv;
        n.id = sys.newId();
        n.block = a.d.blocks.items[bi].id;
        n.x = ox;
        n.y = oy - a.pg().tops.items[bi];
        a.d.addStroke(n) catch continue;
        a.ink_sel.append(a.gpa, n.id) catch {};
    }
    a.d.commit(a.sel);
    a.changed();
    return true;
}

/// Keys while the lasso is out. True when the key was taken.
pub fn lassoKey(a: *App, sym: u32, m: Mods) bool {
    if (m.ctrl and !m.shift and (sym == c.XKB_KEY_a or sym == c.XKB_KEY_A)) {
        a.ink_sel.clearRetainingCapacity();
        for (a.d.strokes.items) |s| if (a.d.layerEditable(s.layer)) a.ink_sel.append(a.gpa, s.id) catch {};
        return true;
    }
    if (m.ctrl and (sym == c.XKB_KEY_v or sym == c.XKB_KEY_V)) return a.pasteInk();
    if (a.inkSelBox() == null) return false;
    const big: f32 = if (m.shift) 10 else 1;
    switch (sym) {
        c.XKB_KEY_Escape => a.ink_sel.clearRetainingCapacity(),
        // thinner, thicker: the chosen strokes
        c.XKB_KEY_bracketleft => if (m.ctrl) a.restackInk(false) else a.restyleInk(null, 0.8),
        c.XKB_KEY_bracketright => if (m.ctrl) a.restackInk(true) else a.restyleInk(null, 1.25),
        c.XKB_KEY_BackSpace, c.XKB_KEY_Delete => a.deleteInkSel(),
        c.XKB_KEY_Left, c.XKB_KEY_Right, c.XKB_KEY_Up, c.XKB_KEY_Down => {
            if (m.ctrl or m.alt) return false;
            const st = a.u(big);
            const d: [2]f32 = switch (sym) {
                c.XKB_KEY_Left => .{ -st, 0 },
                c.XKB_KEY_Right => .{ st, 0 },
                c.XKB_KEY_Up => .{ 0, -st },
                else => .{ 0, st },
            };
            a.d.begin(a.sel, .other);
            a.moveInkBy(d[0], d[1]);
            a.d.commit(a.sel);
            a.changed();
        },
        else => {
            if (!m.ctrl or m.alt) return false;
            switch (sym) {
                c.XKB_KEY_c, c.XKB_KEY_C => {
                    a.copyInk();
                    a.ink_clip_box = if (a.inkSelBox()) |b| .{ b.x, b.y } else null;
                },
                c.XKB_KEY_x, c.XKB_KEY_X => {
                    a.copyInk();
                    a.ink_clip_box = if (a.inkSelBox()) |b| .{ b.x, b.y } else null;
                    // the first paste puts it back where it was
                    a.ink_pastes = -1;
                    a.deleteInkSel();
                },
                c.XKB_KEY_bracketright => a.restackInk(true),
                c.XKB_KEY_bracketleft => a.restackInk(false),
                c.XKB_KEY_d, c.XKB_KEY_D => {
                    // duplicate: copy and paste in one go
                    a.copyInk();
                    a.ink_clip_box = if (a.inkSelBox()) |b| .{ b.x, b.y } else null;
                    _ = a.pasteInk();
                },
                else => return false,
            }
        },
    }
    a.needs_frame = true;
    return true;
}

const lasso_btns = [_][]const u8{ "Duplicate", "Line up…", "Front", "Back", "Text", "Diagram", "Delete" };

pub fn lassoBarRect(a: *App) ?Rect {
    if (a.tool != .lasso or a.ink_sel.items.len == 0 or a.drag != .none) return null;
    const b = a.inkSelBox() orelse return null;
    const o = a.originAt(b.y);
    const cv = a.canvasRect();
    const bw = a.u(400);
    const bh = a.u(24);
    const bx = std.math.clamp(o[0] + b.x + (b.w - bw) / 2, cv.x + a.u(8), cv.x + cv.w - bw - a.u(8));
    const by = @max(cv.y + a.headerH() + a.u(4), o[1] + b.y - a.u(56));
    return .{ .x = bx, .y = by, .w = bw, .h = bh };
}

pub fn lassoBarClick(a: *App, x: f32) void {
    const bar = a.lassoBarRect() orelse return;
    const cw = bar.w / @as(f32, @floatFromInt(lasso_btns.len));
    const idx: usize = @intFromFloat(std.math.clamp((x - bar.x) / cw, 0, @as(f32, @floatFromInt(lasso_btns.len - 1))));
    switch (idx) {
        0 => a.duplicateInk(),
        1 => a.openAlignMenu(bar.x + cw, bar.y + bar.h + a.u(4)),
        2 => a.restackInk(true),
        3 => a.restackInk(false),
        4 => a.run(.ink_to_text),
        5 => a.diagramFromInk(),
        6 => a.deleteInkSel(),
        else => {},
    }
    a.needs_frame = true;
}

pub fn drawLasso(a: *App, o: [2]f32) void {
    if (a.tool != .lasso) return;
    const r = a.r;
    const th = &a.th;
    const acc = th.ink(.accent);
    const cv = a.canvasRect();
    r.clip(.{ .x = cv.x, .y = cv.y + a.headerH(), .w = cv.w, .h = cv.h - a.headerH() });
    defer r.clip(null);
    const dot = a.u(1.6);
    if (a.drag == .lasso and a.lasso_pts.items.len > 1) {
        // a dotted loop, closing back to its start
        const pts = a.lasso_pts.items;
        const gap = a.u(5);
        var carry: f32 = 0;
        var i: usize = 0;
        while (i < pts.len) : (i += 1) {
            const p = pts[i];
            const q = if (i + 1 < pts.len) pts[i + 1] else pts[0];
            const len = @sqrt((q[0] - p[0]) * (q[0] - p[0]) + (q[1] - p[1]) * (q[1] - p[1]));
            var t = carry;
            while (t < len) : (t += gap) {
                const f = t / len;
                r.rect(o[0] + p[0] + (q[0] - p[0]) * f - dot / 2, o[1] + p[1] + (q[1] - p[1]) * f - dot / 2, dot, dot, if (i + 1 < pts.len) acc else acc.alpha(0.4), dot / 2);
            }
            carry = t - len;
        }
    }
    if (a.inkSelBox()) |b| {
        const sb: Rect = .{ .x = o[0] + b.x, .y = o[1] + b.y, .w = b.w, .h = b.h };
        r.border(sb, acc.alpha(0.06), acc.alpha(0.75), 1.2, a.u(6));
        // corner knobs
        const k = a.u(6);
        for ([_][2]f32{ .{ sb.x, sb.y }, .{ sb.x + sb.w, sb.y }, .{ sb.x, sb.y + sb.h }, .{ sb.x + sb.w, sb.y + sb.h } }) |cp| {
            r.border(.{ .x = cp[0] - k / 2, .y = cp[1] - k / 2, .w = k, .h = k }, th.bg, acc, 1.2, k / 2);
        }
        const rx = sb.x + sb.w / 2;
        const ry = sb.y - a.u(22);
        r.rect(rx - 0.6, ry + k / 2, 1.2, sb.y - ry - k / 2, acc.alpha(0.6), 0);
        r.border(.{ .x = rx - k / 2, .y = ry - k / 2, .w = k, .h = k }, th.bg, acc, 1.2, k / 2);
    }
    if (a.lassoBarRect()) |bar| {
        r.border(bar, th.surface.alpha(0.95), th.surface1, 1.0, a.u(6));
        const cw = bar.w / @as(f32, @floatFromInt(lasso_btns.len));
        const f_reg = a.fonts.fileForWeight(.sans, .regular);
        const sz = a.u(10);
        for (lasso_btns, 0..) |lbl, bi| {
            const cell: Rect = .{ .x = bar.x + @as(f32, @floatFromInt(bi)) * cw, .y = bar.y, .w = cw, .h = bar.h };
            if (a.hover(cell)) r.rectR(cell, th.surface1.alpha(0.9), a.u(5));
            const tw = a.textW(lbl, f_reg, sz);
            _ = a.text(lbl, cell.x + (cell.w - tw) / 2, cell.y + cell.h / 2 + sz * 0.36, f_reg, sz, if (bi + 1 == lasso_btns.len) th.ink(.red) else th.fg, null);
        }
    }
}
