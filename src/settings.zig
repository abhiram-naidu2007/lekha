//! The user's settings: a few lines of "name = value" in ~/.config/lekha/settings.conf.
//! Unknown names and bad values are ignored, so an old or hand-edited file never breaks start.
const std = @import("std");
const sys = @import("sys.zig");

pub const Theme = enum { desktop, light, dark, oled };
pub const Level = enum { light, normal, strong };
pub const Feel = enum { soft, normal, firm };
pub const Width = enum { narrow, wide };
pub const Canvas = enum { continuous, pages, infinite };
pub const Paper = enum { plain, lines, dots, grid, iso_dots, iso_grid };
pub const Sort = enum { edited, created, title };

pub const Settings = struct {
    /// colours: the desktop palette (follows the wallpaper), or a fixed light or dark one
    theme: Theme = .desktop,
    /// the text column: 640 or 860 points at most
    page: Width = .narrow,
    /// show the notes list when lekha starts
    sidebar: bool = true,
    /// the page under the writing: plain, ruled lines, a dot grid or squares
    paper: Paper = .plain,
    canvas: Canvas = .continuous,
    /// separate pages in rows of two
    two_page: bool = false,
    /// how much the pen's line is smoothed (light keeps every wobble, strong irons them out)
    smoothing: Level = .normal,
    /// how hard you press for a thick line: soft gives width early, firm needs a hard press
    pressure: Feel = .normal,
    /// the eraser takes whole strokes (on) or only what it touches (off)
    erase_whole: bool = true,
    /// scribble over ink or words to delete; a line through words strikes them through
    gestures: bool = true,
    /// hold the pen still at the end of a stroke to snap it to a shape
    snap: bool = true,
    /// a ring under the hovering pen shows its size and colour
    hover: bool = true,
    /// swap the pen's two barrel buttons
    swap_buttons: bool = false,
    /// on a touch screen a finger draws with the pen tool (off: it scrolls, only the pen draws)
    finger_draws: bool = false,
    /// keep every change on the note's tape (replay, restore any moment)
    tape: bool = true,
    spell: bool = true,
    /// after a pause in writing, offer the handwriting as text in a chip above it
    ink_chip: bool = true,
    sort: Sort = .edited,
    /// PDF pages in the theme's colours (pictures keep theirs), or as the file has them
    pdf_theme: bool = false,
    /// text uses the red, green and blue subpixels of an LCD panel: three times the detail across
    sharp_text: bool = true,

    pub fn path(buf: []u8) []const u8 {
        if (sys.getenv("LEKHA_CONFIG")) |p| return std.fmt.bufPrint(buf, "{s}", .{p}) catch "";
        // a notes folder of its own (tests, trials) keeps its own settings
        if (sys.getenv("LEKHA_DIR")) |d| return std.fmt.bufPrint(buf, "{s}/.settings.conf", .{d}) catch "";
        if (sys.getenv("XDG_CONFIG_HOME")) |x| if (x.len > 0) return std.fmt.bufPrint(buf, "{s}/lekha/settings.conf", .{x}) catch "";
        const home = sys.getenv("HOME") orelse "/tmp";
        return std.fmt.bufPrint(buf, "{s}/.config/lekha/settings.conf", .{home}) catch "";
    }

    pub fn load(gpa: std.mem.Allocator) Settings {
        var buf: [1024]u8 = undefined;
        const data = sys.readFile(gpa, path(&buf), 64 << 10) catch return .{};
        defer gpa.free(data);
        return parse(data);
    }

    pub fn parse(data: []const u8) Settings {
        var s: Settings = .{};
        var lines = std.mem.splitScalar(u8, data, '\n');
        while (lines.next()) |raw| {
            const ln = std.mem.trim(u8, raw, " \t\r");
            if (ln.len == 0 or ln[0] == '#') continue;
            const eq = std.mem.indexOfScalar(u8, ln, '=') orelse continue;
            const name = std.mem.trim(u8, ln[0..eq], " \t");
            const val = std.mem.trim(u8, ln[eq + 1 ..], " \t");
            inline for (@typeInfo(Settings).@"struct".field_names) |f| {
                if (std.mem.eql(u8, name, f)) {
                    const T = @FieldType(Settings, f);
                    if (T == bool) {
                        if (std.mem.eql(u8, val, "true") or std.mem.eql(u8, val, "on")) @field(s, f) = true;
                        if (std.mem.eql(u8, val, "false") or std.mem.eql(u8, val, "off")) @field(s, f) = false;
                    } else {
                        if (std.meta.stringToEnum(T, val)) |e| @field(s, f) = e;
                    }
                }
            }
        }
        return s;
    }

    pub fn write(s: Settings, out: []u8) []const u8 {
        var w: std.Io.Writer = .fixed(out);
        w.writeAll("# lekha settings (the Settings panel writes this file)\n") catch {};
        inline for (@typeInfo(Settings).@"struct".field_names) |f| {
            const v = @field(s, f);
            const text = if (@TypeOf(v) == bool) (if (v) "true" else "false") else @tagName(v);
            w.print("{s} = {s}\n", .{ f, text }) catch {};
        }
        return w.buffered();
    }

    pub fn save(s: Settings) void {
        var pb: [1024]u8 = undefined;
        const p = path(&pb);
        if (std.fs.path.dirname(p)) |dir| sys.makePath(dir) catch {};
        var buf: [2048]u8 = undefined;
        sys.writeAtomic(p, s.write(&buf)) catch |e| std.log.warn("could not save settings to {s}: {s}", .{ p, @errorName(e) });
    }

    /// 1-euro filter settings for the pen: (cutoff at rest in Hz, speed factor).
    pub fn smoothingParams(s: Settings) [2]f32 {
        return switch (s.smoothing) {
            .light => .{ 6.0, 0.05 },
            .normal => .{ 3.0, 0.03 },
            .strong => .{ 1.4, 0.015 },
        };
    }

    /// Exponent of the pressure curve (below 1 thickens early).
    pub fn pressureGamma(s: Settings) f32 {
        return switch (s.pressure) {
            .soft => 0.5,
            .normal => 0.75,
            .firm => 1.15,
        };
    }
};

test "settings round trip and tolerance" {
    var s: Settings = .{};
    s.theme = .light;
    s.gestures = false;
    s.smoothing = .strong;
    var buf: [2048]u8 = undefined;
    const text = s.write(&buf);
    const back = Settings.parse(text);
    try std.testing.expectEqual(Theme.light, back.theme);
    try std.testing.expectEqual(false, back.gestures);
    try std.testing.expectEqual(Level.strong, back.smoothing);
    const odd = Settings.parse("theme = purple\nnope = 1\ngestures=off\n");
    try std.testing.expectEqual(Theme.desktop, odd.theme);
    try std.testing.expectEqual(false, odd.gestures);
}
