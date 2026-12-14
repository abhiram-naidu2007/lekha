const std = @import("std");
const c = @import("c");
const app = @import("app.zig");
const App = app.App;
const doc = @import("doc.zig");
const sys = @import("sys.zig");
const shapes = @import("shapes.zig");
const theme = @import("theme.zig");

pub fn toggleFill(a: *App) void {
    if (a.ink_sel.items.len == 0) return a.say("Choose shapes with the lasso first");
    a.d.begin(a.sel, .other);
    for (a.ink_sel.items) |id| {
        const i = a.d.strokeIndex(id) orelse continue;
        var sv = a.d.savedOf(i);
        sv.points = a.gpa.dupe(doc.Point, sv.points) catch continue;
        defer a.gpa.free(sv.points);
        sv.fill = !sv.fill;
        a.d.deleteStroke(i) catch continue;
        a.d.addStroke(sv) catch {};
    }
    a.d.commit(a.sel);
    a.changed();
}

fn addShape(a: *App, origin: [2]f32, sh: shapes.Shape) void {
    shapes.trace(a.gpa, sh, 0.7, 2.2, &a.shape_pts) catch return;
    const bi = a.pg().blockAt(origin[1]);
    const top = a.pg().tops.items[bi];
    a.d.addStroke(.{ .id = sys.newId(), .block = a.d.blocks.items[bi].id, .x = origin[0], .y = origin[1] - top, .tool = .pen, .color = a.color, .width = 2.2, .points = a.shape_pts.items, .layer = a.d.active_layer }) catch {};
}

pub fn addAxes(a: *App, from: [2]f32, to: [2]f32) void {
    const w = to[0] - from[0];
    const h = to[1] - from[1];
    if (@abs(w) < 20 or @abs(h) < 20) return;
    a.d.begin(a.sel, .other);
    var xs: shapes.Shape = .{ .kind = .arrow, .n = 2 };
    xs.pts[0] = .{ 0, 0 };
    xs.pts[1] = .{ w, 0 };
    addShape(a, from, xs);
    var ys: shapes.Shape = .{ .kind = .arrow, .n = 2 };
    ys.pts[0] = .{ 0, 0 };
    ys.pts[1] = .{ 0, h };
    addShape(a, from, ys);
    const step: f32 = 32;
    var t: f32 = step;
    while (t < @abs(w) - 12) : (t += step) {
        var tk: shapes.Shape = .{ .kind = .line, .n = 2 };
        const x = std.math.sign(w) * t;
        tk.pts[0] = .{ x, -4 };
        tk.pts[1] = .{ x, 4 };
        addShape(a, from, tk);
    }
    t = step;
    while (t < @abs(h) - 12) : (t += step) {
        var tk: shapes.Shape = .{ .kind = .line, .n = 2 };
        const y = std.math.sign(h) * t;
        tk.pts[0] = .{ -4, y };
        tk.pts[1] = .{ 4, y };
        addShape(a, from, tk);
    }
    a.d.commit(a.sel);
    a.changed();
}

pub fn tickedToBottom(a: *App) void {
    var lo = a.sel.head.block;
    if (a.d.blocks.items[lo].attrs.kind != .check) return a.say("Put the caret in a checklist first");
    while (lo > 0 and a.d.blocks.items[lo - 1].attrs.kind == .check) lo -= 1;
    var hi = a.sel.head.block;
    while (hi + 1 < a.d.blocks.items.len and a.d.blocks.items[hi + 1].attrs.kind == .check) hi += 1;
    a.d.begin(a.sel, .other);
    var end = hi;
    var i = hi + 1;
    while (i > lo) {
        i -= 1;
        if (a.d.blocks.items[i].attrs.checked and i < end) {
            a.d.moveBlocks(i, 1, end) catch {};
            end -= 1;
        } else if (a.d.blocks.items[i].attrs.checked) end -= 1;
    }
    a.sel = doc.Sel.caret(.{ .block = lo, .off = 0 });
    a.d.commit(a.sel);
    a.changed();
}

pub fn addPage(a: *App) void {
    a.setTool(.text);
    a.d.begin(a.sel, .other);
    defer a.d.commit(a.sel);
    var pos = a.sel.head;
    if (!a.sel.empty()) pos = a.deleteSel() catch return;
    const at = pos.block + 1;
    _ = a.d.insertBlock(at, .{ .kind = .page_break }, "") catch return;
    _ = a.d.insertBlock(at + 1, .{}, "") catch return;
    a.sel = doc.Sel.caret(.{ .block = at + 1, .off = 0 });
    a.changed();
    a.revealCaret();
}

pub fn exportXopp(a: *App) void {
    a.exportXoppTo(null);
}

pub fn exportXoppTo(a: *App, dest: ?[]const u8) void {
    var db: [1024]u8 = undefined;
    const dir = App.pdfDir(&db);
    sys.makePath(dir) catch return a.say("Cannot make the export folder");
    var xml: std.ArrayList(u8) = .empty;
    defer xml.deinit(a.gpa);
    const pv = a.pg();
    var min_x: f32 = 0;
    var max_x: f32 = pv.width;
    var bottom: f32 = pv.tops.items[pv.tops.items.len - 1];
    for (a.d.strokes.items) |*s| {
        const o = pv.strokeOrigin(&a.d, s);
        min_x = @min(min_x, o[0] + s.bounds.x);
        max_x = @max(max_x, o[0] + s.bounds.x + s.bounds.w);
        bottom = @max(bottom, o[1] + s.bounds.y + s.bounds.h);
    }
    const k: f32 = 595.0 / @max(a.u(640), max_x - min_x, 1);
    xml.print(a.gpa, "<?xml version=\"1.0\" standalone=\"no\"?>\n<xournal creator=\"lekha\" fileversion=\"4\">\n<page width=\"595.0\" height=\"{d:.1}\">\n<background type=\"solid\" color=\"#ffffffff\" style=\"plain\"/>\n", .{@max(842, bottom * k + 40)}) catch return;
    const light = theme.Theme.light;
    const lc = a.d.layerCount();
    for (0..lc) |li| {
        const lid: u8 = @intCast(li);
        if (!a.d.layerVisible(lid)) continue;
        xml.print(a.gpa, "<layer name=\"{s}\">\n", .{a.d.layerName(lid)}) catch return;
        for (a.d.strokes.items) |*s| {
            if (s.layer != lid and !(li == 0 and s.layer >= lc)) continue;
            const o = pv.strokeOrigin(&a.d, s);
            const col = light.ink(s.color);
            xml.print(a.gpa, "<stroke tool=\"{s}\" color=\"#{x:0>2}{x:0>2}{x:0>2}{s}\"{s} width=\"{d:.2}\">", .{
                if (s.tool == .marker) "highlighter" else "pen",
                @as(u8, @intFromFloat(col.r * 255)),
                @as(u8, @intFromFloat(col.g * 255)),
                @as(u8, @intFromFloat(col.b * 255)),
                if (s.tool == .marker) "7f" else "ff",
                if (s.fill) " fill=\"56\"" else "",
                s.width * k * (if (s.tool == .marker) @as(f32, 3.2) else 1),
            }) catch return;
            for (s.points) |p| xml.print(a.gpa, "{d:.2} {d:.2} ", .{ (o[0] + p.x - min_x) * k, (o[1] + p.y) * k }) catch return;
            xml.appendSlice(a.gpa, "</stroke>\n") catch return;
        }
        if (li == 0) for (a.d.blocks.items, 0..) |b, bi| {
            if (b.text.items.len == 0) continue;
            xml.print(a.gpa, "<text font=\"Sans\" size=\"12\" x=\"{d:.1}\" y=\"{d:.1}\" color=\"#000000ff\">", .{ -min_x * k, pv.tops.items[bi] * k }) catch return;
            for (b.text.items) |ch| switch (ch) {
                '<' => xml.appendSlice(a.gpa, "&lt;") catch return,
                '>' => xml.appendSlice(a.gpa, "&gt;") catch return,
                '&' => xml.appendSlice(a.gpa, "&amp;") catch return,
                else => xml.append(a.gpa, ch) catch return,
            };
            xml.appendSlice(a.gpa, "</text>\n") catch return;
        };
        xml.appendSlice(a.gpa, "</layer>\n") catch return;
    }
    xml.appendSlice(a.gpa, "</page>\n</xournal>\n") catch return;
    var zs: c.z_stream = std.mem.zeroes(c.z_stream);
    if (c.deflateInit2_(&zs, 6, c.Z_DEFLATED, 31, 8, c.Z_DEFAULT_STRATEGY, c.zlibVersion(), @sizeOf(c.z_stream)) != c.Z_OK) return;
    defer _ = c.deflateEnd(&zs);
    const out = a.gpa.alloc(u8, c.deflateBound(&zs, @intCast(xml.items.len)) + 64) catch return;
    defer a.gpa.free(out);
    zs.next_in = xml.items.ptr;
    zs.avail_in = @intCast(xml.items.len);
    zs.next_out = out.ptr;
    zs.avail_out = @intCast(out.len);
    if (c.deflate(&zs, c.Z_FINISH) != c.Z_STREAM_END) return;
    var name_b: [80]u8 = undefined;
    var n: usize = 0;
    for (a.d.title()) |ch| {
        if (n >= 60) break;
        if (std.ascii.isAlphanumeric(ch) or ch == '-' or ch == ' ') {
            name_b[n] = ch;
            n += 1;
        }
    }
    var pb: [1200]u8 = undefined;
    const p = dest orelse (std.fmt.bufPrint(&pb, "{s}/{s}.xopp", .{ dir, if (n > 0) name_b[0..n] else "note" }) catch return);
    sys.writeAtomic(p, out[0..zs.total_out]) catch |e| return a.ioFail("write the Xournal++ file", e);
    var mb: [1300]u8 = undefined;
    a.say(std.fmt.bufPrint(&mb, "Saved {s}", .{p}) catch "Saved");
}
