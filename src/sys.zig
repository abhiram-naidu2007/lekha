//! Thin wrappers over libc for files, time and the environment. lekha talks to libc directly
//! (std's file API is changing release to release); every function here is small and checked.
const std = @import("std");
const c = @import("c");

pub const Error = error{ Io, NotFound, NameTooLong, OutOfMemory };

/// Monotonic clock in milliseconds (animation, input timing).
pub fn nowMs() i64 {
    var ts: c.struct_timespec = undefined;
    _ = c.clock_gettime(c.CLOCK_MONOTONIC, &ts);
    return @as(i64, ts.tv_sec) * 1000 + @divTrunc(@as(i64, ts.tv_nsec), 1_000_000);
}

pub fn nowNs() i64 {
    var ts: c.struct_timespec = undefined;
    _ = c.clock_gettime(c.CLOCK_MONOTONIC, &ts);
    return @as(i64, ts.tv_sec) * 1_000_000_000 + ts.tv_nsec;
}

/// Monotonic clock in seconds, as f64 (ink timing).
pub fn nowSec() f64 {
    var ts: c.struct_timespec = undefined;
    _ = c.clock_gettime(c.CLOCK_MONOTONIC, &ts);
    return @as(f64, @floatFromInt(ts.tv_sec)) + @as(f64, @floatFromInt(ts.tv_nsec)) * 1e-9;
}

/// Wall clock in milliseconds since the epoch (note dates).
pub fn wallMs() i64 {
    var ts: c.struct_timespec = undefined;
    _ = c.clock_gettime(c.CLOCK_REALTIME, &ts);
    return @as(i64, ts.tv_sec) * 1000 + @divTrunc(@as(i64, ts.tv_nsec), 1_000_000);
}

pub fn getenv(name: [:0]const u8) ?[]const u8 {
    const v = c.getenv(name.ptr) orelse return null;
    const s = std.mem.span(v);
    return if (s.len == 0) null else s;
}

/// A NUL-terminated copy of a path on the stack.
pub const PathZ = struct {
    buf: [4096]u8 = undefined,
    pub fn of(self: *PathZ, p: []const u8) Error![*:0]const u8 {
        if (p.len >= self.buf.len) return error.NameTooLong;
        @memcpy(self.buf[0..p.len], p);
        self.buf[p.len] = 0;
        return @ptrCast(&self.buf);
    }
};

pub fn readFile(gpa: std.mem.Allocator, path: []const u8, max: usize) Error![]u8 {
    var pz: PathZ = .{};
    const fd = c.open(try pz.of(path), c.O_RDONLY | c.O_CLOEXEC);
    if (fd < 0) return if (c.__errno_location().* == c.ENOENT) error.NotFound else error.Io;
    defer _ = c.close(fd);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var chunk: [65536]u8 = undefined;
    while (true) {
        const n = c.read(fd, &chunk, chunk.len);
        if (n < 0) {
            if (c.__errno_location().* == c.EINTR) continue;
            return error.Io;
        }
        if (n == 0) break;
        if (out.items.len + @as(usize, @intCast(n)) > max) return error.Io;
        try out.appendSlice(gpa, chunk[0..@intCast(n)]);
    }
    return out.toOwnedSlice(gpa);
}

fn writeAll(fd: c_int, data: []const u8) Error!void {
    var off: usize = 0;
    while (off < data.len) {
        const n = c.write(fd, data.ptr + off, data.len - off);
        if (n < 0) {
            if (c.__errno_location().* == c.EINTR) continue;
            return error.Io;
        }
        off += @intCast(n);
    }
}

/// Crash-safe replace: write a temporary file next to the target, fsync it, rename it over the
/// target, then fsync the directory. A crash at any point leaves either the old or the new file.
pub fn writeAtomic(path: []const u8, data: []const u8) Error!void {
    var tmp_buf: [4096]u8 = undefined;
    const tmp = std.fmt.bufPrint(&tmp_buf, "{s}.tmp", .{path}) catch return error.NameTooLong;
    var pz_tmp: PathZ = .{};
    var pz: PathZ = .{};
    const tmpz = try pz_tmp.of(tmp);
    const fd = c.open(tmpz, c.O_WRONLY | c.O_CREAT | c.O_TRUNC | c.O_CLOEXEC, @as(c_uint, 0o644));
    if (fd < 0) return error.Io;
    writeAll(fd, data) catch |e| {
        _ = c.close(fd);
        _ = c.unlink(tmpz);
        return e;
    };
    if (c.fsync(fd) != 0) {
        _ = c.close(fd);
        _ = c.unlink(tmpz);
        return error.Io;
    }
    _ = c.close(fd);
    if (c.rename(tmpz, try pz.of(path)) != 0) {
        _ = c.unlink(tmpz);
        return error.Io;
    }
    syncDir(std.fs.path.dirname(path) orelse ".");
}

fn syncDir(dir: []const u8) void {
    var pz: PathZ = .{};
    const z = pz.of(dir) catch return;
    const fd = c.open(z, c.O_RDONLY | c.O_DIRECTORY | c.O_CLOEXEC);
    if (fd < 0) return;
    _ = c.fsync(fd);
    _ = c.close(fd);
}

/// mkdir -p
pub fn makePath(path: []const u8) Error!void {
    var pz: PathZ = .{};
    const z = try pz.of(path);
    var i: usize = 1;
    while (i <= path.len) : (i += 1) {
        if (i == path.len or path[i] == '/') {
            pz.buf[i] = 0;
            if (c.mkdir(z, 0o755) != 0 and c.__errno_location().* != c.EEXIST) return error.Io;
            if (i < path.len) pz.buf[i] = '/';
        }
    }
}

pub fn isDir(path: []const u8) bool {
    var pz: PathZ = .{};
    var st: c.struct_stat = undefined;
    if (c.stat(pz.of(path) catch return false, &st) != 0) return false;
    return (st.st_mode & c.S_IFMT) == c.S_IFDIR;
}

pub const Stamp = struct { mtime_ns: i64 = 0, size: u64 = 0 };

/// A file's change time and size (what tells a cached copy is still good).
pub fn stamp(path: []const u8) ?Stamp {
    var pz: PathZ = .{};
    var st: c.struct_stat = undefined;
    if (c.stat(pz.of(path) catch return null, &st) != 0) return null;
    return .{ .mtime_ns = @as(i64, st.st_mtim.tv_sec) * std.time.ns_per_s + st.st_mtim.tv_nsec, .size = @intCast(st.st_size) };
}

pub fn exists(path: []const u8) bool {
    var pz: PathZ = .{};
    return c.access(pz.of(path) catch return false, c.F_OK) == 0;
}

pub fn rename(from: []const u8, to: []const u8) Error!void {
    var a: PathZ = .{};
    var b: PathZ = .{};
    if (c.rename(try a.of(from), try b.of(to)) != 0) return error.Io;
}

pub fn removeFile(path: []const u8) Error!void {
    var pz: PathZ = .{};
    if (c.unlink(try pz.of(path)) != 0) return error.Io;
}

pub fn removeHidden(gpa: std.mem.Allocator, dir: []const u8) void {
    var pz: PathZ = .{};
    const d = c.opendir(pz.of(dir) catch return) orelse return;
    defer _ = c.closedir(d);
    while (c.readdir(d)) |ent| {
        const name = std.mem.sliceTo(&ent.*.d_name, 0);
        if (name.len == 0 or name[0] != '.' or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
        const p = std.fmt.allocPrint(gpa, "{s}/{s}", .{ dir, name }) catch continue;
        defer gpa.free(p);
        var qz: PathZ = .{};
        _ = c.unlink(qz.of(p) catch continue);
    }
}

pub fn removeDir(path: []const u8) Error!void {
    var pz: PathZ = .{};
    if (c.rmdir(try pz.of(path)) != 0) return error.Io;
}

pub const Entry = struct { name: []u8, dir: bool };

/// Directory entries (no dot files), names owned by `gpa`.
pub fn listDir(gpa: std.mem.Allocator, path: []const u8) Error![]Entry {
    var pz: PathZ = .{};
    const d = c.opendir(try pz.of(path)) orelse return error.NotFound;
    defer _ = c.closedir(d);
    var out: std.ArrayList(Entry) = .empty;
    errdefer {
        for (out.items) |e| gpa.free(e.name);
        out.deinit(gpa);
    }
    while (c.readdir(d)) |ent| {
        const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&ent.*.d_name)), 0);
        if (name.len == 0 or name[0] == '.') continue;
        var full: [4096]u8 = undefined;
        const fp = std.fmt.bufPrint(&full, "{s}/{s}", .{ path, name }) catch continue;
        const dir = isDir(fp);
        try out.append(gpa, .{ .name = try gpa.dupe(u8, name), .dir = dir });
    }
    return out.toOwnedSlice(gpa);
}

pub fn freeEntries(gpa: std.mem.Allocator, es: []Entry) void {
    for (es) |e| gpa.free(e.name);
    gpa.free(es);
}

/// Small fast PRNG for ids (xoshiro256**, seeded from the clock, pid and stack address).
pub const Rng = struct {
    s: [4]u64,
    pub fn init() Rng {
        var ts: c.struct_timespec = undefined;
        _ = c.clock_gettime(c.CLOCK_REALTIME, &ts);
        var x: u64 = @as(u64, @bitCast(@as(i64, ts.tv_nsec))) ^ (@as(u64, @bitCast(@as(i64, ts.tv_sec))) << 20) ^ @as(u64, @intCast(c.getpid()));
        var local: u8 = 0;
        x ^= @intFromPtr(&local);
        var r: Rng = .{ .s = undefined };
        for (&r.s) |*s| {
            x +%= 0x9E3779B97F4A7C15;
            var z = x;
            z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
            z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
            s.* = z ^ (z >> 31);
        }
        return r;
    }
    pub fn next(r: *Rng) u64 {
        const result = std.math.rotl(u64, r.s[1] *% 5, 7) *% 9;
        const t = r.s[1] << 17;
        r.s[2] ^= r.s[0];
        r.s[3] ^= r.s[1];
        r.s[1] ^= r.s[2];
        r.s[0] ^= r.s[3];
        r.s[2] ^= t;
        r.s[3] = std.math.rotl(u64, r.s[3], 45);
        return result;
    }
};

var rng_state: ?Rng = null;

/// The process-wide generator, seeded on first use.
pub fn rng() *Rng {
    if (rng_state == null) rng_state = Rng.init();
    return &rng_state.?;
}

pub fn newId() u64 {
    var v = rng().next();
    if (v == 0) v = 1;
    return v;
}

test "ids are distinct" {
    const a = newId();
    const b = newId();
    try std.testing.expect(a != b and a != 0);
}
