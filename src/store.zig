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
const tape_mod = @import("tape.zig");
const doc = @import("doc.zig");
const ink = @import("ink.zig");
const theme = @import("theme.zig");
const saver_mod = @import("saver.zig");
const tags_mod = @import("tags.zig");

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
    /// lower-cased tags, each ending in '\n' ("#research\n#ml/papers\n")
    tags: []u8 = &.{},
    /// links to other notes, one per line: "target (lower-cased)\tthe paragraph around it\n"
    links: []u8 = &.{},
    open_tasks: u32 = 0,
    done_tasks: u32 = 0,
    /// note.json as last read or written by us (the index trusts a matching file)
    stamp: sys.Stamp = .{},
    /// written this session: stamp the file again before the index records it
    restamp: bool = false,

    fn free(m: *Meta, gpa: std.mem.Allocator) void {
        gpa.free(m.dir);
        gpa.free(m.folder);
        gpa.free(m.title);
        gpa.free(m.preview);
        gpa.free(m.search);
        gpa.free(m.tags);
        gpa.free(m.links);
    }

    pub fn hasTag(m: *const Meta, tag: []const u8) bool {
        // "#a" matches #a and the tags nested in it (#a/b), never #ab
        var it = std.mem.splitScalar(u8, m.tags, '\n');
        while (it.next()) |t| {
            if (t.len == 0) continue;
            if (std.mem.eql(u8, t, tag)) return true;
            if (t.len > tag.len and std.mem.startsWith(u8, t, tag) and t[tag.len] == '/') return true;
        }
        return false;
    }

    pub fn linksTo(m: *const Meta, target: []const u8) bool {
        var it = std.mem.splitScalar(u8, m.links, '\n');
        while (it.next()) |l| {
            const tab = std.mem.indexOfScalar(u8, l, '\t') orelse l.len;
            if (std.mem.eql(u8, l[0..tab], target)) return true;
        }
        return false;
    }
};

pub const Order = enum { edited, created, title };

pub const Store = struct {
    gpa: std.mem.Allocator,
    root: []u8,
    notes: std.ArrayList(Meta) = .empty,
    folders: std.ArrayList([]u8) = .empty,
    order: Order = .edited,
    /// background writer; null writes synchronously (tests, headless runs)
    saver: ?*saver_mod.Saver = null,
    /// the list changed since the index was written
    index_dirty: bool = false,
    /// the index read at start, by note directory (relative to the root)
    cache: std.StringHashMapUnmanaged(Meta) = .empty,
    cache_data: []u8 = &.{},
    /// notes read in full by the last scan (the rest came from the index)
    parsed: u32 = 0,
    /// hashes of the note.json last loaded and last saved (the tape checks it follows on)
    loaded_hash: u64 = 0,
    saved_hash: u64 = 0,

    pub fn defaultRoot(buf: []u8) []const u8 {
        if (sys.getenv("LEKHA_DIR")) |r| return std.fmt.bufPrint(buf, "{s}", .{r}) catch "";
        const home = sys.getenv("HOME") orelse "/tmp";
        return std.fmt.bufPrint(buf, "{s}/Documents/Notes", .{home}) catch "";
    }

    /// Moves a note directory made elsewhere (a quick note) into the root and lists it first.
    pub fn adoptDir(s: *Store, src: []const u8) !usize {
        const base = std.fs.path.basename(src);
        if (!std.mem.endsWith(u8, base, ".lekha")) return error.NotFound;
        const dest = try s.uniqueDir(s.root, base[0 .. base.len - ".lekha".len]);
        sys.rename(src, dest) catch |e| {
            s.gpa.free(dest);
            return e;
        };
        var mk: [4200]u8 = undefined;
        if (std.fmt.bufPrint(&mk, "{s}/.deleted", .{dest})) |mp| sys.removeFile(mp) catch {} else |_| {}
        const m = s.readMeta(dest, "") catch |e| {
            s.gpa.free(dest);
            return e;
        };
        try s.notes.insert(s.gpa, 0, m);
        s.index_dirty = true;
        return 0;
    }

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
        if (s.index_dirty) {
            if (s.saver) |sv| sv.flush();
            s.writeIndex() catch |e| std.log.warn("cannot write the notes index: {s}", .{@errorName(e)});
        }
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
        s.readIndex();
        defer s.dropIndex();
        try s.walk("", 0);
        s.sort();
        // notes read in full this time are cached for the next start
        if (s.index_dirty) s.writeIndex() catch |e| std.log.warn("cannot write the notes index: {s}", .{@errorName(e)});
    }

    // ------------------------------------------------------------ index
    //
    // .lekha-index in the root keeps every note's list data (title, preview, search text, tags,
    // links, tasks), so a start reads one file and stats each note.json instead of parsing every
    // note. A note whose file changed (time or size) is read again. Any doubt: no index.

    const index_magic = "LKIX0001";

    fn indexPath(s: *Store, buf: []u8) ![]u8 {
        return std.fmt.bufPrint(buf, "{s}/.lekha-index", .{s.root});
    }

    fn readIndex(s: *Store) void {
        var pb: [4096]u8 = undefined;
        const p = s.indexPath(&pb) catch return;
        const data = sys.readFile(s.gpa, p, 1 << 30) catch return;
        s.cache_data = data;
        s.parseIndex() catch {
            s.dropIndex();
            s.index_dirty = true;
        };
    }

    fn parseIndex(s: *Store) !void {
        var r: Reader = .{ .data = s.cache_data };
        if (!std.mem.eql(u8, try r.bytes(index_magic.len), index_magic)) return error.Format;
        const n = try r.int(u32);
        try s.cache.ensureTotalCapacity(s.gpa, n);
        for (0..n) |_| {
            var m: Meta = .{ .dir = &.{}, .folder = &.{}, .title = &.{}, .preview = &.{}, .search = &.{}, .modified = 0, .created = 0 };
            m.stamp.mtime_ns = try r.int(i64);
            m.stamp.size = try r.int(u64);
            m.modified = try r.int(i64);
            m.created = try r.int(i64);
            m.pinned = (try r.int(u8)) != 0;
            m.strokes = try r.int(u32);
            m.open_tasks = try r.int(u32);
            m.done_tasks = try r.int(u32);
            const rel = try r.str();
            m.folder = @constCast(try r.str());
            m.title = @constCast(try r.str());
            m.preview = @constCast(try r.str());
            m.search = @constCast(try r.str());
            m.tags = @constCast(try r.str());
            m.links = @constCast(try r.str());
            s.cache.putAssumeCapacity(rel, m);
        }
        if (r.i != r.data.len) return error.Format;
    }

    fn dropIndex(s: *Store) void {
        s.cache.deinit(s.gpa);
        s.cache = .empty;
        s.gpa.free(s.cache_data);
        s.cache_data = &.{};
    }

    const Reader = struct {
        data: []const u8,
        i: usize = 0,
        fn bytes(r: *Reader, n: usize) ![]const u8 {
            if (n > r.data.len - r.i) return error.Format;
            defer r.i += n;
            return r.data[r.i .. r.i + n];
        }
        fn int(r: *Reader, T: type) !T {
            return std.mem.readInt(T, (try r.bytes(@sizeOf(T)))[0..@sizeOf(T)], .little);
        }
        fn str(r: *Reader) ![]const u8 {
            return r.bytes(try r.int(u32));
        }
    };

    fn writeIndex(s: *Store) !void {
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(s.gpa);
        const W = struct {
            fn int(o: *std.ArrayList(u8), gpa: std.mem.Allocator, T: type, v: T) !void {
                var b: [@sizeOf(T)]u8 = undefined;
                std.mem.writeInt(T, &b, v, .little);
                try o.appendSlice(gpa, &b);
            }
            fn str(o: *std.ArrayList(u8), gpa: std.mem.Allocator, t: []const u8) !void {
                try int(o, gpa, u32, @intCast(t.len));
                try o.appendSlice(gpa, t);
            }
        };
        try out.appendSlice(s.gpa, index_magic);
        try W.int(&out, s.gpa, u32, @intCast(s.notes.items.len));
        var pb: [4096]u8 = undefined;
        for (s.notes.items) |*m| {
            if (m.restamp or m.stamp.size == 0) {
                const p = std.fmt.bufPrint(&pb, "{s}/note.json", .{m.dir}) catch continue;
                m.stamp = sys.stamp(p) orelse .{};
                m.restamp = false;
            }
            try W.int(&out, s.gpa, i64, m.stamp.mtime_ns);
            try W.int(&out, s.gpa, u64, m.stamp.size);
            try W.int(&out, s.gpa, i64, m.modified);
            try W.int(&out, s.gpa, i64, m.created);
            try W.int(&out, s.gpa, u8, @intFromBool(m.pinned));
            try W.int(&out, s.gpa, u32, m.strokes);
            try W.int(&out, s.gpa, u32, m.open_tasks);
            try W.int(&out, s.gpa, u32, m.done_tasks);
            try W.str(&out, s.gpa, if (m.dir.len > s.root.len) m.dir[s.root.len + 1 ..] else "");
            try W.str(&out, s.gpa, m.folder);
            try W.str(&out, s.gpa, m.title);
            try W.str(&out, s.gpa, m.preview);
            try W.str(&out, s.gpa, m.search);
            try W.str(&out, s.gpa, m.tags);
            try W.str(&out, s.gpa, m.links);
        }
        const p = try s.indexPath(&pb);
        try sys.writeAtomic(p, out.items);
        s.index_dirty = false;
    }

    /// The cached list data for a note, when its file is unchanged.
    fn fromIndex(s: *Store, rel: []const u8, dir: []u8, folder: []const u8) ?Meta {
        const c_m = s.cache.get(rel) orelse return null;
        var pb: [4096]u8 = undefined;
        const p = std.fmt.bufPrint(&pb, "{s}/note.json", .{dir}) catch return null;
        const st = sys.stamp(p) orelse return null;
        if (st.mtime_ns != c_m.stamp.mtime_ns or st.size != c_m.stamp.size) return null;
        if (!std.mem.eql(u8, c_m.folder, folder)) return null;
        const g = s.gpa;
        var m = c_m;
        m.dir = dir;
        m.folder = g.dupe(u8, c_m.folder) catch return null;
        m.title = g.dupe(u8, c_m.title) catch return null;
        m.preview = g.dupe(u8, c_m.preview) catch return null;
        m.search = g.dupe(u8, c_m.search) catch return null;
        m.tags = g.dupe(u8, c_m.tags) catch return null;
        m.links = g.dupe(u8, c_m.links) catch return null;
        return m;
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
                if (s.fromIndex(sub, dir, rel)) |m| {
                    try s.notes.append(s.gpa, m);
                    continue;
                }
                s.index_dirty = true;
                s.parsed += 1;
                if (s.readMeta(dir, rel)) |m| {
                    try s.notes.append(s.gpa, m);
                } else |_| s.gpa.free(dir);
            } else {
                try s.folders.append(s.gpa, sub);
                try s.walk(sub, depth + 1);
            }
        }
    }

    pub fn setPinned(s: *Store, i: usize, on: bool) !void {
        const m = &s.notes.items[i];
        var pb: [4096]u8 = undefined;
        const p = try std.fmt.bufPrint(&pb, "{s}/note.json", .{m.dir});
        const data = try sys.readFile(s.gpa, p, 256 << 20);
        defer s.gpa.free(data);
        const from: []const u8 = if (on) "\"pinned\": false" else "\"pinned\": true";
        const to: []const u8 = if (on) "\"pinned\": true" else "\"pinned\": false";
        const at = std.mem.indexOf(u8, data[0..@min(data.len, 400)], from) orelse return error.NoHeader;
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(s.gpa);
        try out.appendSlice(s.gpa, data[0..at]);
        try out.appendSlice(s.gpa, to);
        try out.appendSlice(s.gpa, data[at + from.len ..]);
        try sys.writeAtomic(p, out.items);
        m.pinned = on;
        s.index_dirty = true;
    }

    pub fn sort(s: *Store) void {
        std.mem.sort(Meta, s.notes.items, s.order, struct {
            fn lt(order: Order, a: Meta, b: Meta) bool {
                if (a.pinned != b.pinned) return a.pinned;
                switch (order) {
                    .edited => return a.modified > b.modified,
                    .created => return if (a.created != b.created) a.created > b.created else a.modified > b.modified,
                    .title => {
                        const at = if (a.title.len > 0) a.title else "\u{ffff}";
                        const bt = if (b.title.len > 0) b.title else "\u{ffff}";
                        const o = std.ascii.orderIgnoreCase(at, bt);
                        return if (o != .eq) o == .lt else a.modified > b.modified;
                    },
                }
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
        const p = try std.fmt.allocPrint(s.gpa, "{s}/note.json", .{dir});
        defer s.gpa.free(p);
        const st = sys.stamp(p) orelse return error.NotFound;
        const data = try sys.readFile(s.gpa, p, 64 << 20);
        defer s.gpa.free(data);
        var info: Header = .{};
        var d = try parseFull(s.gpa, data, &info);
        defer d.deinit();
        var m: Meta = .{ .dir = dir, .folder = try s.gpa.dupe(u8, folder), .title = &.{}, .preview = &.{}, .search = &.{}, .modified = 0, .created = 0, .stamp = st };
        errdefer s.gpa.free(m.folder);
        try s.fill(&m, &d);
        // a file changed between the stamp and the read is read again next time
        if (data.len != st.size) m.stamp = .{};
        m.modified = info.modified;
        m.created = info.created;
        m.pinned = info.pinned;
        return m;
    }

    /// Title, preview and search text from a document.
    pub fn refill(s: *Store, index: usize, d: *const doc.Doc) void {
        if (index >= s.notes.items.len) return;
        s.fill(&s.notes.items[index], d) catch {};
        s.index_dirty = true;
    }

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
            for (t) |ch| try prev.append(s.gpa, if (ch == '\n' or ch == '\t') ' ' else ch);
            if (prev.items.len > 160) break;
        }
        m.preview = try prev.toOwnedSlice(s.gpa);
        var plain_list: std.ArrayList(u8) = .empty;
        errdefer plain_list.deinit(s.gpa);
        const plain = try d.plain(s.gpa);
        defer s.gpa.free(plain);
        try plain_list.appendSlice(s.gpa, plain);
        for ([_][]const u8{ "pdf.txt", "ink.txt" }) |side| {
            var pb: [4096]u8 = undefined;
            const p = std.fmt.bufPrint(&pb, "{s}/{s}", .{ m.dir, side }) catch continue;
            const extra = sys.readFile(s.gpa, p, 64 << 20) catch continue;
            defer s.gpa.free(extra);
            try plain_list.append(s.gpa, '\n');
            try plain_list.appendSlice(s.gpa, extra);
        }
        for (plain_list.items) |*ch| ch.* = std.ascii.toLower(ch.*);
        m.search = try plain_list.toOwnedSlice(s.gpa);
        m.strokes = @intCast(d.strokes.items.len);
        // tags, links and tasks
        var tags: std.ArrayList(u8) = .empty;
        errdefer tags.deinit(s.gpa);
        var links: std.ArrayList(u8) = .empty;
        errdefer links.deinit(s.gpa);
        m.open_tasks = 0;
        m.done_tasks = 0;
        const link_bit: u8 = 1 << 6;
        const code_bit: u8 = 1 << 4;
        for (d.blocks.items) |*b| {
            if (b.attrs.kind == .check) {
                if (b.attrs.checked) m.done_tasks += 1 else m.open_tasks += 1;
            }
            if (b.attrs.kind != .code) {
                var it: tags_mod.Iter = .{ .text = b.text.items };
                while (it.next()) |r| {
                    if (b.styles.items[r[0]] & code_bit != 0) continue;
                    var low: [128]u8 = undefined;
                    const t = b.text.items[r[0]..@min(r[1], r[0] + 128)];
                    for (t, 0..) |ch, k| low[k] = std.ascii.toLower(ch);
                    var line_buf: [130]u8 = undefined;
                    const line = std.fmt.bufPrint(&line_buf, "{s}\n", .{low[0..t.len]}) catch continue;
                    if (std.mem.indexOf(u8, tags.items, line) == null) try tags.appendSlice(s.gpa, line);
                }
            }
            var k: usize = 0;
            while (k < b.len()) {
                if (b.styles.items[k] & link_bit == 0) {
                    k += 1;
                    continue;
                }
                var e = k;
                while (e < b.len() and b.styles.items[e] & link_bit != 0) e += 1;
                for (b.text.items[k..e]) |ch| try links.append(s.gpa, if (ch == '\t' or ch == '\n') ' ' else std.ascii.toLower(ch));
                try links.append(s.gpa, '\t');
                // the paragraph around the link, for the backlinks list
                const ctx = b.text.items[0..@min(b.len(), 140)];
                var n = ctx.len;
                while (n > 0 and n < b.len() and (b.text.items[n] & 0xC0) == 0x80) n -= 1;
                for (ctx[0..n]) |ch| try links.append(s.gpa, if (ch == '\t' or ch == '\n') ' ' else ch);
                try links.append(s.gpa, '\n');
                k = e;
            }
        }
        s.gpa.free(m.tags);
        s.gpa.free(m.links);
        m.tags = try tags.toOwnedSlice(s.gpa);
        m.links = try links.toOwnedSlice(s.gpa);
    }

    const Header = struct { modified: i64 = 0, created: i64 = 0, pinned: bool = false };

    fn readHeader(obj: std.json.ObjectMap) Header {
        var h: Header = .{};
        if (obj.get("modified")) |x| if (x == .integer) {
            h.modified = x.integer;
        };
        if (obj.get("created")) |x| if (x == .integer) {
            h.created = x.integer;
        };
        if (obj.get("pinned")) |x| if (x == .bool) {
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
        s.loaded_hash = tape_mod.hash(data);
        return parse(s.gpa, data);
    }

    pub fn parse(gpa: std.mem.Allocator, data: []const u8) !doc.Doc {
        return parseFull(gpa, data, null);
    }

    /// The document and (when asked) the header fields, in one pass over the JSON.
    pub fn parseFull(gpa: std.mem.Allocator, data: []const u8, header: ?*Header) !doc.Doc {
        const v = try std.json.parseFromSlice(std.json.Value, gpa, data, .{});
        defer v.deinit();
        var d = doc.Doc.init(gpa);
        errdefer d.deinit();
        if (v.value != .object) return error.Format;
        const obj = v.value.object;
        if (header) |h| h.* = readHeader(obj);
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
            if (bo.get("folded")) |k| if (k == .bool) {
                b.attrs.checked = k.bool;
            };
            if (bo.get("checked")) |k| if (k == .bool) {
                b.attrs.checked = k.bool;
            };
            if (b.attrs.kind == .image) b.attrs.media = hexId(bo.get("media")) orelse 0;
            if (b.attrs.kind == .image) if (bo.get("page")) |pv| if (pv == .integer) {
                b.attrs.page = @intCast(std.math.clamp(pv.integer, 0, 65535));
            };
            if (b.attrs.kind == .image) if (bo.get("aspect")) |av| if (av == .integer) {
                b.attrs.aspect = @intCast(std.math.clamp(av.integer, 0, 65535));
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
                const bits: doc.St = @intCast(std.math.clamp(a[2].integer, 0, 0x07ff));
                if (lo < hi) @memset(b.styles.items[lo..hi], bits);
            };
            try d.blocks.append(gpa, b);
        };
        if (d.blocks.items.len == 0) try d.blocks.append(gpa, .{ .id = sys.newId() });
        if (obj.get("recordings")) |rs| if (rs == .array) for (rs.array.items) |rv| {
            if (rv != .object) continue;
            const ro = rv.object;
            const rid = hexId(ro.get("id")) orelse continue;
            const rt = if (ro.get("t")) |x| (if (x == .integer) x.integer else 0) else 0;
            const rms = if (ro.get("ms")) |x| (if (x == .integer) x.integer else 0) else 0;
            try d.recordings.append(gpa, .{ .id = rid, .t = rt, .ms = @intCast(std.math.clamp(rms, 0, 1 << 40)) });
        };
        if (obj.get("boxes")) |bxs| if (bxs == .array) for (bxs.array.items) |bv| {
            if (bv != .object) continue;
            const bo = bv.object;
            const btxt = if (bo.get("text")) |tv| (if (tv == .string) tv.string else "") else "";
            if (!std.unicode.utf8ValidateSlice(btxt)) continue;
            var bx: doc.NoteBox = .{
                .id = hexId(bo.get("id")) orelse sys.newId(),
                .block = hexId(bo.get("block")) orelse d.blocks.items[0].id,
                .x = num(bo.get("x")),
                .y = num(bo.get("y")),
                .w = std.math.clamp(num(bo.get("w")), 60, 1200),
                .text = try gpa.dupe(u8, btxt),
            };
            if (bo.get("color")) |cv| if (cv == .string) {
                bx.color = theme.Ink.parse(cv.string);
            };
            if (bo.get("bg")) |gv| if (gv == .integer) {
                bx.bg = @intCast(std.math.clamp(gv.integer, 0, 8));
            };
            if (d.indexOf(bx.block) == null) bx.block = d.blocks.items[0].id;
            try d.boxes.append(gpa, bx);
        };
        if (obj.get("layers")) |ls| if (ls == .array) for (ls.array.items) |lv| {
            if (lv != .object) continue;
            const lo = lv.object;
            const nm = if (lo.get("name")) |nv| (if (nv == .string) nv.string else "Layer") else "Layer";
            const vis = if (lo.get("visible")) |vv| (if (vv == .bool) vv.bool else true) else true;
            if (d.layers.items.len < 32) try d.layers.append(gpa, .{
                .name = try gpa.dupe(u8, nm),
                .visible = vis,
                .opacity = if (lo.get("opacity")) |ov| (if (ov == .integer) @intCast(std.math.clamp(ov.integer, 5, 100)) else 100) else 100,
                .locked = if (lo.get("locked")) |kv| kv == .bool and kv.bool else false,
                .blend = if (lo.get("blend")) |bv| (if (bv == .string) std.meta.stringToEnum(doc.Blend, bv.string) orelse .normal else .normal) else .normal,
            });
        };
        if (obj.get("active_layer")) |al| if (al == .integer) {
            const max_l: i64 = if (d.layers.items.len > 0) @intCast(d.layers.items.len - 1) else 0;
            d.active_layer = @intCast(std.math.clamp(al.integer, 0, max_l));
        };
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
            if (so.get("fill")) |fv| if (fv == .bool) {
                st.fill = fv.bool;
            };
            if (so.get("layer")) |lyv| if (lyv == .integer) {
                st.layer = @intCast(std.math.clamp(lyv.integer, 0, 31));
            };
            if (so.get("line")) |lv| if (lv == .string) {
                st.dash = if (std.mem.eql(u8, lv.string, "dashed")) 1 else if (std.mem.eql(u8, lv.string, "dotted")) 2 else 0;
            };
            if (so.get("times")) |tv| if (tv == .string) {
                if (std.base64.standard.Decoder.calcSizeForSlice(tv.string)) |n| {
                    const tb = try gpa.alloc(u8, n);
                    defer gpa.free(tb);
                    if (std.base64.standard.Decoder.decode(tb, tv.string)) |_| ink.decodeTimes(tb, st.points) else |_| {}
                } else |_| {}
            };
            if (so.get("t")) |tv| if (tv == .integer) {
                st.t0 = tv.integer;
            };
            if (so.get("ms")) |mv| if (mv == .integer) {
                st.ms = @intCast(std.math.clamp(mv.integer, 0, 600_000));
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
            if ((b.attrs.kind == .h1 or b.attrs.kind == .h2 or b.attrs.kind == .h3) and b.attrs.checked) try w.raw(", \"folded\": true");
            if (b.attrs.kind == .image) try w.fmt(", \"media\": \"{x:0>16}\"", .{b.attrs.media});
            if (b.attrs.kind == .image and b.attrs.page > 0) try w.fmt(", \"page\": {d}, \"aspect\": {d}", .{ b.attrs.page, b.attrs.aspect });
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
            const inv = 1 / d.ink_scale;
            try w.fmt("\"id\": \"{x:0>16}\", \"block\": \"{x:0>16}\", \"x\": {d:.2}, \"y\": {d:.2}, \"tool\": \"{s}\", \"color\": \"{s}\", \"width\": {d:.2}, ", .{ s.id, s.block, s.x * inv, s.y * inv, @tagName(s.tool), s.color.name(), s.width * inv });
            if (s.t0 != 0) try w.fmt("\"t\": {d}, \"ms\": {d}, ", .{ s.t0, s.ms });
            if (s.fill) try w.raw("\"fill\": true, ");
            if (s.layer != 0) try w.fmt("\"layer\": {d}, ", .{s.layer});
            if (s.dash != 0) try w.raw(if (s.dash == 1) "\"line\": \"dashed\", " else "\"line\": \"dotted\", ");
            if (ink.hasTimes(s.points)) {
                const traw = try ink.encodeTimes(gpa, s.points);
                defer gpa.free(traw);
                const tenc = try gpa.alloc(u8, std.base64.standard.Encoder.calcSize(traw.len));
                defer gpa.free(tenc);
                _ = std.base64.standard.Encoder.encode(tenc, traw);
                try w.raw("\"times\": \"");
                try w.raw(tenc);
                try w.raw("\", ");
            }
            try w.raw("\"points\": \"");
            const unit_pts = try gpa.dupe(doc.Point, s.points);
            defer gpa.free(unit_pts);
            if (d.ink_scale != 1) for (unit_pts) |*p| {
                p.x *= inv;
                p.y *= inv;
            };
            const raw = try ink.encode(gpa, unit_pts);
            defer gpa.free(raw);
            const enc = try gpa.alloc(u8, std.base64.standard.Encoder.calcSize(raw.len));
            defer gpa.free(enc);
            _ = std.base64.standard.Encoder.encode(enc, raw);
            try w.raw(enc);
            try w.raw("\"}");
        }
        if (d.boxes.items.len > 0) {
            const inv = 1 / d.ink_scale;
            try w.raw("\n  ],\n  \"boxes\": [");
            for (d.boxes.items, 0..) |bx, bi| {
                try w.raw(if (bi == 0) "\n    {" else ",\n    {");
                try w.fmt("\"id\": \"{x:0>16}\", \"block\": \"{x:0>16}\", \"x\": {d:.2}, \"y\": {d:.2}, \"w\": {d:.2}, \"color\": \"{s}\", \"bg\": {d}, \"text\": ", .{ bx.id, bx.block, bx.x * inv, bx.y * inv, bx.w * inv, bx.color.name(), bx.bg });
                try w.string(bx.text);
                try w.raw("}");
            }
        }
        if (d.layers.items.len > 0) {
            try w.fmt("\n  ],\n  \"active_layer\": {d},\n  \"layers\": [", .{d.active_layer});
            for (d.layers.items, 0..) |ly, li| {
                try w.raw(if (li == 0) "\n    {\"name\": " else ",\n    {\"name\": ");
                try w.string(ly.name);
                try w.fmt(", \"visible\": {s}", .{if (ly.visible) "true" else "false"});
                if (ly.opacity != 100) try w.fmt(", \"opacity\": {d}", .{ly.opacity});
                if (ly.locked) try w.raw(", \"locked\": true");
                if (ly.blend != .normal) try w.fmt(", \"blend\": \"{s}\"", .{@tagName(ly.blend)});
                try w.raw("}");
            }
        }
        if (d.recordings.items.len > 0) {
            try w.raw("\n  ],\n  \"recordings\": [");
            for (d.recordings.items, 0..) |rc, ri| try w.fmt("{s}\n    {{\"id\": \"{x:0>16}\", \"t\": {d}, \"ms\": {d}}}", .{ if (ri == 0) "" else ",", rc.id, rc.t, rc.ms });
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
            // a queued write still names the old directory
            if (s.saver) |sv| sv.flush();
            const parent = std.fs.path.dirname(m.dir) orelse s.root;
            if (s.uniqueDir(parent, d.title())) |nd| {
                if (sys.rename(m.dir, nd)) {
                    s.gpa.free(m.dir);
                    m.dir = nd;
                } else |_| s.gpa.free(nd);
            } else |_| {}
        }
        const p = try std.fmt.allocPrint(s.gpa, "{s}/note.json", .{m.dir});
        defer s.gpa.free(p);
        if (s.saver) |sv| {
            const data = try serialize(std.heap.c_allocator, d, if (m.created == 0) now else m.created, now, m.pinned);
            s.saved_hash = tape_mod.hash(data);
            try sv.submit(p, data);
        } else {
            const data = try serialize(s.gpa, d, if (m.created == 0) now else m.created, now, m.pinned);
            defer s.gpa.free(data);
            s.saved_hash = tape_mod.hash(data);
            try sys.writeAtomic(p, data);
        }
        d.saved_version = d.version;
        m.modified = now;
        m.restamp = true;
        s.index_dirty = true;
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
        m.restamp = true;
        try s.notes.insert(s.gpa, 0, m);
        s.index_dirty = true;
        return 0;
    }

    /// Moves a note to .trash (restorable by moving it back).
    pub fn trash(s: *Store, index: usize) !void {
        if (s.saver) |sv| sv.flush();
        const m = &s.notes.items[index];
        const tdir = try std.fmt.allocPrint(s.gpa, "{s}/.trash", .{s.root});
        defer s.gpa.free(tdir);
        try sys.makePath(tdir);
        const base = std.fs.path.basename(m.dir);
        const stem = base[0 .. base.len - ".lekha".len];
        const dest = try s.uniqueDir(tdir, stem);
        defer s.gpa.free(dest);
        try sys.rename(m.dir, dest);
        var mk: [4200]u8 = undefined;
        if (std.fmt.bufPrint(&mk, "{s}/.deleted", .{dest})) |mp| sys.writeAtomic(mp, "") catch {} else |_| {}
        var gone = s.notes.orderedRemove(index);
        gone.free(s.gpa);
        s.index_dirty = true;
    }

    pub fn moveToFolder(s: *Store, index: usize, folder: []const u8) !void {
        if (s.saver) |sv| sv.flush();
        const m = &s.notes.items[index];
        if (std.mem.eql(u8, m.folder, folder)) return error.Same;
        const parent = if (folder.len == 0) try s.gpa.dupe(u8, s.root) else try std.fmt.allocPrint(s.gpa, "{s}/{s}", .{ s.root, folder });
        defer s.gpa.free(parent);
        try sys.makePath(parent);
        const base = std.fs.path.basename(m.dir);
        const stem = if (std.mem.endsWith(u8, base, ".lekha")) base[0 .. base.len - ".lekha".len] else base;
        const dest = try s.uniqueDir(parent, stem);
        errdefer s.gpa.free(dest);
        try sys.rename(m.dir, dest);
        s.gpa.free(m.dir);
        m.dir = dest;
        const nf = try s.gpa.dupe(u8, folder);
        s.gpa.free(m.folder);
        m.folder = nf;
        s.index_dirty = true;
    }

    pub fn renameFolder(s: *Store, fi: usize, name: []const u8) !void {
        if (name.len == 0 or name[0] == '.' or name[0] == '/' or name[name.len - 1] == '/' or std.mem.indexOfScalar(u8, name, '\\') != null or std.mem.indexOf(u8, name, "..") != null) return error.BadName;
        if (s.saver) |sv| sv.flush();
        const old = s.folders.items[fi];
        if (std.mem.eql(u8, old, name)) return;
        for (s.folders.items) |f| if (std.ascii.eqlIgnoreCase(f, name) and !std.ascii.eqlIgnoreCase(f, old)) return error.Taken;
        const from = try std.fmt.allocPrint(s.gpa, "{s}/{s}", .{ s.root, old });
        defer s.gpa.free(from);
        const to = try std.fmt.allocPrint(s.gpa, "{s}/{s}", .{ s.root, name });
        defer s.gpa.free(to);
        if (std.fs.path.dirname(to)) |par| sys.makePath(par) catch {};
        try sys.rename(from, to);
        const old_slash = try std.fmt.allocPrint(s.gpa, "{s}/", .{old});
        defer s.gpa.free(old_slash);
        for (s.notes.items) |*m| {
            if (!std.mem.eql(u8, m.folder, old) and !std.mem.startsWith(u8, m.folder, old_slash)) continue;
            const nd = try std.fmt.allocPrint(s.gpa, "{s}{s}", .{ to, m.dir[from.len..] });
            s.gpa.free(m.dir);
            m.dir = nd;
            const nf = if (std.mem.eql(u8, m.folder, old))
                try s.gpa.dupe(u8, name)
            else
                try std.fmt.allocPrint(s.gpa, "{s}/{s}", .{ name, m.folder[old_slash.len..] });
            s.gpa.free(m.folder);
            m.folder = nf;
        }
        const nn = try s.gpa.dupe(u8, name);
        s.gpa.free(old);
        s.folders.items[fi] = nn;
        for (s.folders.items, 0..) |*f, oi| {
            if (oi == fi) continue;
            if (std.mem.startsWith(u8, f.*, old_slash)) {
                const nf = try std.fmt.allocPrint(s.gpa, "{s}/{s}", .{ name, f.*[old_slash.len..] });
                s.gpa.free(f.*);
                f.* = nf;
            }
        }
        s.index_dirty = true;
        s.sort();
    }

    pub fn deleteFolder(s: *Store, fi: usize) !void {
        const name = s.folders.items[fi];
        for (s.notes.items) |m| if (std.mem.eql(u8, m.folder, name)) return error.NotEmpty;
        const p = try std.fmt.allocPrint(s.gpa, "{s}/{s}", .{ s.root, name });
        defer s.gpa.free(p);
        try sys.removeDir(p);
        s.gpa.free(name);
        _ = s.folders.orderedRemove(fi);
        s.index_dirty = true;
    }

    pub fn createFolder(s: *Store, name: []const u8) !void {
        const p = try std.fmt.allocPrint(s.gpa, "{s}/{s}", .{ s.root, name });
        defer s.gpa.free(p);
        try sys.makePath(p);
        try s.folders.append(s.gpa, try s.gpa.dupe(u8, name));
        // only the folders: note indices stay valid
        std.mem.sort([]u8, s.folders.items, {}, struct {
            fn lt(_: void, a: []u8, b: []u8) bool {
                return std.ascii.lessThanIgnoreCase(a, b);
            }
        }.lt);
    }

    /// Search with operators, as in Obsidian:
    ///   words            every word appears (case-insensitive); "quoted phrase" as one
    ///   -word            excludes notes with the word (any term can be negated)
    ///   a b OR c d       either group matches
    ///   #tag, tag:tag    has the tag or one nested in it
    ///   todo:, done:     has open (or ticked) checklist items
    ///   folder:x path:x  the note's folder contains x
    ///   title:x          the title contains x
    ///   links:x          links to the note titled x
    ///   has:ink is:pinned
    pub fn matches(m: *const Meta, query: []const u8) bool {
        var groups = std.mem.splitSequence(u8, query, " OR ");
        while (groups.next()) |g| if (matchGroup(m, g)) return true;
        return false;
    }

    fn matchGroup(m: *const Meta, group: []const u8) bool {
        var i: usize = 0;
        var any = false;
        while (i < group.len) {
            while (i < group.len and group[i] == ' ') i += 1;
            if (i >= group.len) break;
            var neg = false;
            if (group[i] == '-' and i + 1 < group.len and group[i + 1] != ' ') {
                neg = true;
                i += 1;
            }
            var term: []const u8 = undefined;
            var quoted = false;
            if (group[i] == '"') {
                const e = std.mem.indexOfScalarPos(u8, group, i + 1, '"') orelse group.len;
                term = group[i + 1 .. e];
                i = @min(group.len, e + 1);
                quoted = true;
            } else {
                const e = std.mem.indexOfScalarPos(u8, group, i, ' ') orelse group.len;
                term = group[i..e];
                i = e;
            }
            if (term.len == 0) continue;
            any = true;
            if (termMatches(m, term, quoted) == neg) return false;
        }
        return any or group.len == 0;
    }

    fn termMatches(m: *const Meta, term_in: []const u8, quoted: bool) bool {
        var buf: [256]u8 = undefined;
        const n = @min(term_in.len, buf.len - 1);
        for (term_in[0..n], 0..) |ch, k| buf[k + 1] = std.ascii.toLower(ch);
        buf[0] = '#';
        const term = buf[1 .. n + 1];
        if (!quoted) {
            if (term.len > 1 and term[0] == '#') return m.hasTag(term);
            if (std.mem.indexOfScalar(u8, term, ':')) |colon| {
                const op = term[0..colon];
                const arg = term[colon + 1 ..];
                const eq = std.mem.eql;
                if (eq(u8, op, "tag")) {
                    if (arg.len > 0 and arg[0] == '#') return m.hasTag(arg);
                    // buf[colon] sits right before arg: put the '#' there
                    buf[colon + 1] = '#';
                    return m.hasTag(buf[colon + 1 .. n + 1]);
                }
                if (eq(u8, op, "todo") or eq(u8, op, "task-todo")) return m.open_tasks > 0 and (arg.len == 0 or contains(m.search, arg));
                if (eq(u8, op, "done") or eq(u8, op, "task-done")) return m.done_tasks > 0 and (arg.len == 0 or contains(m.search, arg));
                if (eq(u8, op, "folder") or eq(u8, op, "path")) return containsLower(m.folder, arg);
                if (eq(u8, op, "title") or eq(u8, op, "file")) return containsLower(m.title, arg);
                if (eq(u8, op, "links")) return m.linksTo(arg);
                if (eq(u8, op, "has") and eq(u8, arg, "ink")) return m.strokes > 0;
                if (eq(u8, op, "has") and eq(u8, arg, "tasks")) return m.open_tasks + m.done_tasks > 0;
                if (eq(u8, op, "is") and eq(u8, arg, "pinned")) return m.pinned;
            }
        }
        return contains(m.search, term);
    }

    fn contains(hay: []const u8, needle: []const u8) bool {
        return std.mem.indexOf(u8, hay, needle) != null;
    }

    fn containsLower(hay: []const u8, needle: []const u8) bool {
        if (needle.len == 0) return true;
        if (hay.len < needle.len) return false;
        var i: usize = 0;
        while (i + needle.len <= hay.len) : (i += 1) {
            if (std.ascii.eqlIgnoreCase(hay[i .. i + needle.len], needle)) return true;
        }
        return false;
    }
};

test "the index serves unchanged notes and rereads changed ones" {
    const gpa = std.testing.allocator;
    var rb: [128]u8 = undefined;
    const root = try std.fmt.bufPrint(&rb, "/tmp/lekha-index-test-{x}", .{sys.newId()});
    defer {
        var zb: [160]u8 = undefined;
        const cmd = std.fmt.bufPrintSentinel(&zb, "rm -rf '{s}'", .{root}, 0) catch unreachable;
        _ = @import("c").system(cmd.ptr);
    }
    {
        var s = try Store.init(gpa, root);
        defer s.deinit();
        var d = try doc.Doc.initEmpty(gpa);
        defer d.deinit();
        try d.replace(0, 0, 0, "Alpha", 0);
        _ = try d.insertBlock(1, .{}, "body #tag");
        const i = try s.create("", &d);
        _ = try s.save(i, &d);
    }
    {
        var s = try Store.init(gpa, root);
        defer s.deinit();
        try std.testing.expectEqual(@as(u32, 0), s.parsed);
        try std.testing.expectEqualStrings("Alpha", s.notes.items[0].title);
        try std.testing.expectEqualStrings("#tag\n", s.notes.items[0].tags);
        try std.testing.expect(std.mem.endsWith(u8, s.notes.items[0].dir, "/Alpha.lekha"));
    }
    // changed behind our back: read again
    {
        var pb: [256]u8 = undefined;
        const p = try std.fmt.bufPrint(&pb, "{s}/Alpha.lekha/note.json", .{root});
        try sys.writeAtomic(p, "{\"lekha\": 1, \"modified\": 5, \"blocks\": [{\"kind\": \"p\", \"text\": \"Beta!\"}]}");
        var s = try Store.init(gpa, root);
        defer s.deinit();
        try std.testing.expectEqual(@as(u32, 1), s.parsed);
        try std.testing.expectEqualStrings("Beta!", s.notes.items[0].title);
    }
    // a broken index is ignored
    {
        var pb: [256]u8 = undefined;
        const p = try std.fmt.bufPrint(&pb, "{s}/.lekha-index", .{root});
        try sys.writeAtomic(p, "LKIX0001\xff\xff");
        var s = try Store.init(gpa, root);
        defer s.deinit();
        try std.testing.expectEqual(@as(u32, 1), s.parsed);
        try std.testing.expectEqualStrings("Beta!", s.notes.items[0].title);
    }
    {
        var s = try Store.init(gpa, root);
        defer s.deinit();
        try std.testing.expectEqual(@as(u32, 0), s.parsed);
    }
}

test "search operators" {
    var m: Meta = .{ .dir = &.{}, .folder = @constCast("Work/Lab"), .title = @constCast("Field trip"), .preview = &.{}, .search = @constCast("field trip\nbus at 9 #travel/school"), .modified = 0, .created = 0, .tags = @constCast("#travel/school\n"), .open_tasks = 1 };
    _ = &m;
    try std.testing.expect(Store.matches(&m, "bus"));
    try std.testing.expect(!Store.matches(&m, "bus -trip"));
    try std.testing.expect(Store.matches(&m, "#travel"));
    try std.testing.expect(Store.matches(&m, "tag:travel/school"));
    try std.testing.expect(!Store.matches(&m, "#trav"));
    try std.testing.expect(Store.matches(&m, "todo:"));
    try std.testing.expect(!Store.matches(&m, "done:"));
    try std.testing.expect(Store.matches(&m, "folder:lab"));
    try std.testing.expect(Store.matches(&m, "nothing OR \"at 9\""));
    try std.testing.expect(!Store.matches(&m, "nothing OR \"at 10\""));
}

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
