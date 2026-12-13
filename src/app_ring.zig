const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const doc = app.doc;
const ink = app.ink;
const theme = app.theme;
const page_mod = app.page_mod;
const icons = app.icons;
const Tool = app.Tool;
const u = App.u;
const canvasRect = App.canvasRect;
const text = App.text;
const textW = App.textW;
const hover = App.hover;
const icon = App.icon;
const textIcon = App.textIcon;
const pal_colors = App.pal_colors;
const paletteRect = App.paletteRect;
const card_brushes = App.card_brushes;
const inkTool = App.inkTool;
const chooseBrush = App.chooseBrush;
const sampleStroke = App.sampleStroke;
const setTool = App.setTool;
const recolorInk = App.recolorInk;

// ------------------------------------------------------------ pen hover and ring

/// Where a hovering pen would touch down: a ring the size and colour of its mark (or of
/// the eraser), since on a tablet without a screen the eye never sees the nib.
pub fn drawNibPreview(a: *App) void {
    if (!a.cfg.hover or !a.pen_near or a.ring != null or a.pen_pan != null or a.drag != .none) return;
    if (!a.canvasRect().contains(a.mx, a.my) or a.paletteRect().contains(a.mx, a.my)) return;
    const r = a.r;
    const th = &a.th;
    const erasing = a.pen_btn1 or a.tool == .eraser;
    if (erasing) {
        const rad = a.u(7);
        r.border(.{ .x = a.mx - rad, .y = a.my - rad, .w = 2 * rad, .h = 2 * rad }, th.bg.alpha(0.25), th.fg.alpha(0.7), 1, rad);
        return;
    }
    if (a.tool != .pen and a.tool != .marker and a.tool != .text) return;
    const t = a.inkTool();
    const rad = @max(ink.nibRadius(t, a.widths[@backingInt(t)]), 1.5);
    const col = page_mod.inkColor(th, if (t == .marker) a.marker_color else a.color, t);
    r.rect(a.mx - rad, a.my - rad, 2 * rad, 2 * rad, col.alpha(0.55), rad);
    const o = rad + 2;
    r.border(.{ .x = a.mx - o, .y = a.my - o, .w = 2 * o, .h = 2 * o }, th.bg.alpha(0), th.fg.alpha(0.35), 1, o);
}

pub const RingItem = union(enum) { brush: doc.Tool, tool: Tool, color: theme.Ink };

pub const ring_outer = [_]RingItem{
    .{ .brush = .pen },   .{ .brush = .ball },  .{ .brush = .brush }, .{ .brush = .pencil }, .{ .brush = .nib },
    .{ .tool = .marker }, .{ .tool = .eraser }, .{ .tool = .lasso },  .{ .tool = .text },
};

/// Item `i` of the ring: outer tools, then inner colours. Centre in screen pixels.
pub fn ringSpot(a: *const App, i: usize) [2]f32 {
    const c0 = a.ring.?;
    const n_out = ring_outer.len;
    const outer = i < n_out;
    const k = if (outer) i else i - n_out;
    const n: f32 = @floatFromInt(if (outer) n_out else pal_colors.len);
    const ang = -std.math.pi / 2.0 + @as(f32, @floatFromInt(k)) / n * std.math.tau;
    const rad = if (outer) a.u(78) else a.u(40);
    return .{ c0[0] + @cos(ang) * rad, c0[1] + @sin(ang) * rad };
}

pub fn ringItem(i: usize) RingItem {
    return if (i < ring_outer.len) ring_outer[i] else .{ .color = pal_colors[i - ring_outer.len] };
}

pub fn ringAt(a: *const App, x: f32, y: f32) ?usize {
    var best: ?usize = null;
    var bd: f32 = a.u(17) * a.u(17);
    for (0..ring_outer.len + pal_colors.len) |i| {
        const p = a.ringSpot(i);
        const d = (p[0] - x) * (p[0] - x) + (p[1] - y) * (p[1] - y);
        if (d < bd) {
            bd = d;
            best = i;
        }
    }
    return best;
}

pub fn ringPress(a: *App, x: f32, y: f32) void {
    const hit = a.ringAt(x, y);
    a.ring = null;
    a.needs_frame = true;
    const i = hit orelse return;
    switch (ringItem(i)) {
        .brush => |t| a.chooseBrush(t),
        .tool => |t| a.setTool(t),
        .color => |ic| {
            if (a.tool == .lasso and a.ink_sel.items.len > 0) return a.recolorInk(ic);
            if (a.tool == .marker) a.marker_color = ic else {
                a.color = ic;
                if (a.tool != .pen) a.setTool(.pen);
            }
        },
    }
}

pub fn drawRing(a: *App) void {
    const r = a.r;
    const th = &a.th;
    const c0 = a.ring.?;
    const big = a.u(104);
    r.shadow(.{ .x = c0[0] - big, .y = c0[1] - big + a.u(3), .w = 2 * big, .h = 2 * big }, th.crust.alpha(if (th.paper) 0.2 else 0.55), big, a.u(14));
    r.border(.{ .x = c0[0] - big, .y = c0[1] - big, .w = 2 * big, .h = 2 * big }, th.surface.alpha(0.97), th.surface1.alpha(0.9), 1, big);
    const hot = a.ringAt(a.mx, a.my);
    var pts: [24]doc.Point = undefined;
    sampleStroke(&pts, a.scale * 0.42);
    const bs = a.u(26);
    for (0..ring_outer.len + pal_colors.len) |i| {
        const p = a.ringSpot(i);
        const item = ringItem(i);
        const on = switch (item) {
            .brush => |t| a.tool == .pen and a.brush == t,
            .tool => |t| a.tool == t,
            .color => |ic| ic == (if (a.tool == .marker) a.marker_color else a.color),
        };
        const disc = a.u(15);
        if (on or hot == i) r.rect(p[0] - disc, p[1] - disc, 2 * disc, 2 * disc, if (on) th.surface2 else th.surface1, disc);
        switch (item) {
            .brush => |t| {
                ink.mesh(a.gpa, &pts, a.widths[@backingInt(t)], t, &a.page.verts) catch {};
                r.streamMesh(a.page.verts.items, p[0], p[1], 1, page_mod.inkColor(th, a.color, t), page_mod.inkFill(t));
            },
            .tool => |t| {
                const ic: ?icons.Icon = switch (t) {
                    .marker => .marker,
                    .eraser => if (a.erase_whole) .eraser else .eraser_part,
                    .lasso => .lasso,
                    else => null,
                };
                const col = if (t == .marker) th.ink(a.marker_color) else th.fg;
                if (ic) |icn| a.icon(icn, p[0] - bs / 2, p[1] - bs / 2, bs, col, false) else a.textIcon(p[0] - bs / 2, p[1] - bs / 2, bs, col);
            },
            .color => |ic| {
                const d = a.u(13);
                r.rect(p[0] - d / 2, p[1] - d / 2, d, d, th.ink(ic), d / 2);
            },
        }
    }
    // the name of what the pen points at, in the middle
    if (hot) |i| {
        const name: []const u8 = switch (ringItem(i)) {
            .brush => |t| for (card_brushes) |cb| {
                if (cb.tool == t) break cb.name;
            } else "",
            .tool => |t| switch (t) {
                .marker => "Highlighter",
                .eraser => if (a.erase_whole) "Eraser" else "Cutting eraser",
                .lasso => "Lasso",
                else => "Text",
            },
            .color => |ic| @tagName(ic),
        };
        const f_med = a.fonts.fileForWeight(.sans, .medium);
        const sz = a.u(10.5);
        const tw = a.textW(name, f_med, sz);
        _ = a.text(name, c0[0] - tw / 2, c0[1] + sz * 0.36, f_med, sz, th.subtext, null);
    }
}
