//! `pending`: what an EasyBuild dry-run or missing-modules report still builds.
//!
//! EasyBuild already resolved the dependencies. This reads the report it
//! printed. It does not run eb, and it does not resolve anything itself.
//!
//! A dry-run line is `* [ ] PATH (module: NAME)`, and `[F]` and `[R]` still
//! build. `[x]` is already installed. Input from `eb --terse` has `x PATH`
//! or `- PATH` lines. A missing-modules line is `* NAME (FILE.eb)`, or in `eb --terse`
//! output one easyconfig path per line.
const std = @import("std");
const common = @import("zig_common");
const sys = common.sys;
const fsx = common.fsx;
const cli = common.cli;
const utf8_text = @import("utf8_text.zig");
const cli_parse = @import("cli_parse.zig");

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

fn trim(line: []const u8) []const u8 {
    return std.mem.trim(u8, line, " \t\r");
}

const Mark = struct { build: bool, name: []const u8 };

const module_key_finder = common.simd.Finder.init("(module:");

/// Scan `line` once for a dry-run status bracket (`[ ]`, `[F]`, `[R]`, `[x]`).
/// Returns `null` if none present, `true` if buildable, `false` if `[x]` only.
fn scanBracketStatus(line: []const u8) ?bool {
    var seen_installed = false;
    var pos: usize = 0;
    while (common.simd.findBytePos(line, pos, '[')) |idx| {
        if (idx + 2 < line.len and line[idx + 2] == ']') {
            switch (line[idx + 1]) {
                ' ', 'F', 'R' => return true,
                'x' => seen_installed = true,
                else => {},
            }
        }
        pos = idx + 1;
    }
    return if (seen_installed) false else null;
}

fn moduleLine(line: []const u8) ?Mark {
    const key = "(module:";
    const at = module_key_finder.find(line) orelse return null;
    var name = std.mem.trim(u8, line[at + key.len ..], " \t");
    if (std.mem.endsWith(u8, name, ")")) name = name[0 .. name.len - 1];
    name = std.mem.trim(u8, name, " \t");
    if (name.len == 0) return null;
    const build = scanBracketStatus(line) orelse return null;
    return .{ .build = build, .name = name };
}

fn missingLine(line: []const u8) ?[]const u8 {
    const text = trim(line);
    if (!std.mem.startsWith(u8, text, "*")) return null;
    const rest = trim(text[1..]);
    if (module_key_finder.find(rest) != null) return null;
    const open = std.mem.indexOf(u8, rest, " (") orelse return null;
    const name = rest[0..open];
    const tail = rest[open + 2 ..];
    if (name.len == 0 or !std.mem.endsWith(u8, tail, ".eb)")) return null;
    return name;
}

fn terseLine(line: []const u8) ?Mark {
    const text = trim(line);
    if (text.len < 4 or text[1] != ' ') return null;
    const status = text[0];
    if (status != 'x' and status != '-' and status != 'F' and status != 'R') return null;
    const path = text[2..];
    if (!std.mem.endsWith(u8, path, ".eb")) return null;
    if (common.simd.findByte(path, ' ') != null) return null;
    return .{ .build = status != 'x', .name = path };
}

fn barePath(line: []const u8) ?[]const u8 {
    const text = trim(line);
    if (text.len == 0 or std.mem.startsWith(u8, text, "==")) return null;
    if (common.simd.findByte(text, ' ') != null) return null;
    if (!std.mem.endsWith(u8, text, ".eb")) return null;
    return text;
}

fn isTerseStatus(c: u8) bool {
    return c == 'x' or c == '-' or c == 'F' or c == 'R';
}

fn isTerseStart(text: []const u8) bool {
    if (text.len == 0 or !isTerseStatus(text[0])) return false;
    return text.len == 1 or text[1] == ' ';
}

fn moduleClosed(line: []const u8) bool {
    const key = "(module:";
    const at = module_key_finder.find(line) orelse return false;
    return common.simd.findBytePos(line, at + key.len, ')') != null;
}

fn hasStatus(text: []const u8) bool {
    return scanBracketStatus(text) != null;
}

/// A line that is `*` or that starts with `* `. EasyBuild's rich output
/// uses 80 columns, and `* ` takes two, so a missing-module token longer
/// than 78 bytes moves to the next line. The first line is `* `, and
/// trim() leaves `*`.
fn starLine(text: []const u8) bool {
    return std.mem.eql(u8, text, "*") or std.mem.startsWith(u8, text, "* ");
}

/// A dry-run, terse, or missing-modules record that has started and has not
/// finished. EasyBuild's rich output wraps a long line, so the module name
/// or the easyconfig path continues on the next line.
fn unfinished(line: []const u8) bool {
    const text = trim(line);
    if (std.mem.startsWith(u8, text, "* [") and hasStatus(text) and !moduleClosed(text)) return true;
    if (isTerseStart(text) and terseLine(text) == null) return true;
    if (starLine(text) and !std.mem.startsWith(u8, text, "* [") and missingLine(text) == null) return true;
    return false;
}

fn startsRecord(line: []const u8) bool {
    const text = trim(line);
    if (text.len == 0) return false;
    if (starLine(text)) return true;
    if (std.mem.startsWith(u8, text, "==")) return true;
    if (std.mem.startsWith(u8, text, "CFGS=")) return true;
    if (std.mem.startsWith(u8, text, "Dry run:")) return true;
    if (std.mem.startsWith(u8, text, "No missing modules")) return true;
    return isTerseStart(text);
}

fn chompCr(line: []const u8) []const u8 {
    return std.mem.trimEnd(u8, line, "\r");
}

fn lineAt(text: []const u8, i: usize) struct { line: []const u8, next: usize } {
    const end = common.simd.findBytePos(text, i, '\n') orelse text.len;
    return .{
        .line = chompCr(text[i..end]),
        .next = if (end < text.len) end + 1 else end,
    };
}

/// Zero-copy streaming iterator over unwrapped logical lines of a report.
/// Unwrapped lines are returned directly as slices of `text`; only wrapped
/// lines touch the single reusable `scratch` buffer.
const RecordIter = struct {
    text: []const u8,
    i: usize = 0,
    scratch: std.ArrayList(u8) = .empty,

    fn deinit(self: *RecordIter, gpa: Allocator) void {
        self.scratch.deinit(gpa);
    }

    fn reset(self: *RecordIter) void {
        self.i = 0;
        self.scratch.clearRetainingCapacity();
    }

    fn next(self: *RecordIter, gpa: Allocator) Allocator.Error!?[]const u8 {
        if (self.i >= self.text.len) return null;
        const first = lineAt(self.text, self.i);
        self.i = first.next;
        if (self.i >= self.text.len or !unfinished(first.line)) return first.line;
        const peek = lineAt(self.text, self.i);
        if (trim(peek.line).len == 0 or startsRecord(peek.line)) return first.line;
        self.scratch.clearRetainingCapacity();
        try self.scratch.appendSlice(gpa, first.line);
        try self.scratch.appendSlice(gpa, peek.line);
        self.i = peek.next;
        while (self.i < self.text.len) {
            const nxt = lineAt(self.text, self.i);
            if (trim(nxt.line).len == 0 or startsRecord(nxt.line) or !unfinished(self.scratch.items)) break;
            try self.scratch.appendSlice(gpa, nxt.line);
            self.i = nxt.next;
        }
        return self.scratch.items;
    }
};

const ReportMode = enum { module, terse, missing, bare };

const JsonEntry = struct {
    action: []const u8,
    name: []const u8,
};

const JsonReport = struct {
    schema_version: u32 = schema_version,
    kind: []const u8 = "pending",
    entries: []const JsonEntry,
};

pub fn formatJson(gpa: Allocator, items: []const JsonEntry) ![]u8 {
    const report: JsonReport = .{ .entries = items };
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try std.json.Stringify.value(report, .{}, &out.writer);
    try out.writer.writeAll("\n");
    return try out.toOwnedSlice();
}

/// Lines still to build. `nothing to build` when the report has none.
/// `error.NotAReport` when the text is neither shape.
///
/// Single-pass fast path for `.module` reports (dry-run output): streams
/// unwrapped records without copying the file and emits directly into `out`.
pub fn formatPending(gpa: Allocator, text: []const u8) (Allocator.Error || error{NotAReport})![]u8 {
    var iter: RecordIter = .{ .text = text };
    defer iter.deinit(gpa);

    var mod_out: std.ArrayList(u8) = .empty;
    defer mod_out.deinit(gpa);

    var modules: usize = 0;
    var terse: usize = 0;
    var missing: usize = 0;
    var bare: usize = 0;
    var other: usize = 0;

    while (try iter.next(gpa)) |raw| {
        const line = trim(raw);
        if (line.len == 0 or std.mem.startsWith(u8, line, "==")) continue;
        if (moduleLine(line)) |mark| {
            modules += 1;
            if (mark.build) {
                try mod_out.appendSlice(gpa, "build ");
                try utf8_text.appendUtf8(gpa, &mod_out, mark.name);
                try mod_out.append(gpa, '\n');
            }
        } else if (modules == 0) {
            if (terseLine(line) != null) {
                terse += 1;
            } else if (missingLine(line) != null) {
                missing += 1;
            } else if (barePath(line) != null) {
                bare += 1;
            } else {
                other += 1;
            }
        }
    }

    if (modules > 0) {
        if (mod_out.items.len == 0) try mod_out.appendSlice(gpa, "nothing to build\n");
        return try mod_out.toOwnedSlice(gpa);
    }

    const mode: ReportMode = if (terse > 0)
        .terse
    else if (missing > 0)
        .missing
    else if (bare > 0 and other == 0)
        .bare
    else
        return error.NotAReport;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var n: usize = 0;
    iter.reset();
    while (try iter.next(gpa)) |raw| {
        const line = trim(raw);
        switch (mode) {
            .module => unreachable,
            .terse => if (terseLine(line)) |mark| {
                if (!mark.build) continue;
                try out.appendSlice(gpa, "build ");
                try utf8_text.appendUtf8(gpa, &out, mark.name);
                try out.append(gpa, '\n');
                n += 1;
            },
            .missing => if (missingLine(line)) |name| {
                try out.appendSlice(gpa, "missing ");
                try utf8_text.appendUtf8(gpa, &out, name);
                try out.append(gpa, '\n');
                n += 1;
            },
            .bare => if (barePath(line)) |path| {
                try out.appendSlice(gpa, "missing ");
                try utf8_text.appendUtf8(gpa, &out, path);
                try out.append(gpa, '\n');
                n += 1;
            },
        }
    }
    if (n == 0) try out.appendSlice(gpa, "nothing to build\n");
    return try out.toOwnedSlice(gpa);
}

/// A copy of `s` that does not alias `RecordIter.scratch`. `utf8` returns
/// its input when the bytes are already acceptable, and the next record
/// reuses that buffer.
fn ownedUtf8(gpa: Allocator, s: []const u8) Allocator.Error![]const u8 {
    const out = try utf8_text.utf8(gpa, s);
    if (out.ptr == s.ptr) return gpa.dupe(u8, out);
    return out;
}

fn collectPendingJsonEntries(gpa: Allocator, text: []const u8) (Allocator.Error || error{NotAReport})![]JsonEntry {
    var iter: RecordIter = .{ .text = text };
    defer iter.deinit(gpa);

    var mod_entries: std.ArrayList(JsonEntry) = .empty;
    defer mod_entries.deinit(gpa);

    var modules: usize = 0;
    var terse: usize = 0;
    var missing: usize = 0;
    var bare: usize = 0;
    var other: usize = 0;

    while (try iter.next(gpa)) |raw| {
        const line = trim(raw);
        if (line.len == 0 or std.mem.startsWith(u8, line, "==")) continue;
        if (moduleLine(line)) |mark| {
            modules += 1;
            if (mark.build) {
                try mod_entries.append(gpa, .{ .action = "build", .name = try ownedUtf8(gpa, mark.name) });
            }
        } else if (modules == 0) {
            if (terseLine(line) != null) {
                terse += 1;
            } else if (missingLine(line) != null) {
                missing += 1;
            } else if (barePath(line) != null) {
                bare += 1;
            } else {
                other += 1;
            }
        }
    }

    if (modules > 0) return try mod_entries.toOwnedSlice(gpa);

    const mode: ReportMode = if (terse > 0)
        .terse
    else if (missing > 0)
        .missing
    else if (bare > 0 and other == 0)
        .bare
    else
        return error.NotAReport;

    var entries: std.ArrayList(JsonEntry) = .empty;
    errdefer entries.deinit(gpa);
    iter.reset();
    while (try iter.next(gpa)) |raw| {
        const line = trim(raw);
        switch (mode) {
            .module => unreachable,
            .terse => if (terseLine(line)) |mark| {
                if (!mark.build) continue;
                try entries.append(gpa, .{ .action = "build", .name = try ownedUtf8(gpa, mark.name) });
            },
            .missing => if (missingLine(line)) |name| {
                try entries.append(gpa, .{ .action = "missing", .name = try ownedUtf8(gpa, name) });
            },
            .bare => if (barePath(line)) |path| {
                try entries.append(gpa, .{ .action = "missing", .name = try ownedUtf8(gpa, path) });
            },
        }
    }
    return try entries.toOwnedSlice(gpa);
}

const pending_cli = cli_parse.make(.{
    .prog = "pending",
    .options = &.{cli_parse.flag("json")},
    .positionals = &.{cli_parse.one("FILE", true)},
    .missing = &.{
        .{ .name = "FILE", .msg = "pending needs a report" },
    },
});

/// `pending [--json] FILE`.
pub fn cmdPending(gpa: Allocator, args: []const []const u8) u8 {
    var parsed = pending_cli.take(gpa, args);
    defer parsed.deinit(gpa);
    const json_out = parsed.seen("json");
    const path = parsed.positional(0).?;
    const text = readLog(gpa, path) orelse return 2;
    defer gpa.free(text);
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const body = if (json_out) blk: {
        const items = collectPendingJsonEntries(arena, text) catch |err| switch (err) {
            error.NotAReport => {
                warn("pending: {s} is not a dry-run or missing-modules report", .{path});
                return 2;
            },
            error.OutOfMemory => die("out of memory", .{}),
        };
        break :blk formatJson(arena, items) catch die("out of memory", .{});
    } else blk: {
        break :blk formatPending(arena, text) catch |err| switch (err) {
            error.NotAReport => {
                warn("pending: {s} is not a dry-run or missing-modules report", .{path});
                return 2;
            },
            error.OutOfMemory => die("out of memory", .{}),
        };
    };
    cli.out("{s}", .{body});
    return 0;
}

test "a wrapped dry-run line still names the build" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    // EasyBuild's rich output wraps a long line before `(module: ...)` finishes.
    const wrapped =
        " * [ ] $CFGS/f/flex/flex-2.6.4.eb (module: flex/2.6.4)\n" ++
        " * [ ] \n" ++
        "/home/user/easybuild-easyconfigs/easybuild/easyconfigs/f/flex/flex-2.6.4-GCCcore\n" ++
        "-13.2.0.eb (module: flex/2.6.4-GCCcore-13.2.0)\n" ++
        " * [x] \n" ++
        "/home/user/easybuild-easyconfigs/easybuild/easyconfigs/z/zlib/zlib-1.2.12.eb \n" ++
        "(module: zlib/1.2.12)\n";
    const got = try formatPending(gpa, wrapped);
    try std.testing.expectEqualStrings("build flex/2.6.4\nbuild flex/2.6.4-GCCcore-13.2.0\n", got);

    const terse =
        "- \n" ++
        "/home/user/easybuild-easyconfigs/easybuild/easyconfigs/f/flex/flex-2.6.4-GCCcore\n" ++
        "-13.2.0.eb\n" ++
        "x /git/easyconfigs/m/M4/M4-1.4.19.eb\n";
    const terse_got = try formatPending(gpa, terse);
    try std.testing.expectEqualStrings(
        "build /home/user/easybuild-easyconfigs/easybuild/easyconfigs/f/flex/flex-2.6.4-GCCcore-13.2.0.eb\n",
        terse_got,
    );

    const hier =
        " * [ ] \n" ++
        "/home/user/easybuild-easyconfigs/easybuild/easyconfigs/o/OpenMPI/OpenMPI-5.0.3-G\n" ++
        "CC-13.3.0.eb (module: Compiler/GCC/13.3.0/OpenMPI/5.0.3 | \n" ++
        "VeryLongHierarchicalName/5.0.3-extra)\n";
    const hier_got = try formatPending(gpa, hier);
    try std.testing.expectEqualStrings(
        "build Compiler/GCC/13.3.0/OpenMPI/5.0.3 | VeryLongHierarchicalName/5.0.3-extra\n",
        hier_got,
    );

    const missing =
        "* VeryLongModuleName/1.2.3-foss-2023a-Python-3.11.3 \n" ++
        "(VeryLongModuleName-1.2.3-foss-2023a-Python-3.11.3.eb)\n";
    const missing_got = try formatPending(gpa, missing);
    try std.testing.expectEqualStrings(
        "missing VeryLongModuleName/1.2.3-foss-2023a-Python-3.11.3\n",
        missing_got,
    );
}

test "wrapped dry-run names outlive the scratch buffer" {
    const gpa = std.testing.allocator;
    const text =
        " * [ ] \n" ++
        "/ec/a.eb (module: alpha/1.0)\n" ++
        " * [ ] \n" ++
        "/ec/b.eb (module: beta/2.0)\n";
    const items = try collectPendingJsonEntries(gpa, text);
    defer {
        for (items) |item| gpa.free(item.name);
        gpa.free(items);
    }
    try std.testing.expectEqual(@as(usize, 2), items.len);
    try std.testing.expectEqualStrings("alpha/1.0", items[0].name);
    try std.testing.expectEqualStrings("beta/2.0", items[1].name);
}

test "a module name with a bad byte is replaced, not leaked raw" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const text = " * [ ] $CFGS/f/flex/flex-2.6.4.eb (module: fl\xffex/2.6.4)\n";
    const got = try formatPending(arena.allocator(), text);
    try std.testing.expectEqualStrings("build fl\u{FFFD}ex/2.6.4\n", got);
    try std.testing.expect(std.unicode.utf8ValidateSlice(got));
}

test "a missing module wrapped after a bare star is listed" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    // Width 80. `* ` is two columns, so a token longer than 78 bytes does
    // not fit and the first line is `* `.
    const token = "Mod/1.2.3-GCCcore-13.2.0-Python-3.11.3-abcdefghijklmnopqrstuvwxyz0123456789EXTRA";
    const other = "Mod/1.2.3-GCCcore-13.2.0-Python-3.11.3-abcdefghijklmnopqrstuvwxyz0123456789OTHER";
    try std.testing.expect(token.len > 78);
    try std.testing.expect(other.len > 78);
    const wrapped = "* \n" ++ token ++ " (" ++ token ++ ".eb)\n" ++
        "* \n" ++ other ++ " (" ++ other ++ ".eb)\n";
    const got = try formatPending(gpa, wrapped);
    try std.testing.expectEqualStrings("missing " ++ token ++ "\nmissing " ++ other ++ "\n", got);

    // The next `* ` is its own record, so an open line above it stays apart.
    const bounded = "* still-open\n" ++ "* \n" ++ token ++ " (" ++ token ++ ".eb)\n";
    const bounded_got = try formatPending(gpa, bounded);
    try std.testing.expectEqualStrings("missing " ++ token ++ "\n", bounded_got);
}

const fuzz_corpus = @import("fuzz_corpus.zig");

const fuzz_pending_seeds = [_][]const u8{
    fuzz_corpus.seed("pending-dryrun.txt"),
    fuzz_corpus.seed("utf8-mixed.bin"),
    fuzz_corpus.seed("empty.bin"),
};

fn fuzzPendingJson(_: void, smith: *std.testing.Smith) anyerror!void {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var buf: [4096]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];
    const items = collectPendingJsonEntries(a, raw) catch |err| switch (err) {
        error.NotAReport => return,
        error.OutOfMemory => return err,
    };
    const body = try formatJson(a, items);
    try std.testing.expect(std.unicode.utf8ValidateSlice(body));
    const parsed = try std.json.parseFromSliceLeaky(std.json.Value, a, body, .{});
    try std.testing.expectEqual(items.len, parsed.object.get("entries").?.array.items.len);
}

test "fuzz pending JSON" {
    try std.testing.fuzz({}, fuzzPendingJson, .{ .corpus = &fuzz_pending_seeds });
}
