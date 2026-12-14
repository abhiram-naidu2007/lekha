//! Work on chosen ink (duplicating, lining drawings up) and on layers
//! (opacity, lock, order).
const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const doc = app.doc;
const Rect = app.Rect;

/// The ways to line up chosen ink, as a menu.
pub fn openAlignMenu(a: *App, x: f32, y: f32) void {
    var m: App.Ctx = .{ .x = x, .y = y };
    App.ctxAdd(&m, .{ .label = "Left edges", .act = .{ .cmd = .ink_align_left } });
    App.ctxAdd(&m, .{ .label = "Centres", .act = .{ .cmd = .ink_align_center } });
    App.ctxAdd(&m, .{ .label = "Right edges", .act = .{ .cmd = .ink_align_right } });
    App.ctxAdd(&m, .{ .label = "Tops", .act = .{ .cmd = .ink_align_top }, .gap = true });
    App.ctxAdd(&m, .{ .label = "Middles", .act = .{ .cmd = .ink_align_middle } });
    App.ctxAdd(&m, .{ .label = "Bottoms", .act = .{ .cmd = .ink_align_bottom } });
    App.ctxAdd(&m, .{ .label = "Space out across", .act = .{ .cmd = .ink_spread_h }, .gap = true });
    App.ctxAdd(&m, .{ .label = "Space out down", .act = .{ .cmd = .ink_spread_v } });
    a.ctx = m;
}

pub fn duplicateInk(a: *App) void {
    if (a.ink_sel.items.len == 0) return a.say("Circle some ink with the lasso first (Alt L)");
    a.copyInk();
    a.ink_clip_box = if (a.inkSelBox()) |b| .{ b.x, b.y } else null;
    _ = a.pasteInk();
}

// ------------------------------------------------------------ lining drawings up

pub const Align = enum { left, center, right, top, middle, bottom, spread_h, spread_v };

const Group = struct { x0: f32, y0: f32, x1: f32, y1: f32, dx: f32 = 0, dy: f32 = 0 };

/// Lines up the chosen drawings. Strokes that touch count as one drawing, so a word or a
/// box with its label keeps its shape. One undo step.
pub fn alignInk(a: *App, how: Align) void {
    if (a.ink_sel.items.len == 0) return a.say("Circle some ink with the lasso first (Alt L)");
    var arena: std.heap.ArenaAllocator = .init(a.gpa);
    defer arena.deinit();
    const al = arena.allocator();
    var ids: std.ArrayList(u64) = .empty;
    var boxes: std.ArrayList(Rect) = .empty;
    for (a.ink_sel.items) |id| {
        const i = a.d.strokeIndex(id) orelse continue;
        ids.append(al, id) catch return;
        boxes.append(al, a.strokeBox(i)) catch return;
    }
    const n = ids.items.len;
    const root = al.alloc(usize, n) catch return;
    for (root, 0..) |*r, i| r.* = i;
    for (0..n) |i| for (0..i) |j| {
        const p = boxes.items[i];
        const q = boxes.items[j];
        if (p.x > q.x + q.w or q.x > p.x + p.w or p.y > q.y + q.h or q.y > p.y + p.h) continue;
        const ri = find(root, i);
        const rj = find(root, j);
        root[ri] = rj;
    };
    var groups: std.ArrayList(Group) = .empty;
    const group_of = al.alloc(usize, n) catch return;
    const slot = al.alloc(?usize, n) catch return;
    @memset(slot, null);
    for (0..n) |i| {
        const b = boxes.items[i];
        const rt = find(root, i);
        if (slot[rt]) |g| {
            const gr = &groups.items[g];
            gr.x0 = @min(gr.x0, b.x);
            gr.y0 = @min(gr.y0, b.y);
            gr.x1 = @max(gr.x1, b.x + b.w);
            gr.y1 = @max(gr.y1, b.y + b.h);
        } else {
            slot[rt] = groups.items.len;
            groups.append(al, .{ .x0 = b.x, .y0 = b.y, .x1 = b.x + b.w, .y1 = b.y + b.h }) catch return;
        }
        group_of[i] = slot[rt].?;
    }
    const need: usize = if (how == .spread_h or how == .spread_v) 3 else 2;
    if (groups.items.len < need) return a.say(if (need == 3) "Choose three or more separate drawings to space out" else "Choose two or more separate drawings to line up");
    place(al, groups.items, how) catch return;

    a.d.begin(a.sel, .other);
    for (ids.items, group_of) |id, g| {
        const gr = groups.items[g];
        if (@abs(gr.dx) + @abs(gr.dy) < 0.01) continue;
        const i = a.d.strokeIndex(id) orelse continue;
        const s = &a.d.strokes.items[i];
        const o = a.pg().strokeOrigin(&a.d, s);
        const ny = o[1] + gr.dy;
        const bi = a.pg().blockAt(@max(0, ny + s.bounds.y));
        a.d.pinStroke(i, a.d.blocks.items[bi].id, o[0] + gr.dx, ny - a.pg().tops.items[bi]);
    }
    a.d.commit(a.sel);
    a.changed();
}

fn find(root: []usize, i: usize) usize {
    var k = i;
    while (root[k] != k) {
        root[k] = root[root[k]];
        k = root[k];
    }
    return k;
}

/// Fills in how far each group moves.
fn place(al: std.mem.Allocator, gs: []Group, how: Align) !void {
    var all = gs[0];
    for (gs) |g| {
        all.x0 = @min(all.x0, g.x0);
        all.y0 = @min(all.y0, g.y0);
        all.x1 = @max(all.x1, g.x1);
        all.y1 = @max(all.y1, g.y1);
    }
    for (gs) |*g| switch (how) {
        .left => g.dx = all.x0 - g.x0,
        .right => g.dx = all.x1 - g.x1,
        .center => g.dx = (all.x0 + all.x1 - g.x0 - g.x1) / 2,
        .top => g.dy = all.y0 - g.y0,
        .bottom => g.dy = all.y1 - g.y1,
        .middle => g.dy = (all.y0 + all.y1 - g.y0 - g.y1) / 2,
        .spread_h, .spread_v => {},
    };
    if (how != .spread_h and how != .spread_v) return;
    const across = how == .spread_h;
    const order = try al.alloc(usize, gs.len);
    for (order, 0..) |*o, i| o.* = i;
    const Ctx = struct { gs: []Group, across: bool };
    std.mem.sort(usize, order, Ctx{ .gs = gs, .across = across }, struct {
        fn lt(cx: Ctx, p: usize, q: usize) bool {
            const g = cx.gs[p];
            const h = cx.gs[q];
            return if (cx.across) g.x0 + g.x1 < h.x0 + h.x1 else g.y0 + g.y1 < h.y0 + h.y1;
        }
    }.lt);
    var used: f32 = 0;
    for (gs) |g| used += if (across) g.x1 - g.x0 else g.y1 - g.y0;
    const span = if (across) all.x1 - all.x0 else all.y1 - all.y0;
    const gap = (span - used) / @as(f32, @floatFromInt(gs.len - 1));
    var at = if (across) all.x0 else all.y0;
    for (order) |i| {
        const g = &gs[i];
        if (across) {
            g.dx = at - g.x0;
            at += g.x1 - g.x0 + gap;
        } else {
            g.dy = at - g.y0;
            at += g.y1 - g.y0 + gap;
        }
    }
}

test "groups line up and space out evenly" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const al = arena.allocator();
    var gs = [_]Group{ .{ .x0 = 0, .y0 = 5, .x1 = 10, .y1 = 15 }, .{ .x0 = 12, .y0 = 0, .x1 = 22, .y1 = 10 }, .{ .x0 = 90, .y0 = 40, .x1 = 100, .y1 = 60 } };
    try place(al, &gs, .left);
    try std.testing.expectEqual(@as(f32, -90), gs[2].dx);
    for (&gs) |*g| g.dx = 0;
    try place(al, &gs, .spread_h);
    try std.testing.expectEqual(@as(f32, 0), gs[0].dx);
    try std.testing.expectEqual(@as(f32, 33), gs[1].dx);
    try std.testing.expectEqual(@as(f32, 0), gs[2].dx);
}

// ------------------------------------------------------------ layers

pub fn layerToggleLock(a: *App, idx: u8) void {
    if (a.isLocked()) return;
    a.d.ensureLayers() catch return;
    if (idx >= a.d.layers.items.len) return;
    const ly = &a.d.layers.items[idx];
    ly.locked = !ly.locked;
    a.ink_sel.clearRetainingCapacity();
    a.d.ink_version += 1;
    a.d.version += 1;
    a.changed();
    a.say(if (ly.locked) "Layer locked: nothing draws on it or moves it" else "Layer unlocked");
}

/// Opacity from a press or drag at `x` on the slider `rc`.
pub fn layerSlide(a: *App, idx: u8, rc: Rect, x: f32) void {
    if (a.isLocked()) return;
    a.d.ensureLayers() catch return;
    if (idx >= a.d.layers.items.len) return;
    const f = std.math.clamp((x - rc.x) / @max(rc.w, 1), 0.05, 1);
    const v: u8 = @intFromFloat(@round(f * 20) * 5);
    a.needs_frame = true;
    if (a.d.layers.items[idx].opacity == v) return;
    a.d.layers.items[idx].opacity = v;
    a.d.ink_version += 1;
    a.d.version += 1;
    a.changed();
}

/// The next way to mix this layer with what is below it.
pub fn layerNextBlend(a: *App, idx: u8) void {
    if (a.isLocked()) return;
    a.d.ensureLayers() catch return;
    if (idx >= a.d.layers.items.len) return;
    const ly = &a.d.layers.items[idx];
    const n = @typeInfo(doc.Blend).@"enum".field_names.len;
    ly.blend = @fromBackingInt(@intCast((@as(usize, @backingInt(ly.blend)) + 1) % n));
    a.d.ink_version += 1;
    a.d.version += 1;
    a.changed();
}

/// A layer's ink, small, in `rc`.
pub fn drawLayerThumb(a: *App, idx: u8, rc: Rect) void {
    const r = a.r;
    const th = &a.th;
    r.border(rc, th.bg, th.surface2, 1, a.u(4));
    const lc = a.d.layerCount();
    const mine = struct {
        fn f(s: *const doc.Stroke, i: u8, n: usize) bool {
            return s.layer == i or (i == 0 and s.layer >= n);
        }
    }.f;
    var x0: f32 = std.math.inf(f32);
    var y0: f32 = std.math.inf(f32);
    var x1: f32 = -std.math.inf(f32);
    var y1: f32 = -std.math.inf(f32);
    for (a.d.strokes.items) |*s| if (mine(s, idx, lc)) {
        const o = a.page.strokeOrigin(&a.d, s);
        x0 = @min(x0, o[0] + s.bounds.x);
        y0 = @min(y0, o[1] + s.bounds.y);
        x1 = @max(x1, o[0] + s.bounds.x + s.bounds.w);
        y1 = @max(y1, o[1] + s.bounds.y + s.bounds.h);
    };
    if (x1 <= x0 or y1 <= y0) return;
    const pad = a.u(4);
    const k = @min((rc.w - 2 * pad) / (x1 - x0), (rc.h - 2 * pad) / (y1 - y0), 1);
    const ox = rc.x + (rc.w - (x1 - x0) * k) / 2 - x0 * k;
    const oy = rc.y + (rc.h - (y1 - y0) * k) / 2 - y0 * k;
    // meshes of strokes that were never on screen are made when the page shows them
    for (a.d.strokes.items) |*s| if (mine(s, idx, lc)) {
        const o = a.page.strokeOrigin(&a.d, s);
        if (s.mesh_dirty) {
            app.ink.meshStyled(a.gpa, s.points, s.width, s.tool, s.dash, &a.page.verts) catch continue;
            s.mesh.upload(a.page.verts.items);
            s.mesh_dirty = false;
        }
        r.mesh(&s.mesh, ox + o[0] * k, oy + o[1] * k, k, app.page_mod.inkColor(th, s.color, s.tool), app.page_mod.inkFill(s.tool));
    };
}

/// Swaps a layer with the one above (up) or below it.
pub fn layerMove(a: *App, idx: u8, up: bool) void {
    if (a.isLocked()) return;
    const n = a.d.layers.items.len;
    if (idx >= n or (up and idx + 1 >= n) or (!up and idx == 0)) return a.say(if (up) "Already the top layer" else "Already the bottom layer");
    a.d.swapLayers(if (up) idx else idx - 1);
    a.changed();
}
