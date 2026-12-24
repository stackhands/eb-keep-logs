//! Installed software with XALT and Lmod usage hits.

const std = @import("std");
const harness = @import("harness.zig");

fn tree(fx: *harness.Fixture) !struct { software: []const u8, modules: []const u8, xalt: []const u8, lmod: []const u8, mixed: []const u8 } {
    for ([_][]const u8{ "Foo/1.0", "Bar/2.0", "Old/1.0", "Never/3.0" }) |mod| {
        _ = try fx.mkdir(try fx.fmt("software/{s}", .{mod}));
    }
    _ = try fx.mkdir("modules/Foo");
    _ = try fx.mkdir("modules/Bar");
    _ = try fx.write("modules/Foo/1.0.lua", "");
    _ = try fx.write("modules/Bar/2.0.lua", "");
    const software = try fx.path("software");
    const modules = try fx.path("modules");
    const xalt = try fx.write("xalt.json", try fx.fmt(
        \\{{"userT":{{"user":"a","exec_path":"{s}/Foo/1.0/bin/foo","start_time":200}}}}
        \\{{"userT":{{"user":"b","exec_path":"{s}/Old/1.0/bin/old","start_time":"50"}}}}
        \\{{"package_path":"{s}/Never/3.0"}}
        \\
    , .{ software, software, software }));
    const lmod = try fx.write("lmod.log", try fx.fmt(
        \\user=c module=Bar/2.0 path={s}/Bar/2.0.lua host=n1 time=300
        \\user=d module=Outside/1.0 path=/other/Outside/1.0.lua host=n2 time=400
        \\user=e module=Never/3.0 path={s}/Never/3.0.lua host=n3 time=nan
        \\
    , .{ modules, modules }));
    const mixed = try fx.write("mixed.log", try fx.fmt(
        \\user=c module=Bar/2.0 path={s}/Bar/2.0.lua host=n1 time=300
        \\{{"userT":{{"user":"a","exec_path":"{s}/Foo/1.0/bin/foo","start_time":200}}}}
        \\user=d module=Outside/1.0 path=/other/Outside/1.0.lua host=n2 time=400
        \\{{"userT":{{"user":"b","exec_path":"{s}/Old/1.0/bin/old","start_time":"50"}}}}
        \\{{"package_path":"{s}/Never/3.0"}}
        \\
    , .{ modules, software, software, software }));
    return .{ .software = software, .modules = modules, .xalt = xalt, .lmod = lmod, .mixed = mixed };
}

test "usage lists active and unused software" {
    var fx = try harness.Fixture.init("usage");
    defer fx.deinit();
    const t = try tree(&fx);
    const sorted = "Bar/2.0\nFoo/1.0\nNever/3.0\nOld/1.0";
    const mixed = try fx.run(&.{ "usage", "--software", t.software, "--modules", t.modules, "--active", t.mixed });
    try harness.expectOut(mixed, sorted);
    const active = try fx.run(&.{ "usage", "--software", t.software, "--modules", t.modules, "--active", t.xalt, t.lmod });
    try harness.expectOut(active, sorted);

    const relative = try fx.runWith(&.{ "usage", "--software", "software", "--modules", "modules", "--since", "100", "--active", "xalt.json", "lmod.log" }, .{ .cwd = fx.work });
    try harness.expectOut(relative, "Bar/2.0\nFoo/1.0");

    try harness.symlink("software", try fx.path("software-link"));
    try harness.symlink("modules", try fx.path("modules-link"));
    const linked = try fx.run(&.{ "usage", "--software", try fx.path("software-link"), "--modules", try fx.path("modules-link"), "--since", "100", "--active", t.xalt, t.lmod });
    try harness.expectOut(linked, "Bar/2.0\nFoo/1.0");

    const since = try fx.run(&.{ "usage", try fx.fmt("--software={s}", .{t.software}), try fx.fmt("--modules={s}", .{t.modules}), "--since", "100", "--active", t.xalt, t.lmod });
    try harness.expectOut(since, "Bar/2.0\nFoo/1.0");
    const unused = try fx.run(&.{ "usage", "--software", t.software, "--modules", t.modules, "--since=100", "--unused", t.xalt, t.lmod });
    try harness.expectOut(unused, "Never/3.0\nOld/1.0");
    const all = try fx.run(&.{ "usage", "--software", t.software, "--modules", t.modules, "--since=100", t.xalt, t.lmod });
    try std.testing.expectEqual(@as(usize, 2), harness.countPrefix(all.stdout, "active "));
    try std.testing.expectEqual(@as(usize, 2), harness.countPrefix(all.stdout, "unused "));

    const json = try fx.run(&.{ "usage", "--software", t.software, "--modules", t.modules, "--since=100", "--active", "--json", t.xalt, t.lmod });
    try harness.expectCode(json, 0);
    const doc = try fx.json(json.stdout);
    try harness.expectInt(try harness.get(doc, "schema_version"), 1);
    try harness.expectStr(try harness.get(doc, "kind"), "usage");
    try harness.expectStr(try harness.get(doc, "selection"), "active");
    try harness.expectStr(try harness.get(doc, "since"), "100");
    const packages = try harness.get(doc, "packages");
    try std.testing.expectEqual(@as(usize, 2), packages.array.items.len);
    try harness.expectStr(try harness.get(try harness.at(packages, 0), "module"), "Bar/2.0");
    try harness.expectStr(try harness.get(try harness.at(packages, 1), "module"), "Foo/1.0");
    for (packages.array.items) |pkg| {
        try harness.expectBool(try harness.get(pkg, "active"), true);
        try harness.expectInt(try harness.get(pkg, "hits"), 1);
    }

    const both = try fx.run(&.{ "usage", "--software", t.software, "--modules", t.modules, "--unused", "--active", t.lmod });
    try harness.expectCode(both, 2);
    try harness.expectErr(both, "eb-keep-logs: usage takes --unused or --active, not both");

    const null_file = try fx.write("null-usert.json", try fx.fmt("{{\"userT\":null,\"resultT\":{{\"exec_path\":\"{s}/Foo/1.0/bin/foo\",\"build_epoch\":\"250\"}}}}\n", .{t.software}));
    const null_run = try fx.run(&.{ "usage", "--software", t.software, "--modules", t.modules, "--json", null_file });
    const null_doc = try fx.json(null_run.stdout);
    var foo: ?harness.Value = null;
    for ((try harness.get(null_doc, "packages")).array.items) |pkg| {
        if (std.mem.eql(u8, try harness.str(try harness.get(pkg, "module")), "Foo/1.0")) foo = pkg;
    }
    const found = foo orelse return error.TestExpectedField;
    try harness.expectBool(try harness.get(found, "active"), true);
    try harness.expectInt(try harness.get(found, "hits"), 1);
    try harness.expectStr(try harness.get(found, "last"), "250");

    if (!harness.isRoot()) {
        _ = try fx.mkdir("sw-perm/Readable/1.0");
        _ = try fx.mkdir("sw-perm/Blocked/1.0");
        try harness.chmod(try fx.path("sw-perm/Blocked"), 0);
        const perm = try fx.run(&.{ "usage", "--software", try fx.path("sw-perm"), "--modules", t.modules, "--json", t.xalt });
        try harness.chmod(try fx.path("sw-perm/Blocked"), 0o755);
        var warned: usize = 0;
        var it = harness.lines(perm.stderr);
        while (it.next()) |line| {
            if (std.mem.indexOf(u8, line, "cannot open SOFTWARE ") != null and std.mem.indexOf(u8, line, "/Blocked") != null) warned += 1;
        }
        try std.testing.expectEqual(@as(u8, 0), perm.code);
        try std.testing.expectEqual(@as(usize, 1), warned);
        const perm_doc = try fx.json(perm.stdout);
        const listed = try harness.get(perm_doc, "packages");
        try std.testing.expectEqual(@as(usize, 1), listed.array.items.len);
        try harness.expectStr(try harness.get(try harness.at(listed, 0), "module"), "Readable/1.0");
    }

    const garbage = try fx.write("garbage.txt", "not json or lmod\n");
    const bad = try fx.run(&.{ "usage", "--software", t.software, "--modules", t.modules, "--json", garbage });
    try harness.expectCode(bad, 2);
    try std.testing.expectEqual(@as(usize, 1), harness.countContaining(bad.stderr, "garbage.txt"));
}
