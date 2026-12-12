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

pub const Page = struct {
    gpa: std.mem.Allocator,
    layouts: std.AutoHashMapUnmanaged(u64, layout.Layout) = .empty,
    /// top of block i in page coordinates (parallel to doc.blocks), plus one entry for the end
    tops: std.ArrayList(f32) = .empty,
    text_h: f32 = 0,
    ink_bottom: f32 = 0,
    width: f32 = 600,
    scale: f32 = 1,
    verts: std.ArrayList([2]f32) = .empty,
    /// block id to index, rebuilt with the layout
    index: std.AutoHashMapUnmanaged(u64, u32) = .empty,
    // what the current layout was made for
    doc_version: u64 = std.math.maxInt(u64),
    key_gen: u32 = std.math.maxInt(u32),

    pub fn deinit(p: *Page) void {
        var it = p.layouts.valueIterator();
        while (it.next()) |l| l.deinit(p.gpa);
        p.layouts.deinit(p.gpa);
        p.tops.deinit(p.gpa);
        p.verts.deinit(p.gpa);
        p.index.deinit(p.gpa);
    }

    pub fn reset(p: *Page) void {
        var it = p.layouts.valueIterator();
        while (it.next()) |l| l.deinit(p.gpa);
        p.layouts.clearRetainingCapacity();
        p.doc_version = std.math.maxInt(u64);
    }

    /// Brings the layout up to date with the document; cheap when nothing changed. Every
    /// geometry query after an edit must come after this.
    pub fn sync(p: *Page, eng: *layout.Engine, d: *doc.Doc, width: f32, scale: f32) void {
        if (p.doc_version == d.version and p.width == width and p.scale == scale and p.key_gen == eng.fonts.generation and p.tops.items.len == d.blocks.items.len + 1) return;
        p.update(eng, d, width, scale);
    }

    pub fn lay(p: *Page, b: *const doc.Block) *layout.Layout {
        return p.layouts.getPtr(b.id).?;
    }

    /// Lays out every block (cached per block) and places strokes.
    pub fn update(p: *Page, eng: *layout.Engine, d: *doc.Doc, width: f32, scale: f32) void {
        p.width = width;
        p.scale = scale;
        p.doc_version = d.version;
        p.key_gen = eng.fonts.generation;
        p.tops.clearRetainingCapacity();
        p.index.clearRetainingCapacity();
        p.index.ensureTotalCapacity(p.gpa, @intCast(d.blocks.items.len)) catch {};
        var y: f32 = 0;
        for (d.blocks.items, 0..) |*b, bi| {
            const gop = p.layouts.getOrPut(p.gpa, b.id) catch continue;
            if (!gop.found_existing) gop.value_ptr.* = .{};
            eng.layout(gop.value_ptr, b, width, scale, bi == 0) catch {};
            p.tops.append(p.gpa, y) catch {};
            p.index.putAssumeCapacity(b.id, @intCast(bi));
            y += gop.value_ptr.height;
        }
        p.tops.append(p.gpa, y) catch {};
        p.text_h = y;
        // drop layouts of blocks that are gone
        if (p.layouts.count() > d.blocks.items.len + 64) {
            var keep: std.AutoHashMapUnmanaged(u64, layout.Layout) = .empty;
            for (d.blocks.items) |b| if (p.layouts.fetchRemove(b.id)) |kv| keep.put(p.gpa, kv.key, kv.value) catch {};
            p.reset();
            p.layouts.deinit(p.gpa);
            p.layouts = keep;
        }
        p.ink_bottom = 0;
        for (d.strokes.items) |s| {
            const o = p.strokeOrigin(d, &s);
            p.ink_bottom = @max(p.ink_bottom, o[1] + s.bounds.y + s.bounds.h);
        }
    }

    pub fn blockTop(p: *const Page, d: *const doc.Doc, id: u64) f32 {
        _ = d;
        const i = p.index.get(id) orelse return 0;
        return p.tops.items[i];
    }

    pub fn strokeOrigin(p: *const Page, d: *const doc.Doc, s: *const doc.Stroke) [2]f32 {
        return .{ s.x, p.blockTop(d, s.block) + s.y };
    }

    /// Height of the page: text and ink, with room below to keep writing.
    pub fn height(p: *const Page, view_h: f32) f32 {
        return @max(p.text_h, p.ink_bottom) + view_h * 0.45;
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
        const bi = p.blockAt(y);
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
    };

    pub fn drawStroke(p: *Page, r: *gl.Renderer, d: *const doc.Doc, s: *doc.Stroke, th: *const theme.Theme, v: View) void {
        const o = p.strokeOrigin(d, s);
        if (o[1] + s.bounds.y + s.bounds.h < v.y0 or o[1] + s.bounds.y > v.y1) return;
        if (s.mesh_dirty) {
            ink.mesh(p.gpa, s.points, s.width, s.tool, &p.verts) catch return;
            s.mesh.upload(p.verts.items);
            s.mesh_dirty = false;
        }
        const col = th.ink(s.color);
        const marker = s.tool == .marker;
        r.mesh(&s.mesh, v.ox + o[0], v.oy + o[1], 1, if (marker) th.marker(s.color) else col, marker);
    }

    pub fn draw(p: *Page, r: *gl.Renderer, fonts: *font.Fonts, d: *doc.Doc, th: *const theme.Theme, v: View, sel: doc.Sel, show_caret: bool) void {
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
        for (d.strokes.items) |*s| if (s.tool == .marker) p.drawStroke(r, d, s, th, v);

        for (d.blocks.items, 0..) |*b, i| {
            const top = p.tops.items[i];
            const bottom = p.tops.items[i + 1];
            if (bottom < v.y0 or top > v.y1) continue;
            p.drawBlock(r, fonts, d, @intCast(i), b, th, v, &rects);
        }

        for (d.strokes.items) |*s| if (s.tool == .pen) p.drawStroke(r, d, s, th, v);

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
        if (b.attrs.kind == .quote) fg = th.subtext;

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
            .quote => r.rect(x + indent + 2 * s, y + first.y + 2, 3 * p.scale, l.height - t.before - t.after - 4, th.ink(.accent).alpha(0.7), 1.5 * p.scale),
            .code => r.rect(x + indent, y + t.before - 4 * s, p.width - indent, l.height - t.before - t.after + 8 * s, th.surface.alpha(0.85), 6 * s),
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

        // text, run by run (colour changes with links and code)
        for (l.lines.items) |ln| {
            var g = ln.g0;
            while (g < ln.g1) {
                const cl = l.glyphs.items[g].cluster;
                const st = font.Style.from(if (cl < n) b.styles.items[cl] else 0);
                var e = g + 1;
                while (e < ln.g1) : (e += 1) {
                    const c2 = l.glyphs.items[e].cluster;
                    if ((if (c2 < n) b.styles.items[c2] else 0) != st.bits()) break;
                }
                const col = if (st.link) th.blue else if (st.code) th.ink(.accent).mix(fg, 0.35) else fg;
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
    }

    fn checkMark(p: *Page, r: *gl.Renderer, x: f32, y: f32, d: f32, col: theme.Color) void {
        const pts = [_]doc.Point{
            .{ .x = d * 0.28, .y = d * 0.52, .p = 1 },
            .{ .x = d * 0.44, .y = d * 0.68, .p = 1 },
            .{ .x = d * 0.73, .y = d * 0.34, .p = 1 },
        };
        ink.mesh(p.gpa, &pts, d * 0.13, .pen, &p.verts) catch return;
        r.streamMesh(p.verts.items, x, y, 1, col, false);
    }
};
