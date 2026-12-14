//! The export sheet: a note as PDF, PNG pictures, Markdown or Xournal++, with the paper, the
//! margins, the pages, the name and the folder to your choice. A file that is already there is
//! never replaced: the new one gets a number.
const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const sys = app.sys;
const Rect = app.Rect;
const Field = app.Field;
const pdf_mod = app.pdf_mod;

pub const Format = enum { pdf, png, markdown, xournal };
const Size = enum { a4, a5, letter, legal };
const Margins = enum { none, narrow, normal, wide };
const Detail = enum { screen, print };
const Box = enum { range, name, dir };

pub const State = struct {
    format: Format = .pdf,
    size: Size = .a4,
    turned: bool = false,
    margins: Margins = .normal,
    detail: Detail = .screen,
    open_after: bool = true,
    range: Field = .{},
    name: Field = .{},
    dir: Field = .{},
    focus: ?Box = null,
};

pub fn deinitExport(a: *App) void {
    for ([_]*Field{ &a.xp.range, &a.xp.name, &a.xp.dir }) |f| f.text.deinit(a.gpa);
}

fn field(a: *App, b: Box) *Field {
    return switch (b) {
        .range => &a.xp.range,
        .name => &a.xp.name,
        .dir => &a.xp.dir,
    };
}

pub fn openExport(a: *App) void {
    if (a.note == null) return;
    const x = &a.xp;
    x.focus = null;
    x.range.clear();
    x.name.clear();
    x.name.insert(a.gpa, if (a.d.title().len > 0) a.d.title()[0..@min(a.d.title().len, 120)] else "note");
    if (x.dir.text.items.len == 0) {
        var b: [1024]u8 = undefined;
        const d = App.pdfDir(&b);
        const home = sys.getenv("HOME") orelse "";
        if (home.len > 0 and std.mem.startsWith(u8, d, home)) {
            x.dir.insert(a.gpa, "~");
            x.dir.insert(a.gpa, d[home.len..]);
        } else x.dir.insert(a.gpa, d);
    }
    a.openPanel(.export_note);
}

fn paper(x: *const State) Paper {
    const s: [2]f64 = switch (x.size) {
        .a4 => .{ 595.28, 841.89 },
        .a5 => .{ 419.53, 595.28 },
        .letter => .{ 612, 792 },
        .legal => .{ 612, 1008 },
    };
    return .{
        .w = if (x.turned) s[1] else s[0],
        .h = if (x.turned) s[0] else s[1],
        .margin = switch (x.margins) {
            .none => 0,
            .narrow => 28,
            .normal => 54,
            .wide => 90,
        },
        .range = x.range.text.items,
    };
}

/// "name.ext" in `dir`, or "name 2.ext" when that is taken.
fn freePath(buf: []u8, dir: []const u8, name: []const u8, ext: []const u8) ?[:0]const u8 {
    var n: u32 = 1;
    while (n < 1000) : (n += 1) {
        const p = (if (n == 1) std.fmt.bufPrintSentinel(buf, "{s}/{s}{s}", .{ dir, name, ext }, 0) else std.fmt.bufPrintSentinel(buf, "{s}/{s} {d}{s}", .{ dir, name, n, ext }, 0)) catch return null;
        if (!sys.exists(p) and !sys.isDir(p)) return p;
    }
    return null;
}

/// The name as typed, without what a file name cannot hold.
fn safeName(buf: []u8, s: []const u8) []const u8 {
    var n: usize = 0;
    for (std.mem.trim(u8, s, " ./")) |ch| {
        if (n == buf.len) break;
        buf[n] = if (ch < 0x20 or ch == '/') '-' else ch;
        n += 1;
    }
    while (n > 0 and !std.unicode.utf8ValidateSlice(buf[0..n])) n -= 1;
    return if (n == 0) "note" else buf[0..n];
}

pub fn runExport(a: *App) void {
    const x = &a.xp;
    const ni = a.note orelse return;
    a.saveNow();
    var db: [2048]u8 = undefined;
    const typed = std.mem.trim(u8, x.dir.text.items, " ");
    const dir = blk: {
        if (typed.len > 0 and typed[0] == '~') break :blk std.fmt.bufPrint(&db, "{s}{s}", .{ sys.getenv("HOME") orelse "", typed[1..] }) catch return;
        if (typed.len > 0 and typed[0] == '/') break :blk std.fmt.bufPrint(&db, "{s}", .{typed}) catch return;
        return a.say("The folder must start with / or ~");
    };
    sys.makePath(dir) catch return a.say("Cannot make that folder");
    var nb: [160]u8 = undefined;
    const name = safeName(&nb, x.name.text.items);
    var pb: [2400]u8 = undefined;
    var done: ?[]const u8 = null;
    switch (x.format) {
        .pdf => {
            const p = freePath(&pb, dir, name, ".pdf") orelse return;
            a.exportPdfTo(p, paper(x));
            if (sys.exists(p)) done = p;
        },
        .png => done = pictures(a, dir, name, &pb),
        .markdown => done = text(a, ni, dir, name, &pb),
        .xournal => {
            const p = freePath(&pb, dir, name, ".xopp") orelse return;
            a.exportXoppTo(p);
            if (sys.exists(p)) done = p;
        },
    }
    const p = done orelse return;
    a.closePanel();
    var mb: [2500]u8 = undefined;
    a.say(std.fmt.bufPrint(&mb, "Saved {s} in {s}", .{ std.fs.path.basename(p), typed }) catch "Saved");
    if (x.open_after and sys.getenv("LEKHA_DIR") == null) {
        var qb: [2600]u8 = undefined;
        var cb: [2700]u8 = undefined;
        const cmd = std.fmt.bufPrintSentinel(&cb, "xdg-open {s} >/dev/null 2>&1 &", .{App.shellQuote(p, &qb)}, 0) catch return;
        _ = c.system(cmd.ptr);
    }
}

/// One PNG a page, drawn from the PDF so both look the same. Returns the first file.
fn pictures(a: *App, dir: []const u8, name: []const u8, pb: []u8) ?[]const u8 {
    if (!pdf_mod.available()) {
        a.say("PNG export needs PDFium (tools/get-pdfium.sh)");
        return null;
    }
    var tb: [1200]u8 = undefined;
    const tmp = std.fmt.bufPrintSentinel(&tb, "{s}/.lekha-{x}.pdf", .{ dir, sys.newId() }, 0) catch return null;
    defer sys.removeFile(tmp) catch {};
    const pp = paper(&a.xp);
    a.exportPdfTo(tmp, pp);
    const inf = pdf_mod.info(tmp) catch {
        a.say("No pages to export");
        return null;
    };
    defer pdf_mod.freeAspects(inf.aspects);
    const dpi: f64 = if (a.xp.detail == .screen) 150 else 300;
    var first: ?[]const u8 = null;
    for (inf.aspects, 0..) |_, i| {
        const w: u32 = @intFromFloat(@round(pp.w / 72 * dpi));
        const h: u32 = @intFromFloat(@round(pp.h / 72 * dpi));
        const px = pdf_mod.render(tmp, @intCast(i), w, h, .{}) catch {
            a.say("A page could not be drawn");
            return null;
        };
        defer pdf_mod.freePixels(px);
        var lb: [220]u8 = undefined;
        const nm = if (inf.aspects.len == 1) name else std.fmt.bufPrint(&lb, "{s} page {d}", .{ name, i + 1 }) catch return null;
        var qb: [2400]u8 = undefined;
        const p = freePath(if (first == null) pb else &qb, dir, nm, ".png") orelse return null;
        var img: c.png_image = std.mem.zeroes(c.png_image);
        img.version = c.PNG_IMAGE_VERSION;
        img.width = w;
        img.height = h;
        img.format = c.PNG_FORMAT_RGBA;
        if (c.png_image_write_to_file(&img, p.ptr, 0, px.ptr, 0, null) == 0) {
            a.say("Cannot write the PNG file");
            return null;
        }
        if (first == null) first = p;
    }
    return first;
}

/// Markdown; with pictures or PDFs, a folder that holds them too.
fn text(a: *App, ni: usize, dir: []const u8, name: []const u8, pb: []u8) ?[]const u8 {
    const md = a.markdown() catch return null;
    defer a.gpa.free(md);
    var files = false;
    for (a.d.blocks.items) |b| if (b.attrs.kind == .image) {
        files = true;
    };
    var fb: [2300]u8 = undefined;
    const into: []const u8 = if (files) freePath(&fb, dir, name, "") orelse return null else dir;
    sys.makePath(into) catch |e| {
        a.ioFail("make the folder", e);
        return null;
    };
    const p = freePath(pb, into, name, ".md") orelse return null;
    sys.writeAtomic(p, md) catch |e| {
        a.ioFail("write the Markdown file", e);
        return null;
    };
    var seen: u64 = 0;
    if (files) for (a.d.blocks.items) |b| {
        if (b.attrs.kind != .image or b.attrs.media == seen) continue;
        seen = b.attrs.media;
        var ab: [4096]u8 = undefined;
        var bb: [4096]u8 = undefined;
        const ext = if (b.attrs.page > 0) "pdf" else "png";
        const from = std.fmt.bufPrint(&ab, "{s}/{x:0>16}.{s}", .{ a.st.notes.items[ni].dir, b.attrs.media, ext }) catch continue;
        const to = std.fmt.bufPrint(&bb, "{s}/{x:0>16}.{s}", .{ into, b.attrs.media, ext }) catch continue;
        const data = sys.readFile(a.gpa, from, 1 << 30) catch |e| {
            a.ioFail("copy a picture", e);
            continue;
        };
        defer a.gpa.free(data);
        sys.writeAtomic(to, data) catch |e| a.ioFail("copy a picture", e);
    };
    return p;
}

// ------------------------------------------------------------ the sheet

pub fn exportSet(a: *App, row: u8, v: u8) void {
    const x = &a.xp;
    x.focus = null;
    switch (row) {
        0 => x.format = @fromBackingInt(@intCast(v)),
        1 => x.size = @fromBackingInt(@intCast(v)),
        2 => x.turned = v == 1,
        3 => x.margins = @fromBackingInt(@intCast(v)),
        4 => x.detail = @fromBackingInt(@intCast(v)),
        else => x.open_after = v == 0,
    }
    a.needs_frame = true;
}

pub fn exportFocus(a: *App, i: u8) void {
    a.xp.focus = @fromBackingInt(@intCast(i));
    const f = field(a, a.xp.focus.?);
    f.caret = f.text.items.len;
    a.needs_frame = true;
}

/// A key while the sheet is open. Escape is the panel's.
pub fn exportKey(a: *App, sym: u32, utf8: []const u8, m: app.Mods) void {
    if (sym == c.XKB_KEY_Return or sym == c.XKB_KEY_KP_Enter) return runExport(a);
    if (sym == c.XKB_KEY_Tab) return exportFocus(a, if (a.xp.focus) |f| (@backingInt(f) + 1) % 3 else 0);
    const f = field(a, a.xp.focus orelse return);
    if (m.ctrl and (sym == c.XKB_KEY_a or sym == c.XKB_KEY_u or sym == c.XKB_KEY_BackSpace)) return f.clear();
    if (m.ctrl or m.alt) return;
    if (sym == c.XKB_KEY_BackSpace) f.backspace() else if (utf8.len > 0 and utf8[0] >= 0x20 and utf8[0] != 0x7f and f.text.items.len < 900) f.insert(a.gpa, utf8);
}

pub fn drawExportBody(a: *App, bd: Rect) f32 {
    const x = &a.xp;
    const y0 = bd.y + a.u(10) - a.panel_scroll;
    var y = y0;
    const own = a.cfg.canvas == .pages;
    segments(a, bd, &y, 0, "Format", &.{ "PDF", "PNG", "Markdown", "Xournal++" }, @backingInt(x.format));
    const on_paper = x.format == .pdf or x.format == .png;
    if (on_paper) {
        segments(a, bd, &y, 1, "Paper", &.{ "A4", "A5", "Letter", "Legal" }, @backingInt(x.size));
        segments(a, bd, &y, 2, "Direction", &.{ "Portrait", "Landscape" }, @intFromBool(x.turned));
        if (!own) segments(a, bd, &y, 3, "Margins", &.{ "None", "Narrow", "Normal", "Wide" }, @backingInt(x.margins));
        if (x.format == .png) segments(a, bd, &y, 4, "Detail", &.{ "Screen, 150 dpi", "Print, 300 dpi" }, @backingInt(x.detail));
        box(a, bd, &y, .range, "Pages", "All, or a list: 1-3, 5");
    }
    box(a, bd, &y, .name, "Name", "note");
    box(a, bd, &y, .dir, "Folder", "~/Documents");
    segments(a, bd, &y, 5, "Open it afterwards", &.{ "Yes", "No" }, if (x.open_after) 0 else 1);
    const note = switch (x.format) {
        .pdf => "Text stays text and ink stays sharp at any size.",
        .png => "One picture for each page.",
        .markdown => "Text only: ink is left out. Pictures go in a folder with the text.",
        .xournal => "Ink keeps its layers; text comes along without its styles.",
    };
    _ = a.text(note, bd.x + a.u(22), y + a.u(20), a.fonts.fileForWeight(.sans, .regular), a.u(10.5), a.th.dim, bd.w - a.u(44));
    return y + a.u(34) - y0;
}

fn rowLabel(a: *App, bd: Rect, y: f32, title: []const u8) void {
    _ = a.text(title, bd.x + a.u(22), y + a.u(25), a.fonts.fileForWeight(.sans, .medium), a.u(12.5), a.th.fg, a.u(150));
}

fn segments(a: *App, bd: Rect, y: *f32, row: u8, title: []const u8, names: []const []const u8, on: usize) void {
    rowLabel(a, bd, y.*, title);
    const f = a.fonts.fileForWeight(.sans, .regular);
    const fs = a.u(11.5);
    var tw: f32 = 0;
    for (names) |n| tw += a.textW(n, f, fs) + a.u(22);
    const seg: Rect = .{ .x = bd.x + bd.w - a.u(26) - tw, .y = y.* + a.u(8), .w = tw + a.u(4), .h = a.u(26) };
    a.r.rectR(seg, a.th.surface1, a.u(8));
    var sx = seg.x + a.u(2);
    for (names, 0..) |n, i| {
        const w = a.textW(n, f, fs) + a.u(22);
        const cell: Rect = .{ .x = sx, .y = seg.y + a.u(2), .w = w, .h = seg.h - a.u(4) };
        if (i == on) a.r.rectR(cell, a.th.surface2, a.u(6)) else if (a.hover(cell)) a.r.rectR(cell, a.th.surface2.alpha(0.45), a.u(6));
        _ = a.text(n, cell.x + a.u(11), cell.y + cell.h / 2 + fs * 0.36, f, fs, if (i == on) a.th.fg else a.th.subtext, null);
        a.panelHit(cell, .{ .xp = .{ row, @intCast(i) } });
        sx += w;
    }
    y.* += a.u(42);
}

fn box(a: *App, bd: Rect, y: *f32, b: Box, title: []const u8, hint: []const u8) void {
    rowLabel(a, bd, y.*, title);
    const on = a.xp.focus == b;
    const rc: Rect = .{ .x = bd.x + a.u(190), .y = y.* + a.u(7), .w = bd.w - a.u(212), .h = a.u(28) };
    a.r.border(rc, a.th.bg, if (on) a.th.ink(.accent).alpha(0.8) else a.th.surface1, if (on) 1.5 else 1, a.u(7));
    const f = a.fonts.fileForWeight(.sans, .regular);
    const fs = a.u(11.5);
    const s = field(a, b).text.items;
    const base = rc.y + rc.h / 2 + fs * 0.36;
    const inner = rc.w - a.u(20);
    // a long path shows its end
    const w = a.textW(s, f, fs);
    const shift = @max(0, w - inner);
    a.r.clip(.{ .x = rc.x + a.u(8), .y = @max(rc.y, bd.y), .w = rc.w - a.u(16), .h = @max(0, @min(rc.y + rc.h, bd.y + bd.h) - @max(rc.y, bd.y)) });
    if (s.len == 0) _ = a.text(hint, rc.x + a.u(10), base, f, fs, a.th.dim, null) else _ = a.text(s, rc.x + a.u(10) - shift, base, f, fs, a.th.fg, null);
    if (on) a.r.rect(rc.x + a.u(10) + w - shift, rc.y + a.u(6), 1.5, rc.h - a.u(12), a.th.ink(.accent), 0);
    a.r.clip(bd);
    a.panelHit(rc, .{ .xp_field = @backingInt(b) });
    y.* += a.u(42);
}

/// Paper size and margin in points (1/72 inch), and the pages wanted ("1-3, 5"; empty: all).
pub const Paper = struct {
    w: f64 = 595.28,
    h: f64 = 841.89,
    margin: f64 = 54,
    range: []const u8 = "",
};

/// Page `no` (from 1) is in a list such as "1-3, 5" or "4-". Parts that are not numbers count
/// for nothing.
pub fn inRange(list: []const u8, no: usize) bool {
    if (std.mem.trim(u8, list, " ,").len == 0) return true;
    var it = std.mem.tokenizeAny(u8, list, ", ");
    while (it.next()) |part| {
        const dash = std.mem.indexOfScalar(u8, part, '-') orelse {
            if ((std.fmt.parseInt(usize, part, 10) catch continue) == no) return true;
            continue;
        };
        const from = if (dash == 0) 1 else std.fmt.parseInt(usize, part[0..dash], 10) catch continue;
        const to = if (dash + 1 == part.len) std.math.maxInt(usize) else std.fmt.parseInt(usize, part[dash + 1 ..], 10) catch continue;
        if (no >= from and no <= to) return true;
    }
    return false;
}

test "page ranges" {
    try std.testing.expect(inRange("", 7));
    try std.testing.expect(inRange("1-3, 5", 2));
    try std.testing.expect(inRange("1-3, 5", 5));
    try std.testing.expect(!inRange("1-3, 5", 4));
    try std.testing.expect(inRange("4-", 90));
    try std.testing.expect(inRange("-2", 1));
    try std.testing.expect(!inRange("x", 1));
}
