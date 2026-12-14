const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const sys = app.sys;
const doc = app.doc;
const shapes = app.shapes;
const images_mod = app.images_mod;
const title = App.title;
const refilter = App.refilter;
const refreshLinks = App.refreshLinks;
const saveNow = App.saveNow;
const open = App.open;
const newNote = App.newNote;
const adoptNew = App.adoptNew;
const text = App.text;
const closeGraph = App.closeGraph;
const openQuick = App.openQuick;
const noteTitle = App.noteTitle;
const ensureVisible = App.ensureVisible;
const blk = App.blk;

// ------------------------------------------------------------ daily notes and templates

pub const templates_folder = "Templates";

pub const daily_folder = "Daily";

/// strftime of local time `s` seconds since the epoch.
pub fn timeStr(buf: []u8, fmt: [*:0]const u8, s: i64) []u8 {
    var t: c.time_t = @intCast(s);
    var tm: c.struct_tm = undefined;
    _ = c.localtime_r(&t, &tm);
    const n = c.strftime(buf.ptr, buf.len, fmt, &tm);
    return buf[0..n];
}

/// {{date}} {{time}} {{weekday}} {{yesterday}} {{tomorrow}}, for the moment `ms`.
pub fn expandTemplate(d: *doc.Doc, ms: i64) void {
    const s = @divTrunc(ms, 1000);
    d.begin(.{}, .other);
    for (d.blocks.items, 0..) |*b, bi| {
        var at: usize = 0;
        while (std.mem.indexOfPos(u8, b.text.items, at, "{{")) |open_at| {
            const close = std.mem.indexOfPos(u8, b.text.items, open_at + 2, "}}") orelse break;
            const name = std.mem.trim(u8, b.text.items[open_at + 2 .. close], " ");
            var vb: [64]u8 = undefined;
            const val: ?[]u8 = if (std.ascii.eqlIgnoreCase(name, "date")) timeStr(&vb, "%Y-%m-%d", s) else if (std.ascii.eqlIgnoreCase(name, "time")) timeStr(&vb, "%H:%M", s) else if (std.ascii.eqlIgnoreCase(name, "weekday")) timeStr(&vb, "%A", s) else if (std.ascii.eqlIgnoreCase(name, "yesterday")) timeStr(&vb, "%Y-%m-%d", s - 86400) else if (std.ascii.eqlIgnoreCase(name, "tomorrow")) timeStr(&vb, "%Y-%m-%d", s + 86400) else null;
            const v = val orelse {
                at = close + 2;
                continue;
            };
            const st = b.styles.items[open_at];
            d.replace(@intCast(bi), @intCast(open_at), @intCast(close + 2 - open_at), v, st) catch break;
            at = open_at + v.len;
        }
    }
    d.commit(.{});
    d.forgetHistory();
}

/// A new note in `folder` made from the template note `ti` (its pictures copied too), its
/// title replaced by `title` when given.
pub fn fromTemplate(a: *App, ti: usize, folder: []const u8, new_title: ?[]const u8, ms: i64) void {
    a.saveNow();
    const src_dir = a.gpa.dupe(u8, a.st.notes.items[ti].dir) catch return;
    defer a.gpa.free(src_dir);
    var d = a.st.load(src_dir) catch |e| {
        std.log.err("cannot read the template: {s}", .{@errorName(e)});
        return;
    };
    expandTemplate(&d, ms);
    if (new_title) |t| {
        d.begin(.{}, .other);
        d.replace(0, 0, d.blocks.items[0].len(), t, 0) catch {};
        d.commit(.{});
        d.forgetHistory();
    }
    // written as soon as it opens (and its directory named after its title)
    d.saved_version = d.version +% 1;
    if (!a.adoptNew(d, folder)) return;
    const dst = a.st.notes.items[a.note.?].dir;
    for (a.d.blocks.items) |b| if (b.attrs.kind == .image) {
        var pa: [4096]u8 = undefined;
        var pb: [4096]u8 = undefined;
        const from = images_mod.fileName(&pa, src_dir, b.attrs.media) catch continue;
        const to = images_mod.fileName(&pb, dst, b.attrs.media) catch continue;
        const data = sys.readFile(a.gpa, from, 256 << 20) catch continue;
        defer a.gpa.free(data);
        sys.writeAtomic(to, data) catch |e| a.ioFail("copy a template picture", e);
    };
    // the caret goes to the end of the note, ready to write
    const last: u32 = @intCast(a.d.blocks.items.len - 1);
    a.sel = doc.Sel.caret(.{ .block = last, .off = a.blk(last).len() });
    a.saveNow();
    a.refreshLinks();
    a.ensureVisible(a.note.?);
}

pub fn folderIndex(a: *App, name: []const u8) ?usize {
    for (a.st.folders.items, 0..) |f, i| if (std.ascii.eqlIgnoreCase(f, name)) return i;
    return null;
}

pub fn noteTitled(a: *App, t: []const u8) ?usize {
    for (a.st.notes.items, 0..) |_, i| if (std.ascii.eqlIgnoreCase(a.noteTitle(i), t)) return i;
    return null;
}

/// Today's note ("2026-12-12" in Daily), made from Templates/Daily when there is one.
pub fn openDaily(a: *App) void {
    if (a.graph_on) a.closeGraph();
    var db: [32]u8 = undefined;
    const ms = sys.wallMs();
    const today = timeStr(&db, "%Y-%m-%d", @divTrunc(ms, 1000));
    if (a.noteTitled(today)) |i| {
        if (a.note != i) a.open(i);
        a.ensureVisible(i);
        return;
    }
    if (a.folderIndex(daily_folder) == null) a.st.createFolder(daily_folder) catch return;
    const folder = a.st.folders.items[a.folderIndex(daily_folder).?];
    var tpl: ?usize = null;
    for (a.st.notes.items, 0..) |m, i| if (std.ascii.eqlIgnoreCase(m.folder, templates_folder) and std.ascii.eqlIgnoreCase(a.noteTitle(i), "Daily")) {
        tpl = i;
    };
    if (tpl) |ti| {
        a.fromTemplate(ti, folder, today, ms);
    } else {
        a.saveNow();
        var d = doc.Doc.initEmpty(a.gpa) catch return;
        d.blocks.items[0].text.appendSlice(a.gpa, today) catch {};
        d.blocks.items[0].styles.appendNTimes(a.gpa, 0, today.len) catch {};
        _ = d.insertBlock(1, .{}, "") catch {};
        d.forgetHistory();
        d.saved_version = d.version +% 1;
        if (!a.adoptNew(d, folder)) return;
        a.sel = doc.Sel.caret(.{ .block = 1, .off = 0 });
        a.saveNow();
    }
    a.folder = a.folderIndex(daily_folder);
    a.refilter();
    a.ensureVisible(a.note.?);
}

/// The nearest daily note before (dir < 0) or after the open one.
pub fn stepDaily(a: *App, dir: i32) void {
    const cur = a.d.title();
    if (!isDate(cur)) return;
    var best: ?usize = null;
    for (a.st.notes.items, 0..) |_, i| {
        const t = a.noteTitle(i);
        if (!isDate(t) or a.note == i) continue;
        const ord = std.mem.order(u8, t, cur);
        if ((dir < 0 and ord != .lt) or (dir > 0 and ord != .gt)) continue;
        if (best) |b| {
            const o2 = std.mem.order(u8, t, a.noteTitle(b));
            if ((dir < 0 and o2 == .gt) or (dir > 0 and o2 == .lt)) best = i;
        } else best = i;
    }
    const i = best orelse return;
    a.open(i);
    a.ensureVisible(i);
}

pub fn isDate(t: []const u8) bool {
    if (t.len != 10 or t[4] != '-' or t[7] != '-') return false;
    for (t, 0..) |ch, k| if (k != 4 and k != 7 and !std.ascii.isDigit(ch)) return false;
    return true;
}

/// Picks a template; with none yet, starts one in Templates.
pub fn chooseTemplate(a: *App) void {
    for (a.st.notes.items) |m| if (std.ascii.eqlIgnoreCase(m.folder, templates_folder)) return a.openQuick(.template);
    a.saveNow();
    if (a.folderIndex(templates_folder) == null) a.st.createFolder(templates_folder) catch return;
    const folder = a.st.folders.items[a.folderIndex(templates_folder).?];
    var d = doc.Doc.initEmpty(a.gpa) catch return;
    _ = d.insertBlock(1, .{}, "Write the template here. {{date}}, {{time}}, {{weekday}}, {{yesterday}} and {{tomorrow}} fill in when it is used. A template titled Daily shapes each day's note.") catch {};
    d.forgetHistory();
    if (!a.adoptNew(d, folder)) return;
    a.folder = a.folderIndex(templates_folder);
    a.refilter();
}

pub fn deleteNote(a: *App) void {
    a.stopAudio();
    const i = a.note orelse return;
    if (a.isLocked()) return;
    a.saveNow();
    a.dropTab(a.st.notes.items[i].dir);
    a.st.trash(i) catch |e| {
        std.log.err("cannot move to trash: {s}", .{@errorName(e)});
        return;
    };
    a.note = null;
    a.refilter();
    if (a.visible.items.len > 0) a.open(a.visible.items[0]) else a.newNote();
}

pub fn changed(a: *App) void {
    if (a.d.refused) {
        a.d.refused = false;
        a.sel = a.clampSel(a.sel);
        _ = a.isLocked();
    }
    a.ink_dirty = true;
    a.save_at = sys.nowMs() + 700;
    a.needs_frame = true;
    a.blink_epoch = sys.nowMs();
    // keep the list entry fresh for the title shown in the sidebar
}
