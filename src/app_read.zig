//! Reading: a note with a PDF or a book, read with single keys (the ones zathura and vim use),
//! without a caret to disturb it. Also what highlights need: the bar over chosen PDF text, and the
//! list of everything highlighted. The place, the marks and whether a note is being read stay in
//! its folder, in ".view".
const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const sys = app.sys;
const doc = app.doc;
const theme = app.theme;
const pdf_mod = app.pdf_mod;
const font = app.font;
const fuzzy = app.fuzzy;
const Mods = app.Mods;
const Rect = app.Rect;
const epub = @import("epub.zig");

/// A place in a note that survives zoom and edits: a block, and how far down it.
pub const Place = struct { block: u64, part: f32 };

pub const Hint = struct { rc: Rect, page_x: f32, page_y: f32, label: [2]u8 };

pub const Highlight = struct { text: []u8, block: u32, part: f32, page: u32, ink: theme.Ink };

pub const State = struct {
    on: bool = false,
    /// the notes list was showing before
    sidebar: bool = false,
    /// waiting for the rest of a key sequence: g, m or '
    pending: u8 = 0,
    count: u32 = 0,
    marks: [26]?Place = @splat(null),
    /// where the last jump started ('' goes back)
    before: ?Place = null,
    /// to show once the note is laid out
    goto: ?Place = null,
    hints: std.ArrayList(Hint) = .empty,
    typed: u8 = 0,
    highlights: std.ArrayList(Highlight) = .empty,

    pub fn deinit(s: *State, gpa: std.mem.Allocator) void {
        s.hints.deinit(gpa);
        clearHighlights(s, gpa);
        s.highlights.deinit(gpa);
    }
};

fn clearHighlights(s: *State, gpa: std.mem.Allocator) void {
    for (s.highlights.items) |h| gpa.free(h.text);
    s.highlights.clearRetainingCapacity();
}

pub fn hasPdf(a: *const App) bool {
    for (a.d.blocks.items) |b| if (b.attrs.kind == .image and b.attrs.page > 0) return true;
    return false;
}

// ------------------------------------------------------------ on and off

pub fn toggleRead(a: *App) void {
    if (a.read.on) return a.leaveRead();
    if (a.note == null) return;
    a.startRead();
    a.say("Reading: j k d u move · f links · 1-5 highlight · Tab contents · ? all keys · i to edit");
}

pub fn startRead(a: *App) void {
    if (a.read.on) return;
    if (a.graph_on) a.closeGraph();
    a.exitReplay(false);
    a.setTool(.text);
    a.read.on = true;
    a.read.pending = 0;
    a.read.count = 0;
    a.read.sidebar = a.sidebar;
    a.sidebar = false;
    a.search_focus = false;
    a.brush_card = false;
    a.menu = null;
    a.sel = doc.Sel.caret(a.sel.head);
    a.needs_frame = true;
}

pub fn leaveRead(a: *App) void {
    if (!a.read.on) return;
    a.read.on = false;
    a.read.hints.clearRetainingCapacity();
    a.sidebar = a.read.sidebar;
    // the caret goes where the eyes are
    const bi = a.pg().blockAt(a.pageY(a.scroll + a.viewH() * 0.35));
    if (bi < a.d.blocks.items.len) a.sel = doc.Sel.caret(.{ .block = bi, .off = 0 });
    a.needs_frame = true;
}

// ------------------------------------------------------------ places

fn laidOut(a: *const App) bool {
    return a.page.tops.items.len == a.d.blocks.items.len + 1;
}

fn placeNow(a: *App) ?Place {
    if (!laidOut(a)) return null;
    const at = a.pageY(a.scroll);
    const bi = a.pg().blockAt(at);
    if (bi >= a.d.blocks.items.len) return null;
    const top = a.page.tops.items[bi];
    const h = @max(a.page.tops.items[bi + 1] - top, 1);
    return .{ .block = a.d.blocks.items[bi].id, .part = std.math.clamp((at - top) / h, 0, 1) };
}

fn placeY(a: *App, p: Place) ?f32 {
    if (!laidOut(a)) return null;
    for (a.d.blocks.items, 0..) |b, i| if (b.id == p.block) {
        const top = a.page.tops.items[i];
        return a.viewY(top + (a.page.tops.items[i + 1] - top) * p.part);
    };
    return null;
}

fn jump(a: *App, y: f32) void {
    a.read.before = placeNow(a);
    a.scroll_target = std.math.clamp(y, a.minScroll(), a.maxScroll());
    a.needs_frame = true;
}

/// Shows the place the note was left at. Runs each frame, after the layout.
pub fn settleRead(a: *App) void {
    const p = a.read.goto orelse return;
    a.read.goto = null;
    const y = placeY(a, p) orelse return;
    a.scroll_target = std.math.clamp(y, a.minScroll(), a.maxScroll());
    a.scroll = a.scroll_target;
}

/// Keeps the place and marks of the open note, when it is one that is read.
pub fn keepView(a: *App) void {
    const ni = a.note orelse return;
    if (a.capture or ni >= a.st.notes.items.len) return;
    const marked = for (a.read.marks) |m| {
        if (m != null) break true;
    } else false;
    if (!a.read.on and !marked and !hasPdf(a)) return;
    const dir = a.st.notes.items[ni].dir;
    if (!sys.isDir(dir)) return;
    var buf: [2048]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    if (a.read.goto orelse placeNow(a)) |p| w.print("at {x:0>16} {d:.4}\n", .{ p.block, p.part }) catch return;
    if (a.read.on) w.writeAll("reading\n") catch return;
    for (a.read.marks, 0..) |m, i| if (m) |p| w.print("mark {c} {x:0>16} {d:.4}\n", .{ @as(u8, @intCast('a' + i)), p.block, p.part }) catch return;
    var pb: [4096]u8 = undefined;
    const path = std.fmt.bufPrint(&pb, "{s}/.view", .{dir}) catch return;
    if (sys.readFile(a.gpa, path, 4096)) |old| {
        defer a.gpa.free(old);
        if (std.mem.eql(u8, old, w.buffered())) return;
    } else |_| {}
    sys.writeAtomic(path, w.buffered()) catch {};
}

/// Another note was opened: its own place, marks and mode.
pub fn loadView(a: *App) void {
    a.leaveRead();
    a.read.marks = @splat(null);
    a.read.before = null;
    a.read.goto = null;
    a.read.hints.clearRetainingCapacity();
    const ni = a.note orelse return;
    var pb: [4096]u8 = undefined;
    const path = std.fmt.bufPrint(&pb, "{s}/.view", .{a.st.notes.items[ni].dir}) catch return;
    const data = sys.readFile(a.gpa, path, 4096) catch return;
    defer a.gpa.free(data);
    var reading = false;
    var lines = std.mem.splitScalar(u8, data, '\n');
    while (lines.next()) |ln| {
        var it = std.mem.tokenizeScalar(u8, ln, ' ');
        const what = it.next() orelse continue;
        if (std.mem.eql(u8, what, "reading")) reading = true;
        if (std.mem.eql(u8, what, "at")) a.read.goto = readPlace(&it);
        if (std.mem.eql(u8, what, "mark")) {
            const name = it.next() orelse continue;
            if (name.len == 1 and name[0] >= 'a' and name[0] <= 'z') a.read.marks[name[0] - 'a'] = readPlace(&it);
        }
    }
    if (reading) a.startRead();
}

fn readPlace(it: anytype) ?Place {
    const id = std.fmt.parseInt(u64, it.next() orelse return null, 16) catch return null;
    const part = std.fmt.parseFloat(f32, it.next() orelse return null) catch return null;
    return .{ .block = id, .part = if (part >= 0 and part <= 1) part else 0 };
}

// ------------------------------------------------------------ keys

/// A key while reading. False for the ones with Ctrl or Alt, which keep their meaning.
pub fn readKey(a: *App, sym: u32, m: Mods) bool {
    // several keys can come between two frames, the first of them a zoom
    a.page.sync(&a.eng, &a.d, a.columnW(), a.pageScale());
    if (a.read.hints.items.len > 0) return hintKey(a, sym);
    if (m.ctrl or m.alt or m.super) {
        // what would change the text waits for edit mode
        if (m.ctrl) switch (sym) {
            c.XKB_KEY_v, c.XKB_KEY_x, c.XKB_KEY_Return, c.XKB_KEY_BackSpace, c.XKB_KEY_Delete, c.XKB_KEY_b, c.XKB_KEY_i, c.XKB_KEY_u, c.XKB_KEY_e => return true,
            c.XKB_KEY_d => {
                scroll(a, a.viewH() / 2);
                return true;
            },
            else => {},
        };
        return false;
    }
    // Shift and friends on their own must not end a sequence such as 12 G
    if (sym >= c.XKB_KEY_Shift_L and sym <= c.XKB_KEY_Hyper_R) return true;
    const pending = a.read.pending;
    a.read.pending = 0;
    if (pending != 0) {
        if (pending == 'g') {
            if (sym == c.XKB_KEY_g) if (a.read.count > 0) gotoPage(a, a.read.count) else jump(a, a.minScroll());
        } else if (pending == '\'' and sym == c.XKB_KEY_apostrophe) {
            if (a.read.before) |p| if (placeY(a, p)) |y| jump(a, y);
        } else if (sym >= c.XKB_KEY_a and sym <= c.XKB_KEY_z) {
            const at: usize = sym - c.XKB_KEY_a;
            if (pending == 'm') {
                a.read.marks[at] = placeNow(a);
                sayMark(a, "Marked {c}. Back with ' {c}", sym);
            } else if (a.read.marks[at]) |p| {
                if (placeY(a, p)) |y| jump(a, y);
            } else a.say("No such mark");
        }
        a.read.count = 0;
        return true;
    }
    const picked = a.pdf_sel != null or !a.sel.empty();
    if (sym >= c.XKB_KEY_0 and sym <= c.XKB_KEY_9) {
        const n = sym - c.XKB_KEY_0;
        if (picked and n >= 1 and n <= bar_inks.len) highlightSel(a, bar_inks[n - 1]) else a.read.count = @min(a.read.count * 10 + n, 99_999);
        return true;
    }
    const n: f32 = @floatFromInt(@max(a.read.count, 1));
    const page = a.viewH() * 0.92;
    switch (sym) {
        c.XKB_KEY_j, c.XKB_KEY_Down => scroll(a, a.u(64) * n),
        c.XKB_KEY_k, c.XKB_KEY_Up => scroll(a, -a.u(64) * n),
        c.XKB_KEY_h, c.XKB_KEY_Left => a.scroll_x_target -= a.u(64) * n,
        c.XKB_KEY_l, c.XKB_KEY_Right => a.scroll_x_target += a.u(64) * n,
        c.XKB_KEY_d => scroll(a, a.viewH() / 2 * n),
        c.XKB_KEY_u => scroll(a, -a.viewH() / 2 * n),
        c.XKB_KEY_space => scroll(a, if (m.shift) -page else page),
        c.XKB_KEY_Page_Down => scroll(a, page),
        c.XKB_KEY_Page_Up, c.XKB_KEY_b, c.XKB_KEY_BackSpace => scroll(a, -page),
        c.XKB_KEY_J => stepPage(a, @intFromFloat(n)),
        c.XKB_KEY_K => stepPage(a, -@as(i32, @intFromFloat(n))),
        c.XKB_KEY_g => {
            a.read.pending = 'g';
            return true; // the count stays: 12 gg
        },
        c.XKB_KEY_G => if (a.read.count > 0) gotoPage(a, a.read.count) else jump(a, a.maxScroll()),
        c.XKB_KEY_Home => jump(a, a.minScroll()),
        c.XKB_KEY_End => jump(a, a.maxScroll()),
        c.XKB_KEY_plus, c.XKB_KEY_equal, c.XKB_KEY_KP_Add => a.setZoom(a.zoom * 1.1, a.width / 2, a.height / 2),
        c.XKB_KEY_minus, c.XKB_KEY_KP_Subtract => a.setZoom(a.zoom / 1.1, a.width / 2, a.height / 2),
        c.XKB_KEY_s => fitWidth(a),
        c.XKB_KEY_a => fitPage(a),
        c.XKB_KEY_D => a.run(.two_page),
        c.XKB_KEY_m => a.read.pending = 'm',
        c.XKB_KEY_apostrophe => a.read.pending = '\'',
        c.XKB_KEY_f => showHints(a),
        c.XKB_KEY_slash => a.openFind(false),
        c.XKB_KEY_n => a.findStep(1),
        c.XKB_KEY_N => a.findStep(-1),
        c.XKB_KEY_Tab => if (hasPdf(a) and a.pdf_bms.items.len > 0) a.run(.pages_panel) else a.openQuick(.headings),
        c.XKB_KEY_y => if (picked) {
            a.copy();
            a.say("Copied");
        },
        c.XKB_KEY_H => if (picked) highlightSel(a, a.marker_color) else a.openQuick(.highlights),
        c.XKB_KEY_r => a.run(.pdf_theme),
        c.XKB_KEY_question, c.XKB_KEY_F1 => a.openPanel(.help),
        c.XKB_KEY_Escape => {
            if (a.find != null) a.closeFind() else if (picked) {
                a.clearPdfSel();
                a.sel = doc.Sel.caret(a.sel.head);
            } else if (a.read.count == 0) a.leaveRead();
        },
        c.XKB_KEY_i, c.XKB_KEY_q => a.leaveRead(),
        else => {},
    }
    a.read.count = 0;
    a.needs_frame = true;
    return true;
}

fn sayMark(a: *App, comptime fmt: []const u8, sym: u32) void {
    var b: [64]u8 = undefined;
    const ch: u8 = @intCast(sym);
    a.say(std.fmt.bufPrint(&b, fmt, .{ ch, ch }) catch "Marked");
}

fn scroll(a: *App, by: f32) void {
    a.scroll_target = std.math.clamp(a.scroll_target + by, a.minScroll(), a.maxScroll());
    a.needs_frame = true;
}

/// The PDF page across the upper part of the view (counted from 1), and how many there are.
pub fn pageNow(a: *App) [2]u32 {
    var now: u32 = 0;
    var total: u32 = 0;
    const y = a.pageY(a.scroll + a.viewH() * 0.35);
    for (a.d.blocks.items, 0..) |b, i| {
        if (b.attrs.kind != .image or b.attrs.page == 0) continue;
        total += 1;
        if (a.page.tops.items[i] <= y) now = total;
    }
    return .{ @max(now, @min(total, 1)), total };
}

fn gotoPage(a: *App, want: u32) void {
    var n: u32 = 0;
    for (a.d.blocks.items, 0..) |b, i| {
        if (b.attrs.kind != .image or b.attrs.page == 0) continue;
        n += 1;
        if (n == want) return jump(a, a.viewY(a.page.tops.items[i]) - a.u(8));
    }
    if (n > 0) return jump(a, a.maxScroll());
    // a book has no pages: take it as percent
    jump(a, a.maxScroll() * @min(@as(f32, @floatFromInt(want)) / 100, 1));
}

fn stepPage(a: *App, by: i32) void {
    const p = pageNow(a);
    if (p[1] == 0) return scroll(a, a.viewH() * 0.92 * @as(f32, @floatFromInt(by)));
    const before = a.read.before;
    const step: i64 = if (a.spread()) 2 else 1;
    gotoPage(a, @intCast(std.math.clamp(@as(i64, p[0]) + by * step, 1, p[1])));
    a.read.before = before;
}

fn fitWidth(a: *App) void {
    const cv = a.canvasRect();
    a.scroll_x_target = 0;
    const w = if (a.spread()) a.spreadStep() * 2 else a.columnW();
    a.setZoom((cv.w - a.u(20)) / (w / a.zoom), a.width / 2, a.headerH());
    a.scroll_x_target = 0;
}

fn fitPage(a: *App) void {
    var aspect: f32 = 1.414;
    const bi = a.pg().blockAt(a.pageY(a.scroll + a.viewH() * 0.35));
    if (bi < a.d.blocks.items.len and a.d.blocks.items[bi].attrs.page > 0) aspect = @as(f32, @floatFromInt(a.d.blocks.items[bi].attrs.aspect)) / 10000;
    const p = pageNow(a);
    a.setZoom((a.viewH() - a.u(8)) / (a.columnW() / a.zoom * aspect), a.width / 2, a.headerH());
    a.scroll_x_target = 0;
    a.page.sync(&a.eng, &a.d, a.columnW(), a.pageScale());
    if (p[1] > 0) gotoPage(a, p[0]);
}

// ------------------------------------------------------------ links by key

const hint_letters = "asdfjklghewio";

fn showHints(a: *App) void {
    a.read.hints.clearRetainingCapacity();
    a.read.typed = 0;
    var boxes: std.ArrayList(pdf_mod.TextBox) = .empty;
    defer boxes.deinit(a.gpa);
    for (a.d.blocks.items, 0..) |b, i| {
        if (b.attrs.kind != .image or b.attrs.page == 0) continue;
        const o = a.originAt(a.page.tops.items[i]);
        if (o[1] + a.page.tops.items[i] > a.height or o[1] + a.page.tops.items[i + 1] < a.headerH()) continue;
        var pb: [4096]u8 = undefined;
        const path = a.pdfPathForBlock(&pb, @intCast(i)) orelse continue;
        pdf_mod.linkBoxes(a.gpa, path, b.attrs.page - 1, &boxes);
        const rc = a.pg().imageRect(&a.d, @intCast(i));
        for (boxes.items) |bx| {
            const px = rc.x + bx.x0 * rc.w;
            const py = rc.y + bx.y0 * rc.h;
            const sy = o[1] + py;
            if (sy < a.headerH() or sy > a.height - a.u(10)) continue;
            if (a.read.hints.items.len >= hint_letters.len * hint_letters.len) break;
            a.read.hints.append(a.gpa, .{
                .rc = .{ .x = px, .y = py, .w = (bx.x1 - bx.x0) * rc.w, .h = (bx.y1 - bx.y0) * rc.h },
                .page_x = rc.x + (bx.x0 + bx.x1) / 2 * rc.w,
                .page_y = rc.y + (bx.y0 + bx.y1) / 2 * rc.h,
                .label = .{ 0, 0 },
            }) catch break;
        }
    }
    const n = a.read.hints.items.len;
    if (n == 0) return a.say("No links in view");
    for (a.read.hints.items, 0..) |*h, i| h.label = if (n <= hint_letters.len) .{ hint_letters[i], 0 } else .{ hint_letters[i / hint_letters.len], hint_letters[i % hint_letters.len] };
    a.needs_frame = true;
}

fn hintKey(a: *App, sym: u32) bool {
    a.needs_frame = true;
    if (sym >= c.XKB_KEY_a and sym <= c.XKB_KEY_z) {
        const ch: u8 = @intCast(sym);
        for (a.read.hints.items) |h| {
            const whole = if (a.read.typed == 0) h.label[1] == 0 and h.label[0] == ch else h.label[0] == a.read.typed and h.label[1] == ch;
            if (!whole) continue;
            a.read.hints.clearRetainingCapacity();
            a.read.before = placeNow(a);
            _ = a.tryPdfClick(h.page_x, h.page_y);
            return true;
        }
        if (a.read.typed == 0) for (a.read.hints.items) |h| if (h.label[0] == ch) {
            a.read.typed = ch;
            return true;
        };
    }
    a.read.hints.clearRetainingCapacity();
    return true;
}

// ------------------------------------------------------------ highlighting

pub const bar_inks = [_]theme.Ink{ .yellow, .green, .blue, .red, .purple };

/// The highlighter over the chosen text, in a PDF or in the note.
pub fn highlightSel(a: *App, ink: theme.Ink) void {
    if (a.pdf_sel != null) {
        a.marker_color = ink;
        return a.highlightPdfSel();
    }
    if (!a.sel.empty()) {
        a.toggleStyle(font.Style.bits(.{ .highlight = true }));
        a.sel = doc.Sel.caret(a.sel.head);
    }
}

const bar_labels = [_][]const u8{ "Underline", "Copy" };

/// The bar over chosen PDF text: highlight colours, underline, copy.
pub fn pdfBarRect(a: *App) ?Rect {
    const ps = a.pdf_sel orelse return null;
    if (ps.rects.items.len == 0 or a.drag != .none or ps.block >= a.d.blocks.items.len or a.graph_on or a.rewind != null) return null;
    const rc = a.pg().imageRect(&a.d, ps.block);
    const o = a.originAt(rc.y);
    const first = ps.rects.items[0];
    const last = ps.rects.items[ps.rects.items.len - 1];
    const w = a.u(28) * bar_inks.len + a.u(66) + a.u(48) + a.u(12);
    const h = a.u(32);
    const cv = a.canvasRect();
    const x = std.math.clamp(o[0] + rc.x + (first.x0 + first.x1) / 2 * rc.w - w / 2, cv.x + a.u(8), @max(cv.x + a.u(8), cv.x + cv.w - w - a.u(8)));
    var y = o[1] + rc.y + first.y0 * rc.h - h - a.u(8);
    if (y < a.headerH() + a.u(4)) y = @min(o[1] + rc.y + last.y1 * rc.h + a.u(8), a.height - h - a.u(8));
    return .{ .x = @round(x), .y = @round(y), .w = w, .h = h };
}

fn barCell(a: *App, rc: Rect, i: usize) Rect {
    const dot = a.u(28);
    const x = rc.x + a.u(6);
    if (i < bar_inks.len) return .{ .x = x + dot * @as(f32, @floatFromInt(i)), .y = rc.y, .w = dot, .h = rc.h };
    const x1 = x + dot * bar_inks.len;
    return if (i == bar_inks.len) .{ .x = x1, .y = rc.y, .w = a.u(66), .h = rc.h } else .{ .x = x1 + a.u(66), .y = rc.y, .w = a.u(48), .h = rc.h };
}

pub fn pdfBarPress(a: *App, x: f32, y: f32) bool {
    const rc = a.pdfBarRect() orelse return false;
    if (!rc.contains(x, y)) return false;
    for (0..bar_inks.len + bar_labels.len) |i| if (barCell(a, rc, i).contains(x, y)) {
        if (i < bar_inks.len) highlightSel(a, bar_inks[i]) else if (i == bar_inks.len) a.underlinePdfSel() else {
            a.copy();
            a.clearPdfSel();
            a.say("Copied");
        }
        break;
    };
    a.needs_frame = true;
    return true;
}

fn drawPdfBar(a: *App) void {
    const rc = a.pdfBarRect() orelse return;
    const r = a.r;
    const th = &a.th;
    r.shadow(.{ .x = rc.x, .y = rc.y + a.u(2), .w = rc.w, .h = rc.h }, th.crust.alpha(if (th.paper) 0.18 else 0.5), a.u(10), a.u(10));
    r.border(rc, th.surface.alpha(0.98), th.surface1.alpha(0.9), 1, a.u(10));
    for (0..bar_inks.len + bar_labels.len) |i| {
        const cell = barCell(a, rc, i);
        if (a.hover(cell)) r.rectR(cell.inset(a.u(3)), th.surface1.alpha(0.9), a.u(7));
        if (i < bar_inks.len) {
            const d = a.u(14);
            r.rectR(.{ .x = cell.x + (cell.w - d) / 2, .y = cell.y + (cell.h - d) / 2, .w = d, .h = d }, th.ink(bar_inks[i]), d / 2);
            continue;
        }
        const f = a.fonts.fileForWeight(.sans, .medium);
        const sz = a.u(11);
        const s = bar_labels[i - bar_inks.len];
        _ = a.text(s, cell.x + (cell.w - a.textW(s, f, sz)) / 2, cell.y + cell.h / 2 + sz * 0.36, f, sz, th.fg, null);
    }
}

pub fn underlinePdfSel(a: *App) void {
    const ps = a.pdf_sel orelse return;
    const rc = a.pg().imageRect(&a.d, ps.block);
    const top = a.pg().tops.items[ps.block];
    a.d.begin(a.sel, .other);
    for (ps.rects.items) |bx| {
        var pts = [_]doc.Point{ .{ .x = 0, .y = 0, .p = 0.5 }, .{ .x = @max((bx.x1 - bx.x0) * rc.w, 2), .y = 0, .p = 0.5 } };
        a.d.addStroke(.{
            .id = sys.newId(),
            .block = a.d.blocks.items[ps.block].id,
            .x = rc.x + bx.x0 * rc.w,
            .y = rc.y - top + bx.y1 * rc.h + a.u(1),
            .tool = .pen,
            .color = a.marker_color,
            .width = a.u(1.6),
            .points = &pts,
        }) catch {};
    }
    a.d.commit(a.sel);
    a.clearPdfSel();
    a.changed();
}

/// Everything highlighted, top to bottom: marker strokes over PDF text, and marked text.
pub fn gatherHighlights(a: *App) void {
    const s = &a.read;
    a.page.sync(&a.eng, &a.d, a.columnW(), a.pageScale());
    clearHighlights(s, a.gpa);
    for (a.d.blocks.items, 0..) |*b, i| {
        const bi: u32 = @intCast(i);
        if (b.attrs.kind == .image and b.attrs.page > 0) {
            gatherPage(a, bi);
            continue;
        }
        var k: usize = 0;
        while (k < b.styles.items.len) {
            if (!font.Style.from(b.styles.items[k]).highlight) {
                k += 1;
                continue;
            }
            const from = k;
            while (k < b.styles.items.len and font.Style.from(b.styles.items[k]).highlight) k += 1;
            addHighlight(a, b.text.items[from..@min(k, b.text.items.len)], bi, 0, 0, .yellow);
        }
    }
}

fn addHighlight(a: *App, t: []const u8, bi: u32, part: f32, page: u32, ink: theme.Ink) void {
    const own = a.gpa.dupe(u8, std.mem.trim(u8, t, " \n\t")) catch return;
    if (own.len == 0) return a.gpa.free(own);
    for (own) |*ch| if (ch.* == '\n' or ch.* == '\r') {
        ch.* = ' ';
    };
    a.read.highlights.append(a.gpa, .{ .text = own, .block = bi, .part = part, .page = page, .ink = ink }) catch a.gpa.free(own);
}

fn gatherPage(a: *App, bi: u32) void {
    const b = &a.d.blocks.items[bi];
    var pb: [4096]u8 = undefined;
    const path = a.pdfPathForBlock(&pb, bi) orelse return;
    const rc = a.pg().imageRect(&a.d, bi);
    const top = a.page.tops.items[bi];
    const Line = struct { box: pdf_mod.TextBox, ink: theme.Ink };
    var lines: std.ArrayList(Line) = .empty;
    defer lines.deinit(a.gpa);
    for (a.d.strokes.items) |*s| {
        if (s.block != b.id or s.tool != .marker or s.points.len < 2) continue;
        const y = (s.y + top - rc.y) / @max(rc.h, 1);
        const half = s.width * 2.9 / @max(rc.h, 1);
        var x0 = s.points[0].x;
        var x1 = x0;
        for (s.points) |q| {
            x0 = @min(x0, q.x);
            x1 = @max(x1, q.x);
        }
        lines.append(a.gpa, .{ .ink = s.color, .box = .{
            .x0 = (s.x + x0 - rc.x) / @max(rc.w, 1),
            .x1 = (s.x + x1 - rc.x) / @max(rc.w, 1),
            .y0 = y + (s.bounds.y + s.bounds.h / 2) / @max(rc.h, 1) - half,
            .y1 = y + (s.bounds.y + s.bounds.h / 2) / @max(rc.h, 1) + half,
        } }) catch return;
    }
    std.mem.sort(Line, lines.items, {}, struct {
        fn above(_: void, p: Line, q: Line) bool {
            return p.box.y0 < q.box.y0;
        }
    }.above);
    // lines of one colour right under each other are one highlight
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(a.gpa);
    var i: usize = 0;
    while (i < lines.items.len) {
        const first = lines.items[i];
        var prev = first.box;
        text.clearRetainingCapacity();
        while (i < lines.items.len) : (i += 1) {
            const l = lines.items[i];
            if (l.ink != first.ink or l.box.y0 - prev.y1 > (prev.y1 - prev.y0) * 1.2) break;
            const t = pdf_mod.textIn(a.gpa, path, b.attrs.page - 1, l.box) catch continue;
            defer a.gpa.free(t);
            if (text.items.len > 0) text.append(a.gpa, ' ') catch {};
            text.appendSlice(a.gpa, t) catch {};
            prev = l.box;
        }
        addHighlight(a, text.items, bi, std.math.clamp(first.box.y0, 0, 1), b.attrs.page, first.ink);
    }
}

pub fn jumpHighlight(a: *App, i: usize) void {
    if (i >= a.read.highlights.items.len) return;
    const h = a.read.highlights.items[i];
    if (h.block >= a.d.blocks.items.len or !laidOut(a)) return;
    const rc = a.page.tops.items[h.block];
    const tall = a.page.tops.items[h.block + 1] - rc;
    jump(a, rc + tall * h.part - a.viewH() * 0.3);
}

/// All highlights as Markdown quotes, for another note or app.
pub fn copyHighlights(a: *App) void {
    a.gatherHighlights();
    const n = a.read.highlights.items.len;
    if (n == 0) return a.say("Nothing is highlighted in this note");
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a.gpa);
    for (a.read.highlights.items) |h| {
        const ok = if (h.page > 0) out.print(a.gpa, "> {s} (p. {d})\n\n", .{ h.text, h.page }) else out.print(a.gpa, "> {s}\n\n", .{h.text});
        ok catch return;
    }
    const s = out.toOwnedSlice(a.gpa) catch return;
    if (a.clipboard_out) |old| a.gpa.free(old);
    a.clipboard_out = s;
    if (a.clip_text) |old| a.gpa.free(old);
    a.clip_text = a.gpa.dupe(u8, s) catch null;
    var b: [64]u8 = undefined;
    a.say(std.fmt.bufPrint(&b, "Copied {d} highlight{s}", .{ n, if (n == 1) "" else "s" }) catch "Copied");
}

// ------------------------------------------------------------ drawing

/// Over the page: the highlight bar, link letters, and where you are.
pub fn drawRead(a: *App) void {
    drawPdfBar(a);
    if (!a.read.on) return;
    const r = a.r;
    const th = &a.th;
    const f = a.fonts.fileForWeight(.sans, .medium);
    for (a.read.hints.items) |h| {
        const o = a.originAt(h.rc.y);
        const len: usize = if (h.label[1] == 0) 1 else 2;
        if (a.read.typed != 0 and h.label[0] != a.read.typed) continue;
        const sz = a.u(11);
        const w = a.textW(h.label[0..len], f, sz) + a.u(8);
        const rc: Rect = .{ .x = @round(o[0] + h.rc.x - a.u(2)), .y = @round(o[1] + h.rc.y - a.u(2)), .w = w, .h = a.u(16) };
        r.rectR(rc, th.ink(.yellow), a.u(3));
        _ = a.text(h.label[0..len], rc.x + a.u(4), rc.y + rc.h / 2 + sz * 0.36, f, sz, .{ .r = 0.08, .g = 0.08, .b = 0.08 }, null);
    }
    if (!laidOut(a)) return;
    var b: [96]u8 = undefined;
    const p = pageNow(a);
    const pct: u32 = @intFromFloat(@round(100 * std.math.clamp(a.scroll / @max(a.maxScroll(), 1), 0, 1)));
    const s = if (a.read.count > 0)
        std.fmt.bufPrint(&b, "{d}", .{a.read.count}) catch return
    else if (p[1] > 0)
        std.fmt.bufPrint(&b, "{d} / {d}   {d}%", .{ p[0], p[1], pct }) catch return
    else
        std.fmt.bufPrint(&b, "{d}%", .{pct}) catch return;
    const cv = a.canvasRect();
    const sz = a.u(11);
    const w = a.textW(s, f, sz) + a.u(20);
    const rc: Rect = .{ .x = @round(cv.x + cv.w - w - a.u(14)), .y = @round(a.height - a.u(34)), .w = w, .h = a.u(22) };
    r.rectR(rc, th.surface.alpha(0.92), rc.h / 2);
    _ = a.text(s, rc.x + a.u(10), rc.y + rc.h / 2 + sz * 0.36, f, sz, th.subtext, null);
}

// ------------------------------------------------------------ books

fn bookMark(a: *App, dir: []const u8, buf: []u8) ?[:0]const u8 {
    _ = a;
    return std.fmt.bufPrintSentinel(buf, "{s}/.epub", .{dir}, 0) catch null;
}

/// The note an EPUB was imported into before. The note keeps the book's fingerprint, not the book.
pub fn noteWithBook(a: *App, path: []const u8) ?usize {
    const data = sys.readFile(a.gpa, path, 512 << 20) catch return null;
    defer a.gpa.free(data);
    var hb: [17]u8 = undefined;
    const want = std.fmt.bufPrint(&hb, "{x:0>16}", .{std.hash.Wyhash.hash(0, data)}) catch return null;
    for (a.st.notes.items, 0..) |m, i| {
        var pb: [4096]u8 = undefined;
        const have = sys.readFile(a.gpa, bookMark(a, m.dir, &pb) orelse continue, 64) catch continue;
        defer a.gpa.free(have);
        if (std.mem.eql(u8, have, want)) return i;
    }
    return null;
}

/// A whole book becomes one note: chapters as headings, with its lists, quotes, tables and pictures.
pub fn importEpub(a: *App, path: []const u8) void {
    const data = sys.readFile(a.gpa, path, 512 << 20) catch return a.say("Cannot read this book");
    defer a.gpa.free(data);
    var book = epub.parse(a.gpa, data) catch |e| return a.say(switch (e) {
        error.Protected => "This book is copy-protected, so lekha cannot read it",
        else => "This doesn't look like an EPUB book",
    });
    defer book.deinit();
    if (a.graph_on) a.closeGraph();
    a.exitReplay(false);
    a.newNote();
    const ni = a.note orelse return;
    const base = std.fs.path.basename(path);
    const name = if (book.title.len > 0) book.title else base[0 .. std.mem.lastIndexOfScalar(u8, base, '.') orelse base.len];
    a.d.begin(a.sel, .other);
    a.d.replace(0, 0, a.blk(0).len(), name, 0) catch {};
    var at: u32 = 1;
    if (book.author.len > 0) {
        _ = a.d.insertBlock(at, .{}, book.author) catch {};
        a.d.restyle(at, 0, @intCast(book.author.len), font.Style.bits(.{ .italic = true }), true) catch {};
        at = @intCast(a.d.blocks.items.len);
    }
    var left_out: u32 = 0;
    for (book.blocks.items) |b| {
        var attrs: doc.Attrs = .{ .kind = b.kind, .indent = b.indent };
        if (b.kind == .image) attrs.media = bookPicture(a, a.st.notes.items[ni].dir, b.image) orelse {
            left_out += 1;
            continue;
        };
        _ = a.d.insertBlock(at, attrs, "") catch break;
        if (b.text.len > 0) a.d.replaceStyled(at, 0, 0, b.text, b.styles) catch break;
        at += 1;
    }
    a.sel = doc.Sel.caret(.{ .block = 0, .off = 0 });
    a.d.commit(a.sel);
    a.changed();
    a.saveNow();
    var hb: [17]u8 = undefined;
    var pb: [4096]u8 = undefined;
    if (bookMark(a, a.st.notes.items[ni].dir, &pb)) |mp| sys.writeAtomic(mp, std.fmt.bufPrint(&hb, "{x:0>16}", .{std.hash.Wyhash.hash(0, data)}) catch "") catch {};
    a.scroll = 0;
    a.scroll_target = 0;
    a.startRead();
    var mb: [120]u8 = undefined;
    a.say(if (left_out == 0) "Reading: j k d u move · select to highlight · Tab contents · ? all keys · i to edit" else std.fmt.bufPrint(&mb, "{d} pictures could not be read. ? shows the keys", .{left_out}) catch "Book imported");
}

fn bookPicture(a: *App, dir: []const u8, data: []const u8) ?u64 {
    const id = sys.newId();
    var pb: [4096]u8 = undefined;
    const dest = app.images_mod.fileName(&pb, dir, id) catch return null;
    if (data.len >= 8 and std.mem.eql(u8, data[0..8], app.images_mod.png_magic)) {
        sys.writeAtomic(dest, data) catch return null;
        return id;
    }
    _ = a;
    var sb: [4096]u8 = undefined;
    var db: [4096]u8 = undefined;
    const src = std.fmt.bufPrintSentinel(&sb, "{s}.src", .{dest}, 0) catch return null;
    const out = std.fmt.bufPrintSentinel(&db, "{s}", .{dest}, 0) catch return null;
    sys.writeAtomic(src, data) catch return null;
    defer _ = std.c.unlink(src.ptr);
    return if (epub.toPng(src, out)) id else null;
}
