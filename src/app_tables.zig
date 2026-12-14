const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const font = app.font;
const doc = app.doc;
const layout = app.layout;
const chart_mod = app.chart_mod;
const table = app.table;
const Mods = app.Mods;
const deinit = App.deinit;
const u = App.u;
const pg = App.pg;
const viewH = App.viewH;
const maxScroll = App.maxScroll;
const title = App.title;
const changed = App.changed;
const text = App.text;
const setTool = App.setTool;
const unfoldAround = App.unfoldAround;
const blk = App.blk;
const styleAt = App.styleAt;
const deleteSel = App.deleteSel;
const insertText = App.insertText;
const enter = App.enter;
const backspace = App.backspace;
const deleteFwd = App.deleteFwd;
const copy = App.copy;
const cut = App.cut;
const moveBlocks = App.moveBlocks;

// ------------------------------------------------------------ tables

pub fn isSep(ch: u8) bool {
    return ch == '\t' or ch == '\n';
}

pub fn tableGrid(a: *App, bi: u32) ?table.Grid {
    var g: table.Grid = .{};
    g.build(a.gpa, a.blk(bi).text.items) catch {
        g.deinit(a.gpa);
        return null;
    };
    return g;
}

/// Selects a cell's text (typing replaces it, as in a spreadsheet).
pub fn selectCell(a: *App, bi: u32, cl: [2]u32) void {
    a.sel = .{ .anchor = .{ .block = bi, .off = cl[0] }, .head = .{ .block = bi, .off = cl[1] } };
    a.goal_x = null;
    a.revealCaret();
}

/// Tab: the next cell (a new row after the last); Shift+Tab: the cell before.
pub fn tableTab(a: *App, back: bool) void {
    const bi = a.sel.head.block;
    var g = a.tableGrid(bi) orelse return;
    defer g.deinit(a.gpa);
    const rc = g.find(a.sel.head.off);
    var ci = g.rows.items[rc[0]] + rc[1];
    if (back) {
        if (ci == 0) return;
        ci -= 1;
        return a.selectCell(bi, g.cells.items[ci]);
    }
    if (ci + 1 < g.cells.items.len) return a.selectCell(bi, g.cells.items[ci + 1]);
    a.tableAddRow(true);
}

/// A new empty row below the caret's (or at the end); the caret goes to its first cell.
pub fn tableAddRow(a: *App, at_end: bool) void {
    const bi = a.sel.head.block;
    var g = a.tableGrid(bi) orelse return;
    defer g.deinit(a.gpa);
    const row = if (at_end) g.rowCount() - 1 else g.find(a.sel.head.off)[0];
    const end = g.cells.items[g.rows.items[row + 1] - 1][1];
    var buf: [258]u8 = undefined;
    const n = @min(@max(g.cols, 1), 256);
    buf[0] = '\n';
    @memset(buf[1..n], '\t');
    a.d.begin(a.sel, .other);
    a.d.replace(bi, end, 0, buf[0..n], 0) catch {};
    a.sel = doc.Sel.caret(.{ .block = bi, .off = end + 1 });
    a.d.commit(a.sel);
    a.changed();
    a.revealCaret();
}

/// Return: a new row below. On an empty last row: that row goes and writing continues
/// below the table.
pub fn tableEnter(a: *App) void {
    const bi = a.sel.head.block;
    var g = a.tableGrid(bi) orelse return;
    defer g.deinit(a.gpa);
    const row = g.find(a.sel.head.off)[0];
    const b = a.blk(bi);
    const r0 = g.cells.items[g.rows.items[row]][0];
    const r1 = g.cells.items[g.rows.items[row + 1] - 1][1];
    var empty = true;
    for (b.text.items[r0..r1]) |ch| if (!isSep(ch) and ch != ' ') {
        empty = false;
    };
    if (!(empty and row + 1 == g.rowCount() and row > 0)) return a.tableAddRow(false);
    a.d.begin(a.sel, .other);
    a.d.replace(bi, r0 - 1, r1 - r0 + 1, "", 0) catch {};
    // an empty paragraph already below the table takes the caret
    const below_empty = bi + 1 < a.d.blocks.items.len and a.blk(bi + 1).len() == 0 and a.blk(bi + 1).attrs.kind == .p;
    if (!below_empty) _ = a.d.insertBlock(bi + 1, .{}, "") catch {};
    a.sel = doc.Sel.caret(.{ .block = bi + 1, .off = 0 });
    a.d.commit(a.sel);
    a.changed();
}

/// A column after the caret's cell, in every row.
pub fn tableAddCol(a: *App) void {
    const bi = a.sel.head.block;
    var g = a.tableGrid(bi) orelse return;
    defer g.deinit(a.gpa);
    const col = g.find(a.sel.head.off)[1];
    a.d.begin(a.sel, .other);
    var r = g.rowCount();
    while (r > 0) {
        r -= 1;
        const ri: u32 = @intCast(r);
        // short rows get the cells they lack first
        const have = g.rows.items[r + 1] - g.rows.items[r];
        const last = g.cells.items[g.rows.items[r + 1] - 1][1];
        if (have <= col) {
            var buf: [257]u8 = undefined;
            const n = @min(col + 1 - have + 1, 256);
            @memset(buf[0..n], '\t');
            a.d.replace(bi, last, 0, buf[0..n], 0) catch {};
        } else a.d.replace(bi, g.at(ri, col).?[1], 0, "\t", 0) catch {};
    }
    var g2 = a.tableGrid(bi) orelse return;
    defer g2.deinit(a.gpa);
    const row = g.find(a.sel.head.off)[0];
    if (g2.at(row, col + 1)) |cl| a.sel = doc.Sel.caret(.{ .block = bi, .off = cl[0] });
    a.d.commit(a.sel);
    a.changed();
}

pub fn tableDelRow(a: *App) void {
    const bi = a.sel.head.block;
    var g = a.tableGrid(bi) orelse return;
    defer g.deinit(a.gpa);
    if (g.rowCount() <= 1) return;
    const row = g.find(a.sel.head.off)[0];
    const r0 = g.cells.items[g.rows.items[row]][0];
    const r1 = g.cells.items[g.rows.items[row + 1] - 1][1];
    a.d.begin(a.sel, .other);
    // the row and one newline (the one after it, or before the last row)
    if (row + 1 < g.rowCount()) a.d.replace(bi, r0, r1 - r0 + 1, "", 0) catch {} else a.d.replace(bi, r0 - 1, r1 - r0 + 1, "", 0) catch {};
    const off = @min(if (row + 1 < g.rowCount()) r0 else r0 - 1, a.blk(bi).len());
    a.sel = doc.Sel.caret(.{ .block = bi, .off = off });
    a.d.commit(a.sel);
    a.changed();
}

pub fn tableDelCol(a: *App) void {
    const bi = a.sel.head.block;
    var g = a.tableGrid(bi) orelse return;
    defer g.deinit(a.gpa);
    if (g.cols <= 1) return;
    const col = g.find(a.sel.head.off)[1];
    a.d.begin(a.sel, .other);
    var r = g.rowCount();
    while (r > 0) {
        r -= 1;
        const cl = g.at(@intCast(r), col) orelse continue;
        const have = g.rows.items[r + 1] - g.rows.items[r];
        // the cell and its tab (after it, or before the row's last cell)
        if (col + 1 < have) a.d.replace(bi, cl[0], cl[1] - cl[0] + 1, "", 0) catch {} else if (col > 0) a.d.replace(bi, cl[0] - 1, cl[1] - cl[0] + 1, "", 0) catch {};
    }
    a.sel = doc.Sel.caret(.{ .block = bi, .off = @min(a.sel.head.off, a.blk(bi).len()) });
    var g2 = a.tableGrid(bi) orelse return;
    defer g2.deinit(a.gpa);
    const row = @min(g.find(a.sel.head.off)[0], g2.rowCount() - 1);
    if (g2.at(row, @min(col, g2.cols - 1))) |cl| a.sel = doc.Sel.caret(.{ .block = bi, .off = cl[0] });
    a.d.commit(a.sel);
    a.changed();
}

/// A 3 by 3 table at the caret (or the caret's empty paragraph becomes one).
pub fn makeTable(a: *App, text_in: ?[]const u8) void {
    a.setTool(.text);
    const t = text_in orelse "\t\t\n\t\t\n\t\t";
    a.d.begin(a.sel, .other);
    defer a.d.commit(a.sel);
    var pos = a.sel.head;
    if (!a.sel.empty()) pos = a.deleteSel() catch return;
    if (pos.block == 0) {
        if (a.d.blocks.items.len == 1) _ = a.d.insertBlock(1, .{}, "") catch return;
        pos = .{ .block = 1, .off = 0 };
    }
    const b = a.blk(pos.block);
    const at: u32 = if (b.len() == 0 and b.attrs.kind == .p) pos.block else pos.block + 1;
    if (at == pos.block) a.d.setAttrs(at, .{ .kind = .table }) else _ = a.d.insertBlock(at, .{ .kind = .table }, "") catch return;
    a.d.replace(at, 0, 0, t, 0) catch return;
    if (at + 1 >= a.d.blocks.items.len) _ = a.d.insertBlock(at + 1, .{}, "") catch {};
    a.sel = doc.Sel.caret(.{ .block = at, .off = 0 });
    a.changed();
    a.revealCaret();
}

/// Pasted text that is a table: tab-separated lines (from a spreadsheet) or a Markdown
/// pipe table. Returns it as table text (tab-separated), owned by the caller.
pub fn asTable(a: *App, t: []const u8) ?[]u8 {
    var lines = std.mem.splitScalar(u8, std.mem.trim(u8, t, "\r\n"), '\n');
    var out: std.ArrayList(u8) = .empty;
    var n_rows: usize = 0;
    var pipe = false;
    while (lines.next()) |raw| {
        const ln = std.mem.trimEnd(u8, raw, "\r");
        const tl = std.mem.trim(u8, ln, " ");
        if (n_rows == 0) pipe = tl.len > 1 and tl[0] == '|';
        if (pipe) {
            if (tl.len < 2 or tl[0] != '|') {
                out.deinit(a.gpa);
                return null;
            }
            // the |---|:--:| rule under the header is not a row
            var rule = true;
            for (tl) |ch| if (std.mem.indexOfScalar(u8, "|-: ", ch) == null) {
                rule = false;
            };
            if (rule) continue;
            if (n_rows > 0) out.append(a.gpa, '\n') catch return null;
            const inner = std.mem.trim(u8, tl, "|");
            var cells = std.mem.splitScalar(u8, inner, '|');
            var k: usize = 0;
            while (cells.next()) |cl| : (k += 1) {
                if (k > 0) out.append(a.gpa, '\t') catch return null;
                out.appendSlice(a.gpa, std.mem.trim(u8, cl, " ")) catch return null;
            }
        } else {
            if (std.mem.indexOfScalar(u8, ln, '\t') == null) {
                out.deinit(a.gpa);
                return null;
            }
            if (n_rows > 0) out.append(a.gpa, '\n') catch return null;
            out.appendSlice(a.gpa, ln) catch return null;
        }
        n_rows += 1;
    }
    if (n_rows < 2) {
        out.deinit(a.gpa);
        return null;
    }
    return out.toOwnedSlice(a.gpa) catch null;
}

/// Makes the caret's block a chart. With a source ("calendar notes"), a new chart block
/// reading the notebook goes below the caret. An empty block gets a small example to edit.
pub fn makeChart(a: *App, source: ?[]const u8) void {
    a.setTool(.text);
    a.d.begin(a.sel, .other);
    defer a.d.commit(a.sel);
    const bi = a.sel.head.block;
    const b = a.blk(bi);
    if (source) |src| {
        const at_ = if (b.len() == 0 and bi > 0) bi else bi + 1;
        if (at_ == bi) {
            a.d.replace(bi, 0, 0, src, 0) catch return;
            a.d.setAttrs(bi, .{ .kind = .chart });
        } else {
            _ = a.d.insertBlock(at_, .{ .kind = .chart }, src) catch return;
        }
        a.sel = doc.Sel.caret(.{ .block = at_, .off = @intCast(src.len) });
    } else {
        if (bi == 0) return;
        var at = b.attrs;
        if (at.kind == .chart) {
            at.kind = .p;
            a.d.setAttrs(bi, at);
        } else {
            at.kind = .chart;
            at.checked = false;
            a.d.setAttrs(bi, at);
            if (b.len() == 0) {
                const sample = "bar This week\nMon: 3\nTue: 5\nWed: 2\nThu: 6\nFri: 4";
                a.d.replace(bi, 0, 0, sample, 0) catch return;
                a.sel = doc.Sel.caret(.{ .block = bi, .off = @intCast(sample.len) });
            }
        }
    }
    a.changed();
}

/// The chart's type chip: the next type that suits the data, written into the first line.
pub fn cycleChart(a: *App, bi: u32, back: bool) void {
    const b = a.blk(bi);
    const ch = a.page.chartOf(b) orelse return;
    var buf: [16]chart_mod.Type = undefined;
    const opts = ch.options(&buf);
    var k: usize = 0;
    for (opts, 0..) |t, i| if (t == ch.spec) {
        k = i;
    };
    const next = if (back) opts[(k + opts.len - 1) % opts.len] else opts[(k + 1) % opts.len];
    const spec_len = ch.spec_len;
    a.d.begin(a.sel, .other);
    defer a.d.commit(a.sel);
    const w = chart_mod.word(next);
    if (spec_len > 0) {
        if (next == .auto and ch.title.len == 0 and ch.source == .none) {
            // drop the whole spec line
            var e: u32 = spec_len;
            while (e < b.len() and b.text.items[e] != '\n') e += 1;
            if (e < b.len()) e += 1;
            a.d.replace(bi, 0, e, "", 0) catch return;
        } else a.d.replace(bi, 0, spec_len, w, 0) catch return;
    } else {
        var line_buf: [24]u8 = undefined;
        const line = std.fmt.bufPrint(&line_buf, "{s}\n", .{w}) catch return;
        a.d.replace(bi, 0, 0, line, 0) catch return;
    }
    // keep the caret where it was in the data
    if (a.sel.head.block == bi) a.sel = doc.Sel.caret(.{ .block = bi, .off = @min(a.sel.head.off, a.blk(bi).len()) });
    a.changed();
}

pub fn setKind(a: *App, kind: doc.Kind) void {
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

const callout_kinds = [_][]const u8{ "[!note]", "[!tip]", "[!warning]", "[!danger]" };

/// Turns the paragraph into a callout (a quote that starts with "[!note]", as in Obsidian);
/// on a callout already, goes to the next kind.
pub fn makeCallout(a: *App) void {
    const bi = a.sel.head.block;
    const t = a.blk(bi).text.items;
    var old: usize = 0;
    var next: []const u8 = callout_kinds[0];
    if (a.blk(bi).attrs.kind == .quote) for (callout_kinds, 0..) |k, i| if (std.ascii.startsWithIgnoreCase(t, k)) {
        old = k.len;
        next = callout_kinds[(i + 1) % callout_kinds.len];
    };
    a.d.begin(a.sel, .other);
    var at = a.blk(bi).attrs;
    at.kind = .quote;
    at.checked = false;
    a.d.setAttrs(bi, at);
    a.d.replace(bi, 0, @intCast(old), next, 0) catch {};
    if (old == 0) a.d.replace(bi, @intCast(next.len), 0, " ", 0) catch {};
    a.sel = doc.Sel.caret(.{ .block = bi, .off = a.blk(bi).len() });
    a.d.commit(a.sel);
    a.changed();
}

pub fn indent(a: *App, by: i32) void {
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

pub fn selColor(a: *App) ?u3 {
    const s0 = a.sel.start();
    const s1 = a.sel.end();
    var seen: ?u3 = null;
    var bi = s0.block;
    while (bi <= s1.block) : (bi += 1) {
        const b = a.blk(bi);
        const from = if (bi == s0.block) s0.off else 0;
        const to = if (bi == s1.block) s1.off else b.len();
        for (b.styles.items[from..to]) |st| {
            const cidx = font.Style.from(st).color;
            if (seen) |sv| {
                if (sv != cidx) return null;
            } else seen = cidx;
        }
    }
    return seen;
}

pub fn setTextColor(a: *App, idx: u3) void {
    const bits: doc.St = @as(doc.St, idx) << 8;
    if (a.sel.empty()) {
        a.pending_style = (a.styleAt(a.sel.head) & ~font.Style.color_mask) | bits;
        return;
    }
    const s0 = a.sel.start();
    const s1 = a.sel.end();
    a.d.begin(a.sel, .other);
    defer a.d.commit(a.sel);
    var bi = s0.block;
    while (bi <= s1.block) : (bi += 1) {
        const b = a.blk(bi);
        const from = if (bi == s0.block) s0.off else 0;
        const to = if (bi == s1.block) s1.off else b.len();
        a.d.restyle(bi, from, to, font.Style.color_mask, false) catch {};
        if (bits != 0) a.d.restyle(bi, from, to, bits, true) catch {};
    }
    a.changed();
}

pub fn toggleStyle(a: *App, mask: doc.St) void {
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

pub fn moveTo(a: *App, p: doc.Pos, extend: bool) void {
    if (extend) a.sel.head = p else a.sel = doc.Sel.caret(p);
    if (p.block < a.d.blocks.items.len) a.unfoldAround(p.block);
    a.pending_style = null;
    a.fmt_pal = false;
    a.d.breakTyping();
    a.revealCaret();
}

pub fn revealCaret(a: *App) void {
    const cb = a.pg().caretBox(&a.d, a.sel.head);
    const vh = a.viewH();
    const y = a.viewY(cb.y);
    if (y - a.scroll_target < a.u(20)) a.scroll_target = y - a.u(20);
    if (y + cb.h - a.scroll_target > vh - a.u(70)) a.scroll_target = y + cb.h - vh + a.u(70);
    a.scroll_target = std.math.clamp(a.scroll_target, a.minScroll(), a.maxScroll());
}

pub fn vertical(a: *App, dir: i32, extend: bool) void {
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

pub fn lineEdge(a: *App, end: bool, extend: bool) void {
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

pub fn horizontal(a: *App, dir: i32, word: bool, extend: bool) void {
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

pub fn editKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
    const ext = m.shift;
    const locked = if (a.note) |ni| a.noteLocked(ni) else false;
    if (locked) {
        const nav = (m.ctrl and (sym == c.XKB_KEY_a or sym == c.XKB_KEY_c or sym == c.XKB_KEY_C)) or
            sym == c.XKB_KEY_Left or sym == c.XKB_KEY_Right or sym == c.XKB_KEY_Up or sym == c.XKB_KEY_Down or
            sym == c.XKB_KEY_Home or sym == c.XKB_KEY_End or sym == c.XKB_KEY_Page_Up or sym == c.XKB_KEY_Page_Down;
        if (!nav) {
            a.say("Note is locked — unlock from sidebar or Ctrl+P");
            return;
        }
    }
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
            c.XKB_KEY_Up => if (ext) return a.moveBlocks(-1),
            c.XKB_KEY_Down => if (ext) return a.moveBlocks(1),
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
            if (b.attrs.kind == .table) return a.tableTab(ext);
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
