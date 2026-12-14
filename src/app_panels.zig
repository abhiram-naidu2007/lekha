const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const sys = app.sys;
const doc = app.doc;
const ink = app.ink;
const theme = app.theme;
const store = app.store;
const icons = app.icons;
const fuzzy = app.fuzzy;
const diagram = app.diagram;
const shapes = app.shapes;
const table = app.table;
const tape = app.tape;
const settings_mod = app.settings_mod;
const help = app.help;
const Rect = app.Rect;
const Mods = app.Mods;
const Cmd = app.Cmd;
const commands = app.commands;
const u = App.u;
const columnW = App.columnW;
const pageOrigin = App.pageOrigin;
const pg = App.pg;
const title = App.title;
const saveNow = App.saveNow;
const open = App.open;
const adoptNew = App.adoptNew;
const noteTitled = App.noteTitled;
const changed = App.changed;
const text = App.text;
const textW = App.textW;
const closeGraph = App.closeGraph;
const toggleRect = App.toggleRect;
const newRect = App.newRect;
const hover = App.hover;
const icon = App.icon;
const closeQuick = App.closeQuick;
const ensureVisible = App.ensureVisible;
const run = App.run;
const resort = App.resort;
const pal_tools = App.pal_tools;
const paletteRect = App.paletteRect;
const thinLine = App.thinLine;
const button = App.button;
const key = App.key;
const blk = App.blk;
const backspace = App.backspace;
const copy = App.copy;

// ------------------------------------------------------------ discoverable UI: header
// buttons, tooltips, the Insert menu, Help, Settings, the Welcome note

pub const HeadBtn = struct { cmd: Cmd, icon: icons.Icon, tip: []const u8 };

pub const head_btns = [_]HeadBtn{
    .{ .cmd = .replay, .icon = .clock, .tip = "Replay how this note was written   Ctrl Shift R" },
    .{ .cmd = .graph, .icon = .graph, .tip = "Graph of your notes   Ctrl G" },
    .{ .cmd = .help, .icon = .help, .tip = "Help: every feature and key   F1" },
    .{ .cmd = .settings, .icon = .gear, .tip = "Settings   Ctrl ," },
};

pub const pal_tips = [_][]const u8{
    "Type   Alt T",
    "Pen   Alt P · click again for brushes and sizes",
    "Highlighter   Alt H",
    "Eraser   Alt E · click again: whole strokes or parts",
    "Lasso: select ink to move, recolour or copy   Alt L",
};

pub const tip_delay = 450;

pub fn zoomPillRect(a: *const App) Rect {
    // left of the microphone, which grows while recording
    const r0 = @constCast(a).recButtonRect();
    return .{ .x = r0.x - a.u(52), .y = r0.y + a.u(2), .w = a.u(44), .h = r0.h - a.u(4) };
}

pub fn paperPillRect(a: *const App) Rect {
    const zr = a.zoomPillRect();
    return .{ .x = zr.x - a.u(68), .y = zr.y, .w = a.u(62), .h = zr.h };
}

pub fn outlinePillRect(a: *const App) Rect {
    const pr = a.paperPillRect();
    return .{ .x = pr.x - a.u(60), .y = pr.y, .w = a.u(54), .h = pr.h };
}

pub fn exportPillRect(a: *const App) Rect {
    const or_ = a.outlinePillRect();
    return .{ .x = or_.x - a.u(58), .y = or_.y, .w = a.u(52), .h = or_.h };
}

pub fn layersPillRect(a: *const App) Rect {
    const er = a.exportPillRect();
    return .{ .x = er.x - a.u(58), .y = er.y, .w = a.u(52), .h = er.h };
}

pub fn stickersPillRect(a: *const App) Rect {
    const lr = a.layersPillRect();
    return .{ .x = lr.x - a.u(64), .y = lr.y, .w = a.u(58), .h = lr.h };
}

pub fn pagesPillRect(a: *const App) Rect {
    const sr = a.stickersPillRect();
    return .{ .x = sr.x - a.u(54), .y = sr.y, .w = a.u(48), .h = sr.h };
}

pub fn dailyPillRect(a: *const App) Rect {
    const pr = a.pagesPillRect();
    return .{ .x = pr.x - a.u(50), .y = pr.y, .w = a.u(44), .h = pr.h };
}

pub fn headBtnRect(a: *const App, i: usize) Rect {
    const nr = a.newRect();
    const k: f32 = @floatFromInt(head_btns.len - i);
    return .{ .x = nr.x - k * a.u(30), .y = nr.y, .w = nr.w, .h = nr.h };
}

pub fn headPress(a: *App, cmd: Cmd) void {
    switch (cmd) {
        .graph => if (a.graph_on) a.closeGraph() else a.run(.graph),
        .insert_menu, .replay => {
            if (a.graph_on) a.closeGraph();
            if (cmd == .insert_menu and a.menu != null) {
                a.menu = null;
                return;
            }
            a.run(cmd);
        },
        else => a.run(cmd),
    }
}

pub fn drawHeadButtons(a: *App) void {
    if (a.rewind != null) return;
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    const sz = a.u(10.5);
    // Zoom pill
    {
        const zr = a.zoomPillRect();
        var zb: [16]u8 = undefined;
        const pct: u32 = @intFromFloat(@round(a.zoom * 100.0));
        const zs = std.fmt.bufPrint(&zb, "{d}%", .{pct}) catch "100%";
        a.r.rectR(zr, if (a.hover(zr)) a.th.surface1.alpha(0.95) else a.th.surface.alpha(0.85), a.u(5));
        const zw = a.textW(zs, f_reg, sz);
        _ = a.text(zs, zr.x + (zr.w - zw) / 2, zr.y + zr.h / 2 + sz * 0.36, f_reg, sz, if (a.hover(zr)) a.th.fg else a.th.subtext, null);
    }
    // Paper pill
    {
        const pr = a.paperPillRect();
        const plbl = switch (a.cfg.paper) {
            .plain => "Plain",
            .lines => "Lines",
            .grid => "Grid",
            .dots => "Dots",
            .iso_dots => "Iso Dots",
            .iso_grid => "Iso Grid",
        };
        a.r.rectR(pr, if (a.hover(pr)) a.th.surface1.alpha(0.95) else a.th.surface.alpha(0.85), a.u(5));
        const pw = a.textW(plbl, f_reg, sz);
        _ = a.text(plbl, pr.x + (pr.w - pw) / 2, pr.y + pr.h / 2 + sz * 0.36, f_reg, sz, if (a.hover(pr)) a.th.fg else a.th.subtext, null);
    }
    // Daily pill
    {
        const dr = a.dailyPillRect();
        a.r.rectR(dr, if (a.hover(dr)) a.th.surface1.alpha(0.95) else a.th.surface.alpha(0.85), a.u(5));
        const dw = a.textW("Daily", f_reg, sz);
        _ = a.text("Daily", dr.x + (dr.w - dw) / 2, dr.y + dr.h / 2 + sz * 0.36, f_reg, sz, if (a.hover(dr)) a.th.fg else a.th.subtext, null);
    }
    // Pages pill
    {
        const pgr = a.pagesPillRect();
        const on = a.panel == .pages;
        a.r.rectR(pgr, if (on or a.hover(pgr)) a.th.surface1.alpha(0.95) else a.th.surface.alpha(0.85), a.u(5));
        const pgw = a.textW("Pages", f_reg, sz);
        _ = a.text("Pages", pgr.x + (pgr.w - pgw) / 2, pgr.y + pgr.h / 2 + sz * 0.36, f_reg, sz, if (on or a.hover(pgr)) a.th.fg else a.th.subtext, null);
    }
    // Stickers pill
    {
        const sr = a.stickersPillRect();
        const on = a.panel == .stickers;
        a.r.rectR(sr, if (on or a.hover(sr)) a.th.surface1.alpha(0.95) else a.th.surface.alpha(0.85), a.u(5));
        const sw = a.textW("Stickers", f_reg, sz);
        _ = a.text("Stickers", sr.x + (sr.w - sw) / 2, sr.y + sr.h / 2 + sz * 0.36, f_reg, sz, if (on or a.hover(sr)) a.th.fg else a.th.subtext, null);
    }
    // Layers pill
    {
        const lr = a.layersPillRect();
        const on = a.panel == .layers;
        a.r.rectR(lr, if (on or a.hover(lr)) a.th.surface1.alpha(0.95) else a.th.surface.alpha(0.85), a.u(5));
        const lw = a.textW("Layers", f_reg, sz);
        _ = a.text("Layers", lr.x + (lr.w - lw) / 2, lr.y + lr.h / 2 + sz * 0.36, f_reg, sz, if (on or a.hover(lr)) a.th.fg else a.th.subtext, null);
    }
    // Export pill
    {
        const er = a.exportPillRect();
        a.r.rectR(er, if (a.hover(er)) a.th.surface1.alpha(0.95) else a.th.surface.alpha(0.85), a.u(5));
        const ew = a.textW("Export", f_reg, sz);
        _ = a.text("Export", er.x + (er.w - ew) / 2, er.y + er.h / 2 + sz * 0.36, f_reg, sz, if (a.hover(er)) a.th.fg else a.th.subtext, null);
    }
    // Outline pill
    {
        const or_ = a.outlinePillRect();
        a.r.rectR(or_, if (a.hover(or_)) a.th.surface1.alpha(0.95) else a.th.surface.alpha(0.85), a.u(5));
        const ow = a.textW("Outline", f_reg, sz);
        _ = a.text("Outline", or_.x + (or_.w - ow) / 2, or_.y + or_.h / 2 + sz * 0.36, f_reg, sz, if (a.hover(or_)) a.th.fg else a.th.subtext, null);
    }
    for (head_btns, 0..) |hb, i| {
        const rc = a.headBtnRect(i);
        const on = switch (hb.cmd) {
            .graph => a.graph_on,
            .insert_menu => a.menu != null and a.menu.?.slash == null,
            .help => a.panel == .help,
            .settings => a.panel == .settings,
            else => false,
        };
        if (on) a.r.rectR(rc, a.th.surface1.alpha(0.9), rc.w * 0.25);
        a.icon(hb.icon, rc.x, rc.y, rc.w, if (on) a.th.fg else a.th.subtext, a.hover(rc));
    }
}

pub const Tip = struct { rc: Rect, text: []const u8, above: bool };

/// What the pointer rests on that has a name and a key to teach.
pub fn hoverTip(a: *App) ?Tip {
    if (a.panel != .none or a.menu != null or a.quick != null or a.drag != .none or a.pen_near) return null;
    if (a.toggleRect().contains(a.mx, a.my)) return .{ .rc = a.toggleRect(), .text = "Notes list   Ctrl \\", .above = false };
    if (a.newRect().contains(a.mx, a.my)) return .{ .rc = a.newRect(), .text = "New note   Ctrl N", .above = false };
    if (a.rewind != null) return null;
    if (a.note != null and !a.capture and !a.tablet) {
        const rb = a.recButtonRect();
        if (rb.contains(a.mx, a.my)) {
            if (a.recorder == null and a.d.recordings.items.len > 0 and a.mx < rb.x + rb.h) return .{ .rc = rb, .text = "Play recording", .above = false };
            return .{ .rc = rb, .text = "Record audio   Ctrl Shift A", .above = false };
        }
        if (a.player != null) {
            if (a.audioTrashRect().contains(a.mx, a.my)) return .{ .rc = a.audioTrashRect(), .text = "Delete recording", .above = true };
            if (a.audioCloseRect().contains(a.mx, a.my)) return .{ .rc = a.audioCloseRect(), .text = "Close player", .above = true };
        }
    }
    for (head_btns, 0..) |hb, i| {
        const rc = a.headBtnRect(i);
        if (rc.contains(a.mx, a.my)) return .{ .rc = rc, .text = hb.tip, .above = false };
    }
    if (a.graph_on) return null;
    const pr = a.paletteRect();
    if (!pr.contains(a.mx, a.my)) return null;
    const bs = a.u(28);
    for (0..pal_tools.len) |i| {
        const rc: Rect = .{ .x = pr.x + a.u(8) + @as(f32, @floatFromInt(i)) * a.u(30), .y = pr.y + (pr.h - bs) / 2, .w = bs, .h = bs };
        if (rc.contains(a.mx, a.my)) return .{ .rc = rc, .text = pal_tips[i], .above = true };
    }
    return null;
}

pub fn drawTips(a: *App) void {
    const t = a.hoverTip() orelse {
        a.tip_key = 0;
        a.tip_wait = false;
        return;
    };
    const tk: u64 = @as(u64, @intFromFloat(@max(t.rc.x, 0))) << 20 | @as(u64, @intFromFloat(@max(t.rc.y, 0)));
    const now = sys.nowMs();
    if (tk != a.tip_key) {
        a.tip_key = tk;
        a.tip_since = now;
    }
    if (now - a.tip_since < tip_delay) {
        a.tip_wait = true;
        return;
    }
    a.tip_wait = false;
    const f = a.fonts.fileForWeight(.sans, .regular);
    const sz = a.u(11);
    const w = a.textW(t.text, f, sz) + a.u(20);
    const h = a.u(26);
    var x = t.rc.x + t.rc.w / 2 - w / 2;
    x = std.math.clamp(x, a.u(6), a.width - w - a.u(6));
    const y = if (t.above) t.rc.y - h - a.u(10) else t.rc.y + t.rc.h + a.u(8);
    const rc: Rect = .{ .x = @round(x), .y = @round(y), .w = @round(w), .h = h };
    a.r.shadow(rc, a.th.crust.alpha(0.35), a.u(7), a.u(10));
    a.r.border(rc, a.th.mantle, a.th.surface1.alpha(0.9), 1, a.u(7));
    _ = a.text(t.text, rc.x + a.u(10), rc.y + h / 2 + sz * 0.36, f, sz, a.th.fg, null);
}

// ---- the Insert menu

pub const InsertItem = struct { cmd: Cmd, name: []const u8, hint: []const u8 };

/// What a new diagram starts with: a small example that shows the syntax.
pub const diagram_samples = [_][]const u8{
    "flow Writing a note\nIdea -> Draft -> Check{Clear?}\nCheck -> Publish: yes\nCheck -> Draft: no",
    "mind\nResearch\n  Questions\n    What is known\n    What is open\n  Sources\n    Papers\n    People\n  Next steps",
    "tree\nTeam\n  Product\n    Design\n    Engineering\n  Sales\n  Support",
    "seq Sign in\nYou -> App: open\nApp -> Server: check password\nServer -> App: ok\nApp -> You: welcome",
    "timeline\n2024: Idea\n2025: First version : Ten users\n2026: Pen support",
    "gantt Project\nResearch 1w\nDesign 2w\nBuild 3w\nLaunch milestone",
    "sankey Budget\nIncome -> Rent: 1200\nIncome -> Food: 500\nIncome -> Savings: 800\nSavings -> Index fund: 600\nSavings -> Cash: 200",
    "class Shapes\nShape <|-- Circle\nShape <|-- Square\nShape : +area() float\nShape : +name str\nCircle : +radius float\nSquare : +side float",
    "er Shop\nCUSTOMER ||--o{ ORDER : places\nORDER ||--|{ LINE_ITEM : contains\nCUSTOMER {\n  int id PK\n  string name\n}\nORDER {\n  int id PK\n  date placed\n}",
    "state Door\n[*] --> Closed\nClosed --> Open : open\nOpen --> Closed : close\nClosed --> Locked : lock\nLocked --> Closed : unlock",
};

pub const insert_items = [_]InsertItem{
    .{ .cmd = .body, .name = "Text", .hint = "" },
    .{ .cmd = .h1, .name = "Heading", .hint = "# " },
    .{ .cmd = .h2, .name = "Subheading", .hint = "## " },
    .{ .cmd = .h3, .name = "Small heading", .hint = "### " },
    .{ .cmd = .check, .name = "Checklist", .hint = "[] " },
    .{ .cmd = .bullet, .name = "Bulleted list", .hint = "- " },
    .{ .cmd = .number, .name = "Numbered list", .hint = "1. " },
    .{ .cmd = .quote, .name = "Quote", .hint = "> " },
    .{ .cmd = .callout, .name = "Callout", .hint = "> [!note]" },
    .{ .cmd = .code_block, .name = "Code block", .hint = "``` " },
    .{ .cmd = .table, .name = "Table", .hint = "Ctrl Alt T" },
    .{ .cmd = .chart, .name = "Chart from data", .hint = "```chart " },
    .{ .cmd = .chart_days, .name = "Chart: days you wrote", .hint = "" },
    .{ .cmd = .chart_tags, .name = "Chart: your tags", .hint = "" },
    .{ .cmd = .chart_tasks, .name = "Chart: checklist progress", .hint = "" },
    .{ .cmd = .diagram_flow, .name = "Diagram: flowchart", .hint = "A -> B" },
    .{ .cmd = .diagram_mind, .name = "Diagram: mind map", .hint = "outline" },
    .{ .cmd = .diagram_tree, .name = "Diagram: tree", .hint = "outline" },
    .{ .cmd = .diagram_seq, .name = "Diagram: sequence", .hint = "" },
    .{ .cmd = .diagram_timeline, .name = "Diagram: timeline", .hint = "" },
    .{ .cmd = .diagram_gantt, .name = "Diagram: Gantt plan", .hint = "" },
    .{ .cmd = .diagram_sankey, .name = "Diagram: Sankey", .hint = "" },
    .{ .cmd = .diagram_class, .name = "Diagram: classes", .hint = "A <|-- B" },
    .{ .cmd = .diagram_er, .name = "Diagram: database tables", .hint = "A ||--o{ B" },
    .{ .cmd = .diagram_state, .name = "Diagram: states", .hint = "[*] --> A" },
    .{ .cmd = .link_note, .name = "Link to a note", .hint = "[[" },
    .{ .cmd = .insert_date, .name = "Today's date", .hint = "" },
    .{ .cmd = .insert_time, .name = "The time", .hint = "" },
    .{ .cmd = .tool_pen, .name = "Draw with the pen", .hint = "Alt P" },
    .{ .cmd = .from_template, .name = "New note from a template", .hint = "Ctrl Shift N" },
};

pub const menu_rows = 10;

pub const Menu = struct {
    x: f32,
    y: f32,
    sel: usize = 0,
    top: usize = 0,
    /// opened by "/" here: what follows it filters the rows
    slash: ?doc.Pos = null,
    q: [32]u8 = undefined,
    qn: usize = 0,
    rows: [insert_items.len]u8 = undefined,
    n: usize = 0,
};

pub fn openMenu(a: *App, slash: ?doc.Pos) void {
    if (a.graph_on) a.closeGraph();
    a.ring = null;
    a.brush_card = false;
    var m: Menu = .{ .x = 0, .y = 0, .slash = slash };
    const w = a.u(280);
    if (slash) |sp| {
        const cb = a.pg().caretBox(&a.d, sp);
        const o = a.originAt(cb.y);
        m.x = o[0] + cb.x - a.u(10);
        m.y = o[1] + cb.y + cb.h + a.u(4);
    } else {
        const hb = a.headBtnRect(0);
        m.x = hb.x + hb.w - w;
        m.y = hb.y + hb.h + a.u(6);
    }
    m.x = std.math.clamp(m.x, a.u(6), @max(a.u(6), a.width - w - a.u(6)));
    a.menu = m;
    a.menuFilter("");
    a.needs_frame = true;
}

pub fn menuFilter(a: *App, q: []const u8) void {
    const m = &(a.menu orelse return);
    const same = q.len == m.qn and std.mem.eql(u8, q, m.q[0..m.qn]);
    if (!same) {
        m.qn = @min(q.len, m.q.len);
        @memcpy(m.q[0..m.qn], q[0..m.qn]);
        m.sel = 0;
        m.top = 0;
    }
    m.n = 0;
    var scores: [insert_items.len]i32 = undefined;
    for (insert_items, 0..) |it, i| if (fuzzy.match(m.q[0..m.qn], it.name)) |hit| {
        m.rows[m.n] = @intCast(i);
        scores[m.n] = hit.score;
        m.n += 1;
    };
    // best match first (ties keep the menu's order)
    var i: usize = 1;
    while (i < m.n) : (i += 1) {
        var j = i;
        while (j > 0 and scores[j] > scores[j - 1]) : (j -= 1) {
            std.mem.swap(i32, &scores[j], &scores[j - 1]);
            std.mem.swap(u8, &m.rows[j], &m.rows[j - 1]);
        }
    }
    if (m.sel >= m.n) m.sel = m.n -| 1;
}

pub fn menuRect(a: *const App) Rect {
    const m = a.menu.?;
    const shown: f32 = @floatFromInt(@max(1, @min(m.n, menu_rows)));
    const h = a.u(10) + shown * a.u(30);
    var y = m.y;
    if (y + h > a.height - a.u(8)) y = @max(a.u(8), a.height - h - a.u(8));
    return .{ .x = @round(m.x), .y = @round(y), .w = @round(a.u(280)), .h = @round(h) };
}

pub fn menuRowAt(a: *const App, x: f32, y: f32) ?usize {
    const m = a.menu orelse return null;
    const rc = a.menuRect();
    if (!rc.contains(x, y)) return null;
    const i: usize = @intFromFloat(@max(0, (y - rc.y - a.u(5)) / a.u(30)));
    const row = m.top + i;
    return if (row < m.n and i < menu_rows) row else null;
}

/// Keys while the menu is open; false lets the key edit the text (a "/" menu filters
/// by what is typed after the "/").
pub fn menuKey(a: *App, sym: u32, utf8: []const u8) bool {
    const m = &a.menu.?;
    switch (sym) {
        c.XKB_KEY_Escape => {
            a.menu = null;
            return true;
        },
        c.XKB_KEY_Up, c.XKB_KEY_Down => {
            if (m.n == 0) return true;
            m.sel = if (sym == c.XKB_KEY_Up) (m.sel + m.n - 1) % m.n else (m.sel + 1) % m.n;
            if (m.sel < m.top) m.top = m.sel;
            if (m.sel >= m.top + menu_rows) m.top = m.sel + 1 - menu_rows;
            return true;
        },
        c.XKB_KEY_Return, c.XKB_KEY_KP_Enter, c.XKB_KEY_Tab => {
            a.menuRun();
            return true;
        },
        else => {},
    }
    if (m.slash != null) return false;
    // the + menu filters as you type
    var q: [32]u8 = undefined;
    var qn = m.qn;
    @memcpy(q[0..qn], m.q[0..qn]);
    if (sym == c.XKB_KEY_BackSpace) {
        qn -|= 1;
    } else if (utf8.len == 1 and utf8[0] >= 0x20 and utf8[0] < 0x7f and qn < q.len) {
        q[qn] = utf8[0];
        qn += 1;
    } else return true;
    a.menuFilter(q[0..qn]);
    return true;
}

pub fn menuPress(a: *App, x: f32, y: f32) bool {
    if (a.menuRowAt(x, y)) |row| {
        a.menu.?.sel = row;
        a.menuRun();
        return true;
    }
    if (a.menuRect().contains(x, y)) return true;
    const was_button = a.menu.?.slash == null;
    a.menu = null;
    // a click on the + button itself only closes the menu
    return was_button and a.headBtnRect(0).contains(x, y);
}

pub fn menuRun(a: *App) void {
    const m = a.menu orelse return;
    a.menu = null;
    if (m.n == 0) return;
    const cmd = insert_items[m.rows[m.sel]].cmd;
    // the "/" and what was typed after it go
    if (m.slash) |sp| if (sp.block < a.d.blocks.items.len) {
        const b = a.blk(sp.block);
        const end = if (a.sel.head.block == sp.block) a.sel.head.off else sp.off + 1;
        if (end > sp.off and end <= b.len() and b.text.items[sp.off] == '/') {
            a.d.begin(a.sel, .other);
            a.d.replace(sp.block, sp.off, end - sp.off, "", 0) catch {};
            a.d.commit(doc.Sel.caret(sp));
            a.sel = doc.Sel.caret(sp);
            a.changed();
        }
    };
    a.run(cmd);
}

/// Keeps a "/" menu in step with its line: filtered by the text after the "/", closed
/// when the caret leaves or the "/" goes.
pub fn slashSync(a: *App) void {
    const m = a.menu orelse return;
    const sp = m.slash orelse return;
    const gone = a.tool != .text or sp.block >= a.d.blocks.items.len or a.sel.head.block != sp.block or !a.sel.empty();
    if (gone) {
        a.menu = null;
        return;
    }
    const b = a.blk(sp.block);
    const off = a.sel.head.off;
    if (off <= sp.off or sp.off >= b.len() or b.text.items[sp.off] != '/' or off - sp.off > 25) {
        a.menu = null;
        return;
    }
    const q = b.text.items[sp.off + 1 .. off];
    a.menuFilter(q);
    if (a.menu.?.n == 0 and q.len >= 3) a.menu = null;
}

pub fn drawMenu(a: *App) void {
    const m = a.menu.?;
    const r = a.r;
    const th = &a.th;
    const rc = a.menuRect();
    r.shadow(.{ .x = rc.x, .y = rc.y + a.u(4), .w = rc.w, .h = rc.h }, th.crust.alpha(if (th.paper) 0.2 else 0.55), a.u(10), a.u(16));
    r.border(rc, th.mantle, th.surface2.alpha(0.7), 1, a.u(10));
    const f_med = a.fonts.fileForWeight(.sans, .medium);
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    const sz = a.u(12.5);
    if (m.n == 0) {
        _ = a.text("Nothing matches", rc.x + a.u(14), rc.y + a.u(5) + a.u(15) + sz * 0.36, f_reg, sz, th.dim, null);
        return;
    }
    var y = rc.y + a.u(5);
    const end = @min(m.n, m.top + menu_rows);
    for (m.top..end) |i| {
        const it = insert_items[m.rows[i]];
        const row: Rect = .{ .x = rc.x + a.u(5), .y = y, .w = rc.w - a.u(10), .h = a.u(30) };
        if (i == m.sel) r.rectR(row, th.surface1.alpha(0.95), a.u(7));
        const base = y + row.h / 2 + sz * 0.36;
        _ = a.text(it.name, row.x + a.u(10), base, f_med, sz, th.fg, row.w * 0.62);
        if (it.hint.len > 0) {
            const hs = a.u(10.5);
            const hw = a.textW(it.hint, f_reg, hs);
            _ = a.text(it.hint, row.x + row.w - hw - a.u(10), base, f_reg, hs, th.dim, null);
        }
        y += a.u(30);
    }
}

/// The faint line that says what to do on an empty page or an empty line.
pub fn drawEmptyHint(a: *App) void {
    if (a.rewind != null or a.tool != .text or a.menu != null or a.panel != .none) return;
    const f = a.fonts.fileForWeight(.sans, .regular);
    const o = a.originAt(a.pg().caretBox(&a.d, a.sel.head).y);
    const empty_note = a.d.blocks.items.len == 1 and a.d.blocks.items[0].len() == 0 and a.d.strokes.items.len == 0;
    if (empty_note) {
        const cb = a.pg().caretBox(&a.d, .{ .block = 0, .off = 0 });
        const sz = a.u(13);
        _ = a.text("Start with a title", o[0] + cb.x + a.u(6), o[1] + cb.y + cb.h * 0.72, f, sz, a.th.dim.alpha(0.75), a.columnW() - cb.x);
        return;
    }
    if (!a.sel.empty() or !a.focused) return;
    const pos = a.sel.head;
    const b = a.blk(pos.block);
    if (b.len() != 0 or b.attrs.kind != .p or pos.block == 0) return;
    const cb = a.pg().caretBox(&a.d, pos);
    const sz = a.u(11.5);
    _ = a.text("/ to insert", o[0] + cb.x + a.u(8), o[1] + cb.y + cb.h * 0.72, f, sz, a.th.dim.alpha(0.55), null);
}

// ---- Help and Settings

pub const Panel = enum { none, help, settings, layers, pages, stickers, attachments, export_note, properties };

pub const PanelAct = union(enum) {
    cmd: Cmd,
    close,
    search,
    set: [2]u8,
    layer_sel: u8,
    layer_vis: u8,
    layer_del: u8,
    layer_lock: u8,
    layer_up: u8,
    layer_dn: u8,
    layer_op: u8,
    layer_blend: u8,
    layer_add_btn,
    layer_merge_btn,
    sheet_jump: usize,
    sheet_up: usize,
    sheet_dn: usize,
    sheet_dup: usize,
    sheet_del: usize,
    add_page_btn,
    toggle_paged_btn,
    bm_jump: usize,
    sticker_add: usize,
    sticker_del: usize,
    save_sticker_btn,
    att_open: usize,
    /// the export sheet: a row and its value; a text box; the button
    xp: [2]u8,
    xp_field: u8,
    xp_go,
};

pub const PanelHit = struct { rc: Rect, act: PanelAct };

pub const SetRow = struct { name: []const u8, title: []const u8, note: []const u8, section: []const u8 = "" };

pub const set_rows = [_]SetRow{
    .{ .section = "Appearance", .name = "theme", .title = "Colours", .note = "Desktop follows your wallpaper palette; OLED is true black" },
    .{ .name = "page", .title = "Page width", .note = "How wide the text column may grow" },
    .{ .name = "paper", .title = "Paper", .note = "Lines, dots, squares or isometric guides under the writing" },
    .{ .name = "canvas", .title = "Canvas", .note = "Continuous scroll, separate A4 pages, or infinite 2D canvas" },
    .{ .name = "two_page", .title = "Two pages side by side", .note = "Like an open book, when the canvas is separate pages (D while reading)" },
    .{ .name = "sharp_text", .title = "Sharp text", .note = "Uses the panel's red, green and blue subpixels; off for a rotated screen" },
    .{ .name = "pdf_theme", .title = "PDF pages follow the theme", .note = "Dark paper in a dark theme; pictures keep their colours (Ctrl R)" },
    .{ .section = "Pen and tablet", .name = "smoothing", .title = "Smoothing", .note = "Strong irons out a shaky hand; light keeps every detail" },
    .{ .name = "pressure", .title = "Pressure feel", .note = "Soft: thick lines come easily · firm: press hard for them" },
    .{ .name = "erase_whole", .title = "Eraser takes whole strokes", .note = "Off: it removes only what it touches" },
    .{ .name = "gestures", .title = "Pen gestures", .note = "Scribble to delete · a line through words strikes them" },
    .{ .name = "snap", .title = "Snap to shapes", .note = "Hold the pen still at the end of a stroke" },
    .{ .name = "hover", .title = "Hover preview", .note = "A ring under the pen shows its size and colour" },
    .{ .name = "swap_buttons", .title = "Swap barrel buttons", .note = "Normally lower: erase · upper: tool ring, drag to scroll" },
    .{ .name = "finger_draws", .title = "Finger draws", .note = "On a touch screen; off: one finger scrolls and only the pen draws" },
    .{ .section = "Notes list", .name = "sidebar", .title = "Show it at start", .note = "Ctrl \\ shows or hides it any time" },
    .{ .name = "sort", .title = "Order", .note = "Pinned notes always come first" },
    .{ .section = "Writing", .name = "spell", .title = "Check spelling", .note = "Red underline for unknown words; right-click to fix" },
    .{ .name = "ink_chip", .title = "Offer handwriting as text", .note = "After you pause, a chip above the ink shows it as text; tap it to swap" },
    .{ .section = "History", .name = "tape", .title = "Keep every change", .note = "Replay a note and bring back any moment (Ctrl Shift R)" },
};

pub fn openPanel(a: *App, p: Panel) void {
    a.menu = null;
    a.ring = null;
    a.brush_card = false;
    if (a.quick != null) a.closeQuick();
    a.panel = p;
    a.panel_scroll = 0;
    a.help_q.clear();
    a.panel_mem = residentBytes(a.gpa);
    if (p == .attachments) scanAttachments(a);
    a.needs_frame = true;
}

pub fn closePanel(a: *App) void {
    a.panel = .none;
    a.panel_hits.clearRetainingCapacity();
    a.clearAttCache();
    a.needs_frame = true;
}

pub fn residentBytes(gpa: std.mem.Allocator) u64 {
    const data = sys.readFile(gpa, "/proc/self/statm", 256) catch return 0;
    defer gpa.free(data);
    var it = std.mem.tokenizeScalar(u8, data, ' ');
    _ = it.next();
    const pages = std.fmt.parseInt(u64, it.next() orelse return 0, 10) catch return 0;
    return pages * 4096;
}

pub fn panelRect(a: *const App) Rect {
    const w = @min(a.width - a.u(40), a.u(660));
    const h = @min(a.height - a.u(40), a.u(740));
    return .{ .x = @round((a.width - w) / 2), .y = @round((a.height - h) / 2), .w = @round(w), .h = @round(h) };
}

pub fn panelKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
    a.needs_frame = true;
    if (a.panel == .export_note and sym != c.XKB_KEY_Escape) return app.app_export.exportKey(a, sym, utf8, m);
    switch (sym) {
        c.XKB_KEY_Escape => return a.closePanel(),
        c.XKB_KEY_Up => a.panel_scroll = @max(0, a.panel_scroll - a.u(60)),
        c.XKB_KEY_Down => a.panel_scroll = @min(a.panel_max, a.panel_scroll + a.u(60)),
        c.XKB_KEY_Page_Up => a.panel_scroll = @max(0, a.panel_scroll - a.u(400)),
        c.XKB_KEY_Page_Down => a.panel_scroll = @min(a.panel_max, a.panel_scroll + a.u(400)),
        c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => if (a.panel == .help) if (a.panel_first) |cmd| a.panelRun(cmd),
        else => {
            if (m.ctrl and !m.alt and sym == c.XKB_KEY_comma) return a.openPanel(.settings);
            if (a.panel != .help or m.ctrl or m.alt) return;
            if (sym == c.XKB_KEY_BackSpace) {
                a.help_q.backspace();
            } else if (utf8.len > 0 and utf8[0] >= 0x20 and utf8[0] != 0x7f) {
                a.help_q.insert(a.gpa, utf8);
            } else return;
            a.panel_scroll = 0;
        },
    }
}

pub fn panelRun(a: *App, cmd: Cmd) void {
    if (cmd == .settings) return a.openPanel(.settings);
    if (cmd == .help) return a.openPanel(.help);
    a.closePanel();
    a.run(cmd);
}

pub fn panelPress(a: *App, x: f32, y: f32) void {
    if (!a.panelRect().contains(x, y)) return a.closePanel();
    for (a.panel_hits.items) |h| if (h.rc.contains(x, y)) switch (h.act) {
        .cmd => |cmd| return a.panelRun(cmd),
        .close => return a.closePanel(),
        .search => return,
        .set => |sv| return a.setSetting(sv[0], sv[1]),
        .xp => |v| return app.app_export.exportSet(a, v[0], v[1]),
        .xp_field => |i| return app.app_export.exportFocus(a, i),
        .xp_go => return app.app_export.runExport(a),
        .layer_sel => |idx| return a.layerSelect(idx),
        .layer_vis => |idx| return a.layerToggleVisible(idx),
        .layer_del => |idx| return a.layerDelete(idx),
        .layer_lock => |idx| return a.layerToggleLock(idx),
        .layer_up => |idx| return a.layerMove(idx, true),
        .layer_dn => |idx| return a.layerMove(idx, false),
        .layer_op => |idx| {
            a.layer_drag = .{ .idx = idx, .rc = h.rc };
            return a.layerSlide(idx, h.rc, x);
        },
        .layer_blend => |idx| return a.layerNextBlend(idx),
        .layer_add_btn => return a.layerAdd(),
        .layer_merge_btn => return a.layerMergeDown(),
        .sheet_jump => |si| {
            a.closePanel();
            a.jumpToSheet(si);
            return;
        },
        .sheet_up => |si| return a.moveSheet(si, -1),
        .sheet_dn => |si| return a.moveSheet(si, 1),
        .sheet_dup => |si| return a.duplicateSheet(si),
        .sheet_del => |si| return a.deleteSheet(si),
        .add_page_btn => {
            a.closePanel();
            a.addPage();
            return;
        },
        .toggle_paged_btn => {
            a.cfg.canvas = if (a.cfg.canvas == .pages) .continuous else .pages;
            a.applySettings(true);
            return;
        },
        .bm_jump => |bi| {
            if (bi < a.pdf_bms.items.len and a.pdf_bms.items[bi].page >= 0) {
                const bm = a.pdf_bms.items[bi];
                a.closePanel();
                a.jumpToPdfPage(bm.media, @intCast(bm.page));
            }
            return;
        },
        .sticker_add => |si| {
            a.closePanel();
            a.insertSticker(si);
            return;
        },
        .sticker_del => |si| return a.deleteSticker(si),
        .save_sticker_btn => return a.saveSelectionSticker(),
        .att_open => |ni| {
            a.closePanel();
            a.open(ni);
            return;
        },
    };
}

pub fn panelHit(a: *App, rc: Rect, act: PanelAct) void {
    a.panel_hits.append(a.gpa, .{ .rc = rc, .act = act }) catch {};
}

pub fn setSetting(a: *App, row: u8, val: u8) void {
    inline for (set_rows, 0..) |sr, ri| if (ri == row) {
        const T = @FieldType(settings_mod.Settings, sr.name);
        if (T == bool) {
            @field(a.cfg, sr.name) = val != 0;
        } else {
            const names = @typeInfo(T).@"enum".field_names;
            if (val < names.len) @field(a.cfg, sr.name) = std.meta.stringToEnum(T, names[val]).?;
        }
    };
    const tape_was = a.d.tape != null;
    a.applySettings(true);
    // history back on: the tape starts again from a full copy of the note
    if (a.cfg.tape and !tape_was and a.rewind == null) if (a.note) |i| {
        a.tw.attach(a.st.notes.items[i].dir, null);
        a.d.tape = &a.tw;
    };
}

/// Puts the settings into effect (and with `save`, writes them).
pub fn applySettings(a: *App, save: bool) void {
    a.th = switch (a.cfg.theme) {
        .desktop => theme.load(a.gpa),
        .light => theme.Theme.light,
        .dark => theme.Theme.fallback,
        .oled => theme.Theme.oled,
    };
    a.fonts.setLcd(a.cfg.sharp_text and a.r.dual);
    a.erase_whole = a.cfg.erase_whole;
    const want_order: store.Order = switch (a.cfg.sort) {
        .edited => .edited,
        .created => .created,
        .title => .title,
    };
    if (a.st.order != want_order) {
        a.st.order = want_order;
        a.resort();
    }
    const sp = a.cfg.smoothingParams();
    a.feel = .{ sp[0], sp[1], a.cfg.pressureGamma() };
    a.builder.min_hz = sp[0];
    a.builder.beta = sp[1];
    a.builder.gamma = a.feel[2];
    if (a.rewind == null and !a.cfg.tape) a.d.tape = null;
    if (save) {
        a.sidebar = a.cfg.sidebar;
        a.cfg.save();
    }
    a.needs_frame = true;
}

pub fn drawPanel(a: *App) void {
    const r = a.r;
    const th = &a.th;
    a.panel_hits.clearRetainingCapacity();
    r.rect(0, 0, a.width, a.height, th.crust.alpha(if (th.paper) 0.18 else 0.45), 0);
    const pr = a.panelRect();
    r.shadow(.{ .x = pr.x, .y = pr.y + a.u(8), .w = pr.w, .h = pr.h }, th.crust.alpha(if (th.paper) 0.25 else 0.6), a.u(14), a.u(26));
    r.border(pr, th.mantle, th.surface2.alpha(0.7), 1, a.u(14));
    const f_semi = a.fonts.fileForWeight(.sans, .semibold);
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    const heading: []const u8 = switch (a.panel) {
        .help => "Help",
        .settings => "Settings",
        .layers => "Layers",
        .pages => "Pages & PDF Outline",
        .stickers => "Stickers & Elements",
        .attachments => "Attachments",
        .export_note => "Export",
        .properties => "Note properties",
        .none => "",
    };
    _ = a.text(heading, pr.x + a.u(22), pr.y + a.u(36), f_semi, a.u(17), th.fg, null);
    // close
    const cl: Rect = .{ .x = pr.x + pr.w - a.u(42), .y = pr.y + a.u(15), .w = a.u(28), .h = a.u(28) };
    if (a.hover(cl)) r.rectR(cl, th.surface1, cl.w / 2);
    const k = cl.w * 0.34;
    a.thinLine(.{ .{ cl.x + k, cl.y + k }, .{ cl.x + cl.w - k, cl.y + cl.h - k } }, th.subtext);
    a.thinLine(.{ .{ cl.x + cl.w - k, cl.y + k }, .{ cl.x + k, cl.y + cl.h - k } }, th.subtext);
    a.panelHit(cl, .close);
    const head_h = a.u(58);
    const foot_h = a.u(56);
    const body: Rect = .{ .x = pr.x, .y = pr.y + head_h, .w = pr.w, .h = pr.h - head_h - foot_h };
    r.rect(pr.x + 1, body.y, pr.w - 2, 1, th.surface1.alpha(0.9), 0);
    r.rect(pr.x + 1, body.y + body.h, pr.w - 2, 1, th.surface1.alpha(0.9), 0);
    if (a.panel == .help) {
        // the search line
        const sf: Rect = .{ .x = pr.x + a.u(86), .y = pr.y + a.u(15), .w = pr.w - a.u(86) - a.u(54), .h = a.u(28) };
        r.border(sf, th.bg, th.surface1, 1, a.u(8));
        a.icon(.search, sf.x + a.u(5), sf.y + a.u(4), a.u(20), th.dim, false);
        const qs = a.u(12);
        const qx = sf.x + a.u(30);
        const qb = sf.y + sf.h / 2 + qs * 0.36;
        if (a.help_q.text.items.len == 0) {
            _ = a.text("Type to find a feature or a key", qx, qb, f_reg, qs, th.dim, sf.w - a.u(40));
        } else _ = a.text(a.help_q.text.items, qx, qb, f_reg, qs, th.fg, sf.w - a.u(40));
        const cw = a.textW(a.help_q.text.items[0..a.help_q.caret], f_reg, qs);
        r.rect(@round(qx + cw), sf.y + a.u(6), 1.5 * a.scale, sf.h - a.u(12), th.ink(.accent), 0);
        a.panelHit(sf, .search);
    }
    r.clip(body);
    const total = switch (a.panel) {
        .help => a.drawHelpBody(body),
        .settings => a.drawSettingsBody(body),
        .layers => drawLayersBody(a, body),
        .pages => drawPagesBody(a, body),
        .stickers => drawStickersBody(a, body),
        .attachments => drawAttachmentsBody(a, body),
        .export_note => app.app_export.drawExportBody(a, body),
        .properties => app.app_props.drawPropsBody(a, body),
        .none => 0,
    };
    r.clip(null);
    a.panel_max = @max(0, total - body.h);
    a.panel_scroll = @min(a.panel_scroll, a.panel_max);
    const fy = body.y + body.h;
    if (a.panel == .layers) {
        drawFooterBtns(a, pr, fy, foot_h, &.{
            .{ .name = "+ Add layer", .act = .layer_add_btn },
            .{ .name = "Merge down", .act = .layer_merge_btn },
        });
    } else if (a.panel == .pages) {
        drawFooterBtns(a, pr, fy, foot_h, &.{
            .{ .name = "+ New page", .act = .add_page_btn },
            .{ .name = if (a.cfg.canvas == .pages) "Continuous mode" else "Separate A4 pages", .act = .toggle_paged_btn },
        });
    } else if (a.panel == .properties) {
        drawFooterBtns(a, pr, fy, foot_h, &.{
            .{ .name = if (a.d.locked) "Unlock" else "Lock", .act = .{ .cmd = .toggle_lock } },
            .{ .name = "Copy path", .act = .{ .cmd = .copy_path } },
            .{ .name = "Show in files", .act = .{ .cmd = .show_in_files } },
            .{ .name = "Export", .act = .{ .cmd = .export_note } },
        });
    } else if (a.panel == .export_note) {
        drawFooterBtns(a, pr, fy, foot_h, &.{.{ .name = "Export   Enter", .act = .xp_go }});
    } else if (a.panel == .stickers) {
        drawFooterBtns(a, pr, fy, foot_h, &.{
            .{ .name = "Save lassoed ink as sticker", .act = .save_sticker_btn },
        });
    } else if (a.panel == .help) {
        const btns = [_]struct { name: []const u8, cmd: Cmd }{
            .{ .name = "Welcome tour", .cmd = .welcome },
            .{ .name = "All commands   Ctrl P", .cmd = .commands },
            .{ .name = "Settings", .cmd = .settings },
        };
        var x = pr.x + a.u(16);
        const bs = a.u(11.5);
        for (btns) |bt| {
            const w = a.textW(bt.name, f_reg, bs) + a.u(24);
            const rc: Rect = .{ .x = x, .y = fy + (foot_h - a.u(30)) / 2, .w = w, .h = a.u(30) };
            r.rectR(rc, if (a.hover(rc)) th.surface2 else th.surface1, rc.h / 2);
            _ = a.text(bt.name, rc.x + a.u(12), rc.y + rc.h / 2 + bs * 0.36, f_reg, bs, th.fg, null);
            a.panelHit(rc, .{ .cmd = bt.cmd });
            x += w + a.u(8);
        }
    } else {
        var pb: [1024]u8 = undefined;
        var lb: [1400]u8 = undefined;
        const line1 = std.fmt.bufPrint(&lb, "Saved as you change them, in {s}", .{settings_mod.Settings.path(&pb)}) catch "";
        const sz = a.u(10.5);
        _ = a.text(line1, pr.x + a.u(22), fy + a.u(22), f_reg, sz, th.dim, pr.w - a.u(190));
        const kl = "Keyboard shortcuts…";
        const kw = a.textW(kl, f_reg, sz);
        const krc: Rect = .{ .x = pr.x + pr.w - a.u(22) - kw - a.u(8), .y = fy + a.u(8), .w = kw + a.u(16), .h = a.u(22) };
        if (a.hover(krc)) r.rectR(krc, th.surface1, a.u(6));
        _ = a.text(kl, krc.x + a.u(8), fy + a.u(22), f_reg, sz, th.ink(.accent), null);
        a.panelHit(krc, .{ .cmd = .edit_keys });
        var lb2: [1400]u8 = undefined;
        const line2 = std.fmt.bufPrint(&lb2, "{d} notes in {s} · lekha uses {d:.1} MB of memory", .{ a.st.notes.items.len, a.st.root, @as(f64, @floatFromInt(a.panel_mem)) / (1024 * 1024) }) catch "";
        _ = a.text(line2, pr.x + a.u(22), fy + a.u(40), f_reg, sz, th.dim, pr.w - a.u(44));
    }
}

/// Every word of the query appears in the row (what it does or how), ignoring case.
pub fn helpMatches(q: []const u8, it: help.Item) bool {
    var words = std.mem.tokenizeScalar(u8, q, ' ');
    while (words.next()) |w| {
        if (std.ascii.findIgnoreCase(it.what, w) == null and std.ascii.findIgnoreCase(it.how, w) == null) return false;
    }
    return true;
}

/// Draws the Help rows; returns their full height.
pub fn drawHelpBody(a: *App, body: Rect) f32 {
    const r = a.r;
    const th = &a.th;
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    const f_semi = a.fonts.fileForWeight(.sans, .semibold);
    const q = a.help_q.text.items;
    const y0 = body.y + a.u(8) - a.panel_scroll;
    var y = y0;
    a.panel_first = null;
    for (help.sections) |sec| {
        var any = false;
        for (sec.items) |it| any = any or helpMatches(q, it);
        if (!any) continue;
        _ = a.text(sec.title, body.x + a.u(22), y + a.u(20), f_semi, a.u(11.5), th.ink(.accent), null);
        y += a.u(28);
        for (sec.items) |it| {
            if (!helpMatches(q, it)) continue;
            const row: Rect = .{ .x = body.x + a.u(12), .y = y, .w = body.w - a.u(24), .h = a.u(30) };
            const cmd: ?Cmd = if (it.cmd.len > 0) std.meta.stringToEnum(Cmd, it.cmd) else null;
            const visible = row.y + row.h > body.y and row.y < body.y + body.h;
            if (cmd) |cm| {
                if (a.panel_first == null) a.panel_first = cm;
                if (visible) {
                    if (a.hover(row) and body.contains(a.mx, a.my)) r.rectR(row, th.surface1.alpha(0.85), a.u(7));
                    a.panelHit(row, .{ .cmd = cm });
                }
            }
            if (visible) {
                const base = y + row.h / 2 + a.u(12) * 0.36;
                _ = a.text(it.what, row.x + a.u(10), base, f_reg, a.u(12), th.fg, row.w * 0.56);
                const hs = a.u(11);
                const max_w = row.w * 0.4;
                const hw = @min(a.textW(it.how, f_reg, hs), max_w);
                const right = row.x + row.w - a.u(10) - (if (cmd != null) a.u(14) else 0);
                _ = a.text(it.how, right - hw, base, f_reg, hs, th.subtext, max_w);
                if (cmd != null) _ = a.text("›", row.x + row.w - a.u(16), base, f_reg, a.u(13), th.dim, null);
            }
            y += a.u(30);
        }
        y += a.u(10);
    }
    if (y == y0) {
        _ = a.text("Nothing here matches. The command menu (Ctrl P) lists every action.", body.x + a.u(22), y + a.u(24), f_reg, a.u(12), th.dim, body.w - a.u(44));
        y += a.u(40);
    }
    return y - y0 + a.u(8);
}

/// Draws the settings rows; returns their full height.
pub fn drawSettingsBody(a: *App, body: Rect) f32 {
    const r = a.r;
    const th = &a.th;
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    const f_med = a.fonts.fileForWeight(.sans, .medium);
    const f_semi = a.fonts.fileForWeight(.sans, .semibold);
    const y0 = body.y + a.u(6) - a.panel_scroll;
    var y = y0;
    inline for (set_rows, 0..) |sr, ri| {
        if (sr.section.len > 0) {
            y += a.u(6);
            _ = a.text(sr.section, body.x + a.u(22), y + a.u(20), f_semi, a.u(11.5), th.ink(.accent), null);
            y += a.u(28);
        }
        const row_h = a.u(50);
        const x0 = body.x + a.u(22);
        const right = body.x + body.w - a.u(22);
        _ = a.text(sr.title, x0, y + a.u(20), f_med, a.u(12.5), th.fg, body.w * 0.5);
        _ = a.text(sr.note, x0, y + a.u(37), f_reg, a.u(10.5), th.dim, body.w * 0.56);
        const v = @field(a.cfg, sr.name);
        const T = @TypeOf(v);
        const cy = y + row_h / 2 - a.u(1);
        if (T == bool) {
            const sw: Rect = .{ .x = right - a.u(40), .y = cy - a.u(11), .w = a.u(40), .h = a.u(22) };
            r.rectR(sw, if (v) th.ink(.accent) else th.surface2, sw.h / 2);
            const kd = sw.h - a.u(4);
            const kx = if (v) sw.x + sw.w - kd - a.u(2) else sw.x + a.u(2);
            r.rect(kx, sw.y + a.u(2), kd, kd, if (v) th.bg else th.fg.alpha(0.85), kd / 2);
            a.panelHit(sw.inset(-a.u(4)), .{ .set = .{ ri, if (v) 0 else 1 } });
        } else {
            const names = @typeInfo(T).@"enum".field_names;
            const fs = a.u(11.5);
            var widths: [names.len]f32 = undefined;
            var tw: f32 = 0;
            inline for (names, 0..) |nm, vi| {
                widths[vi] = a.textW(nm, f_reg, fs) + a.u(18);
                tw += widths[vi];
            }
            const seg: Rect = .{ .x = right - tw - a.u(4), .y = cy - a.u(13), .w = tw + a.u(4), .h = a.u(26) };
            r.rectR(seg, th.surface1, a.u(8));
            var x = seg.x + a.u(2);
            inline for (names, 0..) |nm, vi| {
                const cell: Rect = .{ .x = x, .y = seg.y + a.u(2), .w = widths[vi], .h = seg.h - a.u(4) };
                const on = std.mem.eql(u8, @tagName(v), nm);
                if (on) r.rectR(cell, th.surface2, a.u(6)) else if (a.hover(cell)) r.rectR(cell, th.surface2.alpha(0.45), a.u(6));
                // "desktop" shows as "Desktop"
                var cap: [16]u8 = undefined;
                const n = @min(nm.len, cap.len);
                @memcpy(cap[0..n], nm[0..n]);
                cap[0] = std.ascii.toUpper(cap[0]);
                for (cap[0..n]) |*ch| if (ch.* == '_') {
                    ch.* = ' ';
                };
                _ = a.text(cap[0..n], cell.x + a.u(11), cell.y + cell.h / 2 + fs * 0.36, f_reg, fs, if (on) th.fg else th.subtext, null);
                a.panelHit(cell, .{ .set = .{ ri, vi } });
                x += widths[vi];
            }
        }
        y += row_h;
    }
    return y - y0 + a.u(10);
}

/// The Welcome note: opens it if it is there, else writes it as a new note.
fn scanAttachments(a: *App) void {
    a.clearAttCache();
    for (a.st.notes.items, 0..) |m, ni| {
        const entries = sys.listDir(a.gpa, m.dir) catch continue;
        defer sys.freeEntries(a.gpa, entries);
        for (entries) |e| {
            if (e.dir) continue;
            const kind: ?u8 = if (std.ascii.endsWithIgnoreCase(e.name, ".pdf"))
                0
            else if (std.ascii.endsWithIgnoreCase(e.name, ".opus"))
                1
            else if (std.ascii.endsWithIgnoreCase(e.name, ".png") or std.ascii.endsWithIgnoreCase(e.name, ".jpg") or std.ascii.endsWithIgnoreCase(e.name, ".jpeg") or std.ascii.endsWithIgnoreCase(e.name, ".webp"))
                2
            else
                null;
            const k = kind orelse continue;
            const dup = a.gpa.dupe(u8, e.name) catch continue;
            a.att_cache.append(a.gpa, .{ .ni = ni, .kind = k, .name = dup }) catch a.gpa.free(dup);
        }
    }
}

fn drawAttachmentsBody(a: *App, body: Rect) f32 {
    const r = a.r;
    const th = &a.th;
    const f_med = a.fonts.fileForWeight(.sans, .medium);
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    var y = body.y + a.u(10) - a.panel_scroll;
    for (a.att_cache.items) |it| {
        if (it.ni >= a.st.notes.items.len) continue;
        const m = &a.st.notes.items[it.ni];
        const k = switch (it.kind) {
            0 => "PDF",
            1 => "Audio",
            else => "Image",
        };
        const row: Rect = .{ .x = body.x + a.u(14), .y = y, .w = body.w - a.u(28), .h = a.u(40) };
        if (row.y + row.h > body.y and row.y < body.y + body.h) {
            r.border(row, if (a.hover(row)) th.surface1.alpha(0.9) else th.surface.alpha(0.5), th.surface1, 1, a.u(8));
            const badge: Rect = .{ .x = row.x + a.u(10), .y = row.y + a.u(10), .w = a.u(44), .h = a.u(20) };
            const bcol = if (it.kind == 0) th.ink(.red) else if (it.kind == 1) th.ink(.purple) else th.ink(.accent);
            r.rectR(badge, bcol.alpha(0.2), a.u(5));
            const kw = a.textW(k, f_med, a.u(10));
            _ = a.text(k, badge.x + (badge.w - kw) / 2, badge.y + badge.h / 2 + a.u(10) * 0.36, f_med, a.u(10), bcol, null);
            _ = a.text(it.name, row.x + a.u(64), row.y + a.u(17), f_med, a.u(12), th.fg, row.w - a.u(80));
            const note_lbl = if (m.title.len > 0) m.title else "New Note";
            _ = a.text(note_lbl, row.x + a.u(64), row.y + a.u(32), f_reg, a.u(10), th.dim, row.w - a.u(80));
            a.panelHit(row, .{ .att_open = it.ni });
        }
        y += a.u(46);
    }
    if (a.att_cache.items.len == 0) {
        const msg = "No images, PDFs, or audio recordings in your notes yet";
        const mw = a.textW(msg, f_reg, a.u(12.5));
        _ = a.text(msg, body.x + (body.w - mw) / 2, body.y + body.h * 0.45, f_reg, a.u(12.5), th.dim, null);
    }
    return y - (body.y + a.u(10) - a.panel_scroll) + a.u(16);
}

pub fn openWelcome(a: *App) void {
    const welcome_title = help.welcome[0][3..];
    if (a.noteTitled(welcome_title)) |i| {
        a.open(i);
        a.ensureVisible(i);
        return;
    }
    a.saveNow();
    var d = doc.Doc.initEmpty(a.gpa) catch return;
    d.begin(.{}, .other);
    var bi: u32 = 0;
    for (help.welcome, 0..) |ln, k| {
        const bar = std.mem.indexOfScalar(u8, ln, '|') orelse continue;
        const kind = std.meta.stringToEnum(doc.Kind, ln[0..bar]) orelse .p;
        const body = ln[bar + 1 ..];
        if (k == 0) {
            d.setAttrs(0, .{ .kind = kind });
            d.replace(0, 0, 0, body, 0) catch {};
        } else {
            bi += 1;
            _ = d.insertBlock(bi, .{ .kind = kind }, body) catch {};
        }
    }
    d.commit(.{});
    d.forgetHistory();
    _ = a.adoptNew(d, "");
}

const FootBtn = struct { name: []const u8, act: PanelAct };

fn drawFooterBtns(a: *App, pr: Rect, fy: f32, foot_h: f32, btns: []const FootBtn) void {
    const r = a.r;
    const th = &a.th;
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    var x = pr.x + a.u(16);
    const bs = a.u(11.5);
    for (btns) |bt| {
        const w = a.textW(bt.name, f_reg, bs) + a.u(24);
        const rc: Rect = .{ .x = x, .y = fy + (foot_h - a.u(30)) / 2, .w = w, .h = a.u(30) };
        r.rectR(rc, if (a.hover(rc)) th.surface2 else th.surface1, rc.h / 2);
        _ = a.text(bt.name, rc.x + a.u(12), rc.y + rc.h / 2 + bs * 0.36, f_reg, bs, th.fg, null);
        a.panelHit(rc, bt.act);
        x += w + a.u(8);
    }
}

fn drawLayersBody(a: *App, body: Rect) f32 {
    const r = a.r;
    const th = &a.th;
    const f_med = a.fonts.fileForWeight(.sans, .medium);
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    const y0 = body.y + a.u(10) - a.panel_scroll;
    var y = y0;
    const lc = a.d.layerCount();
    var li: usize = lc;
    while (li > 0) {
        li -= 1;
        const idx: u8 = @intCast(li);
        const act = a.d.active_layer == idx;
        const vis = a.d.layerVisible(idx);
        const row: Rect = .{ .x = body.x + a.u(14), .y = y, .w = body.w - a.u(28), .h = a.u(44) };
        if (row.y + row.h > body.y and row.y < body.y + body.h) {
            r.border(row, if (act) th.surface1.alpha(0.95) else th.surface.alpha(0.5), if (act) th.ink(.accent).alpha(0.8) else th.surface1, 1, a.u(8));
            a.drawLayerThumb(idx, .{ .x = row.x + a.u(6), .y = row.y + a.u(5), .w = a.u(46), .h = row.h - a.u(10) });
            var cnt: usize = 0;
            for (a.d.strokes.items) |s| if (s.layer == idx or (idx == 0 and s.layer >= lc)) {
                cnt += 1;
            };
            var cb: [32]u8 = undefined;
            const cs = std.fmt.bufPrint(&cb, "{d} stroke{s}", .{ cnt, if (cnt == 1) "" else "s" }) catch "";
            _ = a.text(a.d.layerName(idx), row.x + a.u(60), row.y + a.u(19), f_med, a.u(12.5), if (vis) th.fg else th.dim, row.w * 0.2);
            const cw = a.text(cs, row.x + a.u(60), row.y + a.u(35), f_reg, a.u(10), th.dim, null);
            // how it mixes with what is below; a click picks the next way
            const bn = switch (a.d.layerBlend(idx)) {
                .normal => "Normal",
                .multiply => "Multiply",
                .screen => "Screen",
                .add => "Add",
            };
            const bl: Rect = .{ .x = row.x + a.u(60) + cw + a.u(8), .y = row.y + a.u(25), .w = a.textW(bn, f_reg, a.u(10)) + a.u(12), .h = a.u(15) };
            r.rectR(bl, if (a.hover(bl)) th.surface2 else th.surface1, bl.h / 2);
            _ = a.text(bn, bl.x + a.u(6), row.y + a.u(35), f_reg, a.u(10), if (a.d.layerBlend(idx) == .normal) th.subtext else th.ink(.accent), null);
            a.panelHit(bl, .{ .layer_blend = idx });
            var rx = row.x + row.w - a.u(12);
            if (lc > 1) {
                const del_rc: Rect = .{ .x = rx - a.u(52), .y = row.y + a.u(9), .w = a.u(52), .h = a.u(26) };
                r.rectR(del_rc, if (a.hover(del_rc)) th.ink(.red).alpha(0.22) else th.surface1, a.u(6));
                const ds = "Delete";
                const dw = a.textW(ds, f_reg, a.u(11));
                _ = a.text(ds, del_rc.x + (del_rc.w - dw) / 2, del_rc.y + del_rc.h / 2 + a.u(11) * 0.36, f_reg, a.u(11), th.ink(.red), null);
                a.panelHit(del_rc, .{ .layer_del = idx });
                rx = del_rc.x - a.u(8);
            }
            const vis_rc: Rect = .{ .x = rx - a.u(58), .y = row.y + a.u(9), .w = a.u(58), .h = a.u(26) };
            r.rectR(vis_rc, if (vis) th.ink(.accent).alpha(0.22) else th.surface1, a.u(6));
            const vs = if (vis) "Shown" else "Hidden";
            const vw = a.textW(vs, f_reg, a.u(11));
            _ = a.text(vs, vis_rc.x + (vis_rc.w - vw) / 2, vis_rc.y + vis_rc.h / 2 + a.u(11) * 0.36, f_reg, a.u(11), if (vis) th.ink(.accent) else th.dim, null);
            a.panelHit(vis_rc, .{ .layer_vis = idx });
            const locked = a.d.layerLocked(idx);
            const lock_rc: Rect = .{ .x = vis_rc.x - a.u(66), .y = vis_rc.y, .w = a.u(58), .h = vis_rc.h };
            r.rectR(lock_rc, if (locked) th.ink(.orange).alpha(0.22) else th.surface1, a.u(6));
            const ls = if (locked) "Locked" else "Lock";
            const lw = a.textW(ls, f_reg, a.u(11));
            _ = a.text(ls, lock_rc.x + (lock_rc.w - lw) / 2, lock_rc.y + lock_rc.h / 2 + a.u(11) * 0.36, f_reg, a.u(11), if (locked) th.ink(.orange) else th.dim, null);
            a.panelHit(lock_rc, .{ .layer_lock = idx });
            // opacity: press or drag along the line
            const op_rc: Rect = .{ .x = lock_rc.x - a.u(142), .y = vis_rc.y, .w = a.u(90), .h = vis_rc.h };
            const op = a.d.layerOpacity(idx);
            const mid = op_rc.y + op_rc.h / 2;
            r.rect(op_rc.x, mid - a.u(2), op_rc.w, a.u(4), th.surface2, a.u(2));
            r.rect(op_rc.x, mid - a.u(2), op_rc.w * op, a.u(4), th.ink(.accent), a.u(2));
            const kd = a.u(12);
            r.border(.{ .x = op_rc.x + op_rc.w * op - kd / 2, .y = mid - kd / 2, .w = kd, .h = kd }, th.bg, th.ink(.accent), 1.5, kd / 2);
            var ob: [8]u8 = undefined;
            const os = std.fmt.bufPrint(&ob, "{d}%", .{@as(u32, @intFromFloat(@round(op * 100)))}) catch "";
            _ = a.text(os, op_rc.x + op_rc.w + a.u(10), mid + a.u(10.5) * 0.36, f_reg, a.u(10.5), th.subtext, null);
            a.panelHit(op_rc, .{ .layer_op = idx });
            var left = op_rc.x;
            if (lc > 1) for ([_]bool{ true, false }, 0..) |up, k| {
                const mv: Rect = .{ .x = op_rc.x - a.u(60) + @as(f32, @floatFromInt(k)) * a.u(24), .y = vis_rc.y, .w = a.u(22), .h = vis_rc.h };
                const can = if (up) li + 1 < lc else li > 0;
                if (can and a.hover(mv)) r.rectR(mv, th.surface2, a.u(6));
                const cx = mv.x + mv.w / 2;
                const s: f32 = if (up) -a.u(3) else a.u(3);
                const col = if (can) th.subtext else th.dim.alpha(0.35);
                a.thinLine(.{ .{ cx - a.u(5), mid - s / 2 }, .{ cx, mid + s } }, col);
                a.thinLine(.{ .{ cx, mid + s }, .{ cx + a.u(5), mid - s / 2 } }, col);
                if (can) a.panelHit(mv, if (up) .{ .layer_up = idx } else .{ .layer_dn = idx });
                left = op_rc.x - a.u(60);
            };
            a.panelHit(.{ .x = row.x, .y = row.y, .w = left - row.x - a.u(4), .h = row.h }, .{ .layer_sel = idx });
        }
        y += a.u(52);
    }
    return y - y0 + a.u(10);
}

fn drawPagesBody(a: *App, body: Rect) f32 {
    const r = a.r;
    const th = &a.th;
    const f_semi = a.fonts.fileForWeight(.sans, .semibold);
    const f_med = a.fonts.fileForWeight(.sans, .medium);
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    const y0 = body.y + a.u(10) - a.panel_scroll;
    var y = y0;
    if (a.pdf_bms.items.len > 0) {
        _ = a.text("PDF Outline", body.x + a.u(20), y + a.u(18), f_semi, a.u(11.5), th.ink(.accent), null);
        y += a.u(26);
        for (a.pdf_bms.items, 0..) |bm, bi| {
            const row: Rect = .{ .x = body.x + a.u(14), .y = y, .w = body.w - a.u(28), .h = a.u(28) };
            if (row.y + row.h > body.y and row.y < body.y + body.h) {
                if (a.hover(row) and body.contains(a.mx, a.my)) r.rectR(row, th.surface1.alpha(0.85), a.u(6));
                const ind = @as(f32, @floatFromInt(@min(bm.depth, 5))) * a.u(14);
                _ = a.text(bm.title, row.x + a.u(10) + ind, row.y + row.h / 2 + a.u(11.5) * 0.36, f_reg, a.u(11.5), th.fg, row.w - a.u(64) - ind);
                if (bm.page >= 0) {
                    var pb: [16]u8 = undefined;
                    const ps = std.fmt.bufPrint(&pb, "p.{d}", .{bm.page + 1}) catch "";
                    const pw = a.textW(ps, f_reg, a.u(10.5));
                    _ = a.text(ps, row.x + row.w - pw - a.u(10), row.y + row.h / 2 + a.u(10.5) * 0.36, f_reg, a.u(10.5), th.dim, null);
                }
                a.panelHit(row, .{ .bm_jump = bi });
            }
            y += a.u(28);
        }
        y += a.u(10);
    }
    _ = a.text(if (a.cfg.canvas == .pages) "Pages" else "Note Content", body.x + a.u(20), y + a.u(18), f_semi, a.u(11.5), th.ink(.accent), null);
    y += a.u(28);
    if (a.cfg.canvas == .pages and a.page.sheets.items.len > 0) {
        const probe = a.pageY(a.scroll + a.viewH() * 0.35);
        for (a.page.sheets.items, 0..) |sh, si| {
            const next_y = if (si + 1 < a.page.sheets.items.len) a.page.sheets.items[si + 1].y else std.math.inf(f32);
            const cur = probe >= sh.y and probe < next_y;
            const row: Rect = .{ .x = body.x + a.u(14), .y = y, .w = body.w - a.u(28), .h = a.u(72) };
            if (row.y + row.h > body.y and row.y < body.y + body.h) {
                r.border(row, if (cur) th.surface1.alpha(0.9) else th.surface.alpha(0.55), if (cur) th.ink(.accent).alpha(0.85) else th.surface1, 1, a.u(8));
                const thumb: Rect = .{ .x = row.x + a.u(10), .y = row.y + a.u(8), .w = a.u(40), .h = a.u(56) };
                r.border(thumb, th.bg, th.surface2, 1, a.u(3));
                var snip: []const u8 = "Blank page";
                var is_pdf = false;
                var blks: usize = 0;
                if (a.sheetRange(si)) |rng| {
                    blks = rng[1] - rng[0];
                    for (a.d.blocks.items[rng[0]..rng[1]]) |b| {
                        if (b.attrs.kind == .image and b.attrs.page > 0) {
                            is_pdf = true;
                            snip = "PDF page";
                            break;
                        }
                        const t = std.mem.trim(u8, b.text.items, " \t\n");
                        if (t.len > 0) {
                            snip = t;
                            break;
                        }
                    }
                }
                if (is_pdf) {
                    r.rect(thumb.x + a.u(5), thumb.y + a.u(6), thumb.w - a.u(10), thumb.h - a.u(12), th.ink(.blue).alpha(0.25), a.u(2));
                } else {
                    for (0..3) |li| {
                        const lw = if (li == 2) thumb.w * 0.45 else thumb.w - a.u(10);
                        r.rect(thumb.x + a.u(5), thumb.y + a.u(10) + @as(f32, @floatFromInt(li)) * a.u(8), lw, a.u(2.5), th.dim.alpha(0.5), 0);
                    }
                }
                var pb: [24]u8 = undefined;
                const pstr = std.fmt.bufPrint(&pb, "Page {d}", .{si + 1}) catch "Page";
                _ = a.text(pstr, thumb.x + thumb.w + a.u(12), row.y + a.u(26), f_med, a.u(12.5), th.fg, null);
                _ = a.text(snip, thumb.x + thumb.w + a.u(12), row.y + a.u(46), f_reg, a.u(11), th.dim, row.w - a.u(250));
                const bx0 = row.x + row.w - a.u(178);
                const acts = [_]struct { lbl: []const u8, w: f32, act: PanelAct }{
                    .{ .lbl = "Up", .w = a.u(32), .act = .{ .sheet_up = si } },
                    .{ .lbl = "Dn", .w = a.u(32), .act = .{ .sheet_dn = si } },
                    .{ .lbl = "Dup", .w = a.u(40), .act = .{ .sheet_dup = si } },
                    .{ .lbl = "Del", .w = a.u(42), .act = .{ .sheet_del = si } },
                };
                var ax = bx0;
                for (acts) |bt| {
                    const br: Rect = .{ .x = ax, .y = row.y + a.u(23), .w = bt.w, .h = a.u(26) };
                    r.rectR(br, if (a.hover(br)) th.surface2 else th.surface1, a.u(6));
                    const btw = a.textW(bt.lbl, f_reg, a.u(10.5));
                    _ = a.text(bt.lbl, br.x + (br.w - btw) / 2, br.y + br.h / 2 + a.u(10.5) * 0.36, f_reg, a.u(10.5), if (std.mem.eql(u8, bt.lbl, "Del")) th.ink(.red) else th.fg, null);
                    a.panelHit(br, bt.act);
                    ax += bt.w + a.u(6);
                }
                a.panelHit(.{ .x = row.x, .y = row.y, .w = bx0 - row.x - a.u(4), .h = row.h }, .{ .sheet_jump = si });
            }
            y += a.u(80);
        }
    } else {
        var pg_n: usize = 0;
        for (a.d.blocks.items, 0..) |b, bi| if (b.attrs.kind == .image and b.attrs.page > 0) {
            pg_n += 1;
            const row: Rect = .{ .x = body.x + a.u(14), .y = y, .w = body.w - a.u(28), .h = a.u(32) };
            if (row.y + row.h > body.y and row.y < body.y + body.h) {
                if (a.hover(row)) r.rectR(row, th.surface1.alpha(0.85), a.u(6));
                var lb: [32]u8 = undefined;
                const s = std.fmt.bufPrint(&lb, "PDF Page {d}", .{b.attrs.page}) catch "PDF Page";
                _ = a.text(s, row.x + a.u(12), row.y + row.h / 2 + a.u(11.5) * 0.36, f_reg, a.u(11.5), th.fg, null);
                _ = bi;
                a.panelHit(row, .{ .cmd = .canvas_pages });
            }
            y += a.u(34);
        };
        if (pg_n == 0) {
            _ = a.text("Switch to Separate A4 pages to reorder, duplicate, and browse page thumbnails.", body.x + a.u(20), y + a.u(16), f_reg, a.u(11.5), th.dim, body.w - a.u(40));
            y += a.u(36);
        }
    }
    return y - y0 + a.u(10);
}

fn drawStickersBody(a: *App, body: Rect) f32 {
    const r = a.r;
    const th = &a.th;
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    const y0 = body.y + a.u(12) - a.panel_scroll;
    const pad = a.u(14);
    const cols: usize = 3;
    const cw = (body.w - pad * @as(f32, @floatFromInt(cols + 1))) / @as(f32, @floatFromInt(cols));
    const ch = a.u(116);
    var verts: std.ArrayList([2]f32) = .empty;
    defer verts.deinit(a.gpa);
    for (a.stickers.items, 0..) |st, si| {
        const col = si % cols;
        const row = si / cols;
        const card: Rect = .{
            .x = body.x + pad + @as(f32, @floatFromInt(col)) * (cw + pad),
            .y = y0 + @as(f32, @floatFromInt(row)) * (ch + pad),
            .w = cw,
            .h = ch,
        };
        if (card.y + card.h > body.y and card.y < body.y + body.h) {
            r.border(card, if (a.hover(card)) th.surface1 else th.surface.alpha(0.6), th.surface2.alpha(0.8), 1, a.u(10));
            const avail_w = card.w - a.u(24);
            const avail_h = card.h - a.u(40);
            const sc = @min(avail_w / @max(st.w, 1), avail_h / @max(st.h, 1));
            const ox = card.x + (card.w - st.w * sc) / 2;
            const oy = card.y + a.u(10) + (avail_h - st.h * sc) / 2;
            for (st.strokes) |ss| {
                const s_col = th.ink(ss.color);
                if (ss.fill and ss.pts.len > 2) {
                    var cx: f32 = 0;
                    var cy: f32 = 0;
                    for (ss.pts) |q| {
                        cx += q[0];
                        cy += q[1];
                    }
                    cx /= @floatFromInt(ss.pts.len);
                    cy /= @floatFromInt(ss.pts.len);
                    verts.clearRetainingCapacity();
                    for (0..ss.pts.len) |k| {
                        const q0 = ss.pts[k];
                        const q1 = ss.pts[(k + 1) % ss.pts.len];
                        verts.appendSlice(a.gpa, &.{ .{ ox + cx * sc, oy + cy * sc }, .{ ox + q0[0] * sc, oy + q0[1] * sc }, .{ ox + q1[0] * sc, oy + q1[1] * sc } }) catch break;
                    }
                    r.streamMesh(verts.items, 0, 0, 1, s_col.alpha(0.24), .solid);
                }
                if (ss.pts.len >= 2) {
                    var pi: usize = 0;
                    while (pi + 1 < ss.pts.len) : (pi += 1) {
                        verts.clearRetainingCapacity();
                        App.edgeQuad(&verts, a.gpa, .{ ox + ss.pts[pi][0] * sc, oy + ss.pts[pi][1] * sc }, .{ ox + ss.pts[pi + 1][0] * sc, oy + ss.pts[pi + 1][1] * sc }, @max(1.2, ss.width * sc * 0.7));
                        r.streamMesh(verts.items, 0, 0, 1, s_col, .solid);
                    }
                }
            }
            const nsz = a.u(11);
            const nw = @min(card.w - a.u(16), a.textW(st.name, f_reg, nsz));
            _ = a.text(st.name, card.x + (card.w - nw) / 2, card.y + card.h - a.u(12), f_reg, nsz, th.subtext, card.w - a.u(16));
            if (!st.builtin) {
                const del_rc: Rect = .{ .x = card.x + card.w - a.u(22), .y = card.y + a.u(4), .w = a.u(18), .h = a.u(18) };
                if (a.hover(del_rc)) r.rectR(del_rc, th.ink(.red).alpha(0.22), a.u(4));
                _ = a.text("×", del_rc.x + a.u(4), del_rc.y + a.u(13), f_reg, a.u(12), th.ink(.red), null);
                a.panelHit(del_rc, .{ .sticker_del = si });
            }
            a.panelHit(card, .{ .sticker_add = si });
        }
    }
    const rows = (a.stickers.items.len + cols - 1) / cols;
    return @as(f32, @floatFromInt(@max(1, rows))) * (ch + pad) + a.u(20);
}
