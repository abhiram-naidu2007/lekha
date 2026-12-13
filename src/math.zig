const std = @import("std");
const c = @import("c");
const font = @import("font.zig");
const gl = @import("gl.zig");
const theme = @import("theme.zig");

pub const ref_px: f32 = 100;

pub const Item = struct {
    rule: bool = false,
    err: bool = false,
    gid: u32 = 0,
    rel: f32 = 1,
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 0,
    h: f32 = 0,
};

pub const Formula = struct {
    items: []Item,
    w: f32,
    h: f32,
    d: f32,
    file: u32,
};

const Cls = enum(u3) { ord, op, bin, rel, open, close, punct, inner };
const Style = enum(u2) { d, t, s, ss };
const Var = enum { normal, rm, it, bf, bb, cal, frak, sf, tt, bsym };

const Node = union(enum) {
    sym: struct { cp: u21, cls: Cls, v: Var = .normal },
    word: struct { text: []const u8, cls: Cls, v: Var = .rm },
    group: []Node,
    frac: struct { num: []Node, den: []Node, rule: bool = true, style: ?Style = null },
    sqrt: struct { body: []Node, index: ?[]Node },
    scripts: struct { base: *Node, sup: ?[]Node, sub: ?[]Node },
    op: struct { cp: u21 = 0, text: []const u8 = "", limits: bool },
    fenced: struct { left: u21, body: []Node, right: u21 },
    big: struct { cp: u21, k: f32, cls: Cls },
    accent: struct { cp: u21, body: []Node },
    bar: struct { body: []Node, under: bool },
    space: f32,
    matrix: struct { rows: [][][]Node, left: u21, right: u21, mode: enum { center, cases, aligned } },
    err: []const u8,
};

const Sym = struct { n: []const u8, cp: u21, cls: Cls };
const syms = [_]Sym{
    .{ .n = "alpha", .cp = 0x3B1, .cls = .ord },           .{ .n = "beta", .cp = 0x3B2, .cls = .ord },            .{ .n = "gamma", .cp = 0x3B3, .cls = .ord },
    .{ .n = "delta", .cp = 0x3B4, .cls = .ord },           .{ .n = "epsilon", .cp = 0x3F5, .cls = .ord },         .{ .n = "varepsilon", .cp = 0x3B5, .cls = .ord },
    .{ .n = "zeta", .cp = 0x3B6, .cls = .ord },            .{ .n = "eta", .cp = 0x3B7, .cls = .ord },             .{ .n = "theta", .cp = 0x3B8, .cls = .ord },
    .{ .n = "vartheta", .cp = 0x3D1, .cls = .ord },        .{ .n = "iota", .cp = 0x3B9, .cls = .ord },            .{ .n = "kappa", .cp = 0x3BA, .cls = .ord },
    .{ .n = "lambda", .cp = 0x3BB, .cls = .ord },          .{ .n = "mu", .cp = 0x3BC, .cls = .ord },              .{ .n = "nu", .cp = 0x3BD, .cls = .ord },
    .{ .n = "xi", .cp = 0x3BE, .cls = .ord },              .{ .n = "pi", .cp = 0x3C0, .cls = .ord },              .{ .n = "varpi", .cp = 0x3D6, .cls = .ord },
    .{ .n = "rho", .cp = 0x3C1, .cls = .ord },             .{ .n = "varrho", .cp = 0x3F1, .cls = .ord },          .{ .n = "sigma", .cp = 0x3C3, .cls = .ord },
    .{ .n = "varsigma", .cp = 0x3C2, .cls = .ord },        .{ .n = "tau", .cp = 0x3C4, .cls = .ord },             .{ .n = "upsilon", .cp = 0x3C5, .cls = .ord },
    .{ .n = "phi", .cp = 0x3D5, .cls = .ord },             .{ .n = "varphi", .cp = 0x3C6, .cls = .ord },          .{ .n = "chi", .cp = 0x3C7, .cls = .ord },
    .{ .n = "psi", .cp = 0x3C8, .cls = .ord },             .{ .n = "omega", .cp = 0x3C9, .cls = .ord },           .{ .n = "Gamma", .cp = 0x393, .cls = .ord },
    .{ .n = "Delta", .cp = 0x394, .cls = .ord },           .{ .n = "Theta", .cp = 0x398, .cls = .ord },           .{ .n = "Lambda", .cp = 0x39B, .cls = .ord },
    .{ .n = "Xi", .cp = 0x39E, .cls = .ord },              .{ .n = "Pi", .cp = 0x3A0, .cls = .ord },              .{ .n = "Sigma", .cp = 0x3A3, .cls = .ord },
    .{ .n = "Upsilon", .cp = 0x3A5, .cls = .ord },         .{ .n = "Phi", .cp = 0x3A6, .cls = .ord },             .{ .n = "Psi", .cp = 0x3A8, .cls = .ord },
    .{ .n = "Omega", .cp = 0x3A9, .cls = .ord },           .{ .n = "infty", .cp = 0x221E, .cls = .ord },          .{ .n = "partial", .cp = 0x2202, .cls = .ord },
    .{ .n = "nabla", .cp = 0x2207, .cls = .ord },          .{ .n = "forall", .cp = 0x2200, .cls = .ord },         .{ .n = "exists", .cp = 0x2203, .cls = .ord },
    .{ .n = "nexists", .cp = 0x2204, .cls = .ord },        .{ .n = "emptyset", .cp = 0x2205, .cls = .ord },       .{ .n = "varnothing", .cp = 0x2205, .cls = .ord },
    .{ .n = "hbar", .cp = 0x210F, .cls = .ord },           .{ .n = "ell", .cp = 0x2113, .cls = .ord },            .{ .n = "angle", .cp = 0x2220, .cls = .ord },
    .{ .n = "triangle", .cp = 0x25B3, .cls = .ord },       .{ .n = "prime", .cp = 0x2032, .cls = .ord },          .{ .n = "neg", .cp = 0xAC, .cls = .ord },
    .{ .n = "lnot", .cp = 0xAC, .cls = .ord },             .{ .n = "Re", .cp = 0x211C, .cls = .ord },             .{ .n = "Im", .cp = 0x2111, .cls = .ord },
    .{ .n = "aleph", .cp = 0x2135, .cls = .ord },          .{ .n = "wp", .cp = 0x2118, .cls = .ord },             .{ .n = "top", .cp = 0x22A4, .cls = .ord },
    .{ .n = "bot", .cp = 0x22A5, .cls = .ord },            .{ .n = "degree", .cp = 0xB0, .cls = .ord },           .{ .n = "imath", .cp = 0x1D6A4, .cls = .ord },
    .{ .n = "ldots", .cp = 0x2026, .cls = .inner },        .{ .n = "dots", .cp = 0x2026, .cls = .inner },         .{ .n = "cdots", .cp = 0x22EF, .cls = .inner },
    .{ .n = "vdots", .cp = 0x22EE, .cls = .ord },          .{ .n = "ddots", .cp = 0x22F1, .cls = .inner },        .{ .n = "dotsc", .cp = 0x2026, .cls = .inner },
    .{ .n = "pm", .cp = 0xB1, .cls = .bin },               .{ .n = "mp", .cp = 0x2213, .cls = .bin },             .{ .n = "times", .cp = 0xD7, .cls = .bin },
    .{ .n = "div", .cp = 0xF7, .cls = .bin },              .{ .n = "cdot", .cp = 0x22C5, .cls = .bin },           .{ .n = "ast", .cp = 0x2217, .cls = .bin },
    .{ .n = "star", .cp = 0x22C6, .cls = .bin },           .{ .n = "circ", .cp = 0x2218, .cls = .bin },           .{ .n = "bullet", .cp = 0x2219, .cls = .bin },
    .{ .n = "cap", .cp = 0x2229, .cls = .bin },            .{ .n = "cup", .cp = 0x222A, .cls = .bin },            .{ .n = "wedge", .cp = 0x2227, .cls = .bin },
    .{ .n = "land", .cp = 0x2227, .cls = .bin },           .{ .n = "vee", .cp = 0x2228, .cls = .bin },            .{ .n = "lor", .cp = 0x2228, .cls = .bin },
    .{ .n = "oplus", .cp = 0x2295, .cls = .bin },          .{ .n = "ominus", .cp = 0x2296, .cls = .bin },         .{ .n = "otimes", .cp = 0x2297, .cls = .bin },
    .{ .n = "odot", .cp = 0x2299, .cls = .bin },           .{ .n = "setminus", .cp = 0x2216, .cls = .bin },       .{ .n = "dagger", .cp = 0x2020, .cls = .bin },
    .{ .n = "leq", .cp = 0x2264, .cls = .rel },            .{ .n = "le", .cp = 0x2264, .cls = .rel },             .{ .n = "geq", .cp = 0x2265, .cls = .rel },
    .{ .n = "ge", .cp = 0x2265, .cls = .rel },             .{ .n = "neq", .cp = 0x2260, .cls = .rel },            .{ .n = "ne", .cp = 0x2260, .cls = .rel },
    .{ .n = "equiv", .cp = 0x2261, .cls = .rel },          .{ .n = "approx", .cp = 0x2248, .cls = .rel },         .{ .n = "sim", .cp = 0x223C, .cls = .rel },
    .{ .n = "simeq", .cp = 0x2243, .cls = .rel },          .{ .n = "cong", .cp = 0x2245, .cls = .rel },           .{ .n = "propto", .cp = 0x221D, .cls = .rel },
    .{ .n = "in", .cp = 0x2208, .cls = .rel },             .{ .n = "notin", .cp = 0x2209, .cls = .rel },          .{ .n = "ni", .cp = 0x220B, .cls = .rel },
    .{ .n = "subset", .cp = 0x2282, .cls = .rel },         .{ .n = "supset", .cp = 0x2283, .cls = .rel },         .{ .n = "subseteq", .cp = 0x2286, .cls = .rel },
    .{ .n = "supseteq", .cp = 0x2287, .cls = .rel },       .{ .n = "ll", .cp = 0x226A, .cls = .rel },             .{ .n = "gg", .cp = 0x226B, .cls = .rel },
    .{ .n = "to", .cp = 0x2192, .cls = .rel },             .{ .n = "rightarrow", .cp = 0x2192, .cls = .rel },     .{ .n = "leftarrow", .cp = 0x2190, .cls = .rel },
    .{ .n = "gets", .cp = 0x2190, .cls = .rel },           .{ .n = "Rightarrow", .cp = 0x21D2, .cls = .rel },     .{ .n = "Leftarrow", .cp = 0x21D0, .cls = .rel },
    .{ .n = "leftrightarrow", .cp = 0x2194, .cls = .rel }, .{ .n = "Leftrightarrow", .cp = 0x21D4, .cls = .rel }, .{ .n = "iff", .cp = 0x27FA, .cls = .rel },
    .{ .n = "implies", .cp = 0x27F9, .cls = .rel },        .{ .n = "impliedby", .cp = 0x27F8, .cls = .rel },      .{ .n = "mapsto", .cp = 0x21A6, .cls = .rel },
    .{ .n = "longrightarrow", .cp = 0x27F6, .cls = .rel }, .{ .n = "longleftarrow", .cp = 0x27F5, .cls = .rel },  .{ .n = "uparrow", .cp = 0x2191, .cls = .rel },
    .{ .n = "downarrow", .cp = 0x2193, .cls = .rel },      .{ .n = "perp", .cp = 0x27C2, .cls = .rel },           .{ .n = "parallel", .cp = 0x2225, .cls = .rel },
    .{ .n = "mid", .cp = 0x2223, .cls = .rel },            .{ .n = "vdash", .cp = 0x22A2, .cls = .rel },          .{ .n = "models", .cp = 0x22A8, .cls = .rel },
    .{ .n = "prec", .cp = 0x227A, .cls = .rel },           .{ .n = "succ", .cp = 0x227B, .cls = .rel },           .{ .n = "doteq", .cp = 0x2250, .cls = .rel },
    .{ .n = "coloneqq", .cp = 0x2254, .cls = .rel },       .{ .n = "triangleq", .cp = 0x225C, .cls = .rel },      .{ .n = "leqslant", .cp = 0x2A7D, .cls = .rel },
    .{ .n = "geqslant", .cp = 0x2A7E, .cls = .rel },       .{ .n = "colon", .cp = 0x3A, .cls = .punct },          .{ .n = "lbrace", .cp = '{', .cls = .open },
    .{ .n = "rbrace", .cp = '}', .cls = .close },          .{ .n = "langle", .cp = 0x27E8, .cls = .open },        .{ .n = "rangle", .cp = 0x27E9, .cls = .close },
    .{ .n = "lfloor", .cp = 0x230A, .cls = .open },        .{ .n = "rfloor", .cp = 0x230B, .cls = .close },       .{ .n = "lceil", .cp = 0x2308, .cls = .open },
    .{ .n = "rceil", .cp = 0x2309, .cls = .close },        .{ .n = "vert", .cp = '|', .cls = .ord },              .{ .n = "Vert", .cp = 0x2016, .cls = .ord },
    .{ .n = "lvert", .cp = '|', .cls = .open },            .{ .n = "rvert", .cp = '|', .cls = .close },           .{ .n = "lVert", .cp = 0x2016, .cls = .open },
    .{ .n = "rVert", .cp = 0x2016, .cls = .close },        .{ .n = "backslash", .cp = '\\', .cls = .ord },        .{ .n = "therefore", .cp = 0x2234, .cls = .rel },
    .{ .n = "because", .cp = 0x2235, .cls = .rel },        .{ .n = "checkmark", .cp = 0x2713, .cls = .ord },      .{ .n = "square", .cp = 0x25A1, .cls = .ord },
    .{ .n = "blacksquare", .cp = 0x25A0, .cls = .ord },    .{ .n = "qed", .cp = 0x220E, .cls = .ord },            .{ .n = "S", .cp = 0xA7, .cls = .ord },
    .{ .n = "P", .cp = 0xB6, .cls = .ord },                .{ .n = "dagger", .cp = 0x2020, .cls = .ord },         .{ .n = "circledast", .cp = 0x229B, .cls = .bin },
};

const Big = struct { n: []const u8, cp: u21, limits: bool };
const bigs = [_]Big{
    .{ .n = "sum", .cp = 0x2211, .limits = true },      .{ .n = "prod", .cp = 0x220F, .limits = true },      .{ .n = "coprod", .cp = 0x2210, .limits = true },
    .{ .n = "int", .cp = 0x222B, .limits = false },     .{ .n = "iint", .cp = 0x222C, .limits = false },     .{ .n = "iiint", .cp = 0x222D, .limits = false },
    .{ .n = "oint", .cp = 0x222E, .limits = false },    .{ .n = "bigcup", .cp = 0x22C3, .limits = true },    .{ .n = "bigcap", .cp = 0x22C2, .limits = true },
    .{ .n = "bigoplus", .cp = 0x2A01, .limits = true }, .{ .n = "bigotimes", .cp = 0x2A02, .limits = true }, .{ .n = "bigvee", .cp = 0x22C1, .limits = true },
    .{ .n = "bigwedge", .cp = 0x22C0, .limits = true }, .{ .n = "bigsqcup", .cp = 0x2A06, .limits = true },
};

const funcs = [_][]const u8{ "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh", "coth", "log", "ln", "lg", "exp", "deg", "dim", "ker", "hom", "arg", "Pr", "gcd", "det" };
const lim_funcs = [_][]const u8{ "lim", "limsup", "liminf", "max", "min", "sup", "inf", "det", "gcd", "Pr", "argmax", "argmin" };

const Accent = struct { n: []const u8, cp: u21 };
const accents = [_]Accent{
    .{ .n = "hat", .cp = 0x302 },      .{ .n = "widehat", .cp = 0x302 }, .{ .n = "tilde", .cp = 0x303 }, .{ .n = "widetilde", .cp = 0x303 },
    .{ .n = "bar", .cp = 0x304 },      .{ .n = "vec", .cp = 0x20D7 },    .{ .n = "dot", .cp = 0x307 },   .{ .n = "ddot", .cp = 0x308 },
    .{ .n = "check", .cp = 0x30C },    .{ .n = "breve", .cp = 0x306 },   .{ .n = "acute", .cp = 0x301 }, .{ .n = "grave", .cp = 0x300 },
    .{ .n = "mathring", .cp = 0x30A },
};

const Parser = struct {
    al: std.mem.Allocator,
    s: []const u8,
    i: usize = 0,

    fn skipWs(p: *Parser) void {
        while (p.i < p.s.len and (p.s[p.i] == ' ' or p.s[p.i] == '\t' or p.s[p.i] == '\n' or p.s[p.i] == '\r')) p.i += 1;
    }

    fn peek(p: *Parser) ?u8 {
        p.skipWs();
        return if (p.i < p.s.len) p.s[p.i] else null;
    }

    fn cmdName(p: *Parser) []const u8 {
        const st = p.i;
        if (p.i < p.s.len and std.ascii.isAlphabetic(p.s[p.i])) {
            while (p.i < p.s.len and std.ascii.isAlphabetic(p.s[p.i])) p.i += 1;
        } else if (p.i < p.s.len) p.i += 1;
        return p.s[st..p.i];
    }

    fn list(p: *Parser, stop: []const u8) error{OutOfMemory}![]Node {
        var out: std.ArrayList(Node) = .empty;
        while (true) {
            const ch = p.peek() orelse break;
            if (std.mem.indexOfScalar(u8, stop, ch) != null) break;
            if (ch == '\\' and p.i + 1 < p.s.len) {
                const save = p.i;
                p.i += 1;
                const nm = p.cmdName();
                if ((std.mem.eql(u8, nm, "right") and std.mem.indexOfScalar(u8, stop, 'R') != null) or
                    (std.mem.eql(u8, nm, "\\") and std.mem.indexOfScalar(u8, stop, 'N') != null) or
                    (std.mem.eql(u8, nm, "end") and std.mem.indexOfScalar(u8, stop, 'E') != null))
                {
                    p.i = save;
                    break;
                }
                p.i = save;
            }
            if (ch == '^' or ch == '_' or ch == '\'') {
                p.i += 1;
                var base: *Node = undefined;
                var sup: ?[]Node = null;
                var sub: ?[]Node = null;
                if (out.items.len > 0 and out.items[out.items.len - 1] == .scripts) {
                    const prev = out.pop().?;
                    base = prev.scripts.base;
                    sup = prev.scripts.sup;
                    sub = prev.scripts.sub;
                } else {
                    base = try p.al.create(Node);
                    base.* = if (out.items.len > 0) out.pop().? else .{ .group = &.{} };
                }
                if (ch == '\'') {
                    var primes: std.ArrayList(Node) = .empty;
                    try primes.append(p.al, .{ .sym = .{ .cp = 0x2032, .cls = .ord, .v = .rm } });
                    while (p.i < p.s.len and p.s[p.i] == '\'') : (p.i += 1) try primes.append(p.al, .{ .sym = .{ .cp = 0x2032, .cls = .ord, .v = .rm } });
                    if (sup) |old| {
                        try primes.appendSlice(p.al, old);
                    }
                    sup = try primes.toOwnedSlice(p.al);
                } else {
                    const arg = try p.argument();
                    if (ch == '^') sup = arg else sub = arg;
                }
                try out.append(p.al, .{ .scripts = .{ .base = base, .sup = sup, .sub = sub } });
                continue;
            }
            const n = try p.atom() orelse continue;
            try out.append(p.al, n);
        }
        return out.toOwnedSlice(p.al);
    }

    fn argument(p: *Parser) error{OutOfMemory}![]Node {
        const ch = p.peek() orelse return &.{};
        if (ch == '{') {
            p.i += 1;
            const l = try p.list("}");
            if (p.peek() == '}') p.i += 1;
            return l;
        }
        const n = try p.atom() orelse return &.{};
        const one = try p.al.alloc(Node, 1);
        one[0] = n;
        return one;
    }

    fn rawArg(p: *Parser) []const u8 {
        p.skipWs();
        if (p.i >= p.s.len) return "";
        if (p.s[p.i] != '{') {
            const st = p.i;
            p.i += std.unicode.utf8ByteSequenceLength(p.s[p.i]) catch 1;
            return p.s[st..@min(p.i, p.s.len)];
        }
        p.i += 1;
        const st = p.i;
        var depth: usize = 1;
        while (p.i < p.s.len) : (p.i += 1) {
            if (p.s[p.i] == '{') depth += 1;
            if (p.s[p.i] == '}') {
                depth -= 1;
                if (depth == 0) break;
            }
        }
        const out = p.s[st..@min(p.i, p.s.len)];
        if (p.i < p.s.len) p.i += 1;
        return out;
    }

    fn delim(p: *Parser) u21 {
        const ch = p.peek() orelse return 0;
        if (ch == '\\') {
            p.i += 1;
            const nm = p.cmdName();
            if (std.mem.eql(u8, nm, "{")) return '{';
            if (std.mem.eql(u8, nm, "}")) return '}';
            if (std.mem.eql(u8, nm, "|")) return 0x2016;
            for (syms) |s| if (std.mem.eql(u8, s.n, nm)) return s.cp;
            return 0;
        }
        p.i += 1;
        if (ch == '.') return 0;
        return ch;
    }

    fn styled(p: *Parser, v: Var) error{OutOfMemory}!Node {
        const arg = try p.argument();
        for (arg) |*n| restyle(n, v);
        return .{ .group = arg };
    }

    fn atom(p: *Parser) error{OutOfMemory}!?Node {
        const ch = p.peek() orelse return null;
        if (ch == '{') {
            return .{ .group = try p.argument() };
        }
        if (ch == '}') {
            p.i += 1;
            return null;
        }
        if (ch == '&') {
            p.i += 1;
            return null;
        }
        if (ch == '\\') {
            p.i += 1;
            const nm = p.cmdName();
            return try p.command(nm);
        }
        const len = std.unicode.utf8ByteSequenceLength(ch) catch 1;
        const end = @min(p.i + len, p.s.len);
        const cp = std.unicode.utf8Decode(p.s[p.i..end]) catch '?';
        p.i = end;
        const cls: Cls = switch (cp) {
            '+', '-', '*', 0x2212, 0xB1, 0xD7, 0xF7, 0x22C5 => .bin,
            '=', '<', '>', ':', 0x2264, 0x2265, 0x2260, 0x2248, 0x2192 => .rel,
            '(', '[' => .open,
            ')', ']', '!', '?' => .close,
            ',', ';' => .punct,
            else => .ord,
        };
        return .{ .sym = .{ .cp = if (cp == '-') 0x2212 else if (cp == '*') 0x2217 else cp, .cls = cls } };
    }

    fn command(p: *Parser, nm: []const u8) error{OutOfMemory}!?Node {
        const eq = std.mem.eql;
        if (nm.len == 1) switch (nm[0]) {
            ',' => return .{ .space = 3 },
            ':', '>' => return .{ .space = 4 },
            ';' => return .{ .space = 5 },
            '!' => return .{ .space = -3 },
            ' ' => return .{ .space = 6 },
            '{' => return .{ .sym = .{ .cp = '{', .cls = .open } },
            '}' => return .{ .sym = .{ .cp = '}', .cls = .close } },
            '|' => return .{ .sym = .{ .cp = 0x2016, .cls = .ord } },
            '%', '$', '#', '&', '_' => return .{ .sym = .{ .cp = nm[0], .cls = .ord, .v = .rm } },
            '\\' => return null,
            else => {},
        };
        if (eq(u8, nm, "quad")) return .{ .space = 18 };
        if (eq(u8, nm, "qquad")) return .{ .space = 36 };
        if (eq(u8, nm, "frac") or eq(u8, nm, "dfrac") or eq(u8, nm, "tfrac") or eq(u8, nm, "cfrac")) {
            const num = try p.argument();
            const den = try p.argument();
            return .{ .frac = .{ .num = num, .den = den, .style = if (eq(u8, nm, "dfrac") or eq(u8, nm, "cfrac")) .d else if (eq(u8, nm, "tfrac")) .t else null } };
        }
        if (eq(u8, nm, "binom") or eq(u8, nm, "dbinom") or eq(u8, nm, "tbinom")) {
            const num = try p.argument();
            const den = try p.argument();
            const inner = try p.al.alloc(Node, 1);
            inner[0] = .{ .frac = .{ .num = num, .den = den, .rule = false } };
            return .{ .fenced = .{ .left = '(', .body = inner, .right = ')' } };
        }
        if (eq(u8, nm, "sqrt")) {
            var index: ?[]Node = null;
            if (p.peek() == '[') {
                p.i += 1;
                index = try p.list("]");
                if (p.peek() == ']') p.i += 1;
            }
            return .{ .sqrt = .{ .body = try p.argument(), .index = index } };
        }
        if (eq(u8, nm, "left")) {
            const l = p.delim();
            const body = try p.list("R");
            var r: u21 = 0;
            if (p.peek() == '\\') {
                p.i += 1;
                _ = p.cmdName();
                r = p.delim();
            }
            return .{ .fenced = .{ .left = l, .body = body, .right = r } };
        }
        if (eq(u8, nm, "right")) return null;
        const bigsz = [_]struct { n: []const u8, k: f32 }{ .{ .n = "big", .k = 1.2 }, .{ .n = "Big", .k = 1.8 }, .{ .n = "bigg", .k = 2.4 }, .{ .n = "Bigg", .k = 3.0 } };
        for (bigsz) |b| for ([_][]const u8{ "", "l", "r", "m" }) |suf| {
            if (nm.len == b.n.len + suf.len and std.mem.startsWith(u8, nm, b.n) and eq(u8, nm[b.n.len..], suf)) {
                const cp = p.delim();
                const cls: Cls = if (eq(u8, suf, "l")) .open else if (eq(u8, suf, "r")) .close else if (eq(u8, suf, "m")) .rel else .ord;
                return .{ .big = .{ .cp = cp, .k = b.k, .cls = cls } };
            }
        };
        if (eq(u8, nm, "text") or eq(u8, nm, "textrm") or eq(u8, nm, "textnormal") or eq(u8, nm, "mbox") or eq(u8, nm, "textit") or eq(u8, nm, "textbf")) {
            const t = p.rawArg();
            return .{ .word = .{ .text = t, .cls = .ord, .v = if (eq(u8, nm, "textit")) .it else if (eq(u8, nm, "textbf")) .bf else .rm } };
        }
        if (eq(u8, nm, "operatorname")) return .{ .op = .{ .text = p.rawArg(), .limits = false } };
        if (eq(u8, nm, "mathrm") or eq(u8, nm, "rm")) return try p.styled(.rm);
        if (eq(u8, nm, "mathit")) return try p.styled(.it);
        if (eq(u8, nm, "mathbf") or eq(u8, nm, "bf")) return try p.styled(.bf);
        if (eq(u8, nm, "mathbb")) return try p.styled(.bb);
        if (eq(u8, nm, "mathcal") or eq(u8, nm, "mathscr")) return try p.styled(.cal);
        if (eq(u8, nm, "mathfrak")) return try p.styled(.frak);
        if (eq(u8, nm, "mathsf")) return try p.styled(.sf);
        if (eq(u8, nm, "mathtt")) return try p.styled(.tt);
        if (eq(u8, nm, "boldsymbol") or eq(u8, nm, "bm")) return try p.styled(.bsym);
        if (eq(u8, nm, "overline")) return .{ .bar = .{ .body = try p.argument(), .under = false } };
        if (eq(u8, nm, "underline")) return .{ .bar = .{ .body = try p.argument(), .under = true } };
        if (eq(u8, nm, "displaystyle") or eq(u8, nm, "textstyle") or eq(u8, nm, "limits") or eq(u8, nm, "nolimits") or eq(u8, nm, "nonumber") or eq(u8, nm, "notag")) return null;
        if (eq(u8, nm, "begin")) return try p.environment(p.rawArg());
        if (eq(u8, nm, "not")) {
            const n = try p.atom() orelse return null;
            if (n == .sym) {
                const neg: u21 = switch (n.sym.cp) {
                    '=' => 0x2260,
                    0x2208 => 0x2209,
                    0x2282 => 0x2284,
                    0x2286 => 0x2288,
                    0x2261 => 0x2262,
                    '<' => 0x226E,
                    '>' => 0x226F,
                    0x2264 => 0x2270,
                    0x2265 => 0x2271,
                    0x223C => 0x2241,
                    0x2248 => 0x2249,
                    else => n.sym.cp,
                };
                return .{ .sym = .{ .cp = neg, .cls = .rel } };
            }
            return n;
        }
        for (accents) |a| if (eq(u8, a.n, nm)) return .{ .accent = .{ .cp = a.cp, .body = try p.argument() } };
        for (bigs) |b| if (eq(u8, b.n, nm)) return .{ .op = .{ .cp = b.cp, .limits = b.limits } };
        for (lim_funcs) |f| if (eq(u8, f, nm)) return .{ .op = .{ .text = nm, .limits = true } };
        for (funcs) |f| if (eq(u8, f, nm)) return .{ .op = .{ .text = nm, .limits = false } };
        for (syms) |s| if (eq(u8, s.n, nm)) return .{ .sym = .{ .cp = s.cp, .cls = s.cls } };
        return .{ .err = nm };
    }

    fn environment(p: *Parser, env: []const u8) error{OutOfMemory}!?Node {
        const eq = std.mem.eql;
        var rows: std.ArrayList([][]Node) = .empty;
        var row: std.ArrayList([]Node) = .empty;
        while (true) {
            const cell = try p.list("&NE");
            try row.append(p.al, cell);
            const ch = p.peek() orelse break;
            if (ch == '&') {
                p.i += 1;
                continue;
            }
            if (ch == '\\') {
                p.i += 1;
                const nm = p.cmdName();
                if (eq(u8, nm, "\\")) {
                    try rows.append(p.al, try row.toOwnedSlice(p.al));
                    continue;
                }
                if (eq(u8, nm, "end")) {
                    _ = p.rawArg();
                    break;
                }
            }
            break;
        }
        if (row.items.len > 0 and !(row.items.len == 1 and row.items[0].len == 0)) try rows.append(p.al, try row.toOwnedSlice(p.al));
        var l: u21 = 0;
        var r: u21 = 0;
        var mode: @FieldType(@FieldType(Node, "matrix"), "mode") = .center;
        if (eq(u8, env, "pmatrix")) {
            l = '(';
            r = ')';
        } else if (eq(u8, env, "bmatrix")) {
            l = '[';
            r = ']';
        } else if (eq(u8, env, "Bmatrix")) {
            l = '{';
            r = '}';
        } else if (eq(u8, env, "vmatrix")) {
            l = '|';
            r = '|';
        } else if (eq(u8, env, "Vmatrix")) {
            l = 0x2016;
            r = 0x2016;
        } else if (eq(u8, env, "cases")) {
            l = '{';
            mode = .cases;
        } else if (eq(u8, env, "aligned") or eq(u8, env, "align") or eq(u8, env, "align*") or eq(u8, env, "split") or eq(u8, env, "gathered")) {
            mode = if (eq(u8, env, "gathered")) .center else .aligned;
        }
        return .{ .matrix = .{ .rows = try rows.toOwnedSlice(p.al), .left = l, .right = r, .mode = mode } };
    }
};

fn restyle(n: *Node, v: Var) void {
    switch (n.*) {
        .sym => |*s| s.v = v,
        .word => |*w| w.v = v,
        .group => |g| for (g) |*k| restyle(k, v),
        .scripts => |s| restyle(s.base, v),
        else => {},
    }
}

fn mapVar(cp: u21, v: Var) u21 {
    const isU = cp >= 'A' and cp <= 'Z';
    const isL = cp >= 'a' and cp <= 'z';
    const isD = cp >= '0' and cp <= '9';
    const gl_ = cp >= 0x3B1 and cp <= 0x3C9;
    const gu = cp >= 0x391 and cp <= 0x3A9;
    switch (v) {
        .normal, .it => {
            if (v == .normal and isD) return cp;
            if (cp == 'h') return 0x210E;
            if (isU) return 0x1D434 + (cp - 'A');
            if (isL) return 0x1D44E + (cp - 'a');
            if (gl_) return 0x1D6FC + (cp - 0x3B1);
            if (v == .it and gu) return 0x1D6E2 + (cp - 0x391);
            if (cp == 0x3F5) return 0x1D716;
            if (cp == 0x3D1) return 0x1D717;
            if (cp == 0x3D5) return 0x1D719;
            if (cp == 0x3F1) return 0x1D71A;
            if (cp == 0x3D6) return 0x1D71B;
            return cp;
        },
        .rm => return cp,
        .bf => {
            if (isU) return 0x1D400 + (cp - 'A');
            if (isL) return 0x1D41A + (cp - 'a');
            if (isD) return 0x1D7CE + (cp - '0');
            if (gu) return 0x1D6A8 + (cp - 0x391);
            if (gl_) return 0x1D6C2 + (cp - 0x3B1);
            return cp;
        },
        .bsym => {
            if (isU) return 0x1D468 + (cp - 'A');
            if (isL) return 0x1D482 + (cp - 'a');
            if (isD) return 0x1D7CE + (cp - '0');
            if (gl_) return 0x1D736 + (cp - 0x3B1);
            return cp;
        },
        .bb => {
            if (isD) return 0x1D7D8 + (cp - '0');
            if (isL) return 0x1D552 + (cp - 'a');
            return switch (cp) {
                'C' => 0x2102,
                'H' => 0x210D,
                'N' => 0x2115,
                'P' => 0x2119,
                'Q' => 0x211A,
                'R' => 0x211D,
                'Z' => 0x2124,
                else => if (isU) 0x1D538 + (cp - 'A') else cp,
            };
        },
        .cal => {
            if (isL) return switch (cp) {
                'e' => 0x212F,
                'g' => 0x210A,
                'o' => 0x2134,
                else => 0x1D4B6 + (cp - 'a'),
            };
            return switch (cp) {
                'B' => 0x212C,
                'E' => 0x2130,
                'F' => 0x2131,
                'H' => 0x210B,
                'I' => 0x2110,
                'L' => 0x2112,
                'M' => 0x2133,
                'R' => 0x211B,
                else => if (isU) 0x1D49C + (cp - 'A') else cp,
            };
        },
        .frak => {
            if (isL) return 0x1D51E + (cp - 'a');
            return switch (cp) {
                'C' => 0x212D,
                'H' => 0x210C,
                'I' => 0x2111,
                'R' => 0x211C,
                'Z' => 0x2128,
                else => if (isU) 0x1D504 + (cp - 'A') else cp,
            };
        },
        .sf => {
            if (isU) return 0x1D5A0 + (cp - 'A');
            if (isL) return 0x1D5BA + (cp - 'a');
            if (isD) return 0x1D7E2 + (cp - '0');
            return cp;
        },
        .tt => {
            if (isU) return 0x1D670 + (cp - 'A');
            if (isL) return 0x1D68A + (cp - 'a');
            if (isD) return 0x1D7F6 + (cp - '0');
            return cp;
        },
    }
}

const Box = struct { w: f32 = 0, h: f32 = 0, d: f32 = 0, first: usize = 0, ic: f32 = 0, glyph: ?u32 = null };

const K = struct {
    axis: f32,
    sup_up: f32,
    sup_up_cramped: f32,
    sup_bottom_min: f32,
    sup_drop_max: f32,
    sub_down: f32,
    sub_top_max: f32,
    sub_drop_min: f32,
    subsup_gap: f32,
    sup_bottom_max_with_sub: f32,
    after_script: f32,
    num_up: f32,
    num_up_d: f32,
    den_down: f32,
    den_down_d: f32,
    num_gap: f32,
    num_gap_d: f32,
    den_gap: f32,
    den_gap_d: f32,
    rule: f32,
    rad_gap: f32,
    rad_gap_d: f32,
    rad_rule: f32,
    rad_extra: f32,
    rad_kern_before: f32,
    rad_kern_after: f32,
    rad_raise: f32,
    disp_op_min: f32,
    up_gap: f32,
    up_rise: f32,
    low_gap: f32,
    low_drop: f32,
    accent_base: f32,
    over_gap: f32,
    over_rule: f32,
    over_extra: f32,
    under_gap: f32,
    script_pct: f32,
    sscript_pct: f32,
    min_overlap: f32,
    stack_gap: f32,
    stack_gap_d: f32,
    stack_up: f32,
    stack_up_d: f32,
    stack_down: f32,
    stack_down_d: f32,
};

const Ctx = struct {
    al: std.mem.Allocator,
    hb: *c.hb_font_t,
    items: std.ArrayList(Item) = .empty,
    k: K = undefined,
    em: f32 = ref_px,

    fn konst(cx: *Ctx, id: c.hb_ot_math_constant_t) f32 {
        return @as(f32, @floatFromInt(c.hb_ot_math_get_constant(cx.hb, id))) / 64;
    }

    fn load(cx: *Ctx) void {
        cx.k = .{
            .axis = cx.konst(c.HB_OT_MATH_CONSTANT_AXIS_HEIGHT),
            .sup_up = cx.konst(c.HB_OT_MATH_CONSTANT_SUPERSCRIPT_SHIFT_UP),
            .sup_up_cramped = cx.konst(c.HB_OT_MATH_CONSTANT_SUPERSCRIPT_SHIFT_UP_CRAMPED),
            .sup_bottom_min = cx.konst(c.HB_OT_MATH_CONSTANT_SUPERSCRIPT_BOTTOM_MIN),
            .sup_drop_max = cx.konst(c.HB_OT_MATH_CONSTANT_SUPERSCRIPT_BASELINE_DROP_MAX),
            .sub_down = cx.konst(c.HB_OT_MATH_CONSTANT_SUBSCRIPT_SHIFT_DOWN),
            .sub_top_max = cx.konst(c.HB_OT_MATH_CONSTANT_SUBSCRIPT_TOP_MAX),
            .sub_drop_min = cx.konst(c.HB_OT_MATH_CONSTANT_SUBSCRIPT_BASELINE_DROP_MIN),
            .subsup_gap = cx.konst(c.HB_OT_MATH_CONSTANT_SUB_SUPERSCRIPT_GAP_MIN),
            .sup_bottom_max_with_sub = cx.konst(c.HB_OT_MATH_CONSTANT_SUPERSCRIPT_BOTTOM_MAX_WITH_SUBSCRIPT),
            .after_script = cx.konst(c.HB_OT_MATH_CONSTANT_SPACE_AFTER_SCRIPT),
            .num_up = cx.konst(c.HB_OT_MATH_CONSTANT_FRACTION_NUMERATOR_SHIFT_UP),
            .num_up_d = cx.konst(c.HB_OT_MATH_CONSTANT_FRACTION_NUMERATOR_DISPLAY_STYLE_SHIFT_UP),
            .den_down = cx.konst(c.HB_OT_MATH_CONSTANT_FRACTION_DENOMINATOR_SHIFT_DOWN),
            .den_down_d = cx.konst(c.HB_OT_MATH_CONSTANT_FRACTION_DENOMINATOR_DISPLAY_STYLE_SHIFT_DOWN),
            .num_gap = cx.konst(c.HB_OT_MATH_CONSTANT_FRACTION_NUMERATOR_GAP_MIN),
            .num_gap_d = cx.konst(c.HB_OT_MATH_CONSTANT_FRACTION_NUM_DISPLAY_STYLE_GAP_MIN),
            .den_gap = cx.konst(c.HB_OT_MATH_CONSTANT_FRACTION_DENOMINATOR_GAP_MIN),
            .den_gap_d = cx.konst(c.HB_OT_MATH_CONSTANT_FRACTION_DENOM_DISPLAY_STYLE_GAP_MIN),
            .rule = cx.konst(c.HB_OT_MATH_CONSTANT_FRACTION_RULE_THICKNESS),
            .rad_gap = cx.konst(c.HB_OT_MATH_CONSTANT_RADICAL_VERTICAL_GAP),
            .rad_gap_d = cx.konst(c.HB_OT_MATH_CONSTANT_RADICAL_DISPLAY_STYLE_VERTICAL_GAP),
            .rad_rule = cx.konst(c.HB_OT_MATH_CONSTANT_RADICAL_RULE_THICKNESS),
            .rad_extra = cx.konst(c.HB_OT_MATH_CONSTANT_RADICAL_EXTRA_ASCENDER),
            .rad_kern_before = cx.konst(c.HB_OT_MATH_CONSTANT_RADICAL_KERN_BEFORE_DEGREE),
            .rad_kern_after = cx.konst(c.HB_OT_MATH_CONSTANT_RADICAL_KERN_AFTER_DEGREE),
            .rad_raise = @as(f32, @floatFromInt(c.hb_ot_math_get_constant(cx.hb, c.HB_OT_MATH_CONSTANT_RADICAL_DEGREE_BOTTOM_RAISE_PERCENT))) / 100,
            .disp_op_min = cx.konst(c.HB_OT_MATH_CONSTANT_DISPLAY_OPERATOR_MIN_HEIGHT),
            .up_gap = cx.konst(c.HB_OT_MATH_CONSTANT_UPPER_LIMIT_GAP_MIN),
            .up_rise = cx.konst(c.HB_OT_MATH_CONSTANT_UPPER_LIMIT_BASELINE_RISE_MIN),
            .low_gap = cx.konst(c.HB_OT_MATH_CONSTANT_LOWER_LIMIT_GAP_MIN),
            .low_drop = cx.konst(c.HB_OT_MATH_CONSTANT_LOWER_LIMIT_BASELINE_DROP_MIN),
            .accent_base = cx.konst(c.HB_OT_MATH_CONSTANT_ACCENT_BASE_HEIGHT),
            .over_gap = cx.konst(c.HB_OT_MATH_CONSTANT_OVERBAR_VERTICAL_GAP),
            .over_rule = cx.konst(c.HB_OT_MATH_CONSTANT_OVERBAR_RULE_THICKNESS),
            .over_extra = cx.konst(c.HB_OT_MATH_CONSTANT_OVERBAR_EXTRA_ASCENDER),
            .under_gap = cx.konst(c.HB_OT_MATH_CONSTANT_UNDERBAR_VERTICAL_GAP),
            .script_pct = @as(f32, @floatFromInt(c.hb_ot_math_get_constant(cx.hb, c.HB_OT_MATH_CONSTANT_SCRIPT_PERCENT_SCALE_DOWN))) / 100,
            .sscript_pct = @as(f32, @floatFromInt(c.hb_ot_math_get_constant(cx.hb, c.HB_OT_MATH_CONSTANT_SCRIPT_SCRIPT_PERCENT_SCALE_DOWN))) / 100,
            .min_overlap = @as(f32, @floatFromInt(c.hb_ot_math_get_min_connector_overlap(cx.hb, c.HB_DIRECTION_TTB))) / 64,
            .stack_gap = cx.konst(c.HB_OT_MATH_CONSTANT_STACK_GAP_MIN),
            .stack_gap_d = cx.konst(c.HB_OT_MATH_CONSTANT_STACK_DISPLAY_STYLE_GAP_MIN),
            .stack_up = cx.konst(c.HB_OT_MATH_CONSTANT_STACK_TOP_SHIFT_UP),
            .stack_up_d = cx.konst(c.HB_OT_MATH_CONSTANT_STACK_TOP_DISPLAY_STYLE_SHIFT_UP),
            .stack_down = cx.konst(c.HB_OT_MATH_CONSTANT_STACK_BOTTOM_SHIFT_DOWN),
            .stack_down_d = cx.konst(c.HB_OT_MATH_CONSTANT_STACK_BOTTOM_DISPLAY_STYLE_SHIFT_DOWN),
        };
        if (cx.k.script_pct <= 0) cx.k.script_pct = 0.7;
        if (cx.k.sscript_pct <= 0) cx.k.sscript_pct = 0.5;
    }

    fn scale(cx: *const Ctx, st: Style) f32 {
        return switch (st) {
            .d, .t => 1,
            .s => cx.k.script_pct,
            .ss => cx.k.sscript_pct,
        };
    }

    fn gidOf(cx: *Ctx, cp: u21) ?u32 {
        var g: c.hb_codepoint_t = 0;
        if (c.hb_font_get_nominal_glyph(cx.hb, cp, &g) == 0) return null;
        return g;
    }

    const GM = struct { adv: f32, h: f32, d: f32, ic: f32 };

    fn metrics(cx: *Ctx, gid: u32) GM {
        var ext: c.hb_glyph_extents_t = undefined;
        _ = c.hb_font_get_glyph_extents(cx.hb, gid, &ext);
        const adv: f32 = @as(f32, @floatFromInt(c.hb_font_get_glyph_h_advance(cx.hb, gid))) / 64;
        const top: f32 = @as(f32, @floatFromInt(ext.y_bearing)) / 64;
        const bot: f32 = @as(f32, @floatFromInt(ext.y_bearing + ext.height)) / 64;
        const ic: f32 = @as(f32, @floatFromInt(c.hb_ot_math_get_glyph_italics_correction(cx.hb, gid))) / 64;
        return .{ .adv = adv, .h = top, .d = -bot, .ic = ic };
    }

    fn shift(cx: *Ctx, from: usize, dx: f32, dy: f32) void {
        for (cx.items.items[from..]) |*it| {
            it.x += dx;
            it.y += dy;
        }
    }

    fn glyph(cx: *Ctx, gid: u32, rel: f32, err: bool) error{OutOfMemory}!Box {
        const m = cx.metrics(gid);
        const first = cx.items.items.len;
        try cx.items.append(cx.al, .{ .gid = gid, .rel = rel, .err = err });
        return .{ .w = m.adv * rel, .h = m.h * rel, .d = m.d * rel, .first = first, .ic = m.ic * rel, .glyph = gid };
    }

    fn char(cx: *Ctx, cp: u21, rel: f32, err: bool) error{OutOfMemory}!Box {
        const g = cx.gidOf(cp) orelse cx.gidOf('?') orelse return .{ .first = cx.items.items.len };
        return cx.glyph(g, rel, err);
    }

    fn text(cx: *Ctx, t: []const u8, v: Var, rel: f32, err: bool) error{OutOfMemory}!Box {
        var b: Box = .{ .first = cx.items.items.len };
        var it = (std.unicode.Utf8View.init(t) catch return b).iterator();
        while (it.nextCodepoint()) |cp| {
            if (cp == ' ') {
                b.w += 0.25 * cx.em * rel;
                continue;
            }
            const st = cx.items.items.len;
            const g = try cx.char(mapVar(cp, if (v == .normal) .rm else v), rel, err);
            cx.shift(st, b.w, 0);
            b.w += g.w;
            b.h = @max(b.h, g.h);
            b.d = @max(b.d, g.d);
        }
        return b;
    }

    fn rule(cx: *Ctx, x: f32, y: f32, w: f32, h: f32) error{OutOfMemory}!void {
        try cx.items.append(cx.al, .{ .rule = true, .x = x, .y = y, .w = w, .h = h });
    }

    fn variant(cx: *Ctx, gid: u32, dir: c.hb_direction_t, want: f32, rel: f32) u32 {
        var buf: [16]c.hb_ot_math_glyph_variant_t = undefined;
        var n: c_uint = buf.len;
        _ = c.hb_ot_math_get_glyph_variants(cx.hb, gid, dir, 0, &n, &buf);
        var best = gid;
        for (buf[0..n]) |v| {
            best = v.glyph;
            if (@as(f32, @floatFromInt(v.advance)) / 64 * rel >= want) return v.glyph;
        }
        return best;
    }

    fn stretchy(cx: *Ctx, cp: u21, want: f32, rel: f32, center_axis: bool) error{OutOfMemory}!Box {
        const g0 = cx.gidOf(cp) orelse return .{ .first = cx.items.items.len };
        var buf: [16]c.hb_ot_math_glyph_variant_t = undefined;
        var n: c_uint = buf.len;
        _ = c.hb_ot_math_get_glyph_variants(cx.hb, g0, c.HB_DIRECTION_TTB, 0, &n, &buf);
        var pick: ?u32 = null;
        if (n == 0) {
            const m = cx.metrics(g0);
            if ((m.h + m.d) * rel >= want) pick = g0;
        }
        for (buf[0..n]) |v| if (@as(f32, @floatFromInt(v.advance)) / 64 * rel >= want) {
            pick = v.glyph;
            break;
        };
        var b: Box = undefined;
        if (pick) |g| {
            b = try cx.glyph(g, rel, false);
        } else {
            var parts: [16]c.hb_ot_math_glyph_part_t = undefined;
            var pn: c_uint = parts.len;
            var italic: c.hb_position_t = 0;
            _ = c.hb_ot_math_get_glyph_assembly(cx.hb, g0, c.HB_DIRECTION_TTB, 0, &pn, &parts, &italic);
            if (pn == 0) {
                b = try cx.glyph(if (n > 0) buf[n - 1].glyph else g0, rel, false);
            } else b = try cx.assemble(parts[0..pn], want, rel);
        }
        if (center_axis) {
            const mid = (b.h - b.d) / 2;
            const dy = mid - cx.k.axis * rel;
            cx.shift(b.first, 0, dy);
            b.h -= dy;
            b.d += dy;
        }
        return b;
    }

    fn assemble(cx: *Ctx, parts: []const c.hb_ot_math_glyph_part_t, want: f32, rel: f32) error{OutOfMemory}!Box {
        const ov = cx.k.min_overlap * rel;
        var fixed: f32 = 0;
        var ext: f32 = 0;
        var nparts: f32 = 0;
        var next: f32 = 0;
        for (parts) |p| {
            const adv = @as(f32, @floatFromInt(p.full_advance)) / 64 * rel;
            if (p.flags & c.HB_OT_MATH_GLYPH_PART_FLAG_EXTENDER != 0) {
                ext += adv;
                next += 1;
            } else {
                fixed += adv;
                nparts += 1;
            }
        }
        var reps: usize = 0;
        while (reps < 64) : (reps += 1) {
            const cnt = nparts + next * @as(f32, @floatFromInt(reps));
            const total = fixed + ext * @as(f32, @floatFromInt(reps)) - ov * @max(cnt - 1, 0);
            if (total >= want or next == 0) break;
        }
        var b: Box = .{ .first = cx.items.items.len };
        var y: f32 = 0;
        var top: f32 = 0;
        var maxw: f32 = 0;
        var first_part = true;
        for (parts) |p| {
            const times: usize = if (p.flags & c.HB_OT_MATH_GLYPH_PART_FLAG_EXTENDER != 0) reps else 1;
            for (0..times) |_| {
                const adv = @as(f32, @floatFromInt(p.full_advance)) / 64 * rel;
                if (!first_part) y += ov;
                first_part = false;
                const m = cx.metrics(p.glyph);
                const st = cx.items.items.len;
                try cx.items.append(cx.al, .{ .gid = p.glyph, .rel = rel });
                cx.shift(st, 0, y - m.d * rel);
                y -= adv;
                top = y;
                maxw = @max(maxw, m.adv * rel);
            }
        }
        b.w = maxw;
        b.h = -top;
        b.d = 0;
        return b;
    }

    fn spacing(l: Cls, r: Cls, st: Style) f32 {
        const T = [8][8]i8{
            .{ 0, 3, -4, -5, 0, 0, 0, -3 },
            .{ 3, 3, 0, -5, 0, 0, 0, -3 },
            .{ -4, -4, 0, 0, -4, 0, 0, -4 },
            .{ -5, -5, 0, 0, -5, 0, 0, -5 },
            .{ 0, 0, 0, 0, 0, 0, 0, 0 },
            .{ 0, 3, -4, -5, 0, 0, 0, -3 },
            .{ -3, -3, 0, -3, -3, -3, -3, -3 },
            .{ -3, 3, -4, -5, -3, 0, -3, -3 },
        };
        const v = T[@backingInt(l)][@backingInt(r)];
        if (v < 0 and (st == .s or st == .ss)) return 0;
        return @floatFromInt(@abs(v));
    }

    fn clsOf(n: *const Node) Cls {
        return switch (n.*) {
            .sym => |s| s.cls,
            .word => |w| w.cls,
            .op => .op,
            .fenced => .inner,
            .big => |b| b.cls,
            .frac => .inner,
            .scripts => |s| clsOf(s.base),
            else => .ord,
        };
    }

    fn hlist(cx: *Ctx, nodes: []Node, st: Style, cramped: bool) error{OutOfMemory}!Box {
        var b: Box = .{ .first = cx.items.items.len };
        var prev: ?Cls = null;
        const rel = cx.scale(st);
        const mu = cx.em * rel / 18;
        for (nodes, 0..) |*n, i| {
            if (n.* == .space) {
                b.w += n.space * mu;
                continue;
            }
            var cls = clsOf(n);
            if (cls == .bin) {
                const after_ok = prev != null and prev.? != .bin and prev.? != .op and prev.? != .rel and prev.? != .open and prev.? != .punct;
                var before_ok = true;
                if (i + 1 < nodes.len) {
                    const nc = clsOf(&nodes[i + 1]);
                    if (nc == .rel or nc == .close or nc == .punct) before_ok = false;
                } else before_ok = false;
                if (!after_ok or !before_ok) cls = .ord;
            }
            if (prev) |pc| b.w += spacing(pc, cls, st) * mu;
            const st0 = cx.items.items.len;
            const nb = try cx.node(n, st, cramped);
            cx.shift(st0, b.w, 0);
            b.w += nb.w;
            b.h = @max(b.h, nb.h);
            b.d = @max(b.d, nb.d);
            b.ic = nb.ic;
            b.glyph = if (nodes.len == 1) nb.glyph else null;
            prev = cls;
        }
        return b;
    }

    fn smaller(st: Style) Style {
        return switch (st) {
            .d => .t,
            .t => .s,
            .s, .ss => .ss,
        };
    }

    fn scriptStyle(st: Style) Style {
        return switch (st) {
            .d, .t => .s,
            .s, .ss => .ss,
        };
    }

    fn node(cx: *Ctx, n: *Node, st: Style, cramped: bool) error{OutOfMemory}!Box {
        const rel = cx.scale(st);
        switch (n.*) {
            .sym => |s| return cx.char(mapVar(s.cp, s.v), rel, false),
            .word => |w| return cx.text(w.text, w.v, rel, false),
            .err => |e| {
                var buf: [64]u8 = undefined;
                const t = std.fmt.bufPrint(&buf, "\\{s}", .{e[0..@min(e.len, 60)]}) catch "\\?";
                return cx.text(t, .rm, rel, true);
            },
            .space => |s| return .{ .w = s * cx.em * rel / 18, .first = cx.items.items.len },
            .group => |g| return cx.hlist(g, st, cramped),
            .frac => |f| return cx.frac(f.num, f.den, f.rule, f.style orelse st, cramped),
            .sqrt => |s| return cx.radical(s.body, s.index, st),
            .scripts => |s| return cx.scripts(s.base, s.sup, s.sub, st, cramped),
            .op => |o| return cx.operator(o.cp, o.text, o.limits, st),
            .fenced => |f| {
                const first = cx.items.items.len;
                const body = try cx.hlist(f.body, st, cramped);
                const axis = cx.k.axis * rel;
                const delta = @max(body.h - axis, body.d + axis);
                const want = @max(delta * 2 * 0.901, 2 * delta - 0.5 * cx.em * rel);
                var x: f32 = 0;
                var out: Box = .{ .first = first };
                var lb: Box = .{ .first = cx.items.items.len };
                if (f.left != 0) lb = try cx.stretchy(f.left, want, rel, true) else x = 0.12 * cx.em * rel;
                x += lb.w;
                cx.shift(first, x, 0);
                cx.shift(lb.first, -x, 0);
                x += body.w;
                var rb: Box = .{ .first = cx.items.items.len };
                if (f.right != 0) {
                    rb = try cx.stretchy(f.right, want, rel, true);
                    cx.shift(rb.first, x, 0);
                }
                x += if (f.right != 0) rb.w else 0.12 * cx.em * rel;
                out.w = x;
                out.h = @max(body.h, @max(lb.h, rb.h));
                out.d = @max(body.d, @max(lb.d, rb.d));
                return out;
            },
            .big => |bg| {
                if (bg.cp == 0) return .{ .w = 0.12 * cx.em * rel, .first = cx.items.items.len };
                return cx.stretchy(bg.cp, bg.k * cx.em * rel, rel, true);
            },
            .accent => |a| {
                const first = cx.items.items.len;
                const body = try cx.hlist(a.body, st, true);
                var attach = body.w / 2;
                if (body.glyph) |g| {
                    const t = c.hb_ot_math_get_glyph_top_accent_attachment(cx.hb, g);
                    attach = @as(f32, @floatFromInt(t)) / 64 * rel;
                }
                const ag0 = cx.gidOf(a.cp) orelse return body;
                const ag = cx.variant(ag0, c.HB_DIRECTION_LTR, body.w * 0.9, rel);
                const am = cx.metrics(ag);
                const aatt = @as(f32, @floatFromInt(c.hb_ot_math_get_glyph_top_accent_attachment(cx.hb, ag))) / 64 * rel;
                const st0 = cx.items.items.len;
                try cx.items.append(cx.al, .{ .gid = ag, .rel = rel });
                const lift = @max(0, body.h - cx.k.accent_base * rel);
                cx.shift(st0, attach - aatt, -lift);
                _ = first;
                return .{ .w = body.w, .h = @max(body.h, am.h * rel + lift), .d = body.d, .first = body.first, .ic = body.ic };
            },
            .bar => |br| {
                const body = try cx.hlist(br.body, st, cramped or !br.under);
                const t = cx.k.over_rule * rel;
                if (!br.under) {
                    const gap = cx.k.over_gap * rel;
                    try cx.rule(0, -(body.h + gap + t), body.w, t);
                    return .{ .w = body.w, .h = body.h + gap + t + cx.k.over_extra * rel, .d = body.d, .first = body.first };
                }
                const gap = cx.k.under_gap * rel;
                try cx.rule(0, body.d + gap, body.w, t);
                return .{ .w = body.w, .h = body.h, .d = body.d + gap + t + cx.k.over_extra * rel, .first = body.first };
            },
            .matrix => |m| return cx.matrix(m.rows, m.left, m.right, m.mode == .cases, m.mode == .aligned, st),
        }
    }

    fn frac(cx: *Ctx, num_n: []Node, den_n: []Node, has_rule: bool, st: Style, cramped: bool) error{OutOfMemory}!Box {
        _ = cramped;
        const rel = cx.scale(st);
        const inner = if (st == .d) Style.t else scriptStyle(st);
        const first = cx.items.items.len;
        const num = try cx.hlist(num_n, inner, false);
        const den_first = cx.items.items.len;
        const den = try cx.hlist(den_n, inner, true);
        const k = cx.k;
        const t = k.rule * rel;
        const axis = k.axis * rel;
        var u: f32 = 0;
        var v: f32 = 0;
        if (has_rule) {
            u = (if (st == .d) k.num_up_d else k.num_up) * rel;
            v = (if (st == .d) k.den_down_d else k.den_down) * rel;
            const gn = (if (st == .d) k.num_gap_d else k.num_gap) * rel;
            const gd = (if (st == .d) k.den_gap_d else k.den_gap) * rel;
            u = @max(u, axis + t / 2 + gn + num.d);
            v = @max(v, gd + den.h - axis + t / 2);
        } else {
            u = (if (st == .d) k.stack_up_d else k.stack_up) * rel;
            v = (if (st == .d) k.stack_down_d else k.stack_down) * rel;
            const gap = (if (st == .d) k.stack_gap_d else k.stack_gap) * rel;
            const have = (u - num.d) - (den.h - v);
            if (have < gap) {
                u += (gap - have) / 2;
                v += (gap - have) / 2;
            }
        }
        const pad = 0.12 * cx.em * rel;
        const w = @max(num.w, den.w) + 2 * pad;
        cx.shift(first, 0, 0);
        for (cx.items.items[first..den_first]) |*it| {
            it.x += (w - num.w) / 2;
            it.y -= u;
        }
        for (cx.items.items[den_first..]) |*it| {
            it.x += (w - den.w) / 2;
            it.y += v;
        }
        if (has_rule) try cx.rule(pad * 0.5, -(axis + t / 2), w - pad, t);
        return .{ .w = w, .h = u + num.h, .d = v + den.d, .first = first };
    }

    fn radical(cx: *Ctx, body_n: []Node, index: ?[]Node, st: Style) error{OutOfMemory}!Box {
        const rel = cx.scale(st);
        const k = cx.k;
        const first = cx.items.items.len;
        const body = try cx.hlist(body_n, st, true);
        const body_last = cx.items.items.len;
        var gap = (if (st == .d) k.rad_gap_d else k.rad_gap) * rel;
        const t = k.rad_rule * rel;
        const need = body.h + body.d + gap + t;
        const rb = try cx.stretchy(0x221A, need, rel, false);
        const rh = rb.h + rb.d;
        if (rh > need) gap += (rh - need) / 2;
        const top = body.h + gap + t;
        const lift = top - rb.h;
        cx.shift(rb.first, 0, -lift);
        var x0: f32 = 0;
        if (index) |idx| {
            const ist = cx.items.items.len;
            const ib = try cx.hlist(idx, .ss, true);
            const kb = k.rad_kern_before * rel;
            const ka = k.rad_kern_after * rel;
            const raise = k.rad_raise * rh - (rb.d - lift);
            cx.shift(ist, kb, -raise);
            x0 = @max(0, kb + ib.w + ka);
            cx.shift(rb.first, x0, 0);
        }
        for (cx.items.items[first..body_last]) |*it| it.x += x0 + rb.w;
        try cx.rule(x0 + rb.w, -top, body.w, t);
        return .{ .w = x0 + rb.w + body.w, .h = top + k.rad_extra * rel, .d = @max(body.d, rb.d - lift), .first = first };
    }

    fn scripts(cx: *Ctx, base_n: *Node, sup_n: ?[]Node, sub_n: ?[]Node, st: Style, cramped: bool) error{OutOfMemory}!Box {
        if (base_n.* == .op) {
            const o = base_n.op;
            if (o.limits and st == .d) return cx.limits(o, sup_n, sub_n, st);
        }
        const rel = cx.scale(st);
        const k = cx.k;
        const first = cx.items.items.len;
        const base = try cx.node(base_n, st, cramped);
        const ss = scriptStyle(st);
        const srel = cx.scale(ss);
        _ = srel;
        const is_glyph = base.glyph != null and base_n.* != .group and base_n.* != .op;
        var w = base.w;
        var h = base.h;
        var d = base.d;
        var u: f32 = 0;
        var v: f32 = 0;
        var sup: ?Box = null;
        var sub: ?Box = null;
        var sup_first: usize = 0;
        var sub_first: usize = 0;
        if (sup_n) |sn| {
            sup_first = cx.items.items.len;
            sup = try cx.hlist(sn, ss, cramped);
            u = @max((if (cramped) k.sup_up_cramped else k.sup_up) * rel, sup.?.d + k.sup_bottom_min * rel);
            if (!is_glyph) u = @max(u, base.h - k.sup_drop_max * rel);
        }
        if (sub_n) |sn| {
            sub_first = cx.items.items.len;
            sub = try cx.hlist(sn, ss, true);
            v = @max(k.sub_down * rel, sub.?.h - k.sub_top_max * rel);
            if (!is_glyph) v = @max(v, base.d + k.sub_drop_min * rel);
        }
        if (sup != null and sub != null) {
            const gap = (u - sup.?.d) - (sub.?.h - v);
            if (gap < k.subsup_gap * rel) {
                v += k.subsup_gap * rel - gap;
                const lim = k.sup_bottom_max_with_sub * rel - (u - sup.?.d);
                if (lim > 0) {
                    u += lim;
                    v -= lim;
                }
            }
        }
        const ic = if (base_n.* == .op) base.ic else base.ic;
        var sw: f32 = 0;
        if (sup) |s| {
            const end = if (sub != null) sub_first else cx.items.items.len;
            for (cx.items.items[sup_first..end]) |*it| {
                it.x += base.w + ic;
                it.y -= u;
            }
            sw = s.w + ic;
            h = @max(h, u + s.h);
        }
        if (sub) |s| {
            const kern: f32 = if (base_n.* == .op and base_n.op.cp != 0) -ic else 0;
            for (cx.items.items[sub_first..]) |*it| {
                it.x += base.w + kern;
                it.y += v;
            }
            sw = @max(sw, s.w + kern);
            d = @max(d, v + s.d);
        }
        w += sw + k.after_script * rel;
        return .{ .w = w, .h = h, .d = d, .first = first };
    }

    fn opBox(cx: *Ctx, cp: u21, txt: []const u8, st: Style) error{OutOfMemory}!Box {
        const rel = cx.scale(st);
        if (txt.len > 0) return cx.text(txt, .rm, rel, false);
        const g0 = cx.gidOf(cp) orelse return .{ .first = cx.items.items.len };
        const g = if (st == .d) cx.variant(g0, c.HB_DIRECTION_TTB, cx.k.disp_op_min * rel, rel) else g0;
        var b = try cx.glyph(g, rel, false);
        const mid = (b.h - b.d) / 2;
        const dy = mid - cx.k.axis * rel;
        cx.shift(b.first, 0, dy);
        b.h -= dy;
        b.d += dy;
        return b;
    }

    fn operator(cx: *Ctx, cp: u21, txt: []const u8, lim: bool, st: Style) error{OutOfMemory}!Box {
        _ = lim;
        return cx.opBox(cp, txt, st);
    }

    fn limits(cx: *Ctx, o: @FieldType(Node, "op"), sup_n: ?[]Node, sub_n: ?[]Node, st: Style) error{OutOfMemory}!Box {
        const rel = cx.scale(st);
        const k = cx.k;
        const first = cx.items.items.len;
        const base = try cx.opBox(o.cp, o.text, st);
        const base_end = cx.items.items.len;
        const ss = scriptStyle(st);
        var w = base.w;
        var h = base.h;
        var d = base.d;
        var sup: ?Box = null;
        var sub: ?Box = null;
        var sup_first: usize = 0;
        var sub_first: usize = 0;
        if (sup_n) |sn| {
            sup_first = cx.items.items.len;
            sup = try cx.hlist(sn, ss, false);
            w = @max(w, sup.?.w);
        }
        if (sub_n) |sn| {
            sub_first = cx.items.items.len;
            sub = try cx.hlist(sn, ss, true);
            w = @max(w, sub.?.w);
        }
        for (cx.items.items[first..base_end]) |*it| it.x += (w - base.w) / 2;
        if (sup) |s| {
            const gap = @max(k.up_gap * rel, k.up_rise * rel - s.d);
            const end = if (sub != null) sub_first else cx.items.items.len;
            for (cx.items.items[sup_first..end]) |*it| {
                it.x += (w - s.w) / 2 + base.ic / 2;
                it.y -= base.h + gap + s.d;
            }
            h = base.h + gap + s.d + s.h;
        }
        if (sub) |s| {
            const gap = @max(k.low_gap * rel, k.low_drop * rel - s.h);
            for (cx.items.items[sub_first..]) |*it| {
                it.x += (w - s.w) / 2 - base.ic / 2;
                it.y += base.d + gap + s.h;
            }
            d = base.d + gap + s.h + s.d;
        }
        return .{ .w = w, .h = h, .d = d, .first = first };
    }

    fn matrix(cx: *Ctx, rows: [][][]Node, left: u21, right: u21, cases: bool, aligned: bool, st: Style) error{OutOfMemory}!Box {
        const rel = cx.scale(st);
        const first = cx.items.items.len;
        const inner: Style = if (aligned or cases) (if (st == .d) .d else st) else (if (st == .d) .t else st);
        var ncols: usize = 0;
        for (rows) |r| ncols = @max(ncols, r.len);
        if (ncols == 0) return .{ .first = first };
        const colw = try cx.al.alloc(f32, ncols);
        @memset(colw, 0);
        const RowM = struct { h: f32, d: f32 };
        const rm = try cx.al.alloc(RowM, rows.len);
        const Cell = struct { first: usize, end: usize, w: f32 };
        const cells = try cx.al.alloc(Cell, rows.len * ncols);
        for (rows, 0..) |r, ri| {
            rm[ri] = .{ .h = 0.7 * cx.em * rel, .d = 0.3 * cx.em * rel };
            for (0..ncols) |ci| {
                const st0 = cx.items.items.len;
                var b: Box = .{ .first = st0 };
                if (ci < r.len) {
                    const cs: Style = if (cases and ci == 1) .t else inner;
                    b = try cx.hlist(r[ci], cs, false);
                }
                cells[ri * ncols + ci] = .{ .first = st0, .end = cx.items.items.len, .w = b.w };
                colw[ci] = @max(colw[ci], b.w);
                rm[ri].h = @max(rm[ri].h, b.h);
                rm[ri].d = @max(rm[ri].d, b.d);
            }
        }
        const gapx: f32 = if (aligned) 0 else if (cases) 1.0 * cx.em * rel else 0.9 * cx.em * rel;
        const gapy = 0.35 * cx.em * rel;
        var total_h: f32 = 0;
        for (rm, 0..) |m, ri| total_h += m.h + m.d + (if (ri > 0) gapy else 0);
        var y = -total_h / 2 - cx.k.axis * rel;
        var w: f32 = 0;
        for (colw, 0..) |cw, ci| w += cw + (if (ci > 0) gapx else 0);
        for (rm, 0..) |m, ri| {
            if (ri > 0) y += gapy;
            y += m.h;
            var x: f32 = 0;
            for (0..ncols) |ci| {
                if (ci > 0) x += gapx;
                const cell = cells[ri * ncols + ci];
                const off = if (aligned) (if (ci % 2 == 0) colw[ci] - cell.w else 0) else if (cases) 0 else (colw[ci] - cell.w) / 2;
                const aw: f32 = if (aligned and ci % 2 == 1) 0.15 * cx.em * rel else 0;
                for (cx.items.items[cell.first..cell.end]) |*it| {
                    it.x += x + off + aw;
                    it.y += y;
                }
                x += colw[ci];
            }
            y += m.d;
        }
        const top = total_h / 2 + cx.k.axis * rel;
        const bot = total_h / 2 - cx.k.axis * rel;
        if (left == 0 and right == 0) return .{ .w = w, .h = top, .d = bot, .first = first };
        const want = total_h + 0.2 * cx.em * rel;
        var x: f32 = 0;
        if (left != 0) {
            const lst = cx.items.items.len;
            const lb = try cx.stretchy(left, want, rel, true);
            const lw = lb.w + 0.15 * cx.em * rel;
            for (cx.items.items[first..lst]) |*it| it.x += lw;
            x = lw;
        }
        x += w;
        if (right != 0) {
            x += 0.15 * cx.em * rel;
            const rst = cx.items.items.len;
            const rb = try cx.stretchy(right, want, rel, true);
            cx.shift(rst, x, 0);
            x += rb.w;
        }
        return .{ .w = x, .h = top + 0.1 * cx.em * rel, .d = bot + 0.1 * cx.em * rel, .first = first };
    }
};

pub fn layout(al: std.mem.Allocator, fonts: *font.Fonts, src: []const u8, display: bool) !?Formula {
    const file = fonts.mathFile() orelse return null;
    const id = try fonts.face(file, ref_px);
    const hb = fonts.sized.items[id].hb;
    if (c.hb_ot_math_has_data(c.hb_font_get_face(hb)) == 0) return null;
    var p: Parser = .{ .al = al, .s = src };
    const nodes = try p.list("");
    var cx: Ctx = .{ .al = al, .hb = hb };
    cx.load();
    const b = try cx.hlist(nodes, if (display) .d else .t, false);
    return .{ .items = try cx.items.toOwnedSlice(al), .w = b.w, .h = b.h, .d = b.d, .file = file };
}

pub fn draw(r: *gl.Renderer, fonts: *font.Fonts, f: *const Formula, x: f32, baseline: f32, size_px: f32, col: theme.Color, err_col: theme.Color) void {
    const k = size_px / ref_px;
    var one: [1]font.Shaped = undefined;
    for (f.items) |it| {
        if (it.rule) {
            r.rect(x + it.x * k, baseline + it.y * k, @max(it.w * k, 1), @max(it.h * k, 1), col, 0);
            continue;
        }
        const id = fonts.face(f.file, size_px * it.rel) catch continue;
        one[0] = .{ .face = id, .gid = it.gid, .x = 0, .y = 0, .adv = 0, .cluster = 0 };
        fonts.draw(r, &one, x + it.x * k, baseline + it.y * k, if (it.err) err_col else col);
    }
}

test "fuzz: TeX parser never crashes" {
    var prng = std.Random.DefaultPrng.init(std.testing.random_seed ^ 0x7e7);
    const r = prng.random();
    const pieces = [_][]const u8{ "\\frac", "{", "}", "^", "_", "\\sqrt", "[", "]", "\\left(", "\\right)", "\\begin{pmatrix}", "\\end{pmatrix}", "&", "\\\\", "x", "2", "\\alpha", "\\sum", "\\int", "'", "\\text{a b}", "\\hat", "\\mathbb", "\\not", "=", "\\big(", "\\left.", "\\unknown", " ", "\\", "\\begin{cases}" };
    var buf: [512]u8 = undefined;
    for (0..4000) |_| {
        var n: usize = 0;
        const parts = r.uintLessThan(usize, 24);
        for (0..parts) |_| {
            const p = pieces[r.uintLessThan(usize, pieces.len)];
            if (n + p.len > buf.len) break;
            @memcpy(buf[n .. n + p.len], p);
            n += p.len;
        }
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        var p: Parser = .{ .al = arena.allocator(), .s = buf[0..n] };
        _ = try p.list("");
    }
}
