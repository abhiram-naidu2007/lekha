const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const font = app.font;
const doc = app.doc;
const layout = app.layout;
const ink = app.ink;
const page_mod = app.page_mod;
const chart_mod = app.chart_mod;
const table = app.table;
const Rect = app.Rect;
const Mods = app.Mods;
const Field = app.Field;
const Find = app.Find;
const deinit = App.deinit;
const u = App.u;
const canvasRect = App.canvasRect;
const headerH = App.headerH;
const pg = App.pg;
const changed = App.changed;
const text = App.text;
const textW = App.textW;
const closeGraph = App.closeGraph;
const hover = App.hover;
const openQuick = App.openQuick;
const closeQuick = App.closeQuick;
const openMenu = App.openMenu;
const key = App.key;
const inside = App.inside;
const isSep = App.isSep;
const tableEnter = App.tableEnter;
const indent = App.indent;
const revealCaret = App.revealCaret;

// ------------------------------------------------------------ find and replace

pub fn openFind(a: *App, replace: bool) void {
    if (a.graph_on) a.closeGraph();
    a.closeQuick();
    a.search_focus = false;
    if (a.find == null) a.find = .{};
    const f = &a.find.?;
    f.focus = true;
    if (replace) f.replace = true;
    f.in_repl = replace and f.query.text.items.len > 0 and a.sel.empty();
    // a selection on one line becomes the query
    if (!a.sel.empty() and a.sel.start().block == a.sel.end().block) {
        const s0 = a.sel.start();
        const t = a.blk(s0.block).text.items[s0.off..a.sel.end().off];
        if (t.len <= 200 and std.mem.indexOfScalar(u8, t, '\n') == null) {
            f.query.clear();
            f.query.insert(a.gpa, t);
            f.in_repl = replace;
        }
    }
    a.findRefresh(true);
    a.needs_frame = true;
}

pub fn closeFind(a: *App) void {
    if (a.find) |*f| f.deinit(a.gpa);
    a.find = null;
    a.needs_frame = true;
}

/// Smart case: lower-case queries ignore case.
pub fn findAll(a: *App, f: *Find) void {
    f.hits.clearRetainingCapacity();
    f.pdf_hits.clearRetainingCapacity();
    f.version = a.d.version;
    const q = f.query.text.items;
    f.qlen = q.len;
    if (q.len == 0) return;
    var exact = false;
    for (q) |ch| if (std.ascii.isUpper(ch)) {
        exact = true;
    };
    var boxes: std.ArrayList(app.pdf_mod.TextBox) = .empty;
    defer boxes.deinit(a.gpa);
    for (a.d.blocks.items, 0..) |*b, bi| {
        if (b.attrs.kind == .image and b.attrs.page > 0) {
            var pb: [4096]u8 = undefined;
            if (a.pdfPathForBlock(&pb, @intCast(bi))) |path| {
                boxes.clearRetainingCapacity();
                app.pdf_mod.findRects(a.gpa, path, b.attrs.page - 1, q, &boxes);
                for (boxes.items) |bx| {
                    f.pdf_hits.append(a.gpa, .{ .block = @intCast(bi), .box = bx }) catch break;
                }
            }
            continue;
        }
        const t = b.text.items;
        if (t.len < q.len) continue;
        var i: usize = 0;
        while (i + q.len <= t.len) {
            const hit = if (exact) std.mem.eql(u8, t[i .. i + q.len], q) else std.ascii.eqlIgnoreCase(t[i .. i + q.len], q);
            if (hit) {
                f.hits.append(a.gpa, .{ @intCast(bi), @intCast(i) }) catch return;
                if (f.hits.items.len >= 50_000) return;
                i += q.len;
            } else i += 1;
        }
    }
}

/// Re-finds; `jump` moves to the first hit at or after the caret.
pub fn findRefresh(a: *App, jump: bool) void {
    const f = &(a.find orelse return);
    a.findAll(f);
    const total = f.hits.items.len + f.pdf_hits.items.len;
    if (total == 0) return;
    if (jump) {
        const at = a.sel.start();
        f.cur = 0;
        var found = false;
        for (f.hits.items, 0..) |h, i| if (h[0] > at.block or (h[0] == at.block and h[1] >= at.off)) {
            f.cur = i;
            found = true;
            break;
        };
        if (!found and f.pdf_hits.items.len > 0) {
            f.cur = f.hits.items.len;
            for (f.pdf_hits.items, 0..) |ph, i| if (ph.block >= at.block) {
                f.cur = f.hits.items.len + i;
                break;
            };
        }
        a.findSelect();
    }
    f.cur = @min(f.cur, total - 1);
}

pub fn findSelect(a: *App) void {
    const f = &(a.find orelse return);
    const total = f.hits.items.len + f.pdf_hits.items.len;
    if (total == 0) return;
    if (f.cur < f.hits.items.len) {
        const h = f.hits.items[f.cur];
        a.sel = .{ .anchor = .{ .block = h[0], .off = h[1] }, .head = .{ .block = h[0], .off = h[1] + @as(u32, @intCast(f.qlen)) } };
        a.goal_x = null;
        a.pending_style = null;
        a.revealCaret();
    } else {
        const ph = f.pdf_hits.items[f.cur - f.hits.items.len];
        const rc = a.pg().imageRect(&a.d, ph.block);
        const y = a.viewY(rc.y + ph.box.y0 * rc.h);
        const vh = a.viewH();
        if (y - a.scroll_target < a.u(20) or y - a.scroll_target > vh - a.u(70)) {
            a.scroll_target = std.math.clamp(y - vh * 0.35, a.minScroll(), a.maxScroll());
        }
        a.sel = doc.Sel.caret(.{ .block = ph.block, .off = 0 });
    }
}

pub fn findStep(a: *App, dir: i32) void {
    const f = &(a.find orelse return);
    if (f.version != a.d.version or f.qlen != f.query.text.items.len) a.findAll(f);
    const n = f.hits.items.len + f.pdf_hits.items.len;
    if (n == 0) return;
    f.cur = @intCast(@mod(@as(i64, @intCast(@min(f.cur, n - 1))) + dir, @as(i64, @intCast(n))));
    a.findSelect();
}

/// Replaces the current hit and moves to the next one.
pub fn replaceOne(a: *App) void {
    const f = &(a.find orelse return);
    if (f.version != a.d.version) a.findAll(f);
    if (f.hits.items.len == 0) return;
    const h = f.hits.items[@min(f.cur, f.hits.items.len - 1)];
    const pos: doc.Pos = .{ .block = h[0], .off = h[1] };
    a.d.begin(a.sel, .other);
    const st = a.styleAt(.{ .block = h[0], .off = h[1] + 1 });
    a.d.replace(h[0], h[1], @intCast(f.qlen), f.repl.text.items, st) catch {};
    a.sel = doc.Sel.caret(.{ .block = pos.block, .off = pos.off + @as(u32, @intCast(f.repl.text.items.len)) });
    a.d.commit(a.sel);
    a.changed();
    a.findRefresh(true);
}

/// Every hit at once, as one undo step.
pub fn replaceAll(a: *App) void {
    const f = &(a.find orelse return);
    a.findAll(f);
    if (f.hits.items.len == 0) return;
    a.d.begin(a.sel, .other);
    var i = f.hits.items.len;
    while (i > 0) {
        i -= 1;
        const h = f.hits.items[i];
        const st = a.styleAt(.{ .block = h[0], .off = h[1] + 1 });
        a.d.replace(h[0], h[1], @intCast(f.qlen), f.repl.text.items, st) catch {};
    }
    a.sel = doc.Sel.caret(.{ .block = a.sel.head.block, .off = @min(a.sel.head.off, a.blk(a.sel.head.block).len()) });
    a.d.commit(a.sel);
    a.changed();
    a.findAll(f);
}

pub fn findKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
    const f = &a.find.?;
    const fld = if (f.in_repl) &f.repl else &f.query;
    switch (sym) {
        c.XKB_KEY_Escape => {
            a.closeFind();
            return;
        },
        c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => {
            if (f.in_repl) {
                if (m.ctrl or m.alt) a.replaceAll() else a.replaceOne();
            } else a.findStep(if (m.shift) -1 else 1);
            // reading: n and N go on from here
            if (a.read.on) f.focus = false;
            return;
        },
        c.XKB_KEY_Up => return a.findStep(-1),
        c.XKB_KEY_Down => return a.findStep(1),
        c.XKB_KEY_Tab, c.XKB_KEY_ISO_Left_Tab => {
            if (f.replace) f.in_repl = !f.in_repl;
            return;
        },
        c.XKB_KEY_BackSpace => {
            if (m.ctrl) fld.clear() else fld.backspace();
        },
        c.XKB_KEY_Left => if (fld.caret > 0) {
            fld.caret -= 1;
            while (fld.caret > 0 and (fld.text.items[fld.caret] & 0xC0) == 0x80) fld.caret -= 1;
            return;
        },
        c.XKB_KEY_Right => if (fld.caret < fld.text.items.len) {
            fld.caret += 1;
            while (fld.caret < fld.text.items.len and (fld.text.items[fld.caret] & 0xC0) == 0x80) fld.caret += 1;
            return;
        },
        else => {
            if (m.ctrl and (sym == c.XKB_KEY_h or sym == c.XKB_KEY_H)) {
                f.replace = !f.replace;
                f.in_repl = f.replace;
                return;
            }
            if (m.ctrl and (sym == c.XKB_KEY_f or sym == c.XKB_KEY_F)) {
                f.in_repl = false;
                return;
            }
            if (m.ctrl and (sym == c.XKB_KEY_g or sym == c.XKB_KEY_G)) return a.findStep(if (m.shift) -1 else 1);
            if (m.ctrl) {
                // other shortcuts (save, undo...) still reach the note
                f.focus = false;
                a.key(sym, utf8, m);
                if (a.find) |*f2| f2.focus = true;
                return;
            }
            if (utf8.len == 0 or utf8[0] < 0x20) return;
            fld.insert(a.gpa, utf8);
        },
    }
    if (!f.in_repl) a.findRefresh(true);
}

pub fn findBarRect(a: *App) Rect {
    const cv = a.canvasRect();
    const w = @min(a.u(330), cv.w - a.u(24));
    const rows: f32 = if (a.find.?.replace) 2 else 1;
    return .{ .x = cv.x + cv.w - w - a.u(14), .y = cv.y + a.headerH() + a.u(6), .w = w, .h = a.u(10) + rows * a.u(28) };
}

/// Buttons: [prev, next, close, replace, all]
pub fn findButtons(a: *App) [5]Rect {
    const br = a.findBarRect();
    const b = a.u(24);
    const y0 = br.y + a.u(5) + (a.u(28) - b) / 2;
    const y1 = y0 + a.u(28);
    const xr = br.x + br.w - a.u(6);
    return .{
        .{ .x = xr - 3 * b, .y = y0, .w = b, .h = b },
        .{ .x = xr - 2 * b, .y = y0, .w = b, .h = b },
        .{ .x = xr - b, .y = y0, .w = b, .h = b },
        .{ .x = xr - a.u(104), .y = y1, .w = a.u(62), .h = b },
        .{ .x = xr - a.u(40), .y = y1, .w = a.u(40), .h = b },
    };
}

pub fn findClick(a: *App, x: f32, y: f32) bool {
    const f = &(a.find orelse return false);
    const br = a.findBarRect();
    if (!br.contains(x, y)) return false;
    const bs = a.findButtons();
    f.focus = true;
    if (bs[0].contains(x, y)) a.findStep(-1) else if (bs[1].contains(x, y)) a.findStep(1) else if (bs[2].contains(x, y)) a.closeFind() else if (f.replace and bs[3].contains(x, y)) a.replaceOne() else if (f.replace and bs[4].contains(x, y)) a.replaceAll() else {
        f.in_repl = f.replace and y > br.y + a.u(5) + a.u(28);
    }
    a.needs_frame = true;
    return true;
}

pub fn drawFindHits(a: *App, v: page_mod.Page.View) void {
    const f = &(a.find orelse return);
    if (f.version != a.d.version or f.qlen != f.query.text.items.len) a.findAll(f);
    if (f.hits.items.len == 0 and f.pdf_hits.items.len == 0) return;
    const r = a.r;
    r.clip(v.clip);
    defer r.clip(null);
    var rects: std.ArrayList(Rect) = .empty;
    defer rects.deinit(a.gpa);
    // only the hits in view
    for (f.hits.items, 0..) |h, i| {
        if (a.page.tops.items[h[0] + 1] < v.y0 or a.page.tops.items[h[0]] > v.y1) continue;
        rects.clearRetainingCapacity();
        a.pg().rangeRects(&a.d, h[0], h[1], h[1] + @as(u32, @intCast(f.qlen)), &rects, false);
        const col = if (i == f.cur) a.th.ink(.accent).alpha(0.45) else a.th.yellow.alpha(if (a.th.paper) 0.35 else 0.25);
        for (rects.items) |rc| r.rect(v.ox + rc.x - 1, v.oy + rc.y + 1, rc.w + 2, rc.h - 2, col, 3);
    }
    for (f.pdf_hits.items, 0..) |ph, i| {
        if (a.page.tops.items[ph.block + 1] < v.y0 or a.page.tops.items[ph.block] > v.y1) continue;
        const rc = a.pg().imageRect(&a.d, ph.block);
        const col = if (f.hits.items.len + i == f.cur) a.th.ink(.accent).alpha(0.45) else a.th.yellow.alpha(if (a.th.paper) 0.35 else 0.25);
        r.rect(v.ox + rc.x + ph.box.x0 * rc.w, v.oy + rc.y + ph.box.y0 * rc.h, (ph.box.x1 - ph.box.x0) * rc.w, (ph.box.y1 - ph.box.y0) * rc.h, col, 2);
    }
}

pub fn drawFindBar(a: *App) void {
    const f = &a.find.?;
    const r = a.r;
    const th = &a.th;
    const br = a.findBarRect();
    r.shadow(br, th.crust.alpha(0.3), a.u(9), a.u(12));
    r.border(br, th.mantle, th.surface1.alpha(0.9), 1, a.u(9));
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    const f_med = a.fonts.fileForWeight(.sans, .medium);
    const sz = a.u(11.5);
    const bs = a.findButtons();
    const rows = [_]struct { fld: *Field, hint: []const u8, on: bool }{
        .{ .fld = &f.query, .hint = "Find in note", .on = !f.in_repl },
        .{ .fld = &f.repl, .hint = "Replace with", .on = f.in_repl },
    };
    const nrows: usize = if (f.replace) 2 else 1;
    for (rows[0..nrows], 0..) |row, i| {
        const y = br.y + a.u(5) + @as(f32, @floatFromInt(i)) * a.u(28);
        const field_w = if (i == 0) bs[0].x - br.x - a.u(84) else bs[3].x - br.x - a.u(14);
        const fr: Rect = .{ .x = br.x + a.u(6), .y = y + a.u(2), .w = field_w, .h = a.u(24) };
        r.border(fr, th.bg, if (row.on and f.focus) th.ink(.accent).alpha(0.7) else th.surface1.alpha(0.6), 1, a.u(6));
        const tx = fr.x + a.u(8);
        const base = fr.y + fr.h / 2 + sz * 0.36;
        if (row.fld.text.items.len == 0) {
            _ = a.text(row.hint, tx, base, f_reg, sz, th.dim, fr.w - a.u(12));
        } else _ = a.text(row.fld.text.items, tx, base, f_reg, sz, th.fg, fr.w - a.u(12));
        if (row.on and f.focus) {
            const cw = @min(a.textW(row.fld.text.items[0..row.fld.caret], f_reg, sz), fr.w - a.u(14));
            r.rect(tx + cw, fr.y + a.u(5), 1.5, fr.h - a.u(10), th.fg, 0);
        }
        if (i == 0) {
            var cb: [32]u8 = undefined;
            const n = f.hits.items.len + f.pdf_hits.items.len;
            const label = if (f.query.text.items.len == 0) "" else if (n == 0) "No matches" else std.fmt.bufPrint(&cb, "{d} of {d}", .{ @min(f.cur + 1, n), n }) catch "";
            const lw = a.textW(label, f_reg, a.u(10.5));
            _ = a.text(label, bs[0].x - a.u(6) - lw, base, f_reg, a.u(10.5), if (n == 0) th.red else th.dim, null);
        }
    }
    // prev, next, close: chevrons and a cross, drawn as ink
    const glyphs = [_][]const u8{ "‹", "›", "×" };
    for (glyphs, 0..) |g, i| {
        const rc = bs[i];
        if (a.hover(rc)) r.rectR(rc, th.surface.alpha(0.9), a.u(6));
        const gw = a.textW(g, f_med, a.u(15));
        _ = a.text(g, rc.x + (rc.w - gw) / 2, rc.y + rc.h / 2 + a.u(5), f_med, a.u(15), th.subtext, null);
    }
    if (f.replace) {
        const names = [_][]const u8{ "Replace", "All" };
        for (names, 0..) |nm, k| {
            const rc = bs[3 + k];
            r.rectR(rc, if (a.hover(rc)) th.surface1 else th.surface.alpha(0.9), a.u(6));
            const w = a.textW(nm, f_med, a.u(10.5));
            _ = a.text(nm, rc.x + (rc.w - w) / 2, rc.y + rc.h / 2 + a.u(10.5) * 0.36, f_med, a.u(10.5), th.fg, null);
        }
    }
}

pub fn blk(a: *App, i: u32) *doc.Block {
    return &a.d.blocks.items[i];
}

/// Style for a byte typed at `pos`: the character before, without the marks that do not
/// grow at their end (code, link) unless the caret is inside them.
pub fn styleAt(a: *App, pos: doc.Pos) doc.St {
    if (a.pending_style) |s| return s;
    const b = a.blk(pos.block);
    if (b.len() == 0) return 0;
    if (pos.off == 0) return b.styles.items[0] & ~@as(doc.St, 0b0101_0000);
    var s = b.styles.items[pos.off - 1];
    const next: doc.St = if (pos.off < b.len()) b.styles.items[pos.off] else 0;
    const sticky_not: doc.St = 0b0101_0000;
    s = (s & ~sticky_not) | (s & next & sticky_not);
    return s;
}

/// Deletes the selection (any number of blocks). Returns the caret.
pub fn deleteSel(a: *App) !doc.Pos {
    const s0 = a.sel.start();
    const s1 = a.sel.end();
    if (s0.block == s1.block) {
        if (a.blk(s0.block).attrs.kind == .table) {
            // cells empty out; the table keeps its shape
            var k = s1.off;
            while (k > s0.off) {
                var j = k;
                while (j > s0.off and !isSep(a.blk(s0.block).text.items[j - 1])) j -= 1;
                if (j < k) try a.d.replace(s0.block, j, k - j, "", 0);
                k = if (j > s0.off) j - 1 else s0.off;
            }
            return s0;
        }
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

pub fn insertText(a: *App, s: []const u8) void {
    a.d.begin(a.sel, .typing);
    defer a.d.commit(a.sel);
    var pos = a.sel.head;
    if (!a.sel.empty()) pos = a.deleteSel() catch return;
    if (a.blk(pos.block).attrs.kind == .page_break) {
        if (pos.block + 1 < a.d.blocks.items.len and a.blk(pos.block + 1).attrs.kind == .p) {
            pos = .{ .block = pos.block + 1, .off = 0 };
        } else {
            _ = a.d.insertBlock(pos.block + 1, .{}, "") catch return;
            pos = .{ .block = pos.block + 1, .off = 0 };
        }
    }
    const st = a.styleAt(pos);
    a.d.replace(pos.block, pos.off, 0, s, st) catch return;
    pos.off += @intCast(s.len);
    a.sel = doc.Sel.caret(pos);
    a.goal_x = null;
    if (std.mem.eql(u8, s, " ")) a.markdownShortcut();
    // "[[" asks which note to link to
    if (std.mem.eql(u8, s, "[") and pos.off >= 2 and std.mem.eql(u8, a.blk(pos.block).text.items[pos.off - 2 .. pos.off], "[[") and a.blk(pos.block).attrs.kind != .code and a.blk(pos.block).attrs.kind != .chart) {
        a.d.replace(pos.block, pos.off - 2, 2, "", 0) catch {};
        a.sel = doc.Sel.caret(.{ .block = pos.block, .off = pos.off - 2 });
        a.openQuick(.link);
    }
    if (s.len == 1 and std.mem.indexOfScalar(u8, "*_`~=", s[0]) != null) a.inlineMarkdown();
    // "/" on an empty line: the Insert menu, filtered by what follows
    if (std.mem.eql(u8, s, "/") and pos.off == 1 and a.blk(pos.block).len() == 1) switch (a.blk(pos.block).attrs.kind) {
        .code, .chart, .table, .image => {},
        else => {
            a.changed();
            a.openMenu(.{ .block = pos.block, .off = 0 });
            return;
        },
    };
    a.changed();
}

/// "# " heading, "- " or "* " bullet, "1. " number, "[] " checklist, "> " quote, "``` "
/// code. Ctrl+Z right after takes the shortcut back (it is its own undo step).
pub fn markdownShortcut(a: *App) void {
    const pos = a.sel.head;
    const b = a.blk(pos.block);
    if (b.attrs.kind == .code or b.attrs.kind == .chart or b.attrs.kind == .table or b.attrs.kind == .image) return;
    const t = b.text.items[0..pos.off];
    const Rule = struct { pre: []const u8, kind: doc.Kind, checked: bool = false };
    const rules = [_]Rule{
        .{ .pre = "# ", .kind = .h1 },             .{ .pre = "## ", .kind = .h2 },     .{ .pre = "### ", .kind = .h3 },
        .{ .pre = "- ", .kind = .bullet },         .{ .pre = "* ", .kind = .bullet },  .{ .pre = "1. ", .kind = .number },
        .{ .pre = "[] ", .kind = .check },         .{ .pre = "[ ] ", .kind = .check }, .{ .pre = "[x] ", .kind = .check, .checked = true },
        .{ .pre = "> ", .kind = .quote },          .{ .pre = "``` ", .kind = .code },  .{ .pre = "```chart ", .kind = .chart },
        .{ .pre = "```mermaid ", .kind = .chart },
    };
    if (std.mem.eql(u8, t, "$$ ") and b.attrs.kind != .chart and b.attrs.kind != .code) {
        a.d.commit(a.sel);
        a.d.begin(a.sel, .other);
        a.d.replace(pos.block, 0, 3, "math ", 0) catch return;
        var at = b.attrs;
        at.kind = .chart;
        at.checked = false;
        a.d.setAttrs(pos.block, at);
        a.sel = doc.Sel.caret(.{ .block = pos.block, .off = 5 });
        a.d.commit(a.sel);
        a.d.begin(a.sel, .other);
        return;
    }
    // "```gantt ", "```flow ", "```mind "…: a chart block that keeps its type word
    if (t.len > 4 and std.mem.startsWith(u8, t, "```") and t[t.len - 1] == ' ' and b.attrs.kind != .chart) {
        const w = t[3 .. t.len - 1];
        if (!std.mem.eql(u8, w, "chart") and chart_mod.typeOfWord(w) != null) {
            a.d.commit(a.sel);
            a.d.begin(a.sel, .other);
            a.d.replace(pos.block, 0, 3, "", 0) catch return;
            var at = b.attrs;
            at.kind = .chart;
            at.checked = false;
            a.d.setAttrs(pos.block, at);
            a.sel = doc.Sel.caret(.{ .block = pos.block, .off = @intCast(t.len - 3) });
            a.d.commit(a.sel);
            a.d.begin(a.sel, .other);
            return;
        }
    }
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
pub fn inlineMarkdown(a: *App) void {
    const pos = a.sel.head;
    const b = a.blk(pos.block);
    if (b.attrs.kind == .code or b.attrs.kind == .chart or b.attrs.kind == .table or b.attrs.kind == .image) return;
    const t = b.text.items[0..pos.off];
    const S = font.Style;
    const Rule = struct { d: []const u8, mask: doc.St };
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

pub fn enter(a: *App, soft: bool) void {
    if (a.blk(a.sel.head.block).attrs.kind == .table and !soft) return a.tableEnter();
    a.d.begin(a.sel, .other);
    defer a.d.commit(a.sel);
    var pos = a.sel.head;
    if (!a.sel.empty()) pos = a.deleteSel() catch return;
    if (a.blk(pos.block).attrs.kind == .page_break) {
        if (pos.block + 1 < a.d.blocks.items.len and a.blk(pos.block + 1).attrs.kind == .p) {
            pos = .{ .block = pos.block + 1, .off = 0 };
        } else {
            _ = a.d.insertBlock(pos.block + 1, .{}, "") catch return;
            pos = .{ .block = pos.block + 1, .off = 0 };
        }
    }
    const b = a.blk(pos.block);
    const literal = b.attrs.kind == .code or b.attrs.kind == .chart;
    if (soft or (literal and !(pos.off == b.len() and b.len() > 0 and b.text.items[b.len() - 1] == '\n'))) {
        a.d.replace(pos.block, pos.off, 0, "\n", a.styleAt(pos)) catch return;
        a.sel = doc.Sel.caret(.{ .block = pos.block, .off = pos.off + 1 });
        a.changed();
        return;
    }
    if (literal) {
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
    if (next.kind == .h1 or next.kind == .h2 or next.kind == .h3 or next.kind == .image or next.kind == .page_break or literal) next = .{};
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

pub fn backspace(a: *App, word: bool) void {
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
        // after a picture: an empty line goes away, else the caret steps onto the picture
        if (b.attrs.kind == .p and b.attrs.indent == 0 and pos.block > 0 and a.blk(pos.block - 1).attrs.kind == .image) {
            const prev = pos.block - 1;
            if (b.len() == 0) a.d.removeBlock(pos.block, a.blk(prev).id, a.pg().tops.items[pos.block] - a.pg().tops.items[prev]) catch return;
            a.sel = doc.Sel.caret(.{ .block = prev, .off = a.blk(prev).len() });
            a.changed();
            return;
        }
        // after a table: an empty line goes away, else the caret steps into the table
        if (b.attrs.kind == .p and b.attrs.indent == 0 and pos.block > 0 and a.blk(pos.block - 1).attrs.kind == .table) {
            const prev = pos.block - 1;
            if (b.len() == 0) a.d.removeBlock(pos.block, a.blk(prev).id, a.pg().tops.items[pos.block] - a.pg().tops.items[prev]) catch return;
            a.sel = doc.Sel.caret(.{ .block = prev, .off = a.blk(prev).len() });
            a.changed();
            return;
        }
        // the picture goes; its caption stays as plain text (undo brings the picture back)
        if (b.attrs.kind == .image) {
            a.d.setAttrs(pos.block, .{});
            a.changed();
            return;
        }
        if (pos.block > 0 and a.blk(pos.block - 1).attrs.kind == .page_break) {
            const prev = pos.block - 1;
            a.d.removeBlock(prev, b.id, a.pg().tops.items[prev] - a.pg().tops.items[pos.block]) catch return;
            a.sel = doc.Sel.caret(.{ .block = prev, .off = 0 });
            a.changed();
            return;
        }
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
    var from = if (word) layout.wordLeft(a.gpa, b.text.items, pos.off) else l.stepLeft(pos.off);
    if (b.attrs.kind == .table) {
        // at a cell's start the caret steps back into the cell before; a cell never merges
        if (isSep(b.text.items[pos.off - 1])) {
            a.sel = doc.Sel.caret(.{ .block = pos.block, .off = pos.off - 1 });
            return;
        }
        var k = pos.off;
        while (k > from and !isSep(b.text.items[k - 1])) k -= 1;
        from = k;
    }
    a.d.replace(pos.block, from, pos.off - from, "", 0) catch return;
    a.sel = doc.Sel.caret(.{ .block = pos.block, .off = from });
    a.changed();
}

pub fn deleteFwd(a: *App, word: bool) void {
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
        if (b.attrs.kind == .table) return;
        if (pos.block + 1 < a.d.blocks.items.len) {
            const dy = a.pg().tops.items[pos.block + 1] - a.pg().tops.items[pos.block];
            a.d.join(pos.block, dy) catch return;
        }
        a.changed();
        return;
    }
    const l = a.pg().lay(b);
    var to = if (word) layout.wordRight(a.gpa, b.text.items, pos.off) else l.stepRight(pos.off);
    if (b.attrs.kind == .table) {
        if (isSep(b.text.items[pos.off])) return;
        var k = pos.off;
        while (k < to and !isSep(b.text.items[k])) k += 1;
        to = k;
    }
    a.d.replace(pos.block, pos.off, to - pos.off, "", 0) catch return;
    a.changed();
}
