//! The page of the open note: where every block and stroke sits, and drawing it.
//! Page coordinates: x from the left edge of the text column, y from the top of the first
//! block. Ink may sit anywhere, also left and right of the column.
const std = @import("std");
const gl = @import("gl.zig");
const font = @import("font.zig");
const doc = @import("doc.zig");
const layout = @import("layout.zig");
const ink = @import("ink.zig");
const theme = @import("theme.zig");
const pdf_mod = @import("pdf.zig");
const math = @import("math.zig");
const tags = @import("tags.zig");
const chart = @import("chart.zig");
const images = @import("images.zig");
const table = @import("table.zig");
const calc = @import("calc.zig");

/// The colour a stroke of `tool` is drawn in.
pub fn inkColor(th: *const theme.Theme, i: theme.Ink, tool: doc.Tool) theme.Color {
    return switch (tool) {
        .marker => th.marker(i),
        .pencil => th.ink(i).alpha(0.9),
        else => th.ink(i),
    };
}

pub fn paperInk(th: *const theme.Theme, i: theme.Ink, tool: doc.Tool, paper: bool) theme.Color {
    if (paper and i == .ink and tool != .marker) {
        const dark: theme.Color = .{ .r = 0.11, .g = 0.105, .b = 0.12 };
        return if (tool == .pencil) dark.alpha(0.9) else dark;
    }
    // laid over the page, see `Fill.multiply`
    if (paper and tool == .marker) return highlighter(i);
    return inkColor(th, i, tool);
}

/// Marker colours for white pages, the same in every theme. Light enough that black text stays
/// clear where they can only lie on top of it, as in an exported PDF.
fn highlighter(i: theme.Ink) theme.Color {
    const col: theme.Color = switch (i) {
        .yellow => .{ .r = 1, .g = 0.84, .b = 0.05 },
        .orange => .{ .r = 1, .g = 0.6, .b = 0.15 },
        .red => .{ .r = 1, .g = 0.36, .b = 0.4 },
        .green => .{ .r = 0.25, .g = 0.82, .b = 0.35 },
        .blue => .{ .r = 0.25, .g = 0.62, .b = 1 },
        .purple => .{ .r = 0.72, .g = 0.42, .b = 0.96 },
        .ink, .accent => .{ .r = 0.6, .g = 0.6, .b = 0.62 },
        _ => theme.Theme.light.ink(i),
    };
    return col.alpha(0.45);
}

const Callout = struct { ink: theme.Ink, head: bool };

/// The callout quote block `bi` belongs to: a run of quote lines from one that starts with
/// "[!kind]", as in Obsidian.
fn calloutAt(d: *const doc.Doc, bi: u32) ?Callout {
    var k = bi;
    while (bi - k < 200) : (k -= 1) {
        const b = &d.blocks.items[k];
        if (b.attrs.kind != .quote) return null;
        if (calloutInk(b.text.items)) |i| return .{ .ink = i, .head = k == bi };
        if (k == 0) return null;
    }
    return null;
}

fn calloutInk(t: []const u8) ?theme.Ink {
    if (!std.mem.startsWith(u8, t, "[!")) return null;
    const end = std.mem.indexOfScalar(u8, t, ']') orelse return null;
    const kinds = [_]struct { name: []const u8, ink: theme.Ink }{
        .{ .name = "tip", .ink = .green },      .{ .name = "success", .ink = .green },  .{ .name = "done", .ink = .green },
        .{ .name = "warning", .ink = .orange }, .{ .name = "caution", .ink = .orange }, .{ .name = "question", .ink = .yellow },
        .{ .name = "danger", .ink = .red },     .{ .name = "error", .ink = .red },      .{ .name = "bug", .ink = .red },
        .{ .name = "example", .ink = .purple }, .{ .name = "important", .ink = .purple },
    };
    for (kinds) |kd| if (std.ascii.eqlIgnoreCase(kd.name, t[2..end])) return kd.ink;
    return if (end > 2) .blue else null;
}

test "callout kinds" {
    try std.testing.expectEqual(theme.Ink.orange, calloutInk("[!Warning] Hot").?);
    try std.testing.expectEqual(theme.Ink.blue, calloutInk("[!note]").?);
    try std.testing.expectEqual(null, calloutInk("[!] x"));
    try std.testing.expectEqual(null, calloutInk("[!note"));
}

pub fn inkFill(tool: doc.Tool) gl.Fill {
    return switch (tool) {
        .marker => .once,
        .pencil => .grain,
        else => .solid,
    };
}

/// `row`: where the sheet's top is when pages show side by side (two to a row).
pub const Sheet = struct { y: f32, h: f32, row: f32 = 0 };

pub const Page = struct {
    gpa: std.mem.Allocator,
    layouts: std.AutoHashMapUnmanaged(u64, layout.Layout) = .empty,
    /// top of block i in page coordinates (parallel to doc.blocks), plus one entry for the end
    tops: std.ArrayList(f32) = .empty,
    sheets: std.ArrayList(Sheet) = .empty,
    text_h: f32 = 0,
    ink_left: f32 = 0,
    ink_right: f32 = 0,
    ink_top: f32 = 0,
    ink_bottom: f32 = 0,
    /// room the app draws below the note (backlinks)
    extra_h: f32 = 0,
    width: f32 = 600,
    scale: f32 = 1,
    paged: bool = false,
    laid_paged: bool = false,
    pdf_overlay: bool = false,
    /// PDF pages drawn with nothing to show yet (tests)
    blank_pages: u32 = 0,
    verts: std.ArrayList([2]f32) = .empty,
    /// glyph ranges not drawn this block (formulas shown as values)
    hide: std.ArrayList([2]u32) = .empty,
    /// where the caret is while drawing (a formula under it shows as written)
    caret: doc.Pos = .{ .block = std.math.maxInt(u32), .off = 0 },
    /// block id to index, rebuilt with the layout
    index: std.AutoHashMapUnmanaged(u64, u32) = .empty,
    // what the current layout was made for
    doc_version: u64 = std.math.maxInt(u64),
    /// the chart block holding the caret shows its data; every other chart folds it away
    open_chart: u64 = 0,
    ink_now: i64 = 0,
    ink_from: i64 = 0,
    ink_to: i64 = 0,
    fill_verts: std.ArrayList([2]f32) = .empty,
    hidden: std.ArrayList(bool) = .empty,
    laid_open: u64 = 0,
    caret_id: u64 = 0,
    active_box: u64 = 0,
    box_caret: u32 = 0,
    laid_caret: u64 = 0,
    key_gen: u32 = std.math.maxInt(u32),
    /// inline calculations: the answer of each line that has one, by block id
    calcs: std.AutoHashMapUnmanaged(u64, calc.Result) = .empty,
    /// chart blocks: parsed data by block id
    charts: std.AutoHashMapUnmanaged(u64, chart.Chart) = .empty,
    /// notebook data for "calendar notes" and friends (owned by the app)
    vault: ?*const chart.Vault = null,
    vault_gen: u32 = 0,
    /// pictures of the open note (owned by the app), and the note's directory
    images: ?*images.Images = null,
    dir: []const u8 = "",

    pub fn deinit(p: *Page) void {
        var it = p.layouts.valueIterator();
        while (it.next()) |l| l.deinit(p.gpa);
        p.layouts.deinit(p.gpa);
        p.tops.deinit(p.gpa);
        p.sheets.deinit(p.gpa);
        p.fill_verts.deinit(p.gpa);
        p.hidden.deinit(p.gpa);
        p.verts.deinit(p.gpa);
        p.hide.deinit(p.gpa);
        p.index.deinit(p.gpa);
        var ci = p.charts.valueIterator();
        while (ci.next()) |ch| ch.deinit();
        p.charts.deinit(p.gpa);
        p.calcs.deinit(p.gpa);
    }

    pub fn reset(p: *Page) void {
        var it = p.layouts.valueIterator();
        while (it.next()) |l| l.deinit(p.gpa);
        p.layouts.clearRetainingCapacity();
        p.doc_version = std.math.maxInt(u64);
        var ci = p.charts.valueIterator();
        while (ci.next()) |ch| ch.deinit();
        p.charts.clearRetainingCapacity();
    }

    /// Brings the layout up to date with the document; cheap when nothing changed. Every
    /// geometry query after an edit must come after this.
    pub fn sync(p: *Page, eng: *layout.Engine, d: *doc.Doc, width: f32, scale: f32) void {
        const vg = if (p.vault) |v| v.gen else 0;
        if (p.doc_version == d.version and p.vault_gen == vg and p.width == width and p.scale == scale and p.key_gen == eng.fonts.generation and p.tops.items.len == d.blocks.items.len + 1 and p.laid_open == p.open_chart and p.laid_caret == p.caret_id and p.laid_paged == p.paged) return;
        p.update(eng, d, width, scale);
    }

    /// How big a picture shows: its own pixels, never wider than the column.
    pub fn imageSize(p: *Page, b: *const doc.Block) [2]f32 {
        const s = p.scale * layout.pt_px;
        if (b.attrs.page > 0) return .{ p.width, @round(p.width * @as(f32, @floatFromInt(@max(b.attrs.aspect, 1000))) / 10000) };
        const ims = p.images orelse return .{ p.width, 60 * s };
        const img = ims.get(p.dir, b.attrs.media);
        if (img.failed or img.w == 0) return .{ p.width, 60 * s };
        const w = @min(@as(f32, @floatFromInt(img.w)), p.width);
        return .{ w, w * @as(f32, @floatFromInt(img.h)) / @as(f32, @floatFromInt(img.w)) };
    }

    /// The picture's box in page coordinates.
    pub fn imageRect(p: *Page, d: *const doc.Doc, bi: u32) gl.Rect {
        const b = &d.blocks.items[bi];
        const sz = p.imageSize(b);
        return .{ .x = 0, .y = p.tops.items[bi] + p.lay(b).typo.before, .w = sz[0], .h = sz[1] };
    }

    /// Width of a chart inside a chart block.
    pub fn chartW(p: *const Page, b: *const doc.Block) f32 {
        const s = p.scale * layout.pt_px;
        return p.width - @as(f32, @floatFromInt(b.attrs.indent)) * 22 * s - 24 * s;
    }

    /// Inline calculations, top to bottom: names defined above are known below.
    fn calculate(p: *Page, d: *const doc.Doc) void {
        p.calcs.clearRetainingCapacity();
        var env: calc.Env = .{};
        for (d.blocks.items) |*b| {
            switch (b.attrs.kind) {
                .h1, .h2, .h3 => {
                    env.endGroup();
                    continue;
                },
                .code, .chart, .table, .image, .page_break => continue,
                else => {},
            }
            if (b.len() == 0) {
                env.endGroup();
                continue;
            }
            // cheap test first: no "=" means no calculation
            if (std.mem.indexOfScalar(u8, b.text.items, '=') == null) continue;
            const res = calc.line(&env, b.text.items) orelse continue;
            p.calcs.put(p.gpa, b.id, .{ .block = b.id, .value = res.value, .show = res.show, .pct = res.pct }) catch {};
        }
    }

    /// The chart's box in page coordinates.
    pub fn chartRect(p: *Page, d: *const doc.Doc, bi: u32) gl.Rect {
        const b = &d.blocks.items[bi];
        const s = p.scale * layout.pt_px;
        const l = p.lay(b);
        const indent = @as(f32, @floatFromInt(b.attrs.indent)) * 22 * s;
        return .{ .x = indent + 12 * s, .y = p.tops.items[bi] + l.typo.before + 6 * s, .w = p.chartW(b), .h = l.lead - 14 * s };
    }

    /// The chart block whose chart (not its data) holds a page point.
    pub fn chartAt(p: *Page, d: *const doc.Doc, x: f32, y: f32) ?u32 {
        if (y > p.text_h or d.blocks.items.len == 0) return null;
        const bi = p.blockAt(y);
        const b = &d.blocks.items[bi];
        if (b.attrs.kind != .chart) return null;
        const rc = p.chartRect(d, bi);
        if (x < rc.x - 12 * p.scale or x > rc.x + rc.w + 12 * p.scale) return null;
        if (y >= rc.y - 6 * p.scale and y <= rc.y + rc.h + 4 * p.scale) return bi;
        // the type chip sits in the data band, right under the chart
        if (p.chartChip(d, bi, x, y)) return bi;
        return null;
    }

    /// Is a page point on the chart's type chip?
    pub fn chartChip(p: *Page, d: *const doc.Doc, bi: u32, x: f32, y: f32) bool {
        const b = &d.blocks.items[bi];
        const ch = p.charts.getPtr(b.id) orelse return false;
        if (ch.kind == .math) return false;
        const cr = chart.chipRect(ch, p.chartRect(d, bi), p.scale * layout.pt_px);
        return cr.contains(x, y);
    }

    pub fn chartOf(p: *Page, b: *const doc.Block) ?*chart.Chart {
        return p.charts.getPtr(b.id);
    }

    pub fn lay(p: *Page, b: *const doc.Block) *layout.Layout {
        return p.layouts.getPtr(b.id).?;
    }

    /// Lays out every block (cached per block) and places strokes.
    pub fn update(p: *Page, eng: *layout.Engine, d: *doc.Doc, width: f32, scale: f32) void {
        p.width = width;
        p.scale = scale;
        p.doc_version = d.version;
        p.laid_open = p.open_chart;
        p.laid_caret = p.caret_id;
        p.laid_paged = p.paged;
        p.key_gen = eng.fonts.generation;
        p.vault_gen = if (p.vault) |v| v.gen else 0;
        p.tops.clearRetainingCapacity();
        p.sheets.clearRetainingCapacity();
        // checklist counts for "progress tasks"
        var ctx: chart.Ctx = .{ .vault = p.vault, .fonts = eng.fonts };
        for (d.blocks.items) |*b| if (b.attrs.kind == .check) {
            if (b.attrs.checked) ctx.done_tasks += 1 else ctx.open_tasks += 1;
        };
        p.index.clearRetainingCapacity();
        p.index.ensureTotalCapacity(p.gpa, @intCast(d.blocks.items.len)) catch {};
        const s_px = scale * layout.pt_px;
        const pad_x = 36 * s_px;
        const pad_y = 40 * s_px;
        const a4_h = @round((width + 2 * pad_x) * 1.41421356);
        const gap = 28 * s_px;
        var sheet_y: f32 = 0;
        var cur_h: f32 = a4_h;
        var y: f32 = if (p.paged) pad_y else 0;
        p.hidden.clearRetainingCapacity();
        var hide_level: u8 = 0;
        for (d.blocks.items, 0..) |*b, bi| {
            const lvl: u8 = switch (b.attrs.kind) {
                .h1 => 1,
                .h2 => 2,
                .h3 => 3,
                else => 0,
            };
            if (lvl > 0 and hide_level > 0 and lvl <= hide_level) hide_level = 0;
            const hid = hide_level > 0;
            p.hidden.append(p.gpa, hid) catch {};
            if (lvl > 0 and !hid and b.attrs.checked) hide_level = lvl;
            const gop = p.layouts.getOrPut(p.gpa, b.id) catch continue;
            if (!gop.found_existing) gop.value_ptr.* = .{};
            var lead: f32 = 0;
            if (b.attrs.kind == .chart) {
                const cg = p.charts.getOrPut(p.gpa, b.id) catch continue;
                if (!cg.found_existing) cg.value_ptr.* = chart.Chart.init(p.gpa);
                const ch = cg.value_ptr;
                const key = (@as(u64, b.version) << 32) | (@as(u64, p.vault_gen) << 12) ^ (@as(u64, ctx.done_tasks) << 6 | ctx.open_tasks);
                if (ch.key != key or ch.rows == 0 and ch.key == 0) {
                    ch.parse(b.text.items, ctx);
                    ch.key = key;
                }
                lead = ch.height(p.chartW(b), s_px) + 14 * s_px;
            }
            if (b.attrs.kind == .image) lead = p.imageSize(b)[1] + 6 * s_px;
            const fold = b.attrs.kind == .chart and b.id != p.open_chart and b.len() > 0;
            eng.layout(gop.value_ptr, b, width, scale, bi == 0, lead, fold, b.id != p.caret_id) catch {};
            if (b.attrs.kind == .page_break) gop.value_ptr.height = if (p.paged) 0 else 24 * s_px;
            p.index.putAssumeCapacity(b.id, @intCast(bi));
            if (hid) {
                p.tops.append(p.gpa, y) catch {};
                continue;
            }
            if (p.paged) {
                if (b.attrs.kind == .page_break) {
                    p.tops.append(p.gpa, y) catch {};
                    p.sheets.append(p.gpa, .{ .y = sheet_y, .h = cur_h }) catch {};
                    sheet_y += cur_h + gap;
                    cur_h = a4_h;
                    y = sheet_y + pad_y;
                    continue;
                }
                const bh = gop.value_ptr.height;
                if (b.attrs.kind == .image and b.attrs.page > 0) {
                    if (y > sheet_y + pad_y + 1) {
                        p.sheets.append(p.gpa, .{ .y = sheet_y, .h = cur_h }) catch {};
                        sheet_y += cur_h + gap;
                        y = sheet_y + pad_y;
                    }
                    cur_h = @max(a4_h, bh + 2 * pad_y);
                    p.tops.append(p.gpa, y) catch {};
                    y += bh;
                    continue;
                }
                const trailing_pdf_p = b.len() == 0 and b.attrs.kind == .p and bi + 1 == d.blocks.items.len and bi > 0 and d.blocks.items[bi - 1].attrs.page > 0;
                if (!trailing_pdf_p and y > sheet_y + pad_y + 1 and y + bh > sheet_y + cur_h - pad_y) {
                    p.sheets.append(p.gpa, .{ .y = sheet_y, .h = cur_h }) catch {};
                    sheet_y += cur_h + gap;
                    cur_h = a4_h;
                    y = sheet_y + pad_y;
                }
                p.tops.append(p.gpa, y) catch {};
                y += bh;
            } else {
                p.tops.append(p.gpa, y) catch {};
                y += gop.value_ptr.height;
            }
        }
        if (p.paged) {
            p.sheets.append(p.gpa, .{ .y = sheet_y, .h = @max(cur_h, y - sheet_y + pad_y) }) catch {};
        }
        p.tops.append(p.gpa, y) catch {};
        p.text_h = y;
        p.calculate(d);
        // drop layouts of blocks that are gone
        if (p.layouts.count() > d.blocks.items.len + 64) {
            var keep: std.AutoHashMapUnmanaged(u64, layout.Layout) = .empty;
            for (d.blocks.items) |b| if (p.layouts.fetchRemove(b.id)) |kv| keep.put(p.gpa, kv.key, kv.value) catch {};
            p.reset();
            p.layouts.deinit(p.gpa);
            p.layouts = keep;
        }
        p.ink_left = 0;
        p.ink_right = width;
        p.ink_top = 0;
        p.ink_bottom = 0;
        for (d.strokes.items) |st| {
            const o = p.strokeOrigin(d, &st);
            p.ink_left = @min(p.ink_left, o[0] + st.bounds.x);
            p.ink_right = @max(p.ink_right, o[0] + st.bounds.x + st.bounds.w);
            p.ink_top = @min(p.ink_top, o[1] + st.bounds.y);
            p.ink_bottom = @max(p.ink_bottom, o[1] + st.bounds.y + st.bounds.h);
        }
        for (d.boxes.items) |*bx| {
            const rc = p.boxRect(d, eng.fonts, bx);
            p.ink_left = @min(p.ink_left, rc.x);
            p.ink_right = @max(p.ink_right, rc.x + rc.w);
            p.ink_top = @min(p.ink_top, rc.y);
            p.ink_bottom = @max(p.ink_bottom, rc.y + rc.h);
        }
        if (p.paged and p.sheets.items.len > 0) {
            while (p.ink_bottom > p.sheets.items[p.sheets.items.len - 1].y + p.sheets.items[p.sheets.items.len - 1].h - pad_y and p.sheets.items.len < 500) {
                const last = p.sheets.items[p.sheets.items.len - 1];
                p.sheets.append(p.gpa, .{ .y = last.y + last.h + gap, .h = a4_h }) catch break;
            }
            var row: f32 = 0;
            const s = p.sheets.items;
            var i: usize = 0;
            while (i < s.len) : (i += 2) {
                var h = s[i].h;
                s[i].row = row;
                if (i + 1 < s.len) {
                    s[i + 1].row = row;
                    h = @max(h, s[i + 1].h);
                }
                row += h + gap;
            }
        }
    }

    pub fn blockTop(p: *const Page, d: *const doc.Doc, id: u64) f32 {
        _ = d;
        const i = p.index.get(id) orelse return 0;
        return p.tops.items[i];
    }

    pub fn boxOrigin(p: *const Page, d: *const doc.Doc, bx: *const doc.NoteBox) [2]f32 {
        return .{ bx.x, p.blockTop(d, bx.block) + bx.y };
    }

    pub fn wrapBoxLines(p: *Page, fonts: *font.Fonts, text: []const u8, max_w: f32, sz: f32, out: *std.ArrayList([2]u32)) void {
        out.clearRetainingCapacity();
        const file = fonts.fileFor(.sans, .{}, false);
        var line: font.Line = .{};
        defer line.deinit(p.gpa);
        var start: u32 = 0;
        while (start <= text.len) {
            const nl: u32 = @intCast(std.mem.indexOfScalarPos(u8, text, start, '\n') orelse text.len);
            if (nl == start) {
                out.append(p.gpa, .{ start, start }) catch {};
                if (nl == text.len) break;
                start = nl + 1;
                continue;
            }
            var ls: u32 = start;
            while (ls < nl) {
                var best_end: u32 = ls;
                var last_sp: ?u32 = null;
                var i: u32 = ls;
                while (i < nl) {
                    const cl = std.unicode.utf8ByteSequenceLength(text[i]) catch 1;
                    const nxt = @min(nl, i + cl);
                    if (text[i] == ' ') last_sp = i;
                    line.set(fonts, text[ls..nxt], file, sz);
                    if (line.width > max_w and best_end > ls) {
                        if (last_sp) |sp| if (sp > ls) {
                            best_end = sp + 1;
                            break;
                        };
                        break;
                    }
                    best_end = nxt;
                    i = nxt;
                }
                if (best_end == ls) {
                    const cl = std.unicode.utf8ByteSequenceLength(text[ls]) catch 1;
                    best_end = @min(nl, ls + cl);
                }
                out.append(p.gpa, .{ ls, best_end }) catch {};
                ls = best_end;
            }
            if (nl == text.len) break;
            start = nl + 1;
        }
        if (out.items.len == 0) out.append(p.gpa, .{ 0, 0 }) catch {};
    }

    pub fn boxRect(p: *Page, d: *const doc.Doc, fonts: *font.Fonts, bx: *const doc.NoteBox) gl.Rect {
        const s = p.scale * layout.pt_px;
        const sz = 11.5 * s;
        const pad = 10 * s;
        const lead = 17 * s;
        const o = p.boxOrigin(d, bx);
        var lines: std.ArrayList([2]u32) = .empty;
        defer lines.deinit(p.gpa);
        p.wrapBoxLines(fonts, bx.text, @max(40 * s, bx.w - 2 * pad), sz, &lines);
        const h = @max(34 * s, @as(f32, @floatFromInt(lines.items.len)) * lead + 2 * pad);
        return .{ .x = o[0], .y = o[1], .w = bx.w, .h = h };
    }

    fn boxBg(th: *const theme.Theme, bg: u8) theme.Color {
        return switch (bg) {
            1 => th.ink(.yellow).alpha(if (th.paper) 0.16 else 0.12),
            2 => th.ink(.blue).alpha(if (th.paper) 0.14 else 0.12),
            3 => th.ink(.green).alpha(if (th.paper) 0.14 else 0.12),
            4 => th.ink(.red).alpha(if (th.paper) 0.14 else 0.12),
            5 => th.ink(.purple).alpha(if (th.paper) 0.14 else 0.12),
            else => th.mantle.alpha(0.95),
        };
    }

    fn drawBox(p: *Page, r: *gl.Renderer, fonts: *font.Fonts, d: *const doc.Doc, bx: *const doc.NoteBox, th: *const theme.Theme, v: View) void {
        const rc0 = p.boxRect(d, fonts, bx);
        if (rc0.y + rc0.h < v.y0 or rc0.y > v.y1) return;
        const s = p.scale * layout.pt_px;
        const sz = 11.5 * s;
        const pad = 10 * s;
        const lead = 17 * s;
        const sr: gl.Rect = .{ .x = v.ox + rc0.x, .y = v.oy + rc0.y, .w = rc0.w, .h = rc0.h };
        const act = p.active_box == bx.id and r.vec == null;
        if (r.vec == null) r.shadow(sr, th.crust.alpha(if (th.paper) 0.14 else 0.35), 2 * s, 6 * s);
        r.border(sr, boxBg(th, bx.bg), if (act) th.ink(.accent) else th.surface2.alpha(0.85), if (act) 1.5 * p.scale else 1 * p.scale, 6 * s);
        var lines: std.ArrayList([2]u32) = .empty;
        defer lines.deinit(p.gpa);
        p.wrapBoxLines(fonts, bx.text, @max(40 * s, bx.w - 2 * pad), sz, &lines);
        const file = fonts.fileFor(.sans, .{}, false);
        const fg = th.ink(bx.color);
        var line: font.Line = .{};
        defer line.deinit(p.gpa);
        if (bx.text.len == 0 and r.vec == null) {
            line.set(fonts, if (act) "Type here…" else "Text box", file, sz);
            fonts.draw(r, line.glyphs.items, sr.x + pad, sr.y + pad + sz * 0.9, th.dim.alpha(0.7));
        }
        var caret_xy: [2]f32 = .{ sr.x + pad, sr.y + pad };
        for (lines.items, 0..) |rng, li| {
            const sub = bx.text[rng[0]..rng[1]];
            const ly = sr.y + pad + @as(f32, @floatFromInt(li)) * lead;
            if (sub.len > 0) {
                line.set(fonts, sub, file, sz);
                fonts.draw(r, line.glyphs.items, sr.x + pad, ly + sz * 0.9, fg);
            }
            if (act and p.box_caret >= rng[0] and p.box_caret <= rng[1]) {
                line.set(fonts, bx.text[rng[0]..p.box_caret], file, sz);
                caret_xy = .{ sr.x + pad + line.width, ly };
            }
        }
        if (act) {
            r.rect(@round(caret_xy[0]), caret_xy[1], 1.5 * p.scale, sz * 1.15, th.ink(.accent), 0);
            r.rect(sr.x + sr.w - 3 * s, sr.y + sr.h / 2 - 8 * s, 2 * s, 16 * s, th.ink(.accent).alpha(0.55), s);
        }
    }

    pub fn paperAt(p: *const Page, d: *const doc.Doc, y: f32) bool {
        if (d.blocks.items.len == 0 or p.tops.items.len != d.blocks.items.len + 1) return false;
        const bi = p.blockAt(y);
        return bi < d.blocks.items.len and d.blocks.items[bi].attrs.page > 0;
    }

    pub fn strokeOrigin(p: *const Page, d: *const doc.Doc, s: *const doc.Stroke) [2]f32 {
        return .{ s.x, p.blockTop(d, s.block) + s.y };
    }

    /// Height of the page: text and ink, with room below to keep writing.
    pub fn height(p: *const Page, view_h: f32) f32 {
        const sh_bot: f32 = if (p.paged and p.sheets.items.len > 0) blk: {
            const last = p.sheets.items[p.sheets.items.len - 1];
            break :blk last.y + last.h;
        } else 0;
        return @max(@max(p.text_h, p.ink_bottom), sh_bot) + p.extra_h + view_h * 0.45;
    }

    /// Block under page y (the last block when below the text).
    pub fn blockAt(p: *const Page, y: f32) u32 {
        const n = p.tops.items.len - 1;
        var i: u32 = 0;
        while (i + 1 < n and p.tops.items[i + 1] <= y) i += 1;
        return i;
    }

    /// Caret position for a page point.
    pub fn hit(p: *Page, d: *const doc.Doc, x: f32, y: f32) doc.Pos {
        var bi = p.blockAt(y);
        // the empty rest of a sheet belongs to the last line on it
        if (p.paged and bi > 0 and d.blocks.items[bi].attrs.kind == .page_break) bi -= 1;
        const b = &d.blocks.items[bi];
        const l = p.lay(b);
        if (y > p.text_h) return .{ .block = bi, .off = b.len() };
        return .{ .block = bi, .off = l.hit(x - l.text_x, y - p.tops.items[bi]) };
    }

    pub const CaretBox = struct { x: f32, y: f32, h: f32 };

    pub fn caretBox(p: *Page, d: *const doc.Doc, pos: doc.Pos) CaretBox {
        const b = &d.blocks.items[pos.block];
        const l = p.lay(b);
        const cr = l.caretAt(pos.off);
        const ln = l.lines.items[@min(cr.line, l.lines.items.len - 1)];
        const sz = l.typo.size;
        const top = p.tops.items[pos.block] + ln.baseline - sz * 0.95;
        return .{ .x = l.text_x + cr.x, .y = top, .h = sz * 1.2 };
    }

    /// Rectangles covering [from, to) of a block, one per line (page coordinates).
    pub fn rangeRects(p: *Page, d: *const doc.Doc, bi: u32, from: u32, to: u32, out: *std.ArrayList(gl.Rect), extend_end: bool) void {
        const b = &d.blocks.items[bi];
        const l = p.lay(b);
        if (l.fold) return;
        const top = p.tops.items[bi];
        for (l.lines.items, 0..) |ln, li| {
            const last_line = li + 1 == l.lines.items.len;
            const line_end = if (last_line) b.len() else ln.byte1;
            const lo = @max(from, ln.byte0);
            const hi = @min(to, line_end);
            if (lo > hi) continue;
            const past = to > line_end; // the range continues after this line
            if (lo == hi and !(past and extend_end and last_line)) continue;
            const x0 = l.caretAt(lo).x;
            var x1: f32 = undefined;
            if (!last_line and hi == ln.byte1) {
                // up to the end of this line's text (caretAt would answer the next line)
                x1 = if (ln.g1 > ln.g0) blk: {
                    const g = l.glyphs.items[ln.g1 - 1];
                    break :blk g.x + g.adv - ln.x0;
                } else x0;
            } else x1 = l.caretAt(hi).x;
            if (past and extend_end and last_line) x1 += l.typo.size * 0.35;
            if (x1 - x0 < 0.5) continue;
            out.append(p.gpa, .{ .x = l.text_x + x0, .y = top + ln.y, .w = x1 - x0, .h = ln.h }) catch {};
        }
    }

    // ------------------------------------------------------------ drawing

    pub const View = struct {
        /// screen position of page (0, 0)
        ox: f32,
        oy: f32,
        /// visible page band (page coordinates)
        y0: f32,
        y1: f32,
        clip: gl.Rect,
        /// the mouse, in screen coordinates (hover readouts on charts)
        mouse: [2]f32 = .{ -1e9, -1e9 },
    };

    pub fn isHidden(p: *const Page, bi: u32) bool {
        return bi < p.hidden.items.len and p.hidden.items[bi];
    }

    fn onPdf(p: *const Page, d: *const doc.Doc, s: *const doc.Stroke) bool {
        const bi = p.index.get(s.block) orelse return false;
        return bi < d.blocks.items.len and d.blocks.items[bi].attrs.page > 0;
    }

    /// The highlighter strokes (under the text) or the rest, layer by layer from the bottom.
    fn drawInk(p: *Page, r: *gl.Renderer, d: *doc.Doc, under: bool, th: *const theme.Theme, v: View) void {
        const n = @max(1, d.layers.items.len);
        for (0..n) |li| for (d.strokes.items) |*s| {
            // ink of a layer that is gone counts as the bottom one's
            const at: usize = if (s.layer < n) s.layer else 0;
            // a PDF page is opaque, so a highlighter goes over it
            const below = s.tool.under() and !p.onPdf(d, s);
            if (at == li and below == under) p.drawStroke(r, d, s, th, v);
        };
    }

    pub fn drawStroke(p: *Page, r: *gl.Renderer, d: *const doc.Doc, s: *doc.Stroke, th: *const theme.Theme, v: View) void {
        if (!d.layerVisible(s.layer)) return;
        if (p.index.get(s.block)) |sbi| if (p.isHidden(sbi)) return;
        const o = p.strokeOrigin(d, s);
        if (o[1] + s.bounds.y + s.bounds.h < v.y0 or o[1] + s.bounds.y > v.y1) return;
        const paper0 = if (p.index.get(s.block)) |bi| bi < d.blocks.items.len and d.blocks.items[bi].attrs.page > 0 else false;
        if (r.vec) |vv| {
            const col0 = paperInk(th, s.color, s.tool, paper0);
            const col = col0.alpha(col0.a * d.layerOpacity(s.layer));
            if (s.fill and s.points.len > 2) {
                p.fill_verts.clearRetainingCapacity();
                for (s.points) |q| p.fill_verts.append(p.gpa, .{ q.x, q.y }) catch break;
                vv.fillPoly(p.fill_verts.items, v.ox + o[0], v.oy + o[1], col.alpha(col.a * 0.22));
            }
            ink.meshStyled(p.gpa, s.points, s.width, s.tool, s.dash, &p.verts) catch return;
            vv.blend(@backingInt(d.layerBlend(s.layer)));
            vv.mesh(p.verts.items, v.ox + o[0], v.oy + o[1], 1, col);
            vv.blend(0);
            s.mesh_dirty = true;
            return;
        }
        if (s.mesh_dirty) {
            ink.meshStyled(p.gpa, s.points, s.width, s.tool, s.dash, &p.verts) catch return;
            s.mesh.upload(p.verts.items);
            s.mesh_dirty = false;
        }
        const paper = if (p.index.get(s.block)) |bi| bi < d.blocks.items.len and d.blocks.items[bi].attrs.page > 0 else false;
        // a page in the theme's colours takes the theme's ink
        const white = paper and (p.images == null or p.images.?.look.tint == null);
        var col = paperInk(th, s.color, s.tool, white);
        if (paper and !white and s.tool == .marker) col = th.ink(s.color).alpha(0.5);
        col = col.alpha(col.a * d.layerOpacity(s.layer));
        if (p.ink_now != 0 and s.t0 > p.ink_now and s.t0 >= p.ink_from and s.t0 <= p.ink_to) col = col.alpha(col.a * 0.18);
        if (s.fill and s.points.len > 2) {
            var cx: f32 = 0;
            var cy: f32 = 0;
            for (s.points) |q| {
                cx += q.x;
                cy += q.y;
            }
            const n: f32 = @floatFromInt(s.points.len);
            cx /= n;
            cy /= n;
            p.fill_verts.clearRetainingCapacity();
            for (0..s.points.len) |k| {
                const q0 = s.points[k];
                const q1 = s.points[(k + 1) % s.points.len];
                p.fill_verts.appendSlice(p.gpa, &.{ .{ cx, cy }, .{ q0.x, q0.y }, .{ q1.x, q1.y } }) catch break;
            }
            r.streamMesh(p.fill_verts.items, v.ox + o[0], v.oy + o[1], 1, col.alpha(col.a * 0.22), .solid);
        }
        r.mesh(&s.mesh, v.ox + o[0], v.oy + o[1], 1, col, if (paper and s.tool.under()) (if (white) .multiply else .screen) else switch (d.layerBlend(s.layer)) {
            .normal => inkFill(s.tool),
            .multiply => .multiply,
            .screen => .screen,
            .add => .add,
        });
    }

    pub fn draw(p: *Page, r: *gl.Renderer, fonts: *font.Fonts, d: *doc.Doc, th: *const theme.Theme, v: View, sel: doc.Sel, show_caret: bool) void {
        defer p.drawCharts(r, fonts, d, th, v);
        p.caret = sel.head;
        r.clip(v.clip);
        var rects: std.ArrayList(gl.Rect) = .empty;
        defer rects.deinit(p.gpa);

        // selection under everything
        if (!sel.empty()) {
            const s0 = sel.start();
            const s1 = sel.end();
            var bi = s0.block;
            while (bi <= s1.block) : (bi += 1) {
                if (p.tops.items[bi + 1] < v.y0 or p.tops.items[bi] > v.y1) continue;
                const from = if (bi == s0.block) s0.off else 0;
                const to = if (bi == s1.block) s1.off else d.blocks.items[bi].len() + 1;
                p.rangeRects(d, bi, from, to, &rects, bi != s1.block);
            }
            for (rects.items) |rc| r.rect(v.ox + rc.x, v.oy + rc.y, rc.w, rc.h, th.selection(), 3);
            rects.clearRetainingCapacity();
        }

        // highlighter ink sits under the text, like a real marker
        p.drawInk(r, d, true, th, v);

        for (d.blocks.items, 0..) |*b, i| {
            const top = p.tops.items[i];
            const bottom = p.tops.items[i + 1];
            if (bottom < v.y0 or top > v.y1) continue;
            if (p.isHidden(@intCast(i))) continue;
            p.drawBlock(r, fonts, d, @intCast(i), b, th, v, &rects);
        }

        for (d.boxes.items) |*bx| p.drawBox(r, fonts, d, bx, th, v);

        p.drawInk(r, d, false, th, v);

        if (show_caret and sel.empty()) {
            const cb = p.caretBox(d, sel.head);
            r.rect(@round(v.ox + cb.x) - 0.5, v.oy + cb.y, 2, cb.h, th.ink(.accent).mix(th.fg, 0.25), 1);
        }
        r.clip(null);
    }

    fn drawBlock(p: *Page, r: *gl.Renderer, fonts: *font.Fonts, d: *doc.Doc, bi: u32, b: *doc.Block, th: *const theme.Theme, v: View, rects: *std.ArrayList(gl.Rect)) void {
        const l = p.lay(b);
        const top = p.tops.items[bi];
        const x = v.ox;
        const y = v.oy + top;
        const t = l.typo;
        const first = l.lines.items[0];
        const s = p.scale * layout.pt_px;
        const indent: f32 = @as(f32, @floatFromInt(b.attrs.indent)) * 22 * s;
        var fg = th.fg;
        if (b.attrs.kind == .check and b.attrs.checked) fg = th.dim;
        const call = if (b.attrs.kind == .quote) calloutAt(d, bi) else null;
        if (b.attrs.kind == .quote) fg = if (call) |cl| (if (cl.head) th.ink(cl.ink) else th.fg) else th.subtext;

        // block decorations
        switch (b.attrs.kind) {
            .bullet => {
                const glyphs = [_][]const u8{ "•", "◦", "▪" };
                var line: font.Line = .{};
                defer line.deinit(p.gpa);
                line.set(fonts, glyphs[b.attrs.indent % 3], fonts.fileFor(.sans, .{}, false), t.size);
                fonts.draw(r, line.glyphs.items, x + indent + 6 * s, y + first.baseline, th.subtext);
            },
            .number => {
                var buf: [16]u8 = undefined;
                const txt = std.fmt.bufPrint(&buf, "{d}.", .{d.listNumber(bi)}) catch "";
                var line: font.Line = .{};
                defer line.deinit(p.gpa);
                line.set(fonts, txt, fonts.fileFor(.sans, .{}, false), t.size);
                fonts.draw(r, line.glyphs.items, x + indent + 16 * s - line.width, y + first.baseline, th.subtext);
            },
            .check => {
                // circles, as in Apple Notes
                const dia = 14 * s;
                const cx = x + indent + 1 * s;
                const cy = y + first.baseline - t.size * 0.36 - dia / 2;
                if (b.attrs.checked) {
                    r.rect(cx, cy, dia, dia, th.ink(.accent), dia / 2);
                    p.checkMark(r, cx, cy, dia, th.bg);
                } else r.border(.{ .x = cx, .y = cy, .w = dia, .h = dia }, th.bg.alpha(0), th.dim, 1.3 * p.scale, dia / 2);
            },
            .quote => if (call) |cl| {
                // a tinted card; the lines of one callout join up
                r.rect(x + indent, y, p.width - indent, l.height, th.ink(cl.ink).alpha(if (th.paper) 0.09 else 0.12), 0);
                r.rect(x + indent, y, 3 * p.scale, l.height, th.ink(cl.ink), 0);
            } else r.rect(x + indent + 2 * s, y + first.y + 2, 3 * p.scale, l.height - t.before - t.after - 4, th.ink(.accent).alpha(0.7), 1.5 * p.scale),
            .code => r.rect(x + indent, y + t.before - 4 * s, p.width - indent, l.height - t.before - t.after + 8 * s, th.surface.alpha(0.85), 6 * s),
            .image => {
                const rc = p.imageRect(d, bi);
                const sr: gl.Rect = .{ .x = x + rc.x, .y = v.oy + rc.y, .w = rc.w, .h = rc.h };
                if (b.attrs.page > 0) {
                    r.shadow(sr, th.crust.alpha(0.25), 3 * s, 8 * s);
                    var pimg: ?*const images.Img = if (p.images) |ims| ims.getPage(p.dir, b.attrs.media, b.attrs.page, @intFromFloat(@ceil(rc.w)), @intFromFloat(@ceil(rc.h))) else null;
                    if (pimg != null and pimg.?.tex == 0) if (p.images.?.standIn(b.attrs.media, b.attrs.page)) |old| {
                        pimg = old;
                    };
                    if (r.vec) |vv| {
                        if (p.pdf_overlay) return;
                        var pb: [4096]u8 = undefined;
                        const pw: u32 = @intFromFloat(@min(2400, @ceil(rc.w * 3)));
                        const ph: u32 = @intFromFloat(@ceil(@as(f32, @floatFromInt(pw)) * rc.h / @max(rc.w, 1)));
                        if (images.pdfName(&pb, p.dir, b.attrs.media)) |path| {
                            if (pdf_mod.render(path, b.attrs.page - 1, pw, ph, .{})) |px| {
                                defer pdf_mod.freePixels(px);
                                vv.image(sr.x, sr.y, sr.w, sr.h, px, pw, ph, 2 * s, 1);
                            } else |_| r.rect(sr.x, sr.y, sr.w, sr.h, theme.Color{ .r = 1, .g = 1, .b = 1 }, 2 * s);
                        } else |_| {}
                    } else if (pimg != null and pimg.?.tex != 0) {
                        // drawn for this size: one texel on one pixel, or the text blurs
                        var at = sr;
                        const iw: f32 = @floatFromInt(pimg.?.w);
                        const ih: f32 = @floatFromInt(pimg.?.h);
                        if (@abs(iw - sr.w) < 1.5 and @abs(ih - sr.h) < 1.5) at = .{ .x = @round(sr.x), .y = @round(sr.y), .w = iw, .h = ih };
                        r.imageQuad(at, pimg.?.tex, 2 * s, 1);
                    } else {
                        p.blank_pages += 1;
                        r.rect(sr.x, sr.y, sr.w, sr.h, if (p.images != null and p.images.?.look.tint != null) th.bg else theme.Color{ .r = 1, .g = 1, .b = 1 }, 2 * s);
                    }
                    fg = th.subtext;
                    return;
                }
                const ims = p.images orelse return;
                const img = ims.get(p.dir, b.attrs.media);
                if (img.failed or img.tex == 0) {
                    r.border(sr, th.surface.alpha(0.6), th.surface1, 1, 8 * s);
                    var line: font.Line = .{};
                    defer line.deinit(p.gpa);
                    line.set(fonts, "Picture missing", fonts.fileFor(.sans, .{}, false), 11 * s);
                    fonts.draw(r, line.glyphs.items, sr.x + (sr.w - line.width) / 2, sr.y + sr.h / 2 + 4 * s, th.dim);
                } else r.imageQuadPx(sr, img.tex, img.w, img.h, 8 * s, 1);
                fg = th.subtext;
            },
            .table => p.drawTable(r, fonts, b, bi, l, th, x, y),
            .chart => {
                // a card: the chart on top, its data below on a tinted band
                const card: gl.Rect = .{ .x = x + indent, .y = y + t.before - 2 * s, .w = p.width - indent, .h = l.height - t.before - t.after + 6 * s };
                const bare = l.fold and if (p.charts.getPtr(b.id)) |ch| ch.kind == .math else false;
                if (!bare) r.border(card, th.bg, th.surface1.alpha(0.9), 1, 8 * s);
                // folded: the chart alone; a click on it brings the data back
                if (l.fold) return;
                const band_y = y + t.before + l.lead - 4 * s;
                r.rect(card.x + 1, band_y, card.w - 2, card.y + card.h - band_y - 1, th.surface.alpha(0.55), 0);
                fg = th.subtext;
            },
            .page_break => {
                if (!p.paged and r.vec == null) {
                    const my = @round(y + l.height / 2);
                    var dx: f32 = 0;
                    while (dx < p.width) : (dx += 10 * s) {
                        r.rect(x + dx, my, @min(5 * s, p.width - dx), 1, th.surface2.alpha(0.75), 0);
                    }
                }
                return;
            },
            else => {},
        }

        // inline marks behind text: highlight and inline code
        rects.clearRetainingCapacity();
        var k: u32 = 0;
        const n = b.len();
        while (k < n) {
            const st = font.Style.from(b.styles.items[k]);
            var e = k + 1;
            while (e < n and b.styles.items[e] == b.styles.items[k]) e += 1;
            if (st.highlight or (st.code and b.attrs.kind != .code)) {
                const before = rects.items.len;
                p.rangeRects(d, bi, k, e, rects, false);
                for (rects.items[before..]) |rc| {
                    const col = if (st.highlight) th.highlight() else th.surface1.alpha(0.9);
                    r.rect(x + rc.x - 2, v.oy + rc.y + 2, rc.w + 4, rc.h - 4, col, 4 * p.scale);
                }
            }
            k = e;
        }

        // #tags: a soft pill in the accent colour
        var tag_r: [32][2]u32 = undefined;
        var tag_n: usize = 0;
        if (b.attrs.kind != .code) {
            var it: tags.Iter = .{ .text = b.text.items };
            while (it.next()) |tr| {
                if (tag_n == tag_r.len) break;
                if (b.styles.items[tr[0]] & (1 << 4) != 0) continue;
                tag_r[tag_n] = tr;
                tag_n += 1;
                const before = rects.items.len;
                p.rangeRects(d, bi, tr[0], tr[1], rects, false);
                for (rects.items[before..]) |rc| r.rect(x + rc.x - 3, v.oy + rc.y + 2, rc.w + 6, rc.h - 4, th.ink(.accent).alpha(if (th.paper) 0.16 else 0.14), (rc.h - 4) / 2);
            }
        }
        const Key = struct {
            fn of(bb: *const doc.Block, cl: u32, tr: []const [2]u32) u32 {
                var key: u32 = if (cl < bb.len()) bb.styles.items[cl] else 0;
                for (tr) |t2| if (cl >= t2[0] and cl < t2[1]) {
                    key |= 0x10000;
                };
                return key;
            }
        };

        // text, run by run (colour changes with links, tags and code)
        const hide: []const [2]u32 = if (b.attrs.kind == .table) p.hide.items else &.{};
        var hi: usize = 0;
        for (l.lines.items) |ln| {
            var g = ln.g0;
            while (g < ln.g1) {
                if (hi < hide.len and g >= hide[hi][0]) {
                    if (g < hide[hi][1]) g = @min(hide[hi][1], ln.g1) else hi += 1;
                    continue;
                }
                const run_end = if (hi < hide.len) @min(ln.g1, @max(hide[hi][0], g + 1)) else ln.g1;
                const cl = l.glyphs.items[g].cluster;
                const key = Key.of(b, cl, tag_r[0..tag_n]);
                const st = font.Style.from(@truncate(key));
                const in_tag = key & 0x10000 != 0;
                var e = g + 1;
                while (e < run_end) : (e += 1) {
                    if (Key.of(b, l.glyphs.items[e].cluster, tag_r[0..tag_n]) != key) break;
                }
                const col = if (st.link) th.ink(.blue) else if (in_tag) th.ink(.accent) else if (st.color != 0) textColor(th, st.color, fg) else if (st.code) th.ink(.accent).mix(fg, 0.35) else fg;
                const gx = x + l.text_x - ln.x0;
                fonts.draw(r, l.glyphs.items[g..e], gx, y + ln.baseline, col);
                // underline and strikethrough
                if (st.underline or st.strike or st.link or (b.attrs.kind == .check and b.attrs.checked)) {
                    const a = l.glyphs.items[g];
                    const z = l.glyphs.items[e - 1];
                    const w = z.x + z.adv - a.x;
                    const lw = @max(1, @round(t.size / 14));
                    if (st.underline or st.link) r.rect(gx + a.x, @round(y + ln.baseline + t.size * 0.14), w, lw, col.alpha(if (st.link) 0.6 else 1), 0);
                    if (st.strike or (b.attrs.kind == .check and b.attrs.checked)) r.rect(gx + a.x, @round(y + ln.baseline - t.size * 0.3), w, lw, col, 0);
                }
                g = e;
            }
        }
        for (l.maths.items) |im| {
            for (l.lines.items) |ln| if (im.glyph >= ln.g0 and im.glyph < ln.g1) {
                const gx = x + l.text_x - ln.x0 + l.glyphs.items[im.glyph].x;
                math.draw(r, fonts, &im.f, gx, y + ln.baseline, im.size, fg, th.ink(.red));
                break;
            };
        }
        // an inline calculation's answer, after the line (see calc.zig)
        if (p.calcs.get(b.id)) |res| if (res.show and l.lines.items.len > 0) {
            var nb: [48]u8 = undefined;
            const txt = calc.format(&nb, res.value, res.pct);
            const ends_eq = std.mem.endsWith(u8, std.mem.trimEnd(u8, b.text.items, " "), "=");
            var vb: [56]u8 = undefined;
            const shown = if (ends_eq) txt else std.fmt.bufPrint(&vb, "= {s}", .{txt}) catch txt;
            const last = l.lines.items[l.lines.items.len - 1];
            const cx = l.caretAt(b.len()).x;
            var line: font.Line = .{};
            defer line.deinit(p.gpa);
            line.set(fonts, shown, fonts.fileFor(.sans, .{ .bold = ends_eq }, false), t.size);
            const ax = @round(x + l.text_x + cx + t.size * 0.45);
            const col = th.ink(.accent);
            if (ends_eq) r.rect(ax - t.size * 0.25, y + last.baseline - t.size * 0.95, line.width + t.size * 0.5, t.size * 1.3, col.alpha(0.12), t.size * 0.3);
            fonts.draw(r, line.glyphs.items, ax, y + last.baseline, if (ends_eq) col else col.alpha(0.75));
        };
    }

    /// A table's grid, the caret's cell, and its formulas' values (their text is hidden,
    /// except in the cell being edited).
    fn drawTable(p: *Page, r: *gl.Renderer, fonts: *font.Fonts, b: *const doc.Block, bi: u32, l: *const layout.Layout, th: *const theme.Theme, x: f32, y: f32) void {
        p.hide.clearRetainingCapacity();
        if (l.cols.items.len < 2 or l.lines.items.len == 0) return;
        const s = p.scale * layout.pt_px;
        const g = &l.grid;
        const x0 = x + l.text_x;
        const tw = l.cols.items[l.cols.items.len - 1];
        const lines = l.lines.items;
        const top = y + lines[0].y;
        const bottom = y + lines[lines.len - 1].y + lines[lines.len - 1].h;
        const line_col = th.surface1.alpha(0.85);
        // header band, the caret's cell, rules
        r.rect(x0, top, tw, lines[0].h, th.surface.alpha(0.75), 6 * s);
        if (p.caret.block == bi) {
            const rc = g.find(p.caret.off);
            if (rc[0] < lines.len) {
                const ln = lines[rc[0]];
                r.rect(x0 + l.cols.items[rc[1]] + 1, y + ln.y + 1, l.cols.items[rc[1] + 1] - l.cols.items[rc[1]] - 1, ln.h - 1, th.ink(.accent).alpha(0.08), 0);
            }
        }
        for (lines[1..]) |ln| r.rect(x0, y + ln.y, tw, 1, line_col, 0);
        for (l.cols.items[1 .. l.cols.items.len - 1]) |cx| r.rect(x0 + cx, top, 1, bottom - top, line_col, 0);
        r.border(.{ .x = x0, .y = top, .w = tw + 1, .h = bottom - top + 1 }, th.bg.alpha(0), th.surface2.alpha(0.9), 1, 6 * s);

        // formulas: their values, unless the caret is in the cell
        var any = false;
        for (g.cells.items) |cl| {
            if (cl[1] > cl[0] and table.Eval.isFormula(b.text.items[cl[0]..cl[1]])) any = true;
        }
        if (!any) return;
        var ev = table.Eval.init(p.gpa, b.text.items, g) catch return;
        defer ev.deinit(p.gpa);
        const pad = l.cellPad();
        const glyphs = l.glyphs.items;
        var gi: usize = 0;
        var line: font.Line = .{};
        defer line.deinit(p.gpa);
        for (0..g.rowCount()) |row| {
            const a = g.rows.items[row];
            for (a..g.rows.items[row + 1]) |ci| {
                const cl = g.cells.items[ci];
                if (cl[1] == cl[0] or !table.Eval.isFormula(b.text.items[cl[0]..cl[1]])) continue;
                if (p.caret.block == bi and p.caret.off >= cl[0] and p.caret.off <= cl[1]) continue;
                while (gi < glyphs.len and glyphs[gi].cluster < cl[0]) gi += 1;
                var ge = gi;
                while (ge < glyphs.len and glyphs[ge].cluster < cl[1]) ge += 1;
                p.hide.append(p.gpa, .{ @intCast(gi), @intCast(ge) }) catch return;
                const v = ev.cell(ci);
                var vb: [64]u8 = undefined;
                const shown = table.format(&vb, v);
                line.set(fonts, shown, fonts.fileFor(.sans, .{}, false), l.typo.size);
                const col = if (v == .err) th.red else th.fg;
                const c = ci - a;
                const room = l.cols.items[c + 1] - l.cols.items[c] - 2 * pad;
                // numbers sit to the right of their cell
                const dx = if (v == .num) @max(0, room - line.width) else 0;
                if (line.width <= room + pad) fonts.draw(r, line.glyphs.items, x0 + l.cols.items[c] + pad + dx, y + lines[row].baseline, col);
            }
        }
    }

    /// Charts go on top of everything in their blocks (tooltips must cover the text).
    fn drawCharts(p: *Page, r: *gl.Renderer, fonts: *font.Fonts, d: *doc.Doc, th: *const theme.Theme, v: View) void {
        var painter: chart.Painter = .{ .gpa = p.gpa, .r = r, .fonts = fonts, .th = th, .s = p.scale * layout.pt_px, .verts = &p.verts, .mouse = v.mouse };
        defer painter.deinit();
        r.clip(v.clip);
        defer r.clip(null);
        for (d.blocks.items, 0..) |*b, i| {
            if (b.attrs.kind != .chart or p.isHidden(@intCast(i))) continue;
            const top = p.tops.items[i];
            if (p.tops.items[i + 1] < v.y0 or top > v.y1) continue;
            const ch = p.charts.getPtr(b.id) orelse continue;
            const rc = p.chartRect(d, @intCast(i));
            const area: gl.Rect = .{ .x = v.ox + rc.x, .y = v.oy + rc.y, .w = rc.w, .h = rc.h };
            const block_rc: gl.Rect = .{ .x = v.ox, .y = v.oy + top, .w = p.width, .h = p.tops.items[i + 1] - top };
            const hot = block_rc.contains(v.mouse[0], v.mouse[1]);
            painter.draw(ch, area, hot, v.clip);
        }
    }

    fn checkMark(p: *Page, r: *gl.Renderer, x: f32, y: f32, d: f32, col: theme.Color) void {
        const pts = [_]doc.Point{
            .{ .x = d * 0.28, .y = d * 0.52, .p = 1 },
            .{ .x = d * 0.44, .y = d * 0.68, .p = 1 },
            .{ .x = d * 0.73, .y = d * 0.34, .p = 1 },
        };
        ink.mesh(p.gpa, &pts, d * 0.13, .pen, &p.verts) catch return;
        r.streamMesh(p.verts.items, x, y, 1, col, .solid);
    }
};

pub const text_colors = [_]theme.Ink{ .red, .orange, .yellow, .green, .blue, .purple };

pub fn textColor(th: *const theme.Theme, idx: u3, fg: theme.Color) theme.Color {
    if (idx == 7) return th.subtext;
    if (idx == 0 or idx > text_colors.len) return fg;
    const ic = text_colors[idx - 1];
    const col = th.ink(ic);
    return if (th.paper and ic == .yellow) col.mix(fg, 0.35) else col;
}
