const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const audio = @import("audio.zig");
const doc = @import("doc.zig");
const sys = @import("sys.zig");
const gl = @import("gl.zig");
const Rect = gl.Rect;

pub fn recPath(a: *App, buf: []u8, id: u64) ?[]const u8 {
    const i = a.note orelse return null;
    return std.fmt.bufPrint(buf, "{s}/rec-{x:0>16}.opus", .{ a.st.notes.items[i].dir, id }) catch null;
}

pub fn toggleRecord(a: *App) void {
    if (a.recorder != null) return stopRecord(a);
    if (a.rewind != null) return;
    if (!audio.available()) return a.say("Recording needs libopus, libogg and PulseAudio or PipeWire");
    stopPlayback(a);
    a.saveNow();
    const id = sys.newId();
    var pb: [4200]u8 = undefined;
    const p = recPath(a, &pb, id) orelse return;
    a.recorder = audio.Recorder.start(a.gpa, p) catch return a.say("Could not start the microphone");
    a.rec_id = id;
    a.rec_t0 = sys.wallMs();
    a.say("Recording. Everything you write now is linked to the sound");
    a.needs_frame = true;
}

pub fn stopRecord(a: *App) void {
    const r = a.recorder orelse return;
    const failed = r.failed.load(.acquire);
    const ms = r.finish();
    a.recorder = null;
    if (failed or ms < 300) {
        var pb: [4200]u8 = undefined;
        if (recPath(a, &pb, a.rec_id)) |p| sys.removeFile(p) catch {};
        a.say(if (failed) "The microphone stopped working, so nothing was kept" else "Too short to keep");
        return;
    }
    a.d.recordings.append(a.gpa, .{ .id = a.rec_id, .t = a.rec_t0, .ms = ms }) catch return;
    a.d.version += 1;
    a.changed();
    a.saveNow();
    var mb: [80]u8 = undefined;
    a.say(std.fmt.bufPrint(&mb, "Kept {d}:{d:0>2} of sound with this note", .{ ms / 60000, ms / 1000 % 60 }) catch "Kept");
}

pub fn openPlayback(a: *App, ri: usize, from_ms: u64) void {
    if (ri >= a.d.recordings.items.len) return a.say("This note has no recordings yet");
    if (a.recorder != null) return;
    stopPlayback(a);
    var pb: [4200]u8 = undefined;
    const p = recPath(a, &pb, a.d.recordings.items[ri].id) orelse return;
    const t = audio.loadTrack(a.gpa, p) catch return a.say("The recording's file is missing or damaged");
    a.track = t;
    a.track_idx = ri;
    a.player = audio.Player.start(a.gpa, &a.track.?, from_ms) catch {
        a.track.?.deinit(a.gpa);
        a.track = null;
        return a.say("Could not play sound");
    };
    a.player.?.speed.store(a.play_speed, .release);
    a.needs_frame = true;
}

const speeds = [_]u32{ 100, 125, 150, 200 };

pub fn cycleSpeed(a: *App) void {
    var k: usize = 0;
    for (speeds, 0..) |s, i| if (s == a.play_speed) {
        k = i;
    };
    a.play_speed = speeds[(k + 1) % speeds.len];
    if (a.player) |p| p.speed.store(a.play_speed, .release);
    var b: [32]u8 = undefined;
    var sb: [8]u8 = undefined;
    a.say(std.fmt.bufPrint(&b, "Playback speed {s}", .{speedText(a, &sb)}) catch "Speed changed");
}

fn speedText(a: *const App, buf: []u8) []const u8 {
    return std.fmt.bufPrint(buf, "{d}×", .{@as(f32, @floatFromInt(a.play_speed)) / 100}) catch "1×";
}

fn speedRect(a: *App) Rect {
    const bar = barRect(a);
    return .{ .x = bar.x + bar.w - a.u(98), .y = bar.y + (bar.h - a.u(22)) / 2, .w = a.u(40), .h = a.u(22) };
}

pub fn stopPlayback(a: *App) void {
    if (a.player) |p| p.stop();
    a.player = null;
    if (a.track) |*t| t.deinit(a.gpa);
    a.track = null;
    a.page.ink_now = 0;
    a.needs_frame = true;
}

pub fn stopAudio(a: *App) void {
    stopRecord(a);
    stopPlayback(a);
}

pub fn deleteRecording(a: *App, ri: usize) void {
    if (a.note == null or ri >= a.d.recordings.items.len) return a.say("This note has no recordings yet");
    if (a.recorder != null) return a.say("Stop recording first");
    const id = a.d.recordings.items[ri].id;
    stopPlayback(a);
    _ = a.d.recordings.orderedRemove(ri);
    var pb: [4200]u8 = undefined;
    if (recPath(a, &pb, id)) |p| sys.removeFile(p) catch |e| {
        if (e != error.FileNotFound) std.log.err("cannot remove {s}: {s}", .{ p, @errorName(e) });
    };
    a.d.version += 1;
    a.changed();
    a.saveNow();
    a.say("Deleted the recording");
}

pub fn deleteCurrentRecording(a: *App) void {
    if (a.d.recordings.items.len == 0) return a.say("This note has no recordings yet");
    const ri = if (a.player != null and a.track_idx < a.d.recordings.items.len) a.track_idx else a.d.recordings.items.len - 1;
    deleteRecording(a, ri);
}

pub fn togglePause(a: *App) void {
    if (a.player) |p| if (a.track_idx < a.d.recordings.items.len) {
        p.paused.store(!p.paused.load(.acquire), .release);
    } else openPlayback(a, if (a.d.recordings.items.len > 0) a.d.recordings.items.len - 1 else 0, 0);
    a.needs_frame = true;
}

pub fn playMs(a: *App) u64 {
    return if (a.player) |p| p.ms() else 0;
}

pub fn audioTick(a: *App, now: i64, next: *?i64) void {
    if (a.recorder == null and a.player == null) return;
    if (a.player) |p| {
        if (a.track_idx < a.d.recordings.items.len) {
            const rc = a.d.recordings.items[a.track_idx];
            a.page.ink_from = rc.t;
            a.page.ink_to = rc.t + @as(i64, @intCast(rc.ms));
            a.page.ink_now = rc.t + @as(i64, @intCast(p.ms()));
        }
        if (p.done.load(.acquire)) stopPlayback(a);
    }
    a.needs_frame = true;
    const due = now + 50;
    next.* = if (next.*) |n| @min(n, due) else due;
}

pub fn strokeMoment(a: *App, si: usize) ?struct { ri: usize, ms: u64 } {
    const s = a.d.strokes.items[si];
    if (s.t0 == 0) return null;
    var k = a.d.recordings.items.len;
    while (k > 0) {
        k -= 1;
        const rc = a.d.recordings.items[k];
        if (s.t0 >= rc.t and s.t0 <= rc.t + @as(i64, @intCast(rc.ms))) return .{ .ri = k, .ms = @intCast(s.t0 - rc.t) };
    }
    return null;
}

pub fn seekToStroke(a: *App, si: usize) bool {
    const m = strokeMoment(a, si) orelse return false;
    const from = m.ms -| 1500;
    if (a.player != null and a.track_idx == m.ri) {
        a.player.?.seek(from);
        a.player.?.paused.store(false, .release);
    } else openPlayback(a, m.ri, from);
    return true;
}

pub fn recButtonRect(a: *App) Rect {
    const first = a.headBtnRect(0);
    const extra = if (a.recorder != null) a.u(64) else if (a.d.recordings.items.len > 0) a.u(28) else 0;
    return .{ .x = first.x - a.u(30) - extra, .y = first.y, .w = first.w + extra, .h = first.h };
}

pub fn barRect(a: *App) Rect {
    const w = @min(a.u(520), a.canvasRect().w - a.u(40));
    const pr = a.paletteRect();
    return .{ .x = a.canvasRect().x + (a.canvasRect().w - w) / 2, .y = pr.y - a.u(50), .w = w, .h = a.u(38) };
}

pub fn drawAudio(a: *App) void {
    if (a.note == null or a.capture or a.tablet) return;
    const th = &a.th;
    const r = a.r;
    const rb = recButtonRect(a);
    const hot = a.hover(rb);
    if (hot or a.recorder != null) r.rectR(rb, th.surface1.alpha(0.9), rb.h * 0.25);
    const f = a.fonts.fileForWeight(.sans, .medium);
    const sz = a.u(11);
    if (a.recorder) |rec| {
        const pulse = 0.55 + 0.45 * @sin(@as(f32, @floatFromInt(@mod(sys.nowMs(), 2000))) / 2000 * 2 * std.math.pi);
        const d = a.u(9);
        r.rect(rb.x + a.u(8), rb.y + (rb.h - d) / 2, d, d, th.ink(.red).alpha(pulse), d / 2);
        const s: u64 = @intFromFloat(rec.seconds());
        var tb: [16]u8 = undefined;
        const ts = std.fmt.bufPrint(&tb, "{d}:{d:0>2}", .{ s / 60, s % 60 }) catch "";
        _ = a.text(ts, rb.x + a.u(22), rb.y + rb.h / 2 + sz * 0.36, f, sz, th.fg, null);
        const lv: f32 = @floatFromInt(rec.level.load(.acquire));
        const lh = @min(rb.h - a.u(10), (rb.h - a.u(10)) * std.math.sqrt(lv / 32768));
        r.rect(rb.x + rb.w - a.u(28), rb.y + (rb.h + lh) / 2 - lh, a.u(3), @max(lh, a.u(2)), th.ink(.red).alpha(0.7), a.u(1));
        a.icon(.mic, rb.x + rb.w - rb.h, rb.y, rb.h, th.ink(.red), false);
    } else if (a.d.recordings.items.len > 0) {
        a.icon(.play, rb.x, rb.y, rb.h, if (a.player != null) th.ink(.accent) else th.subtext, false);
        a.icon(.mic, rb.x + rb.w - rb.h, rb.y, rb.h, th.subtext, false);
    } else a.icon(.mic, rb.x, rb.y, rb.h, th.subtext, false);
    if (a.player == null or a.track == null) return;
    const p = a.player.?;
    const bar = barRect(a);
    r.shadow(bar, th.crust.alpha(0.35), bar.h / 2, a.u(10));
    r.border(bar, th.surface.alpha(0.98), th.surface1, 1, bar.h / 2);
    a.icon(if (p.paused.load(.acquire)) .play else .pause, bar.x + a.u(8), bar.y + (bar.h - a.u(26)) / 2, a.u(26), th.fg, false);
    const total = a.track.?.seconds();
    const now: f64 = @as(f64, @floatFromInt(p.ms())) / 1000;
    var tb: [32]u8 = undefined;
    const ns: u64 = @intFromFloat(now);
    const ts: u64 = @intFromFloat(total);
    const lbl = std.fmt.bufPrint(&tb, "{d}:{d:0>2} / {d}:{d:0>2}", .{ ns / 60, ns % 60, ts / 60, ts % 60 }) catch "";
    const lw = a.textW(lbl, f, sz);
    _ = a.text(lbl, bar.x + bar.w - lw - a.u(104), bar.y + bar.h / 2 + sz * 0.36, f, sz, th.subtext, null);
    if (a.d.recordings.items.len > 1) {
        const pr_rc = prevRect(a);
        const nx_rc = nextRect(a);
        _ = a.text("‹", pr_rc.x + a.u(4), pr_rc.y + a.u(15), f, a.u(13), if (a.hover(pr_rc)) th.fg else th.subtext, null);
        var ib: [24]u8 = undefined;
        const ilbl = std.fmt.bufPrint(&ib, "{d}/{d}", .{ a.track_idx + 1, a.d.recordings.items.len }) catch "";
        const iw = a.textW(ilbl, f, a.u(10));
        _ = a.text(ilbl, bar.x + a.u(65) - iw / 2, bar.y + bar.h / 2 + a.u(10) * 0.36, f, a.u(10), th.dim, null);
        _ = a.text("›", nx_rc.x + a.u(4), nx_rc.y + a.u(15), f, a.u(13), if (a.hover(nx_rc)) th.fg else th.subtext, null);
    }
    const tr = trackRect(a);
    r.rect(tr.x, tr.y, tr.w, tr.h, th.surface2, tr.h / 2);
    const frac: f32 = if (total > 0) @floatCast(@min(now / total, 1)) else 0;
    r.rect(tr.x, tr.y, tr.w * frac, tr.h, th.ink(.accent), tr.h / 2);
    for (a.d.strokes.items, 0..) |_, si| if (strokeMoment(a, si)) |m| if (m.ri == a.track_idx and total > 0) {
        const x = tr.x + tr.w * @as(f32, @floatCast(@as(f64, @floatFromInt(m.ms)) / 1000 / total));
        r.rect(x, tr.y + tr.h + a.u(2), 1, a.u(3), th.subtext.alpha(0.6), 0);
    };
    const sp = speedRect(a);
    if (a.hover(sp) or a.play_speed != 100) r.rectR(sp, th.surface2.alpha(0.8), a.u(6));
    var spb: [8]u8 = undefined;
    const spt = speedText(a, &spb);
    const spw = a.textW(spt, f, a.u(10.5));
    _ = a.text(spt, sp.x + (sp.w - spw) / 2, sp.y + sp.h / 2 + a.u(10.5) * 0.36, f, a.u(10.5), if (a.play_speed != 100) th.ink(.accent) else th.subtext, null);
    const dr = trashRect(a);
    a.icon(.trash, dr.x + a.u(2), dr.y + a.u(2), a.u(18), if (a.hover(dr)) th.ink(.red) else th.subtext, false);
    const xr = closeRect(a);
    _ = a.text("×", xr.x + a.u(6), xr.y + a.u(16), f, a.u(14), if (a.hover(xr)) th.fg else th.dim, null);
}

pub fn prevRect(a: *App) Rect {
    const bar = barRect(a);
    return .{ .x = bar.x + a.u(36), .y = bar.y + (bar.h - a.u(22)) / 2, .w = a.u(16), .h = a.u(22) };
}

pub fn nextRect(a: *App) Rect {
    const bar = barRect(a);
    return .{ .x = bar.x + a.u(78), .y = bar.y + (bar.h - a.u(22)) / 2, .w = a.u(16), .h = a.u(22) };
}

pub fn trashRect(a: *App) Rect {
    const bar = barRect(a);
    return .{ .x = bar.x + bar.w - a.u(56), .y = bar.y + (bar.h - a.u(22)) / 2, .w = a.u(22), .h = a.u(22) };
}

pub fn closeRect(a: *App) Rect {
    const bar = barRect(a);
    return .{ .x = bar.x + bar.w - a.u(30), .y = bar.y + (bar.h - a.u(22)) / 2, .w = a.u(22), .h = a.u(22) };
}

fn trackRect(a: *App) Rect {
    const bar = barRect(a);
    const left = if (a.d.recordings.items.len > 1) a.u(100) else a.u(44);
    return .{ .x = bar.x + left, .y = bar.y + bar.h / 2 - a.u(2), .w = @max(a.u(40), bar.w - left - a.u(204)), .h = a.u(4) };
}

pub fn audioPress(a: *App, x: f32, y: f32) bool {
    if (a.note == null or a.capture or a.tablet) return false;
    if (recButtonRect(a).contains(x, y)) {
        const rb = recButtonRect(a);
        if (a.recorder == null and a.d.recordings.items.len > 0 and x < rb.x + rb.h) togglePause(a) else toggleRecord(a);
        return true;
    }
    if (a.player == null) return false;
    const bar = barRect(a);
    if (!bar.contains(x, y)) return false;
    if (x < bar.x + a.u(36)) {
        togglePause(a);
        return true;
    }
    if (a.d.recordings.items.len > 1) {
        const n = a.d.recordings.items.len;
        if (prevRect(a).contains(x, y)) {
            openPlayback(a, (a.track_idx + n - 1) % n, 0);
            return true;
        }
        if (nextRect(a).contains(x, y)) {
            openPlayback(a, (a.track_idx + 1) % n, 0);
            return true;
        }
    }
    if (speedRect(a).contains(x, y)) {
        cycleSpeed(a);
        return true;
    }
    if (trashRect(a).contains(x, y)) {
        deleteRecording(a, a.track_idx);
        return true;
    }
    if (closeRect(a).contains(x, y)) {
        stopPlayback(a);
        return true;
    }
    const tr = trackRect(a);
    if (x >= tr.x and x <= tr.x + tr.w) {
        const f = (x - tr.x) / tr.w;
        a.player.?.seek(@intFromFloat(@max(0, f) * a.track.?.seconds() * 1000));
    }
    return true;
}
