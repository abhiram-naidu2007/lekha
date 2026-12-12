//! Pictures in notes: PNG files kept inside the note's directory ("<id>.png"), shown by image
//! blocks. Decoded once per note visit and kept as GPU textures (premultiplied, mipmapped, so a
//! big screenshot scales down cleanly).
const std = @import("std");
const c = @import("c");
const sys = @import("sys.zig");

pub const Img = struct {
    tex: c.GLuint = 0,
    w: u32 = 0,
    h: u32 = 0,
    failed: bool = false,
};

pub const png_magic = "\x89PNG\r\n\x1a\n";

pub fn fileName(buf: []u8, dir: []const u8, id: u64) ![]u8 {
    return std.fmt.bufPrint(buf, "{s}/{x:0>16}.png", .{ dir, id });
}

pub const Images = struct {
    gpa: std.mem.Allocator,
    map: std.AutoHashMapUnmanaged(u64, Img) = .empty,
    /// set false in tests without a GL context
    gpu: bool = true,

    pub fn deinit(im: *Images) void {
        im.clear();
        im.map.deinit(im.gpa);
    }

    /// Frees every texture (on switching notes).
    pub fn clear(im: *Images) void {
        var it = im.map.valueIterator();
        while (it.next()) |img| if (img.tex != 0 and im.gpu) c.glDeleteTextures(1, &img.tex);
        im.map.clearRetainingCapacity();
    }

    /// The picture `id` of the note in `dir`, loading it on first use.
    pub fn get(im: *Images, dir: []const u8, id: u64) *const Img {
        const gop = im.map.getOrPut(im.gpa, id) catch return &failed_img;
        if (gop.found_existing) return gop.value_ptr;
        gop.value_ptr.* = im.load(dir, id) catch .{ .failed = true };
        return gop.value_ptr;
    }

    fn load(im: *Images, dir: []const u8, id: u64) !Img {
        var pb: [4096]u8 = undefined;
        const path = try fileName(&pb, dir, id);
        const data = try sys.readFile(im.gpa, path, 256 << 20);
        defer im.gpa.free(data);
        var img: c.png_image = std.mem.zeroes(c.png_image);
        img.version = c.PNG_IMAGE_VERSION;
        if (c.png_image_begin_read_from_memory(&img, data.ptr, data.len) == 0) return error.Png;
        img.format = c.PNG_FORMAT_RGBA;
        const w: u32 = img.width;
        const h: u32 = img.height;
        if (w == 0 or h == 0 or w > 16384 or h > 16384) {
            c.png_image_free(&img);
            return error.Size;
        }
        const px = try im.gpa.alloc(u8, @as(usize, w) * h * 4);
        defer im.gpa.free(px);
        if (c.png_image_finish_read(&img, null, px.ptr, 0, null) == 0) return error.Png;
        // premultiply (the renderer blends premultiplied colour)
        var i: usize = 0;
        while (i < px.len) : (i += 4) {
            const a: u32 = px[i + 3];
            if (a == 255) continue;
            px[i] = @intCast((@as(u32, px[i]) * a + 127) / 255);
            px[i + 1] = @intCast((@as(u32, px[i + 1]) * a + 127) / 255);
            px[i + 2] = @intCast((@as(u32, px[i + 2]) * a + 127) / 255);
        }
        var out: Img = .{ .w = w, .h = h };
        if (!im.gpu) return out;
        c.glGenTextures(1, &out.tex);
        c.glBindTexture(c.GL_TEXTURE_2D, out.tex);
        c.glPixelStorei(c.GL_UNPACK_ALIGNMENT, 4);
        c.glTexImage2D(c.GL_TEXTURE_2D, 0, c.GL_RGBA8, @intCast(w), @intCast(h), 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, px.ptr);
        c.glGenerateMipmap(c.GL_TEXTURE_2D);
        c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, c.GL_LINEAR_MIPMAP_LINEAR);
        c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, c.GL_LINEAR);
        c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, c.GL_CLAMP_TO_EDGE);
        c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, c.GL_CLAMP_TO_EDGE);
        c.glBindTexture(c.GL_TEXTURE_2D, 0);
        return out;
    }
};

const failed_img: Img = .{ .failed = true };

test "png round trip through a note directory" {
    const gpa = std.testing.allocator;
    var dir_buf: [128]u8 = undefined;
    const dir = try std.fmt.bufPrint(&dir_buf, "/tmp/lekha-img-test-{x}", .{sys.newId()});
    try sys.makePath(dir);
    // a 3x2 PNG written by libpng
    var px: [3 * 2 * 4]u8 = undefined;
    for (&px, 0..) |*p, i| p.* = @intCast((i * 37) % 256);
    var w: c.png_image = std.mem.zeroes(c.png_image);
    w.version = c.PNG_IMAGE_VERSION;
    w.width = 3;
    w.height = 2;
    w.format = c.PNG_FORMAT_RGBA;
    var pb: [256]u8 = undefined;
    const path = try fileName(&pb, dir, 42);
    var zb: [260]u8 = undefined;
    const z = try std.fmt.bufPrintSentinel(&zb, "{s}", .{path}, 0);
    try std.testing.expect(c.png_image_write_to_file(&w, z.ptr, 0, &px, 0, null) != 0);
    var im: Images = .{ .gpa = gpa, .gpu = false };
    defer im.deinit();
    const img = im.get(dir, 42);
    try std.testing.expect(!img.failed);
    try std.testing.expectEqual(@as(u32, 3), img.w);
    try std.testing.expect(im.get(dir, 43).failed);
    _ = c.unlink(z.ptr);
    _ = c.rmdir(try std.fmt.bufPrintSentinel(&zb, "{s}", .{dir}, 0));
}
