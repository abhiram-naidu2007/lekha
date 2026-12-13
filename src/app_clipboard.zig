const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const sys = app.sys;
const doc = app.doc;
const ink = app.ink;
const theme = app.theme;
const diagram = app.diagram;
const images_mod = app.images_mod;
const table = app.table;
const init = App.init;
const deinit = App.deinit;
const pg = App.pg;
const refilter = App.refilter;
const changed = App.changed;
const text = App.text;
const refreshQuick = App.refreshQuick;
const setTool = App.setTool;
const findRefresh = App.findRefresh;
const blk = App.blk;
const styleAt = App.styleAt;
const deleteSel = App.deleteSel;
const insertText = App.insertText;
const backspace = App.backspace;
const makeTable = App.makeTable;
const asTable = App.asTable;
const makeChart = App.makeChart;
const indent = App.indent;
const revealCaret = App.revealCaret;

// ------------------------------------------------------------ clipboard

pub fn selectedText(a: *App) ![]u8 {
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

/// Copies the selection; with nothing selected, the whole paragraph (pasted back as a
/// paragraph of its own, above the caret's, like line copy in code editors).
pub fn copy(a: *App) void {
    if (a.pdfSelectedText()) |pt| {
        if (a.clipboard_out) |old| a.gpa.free(old);
        a.clipboard_out = pt;
        if (a.clip_text) |old| a.gpa.free(old);
        a.clip_text = a.gpa.dupe(u8, pt) catch null;
        return;
    }
    a.clip_whole = a.sel.empty();
    const saved = a.sel;
    if (a.clip_whole) {
        const bi = a.sel.head.block;
        a.sel = .{ .anchor = .{ .block = bi, .off = 0 }, .head = .{ .block = bi, .off = a.blk(bi).len() } };
    }
    defer a.sel = saved;
    var t = a.selectedText() catch return;
    if (a.clip_whole) {
        t = a.gpa.realloc(t, t.len + 1) catch return;
        t[t.len - 1] = '\n';
    }
    if (a.clipboard_out) |old| a.gpa.free(old);
    a.clipboard_out = t;
    // a rich copy for pasting back into lekha with block types and styles
    if (a.clip_text) |old| a.gpa.free(old);
    a.clip_text = a.gpa.dupe(u8, t) catch null;
    if (a.clip_doc) |*cd| cd.deinit();
    a.clip_doc = a.sliceDoc() catch null;
    if (a.clip_dir) |old| a.gpa.free(old);
    a.clip_dir = if (a.note) |i| a.gpa.dupe(u8, a.st.notes.items[i].dir) catch null else null;
}

/// Pictures in the rich copy follow it into this note.
pub fn bringPictures(a: *App) void {
    const from = a.clip_dir orelse return;
    const cd = a.clip_doc orelse return;
    const i = a.note orelse return;
    const to = a.st.notes.items[i].dir;
    if (std.mem.eql(u8, from, to)) return;
    for (cd.blocks.items) |b| if (b.attrs.kind == .image) {
        var pa: [4096]u8 = undefined;
        var pb: [4096]u8 = undefined;
        const src = images_mod.fileName(&pa, from, b.attrs.media) catch continue;
        const dst = images_mod.fileName(&pb, to, b.attrs.media) catch continue;
        if (sys.exists(dst)) continue;
        const data = sys.readFile(a.gpa, src, 256 << 20) catch continue;
        defer a.gpa.free(data);
        sys.writeAtomic(dst, data) catch |e| a.ioFail("copy a picture", e);
    };
}

/// Pictures no block shows any more (deleted, or undone and then the note closed) go to
/// the trash, unless a copy still holds them.
pub fn sweepPictures(a: *App) void {
    const i = a.note orelse return;
    const dir = a.st.notes.items[i].dir;
    const entries = sys.listDir(a.gpa, dir) catch return;
    defer sys.freeEntries(a.gpa, entries);
    for (entries) |e| {
        if (e.dir or e.name.len != 20 or !std.mem.endsWith(u8, e.name, ".png")) continue;
        const id = std.fmt.parseInt(u64, e.name[0..16], 16) catch continue;
        var used = false;
        for (a.d.blocks.items) |b| if (b.attrs.kind == .image and b.attrs.media == id) {
            used = true;
        };
        if (a.clip_doc) |cd| for (cd.blocks.items) |b| if (b.attrs.kind == .image and b.attrs.media == id) {
            used = true;
        };
        if (used) continue;
        var pa: [4096]u8 = undefined;
        var pb: [4096]u8 = undefined;
        const src = std.fmt.bufPrint(&pa, "{s}/{s}", .{ dir, e.name }) catch continue;
        const tdir = std.fmt.bufPrint(&pb, "{s}/.trash", .{a.st.root}) catch continue;
        sys.makePath(tdir) catch continue;
        var pc: [4096]u8 = undefined;
        const stem = std.fs.path.basename(dir);
        const dst = std.fmt.bufPrint(&pc, "{s}/{s}-{s}", .{ tdir, stem[0 .. stem.len - ".lekha".len], e.name }) catch continue;
        sys.rename(src, dst) catch |err| a.ioFail("move a picture", err);
    }
}

pub fn cut(a: *App) void {
    a.copy();
    if (!a.clip_whole) return a.backspace(false);
    // the whole paragraph goes; its ink moves to the paragraph that takes its place
    const bi = a.sel.head.block;
    a.d.begin(a.sel, .other);
    defer a.d.commit(a.sel);
    if (a.d.blocks.items.len == 1) {
        a.d.replace(0, 0, a.blk(0).len(), "", 0) catch return;
        a.d.setAttrs(0, .{});
        a.sel = .{};
    } else {
        const p = a.pg();
        const other: u32 = if (bi + 1 < a.d.blocks.items.len) bi + 1 else bi - 1;
        const dy = p.tops.items[bi] - p.tops.items[other];
        a.d.removeBlock(bi, a.blk(other).id, dy) catch return;
        const nb = @min(bi, @as(u32, @intCast(a.d.blocks.items.len - 1)));
        a.sel = doc.Sel.caret(.{ .block = nb, .off = 0 });
    }
    a.changed();
}

/// Moves the selected blocks (with the items nested under them) past the neighbouring
/// item, as in outliners. Ink pinned to them moves along.
pub fn moveBlocks(a: *App, dir: i32) void {
    const n: u32 = @intCast(a.d.blocks.items.len);
    const s0 = a.sel.start().block;
    var e = a.sel.end().block; // last block of the unit
    const ind = a.blk(s0).attrs.indent;
    while (e + 1 < n and a.blk(e + 1).attrs.indent > ind and a.blk(e + 1).attrs.kind.isList()) e += 1;
    const count = e - s0 + 1;
    var to: u32 = undefined;
    if (dir < 0) {
        if (s0 == 0) return;
        var j = s0 - 1;
        while (j > 0 and a.blk(j).attrs.indent > ind) j -= 1;
        to = j;
    } else {
        if (e + 1 >= n) return;
        const f = e + 1;
        var last = f;
        const find = a.blk(f).attrs.indent;
        while (last + 1 < n and a.blk(last + 1).attrs.indent > find and a.blk(last + 1).attrs.kind.isList()) last += 1;
        to = s0 + (last - f + 1);
    }
    a.d.begin(a.sel, .other);
    a.d.moveBlocks(s0, count, to) catch {};
    const delta: i64 = @as(i64, to) - @as(i64, s0);
    a.sel.anchor.block = @intCast(@as(i64, a.sel.anchor.block) + delta);
    a.sel.head.block = @intCast(@as(i64, a.sel.head.block) + delta);
    a.d.commit(a.sel);
    a.changed();
    a.revealCaret();
}

pub fn sliceDoc(a: *App) !doc.Doc {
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
/// Mermaid text (bare, or in a ```mermaid fence): pasted, it becomes a diagram block.
pub fn mermaidOf(t: []const u8) ?[]const u8 {
    var body = std.mem.trim(u8, t, " \t\r\n");
    if (std.mem.startsWith(u8, body, "```mermaid")) {
        body = body["```mermaid".len..];
        if (std.mem.endsWith(u8, body, "```")) body = body[0 .. body.len - 3];
        body = std.mem.trim(u8, body, " \t\r\n");
    } else if (std.mem.indexOfScalar(u8, body, '\n') == null) return null;
    const first = std.mem.trim(u8, body[0 .. std.mem.indexOfScalar(u8, body, '\n') orelse body.len], " \t\r");
    const words = [_][]const u8{ "graph ", "flowchart ", "flowchart", "sequenceDiagram", "mindmap", "gantt", "timeline", "sankey-beta", "classDiagram", "erDiagram", "stateDiagram" };
    for (words) |w| if (std.mem.startsWith(u8, first, w)) {
        if (std.mem.indexOfScalar(u8, body, '\r') != null) return null;
        return body;
    };
    return null;
}

pub fn mathPaste(t: []const u8) ?[]const u8 {
    const body = std.mem.trim(u8, t, " \t\r\n");
    if (body.len < 5) return null;
    if (std.mem.startsWith(u8, body, "$$") and std.mem.endsWith(u8, body, "$$")) return std.mem.trim(u8, body[2 .. body.len - 2], " \t\r\n");
    if (std.mem.startsWith(u8, body, "\\[") and std.mem.endsWith(u8, body, "\\]")) return std.mem.trim(u8, body[2 .. body.len - 2], " \t\r\n");
    return null;
}

pub fn paste(a: *App, t: []const u8, plain: bool) void {
    if (a.rewind != null) return;
    if (a.find) |*f| if (f.focus) {
        for (t) |ch| if (ch == '\n') return;
        (if (f.in_repl) &f.repl else &f.query).insert(a.gpa, t);
        a.findRefresh(true);
        a.needs_frame = true;
        return;
    };
    if (a.quick) |*q| {
        for (t) |ch| if (ch == '\n') return;
        q.query.insert(a.gpa, t);
        a.refreshQuick();
        a.needs_frame = true;
        return;
    }
    if (a.search_focus) {
        for (t) |ch| if (ch == '\n') return;
        a.search.insert(a.gpa, t);
        a.refilter();
        a.needs_frame = true;
        return;
    }
    if (!std.unicode.utf8ValidateSlice(t)) return;
    if (a.tool != .text) a.setTool(.text);
    if (a.blk(a.sel.head.block).attrs.kind == .table or a.blk(a.sel.head.block).attrs.kind == .chart) {
        // into a table the text goes as it is: its tabs and lines become cells and rows;
        // into a chart or diagram it stays one block of data
        var clean: std.ArrayList(u8) = .empty;
        defer clean.deinit(a.gpa);
        for (std.mem.trimEnd(u8, t, "\r\n")) |ch| if (ch != '\r') clean.append(a.gpa, ch) catch return;
        a.insertText(clean.items);
        return;
    }
    if (mermaidOf(t)) |src| {
        const b = a.blk(a.sel.head.block);
        if (a.sel.empty() and b.attrs.kind != .code and b.attrs.kind != .chart) {
            a.makeChart(src);
            return;
        }
    }
    if (mathPaste(t)) |body| {
        const b = a.blk(a.sel.head.block);
        if (a.sel.empty() and b.attrs.kind != .code and b.attrs.kind != .chart) {
            var mb: std.ArrayList(u8) = .empty;
            defer mb.deinit(a.gpa);
            mb.appendSlice(a.gpa, "math ") catch return;
            mb.appendSlice(a.gpa, body) catch return;
            a.makeChart(mb.items);
            return;
        }
    }
    if (a.asTable(t)) |tt| {
        defer a.gpa.free(tt);
        const b = a.blk(a.sel.head.block);
        if (a.sel.empty() and b.len() == 0 and b.attrs.kind == .p) {
            a.makeTable(tt);
            // writing goes on below the pasted table
            const bi = a.sel.head.block;
            if (bi + 1 < a.d.blocks.items.len) a.sel = doc.Sel.caret(.{ .block = bi + 1, .off = 0 });
            return;
        }
    }
    const rich = !plain and if (a.clip_text) |ct| std.mem.eql(u8, ct, t) and a.clip_doc != null else false;
    a.d.begin(a.sel, .other);
    defer a.d.commit(a.sel);
    if (rich) a.bringPictures();
    if (rich and a.clip_whole and a.sel.empty()) {
        // whole paragraphs go in above the caret's paragraph; the caret stays with its text
        const at = a.sel.head.block;
        for (a.clip_doc.?.blocks.items, 0..) |*src, k| {
            const idx = at + @as(u32, @intCast(k));
            _ = a.d.insertBlock(idx, src.attrs, "") catch return;
            a.d.replaceStyled(idx, 0, 0, src.text.items, src.styles.items) catch return;
        }
        a.sel.head.block += @intCast(a.clip_doc.?.blocks.items.len);
        a.sel.anchor = a.sel.head;
        a.changed();
        return;
    }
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
        } else a.d.replace(pos.block, pos.off, 0, ln, base_style & ~@as(doc.St, 0b0100_0000)) catch return;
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
    if (a.cfg.theme != .desktop) return;
    a.th = theme.load(a.gpa);
    a.needs_frame = true;
}
