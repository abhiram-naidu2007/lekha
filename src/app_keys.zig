const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const sys = app.sys;
const doc = app.doc;
const table = app.table;
const help = app.help;
const Mods = app.Mods;
const commands = app.commands;
const setZoom = App.setZoom;
const requestQuit = App.requestQuit;
const togglePresent = App.togglePresent;
const presentKey = App.presentKey;
const toggleTablet = App.toggleTablet;
const inkToText = App.inkToText;
const ctxKey = App.ctxKey;
const matchBind = App.matchBind;
const refilter = App.refilter;
const goHistory = App.goHistory;
const saveNow = App.saveNow;
const open = App.open;
const newNote = App.newNote;
const stepDaily = App.stepDaily;
const deleteNote = App.deleteNote;
const changed = App.changed;
const text = App.text;
const graphKey = App.graphKey;
const openQuick = App.openQuick;
const quickKey = App.quickKey;
const run = App.run;
const nextBrush = App.nextBrush;
const inkTool = App.inkTool;
const chooseBrush = App.chooseBrush;
const menuKey = App.menuKey;
const openPanel = App.openPanel;
const panelKey = App.panelKey;
const rewindKey = App.rewindKey;
const setTool = App.setTool;
const folderEditKey = App.folderEditKey;
const toggleEraser = App.toggleEraser;
const diagramFromInk = App.diagramFromInk;
const lassoKey = App.lassoKey;
const openFind = App.openFind;
const closeFind = App.closeFind;
const findKey = App.findKey;
const backspace = App.backspace;
const editKey = App.editKey;

// ------------------------------------------------------------ input: keyboard

pub fn key(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
    a.needs_frame = true;
    a.blink_epoch = sys.nowMs();
    if (a.rewind != null) return a.rewindKey(sym, m);
    if (a.ctx != null and a.ctxKey(sym)) return;
    if (a.panel != .none) return a.panelKey(sym, utf8, m);
    if (a.quick != null) return a.quickKey(sym, utf8, m);
    if (a.folder_edit != null) return a.folderEditKey(sym, utf8, m);
    if (a.wheel.open and a.wheelKey(sym, utf8, m)) return;
    if (a.matchBind(sym, m)) |cmd| return a.run(cmd);
    if (m.ctrl and !m.alt) switch (sym) {
        c.XKB_KEY_Tab, c.XKB_KEY_ISO_Left_Tab => return a.stepTab(if (m.shift) -1 else 1),
        c.XKB_KEY_Page_Down => if (a.tabs.items.len > 1) return a.stepTab(1),
        c.XKB_KEY_Page_Up => if (a.tabs.items.len > 1) return a.stepTab(-1),
        else => {},
    };
    if (a.capture and m.ctrl and (sym == c.XKB_KEY_Return or sym == c.XKB_KEY_KP_Enter)) return a.requestQuit();
    if (a.capture and sym == c.XKB_KEY_Escape and a.menu == null and a.quick == null and a.panel == .none and a.find == null and a.side == null and a.sel.empty()) return a.requestQuit();
    if (a.presenting and a.presentKey(sym)) return;
    if (sym == c.XKB_KEY_F5) return a.togglePresent();
    if (sym == c.XKB_KEY_F11) return a.toggleTablet();
    if (m.ctrl and !m.alt and (sym == c.XKB_KEY_equal or sym == c.XKB_KEY_plus or sym == c.XKB_KEY_KP_Add)) return a.setZoom(a.zoom * 1.1, a.width / 2, a.height / 2);
    if (m.ctrl and !m.alt and (sym == c.XKB_KEY_minus or sym == c.XKB_KEY_KP_Subtract)) return a.setZoom(a.zoom / 1.1, a.width / 2, a.height / 2);
    if (m.ctrl and !m.alt and (sym == c.XKB_KEY_0 or sym == c.XKB_KEY_KP_0)) {
        a.scroll_x_target = 0;
        a.scroll_x = 0;
        return a.setZoom(1, a.width / 2, a.height / 2);
    }
    if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_Return or sym == c.XKB_KEY_KP_Enter)) return a.addPage();
    if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_T or sym == c.XKB_KEY_t)) return a.inkToText();
    if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_A or sym == c.XKB_KEY_a)) return a.toggleRecord();
    if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_O or sym == c.XKB_KEY_o)) return a.openQuick(.headings);
    if (m.ctrl and m.shift and !m.alt and a.tool == .lasso and (sym == c.XKB_KEY_D or sym == c.XKB_KEY_d)) return a.diagramFromInk();
    if (sym == c.XKB_KEY_F1 or (m.ctrl and !m.alt and (sym == c.XKB_KEY_slash or sym == c.XKB_KEY_question))) return a.openPanel(.help);
    if (m.ctrl and !m.alt and sym == c.XKB_KEY_comma) return a.openPanel(.settings);
    if (a.menu != null and a.menuKey(sym, utf8)) return;
    if (a.pdfFormKey(sym, utf8)) return;
    if (a.tool == .text and a.find == null and !a.search_focus and !a.graph_on and !a.d.locked and a.boxKey(sym, utf8, m)) return;
    if (m.ctrl and !m.alt and !m.shift) {
        switch (sym) {
            c.XKB_KEY_p => return a.openQuick(.commands),
            c.XKB_KEY_o, c.XKB_KEY_k => return a.openQuick(.notes),
            c.XKB_KEY_g => return a.run(.graph),
            else => {},
        }
    }
    if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_G or sym == c.XKB_KEY_g)) return a.run(.local_graph);
    if (m.ctrl and !m.shift and !m.alt and (sym == c.XKB_KEY_W or sym == c.XKB_KEY_w) and a.tabs.items.len > 1) {
        if (a.note) |ci| {
            const dir = a.st.notes.items[ci].dir;
            for (a.tabs.items, 0..) |tdir, ti| if (std.mem.eql(u8, tdir, dir)) {
                a.closeTab(ti);
                return;
            };
        }
    }
    if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_F or sym == c.XKB_KEY_f)) return a.run(.find);
    if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_D or sym == c.XKB_KEY_d)) return a.run(.daily);
    if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_R or sym == c.XKB_KEY_r)) return a.run(.replay);
    if (m.ctrl and !m.shift and !m.alt and (sym == c.XKB_KEY_R or sym == c.XKB_KEY_r)) return a.run(.pdf_theme);
    if (m.ctrl and m.alt and !m.shift and a.find == null) switch (sym) {
        c.XKB_KEY_t => return a.run(.table),
        c.XKB_KEY_Down => return a.run(.table_row),
        c.XKB_KEY_Right => return a.run(.table_col),
        else => {},
    };
    if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_N or sym == c.XKB_KEY_n)) return a.run(.from_template);
    if (a.find != null and a.find.?.focus) return a.findKey(sym, utf8, m);
    if (a.search_focus) return a.searchKey(sym, utf8, m);
    if (a.graph_on) return a.graphKey(sym, m);
    if (sym == c.XKB_KEY_F9) return a.toggleRead();
    if (a.read.on and a.tool == .text and a.readKey(sym, m)) return;

    if (m.ctrl and !m.alt) {
        switch (sym) {
            c.XKB_KEY_n => return a.newNote(),
            c.XKB_KEY_f => return a.openFind(false),
            c.XKB_KEY_h => return a.openFind(true),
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
            c.XKB_KEY_Left => return a.goHistory(-1),
            c.XKB_KEY_Right => return a.goHistory(1),
            c.XKB_KEY_t => return a.setTool(.text),
            c.XKB_KEY_p => return if (a.tool == .pen) a.chooseBrush(nextBrush(a.brush)) else a.setTool(.pen),
            c.XKB_KEY_h => return a.setTool(.marker),
            c.XKB_KEY_e => return if (a.tool == .eraser) a.toggleEraser() else a.setTool(.eraser),
            c.XKB_KEY_l => return a.setTool(.lasso),
            c.XKB_KEY_bracketleft => return a.stepDaily(-1),
            c.XKB_KEY_bracketright => return a.stepDaily(1),
            else => {},
        }
    }
    if (a.tool == .lasso and !(a.find != null and a.find.?.focus) and a.lassoKey(sym, m)) return;
    if (sym == c.XKB_KEY_Escape and a.ring != null) {
        a.ring = null;
        return;
    }
    if (sym == c.XKB_KEY_Escape and a.brush_card) {
        a.brush_card = false;
        return;
    }
    if (sym == c.XKB_KEY_Escape and a.find != null) return a.closeFind();
    if (sym == c.XKB_KEY_Escape) {
        a.clearPdfSel();
        a.active_box = 0;
        a.page.active_box = 0;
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
        const wi = @backingInt(a.inkTool());
        if (sym == c.XKB_KEY_bracketleft) a.widths[wi] = @max(0.6, a.widths[wi] / 1.25);
        if (sym == c.XKB_KEY_bracketright) a.widths[wi] = @min(16, a.widths[wi] * 1.25);
        // typing returns to text
        if (utf8.len == 0 or m.ctrl) return;
        a.setTool(.text);
    }
    a.editKey(sym, utf8, m);
}

pub fn clampSel(a: *App, s: doc.Sel) doc.Sel {
    return .{ .anchor = a.clampPos(s.anchor), .head = a.clampPos(s.head) };
}

pub fn clampPos(a: *App, p: doc.Pos) doc.Pos {
    const bi = @min(p.block, @as(u32, @intCast(a.d.blocks.items.len - 1)));
    return .{ .block = bi, .off = @min(p.off, a.d.blocks.items[bi].len()) };
}

pub fn searchKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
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
