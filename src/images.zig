//! Pictures in notes: PNG files kept inside the note's directory ("<id>.png"), shown by image
//! blocks. Decoded once per note visit and kept as GPU textures (premultiplied, mipmapped, so a
//! big screenshot scales down cleanly).
const std = @import("std");
const c = @import("c");
const sys = @import("sys.zig");
const pdf = @import("pdf.zig");

pub const Img = struct {
    tex: c.GLuint = 0,
    w: u32 = 0,
    h: u32 = 0,
    failed: bool = false,
    pending: bool = false,
    pdf: bool = false,
    last: u32 = 0,
    /// which page of which PDF, for pages
    id: u64 = 0,
    page: u16 = 0,
};

pub const png_magic = "\x89PNG\r\n\x1a\n";

pub fn fileName(buf: []u8, dir: []const u8, id: u64) ![]u8 {
    return std.fmt.bufPrint(buf, "{s}/{x:0>16}.png", .{ dir, id });
}

pub fn pdfName(buf: []u8, dir: []const u8, id: u64) ![]u8 {
    return std.fmt.bufPrint(buf, "{s}/{x:0>16}.pdf", .{ dir, id });
}

pub const pdf_budget: usize = 192 << 20;

pub const Images = struct {
    gpa: std.mem.Allocator,
    map: std.AutoHashMapUnmanaged(u64, Img) = .empty,
    frame: u32 = 0,
    pdf_bytes: usize = 0,
    wanted: std.ArrayList(u64) = .empty,
    done: std.ArrayList(pdf.Done) = .empty,
    /// PDF pages in the theme's colours; null: as the file has them
    look: pdf.Look = .{},
    /// set false in tests without a GL context
    gpu: bool = true,

    pub fn deinit(im: *Images) void {
        im.clear();
        im.map.deinit(im.gpa);
        im.wanted.deinit(im.gpa);
        im.done.deinit(std.heap.c_allocator);
    }

    fn pageKey(id: u64, page: u16, w: u32, look: pdf.Look) u64 {
        var h = std.hash.Wyhash.init(0x6c656b6861);
        h.update(std.mem.asBytes(&id));
        h.update(std.mem.asBytes(&page));
        h.update(std.mem.asBytes(&w));
        h.update(&.{@intFromBool(look.lcd)});
        if (look.tint) |t| {
            h.update(&t.paper);
            h.update(&t.text);
        }
        return h.final() | 1;
    }

    pub fn getPage(im: *Images, dir: []const u8, id: u64, page: u16, w: u32, h: u32) *const Img {
        const key = pageKey(id, page, w, im.look);
        im.wanted.append(im.gpa, key) catch {};
        const gop = im.map.getOrPut(im.gpa, key) catch return &failed_img;
        if (gop.found_existing) {
            gop.value_ptr.last = im.frame;
            return gop.value_ptr;
        }
        gop.value_ptr.* = .{ .w = w, .h = h, .pending = true, .pdf = true, .last = im.frame, .id = id, .page = page };
        var pb: [4096]u8 = undefined;
        const path = pdfName(&pb, dir, id) catch {
            gop.value_ptr.failed = true;
            return gop.value_ptr;
        };
        if (w == 0 or h == 0 or w > 8192 or h > 16384) {
            gop.value_ptr.failed = true;
            return gop.value_ptr;
        }
        pdf.worker.request(key, path, page - 1, w, h, im.look);
        return gop.value_ptr;
    }

    /// The same page as it was last drawn, at another zoom or in other colours: shown until the
    /// right one is ready, so a page never blinks to blank.
    pub fn standIn(im: *Images, id: u64, page: u16) ?*const Img {
        var best: ?*Img = null;
        var it = im.map.valueIterator();
        while (it.next()) |v| {
            if (!v.pdf or v.tex == 0 or v.id != id or v.page != page) continue;
            if (best == null or v.last > best.?.last) best = v;
        }
        if (best) |b| b.last = im.frame;
        return best;
    }

    pub fn poll(im: *Images) bool {
        im.done.clearRetainingCapacity();
        pdf.worker.take(&im.done);
        var any = false;
        for (im.done.items) |dn| {
            defer if (dn.px) |p| std.heap.c_allocator.free(p);
            const img = im.map.getPtr(dn.key) orelse continue;
            any = true;
            if (dn.w == 0) {
                _ = im.map.remove(dn.key);
                continue;
            }
            img.pending = false;
            const px = dn.px orelse {
                img.failed = true;
                continue;
            };
            if (!im.gpu) continue;
            c.glGenTextures(1, &img.tex);
            c.glBindTexture(c.GL_TEXTURE_2D, img.tex);
            c.glPixelStorei(c.GL_UNPACK_ALIGNMENT, 4);
            c.glTexImage2D(c.GL_TEXTURE_2D, 0, c.GL_RGBA8, @intCast(dn.w), @intCast(dn.h), 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, px.ptr);
            c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, c.GL_LINEAR);
            c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, c.GL_LINEAR);
            c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, c.GL_CLAMP_TO_EDGE);
            c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, c.GL_CLAMP_TO_EDGE);
            im.pdf_bytes += @as(usize, dn.w) * dn.h * 4;
        }
        return any;
    }

    pub fn busy(im: *const Images) bool {
        _ = im;
        return pdf.worker.busyNow();
    }

    pub fn endFrame(im: *Images) void {
        pdf.worker.cancelExcept(im.wanted.items);
        im.wanted.clearRetainingCapacity();
        im.frame +%= 1;
        while (im.pdf_bytes > pdf_budget) {
            var victim: ?u64 = null;
            var oldest: u32 = std.math.maxInt(u32);
            var it = im.map.iterator();
            while (it.next()) |e| {
                const v = e.value_ptr;
                if (!v.pdf or v.tex == 0 or v.last + 1 >= im.frame) continue;
                if (v.last < oldest) {
                    oldest = v.last;
                    victim = e.key_ptr.*;
                }
            }
            const k = victim orelse break;
            const v = im.map.getPtr(k).?;
            if (im.gpu) c.glDeleteTextures(1, &v.tex);
            im.pdf_bytes -|= @as(usize, v.w) * v.h * 4;
            _ = im.map.remove(k);
        }
    }

    /// Frees every texture (on switching notes).
    pub fn invalidatePdf(im: *Images) void {
        var keys: std.ArrayList(u64) = .empty;
        defer keys.deinit(im.gpa);
        var it = im.map.iterator();
        while (it.next()) |e| if (e.value_ptr.pdf) keys.append(im.gpa, e.key_ptr.*) catch {};
        for (keys.items) |k| {
            if (im.map.getPtr(k)) |v| {
                if (v.tex != 0 and im.gpu) c.glDeleteTextures(1, &v.tex);
                im.pdf_bytes -|= @as(usize, v.w) * v.h * 4;
                _ = im.map.remove(k);
            }
        }
        pdf.worker.cancelExcept(&.{});
    }

    pub fn clear(im: *Images) void {
        var it = im.map.valueIterator();
        while (it.next()) |img| if (img.tex != 0 and im.gpu) c.glDeleteTextures(1, &img.tex);
        im.map.clearRetainingCapacity();
        im.pdf_bytes = 0;
        pdf.worker.cancelExcept(&.{});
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
