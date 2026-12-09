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

fn noteHit(gpa: Allocator, table: *Table, kind: Kind, path: []const u8, time: []const u8, epoch: ?f64) !void {
    const owned_path = try gpa.dupe(u8, path);
    const key = Key{ .kind = kind, .path = owned_path };
    const gop = try table.getOrPut(key);
    if (gop.found_existing) gpa.free(owned_path);
    var ent = gop.value_ptr;
    if (!gop.found_existing) ent.* = .{};
    ent.count += 1;
    // A numeric JSON time has no text. Compare the epoch anyway, and print
    // the number when that hit is the newest.
    const n: f64 = if (time.len > 0) (parseTime(time) orelse return) else (epoch orelse return);
    if (ent.last_num) |prev| if (n <= prev) return;
    ent.last_num = n;
    ent.last_time = if (time.len > 0)
        try gpa.dupe(u8, time)
    else
        try std.fmt.allocPrint(gpa, "{d}", .{n});
}

fn pathFromPair(pair: std.json.Value) ?[]const u8 {
    return switch (pair) {
        .array => |arr| if (arr.items.len > 0) switch (arr.items[0]) {
            .string => |s| s,
            else => null,
        } else null,
        else => null,
    };
}

fn stringField(obj: std.json.ObjectMap, name: []const u8) ?[]const u8 {
    const v = obj.getPtr(name) orelse return null;
    return switch (v.*) {
        .string => |s| s,
        else => null,
    };
}

fn timeFromUserT(user_t: std.json.ObjectMap) []const u8 {
    if (user_t.getPtr("start_time")) |when| return switch (when.*) {
        .string => |s| s,
        .number_string => |s| s,
        .float, .integer => "",
        else => "",
    };
    if (user_t.getPtr("currentEpoch")) |when| return switch (when.*) {
        .string => |s| s,
        else => "",
    };
    return "";
}

fn timeFromResultT(result_t: std.json.ObjectMap) []const u8 {
    if (stringField(result_t, "build_epoch")) |s| return s;
    return "";
}

fn epochFromValue(value: std.json.Value) ?f64 {
    return switch (value) {
        .string, .number_string => |s| parseEpoch(s),
        .integer => |n| if (n >= 0) @floatFromInt(n) else null,
        .float => |n| if (std.math.isFinite(n) and n >= 0) n else null,
        else => null,
    };
}

fn epochFromUserT(user_t: std.json.ObjectMap) ?f64 {
    if (user_t.getPtr("start_time")) |when| return epochFromValue(when.*);
    if (user_t.getPtr("currentEpoch")) |when| return epochFromValue(when.*);
    return null;
}

fn epochFromResultT(result_t: std.json.ObjectMap) ?f64 {
    if (result_t.getPtr("build_epoch")) |when| return epochFromValue(when.*);
    return null;
}

fn appendHit(gpa: Allocator, hits: *std.ArrayList(Hit), hit: Hit) !void {
    var owned = hit;
    owned.path = try gpa.dupe(u8, hit.path);
    if (hit.module) |module| owned.module = try gpa.dupe(u8, module);
    if (hit.time.len > 0) {
        owned.time = try gpa.dupe(u8, hit.time);
    } else if (hit.epoch) |ep| {
        if (std.math.isFinite(ep) and ep >= 0) {
            if (@floor(ep) == ep and ep <= 9e15) {
                owned.time = try std.fmt.allocPrint(gpa, "{d}", .{@as(u64, @intFromFloat(ep))});
            } else {
                owned.time = try std.fmt.allocPrint(gpa, "{d}", .{ep});
            }
        }
    }
    try hits.append(gpa, owned);
}

fn walkLibArray(gpa: Allocator, hits: *std.ArrayList(Hit), arr: std.json.Array, kind: Kind, time: []const u8, epoch: ?f64) !void {
    for (arr.items) |item| {
        const path = pathFromPair(item) orelse continue;
        try appendHit(gpa, hits, .{ .kind = kind, .path = path, .time = time, .epoch = epoch });
    }
}

fn processObject(gpa: Allocator, hits: *std.ArrayList(Hit), root: std.json.ObjectMap) !void {
    if (stringField(root, "package_path")) |path| {
        try appendHit(gpa, hits, .{ .kind = .pkg, .path = path });
    }

    const user_t = root.getPtr("userT");
    const result_t = root.getPtr("resultT");

    if (user_t) |ut_val| {
        switch (ut_val.*) {
            .object => |user_t_obj| {
                const time = timeFromUserT(user_t_obj);
                const epoch = epochFromUserT(user_t_obj);
                if (stringField(user_t_obj, "exec_path")) |path| {
                    try appendHit(gpa, hits, .{ .kind = .run, .path = path, .time = time, .epoch = epoch });
                }
                if (root.getPtr("libA")) |lib_a| {
                    if (lib_a.* == .array) {
                        try walkLibArray(gpa, hits, lib_a.array, .@"run-lib", time, epoch);
                    }
                }
            },
            else => {},
        }
    }

    if (result_t) |rt_val| {
        switch (rt_val.*) {
            .object => |result_t_obj| {
                const time = timeFromResultT(result_t_obj);
                const epoch = epochFromResultT(result_t_obj);
                if (stringField(result_t_obj, "exec_path")) |path| {
                    try appendHit(gpa, hits, .{ .kind = .link, .path = path, .time = time, .epoch = epoch });
                }
                if (root.getPtr("linkA")) |link_a| {
                    if (link_a.* == .array) {
                        try walkLibArray(gpa, hits, link_a.array, .link, time, epoch);
                    }
                }
            },
            else => {},
        }
    }
}

fn processLmodLine(gpa: Allocator, hits: *std.ArrayList(Hit), line: []const u8) !bool {
    const rec = loads.parseRecord(line) orelse return false;
    try appendHit(gpa, hits, .{
        .kind = .@"module-load",
        .path = rec.path,
        .module = rec.module,
        .time = rec.time,
        .epoch = parseEpoch(rec.time),
    });
    return true;
}

/// Parse every XALT and Lmod hit in `text` once, without filtering paths.
pub fn parseHits(gpa: Allocator, text: []const u8) (Allocator.Error || error{BadJson})![]Hit {
    var hits: std.ArrayList(Hit) = .empty;
    errdefer hits.deinit(gpa);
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
            const parsed = std.json.parseFromSlice(std.json.Value, gpa, item.slice, .{}) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return error.BadJson,
            };
            defer parsed.deinit();
            const root = switch (parsed.value) {
                .object => |obj| obj,
                else => continue,
            };
            saw_record = true;
            try processObject(gpa, &hits, root);
            continue;
        }
        const end = std.mem.indexOfScalarPos(u8, text, at, '\n') orelse text.len;
        const line = std.mem.trimEnd(u8, text[at..end], "\r");
        if (try processLmodLine(gpa, &hits, line)) saw_record = true;
        at = if (end < text.len) end + 1 else end;
    }
    if (has_non_ws and !saw_record) return error.BadJson;
    return try hits.toOwnedSlice(gpa);
}

pub fn scanText(gpa: Allocator, table: *Table, prefix: []const u8, text: []const u8) (Allocator.Error || error{BadJson})!void {
    const hits = try parseHits(gpa, text);
    defer {
        for (hits) |hit| {
            gpa.free(hit.path);
            if (hit.module) |m| gpa.free(m);
            if (hit.time.len > 0) gpa.free(hit.time);
        }
        gpa.free(hits);
    }
    for (hits) |hit| {
        if (!underPrefix(prefix, hit.path)) continue;
        try noteHit(gpa, table, hit.kind, hit.path, hit.time, hit.epoch);
    }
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
        try out.print(gpa, "nothing under {f}\n", .{utf8_text.text(prefix)});
        return try out.toOwnedSlice(gpa);
    }
    for (rows.items) |row| {
        try out.print(gpa, "path={f} kind={s} last={f} count={d}\n", .{
            utf8_text.text(row.path),
            row.kind.name(),
            utf8_text.text(row.entry.last_time),
            row.entry.count,
        });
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
    const opened = fsx.openRegular(fsx.cwd, path, false) catch |err| {
        warn("cannot read {s}: {s}", .{ path, @errorName(err) });
        return null;
    };
    defer sys.close(opened.fd);
    return fsx.readAll(gpa, opened.fd, read_limit) catch |err| {
        warn("cannot read {s}: {s}", .{ path, @errorName(err) });
        return null;
    };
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
