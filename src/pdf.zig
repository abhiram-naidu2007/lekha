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
    obj_count: ?*const fn (Page) callconv(.c) c_int = null,
    obj_get: ?*const fn (Page, c_int) callconv(.c) ?*anyopaque = null,
    obj_type: ?*const fn (?*anyopaque) callconv(.c) c_int = null,
    to_device: ?*const fn (Page, c_int, c_int, c_int, c_int, c_int, f64, f64, *c_int, *c_int) callconv(.c) c_int = null,
    obj_xform: ?*const fn (?*anyopaque, f64, f64, f64, f64, f64, f64) callconv(.c) void = null,
    page_gen: ?*const fn (Page) callconv(.c) c_int = null,
    save_copy: ?*const fn (Doc, *FileWrite, c_ulong) callconv(.c) c_int = null,
    bm_first: ?*const fn (Doc, ?*anyopaque) callconv(.c) ?*anyopaque = null,
    bm_next: ?*const fn (Doc, ?*anyopaque) callconv(.c) ?*anyopaque = null,
    bm_title: ?*const fn (?*anyopaque, ?*anyopaque, c_ulong) callconv(.c) c_ulong = null,
    bm_dest: ?*const fn (Doc, ?*anyopaque) callconv(.c) ?*anyopaque = null,
    bm_action: ?*const fn (?*anyopaque) callconv(.c) ?*anyopaque = null,
    dest_page: ?*const fn (Doc, ?*anyopaque) callconv(.c) c_int = null,
    link_next: ?*const fn (Page, *c_int, *?*anyopaque) callconv(.c) c_int = null,
    link_rect: ?*const fn (?*anyopaque, *[4]f32) callconv(.c) c_int = null,
    text_bounded: ?*const fn (?*anyopaque, f64, f64, f64, f64, ?[*]u16, c_int) callconv(.c) c_int = null,
    link_at: ?*const fn (Page, f64, f64) callconv(.c) ?*anyopaque = null,
    link_dest: ?*const fn (Doc, ?*anyopaque) callconv(.c) ?*anyopaque = null,
    link_action: ?*const fn (?*anyopaque) callconv(.c) ?*anyopaque = null,
    act_type: ?*const fn (?*anyopaque) callconv(.c) c_ulong = null,
    act_dest: ?*const fn (Doc, ?*anyopaque) callconv(.c) ?*anyopaque = null,
    act_uri: ?*const fn (Doc, ?*anyopaque, ?*anyopaque, c_ulong) callconv(.c) c_ulong = null,
    has_form: ?*const fn (?*anyopaque, Page, f64, f64) callconv(.c) c_int = null,
    init_form: ?*const fn (Doc, *FormInfo) callconv(.c) ?*anyopaque = null,
    exit_form: ?*const fn (?*anyopaque) callconv(.c) void = null,
    ffl_draw: ?*const fn (?*anyopaque, Bitmap, Page, c_int, c_int, c_int, c_int, c_int, c_int) callconv(.c) void = null,
    form_type: ?*const fn (Doc) callconv(.c) c_int = null,
    form_after_load: ?*const fn (?*anyopaque, Page) callconv(.c) void = null,
    form_before_close: ?*const fn (?*anyopaque, Page) callconv(.c) void = null,
    form_lbtn_down: ?*const fn (?*anyopaque, Page, c_int, f64, f64) callconv(.c) c_int = null,
    form_lbtn_up: ?*const fn (?*anyopaque, Page, c_int, f64, f64) callconv(.c) c_int = null,
    form_char: ?*const fn (?*anyopaque, Page, c_int, c_int) callconv(.c) c_int = null,
    form_key_down: ?*const fn (?*anyopaque, Page, c_int, c_int) callconv(.c) c_int = null,
    form_kill_focus: ?*const fn (?*anyopaque) callconv(.c) c_int = null,
};

const SystemTime = extern struct {
    wYear: u16 = 2026,
    wMonth: u16 = 1,
    wDayOfWeek: u16 = 0,
    wDay: u16 = 1,
    wHour: u16 = 12,
    wMinute: u16 = 0,
    wSecond: u16 = 0,
    wMilliseconds: u16 = 0,
};

const FormInfo = extern struct {
    version: c_int = 1,
    Release: ?*const fn (?*FormInfo) callconv(.c) void = null,
    FFI_Invalidate: ?*const fn (?*FormInfo, Page, f64, f64, f64, f64) callconv(.c) void = null,
    FFI_OutputSelectedRect: ?*const fn (?*FormInfo, Page, f64, f64, f64, f64) callconv(.c) void = null,
    FFI_SetCursor: ?*const fn (?*FormInfo, c_int) callconv(.c) void = null,
    FFI_SetTimer: ?*const fn (?*FormInfo, c_int, ?*const anyopaque) callconv(.c) c_int = null,
    FFI_KillTimer: ?*const fn (?*FormInfo, c_int) callconv(.c) void = null,
    FFI_GetLocalTime: ?*const fn (?*FormInfo) callconv(.c) SystemTime = null,
    FFI_OnChange: ?*const fn (?*FormInfo) callconv(.c) void = null,
    FFI_GetPage: ?*const fn (?*FormInfo, Doc, c_int) callconv(.c) Page = null,
    FFI_GetCurrentPage: ?*const fn (?*FormInfo, Doc) callconv(.c) Page = null,
    FFI_GetRotation: ?*const fn (?*FormInfo, Page) callconv(.c) c_int = null,
    FFI_ExecuteNamedAction: ?*const fn (?*FormInfo, [*:0]const u8) callconv(.c) void = null,
    FFI_SetTextFieldFocus: ?*const fn (?*FormInfo, [*]const u16, c_ulong, c_int) callconv(.c) void = null,
    FFI_DoURIAction: ?*const fn (?*FormInfo, [*:0]const u8) callconv(.c) void = null,
    FFI_DoGoToAction: ?*const fn (?*FormInfo, c_int, c_int, ?[*]f32, c_int) callconv(.c) void = null,
    m_pJsPlatform: ?*anyopaque = null,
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
        .obj_count = sym(h, *const fn (Page) callconv(.c) c_int, "FPDFPage_CountObjects"),
        .obj_get = sym(h, *const fn (Page, c_int) callconv(.c) ?*anyopaque, "FPDFPage_GetObject"),
        .obj_type = sym(h, *const fn (?*anyopaque) callconv(.c) c_int, "FPDFPageObj_GetType"),
        .to_device = sym(h, *const fn (Page, c_int, c_int, c_int, c_int, c_int, f64, f64, *c_int, *c_int) callconv(.c) c_int, "FPDF_PageToDevice"),
        .obj_xform = sym(h, *const fn (?*anyopaque, f64, f64, f64, f64, f64, f64) callconv(.c) void, "FPDFPageObj_Transform"),
        .page_gen = sym(h, *const fn (Page) callconv(.c) c_int, "FPDFPage_GenerateContent"),
        .save_copy = sym(h, *const fn (Doc, *FileWrite, c_ulong) callconv(.c) c_int, "FPDF_SaveAsCopy"),
        .bm_first = sym(h, *const fn (Doc, ?*anyopaque) callconv(.c) ?*anyopaque, "FPDFBookmark_GetFirstChild"),
        .bm_next = sym(h, *const fn (Doc, ?*anyopaque) callconv(.c) ?*anyopaque, "FPDFBookmark_GetNextSibling"),
        .bm_title = sym(h, *const fn (?*anyopaque, ?*anyopaque, c_ulong) callconv(.c) c_ulong, "FPDFBookmark_GetTitle"),
        .bm_dest = sym(h, *const fn (Doc, ?*anyopaque) callconv(.c) ?*anyopaque, "FPDFBookmark_GetDest"),
        .bm_action = sym(h, *const fn (?*anyopaque) callconv(.c) ?*anyopaque, "FPDFBookmark_GetAction"),
        .dest_page = sym(h, *const fn (Doc, ?*anyopaque) callconv(.c) c_int, "FPDFDest_GetDestPageIndex"),
        .link_next = sym(h, *const fn (Page, *c_int, *?*anyopaque) callconv(.c) c_int, "FPDFLink_Enumerate"),
        .link_rect = sym(h, *const fn (?*anyopaque, *[4]f32) callconv(.c) c_int, "FPDFLink_GetAnnotRect"),
        .text_bounded = sym(h, *const fn (?*anyopaque, f64, f64, f64, f64, ?[*]u16, c_int) callconv(.c) c_int, "FPDFText_GetBoundedText"),
        .link_at = sym(h, *const fn (Page, f64, f64) callconv(.c) ?*anyopaque, "FPDFLink_GetLinkAtPoint"),
        .link_dest = sym(h, *const fn (Doc, ?*anyopaque) callconv(.c) ?*anyopaque, "FPDFLink_GetDest"),
        .link_action = sym(h, *const fn (?*anyopaque) callconv(.c) ?*anyopaque, "FPDFLink_GetAction"),
        .act_type = sym(h, *const fn (?*anyopaque) callconv(.c) c_ulong, "FPDFAction_GetType"),
        .act_dest = sym(h, *const fn (Doc, ?*anyopaque) callconv(.c) ?*anyopaque, "FPDFAction_GetDest"),
        .act_uri = sym(h, *const fn (Doc, ?*anyopaque, ?*anyopaque, c_ulong) callconv(.c) c_ulong, "FPDFAction_GetURIPath"),
        .has_form = sym(h, *const fn (?*anyopaque, Page, f64, f64) callconv(.c) c_int, "FPDFPage_HasFormFieldAtPoint"),
        .init_form = sym(h, *const fn (Doc, *FormInfo) callconv(.c) ?*anyopaque, "FPDFDOC_InitFormFillEnvironment"),
        .exit_form = sym(h, *const fn (?*anyopaque) callconv(.c) void, "FPDFDOC_ExitFormFillEnvironment"),
        .ffl_draw = sym(h, *const fn (?*anyopaque, Bitmap, Page, c_int, c_int, c_int, c_int, c_int, c_int) callconv(.c) void, "FPDF_FFLDraw"),
        .form_type = sym(h, *const fn (Doc) callconv(.c) c_int, "FPDF_GetFormType"),
        .form_after_load = sym(h, *const fn (?*anyopaque, Page) callconv(.c) void, "FORM_OnAfterLoadPage"),
        .form_before_close = sym(h, *const fn (?*anyopaque, Page) callconv(.c) void, "FORM_OnBeforeClosePage"),
        .form_lbtn_down = sym(h, *const fn (?*anyopaque, Page, c_int, f64, f64) callconv(.c) c_int, "FORM_OnLButtonDown"),
        .form_lbtn_up = sym(h, *const fn (?*anyopaque, Page, c_int, f64, f64) callconv(.c) c_int, "FORM_OnLButtonUp"),
        .form_char = sym(h, *const fn (?*anyopaque, Page, c_int, c_int) callconv(.c) c_int, "FORM_OnChar"),
        .form_key_down = sym(h, *const fn (?*anyopaque, Page, c_int, c_int) callconv(.c) c_int, "FORM_OnKeyDown"),
        .form_kill_focus = sym(h, *const fn (?*anyopaque) callconv(.c) c_int, "FORM_ForceToKillFocus"),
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

/// The colours white paper and black text turn into, when pages follow the theme.
pub const Tint = struct { paper: [3]u8, text: [3]u8 };

/// How a page is drawn for the screen. With `lcd`, every red, green and blue subpixel gets its
/// own sample, like the rest of the text.
pub const Look = struct { tint: ?Tint = null, lcd: bool = false };

/// How dark text must get before it counts in full: lifts thin grey stems on a dark page, with
/// the curve the app's own text uses (gl.zig, gamma).
const stem_curve: [256]u8 = blk: {
    @setEvalBranchQuota(100_000);
    var t: [256]u8 = undefined;
    for (&t, 0..) |*v, i| {
        const cover = 1 - @as(f64, @floatFromInt(i)) / 255;
        v.* = @intFromFloat(@round(255 * (1 - std.math.pow(f64, cover, 1.0 / 1.3))));
    }
    break :blk t;
};

/// Three samples across for each pixel become one RGB pixel. Each subpixel also takes some of
/// its neighbours (FreeType's default filter), which keeps colour fringes out of sight.
fn toSubpixels(wide: []const u8, out: []u8, w: u32, h: u32) void {
    const weights = [5]u32{ 0x08, 0x4D, 0x56, 0x4D, 0x08 };
    const ww: i32 = @intCast(w * 3);
    for (0..h) |y| {
        const src = wide[y * w * 12 ..][0 .. w * 12];
        const dst = out[y * w * 4 ..][0 .. w * 4];
        for (0..w) |x| {
            for (0..3) |k| {
                const mid: i32 = @intCast(x * 3 + k);
                var sum: u32 = 0;
                for (weights, 0..) |wt, i| {
                    const at = std.math.clamp(mid + @as(i32, @intCast(i)) - 2, 0, ww - 1);
                    sum += wt * src[@as(usize, @intCast(at)) * 4 + k];
                }
                dst[x * 4 + k] = @intCast(@min(sum >> 8, 255));
            }
            dst[x * 4 + 3] = 255;
        }
    }
}

/// Maps lightness onto text..paper and keeps the hue, so coloured figures stay coloured.
fn tintPixel(px: *[4]u8, t: Tint) void {
    const r: i32 = px[0];
    const g: i32 = px[1];
    const b: i32 = px[2];
    const l = @divTrunc(r * 77 + g * 150 + b * 29, 256);
    const lift: i32 = stem_curve[@intCast(std.math.clamp(l, 0, 255))];
    for (0..3) |k| {
        const base = @divTrunc(@as(i32, t.text[k]) * (255 - lift) + @as(i32, t.paper[k]) * lift, 255);
        px[k] = @intCast(std.math.clamp(base + @as(i32, px[k]) - l, 0, 255));
    }
}

const Box = struct { x0: i32, y0: i32, x1: i32, y1: i32 };

/// Where the page shows pictures, in pixels. A picture that fills the page is a scan: it is
/// recoloured like text, so it is not listed.
fn pictures(a: *const Api, pg: Page, w: u32, h: u32, out: []Box) []Box {
    const count = a.obj_count orelse return out[0..0];
    const get = a.obj_get orelse return out[0..0];
    const kind = a.obj_type orelse return out[0..0];
    const bounds = a.obj_bounds orelse return out[0..0];
    const device = a.to_device orelse return out[0..0];
    const iw: i32 = @intCast(w);
    const ih: i32 = @intCast(h);
    var n: usize = 0;
    var k: c_int = 0;
    const total = count(pg);
    while (k < total and n < out.len) : (k += 1) {
        const o = get(pg, k);
        const image = 3; // FPDF_PAGEOBJ_IMAGE
        if (o == null or kind(o) != image) continue;
        var f: [4]f32 = undefined;
        if (bounds(o, &f[0], &f[1], &f[2], &f[3]) == 0) continue;
        var p: [4]c_int = undefined;
        if (device(pg, 0, 0, iw, ih, 0, f[0], f[1], &p[0], &p[1]) == 0) continue;
        if (device(pg, 0, 0, iw, ih, 0, f[2], f[3], &p[2], &p[3]) == 0) continue;
        const bx: Box = .{
            // without the rim, where the picture blends with the white page
            .x0 = std.math.clamp(@min(p[0], p[2]) + 1, 0, iw),
            .y0 = std.math.clamp(@min(p[1], p[3]) + 1, 0, ih),
            .x1 = std.math.clamp(@max(p[0], p[2]) - 1, 0, iw),
            .y1 = std.math.clamp(@max(p[1], p[3]) - 1, 0, ih),
        };
        if (bx.x1 <= bx.x0 or bx.y1 <= bx.y0) continue;
        const area = @as(i64, bx.x1 - bx.x0) * (bx.y1 - bx.y0);
        if ( area * 10 > @as(i64, iw) * ih * 7) continue;
        out[n] = bx;
        n += 1;
    }
    return out[0..n];
}

fn tintPage(px: []u8, w: u32, h: u32, t: Tint, keep: []const Box) void {
    for (0..h) |y| {
        const row = px[y * w * 4 ..][0 .. w * 4];
        var x: usize = 0;
        next: while (x < w) : (x += 1) {
            for (keep) |b| if (y >= b.y0 and y < b.y1 and x >= b.x0 and x < b.x1) {
                x = @intCast(b.x1 - 1);
                continue :next;
            };
            tintPixel(row[x * 4 ..][0..4], t);
        }
    }
}

pub fn render(path: []const u8, page: u32, w: u32, h: u32, look: Look) ![]u8 {
    // past this size (deep zoom) stems are many pixels wide and subpixels add nothing
    if (!look.lcd or w > 3000) return renderPlain(path, page, w, h, look.tint);
    const wide = try renderPlain(path, page, w * 3, h, look.tint);
    defer alloc.free(wide);
    const px = try alloc.alloc(u8, @as(usize, w) * h * 4);
    toSubpixels(wide, px, w, h);
    return px;
}

fn renderPlain(path: []const u8, page: u32, w: u32, h: u32, tint: ?Tint) ![]u8 {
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
    if (hasForms(a, d) and a.init_form != null and a.exit_form != null and a.ffl_draw != null) {
        var fi: FormInfo = makeFormInfo();
        if (a.init_form.?(d, &fi)) |env| {
            defer a.exit_form.?(env);
            if (a.form_after_load) |fal| fal(env, pg);
            a.ffl_draw.?(env, bmp, pg, 0, 0, @intCast(w), @intCast(h), 0, flag_annot | flag_reverse_bytes);
            if (a.form_before_close) |fbc| fbc(env, pg);
        }
    }
    var i: usize = 3;
    while (i < px.len) : (i += 4) px[i] = 255;
    if (tint) |t| {
        var boxes: [64]Box = undefined;
        tintPage(px, w, h, t, pictures(a, pg, w, h, &boxes));
    }
    return px;
}

pub const Job = struct { key: u64, path: []u8, page: u32, w: u32, h: u32, look: Look };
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

    pub fn request(wk: *Worker, key: u64, path: []const u8, page: u32, w: u32, h: u32, look: Look) void {
        if (!wk.start()) return;
        const p = alloc.dupe(u8, path) catch return;
        _ = c.pthread_mutex_lock(&wk.mutex);
        defer _ = c.pthread_mutex_unlock(&wk.mutex);
        for (wk.jobs.items) |j| if (j.key == key) {
            alloc.free(p);
            return;
        };
        wk.jobs.append(alloc, .{ .key = key, .path = p, .page = page, .w = w, .h = h, .look = look }) catch {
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
        // the worker takes the last job: the first page asked for (one in view) goes there
        std.mem.sort(Job, wk.jobs.items, keep, struct {
            fn after(order: []const u64, x: Job, y: Job) bool {
                return std.mem.indexOfScalar(u64, order, x.key).? > std.mem.indexOfScalar(u64, order, y.key).?;
            }
        }.after);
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
            const px = render(j.path, j.page, j.w, j.h, j.look) catch null;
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

test "subpixels: flat areas stay neutral" {
    var wide: [48]u8 = @splat(90);
    for (0..12) |i| wide[i * 4 + 3] = 255;
    var out: [16]u8 = undefined;
    toSubpixels(&wide, &out, 4, 1);
    for (0..4) |i| try std.testing.expectEqualSlices(u8, &.{ 90, 90, 90, 255 }, out[i * 4 ..][0..4]);
}

test "page colours follow the theme, pictures keep theirs" {
    const t: Tint = .{ .paper = .{ 20, 20, 20 }, .text = .{ 230, 230, 230 } };
    var px = [_]u8{ 255, 255, 255, 255, 0, 0, 0, 255, 200, 0, 0, 255, 255, 255, 255, 255 };
    tintPage(&px, 4, 1, t, &.{.{ .x0 = 3, .y0 = 0, .x1 = 4, .y1 = 1 }});
    try std.testing.expectEqualSlices(u8, &.{ 20, 20, 20, 255, 230, 230, 230, 255 }, px[0..8]);
    try std.testing.expect(px[8] > px[9] and px[9] == px[10]);
    try std.testing.expectEqualSlices(u8, &.{ 255, 255, 255, 255 }, px[12..16]);
}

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

pub fn freeAspects(s: []u16) void {
    alloc.free(s);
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

fn ffiLocalTime(_: ?*FormInfo) callconv(.c) SystemTime {
    return .{};
}

/// Form handling is only set up for documents with forms: in PDFium 8206 FORM_OnAfterLoadPage
/// crashes about once in sixty starts, also in a C program of twenty lines.
fn hasForms(a: *const Api, d: Doc) bool {
    const f = a.form_type orelse return true;
    return f(d) != 0;
}

/// What the open form was set up with. PDFium keeps its address, so it must not be on the stack.
var active_info: FormInfo = .{};

fn makeFormInfo() FormInfo {
    return .{ .version = 1, .FFI_GetLocalTime = ffiLocalTime };
}

fn closeCachedLocked(a: *const Api, path: []const u8) void {
    for (&cache) |*e| {
        if (e.path) |p| if (std.mem.eql(u8, p, path)) {
            a.close(e.doc);
            alloc.free(p);
            e.path = null;
            e.doc = null;
        };
    }
}

pub const Bookmark = struct {
    title: []u8,
    page: i32,
    depth: u8,
};

fn walkBookmarks(gpa: std.mem.Allocator, a: *const Api, d: Doc, parent: ?*anyopaque, depth: u8, out: *std.ArrayList(Bookmark)) void {
    if (depth >= 8 or out.items.len >= 512) return;
    const f_first = a.bm_first orelse return;
    const f_next = a.bm_next orelse return;
    const f_title = a.bm_title orelse return;
    var bm = f_first(d, parent);
    while (bm != null and out.items.len < 512) {
        const bytes = f_title(bm, null, 0);
        var pg_idx: i32 = -1;
        if (a.bm_dest) |f_dest| {
            if (f_dest(d, bm)) |dst| {
                if (a.dest_page) |f_dp| pg_idx = f_dp(d, dst);
            }
        }
        if (pg_idx < 0) if (a.bm_action) |f_act| if (f_act(bm)) |act| {
            if (a.act_dest) |f_ad| if (f_ad(d, act)) |dst| {
                if (a.dest_page) |f_dp| pg_idx = f_dp(d, dst);
            };
        };
        if (bytes >= 2 and bytes <= 2048) {
            const u16_len = bytes / 2;
            const buf = gpa.alloc(u16, u16_len) catch return;
            defer gpa.free(buf);
            _ = f_title(bm, buf.ptr, @intCast(bytes));
            const trimmed = if (u16_len > 0 and buf[u16_len - 1] == 0) buf[0 .. u16_len - 1] else buf;
            if (trimmed.len > 0) {
                if (std.unicode.utf16LeToUtf8Alloc(gpa, trimmed)) |utf8| {
                    out.append(gpa, .{ .title = utf8, .page = pg_idx, .depth = depth }) catch gpa.free(utf8);
                } else |_| {}
            }
        }
        walkBookmarks(gpa, a, d, bm, depth + 1, out);
        bm = f_next(d, bm);
    }
}

pub fn bookmarks(gpa: std.mem.Allocator, path: []const u8, out: *std.ArrayList(Bookmark)) void {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return;
    const d = open(a, path) orelse return;
    walkBookmarks(gpa, a, d, null, 0, out);
}

pub const PdfLink = struct {
    kind: enum { none, goto, uri } = .none,
    page: u32 = 0,
    uri: [512]u8 = undefined,
    uri_len: usize = 0,

    pub fn slice(l: *const PdfLink) []const u8 {
        return l.uri[0..l.uri_len];
    }
};

pub fn linkAt(path: []const u8, page: u32, nx: f32, ny: f32) PdfLink {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return .{};
    const f_lat = a.link_at orelse return .{};
    const d = open(a, path) orelse return .{};
    var sz: SizeF = .{ .w = 612, .h = 792 };
    _ = a.size(d, @intCast(page), &sz);
    const pg = a.load_page(d, @intCast(page)) orelse return .{};
    defer a.close_page(pg);
    const px: f64 = @as(f64, nx) * sz.w;
    const py: f64 = (1.0 - @as(f64, ny)) * sz.h;
    const lnk = f_lat(pg, px, py) orelse return .{};
    if (a.link_dest) |f_ld| if (f_ld(d, lnk)) |dst| {
        if (a.dest_page) |f_dp| {
            const idx = f_dp(d, dst);
            if (idx >= 0) return .{ .kind = .goto, .page = @intCast(idx) };
        }
    };
    if (a.link_action) |f_la| if (f_la(lnk)) |act| {
        const at = if (a.act_type) |f_at| f_at(act) else 0;
        if (at == 1) {
            if (a.act_dest) |f_ad| if (f_ad(d, act)) |dst| {
                if (a.dest_page) |f_dp| {
                    const idx = f_dp(d, dst);
                    if (idx >= 0) return .{ .kind = .goto, .page = @intCast(idx) };
                }
            };
        } else if (at == 3) {
            if (a.act_uri) |f_au| {
                var res: PdfLink = .{ .kind = .uri };
                const n = f_au(d, act, &res.uri, res.uri.len);
                if (n > 0) {
                    res.uri_len = @min(res.uri.len, @as(usize, @intCast(n)));
                    while (res.uri_len > 0 and res.uri[res.uri_len - 1] == 0) res.uri_len -= 1;
                    if (res.uri_len > 0) return res;
                }
            }
        }
    };
    return .{};
}

/// Where the links of a page are, as parts of its width and height.
pub fn linkBoxes(gpa: std.mem.Allocator, path: []const u8, page: u32, out: *std.ArrayList(TextBox)) void {
    out.clearRetainingCapacity();
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return;
    const next = a.link_next orelse return;
    const rect = a.link_rect orelse return;
    const d = open(a, path) orelse return;
    var sz: SizeF = .{ .w = 612, .h = 792 };
    _ = a.size(d, @intCast(page), &sz);
    const pg = a.load_page(d, @intCast(page)) orelse return;
    defer a.close_page(pg);
    var at: c_int = 0;
    var link: ?*anyopaque = null;
    while (out.items.len < 400 and next(pg, &at, &link) != 0) {
        var f: [4]f32 = undefined; // left, top, right, bottom, in points from the bottom left
        if (rect(link, &f) == 0) continue;
        out.append(gpa, .{
            .x0 = @min(f[0], f[2]) / sz.w,
            .x1 = @max(f[0], f[2]) / sz.w,
            .y0 = 1 - @max(f[1], f[3]) / sz.h,
            .y1 = 1 - @min(f[1], f[3]) / sz.h,
        }) catch return;
    }
}

/// The text inside a box of a page.
pub fn textIn(gpa: std.mem.Allocator, path: []const u8, page: u32, box: TextBox) ![]u8 {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return error.NoPdfium;
    const get = a.text_bounded orelse return error.NoPdfium;
    const d = open(a, path) orelse return error.BadPdf;
    var sz: SizeF = .{ .w = 612, .h = 792 };
    _ = a.size(d, @intCast(page), &sz);
    const pg = a.load_page(d, @intCast(page)) orelse return error.BadPage;
    defer a.close_page(pg);
    const tp = a.text_load(pg) orelse return error.BadPage;
    defer a.text_close(tp);
    const l: f64 = box.x0 * sz.w;
    const r: f64 = box.x1 * sz.w;
    const t: f64 = (1 - box.y0) * sz.h;
    const b: f64 = (1 - box.y1) * sz.h;
    const n = get(tp, l, t, r, b, null, 0);
    if (n <= 0) return gpa.dupe(u8, "");
    const buf = try gpa.alloc(u16, @intCast(n));
    defer gpa.free(buf);
    const got: usize = @intCast(@max(get(tp, l, t, r, b, buf.ptr, n), 0));
    var len = @min(got, buf.len);
    while (len > 0 and buf[len - 1] == 0) len -= 1;
    return std.unicode.utf16LeToUtf8Alloc(gpa, buf[0..len]);
}

pub const FormRes = enum { none, toggled, focused };

var form_active: ?struct {
    path: [:0]u8,
    page: u32,
    doc: Doc,
    env: ?*anyopaque,
    pg: Page,
} = null;

fn saveDocToPath(a: *const Api, d: Doc, path: []const u8) bool {
    const f_save = a.save_copy orelse return false;
    var tmp_buf: [4120]u8 = undefined;
    const tmp = std.fmt.bufPrintSentinel(&tmp_buf, "{s}.tmp", .{path}, 0) catch return false;
    const f = c.fopen(tmp.ptr, "wb") orelse return false;
    var fw: FileWrite = .{ .write_block = writeBlock, .file = f };
    const ok = f_save(d, &fw, 0) != 0;
    const closed = c.fclose(f) == 0;
    if (!ok or !closed) {
        _ = std.c.unlink(tmp.ptr);
        return false;
    }
    var dst_buf: [4096]u8 = undefined;
    const dst = std.fmt.bufPrintSentinel(&dst_buf, "{s}", .{path}, 0) catch return false;
    return std.c.rename(tmp.ptr, dst.ptr) == 0;
}

pub fn commitForm() bool {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    return commitFormLocked();
}

fn commitFormLocked() bool {
    const st = form_active orelse return false;
    form_active = null;
    const a = ensure() orelse return false;
    if (a.form_kill_focus) |fk| _ = fk(st.env);
    if (a.form_before_close) |fbc| fbc(st.env, st.pg);
    a.close_page(st.pg);
    a.exit_form.?(st.env);
    closeCachedLocked(a, st.path);
    const saved = saveDocToPath(a, st.doc, st.path);
    a.close(st.doc);
    alloc.free(st.path);
    return saved;
}

pub fn hasFormAt(path: []const u8, page: u32, nx: f32, ny: f32) bool {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return false;
    const f_init = a.init_form orelse return false;
    const f_exit = a.exit_form orelse return false;
    const f_has = a.has_form orelse return false;
    const d = open(a, path) orelse return false;
    if (!hasForms(a, d)) return false;
    var sz: SizeF = .{ .w = 612, .h = 792 };
    _ = a.size(d, @intCast(page), &sz);
    const pg = a.load_page(d, @intCast(page)) orelse return false;
    defer a.close_page(pg);
    var fi = makeFormInfo();
    const env = f_init(d, &fi) orelse return false;
    defer f_exit(env);
    if (a.form_after_load) |fal| fal(env, pg);
    defer if (a.form_before_close) |fbc| fbc(env, pg);
    const px: f64 = @as(f64, nx) * sz.w;
    const py: f64 = (1.0 - @as(f64, ny)) * sz.h;
    return f_has(env, pg, px, py) > 0;
}

pub fn formClick(path: []const u8, page: u32, nx: f32, ny: f32) FormRes {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const a = ensure() orelse return .none;
    const f_init = a.init_form orelse return .none;
    const f_exit = a.exit_form orelse return .none;
    const f_has = a.has_form orelse return .none;
    const f_down = a.form_lbtn_down orelse return .none;
    const f_up = a.form_lbtn_up orelse return .none;
    if (form_active) |fa| {
        if (!std.mem.eql(u8, fa.path, path) or fa.page != page) _ = commitFormLocked();
    }
    const fa = if (form_active) |*cur| cur else blk: {
        const z = alloc.dupeSentinel(u8, path, 0) catch return .none;
        const d = a.load(z.ptr, null) orelse {
            alloc.free(z);
            return .none;
        };
        const pg = a.load_page(d, @intCast(page)) orelse {
            a.close(d);
            alloc.free(z);
            return .none;
        };
        if (!hasForms(a, d)) {
            a.close_page(pg);
            a.close(d);
            alloc.free(z);
            return .none;
        }
        active_info = makeFormInfo();
        const env = f_init(d, &active_info) orelse {
            a.close_page(pg);
            a.close(d);
            alloc.free(z);
            return .none;
        };
        if (a.form_after_load) |fal| fal(env, pg);
        form_active = .{ .path = z, .page = page, .doc = d, .env = env, .pg = pg };
        break :blk &form_active.?;
    };
    var sz: SizeF = .{ .w = 612, .h = 792 };
    _ = a.size(fa.doc, @intCast(page), &sz);
    const px: f64 = @as(f64, nx) * sz.w;
    const py: f64 = (1.0 - @as(f64, ny)) * sz.h;
    const ft = f_has(fa.env, fa.pg, px, py);
    if (ft <= 0) {
        _ = commitFormLocked();
        return .none;
    }
    _ = f_down(fa.env, fa.pg, 0, px, py);
    _ = f_up(fa.env, fa.pg, 0, px, py);
    if (ft == 2 or ft == 3 or ft == 1) {
        _ = commitFormLocked();
        return .toggled;
    }
    _ = f_exit;
    closeCachedLocked(a, path);
    _ = saveDocToPath(a, fa.doc, path);
    return .focused;
}

pub fn formChar(ch: u32) bool {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const fa = form_active orelse return false;
    const a = ensure() orelse return false;
    const f_ch = a.form_char orelse return false;
    _ = f_ch(fa.env, fa.pg, @intCast(ch), 0);
    closeCachedLocked(a, fa.path);
    _ = saveDocToPath(a, fa.doc, fa.path);
    return true;
}

pub fn formKey(vk: c_int) bool {
    _ = c.pthread_mutex_lock(&lock);
    defer _ = c.pthread_mutex_unlock(&lock);
    const fa = form_active orelse return false;
    const a = ensure() orelse return false;
    const f_kd = a.form_key_down orelse return false;
    _ = f_kd(fa.env, fa.pg, vk, 0);
    closeCachedLocked(a, fa.path);
    _ = saveDocToPath(a, fa.doc, fa.path);
    return true;
}

test "pdf bookmarks, linkAt, and form safety" {
    if (!available()) return;
    const gpa = std.testing.allocator;
    var bms: std.ArrayList(Bookmark) = .empty;
    defer {
        for (bms.items) |b| gpa.free(b.title);
        bms.deinit(gpa);
    }
    bookmarks(gpa, "tests/two-pages.pdf", &bms);
    const ln = linkAt("tests/two-pages.pdf", 0, 0.5, 0.5);
    try std.testing.expect(ln.kind == .none or ln.kind == .goto or ln.kind == .uri);
    try std.testing.expect(!hasFormAt("tests/two-pages.pdf", 0, 0.5, 0.5));
    const px = try render("tests/two-pages.pdf", 0, 120, 160, .{ .lcd = true });
    defer freePixels(px);
    try std.testing.expectEqual(@as(usize, 120 * 160 * 4), px.len);
}
