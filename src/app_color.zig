//! The colour wheel: any colour for the pen, the highlighter or the ink chosen with the lasso.
//! A ring picks the hue, the square inside it picks how strong and how light; the colour can
//! also be typed as "#rrggbb". The last colours used are kept in `.colors` beside the notes.
const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const gl = app.gl;
const sys = app.sys;
const theme = app.theme;
const Rect = app.Rect;

pub const max_recent = 8;

pub const State = struct {
    open: bool = false,
    /// hue, strength and lightness, each 0 to 1
    h: f32 = 0,
    s: f32 = 0.8,
    v: f32 = 0.8,
    drag: enum { none, ring, square } = .none,
    /// hex digits being typed
    hex: [6]u8 = undefined,
    hex_n: usize = 0,
    ring_tex: c.GLuint = 0,
    sq_tex: c.GLuint = 0,
    sq_hue: f32 = -1,
    recent: [max_recent]theme.Ink = undefined,
    recent_n: usize = 0,
    loaded: bool = false,
};

pub fn hsv(h: f32, s: f32, v: f32) [3]f32 {
    const k = (h - @floor(h)) * 6;
    const i: u32 = @intFromFloat(@min(k, 5.999));
    const f = k - @as(f32, @floatFromInt(i));
    const p = v * (1 - s);
    const q = v * (1 - s * f);
    const t = v * (1 - s * (1 - f));
    return switch (i) {
        0 => .{ v, t, p },
        1 => .{ q, v, p },
        2 => .{ p, v, t },
        3 => .{ p, q, v },
        4 => .{ t, p, v },
        else => .{ v, p, q },
    };
}

pub fn toHsv(rgb: [3]f32) [3]f32 {
    const hi = @max(rgb[0], @max(rgb[1], rgb[2]));
    const lo = @min(rgb[0], @min(rgb[1], rgb[2]));
    const d = hi - lo;
    if (d < 1e-5) return .{ 0, 0, hi };
    var h: f32 = if (hi == rgb[0]) (rgb[1] - rgb[2]) / d else if (hi == rgb[1]) 2 + (rgb[2] - rgb[0]) / d else 4 + (rgb[0] - rgb[1]) / d;
    h /= 6;
    if (h < 0) h += 1;
    return .{ h, d / hi, hi };
}

fn byte(f: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(f, 0, 1) * 255));
}

fn now(a: *const App) theme.Ink {
    const v = hsv(a.wheel.h, a.wheel.s, a.wheel.v);
    return .custom(.{ byte(v[0]), byte(v[1]), byte(v[2]) });
}

/// The swatch after the named colours in the palette.
pub fn wheelBtnRect(a: *const App) Rect {
    const pr = a.paletteRect();
    const x = pr.x + a.u(8) + @as(f32, App.pal_tools.len) * a.u(30) + a.u(13) + a.colorsInset() + @as(f32, App.pal_colors.len) * a.u(22);
    return .{ .x = x, .y = pr.y + (pr.h - a.u(22)) / 2, .w = a.u(22), .h = a.u(22) };
}

pub fn wheelRect(a: *const App) Rect {
    const br = a.wheelBtnRect();
    const cv = a.canvasRect();
    const w = a.u(216);
    const h = a.u(288);
    const x = std.math.clamp(br.x + br.w / 2 - w / 2, cv.x + a.u(8), @max(cv.x + a.u(8), cv.x + cv.w - w - a.u(8)));
    return .{ .x = @round(x), .y = @round(@max(a.headerH() + a.u(4), a.paletteRect().y - h - a.u(10))), .w = w, .h = h };
}

const ring_out = 94;
const ring_in = 76;
const half_sq = 50;

fn centre(a: *const App) [2]f32 {
    const rc = a.wheelRect();
    return .{ rc.x + rc.w / 2, rc.y + a.u(ring_out + 12) };
}

fn recentRect(a: *const App, i: usize) Rect {
    const rc = a.wheelRect();
    const d = a.u(18);
    const step = a.u(24);
    const x0 = rc.x + (rc.w - step * max_recent + (step - d)) / 2;
    return .{ .x = x0 + @as(f32, @floatFromInt(i)) * step, .y = rc.y + rc.h - a.u(30), .w = d, .h = d };
}

pub fn openWheel(a: *App) void {
    loadRecent(a);
    const w = &a.wheel;
    w.open = true;
    w.drag = .none;
    w.hex_n = 0;
    a.brush_card = false;
    if (a.tool != .marker and a.tool != .lasso) a.setTool(.pen);
    const v = a.th.ink(if (a.tool == .marker) a.marker_color else a.color);
    setHsv(a, .{ v.r, v.g, v.b });
    a.needs_frame = true;
}

fn setHsv(a: *App, rgb: [3]f32) void {
    const v = toHsv(rgb);
    // a grey has no hue: keep the one shown
    if (v[1] > 0.001) a.wheel.h = v[0];
    a.wheel.s = v[1];
    a.wheel.v = v[2];
}

pub fn closeWheel(a: *App) void {
    a.wheel.open = false;
    a.wheel.drag = .none;
    a.needs_frame = true;
}

/// The colour becomes the tool's, or the chosen ink's when `done` (one undo step).
fn use(a: *App, ic: theme.Ink, done: bool) void {
    a.needs_frame = true;
    if (a.tool == .lasso and a.ink_sel.items.len > 0) {
        if (done) a.recolorInk(ic);
    } else if (a.tool == .marker) a.marker_color = ic else a.color = ic;
    if (done) remember(a, ic);
}

pub fn wheelPress(a: *App, x: f32, y: f32) void {
    const w = &a.wheel;
    const o = centre(a);
    const dx = x - o[0];
    const dy = y - o[1];
    const d = @sqrt(dx * dx + dy * dy);
    w.hex_n = 0;
    if (@abs(dx) <= a.u(half_sq + 4) and @abs(dy) <= a.u(half_sq + 4)) {
        w.drag = .square;
    } else if (d >= a.u(ring_in - 6) and d <= a.u(ring_out + 6)) {
        w.drag = .ring;
    } else {
        for (w.recent[0..w.recent_n], 0..) |ic, i| if (recentRect(a, i).inset(-a.u(3)).contains(x, y)) {
            const v = a.th.ink(ic);
            setHsv(a, .{ v.r, v.g, v.b });
            return use(a, ic, true);
        };
        return;
    }
    a.wheelMove(x, y);
}

pub fn wheelMove(a: *App, x: f32, y: f32) void {
    const w = &a.wheel;
    const o = centre(a);
    switch (w.drag) {
        .none => return,
        .ring => {
            var h = std.math.atan2(y - o[1], x - o[0]) / std.math.tau + 0.25;
            if (h < 0) h += 1;
            w.h = h;
        },
        .square => {
            const k = a.u(half_sq);
            w.s = std.math.clamp((x - o[0] + k) / (2 * k), 0, 1);
            w.v = std.math.clamp(1 - (y - o[1] + k) / (2 * k), 0, 1);
        },
    }
    use(a, now(a), false);
}

pub fn wheelRelease(a: *App) void {
    if (a.wheel.drag == .none) return;
    a.wheel.drag = .none;
    use(a, now(a), true);
}

/// Keys while the wheel is open: hex digits write a colour, Escape closes.
pub fn wheelKey(a: *App, sym: u32, utf8: []const u8, m: app.Mods) bool {
    const w = &a.wheel;
    if (m.ctrl or m.alt) return false;
    if (sym == c.XKB_KEY_Escape or sym == c.XKB_KEY_Return or sym == c.XKB_KEY_KP_Enter) {
        a.closeWheel();
        return true;
    }
    if (sym == c.XKB_KEY_BackSpace) {
        w.hex_n -|= 1;
        return true;
    }
    if (utf8.len != 1) return false;
    if (utf8[0] == '#') {
        w.hex_n = 0;
        return true;
    }
    if (!std.ascii.isHex(utf8[0])) return false;
    if (w.hex_n == 6) w.hex_n = 0;
    w.hex[w.hex_n] = std.ascii.toLower(utf8[0]);
    w.hex_n += 1;
    if (w.hex_n < 6) return true;
    var b: [7]u8 = undefined;
    b[0] = '#';
    @memcpy(b[1..], &w.hex);
    const ic = theme.Ink.parse(&b);
    const v = a.th.ink(ic);
    setHsv(a, .{ v.r, v.g, v.b });
    use(a, ic, true);
    return true;
}

// ------------------------------------------------------------ the last colours

fn recentPath(a: *const App, buf: []u8) ?[]const u8 {
    return std.fmt.bufPrint(buf, "{s}/.colors", .{a.st.root}) catch null;
}

fn loadRecent(a: *App) void {
    const w = &a.wheel;
    if (w.loaded) return;
    w.loaded = true;
    var pb: [4096]u8 = undefined;
    const data = sys.readFile(a.gpa, recentPath(a, &pb) orelse return, 4096) catch return;
    defer a.gpa.free(data);
    var it = std.mem.tokenizeAny(u8, data, " \n");
    while (it.next()) |t| {
        const ic = theme.Ink.parse(t);
        if (ic.rgb() == null or w.recent_n == max_recent) continue;
        w.recent[w.recent_n] = ic;
        w.recent_n += 1;
    }
}

fn remember(a: *App, ic: theme.Ink) void {
    const w = &a.wheel;
    if (ic.rgb() == null) return;
    var at: usize = w.recent_n;
    for (w.recent[0..w.recent_n], 0..) |r, i| if (r == ic) {
        at = i;
    };
    if (at == w.recent_n and w.recent_n < max_recent) w.recent_n += 1;
    var i = @min(at, max_recent - 1);
    while (i > 0) : (i -= 1) w.recent[i] = w.recent[i - 1];
    w.recent[0] = ic;
    var buf: [128]u8 = undefined;
    var o: std.Io.Writer = .fixed(&buf);
    for (w.recent[0..w.recent_n]) |r| o.print("{s}\n", .{r.name()}) catch {};
    var pb: [4096]u8 = undefined;
    sys.writeAtomic(recentPath(a, &pb) orelse return, o.buffered()) catch |e| std.log.warn("could not keep the colour: {s}", .{@errorName(e)});
}

// ------------------------------------------------------------ drawing

fn texture(tex: *c.GLuint, px: []const u8, n: usize) void {
    if (tex.* == 0) c.glGenTextures(1, tex);
    c.glBindTexture(c.GL_TEXTURE_2D, tex.*);
    c.glPixelStorei(c.GL_UNPACK_ALIGNMENT, 4);
    c.glTexImage2D(c.GL_TEXTURE_2D, 0, c.GL_RGBA8, @intCast(n), @intCast(n), 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, px.ptr);
    for ([_]c_uint{ c.GL_TEXTURE_MIN_FILTER, c.GL_TEXTURE_MAG_FILTER }) |f| c.glTexParameteri(c.GL_TEXTURE_2D, f, c.GL_LINEAR);
    for ([_]c_uint{ c.GL_TEXTURE_WRAP_S, c.GL_TEXTURE_WRAP_T }) |f| c.glTexParameteri(c.GL_TEXTURE_2D, f, c.GL_CLAMP_TO_EDGE);
}

const ring_px = 512;
const sq_px = 128;

fn makeRing(a: *App) void {
    const px = a.gpa.alloc(u8, ring_px * ring_px * 4) catch return;
    defer a.gpa.free(px);
    const mid: f32 = ring_px / 2;
    const inner = mid * ring_in / ring_out;
    for (0..ring_px) |y| for (0..ring_px) |x| {
        const dx = @as(f32, @floatFromInt(x)) + 0.5 - mid;
        const dy = @as(f32, @floatFromInt(y)) + 0.5 - mid;
        const d = @sqrt(dx * dx + dy * dy);
        // soft edges, over about a screen pixel
        const al = std.math.clamp((mid - d) / 1.6, 0, 1) * std.math.clamp((d - inner) / 1.6, 0, 1);
        const v = hsv(std.math.atan2(dy, dx) / std.math.tau + 0.25, 1, 1);
        // pictures are drawn with their alpha already multiplied in
        px[(y * ring_px + x) * 4 ..][0..4].* = .{ byte(v[0] * al), byte(v[1] * al), byte(v[2] * al), byte(al) };
    };
    texture(&a.wheel.ring_tex, px, ring_px);
}

fn makeSquare(a: *App) void {
    const px = a.gpa.alloc(u8, sq_px * sq_px * 4) catch return;
    defer a.gpa.free(px);
    for (0..sq_px) |y| for (0..sq_px) |x| {
        const v = hsv(a.wheel.h, @as(f32, @floatFromInt(x)) / (sq_px - 1), 1 - @as(f32, @floatFromInt(y)) / (sq_px - 1));
        px[(y * sq_px + x) * 4 ..][0..4].* = .{ byte(v[0]), byte(v[1]), byte(v[2]), 255 };
    };
    texture(&a.wheel.sq_tex, px, sq_px);
    a.wheel.sq_hue = a.wheel.h;
}

pub fn drawWheelBtn(a: *App) void {
    if (a.wheel.ring_tex == 0) makeRing(a);
    const rc = a.wheelBtnRect();
    const cur = if (a.tool == .marker) a.marker_color else a.color;
    const d = a.u(14);
    const dot: Rect = .{ .x = rc.x + (rc.w - d) / 2, .y = rc.y + (rc.h - d) / 2, .w = d, .h = d };
    const on = a.wheel.open or (cur.rgb() != null and (a.tool == .pen or a.tool == .marker));
    if (on) a.r.border(dot.inset(-a.u(3)), a.th.surface.alpha(0), a.th.fg.alpha(0.85), 1.5, (d + a.u(6)) / 2);
    a.r.imageQuad(dot, a.wheel.ring_tex, 0, 1);
    const k = a.u(3.2);
    const mid = if (cur.rgb() != null) a.th.ink(cur) else a.th.surface2;
    a.r.rectR(dot.inset(k), mid, (d - 2 * k) / 2);
}

pub fn drawWheel(a: *App) void {
    const w = &a.wheel;
    if (!w.open) return;
    const r = a.r;
    const th = &a.th;
    const rc = a.wheelRect();
    if (w.ring_tex == 0) makeRing(a);
    if (w.sq_tex == 0 or w.sq_hue != w.h) makeSquare(a);
    r.shadow(.{ .x = rc.x, .y = rc.y + a.u(3), .w = rc.w, .h = rc.h }, th.crust.alpha(if (th.paper) 0.18 else 0.55), a.u(14), a.u(12));
    r.border(rc, th.surface.alpha(0.98), th.surface1.alpha(0.9), 1, a.u(14));
    const o = centre(a);
    const ro = a.u(ring_out);
    r.imageQuad(.{ .x = o[0] - ro, .y = o[1] - ro, .w = 2 * ro, .h = 2 * ro }, w.ring_tex, 0, 1);
    const k = a.u(half_sq);
    r.imageQuad(.{ .x = o[0] - k, .y = o[1] - k, .w = 2 * k, .h = 2 * k }, w.sq_tex, a.u(5), 1);

    const white: theme.Color = .{ .r = 1, .g = 1, .b = 1 };
    const black: theme.Color = .{ .r = 0, .g = 0, .b = 0, .a = 0.45 };
    const knob = struct {
        fn f(ap: *App, x: f32, y: f32, col: theme.Color, wh: theme.Color, bl: theme.Color) void {
            const q = ap.u(8);
            ap.r.rect(x - q - 1, y - q - 1, 2 * q + 2, 2 * q + 2, bl, q + 1);
            ap.r.rect(x - q, y - q, 2 * q, 2 * q, wh, q);
            ap.r.rect(x - q + ap.u(2), y - q + ap.u(2), 2 * (q - ap.u(2)), 2 * (q - ap.u(2)), col, q - ap.u(2));
        }
    }.f;
    const ang = (w.h - 0.25) * std.math.tau;
    const rm = a.u((ring_out + ring_in) / 2);
    const pure = hsv(w.h, 1, 1);
    knob(a, o[0] + @cos(ang) * rm, o[1] + @sin(ang) * rm, .{ .r = pure[0], .g = pure[1], .b = pure[2] }, white, black);
    const cur = now(a);
    const col = th.ink(cur);
    knob(a, o[0] - k + w.s * 2 * k, o[1] + k - w.v * 2 * k, col, white, black);

    // the colour and its number
    const y = o[1] + ro + a.u(14);
    const f = a.fonts.fileForWeight(.mono, .medium);
    const sz = a.u(12);
    r.rect(rc.x + a.u(16), y, a.u(28), a.u(22), col, a.u(6));
    var hb: [8]u8 = undefined;
    const label = if (w.hex_n > 0 and w.hex_n < 6) std.fmt.bufPrint(&hb, "#{s}", .{w.hex[0..w.hex_n]}) catch "" else cur.name();
    const tw = a.text(label, rc.x + a.u(54), y + a.u(15.5), f, sz, th.fg, null);
    if (w.hex_n > 0 and w.hex_n < 6) r.rect(rc.x + a.u(55) + tw, y + a.u(5), 1.5, a.u(13), th.ink(.accent), 0);
    const hint = "type a hex colour";
    const fr = a.fonts.fileForWeight(.sans, .regular);
    _ = a.text(hint, rc.x + rc.w - a.u(14) - a.textW(hint, fr, a.u(9.5)), y + a.u(15), fr, a.u(9.5), th.dim, null);
    for (w.recent[0..w.recent_n], 0..) |ic, i| {
        const q = recentRect(a, i);
        if (a.hover(q)) r.border(q.inset(-a.u(2.5)), th.surface.alpha(0), th.fg.alpha(0.6), 1.2, q.w / 2 + a.u(2.5));
        r.rect(q.x, q.y, q.w, q.h, th.ink(ic), q.w / 2);
    }
}

pub fn deinitWheel(a: *App) void {
    if (a.wheel.ring_tex != 0) c.glDeleteTextures(1, &a.wheel.ring_tex);
    if (a.wheel.sq_tex != 0) c.glDeleteTextures(1, &a.wheel.sq_tex);
}

test "hue, strength and lightness round trip" {
    for ([_][3]f32{ .{ 1, 0, 0 }, .{ 0.2, 0.7, 0.4 }, .{ 0.1, 0.2, 0.9 }, .{ 0.5, 0.5, 0.5 }, .{ 0.9, 0.1, 0.6 } }) |v| {
        const h = toHsv(v);
        const b = hsv(h[0], h[1], h[2]);
        for (v, b) |x, y| try std.testing.expectApproxEqAbs(x, y, 0.001);
    }
    try std.testing.expectEqualStrings("#1a2b3c", theme.Ink.custom(.{ 0x1a, 0x2b, 0x3c }).name());
    try std.testing.expectEqual(theme.Ink.custom(.{ 0x1a, 0x2b, 0x3c }), theme.Ink.parse("#1a2b3c"));
    try std.testing.expectEqual(theme.Ink.ink, theme.Ink.parse("#zzz"));
    try std.testing.expectEqual(theme.Ink.red, theme.Ink.parse("red"));
}
