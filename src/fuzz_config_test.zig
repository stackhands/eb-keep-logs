//! Fuzz tests for the configuration readers of eb-keep-logs: parsePolicy
//! and globMatch of src/lifecycle.zig, parsePosix, posixOffset,
//! civilFromDays and daysFromCivil of src/localtime.zig, and the command
//! specifications of src/cli_parse.zig.
const std = @import("std");
const testing = std.testing;
const Smith = testing.Smith;
const common = @import("zig_common");
const corpus = @import("fuzz_corpus.zig");
const lifecycle = @import("lifecycle.zig");
const localtime = @import("localtime.zig");
const cli_parse = @import("cli_parse.zig");

const max_input = 4096;

const policy_seeds = [_][]const u8{
    corpus.seed("policy.toml"),
    corpus.seed("policy-nul.toml"),
    corpus.seed("utf8-mixed.bin"),
    corpus.seed("empty.bin"),
};

const tz_seeds = [_][]const u8{
    corpus.seed("tz-cet.txt"),
    corpus.seed("tz-south.txt"),
    corpus.seed("tz-quoted.txt"),
    corpus.seed("date.txt"),
    corpus.seed("empty.bin"),
};

const glob_seeds = [_][]const u8{
    corpus.entry(&.{ "GCCcore/*", "GCCcore/14.2.0" }),
    corpus.entry(&.{ "Foo/1.?-*", "Foo/1.0-x" }),
    corpus.entry(&.{ "*", "*x" }),
    corpus.entry(&.{ corpus.raw("utf8-mixed.bin"), corpus.raw("utf8-mixed.bin") }),
    corpus.raw("glob-star.bin"),
    corpus.entry(&.{ "?Fo", "*\\1" }),
    corpus.entry(&.{ "*", "*\\1" }),
    corpus.entry(&.{ "", "" }),
};

const cli_seeds = [_][]const u8{
    corpus.seed("cli-args.txt"),
    corpus.entry(&.{"--help"}),
    corpus.seed("empty.bin"),
};

fn fuzzPolicy(_: void, smith: *Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var buf: [max_input]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];

    var err_msg: []const u8 = "";
    const pol = lifecycle.parsePolicy(a, raw, &err_msg) catch |err| switch (err) {
        error.BadPolicy => {
            try testing.expect(err_msg.len > 0);
            return;
        },
        error.OutOfMemory => return err,
    };
    try testing.expect(std.mem.indexOfScalar(u8, raw, 0) == null);
    try testing.expect(pol.min_observation_days >= 1);
    try testing.expect(pol.min_hits >= 1);
    try testing.expect(pol.warn_after_days <= pol.forbid_after_days);
    try testing.expect(pol.forbid_after_days <= pol.remove_after_days);
    for (pol.keep) |k| try testing.expect(k.len > 0);
}

test "fuzz lifecycle policy" {
    try testing.fuzz({}, fuzzPolicy, .{ .corpus = &policy_seeds });
}

fn fuzzGlob(_: void, smith: *Smith) anyerror!void {
    var pbuf: [256]u8 = undefined;
    const pattern = pbuf[0..smith.slice(&pbuf)];
    var tbuf: [256]u8 = undefined;
    const text = tbuf[0..smith.slice(&tbuf)];
    try testing.expect(lifecycle.globMatch("*", text));
    if (std.mem.indexOfAny(u8, text, "*?") == null) try testing.expect(lifecycle.globMatch(text, text));
    _ = lifecycle.globMatch(pattern, text);
}

test "fuzz lifecycle globs" {
    try testing.fuzz({}, fuzzGlob, .{ .corpus = &glob_seeds });
}

fn fuzzPosix(_: void, smith: *Smith) anyerror!void {
    var buf: [256]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];
    const t = smith.valueRangeAtMost(i64, -4_000_000_000, 4_000_000_000);

    const days = @divFloor(t, 86400);
    const c = localtime.civilFromDays(days);
    try testing.expectEqual(days, localtime.daysFromCivil(c.year, c.month, c.day));
    try testing.expect(c.month >= 1 and c.month <= 12);
    try testing.expect(c.day >= 1 and c.day <= localtime.daysInMonth(c.year, c.month));

    const p = localtime.parsePosix(raw) catch return;
    try testing.expect(p.std_off >= -24 * 3600 and p.std_off <= 24 * 3600);
    const off = localtime.posixOffset(p, t);
    if (p.dst) |d| {
        try testing.expect(off == p.std_off or off == d.off);
    } else {
        try testing.expectEqual(p.std_off, off);
    }
    const z: localtime.Zone = .{ .footer = p };
    try testing.expectEqual(off, z.offsetAt(t));
    if (z.fromLocal(t)) |u| try testing.expectEqual(t, u + z.offsetAt(u));
}

test "fuzz POSIX time zones" {
    try testing.fuzz({}, fuzzPosix, .{ .corpus = &tz_seeds });
}

const fuzz_cli = cli_parse.make(.{
    .prog = "fuzz",
    .help = "fuzz",
    .options = &.{
        cli_parse.req("exec"),
        cli_parse.flag("json"),
        cli_parse.strict("since"),
        cli_parse.append("input"),
        cli_parse.filled("out"),
        cli_parse.value("label"),
    },
    .positionals = &.{cli_parse.zeroOrMore("FILE")},
});

fn fuzzCli(_: void, smith: *Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var buf: [max_input]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];

    var argv: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, raw, 0);
    while (it.next()) |arg| {
        if (argv.items.len == 32) break;
        try argv.append(a, arg);
    }
    var outcome = try common.argparse.parse(a, &fuzz_cli.spec, argv.items);
    defer outcome.deinit(a);
    switch (outcome) {
        .ok => |parsed| try testing.expect(parsed.positionals.len <= argv.items.len),
        .action_done, .usage_error => {},
    }
}

test "fuzz command specifications" {
    try testing.fuzz({}, fuzzCli, .{ .corpus = &cli_seeds });
}
