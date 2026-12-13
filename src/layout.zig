//! Text layout of one block: style runs are shaped with HarfBuzz, lines are broken at ICU line
//! break opportunities, and caret stops sit on ICU grapheme boundaries (so the caret never lands
//! inside an emoji or a combining sequence). Layouts are cached per block and rebuilt only when
//! the block, the width or the atlas generation changes.
const std = @import("std");
const font = @import("font.zig");
const math = @import("math.zig");
const doc = @import("doc.zig");
const table = @import("table.zig");

extern fn lk_brk_open(kind: c_int, text: [*]const u16, len: c_int) ?*anyopaque;
extern fn lk_brk_first(b: *anyopaque) c_int;
extern fn lk_brk_next(b: *anyopaque) c_int;
extern fn lk_brk_following(b: *anyopaque, off: c_int) c_int;
extern fn lk_brk_preceding(b: *anyopaque, off: c_int) c_int;
extern fn lk_brk_rule(b: *anyopaque) c_int;
extern fn lk_brk_close(b: *anyopaque) void;

/// Text sizes are Mac points: on this 144 ppi panel one point is 144/127 pixels.
pub const pt_px: f32 = 144.0 / 127.0;

pub const Typo = struct {
    size: f32,
    line: f32,
    family: font.Family,
    heading: bool = false,
    before: f32 = 0,
    after: f32 = 0,
};

pub fn typo(kind: doc.Kind, scale: f32) Typo {
    const s = pt_px * scale;
    return switch (kind) {
        .h1 => .{ .size = 24 * s, .line = 1.22, .family = .display, .heading = true, .before = 14 * s, .after = 6 * s },
        .h2 => .{ .size = 18 * s, .line = 1.25, .family = .display, .heading = true, .before = 12 * s, .after = 4 * s },
        .h3 => .{ .size = 15 * s, .line = 1.3, .family = .sans, .heading = true, .before = 8 * s, .after = 2 * s },
        .code => .{ .size = 12 * s, .line = 1.5, .family = .mono },
        .chart => .{ .size = 11 * s, .line = 1.45, .family = .mono, .before = 4 * s, .after = 4 * s },
        .image => .{ .size = 11 * s, .line = 1.4, .family = .sans, .before = 6 * s, .after = 6 * s },
        .table => .{ .size = 12 * s, .line = 1.85, .family = .sans, .before = 6 * s, .after = 6 * s },
        .page_break => .{ .size = 11 * s, .line = 1.0, .family = .sans },
        .p => .{ .size = 13 * s, .line = 1.45, .family = .sans, .after = 5 * s },
        else => .{ .size = 13 * s, .line = 1.45, .family = .sans },
    };
}

/// The first line of a note is its title (as in Apple Notes) unless it has another type.
pub fn typoFor(kind: doc.Kind, title: bool, scale: f32) Typo {
    const s = pt_px * scale;
    if (title and kind == .p) return .{ .size = 21 * s, .line = 1.22, .family = .display, .heading = true, .before = 0, .after = 8 * s };
    return typo(kind, scale);
}

pub const Line = struct {
    /// top of the line, relative to the block's top
    y: f32,
    h: f32,
    baseline: f32,
    g0: u32,
    g1: u32,
    /// x of the line's first glyph in the unbroken run (subtract from glyph x)
    x0: f32,
    byte0: u32,
    byte1: u32,
};

pub const Caret = struct { off: u32, x: f32, line: u32 };

pub const Layout = struct {
    block_version: u32 = std.math.maxInt(u32),
    width: f32 = -1,
    lscale: f32 = -1,
    gen: u32 = std.math.maxInt(u32),
    title: bool = false,
    /// room above the text (a chart block's chart)
    lead: f32 = 0,
    /// only the chart shows: its data is folded away (the caret is in another block). The
    /// lines are still laid out, below the block's height, so caret moves into it work.
    fold: bool = false,
    glyphs: std.ArrayList(font.Shaped) = .empty,
    lines: std.ArrayList(Line) = .empty,
    carets: std.ArrayList(Caret) = .empty,
    /// left edge of the text inside the block (indent + list gutter)
    text_x: f32 = 0,
    /// table blocks: column edges (relative to text_x), one more than the columns
    cols: std.ArrayList(f32) = .empty,
    /// table blocks: each line is a row; the cells, as byte ranges, row by row
    grid: table.Grid = .{},
    height: f32 = 0,
    typo: Typo = undefined,
    live: bool = false,
    maths: std.ArrayList(Inline) = .empty,
    math_arena: ?std.heap.ArenaAllocator = null,

    pub const Inline = struct { start: u32, end: u32, glyph: u32 = 0, f: math.Formula, size: f32 };

    pub fn deinit(l: *Layout, gpa: std.mem.Allocator) void {
        l.maths.deinit(gpa);
        if (l.math_arena) |*ar| ar.deinit();
        l.glyphs.deinit(gpa);
        l.lines.deinit(gpa);
        l.carets.deinit(gpa);
        l.cols.deinit(gpa);
        l.grid.deinit(gpa);
    }

    pub fn cellPad(l: *const Layout) f32 {
        return @round(l.typo.size * 0.62);
    }

    pub fn lineOf(l: *const Layout, off: u32) u32 {
        for (l.carets.items) |cr| if (cr.off == off) return cr.line;
        var best: u32 = 0;
        for (l.lines.items, 0..) |ln, i| if (off >= ln.byte0) {
            best = @intCast(i);
        };
        return best;
    }

    /// Caret x (relative to text_x) and line for a byte offset.
    pub fn caretAt(l: *const Layout, off: u32) Caret {
        var best: Caret = if (l.carets.items.len > 0) l.carets.items[0] else .{ .off = 0, .x = 0, .line = 0 };
        for (l.carets.items) |cr| {
            if (cr.off <= off) best = cr else break;
        }
        return best;
    }

    /// Nearest caret stop to (x, y) in block coordinates (x relative to text_x).
    pub fn hit(l: *const Layout, x: f32, y: f32) u32 {
        var li: u32 = 0;
        for (l.lines.items, 0..) |ln, i| {
            if (y >= ln.y) li = @intCast(i);
        }
        var best: u32 = 0;
        var dist: f32 = std.math.inf(f32);
        for (l.carets.items) |cr| {
            if (cr.line != li) continue;
            const dd = @abs(cr.x - x);
            if (dd < dist) {
                dist = dd;
                best = cr.off;
            }
        }
        return best;
    }

    /// Previous / next grapheme boundary.
    pub fn stepLeft(l: *const Layout, off: u32) u32 {
        var prev: u32 = 0;
        for (l.carets.items) |cr| {
            if (cr.off >= off) break;
            prev = cr.off;
        }
        return prev;
    }
    pub fn stepRight(l: *const Layout, off: u32) u32 {
        for (l.carets.items) |cr| if (cr.off > off) return cr.off;
        return off;
    }
};

/// UTF-8 to UTF-16 with a map from each UTF-16 index back to its UTF-8 byte offset.
const U16 = struct {
    units: std.ArrayList(u16) = .empty,
    to8: std.ArrayList(u32) = .empty,

    fn build(u: *U16, gpa: std.mem.Allocator, text: []const u8) !void {
        u.units.clearRetainingCapacity();
        u.to8.clearRetainingCapacity();
        var i: usize = 0;
        while (i < text.len) {
            const n = std.unicode.utf8ByteSequenceLength(text[i]) catch 1;
            const cp: u21 = std.unicode.utf8Decode(text[i..@min(i + n, text.len)]) catch 0xFFFD;
            if (cp >= 0x10000) {
                const v = cp - 0x10000;
                try u.units.append(gpa, @intCast(0xD800 + (v >> 10)));
                try u.units.append(gpa, @intCast(0xDC00 + (v & 0x3FF)));
                try u.to8.append(gpa, @intCast(i));
                try u.to8.append(gpa, @intCast(i));
            } else {
                try u.units.append(gpa, @intCast(cp));
                try u.to8.append(gpa, @intCast(i));
            }
            i += n;
        }
        try u.to8.append(gpa, @intCast(text.len));
    }
    fn deinit(u: *U16, gpa: std.mem.Allocator) void {
        u.units.deinit(gpa);
        u.to8.deinit(gpa);
    }
};

/// Byte offsets of ICU boundaries of `kind` (0 grapheme, 1 word, 2 line), always including 0
/// and text.len.
pub fn boundaries(gpa: std.mem.Allocator, out: *std.ArrayList(u32), text: []const u8, kind: c_int) !void {
    out.clearRetainingCapacity();
    try out.append(gpa, 0);
    if (text.len == 0) return;
    var u: U16 = .{};
    defer u.deinit(gpa);
    try u.build(gpa, text);
    if (lk_brk_open(kind, u.units.items.ptr, @intCast(u.units.items.len))) |bi| {
        defer lk_brk_close(bi);
        _ = lk_brk_first(bi);
        while (true) {
            const n = lk_brk_next(bi);
            if (n < 0) break;
            const b = u.to8.items[@intCast(n)];
            if (b > out.items[out.items.len - 1]) try out.append(gpa, b);
        }
    }
    if (out.items[out.items.len - 1] != text.len) try out.append(gpa, @intCast(text.len));
}

/// Word boundary helpers (Ctrl+Left/Right, double-click).
pub fn wordLeft(gpa: std.mem.Allocator, text: []const u8, off: u32) u32 {
    var b: std.ArrayList(u32) = .empty;
    defer b.deinit(gpa);
    boundaries(gpa, &b, text, 1) catch return 0;
    var best: u32 = 0;
    for (b.items) |x| {
        if (x >= off) break;
        // skip boundaries that start whitespace
        if (x < text.len and isSpace(text[x])) continue;
        best = x;
    }
    return best;
}

pub fn wordRight(gpa: std.mem.Allocator, text: []const u8, off: u32) u32 {
    var b: std.ArrayList(u32) = .empty;
    defer b.deinit(gpa);
    boundaries(gpa, &b, text, 1) catch return @intCast(text.len);
    for (b.items) |x| {
        if (x <= off) continue;
        if (x > 0 and isSpace(text[x - 1]) and x < text.len) continue;
        return x;
    }
    return @intCast(text.len);
}

pub fn wordAt(gpa: std.mem.Allocator, text: []const u8, off: u32) [2]u32 {
    var b: std.ArrayList(u32) = .empty;
    defer b.deinit(gpa);
    boundaries(gpa, &b, text, 1) catch return .{ off, off };
    var lo: u32 = 0;
    var hi: u32 = @intCast(text.len);
    for (b.items) |x| {
        if (x <= off) lo = x;
        if (x > off) {
            hi = x;
            break;
        }
    }
    return .{ lo, hi };
}

fn isSpace(ch: u8) bool {
    return ch == ' ' or ch == '\t' or ch == '\n';
}

pub const Engine = struct {
    gpa: std.mem.Allocator,
    fonts: *font.Fonts,
    scratch: std.ArrayList(u32) = .empty,

    /// Lays out `b` for a content width; reuses the cache when nothing changed.
    pub fn layout(e: *Engine, l: *Layout, b: *const doc.Block, width: f32, scale: f32, title: bool, lead: f32, fold: bool, live_in: bool) !void {
        const live = live_in and hasInlineMath(b);
        if (l.block_version == b.version and l.width == width and l.lscale == scale and l.gen == e.fonts.generation and l.title == title and l.lead == lead and l.fold == fold and l.live == live) return;
        l.lscale = scale;
        l.live = live;
        l.maths.clearRetainingCapacity();
        if (l.math_arena) |*ar| _ = ar.reset(.retain_capacity);
        defer if (fold) {
            // room under the chart for its type chip
            l.height = l.typo.before + lead + 18 * pt_px * scale + l.typo.after;
        };
        l.fold = fold;
        l.title = title;
        l.lead = lead;
        const gpa = e.gpa;
        l.block_version = b.version;
        l.width = width;
        l.gen = e.fonts.generation;
        l.glyphs.clearRetainingCapacity();
        l.lines.clearRetainingCapacity();
        l.carets.clearRetainingCapacity();
        l.cols.clearRetainingCapacity();
        const t = typoFor(b.attrs.kind, title, scale);
        l.typo = t;
        const indent: f32 = @as(f32, @floatFromInt(b.attrs.indent)) * 22 * pt_px * scale;
        const gutter: f32 = switch (b.attrs.kind) {
            .bullet, .number, .check => 20 * pt_px * scale,
            .quote => 14 * pt_px * scale,
            .code, .chart => 10 * pt_px * scale,
            else => 0,
        };
        l.text_x = indent + gutter;
        const avail = @max(width - l.text_x - (if (b.attrs.kind == .code or b.attrs.kind == .chart) 10 * pt_px * scale else 0), 40);
        const text = b.text.items;

        if (live) {
            if (l.math_arena == null) l.math_arena = std.heap.ArenaAllocator.init(gpa);
            const al = l.math_arena.?.allocator();
            var it: MathIter = .{ .text = text, .styles = b.styles.items };
            while (it.next()) |sp| {
                const f = (math.layout(al, e.fonts, text[sp[0] + 1 .. sp[1] - 1], false) catch null) orelse continue;
                try l.maths.append(gpa, .{ .start = sp[0], .end = sp[1], .f = f, .size = t.size * 1.08 });
            }
        }
        // shape style runs (a run changes where the font file changes)
        var x: f32 = 0;
        var i: usize = 0;
        var mi: usize = 0;
        while (i < text.len) {
            if (mi < l.maths.items.len and l.maths.items[mi].start == i) {
                const im = &l.maths.items[mi];
                const k = im.size / math.ref_px;
                im.glyph = @intCast(l.glyphs.items.len);
                const w = im.f.w * k + 2 * scale;
                try l.glyphs.append(gpa, .{ .face = 0, .gid = 0, .x = x + scale, .y = 0, .adv = w, .cluster = @intCast(i) });
                x += w;
                i = im.end;
                mi += 1;
                continue;
            }
            const f0 = e.fonts.fileFor(t.family, font.Style.from(b.styles.items[i]), t.heading);
            var j = i + 1;
            const stop: usize = if (mi < l.maths.items.len) l.maths.items[mi].start else text.len;
            while (j < stop and e.fonts.fileFor(t.family, font.Style.from(b.styles.items[j]), t.heading) == f0) j += 1;
            // never split a UTF-8 sequence between runs
            while (j < text.len and (text[j] & 0xC0) == 0x80) j += 1;
            const before = l.glyphs.items.len;
            const adv = try e.fonts.shape(&l.glyphs, text, i, j, f0, t.size);
            for (l.glyphs.items[before..]) |*g| g.x += x;
            x += adv;
            i = j;
        }

        const lh = t.size * t.line;
        const m = e.fonts.metrics(e.fonts.fileFor(t.family, .{}, t.heading), t.size);
        const base_off = (lh - (m.ascent + m.descent)) / 2 + m.ascent;

        if (b.attrs.kind == .table) {
            try e.tableLines(l, b, avail, scale, lead);
            return e.caretStops(l, text);
        }

        // line breaking
        try boundaries(gpa, &e.scratch, text, 2);
        const breaks = e.scratch.items;
        var y: f32 = t.before + lead;
        var g0: u32 = 0;
        var byte0: u32 = 0;
        const ng: u32 = @intCast(l.glyphs.items.len);
        while (true) {
            const x0 = if (g0 < ng) l.glyphs.items[g0].x else x;
            var g = g0;
            var cut_byte: u32 = @intCast(text.len);
            var cut_glyph: u32 = ng;
            while (g < ng) : (g += 1) {
                const gl = l.glyphs.items[g];
                const cl = gl.cluster;
                if (cl < text.len and text[cl] == '\n') {
                    cut_byte = cl + 1;
                    cut_glyph = g + 1;
                    break;
                }
                const ws = cl < text.len and isSpace(text[cl]);
                if (!ws and gl.x + gl.adv - x0 > avail and g > g0) {
                    // last break opportunity in (byte0, cl]
                    var best: ?u32 = null;
                    for (breaks) |bk| {
                        if (bk > byte0 and bk <= cl) best = bk;
                        if (bk > cl) break;
                    }
                    const at = best orelse cl;
                    cut_byte = at;
                    var k = g0;
                    while (k < ng and l.glyphs.items[k].cluster < at) k += 1;
                    cut_glyph = if (k == g0) g0 + 1 else k;
                    if (cut_glyph > g0 and best == null) cut_byte = if (cut_glyph < ng) l.glyphs.items[cut_glyph].cluster else @intCast(text.len);
                    break;
                }
            }
            var top_extra: f32 = 0;
            var bot_extra: f32 = 0;
            for (l.maths.items) |im| if (im.glyph >= g0 and im.glyph < cut_glyph) {
                const k = im.size / math.ref_px;
                top_extra = @max(top_extra, im.f.h * k + 2 * scale - base_off);
                bot_extra = @max(bot_extra, im.f.d * k + 2 * scale - (lh - base_off));
            };
            try l.lines.append(gpa, .{ .y = y, .h = lh + top_extra + bot_extra, .baseline = y + top_extra + base_off, .g0 = g0, .g1 = cut_glyph, .x0 = x0, .byte0 = byte0, .byte1 = cut_byte });
            y += lh + top_extra + bot_extra;
            if (cut_glyph >= ng) {
                // a trailing newline opens an empty last line
                if (text.len > 0 and text[text.len - 1] == '\n' and cut_byte == text.len and byte0 != cut_byte) {
                    try l.lines.append(gpa, .{ .y = y, .h = lh, .baseline = y + base_off, .g0 = ng, .g1 = ng, .x0 = x, .byte0 = @intCast(text.len), .byte1 = @intCast(text.len) });
                    y += lh;
                }
                break;
            }
            g0 = cut_glyph;
            byte0 = cut_byte;
        }
        l.height = y + t.after;
        try e.caretStops(l, text);
    }

    /// Caret stops on grapheme boundaries, once the lines are known.
    fn caretStops(e: *Engine, l: *Layout, text: []const u8) !void {
        const gpa = e.gpa;
        try boundaries(gpa, &e.scratch, text, 0);
        for (e.scratch.items) |off| {
            var li: u32 = 0;
            for (l.lines.items, 0..) |ln, k| {
                if (off >= ln.byte0) li = @intCast(k);
            }
            const ln = l.lines.items[li];
            var cx: f32 = 0;
            if (off >= ln.byte1 and li + 1 == l.lines.items.len) {
                // end of the last line
                cx = if (ln.g1 > ln.g0) blk: {
                    const last = l.glyphs.items[ln.g1 - 1];
                    break :blk last.x + last.adv - ln.x0;
                } else 0;
            } else {
                var k = ln.g0;
                while (k < ln.g1 and l.glyphs.items[k].cluster < off) k += 1;
                if (k < ln.g1 and l.glyphs.items[k].cluster == off) {
                    cx = l.glyphs.items[k].x - ln.x0;
                } else if (k > ln.g0) {
                    // inside a ligature: share its advance by bytes
                    const prev = l.glyphs.items[k - 1];
                    const next_cl: u32 = if (k < ln.g1) l.glyphs.items[k].cluster else ln.byte1;
                    const span: f32 = @floatFromInt(@max(next_cl - prev.cluster, 1));
                    const frac: f32 = @as(f32, @floatFromInt(off - prev.cluster)) / span;
                    cx = prev.x - ln.x0 + prev.adv * std.math.clamp(frac, 0, 1);
                } else cx = 0;
            }
            try l.carets.append(gpa, .{ .off = off, .x = cx, .line = li });
        }
        // an empty table row: the caret sits in its first cell
        if (l.cols.items.len > 0) for (l.carets.items) |*cr| {
            const ln = l.lines.items[cr.line];
            if (ln.g1 == ln.g0 or (cr.off == ln.byte0 and cr.x == 0)) cr.x = l.cellPad();
        };
    }

    /// A table: columns as wide as their widest cell (narrowed to fit, longest first), one
    /// line per row, every glyph moved into its column. Glyphs past a narrowed cell's edge
    /// are hidden.
    fn tableLines(e: *Engine, l: *Layout, b: *const doc.Block, avail: f32, scale: f32, lead: f32) !void {
        const gpa = e.gpa;
        const t = l.typo;
        const text = b.text.items;
        try l.grid.build(gpa, text);
        const g = &l.grid;
        const pad = l.cellPad();
        const s = pt_px * scale;
        const glyphs = l.glyphs.items;
        // natural width of every cell, from the shaped run
        var nat = try gpa.alloc(f32, g.cells.items.len);
        defer gpa.free(nat);
        var gi: usize = 0;
        for (g.cells.items, 0..) |cl, ci| {
            while (gi < glyphs.len and glyphs[gi].cluster < cl[0]) gi += 1;
            var k = gi;
            var w: f32 = 0;
            const x0 = if (k < glyphs.len) glyphs[k].x else 0;
            while (k < glyphs.len and glyphs[k].cluster < cl[1]) : (k += 1) w = glyphs[k].x + glyphs[k].adv - x0;
            nat[ci] = w;
        }
        const ncol = @max(g.cols, 1);
        var widths = try gpa.alloc(f32, ncol);
        defer gpa.free(widths);
        const minw = 44 * s;
        @memset(widths, minw);
        for (0..g.rowCount()) |r| {
            const a = g.rows.items[r];
            for (a..g.rows.items[r + 1]) |ci| {
                const c = ci - a;
                widths[c] = @max(widths[c], @min(nat[ci] + 2 * pad, 420 * s));
            }
        }
        // too wide: take the room from the widest columns first
        var total: f32 = 0;
        for (widths) |w| total += w;
        var guard: usize = 0;
        while (total > avail + 0.5 and guard < 64) : (guard += 1) {
            var widest: f32 = 0;
            var second: f32 = minw;
            for (widths) |w| {
                if (w > widest) {
                    second = @max(second, widest);
                    widest = w;
                } else if (w > second and w < widest) second = w;
            }
            if (widest <= minw) break;
            var n_w: f32 = 0;
            for (widths) |w| {
                if (w == widest) n_w += 1;
            }
            const cut = @min(widest - second, (total - avail) / n_w);
            const step = if (cut > 0.01) cut else @min(widest - minw, (total - avail) / n_w);
            for (widths) |*w| {
                if (w.* == widest) w.* -= step;
            }
            total = 0;
            for (widths) |w| total += w;
        }
        l.cols.clearRetainingCapacity();
        var edge: f32 = 0;
        try l.cols.append(gpa, 0);
        for (widths) |w| {
            edge += @round(w);
            try l.cols.append(gpa, edge);
        }

        // move each cell's glyphs into its column
        const lh = t.size * t.line;
        const m = e.fonts.metrics(e.fonts.fileFor(t.family, .{}, t.heading), t.size);
        const base_off = (lh - (m.ascent + m.descent)) / 2 + m.ascent;
        var y: f32 = t.before + lead;
        gi = 0;
        for (0..g.rowCount()) |r| {
            const a = g.rows.items[r];
            const row_g0: u32 = @intCast(gi);
            for (a..g.rows.items[r + 1]) |ci| {
                const c = ci - a;
                const cl = g.cells.items[ci];
                const left = l.cols.items[c] + pad;
                const right = l.cols.items[c + 1] - pad * 0.4;
                const x0 = if (gi < glyphs.len) glyphs[gi].x else 0;
                while (gi < glyphs.len and glyphs[gi].cluster < cl[1]) : (gi += 1) {
                    glyphs[gi].x = left + (glyphs[gi].x - x0);
                    if (glyphs[gi].x + glyphs[gi].adv > right) glyphs[gi].gid = 0;
                }
                // the separator: where the cell's text ends, invisible
                if (gi < glyphs.len and glyphs[gi].cluster == cl[1]) {
                    glyphs[gi].x = left + @min(nat[ci], right - left);
                    glyphs[gi].adv = 0;
                    glyphs[gi].gid = 0;
                    gi += 1;
                }
            }
            const byte0 = g.cells.items[a][0];
            const last = g.cells.items[g.rows.items[r + 1] - 1][1];
            const byte1: u32 = if (last < text.len) last + 1 else @intCast(text.len);
            try l.lines.append(gpa, .{ .y = y, .h = lh, .baseline = y + base_off, .g0 = row_g0, .g1 = @intCast(gi), .x0 = 0, .byte0 = byte0, .byte1 = byte1 });
            y += lh;
        }
        l.height = y + t.after;
    }

    pub fn deinit(e: *Engine) void {
        e.scratch.deinit(e.gpa);
    }
};

pub fn hasInlineMath(b: *const doc.Block) bool {
    switch (b.attrs.kind) {
        .code, .chart, .table, .image, .page_break => return false,
        else => {},
    }
    var it: MathIter = .{ .text = b.text.items, .styles = b.styles.items };
    return it.next() != null;
}

pub const MathIter = struct {
    text: []const u8,
    styles: []const doc.St,
    i: usize = 0,

    pub fn next(m: *MathIter) ?[2]u32 {
        const t = m.text;
        while (m.i < t.len) {
            const s = std.mem.indexOfScalarPos(u8, t, m.i, '$') orelse {
                m.i = t.len;
                return null;
            };
            m.i = s + 1;
            if (s > 0 and t[s - 1] == '\\') continue;
            if (s + 1 < t.len and t[s + 1] == '$') {
                m.i = s + 2;
                continue;
            }
            if (s + 1 >= t.len or t[s + 1] == ' ' or t[s + 1] == '\n') continue;
            if (m.styles.len > s and m.styles[s] & (1 << 4) != 0) continue;
            var e = s + 1;
            var found: ?usize = null;
            while (e < t.len) : (e += 1) {
                if (t[e] == '\n') break;
                if (t[e] == '$' and t[e - 1] != '\\') {
                    if (t[e - 1] == ' ') break;
                    if (e + 1 < t.len and std.ascii.isDigit(t[e + 1])) break;
                    found = e;
                    break;
                }
            }
            const close = found orelse continue;
            m.i = close + 1;
            return .{ @intCast(s), @intCast(close + 1) };
        }
        return null;
    }
};
