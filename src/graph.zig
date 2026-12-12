//! The graph of notes: notes (and optionally tags) as nodes, links as edges, laid out by a
//! force simulation that settles in a moment and stays warm while you drag. Positions are
//! remembered per note for the session, so reopening the graph shows the same picture.
const std = @import("std");
const store = @import("store.zig");
const theme = @import("theme.zig");

pub const Node = struct {
    /// index into Store.notes, or null for a tag node
    note: ?usize,
    /// tag nodes: the tag ("#ml"), owned
    tag: ?[]u8 = null,
    x: f32,
    y: f32,
    vx: f32 = 0,
    vy: f32 = 0,
    deg: u32 = 0,
    color: theme.Ink = .ink,
    fixed: bool = false,
    /// dragged into place by the user: stays put (fixed) until unpinned
    pinned: bool = false,
    /// passes the search filter (or no filter)
    lit: bool = true,
    /// shown in local mode (near the open note)
    near: bool = true,

    pub fn radius(n: *const Node) f32 {
        return 4 + @sqrt(@as(f32, @floatFromInt(n.deg))) * 2.2;
    }
};

pub const Graph = struct {
    gpa: std.mem.Allocator,
    nodes: std.ArrayList(Node) = .empty,
    edges: std.ArrayList([2]u32) = .empty,
    /// neighbours, flattened: adj[adj_start[i]..adj_start[i+1]]
    adj: std.ArrayList(u32) = .empty,
    adj_start: std.ArrayList(u32) = .empty,
    /// remembered positions by note directory or tag
    memory: std.StringHashMapUnmanaged([2]f32) = .empty,
    /// nodes the user dragged into place: they stay there, across runs (saved by the app)
    pins: std.StringHashMapUnmanaged([2]f32) = .empty,
    alpha: f32 = 1,
    // camera: screen = (world - cam) * zoom + centre
    cam_x: f32 = 0,
    cam_y: f32 = 0,
    zoom: f32 = 1,
    hover: ?u32 = null,
    drag: ?u32 = null,
    panning: bool = false,
    last_x: f32 = 0,
    last_y: f32 = 0,
    moved: f32 = 0,
    local: bool = false,
    show_tags: bool = false,
    fitted: bool = false,
    /// the user moved the camera: stop framing automatically
    user_cam: bool = false,

    pub fn deinit(g: *Graph) void {
        g.clearNodes();
        g.nodes.deinit(g.gpa);
        g.edges.deinit(g.gpa);
        g.adj.deinit(g.gpa);
        g.adj_start.deinit(g.gpa);
        var it = g.memory.keyIterator();
        while (it.next()) |k| g.gpa.free(k.*);
        g.memory.deinit(g.gpa);
        var pit = g.pins.keyIterator();
        while (pit.next()) |k| g.gpa.free(k.*);
        g.pins.deinit(g.gpa);
    }

    fn clearNodes(g: *Graph) void {
        for (g.nodes.items) |n| if (n.tag) |t| g.gpa.free(t);
        g.nodes.clearRetainingCapacity();
        g.edges.clearRetainingCapacity();
    }

    fn remember(g: *Graph, key: []const u8, x: f32, y: f32) void {
        if (g.memory.getPtr(key)) |p| {
            p.* = .{ x, y };
            return;
        }
        const k = g.gpa.dupe(u8, key) catch return;
        g.memory.put(g.gpa, k, .{ x, y }) catch g.gpa.free(k);
    }

    fn keyOf(g: *const Graph, st: *const store.Store, n: *const Node) []const u8 {
        _ = g;
        return if (n.tag) |t| t else st.notes.items[n.note.?].dir;
    }

    /// Pins a node where it is (or unpins it); the app writes the pins to disk.
    pub fn pin(g: *Graph, st: *const store.Store, i: u32, on: bool) void {
        const n = &g.nodes.items[i];
        n.pinned = on;
        n.fixed = on;
        const key = g.keyOf(st, n);
        if (on) {
            if (g.pins.getPtr(key)) |p| {
                p.* = .{ n.x, n.y };
                return;
            }
            const k = g.gpa.dupe(u8, key) catch return;
            g.pins.put(g.gpa, k, .{ n.x, n.y }) catch g.gpa.free(k);
        } else if (g.pins.fetchRemove(key)) |kv| g.gpa.free(kv.key);
    }

    /// Pins as text: "key<TAB>x<TAB>y" lines.
    pub fn writePins(g: *const Graph, out: *std.ArrayList(u8)) !void {
        var it = g.pins.iterator();
        while (it.next()) |kv| try out.print(g.gpa, "{s}\t{d:.1}\t{d:.1}\n", .{ kv.key_ptr.*, kv.value_ptr.*[0], kv.value_ptr.*[1] });
    }

    pub fn readPins(g: *Graph, text: []const u8) void {
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |ln| {
            var f = std.mem.splitScalar(u8, ln, '\t');
            const key = f.next() orelse continue;
            const x = std.fmt.parseFloat(f32, f.next() orelse continue) catch continue;
            const y = std.fmt.parseFloat(f32, f.next() orelse continue) catch continue;
            if (key.len == 0 or g.pins.contains(key)) continue;
            const k = g.gpa.dupe(u8, key) catch return;
            g.pins.put(g.gpa, k, .{ x, y }) catch g.gpa.free(k);
        }
    }

    /// Saves where every node is, so a rebuild keeps the picture.
    pub fn keep(g: *Graph, st: *const store.Store) void {
        for (g.nodes.items) |*n| {
            if (n.note) |i| if (i >= st.notes.items.len) continue;
            g.remember(g.keyOf(st, n), n.x, n.y);
        }
    }

    /// Builds nodes and edges from the store. `titles` gives each note's current title
    /// (lower-cased), in store order.
    pub fn build(g: *Graph, st: *const store.Store, titles: []const []const u8) !void {
        g.keep(st);
        g.clearNodes();
        // notes
        var by_title: std.StringHashMapUnmanaged(u32) = .empty;
        defer by_title.deinit(g.gpa);
        for (st.notes.items, 0..) |*m, i| {
            const k: u32 = @intCast(g.nodes.items.len);
            try g.nodes.append(g.gpa, .{ .note = i, .x = 0, .y = 0, .color = colorOf(m) });
            if (titles[i].len > 0) _ = try by_title.getOrPutValue(g.gpa, titles[i], k);
        }
        // tags as nodes
        var by_tag: std.StringHashMapUnmanaged(u32) = .empty;
        defer by_tag.deinit(g.gpa);
        if (g.show_tags) {
            for (st.notes.items, 0..) |*m, i| {
                var it = std.mem.splitScalar(u8, m.tags, '\n');
                while (it.next()) |t| {
                    if (t.len == 0) continue;
                    const gop = try by_tag.getOrPut(g.gpa, t);
                    if (!gop.found_existing) {
                        gop.value_ptr.* = @intCast(g.nodes.items.len);
                        try g.nodes.append(g.gpa, .{ .note = null, .tag = try g.gpa.dupe(u8, t), .x = 0, .y = 0, .color = .accent });
                        // the map key must outlive this loop: point it at the node's copy
                        gop.key_ptr.* = g.nodes.items[g.nodes.items.len - 1].tag.?;
                    }
                    try g.edges.append(g.gpa, .{ @intCast(i), gop.value_ptr.* });
                }
            }
            // nested tags hang off their parents: #ml/papers -> #ml
            var t: usize = st.notes.items.len;
            while (t < g.nodes.items.len) : (t += 1) {
                const name = g.nodes.items[t].tag.?;
                const slash = std.mem.lastIndexOfScalar(u8, name, '/') orelse continue;
                const parent = name[0..slash];
                const gop = try by_tag.getOrPut(g.gpa, parent);
                if (!gop.found_existing) {
                    gop.value_ptr.* = @intCast(g.nodes.items.len);
                    try g.nodes.append(g.gpa, .{ .note = null, .tag = try g.gpa.dupe(u8, parent), .x = 0, .y = 0, .color = .accent });
                    gop.key_ptr.* = g.nodes.items[g.nodes.items.len - 1].tag.?;
                }
                try g.edges.append(g.gpa, .{ @intCast(t), gop.value_ptr.* });
            }
        }
        // links
        for (st.notes.items, 0..) |*m, i| {
            var it = std.mem.splitScalar(u8, m.links, '\n');
            while (it.next()) |l| {
                const tab = std.mem.indexOfScalar(u8, l, '\t') orelse continue;
                const to = by_title.get(l[0..tab]) orelse continue;
                if (to == i) continue;
                const e: [2]u32 = .{ @intCast(i), to };
                var dup = false;
                for (g.edges.items) |x| if ((x[0] == e[0] and x[1] == e[1]) or (x[0] == e[1] and x[1] == e[0])) {
                    dup = true;
                    break;
                };
                if (!dup) try g.edges.append(g.gpa, e);
            }
        }
        // degrees and adjacency
        for (g.edges.items) |e| {
            g.nodes.items[e[0]].deg += 1;
            g.nodes.items[e[1]].deg += 1;
        }
        g.adj_start.clearRetainingCapacity();
        g.adj.clearRetainingCapacity();
        var acc: u32 = 0;
        for (g.nodes.items) |n| {
            try g.adj_start.append(g.gpa, acc);
            acc += n.deg;
        }
        try g.adj_start.append(g.gpa, acc);
        try g.adj.resize(g.gpa, acc);
        const fill = try g.gpa.alloc(u32, g.nodes.items.len);
        defer g.gpa.free(fill);
        @memset(fill, 0);
        for (g.edges.items) |e| {
            g.adj.items[g.adj_start.items[e[0]] + fill[e[0]]] = e[1];
            fill[e[0]] += 1;
            g.adj.items[g.adj_start.items[e[1]] + fill[e[1]]] = e[0];
            fill[e[1]] += 1;
        }
        // positions: remembered, else near a placed neighbour, else on a sunflower spiral
        var placed = try g.gpa.alloc(bool, g.nodes.items.len);
        defer g.gpa.free(placed);
        @memset(placed, false);
        var fresh = false;
        for (g.nodes.items, 0..) |*n, i| {
            if (g.memory.get(g.keyOf(st, n))) |p| {
                n.x = p[0];
                n.y = p[1];
                placed[i] = true;
            }
            if (g.pins.get(g.keyOf(st, n))) |p| {
                n.x = p[0];
                n.y = p[1];
                n.fixed = true;
                n.pinned = true;
                placed[i] = true;
            }
        }
        for (g.nodes.items, 0..) |*n, i| {
            if (placed[i]) continue;
            fresh = true;
            var near: ?u32 = null;
            for (g.neighbours(@intCast(i))) |nb| if (placed[nb]) {
                near = nb;
                break;
            };
            const fi: f32 = @floatFromInt(i);
            if (near) |nb| {
                const ang = fi * 2.39996;
                n.x = g.nodes.items[nb].x + @cos(ang) * 30;
                n.y = g.nodes.items[nb].y + @sin(ang) * 30;
            } else {
                const rad = 10 * @sqrt(0.5 + fi);
                const ang = fi * 2.39996; // the golden angle
                n.x = rad * @cos(ang);
                n.y = rad * @sin(ang);
            }
            placed[i] = true;
        }
        g.alpha = if (fresh) 1 else @max(g.alpha, 0.3);
    }

    fn colorOf(m: *const store.Meta) theme.Ink {
        // the first tag decides the colour, so topics read as regions
        const nl = std.mem.indexOfScalar(u8, m.tags, '\n') orelse return .ink;
        const palette = [_]theme.Ink{ .blue, .green, .orange, .purple, .red, .yellow };
        const h = std.hash.Wyhash.hash(0, m.tags[0..nl]);
        return palette[h % palette.len];
    }

    pub fn neighbours(g: *const Graph, i: u32) []const u32 {
        if (i + 1 >= g.adj_start.items.len) return &.{};
        return g.adj.items[g.adj_start.items[i]..g.adj_start.items[i + 1]];
    }

    /// Marks the nodes within two links of `center` (local graph).
    pub fn markNear(g: *Graph, center: ?u32) void {
        for (g.nodes.items) |*n| n.near = !g.local;
        if (!g.local) return;
        const c0 = center orelse return;
        g.nodes.items[c0].near = true;
        for (g.neighbours(c0)) |a| {
            g.nodes.items[a].near = true;
            for (g.neighbours(a)) |b| g.nodes.items[b].near = true;
        }
    }

    /// One tick of the simulation; returns true while it is still moving.
    pub fn step(g: *Graph) bool {
        if (g.alpha < 0.004) return false;
        const n = g.nodes.items.len;
        if (n == 0) return false;
        const nodes = g.nodes.items;
        const a = g.alpha;
        // repulsion: every pair for small graphs, a coarse grid beyond
        const rep: f32 = 900;
        if (n <= 1200) {
            for (0..n) |i| {
                if (!nodes[i].near) continue;
                for (i + 1..n) |j| {
                    if (!nodes[j].near) continue;
                    var dx = nodes[j].x - nodes[i].x;
                    var dy = nodes[j].y - nodes[i].y;
                    var d2 = dx * dx + dy * dy;
                    if (d2 < 0.01) {
                        dx = 0.1 * @as(f32, @floatFromInt(i % 7)) - 0.3;
                        dy = 0.1;
                        d2 = 0.02;
                    }
                    if (d2 > 160_000) continue;
                    const f = rep * a / d2;
                    nodes[i].vx -= dx * f;
                    nodes[i].vy -= dy * f;
                    nodes[j].vx += dx * f;
                    nodes[j].vy += dy * f;
                }
            }
        } else g.repelGrid(rep * a);
        // springs
        for (g.edges.items) |e| {
            const p = &nodes[e[0]];
            const q = &nodes[e[1]];
            if (!p.near or !q.near) continue;
            const dx = q.x - p.x;
            const dy = q.y - p.y;
            const d = @max(@sqrt(dx * dx + dy * dy), 0.01);
            const want: f32 = 46 + (p.radius() + q.radius());
            const f = (d - want) / d * 0.08 * a;
            // the busier node moves less
            const wp = @as(f32, @floatFromInt(q.deg)) / @as(f32, @floatFromInt(p.deg + q.deg));
            p.vx += dx * f * wp;
            p.vy += dy * f * wp;
            q.vx -= dx * f * (1 - wp);
            q.vy -= dy * f * (1 - wp);
        }
        // a gentle pull to the middle keeps islands in view
        var moving: f32 = 0;
        for (nodes) |*nd| {
            if (!nd.near) continue;
            nd.vx -= nd.x * 0.012 * a;
            nd.vy -= nd.y * 0.012 * a;
            nd.vx *= 0.6;
            nd.vy *= 0.6;
            if (nd.fixed) {
                nd.vx = 0;
                nd.vy = 0;
                continue;
            }
            nd.x += nd.vx;
            nd.y += nd.vy;
            moving += @abs(nd.vx) + @abs(nd.vy);
        }
        g.alpha *= 0.975;
        return true;
    }

    const Quad = struct { x0: f32, y0: f32, size: f32, mx: f32 = 0, my: f32 = 0, mass: f32 = 0, kids: [4]i32 = .{ -1, -1, -1, -1 }, point: i32 = -1 };

    fn repelGrid(g: *Graph, k: f32) void {
        const nodes = g.nodes.items;
        var minx: f32 = std.math.inf(f32);
        var miny: f32 = std.math.inf(f32);
        var maxx: f32 = -std.math.inf(f32);
        var maxy: f32 = -std.math.inf(f32);
        for (nodes) |nd| if (nd.near) {
            minx = @min(minx, nd.x);
            miny = @min(miny, nd.y);
            maxx = @max(maxx, nd.x);
            maxy = @max(maxy, nd.y);
        };
        if (minx > maxx) return;
        var qs: std.ArrayList(Quad) = .empty;
        defer qs.deinit(g.gpa);
        const size0 = @max(maxx - minx, maxy - miny) + 1;
        qs.append(g.gpa, .{ .x0 = minx, .y0 = miny, .size = size0 }) catch return;
        for (nodes, 0..) |nd, i| {
            if (!nd.near) continue;
            var q: usize = 0;
            var depth: u32 = 0;
            while (true) : (depth += 1) {
                const cur = qs.items[q];
                if (cur.kids[0] == -1 and cur.point == -1 and cur.mass == 0) {
                    qs.items[q].point = @intCast(i);
                    qs.items[q].mass = 1;
                    break;
                }
                if (depth > 24) {
                    qs.items[q].mass += 1;
                    break;
                }
                if (cur.kids[0] == -1) {
                    const h = cur.size / 2;
                    for (0..4) |c4| {
                        qs.items[q].kids[c4] = @intCast(qs.items.len);
                        qs.append(g.gpa, .{ .x0 = cur.x0 + if (c4 & 1 != 0) h else 0, .y0 = cur.y0 + if (c4 & 2 != 0) h else 0, .size = h }) catch return;
                    }
                    if (cur.point >= 0) {
                        const p = nodes[@intCast(cur.point)];
                        const h2 = qs.items[q].size / 2;
                        const ci: usize = @as(usize, @intFromBool(p.x >= cur.x0 + h2)) | (@as(usize, @intFromBool(p.y >= cur.y0 + h2)) << 1);
                        const kid: usize = @intCast(qs.items[q].kids[ci]);
                        qs.items[kid].point = cur.point;
                        qs.items[kid].mass = 1;
                        qs.items[q].point = -1;
                    }
                }
                qs.items[q].mass += 1;
                const h = qs.items[q].size / 2;
                const ci: usize = @as(usize, @intFromBool(nd.x >= qs.items[q].x0 + h)) | (@as(usize, @intFromBool(nd.y >= qs.items[q].y0 + h)) << 1);
                q = @intCast(qs.items[q].kids[ci]);
            }
        }
        var qi = qs.items.len;
        while (qi > 0) {
            qi -= 1;
            const cur = &qs.items[qi];
            if (cur.kids[0] == -1) {
                if (cur.point >= 0) {
                    cur.mx = nodes[@intCast(cur.point)].x;
                    cur.my = nodes[@intCast(cur.point)].y;
                }
                continue;
            }
            var sx: f32 = 0;
            var sy: f32 = 0;
            var m: f32 = 0;
            for (cur.kids) |kd| {
                const kq = qs.items[@intCast(kd)];
                sx += kq.mx * kq.mass;
                sy += kq.my * kq.mass;
                m += kq.mass;
            }
            if (m > 0) {
                cur.mx = sx / m;
                cur.my = sy / m;
            }
            cur.mass = m;
        }
        const theta2: f32 = 0.81;
        const reach2: f32 = 160_000;
        var stack: std.ArrayList(u32) = .empty;
        defer stack.deinit(g.gpa);
        for (nodes, 0..) |*nd, i| {
            if (!nd.near) continue;
            stack.clearRetainingCapacity();
            stack.append(g.gpa, 0) catch return;
            while (stack.pop()) |si| {
                const cur = qs.items[si];
                if (cur.mass == 0) continue;
                const dx = cur.mx - nd.x;
                const dy = cur.my - nd.y;
                const d2 = dx * dx + dy * dy;
                const leaf = cur.kids[0] == -1;
                if (leaf and cur.point == @as(i32, @intCast(i))) continue;
                if (leaf or cur.size * cur.size < theta2 * d2) {
                    if (d2 > reach2) continue;
                    const f = k * cur.mass / @max(d2, 0.02);
                    nd.vx -= dx * f;
                    nd.vy -= dy * f;
                    continue;
                }
                const far = @sqrt(d2) - cur.size * 0.7072;
                if (far > 400) continue;
                for (cur.kids) |kd| stack.append(g.gpa, @intCast(kd)) catch return;
            }
        }
    }

    /// Frames every visible node; `t` < 1 glides there (used while the layout settles).
    pub fn fitSmooth(g: *Graph, w: f32, h: f32, t: f32) void {
        const cx = g.cam_x;
        const cy = g.cam_y;
        const z = g.zoom;
        g.fit(w, h);
        g.cam_x = cx + (g.cam_x - cx) * t;
        g.cam_y = cy + (g.cam_y - cy) * t;
        g.zoom = z + (g.zoom - z) * t;
    }

    /// Frames every visible node.
    pub fn fit(g: *Graph, w: f32, h: f32) void {
        var x0: f32 = std.math.inf(f32);
        var y0: f32 = std.math.inf(f32);
        var x1: f32 = -std.math.inf(f32);
        var y1: f32 = -std.math.inf(f32);
        for (g.nodes.items) |nd| {
            if (!nd.near) continue;
            x0 = @min(x0, nd.x);
            y0 = @min(y0, nd.y);
            x1 = @max(x1, nd.x);
            y1 = @max(y1, nd.y);
        }
        if (x0 > x1) return;
        g.cam_x = (x0 + x1) / 2;
        g.cam_y = (y0 + y1) / 2;
        const z = @min(w / @max(x1 - x0 + 160, 1), h / @max(y1 - y0 + 160, 1));
        g.zoom = std.math.clamp(z, 0.15, 2.5);
    }
};

test "graph builds edges from links" {
    const gpa = std.testing.allocator;
    var st: store.Store = .{ .gpa = gpa, .root = &.{} };
    defer st.notes.deinit(gpa);
    try st.notes.append(gpa, .{ .dir = @constCast("a"), .folder = &.{}, .title = @constCast("A"), .preview = &.{}, .search = &.{}, .modified = 0, .created = 0, .links = @constCast("b\tsee b\n") });
    try st.notes.append(gpa, .{ .dir = @constCast("b"), .folder = &.{}, .title = @constCast("B"), .preview = &.{}, .search = &.{}, .modified = 0, .created = 0 });
    var g: Graph = .{ .gpa = gpa };
    defer g.deinit();
    const titles = [_][]const u8{ "a", "b" };
    try g.build(&st, &titles);
    try std.testing.expectEqual(@as(usize, 1), g.edges.items.len);
    try std.testing.expectEqual(@as(u32, 1), g.nodes.items[0].deg);
    var k: u32 = 0;
    while (g.step()) : (k += 1) if (k > 2000) break;
    try std.testing.expect(k < 2000);
    const dx = g.nodes.items[0].x - g.nodes.items[1].x;
    const dy = g.nodes.items[0].y - g.nodes.items[1].y;
    try std.testing.expect(@sqrt(dx * dx + dy * dy) > 10);
}
