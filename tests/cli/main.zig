//! The command-line tests of the report commands, written in Zig.

const std = @import("std");
const harness = @import("harness.zig");

test "command line harness builds a fixture" {
    var fx = try harness.Fixture.init("harness");
    defer fx.deinit();
    try std.testing.expect(fx.work.len > 0);
    try std.testing.expect(std.fs.path.isAbsolute(fx.tool));
    try std.testing.expect(std.fs.path.isAbsolute(fx.stack));
}

test {
    _ = @import("schema.zig");
    _ = @import("why.zig");
    _ = @import("failures.zig");
    _ = @import("lifecycle.zig");
    _ = @import("schemas.zig");
    _ = @import("bundle.zig");
    _ = @import("records.zig");
    _ = @import("used.zig");
    _ = @import("usage.zig");
    _ = @import("utf8.zig");
}
