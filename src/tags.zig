//! #tags in text: one rule for drawing, indexing and search.
//! A tag starts with '#' at the start of a word, then letters, digits, '_', '-' or '/' (nested
//! tags: #project/lekha), and has at least one non-digit (so "#1" stays a number).
const std = @import("std");

fn tagChar(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '_' or ch == '-' or ch == '/' or ch >= 0x80;
}

pub const Iter = struct {
    text: []const u8,
    i: usize = 0,

    /// Next tag as [start, end) including the '#'.
    pub fn next(it: *Iter) ?[2]u32 {
        const t = it.text;
        while (it.i < t.len) {
            const i = it.i;
            it.i += 1;
            if (t[i] != '#') continue;
            if (i > 0 and !(t[i - 1] == ' ' or t[i - 1] == '\t' or t[i - 1] == '(' or t[i - 1] == '\n')) continue;
            var e = i + 1;
            var letter = false;
            while (e < t.len and tagChar(t[e])) : (e += 1) {
                if (!std.ascii.isDigit(t[e])) letter = true;
            }
            // a trailing '/' or '-' is punctuation, not part of the tag
            while (e > i + 1 and (t[e - 1] == '/' or t[e - 1] == '-')) e -= 1;
            if (e == i + 1 or !letter) continue;
            it.i = e;
            return .{ @intCast(i), @intCast(e) };
        }
        return null;
    }
};

test "tags" {
    var it: Iter = .{ .text = "see #research and #ml/papers, not a#b or #12 or #-" };
    try std.testing.expectEqual([2]u32{ 4, 13 }, it.next().?);
    try std.testing.expectEqual([2]u32{ 18, 28 }, it.next().?);
    try std.testing.expect(it.next() == null);
}
