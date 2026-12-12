const std = @import("std");
const c = @import("c");
const sys = @import("sys.zig");

const alloc = std.heap.c_allocator;

const Doc = ?*anyopaque;
const Page = ?*anyopaque;
const Bitmap = ?*anyopaque;
const SizeF = extern struct { w: f32, h: f32 };

const Api = struct {
    load: *const fn ([*:0]const u8, ?[*:0]const u8) callconv(.c) Doc,
    close: *const fn (Doc) callconv(.c) void,
    count: *const fn (Doc) callconv(.c) c_int,
    size: *const fn (Doc, c_int, *SizeF) callconv(.c) c_int,
    load_page: *const fn (Doc, c_int) callconv(.c) Page,
    close_page: *const fn (Page) callconv(.c) void,
    bmp_create: *const fn (c_int, c_int, c_int, ?*anyopaque, c_int) callconv(.c) Bitmap,
    bmp_fill: *const fn (Bitmap, c_int, c_int, c_int, c_int, u32) callconv(.c) c_int,
    bmp_destroy: *const fn (Bitmap) callconv(.c) void,
    render: *const fn (Bitmap, Page, c_int, c_int, c_int, c_int, c_int, c_int) callconv(.c) void,
    text_load: *const fn (Page) callconv(.c) ?*anyopaque,
    text_close: *const fn (?*anyopaque) callconv(.c) void,
    text_count: *const fn (?*anyopaque) callconv(.c) c_int,
    text_get: *const fn (?*anyopaque, c_int, c_int, [*]u16) callconv(.c) c_int,
};

const bitmap_bgrx = 3;
const flag_annot = 0x01;
const flag_reverse_bytes = 0x10;

var lock: c.pthread_mutex_t = std.mem.zeroes(c.pthread_mutex_t);
var api: ?Api = null;
var tried = false;
var cache: [2]struct { path: ?[:0]u8 = null, doc: Doc = null } = .{ .{}, .{} };

fn sym(h: ?*anyopaque, comptime T: type, name: [:0]const u8) ?T {
    const p = c.dlsym(h, name.ptr) orelse return null;
    return @ptrCast(p);
}

fn libPath(buf: []u8) ?[:0]const u8 {
    if (sys.getenv("LEKHA_PDFIUM")) |p| return std.fmt.bufPrintSentinel(buf, "{s}", .{p}, 0) catch null;
    const home = sys.getenv("HOME") orelse return null;
    return std.fmt.bufPrintSentinel(buf, "{s}/.local/opt/pdfium/lib/libpdfium.so", .{home}, 0) catch null;
}

fn ensure() ?*const Api {
    if (api) |*a| return a;
    if (tried) return null;
    tried = true;
    var pb: [1024]u8 = undefined;
    const h = blk: {
        if (libPath(&pb)) |p| if (c.dlopen(p.ptr, c.RTLD_NOW | c.RTLD_LOCAL)) |h| break :blk h;
        break :blk c.dlopen("libpdfium.so", c.RTLD_NOW | c.RTLD_LOCAL) orelse return null;
    };
    const init = sym(h, *const fn () callconv(.c) void, "FPDF_InitLibrary") orelse return null;
    api = .{
        .load = sym(h, @FieldType(Api, "load"), "FPDF_LoadDocument") orelse return null,
        .close = sym(h, @FieldType(Api, "close"), "FPDF_CloseDocument") orelse return null,
        .count = sym(h, @FieldType(Api, "count"), "FPDF_GetPageCount") orelse return null,
        .size = sym(h, @FieldType(Api, "size"), "FPDF_GetPageSizeByIndexF") orelse return null,
        .load_page = sym(h, @FieldType(Api, "load_page"), "FPDF_LoadPage") orelse return null,
        .close_page = sym(h, @FieldType(Api, "close_page"), "FPDF_ClosePage") orelse return null,
        .bmp_create = sym(h, @FieldType(Api, "bmp_create"), "FPDFBitmap_CreateEx") orelse return null,
        .bmp_fill = sym(h, @FieldType(Api, "bmp_fill"), "FPDFBitmap_FillRect") orelse return null,
        .bmp_destroy = sym(h, @FieldType(Api, "bmp_destroy"), "FPDFBitmap_Destroy") orelse return null,
        .render = sym(h, @FieldType(Api, "render"), "FPDF_RenderPageBitmap") orelse return null,
        .text_load = sym(h, @FieldType(Api, "text_load"), "FPDFText_LoadPage") orelse return null,
        .text_close = sym(h, @FieldType(Api, "text_close"), "FPDFText_ClosePage") orelse return null,
        .text_count = sym(h, @FieldType(Api, "text_count"), "FPDFText_CountChars") orelse return null,
        .text_get = sym(h, @FieldType(Api, "text_get"), "FPDFText_GetText") orelse return null,
    };
    init();
    return &api.?;
}

fn open(a: *const Api, path: []const u8) Doc {
    for (cache) |e| if (e.path) |p| if (std.mem.eql(u8, p, path)) return e.doc;
    const z = alloc.dupeSentinel(u8, path, 0) catch return null;
    const d = a.load(z.ptr, null) orelse {
        alloc.free(z);
        return null;
    };
    if (cache[1].path) |p| {
        a.close(cache[1].doc);
        alloc.free(p);
    }
    cache[1] = cache[0];
    cache[0] = .{ .path = z, .doc = d };
    return d;
}

pub fn available() bool {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    return ensure() != null;
}

pub const Info = struct { pages: u32, aspects: []u16 };

pub fn info(path: []const u8) !Info {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return error.NoPdfium;
    const d = open(a, path) orelse return error.BadPdf;
    const n = a.count(d);
    if (n <= 0) return error.BadPdf;
    const out = try alloc.alloc(u16, @intCast(n));
    for (out, 0..) |*o, i| {
        var sz: SizeF = .{ .w = 612, .h = 792 };
        _ = a.size(d, @intCast(i), &sz);
        o.* = @intFromFloat(std.math.clamp(sz.h / @max(sz.w, 1) * 10000, 1000, 60000));
    }
    return .{ .pages = @intCast(n), .aspects = out };
}

pub fn render(path: []const u8, page: u32, w: u32, h: u32) ![]u8 {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return error.NoPdfium;
    const d = open(a, path) orelse return error.BadPdf;
    const pg = a.load_page(d, @intCast(page)) orelse return error.BadPage;
    defer a.close_page(pg);
    const px = try alloc.alloc(u8, @as(usize, w) * h * 4);
    errdefer alloc.free(px);
    const bmp = a.bmp_create(@intCast(w), @intCast(h), bitmap_bgrx, px.ptr, @intCast(w * 4)) orelse return error.Bitmap;
    defer a.bmp_destroy(bmp);
    _ = a.bmp_fill(bmp, 0, 0, @intCast(w), @intCast(h), 0xFFFFFFFF);
    a.render(bmp, pg, 0, 0, @intCast(w), @intCast(h), 0, flag_annot | flag_reverse_bytes);
    var i: usize = 3;
    while (i < px.len) : (i += 4) px[i] = 255;
    return px;
}

pub const Job = struct { key: u64, path: []u8, page: u32, w: u32, h: u32 };
pub const Done = struct { key: u64, w: u32, h: u32, px: ?[]u8 };

pub const Worker = struct {
    mutex: c.pthread_mutex_t = undefined,
    cond: c.pthread_cond_t = undefined,
    jobs: std.ArrayList(Job) = .empty,
    done: std.ArrayList(Done) = .empty,
    busy: bool = false,
    quit: bool = false,
    started: bool = false,
    thread: c.pthread_t = undefined,

    fn start(wk: *Worker) bool {
        if (wk.started) return true;
        _ = c.pthread_mutex_init(&wk.mutex, null);
        _ = c.pthread_cond_init(&wk.cond, null);
        if (c.pthread_create(&wk.thread, null, run, wk) != 0) return false;
        wk.started = true;
        return true;
    }

    pub fn request(wk: *Worker, key: u64, path: []const u8, page: u32, w: u32, h: u32) void {
        if (!wk.start()) return;
        const p = alloc.dupe(u8, path) catch return;
        _ = c.pthread_mutex_lock(&wk.mutex);
        defer _ = c.pthread_mutex_unlock(&wk.mutex);
        for (wk.jobs.items) |j| if (j.key == key) {
            alloc.free(p);
            return;
        };
        wk.jobs.append(alloc, .{ .key = key, .path = p, .page = page, .w = w, .h = h }) catch {
            alloc.free(p);
            return;
        };
        _ = c.pthread_cond_signal(&wk.cond);
    }

    pub fn cancelExcept(wk: *Worker, keep: []const u64) void {
        if (!wk.started) return;
        _ = c.pthread_mutex_lock(&wk.mutex);
        defer _ = c.pthread_mutex_unlock(&wk.mutex);
        var i: usize = 0;
        while (i < wk.jobs.items.len) {
            const j = wk.jobs.items[i];
            if (std.mem.indexOfScalar(u64, keep, j.key) == null) {
                alloc.free(j.path);
                _ = wk.jobs.orderedRemove(i);
                wk.done.append(alloc, .{ .key = j.key, .w = 0, .h = 0, .px = null }) catch {};
            } else i += 1;
        }
    }

    pub fn busyNow(wk: *Worker) bool {
        if (!wk.started) return false;
        _ = c.pthread_mutex_lock(&wk.mutex);
        defer _ = c.pthread_mutex_unlock(&wk.mutex);
        return wk.busy or wk.jobs.items.len > 0 or wk.done.items.len > 0;
    }

    pub fn take(wk: *Worker, out: *std.ArrayList(Done)) void {
        if (!wk.started) return;
        _ = c.pthread_mutex_lock(&wk.mutex);
        defer _ = c.pthread_mutex_unlock(&wk.mutex);
        out.appendSlice(alloc, wk.done.items) catch return;
        wk.done.clearRetainingCapacity();
    }

    fn run(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
        const wk: *Worker = @ptrCast(@alignCast(arg.?));
        _ = c.pthread_mutex_lock(&wk.mutex);
        while (true) {
            while (wk.jobs.items.len == 0 and !wk.quit) _ = c.pthread_cond_wait(&wk.cond, &wk.mutex);
            if (wk.quit) break;
            const j = wk.jobs.pop().?;
            wk.busy = true;
            _ = c.pthread_mutex_unlock(&wk.mutex);
            const px = render(j.path, j.page, j.w, j.h) catch null;
            alloc.free(j.path);
            _ = c.pthread_mutex_lock(&wk.mutex);
            wk.busy = false;
            wk.done.append(alloc, .{ .key = j.key, .w = j.w, .h = j.h, .px = px }) catch if (px) |p| alloc.free(p);
        }
        _ = c.pthread_mutex_unlock(&wk.mutex);
        return null;
    }
};

pub var worker: Worker = .{};

pub fn allText(gpa: std.mem.Allocator, path: []const u8, out: *std.ArrayList(u8)) !void {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return error.NoPdfium;
    const d = open(a, path) orelse return error.BadPdf;
    const n = a.count(d);
    var k: c_int = 0;
    while (k < n) : (k += 1) {
        const pg = a.load_page(d, k) orelse continue;
        defer a.close_page(pg);
        const tp = a.text_load(pg) orelse continue;
        defer a.text_close(tp);
        const cnt = a.text_count(tp);
        if (cnt <= 0) continue;
        const buf = try gpa.alloc(u16, @as(usize, @intCast(cnt)) + 1);
        defer gpa.free(buf);
        const got = a.text_get(tp, 0, cnt, buf.ptr);
        if (got <= 1) continue;
        const utf8 = std.unicode.utf16LeToUtf8Alloc(gpa, buf[0..@as(usize, @intCast(got - 1))]) catch continue;
        defer gpa.free(utf8);
        for (utf8) |ch| try out.append(gpa, if (ch == '\r' or ch == 0) ' ' else ch);
        try out.append(gpa, '\n');
    }
}

pub fn freePixels(px: []u8) void {
    alloc.free(px);
}
