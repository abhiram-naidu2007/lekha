const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const font = app.font;
const ink = app.ink;
const page_mod = app.page_mod;
const spell_mod = app.spell_mod;
const Color = app.Color;
const Rect = app.Rect;
const Quick = app.Quick;
const Back = app.Back;
const formatDate = app.formatDate;
const init = App.init;
const deinit = App.deinit;
const u = App.u;
const pageScale = App.pageScale;
const canvasRect = App.canvasRect;
const drawSide = App.drawSide;
const drawLinkPeek = App.drawLinkPeek;
const headerH = App.headerH;
const columnW = App.columnW;
const pageOrigin = App.pageOrigin;
const openChart = App.openChart;
const drawTabletExit = App.drawTabletExit;
const drawContext = App.drawContext;
const prefetchPages = App.prefetchPages;
const drawToast = App.drawToast;
const drawFmtBar = App.drawFmtBar;
const pg = App.pg;
const drawScrollbar = App.drawScrollbar;
const maxScroll = App.maxScroll;
const title = App.title;
const caretOn = App.caretOn;
const drawGraph = App.drawGraph;
const toggleRect = App.toggleRect;
const newRect = App.newRect;
const hover = App.hover;
const icon = App.icon;
const drawSidebar = App.drawSidebar;
const noteTitle = App.noteTitle;
const run = App.run;
const drawQuick = App.drawQuick;
const drawPalette = App.drawPalette;
const drawShapeHandles = App.drawShapeHandles;
const drawBrushCard = App.drawBrushCard;
const headBtnRect = App.headBtnRect;
const drawHeadButtons = App.drawHeadButtons;
const drawTips = App.drawTips;
const slashSync = App.slashSync;
const drawMenu = App.drawMenu;
const drawEmptyHint = App.drawEmptyHint;
const drawPanel = App.drawPanel;
const drawRewindBar = App.drawRewindBar;
const drawRewindStroke = App.drawRewindStroke;
const drawNibPreview = App.drawNibPreview;
const drawRing = App.drawRing;
const drawNoteDrag = App.drawNoteDrag;
const drawLaser = App.drawLaser;
const drawSpace = App.drawSpace;
const drawFoldMarks = App.drawFoldMarks;
const drawChip = App.drawChip;
const drawLasso = App.drawLasso;
const drawFindHits = App.drawFindHits;
const drawFindBar = App.drawFindBar;
const blk = App.blk;

// ------------------------------------------------------------ drawing

pub fn text(a: *App, s: []const u8, x: f32, baseline: f32, file: u32, size: f32, col: Color, max_w: ?f32) f32 {
    a.line.set(a.fonts, s, file, size);
    var glyphs = a.line.glyphs.items;
    if (max_w) |mw| if (a.line.width > mw) {
        glyphs = glyphs[0..a.line.fit(mw - size * 0.8)];
        a.fonts.draw(a.r, glyphs, x, baseline, col);
        var dots: font.Line = .{};
        defer dots.deinit(a.gpa);
        dots.set(a.fonts, "…", file, size);
        const end = if (glyphs.len > 0) glyphs[glyphs.len - 1].x + glyphs[glyphs.len - 1].adv else 0;
        a.fonts.draw(a.r, dots.glyphs.items, x + end, baseline, col);
        return mw;
    };
    a.fonts.draw(a.r, glyphs, x, baseline, col);
    return a.line.width;
}

pub fn dropLabelCache(a: *App) void {
    var it = a.label_cache.valueIterator();
    while (it.next()) |l| l.deinit(a.gpa);
    a.label_cache.clearRetainingCapacity();
}

pub fn cachedLine(a: *App, s: []const u8, file: u32, size: f32) ?*const font.Line {
    var h = std.hash.Wyhash.init(a.fonts.generation);
    h.update(s);
    h.update(std.mem.asBytes(&file));
    h.update(std.mem.asBytes(&size));
    const lk = h.final();
    if (a.label_cache.getPtr(lk)) |l| return l;
    if (a.label_cache.count() >= 8192) a.dropLabelCache();
    const gop = a.label_cache.getOrPut(a.gpa, lk) catch return null;
    gop.value_ptr.* = .{};
    gop.value_ptr.set(a.fonts, s, file, size);
    return gop.value_ptr;
}

pub fn textW(a: *App, s: []const u8, file: u32, size: f32) f32 {
    a.line.set(a.fonts, s, file, size);
    return a.line.width;
}

/// Lays out and draws one frame into the current GL target.
pub fn frame(a: *App, w: f32, h: f32, scale: f32) void {
    a.width = w;
    a.height = h;
    a.scale = scale;
    a.needs_frame = false;
    a.anim = false;
    a.touchTick();
    const r = a.r;
    r.begin(@intFromFloat(w), @intFromFloat(h));

    a.page.vault = &a.vault;
    a.page.open_chart = a.openChart();
    a.page.caret_id = if (a.rewind == null and a.sel.head.block < a.d.blocks.items.len) a.d.blocks.items[a.sel.head.block].id else 0;
    a.page.active_box = a.active_box;
    a.page.box_caret = a.box_caret;
    a.page.paged = a.cfg.canvas == .pages;
    a.page.sync(&a.eng, &a.d, a.columnW(), a.pageScale());
    a.page.extra_h = a.backHeight();
    a.settleRead();
    // smooth scrolling toward the target
    a.scroll_target = std.math.clamp(a.scroll_target, a.minScroll(), a.maxScroll());
    if (@abs(a.scroll_target - a.scroll) > 0.5) {
        a.scroll += (a.scroll_target - a.scroll) * 0.35;
        a.anim = true;
    } else a.scroll = a.scroll_target;
    const xr = a.scrollRangeX();
    a.scroll_x_target = std.math.clamp(a.scroll_x_target, xr[0], xr[1]);
    if (@abs(a.scroll_x_target - a.scroll_x) > 0.5) {
        a.scroll_x += (a.scroll_x_target - a.scroll_x) * 0.35;
        a.anim = true;
    } else a.scroll_x = a.scroll_x_target;

    // pages in view first, then the ones around them
    if (a.graph_on) a.drawGraph() else {
        a.drawCanvas();
        a.prefetchPages();
    }
    a.drawSide();
    if (a.sidebar) a.drawSidebar();
    a.drawRef();
    if (a.rewind != null and !a.graph_on) {
        a.drawRewindBar();
    } else if (!a.graph_on) {
        a.drawNibPreview();
        if (!a.tablet and !(a.read.on and a.tool == .text)) a.drawPalette();
        a.drawSizeSlider();
        if (a.brush_card and !a.tablet) a.drawBrushCard();
        if (!a.tablet and !a.paletteText()) a.drawWheel();
        if (a.ring != null) a.drawRing();
    }
    if (a.tablet) a.drawTabletExit() else if (!a.capture) a.drawHeadButtons();
    if (!a.graph_on and a.rewind == null) a.drawRead();
    a.drawAudio();
    if (!a.graph_on and a.find != null) a.drawFindBar();
    a.slashSync();
    if (a.menu != null) a.drawMenu();
    if (a.quick != null) a.drawQuick();
    if (a.panel != .none) a.drawPanel();
    a.drawFmtBar();
    a.drawLinkPeek();
    a.drawContext();
    a.drawChip();
    a.drawNoteDrag();
    a.drawToast();
    a.drawTips();

    a.fonts.upload(r);
    r.flush(a.th.bg);
    a.imgs.endFrame();
}

fn drawPaperLines(a: *App, ox: f32, oy: f32, x0: f32, x1: f32, y0: f32, y1: f32, clip_top: f32, clip_h: f32) void {
    if (a.cfg.paper == .plain or x1 <= x0 or y1 <= y0) return;
    const r = a.r;
    const gap = a.u(26);
    const col = a.th.surface1.alpha(if (a.th.paper) 0.9 else 0.55);
    var py = @ceil(y0 / gap) * gap;
    while (py < y1) : (py += gap) {
        const y = @round(oy + py);
        switch (a.cfg.paper) {
            .lines => r.rect(x0, y, x1 - x0, 1, col, 0),
            .grid => r.rect(x0, y, x1 - x0, 1, col.alpha(0.6), 0),
            .dots => {
                var x = ox + @ceil((x0 - ox) / gap) * gap;
                while (x < x1) : (x += gap) r.rect(@round(x) - 1, y - 1, 2.2, 2.2, col.alpha(1.4), 1.1);
            },
            .plain, .iso_dots, .iso_grid => {},
        }
    }
    if (a.cfg.paper == .iso_dots or a.cfg.paper == .iso_grid) {
        const w = gap * 0.8660254;
        var k: i32 = @intFromFloat(@floor((x0 - ox) / w));
        const k1: i32 = @intFromFloat(@ceil((x1 - ox) / w));
        if (a.cfg.paper == .iso_dots) {
            while (k <= k1) : (k += 1) {
                const x = ox + @as(f32, @floatFromInt(k)) * w;
                const off: f32 = if (@mod(k, 2) == 0) 0 else gap / 2;
                var yy = @floor(y0 / gap) * gap + off;
                while (yy < y1) : (yy += gap) r.rect(@round(x) - 1, @round(oy + yy) - 1, 2.2, 2.2, col.alpha(1.4), 1.1);
            }
        } else {
            a.gverts.clearRetainingCapacity();
            while (k <= k1) : (k += 1) {
                const x = ox + @as(f32, @floatFromInt(k)) * w;
                a.gverts.appendSlice(a.gpa, &.{ .{ x, clip_top }, .{ x, clip_top + clip_h } }) catch return;
            }
            const t30: f32 = 0.57735027;
            const span = (x1 - x0) * t30;
            for ([_]f32{ 1, -1 }) |sg| {
                var n = @floor((y0 - span) / gap) * gap;
                while (n < y1 + span) : (n += gap) {
                    const ya = oy + n + sg * (x0 - ox) * t30;
                    const yb = oy + n + sg * (x1 - ox) * t30;
                    a.gverts.appendSlice(a.gpa, &.{ .{ x0, ya }, .{ x1, yb } }) catch return;
                }
            }
            r.streamLines(a.gverts.items, col.alpha(0.6));
        }
    }
    if (a.cfg.paper == .grid) {
        var x = ox + @ceil((x0 - ox) / gap) * gap;
        while (x < x1) : (x += gap) r.rect(@round(x), clip_top, 1, clip_h, col.alpha(0.6), 0);
    }
}

pub fn drawPaper(a: *App, v: page_mod.Page.View) void {
    if (a.graph_on) return;
    if (a.cfg.canvas == .pages) {
        const r = a.r;
        const th = &a.th;
        r.clip(v.clip);
        defer r.clip(null);
        r.rect(v.clip.x, v.clip.y, v.clip.w, v.clip.h, th.bg.mix(th.crust, if (th.paper) 0.08 else 0.35), 0);
        const pad_x = a.u(36);
        const f = a.fonts.fileForWeight(.sans, .regular);
        const sz = a.u(10);
        for (a.page.sheets.items, 0..) |sh, si| {
            if (sh.y + sh.h < v.y0 or sh.y > v.y1) continue;
            const sr: Rect = .{ .x = v.ox - pad_x, .y = v.oy + sh.y, .w = a.page.width + 2 * pad_x, .h = sh.h };
            r.shadow(sr, th.crust.alpha(if (th.paper) 0.16 else 0.45), a.u(4), a.u(10));
            r.border(sr, th.bg, th.surface1.alpha(0.9), 1, a.u(4));
            const sx0 = @max(v.clip.x, sr.x + a.u(12));
            const sx1 = @min(v.clip.x + v.clip.w, sr.x + sr.w - a.u(12));
            const sy0 = @max(v.y0, sh.y + a.u(12));
            const sy1 = @min(v.y1, sh.y + sh.h - a.u(12));
            const cy0 = @max(v.clip.y, sr.y);
            const cy1 = @min(v.clip.y + v.clip.h, sr.y + sr.h);
            drawPaperLines(a, v.ox, v.oy, sx0, sx1, sy0, sy1, cy0, @max(0, cy1 - cy0));
            var pb: [16]u8 = undefined;
            const num = std.fmt.bufPrint(&pb, "{d}", .{si + 1}) catch "";
            const nw = a.textW(num, f, sz);
            _ = a.text(num, sr.x + sr.w - nw - a.u(14), sr.y + sr.h - a.u(12), f, sz, th.dim.alpha(0.7), null);
        }
        return;
    }
    if (a.cfg.paper == .plain) return;
    const x0 = if (a.cfg.canvas == .infinite) v.clip.x else @max(v.clip.x, v.ox - a.u(40));
    const x1 = if (a.cfg.canvas == .infinite) v.clip.x + v.clip.w else @min(v.clip.x + v.clip.w, v.ox + a.page.width + a.u(40));
    drawPaperLines(a, v.ox, v.oy, x0, x1, v.y0, v.y1, v.clip.y, v.clip.h);
}

pub fn drawCanvas(a: *App) void {
    const cv = a.canvasRect();
    const th = &a.th;
    const o = a.pageOrigin();
    const top = cv.y + a.headerH();
    const view: page_mod.Page.View = .{
        .ox = o[0],
        .oy = o[1],
        .y0 = top - o[1],
        .y1 = cv.y + cv.h - o[1],
        .clip = .{ .x = cv.x, .y = top, .w = cv.w, .h = cv.h - top },
        .mouse = .{ a.mx, a.my },
    };
    a.imgs.look = .{
        .tint = if (a.cfg.pdf_theme) .{ .paper = th.bg.pack()[0..3].*, .text = th.fg.pack()[0..3].* } else null,
        .lcd = a.cfg.sharp_text,
    };
    if (a.spread()) {
        a.drawSpread(view);
    } else {
        a.drawPageView(view);
        a.drawBacklinks(view);
    }
    a.drawEmptyHint();
    a.drawScrollbar();
    a.drawHScrollbar();
    drawHeader(a, cv, top);
}

/// The page as `view` shows it, with the marks that lie on it.
pub fn drawPageView(a: *App, view: page_mod.Page.View) void {
    const r = a.r;
    const th = &a.th;
    const o = [2]f32{ view.ox, view.oy };
    a.drawPaper(view);
    a.drawFindHits(view);
    a.page.draw(r, a.fonts, &a.d, th, view, a.sel, a.caretOn() and a.rewind == null);
    a.drawPdfSel(view);
    if (a.rewind != null) a.drawRewindStroke(view);
    a.drawLasso(o);
    a.drawShapeHandles(o);
    a.drawFoldMarks(o);
    a.drawSpace(o);
    a.drawLaser(o);
    if (a.tool == .text and a.d.blocks.items[a.sel.head.block].attrs.kind == .image) {
        const rc = a.pg().imageRect(&a.d, a.sel.head.block);
        const k = a.u(2.5);
        r.clip(view.clip);
        r.border(.{ .x = o[0] + rc.x - k, .y = o[1] + rc.y - k, .w = rc.w + 2 * k, .h = rc.h + 2 * k }, th.bg.alpha(0), th.ink(.accent), a.u(2), a.u(10));
        r.clip(null);
    }

    // the stroke being drawn right now
    if (a.builder.active and a.builder.points.items.len > 0) {
        r.clip(view.clip);
        ink.mesh(a.gpa, a.builder.points.items, a.builder.width, a.builder.tool, &a.page.verts) catch {};
        const p = a.builder.origin;
        const bt = a.builder.tool;
        const paper = a.page.paperAt(&a.d, p[1] + a.builder.points.items[0].y);
        r.streamMesh(a.page.verts.items, o[0] + p[0], o[1] + p[1], 1, page_mod.paperInk(th, if (bt == .marker) a.marker_color else a.color, bt, paper), page_mod.inkFill(bt));
        r.clip(null);
    }

    a.drawSpelling(view);
}

/// The line above the page: folder, date, tabs.
fn drawHeader(a: *App, cv: Rect, top: f32) void {
    const r = a.r;
    const th = &a.th;
    const hh = @round(a.u(34));
    if (a.scroll > 1) r.rect(cv.x, top - 1, cv.w, 1, th.surface1.alpha(0.6), 0);
    if (a.note != null and !a.tablet) {
        const i = a.note.?;
        var buf: [64]u8 = undefined;
        const date_base = if (a.capture) "Quick note · Ctrl Enter or Esc files it" else formatDate(&buf, a.st.notes.items[i].modified, true);
        var pbuf: [96]u8 = undefined;
        const date = if (!a.capture and a.cfg.canvas == .pages and a.page.sheets.items.len > 1) blk_pg: {
            const probe = a.pageY(a.scroll + a.viewH() * 0.35);
            var cur_pg: usize = 1;
            for (a.page.sheets.items, 0..) |sh, si| {
                if (probe >= sh.y) cur_pg = si + 1;
            }
            break :blk_pg std.fmt.bufPrint(&pbuf, "{s}  ·  Page {d}/{d}", .{ date_base, cur_pg, a.page.sheets.items.len }) catch date_base;
        } else if (!a.capture and a.d.layers.items.len > 1) blk_ly: {
            break :blk_ly std.fmt.bufPrint(&pbuf, "{s}  ·  {s}", .{ date_base, a.d.layerName(a.d.active_layer) }) catch date_base;
        } else if (!a.capture) blk_wc: {
            if (a.wc_ver != a.d.version or a.wc_note != a.note) {
                var wc: usize = 0;
                for (a.d.blocks.items) |b| {
                    var in_w = false;
                    for (b.text.items) |ch| {
                        const ws = ch == ' ' or ch == '\n' or ch == '\t';
                        if (!ws and !in_w) wc += 1;
                        in_w = !ws;
                    }
                }
                a.wc_cached = wc;
                a.wc_ver = a.d.version;
                a.wc_note = a.note;
            }
            break :blk_wc std.fmt.bufPrint(&pbuf, "{s}  ·  {d}w", .{ date_base, a.wc_cached }) catch date_base;
        } else date_base;
        const f = a.fonts.fileForWeight(.sans, .regular);
        const sz = a.u(10.5);
        const tw = a.textW(date, f, sz);
        const dx = cv.x + (cv.w - tw) / 2;
        if (a.capture or dx + tw + a.u(10) < a.dailyPillRect().x) _ = a.text(date, dx, cv.y + hh * 0.5 + sz * 0.36, f, sz, th.dim, null);
    }
    if (a.tablet or a.capture) return;
    // header buttons: sidebar toggle (left), new note (right)
    a.icon(.sidebar, cv.x + a.u(10), cv.y + (hh - a.u(22)) / 2, a.u(22), th.subtext, a.hover(a.toggleRect()));
    if (a.note) |ni| {
        const meta = a.st.notes.items[ni];
        const f_bc = a.fonts.fileForWeight(.sans, .regular);
        const sz_bc = a.u(10.5);
        var bbuf: [128]u8 = undefined;
        const folder_lbl = if (meta.folder.len > 0) meta.folder else "All Notes";
        const title_lbl = if (meta.title.len > 0) meta.title else "New Note";
        const bc = if (a.noteLocked(ni))
            std.fmt.bufPrint(&bbuf, "{s}  ›  {s}  ·  Locked", .{ folder_lbl, title_lbl }) catch ""
        else
            std.fmt.bufPrint(&bbuf, "{s}  ›  {s}", .{ folder_lbl, title_lbl }) catch "";
        const bx = cv.x + a.u(40);
        const max_bw = @max(0, a.dailyPillRect().x - bx - a.u(12));
        if (max_bw > a.u(40)) _ = a.text(bc, bx, cv.y + hh * 0.5 + sz_bc * 0.36, f_bc, sz_bc, th.dim, max_bw);
    }
    a.icon(.compose, cv.x + cv.w - a.u(32), cv.y + (hh - a.u(22)) / 2, a.u(22), th.subtext, a.hover(a.newRect()));
}

pub fn backRowH(a: *const App) f32 {
    return @round(a.u(44));
}

/// Height of the backlinks area under the note (0 when nothing links here).
pub fn backHeight(a: *const App) f32 {
    const nb = a.backlinks.items.len;
    const nm = a.mentions.items.len;
    if (nb + nm == 0) return 0;
    var h = a.u(48);
    if (nb > 0) h += a.u(30) + @as(f32, @floatFromInt(nb)) * a.backRowH();
    if (nm > 0) h += a.u(30) + @as(f32, @floatFromInt(nm)) * a.backRowH();
    return h;
}

/// Notes that link here, then notes that name this one without linking: click to go.
pub fn spellReady(a: *App) ?*spell_mod.Speller {
    if (!a.cfg.spell or !a.speller_ready) return null;
    if (a.speller.h == null) return null;
    return &a.speller;
}

pub fn wordAt(a: *App, bi: u32, off: u32) ?[2]u32 {
    const b = a.blk(bi);
    const t = b.text.items;
    if (off > t.len) return null;
    var s = off;
    while (s > 0 and spell_mod.isWordByte(t[s - 1])) s -= 1;
    var e = off;
    while (e < t.len and spell_mod.isWordByte(t[e])) e += 1;
    while (s < e and t[s] == '\'') s += 1;
    while (e > s and t[e - 1] == '\'') e -= 1;
    if (e <= s) return null;
    return .{ s, e };
}

pub fn checkable(a: *App, bi: u32, s: u32, e: u32) bool {
    const b = a.blk(bi);
    const t = b.text.items;
    const skip_mask = font.Style.bits(.{ .code = true, .link = true });
    for (b.styles.items[s..e]) |st| if (st & skip_mask != 0) return false;
    if (s > 0 and (t[s - 1] == '#' or t[s - 1] == '@' or t[s - 1] == '/' or t[s - 1] == '.' or t[s - 1] == '_')) return false;
    if (e < t.len and (t[e] == '/' or t[e] == '_' or (t[e] == '.' and e + 1 < t.len and std.ascii.isAlphanumeric(t[e + 1])))) return false;
    var upper: u32 = 0;
    for (t[s..e]) |ch| {
        if (std.ascii.isDigit(ch)) return false;
        if (std.ascii.isUpper(ch)) upper += 1;
    }
    if (upper > 1) return false;
    if (a.sel.empty() and a.sel.head.block == bi and a.sel.head.off >= s and a.sel.head.off <= e and a.tool == .text) return false;
    return true;
}

pub fn drawSpelling(a: *App, v: page_mod.Page.View) void {
    const sp = a.spellReady() orelse return;
    if (a.rewind != null) return;
    const p = a.pg();
    if (p.tops.items.len != a.d.blocks.items.len + 1) return;
    var rects: std.ArrayList(Rect) = .empty;
    defer rects.deinit(a.gpa);
    const col = a.th.red.alpha(0.85);
    a.r.clip(v.clip);
    defer a.r.clip(null);
    for (a.d.blocks.items, 0..) |*b, i| {
        if (p.tops.items[i + 1] < v.y0) continue;
        if (p.tops.items[i] > v.y1) break;
        switch (b.attrs.kind) {
            .p, .h1, .h2, .h3, .bullet, .number, .check, .quote => {},
            else => continue,
        }
        if (p.lay(b).fold) continue;
        const t = b.text.items;
        var k: usize = 0;
        while (k < t.len) {
            if (!spell_mod.isWordByte(t[k]) or t[k] == '\'') {
                k += 1;
                continue;
            }
            const w = a.wordAt(@intCast(i), @intCast(k)) orelse {
                k += 1;
                continue;
            };
            k = w[1] + 1;
            if (!a.checkable(@intCast(i), w[0], w[1])) continue;
            if (sp.correct(t[w[0]..w[1]])) continue;
            rects.clearRetainingCapacity();
            p.rangeRects(&a.d, @intCast(i), w[0], w[1], &rects, false);
            for (rects.items) |rc| {
                var x = v.ox + rc.x;
                const y = v.oy + rc.y + rc.h - a.u(2.5);
                while (x < v.ox + rc.x + rc.w - a.u(1)) : (x += a.u(3.5)) a.r.rect(x, y, a.u(2), a.u(2), col, a.u(1));
            }
        }
    }
}

pub fn drawBacklinks(a: *App, v: page_mod.Page.View) void {
    a.back_rows.clearRetainingCapacity();
    if (a.backlinks.items.len + a.mentions.items.len == 0) return;
    const r = a.r;
    const th = &a.th;
    r.clip(v.clip);
    defer r.clip(null);
    const x = v.ox;
    const w = a.columnW();
    var y = v.oy + @max(a.page.text_h, a.page.ink_bottom) + a.u(36);
    r.rect(x, @round(y), w, 1, th.surface1.alpha(0.9), 0);
    y += a.u(12);
    const f_reg = a.fonts.fileForWeight(.sans, .regular);
    const f_semi = a.fonts.fileForWeight(.sans, .semibold);
    const lists = [_]struct { name: []const u8, items: []const Back }{
        .{ .name = "Linked mentions", .items = a.backlinks.items },
        .{ .name = "Unlinked mentions", .items = a.mentions.items },
    };
    for (lists) |list| {
        if (list.items.len == 0) continue;
        var hb: [64]u8 = undefined;
        const head = std.fmt.bufPrint(&hb, "{s}  {d}", .{ list.name, list.items.len }) catch list.name;
        _ = a.text(head, x, y + a.u(18), f_semi, a.u(10.5), th.dim, null);
        y += a.u(30);
        for (list.items) |bk| {
            const row: Rect = .{ .x = x - a.u(8), .y = y, .w = w + a.u(16), .h = a.backRowH() - a.u(4) };
            if (y > v.clip.y + v.clip.h) break;
            if (a.hover(row)) r.rectR(row, th.surface.alpha(0.9), a.u(8));
            a.back_rows.append(a.gpa, .{ .rc = row, .note = bk.note }) catch {};
            _ = a.text(a.noteTitle(bk.note), x, y + a.u(16), f_semi, a.u(12), th.fg, w);
            _ = a.text(bk.ctx, x, y + a.u(33), f_reg, a.u(11), th.subtext, w);
            y += a.backRowH();
        }
    }
}
