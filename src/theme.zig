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
pub const Ink = enum(u8) {
    ink,
    accent,
    red,
    orange,
    green,
    blue,
    purple,
    yellow,

    pub fn name(i: Ink) []const u8 {
        return @tagName(i);
    }
    pub fn parse(s: []const u8) Ink {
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
        .fg = Color.hex("e9dee1").?,
        .subtext = Color.hex("c7babd").?,
        .dim = Color.hex("948488").?,
        .accent = Color.hex("bebebe").?,
        .accent2 = Color.hex("f19e9a").?,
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
        .crust = Color.hex("c9c4bb").?,
        .mantle = Color.hex("efebe4").?,
        .bg = Color.hex("fbf9f5").?,
        .surface = Color.hex("f0ece5").?,
        .surface1 = Color.hex("e2ddd4").?,
        .surface2 = Color.hex("cfc9be").?,
        .fg = Color.hex("2a2624").?,
        .subtext = Color.hex("5c5550").?,
        .dim = Color.hex("8f8780").?,
        .accent = Color.hex("3d5a80").?,
        .accent2 = Color.hex("b5523b").?,
        .red = Color.hex("c0392b").?,
        .green = Color.hex("3f8f4f").?,
        .yellow = Color.hex("c79a1e").?,
        .blue = Color.hex("2f6fbf").?,
        .magenta = Color.hex("9a4fb0").?,
        .cyan = Color.hex("2a8f96").?,
        .paper = true,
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
        };
    }

    /// Highlighter ink: on paper the ink hues are dark, so the marker uses a light tint of them,
    /// like a real highlighter on cream paper.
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
