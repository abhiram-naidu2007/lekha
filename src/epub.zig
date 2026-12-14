//! Reads EPUB books: a zip of XHTML chapters, turned into note blocks with their styles and
//! pictures. The file comes from outside, so every length and offset in it is checked.
const std = @import("std");
const c = @import("c");
const doc = @import("doc.zig");
const font = @import("font.zig");

pub const Block = struct {
    kind: doc.Kind = .p,
    indent: u8 = 0,
    text: []const u8 = "",
    styles: []const doc.St = &.{},
    /// the picture's bytes, as they are in the book (image blocks)
    image: []const u8 = "",
};

pub const Book = struct {
    arena: std.heap.ArenaAllocator,
    title: []const u8 = "",
    author: []const u8 = "",
    blocks: std.ArrayList(Block) = .empty,

    pub fn deinit(b: *Book) void {
        b.arena.deinit();
    }
};

const max_file = 64 << 20;
const max_total = 512 << 20;

// ------------------------------------------------------------ zip

const Entry = struct { name: []const u8, method: u16, packed_len: u32, len: u32, at: u32 };

const Zip = struct {
    data: []const u8,
    entries: []Entry,
    /// bytes unpacked so far, against a file made to fill the memory
    used: usize = 0,

    fn open(al: std.mem.Allocator, data: []const u8) !Zip {
        if (data.len < 22) return error.NotZip;
        // the end record is at the end, before a comment of at most 64 KB
        var i = data.len - 22;
        const stop = i -| 65535;
        while (int(u32, data, i) != 0x06054b50) : (i -= 1) if (i == stop) return error.NotZip;
        const n = int(u16, data, i + 10);
        var at: usize = int(u32, data, i + 16);
        var list: std.ArrayList(Entry) = .empty;
        for (0..n) |_| {
            if (at + 46 > data.len or int(u32, data, at) != 0x02014b50) return error.NotZip;
            const name_len = int(u16, data, at + 28);
            const skip = @as(usize, int(u16, data, at + 30)) + int(u16, data, at + 32);
            if (at + 46 + name_len > data.len) return error.NotZip;
            try list.append(al, .{
                .method = int(u16, data, at + 10),
                .packed_len = int(u32, data, at + 20),
                .len = int(u32, data, at + 24),
                .at = int(u32, data, at + 42),
                .name = data[at + 46 ..][0..name_len],
            });
            at += 46 + name_len + skip;
        }
        return .{ .data = data, .entries = list.items };
    }

    fn int(comptime T: type, d: []const u8, at: usize) T {
        return std.mem.readInt(T, d[at..][0..@sizeOf(T)], .little);
    }

    fn read(z: *Zip, al: std.mem.Allocator, name: []const u8) ![]const u8 {
        const e = for (z.entries) |*e| {
            if (std.mem.eql(u8, e.name, name)) break e;
        } else for (z.entries) |*e| {
            if (std.ascii.eqlIgnoreCase(e.name, name)) break e;
        } else return error.Missing;
        const at: usize = e.at;
        if (at + 30 > z.data.len or int(u32, z.data, at) != 0x04034b50) return error.NotZip;
        const from = at + 30 + int(u16, z.data, at + 26) + int(u16, z.data, at + 28);
        if (from + e.packed_len > z.data.len) return error.NotZip;
        const raw = z.data[from..][0..e.packed_len];
        if (e.method == 0) return raw;
        if (e.method != 8) return error.Method;
        if (e.len > max_file or z.used + e.len > max_total) return error.TooBig;
        z.used += e.len;
        const out = try al.alloc(u8, e.len);
        var zs: c.z_stream = std.mem.zeroes(c.z_stream);
        if (c.inflateInit2_(&zs, -15, c.zlibVersion(), @sizeOf(c.z_stream)) != c.Z_OK) return error.Inflate;
        defer _ = c.inflateEnd(&zs);
        zs.next_in = @constCast(raw.ptr);
        zs.avail_in = @intCast(raw.len);
        zs.next_out = out.ptr;
        zs.avail_out = @intCast(out.len);
        if (out.len > 0 and c.inflate(&zs, c.Z_FINISH) != c.Z_STREAM_END) return error.Inflate;
        return out[0 .. out.len - zs.avail_out];
    }
};

// ------------------------------------------------------------ XML

/// The tags and text of an XML or HTML file, in order. Broken markup never fails, it reads as text.
const Scanner = struct {
    s: []const u8,
    i: usize = 0,

    const Token = union(enum) { text: []const u8, open: Tag, close: []const u8 };
    const Tag = struct { name: []const u8, attrs: []const u8, empty: bool };

    fn next(sc: *Scanner) ?Token {
        while (sc.i < sc.s.len) {
            const s = sc.s;
            if (s[sc.i] != '<') {
                const e = std.mem.indexOfScalarPos(u8, s, sc.i, '<') orelse s.len;
                defer sc.i = e;
                return .{ .text = s[sc.i..e] };
            }
            const rest = s[sc.i..];
            if (std.mem.startsWith(u8, rest, "<!--")) {
                sc.i = if (std.mem.indexOfPos(u8, s, sc.i + 4, "-->")) |e| e + 3 else s.len;
                continue;
            }
            if (std.mem.startsWith(u8, rest, "<![CDATA[")) {
                const e = std.mem.indexOfPos(u8, s, sc.i, "]]>") orelse s.len;
                defer sc.i = @min(e + 3, s.len);
                return .{ .text = s[sc.i + 9 .. e] };
            }
            const e = std.mem.indexOfScalarPos(u8, s, sc.i, '>') orelse {
                sc.i = s.len;
                return null;
            };
            var body = s[sc.i + 1 .. e];
            sc.i = e + 1;
            if (body.len == 0 or body[0] == '!' or body[0] == '?') continue;
            if (body[0] == '/') return .{ .close = local(std.mem.trim(u8, body[1..], " \n\r\t")) };
            const empty = body[body.len - 1] == '/';
            if (empty) body = body[0 .. body.len - 1];
            const ne = std.mem.indexOfAny(u8, body, " \n\r\t") orelse body.len;
            return .{ .open = .{ .name = local(body[0..ne]), .attrs = body[ne..], .empty = empty } };
        }
        return null;
    }

    /// "dc:title" is "title"
    fn local(name: []const u8) []const u8 {
        return if (std.mem.lastIndexOfScalar(u8, name, ':')) |k| name[k + 1 ..] else name;
    }
};

fn attr(attrs: []const u8, name: []const u8) ?[]const u8 {
    var i: usize = 0;
    while (std.mem.indexOfPos(u8, attrs, i, name)) |at| {
        i = at + name.len;
        // "href" also finds "xlink:href", which is what pictures in SVG use
        if (at > 0 and std.mem.indexOfScalar(u8, " \n\r\t:", attrs[at - 1]) == null) continue;
        var k = i;
        while (k < attrs.len and std.ascii.isWhitespace(attrs[k])) k += 1;
        if (k >= attrs.len or attrs[k] != '=') continue;
        k += 1;
        while (k < attrs.len and std.ascii.isWhitespace(attrs[k])) k += 1;
        if (k >= attrs.len or (attrs[k] != '"' and attrs[k] != '\'')) continue;
        const e = std.mem.indexOfScalarPos(u8, attrs, k + 1, attrs[k]) orelse return null;
        return attrs[k + 1 .. e];
    }
    return null;
}

/// The character a "&name;" at the start of `s` stands for, and its length in `s`.
fn entity(s: []const u8) ?struct { cp: u21, len: usize } {
    const e = std.mem.indexOfScalar(u8, s[0..@min(s.len, 12)], ';') orelse return null;
    const name = s[1..e];
    if (name.len > 1 and name[0] == '#') {
        const hex = name[1] == 'x' or name[1] == 'X';
        const cp = std.fmt.parseInt(u21, if (hex) name[2..] else name[1..], if (hex) 16 else 10) catch return null;
        return .{ .cp = if (std.unicode.utf8ValidCodepoint(cp) and cp >= 32) cp else ' ', .len = e + 1 };
    }
    const names = [_]struct { []const u8, u21 }{
        .{ "amp", '&' },      .{ "lt", '<' },       .{ "gt", '>' },       .{ "quot", '"' },     .{ "apos", '\'' },     .{ "nbsp", 0xa0 },
        .{ "shy", 0xad },     .{ "mdash", 0x2014 }, .{ "ndash", 0x2013 }, .{ "hellip", 0x2026 }, .{ "lsquo", 0x2018 }, .{ "rsquo", 0x2019 },
        .{ "ldquo", 0x201c }, .{ "rdquo", 0x201d }, .{ "bull", 0x2022 },  .{ "middot", 0xb7 },  .{ "copy", 0xa9 },     .{ "reg", 0xae },
        .{ "trade", 0x2122 }, .{ "deg", 0xb0 },     .{ "times", 0xd7 },   .{ "eacute", 0xe9 },  .{ "egrave", 0xe8 },   .{ "agrave", 0xe0 },
        .{ "ccedil", 0xe7 },  .{ "uuml", 0xfc },    .{ "ouml", 0xf6 },    .{ "auml", 0xe4 },    .{ "szlig", 0xdf },    .{ "ntilde", 0xf1 },
        .{ "laquo", 0xab },   .{ "raquo", 0xbb },   .{ "sect", 0xa7 },    .{ "para", 0xb6 },    .{ "thinsp", 0x2009 }, .{ "ensp", 0x2002 },
        .{ "emsp", 0x2003 },  .{ "rarr", 0x2192 },  .{ "larr", 0x2190 },  .{ "minus", 0x2212 },
    };
    for (names) |n| if (std.mem.eql(u8, n[0], name)) return .{ .cp = n[1], .len = e + 1 };
    return null;
}

fn plain(al: std.mem.Allocator, s: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '&') if (entity(s[i..])) |en| {
            var b: [4]u8 = undefined;
            try out.appendSlice(al, b[0 .. std.unicode.utf8Encode(en.cp, &b) catch 0]);
            i += en.len;
            continue;
        };
        try out.append(al, s[i]);
        i += 1;
    }
    return std.mem.trim(u8, out.items, " \n\r\t");
}

/// `href` as the name of a file in the zip: without "#part" and "%20", from the folder of `base`.
fn resolve(al: std.mem.Allocator, base: []const u8, href: []const u8) ![]const u8 {
    const h = href[0 .. std.mem.indexOfScalar(u8, href, '#') orelse href.len];
    var parts: std.ArrayList([]const u8) = .empty;
    if (h.len == 0 or h[0] != '/') if (std.mem.lastIndexOfScalar(u8, base, '/')) |k| {
        var it = std.mem.tokenizeScalar(u8, base[0..k], '/');
        while (it.next()) |p| try parts.append(al, p);
    };
    const name = try al.alloc(u8, h.len);
    var n: usize = 0;
    var i: usize = 0;
    while (i < h.len) : (n += 1) {
        if (h[i] == '%' and i + 2 < h.len) if (std.fmt.parseInt(u8, h[i + 1 ..][0..2], 16)) |v| {
            name[n] = v;
            i += 3;
            continue;
        } else |_| {};
        name[n] = h[i];
        i += 1;
    }
    var it = std.mem.tokenizeScalar(u8, name[0..n], '/');
    while (it.next()) |p| {
        if (std.mem.eql(u8, p, ".")) continue;
        if (std.mem.eql(u8, p, "..")) _ = parts.pop() else try parts.append(al, p);
    }
    return std.mem.join(al, "/", parts.items);
}

// ------------------------------------------------------------ chapters

const Reader = struct {
    al: std.mem.Allocator,
    book: *Book,
    zip: *Zip,
    /// the chapter's name in the zip
    path: []const u8,
    text: std.ArrayList(u8) = .empty,
    styles: std.ArrayList(doc.St) = .empty,
    kind: doc.Kind = .p,
    bold: u32 = 0,
    italic: u32 = 0,
    under: u32 = 0,
    strike: u32 = 0,
    code: u32 = 0,
    mark: u32 = 0,
    quote: u32 = 0,
    pre: u32 = 0,
    table: u32 = 0,
    /// inside something that is not for reading: head, script, style
    skip: u32 = 0,
    /// open lists, outermost first
    lists: [8]doc.Kind = undefined,
    depth: usize = 0,
    /// this list item has had its first paragraph, the next ones get no bullet
    item_done: bool = false,
    pics: std.ArrayList([]const u8) = .empty,

    fn put(r: *Reader, s: []const u8) !void {
        const st = (font.Style{
            .bold = r.bold > 0 and !r.heading(),
            .italic = r.italic > 0,
            .underline = r.under > 0,
            .strike = r.strike > 0,
            .code = r.code > 0 and r.pre == 0,
            .highlight = r.mark > 0,
        }).bits();
        try r.text.appendSlice(r.al, s);
        try r.styles.appendNTimes(r.al, st, s.len);
    }

    fn heading(r: *const Reader) bool {
        return r.kind == .h1 or r.kind == .h2 or r.kind == .h3;
    }

    fn chars(r: *Reader, s: []const u8) !void {
        var i: usize = 0;
        while (i < s.len) {
            const ch = s[i];
            if (ch == '&') if (entity(s[i..])) |en| {
                i += en.len;
                var b: [4]u8 = undefined;
                // a soft hyphen would show as a hyphen
                if (en.cp != 0xad) try r.put(b[0 .. std.unicode.utf8Encode(en.cp, &b) catch 0]);
                continue;
            };
            if (std.mem.startsWith(u8, s[i..], "\u{ad}")) {
                i += 2;
                continue;
            }
            if (std.ascii.isWhitespace(ch)) {
                i += 1;
                if (r.pre > 0 and r.table == 0) {
                    if (ch != '\r') try r.put(s[i - 1 .. i]);
                    continue;
                }
                const last = if (r.text.items.len > 0) r.text.items[r.text.items.len - 1] else ' ';
                if (last != ' ' and last != '\n' and last != '\t') try r.put(" ");
                continue;
            }
            const n = @min(std.unicode.utf8ByteSequenceLength(ch) catch 1, s.len - i);
            if (std.unicode.utf8ValidateSlice(s[i..][0..n])) {
                if (ch >= 32) try r.put(s[i..][0..n]);
            } else try r.put("\u{fffd}");
            i += n;
        }
    }

    /// Ends the paragraph.
    fn flush(r: *Reader) !void {
        if (r.table > 0) return;
        const all = r.text.items;
        const ws = if (r.pre > 0) "\n" else " \n\t";
        const from = all.len - std.mem.trimStart(u8, all, ws).len;
        const to = @max(from, std.mem.trimEnd(u8, all, " \n\t").len);
        if (to > from) {
            var kind = r.kind;
            if (kind == .p) {
                if (r.pre > 0) kind = .code else if (r.depth > 0) {
                    if (!r.item_done) kind = r.lists[r.depth - 1];
                    r.item_done = true;
                } else if (r.quote > 0) kind = .quote;
            }
            try r.book.blocks.append(r.al, .{
                .kind = kind,
                .indent = @intCast(if (kind == .p or kind.isList()) r.depth -| @intFromBool(kind.isList()) else 0),
                .text = try r.al.dupe(u8, all[from..to]),
                .styles = try r.al.dupe(doc.St, r.styles.items[from..to]),
            });
        }
        r.text.clearRetainingCapacity();
        r.styles.clearRetainingCapacity();
        for (r.pics.items) |p| try r.book.blocks.append(r.al, .{ .kind = .image, .image = p });
        r.pics.clearRetainingCapacity();
    }

    fn picture(r: *Reader, src: []const u8) !void {
        const name = try resolve(r.al, r.path, try plain(r.al, src));
        const data = r.zip.read(r.al, name) catch return;
        // ornaments and spacers are not worth a block
        if (data.len < 600) return;
        try r.pics.append(r.al, data);
        if (r.text.items.len == 0) try r.flush();
    }

    const Inline = enum { b, strong, i, em, cite, dfn, @"var", u, ins, s, del, strike, code, kbd, samp, tt, mark };
    const Closed = enum { p, div, section, article, header, footer, aside, main, nav, figure, figcaption, hr, dl, dt, dd, address, center, body };

    fn count(r: *Reader, t: Inline) *u32 {
        return switch (t) {
            .b, .strong => &r.bold,
            .i, .em, .cite, .dfn, .@"var" => &r.italic,
            .u, .ins => &r.under,
            .s, .del, .strike => &r.strike,
            .code, .kbd, .samp, .tt => &r.code,
            .mark => &r.mark,
        };
    }

    fn skipped(n: []const u8) bool {
        return eq(n, "head") or eq(n, "script") or eq(n, "style") or eq(n, "title");
    }

    fn headingOf(n: []const u8) ?doc.Kind {
        if (n.len != 2 or (n[0] != 'h' and n[0] != 'H') or n[1] < '1' or n[1] > '6') return null;
        return switch (n[1]) {
            '1' => .h1,
            '2' => .h2,
            else => .h3,
        };
    }

    fn eq(a: []const u8, b: []const u8) bool {
        return std.ascii.eqlIgnoreCase(a, b);
    }

    fn open(r: *Reader, t: Scanner.Tag) !void {
        const n = t.name;
        if (skipped(n)) {
            if (!t.empty) r.skip += 1;
            return;
        }
        if (r.skip > 0) return;
        if (eq(n, "img") or eq(n, "image")) {
            if (attr(t.attrs, "src") orelse attr(t.attrs, "href")) |src| try r.picture(src);
            return;
        }
        if (eq(n, "br")) return if (r.pre > 0) r.put("\n") else if (r.table > 0) r.put(" ") else r.flush();
        if (t.empty) return if (std.meta.stringToEnum(Closed, n) != null) r.flush();
        if (std.meta.stringToEnum(Inline, n)) |k| {
            r.count(k).* += 1;
        } else if (headingOf(n)) |k| {
            try r.flush();
            r.kind = k;
        } else if (eq(n, "ul") or eq(n, "ol")) {
            try r.flush();
            if (r.depth < r.lists.len) {
                r.lists[r.depth] = if (eq(n, "ol")) .number else .bullet;
                r.depth += 1;
            }
        } else if (eq(n, "li")) {
            try r.flush();
            r.item_done = false;
        } else if (eq(n, "blockquote")) {
            try r.flush();
            r.quote += 1;
        } else if (eq(n, "pre")) {
            try r.flush();
            r.pre += 1;
        } else if (eq(n, "table")) {
            try r.flush();
            r.table += 1;
        } else if (r.table > 0 and eq(n, "tr")) {
            if (r.text.items.len > 0) try r.put("\n");
        } else if (r.table > 0 and (eq(n, "td") or eq(n, "th"))) {
            if (r.text.items.len > 0 and r.text.items[r.text.items.len - 1] != '\n') try r.put("\t");
        } else if (std.meta.stringToEnum(Closed, n) != null) try r.flush();
    }

    fn close(r: *Reader, n: []const u8) !void {
        if (skipped(n)) {
            r.skip -|= 1;
            return;
        }
        if (r.skip > 0) return;
        if (std.meta.stringToEnum(Inline, n)) |k| {
            r.count(k).* -|= 1;
        } else if (headingOf(n) != null) {
            try r.flush();
            r.kind = .p;
        } else if (eq(n, "ul") or eq(n, "ol")) {
            try r.flush();
            r.depth -|= 1;
            r.item_done = true;
        } else if (eq(n, "li")) {
            try r.flush();
        } else if (eq(n, "blockquote")) {
            try r.flush();
            r.quote -|= 1;
        } else if (eq(n, "pre")) {
            try r.flush();
            r.pre -|= 1;
        } else if (eq(n, "table")) {
            if (r.table == 1) try r.endTable();
            r.table -|= 1;
            try r.flush();
        } else if (std.meta.stringToEnum(Closed, n) != null) try r.flush();
    }

    fn endTable(r: *Reader) !void {
        const t = std.mem.trim(u8, r.text.items, " \n");
        // a table of one column is there for the layout
        if (std.mem.indexOfScalar(u8, t, '\t') == null) return;
        const own = try r.al.dupe(u8, t);
        const st = try r.al.alloc(doc.St, own.len);
        @memset(st, 0);
        try r.book.blocks.append(r.al, .{ .kind = .table, .text = own, .styles = st });
        r.text.clearRetainingCapacity();
        r.styles.clearRetainingCapacity();
    }
};

fn chapter(al: std.mem.Allocator, book: *Book, zip: *Zip, path: []const u8, html: []const u8) !void {
    var r: Reader = .{ .al = al, .book = book, .zip = zip, .path = path };
    var sc: Scanner = .{ .s = html };
    while (sc.next()) |t| switch (t) {
        .text => |s| if (r.skip == 0) try r.chars(s),
        .open => |o| try r.open(o),
        .close => |n| try r.close(n),
    };
    r.table = 0;
    try r.flush();
}

pub fn parse(gpa: std.mem.Allocator, data: []const u8) !Book {
    var book: Book = .{ .arena = .init(gpa) };
    errdefer book.deinit();
    const al = book.arena.allocator();
    var zip = try Zip.open(al, data);

    const root = blk: {
        var sc: Scanner = .{ .s = try zip.read(al, "META-INF/container.xml") };
        while (sc.next()) |t| if (t == .open and std.mem.eql(u8, t.open.name, "rootfile")) {
            if (attr(t.open.attrs, "full-path")) |p| break :blk try plain(al, p);
        };
        return error.NotEpub;
    };
    const Item = struct { path: []const u8, html: bool };
    var items: std.StringHashMapUnmanaged(Item) = .empty;
    var spine: std.ArrayList([]const u8) = .empty;
    var sc: Scanner = .{ .s = try zip.read(al, root) };
    var into: ?*[]const u8 = null;
    while (sc.next()) |t| switch (t) {
        .open => |o| {
            into = null;
            if (std.mem.eql(u8, o.name, "title") and book.title.len == 0) into = &book.title;
            if (std.mem.eql(u8, o.name, "creator") and book.author.len == 0) into = &book.author;
            if (std.mem.eql(u8, o.name, "item")) {
                const id = attr(o.attrs, "id") orelse continue;
                const href = attr(o.attrs, "href") orelse continue;
                const mime = attr(o.attrs, "media-type") orelse "";
                try items.put(al, id, .{ .path = try resolve(al, root, try plain(al, href)), .html = std.mem.indexOf(u8, mime, "html") != null });
            }
            if (std.mem.eql(u8, o.name, "itemref")) if (attr(o.attrs, "idref")) |id| try spine.append(al, id);
        },
        .text => |s| if (into) |p| {
            p.* = try plain(al, s);
        },
        .close => into = null,
    };
    // copy protection encrypts the chapters; some books only scramble their fonts, which is fine
    const locked = zip.read(al, "META-INF/encryption.xml") catch "";
    for (spine.items) |id| {
        const it = items.get(id) orelse continue;
        if (!it.html) continue;
        if (std.mem.indexOf(u8, locked, it.path) != null) return error.Protected;
        const html = zip.read(al, it.path) catch |e| if (e == error.Missing) continue else return e;
        try chapter(al, &book, &zip, it.path, html);
    }
    if (book.blocks.items.len == 0) return error.Empty;
    return book;
}

// ------------------------------------------------------------ pictures

/// Any picture the desktop can read (JPEG, GIF, WebP), as a PNG at `dest`. Uses gdk-pixbuf when
/// it is installed.
pub fn toPng(src: [:0]const u8, dest: [:0]const u8) bool {
    const Lib = struct {
        var h: ?*anyopaque = null;
        var tried = false;
    };
    if (!Lib.tried) {
        Lib.tried = true;
        Lib.h = c.dlopen("libgdk_pixbuf-2.0.so.0", c.RTLD_NOW | c.RTLD_LOCAL);
    }
    const h = Lib.h orelse return false;
    const load: *const fn ([*:0]const u8, ?*anyopaque) callconv(.c) ?*anyopaque = @ptrCast(c.dlsym(h, "gdk_pixbuf_new_from_file") orelse return false);
    const save: *const fn (*anyopaque, [*:0]const u8, [*:0]const u8, ?[*]const ?[*:0]const u8, ?[*]const ?[*:0]const u8, ?*anyopaque) callconv(.c) c_int = @ptrCast(c.dlsym(h, "gdk_pixbuf_savev") orelse return false);
    const unref: *const fn (*anyopaque) callconv(.c) void = @ptrCast(c.dlsym(h, "g_object_unref") orelse return false);
    const pb = load(src.ptr, null) orelse return false;
    defer unref(pb);
    const keys = [_]?[*:0]const u8{ "compression", null };
    const vals = [_]?[*:0]const u8{ "1", null };
    return save(pb, dest.ptr, "png", &keys, &vals, null) != 0;
}

// ------------------------------------------------------------ tests

fn testChapter(al: std.mem.Allocator, html: []const u8) !Book {
    var book: Book = .{ .arena = .init(al) };
    var zip: Zip = .{ .data = "", .entries = &.{} };
    try chapter(book.arena.allocator(), &book, &zip, "OEBPS/a.xhtml", html);
    return book;
}

test "chapter: headings, styles, lists, quotes, tables" {
    var b = try testChapter(std.testing.allocator,
        \\<html><head><title>No</title><style>p {}</style></head><body><h1>One <b>two</b></h1>
        \\<p>Some <b>bold</b> &amp; caf&eacute;&#8212;end
        \\ here</p><ul><li>a</li><li>b<ol><li>c</li></ol></li></ul><blockquote><p>Said</p></blockquote>
        \\<pre>x  y
        \\z</pre><table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2</td></tr></table></body></html>
    );
    defer b.deinit();
    const want = [_]struct { doc.Kind, u8, []const u8 }{
        .{ .h1, 0, "One two" },   .{ .p, 0, "Some bold & café—end here" }, .{ .bullet, 0, "a" },   .{ .bullet, 0, "b" },
        .{ .number, 1, "c" },     .{ .quote, 0, "Said" },                     .{ .code, 0, "x  y\nz" }, .{ .table, 0, "A\tB\n1\t2" },
    };
    try std.testing.expectEqual(want.len, b.blocks.items.len);
    for (want, b.blocks.items) |w, got| {
        try std.testing.expectEqual(w[0], got.kind);
        try std.testing.expectEqual(w[1], got.indent);
        try std.testing.expectEqualStrings(w[2], got.text);
        try std.testing.expectEqual(got.text.len, got.styles.len);
    }
    try std.testing.expect(font.Style.from(b.blocks.items[1].styles[5]).bold);
    try std.testing.expect(!font.Style.from(b.blocks.items[1].styles[0]).bold);
}

test "names in the zip" {
    var ar: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer ar.deinit();
    try std.testing.expectEqualStrings("OEBPS/img/a b.png", try resolve(ar.allocator(), "OEBPS/text/c.xhtml", "../img/a%20b.png#x"));
    try std.testing.expectEqualStrings("c.xhtml", try resolve(ar.allocator(), "content.opf", "c.xhtml"));
}

test "fuzz: damaged books never crash" {
    var prng: std.Random.DefaultPrng = .init(7);
    const rnd = prng.random();
    var buf: [400]u8 = undefined;
    for (0..3000) |_| {
        const alphabet = "<>/&;#x=\"' phlitrdbo\nPK\x01\x02\x05\x06\xc3\xff";
        for (&buf) |*ch| ch.* = alphabet[rnd.uintLessThan(usize, alphabet.len)];
        var b = try testChapter(std.testing.allocator, &buf);
        b.deinit();
        std.mem.writeInt(u32, buf[buf.len - 22 ..][0..4], 0x06054b50, .little);
        if (parse(std.testing.allocator, &buf)) |x| {
            var y = x;
            y.deinit();
        } else |_| {}
    }
}
