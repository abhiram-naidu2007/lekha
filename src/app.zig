//! lekha's state and behaviour, independent of the window system: the sidebar (search, folders,
//! notes), the page of the open note, the tool palette, editing and ink. wl.zig feeds it input;
//! main.zig can also feed it a script for headless tests.
const std = @import("std");
const c = @import("c");
const sys = @import("sys.zig");
const gl = @import("gl.zig");
const font = @import("font.zig");
const doc = @import("doc.zig");
const layout = @import("layout.zig");
const ink = @import("ink.zig");
const theme = @import("theme.zig");
const store = @import("store.zig");
const page_mod = @import("page.zig");
const icons = @import("icons.zig");

const Color = theme.Color;
const Rect = gl.Rect;

pub const Tool = enum { text, pen, marker, eraser };

pub const Mods = packed struct(u8) {
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    super: bool = false,
    _pad: u4 = 0,
};

pub const Cursor = enum { default, text, pointer, crosshair };

pub const Button = enum { left, right, middle };

/// Device that drew a stroke: pens bring pressure, the eraser end of a pen erases.
pub const PenKind = enum { pen, eraser };

/// One-line text field (search, folder names).
const Field = struct {
    text: std.ArrayList(u8) = .empty,
    caret: usize = 0,

    fn insert(f: *Field, gpa: std.mem.Allocator, s: []const u8) void {
        f.text.insertSlice(gpa, f.caret, s) catch return;
        f.caret += s.len;
    }
    fn backspace(f: *Field) void {
        if (f.caret == 0) return;
        var i = f.caret - 1;
        while (i > 0 and (f.text.items[i] & 0xC0) == 0x80) i -= 1;
        f.text.replaceRange(std.heap.page_allocator, i, f.caret - i, "") catch return;
        f.caret = i;
    }
    fn clear(f: *Field) void {
        f.text.clearRetainingCapacity();
        f.caret = 0;
    }
};

const Clicked = struct { x: f32 = 0, y: f32 = 0, time: i64 = 0, count: u32 = 0 };

const Drag = enum { none, select, ink, erase, scroll_list };

pub const App = struct {
    gpa: std.mem.Allocator,
    fonts: *font.Fonts,
    r: *gl.Renderer,
    th: theme.Theme,
    eng: layout.Engine,
    st: store.Store,
    page: page_mod.Page,

    width: f32 = 1200,
    height: f32 = 800,
    scale: f32 = 1,

    d: doc.Doc,
    note: ?usize = null,
    sel: doc.Sel = .{},
    goal_x: ?f32 = null,
    pending_style: ?u8 = null,

    scroll: f32 = 0,
    scroll_target: f32 = 0,
    list_scroll: f32 = 0,

    tool: Tool = .text,
    color: theme.Ink = .ink,
    marker_color: theme.Ink = .yellow,
    pen_width: f32 = 2.2,
    builder: ink.Builder,
    drag: Drag = .none,
    erased: bool = false,

    mx: f32 = 0,
    my: f32 = 0,
    clicked: Clicked = .{},

    search: Field = .{},
    search_focus: bool = false,
    folder: ?usize = null,
    visible: std.ArrayList(usize) = .empty,
    sidebar: bool = true,

    focused: bool = true,
    blink_epoch: i64 = 0,
    save_at: ?i64 = null,
    anim: bool = false,
    needs_frame: bool = true,
    title_buf: [256]u8 = undefined,
    /// text to put on the clipboard (wl.zig picks it up)
    clipboard_out: ?[]u8 = null,
    /// rich copy of the last internal copy, to paste with styles and block types
    clip_blocks: std.ArrayList(store.Meta) = .empty,
    clip_text: ?[]u8 = null,
    clip_doc: ?doc.Doc = null,

    line: font.Line = .{},
    painter: icons.Painter,

    pub fn init(gpa: std.mem.Allocator, fonts: *font.Fonts, r: *gl.Renderer, root: ?[]const u8) !*App {
        const a = try gpa.create(App);
        errdefer gpa.destroy(a);
        a.* = .{
            .gpa = gpa,
            .fonts = fonts,
            .r = r,
            .th = theme.load(gpa),
            .eng = .{ .gpa = gpa, .fonts = fonts },
            .st = try store.Store.init(gpa, root),
            .page = .{ .gpa = gpa },
            .d = try doc.Doc.initEmpty(gpa),
            .builder = .{ .gpa = gpa },
            .painter = .{ .gpa = gpa },
        };
        a.refilter();
        if (a.visible.items.len > 0) a.open(a.visible.items[0]) else a.newNote();
        return a;
    }

    pub fn deinit(a: *App) void {
        a.saveNow();
        a.d.deinit();
        a.page.deinit();
        a.eng.deinit();
        a.st.deinit();
        a.builder.deinit();
        a.visible.deinit(a.gpa);
        a.search.text.deinit(a.gpa);
        a.line.deinit(a.gpa);
        a.painter.deinit();
        if (a.clipboard_out) |t| a.gpa.free(t);
        if (a.clip_text) |t| a.gpa.free(t);
        if (a.clip_doc) |*cd| cd.deinit();
        a.gpa.destroy(a);
    }

    // ------------------------------------------------------------ units and geometry

    /// Mac points to pixels.
    pub fn u(a: *const App, v: f32) f32 {
        return v * layout.pt_px * a.scale;
    }

    fn sidebarW(a: *const App) f32 {
        return if (a.sidebar) @round(a.u(222)) else 0;
    }

    fn canvasRect(a: *const App) Rect {
        const x = a.sidebarW();
        return .{ .x = x, .y = 0, .w = a.width - x, .h = a.height };
    }

    fn headerH(a: *const App) f32 {
        return @round(a.u(34));
    }

    fn columnW(a: *const App) f32 {
        const cv = a.canvasRect();
        return @min(cv.w - 2 * a.u(34), a.u(640));
    }

    /// Screen position of page (0, 0).
    fn pageOrigin(a: *const App) [2]f32 {
        const cv = a.canvasRect();
        return .{ @round(cv.x + (cv.w - a.columnW()) / 2), cv.y + a.headerH() + a.u(18) - @round(a.scroll) };
    }

    /// The page, laid out for the current document.
    fn pg(a: *App) *page_mod.Page {
        a.page.sync(&a.eng, &a.d, a.columnW(), a.scale);
        return &a.page;
    }

    fn toPage(a: *const App, x: f32, y: f32) [2]f32 {
        const o = a.pageOrigin();
        return .{ x - o[0], y - o[1] };
    }

    fn viewH(a: *const App) f32 {
        return a.height - a.headerH() - a.u(18);
    }

    fn maxScroll(a: *const App) f32 {
        return @max(0, a.page.height(a.viewH()) - a.viewH());
    }

    pub fn title(a: *App) [:0]const u8 {
        const t = a.d.title();
        const s = std.fmt.bufPrintSentinel(&a.title_buf, "{s}", .{if (t.len == 0) "Notes" else t[0..@min(t.len, 120)]}, 0) catch "Notes";
        return s;
    }

    // ------------------------------------------------------------ notes

    fn refilter(a: *App) void {
        a.visible.clearRetainingCapacity();
        for (a.st.notes.items, 0..) |*m, i| {
            if (a.folder) |f| if (!std.mem.eql(u8, m.folder, a.st.folders.items[f])) continue;
            if (a.search.text.items.len > 0 and !store.Store.matches(m, a.search.text.items)) continue;
            a.visible.append(a.gpa, i) catch {};
        }
    }

    fn currentFolder(a: *const App) []const u8 {
        return if (a.folder) |f| a.st.folders.items[f] else "";
    }

    pub fn saveNow(a: *App) void {
        const i = a.note orelse return;
        if (!a.d.dirty()) return;
        a.d.breakTyping();
        _ = a.st.save(i, &a.d) catch |e| {
            std.log.err("save failed: {s}", .{@errorName(e)});
            return;
        };
        a.save_at = null;
    }

    fn open(a: *App, index: usize) void {
        a.saveNow();
        const m = &a.st.notes.items[index];
        const d = a.st.load(m.dir) catch |e| {
            std.log.err("cannot open {s}: {s}", .{ m.dir, @errorName(e) });
            return;
        };
        a.d.deinit();
        a.d = d;
        a.note = index;
        a.page.reset();
        a.scroll = 0;
        a.scroll_target = 0;
        const last: u32 = @intCast(a.d.blocks.items.len - 1);
        a.sel = doc.Sel.caret(.{ .block = last, .off = a.d.blocks.items[last].len() });
        a.goal_x = null;
        a.pending_style = null;
        a.needs_frame = true;
    }

    pub fn newNote(a: *App) void {
        a.saveNow();
        var d = doc.Doc.initEmpty(a.gpa) catch return;
        const idx = a.st.create(a.currentFolder(), &d) catch |e| {
            std.log.err("cannot create a note: {s}", .{@errorName(e)});
            d.deinit();
            return;
        };
        a.d.deinit();
        a.d = d;
        a.note = idx;
        a.page.reset();
        a.scroll = 0;
        a.scroll_target = 0;
        a.sel = .{};
        a.tool = .text;
        a.search.clear();
        a.search_focus = false;
        a.refilter();
        a.needs_frame = true;
    }

    fn deleteNote(a: *App) void {
        const i = a.note orelse return;
        a.saveNow();
        a.st.trash(i) catch |e| {
            std.log.err("cannot move to trash: {s}", .{@errorName(e)});
            return;
        };
        a.note = null;
        a.refilter();
        if (a.visible.items.len > 0) a.open(a.visible.items[0]) else a.newNote();
    }

    fn changed(a: *App) void {
        a.save_at = sys.nowMs() + 700;
        a.needs_frame = true;
        a.blink_epoch = sys.nowMs();
        // keep the list entry fresh for the title shown in the sidebar
    }

    // ------------------------------------------------------------ time

    /// Called when the event loop wakes. Returns the next deadline (ms) or null.
    pub fn tick(a: *App, now: i64) ?i64 {
        if (a.save_at) |t| if (now >= t) a.saveNow();
        var next: ?i64 = a.save_at;
        // caret blink: solid while typing, then 530 ms on / off
        if (a.focused and a.tool == .text and !a.search_focus and a.sel.empty()) {
            const phase = @divTrunc(now - a.blink_epoch, 530);
            const wake = a.blink_epoch + (phase + 1) * 530;
            if (now - a.blink_epoch < 30_000) next = if (next) |n| @min(n, wake) else wake;
        }
        return next;
    }

    pub fn caretOn(a: *App) bool {
        if (!a.focused or a.tool != .text or a.search_focus) return false;
        const t = sys.nowMs() - a.blink_epoch;
        if (t < 530 or t > 30_000) return true;
        return @mod(@divTrunc(t, 530), 2) == 0;
    }

    // ------------------------------------------------------------ drawing

    fn text(a: *App, s: []const u8, x: f32, baseline: f32, file: u32, size: f32, col: Color, max_w: ?f32) f32 {
        a.line.set(a.fonts, s, file, size);
        var glyphs = a.line.glyphs.items;
        if (max_w) |mw| if (a.line.width > mw) {
            glyphs = glyphs[0..a.line.fit(mw - size * 0.8)];
            a.fonts.draw(a.r, glyphs, x, baseline, col);
            var dots: font.Line = .{};
            defer dots.deinit(a.gpa);
            dots.set(a.fonts, "…", file, size);
            const end = if (glyphs.len > 0) glyphs[glyphs.len - 1].x + glyphs[glyphs.len - 1].adv else 0;
            a.fonts.draw(a.r, dots.glyphs.items, x + end, baseline, col);
            return mw;
        };
        a.fonts.draw(a.r, glyphs, x, baseline, col);
        return a.line.width;
    }

    fn textW(a: *App, s: []const u8, file: u32, size: f32) f32 {
        a.line.set(a.fonts, s, file, size);
        return a.line.width;
    }

    /// Lays out and draws one frame into the current GL target.
    pub fn frame(a: *App, w: f32, h: f32, scale: f32) void {
        a.width = w;
        a.height = h;
        a.scale = scale;
        a.needs_frame = false;
        a.anim = false;
        const r = a.r;
        r.begin(@intFromFloat(w), @intFromFloat(h));

        a.page.sync(&a.eng, &a.d, a.columnW(), scale);
        // smooth scrolling toward the target
        a.scroll_target = std.math.clamp(a.scroll_target, 0, a.maxScroll());
        if (@abs(a.scroll_target - a.scroll) > 0.5) {
            a.scroll += (a.scroll_target - a.scroll) * 0.35;
            a.anim = true;
        } else a.scroll = a.scroll_target;

        a.drawCanvas();
        if (a.sidebar) a.drawSidebar();
        a.drawPalette();

        a.fonts.upload(r);
        r.flush(a.th.bg);
    }

    fn drawCanvas(a: *App) void {
        const r = a.r;
        const cv = a.canvasRect();
        const th = &a.th;
        const o = a.pageOrigin();
        const top = cv.y + a.headerH();
        const view: page_mod.Page.View = .{
            .ox = o[0],
            .oy = o[1],
            .y0 = top - o[1],
            .y1 = cv.y + cv.h - o[1],
            .clip = .{ .x = cv.x, .y = top, .w = cv.w, .h = cv.h - top },
        };
        a.page.draw(r, a.fonts, &a.d, th, view, a.sel, a.caretOn());

        // the stroke being drawn right now
        if (a.builder.active and a.builder.points.items.len > 0) {
            r.clip(view.clip);
            ink.mesh(a.gpa, a.builder.points.items, a.builder.width, a.builder.tool, &a.page.verts) catch {};
            const p = a.builder.origin;
            const col = th.ink(if (a.builder.tool == .marker) a.marker_color else a.color);
            const marker = a.builder.tool == .marker;
            r.streamMesh(a.page.verts.items, o[0] + p[0], o[1] + p[1], 1, if (marker) th.marker(a.marker_color) else col, marker);
            r.clip(null);
        }

        // header: the note's date, quiet
        const hh = a.headerH();
        if (a.scroll > 1) r.rect(cv.x, top - 1, cv.w, 1, th.surface1.alpha(0.6), 0);
        if (a.note) |i| {
            var buf: [64]u8 = undefined;
            const date = formatDate(&buf, a.st.notes.items[i].modified, true);
            const f = a.fonts.fileForWeight(.sans, .regular);
            const sz = a.u(10.5);
            const tw = a.textW(date, f, sz);
            _ = a.text(date, cv.x + (cv.w - tw) / 2, cv.y + hh * 0.5 + sz * 0.36, f, sz, th.dim, null);
        }
        // header buttons: sidebar toggle (left), new note (right)
        a.icon(.sidebar, cv.x + a.u(10), cv.y + (hh - a.u(22)) / 2, a.u(22), th.subtext, a.hover(a.toggleRect()));
        a.icon(.compose, cv.x + cv.w - a.u(32), cv.y + (hh - a.u(22)) / 2, a.u(22), th.subtext, a.hover(a.newRect()));
    }

    fn toggleRect(a: *const App) Rect {
        const cv = a.canvasRect();
        const hh = a.headerH();
        return .{ .x = cv.x + a.u(10), .y = cv.y + (hh - a.u(22)) / 2, .w = a.u(22), .h = a.u(22) };
    }

    fn newRect(a: *const App) Rect {
        const cv = a.canvasRect();
        const hh = a.headerH();
        return .{ .x = cv.x + cv.w - a.u(32), .y = cv.y + (hh - a.u(22)) / 2, .w = a.u(22), .h = a.u(22) };
    }

    fn hover(a: *const App, rc: Rect) bool {
        return rc.contains(a.mx, a.my);
    }

    /// A line icon centred in a square button; `inner` is the drawn size as a share of it.
    fn icon(a: *App, which: icons.Icon, x: f32, y: f32, size: f32, col: Color, hot: bool) void {
        if (hot) a.r.rect(x, y, size, size, a.th.surface1.alpha(0.8), size * 0.25);
        const inner = @round(size * 0.78);
        const o = @round((size - inner) / 2);
        a.painter.draw(a.r, which, x + o, y + o, inner, col, 1.55);
    }

    /// "Aa", the text tool.
    fn textIcon(a: *App, x: f32, y: f32, size: f32, col: Color) void {
        const f = a.fonts.fileForWeight(.sans, .semibold);
        const sz = size * 0.5;
        a.line.set(a.fonts, "Aa", f, sz);
        a.fonts.draw(a.r, a.line.glyphs.items, @round(x + (size - a.line.width) / 2), @round(y + size / 2 + sz * 0.36), col);
    }

    // sidebar geometry
    fn searchRect(a: *const App) Rect {
        return .{ .x = a.u(10), .y = a.u(10), .w = a.sidebarW() - a.u(20), .h = a.u(26) };
    }
    fn folderRowH(a: *const App) f32 {
        return @round(a.u(24));
    }
    fn foldersTop(a: *const App) f32 {
        return a.u(46);
    }
    fn notesTop(a: *const App) f32 {
        return a.foldersTop() + @as(f32, @floatFromInt(a.st.folders.items.len + 2)) * a.folderRowH() + a.u(10);
    }
    fn noteRowH(a: *const App) f32 {
        return @round(a.u(52));
    }

    fn drawSidebar(a: *App) void {
        const r = a.r;
        const th = &a.th;
        const sw = a.sidebarW();
        r.rect(0, 0, sw, a.height, th.mantle, 0);
        r.rect(sw - 1, 0, 1, a.height, th.surface.alpha(0.9), 0);

        // search
        const sr = a.searchRect();
        r.border(sr, th.surface.alpha(0.9), if (a.search_focus) th.ink(.accent).alpha(0.7) else th.surface1.alpha(0.0), 1.2, a.u(7));
        a.icon(.search, sr.x + a.u(3), sr.y + (sr.h - a.u(20)) / 2, a.u(20), th.dim, false);
        const f_reg = a.fonts.fileForWeight(.sans, .regular);
        const f_med = a.fonts.fileForWeight(.sans, .medium);
        const f_semi = a.fonts.fileForWeight(.sans, .semibold);
        const sz = a.u(11.5);
        const tx = sr.x + a.u(25);
        const base = sr.y + sr.h / 2 + sz * 0.36;
        if (a.search.text.items.len == 0) {
            _ = a.text("Search", tx, base, f_reg, sz, th.dim, null);
            if (a.search_focus) r.rect(tx, sr.y + a.u(6), 1.5, sr.h - a.u(12), th.fg, 0);
        } else {
            const w = a.text(a.search.text.items, tx, base, f_reg, sz, th.fg, sr.w - a.u(32));
            if (a.search_focus) r.rect(tx + @min(w, a.textW(a.search.text.items[0..a.search.caret], f_reg, sz)), sr.y + a.u(6), 1.5, sr.h - a.u(12), th.fg, 0);
        }

        // folders
        var y = a.foldersTop();
        const rh = a.folderRowH();
        const names_count = a.st.folders.items.len + 1;
        var i: usize = 0;
        while (i < names_count) : (i += 1) {
            const sel = if (i == 0) a.folder == null else a.folder == i - 1;
            const name = if (i == 0) "All Notes" else a.st.folders.items[i - 1];
            const row: Rect = .{ .x = a.u(6), .y = y, .w = sw - a.u(12), .h = rh };
            if (sel) r.rectR(row, th.surface1.alpha(0.85), a.u(6)) else if (a.hover(row)) r.rectR(row, th.surface.alpha(0.8), a.u(6));
            a.icon(if (i == 0) .notes else .folder, row.x + a.u(4), y + (rh - a.u(18)) / 2, a.u(18), if (sel) th.ink(.accent) else th.dim, false);
            _ = a.text(name, row.x + a.u(26), y + rh / 2 + sz * 0.36, if (sel) f_semi else f_med, sz, th.fg, row.w - a.u(60));
            var cnt: usize = 0;
            for (a.st.notes.items) |m| {
                if (i == 0 or std.mem.eql(u8, m.folder, a.st.folders.items[i - 1])) cnt += 1;
            }
            var nb: [16]u8 = undefined;
            const ns = std.fmt.bufPrint(&nb, "{d}", .{cnt}) catch "";
            const nw = a.textW(ns, f_reg, a.u(10.5));
            _ = a.text(ns, row.x + row.w - nw - a.u(8), y + rh / 2 + a.u(10.5) * 0.36, f_reg, a.u(10.5), th.dim, null);
            y += rh;
        }
        // new folder
        {
            const row: Rect = .{ .x = a.u(6), .y = y, .w = sw - a.u(12), .h = rh };
            const hot = a.hover(row);
            a.icon(.plus, row.x + a.u(4), y + (rh - a.u(18)) / 2, a.u(18), if (hot) th.subtext else th.dim, false);
            _ = a.text("New Folder", row.x + a.u(26), y + rh / 2 + sz * 0.36, f_reg, sz, if (hot) th.subtext else th.dim, null);
        }

        // notes
        const nt = a.notesTop();
        r.rect(a.u(14), nt - a.u(5), sw - a.u(28), 1, th.surface.alpha(0.9), 0);
        r.clip(.{ .x = 0, .y = nt, .w = sw, .h = a.height - nt });
        const nh = a.noteRowH();
        const max_list = @max(0, @as(f32, @floatFromInt(a.visible.items.len)) * nh - (a.height - nt) + a.u(20));
        a.list_scroll = std.math.clamp(a.list_scroll, 0, max_list);
        y = nt - a.list_scroll;
        for (a.visible.items) |ni| {
            if (y + nh < nt) {
                y += nh;
                continue;
            }
            if (y > a.height) break;
            const m = &a.st.notes.items[ni];
            const sel = a.note == ni;
            const row: Rect = .{ .x = a.u(6), .y = y + 1, .w = sw - a.u(12), .h = nh - 2 };
            if (sel) r.rectR(row, th.surface1.alpha(if (a.search_focus) 0.6 else 0.9), a.u(7)) else if (a.hover(row)) r.rectR(row, th.surface.alpha(0.7), a.u(7));
            const live_title = if (sel) a.d.title() else m.title;
            const t = if (live_title.len == 0) "New Note" else live_title;
            const tsz = a.u(12);
            _ = a.text(t, row.x + a.u(10), y + a.u(19), f_semi, tsz, th.fg, row.w - a.u(20));
            var db: [64]u8 = undefined;
            const date = formatDate(&db, m.modified, false);
            const ssz = a.u(10.5);
            const dw = a.text(date, row.x + a.u(10), y + a.u(37), f_med, ssz, th.subtext, null);
            const live_prev = if (sel) a.livePreview() else m.preview;
            const strokes = if (sel) a.d.strokes.items.len else m.strokes;
            const prev = if (live_prev.len > 0) live_prev else if (strokes > 0) "Handwriting" else "No additional text";
            _ = a.text(prev, row.x + a.u(10) + dw + a.u(7), y + a.u(37), f_reg, ssz, th.dim, row.w - dw - a.u(30));
            y += nh;
        }
        r.clip(null);
    }

    /// The first non-empty line after the title, for the open note's list entry.
    fn livePreview(a: *App) []const u8 {
        if (a.d.blocks.items.len < 2) return "";
        for (a.d.blocks.items[1..]) |*b| {
            const t = std.mem.trim(u8, b.text.items, " \t\n");
            if (t.len == 0) continue;
            var n = @min(t.len, 160);
            while (n < t.len and n > 0 and (t[n] & 0xC0) == 0x80) n -= 1;
            return t[0..n];
        }
        return "";
    }

    // tool palette
    const pal_tools = [_]struct { tool: Tool, icon: ?icons.Icon }{
        .{ .tool = .text, .icon = null },
        .{ .tool = .pen, .icon = .pen },
        .{ .tool = .marker, .icon = .marker },
        .{ .tool = .eraser, .icon = .eraser },
    };
    const pal_colors = [_]theme.Ink{ .ink, .red, .orange, .yellow, .green, .blue, .purple };

    fn paletteRect(a: *const App) Rect {
        const cv = a.canvasRect();
        const n_tools: f32 = pal_tools.len;
        const n_cols: f32 = pal_colors.len;
        const w = a.u(8) + n_tools * a.u(30) + a.u(13) + n_cols * a.u(22) + a.u(6);
        const h = a.u(38);
        return .{ .x = @round(cv.x + (cv.w - w) / 2), .y = @round(cv.y + cv.h - h - a.u(16)), .w = @round(w), .h = h };
    }

    fn drawPalette(a: *App) void {
        const r = a.r;
        const th = &a.th;
        const pr = a.paletteRect();
        r.shadow(.{ .x = pr.x, .y = pr.y + a.u(3), .w = pr.w, .h = pr.h }, th.crust.alpha(if (th.paper) 0.18 else 0.55), pr.h / 2, a.u(10));
        r.border(pr, th.surface.alpha(0.97), th.surface1.alpha(0.9), 1, pr.h / 2);
        var x = pr.x + a.u(8);
        const bs = a.u(28);
        for (pal_tools) |t| {
            const rc: Rect = .{ .x = x, .y = pr.y + (pr.h - bs) / 2, .w = bs, .h = bs };
            const on = a.tool == t.tool;
            if (on) r.rectR(rc, th.surface2.alpha(0.9), bs / 2) else if (a.hover(rc)) r.rectR(rc, th.surface1.alpha(0.9), bs / 2);
            const col = if (on) (if (t.tool == .pen) th.ink(a.color) else if (t.tool == .marker) th.ink(a.marker_color) else th.fg) else th.subtext;
            if (t.icon) |ic| a.icon(ic, rc.x, rc.y, bs, col, false) else a.textIcon(rc.x, rc.y, bs, col);
            x += a.u(30);
        }
        x += a.u(4);
        r.rect(x, pr.y + a.u(9), 1, pr.h - a.u(18), th.surface2.alpha(0.8), 0);
        x += a.u(9);
        const cur = if (a.tool == .marker) a.marker_color else a.color;
        for (pal_colors) |ic| {
            const d = a.u(14);
            const rc: Rect = .{ .x = x + (a.u(22) - d) / 2, .y = pr.y + (pr.h - d) / 2, .w = d, .h = d };
            if (ic == cur and (a.tool == .pen or a.tool == .marker)) {
                r.border(rc.inset(-a.u(3)), th.surface.alpha(0), th.fg.alpha(0.85), 1.5, (d + a.u(6)) / 2);
            }
            r.rect(rc.x, rc.y, d, d, th.ink(ic), d / 2);
            x += a.u(22);
        }
    }

    // ------------------------------------------------------------ input: pointer

    pub fn cursor(a: *const App) Cursor {
        if (a.paletteRect().contains(a.mx, a.my)) return .pointer;
        if (a.mx < a.sidebarW()) return if (a.searchRect().contains(a.mx, a.my)) .text else .default;
        if (a.my < a.headerH()) return .default;
        return switch (a.tool) {
            .text => .text,
            .pen, .marker, .eraser => .crosshair,
        };
    }

    pub fn pointerMove(a: *App, x: f32, y: f32) void {
        a.mx = x;
        a.my = y;
        a.needs_frame = true;
        switch (a.drag) {
            .select => {
                const p = a.toPage(x, y);
                const pos = a.pg().hit(&a.d, p[0], p[1]);
                a.sel.head = pos;
                if (a.clicked.count == 2) a.extendWords();
                if (y > a.height - a.u(20)) a.scroll_target += a.u(14);
                if (y < a.headerH() + a.u(10)) a.scroll_target -= a.u(14);
            },
            .ink => {
                const p = a.toPage(x, y);
                a.builder.add(p[0], p[1], null);
            },
            .erase => a.eraseAt(x, y),
            else => {},
        }
    }

    pub fn button(a: *App, b: Button, down: bool, mods: Mods) void {
        a.needs_frame = true;
        if (!down) {
            a.endDrag();
            return;
        }
        if (b != .left) return;
        const x = a.mx;
        const y = a.my;
        const now = sys.nowMs();
        if (now - a.clicked.time < 400 and @abs(x - a.clicked.x) < 5 and @abs(y - a.clicked.y) < 5) a.clicked.count += 1 else a.clicked.count = 1;
        a.clicked.time = now;
        a.clicked.x = x;
        a.clicked.y = y;

        // palette
        const pr = a.paletteRect();
        if (pr.contains(x, y)) {
            a.paletteClick(x);
            return;
        }
        // sidebar
        if (x < a.sidebarW()) {
            a.sidebarClick(x, y);
            return;
        }
        a.search_focus = false;
        if (a.toggleRect().contains(x, y)) {
            a.sidebar = !a.sidebar;
            return;
        }
        if (a.newRect().contains(x, y)) {
            a.newNote();
            return;
        }
        if (y < a.headerH()) return;
        const p = a.toPage(x, y);
        switch (a.tool) {
            .text => a.textClick(p[0], p[1], mods),
            .pen, .marker => a.startInk(p[0], p[1], null, if (a.tool == .marker) .marker else .pen),
            .eraser => {
                a.d.begin(a.sel, .other);
                a.drag = .erase;
                a.eraseAt(x, y);
            },
        }
    }

    fn paletteClick(a: *App, x: f32) void {
        const pr = a.paletteRect();
        var bx = pr.x + a.u(8);
        for (pal_tools) |t| {
            if (x >= bx and x < bx + a.u(30)) {
                a.setTool(t.tool);
                return;
            }
            bx += a.u(30);
        }
        bx += a.u(13);
        for (pal_colors) |ic| {
            if (x >= bx and x < bx + a.u(22)) {
                if (a.tool == .marker) a.marker_color = ic else {
                    a.color = ic;
                    if (a.tool != .pen) a.setTool(.pen);
                }
                return;
            }
            bx += a.u(22);
        }
    }

    pub fn setTool(a: *App, t: Tool) void {
        a.tool = t;
        a.needs_frame = true;
        a.blink_epoch = sys.nowMs();
    }

    fn sidebarClick(a: *App, x: f32, y: f32) void {
        _ = x;
        if (a.searchRect().contains(a.mx, y)) {
            a.search_focus = true;
            a.search.caret = a.search.text.items.len;
            return;
        }
        a.search_focus = false;
        const rh = a.folderRowH();
        const ft = a.foldersTop();
        const nt = a.notesTop();
        if (y >= ft and y < nt - a.u(10)) {
            const row: usize = @intFromFloat((y - ft) / rh);
            if (row == 0) a.folder = null else if (row - 1 < a.st.folders.items.len) a.folder = row - 1 else a.makeFolder();
            a.list_scroll = 0;
            a.refilter();
            if (a.visible.items.len > 0) a.open(a.visible.items[0]) else a.newNote();
            return;
        }
        if (y >= nt) {
            const row: usize = @intFromFloat((y - nt + a.list_scroll) / a.noteRowH());
            if (row < a.visible.items.len) a.open(a.visible.items[row]);
        }
    }

    fn makeFolder(a: *App) void {
        var n: u32 = 1;
        var buf: [64]u8 = undefined;
        while (n < 100) : (n += 1) {
            const name = if (n == 1) "New Folder" else std.fmt.bufPrint(&buf, "New Folder {d}", .{n}) catch return;
            var taken = false;
            for (a.st.folders.items) |f| if (std.mem.eql(u8, f, name)) {
                taken = true;
            };
            if (taken) continue;
            a.st.createFolder(name) catch return;
            for (a.st.folders.items, 0..) |f, i| if (std.mem.eql(u8, f, name)) {
                a.folder = i;
            };
            return;
        }
    }

    fn textClick(a: *App, px: f32, py: f32, mods: Mods) void {
        const pos = a.pg().hit(&a.d, px, py);
        // checkbox?
        const b = &a.d.blocks.items[pos.block];
        if (b.attrs.kind == .check and a.clicked.count == 1) {
            const l = a.pg().lay(b);
            const top = a.pg().tops.items[pos.block];
            const ind = @as(f32, @floatFromInt(b.attrs.indent)) * 22 * layout.pt_px * a.scale;
            if (px >= ind - a.u(4) and px < l.text_x and py >= top and py < top + l.lines.items[0].y + l.lines.items[0].h) {
                a.d.begin(a.sel, .other);
                var at = b.attrs;
                at.checked = !at.checked;
                a.d.setAttrs(pos.block, at);
                a.d.commit(a.sel);
                a.changed();
                return;
            }
        }
        a.pending_style = null;
        a.goal_x = null;
        a.d.breakTyping();
        a.blink_epoch = sys.nowMs();
        switch (a.clicked.count) {
            1 => {
                if (mods.shift) a.sel.head = pos else a.sel = doc.Sel.caret(pos);
                a.drag = .select;
            },
            2 => {
                const w = layout.wordAt(a.gpa, b.text.items, pos.off);
                a.sel = .{ .anchor = .{ .block = pos.block, .off = w[0] }, .head = .{ .block = pos.block, .off = w[1] } };
                a.drag = .select;
            },
            else => {
                a.sel = .{ .anchor = .{ .block = pos.block, .off = 0 }, .head = .{ .block = pos.block, .off = b.len() } };
                a.drag = .none;
            },
        }
    }

    fn extendWords(a: *App) void {
        const h = a.sel.head;
        const b = &a.d.blocks.items[h.block];
        const w = layout.wordAt(a.gpa, b.text.items, h.off);
        if (a.sel.anchor.lt(h)) a.sel.head.off = w[1] else a.sel.head.off = w[0];
    }

    fn startInk(a: *App, px: f32, py: f32, pressure: ?f32, t: doc.Tool) void {
        a.builder.start(px, py, pressure, if (t == .marker) a.pen_width * 1.6 else a.pen_width, t);
        a.drag = .ink;
    }

    fn finishInk(a: *App) void {
        a.builder.finish();
        const pts = a.builder.points.items;
        if (pts.len == 0) return;
        // pin the stroke to the block at its top edge
        var miny: f32 = std.math.inf(f32);
        for (pts) |p| miny = @min(miny, p.y);
        const o = a.builder.origin;
        const bi = a.pg().blockAt(o[1] + miny);
        const b = &a.d.blocks.items[bi];
        const top = a.pg().tops.items[bi];
        a.d.begin(a.sel, .other);
        a.d.addStroke(.{
            .id = sys.newId(),
            .block = b.id,
            .x = o[0],
            .y = o[1] - top,
            .tool = a.builder.tool,
            .color = if (a.builder.tool == .marker) a.marker_color else a.color,
            .width = a.builder.width,
            .points = pts,
        }) catch {};
        a.d.commit(a.sel);
        a.changed();
    }

    fn eraseAt(a: *App, x: f32, y: f32) void {
        const p = a.toPage(x, y);
        const rad = a.u(7);
        var i: usize = a.d.strokes.items.len;
        while (i > 0) {
            i -= 1;
            const s = &a.d.strokes.items[i];
            const o = a.pg().strokeOrigin(&a.d, s);
            const lx = p[0] - o[0];
            const ly = p[1] - o[1];
            if (lx < s.bounds.x - rad or ly < s.bounds.y - rad or lx > s.bounds.x + s.bounds.w + rad or ly > s.bounds.y + s.bounds.h + rad) continue;
            const reach = if (s.tool == .marker) s.width * 3.2 else s.width * 0.6;
            if (ink.hits(s.points, reach, lx, ly, rad)) {
                a.d.deleteStroke(i) catch {};
                a.erased = true;
            }
        }
        a.needs_frame = true;
    }

    fn endDrag(a: *App) void {
        switch (a.drag) {
            .ink => a.finishInk(),
            .erase => {
                a.d.commit(a.sel);
                if (a.erased) a.changed();
                a.erased = false;
            },
            else => {},
        }
        a.drag = .none;
    }

    pub fn scrollBy(a: *App, dx: f32, dy: f32, smooth: bool) void {
        _ = dx;
        a.needs_frame = true;
        if (a.mx < a.sidebarW()) {
            a.list_scroll += dy;
            return;
        }
        a.scroll_target = std.math.clamp(a.scroll_target + dy, 0, a.maxScroll());
        if (!smooth) a.scroll = a.scroll_target;
    }

    /// Pen and eraser from a tablet. A pen always writes, whatever tool is chosen; the eraser
    /// end always erases (Apple Pencil behaviour).
    pub fn penDown(a: *App, kind: PenKind, x: f32, y: f32, pressure: f32) void {
        a.mx = x;
        a.my = y;
        if (x < a.sidebarW() or a.paletteRect().contains(x, y) or y < a.headerH()) {
            a.button(.left, true, .{});
            return;
        }
        const p = a.toPage(x, y);
        switch (kind) {
            .eraser => {
                a.d.begin(a.sel, .other);
                a.drag = .erase;
                a.eraseAt(x, y);
            },
            .pen => a.startInk(p[0], p[1], pressure, if (a.tool == .marker) .marker else .pen),
        }
        a.needs_frame = true;
    }

    pub fn penMove(a: *App, x: f32, y: f32, pressure: f32) void {
        a.mx = x;
        a.my = y;
        a.needs_frame = true;
        switch (a.drag) {
            .ink => {
                const p = a.toPage(x, y);
                a.builder.add(p[0], p[1], pressure);
            },
            .erase => a.eraseAt(x, y),
            .select => a.pointerMove(x, y),
            else => {},
        }
    }

    pub fn penUp(a: *App) void {
        a.endDrag();
        a.needs_frame = true;
    }

    // ------------------------------------------------------------ input: keyboard

    pub fn key(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
        a.needs_frame = true;
        a.blink_epoch = sys.nowMs();
        if (a.search_focus) return a.searchKey(sym, utf8, m);

        if (m.ctrl and !m.alt) {
            switch (sym) {
                c.XKB_KEY_n => return a.newNote(),
                c.XKB_KEY_f, c.XKB_KEY_k => {
                    a.search_focus = true;
                    a.sidebar = true;
                    a.search.caret = a.search.text.items.len;
                    return;
                },
                c.XKB_KEY_backslash => {
                    a.sidebar = !a.sidebar;
                    return;
                },
                c.XKB_KEY_s => return a.saveNow(),
                else => {},
            }
            if (m.shift and (sym == c.XKB_KEY_BackSpace or sym == c.XKB_KEY_Delete)) return a.deleteNote();
        }
        if (m.alt and !m.ctrl) {
            switch (sym) {
                c.XKB_KEY_t => return a.setTool(.text),
                c.XKB_KEY_p => return a.setTool(.pen),
                c.XKB_KEY_h => return a.setTool(.marker),
                c.XKB_KEY_e => return a.setTool(.eraser),
                else => {},
            }
        }
        if (sym == c.XKB_KEY_Escape) {
            if (a.tool != .text) a.setTool(.text) else if (!a.sel.empty()) {
                a.sel = doc.Sel.caret(a.sel.head);
            }
            return;
        }
        if (m.ctrl and (sym == c.XKB_KEY_z or sym == c.XKB_KEY_Z)) {
            const s = if (m.shift) a.d.redoOnce() else a.d.undoOnce();
            if (s) |v| a.sel = a.clampSel(v);
            a.changed();
            return;
        }
        if (m.ctrl and sym == c.XKB_KEY_y) {
            if (a.d.redoOnce()) |v| a.sel = a.clampSel(v);
            a.changed();
            return;
        }
        if (a.tool != .text) {
            if (sym == c.XKB_KEY_bracketleft) a.pen_width = @max(0.8, a.pen_width / 1.3);
            if (sym == c.XKB_KEY_bracketright) a.pen_width = @min(12, a.pen_width * 1.3);
            // typing returns to text
            if (utf8.len == 0 or m.ctrl) return;
            a.setTool(.text);
        }
        a.editKey(sym, utf8, m);
    }

    fn clampSel(a: *App, s: doc.Sel) doc.Sel {
        return .{ .anchor = a.clampPos(s.anchor), .head = a.clampPos(s.head) };
    }

    fn clampPos(a: *App, p: doc.Pos) doc.Pos {
        const bi = @min(p.block, @as(u32, @intCast(a.d.blocks.items.len - 1)));
        return .{ .block = bi, .off = @min(p.off, a.d.blocks.items[bi].len()) };
    }

    fn searchKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
        switch (sym) {
            c.XKB_KEY_Escape => {
                if (a.search.text.items.len > 0) a.search.clear() else a.search_focus = false;
            },
            c.XKB_KEY_Return, c.XKB_KEY_KP_Enter, c.XKB_KEY_Down => {
                a.search_focus = false;
                if (a.visible.items.len > 0) a.open(a.visible.items[0]);
                return;
            },
            c.XKB_KEY_BackSpace => a.search.backspace(),
            c.XKB_KEY_Left => if (a.search.caret > 0) {
                a.search.caret -= 1;
                while (a.search.caret > 0 and (a.search.text.items[a.search.caret] & 0xC0) == 0x80) a.search.caret -= 1;
            },
            c.XKB_KEY_Right => if (a.search.caret < a.search.text.items.len) {
                a.search.caret += 1;
                while (a.search.caret < a.search.text.items.len and (a.search.text.items[a.search.caret] & 0xC0) == 0x80) a.search.caret += 1;
            },
            else => if (utf8.len > 0 and !m.ctrl and utf8[0] >= 0x20) a.search.insert(a.gpa, utf8),
        }
        a.saveNow();
        a.refilter();
    }

    fn blk(a: *App, i: u32) *doc.Block {
        return &a.d.blocks.items[i];
    }

    /// Style for a byte typed at `pos`: the character before, without the marks that do not
    /// grow at their end (code, link) unless the caret is inside them.
    fn styleAt(a: *App, pos: doc.Pos) u8 {
        if (a.pending_style) |s| return s;
        const b = a.blk(pos.block);
        if (b.len() == 0) return 0;
        if (pos.off == 0) return b.styles.items[0] & ~@as(u8, 0b0101_0000);
        var s = b.styles.items[pos.off - 1];
        const next: u8 = if (pos.off < b.len()) b.styles.items[pos.off] else 0;
        const sticky_not: u8 = 0b0101_0000; // code | link
        s = (s & ~sticky_not) | (s & next & sticky_not);
        return s;
    }

    /// Deletes the selection (any number of blocks). Returns the caret.
    fn deleteSel(a: *App) !doc.Pos {
        const s0 = a.sel.start();
        const s1 = a.sel.end();
        if (s0.block == s1.block) {
            try a.d.replace(s0.block, s0.off, s1.off - s0.off, "", 0);
            return s0;
        }
        // where each block sat before the edit: ink on removed blocks keeps its place
        const n = s1.block - s0.block;
        const dys = try a.gpa.alloc(f32, n + 1);
        defer a.gpa.free(dys);
        const p = a.pg();
        for (dys, 0..) |*dy, i| dy.* = p.tops.items[s0.block + i] - p.tops.items[s0.block];
        // tail of the first block, head of the last, the blocks between, then join
        const first_len = a.blk(s0.block).len();
        try a.d.replace(s0.block, s0.off, first_len - s0.off, "", 0);
        try a.d.replace(s1.block, 0, s1.off, "", 0);
        const keep = a.blk(s0.block).id;
        var k = s1.block - 1;
        while (k > s0.block) : (k -= 1) try a.d.removeBlock(k, keep, dys[k - s0.block]);
        const dy_last = dys[n];
        try a.d.join(s0.block, dy_last);
        return s0;
    }

    fn insertText(a: *App, s: []const u8) void {
        a.d.begin(a.sel, .typing);
        defer a.d.commit(a.sel);
        var pos = a.sel.head;
        if (!a.sel.empty()) pos = a.deleteSel() catch return;
        const st = a.styleAt(pos);
        a.d.replace(pos.block, pos.off, 0, s, st) catch return;
        pos.off += @intCast(s.len);
        a.sel = doc.Sel.caret(pos);
        a.goal_x = null;
        if (std.mem.eql(u8, s, " ")) a.markdownShortcut();
        if (s.len == 1 and std.mem.indexOfScalar(u8, "*_`~=", s[0]) != null) a.inlineMarkdown();
        a.changed();
    }

    /// "# " heading, "- " or "* " bullet, "1. " number, "[] " checklist, "> " quote, "``` "
    /// code. Ctrl+Z right after takes the shortcut back (it is its own undo step).
    fn markdownShortcut(a: *App) void {
        const pos = a.sel.head;
        const b = a.blk(pos.block);
        if (b.attrs.kind == .code) return;
        const t = b.text.items[0..pos.off];
        const Rule = struct { pre: []const u8, kind: doc.Kind, checked: bool = false };
        const rules = [_]Rule{
            .{ .pre = "# ", .kind = .h1 },     .{ .pre = "## ", .kind = .h2 },     .{ .pre = "### ", .kind = .h3 },
            .{ .pre = "- ", .kind = .bullet }, .{ .pre = "* ", .kind = .bullet },  .{ .pre = "1. ", .kind = .number },
            .{ .pre = "[] ", .kind = .check }, .{ .pre = "[ ] ", .kind = .check }, .{ .pre = "[x] ", .kind = .check, .checked = true },
            .{ .pre = "> ", .kind = .quote },  .{ .pre = "``` ", .kind = .code },
        };
        for (rules) |rule| {
            if (!std.mem.eql(u8, t, rule.pre)) continue;
            a.d.commit(a.sel);
            a.d.begin(a.sel, .other);
            a.d.replace(pos.block, 0, @intCast(rule.pre.len), "", 0) catch return;
            var at = b.attrs;
            at.kind = rule.kind;
            at.checked = rule.checked;
            a.d.setAttrs(pos.block, at);
            a.sel = doc.Sel.caret(.{ .block = pos.block, .off = 0 });
            a.d.commit(a.sel);
            a.d.begin(a.sel, .other);
            return;
        }
    }

    /// Closing an inline mark formats it, as in Typora and Bear: **bold**, __bold__, *italic*,
    /// _italic_, `code`, ~~strike~~, ==highlight==. Ctrl+Z gives the characters back.
    fn inlineMarkdown(a: *App) void {
        const pos = a.sel.head;
        const b = a.blk(pos.block);
        if (b.attrs.kind == .code) return;
        const t = b.text.items[0..pos.off];
        const S = font.Style;
        const Rule = struct { d: []const u8, mask: u8 };
        const rules = [_]Rule{
            .{ .d = "**", .mask = S.bits(.{ .bold = true }) },
            .{ .d = "__", .mask = S.bits(.{ .bold = true }) },
            .{ .d = "~~", .mask = S.bits(.{ .strike = true }) },
            .{ .d = "==", .mask = S.bits(.{ .highlight = true }) },
            .{ .d = "*", .mask = S.bits(.{ .italic = true }) },
            .{ .d = "_", .mask = S.bits(.{ .italic = true }) },
            .{ .d = "`", .mask = S.bits(.{ .code = true }) },
        };
        for (rules) |rule| {
            const d = rule.d;
            if (!std.mem.endsWith(u8, t, d)) continue;
            const close = t.len - d.len;
            // a single delimiter right after the same character is half of a double one
            if (d.len == 1 and close > 0 and t[close - 1] == d[0]) continue;
            // inside inline code nothing else formats
            if (close > 0 and b.styles.items[close - 1] & S.bits(.{ .code = true }) != 0) return;
            const start = std.mem.lastIndexOf(u8, t[0..close], d) orelse continue;
            if (d.len == 1 and start > 0 and t[start - 1] == d[0]) continue;
            const body = t[start + d.len .. close];
            if (body.len == 0 or body[0] == ' ' or body[body.len - 1] == ' ') continue;
            // snake_case and 2*3*4 stay as typed
            if ((d[0] == '_' or d[0] == '*') and start > 0 and std.ascii.isAlphanumeric(t[start - 1])) continue;
            a.d.commit(a.sel);
            a.d.begin(a.sel, .other);
            const o: u32 = @intCast(start);
            const cl: u32 = @intCast(close);
            const dl: u32 = @intCast(d.len);
            a.d.replace(pos.block, cl, dl, "", 0) catch return;
            a.d.replace(pos.block, o, dl, "", 0) catch return;
            const end = cl - dl;
            a.d.restyle(pos.block, o, end, rule.mask, true) catch return;
            a.sel = doc.Sel.caret(.{ .block = pos.block, .off = end });
            // typing on after the mark is plain again
            a.pending_style = b.styles.items[end - 1] & ~rule.mask;
            a.d.commit(a.sel);
            a.d.begin(a.sel, .other);
            return;
        }
    }

    fn enter(a: *App, soft: bool) void {
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        var pos = a.sel.head;
        if (!a.sel.empty()) pos = a.deleteSel() catch return;
        const b = a.blk(pos.block);
        if (soft or (b.attrs.kind == .code and !(pos.off == b.len() and b.len() > 0 and b.text.items[b.len() - 1] == '\n'))) {
            a.d.replace(pos.block, pos.off, 0, "\n", a.styleAt(pos)) catch return;
            a.sel = doc.Sel.caret(.{ .block = pos.block, .off = pos.off + 1 });
            a.changed();
            return;
        }
        if (b.attrs.kind == .code) {
            // Enter on an empty last line leaves the code block
            a.d.replace(pos.block, pos.off - 1, 1, "", 0) catch return;
            pos.off -= 1;
        }
        // Enter on an empty list item leaves the list (or steps out one level)
        if ((b.attrs.kind.isList() or b.attrs.kind == .quote) and b.len() == 0) {
            var at = b.attrs;
            if (at.indent > 0) at.indent -= 1 else at.kind = .p;
            at.checked = false;
            a.d.setAttrs(pos.block, at);
            a.changed();
            return;
        }
        var next = b.attrs;
        next.checked = false;
        if (next.kind == .h1 or next.kind == .h2 or next.kind == .h3 or next.kind == .code) next = .{};
        // Enter at the very start of a non-empty block pushes it down instead
        if (pos.off == 0 and b.len() > 0) {
            _ = a.d.insertBlock(pos.block, if (b.attrs.kind.isList()) next else .{}, "") catch return;
            a.sel = doc.Sel.caret(.{ .block = pos.block + 1, .off = 0 });
        } else {
            a.d.split(pos.block, pos.off, next) catch return;
            a.sel = doc.Sel.caret(.{ .block = pos.block + 1, .off = 0 });
        }
        a.goal_x = null;
        a.changed();
    }

    fn backspace(a: *App, word: bool) void {
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        if (!a.sel.empty()) {
            const p = a.deleteSel() catch return;
            a.sel = doc.Sel.caret(p);
            a.changed();
            return;
        }
        const pos = a.sel.head;
        const b = a.blk(pos.block);
        if (pos.off == 0) {
            // at a block start: drop the block's type first, then join with the block above
            if (b.attrs.kind != .p or b.attrs.indent > 0) {
                var at = b.attrs;
                if (at.indent > 0 and at.kind.isList()) at.indent -= 1 else at = .{};
                a.d.setAttrs(pos.block, at);
            } else if (pos.block > 0) {
                const prev = pos.block - 1;
                const plen = a.blk(prev).len();
                const dy = a.pg().tops.items[pos.block] - a.pg().tops.items[prev];
                a.d.join(prev, dy) catch return;
                a.sel = doc.Sel.caret(.{ .block = prev, .off = plen });
            }
            a.changed();
            return;
        }
        const l = a.pg().lay(b);
        const from = if (word) layout.wordLeft(a.gpa, b.text.items, pos.off) else l.stepLeft(pos.off);
        a.d.replace(pos.block, from, pos.off - from, "", 0) catch return;
        a.sel = doc.Sel.caret(.{ .block = pos.block, .off = from });
        a.changed();
    }

    fn deleteFwd(a: *App, word: bool) void {
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        if (!a.sel.empty()) {
            const p = a.deleteSel() catch return;
            a.sel = doc.Sel.caret(p);
            a.changed();
            return;
        }
        const pos = a.sel.head;
        const b = a.blk(pos.block);
        if (pos.off >= b.len()) {
            if (pos.block + 1 < a.d.blocks.items.len) {
                const dy = a.pg().tops.items[pos.block + 1] - a.pg().tops.items[pos.block];
                a.d.join(pos.block, dy) catch return;
            }
            a.changed();
            return;
        }
        const l = a.pg().lay(b);
        const to = if (word) layout.wordRight(a.gpa, b.text.items, pos.off) else l.stepRight(pos.off);
        a.d.replace(pos.block, pos.off, to - pos.off, "", 0) catch return;
        a.changed();
    }

    fn setKind(a: *App, kind: doc.Kind) void {
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        const s0 = a.sel.start().block;
        const s1 = a.sel.end().block;
        // toggling: if every block already has the kind, go back to paragraphs
        var all = true;
        var i = s0;
        while (i <= s1) : (i += 1) if (a.blk(i).attrs.kind != kind) {
            all = false;
        };
        i = s0;
        while (i <= s1) : (i += 1) {
            var at = a.blk(i).attrs;
            at.kind = if (all) .p else kind;
            if (at.kind != .check) at.checked = false;
            a.d.setAttrs(i, at);
        }
        a.changed();
    }

    fn indent(a: *App, by: i32) void {
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        var i = a.sel.start().block;
        while (i <= a.sel.end().block) : (i += 1) {
            var at = a.blk(i).attrs;
            const n = std.math.clamp(@as(i32, at.indent) + by, 0, 8);
            at.indent = @intCast(n);
            a.d.setAttrs(i, at);
        }
        a.changed();
    }

    fn toggleStyle(a: *App, mask: u8) void {
        if (a.sel.empty()) {
            const cur = a.styleAt(a.sel.head);
            a.pending_style = cur ^ mask;
            return;
        }
        const s0 = a.sel.start();
        const s1 = a.sel.end();
        // on if any selected byte lacks it
        var on = false;
        var bi = s0.block;
        while (bi <= s1.block) : (bi += 1) {
            const b = a.blk(bi);
            const from = if (bi == s0.block) s0.off else 0;
            const to = if (bi == s1.block) s1.off else b.len();
            for (b.styles.items[from..to]) |s| if (s & mask == 0) {
                on = true;
            };
        }
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        bi = s0.block;
        while (bi <= s1.block) : (bi += 1) {
            const b = a.blk(bi);
            const from = if (bi == s0.block) s0.off else 0;
            const to = if (bi == s1.block) s1.off else b.len();
            a.d.restyle(bi, from, to, mask, on) catch {};
        }
        a.changed();
    }

    fn moveTo(a: *App, p: doc.Pos, extend: bool) void {
        if (extend) a.sel.head = p else a.sel = doc.Sel.caret(p);
        a.pending_style = null;
        a.d.breakTyping();
        a.revealCaret();
    }

    fn revealCaret(a: *App) void {
        const cb = a.pg().caretBox(&a.d, a.sel.head);
        const vh = a.viewH();
        if (cb.y - a.scroll_target < a.u(20)) a.scroll_target = cb.y - a.u(20);
        if (cb.y + cb.h - a.scroll_target > vh - a.u(70)) a.scroll_target = cb.y + cb.h - vh + a.u(70);
        a.scroll_target = std.math.clamp(a.scroll_target, 0, a.maxScroll());
    }

    fn vertical(a: *App, dir: i32, extend: bool) void {
        const h = a.sel.head;
        const b = a.blk(h.block);
        const l = a.pg().lay(b);
        const cr = l.caretAt(h.off);
        const gx = a.goal_x orelse (l.text_x + cr.x);
        a.goal_x = gx;
        var bi = h.block;
        var li: i32 = @as(i32, @intCast(cr.line)) + dir;
        if (li < 0) {
            if (bi == 0) return a.moveTo(.{ .block = 0, .off = 0 }, extend);
            bi -= 1;
            li = @as(i32, @intCast(a.pg().lay(a.blk(bi)).lines.items.len)) - 1;
        } else if (li >= l.lines.items.len) {
            if (bi + 1 >= a.d.blocks.items.len) return a.moveTo(.{ .block = bi, .off = b.len() }, extend);
            bi += 1;
            li = 0;
        }
        const tl = a.pg().lay(a.blk(bi));
        const ln = tl.lines.items[@intCast(li)];
        const off = tl.hit(gx - tl.text_x, ln.y + 1);
        const saved = a.goal_x;
        a.moveTo(.{ .block = bi, .off = off }, extend);
        a.goal_x = saved;
    }

    fn lineEdge(a: *App, end: bool, extend: bool) void {
        const h = a.sel.head;
        const b = a.blk(h.block);
        const l = a.pg().lay(b);
        const ln = l.lines.items[l.caretAt(h.off).line];
        const last = l.caretAt(h.off).line + 1 == l.lines.items.len;
        var off = if (end) (if (last) b.len() else ln.byte1) else ln.byte0;
        // the end of a wrapped line sits before its trailing space
        if (end and !last and off > ln.byte0 and b.text.items[off - 1] == ' ') off -= 1;
        a.moveTo(.{ .block = h.block, .off = off }, extend);
        a.goal_x = null;
    }

    fn horizontal(a: *App, dir: i32, word: bool, extend: bool) void {
        a.goal_x = null;
        if (!extend and !a.sel.empty()) {
            return a.moveTo(if (dir < 0) a.sel.start() else a.sel.end(), false);
        }
        const h = a.sel.head;
        const b = a.blk(h.block);
        const l = a.pg().lay(b);
        if (dir < 0) {
            if (h.off == 0) {
                if (h.block > 0) a.moveTo(.{ .block = h.block - 1, .off = a.blk(h.block - 1).len() }, extend);
                return;
            }
            a.moveTo(.{ .block = h.block, .off = if (word) layout.wordLeft(a.gpa, b.text.items, h.off) else l.stepLeft(h.off) }, extend);
        } else {
            if (h.off >= b.len()) {
                if (h.block + 1 < a.d.blocks.items.len) a.moveTo(.{ .block = h.block + 1, .off = 0 }, extend);
                return;
            }
            a.moveTo(.{ .block = h.block, .off = if (word) layout.wordRight(a.gpa, b.text.items, h.off) else l.stepRight(h.off) }, extend);
        }
    }

    fn editKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
        const ext = m.shift;
        if (m.ctrl) {
            switch (sym) {
                c.XKB_KEY_a => {
                    const last: u32 = @intCast(a.d.blocks.items.len - 1);
                    a.sel = .{ .anchor = .{ .block = 0, .off = 0 }, .head = .{ .block = last, .off = a.blk(last).len() } };
                    return;
                },
                c.XKB_KEY_b => return a.toggleStyle(font.Style.bits(.{ .bold = true })),
                c.XKB_KEY_i => return a.toggleStyle(font.Style.bits(.{ .italic = true })),
                c.XKB_KEY_u => return a.toggleStyle(font.Style.bits(.{ .underline = true })),
                c.XKB_KEY_e => return a.toggleStyle(font.Style.bits(.{ .code = true })),
                c.XKB_KEY_X => return a.toggleStyle(font.Style.bits(.{ .strike = true })),
                c.XKB_KEY_H => return a.toggleStyle(font.Style.bits(.{ .highlight = true })),
                c.XKB_KEY_x => if (!ext) return a.cut(),
                c.XKB_KEY_c, c.XKB_KEY_C => return a.copy(),
                c.XKB_KEY_1 => return a.setKind(.h1),
                c.XKB_KEY_2 => return a.setKind(.h2),
                c.XKB_KEY_3 => return a.setKind(.h3),
                c.XKB_KEY_0 => return a.setKind(.p),
                c.XKB_KEY_L => return a.setKind(.check),
                c.XKB_KEY_ampersand, c.XKB_KEY_7 => if (ext) return a.setKind(.number),
                c.XKB_KEY_asterisk, c.XKB_KEY_8 => if (ext) return a.setKind(.bullet),
                c.XKB_KEY_greater, c.XKB_KEY_period => if (ext) return a.setKind(.quote),
                c.XKB_KEY_Return => {
                    // Ctrl+Enter ticks a checklist item
                    const b = a.blk(a.sel.head.block);
                    if (b.attrs.kind == .check) {
                        a.d.begin(a.sel, .other);
                        var at = b.attrs;
                        at.checked = !at.checked;
                        a.d.setAttrs(a.sel.head.block, at);
                        a.d.commit(a.sel);
                        a.changed();
                    }
                    return;
                },
                c.XKB_KEY_Left => return a.horizontal(-1, true, ext),
                c.XKB_KEY_Right => return a.horizontal(1, true, ext),
                c.XKB_KEY_Home => return a.moveTo(.{ .block = 0, .off = 0 }, ext),
                c.XKB_KEY_End => {
                    const last: u32 = @intCast(a.d.blocks.items.len - 1);
                    return a.moveTo(.{ .block = last, .off = a.blk(last).len() }, ext);
                },
                c.XKB_KEY_BackSpace => return a.backspace(true),
                c.XKB_KEY_Delete => return a.deleteFwd(true),
                else => return,
            }
            return;
        }
        switch (sym) {
            c.XKB_KEY_Left => return a.horizontal(-1, false, ext),
            c.XKB_KEY_Right => return a.horizontal(1, false, ext),
            c.XKB_KEY_Up => return a.vertical(-1, ext),
            c.XKB_KEY_Down => return a.vertical(1, ext),
            c.XKB_KEY_Home => return a.lineEdge(false, ext),
            c.XKB_KEY_End => return a.lineEdge(true, ext),
            c.XKB_KEY_Page_Up, c.XKB_KEY_Page_Down => {
                const dir: f32 = if (sym == c.XKB_KEY_Page_Up) -1 else 1;
                const cb = a.pg().caretBox(&a.d, a.sel.head);
                const p = a.pg().hit(&a.d, cb.x, cb.y + dir * a.viewH() * 0.85);
                a.scroll_target += dir * a.viewH() * 0.85;
                return a.moveTo(p, ext);
            },
            c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => return a.enter(ext),
            c.XKB_KEY_BackSpace => return a.backspace(false),
            c.XKB_KEY_Delete => return a.deleteFwd(false),
            c.XKB_KEY_Tab, c.XKB_KEY_ISO_Left_Tab => {
                const b = a.blk(a.sel.head.block);
                if (b.attrs.kind.isList() or !a.sel.empty() and a.sel.start().block != a.sel.end().block) return a.indent(if (ext) -1 else 1);
                if (!ext) a.insertText("\t");
                return;
            },
            else => {},
        }
        if (utf8.len > 0 and utf8[0] >= 0x20 and utf8[0] != 0x7f and !m.alt) {
            a.insertText(utf8);
            a.revealCaret();
        }
    }

    // ------------------------------------------------------------ clipboard

    fn selectedText(a: *App) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        const s0 = a.sel.start();
        const s1 = a.sel.end();
        var bi = s0.block;
        while (bi <= s1.block) : (bi += 1) {
            const b = a.blk(bi);
            const from = if (bi == s0.block) s0.off else 0;
            const to = if (bi == s1.block) s1.off else b.len();
            if (bi > s0.block) try out.append(a.gpa, '\n');
            try out.appendSlice(a.gpa, b.text.items[from..to]);
        }
        return out.toOwnedSlice(a.gpa);
    }

    fn copy(a: *App) void {
        if (a.sel.empty()) return;
        const t = a.selectedText() catch return;
        if (a.clipboard_out) |old| a.gpa.free(old);
        a.clipboard_out = t;
        // a rich copy for pasting back into lekha with block types and styles
        if (a.clip_text) |old| a.gpa.free(old);
        a.clip_text = a.gpa.dupe(u8, t) catch null;
        if (a.clip_doc) |*cd| cd.deinit();
        a.clip_doc = a.sliceDoc() catch null;
    }

    fn cut(a: *App) void {
        if (a.sel.empty()) return;
        a.copy();
        a.backspace(false);
    }

    fn sliceDoc(a: *App) !doc.Doc {
        var d = doc.Doc.init(a.gpa);
        errdefer d.deinit();
        const s0 = a.sel.start();
        const s1 = a.sel.end();
        var bi = s0.block;
        while (bi <= s1.block) : (bi += 1) {
            const b = a.blk(bi);
            const from = if (bi == s0.block) s0.off else 0;
            const to = if (bi == s1.block) s1.off else b.len();
            var nb: doc.Block = .{ .id = sys.newId(), .attrs = b.attrs };
            try nb.text.appendSlice(a.gpa, b.text.items[from..to]);
            try nb.styles.appendSlice(a.gpa, b.styles.items[from..to]);
            try d.blocks.append(a.gpa, nb);
        }
        return d;
    }

    /// Pastes text. Text that lekha copied itself comes back with its block types and styles;
    /// anything else arrives as plain text, one block per line (no foreign fonts, ever).
    pub fn paste(a: *App, t: []const u8) void {
        if (a.search_focus) {
            for (t) |ch| if (ch == '\n') return;
            a.search.insert(a.gpa, t);
            a.refilter();
            a.needs_frame = true;
            return;
        }
        if (!std.unicode.utf8ValidateSlice(t)) return;
        if (a.tool != .text) a.setTool(.text);
        const rich = if (a.clip_text) |ct| std.mem.eql(u8, ct, t) and a.clip_doc != null else false;
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        var pos = a.sel.head;
        if (!a.sel.empty()) pos = a.deleteSel() catch return;
        var lines: std.ArrayList([]const u8) = .empty;
        defer lines.deinit(a.gpa);
        var it = std.mem.splitScalar(u8, t, '\n');
        while (it.next()) |ln| lines.append(a.gpa, std.mem.trimEnd(u8, ln, "\r")) catch return;
        const base_style = a.styleAt(pos);
        for (lines.items, 0..) |ln, i| {
            if (i > 0) {
                a.d.split(pos.block, pos.off, if (rich) a.clip_doc.?.blocks.items[i].attrs else a.blk(pos.block).attrs) catch return;
                pos = .{ .block = pos.block + 1, .off = 0 };
            }
            if (rich and i < a.clip_doc.?.blocks.items.len) {
                const src = &a.clip_doc.?.blocks.items[i];
                a.d.replaceStyled(pos.block, pos.off, 0, src.text.items, src.styles.items) catch return;
                if (i == 0 and pos.off == 0 and a.blk(pos.block).len() == src.len()) a.d.setAttrs(pos.block, src.attrs);
            } else a.d.replace(pos.block, pos.off, 0, ln, base_style & ~@as(u8, 0b0100_0000)) catch return;
            pos.off += @intCast(ln.len);
        }
        a.sel = doc.Sel.caret(pos);
        a.changed();
        a.revealCaret();
    }

    pub fn takeClipboard(a: *App) ?[]u8 {
        const t = a.clipboard_out orelse return null;
        a.clipboard_out = null;
        return t;
    }

    pub fn reloadTheme(a: *App) void {
        a.th = theme.load(a.gpa);
        a.needs_frame = true;
    }
};

/// "12 December 2026 at 15:30" (long) or "15:30" today / "Yesterday" / "12/12/2026" (short).
pub fn formatDate(buf: []u8, ms: i64, long: bool) []const u8 {
    var t: c.time_t = @intCast(@divTrunc(ms, 1000));
    var tm: c.struct_tm = undefined;
    _ = c.localtime_r(&t, &tm);
    var now_t: c.time_t = @intCast(@divTrunc(sys.wallMs(), 1000));
    var now: c.struct_tm = undefined;
    _ = c.localtime_r(&now_t, &now);
    const months = [_][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };
    const mon: usize = @intCast(@max(0, @min(11, tm.tm_mon)));
    const day: u32 = @intCast(@max(0, tm.tm_mday));
    const hour: u32 = @intCast(@max(0, tm.tm_hour));
    const min: u32 = @intCast(@max(0, tm.tm_min));
    const year: u32 = @intCast(@max(0, tm.tm_year + 1900));
    if (long) return std.fmt.bufPrint(buf, "{d} {s} {d} at {d:0>2}:{d:0>2}", .{ day, months[mon], year, hour, min }) catch "";
    if (tm.tm_year == now.tm_year and tm.tm_yday == now.tm_yday) return std.fmt.bufPrint(buf, "{d:0>2}:{d:0>2}", .{ hour, min }) catch "";
    if (tm.tm_year == now.tm_year and tm.tm_yday + 1 == now.tm_yday) return "Yesterday";
    return std.fmt.bufPrint(buf, "{d:0>2}/{d:0>2}/{d}", .{ day, mon + 1, year }) catch "";
}
