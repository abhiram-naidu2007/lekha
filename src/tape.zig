//! The tape: every change to a note, in order, with its time, kept beside the note as
//! "tape.lkt". Replaying it shows how the page was made; any moment can be restored.
//!
//! Small and fast by construction:
//! - records are the document's own operations, forward only (no undo copies), with
//!   varint numbers and times as deltas;
//! - 64-bit block and stroke ids are written once per session and then named by a small
//!   index;
//! - stroke points are coded as residuals from a straight-line prediction (second
//!   differences), zigzag varints in 1/16 px: a smooth stroke costs about 2-3 bytes a point;
//! - full snapshots (deflated JSON) appear only when the tape cannot follow on from what
//!   is on disk (a new tape, or the note changed outside lekha).
//! Writing costs nothing while typing: records collect in memory and go to disk with the
//! note's own save, as one append. Reading happens only in replay.
//!
//! File: "LKTAPE01", then segments. A segment (one editing session) starts with the marker
//! FE 53 47 FE and an absolute time (u64 ms), and holds records:
//!   kind u8, dt varint (ms since the previous record), payload
//! and every save ends with a sync record (kind 10, u64 hash of the saved note, u64 time),
//! so the last 17 bytes tell whether the tape still matches the note.
const std = @import("std");
const c = @import("c");
const doc = @import("doc.zig");
const sys = @import("sys.zig");

pub const file_name = "tape.lkt";
const magic = "LKTAPE01";
const seg_marker = [4]u8{ 0xFE, 0x53, 0x47, 0xFE };

pub const Kind = enum(u8) {
    def_id = 1,
    text = 2,
    insert = 3,
    remove = 4,
    attrs = 5,
    add_stroke = 6,
    del_stroke = 7,
    pin = 8,
    snapshot = 9,
    sync = 10,
    /// typing: up to 64 small inserts in a row, each with its own time (kind, dt, block,
    /// at, count u8, then per insert: dt varint, len u8, bytes)
    run = 11,
    _,
};

// ---------------------------------------------------------------- numbers

fn putVar(gpa: std.mem.Allocator, out: *std.ArrayList(u8), v: u64) !void {
    var x = v;
    while (x >= 0x80) : (x >>= 7) try out.append(gpa, @as(u8, @truncate(x)) | 0x80);
    try out.append(gpa, @truncate(x));
}

fn zig(v: i64) u64 {
    return @bitCast((v << 1) ^ (v >> 63));
}

fn zag(u: u64) i64 {
    return @as(i64, @bitCast(u >> 1)) ^ -@as(i64, @bitCast(u & 1));
}

fn putF32(gpa: std.mem.Allocator, out: *std.ArrayList(u8), v: f32) !void {
    try out.appendSlice(gpa, std.mem.asBytes(&v));
}

const Reader = struct {
    b: []const u8,
    i: usize = 0,

    fn byte(r: *Reader) !u8 {
        if (r.i >= r.b.len) return error.Short;
        r.i += 1;
        return r.b[r.i - 1];
    }
    fn varint(r: *Reader) !u64 {
        var v: u64 = 0;
        var shift: u6 = 0;
        while (true) {
            const x = try r.byte();
            v |= @as(u64, x & 0x7f) << shift;
            if (x < 0x80) return v;
            if (shift >= 63) return error.Bad;
            shift += 7;
        }
    }
    fn u32v(r: *Reader) !u32 {
        const v = try r.varint();
        if (v > std.math.maxInt(u32)) return error.Bad;
        return @intCast(v);
    }
    fn bytes(r: *Reader, n: usize) ![]const u8 {
        if (r.b.len - r.i < n) return error.Short;
        r.i += n;
        return r.b[r.i - n .. r.i];
    }
    fn f32v(r: *Reader) !f32 {
        return @bitCast((try r.bytes(4))[0..4].*);
    }
    fn u64f(r: *Reader) !u64 {
        return std.mem.readInt(u64, (try r.bytes(8))[0..8], .little);
    }
};

// ---------------------------------------------------------------- stroke points

fn quant(v: f32) i64 {
    return @intFromFloat(@round(std.math.clamp(v, -1e8, 1e8) * 16));
}

fn quantP(p: f32) i64 {
    return @intFromFloat(@round(std.math.clamp(p / 1.25, 0, 1) * 255));
}

/// Points as residuals of a linear predictor: x[i] ~ 2 x[i-1] - x[i-2].
pub fn encodePoints(gpa: std.mem.Allocator, out: *std.ArrayList(u8), pts: []const doc.Point) !void {
    try putVar(gpa, out, pts.len);
    var px: [2]i64 = .{ 0, 0 };
    var py: [2]i64 = .{ 0, 0 };
    var pp: i64 = 0;
    for (pts, 0..) |p, i| {
        const x = quant(p.x);
        const y = quant(p.y);
        const pr = quantP(p.p);
        const gx = if (i >= 2) 2 * px[1] - px[0] else if (i == 1) px[1] else 0;
        const gy = if (i >= 2) 2 * py[1] - py[0] else if (i == 1) py[1] else 0;
        try putVar(gpa, out, zig(x - gx));
        try putVar(gpa, out, zig(y - gy));
        try putVar(gpa, out, zig(pr - pp));
        px = .{ px[1], x };
        py = .{ py[1], y };
        pp = pr;
    }
}

pub fn decodePoints(gpa: std.mem.Allocator, r: *Reader, out: *std.ArrayList(doc.Point)) !void {
    out.clearRetainingCapacity();
    const n = try r.varint();
    if (n > 1 << 22) return error.Bad;
    var px: [2]i64 = .{ 0, 0 };
    var py: [2]i64 = .{ 0, 0 };
    var pp: i64 = 0;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const gx = if (i >= 2) 2 * px[1] - px[0] else if (i == 1) px[1] else 0;
        const gy = if (i >= 2) 2 * py[1] - py[0] else if (i == 1) py[1] else 0;
        const x = gx +% zag(try r.varint());
        const y = gy +% zag(try r.varint());
        const pr = pp +% zag(try r.varint());
        try out.append(gpa, .{ .x = @as(f32, @floatFromInt(x)) / 16, .y = @as(f32, @floatFromInt(y)) / 16, .p = @as(f32, @floatFromInt(std.math.clamp(pr, 0, 255))) / 255 * 1.25 });
        px = .{ px[1], x };
        py = .{ py[1], y };
        pp = pr;
    }
}

// ---------------------------------------------------------------- styles and attrs

/// Styles per byte: 0 = all zero, 1 = all one value, 2 = raw.
fn putStyles(gpa: std.mem.Allocator, out: *std.ArrayList(u8), st: []const doc.St) !void {
    if (st.len == 0 or std.mem.allEqual(doc.St, st, 0)) return out.append(gpa, 0);
    const wide = for (st) |s| {
        if (s > 0xff) break true;
    } else false;
    if (std.mem.allEqual(doc.St, st, st[0])) {
        if (!wide) return out.appendSlice(gpa, &.{ 1, @intCast(st[0]) });
        return out.appendSlice(gpa, &.{ 4, @truncate(st[0]), @intCast(st[0] >> 8) });
    }
    try out.append(gpa, if (wide) 3 else 2);
    for (st) |s| {
        try out.append(gpa, @truncate(s));
        if (wide) try out.append(gpa, @intCast(s >> 8));
    }
}

fn getStyles(r: *Reader, n: usize, scratch: *std.ArrayList(doc.St), gpa: std.mem.Allocator) ![]doc.St {
    scratch.clearRetainingCapacity();
    switch (try r.byte()) {
        0, 1, 4 => |k| {
            const v: doc.St = switch (k) {
                1 => try r.byte(),
                4 => blk: {
                    const lo = try r.byte();
                    const hi = try r.byte();
                    break :blk @as(doc.St, lo) | @as(doc.St, hi) << 8;
                },
                else => 0,
            };
            try scratch.appendNTimes(gpa, v, n);
        },
        2 => for (try r.bytes(n)) |x| try scratch.append(gpa, x),
        3 => {
            const raw = try r.bytes(n * 2);
            var i: usize = 0;
            while (i < n) : (i += 1) try scratch.append(gpa, @as(doc.St, raw[2 * i]) | @as(doc.St, raw[2 * i + 1]) << 8);
        },
        else => return error.Bad,
    }
    return scratch.items;
}

fn putAttrs(gpa: std.mem.Allocator, out: *std.ArrayList(u8), a: doc.Attrs) !void {
    try out.appendSlice(gpa, &.{ @backingInt(a.kind), a.indent, @intFromBool(a.checked) });
    try putVar(gpa, out, a.media);
}

fn getAttrs(r: *Reader) !doc.Attrs {
    const k = try r.byte();
    const kind = std.enums.fromInt(doc.Kind, k) orelse .p;
    return .{ .kind = kind, .indent = try r.byte(), .checked = (try r.byte()) != 0, .media = try r.varint() };
}

// ---------------------------------------------------------------- writing

pub fn hash(data: []const u8) u64 {
    return std.hash.Wyhash.hash(0x6c656b6861, data);
}

/// Collects one session's records for a note; `flush` appends them to its tape.
pub const Writer = struct {
    gpa: std.mem.Allocator,
    buf: std.ArrayList(u8) = .empty,
    ids: std.AutoHashMapUnmanaged(u64, u32) = .empty,
    started: bool = false,
    last_t: i64 = 0,
    /// the tape does not follow on from the note as loaded: the first record is a snapshot
    need_snapshot: bool = true,
    /// how long the stroke about to be added took to draw (ms)
    stroke_ms: u32 = 0,
    /// set while restoring or replaying: nothing is recorded
    paused: bool = false,
    /// the typing run being extended: offset of its count byte, block, next offset
    run_at: ?usize = null,
    run_block: u64 = 0,
    run_next: u32 = 0,

    pub fn deinit(w: *Writer) void {
        w.buf.deinit(w.gpa);
        w.ids.deinit(w.gpa);
    }

    /// Starts a session for the note in `dir`, whose note.json hashed to `loaded`.
    pub fn attach(w: *Writer, dir: []const u8, loaded: ?u64) void {
        w.buf.clearRetainingCapacity();
        w.ids.clearRetainingCapacity();
        w.started = false;
        w.need_snapshot = true;
        const want = loaded orelse return;
        var pb: [4096]u8 = undefined;
        const p = std.fmt.bufPrintSentinel(&pb, "{s}/" ++ file_name, .{dir}, 0) catch return;
        const fd = c.open(p.ptr, c.O_RDONLY | c.O_CLOEXEC);
        if (fd < 0) return;
        defer _ = c.close(fd);
        const size = c.lseek(fd, 0, c.SEEK_END);
        if (size < magic.len + 17) return;
        var tail: [17]u8 = undefined;
        if (c.pread(fd, &tail, 17, size - 17) != 17) return;
        if (tail[0] != @backingInt(Kind.sync)) return;
        if (std.mem.readInt(u64, tail[1..9], .little) == want) w.need_snapshot = false;
    }

    fn head(w: *Writer, kind: Kind) !void {
        w.run_at = null;
        const now = sys.wallMs();
        if (!w.started) {
            w.started = true;
            try w.buf.appendSlice(w.gpa, &seg_marker);
            try w.buf.appendSlice(w.gpa, std.mem.asBytes(&@as(u64, @bitCast(now))));
            w.last_t = now;
        }
        try w.buf.append(w.gpa, @backingInt(kind));
        try putVar(w.gpa, &w.buf, @intCast(@max(0, now - w.last_t)));
        w.last_t = now;
    }

    /// The small index of id `id`, defining it in the tape on first use.
    fn ref(w: *Writer, id: u64) !u32 {
        if (w.ids.get(id)) |i| return i;
        const i: u32 = w.ids.count();
        try w.ids.put(w.gpa, id, i);
        try w.head(.def_id);
        try w.buf.appendSlice(w.gpa, std.mem.asBytes(&id));
        return i;
    }

    /// Records `op`, about to be applied to `d` (whose state is the one before it).
    pub fn note(w: *Writer, op: doc.Op, d: *const doc.Doc) void {
        if (w.paused) return;
        w.noteOrFail(op, d) catch {
            // a record we cannot write leaves a tape that can no longer follow: start over
            // from a snapshot at the next change
            w.need_snapshot = true;
        };
    }

    fn noteOrFail(w: *Writer, op: doc.Op, d: *const doc.Doc) !void {
        if (w.need_snapshot) {
            const json = try @import("store.zig").Store.serialize(w.gpa, d, 0, 0, false);
            defer w.gpa.free(json);
            try w.snapshot(json);
            w.need_snapshot = false;
        }
        const g = w.gpa;
        const b = &w.buf;
        switch (op) {
            .text => |t| {
                const typing = t.old.len == 0 and t.new.len > 0 and t.new.len <= 8 and std.mem.allEqual(doc.St, t.new_st, 0);
                if (typing) {
                    if (w.run_at) |ra| if (w.run_block == t.id and w.run_next == t.at and w.buf.items[ra] < 64) {
                        // one more key in the run: 3 bytes for a plain letter
                        const now = sys.wallMs();
                        try putVar(g, b, @intCast(@max(0, now - w.last_t)));
                        w.last_t = now;
                        try b.append(g, @intCast(t.new.len));
                        try b.appendSlice(g, t.new);
                        w.buf.items[ra] += 1;
                        w.run_next += @intCast(t.new.len);
                        return;
                    };
                    const id = try w.ref(t.id);
                    try w.head(.run);
                    try putVar(g, b, id);
                    try putVar(g, b, t.at);
                    const ra = b.items.len;
                    try b.appendSlice(g, &.{ 1, 0, @intCast(t.new.len) });
                    try b.appendSlice(g, t.new);
                    w.run_at = ra;
                    w.run_block = t.id;
                    w.run_next = t.at + @as(u32, @intCast(t.new.len));
                    return;
                }
                const id = try w.ref(t.id);
                try w.head(.text);
                try putVar(g, b, id);
                try putVar(g, b, t.at);
                try putVar(g, b, t.old.len);
                try putVar(g, b, t.new.len);
                try b.appendSlice(g, t.new);
                try putStyles(g, b, t.new_st);
            },
            .insert => |x| {
                const id = try w.ref(x.block.id);
                try w.head(.insert);
                try putVar(g, b, x.index);
                try putVar(g, b, id);
                try putAttrs(g, b, x.block.attrs);
                try putVar(g, b, x.block.text.len);
                try b.appendSlice(g, x.block.text);
                try putStyles(g, b, x.block.styles);
            },
            .remove => |x| {
                try w.head(.remove);
                try putVar(g, b, x.index);
            },
            .attrs => |a| {
                const id = try w.ref(a.id);
                try w.head(.attrs);
                try putVar(g, b, id);
                try putAttrs(g, b, a.new);
            },
            .add_stroke => |s| {
                const id = try w.ref(s.stroke.id);
                const blk = try w.ref(s.stroke.block);
                try w.head(.add_stroke);
                try putVar(g, b, id);
                try putVar(g, b, blk);
                const inv = 1 / d.ink_scale;
                try putF32(g, b, s.stroke.x * inv);
                try putF32(g, b, s.stroke.y * inv);
                // a colour of its own: the tool's top bit, then red, green and blue
                if (s.stroke.color.rgb()) |v| {
                    try b.appendSlice(g, &.{ @backingInt(s.stroke.tool) | 0x80, v[0], v[1], v[2] });
                } else try b.appendSlice(g, &.{ @backingInt(s.stroke.tool), @intCast(@backingInt(s.stroke.color)) });
                try putF32(g, b, s.stroke.width * inv);
                try putVar(g, b, w.stroke_ms);
                w.stroke_ms = 0;
                if (d.ink_scale == 1) {
                    try encodePoints(g, b, s.stroke.points);
                } else {
                    const up = try g.dupe(doc.Point, s.stroke.points);
                    defer g.free(up);
                    for (up) |*p| {
                        p.x *= inv;
                        p.y *= inv;
                    }
                    try encodePoints(g, b, up);
                }
            },
            .del_stroke => |s| {
                const id = try w.ref(s.stroke.id);
                try w.head(.del_stroke);
                try putVar(g, b, id);
            },
            .add_box, .del_box => {},
            .pin => |p| {
                const id = try w.ref(p.id);
                const blk = try w.ref(p.new_block);
                try w.head(.pin);
                try putVar(g, b, id);
                try putVar(g, b, blk);
                try putF32(g, b, p.new_x / d.ink_scale);
                try putF32(g, b, p.new_y / d.ink_scale);
            },
        }
    }

    fn snapshot(w: *Writer, json: []const u8) !void {
        var bound = c.compressBound(json.len);
        const z = try w.gpa.alloc(u8, bound);
        defer w.gpa.free(z);
        if (c.compress2(z.ptr, &bound, json.ptr, json.len, 6) != c.Z_OK) return error.Deflate;
        try w.head(.snapshot);
        try putVar(w.gpa, &w.buf, json.len);
        try putVar(w.gpa, &w.buf, bound);
        try w.buf.appendSlice(w.gpa, z[0..bound]);
    }

    /// Appends what was recorded to `dir`/tape.lkt, ending with a sync record for the note
    /// as saved (hash `saved`). One write; nothing happens when nothing was recorded.
    pub fn flush(w: *Writer, dir: []const u8, saved: u64) void {
        if (w.buf.items.len == 0) return;
        defer w.buf.clearRetainingCapacity();
        w.run_at = null;
        var sync: [17]u8 = undefined;
        sync[0] = @backingInt(Kind.sync);
        std.mem.writeInt(u64, sync[1..9], saved, .little);
        std.mem.writeInt(u64, sync[9..17], @bitCast(sys.wallMs()), .little);
        w.buf.appendSlice(w.gpa, &sync) catch return;
        var pb: [4096]u8 = undefined;
        const p = std.fmt.bufPrintSentinel(&pb, "{s}/" ++ file_name, .{dir}, 0) catch return;
        const fd = c.open(p.ptr, c.O_WRONLY | c.O_CREAT | c.O_APPEND | c.O_CLOEXEC, @as(c_uint, 0o644));
        if (fd < 0) {
            w.need_snapshot = true;
            return;
        }
        defer _ = c.close(fd);
        if (c.lseek(fd, 0, c.SEEK_END) == 0) _ = c.write(fd, magic, magic.len);
        var off: usize = 0;
        while (off < w.buf.items.len) {
            const n = c.write(fd, w.buf.items.ptr + off, w.buf.items.len - off);
            if (n <= 0) {
                // a torn tape: the next session starts from a snapshot
                w.need_snapshot = true;
                w.started = false;
                return;
            }
            off += @intCast(n);
        }
    }
};

// ---------------------------------------------------------------- reading

pub const Event = struct {
    /// wall time (ms)
    t: i64,
    /// time with long pauses squeezed out (ms): what the scrubber and playback use
    act: i64,
    /// offset of the record (its kind byte)
    off: u32,
    /// where this record's segment starts in `ids`
    seg: u32,
    kind: Kind,
    /// which insert of a typing run
    sub: u8 = 0,
};

/// Long pauses count as this much in replay.
const gap_cap: i64 = 1200;

/// A note's tape loaded for replay: the bytes, an index of events, the id table, and the
/// document at the current event, rebuilt from checkpoints when moving backwards.
pub const Replay = struct {
    gpa: std.mem.Allocator,
    data: []u8,
    events: std.ArrayList(Event) = .empty,
    ids: std.ArrayList(u64) = .empty,
    /// the document after `cur` events (the caller's, shown while replaying)
    d: *doc.Doc,
    /// versions for rebuilt documents, so cached layouts of another moment never match
    vgen: u64 = 1 << 40,
    cur: usize = 0,
    /// deflated JSON of the document after event `at`
    ckpts: std.ArrayList(struct { at: usize, json_len: usize, z: []u8 }) = .empty,
    every: usize = 512,
    pts: std.ArrayList(doc.Point) = .empty,
    scratch: std.ArrayList(doc.St) = .empty,
    ink: f32 = 1,

    /// Loads the tape of the note in `dir`; `target` (an empty document) becomes the note as
    /// it is at the end of the tape.
    pub fn load(gpa: std.mem.Allocator, dir: []const u8, target: *doc.Doc) !Replay {
        var pb: [4096]u8 = undefined;
        const p = try std.fmt.bufPrint(&pb, "{s}/" ++ file_name, .{dir});
        const data = try sys.readFile(gpa, p, 1 << 30);
        var rp: Replay = .{ .gpa = gpa, .data = data, .d = target };
        errdefer rp.deinit();
        try rp.index();
        if (rp.events.items.len == 0) return error.Empty;
        rp.every = @max(512, rp.events.items.len / 24);
        // start at the end (the note as it is); checkpoints fall out of this first pass
        try rp.seek(rp.events.items.len);
        return rp;
    }

    pub fn deinit(rp: *Replay) void {
        for (rp.ckpts.items) |k| rp.gpa.free(k.z);
        rp.ckpts.deinit(rp.gpa);
        rp.events.deinit(rp.gpa);
        rp.ids.deinit(rp.gpa);
        rp.pts.deinit(rp.gpa);
        rp.scratch.deinit(rp.gpa);
        rp.gpa.free(rp.data);
    }

    /// One pass over the bytes: events, times and ids (payloads are skipped, not built).
    fn index(rp: *Replay) !void {
        if (rp.data.len < magic.len or !std.mem.eql(u8, rp.data[0..magic.len], magic)) return error.Format;
        var r: Reader = .{ .b = rp.data, .i = magic.len };
        var t: i64 = 0;
        var act: i64 = 0;
        var seg: u32 = 0;
        var started = false;
        while (r.i < r.b.len) {
            if (r.b.len - r.i >= 12 and std.mem.eql(u8, r.b[r.i..][0..4], &seg_marker)) {
                r.i += 4;
                const nt: i64 = @bitCast(try r.u64f());
                if (started) act +|= @min(gap_cap, @max(0, nt -| t));
                t = nt;
                started = true;
                seg = @intCast(rp.ids.items.len);
                continue;
            }
            const at = r.i;
            const kind: Kind = @fromBackingInt(@intCast(try r.byte()));
            if (kind == .sync) {
                _ = try r.bytes(16);
                continue;
            }
            const dt: i64 = @intCast(@min(try r.varint(), 1 << 40));
            t +|= dt;
            act +|= @min(dt, gap_cap);
            if (kind == .run) {
                runIndex(&r, rp, at, seg, &t, &act) catch {
                    const next = std.mem.indexOfPos(u8, r.b, at + 1, &seg_marker) orelse break;
                    r.i = next;
                };
                continue;
            }
            skip(&r, kind, rp) catch {
                // a torn record: resume at the next segment, if any
                const next = std.mem.indexOfPos(u8, r.b, at + 1, &seg_marker) orelse break;
                r.i = next;
                continue;
            };
            if (kind == .def_id) continue;
            try rp.events.append(rp.gpa, .{ .t = t, .act = act, .off = @intCast(at), .seg = seg, .kind = kind });
        }
        // each change gets its own instant (changes within one ms would otherwise share a
        // position, and stepping or seeking could not tell them apart)
        const ev = rp.events.items;
        if (ev.len > 1) for (1..ev.len) |i| {
            ev[i].act = @max(ev[i].act, ev[i - 1].act +| 1);
        };
    }

    /// A typing run: one event per insert, each at its own time.
    fn runIndex(r: *Reader, rp: *Replay, at: usize, seg: u32, t: *i64, act: *i64) !void {
        _ = try r.varint();
        _ = try r.varint();
        const n = try r.byte();
        var i: u8 = 0;
        while (i < n) : (i += 1) {
            if (i > 0) {
                const dt: i64 = @intCast(@min(try r.varint(), 1 << 40));
                t.* +|= dt;
                act.* +|= @min(dt, gap_cap);
            } else _ = try r.byte();
            _ = try r.bytes(try r.byte());
            try rp.events.append(rp.gpa, .{ .t = t.*, .act = act.*, .off = @intCast(at), .seg = seg, .kind = .run, .sub = i });
        }
    }

    fn skip(r: *Reader, kind: Kind, rp: *Replay) !void {
        switch (kind) {
            .def_id => try rp.ids.append(rp.gpa, try r.u64f()),
            .text => {
                _ = try r.varint();
                _ = try r.varint();
                _ = try r.varint();
                const n = try r.varint();
                _ = try r.bytes(n);
                try skipStyles(r, n);
            },
            .insert => {
                _ = try r.varint();
                _ = try r.varint();
                _ = try getAttrs(r);
                const n = try r.varint();
                _ = try r.bytes(n);
                try skipStyles(r, n);
            },
            .remove => _ = try r.varint(),
            .attrs => {
                _ = try r.varint();
                _ = try getAttrs(r);
            },
            .add_stroke => {
                _ = try r.varint();
                _ = try r.varint();
                _ = try r.bytes(10);
                _ = try r.f32v();
                _ = try r.varint();
                const n = try r.varint();
                var k: u64 = 0;
                while (k < n * 3) : (k += 1) _ = try r.varint();
            },
            .del_stroke => _ = try r.varint(),
            .pin => {
                _ = try r.varint();
                _ = try r.varint();
                _ = try r.bytes(8);
            },
            .snapshot => {
                _ = try r.varint();
                _ = try r.bytes(try r.varint());
            },
            else => return error.Bad,
        }
    }

    fn skipStyles(r: *Reader, n: u64) !void {
        switch (try r.byte()) {
            0 => {},
            1 => _ = try r.byte(),
            2 => _ = try r.bytes(n),
            else => return error.Bad,
        }
    }

    fn id(rp: *const Replay, e: Event, idx: u64) !u64 {
        const i = e.seg + idx;
        if (i >= rp.ids.items.len) return error.Bad;
        return rp.ids.items[@intCast(i)];
    }

    /// The document after the first `k` events.
    pub fn seek(rp: *Replay, k_in: usize) !void {
        const k = @min(k_in, rp.events.items.len);
        if (k < rp.cur) {
            // back to the newest checkpoint at or before k (or the start)
            var best: ?usize = null;
            for (rp.ckpts.items, 0..) |ck, i| if (ck.at <= k) {
                best = i;
            };
            rp.d.deinit();
            rp.d.* = doc.Doc.init(rp.gpa);
            rp.d.ink_scale = rp.ink;
            rp.cur = 0;
            if (best) |bi| {
                const ck = rp.ckpts.items[bi];
                const json = try rp.gpa.alloc(u8, ck.json_len);
                defer rp.gpa.free(json);
                var n: c_ulong = ck.json_len;
                if (c.uncompress(json.ptr, &n, ck.z.ptr, ck.z.len) != c.Z_OK) return error.Inflate;
                const nd = try @import("store.zig").Store.parse(rp.gpa, json[0..n]);
                rp.d.deinit();
                rp.d.* = nd;
                rp.d.rescaleInk(rp.ink);
                rp.renumber();
                rp.cur = ck.at;
            }
        }
        while (rp.cur < k) {
            try rp.apply(rp.events.items[rp.cur]);
            rp.cur += 1;
            if (rp.cur % rp.every == 0) try rp.checkpoint();
        }
    }

    /// Fresh version numbers for a rebuilt document (layout caches key on them).
    fn renumber(rp: *Replay) void {
        rp.vgen += 1 << 20;
        rp.d.version = rp.vgen;
        for (rp.d.blocks.items, 0..) |*b, i| b.version = @truncate(rp.vgen + i * 4096);
        rp.d.ink_version +%= 1 << 20;
    }

    fn checkpoint(rp: *Replay) !void {
        for (rp.ckpts.items) |ck| if (ck.at == rp.cur) return;
        const json = try @import("store.zig").Store.serialize(rp.gpa, rp.d, 0, 0, false);
        defer rp.gpa.free(json);
        var bound = c.compressBound(json.len);
        const z = try rp.gpa.alloc(u8, bound);
        errdefer rp.gpa.free(z);
        // fast level: checkpoints are made while scrubbing
        if (c.compress2(z.ptr, &bound, json.ptr, json.len, 1) != c.Z_OK) return error.Deflate;
        const zz = try rp.gpa.realloc(z, bound);
        try rp.ckpts.append(rp.gpa, .{ .at = rp.cur, .json_len = json.len, .z = zz });
    }

    /// A stroke event's points and drawing time (for drawing it partly during playback).
    pub fn strokeOf(rp: *Replay, e: Event) !struct { s: doc.SavedStroke, ms: u32 } {
        var r: Reader = .{ .b = rp.data, .i = e.off + 1 };
        _ = try r.varint();
        const sid = try rp.id(e, try r.varint());
        const blk = try rp.id(e, try r.varint());
        const x = try r.f32v();
        const y = try r.f32v();
        const tb = try r.byte();
        const tool = std.enums.fromInt(doc.Tool, tb & 0x7f) orelse .pen;
        const Ink = @FieldType(doc.SavedStroke, "color");
        const color: Ink = if (tb & 0x80 != 0) .custom(.{ try r.byte(), try r.byte(), try r.byte() }) else blk: {
            const v = try r.byte();
            break :blk if (v <= @backingInt(Ink.yellow)) @fromBackingInt(@as(u32, v)) else .ink;
        };
        const width = try r.f32v();
        const ms = try r.u32v();
        try decodePoints(rp.gpa, &r, &rp.pts);
        return .{ .s = .{ .id = sid, .block = blk, .x = x, .y = y, .tool = tool, .color = color, .width = width, .points = rp.pts.items }, .ms = ms };
    }

    fn apply(rp: *Replay, e: Event) !void {
        var r: Reader = .{ .b = rp.data, .i = e.off + 1 };
        _ = try r.varint();
        const d = rp.d;
        switch (e.kind) {
            .text => {
                const bid = try rp.id(e, try r.varint());
                const at = try r.u32v();
                const del = try r.u32v();
                const n = try r.u32v();
                const new = try r.bytes(n);
                const st = try getStyles(&r, n, &rp.scratch, rp.gpa);
                const bi = d.indexOf(bid) orelse return;
                const b = &d.blocks.items[bi];
                if (at > b.text.items.len or del > b.text.items.len - at) return;
                d.replayOp(.{ .text = .{ .id = bid, .at = at, .old = b.text.items[at .. at + del], .old_st = b.styles.items[at .. at + del], .new = @constCast(new), .new_st = @constCast(st) } });
            },
            .run => {
                const bid = try rp.id(e, try r.varint());
                var at = try r.u32v();
                const n = try r.byte();
                if (e.sub >= n) return error.Bad;
                var i: u8 = 0;
                while (true) : (i += 1) {
                    if (i > 0) _ = try r.varint() else _ = try r.byte();
                    const txt = try r.bytes(try r.byte());
                    if (i == e.sub) {
                        const bi = d.indexOf(bid) orelse return;
                        const b = &d.blocks.items[bi];
                        if (at > b.text.items.len) return;
                        rp.scratch.clearRetainingCapacity();
                        try rp.scratch.appendNTimes(rp.gpa, 0, txt.len);
                        d.replayOp(.{ .text = .{ .id = bid, .at = at, .old = b.text.items[at..at], .old_st = b.styles.items[at..at], .new = @constCast(txt), .new_st = rp.scratch.items } });
                        return;
                    }
                    at += @intCast(txt.len);
                }
            },
            .insert => {
                const at_i = try r.u32v();
                const bid = try rp.id(e, try r.varint());
                const attrs = try getAttrs(&r);
                const n = try r.u32v();
                const txt = try r.bytes(n);
                const st = try getStyles(&r, n, &rp.scratch, rp.gpa);
                d.replayOp(.{ .insert = .{ .index = at_i, .block = .{ .id = bid, .attrs = attrs, .text = @constCast(txt), .styles = @constCast(st) } } });
            },
            .remove => {
                const at_i = try r.u32v();
                if (at_i >= d.blocks.items.len) return;
                d.replayOp(.{ .remove = .{ .index = at_i, .block = undefined } });
            },
            .attrs => {
                const bid = try rp.id(e, try r.varint());
                const a = try getAttrs(&r);
                d.replayOp(.{ .attrs = .{ .id = bid, .old = a, .new = a } });
            },
            .add_stroke => {
                var s = try rp.strokeOf(e);
                if (rp.ink != 1) {
                    s.s.x *= rp.ink;
                    s.s.y *= rp.ink;
                    s.s.width *= rp.ink;
                    for (s.s.points) |*p| {
                        p.x *= rp.ink;
                        p.y *= rp.ink;
                    }
                }
                d.replayOp(.{ .add_stroke = .{ .stroke = s.s } });
            },
            .del_stroke => {
                const sid = try rp.id(e, try r.varint());
                d.replayOp(.{ .del_stroke = .{ .stroke = .{ .id = sid, .block = 0, .x = 0, .y = 0, .tool = .pen, .color = .ink, .width = 0, .points = &.{} } } });
            },
            .pin => {
                const sid = try rp.id(e, try r.varint());
                const blk = try rp.id(e, try r.varint());
                const x = try r.f32v();
                const y = try r.f32v();
                d.replayOp(.{ .pin = .{ .id = sid, .old_block = blk, .old_x = x * rp.ink, .old_y = y * rp.ink, .new_block = blk, .new_x = x * rp.ink, .new_y = y * rp.ink } });
            },
            .snapshot => {
                const raw_len = try r.varint();
                const zl = try r.varint();
                const z = try r.bytes(zl);
                if (raw_len > 1 << 28) return error.Bad;
                const json = try rp.gpa.alloc(u8, raw_len);
                defer rp.gpa.free(json);
                var n: c_ulong = raw_len;
                if (c.uncompress(json.ptr, &n, z.ptr, z.len) != c.Z_OK) return error.Inflate;
                const nd = try @import("store.zig").Store.parse(rp.gpa, json[0..n]);
                rp.d.deinit();
                rp.d.* = nd;
                rp.d.rescaleInk(rp.ink);
                rp.renumber();
            },
            else => {},
        }
    }

    /// The last event at or before active time `act`, as a count of events applied.
    pub fn countAt(rp: *const Replay, act: i64) usize {
        var lo: usize = 0;
        var hi: usize = rp.events.items.len;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            if (rp.events.items[mid].act <= act) lo = mid + 1 else hi = mid;
        }
        return lo;
    }

    pub fn length(rp: *const Replay) i64 {
        return if (rp.events.items.len == 0) 0 else rp.events.items[rp.events.items.len - 1].act;
    }

    /// Bytes held in memory (tape, index, checkpoints, document text).
    pub fn memory(rp: *const Replay) usize {
        var n = rp.data.len + rp.events.capacity * @sizeOf(Event) + rp.ids.capacity * 8;
        for (rp.ckpts.items) |k| n += k.z.len;
        return n;
    }
};

test "points round trip through the predictor" {
    const gpa = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    var pts: [200]doc.Point = undefined;
    for (&pts, 0..) |*p, i| {
        const t: f32 = @floatFromInt(i);
        p.* = .{ .x = 100 + t * 2.5 + @sin(t * 0.1) * 30, .y = 50 + @cos(t * 0.07) * 40, .p = 0.4 + 0.3 * @sin(t * 0.05) };
    }
    try encodePoints(gpa, &out, &pts);
    // a smooth stroke: well under 5 bytes a point (the note file's own encoding)
    try std.testing.expect(out.items.len < pts.len * 4);
    var r: Reader = .{ .b = out.items };
    var back: std.ArrayList(doc.Point) = .empty;
    defer back.deinit(gpa);
    try decodePoints(gpa, &r, &back);
    try std.testing.expectEqual(pts.len, back.items.len);
    for (pts, back.items) |a, b| {
        try std.testing.expectApproxEqAbs(a.x, b.x, 0.04);
        try std.testing.expectApproxEqAbs(a.y, b.y, 0.04);
        try std.testing.expectApproxEqAbs(a.p, b.p, 0.01);
    }
}

test "zigzag" {
    for ([_]i64{ 0, 1, -1, 63, -64, 1 << 40, -(1 << 40) }) |v| try std.testing.expectEqual(v, zag(zig(v)));
}
