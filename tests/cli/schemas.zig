//! --json output matches the JSON Schema files under docs/orgmode/reference/json.

const std = @import("std");
const harness = @import("harness.zig");
const schema = @import("schema.zig");

const now: i64 = 1794873600;

fn accept(fx: *harness.Fixture, name: []const u8, args: []const []const u8) !void {
    const run = try fx.run(args);
    try harness.expectCode(run, 0);
    try schema.acceptFile(fx, name, run.stdout);
}

test "report commands match their JSON Schema files" {
    var fx = try harness.Fixture.init("schemas");
    defer fx.deinit();
    const logs = try fx.repoPath("tests/fixtures/build-logs");
    _ = try fx.write("moduleUsage.log",
        \\user=alice module=GROMACS/2024.1 path=/cvmfs/g.lua host=login01 time=1731840001.250000
        \\user=cara module=GROMACS/2024.1 path=/other.lua host=login01 time=1731840099.5
        \\
    );
    _ = try fx.write("runs.json",
        \\{"userT":{"user":"ada","exec_path":"/opt/site/bin/gmx","syshost":"login01","start_time":"1428767000.5"}}
        \\
    );
    _ = try fx.write("dry.txt",
        \\ * [ ] $CFGS/f/flex/flex-2.6.4.eb (module: flex/2.6.4)
        \\ * [R] $CFGS/g/GCC/GCC-13.2.0.eb (module: GCC/13.2.0)
        \\
    );
    const software = try fx.path("software");
    const modules = try fx.path("modules");
    _ = try fx.mkdir("software/Foo/1.0");
    _ = try fx.mkdir("modules/Foo");
    const xalt = try fx.fmt("{{\"userT\":{{\"user\":\"u\",\"exec_path\":\"{s}/Foo/1.0/bin/foo\",\"start_time\":\"200\"}}}}\n", .{software});
    _ = try fx.write("xalt.json", xalt);
    const lmod = try fx.fmt("user=bob module=Foo/1.0 path={s}/Foo/1.0.lua host=login01 time=300\n", .{modules});
    _ = try fx.write("lmod.log", lmod);
    const usage = try fx.run(&.{ "usage", "--software", software, "--modules", modules, "--since", "100", "--json", try fx.path("xalt.json"), try fx.path("lmod.log") });
    try harness.expectCode(usage, 0);
    _ = try fx.write("usage.json", usage.stdout);
    _ = try fx.write("policy.toml",
        \\min_observation_days = 90
        \\warn_after_days = 60
        \\forbid_after_days = 180
        \\remove_after_days = 365
        \\
    );

    try accept(&fx, "why", &.{ "why", "--json", try fx.fmt("{s}/20261117_041222", .{logs}) });
    try accept(&fx, "history", &.{ "history", "--json", "--root", logs, "hello-2.12.1-GCCcore-13.3.0" });
    try accept(&fx, "history-slowest", &.{ "history", "--json", "--slowest", "3", "--root", logs, "hello" });
    try accept(&fx, "failures", &.{ "failures", "--json", "--root", logs, "--package", "hello", "--since", "2026-11-17" });
    try accept(&fx, "failure-causes", &.{ "failures", "--causes", "--json", "--root", logs, "--package", "hello", "--since", "2026-11-17" });
    try accept(&fx, "failures-unresolved", &.{ "failures", "--unresolved", "--json", "--root", logs, "--package", "hello", "--until", "20261117_041222" });
    try accept(&fx, "loads", &.{ "loads", "--module", "GROMACS/2024.1", "--json", try fx.path("moduleUsage.log") });
    try accept(&fx, "runs", &.{ "runs", "--exec", "gmx", "--json", try fx.path("runs.json") });
    try accept(&fx, "pending", &.{ "pending", "--json", try fx.path("dry.txt") });
    try accept(&fx, "used", &.{ "used", "--prefix", try fx.fmt("{s}/Foo/1.0", .{software}), "--json", try fx.path("xalt.json") });
    try accept(&fx, "usage", &.{ "usage", "--software", software, "--modules", modules, "--json", try fx.path("xalt.json"), try fx.path("lmod.log") });
    try accept(&fx, "usage-top", &.{ "usage", "--software", software, "--modules", modules, "--top", "1", "--json", try fx.path("xalt.json"), try fx.path("lmod.log") });
    try accept(&fx, "lifecycle", &.{ "lifecycle", "--policy", try fx.path("policy.toml"), "--now", try fx.fmt("{d}", .{now}), "--json", try fx.path("usage.json") });
}
