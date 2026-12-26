//! `usage`: installed software with, or without, XALT and Lmod usage hits.
const std = @import("std");
const linux = std.os.linux;
const common = @import("zig_common");
const sys = common.sys;
const fsx = common.fsx;
const cli = common.cli;
const cli_parse = @import("cli_parse.zig");
const used = @import("used.zig");
const utf8_text = @import("utf8_text.zig");

const Allocator = std.mem.Allocator;
const tool = "eb-keep-logs";
const read_limit: usize = 64 * 1024 * 1024;
const dir_buf_len: usize = 64 * 1024;
const stat_nofollow_cached: u32 = linux.AT.SYMLINK_NOFOLLOW | linux.AT.NO_AUTOMOUNT | linux.AT.STATX_DONT_SYNC;

fn isDirEntry(dir: fsx.fd_t, e: fsx.Entry) bool {
    if (e.type == fsx.DT.DIR) return true;
    if (e.type != fsx.DT.UNKNOWN) return false;
    const st = fsx.statAtFlags(dir, e.name, stat_nofollow_cached, fsx.meta_statx_mask) catch return false;
    return st.isDir();
}

const Selection = enum {
    all,
    unused,
    active,

    fn name(self: Selection) []const u8 {
        return switch (self) {
            .all => "all",
            .unused => "unused",
            .active => "active",
        };
    }
};

const Package = struct {
    module: []const u8,
    name: []const u8,
    version: []const u8,
    hits: u64 = 0,
    last: []const u8 = "",
    last_epoch: ?f64 = null,
};

const Table = std.StringHashMapUnmanaged(Package);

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
    const runs = @import("runs.zig");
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

const PkgDir = struct {
    name: []u8,
    ino: u64,
};

fn cmpPkgDirIno(_: void, a: PkgDir, b: PkgDir) bool {
    if (a.ino == b.ino) return std.mem.lessThan(u8, a.name, b.name);
    return a.ino < b.ino;
}

fn inventory(gpa: Allocator, arena: Allocator, software: []const u8) !Table {
    const root = fsx.openDir(fsx.cwd, software, true) catch
        die("SOFTWARE {s} is not a directory", .{software});
    defer sys.close(root);
    var table: Table = .empty;
    var dir_buf: [dir_buf_len]u8 align(8) = undefined;
    var pkg_names: std.ArrayList(PkgDir) = .empty;
    defer {
        for (pkg_names.items) |p| gpa.free(p.name);
        pkg_names.deinit(gpa);
    }
    {
        var names = fsx.DirIter.initBorrowed(root, &dir_buf);
        defer names.deinit(gpa);
        while (names.next() catch |err|
            die("cannot read SOFTWARE {s}: {t}", .{ software, err })) |name_entry|
        {
            if (name_entry.name.len == 0 or name_entry.name[0] == '.') continue;
            if (!isDirEntry(root, name_entry)) continue;
            const copy = gpa.dupe(u8, name_entry.name) catch die("out of memory", .{});
            pkg_names.append(gpa, .{ .name = copy, .ino = name_entry.ino }) catch {
                gpa.free(copy);
                die("out of memory", .{});
            };
        }
    }
    std.mem.sort(PkgDir, pkg_names.items, {}, cmpPkgDirIno);
    if (pkg_names.items.len > 0) {
        try table.ensureTotalCapacity(arena, @intCast(pkg_names.items.len));
    }
    for (pkg_names.items) |pkg_dir| {
        const pkg_name = pkg_dir.name;
        const name_dir = fsx.openDir(root, pkg_name, false) catch |err| {
            warn("cannot open SOFTWARE {s}/{s}: {t}", .{ software, pkg_name, err });
            continue;
        };
        defer sys.close(name_dir);
        var versions = fsx.DirIter.initBorrowed(name_dir, &dir_buf);
        defer versions.deinit(gpa);
        while (versions.next() catch |err| {
            warn("cannot read SOFTWARE {s}/{s}: {t}", .{ software, pkg_name, err });
            break;
        }) |version_entry| {
            if (version_entry.name.len == 0 or version_entry.name[0] == '.') continue;
            if (!isDirEntry(name_dir, version_entry)) continue;
            const name = try arena.dupe(u8, pkg_name);
            const version = try arena.dupe(u8, version_entry.name);
            const module = try arena.print("{s}/{s}", .{ name, version });
            try table.put(arena, module, .{
                .module = module,
                .name = name,
                .version = version,
            });
        }
    }
    return table;
}

fn moduleFromSoftware(software: []const u8, path: []const u8) ?[]const u8 {
    if (!used.underPrefix(software, path)) return null;
    const root = std.mem.trimEnd(u8, software, "/");
    var rel = path[root.len..];
    while (rel.len > 0 and rel[0] == '/') rel = rel[1..];
    const first = std.mem.indexOfScalar(u8, rel, '/') orelse return null;
    if (first == 0) return null;
    const rest = rel[first + 1 ..];
    const second = std.mem.indexOfScalar(u8, rest, '/') orelse rest.len;
    if (second == 0) return null;
    return rel[0 .. first + 1 + second];
}

fn note(arena: Allocator, pkg: *Package, hit: used.Hit) Allocator.Error!void {
    pkg.hits += 1;
    const epoch = hit.epoch orelse return;
    if (pkg.last_epoch) |last| if (epoch <= last) return;
    pkg.last_epoch = epoch;
    if (hit.time.len > 0) {
        pkg.last = try arena.dupe(u8, hit.time);
    } else if (std.math.isFinite(epoch) and epoch >= 0) {
        if (@floor(epoch) == epoch and epoch <= 9e15) {
            pkg.last = try std.fmt.allocPrint(arena, "{d}", .{@as(u64, @intFromFloat(epoch))});
        } else {
            pkg.last = try std.fmt.allocPrint(arena, "{d}", .{epoch});
        }
    } else {
        pkg.last = "";
    }
}

const ApplyCtx = struct {
    arena: Allocator,
    table: *Table,
    software: []const u8,
    software_real: []const u8,
    modules: []const u8,
    modules_real: []const u8,
    since: ?f64,

    fn onHit(self: ApplyCtx, hit: used.Hit) Allocator.Error!void {
        if (self.since) |minimum| {
            const epoch = hit.epoch orelse return;
            if (epoch < minimum) return;
        }
        if (hit.kind == .@"module-load") {
            if (!used.underPrefix(self.modules, hit.path) and
                !used.underPrefix(self.modules_real, hit.path)) return;
            const module = hit.module orelse return;
            const pkg = self.table.getPtr(module) orelse return;
            try note(self.arena, pkg, hit);
            return;
        }
        if (moduleFromSoftware(self.software, hit.path)) |module| {
            if (self.table.getPtr(module)) |pkg| {
                try note(self.arena, pkg, hit);
                return;
            }
        }
        if (!std.mem.eql(u8, self.software, self.software_real)) {
            if (moduleFromSoftware(self.software_real, hit.path)) |module| {
                if (self.table.getPtr(module)) |pkg| try note(self.arena, pkg, hit);
            }
        }
    }
};

fn applyHits(
    arena: Allocator,
    table: *Table,
    software: []const u8,
    software_real: []const u8,
    modules: []const u8,
    modules_real: []const u8,
    since: ?f64,
    hits: []const used.Hit,
) !void {
    const ctx: ApplyCtx = .{
        .arena = arena,
        .table = table,
        .software = software,
        .software_real = software_real,
        .modules = modules,
        .modules_real = modules_real,
        .since = since,
    };
    for (hits) |hit| try ctx.onHit(hit);
}

const Row = struct {
    package: Package,
};

fn lessThan(_: void, a: Row, b: Row) bool {
    return std.mem.lessThan(u8, a.package.module, b.package.module);
}

fn selected(selection: Selection, pkg: Package) bool {
    return switch (selection) {
        .all => true,
        .unused => pkg.hits == 0,
        .active => pkg.hits > 0,
    };
}

fn rows(gpa: Allocator, table: *Table, selection: Selection) ![]Row {
    var out: std.ArrayList(Row) = .empty;
    var it = table.valueIterator();
    while (it.next()) |pkg| {
        if (selected(selection, pkg.*)) try out.append(gpa, .{ .package = pkg.* });
    }
    std.mem.sort(Row, out.items, {}, lessThan);
    return try out.toOwnedSlice(gpa);
}

fn moreHits(_: void, a: Row, b: Row) bool {
    if (a.package.hits != b.package.hits) return a.package.hits > b.package.hits;
    return lessThan({}, a, b);
}

/// At most `n` installed modules with a hit, most hits first.
/// A module with no hit stays out.
/// Equal hit counts keep the Name/Version order `rows` uses.
fn topRows(gpa: Allocator, table: *Table, n: u16) ![]Row {
    var out: std.ArrayList(Row) = .empty;
    errdefer out.deinit(gpa);
    var it = table.valueIterator();
    while (it.next()) |pkg| {
        if (pkg.hits == 0) continue;
        try out.append(gpa, .{ .package = pkg.* });
    }
    std.mem.sort(Row, out.items, {}, moreHits);
    const keep = @min(out.items.len, @as(usize, n));
    if (keep < out.items.len) out.shrinkRetainingCapacity(keep);
    return try out.toOwnedSlice(gpa);
}

fn formatText(gpa: Allocator, selected_rows: []const Row, selection: Selection) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.ensureTotalCapacity(gpa, selected_rows.len * 48);
    var num_buf: [32]u8 = undefined;
    for (selected_rows) |row| {
        const pkg = row.package;
        if (selection != .all) {
            try utf8_text.appendUtf8(gpa, &out, pkg.module);
            try out.append(gpa, '\n');
        } else if (pkg.hits == 0) {
            try out.appendSlice(gpa, "unused ");
            try utf8_text.appendUtf8(gpa, &out, pkg.module);
            try out.append(gpa, '\n');
        } else {
            try out.appendSlice(gpa, "active ");
            try utf8_text.appendUtf8(gpa, &out, pkg.module);
            try out.appendSlice(gpa, " hits=");
            const hits_str = std.fmt.bufPrint(&num_buf, "{d}", .{pkg.hits}) catch unreachable;
            try out.appendSlice(gpa, hits_str);
            try out.appendSlice(gpa, " last=");
            try utf8_text.appendUtf8(gpa, &out, pkg.last);
            try out.append(gpa, '\n');
        }
    }
    return try out.toOwnedSlice(gpa);
}

const JsonPackage = struct {
    name: []const u8,
    version: []const u8,
    module: []const u8,
    active: bool,
    hits: u64,
    last: ?[]const u8,
};

const JsonReport = struct {
    schema_version: u32 = 1,
    kind: []const u8 = "usage",
    software: []const u8,
    modules: []const u8,
    since: ?[]const u8,
    selection: []const u8,
    packages: []const JsonPackage,
};

fn formatJson(
    gpa: Allocator,
    software: []const u8,
    modules: []const u8,
    since: ?[]const u8,
    selection: Selection,
    selected_rows: []const Row,
) ![]u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var packages: std.ArrayList(JsonPackage) = .empty;
    defer packages.deinit(gpa);
    for (selected_rows) |row| {
        const pkg = row.package;
        try packages.append(gpa, .{
            .name = try utf8_text.utf8(arena, pkg.name),
            .version = try utf8_text.utf8(arena, pkg.version),
            .module = try utf8_text.utf8(arena, pkg.module),
            .active = pkg.hits > 0,
            .hits = pkg.hits,
            .last = if (pkg.last.len > 0) try utf8_text.utf8(arena, pkg.last) else null,
        });
    }
    const report: JsonReport = .{
        .software = try utf8_text.utf8(arena, software),
        .modules = try utf8_text.utf8(arena, modules),
        .since = since,
        .selection = selection.name(),
        .packages = packages.items,
    };
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try std.json.Stringify.value(report, .{}, &out.writer);
    try out.writer.writeAll("\n");
    return try out.toOwnedSlice();
}

const JsonTopReport = struct {
    schema_version: u32 = 1,
    kind: []const u8 = "usage-top",
    software: []const u8,
    modules: []const u8,
    since: ?[]const u8,
    selection: []const u8 = "top",
    top: u16,
    packages: []const JsonPackage,
};

fn formatTopJson(
    gpa: Allocator,
    software: []const u8,
    modules: []const u8,
    since: ?[]const u8,
    n: u16,
    selected_rows: []const Row,
) ![]u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var packages: std.ArrayList(JsonPackage) = .empty;
    defer packages.deinit(gpa);
    for (selected_rows) |row| {
        const pkg = row.package;
        try packages.append(gpa, .{
            .name = try utf8_text.utf8(arena, pkg.name),
            .version = try utf8_text.utf8(arena, pkg.version),
            .module = try utf8_text.utf8(arena, pkg.module),
            .active = pkg.hits > 0,
            .hits = pkg.hits,
            .last = if (pkg.last.len > 0) try utf8_text.utf8(arena, pkg.last) else null,
        });
    }
    const report: JsonTopReport = .{
        .software = try utf8_text.utf8(arena, software),
        .modules = try utf8_text.utf8(arena, modules),
        .since = since,
        .top = n,
        .packages = packages.items,
    };
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try std.json.Stringify.value(report, .{}, &out.writer);
    try out.writer.writeAll("\n");
    return try out.toOwnedSlice();
}

fn finiteEpoch(gpa: Allocator, raw: []const u8) Allocator.Error!cli_parse.ValidationResult {
    const number = std.fmt.parseFloat(f64, raw) catch return .{ .err = try gpa.dupe(u8, "epoch") };
    if (!std.math.isFinite(number) or number < 0) return .{ .err = try gpa.dupe(u8, "epoch") };
    return .ok;
}

fn parseTop(raw: []const u8) ?u16 {
    if (raw.len == 0) return null;
    var n: u32 = 0;
    for (raw) |byte| {
        if (byte < '0' or byte > '9') return null;
        const digit: u32 = byte - '0';
        if (n > 6553 or (n == 6553 and digit > 5)) return null;
        n = n * 10 + digit;
    }
    if (n < 1) return null;
    return @intCast(n);
}

fn topCount(gpa: Allocator, raw: []const u8) Allocator.Error!cli_parse.ValidationResult {
    if (parseTop(raw) == null) return .{ .err = try gpa.dupe(u8, "count") };
    return .ok;
}

const usage_cli = cli_parse.make(.{
    .prog = "usage",
    .mutex = "usage takes --unused or --active, not both",
    .options = &.{
        cli_parse.req("software"),
        cli_parse.req("modules"),
        cli_parse.checked(cli_parse.strict("since"), finiteEpoch),
        cli_parse.flag("unused"),
        cli_parse.flag("active"),
        cli_parse.checked(cli_parse.strict("top"), topCount),
        cli_parse.flag("json"),
    },
    .mutually_exclusive = &.{
        .{ .options = &.{ "unused", "active" } },
    },
    .positionals = &.{cli_parse.oneOrMore("FILE")},
    .missing = &.{
        .{ .name = "since", .msg = "--since needs an epoch" },
        .{ .name = "top", .msg = "--top needs a count from 1 to 65535" },
        .{ .name = "FILE", .msg = "usage needs a record file" },
    },
});

/// `usage --software DIR --modules DIR [--since EPOCH]
/// [--unused | --active] [--top N] [--json] FILE...`.
/// `--top N` lists at most N installed modules with a hit, most hits first.
/// `--top` with `--unused` is refused.
pub fn cmdUsage(gpa: Allocator, args: []const []const u8) u8 {
    var parsed = usage_cli.take(gpa, args);
    defer parsed.deinit(gpa);
    const software = parsed.value("software").?;
    const modules = parsed.value("modules").?;
    const since_text = parsed.value("since");
    const since: ?f64 = if (since_text) |value|
        std.fmt.parseFloat(f64, value) catch die("--since needs an epoch", .{})
    else
        null;
    const selection: Selection = if (parsed.seen("unused")) .unused else if (parsed.seen("active")) .active else .all;
    const top_n: ?u16 = if (parsed.value("top")) |raw|
        parseTop(raw) orelse die("--top needs a count from 1 to 65535", .{})
    else
        null;
    if (top_n != null and selection == .unused)
        die("usage takes --top or --unused, not both", .{});
    const json_out = parsed.seen("json");
    const files = parsed.positionals;
    if (std.mem.indexOfScalar(u8, software, '\n') != null or
        std.mem.indexOfScalar(u8, modules, '\n') != null)
        die("usage directory must not contain a newline", .{});

    const module_dir = fsx.openDir(fsx.cwd, modules, true) catch
        die("MODULES {s} is not a directory", .{modules});
    defer sys.close(module_dir);
    var modules_real_buf: [sys.path_max]u8 = undefined;
    const modules_real = fsx.realpathFd(module_dir, &modules_real_buf) catch
        die("MODULES {s} is not a directory", .{modules});
    var software_real_buf: [sys.path_max]u8 = undefined;
    const software_real = fsx.realpath(fsx.cwd, software, &software_real_buf) catch
        die("SOFTWARE {s} is not a directory", .{software});

    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var table = inventory(gpa, arena, software) catch die("out of memory", .{});
    defer table.deinit(arena);

    const apply_ctx: ApplyCtx = .{
        .arena = arena,
        .table = &table,
        .software = software,
        .software_real = software_real,
        .modules = modules,
        .modules_real = modules_real,
        .since = since,
    };
    for (files) |path| {
        const text = readLog(gpa, path) orelse return 2;
        defer gpa.free(text);
        used.visitHits(gpa, text, apply_ctx, ApplyCtx.onHit) catch |err| switch (err) {
            error.BadJson => {
                warn("usage: {s} is not XALT run JSON or Lmod usage log", .{path});
                return 2;
            },
            error.OutOfMemory => die("out of memory", .{}),
        };
    }

    const selected_rows = if (top_n) |n|
        topRows(arena, &table, n) catch die("out of memory", .{})
    else
        rows(arena, &table, selection) catch die("out of memory", .{});
    const body = if (top_n) |n|
        if (json_out)
            formatTopJson(arena, software, modules, since_text, n, selected_rows) catch die("out of memory", .{})
        else
            formatText(arena, selected_rows, if (selection == .active) .active else .all) catch die("out of memory", .{})
    else if (json_out)
        formatJson(arena, software, modules, since_text, selection, selected_rows) catch die("out of memory", .{})
    else
        formatText(arena, selected_rows, selection) catch die("out of memory", .{});
    cli.out("{s}", .{body});
    return 0;
}

test "software paths name their installed module" {
    try std.testing.expectEqualStrings(
        "GROMACS/2026.1-foss-2026a",
        moduleFromSoftware(
            "/opt/software",
            "/opt/software/GROMACS/2026.1-foss-2026a/bin/gmx",
        ).?,
    );
    try std.testing.expect(moduleFromSoftware(
        "/opt/software",
        "/opt/software-other/GROMACS/1/bin/gmx",
    ) == null);
}

test "a modules directory with a bad byte matches the Lmod records under it" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var table: Table = .empty;
    try table.put(arena, "pkg/1.0", .{ .module = "pkg/1.0", .name = "pkg", .version = "1.0" });
    const hits = try used.parseHits(arena, "user=alice module=pkg/1.0 path=/opt/mod\xffules/pkg/1.0.lua host=h1 time=5\n");
    try applyHits(arena, &table, "/opt/software", "/opt/software", "/opt/mod\xffules", "/opt/mod\xffules", null, hits);
    try std.testing.expectEqual(@as(u64, 1), table.get("pkg/1.0").?.hits);
    const selected_rows = try rows(arena, &table, .all);
    try std.testing.expectEqualStrings("active pkg/1.0 hits=1 last=5\n", try formatText(arena, selected_rows, .all));
}

test "installed names that differ only in a bad byte stay two entries, replaced where printed" {
    const gpa = std.testing.allocator;
    const base = try @import("test_tmpdir.zig").testDir(gpa, "usage-badname");
    defer gpa.free(base);
    defer fsx.deleteTree(gpa, fsx.cwd, base) catch {};

    const software = try std.fmt.allocPrint(gpa, "{s}/software", .{base});
    defer gpa.free(software);
    try common.atomic.makedirs(software);

    const software_dir = try fsx.openDir(fsx.cwd, software, false);
    defer sys.close(software_dir);
    var zb: [sys.path_max:0]u8 = undefined;
    for ([_][]const u8{ "pkg\xfe", "pkg\xff" }) |name| {
        _ = try sys.call(linux.mkdirat, .{ software_dir, (try sys.z(&zb, name)).ptr, @as(linux.mode_t, 0o755) });
        const name_dir = try fsx.openDir(software_dir, name, false);
        defer sys.close(name_dir);
        _ = try sys.call(linux.mkdirat, .{ name_dir, (try sys.z(&zb, "1.0")).ptr, @as(linux.mode_t, 0o755) });
    }

    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var table = try inventory(gpa, arena, software);
    defer table.deinit(arena);
    try std.testing.expectEqual(@as(u32, 2), table.count());
    try std.testing.expect(table.contains("pkg\xfe/1.0"));
    try std.testing.expect(table.contains("pkg\xff/1.0"));

    const hits = try used.parseHits(arena, "user=alice module=pkg\xff/1.0 path=/opt/modules/pkg/1.0.lua host=h1 time=5\n");
    try applyHits(arena, &table, software, software, "/opt/modules", "/opt/modules", null, hits);
    try std.testing.expectEqual(@as(u64, 0), table.get("pkg\xfe/1.0").?.hits);
    try std.testing.expectEqual(@as(u64, 1), table.get("pkg\xff/1.0").?.hits);

    const selected_rows = try rows(arena, &table, .all);
    const text = try formatText(arena, selected_rows, .all);
    try std.testing.expectEqualStrings("unused pkg\u{FFFD}/1.0\nactive pkg\u{FFFD}/1.0 hits=1 last=5\n", text);
    const json = try formatJson(arena, software, "/opt/modules", null, .all, selected_rows);
    try std.testing.expect(std.unicode.utf8ValidateSlice(json));
    try std.testing.expect(std.mem.indexOf(u8, json, "\"name\":\"pkg\u{FFFD}\",\"version\":\"1.0\",\"module\":\"pkg\u{FFFD}/1.0\"") != null);
}

test "topRows keeps at most n and no omitted hit outranks a kept module" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var table: Table = .empty;
    defer table.deinit(arena);
    const seed = [_]struct { module: []const u8, name: []const u8, version: []const u8, hits: u64 }{
        .{ .module = "M/1", .name = "M", .version = "1", .hits = 1 },
        .{ .module = "A/2", .name = "A", .version = "2", .hits = 4 },
        .{ .module = "A/1", .name = "A", .version = "1", .hits = 4 },
        .{ .module = "Z/1", .name = "Z", .version = "1", .hits = 0 },
        .{ .module = "B/1", .name = "B", .version = "1", .hits = 2 },
    };
    for (seed) |item| {
        try table.put(arena, item.module, .{
            .module = item.module,
            .name = item.name,
            .version = item.version,
            .hits = item.hits,
        });
    }
    const two = try topRows(arena, &table, 2);
    try std.testing.expectEqual(@as(usize, 2), two.len);
    try std.testing.expectEqualStrings("A/1", two[0].package.module);
    try std.testing.expectEqualStrings("A/2", two[1].package.module);
    var omitted_more: usize = 0;
    var zero_kept: usize = 0;
    for (seed) |item| {
        var kept = false;
        for (two) |row| {
            if (std.mem.eql(u8, row.package.module, item.module)) kept = true;
        }
        if (item.hits == 0 and kept) zero_kept += 1;
        if (kept or item.hits == 0) continue;
        for (two) |row| if (item.hits > row.package.hits) {
            omitted_more += 1;
        };
    }
    try std.testing.expectEqual(@as(usize, 0), omitted_more);
    try std.testing.expectEqual(@as(usize, 0), zero_kept);
    const all = try topRows(arena, &table, 9);
    try std.testing.expectEqual(@as(usize, 4), all.len);
    try std.testing.expectEqualStrings("A/1", all[0].package.module);
    try std.testing.expectEqualStrings("A/2", all[1].package.module);
    try std.testing.expectEqualStrings("B/1", all[2].package.module);
    try std.testing.expectEqualStrings("M/1", all[3].package.module);
    const text = try formatText(arena, all, .all);
    try std.testing.expectEqualStrings("active A/1 hits=4 last=\nactive A/2 hits=4 last=\nactive B/1 hits=2 last=\nactive M/1 hits=1 last=\n", text);
    const names = try formatText(arena, two, .active);
    try std.testing.expectEqualStrings("A/1\nA/2\n", names);
    const doc = try formatTopJson(arena, "/opt/software", "/opt/modules", null, 2, two);
    try std.testing.expect(std.mem.indexOf(u8, doc, "\"kind\":\"usage-top\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, doc, "\"selection\":\"top\",\"top\":2") != null);
}

test "parseTop takes decimal digits from 1 to 65535" {
    try std.testing.expectEqual(@as(?u16, 1), parseTop("1"));
    try std.testing.expectEqual(@as(?u16, 65535), parseTop("65535"));
    try std.testing.expectEqual(@as(?u16, 7), parseTop("0000007"));
    for ([_][]const u8{ "", "0", "65536", "99999", "+2", "-1", "1_0", "1.5", "two", " 2" }) |raw| {
        try std.testing.expectEqual(@as(?u16, null), parseTop(raw));
    }
}

const fuzz_corpus = @import("fuzz_corpus.zig");

const fuzz_usage_seeds = [_][]const u8{
    fuzz_corpus.seed("utf8-mixed.bin"),
    fuzz_corpus.entry(&.{"65535"}),
    fuzz_corpus.seed("date.txt"),
    fuzz_corpus.seed("empty.bin"),
};

fn fuzzUsage(_: void, smith: *std.testing.Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var buf: [1024]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];
    if (parseTop(raw)) |n| {
        try std.testing.expect(n >= 1);
        try std.testing.expectEqual(n, try std.fmt.parseInt(u16, raw, 10));
    }
    var v = try finiteEpoch(a, raw);
    defer v.deinit(a);
    const sample_rows = [_]Row{.{ .package = .{ .module = raw, .name = raw, .version = raw, .hits = 1, .last = raw } }};
    const body = try formatJson(a, raw, raw, null, .all, &sample_rows);
    try std.testing.expect(std.unicode.utf8ValidateSlice(body));
    const top = try formatTopJson(a, raw, raw, null, 1, &sample_rows);
    try std.testing.expect(std.unicode.utf8ValidateSlice(top));
}

test "fuzz usage inputs" {
    try std.testing.fuzz({}, fuzzUsage, .{ .corpus = &fuzz_usage_seeds });
}
