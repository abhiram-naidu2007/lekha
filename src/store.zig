//! Notes on disk: plain files you can read without lekha.
//!
//!   ~/Documents/Notes/                (or $LEKHA_DIR)
//!     Ideas/                          a folder is a directory
//!       Flight plan.lekha/            a note is a directory (images go next to it later)
//!         note.json                   blocks, styles, ink (points base64, 5 bytes a point)
//!     .trash/                         deleted notes, restorable by moving them back
//!
//! Saves are atomic (temp file, fsync, rename). A note is renamed once, from untitled-… to its
//! title, the first time it is saved with one; after that its directory name never changes.
const std = @import("std");
const sys = @import("sys.zig");
const doc = @import("doc.zig");
const ink = @import("ink.zig");
const theme = @import("theme.zig");

pub const Meta = struct {
    dir: []u8,
    folder: []u8,
    title: []u8,
    preview: []u8,
    /// lower-cased plain text for search
    search: []u8,
    modified: i64,
    created: i64,
    pinned: bool = false,
    strokes: u32 = 0,

    fn free(m: *Meta, gpa: std.mem.Allocator) void {
        gpa.free(m.dir);
        gpa.free(m.folder);
        gpa.free(m.title);
        gpa.free(m.preview);
        gpa.free(m.search);
    }
};

pub const Store = struct {
    gpa: std.mem.Allocator,
    root: []u8,
    notes: std.ArrayList(Meta) = .empty,
    folders: std.ArrayList([]u8) = .empty,

    pub fn init(gpa: std.mem.Allocator, root_override: ?[]const u8) !Store {
        const root = if (root_override) |r| try gpa.dupe(u8, r) else if (sys.getenv("LEKHA_DIR")) |r| try gpa.dupe(u8, r) else blk: {
            const home = sys.getenv("HOME") orelse return error.NoHome;
            break :blk try std.fmt.allocPrint(gpa, "{s}/Documents/Notes", .{home});
        };
        try sys.makePath(root);
        var s: Store = .{ .gpa = gpa, .root = root };
        try s.scan();
        return s;
    }

    pub fn deinit(s: *Store) void {
        s.clear();
        s.notes.deinit(s.gpa);
        s.folders.deinit(s.gpa);
        s.gpa.free(s.root);
    }

    fn clear(s: *Store) void {
        for (s.notes.items) |*m| m.free(s.gpa);
        s.notes.clearRetainingCapacity();
        for (s.folders.items) |f| s.gpa.free(f);
        s.folders.clearRetainingCapacity();
    }

    pub fn scan(s: *Store) !void {
        s.clear();
        try s.walk("", 0);
        s.sort();
    }

    fn walk(s: *Store, rel: []const u8, depth: u32) !void {
        if (depth > 6) return;
        const abs = try s.join(rel);
        defer s.gpa.free(abs);
        const entries = sys.listDir(s.gpa, abs) catch return;
        defer sys.freeEntries(s.gpa, entries);
        for (entries) |e| {
            if (!e.dir) continue;
            const sub = if (rel.len == 0) try s.gpa.dupe(u8, e.name) else try std.fmt.allocPrint(s.gpa, "{s}/{s}", .{ rel, e.name });
            if (std.mem.endsWith(u8, e.name, ".lekha")) {
                defer s.gpa.free(sub);
                const dir = try s.join(sub);
                if (s.readMeta(dir, rel)) |m| {
                    try s.notes.append(s.gpa, m);
                } else |_| s.gpa.free(dir);
            } else {
                try s.folders.append(s.gpa, sub);
                try s.walk(sub, depth + 1);
            }
        }
    }

    pub fn sort(s: *Store) void {
        std.mem.sort(Meta, s.notes.items, {}, struct {
            fn lt(_: void, a: Meta, b: Meta) bool {
                if (a.pinned != b.pinned) return a.pinned;
                return a.modified > b.modified;
            }
        }.lt);
        std.mem.sort([]u8, s.folders.items, {}, struct {
            fn lt(_: void, a: []u8, b: []u8) bool {
                return std.ascii.lessThanIgnoreCase(a, b);
            }
        }.lt);
    }

    fn join(s: *Store, rel: []const u8) ![]u8 {
        return if (rel.len == 0) s.gpa.dupe(u8, s.root) else std.fmt.allocPrint(s.gpa, "{s}/{s}", .{ s.root, rel });
    }

    /// Reads just what the note list needs. `dir` is taken over by the returned Meta.
    fn readMeta(s: *Store, dir: []u8, folder: []const u8) !Meta {
        var d = try s.load(dir);
        defer d.deinit();
        var m: Meta = .{ .dir = dir, .folder = try s.gpa.dupe(u8, folder), .title = &.{}, .preview = &.{}, .search = &.{}, .modified = 0, .created = 0 };
        errdefer s.gpa.free(m.folder);
        try s.fill(&m, &d);
        const info = try s.readHeader(dir);
        m.modified = info.modified;
        m.created = info.created;
        m.pinned = info.pinned;
        return m;
    }

    /// Title, preview and search text from a document.
    fn fill(s: *Store, m: *Meta, d: *const doc.Doc) !void {
        s.gpa.free(m.title);
        s.gpa.free(m.preview);
        s.gpa.free(m.search);
        m.title = try s.gpa.dupe(u8, d.title());
        var prev: std.ArrayList(u8) = .empty;
        var past_title = false;
        for (d.blocks.items) |b| {
            const t = std.mem.trim(u8, b.text.items, " \t");
            if (t.len == 0) continue;
            if (!past_title) {
                past_title = true;
                continue;
            }
            if (prev.items.len > 0) try prev.append(s.gpa, ' ');
            try prev.appendSlice(s.gpa, t);
            if (prev.items.len > 160) break;
        }
        m.preview = try prev.toOwnedSlice(s.gpa);
        const plain = try d.plain(s.gpa);
        for (plain) |*ch| ch.* = std.ascii.toLower(ch.*);
        m.search = plain;
        m.strokes = @intCast(d.strokes.items.len);
    }

    const Header = struct { modified: i64 = 0, created: i64 = 0, pinned: bool = false };

    fn readHeader(s: *Store, dir: []const u8) !Header {
        const p = try std.fmt.allocPrint(s.gpa, "{s}/note.json", .{dir});
        defer s.gpa.free(p);
        const data = try sys.readFile(s.gpa, p, 64 << 20);
        defer s.gpa.free(data);
        const v = try std.json.parseFromSlice(std.json.Value, s.gpa, data, .{});
        defer v.deinit();
        var h: Header = .{};
        if (v.value != .object) return h;
        if (v.value.object.get("modified")) |x| if (x == .integer) {
            h.modified = x.integer;
        };
        if (v.value.object.get("created")) |x| if (x == .integer) {
            h.created = x.integer;
        };
        if (v.value.object.get("pinned")) |x| if (x == .bool) {
            h.pinned = x.bool;
        };
        return h;
    }

    // ------------------------------------------------------------ load

    pub fn load(s: *Store, dir: []const u8) !doc.Doc {
        const p = try std.fmt.allocPrint(s.gpa, "{s}/note.json", .{dir});
        defer s.gpa.free(p);
        const data = try sys.readFile(s.gpa, p, 64 << 20);
        defer s.gpa.free(data);
        return parse(s.gpa, data);
    }

    pub fn parse(gpa: std.mem.Allocator, data: []const u8) !doc.Doc {
        const v = try std.json.parseFromSlice(std.json.Value, gpa, data, .{});
        defer v.deinit();
        var d = doc.Doc.init(gpa);
        errdefer d.deinit();
        if (v.value != .object) return error.Format;
        const obj = v.value.object;
        if (obj.get("blocks")) |bs| if (bs == .array) for (bs.array.items) |bv| {
            if (bv != .object) continue;
            const bo = bv.object;
            var b: doc.Block = .{ .id = hexId(bo.get("id")) orelse sys.newId() };
            if (bo.get("kind")) |k| if (k == .string) {
                b.attrs.kind = std.meta.stringToEnum(doc.Kind, k.string) orelse .p;
            };
            if (bo.get("indent")) |k| if (k == .integer) {
                b.attrs.indent = @intCast(std.math.clamp(k.integer, 0, 8));
            };
            if (bo.get("checked")) |k| if (k == .bool) {
                b.attrs.checked = k.bool;
            };
            const text = if (bo.get("text")) |t| (if (t == .string) t.string else "") else "";
            // only valid UTF-8 enters the document
            if (std.unicode.utf8ValidateSlice(text)) try b.text.appendSlice(gpa, text);
            try b.styles.appendNTimes(gpa, 0, b.text.items.len);
            if (bo.get("styles")) |st| if (st == .array) for (st.array.items) |run| {
                if (run != .array or run.array.items.len != 3) continue;
                const a = run.array.items;
                if (a[0] != .integer or a[1] != .integer or a[2] != .integer) continue;
                const lo: usize = @intCast(std.math.clamp(a[0].integer, 0, @as(i64, @intCast(b.text.items.len))));
                const hi: usize = @intCast(std.math.clamp(a[1].integer, 0, @as(i64, @intCast(b.text.items.len))));
                const bits: u8 = @intCast(std.math.clamp(a[2].integer, 0, 255));
                if (lo < hi) @memset(b.styles.items[lo..hi], bits);
            };
            try d.blocks.append(gpa, b);
        };
        if (d.blocks.items.len == 0) try d.blocks.append(gpa, .{ .id = sys.newId() });
        if (obj.get("strokes")) |ss| if (ss == .array) for (ss.array.items) |sv| {
            if (sv != .object) continue;
            const so = sv.object;
            const enc = if (so.get("points")) |pv| (if (pv == .string) pv.string else "") else "";
            const raw = try gpa.alloc(u8, std.base64.standard.Decoder.calcSizeForSlice(enc) catch continue);
            defer gpa.free(raw);
            std.base64.standard.Decoder.decode(raw, enc) catch continue;
            const pts = try ink.decode(gpa, raw);
            var st: doc.Stroke = .{
                .id = hexId(so.get("id")) orelse sys.newId(),
                .block = hexId(so.get("block")) orelse d.blocks.items[0].id,
                .x = num(so.get("x")),
                .y = num(so.get("y")),
                .width = std.math.clamp(num(so.get("width")), 0.3, 60),
                .points = pts,
            };
            if (so.get("tool")) |t| if (t == .string) {
                st.tool = std.meta.stringToEnum(doc.Tool, t.string) orelse .pen;
            };
            if (so.get("color")) |t| if (t == .string) {
                st.color = theme.Ink.parse(t.string);
            };
            if (d.indexOf(st.block) == null) st.block = d.blocks.items[0].id;
            st.computeBounds();
            try d.strokes.append(gpa, st);
        };
        return d;
    }

    fn hexId(v: ?std.json.Value) ?u64 {
        const s = v orelse return null;
        if (s != .string) return null;
        const id = std.fmt.parseInt(u64, s.string, 16) catch return null;
        return if (id == 0) null else id;
    }

    fn num(v: ?std.json.Value) f32 {
        const x = v orelse return 0;
        return switch (x) {
            .integer => |i| @floatFromInt(i),
            .float => |f| @floatCast(f),
            else => 0,
        };
    }

    // ------------------------------------------------------------ save

    pub fn serialize(gpa: std.mem.Allocator, d: *const doc.Doc, created: i64, modified: i64, pinned: bool) ![]u8 {
        var o: std.ArrayList(u8) = .empty;
        errdefer o.deinit(gpa);
        const w = Writer{ .gpa = gpa, .out = &o };
        try w.raw("{\n  \"lekha\": 1,\n");
        try w.fmt("  \"created\": {d},\n  \"modified\": {d},\n  \"pinned\": {s},\n  \"blocks\": [", .{ created, modified, if (pinned) "true" else "false" });
        for (d.blocks.items, 0..) |b, i| {
            try w.raw(if (i == 0) "\n    {" else ",\n    {");
            try w.fmt("\"id\": \"{x:0>16}\", \"kind\": \"{s}\"", .{ b.id, @tagName(b.attrs.kind) });
            if (b.attrs.indent > 0) try w.fmt(", \"indent\": {d}", .{b.attrs.indent});
            if (b.attrs.kind == .check) try w.fmt(", \"checked\": {s}", .{if (b.attrs.checked) "true" else "false"});
            try w.raw(", \"text\": ");
            try w.string(b.text.items);
            // style runs [start, end, bits]
            var first = true;
            var k: usize = 0;
            while (k < b.styles.items.len) {
                const bits = b.styles.items[k];
                var e = k + 1;
                while (e < b.styles.items.len and b.styles.items[e] == bits) e += 1;
                if (bits != 0) {
                    try w.raw(if (first) ", \"styles\": [" else ", ");
                    first = false;
                    try w.fmt("[{d}, {d}, {d}]", .{ k, e, bits });
                }
                k = e;
            }
            if (!first) try w.raw("]");
            try w.raw("}");
        }
        try w.raw("\n  ],\n  \"strokes\": [");
        for (d.strokes.items, 0..) |s, i| {
            try w.raw(if (i == 0) "\n    {" else ",\n    {");
            try w.fmt("\"id\": \"{x:0>16}\", \"block\": \"{x:0>16}\", \"x\": {d:.2}, \"y\": {d:.2}, \"tool\": \"{s}\", \"color\": \"{s}\", \"width\": {d:.2}, \"points\": \"", .{ s.id, s.block, s.x, s.y, @tagName(s.tool), s.color.name(), s.width });
            const raw = try ink.encode(gpa, s.points);
            defer gpa.free(raw);
            const enc = try gpa.alloc(u8, std.base64.standard.Encoder.calcSize(raw.len));
            defer gpa.free(enc);
            _ = std.base64.standard.Encoder.encode(enc, raw);
            try w.raw(enc);
            try w.raw("\"}");
        }
        try w.raw("\n  ]\n}\n");
        return o.toOwnedSlice(gpa);
    }

    const Writer = struct {
        gpa: std.mem.Allocator,
        out: *std.ArrayList(u8),
        fn raw(w: Writer, s: []const u8) !void {
            try w.out.appendSlice(w.gpa, s);
        }
        fn fmt(w: Writer, comptime f: []const u8, args: anytype) !void {
            const s = try std.fmt.allocPrint(w.gpa, f, args);
            defer w.gpa.free(s);
            try w.out.appendSlice(w.gpa, s);
        }
        fn string(w: Writer, s: []const u8) !void {
            try w.out.append(w.gpa, '"');
            for (s) |ch| switch (ch) {
                '"' => try w.raw("\\\""),
                '\\' => try w.raw("\\\\"),
                '\n' => try w.raw("\\n"),
                '\r' => try w.raw("\\r"),
                '\t' => try w.raw("\\t"),
                0...8, 11, 12, 14...0x1f => try w.fmt("\\u{x:0>4}", .{ch}),
                else => try w.out.append(w.gpa, ch),
            };
            try w.out.append(w.gpa, '"');
        }
    };

    /// Writes the note and refreshes its list entry. Returns the (possibly renamed) entry index.
    pub fn save(s: *Store, index: usize, d: *doc.Doc) !usize {
        var m = &s.notes.items[index];
        const now = sys.wallMs();
        // first save with a title: untitled-xxxx.lekha becomes "Title.lekha"
        const base = std.fs.path.basename(m.dir);
        if (std.mem.startsWith(u8, base, "untitled-") and d.title().len > 0) {
            const parent = std.fs.path.dirname(m.dir) orelse s.root;
            if (s.uniqueDir(parent, d.title())) |nd| {
                if (sys.rename(m.dir, nd)) {
                    s.gpa.free(m.dir);
                    m.dir = nd;
                } else |_| s.gpa.free(nd);
            } else |_| {}
        }
        const data = try serialize(s.gpa, d, if (m.created == 0) now else m.created, now, m.pinned);
        defer s.gpa.free(data);
        const p = try std.fmt.allocPrint(s.gpa, "{s}/note.json", .{m.dir});
        defer s.gpa.free(p);
        try sys.writeAtomic(p, data);
        d.saved_version = d.version;
        m.modified = now;
        if (m.created == 0) m.created = now;
        try s.fill(m, d);
        return index;
    }

    /// A directory name derived from a title, unique in `parent`.
    fn uniqueDir(s: *Store, parent: []const u8, title: []const u8) ![]u8 {
        var name: std.ArrayList(u8) = .empty;
        defer name.deinit(s.gpa);
        for (title) |ch| {
            if (name.items.len >= 60) break;
            switch (ch) {
                '/', '\\', 0...31, ':', '*', '?', '"', '<', '>', '|' => try name.append(s.gpa, ' '),
                else => try name.append(s.gpa, ch),
            }
        }
        // trim to a UTF-8 boundary, spaces and leading dots
        while (name.items.len > 0 and (name.items[name.items.len - 1] & 0xC0) == 0x80) _ = name.pop();
        if (name.items.len > 0 and name.items[name.items.len - 1] >= 0xC0) _ = name.pop();
        var t: []const u8 = std.mem.trim(u8, name.items, " .");
        if (t.len == 0) t = "Note";
        var n: u32 = 1;
        while (n < 1000) : (n += 1) {
            const cand = if (n == 1) try std.fmt.allocPrint(s.gpa, "{s}/{s}.lekha", .{ parent, t }) else try std.fmt.allocPrint(s.gpa, "{s}/{s} {d}.lekha", .{ parent, t, n });
            if (!sys.exists(cand)) return cand;
            s.gpa.free(cand);
        }
        return error.Exists;
    }

    /// A new empty note in `folder` (relative, "" for the root), first in the list.
    pub fn create(s: *Store, folder: []const u8, d: *doc.Doc) !usize {
        const parent = try s.join(folder);
        defer s.gpa.free(parent);
        const dir = try std.fmt.allocPrint(s.gpa, "{s}/untitled-{x:0>8}.lekha", .{ parent, @as(u32, @truncate(sys.newId())) });
        errdefer s.gpa.free(dir);
        try sys.makePath(dir);
        const now = sys.wallMs();
        var m: Meta = .{ .dir = dir, .folder = try s.gpa.dupe(u8, folder), .title = try s.gpa.dupe(u8, ""), .preview = try s.gpa.dupe(u8, ""), .search = try s.gpa.dupe(u8, ""), .modified = now, .created = now };
        const data = try serialize(s.gpa, d, now, now, false);
        defer s.gpa.free(data);
        const p = try std.fmt.allocPrint(s.gpa, "{s}/note.json", .{dir});
        defer s.gpa.free(p);
        sys.writeAtomic(p, data) catch |e| {
            m.free(s.gpa);
            return e;
        };
        try s.notes.insert(s.gpa, 0, m);
        return 0;
    }

    /// Moves a note to .trash (restorable by moving it back).
    pub fn trash(s: *Store, index: usize) !void {
        const m = &s.notes.items[index];
        const tdir = try std.fmt.allocPrint(s.gpa, "{s}/.trash", .{s.root});
        defer s.gpa.free(tdir);
        try sys.makePath(tdir);
        const base = std.fs.path.basename(m.dir);
        const stem = base[0 .. base.len - ".lekha".len];
        const dest = try s.uniqueDir(tdir, stem);
        defer s.gpa.free(dest);
        try sys.rename(m.dir, dest);
        var gone = s.notes.orderedRemove(index);
        gone.free(s.gpa);
    }

    pub fn createFolder(s: *Store, name: []const u8) !void {
        const p = try std.fmt.allocPrint(s.gpa, "{s}/{s}", .{ s.root, name });
        defer s.gpa.free(p);
        try sys.makePath(p);
        try s.folders.append(s.gpa, try s.gpa.dupe(u8, name));
        s.sort();
    }

    /// Does a note match every word of the query? (case-insensitive)
    pub fn matches(m: *const Meta, query: []const u8) bool {
        var it = std.mem.tokenizeScalar(u8, query, ' ');
        while (it.next()) |word| {
            var buf: [256]u8 = undefined;
            const w = buf[0..@min(word.len, buf.len)];
            for (w, 0..) |*ch, i| ch.* = std.ascii.toLower(word[i]);
            if (std.mem.indexOf(u8, m.search, w) == null) return false;
        }
        return true;
    }
};

test "serialize and parse" {
    const gpa = std.testing.allocator;
    var d = try doc.Doc.initEmpty(gpa);
    defer d.deinit();
    d.begin(.{}, .other);
    try d.replace(0, 0, 0, "Title \"quoted\"\n", 0);
    try d.restyle(0, 0, 5, 1, true);
    _ = try d.insertBlock(1, .{ .kind = .check, .checked = true }, "buy milk");
    const pts = [_]doc.Point{ .{ .x = 0, .y = 0, .p = 1 }, .{ .x = 10, .y = 5, .p = 0.5 } };
    try d.addStroke(.{ .id = 7, .block = d.blocks.items[1].id, .x = 3, .y = 4, .tool = .marker, .color = .red, .width = 2, .points = @constCast(&pts) });
    d.commit(.{});
    const json = try Store.serialize(gpa, &d, 1, 2, false);
    defer gpa.free(json);
    var back = try Store.parse(gpa, json);
    defer back.deinit();
    try std.testing.expectEqualStrings("Title \"quoted\"\n", back.blocks.items[0].text.items);
    try std.testing.expectEqual(@as(u8, 1), back.blocks.items[0].styles.items[0]);
    try std.testing.expectEqual(@as(u8, 0), back.blocks.items[0].styles.items[6]);
    try std.testing.expect(back.blocks.items[1].attrs.checked);
    try std.testing.expectEqual(doc.Tool.marker, back.strokes.items[0].tool);
    try std.testing.expectEqual(theme.Ink.red, back.strokes.items[0].color);
    try std.testing.expectEqual(@as(f32, 10), back.strokes.items[0].points[1].x);
}
