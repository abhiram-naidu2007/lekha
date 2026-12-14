const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const sys = app.sys;
const font = app.font;
const doc = app.doc;
const ink = app.ink;
const theme = app.theme;
const icons = app.icons;
const fuzzy = app.fuzzy;
const chart_mod = app.chart_mod;
const table = app.table;
const settings_mod = app.settings_mod;
const help = app.help;
const Color = app.Color;
const Rect = app.Rect;
const Tool = app.Tool;
const Mods = app.Mods;
const Cmd = app.Cmd;
const commands = app.commands;
const Quick = app.Quick;
const Back = app.Back;
const Drag = app.Drag;
const formatDate = app.formatDate;
const init = App.init;
const deinit = App.deinit;
const u = App.u;
const setZoom = App.setZoom;
const canvasRect = App.canvasRect;
const togglePresent = App.togglePresent;
const toggleTablet = App.toggleTablet;
const inkToText = App.inkToText;
const bindFor = App.bindFor;
const editKeys = App.editKeys;
const pickPdf = App.pickPdf;
const say = App.say;
const exportPdf = App.exportPdf;
const printNote = App.printNote;
const exportChart = App.exportChart;
const title = App.title;
const refilter = App.refilter;
const currentFolder = App.currentFolder;
const saveNow = App.saveNow;
const open = App.open;
const noteIsEmpty = App.noteIsEmpty;
const newNote = App.newNote;
const templates_folder = App.templates_folder;
const fromTemplate = App.fromTemplate;
const openDaily = App.openDaily;
const stepDaily = App.stepDaily;
const chooseTemplate = App.chooseTemplate;
const deleteNote = App.deleteNote;
const changed = App.changed;
const text = App.text;
const textW = App.textW;
const openGraph = App.openGraph;
const closeGraph = App.closeGraph;
const hover = App.hover;
const icon = App.icon;
const textIcon = App.textIcon;
const chooseBrush = App.chooseBrush;
const diagram_samples = App.diagram_samples;
const openMenu = App.openMenu;
const openPanel = App.openPanel;
const applySettings = App.applySettings;
const openWelcome = App.openWelcome;
const enterReplay = App.enterReplay;
const setTool = App.setTool;
const startFolderEdit = App.startFolderEdit;
const makeFolder = App.makeFolder;
const toggleFold = App.toggleFold;
const tidyLastStroke = App.tidyLastStroke;
const clampSel = App.clampSel;
const diagramFromInk = App.diagramFromInk;
const setDash = App.setDash;
const restackInk = App.restackInk;
const openFind = App.openFind;
const blk = App.blk;
const styleAt = App.styleAt;
const deleteSel = App.deleteSel;
const insertText = App.insertText;
const backspace = App.backspace;
const tableAddRow = App.tableAddRow;
const tableAddCol = App.tableAddCol;
const tableDelRow = App.tableDelRow;
const tableDelCol = App.tableDelCol;
const makeTable = App.makeTable;
const makeChart = App.makeChart;
const setKind = App.setKind;
const indent = App.indent;
const setTextColor = App.setTextColor;
const toggleStyle = App.toggleStyle;
const moveBlocks = App.moveBlocks;

// ------------------------------------------------------------ switcher and command palette

pub fn openQuick(a: *App, mode: Quick.Mode) void {
    a.closeQuick();
    if (mode == .highlights) {
        a.gatherHighlights();
        if (a.read.highlights.items.len == 0) return a.say("Nothing is highlighted in this note");
    }
    a.quick = .{ .mode = mode };
    a.search_focus = false;
    a.refreshQuick();
    a.needs_frame = true;
}

pub fn closeQuick(a: *App) void {
    if (a.quick) |*q| {
        q.query.text.deinit(a.gpa);
        q.items.deinit(a.gpa);
    }
    a.quick = null;
    a.needs_frame = true;
}

pub fn refreshQuick(a: *App) void {
    const q = &(a.quick orelse return);
    q.items.clearRetainingCapacity();
    q.sel = 0;
    q.scroll = 0;
    var query: []const u8 = q.query.text.items;
    // ">" switches the switcher to commands, as in code editors
    if (q.mode == .notes and query.len > 0 and query[0] == '>') {
        q.mode = .commands;
        q.query.text.replaceRange(a.gpa, 0, 1, "") catch {};
        q.query.caret -|= 1;
        query = q.query.text.items;
    }
    switch (q.mode) {
        .commands => for (commands, 0..) |cm, i| {
            if (fuzzy.match(query, cm.name)) |m| q.items.append(a.gpa, .{ .what = .{ .cmd = i }, .m = m, .text = cm.name }) catch {};
        },
        .headings => for (a.d.blocks.items, 0..) |b, i| {
            const k = b.attrs.kind;
            if (k != .h1 and k != .h2 and k != .h3) continue;
            if (fuzzy.match(query, b.text.items)) |fm| {
                var mm = fm;
                mm.score = mm.score * 64 - @as(i32, @intCast(@min(i, 63)));
                q.items.append(a.gpa, .{ .what = .{ .block = i }, .m = mm, .text = b.text.items }) catch {};
            }
        },
        .highlights => for (a.read.highlights.items, 0..) |h, i| {
            if (fuzzy.match(query, h.text)) |fm| {
                var mm = fm;
                mm.score = mm.score * 64 - @as(i32, @intCast(@min(i, 63)));
                q.items.append(a.gpa, .{ .what = .{ .mark = i }, .m = mm, .text = h.text }) catch {};
            }
        },
        .trash => for (a.trashed.items, 0..) |t, i| {
            if (fuzzy.match(query, t.title)) |fm| {
                var mm = fm;
                mm.score = mm.score * 64 - @as(i32, @intCast(@min(i, 63)));
                q.items.append(a.gpa, .{ .what = .{ .gone = i }, .m = mm, .text = t.title }) catch {};
            }
        },
        .template => for (a.st.notes.items, 0..) |*m, i| {
            if (!std.ascii.eqlIgnoreCase(m.folder, templates_folder)) continue;
            const name = a.noteTitle(i);
            if (fuzzy.match(query, name)) |fm| q.items.append(a.gpa, .{ .what = .{ .note = i }, .m = fm, .text = name }) catch {};
        },
        .notes, .link => {
            for (a.st.notes.items, 0..) |*m, i| {
                _ = m;
                const name = a.noteTitle(i);
                if (fuzzy.match(query, name)) |fm| {
                    var mm = fm;
                    // recent notes first when the scores tie
                    mm.score = mm.score * 64 - @as(i32, @intCast(@min(i, 63)));
                    q.items.append(a.gpa, .{ .what = .{ .note = i }, .m = mm, .text = name }) catch {};
                }
            }
            if (std.mem.trim(u8, query, " ").len > 0) q.items.append(a.gpa, .{ .what = .create, .m = .{ .score = std.math.minInt(i32) }, .text = query }) catch {};
        },
    }
    if (query.len > 0) {
        std.sort.pdq(Quick.Item, q.items.items, {}, struct {
            fn gt(_: void, x: Quick.Item, y: Quick.Item) bool {
                return x.m.score > y.m.score;
            }
        }.gt);
    }
}

pub fn quickRowH(a: *const App) f32 {
    return @round(a.u(30));
}

pub const quick_rows = 9;

pub fn quickRect(a: *const App) Rect {
    const w = @round(@min(a.u(520), a.width - a.u(40)));
    const q = a.quick orelse return .{ .x = 0, .y = 0, .w = 0, .h = 0 };
    const rows: f32 = @floatFromInt(@min(q.items.items.len, quick_rows));
    const h = a.u(46) + rows * a.quickRowH() + (if (rows > 0) a.u(10) else 0);
    return .{ .x = @round((a.width - w) / 2), .y = @round(@min(a.u(90), a.height * 0.12)), .w = w, .h = @round(h) };
}

pub fn quickRowAt(a: *const App, x: f32, y: f32) ?usize {
    const q = a.quick orelse return null;
    const r = a.quickRect();
    const top = r.y + a.u(46) + a.u(4);
    if (x < r.x or x > r.x + r.w or y < top) return null;
    const row: usize = @intFromFloat((y - top) / a.quickRowH());
    if (row >= @min(q.items.items.len, quick_rows)) return null;
    return q.scroll + row;
}

pub fn quickKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
    const q = &a.quick.?;
    const n = q.items.items.len;
    switch (sym) {
        c.XKB_KEY_Escape => return a.closeQuick(),
        c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => return a.runQuick(m.shift),
        c.XKB_KEY_Up => {
            if (n > 0) q.sel = (q.sel + n - 1) % n;
        },
        c.XKB_KEY_Down, c.XKB_KEY_Tab => {
            if (n > 0) q.sel = (q.sel + 1) % n;
        },
        c.XKB_KEY_BackSpace => {
            if (q.query.text.items.len == 0 and q.mode == .commands) {
                q.mode = .notes;
            } else if (m.ctrl) q.query.clear() else q.query.backspace();
            a.refreshQuick();
        },
        else => {
            if (m.ctrl) {
                // Ctrl+P / Ctrl+O again switch the mode; Ctrl+N/J move like in Emacs and fzf
                switch (sym) {
                    c.XKB_KEY_p => q.mode = .commands,
                    c.XKB_KEY_o, c.XKB_KEY_k => q.mode = .notes,
                    c.XKB_KEY_n, c.XKB_KEY_j => if (n > 0) {
                        q.sel = (q.sel + 1) % n;
                    },
                    else => {},
                }
                if (sym == c.XKB_KEY_p or sym == c.XKB_KEY_o or sym == c.XKB_KEY_k) a.refreshQuick();
            } else if (utf8.len > 0 and utf8[0] >= 0x20) {
                q.query.insert(a.gpa, utf8);
                if (q.mode == .link and std.mem.endsWith(u8, q.query.text.items, "]]")) {
                    q.query.backspace();
                    q.query.backspace();
                    return a.runQuick(true);
                }
                a.refreshQuick();
            }
        },
    }
    // keep the selection in view
    const qq = &a.quick.?;
    if (qq.sel < qq.scroll) qq.scroll = qq.sel;
    if (qq.sel >= qq.scroll + quick_rows) qq.scroll = qq.sel + 1 - quick_rows;
}

pub fn runQuick(a: *App, create: bool) void {
    const q = &a.quick.?;
    if (q.mode == .link) {
        // the chosen title, or what was typed, becomes a link at the caret
        var target: []const u8 = q.query.text.items;
        if (!create and q.items.items.len > 0) switch (q.items.items[q.sel].what) {
            .note => |ni| target = a.noteTitle(ni),
            else => {},
        };
        const t = a.gpa.dupe(u8, std.mem.trim(u8, target, " ")) catch return;
        defer a.gpa.free(t);
        a.closeQuick();
        if (t.len > 0) a.insertLink(t);
        return;
    }
    if (q.mode == .template) {
        if (q.items.items.len == 0) return;
        const ti = q.items.items[q.sel].what.note;
        a.closeQuick();
        const here = a.currentFolder();
        a.fromTemplate(ti, if (std.ascii.eqlIgnoreCase(here, templates_folder)) "" else here, null, sys.wallMs());
        return;
    }
    if (q.mode == .notes and (create or q.items.items.len == 0)) {
        const t = a.gpa.dupe(u8, q.query.text.items) catch return;
        defer a.gpa.free(t);
        a.closeQuick();
        if (std.mem.trim(u8, t, " ").len > 0) a.newNoteTitled(t);
        return;
    }
    if (q.items.items.len == 0) return;
    const it = q.items.items[q.sel];
    switch (it.what) {
        .note => |i| {
            a.closeQuick();
            if (a.note != i) a.open(i);
            a.ensureVisible(i);
        },
        .cmd => |i| {
            a.closeQuick();
            a.run(commands[i].cmd);
        },
        .create => {
            const t = a.gpa.dupe(u8, q.query.text.items) catch return;
            defer a.gpa.free(t);
            a.closeQuick();
            a.newNoteTitled(t);
        },
        .mark => |mi| {
            a.closeQuick();
            a.jumpHighlight(mi);
        },
        .gone => |gi| {
            a.closeQuick();
            a.restoreTrashed(gi);
        },
        .block => |bi| {
            a.closeQuick();
            if (bi < a.d.blocks.items.len) {
                a.moveTo(.{ .block = @intCast(bi), .off = 0 }, false);
                a.revealCaret();
            }
        },
    }
}

pub const Trashed = struct { dir: []u8, title: []u8, when: i64 };

pub fn trashDir(a: *App, buf: []u8) []const u8 {
    return std.fmt.bufPrint(buf, "{s}/.trash", .{a.st.root}) catch "";
}

pub fn clearTrashedList(a: *App) void {
    for (a.trashed.items) |t| {
        a.gpa.free(t.dir);
        a.gpa.free(t.title);
    }
    a.trashed.clearRetainingCapacity();
}

pub fn loadTrashed(a: *App, purge_ms: ?i64) void {
    a.clearTrashedList();
    var tb: [4096]u8 = undefined;
    const td = a.trashDir(&tb);
    const es = sys.listDir(a.gpa, td) catch return;
    defer sys.freeEntries(a.gpa, es);
    const now = sys.wallMs();
    for (es) |e| {
        if (!e.dir or !std.mem.endsWith(u8, e.name, ".lekha")) continue;
        const dir = std.fmt.allocPrint(a.gpa, "{s}/{s}", .{ td, e.name }) catch continue;
        const st = sys.stamp(dir);
        const when: i64 = if (st) |s| @divTrunc(s.mtime_ns, std.time.ns_per_ms) else now;
        if (purge_ms) |age| if (now - when > age) {
            removeTree(a.gpa, dir);
            a.gpa.free(dir);
            continue;
        };
        const nm = a.gpa.dupe(u8, e.name[0 .. e.name.len - ".lekha".len]) catch {
            a.gpa.free(dir);
            continue;
        };
        a.trashed.append(a.gpa, .{ .dir = dir, .title = nm, .when = when }) catch {
            a.gpa.free(dir);
            a.gpa.free(nm);
        };
    }
    std.mem.sort(Trashed, a.trashed.items, {}, struct {
        fn lt(_: void, x: Trashed, y: Trashed) bool {
            return x.when > y.when;
        }
    }.lt);
}

pub fn removeTree(gpa: std.mem.Allocator, dir: []const u8) void {
    const es = sys.listDir(gpa, dir) catch return;
    defer sys.freeEntries(gpa, es);
    for (es) |e| {
        const p = std.fmt.allocPrint(gpa, "{s}/{s}", .{ dir, e.name }) catch continue;
        defer gpa.free(p);
        if (e.dir) removeTree(gpa, p) else sys.removeFile(p) catch {};
    }
    sys.removeHidden(gpa, dir);
    sys.removeDir(dir) catch {};
}

pub fn openTrash(a: *App) void {
    a.loadTrashed(null);
    if (a.trashed.items.len == 0) return a.say("Nothing in the trash");
    a.openQuick(.trash);
}

pub fn restoreTrashed(a: *App, gi: usize) void {
    if (gi >= a.trashed.items.len) return;
    a.saveNow();
    const idx = a.st.adoptDir(a.trashed.items[gi].dir) catch return a.say("Could not bring it back");
    a.refilter();
    a.open(idx);
    a.ensureVisible(idx);
    a.say("Back from the trash");
}

pub fn emptyTrash(a: *App) void {
    a.loadTrashed(0);
    a.clearTrashedList();
    a.say("Trash emptied");
}

pub fn noteTitle(a: *App, i: usize) []const u8 {
    const t = if (a.note == i) a.d.title() else a.st.notes.items[i].title;
    return if (t.len == 0) "New Note" else t;
}

/// The list shows the open note even when the search or folder would hide it.
pub fn ensureVisible(a: *App, i: usize) void {
    for (a.visible.items) |v| if (v == i) return;
    a.folder = null;
    a.search.clear();
    a.refilter();
}

/// Inserts `title` at the caret as a link; typing after it is plain again.
pub fn insertLink(a: *App, title_t: []const u8) void {
    const link: doc.St = font.Style.bits(.{ .link = true });
    a.setTool(.text);
    a.d.begin(a.sel, .other);
    defer a.d.commit(a.sel);
    var pos = a.sel.head;
    if (!a.sel.empty()) pos = a.deleteSel() catch return;
    const st = (a.styleAt(pos) & ~font.Style.bits(.{ .code = true })) | link;
    a.d.replace(pos.block, pos.off, 0, title_t, st) catch return;
    pos.off += @intCast(title_t.len);
    a.sel = doc.Sel.caret(pos);
    a.pending_style = st & ~link;
    a.changed();
}

/// The link under a caret position: its text, if the byte after or before is a link.
pub fn linkAt(a: *App, pos: doc.Pos) ?[]const u8 {
    const sp = linkSpan(&a.d, pos) orelse return null;
    return a.blk(pos.block).text.items[sp[0]..sp[1]];
}

pub fn linkSpan(d: *const doc.Doc, pos: doc.Pos) ?[2]u32 {
    const b = &d.blocks.items[pos.block];
    const link: doc.St = font.Style.bits(.{ .link = true });
    var k = pos.off;
    if (k < b.len() and b.styles.items[k] & link != 0) {} else if (k > 0 and b.styles.items[k - 1] & link != 0) k -= 1 else return null;
    var s0 = k;
    while (s0 > 0 and b.styles.items[s0 - 1] & link != 0) s0 -= 1;
    var e = k;
    while (e < b.len() and b.styles.items[e] & link != 0) e += 1;
    return .{ s0, e };
}

/// A new note with a title and the caret on the line below, ready to write.
pub fn newNoteTitled(a: *App, t: []const u8) void {
    a.newNote();
    const name = std.mem.trim(u8, t, " ");
    a.d.begin(a.sel, .other);
    a.d.replace(0, 0, 0, name, 0) catch {};
    a.d.split(0, @intCast(name.len), .{}) catch {};
    a.sel = doc.Sel.caret(.{ .block = 1, .off = 0 });
    a.d.commit(a.sel);
    a.changed();
}

pub fn run(a: *App, cmd: Cmd) void {
    a.needs_frame = true;
    const S = font.Style;
    switch (cmd) {
        .new_note => a.newNote(),
        .delete_note => a.deleteNote(),
        .pin_note => a.togglePin(),
        .toggle_sidebar => a.sidebar = !a.sidebar,
        .new_folder => {
            a.makeFolder();
            a.refilter();
        },
        .find_note => a.openFind(false),
        .replace => a.openFind(true),
        .find => {
            a.sidebar = true;
            a.search_focus = true;
            a.search.caret = a.search.text.items.len;
        },
        .tool_text => a.setTool(.text),
        .tool_pen => a.setTool(.pen),
        .tool_lasso => a.setTool(.lasso),
        .tool_marker => a.setTool(.marker),
        .tool_eraser => a.setTool(.eraser),
        .h1 => a.setKind(.h1),
        .h2 => a.setKind(.h2),
        .h3 => a.setKind(.h3),
        .body => a.setKind(.p),
        .bullet => a.setKind(.bullet),
        .number => a.setKind(.number),
        .check => a.setKind(.check),
        .quote => a.setKind(.quote),
        .code_block => a.setKind(.code),
        .toggle_checked => a.toggleChecked(),
        .bold => a.toggleStyle(S.bits(.{ .bold = true })),
        .italic => a.toggleStyle(S.bits(.{ .italic = true })),
        .underline => a.toggleStyle(S.bits(.{ .underline = true })),
        .strike => a.toggleStyle(S.bits(.{ .strike = true })),
        .inline_code => a.toggleStyle(S.bits(.{ .code = true })),
        .highlight => a.toggleStyle(S.bits(.{ .highlight = true })),
        .move_up => a.moveBlocks(-1),
        .move_down => a.moveBlocks(1),
        .undo => if (a.d.undoOnce()) |v| {
            a.sel = a.clampSel(v);
            a.changed();
        },
        .redo => if (a.d.redoOnce()) |v| {
            a.sel = a.clampSel(v);
            a.changed();
        },
        .select_all => {
            const last: u32 = @intCast(a.d.blocks.items.len - 1);
            a.sel = .{ .anchor = .{ .block = 0, .off = 0 }, .head = .{ .block = last, .off = a.blk(last).len() } };
        },
        .insert_date, .insert_time => {
            var buf: [32]u8 = undefined;
            var t: c.time_t = @intCast(@divTrunc(sys.wallMs(), 1000));
            var tm: c.struct_tm = undefined;
            _ = c.localtime_r(&t, &tm);
            const n = c.strftime(buf[1..].ptr, buf.len - 1, if (cmd == .insert_date) "%Y-%m-%d" else "%H:%M", &tm);
            a.setTool(.text);
            // a space between it and a word just before
            const h = a.sel.start();
            const bt = a.blk(h.block).text.items;
            const glued = h.off > 0 and !std.ascii.isWhitespace(bt[h.off - 1]) and std.mem.indexOfScalar(u8, "([{\"'", bt[h.off - 1]) == null;
            buf[0] = ' ';
            a.insertText(if (glued) buf[0 .. n + 1] else buf[1 .. n + 1]);
        },
        .graph => if (a.graph_on and !a.gv.?.local) a.closeGraph() else a.openGraph(false),
        .local_graph => if (a.graph_on and a.gv.?.local) a.closeGraph() else a.openGraph(true),
        .tidy_ink => a.tidyLastStroke(),
        .replay => a.enterReplay(),
        .insert_menu => a.openMenu(null),
        .commands => a.openQuick(.commands),
        .help => a.openPanel(.help),
        .settings => a.openPanel(.settings),
        .welcome => a.openWelcome(),
        .brushes => {
            if (a.tool != .pen) a.setTool(.pen);
            a.brush_card = true;
        },
        .link_note => {
            if (a.tool != .text) a.setTool(.text);
            a.openQuick(.link);
        },
        .brush_pen => a.chooseBrush(.pen),
        .brush_ball => a.chooseBrush(.ball),
        .brush_brush => a.chooseBrush(.brush),
        .brush_pencil => a.chooseBrush(.pencil),
        .brush_nib => a.chooseBrush(.nib),
        .table => a.makeTable(null),
        .table_row => if (a.blk(a.sel.head.block).attrs.kind == .table) a.tableAddRow(false),
        .table_col => if (a.blk(a.sel.head.block).attrs.kind == .table) a.tableAddCol(),
        .table_del_row => if (a.blk(a.sel.head.block).attrs.kind == .table) a.tableDelRow(),
        .table_del_col => if (a.blk(a.sel.head.block).attrs.kind == .table) a.tableDelCol(),
        .daily => a.openDaily(),
        .daily_prev => a.stepDaily(-1),
        .daily_next => a.stepDaily(1),
        .from_template => a.chooseTemplate(),
        .chart => a.makeChart(null),
        .chart_days => a.makeChart("calendar notes"),
        .chart_tags => a.makeChart("bar tags"),
        .chart_tasks => a.makeChart("progress tasks"),
        .diagram_flow => a.makeChart(diagram_samples[0]),
        .diagram_mind => a.makeChart(diagram_samples[1]),
        .diagram_tree => a.makeChart(diagram_samples[2]),
        .diagram_seq => a.makeChart(diagram_samples[3]),
        .diagram_timeline => a.makeChart(diagram_samples[4]),
        .diagram_gantt => a.makeChart(diagram_samples[5]),
        .diagram_sankey => a.makeChart(diagram_samples[6]),
        .diagram_class => a.makeChart(diagram_samples[7]),
        .export_chart => a.exportChart(),
        .tablet => a.toggleTablet(),
        .import_pdf => a.pickPdf(),
        .read_mode => a.toggleRead(),
        .highlights => a.openQuick(.highlights),
        .copy_highlights => a.copyHighlights(),
        .pdf_underline => a.underlinePdfSel(),
        .pdf_theme => {
            a.cfg.pdf_theme = !a.cfg.pdf_theme;
            a.cfg.save();
            a.say(if (a.cfg.pdf_theme) "PDF pages follow the theme" else "PDF pages in their own colours");
            a.needs_frame = true;
        },
        .ink_to_text => a.inkToText(),
        .edit_keys => a.editKeys(),
        .zoom_in => a.setZoom(a.zoom * 1.1, a.width / 2, a.height / 2),
        .zoom_out => a.setZoom(a.zoom / 1.1, a.width / 2, a.height / 2),
        .zoom_reset => {
            a.scroll_x_target = 0;
            a.scroll_x = 0;
            a.setZoom(1, a.width / 2, a.height / 2);
        },
        .fit_width => {
            a.scroll_x_target = 0;
            a.scroll_x = 0;
            const target = std.math.clamp((a.canvasRect().w - a.u(48)) / @max(a.page.width, 1), 0.5, 3.0);
            a.setZoom(target, a.width / 2, a.height / 2);
        },
        .toggle_lock => if (a.note) |ni| a.toggleNoteLock(ni),
        .fit_page => {
            a.scroll_x_target = 0;
            a.scroll_x = 0;
            const target = std.math.clamp((a.viewH() - a.u(40)) / (@max(a.page.width, 1) * 1.414), 0.5, 3.0);
            a.setZoom(target, a.width / 2, a.height / 2);
        },
        .color_red => a.setTextColor(1),
        .color_orange => a.setTextColor(2),
        .color_yellow => a.setTextColor(3),
        .color_green => a.setTextColor(4),
        .color_blue => a.setTextColor(5),
        .color_purple => a.setTextColor(6),
        .color_grey => a.setTextColor(7),
        .color_none => a.setTextColor(0),
        .export_pdf => a.exportPdf(),
        .export_note => a.openExport(),
        .properties => app.app_props.openProps(a),
        .copy_path => app.app_props.copyPath(a),
        .show_in_files => app.app_props.showInFiles(a),
        .next_tab => a.stepTab(1),
        .prev_tab => a.stepTab(-1),
        .swap_side => a.swapSide(),
        .sort_edited => a.setSort(.edited),
        .sort_created => a.setSort(.created),
        .sort_title => a.setSort(.title),
        .rename_folder => if (a.folder) |fi| a.startFolderEdit(fi) else a.say("Pick a folder in the sidebar first"),
        .delete_folder => if (a.folder) |fi| {
            if (a.note) |i| if (a.noteIsEmpty() and std.mem.eql(u8, a.st.notes.items[i].folder, a.st.folders.items[fi])) {
                a.st.trash(i) catch {};
                a.note = null;
            };
            a.st.deleteFolder(fi) catch |e| return a.say(if (e == error.NotEmpty) "Move or delete its notes first" else "Could not delete the folder");
            a.folder = null;
            a.refilter();
            if (a.visible.items.len > 0) a.open(a.visible.items[0]) else a.newNote();
            a.say("Folder deleted");
        } else a.say("Pick a folder in the sidebar first"),
        .trash_open => a.openTrash(),
        .record_audio => a.toggleRecord(),
        .play_audio => a.togglePause(),
        .delete_audio => a.deleteRecording(),
        .fill_ink => a.toggleFill(),
        .draw_axes => {
            a.axes_armed = true;
            if (a.tool == .text) a.setTool(.pen);
            a.say("Drag from where the axes meet to their far corner");
        },
        .export_xopp => a.exportXopp(),
        .ticked_down => a.tickedToBottom(),
        .go_heading => a.openQuick(.headings),
        .canvas_continuous => {
            a.cfg.canvas = .continuous;
            a.applySettings(true);
            a.say("Canvas: continuous");
        },
        .canvas_pages => {
            a.cfg.canvas = .pages;
            a.applySettings(true);
            a.say("Canvas: separate A4 pages");
        },
        .two_page => a.toggleTwoPage(),
        .reference => a.toggleRef(),
        .canvas_infinite => {
            a.cfg.canvas = .infinite;
            a.applySettings(true);
            a.say("Canvas: infinite 2D");
        },
        .add_page => a.addPage(),
        .center_page => {
            a.scroll_x_target = 0;
            a.scroll_x = 0;
        },
        .pdf_highlight => a.highlightPdfSel(),
        .present => a.togglePresent(),
        .line_solid => a.setDash(0),
        .ink_to_diagram => a.diagramFromInk(),
        .line_dashed => a.setDash(1),
        .line_dotted => a.setDash(2),
        .print => a.printNote(),
        .ink_front => a.restackInk(true),
        .ink_back => a.restackInk(false),
        .layers => a.openPanel(.layers),
        .color_wheel => a.openWheel(),
        .layer_add => a.layerAdd(),
        .layer_next => a.layerNext(),
        .layer_merge => a.layerMergeDown(),
        .layer_lock => a.layerToggleLock(a.d.active_layer),
        .layer_up => a.layerMove(a.d.active_layer, true),
        .layer_down => a.layerMove(a.d.active_layer, false),
        .ink_duplicate => a.duplicateInk(),
        .ink_align_left => a.alignInk(.left),
        .ink_align_center => a.alignInk(.center),
        .ink_align_right => a.alignInk(.right),
        .ink_align_top => a.alignInk(.top),
        .ink_align_middle => a.alignInk(.middle),
        .ink_align_bottom => a.alignInk(.bottom),
        .ink_spread_h => a.alignInk(.spread_h),
        .ink_spread_v => a.alignInk(.spread_v),
        .callout => a.makeCallout(),
        .play_speed => a.cycleSpeed(),
        .pages_panel => {
            a.refreshBookmarks();
            a.openPanel(.pages);
        },
        .stickers => {
            a.reloadStickers();
            a.openPanel(.stickers);
        },
        .save_sticker => a.saveSelectionSticker(),
        .add_box => a.addFloatBox(null, null),
        .box_bg => a.cycleBoxBg(),
        .box_delete => a.deleteActiveBox(),
        .render_latex => a.renderTexBlock(false),
        .render_typst => a.renderTexBlock(true),
        .trash_empty => a.emptyTrash(),
        .laser => {
            a.laser = !a.laser;
            if (a.laser and a.tool == .text) a.setTool(.pen);
            a.say(if (a.laser) "Laser on: draw to point, it fades. Run it again to stop" else "Laser off");
        },
        .fold_section => {
            var k = a.sel.head.block;
            while (true) {
                const kd = a.d.blocks.items[k].attrs.kind;
                if (kd == .h1 or kd == .h2 or kd == .h3) break a.toggleFold(k);
                if (k == 0) break a.say("Put the caret under a heading first");
                k -= 1;
            }
        },
        .insert_space => {
            a.space_armed = true;
            a.say("Drag down from where the room should go. With an ink tool, the left margin does this too");
        },
        .diagram_er => a.makeChart(diagram_samples[8]),
        .diagram_state => a.makeChart(diagram_samples[9]),
        .copy_markdown => {
            const md = a.markdown() catch return;
            if (a.clipboard_out) |old| a.gpa.free(old);
            a.clipboard_out = md;
        },
    }
}

pub fn toggleChecked(a: *App) void {
    const bi = a.sel.head.block;
    const b = a.blk(bi);
    if (b.attrs.kind != .check) return;
    a.d.begin(a.sel, .other);
    var at = b.attrs;
    at.checked = !at.checked;
    a.d.setAttrs(bi, at);
    a.d.commit(a.sel);
    a.changed();
}

pub fn resort(a: *App) void {
    const keep: ?[*]const u8 = if (a.note) |i| a.st.notes.items[i].dir.ptr else null;
    a.st.sort();
    if (keep) |kp| for (a.st.notes.items, 0..) |m, k| if (m.dir.ptr == kp) {
        a.note = k;
    };
    a.refilter();
}

pub fn pinAt(a: *App, i: usize) void {
    if (a.note != null and a.note.? == i) return a.togglePin();
    const on = !a.st.notes.items[i].pinned;
    a.st.setPinned(i, on) catch return a.say("Could not pin that note");
    a.resort();
    a.say(if (on) "Pinned to the top" else "Unpinned");
}

pub fn setSort(a: *App, o: settings_mod.Sort) void {
    a.cfg.sort = o;
    a.applySettings(true);
    a.say(switch (o) {
        .edited => "Notes sorted by when they were edited",
        .created => "Notes sorted by when they were made",
        .title => "Notes sorted by title",
    });
}

pub fn togglePin(a: *App) void {
    const i = a.note orelse return;
    const dir = a.st.notes.items[i].dir;
    a.st.notes.items[i].pinned = !a.st.notes.items[i].pinned;
    // pinning is saved with the note
    a.d.saved_version = a.d.version -% 1;
    a.saveNow();
    a.st.sort();
    for (a.st.notes.items, 0..) |m, k| if (m.dir.ptr == dir.ptr) {
        a.note = k;
    };
    a.refilter();
}

/// A table as a pipe table, formulas as their values.
pub fn markdownTable(a: *App, out: *std.ArrayList(u8), tt: []const u8) !void {
    var g: table.Grid = .{};
    defer g.deinit(a.gpa);
    try g.build(a.gpa, tt);
    var ev = try table.Eval.init(a.gpa, tt, &g);
    defer ev.deinit(a.gpa);
    for (0..g.rowCount()) |r| {
        if (r > 0) try out.append(a.gpa, '\n');
        try out.append(a.gpa, '|');
        for (0..g.cols) |col| {
            var vb: [64]u8 = undefined;
            const shown = if (g.at(@intCast(r), @intCast(col))) |_| table.format(&vb, ev.cell(g.rows.items[r] + col)) else "";
            try out.append(a.gpa, ' ');
            for (shown) |ch| {
                if (ch == '|') try out.append(a.gpa, '\\');
                try out.append(a.gpa, ch);
            }
            try out.appendSlice(a.gpa, " |");
        }
        if (r == 0) {
            try out.appendSlice(a.gpa, "\n|");
            for (0..g.cols) |_| try out.appendSlice(a.gpa, " --- |");
        }
    }
}

/// The note as Markdown (ink is left out: it has no Markdown form).
pub fn mathSource(t: []const u8) ?[]const u8 {
    var end: usize = 0;
    while (end < t.len and t[end] != ' ' and t[end] != '\n') end += 1;
    if (chart_mod.typeOfWord(t[0..end]) != .math) return null;
    return t[end..];
}

pub fn markdown(a: *App) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a.gpa);
    var in_code = false;
    for (a.d.blocks.items, 0..) |*b, bi| {
        const k = b.attrs.kind;
        if (in_code and k != .code) {
            try out.appendSlice(a.gpa, "```\n");
            in_code = false;
        }
        for (0..b.attrs.indent) |_| try out.appendSlice(a.gpa, "    ");
        switch (k) {
            .p => if (bi == 0 and b.len() > 0) try out.appendSlice(a.gpa, "# "),
            .h1 => try out.appendSlice(a.gpa, if (bi == 0) "# " else "## "),
            .h2 => try out.appendSlice(a.gpa, "### "),
            .h3 => try out.appendSlice(a.gpa, "#### "),
            .bullet => try out.appendSlice(a.gpa, "- "),
            .number => try out.print(a.gpa, "{d}. ", .{a.d.listNumber(@intCast(bi))}),
            .check => try out.appendSlice(a.gpa, if (b.attrs.checked) "- [x] " else "- [ ] "),
            .quote => try out.appendSlice(a.gpa, "> "),
            .code => if (!in_code) {
                try out.appendSlice(a.gpa, "```\n");
                in_code = true;
            },
            .chart => if (mathSource(b.text.items) == null) try out.appendSlice(a.gpa, "```chart\n"),
            .image => if (b.attrs.page > 0)
                try out.print(a.gpa, "[{s}{s}page {d}]({x:0>16}.pdf#page={d})", .{ b.text.items, if (b.len() > 0) ", " else "", b.attrs.page, b.attrs.media, b.attrs.page })
            else
                try out.print(a.gpa, "![{s}]({x:0>16}.png)", .{ b.text.items, b.attrs.media }),
            .table => try a.markdownTable(&out, b.text.items),
            .page_break => try out.appendSlice(a.gpa, "---"),
        }
        if (k == .code) {
            try out.appendSlice(a.gpa, b.text.items);
        } else if (k == .image or k == .table or k == .page_break) {
            // written above
        } else if (k == .chart) {
            if (mathSource(b.text.items)) |src| {
                try out.appendSlice(a.gpa, "$$\n");
                try out.appendSlice(a.gpa, std.mem.trim(u8, src, " \n"));
                try out.appendSlice(a.gpa, "\n$$");
            } else {
                try out.appendSlice(a.gpa, std.mem.trimEnd(u8, b.text.items, "\n"));
                try out.appendSlice(a.gpa, "\n```");
            }
        } else {
            // marks open and close where the style bits change
            const marks = [_]struct { bit: u8, open: []const u8, close: []const u8 }{
                .{ .bit = 1 << 4, .open = "`", .close = "`" },
                .{ .bit = 1 << 0, .open = "**", .close = "**" },
                .{ .bit = 1 << 1, .open = "*", .close = "*" },
                .{ .bit = 1 << 3, .open = "~~", .close = "~~" },
                .{ .bit = 1 << 5, .open = "==", .close = "==" },
                .{ .bit = 1 << 2, .open = "<u>", .close = "</u>" },
            };
            var prev: doc.St = 0;
            for (b.text.items, 0..) |ch, i| {
                const st = b.styles.items[i];
                if (st != prev) {
                    var mi: usize = marks.len;
                    while (mi > 0) {
                        mi -= 1;
                        if (prev & marks[mi].bit != 0 and st & marks[mi].bit == 0) try out.appendSlice(a.gpa, marks[mi].close);
                    }
                    for (marks) |mk| if (st & mk.bit != 0 and prev & mk.bit == 0) try out.appendSlice(a.gpa, mk.open);
                    prev = st;
                }
                try out.append(a.gpa, ch);
            }
            var mi: usize = marks.len;
            while (mi > 0) {
                mi -= 1;
                if (prev & marks[mi].bit != 0) try out.appendSlice(a.gpa, marks[mi].close);
            }
        }
        try out.append(a.gpa, '\n');
    }
    if (in_code) try out.appendSlice(a.gpa, "```\n");
    for (a.d.boxes.items) |bx| if (bx.text.len > 0) {
        try out.append(a.gpa, '\n');
        try out.appendSlice(a.gpa, bx.text);
        try out.append(a.gpa, '\n');
    };
    return out.toOwnedSlice(a.gpa);
}

/// Draws `s` with the bytes at `hits` in `hi` and the rest in `lo`.
pub fn textHits(a: *App, s: []const u8, hits: []const u16, x: f32, baseline: f32, file: u32, size: f32, lo: Color, hi: Color, max_w: f32) void {
    a.line.set(a.fonts, s, file, size);
    const glyphs = a.line.glyphs.items[0..a.line.fit(max_w)];
    for (glyphs, 0..) |g, gi| {
        var on = false;
        for (hits) |h| if (h == g.cluster) {
            on = true;
        };
        a.fonts.draw(a.r, glyphs[gi .. gi + 1], x, baseline, if (on) hi else lo);
    }
}

pub fn drawQuick(a: *App) void {
    const q = &a.quick.?;
    const r = a.r;
    const th = &a.th;
    r.rect(0, 0, a.width, a.height, th.crust.alpha(if (th.paper) 0.12 else 0.35), 0);
    const pr = a.quickRect();
    r.shadow(.{ .x = pr.x, .y = pr.y + a.u(8), .w = pr.w, .h = pr.h }, th.crust.alpha(if (th.paper) 0.25 else 0.6), a.u(12), a.u(24));
    r.border(pr, th.mantle, th.surface2.alpha(0.7), 1, a.u(12));
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    const f_med = a.fonts.fileForWeight(.sans, .medium);
    // the query line
    const qs = a.u(14);
    const qx = pr.x + a.u(42);
    const qb = pr.y + a.u(23) + qs * 0.36;
    a.icon(switch (q.mode) {
        .commands => .search,
        .notes => .search,
        .link, .template => .notes,
        .trash => .trash,
        .headings, .highlights => .notes,
    }, pr.x + a.u(12), pr.y + a.u(11), a.u(24), th.dim, false);
    if (q.query.text.items.len == 0) {
        const hint = switch (q.mode) {
            .commands => "Run a command…",
            .notes => "Open a note, or type a new title…",
            .link => "Link to a note…",
            .template => "Choose a template…",
            .trash => "Recently deleted: pick one to bring it back…",
            .headings => "Go to a heading…",
            .highlights => "Go to a highlight…",
        };
        _ = a.text(hint, qx, qb, f_reg, qs, th.dim, pr.w - a.u(60));
    } else _ = a.text(q.query.text.items, qx, qb, f_reg, qs, th.fg, pr.w - a.u(60));
    const cw = a.textW(q.query.text.items[0..q.query.caret], f_reg, qs);
    r.rect(@round(qx + cw), pr.y + a.u(13), 1.5 * a.scale, a.u(20), th.ink(.accent), 0);
    if (q.items.items.len == 0) return;
    r.rect(pr.x, pr.y + a.u(46), pr.w, 1, th.surface1.alpha(0.8), 0);
    // rows
    const rh = a.quickRowH();
    var y = pr.y + a.u(46) + a.u(4);
    const sz = a.u(12.5);
    const end = @min(q.items.items.len, q.scroll + quick_rows);
    for (q.items.items[q.scroll..end], q.scroll..) |it, i| {
        const row: Rect = .{ .x = pr.x + a.u(6), .y = y, .w = pr.w - a.u(12), .h = rh };
        if (i == q.sel) r.rectR(row, th.surface1.alpha(0.95), a.u(7));
        const base = y + rh / 2 + sz * 0.36;
        const tx = row.x + a.u(10);
        switch (it.what) {
            .note => |ni| {
                // titles may be reallocated by a save while the switcher is open
                const title_now = a.noteTitle(ni);
                const folder = a.st.notes.items[ni].folder;
                const fw = if (folder.len > 0) a.textW(folder, f_reg, a.u(11)) else 0;
                a.textHits(title_now, it.m.pos[0..it.m.n], tx, base, f_med, sz, th.fg, th.ink(.accent), row.w - fw - a.u(40));
                if (folder.len > 0) _ = a.text(folder, row.x + row.w - fw - a.u(10), base, f_reg, a.u(11), th.dim, null);
            },
            .cmd => |ci| {
                const keys = a.bindFor(commands[ci].cmd) orelse commands[ci].keys;
                const kw = if (keys.len > 0) a.textW(keys, f_reg, a.u(11)) else 0;
                a.textHits(it.text, it.m.pos[0..it.m.n], tx, base, f_med, sz, th.fg, th.ink(.accent), row.w - kw - a.u(40));
                if (keys.len > 0) _ = a.text(keys, row.x + row.w - kw - a.u(10), base, f_reg, a.u(11), th.dim, null);
            },
            .block => |bi| {
                const k = a.d.blocks.items[bi].attrs.kind;
                const ind: f32 = switch (k) {
                    .h2 => a.u(14),
                    .h3 => a.u(28),
                    else => 0,
                };
                a.textHits(it.text, it.m.pos[0..it.m.n], tx + ind, base, f_med, sz, th.fg, th.ink(.accent), row.w - ind - a.u(20));
            },
            .mark => |mi| {
                const h = a.read.highlights.items[mi];
                const d = a.u(9);
                r.rectR(.{ .x = tx, .y = y + (rh - d) / 2, .w = d, .h = d }, th.ink(h.ink), d / 2);
                var pb: [24]u8 = undefined;
                const pg = if (h.page > 0) std.fmt.bufPrint(&pb, "p. {d}", .{h.page}) catch "" else "";
                const pw = a.textW(pg, f_reg, a.u(11));
                a.textHits(it.text, it.m.pos[0..it.m.n], tx + a.u(18), base, f_med, sz, th.fg, th.ink(.accent), row.w - pw - a.u(50));
                if (pg.len > 0) _ = a.text(pg, row.x + row.w - pw - a.u(10), base, f_reg, a.u(11), th.dim, null);
            },
            .gone => |gi| {
                const t = a.trashed.items[gi];
                var db: [64]u8 = undefined;
                const date = formatDate(&db, t.when, false);
                const dw = a.textW(date, f_reg, a.u(11));
                a.textHits(t.title, it.m.pos[0..it.m.n], tx, base, f_med, sz, th.fg, th.ink(.accent), row.w - dw - a.u(40));
                _ = a.text(date, row.x + row.w - dw - a.u(10), base, f_reg, a.u(11), th.dim, null);
            },
            .create => {
                a.icon(.plus, tx - a.u(4), y + (rh - a.u(20)) / 2, a.u(20), th.ink(.accent), false);
                var buf: [200]u8 = undefined;
                const what = if (q.mode == .link) "Link to new note" else "New note";
                const label = std.fmt.bufPrint(&buf, "{s} “{s}”", .{ what, it.text[0..@min(it.text.len, 150)] }) catch what;
                _ = a.text(label, tx + a.u(20), base, f_med, sz, th.fg, row.w - a.u(40));
            },
        }
        y += rh;
    }
}

// tool palette
pub const pal_tools = [_]struct { tool: Tool, icon: ?icons.Icon }{
    .{ .tool = .text, .icon = null },
    .{ .tool = .pen, .icon = .pen },
    .{ .tool = .marker, .icon = .marker },
    .{ .tool = .eraser, .icon = .eraser },
    .{ .tool = .lasso, .icon = .lasso },
};

pub const pal_colors = [_]theme.Ink{ .ink, .red, .orange, .yellow, .green, .blue, .purple };

pub const pal_blocks = [_]struct { cmd: Cmd, kind: doc.Kind, label: []const u8 }{
    .{ .cmd = .h1, .kind = .h1, .label = "H1" },
    .{ .cmd = .h2, .kind = .h2, .label = "H2" },
    .{ .cmd = .bullet, .kind = .bullet, .label = "•" },
    .{ .cmd = .number, .kind = .number, .label = "1." },
    .{ .cmd = .check, .kind = .check, .label = "" },
    .{ .cmd = .quote, .kind = .quote, .label = "“" },
    .{ .cmd = .code_block, .kind = .code, .label = "{ }" },
};

pub const pal_block_w = 26;

pub fn colorsInset(a: *const App) f32 {
    const blocks_w = @as(f32, pal_blocks.len) * a.u(pal_block_w);
    const colors_w = @as(f32, pal_colors.len + 1) * a.u(22);
    return @max(0, (blocks_w - colors_w) / 2);
}

pub fn paletteText(a: *const App) bool {
    return a.tool == .text;
}

pub fn paletteRect(a: *const App) Rect {
    const cv = a.canvasRect();
    const n_tools: f32 = pal_tools.len;
    const n_cols: f32 = pal_colors.len + 1;
    const tail = @max(@as(f32, pal_blocks.len) * a.u(pal_block_w), n_cols * a.u(22));
    const w = a.u(8) + n_tools * a.u(30) + a.u(13) + tail + a.u(13) + 2 * a.u(30) + a.u(4);
    const h = a.u(38);
    return .{ .x = @round(cv.x + (cv.w - w) / 2), .y = @round(cv.y + cv.h - h - a.u(16)), .w = @round(w), .h = h };
}

pub fn undoRect(a: *const App, which: usize) Rect {
    const pr = a.paletteRect();
    const bs = a.u(28);
    return .{ .x = pr.x + pr.w - a.u(4) - @as(f32, @floatFromInt(2 - which)) * a.u(30), .y = pr.y + (pr.h - bs) / 2, .w = bs, .h = bs };
}

pub fn drawUndoButtons(a: *App) void {
    const pr = a.paletteRect();
    const ur = a.undoRect(0);
    a.r.rect(ur.x - a.u(7), pr.y + a.u(9), 1, pr.h - a.u(18), a.th.surface2.alpha(0.8), 0);
    for ([_]icons.Icon{ .undo, .redo }, 0..) |ic, i| {
        const rc = a.undoRect(i);
        if (a.hover(rc)) a.r.rectR(rc, a.th.surface1.alpha(0.9), rc.w / 2);
        a.icon(ic, rc.x, rc.y, rc.w, a.th.subtext, false);
    }
}

pub fn drawPalette(a: *App) void {
    defer a.drawUndoButtons();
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
        const ic_now = if (t.tool == .eraser and !a.erase_whole) icons.Icon.eraser_part else t.icon;
        if (ic_now) |ic| a.icon(ic, rc.x, rc.y, bs, col, false) else a.textIcon(rc.x, rc.y, bs, col);
        x += a.u(30);
    }
    x += a.u(4);
    r.rect(x, pr.y + a.u(9), 1, pr.h - a.u(18), th.surface2.alpha(0.8), 0);
    x += a.u(9);
    if (a.paletteText()) {
        const kind = if (a.sel.head.block < a.d.blocks.items.len) a.blk(a.sel.head.block).attrs.kind else .p;
        const f = a.fonts.fileForWeight(.sans, .semibold);
        const sz = a.u(11);
        for (pal_blocks) |pb| {
            const rc: Rect = .{ .x = x, .y = pr.y + (pr.h - bs) / 2, .w = a.u(pal_block_w) - a.u(2), .h = bs };
            const on = kind == pb.kind;
            if (on) r.rectR(rc, th.surface2.alpha(0.9), a.u(8)) else if (a.hover(rc)) r.rectR(rc, th.surface1.alpha(0.9), a.u(8));
            const col = if (on) th.fg else th.subtext;
            if (pb.label.len == 0) {
                a.icon(.checkbox, rc.x + (rc.w - a.u(20)) / 2, rc.y + (rc.h - a.u(20)) / 2, a.u(20), col, false);
            } else {
                const tw = a.textW(pb.label, f, sz);
                _ = a.text(pb.label, rc.x + (rc.w - tw) / 2, rc.y + rc.h / 2 + sz * 0.36, f, sz, col, null);
            }
            x += a.u(pal_block_w);
        }
        return;
    }
    x += a.colorsInset();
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
    a.drawWheelBtn();
}
