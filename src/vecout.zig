const std = @import("std");
const c = @import("c");
const theme = @import("theme.zig");

const Cr = opaque {};
const Surface = opaque {};
const FontFace = opaque {};
const Glyph = extern struct { index: c_ulong, x: f64, y: f64 };
const UserKey = extern struct { unused: c_int };

const Api = struct {
    pdf_create: *const fn ([*:0]const u8, f64, f64) callconv(.c) ?*Surface,
    pdf_meta: *const fn (*Surface, c_int, [*:0]const u8) callconv(.c) void,
    create: *const fn (*Surface) callconv(.c) ?*Cr,
    destroy: *const fn (*Cr) callconv(.c) void,
    surface_finish: *const fn (*Surface) callconv(.c) void,
    surface_destroy: *const fn (*Surface) callconv(.c) void,
    surface_status: *const fn (*Surface) callconv(.c) c_int,
    show_page: *const fn (*Cr) callconv(.c) void,
    save: *const fn (*Cr) callconv(.c) void,
    restore: *const fn (*Cr) callconv(.c) void,
    translate: *const fn (*Cr, f64, f64) callconv(.c) void,
    scale: *const fn (*Cr, f64, f64) callconv(.c) void,
    rgba: *const fn (*Cr, f64, f64, f64, f64) callconv(.c) void,
    rectangle: *const fn (*Cr, f64, f64, f64, f64) callconv(.c) void,
    arc: *const fn (*Cr, f64, f64, f64, f64, f64) callconv(.c) void,
    move_to: *const fn (*Cr, f64, f64) callconv(.c) void,
    line_to: *const fn (*Cr, f64, f64) callconv(.c) void,
    close_path: *const fn (*Cr) callconv(.c) void,
    new_path: *const fn (*Cr) callconv(.c) void,
    new_sub_path: *const fn (*Cr) callconv(.c) void,
    fill: *const fn (*Cr) callconv(.c) void,
    fill_preserve: *const fn (*Cr) callconv(.c) void,
    stroke: *const fn (*Cr) callconv(.c) void,
    line_width: *const fn (*Cr, f64) callconv(.c) void,
    fill_rule: *const fn (*Cr, c_int) callconv(.c) void,
    clip: *const fn (*Cr) callconv(.c) void,
    reset_clip: *const fn (*Cr) callconv(.c) void,
    ft_face: *const fn (c.FT_Face, c_int) callconv(.c) ?*FontFace,
    face_destroy: *const fn (*FontFace) callconv(.c) void,
    face_user_data: *const fn (*FontFace, *const UserKey, ?*anyopaque, ?*const fn (?*anyopaque) callconv(.c) void) callconv(.c) c_int,
    set_face: *const fn (*Cr, *FontFace) callconv(.c) void,
    font_size: *const fn (*Cr, f64) callconv(.c) void,
    show_glyphs: *const fn (*Cr, [*]const Glyph, c_int) callconv(.c) void,
    image_create: *const fn (c_int, c_int, c_int) callconv(.c) ?*Surface,
    image_data: *const fn (*Surface) callconv(.c) [*]u8,
    image_stride: *const fn (*Surface) callconv(.c) c_int,
    mark_dirty: *const fn (*Surface) callconv(.c) void,
    flush: *const fn (*Surface) callconv(.c) void,
    source_surface: *const fn (*Cr, *Surface, f64, f64) callconv(.c) void,
    paint_alpha: *const fn (*Cr, f64) callconv(.c) void,
    operator: *const fn (*Cr, c_int) callconv(.c) void,
};

var api: ?Api = null;
var tried = false;
var face_key: UserKey = .{ .unused = 0 };

fn sym(h: *anyopaque, comptime T: type, name: [:0]const u8) ?T {
    const p = c.dlsym(h, name.ptr) orelse return null;
    return @ptrCast(@alignCast(p));
}

fn ensure() ?Api {
    if (api) |a| return a;
    if (tried) return null;
    tried = true;
    const h = c.dlopen("libcairo.so.2", c.RTLD_NOW | c.RTLD_LOCAL) orelse return null;
    var a: Api = undefined;
    inline for (.{
        .{ "pdf_create", "cairo_pdf_surface_create" },     .{ "pdf_meta", "cairo_pdf_surface_set_metadata" },
        .{ "create", "cairo_create" },                     .{ "destroy", "cairo_destroy" },
        .{ "surface_finish", "cairo_surface_finish" },     .{ "surface_destroy", "cairo_surface_destroy" },
        .{ "surface_status", "cairo_surface_status" },     .{ "show_page", "cairo_show_page" },
        .{ "save", "cairo_save" },                         .{ "restore", "cairo_restore" },
        .{ "translate", "cairo_translate" },               .{ "scale", "cairo_scale" },
        .{ "rgba", "cairo_set_source_rgba" },              .{ "rectangle", "cairo_rectangle" },
        .{ "arc", "cairo_arc" },                           .{ "move_to", "cairo_move_to" },
        .{ "line_to", "cairo_line_to" },                   .{ "close_path", "cairo_close_path" },
        .{ "new_path", "cairo_new_path" },                 .{ "new_sub_path", "cairo_new_sub_path" },
        .{ "fill", "cairo_fill" },                         .{ "fill_preserve", "cairo_fill_preserve" },
        .{ "stroke", "cairo_stroke" },                     .{ "line_width", "cairo_set_line_width" },
        .{ "fill_rule", "cairo_set_fill_rule" },           .{ "clip", "cairo_clip" },
        .{ "reset_clip", "cairo_reset_clip" },             .{ "ft_face", "cairo_ft_font_face_create_for_ft_face" },
        .{ "face_destroy", "cairo_font_face_destroy" },    .{ "face_user_data", "cairo_font_face_set_user_data" },
        .{ "set_face", "cairo_set_font_face" },            .{ "font_size", "cairo_set_font_size" },
        .{ "show_glyphs", "cairo_show_glyphs" },           .{ "image_create", "cairo_image_surface_create" },
        .{ "image_data", "cairo_image_surface_get_data" }, .{ "image_stride", "cairo_image_surface_get_stride" },
        .{ "mark_dirty", "cairo_surface_mark_dirty" },     .{ "flush", "cairo_surface_flush" },
        .{ "source_surface", "cairo_set_source_surface" }, .{ "paint_alpha", "cairo_paint_with_alpha" },
        .{ "operator", "cairo_set_operator" },
    }) |pair| {
        @field(a, pair[0]) = sym(h, @FieldType(Api, pair[0]), pair[1]) orelse return null;
    }
    api = a;
    return a;
}

pub fn available() bool {
    return ensure() != null;
}

fn doneFace(p: ?*anyopaque) callconv(.c) void {
    _ = c.FT_Done_Face(@ptrCast(@alignCast(p)));
}

pub const Doc = struct {
    gpa: std.mem.Allocator,
    a: Api,
    surface: *Surface,
    cr: *Cr,
    lib: c.FT_Library,
    faces: std.AutoHashMapUnmanaged(u64, *FontFace) = .empty,
    glyphs: std.ArrayList(Glyph) = .empty,
    clipped: bool = false,

    pub fn open(gpa: std.mem.Allocator, path: [:0]const u8, w_pt: f64, h_pt: f64, title: [:0]const u8, lib: c.FT_Library) !*Doc {
        const a = ensure() orelse return error.NoCairo;
        const s = a.pdf_create(path.ptr, w_pt, h_pt) orelse return error.Cairo;
        if (a.surface_status(s) != 0) {
            a.surface_destroy(s);
            return error.Cairo;
        }
        a.pdf_meta(s, 0, title.ptr);
        a.pdf_meta(s, 4, "lekha");
        const cr = a.create(s) orelse {
            a.surface_destroy(s);
            return error.Cairo;
        };
        const d = try gpa.create(Doc);
        d.* = .{ .gpa = gpa, .a = a, .surface = s, .cr = cr, .lib = lib };
        return d;
    }

    pub fn close(d: *Doc) bool {
        const a = d.a;
        a.destroy(d.cr);
        var it = d.faces.valueIterator();
        while (it.next()) |f| a.face_destroy(f.*);
        d.faces.deinit(d.gpa);
        d.glyphs.deinit(d.gpa);
        a.surface_finish(d.surface);
        const ok = a.surface_status(d.surface) == 0;
        a.surface_destroy(d.surface);
        d.gpa.destroy(d);
        return ok;
    }

    pub fn beginPage(d: *Doc, margin: f64, k: f64, cw: f64, ch: f64, top: f64, bg: theme.Color, w_pt: f64, h_pt: f64) void {
        d.beginPageAt(margin, margin, k, 0, top, cw, ch, bg, w_pt, h_pt);
    }

    pub fn beginPageAt(d: *Doc, mx: f64, my: f64, k: f64, left: f64, top: f64, cw: f64, ch: f64, bg: theme.Color, w_pt: f64, h_pt: f64) void {
        const a = d.a;
        a.save(d.cr);
        if (bg.a > 0) {
            d.color(bg);
            a.rectangle(d.cr, 0, 0, w_pt, h_pt);
            a.fill(d.cr);
        }
        a.translate(d.cr, mx, my);
        a.scale(d.cr, k, k);
        a.rectangle(d.cr, -mx / k, 0, cw + 2 * mx / k, ch);
        a.clip(d.cr);
        a.translate(d.cr, -left, -top);
    }

    /// How what follows mixes with what is below: a `doc.Blend` by number.
    pub fn blend(d: *Doc, mode: u8) void {
        const ops = [_]c_int{ 2, 14, 15, 12 }; // over, multiply, screen, add
        d.a.operator(d.cr, ops[@min(mode, ops.len - 1)]);
    }

    pub fn endPage(d: *Doc) void {
        d.a.restore(d.cr);
        d.a.show_page(d.cr);
    }

    fn color(d: *Doc, col: theme.Color) void {
        d.a.rgba(d.cr, col.r, col.g, col.b, col.a);
    }

    fn rounded(d: *Doc, x: f64, y: f64, w: f64, h: f64, r_in: f64) void {
        const a = d.a;
        const r = @max(0, @min(r_in, @min(w, h) / 2));
        if (r < 0.01) return a.rectangle(d.cr, x, y, w, h);
        a.new_sub_path(d.cr);
        a.arc(d.cr, x + w - r, y + r, r, -std.math.pi / 2.0, 0);
        a.arc(d.cr, x + w - r, y + h - r, r, 0, std.math.pi / 2.0);
        a.arc(d.cr, x + r, y + h - r, r, std.math.pi / 2.0, std.math.pi);
        a.arc(d.cr, x + r, y + r, r, std.math.pi, 1.5 * std.math.pi);
        a.close_path(d.cr);
    }

    pub fn rect(d: *Doc, x: f32, y: f32, w: f32, h: f32, fill: theme.Color, radius: f32, line: ?theme.Color, lw: f32) void {
        if (w <= 0 or h <= 0) return;
        const stroked = line != null and lw > 0 and line.?.a > 0;
        if (fill.a <= 0 and !stroked) return;
        const a = d.a;
        a.new_path(d.cr);
        const k: f32 = if (stroked) lw / 2 else 0;
        d.rounded(x + k, y + k, w - 2 * k, h - 2 * k, radius - k);
        if (fill.a > 0) {
            d.color(fill);
            if (stroked) a.fill_preserve(d.cr) else a.fill(d.cr);
        }
        if (stroked) {
            d.color(line.?);
            a.line_width(d.cr, lw);
            a.stroke(d.cr);
        }
    }

    pub fn fillPoly(d: *Doc, pts: []const [2]f32, tx: f32, ty: f32, col: theme.Color) void {
        if (col.a <= 0 or pts.len < 3) return;
        const a = d.a;
        a.new_path(d.cr);
        a.move_to(d.cr, tx + pts[0][0], ty + pts[0][1]);
        for (pts[1..]) |pt| a.line_to(d.cr, tx + pt[0], ty + pt[1]);
        a.close_path(d.cr);
        a.fill_rule(d.cr, 0);
        d.color(col);
        a.fill(d.cr);
    }

    pub fn mesh(d: *Doc, verts: []const [2]f32, tx: f32, ty: f32, k: f32, col: theme.Color) void {
        if (col.a <= 0 or verts.len < 3) return;
        const a = d.a;
        a.new_path(d.cr);
        var i: usize = 0;
        while (i + 2 < verts.len) : (i += 3) {
            var p0 = verts[i];
            var p1 = verts[i + 1];
            const p2 = verts[i + 2];
            const cross = (p1[0] - p0[0]) * (p2[1] - p0[1]) - (p1[1] - p0[1]) * (p2[0] - p0[0]);
            if (@abs(cross) < 1e-6) continue;
            if (cross < 0) std.mem.swap([2]f32, &p0, &p1);
            a.move_to(d.cr, tx + p0[0] * k, ty + p0[1] * k);
            a.line_to(d.cr, tx + p1[0] * k, ty + p1[1] * k);
            a.line_to(d.cr, tx + p2[0] * k, ty + p2[1] * k);
            a.close_path(d.cr);
        }
        a.fill_rule(d.cr, 0);
        d.color(col);
        a.fill(d.cr);
    }

    pub fn glyphRun(d: *Doc, path: [:0]const u8, index: c_long, size: f32, ids: []const u32, xs: []const [2]f32, col: theme.Color) void {
        if (ids.len == 0 or col.a <= 0) return;
        const a = d.a;
        const key = std.hash.Wyhash.hash(@bitCast(index), path);
        const face = d.faces.get(key) orelse blk: {
            var ft: c.FT_Face = null;
            if (c.FT_New_Face(d.lib, path.ptr, index, &ft) != 0) return;
            const f = a.ft_face(ft, 0) orelse {
                _ = c.FT_Done_Face(ft);
                return;
            };
            _ = a.face_user_data(f, &face_key, ft, doneFace);
            d.faces.put(d.gpa, key, f) catch {};
            break :blk f;
        };
        d.glyphs.clearRetainingCapacity();
        for (ids, xs) |g, p| d.glyphs.append(d.gpa, .{ .index = g, .x = p[0], .y = p[1] }) catch return;
        a.set_face(d.cr, face);
        a.font_size(d.cr, size);
        d.color(col);
        a.show_glyphs(d.cr, d.glyphs.items.ptr, @intCast(d.glyphs.items.len));
    }

    pub fn image(d: *Doc, x: f32, y: f32, w: f32, h: f32, rgba: []const u8, pw: u32, ph: u32, radius: f32, opacity: f32) void {
        const a = d.a;
        const s = a.image_create(0, @intCast(pw), @intCast(ph)) orelse return;
        defer a.surface_destroy(s);
        a.flush(s);
        const data = a.image_data(s);
        const stride: usize = @intCast(a.image_stride(s));
        for (0..ph) |row| {
            for (0..pw) |col| {
                const src = rgba[(row * pw + col) * 4 ..][0..4];
                const al: u32 = src[3];
                const dst = data[row * stride + col * 4 ..][0..4];
                dst[0] = @intCast(@as(u32, src[2]) * al / 255);
                dst[1] = @intCast(@as(u32, src[1]) * al / 255);
                dst[2] = @intCast(@as(u32, src[0]) * al / 255);
                dst[3] = src[3];
            }
        }
        a.mark_dirty(s);
        a.save(d.cr);
        a.new_path(d.cr);
        d.rounded(x, y, w, h, radius);
        a.clip(d.cr);
        a.translate(d.cr, x, y);
        a.scale(d.cr, w / @as(f64, @floatFromInt(pw)), h / @as(f64, @floatFromInt(ph)));
        a.source_surface(d.cr, s, 0, 0);
        a.paint_alpha(d.cr, opacity);
        a.restore(d.cr);
    }
};
