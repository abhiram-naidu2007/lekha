//! One lekha window per notes folder. The window holds a lock; starting lekha again hands the
//! file (or "new note") to it through the inbox the window already watches, and brings that
//! window to the front. Two windows saving the same notes would overwrite each other.
const std = @import("std");
const c = @import("c");
const sys = @import("sys.zig");
const store = @import("store.zig");

pub const suffix = ".open";
/// what a request file holds instead of a path, to ask for an empty note
pub const new_note = "new";

/// Becomes the one window for the notes folder: true. False when another window has it; the
/// request was then handed over and this process should end.
pub fn claim(gpa: std.mem.Allocator, path: ?[]const u8, new: bool) bool {
    var rb: [1024]u8 = undefined;
    const root = store.Store.defaultRoot(&rb);
    var lb: [1200]u8 = undefined;
    const lock = lockPath(&lb, root) orelse return true;
    var pz: sys.PathZ = .{};
    const fd = c.open(pz.of(lock) catch return true, c.O_RDWR | c.O_CREAT | c.O_CLOEXEC, @as(c_uint, 0o600));
    if (fd < 0) return true;
    if (c.flock(fd, c.LOCK_EX | c.LOCK_NB) == 0) {
        // kept open on purpose: the lock ends with the process, however it ends
        var b: [24]u8 = undefined;
        const s = std.fmt.bufPrint(&b, "{d}\n", .{c.getpid()}) catch return true;
        _ = c.ftruncate(fd, 0);
        _ = c.write(fd, s.ptr, s.len);
        return true;
    }
    if (c.__errno_location().* != c.EWOULDBLOCK) {
        _ = c.close(fd);
        return true;
    }
    var b: [24]u8 = undefined;
    const n = c.read(fd, &b, b.len);
    _ = c.close(fd);
    if (path != null or new) post(root, path) catch {
        std.debug.print("lekha: cannot hand this to the open window\n", .{});
        std.process.exit(1);
    };
    if (n > 0) {
        const pid = std.fmt.parseInt(i64, std.mem.trim(u8, b[0..@intCast(n)], " \n"), 10) catch return false;
        focus(gpa, pid);
    }
    return false;
}

fn lockPath(buf: []u8, root: []const u8) ?[]const u8 {
    const run = sys.getenv("XDG_RUNTIME_DIR") orelse return null;
    return std.fmt.bufPrint(buf, "{s}/lekha-{x:0>16}.lock", .{ run, std.hash.Wyhash.hash(0, root) }) catch null;
}

/// Leaves a request in the inbox of the notes folder. Written whole, then renamed, so the
/// window never reads half of it.
pub fn post(root: []const u8, path: ?[]const u8) !void {
    var db: [1100]u8 = undefined;
    const dir = try std.fmt.bufPrint(&db, "{s}/.inbox", .{root});
    try sys.makePath(dir);
    var full: [c.PATH_MAX]u8 = undefined;
    var text: []const u8 = new_note;
    if (path) |p| {
        // the window has a working directory of its own
        var pz: sys.PathZ = .{};
        const real = c.realpath(try pz.of(p), &full) orelse return error.NotFound;
        text = std.mem.span(real);
    }
    var fb: [1200]u8 = undefined;
    try sys.writeAtomic(try std.fmt.bufPrint(&fb, "{s}/{x:0>16}" ++ suffix, .{ dir, sys.newId() }), text);
}

/// Asks niri to focus the window of process `pid`. A Wayland program cannot raise itself.
fn focus(gpa: std.mem.Allocator, pid: i64) void {
    const reply = niri(gpa, "\"Windows\"\n") orelse return;
    defer gpa.free(reply);
    const id = windowOf(gpa, reply, pid) orelse return;
    var b: [96]u8 = undefined;
    const ask = std.fmt.bufPrint(&b, "{{\"Action\":{{\"FocusWindow\":{{\"id\":{d}}}}}}}\n", .{id}) catch return;
    if (niri(gpa, ask)) |r| gpa.free(r);
}

fn windowOf(gpa: std.mem.Allocator, reply: []const u8, pid: i64) ?i64 {
    const v = std.json.parseFromSlice(std.json.Value, gpa, reply, .{}) catch return null;
    defer v.deinit();
    if (v.value != .object) return null;
    const ok = v.value.object.get("Ok") orelse return null;
    if (ok != .object) return null;
    const list = ok.object.get("Windows") orelse return null;
    if (list != .array) return null;
    for (list.array.items) |w| {
        if (w != .object) continue;
        const p = w.object.get("pid") orelse continue;
        const id = w.object.get("id") orelse continue;
        if (p == .integer and id == .integer and p.integer == pid) return id.integer;
    }
    return null;
}

/// One request to niri's socket and its one-line answer. Null under any other compositor.
fn niri(gpa: std.mem.Allocator, ask: []const u8) ?[]u8 {
    const path = sys.getenv("NIRI_SOCKET") orelse return null;
    var sa: c.struct_sockaddr_un = std.mem.zeroes(c.struct_sockaddr_un);
    if (path.len >= sa.sun_path.len) return null;
    sa.sun_family = c.AF_UNIX;
    for (path, 0..) |ch, i| sa.sun_path[i] = @bitCast(ch);
    const fd = c.socket(c.AF_UNIX, c.SOCK_STREAM | c.SOCK_CLOEXEC, 0);
    if (fd < 0) return null;
    defer _ = c.close(fd);
    if (c.connect(fd, .{ .__sockaddr__ = @ptrCast(&sa) }, @sizeOf(c.struct_sockaddr_un)) != 0) return null;
    if (c.write(fd, ask.ptr, ask.len) != @as(isize, @intCast(ask.len))) return null;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    var buf: [16384]u8 = undefined;
    while (std.mem.indexOfScalar(u8, out.items, '\n') == null) {
        var p = [_]c.struct_pollfd{.{ .fd = fd, .events = c.POLLIN, .revents = 0 }};
        if (c.poll(&p, 1, 1000) <= 0) return null;
        const n = c.read(fd, &buf, buf.len);
        if (n <= 0) return null;
        out.appendSlice(gpa, buf[0..@intCast(n)]) catch return null;
    }
    return out.toOwnedSlice(gpa) catch null;
}

test "the window of a process, from niri's answer" {
    const reply =
        \\{"Ok":{"Windows":[{"id":4,"app_id":"foot","pid":10},{"id":7,"app_id":"lekha","pid":22},{"id":8,"pid":null}]}}
    ;
    const gpa = std.testing.allocator;
    try std.testing.expectEqual(@as(?i64, 7), windowOf(gpa, reply, 22));
    try std.testing.expectEqual(@as(?i64, null), windowOf(gpa, reply, 23));
    try std.testing.expectEqual(@as(?i64, null), windowOf(gpa, "{\"Err\":\"no\"}", 22));
}
