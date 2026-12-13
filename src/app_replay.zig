const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const sys = app.sys;
const doc = app.doc;
const ink = app.ink;
const page_mod = app.page_mod;
const tape = app.tape;
const Color = app.Color;
const Rect = app.Rect;
const Mods = app.Mods;
const init = App.init;
const deinit = App.deinit;
const u = App.u;
const canvasRect = App.canvasRect;
const say = App.say;
const pg = App.pg;
const saveNow = App.saveNow;
const open = App.open;
const changed = App.changed;
const text = App.text;
const textW = App.textW;
const frame = App.frame;
const hover = App.hover;
const clampSel = App.clampSel;
const replaceAll = App.replaceAll;
const blk = App.blk;

// ------------------------------------------------------------ replay (the note's tape)

pub const Rewind = struct {
    rp: tape.Replay,
    /// the note itself, put aside while the page shows the past
    real: doc.Doc,
    /// position on the tape, in active ms (long pauses squeezed)
    pos: i64 = 0,
    /// tape ms per wall ms; 0 is paused, negative plays backwards
    speed: f32 = 0,
    last_ns: i64 = 0,
    drag: bool = false,
    /// the stroke drawn partly during playback (event index), decoded once
    live: ?usize = null,
    live_pts: std.ArrayList(doc.Point) = .empty,
    live_s: doc.SavedStroke = undefined,
    live_ms: u32 = 0,
};

/// Reads the open note again from disk (tests: a new editing session).
pub fn reopenPub(a: *App) void {
    const i = a.note orelse return;
    a.open(i);
}

pub fn enterReplay(a: *App) void {
    if (a.rewind != null) return;
    const i = a.note orelse return;
    a.saveNow();
    const rw = a.gpa.create(Rewind) catch return;
    rw.* = .{ .rp = undefined, .real = a.d };
    a.d = doc.Doc.init(a.gpa);
    rw.rp = tape.Replay.load(a.gpa, a.st.notes.items[i].dir, &a.d) catch {
        a.d.deinit();
        a.d = rw.real;
        a.gpa.destroy(rw);
        a.say("Nothing to replay yet. lekha starts recording as soon as you write");
        return;
    };
    rw.pos = rw.rp.length();
    a.rewind = rw;
    a.ring = null;
    a.brush_card = false;
    a.ink_sel.clearRetainingCapacity();
    a.page.reset();
    a.sel = .{};
    a.needs_frame = true;
}

/// Leaves replay; with `restore`, the note becomes the moment shown (one undoable change).
pub fn exitReplay(a: *App, restore: bool) void {
    const rw = a.rewind orelse return;
    a.rewind = null;
    var moment = a.d;
    a.d = rw.real;
    rw.rp.deinit();
    rw.live_pts.deinit(a.gpa);
    a.gpa.destroy(rw);
    a.page.reset();
    if (restore and moment.blocks.items.len > 0) {
        a.d.begin(a.sel, .other);
        a.d.replaceAll(&moment) catch {};
        a.d.commit(doc.Sel.caret(.{ .block = 0, .off = 0 }));
        a.changed();
    }
    moment.deinit();
    a.sel = a.clampSel(a.sel);
    a.needs_frame = true;
}

pub fn rewindSeekPub(a: *App, pos: i64) void {
    a.rewindSeek(pos);
}

pub fn rewindSeek(a: *App, pos: i64) void {
    const rw = a.rewind orelse return;
    rw.pos = std.math.clamp(pos, 0, rw.rp.length());
    rw.rp.seek(rw.rp.countAt(rw.pos)) catch {};
    a.sel = a.clampSel(.{});
    a.needs_frame = true;
}

/// Steps playback by the wall time since the last frame.
pub fn rewindPlay(a: *App) void {
    const rw = a.rewind orelse return;
    const now = sys.nowNs();
    const dt: f32 = if (rw.last_ns == 0) 16 else @as(f32, @floatFromInt(@min(now - rw.last_ns, 100 * std.time.ns_per_ms))) / std.time.ns_per_ms;
    rw.last_ns = now;
    const next = rw.pos + @as(i64, @intFromFloat(dt * rw.speed));
    a.rewindSeek(next);
    if (rw.pos >= rw.rp.length() and rw.speed > 0) rw.speed = 0;
    if (rw.pos <= 0 and rw.speed < 0) rw.speed = 0;
}

pub fn rewindKey(a: *App, sym: u32, m: Mods) void {
    const rw = a.rewind.?;
    rw.last_ns = 0;
    switch (sym) {
        c.XKB_KEY_Escape => a.exitReplay(false),
        c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => a.exitReplay(true),
        c.XKB_KEY_space => {
            if (rw.speed != 0) rw.speed = 0 else {
                if (rw.pos >= rw.rp.length()) a.rewindSeek(0);
                rw.speed = 1;
            }
        },
        c.XKB_KEY_k, c.XKB_KEY_K => rw.speed = 0,
        c.XKB_KEY_l, c.XKB_KEY_L => rw.speed = if (rw.speed <= 0) 1 else @min(rw.speed * 4, 256),
        c.XKB_KEY_j, c.XKB_KEY_J => rw.speed = if (rw.speed >= 0) -1 else @max(rw.speed * 4, -256),
        c.XKB_KEY_Left, c.XKB_KEY_Right => {
            // one change at a time (with Ctrl, ten seconds)
            rw.speed = 0;
            const k = rw.rp.countAt(rw.pos);
            const ev = rw.rp.events.items;
            if (m.ctrl) {
                a.rewindSeek(rw.pos + @as(i64, if (sym == c.XKB_KEY_Left) -10_000 else 10_000));
            } else if (sym == c.XKB_KEY_Left) {
                a.rewindSeek(if (k >= 2) ev[k - 2].act else 0);
            } else if (k < ev.len) a.rewindSeek(ev[k].act);
        },
        c.XKB_KEY_Home => a.rewindSeek(0),
        c.XKB_KEY_End => a.rewindSeek(rw.rp.length()),
        else => {},
    }
    a.needs_frame = true;
}

pub fn rewindBarRect(a: *const App) Rect {
    const cv = a.canvasRect();
    const w = @min(cv.w - a.u(40), a.u(720));
    const h = a.u(44);
    return .{ .x = @round(cv.x + (cv.w - w) / 2), .y = @round(cv.y + cv.h - h - a.u(16)), .w = @round(w), .h = h };
}

pub const RewindParts = struct { play: Rect, track: Rect, restore: Rect, close: Rect };

pub fn rewindParts(a: *const App) RewindParts {
    const br = a.rewindBarRect();
    const bs = a.u(30);
    const cy = br.y + (br.h - bs) / 2;
    const restore_w = a.u(68);
    return .{
        .play = .{ .x = br.x + a.u(8), .y = cy, .w = bs, .h = bs },
        .track = .{ .x = br.x + a.u(150), .y = br.y + a.u(10), .w = br.w - a.u(150) - restore_w - a.u(60), .h = br.h - a.u(20) },
        .restore = .{ .x = br.x + br.w - restore_w - a.u(44), .y = cy, .w = restore_w, .h = bs },
        .close = .{ .x = br.x + br.w - a.u(38), .y = cy, .w = bs, .h = bs },
    };
}

pub fn rewindPress(a: *App, x: f32, y: f32) void {
    const rw = a.rewind.?;
    const parts = a.rewindParts();
    rw.last_ns = 0;
    if (parts.play.contains(x, y)) return a.rewindKey(c.XKB_KEY_space, .{});
    if (parts.restore.contains(x, y)) return a.exitReplay(true);
    if (parts.close.contains(x, y)) return a.exitReplay(false);
    if (parts.track.inset(-a.u(6)).contains(x, y)) {
        rw.drag = true;
        rw.speed = 0;
        a.rewindTrackTo(x);
    }
}

pub fn rewindTrackTo(a: *App, x: f32) void {
    const rw = a.rewind orelse return;
    const t = a.rewindParts().track;
    const f = std.math.clamp((x - t.x) / t.w, 0, 1);
    a.rewindSeek(@intFromFloat(f * @as(f32, @floatFromInt(rw.rp.length()))));
}

pub fn drawRewindBar(a: *App) void {
    const rw = a.rewind.?;
    const r = a.r;
    const th = &a.th;
    const br = a.rewindBarRect();
    const parts = a.rewindParts();
    r.shadow(.{ .x = br.x, .y = br.y + a.u(3), .w = br.w, .h = br.h }, th.crust.alpha(if (th.paper) 0.18 else 0.55), br.h / 2, a.u(10));
    r.border(br, th.surface.alpha(0.97), th.surface1.alpha(0.9), 1, br.h / 2);
    // play / pause
    const pl = parts.play;
    if (a.hover(pl)) r.rectR(pl, th.surface1, pl.w / 2);
    if (rw.speed != 0) {
        const bw = a.u(3.5);
        r.rect(pl.x + pl.w * 0.36 - bw / 2, pl.y + pl.h * 0.3, bw, pl.h * 0.4, th.fg, 1);
        r.rect(pl.x + pl.w * 0.64 - bw / 2, pl.y + pl.h * 0.3, bw, pl.h * 0.4, th.fg, 1);
    } else {
        const cx = pl.x + pl.w * 0.54;
        const cy = pl.y + pl.h / 2;
        const k = pl.h * 0.22;
        const tri = [_][2]f32{ .{ cx - k * 0.8, cy - k }, .{ cx - k * 0.8, cy + k }, .{ cx + k, cy } };
        r.streamMesh(&tri, 0, 0, 1, th.fg, .solid);
    }
    // when: the wall time of the moment shown
    const f_med = a.fonts.fileForWeight(.sans, .medium);
    const sz = a.u(11);
    const k = rw.rp.countAt(rw.pos);
    var tb: [64]u8 = undefined;
    const when = if (k == 0) "start" else blk: {
        const ms = rw.rp.events.items[k - 1].t;
        break :blk timeLabel(&tb, ms);
    };
    _ = a.text(when, pl.x + pl.w + a.u(8), br.y + br.h / 2 + sz * 0.36, f_med, sz, th.subtext, a.u(100));
    // track: activity as faint bars, the part played filled, a knob at the position
    const tr = parts.track;
    const len = @max(rw.rp.length(), 1);
    const bins: usize = @intFromFloat(@max(8, @min(400, tr.w / a.u(3))));
    var counts: [400]u16 = @splat(0);
    var peak: u16 = 1;
    for (rw.rp.events.items) |e| {
        const bi: usize = @intCast(@min(bins - 1, @divTrunc(e.act * @as(i64, @intCast(bins)), len + 1)));
        counts[bi] +|= 1;
        peak = @max(peak, counts[bi]);
    }
    const bw = tr.w / @as(f32, @floatFromInt(bins));
    const played = tr.w * @as(f32, @floatFromInt(rw.pos)) / @as(f32, @floatFromInt(len));
    for (0..bins) |i| {
        if (counts[i] == 0) continue;
        const hgt = @max(a.u(2), tr.h * @sqrt(@as(f32, @floatFromInt(counts[i])) / @as(f32, @floatFromInt(peak))));
        const x = tr.x + @as(f32, @floatFromInt(i)) * bw;
        const on = x < tr.x + played;
        r.rect(x, tr.y + (tr.h - hgt) / 2, @max(1, bw - 1), hgt, if (on) th.ink(.accent).alpha(0.85) else th.subtext.alpha(0.35), 1);
    }
    const kx = tr.x + played;
    r.rect(kx - a.u(1), tr.y - a.u(3), a.u(2), tr.h + a.u(6), th.fg, 1);
    // speed, restore, close
    if (rw.speed != 0 and rw.speed != 1) {
        var sb: [16]u8 = undefined;
        const st = std.fmt.bufPrint(&sb, "{d}×", .{rw.speed}) catch "";
        _ = a.text(st, tr.x + tr.w + a.u(6), br.y + br.h / 2 + sz * 0.36, f_med, sz, th.subtext, null);
    }
    const rs = parts.restore;
    r.rectR(rs, if (a.hover(rs)) th.surface2 else th.surface1, rs.h / 2);
    const tw = a.textW("Restore", f_med, sz);
    _ = a.text("Restore", rs.x + (rs.w - tw) / 2, rs.y + rs.h / 2 + sz * 0.36, f_med, sz, th.fg, null);
    const cl = parts.close;
    if (a.hover(cl)) r.rectR(cl, th.surface1, cl.w / 2);
    const m = cl.w * 0.33;
    const xs = [_][2]f32{ .{ cl.x + m, cl.y + m }, .{ cl.x + cl.w - m, cl.y + cl.h - m } };
    const ys = [_][2]f32{ .{ cl.x + cl.w - m, cl.y + m }, .{ cl.x + m, cl.y + cl.h - m } };
    a.thinLine(xs, th.subtext);
    a.thinLine(ys, th.subtext);
}

pub fn thinLine(a: *App, ends: [2][2]f32, col: Color) void {
    const dx = ends[1][0] - ends[0][0];
    const dy = ends[1][1] - ends[0][1];
    const l = @max(@sqrt(dx * dx + dy * dy), 0.001);
    const w = a.u(0.8);
    const nx = -dy / l * w;
    const ny = dx / l * w;
    const q = [_][2]f32{
        .{ ends[0][0] + nx, ends[0][1] + ny }, .{ ends[0][0] - nx, ends[0][1] - ny }, .{ ends[1][0] + nx, ends[1][1] + ny },
        .{ ends[0][0] - nx, ends[0][1] - ny }, .{ ends[1][0] - nx, ends[1][1] - ny }, .{ ends[1][0] + nx, ends[1][1] + ny },
    };
    a.r.streamMesh(&q, 0, 0, 1, col, .solid);
}

/// "12 Dec 14:55:03" for a wall time in ms (local time).
pub fn timeLabel(buf: []u8, ms: i64) []const u8 {
    var t: c.time_t = @intCast(@divTrunc(ms, 1000));
    var tm: c.struct_tm = undefined;
    if (c.localtime_r(&t, &tm) == null) return "";
    const months = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
    return std.fmt.bufPrint(buf, "{d} {s} {d:0>2}:{d:0>2}:{d:0>2}", .{ @as(u32, @intCast(tm.tm_mday)), months[@intCast(@mod(tm.tm_mon, 12))], @as(u32, @intCast(tm.tm_hour)), @as(u32, @intCast(tm.tm_min)), @as(u32, @intCast(tm.tm_sec)) }) catch "";
}

/// During playback, the next stroke grows along its points as it was drawn.
pub fn drawRewindStroke(a: *App, view: page_mod.Page.View) void {
    const rw = a.rewind.?;
    if (rw.speed <= 0) return;
    const k = rw.rp.countAt(rw.pos);
    const ev = rw.rp.events.items;
    if (k >= ev.len or ev[k].kind != .add_stroke) return;
    if (rw.live != k) {
        const got = rw.rp.strokeOf(ev[k]) catch return;
        rw.live_pts.clearRetainingCapacity();
        rw.live_pts.appendSlice(a.gpa, got.s.points) catch return;
        rw.live_s = got.s;
        rw.live_s.points = rw.live_pts.items;
        rw.live_ms = got.ms;
        rw.live = k;
    }
    const prev = if (k > 0) ev[k - 1].act else 0;
    const span: f32 = @floatFromInt(@max(1, @min(@as(i64, rw.live_ms), ev[k].act - prev)));
    const left: f32 = @floatFromInt(ev[k].act - rw.pos);
    if (left >= span) return;
    const frac = std.math.clamp(1 - left / span, 0, 1);
    const n: usize = @max(1, @as(usize, @intFromFloat(frac * @as(f32, @floatFromInt(rw.live_pts.items.len)))));
    const s = rw.live_s;
    ink.mesh(a.gpa, rw.live_pts.items[0..@min(n, rw.live_pts.items.len)], s.width, s.tool, &a.page.verts) catch return;
    const top = a.pg().blockTop(&a.d, s.block);
    a.r.clip(view.clip);
    a.r.streamMesh(a.page.verts.items, view.ox + s.x, view.oy + top + s.y, 1, page_mod.inkColor(&a.th, s.color, s.tool), page_mod.inkFill(s.tool));
    a.r.clip(null);
}
