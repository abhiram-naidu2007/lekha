const std = @import("std");
const app = @import("app.zig");
const sys = app.sys;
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

/// A note in `folder` shows under `f`: the folder itself or one nested in it.
pub fn inFolder(folder: []const u8, f: []const u8) bool {
    if (!std.mem.startsWith(u8, folder, f)) return false;
    return folder.len == f.len or folder[f.len] == '/';
}

/// The open note is read only; says so.
pub fn isLocked(a: *App) bool {
    if (!a.d.locked or a.rewind != null) return false;
    a.say("Note is locked. Unlock it with a right click or Ctrl+P");
    return true;
}

pub fn refilter(a: *App) void {
    a.visible.clearRetainingCapacity();
    for (a.st.notes.items, 0..) |*m, i| {
        if (a.folder) |f| if (!inFolder(m.folder, a.st.folders.items[f])) continue;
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

pub fn pushTab(a: *App) void {
    const i = a.note orelse return;
    if (a.capture) return;
    const dir = a.st.notes.items[i].dir;
    for (a.tabs.items) |t| if (std.mem.eql(u8, t, dir)) return;
    const d = a.gpa.dupe(u8, dir) catch return;
    a.tabs.append(a.gpa, d) catch return a.gpa.free(d);
    if (a.tabs.items.len > 8) a.gpa.free(a.tabs.orderedRemove(0));
    keepTabs(a);
}

/// The open tabs, kept for the next start as folders under the notes folder, one a line.
fn keepTabs(a: *App) void {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a.gpa);
    for (a.tabs.items) |t| if (std.mem.startsWith(u8, t, a.st.root)) out.print(a.gpa, "{s}\n", .{std.mem.trimStart(u8, t[a.st.root.len..], "/")}) catch return;
    var pb: [1200]u8 = undefined;
    sys.writeAtomic(std.fmt.bufPrint(&pb, "{s}/.tabs", .{a.st.root}) catch return, out.items) catch {};
}

pub fn loadTabs(a: *App) void {
    var pb: [1200]u8 = undefined;
    const data = sys.readFile(a.gpa, std.fmt.bufPrint(&pb, "{s}/.tabs", .{a.st.root}) catch return, 1 << 16) catch return;
    defer a.gpa.free(data);
    var it = std.mem.tokenizeScalar(u8, data, '\n');
    while (it.next()) |l| {
        if (a.tabs.items.len == 8) break;
        const d = std.fmt.allocPrint(a.gpa, "{s}/{s}", .{ a.st.root, l }) catch return;
        // notes deleted or moved since are left out
        if (a.noteByDir(d) == null) {
            a.gpa.free(d);
            continue;
        }
        a.tabs.append(a.gpa, d) catch return a.gpa.free(d);
    }
}

pub fn dropTab(a: *App, dir: []const u8) void {
    for (a.tabs.items, 0..) |t, i| if (std.mem.eql(u8, t, dir)) {
        a.gpa.free(a.tabs.orderedRemove(i));
        return keepTabs(a);
    };
}

/// A folder moved from `old` to `new` (a note, or a folder with notes in it): tabs follow.
pub fn retab(a: *App, old: []const u8, new: []const u8) void {
    for (a.tabs.items) |*t| if (inFolder(t.*, old)) {
        const nd = std.fmt.allocPrint(a.gpa, "{s}{s}", .{ new, t.*[old.len..] }) catch continue;
        a.gpa.free(t.*);
        t.* = nd;
    };
    keepTabs(a);
}

/// The next (+1) or previous (-1) tab.
pub fn stepTab(a: *App, dir: i32) void {
    const n: i32 = @intCast(a.tabs.items.len);
    if (n < 2) return;
    var at: i32 = if (dir > 0) -1 else 0;
    if (a.note) |i| for (a.tabs.items, 0..) |t, k| if (std.mem.eql(u8, t, a.st.notes.items[i].dir)) {
        at = @intCast(k);
    };
    const want = a.tabs.items[@intCast(@mod(at + dir, n))];
    if (a.graph_on) a.closeGraph();
    if (a.noteByDir(want)) |ni| a.open(ni) else a.dropTab(want);
}

/// The note beside this one becomes the one being written, and the other way round.
pub fn swapSide(a: *App) void {
    const s = a.side orelse return a.say("No note is open beside this one");
    const cur = a.note orelse return;
    a.saveNow();
    const was = a.gpa.dupe(u8, a.st.notes.items[cur].dir) catch return;
    defer a.gpa.free(was);
    const ni = a.noteByDir(s.dir) orelse return a.closeSide();
    a.closeSide();
    a.open(ni);
    if (a.noteByDir(was)) |wi| if (a.note != wi) a.openSideNote(wi);
}

pub fn closeTab(a: *App, ti: usize) void {
    if (ti >= a.tabs.items.len) return;
    const was_cur = if (a.note) |ci| std.mem.eql(u8, a.tabs.items[ti], a.st.notes.items[ci].dir) else false;
    a.gpa.free(a.tabs.orderedRemove(ti));
    keepTabs(a);
    if (was_cur and a.tabs.items.len > 0) {
        const next_ti = @min(ti, a.tabs.items.len - 1);
        if (a.noteByDir(a.tabs.items[next_ti])) |ni| {
            a.open(ni);
        }
    }
    a.needs_frame = true;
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
    if (!a.d.dirty() or a.d.locked) return;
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
        retab(a, old_dir, new_dir);
        for (a.hist.items) |*h| if (std.mem.eql(u8, h.*, old_dir)) {
            const nd = a.gpa.dupe(u8, new_dir) catch continue;
            a.gpa.free(h.*);
            h.* = nd;
        };
        if (a.ref) |rf| if (std.mem.eql(u8, rf.dir, old_dir)) {
            if (a.gpa.dupe(u8, new_dir)) |nd| {
                a.gpa.free(rf.dir);
                rf.dir = nd;
            } else |_| {}
        };
        for (a.tabs.items) |*t| if (std.mem.eql(u8, t.*, old_dir)) {
            const nd = a.gpa.dupe(u8, new_dir) catch continue;
            a.gpa.free(t.*);
            t.* = nd;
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
        const drop_dir = a.st.notes.items[cur].dir;
        var ti: usize = 0;
        while (ti < a.tabs.items.len) {
            if (std.mem.eql(u8, a.tabs.items[ti], drop_dir)) a.gpa.free(a.tabs.orderedRemove(ti)) else ti += 1;
        }
        a.st.trash(cur) catch {};
        a.note = null;
        a.refilter();
        index = a.noteByDir(want) orelse return;
    };
    a.saveNow();
    a.keepView();
    const m = &a.st.notes.items[index];
    if (a.side) |s| if (std.mem.eql(u8, s.dir, m.dir)) a.closeSide();
    const d = a.st.load(m.dir) catch |e| {
        std.log.err("cannot open {s}: {s}", .{ m.dir, @errorName(e) });
        return;
    };
    a.d.deinit();
    a.d = d;
    a.d.locked = a.noteLocked(index);
    a.tw.attach(m.dir, a.st.loaded_hash);
    a.d.tape = if (a.cfg.tape) &a.tw else null;
    a.note = index;
    {
        var lbuf: [512]u8 = undefined;
        const lp = std.fmt.bufPrint(&lbuf, "{s}/.locked", .{m.dir}) catch "";
        a.cur_locked = lp.len > 0 and sys.exists(lp);
    }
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
    a.loadView();
    if (!a.navigating) a.pushHistory();
    a.pushTab();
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
        // an empty note left elsewhere comes along to the folder that is open now
        if (a.note) |i| {
            const f = a.currentFolder();
            if (!std.mem.eql(u8, a.st.notes.items[i].folder, f)) {
                var fb: [1024]u8 = undefined;
                if (f.len <= fb.len) {
                    @memcpy(fb[0..f.len], f);
                    a.moveNote(i, fb[0..f.len]);
                }
            }
        }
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
    a.keepView();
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
    a.loadView();
    a.sel = .{};
    a.tool = .text;
    a.search.clear();
    a.search_focus = false;
    a.refilter();
    a.needs_frame = true;
    a.pushHistory();
    a.pushTab();
    return true;
}
