const std = @import("std");
const sys = @import("sys.zig");
const doc = @import("doc.zig");
const theme = @import("theme.zig");

pub const StickerStroke = struct {
    tool: doc.Tool = .pen,
    color: theme.Ink = .ink,
    width: f32 = 2.2,
    fill: bool = false,
    pts: [][2]f32,
};

pub const Sticker = struct {
    name: []u8,
    w: f32,
    h: f32,
    builtin: bool = false,
    strokes: []StickerStroke,
};

pub const BuiltinSpec = struct {
    name: []const u8,
    color: theme.Ink,
    fill: bool,
    pts: []const [2]f32,
};

pub const builtins = [_]BuiltinSpec{
    .{ .name = "Star", .color = .yellow, .fill = true, .pts = &.{
        .{ 0.5, 0.05 }, .{ 0.63, 0.36 }, .{ 0.95, 0.38 }, .{ 0.70, 0.60 },
        .{ 0.79, 0.93 }, .{ 0.50, 0.74 }, .{ 0.21, 0.93 }, .{ 0.30, 0.60 },
        .{ 0.05, 0.38 }, .{ 0.37, 0.36 }, .{ 0.50, 0.05 },
    } },
    .{ .name = "Callout", .color = .blue, .fill = true, .pts = &.{
        .{ 0.08, 0.12 }, .{ 0.92, 0.12 }, .{ 0.92, 0.72 }, .{ 0.42, 0.72 },
        .{ 0.24, 0.92 }, .{ 0.28, 0.72 }, .{ 0.08, 0.72 }, .{ 0.08, 0.12 },
    } },
    .{ .name = "Check badge", .color = .green, .fill = false, .pts = &.{
        .{ 0.14, 0.55 }, .{ 0.40, 0.80 }, .{ 0.86, 0.20 },
    } },
    .{ .name = "Warning", .color = .orange, .fill = true, .pts = &.{
        .{ 0.50, 0.10 }, .{ 0.92, 0.88 }, .{ 0.08, 0.88 }, .{ 0.50, 0.10 },
    } },
    .{ .name = "Arrow box", .color = .accent, .fill = false, .pts = &.{
        .{ 0.08, 0.35 }, .{ 0.60, 0.35 }, .{ 0.60, 0.14 }, .{ 0.94, 0.50 },
        .{ 0.60, 0.86 }, .{ 0.60, 0.65 }, .{ 0.08, 0.65 }, .{ 0.08, 0.35 },
    } },
    .{ .name = "Ribbon", .color = .purple, .fill = true, .pts = &.{
        .{ 0.12, 0.15 }, .{ 0.88, 0.15 }, .{ 0.76, 0.50 }, .{ 0.88, 0.85 },
        .{ 0.12, 0.85 }, .{ 0.24, 0.50 }, .{ 0.12, 0.15 },
    } },
};

pub fn filePath(buf: []u8) []const u8 {
    if (sys.getenv("XDG_CONFIG_HOME")) |cdir| return std.fmt.bufPrint(buf, "{s}/lekha/stickers.json", .{cdir}) catch "";
    const home = sys.getenv("HOME") orelse "/tmp";
    return std.fmt.bufPrint(buf, "{s}/.config/lekha/stickers.json", .{home}) catch "";
}

pub fn loadAll(gpa: std.mem.Allocator, out: *std.ArrayList(Sticker)) void {
    clear(gpa, out);
    for (builtins) |b| {
        const pts = gpa.alloc([2]f32, b.pts.len) catch continue;
        for (b.pts, 0..) |p, i| pts[i] = .{ p[0] * 72, p[1] * 72 };
        const st = gpa.alloc(StickerStroke, 1) catch {
            gpa.free(pts);
            continue;
        };
        st[0] = .{ .color = b.color, .fill = b.fill, .width = 2.2, .pts = pts };
        const nm = gpa.dupe(u8, b.name) catch {
            gpa.free(pts);
            gpa.free(st);
            continue;
        };
        out.append(gpa, .{ .name = nm, .w = 72, .h = 72, .builtin = true, .strokes = st }) catch {
            gpa.free(nm);
            gpa.free(pts);
            gpa.free(st);
        };
    }
    var pb: [1024]u8 = undefined;
    const path = filePath(&pb);
    const raw = sys.readFile(gpa, path, 8 << 20) catch return;
    defer gpa.free(raw);
    const v = std.json.parseFromSlice(std.json.Value, gpa, raw, .{}) catch return;
    defer v.deinit();
    if (v.value != .array) return;
    for (v.value.array.items) |sv| {
        if (sv != .object) continue;
        const so = sv.object;
        const nm = if (so.get("name")) |n| (if (n == .string) n.string else "Sticker") else "Sticker";
        const w = if (so.get("w")) |wv| jnum(wv) else 72;
        const h = if (so.get("h")) |hv| jnum(hv) else 72;
        const sts_v = so.get("strokes") orelse continue;
        if (sts_v != .array) continue;
        var sts: std.ArrayList(StickerStroke) = .empty;
        for (sts_v.array.items) |stv| {
            if (stv != .object) continue;
            const sto = stv.object;
            const ptv = sto.get("pts") orelse continue;
            if (ptv != .array or ptv.array.items.len == 0) continue;
            var pts: std.ArrayList([2]f32) = .empty;
            for (ptv.array.items) |pv| {
                if (pv != .array or pv.array.items.len < 2) continue;
                pts.append(gpa, .{ jnum(pv.array.items[0]), jnum(pv.array.items[1]) }) catch break;
            }
            if (pts.items.len == 0) {
                pts.deinit(gpa);
                continue;
            }
            const col = if (sto.get("color")) |cv| (if (cv == .string) theme.Ink.parse(cv.string) else theme.Ink.ink) else theme.Ink.ink;
            const tool = if (sto.get("tool")) |tv| (if (tv == .string) (std.meta.stringToEnum(doc.Tool, tv.string) orelse .pen) else doc.Tool.pen) else doc.Tool.pen;
            const width = if (sto.get("width")) |wv| std.math.clamp(jnum(wv), 0.6, 30) else 2.2;
            const fill = if (sto.get("fill")) |fv| (fv == .bool and fv.bool) else false;
            sts.append(gpa, .{ .tool = tool, .color = col, .width = width, .fill = fill, .pts = pts.toOwnedSlice(gpa) catch continue }) catch {
                pts.deinit(gpa);
            };
        }
        if (sts.items.len == 0) {
            sts.deinit(gpa);
            continue;
        }
        const owned_st = sts.toOwnedSlice(gpa) catch {
            for (sts.items) |st| gpa.free(st.pts);
            sts.deinit(gpa);
            continue;
        };
        const owned_nm = gpa.dupe(u8, nm) catch {
            for (owned_st) |st| gpa.free(st.pts);
            gpa.free(owned_st);
            continue;
        };
        out.append(gpa, .{ .name = owned_nm, .w = @max(16, w), .h = @max(16, h), .builtin = false, .strokes = owned_st }) catch {
            gpa.free(owned_nm);
            for (owned_st) |st| gpa.free(st.pts);
            gpa.free(owned_st);
        };
    }
}

pub fn saveCustom(gpa: std.mem.Allocator, list: []const Sticker) void {
    var pb: [1024]u8 = undefined;
    const path = filePath(&pb);
    if (std.fs.path.dirname(path)) |dir| sys.makePath(dir) catch {};
    var o: std.ArrayList(u8) = .empty;
    defer o.deinit(gpa);
    o.appendSlice(gpa, "[") catch return;
    var any = false;
    for (list) |st| {
        if (st.builtin) continue;
        o.appendSlice(gpa, if (any) ",\n  {\"name\": " else "\n  {\"name\": ") catch return;
        any = true;
        writeStr(&o, gpa, st.name) catch return;
        o.print(gpa, ", \"w\": {d:.1}, \"h\": {d:.1}, \"strokes\": [", .{ st.w, st.h }) catch return;
        for (st.strokes, 0..) |ss, si| {
            o.print(gpa, "{s}{{\"tool\": \"{s}\", \"color\": \"{s}\", \"width\": {d:.2}, \"fill\": {s}, \"pts\": [", .{
                if (si == 0) "" else ", ",
                @tagName(ss.tool),
                ss.color.name(),
                ss.width,
                if (ss.fill) "true" else "false",
            }) catch return;
            for (ss.pts, 0..) |p, pi| {
                o.print(gpa, "{s}[{d:.1},{d:.1}]", .{ if (pi == 0) "" else ",", p[0], p[1] }) catch return;
            }
            o.appendSlice(gpa, "]}") catch return;
        }
        o.appendSlice(gpa, "]}") catch return;
    }
    o.appendSlice(gpa, if (any) "\n]\n" else "]\n") catch return;
    sys.writeAtomic(path, o.items) catch {};
}

pub fn clear(gpa: std.mem.Allocator, list: *std.ArrayList(Sticker)) void {
    for (list.items) |st| {
        gpa.free(st.name);
        for (st.strokes) |ss| gpa.free(ss.pts);
        gpa.free(st.strokes);
    }
    list.clearRetainingCapacity();
}

fn writeStr(o: *std.ArrayList(u8), gpa: std.mem.Allocator, s: []const u8) !void {
    try o.append(gpa, '"');
    for (s) |ch| switch (ch) {
        '"' => try o.appendSlice(gpa, "\\\""),
        '\\' => try o.appendSlice(gpa, "\\\\"),
        '\n' => try o.appendSlice(gpa, "\\n"),
        else => if (ch >= 0x20) try o.append(gpa, ch),
    };
    try o.append(gpa, '"');
}

fn jnum(v: std.json.Value) f32 {
    return switch (v) {
        .integer => |i| @floatFromInt(i),
        .float => |f| @floatCast(f),
        else => 0,
    };
}

test "built-in stickers load cleanly" {
    var list: std.ArrayList(Sticker) = .empty;
    defer {
        clear(std.testing.allocator, &list);
        list.deinit(std.testing.allocator);
    }
    loadAll(std.testing.allocator, &list);
    try std.testing.expect(list.items.len >= builtins.len);
}
