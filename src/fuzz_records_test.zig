//! Fuzz tests for the record readers of eb-keep-logs: field, parseRecord
//! and formatLoads of src/loads.zig, readString and readScalar of
//! src/json_walk.zig, parseHits and underPrefix of src/used.zig,
//! nextObject, execMatches and formatRuns of src/runs.zig, and utf8 and
//! appendUtf8 of src/utf8_text.zig.
const std = @import("std");
const testing = std.testing;
const Smith = testing.Smith;
const corpus = @import("fuzz_corpus.zig");
const loads = @import("loads.zig");
const json_walk = @import("json_walk.zig");
const used = @import("used.zig");
const runs = @import("runs.zig");
const utf8_text = @import("utf8_text.zig");

const max_input = 4096;

const loads_seeds = [_][]const u8{
    corpus.seed("loads-record.txt"),
    corpus.seed("loads-syslog.txt"),
    corpus.seed("utf8-mixed.bin"),
    corpus.seed("empty.bin"),
};

const json_seeds = [_][]const u8{
    corpus.seed("xalt-run.json"),
    corpus.seed("xalt-link.json"),
    corpus.seed("xalt-pkg.json"),
    corpus.seed("xalt-controls.json"),
    corpus.seed("json-escapes.json"),
    corpus.seed("json-numbers.json"),
    corpus.seed("loads-record.txt"),
    corpus.seed("utf8-mixed.bin"),
    corpus.seed("empty.bin"),
};

const pair_seeds = [_][]const u8{
    corpus.entry(&.{ "/opt/pkg", corpus.raw("xalt-run.json") }),
    corpus.entry(&.{ "/", corpus.raw("xalt-link.json") }),
    corpus.entry(&.{ "run", corpus.raw("xalt-controls.json") }),
    corpus.entry(&.{ "/opt/pkg/", corpus.raw("xalt-pkg.json") }),
    corpus.entry(&.{ corpus.raw("utf8-mixed.bin"), corpus.raw("loads-syslog.txt") }),
    corpus.entry(&.{ "", "" }),
};

fn fuzzLoads(_: void, smith: *Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var buf: [max_input]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];

    var it = std.mem.splitScalar(u8, raw, '\n');
    while (it.next()) |line| {
        const rec = loads.parseRecord(line) orelse {
            const keys = [_][]const u8{ "user", "module", "path", "host", "time" };
            var all = true;
            for (keys) |k| {
                if (loads.field(line, k) == null) all = false;
            }
            try testing.expect(!all);
            continue;
        };
        try testing.expectEqualStrings(loads.field(line, "user").?, rec.user);
        try testing.expectEqualStrings(loads.field(line, "module").?, rec.module);
        try testing.expectEqualStrings(loads.field(line, "path").?, rec.path);
        try testing.expectEqualStrings(loads.field(line, "host").?, rec.host);
        try testing.expectEqualStrings(loads.field(line, "time").?, rec.time);
        const text = try loads.formatLoads(a, raw, rec.module);
        try testing.expect(std.unicode.utf8ValidateSlice(text));
        try testing.expect(std.mem.endsWith(u8, text, "\n"));
    }
    const none = try loads.formatLoads(a, raw, "\x00absent");
    try testing.expect(std.mem.startsWith(u8, none, "no load of "));
}

test "fuzz loads records" {
    try testing.fuzz({}, fuzzLoads, .{ .corpus = &loads_seeds });
}

fn fuzzWalker(_: void, smith: *Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var buf: [max_input]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];

    var w = json_walk.Walker.init(a, raw);
    defer w.deinit();
    const scalar = w.readScalar() catch |err| switch (err) {
        error.BadJson => return,
        error.OutOfMemory => return err,
    };
    try testing.expect(std.unicode.utf8ValidateSlice(scalar.text));

    var s = json_walk.Walker.init(a, raw);
    defer s.deinit();
    const str = s.readString() catch |err| switch (err) {
        error.BadJson => return,
        error.OutOfMemory => return err,
    };
    if (str) |r| {
        try testing.expect(std.unicode.utf8ValidateSlice(r.text));
        try testing.expectEqualStrings(r.text, scalar.text);
        const copy = try json_walk.own(a, r);
        try testing.expect(copy.ptr != r.text.ptr or copy.len == 0);
    }
}

test "fuzz JSON walker" {
    try testing.fuzz({}, fuzzWalker, .{ .corpus = &json_seeds });
}

fn fuzzHits(_: void, smith: *Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var pbuf: [256]u8 = undefined;
    const prefix = pbuf[0..smith.slice(&pbuf)];
    var buf: [max_input]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];

    const hits = used.parseHits(a, raw) catch |err| switch (err) {
        error.BadJson => return,
        error.OutOfMemory => return err,
    };
    for (hits) |h| {
        if (h.epoch) |e| try testing.expect(std.math.isFinite(e) and e >= 0);
        if (used.underPrefix(prefix, h.path)) {
            try testing.expect(used.underPrefix("/", h.path) or h.path.len == 0 or prefix.len == 0 or prefix[0] != '/' or h.path[0] == '/');
        }
        try testing.expect(used.underPrefix(h.path, h.path));
    }
}

test "fuzz used hits" {
    try testing.fuzz({}, fuzzHits, .{ .corpus = &pair_seeds });
}

fn fuzzRuns(_: void, smith: *Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var qbuf: [256]u8 = undefined;
    const exec = qbuf[0..smith.slice(&qbuf)];
    var buf: [max_input]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];

    var at: usize = 0;
    while (true) {
        const item = (runs.nextObject(raw, at) catch break) orelse break;
        try testing.expect(item.end > at and item.end <= raw.len);
        try testing.expect(item.slice.len >= 2 and item.slice[0] == '{' and item.slice[item.slice.len - 1] == '}');
        at = item.end;
    }
    try testing.expect(runs.execMatches(exec, exec));
    const text = runs.formatRuns(a, raw, exec) catch |err| switch (err) {
        error.BadJson => return,
        error.OutOfMemory => return err,
    };
    try testing.expect(std.unicode.utf8ValidateSlice(text));
}

test "fuzz runs records" {
    try testing.fuzz({}, fuzzRuns, .{ .corpus = &pair_seeds });
}

fn fuzzUtf8(_: void, smith: *Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var buf: [max_input]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];

    const multi = try utf8_text.utf8(a, raw);
    try testing.expect(std.unicode.utf8ValidateSlice(multi));
    try testing.expect(multi.len >= raw.len);
    try testing.expectEqualStrings(multi, try utf8_text.utf8(a, multi));

    var line: std.ArrayList(u8) = .empty;
    try utf8_text.appendUtf8(a, &line, raw);
    try testing.expect(std.unicode.utf8ValidateSlice(line.items));
    try testing.expect(std.mem.indexOfAny(u8, line.items, "\t\n\r") == null);
    try testing.expectEqualStrings(line.items, try std.fmt.allocPrint(a, "{f}", .{utf8_text.text(raw)}));
}

test "fuzz UTF-8 report text" {
    try testing.fuzz({}, fuzzUtf8, .{ .corpus = &json_seeds });
}
