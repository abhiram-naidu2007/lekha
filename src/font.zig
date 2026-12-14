//! Fonts: fontconfig finds the files, FreeType rasterizes, HarfBuzz shapes.
//! Rendering follows the desktop (loka): grayscale anti-aliasing, light hinting (vertical
//! only, so horizontal positions keep their fractions), FreeType stem darkening, and (unless
//! "Sharp text" is off) LCD subpixel coverage, which the mask atlas keeps as three texels a pixel, and
//! horizontal subpixel positioning in quarter pixels. Glyphs live in two GPU atlases: a coverage
//! mask for outline fonts and RGBA for colour emoji.
const std = @import("std");
const c = @import("c");
const sys = @import("sys.zig");
const gl = @import("gl.zig");
const theme = @import("theme.zig");
const vecout = @import("vecout.zig");

pub const Family = enum(u2) { sans, mono, display };

/// Inline text styles, one byte per character in a block (see doc.zig).
pub const Style = packed struct(u16) {
    bold: bool = false,
    italic: bool = false,
    underline: bool = false,
    strike: bool = false,
    code: bool = false,
    highlight: bool = false,
    link: bool = false,
    _pad: bool = false,
    color: u3 = 0,
    _rest: u5 = 0,

    pub const color_mask: u16 = 0x0700;

    pub fn bits(s: Style) u16 {
        return @bitCast(s);
    }
    pub fn from(b: u16) Style {
        return @bitCast(b);
    }
};

const Weight = enum { regular, medium, semibold, bold };

const FileKey = struct { family: Family, weight: Weight, italic: bool };

/// A font file at one pixel size.
pub const Sized = struct {
    ft: c.FT_Face,
    hb: *c.hb_font_t,
    size: f32,
    file: u32 = 0,
    /// colour bitmap fonts (emoji) come in fixed strikes and are scaled when drawn
    scale: f32 = 1,
    color: bool = false,
    ascent: f32,
    descent: f32,
};

pub const Glyph = struct {
    uv: [4]f32 = .{ 0, 0, 0, 0 },
    w: f32 = 0,
    h: f32 = 0,
    left: f32 = 0,
    top: f32 = 0,
    lcd: bool = false,
    rgba: bool = false,
    empty: bool = true,
};

/// One shaped glyph. x/y are relative to the start of the run, in pixels.
pub const Shaped = struct {
    face: u32,
    gid: u32,
    x: f32,
    y: f32,
    adv: f32,
    /// byte offset into the text this glyph came from
    cluster: u32,
};

const Packer = struct {
    pixels: []u8,
    bpp: usize,
    x: u32 = 1,
    y: u32 = 1,
    row_h: u32 = 0,
    dirty0: u32 = std.math.maxInt(u32),
    dirty1: u32 = 0,
    full: bool = false,

    fn place(p: *Packer, w: u32, h: u32) ?[2]u32 {
        const size = gl.Renderer.atlas_size;
        if (w + 2 > size or h + 2 > size) return null;
        if (p.x + w + 1 > size) {
            p.y += p.row_h + 1;
            p.x = 1;
            p.row_h = 0;
        }
        if (p.y + h + 1 > size) {
            p.full = true;
            return null;
        }
        const at = [2]u32{ p.x, p.y };
        p.x += w + 1;
        p.row_h = @max(p.row_h, h);
        p.dirty0 = @min(p.dirty0, at[1]);
        p.dirty1 = @max(p.dirty1, at[1] + h);
        return at;
    }
    fn reset(p: *Packer) void {
        if (c.madvise(p.pixels.ptr, p.pixels.len, c.MADV_DONTNEED) != 0) @memset(p.pixels, 0);
        p.x = 1;
        p.y = 1;
        p.row_h = 0;
        p.full = false;
        p.dirty0 = 0;
        p.dirty1 = gl.Renderer.atlas_size;
    }
};

pub const Fonts = struct {
    gpa: std.mem.Allocator,
    lib: c.FT_Library,
    /// font file paths (index = file id), with their face index
    files: std.ArrayList(struct { path: [:0]u8, index: c_int, color: bool }) = .empty,
    file_for: std.AutoHashMapUnmanaged(FileKey, u32) = .empty,
    fc_ready: bool = false,
    emoji_file: ?u32 = null,
    math_file: ?u32 = null,
    /// codepoint -> fallback file (or none)
    fallback: std.AutoHashMapUnmanaged(u32, ?u32) = .empty,
    sized: std.ArrayList(Sized) = .empty,
    sized_for: std.AutoHashMapUnmanaged(u64, u32) = .empty,
    glyphs: std.AutoHashMapUnmanaged(u64, Glyph) = .empty,
    /// glyph masks hold red, green and blue coverage (see setLcd)
    lcd: bool = false,
    mask: Packer,
    rgba: Packer,
    buf: *c.hb_buffer_t,
    /// set when an atlas filled up and was cleared: everything must be laid out again
    generation: u32 = 0,

    pub fn init(gpa: std.mem.Allocator) !*Fonts {
        const f = try gpa.create(Fonts);
        errdefer gpa.destroy(f);
        var lib: c.FT_Library = null;
        if (c.FT_Init_FreeType(&lib) != 0) return error.FreeType;
        // stem darkening for CFF (Inter) and auto-hinted fonts: heavier stems, as on a Mac
        var no: c.FT_Bool = 0;
        _ = c.FT_Property_Set(lib, "cff", "no-stem-darkening", &no);
        _ = c.FT_Property_Set(lib, "autofitter", "no-stem-darkening", &no);
        // no effect where FreeType has its own LCD method (Harmony), which has no colour fringes
        _ = c.FT_Library_SetLcdFilter(lib, c.FT_LCD_FILTER_DEFAULT);
        const n = gl.Renderer.atlas_size * gl.Renderer.atlas_size;
        f.* = .{
            .gpa = gpa,
            .lib = lib,
            .mask = .{ .pixels = try std.heap.page_allocator.alloc(u8, n), .bpp = 1 },
            .rgba = .{ .pixels = try std.heap.page_allocator.alloc(u8, n * 4), .bpp = 4 },
            .buf = c.hb_buffer_create() orelse return error.HarfBuzz,
        };
        if (!f.loadCache()) {
            f.fcReady();
            try f.findFiles();
            f.saveCache();
        }
        return f;
    }

    fn fcReady(f: *Fonts) void {
        if (f.fc_ready) return;
        _ = c.FcInit();
        f.fc_ready = true;
    }

    fn cachePath(buf: []u8) ?[]const u8 {
        if (sys.getenv("XDG_CACHE_HOME")) |d| if (d.len > 0) return std.fmt.bufPrint(buf, "{s}/lekha/fonts-v1", .{d}) catch null;
        const home = sys.getenv("HOME") orelse return null;
        return std.fmt.bufPrint(buf, "{s}/.cache/lekha/fonts-v1", .{home}) catch null;
    }

    fn configStamp() i64 {
        var newest: i64 = 0;
        const home = sys.getenv("HOME") orelse "";
        var pb: [4][512]u8 = undefined;
        const dirs = [_][]const u8{
            "/var/cache/fontconfig",
            "/etc/fonts/conf.d",
            std.fmt.bufPrint(&pb[0], "{s}/.cache/fontconfig", .{home}) catch "",
            std.fmt.bufPrint(&pb[1], "{s}/.config/fontconfig", .{home}) catch "",
            std.fmt.bufPrint(&pb[2], "{s}/.local/share/fonts", .{home}) catch "",
            "/usr/share/fonts",
        };
        for (dirs) |d| if (d.len > 0) if (sys.stamp(d)) |s| {
            newest = @max(newest, s.mtime_ns);
        };
        return newest;
    }

    fn loadCache(f: *Fonts) bool {
        var pb: [1024]u8 = undefined;
        const path = cachePath(&pb) orelse return false;
        const st = sys.stamp(path) orelse return false;
        if (st.mtime_ns <= configStamp()) return false;
        const data = sys.readFile(f.gpa, path, 1 << 16) catch return false;
        defer f.gpa.free(data);
        var lines = std.mem.tokenizeScalar(u8, data, '\n');
        while (lines.next()) |ln| {
            var it = std.mem.splitScalar(u8, ln, '\t');
            const fam = std.fmt.parseInt(u8, it.next() orelse return f.dropCache(), 10) catch return f.dropCache();
            const wt = std.fmt.parseInt(u8, it.next() orelse return f.dropCache(), 10) catch return f.dropCache();
            const ita = std.fmt.parseInt(u8, it.next() orelse return f.dropCache(), 10) catch return f.dropCache();
            const index = std.fmt.parseInt(c_int, it.next() orelse return f.dropCache(), 10) catch return f.dropCache();
            const color = std.fmt.parseInt(u8, it.next() orelse return f.dropCache(), 10) catch return f.dropCache();
            const file = it.next() orelse return f.dropCache();
            if (fam > 2 or wt > 3 or !sys.exists(file)) return f.dropCache();
            const id = f.addFile(file, index, color != 0) catch return f.dropCache();
            f.file_for.put(f.gpa, .{ .family = @fromBackingInt(@intCast(fam)), .weight = @fromBackingInt(@intCast(wt)), .italic = ita != 0 }, id) catch return f.dropCache();
        }
        return f.file_for.count() > 0 or f.dropCache();
    }

    fn dropCache(f: *Fonts) bool {
        f.file_for.clearRetainingCapacity();
        for (f.files.items) |file| f.gpa.free(file.path);
        f.files.clearRetainingCapacity();
        return false;
    }

    fn saveCache(f: *Fonts) void {
        var pb: [1024]u8 = undefined;
        const path = cachePath(&pb) orelse return;
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(f.gpa);
        var it = f.file_for.iterator();
        while (it.next()) |e| {
            const file = f.files.items[e.value_ptr.*];
            out.print(f.gpa, "{d}\t{d}\t{d}\t{d}\t{d}\t{s}\n", .{ @backingInt(e.key_ptr.family), @backingInt(e.key_ptr.weight), @intFromBool(e.key_ptr.italic), file.index, @intFromBool(file.color), file.path }) catch return;
        }
        if (std.fs.path.dirname(path)) |d| sys.makePath(d) catch return;
        sys.writeAtomic(path, out.items) catch {};
    }

    fn addFile(f: *Fonts, path: []const u8, index: c_int, color: bool) !u32 {
        for (f.files.items, 0..) |file, i| {
            if (std.mem.eql(u8, file.path, path) and file.index == index) return @intCast(i);
        }
        try f.files.append(f.gpa, .{ .path = try f.gpa.dupeSentinel(u8, path, 0), .index = index, .color = color });
        return @intCast(f.files.items.len - 1);
    }

    /// fontconfig match; returns null when the match is not the family that was asked for.
    fn match(f: *Fonts, family: [:0]const u8, weight: c_int, slant: c_int, strict: bool) ?u32 {
        const pat = c.FcPatternCreate() orelse return null;
        defer c.FcPatternDestroy(pat);
        _ = c.FcPatternAddString(pat, c.FC_FAMILY, family.ptr);
        _ = c.FcPatternAddInteger(pat, c.FC_WEIGHT, weight);
        _ = c.FcPatternAddInteger(pat, c.FC_SLANT, slant);
        _ = c.FcConfigSubstitute(null, pat, c.FcMatchPattern);
        c.FcDefaultSubstitute(pat);
        var res: c.FcResult = undefined;
        const m = c.FcFontMatch(null, pat, &res) orelse return null;
        defer c.FcPatternDestroy(m);
        var fam: [*c]c.FcChar8 = null;
        if (strict) {
            if (c.FcPatternGetString(m, c.FC_FAMILY, 0, &fam) != c.FcResultMatch) return null;
            const got = std.mem.span(@as([*:0]const u8, @ptrCast(fam)));
            if (!std.ascii.eqlIgnoreCase(got, family)) return null;
        }
        var file: [*c]c.FcChar8 = null;
        if (c.FcPatternGetString(m, c.FC_FILE, 0, &file) != c.FcResultMatch) return null;
        var index: c_int = 0;
        _ = c.FcPatternGetInteger(m, c.FC_INDEX, 0, &index);
        var color: c.FcBool = 0;
        _ = c.FcPatternGetBool(m, c.FC_COLOR, 0, &color);
        return f.addFile(std.mem.span(@as([*:0]const u8, @ptrCast(file))), index, color != 0) catch null;
    }

    fn findFiles(f: *Fonts) !void {
        const weights = [_]struct { w: Weight, fc: c_int }{
            .{ .w = .regular, .fc = c.FC_WEIGHT_REGULAR },
            .{ .w = .medium, .fc = c.FC_WEIGHT_MEDIUM },
            .{ .w = .semibold, .fc = c.FC_WEIGHT_SEMIBOLD },
            .{ .w = .bold, .fc = c.FC_WEIGHT_BOLD },
        };
        for ([_]Family{ .sans, .mono, .display }) |fam| {
            for (weights) |w| for ([_]bool{ false, true }) |it| {
                const slant: c_int = if (it) c.FC_SLANT_ITALIC else c.FC_SLANT_ROMAN;
                const id = switch (fam) {
                    .sans => f.match("Inter", w.fc, slant, true) orelse f.match("sans-serif", w.fc, slant, false),
                    .display => f.match("Inter Display", w.fc, slant, true) orelse f.match("Inter", w.fc, slant, true) orelse f.match("sans-serif", w.fc, slant, false),
                    .mono => f.match("OpenMono", w.fc, slant, true) orelse f.match("JetBrainsMono Nerd Font", w.fc, slant, true) orelse f.match("monospace", w.fc, slant, false),
                };
                if (id) |v| try f.file_for.put(f.gpa, .{ .family = fam, .weight = w.w, .italic = it }, v);
            };
        }
        if (f.file_for.count() == 0) return error.NoFonts;
        f.emoji_file = f.match("Noto Color Emoji", c.FC_WEIGHT_REGULAR, c.FC_SLANT_ROMAN, true);
    }

    pub fn fileFor(f: *Fonts, family: Family, style: Style, heading: bool) u32 {
        const fam: Family = if (style.code) .mono else family;
        var w: Weight = if (style.bold) .bold else .regular;
        if (heading and !style.bold) w = .bold;
        const key: FileKey = .{ .family = fam, .weight = w, .italic = style.italic };
        if (f.file_for.get(key)) |v| return v;
        if (f.file_for.get(.{ .family = fam, .weight = .regular, .italic = false })) |v| return v;
        var it = f.file_for.valueIterator();
        return it.next().?.*;
    }

    pub fn fileForWeight(f: *Fonts, family: Family, weight: enum { regular, medium, semibold, bold }) u32 {
        const w: Weight = switch (weight) {
            .regular => .regular,
            .medium => .medium,
            .semibold => .semibold,
            .bold => .bold,
        };
        return f.file_for.get(.{ .family = family, .weight = w, .italic = false }) orelse f.fileFor(family, .{}, false);
    }

    /// The face for a file at a pixel size, created on first use.
    pub fn face(f: *Fonts, file: u32, size: f32) !u32 {
        const s26: u32 = @intFromFloat(@round(size * 64));
        const key = (@as(u64, file) << 32) | s26;
        if (f.sized_for.get(key)) |v| return v;
        const info = f.files.items[file];
        var ft: c.FT_Face = null;
        if (c.FT_New_Face(f.lib, info.path.ptr, info.index, &ft) != 0) return error.FreeType;
        var sz: Sized = .{ .ft = ft, .hb = undefined, .size = size, .file = file, .ascent = 0, .descent = 0 };
        if (c.FT_HAS_COLOR(ft) and ft.*.num_fixed_sizes > 0) {
            // colour bitmaps: choose the strike closest above the wanted size
            var best: c_int = 0;
            var i: c_int = 0;
            while (i < ft.*.num_fixed_sizes) : (i += 1) {
                const h = ft.*.available_sizes[@intCast(i)].height;
                if (h >= @as(c_short, @intFromFloat(size)) and (ft.*.available_sizes[@intCast(best)].height < @as(c_short, @intFromFloat(size)) or h < ft.*.available_sizes[@intCast(best)].height)) best = i;
            }
            _ = c.FT_Select_Size(ft, best);
            const strike: f32 = @floatFromInt(ft.*.size.*.metrics.y_ppem);
            sz.scale = size / @max(strike, 1);
            sz.color = true;
        } else {
            _ = c.FT_Set_Char_Size(ft, 0, @intCast(s26), 72, 72);
        }
        sz.hb = c.hb_ft_font_create_referenced(ft) orelse return error.HarfBuzz;
        c.hb_ft_font_set_load_flags(sz.hb, c.FT_LOAD_TARGET_LIGHT | c.FT_LOAD_COLOR);
        const m = ft.*.size.*.metrics;
        sz.ascent = @as(f32, @floatFromInt(m.ascender)) / 64 * sz.scale;
        sz.descent = -@as(f32, @floatFromInt(m.descender)) / 64 * sz.scale;
        try f.sized.append(f.gpa, sz);
        const id: u32 = @intCast(f.sized.items.len - 1);
        try f.sized_for.put(f.gpa, key, id);
        return id;
    }

    fn hasGlyph(f: *Fonts, file: u32, size: f32, cp: u32) bool {
        const id = f.face(file, size) catch return false;
        return c.FT_Get_Char_Index(f.sized.items[id].ft, cp) != 0;
    }

    fn fallbackFor(f: *Fonts, cp: u32) ?u32 {
        if (f.fallback.get(cp)) |v| return v;
        f.fcReady();
        var found: ?u32 = null;
        const pat = c.FcPatternCreate();
        if (pat) |p| {
            defer c.FcPatternDestroy(p);
            const cs = c.FcCharSetCreate();
            defer c.FcCharSetDestroy(cs);
            _ = c.FcCharSetAddChar(cs, cp);
            _ = c.FcPatternAddCharSet(p, c.FC_CHARSET, cs);
            _ = c.FcConfigSubstitute(null, p, c.FcMatchPattern);
            c.FcDefaultSubstitute(p);
            var res: c.FcResult = undefined;
            if (c.FcFontMatch(null, p, &res)) |m| {
                defer c.FcPatternDestroy(m);
                var mcs: ?*c.FcCharSet = null;
                if (c.FcPatternGetCharSet(m, c.FC_CHARSET, 0, &mcs) == c.FcResultMatch and c.FcCharSetHasChar(mcs, cp) != 0) {
                    var file: [*c]c.FcChar8 = null;
                    var index: c_int = 0;
                    if (c.FcPatternGetString(m, c.FC_FILE, 0, &file) == c.FcResultMatch) {
                        _ = c.FcPatternGetInteger(m, c.FC_INDEX, 0, &index);
                        found = f.addFile(std.mem.span(@as([*:0]const u8, @ptrCast(file))), index, false) catch null;
                    }
                }
            }
        }
        f.fallback.put(f.gpa, cp, found) catch {};
        return found;
    }

    fn isEmoji(cp: u32) bool {
        return (cp >= 0x1F000 and cp <= 0x1FAFF) or (cp >= 0x2600 and cp <= 0x27BF) or (cp >= 0x2B00 and cp <= 0x2BFF) or cp == 0x00A9 or cp == 0x00AE or (cp >= 0x2190 and cp <= 0x21FF and false);
    }

    fn joins(cp: u32) bool {
        // combining marks, joiners and variation selectors stay with the character before them
        return cp == 0x200D or (cp >= 0xFE00 and cp <= 0xFE0F) or (cp >= 0x0300 and cp <= 0x036F) or (cp >= 0x1F3FB and cp <= 0x1F3FF) or (cp >= 0xE0020 and cp <= 0xE007F);
    }

    /// Shapes text[start..end] (whole `text` is context) and appends glyphs to `out`.
    /// Returns the total advance in pixels.
    pub fn shape(f: *Fonts, out: *std.ArrayList(Shaped), text: []const u8, start: usize, end: usize, file: u32, size: f32) !f32 {
        var x: f32 = 0;
        var i = start;
        while (i < end) {
            // choose the file for this stretch of codepoints
            var j = i;
            var run_file: ?u32 = null;
            while (j < end) {
                const len = std.unicode.utf8ByteSequenceLength(text[j]) catch 1;
                const cp = std.unicode.utf8Decode(text[j..@min(j + len, end)]) catch 0xFFFD;
                var want: u32 = file;
                if (run_file != null and joins(cp)) {
                    want = run_file.?;
                } else if (cp == '\n' or cp == '\t' or cp < 0x20) {
                    want = run_file orelse file;
                } else if (isEmoji(cp) and f.emoji_file != null and f.hasGlyph(f.emoji_file.?, size, cp)) {
                    want = f.emoji_file.?;
                } else if (!f.hasGlyph(file, size, cp)) {
                    if (f.fallbackFor(cp)) |fb| want = fb;
                }
                if (run_file == null) run_file = want else if (run_file.? != want) break;
                j += len;
            }
            if (j == i) j = i + 1;
            x += try f.shapeRun(out, text, i, @min(j, end), run_file orelse file, size, x);
            i = j;
        }
        return x;
    }

    fn shapeRun(f: *Fonts, out: *std.ArrayList(Shaped), text: []const u8, start: usize, end: usize, file: u32, size: f32, x0: f32) !f32 {
        const fid = try f.face(file, size);
        const sz = f.sized.items[fid];
        c.hb_buffer_clear_contents(f.buf);
        c.hb_buffer_add_utf8(f.buf, text.ptr, @intCast(text.len), @intCast(start), @intCast(end - start));
        c.hb_buffer_guess_segment_properties(f.buf);
        c.hb_shape(sz.hb, f.buf, null, 0);
        var n: c_uint = 0;
        const infos = c.hb_buffer_get_glyph_infos(f.buf, &n);
        const pos = c.hb_buffer_get_glyph_positions(f.buf, &n);
        var x: f32 = 0;
        var k: usize = 0;
        while (k < n) : (k += 1) {
            const adv = @as(f32, @floatFromInt(pos[k].x_advance)) / 64 * sz.scale;
            const cl = infos[k].cluster;
            const ch = if (cl < text.len) text[cl] else 0;
            const control = ch == '\n' or ch == '\t';
            try out.append(f.gpa, .{
                .face = fid,
                .gid = if (control) 0 else infos[k].codepoint,
                .x = x0 + x + @as(f32, @floatFromInt(pos[k].x_offset)) / 64 * sz.scale,
                .y = -@as(f32, @floatFromInt(pos[k].y_offset)) / 64 * sz.scale,
                .adv = if (ch == '\n') 0 else adv,
                .cluster = cl,
            });
            x += if (ch == '\n') 0 else adv;
        }
        return x;
    }

    /// The rasterized glyph (rendered into the atlas on first use).
    pub fn glyph(f: *Fonts, face_id: u32, gid: u32, sub: u32) Glyph {
        const key = (@as(u64, face_id) << 34) | (@as(u64, gid) << 2) | sub;
        if (f.glyphs.get(key)) |g| return g;
        const g = f.render(face_id, gid, sub) catch Glyph{};
        f.glyphs.put(f.gpa, key, g) catch {};
        return g;
    }

    fn render(f: *Fonts, face_id: u32, gid: u32, sub: u32) !Glyph {
        const sz = f.sized.items[face_id];
        const ft = sz.ft;
        if (gid == 0) return .{};
        const flags: c.FT_Int32 = if (sz.color) c.FT_LOAD_COLOR else c.FT_LOAD_TARGET_LIGHT | c.FT_LOAD_NO_BITMAP;
        if (c.FT_Load_Glyph(ft, gid, flags) != 0) return .{};
        const slot = ft.*.glyph;
        if (slot.*.format == c.FT_GLYPH_FORMAT_OUTLINE) {
            c.FT_Outline_Translate(&slot.*.outline, @intCast(sub * 16), 0);
            if (c.FT_Render_Glyph(slot, if (f.lcd) c.FT_RENDER_MODE_LCD else c.FT_RENDER_MODE_LIGHT) != 0) return .{};
        }
        const bm = slot.*.bitmap;
        const lcd = bm.pixel_mode == c.FT_PIXEL_MODE_LCD;
        if (bm.width == 0 or bm.rows == 0) return .{};
        const rgba = bm.pixel_mode == c.FT_PIXEL_MODE_BGRA;
        const p = if (rgba) &f.rgba else &f.mask;
        const at = p.place(bm.width, bm.rows) orelse {
            f.reset();
            return .{};
        };
        const size = gl.Renderer.atlas_size;
        var row: usize = 0;
        while (row < bm.rows) : (row += 1) {
            const src = bm.buffer + row * @as(usize, @intCast(@abs(bm.pitch)));
            const dst = p.pixels[((at[1] + row) * size + at[0]) * p.bpp ..];
            if (rgba) {
                var col: usize = 0;
                while (col < bm.width) : (col += 1) {
                    // FreeType BGRA is premultiplied already
                    dst[col * 4 + 0] = src[col * 4 + 2];
                    dst[col * 4 + 1] = src[col * 4 + 1];
                    dst[col * 4 + 2] = src[col * 4 + 0];
                    dst[col * 4 + 3] = src[col * 4 + 3];
                }
            } else if (bm.pixel_mode == c.FT_PIXEL_MODE_GRAY or lcd) {
                @memcpy(dst[0..bm.width], src[0..bm.width]);
            } else return .{};
        }
        const fs: f32 = @floatFromInt(size);
        const s = sz.scale;
        return .{
            .uv = .{
                @as(f32, @floatFromInt(at[0])) / fs,            @as(f32, @floatFromInt(at[1])) / fs,
                @as(f32, @floatFromInt(at[0] + bm.width)) / fs, @as(f32, @floatFromInt(at[1] + bm.rows)) / fs,
            },
            .w = @as(f32, @floatFromInt(if (lcd) bm.width / 3 else bm.width)) * s,
            .h = @as(f32, @floatFromInt(bm.rows)) * s,
            .left = @as(f32, @floatFromInt(slot.*.bitmap_left)) * s,
            .top = @as(f32, @floatFromInt(slot.*.bitmap_top)) * s,
            .rgba = rgba,
            .lcd = lcd,
            .empty = false,
        };
    }

    /// LCD subpixel text on or off.
    pub fn setLcd(f: *Fonts, on: bool) void {
        if (f.lcd == on) return;
        f.lcd = on;
        f.reset();
    }

    /// Atlas overflow: start over. Glyphs are rendered again as they are drawn.
    fn reset(f: *Fonts) void {
        f.glyphs.clearRetainingCapacity();
        f.mask.reset();
        f.rgba.reset();
        f.generation +%= 1;
    }

    /// Sends changed atlas rows to the GPU.
    pub fn upload(f: *Fonts, r: *gl.Renderer) void {
        inline for (.{ &f.mask, &f.rgba }) |p| {
            if (p.dirty1 > p.dirty0) {
                r.uploadAtlas(p.bpp == 4, p.pixels, p.dirty0, p.dirty1);
                p.dirty0 = std.math.maxInt(u32);
                p.dirty1 = 0;
            }
        }
    }

    pub fn metrics(f: *Fonts, file: u32, size: f32) struct { ascent: f32, descent: f32 } {
        const id = f.face(file, size) catch return .{ .ascent = size * 0.95, .descent = size * 0.25 };
        const s = f.sized.items[id];
        return .{ .ascent = s.ascent, .descent = s.descent };
    }

    /// Draws a shaped run. (x, baseline) is the pen position of the run start.
    pub fn draw(f: *Fonts, r: *gl.Renderer, glyphs: []const Shaped, x: f32, baseline: f32, col: theme.Color) void {
        if (r.vec) |v| return f.drawVector(v, glyphs, x, baseline, col);
        for (glyphs) |s| {
            if (s.gid == 0) continue;
            // quarter-pixel positions: the glyph is rasterized shifted by the fraction
            const q = @round((x + s.x) * 4);
            const g = f.glyph(s.face, s.gid, @intFromFloat(@mod(q, 4)));
            if (g.empty) continue;
            const px = @floor(q / 4) + g.left;
            const py = @round(baseline + s.y) - g.top;
            r.glyph(px, py, g.w, g.h, g.uv, col, if (g.rgba) .rgba else if (g.lcd) .lcd else .mask);
        }
    }

    fn drawVector(f: *Fonts, v: *vecout.Doc, glyphs: []const Shaped, x: f32, baseline: f32, col: theme.Color) void {
        var ids: [256]u32 = undefined;
        var xs: [256][2]f32 = undefined;
        var i: usize = 0;
        while (i < glyphs.len) {
            const run_face = glyphs[i].face;
            var n: usize = 0;
            while (i < glyphs.len and glyphs[i].face == run_face and n < ids.len) : (i += 1) {
                if (glyphs[i].gid == 0) continue;
                ids[n] = glyphs[i].gid;
                xs[n] = .{ x + glyphs[i].x, baseline + glyphs[i].y };
                n += 1;
            }
            if (run_face >= f.sized.items.len) continue;
            const sz = f.sized.items[run_face];
            if (sz.color) continue;
            const info = f.files.items[sz.file];
            v.glyphRun(info.path, info.index, sz.size, ids[0..n], xs[0..n], col);
        }
    }

    pub fn mathFile(f: *Fonts) ?u32 {
        if (f.math_file) |m| return if (m == std.math.maxInt(u32)) null else m;
        f.math_file = std.math.maxInt(u32);
        const data = @embedFile("math_font");
        var pb: [1024]u8 = undefined;
        const cache = if (sys.getenv("XDG_CACHE_HOME")) |x| std.fmt.bufPrint(&pb, "{s}/lekha", .{x}) catch return null else std.fmt.bufPrint(&pb, "{s}/.cache/lekha", .{sys.getenv("HOME") orelse "/tmp"}) catch return null;
        var fb: [1100]u8 = undefined;
        const path = std.fmt.bufPrint(&fb, "{s}/STIXTwoMath-Regular.otf", .{cache}) catch return null;
        const st = sys.stamp(path);
        if (st == null or st.?.size != data.len) {
            sys.makePath(cache) catch return null;
            sys.writeAtomic(path, data) catch return null;
        }
        const id = f.addFile(path, 0, false) catch return null;
        f.math_file = id;
        return id;
    }

    pub fn ftLib(f: *Fonts) c.FT_Library {
        return f.lib;
    }

    pub fn deinit(f: *Fonts) void {
        for (f.sized.items) |s| c.hb_font_destroy(s.hb);
        for (f.files.items) |file| f.gpa.free(file.path);
        f.files.deinit(f.gpa);
        f.sized.deinit(f.gpa);
        f.sized_for.deinit(f.gpa);
        f.glyphs.deinit(f.gpa);
        f.file_for.deinit(f.gpa);
        f.fallback.deinit(f.gpa);
        std.heap.page_allocator.free(f.mask.pixels);
        std.heap.page_allocator.free(f.rgba.pixels);
        c.hb_buffer_destroy(f.buf);
        _ = c.FT_Done_FreeType(f.lib);
        f.gpa.destroy(f);
    }
};

/// Simple one-line text for UI chrome: shapes into a reusable buffer.
pub const Line = struct {
    glyphs: std.ArrayList(Shaped) = .empty,
    width: f32 = 0,

    pub fn set(l: *Line, f: *Fonts, text: []const u8, file: u32, size: f32) void {
        l.glyphs.clearRetainingCapacity();
        l.width = f.shape(&l.glyphs, text, 0, text.len, file, size) catch 0;
    }
    /// Index of the last glyph that ends at or before max_w (for ellipsizing).
    pub fn fit(l: *const Line, max_w: f32) usize {
        for (l.glyphs.items, 0..) |g, i| if (g.x + g.adv > max_w) return i;
        return l.glyphs.items.len;
    }
    pub fn deinit(l: *Line, gpa: std.mem.Allocator) void {
        l.glyphs.deinit(gpa);
    }
};
