//! `runs`: who ran an executable, from XALT run records.
//!
//! A run record is one JSON object. `userT` holds `user`, `exec_path`, and
//! when XALT wrote them `syshost` and `start_time`. A link record has
//! `resultT` and no `userT`; it is not a run. The file may hold several
//! objects, one after another. This does not record runs and does not open
//! a database.
const std = @import("std");
const common = @import("zig_common");
const sys = common.sys;
const fsx = common.fsx;
const cli = common.cli;
const utf8_text = @import("utf8_text.zig");
const cli_parse = @import("cli_parse.zig");
const json_walk = @import("json_walk.zig");

const Allocator = std.mem.Allocator;
const tool = "eb-keep-logs";
/// The `schema_version` of what `--json` prints.
pub const schema_version: u32 = 1;
const read_limit: usize = 64 * 1024 * 1024;

fn die(comptime fmt: []const u8, args: anytype) noreturn {
    cli.die(tool, fmt, args);
}

fn warn(comptime fmt: []const u8, args: anytype) void {
    cli.err(tool ++ ": " ++ fmt ++ "\n", args);
}

fn readLog(gpa: Allocator, path: []const u8) ?[]u8 {
    const fd = fsx.openReadOnlyNoAtime(fsx.cwd, path, false) catch |err| {
        warn("cannot read {s}: {s}", .{ path, @errorName(err) });
        return null;
    };
    defer sys.close(fd);
    if (rejectNonRegular(fd)) |err| {
        warn("cannot read {s}: {s}", .{ path, @errorName(err) });
        return null;
    }
    const text = fsx.readAll(gpa, fd, read_limit) catch |err| {
        warn("cannot read {s}: {s}", .{ path, @errorName(err) });
        return null;
    };
    fsx.adviseDontNeed(fd);
    return text;
}

pub fn rejectNonRegular(fd: fsx.fd_t) ?fsx.Error {
    const st = fsx.fstat(fd) catch |err| return err;
    if (st.isReg()) return null;
    if (st.isLink()) return error.SymLink;
    if (st.isDir()) return error.IsDir;
    return error.NotRegularFile;
}

/// `query` is the whole `exec_path`, or only its last component.
pub fn execMatches(path: []const u8, query: []const u8) bool {
    if (std.mem.eql(u8, path, query)) return true;
    const slash = std.mem.lastIndexOfScalar(u8, path, '/') orelse return false;
    return std.mem.eql(u8, path[slash + 1 ..], query);
}

pub const Object = struct { slice: []const u8, end: usize };

/// The next concatenated JSON object in `text`.
pub fn nextObject(text: []const u8, start: usize) error{BadJson}!?Object {
    var i = start;
    while (i < text.len and std.ascii.isWhitespace(text[i])) : (i += 1) {}
    if (i >= text.len) return null;
    if (text[i] != '{') return error.BadJson;
    var depth: usize = 0;
    var in_string = false;
    var escape = false;
    const begin = i;
    while (i < text.len) : (i += 1) {
        const c = text[i];
        if (in_string) {
            if (escape) {
                escape = false;
                continue;
            }
            if (c == '\\') {
                escape = true;
                continue;
            }
            if (c == '"') in_string = false;
            continue;
        }
        if (c == '"') {
            in_string = true;
            continue;
        }
        if (c == '{') depth += 1;
        if (c == '}') {
            depth -= 1;
            if (depth == 0) return .{ .slice = text[begin .. i + 1], .end = i + 1 };
        }
    }
    return error.BadJson;
}

const JsonRun = struct {
    user: []const u8,
    host: []const u8,
    time: []const u8,
    path: []const u8,
};

const JsonReport = struct {
    schema_version: u32 = schema_version,
    kind: []const u8 = "runs",
    exec: []const u8,
    runs: []const JsonRun,
};

fn collectRuns(gpa: Allocator, text: []const u8, exec: []const u8) (Allocator.Error || error{BadJson})![]JsonRun {
    var runs: std.ArrayList(JsonRun) = .empty;
    errdefer runs.deinit(gpa);
    var scratch_arena = std.heap.ArenaAllocator.init(gpa);
    defer scratch_arena.deinit();
    var at: usize = 0;
    while (try nextObject(text, at)) |item| {
        at = item.end;
        defer _ = scratch_arena.reset(.retain_capacity);
        if (try scanOne(scratch_arena.allocator(), item.slice, exec)) |row| {
            try runs.append(gpa, .{
                .user = try gpa.dupe(u8, row.user),
                .host = try gpa.dupe(u8, row.host),
                .time = try gpa.dupe(u8, row.time),
                .path = try gpa.dupe(u8, row.path),
            });
        }
    }
    return try runs.toOwnedSlice(gpa);
}

/// One XALT object. A missing or non-object `userT`, or a `user` / `exec_path`
/// that is not a string, is skipped. Anything that is not JSON, including a
/// repeated object key, is `error.BadJson`. Returned slices borrow either
/// `slice` directly (unescaped JSON) or `scratch`.
fn scanOne(scratch: Allocator, slice: []const u8, exec: []const u8) (Allocator.Error || error{BadJson})!?JsonRun {
    var w = json_walk.Walker.init(scratch, slice);
    defer w.deinit();
    if (!try w.enterObject()) {
        try w.finishDocument();
        return null;
    }
    var keys: json_walk.KeySet = .{};
    defer keys.deinit(scratch);

    var user: ?json_walk.Ref = null;
    var path: ?json_walk.Ref = null;
    var host: ?json_walk.Ref = null;
    var time: ?json_walk.Ref = null;
    var user_t_object = false;

    while (try w.nextKey(&keys)) |key| {
        if (std.mem.eql(u8, key, "userT")) {
            if (!try w.enterObject()) continue;
            user_t_object = true;
            var inner: json_walk.KeySet = .{};
            defer inner.deinit(scratch);
            while (try w.nextKey(&inner)) |field| {
                if (std.mem.eql(u8, field, "user")) {
                    if (try w.readString()) |s| user = s;
                } else if (std.mem.eql(u8, field, "exec_path")) {
                    if (try w.readString()) |s| path = s;
                } else if (std.mem.eql(u8, field, "syshost")) {
                    if (try w.readString()) |s| host = s;
                } else if (std.mem.eql(u8, field, "start_time")) {
                    time = try w.readScalar();
                } else {
                    try w.skipValue();
                }
            }
        } else {
            try w.skipValue();
        }
    }
    try w.finishDocument();
    if (!user_t_object) return null;
    const user_s = (user orelse return null).text;
    const path_s = (path orelse return null).text;
    if (!execMatches(path_s, exec)) return null;
    return .{
        .user = user_s,
        .host = if (host) |h| h.text else "",
        .time = if (time) |t| t.text else "",
        .path = path_s,
    };
}

/// The runs report as one line of JSON. `exec` and every field of `items`
/// go through `utf8_text.utf8`, so a DEL, a C1 control, a line separator or
/// a bidi override is U+FFFD and every field stays a JSON string.
pub fn formatJson(gpa: Allocator, exec: []const u8, items: []const JsonRun) ![]u8 {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const clean = try a.alloc(JsonRun, items.len);
    for (items, clean) |item, *out| out.* = .{
        .user = try utf8_text.utf8(a, item.user),
        .host = try utf8_text.utf8(a, item.host),
        .time = try utf8_text.utf8(a, item.time),
        .path = try utf8_text.utf8(a, item.path),
    };
    const report: JsonReport = .{ .exec = try utf8_text.utf8(a, exec), .runs = clean };
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try std.json.Stringify.value(report, .{}, &out.writer);
    try out.writer.writeAll("\n");
    return try out.toOwnedSlice();
}

/// The runs of `exec` in `text`, one line each, in file order. No run is
/// the line `no run of PATH`.
pub fn formatRuns(gpa: Allocator, text: []const u8, exec: []const u8) (Allocator.Error || error{BadJson})![]u8 {
    var scratch_arena = std.heap.ArenaAllocator.init(gpa);
    defer scratch_arena.deinit();
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var count: usize = 0;
    var at: usize = 0;
    while (try nextObject(text, at)) |item| {
        at = item.end;
        defer _ = scratch_arena.reset(.retain_capacity);
        const row = (try scanOne(scratch_arena.allocator(), item.slice, exec)) orelse continue;
        try out.appendSlice(gpa, "user=");
        try utf8_text.appendUtf8(gpa, &out, row.user);
        try out.appendSlice(gpa, " host=");
        try utf8_text.appendUtf8(gpa, &out, row.host);
        try out.appendSlice(gpa, " time=");
        try utf8_text.appendUtf8(gpa, &out, row.time);
        try out.appendSlice(gpa, " path=");
        try utf8_text.appendUtf8(gpa, &out, row.path);
        try out.append(gpa, '\n');
        count += 1;
    }
    if (count == 0) try out.print(gpa, "no run of {f}\n", .{utf8_text.text(exec)});
    return try out.toOwnedSlice(gpa);
}

const runs_cli = cli_parse.make(.{
    .prog = "runs",
    .options = &.{ cli_parse.req("exec"), cli_parse.flag("json") },
    .positionals = &.{cli_parse.one("FILE", true)},
    .missing = &.{
        .{ .name = "FILE", .msg = "runs needs a record file" },
    },
});

/// `runs --exec PATH [--json] FILE`.
pub fn cmdRuns(gpa: Allocator, args: []const []const u8) u8 {
    var parsed = runs_cli.take(gpa, args);
    defer parsed.deinit(gpa);
    const exec = parsed.value("exec").?;
    const json_out = parsed.seen("json");
    const path = parsed.positional(0).?;
    const text = readLog(gpa, path) orelse return 2;
    defer gpa.free(text);
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const scan = arena.allocator();
    const body = if (json_out) blk: {
        const items = collectRuns(scan, text, exec) catch |err| switch (err) {
            error.BadJson => {
                warn("runs: {s} is not XALT run JSON", .{path});
                return 2;
            },
            error.OutOfMemory => die("out of memory", .{}),
        };
        const exec_text = utf8_text.utf8(scan, exec) catch die("out of memory", .{});
        break :blk formatJson(gpa, exec_text, items) catch die("out of memory", .{});
    } else blk: {
        break :blk formatRuns(gpa, text, exec) catch |err| switch (err) {
            error.BadJson => {
                warn("runs: {s} is not XALT run JSON", .{path});
                return 2;
            },
            error.OutOfMemory => die("out of memory", .{}),
        };
    };
    defer gpa.free(body);
    cli.out("{s}", .{body});
    return 0;
}

test "formatRuns keeps one line when a field contains a break or a control" {
    const gpa = std.testing.allocator;
    const text =
        \\{"userT":{"user":"a\nb","exec_path":"/bin/x","start_time":"1","syshost":"h\u001b"}}
    ;
    const got = try formatRuns(gpa, text, "x");
    defer gpa.free(got);
    try std.testing.expectEqualStrings("user=a\u{FFFD}b host=h\u{FFFD} time=1 path=/bin/x\n", got);
    const none = try formatRuns(gpa, "{}", "ok\nuser=root");
    defer gpa.free(none);
    try std.testing.expectEqualStrings("no run of ok\u{FFFD}user=root\n", none);
}

test "formatJson replaces a DEL, a C1 control and a bidi override in a run" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const text =
        \\{"userT":{"user":"a\u007fb","exec_path":"/bin/x\u202e","syshost":"h\u0085","start_time":"1"}}
    ;
    const items = try collectRuns(a, text, "x\u{202E}");
    const got = try formatJson(a, "x", items);
    try std.testing.expectEqualStrings(
        "{\"schema_version\":1,\"kind\":\"runs\",\"exec\":\"x\",\"runs\":[{\"user\":\"a\u{FFFD}b\",\"host\":\"h\u{FFFD}\",\"time\":\"1\",\"path\":\"/bin/x\u{FFFD}\"}]}\n",
        got,
    );
    const raw = try formatJson(a, "x\xff", &.{.{ .user = "u\xff", .host = "", .time = "", .path = "p" }});
    try std.testing.expect(std.unicode.utf8ValidateSlice(raw));
    try std.testing.expect(std.mem.indexOf(u8, raw, "\"exec\":\"x\u{FFFD}\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, raw, "\"user\":\"u\u{FFFD}\"") != null);
}

const fuzz_corpus = @import("fuzz_corpus.zig");

const fuzz_runs_seeds = [_][]const u8{
    fuzz_corpus.entry(&.{ "run", fuzz_corpus.raw("xalt-run.json") }),
    fuzz_corpus.entry(&.{ "x\u{202E}", fuzz_corpus.raw("xalt-controls.json") }),
    fuzz_corpus.entry(&.{ "/opt/pkg/bin/x", fuzz_corpus.raw("xalt-pkg.json") }),
    fuzz_corpus.entry(&.{ "", "" }),
};

fn fuzzRunsJson(_: void, smith: *std.testing.Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var qbuf: [256]u8 = undefined;
    const exec = qbuf[0..smith.slice(&qbuf)];
    var buf: [4096]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];
    const items = collectRuns(a, raw, exec) catch |err| switch (err) {
        error.BadJson => return,
        error.OutOfMemory => return err,
    };
    const body = try formatJson(a, exec, items);
    try std.testing.expect(std.unicode.utf8ValidateSlice(body));
    const parsed = try std.json.parseFromSliceLeaky(std.json.Value, a, body, .{});
    try std.testing.expect(parsed.object.get("exec").? == .string);
    for (parsed.object.get("runs").?.array.items) |row| {
        for ([_][]const u8{ "user", "host", "time", "path" }) |k| {
            const v = row.object.get(k).?;
            try std.testing.expect(v == .string);
            try std.testing.expectEqualStrings(v.string, try utf8_text.utf8(a, v.string));
        }
    }
}

test "fuzz runs JSON" {
    try std.testing.fuzz({}, fuzzRunsJson, .{ .corpus = &fuzz_runs_seeds });
}
