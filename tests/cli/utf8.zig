//! A byte that is not UTF-8 is printed as U+FFFD, and --json keeps it in a string.

const std = @import("std");
const harness = @import("harness.zig");
const schema = @import("schema.zig");

const fffd = "\u{fffd}";

fn stringField(doc: harness.Value, list: []const u8, index: usize, field: []const u8) !void {
    const value = try harness.get(try harness.at(try harness.get(doc, list), index), field);
    try std.testing.expect(value == .string);
}

test "report commands replace a byte that is not UTF-8" {
    var fx = try harness.Fixture.init("utf8");
    defer fx.deinit();

    const loads_log = try fx.write("moduleUsage.log", "user=alice module=GROMACS/2024.1 path=/cvmfs/\xffgromacs.lua host=login01 time=1\n");
    const loads_text = try fx.run(&.{ "loads", "--module", "GROMACS/2024.1", loads_log });
    try harness.utf8(loads_text.stdout);
    const loads_json = try fx.run(&.{ "loads", "--module", "GROMACS/2024.1", "--json", loads_log });
    try harness.utf8(loads_json.stdout);
    try stringField(try fx.json(loads_json.stdout), "loads", 0, "path");

    const used_log = try fx.write("used.log", "user=alice module=GROMACS/2024.1 path=/opt/pkg/modules/GROMACS/\xff2024.1 host=login01 time=1\n");
    const used_text = try fx.run(&.{ "used", "--prefix", "/opt/pkg", used_log });
    try harness.utf8(used_text.stdout);
    const used_json = try fx.run(&.{ "used", "--prefix", "/opt/pkg", "--json", used_log });
    try harness.utf8(used_json.stdout);
    try stringField(try fx.json(used_json.stdout), "uses", 0, "path");

    const dry = try fx.write("dryrun.log", " * [ ] $CFGS/f/flex/flex-2.6.4.eb (module: fl\xffex/2.6.4)\n");
    const pending_text = try fx.run(&.{ "pending", dry });
    try harness.utf8(pending_text.stdout);
    const pending_json = try fx.run(&.{ "pending", "--json", dry });
    try harness.utf8(pending_json.stdout);
    try stringField(try fx.json(pending_json.stdout), "entries", 0, "name");

    _ = try fx.mkdir("software/pkg\xff/1.0");
    _ = try fx.mkdir("modules");
    const usage_text = try fx.run(&.{ "usage", "--software", try fx.path("software"), "--modules", try fx.path("modules"), used_log });
    try harness.utf8(usage_text.stdout);
    const usage_json = try fx.run(&.{ "usage", "--software", try fx.path("software"), "--modules", try fx.path("modules"), "--json", used_log });
    try harness.utf8(usage_json.stdout);
    try stringField(try fx.json(usage_json.stdout), "packages", 0, "module");

    const loads_arg = try fx.run(&.{ "loads", "--module", "bad\xffmodule", loads_log });
    try harness.utf8(loads_arg.stdout);
    try harness.expectOut(loads_arg, "no load of bad" ++ fffd ++ "module");
    const loads_arg_json = try fx.run(&.{ "loads", "--module", "bad\xffmodule", "--json", loads_log });
    try harness.utf8(loads_arg_json.stdout);
    try harness.expectStr(try harness.get(try fx.json(loads_arg_json.stdout), "module"), "bad" ++ fffd ++ "module");

    const used_arg = try fx.run(&.{ "used", "--prefix", "/bad\xffprefix", used_log });
    try harness.utf8(used_arg.stdout);
    try harness.expectOut(used_arg, "nothing under /bad" ++ fffd ++ "prefix");
    const used_arg_json = try fx.run(&.{ "used", "--prefix", "/bad\xffprefix", "--json", used_log });
    try harness.utf8(used_arg_json.stdout);
    try harness.expectStr(try harness.get(try fx.json(used_arg_json.stdout), "prefix"), "/bad" ++ fffd ++ "prefix");

    _ = try fx.mkdir("soft\xffware/pkg/1.0");
    _ = try fx.mkdir("mod\xffules");
    const usage_arg = try fx.run(&.{ "usage", "--software", try fx.path("soft\xffware"), "--modules", try fx.path("mod\xffules"), "--json", used_log });
    try harness.utf8(usage_arg.stdout);
    const usage_doc = try fx.json(usage_arg.stdout);
    try harness.expectStr(try harness.get(usage_doc, "software"), try fx.fmt("{s}/soft{s}ware", .{ fx.work, fffd }));
    try harness.expectStr(try harness.get(usage_doc, "modules"), try fx.fmt("{s}/mod{s}ules", .{ fx.work, fffd }));

    const used_bad = try fx.write("used-bad-prefix.log", "user=alice module=pkg/1.0 path=/opt/p\xffkg/modules/pkg/1.0 host=login01 time=1\n");
    const matched = try fx.run(&.{ "used", "--prefix", "/opt/p\xffkg", used_bad });
    try harness.expectOut(matched, "path=/opt/p" ++ fffd ++ "kg/modules/pkg/1.0 kind=module-load last=1 count=1");

    const usage_bad = try fx.write("usage-bad-modules.log", try fx.fmt("user=alice module=pkg/1.0 path={s}/mod\xffules/pkg/1.0.lua host=login01 time=1\n", .{fx.work}));
    const usage_match = try fx.run(&.{ "usage", "--software", try fx.path("soft\xffware"), "--modules", try fx.path("mod\xffules"), usage_bad });
    try harness.expectOut(usage_match, "active pkg/1.0 hits=1 last=1");

    _ = try fx.mkdir("twins/pkg\xfe/1.0");
    _ = try fx.mkdir("twins/pkg\xff/1.0");
    const twins_log = try fx.write("usage-twins.log", try fx.fmt("user=alice module=pkg\xff/1.0 path={s}/modules/pkg.lua host=login01 time=1\n", .{fx.work}));
    const twins = try fx.run(&.{ "usage", "--software", try fx.path("twins"), "--modules", try fx.path("modules"), twins_log });
    try harness.expectOut(twins, "unused pkg" ++ fffd ++ "/1.0\nactive pkg" ++ fffd ++ "/1.0 hits=1 last=1");

    const runs_log = try fx.write("runs.json", "{\"userT\":{\"user\":\"ada\",\"exec_path\":\"/opt/site/bin/gmx\",\"syshost\":\"login01\",\"start_time\":\"1\"}}\n");
    const runs_text = try fx.run(&.{ "runs", "--exec", "/bad\xffexec", runs_log });
    try harness.utf8(runs_text.stdout);
    try harness.expectOut(runs_text, "no run of /bad" ++ fffd ++ "exec");
    const runs_json = try fx.run(&.{ "runs", "--exec", "/bad\xffexec", "--json", runs_log });
    try harness.utf8(runs_json.stdout);
    try harness.expectStr(try harness.get(try fx.json(runs_json.stdout), "exec"), "/bad" ++ fffd ++ "exec");

    _ = try fx.write("pol\xfficy.toml", "min_observation_days = 90\nwarn_after_days = 60\nforbid_after_days = 180\nremove_after_days = 365\n");
    const life_usage = try fx.run(&.{ "usage", "--software", try fx.path("software"), "--modules", try fx.path("modules"), "--json", used_log });
    try harness.expectCode(life_usage, 0);
    const life = try fx.run(&.{ "lifecycle", "--policy", try fx.path("pol\xfficy.toml"), "--now", "1794873600", "--json", try fx.write("lifecycle-usage.json", life_usage.stdout) });
    try harness.utf8(life.stdout);
    try harness.expectStr(try harness.get(try fx.json(life.stdout), "policy"), try fx.fmt("{s}/pol{s}icy.toml", .{ fx.work, fffd }));

    const stream = "ok\xff\n";
    _ = try fx.write("bundle-out.log", stream);
    _ = try fx.write("bundle-err.log", "");
    _ = try fx.write("in\xff.txt", "input\n");
    const bundled = try fx.run(&.{
        "test-bundle",
        "--test-id",
        "qe.\xfftest",
        "--suite-revision",
        "r\xff",
        "--eessi-target",
        "zen\xff",
        "--stdout",
        try fx.path("bundle-out.log"),
        "--stderr",
        try fx.path("bundle-err.log"),
        "--input",
        try fx.path("in\xff.txt"),
        "--module",
        "pkg\xff/1.0=/mod\xff/pkg.lua",
        "--seed",
        "7\xff",
        "--allocation",
        "nodes\xff",
        "--binding",
        "core\xff",
        "--cpu",
        "cpu\xff",
        "--gpu",
        "gpu\xff",
    });
    try harness.expectCode(bundled, 0);
    try harness.utf8(bundled.stdout);
    try schema.acceptFile(&fx, "test-bundle", bundled.stdout);
    const bundle_doc = try fx.json(bundled.stdout);
    try harness.expectStr(try harness.get(bundle_doc, "test_id"), "qe." ++ fffd ++ "test");
    try stringField(bundle_doc, "inputs", 0, "path");
    const hex = harness.sha256Hex(stream);
    try harness.expectStr(try harness.get(try harness.get(bundle_doc, "stdout"), "sha256"), &hex);

    for ([_][]const u8{ "a", "b" }) |gpu| {
        const one = try fx.run(&.{
            "test-bundle",
            "--test-id",
            "qe.test",
            "--suite-revision",
            "r",
            "--eessi-target",
            "zen4",
            "--stdout",
            try fx.path("bundle-err.log"),
            "--stderr",
            try fx.path("bundle-err.log"),
            "--seed",
            "7",
            "--allocation",
            "nodes=1",
            "--binding",
            "core",
            "--cpu",
            "cpu",
            "--gpu",
            try fx.fmt("gpu-{s}", .{gpu}),
        });
        try harness.expectCode(one, 0);
        _ = try fx.write(try fx.fmt("compare-{s}\xff.json", .{gpu}), one.stdout);
    }
    const a_path = try fx.path("compare-a\xff.json");
    const b_path = try fx.path("compare-b\xff.json");
    const compared = try fx.run(&.{ "test-compare", a_path, b_path });
    try harness.utf8(compared.stdout);
    try harness.expectOut(compared, try fx.fmt("Compared 2 bundles.\nDiffering fields:\n- hardware.gpu\n    value=gpu-a\n      {s}/compare-a{s}.json\n    value=gpu-b\n      {s}/compare-b{s}.json", .{ fx.work, fffd, fx.work, fffd }));
    const compared_json = try fx.run(&.{ "test-compare", "--json", a_path, b_path });
    try harness.utf8(compared_json.stdout);
    try schema.acceptFile(&fx, "test-compare", compared_json.stdout);
}
