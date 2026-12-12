//! Fuzzy matching for the switcher and command palette: the query's characters in order,
//! scored like fzf (consecutive runs and word starts count most, gaps cost a little).
const std = @import("std");

pub const max_hits = 32;

pub const Match = struct {
    score: i32,
    /// byte offsets in the candidate of the matched characters (for highlighting)
    pos: [max_hits]u16 = undefined,
    n: u8 = 0,
};

fn lower(ch: u8) u8 {
    return std.ascii.toLower(ch);
}

fn isBoundary(text: []const u8, i: usize) bool {
    if (i == 0) return true;
    const p = text[i - 1];
    if (p == ' ' or p == '-' or p == '_' or p == '/' or p == '.' or p == '(' or p == '[') return true;
    // camelCase
    return std.ascii.isLower(p) and std.ascii.isUpper(text[i]);
}

/// Scores `text` against `query` (case-insensitive for ASCII, spaces in the query are free).
/// Null when some query character is missing. Two passes: greedy forward to find the earliest
/// end, then backward from there for the tightest match.
pub fn match(query: []const u8, text: []const u8) ?Match {
    var q_buf: [128]u8 = undefined;
    var qn: usize = 0;
    for (query) |ch| {
        if (ch == ' ') continue;
        if (qn == q_buf.len) break;
        q_buf[qn] = lower(ch);
        qn += 1;
    }
    const q = q_buf[0..qn];
    if (q.len == 0) return .{ .score = 0 };
    // forward: does it match at all, and where does the first full match end?
    var qi: usize = 0;
    var end: usize = 0;
    for (text, 0..) |ch, i| {
        if (lower(ch) == q[qi]) {
            qi += 1;
            if (qi == q.len) {
                end = i;
                break;
            }
        }
    }
    if (qi < q.len) return null;
    // backward from the end: the latest start gives the tightest window
    var start = end;
    qi = q.len;
    var i = end + 1;
    while (i > 0) {
        i -= 1;
        if (lower(text[i]) == q[qi - 1]) {
            qi -= 1;
            start = i;
            if (qi == 0) break;
        }
    }
    // forward again inside the window, recording positions and scoring
    var m: Match = .{ .score = 0 };
    qi = 0;
    var prev: ?usize = null;
    i = start;
    while (i <= end and qi < q.len) : (i += 1) {
        if (lower(text[i]) != q[qi]) continue;
        var sc: i32 = 16;
        if (isBoundary(text, i)) sc += if (i == 0) 24 else 18;
        if (prev) |p| {
            if (p + 1 == i) sc += 14 else sc -= @intCast(@min(12, i - p - 1));
        }
        if (text[i] == query[@min(query.len - 1, qi)]) sc += 1; // exact case
        m.score += sc;
        if (m.n < max_hits) {
            m.pos[m.n] = @intCast(@min(i, 65535));
            m.n += 1;
        }
        prev = i;
        qi += 1;
    }
    // shorter candidates and earlier matches win ties
    m.score -= @intCast(@min(30, text.len / 4));
    m.score -= @intCast(@min(20, start));
    return m;
}

test "fuzzy" {
    try std.testing.expect(match("nn", "New note") != null);
    try std.testing.expect(match("xyz", "New note") == null);
    const a = match("ft", "Field trip").?;
    const b = match("ft", "after").?;
    try std.testing.expect(a.score > b.score);
    try std.testing.expectEqual(@as(u8, 2), a.n);
    try std.testing.expectEqual(@as(u16, 6), a.pos[1]);
    const h1 = match("h1", "Heading 1").?;
    try std.testing.expect(h1.n == 2);
}
