//! lekha: notes with text, ink and (later) diagrams on one page.
//!
//!   lekha [FILE | --new]          open the window, or bring the open one to the front; FILE is a
//!                                 PDF or Xournal++ file to write on, --new starts an empty note
//!   lekha --capture               a small quick-note window
//!   lekha --render OUT.png [--size WxH] [--scale S] [--script FILE]
//!                                 draw headless (EGL surfaceless) and write a PNG; the script
//!                                 drives the app like a user would, for tests
//!
//! Notes live in $LEKHA_DIR, or ~/Documents/Notes.
const std = @import("std");
const c = @import("c");
const htr = @import("htr.zig");
pub const sys = @import("sys.zig");
pub const theme = @import("theme.zig");
pub const gl = @import("gl.zig");
pub const font = @import("font.zig");
pub const doc = @import("doc.zig");
pub const layout = @import("layout.zig");
pub const ink = @import("ink.zig");
pub const store = @import("store.zig");
pub const diagram = @import("diagram.zig");
pub const calc = @import("calc.zig");
pub const page = @import("page.zig");
pub const app = @import("app.zig");
pub const wl = @import("wl.zig");
pub const saver = @import("saver.zig");
pub const tags = @import("tags.zig");
pub const fuzzy = @import("fuzzy.zig");
pub const graph = @import("graph.zig");
pub const chart = @import("chart.zig");
pub const shapes = @import("shapes.zig");
pub const images = @import("images.zig");
pub const table = @import("table.zig");
pub const instance = @import("instance.zig");

fn usage() noreturn {
    std.debug.print("usage: lekha [FILE | --new | --capture] [--render OUT.png [--size WxH] [--scale S] [--script FILE]]\n", .{});
    std.process.exit(2);
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    _ = c.setlocale(c.LC_ALL, "");
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    var render_out: ?[]const u8 = null;
    var script: ?[]const u8 = null;
    var w: u32 = 1200;
    var h: u32 = 780;
    var scale: f32 = 1;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--render")) {
            render_out = nextArg(args, &i);
        } else if (std.mem.eql(u8, a, "--script")) {
            script = nextArg(args, &i);
        } else if (std.mem.eql(u8, a, "--size")) {
            const s = nextArg(args, &i);
            const x = std.mem.indexOfScalar(u8, s, 'x') orelse usage();
            w = std.fmt.parseInt(u32, s[0..x], 10) catch usage();
            h = std.fmt.parseInt(u32, s[x + 1 ..], 10) catch usage();
        } else if (std.mem.eql(u8, a, "--capture")) {
            app.capture_mode = true;
        } else if (std.mem.eql(u8, a, "--new")) {
            app.open_new = true;
        } else if (std.mem.eql(u8, a, "--scale")) {
            scale = std.fmt.parseFloat(f32, nextArg(args, &i)) catch usage();
        } else if (a.len > 0 and a[0] != '-') {
            app.open_path = a;
        } else usage();
    }

    if (render_out) |out| return headless(gpa, out, script, w, h, scale);
    if (!app.capture_mode and !instance.claim(gpa, app.open_path, app.open_new)) return;
    try wl.run(gpa);
}

extern "c" fn malloc_trim(pad: usize) c_int;

fn nextArg(list: []const [:0]const u8, k: *usize) []const u8 {
    k.* += 1;
    if (k.* >= list.len) usage();
    return list[k.*];
}

/// The screen y of a part of the notes list, so scripts do not depend on its layout:
/// @note0 and @pin0 (a note's row and its pin), @folder0 (All Notes, then folders, then New Folder), @sort.
fn rowY(a: *app.App, name: []const u8) ?f32 {
    const digits = std.mem.trimStart(u8, name, "abcdefghijklmnopqrstuvwxyz");
    const what = name[0 .. name.len - digits.len];
    const i: f32 = @floatFromInt(std.fmt.parseInt(u32, if (digits.len > 0) digits else "0", 10) catch return null);
    if (std.mem.eql(u8, what, "note")) return a.notesTop() + (i + 0.5) * a.noteRowH();
    if (std.mem.eql(u8, what, "pin")) return a.notesTop() + i * a.noteRowH() + a.u(14);
    if (std.mem.eql(u8, what, "folder")) return a.foldersTop() + (i + 0.5) * a.folderRowH();
    if (std.mem.eql(u8, what, "sort")) return a.notesHeaderTop() + a.u(11);
    return null;
}

fn settle(a: *app.App, w: u32, h: u32, s: f32) void {
    // the first frame lays out; let smooth scrolling come to rest
    var k: u32 = 0;
    while (k < 30) : (k += 1) {
        a.frame(@floatFromInt(w), @floatFromInt(h), s);
        if (!a.anim) break;
    }
}

fn headless(gpa: std.mem.Allocator, out: []const u8, script: ?[]const u8, w0: u32, h0: u32, scale: f32) !void {
    const tr0 = sys.nowNs();
    const trace = sys.getenv("LEKHA_TRACE") != null;
    var egl = try gl.Egl.init(null);
    defer egl.deinit();
    if (trace) std.debug.print("egl {d:.1} ms\n", .{@as(f64, @floatFromInt(sys.nowNs() - tr0)) / 1e6});
    var w = w0;
    var h = h0;
    var r = try gl.Renderer.init(gpa);
    defer r.deinit();
    if (trace) std.debug.print("renderer {d:.1} ms ({s})\n", .{ @as(f64, @floatFromInt(sys.nowNs() - tr0)) / 1e6, std.mem.span(@as([*:0]const u8, @ptrCast(c.glGetString(c.GL_RENDERER)))) });
    const fonts = try font.Fonts.init(gpa);
    defer fonts.deinit();
    if (trace) std.debug.print("fonts {d:.1} ms\n", .{@as(f64, @floatFromInt(sys.nowNs() - tr0)) / 1e6});
    const a = try app.App.init(gpa, fonts, &r, null);
    defer a.deinit();
    a.focused = true;
    if (trace) std.debug.print("app {d:.1} ms\n", .{@as(f64, @floatFromInt(sys.nowNs() - tr0)) / 1e6});

    var off = gl.Offscreen.init(@intCast(w), @intCast(h));
    settle(a, w, h, scale);
    if (trace) {
        c.glFinish();
        std.debug.print("first frame {d:.1} ms\n", .{@as(f64, @floatFromInt(sys.nowNs() - tr0)) / 1e6});
    }

    if (script) |path| {
        const data = try sys.readFile(gpa, path, 1 << 22);
        defer gpa.free(data);
        var lines = std.mem.splitScalar(u8, data, '\n');
        var ln_no: u32 = 0;
        while (lines.next()) |raw| {
            ln_no += 1;
            const line = std.mem.trim(u8, raw, " \t\r");
            if (line.len == 0 or line[0] == '#') continue;
            const sp = std.mem.indexOfScalar(u8, line, ' ') orelse line.len;
            const cmd = line[0..sp];
            const rest = if (sp < line.len) line[sp + 1 ..] else "";
            var nums: [64]f32 = undefined;
            var nn: usize = 0;
            {
                var it = std.mem.tokenizeAny(u8, rest, " ,");
                while (it.next()) |t| {
                    if (nn == nums.len) break;
                    nums[nn] = if (t[0] == '@') rowY(a, t[1..]) orelse break else std.fmt.parseFloat(f32, t) catch break;
                    nn += 1;
                }
            }
            if (std.mem.eql(u8, cmd, "type")) {
                // the rest of the line, verbatim; \n is Enter
                var k: usize = 0;
                while (k < rest.len) {
                    if (rest[k] == '\\' and k + 1 < rest.len and rest[k + 1] == 'n') {
                        a.key(c.XKB_KEY_Return, "", .{});
                        k += 2;
                        continue;
                    }
                    const n = std.unicode.utf8ByteSequenceLength(rest[k]) catch 1;
                    const s = rest[k..@min(rest.len, k + n)];
                    const cp = std.unicode.utf8Decode(s) catch ' ';
                    a.key(c.xkb_utf32_to_keysym(cp), s, .{});
                    k += n;
                    a.frame(@floatFromInt(w), @floatFromInt(h), scale);
                }
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "key")) {
                // key ctrl+shift+Left [count]
                var it = std.mem.tokenizeScalar(u8, rest, ' ');
                const combo = it.next() orelse continue;
                const count = std.fmt.parseInt(u32, it.next() orelse "1", 10) catch 1;
                var mods: app.Mods = .{};
                var parts = std.mem.splitScalar(u8, combo, '+');
                var name: []const u8 = "";
                while (parts.next()) |p| {
                    if (std.mem.eql(u8, p, "ctrl")) {
                        mods.ctrl = true;
                    } else if (std.mem.eql(u8, p, "shift")) {
                        mods.shift = true;
                    } else if (std.mem.eql(u8, p, "alt")) {
                        mods.alt = true;
                    } else name = p;
                }
                var zbuf: [64]u8 = undefined;
                const z = std.fmt.bufPrintSentinel(&zbuf, "{s}", .{name}, 0) catch continue;
                const sym = c.xkb_keysym_from_name(z.ptr, c.XKB_KEYSYM_NO_FLAGS);
                if (sym == 0) fail(ln_no, "unknown key", name);
                var k: u32 = 0;
                while (k < count) : (k += 1) {
                    a.key(sym, "", mods);
                    settle(a, w, h, scale);
                }
            } else if (std.mem.eql(u8, cmd, "move") and nn >= 2) {
                a.pointerMove(nums[0], nums[1]);
                settle(a, w, h, scale);
            } else if ((std.mem.eql(u8, cmd, "click") or std.mem.eql(u8, cmd, "shiftclick")) and nn >= 2) {
                a.clicked.time = 0;
                a.pointerMove(nums[0], nums[1]);
                a.button(.left, true, .{ .shift = cmd[0] == 's' or a.held.shift, .ctrl = a.held.ctrl, .alt = a.held.alt });
                a.button(.left, false, .{});
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "dblclick") and nn >= 2) {
                a.clicked.time = 0;
                a.pointerMove(nums[0], nums[1]);
                a.button(.left, true, .{});
                a.button(.left, false, .{});
                a.button(.left, true, .{});
                a.button(.left, false, .{});
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "drag") and nn >= 4) {
                // drag x0 y0 x1 y1 [...]: a mouse path with the button held
                a.clicked.time = 0;
                a.pointerMove(nums[0], nums[1]);
                a.button(.left, true, a.held);
                walk(a, nums[0..nn], false);
                a.button(.left, false, a.held);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "dragnode") or std.mem.eql(u8, cmd, "clicknode")) {
                const p = a.graphNodePub(rest) orelse fail(ln_no, "no graph node", rest);
                a.clicked.time = 0;
                a.pointerMove(p[0], p[1]);
                a.button(.left, true, a.held);
                if (cmd[0] == 'd') {
                    const pts = [_]f32{ p[0], p[1], p[0] + 40, p[1] + 40, p[0] + 80, p[1] + 80 };
                    walk(a, &pts, false);
                }
                a.button(.left, false, a.held);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "hover") and nn >= 2) {
                // hover X Y: a tablet pen above the page
                a.penHover(nums[0], nums[1]);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "penbutton") and nn >= 2) {
                // penbutton N 1|0: barrel button N (1 lower, 2 upper) pressed or released
                a.penButton(@intFromFloat(nums[0]), nums[1] != 0);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "expectscroll") and nn >= 1) {
                // expectscroll MIN: the page has scrolled at least MIN pixels
                if (a.scroll_target < nums[0]) fail(ln_no, "page did not scroll", rest);
            } else if (std.mem.eql(u8, cmd, "scrollx") and nn >= 1) {
                a.scrollBy(nums[0], 0, false);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "expectscrollx") and nn >= 1) {
                if (@abs(a.scroll_x - nums[0]) > 20) {
                    std.log.err("script line {d}: scroll_x is {d:.1}, expected ~{d:.1}", .{ ln_no, a.scroll_x, nums[0] });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectsheets") and nn >= 1) {
                const want: usize = @intFromFloat(nums[0]);
                if (a.page.sheets.items.len != want) {
                    std.log.err("script line {d}: {d} sheets, expected {d}", .{ ln_no, a.page.sheets.items.len, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectpdfhits") and nn >= 1) {
                const want: usize = @intFromFloat(nums[0]);
                const got: usize = if (a.find) |f| f.pdf_hits.items.len else 0;
                if (got != want) {
                    std.log.err("script line {d}: {d} pdf hits, expected {d}", .{ ln_no, got, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectpdfsel") and nn >= 1) {
                const want_on = nums[0] != 0;
                const got_on = a.pdf_sel != null and a.pdf_sel.?.rects.items.len > 0;
                if (got_on != want_on) fail(ln_no, "pdf selection state", rest);
            } else if (std.mem.eql(u8, cmd, "expectlayers") and nn >= 1) {
                const want: usize = @intFromFloat(nums[0]);
                const got = a.d.layerCount();
                if (got != want) {
                    std.log.err("script line {d}: {d} layers, expected {d}", .{ ln_no, got, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectsteady")) {
                // expectsteady: page down and back, then zoom in and out; no PDF page in view may
                // be blank, neither when it comes into view nor while it redraws
                for (0..40) |step| {
                    const by = a.viewH();
                    a.scroll = std.math.clamp(a.scroll + (if (step < 20) by else -by), a.minScroll(), a.maxScroll());
                    a.scroll_target = a.scroll;
                    a.page.blank_pages = 0;
                    a.frame(@floatFromInt(w), @floatFromInt(h), scale);
                    if (a.page.blank_pages > 0) {
                        std.log.err("script line {d}: {d} blank pages at scroll step {d}", .{ ln_no, a.page.blank_pages, step });
                        std.process.exit(1);
                    }
                    var spins: u32 = 0;
                    while (a.imgs.busy() and spins < 50) : (spins += 1) {
                        _ = c.usleep(5000);
                        _ = a.tick(sys.nowMs());
                        settle(a, w, h, scale);
                    }
                }
                for ([_]f32{ 1.1, 1.25, 1.5, 1.2, 0.9, 1 }) |z| {
                    a.setZoom(z, @floatFromInt(w / 2), @floatFromInt(h / 2));
                    a.page.blank_pages = 0;
                    a.frame(@floatFromInt(w), @floatFromInt(h), scale);
                    if (a.page.blank_pages > 0) {
                        std.log.err("script line {d}: {d} blank pages at zoom {d}", .{ ln_no, a.page.blank_pages, z });
                        std.process.exit(1);
                    }
                    var spins: u32 = 0;
                    while (a.imgs.busy() and spins < 400) : (spins += 1) {
                        _ = c.usleep(5000);
                        _ = a.tick(sys.nowMs());
                        settle(a, w, h, scale);
                    }
                }
            } else if (std.mem.eql(u8, cmd, "expectread") and nn >= 1) {
                // expectread ON [PAGE [HIGHLIGHTS]]: reading or not, the page in view, how much is highlighted
                a.page.sync(&a.eng, &a.d, a.columnW(), a.pageScale());
                a.settleRead();
                a.gatherHighlights();
                const pg = app.app_read.pageNow(a)[0];
                if (a.read.on != (nums[0] != 0) or (nn >= 2 and pg != @as(u32, @intFromFloat(nums[1]))) or (nn >= 3 and a.read.highlights.items.len != @as(usize, @intFromFloat(nums[2])))) {
                    std.log.err("script line {d}: reading {}, page {d}, {d} highlights", .{ ln_no, a.read.on, pg, a.read.highlights.items.len });
                    for (a.read.highlights.items) |hl| std.log.err("  p. {d}: {s}", .{ hl.page, hl.text });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "handover")) {
                // handover [FILE]: what a second start of lekha does (no file: an empty note)
                instance.post(a.st.root, if (rest.len > 0) rest else null) catch |e| {
                    std.log.err("script line {d}: handover: {s}", .{ ln_no, @errorName(e) });
                    std.process.exit(1);
                };
                a.importInbox();
            } else if (std.mem.eql(u8, cmd, "expectlayer") and nn >= 4) {
                // expectlayer N opacity locked strokes
                const li: u8 = @intFromFloat(nums[0]);
                var cnt: usize = 0;
                for (a.d.strokes.items) |s| if (s.layer == li) {
                    cnt += 1;
                };
                const op: u32 = @intFromFloat(@round(a.d.layerOpacity(li) * 100));
                if (op != @as(u32, @intFromFloat(nums[1])) or a.d.layerLocked(li) != (nums[2] != 0) or cnt != @as(usize, @intFromFloat(nums[3]))) {
                    std.log.err("script line {d}: layer {d} has opacity {d}, locked {}, {d} strokes", .{ ln_no, li, op, a.d.layerLocked(li), cnt });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectactivelayer") and nn >= 1) {
                const want: u8 = @intFromFloat(nums[0]);
                if (a.d.active_layer != want) {
                    std.log.err("script line {d}: active layer is {d}, expected {d}", .{ ln_no, a.d.active_layer, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectboxes") and nn >= 1) {
                const want: usize = @intFromFloat(nums[0]);
                if (a.d.boxes.items.len != want) {
                    std.log.err("script line {d}: {d} boxes, expected {d}", .{ ln_no, a.d.boxes.items.len, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectboxtext")) {
                var found = false;
                for (a.d.boxes.items) |bx| if (std.mem.indexOf(u8, bx.text, rest) != null) {
                    found = true;
                    break;
                };
                if (!found) fail(ln_no, "floating box text not found", rest);
            } else if (std.mem.eql(u8, cmd, "expectring") and nn >= 1) {
                // expectring 1|0: the tool ring is open or closed
                if ((a.ring != null) != (nums[0] != 0)) fail(ln_no, "ring state", rest);
            } else if (std.mem.eql(u8, cmd, "benchtape") and nn >= 2) {
                // benchtape KEYS STROKES: record a long session, then time replay
                const keys: u32 = @intFromFloat(nums[0]);
                const strokes: u32 = @intFromFloat(nums[1]);
                const letters = "abcdefghijklmnopqrstuvwxyz";
                var k: u32 = 0;
                var t0 = sys.nowNs();
                while (k < keys) : (k += 1) {
                    if (k % 70 == 69) a.key(c.XKB_KEY_Return, "", .{}) else {
                        const ch = letters[k % 26 ..][0..1];
                        a.key(c.xkb_utf32_to_keysym(ch[0]), ch, .{});
                    }
                }
                k = 0;
                while (k < strokes) : (k += 1) {
                    const y = 200 + @as(f32, @floatFromInt(k % 30)) * 12;
                    const x = 420 + @as(f32, @floatFromInt((k * 37) % 300));
                    a.penDown(.pen, x, y, 0.5);
                    var j: u32 = 0;
                    while (j < 60) : (j += 1) a.penMove(x + @as(f32, @floatFromInt(j)) * 2, y + @sin(@as(f32, @floatFromInt(j)) * 0.3) * 6, 0.6);
                    a.penUp();
                }
                const rec_ms = @as(f64, @floatFromInt(sys.nowNs() - t0)) / 1e6;
                t0 = sys.nowNs();
                a.saveNow();
                const save_ms = @as(f64, @floatFromInt(sys.nowNs() - t0)) / 1e6;
                t0 = sys.nowNs();
                a.enterReplay();
                const load_ms = @as(f64, @floatFromInt(sys.nowNs() - t0)) / 1e6;
                const rw = a.rewind orelse fail(ln_no, "no tape", rest);
                const len = rw.rp.length();
                var times: std.ArrayList(f64) = .empty;
                defer times.deinit(gpa);
                var rng = std.Random.DefaultPrng.init(7);
                var q: u32 = 0;
                while (q < 200) : (q += 1) {
                    const pos = rng.random().intRangeAtMost(i64, 0, len);
                    const s0 = sys.nowNs();
                    a.rewindSeekPub(pos);
                    try times.append(gpa, @as(f64, @floatFromInt(sys.nowNs() - s0)) / 1e6);
                }
                std.mem.sort(f64, times.items, {}, std.sort.asc(f64));
                // playback: one frame's worth of tape at 4x
                a.rewindSeekPub(0);
                var pmax: f64 = 0;
                var pos: i64 = 0;
                while (pos < len) : (pos += 64) {
                    const s0 = sys.nowNs();
                    a.rewindSeekPub(pos);
                    pmax = @max(pmax, @as(f64, @floatFromInt(sys.nowNs() - s0)) / 1e6);
                }
                std.debug.print("benchtape: {d} events, tape {d} KB ({d:.1} B/event), {d} checkpoints; record {d:.1} ms, save+flush {d:.2} ms, open replay {d:.1} ms; random seek median {d:.2} ms p95 {d:.2} ms max {d:.2} ms; play step max {d:.2} ms; replay memory {d} KB\n", .{
                    rw.rp.events.items.len, rw.rp.data.len / 1024, @as(f64, @floatFromInt(rw.rp.data.len)) / @as(f64, @floatFromInt(rw.rp.events.items.len)), rw.rp.ckpts.items.len, rec_ms, save_ms, load_ms, times.items[100], times.items[190], times.items[199], pmax, rw.rp.memory() / 1024,
                });
                a.exitReplay(false);
            } else if (std.mem.eql(u8, cmd, "expectpanel")) {
                // expectpanel none|help|settings
                if (!std.mem.eql(u8, @tagName(a.panel), rest)) {
                    std.log.err("script line {d}: panel is {s}", .{ ln_no, @tagName(a.panel) });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectmenu") and nn >= 1) {
                // expectmenu N: the Insert menu shows N rows (0: closed)
                const n: usize = if (a.menu) |m| m.n else 0;
                if (n != @as(usize, @intFromFloat(nums[0]))) {
                    std.log.err("script line {d}: menu has {d} rows", .{ ln_no, n });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "set")) {
                // set NAME = VALUE: a line of settings.conf
                var sb: [4096]u8 = undefined;
                const n = a.cfg.write(&sb).len;
                @memcpy(sb[n..][0..rest.len], rest);
                a.cfg = .parse(sb[0 .. n + rest.len]);
                a.applySettings(false);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "expectsetting")) {
                // expectsetting NAME VALUE (as written in settings.conf)
                var buf: [2048]u8 = undefined;
                const all = a.cfg.write(&buf);
                var want_b: [128]u8 = undefined;
                const want = std.fmt.bufPrint(&want_b, "\n{s}\n", .{blk: {
                    var it = std.mem.splitScalar(u8, rest, ' ');
                    const nm = it.next() orelse "";
                    var vb: [96]u8 = undefined;
                    break :blk std.fmt.bufPrint(&vb, "{s} = {s}", .{ nm, it.rest() }) catch "";
                }}) catch "";
                if (std.mem.indexOf(u8, all, want) == null) {
                    std.log.err("script line {d}: settings are\n{s}", .{ ln_no, all });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "reopen")) {
                // reopen: read the note again from disk, as a new session would
                a.reopenPub();
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "replay")) {
                // replay: open the note's tape (the page shows its end)
                a.enterReplay();
                if (a.rewind == null) fail(ln_no, "no tape", rest);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "replayat") and nn >= 1) {
                // replayat F: move to fraction F of the tape (0 start, 1 end)
                const rw = a.rewind orelse fail(ln_no, "not replaying", rest);
                const len: f32 = @floatFromInt(rw.rp.length());
                a.rewindSeekPub(@intFromFloat(nums[0] * len));
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "replaystep") and nn >= 1) {
                // replaystep N: show the note after N changes
                const rw = a.rewind orelse fail(ln_no, "not replaying", rest);
                const k: usize = @intFromFloat(nums[0]);
                a.rewindSeekPub(if (k == 0) 0 else rw.rp.events.items[@min(k, rw.rp.events.items.len) - 1].act);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "expectstyle") and nn >= 3) {
                // expectstyle B OFF BITS: the style byte at OFF of block B (8 = strike)
                const bi: usize = @intFromFloat(nums[0]);
                const at_off: usize = @intFromFloat(nums[1]);
                const b = if (bi < a.d.blocks.items.len) &a.d.blocks.items[bi] else fail(ln_no, "no block", rest);
                const got: u16 = if (at_off < b.styles.items.len) b.styles.items[at_off] else 255;
                if (got != @as(u16, @intFromFloat(nums[2]))) {
                    std.log.err("script line {d}: style {d}", .{ ln_no, got });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectsnapshots") and nn >= 1) {
                // expectsnapshots N: the tape restarted from a full copy N times
                const rw = a.rewind orelse fail(ln_no, "not replaying", rest);
                var n: usize = 0;
                for (rw.rp.events.items) |e| n += @intFromBool(e.kind == .snapshot);
                if (n != @as(usize, @intFromFloat(nums[0]))) {
                    std.log.err("script line {d}: tape has {d} snapshots", .{ ln_no, n });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectevents") and nn >= 1) {
                // expectevents N: the tape holds N changes
                const rw = a.rewind orelse fail(ln_no, "not replaying", rest);
                if (rw.rp.events.items.len != @as(usize, @intFromFloat(nums[0]))) {
                    std.log.err("script line {d}: tape has {d} events", .{ ln_no, rw.rp.events.items.len });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "brush")) {
                // brush NAME: the pen's brush (pen, ball, brush, pencil, nib)
                a.chooseBrush(std.meta.stringToEnum(doc.Tool, rest) orelse fail(ln_no, "unknown brush", rest));
            } else if (std.mem.eql(u8, cmd, "pen") and nn >= 4) {
                // pen x0 y0 x1 y1 [...]: a tablet pen, pressure rising then falling
                a.penDown(.pen, nums[0], nums[1], 0.3);
                walk(a, nums[0..nn], true);
                a.penUp();
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "penslow") and nn >= 4) {
                a.penDown(.pen, nums[0], nums[1], 0.5);
                var k: usize = 2;
                while (k + 1 < nn) : (k += 2) {
                    _ = c.usleep(15_000);
                    a.penMove(nums[k], nums[k + 1], 0.5);
                }
                a.penUp();
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "pendwell") and nn >= 4) {
                // pendwell x0 y0 x1 y1 [...]: a pen stroke held still at its end (real time, through tick)
                a.penDown(.pen, nums[0], nums[1], 0.5);
                walk(a, nums[0..nn], true);
                _ = c.usleep(520_000);
                _ = a.tick(sys.nowMs());
                a.penUp();
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "pastepng") and nn >= 2) {
                // pastepng W H: a generated picture, as if pasted from the clipboard
                const pw: u32 = @intFromFloat(nums[0]);
                const ph: u32 = @intFromFloat(nums[1]);
                const px = try gpa.alloc(u8, pw * ph * 4);
                defer gpa.free(px);
                for (0..ph) |yy| for (0..pw) |xx| {
                    const i = (yy * pw + xx) * 4;
                    px[i] = @intCast(xx * 255 / pw);
                    px[i + 1] = @intCast(yy * 255 / ph);
                    px[i + 2] = 180;
                    px[i + 3] = 255;
                };
                var img: c.png_image = std.mem.zeroes(c.png_image);
                img.version = c.PNG_IMAGE_VERSION;
                img.width = pw;
                img.height = ph;
                img.format = c.PNG_FORMAT_RGBA;
                var size: c.png_alloc_size_t = 0;
                if (c.png_image_write_to_memory(&img, null, &size, 0, px.ptr, 0, null) == 0) fail(ln_no, "png size", "");
                const mem = try gpa.alloc(u8, size);
                defer gpa.free(mem);
                if (c.png_image_write_to_memory(&img, mem.ptr, &size, 0, px.ptr, 0, null) == 0) fail(ln_no, "png write", "");
                a.pasteImage(mem[0..size]);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "scroll") and nn >= 1) {
                a.scrollBy(0, nums[0], false);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "pasteclip")) {
                // pasteclip: what lekha itself copied last (the rich copy)
                const t = try gpa.dupe(u8, a.clip_text orelse "");
                defer gpa.free(t);
                a.paste(t, false);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "expectcell") and nn >= 3) {
                // expectcell B R C VALUE: the table cell shows VALUE (formulas evaluated)
                const bi: usize = @intFromFloat(nums[0]);
                var it = std.mem.tokenizeScalar(u8, rest, ' ');
                for (0..3) |_| _ = it.next();
                const want = it.rest();
                var got_buf: [96]u8 = undefined;
                var got: []const u8 = "<none>";
                if (bi < a.d.blocks.items.len) {
                    const tt = a.d.blocks.items[bi].text.items;
                    var g: table.Grid = .{};
                    defer g.deinit(gpa);
                    try g.build(gpa, tt);
                    var ev = try table.Eval.init(gpa, tt, &g);
                    defer ev.deinit(gpa);
                    if (g.at(@intFromFloat(nums[1]), @intFromFloat(nums[2]))) |_| {
                        const f = table.format(got_buf[32..], ev.cell(g.rows.items[@intFromFloat(nums[1])] + @as(usize, @intFromFloat(nums[2]))));
                        got = std.fmt.bufPrint(got_buf[0..32], "{s}", .{f}) catch f;
                    }
                }
                if (!std.mem.eql(u8, got, want)) {
                    std.log.err("script line {d}: cell shows \"{s}\", expected \"{s}\"", .{ ln_no, got, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectimage") and nn >= 1) {
                // expectimage B: block B is a picture whose file loads
                const bi: usize = @intFromFloat(nums[0]);
                const ok = bi < a.d.blocks.items.len and a.d.blocks.items[bi].attrs.kind == .image and
                    !a.imgs.get(a.st.notes.items[a.note.?].dir, a.d.blocks.items[bi].attrs.media).failed;
                if (!ok) {
                    std.log.err("script line {d}: block {d} is not a picture that loads", .{ ln_no, bi });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "paste")) {
                var buf: std.ArrayList(u8) = .empty;
                defer buf.deinit(gpa);
                var k: usize = 0;
                while (k < rest.len) : (k += 1) {
                    if (rest[k] == '\\' and k + 1 < rest.len and (rest[k + 1] == 'n' or rest[k + 1] == 't')) {
                        try buf.append(gpa, if (rest[k + 1] == 'n') '\n' else '\t');
                        k += 1;
                    } else try buf.append(gpa, rest[k]);
                }
                a.paste(buf.items, false);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "cut")) {
                a.key(c.XKB_KEY_x, "", .{ .ctrl = true });
            } else if (std.mem.eql(u8, cmd, "copy")) {
                a.key(c.XKB_KEY_c, "", .{ .ctrl = true });
            } else if (std.mem.eql(u8, cmd, "pasteclip")) {
                const t = a.takeClipboard() orelse fail(ln_no, "clipboard empty", "");
                defer gpa.free(t);
                a.paste(t, false);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "size") and nn >= 2) {
                w = @intFromFloat(nums[0]);
                h = @intFromFloat(nums[1]);
                off = gl.Offscreen.init(@intCast(w), @intCast(h));
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "theme")) {
                const td = sys.readFile(gpa, rest, 1 << 20) catch fail(ln_no, "cannot read", rest);
                defer gpa.free(td);
                a.th = theme.parse(gpa, td);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "bench") and nn >= 1) {
                // bench N: N frames while scrolling through the note; prints frame times
                const frames: u32 = @intFromFloat(nums[0]);
                var times: std.ArrayList(f64) = .empty;
                defer times.deinit(gpa);
                var k: u32 = 0;
                while (k < frames) : (k += 1) {
                    a.scrollBy(0, 37, false);
                    const t0 = nowNs();
                    a.frame(@floatFromInt(w), @floatFromInt(h), scale);
                    c.glFinish();
                    try times.append(gpa, @as(f64, @floatFromInt(nowNs() - t0)) / 1e6);
                }
                std.mem.sort(f64, times.items, {}, std.sort.asc(f64));
                const n = times.items.len;
                std.debug.print("bench: {d} blocks, {d} strokes, {d} frames: median {d:.2} ms, p95 {d:.2} ms, max {d:.2} ms\n", .{ a.d.blocks.items.len, a.d.strokes.items.len, n, times.items[n / 2], times.items[n * 95 / 100], times.items[n - 1] });
            } else if (std.mem.eql(u8, cmd, "gennotes") and nn >= 1) {
                // gennotes N: N notes, each linking to three others and carrying a tag (graph benchmarks)
                const count: u32 = @intFromFloat(nums[0]);
                var k: u32 = 0;
                var title_buf: [64]u8 = undefined;
                var body: std.ArrayList(u8) = .empty;
                defer body.deinit(gpa);
                while (k < count) : (k += 1) {
                    a.newNote();
                    const t = try std.fmt.bufPrint(&title_buf, "Note {d}", .{k});
                    a.d.begin(a.sel, .other);
                    try a.d.replace(0, 0, 0, t, 0);
                    body.clearRetainingCapacity();
                    try body.print(gpa, "see #topic{d} ", .{k % 12});
                    var links: [3][2]u32 = undefined;
                    for (0..3) |j| {
                        const target = (k * 7 + @as(u32, @intCast(j)) * 131 + 1) % @max(count, 1);
                        const from: u32 = @intCast(body.items.len);
                        try body.print(gpa, "note {d}", .{target});
                        links[j] = .{ from, @intCast(body.items.len) };
                        try body.appendSlice(gpa, " and ");
                    }
                    _ = try a.d.insertBlock(1, .{}, body.items);
                    for (links) |l| try a.d.restyle(1, l[0], l[1], 1 << 6, true);
                    a.d.commit(a.sel);
                    a.saveNow();
                }
                a.refilterPub();
            } else if (std.mem.eql(u8, cmd, "benchink") and nn >= 2) {
                // benchink N DX: N scattered pen strokes, then eraser probes over them (shifted DX: misses)
                const count: u32 = @intFromFloat(nums[0]);
                var pts: [24]doc.Point = undefined;
                var rng = std.Random.DefaultPrng.init(7);
                const rnd = rng.random();
                a.d.begin(a.sel, .other);
                for (0..count) |_| {
                    const ox = rnd.float(f32) * 700;
                    const oy = rnd.float(f32) * 6000;
                    for (&pts, 0..) |*q, k| q.* = .{ .x = @as(f32, @floatFromInt(k)) * 3, .y = rnd.float(f32) * 20, .p = 0.6 };
                    try a.d.addStroke(.{ .id = sys.newId(), .block = a.d.blocks.items[0].id, .x = ox, .y = oy, .tool = .pen, .color = .ink, .width = 2.2, .points = &pts });
                }
                a.d.commit(a.sel);
                settle(a, w, h, scale);
                const probes: u32 = 2000;
                const t0 = nowNs();
                for (0..probes) |k| a.benchErase(@as(f32, @floatFromInt(k % 700)) + nums[1], @as(f32, @floatFromInt((k * 37) % 6000)));
                const per = @as(f64, @floatFromInt(nowNs() - t0)) / 1e3 / probes;
                std.debug.print("benchink: {d} strokes, eraser probe {d:.1} us\n", .{ a.d.strokes.items.len, per });
            } else if (std.mem.eql(u8, cmd, "benchgraph") and nn >= 1) {
                app.gtrace_step = 0;
                app.gtrace_draw = 0;
                a.run(.graph);
                a.pointerMove(@as(f32, @floatFromInt(w)) * 0.6, @as(f32, @floatFromInt(h)) * 0.5);
                const frames: u32 = @intFromFloat(nums[0]);
                var times: std.ArrayList(f64) = .empty;
                defer times.deinit(gpa);
                var k: u32 = 0;
                const t_all = nowNs();
                while (k < frames) : (k += 1) {
                    const t0 = nowNs();
                    a.frame(@floatFromInt(w), @floatFromInt(h), scale);
                    c.glFinish();
                    try times.append(gpa, @as(f64, @floatFromInt(nowNs() - t0)) / 1e6);
                }
                const total = @as(f64, @floatFromInt(nowNs() - t_all)) / 1e6;
                std.mem.sort(f64, times.items, {}, std.sort.asc(f64));
                const n = times.items.len;
                std.debug.print("benchgraph: {d} nodes, {d} edges, {d} frames in {d:.0} ms: median {d:.2} ms, p95 {d:.2} ms, max {d:.2} ms\n", .{ a.gv.?.nodes.items.len, a.gv.?.edges.items.len, n, total, times.items[n / 2], times.items[n * 95 / 100], times.items[n - 1] });
                if (sys.getenv("LEKHA_TRACE") != null) std.debug.print("  of which simulation {d:.0} ms, graph CPU {d:.0} ms\n", .{ @as(f64, @floatFromInt(app.gtrace_step)) / 1e6, @as(f64, @floatFromInt(app.gtrace_draw)) / 1e6 });
            } else if (std.mem.eql(u8, cmd, "benchtype") and nn >= 1) {
                // benchtype N: N keystrokes, each with its frame; prints keystroke-to-pixels times
                const count: u32 = @intFromFloat(nums[0]);
                var times: std.ArrayList(f64) = .empty;
                defer times.deinit(gpa);
                var k: u32 = 0;
                while (k < count) : (k += 1) {
                    const t0 = nowNs();
                    if (k % 20 == 19) a.key(c.XKB_KEY_Return, "", .{}) else a.key(c.XKB_KEY_a, "a", .{});
                    a.frame(@floatFromInt(w), @floatFromInt(h), scale);
                    c.glFinish();
                    try times.append(gpa, @as(f64, @floatFromInt(nowNs() - t0)) / 1e6);
                }
                std.mem.sort(f64, times.items, {}, std.sort.asc(f64));
                const n = times.items.len;
                std.debug.print("benchtype: {d} blocks, {d} keys: median {d:.2} ms, p95 {d:.2} ms, max {d:.2} ms\n", .{ a.d.blocks.items.len, n, times.items[n / 2], times.items[n * 95 / 100], times.items[n - 1] });
            } else if (std.mem.eql(u8, cmd, "gen") and nn >= 2) {
                // gen BLOCKS STROKES: a big note, for benchmarks
                const blocks: u32 = @intFromFloat(nums[0]);
                const strokes: u32 = @intFromFloat(nums[1]);
                var buf: std.ArrayList(u8) = .empty;
                defer buf.deinit(gpa);
                var k: u32 = 0;
                while (k < blocks) : (k += 1) {
                    try buf.print(gpa, "Paragraph {d}: the quick brown fox jumps over the lazy dog, then writes notes about café prices, ünïcode and emoji 🦊 for a while longer.\n", .{k});
                }
                a.paste(buf.items, false);
                k = 0;
                while (k < strokes) : (k += 1) {
                    const y = 80 + @as(f32, @floatFromInt(k % 400)) * 1.5;
                    const x = 420 + @as(f32, @floatFromInt((k * 37) % 300));
                    a.setTool(.pen);
                    a.scrollBy(0, if (k % 400 == 0) 900 else 0, false);
                    a.penDown(.pen, x, y, 0.5);
                    var j: u32 = 0;
                    while (j < 40) : (j += 1) a.penMove(x + @as(f32, @floatFromInt(j)) * 2, y + @sin(@as(f32, @floatFromInt(j)) * 0.4) * 8, 0.6);
                    a.penUp();
                    a.frame(@floatFromInt(w), @floatFromInt(h), scale);
                }
                a.setTool(.text);
                a.scrollBy(0, -1e9, false);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "save")) {
                a.saveNow();
            } else if (std.mem.eql(u8, cmd, "shot")) {
                settle(a, w, h, scale);
                var spins: u32 = 0;
                while (a.imgs.busy() and spins < 400) : (spins += 1) {
                    _ = c.usleep(5000);
                    _ = a.tick(sys.nowMs());
                    settle(a, w, h, scale);
                }
                try writePng(gpa, &off, rest);
            } else if (std.mem.eql(u8, cmd, "expect")) {
                // expect <block> <text>: stop with an error when the block's text differs
                var it = std.mem.splitScalar(u8, rest, ' ');
                const bi = std.fmt.parseInt(usize, it.next() orelse "0", 10) catch 0;
                // \n and \t stand for a newline and a tab
                var wb: std.ArrayList(u8) = .empty;
                defer wb.deinit(gpa);
                const exp_raw = it.rest();
                var k: usize = 0;
                while (k < exp_raw.len) : (k += 1) {
                    if (exp_raw[k] == '\\' and k + 1 < exp_raw.len and (exp_raw[k + 1] == 'n' or exp_raw[k + 1] == 't')) {
                        try wb.append(gpa, if (exp_raw[k + 1] == 'n') '\n' else '\t');
                        k += 1;
                    } else try wb.append(gpa, exp_raw[k]);
                }
                const want = wb.items;
                const got = if (bi < a.d.blocks.items.len) a.d.blocks.items[bi].text.items else "<none>";
                if (!std.mem.eql(u8, got, want)) {
                    std.log.err("script line {d}: block {d} is \"{s}\", expected \"{s}\"", .{ ln_no, bi, got, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "hold")) {
                // hold shift|ctrl|alt|none: modifier keys held from now on
                a.held = .{ .shift = std.mem.indexOf(u8, rest, "shift") != null, .ctrl = std.mem.indexOf(u8, rest, "ctrl") != null, .alt = std.mem.indexOf(u8, rest, "alt") != null };
            } else if (std.mem.eql(u8, cmd, "expectcalc") and nn >= 2) {
                // expectcalc <block> <value>: the block's inline answer
                settle(a, w, h, scale);
                const bi: usize = @intFromFloat(nums[0]);
                const res = if (bi < a.d.blocks.items.len) a.page.calcs.get(a.d.blocks.items[bi].id) else null;
                const got = if (res) |rv| rv.value else std.math.nan(f64);
                if (!(@abs(got - nums[1]) < 1e-3)) {
                    std.log.err("script line {d}: block {d} calculates {d}, expected {d}", .{ ln_no, bi, got, nums[1] });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "dragdg") or std.mem.eql(u8, cmd, "clickdg")) {
                var it = std.mem.tokenizeScalar(u8, rest, ' ');
                const bi = std.fmt.parseInt(u32, it.next() orelse "0", 10) catch 0;
                const id = it.next() orelse "";
                const ddx = std.fmt.parseFloat(f32, it.next() orelse "0") catch 0;
                const ddy = std.fmt.parseFloat(f32, it.next() orelse "0") catch 0;
                settle(a, w, h, scale);
                const p = a.diagramNodePub(bi, id) orelse fail(ln_no, "no diagram node", rest);
                a.clicked.time = 0;
                a.pointerMove(p[0], p[1]);
                a.button(.left, true, a.held);
                if (cmd[0] == 'd') {
                    const pts = [_]f32{ p[0], p[1], p[0] + ddx / 2, p[1] + ddy / 2, p[0] + ddx, p[1] + ddy };
                    walk(a, &pts, false);
                }
                a.button(.left, false, a.held);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "clickfmt") and nn >= 1) {
                settle(a, w, h, scale);
                const p = a.fmtItemPub(@intFromFloat(nums[0])) orelse fail(ln_no, "no format bar", rest);
                a.clicked.time = 0;
                a.pointerMove(p[0], p[1]);
                a.button(.left, true, .{});
                a.button(.left, false, .{});
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "expecttablet") and nn >= 2) {
                if (a.tablet != (nums[0] != 0) or a.sidebar != (nums[1] != 0)) fail(ln_no, "tablet / sidebar state", rest);
            } else if (std.mem.eql(u8, cmd, "sleepms") and nn >= 1) {
                _ = c.usleep(@intFromFloat(nums[0] * 1000));
                _ = a.tick(sys.nowMs());
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "printmem")) {
                settle(a, w, h, scale);
                if (std.mem.indexOf(u8, rest, "trim") != null) _ = malloc_trim(0);
                const st_data = sys.readFile(gpa, "/proc/self/status", 1 << 16) catch "";
                defer if (st_data.len > 0) gpa.free(st_data);
                var it = std.mem.splitScalar(u8, st_data, '\n');
                while (it.next()) |l| if (std.mem.startsWith(u8, l, "VmRSS") or std.mem.startsWith(u8, l, "RssAnon") or std.mem.startsWith(u8, l, "RssFile") or std.mem.startsWith(u8, l, "VmHWM")) std.debug.print("{s} {s}\n", .{ rest, l });
            } else if (std.mem.eql(u8, cmd, "importpdf")) {
                a.importFile(rest);
                var spins: u32 = 0;
                while (spins < 400) : (spins += 1) {
                    settle(a, w, h, scale);
                    _ = a.tick(sys.nowMs());
                    if (!a.imgs.busy()) break;
                    _ = c.usleep(5000);
                }
                settle(a, w, h, scale);
                _ = a.tick(sys.nowMs());
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "htrcheck")) {
                var it = std.mem.tokenizeScalar(u8, rest, ' ');
                const mp = it.next() orelse "";
                const rawp = it.next() orelse "";
                const outp = it.next() orelse "";
                const m = try htr.Model.load(gpa, mp);
                defer m.deinit();
                const txt = try sys.readFile(gpa, rawp, 1 << 24);
                defer gpa.free(txt);
                var pts: std.ArrayList(htr.Pt) = .empty;
                defer pts.deinit(gpa);
                var tbase: ?f64 = null;
                var rl = std.mem.tokenizeScalar(u8, txt, '\n');
                while (rl.next()) |ln| {
                    var f = std.mem.tokenizeScalar(u8, ln, ' ');
                    const px = try std.fmt.parseFloat(f64, f.next().?);
                    const py = try std.fmt.parseFloat(f64, f.next().?);
                    const pt = try std.fmt.parseFloat(f64, f.next().?);
                    const ps = try std.fmt.parseFloat(f64, f.next().?);
                    try pts.append(gpa, .{ .x = @floatCast(px), .y = @floatCast(py), .t = @floatCast(pt - (tbase orelse blk: {
                        tbase = pt;
                        break :blk pt;
                    })), .s = @intFromFloat(ps) });
                }
                const feats = try htr.features(gpa, pts.items);
                defer gpa.free(feats);
                const t0 = sys.nowNs();
                const lg = try m.logits(gpa, feats);
                const ns = sys.nowNs() - t0;
                defer gpa.free(lg);
                const word = try m.decode(gpa, lg);
                defer gpa.free(word);
                var ob: std.ArrayList(u8) = .empty;
                defer ob.deinit(gpa);
                for (0..feats.len) |t| {
                    const row = lg[t * m.out .. (t + 1) * m.out];
                    var mx: f32 = row[0];
                    for (row) |v| mx = @max(mx, v);
                    var se: f32 = 0;
                    for (row) |v| se += @exp(v - mx);
                    for (row) |v| try ob.print(gpa, "{e} ", .{v - mx - @log(se)});
                    try ob.append(gpa, '\n');
                }
                try sys.writeAtomic(outp, ob.items);
                std.debug.print("{s} T={d} {d:.2} ms\n", .{ word, feats.len, @as(f64, @floatFromInt(ns)) / 1e6 });
            } else if (std.mem.eql(u8, cmd, "rawink")) {
                var vals: std.ArrayList(f32) = .empty;
                defer vals.deinit(gpa);
                var it = std.mem.tokenizeScalar(u8, rest, ' ');
                while (it.next()) |tk| try vals.append(gpa, try std.fmt.parseFloat(f32, tk));
                a.addRawStrokePub(vals.items);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "rightclick") and nn >= 2) {
                a.pointerMove(nums[0], nums[1]);
                a.button(.right, true, a.held);
                a.button(.right, false, a.held);
                settle(a, w, h, scale);
            } else if (std.mem.eql(u8, cmd, "writefile")) {
                const wsp = std.mem.indexOfScalar(u8, rest, ' ') orelse fail(ln_no, "writefile NAME TEXT", rest);
                var pb: [1024]u8 = undefined;
                const p = std.fmt.bufPrint(&pb, "{s}/{s}", .{ sys.getenv("LEKHA_DIR") orelse ".", rest[0..wsp] }) catch fail(ln_no, "path", rest);
                sys.writeAtomic(p, rest[wsp + 1 ..]) catch fail(ln_no, "cannot write", p);
            } else if (std.mem.eql(u8, cmd, "indexink")) {
                a.indexInkPub();
            } else if (std.mem.eql(u8, cmd, "expectsearch") and nn >= 1) {
                var it2 = std.mem.splitScalar(u8, rest, ' ');
                const want: usize = std.fmt.parseInt(usize, it2.next() orelse "0", 10) catch 0;
                const q = it2.rest();
                var got: usize = 0;
                for (a.st.notes.items) |*mm2| if (store.Store.matches(mm2, q)) {
                    got += 1;
                };
                if (got != want) fail(ln_no, "search hits differ", rest);
            } else if (std.mem.eql(u8, cmd, "pinch") and nn >= 1) {
                a.pinchBegin();
                a.pinchZoom(std.fmt.parseFloat(f32, rest) catch 1);
            } else if (std.mem.eql(u8, cmd, "touch")) {
                // touch down|move ID X Y, touch up ID, touch hold (half a second goes by)
                var it = std.mem.tokenizeScalar(u8, rest, ' ');
                const what = it.next() orelse "";
                const id = std.fmt.parseInt(i32, it.next() orelse "0", 10) catch 0;
                const tx = std.fmt.parseFloat(f32, it.next() orelse "0") catch 0;
                const ty = std.fmt.parseFloat(f32, it.next() orelse "0") catch 0;
                if (std.mem.eql(u8, what, "down")) a.touchDown(id, tx, ty) else if (std.mem.eql(u8, what, "move")) a.touchMove(id, tx, ty) else if (std.mem.eql(u8, what, "up")) a.touchUp(id) else if (std.mem.eql(u8, what, "hold")) {
                    a.touch.since -= 600;
                    a.touchTick();
                } else fail(ln_no, "unknown touch", rest);
            } else if (std.mem.eql(u8, cmd, "expectzoom") and nn >= 1) {
                const want = std.fmt.parseFloat(f32, rest) catch 1;
                if (@abs(a.zoom - want) > 0.01) fail(ln_no, "zoom differs", rest);
            } else if (std.mem.eql(u8, cmd, "expectfile")) {
                const fsp = std.mem.indexOfScalar(u8, rest, '|') orelse std.mem.indexOfScalar(u8, rest, ' ') orelse fail(ln_no, "expectfile NAME TEXT", rest);
                var pb: [1024]u8 = undefined;
                const p = std.fmt.bufPrint(&pb, "{s}/{s}", .{ sys.getenv("LEKHA_DIR") orelse ".", rest[0..fsp] }) catch fail(ln_no, "path", rest);
                const body = sys.readFile(gpa, p, 64 << 20) catch fail(ln_no, "cannot read", p);
                defer gpa.free(body);
                const needle = rest[fsp + 1 ..];
                if (needle.len == 0) {
                    if (body.len == 0) fail(ln_no, "empty file", p);
                } else if (std.mem.count(u8, body, needle) == 0) fail(ln_no, "file lacks", needle);
            } else if (std.mem.eql(u8, cmd, "exportpdf")) {
                a.exportPdf();
            } else if (std.mem.eql(u8, cmd, "expectorder")) {
                var it2 = std.mem.tokenizeScalar(u8, rest, ' ');
                var k: usize = 0;
                while (it2.next()) |want| : (k += 1) {
                    if (k >= a.visible.items.len) fail(ln_no, "list too short for", want);
                    const ni = a.visible.items[k];
                    const got = if (a.note != null and a.note.? == ni) a.d.title() else a.st.notes.items[ni].title;
                    if (!std.mem.eql(u8, want, "-") and !std.mem.eql(u8, got, want)) fail(ln_no, "list has", got);
                }
            } else if (std.mem.eql(u8, cmd, "expectmaths") and nn >= 2) {
                const bi: usize = @intFromFloat(nums[0]);
                const want: usize = @intFromFloat(nums[1]);
                if (bi >= a.d.blocks.items.len) fail(ln_no, "no block", rest);
                const got = a.page.lay(&a.d.blocks.items[bi]).maths.items.len;
                if (got != want) fail(ln_no, "inline maths differ", rest);
            } else if (std.mem.eql(u8, cmd, "expectselsize") and nn >= 2) {
                const b = a.inkSelBoxPub() orelse fail(ln_no, "nothing chosen", rest);
                if (@abs(b.w - nums[0]) > 6 or @abs(b.h - nums[1]) > 6) {
                    std.log.err("script line {d}: chosen ink is {d:.0}x{d:.0}", .{ ln_no, b.w, b.h });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expecthidden") and nn >= 2) {
                const bi: u32 = @intFromFloat(nums[0]);
                const want = nums[1] != 0;
                if (a.page.isHidden(bi) != want) fail(ln_no, "hidden differs", rest);
            } else if (std.mem.eql(u8, cmd, "expectchip")) {
                if (std.mem.indexOf(u8, a.chipTextPub(), rest) == null) {
                    std.log.err("script line {d}: chip says '{s}'", .{ ln_no, a.chipTextPub() });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "loadkeys")) {
                a.loadKeys();
            } else if (std.mem.eql(u8, cmd, "expectctx") and nn >= 1) {
                const got: usize = if (a.ctx) |m| m.n else 0;
                if (got != @as(usize, @intFromFloat(nums[0]))) fail(ln_no, "context menu rows differ", rest);
            } else if (std.mem.eql(u8, cmd, "printblocks")) {
                for (a.d.blocks.items, 0..) |b, bi| std.debug.print("{d}: {s}\n", .{ bi, b.text.items });
                std.debug.print("toast: {s} strokes {d}\n", .{ a.toastText(), a.d.strokes.items.len });
            } else if (std.mem.eql(u8, cmd, "expectquit")) {
                if (!a.quit) fail(ln_no, "still running", rest);
            } else if (std.mem.eql(u8, cmd, "expectnotes") and nn >= 1) {
                if (a.st.notes.items.len != @as(usize, @intFromFloat(nums[0]))) fail(ln_no, "note count differs", rest);
            } else if (std.mem.eql(u8, cmd, "expectlisted") and nn >= 1) {
                // how many notes the list shows (the folder and the search applied)
                if (a.visible.items.len != @as(usize, @intFromFloat(nums[0]))) fail(ln_no, "listed notes differ", rest);
            } else if (std.mem.eql(u8, cmd, "expecttoast")) {
                if (std.mem.indexOf(u8, a.toastText(), rest) == null) fail(ln_no, "toast says", a.toastText());
            } else if (std.mem.eql(u8, cmd, "expecthas")) {
                var it = std.mem.splitScalar(u8, rest, ' ');
                const bi = std.fmt.parseInt(usize, it.next() orelse "0", 10) catch 0;
                const want = it.rest();
                const got = if (bi < a.d.blocks.items.len) a.d.blocks.items[bi].text.items else "";
                if (std.mem.indexOf(u8, got, want) == null) fail(ln_no, "block lacks", want);
            } else if (std.mem.eql(u8, cmd, "expectside")) {
                const got: []const u8 = if (a.side) |s| s.d.title() else "-";
                if (!std.mem.eql(u8, got, rest)) fail(ln_no, "side pane shows", got);
            } else if (std.mem.eql(u8, cmd, "expectpins") and nn >= 1) {
                // expectpins N: the graph holds N pinned notes
                const got: usize = if (a.gv) |g| g.pins.count() else 0;
                if (got != @as(usize, @intFromFloat(nums[0]))) {
                    std.log.err("script line {d}: {d} pins", .{ ln_no, got });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectfold")) {
                // expectfold <block> <0|1>: whether the chart's data is folded away
                var it = std.mem.splitScalar(u8, rest, ' ');
                const bi = std.fmt.parseInt(usize, it.next() orelse "0", 10) catch 0;
                const want = std.mem.eql(u8, it.rest(), "1");
                settle(a, w, h, scale);
                const got = bi < a.d.blocks.items.len and a.page.lay(&a.d.blocks.items[bi]).fold;
                if (got != want) {
                    std.log.err("script line {d}: block {d} folded {}, expected {}", .{ ln_no, bi, got, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectchart")) {
                // expectchart <block> <type>: the chart type the block draws as
                var it = std.mem.splitScalar(u8, rest, ' ');
                const bi = std.fmt.parseInt(usize, it.next() orelse "0", 10) catch 0;
                const want = it.rest();
                const ch = if (bi < a.d.blocks.items.len) a.page.chartOf(&a.d.blocks.items[bi]) else null;
                const got = if (ch) |x| @tagName(x.kind) else "<no chart>";
                if (!std.mem.eql(u8, got, want)) {
                    std.log.err("script line {d}: block {d} draws as {s}, expected {s}", .{ ln_no, bi, got, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectstart")) {
                var it = std.mem.splitScalar(u8, rest, ' ');
                const bi = std.fmt.parseInt(usize, it.next() orelse "0", 10) catch 0;
                const want = it.rest();
                const got = if (bi < a.d.blocks.items.len) a.d.blocks.items[bi].text.items else "<none>";
                if (!std.mem.startsWith(u8, got, want)) {
                    std.log.err("script line {d}: block {d} is \"{s}\", expected it to start with \"{s}\"", .{ ln_no, bi, got[0..@min(got.len, 80)], want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectkind")) {
                var it = std.mem.splitScalar(u8, rest, ' ');
                const bi = std.fmt.parseInt(usize, it.next() orelse "0", 10) catch 0;
                const want = it.rest();
                const got = if (bi < a.d.blocks.items.len) @tagName(a.d.blocks.items[bi].attrs.kind) else "<none>";
                if (!std.mem.eql(u8, got, want)) {
                    std.log.err("script line {d}: block {d} is {s}, expected {s}", .{ ln_no, bi, got, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectblocks") and nn >= 1) {
                const want: usize = @intFromFloat(nums[0]);
                if (a.d.blocks.items.len != want) {
                    std.log.err("script line {d}: {d} blocks, expected {d}", .{ ln_no, a.d.blocks.items.len, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectstrokes") and nn >= 1) {
                const want: usize = @intFromFloat(nums[0]);
                if (a.d.strokes.items.len != want) {
                    std.log.err("script line {d}: {d} strokes, expected {d}", .{ ln_no, a.d.strokes.items.len, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expecttoday") and nn >= 1) {
                // expecttoday B: block B holds today's date (YYYY-MM-DD)
                const bi: usize = @intFromFloat(nums[0]);
                var t: c.time_t = @intCast(@divTrunc(sys.wallMs(), 1000));
                var tm: c.struct_tm = undefined;
                _ = c.localtime_r(&t, &tm);
                var buf: [16]u8 = undefined;
                const n = c.strftime(&buf, buf.len, "%Y-%m-%d", &tm);
                if (bi >= a.d.blocks.items.len or std.mem.indexOf(u8, a.d.blocks.items[bi].text.items, buf[0..n]) == null) {
                    std.log.err("script line {d}: block {d} lacks today's date {s}", .{ ln_no, bi, buf[0..n] });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectinksel") and nn >= 1) {
                const want: usize = @intFromFloat(nums[0]);
                if (a.ink_sel.items.len != want) {
                    std.log.err("script line {d}: {d} strokes chosen, expected {d}", .{ ln_no, a.ink_sel.items.len, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectstraight") and nn >= 2) {
                // expectstraight I 0|1: stroke I is (1) or is not (0) a straight line
                const i: usize = @intFromFloat(nums[0]);
                if (i >= a.d.strokes.items.len) fail(ln_no, "no such stroke", rest);
                const pts = a.d.strokes.items[i].points;
                const p0 = pts[0];
                const p1 = pts[pts.len - 1];
                const len = @max(@sqrt((p1.x - p0.x) * (p1.x - p0.x) + (p1.y - p0.y) * (p1.y - p0.y)), 0.001);
                var dev: f32 = 0;
                for (pts) |q| dev = @max(dev, @abs((q.x - p0.x) * (p1.y - p0.y) - (q.y - p0.y) * (p1.x - p0.x)) / len);
                if ((dev < 0.5) != (nums[1] != 0)) {
                    std.log.err("script line {d}: stroke {d} strays {d:.2} px from straight", .{ ln_no, i, dev });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectbrush") and nn >= 1) {
                // expectbrush I NAME: stroke I was drawn with brush NAME
                const i: usize = @intFromFloat(nums[0]);
                var it = std.mem.tokenizeScalar(u8, rest, ' ');
                _ = it.next();
                const want = it.next() orelse "";
                if (i >= a.d.strokes.items.len or !std.mem.eql(u8, @tagName(a.d.strokes.items[i].tool), want)) {
                    std.log.err("script line {d}: stroke {d} brush is not {s}", .{ ln_no, i, want });
                    std.process.exit(1);
                }
            } else if (std.mem.eql(u8, cmd, "expectaudio") and nn >= 1) {
                const want: usize = @intFromFloat(nums[0]);
                if (a.d.recordings.items.len != want) {
                    std.log.err("script line {d}: {d} recordings, expected {d}", .{ ln_no, a.d.recordings.items.len, want });
                    std.process.exit(1);
                }
                var it = std.mem.tokenizeScalar(u8, rest, ' ');
                _ = it.next();
                if (it.next()) |st| {
                    const playing = a.player != null;
                    if (std.mem.eql(u8, st, "playing") and !playing) fail(ln_no, "audio not playing", rest);
                    if (std.mem.eql(u8, st, "idle") and playing) fail(ln_no, "audio still playing", rest);
                }
            } else if (std.mem.eql(u8, cmd, "expectref") and nn >= 1) {
                // expectref OPEN [PAGE]
                const open: f32 = if (a.ref != null) 1 else 0;
                if (open != nums[0] or (nn > 1 and (a.ref == null or @as(f32, @floatFromInt(a.ref.?.page)) != nums[1]))) fail(ln_no, "reference window differs", rest);
            } else if (std.mem.eql(u8, cmd, "expectblend") and nn >= 1) {
                // expectblend LAYER NAME
                var it = std.mem.tokenizeScalar(u8, rest, ' ');
                _ = it.next();
                if (!std.mem.eql(u8, @tagName(a.d.layerBlend(@intFromFloat(nums[0]))), it.next() orelse "")) fail(ln_no, "layer blend differs", rest);
            } else if (std.mem.eql(u8, cmd, "expectcolor") and nn >= 1) {
                // expectcolor I: stroke I has palette colour index (ink red orange yellow green blue purple)
                const i: usize = @intFromFloat(nums[0]);
                var it = std.mem.tokenizeScalar(u8, rest, ' ');
                _ = it.next();
                const want = it.next() orelse "";
                if (i >= a.d.strokes.items.len or !std.mem.eql(u8, a.d.strokes.items[i].color.name(), want)) {
                    std.log.err("script line {d}: stroke {d} colour is not {s}", .{ ln_no, i, want });
                    std.process.exit(1);
                }
            } else fail(ln_no, "unknown command", cmd);
        }
    }
    settle(a, w, h, scale);
    try writePng(gpa, &off, out);
}

fn nowNs() i64 {
    var ts: c.struct_timespec = undefined;
    _ = c.clock_gettime(c.CLOCK_MONOTONIC, &ts);
    return @as(i64, ts.tv_sec) * 1_000_000_000 + ts.tv_nsec;
}

fn fail(ln: u32, what: []const u8, arg: []const u8) noreturn {
    std.log.err("script line {d}: {s} {s}", .{ ln, what, arg });
    std.process.exit(2);
}

/// Walks the pointer (or pen) along a polyline in small steps, like real input events.
fn walk(a: *app.App, pts: []const f32, pen: bool) void {
    const n = pts.len / 2;
    var total: f32 = 0;
    var k: usize = 1;
    while (k < n) : (k += 1) total += std.math.hypot(pts[2 * k] - pts[2 * k - 2], pts[2 * k + 1] - pts[2 * k - 1]);
    var done: f32 = 0;
    k = 1;
    while (k < n) : (k += 1) {
        const x0 = pts[2 * k - 2];
        const y0 = pts[2 * k - 1];
        const x1 = pts[2 * k];
        const y1 = pts[2 * k + 1];
        const len = std.math.hypot(x1 - x0, y1 - y0);
        const steps: u32 = @max(1, @as(u32, @intFromFloat(len / 4)));
        var s: u32 = 1;
        while (s <= steps) : (s += 1) {
            const t = @as(f32, @floatFromInt(s)) / @as(f32, @floatFromInt(steps));
            const x = x0 + (x1 - x0) * t;
            const y = y0 + (y1 - y0) * t;
            if (pen) {
                const f = (done + len * t) / @max(total, 1);
                a.penMove(x, y, 0.3 + 0.6 * @sin(f * std.math.pi));
            } else a.pointerMove(x, y);
        }
        done += len;
    }
}

fn writePng(gpa: std.mem.Allocator, off: *gl.Offscreen, path: []const u8) !void {
    const px = try off.read(gpa);
    defer gpa.free(px);
    var img: c.png_image = std.mem.zeroes(c.png_image);
    img.version = c.PNG_IMAGE_VERSION;
    img.width = @intCast(off.w);
    img.height = @intCast(off.h);
    img.format = c.PNG_FORMAT_RGBA;
    // the window is opaque
    var k: usize = 3;
    while (k < px.len) : (k += 4) px[k] = 255;
    var zbuf: [4096]u8 = undefined;
    const z = try std.fmt.bufPrintSentinel(&zbuf, "{s}", .{path}, 0);
    if (c.png_image_write_to_file(&img, z.ptr, 0, px.ptr, 0, null) == 0) return error.PngWrite;
}

test {
    _ = @import("xopp.zig");
    _ = @import("epub.zig");
    _ = @import("fuzz_test.zig");
    _ = @import("audio.zig");
    _ = @import("math.zig");
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(app.App);
    std.testing.refAllDecls(page.Page);
}
