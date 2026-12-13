const std = @import("std");
const store = @import("store.zig");
const xopp = @import("xopp.zig");
const ink = @import("ink.zig");
const table = @import("table.zig");
const calc = @import("calc.zig");
const chart = @import("chart.zig");
const diagram = @import("diagram.zig");
const settings = @import("settings.zig");
const theme = @import("theme.zig");
const doc = @import("doc.zig");
const tape = @import("tape.zig");
const sys = @import("sys.zig");

const alphabet = "{}[]()\":,.-+*/=<>|#&;$\\^_ \n\t0123456789abcxyzABC";

fn noise(r: std.Random, buf: []u8, len: usize) []u8 {
    const n = @min(len, buf.len);
    for (buf[0..n]) |*b| b.* = if (r.uintLessThan(u8, 4) == 0) r.int(u8) else alphabet[r.uintLessThan(usize, alphabet.len)];
    return buf[0..n];
}

fn mutate(r: std.Random, src: []const u8, buf: []u8) []u8 {
    var n = @min(src.len, buf.len);
    @memcpy(buf[0..n], src[0..n]);
    const edits = 1 + r.uintLessThan(usize, 8);
    for (0..edits) |_| {
        if (n == 0) break;
        const at = r.uintLessThan(usize, n);
        switch (r.uintLessThan(u8, 4)) {
            0 => buf[at] = r.int(u8),
            1 => buf[at] = alphabet[r.uintLessThan(usize, alphabet.len)],
            2 => n = at,
            else => if (n < buf.len) {
                std.mem.copyBackwards(u8, buf[at + 1 .. n + 1], buf[at..n]);
                buf[at] = alphabet[r.uintLessThan(usize, alphabet.len)];
                n += 1;
            },
        }
    }
    return buf[0..n];
}

test "fuzz: note JSON never crashes or leaks" {
    const gpa = std.testing.allocator;
    var d = doc.Doc.init(gpa);
    defer d.deinit();
    _ = try d.insertBlock(0, .{}, "Title");
    _ = try d.insertBlock(1, .{ .kind = .check, .checked = true }, "buy **milk** $x^2$");
    _ = try d.insertBlock(2, .{ .kind = .h2, .checked = true }, "folded");
    var pts = [_]doc.Point{ .{ .x = 0, .y = 0, .p = 1, .t = 0 }, .{ .x = 5, .y = 4, .p = 0.6, .t = 12 } };
    try d.addStroke(.{ .id = 7, .block = d.blocks.items[1].id, .x = 3, .y = 4, .tool = .pencil, .color = .red, .width = 2, .points = &pts, .t0 = 1700000000000, .ms = 12, .dash = 1 });
    const good = try store.Store.serialize(gpa, &d, 1, 2, true);
    defer gpa.free(good);
    var prng = std.Random.DefaultPrng.init(std.testing.random_seed ^ 0x1e4a);
    const r = prng.random();
    var buf: [8192]u8 = undefined;
    for (0..3000) |i| {
        const input = if (i % 4 == 0) noise(r, &buf, r.uintLessThan(usize, 600)) else mutate(r, good, &buf);
        var nd = store.Store.parse(gpa, input) catch continue;
        nd.deinit();
    }
}

test "fuzz: xopp, ink and point times" {
    const gpa = std.testing.allocator;
    const good =
        \\<xournal><page width="595" height="842"><layer><stroke tool="pen" ts="5" color="#ff0000ff" width="1.4 1 2">1 2 3 4 5 6</stroke><text>a &amp; b</text></layer></page></xournal>
    ;
    var prng = std.Random.DefaultPrng.init(std.testing.random_seed ^ 0xa11ce);
    const r = prng.random();
    var buf: [4096]u8 = undefined;
    for (0..3000) |i| {
        const input = if (i % 3 == 0) noise(r, &buf, r.uintLessThan(usize, 400)) else mutate(r, good, &buf);
        if (xopp.parse(gpa, input)) |f| {
            var ff = f;
            ff.deinit();
        } else |_| {}
        if (ink.decode(gpa, input)) |p| {
            ink.decodeTimes(input, p);
            gpa.free(p);
        } else |_| {}
    }
}

test "fuzz: tables, calculations, charts, diagrams, settings, themes" {
    const gpa = std.testing.allocator;
    const seeds = [_][]const u8{
        "| a | b |\n| --- | --- |\n| 1 | =A2*2 |\n| =SUM(B2:B9) | x |",
        "price = 4.5\ntax = 18%\nprice * (1 + tax) =",
        "bar Weekly\nMon 2\nTue 4\nWed: 3",
        "flow\nA[Start] -> B{ok?}\nB -> C((end))\nB --- A",
        "seq\nAlice -> Bob: hi\nBob --> Alice: yo",
        "class\nclass A {\n+int x\n}\nA <|-- B",
        "theme = dark\npaper = iso_dots\nsort = title",
        "background #101010\nforeground #eeeeee\ncolor1 #ff0000",
    };
    var prng = std.Random.DefaultPrng.init(std.testing.random_seed ^ 0xc0ffee);
    const r = prng.random();
    var buf: [2048]u8 = undefined;
    var ch = chart.Chart.init(gpa);
    defer ch.deinit();
    for (0..4000) |i| {
        const seed = seeds[i % seeds.len];
        const input = if (i % 5 == 0) noise(r, &buf, r.uintLessThan(usize, 300)) else mutate(r, seed, &buf);
        var g: table.Grid = .{};
        defer g.deinit(gpa);
        g.build(gpa, input) catch continue;
        if (table.Eval.init(gpa, input, &g)) |ev| {
            var e = ev;
            for (0..g.cells.items.len) |ci| _ = e.cell(ci);
            e.deinit(gpa);
        } else |_| {}
        var env: calc.Env = .{};
        var lines = std.mem.splitScalar(u8, input, '\n');
        while (lines.next()) |ln| _ = calc.evaluate(&env, ln);
        ch.parse(input, .{});
        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        _ = diagram.build(arena.allocator(), null, "", input, null) catch {};
        _ = settings.Settings.parse(input);
        _ = theme.parse(gpa, input);
    }
}

test "fuzz: replay tapes" {
    const gpa = std.testing.allocator;
    var prng = std.Random.DefaultPrng.init(std.testing.random_seed ^ 0x7a9e);
    const r = prng.random();
    var dir_buf: [128]u8 = undefined;
    const dir = try std.fmt.bufPrint(&dir_buf, "/tmp/lekha-fuzz-{x}", .{r.int(u64)});
    try sys.makePath(dir);
    defer {
        var pb: [200]u8 = undefined;
        sys.removeFile(std.fmt.bufPrint(&pb, "{s}/{s}", .{ dir, tape.file_name }) catch "") catch {};
        sys.removeDir(dir) catch {};
    }
    var buf: [2048]u8 = undefined;
    var pb: [200]u8 = undefined;
    const path = try std.fmt.bufPrint(&pb, "{s}/{s}", .{ dir, tape.file_name });
    for (0..1500) |_| {
        const body = noise(r, buf[8..], r.uintLessThan(usize, 600));
        @memcpy(buf[0..8], "LKTAPE01");
        try sys.writeAtomic(path, buf[0 .. 8 + body.len]);
        var d = doc.Doc.init(gpa);
        defer d.deinit();
        if (tape.Replay.load(gpa, dir, &d)) |rp| {
            var rr = rp;
            rr.seek(r.uintLessThan(usize, 64)) catch {};
            rr.deinit();
        } else |_| {}
    }
}
