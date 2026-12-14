//! Colours from the desktop's theme (~/.cache/theme/palette.json, written by theme/apply.py).
//! The file is watched: switching world or mood repaints lekha at once.
const std = @import("std");
const sys = @import("sys.zig");

pub const Color = struct {
    r: f32,
    g: f32,
    b: f32,
    a: f32 = 1,

    pub fn hex(s: []const u8) ?Color {
        @setEvalBranchQuota(20000);
        const h = if (s.len > 0 and s[0] == '#') s[1..] else s;
        if (h.len != 6) return null;
        const v = std.fmt.parseInt(u32, h, 16) catch return null;
        return .{
            .r = @as(f32, @floatFromInt((v >> 16) & 255)) / 255,
            .g = @as(f32, @floatFromInt((v >> 8) & 255)) / 255,
            .b = @as(f32, @floatFromInt(v & 255)) / 255,
        };
    }
    pub fn alpha(c: Color, a: f32) Color {
        return .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a * a };
    }
    /// Straight mix in sRGB space (UI tints only).
    pub fn mix(a: Color, b: Color, t: f32) Color {
        return .{ .r = a.r + (b.r - a.r) * t, .g = a.g + (b.g - a.g) * t, .b = a.b + (b.b - a.b) * t, .a = a.a + (b.a - a.a) * t };
    }
    /// Premultiplied RGBA8 for the GPU.
    pub fn pack(c: Color) [4]u8 {
        const a = std.math.clamp(c.a, 0, 1);
        return .{ to8(c.r * a), to8(c.g * a), to8(c.b * a), to8(a) };
    }
    fn to8(v: f32) u8 {
        return @intFromFloat(@round(std.math.clamp(v, 0, 1) * 255));
    }
};

/// Ink colours are stored by meaning, not value, so a page written at night in white ink reads
/// as black ink in the paper mood (an idea from Saber).
///
/// Any other colour is its RGB value with bit 24 set ("#rrggbb" in files); it looks the same in
/// every theme.
pub const Ink = enum(u32) {
    ink,
    accent,
    red,
    orange,
    green,
    blue,
    purple,
    yellow,
    _,

    const custom_bit: u32 = 1 << 24;
    threadlocal var name_buf: [4][8]u8 = undefined;
    threadlocal var name_at: usize = 0;

    pub fn custom(v: [3]u8) Ink {
        return @fromBackingInt(custom_bit | @as(u32, v[0]) << 16 | @as(u32, v[1]) << 8 | v[2]);
    }
    /// The colour itself, when it is not one of the named ones.
    pub fn rgb(i: Ink) ?[3]u8 {
        const v = @backingInt(i);
        if (v & custom_bit == 0) return null;
        return .{ @truncate(v >> 16), @truncate(v >> 8), @truncate(v) };
    }
    /// Good until the fourth call after this one.
    pub fn name(i: Ink) []const u8 {
        const v = i.rgb() orelse return std.enums.tagName(Ink, i) orelse "ink";
        name_at = (name_at + 1) % name_buf.len;
        return std.fmt.bufPrint(&name_buf[name_at], "#{x:0>2}{x:0>2}{x:0>2}", .{ v[0], v[1], v[2] }) catch "ink";
    }
    pub fn parse(s: []const u8) Ink {
        if (s.len == 7 and s[0] == '#') {
            const v = std.fmt.parseInt(u24, s[1..], 16) catch return .ink;
            return @fromBackingInt(custom_bit | @as(u32, v));
        }
        return std.meta.stringToEnum(Ink, s) orelse .ink;
    }
};

pub const Theme = struct {
    crust: Color,
    mantle: Color,
    bg: Color,
    surface: Color,
    surface1: Color,
    surface2: Color,
    fg: Color,
    subtext: Color,
    dim: Color,
    accent: Color,
    accent2: Color,
    red: Color,
    green: Color,
    yellow: Color,
    blue: Color,
    magenta: Color,
    cyan: Color,
    paper: bool,

    /// The Noir night palette, used when the theme file is missing.
    pub const fallback: Theme = .{
        .crust = Color.hex("0a0a0a").?,
        .mantle = Color.hex("0e0e0e").?,
        .bg = Color.hex("141414").?,
        .surface = Color.hex("202020").?,
        .surface1 = Color.hex("303030").?,
        .surface2 = Color.hex("454545").?,
        .fg = Color.hex("e7e7ea").?,
        .subtext = Color.hex("b4b4bb").?,
        .dim = Color.hex("7c7c85").?,
        .accent = Color.hex("8ab0ff").?,
        .accent2 = Color.hex("8ab0ff").?,
        .red = Color.hex("f69a9d").?,
        .green = Color.hex("8aca8b").?,
        .yellow = Color.hex("d5b360").?,
        .blue = Color.hex("87bafd").?,
        .magenta = Color.hex("d7a0e3").?,
        .cyan = Color.hex("71c8cd").?,
        .paper = false,
    };

    /// A fixed light theme (paper), for when the desktop palette is not wanted.
    pub const light: Theme = .{
        .crust = Color.hex("c8c8cc").?,
        .mantle = Color.hex("f4f4f5").?,
        .bg = Color.hex("ffffff").?,
        .surface = Color.hex("f1f1f3").?,
        .surface1 = Color.hex("e4e4e7").?,
        .surface2 = Color.hex("d4d4d8").?,
        .fg = Color.hex("18181b").?,
        .subtext = Color.hex("52525b").?,
        .dim = Color.hex("8a8a93").?,
        .accent = Color.hex("1f4fbf").?,
        .accent2 = Color.hex("1f4fbf").?,
        .red = Color.hex("c0392b").?,
        .green = Color.hex("3f8f4f").?,
        .yellow = Color.hex("c79a1e").?,
        .blue = Color.hex("2f6fbf").?,
        .magenta = Color.hex("9a4fb0").?,
        .cyan = Color.hex("2a8f96").?,
        .paper = true,
    };

    /// True black and near-white text: the most contrast a screen has, and no light at all from
    /// the page on an OLED one.
    pub const oled: Theme = blk: {
        var t = fallback;
        t.crust = .{ .r = 0, .g = 0, .b = 0 };
        t.mantle = .{ .r = 0, .g = 0, .b = 0 };
        t.bg = .{ .r = 0, .g = 0, .b = 0 };
        t.surface = Color.hex("141416").?;
        t.surface1 = Color.hex("242428").?;
        t.surface2 = Color.hex("3a3a40").?;
        t.fg = Color.hex("f6f6f8").?;
        t.subtext = Color.hex("c4c4cc").?;
        t.dim = Color.hex("8a8a94").?;
        break :blk t;
    };

    pub fn ink(t: *const Theme, i: Ink) Color {
        return switch (i) {
            .ink => t.fg,
            .accent => if (t.accent2.r + t.accent2.g + t.accent2.b > 0.1) t.accent2 else t.accent,
            .red => t.red,
            .orange => t.yellow.mix(t.red, 0.45),
            .green => t.green,
            .blue => t.blue,
            .purple => t.magenta,
            .yellow => t.yellow,
            _ => if (i.rgb()) |v| .{ .r = @as(f32, @floatFromInt(v[0])) / 255, .g = @as(f32, @floatFromInt(v[1])) / 255, .b = @as(f32, @floatFromInt(v[2])) / 255 } else t.fg,
        };
    }

    /// Highlighter ink: on paper the ink hues are dark, so the marker uses a light tint of them,
    /// like a real highlighter on paper.
    pub fn marker(t: *const Theme, i: Ink) Color {
        const col = t.ink(i);
        if (t.paper) return col.mix(.{ .r = 1, .g = 0.97, .b = 0.6 }, if (i == .yellow) 0.55 else 0.4).alpha(0.6);
        return col.alpha(0.34);
    }

    /// Text selection and highlight marks.
    pub fn selection(t: *const Theme) Color {
        return t.blue.alpha(if (t.paper) 0.28 else 0.32);
    }
    pub fn highlight(t: *const Theme) Color {
        return t.yellow.alpha(if (t.paper) 0.42 else 0.30);
    }
};

pub fn path(buf: []u8) []const u8 {
    const home = sys.getenv("HOME") orelse "/tmp";
    return std.fmt.bufPrint(buf, "{s}/.cache/theme/palette.json", .{home}) catch "";
}

pub fn dirPath(buf: []u8) []const u8 {
    const home = sys.getenv("HOME") orelse "/tmp";
    return std.fmt.bufPrint(buf, "{s}/.cache/theme", .{home}) catch "";
}

/// Reads the palette; any missing key keeps its fallback value.
pub fn load(gpa: std.mem.Allocator) Theme {
    var buf: [1024]u8 = undefined;
    const data = sys.readFile(gpa, path(&buf), 1 << 20) catch return Theme.fallback;
    defer gpa.free(data);
    return parse(gpa, data);
}

pub fn parse(gpa: std.mem.Allocator, data: []const u8) Theme {
    var t = Theme.fallback;
    const parsed = std.json.parseFromSlice(std.json.Value, gpa, data, .{}) catch return t;
    defer parsed.deinit();
    if (parsed.value != .object) return t;
    const obj = parsed.value.object;
    const info = @typeInfo(Theme).@"struct";
    inline for (info.field_names, info.field_types) |name, ty| {
        if (ty == Color) {
            if (obj.get(name)) |v| {
                if (v == .string) {
                    if (Color.hex(v.string)) |col| @field(t, name) = col;
                }
            }
        }
    }
    if (obj.get("mode")) |m| {
        if (m == .string) t.paper = std.mem.eql(u8, m.string, "paper");
    }
    return t;
}

test "parse palette" {
    const t = parse(std.testing.allocator, "{\"bg\":\"#ffffff\",\"mode\":\"paper\"}");
    try std.testing.expect(t.paper);
    try std.testing.expectEqual(@as(f32, 1), t.bg.r);
    try std.testing.expectEqual(Theme.fallback.fg.r, t.fg.r);
}
