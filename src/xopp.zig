const std = @import("std");
const c = @import("c");

pub const Stroke = struct {
    highlighter: bool,
    rgb: [3]u8,
    width: f32,
    pts: [][3]f32,
    ts: i64,
    layer: u8 = 0,
};

pub const File = struct {
    arena: std.heap.ArenaAllocator,
    strokes: std.ArrayList(Stroke) = .empty,
    texts: std.ArrayList([]const u8) = .empty,
    layers: std.ArrayList([]const u8) = .empty,
    page_w: f32 = 595.27,
    pages: u32 = 0,
    skipped_images: u32 = 0,
    pdf_background: bool = false,

    pub fn deinit(f: *File) void {
        f.arena.deinit();
    }
};

pub fn gunzip(gpa: std.mem.Allocator, data: []const u8) ![]u8 {
    if (data.len < 2 or data[0] != 0x1f or data[1] != 0x8b) return gpa.dupe(u8, data);
    var zs: c.z_stream = std.mem.zeroes(c.z_stream);
    if (c.inflateInit2_(&zs, 16 + 15, c.zlibVersion(), @sizeOf(c.z_stream)) != c.Z_OK) return error.Inflate;
    defer _ = c.inflateEnd(&zs);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    zs.next_in = @constCast(data.ptr);
    zs.avail_in = @intCast(data.len);
    var buf: [65536]u8 = undefined;
    while (true) {
        zs.next_out = &buf;
        zs.avail_out = buf.len;
        const rc = c.inflate(&zs, c.Z_NO_FLUSH);
        try out.appendSlice(gpa, buf[0 .. buf.len - zs.avail_out]);
        if (out.items.len > 512 << 20) return error.TooBig;
        if (rc == c.Z_STREAM_END) break;
        if (rc != c.Z_OK) return error.Inflate;
    }
    return out.toOwnedSlice(gpa);
}

fn attr(tag: []const u8, name: []const u8) ?[]const u8 {
    var i: usize = 0;
    while (std.mem.indexOfPos(u8, tag, i, name)) |at| {
        i = at + name.len;
        if (at > 0 and tag[at - 1] != ' ' and tag[at - 1] != '\n' and tag[at - 1] != '\t') continue;
        var k = at + name.len;
        while (k < tag.len and tag[k] == ' ') k += 1;
        if (k >= tag.len or tag[k] != '=') continue;
        k += 1;
        while (k < tag.len and tag[k] == ' ') k += 1;
        if (k >= tag.len or (tag[k] != '"' and tag[k] != '\'')) continue;
        const q = tag[k];
        const e = std.mem.indexOfScalarPos(u8, tag, k + 1, q) orelse return null;
        return tag[k + 1 .. e];
    }
    return null;
}

fn color(s: []const u8) [3]u8 {
    const named = [_]struct { n: []const u8, v: [3]u8 }{
        .{ .n = "black", .v = .{ 0, 0, 0 } },           .{ .n = "blue", .v = .{ 0x33, 0x33, 0xcc } },  .{ .n = "red", .v = .{ 0xff, 0, 0 } },
        .{ .n = "green", .v = .{ 0, 0x80, 0 } },        .{ .n = "gray", .v = .{ 0x80, 0x80, 0x80 } },  .{ .n = "lightblue", .v = .{ 0x80, 0xc0, 0xff } },
        .{ .n = "lightgreen", .v = .{ 0, 0xff, 0 } },   .{ .n = "magenta", .v = .{ 0xff, 0, 0xff } },  .{ .n = "orange", .v = .{ 0xff, 0x80, 0 } },
        .{ .n = "yellow", .v = .{ 0xff, 0xff, 0xf0 } }, .{ .n = "white", .v = .{ 0xff, 0xff, 0xff } },
    };
    for (named) |nc| if (std.mem.eql(u8, s, nc.n)) return nc.v;
    if (s.len >= 7 and s[0] == '#') {
        var v: [3]u8 = undefined;
        for (0..3) |k| v[k] = std.fmt.parseInt(u8, s[1 + 2 * k .. 3 + 2 * k], 16) catch 0;
        return v;
    }
    return .{ 0, 0, 0 };
}

fn unescape(al: std.mem.Allocator, s: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, s, '&') == null) return s;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    const ents = [_][2][]const u8{ .{ "&amp;", "&" }, .{ "&lt;", "<" }, .{ "&gt;", ">" }, .{ "&quot;", "\"" }, .{ "&apos;", "'" } };
    outer: while (i < s.len) {
        for (ents) |e| if (std.mem.startsWith(u8, s[i..], e[0])) {
            try out.appendSlice(al, e[1]);
            i += e[0].len;
            continue :outer;
        };
        try out.append(al, s[i]);
        i += 1;
    }
    return out.items;
}

pub fn parse(gpa: std.mem.Allocator, raw: []const u8) !File {
    var f: File = .{ .arena = std.heap.ArenaAllocator.init(gpa) };
    errdefer f.deinit();
    const al = f.arena.allocator();
    const xml = try gunzip(al, raw);
    if (std.mem.indexOf(u8, xml, "<xournal") == null) return error.NotXournal;
    var y_off: f32 = 0;
    var page_h: f32 = 0;
    var cur_layer: u8 = 0;
    var i: usize = 0;
    while (std.mem.indexOfScalarPos(u8, xml, i, '<')) |lt| {
        const gt = std.mem.indexOfScalarPos(u8, xml, lt, '>') orelse break;
        const tag = xml[lt + 1 .. gt];
        i = gt + 1;
        if (std.mem.startsWith(u8, tag, "page ") or std.mem.eql(u8, tag, "page")) {
            y_off += page_h + (if (f.pages > 0) @as(f32, 24) else 0);
            const w = std.fmt.parseFloat(f32, attr(tag, "width") orelse "595.27") catch 595.27;
            page_h = std.fmt.parseFloat(f32, attr(tag, "height") orelse "841.89") catch 841.89;
            if (f.pages == 0) f.page_w = w;
            f.pages += 1;
            cur_layer = 0;
        } else if (std.mem.startsWith(u8, tag, "layer ") or std.mem.eql(u8, tag, "layer")) {
            const nm = attr(tag, "name") orelse "";
            var found: ?u8 = null;
            if (nm.len > 0) {
                for (f.layers.items, 0..) |ex, li| if (std.mem.eql(u8, ex, nm)) {
                    found = @intCast(li);
                    break;
                };
            }
            if (found) |li| {
                cur_layer = li;
            } else if (f.layers.items.len < 32) {
                cur_layer = @intCast(f.layers.items.len);
                var buf: [24]u8 = undefined;
                const fallback = std.fmt.bufPrint(&buf, "Layer {d}", .{f.layers.items.len + 1}) catch "Layer";
                try f.layers.append(al, try al.dupe(u8, if (nm.len > 0) nm else fallback));
            }
        } else if (std.mem.startsWith(u8, tag, "background ")) {
            if (std.mem.eql(u8, attr(tag, "type") orelse "", "pdf")) f.pdf_background = true;
        } else if (std.mem.startsWith(u8, tag, "image")) {
            f.skipped_images += 1;
        } else if (std.mem.startsWith(u8, tag, "stroke ")) {
            const close = std.mem.indexOfPos(u8, xml, i, "</stroke>") orelse break;
            const body = xml[i..close];
            i = close + 9;
            const tool = attr(tag, "tool") orelse "pen";
            if (std.mem.eql(u8, tool, "eraser")) continue;
            var widths: std.ArrayList(f32) = .empty;
            var wit = std.mem.tokenizeAny(u8, attr(tag, "width") orelse "1", " \t\n");
            while (wit.next()) |ws| try widths.append(al, std.fmt.parseFloat(f32, ws) catch continue);
            if (widths.items.len == 0) try widths.append(al, 1);
            var pts: std.ArrayList([3]f32) = .empty;
            var nit = std.mem.tokenizeAny(u8, body, " \t\n\r");
            var k: usize = 0;
            while (nit.next()) |xs| {
                const ys = nit.next() orelse break;
                const x = std.fmt.parseFloat(f32, xs) catch continue;
                const y = std.fmt.parseFloat(f32, ys) catch continue;
                const pw: f32 = if (k + 1 < widths.items.len) widths.items[k + 1] else if (k > 0 and widths.items.len > 1) widths.items[widths.items.len - 1] else widths.items[0];
                try pts.append(al, .{ x, y + y_off, std.math.clamp(pw / @max(widths.items[0], 0.01), 0.1, 1.25) });
                k += 1;
            }
            if (pts.items.len == 0) continue;
            const ts = std.fmt.parseInt(i64, attr(tag, "ts") orelse "0", 10) catch 0;
            try f.strokes.append(al, .{ .highlighter = std.mem.eql(u8, tool, "highlighter"), .rgb = color(attr(tag, "color") orelse "black"), .width = widths.items[0], .pts = pts.items, .ts = ts, .layer = cur_layer });
        } else if (std.mem.startsWith(u8, tag, "text ")) {
            const close = std.mem.indexOfPos(u8, xml, i, "</text>") orelse break;
            const body = std.mem.trim(u8, xml[i..close], " \t\r\n");
            i = close + 7;
            if (body.len > 0) try f.texts.append(al, try unescape(al, body));
        }
    }
    return f;
}

test "parses a tiny xournal document" {
    const src =
        \\<?xml version="1.0" standalone="no"?>
        \\<xournal creator="Xournal++ 1.2" fileversion="4">
        \\<page width="595.27" height="841.89"><background type="solid" color="#ffffffff" style="lined"/>
        \\<layer><stroke tool="pen" ts="1700000000000" color="#3333ccff" width="1.41 1.2 1.6">10 20 30 40 50 60</stroke>
        \\<stroke tool="eraser" color="#ffffffff" width="5">1 1 2 2</stroke>
        \\<text font="Sans" size="12" x="1" y="2" color="#000000ff">a &amp; b</text></layer></page>
        \\<page width="595.27" height="841.89"><layer><stroke tool="highlighter" color="yellow" width="8">1 2 3 4</stroke></layer></page>
        \\</xournal>
    ;
    var f = try parse(std.testing.allocator, src);
    defer f.deinit();
    try std.testing.expectEqual(@as(usize, 2), f.strokes.items.len);
    try std.testing.expectEqual(@as(u32, 2), f.pages);
    try std.testing.expectEqual(@as(u8, 0xcc), f.strokes.items[0].rgb[2]);
    try std.testing.expectEqual(@as(i64, 1700000000000), f.strokes.items[0].ts);
    try std.testing.expect(f.strokes.items[1].highlighter);
    try std.testing.expect(f.strokes.items[1].pts[0][1] > 841);
    try std.testing.expectEqualStrings("a & b", f.texts.items[0]);
}
