//! The reference window: a picture or a PDF page kept in a small window over the page while you
//! draw or write, also in another note. The bar moves it, the corner sizes it, dragging inside
//! moves the picture, the wheel zooms a picture and scrolls a PDF (Ctrl + wheel zooms both),
//! and Ctrl + click takes a colour from it for the pen.
const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const gl = app.gl;
const theme = app.theme;
const doc = app.doc;
const Rect = app.Rect;

pub const Ref = struct {
    /// the note directory the picture is in
    dir: []u8,
    media: u64,
    /// the PDF page, from 1 (0: a picture), and how many the PDF has in its note
    page: u16 = 0,
    pages: u16 = 0,
    /// height over width
    aspect: f32,
    /// the window, in points from the canvas's top left corner
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    zoom: f32 = 1,
    /// how far the picture is moved inside the window, in picture widths
    px: f32 = 0,
    py: f32 = 0,
    drag: enum { none, move, size, pan } = .none,
    gx: f32 = 0,
    gy: f32 = 0,
    zoom0: f32 = 1,
};

const bar = 26;

pub fn refRect(a: *const App) ?Rect {
    const rf = a.ref orelse return null;
    if (a.graph_on or a.panel != .none) return null;
    const cv = a.canvasRect();
    const top = cv.y + a.headerH();
    const w = std.math.clamp(a.u(rf.w), a.u(120), @max(a.u(120), cv.w - a.u(16)));
    const h = std.math.clamp(a.u(rf.h), a.u(90), @max(a.u(90), cv.y + cv.h - top - a.u(16)));
    return .{
        .x = @round(std.math.clamp(cv.x + a.u(rf.x), cv.x + a.u(4), @max(cv.x + a.u(4), cv.x + cv.w - w - a.u(4)))),
        .y = @round(std.math.clamp(top + a.u(rf.y), top + a.u(4), @max(top + a.u(4), cv.y + cv.h - h - a.u(4)))),
        .w = @round(w),
        .h = @round(h),
    };
}

fn body(a: *const App, rc: Rect) Rect {
    return .{ .x = rc.x + 1, .y = rc.y + a.u(bar), .w = rc.w - 2, .h = rc.h - a.u(bar) - 1 };
}

fn btn(a: *const App, rc: Rect, from_right: f32) Rect {
    return .{ .x = rc.x + rc.w - a.u(24) * (from_right + 1), .y = rc.y + a.u(2), .w = a.u(22), .h = a.u(22) };
}

/// The picture's size on screen: a picture fits in the window, a page fits its width.
fn shown(a: *const App, rf: *const Ref, b: Rect) [2]f32 {
    _ = a;
    const w = (if (rf.page > 0) b.w else @min(b.w, b.h / rf.aspect)) * rf.zoom;
    return .{ w, w * rf.aspect };
}

/// The picture's place on screen; also keeps it from being moved out of the window.
fn place(a: *const App, rf: *Ref, b: Rect) Rect {
    const s = shown(a, rf, b);
    rf.px = if (s[0] <= b.w) 0 else std.math.clamp(rf.px, b.w / s[0] - 1, 0);
    rf.py = if (s[1] <= b.h) 0 else std.math.clamp(rf.py, b.h / s[0] - rf.aspect, 0);
    return .{
        .x = b.x + (if (s[0] <= b.w) (b.w - s[0]) / 2 else rf.px * s[0]),
        .y = b.y + (if (s[1] <= b.h) (if (rf.page > 0) 0 else (b.h - s[1]) / 2) else rf.py * s[0]),
        .w = s[0],
        .h = s[1],
    };
}

/// Opens the window on image block `bi` of the open note.
pub fn openRef(a: *App, bi: u32) void {
    const ni = a.note orelse return;
    if (bi >= a.d.blocks.items.len) return;
    const at = a.d.blocks.items[bi].attrs;
    if (at.kind != .image) return;
    a.saveNow();
    const dir = a.gpa.dupe(u8, a.st.notes.items[ni].dir) catch return;
    var old: ?Ref = null;
    if (a.ref) |rf| {
        old = rf.*;
        a.closeRef();
    }
    const rf = a.gpa.create(Ref) catch return a.gpa.free(dir);
    const sz = a.pg().imageSize(&a.d.blocks.items[bi]);
    const aspect = if (sz[0] > 0) @max(0.02, sz[1] / sz[0]) else 1;
    const cv = a.canvasRect();
    const w: f32 = 260;
    rf.* = .{ .dir = dir, .media = at.media, .page = at.page, .aspect = aspect, .w = w, .h = std.math.clamp(w * aspect + bar, 120, 380), .x = cv.w / a.u(1) - w - 18, .y = 14 };
    if (at.page > 0) for (a.d.blocks.items) |b| {
        if (b.attrs.kind == .image and b.attrs.media == at.media) rf.pages = @max(rf.pages, b.attrs.page);
    };
    // where the last one was
    if (old) |o| {
        rf.x = o.x;
        rf.y = o.y;
        rf.w = o.w;
        rf.h = o.h;
    }
    a.ref = rf;
    a.needs_frame = true;
}

/// The command: closes the window, or opens it on the picture at the caret or else in view.
pub fn toggleRef(a: *App) void {
    if (a.ref != null) return a.closeRef();
    const at = a.sel.head.block;
    if (at < a.d.blocks.items.len and a.d.blocks.items[at].attrs.kind == .image) return a.openRef(at);
    const first = a.pg().blockAt(a.pageY(a.scroll));
    for (first..a.d.blocks.items.len) |i| if (a.d.blocks.items[i].attrs.kind == .image) return a.openRef(@intCast(i));
    for (a.d.blocks.items, 0..) |b, i| if (b.attrs.kind == .image) return a.openRef(@intCast(i));
    a.say("This note has no picture or PDF page to keep in view");
}

pub fn closeRef(a: *App) void {
    const rf = a.ref orelse return;
    a.gpa.free(rf.dir);
    a.gpa.destroy(rf);
    a.ref = null;
    a.needs_frame = true;
}

fn turn(a: *App, rf: *Ref, by: i32) bool {
    const p = @as(i32, rf.page) + by;
    if (rf.page == 0 or p < 1 or p > rf.pages) return false;
    rf.page = @intCast(p);
    rf.py = 0;
    a.needs_frame = true;
    return true;
}

pub fn refPress(a: *App, x: f32, y: f32) bool {
    const rf = a.ref orelse return false;
    const rc = a.refRect() orelse return false;
    if (!rc.contains(x, y)) return false;
    a.needs_frame = true;
    rf.gx = x;
    rf.gy = y;
    const grip = a.u(16);
    if (btn(a, rc, 0).contains(x, y)) {
        a.closeRef();
    } else if (rf.page > 0 and btn(a, rc, 1).contains(x, y)) {
        _ = turn(a, rf, 1);
    } else if (rf.page > 0 and btn(a, rc, 2).contains(x, y)) {
        _ = turn(a, rf, -1);
    } else if (y < rc.y + a.u(bar)) {
        // from where it is shown, which may not be where it was left
        const cv = a.canvasRect();
        rf.x = (rc.x - cv.x) / a.u(1);
        rf.y = (rc.y - cv.y - a.headerH()) / a.u(1);
        rf.drag = .move;
    } else if (x > rc.x + rc.w - grip and y > rc.y + rc.h - grip) {
        rf.w = rc.w / a.u(1);
        rf.h = rc.h / a.u(1);
        rf.drag = .size;
    } else if (a.held.ctrl) {
        pickColor(a, rf, body(a, rc), x, y);
    } else rf.drag = .pan;
    return true;
}

pub fn refMove(a: *App, x: f32, y: f32) void {
    const rf = a.ref orelse return;
    const dx = (x - rf.gx) / a.u(1);
    const dy = (y - rf.gy) / a.u(1);
    rf.gx = x;
    rf.gy = y;
    switch (rf.drag) {
        .none => {},
        .move => {
            rf.x += dx;
            rf.y += dy;
        },
        .size => {
            rf.w = @max(120, rf.w + dx);
            rf.h = @max(90, rf.h + dy);
        },
        .pan => if (a.refRect()) |rc| {
            const s = shown(a, rf, body(a, rc));
            rf.px += dx * a.u(1) / s[0];
            rf.py += dy * a.u(1) / s[0];
        },
    }
    a.needs_frame = true;
}

pub fn refDragging(a: *const App) bool {
    return if (a.ref) |rf| rf.drag != .none else false;
}

pub fn refRelease(a: *App) void {
    if (a.ref) |rf| rf.drag = .none;
}

pub fn overRef(a: *const App, x: f32, y: f32) bool {
    return if (a.refRect()) |rc| rc.contains(x, y) else false;
}

/// Zooms around a point of the screen.
pub fn refZoom(a: *App, k: f32, x: f32, y: f32) void {
    const rf = a.ref orelse return;
    const rc = a.refRect() orelse return;
    const b = body(a, rc);
    const p = place(a, rf, b);
    const z = std.math.clamp(rf.zoom * k, 1, 12);
    const fx = (x - p.x) / p.w;
    const fy = (y - p.y) / p.w;
    rf.zoom = z;
    const w = shown(a, rf, b)[0];
    rf.px = (x - b.x) / w - fx;
    rf.py = (y - b.y) / w - fy;
    a.needs_frame = true;
}

pub fn refScroll(a: *App, dx: f32, dy: f32) void {
    const rf = a.ref orelse return;
    const rc = a.refRect() orelse return;
    if (a.held.ctrl or rf.page == 0) return refZoom(a, @exp(-dy * 0.004), a.mx, a.my);
    const b = body(a, rc);
    const s = shown(a, rf, b);
    const was = rf.py;
    rf.px -= dx / s[0];
    rf.py -= dy / s[0];
    _ = place(a, rf, b);
    // at the end of a page, the next one
    if (@abs(rf.py - was) < 0.0005 and dy != 0) {
        // going back, its end
        if (turn(a, rf, if (dy > 0) 1 else -1) and dy < 0) rf.py = @min(0, b.h / s[0] - rf.aspect);
    }
    a.needs_frame = true;
}

fn picture(a: *App, rf: *const Ref, p: Rect) ?*const app.images_mod.Img {
    if (rf.page == 0) return a.imgs.get(rf.dir, rf.media);
    // sharp up to a point: a page zoomed far in is drawn from a smaller one
    const w: u32 = @intFromFloat(@min(4096, @ceil(p.w)));
    const h: u32 = @intFromFloat(@ceil(@as(f32, @floatFromInt(w)) * rf.aspect));
    const img = a.imgs.getPage(rf.dir, rf.media, rf.page, w, h);
    if (img.tex != 0) return img;
    return a.imgs.standIn(rf.media, rf.page) orelse img;
}

fn pickColor(a: *App, rf: *Ref, b: Rect, x: f32, y: f32) void {
    const p = place(a, rf, b);
    const img = picture(a, rf, p) orelse return;
    if (img.tex == 0 or img.w == 0 or !p.contains(x, y)) return;
    const px = gl.readTexture(a.gpa, img.tex, img.w, img.h) catch return;
    defer a.gpa.free(px);
    const ix: usize = @intFromFloat(std.math.clamp((x - p.x) / p.w, 0, 0.9999) * @as(f32, @floatFromInt(img.w)));
    const iy: usize = @intFromFloat(std.math.clamp((y - p.y) / p.h, 0, 0.9999) * @as(f32, @floatFromInt(img.h)));
    const v = px[(iy * img.w + ix) * 4 ..][0..3].*;
    const ic = theme.Ink.custom(v);
    if (a.tool == .marker) a.marker_color = ic else {
        a.color = ic;
        if (a.tool != .pen) a.setTool(.pen);
    }
    var mb: [48]u8 = undefined;
    a.say(std.fmt.bufPrint(&mb, "Picked {s}", .{ic.name()}) catch "Picked");
}

fn arrow(a: *App, rc: Rect, left: bool, col: theme.Color) void {
    const cx = rc.x + rc.w / 2;
    const cy = rc.y + rc.h / 2;
    const k = a.u(3.5);
    const s: f32 = if (left) 1 else -1;
    var pts: std.ArrayList([2]f32) = .empty;
    defer pts.deinit(a.gpa);
    App.edgeQuad(&pts, a.gpa, .{ cx + s * k / 2, cy - k }, .{ cx - s * k / 2, cy }, a.u(1.5));
    App.edgeQuad(&pts, a.gpa, .{ cx - s * k / 2, cy }, .{ cx + s * k / 2, cy + k }, a.u(1.5));
    a.r.streamMesh(pts.items, 0, 0, 1, col, .solid);
}

pub fn drawRef(a: *App) void {
    const rf = a.ref orelse return;
    const rc = a.refRect() orelse return;
    const r = a.r;
    const th = &a.th;
    r.shadow(.{ .x = rc.x, .y = rc.y + a.u(3), .w = rc.w, .h = rc.h }, th.crust.alpha(if (th.paper) 0.22 else 0.6), a.u(8), a.u(12));
    r.border(rc, th.mantle, th.surface2.alpha(0.9), 1, a.u(8));
    const b = body(a, rc);
    const p = place(a, rf, b);
    r.clip(b);
    const img = picture(a, rf, p);
    if (img != null and img.?.tex != 0) r.imageQuad(p, img.?.tex, 0, 1);
    r.clip(null);

    const f = a.fonts.fileForWeight(.sans, .medium);
    const sz = a.u(10.5);
    var tb: [64]u8 = undefined;
    const label = if (rf.page > 0) std.fmt.bufPrint(&tb, "Page {d} of {d}", .{ rf.page, rf.pages }) catch "Page" else "Reference";
    _ = a.text(label, rc.x + a.u(10), rc.y + a.u(bar) / 2 + sz * 0.36, f, sz, th.subtext, rc.w - a.u(if (rf.page > 0) 86 else 40));
    if (rf.page > 0) for ([_]f32{ 2, 1 }) |k| {
        const q = btn(a, rc, k);
        const can = if (k == 2) rf.page > 1 else rf.page < rf.pages;
        if (can and a.hover(q)) r.rectR(q, th.surface1, a.u(5));
        arrow(a, q, k == 2, if (can) th.subtext else th.surface2);
    };
    const cr = btn(a, rc, 0);
    if (a.hover(cr)) r.rectR(cr, th.surface1, a.u(5));
    const k = a.u(4);
    const cx = cr.x + cr.w / 2;
    const cy = cr.y + cr.h / 2;
    var pts: std.ArrayList([2]f32) = .empty;
    defer pts.deinit(a.gpa);
    App.edgeQuad(&pts, a.gpa, .{ cx - k, cy - k }, .{ cx + k, cy + k }, a.u(1.5));
    App.edgeQuad(&pts, a.gpa, .{ cx - k, cy + k }, .{ cx + k, cy - k }, a.u(1.5));
    // the corner to pull
    for ([_]f32{ 5, 9, 13 }) |g| App.edgeQuad(&pts, a.gpa, .{ rc.x + rc.w - a.u(g), rc.y + rc.h - a.u(2.5) }, .{ rc.x + rc.w - a.u(2.5), rc.y + rc.h - a.u(g) }, a.u(1));
    r.streamMesh(pts.items, 0, 0, 1, th.subtext, .solid);
}
