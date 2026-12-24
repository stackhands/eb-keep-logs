//! Scratch directories, command runs and comparisons for the Zig command-line tests.
//! A shell command substitution drops every trailing newline, and these comparisons do too.

const std = @import("std");
const linux = std.os.linux;
const build_options = @import("build_options");

pub const io = std.testing.io;
pub const Value = std.json.Value;

pub const Run = struct {
    code: u8,
    stdout: []u8,
    stderr: []u8,
};

pub const Options = struct {
    cwd: ?[]const u8 = null,
    env: []const [2][]const u8 = &.{},
    unset: []const []const u8 = &.{},
};

pub const Fixture = struct {
    arena_ptr: *std.heap.ArenaAllocator,
    a: std.mem.Allocator,
    work: []u8,
    repo: []u8,
    tool: []u8,
    stack: []u8,
    env: std.process.Environ.Map,

    pub fn init(name: []const u8) !Fixture {
        const gpa = std.testing.allocator;
        const arena_ptr = try gpa.create(std.heap.ArenaAllocator);
        errdefer gpa.destroy(arena_ptr);
        arena_ptr.* = .init(gpa);
        errdefer arena_ptr.deinit();
        const a = arena_ptr.allocator();

        var env = try std.testing.environ.createMap(a);
        _ = env.swapRemove("EB_KEEP_LOGS_NOW");
        _ = env.swapRemove("EB_PIPELINE_LOG_DIR");

        const base = env.get("TMPDIR") orelse "/tmp";
        const parent = if (base.len == 0) "/tmp" else base;
        var stamp: [8]u8 = undefined;
        const got = linux.getrandom(&stamp, stamp.len, 0);
        if (linux.errno(got) != .SUCCESS or got != stamp.len) return error.Random;
        const hex = std.fmt.bytesToHex(stamp, .lower);
        const made = try std.fmt.allocPrint(a, "{s}/eb-keep-logs-{s}-{d}-{s}", .{ parent, name, linux.getpid(), &hex });
        try std.Io.Dir.cwd().createDirPath(io, made);
        errdefer std.Io.Dir.cwd().deleteTree(io, made) catch {};

        return .{
            .arena_ptr = arena_ptr,
            .a = a,
            .work = try absolute(a, made),
            .repo = try absolute(a, build_options.repo_root),
            .tool = try absolute(a, build_options.tool_bin),
            .stack = try absolute(a, build_options.eb_stack_double),
            .env = env,
        };
    }

    pub fn deinit(self: *Fixture) void {
        restoreModes(self.a, self.work) catch {};
        std.Io.Dir.cwd().deleteTree(io, self.work) catch {};
        const gpa = self.arena_ptr.child_allocator;
        self.arena_ptr.deinit();
        gpa.destroy(self.arena_ptr);
    }

    pub fn path(self: *Fixture, rel: []const u8) ![]u8 {
        return std.fmt.allocPrint(self.a, "{s}/{s}", .{ self.work, rel });
    }

    pub fn repoPath(self: *Fixture, rel: []const u8) ![]u8 {
        return std.fmt.allocPrint(self.a, "{s}/{s}", .{ self.repo, rel });
    }

    pub fn fmt(self: *Fixture, comptime format: []const u8, args: anytype) ![]u8 {
        return std.fmt.allocPrint(self.a, format, args);
    }

    pub fn mkdir(self: *Fixture, rel: []const u8) ![]u8 {
        const p = try self.path(rel);
        try std.Io.Dir.cwd().createDirPath(io, p);
        return p;
    }

    pub fn write(self: *Fixture, rel: []const u8, data: []const u8) ![]u8 {
        const p = try self.path(rel);
        if (std.fs.path.dirname(p)) |dir| try std.Io.Dir.cwd().createDirPath(io, dir);
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = p, .data = data });
        return p;
    }

    pub fn read(self: *Fixture, abs: []const u8) ![]u8 {
        return std.Io.Dir.cwd().readFileAlloc(io, abs, self.a, .limited(16 << 20));
    }

    pub fn run(self: *Fixture, args: []const []const u8) !Run {
        return self.runWith(args, .{});
    }

    pub fn runWith(self: *Fixture, args: []const []const u8, opts: Options) !Run {
        var env = try self.env.clone(self.a);
        for (opts.unset) |name| _ = env.swapRemove(name);
        for (opts.env) |pair| try env.put(pair[0], pair[1]);
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.append(self.a, self.tool);
        try argv.appendSlice(self.a, args);
        const ran = try std.process.run(self.a, io, .{
            .argv = argv.items,
            .cwd = .{ .path = opts.cwd orelse self.repo },
            .environ_map = &env,
            .stdout_limit = .limited(16 << 20),
            .stderr_limit = .limited(4 << 20),
        });
        const code: u8 = switch (ran.term) {
            .exited => |c| c,
            .signal => |s| @intCast(128 + @as(u32, @backingInt(s))),
            else => 255,
        };
        return .{ .code = code, .stdout = ran.stdout, .stderr = ran.stderr };
    }

    pub fn json(self: *Fixture, text: []const u8) !Value {
        return std.json.parseFromSliceLeaky(Value, self.a, text, .{});
    }
};

pub fn absolute(a: std.mem.Allocator, p: []const u8) ![]u8 {
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const n = try std.Io.Dir.cwd().realPathFile(io, p, &buf);
    return a.dupe(u8, buf[0..n]);
}

fn restoreModes(a: std.mem.Allocator, dir: []const u8) !void {
    chmod(dir, 0o700) catch return;
    var d = std.Io.Dir.cwd().openDir(io, dir, .{ .iterate = true }) catch return;
    defer d.close(io);
    var it = d.iterate();
    while (it.next(io) catch null) |entry| {
        if (entry.kind != .directory) continue;
        const child = try std.fmt.allocPrint(a, "{s}/{s}", .{ dir, entry.name });
        try restoreModes(a, child);
    }
}

pub fn chmod(p: []const u8, mode: linux.mode_t) !void {
    var buf: [std.Io.Dir.max_path_bytes:0]u8 = undefined;
    if (p.len + 1 > buf.len) return error.NameTooLong;
    @memcpy(buf[0..p.len], p);
    buf[p.len] = 0;
    const z: [*:0]const u8 = buf[0..p.len :0];
    if (linux.errno(linux.chmod(z, mode)) != .SUCCESS) return error.Chmod;
}

pub fn chomp(s: []const u8) []const u8 {
    return std.mem.trimEnd(u8, s, "\n");
}

fn show(run: Run) void {
    std.debug.print("exit {d}\nstdout:\n{s}\nstderr:\n{s}\n", .{ run.code, run.stdout, run.stderr });
}

pub fn expectCode(run: Run, code: u8) !void {
    if (run.code == code) return;
    show(run);
    return error.TestUnexpectedExit;
}

pub fn expectOut(run: Run, want: []const u8) !void {
    if (std.mem.eql(u8, chomp(run.stdout), chomp(want))) return;
    std.debug.print("expected stdout:\n{s}\n", .{want});
    show(run);
    return error.TestUnexpectedStdout;
}

pub fn expectErr(run: Run, want: []const u8) !void {
    if (std.mem.eql(u8, chomp(run.stderr), chomp(want))) return;
    std.debug.print("expected stderr:\n{s}\n", .{want});
    show(run);
    return error.TestUnexpectedStderr;
}

pub fn expectHas(haystack: []const u8, needle: []const u8) !void {
    if (std.mem.indexOf(u8, haystack, needle) != null) return;
    std.debug.print("missing {s}\nin:\n{s}\n", .{ needle, haystack });
    return error.TestUnexpectedText;
}

pub fn lines(text: []const u8) LineIter {
    return .{ .rest = chomp(text) };
}

pub const LineIter = struct {
    rest: []const u8,
    pub fn next(self: *LineIter) ?[]const u8 {
        if (self.rest.len == 0) return null;
        if (std.mem.indexOfScalar(u8, self.rest, '\n')) |i| {
            const line = self.rest[0..i];
            self.rest = self.rest[i + 1 ..];
            return line;
        }
        const line = self.rest;
        self.rest = self.rest[self.rest.len..];
        return line;
    }
};

pub fn lineAt(text: []const u8, index: usize) []const u8 {
    var it = lines(text);
    var n: usize = 0;
    while (it.next()) |line| {
        if (n == index) return line;
        n += 1;
    }
    return "";
}

pub fn lastLine(text: []const u8) []const u8 {
    var last: []const u8 = "";
    var it = lines(text);
    while (it.next()) |line| last = line;
    return last;
}

pub fn dropFirst(text: []const u8) []const u8 {
    const body = chomp(text);
    const i = std.mem.indexOfScalar(u8, body, '\n') orelse return "";
    return body[i + 1 ..];
}

pub fn field(line: []const u8, index: usize) []const u8 {
    var it = std.mem.tokenizeAny(u8, line, " \t");
    var n: usize = 0;
    while (it.next()) |part| {
        if (n == index) return part;
        n += 1;
    }
    return "";
}

pub fn countContaining(text: []const u8, needle: []const u8) usize {
    var n: usize = 0;
    var it = lines(text);
    while (it.next()) |line| {
        if (std.mem.indexOf(u8, line, needle) != null) n += 1;
    }
    return n;
}

pub fn countExact(text: []const u8, want: []const u8) usize {
    var n: usize = 0;
    var it = lines(text);
    while (it.next()) |line| {
        if (std.mem.eql(u8, line, want)) n += 1;
    }
    return n;
}

pub fn joinWhere(a: std.mem.Allocator, text: []const u8, pred: *const fn ([]const u8) bool, map: *const fn ([]const u8) []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var any = false;
    var it = lines(text);
    while (it.next()) |line| {
        if (!pred(line)) continue;
        if (any) try out.append(a, '\n');
        any = true;
        try out.appendSlice(a, map(line));
    }
    return out.items;
}

pub fn exists(p: []const u8) bool {
    _ = std.Io.Dir.cwd().statFile(io, p, .{}) catch return false;
    return true;
}

pub fn symlink(target: []const u8, link: []const u8) !void {
    try std.Io.Dir.cwd().symLink(io, target, link, .{});
}

pub fn copyTree(a: std.mem.Allocator, from: []const u8, to: []const u8) !void {
    try std.Io.Dir.cwd().createDirPath(io, to);
    var d = try std.Io.Dir.cwd().openDir(io, from, .{ .iterate = true });
    defer d.close(io);
    var it = d.iterate();
    while (try it.next(io)) |entry| {
        if (std.mem.eql(u8, entry.name, ".") or std.mem.eql(u8, entry.name, "..")) continue;
        const src = try std.fmt.allocPrint(a, "{s}/{s}", .{ from, entry.name });
        const dst = try std.fmt.allocPrint(a, "{s}/{s}", .{ to, entry.name });
        switch (entry.kind) {
            .directory => try copyTree(a, src, dst),
            else => {
                const data = try std.Io.Dir.cwd().readFileAlloc(io, src, a, .limited(32 << 20));
                try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = dst, .data = data });
            },
        }
    }
}

/// Copies the files directly in FROM whose names do not start with a dot.
pub fn copyFiles(a: std.mem.Allocator, from: []const u8, to: []const u8) !void {
    try std.Io.Dir.cwd().createDirPath(io, to);
    var d = try std.Io.Dir.cwd().openDir(io, from, .{ .iterate = true });
    defer d.close(io);
    var it = d.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind == .directory or std.mem.startsWith(u8, entry.name, ".")) continue;
        const src = try std.fmt.allocPrint(a, "{s}/{s}", .{ from, entry.name });
        const dst = try std.fmt.allocPrint(a, "{s}/{s}", .{ to, entry.name });
        const data = try std.Io.Dir.cwd().readFileAlloc(io, src, a, .limited(32 << 20));
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = dst, .data = data });
    }
}

pub fn countPrefix(text: []const u8, prefix: []const u8) usize {
    var n: usize = 0;
    var it = lines(text);
    while (it.next()) |line| {
        if (std.mem.startsWith(u8, line, prefix)) n += 1;
    }
    return n;
}

pub fn countSuffix(a: std.mem.Allocator, dir: []const u8, suffix: []const u8) !usize {
    var n: usize = 0;
    var d = try std.Io.Dir.cwd().openDir(io, dir, .{ .iterate = true });
    defer d.close(io);
    var it = d.iterate();
    while (try it.next(io)) |entry| {
        if (std.mem.eql(u8, entry.name, ".") or std.mem.eql(u8, entry.name, "..")) continue;
        const child = try std.fmt.allocPrint(a, "{s}/{s}", .{ dir, entry.name });
        if (entry.kind == .directory) {
            n += try countSuffix(a, child, suffix);
        } else if (std.mem.endsWith(u8, entry.name, suffix)) {
            n += 1;
        }
    }
    return n;
}

pub fn countLua(a: std.mem.Allocator, dir: []const u8) !usize {
    return countSuffix(a, dir, ".lua");
}

pub fn depthDirs(a: std.mem.Allocator, dir: []const u8, depth: usize) !usize {
    if (depth == 0) return 1;
    var n: usize = 0;
    var d = try std.Io.Dir.cwd().openDir(io, dir, .{ .iterate = true });
    defer d.close(io);
    var it = d.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .directory) continue;
        const child = try std.fmt.allocPrint(a, "{s}/{s}", .{ dir, entry.name });
        n += try depthDirs(a, child, depth - 1);
    }
    return n;
}

pub fn isRoot() bool {
    return linux.getuid() == 0;
}

pub fn sha256Hex(bytes: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

pub fn obj(v: Value) !std.json.ObjectMap {
    return switch (v) {
        .object => |o| o,
        else => error.TestExpectedObject,
    };
}

pub fn get(v: Value, key: []const u8) !Value {
    const o = try obj(v);
    return o.get(key) orelse error.TestExpectedField;
}

pub fn at(v: Value, index: usize) !Value {
    const items = switch (v) {
        .array => |arr| arr.items,
        else => return error.TestExpectedArray,
    };
    if (index >= items.len) return error.TestExpectedArray;
    return items[index];
}

pub fn str(v: Value) ![]const u8 {
    return switch (v) {
        .string => |s| s,
        else => error.TestExpectedString,
    };
}

pub fn int(v: Value) !i64 {
    return switch (v) {
        .integer => |n| n,
        else => error.TestExpectedInt,
    };
}

pub fn boolean(v: Value) !bool {
    return switch (v) {
        .bool => |b| b,
        else => error.TestExpectedBool,
    };
}

pub fn expectStr(v: Value, want: []const u8) !void {
    try std.testing.expectEqualStrings(want, try str(v));
}

pub fn expectInt(v: Value, want: i64) !void {
    try std.testing.expectEqual(want, try int(v));
}

pub fn expectBool(v: Value, want: bool) !void {
    try std.testing.expectEqual(want, try boolean(v));
}

pub fn expectNull(v: Value) !void {
    try std.testing.expect(v == .null);
}

pub fn utf8(text: []const u8) !void {
    if (std.unicode.utf8ValidateSlice(text)) return;
    return error.InvalidUtf8;
}

pub fn table(a: std.mem.Allocator, text: []const u8, from: usize, cols: []const usize, row_sep: []const u8, trail: bool) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var it = lines(text);
    var n: usize = 0;
    var rows: usize = 0;
    while (it.next()) |line| {
        if (n < from) {
            n += 1;
            continue;
        }
        n += 1;
        if (rows > 0) try out.appendSlice(a, row_sep);
        rows += 1;
        for (cols, 0..) |col, i| {
            if (i > 0) try out.append(a, ' ');
            try out.appendSlice(a, field(line, col));
        }
    }
    if (trail and rows > 0) try out.appendSlice(a, row_sep);
    return out.items;
}
