const std = @import("std");
const c = @import("c");
const sys = @import("sys.zig");

const H = ?*anyopaque;

const Api = struct {
    create: *const fn ([*:0]const u8, [*:0]const u8) callconv(.c) H,
    spell: *const fn (H, [*:0]const u8) callconv(.c) c_int,
    suggest: *const fn (H, *?[*][*:0]u8, [*:0]const u8) callconv(.c) c_int,
    free_list: *const fn (H, *?[*][*:0]u8, c_int) callconv(.c) void,
    add: *const fn (H, [*:0]const u8) callconv(.c) c_int,
};

pub const Speller = struct {
    gpa: std.mem.Allocator,
    api: ?Api = null,
    h: H = null,
    tried: bool = false,
    cache: std.StringHashMapUnmanaged(bool) = .empty,

    pub fn deinit(s: *Speller) void {
        var it = s.cache.keyIterator();
        while (it.next()) |k| s.gpa.free(k.*);
        s.cache.deinit(s.gpa);
    }

    fn sym(h: ?*anyopaque, comptime T: type, name: [:0]const u8) ?T {
        const p = c.dlsym(h, name.ptr) orelse return null;
        return @ptrCast(p);
    }

    fn wordsPath(buf: []u8) ?[]const u8 {
        if (sys.getenv("LEKHA_DIR")) |d| if (d.len > 0) return std.fmt.bufPrint(buf, "{s}/.words", .{d}) catch null;
        if (sys.getenv("XDG_CONFIG_HOME")) |d| if (d.len > 0) return std.fmt.bufPrint(buf, "{s}/lekha/words", .{d}) catch null;
        const home = sys.getenv("HOME") orelse return null;
        return std.fmt.bufPrint(buf, "{s}/.config/lekha/words", .{home}) catch null;
    }

    fn ready(s: *Speller) bool {
        if (s.h != null) return true;
        if (s.tried) return false;
        s.tried = true;
        const lib = c.dlopen("libhunspell-1.7.so.0", c.RTLD_NOW | c.RTLD_LOCAL) orelse c.dlopen("libhunspell.so", c.RTLD_NOW | c.RTLD_LOCAL) orelse return false;
        s.api = .{
            .create = sym(lib, @FieldType(Api, "create"), "Hunspell_create") orelse return false,
            .spell = sym(lib, @FieldType(Api, "spell"), "Hunspell_spell") orelse return false,
            .suggest = sym(lib, @FieldType(Api, "suggest"), "Hunspell_suggest") orelse return false,
            .free_list = sym(lib, @FieldType(Api, "free_list"), "Hunspell_free_list") orelse return false,
            .add = sym(lib, @FieldType(Api, "add"), "Hunspell_add") orelse return false,
        };
        var ab: [512]u8 = undefined;
        var db: [512]u8 = undefined;
        const base = sys.getenv("LEKHA_DICT") orelse "/usr/share/hunspell/en_US";
        const aff = std.fmt.bufPrintSentinel(&ab, "{s}.aff", .{base}, 0) catch return false;
        const dic = std.fmt.bufPrintSentinel(&db, "{s}.dic", .{base}, 0) catch return false;
        if (!sys.exists(aff) or !sys.exists(dic)) return false;
        s.h = s.api.?.create(aff.ptr, dic.ptr) orelse return false;
        var pb: [1024]u8 = undefined;
        if (wordsPath(&pb)) |p| if (sys.readFile(s.gpa, p, 1 << 20)) |data| {
            defer s.gpa.free(data);
            var it = std.mem.tokenizeAny(u8, data, "\r\n");
            while (it.next()) |w| {
                var zb: [128]u8 = undefined;
                const z = std.fmt.bufPrintSentinel(&zb, "{s}", .{w}, 0) catch continue;
                _ = s.api.?.add(s.h, z.ptr);
            }
        } else |_| {};
        return true;
    }

    pub fn available(s: *Speller) bool {
        return s.ready();
    }

    pub fn correct(s: *Speller, word: []const u8) bool {
        if (word.len < 2 or word.len > 60) return true;
        if (s.cache.get(word)) |v| return v;
        if (!s.ready()) return true;
        var zb: [128]u8 = undefined;
        const z = std.fmt.bufPrintSentinel(&zb, "{s}", .{word}, 0) catch return true;
        const ok = s.api.?.spell(s.h, z.ptr) != 0;
        if (s.cache.count() > 50_000) {
            var it = s.cache.keyIterator();
            while (it.next()) |k| s.gpa.free(k.*);
            s.cache.clearRetainingCapacity();
        }
        const k = s.gpa.dupe(u8, word) catch return ok;
        s.cache.put(s.gpa, k, ok) catch s.gpa.free(k);
        return ok;
    }

    pub fn suggestions(s: *Speller, word: []const u8, out: [][]u8, buf: []u8) usize {
        if (!s.ready()) return 0;
        var zb: [128]u8 = undefined;
        const z = std.fmt.bufPrintSentinel(&zb, "{s}", .{word}, 0) catch return 0;
        var list: ?[*][*:0]u8 = null;
        const n = s.api.?.suggest(s.h, &list, z.ptr);
        if (n <= 0 or list == null) return 0;
        defer s.api.?.free_list(s.h, &list, n);
        var used: usize = 0;
        var k: usize = 0;
        for (0..@intCast(n)) |i| {
            if (k >= out.len) break;
            const w = std.mem.span(list.?[i]);
            if (used + w.len > buf.len) break;
            @memcpy(buf[used .. used + w.len], w);
            out[k] = buf[used .. used + w.len];
            used += w.len;
            k += 1;
        }
        return k;
    }

    pub fn learn(s: *Speller, word: []const u8) void {
        if (!s.ready()) return;
        var zb: [128]u8 = undefined;
        const z = std.fmt.bufPrintSentinel(&zb, "{s}", .{word}, 0) catch return;
        _ = s.api.?.add(s.h, z.ptr);
        if (s.cache.getPtr(word)) |v| v.* = true;
        var pb: [1024]u8 = undefined;
        const p = wordsPath(&pb) orelse return;
        const old = sys.readFile(s.gpa, p, 1 << 20) catch s.gpa.dupe(u8, "") catch return;
        defer s.gpa.free(old);
        const next = std.fmt.allocPrint(s.gpa, "{s}{s}\n", .{ old, word }) catch return;
        defer s.gpa.free(next);
        if (std.fs.path.dirname(p)) |d| sys.makePath(d) catch {};
        sys.writeAtomic(p, next) catch |e| std.log.warn("could not save the word list {s}: {s}", .{ p, @errorName(e) });
    }
};

pub fn isWordByte(ch: u8) bool {
    return std.ascii.isAlphabetic(ch) or ch == '\'' or ch >= 0x80;
}
