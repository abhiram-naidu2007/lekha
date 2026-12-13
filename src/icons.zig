//! Line icons drawn as vector strokes on a 24-unit grid (no icon font needed): crisp at any
//! scale, round caps and joins, coloured by the theme.
const std = @import("std");
const gl = @import("gl.zig");
const doc = @import("doc.zig");
const ink = @import("ink.zig");
const theme = @import("theme.zig");

pub const Icon = enum { sidebar, compose, search, folder, notes, plus, pen, marker, eraser, eraser_part, trash, check, lasso, gear, help, clock, insert, chart, graph, undo, redo, checkbox, pin, mic, play, pause };

const P = [2]f32;

const Shape = union(enum) {
    line: []const P, // open polyline
    loop: []const P, // closed polyline
    circle: struct { c: P, r: f32 },
    rrect: struct { x: f32, y: f32, w: f32, h: f32, r: f32 },
};

fn shapes(i: Icon) []const Shape {
    return switch (i) {
        .lasso => &.{
            .{ .loop = &.{ .{ 12, 4.5 }, .{ 17, 5.5 }, .{ 19.5, 8.5 }, .{ 18.5, 11.5 }, .{ 14.5, 13.5 }, .{ 9.5, 13.5 }, .{ 5.5, 12 }, .{ 4.5, 9 }, .{ 6.5, 6 } } },
            .{ .line = &.{ .{ 7.5, 13 }, .{ 8.5, 16 }, .{ 7, 18.5 }, .{ 9, 20 } } },
        },
        .mic => &.{
            .{ .rrect = .{ .x = 9, .y = 3, .w = 6, .h = 11, .r = 3 } },
            .{ .line = &.{ .{ 6, 11 }, .{ 6.5, 13.5 }, .{ 8.5, 16 }, .{ 12, 17 }, .{ 15.5, 16 }, .{ 17.5, 13.5 }, .{ 18, 11 } } },
            .{ .line = &.{ .{ 12, 17 }, .{ 12, 20.5 } } },
        },
        .play => &.{
            .{ .loop = &.{ .{ 8, 5 }, .{ 19, 12 }, .{ 8, 19 } } },
        },
        .pause => &.{
            .{ .rrect = .{ .x = 7, .y = 5, .w = 3.5, .h = 14, .r = 1 } },
            .{ .rrect = .{ .x = 13.5, .y = 5, .w = 3.5, .h = 14, .r = 1 } },
        },
        .pin => &.{
            .{ .loop = &.{ .{ 9, 3.5 }, .{ 15, 3.5 }, .{ 14, 9 }, .{ 17.5, 13 }, .{ 6.5, 13 }, .{ 10, 9 } } },
            .{ .line = &.{ .{ 12, 13 }, .{ 12, 20.5 } } },
        },
        .sidebar => &.{
            .{ .rrect = .{ .x = 3, .y = 4.5, .w = 18, .h = 15, .r = 3 } },
            .{ .line = &.{ .{ 9.5, 4.5 }, .{ 9.5, 19.5 } } },
        },
        .compose => &.{
            .{ .line = &.{ .{ 11, 4.5 }, .{ 7, 4.5 }, .{ 4.5, 7 }, .{ 4.5, 17 }, .{ 7, 19.5 }, .{ 17, 19.5 }, .{ 19.5, 17 }, .{ 19.5, 13 } } },
            .{ .loop = &.{ .{ 17.5, 3.5 }, .{ 20.5, 6.5 }, .{ 12, 15 }, .{ 8.5, 15.5 }, .{ 9, 12 } } },
        },
        .search => &.{
            .{ .circle = .{ .c = .{ 10.5, 10.5 }, .r = 6.5 } },
            .{ .line = &.{ .{ 15.5, 15.5 }, .{ 20, 20 } } },
        },
        .folder => &.{
            .{ .loop = &.{ .{ 3.5, 6.5 }, .{ 4.5, 5 }, .{ 9, 5 }, .{ 11, 7.5 }, .{ 19.5, 7.5 }, .{ 20.5, 8.5 }, .{ 20.5, 18 }, .{ 19.5, 19 }, .{ 4.5, 19 }, .{ 3.5, 18 } } },
        },
        .notes => &.{
            .{ .rrect = .{ .x = 5, .y = 3.5, .w = 14, .h = 17, .r = 2.5 } },
            .{ .line = &.{ .{ 9, 8.5 }, .{ 15, 8.5 } } },
            .{ .line = &.{ .{ 9, 12 }, .{ 15, 12 } } },
            .{ .line = &.{ .{ 9, 15.5 }, .{ 12.5, 15.5 } } },
        },
        .plus => &.{
            .{ .line = &.{ .{ 12, 5.5 }, .{ 12, 18.5 } } },
            .{ .line = &.{ .{ 5.5, 12 }, .{ 18.5, 12 } } },
        },
        .pen => &.{
            .{ .loop = &.{ .{ 16.5, 3.5 }, .{ 20.5, 7.5 }, .{ 8.5, 19.5 }, .{ 3.5, 20.5 }, .{ 4.5, 15.5 } } },
            .{ .line = &.{ .{ 14, 6 }, .{ 18, 10 } } },
        },
        .marker => &.{
            .{ .loop = &.{ .{ 14.5, 3.5 }, .{ 20.5, 9.5 }, .{ 12, 18 }, .{ 6, 12 } } },
            .{ .line = &.{ .{ 6, 12 }, .{ 3.5, 17 }, .{ 3.5, 20.5 }, .{ 9.5, 20.5 }, .{ 12, 18 } } },
        },
        .eraser => &.{
            .{ .loop = &.{ .{ 14, 3.5 }, .{ 20.5, 10 }, .{ 11.5, 19 }, .{ 7.5, 19 }, .{ 3.5, 15 } } },
            .{ .line = &.{ .{ 8.5, 9 }, .{ 15, 15.5 } } },
            .{ .line = &.{ .{ 11.5, 19 }, .{ 20.5, 19 } } },
        },
        // the partial eraser: the same block over a cut ground line
        .eraser_part => &.{
            .{ .loop = &.{ .{ 14, 3.5 }, .{ 20.5, 10 }, .{ 11.5, 19 }, .{ 7.5, 19 }, .{ 3.5, 15 } } },
            .{ .line = &.{ .{ 8.5, 9 }, .{ 15, 15.5 } } },
            .{ .line = &.{ .{ 13.5, 19 }, .{ 15, 19 } } },
            .{ .line = &.{ .{ 18, 19 }, .{ 20.5, 19 } } },
        },
        .trash => &.{
            .{ .line = &.{ .{ 4, 6.5 }, .{ 20, 6.5 } } },
            .{ .line = &.{ .{ 9, 6.5 }, .{ 9.5, 4 }, .{ 14.5, 4 }, .{ 15, 6.5 } } },
            .{ .line = &.{ .{ 6, 6.5 }, .{ 7, 19 }, .{ 8.5, 20.5 }, .{ 15.5, 20.5 }, .{ 17, 19 }, .{ 18, 6.5 } } },
        },
        .gear => &.{
            .{ .loop = &.{ .{ 20.04, 13.60 }, .{ 19.76, 14.64 }, .{ 19.35, 15.63 }, .{ 17.32, 15.56 }, .{ 16.81, 16.22 }, .{ 16.22, 16.81 }, .{ 16.56, 18.82 }, .{ 15.63, 19.35 }, .{ 14.64, 19.76 }, .{ 13.25, 18.28 }, .{ 12.42, 18.39 }, .{ 11.58, 18.39 }, .{ 10.40, 20.04 }, .{ 9.36, 19.76 }, .{ 8.37, 19.35 }, .{ 8.44, 17.32 }, .{ 7.78, 16.81 }, .{ 7.19, 16.22 }, .{ 5.18, 16.56 }, .{ 4.65, 15.63 }, .{ 4.24, 14.64 }, .{ 5.72, 13.25 }, .{ 5.61, 12.42 }, .{ 5.61, 11.58 }, .{ 3.96, 10.40 }, .{ 4.24, 9.36 }, .{ 4.65, 8.37 }, .{ 6.68, 8.44 }, .{ 7.19, 7.78 }, .{ 7.78, 7.19 }, .{ 7.44, 5.18 }, .{ 8.37, 4.65 }, .{ 9.36, 4.24 }, .{ 10.75, 5.72 }, .{ 11.58, 5.61 }, .{ 12.42, 5.61 }, .{ 13.60, 3.96 }, .{ 14.64, 4.24 }, .{ 15.63, 4.65 }, .{ 15.56, 6.68 }, .{ 16.22, 7.19 }, .{ 16.81, 7.78 }, .{ 18.82, 7.44 }, .{ 19.35, 8.37 }, .{ 19.76, 9.36 }, .{ 18.28, 10.75 }, .{ 18.39, 11.58 }, .{ 18.39, 12.42 } } },
            .{ .circle = .{ .c = .{ 12, 12 }, .r = 2.6 } },
        },
        .help => &.{
            .{ .circle = .{ .c = .{ 12, 12 }, .r = 8.5 } },
            .{ .line = &.{ .{ 9.5, 9.8 }, .{ 10.2, 8.3 }, .{ 12, 7.6 }, .{ 13.8, 8.2 }, .{ 14.5, 9.7 }, .{ 13.8, 11.2 }, .{ 12, 12.3 }, .{ 12, 13.6 } } },
            .{ .line = &.{ .{ 12, 16.3 }, .{ 12, 16.4 } } },
        },
        .checkbox => &.{
            .{ .rrect = .{ .x = 4, .y = 4, .w = 16, .h = 16, .r = 4 } },
            .{ .line = &.{ .{ 8, 12.5 }, .{ 11, 15.5 }, .{ 16.5, 9 } } },
        },
        .undo => &.{
            .{ .line = &.{ .{ 8.5, 5 }, .{ 4.5, 9 }, .{ 8.5, 13 } } },
            .{ .line = &.{ .{ 4.5, 9 }, .{ 14.5, 9 }, .{ 17.5, 10 }, .{ 19.5, 12.5 }, .{ 19.5, 15.5 }, .{ 17.5, 18 }, .{ 14.5, 19 }, .{ 10, 19 } } },
        },
        .redo => &.{
            .{ .line = &.{ .{ 15.5, 5 }, .{ 19.5, 9 }, .{ 15.5, 13 } } },
            .{ .line = &.{ .{ 19.5, 9 }, .{ 9.5, 9 }, .{ 6.5, 10 }, .{ 4.5, 12.5 }, .{ 4.5, 15.5 }, .{ 6.5, 18 }, .{ 9.5, 19 }, .{ 14, 19 } } },
        },
        .clock => &.{
            .{ .circle = .{ .c = .{ 12.5, 12.5 }, .r = 8 } },
            .{ .line = &.{ .{ 12.5, 8 }, .{ 12.5, 12.5 }, .{ 15.5, 14.5 } } },
            .{ .line = &.{ .{ 3, 7.5 }, .{ 4.5, 11 }, .{ 8, 9.8 } } },
        },
        .insert => &.{
            .{ .rrect = .{ .x = 3.5, .y = 3.5, .w = 17, .h = 17, .r = 4 } },
            .{ .line = &.{ .{ 12, 8 }, .{ 12, 16 } } },
            .{ .line = &.{ .{ 8, 12 }, .{ 16, 12 } } },
        },
        .chart => &.{
            .{ .line = &.{ .{ 4, 4 }, .{ 4, 20 }, .{ 20, 20 } } },
            .{ .line = &.{ .{ 8.5, 16 }, .{ 8.5, 12 } } },
            .{ .line = &.{ .{ 12.5, 16 }, .{ 12.5, 7 } } },
            .{ .line = &.{ .{ 16.5, 16 }, .{ 16.5, 10 } } },
        },
        .graph => &.{
            .{ .circle = .{ .c = .{ 6, 7 }, .r = 2.2 } },
            .{ .circle = .{ .c = .{ 18, 6 }, .r = 2.2 } },
            .{ .circle = .{ .c = .{ 12, 18 }, .r = 2.2 } },
            .{ .line = &.{ .{ 8.1, 7.6 }, .{ 15.8, 6.4 } } },
            .{ .line = &.{ .{ 7.2, 8.9 }, .{ 10.9, 16 } } },
            .{ .line = &.{ .{ 16.9, 7.9 }, .{ 13.1, 16 } } },
        },
        .check => &.{
            .{ .line = &.{ .{ 5, 12.5 }, .{ 10, 17.5 }, .{ 19, 7 } } },
        },
    };
}

pub const Painter = struct {
    gpa: std.mem.Allocator,
    verts: std.ArrayList([2]f32) = .empty,
    seg: std.ArrayList([2]f32) = .empty,
    pts: std.ArrayList(P) = .empty,

    pub fn deinit(p: *Painter) void {
        p.verts.deinit(p.gpa);
        p.seg.deinit(p.gpa);
        p.pts.deinit(p.gpa);
    }

    /// Draws `icon` in a size×size box at (x, y). `weight` is the stroke width in grid units.
    pub fn draw(p: *Painter, r: *gl.Renderer, icon: Icon, x: f32, y: f32, size: f32, col: theme.Color, weight: f32) void {
        p.verts.clearRetainingCapacity();
        const k = size / 24;
        for (shapes(icon)) |s| {
            p.pts.clearRetainingCapacity();
            var closed = false;
            switch (s) {
                .line => |l| p.pts.appendSlice(p.gpa, l) catch return,
                .loop => |l| {
                    p.pts.appendSlice(p.gpa, l) catch return;
                    closed = true;
                },
                .circle => |ci| {
                    var a: u32 = 0;
                    while (a < 32) : (a += 1) {
                        const t = @as(f32, @floatFromInt(a)) / 32 * std.math.tau;
                        p.pts.append(p.gpa, .{ ci.c[0] + ci.r * @cos(t), ci.c[1] + ci.r * @sin(t) }) catch return;
                    }
                    closed = true;
                },
                .rrect => |rr| {
                    const corners = [_][3]f32{
                        .{ rr.x + rr.w - rr.r, rr.y + rr.r, -0.25 },
                        .{ rr.x + rr.w - rr.r, rr.y + rr.h - rr.r, 0 },
                        .{ rr.x + rr.r, rr.y + rr.h - rr.r, 0.25 },
                        .{ rr.x + rr.r, rr.y + rr.r, 0.5 },
                    };
                    for (corners) |cc| {
                        var a: u32 = 0;
                        while (a <= 6) : (a += 1) {
                            const t = (cc[2] + @as(f32, @floatFromInt(a)) / 24) * std.math.tau;
                            p.pts.append(p.gpa, .{ cc[0] + rr.r * @cos(t), cc[1] + rr.r * @sin(t) }) catch return;
                        }
                    }
                    closed = true;
                },
            }
            const n = p.pts.items.len;
            const segs = if (closed) n else n - 1;
            var i: usize = 0;
            while (i < segs) : (i += 1) {
                const a = p.pts.items[i];
                const b = p.pts.items[(i + 1) % n];
                // one straight segment with round caps; caps overlap into round joins
                const two = [_]doc.Point{
                    .{ .x = a[0] * k, .y = a[1] * k, .p = 1 },
                    .{ .x = b[0] * k, .y = b[1] * k, .p = 1 },
                };
                // ink.mesh: pen radius = width * 0.5 * curve(1) = width * 0.625
                ink.mesh(p.gpa, &two, weight * k / 1.25, .pen, &p.seg) catch return;
                p.verts.appendSlice(p.gpa, p.seg.items) catch return;
            }
        }
        r.streamMesh(p.verts.items, x, y, 1, col, .solid);
    }
};
