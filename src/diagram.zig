//! Diagrams: lines of text in a chart block that draw themselves, live as you type.
//!
//!     flow Sign-up                 a flowchart (Mermaid "graph TD" / "flowchart LR" too)
//!     Visit -> Form -> Check{Valid?}
//!     Check -> Welcome: yes
//!     Check -> Form: no
//!
//! Kinds: flow (layered graph), tree (org chart), mind (mind map), seq (messages between
//! people or parts), sankey (flows with amounts), timeline, gantt. Edges: "A -> B", "A -.-> B"
//! (dashed), "A ==> B" (thick), "A --- B" (no head), "A <- B", labels as "A -> B: label",
//! "A -->|label| B" or "A -- label --> B", fan-out as "A & B -> C". Node shapes: id[box],
//! id(round), id{decision}, id((circle)), id([pill]). Trees and mind maps also read an
//! indented outline. Options after the kind word: LR (left to right), sketch (hand-drawn).
//!
//! Layout runs once per edit of the block (in the chart's arena); drawing only maps points
//! to pixels, so a frame costs microseconds.
const std = @import("std");
const chart = @import("chart.zig");
const font = @import("font.zig");
const gl = @import("gl.zig");
const theme = @import("theme.zig");
const sys = @import("sys.zig");

const Color = theme.Color;
const Allocator = std.mem.Allocator;
const Pt = [2]f32;

pub const Kind = enum { flow, tree, mind, seq, sankey, timeline, gantt, class, er, state };

pub const Shape = enum(u8) { box, round, diamond, circle, pill, plain, dot, enddot };

pub const Mark = enum(u8) { none, arrow, triangle, diamond, odiamond, one_one, zero_one, one_many, zero_many };

pub const flag_done: u8 = 1;
pub const flag_crit: u8 = 2;
pub const flag_active: u8 = 4;
pub const flag_milestone: u8 = 8;

pub const Node = struct {
    id: []const u8,
    label: []const u8,
    lines: []const []const u8 = &.{},
    shape: Shape = .box,
    group: u16 = 0,
    /// centre and size, in points
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 0,
    h: f32 = 0,
    layer: u16 = 0,
    pos: f32 = 0,
    parent: ?u16 = null,
    depth: u16 = 0,
    branch: u16 = 0,
    side: f32 = 1,
    value: f64 = 0,
    /// timeline: the texts of a period; gantt: days, flags
    texts: []const []const u8 = &.{},
    d0: i32 = 0,
    d1: i32 = 0,
    flags: u8 = 0,
    moved: bool = false,
    pin_dx: f32 = 0,
    pin_dy: f32 = 0,
    record: bool = false,
    split: u16 = 0,
    stereo: []const u8 = "",
};

const Pin = struct { id: []const u8, dx: f32, dy: f32 };

pub fn parsePin(ln: []const u8) ?Pin {
    if (!std.mem.startsWith(u8, ln, "pin ")) return null;
    const rest = trim(ln[4..]);
    const sp2 = std.mem.lastIndexOfScalar(u8, rest, ' ') orelse return null;
    const dy = std.fmt.parseFloat(f32, rest[sp2 + 1 ..]) catch return null;
    const head_part = trim(rest[0..sp2]);
    const sp1 = std.mem.lastIndexOfScalar(u8, head_part, ' ') orelse return null;
    const dx = std.fmt.parseFloat(f32, head_part[sp1 + 1 ..]) catch return null;
    const id = trim(head_part[0..sp1]);
    if (id.len == 0) return null;
    return .{ .id = id, .dx = dx, .dy = dy };
}

pub fn pinnable(k: Kind) bool {
    return switch (k) {
        .flow, .tree, .mind, .class, .er, .state => true,
        else => false,
    };
}

pub fn scaleOf(dg: *const Diagram, area: gl.Rect, s: f32) f32 {
    return fitK(dg, area.w, s) * s;
}

pub fn nodeAt(dg: *const Diagram, area: gl.Rect, s: f32, x: f32, y: f32) ?usize {
    switch (dg.kind) {
        .flow, .tree, .mind, .seq, .class, .er, .state => {},
        else => return null,
    }
    const k = scaleOf(dg, area, s);
    const ox = area.x + (dg.w * -k + area.w) / 2;
    const oy = area.y + 4 * s;
    var i = dg.nodes.len;
    while (i > 0) {
        i -= 1;
        const nd = dg.nodes[i];
        const rx = ox + (nd.x - nd.w / 2) * k;
        const ry = oy + (nd.y - nd.h / 2) * k;
        if (x >= rx and x <= rx + nd.w * k and y >= ry and y <= ry + nd.h * k) return i;
    }
    return null;
}

pub const Edge = struct {
    a: u16,
    b: u16,
    label: []const u8 = "",
    dashed: bool = false,
    thick: bool = false,
    head: bool = true,
    both: bool = false,
    note: bool = false,
    value: f64 = 1,
    /// reversed to break a cycle (flow and sankey)
    back: bool = false,
    /// flow: port offsets at each end; seq: row y; sankey: offsets in the node stacks
    ya: f32 = 0,
    yb: f32 = 0,
    ma: Mark = .none,
    mb: Mark = .none,
    ca: []const u8 = "",
    cb: []const u8 = "",
};

pub const Diagram = struct {
    kind: Kind = .flow,
    across: bool = false,
    sketch: bool = false,
    /// read from an indented outline (no arrows)
    outline: bool = false,
    has_values: bool = false,
    title: []const u8 = "",
    nodes: []Node = &.{},
    edges: []Edge = &.{},
    groups: []const []const u8 = &.{},
    /// laid-out size in points (0 width: fills the block's width)
    w: f32 = 0,
    h: f32 = 0,
    layers: u16 = 0,
    label_w: f32 = 0,
    day0: i32 = 0,
    day1: i32 = 0,
    today: i32 = 0,
    max_texts: usize = 0,

    /// Kinds the same text can be drawn as, in the order the chip cycles through them.
    pub fn kinds(dg: *const Diagram, out: *[8]Kind) []Kind {
        var n: usize = 0;
        const list: []const Kind = switch (dg.kind) {
            .timeline => &.{.timeline},
            .gantt => &.{.gantt},
            .class => &.{.class},
            .er => &.{.er},
            .state => &.{.state},
            else => if (dg.outline) &.{ .mind, .tree, .flow } else if (dg.has_values) &.{ .sankey, .flow, .tree, .seq } else &.{ .flow, .tree, .mind, .seq, .sankey },
        };
        for (list) |k| {
            out[n] = k;
            n += 1;
        }
        return out[0..n];
    }

    /// Height in pixels for a content width in pixels (`s`: pixels per point).
    pub fn height(dg: *const Diagram, width: f32, s: f32) f32 {
        if (dg.nodes.len == 0) return 60 * s;
        return switch (dg.kind) {
            .flow, .tree, .mind, .seq, .class, .er, .state => dg.h * s * fitK(dg, width, s) + 8 * s,
            .sankey => sankey_h * s + 16 * s,
            .timeline => timelineH(dg, width, s),
            .gantt => (26 + @as(f32, @floatFromInt(dg.nodes.len + dg.groups.len)) * gantt_row + 10) * s,
        };
    }
};

const label_size: f32 = 10.5;
const small_size: f32 = 9;
const line_h: f32 = 14;
const max_nodes = 400;
const max_edges = 1000;
const sankey_h: f32 = 240;
const gantt_row: f32 = 22;

fn fitK(dg: *const Diagram, width: f32, s: f32) f32 {
    if (dg.w <= 0) return 1;
    return std.math.clamp(width / (dg.w * s), 0.3, 1);
}

fn timelineAcross(dg: *const Diagram, width: f32, s: f32) bool {
    return @as(f32, @floatFromInt(dg.nodes.len)) * 96 * s <= width;
}

fn timelineH(dg: *const Diagram, width: f32, s: f32) f32 {
    const texts: f32 = @floatFromInt(@max(dg.max_texts, 1));
    if (timelineAcross(dg, width, s)) return (2 * (22 + texts * 13 + 8) + 24) * s;
    var h: f32 = 10;
    for (dg.nodes) |n| h += 22 + @as(f32, @floatFromInt(@max(n.texts.len, 1))) * 14;
    return h * s;
}

// ------------------------------------------------------------ text measure

const Measure = struct {
    fonts: ?*font.Fonts,
    line: font.Line = .{},

    fn width(m: *Measure, str: []const u8, size: f32) f32 {
        const f = m.fonts orelse return @as(f32, @floatFromInt(std.unicode.utf8CountCodepoints(str) catch str.len)) * size * 0.56;
        m.line.set(f, str, f.fileForWeight(.sans, .medium), size);
        return m.line.width;
    }

    fn deinit(m: *Measure) void {
        if (m.fonts) |f| m.line.deinit(f.gpa);
    }
};

/// Splits a label into lines: at "\n" and "<br>", then by words to fit `max_w` (4 lines at most).
fn wrapLabel(al: Allocator, m: *Measure, label: []const u8, max_w: f32) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var rest = label;
    while (rest.len > 0 and out.items.len < 4) {
        // the next explicit break
        var cut = rest.len;
        var skip: usize = 0;
        for ([_][]const u8{ "\\n", "<br>", "<br/>", "<br />" }) |mk| if (std.mem.indexOf(u8, rest, mk)) |k| if (k < cut) {
            cut = k;
            skip = mk.len;
        };
        const part = std.mem.trim(u8, rest[0..cut], " ");
        rest = if (cut + skip <= rest.len) rest[cut + skip ..] else "";
        if (part.len == 0) continue;
        var start: usize = 0;
        var last_fit: usize = 0;
        var i: usize = 0;
        while (i <= part.len) : (i += 1) {
            if (i < part.len and part[i] != ' ') continue;
            if (i <= start) continue;
            if (m.width(part[start..i], label_size) <= max_w or last_fit <= start) {
                last_fit = i;
            } else {
                try out.append(al, part[start..last_fit]);
                if (out.items.len == 4) return out.items;
                start = last_fit + 1;
                while (start < part.len and part[start] == ' ') start += 1;
                last_fit = @max(i, start);
            }
        }
        if (start < part.len) try out.append(al, part[start..]);
    }
    if (out.items.len == 0) try out.append(al, label);
    return out.items;
}

fn sizeNode(al: Allocator, m: *Measure, n: *Node, max_w: f32) !void {
    n.lines = try wrapLabel(al, m, n.label, max_w);
    var tw: f32 = 0;
    for (n.lines) |ln| tw = @max(tw, m.width(ln, label_size));
    const th: f32 = @as(f32, @floatFromInt(n.lines.len)) * line_h;
    switch (n.shape) {
        .box, .round => {
            n.w = @max(tw + 24, 48);
            n.h = th + 14;
        },
        .pill => {
            n.w = @max(tw + 30, 52);
            n.h = th + 14;
        },
        .plain => {
            n.w = tw + 8;
            n.h = th + 8;
        },
        .diamond => {
            n.w = @max(tw * 1.45 + 26, 64);
            n.h = th * 1.6 + 24;
        },
        .circle => {
            const d = @max(@max(tw + 22, th + 22), 40);
            n.w = d;
            n.h = d;
        },
        .dot => {
            n.w = 16;
            n.h = 16;
        },
        .enddot => {
            n.w = 20;
            n.h = 20;
        },
    }
}

const rec_row: f32 = 15;
const rec_size: f32 = 9.5;

fn recordHead(nd: Node) f32 {
    return if (nd.stereo.len > 0) 34 else 24;
}

fn sizeRecord(m: *Measure, n: *Node) void {
    n.lines = &.{};
    var w = m.width(n.label, label_size) * 1.08 + 26;
    if (n.stereo.len > 0) w = @max(w, m.width(n.stereo, small_size) + 34);
    for (n.texts) |t| w = @max(w, m.width(t, rec_size) + 22);
    n.w = std.math.clamp(w, 72, 280);
    const rows: f32 = @floatFromInt(n.texts.len);
    const divided = n.split > 0 and n.split < n.texts.len;
    n.h = recordHead(n.*) + rows * rec_row + (if (n.texts.len > 0) @as(f32, 8) else 0) + (if (divided) @as(f32, 6) else 0);
}

// ------------------------------------------------------------ parsing

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\r");
}

const Arrow = struct { start: usize, end: usize, dashed: bool = false, thick: bool = false, head: bool = false, rev: bool = false, label: []const u8 = "", dashes: usize = 0 };

/// An arrow starting at ln[i]: "->", "-->", "==>", "-.->", "---", "<-", "<->", "->>".
fn arrowAt(ln: []const u8, i: usize) ?Arrow {
    var j = i;
    var rev = false;
    if (ln[j] == '<') {
        rev = true;
        j += 1;
    }
    const b0 = j;
    var dashes: usize = 0;
    var a: Arrow = .{ .start = i, .end = i };
    while (j < ln.len and (ln[j] == '-' or ln[j] == '=' or ln[j] == '.')) : (j += 1) {
        if (ln[j] == '.') a.dashed = true else dashes += 1;
        if (ln[j] == '=') a.thick = true;
    }
    const body = j - b0;
    while (j < ln.len and ln[j] == '>') : (j += 1) a.head = true;
    // Mermaid's async message "A-)B"
    if (!a.head and j < ln.len and ln[j] == ')' and dashes >= 1) {
        a.head = true;
        j += 1;
    }
    a.dashes = dashes;
    if (dashes == 0 or body == 0 or ln[b0] == '.') return null;
    if (body < 2 and !a.head and !rev) return null;
    // "-->" with two dashes reads as dashed in our own syntax (Mermaid's "-->" is solid)
    a.end = j;
    a.rev = rev;
    return a;
}

fn nextArrow(ln: []const u8, from: usize) ?Arrow {
    var depth: i32 = 0;
    var i = from;
    while (i < ln.len) : (i += 1) {
        const ch = ln[i];
        if (ch == '[' or ch == '(' or ch == '{') depth += 1 else if ((ch == ']' or ch == ')' or ch == '}') and depth > 0) depth -= 1 else if (depth == 0 and (ch == '-' or ch == '=' or ch == '<')) {
            if (arrowAt(ln, i)) |a| return a;
        }
    }
    return null;
}

const Split = struct { id: []const u8, label: []const u8, shape: Shape, explicit: bool };

/// "id[Label]" and friends; a token with spaces before any bracket is a plain label.
fn splitNode(tok: []const u8) Split {
    var k: usize = 0;
    while (k < tok.len and std.mem.indexOfScalar(u8, "[({>", tok[k]) == null) k += 1;
    const plain: Split = .{ .id = tok, .label = unquote(tok), .shape = .box, .explicit = false };
    if (k == tok.len) return plain;
    const id = trim(tok[0..k]);
    if (std.mem.indexOfScalar(u8, id, ' ') != null) return plain;
    const rest = tok[k..];
    const forms = [_]struct { o: []const u8, c: []const u8, s: Shape }{
        .{ .o = "((", .c = "))", .s = .circle },  .{ .o = "([", .c = "])", .s = .pill },
        .{ .o = "[(", .c = ")]", .s = .round },   .{ .o = "[[", .c = "]]", .s = .box },
        .{ .o = "{{", .c = "}}", .s = .diamond }, .{ .o = "{", .c = "}", .s = .diamond },
        .{ .o = "(", .c = ")", .s = .round },     .{ .o = "[", .c = "]", .s = .box },
        .{ .o = ">", .c = "]", .s = .box },
    };
    for (forms) |f| {
        if (rest.len >= f.o.len + f.c.len and std.mem.startsWith(u8, rest, f.o) and std.mem.endsWith(u8, rest, f.c)) {
            const inner = unquote(trim(rest[f.o.len .. rest.len - f.c.len]));
            return .{ .id = if (id.len > 0) id else inner, .label = if (inner.len > 0) inner else id, .shape = f.s, .explicit = true };
        }
    }
    return plain;
}

fn unquote(s: []const u8) []const u8 {
    if (s.len >= 2 and s[0] == '"' and s[s.len - 1] == '"') return s[1 .. s.len - 1];
    return s;
}

fn isNumber(s: []const u8) ?f64 {
    const t = trim(s);
    if (t.len == 0) return null;
    var buf: [32]u8 = undefined;
    var n: usize = 0;
    for (t) |ch| {
        if (ch == ',' or ch == '_') continue;
        if (n == buf.len) return null;
        buf[n] = ch;
        n += 1;
    }
    return std.fmt.parseFloat(f64, buf[0..n]) catch null;
}

/// ':' that separates a label: followed by a space or the end, or with a space before it
/// (so "10:30" stays whole).
fn labelColon(s: []const u8) ?usize {
    var depth: i32 = 0;
    for (s, 0..) |ch, i| {
        if (ch == '[' or ch == '(' or ch == '{') depth += 1 else if ((ch == ']' or ch == ')' or ch == '}') and depth > 0) depth -= 1 else if (ch == ':' and depth == 0) {
            if (i + 1 == s.len or s[i + 1] == ' ' or (i > 0 and s[i - 1] == ' ')) return i;
        }
    }
    return null;
}

const ignored_words = [_][]const u8{
    "style",        "classdef", "class",      "linkstyle",  "click",    "loop",  "alt", "else",       "opt",        "par",      "and",
    "rect",         "activate", "deactivate", "autonumber", "critical", "break", "box", "dateformat", "axisformat", "excludes", "todaymarker",
    "tickinterval", "acctitle", "accdescr",   "weekday",
};

const Parser = struct {
    al: Allocator,
    nodes: std.ArrayList(Node) = .empty,
    edges: std.ArrayList(Edge) = .empty,
    groups: std.ArrayList([]const u8) = .empty,
    ids: std.StringHashMapUnmanaged(u16) = .empty,
    group: u16 = 0,
    title: []const u8 = "",
    across: ?bool = null,
    has_values_seen: bool = false,
    pins: std.ArrayList(Pin) = .empty,
    members: std.ArrayList(std.ArrayList([]const u8)) = .empty,

    fn node(p: *Parser, tok_in: []const u8) !?u16 {
        var tok = trim(tok_in);
        if (std.mem.indexOf(u8, tok, ":::")) |k| tok = trim(tok[0..k]);
        while (tok.len > 0 and (tok[0] == '+' or tok[0] == '-')) tok = trim(tok[1..]);
        if (tok.len == 0) return null;
        const sp = splitNode(tok);
        if (p.ids.get(sp.id)) |ix| {
            if (sp.explicit) {
                p.nodes.items[ix].label = sp.label;
                p.nodes.items[ix].shape = sp.shape;
            }
            return ix;
        }
        if (p.nodes.items.len >= max_nodes) return null;
        const ix: u16 = @intCast(p.nodes.items.len);
        try p.nodes.append(p.al, .{ .id = sp.id, .label = sp.label, .shape = sp.shape, .group = p.group });
        try p.ids.put(p.al, sp.id, ix);
        return ix;
    }

    fn edge(p: *Parser, e: Edge) !void {
        if (p.edges.items.len >= max_edges) return;
        try p.edges.append(p.al, e);
    }

    fn memberOf(p: *Parser, ix: u16, text: []const u8) !void {
        while (p.members.items.len <= ix) try p.members.append(p.al, .empty);
        try p.members.items[ix].append(p.al, text);
    }

    fn finishRecords(p: *Parser, kind: Kind) !void {
        for (p.nodes.items, 0..) |*nd, i| {
            if (kind != .state) nd.record = true;
            if (i >= p.members.items.len) continue;
            const list = p.members.items[i].items;
            if (list.len == 0) continue;
            nd.record = true;
            const out = try p.al.alloc([]const u8, list.len);
            var n: usize = 0;
            if (kind == .class) {
                for (list) |m| {
                    if (std.mem.indexOfScalar(u8, m, '(') == null) {
                        out[n] = m;
                        n += 1;
                    }
                }
                nd.split = @intCast(n);
                for (list) |m| {
                    if (std.mem.indexOfScalar(u8, m, '(') != null) {
                        out[n] = m;
                        n += 1;
                    }
                }
            } else {
                @memcpy(out, list);
                nd.split = @intCast(list.len);
            }
            nd.texts = out;
        }
    }

    /// Mermaid and common lines that set something or mean nothing to the drawing.
    fn meta(p: *Parser, ln: []const u8) bool {
        var w = std.mem.tokenizeAny(u8, ln, " \t:");
        const w0 = w.next() orelse return true;
        var low: [16]u8 = undefined;
        if (w0.len > low.len) return false;
        const lw = std.ascii.lowerString(&low, w0);
        if (std.mem.eql(u8, lw, "title")) {
            if (p.title.len == 0) p.title = trim(ln[w0.len..]);
            return true;
        }
        if (std.mem.eql(u8, lw, "direction")) {
            const d = trim(ln[w0.len..]);
            p.across = std.ascii.eqlIgnoreCase(d, "LR") or std.ascii.eqlIgnoreCase(d, "RL");
            return true;
        }
        if (std.mem.eql(u8, lw, "subgraph") or std.mem.eql(u8, lw, "section")) {
            var name = trim(ln[w0.len..]);
            if (std.mem.indexOfScalar(u8, name, '[')) |k| if (std.mem.lastIndexOfScalar(u8, name, ']')) |e| if (e > k) {
                name = name[k + 1 .. e];
            };
            p.groups.append(p.al, unquote(name)) catch {};
            p.group = @intCast(p.groups.items.len);
            return true;
        }
        if (std.mem.eql(u8, lw, "end")) {
            p.group = 0;
            return true;
        }
        for (ignored_words) |iw| if (std.mem.eql(u8, lw, iw)) return true;
        return false;
    }

    /// "A -> B -> C: label"; false when the line has no arrow.
    fn edgeLine(p: *Parser, ln: []const u8, kind: Kind) !bool {
        var toks: [17][]const u8 = undefined;
        var arrows: [16]Arrow = undefined;
        var na: usize = 0;
        var depth: i32 = 0;
        var quote = false;
        var seg0: usize = 0;
        var i: usize = 0;
        while (i < ln.len) {
            const ch = ln[i];
            if (ch == '"') {
                quote = !quote;
                i += 1;
                continue;
            }
            if (!quote) {
                if (ch == '[' or ch == '(' or ch == '{') {
                    depth += 1;
                } else if ((ch == ']' or ch == ')' or ch == '}') and depth > 0) {
                    depth -= 1;
                } else if (depth == 0 and (ch == '-' or ch == '=' or ch == '<') and na < 16) {
                    if (arrowAt(ln, i)) |a0| {
                        var a = a0;
                        // "A -- label --> B"
                        if (!a.head and !a.rev and a.end - a.start == 2) if (nextArrow(ln, a.end)) |b| if (b.head or b.end - b.start >= 3) {
                            const lab = trim(ln[a.end..b.start]);
                            if (lab.len > 0) {
                                a.label = lab;
                                a.end = b.end;
                                a.head = b.head;
                                a.dashed = a.dashed or b.dashed;
                                a.thick = a.thick or b.thick;
                            }
                        };
                        // "A -->|label| B"
                        var k = a.end;
                        while (k < ln.len and ln[k] == ' ') k += 1;
                        if (k < ln.len and ln[k] == '|') if (std.mem.indexOfScalarPos(u8, ln, k + 1, '|')) |e| {
                            a.label = trim(ln[k + 1 .. e]);
                            a.end = e + 1;
                        };
                        toks[na] = ln[seg0..i];
                        arrows[na] = a;
                        na += 1;
                        i = a.end;
                        seg0 = i;
                        continue;
                    }
                }
            }
            i += 1;
        }
        if (na == 0) return false;
        toks[na] = ln[seg0..];
        // a label after the last node: "B: label" (a number there is an amount)
        var tail_label: []const u8 = "";
        var tail_value: ?f64 = null;
        if (labelColon(toks[na])) |k| {
            tail_label = trim(toks[na][k + 1 ..]);
            toks[na] = toks[na][0..k];
            tail_value = isNumber(tail_label);
        } else if (kind == .sankey) {
            const t = trim(toks[na]);
            if (std.mem.lastIndexOfScalar(u8, t, ' ')) |k| if (isNumber(t[k + 1 ..])) |v| {
                tail_value = v;
                toks[na] = t[0..k];
            };
        }
        for (0..na) |ai| {
            const a = arrows[ai];
            var lhs: [8]u16 = undefined;
            var rhs: [8]u16 = undefined;
            const nl = try p.nodeList(toks[ai], &lhs);
            const nr = try p.nodeList(toks[ai + 1], &rhs);
            const last = ai + 1 == na;
            var label = a.label;
            if (last and label.len == 0 and tail_value == null) label = tail_label;
            for (lhs[0..nl]) |x| for (rhs[0..nr]) |y| {
                // in a sequence "-->>" is a reply, drawn dashed
                const dashed = a.dashed or (kind == .seq and a.dashes >= 2 and !a.thick);
                var e: Edge = .{ .a = x, .b = y, .label = label, .dashed = dashed, .thick = a.thick, .head = a.head or a.rev, .both = a.rev and a.head };
                if (a.rev and !a.head) {
                    e.a = y;
                    e.b = x;
                }
                if (last) if (tail_value) |v| {
                    e.value = v;
                    p.has_values_seen = true;
                };
                try p.edge(e);
            };
        }
        return true;
    }

    fn nodeList(p: *Parser, tok: []const u8, out: *[8]u16) !usize {
        var n: usize = 0;
        var it = std.mem.splitScalar(u8, tok, '&');
        while (it.next()) |part| {
            if (n == out.len) break;
            if (try p.node(part)) |ix| {
                out[n] = ix;
                n += 1;
            }
        }
        return n;
    }

    /// Sequence extras: "participant A as Alice", "Note over A,B: text".
    fn seqLine(p: *Parser, ln: []const u8) !bool {
        var w = std.mem.tokenizeAny(u8, ln, " \t");
        const w0 = w.next() orelse return true;
        if (std.ascii.eqlIgnoreCase(w0, "participant") or std.ascii.eqlIgnoreCase(w0, "actor")) {
            const rest = trim(ln[w0.len..]);
            if (std.ascii.findIgnoreCase(rest, " as ")) |k| {
                const ix = try p.node(rest[0..k]) orelse return true;
                p.nodes.items[ix].label = trim(rest[k + 4 ..]);
            } else _ = try p.node(rest);
            return true;
        }
        if (std.ascii.eqlIgnoreCase(w0, "note")) {
            const colon = std.mem.indexOfScalar(u8, ln, ':') orelse return true;
            var who = trim(ln[w0.len..colon]);
            for ([_][]const u8{ "over ", "right of ", "left of " }) |pre| if (std.ascii.startsWithIgnoreCase(who, pre)) {
                who = trim(who[pre.len..]);
            };
            var it = std.mem.splitScalar(u8, who, ',');
            const a = try p.node(it.next() orelse "") orelse return true;
            const b = if (it.next()) |second| try p.node(second) orelse a else a;
            try p.edge(.{ .a = a, .b = b, .label = trim(ln[colon + 1 ..]), .note = true, .head = false });
            return true;
        }
        return false;
    }
};

/// Is this text a diagram (when the chart block has no type word)? Arrows on most lines.
pub fn detect(body: []const u8) bool {
    var lines = std.mem.splitScalar(u8, body, '\n');
    var with: usize = 0;
    var total: usize = 0;
    while (lines.next()) |raw| {
        const ln = trim(raw);
        if (ln.len == 0 or std.mem.startsWith(u8, ln, "//") or std.mem.startsWith(u8, ln, "%%")) continue;
        total += 1;
        if (nextArrow(ln, 0)) |a| if (a.start > 0 and a.end < ln.len) {
            with += 1;
        };
    }
    return with > 0 and with * 2 >= total;
}

/// Options on the type line ("LR sketch My title"): returns the title.
fn options(dg: *Diagram, text: []const u8) []const u8 {
    var rest = trim(text);
    while (rest.len > 0) {
        const sp = std.mem.indexOfAny(u8, rest, " \t") orelse rest.len;
        const w = rest[0..sp];
        var used = true;
        if (std.ascii.eqlIgnoreCase(w, "LR") or std.ascii.eqlIgnoreCase(w, "RL") or std.ascii.eqlIgnoreCase(w, "across") or std.ascii.eqlIgnoreCase(w, "right")) {
            dg.across = true;
        } else if (std.ascii.eqlIgnoreCase(w, "TD") or std.ascii.eqlIgnoreCase(w, "TB") or std.ascii.eqlIgnoreCase(w, "BT") or std.ascii.eqlIgnoreCase(w, "down")) {
            dg.across = false;
        } else if (std.ascii.eqlIgnoreCase(w, "sketch") or std.ascii.eqlIgnoreCase(w, "hand") or std.ascii.eqlIgnoreCase(w, "rough")) {
            dg.sketch = true;
        } else used = false;
        if (!used) break;
        rest = trim(rest[sp..]);
    }
    return rest;
}

/// Reads and lays out a diagram. `spec`: the kind the block names (null: decide from text).
pub fn build(al: Allocator, spec: ?Kind, opts: []const u8, body_in: []const u8, fonts: ?*font.Fonts) !Diagram {
    var dg: Diagram = .{};
    dg.title = options(&dg, opts);
    // found by its arrows (no type word): a first line without an arrow is the title
    var body = body_in;
    if (spec == null) {
        const nl = std.mem.indexOfScalar(u8, body, '\n') orelse body.len;
        const first = trim(body[0..nl]);
        if (first.len > 0 and nextArrow(first, 0) == null and std.mem.indexOfAny(u8, first, "[({") == null) {
            dg.title = options(&dg, first);
            body = if (nl < body.len) body[nl + 1 ..] else "";
        }
    }
    var p: Parser = .{ .al = al };
    var m: Measure = .{ .fonts = fonts };
    defer m.deinit();
    var kind = spec orelse .flow;
    var any_arrow = false;
    {
        var lines = std.mem.splitScalar(u8, body, '\n');
        while (lines.next()) |raw| if (nextArrow(raw, 0) != null) {
            any_arrow = true;
            break;
        };
    }
    dg.today = chart.dayOf(sys.wallMs());
    switch (kind) {
        .timeline => try parseTimeline(&p, body),
        .gantt => try parseGantt(&p, body, &dg),
        .class => try parseClass(&p, body),
        .er => try parseEr(&p, body),
        .state => try parseState(&p, body),
        else => {
            var lines = std.mem.splitScalar(u8, body, '\n');
            var stack: [64]struct { ind: u32, ix: u16 } = undefined;
            var sn: usize = 0;
            while (lines.next()) |raw| {
                const ln = trim(raw);
                if (ln.len == 0 or std.mem.startsWith(u8, ln, "//") or std.mem.startsWith(u8, ln, "%%") or std.mem.startsWith(u8, ln, "::")) continue;
                if (parsePin(ln)) |pn| {
                    try p.pins.append(al, pn);
                    continue;
                }
                if (kind == .seq and try p.seqLine(ln)) continue;
                if (any_arrow) {
                    if (try p.edgeLine(ln, kind)) continue;
                    if (p.meta(ln)) continue;
                    // a CSV flow "a,b,10" (Mermaid sankey)
                    var it = std.mem.splitScalar(u8, ln, ',');
                    const c0 = it.next() orelse continue;
                    if (it.next()) |c1| if (it.next()) |c2| if (isNumber(c2)) |v| {
                        const a = try p.node(c0) orelse continue;
                        const b = try p.node(c1) orelse continue;
                        try p.edge(.{ .a = a, .b = b, .value = v });
                        p.has_values_seen = true;
                        continue;
                    };
                    _ = try p.node(ln);
                    continue;
                }
                if (p.meta(ln)) continue;
                // sankey CSV without arrows
                if (std.mem.count(u8, ln, ",") == 2) {
                    var it = std.mem.splitScalar(u8, ln, ',');
                    const c0 = it.next().?;
                    const c1 = it.next().?;
                    if (isNumber(it.next().?)) |v| {
                        const a = try p.node(c0) orelse continue;
                        const b = try p.node(c1) orelse continue;
                        try p.edge(.{ .a = a, .b = b, .value = v });
                        p.has_values_seen = true;
                        if (spec == null) kind = .sankey;
                        continue;
                    }
                }
                // an outline: indentation makes children
                dg.outline = true;
                var ind: u32 = 0;
                var k: usize = 0;
                while (k < raw.len and (raw[k] == ' ' or raw[k] == '\t')) : (k += 1) ind += if (raw[k] == '\t') 4 else 1;
                var t = ln;
                for ([_][]const u8{ "- ", "* ", "+ ", "• " }) |b| if (std.mem.startsWith(u8, t, b)) {
                    t = trim(t[b.len..]);
                };
                if (t.len > 2 and std.ascii.isDigit(t[0])) if (std.mem.indexOf(u8, t[0..@min(t.len, 4)], ". ")) |dot| {
                    t = trim(t[dot + 2 ..]);
                };
                if (t.len == 0 or p.nodes.items.len >= max_nodes) continue;
                const sp = splitNode(t);
                const ix: u16 = @intCast(p.nodes.items.len);
                try p.nodes.append(al, .{ .id = sp.id, .label = sp.label, .shape = if (sp.explicit) sp.shape else .box, .group = p.group });
                while (sn > 0 and stack[sn - 1].ind >= ind) sn -= 1;
                if (sn > 0) {
                    p.nodes.items[ix].parent = stack[sn - 1].ix;
                    try p.edge(.{ .a = stack[sn - 1].ix, .b = ix });
                }
                if (sn < stack.len) {
                    stack[sn] = .{ .ind = ind, .ix = ix };
                    sn += 1;
                }
            }
        },
    }
    if (kind == .class or kind == .er or kind == .state) try p.finishRecords(kind);
    dg.kind = kind;
    dg.nodes = p.nodes.items;
    dg.edges = p.edges.items;
    dg.groups = p.groups.items;
    dg.has_values = p.has_values_seen;
    if (p.title.len > 0 and dg.title.len == 0) dg.title = p.title;
    if (p.across) |ac| dg.across = ac;
    if (dg.nodes.len == 0) return dg;
    switch (kind) {
        .flow => {
            for (dg.nodes) |*n| try sizeNode(al, &m, n, 150);
            try layFlow(al, &dg);
        },
        .tree => {
            for (dg.nodes) |*n| try sizeNode(al, &m, n, 140);
            try layTree(al, &dg);
        },
        .mind => try layMind(al, &dg, &m),
        .seq => try laySeq(al, &dg, &m),
        .class, .er, .state => {
            for (dg.nodes) |*n| {
                if (n.record) sizeRecord(&m, n) else try sizeNode(al, &m, n, 150);
            }
            try layFlow(al, &dg);
        },
        .sankey => try laySankey(al, &dg, &m),
        .timeline => {
            for (dg.nodes) |n| dg.max_texts = @max(dg.max_texts, n.texts.len);
        },
        .gantt => {
            for (dg.nodes) |n| dg.label_w = @max(dg.label_w, m.width(n.label, label_size));
            for (dg.groups) |g| dg.label_w = @max(dg.label_w, m.width(g, label_size));
        },
    }
    if (pinnable(kind) and p.pins.items.len > 0) {
        var any = false;
        for (p.pins.items) |pn| {
            const ix = p.ids.get(pn.id) orelse continue;
            const nd = &dg.nodes[ix];
            nd.x += pn.dx;
            nd.y += pn.dy;
            nd.pin_dx = pn.dx;
            nd.pin_dy = pn.dy;
            nd.moved = true;
            any = true;
        }
        if (any) normalize(&dg, 8, if (kind == .flow) 40 else 8);
    }
    return dg;
}

fn cleanName(al: Allocator, s_in: []const u8) ![]const u8 {
    var s = trim(s_in);
    if (std.mem.endsWith(u8, s, "{")) s = trim(s[0 .. s.len - 1]);
    if (std.mem.indexOfScalar(u8, s, '~') == null) return s;
    const out = try al.dupe(u8, s);
    var open = true;
    for (out) |*ch| if (ch.* == '~') {
        ch.* = if (open) '<' else '>';
        open = !open;
    };
    return out;
}

fn skipLine(ln: []const u8) bool {
    return ln.len == 0 or std.mem.startsWith(u8, ln, "%%") or std.mem.startsWith(u8, ln, "//");
}

const ClassOp = struct { s: []const u8, ma: Mark = .none, mb: Mark = .none, dashed: bool = false };

const class_ops = [_]ClassOp{
    .{ .s = "<|--", .ma = .triangle },                 .{ .s = "--|>", .mb = .triangle },
    .{ .s = "<|..", .ma = .triangle, .dashed = true }, .{ .s = "..|>", .mb = .triangle, .dashed = true },
    .{ .s = "*--", .ma = .diamond },                   .{ .s = "--*", .mb = .diamond },
    .{ .s = "o--", .ma = .odiamond },                  .{ .s = "--o", .mb = .odiamond },
    .{ .s = "<--", .ma = .arrow },                     .{ .s = "-->", .mb = .arrow },
    .{ .s = "<..", .ma = .arrow, .dashed = true },     .{ .s = "..>", .mb = .arrow, .dashed = true },
    .{ .s = "--" },                                    .{ .s = "..", .dashed = true },
};

fn classOpAt(ln: []const u8) ?struct { at: usize, op: ClassOp } {
    var quote = false;
    for (0..ln.len) |i| {
        if (ln[i] == '"') quote = !quote;
        if (quote) continue;
        for (class_ops) |op| {
            if (!std.mem.startsWith(u8, ln[i..], op.s)) continue;
            if (op.s[0] == 'o' and i > 0 and ln[i - 1] != ' ' and ln[i - 1] != '"') continue;
            const e = i + op.s.len;
            if (op.s[op.s.len - 1] == 'o' and e < ln.len and ln[e] != ' ' and ln[e] != '"') continue;
            return .{ .at = i, .op = op };
        }
    }
    return null;
}

fn quotedTail(s: []const u8) struct { rest: []const u8, q: []const u8 } {
    const t = trim(s);
    if (t.len >= 2 and t[t.len - 1] == '"') if (std.mem.lastIndexOfScalar(u8, t[0 .. t.len - 1], '"')) |k| return .{ .rest = trim(t[0..k]), .q = t[k + 1 .. t.len - 1] };
    return .{ .rest = t, .q = "" };
}

fn quotedHead(s: []const u8) struct { rest: []const u8, q: []const u8 } {
    const t = trim(s);
    if (t.len >= 2 and t[0] == '"') if (std.mem.indexOfScalarPos(u8, t, 1, '"')) |k| return .{ .rest = trim(t[k + 1 ..]), .q = t[1..k] };
    return .{ .rest = t, .q = "" };
}

fn parseClass(p: *Parser, body: []const u8) !void {
    var lines = std.mem.splitScalar(u8, body, '\n');
    var open: ?u16 = null;
    while (lines.next()) |raw| {
        const ln = trim(raw);
        if (skipLine(ln)) continue;
        if (open) |ix| {
            if (ln[0] == '}') {
                open = null;
                continue;
            }
            if (std.mem.startsWith(u8, ln, "<<")) {
                if (std.mem.indexOf(u8, ln, ">>")) |e| p.nodes.items[ix].stereo = trim(ln[2..e]);
                continue;
            }
            try p.memberOf(ix, ln);
            continue;
        }
        if (parsePin(ln)) |pn| {
            try p.pins.append(p.al, pn);
            continue;
        }
        if (std.mem.startsWith(u8, ln, "<<")) {
            const e = std.mem.indexOf(u8, ln, ">>") orelse continue;
            const ix = try p.node(try cleanName(p.al, ln[e + 2 ..])) orelse continue;
            p.nodes.items[ix].stereo = trim(ln[2..e]);
            continue;
        }
        if (classOpAt(ln)) |hit| {
            const left = quotedTail(ln[0..hit.at]);
            var right_all = ln[hit.at + hit.op.s.len ..];
            var label: []const u8 = "";
            if (std.mem.indexOfScalar(u8, right_all, ':')) |k| {
                label = unquote(trim(right_all[k + 1 ..]));
                right_all = right_all[0..k];
            }
            const right = quotedHead(right_all);
            const a = try p.node(try cleanName(p.al, left.rest)) orelse continue;
            const b = try p.node(try cleanName(p.al, right.rest)) orelse continue;
            var e: Edge = .{ .a = a, .b = b, .label = label, .dashed = hit.op.dashed, .head = false, .ma = hit.op.ma, .mb = hit.op.mb, .ca = left.q, .cb = right.q };
            if (e.ma == .none and (e.mb == .triangle or e.mb == .diamond or e.mb == .odiamond)) {
                e = .{ .a = b, .b = a, .label = label, .dashed = hit.op.dashed, .head = false, .ma = hit.op.mb, .mb = .none, .ca = right.q, .cb = left.q };
            }
            try p.edge(e);
            continue;
        }
        if (std.mem.startsWith(u8, ln, "class ")) {
            const rest = trim(ln[6..]);
            const ix = try p.node(try cleanName(p.al, rest)) orelse continue;
            if (std.mem.endsWith(u8, rest, "{")) open = ix;
            continue;
        }
        if (p.meta(ln)) continue;
        if (std.mem.indexOfScalar(u8, ln, ':')) |k| {
            const ix = try p.node(try cleanName(p.al, ln[0..k])) orelse continue;
            try p.memberOf(ix, trim(ln[k + 1 ..]));
            continue;
        }
        _ = try p.node(try cleanName(p.al, ln));
    }
}

fn erCard(s: []const u8, left: bool) ?Mark {
    const pairs = [_]struct { l: []const u8, r: []const u8, m: Mark }{
        .{ .l = "|o", .r = "o|", .m = .zero_one },
        .{ .l = "||", .r = "||", .m = .one_one },
        .{ .l = "}o", .r = "o{", .m = .zero_many },
        .{ .l = "}|", .r = "|{", .m = .one_many },
    };
    for (pairs) |pr| if (std.mem.eql(u8, s, if (left) pr.l else pr.r)) return pr.m;
    return null;
}

fn parseEr(p: *Parser, body: []const u8) !void {
    var lines = std.mem.splitScalar(u8, body, '\n');
    var open: ?u16 = null;
    while (lines.next()) |raw| {
        const ln = trim(raw);
        if (skipLine(ln)) continue;
        if (open) |ix| {
            if (ln[0] == '}') {
                open = null;
                continue;
            }
            var parts: [6][]const u8 = undefined;
            var n: usize = 0;
            var it = std.mem.tokenizeAny(u8, ln, " \t,");
            while (it.next()) |tk| {
                if (tk[0] == '"' or n == parts.len) break;
                parts[n] = tk;
                n += 1;
            }
            if (n >= 2) {
                var buf: std.ArrayList(u8) = .empty;
                try buf.appendSlice(p.al, parts[1]);
                try buf.appendSlice(p.al, "  ");
                try buf.appendSlice(p.al, parts[0]);
                for (parts[2..n]) |k| {
                    try buf.append(p.al, ' ');
                    try buf.appendSlice(p.al, k);
                }
                try p.memberOf(ix, buf.items);
            } else try p.memberOf(ix, ln);
            continue;
        }
        if (parsePin(ln)) |pn| {
            try p.pins.append(p.al, pn);
            continue;
        }
        if (std.mem.endsWith(u8, ln, "{")) {
            open = try p.node(trim(ln[0 .. ln.len - 1]));
            continue;
        }
        var found = false;
        var i: usize = 2;
        while (i + 4 <= ln.len) : (i += 1) {
            const op = ln[i .. i + 2];
            if (!std.mem.eql(u8, op, "--") and !std.mem.eql(u8, op, "..")) continue;
            const ma = erCard(ln[i - 2 .. i], true) orelse continue;
            const mb = erCard(ln[i + 2 .. i + 4], false) orelse continue;
            var rest = ln[i + 4 ..];
            var label: []const u8 = "";
            if (std.mem.indexOfScalar(u8, rest, ':')) |k| {
                label = unquote(trim(rest[k + 1 ..]));
                rest = rest[0..k];
            }
            const a = try p.node(trim(ln[0 .. i - 2])) orelse break;
            const b = try p.node(trim(rest)) orelse break;
            try p.edge(.{ .a = a, .b = b, .label = label, .dashed = op[0] == '.', .head = false, .ma = ma, .mb = mb });
            found = true;
            break;
        }
        if (found) continue;
        if (p.meta(ln)) continue;
        _ = try p.node(ln);
    }
}

fn parseState(p: *Parser, body: []const u8) !void {
    var lines = std.mem.splitScalar(u8, body, '\n');
    var in_note = false;
    while (lines.next()) |raw| {
        const ln = trim(raw);
        if (skipLine(ln)) continue;
        if (in_note) {
            if (std.mem.startsWith(u8, ln, "end note")) in_note = false;
            continue;
        }
        if (std.mem.startsWith(u8, ln, "note ")) {
            if (std.mem.indexOfScalar(u8, ln, ':') == null) in_note = true;
            continue;
        }
        if (parsePin(ln)) |pn| {
            try p.pins.append(p.al, pn);
            continue;
        }
        if (ln[0] == '}') {
            p.group = 0;
            continue;
        }
        if (std.mem.eql(u8, ln, "--")) continue;
        if (std.mem.startsWith(u8, ln, "state ")) {
            var rest = trim(ln[6..]);
            if (std.mem.endsWith(u8, rest, "{")) {
                try p.groups.append(p.al, unquote(trim(rest[0 .. rest.len - 1])));
                p.group = @intCast(p.groups.items.len);
                continue;
            }
            if (std.mem.indexOf(u8, rest, " as ")) |k| {
                const label = unquote(trim(rest[0..k]));
                const ix = try p.node(trim(rest[k + 4 ..])) orelse continue;
                p.nodes.items[ix].label = label;
                continue;
            }
            var shape: ?Shape = null;
            if (std.mem.indexOf(u8, rest, "<<")) |k| {
                if (std.mem.indexOf(u8, rest, "choice") != null) shape = .diamond else shape = .pill;
                rest = trim(rest[0..k]);
            }
            const ix = try p.node(rest) orelse continue;
            if (shape) |s| p.nodes.items[ix].shape = s;
            continue;
        }
        if (nextArrow(ln, 0)) |ar| {
            var buf: std.ArrayList(u8) = .empty;
            var i: usize = 0;
            while (i < ln.len) {
                if (std.mem.startsWith(u8, ln[i..], "[*]")) {
                    try buf.appendSlice(p.al, if (i < ar.start) "__start" else "__end");
                    i += 3;
                    continue;
                }
                try buf.append(p.al, ln[i]);
                i += 1;
            }
            if (try p.edgeLine(buf.items, .flow)) continue;
        }
        if (p.meta(ln)) continue;
        if (std.mem.indexOfScalar(u8, ln, ':')) |k| {
            const ix = try p.node(trim(ln[0..k])) orelse continue;
            try p.memberOf(ix, trim(ln[k + 1 ..]));
            continue;
        }
        _ = try p.node(ln);
    }
    for (p.edges.items) |*e| e.dashed = false;
    for (p.nodes.items) |*nd| {
        if (std.mem.eql(u8, nd.id, "__start")) {
            nd.shape = .dot;
            nd.label = "";
        } else if (std.mem.eql(u8, nd.id, "__end")) {
            nd.shape = .enddot;
            nd.label = "";
        } else if (nd.shape == .box) nd.shape = .round;
    }
}

fn parseTimeline(p: *Parser, body: []const u8) !void {
    var lines = std.mem.splitScalar(u8, body, '\n');
    var texts: std.ArrayList([]const u8) = .empty;
    var cur: ?u16 = null;
    while (lines.next()) |raw| {
        const ln = trim(raw);
        if (ln.len == 0 or std.mem.startsWith(u8, ln, "//") or std.mem.startsWith(u8, ln, "%%")) continue;
        if (p.meta(ln)) continue;
        // ": more" continues the period above
        if (ln[0] == ':') {
            const ix = cur orelse continue;
            var it = std.mem.splitScalar(u8, ln[1..], ':');
            texts.clearRetainingCapacity();
            try texts.appendSlice(p.al, p.nodes.items[ix].texts);
            while (it.next()) |t| if (trim(t).len > 0) try texts.append(p.al, trim(t));
            p.nodes.items[ix].texts = try p.al.dupe([]const u8, texts.items);
            continue;
        }
        var label: []const u8 = ln;
        texts.clearRetainingCapacity();
        if (labelColon(ln)) |k| {
            label = trim(ln[0..k]);
            var it = std.mem.splitScalar(u8, ln[k + 1 ..], ':');
            while (it.next()) |t| if (trim(t).len > 0) try texts.append(p.al, trim(t));
        } else if (std.mem.indexOf(u8, ln, "  ") orelse std.mem.indexOfScalar(u8, ln, '\t')) |k| {
            label = trim(ln[0..k]);
            try texts.append(p.al, trim(ln[k..]));
        } else if (std.mem.indexOfScalar(u8, ln, ' ')) |k| {
            label = ln[0..k];
            try texts.append(p.al, trim(ln[k..]));
        }
        if (p.nodes.items.len >= max_nodes) break;
        cur = @intCast(p.nodes.items.len);
        try p.nodes.append(p.al, .{ .id = label, .label = label, .group = p.group, .texts = try p.al.dupe([]const u8, texts.items) });
    }
}

fn parseDuration(t: []const u8) ?i32 {
    if (t.len < 2) return null;
    const unit = t[t.len - 1];
    const n = std.fmt.parseFloat(f32, t[0 .. t.len - 1]) catch return null;
    const days: f32 = switch (unit) {
        'd' => n,
        'w' => n * 7,
        'm' => n * 30,
        'y' => n * 365,
        else => return null,
    };
    return @intFromFloat(@max(0, @round(days)));
}

fn parseGantt(p: *Parser, body: []const u8, dg: *Diagram) !void {
    var lines = std.mem.splitScalar(u8, body, '\n');
    var prev_end: ?i32 = null;
    while (lines.next()) |raw| {
        const ln = trim(raw);
        if (ln.len == 0 or std.mem.startsWith(u8, ln, "//") or std.mem.startsWith(u8, ln, "%%")) continue;
        if (p.meta(ln)) continue;
        var name: []const u8 = ln;
        var parts: [12][]const u8 = undefined;
        var np: usize = 0;
        if (labelColon(ln)) |k| {
            name = trim(ln[0..k]);
            var it = std.mem.splitScalar(u8, ln[k + 1 ..], ',');
            while (it.next()) |t| if (np < parts.len and trim(t).len > 0) {
                parts[np] = trim(t);
                np += 1;
            };
        } else {
            // "Design  2026-01-05  10d": the name runs to the first date, length or "after"
            var it = std.mem.tokenizeAny(u8, ln, " \t");
            var name_end: usize = 0;
            var in_spec = false;
            while (it.next()) |t| {
                const is_spec = chart.parseDate(t) != null or parseDuration(t) != null or std.ascii.eqlIgnoreCase(t, "after") or std.ascii.eqlIgnoreCase(t, "done") or std.ascii.eqlIgnoreCase(t, "crit") or std.ascii.eqlIgnoreCase(t, "active") or std.ascii.eqlIgnoreCase(t, "milestone");
                if (is_spec) in_spec = true;
                if (!in_spec) {
                    name_end = @intFromPtr(t.ptr) - @intFromPtr(ln.ptr) + t.len;
                } else if (np < parts.len) {
                    parts[np] = t;
                    np += 1;
                }
            }
            name = ln[0..name_end];
            // "after a" arrives as two words
            var j: usize = 0;
            while (j + 1 < np) : (j += 1) if (std.ascii.eqlIgnoreCase(parts[j], "after")) {
                parts[j] = parts[j + 1];
                parts[j + 1] = "";
                // mark: an "after" id is kept with a prefix byte trick below
                parts[j] = parts[j];
                j += 1;
            };
        }
        if (name.len == 0) continue;
        var n: Node = .{ .id = name, .label = name, .group = p.group };
        var start: ?i32 = null;
        var end: ?i32 = null;
        var dur: ?i32 = null;
        var after = false;
        for (parts[0..np]) |t0| {
            const t = trim(t0);
            if (t.len == 0) continue;
            if (std.ascii.eqlIgnoreCase(t, "done")) {
                n.flags |= flag_done;
            } else if (std.ascii.eqlIgnoreCase(t, "crit")) {
                n.flags |= flag_crit;
            } else if (std.ascii.eqlIgnoreCase(t, "active")) {
                n.flags |= flag_active;
            } else if (std.ascii.eqlIgnoreCase(t, "milestone")) {
                n.flags |= flag_milestone;
            } else if (std.ascii.startsWithIgnoreCase(t, "after ") or after) {
                // "after a b": starts when the last of them ends
                const ids = if (after) t else t[6..];
                after = false;
                var it = std.mem.tokenizeScalar(u8, ids, ' ');
                while (it.next()) |id| if (p.ids.get(id)) |ix| {
                    start = @max(start orelse p.nodes.items[ix].d1, p.nodes.items[ix].d1);
                };
            } else if (std.ascii.eqlIgnoreCase(t, "after")) {
                after = true;
            } else if (chart.parseDate(t)) |d| {
                if (start == null) start = d else end = d;
            } else if (parseDuration(t)) |d| {
                dur = d;
            } else n.id = t;
        }
        const s0 = start orelse prev_end orelse dg.today;
        const dflt: i32 = if (n.flags & flag_milestone != 0) 0 else 1;
        var e0 = end orelse s0 + (dur orelse dflt);
        if (end != null and end.? >= s0) e0 = end.? + 1;
        n.d0 = s0;
        n.d1 = @max(e0, s0);
        prev_end = n.d1;
        if (p.nodes.items.len >= max_nodes) break;
        const ix: u16 = @intCast(p.nodes.items.len);
        try p.nodes.append(p.al, n);
        try p.ids.put(p.al, n.id, ix);
    }
    if (p.nodes.items.len == 0) return;
    dg.day0 = p.nodes.items[0].d0;
    dg.day1 = p.nodes.items[0].d1;
    for (p.nodes.items) |n| {
        dg.day0 = @min(dg.day0, n.d0);
        dg.day1 = @max(dg.day1, n.d1);
    }
    if (dg.day1 <= dg.day0) dg.day1 = dg.day0 + 1;
}

// ------------------------------------------------------------ layout: flow

/// Marks edges that close a cycle (depth-first), so layering sees a graph without cycles.
fn breakCycles(al: Allocator, dg: *Diagram) !void {
    const n = dg.nodes.len;
    const state = try al.alloc(u8, n);
    @memset(state, 0);
    const start = try al.alloc(u32, n + 1);
    @memset(start, 0);
    for (dg.edges) |e| if (!e.note and e.a != e.b) {
        start[e.a + 1] += 1;
    };
    for (1..n + 1) |i| start[i] += start[i - 1];
    const adj = try al.alloc(u32, start[n]);
    const fill = try al.dupe(u32, start[0..n]);
    for (dg.edges, 0..) |e, ei| if (!e.note and e.a != e.b) {
        adj[fill[e.a]] = @intCast(ei);
        fill[e.a] += 1;
    };
    const stack = try al.alloc([2]u32, n);
    for (0..n) |root| {
        if (state[root] != 0) continue;
        stack[0] = .{ @intCast(root), start[root] };
        var sp: usize = 1;
        state[root] = 1;
        while (sp > 0) {
            const top = &stack[sp - 1];
            if (top[1] < start[top[0] + 1]) {
                const ei = adj[top[1]];
                top[1] += 1;
                const v = dg.edges[ei].b;
                if (state[v] == 1) {
                    dg.edges[ei].back = true;
                } else if (state[v] == 0) {
                    state[v] = 1;
                    stack[sp] = .{ v, start[v] };
                    sp += 1;
                }
            } else {
                state[top[0]] = 2;
                sp -= 1;
            }
        }
    }
}

fn tail(e: Edge) u16 {
    return if (e.back) e.b else e.a;
}
fn head(e: Edge) u16 {
    return if (e.back) e.a else e.b;
}

/// Each node's neighbours (both directions, no self loops or notes), as one flat list.
const Adj = struct {
    start: []u32,
    list: []u16,
    fn of(adj: Adj, v: usize) []const u16 {
        return adj.list[adj.start[v]..adj.start[v + 1]];
    }
};

fn adjacency(al: Allocator, dg: *const Diagram) !Adj {
    const n = dg.nodes.len;
    const start = try al.alloc(u32, n + 1);
    @memset(start, 0);
    for (dg.edges) |e| if (!e.note and e.a != e.b) {
        start[e.a + 1] += 1;
        start[e.b + 1] += 1;
    };
    for (1..n + 1) |i| start[i] += start[i - 1];
    const list = try al.alloc(u16, start[n]);
    const fill = try al.dupe(u32, start[0..n]);
    for (dg.edges) |e| if (!e.note and e.a != e.b) {
        list[fill[e.a]] = e.b;
        fill[e.a] += 1;
        list[fill[e.b]] = e.a;
        fill[e.b] += 1;
    };
    return .{ .start = start, .list = list };
}

/// Longest-path layers, then crossings reduced by barycentre sweeps. Returns the layers.
fn layerAndOrder(al: Allocator, dg: *Diagram) ![]std.ArrayList(u16) {
    const n = dg.nodes.len;
    try breakCycles(al, dg);
    for (dg.nodes) |*nd| nd.layer = 0;
    var guard: usize = 0;
    var changed = true;
    while (changed and guard <= n) : (guard += 1) {
        changed = false;
        for (dg.edges) |e| {
            if (e.note or e.a == e.b) continue;
            const u = tail(e);
            const v = head(e);
            if (dg.nodes[v].layer < dg.nodes[u].layer + 1) {
                dg.nodes[v].layer = dg.nodes[u].layer + 1;
                changed = true;
            }
        }
    }
    // sources sit just above their first child (short edges)
    {
        const has_in = try al.alloc(bool, n);
        @memset(has_in, false);
        const min_child = try al.alloc(u16, n);
        @memset(min_child, std.math.maxInt(u16));
        for (dg.edges) |e| {
            if (e.note or e.a == e.b) continue;
            has_in[head(e)] = true;
            min_child[tail(e)] = @min(min_child[tail(e)], dg.nodes[head(e)].layer);
        }
        for (dg.nodes, 0..) |*nd, i| if (!has_in[i] and min_child[i] != std.math.maxInt(u16) and min_child[i] > 0) {
            nd.layer = min_child[i] - 1;
        };
    }
    const adj = try adjacency(al, dg);
    var nl: u16 = 0;
    for (dg.nodes) |nd| nl = @max(nl, nd.layer + 1);
    dg.layers = nl;
    const layers = try al.alloc(std.ArrayList(u16), nl);
    for (layers) |*l| l.* = .empty;
    for (dg.nodes, 0..) |*nd, i| {
        nd.pos = @floatFromInt(layers[nd.layer].items.len);
        try layers[nd.layer].append(al, @intCast(i));
    }
    const bary = try al.alloc(f32, n);
    for (0..8) |it| {
        const down = it % 2 == 0;
        var li: usize = 0;
        while (li < nl) : (li += 1) {
            const L = if (down) li else nl - 1 - li;
            const items = layers[L].items;
            for (items) |v| {
                var sum: f32 = 0;
                var cnt: f32 = 0;
                for (adj.of(v)) |other| {
                    const ol = dg.nodes[other].layer;
                    if ((down and ol < L) or (!down and ol > L)) {
                        sum += dg.nodes[other].pos;
                        cnt += 1;
                    }
                }
                bary[v] = if (cnt > 0) sum / cnt else dg.nodes[v].pos;
            }
            // stable insertion sort by barycentre
            var i: usize = 1;
            while (i < items.len) : (i += 1) {
                var j = i;
                while (j > 0 and bary[items[j]] < bary[items[j - 1]]) : (j -= 1) std.mem.swap(u16, &items[j], &items[j - 1]);
            }
            for (items, 0..) |v, k| dg.nodes[v].pos = @floatFromInt(k);
        }
    }
    return layers;
}

fn layFlow(al: Allocator, dg: *Diagram) !void {
    const layers = try layerAndOrder(al, dg);
    const across = dg.across;
    const gap_b: f32 = if (across) 16 else 22;
    const n = dg.nodes.len;
    const cen = try al.alloc(f32, n);
    // breadth (along a layer) and depth (between layers)
    const Breadth = struct {
        fn of(nd: Node, ac: bool) f32 {
            return if (ac) nd.h else nd.w;
        }
    };
    for (layers) |l| {
        var x: f32 = 0;
        for (l.items) |v| {
            const b = Breadth.of(dg.nodes[v], across);
            cen[v] = x + b / 2;
            x += b + gap_b;
        }
        for (l.items) |v| cen[v] -= (x - gap_b) / 2;
    }
    const want = try al.alloc(f32, n);
    const adj = try adjacency(al, dg);
    for (0..12) |it| {
        for (layers, 0..) |l, li_| {
            const li = if (it % 2 == 0) li_ else layers.len - 1 - li_;
            _ = li;
            for (l.items) |v| {
                var sum: f32 = 0;
                var cnt: f32 = 0;
                for (adj.of(v)) |other| {
                    if (dg.nodes[other].layer == dg.nodes[v].layer) continue;
                    sum += cen[other];
                    cnt += 1;
                }
                want[v] = if (cnt > 0) sum / cnt else cen[v];
            }
            // keep order and spacing, as close to the wanted places as the layer allows
            var prev: ?u16 = null;
            var shift: f32 = 0;
            for (l.items) |v| {
                var c = want[v];
                if (prev) |pv| c = @max(c, cen[pv] + (Breadth.of(dg.nodes[pv], across) + Breadth.of(dg.nodes[v], across)) / 2 + gap_b);
                cen[v] = c;
                shift += want[v] - c;
                prev = v;
            }
            if (l.items.len > 0) {
                const sh = shift / @as(f32, @floatFromInt(l.items.len));
                for (l.items) |v| cen[v] += sh;
            }
        }
    }
    // depth of each layer
    var labels_between = try al.alloc(bool, layers.len);
    @memset(labels_between, false);
    for (dg.edges) |e| if (e.label.len > 0 and !e.note) {
        labels_between[@min(dg.nodes[e.a].layer, dg.nodes[e.b].layer)] = true;
    };
    var d: f32 = 0;
    for (layers, 0..) |l, li| {
        var thick: f32 = 0;
        for (l.items) |v| thick = @max(thick, if (across) dg.nodes[v].w else dg.nodes[v].h);
        for (l.items) |v| {
            if (across) {
                dg.nodes[v].x = d + thick / 2;
                dg.nodes[v].y = cen[v];
            } else {
                dg.nodes[v].x = cen[v];
                dg.nodes[v].y = d + thick / 2;
            }
        }
        d += thick + (if (across) @as(f32, 56) else 42) + (if (labels_between[li]) @as(f32, 14) else 0);
    }
    var any_back = false;
    for (dg.edges) |e| any_back = any_back or (e.back and !e.note);
    normalize(dg, 8, if (any_back) 40 else 8);
    // ports: edges leaving (and entering) a node spread along its side; a back edge to the
    // next layer uses the side it leaves from, so it runs beside the forward edges
    const Port = struct { ei: u16, end_b: bool, other: u16 };
    for (dg.nodes, 0..) |nd, v| {
        var low: [64]Port = undefined;
        var high: [64]Port = undefined;
        var nl: usize = 0;
        var nh: usize = 0;
        for (dg.edges, 0..) |e, ei| {
            if (e.note or e.a == e.b) continue;
            const la = dg.nodes[e.a].layer;
            const lb = dg.nodes[e.b].layer;
            if (la == lb) continue;
            if (e.back and la + 1 != lb and lb + 1 != la) continue;
            if (e.a == v) {
                const down = lb > la;
                const pt: Port = .{ .ei = @intCast(ei), .end_b = false, .other = e.b };
                if (down and nh < high.len) {
                    high[nh] = pt;
                    nh += 1;
                } else if (!down and nl < low.len) {
                    low[nl] = pt;
                    nl += 1;
                }
            }
            if (e.b == v) {
                const from_above = la < lb;
                const pt: Port = .{ .ei = @intCast(ei), .end_b = true, .other = e.a };
                if (from_above and nl < low.len) {
                    low[nl] = pt;
                    nl += 1;
                } else if (!from_above and nh < high.len) {
                    high[nh] = pt;
                    nh += 1;
                }
            }
        }
        const side = if (across) nd.h else nd.w;
        const room = if (nd.shape == .diamond or nd.shape == .circle or nd.shape == .dot or nd.shape == .enddot) @as(f32, 0) else side * 0.7;
        const Ctx2 = struct {
            dg: *Diagram,
            across: bool,
            fn less(cx: @This(), x: Port, y: Port) bool {
                const ox = cx.dg.nodes[x.other];
                const oy = cx.dg.nodes[y.other];
                const kx = if (cx.across) ox.y else ox.x;
                const ky = if (cx.across) oy.y else oy.x;
                if (kx != ky) return kx < ky;
                return x.ei < y.ei;
            }
        };
        const cx: Ctx2 = .{ .dg = dg, .across = across };
        std.mem.sort(Port, low[0..nl], cx, Ctx2.less);
        std.mem.sort(Port, high[0..nh], cx, Ctx2.less);
        for (low[0..nl], 0..) |pt, k| {
            if (pt.end_b) dg.edges[pt.ei].yb = portOff(room, k, nl) else dg.edges[pt.ei].ya = portOff(room, k, nl);
        }
        for (high[0..nh], 0..) |pt, k| {
            if (pt.end_b) dg.edges[pt.ei].yb = portOff(room, k, nh) else dg.edges[pt.ei].ya = portOff(room, k, nh);
        }
    }
}

fn sortPorts(dg: *Diagram, list: []u16, outgoing: bool) void {
    var i: usize = 1;
    while (i < list.len) : (i += 1) {
        var j = i;
        while (j > 0) : (j -= 1) {
            const ea = dg.edges[list[j]];
            const eb = dg.edges[list[j - 1]];
            const pa = if (outgoing) dg.nodes[ea.b] else dg.nodes[ea.a];
            const pb = if (outgoing) dg.nodes[eb.b] else dg.nodes[eb.a];
            const ka = if (dg.across) pa.y else pa.x;
            const kb = if (dg.across) pb.y else pb.x;
            if (ka >= kb) break;
            std.mem.swap(u16, &list[j], &list[j - 1]);
        }
    }
}

fn portOff(room: f32, k: usize, n: usize) f32 {
    if (n <= 1) return 0;
    const step = @min(14, room / @as(f32, @floatFromInt(n - 1)));
    return (@as(f32, @floatFromInt(k)) - @as(f32, @floatFromInt(n - 1)) / 2) * step;
}

/// Moves everything so the top-left corner is at (pad, pad); sets the size.
fn normalize(dg: *Diagram, pad: f32, extra_right: f32) void {
    var x0: f32 = std.math.inf(f32);
    var y0: f32 = std.math.inf(f32);
    var x1: f32 = -std.math.inf(f32);
    var y1: f32 = -std.math.inf(f32);
    for (dg.nodes) |nd| {
        x0 = @min(x0, nd.x - nd.w / 2);
        y0 = @min(y0, nd.y - nd.h / 2);
        x1 = @max(x1, nd.x + nd.w / 2);
        y1 = @max(y1, nd.y + nd.h / 2);
    }
    for (dg.nodes) |*nd| {
        nd.x += pad - x0;
        nd.y += pad - y0;
    }
    dg.w = x1 - x0 + 2 * pad + (if (dg.across) 0 else extra_right);
    dg.h = y1 - y0 + 2 * pad + (if (dg.across) extra_right else 0);
}

// ------------------------------------------------------------ layout: trees

/// Parents from edges (first incoming), with any cycle broken; returns children lists.
fn forest(al: Allocator, dg: *Diagram) ![]std.ArrayList(u16) {
    const n = dg.nodes.len;
    if (!dg.outline) {
        for (dg.nodes) |*nd| nd.parent = null;
        for (dg.edges) |e| {
            if (e.note or e.a == e.b) continue;
            if (dg.nodes[e.b].parent == null) dg.nodes[e.b].parent = e.a;
        }
        // a parent chain that loops back is cut
        for (0..n) |i| {
            var cur: ?u16 = dg.nodes[i].parent;
            var steps: usize = 0;
            while (cur) |c| : (steps += 1) {
                if (c == i or steps > n) {
                    dg.nodes[i].parent = null;
                    break;
                }
                cur = dg.nodes[c].parent;
            }
        }
    }
    const kids = try al.alloc(std.ArrayList(u16), n);
    for (kids) |*k| k.* = .empty;
    for (dg.nodes, 0..) |nd, i| if (nd.parent) |pa| try kids[pa].append(al, @intCast(i));
    return kids;
}

fn subtreeSpan(dg: *Diagram, kids: []std.ArrayList(u16), span: []f32, i: u16, breadth: *const fn (Node) f32, gap: f32, depth: u16) void {
    dg.nodes[i].depth = depth;
    var sum: f32 = 0;
    for (kids[i].items, 0..) |c, k| {
        if (depth > 60) break;
        subtreeSpan(dg, kids, span, c, breadth, gap, depth + 1);
        sum += span[c] + (if (k > 0) gap else 0);
    }
    span[i] = @max(breadth(dg.nodes[i]), sum);
}

fn widthOf(nd: Node) f32 {
    return nd.w;
}
fn heightOf(nd: Node) f32 {
    return nd.h;
}

fn placeTree(dg: *Diagram, kids: []std.ArrayList(u16), span: []f32, i: u16, lo: f32, depth_pos: []const f32, gap: f32) f32 {
    const nd = &dg.nodes[i];
    var center = lo + span[i] / 2;
    if (kids[i].items.len > 0 and nd.depth <= 60) {
        var sum: f32 = 0;
        for (kids[i].items, 0..) |c, k| sum += span[c] + (if (k > 0) gap else 0);
        var x = lo + (span[i] - sum) / 2;
        var first: f32 = 0;
        var last: f32 = 0;
        for (kids[i].items, 0..) |c, k| {
            const cc = placeTree(dg, kids, span, c, x, depth_pos, gap);
            if (k == 0) first = cc;
            last = cc;
            x += span[c] + gap;
        }
        center = (first + last) / 2;
    }
    const dp = depth_pos[@min(nd.depth, depth_pos.len - 1)];
    if (dg.across) {
        nd.y = center;
        nd.x = dp;
    } else {
        nd.x = center;
        nd.y = dp;
    }
    return center;
}

fn layTree(al: Allocator, dg: *Diagram) !void {
    const kids = try forest(al, dg);
    const n = dg.nodes.len;
    const span = try al.alloc(f32, n);
    const gap: f32 = if (dg.across) 10 else 18;
    const breadth: *const fn (Node) f32 = if (dg.across) &heightOf else &widthOf;
    var lo: f32 = 0;
    var max_depth: u16 = 0;
    for (0..n) |i| if (dg.nodes[i].parent == null) {
        subtreeSpan(dg, kids, span, @intCast(i), breadth, gap, 0);
    };
    for (dg.nodes) |nd| max_depth = @max(max_depth, nd.depth);
    // depth positions: thickest node of each depth
    const thick = try al.alloc(f32, max_depth + 1);
    @memset(thick, 0);
    for (dg.nodes) |nd| thick[nd.depth] = @max(thick[nd.depth], if (dg.across) nd.w else nd.h);
    const dpos = try al.alloc(f32, max_depth + 1);
    var d: f32 = 0;
    for (thick, 0..) |t, k| {
        dpos[k] = d + t / 2;
        d += t + (if (dg.across) @as(f32, 40) else 34);
    }
    for (0..n) |i| if (dg.nodes[i].parent == null) {
        _ = placeTree(dg, kids, span, @intCast(i), lo, dpos, gap);
        lo += span[i] + gap * 2;
    };
    normalize(dg, 8, 0);
}

fn layMind(al: Allocator, dg: *Diagram, m: *Measure) !void {
    var kids = try forest(al, dg);
    // one root: the first; other roots hang from it
    var roots: std.ArrayList(u16) = .empty;
    for (dg.nodes, 0..) |nd, i| if (nd.parent == null) try roots.append(al, @intCast(i));
    if (roots.items.len == 0) return;
    const root = roots.items[0];
    if (roots.items.len > 1) {
        for (roots.items[1..]) |r| {
            dg.nodes[r].parent = root;
            try kids[root].append(al, r);
        }
    }
    for (dg.nodes, 0..) |*nd, i| {
        nd.shape = if (i == root) .pill else .plain;
        try sizeNode(al, m, nd, if (i == root) 160 else 190);
        if (i == root) {
            nd.h += 6;
            nd.w += 10;
        }
    }
    const n = dg.nodes.len;
    const span = try al.alloc(f32, n);
    for (kids[root].items) |c| subtreeSpan(dg, kids, span, c, &heightOf, 4, 1);
    dg.nodes[root].depth = 0;
    // balance: right side first, until it holds half
    var total: f32 = 0;
    for (kids[root].items) |c| total += span[c];
    var acc: f32 = 0;
    var right: std.ArrayList(u16) = .empty;
    var left: std.ArrayList(u16) = .empty;
    for (kids[root].items, 0..) |c, k| {
        dg.nodes[c].branch = @intCast(k);
        if (acc < total / 2 or kids[root].items.len == 1) {
            try right.append(al, c);
            acc += span[c];
        } else try left.append(al, c);
    }
    dg.nodes[root].x = 0;
    dg.nodes[root].y = 0;
    for ([_][]const u16{ right.items, left.items }, 0..) |side_items, si| {
        const side: f32 = if (si == 0) 1 else -1;
        var sum: f32 = 0;
        for (side_items, 0..) |c, k| sum += span[c] + (if (k > 0) @as(f32, 10) else 0);
        var y = -sum / 2;
        for (side_items) |c| {
            placeMind(dg, kids, span, c, root, y, side);
            y += span[c] + 10;
        }
    }
    normalize(dg, 8, 0);
}

fn placeMind(dg: *Diagram, kids: []std.ArrayList(u16), span: []f32, i: u16, parent: u16, top: f32, side: f32) void {
    const pa = dg.nodes[parent];
    const nd = &dg.nodes[i];
    nd.side = side;
    nd.branch = if (pa.depth == 0) nd.branch else pa.branch;
    const gap: f32 = if (pa.depth == 0) 44 else 26;
    nd.x = pa.x + side * (pa.w / 2 + gap + nd.w / 2);
    nd.y = top + span[i] / 2;
    if (nd.depth > 60) return;
    var sum: f32 = 0;
    for (kids[i].items, 0..) |c, k| sum += span[c] + (if (k > 0) @as(f32, 4) else 0);
    var y = top + (span[i] - sum) / 2;
    for (kids[i].items) |c| {
        placeMind(dg, kids, span, c, i, y, side);
        y += span[c] + 4;
    }
}

// ------------------------------------------------------------ layout: sequence, sankey

fn laySeq(al: Allocator, dg: *Diagram, m: *Measure) !void {
    const n = dg.nodes.len;
    var head_h: f32 = 0;
    for (dg.nodes) |*nd| {
        nd.shape = .box;
        try sizeNode(al, m, nd, 120);
        head_h = @max(head_h, nd.h);
    }
    // gaps between neighbouring columns, widened until every message label fits
    const gaps = try al.alloc(f32, n);
    for (0..n) |i| gaps[i] = if (i + 1 < n) (dg.nodes[i].w + dg.nodes[i + 1].w) / 2 + 28 else 0;
    for (dg.edges) |e| {
        const lw = m.width(e.label, small_size) + 30;
        if (e.note) continue;
        if (e.a == e.b) {
            if (e.a + 1 < n) gaps[e.a] = @max(gaps[e.a], lw + 10);
            continue;
        }
        const lo = @min(e.a, e.b);
        const hi = @max(e.a, e.b);
        var have: f32 = 0;
        for (lo..hi) |k| have += gaps[k];
        if (have < lw) gaps[hi - 1] += lw - have;
    }
    var x: f32 = dg.nodes[0].w / 2 + 6;
    for (dg.nodes, 0..) |*nd, i| {
        nd.x = x;
        nd.y = head_h / 2 + 4;
        x += gaps[i];
    }
    var y: f32 = head_h + 18;
    for (dg.edges) |*e| {
        if (e.note) {
            const lines: f32 = @floatFromInt((try wrapLabel(al, m, e.label, 220)).len);
            e.ya = y;
            y += lines * 13 + 18;
        } else if (e.a == e.b) {
            e.ya = y + 6;
            y += 40;
        } else {
            e.ya = y + (if (e.label.len > 0) @as(f32, 12) else 4);
            y += if (e.label.len > 0) @as(f32, 32) else 22;
        }
    }
    dg.w = 0;
    for (dg.nodes) |nd| dg.w = @max(dg.w, nd.x + nd.w / 2 + 6);
    for (dg.edges) |e| if (e.a == e.b and e.a + 1 == n) {
        dg.w = @max(dg.w, dg.nodes[e.a].x + m.width(e.label, small_size) + 50);
    };
    dg.h = y + 10 + head_h + 4;
}

fn laySankey(al: Allocator, dg: *Diagram, m: *Measure) !void {
    _ = m;
    const layers = try layerAndOrder(al, dg);
    for (dg.nodes, 0..) |*nd, i| {
        var in_v: f64 = 0;
        var out_v: f64 = 0;
        for (dg.edges) |e| {
            if (e.back or e.note) continue;
            if (e.b == i) in_v += e.value;
            if (e.a == i) out_v += e.value;
        }
        nd.value = @max(in_v, out_v);
    }
    const gap: f32 = 10;
    var k: f32 = std.math.inf(f32);
    for (layers) |l| {
        var sum: f64 = 0;
        for (l.items) |v| sum += dg.nodes[v].value;
        if (sum <= 0) continue;
        const room = sankey_h - gap * @as(f32, @floatFromInt(l.items.len -| 1));
        k = @min(k, room / @as(f32, @floatCast(sum)));
    }
    if (!std.math.isFinite(k)) k = 1;
    for (layers) |l| {
        var used: f32 = 0;
        for (l.items) |v| used += @max(2, @as(f32, @floatCast(dg.nodes[v].value)) * k) + gap;
        var y = (sankey_h - (used - gap)) / 2;
        for (l.items) |v| {
            const nd = &dg.nodes[v];
            nd.h = @max(2, @as(f32, @floatCast(nd.value)) * k);
            nd.y = y;
            y += nd.h + gap;
        }
    }
    // offsets of each flow in its source's and target's stacks, ordered by the other end
    for (dg.nodes, 0..) |_, v| {
        var list: [128]u16 = undefined;
        for ([_]bool{ true, false }) |outgoing| {
            var cnt: usize = 0;
            for (dg.edges, 0..) |e, ei| {
                if (e.back or e.note or cnt == list.len) continue;
                if ((outgoing and e.a == v) or (!outgoing and e.b == v)) {
                    list[cnt] = @intCast(ei);
                    cnt += 1;
                }
            }
            var i: usize = 1;
            while (i < cnt) : (i += 1) {
                var j = i;
                while (j > 0) : (j -= 1) {
                    const oa = if (outgoing) dg.edges[list[j]].b else dg.edges[list[j]].a;
                    const ob = if (outgoing) dg.edges[list[j - 1]].b else dg.edges[list[j - 1]].a;
                    if (dg.nodes[oa].y >= dg.nodes[ob].y) break;
                    std.mem.swap(u16, &list[j], &list[j - 1]);
                }
            }
            var off: f32 = 0;
            for (list[0..cnt]) |ei| {
                const th = @as(f32, @floatCast(dg.edges[ei].value)) * k;
                if (outgoing) dg.edges[ei].ya = off else dg.edges[ei].yb = off;
                off += th;
            }
        }
        dg.nodes[v].pos = k;
    }
    dg.h = sankey_h;
    dg.w = 0;
}

// ------------------------------------------------------------ drawing

const Ctx = struct {
    p: *chart.Painter,
    dg: *const Diagram,
    ox: f32,
    oy: f32,
    k: f32,
    hot: ?usize = null,

    fn pt(c: Ctx, x: f32, y: f32) Pt {
        return .{ c.ox + x * c.k, c.oy + y * c.k };
    }
    fn len(c: Ctx, v: f32) f32 {
        return v * c.k;
    }
};

fn colorOf(th: *const theme.Theme, i: usize) Color {
    return chart.seriesColor(th, i);
}

fn hash(n: u32) f32 {
    var x = n *% 0x9E3779B1;
    x ^= x >> 15;
    x *%= 0x85EBCA77;
    x ^= x >> 13;
    return @as(f32, @floatFromInt(x & 0xffff)) / 32767.5 - 1;
}

/// A line; in sketch style two slightly bowed, jittered passes.
fn stroke(c: Ctx, a: Pt, b: Pt, w: f32, seed: u32) void {
    const p = c.p;
    if (!c.dg.sketch) {
        p.seg(a, b, w);
        return;
    }
    const dx = b[0] - a[0];
    const dy = b[1] - a[1];
    const l = @sqrt(dx * dx + dy * dy);
    if (l < 0.5) return;
    const nx = -dy / l;
    const ny = dx / l;
    const j = @min(l * 0.015 + 0.6 * p.s, 2.2 * p.s);
    for (0..2) |pass| {
        const s: u32 = seed *% 31 +% @as(u32, @intCast(pass)) *% 7;
        const a2: Pt = .{ a[0] + hash(s) * j, a[1] + hash(s + 1) * j };
        const b2: Pt = .{ b[0] + hash(s + 2) * j, b[1] + hash(s + 3) * j };
        const bow = hash(s + 4) * @min(l * 0.012, 3 * p.s);
        const mid: Pt = .{ (a2[0] + b2[0]) / 2 + nx * bow, (a2[1] + b2[1]) / 2 + ny * bow };
        p.seg(a2, mid, w * 0.85);
        p.seg(mid, b2, w * 0.85);
    }
}

fn polyStroke(c: Ctx, pts: []const Pt, w: f32, dashed: bool, seed: u32) void {
    if (pts.len < 2) return;
    if (!dashed) {
        for (pts[0 .. pts.len - 1], pts[1..], 0..) |a, b, i| {
            if (c.dg.sketch) stroke(c, a, b, w, seed +% @as(u32, @intCast(i))) else c.p.seg(a, b, w);
        }
        return;
    }
    const on = 5 * c.p.s;
    const off = 4 * c.p.s;
    var t: f32 = 0;
    var drawing = true;
    for (pts[0 .. pts.len - 1], pts[1..]) |a, b| {
        const dx = b[0] - a[0];
        const dy = b[1] - a[1];
        const l = @sqrt(dx * dx + dy * dy);
        var u: f32 = 0;
        while (u < l) {
            const left = (if (drawing) on else off) - t;
            const step = @min(left, l - u);
            if (drawing) c.p.seg(.{ a[0] + dx * u / l, a[1] + dy * u / l }, .{ a[0] + dx * (u + step) / l, a[1] + dy * (u + step) / l }, w);
            u += step;
            t += step;
            if (t >= (if (drawing) on else off) - 0.001) {
                t = 0;
                drawing = !drawing;
            }
        }
    }
}

fn bezier(a: Pt, b: Pt, c: Pt, d: Pt, out: []Pt) void {
    const n = out.len - 1;
    for (out, 0..) |*q, i| {
        const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n));
        const u = 1 - t;
        const w0 = u * u * u;
        const w1 = 3 * u * u * t;
        const w2 = 3 * u * t * t;
        const w3 = t * t * t;
        q.* = .{ w0 * a[0] + w1 * b[0] + w2 * c[0] + w3 * d[0], w0 * a[1] + w1 * b[1] + w2 * c[1] + w3 * d[1] };
    }
}

fn arrowHead(c: Ctx, tip: Pt, from_pt: Pt, size: f32) void {
    const dx = tip[0] - from_pt[0];
    const dy = tip[1] - from_pt[1];
    const l = @sqrt(dx * dx + dy * dy);
    if (l < 0.01) return;
    const ux = dx / l;
    const uy = dy / l;
    const bx = tip[0] - ux * size;
    const by = tip[1] - uy * size;
    c.p.tri(tip, .{ bx - uy * size * 0.5, by + ux * size * 0.5 }, .{ bx + uy * size * 0.5, by - ux * size * 0.5 });
}

fn nodeRect(c: Ctx, nd: Node) gl.Rect {
    const q = c.pt(nd.x - nd.w / 2, nd.y - nd.h / 2);
    return .{ .x = q[0], .y = q[1], .w = c.len(nd.w), .h = c.len(nd.h) };
}

fn drawNodeShape(c: Ctx, nd: Node, col: Color, hot: bool, seed: u32) void {
    const p = c.p;
    const th = p.th;
    const rc = nodeRect(c, nd);
    const fill = th.bg.mix(col, if (hot) 0.26 else 0.15);
    const line_col = col.alpha(if (hot) 1 else 0.8);
    const lw = @max(1, c.len(1.3) * (if (hot) @as(f32, 1.4) else 1));
    switch (nd.shape) {
        .plain => {},
        .dot => p.r.rect(rc.x, rc.y, rc.w, rc.h, th.fg.alpha(0.85), rc.w / 2),
        .enddot => {
            p.r.border(rc, th.bg, th.fg.alpha(0.85), @max(1, c.len(1.5)), rc.w / 2);
            const k = rc.w * 0.25;
            p.r.rect(rc.x + k, rc.y + k, rc.w - 2 * k, rc.h - 2 * k, th.fg.alpha(0.85), (rc.w - 2 * k) / 2);
        },
        .diamond => {
            const cx = rc.x + rc.w / 2;
            const cy = rc.y + rc.h / 2;
            const t: Pt = .{ cx, rc.y };
            const r: Pt = .{ rc.x + rc.w, cy };
            const b: Pt = .{ cx, rc.y + rc.h };
            const l: Pt = .{ rc.x, cy };
            p.tri(t, r, b);
            p.tri(t, b, l);
            p.flush(fill);
            stroke(c, t, r, lw, seed);
            stroke(c, r, b, lw, seed + 1);
            stroke(c, b, l, lw, seed + 2);
            stroke(c, l, t, lw, seed + 3);
            p.flush(line_col);
        },
        else => {
            const rad: f32 = switch (nd.shape) {
                .box => c.len(4),
                .round => c.len(11),
                else => @min(rc.w, rc.h) / 2,
            };
            if (c.dg.sketch and nd.shape == .box) {
                p.r.rect(rc.x, rc.y, rc.w, rc.h, fill, c.len(2));
                stroke(c, .{ rc.x, rc.y }, .{ rc.x + rc.w, rc.y }, lw, seed);
                stroke(c, .{ rc.x + rc.w, rc.y }, .{ rc.x + rc.w, rc.y + rc.h }, lw, seed + 1);
                stroke(c, .{ rc.x + rc.w, rc.y + rc.h }, .{ rc.x, rc.y + rc.h }, lw, seed + 2);
                stroke(c, .{ rc.x, rc.y + rc.h }, .{ rc.x, rc.y }, lw, seed + 3);
                p.flush(line_col);
            } else p.r.border(rc, fill, line_col, lw, rad);
        },
    }
}

fn drawNodeText(c: Ctx, nd: Node, col: Color, bold: bool) void {
    const p = c.p;
    const rc = nodeRect(c, nd);
    const sz = c.len(label_size);
    const lh = c.len(line_h);
    const total = lh * @as(f32, @floatFromInt(nd.lines.len));
    var by = rc.y + (rc.h - total) / 2 + lh * 0.73;
    const f = p.file(if (bold) .semibold else .medium);
    const max_w = @max(rc.w - c.len(10), c.len(20));
    for (nd.lines) |ln| {
        p.text(ln, rc.x + rc.w / 2, by, f, sz, col, 0.5, if (nd.shape == .plain) rc.w + c.len(40) else max_w);
        by += lh;
    }
}

fn edgeLabel(c: Ctx, at: Pt, label: []const u8) void {
    if (label.len == 0) return;
    const p = c.p;
    const sz = c.len(small_size);
    const f = p.file(.regular);
    const w = @min(p.textW(label, f, sz), c.len(160)) + c.len(8);
    p.r.rect(at[0] - w / 2, at[1] - sz * 0.8, w, sz * 1.6, p.th.bg.alpha(0.92), c.len(3));
    p.text(label, at[0], at[1] + sz * 0.36, f, sz, p.th.subtext, 0.5, c.len(160));
}

pub fn draw(p: *chart.Painter, dg: *const Diagram, area: gl.Rect) void {
    if (dg.nodes.len == 0) {
        p.text("Type lines like  A -> B -> C  (or an indented outline) to draw a diagram", area.x, area.y + 30 * p.s, p.file(.regular), 10.5 * p.s, p.th.dim, 0, area.w);
        return;
    }
    switch (dg.kind) {
        .flow, .tree, .mind, .seq, .class, .er, .state => {
            const k = fitK(dg, area.w, p.s) * p.s;
            var c: Ctx = .{ .p = p, .dg = dg, .k = k, .ox = area.x + (area.w - dg.w * k) / 2, .oy = area.y + 4 * p.s };
            for (dg.nodes, 0..) |nd, i| if (nd.shape != .plain or dg.kind == .mind) {
                if (nodeRect(c, nd).contains(p.mouse[0], p.mouse[1])) c.hot = i;
            };
            switch (dg.kind) {
                .flow, .class, .er, .state => drawFlow(c),
                .tree => drawTree(c),
                .mind => drawMind(c),
                .seq => drawSeq(c),
                else => unreachable,
            }
        },
        .sankey => drawSankey(p, dg, area),
        .timeline => drawTimeline(p, dg, area),
        .gantt => drawGantt(p, dg, area),
    }
}

fn nodeColor(c: Ctx, nd: Node) Color {
    return if (nd.group == 0) c.p.th.ink(.accent) else colorOf(c.p.th, nd.group);
}

fn drawFlow(c: Ctx) void {
    const p = c.p;
    const dg = c.dg;
    const th = p.th;
    var labs: [64]struct { at: Pt, text: []const u8 } = undefined;
    var nlab: usize = 0;
    var pts: [25]Pt = undefined;
    // edges under the nodes; the hovered node's edges stand out
    for (0..2) |pass| {
        for (dg.edges, 0..) |e, ei| {
            if (e.note) continue;
            const lit = c.hot != null and (e.a == c.hot.? or e.b == c.hot.?);
            if ((pass == 1) != lit) continue;
            const route = flowRoute(c, e, &pts);
            const col = if (lit) th.ink(.accent) else th.subtext.alpha(0.75);
            const w = @max(1, c.len(if (e.thick) 2.6 else 1.3));
            const end = route[route.len - 1];
            // stop the line short of the arrow's tip
            var line = route;
            var short: [25]Pt = undefined;
            if ((e.ma != .none or e.mb != .none) and route.len >= 2) {
                @memcpy(short[0..route.len], route);
                cutEnd(&short[route.len - 1], route[route.len - 2], c.len(markLen(e.mb)));
                cutEnd(&short[0], route[1], c.len(markLen(e.ma)));
                line = short[0..route.len];
            } else if (e.head and route.len >= 2) {
                @memcpy(short[0..route.len], route);
                const prev = route[route.len - 2];
                const dx = end[0] - prev[0];
                const dy = end[1] - prev[1];
                const l = @max(@sqrt(dx * dx + dy * dy), 0.01);
                const cut = @min(c.len(6), l * 0.9);
                short[route.len - 1] = .{ end[0] - dx / l * cut, end[1] - dy / l * cut };
                line = short[0..route.len];
            }
            polyStroke(c, line, w, e.dashed, @intCast(ei));
            p.flush(col);
            if (e.head) {
                arrowHead(c, end, route[route.len - 2], c.len(if (e.thick) 9 else 7.5));
                if (e.both) arrowHead(c, route[0], route[1], c.len(7.5));
                p.flush(col);
            }
            if (e.ma != .none) markAt(c, e.ma, route[0], route[1], col, w);
            if (e.mb != .none) markAt(c, e.mb, end, route[route.len - 2], col, w);
            if (e.label.len > 0 and nlab < labs.len) {
                labs[nlab] = .{ .at = route[route.len / 2], .text = e.label };
                nlab += 1;
            }
            if (e.ca.len > 0) edgeLabel(c, route[4], e.ca);
            if (e.cb.len > 0) edgeLabel(c, route[route.len - 5], e.cb);
        }
    }
    var placed: [64]gl.Rect = undefined;
    var np: usize = 0;
    const lsz = c.len(small_size);
    for (labs[0..nlab]) |lb| {
        const w = @min(p.textW(lb.text, p.file(.regular), lsz), c.len(160)) + c.len(8);
        const h = lsz * 1.6;
        var at = lb.at;
        const step = if (dg.across) h + c.len(2) else w * 0.5 + c.len(3);
        for ([_]f32{ 0, 1, -1, 2, -2, 3, -3 }) |k| {
            const cand: Pt = if (dg.across) .{ lb.at[0], lb.at[1] + k * step } else .{ lb.at[0] + k * step, lb.at[1] };
            const rc: gl.Rect = .{ .x = cand[0] - w / 2, .y = cand[1] - h / 2, .w = w, .h = h };
            var clash = false;
            for (placed[0..np]) |q| {
                if (rc.x < q.x + q.w and q.x < rc.x + rc.w and rc.y < q.y + q.h and q.y < rc.y + rc.h) clash = true;
            }
            if (!clash) {
                at = cand;
                placed[np] = rc;
                np += 1;
                break;
            }
        }
        edgeLabel(c, at, lb.text);
    }
    for (dg.nodes, 0..) |nd, i| {
        const col = nodeColor(c, nd);
        if (nd.record) {
            drawRecord(c, nd, col, c.hot == i);
            continue;
        }
        drawNodeShape(c, nd, col, c.hot == i, @intCast(i * 13));
        drawNodeText(c, nd, th.fg, false);
    }
}

fn markLen(m: Mark) f32 {
    return switch (m) {
        .arrow => 6,
        .triangle => 11,
        .diamond, .odiamond => 16,
        else => 0,
    };
}

fn cutEnd(tip: *Pt, from_pt: Pt, cut: f32) void {
    if (cut <= 0) return;
    const dx = tip[0] - from_pt[0];
    const dy = tip[1] - from_pt[1];
    const l = @max(@sqrt(dx * dx + dy * dy), 0.01);
    const k = @min(cut, l * 0.9);
    tip.* = .{ tip[0] - dx / l * k, tip[1] - dy / l * k };
}

fn markAt(c: Ctx, m: Mark, tip: Pt, from_pt: Pt, col: Color, lw: f32) void {
    const p = c.p;
    const dx = tip[0] - from_pt[0];
    const dy = tip[1] - from_pt[1];
    const l = @sqrt(dx * dx + dy * dy);
    if (l < 0.01) return;
    const u: Pt = .{ dx / l, dy / l };
    const n: Pt = .{ -u[1], u[0] };
    const P = struct {
        fn at(t: Pt, uu: Pt, nn: Pt, back: f32, side: f32) Pt {
            return .{ t[0] - uu[0] * back + nn[0] * side, t[1] - uu[1] * back + nn[1] * side };
        }
    };
    switch (m) {
        .none => {},
        .arrow => {
            arrowHead(c, tip, from_pt, c.len(7.5));
            p.flush(col);
        },
        .triangle => {
            const s = c.len(11);
            const b1 = P.at(tip, u, n, s, s * 0.55);
            const b2 = P.at(tip, u, n, s, -s * 0.55);
            p.tri(tip, b1, b2);
            p.flush(p.th.bg);
            stroke(c, tip, b1, lw, 1);
            stroke(c, b1, b2, lw, 2);
            stroke(c, b2, tip, lw, 3);
            p.flush(col);
        },
        .diamond, .odiamond => {
            const s = c.len(8);
            const q1 = P.at(tip, u, n, s, s * 0.6);
            const q2 = P.at(tip, u, n, 2 * s, 0);
            const q3 = P.at(tip, u, n, s, -s * 0.6);
            p.tri(tip, q1, q2);
            p.tri(tip, q2, q3);
            p.flush(if (m == .diamond) col else p.th.bg);
            stroke(c, tip, q1, lw, 1);
            stroke(c, q1, q2, lw, 2);
            stroke(c, q2, q3, lw, 3);
            stroke(c, q3, tip, lw, 4);
            p.flush(col);
        },
        .one_one, .zero_one, .one_many, .zero_many => {
            const many = m == .one_many or m == .zero_many;
            const zero = m == .zero_one or m == .zero_many;
            const half = c.len(5.5);
            if (many) {
                const root = P.at(tip, u, n, c.len(11), 0);
                stroke(c, root, P.at(tip, u, n, 0, half), lw, 1);
                stroke(c, root, P.at(tip, u, n, 0, -half), lw, 2);
                stroke(c, root, tip, lw, 3);
            } else stroke(c, P.at(tip, u, n, c.len(5), half), P.at(tip, u, n, c.len(5), -half), lw, 4);
            if (!zero) {
                const back = c.len(if (many) 14 else 10);
                stroke(c, P.at(tip, u, n, back, half), P.at(tip, u, n, back, -half), lw, 5);
            }
            p.flush(col);
            if (zero) {
                const rad = c.len(3.6);
                const ctr = P.at(tip, u, n, c.len(if (many) 15.5 else 13), 0);
                p.r.border(.{ .x = ctr[0] - rad, .y = ctr[1] - rad, .w = rad * 2, .h = rad * 2 }, p.th.bg, col, lw, rad);
            }
        },
    }
}

fn drawRecord(c: Ctx, nd: Node, col: Color, hot: bool) void {
    const p = c.p;
    const th = p.th;
    const rc = nodeRect(c, nd);
    const lw = @max(1, c.len(1.3) * (if (hot) @as(f32, 1.4) else 1));
    p.r.border(rc, th.bg.mix(col, if (hot) 0.2 else 0.1), col.alpha(if (hot) 1 else 0.8), lw, c.len(if (c.dg.kind == .state) 9 else 4));
    const top_h = c.len(recordHead(nd));
    var y = rc.y + c.len(16);
    if (nd.stereo.len > 0) {
        var sb: [80]u8 = undefined;
        const st = std.fmt.bufPrint(&sb, "«{s}»", .{nd.stereo[0..@min(nd.stereo.len, 60)]}) catch nd.stereo;
        p.text(st, rc.x + rc.w / 2, y - c.len(2), p.file(.regular), c.len(small_size), th.subtext, 0.5, rc.w - c.len(8));
        y += c.len(11);
    }
    p.text(nd.label, rc.x + rc.w / 2, y, p.file(.semibold), c.len(label_size), th.fg, 0.5, rc.w - c.len(8));
    if (nd.texts.len == 0) return;
    p.r.rect(rc.x, rc.y + top_h, rc.w, @max(1, c.len(1)), col.alpha(0.55), 0);
    var by = rc.y + top_h + c.len(15);
    for (nd.texts, 0..) |t, i| {
        if (i == nd.split and i > 0) {
            p.r.rect(rc.x, by - c.len(12), rc.w, @max(1, c.len(1)), col.alpha(0.35), 0);
            by += c.len(6);
        }
        p.text(t, rc.x + c.len(9), by, p.file(.regular), c.len(rec_size), th.fg.alpha(0.9), 0, rc.w - c.len(16));
        by += c.len(rec_row);
    }
}

/// The path of a flow edge in pixels: a cubic curve between the facing sides.
fn flowRoute(c: Ctx, e: Edge, out: *[25]Pt) []const Pt {
    const dg = c.dg;
    const A = dg.nodes[e.a];
    const B = dg.nodes[e.b];
    const ac = dg.across;
    if (e.a != e.b and (A.moved or B.moved)) return freeRoute(c, A, B, out);
    if (e.a == e.b) {
        const x = A.x + A.w / 2;
        bezier(c.pt(x, A.y - 6), c.pt(x + 34, A.y - 20), c.pt(x + 34, A.y + 20), c.pt(x, A.y + 6), out[0..17]);
        return out[0..17];
    }
    var s: Pt = undefined;
    var t: Pt = undefined;
    var c1: Pt = undefined;
    var c2: Pt = undefined;
    if (A.layer != B.layer and !e.back) {
        if (ac) {
            const fwd: f32 = if (B.layer > A.layer) 1 else -1;
            s = .{ A.x + fwd * A.w / 2, A.y + e.ya };
            t = .{ B.x - fwd * B.w / 2, B.y + e.yb };
            const mx = (t[0] - s[0]) * 0.5;
            c1 = .{ s[0] + mx, s[1] };
            c2 = .{ t[0] - mx, t[1] };
        } else {
            const fwd: f32 = if (B.layer > A.layer) 1 else -1;
            s = .{ A.x + e.ya, A.y + fwd * A.h / 2 };
            t = .{ B.x + e.yb, B.y - fwd * B.h / 2 };
            const my = (t[1] - s[1]) * 0.5;
            c1 = .{ s[0], s[1] + my };
            c2 = .{ t[0], t[1] - my };
        }
    } else if (A.layer != B.layer and (A.layer + 1 == B.layer or B.layer + 1 == A.layer)) {
        const fwd: f32 = if (B.layer > A.layer) 1 else -1;
        if (ac) {
            s = .{ A.x + fwd * A.w / 2, A.y + e.ya };
            t = .{ B.x - fwd * B.w / 2, B.y + e.yb };
            const mx = (t[0] - s[0]) * 0.5;
            c1 = .{ s[0] + mx, s[1] };
            c2 = .{ t[0] - mx, t[1] };
        } else {
            s = .{ A.x + e.ya, A.y + fwd * A.h / 2 };
            t = .{ B.x + e.yb, B.y - fwd * B.h / 2 };
            const my = (t[1] - s[1]) * 0.5;
            c1 = .{ s[0], s[1] + my };
            c2 = .{ t[0], t[1] - my };
        }
    } else if (A.layer != B.layer) {
        // a back edge goes round the side
        if (ac) {
            const side = @max(A.y + A.h / 2, B.y + B.h / 2) + 30;
            s = .{ A.x, A.y + A.h / 2 };
            t = .{ B.x, B.y + B.h / 2 };
            c1 = .{ s[0], side };
            c2 = .{ t[0], side };
        } else {
            const side = @max(A.x + A.w / 2, B.x + B.w / 2) + 30;
            s = .{ A.x + A.w / 2, A.y };
            t = .{ B.x + B.w / 2, B.y };
            c1 = .{ side, s[1] };
            c2 = .{ side, t[1] };
        }
    } else {
        // the same layer: an arc beside them
        if (ac) {
            s = .{ A.x + A.w / 2, A.y };
            t = .{ B.x + B.w / 2, B.y };
            c1 = .{ s[0] + 28, s[1] };
            c2 = .{ t[0] + 28, t[1] };
        } else {
            s = .{ A.x, A.y + A.h / 2 };
            t = .{ B.x, B.y + B.h / 2 };
            c1 = .{ s[0], s[1] + 26 };
            c2 = .{ t[0], t[1] + 26 };
        }
    }
    bezier(c.pt(s[0], s[1]), c.pt(c1[0], c1[1]), c.pt(c2[0], c2[1]), c.pt(t[0], t[1]), out[0..25]);
    return out[0..25];
}

fn freeRoute(c: Ctx, A: Node, B: Node, out: *[25]Pt) []const Pt {
    const dx = B.x - A.x;
    const dy = B.y - A.y;
    var s: Pt = undefined;
    var t: Pt = undefined;
    var c1: Pt = undefined;
    var c2: Pt = undefined;
    if (@abs(dx) * (A.h + B.h) > @abs(dy) * (A.w + B.w)) {
        const f: f32 = if (dx > 0) 1 else -1;
        s = .{ A.x + f * A.w / 2, A.y };
        t = .{ B.x - f * B.w / 2, B.y };
        const mx = (t[0] - s[0]) * 0.5;
        c1 = .{ s[0] + mx, s[1] };
        c2 = .{ t[0] - mx, t[1] };
    } else {
        const f: f32 = if (dy > 0) 1 else -1;
        s = .{ A.x, A.y + f * A.h / 2 };
        t = .{ B.x, B.y - f * B.h / 2 };
        const my = (t[1] - s[1]) * 0.5;
        c1 = .{ s[0], s[1] + my };
        c2 = .{ t[0], t[1] - my };
    }
    bezier(c.pt(s[0], s[1]), c.pt(c1[0], c1[1]), c.pt(c2[0], c2[1]), c.pt(t[0], t[1]), out[0..25]);
    return out[0..25];
}

fn drawTree(c: Ctx) void {
    const p = c.p;
    const dg = c.dg;
    const th = p.th;
    const w = @max(1, c.len(1.3));
    for (dg.nodes, 0..) |nd, i| {
        const pa_i = nd.parent orelse continue;
        const pa = dg.nodes[pa_i];
        const lit = c.hot != null and (c.hot.? == i or c.hot.? == pa_i);
        var pts: [25]Pt = undefined;
        if (dg.across) {
            bezier(c.pt(pa.x + pa.w / 2, pa.y), c.pt(pa.x + pa.w / 2 + 20, pa.y), c.pt(nd.x - nd.w / 2 - 20, nd.y), c.pt(nd.x - nd.w / 2, nd.y), pts[0..17]);
            polyStroke(c, pts[0..17], w, false, @intCast(i));
        } else {
            const y_mid = (pa.y + pa.h / 2 + nd.y - nd.h / 2) / 2;
            const elbow = [_]Pt{ c.pt(pa.x, pa.y + pa.h / 2), c.pt(pa.x, y_mid), c.pt(nd.x, y_mid), c.pt(nd.x, nd.y - nd.h / 2) };
            polyStroke(c, &elbow, w, false, @intCast(i));
        }
        p.flush(if (lit) th.ink(.accent) else th.subtext.alpha(0.7));
    }
    for (dg.nodes, 0..) |nd, i| {
        const col = if (nd.depth == 0) th.ink(.accent) else colorOf(th, branchOf(dg, i) + 1);
        drawNodeShape(c, nd, col, c.hot == i, @intCast(i * 13));
        drawNodeText(c, nd, th.fg, nd.depth == 0);
    }
}

/// Which child of the root a node descends from.
fn branchOf(dg: *const Diagram, i: usize) usize {
    var cur = i;
    var steps: usize = 0;
    while (dg.nodes[cur].parent) |pa| : (steps += 1) {
        if (dg.nodes[pa].parent == null or steps > dg.nodes.len) break;
        cur = pa;
    }
    // index among the root's children
    const root = dg.nodes[cur].parent orelse return 0;
    var k: usize = 0;
    for (dg.nodes, 0..) |nd, j| {
        if (j == cur) return k;
        if (nd.parent == root) k += 1;
    }
    return k;
}

fn drawMind(c: Ctx) void {
    const p = c.p;
    const dg = c.dg;
    const th = p.th;
    var pts: [21]Pt = undefined;
    for (dg.nodes, 0..) |nd, i| {
        const pa_i = nd.parent orelse continue;
        const pa = dg.nodes[pa_i];
        const col = colorOf(th, nd.branch + 1);
        const w = @max(1, c.len(@max(3.2 - @as(f32, @floatFromInt(nd.depth)) * 0.65, 1.2)));
        const s: Pt = if (pa.depth == 0) .{ pa.x + nd.side * pa.w * 0.35, pa.y } else .{ pa.x + nd.side * pa.w / 2, pa.y + pa.h / 2 - 3 };
        const t: Pt = .{ nd.x - nd.side * nd.w / 2, nd.y + nd.h / 2 - 3 };
        const mx = (t[0] - s[0]) * 0.5;
        bezier(c.pt(s[0], s[1]), c.pt(s[0] + mx, s[1]), c.pt(t[0] - mx, t[1]), c.pt(t[0], t[1]), &pts);
        polyStroke(c, &pts, w, false, @intCast(i));
        // the underline the text sits on
        stroke(c, c.pt(t[0], t[1]), c.pt(nd.x + nd.side * nd.w / 2, t[1]), w, @intCast(i + 999));
        p.flush(if (c.hot == i) col else col.alpha(0.85));
    }
    for (dg.nodes, 0..) |nd, i| {
        if (nd.depth == 0) {
            drawNodeShape(c, nd, th.ink(.accent), c.hot == i, 7);
            drawNodeText(c, nd, th.fg, true);
        } else drawNodeText(c, nd, if (c.hot == i) colorOf(th, nd.branch + 1) else th.fg, nd.depth == 1);
    }
}

fn drawSeq(c: Ctx) void {
    const p = c.p;
    const dg = c.dg;
    const th = p.th;
    var head_h: f32 = 0;
    for (dg.nodes) |nd| head_h = @max(head_h, nd.h);
    const bottom_y = dg.h - head_h / 2 - 4;
    // lifelines
    for (dg.nodes, 0..) |nd, i| {
        const line = [_]Pt{ c.pt(nd.x, nd.y + nd.h / 2), c.pt(nd.x, bottom_y - head_h / 2) };
        polyStroke(c, &line, @max(1, c.len(1)), true, @intCast(i));
    }
    p.flush(th.surface2);
    const w = @max(1, c.len(1.3));
    for (dg.edges, 0..) |e, ei| {
        const A = dg.nodes[e.a];
        const B = dg.nodes[e.b];
        if (e.note) {
            const x0 = @min(A.x, B.x) - (if (e.a == e.b) @as(f32, 50) else 30);
            const x1 = @max(A.x, B.x) + (if (e.a == e.b) @as(f32, 50) else 30);
            const lines = std.mem.count(u8, e.label, "<br>") + 1;
            const h: f32 = @as(f32, @floatFromInt(lines)) * 13 + 10;
            const q = c.pt(x0, e.ya);
            p.r.border(.{ .x = q[0], .y = q[1], .w = c.len(x1 - x0), .h = c.len(h) }, th.bg.mix(th.yellow, 0.18), th.yellow.alpha(0.7), 1, c.len(3));
            p.text(e.label, q[0] + c.len(x1 - x0) / 2, q[1] + c.len(h) / 2 + c.len(small_size) * 0.36, p.file(.regular), c.len(small_size), th.fg, 0.5, c.len(x1 - x0 - 8));
            continue;
        }
        const col = th.fg.alpha(0.8);
        if (e.a == e.b) {
            const loop = [_]Pt{ c.pt(A.x, e.ya), c.pt(A.x + 34, e.ya), c.pt(A.x + 34, e.ya + 16), c.pt(A.x + 6, e.ya + 16) };
            polyStroke(c, &loop, w, e.dashed, @intCast(ei));
            p.flush(col);
            arrowHead(c, c.pt(A.x, e.ya + 16), c.pt(A.x + 10, e.ya + 16), c.len(7));
            p.flush(col);
            if (e.label.len > 0) p.text(e.label, c.pt(A.x + 40, 0)[0], c.pt(0, e.ya + 11)[1], p.file(.regular), c.len(small_size), th.subtext, 0, c.len(220));
            continue;
        }
        const dir: f32 = if (B.x > A.x) 1 else -1;
        const line = [_]Pt{ c.pt(A.x, e.ya), c.pt(B.x - dir * 6, e.ya) };
        polyStroke(c, &line, w, e.dashed, @intCast(ei));
        p.flush(col);
        arrowHead(c, c.pt(B.x, e.ya), c.pt(B.x - dir * 10, e.ya), c.len(7.5));
        p.flush(col);
        if (e.label.len > 0) p.text(e.label, c.pt((A.x + B.x) / 2, 0)[0], c.pt(0, e.ya - 5)[1], p.file(.regular), c.len(small_size), th.subtext, 0.5, c.len(@abs(B.x - A.x) - 6));
    }
    // the people at the top and the bottom
    for (dg.nodes, 0..) |nd, i| {
        var top = nd;
        drawNodeShape(c, top, th.ink(.accent), c.hot == i, @intCast(i));
        drawNodeText(c, top, th.fg, true);
        top.y = bottom_y;
        drawNodeShape(c, top, th.ink(.accent), false, @intCast(i + 50));
        drawNodeText(c, top, th.fg, true);
    }
}

fn drawSankey(p: *chart.Painter, dg: *const Diagram, area: gl.Rect) void {
    const th = p.th;
    const s = p.s;
    const nw = 10 * s;
    const top = area.y + 8 * s;
    const nl: f32 = @floatFromInt(@max(dg.layers, 1));
    const usable = area.w - nw;
    const xOf = struct {
        fn f(layer: u16, n_layers: f32, use: f32, x0: f32) f32 {
            if (n_layers <= 1) return x0 + use / 2;
            return x0 + use * @as(f32, @floatFromInt(layer)) / (n_layers - 1);
        }
    }.f;
    var hot: ?usize = null;
    for (dg.nodes, 0..) |nd, i| {
        const x = xOf(nd.layer, nl, usable, area.x);
        const rc: gl.Rect = .{ .x = x - 4 * s, .y = top + nd.y * s, .w = nw + 8 * s, .h = @max(nd.h * s, 4 * s) };
        if (rc.contains(p.mouse[0], p.mouse[1])) hot = i;
    }
    // ribbons
    var band: [2 * 25]Pt = undefined;
    for (dg.edges) |e| {
        if (e.back or e.note) continue;
        const A = dg.nodes[e.a];
        const B = dg.nodes[e.b];
        const k = A.pos;
        const th_px = @as(f32, @floatCast(e.value)) * k * s;
        const x0 = xOf(A.layer, nl, usable, area.x) + nw;
        const x1 = xOf(B.layer, nl, usable, area.x);
        const ya = top + (A.y + e.ya) * s;
        const yb = top + (B.y + e.yb) * s;
        for (0..25) |i| {
            const t = @as(f32, @floatFromInt(i)) / 24;
            const sm = t * t * (3 - 2 * t);
            const x = x0 + (x1 - x0) * t;
            const y = ya + (yb - ya) * sm;
            band[i] = .{ x, y };
            band[25 + i] = .{ x, y + th_px };
        }
        for (0..24) |i| {
            p.tri(band[i], band[i + 1], band[25 + i]);
            p.tri(band[i + 1], band[26 + i], band[25 + i]);
        }
        const lit = hot != null and (hot.? == e.a or hot.? == e.b);
        p.flush(colorOf(th, e.a).alpha(if (lit) 0.6 else if (hot != null) 0.15 else 0.32));
    }
    const f = p.file(.medium);
    const sz = 10 * s;
    for (dg.nodes, 0..) |nd, i| {
        const x = xOf(nd.layer, nl, usable, area.x);
        const y = top + nd.y * s;
        const h = @max(nd.h * s, 2);
        p.r.rect(x, y, nw, h, colorOf(th, i), 2 * s);
        var b: [48]u8 = undefined;
        const lab = std.fmt.bufPrint(&b, "{s}", .{nd.label}) catch nd.label;
        const last = nd.layer + 1 == dg.layers and dg.layers > 1;
        const tx = if (last) x - 6 * s else x + nw + 6 * s;
        p.text(lab, tx, y + h / 2 + sz * 0.36, f, sz, th.fg, if (last) 1 else 0, 160 * s);
    }
    if (hot) |i| {
        const nd = dg.nodes[i];
        var nb: [32]u8 = undefined;
        p.tipAdd(colorOf(th, i), "{s}", .{nd.label});
        p.tipAdd(null, "{s}", .{chart.fmtNum(&nb, nd.value)});
    }
}

fn drawTimeline(p: *chart.Painter, dg: *const Diagram, area: gl.Rect) void {
    const th = p.th;
    const s = p.s;
    const f_med = p.file(.semibold);
    const f_reg = p.file(.regular);
    const n = dg.nodes.len;
    if (timelineAcross(dg, area.w, s)) {
        const band = (22 + @as(f32, @floatFromInt(@max(dg.max_texts, 1))) * 13 + 8) * s;
        const axis = area.y + band + 12 * s;
        const colw = area.w / @as(f32, @floatFromInt(n));
        p.r.rect(area.x, axis - 1 * s, area.w, 2 * s, th.surface2, s);
        for (dg.nodes, 0..) |nd, i| {
            const cx = area.x + colw * (@as(f32, @floatFromInt(i)) + 0.5);
            const col = colorOf(th, if (dg.groups.len > 0) nd.group else i);
            p.dot(cx, axis, 5 * s, col);
            p.dot(cx, axis, 2.2 * s, th.bg);
            const up = i % 2 == 0;
            const max_w = colw * 2 - 8 * s;
            const tick_end = if (up) axis - 10 * s else axis + 10 * s;
            p.r.rect(cx - 0.5 * s, @min(axis, tick_end), 1 * s, 10 * s, col.alpha(0.6), 0);
            if (up) {
                var y = tick_end - 6 * s;
                var t = nd.texts.len;
                while (t > 0) {
                    t -= 1;
                    p.text(nd.texts[t], cx, y, f_reg, 9.5 * s, th.subtext, 0.5, max_w);
                    y -= 13 * s;
                }
                p.text(nd.label, cx, y, f_med, 10.5 * s, col, 0.5, max_w);
            } else {
                var y = tick_end + 14 * s;
                p.text(nd.label, cx, y, f_med, 10.5 * s, col, 0.5, max_w);
                for (nd.texts) |tx| {
                    y += 13 * s;
                    p.text(tx, cx, y, f_reg, 9.5 * s, th.subtext, 0.5, max_w);
                }
            }
        }
        return;
    }
    // down the page: the line on the left, periods beside it
    const lx = area.x + 110 * s;
    var y = area.y + 6 * s;
    const y_start = y;
    for (dg.nodes, 0..) |nd, i| {
        const col = colorOf(th, if (dg.groups.len > 0) nd.group else i);
        const h = (22 + @as(f32, @floatFromInt(@max(nd.texts.len, 1))) * 14) * s;
        p.dot(lx, y + 9 * s, 5 * s, col);
        p.dot(lx, y + 9 * s, 2.2 * s, th.bg);
        p.text(nd.label, lx - 14 * s, y + 13 * s, f_med, 10.5 * s, col, 1, 96 * s);
        var ty = y + 13 * s;
        for (nd.texts) |tx| {
            p.text(tx, lx + 16 * s, ty, f_reg, 10 * s, th.fg, 0, area.w - 130 * s);
            ty += 14 * s;
        }
        y += h;
    }
    p.r.rect(lx - 1 * s, y_start + 9 * s, 2 * s, @max(0, y - y_start - 30 * s), th.surface2.alpha(0.8), s);
    // dots go over the line: draw them again
    y = y_start;
    for (dg.nodes, 0..) |nd, i| {
        const col = colorOf(th, if (dg.groups.len > 0) nd.group else i);
        p.dot(lx, y + 9 * s, 5 * s, col);
        p.dot(lx, y + 9 * s, 2.2 * s, th.bg);
        y += (22 + @as(f32, @floatFromInt(@max(nd.texts.len, 1))) * 14) * s;
    }
}

fn drawGantt(p: *chart.Painter, dg: *const Diagram, area: gl.Rect) void {
    const th = p.th;
    const s = p.s;
    const f_reg = p.file(.regular);
    const f_med = p.file(.medium);
    const lw = @min(dg.label_w * s + 16 * s, area.w * 0.38);
    const x0 = area.x + lw;
    const x1 = area.x + area.w - 6 * s;
    const span: f32 = @floatFromInt(dg.day1 - dg.day0);
    const xOf = struct {
        fn f(d: i32, d0: i32, sp: f32, a: f32, b: f32) f32 {
            return a + (b - a) * @as(f32, @floatFromInt(d - d0)) / sp;
        }
    }.f;
    const top = area.y + 22 * s;
    const rows: f32 = @floatFromInt(dg.nodes.len + dg.groups.len);
    const bottom = top + rows * gantt_row * s;
    // ticks
    const months = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
    const target = @max(2, (x1 - x0) / (70 * s));
    const per_day = span / target;
    var b: [24]u8 = undefined;
    if (per_day <= 16) {
        const steps = [_]i32{ 1, 2, 7, 14 };
        var step: i32 = 14;
        for (steps) |st| if (@as(f32, @floatFromInt(st)) >= per_day) {
            step = st;
            break;
        };
        var d = dg.day0;
        while (d <= dg.day1) : (d += step) {
            const x = xOf(d, dg.day0, span, x0, x1);
            const cv = chart.civil(d);
            p.r.rect(x, top - 4 * s, 1, bottom - top + 4 * s, th.surface1.alpha(0.6), 0);
            const lab = std.fmt.bufPrint(&b, "{s} {d}", .{ months[@intCast(cv.m - 1)], @as(u32, @intCast(cv.d)) }) catch "";
            p.text(lab, x + 3 * s, top - 8 * s, f_reg, 9 * s, th.dim, 0, 70 * s);
        }
    } else {
        const c0 = chart.civil(dg.day0);
        const months_total = @as(f32, span) / 30.4;
        const every: i32 = if (months_total / target <= 1) 1 else if (months_total / target <= 3) 3 else if (months_total / target <= 6) 6 else 12;
        var y = c0.y;
        var mo = c0.m;
        var guard: usize = 0;
        while (guard < 400) : (guard += 1) {
            const d = chart.daysFrom(y, mo, 1);
            if (d > dg.day1) break;
            if (d >= dg.day0 and @mod(mo - 1, every) == 0) {
                const x = xOf(d, dg.day0, span, x0, x1);
                p.r.rect(x, top - 4 * s, 1, bottom - top + 4 * s, th.surface1.alpha(0.6), 0);
                const lab = if (every == 12 or mo == 1) std.fmt.bufPrint(&b, "{s} {d}", .{ months[@intCast(mo - 1)], @as(u32, @intCast(y)) }) catch "" else months[@intCast(mo - 1)];
                p.text(lab, x + 3 * s, top - 8 * s, f_reg, 9 * s, th.dim, 0, 70 * s);
            }
            mo += 1;
            if (mo > 12) {
                mo = 1;
                y += 1;
            }
        }
    }
    // rows
    var row: f32 = 0;
    var last_group: u16 = 0;
    var hot: ?usize = null;
    for (dg.nodes, 0..) |nd, i| {
        if (nd.group != last_group and nd.group > 0) {
            last_group = nd.group;
            const gy = top + row * gantt_row * s;
            p.text(dg.groups[nd.group - 1], area.x, gy + 15 * s, f_med, 10 * s, colorOf(th, nd.group), 0, lw - 8 * s);
            row += 1;
        }
        const y = top + row * gantt_row * s;
        const col = if (nd.flags & flag_crit != 0) th.red else colorOf(th, nd.group);
        p.text(nd.label, area.x + (if (nd.group > 0) 8 * s else 0), y + 15 * s, f_reg, 10 * s, th.fg, 0, lw - 12 * s);
        const bx0 = xOf(nd.d0, dg.day0, span, x0, x1);
        const bx1 = xOf(nd.d1, dg.day0, span, x0, x1);
        const bar: gl.Rect = .{ .x = bx0, .y = y + 4 * s, .w = @max(bx1 - bx0, 3 * s), .h = 14 * s };
        if (nd.flags & flag_milestone != 0 or nd.d1 == nd.d0) {
            const cy = y + 11 * s;
            const r = 6 * s;
            p.tri(.{ bx0, cy - r }, .{ bx0 + r, cy }, .{ bx0, cy + r });
            p.tri(.{ bx0, cy - r }, .{ bx0, cy + r }, .{ bx0 - r, cy });
            p.flush(col);
        } else {
            const fill = if (nd.flags & flag_done != 0) col.alpha(0.4) else col.alpha(0.85);
            if (nd.flags & flag_active != 0) p.r.border(bar, fill, th.fg, 1.5 * s, 4 * s) else p.r.rect(bar.x, bar.y, bar.w, bar.h, fill, 4 * s);
        }
        const row_rc: gl.Rect = .{ .x = area.x, .y = y, .w = area.w, .h = gantt_row * s };
        if (row_rc.contains(p.mouse[0], p.mouse[1])) hot = i;
        row += 1;
    }
    if (dg.today >= dg.day0 and dg.today <= dg.day1) {
        const x = xOf(dg.today, dg.day0, span, x0, x1);
        p.r.rect(x - 0.75 * s, top - 4 * s, 1.5 * s, bottom - top + 4 * s, th.red.alpha(0.75), 0);
    }
    if (hot) |i| {
        const nd = dg.nodes[i];
        var b0: [16]u8 = undefined;
        var b1: [16]u8 = undefined;
        p.tipAdd(colorOf(th, nd.group), "{s}", .{nd.label});
        p.tipAdd(null, "{s} → {s} · {d} days", .{ chart.dayStr(&b0, nd.d0), chart.dayStr(&b1, nd.d1 - 1), nd.d1 - nd.d0 });
    }
}

test "flow parses arrows, shapes and labels" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const dg = try build(arena.allocator(), .flow, "LR", "A[Start] --> B{Ok?}\nB -->|yes| C((Done))\nB -- no --> A\nX & Y -> C: both", null);
    try std.testing.expect(dg.across);
    try std.testing.expectEqual(@as(usize, 5), dg.nodes.len);
    try std.testing.expectEqual(@as(usize, 5), dg.edges.len);
    try std.testing.expectEqualStrings("Start", dg.nodes[0].label);
    try std.testing.expectEqual(Shape.diamond, dg.nodes[1].shape);
    try std.testing.expectEqualStrings("yes", dg.edges[1].label);
    try std.testing.expectEqualStrings("no", dg.edges[2].label);
    try std.testing.expect(dg.edges[2].back);
    try std.testing.expectEqualStrings("both", dg.edges[4].label);
    try std.testing.expect(dg.w > 0 and dg.h > 0);
}

test "outline makes a tree; gantt reads dates and lengths" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const t = try build(arena.allocator(), .mind, "", "Plan\n  Research\n    Papers\n  Build\n- Ship", null);
    try std.testing.expect(t.outline);
    try std.testing.expectEqual(@as(usize, 5), t.nodes.len);
    try std.testing.expectEqual(@as(?u16, 0), t.nodes[1].parent);
    try std.testing.expectEqual(@as(?u16, 1), t.nodes[2].parent);
    const g = try build(arena.allocator(), .gantt, "", "section Make\nDesign :d1, 2026-01-05, 10d\nBuild :after d1, 2w\nLaunch 2026-02-01 milestone", null);
    try std.testing.expectEqual(@as(usize, 3), g.nodes.len);
    try std.testing.expectEqual(g.nodes[0].d1, g.nodes[1].d0);
    try std.testing.expectEqual(@as(i32, 14), g.nodes[1].d1 - g.nodes[1].d0);
    try std.testing.expect(g.nodes[2].flags & flag_milestone != 0);
}
