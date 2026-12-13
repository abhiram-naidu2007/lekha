const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const doc = app.doc;
const store = app.store;
const chart_mod = app.chart_mod;
const table = app.table;
const tape = app.tape;
const Back = app.Back;
const TagCount = app.TagCount;
const deinit = App.deinit;
const closeSide = App.closeSide;
const title = App.title;
const text = App.text;
const lightGraph = App.lightGraph;
const ensureVisible = App.ensureVisible;
const newNoteTitled = App.newNoteTitled;
const exitReplay = App.exitReplay;
const inside = App.inside;
const sweepPictures = App.sweepPictures;

// ------------------------------------------------------------ notes

pub fn refilter(a: *App) void {
    a.visible.clearRetainingCapacity();
    for (a.st.notes.items, 0..) |*m, i| {
        if (a.folder) |f| if (!std.mem.eql(u8, m.folder, a.st.folders.items[f])) continue;
        if (a.search.text.items.len > 0 and !store.Store.matches(m, a.search.text.items)) continue;
        a.visible.append(a.gpa, i) catch {};
    }
    a.refreshLinks();
    a.refreshTags();
    a.lightGraph();
}

pub fn refilterPub(a: *App) void {
    a.refilter();
}

pub fn clearBacks(a: *App) void {
    for (a.backlinks.items) |bk| a.gpa.free(bk.ctx);
    for (a.mentions.items) |bk| a.gpa.free(bk.ctx);
    a.backlinks.clearRetainingCapacity();
    a.mentions.clearRetainingCapacity();
}

/// Backlinks (notes whose links name this note's title) and unlinked mentions (notes whose
/// text names it as a whole word, without a link): the web of a research notebook.
pub fn refreshLinks(a: *App) void {
    a.clearBacks();
    const cur = a.note orelse return;
    var low_buf: [256]u8 = undefined;
    const t = a.d.title();
    if (t.len == 0 or t.len > low_buf.len) return;
    for (t, 0..) |ch, k| low_buf[k] = std.ascii.toLower(ch);
    const low = low_buf[0..t.len];
    for (a.st.notes.items, 0..) |*m, i| {
        if (i == cur) continue;
        var linked = false;
        var it = std.mem.splitScalar(u8, m.links, '\n');
        while (it.next()) |l| {
            const tab = std.mem.indexOfScalar(u8, l, '\t') orelse continue;
            if (!std.mem.eql(u8, l[0..tab], low)) continue;
            linked = true;
            const ctx = a.gpa.dupe(u8, l[tab + 1 ..]) catch continue;
            a.backlinks.append(a.gpa, .{ .note = i, .ctx = ctx }) catch a.gpa.free(ctx);
            break;
        }
        if (linked or low.len < 3 or a.mentions.items.len >= 30) continue;
        var from: usize = 0;
        while (std.mem.indexOfPos(u8, m.search, from, low)) |at| : (from = at + 1) {
            const before_ok = at == 0 or !std.ascii.isAlphanumeric(m.search[at - 1]);
            const e = at + low.len;
            const after_ok = e >= m.search.len or !std.ascii.isAlphanumeric(m.search[e]);
            if (!(before_ok and after_ok)) continue;
            // the line around the mention, from the lower-cased search text
            var s0 = at;
            while (s0 > 0 and m.search[s0 - 1] != '\n' and at - s0 < 60) s0 -= 1;
            var s1 = e;
            while (s1 < m.search.len and m.search[s1] != '\n' and s1 - e < 80) s1 += 1;
            const ctx = a.gpa.dupe(u8, m.search[s0..s1]) catch break;
            a.mentions.append(a.gpa, .{ .note = i, .ctx = ctx }) catch a.gpa.free(ctx);
            break;
        }
    }
}

pub fn refreshTags(a: *App) void {
    for (a.tag_list.items) |tg| a.gpa.free(tg.name);
    a.tag_list.clearRetainingCapacity();
    for (a.st.notes.items) |*m| {
        var it = std.mem.splitScalar(u8, m.tags, '\n');
        outer: while (it.next()) |tg| {
            if (tg.len == 0) continue;
            for (a.tag_list.items) |*e| if (std.mem.eql(u8, e.name, tg)) {
                e.count += 1;
                continue :outer;
            };
            const name = a.gpa.dupe(u8, tg) catch continue;
            a.tag_list.append(a.gpa, .{ .name = name, .count = 1 }) catch a.gpa.free(name);
        }
    }
    std.sort.pdq(TagCount, a.tag_list.items, {}, struct {
        fn gt(_: void, x: TagCount, y: TagCount) bool {
            if (x.count != y.count) return x.count > y.count;
            return std.mem.lessThan(u8, x.name, y.name);
        }
    }.gt);
    a.refreshVault();
}

/// Days with writing (a note created or edited that day) and tag counts, for the
/// "calendar notes" and "bar tags" charts.
pub fn refreshVault(a: *App) void {
    a.vault_tags.clearRetainingCapacity();
    for (a.tag_list.items) |tg| a.vault_tags.append(a.gpa, .{ .name = tg.name, .count = tg.count }) catch {};
    a.vault_days.clearRetainingCapacity();
    for (a.st.notes.items) |m| {
        const d1 = chart_mod.dayOf(m.modified);
        a.vault_days.append(a.gpa, .{ d1, 1 }) catch {};
        if (m.created != 0) {
            const d0 = chart_mod.dayOf(m.created);
            if (d0 != d1) a.vault_days.append(a.gpa, .{ d0, 1 }) catch {};
        }
    }
    std.sort.pdq([2]i32, a.vault_days.items, {}, struct {
        fn lt(_: void, x: [2]i32, y: [2]i32) bool {
            return x[0] < y[0];
        }
    }.lt);
    // merge equal days
    var w: usize = 0;
    for (a.vault_days.items) |dc| {
        if (w > 0 and a.vault_days.items[w - 1][0] == dc[0]) {
            a.vault_days.items[w - 1][1] += dc[1];
        } else {
            a.vault_days.items[w] = dc;
            w += 1;
        }
    }
    a.vault_days.shrinkRetainingCapacity(w);
    a.vault.days = a.vault_days.items;
    a.vault.tags = a.vault_tags.items;
    a.vault.gen +%= 1;
    a.page.vault = &a.vault;
    a.page.images = &a.imgs;
    a.page.dir = if (a.note) |i| a.st.notes.items[i].dir else "";
    a.needs_frame = true;
}

/// Opens the note a link names (by title, ignoring case); a link to a note that does not
/// exist yet creates it, so writing [[New idea]] and clicking it starts that note.
pub fn followLink(a: *App, target: []const u8) void {
    const t = std.mem.trim(u8, target, " ");
    if (t.len == 0) return;
    for (a.st.notes.items, 0..) |*m, i| {
        const title_i = if (a.note == i) a.d.title() else m.title;
        if (std.ascii.eqlIgnoreCase(title_i, t)) {
            if (a.note != i) a.open(i);
            a.ensureVisible(a.note orelse i);
            return;
        }
    }
    a.newNoteTitled(t);
}

pub fn noteByDir(a: *App, dir: []const u8) ?usize {
    for (a.st.notes.items, 0..) |m, i| if (std.mem.eql(u8, m.dir, dir)) return i;
    return null;
}

/// Records the open note in the history (after the current place, dropping what was ahead).
pub fn pushHistory(a: *App) void {
    const i = a.note orelse return;
    const dir = a.st.notes.items[i].dir;
    if (a.hist.items.len > 0 and std.mem.eql(u8, a.hist.items[a.hist_i], dir)) return;
    if (a.hist.items.len > 0) {
        for (a.hist.items[a.hist_i + 1 ..]) |h| a.gpa.free(h);
        a.hist.shrinkRetainingCapacity(a.hist_i + 1);
    }
    const d = a.gpa.dupe(u8, dir) catch return;
    a.hist.append(a.gpa, d) catch return a.gpa.free(d);
    if (a.hist.items.len > 200) {
        a.gpa.free(a.hist.orderedRemove(0));
    }
    a.hist_i = a.hist.items.len - 1;
}

/// Back (-1) or forward (+1) through the visited notes.
pub fn goHistory(a: *App, dir: i32) void {
    // the open note may have been renamed since it was recorded
    if (a.note) |i| if (a.hist.items.len > 0) {
        const cur = a.st.notes.items[i].dir;
        if (!std.mem.eql(u8, a.hist.items[a.hist_i], cur)) {
            a.gpa.free(a.hist.items[a.hist_i]);
            a.hist.items[a.hist_i] = a.gpa.dupe(u8, cur) catch return;
        }
    };
    var k: i64 = @as(i64, @intCast(a.hist_i)) + dir;
    while (k >= 0 and k < a.hist.items.len) : (k += dir) {
        if (a.noteByDir(a.hist.items[@intCast(k)])) |ni| {
            a.hist_i = @intCast(k);
            a.navigating = true;
            a.open(ni);
            a.navigating = false;
            a.ensureVisible(ni);
            // open() recorded nothing new: we are moving inside the history
            return;
        }
    }
}

pub fn currentFolder(a: *const App) []const u8 {
    return if (a.folder) |f| a.st.folders.items[f] else "";
}

pub fn saveNow(a: *App) void {
    const i = a.note orelse return;
    // the page shows a moment of the tape, not the note
    if (a.rewind != null) return;
    if (!a.d.dirty()) return;
    a.d.breakTyping();
    const old_dir = a.gpa.dupe(u8, a.st.notes.items[i].dir) catch return;
    defer a.gpa.free(old_dir);
    _ = a.st.save(i, &a.d) catch |e| {
        std.log.err("save failed: {s}", .{@errorName(e)});
        return;
    };
    // the first save with a title renames the note's directory: keep the history pointing at it
    const new_dir = a.st.notes.items[i].dir;
    if (!std.mem.eql(u8, old_dir, new_dir)) {
        for (a.hist.items) |*h| if (std.mem.eql(u8, h.*, old_dir)) {
            const nd = a.gpa.dupe(u8, new_dir) catch continue;
            a.gpa.free(h.*);
            h.* = nd;
        };
    }
    a.tw.flush(new_dir, a.st.saved_hash);
    a.save_at = null;
    a.refreshLinks();
    a.refreshTags();
}

pub fn open(a: *App, index_in: usize) void {
    a.stopAudio();
    a.exitReplay(false);
    var index = index_in;
    if (a.note) |cur| if (cur != index and !a.capture and a.noteIsEmpty()) {
        const want = a.gpa.dupe(u8, a.st.notes.items[index].dir) catch return;
        defer a.gpa.free(want);
        a.st.trash(cur) catch {};
        a.note = null;
        a.refilter();
        index = a.noteByDir(want) orelse return;
    };
    a.saveNow();
    const m = &a.st.notes.items[index];
    if (a.side) |s| if (std.mem.eql(u8, s.dir, m.dir)) a.closeSide();
    const d = a.st.load(m.dir) catch |e| {
        std.log.err("cannot open {s}: {s}", .{ m.dir, @errorName(e) });
        return;
    };
    a.d.deinit();
    a.d = d;
    a.tw.attach(m.dir, a.st.loaded_hash);
    a.d.tape = if (a.cfg.tape) &a.tw else null;
    a.note = index;
    a.sweepPictures();
    a.page.reset();
    a.imgs.clear();
    a.scroll = 0;
    a.scroll_target = 0;
    a.scroll_x = 0;
    a.scroll_x_target = 0;
    a.clearPdfSel();
    a.active_box = 0;
    a.page.active_box = 0;
    a.pdf_form_focus = false;
    _ = app.pdf_mod.commitForm();
    a.refreshBookmarks();
    const last: u32 = @intCast(a.d.blocks.items.len - 1);
    a.sel = doc.Sel.caret(.{ .block = last, .off = a.d.blocks.items[last].len() });
    a.goal_x = null;
    a.pending_style = null;
    a.needs_frame = true;
    if (!a.navigating) a.pushHistory();
    a.ink_dirty = a.d.strokes.items.len > 0;
    a.refreshLinks();
    if (a.graph_on) if (a.gv) |*g| {
        if (g.local) {
            g.markNear(@intCast(index));
            g.alpha = @max(g.alpha, 0.5);
            g.fitted = false;
        }
    };
}

pub fn noteIsEmpty(a: *const App) bool {
    if (a.note == null or a.d.strokes.items.len > 0 or a.d.boxes.items.len > 0 or a.d.recordings.items.len > 0 or a.d.blocks.items.len > 2) return false;
    for (a.d.blocks.items) |b| if (b.text.items.len > 0 or b.attrs.kind == .image or b.attrs.kind == .chart or b.attrs.kind == .table or b.attrs.kind == .page_break) return false;
    return true;
}

pub fn newNote(a: *App) void {
    if (a.noteIsEmpty() and a.rewind == null and !a.graph_on) {
        a.sel = .{};
        a.tool = .text;
        a.needs_frame = true;
        return;
    }
    a.saveNow();
    const d = doc.Doc.initEmpty(a.gpa) catch return;
    _ = a.adoptNew(d, a.currentFolder());
}

/// Makes `d` a new note in `folder` and opens it (the document is taken either way).
pub fn adoptNew(a: *App, d_in: doc.Doc, folder: []const u8) bool {
    a.stopAudio();
    a.exitReplay(false);
    var d = d_in;
    const idx = a.st.create(folder, &d) catch |e| {
        std.log.err("cannot create a note: {s}", .{@errorName(e)});
        d.deinit();
        return false;
    };
    a.d.deinit();
    a.d = d;
    a.tw.attach(a.st.notes.items[idx].dir, null);
    a.d.tape = if (a.cfg.tape) &a.tw else null;
    a.note = idx;
    a.page.reset();
    a.imgs.clear();
    a.scroll = 0;
    a.scroll_target = 0;
    a.scroll_x = 0;
    a.scroll_x_target = 0;
    a.clearPdfSel();
    a.active_box = 0;
    a.page.active_box = 0;
    a.pdf_form_focus = false;
    _ = app.pdf_mod.commitForm();
    a.refreshBookmarks();
    a.sel = .{};
    a.tool = .text;
    a.search.clear();
    a.search_focus = false;
    a.refilter();
    a.needs_frame = true;
    a.pushHistory();
    return true;
}
