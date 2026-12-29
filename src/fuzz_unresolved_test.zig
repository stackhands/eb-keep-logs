//! Fuzz test for `UnresolvedTrack` in src/why.zig, which chooses the rows of
//! `failures --unresolved`.
//! Each input byte is one build: its target, its NAME and its outcome.
//! The rows are checked against a backward search over the same builds.
const std = @import("std");
const testing = std.testing;
const Smith = testing.Smith;
const corpus = @import("fuzz_corpus.zig");
const why = @import("why.zig");

const max_builds = 256;

const seeds = [_][]const u8{
    corpus.entry(&.{ "", "" }),
    corpus.entry(&.{ "aa", "\x00\x0c\x01\x02" }),
    corpus.entry(&.{ "pkg", "\x03\x0f\x1b\x27\x33" }),
    corpus.entry(&.{ "\xff\xfe", "\x00\x01\x00\x04\x05\x08" }),
    corpus.entry(&.{ "x", "\x10\x11\x12\x13\x14\x15\x16\x17" }),
};

const Seen = struct { target: []const u8, name: []const u8, outcome: why.Outcome };

fn samePair(a: Seen, b: Seen) bool {
    return std.mem.eql(u8, a.target, b.target) and std.mem.eql(u8, a.name, b.name);
}

fn fuzzUnresolved(_: void, smith: *Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var stem_buf: [32]u8 = undefined;
    const stem = stem_buf[0..smith.slice(&stem_buf)];
    var buf: [max_builds]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];

    const targets = [_][]const u8{ "", "cpu", "gpu", stem };
    var names: [4][]const u8 = undefined;
    for (&names, 0..) |*n, i| n.* = try std.fmt.allocPrint(a, "{s}-{d}", .{ stem, i });

    var seen: [max_builds]Seen = undefined;
    var track: why.UnresolvedTrack = .{ .arena = a };
    for (raw, 0..) |byte, i| {
        const outcome: why.Outcome = switch (byte % 3) {
            0 => .failed,
            1 => .success,
            else => .unknown,
        };
        const s: Seen = .{ .target = targets[(byte / 3) % 4], .name = names[(byte / 12) % 4], .outcome = outcome };
        seen[i] = s;
        const slot = try track.note(s.target, s.name, s.outcome);
        try testing.expectEqual(@as(?usize, slot), track.find(s.target, s.name));
    }
    const builds = seen[0..raw.len];
    const rows = try track.rows(a);

    var expected: usize = 0;
    for (builds, 0..) |s, i| {
        if (s.outcome != .failed) continue;
        var open = true;
        for (builds[i + 1 ..]) |later| {
            if (later.outcome != .unknown and samePair(s, later)) {
                open = false;
                break;
            }
        }
        if (!open) continue;
        try testing.expect(expected < rows.len);
        try testing.expectEqual(i, rows[expected]);
        expected += 1;
    }
    try testing.expectEqual(expected, rows.len);
    for (rows, 0..) |r, k| {
        try testing.expectEqual(why.Outcome.failed, builds[r].outcome);
        if (k > 0) try testing.expect(rows[k - 1] < r);
        for (rows[0..k]) |q| try testing.expect(!samePair(builds[q], builds[r]));
    }
    try testing.expectEqualSlices(usize, rows, try track.rows(a));
}

test "fuzz unresolved failures" {
    try testing.fuzz({}, fuzzUnresolved, .{ .corpus = &seeds });
}
