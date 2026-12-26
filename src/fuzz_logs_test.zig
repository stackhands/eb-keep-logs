//! Fuzz tests for the log readers of eb-keep-logs: gunzip, readLog,
//! analyze, verdict, tookSeconds and isCompilerOrLinkerError of
//! src/why.zig, the scan functions of src/scan.zig, and formatPending of
//! src/pending.zig.
//! Every readLog goes through staysInside, so it stays in the scratch tree.
const std = @import("std");
const testing = std.testing;
const Smith = testing.Smith;
const corpus = @import("fuzz_corpus.zig");
const scratch = @import("fuzz_scratch.zig");
const why = @import("why.zig");
const scan = @import("scan.zig");
const pending = @import("pending.zig");

const max_input = 4096;

const log_seeds = [_][]const u8{
    corpus.seed("log-failed.txt"),
    corpus.seed("log-stdout.txt"),
    corpus.seed("meson.txt"),
    corpus.seed("command-output.txt"),
    corpus.seed("pending-dryrun.txt"),
    corpus.seed("utf8-mixed.bin"),
    corpus.seed("empty.bin"),
};

const gzip_seeds = [_][]const u8{
    corpus.seed("log.gz"),
    corpus.seed("log-two-members.gz"),
    corpus.seed("log-failed.txt"),
    corpus.seed("empty.bin"),
};

const path_seeds = [_][]const u8{
    corpus.entry(&.{ "input", corpus.raw("log-failed.txt") }),
    corpus.entry(&.{ "input.gz", corpus.raw("log.gz") }),
    corpus.entry(&.{ corpus.raw("path-rel.txt"), "x" }),
    corpus.entry(&.{ corpus.raw("path-back.txt"), "x" }),
    corpus.entry(&.{ corpus.raw("path-escape.txt"), "x" }),
    corpus.entry(&.{ corpus.raw("path-abs.txt"), "x" }),
    corpus.entry(&.{ corpus.raw("path-link.txt"), "x" }),
    corpus.entry(&.{ corpus.raw("path-nul.bin"), "x" }),
    corpus.entry(&.{ "", "" }),
};

fn fuzzWhy(_: void, smith: *Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var buf: [max_input]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];

    for ([_]why.Source{ .session, .stdout }) |source| {
        const got = try why.analyze(a, raw, source);
        if (got.error_line) |line| {
            try testing.expect(line.no >= 1);
            try testing.expect(line.start <= raw.len);
            try testing.expect(line.start + line.text.len <= raw.len);
        }
    }
    _ = try why.verdict(a, raw);
    var it = std.mem.splitScalar(u8, raw, '\n');
    while (it.next()) |line| {
        _ = why.isCompilerOrLinkerError(line);
        _ = why.tookSeconds(line);
    }
}

test "fuzz why log analysis" {
    try testing.fuzz({}, fuzzWhy, .{ .corpus = &log_seeds });
}

fn fuzzScan(_: void, smith: *Smith) anyerror!void {
    var buf: [max_input]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];

    if (scan.lastCommandOutput(raw)) |p| {
        try testing.expect(p.len > 0 and p[0] == '/');
        try testing.expect(std.mem.indexOf(u8, p, "/run-shell-cmd-output/") != null);
    }
    if (scan.failedCommandOutput(raw)) |p| try testing.expect(p.len <= raw.len);
    _ = scan.mesonPassed(raw);
    if (scan.lastMesonDir(raw, true)) |d| try testing.expect(std.unicode.utf8ValidateSlice(d));
    _ = scan.lastMesonDir(raw, false);
    _ = scan.otherBuild(raw, "hello-2.12.1");
}

test "fuzz build log scans" {
    try testing.fuzz({}, fuzzScan, .{ .corpus = &log_seeds });
}

fn fuzzPending(_: void, smith: *Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var buf: [max_input]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];

    const text = pending.formatPending(a, raw) catch |err| switch (err) {
        error.NotAReport => return,
        error.OutOfMemory => return err,
    };
    try testing.expect(std.unicode.utf8ValidateSlice(text));
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |line| {
        if (line.len == 0) continue;
        try testing.expect(std.mem.startsWith(u8, line, "build ") or std.mem.startsWith(u8, line, "missing ") or std.mem.eql(u8, line, "nothing to build"));
    }
}

test "fuzz pending reports" {
    try testing.fuzz({}, fuzzPending, .{ .corpus = &log_seeds });
}

fn fuzzGzip(_: void, smith: *Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var buf: [max_input]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];

    const text = why.gunzip(a, raw) catch |err| switch (err) {
        error.BadGzip, error.StreamTooLong => return,
        error.OutOfMemory => return err,
    };
    try testing.expect(raw.len >= 18);
    _ = try why.analyze(a, text, .session);
}

test "fuzz gunzip" {
    try testing.fuzz({}, fuzzGzip, .{ .corpus = &gzip_seeds });
}

fn fuzzReadLog(s: scratch.Scratch, smith: *Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var nbuf: [256]u8 = undefined;
    const name = nbuf[0..smith.slice(&nbuf)];
    var buf: [max_input]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];

    try s.write("input", raw);
    try s.write("input.gz", raw);
    if (!scratch.staysInside(s.fd, name)) return;
    try testing.expect(s.holdsFd(s.fd));
    const text = why.readLog(a, s.fd, name) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return,
    };
    if (!std.mem.endsWith(u8, name, ".gz")) {
        const again = try why.readLog(a, s.fd, name);
        try testing.expectEqualStrings(text, again);
    }
}

test "fuzz readLog inside the scratch tree" {
    const s = try scratch.Scratch.init(testing.allocator, "log");
    defer s.deinit();
    try testing.fuzz(s, fuzzReadLog, .{ .corpus = &path_seeds });
}
