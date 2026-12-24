//! Uses under an install prefix, from XALT and Lmod records.

const std = @import("std");
const harness = @import("harness.zig");

const prefix = "/opt/install/pkg-1.0";

test "used lists runs, libraries, links, packages and module loads under a prefix" {
    var fx = try harness.Fixture.init("used");
    defer fx.deinit();
    const xalt = try fx.write("xalt.json",
        \\{"userT":{"user":"faheymr","exec_path":"/opt/install/pkg-1.0/bin/hello","syshost":"n1","start_time":"100"}}
        \\{"userT":{"user":"ada","exec_path":"/usr/bin/python","syshost":"n2","start_time":"50"},"libA":[["/opt/install/pkg-1.0/lib/libfoo.so","0"]]}
        \\{"resultT":{"exec_path":"/opt/install/pkg-1.0/bin/wrapped","build_user":"bob","build_epoch":"200"},"linkA":[["/opt/install/pkg-1.0/lib/liblink.so","0"]]}
        \\{"package_path":"/opt/install/pkg-1.0/extra/R/bar","package_name":"bar"}
        \\
    );
    const out = try fx.run(&.{ "used", "--prefix", prefix, xalt });
    try harness.expectCode(out, 0);
    try std.testing.expectEqual(@as(usize, 1), harness.countContaining(out.stdout, " kind=run "));
    try std.testing.expectEqual(@as(usize, 1), harness.countContaining(out.stdout, "kind=run-lib"));
    try std.testing.expectEqual(@as(usize, 1), harness.countContaining(out.stdout, "path=/opt/install/pkg-1.0/bin/wrapped kind=link"));
    try std.testing.expectEqual(@as(usize, 1), harness.countContaining(out.stdout, "liblink.so kind=link"));
    try std.testing.expectEqual(@as(usize, 1), harness.countContaining(out.stdout, "kind=pkg"));
    try std.testing.expectEqual(@as(usize, 0), harness.countContaining(out.stdout, "/usr/bin/python"));
    try std.testing.expectEqual(@as(usize, 0), harness.countContaining(out.stdout, "install-other"));

    const lmod = try fx.write("moduleUsage.log",
        \\user=alice module=Hello/1.0 path=/opt/install/pkg-1.0/modules/Hello host=login01 time=1.0
        \\user=bob module=Hello/1.0 path=/opt/install/pkg-1.0/modules/Hello host=login02 time=3.0
        \\
    );
    const loads = try fx.run(&.{ "used", "--prefix", prefix, lmod });
    try harness.expectCode(loads, 0);
    try harness.expectOut(loads, "path=/opt/install/pkg-1.0/modules/Hello kind=module-load last=3.0 count=2");

    const empty = try fx.write("empty.json", "");
    const nothing = try fx.run(&.{ "used", "--prefix", prefix, empty });
    try harness.expectOut(nothing, try fx.fmt("nothing under {s}", .{prefix}));

    const exact_file = try fx.write("prefix-exact.json", "{\"package_path\":\"/opt/install/pkg-1.0\"}\n");
    const slashed = try fx.fmt("{s}/", .{prefix});
    const exact = try fx.run(&.{ "used", "--prefix", slashed, exact_file });
    try harness.expectOut(exact, try fx.fmt("path={s} kind=pkg last= count=1", .{prefix}));
    const seen = try fx.run(&.{ "used", "--prefix", slashed, exact_file, "--require-none" });
    try harness.expectCode(seen, 2);
    const hits = try fx.run(&.{ "used", "--prefix", prefix, xalt, "--require-none" });
    try harness.expectCode(hits, 2);
    const quiet = try fx.run(&.{ "used", "--prefix", prefix, empty, "--require-none" });
    try harness.expectCode(quiet, 0);

    const json = try fx.run(&.{ "used", "--prefix", prefix, "--json", xalt });
    try harness.expectCode(json, 0);
    const doc = try fx.json(json.stdout);
    try harness.expectInt(try harness.get(doc, "schema_version"), 1);
    try harness.expectStr(try harness.get(doc, "prefix"), prefix);
    try std.testing.expect((try harness.get(doc, "uses")).array.items.len >= 5);

    const bad = try fx.write("bad.json", "{\"userT\":{\"exec_path\":\"/opt/install/pkg-1.0/bin/x\"}");
    const truncated = try fx.run(&.{ "used", "--prefix", prefix, bad });
    try harness.expectCode(truncated, 2);
    try harness.expectErr(truncated, try fx.fmt("eb-keep-logs: used: {s} is not XALT run JSON", .{bad}));
    const refused = try fx.run(&.{ "used", xalt });
    try harness.expectCode(refused, 2);
    try harness.expectErr(refused, "eb-keep-logs: used needs --prefix");
}
