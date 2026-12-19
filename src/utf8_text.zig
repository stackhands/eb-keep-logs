//! Rewriting raw bytes that are not valid UTF-8, for a report that goes to
//! stdout as plain text or as `--json`: both promise UTF-8 text, and a raw
//! byte from a module name, a record path, or a dry-run line is not it.
const std = @import("std");
const Allocator = std.mem.Allocator;

/// Controls that must not be copied into a report. `one_line` also replaces
/// TAB, CR, and LF: those bytes are real text in a multi-line field such as
/// normalized command output, and they are record separators in a one-line
/// report. U+2028, U+2029, and the bidi overrides are replaced in both.
fn codepointBad(cp: u21, one_line: bool) bool {
    if (!one_line and (cp == '\t' or cp == '\n' or cp == '\r')) return false;
    if (cp <= 0x1F or cp == 0x7F) return true;
    if (cp >= 0x80 and cp <= 0x9F) return true;
    if (cp == 0x2028 or cp == 0x2029) return true;
    if (cp >= 0x202A and cp <= 0x202E) return true;
    if (cp >= 0x2066 and cp <= 0x2069) return true;
    return false;
}

fn untouched(s: []const u8, one_line: bool) bool {
    var i: usize = 0;
    while (i < s.len) {
        const n: usize = std.unicode.utf8ByteSequenceLength(s[i]) catch return false;
        if (i + n > s.len) return false;
        const cp = std.unicode.utf8Decode(s[i..][0..n]) catch return false;
        if (codepointBad(cp, one_line)) return false;
        i += n;
    }
    return true;
}

fn emit(s: []const u8, w: *std.Io.Writer, one_line: bool) std.Io.Writer.Error!void {
    var i: usize = 0;
    while (i < s.len) {
        const n: usize = std.unicode.utf8ByteSequenceLength(s[i]) catch 0;
        if (n > 0 and i + n <= s.len) if (std.unicode.utf8Decode(s[i..][0..n])) |cp| {
            if (codepointBad(cp, one_line)) try w.writeAll("\u{FFFD}") else try w.writeAll(s[i..][0..n]);
            i += n;
            continue;
        } else |_| {};
        try w.writeAll("\u{FFFD}");
        i += 1;
    }
}

/// `s` with each byte that is not part of a UTF-8 character, and each
/// terminal or bidi control, replaced by U+FFFD. TAB, CR, and LF stay, so a
/// multi-line field keeps its lines. `s` itself, with no copy, when nothing
/// in it needs replacing.
pub fn utf8(arena: Allocator, s: []const u8) Allocator.Error![]const u8 {
    if (untouched(s, false)) return s;
    var out: std.Io.Writer.Allocating = .init(arena);
    emit(s, &out.writer, false) catch return error.OutOfMemory;
    return out.written();
}

/// `s` for a `{f}` placeholder. One report line: a line break or a terminal
/// control in `s` is U+FFFD, and nothing is allocated up front.
pub fn text(s: []const u8) std.fmt.Alt([]const u8, write) {
    return .{ .data = s };
}

pub fn appendUtf8(gpa: Allocator, out: *std.ArrayList(u8), s: []const u8) Allocator.Error!void {
    if (untouched(s, true)) return out.appendSlice(gpa, s);
    var i: usize = 0;
    while (i < s.len) {
        const n: usize = std.unicode.utf8ByteSequenceLength(s[i]) catch 0;
        if (n > 0 and i + n <= s.len) if (std.unicode.utf8Decode(s[i..][0..n])) |cp| {
            if (codepointBad(cp, true)) try out.appendSlice(gpa, "\u{FFFD}") else try out.appendSlice(gpa, s[i..][0..n]);
            i += n;
            continue;
        } else |_| {};
        try out.appendSlice(gpa, "\u{FFFD}");
        i += 1;
    }
}

fn write(s: []const u8, w: *std.Io.Writer) std.Io.Writer.Error!void {
    return emit(s, w, true);
}

test "a bad byte is replaced one at a time, and valid text is untouched" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("a\u{FFFD}b\u{e9}", try utf8(a, "a\xffb\u{e9}"));
    try std.testing.expectEqualStrings("\u{FFFD}(\u{FFFD}\u{FFFD}\u{FFFD}", try utf8(a, "\xc3(\xed\xa0\x80"));
    const valid = "caf\u{e9}";
    try std.testing.expectEqual(valid.ptr, (try utf8(a, valid)).ptr);
}

test "text writes what utf8 returns" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "a\xffb\u{e9}", "\xc3(\xed\xa0\x80", "caf\u{e9}", "" }) |s| {
        try std.testing.expectEqualStrings(try utf8(a, s), try std.fmt.allocPrint(a, "{f}", .{text(s)}));
    }
}

test "a one-line report drops line breaks and terminal controls" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // A multi-line field keeps LF. ESC, C1, and a bidi override do not.
    try std.testing.expectEqualStrings("a\nb", try utf8(a, "a\nb"));
    try std.testing.expectEqualStrings("a\u{FFFD}b", try utf8(a, "a\x1bb"));
    try std.testing.expectEqualStrings("a\u{FFFD}b", try utf8(a, "a\xc2\x85b"));
    try std.testing.expectEqualStrings("a\u{FFFD}b", try utf8(a, "a\u{202E}b"));
    var line: std.ArrayList(u8) = .empty;
    defer line.deinit(a);
    try appendUtf8(a, &line, "a\nb\x1b");
    try std.testing.expectEqualStrings("a\u{FFFD}b\u{FFFD}", line.items);
    try std.testing.expectEqualStrings("ok\u{FFFD}user=root", try std.fmt.allocPrint(a, "{f}", .{text("ok\nuser=root")}));
}
