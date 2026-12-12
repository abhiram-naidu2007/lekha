//! Writes notes to disk on a worker thread, so fsync never stalls typing or ink.
//! Jobs for the same file collapse into the newest one. Memory crosses threads, so every job
//! buffer comes from the C allocator (thread-safe), never from the app's allocator.
const std = @import("std");
const c = @import("c");
const sys = @import("sys.zig");

const alloc = std.heap.c_allocator;

const Job = struct { path: []u8, data: []u8 };

pub const Saver = struct {
    mutex: c.pthread_mutex_t = undefined,
    cond: c.pthread_cond_t = undefined,
    idle: c.pthread_cond_t = undefined,
    jobs: std.ArrayList(Job) = .empty,
    busy: bool = false,
    quit: bool = false,
    failed: u32 = 0,
    thread: c.pthread_t = undefined,

    pub fn start(s: *Saver) !void {
        s.* = .{};
        _ = c.pthread_mutex_init(&s.mutex, null);
        _ = c.pthread_cond_init(&s.cond, null);
        _ = c.pthread_cond_init(&s.idle, null);
        if (c.pthread_create(&s.thread, null, run, s) != 0) return error.Thread;
    }

    /// Queues `data` (allocated with std.heap.c_allocator; the saver takes it) for `path`.
    pub fn submit(s: *Saver, path: []const u8, data: []u8) !void {
        const p = alloc.dupe(u8, path) catch |e| {
            alloc.free(data);
            return e;
        };
        _ = c.pthread_mutex_lock(&s.mutex);
        defer _ = c.pthread_mutex_unlock(&s.mutex);
        for (s.jobs.items) |*j| if (std.mem.eql(u8, j.path, path)) {
            alloc.free(j.data);
            alloc.free(p);
            j.data = data;
            return;
        };
        s.jobs.append(alloc, .{ .path = p, .data = data }) catch |e| {
            alloc.free(p);
            alloc.free(data);
            return e;
        };
        _ = c.pthread_cond_signal(&s.cond);
    }

    /// Waits until every queued write is on disk.
    pub fn flush(s: *Saver) void {
        _ = c.pthread_mutex_lock(&s.mutex);
        while (s.jobs.items.len > 0 or s.busy) _ = c.pthread_cond_wait(&s.idle, &s.mutex);
        _ = c.pthread_mutex_unlock(&s.mutex);
    }

    pub fn stop(s: *Saver) void {
        s.flush();
        _ = c.pthread_mutex_lock(&s.mutex);
        s.quit = true;
        _ = c.pthread_cond_signal(&s.cond);
        _ = c.pthread_mutex_unlock(&s.mutex);
        _ = c.pthread_join(s.thread, null);
        s.jobs.deinit(alloc);
        _ = c.pthread_cond_destroy(&s.cond);
        _ = c.pthread_cond_destroy(&s.idle);
        _ = c.pthread_mutex_destroy(&s.mutex);
    }

    fn run(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
        const s: *Saver = @ptrCast(@alignCast(arg.?));
        _ = c.pthread_mutex_lock(&s.mutex);
        while (true) {
            while (s.jobs.items.len == 0 and !s.quit) _ = c.pthread_cond_wait(&s.cond, &s.mutex);
            if (s.jobs.items.len == 0 and s.quit) break;
            const j = s.jobs.orderedRemove(0);
            s.busy = true;
            _ = c.pthread_mutex_unlock(&s.mutex);
            sys.writeAtomic(j.path, j.data) catch |e| {
                std.log.err("cannot save {s}: {s}", .{ j.path, @errorName(e) });
                _ = @atomicRmw(u32, &s.failed, .Add, 1, .monotonic);
            };
            alloc.free(j.path);
            alloc.free(j.data);
            _ = c.pthread_mutex_lock(&s.mutex);
            s.busy = false;
            if (s.jobs.items.len == 0) _ = c.pthread_cond_broadcast(&s.idle);
        }
        _ = c.pthread_mutex_unlock(&s.mutex);
        return null;
    }
};

test "saver writes and collapses" {
    var s: Saver = undefined;
    try s.start();
    var dir_buf: [128]u8 = undefined;
    const dir = try std.fmt.bufPrint(&dir_buf, "/tmp/lekha-saver-test-{x}", .{sys.newId()});
    try sys.makePath(dir);
    var pb: [256]u8 = undefined;
    const p = try std.fmt.bufPrint(&pb, "{s}/a.json", .{dir});
    try s.submit(p, try alloc.dupe(u8, "one"));
    try s.submit(p, try alloc.dupe(u8, "two"));
    s.stop();
    const got = try sys.readFile(std.testing.allocator, p, 100);
    defer std.testing.allocator.free(got);
    try std.testing.expectEqualStrings("two", got);
    var zb: [256]u8 = undefined;
    _ = c.unlink(try std.fmt.bufPrintSentinel(&zb, "{s}", .{p}, 0));
    _ = c.rmdir(try std.fmt.bufPrintSentinel(&zb, "{s}", .{dir}, 0));
}
