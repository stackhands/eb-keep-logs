//! Opt-in recipe and date filtering in failures, why and history.

const std = @import("std");
const harness = @import("harness.zig");

const logs = "tests/fixtures/build-logs";

fn refused(fx: *harness.Fixture, message: []const u8, args: []const []const u8) !void {
    const run = try fx.run(args);
    try harness.expectCode(run, 2);
    try harness.expectErr(run, try fx.fmt("eb-keep-logs: {s}", .{message}));
}

test "failures lists the fixture corpus and filters by date, package and target" {
    var fx = try harness.Fixture.init("failures");
    defer fx.deinit();
    const all = try fx.run(&.{ "failures", "--root", logs });
    try std.testing.expectEqualStrings(logs ++ ": 8 failed builds in 7 runs", harness.lineAt(all.stdout, 0));
    try std.testing.expectEqualStrings("fetch patch - configure build build sanitycheck test ", try harness.table(fx.a, all.stdout, 3, &.{2}, " ", true));

    const span = try fx.run(&.{ "failures", "--root", logs, "--since", "20261117_040615", "--until", "20261117_041222" });
    try std.testing.expectEqualStrings(logs ++ ": 4 failed builds in 3 runs", harness.lineAt(span.stdout, 0));
    try std.testing.expectEqualStrings("20261117_040615 20261117_040928 20261117_041222 20261117_041222 ", try harness.table(fx.a, span.stdout, 3, &.{0}, " ", true));

    const pkg = try fx.run(&.{ "failures", "--root", logs, "--package", "hello-2.12.1-GCCcore-13.3.0" });
    try std.testing.expectEqualStrings(logs ++ ": 1 failed build in 1 run", harness.lineAt(pkg.stdout, 0));
    try std.testing.expectEqualStrings("20261117_041222  sapphirerapids  sanitycheck  2m54s     hello-2.12.1-GCCcore-13.3.0", harness.lastLine(pkg.stdout));
    const module = try fx.run(&.{ "failures", "--root", logs, "--package", "hello/2.12.1-GCCcore-13.3.0" });
    try harness.expectOut(module, pkg.stdout);

    const generic = try fx.run(&.{ "failures", "--root", logs, "--target", "generic" });
    try harness.expectOut(generic, logs ++ ": 0 failed builds in 0 runs");
    const future = try fx.run(&.{ "failures", "--root", logs, "--since", "2026-11-18" });
    try harness.expectOut(future, logs ++ ": 0 failed builds in 0 runs");
}

test "failures filters a tree of more than one recipe" {
    var fx = try harness.Fixture.init("failures-tree");
    defer fx.deinit();
    _ = try fx.mkdir("tree/20261110_010000/zen4");
    _ = try fx.mkdir("tree/20261112_120000/zen4");
    _ = try fx.mkdir("tree/20261115_080000/zen4");
    _ = try fx.write("tree/20261110_010000/zen4/OpenMPI-5.0.stdout.log", "== FAILED: Installation ended unsuccessfully: bad configure (took 10 secs)\n");
    _ = try fx.write("tree/20261112_120000/zen4/OpenMPI-5.0.stdout.log", "== COMPLETED: Installation ended successfully (took 5 secs)\n");
    _ = try fx.write("tree/20261112_120000/zen4/GROMACS-2024.1.stdout.log", "== FAILED: Installation ended unsuccessfully: bad test (took 20 secs)\n");
    _ = try fx.write("tree/20261115_080000/zen4/OpenMPI-5.0.stdout.log", "== FAILED: Installation ended unsuccessfully: bad build (took 30 secs)\n");
    const root = try fx.path("tree");
    const dated = try fx.run(&.{ "failures", "--root", root, "--since", "20261111", "--until", "2026-11-14" });
    try std.testing.expectEqualStrings("20261112_120000 GROMACS-2024.1", try harness.table(fx.a, dated.stdout, 3, &.{ 0, 4 }, " ", false));
    const recipe = try fx.run(&.{ "failures", "--root", root, "--package", "OpenMPI" });
    try std.testing.expectEqualStrings("20261110_010000 OpenMPI-5.0;20261115_080000 OpenMPI-5.0;", try harness.table(fx.a, recipe.stdout, 3, &.{ 0, 4 }, ";", true));

    const json = try fx.run(&.{ "failures", "--root", root, "--package", "OpenMPI", "--since", "2026-11-12", "--json" });
    try harness.expectCode(json, 0);
    const doc = try fx.json(json.stdout);
    try harness.expectInt(try harness.get(doc, "schema_version"), 1);
    try harness.expectStr(try harness.get(doc, "kind"), "failures");
    try harness.expectStr(try harness.get(doc, "package"), "OpenMPI");
    try harness.expectStr(try harness.get(doc, "since"), "2026-11-12");
    try harness.expectNull(try harness.get(doc, "until"));
    const counts = try harness.get(doc, "counts");
    try std.testing.expectEqual(@as(usize, 2), (try harness.obj(counts)).count());
    try harness.expectInt(try harness.get(counts, "runs"), 1);
    try harness.expectInt(try harness.get(counts, "failed"), 1);
    const failures = try harness.get(doc, "failures");
    try std.testing.expectEqual(@as(usize, 1), failures.array.items.len);
    const row = try harness.at(failures, 0);
    try harness.expectStr(try harness.get(row, "run"), "20261115_080000");
    try harness.expectStr(try harness.get(row, "target"), "zen4");
    try harness.expectStr(try harness.get(row, "name"), "OpenMPI-5.0");
    try harness.expectInt(try harness.get(row, "duration_s"), 30);
}

test "why and history accept package and date filters" {
    var fx = try harness.Fixture.init("failures-filters");
    defer fx.deinit();
    const why_pkg = try fx.run(&.{ "why", "--root", logs, "20261117_041222", "--package", "hello-2.12.1-GCCcore-14.2.0", "--json" });
    const doc = try fx.json(why_pkg.stdout);
    const counts = try harness.get(doc, "counts");
    try std.testing.expectEqual(@as(usize, 3), (try harness.obj(counts)).count());
    try harness.expectInt(try harness.get(counts, "success"), 1);
    try harness.expectInt(try harness.get(counts, "failed"), 1);
    try harness.expectInt(try harness.get(counts, "unknown"), 0);
    const failures = try harness.get(doc, "failures");
    try std.testing.expectEqual(@as(usize, 1), failures.array.items.len);
    try harness.expectStr(try harness.get(try harness.at(failures, 0), "name"), "hello-2.12.1-GCCcore-14.2.0");

    const why_date = try fx.run(&.{ "why", "--root", logs, "--until", "20261117_040615" });
    try std.testing.expectEqualStrings(logs ++ "/20261117_040615: 1 failed build of 1", harness.lineAt(why_date.stdout, 0));

    const hist = try fx.run(&.{ "history", "hello", "--root", logs, "--since", "20261117_040615", "--until", "20261117_042207", "--failed" });
    try std.testing.expectEqualStrings("hello: 4 builds under " ++ logs ++ ": 0 succeeded, 4 failed", harness.lineAt(hist.stdout, 0));
    try std.testing.expectEqualStrings("20261117_040615 failed;20261117_040928 failed;20261117_041222 failed;20261117_041222 failed;", try harness.table(fx.a, hist.stdout, 3, &.{ 0, 2 }, ";", true));
}

test "failures, why and history refuse a bad filter and failures help names a run" {
    var fx = try harness.Fixture.init("failures-refuse");
    defer fx.deinit();
    try refused(&fx, "--since needs YYYY-MM-DD, YYYYMMDD, or YYYYMMDD_HHMMSS", &.{ "failures", "--root", logs, "--since", "2026-02-29" });
    try refused(&fx, "--until must not be earlier than --since", &.{ "failures", "--root", logs, "--since", "2026-11-18", "--until", "2026-11-17" });
    try refused(&fx, "--package needs a package", &.{ "failures", "--root", logs, "--package=" });
    try refused(&fx, "failures takes no positional argument, got 'extra'", &.{ "failures", "extra" });
    try refused(&fx, "why takes RUN or --since/--until, not both", &.{ "why", logs ++ "/20261117_040615", "--since", "2026-11-17" });
    try refused(&fx, "no run under " ++ logs ++ " matches the date range", &.{ "why", "--root", logs, "--since", "2026-11-18" });
    try refused(&fx, "--until must not be earlier than --since", &.{ "history", "hello", "--root", logs, "--since", "2026-11-18", "--until", "2026-11-17" });

    const help = try fx.run(&.{ "failures", "--help" });
    try harness.expectCode(help, 0);
    try harness.expectErr(help, "");
    try std.testing.expectEqual(@as(usize, 1), harness.countContaining(help.stdout, "YYYYMMDD_HHMMSS"));
}
