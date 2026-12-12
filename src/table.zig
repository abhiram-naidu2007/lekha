//! Table blocks: the block's text is the table, rows split by '\n' and cells by '\t' (so it
//! copies straight into a spreadsheet and back). A cell that starts with '=' is a formula,
//! shown as its value while the caret is elsewhere:
//!   =B2*C2   =sum(B2:B9)   =avg(B:B)   =max(A2:C2)-min(A2:C2)   =round(B2/3, 1)
//! References are A1 style (column letters, row numbers from 1, the header row included);
//! B:B is the whole column except the formula's own cell. Functions: sum, avg (average),
//! min, max, count, abs, round, sqrt.
const std = @import("std");
const chart = @import("chart.zig");

pub const max_cells = 4096;

/// The cells of a table text: byte ranges, row by row.
pub const Grid = struct {
    /// [start, end) of each cell's text in the block
    cells: std.ArrayList([2]u32) = .empty,
    /// index of each row's first cell in `cells`, plus a final entry (= cells.len)
    rows: std.ArrayList(u32) = .empty,
    cols: u32 = 0,

    pub fn deinit(g: *Grid, gpa: std.mem.Allocator) void {
        g.cells.deinit(gpa);
        g.rows.deinit(gpa);
    }

    pub fn build(g: *Grid, gpa: std.mem.Allocator, text: []const u8) !void {
        g.cells.clearRetainingCapacity();
        g.rows.clearRetainingCapacity();
        g.cols = 0;
        var start: u32 = 0;
        try g.rows.append(gpa, 0);
        var i: u32 = 0;
        while (i <= text.len) : (i += 1) {
            const end_row = i == text.len or text[i] == '\n';
            if (end_row or text[i] == '\t') {
                if (g.cells.items.len < max_cells) try g.cells.append(gpa, .{ start, i });
                start = i + 1;
                if (end_row) {
                    const n: u32 = @intCast(g.cells.items.len - g.rows.items[g.rows.items.len - 1]);
                    g.cols = @max(g.cols, n);
                    try g.rows.append(gpa, @intCast(g.cells.items.len));
                }
            }
        }
    }

    pub fn rowCount(g: *const Grid) u32 {
        return @intCast(g.rows.items.len - 1);
    }

    /// The cell at (row, col), or null when that row is shorter.
    pub fn at(g: *const Grid, row: u32, col: u32) ?[2]u32 {
        if (row >= g.rowCount()) return null;
        const a = g.rows.items[row];
        const b = g.rows.items[row + 1];
        if (a + col >= b) return null;
        return g.cells.items[a + col];
    }

    /// Row and column of the cell holding byte `off`.
    pub fn find(g: *const Grid, off: u32) [2]u32 {
        var r: u32 = 0;
        while (r < g.rowCount()) : (r += 1) {
            const a = g.rows.items[r];
            const b = g.rows.items[r + 1];
            for (g.cells.items[a..b], 0..) |cl, k| if (off >= cl[0] and off <= cl[1]) return .{ r, @intCast(k) };
        }
        return .{ 0, 0 };
    }
};

pub const Value = union(enum) {
    num: f64,
    text: []const u8,
    empty,
    err: []const u8,
};

/// Evaluates formulas of one table.
pub const Eval = struct {
    text: []const u8,
    grid: *const Grid,
    /// cells being evaluated (cycles) and the values found, by cell index
    busy: []bool,
    memo: []?Value,

    pub fn init(gpa: std.mem.Allocator, text: []const u8, grid: *const Grid) !Eval {
        const n = grid.cells.items.len;
        const busy = try gpa.alloc(bool, n);
        @memset(busy, false);
        const memo = try gpa.alloc(?Value, n);
        @memset(memo, null);
        return .{ .text = text, .grid = grid, .busy = busy, .memo = memo };
    }

    pub fn deinit(e: *Eval, gpa: std.mem.Allocator) void {
        gpa.free(e.busy);
        gpa.free(e.memo);
    }

    pub fn isFormula(raw: []const u8) bool {
        const t = std.mem.trimStart(u8, raw, " ");
        return t.len > 1 and t[0] == '=';
    }

    /// The value of cell `ci` (index into grid.cells).
    pub fn cell(e: *Eval, ci: usize) Value {
        if (e.memo[ci]) |v| return v;
        const r = e.grid.cells.items[ci];
        const raw = std.mem.trim(u8, e.text[r[0]..r[1]], " ");
        var v: Value = undefined;
        if (raw.len == 0) {
            v = .empty;
        } else if (isFormula(raw)) {
            if (e.busy[ci]) return .{ .err = "#CYCLE" };
            e.busy[ci] = true;
            var p: Parser = .{ .e = e, .s = raw[1..], .self = @intCast(ci) };
            v = p.top();
            e.busy[ci] = false;
        } else if (number(raw)) |x| {
            v = .{ .num = x };
        } else v = .{ .text = raw };
        e.memo[ci] = v;
        return v;
    }
};

/// A plain number in a cell: "12", "1,234.5", "40%" (0.4), "$12", "1.2k".
pub fn number(raw: []const u8) ?f64 {
    const n = chart.parseNum(raw) orelse return null;
    if (n.total) |t| return if (t == 0) null else n.v / t;
    return if (n.pct) n.v / 100 else n.v;
}

const Parser = struct {
    e: *Eval,
    s: []const u8,
    i: usize = 0,
    self: u32,
    err: ?[]const u8 = null,

    fn top(p: *Parser) Value {
        const x = p.expr();
        p.space();
        if (p.err) |m| return .{ .err = m };
        if (p.i != p.s.len) return .{ .err = "#ERR" };
        if (std.math.isNan(x) or std.math.isInf(x)) return .{ .err = "#DIV/0" };
        return .{ .num = x };
    }

    fn fail(p: *Parser, m: []const u8) f64 {
        if (p.err == null) p.err = m;
        return 0;
    }

    fn space(p: *Parser) void {
        while (p.i < p.s.len and p.s[p.i] == ' ') p.i += 1;
    }

    fn peek(p: *Parser) u8 {
        p.space();
        return if (p.i < p.s.len) p.s[p.i] else 0;
    }

    fn expr(p: *Parser) f64 {
        var x = p.term();
        while (true) {
            const c = p.peek();
            if (c != '+' and c != '-') return x;
            p.i += 1;
            const y = p.term();
            x = if (c == '+') x + y else x - y;
        }
    }

    fn term(p: *Parser) f64 {
        var x = p.power();
        while (true) {
            const c = p.peek();
            if (c != '*' and c != '/') return x;
            p.i += 1;
            const y = p.power();
            if (c == '/' and y == 0) return p.fail("#DIV/0");
            x = if (c == '*') x * y else x / y;
        }
    }

    fn power(p: *Parser) f64 {
        const x = p.unary();
        if (p.peek() == '^') {
            p.i += 1;
            return std.math.pow(f64, x, p.power());
        }
        return x;
    }

    fn unary(p: *Parser) f64 {
        const c = p.peek();
        if (c == '-') {
            p.i += 1;
            return -p.unary();
        }
        if (c == '+') {
            p.i += 1;
            return p.unary();
        }
        var x = p.atom();
        if (p.peek() == '%') {
            p.i += 1;
            x /= 100;
        }
        return x;
    }

    fn atom(p: *Parser) f64 {
        const c = p.peek();
        if (c == '(') {
            p.i += 1;
            const x = p.expr();
            if (p.peek() != ')') return p.fail("#ERR");
            p.i += 1;
            return x;
        }
        if (std.ascii.isDigit(c) or c == '.') {
            const st = p.i;
            // a comma separates arguments here, never thousands
            while (p.i < p.s.len and (std.ascii.isDigit(p.s[p.i]) or p.s[p.i] == '.')) p.i += 1;
            return std.fmt.parseFloat(f64, p.s[st..p.i]) catch p.fail("#ERR");
        }
        if (std.ascii.isAlphabetic(c)) {
            const st = p.i;
            while (p.i < p.s.len and std.ascii.isAlphabetic(p.s[p.i])) p.i += 1;
            const name = p.s[st..p.i];
            if (p.peek() == '(') {
                p.i += 1;
                return p.call(name);
            }
            // a cell reference
            p.i = st;
            const r = p.ref() orelse return p.fail("#REF");
            return p.refValue(r[0], r[1]);
        }
        return p.fail("#ERR");
    }

    /// "B12" as (row, col), rows and columns from 0; a bare "B" gives row maxInt.
    fn ref(p: *Parser) ?[2]u32 {
        p.space();
        var col: u32 = 0;
        var nl: usize = 0;
        while (p.i < p.s.len and std.ascii.isAlphabetic(p.s[p.i]) and nl < 3) : (nl += 1) {
            col = col * 26 + (std.ascii.toUpper(p.s[p.i]) - 'A' + 1);
            p.i += 1;
        }
        if (nl == 0) return null;
        var row: u32 = 0;
        var nd: usize = 0;
        while (p.i < p.s.len and std.ascii.isDigit(p.s[p.i]) and nd < 6) : (nd += 1) {
            row = row * 10 + (p.s[p.i] - '0');
            p.i += 1;
        }
        if (nd > 0 and row == 0) return null;
        return .{ if (nd == 0) std.math.maxInt(u32) else row - 1, col - 1 };
    }

    fn cellIndex(p: *Parser, row: u32, col: u32) ?usize {
        const g = p.e.grid;
        if (row >= g.rowCount()) return null;
        const a = g.rows.items[row];
        if (a + col >= g.rows.items[row + 1]) return null;
        return a + col;
    }

    fn refValue(p: *Parser, row: u32, col: u32) f64 {
        if (row == std.math.maxInt(u32)) return p.fail("#REF");
        const ci = p.cellIndex(row, col) orelse return 0;
        return switch (p.e.cell(ci)) {
            .num => |x| x,
            .empty => 0,
            .text => p.fail("#VALUE"),
            .err => |m| p.fail(m),
        };
    }

    const Agg = struct {
        sum: f64 = 0,
        n: u32 = 0,
        min: f64 = std.math.inf(f64),
        max: f64 = -std.math.inf(f64),
        fn add(a: *Agg, x: f64) void {
            a.sum += x;
            a.n += 1;
            a.min = @min(a.min, x);
            a.max = @max(a.max, x);
        }
    };

    fn call(p: *Parser, name_in: []const u8) f64 {
        var nb: [16]u8 = undefined;
        if (name_in.len > nb.len) return p.fail("#NAME");
        const name = std.ascii.lowerString(&nb, name_in);
        var agg: Agg = .{};
        var args: [4]f64 = undefined;
        var nargs: usize = 0;
        if (p.peek() != ')') while (true) {
            // a range adds its numbers; anything else is one value
            const save = p.i;
            if (p.ref()) |a| {
                if (p.peek() == ':') {
                    p.i += 1;
                    const b = p.ref() orelse return p.fail("#REF");
                    p.range(a, b, &agg);
                } else {
                    p.i = save;
                    const x = p.expr();
                    agg.add(x);
                    if (nargs < args.len) args[nargs] = x;
                    nargs += 1;
                }
            } else {
                p.i = save;
                const x = p.expr();
                agg.add(x);
                if (nargs < args.len) args[nargs] = x;
                nargs += 1;
            }
            if (p.err != null) return 0;
            const c = p.peek();
            if (c == ',' or c == ';') {
                p.i += 1;
                continue;
            }
            break;
        };
        if (p.peek() != ')') return p.fail("#ERR");
        p.i += 1;
        const eq = std.mem.eql;
        if (eq(u8, name, "sum")) return agg.sum;
        if (eq(u8, name, "count")) return @floatFromInt(agg.n);
        if (eq(u8, name, "avg") or eq(u8, name, "average") or eq(u8, name, "mean")) return if (agg.n == 0) p.fail("#DIV/0") else agg.sum / @as(f64, @floatFromInt(agg.n));
        if (eq(u8, name, "min")) return if (agg.n == 0) 0 else agg.min;
        if (eq(u8, name, "max")) return if (agg.n == 0) 0 else agg.max;
        if (eq(u8, name, "abs") and nargs == 1) return @abs(args[0]);
        if (eq(u8, name, "sqrt") and nargs == 1) return if (args[0] < 0) p.fail("#NUM") else @sqrt(args[0]);
        if (eq(u8, name, "round") and (nargs == 1 or nargs == 2)) {
            const k = std.math.pow(f64, 10, if (nargs == 2) @round(args[1]) else 0);
            return @round(args[0] * k) / k;
        }
        return p.fail("#NAME");
    }

    /// Numbers in the rectangle a..b (text and empty cells are skipped, as in spreadsheets).
    fn range(p: *Parser, a: [2]u32, b: [2]u32, agg: *Agg) void {
        const g = p.e.grid;
        const whole = a[0] == std.math.maxInt(u32) or b[0] == std.math.maxInt(u32);
        const r0 = if (whole) 0 else @min(a[0], b[0]);
        const r1 = if (whole) g.rowCount() -| 1 else @max(a[0], b[0]);
        const c0 = @min(a[1], b[1]);
        const c1 = @max(a[1], b[1]);
        var r = r0;
        while (r <= r1 and r < g.rowCount()) : (r += 1) {
            var c = c0;
            while (c <= c1) : (c += 1) {
                const ci = p.cellIndex(r, c) orelse continue;
                if (ci == p.self) continue;
                switch (p.e.cell(ci)) {
                    .num => |x| agg.add(x),
                    .err => |m| {
                        _ = p.fail(m);
                        return;
                    },
                    else => {},
                }
            }
        }
    }
};

/// A value as shown in its cell: up to 6 decimals, trailing zeros gone, thousands grouped.
pub fn format(buf: []u8, v: Value) []const u8 {
    return switch (v) {
        .num => |x| fmtNum(buf, x),
        .text => |t| t,
        .empty => "",
        .err => |m| m,
    };
}

fn fmtNum(buf: []u8, x: f64) []const u8 {
    if (@abs(x) >= 1e15 or (@abs(x) < 1e-6 and x != 0)) return std.fmt.bufPrint(buf, "{e:.3}", .{x}) catch "#NUM";
    var tmp: [64]u8 = undefined;
    var s: []const u8 = std.fmt.bufPrint(&tmp, "{d:.6}", .{x}) catch return "#NUM";
    if (std.mem.indexOfScalar(u8, s, '.') != null) {
        s = std.mem.trimEnd(u8, s, "0");
        s = std.mem.trimEnd(u8, s, ".");
    }
    if (std.mem.eql(u8, s, "-0")) s = "0";
    // group the integer part by thousands
    const neg = s.len > 0 and s[0] == '-';
    const body = if (neg) s[1..] else s;
    const int_len = std.mem.indexOfScalar(u8, body, '.') orelse body.len;
    var n: usize = 0;
    if (neg) {
        buf[n] = '-';
        n += 1;
    }
    for (body[0..int_len], 0..) |ch, k| {
        if (k > 0 and (int_len - k) % 3 == 0 and int_len > 4) {
            buf[n] = ',';
            n += 1;
        }
        buf[n] = ch;
        n += 1;
    }
    @memcpy(buf[n .. n + body.len - int_len], body[int_len..]);
    n += body.len - int_len;
    return buf[0..n];
}

fn evalText(gpa: std.mem.Allocator, text: []const u8, row: u32, col: u32, buf: []u8) ![]const u8 {
    var g: Grid = .{};
    defer g.deinit(gpa);
    try g.build(gpa, text);
    var e = try Eval.init(gpa, text, &g);
    defer e.deinit(gpa);
    const ci = g.rows.items[row] + col;
    const v = e.cell(ci);
    return switch (v) {
        .text => |t| std.fmt.bufPrint(buf, "{s}", .{t}),
        else => std.fmt.bufPrint(buf, "{s}", .{format(buf[32..], v)}),
    };
}

test "table formulas" {
    const gpa = std.testing.allocator;
    const t =
        "Item\tQty\tPrice\tTotal\n" ++
        "Pens\t3\t$1.50\t=B2*C2\n" ++
        "Paper\t10\t0.25\t=b3*c3\n" ++
        "Sum\t=sum(B2:B3)\t=avg(C2:C3)\t=sum(D2:D3)\n" ++
        "x\t=A1\t=1/0\t=D5\n" ++
        "y\t=round(10/3, 2)\t=max(B2:C3)-min(B2:C3)\t=2^10 + 40%";
    var buf: [96]u8 = undefined;
    try std.testing.expectEqualStrings("4.5", try evalText(gpa, t, 1, 3, &buf));
    try std.testing.expectEqualStrings("2.5", try evalText(gpa, t, 2, 3, &buf));
    try std.testing.expectEqualStrings("13", try evalText(gpa, t, 3, 1, &buf));
    try std.testing.expectEqualStrings("0.875", try evalText(gpa, t, 3, 2, &buf));
    try std.testing.expectEqualStrings("7", try evalText(gpa, t, 3, 3, &buf));
    try std.testing.expectEqualStrings("#VALUE", try evalText(gpa, t, 4, 1, &buf));
    try std.testing.expectEqualStrings("#DIV/0", try evalText(gpa, t, 4, 2, &buf));
    try std.testing.expectEqualStrings("#CYCLE", try evalText(gpa, t, 4, 3, &buf));
    try std.testing.expectEqualStrings("3.33", try evalText(gpa, t, 5, 1, &buf));
    try std.testing.expectEqualStrings("9.75", try evalText(gpa, t, 5, 2, &buf));
    try std.testing.expectEqualStrings("1024.4", try evalText(gpa, t, 5, 3, &buf));
    try std.testing.expectEqualStrings("-1,234,567.5", fmtNum(&buf, -1234567.5));
    var g: Grid = .{};
    defer g.deinit(gpa);
    try g.build(gpa, "a\tb\n\tc\td");
    try std.testing.expectEqual(@as(u32, 3), g.cols);
    try std.testing.expectEqual(@as(u32, 2), g.rowCount());
    try std.testing.expectEqual([2]u32{ 1, 2 }, g.find(8));
}
