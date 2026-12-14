const std = @import("std");
const c = @import("c");
const sys = @import("sys.zig");

pub const rate: u32 = 48000;
pub const frame: usize = 960;
pub const pre_skip: u16 = 312;

const OggPacket = extern struct { packet: [*]u8, bytes: c_long, b_o_s: c_long, e_o_s: c_long, granulepos: i64, packetno: i64 };
const OggPage = extern struct { header: [*]u8, header_len: c_long, body: [*]u8, body_len: c_long };
const SampleSpec = extern struct { format: c_int, rate: u32, channels: u8 };
const BufferAttr = extern struct { maxlength: u32, tlength: u32, prebuf: u32, minreq: u32, fragsize: u32 };

const Api = struct {
    enc_create: *const fn (i32, c_int, c_int, *c_int) callconv(.c) ?*anyopaque,
    enc_destroy: *const fn (*anyopaque) callconv(.c) void,
    encode: *const fn (*anyopaque, [*]const i16, c_int, [*]u8, i32) callconv(.c) i32,
    dec_create: *const fn (i32, c_int, *c_int) callconv(.c) ?*anyopaque,
    dec_destroy: *const fn (*anyopaque) callconv(.c) void,
    decode: *const fn (*anyopaque, ?[*]const u8, i32, [*]i16, c_int, c_int) callconv(.c) c_int,
    os_init: *const fn (*anyopaque, c_int) callconv(.c) c_int,
    os_clear: *const fn (*anyopaque) callconv(.c) c_int,
    os_packetin: *const fn (*anyopaque, *OggPacket) callconv(.c) c_int,
    os_pageout: *const fn (*anyopaque, *OggPage) callconv(.c) c_int,
    os_flush: *const fn (*anyopaque, *OggPage) callconv(.c) c_int,
    os_pagein: *const fn (*anyopaque, *OggPage) callconv(.c) c_int,
    os_packetout: *const fn (*anyopaque, *OggPacket) callconv(.c) c_int,
    sync_init: *const fn (*anyopaque) callconv(.c) c_int,
    sync_clear: *const fn (*anyopaque) callconv(.c) c_int,
    sync_buffer: *const fn (*anyopaque, c_long) callconv(.c) ?[*]u8,
    sync_wrote: *const fn (*anyopaque, c_long) callconv(.c) c_int,
    sync_pageout: *const fn (*anyopaque, *OggPage) callconv(.c) c_int,
    page_serialno: *const fn (*const OggPage) callconv(.c) c_int,
};

const Pulse = struct {
    new: *const fn (?[*:0]const u8, [*:0]const u8, c_int, ?[*:0]const u8, [*:0]const u8, *const SampleSpec, ?*const anyopaque, ?*const BufferAttr, *c_int) callconv(.c) ?*anyopaque,
    free: *const fn (*anyopaque) callconv(.c) void,
    read: *const fn (*anyopaque, *anyopaque, usize, *c_int) callconv(.c) c_int,
    write: *const fn (*anyopaque, *const anyopaque, usize, *c_int) callconv(.c) c_int,
    flush: *const fn (*anyopaque, *c_int) callconv(.c) c_int,
    latency: *const fn (*anyopaque, *c_int) callconv(.c) u64,
};

var api: ?Api = null;
var pulse: ?Pulse = null;
var tried = false;
var tried_pulse = false;

fn sym(h: *anyopaque, comptime T: type, name: [:0]const u8) ?T {
    const p = c.dlsym(h, name.ptr) orelse return null;
    return @ptrCast(@alignCast(p));
}

fn ensure() ?Api {
    if (api) |a| return a;
    if (tried) return null;
    tried = true;
    const ho = c.dlopen("libopus.so.0", c.RTLD_NOW | c.RTLD_LOCAL) orelse return null;
    const hg = c.dlopen("libogg.so.0", c.RTLD_NOW | c.RTLD_LOCAL) orelse return null;
    var a: Api = undefined;
    inline for (.{ .{ "enc_create", "opus_encoder_create" }, .{ "enc_destroy", "opus_encoder_destroy" }, .{ "encode", "opus_encode" }, .{ "dec_create", "opus_decoder_create" }, .{ "dec_destroy", "opus_decoder_destroy" }, .{ "decode", "opus_decode" } }) |p| {
        @field(a, p[0]) = sym(ho, @FieldType(Api, p[0]), p[1]) orelse return null;
    }
    inline for (.{ .{ "os_init", "ogg_stream_init" }, .{ "os_clear", "ogg_stream_clear" }, .{ "os_packetin", "ogg_stream_packetin" }, .{ "os_pageout", "ogg_stream_pageout" }, .{ "os_flush", "ogg_stream_flush" }, .{ "os_pagein", "ogg_stream_pagein" }, .{ "os_packetout", "ogg_stream_packetout" }, .{ "sync_init", "ogg_sync_init" }, .{ "sync_clear", "ogg_sync_clear" }, .{ "sync_buffer", "ogg_sync_buffer" }, .{ "sync_wrote", "ogg_sync_wrote" }, .{ "sync_pageout", "ogg_sync_pageout" }, .{ "page_serialno", "ogg_page_serialno" } }) |p| {
        @field(a, p[0]) = sym(hg, @FieldType(Api, p[0]), p[1]) orelse return null;
    }
    api = a;
    return a;
}

fn ensurePulse() ?Pulse {
    if (pulse) |p| return p;
    if (tried_pulse) return null;
    tried_pulse = true;
    const h = c.dlopen("libpulse-simple.so.0", c.RTLD_NOW | c.RTLD_LOCAL) orelse return null;
    var p: Pulse = undefined;
    inline for (.{ .{ "new", "pa_simple_new" }, .{ "free", "pa_simple_free" }, .{ "read", "pa_simple_read" }, .{ "write", "pa_simple_write" }, .{ "flush", "pa_simple_flush" }, .{ "latency", "pa_simple_get_latency" } }) |q| {
        @field(p, q[0]) = sym(h, @FieldType(Pulse, q[0]), q[1]) orelse return null;
    }
    pulse = p;
    return p;
}

pub fn available() bool {
    return ensure() != null and (fake() or ensurePulse() != null);
}

fn fake() bool {
    return sys.getenv("LEKHA_AUDIO_FAKE") != null;
}

fn opusHead() [19]u8 {
    var h: [19]u8 = undefined;
    @memcpy(h[0..8], "OpusHead");
    h[8] = 1;
    h[9] = 1;
    std.mem.writeInt(u16, h[10..12], pre_skip, .little);
    std.mem.writeInt(u32, h[12..16], rate, .little);
    std.mem.writeInt(i16, h[16..18], 0, .little);
    h[18] = 0;
    return h;
}

const tags_packet = "OpusTags" ++ "\x05\x00\x00\x00" ++ "lekha" ++ "\x00\x00\x00\x00";

pub const Recorder = struct {
    gpa: std.mem.Allocator,
    path: [:0]u8,
    thread: c.pthread_t = undefined,
    stop_flag: std.atomic.Value(bool) = .init(false),
    samples: std.atomic.Value(u64) = .init(0),
    level: std.atomic.Value(u32) = .init(0),
    failed: std.atomic.Value(bool) = .init(false),
    started: bool = false,

    pub fn start(gpa: std.mem.Allocator, path: []const u8) !*Recorder {
        _ = ensure() orelse return error.NoOpus;
        if (!fake()) _ = ensurePulse() orelse return error.NoPulse;
        const r = try gpa.create(Recorder);
        errdefer gpa.destroy(r);
        r.* = .{ .gpa = gpa, .path = try gpa.dupeSentinel(u8, path, 0) };
        if (c.pthread_create(&r.thread, null, run, r) != 0) {
            gpa.free(r.path);
            return error.Thread;
        }
        r.started = true;
        return r;
    }

    pub fn seconds(r: *const Recorder) f64 {
        return @as(f64, @floatFromInt(r.samples.load(.acquire))) / rate;
    }

    pub fn finish(r: *Recorder) u64 {
        r.stop_flag.store(true, .release);
        if (r.started) _ = c.pthread_join(r.thread, null);
        const n = r.samples.load(.acquire);
        r.gpa.free(r.path);
        r.gpa.destroy(r);
        return n * 1000 / rate;
    }

    fn run(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
        const r: *Recorder = @ptrCast(@alignCast(arg.?));
        r.record() catch r.failed.store(true, .release);
        return null;
    }

    fn record(r: *Recorder) !void {
        const a = ensure().?;
        const f = c.fopen(r.path.ptr, "wb") orelse return error.Open;
        defer _ = c.fclose(f);
        var err: c_int = 0;
        const enc = a.enc_create(@intCast(rate), 1, 2048, &err) orelse return error.Encoder;
        defer a.enc_destroy(enc);
        var os: [1024]u8 align(16) = undefined;
        _ = a.os_init(&os, @bitCast(@as(u32, @truncate(@as(u64, @bitCast(sys.wallMs()))))));
        defer _ = a.os_clear(&os);
        var head = opusHead();
        var tags = tags_packet.*;
        var pk: OggPacket = .{ .packet = &head, .bytes = head.len, .b_o_s = 1, .e_o_s = 0, .granulepos = 0, .packetno = 0 };
        _ = a.os_packetin(&os, &pk);
        try flushAll(a, &os, f);
        pk = .{ .packet = &tags, .bytes = tags.len, .b_o_s = 0, .e_o_s = 0, .granulepos = 0, .packetno = 1 };
        _ = a.os_packetin(&os, &pk);
        try flushAll(a, &os, f);
        var pa: ?*anyopaque = null;
        if (!fake()) {
            const p = pulse.?;
            const spec: SampleSpec = .{ .format = 3, .rate = rate, .channels = 1 };
            const attr: BufferAttr = .{ .maxlength = std.math.maxInt(u32), .tlength = std.math.maxInt(u32), .prebuf = std.math.maxInt(u32), .minreq = std.math.maxInt(u32), .fragsize = frame * 2 };
            pa = p.new(null, "lekha", 2, null, "note recording", &spec, null, &attr, &err) orelse return error.Pulse;
        }
        defer if (pa) |s| pulse.?.free(s);
        var pcm: [frame]i16 = undefined;
        var out: [1500]u8 = undefined;
        var n: u64 = 0;
        var phase: f32 = 0;
        var packetno: i64 = 2;
        var since_flush: usize = 0;
        while (true) {
            const last = r.stop_flag.load(.acquire);
            if (pa) |s| {
                if (pulse.?.read(s, &pcm, pcm.len * 2, &err) < 0) return error.Read;
            } else {
                for (&pcm) |*v| {
                    v.* = @intFromFloat(@sin(phase) * 6000);
                    phase += 2 * std.math.pi * 440.0 / @as(f32, rate);
                    if (phase > 2 * std.math.pi) phase -= 2 * std.math.pi;
                }
                _ = c.usleep(2000);
            }
            var peak: u32 = 0;
            for (pcm) |v| peak = @max(peak, @abs(@as(i32, v)));
            r.level.store(peak, .release);
            const len = a.encode(enc, &pcm, frame, &out, out.len);
            if (len < 0) return error.Encode;
            n += frame;
            pk = .{ .packet = &out, .bytes = len, .b_o_s = 0, .e_o_s = @intFromBool(last), .granulepos = @intCast(n), .packetno = packetno };
            packetno += 1;
            _ = a.os_packetin(&os, &pk);
            var pg: OggPage = undefined;
            while (a.os_pageout(&os, &pg) != 0) try writePage(f, &pg);
            since_flush += 1;
            if (since_flush >= 50) {
                since_flush = 0;
                _ = c.fflush(f);
            }
            r.samples.store(n, .release);
            if (last) break;
        }
        try flushAll(a, &os, f);
    }

    fn flushAll(a: Api, os: *anyopaque, f: *c.FILE) !void {
        var pg: OggPage = undefined;
        while (a.os_flush(os, &pg) != 0) try writePage(f, &pg);
    }

    fn writePage(f: *c.FILE, pg: *const OggPage) !void {
        if (c.fwrite(pg.header, 1, @intCast(pg.header_len), f) != @as(usize, @intCast(pg.header_len))) return error.Write;
        if (c.fwrite(pg.body, 1, @intCast(pg.body_len), f) != @as(usize, @intCast(pg.body_len))) return error.Write;
    }
};

pub const Track = struct {
    data: []u8,
    packets: std.ArrayList(struct { off: u32, len: u16, end: u64 }) = .empty,
    total: u64 = 0,

    pub fn deinit(t: *Track, gpa: std.mem.Allocator) void {
        gpa.free(t.data);
        t.packets.deinit(gpa);
    }

    pub fn seconds(t: *const Track) f64 {
        return @as(f64, @floatFromInt(t.total -| pre_skip)) / rate;
    }
};

pub fn loadTrack(gpa: std.mem.Allocator, path: []const u8) !Track {
    const a = ensure() orelse return error.NoOpus;
    const raw = try sys.readFile(gpa, path, 1 << 30);
    defer gpa.free(raw);
    var t: Track = .{ .data = &.{} };
    var body: std.ArrayList(u8) = .empty;
    errdefer body.deinit(gpa);
    errdefer t.packets.deinit(gpa);
    var oy: [256]u8 align(16) = undefined;
    _ = a.sync_init(&oy);
    defer _ = a.sync_clear(&oy);
    var os: [1024]u8 align(16) = undefined;
    var os_live = false;
    defer if (os_live) {
        _ = a.os_clear(&os);
    };
    const buf = a.sync_buffer(&oy, @intCast(raw.len)) orelse return error.Ogg;
    @memcpy(buf[0..raw.len], raw);
    _ = a.sync_wrote(&oy, @intCast(raw.len));
    var pg: OggPage = undefined;
    var seen: usize = 0;
    var last_end: u64 = 0;
    while (a.sync_pageout(&oy, &pg) == 1) {
        if (!os_live) {
            _ = a.os_init(&os, a.page_serialno(&pg));
            os_live = true;
        }
        _ = a.os_pagein(&os, &pg);
        var pk: OggPacket = undefined;
        while (a.os_packetout(&os, &pk) == 1) {
            seen += 1;
            if (seen <= 2) continue;
            const bytes: usize = @intCast(@max(pk.bytes, 0));
            if (bytes == 0 or bytes > 1500) continue;
            const off: u32 = @intCast(body.items.len);
            try body.appendSlice(gpa, pk.packet[0..bytes]);
            last_end += frame;
            try t.packets.append(gpa, .{ .off = off, .len = @intCast(bytes), .end = last_end });
        }
    }
    t.total = last_end;
    t.data = try body.toOwnedSlice(gpa);
    return t;
}

/// Plays faster without raising the voice (WSOLA): pieces of the sound are laid over each
/// other where they match best, and the input moves on faster than the output.
pub const Stretch = struct {
    const piece = 2880; // 60 ms
    const over = 480; // 10 ms of crossfade
    const reach = 720; // 15 ms to look for the best match
    const step = piece - over; // what one piece adds to the output

    in: [12288]i16 = undefined,
    n: usize = 0,
    tail: [over]i16 = undefined,
    joined: bool = false,

    pub fn reset(s: *Stretch) void {
        s.n = 0;
        s.joined = false;
    }

    /// Takes `pcm` (5760 samples at most) and returns what is ready, in `out`.
    pub fn push(s: *Stretch, pcm: []const i16, percent: u32, out: *[16384]i16) []const i16 {
        @memcpy(s.in[s.n..][0..pcm.len], pcm);
        s.n += pcm.len;
        const used = step * percent / 100;
        var o: usize = 0;
        while (s.n >= @max(piece + reach, used) and o + step <= out.len) {
            const at = if (s.joined) s.match() else 0;
            const p = s.in[at..][0..piece];
            for (0..over) |i| {
                const w: i32 = @intCast(i);
                out[o + i] = if (s.joined) @intCast(@divTrunc(@as(i32, s.tail[i]) * (over - w) + @as(i32, p[i]) * w, over)) else p[i];
            }
            @memcpy(out[o + over ..][0 .. step - over], p[over..step]);
            @memcpy(&s.tail, p[step..]);
            s.joined = true;
            o += step;
            std.mem.copyForwards(i16, s.in[0 .. s.n - used], s.in[used..s.n]);
            s.n -= used;
        }
        return out[0..o];
    }

    fn match(s: *const Stretch) usize {
        var best: usize = 0;
        var top: f32 = -std.math.inf(f32);
        var k: usize = 0;
        while (k < reach) : (k += 4) {
            var dot: f32 = 0;
            var energy: f32 = 1;
            var i: usize = 0;
            while (i < over) : (i += 2) {
                const x: f32 = @floatFromInt(s.in[k + i]);
                dot += x * @as(f32, @floatFromInt(s.tail[i]));
                energy += x * x;
            }
            const score = dot / @sqrt(energy);
            if (score > top) {
                top = score;
                best = k;
            }
        }
        return best;
    }
};

test "faster playback is shorter and keeps its pitch" {
    var s: Stretch = .{};
    var out: [16384]i16 = undefined;
    var total: usize = 0;
    var ups: usize = 0;
    var last: i16 = 0;
    var t: usize = 0;
    for (0..100) |_| {
        var pcm: [960]i16 = undefined;
        for (&pcm) |*x| {
            x.* = @intFromFloat(8000 * @sin(@as(f32, @floatFromInt(t % 48000)) / 48000 * 440 * std.math.tau));
            t += 1;
        }
        for (s.push(&pcm, 200, &out)) |x| {
            if (last < 0 and x >= 0) ups += 1;
            last = x;
            total += 1;
        }
    }
    const secs = @as(f32, @floatFromInt(total)) / 48000;
    try std.testing.expect(@abs(secs - 1) < 0.1);
    try std.testing.expect(@abs(@as(f32, @floatFromInt(ups)) / secs - 440) < 12);
}

pub const Player = struct {
    gpa: std.mem.Allocator,
    track: *const Track,
    thread: c.pthread_t = undefined,
    stop_flag: std.atomic.Value(bool) = .init(false),
    seek_to: std.atomic.Value(i64) = .init(-1),
    pos: std.atomic.Value(u64) = .init(0),
    paused: std.atomic.Value(bool) = .init(false),
    /// percent: 100 as recorded, 200 twice as fast
    speed: std.atomic.Value(u32) = .init(100),
    done: std.atomic.Value(bool) = .init(false),

    pub fn start(gpa: std.mem.Allocator, track: *const Track, from_ms: u64) !*Player {
        _ = ensure() orelse return error.NoOpus;
        if (!fake()) _ = ensurePulse() orelse return error.NoPulse;
        const p = try gpa.create(Player);
        p.* = .{ .gpa = gpa, .track = track };
        p.seek_to.store(@intCast(from_ms), .release);
        if (c.pthread_create(&p.thread, null, run, p) != 0) {
            gpa.destroy(p);
            return error.Thread;
        }
        return p;
    }

    pub fn ms(p: *const Player) u64 {
        return p.pos.load(.acquire) * 1000 / rate;
    }

    pub fn seek(p: *Player, to_ms: u64) void {
        p.seek_to.store(@intCast(to_ms), .release);
    }

    pub fn stop(p: *Player) void {
        p.stop_flag.store(true, .release);
        _ = c.pthread_join(p.thread, null);
        p.gpa.destroy(p);
    }

    fn run(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
        const p: *Player = @ptrCast(@alignCast(arg.?));
        p.play() catch {};
        p.done.store(true, .release);
        return null;
    }

    fn play(p: *Player) !void {
        const a = ensure().?;
        var err: c_int = 0;
        var dec = a.dec_create(@intCast(rate), 1, &err) orelse return error.Decoder;
        defer a.dec_destroy(dec);
        var pa: ?*anyopaque = null;
        if (!fake()) {
            const spec: SampleSpec = .{ .format = 3, .rate = rate, .channels = 1 };
            const attr: BufferAttr = .{ .maxlength = std.math.maxInt(u32), .tlength = rate / 10 * 2, .prebuf = std.math.maxInt(u32), .minreq = std.math.maxInt(u32), .fragsize = std.math.maxInt(u32) };
            pa = pulse.?.new(null, "lekha", 1, null, "note recording", &spec, null, &attr, &err) orelse return error.Pulse;
        }
        defer if (pa) |s| pulse.?.free(s);
        const pk = p.track.packets.items;
        var i: usize = 0;
        var pcm: [5760]i16 = undefined;
        var fast: Stretch = .{};
        var fast_out: [16384]i16 = undefined;
        while (!p.stop_flag.load(.acquire)) {
            const want = p.seek_to.swap(-1, .acq_rel);
            if (want >= 0) {
                const target: u64 = @as(u64, @intCast(want)) * rate / 1000 + pre_skip;
                i = 0;
                while (i < pk.len and pk[i].end < target) i += 1;
                a.dec_destroy(dec);
                dec = a.dec_create(@intCast(rate), 1, &err) orelse return error.Decoder;
                var k = i -| 3;
                while (k < i) : (k += 1) _ = a.decode(dec, p.track.data.ptr + pk[k].off, pk[k].len, &pcm, pcm.len, 0);
                p.pos.store(if (i > 0) pk[i - 1].end -| pre_skip else 0, .release);
                if (pa) |s| _ = pulse.?.flush(s, &err);
                fast.reset();
            }
            if (p.paused.load(.acquire)) {
                _ = c.usleep(10_000);
                continue;
            }
            if (i >= pk.len) {
                if (pa) |s| {
                    var left = @min(pulse.?.latency(s, &err), 2_000_000);
                    while (left > 0 and !p.stop_flag.load(.acquire) and p.seek_to.load(.acquire) < 0) {
                        const step = @min(left, 10_000);
                        _ = c.usleep(@intCast(step));
                        left -= step;
                    }
                    if (p.seek_to.load(.acquire) >= 0) continue;
                }
                break;
            }
            const got = a.decode(dec, p.track.data.ptr + pk[i].off, pk[i].len, &pcm, pcm.len, 0);
            i += 1;
            if (got <= 0) continue;
            const speed = p.speed.load(.acquire);
            const heard = pcm[0..@intCast(got)];
            if (speed <= 100) fast.reset();
            const play_now = if (speed <= 100) heard else fast.push(heard, speed, &fast_out);
            if (pa) |s| {
                if (play_now.len > 0 and pulse.?.write(s, play_now.ptr, play_now.len * 2, &err) < 0) return error.Write;
                // what waits in the sound server covers more of the recording when played faster
                const lat = pulse.?.latency(s, &err) * rate / 1_000_000 * @max(speed, 100) / 100;
                p.pos.store((pk[i - 1].end -| pre_skip) -| lat, .release);
            } else {
                _ = c.usleep(1000);
                p.pos.store(pk[i - 1].end -| pre_skip, .release);
            }
        }
    }
};

test "a recording round-trips through Ogg Opus" {
    if (ensure() == null) return error.SkipZigTest;
    _ = c.setenv("LEKHA_AUDIO_FAKE", "1", 1);
    const gpa = std.testing.allocator;
    var pb: [128]u8 = undefined;
    const path = try std.fmt.bufPrint(&pb, "/tmp/lekha-audio-{x}.opus", .{std.testing.random_seed});
    defer sys.removeFile(path) catch {};
    const r = try Recorder.start(gpa, path);
    _ = c.usleep(120_000);
    const ms = r.finish();
    try std.testing.expect(ms >= 100);
    var t = try loadTrack(gpa, path);
    defer t.deinit(gpa);
    try std.testing.expect(t.packets.items.len >= 5);
    try std.testing.expect(@abs(t.seconds() * 1000 - @as(f64, @floatFromInt(ms))) < 40);
}
