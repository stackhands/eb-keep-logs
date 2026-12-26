//! Scratch directories for unit tests. Honors `ZIG_TEST_TMPDIR`, then
//! `TMPDIR`, then `<cwd>/.zig-cache`, so the files land on tmpfs when the
//! test runner or the environment provides one.
const std = @import("std");
const linux = std.os.linux;
const common = @import("zig_common");
const fsx = common.fsx;
const sys = common.sys;

fn scratchRoot(buf: *[sys.path_max]u8) ![]const u8 {
    // The Zig 0.17 fuzz runner fills the I/O instance and leaves testing.environ unset.
    const process_env = common.env.Env.fromEnvp(std.testing.io_instance.environ.process_environ.block.slice.ptr);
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
    const cache = std.fmt.bufPrint(buf, "{s}/.zig-cache", .{here}) catch return error.NameTooLong;
    var zb: [sys.path_max:0]u8 = undefined;
    _ = linux.mkdirat(fsx.cwd, (try sys.z(&zb, cache)).ptr, 0o755);
    return cache;
}

/// `<scratchRoot>/eb-keep-logs-NAME-PID`, created if missing. The caller
/// removes it and frees the path.
pub fn testDir(gpa: std.mem.Allocator, name: []const u8) ![]u8 {
    var root_buf: [sys.path_max]u8 = undefined;
    const root = try scratchRoot(&root_buf);
    const base = try std.fmt.allocPrint(gpa, "{s}/eb-keep-logs-{s}-{d}", .{ root, name, linux.getpid() });
    errdefer gpa.free(base);
    try common.atomic.makedirs(base);
    return base;
}
