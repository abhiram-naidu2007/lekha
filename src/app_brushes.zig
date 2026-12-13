const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const sys = app.sys;
const doc = app.doc;
const ink = app.ink;
const page_mod = app.page_mod;
const shapes = app.shapes;
const Rect = app.Rect;
const Tool = app.Tool;
const default_widths = app.default_widths;
const u = App.u;
const say = App.say;
const pg = App.pg;
const changed = App.changed;
const text = App.text;
const textW = App.textW;
const hover = App.hover;
const paletteRect = App.paletteRect;
const setTool = App.setTool;
const restyleInk = App.restyleInk;

// ------------------------------------------------------------ brushes

pub const card_brushes = [_]struct { tool: doc.Tool, name: []const u8 }{
    .{ .tool = .pen, .name = "Fountain" },
    .{ .tool = .ball, .name = "Ballpoint" },
    .{ .tool = .brush, .name = "Brush" },
    .{ .tool = .pencil, .name = "Pencil" },
    .{ .tool = .nib, .name = "Nib" },
};

/// sizes on the card, as factors of the brush's default width
pub const card_sizes = [_]f32{ 0.5, 0.75, 1, 1.5, 2.25 };

pub fn nextBrush(t: doc.Tool) doc.Tool {
    for (card_brushes, 0..) |b, i| if (b.tool == t) return card_brushes[(i + 1) % card_brushes.len].tool;
    return .pen;
}

/// The brush a pen stroke made now would use.
pub fn shapeOrigin(a: *App) ?[2]f32 {
    const se = a.shape_edit orelse return null;
    if ((sys.nowMs() > se.until or (se.ver != 0 and se.ver != a.d.version)) and a.drag != .shape_vertex) {
        a.shape_edit = null;
        return null;
    }
    const i = a.d.strokeIndex(se.id) orelse {
        a.shape_edit = null;
        return null;
    };
    return a.pg().strokeOrigin(&a.d, &a.d.strokes.items[i]);
}

pub fn shapeHandleAt(a: *App, px: f32, py: f32) ?usize {
    const o = a.shapeOrigin() orelse return null;
    const se = a.shape_edit.?;
    const r = a.u(10);
    for (se.shape.pts[0..se.shape.n], 0..) |q, k| if (@abs(px - (o[0] + q[0])) < r and @abs(py - (o[1] + q[1])) < r) return k;
    return null;
}

pub fn startShapeEdit(a: *App, vi: usize) void {
    const se = &a.shape_edit.?;
    const i = a.d.strokeIndex(se.id) orelse return;
    var sv = a.d.savedOf(i);
    sv.points = a.gpa.dupe(doc.Point, sv.points) catch return;
    se.orig = sv;
    se.vi = vi;
    a.drag = .shape_vertex;
}

pub fn shapeVertexMove(a: *App, px: f32, py: f32) void {
    const o = a.shapeOrigin() orelse return;
    const se = &a.shape_edit.?;
    se.shape.pts[se.vi] = .{ px - o[0], py - o[1] };
    shapes.trace(a.gpa, se.shape, se.pressure, se.width, &a.shape_pts) catch return;
    const i = a.d.strokeIndex(se.id) orelse return;
    const s = &a.d.strokes.items[i];
    const np = a.d.gpa.dupe(doc.Point, a.shape_pts.items) catch return;
    a.d.gpa.free(s.points);
    s.points = np;
    s.computeBounds();
    s.mesh_dirty = true;
    a.d.ink_version += 1;
    se.until = sys.nowMs() + 8000;
}

pub fn endShapeEdit(a: *App) void {
    const se = &(a.shape_edit orelse return);
    const orig = se.orig orelse return;
    se.orig = null;
    defer a.gpa.free(orig.points);
    const i = a.d.strokeIndex(se.id) orelse return;
    var sv = a.d.savedOf(i);
    sv.points = a.gpa.dupe(doc.Point, sv.points) catch return;
    defer a.gpa.free(sv.points);
    const s = &a.d.strokes.items[i];
    const back = a.d.gpa.dupe(doc.Point, orig.points) catch return;
    a.d.gpa.free(s.points);
    s.points = back;
    a.d.begin(a.sel, .other);
    a.d.deleteStroke(i) catch {};
    a.d.addStroke(sv) catch {};
    a.d.commit(a.sel);
    se.ver = a.d.version;
    a.changed();
}

pub fn drawShapeHandles(a: *App, o: [2]f32) void {
    if (a.tool != .pen and a.tool != .marker) return;
    const so = a.shapeOrigin() orelse return;
    const se = a.shape_edit.?;
    const acc = a.th.ink(.accent);
    const k = a.u(9);
    for (se.shape.pts[0..se.shape.n]) |q| {
        const x = o[0] + so[0] + q[0];
        const y = o[1] + so[1] + q[1];
        a.r.border(.{ .x = x - k / 2, .y = y - k / 2, .w = k, .h = k }, a.th.bg, acc, 1.5, k / 2);
    }
    a.needs_frame = true;
}

pub fn pickInk(a: *App, i: usize) void {
    const s = a.d.strokes.items[i];
    if (s.tool == .marker) {
        a.setTool(.marker);
        a.marker_color = s.color;
    } else {
        a.setTool(.pen);
        a.brush = s.tool;
        a.color = s.color;
    }
    a.widths[@backingInt(s.tool)] = s.width / @max(a.zoom, 0.01);
    a.needs_frame = true;
    var mb: [80]u8 = undefined;
    a.say(std.fmt.bufPrint(&mb, "Picked {s} {s}", .{ @tagName(s.color), if (s.tool == .marker) "highlighter" else @tagName(s.tool) }) catch "Picked");
}

pub fn inkTool(a: *const App) doc.Tool {
    return if (a.tool == .marker) .marker else a.brush;
}

pub fn chooseBrush(a: *App, t: doc.Tool) void {
    // with strokes chosen by the lasso, the brush restyles them instead
    if (a.tool == .lasso and a.ink_sel.items.len > 0) {
        a.restyleInk(t, 1);
        a.needs_frame = true;
        return;
    }
    a.brush = t;
    if (a.tool != .pen) a.setTool(.pen);
    a.needs_frame = true;
}

pub fn brushCardRect(a: *const App) Rect {
    const pr = a.paletteRect();
    const w = a.u(12) + @as(f32, card_brushes.len) * a.u(76) + a.u(4);
    const h = a.u(124);
    return .{ .x = @round(pr.x + (pr.w - w) / 2), .y = @round(pr.y - h - a.u(10)), .w = @round(w), .h = h };
}

pub fn brushTile(a: *const App, i: usize) Rect {
    const cr = a.brushCardRect();
    return .{ .x = cr.x + a.u(8) + @as(f32, @floatFromInt(i)) * a.u(76), .y = cr.y + a.u(8), .w = a.u(72), .h = a.u(72) };
}

pub fn sizeDot(a: *const App, i: usize) Rect {
    const cr = a.brushCardRect();
    const step = a.u(34);
    const x0 = cr.x + (cr.w - step * @as(f32, card_sizes.len)) / 2;
    return .{ .x = x0 + @as(f32, @floatFromInt(i)) * step, .y = cr.y + a.u(86), .w = step, .h = a.u(30) };
}

/// A sample of brush `t` at width `w`, as page points centred on (0, 0) within a tile.
pub fn sampleStroke(pts: *[24]doc.Point, scale: f32) void {
    for (pts, 0..) |*p, i| {
        const t = @as(f32, @floatFromInt(i)) / 23;
        // an S that rises and falls, pressure swelling through the middle
        p.* = .{ .x = (t - 0.5) * 54 * scale, .y = @sin(t * std.math.tau) * 10 * scale, .p = 0.45 + 0.8 * @sin(t * std.math.pi) };
    }
}

pub fn drawBrushCard(a: *App) void {
    const r = a.r;
    const th = &a.th;
    const cr = a.brushCardRect();
    r.shadow(.{ .x = cr.x, .y = cr.y + a.u(3), .w = cr.w, .h = cr.h }, th.crust.alpha(if (th.paper) 0.18 else 0.55), a.u(14), a.u(12));
    r.border(cr, th.surface.alpha(0.98), th.surface1.alpha(0.9), 1, a.u(14));
    const f_med = a.fonts.fileForWeight(.sans, .medium);
    const sz = a.u(10.5);
    var pts: [24]doc.Point = undefined;
    sampleStroke(&pts, a.scale);
    for (card_brushes, 0..) |b, i| {
        const rc = a.brushTile(i);
        const on = a.brush == b.tool;
        if (on) r.rectR(rc, th.surface2.alpha(0.9), a.u(10)) else if (a.hover(rc)) r.rectR(rc, th.surface1.alpha(0.9), a.u(10));
        ink.mesh(a.gpa, &pts, a.widths[@backingInt(b.tool)], b.tool, &a.page.verts) catch {};
        r.streamMesh(a.page.verts.items, rc.x + rc.w / 2, rc.y + a.u(28), 1, page_mod.inkColor(th, a.color, b.tool), page_mod.inkFill(b.tool));
        const tw = a.textW(b.name, f_med, sz);
        _ = a.text(b.name, rc.x + (rc.w - tw) / 2, rc.y + rc.h - a.u(10), f_med, sz, if (on) th.fg else th.subtext, null);
    }
    const def = default_widths[@backingInt(a.brush)];
    const cur = a.widths[@backingInt(a.brush)];
    for (card_sizes, 0..) |k, i| {
        const rc = a.sizeDot(i);
        const d = @max(a.u(3), ink.reach(a.brush, def * k) * 2);
        const on = @abs(cur - def * k) < def * 0.06;
        if (on) r.rectR(rc.inset(a.u(2)), th.surface2.alpha(0.9), a.u(8)) else if (a.hover(rc)) r.rectR(rc.inset(a.u(2)), th.surface1.alpha(0.9), a.u(8));
        r.rect(rc.x + (rc.w - d) / 2, rc.y + (rc.h - d) / 2, d, d, th.ink(a.color), d / 2);
    }
}

pub fn brushCardClick(a: *App, x: f32, y: f32) void {
    for (card_brushes, 0..) |b, i| if (a.brushTile(i).contains(x, y)) return a.chooseBrush(b.tool);
    const wi = @backingInt(a.brush);
    for (card_sizes, 0..) |k, i| if (a.sizeDot(i).contains(x, y)) {
        a.widths[wi] = default_widths[wi] * k;
        a.needs_frame = true;
        return;
    };
}
