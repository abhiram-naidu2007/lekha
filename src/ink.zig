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
    pressure: f32 = 0.5,
    has_pressure: bool = false,
    width: f32 = 2.2,
    tool: doc.Tool = .pen,
    active: bool = false,

    pub fn start(b: *Builder, x: f32, y: f32, p: ?f32, width: f32, tool: doc.Tool) void {
        b.points.clearRetainingCapacity();
        b.origin = .{ x, y };
        b.last_raw = .{ x, y };
        b.smooth = .{ x, y };
        b.speed = 0;
        b.last_ns = sys.nowNs();
        b.has_pressure = p != null;
        b.pressure = p orelse 0.5;
        b.width = width;
        b.tool = tool;
        b.active = true;
        b.points.append(b.gpa, .{ .x = 0, .y = 0, .p = curve(b.pressure) }) catch {};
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
        const min_hz: f32 = if (b.has_pressure) 3.0 else 2.0;
        const beta: f32 = if (b.has_pressure) 0.03 else 0.02;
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
        b.points.append(b.gpa, .{ .x = b.smooth[0] - b.origin[0], .y = b.smooth[1] - b.origin[1], .p = curve(b.pressure) }) catch {};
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
                b.points.append(b.gpa, .{ .x = lx, .y = ly, .p = l.p }) catch {};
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
    const q = std.math.clamp(p, 0, 1);
    return 0.35 + 0.9 * std.math.pow(f32, q, 0.75);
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

/// Triangles for a stroke of base width `width`.
pub fn mesh(gpa: std.mem.Allocator, pts_in: []const doc.Point, width: f32, tool: doc.Tool, out: *std.ArrayList([2]f32)) !void {
    out.clearRetainingCapacity();
    if (pts_in.len == 0) return;
    var refined: std.ArrayList(doc.Point) = .empty;
    defer refined.deinit(gpa);
    try refine(gpa, pts_in, &refined);
    const pts = refined.items;
    const marker = tool == .marker;
    const base = if (marker) width * 3.2 else width * 0.5;
    const radius = struct {
        fn f(p: doc.Point, b: f32, m: bool) f32 {
            return if (m) b else @max(b * p.p, 0.45);
        }
    }.f;
    if (pts.len == 1) {
        try disc(gpa, out, pts[0].x, pts[0].y, radius(pts[0], base, marker));
        return;
    }
    var prev_l: [2]f32 = undefined;
    var prev_r: [2]f32 = undefined;
    var prev_dir: [2]f32 = .{ 0, 0 };
    for (pts, 0..) |p, i| {
        const a = pts[if (i == 0) 0 else i - 1];
        const b = pts[@min(i + 1, pts.len - 1)];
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
        const r = radius(p, base, marker);
        const nx = -ty * r;
        const ny = tx * r;
        const l = [2]f32{ p.x + nx, p.y + ny };
        const rr = [2]f32{ p.x - nx, p.y - ny };
        if (i > 0) {
            try out.appendSlice(gpa, &.{ prev_l, prev_r, l, prev_r, rr, l });
            // round join where the path turns sharply (the strip would leave a notch)
            const dot = prev_dir[0] * tx + prev_dir[1] * ty;
            if (dot < 0.86 and !marker) try disc(gpa, out, p.x, p.y, r);
        }
        prev_l = l;
        prev_r = rr;
        prev_dir = .{ tx, ty };
    }
    // round caps
    try disc(gpa, out, pts[0].x, pts[0].y, radius(pts[0], base, marker));
    const last = pts[pts.len - 1];
    try disc(gpa, out, last.x, last.y, radius(last, base, marker));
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
    const reach = r + width;
    if (pts.len == 1) return segDist(x, y, pts[0].x, pts[0].y, pts[0].x, pts[0].y) < reach;
    for (1..pts.len) |i| {
        if (segDist(x, y, pts[i - 1].x, pts[i - 1].y, pts[i].x, pts[i].y) < reach) return true;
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
