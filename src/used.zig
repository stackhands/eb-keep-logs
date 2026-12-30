//! `used`: paths under an install prefix that appear in XALT and Lmod records.
//!
//! XALT may store run records (`userT`, `libA`), link records (`resultT`,
//! `linkA`), and package records (`package_path`). Lmod's load hook writes
//! lines that `loads` already parses. This command does not record use and
//! does not open a database.
const std = @import("std");
const common = @import("zig_common");
const sys = common.sys;
const fsx = common.fsx;
const cli = common.cli;
const cli_parse = @import("cli_parse.zig");
const loads = @import("loads.zig");
const runs = @import("runs.zig");
const utf8_text = @import("utf8_text.zig");
const json_walk = @import("json_walk.zig");

const Allocator = std.mem.Allocator;
const tool = "eb-keep-logs";
const read_limit: usize = 64 * 1024 * 1024;

pub const schema_version: u32 = 1;

pub const Kind = enum {
    run,
    @"run-lib",
    link,
    pkg,
    @"module-load",

    pub fn name(self: Kind) []const u8 {
        return switch (self) {
            .run => "run",
            .@"run-lib" => "run-lib",
            .link => "link",
            .pkg => "pkg",
            .@"module-load" => "module-load",
        };
    }
};

fn die(comptime fmt: []const u8, args: anytype) noreturn {
    cli.die(tool, fmt, args);
}

fn warn(comptime fmt: []const u8, args: anytype) void {
    cli.err(tool ++ ": " ++ fmt ++ "\n", args);
}

/// `path` is under `prefix` when it equals it or is below it as a directory.
/// A trailing slash on `prefix` is removed before that comparison. `/`
/// covers every absolute path.
pub fn underPrefix(prefix: []const u8, path: []const u8) bool {
    if (std.mem.eql(u8, prefix, "/")) return path.len > 0 and path[0] == '/';
    var pre = prefix;
    if (pre.len > 1 and pre[pre.len - 1] == '/') pre = pre[0 .. pre.len - 1];
    if (std.mem.eql(u8, path, pre)) return true;
    if (path.len <= pre.len) return false;
    if (!std.mem.startsWith(u8, path, pre)) return false;
    return path[pre.len] == '/';
}

fn parseTime(text: []const u8) ?f64 {
    return std.fmt.parseFloat(f64, text) catch null;
}

fn parseEpoch(text: []const u8) ?f64 {
    const value = parseTime(text) orelse return null;
    if (!std.math.isFinite(value) or value < 0) return null;
    return value;
}

/// One path-bearing record parsed from XALT JSON or an Lmod tracking line.
/// `module` is set only for an Lmod record. A numeric JSON time has an empty
/// `time` and a populated `epoch`. The listing prints that epoch when it is
/// the newest time for the path.
pub const Hit = struct {
    kind: Kind,
    path: []const u8,
    module: ?[]const u8 = null,
    time: []const u8 = "",
    epoch: ?f64 = null,
};

const Entry = struct {
    count: u32 = 0,
    last_time: []const u8 = "",
    last_num: ?f64 = null,
};

const Key = struct {
    kind: Kind,
    path: []const u8,

    pub fn hash(self: Key) u64 {
        return std.hash.Wyhash.hash(0, self.path) ^ @as(u64, @backingInt(self.kind));
    }

    pub fn eql(self: Key, other: Key) bool {
        return self.kind == other.kind and std.mem.eql(u8, self.path, other.path);
    }
};

const Table = std.HashMap(Key, Entry, struct {
    pub fn hash(_: @This(), k: Key) u64 {
        return k.hash();
    }

    pub fn eql(_: @This(), a: Key, b: Key) bool {
        return a.eql(b);
    }
}, std.hash_map.default_max_load_percentage);

fn formatEpochAlloc(gpa: Allocator, ep: f64) Allocator.Error![]u8 {
    if (@floor(ep) == ep and ep <= 9e15) {
        return std.fmt.allocPrint(gpa, "{d}", .{@as(u64, @intFromFloat(ep))});
    }
    return std.fmt.allocPrint(gpa, "{d}", .{ep});
}

fn noteHit(gpa: Allocator, table: *Table, kind: Kind, path: []const u8, time: []const u8, epoch: ?f64) !void {
    const probe = Key{ .kind = kind, .path = path };
    const gop = try table.getOrPut(probe);
    if (!gop.found_existing) {
        const owned_path = gpa.dupe(u8, path) catch |err| {
            _ = table.remove(probe);
            return err;
        };
        gop.key_ptr.path = owned_path;
        gop.value_ptr.* = .{};
    }
    var ent = gop.value_ptr;
    ent.count += 1;
    // A numeric JSON time has no text. Compare the epoch anyway, and print
    // the number when that hit is the newest.
    const n: f64 = if (time.len > 0) (parseTime(time) orelse return) else (epoch orelse return);
    if (ent.last_num) |prev| if (n <= prev) return;
    const next = if (time.len > 0)
        try gpa.dupe(u8, time)
    else
        try formatEpochAlloc(gpa, n);
    if (ent.last_time.len > 0) gpa.free(ent.last_time);
    ent.last_time = next;
    ent.last_num = n;
}

fn appendHit(gpa: Allocator, hits: *std.ArrayList(Hit), hit: Hit) !void {
    var owned = hit;
    owned.path = try gpa.dupe(u8, hit.path);
    if (hit.module) |module| owned.module = try gpa.dupe(u8, module);
    if (hit.time.len > 0) {
        owned.time = try gpa.dupe(u8, hit.time);
    } else if (hit.epoch) |ep| {
        if (std.math.isFinite(ep) and ep >= 0) {
            owned.time = try formatEpochAlloc(gpa, ep);
        }
    }
    try hits.append(gpa, owned);
}

const Piece = struct {
    text: []const u8 = "",
    /// True when a JSON string was present, including an empty one.
    present: bool = false,
};

const When = struct {
    time: Piece = .{},
    epoch: ?f64 = null,
    saw_start: bool = false,

    fn set(self: *When, time: Piece, epoch: ?f64) void {
        self.time = time;
        self.epoch = epoch;
    }
};

/// `number_text` is set for `start_time` only: a `number_string` there keeps
/// its source text. `currentEpoch` and `build_epoch` keep that text only
/// when the value is a JSON string; a number that is not an integer or a
/// finite float still supplies the epoch.
fn takeWhen(w: *json_walk.Walker, scratch: Allocator, number_text: bool) (Allocator.Error || error{BadJson})!When {
    _ = scratch;
    var when: When = .{};
    switch (try w.peek()) {
        .string => {
            const s = try w.takeString();
            when.set(.{ .text = s.text, .present = true }, parseEpoch(s.text));
        },
        .number => {
            const n = try w.takeNumber();
            const v = std.json.Value.parseFromNumberSlice(n.text);
            switch (v) {
                .integer => |i| when.set(.{}, if (i >= 0) @floatFromInt(i) else null),
                .float => |f| when.set(.{}, if (std.math.isFinite(f) and f >= 0) f else null),
                .number_string => |s| {
                    const epoch = parseEpoch(s);
                    if (number_text) {
                        when.set(.{ .text = s, .present = true }, epoch);
                    } else {
                        when.set(.{}, epoch);
                    }
                },
                else => unreachable,
            }
        },
        else => try w.skipValue(),
    }
    return when;
}

fn noteWhen(w: *json_walk.Walker, scratch: Allocator, into: *When, start: bool, number_text: bool) (Allocator.Error || error{BadJson})!void {
    const got = try takeWhen(w, scratch, number_text);
    if (!start and into.saw_start) return;
    into.* = got;
    if (start) into.saw_start = true;
}

fn takePaths(w: *json_walk.Walker, scratch: Allocator, out: *std.ArrayList(Piece)) (Allocator.Error || error{BadJson})!void {
    switch (try w.peek()) {
        .array_begin => {
            try w.consume();
            while (true) {
                switch (try w.peek()) {
                    .array_end => {
                        try w.consume();
                        return;
                    },
                    .array_begin => {
                        try w.consume();
                        if (try w.peek() != .array_end) {
                            if (try w.peek() == .string) {
                                const s = try w.takeString();
                                try out.append(scratch, .{ .text = s.text, .present = true });
                            } else {
                                try w.skipValue();
                            }
                            while (try w.peek() != .array_end) try w.skipValue();
                        }
                        try w.consume();
                    },
                    else => try w.skipValue(),
                }
            }
        },
        else => try w.skipValue(),
    }
}

fn takeSide(w: *json_walk.Walker, scratch: Allocator, when_key: []const u8, path_key: []const u8) (Allocator.Error || error{BadJson})!struct { object: bool, when: When, path: Piece } {
    if (!try w.enterObject()) return .{ .object = false, .when = .{}, .path = .{} };
    var keys: json_walk.KeySet = .{};
    var when: When = .{};
    var path: Piece = .{};
    while (try w.nextKey(&keys)) |field| {
        const start = std.mem.eql(u8, field, when_key);
        const fallback = std.mem.eql(u8, when_key, "start_time") and std.mem.eql(u8, field, "currentEpoch");
        if (start or fallback) {
            try noteWhen(w, scratch, &when, start, std.mem.eql(u8, field, "start_time"));
        } else if (std.mem.eql(u8, field, path_key)) {
            if (try w.readString()) |s| {
                path = .{ .text = s.text, .present = true };
            }
        } else try w.skipValue();
    }
    return .{ .object = true, .when = when, .path = path };
}

/// One XALT object, backed by per-object `scratch` arena. False when the value
/// is not an object. A repeated key or any other JSON error is `error.BadJson`.
fn visitXaltObject(
    scratch: Allocator,
    slice: []const u8,
    ctx: anytype,
    comptime onHit: fn (@TypeOf(ctx), Hit) Allocator.Error!void,
) (Allocator.Error || error{BadJson})!bool {
    var w = json_walk.Walker.init(scratch, slice);
    if (!try w.enterObject()) {
        try w.finishDocument();
        return false;
    }
    var keys: json_walk.KeySet = .{};

    var pkg: Piece = .{};
    var user_object = false;
    var user_when: When = .{};
    var user_path: Piece = .{};
    var run_libs: std.ArrayList(Piece) = .empty;
    var result_object = false;
    var result_when: When = .{};
    var result_path: Piece = .{};
    var link_libs: std.ArrayList(Piece) = .empty;

    while (try w.nextKey(&keys)) |key| {
        if (std.mem.eql(u8, key, "package_path")) {
            if (try w.readString()) |s| {
                pkg = .{ .text = s.text, .present = true };
            }
        } else if (std.mem.eql(u8, key, "userT")) {
            const side = try takeSide(&w, scratch, "start_time", "exec_path");
            user_object = side.object;
            user_when = side.when;
            user_path = side.path;
        } else if (std.mem.eql(u8, key, "libA")) {
            try takePaths(&w, scratch, &run_libs);
        } else if (std.mem.eql(u8, key, "resultT")) {
            const side = try takeSide(&w, scratch, "build_epoch", "exec_path");
            result_object = side.object;
            result_when = side.when;
            result_path = side.path;
        } else if (std.mem.eql(u8, key, "linkA")) {
            try takePaths(&w, scratch, &link_libs);
        } else {
            try w.skipValue();
        }
    }
    try w.finishDocument();

    if (pkg.present) try onHit(ctx, .{ .kind = .pkg, .path = pkg.text });
    if (user_object) {
        if (user_path.present) {
            try onHit(ctx, .{
                .kind = .run,
                .path = user_path.text,
                .time = user_when.time.text,
                .epoch = user_when.epoch,
            });
        }
        for (run_libs.items) |path| {
            try onHit(ctx, .{
                .kind = .@"run-lib",
                .path = path.text,
                .time = user_when.time.text,
                .epoch = user_when.epoch,
            });
        }
    }
    if (result_object) {
        if (result_path.present) {
            try onHit(ctx, .{
                .kind = .link,
                .path = result_path.text,
                .time = result_when.time.text,
                .epoch = result_when.epoch,
            });
        }
        for (link_libs.items) |path| {
            try onHit(ctx, .{
                .kind = .link,
                .path = path.text,
                .time = result_when.time.text,
                .epoch = result_when.epoch,
            });
        }
    }
    return true;
}

/// Stream every XALT and Lmod hit in `text` to `onHit` without materializing an
/// intermediate slice. Slices in `Hit` are borrowed and valid only during `onHit`.
pub fn visitHits(
    gpa: Allocator,
    text: []const u8,
    ctx: anytype,
    comptime onHit: fn (@TypeOf(ctx), Hit) Allocator.Error!void,
) (Allocator.Error || error{BadJson})!void {
    var scratch_arena = std.heap.ArenaAllocator.init(gpa);
    defer scratch_arena.deinit();
    var at: usize = 0;
    var has_non_ws = false;
    var saw_record = false;
    while (true) {
        while (at < text.len and std.ascii.isWhitespace(text[at])) : (at += 1) {}
        if (at >= text.len) break;
        has_non_ws = true;
        if (text[at] == '{') {
            const item = (try runs.nextObject(text, at)) orelse break;
            at = item.end;
            defer _ = scratch_arena.reset(.retain_capacity);
            if (try visitXaltObject(scratch_arena.allocator(), item.slice, ctx, onHit)) saw_record = true;
            continue;
        }
        const end = std.mem.indexOfScalarPos(u8, text, at, '\n') orelse text.len;
        const line = std.mem.trimEnd(u8, text[at..end], "\r");
        if (loads.parseRecord(line)) |rec| {
            try onHit(ctx, .{
                .kind = .@"module-load",
                .path = rec.path,
                .module = rec.module,
                .time = rec.time,
                .epoch = parseEpoch(rec.time),
            });
            saw_record = true;
        }
        at = if (end < text.len) end + 1 else end;
    }
    if (has_non_ws and !saw_record) return error.BadJson;
}

/// Parse every XALT and Lmod hit in `text` once, without filtering paths.
pub fn parseHits(gpa: Allocator, text: []const u8) (Allocator.Error || error{BadJson})![]Hit {
    var hits: std.ArrayList(Hit) = .empty;
    errdefer {
        for (hits.items) |hit| {
            gpa.free(hit.path);
            if (hit.module) |m| gpa.free(m);
            if (hit.time.len > 0) gpa.free(hit.time);
        }
        hits.deinit(gpa);
    }
    const Collect = struct {
        gpa: Allocator,
        hits: *std.ArrayList(Hit),

        fn call(self: @This(), hit: Hit) Allocator.Error!void {
            try appendHit(self.gpa, self.hits, hit);
        }
    };
    try visitHits(gpa, text, Collect{ .gpa = gpa, .hits = &hits }, Collect.call);
    return try hits.toOwnedSlice(gpa);
}

pub fn scanText(gpa: Allocator, table: *Table, prefix: []const u8, text: []const u8) (Allocator.Error || error{BadJson})!void {
    const Sink = struct {
        gpa: Allocator,
        table: *Table,
        prefix: []const u8,

        fn call(self: @This(), hit: Hit) Allocator.Error!void {
            if (!underPrefix(self.prefix, hit.path)) return;
            try noteHit(self.gpa, self.table, hit.kind, hit.path, hit.time, hit.epoch);
        }
    };
    try visitHits(gpa, text, Sink{ .gpa = gpa, .table = table, .prefix = prefix }, Sink.call);
}

const Row = struct {
    kind: Kind,
    path: []const u8,
    entry: Entry,
};

fn cmpRow(context: void, a: Row, b: Row) bool {
    _ = context;
    const c = std.mem.order(u8, a.path, b.path);
    if (c != .eq) return c == .lt;
    return @backingInt(a.kind) < @backingInt(b.kind);
}

pub fn formatText(gpa: Allocator, prefix: []const u8, table: *Table) ![]u8 {
    var rows: std.ArrayList(Row) = .empty;
    defer rows.deinit(gpa);
    var it = table.iterator();
    while (it.next()) |kv| {
        try rows.append(gpa, .{ .kind = kv.key_ptr.kind, .path = kv.key_ptr.path, .entry = kv.value_ptr.* });
    }
    std.mem.sort(Row, rows.items, {}, cmpRow);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    if (rows.items.len == 0) {
        try out.appendSlice(gpa, "nothing under ");
        try utf8_text.appendUtf8(gpa, &out, prefix);
        try out.append(gpa, '\n');
        return try out.toOwnedSlice(gpa);
    }
    try out.ensureTotalCapacity(gpa, rows.items.len * 80);
    var num_buf: [32]u8 = undefined;
    for (rows.items) |row| {
        try out.appendSlice(gpa, "path=");
        try utf8_text.appendUtf8(gpa, &out, row.path);
        try out.appendSlice(gpa, " kind=");
        try out.appendSlice(gpa, row.kind.name());
        try out.appendSlice(gpa, " last=");
        try utf8_text.appendUtf8(gpa, &out, row.entry.last_time);
        try out.appendSlice(gpa, " count=");
        const count_str = std.fmt.bufPrint(&num_buf, "{d}", .{row.entry.count}) catch unreachable;
        try out.appendSlice(gpa, count_str);
        try out.append(gpa, '\n');
    }
    return try out.toOwnedSlice(gpa);
}

const JsonUse = struct {
    kind: []const u8,
    path: []const u8,
    last: []const u8,
    count: u32,
};

const JsonReport = struct {
    schema_version: u32 = schema_version,
    prefix: []const u8,
    uses: []const JsonUse,
};

pub fn formatJson(gpa: Allocator, prefix: []const u8, table: *Table) ![]u8 {
    var rows: std.ArrayList(Row) = .empty;
    defer rows.deinit(gpa);
    var it = table.iterator();
    while (it.next()) |kv| {
        try rows.append(gpa, .{ .kind = kv.key_ptr.kind, .path = kv.key_ptr.path, .entry = kv.value_ptr.* });
    }
    std.mem.sort(Row, rows.items, {}, cmpRow);
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var uses: std.ArrayList(JsonUse) = .empty;
    defer uses.deinit(gpa);
    for (rows.items) |row| {
        try uses.append(gpa, .{
            .kind = row.kind.name(),
            .path = try utf8_text.utf8(arena, row.path),
            .last = try utf8_text.utf8(arena, row.entry.last_time),
            .count = row.entry.count,
        });
    }
    const report: JsonReport = .{ .prefix = try utf8_text.utf8(arena, prefix), .uses = uses.items };
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try std.json.Stringify.value(report, .{}, &out.writer);
    try out.writer.writeAll("\n");
    return try out.toOwnedSlice();
}

fn readLog(gpa: Allocator, path: []const u8) ?[]u8 {
    const fd = fsx.openReadOnlyNoAtime(fsx.cwd, path, false) catch |err| {
        warn("cannot read {s}: {s}", .{ path, @errorName(err) });
        return null;
    };
    defer sys.close(fd);
    if (runs.rejectNonRegular(fd)) |err| {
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

const used_cli = cli_parse.make(.{
    .prog = "used",
    .options = &.{ cli_parse.req("prefix"), cli_parse.flag("json"), cli_parse.flag("require-none") },
    .positionals = &.{cli_parse.zeroOrMore("FILE")},
});

/// `used --prefix PREFIX [--json] [--require-none] FILE...`.
pub fn cmdUsed(gpa: Allocator, args: []const []const u8) u8 {
    var parsed = used_cli.take(gpa, args);
    defer parsed.deinit(gpa);
    const prefix = parsed.value("prefix").?;
    const json_out = parsed.seen("json");
    const require_none = parsed.seen("require-none");
    const files = parsed.positionals;
    if (std.mem.indexOfScalar(u8, prefix, '\n') != null) die("used needs --prefix", .{});
    if (files.len == 0) die("used needs a record file", .{});

    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();

    var table = Table.init(a);
    defer table.deinit();

    for (files) |path| {
        const text = readLog(gpa, path) orelse return 2;
        defer gpa.free(text);
        scanText(a, &table, prefix, text) catch |err| switch (err) {
            error.BadJson => {
                warn("used: {s} is not XALT run JSON", .{path});
                return 2;
            },
            error.OutOfMemory => die("out of memory", .{}),
        };
    }

    const hits = table.count();
    const body = if (json_out)
        formatJson(a, prefix, &table) catch die("out of memory", .{})
    else
        formatText(a, prefix, &table) catch die("out of memory", .{});
    cli.out("{s}", .{body});

    if (require_none and hits > 0) return 2;
    return 0;
}

test "a module-load path with a bad byte is replaced where it is printed, not leaked raw" {
    const text = "user=alice module=GROMACS/1.0 path=/opt/pkg/modules/GROMACS/\xff1.0 host=h1 time=1\n";
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var table = Table.init(a);
    defer table.deinit();
    try scanText(a, &table, "/opt/pkg", text);
    const got = try formatText(a, "/opt/pkg", &table);
    try std.testing.expectEqualStrings(
        "path=/opt/pkg/modules/GROMACS/\u{FFFD}1.0 kind=module-load last=1 count=1\n",
        got,
    );
    const json = try formatJson(a, "/opt/pkg", &table);
    try std.testing.expect(std.unicode.utf8ValidateSlice(json));
    try std.testing.expect(std.mem.indexOf(u8, json, "\"path\":\"/opt/pkg/modules/GROMACS/\u{FFFD}1.0\"") != null);
}

test "a prefix with a bad byte matches the records under it" {
    const text = "user=alice module=GROMACS/1.0 path=/opt/p\xffkg/modules/GROMACS/1.0 host=h1 time=1\n";
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var table = Table.init(a);
    defer table.deinit();
    try scanText(a, &table, "/opt/p\xffkg", text);
    try std.testing.expectEqual(@as(u32, 1), table.count());
    try std.testing.expect(table.contains(.{ .kind = .@"module-load", .path = "/opt/p\xffkg/modules/GROMACS/1.0" }));
    try std.testing.expectEqualStrings(
        "path=/opt/p\u{FFFD}kg/modules/GROMACS/1.0 kind=module-load last=1 count=1\n",
        try formatText(a, "/opt/p\xffkg", &table),
    );
}

test "two paths that differ only in a bad byte stay two uses" {
    const text =
        "user=alice module=A/1.0 path=/opt/pkg/modules/\xfe/1.0 host=h1 time=1\n" ++
        "user=bob module=A/1.0 path=/opt/pkg/modules/\xff/1.0 host=h2 time=2\n";
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var table = Table.init(a);
    defer table.deinit();
    try scanText(a, &table, "/opt/pkg", text);
    try std.testing.expectEqual(@as(u32, 2), table.count());
    try std.testing.expectEqual(@as(u32, 1), table.get(.{ .kind = .@"module-load", .path = "/opt/pkg/modules/\xfe/1.0" }).?.count);
    try std.testing.expectEqual(@as(u32, 1), table.get(.{ .kind = .@"module-load", .path = "/opt/pkg/modules/\xff/1.0" }).?.count);
}

test "userT null preserves resultT hits and non-JSON text is refused" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const hits = try parseHits(
        a,
        "{\"userT\":null,\"resultT\":{\"exec_path\":\"/opt/a/bin/x\",\"build_epoch\":\"200\"}}",
    );
    try std.testing.expectEqual(@as(usize, 1), hits.len);
    try std.testing.expectEqual(Kind.link, hits[0].kind);
    try std.testing.expectError(error.BadJson, parseHits(a, "not json or lmod\n"));
}

test "the newest numeric JSON time replaces an older textual time" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const older_text =
        \\{"userT":{"exec_path":"/opt/pkg/bin/x","start_time":"100"}}
        \\{"userT":{"exec_path":"/opt/pkg/bin/x","start_time":300}}
        \\
    ;
    var table = Table.init(a);
    defer table.deinit();
    try scanText(a, &table, "/opt/pkg", older_text);
    try std.testing.expectEqualStrings(
        "path=/opt/pkg/bin/x kind=run last=300 count=2\n",
        try formatText(a, "/opt/pkg", &table),
    );

    const newer_text =
        \\{"userT":{"exec_path":"/opt/pkg/bin/x","start_time":50}}
        \\{"userT":{"exec_path":"/opt/pkg/bin/x","start_time":"400"}}
        \\
    ;
    var later = Table.init(a);
    defer later.deinit();
    try scanText(a, &later, "/opt/pkg", newer_text);
    try std.testing.expectEqualStrings(
        "path=/opt/pkg/bin/x kind=run last=400 count=2\n",
        try formatText(a, "/opt/pkg", &later),
    );
}

test "numeric JSON start_time populates hit.time and scanText frees temporary hits" {
    const gpa = std.testing.allocator;
    const hits = try parseHits(gpa, "{\"userT\":{\"exec_path\":\"/opt/pkg/bin/x\",\"start_time\":300}}");
    defer {
        for (hits) |h| {
            gpa.free(h.path);
            if (h.module) |m| gpa.free(m);
            if (h.time.len > 0) gpa.free(h.time);
        }
        gpa.free(hits);
    }
    try std.testing.expectEqual(@as(usize, 1), hits.len);
    try std.testing.expectEqualStrings("300", hits[0].time);

    var table = Table.init(gpa);
    defer {
        var it = table.iterator();
        while (it.next()) |kv| {
            gpa.free(kv.key_ptr.path);
            if (kv.value_ptr.last_time.len > 0) gpa.free(kv.value_ptr.last_time);
        }
        table.deinit();
    }
    try scanText(gpa, &table, "/opt/pkg", "{\"userT\":{\"exec_path\":\"/opt/pkg/bin/x\",\"start_time\":300}}\n");
    try std.testing.expectEqual(@as(usize, 1), table.count());
}

const fuzz_corpus = @import("fuzz_corpus.zig");

const fuzz_used_seeds = [_][]const u8{
    fuzz_corpus.entry(&.{ "/opt/pkg", fuzz_corpus.raw("xalt-run.json") }),
    fuzz_corpus.entry(&.{ "/", fuzz_corpus.raw("xalt-link.json") }),
    fuzz_corpus.entry(&.{ "/cvmfs", fuzz_corpus.raw("loads-record.txt") }),
    fuzz_corpus.entry(&.{ fuzz_corpus.raw("utf8-mixed.bin"), fuzz_corpus.raw("xalt-controls.json") }),
    fuzz_corpus.entry(&.{ "", "" }),
};

fn fuzzScanText(_: void, smith: *std.testing.Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var pbuf: [256]u8 = undefined;
    const prefix = pbuf[0..smith.slice(&pbuf)];
    var buf: [4096]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];
    var table: Table = .init(a);
    scanText(a, &table, prefix, raw) catch |err| switch (err) {
        error.BadJson => return,
        error.OutOfMemory => return err,
    };
    var it = table.iterator();
    while (it.next()) |kv| {
        try std.testing.expect(underPrefix(prefix, kv.key_ptr.path));
        try std.testing.expect(kv.value_ptr.count >= 1);
    }
    const body = try formatJson(a, prefix, &table);
    try std.testing.expect(std.unicode.utf8ValidateSlice(body));
    const text = try formatText(a, prefix, &table);
    try std.testing.expect(std.unicode.utf8ValidateSlice(text));
}

test "fuzz used scanText" {
    try std.testing.fuzz({}, fuzzScanText, .{ .corpus = &fuzz_used_seeds });
}
