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
    text_char_at: ?*const fn (?*anyopaque, f64, f64, f64, f64) callconv(.c) c_int = null,
    text_count_rects: ?*const fn (?*anyopaque, c_int, c_int) callconv(.c) c_int = null,
    text_get_rect: ?*const fn (?*anyopaque, c_int, *f64, *f64, *f64, *f64) callconv(.c) c_int = null,
    text_find_start: ?*const fn (?*anyopaque, [*]const u16, c_ulong, c_int) callconv(.c) ?*anyopaque = null,
    text_find_next: ?*const fn (?*anyopaque) callconv(.c) c_int = null,
    text_find_close: ?*const fn (?*anyopaque) callconv(.c) void = null,
    text_sch_idx: ?*const fn (?*anyopaque) callconv(.c) c_int = null,
    text_sch_cnt: ?*const fn (?*anyopaque) callconv(.c) c_int = null,
    doc_new: ?*const fn () callconv(.c) Doc = null,
    page_new: ?*const fn (Doc, c_int, f64, f64) callconv(.c) Page = null,
    xobj_from_page: ?*const fn (Doc, Doc, c_int) callconv(.c) ?*anyopaque = null,
    xobj_close: ?*const fn (?*anyopaque) callconv(.c) void = null,
    form_from_xobj: ?*const fn (?*anyopaque) callconv(.c) ?*anyopaque = null,
    page_insert_obj: ?*const fn (Page, ?*anyopaque) callconv(.c) void = null,
    obj_bounds: ?*const fn (?*anyopaque, *f32, *f32, *f32, *f32) callconv(.c) c_int = null,
    obj_xform: ?*const fn (?*anyopaque, f64, f64, f64, f64, f64, f64) callconv(.c) void = null,
    page_gen: ?*const fn (Page) callconv(.c) c_int = null,
    save_copy: ?*const fn (Doc, *FileWrite, c_ulong) callconv(.c) c_int = null,
};

const FileWrite = extern struct {
    version: c_int = 1,
    write_block: *const fn (*FileWrite, ?*const anyopaque, c_ulong) callconv(.c) c_int,
    file: *c.FILE,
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
        .text_char_at = sym(h, *const fn (?*anyopaque, f64, f64, f64, f64) callconv(.c) c_int, "FPDFText_GetCharIndexAtPos"),
        .text_count_rects = sym(h, *const fn (?*anyopaque, c_int, c_int) callconv(.c) c_int, "FPDFText_CountRects"),
        .text_get_rect = sym(h, *const fn (?*anyopaque, c_int, *f64, *f64, *f64, *f64) callconv(.c) c_int, "FPDFText_GetRect"),
        .text_find_start = sym(h, *const fn (?*anyopaque, [*]const u16, c_ulong, c_int) callconv(.c) ?*anyopaque, "FPDFText_FindStart"),
        .text_find_next = sym(h, *const fn (?*anyopaque) callconv(.c) c_int, "FPDFText_FindNext"),
        .text_find_close = sym(h, *const fn (?*anyopaque) callconv(.c) void, "FPDFText_FindClose"),
        .text_sch_idx = sym(h, *const fn (?*anyopaque) callconv(.c) c_int, "FPDFText_GetSchResultIndex"),
        .text_sch_cnt = sym(h, *const fn (?*anyopaque) callconv(.c) c_int, "FPDFText_GetSchCount"),
        .doc_new = sym(h, *const fn () callconv(.c) Doc, "FPDF_CreateNewDocument"),
        .page_new = sym(h, *const fn (Doc, c_int, f64, f64) callconv(.c) Page, "FPDFPage_New"),
        .xobj_from_page = sym(h, *const fn (Doc, Doc, c_int) callconv(.c) ?*anyopaque, "FPDF_NewXObjectFromPage"),
        .xobj_close = sym(h, *const fn (?*anyopaque) callconv(.c) void, "FPDF_CloseXObject"),
        .form_from_xobj = sym(h, *const fn (?*anyopaque) callconv(.c) ?*anyopaque, "FPDF_NewFormObjectFromXObject"),
        .page_insert_obj = sym(h, *const fn (Page, ?*anyopaque) callconv(.c) void, "FPDFPage_InsertObject"),
        .obj_bounds = sym(h, *const fn (?*anyopaque, *f32, *f32, *f32, *f32) callconv(.c) c_int, "FPDFPageObj_GetBounds"),
        .obj_xform = sym(h, *const fn (?*anyopaque, f64, f64, f64, f64, f64, f64) callconv(.c) void, "FPDFPageObj_Transform"),
        .page_gen = sym(h, *const fn (Page) callconv(.c) c_int, "FPDFPage_GenerateContent"),
        .save_copy = sym(h, *const fn (Doc, *FileWrite, c_ulong) callconv(.c) c_int, "FPDF_SaveAsCopy"),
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

pub const TextBox = struct { x0: f32, y0: f32, x1: f32, y1: f32 };

pub fn hitChar(path: []const u8, page: u32, nx: f32, ny: f32) ?u32 {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return null;
    const f_at = a.text_char_at orelse return null;
    const d = open(a, path) orelse return null;
    var sz: SizeF = .{ .w = 612, .h = 792 };
    _ = a.size(d, @intCast(page), &sz);
    const pg = a.load_page(d, @intCast(page)) orelse return null;
    defer a.close_page(pg);
    const tp = a.text_load(pg) orelse return null;
    defer a.text_close(tp);
    const idx = f_at(tp, @as(f64, nx) * sz.w, @as(f64, 1.0 - ny) * sz.h, 10.0, 10.0);
    if (idx < 0) return null;
    return @intCast(idx);
}

fn isWordChar(ch: u16) bool {
    return (ch >= 'a' and ch <= 'z') or (ch >= 'A' and ch <= 'Z') or (ch >= '0' and ch <= '9') or ch == '_' or ch == '\'';
}

pub fn wordRange(gpa: std.mem.Allocator, path: []const u8, page: u32, idx: u32) [2]u32 {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return .{ idx, idx + 1 };
    const d = open(a, path) orelse return .{ idx, idx + 1 };
    const pg = a.load_page(d, @intCast(page)) orelse return .{ idx, idx + 1 };
    defer a.close_page(pg);
    const tp = a.text_load(pg) orelse return .{ idx, idx + 1 };
    defer a.text_close(tp);
    const cnt = a.text_count(tp);
    if (cnt <= 0 or idx >= @as(u32, @intCast(cnt))) return .{ idx, idx + 1 };
    const buf = gpa.alloc(u16, @as(usize, @intCast(cnt)) + 1) catch return .{ idx, idx + 1 };
    defer gpa.free(buf);
    const got = a.text_get(tp, 0, cnt, buf.ptr);
    if (got <= 1) return .{ idx, idx + 1 };
    const n: usize = @intCast(got - 1);
    if (idx >= n) return .{ idx, idx + 1 };
    var lo: usize = idx;
    var hi: usize = idx + 1;
    if (isWordChar(buf[idx])) {
        while (lo > 0 and isWordChar(buf[lo - 1])) lo -= 1;
        while (hi < n and isWordChar(buf[hi])) hi += 1;
    }
    return .{ @intCast(lo), @intCast(hi) };
}

fn appendRangeRects(gpa: std.mem.Allocator, a: *const Api, tp: ?*anyopaque, sz: SizeF, start: u32, end: u32, out: *std.ArrayList(TextBox)) void {
    const f_cnt = a.text_count_rects orelse return;
    const f_get = a.text_get_rect orelse return;
    if (end <= start) return;
    const nr = f_cnt(tp, @intCast(start), @intCast(end - start));
    var r: c_int = 0;
    while (r < nr) : (r += 1) {
        var left: f64 = 0;
        var top: f64 = 0;
        var right: f64 = 0;
        var bottom: f64 = 0;
        if (f_get(tp, r, &left, &top, &right, &bottom) == 0) continue;
        const x0: f32 = std.math.clamp(@as(f32, @floatCast(left / sz.w)), 0, 1);
        const y0: f32 = std.math.clamp(@as(f32, @floatCast(1.0 - top / sz.h)), 0, 1);
        const x1: f32 = std.math.clamp(@as(f32, @floatCast(right / sz.w)), 0, 1);
        const y1: f32 = std.math.clamp(@as(f32, @floatCast(1.0 - bottom / sz.h)), 0, 1);
        if (x1 > x0 and y1 > y0) out.append(gpa, .{ .x0 = x0, .y0 = y0, .x1 = x1, .y1 = y1 }) catch return;
    }
}

pub fn textRects(gpa: std.mem.Allocator, path: []const u8, page: u32, start: u32, end: u32, out: *std.ArrayList(TextBox)) void {
    out.clearRetainingCapacity();
    if (end <= start) return;
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return;
    const d = open(a, path) orelse return;
    var sz: SizeF = .{ .w = 612, .h = 792 };
    _ = a.size(d, @intCast(page), &sz);
    const pg = a.load_page(d, @intCast(page)) orelse return;
    defer a.close_page(pg);
    const tp = a.text_load(pg) orelse return;
    defer a.text_close(tp);
    appendRangeRects(gpa, a, tp, sz, start, end, out);
}

pub fn textSlice(gpa: std.mem.Allocator, path: []const u8, page: u32, start: u32, end: u32) ![]u8 {
    if (end <= start) return gpa.dupe(u8, "");
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return error.NoPdfium;
    const d = open(a, path) orelse return error.BadPdf;
    const pg = a.load_page(d, @intCast(page)) orelse return error.BadPage;
    defer a.close_page(pg);
    const tp = a.text_load(pg) orelse return error.BadPage;
    defer a.text_close(tp);
    const count = end - start;
    const buf = try gpa.alloc(u16, count + 1);
    defer gpa.free(buf);
    const got = a.text_get(tp, @intCast(start), @intCast(count), buf.ptr);
    if (got <= 1) return gpa.dupe(u8, "");
    const raw = try std.unicode.utf16LeToUtf8Alloc(gpa, buf[0..@as(usize, @intCast(got - 1))]);
    defer gpa.free(raw);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    for (raw) |ch| {
        if (ch == '\r') continue;
        try out.append(gpa, if (ch == 0) ' ' else ch);
    }
    return out.toOwnedSlice(gpa);
}

pub fn findRects(gpa: std.mem.Allocator, path: []const u8, page: u32, query: []const u8, out: *std.ArrayList(TextBox)) void {
    if (query.len == 0) return;
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return;
    const f_start = a.text_find_start orelse return;
    const f_next = a.text_find_next orelse return;
    const f_close = a.text_find_close orelse return;
    const f_idx = a.text_sch_idx orelse return;
    const f_cnt = a.text_sch_cnt orelse return;
    const d = open(a, path) orelse return;
    var sz: SizeF = .{ .w = 612, .h = 792 };
    _ = a.size(d, @intCast(page), &sz);
    const pg = a.load_page(d, @intCast(page)) orelse return;
    defer a.close_page(pg);
    const tp = a.text_load(pg) orelse return;
    defer a.text_close(tp);
    const q16 = std.unicode.utf8ToUtf16LeAllocZ(gpa, query) catch return;
    defer gpa.free(q16);
    var flags: c_ulong = 0;
    for (query) |ch| if (std.ascii.isUpper(ch)) {
        flags = 1;
        break;
    };
    const sh = f_start(tp, q16.ptr, flags, 0) orelse return;
    defer f_close(sh);
    while (f_next(sh) != 0) {
        const s0 = f_idx(sh);
        const cnt = f_cnt(sh);
        if (s0 >= 0 and cnt > 0) appendRangeRects(gpa, a, tp, sz, @intCast(s0), @intCast(s0 + cnt), out);
    }
}

pub const ComposePlacement = struct {
    out_page: u32,
    src_path: [:0]const u8,
    src_page: u32,
    x_pt: f64,
    y_bottom_pt: f64,
    w_pt: f64,
    h_pt: f64,
};

pub const ComposePage = struct { w_pt: f64, h_pt: f64 };

fn writeBlock(fw: *FileWrite, data: ?*const anyopaque, size: c_ulong) callconv(.c) c_int {
    const p = data orelse return 1;
    const n: usize = @intCast(size);
    return if (c.fwrite(p, 1, n, fw.file) == n) 1 else 0;
}

pub fn canCompose() bool {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return false;
    return a.doc_new != null and a.page_new != null and a.xobj_from_page != null and a.xobj_close != null and a.form_from_xobj != null and a.page_insert_obj != null and a.obj_bounds != null and a.obj_xform != null and a.page_gen != null and a.save_copy != null;
}

fn placeXObject(a: *const Api, dest_doc: Doc, dest_pg: Page, src_doc: Doc, src_page: u32, x_pt: f64, y_bottom_pt: f64, w_pt: f64, h_pt: f64) void {
    const xobj = a.xobj_from_page.?(dest_doc, src_doc, @intCast(src_page)) orelse return;
    defer a.xobj_close.?(xobj);
    const form = a.form_from_xobj.?(xobj) orelse return;
    var bx0: f32 = 0;
    var by0: f32 = 0;
    var bx1: f32 = 0;
    var by1: f32 = 0;
    if (a.obj_bounds.?(form, &bx0, &by0, &bx1, &by1) != 0 and bx1 > bx0 and by1 > by0) {
        const sx = w_pt / @as(f64, bx1 - bx0);
        const sy = h_pt / @as(f64, by1 - by0);
        a.obj_xform.?(form, sx, 0, 0, sy, x_pt - @as(f64, bx0) * sx, y_bottom_pt - @as(f64, by0) * sy);
    } else {
        var sz: SizeF = .{ .w = 612, .h = 792 };
        _ = a.size(src_doc, @intCast(src_page), &sz);
        a.obj_xform.?(form, w_pt / @max(sz.w, 1), 0, 0, h_pt / @max(sz.h, 1), x_pt, y_bottom_pt);
    }
    a.page_insert_obj.?(dest_pg, form);
}

pub fn composePdf(gpa: std.mem.Allocator, overlay_path: [:0]const u8, pages: []const ComposePage, placements: []const ComposePlacement, out_path: [:0]const u8) bool {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return false;
    if (a.doc_new == null or a.page_new == null or a.xobj_from_page == null or a.xobj_close == null or a.form_from_xobj == null or a.page_insert_obj == null or a.obj_bounds == null or a.obj_xform == null or a.page_gen == null or a.save_copy == null) return false;
    const ov_doc = a.load(overlay_path.ptr, null) orelse return false;
    defer a.close(ov_doc);
    const dest = a.doc_new.?() orelse return false;
    defer a.close(dest);
    var src_docs: std.StringHashMapUnmanaged(Doc) = .empty;
    defer {
        var it = src_docs.iterator();
        while (it.next()) |e| {
            a.close(e.value_ptr.*);
            gpa.free(e.key_ptr.*);
        }
        src_docs.deinit(gpa);
    }
    for (pages, 0..) |pg_info, pi| {
        const dpg = a.page_new.?(dest, @intCast(pi), pg_info.w_pt, pg_info.h_pt) orelse return false;
        defer a.close_page(dpg);
        for (placements) |pl| {
            if (pl.out_page != pi) continue;
            const sdoc = src_docs.get(pl.src_path) orelse blk: {
                const sd = a.load(pl.src_path.ptr, null) orelse continue;
                const key = gpa.dupe(u8, pl.src_path) catch {
                    a.close(sd);
                    continue;
                };
                src_docs.put(gpa, key, sd) catch {
                    gpa.free(key);
                    a.close(sd);
                    continue;
                };
                break :blk sd;
            };
            placeXObject(a, dest, dpg, sdoc, pl.src_page, pl.x_pt, pl.y_bottom_pt, pl.w_pt, pl.h_pt);
        }
        placeXObject(a, dest, dpg, ov_doc, @intCast(pi), 0, 0, pg_info.w_pt, pg_info.h_pt);
        _ = a.page_gen.?(dpg);
    }
    const f = c.fopen(out_path.ptr, "wb") orelse return false;
    defer _ = c.fclose(f);
    var fw: FileWrite = .{ .write_block = writeBlock, .file = f };
    return a.save_copy.?(dest, &fw, 0) != 0;
}
