//! Inline calculation in ordinary text, as in Soulver: no special block, just lines.
//!
//!     rent = 1200                 defines a name (the answer shows when it is a sum)
//!     food = 15% of rent          = 180
//!     rent + food * 2 =           = 1,560
//!     sum =                       the answers since the last heading or empty line
//!
//! Numbers may have thousands commas and a % sign. Words: "a% of b", "a% off b",
//! "a% on b", "b + a%", "b - a%". Functions: sqrt, round, floor, ceil, abs, min, max, log,
//! ln, sin, cos, tan; constants pi and e; "prev" (or "ans") is the answer above. "×" and
//! "÷" work, and "x" between numbers multiplies. A label before ":" is ignored.
//!
//! Every edit recomputes the whole note (a few microseconds per line), so changing a name
//! moves every answer that uses it.
const std = @import("std");

pub const Result = struct {
    /// the block it belongs to
    block: u64,
    value: f64,
    /// show it after the line (false: a plain "name = 12" that needs no answer)
    show: bool,
    /// the value had a % (shown as a percentage)
    pct: bool = false,
};

pub const Env = struct {
    names: [64]Name = undefined,
    n: usize = 0,
    /// answers since the last heading or empty line (for sum, total, average)
    group_sum: f64 = 0,
    group_n: u32 = 0,
    prev: ?f64 = null,

    const Name = struct { key: [32]u8, len: u8, value: f64 };

    fn get(e: *const Env, name: []const u8) ?f64 {
        var buf: [32]u8 = undefined;
        const k = normName(&buf, name) orelse return null;
        var i = e.n;
        while (i > 0) {
            i -= 1;
            if (std.mem.eql(u8, e.names[i].key[0..e.names[i].len], k)) return e.names[i].value;
        }
        return null;
    }

    fn set(e: *Env, name: []const u8, v: f64) void {
        var buf: [32]u8 = undefined;
        const k = normName(&buf, name) orelse return;
        for (e.names[0..e.n]) |*nm| if (std.mem.eql(u8, nm.key[0..nm.len], k)) {
            nm.value = v;
            return;
        };
        if (e.n == e.names.len) return;
        @memcpy(e.names[e.n].key[0..k.len], k);
        e.names[e.n].len = @intCast(k.len);
        e.names[e.n].value = v;
        e.n += 1;
    }

    pub fn endGroup(e: *Env) void {
        e.group_sum = 0;
        e.group_n = 0;
    }

    fn add(e: *Env, v: f64) void {
        e.group_sum += v;
        e.group_n += 1;
        e.prev = v;
    }
};

/// Lower case, single spaces: "Monthly  Rent" and "monthly rent" are one name.
fn normName(buf: *[32]u8, name: []const u8) ?[]const u8 {
    var n: usize = 0;
    var space = false;
    for (std.mem.trim(u8, name, " \t")) |ch| {
        if (ch == ' ' or ch == '\t') {
            space = true;
            continue;
        }
        if (space and n > 0) {
            if (n == buf.len) return null;
            buf[n] = ' ';
            n += 1;
        }
        space = false;
        if (n == buf.len) return null;
        buf[n] = std.ascii.toLower(ch);
        n += 1;
    }
    return if (n > 0) buf[0..n] else null;
}

fn isNameChar(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '_' or ch >= 0x80;
}

/// A name: words of letters (digits allowed after the first letter), spaces between.
fn isName(s: []const u8) bool {
    const t = std.mem.trim(u8, s, " \t");
    if (t.len == 0 or t.len > 32 or !std.ascii.isAlphabetic(t[0])) return false;
    for (t) |ch| if (!(isNameChar(ch) or ch == ' ')) return false;
    return true;
}

const reserved = [_][]const u8{ "sum", "total", "average", "avg", "prev", "ans", "pi", "e", "of", "off", "on", "x" };

/// Reads one line of a note. Returns the result to show (or keep), or null when the line
/// is not a calculation.
pub fn line(env: *Env, text_in: []const u8) ?struct { value: f64, show: bool, pct: bool } {
    const text = std.mem.trim(u8, text_in, " \t");
    if (text.len < 2) return null;
    // "expr =": an answer
    if (text[text.len - 1] == '=' and (text.len < 2 or text[text.len - 2] != '=')) {
        var expr = std.mem.trim(u8, text[0 .. text.len - 1], " \t");
        // "Groceries: 12 + 30 =" — the label goes
        if (std.mem.lastIndexOfScalar(u8, expr, ':')) |k| expr = expr[k + 1 ..];
        const r = evaluate(env, expr) orelse return null;
        // a subtotal closes its group: the next sum starts after it
        var kb: [32]u8 = undefined;
        const key = normName(&kb, expr) orelse "";
        if (std.mem.eql(u8, key, "sum") or std.mem.eql(u8, key, "total")) {
            env.endGroup();
            env.prev = r.v;
        } else env.add(r.v);
        return .{ .value = r.v, .show = true, .pct = r.pct };
    }
    // "name = expr": a definition
    if (std.mem.indexOfScalar(u8, text, '=')) |eq| {
        if (eq == 0 or eq + 1 >= text.len or text[eq + 1] == '=') return null;
        var lhs = text[0..eq];
        if (std.mem.lastIndexOfScalar(u8, lhs, ':')) |k| lhs = lhs[k + 1 ..];
        if (!isName(lhs)) return null;
        var buf: [32]u8 = undefined;
        const key = normName(&buf, lhs) orelse return null;
        for (reserved) |rw| if (std.mem.eql(u8, key, rw)) return null;
        const rhs = std.mem.trim(u8, text[eq + 1 ..], " \t");
        const r = evaluate(env, rhs) orelse return null;
        env.set(lhs, r.v);
        env.add(r.v);
        // a plain number needs no answer beside it
        const plain = parseNumber(rhs) != null;
        return .{ .value = r.v, .show = !plain, .pct = r.pct };
    }
    return null;
}

fn parseNumber(s: []const u8) ?f64 {
    var buf: [40]u8 = undefined;
    var n: usize = 0;
    for (std.mem.trim(u8, s, " \t")) |ch| {
        if (ch == ',' or ch == '_') continue;
        if (n == buf.len) return null;
        buf[n] = ch;
        n += 1;
    }
    if (n == 0) return null;
    for (buf[0..n]) |ch| if (!(std.ascii.isDigit(ch) or ch == '.' or ch == '-')) return null;
    return std.fmt.parseFloat(f64, buf[0..n]) catch null;
}

const Val = struct { v: f64, pct: bool = false };

pub fn evaluate(env: *Env, expr: []const u8) ?Val {
    var p: Parser = .{ .s = expr, .env = env };
    const v = p.sum() orelse return null;
    p.ws();
    if (p.i != p.s.len) return null;
    if (!std.math.isFinite(v.v)) return null;
    // something to calculate: a bare word is not a sum
    if (!p.any_number and !p.any_name) return null;
    return v;
}

const Parser = struct {
    s: []const u8,
    i: usize = 0,
    env: *Env,
    any_number: bool = false,
    any_name: bool = false,
    depth: u8 = 0,

    fn ws(p: *Parser) void {
        while (p.i < p.s.len and (p.s[p.i] == ' ' or p.s[p.i] == '\t')) p.i += 1;
    }

    fn eat(p: *Parser, str: []const u8) bool {
        p.ws();
        if (std.mem.startsWith(u8, p.s[p.i..], str)) {
            p.i += str.len;
            return true;
        }
        return false;
    }

    /// A whole word (not the start of a longer name).
    fn word(p: *Parser, w: []const u8) bool {
        p.ws();
        const rest = p.s[p.i..];
        if (rest.len < w.len or !std.ascii.eqlIgnoreCase(rest[0..w.len], w)) return false;
        if (rest.len > w.len and isNameChar(rest[w.len])) return false;
        p.i += w.len;
        return true;
    }

    fn sum(p: *Parser) ?Val {
        var a = p.product() orelse return null;
        while (true) {
            const plus = p.eat("+");
            if (!plus and !p.eat("-") and !p.eat("−")) break;
            const b = p.product() orelse return null;
            // "200 + 10%": ten percent of 200 more
            const bv = if (b.pct and !a.pct) a.v * b.v else b.v;
            a = .{ .v = if (plus) a.v + bv else a.v - bv, .pct = a.pct and b.pct };
        }
        return a;
    }

    fn product(p: *Parser) ?Val {
        var a = p.power() orelse return null;
        while (true) {
            if (p.eat("*") or p.eat("×") or p.wordX()) {
                const b = p.power() orelse return null;
                a = .{ .v = a.v * b.v, .pct = false };
            } else if (p.eat("/") or p.eat("÷")) {
                const b = p.power() orelse return null;
                a = .{ .v = a.v / b.v, .pct = false };
            } else if (a.pct and p.word("of")) {
                const b = p.power() orelse return null;
                a = .{ .v = a.v * b.v };
            } else if (a.pct and p.word("off")) {
                const b = p.power() orelse return null;
                a = .{ .v = b.v * (1 - a.v) };
            } else if (a.pct and p.word("on")) {
                const b = p.power() orelse return null;
                a = .{ .v = b.v * (1 + a.v) };
            } else break;
        }
        return a;
    }

    /// "3 x 4": an x standing alone between two values multiplies.
    fn wordX(p: *Parser) bool {
        const save = p.i;
        if (!p.word("x")) return false;
        p.ws();
        if (p.i < p.s.len and (std.ascii.isDigit(p.s[p.i]) or p.s[p.i] == '(' or p.s[p.i] == '.')) return true;
        p.i = save;
        return false;
    }

    fn power(p: *Parser) ?Val {
        const a = p.unary() orelse return null;
        if (p.eat("^")) {
            const b = p.power() orelse return null;
            return .{ .v = std.math.pow(f64, a.v, b.v) };
        }
        return a;
    }

    fn unary(p: *Parser) ?Val {
        if (p.eat("-") or p.eat("−")) {
            const a = p.unary() orelse return null;
            return .{ .v = -a.v, .pct = a.pct };
        }
        if (p.eat("+")) return p.unary();
        return p.postfix();
    }

    fn postfix(p: *Parser) ?Val {
        var a = p.atom() orelse return null;
        if (p.eat("%")) a = .{ .v = a.v / 100, .pct = true };
        return a;
    }

    fn atom(p: *Parser) ?Val {
        p.ws();
        if (p.i >= p.s.len) return null;
        const ch = p.s[p.i];
        if (ch == '(') {
            if (p.depth > 40) return null;
            p.i += 1;
            p.depth += 1;
            const v = p.sum() orelse return null;
            p.depth -= 1;
            if (!p.eat(")")) return null;
            return v;
        }
        if (std.ascii.isDigit(ch) or ch == '.') return p.number();
        if (std.ascii.isAlphabetic(ch)) return p.name();
        // currency signs in front of a number are ignored
        for ([_][]const u8{ "$", "€", "£", "₹", "¥" }) |cur| if (std.mem.startsWith(u8, p.s[p.i..], cur)) {
            p.i += cur.len;
            return p.number();
        };
        return null;
    }

    fn number(p: *Parser) ?Val {
        p.ws();
        var buf: [40]u8 = undefined;
        var n: usize = 0;
        var dot = false;
        while (p.i < p.s.len) : (p.i += 1) {
            const ch = p.s[p.i];
            if (std.ascii.isDigit(ch)) {
                if (n == buf.len) return null;
                buf[n] = ch;
                n += 1;
            } else if (ch == '.' and !dot) {
                dot = true;
                if (n == buf.len) return null;
                buf[n] = ch;
                n += 1;
            } else if (ch == ',' and n > 0 and !dot and p.i + 3 < p.s.len + 1 and p.i + 3 <= p.s.len and allDigits(p.s[p.i + 1 .. @min(p.i + 4, p.s.len)]) and (p.i + 4 >= p.s.len or !std.ascii.isDigit(p.s[p.i + 4]))) {
                // 1,200: a thousands comma (three digits after it)
            } else break;
        }
        if (n == 0) return null;
        p.any_number = true;
        var v = std.fmt.parseFloat(f64, buf[0..n]) catch return null;
        // 12k, 3.5m
        if (p.i < p.s.len and (p.s[p.i] == 'k' or p.s[p.i] == 'K') and (p.i + 1 >= p.s.len or !isNameChar(p.s[p.i + 1]))) {
            v *= 1000;
            p.i += 1;
        }
        return .{ .v = v };
    }

    fn name(p: *Parser) ?Val {
        const start = p.i;
        while (p.i < p.s.len and isNameChar(p.s[p.i])) p.i += 1;
        const w = p.s[start..p.i];
        var lb: [16]u8 = undefined;
        const lw = if (w.len <= lb.len) std.ascii.lowerString(&lb, w) else w;
        // functions
        const fns = [_][]const u8{ "sqrt", "round", "floor", "ceil", "abs", "min", "max", "log", "ln", "sin", "cos", "tan" };
        for (fns) |f| if (std.mem.eql(u8, lw, f)) {
            if (!p.eat("(")) return null;
            const a = p.sum() orelse return null;
            var b: ?Val = null;
            if (p.eat(",")) b = p.sum() orelse return null;
            if (!p.eat(")")) return null;
            p.any_name = true;
            const x = a.v;
            const v: f64 = if (std.mem.eql(u8, f, "sqrt")) @sqrt(x) else if (std.mem.eql(u8, f, "round")) @round(x) else if (std.mem.eql(u8, f, "floor")) @floor(x) else if (std.mem.eql(u8, f, "ceil")) @ceil(x) else if (std.mem.eql(u8, f, "abs")) @abs(x) else if (std.mem.eql(u8, f, "min")) @min(x, (b orelse a).v) else if (std.mem.eql(u8, f, "max")) @max(x, (b orelse a).v) else if (std.mem.eql(u8, f, "log")) std.math.log10(x) else if (std.mem.eql(u8, f, "ln")) @log(x) else if (std.mem.eql(u8, f, "sin")) @sin(x) else if (std.mem.eql(u8, f, "cos")) @cos(x) else @tan(x);
            return .{ .v = v };
        };
        if (std.mem.eql(u8, lw, "pi")) return p.named(std.math.pi);
        if (std.mem.eql(u8, lw, "e") and p.env.get("e") == null) return p.named(std.math.e);
        if (std.mem.eql(u8, lw, "sum") or std.mem.eql(u8, lw, "total")) return p.named(p.env.group_sum);
        if (std.mem.eql(u8, lw, "average") or std.mem.eql(u8, lw, "avg")) {
            if (p.env.group_n == 0) return null;
            return p.named(p.env.group_sum / @as(f64, @floatFromInt(p.env.group_n)));
        }
        if (std.mem.eql(u8, lw, "prev") or std.mem.eql(u8, lw, "ans")) return p.named(p.env.prev orelse return null);
        // a name, possibly of several words: the longest run of words that is defined
        var end = p.i;
        var best: ?struct { v: f64, end: usize } = null;
        while (true) {
            if (p.env.get(p.s[start..end])) |v| best = .{ .v = v, .end = end };
            // another word?
            var j = end;
            while (j < p.s.len and p.s[j] == ' ') j += 1;
            if (j == end or j >= p.s.len or !std.ascii.isAlphabetic(p.s[j])) break;
            var k = j;
            while (k < p.s.len and isNameChar(p.s[k])) k += 1;
            end = k;
        }
        const b = best orelse return null;
        p.i = b.end;
        return p.named(b.v);
    }

    fn named(p: *Parser, v: f64) Val {
        p.any_name = true;
        return .{ .v = v };
    }
};

fn allDigits(s: []const u8) bool {
    if (s.len != 3) return false;
    for (s) |ch| if (!std.ascii.isDigit(ch)) return false;
    return true;
}

/// "1,560", "0.333333", "12.5%", "1.2e+20".
pub fn format(buf: []u8, v: f64, pct: bool) []const u8 {
    const x = if (pct) v * 100 else v;
    const suffix: []const u8 = if (pct) "%" else "";
    if (@abs(x) >= 1e15 or (@abs(x) < 1e-6 and x != 0)) return std.fmt.bufPrint(buf, "{e:.4}{s}", .{ x, suffix }) catch "";
    var tmp: [64]u8 = undefined;
    var s: []const u8 = std.fmt.bufPrint(&tmp, "{d:.6}", .{x}) catch return "";
    if (std.mem.indexOfScalar(u8, s, '.') != null) {
        s = std.mem.trimEnd(u8, s, "0");
        s = std.mem.trimEnd(u8, s, ".");
    }
    if (std.mem.eql(u8, s, "-0")) s = "0";
    // thousands commas from 10,000 on
    const neg = s.len > 0 and s[0] == '-';
    const digits = if (neg) s[1..] else s;
    const int_len = std.mem.indexOfScalar(u8, digits, '.') orelse digits.len;
    var n: usize = 0;
    if (neg) {
        buf[0] = '-';
        n = 1;
    }
    for (digits, 0..) |ch, i| {
        if (n + 2 >= buf.len) break;
        if (int_len > 4 and i > 0 and i < int_len and (int_len - i) % 3 == 0) {
            buf[n] = ',';
            n += 1;
        }
        buf[n] = ch;
        n += 1;
    }
    for (suffix) |ch| if (n < buf.len) {
        buf[n] = ch;
        n += 1;
    };
    return buf[0..n];
}

/// The number written at byte `off` of `text`, as a byte range [start, end), with its
/// count of decimals (for scrubbing).
pub fn numberAt(text: []const u8, off: usize) ?struct { start: usize, end: usize, decimals: u8, value: f64 } {
    if (text.len == 0) return null;
    var i = @min(off, text.len - 1);
    const isNum = struct {
        fn f(ch: u8) bool {
            return std.ascii.isDigit(ch) or ch == '.';
        }
    }.f;
    if (!isNum(text[i])) {
        if (i > 0 and isNum(text[i - 1])) i -= 1 else return null;
    }
    var s = i;
    while (s > 0 and isNum(text[s - 1])) s -= 1;
    var e = i + 1;
    while (e < text.len and isNum(text[e])) e += 1;
    // not part of a word ("x2", "v1.2")
    if (s > 0 and std.ascii.isAlphabetic(text[s - 1])) return null;
    if (s > 0 and text[s - 1] == '-') s -= 1;
    const num = text[s..e];
    const v = std.fmt.parseFloat(f64, num) catch return null;
    var dec: u8 = 0;
    if (std.mem.indexOfScalar(u8, num, '.')) |d| dec = @intCast(@min(num.len - d - 1, 6));
    return .{ .start = s, .end = e, .decimals = dec, .value = v };
}

test "inline calculation" {
    var env: Env = .{};
    try std.testing.expect(line(&env, "rent = 1,200").?.show == false);
    try std.testing.expectEqual(@as(f64, 180), line(&env, "food = 15% of rent").?.value);
    try std.testing.expectEqual(@as(f64, 1560), line(&env, "Total: rent + food * 2 =").?.value);
    try std.testing.expectApproxEqAbs(@as(f64, 220), line(&env, "200 + 10% =").?.value, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 180), line(&env, "10% off 200 =").?.value, 1e-9);
    try std.testing.expectEqual(@as(f64, 12), line(&env, "3 x 4 =").?.value);
    try std.testing.expectEqual(@as(f64, 3), line(&env, "sqrt(9) =").?.value);
    try std.testing.expect(line(&env, "just words here") == null);
    try std.testing.expect(line(&env, "a == b") == null);
    var e2: Env = .{};
    _ = line(&e2, "monthly rent = 1000");
    try std.testing.expectEqual(@as(f64, 12000), line(&e2, "monthly rent * 12 =").?.value);
    _ = line(&e2, "2 + 3 =");
    try std.testing.expectEqual(@as(f64, 1005 + 12000), line(&e2, "sum =").?.value);
    var b: [32]u8 = undefined;
    try std.testing.expectEqualStrings("12,000", format(&b, 12000, false));
    try std.testing.expectEqualStrings("1560", format(&b, 1560, false));
    try std.testing.expectEqualStrings("0.333333", format(&b, 1.0 / 3.0, false));
    try std.testing.expectEqualStrings("15%", format(&b, 0.15, true));
    const n = numberAt("cost 12.50 each", 7).?;
    try std.testing.expectEqual(@as(usize, 5), n.start);
    try std.testing.expectEqual(@as(u8, 2), n.decimals);
}
