//! Chart blocks: a block of plain data that draws itself as a chart, live as you type.
//!
//! The data is text, so it stays editable, searchable and diffable:
//!
//!     line Weight (kg)          optional first line: chart type, then a title
//!     2026-11-01  82.4          rows: a label, then numbers
//!     2026-11-08  81.9
//!
//! Cells may be separated by tabs, commas, "|" (Markdown tables), ":" or spaces. A first row of
//! names makes a header (one series per column). "3/10" is progress toward a total, "40%" a
//! share. With no type the chart picks one from the shape of the data, and clicking the type
//! chip cycles through the ones that fit. "calendar notes", "bar tags" and "progress tasks" draw
//! the notebook itself: days you wrote, your tags, this note's checklist.
const std = @import("std");
const gl = @import("gl.zig");
const font = @import("font.zig");
const theme = @import("theme.zig");
const sys = @import("sys.zig");
const diagram = @import("diagram.zig");
const math = @import("math.zig");

const Color = theme.Color;

pub const Type = enum {
    auto,
    bar,
    hbar,
    stack,
    line,
    area,
    scatter,
    pie,
    donut,
    hist,
    heat,
    progress,
    calendar,
    spark,
    radar,
    funnel,
    waterfall,
    flow,
    tree,
    mind,
    seq,
    sankey,
    timeline,
    gantt,
    class,
    er,
    state,
    math,

    pub fn label(t: Type) []const u8 {
        return switch (t) {
            .auto => "Auto",
            .bar => "Bars",
            .hbar => "Rows",
            .stack => "Stacked",
            .line => "Line",
            .area => "Area",
            .scatter => "Scatter",
            .pie => "Pie",
            .donut => "Donut",
            .hist => "Histogram",
            .heat => "Heatmap",
            .progress => "Progress",
            .calendar => "Calendar",
            .spark => "Sparkline",
            .radar => "Radar",
            .funnel => "Funnel",
            .waterfall => "Waterfall",
            .flow => "Flowchart",
            .tree => "Tree",
            .mind => "Mind map",
            .seq => "Sequence",
            .sankey => "Sankey",
            .timeline => "Timeline",
            .gantt => "Gantt",
            .class => "Classes",
            .er => "Entities",
            .state => "States",
            .math => "Maths",
        };
    }

    /// The diagram kind a type draws as (null: a data chart).
    pub fn diagramKind(t: Type) ?diagram.Kind {
        return switch (t) {
            .flow => .flow,
            .tree => .tree,
            .mind => .mind,
            .seq => .seq,
            .sankey => .sankey,
            .timeline => .timeline,
            .gantt => .gantt,
            .class => .class,
            .er => .er,
            .state => .state,
            else => null,
        };
    }

    pub fn ofDiagram(k: diagram.Kind) Type {
        return switch (k) {
            .flow => .flow,
            .tree => .tree,
            .mind => .mind,
            .seq => .seq,
            .sankey => .sankey,
            .timeline => .timeline,
            .gantt => .gantt,
            .class => .class,
            .er => .er,
            .state => .state,
        };
    }
};

const aliases = [_]struct { word: []const u8, t: Type }{
    .{ .word = "bar", .t = .bar },           .{ .word = "bars", .t = .bar },           .{ .word = "column", .t = .bar },
    .{ .word = "hbar", .t = .hbar },         .{ .word = "rows", .t = .hbar },          .{ .word = "stack", .t = .stack },
    .{ .word = "stacked", .t = .stack },     .{ .word = "line", .t = .line },          .{ .word = "area", .t = .area },
    .{ .word = "scatter", .t = .scatter },   .{ .word = "xy", .t = .scatter },         .{ .word = "pie", .t = .pie },
    .{ .word = "donut", .t = .donut },       .{ .word = "ring", .t = .donut },         .{ .word = "hist", .t = .hist },
    .{ .word = "histogram", .t = .hist },    .{ .word = "heat", .t = .heat },          .{ .word = "heatmap", .t = .heat },
    .{ .word = "matrix", .t = .heat },       .{ .word = "progress", .t = .progress },  .{ .word = "goals", .t = .progress },
    .{ .word = "calendar", .t = .calendar }, .{ .word = "spark", .t = .spark },        .{ .word = "sparkline", .t = .spark },
    .{ .word = "chart", .t = .auto },        .{ .word = "auto", .t = .auto },          .{ .word = "radar", .t = .radar },
    .{ .word = "spider", .t = .radar },      .{ .word = "funnel", .t = .funnel },      .{ .word = "waterfall", .t = .waterfall },
    .{ .word = "bridge", .t = .waterfall },  .{ .word = "flow", .t = .flow },          .{ .word = "flowchart", .t = .flow },
    .{ .word = "graph", .t = .flow },        .{ .word = "diagram", .t = .flow },       .{ .word = "tree", .t = .tree },
    .{ .word = "org", .t = .tree },          .{ .word = "mind", .t = .mind },          .{ .word = "mindmap", .t = .mind },
    .{ .word = "seq", .t = .seq },           .{ .word = "sequence", .t = .seq },       .{ .word = "sequencediagram", .t = .seq },
    .{ .word = "sankey", .t = .sankey },     .{ .word = "sankey-beta", .t = .sankey }, .{ .word = "timeline", .t = .timeline },
    .{ .word = "gantt", .t = .gantt },        .{ .word = "class", .t = .class },        .{ .word = "classdiagram", .t = .class },
    .{ .word = "er", .t = .er },              .{ .word = "erdiagram", .t = .er },       .{ .word = "entities", .t = .er },
    .{ .word = "state", .t = .state },        .{ .word = "statediagram", .t = .state }, .{ .word = "statediagram-v2", .t = .state },
    .{ .word = "math", .t = .math },          .{ .word = "maths", .t = .math },         .{ .word = "latex", .t = .math },
    .{ .word = "tex", .t = .math },           .{ .word = "katex", .t = .math },         .{ .word = "equation", .t = .math },
};

/// The type a first-line word names ("gantt", "mindmap", "graph"…), case ignored.
pub fn typeOfWord(w: []const u8) ?Type {
    for (aliases) |a| if (std.ascii.eqlIgnoreCase(a.word, w)) return a.t;
    return null;
}

/// The word written for a type in the spec line.
pub fn word(t: Type) []const u8 {
    return switch (t) {
        .auto => "chart",
        else => @tagName(t),
    };
}

pub const Source = enum { none, notes, tags, tasks };

/// What the notebook-wide sources read from; the app refreshes it after saves.
pub const Vault = struct {
    gen: u32 = 0,
    /// (day since 1970-01-01, notes edited that day), sorted by day
    days: []const [2]i32 = &.{},
    tags: []const Tag = &.{},
    pub const Tag = struct { name: []const u8, count: u32 };
};

pub const Ctx = struct {
    vault: ?*const Vault = null,
    /// for exact text widths when laying out diagrams
    fonts: ?*font.Fonts = null,
    open_tasks: u32 = 0,
    done_tasks: u32 = 0,
};

pub const Chart = struct {
    arena: std.heap.ArenaAllocator,
    key: u64 = 0,
    spec: Type = .auto,
    kind: Type = .auto,
    source: Source = .none,
    /// bytes of the type word at the start of the text (0 when there is none)
    spec_len: u32 = 0,
    title: []const u8 = "",
    labels: []const []const u8 = &.{},
    names: []const []const u8 = &.{},
    /// rows * cols, NaN where a cell is missing
    vals: []f64 = &.{},
    totals: []f64 = &.{},
    days: []i32 = &.{},
    rows: usize = 0,
    cols: usize = 0,
    percent: bool = false,
    has_labels: bool = false,
    /// a diagram instead of a data chart (see diagram.zig)
    dg: ?diagram.Diagram = null,
    /// typeset maths instead of a chart (see math.zig)
    fx: ?math.Formula = null,
    fx_src: []const u8 = "",

    pub fn init(gpa: std.mem.Allocator) Chart {
        return .{ .arena = std.heap.ArenaAllocator.init(gpa) };
    }
    pub fn deinit(ch: *Chart) void {
        ch.arena.deinit();
    }

    pub fn v(ch: *const Chart, row: usize, col: usize) f64 {
        return ch.vals[row * ch.cols + col];
    }

    /// Re-reads `text` (cheap; called only when the block or the vault changed).
    pub fn parse(ch: *Chart, text: []const u8, ctx: Ctx) void {
        _ = ch.arena.reset(.retain_capacity);
        const key = ch.key;
        const keep_arena = ch.arena;
        ch.* = .{ .arena = keep_arena, .key = key };
        ch.parseInner(text, ctx) catch {
            ch.rows = 0;
            ch.cols = 0;
        };
        ch.kind = if (ch.dg) |dg| Type.ofDiagram(dg.kind) else if (ch.spec == .auto) ch.autoType() else ch.spec;
    }

    fn parseInner(ch: *Chart, text: []const u8, ctx: Ctx) !void {
        const al = ch.arena.allocator();
        var lines = std.mem.splitScalar(u8, text, '\n');
        // spec line
        var first = true;
        var rows: std.ArrayList([]const u8) = .empty;
        var labels: std.ArrayList([]const u8) = .empty;
        var vals: std.ArrayList(f64) = .empty;
        var totals: std.ArrayList(f64) = .empty;
        var any_total = false;
        var counts: std.ArrayList(u8) = .empty;
        var header: ?[]const []const u8 = null;
        var pct_all = true;
        var nums_seen: usize = 0;
        var cols: usize = 0;
        _ = &rows;
        while (lines.next()) |raw| {
            const ln = std.mem.trim(u8, raw, " \t\r");
            if (first) {
                first = false;
                var w = std.mem.tokenizeAny(u8, ln, " \t");
                if (w.next()) |w0| {
                    var low: [16]u8 = undefined;
                    if (w0.len <= low.len) {
                        for (w0, 0..) |c, k| low[k] = std.ascii.toLower(c);
                        for (aliases) |al_| if (std.mem.eql(u8, al_.word, low[0..w0.len])) {
                            ch.spec = al_.t;
                            ch.spec_len = @intCast(@intFromPtr(w0.ptr) - @intFromPtr(text.ptr) + w0.len);
                            var rest = std.mem.trim(u8, ln[@intFromPtr(w0.ptr) - @intFromPtr(ln.ptr) + w0.len ..], " \t");
                            const srcs = [_]struct { w: []const u8, s: Source }{ .{ .w = "notes", .s = .notes }, .{ .w = "tags", .s = .tags }, .{ .w = "tasks", .s = .tasks } };
                            for (srcs) |sr| if (rest.len >= sr.w.len and std.ascii.eqlIgnoreCase(rest[0..sr.w.len], sr.w) and (rest.len == sr.w.len or rest[sr.w.len] == ' ')) {
                                ch.source = sr.s;
                                rest = std.mem.trim(u8, rest[sr.w.len..], " \t");
                            };
                            ch.title = rest;
                            break;
                        };
                    }
                }
                if (ch.spec_len > 0 and ch.spec == .math) {
                    const nl = std.mem.indexOfScalar(u8, text, '\n');
                    const tail = std.mem.trim(u8, ln[@min(ln.len, ch.spec_len - (@intFromPtr(ln.ptr) - @intFromPtr(text.ptr)))..], " \t");
                    const body = if (nl) |k| text[k + 1 ..] else "";
                    const src = if (tail.len > 0) try std.fmt.allocPrint(al, "{s}\n{s}", .{ tail, body }) else body;
                    ch.title = "";
                    ch.fx_src = src;
                    if (ctx.fonts) |fo| ch.fx = math.layout(al, fo, src, true) catch null;
                    return;
                }
                if (ch.spec_len > 0) {
                    if (ch.spec.diagramKind()) |dk| {
                        const nl = std.mem.indexOfScalar(u8, text, '\n');
                        const body = if (nl) |k| text[k + 1 ..] else "";
                        ch.dg = try diagram.build(al, dk, ch.title, body, ctx.fonts);
                        ch.title = ch.dg.?.title;
                        return;
                    }
                    continue;
                }
                // no type word: lines of arrows draw as a flowchart
                if (diagram.detect(text)) {
                    ch.dg = try diagram.build(al, null, "", text, ctx.fonts);
                    ch.title = ch.dg.?.title;
                    return;
                }
            }
            if (ln.len == 0 or std.mem.startsWith(u8, ln, "//")) continue;
            if (isRule(ln)) continue;
            var cells_buf: [24][]const u8 = undefined;
            const cells = splitCells(ln, &cells_buf);
            if (cells.len == 0) continue;
            // label: the first cell when it is not a number
            var label: []const u8 = "";
            var start: usize = 0;
            if (parseNum(cells[0]) == null) {
                label = cells[0];
                start = 1;
            }
            var nums: [16]Num = undefined;
            var n: usize = 0;
            var all_text = true;
            for (cells[start..]) |cell| {
                if (n == nums.len) break;
                if (parseNum(cell)) |x| {
                    nums[n] = x;
                    all_text = false;
                } else nums[n] = .{ .v = std.math.nan(f64) };
                n += 1;
            }
            // a first row of names is a header
            if (labels.items.len == 0 and header == null and all_text and n > 0) {
                const hdr = try al.alloc([]const u8, n);
                for (cells[start..][0..n], 0..) |cell, k| hdr[k] = cell;
                header = hdr;
                continue;
            }
            if (n == 0 and label.len == 0) continue;
            if (labels.items.len >= 2000) break;
            try labels.append(al, label);
            try counts.append(al, @intCast(n));
            cols = @max(cols, n);
            for (nums[0..n]) |x| {
                try vals.append(al, x.v);
                if (!std.math.isNan(x.v)) {
                    nums_seen += 1;
                    if (!x.pct) pct_all = false;
                }
            }
            try totals.append(al, nums[0].total orelse std.math.nan(f64));
            if (n > 0 and nums[0].total != null) any_total = true;
        }

        // sources replace the written data
        switch (ch.source) {
            .none => {},
            .notes => {
                labels.clearRetainingCapacity();
                vals.clearRetainingCapacity();
                counts.clearRetainingCapacity();
                totals.clearRetainingCapacity();
                header = null;
                cols = 1;
                any_total = false;
                if (ctx.vault) |vt| for (vt.days) |dc| {
                    var b: [16]u8 = undefined;
                    try labels.append(al, try al.dupe(u8, dayString(&b, dc[0])));
                    try vals.append(al, @floatFromInt(dc[1]));
                    try counts.append(al, 1);
                    try totals.append(al, std.math.nan(f64));
                };
                if (ch.title.len == 0) ch.title = "Notes written";
            },
            .tags => {
                labels.clearRetainingCapacity();
                vals.clearRetainingCapacity();
                counts.clearRetainingCapacity();
                totals.clearRetainingCapacity();
                header = null;
                cols = 1;
                any_total = false;
                if (ctx.vault) |vt| for (vt.tags[0..@min(vt.tags.len, 24)]) |tg| {
                    try labels.append(al, try al.dupe(u8, tg.name));
                    try vals.append(al, @floatFromInt(tg.count));
                    try counts.append(al, 1);
                    try totals.append(al, std.math.nan(f64));
                };
                if (ch.title.len == 0) ch.title = "Tags";
            },
            .tasks => {
                labels.clearRetainingCapacity();
                vals.clearRetainingCapacity();
                counts.clearRetainingCapacity();
                totals.clearRetainingCapacity();
                header = null;
                cols = 1;
                const done: f64 = @floatFromInt(ctx.done_tasks);
                const all: f64 = @floatFromInt(ctx.done_tasks + ctx.open_tasks);
                if (ch.spec == .pie or ch.spec == .donut or ch.spec == .bar or ch.spec == .hbar) {
                    try labels.appendSlice(al, &.{ "Done", "Open" });
                    try vals.appendSlice(al, &.{ done, all - done });
                    try counts.appendSlice(al, &.{ 1, 1 });
                    try totals.appendSlice(al, &.{ std.math.nan(f64), std.math.nan(f64) });
                    any_total = false;
                } else {
                    try labels.append(al, "Checklist");
                    try vals.append(al, done);
                    try counts.append(al, 1);
                    try totals.append(al, all);
                    any_total = true;
                }
                if (ch.title.len == 0) ch.title = "Tasks";
            },
        }

        // into a dense rows x cols table
        const nrows = labels.items.len;
        cols = @max(cols, 1);
        const dense = try al.alloc(f64, nrows * cols);
        @memset(dense, std.math.nan(f64));
        var at: usize = 0;
        for (0..nrows) |r| {
            const n = counts.items[r];
            for (0..n) |k| dense[r * cols + k] = vals.items[at + k];
            at += n;
        }
        ch.rows = nrows;
        ch.cols = cols;
        ch.vals = dense;
        ch.labels = labels.items;
        ch.totals = if (any_total) totals.items else &.{};
        ch.percent = pct_all and nums_seen > 0;
        for (labels.items) |l| if (l.len > 0) {
            ch.has_labels = true;
        };
        // series names: the header, minus a name over the label column
        if (header) |h| {
            const names = try al.alloc([]const u8, cols);
            const off: usize = if (h.len > cols) h.len - cols else 0;
            for (0..cols) |k| names[k] = if (off + k < h.len) h[off + k] else "";
            ch.names = names;
        }
        // dates
        if (nrows > 0) {
            const days = try al.alloc(i32, nrows);
            var ok = true;
            for (labels.items, 0..) |l, r| {
                days[r] = parseDate(l) orelse {
                    ok = false;
                    break;
                };
            }
            if (ok) ch.days = days;
        }
    }

    fn maxLabel(ch: *const Chart) usize {
        var m: usize = 0;
        for (ch.labels) |l| m = @max(m, l.len);
        return m;
    }

    fn sum0(ch: *const Chart) f64 {
        var s: f64 = 0;
        for (0..ch.rows) |r| {
            const x = ch.v(r, 0);
            if (!std.math.isNan(x)) s += x;
        }
        return s;
    }

    fn autoType(ch: *const Chart) Type {
        switch (ch.source) {
            .notes => return .calendar,
            .tags => return .hbar,
            .tasks => return .progress,
            .none => {},
        }
        if (ch.rows == 0) return .bar;
        if (ch.totals.len > 0) return .progress;
        if (!ch.has_labels) {
            if (ch.cols >= 2) return .scatter;
            return if (ch.rows >= 16) .hist else .bar;
        }
        if (ch.days.len > 0) return .line;
        if (ch.cols == 1) {
            const s = ch.sum0();
            if (ch.percent and s > 95 and s < 105) return .pie;
            if (ch.rows >= 5 and allYears(ch.labels)) return .line;
            if (ch.rows > 12 or ch.maxLabel() > 14) return .hbar;
            return .bar;
        }
        return if (ch.rows > 12) .line else .bar;
    }

    /// Types that make sense for this data, in the order the chip cycles through them.
    pub fn options(ch: *const Chart, out: *[16]Type) []Type {
        var n: usize = 0;
        const add = struct {
            fn f(o: *[16]Type, k: *usize, t: Type) void {
                for (o[0..k.*]) |x| if (x == t) return;
                o[k.*] = t;
                k.* += 1;
            }
        }.f;
        if (ch.dg) |*dg| {
            var kb: [8]diagram.Kind = undefined;
            for (dg.kinds(&kb)) |k| add(out, &n, Type.ofDiagram(k));
            return out[0..n];
        }
        add(out, &n, .auto);
        if (ch.source == .notes) {
            for ([_]Type{ .calendar, .line, .area, .bar, .spark }) |t| add(out, &n, t);
        } else if (ch.totals.len > 0) {
            for ([_]Type{ .progress, .hbar, .bar, .donut }) |t| add(out, &n, t);
        } else if (!ch.has_labels and ch.cols >= 2) {
            for ([_]Type{ .scatter, .line, .bar, .heat }) |t| add(out, &n, t);
        } else if (ch.cols == 1) {
            for ([_]Type{ .bar, .hbar, .line, .area, .pie, .donut, .funnel, .waterfall, .spark, .hist }) |t| add(out, &n, t);
            if (ch.days.len > 0) add(out, &n, .calendar);
            if (ch.rows >= 3 and ch.days.len == 0) add(out, &n, .radar);
        } else {
            for ([_]Type{ .bar, .stack, .line, .area, .heat, .hbar, .scatter }) |t| add(out, &n, t);
            if (ch.rows >= 3) add(out, &n, .radar);
        }
        return out[0..n];
    }

    /// The title row: only when there is a title or a legend to show.
    pub fn headH(ch: *const Chart, s: f32) f32 {
        if (ch.kind == .spark or ch.kind == .math) return 0;
        if (ch.dg != null) return if (ch.title.len > 0) 24 * s else 4 * s;
        if (ch.title.len > 0 or (ch.names.len > 1 and ch.kind != .heat and ch.kind != .scatter)) return 24 * s;
        return 4 * s;
    }

    /// Height of the chart for a content width, in pixels (`s`: pixels per point).
    pub fn mathSize(ch: *const Chart, width: f32, s: f32) f32 {
        const want = 15.5 * s;
        const f = ch.fx orelse return want;
        if (f.w <= 0) return want;
        return @min(want, (width - 8 * s) / f.w * math.ref_px);
    }

    pub fn height(ch: *const Chart, width: f32, s: f32) f32 {
        if (ch.kind == .math) {
            const f = ch.fx orelse return 40 * s;
            const k = ch.mathSize(width, s) / math.ref_px;
            return @max(28 * s, (f.h + f.d) * k + 16 * s);
        }
        const head = ch.headH(s);
        const rows: f32 = @floatFromInt(@min(ch.rows, 80));
        if (ch.dg) |*dg| return head + dg.height(width, s);
        return switch (ch.kind) {
            .spark => 50 * s,
            .hbar => head + @max(rows, 1) * 21 * s + 8 * s,
            .progress => head + @max(rows, 1) * 28 * s + 4 * s,
            .heat => head + 20 * s + @max(rows, 1) * 26 * s + 6 * s,
            .calendar => head + 16 * s + 7 * calCell(width, s) + 10 * s,
            .pie, .donut => head + 190 * s,
            .radar => head + 250 * s,
            .funnel => head + @max(rows, 1) * 30 * s + 6 * s,
            else => head + 200 * s,
        };
    }
};

fn isTotalRow(label: []const u8) bool {
    return std.ascii.eqlIgnoreCase(label, "total") or std.ascii.eqlIgnoreCase(label, "=") or std.ascii.eqlIgnoreCase(label, "net") or std.ascii.eqlIgnoreCase(label, "sum");
}

fn calCell(width: f32, s: f32) f32 {
    return std.math.clamp((width - 30 * s) / 53, 6 * s, 15 * s);
}

fn allYears(labels: []const []const u8) bool {
    for (labels) |l| {
        if (l.len != 4) return false;
        for (l) |c| if (!std.ascii.isDigit(c)) return false;
    }
    return true;
}

fn isRule(ln: []const u8) bool {
    var dash = false;
    for (ln) |c| switch (c) {
        '-' => dash = true,
        '|', ':', ' ', '+', '=' => {},
        else => return false,
    };
    return dash;
}

/// Splits a data line into cells.
fn splitCells(ln: []const u8, out: *[24][]const u8) []const []const u8 {
    var n: usize = 0;
    const push = struct {
        fn f(o: *[24][]const u8, k: *usize, cell: []const u8) void {
            if (k.* == o.len) return;
            o[k.*] = std.mem.trim(u8, cell, " \t");
            k.* += 1;
        }
    }.f;
    if (std.mem.indexOfScalar(u8, ln, '\t') != null) {
        var it = std.mem.splitScalar(u8, ln, '\t');
        while (it.next()) |c| if (std.mem.trim(u8, c, " ").len > 0) push(out, &n, c);
        return out[0..n];
    }
    if (std.mem.indexOfScalar(u8, ln, '|') != null) {
        var it = std.mem.splitScalar(u8, ln, '|');
        while (it.next()) |c| if (std.mem.trim(u8, c, " ").len > 0) push(out, &n, c);
        return out[0..n];
    }
    if (std.mem.indexOfScalar(u8, ln, ':')) |colon| {
        // "label: 1 2 3" (but not a time like 10:30)
        const before_digit = colon > 0 and std.ascii.isDigit(ln[colon - 1]);
        const after_digit = colon + 1 < ln.len and std.ascii.isDigit(ln[colon + 1]);
        if (!(before_digit and after_digit)) {
            push(out, &n, ln[0..colon]);
            var it = std.mem.tokenizeAny(u8, ln[colon + 1 ..], " \t,;");
            while (it.next()) |c| push(out, &n, c);
            return out[0..n];
        }
    }
    if (std.mem.indexOfScalar(u8, ln, ',') != null and !looksLikeNumberWithCommas(ln)) {
        var it = std.mem.splitScalar(u8, ln, ',');
        while (it.next()) |c| push(out, &n, c);
        return out[0..n];
    }
    // spaces: trailing numbers are values, everything before them is the label
    var toks: [24][]const u8 = undefined;
    var tn: usize = 0;
    var it = std.mem.tokenizeAny(u8, ln, " \t;");
    while (it.next()) |t| {
        if (tn == toks.len) break;
        toks[tn] = t;
        tn += 1;
    }
    var k = tn;
    while (k > 0 and parseNum(toks[k - 1]) != null) k -= 1;
    if (k > 0) {
        const end = @intFromPtr(toks[k - 1].ptr) - @intFromPtr(ln.ptr) + toks[k - 1].len;
        push(out, &n, ln[0..end]);
    }
    for (toks[k..tn]) |t| push(out, &n, t);
    return out[0..n];
}

fn looksLikeNumberWithCommas(ln: []const u8) bool {
    // "1,234" or "1,234,567": commas between digit groups of three
    var i: usize = 0;
    while (std.mem.indexOfScalarPos(u8, ln, i, ',')) |c| : (i = c + 1) {
        if (c == 0 or !std.ascii.isDigit(ln[c - 1])) return false;
        if (c + 4 > ln.len) return false;
        for (ln[c + 1 .. c + 4]) |d| if (!std.ascii.isDigit(d)) return false;
        if (c + 4 < ln.len and std.ascii.isDigit(ln[c + 4])) return false;
    }
    return true;
}

pub const Num = struct { v: f64, total: ?f64 = null, pct: bool = false };

/// "12", "-3.5", "1,234", "40%", "$12", "€3", "1.2k", "3M", "3/10".
pub fn parseNum(cell_in: []const u8) ?Num {
    var cell = std.mem.trim(u8, cell_in, " \t");
    if (cell.len == 0) return null;
    if (std.mem.indexOfScalar(u8, cell, '/')) |sl| {
        const a = parseNum(cell[0..sl]) orelse return null;
        const b = parseNum(cell[sl + 1 ..]) orelse return null;
        if (a.total != null or b.total != null) return null;
        return .{ .v = a.v, .total = b.v };
    }
    var pct = false;
    var mul: f64 = 1;
    // currency signs in front (UTF-8 ones too)
    const pre = [_][]const u8{ "$", "€", "£", "₹", "¥", "+" };
    for (pre) |p| if (std.mem.startsWith(u8, cell, p)) {
        cell = cell[p.len..];
        break;
    };
    if (std.mem.startsWith(u8, cell, "-")) {
        for (pre[0..5]) |p| if (std.mem.startsWith(u8, cell[1..], p)) {
            var b: [64]u8 = undefined;
            if (cell.len - p.len > b.len) return null;
            b[0] = '-';
            @memcpy(b[1 .. cell.len - p.len], cell[1 + p.len ..]);
            return parseNum(b[0 .. cell.len - p.len]);
        };
    }
    if (cell.len == 0) return null;
    switch (cell[cell.len - 1]) {
        '%' => {
            pct = true;
            cell = cell[0 .. cell.len - 1];
        },
        'k', 'K' => {
            mul = 1e3;
            cell = cell[0 .. cell.len - 1];
        },
        'M' => {
            mul = 1e6;
            cell = cell[0 .. cell.len - 1];
        },
        'B' => {
            mul = 1e9;
            cell = cell[0 .. cell.len - 1];
        },
        else => {},
    }
    if (cell.len == 0 or cell.len > 40) return null;
    var buf: [48]u8 = undefined;
    var n: usize = 0;
    var digits = false;
    for (cell, 0..) |c, i| {
        if (std.ascii.isDigit(c)) {
            digits = true;
            buf[n] = c;
            n += 1;
        } else if (c == ',' and i > 0) {
            continue;
        } else if (c == '.' or ((c == '-' or c == '+') and i == 0) or c == 'e' or c == 'E') {
            buf[n] = c;
            n += 1;
        } else return null;
    }
    if (!digits) return null;
    const x = std.fmt.parseFloat(f64, buf[0..n]) catch return null;
    if (!std.math.isFinite(x)) return null;
    return .{ .v = x * mul, .pct = pct };
}

// ------------------------------------------------------------ dates

pub fn daysFrom(y: i32, m: i32, d: i32) i32 {
    return daysFromCivil(y, m, d);
}

pub fn dayStr(buf: *[16]u8, day: i32) []const u8 {
    return dayString(buf, day);
}

fn daysFromCivil(y_in: i32, m: i32, d: i32) i32 {
    const y = if (m <= 2) y_in - 1 else y_in;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const mp = @mod(m + 9, 12);
    const doy = @divFloor(153 * mp + 2, 5) + d - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

pub fn civil(z_in: i32) struct { y: i32, m: i32, d: i32 } {
    const z = z_in + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const y = yoe + era * 400;
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const d = doy - @divFloor(153 * mp + 2, 5) + 1;
    const m = if (mp < 10) mp + 3 else mp - 9;
    return .{ .y = if (m <= 2) y + 1 else y, .m = m, .d = d };
}

fn dayString(buf: *[16]u8, day: i32) []const u8 {
    const c = civil(day);
    return std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2}", .{ @as(u32, @intCast(c.y)), @as(u32, @intCast(c.m)), @as(u32, @intCast(c.d)) }) catch "";
}

/// "2026-12-12", "2026/12/12", "2026-12" (the 1st).
pub fn parseDate(s: []const u8) ?i32 {
    if (s.len != 10 and s.len != 7) return null;
    if (s[4] != '-' and s[4] != '/') return null;
    const y = std.fmt.parseInt(i32, s[0..4], 10) catch return null;
    const m = std.fmt.parseInt(i32, s[5..7], 10) catch return null;
    var d: i32 = 1;
    if (s.len == 10) {
        if (s[7] != s[4]) return null;
        d = std.fmt.parseInt(i32, s[8..10], 10) catch return null;
    }
    if (m < 1 or m > 12 or d < 1 or d > 31) return null;
    return daysFromCivil(y, m, d);
}

pub fn dayOf(unix_ms: i64) i32 {
    return @intCast(@divFloor(unix_ms, 86_400_000));
}

// ------------------------------------------------------------ numbers

fn niceStep(range: f64, target: f64) f64 {
    if (!(range > 0)) return 1;
    const raw = range / target;
    const mag = std.math.pow(f64, 10, @floor(std.math.log10(raw)));
    const f = raw / mag;
    const nice: f64 = if (f < 1.5) 1 else if (f < 2.25) 2 else if (f < 3.5) 2.5 else if (f < 7.5) 5 else 10;
    return nice * mag;
}

pub fn fmtNum(buf: []u8, x: f64) []const u8 {
    const a = @abs(x);
    if (a >= 1e9) return trimZeros(std.fmt.bufPrint(buf, "{d:.1}B", .{x / 1e9}) catch "");
    if (a >= 1e6) return trimZeros(std.fmt.bufPrint(buf, "{d:.1}M", .{x / 1e6}) catch "");
    if (a >= 1e4) return trimZeros(std.fmt.bufPrint(buf, "{d:.1}k", .{x / 1e3}) catch "");
    if (@round(x) == x) return std.fmt.bufPrint(buf, "{d}", .{@as(i64, @intFromFloat(x))}) catch "";
    if (a >= 100) return std.fmt.bufPrint(buf, "{d:.0}", .{x}) catch "";
    return trimZeros(std.fmt.bufPrint(buf, "{d:.2}", .{x}) catch "");
}

fn trimZeros(s: []const u8) []const u8 {
    // "1.50k" -> "1.5k", "2.00" -> "2"
    var unit: usize = s.len;
    if (unit > 0 and !std.ascii.isDigit(s[unit - 1])) unit -= 1;
    const dot = std.mem.indexOfScalar(u8, s[0..unit], '.') orelse return s;
    var e = unit;
    while (e > dot + 1 and s[e - 1] == '0') e -= 1;
    if (e == dot + 1) e = dot;
    if (e == unit) return s;
    // shift the unit letter down (the buffer is ours)
    const m: []u8 = @constCast(s);
    if (unit < s.len) m[e] = s[unit];
    return s[0 .. e + (s.len - unit)];
}

// ------------------------------------------------------------ drawing

pub const palette = [_]theme.Ink{ .accent, .blue, .green, .orange, .purple, .yellow, .red };

pub fn seriesColor(th: *const theme.Theme, i: usize) Color {
    return th.ink(palette[i % palette.len]);
}

/// Where the type chip sits, for clicks: the top right of the data band under the chart.
pub fn chipRect(ch: *const Chart, area: gl.Rect, s: f32) gl.Rect {
    _ = ch;
    const w = 96 * s;
    return .{ .x = area.x + area.w - w, .y = area.y + area.h + 10 * s, .w = w, .h = 18 * s };
}

pub const Painter = struct {
    gpa: std.mem.Allocator,
    r: *gl.Renderer,
    fonts: *font.Fonts,
    th: *const theme.Theme,
    s: f32,
    verts: *std.ArrayList([2]f32),
    line: font.Line = .{},
    tip: Tip = .{},
    mouse: [2]f32,

    const TipRow = struct { text: [96]u8 = undefined, len: usize = 0, col: ?Color = null };
    const Tip = struct {
        n: usize = 0,
        rows: [12]TipRow = @splat(.{}),
    };

    pub fn deinit(p: *Painter) void {
        p.line.deinit(p.gpa);
    }

    pub fn file(p: *Painter, w: enum { regular, medium, semibold }) u32 {
        return switch (w) {
            .regular => p.fonts.fileForWeight(.sans, .regular),
            .medium => p.fonts.fileForWeight(.sans, .medium),
            .semibold => p.fonts.fileForWeight(.sans, .semibold),
        };
    }

    pub fn textW(p: *Painter, str: []const u8, f: u32, size: f32) f32 {
        p.line.set(p.fonts, str, f, size);
        return p.line.width;
    }

    /// Draws text; align 0 left, 0.5 centre, 1 right of x. Clipped to max_w with an ellipsis.
    pub fn text(p: *Painter, str: []const u8, x: f32, baseline: f32, f: u32, size: f32, col: Color, alignment: f32, max_w: f32) void {
        if (p.r.svg) |sv| {
            const weight: u16 = if (f == p.file(.semibold)) 600 else if (f == p.file(.medium)) 500 else 400;
            sv.text(str, x, baseline, size, col, weight, alignment);
            return;
        }
        p.line.set(p.fonts, str, f, size);
        var glyphs = p.line.glyphs.items;
        var w = p.line.width;
        if (w > max_w) {
            glyphs = glyphs[0..p.line.fit(@max(max_w - size * 0.6, 0))];
            w = if (glyphs.len > 0) glyphs[glyphs.len - 1].x + glyphs[glyphs.len - 1].adv else 0;
        }
        const x0 = @round(x - w * alignment);
        p.fonts.draw(p.r, glyphs, x0, @round(baseline), col);
        if (glyphs.len < p.line.glyphs.items.len) {
            var dots: font.Line = .{};
            defer dots.deinit(p.gpa);
            dots.set(p.fonts, "…", f, size);
            p.fonts.draw(p.r, dots.glyphs.items, x0 + w, @round(baseline), col);
        }
    }

    pub fn seg(p: *Painter, a: [2]f32, b: [2]f32, w: f32) void {
        const dx = b[0] - a[0];
        const dy = b[1] - a[1];
        const len = @sqrt(dx * dx + dy * dy);
        if (len < 0.01) return;
        const nx = -dy / len * w / 2;
        const ny = dx / len * w / 2;
        p.verts.appendSlice(p.gpa, &.{
            .{ a[0] + nx, a[1] + ny }, .{ a[0] - nx, a[1] - ny }, .{ b[0] + nx, b[1] + ny },
            .{ b[0] + nx, b[1] + ny }, .{ a[0] - nx, a[1] - ny }, .{ b[0] - nx, b[1] - ny },
        }) catch {};
    }

    pub fn tri(p: *Painter, a: [2]f32, b: [2]f32, c: [2]f32) void {
        p.verts.appendSlice(p.gpa, &.{ a, b, c }) catch {};
    }

    pub fn flush(p: *Painter, col: Color) void {
        p.r.streamMesh(p.verts.items, 0, 0, 1, col, .solid);
        p.verts.clearRetainingCapacity();
    }

    /// A polyline with round joins.
    pub fn polyline(p: *Painter, pts: []const [2]f32, w: f32, col: Color) void {
        if (pts.len < 2) return;
        for (pts[0 .. pts.len - 1], pts[1..]) |a, b| p.seg(a, b, w);
        p.flush(col);
        if (pts.len < 400) for (pts) |q| p.r.rect(q[0] - w / 2, q[1] - w / 2, w, w, col, w / 2);
    }

    pub fn dot(p: *Painter, x: f32, y: f32, rad: f32, col: Color) void {
        p.r.rect(x - rad, y - rad, rad * 2, rad * 2, col, rad);
    }

    pub fn tipAdd(p: *Painter, col: ?Color, comptime fmt: []const u8, args: anytype) void {
        if (p.tip.n == p.tip.rows.len) return;
        const row = &p.tip.rows[p.tip.n];
        const s = std.fmt.bufPrint(&row.text, fmt, args) catch row.text[0..];
        row.len = s.len;
        row.col = col;
        p.tip.n += 1;
    }

    fn drawTip(p: *Painter, clip: gl.Rect) void {
        if (p.tip.n == 0) return;
        const s = p.s;
        const fr = p.file(.regular);
        const fm = p.file(.medium);
        const sz = 10.5 * s;
        var w: f32 = 0;
        for (p.tip.rows[0..p.tip.n], 0..) |row, i| {
            w = @max(w, p.textW(row.text[0..row.len], if (i == 0) fm else fr, sz) + (if (row.col != null) 14 * s else 0));
        }
        w += 20 * s;
        const lh = 17 * s;
        const h = @as(f32, @floatFromInt(p.tip.n)) * lh + 12 * s;
        var x = p.mouse[0] + 14 * s;
        var y = p.mouse[1] - h - 10 * s;
        if (x + w > clip.x + clip.w) x = p.mouse[0] - w - 14 * s;
        if (y < clip.y) y = p.mouse[1] + 18 * s;
        const rc: gl.Rect = .{ .x = x, .y = y, .w = w, .h = h };
        p.r.shadow(rc, p.th.crust.alpha(0.35), 8 * s, 12 * s);
        p.r.border(rc, p.th.mantle, p.th.surface1.alpha(0.9), 1, 8 * s);
        var by = y + 6 * s + lh * 0.72;
        for (p.tip.rows[0..p.tip.n], 0..) |row, i| {
            var tx = x + 10 * s;
            if (row.col) |col| {
                p.r.rect(tx, by - 7.5 * s, 8 * s, 8 * s, col, 2 * s);
                tx += 14 * s;
            }
            p.text(row.text[0..row.len], tx, by, if (i == 0) fm else fr, sz, if (i == 0) p.th.fg else p.th.subtext, 0, w);
            by += lh;
        }
    }

    pub fn hovering(p: *const Painter, rc: gl.Rect) bool {
        return rc.contains(p.mouse[0], p.mouse[1]);
    }

    /// Draws the chart into `area` (screen px). `hot`: the mouse is over the block.
    pub fn draw(p: *Painter, ch: *const Chart, area: gl.Rect, hot: bool, clip: gl.Rect) void {
        const s = p.s;
        const th = p.th;
        p.tip.n = 0;
        // header: title, legend, type chip
        const head = ch.headH(s);
        if (head > 10 * s) {
            var x = area.x;
            if (ch.title.len > 0) {
                p.text(ch.title, x, area.y + 14 * s, p.file(.semibold), 11.5 * s, th.fg, 0, area.w * 0.5);
                x += @min(p.textW(ch.title, p.file(.semibold), 11.5 * s), area.w * 0.5) + 14 * s;
            }
            const legend = ch.dg == null and ch.names.len > 1 and ch.kind != .heat and ch.kind != .scatter;
            if (legend) for (ch.names, 0..) |nm, i| {
                if (x > area.x + area.w - 140 * s) break;
                p.r.rect(x, area.y + 7.5 * s, 8 * s, 8 * s, seriesColor(th, i), 2 * s);
                x += 12 * s;
                p.text(nm, x, area.y + 14.5 * s, p.file(.regular), 10 * s, th.subtext, 0, 90 * s);
                x += @min(p.textW(nm, p.file(.regular), 10 * s), 90 * s) + 12 * s;
            };
        }
        if (hot and ch.kind != .math) {
            const cr = chipRect(ch, area, s);
            const on = p.hovering(cr);
            p.r.border(cr, if (on) th.surface1 else th.bg, th.surface1, 1, 6 * s);
            var b: [32]u8 = undefined;
            const name = std.fmt.bufPrint(&b, "{s}{s} ›", .{ ch.kind.label(), if (ch.spec == .auto) " · auto" else "" }) catch "";
            p.text(name, cr.x + cr.w / 2, cr.y + 13 * s, p.file(.medium), 9.5 * s, if (on) th.fg else th.subtext, 0.5, cr.w);
        }
        const plot: gl.Rect = .{ .x = area.x, .y = area.y + head, .w = area.w, .h = area.h - head };
        if (ch.kind == .math) {
            if (ch.fx) |*f| {
                const sz = ch.mathSize(area.w, s);
                const k = sz / math.ref_px;
                const x = area.x + @max(0, (area.w - f.w * k) / 2);
                const y = area.y + (area.h - (f.h + f.d) * k) / 2 + f.h * k;
                math.draw(p.r, p.fonts, f, x, y, sz, th.fg, th.ink(.red));
            } else p.text(if (ch.fx_src.len == 0) "Type maths below in LaTeX, like  e^{i\\pi} + 1 = 0" else "The maths font could not be loaded", plot.x, plot.y + 18 * s, p.file(.regular), 10.5 * s, th.dim, 0, plot.w);
            return;
        }
        if (ch.dg) |*dg| {
            diagram.draw(p, dg, plot);
            p.drawTip(clip);
            return;
        }
        if (ch.rows == 0) {
            p.text("Type rows of data below: a label, then numbers", plot.x, plot.y + 30 * s, p.file(.regular), 10.5 * s, th.dim, 0, plot.w);
            return;
        }
        switch (ch.kind) {
            .bar, .stack, .auto => p.bars(ch, plot, ch.kind == .stack),
            .hbar => p.hbars(ch, plot),
            .line, .area => p.lines(ch, plot, ch.kind == .area),
            .scatter => p.scatter(ch, plot),
            .pie, .donut => p.pie(ch, plot, ch.kind == .donut),
            .hist => p.hist(ch, plot),
            .heat => p.heat(ch, plot),
            .progress => p.progress(ch, plot),
            .calendar => p.calendar(ch, plot),
            .spark => p.spark(ch, plot),
            .radar => p.radar(ch, plot),
            .funnel => p.funnel(ch, plot),
            .waterfall => p.waterfall(ch, plot),
            // diagrams are drawn above
            .flow, .tree, .mind, .seq, .sankey, .timeline, .gantt, .class, .er, .state, .math => {},
        }
        p.drawTip(clip);
    }

    /// Radar (spider): one spoke per row, one polygon per series.
    fn radar(p: *Painter, ch: *const Chart, plot: gl.Rect) void {
        const s = p.s;
        const th = p.th;
        const n = @min(ch.rows, 24);
        if (n < 3) return p.bars(ch, plot, false);
        const cx = plot.x + plot.w / 2;
        const cy = plot.y + plot.h / 2 + 2 * s;
        const rad = @min(plot.h / 2 - 22 * s, plot.w / 2 - 70 * s);
        if (rad < 20 * s) return;
        const hi = range(ch, false)[1];
        const top = if (hi > 0) hi * 1.05 else 1;
        const ang = struct {
            fn f(i: usize, cnt: usize) f32 {
                return -std.math.pi / 2.0 + 2 * std.math.pi * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(cnt));
            }
        }.f;
        // rings and spokes
        for (1..5) |ring| {
            const rr = rad * @as(f32, @floatFromInt(ring)) / 4;
            for (0..n) |i| {
                const a0 = ang(i, n);
                const a1 = ang((i + 1) % n, n);
                p.seg(.{ cx + @cos(a0) * rr, cy + @sin(a0) * rr }, .{ cx + @cos(a1) * rr, cy + @sin(a1) * rr }, 1);
            }
        }
        for (0..n) |i| p.seg(.{ cx, cy }, .{ cx + @cos(ang(i, n)) * rad, cy + @sin(ang(i, n)) * rad }, 1);
        p.flush(th.surface1.alpha(0.7));
        const fr = p.file(.regular);
        var b: [24]u8 = undefined;
        for (0..n) |i| {
            const a = ang(i, n);
            const lx = cx + @cos(a) * (rad + 10 * s);
            const ly = cy + @sin(a) * (rad + 10 * s) + 9.5 * s * 0.36;
            const al: f32 = if (@cos(a) > 0.3) 0 else if (@cos(a) < -0.3) 1 else 0.5;
            p.text(xLabel(ch, i, &b), lx, ly, fr, 9.5 * s, th.subtext, al, 68 * s);
        }
        var hot: ?[2]usize = null;
        var pts: [25][2]f32 = undefined;
        for (0..ch.cols) |c| {
            const col = seriesColor(th, c);
            for (0..n) |i| {
                const x = ch.v(i, c);
                const f: f32 = if (std.math.isNan(x)) 0 else @floatCast(@max(x, 0) / top);
                pts[i] = .{ cx + @cos(ang(i, n)) * rad * f, cy + @sin(ang(i, n)) * rad * f };
                if (@abs(p.mouse[0] - pts[i][0]) < 6 * s and @abs(p.mouse[1] - pts[i][1]) < 6 * s) hot = .{ i, c };
            }
            for (0..n) |i| p.tri(.{ cx, cy }, pts[i], pts[(i + 1) % n]);
            p.flush(col.alpha(0.16));
            pts[n] = pts[0];
            p.polyline(pts[0 .. n + 1], 2 * s, col);
            for (pts[0..n]) |q| p.dot(q[0], q[1], 2.5 * s, col);
        }
        if (hot) |h| {
            var nb: [32]u8 = undefined;
            p.tipAdd(seriesColor(th, h[1]), "{s}", .{xLabel(ch, h[0], &b)});
            p.tipAdd(null, "{s}{s}{s}", .{ if (ch.names.len > h[1]) ch.names[h[1]] else "", if (ch.names.len > h[1]) ": " else "", fmtNum(&nb, ch.v(h[0], h[1])) });
        }
    }

    /// Funnel: centred bars, each as wide as its share of the first, with the step's rate.
    fn funnel(p: *Painter, ch: *const Chart, plot: gl.Rect) void {
        const s = p.s;
        const th = p.th;
        const rows = @min(ch.rows, 80);
        var first: f64 = 0;
        for (0..rows) |r| first = @max(first, ch.v(r, 0));
        if (!(first > 0)) return;
        const lw = @min(@as(f32, @floatFromInt(ch.maxLabel())) * 6.5 * s + 10 * s, plot.w * 0.3);
        const bx = plot.x + lw;
        const bw = plot.w - lw - 60 * s;
        const fr = p.file(.regular);
        const fm = p.file(.medium);
        var nb: [32]u8 = undefined;
        var pb: [32]u8 = undefined;
        for (0..rows) |r| {
            const x = ch.v(r, 0);
            if (std.math.isNan(x)) continue;
            const y = plot.y + @as(f32, @floatFromInt(r)) * 30 * s + 3 * s;
            const w = @max(@as(f32, @floatCast(x / first)) * bw, 2 * s);
            const rc: gl.Rect = .{ .x = bx + (bw - w) / 2, .y = y, .w = w, .h = 24 * s };
            const on = p.hovering(.{ .x = plot.x, .y = y, .w = plot.w, .h = 24 * s });
            p.r.rect(rc.x, rc.y, rc.w, rc.h, seriesColor(th, 0).alpha(if (on) 1 else 0.85 - 0.5 * @as(f32, @floatFromInt(r)) / @as(f32, @floatFromInt(rows))), 4 * s);
            p.text(ch.labels[r], plot.x, y + 16 * s, fr, 10 * s, th.subtext, 0, lw - 8 * s);
            p.text(fmtNum(&nb, x), bx + bw / 2, y + 16 * s, fm, 10 * s, th.fg, 0.5, bw);
            const pct = std.fmt.bufPrint(&pb, "{d:.0}%", .{x / first * 100}) catch "";
            p.text(pct, bx + bw + 8 * s, y + 16 * s, fr, 9.5 * s, th.dim, 0, 52 * s);
            if (on and r > 0) {
                const prev = ch.v(r - 1, 0);
                p.tipAdd(seriesColor(th, 0), "{s}", .{ch.labels[r]});
                if (prev > 0) p.tipAdd(null, "{d:.1}% of the step before", .{x / prev * 100});
            }
        }
    }

    /// Waterfall: each row moves a running total up or down; a row named "total" (or "=")
    /// shows the total so far.
    fn waterfall(p: *Painter, ch: *const Chart, plot: gl.Rect) void {
        const s = p.s;
        const th = p.th;
        const rows = @min(ch.rows, 80);
        var run: f64 = 0;
        var lo: f64 = 0;
        var hi: f64 = 0;
        for (0..rows) |r| {
            const x = ch.v(r, 0);
            if (isTotalRow(ch.labels[r])) continue;
            if (!std.math.isNan(x)) run += x;
            lo = @min(lo, run);
            hi = @max(hi, run);
        }
        const ax = p.yAxis(plot, lo, hi, true);
        const box = ax.box;
        const slot = box.w / @as(f32, @floatFromInt(@max(rows, 1)));
        var xs_buf: [80]f32 = undefined;
        run = 0;
        var nb: [32]u8 = undefined;
        for (0..rows) |r| {
            const x = ch.v(r, 0);
            const total = isTotalRow(ch.labels[r]);
            const a = if (total) 0 else run;
            const b = if (total) run else run + (if (std.math.isNan(x)) 0 else x);
            const col = if (total) th.blue else if (b >= a) th.green else th.red;
            const y0 = yOf(ax, @max(a, b));
            const y1 = yOf(ax, @min(a, b));
            const cx = box.x + slot * (@as(f32, @floatFromInt(r)) + 0.5);
            xs_buf[r] = cx;
            const bw = @min(slot * 0.62, 46 * s);
            const rc: gl.Rect = .{ .x = cx - bw / 2, .y = y0, .w = bw, .h = @max(y1 - y0, 1) };
            const on = p.hovering(.{ .x = cx - slot / 2, .y = box.y, .w = slot, .h = box.h });
            p.r.rect(rc.x, rc.y, rc.w, rc.h, col.alpha(if (on) 1 else 0.82), 3 * s);
            // connector to the next bar
            if (r + 1 < rows) p.r.rect(cx + bw / 2, @round(yOf(ax, b)), slot - bw, 1, th.subtext.alpha(0.5), 0);
            if (on) {
                p.tipAdd(col, "{s}", .{ch.labels[r]});
                p.tipAdd(null, "{s}{s}", .{ if (!total and b >= a) "+" else "", fmtNum(&nb, if (total) run else b - a) });
            }
            if (!total) run = b;
        }
        p.xLabels(ch, box, xs_buf[0..rows]);
    }

    // y axis with nice ticks; returns the plot box right of the labels
    const Axis = struct { lo: f64, hi: f64, box: gl.Rect };

    fn yAxis(p: *Painter, plot: gl.Rect, lo_in: f64, hi_in: f64, bottom_labels: bool) Axis {
        const s = p.s;
        var lo = lo_in;
        var hi = hi_in;
        if (!(hi > lo)) {
            hi = lo + 1;
            lo -= if (lo == 0) 0 else 1;
        }
        const step = niceStep(hi - lo, 4);
        lo = @floor(lo / step) * step;
        hi = @ceil(hi / step) * step;
        const fr = p.file(.regular);
        const sz = 9.5 * s;
        var lw: f32 = 0;
        var t = lo;
        var b: [32]u8 = undefined;
        while (t <= hi + step * 0.01) : (t += step) lw = @max(lw, p.textW(fmtNum(&b, t), fr, sz));
        const box: gl.Rect = .{ .x = plot.x + lw + 8 * s, .y = plot.y + 6 * s, .w = plot.w - lw - 10 * s, .h = plot.h - 6 * s - (if (bottom_labels) 20 * s else 6 * s) };
        t = lo;
        while (t <= hi + step * 0.01) : (t += step) {
            const y = box.y + box.h - @as(f32, @floatCast((t - lo) / (hi - lo))) * box.h;
            p.r.rect(box.x, @round(y), box.w, 1, p.th.surface1.alpha(if (t == 0) 1 else 0.55), 0);
            p.text(fmtNum(&b, t), box.x - 6 * s, y + sz * 0.36, fr, sz, p.th.dim, 1, lw + 4 * s);
        }
        return .{ .lo = lo, .hi = hi, .box = box };
    }

    fn yOf(ax: Axis, val: f64) f32 {
        return ax.box.y + ax.box.h - @as(f32, @floatCast((val - ax.lo) / (ax.hi - ax.lo))) * ax.box.h;
    }

    fn range(ch: *const Chart, stack: bool) [2]f64 {
        var lo: f64 = 0;
        var hi: f64 = 0;
        for (0..ch.rows) |r| {
            var pos: f64 = 0;
            var neg: f64 = 0;
            for (0..ch.cols) |c| {
                const x = ch.v(r, c);
                if (std.math.isNan(x)) continue;
                if (stack) {
                    if (x >= 0) pos += x else neg += x;
                } else {
                    lo = @min(lo, x);
                    hi = @max(hi, x);
                }
            }
            if (stack) {
                lo = @min(lo, neg);
                hi = @max(hi, pos);
            }
        }
        return .{ lo, hi };
    }

    /// "Oct 1" for dates (with the year when the data spans years), else the label as written.
    fn xLabel(ch: *const Chart, i: usize, buf: *[24]u8) []const u8 {
        if (ch.days.len == 0) return ch.labels[i];
        const months = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
        const c = civil(ch.days[i]);
        const c0 = civil(ch.days[0]);
        const c1 = civil(ch.days[ch.days.len - 1]);
        const mon = months[@intCast(c.m - 1)];
        if (c0.y != c1.y and ch.days[ch.days.len - 1] - ch.days[0] > 180) return std.fmt.bufPrint(buf, "{s} {d}", .{ mon, @as(u32, @intCast(c.y)) }) catch "";
        return std.fmt.bufPrint(buf, "{s} {d}", .{ mon, @as(u32, @intCast(c.d)) }) catch "";
    }

    fn xLabels(p: *Painter, ch: *const Chart, box: gl.Rect, xs: []const f32) void {
        const s = p.s;
        const fr = p.file(.regular);
        const sz = 9.5 * s;
        var widest: f32 = 0;
        var b: [24]u8 = undefined;
        for (0..xs.len) |i| widest = @max(widest, @min(p.textW(xLabel(ch, i, &b), fr, sz), 110 * s));
        const room = if (xs.len > 1) (xs[xs.len - 1] - xs[0]) / @as(f32, @floatFromInt(xs.len - 1)) else box.w;
        const every: usize = @max(1, @as(usize, @intFromFloat(@ceil((widest + 10 * s) / @max(room, 1)))));
        for (xs, 0..) |x, i| {
            if (i % every != 0) continue;
            const t = xLabel(ch, i, &b);
            const max_w = @max(room * @as(f32, @floatFromInt(every)) - 4 * s, 20 * s);
            const w = @min(p.textW(t, fr, sz), max_w);
            // keep the end labels inside the plot
            const cx = std.math.clamp(x, box.x - 4 * s + w / 2, box.x + box.w + 4 * s - w / 2);
            p.text(t, cx, box.y + box.h + 14 * s, fr, sz, p.th.dim, 0.5, max_w);
        }
    }

    fn bars(p: *Painter, ch: *const Chart, plot: gl.Rect, stack: bool) void {
        const s = p.s;
        const rg = range(ch, stack);
        const ax = p.yAxis(plot, rg[0], rg[1], true);
        const box = ax.box;
        const n = @min(ch.rows, 400);
        const gw = box.w / @as(f32, @floatFromInt(n));
        const ncol: f32 = if (stack) 1 else @floatFromInt(ch.cols);
        const bw = @max(gw * 0.72 / ncol, 1);
        var hot_row: ?usize = null;
        if (p.hovering(box)) hot_row = @min(n - 1, @as(usize, @intFromFloat((p.mouse[0] - box.x) / gw)));
        var xs: [400]f32 = undefined;
        const y0 = yOf(ax, 0);
        for (0..n) |r| {
            const gx = box.x + gw * @as(f32, @floatFromInt(r));
            xs[r] = gx + gw / 2;
            const fade: f32 = if (hot_row != null and hot_row.? != r) 0.45 else 1;
            if (hot_row != null and hot_row.? == r) p.r.rect(gx, box.y, gw, box.h, p.th.surface.alpha(0.6), 4 * s);
            var pos: f64 = 0;
            var neg: f64 = 0;
            for (0..ch.cols) |c| {
                const x = ch.v(r, c);
                if (std.math.isNan(x)) continue;
                const col = seriesColor(p.th, c).alpha(fade);
                var ya: f32 = undefined;
                var yb: f32 = undefined;
                var bx = gx + (gw - bw * ncol) / 2;
                if (stack) {
                    const base = if (x >= 0) pos else neg;
                    ya = yOf(ax, base);
                    yb = yOf(ax, base + x);
                    if (x >= 0) pos += x else neg += x;
                } else {
                    bx += bw * @as(f32, @floatFromInt(c));
                    ya = y0;
                    yb = yOf(ax, x);
                }
                const top = @min(ya, yb);
                const h = @max(@abs(ya - yb), 1);
                const rad = @min(3 * s, bw / 3);
                p.r.rect(bx + (if (stack) 0 else 0.5 * s), top, bw - (if (stack) 0 else 1 * s), h, col, if (stack) 0 else rad);
            }
        }
        p.xLabels(ch, box, xs[0..n]);
        if (hot_row) |r| p.tipRow(ch, r);
    }

    fn tipRow(p: *Painter, ch: *const Chart, r: usize) void {
        var b: [32]u8 = undefined;
        p.tipAdd(null, "{s}", .{if (ch.labels[r].len > 0) ch.labels[r] else "·"});
        for (0..ch.cols) |c| {
            const x = ch.v(r, c);
            if (std.math.isNan(x)) continue;
            const name = if (c < ch.names.len and ch.names[c].len > 0) ch.names[c] else "";
            const num = fmtNum(&b, x);
            if (name.len > 0) p.tipAdd(seriesColor(p.th, c), "{s}  {s}{s}", .{ name, num, if (ch.percent) "%" else "" }) else p.tipAdd(seriesColor(p.th, c), "{s}{s}", .{ num, if (ch.percent) "%" else "" });
        }
    }

    fn hbars(p: *Painter, ch: *const Chart, plot: gl.Rect) void {
        const s = p.s;
        const fr = p.file(.regular);
        const sz = 10 * s;
        const n = @min(ch.rows, 80);
        var lw: f32 = 0;
        for (ch.labels[0..n]) |l| lw = @max(lw, p.textW(l, fr, sz));
        lw = @min(lw, plot.w * 0.35);
        const rg = range(ch, true);
        const span = @max(rg[1], 1e-9);
        const rh = 21 * s;
        const bx = plot.x + lw + 10 * s;
        const bwmax = plot.w - lw - 10 * s - 44 * s;
        var b: [32]u8 = undefined;
        for (0..n) |r| {
            const y = plot.y + 4 * s + rh * @as(f32, @floatFromInt(r));
            const row: gl.Rect = .{ .x = plot.x, .y = y, .w = plot.w, .h = rh };
            const hot = p.hovering(row);
            if (hot) {
                p.r.rect(plot.x - 4 * s, y, plot.w + 8 * s, rh, p.th.surface.alpha(0.6), 4 * s);
                p.tipRow(ch, r);
            }
            p.text(ch.labels[r], bx - 8 * s, y + rh / 2 + sz * 0.36, fr, sz, p.th.subtext, 1, lw);
            var x = bx;
            var total: f64 = 0;
            for (0..ch.cols) |c| {
                const val = ch.v(r, c);
                if (std.math.isNan(val) or val <= 0) continue;
                const w = @as(f32, @floatCast(val / span)) * bwmax;
                p.r.rect(x, y + 4 * s, @max(w, 1), rh - 8 * s, seriesColor(p.th, c), if (ch.cols == 1) 3 * s else 0);
                x += w;
                total += val;
            }
            p.text(fmtNum(&b, total), x + 6 * s, y + rh / 2 + sz * 0.36, fr, 9.5 * s, p.th.dim, 0, 44 * s);
        }
    }

    fn xyOf(ch: *const Chart, r: usize, box: gl.Rect, d0: i32, d1: i32) f32 {
        if (ch.days.len > 0 and d1 > d0) return box.x + @as(f32, @floatFromInt(ch.days[r] - d0)) / @as(f32, @floatFromInt(d1 - d0)) * box.w;
        if (ch.rows <= 1) return box.x + box.w / 2;
        return box.x + @as(f32, @floatFromInt(r)) / @as(f32, @floatFromInt(ch.rows - 1)) * box.w;
    }

    fn lines(p: *Painter, ch: *const Chart, plot: gl.Rect, area: bool) void {
        const s = p.s;
        var rg = range(ch, false);
        // lines need not start at zero: frame the data
        var lo: f64 = std.math.inf(f64);
        var hi: f64 = -std.math.inf(f64);
        for (ch.vals) |x| if (!std.math.isNan(x)) {
            lo = @min(lo, x);
            hi = @max(hi, x);
        };
        if (!area and lo < hi and lo > 0 and (hi - lo) / hi < 0.6) {
            const pad = (hi - lo) * 0.12;
            rg = .{ lo - pad, hi + pad };
        }
        const ax = p.yAxis(plot, rg[0], rg[1], true);
        const box = ax.box;
        var d0: i32 = 0;
        var d1: i32 = 0;
        if (ch.days.len > 0) {
            d0 = std.math.maxInt(i32);
            d1 = std.math.minInt(i32);
            for (ch.days) |d| {
                d0 = @min(d0, d);
                d1 = @max(d1, d);
            }
        }
        const n = ch.rows;
        // the nearest row to the mouse
        var hot: ?usize = null;
        if (p.hovering(.{ .x = box.x - 8 * s, .y = box.y, .w = box.w + 16 * s, .h = box.h })) {
            var best: f32 = std.math.inf(f32);
            for (0..n) |r| {
                const d = @abs(xyOf(ch, r, box, d0, d1) - p.mouse[0]);
                if (d < best) {
                    best = d;
                    hot = r;
                }
            }
        }
        var pts: std.ArrayList([2]f32) = .empty;
        defer pts.deinit(p.gpa);
        const yb = yOf(ax, @max(ax.lo, @min(0, ax.hi)));
        for (0..ch.cols) |c| {
            pts.clearRetainingCapacity();
            for (0..n) |r| {
                const x = ch.v(r, c);
                if (std.math.isNan(x)) continue;
                pts.append(p.gpa, .{ xyOf(ch, r, box, d0, d1), yOf(ax, x) }) catch {};
            }
            const col = seriesColor(p.th, c);
            if (area and pts.items.len > 1) {
                for (pts.items[0 .. pts.items.len - 1], pts.items[1..]) |a, b| {
                    p.tri(a, b, .{ a[0], yb });
                    p.tri(b, .{ b[0], yb }, .{ a[0], yb });
                }
                p.flush(col.alpha(if (ch.cols > 1) 0.14 else 0.2));
            }
            p.polyline(pts.items, 2 * s, col);
            if (n <= 40) for (pts.items) |q| p.dot(q[0], q[1], 2.6 * s, col);
        }
        // x labels: dates as short dates
        var xs: std.ArrayList(f32) = .empty;
        defer xs.deinit(p.gpa);
        for (0..n) |r| xs.append(p.gpa, xyOf(ch, r, box, d0, d1)) catch {};
        if (xs.items.len == n) p.xLabels(ch, box, xs.items);
        if (hot) |r| {
            const x = xyOf(ch, r, box, d0, d1);
            p.r.rect(@round(x), box.y, 1, box.h, p.th.subtext.alpha(0.5), 0);
            for (0..ch.cols) |c| {
                const val = ch.v(r, c);
                if (std.math.isNan(val)) continue;
                p.dot(x, yOf(ax, val), 4.5 * s, p.th.bg);
                p.dot(x, yOf(ax, val), 3.2 * s, seriesColor(p.th, c));
            }
            p.tipRow(ch, r);
        }
    }

    fn scatter(p: *Painter, ch: *const Chart, plot: gl.Rect) void {
        const s = p.s;
        // with labels and one column: x = row, y = value; else first two numbers
        const xy = ch.cols >= 2;
        var ylo: f64 = std.math.inf(f64);
        var yhi: f64 = -std.math.inf(f64);
        var xlo: f64 = std.math.inf(f64);
        var xhi: f64 = -std.math.inf(f64);
        var smax: f64 = 0;
        for (0..ch.rows) |r| {
            const x = if (xy) ch.v(r, 0) else @as(f64, @floatFromInt(r));
            const y = if (xy) ch.v(r, 1) else ch.v(r, 0);
            if (std.math.isNan(x) or std.math.isNan(y)) continue;
            xlo = @min(xlo, x);
            xhi = @max(xhi, x);
            ylo = @min(ylo, y);
            yhi = @max(yhi, y);
            if (ch.cols >= 3) smax = @max(smax, @abs(ch.v(r, 2)));
        }
        if (xlo > xhi) return;
        const pady = (yhi - ylo) * 0.08 + 1e-9;
        const ax = p.yAxis(plot, ylo - pady, yhi + pady, true);
        const box = ax.box;
        const xstep = niceStep(xhi - xlo + 1e-9, 5);
        const x0 = @floor(xlo / xstep) * xstep;
        const x1 = @max(@ceil(xhi / xstep) * xstep, x0 + xstep);
        const fr = p.file(.regular);
        var b: [32]u8 = undefined;
        var t = x0;
        while (t <= x1 + xstep * 0.01) : (t += xstep) {
            const x = box.x + @as(f32, @floatCast((t - x0) / (x1 - x0))) * box.w;
            p.r.rect(@round(x), box.y, 1, box.h, p.th.surface1.alpha(0.35), 0);
            p.text(fmtNum(&b, t), x, box.y + box.h + 14 * s, fr, 9.5 * s, p.th.dim, 0.5, 60 * s);
        }
        var hot: ?usize = null;
        var best: f32 = 12 * s;
        const col = seriesColor(p.th, 0);
        for (0..ch.rows) |r| {
            const xv = if (xy) ch.v(r, 0) else @as(f64, @floatFromInt(r));
            const yv = if (xy) ch.v(r, 1) else ch.v(r, 0);
            if (std.math.isNan(xv) or std.math.isNan(yv)) continue;
            const x = box.x + @as(f32, @floatCast((xv - x0) / (x1 - x0))) * box.w;
            const y = yOf(ax, yv);
            var rad = 3.5 * s;
            if (smax > 0) rad = (3 + 14 * @as(f32, @floatCast(@sqrt(@abs(ch.v(r, 2)) / smax)))) * s;
            p.dot(x, y, rad, col.alpha(if (smax > 0) 0.55 else 0.85));
            const d = @sqrt((x - p.mouse[0]) * (x - p.mouse[0]) + (y - p.mouse[1]) * (y - p.mouse[1]));
            if (d < @max(best, rad)) {
                best = d;
                hot = r;
            }
        }
        if (hot) |r| {
            const xv = if (xy) ch.v(r, 0) else @as(f64, @floatFromInt(r));
            const yv = if (xy) ch.v(r, 1) else ch.v(r, 0);
            const x = box.x + @as(f32, @floatCast((xv - x0) / (x1 - x0))) * box.w;
            p.dot(x, yOf(ax, yv), 5 * s, p.th.fg.alpha(0.9));
            p.dot(x, yOf(ax, yv), 3.5 * s, col);
            var b1: [32]u8 = undefined;
            var b2: [32]u8 = undefined;
            if (ch.labels[r].len > 0) p.tipAdd(null, "{s}", .{ch.labels[r]});
            const nx = if (ch.names.len > 0 and ch.names[0].len > 0) ch.names[0] else "x";
            const ny = if (ch.names.len > 1 and ch.names[1].len > 0) ch.names[1] else "y";
            p.tipAdd(null, "{s} {s}   {s} {s}", .{ nx, fmtNum(&b1, xv), ny, fmtNum(&b2, yv) });
        }
    }

    fn pie(p: *Painter, ch: *const Chart, plot: gl.Rect, donut: bool) void {
        const s = p.s;
        var total: f64 = 0;
        for (0..ch.rows) |r| {
            const x = ch.v(r, 0);
            if (!std.math.isNan(x) and x > 0) total += x;
        }
        if (total <= 0) return;
        const rad = @min(plot.h - 16 * s, plot.w * 0.42) / 2;
        const cx = plot.x + rad + 8 * s;
        const cy = plot.y + plot.h / 2;
        // which slice is under the mouse
        const mdx = p.mouse[0] - cx;
        const mdy = p.mouse[1] - cy;
        const md = @sqrt(mdx * mdx + mdy * mdy);
        var mang = std.math.atan2(mdx, -mdy);
        if (mang < 0) mang += 2 * std.math.pi;
        const inner = if (donut) rad * 0.58 else 0;
        var hot: ?usize = null;
        var a0: f32 = 0;
        for (0..ch.rows) |r| {
            const x = ch.v(r, 0);
            if (std.math.isNan(x) or x <= 0) continue;
            const a1 = a0 + @as(f32, @floatCast(x / total)) * 2 * std.math.pi;
            if (md <= rad + 6 * s and md >= inner and mang >= a0 and mang < a1) hot = r;
            a0 = a1;
        }
        // legend rows, hover there too
        const lx = cx + rad + 28 * s;
        const lright = @min(plot.x + plot.w, lx + 230 * s);
        const fr = p.file(.regular);
        const sz = 10 * s;
        const lh = 19 * s;
        const shown = @min(ch.rows, @as(usize, @intFromFloat(@max(1, (plot.h - 8 * s) / lh))));
        const ly0 = cy - lh * @as(f32, @floatFromInt(shown)) / 2;
        for (0..shown) |r| {
            const row: gl.Rect = .{ .x = lx - 4 * s, .y = ly0 + lh * @as(f32, @floatFromInt(r)), .w = lright - lx + 8 * s, .h = lh };
            if (p.hovering(row)) hot = r;
        }
        a0 = 0;
        for (0..ch.rows) |r| {
            const x = ch.v(r, 0);
            if (std.math.isNan(x) or x <= 0) continue;
            const a1 = a0 + @as(f32, @floatCast(x / total)) * 2 * std.math.pi;
            const is_hot = hot != null and hot.? == r;
            const mid = (a0 + a1) / 2;
            const pop: f32 = if (is_hot) 5 * s else 0;
            const ox = @sin(mid) * pop;
            const oy = -@cos(mid) * pop;
            const steps: usize = @max(2, @as(usize, @intFromFloat((a1 - a0) / (2 * std.math.pi) * 96)));
            var k: usize = 0;
            while (k < steps) : (k += 1) {
                const t0 = a0 + (a1 - a0) * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(steps));
                const t1 = a0 + (a1 - a0) * @as(f32, @floatFromInt(k + 1)) / @as(f32, @floatFromInt(steps));
                const o0: [2]f32 = .{ cx + ox + @sin(t0) * rad, cy + oy - @cos(t0) * rad };
                const o1: [2]f32 = .{ cx + ox + @sin(t1) * rad, cy + oy - @cos(t1) * rad };
                if (inner > 0) {
                    const in0: [2]f32 = .{ cx + ox + @sin(t0) * inner, cy + oy - @cos(t0) * inner };
                    const in1: [2]f32 = .{ cx + ox + @sin(t1) * inner, cy + oy - @cos(t1) * inner };
                    p.tri(in0, o0, o1);
                    p.tri(in0, o1, in1);
                } else p.tri(.{ cx + ox, cy + oy }, o0, o1);
            }
            const fade: f32 = if (hot != null and !is_hot) 0.5 else 1;
            p.flush(seriesColor(p.th, r).alpha(fade));
            // thin gaps between slices
            if (ch.rows > 1) {
                const gw = 1.5 * s;
                p.seg(.{ cx + ox + @sin(a0) * inner, cy + oy - @cos(a0) * inner }, .{ cx + ox + @sin(a0) * (rad + 1), cy + oy - @cos(a0) * (rad + 1) }, gw);
                p.flush(p.th.bg);
            }
            a0 = a1;
        }
        if (donut) {
            var b: [32]u8 = undefined;
            const big = if (hot) |r| ch.v(r, 0) else total;
            p.text(fmtNum(&b, big), cx, cy + 6 * s, p.file(.semibold), 17 * s, p.th.fg, 0.5, inner * 2);
            p.text(if (hot) |r| ch.labels[r] else "total", cx, cy + 20 * s, fr, 9.5 * s, p.th.dim, 0.5, inner * 1.7);
        }
        var b: [32]u8 = undefined;
        for (0..shown) |r| {
            const y = ly0 + lh * @as(f32, @floatFromInt(r));
            const x = ch.v(r, 0);
            const fade: f32 = if (hot != null and hot.? != r) 0.5 else 1;
            p.r.rect(lx, y + lh / 2 - 4.5 * s, 9 * s, 9 * s, seriesColor(p.th, r).alpha(fade), 2.5 * s);
            p.text(ch.labels[r], lx + 15 * s, y + lh / 2 + sz * 0.36, fr, sz, p.th.fg.alpha(fade), 0, lright - lx - 60 * s);
            const share = if (std.math.isNan(x)) 0 else x / total * 100;
            const txt = std.fmt.bufPrint(&b, "{d:.0}%", .{share}) catch "";
            p.text(txt, lright, y + lh / 2 + sz * 0.36, fr, sz, p.th.dim.mix(p.th.fg, 0.3 * fade), 1, 50 * s);
        }
        if (hot) |r| {
            var b2: [32]u8 = undefined;
            const x = ch.v(r, 0);
            p.tipAdd(seriesColor(p.th, r), "{s}", .{ch.labels[r]});
            p.tipAdd(null, "{s}{s}  ·  {d:.1}%", .{ fmtNum(&b2, x), if (ch.percent) "%" else "", x / total * 100 });
        }
    }

    fn hist(p: *Painter, ch: *const Chart, plot: gl.Rect) void {
        const s = p.s;
        var lo: f64 = std.math.inf(f64);
        var hi: f64 = -std.math.inf(f64);
        var n: usize = 0;
        for (0..ch.rows) |r| {
            const x = ch.v(r, 0);
            if (std.math.isNan(x)) continue;
            lo = @min(lo, x);
            hi = @max(hi, x);
            n += 1;
        }
        if (n == 0) return;
        const bins: usize = std.math.clamp(@as(usize, @intFromFloat(@ceil(@sqrt(@as(f64, @floatFromInt(n)))))), 4, 40);
        const step = niceStep(@max(hi - lo, 1e-9), @floatFromInt(bins));
        const b0 = @floor(lo / step) * step;
        const nb: usize = @min(80, @as(usize, @intFromFloat(@floor((hi - b0) / step))) + 1);
        var counts: [80]u32 = @splat(0);
        for (0..ch.rows) |r| {
            const x = ch.v(r, 0);
            if (std.math.isNan(x)) continue;
            const k: usize = @min(nb - 1, @as(usize, @intFromFloat(@floor((x - b0) / step))));
            counts[k] += 1;
        }
        var maxc: u32 = 1;
        for (counts[0..nb]) |cnt| maxc = @max(maxc, cnt);
        const ax = p.yAxis(plot, 0, @floatFromInt(maxc), true);
        const box = ax.box;
        const bw = box.w / @as(f32, @floatFromInt(nb));
        var hot: ?usize = null;
        if (p.hovering(box)) hot = @min(nb - 1, @as(usize, @intFromFloat((p.mouse[0] - box.x) / bw)));
        const col = seriesColor(p.th, 0);
        const fr = p.file(.regular);
        var b: [32]u8 = undefined;
        for (0..nb) |k| {
            const x = box.x + bw * @as(f32, @floatFromInt(k));
            const y = yOf(ax, @floatFromInt(counts[k]));
            p.r.rect(x + 0.5 * s, y, bw - 1 * s, box.y + box.h - y, col.alpha(if (hot != null and hot.? != k) 0.5 else 0.9), 1.5 * s);
        }
        const every: usize = @max(1, @as(usize, @intFromFloat(@ceil(36 * s / bw))));
        var k: usize = 0;
        while (k <= nb) : (k += every) {
            const x = box.x + bw * @as(f32, @floatFromInt(k));
            p.text(fmtNum(&b, b0 + step * @as(f64, @floatFromInt(k))), x, box.y + box.h + 14 * s, fr, 9.5 * s, p.th.dim, 0.5, 50 * s);
        }
        if (hot) |h| {
            var b1: [32]u8 = undefined;
            var b2: [32]u8 = undefined;
            const from = b0 + step * @as(f64, @floatFromInt(h));
            p.tipAdd(null, "{s} – {s}", .{ fmtNum(&b1, from), fmtNum(&b2, from + step) });
            p.tipAdd(col, "{d} of {d}", .{ counts[h], n });
        }
    }

    /// A sequential scale from the page colour to the accent.
    fn ramp(p: *Painter, t: f32) Color {
        const acc = p.th.ink(.accent);
        return p.th.surface.mix(acc, 0.12 + 0.88 * std.math.clamp(t, 0, 1));
    }

    fn heat(p: *Painter, ch: *const Chart, plot: gl.Rect) void {
        const s = p.s;
        const fr = p.file(.regular);
        const sz = 9.5 * s;
        const n = @min(ch.rows, 80);
        var lw: f32 = 0;
        for (ch.labels[0..n]) |l| lw = @max(lw, p.textW(l, fr, sz));
        lw = @min(lw, plot.w * 0.3);
        var lo: f64 = std.math.inf(f64);
        var hi: f64 = -std.math.inf(f64);
        for (ch.vals) |x| if (!std.math.isNan(x)) {
            lo = @min(lo, x);
            hi = @max(hi, x);
        };
        if (lo > hi) return;
        const cw = (plot.w - lw - 8 * s) / @as(f32, @floatFromInt(ch.cols));
        const rh = 26 * s;
        const x0 = plot.x + lw + 8 * s;
        const y0 = plot.y + 20 * s;
        var b: [32]u8 = undefined;
        for (0..ch.cols) |c| {
            const name = if (c < ch.names.len) ch.names[c] else fmtNum(&b, @floatFromInt(c + 1));
            p.text(name, x0 + cw * (@as(f32, @floatFromInt(c)) + 0.5), y0 - 6 * s, fr, sz, p.th.dim, 0.5, cw - 2 * s);
        }
        var hot: ?[2]usize = null;
        for (0..n) |r| {
            const y = y0 + rh * @as(f32, @floatFromInt(r));
            p.text(ch.labels[r], x0 - 8 * s, y + rh / 2 + sz * 0.36, fr, sz, p.th.subtext, 1, lw);
            for (0..ch.cols) |c| {
                const val = ch.v(r, c);
                const cell: gl.Rect = .{ .x = x0 + cw * @as(f32, @floatFromInt(c)) + 1 * s, .y = y + 1 * s, .w = cw - 2 * s, .h = rh - 2 * s };
                if (std.math.isNan(val)) {
                    p.r.rectR(cell, p.th.surface.alpha(0.4), 3 * s);
                    continue;
                }
                const t: f32 = if (hi > lo) @floatCast((val - lo) / (hi - lo)) else 1;
                p.r.rectR(cell, p.ramp(t), 3 * s);
                if (cw > 30 * s) p.text(fmtNum(&b, val), cell.x + cell.w / 2, cell.y + cell.h / 2 + sz * 0.36, fr, sz, if (t > 0.55) p.th.bg else p.th.fg, 0.5, cell.w);
                if (p.hovering(cell)) hot = .{ r, c };
            }
        }
        if (hot) |h| {
            const name = if (h[1] < ch.names.len) ch.names[h[1]] else "";
            p.tipAdd(null, "{s}  ·  {s}", .{ ch.labels[h[0]], name });
            p.tipAdd(null, "{s}", .{fmtNum(&b, ch.v(h[0], h[1]))});
        }
    }

    fn progress(p: *Painter, ch: *const Chart, plot: gl.Rect) void {
        const s = p.s;
        const fr = p.file(.regular);
        const fm = p.file(.medium);
        const sz = 10.5 * s;
        const n = @min(ch.rows, 80);
        const rh = 28 * s;
        var b: [48]u8 = undefined;
        var nb1: [24]u8 = undefined;
        var nb2: [24]u8 = undefined;
        // without totals, values are percentages (or shares of the largest)
        var maxv: f64 = 0;
        for (0..n) |r| maxv = @max(maxv, ch.v(r, 0));
        for (0..n) |r| {
            const y = plot.y + 2 * s + rh * @as(f32, @floatFromInt(r));
            const val = ch.v(r, 0);
            const tot = if (ch.totals.len > r and !std.math.isNan(ch.totals[r])) ch.totals[r] else if (ch.percent or maxv <= 100) 100 else maxv;
            const frac: f32 = if (tot > 0 and !std.math.isNan(val)) @floatCast(std.math.clamp(val / tot, 0, 1)) else 0;
            const done = frac >= 0.999;
            const col = if (done) p.th.green else seriesColor(p.th, 0);
            p.text(if (ch.labels[r].len > 0) ch.labels[r] else "·", plot.x, y + 11 * s, fm, sz, p.th.fg, 0, plot.w * 0.6);
            const right = if (ch.totals.len > r and !std.math.isNan(ch.totals[r]))
                std.fmt.bufPrint(&b, "{s} / {s}", .{ fmtNum(&nb1, val), fmtNum(&nb2, tot) }) catch ""
            else
                std.fmt.bufPrint(&b, "{d:.0}%", .{frac * 100}) catch "";
            p.text(right, plot.x + plot.w, y + 11 * s, fr, 10 * s, p.th.dim, 1, 90 * s);
            const track: gl.Rect = .{ .x = plot.x, .y = y + 16 * s, .w = plot.w, .h = 6 * s };
            p.r.rectR(track, p.th.surface.alpha(0.9), 3 * s);
            if (frac > 0) p.r.rect(track.x, track.y, @max(track.w * frac, track.h), track.h, col, 3 * s);
            if (p.hovering(.{ .x = plot.x, .y = y, .w = plot.w, .h = rh })) {
                p.tipAdd(col, "{s}", .{ch.labels[r]});
                p.tipAdd(null, "{d:.1}% done", .{frac * 100});
            }
        }
    }

    fn calendar(p: *Painter, ch: *const Chart, plot: gl.Rect) void {
        const s = p.s;
        const cell = calCell(plot.w, s);
        const fr = p.file(.regular);
        const sz = 9 * s;
        // the last 53 weeks up to the latest day in the data (or today)
        var last: i32 = dayOf(sys.wallMs());
        if (ch.days.len > 0) {
            last = ch.days[0];
            for (ch.days) |d| last = @max(last, d);
        }
        // weeks start on Monday: 1970-01-01 was a Thursday
        const wd_last = @mod(last + 3, 7);
        const end_week_start = last - wd_last;
        const first = end_week_start - 52 * 7;
        var sums: [53 * 7]f64 = @splat(0);
        var maxv: f64 = 0;
        if (ch.days.len > 0) for (ch.days, 0..) |d, r| {
            if (d < first or d > last) continue;
            const k: usize = @intCast(d - first);
            const x = ch.v(r, 0);
            if (!std.math.isNan(x)) sums[k] += x;
            maxv = @max(maxv, sums[k]);
        };
        const x0 = plot.x + 26 * s;
        const y0 = plot.y + 16 * s;
        const gap = @max(1, cell * 0.16);
        const names = [_][]const u8{ "Mon", "", "Wed", "", "Fri", "", "" };
        for (names, 0..) |nm, k| if (nm.len > 0) p.text(nm, plot.x, y0 + cell * (@as(f32, @floatFromInt(k)) + 0.5) + sz * 0.36, fr, sz, p.th.dim, 0, 24 * s);
        const months = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
        var last_month: i32 = -1;
        var hot: ?i32 = null;
        var total: f64 = 0;
        var active: u32 = 0;
        for (0..53) |w| {
            for (0..7) |dw| {
                const day = first + @as(i32, @intCast(w * 7 + dw));
                if (day > last) break;
                const val = sums[w * 7 + dw];
                total += val;
                if (val > 0) active += 1;
                const rc: gl.Rect = .{ .x = x0 + cell * @as(f32, @floatFromInt(w)), .y = y0 + cell * @as(f32, @floatFromInt(dw)), .w = cell - gap, .h = cell - gap };
                const col = if (val <= 0) p.th.surface.alpha(0.8) else p.ramp(@floatCast(0.25 + 0.75 * (val / @max(maxv, 1e-9))));
                p.r.rectR(rc, col, @min(3 * s, cell * 0.25));
                if (p.hovering(rc)) hot = day;
                if (dw == 0) {
                    const c = civil(day + 6);
                    if (c.m != last_month and c.d <= 7) {
                        if (last_month != -1 or w < 50) p.text(months[@intCast(c.m - 1)], rc.x, plot.y + 10 * s, fr, sz, p.th.dim, 0, 40 * s);
                        last_month = c.m;
                    }
                }
            }
        }
        var b: [64]u8 = undefined;
        var tb: [24]u8 = undefined;
        const summary = std.fmt.bufPrint(&b, "{s} in the last year · {d} active days", .{ fmtNum(&tb, total), active }) catch "";
        p.text(summary, plot.x + plot.w, y0 + cell * 7 + 9 * s, fr, sz, p.th.dim, 1, plot.w);
        if (hot) |d| {
            const c = civil(d);
            const wd = [_][]const u8{ "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" };
            p.tipAdd(null, "{s} {d} {s} {d}", .{ wd[@intCast(@mod(d + 3, 7))], c.d, months[@intCast(c.m - 1)], c.y });
            var vb: [32]u8 = undefined;
            p.tipAdd(seriesColor(p.th, 0), "{s}", .{fmtNum(&vb, sums[@intCast(d - first)])});
        }
    }

    fn spark(p: *Painter, ch: *const Chart, plot: gl.Rect) void {
        const s = p.s;
        const fr = p.file(.regular);
        const fm = p.file(.semibold);
        var lo: f64 = std.math.inf(f64);
        var hi: f64 = -std.math.inf(f64);
        var last: f64 = std.math.nan(f64);
        var first: f64 = std.math.nan(f64);
        for (0..ch.rows) |r| {
            const x = ch.v(r, 0);
            if (std.math.isNan(x)) continue;
            lo = @min(lo, x);
            hi = @max(hi, x);
            if (std.math.isNan(first)) first = x;
            last = x;
        }
        if (lo > hi) return;
        if (hi == lo) hi = lo + 1;
        var b: [32]u8 = undefined;
        const big = fmtNum(&b, last);
        const bw = p.textW(big, fm, 15 * s);
        const right = 96 * s;
        const box: gl.Rect = .{ .x = plot.x + (if (ch.title.len > 0) 110 * s else 0), .y = plot.y + 8 * s, .w = plot.w - right - (if (ch.title.len > 0) 110 * s else 0), .h = plot.h - 16 * s };
        if (ch.title.len > 0) p.text(ch.title, plot.x, plot.y + plot.h / 2 + 4 * s, p.file(.medium), 11 * s, p.th.fg, 0, 100 * s);
        var pts: std.ArrayList([2]f32) = .empty;
        defer pts.deinit(p.gpa);
        var hot: ?usize = null;
        var best: f32 = std.math.inf(f32);
        for (0..ch.rows) |r| {
            const x = ch.v(r, 0);
            if (std.math.isNan(x)) continue;
            const px = box.x + (if (ch.rows > 1) @as(f32, @floatFromInt(r)) / @as(f32, @floatFromInt(ch.rows - 1)) else 0.5) * box.w;
            const py = box.y + box.h - @as(f32, @floatCast((x - lo) / (hi - lo))) * box.h;
            pts.append(p.gpa, .{ px, py }) catch {};
            if (p.hovering(.{ .x = box.x - 6 * s, .y = plot.y, .w = box.w + 12 * s, .h = plot.h })) {
                const d = @abs(px - p.mouse[0]);
                if (d < best) {
                    best = d;
                    hot = r;
                }
            }
        }
        const up = last >= first;
        const col = if (up) p.th.green else p.th.red;
        p.polyline(pts.items, 1.8 * s, col);
        if (pts.items.len > 0) {
            const q = pts.items[pts.items.len - 1];
            p.dot(q[0], q[1], 3 * s, col);
        }
        p.text(big, plot.x + plot.w - right + 10 * s, plot.y + plot.h / 2 + 2 * s, fm, 15 * s, p.th.fg, 0, right);
        if (!std.math.isNan(first) and first != 0) {
            var cb: [32]u8 = undefined;
            const pct = (last - first) / @abs(first) * 100;
            const txt = std.fmt.bufPrint(&cb, "{s}{d:.1}%", .{ if (pct >= 0) "+" else "", pct }) catch "";
            p.text(txt, plot.x + plot.w - right + 10 * s + bw + 6 * s, plot.y + plot.h / 2 + 2 * s, fr, 10 * s, col, 0, right - bw);
        }
        if (hot) |r| p.tipRow(ch, r);
    }
};

test "parse shapes" {
    const gpa = std.testing.allocator;
    var ch = Chart.init(gpa);
    defer ch.deinit();
    ch.parse("Rent: 1200\nFood: 450\nFun: 200", .{});
    try std.testing.expectEqual(Type.bar, ch.kind);
    try std.testing.expectEqual(@as(usize, 3), ch.rows);
    try std.testing.expectEqual(@as(f64, 450), ch.v(1, 0));
    ch.parse("line Weight\n2026-11-01  82.4\n2026-11-08  81.9", .{});
    try std.testing.expectEqual(Type.line, ch.kind);
    try std.testing.expectEqualStrings("Weight", ch.title);
    try std.testing.expectEqual(@as(usize, 2), ch.days.len);
    ch.parse("month, sales, costs\nJan, 10, 4\nFeb, 12, 5", .{});
    try std.testing.expectEqual(@as(usize, 2), ch.cols);
    try std.testing.expectEqualStrings("costs", ch.names[1]);
    ch.parse("Read: 3/10\nRun: 5/5", .{});
    try std.testing.expectEqual(Type.progress, ch.kind);
    try std.testing.expectEqual(@as(f64, 10), ch.totals[0]);
    ch.parse("| a | 40% |\n|---|---|\n| b | 60% |", .{});
    try std.testing.expectEqual(Type.pie, ch.kind);
    ch.parse("1 2\n2 4\n3 7", .{});
    try std.testing.expectEqual(Type.scatter, ch.kind);
    try std.testing.expectEqual(@as(i32, 0), parseDate("1970-01-01").?);
    const c = civil(parseDate("2026-12-12").?);
    try std.testing.expectEqual(@as(i32, 12), c.d);
    var b: [32]u8 = undefined;
    try std.testing.expectEqualStrings("1500", fmtNum(&b, 1500));
    try std.testing.expectEqualStrings("12.5k", fmtNum(&b, 12500));
    try std.testing.expectEqualStrings("2.5", fmtNum(&b, 2.5));
    try std.testing.expectEqual(@as(f64, 1234), parseNum("1,234").?.v);
    try std.testing.expectEqual(@as(f64, -12), parseNum("-$12").?.v);
}
