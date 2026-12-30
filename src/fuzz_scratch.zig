//! The scratch tree of the fuzz tests and the gate that keeps every fuzz
//! open inside it.
const std = @import("std");
const linux = std.os.linux;
const common = @import("zig_common");
const sys = common.sys;
const fsx = common.fsx;
const env = common.env;

const Allocator = std.mem.Allocator;

var serial: std.atomic.Value(u32) = .init(0);

/// Base directory for scratch trees. ZIG_TEST_TMPDIR wins over TMPDIR,
/// and <cwd>/.zig-cache is used when neither names a directory.
pub fn scratchBase(buf: *[sys.path_max]u8) ![]const u8 {
    // The Zig 0.17 fuzz runner fills the I/O instance and leaves testing.environ unset.
    const process_env = env.Env.fromEnvp(std.testing.io_instance.environ.process_environ.block.slice.ptr);
    const candidates = [_]?[]const u8{
        process_env.get("ZIG_TEST_TMPDIR"),
        process_env.get("TMPDIR"),
    };
    for (candidates) |maybe| {
        const dir = maybe orelse continue;
        if (dir.len == 0) continue;
        if (fsx.realpath(fsx.cwd, dir, buf)) |real| {
            return real;
        } else |_| {}
    }
    var cwd_buf: [sys.path_max]u8 = undefined;
    const here = try fsx.realpath(fsx.cwd, ".", &cwd_buf);
    var cache_buf: [sys.path_max]u8 = undefined;
    const cache = std.fmt.bufPrint(&cache_buf, "{s}/.zig-cache", .{here}) catch return error.NameTooLong;
    var zb: [sys.path_max:0]u8 = undefined;
    _ = linux.mkdirat(fsx.cwd, (try sys.z(&zb, cache)).ptr, 0o755);
    return fsx.realpath(fsx.cwd, cache, buf);
}

/// One scratch tree: input, input.gz, d/b, the symbolic link link to ..,
/// and the symbolic link out to /.
pub const Scratch = struct {
    gpa: Allocator,
    root: []u8,
    fd: sys.fd_t,

    /// Create a scratch tree under scratchBase.
    pub fn init(gpa: Allocator, tag: []const u8) !Scratch {
        var base_buf: [sys.path_max]u8 = undefined;
        const base = try scratchBase(&base_buf);
        const n = serial.fetchAdd(1, .monotonic);
        const path = try std.fmt.allocPrint(gpa, "{s}/eb-keep-logs-fuzz-{s}-{d}-{d}", .{ base, tag, linux.getpid(), n });
        defer gpa.free(path);
        fsx.deleteTree(gpa, fsx.cwd, path) catch {};
        var zb: [sys.path_max:0]u8 = undefined;
        _ = try sys.call(linux.mkdirat, .{ fsx.cwd, (try sys.z(&zb, path)).ptr, @as(linux.mode_t, 0o700) });
        errdefer fsx.deleteTree(gpa, fsx.cwd, path) catch {};
        const fd = try fsx.openDir(fsx.cwd, path, false);
        errdefer sys.close(fd);
        var real_buf: [sys.path_max]u8 = undefined;
        const root = try gpa.dupe(u8, try fsx.realpathFd(fd, &real_buf));
        errdefer gpa.free(root);
        const s: Scratch = .{ .gpa = gpa, .root = root, .fd = fd };
        try s.mkdir("d");
        try s.write("input", "");
        try s.write("input.gz", "");
        try s.write("d/b", "bravo");
        _ = try sys.call(linux.symlinkat, .{ "..", fd, "link" });
        _ = try sys.call(linux.symlinkat, .{ "/", fd, "out" });
        return s;
    }

    /// Remove the scratch tree and close its descriptor.
    pub fn deinit(s: Scratch) void {
        fsx.deleteTree(s.gpa, fsx.cwd, s.root) catch {};
        sys.close(s.fd);
        s.gpa.free(s.root);
    }

    fn mkdir(s: Scratch, name: [:0]const u8) !void {
        _ = try sys.call(linux.mkdirat, .{ s.fd, name.ptr, @as(linux.mode_t, 0o700) });
    }

    /// Replace the scratch file name with bytes.
    /// error.OutsideScratch when staysInside refuses name.
    pub fn write(s: Scratch, name: []const u8, bytes: []const u8) !void {
        if (!staysInside(s.fd, name)) return error.OutsideScratch;
        const fd = try sys.openat(s.fd, name, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .NOFOLLOW = true }, 0o600);
        defer sys.close(fd);
        try sys.writeAll(fd, bytes);
    }

    /// True when the descriptor fd names the scratch root or a path inside it.
    pub fn holdsFd(s: Scratch, fd: sys.fd_t) bool {
        var buf: [sys.path_max]u8 = undefined;
        const real = fsx.realpathFd(fd, &buf) catch return false;
        if (std.mem.eql(u8, real, s.root)) return true;
        return std.mem.startsWith(u8, real, s.root) and real.len > s.root.len and real[s.root.len] == '/';
    }
};

/// True when rel, opened against the scratch directory dir, stays in
/// that directory.
/// A NUL byte, an absolute path, a .. that leaves dir, and a symbolic
/// link on the way are refused.
pub fn staysInside(dir: sys.fd_t, rel: []const u8) bool {
    if (std.mem.indexOfScalar(u8, rel, 0) != null) return false;
    if (rel.len > 0 and rel[0] == '/') return false;
    if (rel.len >= sys.path_max) return false;
    var parts: [sys.path_max / 2 + 1][]const u8 = undefined;
    var depth: usize = 0;
    var prefix: [sys.path_max]u8 = undefined;
    var missing = false;
    var it = std.mem.splitScalar(u8, rel, '/');
    while (it.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
        if (std.mem.eql(u8, part, "..")) {
            if (depth == 0) return false;
            depth -= 1;
            missing = false;
            continue;
        }
        if (depth == parts.len) return false;
        parts[depth] = part;
        depth += 1;
        if (missing) continue;
        var len: usize = 0;
        for (parts[0..depth], 0..) |p, i| {
            if (i > 0) {
                prefix[len] = '/';
                len += 1;
            }
            @memcpy(prefix[len..][0..p.len], p);
            len += p.len;
        }
        const st = fsx.statAt(dir, prefix[0..len], false) catch |err| switch (err) {
            error.NotFound => {
                missing = true;
                continue;
            },
            else => return false,
        };
        if (st.isLink()) return false;
    }
    return true;
}

/// The exit status of a child that ran body(ctx) with stdout and stderr
/// on /dev/null. error.ChildCrashed when a signal ended the child.
pub fn inChild(comptime Ctx: type, ctx: Ctx, comptime body: fn (Ctx) void) !u8 {
    const null_fd = try sys.openat(fsx.cwd, "/dev/null", .{ .ACCMODE = .WRONLY }, 0);
    defer sys.close(null_fd);
    const pid_rc = linux.fork();
    if (linux.errno(pid_rc) != .SUCCESS) return error.Fork;
    if (pid_rc == 0) {
        _ = linux.dup2(null_fd, 1);
        _ = linux.dup2(null_fd, 2);
        body(ctx);
        linux.exit_group(0);
    }
    const child: linux.pid_t = @intCast(pid_rc);
    var status: i32 = 0;
    const wr = linux.waitpid(child, &status, 0);
    if (wr != @as(usize, @intCast(child))) return error.Wait;
    const bits: u32 = @bitCast(status);
    if (bits & 0x7f != 0) return error.ChildCrashed;
    return @intCast((bits >> 8) & 0xff);
}

test "staysInside refuses a NUL, an absolute path, a climb and a link" {
    const s = try Scratch.init(std.testing.allocator, "gate");
    defer s.deinit();
    try std.testing.expect(staysInside(s.fd, "input"));
    try std.testing.expect(staysInside(s.fd, "d/../input"));
    try std.testing.expect(!staysInside(s.fd, "../outside"));
    try std.testing.expect(!staysInside(s.fd, "/etc/passwd"));
    try std.testing.expect(!staysInside(s.fd, "link/input"));
    try std.testing.expect(!staysInside(s.fd, "out"));
    try std.testing.expect(!staysInside(s.fd, "input\x00.gz"));
}
