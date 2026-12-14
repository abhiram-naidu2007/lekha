//! Fingers on a touch screen. One finger scrolls (or draws, when Settings say so), a tap
//! clicks, holding still opens the menu; two fingers move and zoom the page together. A quick
//! tap with two fingers undoes, with three redoes. While the pen is near, fingers and the palm
//! count for nothing.
const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const sys = app.sys;

const hold_ms = 500;
const tap_ms = 300;

const Finger = struct { id: i32, x: f32, y: f32, x0: f32, y0: f32 };

pub const State = struct {
    fingers: [5]Finger = undefined,
    n: usize = 0,
    /// wait: nothing decided yet; press: the finger acts as the mouse; move: two or more;
    /// done: this touch has had its effect (fingers are still to be lifted)
    mode: enum { idle, wait, scroll, press, move, done } = .idle,
    /// when the first finger came down, and the most fingers since
    since: i64 = 0,
    most: usize = 0,
    moved: bool = false,
    /// speed of the scrolling finger, pixels a millisecond
    vx: f32 = 0,
    vy: f32 = 0,
    last: i64 = 0,
    // two fingers: their distance, the zoom and the middle when they came down
    d0: f32 = 1,
    z0: f32 = 1,
    mx: f32 = 0,
    my: f32 = 0,
};

fn middle(t: *const State) [2]f32 {
    return .{ (t.fingers[0].x + t.fingers[1].x) / 2, (t.fingers[0].y + t.fingers[1].y) / 2 };
}

fn apart(t: *const State) f32 {
    const dx = t.fingers[0].x - t.fingers[1].x;
    const dy = t.fingers[0].y - t.fingers[1].y;
    return @max(1, @sqrt(dx * dx + dy * dy));
}

fn onPage(a: *const App, x: f32, y: f32) bool {
    return x > a.sidebarW() and y > a.headerH() and (a.side == null or x < a.sideRect().x);
}

/// Things under the finger that are dragged, not tapped.
fn drags(a: *App, x: f32, y: f32) bool {
    if (a.graph_on and onPage(a, x, y)) return true;
    if (a.wheel.open and a.wheelRect().contains(x, y)) return true;
    if (a.overRef(x, y)) return true;
    if (a.panel != .none or a.quick != null or a.menu != null or a.ctx != null) return false;
    if (!onPage(a, x, y) or a.paletteRect().contains(x, y)) return false;
    // ink already chosen with the lasso is picked up by the finger
    if (a.tool == .lasso and a.overInkSel(x, y)) return true;
    return a.cfg.finger_draws and a.tool != .text;
}

pub fn touchDown(a: *App, id: i32, x: f32, y: f32) void {
    const t = &a.touch;
    if (a.pen_near or (t.n == 0 and a.drag != .none)) return;
    if (t.n == t.fingers.len) return;
    t.fingers[t.n] = .{ .id = id, .x = x, .y = y, .x0 = x, .y0 = y };
    t.n += 1;
    a.needs_frame = true;
    const now = sys.nowMs();
    if (t.n == 1) {
        t.* = .{ .fingers = t.fingers, .n = 1, .since = now, .last = now, .most = 1, .mode = .wait };
        a.mx = x;
        a.my = y;
        // a finger stops a page that still glides
        a.scroll_target = a.scroll;
        a.scroll_x_target = a.scroll_x;
        if (drags(a, x, y)) {
            t.mode = .press;
            a.button(.left, true, .{});
        }
        return;
    }
    t.most = @max(t.most, t.n);
    if (t.n == 2) {
        if (t.mode == .press) {
            // the second finger came right after the first: they meant to move the page
            const drew = a.drag == .ink and now - t.since < 250;
            a.button(.left, false, .{});
            if (drew) a.run(.undo);
        }
        t.mode = .move;
        t.d0 = apart(t);
        t.z0 = a.zoom;
        const m = middle(t);
        t.mx = m[0];
        t.my = m[1];
    }
}

pub fn touchMove(a: *App, id: i32, x: f32, y: f32) void {
    const t = &a.touch;
    const f = for (t.fingers[0..t.n]) |*f| {
        if (f.id == id) break f;
    } else return;
    const dx = x - f.x;
    const dy = y - f.y;
    f.x = x;
    f.y = y;
    a.needs_frame = true;
    if (@abs(x - f.x0) + @abs(y - f.y0) > a.u(8)) t.moved = true;
    switch (t.mode) {
        .idle, .done => {},
        .wait => if (t.moved) {
            t.mode = .scroll;
            t.last = sys.nowMs();
            // the point grabbed stays under the finger
            a.scrollBy(f.x0 - x, f.y0 - y, false);
        },
        .scroll => {
            const now = sys.nowMs();
            const dt: f32 = @floatFromInt(@max(1, now - t.last));
            t.last = now;
            t.vx = t.vx * 0.6 + dx / dt * 0.4;
            t.vy = t.vy * 0.6 + dy / dt * 0.4;
            a.scrollBy(-dx, -dy, false);
        },
        .press => a.pointerMove(x, y),
        .move => if (t.n >= 2 and t.moved) {
            const m = middle(t);
            a.mx = m[0];
            a.my = m[1];
            if (onPage(a, m[0], m[1]) and a.panel == .none and !a.graph_on) a.setZoom(@round(t.z0 * apart(t) / t.d0 * 50) / 50, m[0], m[1]);
            a.scrollBy(t.mx - m[0], t.my - m[1], false);
            t.mx = m[0];
            t.my = m[1];
        },
    }
}

pub fn touchUp(a: *App, id: i32) void {
    const t = &a.touch;
    const i = for (t.fingers[0..t.n], 0..) |f, i| {
        if (f.id == id) break i;
    } else return;
    for (i..t.n - 1) |k| t.fingers[k] = t.fingers[k + 1];
    t.n -= 1;
    a.needs_frame = true;
    if (t.n > 0) {
        if (t.mode == .move and t.n == 1) t.mode = .done;
        return;
    }
    const now = sys.nowMs();
    switch (t.mode) {
        .press => a.button(.left, false, .{}),
        .wait => {
            a.button(.left, true, .{});
            a.button(.left, false, .{});
        },
        // a flick glides on
        .scroll => if (now - t.last < 60) a.scrollBy(-t.vx * 260, -t.vy * 260, true),
        .move, .done => if (t.most > 1 and !t.moved and now - t.since < tap_ms) a.run(if (t.most == 2) .undo else .redo),
        .idle => {},
    }
    t.mode = .idle;
    // nothing hovers once the finger is gone
    if (a.ctx == null) {
        a.mx = -1000;
        a.my = -1000;
    }
}

pub fn touchCancel(a: *App) void {
    const t = &a.touch;
    if (t.mode == .press) a.button(.left, false, .{});
    t.n = 0;
    t.mode = .idle;
    a.needs_frame = true;
}

/// Each frame: a finger held still opens the menu for what is under it.
pub fn touchTick(a: *App) void {
    const t = &a.touch;
    if (t.mode != .wait) return;
    a.anim = true;
    if (sys.nowMs() - t.since < hold_ms) return;
    t.mode = .done;
    a.button(.right, true, .{});
}
