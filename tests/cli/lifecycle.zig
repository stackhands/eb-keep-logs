//! Reversible module lifecycle planning, .modulerc.lua, and a hostile module name.

const std = @import("std");
const harness = @import("harness.zig");

const now: i64 = 1794873600;
const day: i64 = 86400;

const policy =
    \\[policy]
    \\min_observation_days = 90
    \\warn_after_days = 60
    \\forbid_after_days = 180
    \\remove_after_days = 365
    \\forbid_grace_days = 30
    \\min_hits = 1
    \\keep = ["GCCcore/*"]
    \\
;

fn install(fx: *harness.Fixture, software: []const u8, modules: []const u8, mod: []const u8) !void {
    _ = try fx.mkdir(try fx.fmt("{s}/{s}", .{ software, mod }));
    const slash = std.mem.indexOfScalar(u8, mod, '/').?;
    _ = try fx.mkdir(try fx.fmt("{s}/{s}", .{ modules, mod[0..slash] }));
    _ = try fx.write(try fx.fmt("{s}/{s}.lua", .{ modules, mod }), "");
}

fn entry(doc: harness.Value, module: []const u8) !harness.Value {
    const entries = try harness.get(doc, "entries");
    for (entries.array.items) |item| {
        if (std.mem.eql(u8, try harness.str(try harness.get(item, "module")), module)) return item;
    }
    return error.TestExpectedField;
}

fn lineOk(line: []const u8) bool {
    if (line.len == 0) return true;
    if (std.mem.startsWith(u8, line, "--")) return true;
    if (std.mem.eql(u8, line, "forbid{")) return true;
    if (std.mem.startsWith(u8, line, "hide_version(")) return true;
    if (std.mem.eql(u8, line, "}")) return true;
    const keys = [_][]const u8{ "  name = ", "  after = ", "  nearly_message = ", "  message = " };
    for (keys) |key| if (std.mem.startsWith(u8, line, key)) return true;
    return false;
}

test "lifecycle classifies modules and writes modulerc.lua" {
    var fx = try harness.Fixture.init("lifecycle");
    defer fx.deinit();
    const mods = [_][]const u8{ "GCCcore/15.2.0", "ActiveApp/2.0", "WarnApp/1.0", "ForbidApp/1.0", "DeadApp/1.0", "LibDep/1.0", "MissingApp/1.0" };
    for (mods) |mod| try install(&fx, "software", "modules", mod);
    const software = try fx.path("software");
    const modules = try fx.path("modules");
    const since = now - 400 * day;
    const usage_log = try fx.fmt(
        \\{{"userT":{{"user":"u1","exec_path":"{s}/ActiveApp/2.0/bin/app","start_time":"{d}"}}}}
        \\user=u2 module=WarnApp/1.0 path={s}/WarnApp/1.0.lua host=n1 time={d}
        \\{{"userT":{{"user":"u3","exec_path":"{s}/ForbidApp/1.0/bin/old","start_time":"{d}"}}}}
        \\{{"userT":{{"user":"u4","exec_path":"{s}/DeadApp/1.0/bin/dead","start_time":"{d}"}}}}
        \\
    , .{ software, now - 10 * day, modules, now - 100 * day, software, now - 200 * day, software, now - 380 * day });
    _ = try fx.write("usage.log", usage_log);
    const log = try fx.path("usage.log");
    const made = try fx.run(&.{ "usage", "--software", software, "--modules", modules, "--since", try fx.fmt("{d}", .{since}), "--json", log });
    try harness.expectCode(made, 0);
    _ = try fx.write("usage.json", made.stdout);
    const nosince = try fx.run(&.{ "usage", "--software", software, "--modules", modules, "--json", log });
    _ = try fx.write("usage-nosince.json", nosince.stdout);
    const short = try fx.run(&.{ "usage", "--software", software, "--modules", modules, "--since", try fx.fmt("{d}", .{now - 30 * day}), "--json", log });
    _ = try fx.write("usage-short.json", short.stdout);
    const unused = try fx.run(&.{ "usage", "--software", software, "--modules", modules, "--since", try fx.fmt("{d}", .{since}), "--unused", "--json", log });
    _ = try fx.write("usage-unused.json", unused.stdout);

    _ = try fx.write("policy.toml", policy);
    _ = try fx.write("easystack.yml",
        \\easyconfigs:
        \\  - ActiveApp-2.0.eb
        \\
    );
    _ = try fx.mkdir("easyconfigs");
    _ = try fx.mkdir("bin");
    try harness.symlink(fx.stack, try fx.path("bin/eb-stack"));

    const plan = try fx.run(&.{
        "lifecycle",
        "--policy",
        try fx.path("policy.toml"),
        "--easyconfigs",
        try fx.path("easyconfigs"),
        "--easystack",
        try fx.path("easystack.yml"),
        "--eb-stack",
        try fx.path("bin/eb-stack"),
        "--modulerc-out",
        try fx.path("modulerc.lua"),
        "--now",
        try fx.fmt("{d}", .{now}),
        "--json",
        try fx.path("usage.json"),
    });
    try harness.expectCode(plan, 0);
    const doc = try fx.json(plan.stdout);
    try harness.expectInt(try harness.get(doc, "schema_version"), 1);
    try harness.expectStr(try harness.get(doc, "kind"), "lifecycle");
    try harness.expectInt(try harness.get(doc, "observed_days"), 400);
    try harness.expectBool(try harness.get(doc, "observation_satisfied"), true);
    try harness.expectBool(try harness.get(doc, "dependents_checked"), true);
    const counts = try harness.get(doc, "counts");
    try std.testing.expectEqual(@as(usize, 4), (try harness.obj(counts)).count());
    try harness.expectInt(try harness.get(counts, "keep"), 2);
    try harness.expectInt(try harness.get(counts, "warn"), 2);
    try harness.expectInt(try harness.get(counts, "forbid-after"), 2);
    try harness.expectInt(try harness.get(counts, "candidate-remove"), 1);
    try harness.expectStr(try harness.get(try entry(doc, "ActiveApp/2.0"), "action"), "keep");
    try harness.expectStr(try harness.get(try entry(doc, "GCCcore/15.2.0"), "action"), "keep");
    const warn = try entry(doc, "WarnApp/1.0");
    try harness.expectStr(try harness.get(warn, "action"), "warn");
    try harness.expectStr(try harness.get(warn, "forbid_after"), "2027-03-07");
    const forbid = try entry(doc, "ForbidApp/1.0");
    try harness.expectStr(try harness.get(forbid, "action"), "forbid-after");
    try harness.expectStr(try harness.get(forbid, "forbid_after"), "2026-12-17");
    const dead = try entry(doc, "DeadApp/1.0");
    try harness.expectStr(try harness.get(dead, "action"), "candidate-remove");
    try std.testing.expectEqual(@as(usize, 0), (try harness.get(dead, "dependents")).array.items.len);
    const lib = try entry(doc, "LibDep/1.0");
    try harness.expectStr(try harness.get(lib, "action"), "warn");
    try harness.expectStr(try harness.at(try harness.get(lib, "dependents"), 0), "ActiveApp/2.0");
    try std.testing.expectEqual(@as(usize, 1), (try harness.get(lib, "dependents")).array.items.len);
    try harness.expectNull(try harness.get(lib, "forbid_after"));
    const missing = try entry(doc, "MissingApp/1.0");
    try harness.expectStr(try harness.get(missing, "action"), "forbid-after");
    try harness.expectHas(try harness.str(try harness.get(missing, "blocked_reason")), "missing from eb-stack graph");

    const lua = try fx.read(try fx.path("modulerc.lua"));
    try std.testing.expectEqualStrings(try harness.str(try harness.get(doc, "modulerc_lua")), lua);
    try std.testing.expectEqual(@as(usize, 1), harness.countContaining(lua, "name = \"WarnApp/1.0\""));
    try std.testing.expectEqual(@as(usize, 1), harness.countContaining(lua, "name = \"ForbidApp/1.0\""));
    try std.testing.expectEqual(@as(usize, 1), harness.countContaining(lua, "hide_version(\"DeadApp/1.0\")"));
    try std.testing.expectEqual(@as(usize, 0), harness.countContaining(lua, "GCCcore"));
    try std.testing.expectEqual(@as(usize, 0), harness.countContaining(lua, "name = \"LibDep/1.0\""));
    try std.testing.expectEqual(@as(usize, 7), try harness.depthDirs(fx.a, software, 2));
    try std.testing.expectEqual(@as(usize, 7), try harness.countLua(fx.a, modules));

    const text = try fx.runWith(&.{
        "lifecycle",
        "--policy",
        try fx.path("policy.toml"),
        "--easyconfigs",
        try fx.path("easyconfigs"),
        "--eb-stack",
        try fx.path("bin/eb-stack"),
        try fx.path("usage.json"),
    }, .{ .env = &.{.{ "EB_KEEP_LOGS_NOW", "1794873600" }} });
    try std.testing.expectEqual(@as(usize, 1), harness.countPrefix(text.stdout, "candidate-remove DeadApp/1.0 "));
    var lib_row: usize = 0;
    var it = harness.lines(text.stdout);
    while (it.next()) |row| {
        if (std.mem.startsWith(u8, row, "warn LibDep/1.0 ") and std.mem.indexOf(u8, row, " dependents=ActiveApp/2.0 ") != null) lib_row += 1;
    }
    try std.testing.expectEqual(@as(usize, 1), lib_row);
}

test "lifecycle blocks candidate-remove until observation and dependents are known" {
    var fx = try harness.Fixture.init("lifecycle-guards");
    defer fx.deinit();
    const mods = [_][]const u8{ "GCCcore/15.2.0", "ActiveApp/2.0", "WarnApp/1.0", "ForbidApp/1.0", "DeadApp/1.0", "LibDep/1.0", "MissingApp/1.0" };
    for (mods) |mod| try install(&fx, "software", "modules", mod);
    const software = try fx.path("software");
    const modules = try fx.path("modules");
    const since = now - 400 * day;
    const usage_log = try fx.fmt(
        \\{{"userT":{{"user":"u1","exec_path":"{s}/ActiveApp/2.0/bin/app","start_time":"{d}"}}}}
        \\user=u2 module=WarnApp/1.0 path={s}/WarnApp/1.0.lua host=n1 time={d}
        \\{{"userT":{{"user":"u3","exec_path":"{s}/ForbidApp/1.0/bin/old","start_time":"{d}"}}}}
        \\{{"userT":{{"user":"u4","exec_path":"{s}/DeadApp/1.0/bin/dead","start_time":"{d}"}}}}
        \\
    , .{ software, now - 10 * day, modules, now - 100 * day, software, now - 200 * day, software, now - 380 * day });
    _ = try fx.write("usage.log", usage_log);
    const log = try fx.path("usage.log");
    _ = try fx.write("policy.toml", policy);
    _ = try fx.mkdir("easyconfigs");
    const policy_path = try fx.path("policy.toml");
    const ec = try fx.path("easyconfigs");
    const now_s = try fx.fmt("{d}", .{now});

    const nosince_run = try fx.run(&.{ "usage", "--software", software, "--modules", modules, "--json", log });
    const nosince = try fx.run(&.{ "lifecycle", "--policy", policy_path, "--easyconfigs", ec, "--eb-stack", fx.stack, "--now", now_s, "--json", try fx.write("usage-nosince.json", nosince_run.stdout) });
    const nosince_doc = try fx.json(nosince.stdout);
    try harness.expectBool(try harness.get(nosince_doc, "observation_satisfied"), false);
    try harness.expectInt(try harness.get(try harness.get(nosince_doc, "counts"), "candidate-remove"), 0);

    const short_run = try fx.run(&.{ "usage", "--software", software, "--modules", modules, "--since", try fx.fmt("{d}", .{now - 30 * day}), "--json", log });
    const short = try fx.run(&.{ "lifecycle", "--policy", policy_path, "--easyconfigs", ec, "--eb-stack", fx.stack, "--now", now_s, "--json", try fx.write("usage-short.json", short_run.stdout) });
    const short_doc = try fx.json(short.stdout);
    try harness.expectInt(try harness.get(short_doc, "observed_days"), 30);
    try harness.expectBool(try harness.get(short_doc, "observation_satisfied"), false);
    try harness.expectInt(try harness.get(try harness.get(short_doc, "counts"), "candidate-remove"), 0);

    const full = try fx.run(&.{ "usage", "--software", software, "--modules", modules, "--since", try fx.fmt("{d}", .{since}), "--json", log });
    const usage_json = try fx.write("usage.json", full.stdout);
    const nocheck = try fx.run(&.{ "lifecycle", "--policy", policy_path, "--now", now_s, "--json", usage_json });
    const nocheck_doc = try fx.json(nocheck.stdout);
    try harness.expectBool(try harness.get(nocheck_doc, "dependents_checked"), false);
    try harness.expectInt(try harness.get(try harness.get(nocheck_doc, "counts"), "candidate-remove"), 0);
    const blocked = try entry(nocheck_doc, "DeadApp/1.0");
    try harness.expectStr(try harness.get(blocked, "action"), "forbid-after");
    try harness.expectHas(try harness.str(try harness.get(blocked, "blocked_reason")), "dependent modules not checked");

    const precomputed =
        \\{
        \\  "schema_version": 5,
        \\  "changed": ["DeadApp-1.0.eb", "LibDep-1.0.eb"],
        \\  "missing": [],
        \\  "rows": [
        \\    {"changed": "DeadApp-1.0.eb", "dependent": "DeadApp/1.0", "dependent_easyconfig": "DeadApp-1.0.eb", "edge_kind": "changed", "class": "must-rebuild", "reason": "patched"},
        \\    {"changed": "LibDep-1.0.eb", "dependent": "LibDep/1.0", "dependent_easyconfig": "LibDep-1.0.eb", "edge_kind": "changed", "class": "must-rebuild", "reason": "patched"},
        \\    {"changed": "LibDep-1.0.eb", "dependent": "ActiveApp/2.0", "dependent_easyconfig": "ActiveApp-2.0.eb", "edge_kind": "builddependency", "class": "review", "reason": "builddep"}
        \\  ]
        \\}
        \\
    ;
    const pre = try fx.run(&.{ "lifecycle", "--policy", policy_path, "--rebuild-set", try fx.write("precomputed.json", precomputed), "--now", now_s, "--json", usage_json });
    const pre_doc = try fx.json(pre.stdout);
    try harness.expectBool(try harness.get(pre_doc, "dependents_checked"), true);
    try harness.expectStr(try harness.get(try entry(pre_doc, "DeadApp/1.0"), "action"), "candidate-remove");
    try harness.expectStr(try harness.get(try entry(pre_doc, "LibDep/1.0"), "action"), "warn");
    const absent = try entry(pre_doc, "MissingApp/1.0");
    try harness.expectStr(try harness.get(absent, "action"), "forbid-after");
    try harness.expectHas(try harness.str(try harness.get(absent, "blocked_reason")), "absent from rebuild-set.json");
}

test "lifecycle batches more than 32 candidates through changed.txt" {
    var fx = try harness.Fixture.init("lifecycle-batch");
    defer fx.deinit();
    _ = try fx.write("policy.toml", policy);
    _ = try fx.mkdir("easyconfigs");
    _ = try fx.mkdir("bin");
    try harness.symlink(fx.stack, try fx.path("bin/eb-stack"));
    var idx: u8 = 1;
    while (idx <= 40) : (idx += 1) {
        const mod = try fx.fmt("Pkg{d:0>2}/1.0", .{idx});
        try install(&fx, "many_soft", "many_mod", mod);
    }
    _ = try fx.write("empty.log", "");
    const since = try fx.fmt("{d}", .{now - 400 * day});
    const made = try fx.run(&.{ "usage", "--software", try fx.path("many_soft"), "--modules", try fx.path("many_mod"), "--since", since, "--json", try fx.path("empty.log") });
    try harness.expectCode(made, 0);
    const bin = try fx.path("bin");
    const path_env = try fx.fmt("{s}:/bin:/usr/bin", .{bin});
    const many = try fx.runWith(&.{
        "lifecycle",
        "--policy",
        try fx.path("policy.toml"),
        "--easyconfigs",
        try fx.path("easyconfigs"),
        "--now",
        try fx.fmt("{d}", .{now}),
        "--json",
        try fx.write("many-usage.json", made.stdout),
    }, .{ .env = &.{.{ "PATH", path_env }} });
    try harness.expectCode(many, 0);
    const doc = try fx.json(many.stdout);
    try harness.expectInt(try harness.get(try harness.get(doc, "counts"), "candidate-remove"), 40);
}

test "lifecycle refuses a partial report, a symlink, a bad policy and a missing eb-stack" {
    var fx = try harness.Fixture.init("lifecycle-refuse");
    defer fx.deinit();
    const mods = [_][]const u8{ "GCCcore/15.2.0", "ActiveApp/2.0", "WarnApp/1.0", "ForbidApp/1.0", "DeadApp/1.0", "LibDep/1.0", "MissingApp/1.0" };
    for (mods) |mod| try install(&fx, "software", "modules", mod);
    const software = try fx.path("software");
    const modules = try fx.path("modules");
    const since = now - 400 * day;
    const usage_log = try fx.fmt(
        \\{{"userT":{{"user":"u1","exec_path":"{s}/ActiveApp/2.0/bin/app","start_time":"{d}"}}}}
        \\user=u2 module=WarnApp/1.0 path={s}/WarnApp/1.0.lua host=n1 time={d}
        \\{{"userT":{{"user":"u3","exec_path":"{s}/ForbidApp/1.0/bin/old","start_time":"{d}"}}}}
        \\{{"userT":{{"user":"u4","exec_path":"{s}/DeadApp/1.0/bin/dead","start_time":"{d}"}}}}
        \\
    , .{ software, now - 10 * day, modules, now - 100 * day, software, now - 200 * day, software, now - 380 * day });
    _ = try fx.write("usage.log", usage_log);
    const log = try fx.path("usage.log");
    const unused = try fx.run(&.{ "usage", "--software", software, "--modules", modules, "--since", try fx.fmt("{d}", .{since}), "--unused", "--json", log });
    const full = try fx.run(&.{ "usage", "--software", software, "--modules", modules, "--since", try fx.fmt("{d}", .{since}), "--json", log });
    _ = try fx.write("policy.toml", policy);
    const policy_path = try fx.path("policy.toml");
    const now_s = try fx.fmt("{d}", .{now});
    const partial = try fx.run(&.{ "lifecycle", "--policy", policy_path, "--now", now_s, try fx.write("usage-unused.json", unused.stdout) });
    try harness.expectCode(partial, 2);

    try harness.symlink(try fx.path("nowhere.lua"), try fx.path("sym-modulerc.lua"));
    const link = try fx.run(&.{ "lifecycle", "--policy", policy_path, "--modulerc-out", try fx.path("sym-modulerc.lua"), "--now", now_s, try fx.write("usage.json", full.stdout) });
    try harness.expectCode(link, 2);

    const bad =
        \\min_observation_days = 90
        \\warn_after_days = 200
        \\forbid_after_days = 100
        \\remove_after_days = 365
        \\
    ;
    const invalid = try fx.run(&.{ "lifecycle", "--policy", try fx.write("bad-policy.toml", bad), "--modulerc-out", try fx.path("should-not-exist.lua"), "--now", now_s, try fx.path("usage.json") });
    try harness.expectCode(invalid, 2);
    try std.testing.expect(!harness.exists(try fx.path("should-not-exist.lua")));

    _ = try fx.mkdir("easyconfigs");
    const missing = try fx.runWith(&.{
        "lifecycle",
        "--policy",
        policy_path,
        "--easyconfigs",
        try fx.path("easyconfigs"),
        "--now",
        now_s,
        try fx.path("usage.json"),
    }, .{ .env = &.{.{ "PATH", "/bin:/usr/bin" }} });
    try harness.expectCode(missing, 2);
}

test "modulerc escapes a module name that holds a newline" {
    var fx = try harness.Fixture.init("modulerc");
    defer fx.deinit();
    const evil = "Evil\napp = \"pwned\"\n--";
    const bin = try fx.fmt("software/{s}/1.0/bin", .{evil});
    _ = try fx.mkdir(bin);
    _ = try fx.write(try fx.fmt("{s}/app", .{bin}), "");
    try harness.chmod(try fx.path(try fx.fmt("{s}/app", .{bin})), 0o755);
    _ = try fx.mkdir("modules");
    const software = try fx.path("software");
    const modules = try fx.path("modules");
    const exec_path = try fx.path(try fx.fmt("software/{s}/1.0/bin/app", .{evil}));
    var body: std.Io.Writer.Allocating = .init(fx.a);
    try body.writer.writeAll("{\"userT\":{\"user\":\"u1\",\"exec_path\":");
    try std.json.Stringify.value(exec_path, .{}, &body.writer);
    try body.writer.print(",\"start_time\":\"{d}\"}}}}\n", .{now - 100 * day});
    _ = try fx.write("usage.log", body.written());
    const made = try fx.run(&.{ "usage", "--software", software, "--modules", modules, "--since", try fx.fmt("{d}", .{now - 400 * day}), "--json", try fx.path("usage.log") });
    try harness.expectCode(made, 0);
    _ = try fx.write("policy.toml", policy);
    const run = try fx.run(&.{
        "lifecycle",
        "--policy",
        try fx.path("policy.toml"),
        "--modulerc-out",
        try fx.path("out.modulerc.lua"),
        "--now",
        try fx.fmt("{d}", .{now}),
        try fx.write("usage.json", made.stdout),
    });
    try harness.expectCode(run, 0);
    try harness.expectErr(run, "");
    const lua = try fx.read(try fx.path("out.modulerc.lua"));
    try std.testing.expectEqual(@as(usize, 10), std.mem.count(u8, lua, "\n"));
    try std.testing.expectEqual(@as(usize, 0), harness.countExact(lua, "app = \"pwned\""));
    var it = harness.lines(lua);
    while (it.next()) |row| try std.testing.expect(lineOk(row));
}
