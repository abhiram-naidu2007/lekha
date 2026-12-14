//! Ink: from raw pointer samples to a triangle mesh.
//!
//! Input is cleaned the way Google's ink-stroke-modeler and perfect-freehand do it:
//! - samples closer than half a pixel are dropped
//! - positions are streamlined (each new point moves part of the way toward the raw input),
//!   which removes hand and sensor jitter
//! - a mouse has no pressure: it is simulated from speed (fast = thinner)
//! - the cleaned points are refined with Catmull-Rom splines, so curves stay round
//! The mesh is a variable-width strip with round caps and round joins at sharp turns. It is
//! uploaded once when the stroke ends and drawn by the GPU at any zoom without re-rendering.
const std = @import("std");
const doc = @import("doc.zig");
const sys = @import("sys.zig");

pub const Builder = struct {
    gpa: std.mem.Allocator,
    /// cleaned points, relative to origin
    points: std.ArrayList(doc.Point) = .empty,
    origin: [2]f32 = .{ 0, 0 },
    last_raw: [2]f32 = .{ 0, 0 },
    smooth: [2]f32 = .{ 0, 0 },
    /// 1-euro filter state: the smoothed speed and the last event time
    speed: f32 = 0,
    last_ns: i64 = 0,
    start_ns: i64 = 0,
    pressure: f32 = 0.5,
    has_pressure: bool = false,
    width: f32 = 2.2,
    tool: doc.Tool = .pen,
    active: bool = false,
    /// pen smoothing (1-euro cutoff at rest, speed factor) and pressure curve exponent;
    /// the app sets these from the settings
    min_hz: f32 = 3.0,
    beta: f32 = 0.03,
    gamma: f32 = 0.75,

    pub fn start(b: *Builder, x: f32, y: f32, p: ?f32, width: f32, tool: doc.Tool) void {
        b.points.clearRetainingCapacity();
        b.origin = .{ x, y };
        b.last_raw = .{ x, y };
        b.smooth = .{ x, y };
        b.speed = 0;
        b.last_ns = sys.nowNs();
        b.start_ns = b.last_ns;
        b.has_pressure = p != null;
        b.pressure = p orelse 0.5;
        b.width = width;
        b.tool = tool;
        b.active = true;
        b.points.append(b.gpa, .{ .x = 0, .y = 0, .p = curveG(b.pressure, b.gamma) }) catch {};
    }

    pub fn add(b: *Builder, x: f32, y: f32, p: ?f32) void {
        if (!b.active) return;
        const dx = x - b.last_raw[0];
        const dy = y - b.last_raw[1];
        const dist = @sqrt(dx * dx + dy * dy);
        if (dist < 0.5) return;
        b.last_raw = .{ x, y };
        // 1-euro filter (Casiez et al.): slow hands get heavy smoothing (no jitter), fast
        // ones almost none (no lag). Events that arrive together count as 4 ms apart.
        const now = sys.nowNs();
        const dt = std.math.clamp(@as(f32, @floatFromInt(now - b.last_ns)) / 1e9, 0.004, 0.05);
        b.last_ns = now;
        b.speed += (dist / dt - b.speed) * alpha(1.0, dt);
        const min_hz: f32 = if (b.has_pressure) b.min_hz else b.min_hz * 0.67;
        const beta: f32 = if (b.has_pressure) b.beta else b.beta * 0.67;
        const t = alpha(min_hz + beta * b.speed, dt);
        b.smooth[0] += (x - b.smooth[0]) * t;
        b.smooth[1] += (y - b.smooth[1]) * t;
        if (p) |pr| {
            b.pressure += (pr - b.pressure) * 0.5;
        } else {
            // simulated pressure (perfect-freehand): speed thins the line, gently
            const sp = @min(1.0, dist / (b.width * 6));
            const rp = @min(1.0, 1.0 - sp);
            b.pressure += (rp - b.pressure) * (sp * 0.275);
        }
        b.points.append(b.gpa, .{ .x = b.smooth[0] - b.origin[0], .y = b.smooth[1] - b.origin[1], .p = curveG(b.pressure, b.gamma), .t = @as(f32, @floatFromInt(sys.nowNs() - b.start_ns)) / 1e6 }) catch {};
    }

    /// Ends the stroke: the last point goes exactly where the pen lifted.
    pub fn finish(b: *Builder) void {
        if (!b.active) return;
        b.active = false;
        const lx = b.last_raw[0] - b.origin[0];
        const ly = b.last_raw[1] - b.origin[1];
        if (b.points.items.len > 0) {
            const l = b.points.items[b.points.items.len - 1];
            if (@abs(l.x - lx) > 0.3 or @abs(l.y - ly) > 0.3)
                b.points.append(b.gpa, .{ .x = lx, .y = ly, .p = l.p, .t = @as(f32, @floatFromInt(sys.nowNs() - b.start_ns)) / 1e6 }) catch {};
        }
    }

    pub fn deinit(b: *Builder) void {
        b.points.deinit(b.gpa);
    }
};

/// Smoothing factor of a low-pass filter with cutoff `hz` for a step of `dt` seconds.
fn alpha(hz: f32, dt: f32) f32 {
    const tau = 1.0 / (2.0 * std.math.pi * hz);
    return 1.0 / (1.0 + tau / dt);
}

test "1-euro smoothing: steady at rest, close behind a fast pen" {
    // slow: a jittery pen held near one spot stays near its average
    var b: Builder = .{ .gpa = std.testing.allocator };
    defer b.deinit();
    b.start(100, 100, 0.5, 2, .pen);
    var k: usize = 0;
    while (k < 40) : (k += 1) {
        b.last_ns -= 8 * std.time.ns_per_ms;
        const j: f32 = if (k % 2 == 0) 1.5 else -1.5;
        b.add(100 + j, 100 - j, 0.5);
    }
    try std.testing.expect(@abs(b.smooth[0] - 100) < 0.6);
    // fast: a quick straight sweep stays within a few pixels of the pen
    b.start(0, 0, 0.5, 2, .pen);
    k = 0;
    while (k < 30) : (k += 1) {
        b.last_ns -= 8 * std.time.ns_per_ms;
        b.add(@as(f32, @floatFromInt(k + 1)) * 20, 0, 0.5);
    }
    try std.testing.expect(30 * 20 - b.smooth[0] < 12);
}

/// Pressure to width factor: a soft curve with a floor, so light touches still leave a line.
fn curve(p: f32) f32 {
    return curveG(p, 0.75);
}

/// Pen pressure to width factor; `g` below 1 thickens early (a soft feel).
fn curveG(p: f32, g: f32) f32 {
    const q = std.math.clamp(p, 0, 1);
    return 0.35 + 0.9 * std.math.pow(f32, q, g);
}

fn catmull(p0: f32, p1: f32, p2: f32, p3: f32, t: f32) f32 {
    const t2 = t * t;
    const t3 = t2 * t;
    return 0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3);
}

/// Refines points with Catmull-Rom so the strip follows a smooth curve.
pub fn refine(gpa: std.mem.Allocator, pts: []const doc.Point, out: *std.ArrayList(doc.Point)) !void {
    out.clearRetainingCapacity();
    if (pts.len < 3) {
        try out.appendSlice(gpa, pts);
        return;
    }
    for (0..pts.len - 1) |i| {
        const a = pts[if (i == 0) 0 else i - 1];
        const b = pts[i];
        const cc = pts[i + 1];
        const d = pts[@min(i + 2, pts.len - 1)];
        const len = @sqrt((cc.x - b.x) * (cc.x - b.x) + (cc.y - b.y) * (cc.y - b.y));
        const n: usize = @intFromFloat(@max(1, @min(16, @ceil(len / 2.5))));
        for (0..n) |k| {
            const t: f32 = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(n));
            try out.append(gpa, .{ .x = catmull(a.x, b.x, cc.x, d.x, t), .y = catmull(a.y, b.y, cc.y, d.y, t), .p = b.p + (cc.p - b.p) * t });
        }
    }
    try out.append(gpa, pts[pts.len - 1]);
}

fn disc(gpa: std.mem.Allocator, out: *std.ArrayList([2]f32), x: f32, y: f32, r: f32) !void {
    const segs: usize = @intFromFloat(std.math.clamp(@ceil(r * 1.6), 8, 40));
    var prev = [2]f32{ x + r, y };
    for (1..segs + 1) |k| {
        const a = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(segs)) * std.math.tau;
        const cur = [2]f32{ x + r * @cos(a), y + r * @sin(a) };
        try out.appendSlice(gpa, &.{ .{ x, y }, prev, cur });
        prev = cur;
    }
}

/// Direction of the calligraphy nib's broad edge: rising 40 degrees to the right (y points down).
const nib_dir = [2]f32{ 0.766, -0.643 };

/// Radius of `tool` at a point whose pressure factor is `q` (0.35 to 1.25, see `curve`).
fn radiusOf(tool: doc.Tool, width: f32, q: f32) f32 {
    return switch (tool) {
        .marker => width * 3.2,
        .pen => @max(width * 0.5 * q, 0.45),
        // a ballpoint barely changes with pressure
        .ball => @max(width * 0.5 * (0.82 + 0.18 * q), 0.45),
        // a brush pen swells hard with pressure, from a hairline to a full belly
        .brush => @max(width * 0.62 * std.math.pow(f32, q, 1.6), 0.3),
        .pencil => @max(width * 0.5 * (0.7 + 0.3 * q), 0.5),
        .nib => @max(width * 1.05 * (0.55 + 0.45 * q), 0.6),
    };
}

/// The radius a stroke of `tool` has at a medium press (for the hover preview).
pub fn nibRadius(tool: doc.Tool, width: f32) f32 {
    return radiusOf(tool, width, curve(0.55));
}

/// Pieces of a stroke left after erasing a disc of radius `r` at (x, y) (stroke-relative):
/// the points are first made dense (every 1.5 px) so the cut follows the disc, not the
/// sparse samples. Writes runs as index ranges into `dense`; returns false when the disc
/// misses the stroke.
pub fn cut(gpa: std.mem.Allocator, pts: []const doc.Point, x: f32, y: f32, r: f32, dense: *std.ArrayList(doc.Point), runs: *std.ArrayList([2]usize)) !bool {
    dense.clearRetainingCapacity();
    runs.clearRetainingCapacity();
    if (pts.len == 0) return false;
    try dense.append(gpa, pts[0]);
    for (1..pts.len) |i| {
        const a = pts[i - 1];
        const b = pts[i];
        const len = @sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
        const n: usize = @intFromFloat(@max(1, @min(4096, @ceil(len / 1.5))));
        for (1..n + 1) |k| {
            const t = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(n));
            try dense.append(gpa, .{ .x = a.x + (b.x - a.x) * t, .y = a.y + (b.y - a.y) * t, .p = a.p + (b.p - a.p) * t });
        }
    }
    var hit = false;
    var start: ?usize = null;
    for (dense.items, 0..) |p, i| {
        const gone = (p.x - x) * (p.x - x) + (p.y - y) * (p.y - y) < r * r;
        if (gone) {
            hit = true;
            if (start) |s0| try runs.append(gpa, .{ s0, i });
            start = null;
        } else if (start == null) start = i;
    }
    if (start) |s0| try runs.append(gpa, .{ s0, dense.items.len });
    return hit;
}

/// How far from its centre line a stroke of `tool` reaches (for hit tests and bounds).
pub fn reach(tool: doc.Tool, width: f32) f32 {
    return width * @as(f32, switch (tool) {
        .marker => 3.2,
        .pen => 0.6,
        .ball => 0.55,
        .brush => 0.9,
        .pencil => 0.6,
        .nib => 1.0,
    });
}

/// Triangles for a dashed (1) or dotted (2) stroke: pieces of the line along its length.
pub fn meshStyled(gpa: std.mem.Allocator, pts_in: []const doc.Point, width: f32, tool: doc.Tool, dash: u8, out: *std.ArrayList([2]f32)) !void {
    if (dash == 0 or pts_in.len < 2) return mesh(gpa, pts_in, width, tool, out);
    out.clearRetainingCapacity();
    var refined: std.ArrayList(doc.Point) = .empty;
    defer refined.deinit(gpa);
    try refine(gpa, pts_in, &refined);
    const pts = refined.items;
    const w = @max(width, 0.8);
    if (dash == 2) {
        const gap = w * 3.2;
        var next: f32 = 0;
        var along: f32 = 0;
        for (1..pts.len) |i| {
            const a = pts[i - 1];
            const b = pts[i];
            const seg = @sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
            while (next <= along + seg) : (next += gap) {
                const f = if (seg > 0) (next - along) / seg else 0;
                const pr = a.p + (b.p - a.p) * f;
                try disc(gpa, out, a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f, @max(radiusOf(tool, width, pr) * 1.1, 0.9));
            }
            along += seg;
        }
        return;
    }
    const on: f32 = w * 4.5;
    const period: f32 = if (dash == 1) w * 8 else w * 3;
    var piece: std.ArrayList(doc.Point) = .empty;
    defer piece.deinit(gpa);
    var part: std.ArrayList([2]f32) = .empty;
    defer part.deinit(gpa);
    var along: f32 = 0;
    var drawing = true;
    try piece.append(gpa, pts[0]);
    for (1..pts.len) |i| {
        const a = pts[i - 1];
        const b = pts[i];
        const seg = @sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
        var t: f32 = 0;
        while (t < seg) {
            const phase = @mod(along, period);
            const limit = if (drawing) on - phase else period - phase;
            const step = @min(@max(limit, 0.001), seg - t);
            t += step;
            along += step;
            const f = if (seg > 0) t / seg else 1;
            const q: doc.Point = .{ .x = a.x + (b.x - a.x) * f, .y = a.y + (b.y - a.y) * f, .p = a.p + (b.p - a.p) * f };
            if (drawing) try piece.append(gpa, q);
            const now_on = @mod(along, period) < on and @mod(along, period) > 0.0005;
            if (drawing and !now_on) {
                try mesh(gpa, piece.items, width, tool, &part);
                try out.appendSlice(gpa, part.items);
                piece.clearRetainingCapacity();
                drawing = false;
            } else if (!drawing and now_on) {
                drawing = true;
                piece.clearRetainingCapacity();
                try piece.append(gpa, q);
            }
        }
    }
    if (drawing and piece.items.len > 0) {
        try mesh(gpa, piece.items, width, tool, &part);
        try out.appendSlice(gpa, part.items);
    }
}

/// Triangles for a stroke of base width `width`.
pub fn mesh(gpa: std.mem.Allocator, pts_in: []const doc.Point, width: f32, tool: doc.Tool, out: *std.ArrayList([2]f32)) !void {
    out.clearRetainingCapacity();
    if (pts_in.len == 0) return;
    if (tool == .marker and pts_in.len == 2 and pts_in[0].y == pts_in[1].y) {
        // over a line of text: a box as long as the text, no round ends
        const h = radiusOf(tool, width, pts_in[0].p);
        const x0 = @min(pts_in[0].x, pts_in[1].x) - h * 0.12;
        const x1 = @max(pts_in[0].x, pts_in[1].x) + h * 0.12;
        const y = pts_in[0].y;
        try out.appendSlice(gpa, &.{ .{ x0, y - h }, .{ x1, y - h }, .{ x1, y + h }, .{ x0, y - h }, .{ x1, y + h }, .{ x0, y + h } });
        return;
    }
    var refined: std.ArrayList(doc.Point) = .empty;
    defer refined.deinit(gpa);
    try refine(gpa, pts_in, &refined);
    const pts = refined.items;
    const flat = tool == .nib;
    const joins = tool != .marker and !flat;
    if (pts.len == 1) {
        const r = radiusOf(tool, width, pts[0].p);
        try disc(gpa, out, pts[0].x, pts[0].y, if (flat) r * 0.5 else r);
        return;
    }
    // a brush tapers in and out like a lifted brush; its ends depend on the arc length
    var total: f32 = 0;
    for (1..pts.len) |i| total += @sqrt((pts[i].x - pts[i - 1].x) * (pts[i].x - pts[i - 1].x) + (pts[i].y - pts[i - 1].y) * (pts[i].y - pts[i - 1].y));
    const lift_skip: f32 = if (total > 12) 2.5 else 0;
    const t_in = @min(width * 5, total * 0.3);
    const t_out = @min(width * 8, total * 0.4);
    var along: f32 = 0;
    var prev_l: [2]f32 = undefined;
    var prev_r: [2]f32 = undefined;
    var prev_dir: [2]f32 = .{ 0, 0 };
    var first_r: f32 = 0;
    var last_r: f32 = 0;
    for (pts, 0..) |p, i| {
        const a = pts[if (i == 0) 0 else i - 1];
        const b = pts[@min(i + 1, pts.len - 1)];
        if (i > 0) along += @sqrt((p.x - a.x) * (p.x - a.x) + (p.y - a.y) * (p.y - a.y));
        if (i > 0 and i + 1 < pts.len and total - along < lift_skip) continue;
        var tx = b.x - a.x;
        var ty = b.y - a.y;
        const tl = @sqrt(tx * tx + ty * ty);
        if (tl < 1e-4) {
            tx = prev_dir[0];
            ty = prev_dir[1];
        } else {
            tx /= tl;
            ty /= tl;
        }
        var r = radiusOf(tool, width, p.p);
        if (tool == .brush and total > 0) {
            const k_in = if (t_in > 0) std.math.clamp(along / t_in, 0, 1) else 1;
            const k_out = if (t_out > 0) std.math.clamp((total - along) / t_out, 0, 1) else 1;
            const k = @min(k_in * (2 - k_in), k_out * (2 - k_out));
            r = @max(r * (0.25 + 0.75 * k), 0.3);
        }
        if (i == 0) first_r = r;
        last_r = r;
        var l: [2]f32 = undefined;
        var rr: [2]f32 = undefined;
        if (flat) {
            // a broad nib: the edge keeps its angle, so the line is thick across it and thin
            // along it; a thin perpendicular part keeps strokes along the edge visible
            var nx = -ty;
            var ny = tx;
            if (nx * nib_dir[0] + ny * nib_dir[1] < 0) {
                nx = -nx;
                ny = -ny;
            }
            const thin = @max(width * 0.12, 0.4);
            l = .{ p.x + nib_dir[0] * r + nx * thin, p.y + nib_dir[1] * r + ny * thin };
            rr = .{ p.x - nib_dir[0] * r - nx * thin, p.y - nib_dir[1] * r - ny * thin };
        } else {
            const nx = -ty * r;
            const ny = tx * r;
            l = .{ p.x + nx, p.y + ny };
            rr = .{ p.x - nx, p.y - ny };
        }
        if (i > 0) {
            try out.appendSlice(gpa, &.{ prev_l, prev_r, l, prev_r, rr, l });
            // round join where the path turns sharply (the strip would leave a notch)
            const dot = prev_dir[0] * tx + prev_dir[1] * ty;
            if (dot < 0.86 and joins) try disc(gpa, out, p.x, p.y, r);
        }
        prev_l = l;
        prev_r = rr;
        prev_dir = .{ tx, ty };
    }
    if (flat) return;
    // round caps
    try disc(gpa, out, pts[0].x, pts[0].y, first_r);
    const last = pts[pts.len - 1];
    try disc(gpa, out, last.x, last.y, last_r);
}

/// Distance from point to segment.
fn segDist(px: f32, py: f32, ax: f32, ay: f32, bx: f32, by: f32) f32 {
    const vx = bx - ax;
    const vy = by - ay;
    const l2 = vx * vx + vy * vy;
    var t: f32 = if (l2 > 0) ((px - ax) * vx + (py - ay) * vy) / l2 else 0;
    t = std.math.clamp(t, 0, 1);
    const dx = ax + vx * t - px;
    const dy = ay + vy * t - py;
    return @sqrt(dx * dx + dy * dy);
}

/// True when the stroke passes within `r` of (x, y) (both relative to the stroke origin).
pub fn hits(pts: []const doc.Point, width: f32, x: f32, y: f32, r: f32) bool {
    if (pts.len == 0) return false;
    const span = r + width;
    if (pts.len == 1) return segDist(x, y, pts[0].x, pts[0].y, pts[0].x, pts[0].y) < span;
    for (1..pts.len) |i| {
        if (segDist(x, y, pts[i - 1].x, pts[i - 1].y, pts[i].x, pts[i].y) < span) return true;
    }
    return false;
}

// ---------------------------------------------------------------- storage

/// Points as compact bytes: first point absolute (3 x f32), then per point dx, dy in 1/16 px as
/// i16 and pressure as u8 (5 bytes a point, like tldraw's delta encoding).
pub fn encode(gpa: std.mem.Allocator, pts: []const doc.Point) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    if (pts.len == 0) return out.toOwnedSlice(gpa);
    var qx: i32 = @intFromFloat(@round(pts[0].x * 16));
    var qy: i32 = @intFromFloat(@round(pts[0].y * 16));
    try out.appendSlice(gpa, std.mem.asBytes(&qx));
    try out.appendSlice(gpa, std.mem.asBytes(&qy));
    try out.append(gpa, @intFromFloat(@round(std.math.clamp(pts[0].p / 1.25, 0, 1) * 255)));
    for (pts[1..]) |p| {
        const nx: i32 = @intFromFloat(@round(p.x * 16));
        const ny: i32 = @intFromFloat(@round(p.y * 16));
        // a jump too large for i16 is split into steps
        while (true) {
            const ddx = std.math.clamp(nx - qx, -32767, 32767);
            const ddy = std.math.clamp(ny - qy, -32767, 32767);
            const sx: i16 = @intCast(ddx);
            const sy: i16 = @intCast(ddy);
            try out.appendSlice(gpa, std.mem.asBytes(&sx));
            try out.appendSlice(gpa, std.mem.asBytes(&sy));
            try out.append(gpa, @intFromFloat(@round(std.math.clamp(p.p / 1.25, 0, 1) * 255)));
            qx += ddx;
            qy += ddy;
            if (qx == nx and qy == ny) break;
        }
    }
    return out.toOwnedSlice(gpa);
}

pub fn decode(gpa: std.mem.Allocator, bytes: []const u8) ![]doc.Point {
    var out: std.ArrayList(doc.Point) = .empty;
    errdefer out.deinit(gpa);
    if (bytes.len < 9) return out.toOwnedSlice(gpa);
    var qx = std.mem.readInt(i32, bytes[0..4], .little);
    var qy = std.mem.readInt(i32, bytes[4..8], .little);
    try out.append(gpa, .{ .x = @as(f32, @floatFromInt(qx)) / 16, .y = @as(f32, @floatFromInt(qy)) / 16, .p = @as(f32, @floatFromInt(bytes[8])) / 255 * 1.25 });
    var i: usize = 9;
    while (i + 5 <= bytes.len) : (i += 5) {
        qx += std.mem.readInt(i16, bytes[i..][0..2], .little);
        qy += std.mem.readInt(i16, bytes[i + 2 ..][0..2], .little);
        try out.append(gpa, .{ .x = @as(f32, @floatFromInt(qx)) / 16, .y = @as(f32, @floatFromInt(qy)) / 16, .p = @as(f32, @floatFromInt(bytes[i + 4])) / 255 * 1.25 });
    }
    return out.toOwnedSlice(gpa);
}

test "cut splits a line in two around the disc" {
    const gpa = std.testing.allocator;
    var dense: std.ArrayList(doc.Point) = .empty;
    defer dense.deinit(gpa);
    var runs: std.ArrayList([2]usize) = .empty;
    defer runs.deinit(gpa);
    const pts = [_]doc.Point{ .{ .x = 0, .y = 0, .p = 1 }, .{ .x = 100, .y = 0, .p = 1 } };
    try std.testing.expect(try cut(gpa, &pts, 50, 0, 10, &dense, &runs));
    try std.testing.expectEqual(@as(usize, 2), runs.items.len);
    try std.testing.expect(dense.items[runs.items[0][1] - 1].x < 41);
    try std.testing.expect(dense.items[runs.items[1][0]].x > 59);
    try std.testing.expect(!try cut(gpa, &pts, 50, 30, 10, &dense, &runs));
    // erasing an end leaves one piece
    try std.testing.expect(try cut(gpa, &pts, 0, 0, 10, &dense, &runs));
    try std.testing.expectEqual(@as(usize, 1), runs.items.len);
}

test "encode round trip" {
    const gpa = std.testing.allocator;
    const pts = [_]doc.Point{ .{ .x = 1.5, .y = -2, .p = 0.8 }, .{ .x = 3000, .y = 4.25, .p = 1.1 }, .{ .x = 2.0, .y = 5, .p = 0.4 } };
    const b = try encode(gpa, &pts);
    defer gpa.free(b);
    const back = try decode(gpa, b);
    defer gpa.free(back);
    try std.testing.expectEqual(@as(f32, 1.5), back[0].x);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), back[back.len - 1].x, 0.07);
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), back[back.len - 1].y, 0.07);
}

pub fn hasTimes(pts: []const doc.Point) bool {
    if (pts.len < 2 or pts[pts.len - 1].t <= 0) return false;
    for (1..pts.len) |i| if (pts[i].t < pts[i - 1].t) return false;
    return true;
}

pub fn encodeTimes(gpa: std.mem.Allocator, pts: []const doc.Point) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var prev: u32 = 0;
    for (pts) |p| {
        const ms: u32 = @intFromFloat(@round(std.math.clamp(p.t, 0, 3_600_000)));
        var d: u32 = ms -| prev;
        prev = ms;
        while (d >= 0x80) : (d >>= 7) try out.append(gpa, @as(u8, @truncate(d)) | 0x80);
        try out.append(gpa, @truncate(d));
    }
    return out.toOwnedSlice(gpa);
}

pub fn decodeTimes(bytes: []const u8, pts: []doc.Point) void {
    var i: usize = 0;
    var acc: u32 = 0;
    for (pts) |*p| {
        var d: u32 = 0;
        var sh: u5 = 0;
        while (i < bytes.len) {
            const b = bytes[i];
            i += 1;
            d |= @as(u32, b & 0x7f) << sh;
            if (b & 0x80 == 0) break;
            if (sh >= 28) return;
            sh += 7;
        }
        acc +%= d;
        p.t = @floatFromInt(acc);
    }
}

test "point times round-trip as varint deltas" {
    const gpa = std.testing.allocator;
    var pts = [_]doc.Point{ .{ .x = 0, .y = 0, .p = 1, .t = 0 }, .{ .x = 1, .y = 0, .p = 1, .t = 8 }, .{ .x = 2, .y = 0, .p = 1, .t = 300 }, .{ .x = 3, .y = 0, .p = 1, .t = 70000 } };
    try std.testing.expect(hasTimes(&pts));
    const enc = try encodeTimes(gpa, &pts);
    defer gpa.free(enc);
    try std.testing.expect(enc.len <= 7);
    var back = pts;
    for (&back) |*p| p.t = 0;
    decodeTimes(enc, &back);
    for (pts, back) |a, b| try std.testing.expectEqual(a.t, b.t);
}
