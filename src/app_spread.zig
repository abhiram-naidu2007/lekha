//! Two pages side by side, like an open book. The note is laid out in one column as always, so
//! page coordinates stay as they are; only what shows on screen moves: sheet 2k + 1 goes to the
//! right of sheet 2k. Scrolling then runs over rows of two sheets ("view" heights).
const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const Rect = app.Rect;
const page_mod = app.page_mod;

/// The setting is on and there is room for two pages.
pub fn twoUp(a: *const App) bool {
    return a.cfg.two_page and a.cfg.canvas == .pages and !a.capture and a.canvasRect().w >= a.u(560);
}

pub fn spread(a: *const App) bool {
    return a.twoUp() and a.page.sheets.items.len > 0;
}

/// The sheet page height `y` is on.
pub fn sheetOf(a: *const App, y: f32) usize {
    const s = a.page.sheets.items;
    var lo: usize = 0;
    var hi: usize = s.len;
    while (hi - lo > 1) {
        const m = (lo + hi) / 2;
        if (s[m].y <= y) lo = m else hi = m;
    }
    return lo;
}

/// How far the centres of the two columns are apart.
pub fn spreadStep(a: *const App) f32 {
    return a.columnW() + (72 + 14) * a.scale * a.zoom * app.layout.pt_px;
}

/// What to add to the page coordinates of a sheet to get its place in the view.
pub fn sheetShift(a: *const App, i: usize) [2]f32 {
    const d = spreadStep(a) / 2;
    const sh = a.page.sheets.items[i];
    return .{ if (i % 2 == 0) -d else d, sh.row - sh.y };
}

/// Screen position of page (0, 0) for things at page height `y`.
pub fn originAt(a: *const App, y: f32) [2]f32 {
    const o = a.pageOrigin();
    if (!a.spread()) return o;
    const d = sheetShift(a, sheetOf(a, y));
    return .{ o[0] + d[0], o[1] + d[1] };
}

/// Where page height `y` is when scrolling.
pub fn viewY(a: *const App, y: f32) f32 {
    return if (a.spread()) y + sheetShift(a, sheetOf(a, y))[1] else y;
}

/// The page height, on the left sheet, at height `v` of the view.
pub fn pageY(a: *const App, v: f32) f32 {
    if (!a.spread()) return v;
    const i = rowAt(a, v) * 2;
    return v - sheetShift(a, i)[1];
}

fn rowAt(a: *const App, v: f32) usize {
    const s = a.page.sheets.items;
    const rows = (s.len + 1) / 2;
    var lo: usize = 0;
    var hi: usize = rows;
    while (hi - lo > 1) {
        const m = (lo + hi) / 2;
        if (s[m * 2].row <= v + half_gap(a)) lo = m else hi = m;
    }
    return lo;
}

fn half_gap(a: *const App) f32 {
    return 14 * a.scale * a.zoom * app.layout.pt_px;
}

/// The sheet under a point of the screen (the nearest one, between sheets).
pub fn sheetAtScreen(a: *const App, x: f32, y: f32) usize {
    const o = a.pageOrigin();
    const row = rowAt(a, y - o[1]);
    const right: usize = if (x - o[0] > a.columnW() / 2) 1 else 0;
    return @min(row * 2 + right, a.page.sheets.items.len - 1);
}

pub fn toPage(a: *const App, x: f32, y: f32) [2]f32 {
    const o = a.pageOrigin();
    if (!a.spread()) return .{ x - o[0], y - o[1] };
    // a line or a move stays on the sheet it began on; choosing text runs over both
    const hold = if (a.drag == .select) null else a.sheet_lock;
    const i = if (hold) |h| @min(h, a.page.sheets.items.len - 1) else sheetAtScreen(a, x, y);
    const d = sheetShift(a, i);
    var py = y - o[1] - d[1];
    // below a short page is still that page
    if (hold == null and i + 1 < a.page.sheets.items.len) py = @min(py, a.page.sheets.items[i + 1].y - 1);
    return .{ x - o[0] - d[0], py };
}

pub fn holdSheet(a: *App, x: f32, y: f32) void {
    a.sheet_lock = if (a.spread()) sheetAtScreen(a, x, y) else null;
}

/// The note's height in the view, with room below it.
pub fn contentH(a: *const App) f32 {
    const h = a.page.height(a.viewH());
    if (!a.spread()) return h;
    const s = a.page.sheets.items;
    const last = s[s.len - 1];
    var bot = h - last.y + last.row;
    if (s.len % 2 == 0) bot = @max(bot, last.row + s[s.len - 2].h);
    return bot;
}

/// Draws every sheet in view, each in its own part of the screen.
pub fn drawSpread(a: *App, v: page_mod.Page.View) void {
    const r = a.r;
    const s = a.page.sheets.items;
    const n = s.len;
    const hg = half_gap(a);
    const mid = @round(v.ox + a.columnW() / 2);
    r.rect(v.clip.x, v.clip.y, v.clip.w, v.clip.h, a.th.bg.mix(a.th.crust, if (a.th.paper) 0.08 else 0.35), 0);
    const bot = v.clip.y + v.clip.h;
    a.back_rows.clearRetainingCapacity();
    for (0..n) |i| {
        const sh = a.page.sheets.items[i];
        const last_row = i / 2 == (n - 1) / 2;
        const row_h = if (i % 2 == 1) @max(sh.h, s[i - 1].h) else if (i + 1 < n) @max(sh.h, s[i + 1].h) else sh.h;
        const y0 = if (i < 2) v.clip.y else @max(v.clip.y, @round(v.oy + sh.row - hg));
        const y1 = if (last_row) bot else @min(bot, @round(v.oy + sh.row + row_h + hg));
        if (y1 <= y0) continue;
        const d = sheetShift(a, i);
        var w = v;
        w.ox += d[0];
        w.oy += d[1];
        // a last sheet with nothing beside it has the whole row
        const x0 = if (i % 2 == 0) v.clip.x else mid;
        const x1 = if (i % 2 == 0 and i + 1 < n) mid else v.clip.x + v.clip.w;
        w.clip = .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
        // only this sheet: its neighbours in the column are drawn somewhere else
        w.y0 = @max(y0 - w.oy, if (i == 0) -std.math.inf(f32) else sh.y - hg + 1);
        w.y1 = @min(y1 - w.oy, if (i + 1 == n) std.math.inf(f32) else sh.y + sh.h + hg - 1);
        r.bound = w.clip;
        r.clip(null);
        a.drawPageView(w);
        if (i + 1 == n) a.drawBacklinks(w);
    }
    r.bound = null;
    r.clip(null);
}
