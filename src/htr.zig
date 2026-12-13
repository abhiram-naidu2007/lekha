const std = @import("std");
const sys = @import("sys.zig");

const V = @Vector(8, f32);

const Layer = struct { ih: []const f32, hh: []const f32, bih: []const f32, bhh: []const f32 };

const Fast = struct { ih: []V, hh: []V, b: []V };

fn transpose(gpa: std.mem.Allocator, w: []const f32, rows: usize, cols: usize, pad_rows: usize) ![]V {
    const nv = pad_rows / 8;
    const out = try gpa.alloc(V, cols * nv);
    @memset(out, @as(V, @splat(0)));
    const flat: []f32 = std.mem.bytesAsSlice(f32, std.mem.sliceAsBytes(out));
    for (0..rows) |r| for (0..cols) |cl| {
        flat[cl * pad_rows + r] = w[r * cols + cl];
    };
    return out;
}

const VI = @Vector(8, i32);

fn vexp(x_in: V) V {
    const x = @min(@max(x_in, @as(V, @splat(-87.0))), @as(V, @splat(88.0)));
    const t = x * @as(V, @splat(1.4426950408889634));
    const fi = @floor(t);
    const f = t - fi;
    var p: V = @splat(1.5252734e-5);
    p = @mulAdd(V, p, f, @splat(1.5403530e-4));
    p = @mulAdd(V, p, f, @splat(1.3333558e-3));
    p = @mulAdd(V, p, f, @splat(9.6181291e-3));
    p = @mulAdd(V, p, f, @splat(5.5504109e-2));
    p = @mulAdd(V, p, f, @splat(2.4022651e-1));
    p = @mulAdd(V, p, f, @splat(6.9314718e-1));
    p = @mulAdd(V, p, f, @splat(1.0));
    const e: VI = (@as(VI, @intFromFloat(fi)) + @as(VI, @splat(127))) << @splat(23);
    return p * @as(V, @bitCast(e));
}

fn vsig(x: V) V {
    const one: V = @splat(1);
    return one / (one + vexp(-x));
}

fn vtanh(x: V) V {
    const two: V = @splat(2);
    return two * vsig(two * x) - @as(V, @splat(1));
}

pub const Model = struct {
    gpa: std.mem.Allocator,
    hid: usize,
    out: usize,
    alphabet: []u8,
    w: []f32,
    layers: [3][2]Layer,
    lin_w: []const f32,
    lin_b: []const f32,
    fast: [3][2]Fast = undefined,
    lin_t: []V = &.{},
    lin_bv: []V = &.{},
    out_pad: usize = 0,

    pub fn load(gpa: std.mem.Allocator, path: []const u8) !*Model {
        const data = try sys.readFile(gpa, path, 64 << 20);
        defer gpa.free(data);
        if (data.len < 28 or !std.mem.eql(u8, data[0..8], "LKHTR1\x00\x00")) return error.BadModel;
        const in_dim = std.mem.readInt(u32, data[8..12], .little);
        const hid = std.mem.readInt(u32, data[12..16], .little);
        const nl = std.mem.readInt(u32, data[16..20], .little);
        const out = std.mem.readInt(u32, data[20..24], .little);
        const alen = std.mem.readInt(u32, data[24..28], .little);
        if (in_dim != 4 or nl != 3 or hid == 0 or hid > 1024 or out != alen + 1 or 28 + alen > data.len) return error.BadModel;
        const fbytes = data[28 + alen ..];
        if (fbytes.len % 4 != 0) return error.BadModel;
        const m = try gpa.create(Model);
        errdefer gpa.destroy(m);
        const w = try gpa.alloc(f32, fbytes.len / 4);
        var w_owned = true;
        errdefer if (w_owned) gpa.free(w);
        @memcpy(std.mem.sliceAsBytes(w), fbytes);
        const alphabet = try gpa.dupe(u8, data[28 .. 28 + alen]);
        m.* = .{ .gpa = gpa, .hid = hid, .out = out, .alphabet = alphabet, .w = w, .layers = undefined, .lin_w = &.{}, .lin_b = &.{} };
        const g = 4 * hid;
        var at: usize = 0;
        for (0..3) |l| {
            const in_l: usize = if (l == 0) 4 else 2 * hid;
            for (0..2) |d| {
                const need = g * in_l + g * hid + 2 * g;
                if (at + need > w.len) return error.BadModel;
                m.layers[l][d] = .{ .ih = w[at .. at + g * in_l], .hh = w[at + g * in_l .. at + g * in_l + g * hid], .bih = w[at + g * in_l + g * hid .. at + g * in_l + g * hid + g], .bhh = w[at + g * in_l + g * hid + g .. at + need] };
                at += need;
            }
        }
        if (at + out * 2 * hid + out != w.len) return error.BadModel;
        m.lin_w = w[at .. at + out * 2 * hid];
        m.lin_b = w[at + out * 2 * hid ..];
        if (hid % 8 != 0) return error.BadModel;
        for (0..3) |l| {
            const in_l: usize = if (l == 0) 4 else 2 * hid;
            for (0..2) |d| {
                const L = m.layers[l][d];
                const bias = try gpa.alloc(f32, g);
                defer gpa.free(bias);
                for (0..g) |k| bias[k] = L.bih[k] + L.bhh[k];
                m.fast[l][d] = .{ .ih = try transpose(gpa, L.ih, g, in_l, g), .hh = try transpose(gpa, L.hh, g, hid, g), .b = try transpose(gpa, bias, g, 1, g) };
            }
        }
        m.out_pad = (out + 7) / 8 * 8;
        m.lin_t = try transpose(gpa, m.lin_w, out, 2 * hid, m.out_pad);
        m.lin_bv = try transpose(gpa, m.lin_b, out, 1, m.out_pad);
        w_owned = false;
        gpa.free(w);
        m.w = &.{};
        m.lin_w = &.{};
        m.lin_b = &.{};
        return m;
    }

    pub fn deinit(m: *Model) void {
        for (m.fast) |ld| for (ld) |f| {
            m.gpa.free(f.ih);
            m.gpa.free(f.hh);
            m.gpa.free(f.b);
        };
        m.gpa.free(m.lin_t);
        m.gpa.free(m.lin_bv);
        m.gpa.free(m.alphabet);
        m.gpa.destroy(m);
    }

    pub fn logits(m: *const Model, gpa: std.mem.Allocator, feats: []const [4]f32) ![]f32 {
        const T = feats.len;
        const H = m.hid;
        const GV = 4 * H / 8;
        const HV = H / 8;
        var x = try gpa.alloc(f32, T * 2 * H);
        defer gpa.free(x);
        var y = try gpa.alloc(f32, T * 2 * H);
        defer gpa.free(y);
        const pre = try gpa.alloc(V, T * GV);
        defer gpa.free(pre);
        const g = try gpa.alloc(V, GV);
        defer gpa.free(g);
        const h = try gpa.alloc(f32, H);
        defer gpa.free(h);
        const cst = try gpa.alloc(V, HV);
        defer gpa.free(cst);
        for (feats, 0..) |f, t| @memcpy(x[t * 4 .. t * 4 + 4], &f);
        var in_dim: usize = 4;
        for (0..3) |l| {
            for (0..2) |d| {
                const F = m.fast[l][d];
                for (0..T) |t| {
                    const acc = pre[t * GV .. t * GV + GV];
                    @memcpy(acc, F.b);
                    const xt = x[t * in_dim .. t * in_dim + in_dim];
                    for (xt, 0..) |xv, j| {
                        const s: V = @splat(xv);
                        const col = F.ih[j * GV .. j * GV + GV];
                        for (acc, col) |*a, cv| a.* = @mulAdd(V, cv, s, a.*);
                    }
                }
                @memset(h, 0);
                @memset(cst, @as(V, @splat(0)));
                for (0..T) |step| {
                    const t = if (d == 0) step else T - 1 - step;
                    @memcpy(g, pre[t * GV .. t * GV + GV]);
                    for (h, 0..) |hv, j| {
                        if (hv == 0) continue;
                        const s: V = @splat(hv);
                        const col = F.hh[j * GV .. j * GV + GV];
                        for (g, col) |*a, cv| a.* = @mulAdd(V, cv, s, a.*);
                    }
                    for (0..HV) |q| {
                        const ig = vsig(g[q]);
                        const fg = vsig(g[HV + q]);
                        const gg = vtanh(g[2 * HV + q]);
                        const og = vsig(g[3 * HV + q]);
                        cst[q] = fg * cst[q] + ig * gg;
                        const hq: V = og * vtanh(cst[q]);
                        h[q * 8 ..][0..8].* = hq;
                    }
                    @memcpy(y[t * 2 * H + d * H .. t * 2 * H + d * H + H], h);
                }
            }
            std.mem.swap([]f32, &x, &y);
            in_dim = 2 * H;
        }
        const OV = m.out_pad / 8;
        const acc = try gpa.alloc(V, OV);
        defer gpa.free(acc);
        const res = try gpa.alloc(f32, T * m.out);
        for (0..T) |t| {
            @memcpy(acc, m.lin_bv);
            const xt = x[t * 2 * H .. t * 2 * H + 2 * H];
            for (xt, 0..) |xv, j| {
                const s: V = @splat(xv);
                const col = m.lin_t[j * OV .. j * OV + OV];
                for (acc, col) |*a, cv| a.* = @mulAdd(V, cv, s, a.*);
            }
            const flat: []const f32 = std.mem.bytesAsSlice(f32, std.mem.sliceAsBytes(acc));
            @memcpy(res[t * m.out .. t * m.out + m.out], flat[0..m.out]);
        }
        return res;
    }

    pub fn decode(m: *const Model, gpa: std.mem.Allocator, lg: []const f32) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(gpa);
        var prev: usize = std.math.maxInt(usize);
        const T = lg.len / m.out;
        for (0..T) |t| {
            const row = lg[t * m.out .. t * m.out + m.out];
            var best: usize = 0;
            for (row, 0..) |v, k| if (v > row[best]) {
                best = k;
            };
            if (best != prev and best != 0 and best - 1 < m.alphabet.len) try out.append(gpa, m.alphabet[best - 1]);
            prev = best;
        }
        return out.toOwnedSlice(gpa);
    }
};

pub const Pt = struct { x: f32, y: f32, t: f32, s: u32 };

pub fn features(gpa: std.mem.Allocator, pts: []const Pt) ![][4]f32 {
    if (pts.len == 0) return error.Empty;
    var ymin: f32 = std.math.inf(f32);
    for (pts) |p| ymin = @min(ymin, p.y);
    var sc: f32 = 0;
    for (pts) |p| sc = @max(sc, p.y - ymin);
    if (sc <= 0) sc = 1;
    const x0 = pts[0].x;
    var rx: std.ArrayList(f32) = .empty;
    defer rx.deinit(gpa);
    var ry: std.ArrayList(f32) = .empty;
    defer ry.deinit(gpa);
    var rt: std.ArrayList(f32) = .empty;
    defer rt.deinit(gpa);
    var rs: std.ArrayList(u32) = .empty;
    defer rs.deinit(gpa);
    var i: usize = 0;
    while (i < pts.len) {
        var e = i + 1;
        while (e < pts.len and pts[e].s == pts[i].s) e += 1;
        const seg = pts[i..e];
        i = e;
        if (seg.len == 1) {
            try rx.append(gpa, (seg[0].x - x0) / sc);
            try ry.append(gpa, (seg[0].y - ymin) / sc);
            try rt.append(gpa, seg[0].t);
            try rs.append(gpa, seg[0].s);
            continue;
        }
        var len: f32 = 0;
        for (1..seg.len) |k| len += std.math.hypot((seg[k].x - seg[k - 1].x) / sc, (seg[k].y - seg[k - 1].y) / sc);
        var n: usize = @intFromFloat(@ceil(len * 20.0));
        if (n == 1) n = 2;
        const t0 = seg[0].t;
        const t1 = seg[seg.len - 1].t;
        if (n == 0 or t1 <= t0) continue;
        var j: usize = 0;
        for (0..n) |q| {
            const g: f32 = if (n == 1) 0 else @as(f32, @floatFromInt(q)) / @as(f32, @floatFromInt(n - 1));
            while (j + 2 < seg.len and (seg[j + 1].t - t0) / (t1 - t0) <= g) j += 1;
            const ta = (seg[j].t - t0) / (t1 - t0);
            const tb = (seg[j + 1].t - t0) / (t1 - t0);
            const u: f32 = if (tb > ta) std.math.clamp((g - ta) / (tb - ta), 0, 1) else 1;
            try rx.append(gpa, ((seg[j].x + (seg[j + 1].x - seg[j].x) * u) - x0) / sc);
            try ry.append(gpa, ((seg[j].y + (seg[j + 1].y - seg[j].y) * u) - ymin) / sc);
            try rt.append(gpa, seg[j].t + (seg[j + 1].t - seg[j].t) * u);
            try rs.append(gpa, seg[0].s);
        }
    }
    const n = rx.items.len;
    if (n == 0) return error.Empty;
    const f = try gpa.alloc([4]f32, n);
    f[0] = .{ 0, 0, 0, 1 };
    for (1..n) |k| f[k] = .{ rx.items[k] - rx.items[k - 1], ry.items[k] - ry.items[k - 1], rt.items[k] - rt.items[k - 1], @floatFromInt(rs.items[k] - rs.items[k - 1]) };
    return f;
}

pub const pen_speed: f32 = 8;
pub const pen_gap: f32 = 0.1;

pub fn fromInk(gpa: std.mem.Allocator, strokes: []const []const [2]f32) ![]Pt {
    return fromTimedInk(gpa, strokes, null, null);
}

pub fn fromTimedInk(gpa: std.mem.Allocator, strokes: []const []const [2]f32, times: ?[]const [2]f64, point_ms: ?[]const []const f32) ![]Pt {
    var ymin: f32 = std.math.inf(f32);
    var ymax: f32 = -std.math.inf(f32);
    var total: usize = 0;
    for (strokes) |s| {
        total += s.len;
        for (s) |p| {
            ymin = @min(ymin, p[1]);
            ymax = @max(ymax, p[1]);
        }
    }
    const v = pen_speed * @max(ymax - ymin, 1);
    const out = try gpa.alloc(Pt, total);
    var k: usize = 0;
    var t: f32 = 0;
    const timed = if (times) |tm| tm.len == strokes.len and for (tm) |x| {
        if (x[1] <= 0) break false;
    } else true else false;
    for (strokes, 0..) |s, si| {
        var len: f32 = 0;
        for (1..s.len) |pi| len += std.math.hypot(s[pi][0] - s[pi - 1][0], s[pi][1] - s[pi - 1][1]);
        const sv: f32 = if (timed) std.math.clamp(len / @as(f32, @floatCast(times.?[si][1])), v * 0.25, v * 4) else v;
        const own: ?[]const f32 = if (point_ms) |pm| (if (si < pm.len and pm[si].len == s.len and s.len > 1 and pm[si][s.len - 1] > 0) pm[si] else null) else null;
        for (s, 0..) |p, pi| {
            if (k > 0) {
                const q = out[k - 1];
                const d = std.math.hypot(p[0] - q.x, -p[1] - q.y);
                if (pi > 0 and own != null) {
                    t += std.math.clamp((own.?[pi] - own.?[pi - 1]) / 1000, 0, 0.25);
                } else if (pi == 0 and timed and si > 0) {
                    const prev_end = times.?[si - 1][0] + times.?[si - 1][1];
                    const gap: f32 = @floatCast(times.?[si][0] - prev_end);
                    t += std.math.clamp(gap, 0.02, 0.5);
                } else t += if (pi == 0) pen_gap + d / (3 * v) else d / sv;
            }
            out[k] = .{ .x = p[0], .y = -p[1], .t = t, .s = @intCast(si) };
            k += 1;
        }
    }
    return out;
}

pub fn recognize(m: *const Model, gpa: std.mem.Allocator, pts: []const Pt) ![]u8 {
    const f = try features(gpa, pts);
    defer gpa.free(f);
    const lg = try m.logits(gpa, f);
    defer gpa.free(lg);
    return m.decode(gpa, lg);
}
