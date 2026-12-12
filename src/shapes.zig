//! Tidy ink: a hand-drawn stroke held still at its end (or tidied from the palette) becomes the
//! clean shape it looks like: a line, an arrow, a rectangle, a diamond, a triangle, an ellipse
//! or a polygon. Lines and arrows that end on a shape snap to its edge, so a few strokes make a
//! flowchart. Everything stays ink: it erases, moves with its paragraph and undoes the same way.
const std = @import("std");
const doc = @import("doc.zig");

pub const Kind = enum { line, arrow, rect, diamond, triangle, ellipse, polygon };

pub const Shape = struct {
    kind: Kind,
    /// corners (polygons), the two ends (lines; arrows end at [1]), or the bounds (ellipses: x0 y0 x1 y1)
    pts: [8][2]f32 = undefined,
    n: usize = 0,
};

fn dist(a: [2]f32, b: [2]f32) f32 {
    return @sqrt((a[0] - b[0]) * (a[0] - b[0]) + (a[1] - b[1]) * (a[1] - b[1]));
}

fn segDist(p: [2]f32, a: [2]f32, b: [2]f32) f32 {
    const dx = b[0] - a[0];
    const dy = b[1] - a[1];
    const l2 = dx * dx + dy * dy;
    if (l2 < 1e-6) return dist(p, a);
    const t = std.math.clamp(((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / l2, 0, 1);
    return dist(p, .{ a[0] + dx * t, a[1] + dy * t });
}

fn xy(p: doc.Point) [2]f32 {
    return .{ p.x, p.y };
}

/// Douglas-Peucker on pts[a..b] (inclusive); marks kept indices.
fn simplify(pts: []const doc.Point, a: usize, b: usize, eps: f32, keep: []bool) void {
    if (b <= a + 1) return;
    var best: f32 = 0;
    var at: usize = a;
    for (a + 1..b) |i| {
        const d = segDist(xy(pts[i]), xy(pts[a]), xy(pts[b]));
        if (d > best) {
            best = d;
            at = i;
        }
    }
    if (best > eps) {
        keep[at] = true;
        simplify(pts, a, at, eps, keep);
        simplify(pts, at, b, eps, keep);
    }
}

/// Snaps an angle to the nearest multiple of 45° when within 7°.
fn snapAngle(a: [2]f32, b: [2]f32) [2]f32 {
    const dx = b[0] - a[0];
    const dy = b[1] - a[1];
    const len = @sqrt(dx * dx + dy * dy);
    const ang = std.math.atan2(dy, dx);
    const step = std.math.pi / 4.0;
    const snapped = @round(ang / step) * step;
    if (@abs(ang - snapped) > 7.0 * std.math.pi / 180.0) return b;
    return .{ a[0] + @cos(snapped) * len, a[1] + @sin(snapped) * len };
}

fn angleAt(a: [2]f32, b: [2]f32, c: [2]f32) f32 {
    const v1 = [2]f32{ a[0] - b[0], a[1] - b[1] };
    const v2 = [2]f32{ c[0] - b[0], c[1] - b[1] };
    const d = @sqrt(v1[0] * v1[0] + v1[1] * v1[1]) * @sqrt(v2[0] * v2[0] + v2[1] * v2[1]);
    if (d < 1e-6) return std.math.pi;
    return std.math.acos(std.math.clamp((v1[0] * v2[0] + v1[1] * v2[1]) / d, -1, 1));
}

/// What a stroke looks like, if it looks like a shape.
pub fn recognize(gpa: std.mem.Allocator, pts: []const doc.Point) ?Shape {
    if (pts.len < 4) return null;
    var path: f32 = 0;
    for (pts[0 .. pts.len - 1], pts[1..]) |p, q| path += dist(xy(p), xy(q));
    if (path < 24) return null;
    const first = xy(pts[0]);
    const last = xy(pts[pts.len - 1]);
    const chord = dist(first, last);

    // open strokes: a line, or a line with an arrowhead drawn without lifting the pen
    if (chord > 0.25 * path) {
        var dev: f32 = 0;
        for (pts) |p| dev = @max(dev, segDist(xy(p), first, last));
        if (dev < @max(5, 0.07 * chord)) {
            var s: Shape = .{ .kind = .line, .n = 2 };
            s.pts[0] = first;
            s.pts[1] = snapAngle(first, last);
            return s;
        }
        // arrow: a straight shaft, then a sharp turn back near its end (one barb)
        const keep = gpa.alloc(bool, pts.len) catch return null;
        defer gpa.free(keep);
        @memset(keep, false);
        keep[0] = true;
        keep[pts.len - 1] = true;
        simplify(pts, 0, pts.len - 1, @max(4, 0.05 * path), keep);
        var corners: [16]usize = undefined;
        var nc: usize = 0;
        for (keep, 0..) |k, i| if (k and nc < corners.len) {
            corners[nc] = i;
            nc += 1;
        };
        if (nc == 3 or nc == 4) {
            const tip = xy(pts[corners[1]]);
            const shaft = dist(first, tip);
            const barb = dist(tip, xy(pts[corners[2]]));
            if (shaft > 30 and barb < shaft * 0.5 and barb > 6 and angleAt(first, tip, xy(pts[corners[2]])) < 60.0 * std.math.pi / 180.0) {
                var shaft_dev: f32 = 0;
                for (pts[0..corners[1]]) |p| shaft_dev = @max(shaft_dev, segDist(xy(p), first, tip));
                if (shaft_dev < @max(6, 0.08 * shaft)) {
                    var s: Shape = .{ .kind = .arrow, .n = 2 };
                    s.pts[0] = first;
                    s.pts[1] = snapAngle(first, tip);
                    return s;
                }
            }
        }
        return null;
    }

    // closed strokes
    if (chord > 0.2 * path or path < 40) return null;
    // corners: simplify the loop, then drop the closing point
    const keep = gpa.alloc(bool, pts.len) catch return null;
    defer gpa.free(keep);
    @memset(keep, false);
    keep[0] = true;
    keep[pts.len - 1] = true;
    simplify(pts, 0, pts.len - 1, 0.045 * path, keep);
    var cs: [32][2]f32 = undefined;
    var nc: usize = 0;
    for (keep, 0..) |k, i| if (k and nc < cs.len) {
        cs[nc] = xy(pts[i]);
        nc += 1;
    };
    // the start and end meet: merge them, and drop corners that are nearly straight
    if (nc >= 2 and dist(cs[0], cs[nc - 1]) < 0.12 * path) nc -= 1;
    var corners: [32][2]f32 = undefined;
    var n: usize = 0;
    for (0..nc) |i| {
        const prev = cs[(i + nc - 1) % nc];
        const next = cs[(i + 1) % nc];
        if (angleAt(prev, cs[i], next) < 155.0 * std.math.pi / 180.0) {
            corners[n] = cs[i];
            n += 1;
        }
    }
    // bounds and roundness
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
    const cx = (x0 + x1) / 2;
    const cy = (y0 + y1) / 2;
    const rx = @max((x1 - x0) / 2, 1);
    const ry = @max((y1 - y0) / 2, 1);
    var mean: f32 = 0;
    var sq: f32 = 0;
    for (pts) |p| {
        const r = @sqrt((p.x - cx) * (p.x - cx) / (rx * rx) + (p.y - cy) * (p.y - cy) / (ry * ry));
        mean += r;
        sq += r * r;
    }
    const nf: f32 = @floatFromInt(pts.len);
    mean /= nf;
    const sd = @sqrt(@max(sq / nf - mean * mean, 0));

    if (n == 3) {
        var s: Shape = .{ .kind = .triangle, .n = 3 };
        for (0..3) |i| s.pts[i] = corners[i];
        return s;
    }
    if (n == 4) {
        // a diamond has its corners near the middles of the bounds' sides
        var diamond = true;
        for (corners[0..4]) |c| {
            const near_mid_x = @abs(c[0] - cx) < rx * 0.3;
            const near_mid_y = @abs(c[1] - cy) < ry * 0.3;
            if (!(near_mid_x or near_mid_y)) diamond = false;
        }
        if (diamond) {
            var s: Shape = .{ .kind = .diamond, .n = 4 };
            s.pts[0] = .{ cx, y0 };
            s.pts[1] = .{ x1, cy };
            s.pts[2] = .{ cx, y1 };
            s.pts[3] = .{ x0, cy };
            return s;
        }
        // a rectangle: right angles; level ones become exact
        var square = true;
        for (0..4) |i| {
            const ang = angleAt(corners[(i + 3) % 4], corners[i], corners[(i + 1) % 4]);
            if (@abs(ang - std.math.pi / 2.0) > 22.0 * std.math.pi / 180.0) square = false;
        }
        if (square) {
            const e = [2]f32{ corners[1][0] - corners[0][0], corners[1][1] - corners[0][1] };
            const tilt = @abs(std.math.atan2(e[1], e[0]));
            const level = @min(@mod(tilt, std.math.pi / 2.0), std.math.pi / 2.0 - @mod(tilt, std.math.pi / 2.0)) < 12.0 * std.math.pi / 180.0;
            var s: Shape = .{ .kind = .rect, .n = 4 };
            if (level) {
                s.pts[0] = .{ x0, y0 };
                s.pts[1] = .{ x1, y0 };
                s.pts[2] = .{ x1, y1 };
                s.pts[3] = .{ x0, y1 };
            } else for (0..4) |i| {
                s.pts[i] = corners[i];
            }
            return s;
        }
    }
    if (sd < 0.11 and (n == 0 or n > 4 or sd < 0.06)) {
        var s: Shape = .{ .kind = .ellipse, .n = 2 };
        // nearly round: a circle
        if (@abs(rx - ry) < 0.12 * @max(rx, ry)) {
            const r = (rx + ry) / 2;
            s.pts[0] = .{ cx - r, cy - r };
            s.pts[1] = .{ cx + r, cy + r };
        } else {
            s.pts[0] = .{ x0, y0 };
            s.pts[1] = .{ x1, y1 };
        }
        return s;
    }
    if (n >= 4 and n <= 8) {
        var s: Shape = .{ .kind = .polygon, .n = n };
        for (0..n) |i| s.pts[i] = corners[i];
        return s;
    }
    return null;
}

/// Dense points along the shape, at pressure `p`.
pub fn trace(gpa: std.mem.Allocator, s: Shape, p: f32, width: f32, out: *std.ArrayList(doc.Point)) !void {
    out.clearRetainingCapacity();
    const step: f32 = 3;
    const Add = struct {
        fn edge(o: *std.ArrayList(doc.Point), g: std.mem.Allocator, a: [2]f32, b: [2]f32, pr: f32, st: f32) !void {
            const n: usize = @max(1, @as(usize, @intFromFloat(@ceil(dist(a, b) / st))));
            for (0..n) |k| {
                const t = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(n));
                try o.append(g, .{ .x = a[0] + (b[0] - a[0]) * t, .y = a[1] + (b[1] - a[1]) * t, .p = pr });
            }
        }
    };
    switch (s.kind) {
        .line => {
            try Add.edge(out, gpa, s.pts[0], s.pts[1], p, step);
            try out.append(gpa, .{ .x = s.pts[1][0], .y = s.pts[1][1], .p = p });
        },
        .arrow => {
            const a = s.pts[0];
            const b = s.pts[1];
            const len = @max(dist(a, b), 1);
            const ux = (b[0] - a[0]) / len;
            const uy = (b[1] - a[1]) / len;
            const head = std.math.clamp(len * 0.22, 7 + width * 2, 16 + width * 2);
            const ang: f32 = 28.0 * std.math.pi / 180.0;
            const l1 = [2]f32{ b[0] - head * (ux * @cos(ang) - uy * @sin(ang)), b[1] - head * (uy * @cos(ang) + ux * @sin(ang)) };
            const r1 = [2]f32{ b[0] - head * (ux * @cos(ang) + uy * @sin(ang)), b[1] - head * (uy * @cos(ang) - ux * @sin(ang)) };
            try Add.edge(out, gpa, a, b, p, step);
            try Add.edge(out, gpa, b, l1, p, step);
            try Add.edge(out, gpa, l1, b, p, step);
            try Add.edge(out, gpa, b, r1, p, step);
            try out.append(gpa, .{ .x = r1[0], .y = r1[1], .p = p });
        },
        .rect, .diamond, .triangle, .polygon => {
            for (0..s.n) |i| try Add.edge(out, gpa, s.pts[i], s.pts[(i + 1) % s.n], p, step);
            // close, and overlap the start a little so the joint is seamless
            try out.append(gpa, .{ .x = s.pts[0][0], .y = s.pts[0][1], .p = p });
            const nx = s.pts[0][0] + (s.pts[1 % s.n][0] - s.pts[0][0]) * 0.02;
            const ny = s.pts[0][1] + (s.pts[1 % s.n][1] - s.pts[0][1]) * 0.02;
            try out.append(gpa, .{ .x = nx, .y = ny, .p = p });
        },
        .ellipse => {
            const cx = (s.pts[0][0] + s.pts[1][0]) / 2;
            const cy = (s.pts[0][1] + s.pts[1][1]) / 2;
            const rx = (s.pts[1][0] - s.pts[0][0]) / 2;
            const ry = (s.pts[1][1] - s.pts[0][1]) / 2;
            const n: usize = std.math.clamp(@as(usize, @intFromFloat((rx + ry) * 0.6)), 32, 160);
            for (0..n + 2) |k| {
                const t = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(n)) * 2 * std.math.pi - std.math.pi / 2.0;
                try out.append(gpa, .{ .x = cx + @cos(t) * rx, .y = cy + @sin(t) * ry, .p = p });
            }
        },
    }
}

/// Where a connector ending at `end` (coming from `from`) meets a box: the box's border on the
/// line from its centre toward `from`, a little outside. Coordinates are shared.
pub fn snapToBox(from: [2]f32, box: [4]f32, gap: f32) [2]f32 {
    const cx = box[0] + box[2] / 2;
    const cy = box[1] + box[3] / 2;
    const dx = from[0] - cx;
    const dy = from[1] - cy;
    const hw = box[2] / 2 + gap;
    const hh = box[3] / 2 + gap;
    if (@abs(dx) < 1e-3 and @abs(dy) < 1e-3) return .{ cx, cy - hh };
    const t = @min(if (@abs(dx) > 1e-3) hw / @abs(dx) else std.math.inf(f32), if (@abs(dy) > 1e-3) hh / @abs(dy) else std.math.inf(f32));
    return .{ cx + dx * t, cy + dy * t };
}

fn circle(gpa: std.mem.Allocator, cx: f32, cy: f32, r: f32, wobble: f32) ![]doc.Point {
    var out: std.ArrayList(doc.Point) = .empty;
    for (0..60) |k| {
        const t = @as(f32, @floatFromInt(k)) / 57.0 * 2 * std.math.pi;
        const w = 1 + wobble * @sin(t * 5);
        try out.append(gpa, .{ .x = cx + @cos(t) * r * w, .y = cy + @sin(t) * r * w, .p = 0.5 });
    }
    return out.toOwnedSlice(gpa);
}

test "recognize shapes" {
    const gpa = std.testing.allocator;
    // a wobbly circle
    const c = try circle(gpa, 100, 100, 40, 0.03);
    defer gpa.free(c);
    try std.testing.expectEqual(Kind.ellipse, recognize(gpa, c).?.kind);
    // a hand-drawn box
    var box: std.ArrayList(doc.Point) = .empty;
    defer box.deinit(gpa);
    const corners = [_][2]f32{ .{ 0, 0 }, .{ 120, 3 }, .{ 118, 70 }, .{ 2, 68 }, .{ 1, 2 } };
    for (corners[0..4], corners[1..]) |a, b| for (0..20) |k| {
        const t = @as(f32, @floatFromInt(k)) / 20;
        try box.append(gpa, .{ .x = a[0] + (b[0] - a[0]) * t, .y = a[1] + (b[1] - a[1]) * t, .p = 0.5 });
    };
    const r = recognize(gpa, box.items).?;
    try std.testing.expectEqual(Kind.rect, r.kind);
    try std.testing.expectEqual(@as(f32, 0), r.pts[0][0]);
    // a slightly shaky line snaps level
    var line: [30]doc.Point = undefined;
    for (&line, 0..) |*p, k| p.* = .{ .x = @as(f32, @floatFromInt(k)) * 5, .y = if (k % 2 == 0) 1 else 2, .p = 0.5 };
    const l = recognize(gpa, &line).?;
    try std.testing.expectEqual(Kind.line, l.kind);
    try std.testing.expectApproxEqAbs(@as(f32, 0), l.pts[1][1] - l.pts[0][1], 0.01);
    // scribbles stay ink
    var scrib: [40]doc.Point = undefined;
    for (&scrib, 0..) |*p, k| p.* = .{ .x = @as(f32, @floatFromInt(k % 7)) * 13, .y = @as(f32, @floatFromInt((k * 5) % 11)) * 9, .p = 0.5 };
    if (recognize(gpa, &scrib)) |sh| try std.testing.expect(sh.kind != .line);
    // snapping meets the box edge
    const e = snapToBox(.{ 300, 50 }, .{ 0, 0, 100, 100 }, 0);
    try std.testing.expectApproxEqAbs(@as(f32, 100), e[0], 0.01);
}
