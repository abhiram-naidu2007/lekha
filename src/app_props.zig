//! Note properties: dates, counts, size, links and where the note is kept.
const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const sys = app.sys;
const Rect = app.Rect;

/// Words and characters (UTF-8 code points, without line ends) of `s`.
pub fn countText(s: []const u8) [2]usize {
    var words: usize = 0;
    var chars: usize = 0;
    var in = false;
    for (s) |ch| {
        if (ch & 0xC0 != 0x80 and ch != '\n' and ch != '\t') chars += 1;
        const sp = ch == ' ' or ch == '\n' or ch == '\t';
        if (!sp and !in) words += 1;
        in = !sp;
    }
    return .{ words, chars };
}

fn dateText(buf: []u8, ms: i64) []const u8 {
    if (ms <= 0) return "unknown";
    var t: c.time_t = @intCast(@divTrunc(ms, 1000));
    var tm: c.struct_tm = undefined;
    if (c.localtime_r(&t, &tm) == null) return "unknown";
    return buf[0..c.strftime(buf.ptr, buf.len, "%A %d %B %Y, %H:%M", &tm)];
}

fn bytesText(buf: []u8, n: u64) []const u8 {
    const f: f64 = @floatFromInt(n);
    return (if (n < 1024) std.fmt.bufPrint(buf, "{d} bytes", .{n}) else if (n < 1 << 20) std.fmt.bufPrint(buf, "{d:.1} KB", .{f / 1024}) else std.fmt.bufPrint(buf, "{d:.1} MB", .{f / (1 << 20)})) catch "";
}

pub fn openProps(a: *App) void {
    const ni = a.note orelse return;
    a.saveNow();
    // the folder is measured once, not on every frame
    a.props_size = 0;
    if (sys.listDir(a.gpa, a.st.notes.items[ni].dir)) |es| {
        defer sys.freeEntries(a.gpa, es);
        for (es) |e| {
            var pb: [4096]u8 = undefined;
            const p = std.fmt.bufPrint(&pb, "{s}/{s}", .{ a.st.notes.items[ni].dir, e.name }) catch continue;
            if (!e.dir) if (sys.stamp(p)) |st| {
                a.props_size += st.size;
            };
        }
    } else |_| {}
    a.openPanel(.properties);
}

pub fn copyPath(a: *App) void {
    const ni = a.note orelse return;
    const s = a.gpa.dupe(u8, a.st.notes.items[ni].dir) catch return;
    if (a.clipboard_out) |old| a.gpa.free(old);
    a.clipboard_out = s;
    a.say("Path copied");
}

pub fn showInFiles(a: *App) void {
    const ni = a.note orelse return;
    if (sys.getenv("LEKHA_DIR") != null) return;
    var qb: [4200]u8 = undefined;
    var cb: [4300]u8 = undefined;
    const cmd = std.fmt.bufPrintSentinel(&cb, "xdg-open {s} >/dev/null 2>&1 &", .{App.shellQuote(a.st.notes.items[ni].dir, &qb)}, 0) catch return;
    _ = c.system(cmd.ptr);
}

pub fn drawPropsBody(a: *App, bd: Rect) f32 {
    const ni = a.note orelse return 0;
    const m = &a.st.notes.items[ni];
    const y0 = bd.y + a.u(12) - a.panel_scroll;
    var y = y0;
    var words: usize = 0;
    var chars: usize = 0;
    var pics: usize = 0;
    var pages: usize = 0;
    var done: usize = 0;
    var tasks: usize = 0;
    for (a.d.blocks.items) |*b| switch (b.attrs.kind) {
        .image => if (b.attrs.page > 0) {
            pages += 1;
        } else {
            pics += 1;
        },
        else => {
            if (b.attrs.kind == .check) {
                tasks += 1;
                if (b.attrs.checked) done += 1;
            }
            const n = countText(b.text.items);
            words += n[0];
            chars += n[1];
        },
    };
    for (a.d.boxes.items) |bx| {
        const n = countText(bx.text);
        words += n[0];
        chars += n[1];
    }
    var b1: [200]u8 = undefined;
    const p = std.fmt.bufPrint;
    line(a, bd, &y, "Title", if (a.d.title().len > 0) a.d.title() else "No title");
    line(a, bd, &y, "Folder", if (m.folder.len > 0) m.folder else "All Notes");
    line(a, bd, &y, "Created", dateText(&b1, m.created));
    line(a, bd, &y, "Changed", dateText(&b1, m.modified));
    line(a, bd, &y, "Words", p(&b1, "{d}, about {d} min to read", .{ words, (words + 199) / 200 }) catch "");
    line(a, bd, &y, "Characters", p(&b1, "{d}", .{chars}) catch "");
    line(a, bd, &y, "Pen strokes", p(&b1, "{d} in {d} layer{s}", .{ a.d.strokes.items.len, @max(1, a.d.layerCount()), if (a.d.layerCount() > 1) "s" else "" }) catch "");
    if (pics > 0) line(a, bd, &y, "Pictures", p(&b1, "{d}", .{pics}) catch "");
    if (pages > 0) line(a, bd, &y, "PDF pages", p(&b1, "{d}", .{pages}) catch "");
    if (a.d.recordings.items.len > 0) line(a, bd, &y, "Recordings", p(&b1, "{d}", .{a.d.recordings.items.len}) catch "");
    if (tasks > 0) line(a, bd, &y, "Tasks", p(&b1, "{d} of {d} done", .{ done, tasks }) catch "");
    line(a, bd, &y, "Links", p(&b1, "{d} to other notes, {d} from other notes", .{ std.mem.count(u8, m.links, "\n"), a.backlinks.items.len }) catch "");
    var tb: [200]u8 = undefined;
    var tn: usize = 0;
    for (std.mem.trim(u8, m.tags, "\n")) |ch| if (tn < tb.len) {
        tb[tn] = if (ch == '\n') ' ' else ch;
        tn += 1;
    };
    while (tn > 0 and !std.unicode.utf8ValidateSlice(tb[0..tn])) tn -= 1;
    if (tn > 0) line(a, bd, &y, "Tags", tb[0..tn]);
    line(a, bd, &y, "Size on disk", bytesText(&b1, a.props_size));
    line(a, bd, &y, "Locked", if (a.d.locked) "Yes, read only (not encrypted)" else "No");
    line(a, bd, &y, "Kept in", m.dir);
    return y - y0 + a.u(12);
}

fn line(a: *App, bd: Rect, y: *f32, name: []const u8, value: []const u8) void {
    const base = y.* + a.u(21);
    _ = a.text(name, bd.x + a.u(22), base, a.fonts.fileForWeight(.sans, .regular), a.u(12), a.th.dim, a.u(130));
    _ = a.text(value, bd.x + a.u(160), base, a.fonts.fileForWeight(.sans, .medium), a.u(12), a.th.fg, bd.w - a.u(182));
    y.* += a.u(33);
}

test "words and characters" {
    try std.testing.expectEqual([2]usize{ 3, 12 }, countText("h\u{e9}llo a\nworld"));
    try std.testing.expectEqual([2]usize{ 0, 0 }, countText(""));
}
