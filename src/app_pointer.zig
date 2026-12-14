const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const sys = app.sys;
const font = app.font;
const doc = app.doc;
const layout = app.layout;
const ink = app.ink;
const theme = app.theme;
const calc = app.calc;
const shapes = app.shapes;
const table = app.table;
const Color = app.Color;
const Rect = app.Rect;
const Tool = app.Tool;
const Mods = app.Mods;
const Cursor = app.Cursor;
const Button = app.Button;
const PenKind = app.PenKind;
const Field = app.Field;
const deinit = App.deinit;
const u = App.u;
const pageScale = App.pageScale;
const syncInk = App.syncInk;
const setZoom = App.setZoom;
const sidebarW = App.sidebarW;
const canvasRect = App.canvasRect;
const sideRect = App.sideRect;
const openSide = App.openSide;
const sideMax = App.sideMax;
const sidePress = App.sidePress;
const headerH = App.headerH;
const pageOrigin = App.pageOrigin;
const toggleTablet = App.toggleTablet;
const tabletExitRect = App.tabletExitRect;
const openContext = App.openContext;
const ctxRect = App.ctxRect;
const ctxRowAt = App.ctxRowAt;
const ctxRun = App.ctxRun;
const say = App.say;
const fmtPress = App.fmtPress;
const diagramPress = App.diagramPress;
const diagramMove = App.diagramMove;
const diagramRelease = App.diagramRelease;
const pg = App.pg;
const toPage = App.toPage;
const thumbRect = App.thumbRect;
const thumbPress = App.thumbPress;
const thumbMove = App.thumbMove;
const maxScroll = App.maxScroll;
const title = App.title;
const refilter = App.refilter;
const refreshLinks = App.refreshLinks;
const followLink = App.followLink;
const saveNow = App.saveNow;
const open = App.open;
const newNote = App.newNote;
const changed = App.changed;
const text = App.text;
const textW = App.textW;
const wordAt = App.wordAt;
const closeGraph = App.closeGraph;
const graphMove = App.graphMove;
const graphPress = App.graphPress;
const graphRelease = App.graphRelease;
const graphZoom = App.graphZoom;
const toggleRect = App.toggleRect;
const newRect = App.newRect;
const searchRect = App.searchRect;
const folderRowH = App.folderRowH;
const foldersTop = App.foldersTop;
const tagsShown = App.tagsShown;
const tagsTop = App.tagsTop;
const notesTop = App.notesTop;
const noteRowH = App.noteRowH;
const closeQuick = App.closeQuick;
const quickRect = App.quickRect;
const quickRowAt = App.quickRowAt;
const runQuick = App.runQuick;
const ensureVisible = App.ensureVisible;
const linkAt = App.linkAt;
const run = App.run;
const pinAt = App.pinAt;
const pal_tools = App.pal_tools;
const pal_colors = App.pal_colors;
const pal_blocks = App.pal_blocks;
const pal_block_w = App.pal_block_w;
const colorsInset = App.colorsInset;
const paletteText = App.paletteText;
const paletteRect = App.paletteRect;
const undoRect = App.undoRect;
const shapeHandleAt = App.shapeHandleAt;
const startShapeEdit = App.startShapeEdit;
const shapeVertexMove = App.shapeVertexMove;
const endShapeEdit = App.endShapeEdit;
const pickInk = App.pickInk;
const inkTool = App.inkTool;
const brushCardRect = App.brushCardRect;
const brushCardClick = App.brushCardClick;
const head_btns = App.head_btns;
const headBtnRect = App.headBtnRect;
const headPress = App.headPress;
const menuRowAt = App.menuRowAt;
const menuPress = App.menuPress;
const panelPress = App.panelPress;
const rewindPress = App.rewindPress;
const rewindTrackTo = App.rewindTrackTo;
const ringPress = App.ringPress;
const clampSel = App.clampSel;
const overInkSel = App.overInkSel;
const inkGrid = App.inkGrid;
const strokeAtPage = App.strokeAtPage;
const knobAt = App.knobAt;
const xformEnd = App.xformEnd;
const lassoPress = App.lassoPress;
const lassoMove = App.lassoMove;
const finishLasso = App.finishLasso;
const finishMoveInk = App.finishMoveInk;
const noteRecentInk = App.noteRecentInk;
const chipRect = App.chipRect;
const convertRecent = App.convertRecent;
const recolorInk = App.recolorInk;
const findClick = App.findClick;
const blk = App.blk;
const backspace = App.backspace;
const cycleChart = App.cycleChart;
const indent = App.indent;
const cut = App.cut;

// ------------------------------------------------------------ input: pointer

pub fn cursor(a: *const App) Cursor {
    if (a.quick != null) return if (a.quickRect().contains(a.mx, a.my)) .pointer else .default;
    if (a.paletteRect().contains(a.mx, a.my) or (a.brush_card and a.brushCardRect().contains(a.mx, a.my))) return .pointer;
    if (a.overRef(a.mx, a.my)) return if (a.held.ctrl) .crosshair else .move;
    if (a.mx < a.sidebarW()) return if (a.searchRect().contains(a.mx, a.my)) .text else .default;
    if (a.my < a.headerH()) return .default;
    if (a.drag == .pan or a.drag == .move_box) return .move;
    if (a.drag == .resize_box) return .pointer;
    if (a.drag == .space or a.space_armed or @constCast(a).inGutter(a.mx, a.my)) return .row_resize;
    return switch (a.tool) {
        .text => .text,
        .pen, .marker, .eraser => .crosshair,
        .lasso => if (a.drag == .xform_ink or (a.drag == .none and @constCast(a).knobAt(a.toPage(a.mx, a.my)[0], a.toPage(a.mx, a.my)[1]) != null)) .pointer else if (a.drag == .move_ink or @constCast(a).overInkSel(a.mx, a.my)) .move else .crosshair,
    };
}

pub fn pointerMove(a: *App, x: f32, y: f32) void {
    a.mx = x;
    a.my = y;
    a.needs_frame = true;
    if (a.layer_drag) |ld| return a.layerSlide(ld.idx, ld.rc, x);
    if (a.wheel.drag != .none) return a.wheelMove(x, y);
    if (a.refDragging()) return a.refMove(x, y);
    if (a.ctx != null) {
        a.ctx.?.sel = a.ctxRowAt(x, y);
        return;
    }
    if (a.rewind) |rw| {
        if (rw.drag) a.rewindTrackTo(x);
        return;
    }
    if (a.menu) |*mn| if (a.menuRowAt(x, y)) |row| {
        mn.sel = row;
    };
    if (a.quick) |*q| {
        if (a.quickRowAt(x, y)) |row| q.sel = row;
        return;
    }
    if (a.graph_on) {
        a.graphMove(x, y);
        if (a.drag == .graph_node or a.drag == .graph_pan) return;
    }
    switch (a.drag) {
        .select => {
            const p = a.toPage(x, y);
            const pos = a.pg().hit(&a.d, p[0], p[1]);
            a.sel.head = pos;
            if (a.clicked.count == 2) a.extendWords();
            if (y > a.height - a.u(20)) a.scroll_target += a.u(14);
            if (y < a.headerH() + a.u(10)) a.scroll_target -= a.u(14);
        },
        .ink => {
            const p = a.toPage(x, y);
            a.inkMove(p[0], p[1], null);
        },
        .erase => a.eraseAt(x, y),
        .scrub => a.scrubMove(x),
        .dg_node => a.diagramMove(x, y),
        .thumb => if (a.thumbRect()) |rc| a.thumbMove(y, a.canvasRect().h - a.headerH() - a.u(8), rc.h),
        .hthumb => if (a.hthumbRect()) |rc| a.hthumbMove(x, a.canvasRect().w - a.u(24), rc.w),
        .pan => {
            const xr = a.scrollRangeX();
            a.scroll_x_target = std.math.clamp(a.pan_sx0 - (x - a.pan_x0), xr[0], xr[1]);
            a.scroll_x = a.scroll_x_target;
            a.scroll_target = std.math.clamp(a.pan_sy0 - (y - a.pan_y0), a.minScroll(), a.maxScroll());
            a.scroll = a.scroll_target;
            a.bar_until = sys.nowMs() + 900;
        },
        .pdf_select => if (a.pdf_sel) |*ps| {
            const p = a.toPage(x, y);
            const rc = a.pg().imageRect(&a.d, ps.block);
            const nx = std.math.clamp((p[0] - rc.x) / @max(rc.w, 1), 0, 1);
            const ny = std.math.clamp((p[1] - rc.y) / @max(rc.h, 1), 0, 1);
            var pb: [4096]u8 = undefined;
            if (a.pdfPathForBlock(&pb, ps.block)) |path| {
                if (app.pdf_mod.hitChar(path, a.d.blocks.items[ps.block].attrs.page - 1, nx, ny)) |idx| {
                    ps.head = idx;
                    a.refreshPdfSel();
                }
            }
        },
        .lasso, .move_ink, .xform_ink => {
            const p = a.toPage(x, y);
            a.lassoMove(p[0], p[1]);
        },
        .move_box, .resize_box => {
            const p = a.toPage(x, y);
            a.boxMove(p[0], p[1]);
        },
        .space => {
            const p = a.toPage(x, y);
            a.space_dy = p[1] - a.space_y0;
        },
        .shape_vertex => {
            const p = a.toPage(x, y);
            a.shapeVertexMove(p[0], p[1]);
        },
        .laser => {
            const p = a.toPage(x, y);
            const l = a.laser_pts.items[a.laser_pts.items.len - 1];
            if (@abs(p[0] - l.x) + @abs(p[1] - l.y) >= 1.5) a.laser_pts.append(a.gpa, .{ .x = p[0], .y = p[1], .p = 1 }) catch {};
            a.laser_last = sys.nowMs();
        },
        .none => if (a.note_press) |np| {
            if (@abs(x - np.x) + @abs(y - np.y) > a.u(8)) a.drag = .note;
        },
        else => {},
    }
}

pub fn folderRowAt(a: *App, x: f32, y: f32) ?usize {
    if (x > a.sidebarW()) return null;
    const ft = a.foldersTop();
    if (y < ft or y >= a.tagsTop()) return null;
    const row: usize = @intFromFloat((y - ft) / a.folderRowH());
    if (row > a.st.folders.items.len) return null;
    return row;
}

pub fn dropNote(a: *App) void {
    const np = a.note_press orelse return;
    a.note_press = null;
    const row = a.folderRowAt(a.mx, a.my) orelse return;
    const folder: []const u8 = if (row == 0) "" else a.st.folders.items[row - 1];
    a.moveNote(np.ni, folder);
}

pub fn moveNote(a: *App, ni: usize, folder: []const u8) void {
    if (ni >= a.st.notes.items.len) return;
    const is_open = a.note != null and a.note.? == ni;
    if (is_open) a.saveNow();
    const old_dir = a.gpa.dupe(u8, a.st.notes.items[ni].dir) catch return;
    defer a.gpa.free(old_dir);
    a.st.moveToFolder(ni, folder) catch |e| {
        if (e != error.Same) a.say("Could not move the note");
        return;
    };
    const new_dir = a.st.notes.items[ni].dir;
    for (a.hist.items) |*h| if (std.mem.eql(u8, h.*, old_dir)) {
        const nd = a.gpa.dupe(u8, new_dir) catch continue;
        a.gpa.free(h.*);
        h.* = nd;
    };
    a.retab(old_dir, new_dir);
    if (is_open) a.tw.flush(new_dir, a.st.saved_hash);
    a.refreshLinks();
    a.refilter();
    var mb: [200]u8 = undefined;
    a.say(if (folder.len == 0) "Moved out of its folder" else std.fmt.bufPrint(&mb, "Moved to {s}", .{folder}) catch "Moved");
}

pub fn drawNoteDrag(a: *App) void {
    if (a.drag != .note) return;
    const np = a.note_press orelse return;
    if (np.ni >= a.st.notes.items.len) return;
    const r = a.r;
    const th = &a.th;
    const m = &a.st.notes.items[np.ni];
    const t = if (a.note != null and a.note.? == np.ni) a.d.title() else m.title;
    const label = if (t.len == 0) "New Note" else t;
    const f = a.fonts.fileForWeight(.sans, .semibold);
    const sz = a.u(11.5);
    const w = @min(a.textW(label, f, sz) + a.u(24), a.u(240));
    if (a.folderRowAt(a.mx, a.my)) |row| {
        const ry = a.foldersTop() + @as(f32, @floatFromInt(row)) * a.folderRowH();
        r.border(.{ .x = a.u(6), .y = ry, .w = a.sidebarW() - a.u(12), .h = a.folderRowH() }, th.ink(.accent).alpha(0.12), th.ink(.accent).alpha(0.8), 1.5, a.u(6));
    }
    const rc: Rect = .{ .x = a.mx + a.u(10), .y = a.my - a.u(14), .w = w, .h = a.u(28) };
    r.shadow(rc, th.crust.alpha(0.4), a.u(8), a.u(10));
    r.border(rc, th.surface.alpha(0.97), th.surface1, 1, a.u(8));
    _ = a.text(label, rc.x + a.u(12), rc.y + rc.h / 2 + sz * 0.36, f, sz, th.fg, w - a.u(24));
}

pub fn inGutter(a: *App, x: f32, y: f32) bool {
    if (a.tool == .text or a.graph_on or a.rewind != null or a.drag != .none) return false;
    const cv = a.canvasRect();
    if (y < cv.y + a.headerH() or y > cv.y + cv.h or a.paletteRect().contains(x, y)) return false;
    const o = a.originAt(0);
    return x >= cv.x + a.u(2) and x < @min(cv.x + a.u(26), o[0] - a.u(24));
}

pub fn insertSpace(a: *App, y0: f32, dy: f32) void {
    if (@abs(dy) < 4) return;
    const pv = a.pg();
    const n = a.d.blocks.items.len;
    const tops = pv.tops.items;
    var bi: usize = n;
    if (y0 < tops[n]) {
        bi = 1;
        var best: f32 = std.math.inf(f32);
        for (1..n + 1) |i| {
            const dd = @abs(tops[i] - y0);
            if (dd < best) {
                best = dd;
                bi = i;
            }
        }
    }
    var moved: std.ArrayList(usize) = .empty;
    defer moved.deinit(a.gpa);
    for (a.d.strokes.items, 0..) |*s, i| {
        const o = pv.strokeOrigin(&a.d, s);
        if (o[1] + s.bounds.y < y0 - 1) continue;
        const sb = pv.index.get(s.block) orelse continue;
        if (sb < bi) moved.append(a.gpa, i) catch return;
    }
    var shift: f32 = dy;
    if (dy < 0 and bi < n) {
        var k = bi;
        while (k > 1) {
            const b = &a.d.blocks.items[k - 1];
            if (b.len() != 0 or b.attrs.kind != .p or tops[k - 1] < y0 + dy - 2) break;
            k -= 1;
        }
        if (k == bi) return a.say("Only empty lines can be taken away here");
    }
    a.d.begin(a.sel, .other);
    defer a.d.commit(a.sel);
    if (dy > 0 and bi < n) {
        const ty = layout.typo(.p, a.pageScale());
        const blank_h = ty.size * ty.line + ty.after;
        const cnt: usize = @intFromFloat(@max(1, @round(dy / @max(blank_h, 1))));
        const old_top = tops[bi];
        for (0..cnt) |_| _ = a.d.insertBlock(@intCast(bi), .{}, "") catch break;
        shift = a.pg().tops.items[bi + cnt] - old_top;
        if (a.sel.head.block >= bi) a.sel.head.block += @intCast(cnt);
        if (a.sel.anchor.block >= bi) a.sel.anchor.block += @intCast(cnt);
    } else if (dy < 0 and bi < n) {
        var k = bi;
        while (k > 1) {
            const b = &a.d.blocks.items[k - 1];
            if (b.len() != 0 or b.attrs.kind != .p or tops[k - 1] < y0 + dy - 2) break;
            k -= 1;
        }
        const cnt = bi - k;
        shift = -(tops[bi] - tops[k]);
        for (0..cnt) |_| {
            const t2 = a.pg().tops.items;
            a.d.removeBlock(@intCast(k), a.d.blocks.items[k - 1].id, t2[k] - t2[k - 1]) catch break;
        }
        a.sel = doc.Sel.caret(.{ .block = @intCast(k - 1), .off = a.d.blocks.items[k - 1].len() });
    }
    for (moved.items) |i| {
        const s = a.d.strokes.items[i];
        a.d.pinStroke(i, s.block, s.x, s.y + shift);
    }
    a.changed();
}

pub fn drawLaser(a: *App, o: [2]f32) void {
    if (a.laser_pts.items.len == 0) return;
    const age: f32 = if (a.drag == .laser) 0 else @floatFromInt(sys.nowMs() - a.laser_last);
    const fade = std.math.clamp(1 - (age - 900) / 500, 0, 1);
    if (fade <= 0) {
        a.laser_pts.clearRetainingCapacity();
        a.laser_cuts.clearRetainingCapacity();
        return;
    }
    a.needs_frame = true;
    const red = a.th.ink(.red);
    for (a.laser_cuts.items, 0..) |st, i| {
        const en = if (i + 1 < a.laser_cuts.items.len) a.laser_cuts.items[i + 1] else a.laser_pts.items.len;
        const seg = a.laser_pts.items[st..en];
        ink.mesh(a.gpa, seg, a.u(7), .pen, &a.page.verts) catch continue;
        a.r.streamMesh(a.page.verts.items, o[0], o[1], 1, red.alpha(0.25 * fade), .solid);
        ink.mesh(a.gpa, seg, a.u(2.6), .pen, &a.page.verts) catch continue;
        a.r.streamMesh(a.page.verts.items, o[0], o[1], 1, red.mix(theme.Color{ .r = 1, .g = 1, .b = 1 }, 0.35).alpha(fade), .solid);
    }
}

pub fn drawSpace(a: *App, o: [2]f32) void {
    if (a.drag != .space) return;
    if (a.axes_from) |af| {
        const q = a.toPage(a.mx, a.my);
        const col = a.th.ink(.accent).alpha(0.7);
        a.r.rect(o[0] + @min(af[0], q[0]), o[1] + af[1] - 0.75, @abs(q[0] - af[0]), 1.5, col, 0);
        a.r.rect(o[0] + af[0] - 0.75, o[1] + @min(af[1], q[1]), 1.5, @abs(q[1] - af[1]), col, 0);
        return;
    }
    const r = a.r;
    const th = &a.th;
    const cv = a.canvasRect();
    const y = o[1] + a.space_y0;
    const dy = a.space_dy;
    const band: Rect = .{ .x = cv.x, .y = if (dy >= 0) y else y + dy, .w = cv.w, .h = @abs(dy) };
    r.rectR(band, (if (dy >= 0) th.ink(.accent) else th.ink(.red)).alpha(0.08), 0);
    r.rect(cv.x, @round(y) - 1, cv.w, 2, th.ink(.accent).alpha(0.8), 0);
    r.rect(cv.x, @round(y + dy) - 1, cv.w, 2, th.ink(.accent).alpha(0.35), 0);
    var mb: [40]u8 = undefined;
    const label = if (dy >= 0) "Make room" else "Take room away";
    const msg = std.fmt.bufPrint(&mb, "{s}", .{label}) catch "";
    const f = a.fonts.fileForWeight(.sans, .semibold);
    _ = a.text(msg, cv.x + a.u(12), @round(y + dy) + (if (dy >= 0) -a.u(6) else a.u(16)), f, a.u(11), th.ink(.accent), null);
}

pub fn button(a: *App, b: Button, down: bool, mods: Mods) void {
    a.needs_frame = true;
    a.syncInk();
    if (!down) a.layer_drag = null;
    if (!down) a.wheelRelease();
    if (!down) a.refRelease();
    if (!down) if (a.rewind) |rw| {
        rw.drag = false;
        return;
    };
    if (!down) {
        if (a.drag == .graph_node or a.drag == .graph_pan) return a.graphRelease(mods);
        a.endDrag();
        a.sheet_lock = null;
        return;
    }
    if (b == .right) {
        if (a.ctx != null) {
            a.ctx = null;
            return;
        }
        return a.openContext(a.mx, a.my);
    }
    if (b == .middle) {
        if (a.mx >= a.sidebarW() and a.my >= a.headerH() and !a.graph_on and a.panel == .none and a.quick == null) {
            a.pan_x0 = a.mx;
            a.pan_y0 = a.my;
            a.pan_sx0 = a.scroll_x;
            a.pan_sy0 = a.scroll;
            a.drag = .pan;
        }
        return;
    }
    if (b != .left) return;
    const x = a.mx;
    const y = a.my;
    a.holdSheet(x, y);
    if (a.ctx != null) {
        if (a.ctxRowAt(x, y)) |row| return a.ctxRun(row);
        a.ctx = null;
        if (!a.ctxRect().contains(x, y)) return;
        return;
    }
    if (a.panel != .none) return a.panelPress(x, y);
    if (a.ring != null) return a.ringPress(x, y);
    if (a.rewind != null) return a.rewindPress(x, y);
    if (a.menu != null and a.menuPress(x, y)) return;
    if (a.quick != null) {
        if (a.quickRowAt(x, y)) |row| {
            a.quick.?.sel = row;
            a.runQuick(false);
        } else if (!a.quickRect().contains(x, y)) a.closeQuick();
        return;
    }
    const now = sys.nowMs();
    if (now - a.clicked.time < 400 and @abs(x - a.clicked.x) < 5 and @abs(y - a.clicked.y) < 5) a.clicked.count += 1 else a.clicked.count = 1;
    a.clicked.time = now;
    a.clicked.x = x;
    a.clicked.y = y;

    if (a.fmtPress(x, y)) return;
    if (a.findClick(x, y)) return;
    if (a.find) |*f| f.focus = false;
    if (a.wheel.open and !a.graph_on) {
        if (a.wheelRect().contains(x, y)) return a.wheelPress(x, y);
        if (!a.paletteRect().contains(x, y)) a.closeWheel();
    }
    // the brush card, then the palette
    if (a.brush_card and !a.graph_on) {
        if (a.brushCardRect().contains(x, y)) return a.brushCardClick(x, y);
        if (!a.paletteRect().contains(x, y)) a.brush_card = false;
    }
    if (a.tablet and a.tabletExitRect().contains(x, y)) return a.toggleTablet();
    if (a.pdfBarPress(x, y)) return;
    if (a.lassoBarRect()) |bar| if (bar.contains(x, y)) {
        a.lassoBarClick(x);
        return;
    };
    const pr = a.paletteRect();
    if (pr.contains(x, y) and !a.graph_on and !a.tablet and !(a.read.on and a.tool == .text)) {
        a.paletteClick(x);
        return;
    }
    if (a.refPress(x, y)) return;
    if (a.side != null and x >= a.sideRect().x) return a.sidePress(x, y);
    // sidebar
    if (x < a.sidebarW()) {
        a.sidebarClick(x, y);
        return;
    }
    a.search_focus = false;
    if (a.audioPress(x, y)) return;
    if (!a.tablet and !a.capture) {
        if (a.toggleRect().contains(x, y)) {
            a.sidebar = !a.sidebar;
            return;
        }
        if (a.newRect().contains(x, y)) {
            if (a.graph_on) a.closeGraph();
            a.newNote();
            return;
        }
        if (a.zoomPillRect().contains(x, y)) {
            a.setZoom(if (a.zoom < 0.9) 1.0 else if (a.zoom < 1.15) 1.25 else if (a.zoom < 1.4) 1.5 else 0.75, a.width / 2, a.height / 2);
            return;
        }
        if (a.paperPillRect().contains(x, y)) {
            a.cfg.paper = switch (a.cfg.paper) {
                .plain => .lines,
                .lines => .grid,
                .grid => .dots,
                .dots => .iso_dots,
                .iso_dots => .iso_grid,
                .iso_grid => .plain,
            };
            a.applySettings(true);
            return;
        }
        if (a.dailyPillRect().contains(x, y)) {
            a.run(.daily);
            return;
        }
        if (a.pagesPillRect().contains(x, y)) {
            a.openPanel(.pages);
            return;
        }
        if (a.layersPillRect().contains(x, y)) {
            a.openPanel(.layers);
            return;
        }
        if (a.stickersPillRect().contains(x, y)) {
            a.openPanel(.stickers);
            return;
        }
        if (a.exportPillRect().contains(x, y)) {
            a.run(.export_note);
            return;
        }
        if (a.outlinePillRect().contains(x, y)) {
            a.openQuick(.headings);
            return;
        }
        for (head_btns, 0..) |hb, i| if (a.headBtnRect(i).contains(x, y)) return a.headPress(hb.cmd);
    }
    if (a.graph_on) return a.graphPress(x, y);
    for (a.back_rows.items) |br| if (br.rc.contains(x, y) and y > a.headerH()) {
        const ni = br.note;
        a.open(ni);
        a.ensureVisible(ni);
        return;
    };
    if (y < a.headerH()) {
        if (!a.tablet and !a.capture and !a.graph_on and a.cfg.canvas == .pages and a.page.sheets.items.len > 1) {
            const cv = a.canvasRect();
            if (x > cv.x + a.u(120) and x < a.headBtnRect(0).x - a.u(10)) a.run(.pages_panel);
        }
        return;
    }
    if (a.thumbPress(x, y)) return;
    if (a.hthumbPress(x, y)) return;
    const p = a.toPage(x, y);
    if (a.axes_armed) {
        a.axes_armed = false;
        a.axes_from = p;
        a.drag = .space;
        a.space_y0 = p[1];
        a.space_dy = 0;
        return;
    }
    if (a.laser and a.tool != .text) {
        if (sys.nowMs() - a.laser_last > 1400) {
            a.laser_pts.clearRetainingCapacity();
            a.laser_cuts.clearRetainingCapacity();
        }
        a.laser_cuts.append(a.gpa, a.laser_pts.items.len) catch {};
        a.laser_pts.append(a.gpa, .{ .x = p[0], .y = p[1], .p = 1 }) catch {};
        a.laser_last = sys.nowMs();
        a.drag = .laser;
        return;
    }
    if (a.chipRect()) |cr| if (cr.contains(x, y)) return a.convertRecent();
    if (a.space_armed or a.inGutter(x, y)) {
        a.space_armed = false;
        a.drag = .space;
        a.space_y0 = p[1];
        a.space_dy = 0;
        return;
    }
    if (a.tool == .text and !a.d.locked and a.boxPress(p[0], p[1], mods)) return;
    if (a.tool == .text and (mods.alt or a.held.alt) and a.startScrub(p[0], p[1])) return;
    if (a.tool == .text) if (a.pg().chartAt(&a.d, p[0], p[1])) |bi| {
        if (a.pg().chartChip(&a.d, bi, p[0], p[1])) return a.cycleChart(bi, mods.shift);
        if (a.diagramPress(bi, p, mods)) return;
        // a click on the chart itself puts the caret at the end of its data
        a.sel = doc.Sel.caret(.{ .block = bi, .off = a.blk(bi).len() });
        a.pending_style = null;
        a.goal_x = null;
        a.blink_epoch = sys.nowMs();
        return;
    };
    switch (a.tool) {
        .text => a.textClick(p[0], p[1], mods),
        .pen, .marker => if (a.note != null and a.noteLocked(a.note.?)) {
            a.say("Note is locked — unlock from sidebar or Ctrl+P");
        } else if (a.shapeHandleAt(p[0], p[1])) |vi| {
            a.startShapeEdit(vi);
        } else if ((mods.ctrl or a.held.ctrl) and a.strokeAtPage(p[0], p[1]) != null) {
            a.pickInk(a.strokeAtPage(p[0], p[1]).?);
        } else if (mods.alt or a.held.alt) {
            a.d.begin(a.sel, .other);
            a.drag = .erase;
            a.eraseAt(x, y);
        } else a.startInk(p[0], p[1], null, a.inkTool()),
        .eraser => if (a.note != null and a.noteLocked(a.note.?)) {
            a.say("Note is locked — unlock from sidebar or Ctrl+P");
        } else {
            a.d.begin(a.sel, .other);
            a.drag = .erase;
            a.eraseAt(x, y);
        },
        .lasso => a.lassoPress(p[0], p[1]),
    }
}

pub fn paletteClick(a: *App, x: f32) void {
    if (x >= a.undoRect(0).x - a.u(2)) {
        if (x < a.undoRect(1).x - a.u(1)) return a.run(.undo);
        return a.run(.redo);
    }
    const pr = a.paletteRect();
    var bx = pr.x + a.u(8);
    for (pal_tools) |t| {
        if (x >= bx and x < bx + a.u(30)) {
            // the pen again: its brushes
            if (t.tool == .pen and a.tool == .pen) {
                a.brush_card = !a.brush_card;
                a.needs_frame = true;
                return;
            }
            if (t.tool == .eraser and a.tool == .eraser) return a.toggleEraser();
            a.setTool(t.tool);
            return;
        }
        bx += a.u(30);
    }
    bx += a.u(13);
    if (a.paletteText()) {
        for (pal_blocks) |pb| {
            if (x >= bx and x < bx + a.u(pal_block_w)) return a.run(pb.cmd);
            bx += a.u(pal_block_w);
        }
        return;
    }
    bx += a.colorsInset();
    for (pal_colors) |ic| {
        if (x >= bx and x < bx + a.u(22)) {
            if (a.tool == .lasso and a.ink_sel.items.len > 0) return a.recolorInk(ic);
            if (a.tool == .marker) a.marker_color = ic else {
                a.color = ic;
                if (a.tool != .pen) a.setTool(.pen);
            }
            return;
        }
        bx += a.u(22);
    }
    if (a.wheelBtnRect().contains(x, a.my)) if (a.wheel.open) a.closeWheel() else a.openWheel();
}

pub fn setTool(a: *App, t: Tool) void {
    if (t != .lasso) a.ink_sel.clearRetainingCapacity();
    if (t != .pen) a.brush_card = false;
    if (t == .text or t == .eraser) a.wheel.open = false;
    a.tool = t;
    a.needs_frame = true;
    a.blink_epoch = sys.nowMs();
}

pub fn sidebarClick(a: *App, x: f32, y: f32) void {
    if (a.searchRect().contains(a.mx, y)) {
        const sr = a.searchRect();
        if (a.mx >= sr.x + sr.w - a.u(28)) {
            a.run(.find);
            return;
        }
        a.search_focus = true;
        a.search.caret = a.search.text.items.len;
        return;
    }
    a.search_focus = false;
    const rh = a.folderRowH();
    const ft = a.foldersTop();
    if (y >= a.filterBarTop() and y < ft) {
        const qs = [_][]const u8{ "", "is:pinned", "todo:", "has:ink" };
        const gap = a.u(4);
        const pw = (a.sidebarW() - a.u(20) - gap * 3) / 4;
        const idx: usize = @intFromFloat(std.math.clamp((x - a.u(10)) / (pw + gap), 0, 3));
        a.search.clear();
        if (qs[idx].len > 0) a.search.insert(a.gpa, qs[idx]);
        a.list_scroll = 0;
        a.refilter();
        return;
    }
    const nt = a.notesTop();
    const tt = a.tagsTop() + a.u(22);
    if (a.tagsShown() > 0 and y >= a.tagsTop() and y < tt) {
        a.show_all_tags = !a.show_all_tags;
        a.needs_frame = true;
        return;
    }
    if (a.tagsShown() > 0 and y >= tt and y < tt + @as(f32, @floatFromInt(a.tagsShown())) * rh) {
        const row: usize = @intFromFloat((y - tt) / rh);
        const tg = a.tag_list.items[row].name;
        if (std.ascii.eqlIgnoreCase(a.search.text.items, tg)) a.search.clear() else {
            a.search.clear();
            a.search.insert(a.gpa, tg);
        }
        a.list_scroll = 0;
        a.refilter();
        return;
    }
    if (y >= ft and y < a.tagsTop()) {
        const row: usize = @intFromFloat((y - ft) / rh);
        if (a.folder_edit) |fe| if (row == 0 or fe.fi != row - 1) a.commitFolderEdit();
        if (row > 0 and row - 1 < a.st.folders.items.len and a.clicked.count >= 2) return a.startFolderEdit(row - 1);
        if (row == 0) a.folder = null else if (row - 1 < a.st.folders.items.len) a.folder = row - 1 else if (row - 1 == a.st.folders.items.len) {
            a.makeFolder();
            if (a.folder) |fi| a.startFolderEdit(fi);
        } else if (row - 1 == a.st.folders.items.len + 1) {
            a.openQuick(.trash);
            return;
        } else if (row - 1 == a.st.folders.items.len + 2) {
            a.openQuick(.template);
            return;
        } else {
            a.openPanel(.attachments);
            return;
        }
        a.list_scroll = 0;
        a.refilter();
        if (a.visible.items.len > 0) a.open(a.visible.items[0]) else a.newNote();
        return;
    }
    if (y >= a.notesHeaderTop() and y < nt) {
        if (x < a.sidebarW() - a.u(86)) {
            a.compact_list = !a.compact_list;
            a.list_scroll = 0;
            a.needs_frame = true;
            return;
        }
        // setSort keeps the open note's index right while the list moves around it
        a.setSort(switch (a.cfg.sort) {
            .edited => .created,
            .created => .title,
            .title => .edited,
        });
        a.list_scroll = 0;
        return;
    }
    if (a.tabBarRect()) |tbr| if (tbr.contains(x, y)) {
        const n_tabs: f32 = @floatFromInt(@max(1, a.tabs.items.len));
        const tw_max = @min(a.u(110), (tbr.w - a.u(8)) / n_tabs);
        const ti: usize = @intFromFloat(@max(0, (x - (tbr.x + a.u(4))) / tw_max));
        if (ti < a.tabs.items.len) {
            const tr_x = tbr.x + a.u(4) + @as(f32, @floatFromInt(ti)) * tw_max;
            const tr_w = tw_max - a.u(3);
            if (x >= tr_x + tr_w - a.u(16) and x <= tr_x + tr_w) {
                a.closeTab(ti);
            } else if (a.noteByDir(a.tabs.items[ti])) |ni| {
                if (a.graph_on) a.closeGraph();
                a.open(ni);
            } else {
                a.closeTab(ti);
            }
        }
        return;
    };
    if (y >= nt) {
        const row: usize = @intFromFloat((y - nt + a.list_scroll) / a.noteRowH());
        if (row < a.visible.items.len) {
            const ry = nt - a.list_scroll + @as(f32, @floatFromInt(row)) * a.noteRowH();
            const rrow: Rect = .{ .x = a.u(6), .y = ry + 1, .w = a.sidebarW() - a.u(12), .h = a.noteRowH() - 2 };
            if (a.pinRect(rrow).contains(a.mx, y)) return a.pinAt(a.visible.items[row]);
            a.note_press = .{ .ni = a.visible.items[row], .x = a.mx, .y = y };
            a.open(a.visible.items[row]);
            if (a.note) |cur| a.note_press.?.ni = cur;
        }
    }
}

pub fn pinRect(a: *const App, row: Rect) Rect {
    return .{ .x = row.x + row.w - a.u(26), .y = row.y + a.u(5), .w = a.u(18), .h = a.u(18) };
}

pub fn startFolderEdit(a: *App, fi: usize) void {
    if (fi >= a.st.folders.items.len) return;
    var f: Field = .{};
    f.insert(a.gpa, a.st.folders.items[fi]);
    a.folder_edit = .{ .fi = fi, .field = f };
    a.search_focus = false;
    a.needs_frame = true;
}

pub fn cancelFolderEdit(a: *App) void {
    if (a.folder_edit) |*fe| fe.field.text.deinit(a.gpa);
    a.folder_edit = null;
    a.needs_frame = true;
}

pub fn commitFolderEdit(a: *App) void {
    const fe = a.folder_edit orelse return;
    defer a.cancelFolderEdit();
    const name = std.mem.trim(u8, fe.field.text.items, " \t");
    if (fe.fi >= a.st.folders.items.len) return;
    if (std.mem.eql(u8, name, a.st.folders.items[fe.fi])) return;
    if (a.note != null) a.saveNow();
    const open_dir: ?[]u8 = if (a.note) |i| a.gpa.dupe(u8, a.st.notes.items[i].dir) catch null else null;
    defer if (open_dir) |od| a.gpa.free(od);
    const was = a.gpa.dupe(u8, a.st.folders.items[fe.fi]) catch return;
    defer a.gpa.free(was);
    a.st.renameFolder(fe.fi, name) catch |e| {
        a.say(switch (e) {
            error.Taken => "There is a folder with that name already",
            error.BadName => "A folder name can't be empty or start with a dot or a slash",
            else => "Could not rename the folder",
        });
        return;
    };
    {
        var o1: [4096]u8 = undefined;
        var n1: [4096]u8 = undefined;
        if (std.fmt.bufPrint(&o1, "{s}/{s}", .{ a.st.root, was })) |o| {
            if (std.fmt.bufPrint(&n1, "{s}/{s}", .{ a.st.root, name })) |n| a.retab(o, n) else |_| {}
        } else |_| {}
    }
    for (a.st.folders.items, 0..) |f, k| if (std.mem.eql(u8, f, name)) {
        if (a.folder != null) a.folder = k;
    };
    if (open_dir) |od| {
        var ob: [4096]u8 = undefined;
        const old_prefix = std.fmt.bufPrint(&ob, "{s}/{s}/", .{ a.st.root, was }) catch return;
        var nb: [4096]u8 = undefined;
        const new_dir = if (std.mem.startsWith(u8, od, old_prefix)) std.fmt.bufPrint(&nb, "{s}/{s}/{s}", .{ a.st.root, name, od[old_prefix.len..] }) catch return else od;
        for (a.st.notes.items, 0..) |m, k| if (std.mem.eql(u8, m.dir, new_dir)) {
            a.note = k;
        };
        for (a.hist.items) |*h| if (std.mem.startsWith(u8, h.*, old_prefix)) {
            const nd = std.fmt.allocPrint(a.gpa, "{s}/{s}/{s}", .{ a.st.root, name, h.*[old_prefix.len..] }) catch continue;
            a.gpa.free(h.*);
            h.* = nd;
        };
        if (a.note) |i| a.tw.flush(a.st.notes.items[i].dir, a.st.saved_hash);
    }
    a.refreshLinks();
    a.refilter();
}

pub fn folderEditKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
    const fe = &a.folder_edit.?.field;
    const fresh = a.folder_edit.?.fresh;
    a.folder_edit.?.fresh = false;
    if (fresh and (sym == c.XKB_KEY_BackSpace or sym == c.XKB_KEY_Delete or (utf8.len > 0 and !m.ctrl and utf8[0] >= 0x20))) fe.clear();
    if (fresh and sym == c.XKB_KEY_BackSpace) {
        a.needs_frame = true;
        return;
    }
    switch (sym) {
        c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => return a.commitFolderEdit(),
        c.XKB_KEY_Escape => return a.cancelFolderEdit(),
        c.XKB_KEY_BackSpace => fe.backspace(),
        c.XKB_KEY_Left => if (fe.caret > 0) {
            fe.caret -= 1;
            while (fe.caret > 0 and (fe.text.items[fe.caret] & 0xC0) == 0x80) fe.caret -= 1;
        },
        c.XKB_KEY_Right => if (fe.caret < fe.text.items.len) {
            fe.caret += 1;
            while (fe.caret < fe.text.items.len and (fe.text.items[fe.caret] & 0xC0) == 0x80) fe.caret += 1;
        },
        c.XKB_KEY_Home => fe.caret = 0,
        c.XKB_KEY_End => fe.caret = fe.text.items.len,
        else => if (m.ctrl and (sym == c.XKB_KEY_a or sym == c.XKB_KEY_A)) {
            fe.caret = fe.text.items.len;
            a.folder_edit.?.fresh = true;
        } else if (utf8.len > 0 and !m.ctrl and utf8[0] >= 0x20 and fe.text.items.len < 80) fe.insert(a.gpa, utf8),
    }
    a.needs_frame = true;
}

pub fn makeFolder(a: *App) void {
    var n: u32 = 1;
    var buf: [64]u8 = undefined;
    while (n < 100) : (n += 1) {
        const name = if (n == 1) "New Folder" else std.fmt.bufPrint(&buf, "New Folder {d}", .{n}) catch return;
        var taken = false;
        for (a.st.folders.items) |f| if (std.mem.eql(u8, f, name)) {
            taken = true;
        };
        if (taken) continue;
        a.st.createFolder(name) catch return;
        for (a.st.folders.items, 0..) |f, i| if (std.mem.eql(u8, f, name)) {
            a.folder = i;
        };
        return;
    }
}

pub fn headingAt(a: *App, px: f32, py: f32) ?u32 {
    if (px > -a.u(2) or px < -a.u(30)) return null;
    const pv = a.pg();
    const bi = pv.blockAt(py);
    const k = a.d.blocks.items[bi].attrs.kind;
    if (k != .h1 and k != .h2 and k != .h3) return null;
    if (pv.isHidden(bi)) return null;
    return bi;
}

pub fn toggleFold(a: *App, bi: u32) void {
    a.d.begin(a.sel, .other);
    var at = a.d.blocks.items[bi].attrs;
    at.checked = !at.checked;
    a.d.setAttrs(bi, at);
    if (at.checked and a.sel.head.block > bi) {
        a.d.commit(a.sel);
        a.sel = doc.Sel.caret(.{ .block = bi, .off = a.blk(bi).len() });
    } else a.d.commit(a.sel);
    a.changed();
}

pub fn unfoldAround(a: *App, bi: u32) void {
    const pv = a.pg();
    if (!pv.isHidden(bi)) return;
    var k = bi;
    while (k > 0) {
        k -= 1;
        const b = a.d.blocks.items[k];
        if ((b.attrs.kind == .h1 or b.attrs.kind == .h2 or b.attrs.kind == .h3) and b.attrs.checked) {
            var at = b.attrs;
            at.checked = false;
            a.d.begin(a.sel, .other);
            a.d.setAttrs(k, at);
            a.d.commit(a.sel);
            if (!a.pg().isHidden(bi)) return;
        }
    }
}

pub fn drawFoldMarks(a: *App, o: [2]f32) void {
    if (a.tool != .text) return;
    const pv = &a.page;
    const r = a.r;
    for (a.d.blocks.items, 0..) |b, i| {
        const k = b.attrs.kind;
        if (k != .h1 and k != .h2 and k != .h3) continue;
        if (pv.isHidden(@intCast(i))) continue;
        const top = o[1] + pv.tops.items[i];
        const l = pv.lay(&a.d.blocks.items[i]);
        if (l.lines.items.len == 0) continue;
        const ln = l.lines.items[0];
        const cy = top + ln.baseline - l.typo.size * 0.33;
        if (cy < a.headerH() or cy > a.height) continue;
        const hot = a.my >= top and a.my < top + ln.y + ln.h + a.u(4) and a.mx > o[0] - a.u(34) and a.mx < o[0] + a.page.width;
        if (!b.attrs.checked and !hot) continue;
        const cx = o[0] - a.u(15);
        const s = a.u(4.5);
        const col = if (b.attrs.checked) a.th.ink(.accent) else a.th.dim;
        const tri: [3][2]f32 = if (b.attrs.checked) .{ .{ cx - s * 0.6, cy - s }, .{ cx + s * 0.8, cy }, .{ cx - s * 0.6, cy + s } } else .{ .{ cx - s, cy - s * 0.6 }, .{ cx + s, cy - s * 0.6 }, .{ cx, cy + s * 0.8 } };
        r.streamMesh(&tri, 0, 0, 1, col, .solid);
    }
}

pub fn textClick(a: *App, px: f32, py: f32, mods: Mods) void {
    if (a.d.recordings.items.len > 0 and !mods.shift and !mods.ctrl) if (a.strokeAtPage(px, py)) |si| if (a.seekToStroke(si)) return;
    if (a.clicked.count == 1) if (a.headingAt(px, py)) |hb| return a.toggleFold(hb);
    const pos = a.pg().hit(&a.d, px, py);
    // checkbox?
    const b = &a.d.blocks.items[pos.block];
    if (b.attrs.kind == .image and b.attrs.page > 0 and !mods.ctrl) {
        const rc = a.pg().imageRect(&a.d, pos.block);
        if (rc.contains(px, py)) {
            if (a.clicked.count == 1 and !mods.shift and a.tryPdfClick(px, py)) return;
            var pb: [4096]u8 = undefined;
            if (a.pdfPathForBlock(&pb, pos.block)) |path| {
                const nx = (px - rc.x) / @max(rc.w, 1);
                const ny = (py - rc.y) / @max(rc.h, 1);
                if (app.pdf_mod.hitChar(path, b.attrs.page - 1, nx, ny)) |idx| {
                    a.sel = doc.Sel.caret(.{ .block = pos.block, .off = 0 });
                    if (a.clicked.count >= 2) {
                        const wr = app.pdf_mod.wordRange(a.gpa, path, b.attrs.page - 1, idx);
                        a.clearPdfSel();
                        a.pdf_sel = .{ .block = pos.block, .anchor = wr[0], .head = wr[1] };
                        a.refreshPdfSel();
                        a.drag = .none;
                    } else if (mods.shift and a.pdf_sel != null and a.pdf_sel.?.block == pos.block) {
                        a.pdf_sel.?.head = idx;
                        a.refreshPdfSel();
                        a.drag = .pdf_select;
                    } else {
                        a.clearPdfSel();
                        a.pdf_sel = .{ .block = pos.block, .anchor = idx, .head = idx + 1 };
                        a.refreshPdfSel();
                        a.pdf_sel.?.head = idx;
                        a.drag = .pdf_select;
                    }
                    a.needs_frame = true;
                    return;
                }
            }
        }
    }
    if (!mods.shift) a.clearPdfSel();
    if (b.attrs.kind == .check and a.clicked.count == 1) {
        const l = a.pg().lay(b);
        const top = a.pg().tops.items[pos.block];
        const ind = @as(f32, @floatFromInt(b.attrs.indent)) * 22 * layout.pt_px * a.pageScale();
        if (px >= ind - a.u(4) and px < l.text_x and py >= top and py < top + l.lines.items[0].y + l.lines.items[0].h) {
            a.d.begin(a.sel, .other);
            var at = b.attrs;
            at.checked = !at.checked;
            a.d.setAttrs(pos.block, at);
            a.d.commit(a.sel);
            a.changed();
            return;
        }
    }
    if (a.clicked.count == 1 and !mods.shift) {
        if (a.linkAt(pos)) |t| {
            const target = a.gpa.dupe(u8, t) catch return;
            defer a.gpa.free(target);
            if (mods.ctrl) a.openSide(target) else a.followLink(target);
            return;
        }
    }
    a.pending_style = null;
    a.goal_x = null;
    a.d.breakTyping();
    a.blink_epoch = sys.nowMs();
    switch (a.clicked.count) {
        1 => {
            if (mods.shift) a.sel.head = pos else a.sel = doc.Sel.caret(pos);
            a.drag = .select;
        },
        2 => {
            const w = layout.wordAt(a.gpa, b.text.items, pos.off);
            a.sel = .{ .anchor = .{ .block = pos.block, .off = w[0] }, .head = .{ .block = pos.block, .off = w[1] } };
            a.drag = .select;
        },
        else => {
            a.sel = .{ .anchor = .{ .block = pos.block, .off = 0 }, .head = .{ .block = pos.block, .off = b.len() } };
            a.drag = .none;
        },
    }
}

pub fn extendWords(a: *App) void {
    const h = a.sel.head;
    const b = &a.d.blocks.items[h.block];
    const w = layout.wordAt(a.gpa, b.text.items, h.off);
    if (a.sel.anchor.lt(h)) a.sel.head.off = w[1] else a.sel.head.off = w[0];
}

pub fn startInk(a: *App, px: f32, py: f32, pressure: ?f32, t: doc.Tool) void {
    if (a.d.layerLocked(a.d.active_layer)) return a.say("This layer is locked. Unlock it in Layers, or pick another");
    a.ink_started = sys.nowMs();
    a.ink_started_wall = sys.wallMs();
    a.ink_ruled = false;
    // each brush has its own feel: (smoothing cutoff, speed factor, pressure exponent)
    const k: [3]f32 = switch (t) {
        .pen => .{ 1, 1, 1 }, // fountain: full pressure, normal smoothing
        .ball => .{ 1.3, 1, 1.9 }, // ballpoint: an even line, pressure barely matters
        .brush => .{ 0.8, 1.2, 0.75 }, // brush: widens early, smooth sweeps
        .pencil => .{ 1.8, 1.4, 1.2 }, // pencil: keeps the hand's texture
        .nib => .{ 0.9, 1, 1 },
        .marker => .{ 0.5, 0.8, 1.6 }, // highlighter: steady and flat
    };
    a.builder.min_hz = a.feel[0] * k[0];
    a.builder.beta = a.feel[1] * k[1];
    a.builder.gamma = a.feel[2] * k[2];
    a.builder.start(px, py, pressure, a.widths[@backingInt(t)] * a.zoom, t);
    a.drag = .ink;
    a.ink_moved_at = sys.nowMs();
    a.ink_last = .{ px, py };
    a.ink_shape = null;
}

/// Feeds the stroke being drawn; once it has become a shape, the pen only rests.
pub fn inkMove(a: *App, px: f32, py: f32, pressure: ?f32) void {
    if (a.ink_shape != null) return;
    if (@abs(px - a.ink_last[0]) + @abs(py - a.ink_last[1]) > 2.5) {
        a.ink_last = .{ px, py };
        a.ink_moved_at = sys.nowMs();
    }
    a.builder.add(px, py, pressure);
    if (a.held.shift or a.ink_ruled) a.ruleInk(px, py);
}

/// Shift while drawing: the stroke becomes a straight line from where it began to the
/// pen, held to 15 degree steps when close to one (a ruler you never have to place).
pub fn ruleInk(a: *App, px: f32, py: f32) void {
    const b = &a.builder;
    const pts = b.points.items;
    if (pts.len == 0) return;
    a.ink_ruled = true;
    const pr = pts[pts.len - 1].p;
    var dx = px - b.origin[0];
    var dy = py - b.origin[1];
    const len = @sqrt(dx * dx + dy * dy);
    if (len > 0.5) {
        const step = std.math.pi / 12.0;
        const ang = std.math.atan2(dy, dx);
        const snapped = @round(ang / step) * step;
        if (@abs(ang - snapped) < 0.06) {
            dx = @cos(snapped) * len;
            dy = @sin(snapped) * len;
        }
    }
    const n: usize = @max(2, @as(usize, @intFromFloat(len / 3)) + 1);
    b.points.clearRetainingCapacity();
    for (0..n) |i| {
        const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n - 1));
        b.points.append(a.gpa, .{ .x = dx * t, .y = dy * t, .p = pr }) catch return;
    }
}

/// The pen has rested at the end of a stroke: snap it to the shape it looks like.
pub fn dwellSnap(a: *App) void {
    if (a.drag != .ink or !a.builder.active or a.ink_shape != null or a.ink_ruled or a.builder.tool != .pen) return;
    const sh = shapes.recognize(a.gpa, a.builder.points.items) orelse return;
    var pr: f32 = 0;
    for (a.builder.points.items) |p| pr += p.p;
    pr /= @floatFromInt(a.builder.points.items.len);
    shapes.trace(a.gpa, sh, pr, a.builder.width, &a.shape_pts) catch return;
    a.builder.points.clearRetainingCapacity();
    a.builder.points.appendSlice(a.gpa, a.shape_pts.items) catch return;
    a.ink_shape = sh;
    a.needs_frame = true;
}

/// Connectors: a line or arrow ending on another stroke snaps to that stroke's box.
pub fn snapConnector(a: *App, sh: *shapes.Shape, o: [2]f32, skip_id: u64) void {
    if (sh.kind != .line and sh.kind != .arrow) return;
    const reach: f32 = 16;
    for (0..2) |end| {
        const p = [2]f32{ o[0] + sh.pts[end][0], o[1] + sh.pts[end][1] };
        const other = [2]f32{ o[0] + sh.pts[1 - end][0], o[1] + sh.pts[1 - end][1] };
        var best: ?[4]f32 = null;
        var best_area: f32 = std.math.inf(f32);
        for (a.d.strokes.items) |*s| {
            if (s.id == skip_id or s.tool != .pen) continue;
            const so = a.pg().strokeOrigin(&a.d, s);
            const bx = [4]f32{ so[0] + s.bounds.x, so[1] + s.bounds.y, s.bounds.w, s.bounds.h };
            if (bx[2] < 16 or bx[3] < 12) continue;
            if (p[0] < bx[0] - reach or p[0] > bx[0] + bx[2] + reach or p[1] < bx[1] - reach or p[1] > bx[1] + bx[3] + reach) continue;
            // the line must come from outside the box
            if (other[0] > bx[0] and other[0] < bx[0] + bx[2] and other[1] > bx[1] and other[1] < bx[1] + bx[3]) continue;
            if (bx[2] * bx[3] < best_area) {
                best_area = bx[2] * bx[3];
                best = bx;
            }
        }
        if (best) |bx| {
            const q = shapes.snapToBox(other, bx, 3);
            sh.pts[end] = .{ q[0] - o[0], q[1] - o[1] };
        }
    }
}

/// Scratching back and forth over ink erases it (no tool switch). True when it did.
pub const TextSpan = struct { block: u32, from: u32, to: u32 };

/// Whole words of typed text under a page rectangle: on each text line whose band the
/// rectangle covers by at least `cover`, from the word at its left edge to the word at
/// its right edge. In document order.
pub fn textUnder(a: *App, x0: f32, y0: f32, x1: f32, y1: f32, cover: f32, out: *std.ArrayList(TextSpan)) void {
    const pv = a.pg();
    if (y0 > pv.text_h) return;
    var bi = pv.blockAt(y0);
    while (bi < a.d.blocks.items.len and pv.tops.items[bi] <= y1) : (bi += 1) {
        const b = &a.d.blocks.items[bi];
        switch (b.attrs.kind) {
            .image, .table, .chart, .code => continue,
            else => {},
        }
        if (b.len() == 0) continue;
        const l = pv.lay(b);
        const sz = l.typo.size;
        for (l.lines.items) |ln| {
            const top = pv.tops.items[bi] + ln.baseline - sz * 0.95;
            const bot = top + sz * 1.2;
            const ov = @min(bot, y1) - @max(top, y0);
            if (ov < (bot - top) * cover) continue;
            const mid = (top + bot) / 2 - pv.tops.items[bi];
            var from = l.hit(x0 - l.text_x, mid);
            var to = l.hit(x1 - l.text_x, mid);
            if (to <= from) continue;
            from = layout.wordAt(a.gpa, b.text.items, from)[0];
            to = layout.wordAt(a.gpa, b.text.items, to - 1)[1];
            // a word only grazed at an edge stays
            if (to <= from) continue;
            out.append(a.gpa, .{ .block = @intCast(bi), .from = from, .to = to }) catch return;
        }
    }
}

/// A straight stroke through the middle of typed words strikes them through (again: un-
/// strikes). Underlines and lines elsewhere stay ink.
pub fn strikeText(a: *App) bool {
    const pts = a.builder.points.items;
    if (pts.len < 4 or a.builder.tool.under()) return false;
    var x0: f32 = std.math.inf(f32);
    var y0: f32 = std.math.inf(f32);
    var x1: f32 = -std.math.inf(f32);
    var y1: f32 = -std.math.inf(f32);
    for (pts) |p| {
        x0 = @min(x0, p.x);
        y0 = @min(y0, p.y);
        x1 = @max(x1, p.x);
        y1 = @max(y1, p.y);
    }
    const w = x1 - x0;
    if (w < 24 or y1 - y0 > @max(a.u(5), w * 0.08)) return false;
    const o = a.builder.origin;
    const ym = o[1] + (y0 + y1) / 2;
    // only through the middle of a line: the band's central half
    const pv = a.pg();
    if (ym > pv.text_h) return false;
    const bi = pv.blockAt(ym);
    const b = &a.d.blocks.items[bi];
    const l = pv.lay(b);
    const sz = l.typo.size;
    var spans: std.ArrayList(TextSpan) = .empty;
    defer spans.deinit(a.gpa);
    for (l.lines.items) |ln| {
        const top = pv.tops.items[bi] + ln.baseline - sz * 0.95;
        const h = sz * 1.2;
        if (ym < top + h * 0.3 or ym > top + h * 0.72) continue;
        a.textUnder(o[0] + x0, top + h * 0.25, o[0] + x1, top + h * 0.75, 0.4, &spans);
        break;
    }
    if (spans.items.len == 0) return false;
    const mask = font.Style.bits(.{ .strike = true });
    a.d.begin(a.sel, .other);
    for (spans.items) |sp| {
        const bb = a.blk(sp.block);
        var all = true;
        for (bb.styles.items[sp.from..sp.to]) |st| if (st & mask == 0) {
            all = false;
        };
        a.d.restyle(sp.block, sp.from, sp.to, mask, !all) catch {};
    }
    a.d.commit(a.sel);
    a.changed();
    return true;
}

pub fn scribbleErase(a: *App) bool {
    const pts = a.builder.points.items;
    if (pts.len < 16 or a.builder.tool.under()) return false;
    var x0: f32 = std.math.inf(f32);
    var y0: f32 = std.math.inf(f32);
    var x1: f32 = -std.math.inf(f32);
    var y1: f32 = -std.math.inf(f32);
    var path: f32 = 0;
    for (pts, 0..) |p, i| {
        x0 = @min(x0, p.x);
        y0 = @min(y0, p.y);
        x1 = @max(x1, p.x);
        y1 = @max(y1, p.y);
        if (i > 0) path += @sqrt((p.x - pts[i - 1].x) * (p.x - pts[i - 1].x) + (p.y - pts[i - 1].y) * (p.y - pts[i - 1].y));
    }
    // reversals along the main axis
    const horiz = x1 - x0 >= y1 - y0;
    var turns: u32 = 0;
    var dir: f32 = 0;
    var anchor: f32 = if (horiz) pts[0].x else pts[0].y;
    for (pts[1..]) |p| {
        const v = if (horiz) p.x else p.y;
        const dv = v - anchor;
        if (@abs(dv) < 6) continue;
        const s: f32 = if (dv > 0) 1 else -1;
        if (dir != 0 and s != dir) turns += 1;
        dir = s;
        anchor = v;
    }
    const span = @max(x1 - x0, y1 - y0);
    if (turns < 5 or path < span * 3.5) return false;
    const o = a.builder.origin;
    var hit = false;
    var i: usize = a.d.strokes.items.len;
    a.d.begin(a.sel, .other);
    // typed words the scribble covers go too
    var spans: std.ArrayList(TextSpan) = .empty;
    defer spans.deinit(a.gpa);
    a.textUnder(o[0] + x0, o[1] + y0, o[0] + x1, o[1] + y1, 0.45, &spans);
    var k = spans.items.len;
    while (k > 0) {
        k -= 1;
        const sp = spans.items[k];
        a.d.replace(sp.block, sp.from, sp.to - sp.from, "", 0) catch continue;
        hit = true;
    }
    if (spans.items.len > 0) a.sel = a.clampSel(doc.Sel.caret(.{ .block = spans.items[0].block, .off = spans.items[0].from }));
    while (i > 0) {
        i -= 1;
        const s = &a.d.strokes.items[i];
        if (!a.d.layerEditable(s.layer)) continue;
        const so = a.pg().strokeOrigin(&a.d, s);
        const cx = so[0] + s.bounds.x + s.bounds.w / 2;
        const cy = so[1] + s.bounds.y + s.bounds.h / 2;
        if (cx >= o[0] + x0 - 4 and cx <= o[0] + x1 + 4 and cy >= o[1] + y0 - 4 and cy <= o[1] + y1 + 4) {
            a.d.deleteStroke(i) catch {};
            hit = true;
        }
    }
    a.d.commit(a.sel);
    if (hit) a.changed();
    return hit;
}

/// The palette's "tidy": the newest pen stroke becomes its shape (one undo step).
pub fn tidyLastStroke(a: *App) void {
    var i: usize = a.d.strokes.items.len;
    while (i > 0) {
        i -= 1;
        const s = a.d.strokes.items[i];
        if (s.tool != .pen) continue;
        var sh = shapes.recognize(a.gpa, s.points) orelse return;
        const o = a.pg().strokeOrigin(&a.d, &a.d.strokes.items[i]);
        a.snapConnector(&sh, o, s.id);
        var pr: f32 = 0;
        for (s.points) |p| pr += p.p;
        pr /= @floatFromInt(s.points.len);
        shapes.trace(a.gpa, sh, pr, s.width, &a.shape_pts) catch return;
        a.d.begin(a.sel, .other);
        a.d.deleteStroke(i) catch return;
        a.d.addStroke(.{ .id = sys.newId(), .block = s.block, .x = s.x, .y = s.y, .tool = s.tool, .color = s.color, .width = s.width, .points = a.shape_pts.items, .layer = s.layer }) catch {};
        a.d.commit(a.sel);
        a.changed();
        return;
    }
}

pub fn finishInk(a: *App) void {
    const n_before = a.builder.points.items.len;
    a.builder.finish();
    // a ruled line ends where the ruler put it, not at the raw last point
    if (a.ink_ruled and a.builder.points.items.len > n_before) a.builder.points.items.len = n_before;
    a.tw.stroke_ms = @intCast(std.math.clamp(sys.nowMs() - a.ink_started, 0, 600_000));
    var snapped: ?shapes.Shape = null;
    if (a.ink_shape) |*sh| {
        // a snapped connector meets the shapes it touches
        if (sh.kind == .line or sh.kind == .arrow) {
            a.snapConnector(sh, a.builder.origin, 0);
            shapes.trace(a.gpa, sh.*, a.builder.points.items[0].p, a.builder.width, &a.shape_pts) catch {};
            a.builder.points.clearRetainingCapacity();
            a.builder.points.appendSlice(a.gpa, a.shape_pts.items) catch {};
        }
        snapped = sh.*;
        a.ink_shape = null;
    } else if (a.cfg.gestures and !a.ink_ruled and (a.scribbleErase() or a.strikeText())) {
        a.builder.points.clearRetainingCapacity();
        return;
    }
    const pts = a.builder.points.items;
    if (pts.len == 0) return;
    // pin the stroke to the block at its top edge
    var miny: f32 = std.math.inf(f32);
    for (pts) |p| miny = @min(miny, p.y);
    const o = a.builder.origin;
    const bi = a.pg().blockAt(o[1] + miny);
    const b = &a.d.blocks.items[bi];
    const top = a.pg().tops.items[bi];
    if (a.d.active_layer < a.d.layers.items.len) a.d.layers.items[a.d.active_layer].visible = true;
    a.d.begin(a.sel, .other);
    const new_id = sys.newId();
    a.shape_edit = if (snapped) |sh| .{ .id = new_id, .shape = sh, .pressure = if (pts.len > 0) pts[0].p else 0.5, .width = a.builder.width, .until = sys.nowMs() + 8000 } else null;
    a.d.addStroke(.{
        .id = new_id,
        .block = b.id,
        .x = o[0],
        .y = o[1] - top,
        .tool = a.builder.tool,
        .color = if (a.builder.tool == .marker) a.marker_color else a.color,
        .width = a.builder.width,
        .points = pts,
        .t0 = a.ink_started_wall,
        .ms = a.tw.stroke_ms,
        .dash = if (a.builder.tool == .marker) 0 else a.dash,
        .layer = a.d.active_layer,
    }) catch {};
    a.d.commit(a.sel);
    if (snapped == null and a.builder.tool != .marker) a.noteRecentInk(new_id) else a.recent_ink.clearRetainingCapacity();
    if (a.shape_edit) |*se| se.ver = a.d.version;
    a.changed();
}

pub fn addRawStrokePub(a: *App, screen: []const f32) void {
    if (screen.len < 2) return;
    const o = a.toPage(screen[0], screen[1]);
    const n = screen.len / 2;
    const pts = a.gpa.alloc(doc.Point, n) catch return;
    defer a.gpa.free(pts);
    var miny: f32 = std.math.inf(f32);
    for (0..n) |k| {
        const p = a.toPage(screen[2 * k], screen[2 * k + 1]);
        pts[k] = .{ .x = p[0] - o[0], .y = p[1] - o[1], .p = 0.6 };
        miny = @min(miny, pts[k].y);
    }
    const bi = a.pg().blockAt(o[1] + miny);
    const top = a.pg().tops.items[bi];
    a.d.begin(a.sel, .other);
    const rid = sys.newId();
    a.d.addStroke(.{ .id = rid, .block = a.d.blocks.items[bi].id, .x = o[0], .y = o[1] - top, .tool = .pen, .color = .ink, .width = 2.2, .points = pts, .layer = a.d.active_layer }) catch {};
    a.noteRecentInk(rid);
    a.d.commit(a.sel);
    a.changed();
}

/// Benchmarks: the eraser's search at a page point, erasing nothing.
pub fn benchErase(a: *App, px: f32, py: f32) void {
    std.mem.doNotOptimizeAway(a.strokeAtPage(px, py));
}

pub fn eraseAt(a: *App, x: f32, y: f32) void {
    const p = a.toPage(x, y);
    const rad = a.u(7);
    // highest index first: a deletion leaves the lower indices valid
    const near = a.inkGrid().near(p[0], p[1]);
    var k: usize = near.len;
    while (k > 0) {
        k -= 1;
        const i = near[k];
        if (i >= a.d.strokes.items.len) continue;
        const s = &a.d.strokes.items[i];
        const o = a.pg().strokeOrigin(&a.d, s);
        const lx = p[0] - o[0];
        const ly = p[1] - o[1];
        if (lx < s.bounds.x - rad or ly < s.bounds.y - rad or lx > s.bounds.x + s.bounds.w + rad or ly > s.bounds.y + s.bounds.h + rad) continue;
        const reach = ink.reach(s.tool, s.width);
        if (!ink.hits(s.points, reach, lx, ly, rad)) continue;
        if (a.erase_whole) {
            a.d.deleteStroke(i) catch {};
            a.erased = true;
            continue;
        }
        a.cutStroke(i, lx, ly, rad + ink.nibRadius(s.tool, s.width) * 0.5);
    }
    a.needs_frame = true;
}

/// Replaces stroke `i` with the pieces left after erasing a disc (stroke-relative).
pub fn cutStroke(a: *App, i: usize, lx: f32, ly: f32, r: f32) void {
    var dense: std.ArrayList(doc.Point) = .empty;
    defer dense.deinit(a.gpa);
    var runs: std.ArrayList([2]usize) = .empty;
    defer runs.deinit(a.gpa);
    const s = a.d.strokes.items[i];
    if (!(ink.cut(a.gpa, s.points, lx, ly, r, &dense, &runs) catch false)) return;
    const keep: doc.SavedStroke = .{ .id = 0, .block = s.block, .x = s.x, .y = s.y, .tool = s.tool, .color = s.color, .width = s.width, .points = &.{}, .layer = s.layer };
    a.d.deleteStroke(i) catch return;
    a.erased = true;
    for (runs.items) |piece_run| {
        // crumbs shorter than a few pixels go with the cut
        if (piece_run[1] - piece_run[0] < 3) continue;
        var piece = keep;
        piece.id = sys.newId();
        piece.points = dense.items[piece_run[0]..piece_run[1]];
        a.d.addStroke(piece) catch {};
    }
    a.needs_frame = true;
}

/// Alt+press on a number in the text starts scrubbing it (one undo step for the drag).
pub fn startScrub(a: *App, px: f32, py: f32) bool {
    const pos = a.pg().hit(&a.d, px, py);
    const b = a.blk(pos.block);
    if (b.attrs.kind == .image or b.attrs.kind == .table) return false;
    const n = calc.numberAt(b.text.items, pos.off) orelse return false;
    a.scrub = .{ .block = pos.block, .start = @intCast(n.start), .end = @intCast(n.end), .decimals = n.decimals, .value = n.value, .x0 = a.mx };
    a.d.begin(a.sel, .other);
    a.drag = .scrub;
    a.sel = doc.Sel.caret(.{ .block = pos.block, .off = @intCast(n.end) });
    return true;
}

/// Sideways: one step per 6 points (the number's last decimal; whole numbers by 1),
/// a tenth of that with Shift held.
pub fn scrubMove(a: *App, x: f32) void {
    const sc = &a.scrub;
    if (sc.block >= a.d.blocks.items.len) return;
    var step = std.math.pow(f64, 10, -@as(f64, @floatFromInt(sc.decimals)));
    var dec = sc.decimals;
    if (a.held.shift and dec < 6) {
        step /= 10;
        dec += 1;
    }
    const steps = @round((x - sc.x0) / a.u(6));
    const v = sc.value + steps * step;
    var buf: [48]u8 = undefined;
    const txt = switch (dec) {
        0 => std.fmt.bufPrint(&buf, "{d:.0}", .{v}),
        1 => std.fmt.bufPrint(&buf, "{d:.1}", .{v}),
        2 => std.fmt.bufPrint(&buf, "{d:.2}", .{v}),
        3 => std.fmt.bufPrint(&buf, "{d:.3}", .{v}),
        4 => std.fmt.bufPrint(&buf, "{d:.4}", .{v}),
        5 => std.fmt.bufPrint(&buf, "{d:.5}", .{v}),
        else => std.fmt.bufPrint(&buf, "{d:.6}", .{v}),
    } catch return;
    const old = a.blk(sc.block).text.items[sc.start..sc.end];
    if (std.mem.eql(u8, old, txt)) return;
    a.d.replace(sc.block, sc.start, sc.end - sc.start, txt, 0) catch return;
    sc.end = sc.start + @as(u32, @intCast(txt.len));
    a.sel = doc.Sel.caret(.{ .block = sc.block, .off = sc.end });
    a.needs_frame = true;
}

pub fn endDrag(a: *App) void {
    if (a.drag != .note) a.note_press = null;
    switch (a.drag) {
        .scrub => {
            a.d.commit(a.sel);
            a.changed();
        },
        .ink => a.finishInk(),
        .erase => {
            a.d.commit(a.sel);
            if (a.erased) a.changed();
            a.erased = false;
        },
        .lasso => a.finishLasso(),
        .move_ink => a.finishMoveInk(),
        .xform_ink => a.xformEnd(),
        .move_box, .resize_box => a.boxEndDrag(),
        .space => {
            a.drag = .none;
            if (a.axes_from) |af| {
                a.axes_from = null;
                return a.addAxes(af, a.toPage(a.mx, a.my));
            }
            return a.insertSpace(a.space_y0, a.space_dy);
        },
        .note => {
            a.drag = .none;
            return a.dropNote();
        },
        .laser => a.laser_last = sys.nowMs(),
        .shape_vertex => a.endShapeEdit(),
        .dg_node => {
            a.drag = .none;
            return a.diagramRelease();
        },
        else => {},
    }
    a.drag = .none;
}

pub fn scrollBy(a: *App, dx: f32, dy: f32, smooth: bool) void {
    a.needs_frame = true;
    if (a.panel != .none) {
        a.panel_scroll = std.math.clamp(a.panel_scroll + dy, 0, a.panel_max);
        return;
    }
    if (a.overRef(a.mx, a.my)) return a.refScroll(dx, dy);
    if (a.mx < a.sidebarW()) {
        a.list_scroll += dy;
        return;
    }
    if (a.side) |s| if (a.mx >= a.sideRect().x) {
        s.scroll = std.math.clamp(s.scroll + dy, 0, a.sideMax(s));
        return;
    };
    if (a.graph_on) return a.graphZoom(a.mx, a.my, @exp(-dy * 0.0025));
    if (a.held.ctrl) return a.setZoom(a.zoom * @exp(-dy * 0.004), a.mx, a.my);
    var ddx = dx;
    var ddy = dy;
    if (a.held.shift and ddx == 0) {
        ddx = dy;
        ddy = 0;
    }
    const xr = a.scrollRangeX();
    a.scroll_x_target = std.math.clamp(a.scroll_x_target + ddx, xr[0], xr[1]);
    a.scroll_target = std.math.clamp(a.scroll_target + ddy, a.minScroll(), a.maxScroll());
    a.bar_until = sys.nowMs() + 900;
    if (!smooth) {
        a.scroll = a.scroll_target;
        a.scroll_x = a.scroll_x_target;
    }
}

/// (x, y) is on something that lies over the page, so a pen there presses it and draws nothing.
pub fn overCard(a: *App, x: f32, y: f32) bool {
    if (a.panel != .none or a.quick != null or a.menu != null) return true;
    if (a.graph_on) return false;
    if (a.overRef(x, y)) return true;
    if (a.wheel.open and a.wheelRect().contains(x, y)) return true;
    return a.brush_card and a.brushCardRect().contains(x, y);
}

/// Pen and eraser from a tablet. A pen always writes, whatever tool is chosen; the eraser
/// end always erases (Apple Pencil behaviour).
pub fn penDown(a: *App, kind: PenKind, x: f32, y: f32, pressure: f32) void {
    // the palm that came down before the pen
    if (a.touch.n > 0) a.touchCancel();
    a.holdSheet(x, y);
    a.mx = x;
    a.my = y;
    if (a.rewind != null or a.ctx != null or a.overCard(x, y)) return a.button(.left, true, .{});
    if (kind == .pen) if (a.lassoBarRect()) |rc| if (rc.contains(x, y)) return a.button(.left, true, .{});
    if (x < a.sidebarW() or (a.side != null and x >= a.sideRect().x) or a.paletteRect().contains(x, y) or y < a.headerH()) {
        a.button(.left, true, .{});
        return;
    }
    if (a.ring != null) return a.ringPress(x, y);
    if (a.laser and kind == .pen and !a.pen_btn1) return a.button(.left, true, .{});
    if (kind == .pen and !a.pen_btn1) {
        const ap = a.toPage(x, y);
        if (a.axes_armed) {
            a.axes_armed = false;
            a.axes_from = ap;
            a.drag = .space;
            a.space_y0 = ap[1];
            a.space_dy = 0;
            a.needs_frame = true;
            return;
        }
        if (a.space_armed) {
            a.space_armed = false;
            a.drag = .space;
            a.space_y0 = ap[1];
            a.space_dy = 0;
            a.needs_frame = true;
            return;
        }
    }
    if (kind == .pen and (a.tool == .pen or a.tool == .marker)) {
        const hp = a.toPage(x, y);
        if (a.shapeHandleAt(hp[0], hp[1])) |vi| return a.startShapeEdit(vi);
    }
    const p = a.toPage(x, y);
    switch (if (a.pen_btn1 or (a.held.alt and a.tool != .lasso)) .eraser else kind) {
        .eraser => {
            a.d.begin(a.sel, .other);
            a.drag = .erase;
            a.eraseAt(x, y);
        },
        .pen => if (a.tool == .lasso) a.lassoPress(p[0], p[1]) else a.startInk(p[0], p[1], pressure, a.inkTool()),
    }
    a.needs_frame = true;
}

pub fn penMove(a: *App, x: f32, y: f32, pressure: f32) void {
    if (a.rewind != null or a.wheel.drag != .none or a.layer_drag != null or a.refDragging()) return a.pointerMove(x, y);
    a.mx = x;
    a.my = y;
    a.needs_frame = true;
    switch (a.drag) {
        .ink => {
            const p = a.toPage(x, y);
            a.inkMove(p[0], p[1], pressure);
        },
        .erase => a.eraseAt(x, y),
        .select, .lasso, .move_ink, .space, .note, .xform_ink, .laser, .shape_vertex => a.pointerMove(x, y),
        else => {},
    }
}

pub fn penUp(a: *App) void {
    if (a.rewind != null or a.wheel.drag != .none or a.layer_drag != null or a.refDragging()) return a.button(.left, false, .{});
    a.endDrag();
    a.sheet_lock = null;
    a.needs_frame = true;
}

/// The pen moves above the tablet without touching it.
pub fn penHover(a: *App, x: f32, y: f32) void {
    a.pen_near = true;
    if (a.pen_pan) |*pp| {
        // the upper button held: the page follows the pen, like paper slid under it
        const dy = y - pp.last_y;
        pp.last_y = y;
        pp.travel += @abs(dy);
        a.scrollBy(0, -dy, false);
        a.mx = x;
        a.my = y;
        a.needs_frame = true;
        return;
    }
    a.pointerMove(x, y);
    a.needs_frame = true;
}

pub fn penLeave(a: *App) void {
    a.pen_near = false;
    a.pen_btn1 = false;
    a.pen_pan = null;
    a.needs_frame = true;
}

/// A barrel button: 1 is the lower (erase while held), 2 the upper (drag to move the
/// page, press and release in place for the tool ring).
pub fn penButton(a: *App, which_in: u8, down: bool) void {
    a.needs_frame = true;
    const which: u8 = if (a.cfg.swap_buttons) (if (which_in == 1) 2 else 1) else which_in;
    switch (which) {
        1 => a.pen_btn1 = down,
        else => if (down) {
            a.pen_pan = .{ .last_y = a.my, .travel = 0 };
        } else if (a.pen_pan) |pp| {
            a.pen_pan = null;
            if (pp.travel < 6) a.ring = if (a.ring == null) .{ a.mx, a.my } else null;
        },
    }
}

pub fn toggleEraser(a: *App) void {
    a.erase_whole = !a.erase_whole;
    a.cfg.erase_whole = a.erase_whole;
    a.cfg.save();
    a.needs_frame = true;
}
