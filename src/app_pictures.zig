const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const sys = app.sys;
const doc = app.doc;
const images_mod = app.images_mod;
const sidebarW = App.sidebarW;
const headerH = App.headerH;
const importFile = App.importFile;
const pg = App.pg;
const toPage = App.toPage;
const title = App.title;
const saveNow = App.saveNow;
const newNote = App.newNote;
const changed = App.changed;
const text = App.text;
const closeGraph = App.closeGraph;
const setTool = App.setTool;
const blk = App.blk;
const deleteSel = App.deleteSel;
const revealCaret = App.revealCaret;
const paste = App.paste;

// ------------------------------------------------------------ pictures

/// A PNG from the clipboard or a drop: saved next to the note, shown at the caret.
pub fn pasteImage(a: *App, data: []const u8) void {
    if (a.rewind != null) return;
    if (data.len < 8 or !std.mem.eql(u8, data[0..8], images_mod.png_magic)) return;
    if (a.graph_on) a.closeGraph();
    if (a.note == null) a.newNote();
    // a picture cannot be the title: start the note's body first
    if (a.sel.head.block == 0) {
        a.d.begin(a.sel, .other);
        if (a.d.blocks.items.len == 1) _ = a.d.insertBlock(1, .{}, "") catch return;
        a.d.commit(a.sel);
        a.sel = doc.Sel.caret(.{ .block = 1, .off = 0 });
    }
    a.saveNow();
    const i = a.note orelse return;
    const id = sys.newId();
    var pb: [4096]u8 = undefined;
    const path = images_mod.fileName(&pb, a.st.notes.items[i].dir, id) catch return;
    sys.writeAtomic(path, data) catch |e| {
        std.log.err("cannot save the picture: {s}", .{@errorName(e)});
        return;
    };
    a.setTool(.text);
    a.d.begin(a.sel, .other);
    defer a.d.commit(a.sel);
    var pos = a.sel.head;
    if (!a.sel.empty()) pos = a.deleteSel() catch return;
    const b = a.blk(pos.block);
    const at: u32 = if (b.len() == 0 and b.attrs.kind == .p) pos.block else pos.block + 1;
    if (at == pos.block) {
        a.d.setAttrs(at, .{ .kind = .image, .media = id });
    } else {
        _ = a.d.insertBlock(at, .{ .kind = .image, .media = id }, "") catch return;
    }
    // keep writing below the picture
    if (at + 1 >= a.d.blocks.items.len or a.blk(at + 1).len() > 0 or a.blk(at + 1).attrs.kind != .p) {
        _ = a.d.insertBlock(at + 1, .{}, "") catch return;
    }
    a.sel = doc.Sel.caret(.{ .block = at + 1, .off = 0 });
    a.changed();
    a.revealCaret();
}

/// Files dropped on the window (a text/uri-list): pictures go in, other files as their path.
pub fn dropFiles(a: *App, uris: []const u8, x: f32, y: f32) void {
    if (a.rewind != null) return;
    if (x > a.sidebarW() and y > a.headerH() and !a.graph_on) {
        const p = a.toPage(x, y);
        a.sel = doc.Sel.caret(a.pg().hit(&a.d, p[0], p[1]));
    }
    var it = std.mem.tokenizeAny(u8, uris, "\r\n");
    while (it.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        if (!std.mem.startsWith(u8, line, "file://")) continue;
        var path_buf: [4096]u8 = undefined;
        var n: usize = 0;
        var k: usize = 7;
        // skip a host part ("file://host/path")
        if (k < line.len and line[k] != '/') k = std.mem.indexOfScalarPos(u8, line, k, '/') orelse continue;
        while (k < line.len and n < path_buf.len) : (k += 1) {
            if (line[k] == '%' and k + 2 < line.len) {
                path_buf[n] = std.fmt.parseInt(u8, line[k + 1 .. k + 3], 16) catch '%';
                k += 2;
            } else path_buf[n] = line[k];
            n += 1;
        }
        const path = path_buf[0..n];
        if (std.ascii.endsWithIgnoreCase(path, ".pdf") or std.ascii.endsWithIgnoreCase(path, ".epub") or std.ascii.endsWithIgnoreCase(path, ".xopp")) {
            a.importFile(path);
            continue;
        }
        const data = sys.readFile(a.gpa, path, 128 << 20) catch continue;
        defer a.gpa.free(data);
        if (data.len >= 8 and std.mem.eql(u8, data[0..8], images_mod.png_magic)) {
            a.pasteImage(data);
        } else {
            a.paste(path, true);
            a.paste(" ", true);
        }
    }
    a.needs_frame = true;
}
