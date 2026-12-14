//! The note: a flat list of blocks (paragraphs, headings, list items, checklists, quotes, code)
//! with inline styles, plus ink strokes that float over the page.
//!
//! Design rules learnt from other editors:
//! - Block types are semantic; the theme decides the look. No styles, no direct fonts: nothing
//!   invisible can stick to text (Word, LibreOffice).
//! - Styles are one byte per text byte. Typing takes the style of the character before the
//!   caret, except code and links, which do not grow at their end (Emacs' stickiness,
//!   ProseMirror's `inclusive`).
//! - List numbers come from structure, never stored, so they are always right.
//! - Every stroke is pinned to a block (block id + offset). Editing text above moves the ink
//!   with its paragraph; ink never pushes text, so there are no layout feedback loops
//!   (LibreOffice's anchored frames).
//! - Every change is an invertible operation; undo replays inverses (one history for text and
//!   ink).
const std = @import("std");
const sys = @import("sys.zig");
const theme = @import("theme.zig");
const tape_mod = @import("tape.zig");
const font = @import("font.zig");
const gl = @import("gl.zig");

pub const Kind = enum(u8) {
    p,
    h1,
    h2,
    h3,
    bullet,
    number,
    check,
    quote,
    code,
    /// data that draws itself as a chart (see chart.zig)
    chart,
    /// a picture (attrs.media names the file); the text is its caption
    image,
    /// a table: rows split by '\n', cells by '\t'
    table,
    page_break,

    pub fn isList(k: Kind) bool {
        return k == .bullet or k == .number or k == .check;
    }
    pub fn tag(k: Kind) []const u8 {
        return @tagName(k);
    }
};

pub const Attrs = struct {
    kind: Kind = .p,
    indent: u8 = 0,
    checked: bool = false,
    /// image blocks: the picture's file id ("<id>.png" in the note's directory)
    media: u64 = 0,
    page: u16 = 0,
    aspect: u16 = 0,
};

pub const Block = struct {
    id: u64,
    attrs: Attrs = .{},
    text: std.ArrayList(u8) = .empty,
    styles: std.ArrayList(St) = .empty,
    /// bumped on every change; layout caches compare it
    version: u32 = 0,

    pub fn deinit(b: *Block, gpa: std.mem.Allocator) void {
        b.text.deinit(gpa);
        b.styles.deinit(gpa);
    }
    pub fn len(b: *const Block) u32 {
        return @intCast(b.text.items.len);
    }
};

/// Ink brushes. `pen` is the fountain pen (the first brush, so older notes keep their look);
/// a name a newer lekha wrote and this one lacks loads as `pen`.
pub const Tool = enum(u8) {
    pen,
    marker,
    ball,
    brush,
    pencil,
    nib,

    /// Highlighter strokes sit under the text; every other brush draws over it.
    pub fn under(t: Tool) bool {
        return t == .marker;
    }
};

pub const Point = struct { x: f32, y: f32, p: f32, t: f32 = 0 };

pub const Stroke = struct {
    id: u64,
    /// pinned to this block; (x, y) is the stroke origin relative to the block's top-left
    /// corner of the text column
    block: u64,
    x: f32,
    y: f32,
    tool: Tool = .pen,
    color: theme.Ink = .ink,
    width: f32 = 2.2,
    /// points relative to the origin; p is pressure 0..1
    points: []Point,
    /// when drawing started (wall ms) and how long it took; 0 when unknown
    t0: i64 = 0,
    ms: u32 = 0,
    /// 0 solid, 1 dashed, 2 dotted
    dash: u8 = 0,
    fill: bool = false,
    layer: u8 = 0,
    /// bounds of the points (relative to the origin), widened by the stroke radius
    bounds: gl.Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 },
    mesh: gl.Mesh = .{},
    mesh_dirty: bool = true,

    pub fn computeBounds(s: *Stroke) void {
        if (s.points.len == 0) return;
        var x0: f32 = std.math.inf(f32);
        var y0: f32 = std.math.inf(f32);
        var x1: f32 = -std.math.inf(f32);
        var y1: f32 = -std.math.inf(f32);
        for (s.points) |p| {
            x0 = @min(x0, p.x);
            y0 = @min(y0, p.y);
            x1 = @max(x1, p.x);
            y1 = @max(y1, p.y);
        }
        const r = s.width * (if (s.tool == .marker) @as(f32, 4) else 1.25);
        s.bounds = .{ .x = x0 - r, .y = y0 - r, .w = x1 - x0 + 2 * r, .h = y1 - y0 + 2 * r };
    }
};

pub const Pos = struct {
    block: u32,
    off: u32,
    pub fn lt(a: Pos, b: Pos) bool {
        return a.block < b.block or (a.block == b.block and a.off < b.off);
    }
    pub fn eql(a: Pos, b: Pos) bool {
        return a.block == b.block and a.off == b.off;
    }
};

/// One invertible change. Text is copied into the op, so undo needs nothing else.
pub const Op = union(enum) {
    /// replace bytes [at, at+old.len) of block `id` with `new`; styles travel with the bytes
    text: struct { id: u64, at: u32, old: []u8, old_st: []St, new: []u8, new_st: []St },
    /// insert a whole block at index
    insert: struct { index: u32, block: Saved },
    /// remove the block at index (saved for undo)
    remove: struct { index: u32, block: Saved },
    attrs: struct { id: u64, old: Attrs, new: Attrs },
    add_stroke: struct { stroke: SavedStroke },
    del_stroke: struct { stroke: SavedStroke },
    /// re-pin a stroke (when its block goes away)
    pin: struct { id: u64, old_block: u64, old_x: f32, old_y: f32, new_block: u64, new_x: f32, new_y: f32 },
    add_box: struct { box: NoteBox },
    del_box: struct { box: NoteBox },
};

pub const NoteBox = struct {
    id: u64,
    block: u64,
    x: f32,
    y: f32,
    w: f32,
    text: []u8,
    color: theme.Ink = .ink,
    bg: u8 = 0,
};

pub const St = u16;

pub const Saved = struct { id: u64, attrs: Attrs, text: []u8, styles: []St };
/// An audio recording kept with the note ("rec-<id>.opus" in its folder); t is when it began (wall ms).
pub const Recording = struct { id: u64, t: i64, ms: u64 };

/// `opacity` is in percent; nothing draws on, erases or moves the ink of a locked layer.
pub const Layer = struct { name: []u8, visible: bool = true, opacity: u8 = 100, locked: bool = false, blend: Blend = .normal };

/// How a layer's strokes mix with what is below them.
pub const Blend = enum(u8) { normal, multiply, screen, add };

pub const SavedStroke = struct { id: u64, block: u64, x: f32, y: f32, tool: Tool, color: theme.Ink, width: f32, points: []Point, t0: i64 = 0, ms: u32 = 0, dash: u8 = 0, fill: bool = false, layer: u8 = 0 };

pub const TxnKind = enum { typing, other };

pub const Txn = struct {
    ops: std.ArrayList(Op) = .empty,
    before: Sel,
    after: Sel,
    kind: TxnKind = .other,
    time: i64 = 0,
};

pub const Sel = struct {
    anchor: Pos = .{ .block = 0, .off = 0 },
    head: Pos = .{ .block = 0, .off = 0 },
    pub fn caret(p: Pos) Sel {
        return .{ .anchor = p, .head = p };
    }
    pub fn empty(s: Sel) bool {
        return s.anchor.eql(s.head);
    }
    pub fn start(s: Sel) Pos {
        return if (s.anchor.lt(s.head)) s.anchor else s.head;
    }
    pub fn end(s: Sel) Pos {
        return if (s.anchor.lt(s.head)) s.head else s.anchor;
    }
};

pub const Doc = struct {
    gpa: std.mem.Allocator,
    blocks: std.ArrayList(Block) = .empty,
    strokes: std.ArrayList(Stroke) = .empty,
    undo: std.ArrayList(Txn) = .empty,
    redo: std.ArrayList(Txn) = .empty,
    cur: ?Txn = null,
    /// bumped on every change (autosave, list previews)
    version: u64 = 0,
    saved_version: u64 = 0,
    /// bumped when strokes change (layout of the page height)
    ink_version: u64 = 0,
    /// where changes are recorded for replay (the open note's tape)
    tape: ?*tape_mod.Writer = null,
    ink_scale: f32 = 1,
    recordings: std.ArrayList(Recording) = .empty,
    layers: std.ArrayList(Layer) = .empty,
    boxes: std.ArrayList(NoteBox) = .empty,
    active_layer: u8 = 0,
    /// read only: a transaction is taken back as it ends, and `refused` says so
    locked: bool = false,
    refused: bool = false,

    pub fn init(gpa: std.mem.Allocator) Doc {
        return .{ .gpa = gpa };
    }

    /// A new note has one empty paragraph.
    pub fn initEmpty(gpa: std.mem.Allocator) !Doc {
        var d = Doc.init(gpa);
        try d.blocks.append(gpa, .{ .id = sys.newId() });
        return d;
    }

    pub fn deinit(d: *Doc) void {
        for (d.blocks.items) |*b| b.deinit(d.gpa);
        d.blocks.deinit(d.gpa);
        for (d.strokes.items) |*s| {
            s.mesh.deinit();
            d.gpa.free(s.points);
        }
        d.strokes.deinit(d.gpa);
        d.recordings.deinit(d.gpa);
        for (d.boxes.items) |bx| d.gpa.free(bx.text);
        d.boxes.deinit(d.gpa);
        for (d.layers.items) |ly| d.gpa.free(ly.name);
        d.layers.deinit(d.gpa);
        if (d.cur) |*t| freeTxn(d.gpa, t);
        for (d.undo.items) |*t| freeTxn(d.gpa, t);
        for (d.redo.items) |*t| freeTxn(d.gpa, t);
        d.undo.deinit(d.gpa);
        d.redo.deinit(d.gpa);
    }

    /// Drops undo and redo (a document just made from a template starts clean).
    pub fn forgetHistory(d: *Doc) void {
        for (d.undo.items) |*t| freeTxn(d.gpa, t);
        for (d.redo.items) |*t| freeTxn(d.gpa, t);
        d.undo.clearRetainingCapacity();
        d.redo.clearRetainingCapacity();
    }

    pub fn dirty(d: *const Doc) bool {
        return d.version != d.saved_version;
    }

    pub fn indexOf(d: *const Doc, id: u64) ?u32 {
        for (d.blocks.items, 0..) |b, i| if (b.id == id) return @intCast(i);
        return null;
    }

    pub fn strokeIndex(d: *const Doc, id: u64) ?usize {
        for (d.strokes.items, 0..) |s, i| if (s.id == id) return i;
        return null;
    }

    pub fn boxIndex(d: *const Doc, id: u64) ?usize {
        for (d.boxes.items, 0..) |bx, i| if (bx.id == id) return i;
        return null;
    }

    // ------------------------------------------------------------ transactions

    pub fn begin(d: *Doc, sel: Sel, kind: TxnKind) void {
        const now = sys.nowMs();
        if (d.cur != null) return;
        // consecutive typing within a second joins the last transaction (one undo per burst)
        if (!d.locked and kind == .typing and d.undo.items.len > 0) {
            const last = &d.undo.items[d.undo.items.len - 1];
            if (last.kind == .typing and now - last.time < 1000 and last.after.head.eql(sel.head) and d.redo.items.len == 0) {
                d.cur = d.undo.pop().?;
                d.cur.?.time = now;
                return;
            }
        }
        d.cur = .{ .before = sel, .after = sel, .kind = kind, .time = now };
    }

    pub fn commit(d: *Doc, sel: Sel) void {
        var t = d.cur orelse return;
        d.cur = null;
        if (t.ops.items.len == 0) {
            freeTxn(d.gpa, &t);
            return;
        }
        if (d.locked) {
            var i = t.ops.items.len;
            while (i > 0) {
                i -= 1;
                d.applyRaw(invert(t.ops.items[i]));
            }
            freeTxn(d.gpa, &t);
            d.refused = true;
            return;
        }
        t.after = sel;
        d.undo.append(d.gpa, t) catch freeTxn(d.gpa, &t);
        for (d.redo.items) |*r| freeTxn(d.gpa, r);
        d.redo.clearRetainingCapacity();
        // keep history bounded
        if (d.undo.items.len > 2000) {
            var old = d.undo.orderedRemove(0);
            freeTxn(d.gpa, &old);
        }
    }

    /// Stops the current typing burst from absorbing the next keystroke.
    pub fn breakTyping(d: *Doc) void {
        if (d.undo.items.len > 0) d.undo.items[d.undo.items.len - 1].kind = .other;
    }

    fn record(d: *Doc, op: Op) void {
        if (d.cur) |*t| {
            t.ops.append(d.gpa, op) catch freeOp(d.gpa, op);
        } else freeOp(d.gpa, op);
    }

    pub fn undoOnce(d: *Doc) ?Sel {
        if (d.locked) {
            d.refused = d.undo.items.len > 0;
            return null;
        }
        var t = d.undo.pop() orelse return null;
        var i = t.ops.items.len;
        while (i > 0) {
            i -= 1;
            d.applyRaw(invert(t.ops.items[i]));
        }
        d.redo.append(d.gpa, t) catch freeTxn(d.gpa, &t);
        return t.before;
    }

    pub fn redoOnce(d: *Doc) ?Sel {
        if (d.locked) return null;
        var t = d.redo.pop() orelse return null;
        for (t.ops.items) |op| d.applyRaw(op);
        d.undo.append(d.gpa, t) catch freeTxn(d.gpa, &t);
        return t.after;
    }

    fn invert(op: Op) Op {
        return switch (op) {
            .text => |t| .{ .text = .{ .id = t.id, .at = t.at, .old = t.new, .old_st = t.new_st, .new = t.old, .new_st = t.old_st } },
            .insert => |x| .{ .remove = .{ .index = x.index, .block = x.block } },
            .remove => |x| .{ .insert = .{ .index = x.index, .block = x.block } },
            .attrs => |a| .{ .attrs = .{ .id = a.id, .old = a.new, .new = a.old } },
            .add_stroke => |s| .{ .del_stroke = .{ .stroke = s.stroke } },
            .del_stroke => |s| .{ .add_stroke = .{ .stroke = s.stroke } },
            .pin => |p| .{ .pin = .{ .id = p.id, .old_block = p.new_block, .old_x = p.new_x, .old_y = p.new_y, .new_block = p.old_block, .new_x = p.old_x, .new_y = p.old_y } },
            .add_box => |b| .{ .del_box = .{ .box = b.box } },
            .del_box => |b| .{ .add_box = .{ .box = b.box } },
        };
    }

    /// Applies an operation without recording it (undo/redo and apply()).
    fn applyRaw(d: *Doc, op: Op) void {
        if (d.tape) |w| w.note(op, d);
        d.version += 1;
        switch (op) {
            .text => |t| {
                const i = d.indexOf(t.id) orelse return;
                const b = &d.blocks.items[i];
                b.text.replaceRange(d.gpa, t.at, t.old.len, t.new) catch return;
                b.styles.replaceRange(d.gpa, t.at, t.old_st.len, t.new_st) catch return;
                b.version +%= 1;
            },
            .insert => |x| {
                var b: Block = .{ .id = x.block.id, .attrs = x.block.attrs };
                b.text.appendSlice(d.gpa, x.block.text) catch return;
                b.styles.appendSlice(d.gpa, x.block.styles) catch return;
                d.blocks.insert(d.gpa, @min(x.index, d.blocks.items.len), b) catch return;
            },
            .remove => |x| {
                if (x.index >= d.blocks.items.len) return;
                var b = d.blocks.orderedRemove(x.index);
                b.deinit(d.gpa);
            },
            .attrs => |a| {
                const i = d.indexOf(a.id) orelse return;
                d.blocks.items[i].attrs = a.new;
                d.blocks.items[i].version +%= 1;
            },
            .add_stroke => |s| {
                const pts = d.gpa.dupe(Point, s.stroke.points) catch return;
                var st: Stroke = .{ .id = s.stroke.id, .block = s.stroke.block, .x = s.stroke.x, .y = s.stroke.y, .tool = s.stroke.tool, .color = s.stroke.color, .width = s.stroke.width, .points = pts, .t0 = s.stroke.t0, .ms = s.stroke.ms, .dash = s.stroke.dash, .fill = s.stroke.fill, .layer = s.stroke.layer };
                st.computeBounds();
                d.strokes.append(d.gpa, st) catch d.gpa.free(pts);
                d.ink_version += 1;
            },
            .del_stroke => |s| {
                const i = d.strokeIndex(s.stroke.id) orelse return;
                var st = d.strokes.orderedRemove(i);
                st.mesh.deinit();
                d.gpa.free(st.points);
                d.ink_version += 1;
            },
            .pin => |p| {
                const i = d.strokeIndex(p.id) orelse return;
                d.strokes.items[i].block = p.new_block;
                d.strokes.items[i].x = p.new_x;
                d.strokes.items[i].y = p.new_y;
                d.ink_version += 1;
            },
            .add_box => |bx| {
                const txt = d.gpa.dupe(u8, bx.box.text) catch return;
                var nb = bx.box;
                nb.text = txt;
                d.boxes.append(d.gpa, nb) catch d.gpa.free(txt);
                d.ink_version += 1;
            },
            .del_box => |bx| {
                const i = d.boxIndex(bx.box.id) orelse return;
                const rem = d.boxes.orderedRemove(i);
                d.gpa.free(rem.text);
                d.ink_version += 1;
            },
        }
    }

    /// Applies an operation read from a tape: not recorded, not taped.
    pub fn replayOp(d: *Doc, op: Op) void {
        const w = d.tape;
        d.tape = null;
        defer d.tape = w;
        d.applyRaw(op);
    }

    /// Makes this document look like `src`, as one recorded change (restoring a moment of
    /// the tape): new blocks go in, old ones out, ink likewise.
    pub fn replaceAll(d: *Doc, src: *const Doc) !void {
        const old_n: u32 = @intCast(d.blocks.items.len);
        for (src.blocks.items, 0..) |*b, i| {
            const saved: Saved = .{ .id = b.id, .attrs = b.attrs, .text = try d.gpa.dupe(u8, b.text.items), .styles = try d.gpa.dupe(St, b.styles.items) };
            d.apply(.{ .insert = .{ .index = old_n + @as(u32, @intCast(i)), .block = saved } });
        }
        var k = old_n;
        while (k > 0) {
            k -= 1;
            const b = &d.blocks.items[k];
            d.apply(.{ .remove = .{ .index = k, .block = .{ .id = b.id, .attrs = b.attrs, .text = try d.gpa.dupe(u8, b.text.items), .styles = try d.gpa.dupe(St, b.styles.items) } } });
        }
        var i = d.strokes.items.len;
        while (i > 0) {
            i -= 1;
            try d.deleteStroke(i);
        }
        for (src.strokes.items, 0..) |_, si| try d.addStroke(src.savedOf(si));
        var bi = d.boxes.items.len;
        while (bi > 0) {
            bi -= 1;
            try d.deleteBox(bi);
        }
        for (src.boxes.items) |bx| try d.addBox(bx);
    }

    fn apply(d: *Doc, op: Op) void {
        d.applyRaw(op);
        d.record(op);
    }

    // ------------------------------------------------------------ edits (recorded)

    /// Replaces [at, at+del) of block `bi` with `text`, every new byte styled `style`.
    pub fn replace(d: *Doc, bi: u32, at: u32, del: u32, text: []const u8, style: St) !void {
        const b = &d.blocks.items[bi];
        const old = try d.gpa.dupe(u8, b.text.items[at .. at + del]);
        errdefer d.gpa.free(old);
        const old_st = try d.gpa.dupe(St, b.styles.items[at .. at + del]);
        errdefer d.gpa.free(old_st);
        const new = try d.gpa.dupe(u8, text);
        errdefer d.gpa.free(new);
        const new_st = try d.gpa.alloc(St, text.len);
        @memset(new_st, style);
        d.apply(.{ .text = .{ .id = b.id, .at = at, .old = old, .old_st = old_st, .new = new, .new_st = new_st } });
    }

    /// Like replace, with explicit per-byte styles (paste, merge).
    pub fn replaceStyled(d: *Doc, bi: u32, at: u32, del: u32, text: []const u8, styles: []const St) !void {
        const b = &d.blocks.items[bi];
        const old = try d.gpa.dupe(u8, b.text.items[at .. at + del]);
        const old_st = try d.gpa.dupe(St, b.styles.items[at .. at + del]);
        d.apply(.{ .text = .{ .id = b.id, .at = at, .old = old, .old_st = old_st, .new = try d.gpa.dupe(u8, text), .new_st = try d.gpa.dupe(St, styles) } });
    }

    /// Restyles [from, to) of a block: set (on=true) or clear a style bit.
    pub fn restyle(d: *Doc, bi: u32, from: u32, to: u32, mask: St, on: bool) !void {
        if (to <= from) return;
        const b = &d.blocks.items[bi];
        const st = try d.gpa.dupe(St, b.styles.items[from..to]);
        defer d.gpa.free(st);
        for (st) |*s| s.* = if (on) s.* | mask else s.* & ~mask;
        const text = try d.gpa.dupe(u8, b.text.items[from..to]);
        defer d.gpa.free(text);
        try d.replaceStyled(bi, from, to - from, text, st);
    }

    pub fn setAttrs(d: *Doc, bi: u32, a: Attrs) void {
        const b = &d.blocks.items[bi];
        if (std.meta.eql(b.attrs, a)) return;
        d.apply(.{ .attrs = .{ .id = b.id, .old = b.attrs, .new = a } });
    }

    fn save(d: *Doc, b: *const Block) !Saved {
        return .{ .id = b.id, .attrs = b.attrs, .text = try d.gpa.dupe(u8, b.text.items), .styles = try d.gpa.dupe(St, b.styles.items) };
    }

    /// Splits block `bi` at `off`: the tail becomes a new block after it with `attrs`.
    pub fn split(d: *Doc, bi: u32, off: u32, attrs: Attrs) !void {
        const b = &d.blocks.items[bi];
        const tail: Saved = .{
            .id = sys.newId(),
            .attrs = attrs,
            .text = try d.gpa.dupe(u8, b.text.items[off..]),
            .styles = try d.gpa.dupe(St, b.styles.items[off..]),
        };
        if (off < b.len()) try d.replace(bi, off, b.len() - off, "", 0);
        d.apply(.{ .insert = .{ .index = bi + 1, .block = tail } });
    }

    /// Joins block `bi+1` onto the end of block `bi`. Ink pinned to the removed block moves to
    /// `bi` at the same place on the page (dy = offset of the old block, from layout).
    pub fn join(d: *Doc, bi: u32, dy_of_next: f32) !void {
        if (bi + 1 >= d.blocks.items.len) return;
        const next = &d.blocks.items[bi + 1];
        const text = try d.gpa.dupe(u8, next.text.items);
        defer d.gpa.free(text);
        const st = try d.gpa.dupe(St, next.styles.items);
        defer d.gpa.free(st);
        const next_id = next.id;
        try d.removeBlock(bi + 1, d.blocks.items[bi].id, dy_of_next);
        try d.replaceStyled(bi, d.blocks.items[bi].len(), 0, text, st);
        _ = next_id;
    }

    /// Removes block `bi`; its ink is pinned to block `to` shifted by `dy`.
    pub fn removeBlock(d: *Doc, bi: u32, to: u64, dy: f32) !void {
        const id = d.blocks.items[bi].id;
        for (d.strokes.items) |s| {
            if (s.block == id) d.apply(.{ .pin = .{ .id = s.id, .old_block = s.block, .old_x = s.x, .old_y = s.y, .new_block = to, .new_x = s.x, .new_y = s.y + dy } });
        }
        var bxi: usize = d.boxes.items.len;
        while (bxi > 0) {
            bxi -= 1;
            const bx = d.boxes.items[bxi];
            if (bx.block == id) {
                var moved = bx;
                moved.block = to;
                moved.y += dy;
                moved.text = try d.gpa.dupe(u8, bx.text);
                defer d.gpa.free(moved.text);
                try d.deleteBox(bxi);
                try d.addBox(moved);
            }
        }
        d.apply(.{ .remove = .{ .index = bi, .block = try d.save(&d.blocks.items[bi]) } });
    }

    /// Moves blocks [from, from+count) so the first lands at index `to` (counted after the
    /// move). Ink stays pinned to its blocks by id, so it travels with them.
    pub fn moveBlocks(d: *Doc, from: u32, count: u32, to: u32) !void {
        if (count == 0 or from == to) return;
        const saved = try d.gpa.alloc(Saved, count);
        defer d.gpa.free(saved);
        for (saved, 0..) |*sv, i| sv.* = try d.save(&d.blocks.items[from + i]);
        var i: u32 = 0;
        while (i < count) : (i += 1) {
            const copy = try d.save(&d.blocks.items[from]);
            d.apply(.{ .remove = .{ .index = from, .block = copy } });
        }
        for (saved, 0..) |sv, k| d.apply(.{ .insert = .{ .index = to + @as(u32, @intCast(k)), .block = sv } });
    }

    pub fn insertBlock(d: *Doc, index: u32, attrs: Attrs, text: []const u8) !u64 {
        const id = sys.newId();
        const st = try d.gpa.alloc(St, text.len);
        @memset(st, 0);
        d.apply(.{ .insert = .{ .index = index, .block = .{ .id = id, .attrs = attrs, .text = try d.gpa.dupe(u8, text), .styles = st } } });
        return id;
    }

    fn scaleSaved(s: *SavedStroke, k: f32) void {
        s.x *= k;
        s.y *= k;
        s.width *= k;
        for (s.points) |*p| {
            p.x *= k;
            p.y *= k;
        }
    }

    pub fn rescaleInk(d: *Doc, k: f32) void {
        if (k == 1 or !std.math.isFinite(k) or k <= 0) return;
        for (d.strokes.items) |*s| {
            s.x *= k;
            s.y *= k;
            s.width *= k;
            for (s.points) |*p| {
                p.x *= k;
                p.y *= k;
            }
            s.computeBounds();
            s.mesh_dirty = true;
        }
        for (d.boxes.items) |*bx| {
            bx.x *= k;
            bx.y *= k;
            bx.w *= k;
        }
        for ([_]*std.ArrayList(Txn){ &d.undo, &d.redo }) |list| for (list.items) |*t| for (t.ops.items) |*op| switch (op.*) {
            .add_stroke => |*a| scaleSaved(&a.stroke, k),
            .del_stroke => |*a| scaleSaved(&a.stroke, k),
            .add_box => |*bx| {
                bx.box.x *= k;
                bx.box.y *= k;
                bx.box.w *= k;
            },
            .del_box => |*bx| {
                bx.box.x *= k;
                bx.box.y *= k;
                bx.box.w *= k;
            },
            .pin => |*p| {
                p.old_x *= k;
                p.old_y *= k;
                p.new_x *= k;
                p.new_y *= k;
            },
            else => {},
        };
        d.ink_scale *= k;
        d.version +%= 1;
    }

    pub fn addStroke(d: *Doc, s: SavedStroke) !void {
        var copy = s;
        copy.points = try d.gpa.dupe(Point, s.points);
        d.apply(.{ .add_stroke = .{ .stroke = copy } });
    }

    /// Moves stroke `i` (pinned to `block`, origin (x, y) relative to it).
    pub fn pinStroke(d: *Doc, i: usize, block: u64, x: f32, y: f32) void {
        const s = d.strokes.items[i];
        d.apply(.{ .pin = .{ .id = s.id, .old_block = s.block, .old_x = s.x, .old_y = s.y, .new_block = block, .new_x = x, .new_y = y } });
    }

    /// A stroke as data (its points borrowed).
    pub fn savedOf(d: *const Doc, i: usize) SavedStroke {
        const s = d.strokes.items[i];
        return .{ .id = s.id, .block = s.block, .x = s.x, .y = s.y, .tool = s.tool, .color = s.color, .width = s.width, .points = s.points, .t0 = s.t0, .ms = s.ms, .dash = s.dash, .fill = s.fill, .layer = s.layer };
    }

    pub fn layerCount(d: *const Doc) usize {
        return @max(1, d.layers.items.len);
    }

    pub fn layerVisible(d: *const Doc, idx: u8) bool {
        if (idx >= d.layers.items.len) return true;
        return d.layers.items[idx].visible;
    }

    pub fn layerLocked(d: *const Doc, idx: u8) bool {
        return idx < d.layers.items.len and d.layers.items[idx].locked;
    }

    /// The layer's ink can be chosen, moved and erased.
    pub fn layerEditable(d: *const Doc, idx: u8) bool {
        return d.layerVisible(idx) and !d.layerLocked(idx);
    }

    pub fn layerBlend(d: *const Doc, idx: u8) Blend {
        return if (idx < d.layers.items.len) d.layers.items[idx].blend else .normal;
    }

    pub fn layerOpacity(d: *const Doc, idx: u8) f32 {
        if (idx >= d.layers.items.len) return 1;
        return @as(f32, @floatFromInt(d.layers.items[idx].opacity)) / 100;
    }

    /// Swaps layers `lo` and `lo` + 1. Undo steps follow (they name layers by number), so
    /// undoing an older change still lands on the right layer.
    pub fn swapLayers(d: *Doc, lo: u8) void {
        if (@as(usize, lo) + 1 >= d.layers.items.len) return;
        const hi = lo + 1;
        const swap = struct {
            fn of(l: u8, x: u8, y: u8) u8 {
                return if (l == x) y else if (l == y) x else l;
            }
        }.of;
        std.mem.swap(Layer, &d.layers.items[lo], &d.layers.items[hi]);
        d.active_layer = swap(d.active_layer, lo, hi);
        for (d.strokes.items) |*s| s.layer = swap(s.layer, lo, hi);
        for ([_]*std.ArrayList(Txn){ &d.undo, &d.redo }) |list| for (list.items) |*t| for (t.ops.items) |*op| switch (op.*) {
            .add_stroke => |*s| s.stroke.layer = swap(s.stroke.layer, lo, hi),
            .del_stroke => |*s| s.stroke.layer = swap(s.stroke.layer, lo, hi),
            else => {},
        };
        d.ink_version += 1;
        d.version += 1;
    }

    /// Layer `idx` goes away: its strokes join `target` (or go too, when null) and the
    /// layers above move down one. Strokes keep their order.
    fn relayer(d: *Doc, idx: u8, target: ?u8) !void {
        var ids: std.ArrayList(u64) = .empty;
        defer ids.deinit(d.gpa);
        for (d.strokes.items) |s| if (s.layer >= idx) try ids.append(d.gpa, s.id);
        for (ids.items) |id| {
            const i = d.strokeIndex(id) orelse continue;
            var sv = d.savedOf(i);
            sv.points = try d.gpa.dupe(Point, sv.points);
            defer d.gpa.free(sv.points);
            try d.deleteStroke(i);
            if (sv.layer == idx) sv.layer = target orelse continue else sv.layer -= 1;
            try d.addStroke(sv);
        }
    }

    pub fn layerName(d: *const Doc, idx: u8) []const u8 {
        if (idx < d.layers.items.len and d.layers.items[idx].name.len > 0) return d.layers.items[idx].name;
        return "Layer 1";
    }

    pub fn ensureLayers(d: *Doc) !void {
        if (d.layers.items.len == 0) try d.layers.append(d.gpa, .{ .name = try d.gpa.dupe(u8, "Layer 1"), .visible = true });
    }

    pub fn addLayer(d: *Doc, name: []const u8) !u8 {
        try d.ensureLayers();
        if (d.layers.items.len >= 32) return @intCast(d.layers.items.len - 1);
        var buf: [32]u8 = undefined;
        const label = if (name.len > 0) name else std.fmt.bufPrint(&buf, "Layer {d}", .{d.layers.items.len + 1}) catch "Layer";
        try d.layers.append(d.gpa, .{ .name = try d.gpa.dupe(u8, label), .visible = true });
        d.active_layer = @intCast(d.layers.items.len - 1);
        d.version += 1;
        return d.active_layer;
    }

    pub fn mergeLayerDown(d: *Doc, idx: u8) !void {
        if (idx == 0 or idx >= d.layers.items.len) return;
        try d.relayer(idx, idx - 1);
        const rem = d.layers.orderedRemove(idx);
        d.gpa.free(rem.name);
        if (d.active_layer >= d.layers.items.len) d.active_layer = @intCast(d.layers.items.len - 1);
        d.version += 1;
    }

    pub fn deleteLayer(d: *Doc, idx: u8) !void {
        if (d.layers.items.len <= 1 or idx >= d.layers.items.len) return;
        try d.relayer(idx, null);
        const rem = d.layers.orderedRemove(idx);
        d.gpa.free(rem.name);
        if (d.active_layer >= d.layers.items.len) d.active_layer = @intCast(d.layers.items.len - 1);
        d.version += 1;
    }

    pub fn deleteStroke(d: *Doc, i: usize) !void {
        var sv = d.savedOf(i);
        sv.points = try d.gpa.dupe(Point, sv.points);
        d.apply(.{ .del_stroke = .{ .stroke = sv } });
    }

    pub fn addBox(d: *Doc, bx: NoteBox) !void {
        var copy = bx;
        copy.text = try d.gpa.dupe(u8, bx.text);
        d.apply(.{ .add_box = .{ .box = copy } });
    }

    pub fn deleteBox(d: *Doc, i: usize) !void {
        var copy = d.boxes.items[i];
        copy.text = try d.gpa.dupe(u8, copy.text);
        d.apply(.{ .del_box = .{ .box = copy } });
    }

    // ------------------------------------------------------------ queries

    /// Plain text of the whole note (search, previews, export).
    pub fn plain(d: *const Doc, gpa: std.mem.Allocator) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        for (d.blocks.items, 0..) |b, i| {
            if (i > 0) try out.append(gpa, '\n');
            try out.appendSlice(gpa, b.text.items);
        }
        return out.toOwnedSlice(gpa);
    }

    /// The note's title: its first non-empty line.
    pub fn title(d: *const Doc) []const u8 {
        for (d.blocks.items) |b| {
            const t = std.mem.trim(u8, b.text.items, " \t");
            if (t.len > 0) return t;
        }
        return "";
    }

    /// Number shown before a numbered list item (1-based), counted from structure.
    pub fn listNumber(d: *const Doc, bi: u32) u32 {
        const b = d.blocks.items[bi];
        var n: u32 = 1;
        var i = bi;
        while (i > 0) {
            i -= 1;
            const p = d.blocks.items[i];
            if (p.attrs.kind.isList() and p.attrs.indent > b.attrs.indent) continue;
            if (p.attrs.kind == .number and p.attrs.indent == b.attrs.indent) n += 1 else break;
        }
        return n;
    }
};

fn freeOp(gpa: std.mem.Allocator, op: Op) void {
    switch (op) {
        .text => |t| {
            gpa.free(t.old);
            gpa.free(t.old_st);
            gpa.free(t.new);
            gpa.free(t.new_st);
        },
        .insert => |x| {
            gpa.free(x.block.text);
            gpa.free(x.block.styles);
        },
        .remove => |x| {
            gpa.free(x.block.text);
            gpa.free(x.block.styles);
        },
        .add_stroke => |s| gpa.free(s.stroke.points),
        .del_stroke => |s| gpa.free(s.stroke.points),
        .add_box => |bx| gpa.free(bx.box.text),
        .del_box => |bx| gpa.free(bx.box.text),
        .attrs, .pin => {},
    }
}

fn freeTxn(gpa: std.mem.Allocator, t: *Txn) void {
    for (t.ops.items) |op| freeOp(gpa, op);
    t.ops.deinit(gpa);
}

test "split, type, undo, redo" {
    const gpa = std.testing.allocator;
    var d = try Doc.initEmpty(gpa);
    defer d.deinit();
    d.begin(Sel.caret(.{ .block = 0, .off = 0 }), .typing);
    try d.replace(0, 0, 0, "hello world", 0);
    d.commit(Sel.caret(.{ .block = 0, .off = 11 }));
    d.begin(Sel.caret(.{ .block = 0, .off = 5 }), .other);
    try d.split(0, 5, .{});
    d.commit(Sel.caret(.{ .block = 1, .off = 0 }));
    try std.testing.expectEqual(@as(usize, 2), d.blocks.items.len);
    try std.testing.expectEqualStrings("hello", d.blocks.items[0].text.items);
    try std.testing.expectEqualStrings(" world", d.blocks.items[1].text.items);
    _ = d.undoOnce();
    try std.testing.expectEqual(@as(usize, 1), d.blocks.items.len);
    try std.testing.expectEqualStrings("hello world", d.blocks.items[0].text.items);
    _ = d.redoOnce();
    try std.testing.expectEqualStrings(" world", d.blocks.items[1].text.items);
    _ = d.undoOnce();
    _ = d.undoOnce();
    try std.testing.expectEqualStrings("", d.blocks.items[0].text.items);
}

test "move blocks keeps ids and undoes" {
    var d = try Doc.initEmpty(std.testing.allocator);
    defer d.deinit();
    d.begin(.{}, .other);
    try d.replace(0, 0, 0, "a", 0);
    _ = try d.insertBlock(1, .{}, "b");
    _ = try d.insertBlock(2, .{}, "c");
    d.commit(.{});
    const id_a = d.blocks.items[0].id;
    d.begin(.{}, .other);
    try d.moveBlocks(0, 1, 2);
    d.commit(.{});
    try std.testing.expectEqualStrings("b", d.blocks.items[0].text.items);
    try std.testing.expectEqualStrings("a", d.blocks.items[2].text.items);
    try std.testing.expectEqual(id_a, d.blocks.items[2].id);
    _ = d.undoOnce();
    try std.testing.expectEqualStrings("a", d.blocks.items[0].text.items);
    try std.testing.expectEqual(id_a, d.blocks.items[0].id);
}

test "list numbers follow structure" {
    const gpa = std.testing.allocator;
    var d = try Doc.initEmpty(gpa);
    defer d.deinit();
    d.blocks.items[0].attrs.kind = .number;
    d.begin(.{}, .other);
    _ = try d.insertBlock(1, .{ .kind = .number }, "b");
    _ = try d.insertBlock(2, .{ .kind = .number, .indent = 1 }, "b.1");
    _ = try d.insertBlock(3, .{ .kind = .number }, "c");
    _ = try d.insertBlock(4, .{ .kind = .p }, "x");
    _ = try d.insertBlock(5, .{ .kind = .number }, "again");
    d.commit(.{});
    try std.testing.expectEqual(@as(u32, 2), d.listNumber(1));
    try std.testing.expectEqual(@as(u32, 1), d.listNumber(2));
    try std.testing.expectEqual(@as(u32, 3), d.listNumber(3));
    try std.testing.expectEqual(@as(u32, 1), d.listNumber(5));
}

test "deleting a stroke preserves fill, dash, and timing on undo" {
    const gpa = std.testing.allocator;
    var d = try Doc.initEmpty(gpa);
    defer d.deinit();
    var pts = [_]Point{ .{ .x = 0, .y = 0, .p = 0.5 }, .{ .x = 20, .y = 0, .p = 0.5 }, .{ .x = 10, .y = 20, .p = 0.5 } };
    d.begin(.{}, .other);
    try d.addStroke(.{ .id = 123, .block = d.blocks.items[0].id, .x = 10, .y = 20, .tool = .pen, .color = .blue, .width = 2, .points = &pts, .t0 = 987654, .ms = 420, .dash = 1, .fill = true });
    d.commit(.{});
    d.begin(.{}, .other);
    try d.deleteStroke(0);
    d.commit(.{});
    try std.testing.expectEqual(@as(usize, 0), d.strokes.items.len);
    _ = d.undoOnce();
    try std.testing.expectEqual(@as(usize, 1), d.strokes.items.len);
    const s = d.strokes.items[0];
    try std.testing.expect(s.fill);
    try std.testing.expectEqual(@as(u8, 1), s.dash);
    try std.testing.expectEqual(@as(i64, 987654), s.t0);
    try std.testing.expectEqual(@as(u32, 420), s.ms);
}
