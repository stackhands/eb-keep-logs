//! why and history, on the kept logs of real EasyBuild failures.

const std = @import("std");
const harness = @import("harness.zig");

const logs = "tests/fixtures/build-logs";
const b = "hello-2.12.1-GCCcore-14.2.0";
const s = "sapphirerapids/" ++ b;

fn same(line: []const u8) []const u8 {
    return line;
}

fn failedRow(line: []const u8) bool {
    const sp = std.mem.indexOfScalar(u8, line, ' ') orelse return false;
    if (sp == 0) return false;
    const rest = line[sp..];
    return std.mem.startsWith(u8, rest, " failed in ") or std.mem.startsWith(u8, rest, " failed before ");
}

fn failedLoose(line: []const u8) bool {
    const sp = std.mem.indexOfScalar(u8, line, ' ') orelse return false;
    if (sp == 0) return false;
    return std.mem.startsWith(u8, line[sp..], " failed ");
}

fn logLine(line: []const u8) ?[]const u8 {
    const label = "  log:";
    if (!std.mem.startsWith(u8, line, label)) return null;
    return std.mem.trimStart(u8, line[label.len..], " ");
}

fn errorLine(line: []const u8) ?[]const u8 {
    const p = "    > ";
    if (!std.mem.startsWith(u8, line, p)) return null;
    var i: usize = p.len;
    while (i < line.len and std.ascii.isDigit(line[i])) i += 1;
    const mid = " | ";
    if (!std.mem.startsWith(u8, line[i..], mid)) return null;
    return line[i + mid.len ..];
}

fn easyBuildLoose(line: []const u8) ?[]const u8 {
    const label = "  EasyBuild:";
    if (!std.mem.startsWith(u8, line, label)) return null;
    return std.mem.trimStart(u8, line[label.len..], " ");
}

fn easyBuildTight(line: []const u8) ?[]const u8 {
    const label = "  EasyBuild:  ";
    if (!std.mem.startsWith(u8, line, label)) return null;
    return line[label.len..];
}

fn easyconfigLine(line: []const u8) ?[]const u8 {
    const label = "  easyconfig:";
    if (!std.mem.startsWith(u8, line, label)) return null;
    return std.mem.trimStart(u8, line[label.len..], " ");
}

fn caretLine(line: []const u8) ?[]const u8 {
    const label = "    > ";
    if (!std.mem.startsWith(u8, line, label)) return null;
    return line[label.len..];
}

fn collect(a: std.mem.Allocator, text: []const u8, pick: *const fn ([]const u8) ?[]const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var any = false;
    var it = harness.lines(text);
    while (it.next()) |line| {
        const got = pick(line) orelse continue;
        if (any) try out.append(a, '\n');
        any = true;
        try out.appendSlice(a, got);
    }
    return out.items;
}

fn replace(a: std.mem.Allocator, text: []const u8, needle: []const u8, with: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var rest = text;
    while (std.mem.indexOf(u8, rest, needle)) |i| {
        try out.appendSlice(a, rest[0..i]);
        try out.appendSlice(a, with);
        rest = rest[i + needle.len ..];
    }
    try out.appendSlice(a, rest);
    return out.items;
}

fn gzipPad(fx: *harness.Fixture, plain: []const u8, pad: usize) ![]u8 {
    var aw: std.Io.Writer.Allocating = try .initCapacity(fx.a, plain.len + 64);
    const window = try fx.a.alloc(u8, std.compress.flate.max_window_len);
    var c = try std.compress.flate.Compress.init(&aw.writer, window, .gzip, .best);
    try c.writer.writeAll(plain);
    try c.finish();
    const body = aw.written();
    const out = try fx.a.alloc(u8, body.len + pad);
    @memcpy(out[0..body.len], body);
    @memset(out[body.len..], 0);
    return out;
}

fn refused(fx: *harness.Fixture, message: []const u8, args: []const []const u8) !void {
    const run = try fx.run(args);
    try harness.expectCode(run, 2);
    try harness.expectErr(run, try fx.fmt("eb-keep-logs: {s}", .{message}));
}

fn helpOk(fx: *harness.Fixture, args: []const []const u8) !void {
    const run = try fx.run(args);
    try harness.expectCode(run, 0);
    try harness.expectErr(run, "");
    try std.testing.expectEqual(@as(usize, 1), harness.countContaining(run.stdout, "YYYYMMDD_HHMMSS"));
}

test "why names what failed, where, and the error line" {
    var fx = try harness.Fixture.init("why-rows");
    defer fx.deinit();
    const rows = [_]struct { run: []const u8, what: []const u8, where: []const u8, err: []const u8 }{
        .{
            .run = "20261117_035825",
            .what = s ++ " failed in the fetch step, after 48s",
            .where = logs ++ "/20261117_035825/" ++ s ++ ".failed.ebout.log.gz:61",
            .err = "== 2026-11-17 03:59:32,778 build_log.py:233 ERROR EasyBuild encountered an error: Checksum verification for /home/alice/sources/h/hello/hello-2.12.1.tar.gz using cf04af86dc085268c5f4470fbae49b18afbc221b78096aab842d934a76bad0ab failed. (at easybuild/framework/easyblock.py:3026 in checksum_step)",
        },
        .{
            .run = "20261117_040032",
            .what = s ++ " failed in the patch step, after 41s",
            .where = logs ++ "/20261117_040032/" ++ s ++ ".failed.ebout.log.gz:106",
            .err = "== 2026-11-17 04:01:16,936 build_log.py:233 ERROR EasyBuild encountered an error: Couldn't apply patch file /home/alice/corpus/cases/patch/hello-2.12.1_env-greeting.patch. Process exited with code 1: patching file src/hello.c",
        },
        .{
            .run = "20261117_040119",
            .what = s ++ " failed before its first step",
            .where = logs ++ "/20261117_040119/" ++ s ++ ".failed.ebout.log.gz:29",
            .err = "== 2026-11-17 04:01:22,080 build_log.py:233 ERROR EasyBuild encountered an error: Missing dependencies: libgreet/1.0-GCCcore-14.2.0 (no easyconfig file or existing module found) (at easybuild/tools/robot.py:352 in raise_error_missing_deps)",
        },
        .{
            .run = "20261117_040311",
            .what = s ++ " failed in the configure step, after 2m24s",
            .where = logs ++ "/20261117_040311/" ++ s ++ ".failed.ebout.log.gz:134",
            .err = "== 2026-11-17 04:05:39,980 build_log.py:233 ERROR EasyBuild encountered an error: shell command 'configure ...' failed with exit code 77 in configure step for hello-2.12.1-GCCcore-14.2.0.eb (at easybuild/framework/easyblock.py:5266 in run_all_steps)",
        },
        .{
            .run = "20261117_040928",
            .what = s ++ " failed in the build step, after 2m30s",
            .where = logs ++ "/20261117_040928/" ++ s ++ ".failed.ebout.log:295",
            .err = "hello.c:(.text.startup+0x4a): undefined reference to `site_greeting'",
        },
        .{
            .run = "20261117_041222",
            .what = "sapphirerapids/hello-2.12.1-GCCcore-13.3.0 failed in the sanitycheck step, after 2m54s\n" ++ s ++ " failed in the test step, after 2m33s",
            .where = logs ++ "/20261117_041222/sapphirerapids/hello-2.12.1-GCCcore-13.3.0.failed.ebout.log:258\n" ++ logs ++ "/20261117_041222/" ++ s ++ ".failed.ebout.log:209",
            .err = "== 2026-11-17 04:17:57,955 build_log.py:233 ERROR EasyBuild encountered an error: Sanity check failed: no file found at 'lib/libhello.a' in /home/alice/eessi/versions/2025.06/software/linux/x86_64/intel/sapphirerapids/software/hello/2.12.1-GCCcore-13.3.0 (at easybuild/framework/easyblock.py:4753 in _sanity_check_step)\n== 2026-11-17 04:14:59,217 build_log.py:233 ERROR EasyBuild encountered an error: shell command 'make ...' failed in test step for hello-2.12.1-GCCcore-14.2.0.eb (at easybuild/framework/easyblock.py:2829 in report_test_failure)",
        },
    };
    for (rows) |row| {
        const run = try fx.run(&.{ "why", try fx.fmt("{s}/{s}", .{ logs, row.run }) });
        try harness.expectCode(run, 0);
        const what = try harness.joinWhere(fx.a, run.stdout, failedRow, same);
        const where = try collect(fx.a, run.stdout, logLine);
        const err = try collect(fx.a, run.stdout, errorLine);
        try std.testing.expectEqualStrings(row.what, what);
        try std.testing.expectEqualStrings(row.where, where);
        try std.testing.expectEqualStrings(row.err, err);
    }
    const clean = try fx.run(&.{ "why", logs ++ "/20261117_042207" });
    try harness.expectOut(clean, logs ++ "/20261117_042207: 0 failed builds of 2");
}

test "why text and json reports match the fixtures" {
    var fx = try harness.Fixture.init("why-fixture");
    defer fx.deinit();
    const text = try fx.run(&.{ "why", logs ++ "/20261117_040615" });
    try harness.expectOut(text, try fx.read(try fx.repoPath("tests/fixtures/why/20261117_040615.txt")));
    const json = try fx.run(&.{ "why", "--json", logs ++ "/20261117_041222" });
    try harness.expectOut(json, try fx.read(try fx.repoPath("tests/fixtures/why/20261117_041222.json")));
}

test "why selects a run and a target" {
    var fx = try harness.Fixture.init("why-select");
    defer fx.deinit();
    const latest = try fx.run(&.{ "why", "--latest", "--root", logs });
    try std.testing.expectEqualStrings(logs ++ "/20261117_042207: 0 failed builds of 2", harness.lineAt(latest.stdout, 0));
    const implied = try fx.runWith(&.{"why"}, .{ .cwd = try fx.repoPath(logs) });
    try std.testing.expectEqualStrings("20261117_042207: 0 failed builds of 2", harness.lineAt(implied.stdout, 0));
    const generic = try fx.run(&.{ "why", "--latest", "--target", "generic", "--root", logs });
    try std.testing.expectEqualStrings(logs ++ "/20261117_041222: 0 failed builds of 1", harness.lineAt(generic.stdout, 0));
    const target = try fx.run(&.{ "why", "--root=" ++ logs, "--target=sapphirerapids", "20261117_041222" });
    try std.testing.expectEqualStrings(logs ++ "/20261117_041222: 2 failed builds of 2", harness.lineAt(target.stdout, 0));
}

test "why and history are unchanged once rotate compresses the logs" {
    var fx = try harness.Fixture.init("why-rotate");
    defer fx.deinit();
    const root = try fx.mkdir("rotated");
    try harness.copyTree(fx.a, try fx.repoPath(logs ++ "/20261117_041222"), try fx.path("rotated/20261117_041222"));
    const plain = try fx.run(&.{ "why", "--json", "--root", root, "20261117_041222" });
    const plain_history = try fx.run(&.{ "history", "--json", "--root", root, "hello" });
    try harness.expectCode(plain, 0);
    try harness.expectCode(plain_history, 0);
    _ = try fx.runWith(&.{ "rotate", root, "--compress-after", "1" }, .{ .env = &.{.{ "EB_KEEP_LOGS_NOW", "4102444800" }} });
    try std.testing.expectEqual(@as(usize, 0), try harness.countSuffix(fx.a, root, ".log"));
    const compressed = try fx.run(&.{ "why", "--json", "--root", root, "20261117_041222" });
    const compressed_history = try fx.run(&.{ "history", "--json", "--root", root, "hello" });
    try std.testing.expectEqualStrings(harness.chomp(plain.stdout), try replace(fx.a, harness.chomp(compressed.stdout), ".log.gz\"", ".log\""));
    try std.testing.expectEqualStrings(harness.chomp(plain_history.stdout), try replace(fx.a, harness.chomp(compressed_history.stdout), ".log.gz\"", ".log\""));
}

test "why reads a build that kept only its terminal output" {
    var fx = try harness.Fixture.init("why-stdout");
    defer fx.deinit();
    _ = try fx.mkdir("stdout/20261117_041222/sapphirerapids");
    const src = try fx.repoPath(logs ++ "/20261117_041222/sapphirerapids/hello-2.12.1-GCCcore-13.3.0.stdout.log");
    _ = try fx.write("stdout/20261117_041222/sapphirerapids/hello-2.12.1-GCCcore-13.3.0.stdout.log", try fx.read(src));
    const root = try fx.path("stdout");
    const run = try fx.run(&.{ "why", "--root", root, "20261117_041222" });
    try std.testing.expectEqualStrings("sapphirerapids/hello-2.12.1-GCCcore-13.3.0 failed in the sanitycheck step, after 2m54s", try harness.joinWhere(fx.a, run.stdout, failedLoose, same));
    try std.testing.expectEqualStrings("Sanity check failed: no file found at 'lib/libhello.a' in /home/alice/eessi/versions/2025.06/software/linux/x86_64/intel/sapphirerapids/software/hello/2.12.1-GCCcore-13.3.0", try collect(fx.a, run.stdout, easyBuildLoose));
    try std.testing.expectEqualStrings("181 | == FAILED: Installation ended unsuccessfully: Sanity check failed: no file found", try collect(fx.a, run.stdout, caretLine));
    try std.testing.expectEqualStrings("/home/alice/corpus/cases/sanity/hello-2.12.1-GCCcore-13.3.0.eb", try collect(fx.a, run.stdout, easyconfigLine));
}

test "why reads builds kept in the run directory itself" {
    var fx = try harness.Fixture.init("why-flat");
    defer fx.deinit();
    _ = try fx.mkdir("flat/20261117_040615/easybuild-logs");
    try harness.copyFiles(fx.a, try fx.repoPath(logs ++ "/20261117_040615/sapphirerapids"), try fx.path("flat/20261117_040615"));
    const root = try fx.path("flat");
    const run = try fx.run(&.{ "why", "--root", root, "20261117_040615" });
    try std.testing.expectEqualStrings(b ++ " failed in the build step, after 3m06s", try harness.joinWhere(fx.a, run.stdout, failedLoose, same));
    try std.testing.expectEqualStrings(try fx.fmt("{s}/20261117_040615/{s}.failed.ebout.log:291", .{ root, b }), try collect(fx.a, run.stdout, logLine));
    const json = try fx.run(&.{ "why", "--json", "--root", root, "20261117_040615" });
    try harness.expectHas(json.stdout, "\"target\":null");
}

test "why lists a build whose log cannot be read" {
    var fx = try harness.Fixture.init("why-broken");
    defer fx.deinit();
    _ = try fx.mkdir("broken/20261117_050000/node1");
    _ = try fx.write("broken/20261117_050000/node1/" ++ b ++ ".failed.ebout.log.gz", "not gzip");
    const root = try fx.path("broken");
    const run = try fx.run(&.{ "why", "--root", root, "20261117_050000" });
    try harness.expectCode(run, 0);
    try harness.expectErr(run, try fx.fmt("eb-keep-logs: cannot read {s}/20261117_050000/node1/{s}.failed.ebout.log.gz: BadGzip", .{ root, b }));
    try std.testing.expectEqualStrings(try fx.fmt("{s}/20261117_050000/node1/{s}.failed.ebout.log.gz (no error recorded)", .{ root, b }), try collect(fx.a, run.stdout, logLine));
    _ = try fx.mkdir("broken/20261117_050000/node2");
    _ = try fx.write("broken/20261117_050000/node2/" ++ b ++ ".stdout.log", "== building...");
    const json = try fx.run(&.{ "why", "--json", "--root", root, "20261117_050000" });
    try harness.expectHas(json.stdout, "\"counts\":{\"success\":0,\"failed\":1,\"unknown\":1}");
}

test "history lists every kept build and accepts a module name" {
    var fx = try harness.Fixture.init("history-list");
    defer fx.deinit();
    const text = try fx.run(&.{ "history", "hello", "--root", logs });
    try harness.expectOut(text, try fx.read(try fx.repoPath("tests/fixtures/why/history-hello.txt")));
    const json = try fx.run(&.{ "history", "--json", "--root", logs, "hello-2.12.1-GCCcore-13.3.0" });
    try harness.expectOut(json, try fx.read(try fx.repoPath("tests/fixtures/why/history-hello-2.12.1-GCCcore-13.3.0.json")));
    const module = try fx.run(&.{ "history", "hello/2.12.1-GCCcore-13.3.0", "--root", logs });
    const easyconfig = try fx.run(&.{ "history", "hello-2.12.1-GCCcore-13.3.0", "--root", logs });
    try std.testing.expectEqualStrings(harness.dropFirst(module.stdout), harness.dropFirst(easyconfig.stdout));
    const prefix = try fx.run(&.{ "history", "hell", "--root", logs });
    try harness.expectOut(prefix, try fx.fmt("hell: 0 builds under {s}", .{logs}));
    const target = try fx.run(&.{ "history", "--target=generic", "--root=" ++ logs, "hello" });
    try std.testing.expectEqualStrings("20261117_041222  generic  success  2m50s     hello-2.12.1-GCCcore-14.2.0", harness.lastLine(target.stdout));
    const here = try fx.runWith(&.{ "history", "hello" }, .{ .cwd = try fx.repoPath(logs) });
    try std.testing.expectEqualStrings("hello: 11 builds under .: 3 succeeded, 8 failed", harness.lineAt(here.stdout, 0));
}

test "history --slowest lists the slowest recorded durations" {
    var fx = try harness.Fixture.init("history-slowest");
    defer fx.deinit();
    const text = try fx.run(&.{ "history", "hello", "--root", logs, "--slowest", "3" });
    try harness.expectCode(text, 0);
    try harness.expectErr(text, "");
    try harness.expectOut(text,
        \\hello: 3 slowest builds under tests/fixtures/build-logs: 1 succeeded, 2 failed
        \\
        \\RUN              TARGET          OUTCOME  DURATION  NAME
        \\20261117_040615  sapphirerapids  failed   3m06s     hello-2.12.1-GCCcore-14.2.0
        \\20261117_041222  sapphirerapids  failed   2m54s     hello-2.12.1-GCCcore-13.3.0
        \\20261117_042207  sapphirerapids  success  2m52s     hello-2.12.1-GCCcore-14.2.0
    );
    const wide = try fx.run(&.{ "history", "hello", "--root", logs, "--slowest=20" });
    try harness.expectCode(wide, 0);
    try harness.expectErr(wide, "");
    try harness.expectOut(wide,
        \\hello: 10 slowest builds under tests/fixtures/build-logs: 3 succeeded, 7 failed
        \\
        \\RUN              TARGET          OUTCOME  DURATION  NAME
        \\20261117_040615  sapphirerapids  failed   3m06s     hello-2.12.1-GCCcore-14.2.0
        \\20261117_041222  sapphirerapids  failed   2m54s     hello-2.12.1-GCCcore-13.3.0
        \\20261117_042207  sapphirerapids  success  2m52s     hello-2.12.1-GCCcore-14.2.0
        \\20261117_041222  generic         success  2m50s     hello-2.12.1-GCCcore-14.2.0
        \\20261117_042207  sapphirerapids  success  2m40s     hello-2.12.1-GCCcore-13.3.0
        \\20261117_041222  sapphirerapids  failed   2m33s     hello-2.12.1-GCCcore-14.2.0
        \\20261117_040928  sapphirerapids  failed   2m30s     hello-2.12.1-GCCcore-14.2.0
        \\20261117_040311  sapphirerapids  failed   2m24s     hello-2.12.1-GCCcore-14.2.0
        \\20261117_035825  sapphirerapids  failed   48s       hello-2.12.1-GCCcore-14.2.0
        \\20261117_040032  sapphirerapids  failed   41s       hello-2.12.1-GCCcore-14.2.0
    );
    try std.testing.expect(std.mem.indexOf(u8, wide.stdout, "20261117_040119") == null);
    const wide_json = try fx.run(&.{ "history", "--json", "hello", "--root", logs, "--slowest", "20" });
    try harness.expectCode(wide_json, 0);
    const wide_doc = try fx.json(wide_json.stdout);
    try harness.expectInt(try harness.get(wide_doc, "slowest"), 20);
    const wide_builds = try harness.get(wide_doc, "builds");
    try std.testing.expectEqual(@as(usize, 10), wide_builds.array.items.len);
    try harness.expectInt(try harness.get(try harness.at(wide_builds, 0), "duration_s"), 186);
    try harness.expectInt(try harness.get(try harness.at(wide_builds, 9), "duration_s"), 41);
    const none = try fx.run(&.{ "history", "hello", "--root", logs, "--slowest", "0" });
    try harness.expectOut(none, "hello: 0 slowest builds under tests/fixtures/build-logs");
    const failed = try fx.run(&.{ "history", "--failed", "--slowest", "1", "--root", logs, "hello" });
    try std.testing.expectEqualStrings("20261117_040615  sapphirerapids  failed   3m06s     hello-2.12.1-GCCcore-14.2.0", harness.lastLine(failed.stdout));
    const json = try fx.run(&.{ "history", "--json", "--slowest", "3", "--root", logs, "hello" });
    try harness.expectCode(json, 0);
    const doc = try fx.json(json.stdout);
    try harness.expectStr(try harness.get(doc, "kind"), "history-slowest");
    try harness.expectInt(try harness.get(doc, "schema_version"), 1);
    try harness.expectInt(try harness.get(doc, "slowest"), 3);
    const builds = try harness.get(doc, "builds");
    try std.testing.expectEqual(@as(usize, 3), builds.array.items.len);
    try harness.expectInt(try harness.get(try harness.at(builds, 0), "duration_s"), 186);
    try harness.expectInt(try harness.get(try harness.at(builds, 1), "duration_s"), 174);
    try harness.expectInt(try harness.get(try harness.at(builds, 2), "duration_s"), 172);
    const plain = try fx.run(&.{ "history", "hello", "--root", logs });
    try harness.expectOut(plain, try fx.read(try fx.repoPath("tests/fixtures/why/history-hello.txt")));
}

test "history --slowest ranks only the builds the other filters keep" {
    var fx = try harness.Fixture.init("history-slowest-filters");
    defer fx.deinit();
    const filtered = try fx.run(&.{ "history", "hello", "--root", logs, "--target", "sapphirerapids", "--since", "20261117_041222", "--until", "20261117_042207", "--failed", "--slowest", "5" });
    try harness.expectCode(filtered, 0);
    try harness.expectErr(filtered, "");
    try harness.expectOut(filtered,
        \\hello: 2 slowest builds under tests/fixtures/build-logs: 0 succeeded, 2 failed
        \\
        \\RUN              TARGET          OUTCOME  DURATION  NAME
        \\20261117_041222  sapphirerapids  failed   2m54s     hello-2.12.1-GCCcore-13.3.0
        \\20261117_041222  sapphirerapids  failed   2m33s     hello-2.12.1-GCCcore-14.2.0
    );
    try std.testing.expect(std.mem.indexOf(u8, filtered.stdout, "20261117_040615") == null);
    try std.testing.expect(std.mem.indexOf(u8, filtered.stdout, "generic") == null);
    try std.testing.expect(std.mem.indexOf(u8, filtered.stdout, "2m52s") == null);
    const wide = try fx.run(&.{ "history", "hello", "--root", logs, "--target=sapphirerapids", "--since=20261117_041222", "--until=20261117_042207", "--failed", "--slowest=20" });
    try harness.expectOut(wide, harness.chomp(filtered.stdout));
    const json = try fx.run(&.{ "history", "--json", "--slowest", "5", "--target", "sapphirerapids", "--since", "20261117_041222", "--until", "20261117_042207", "--failed", "--root", logs, "hello" });
    const doc = try fx.json(json.stdout);
    try harness.expectInt(try harness.get(doc, "schema_version"), 1);
    try harness.expectInt(try harness.get(doc, "slowest"), 5);
    const builds = try harness.get(doc, "builds");
    try std.testing.expectEqual(@as(usize, 2), builds.array.items.len);
    try harness.expectInt(try harness.get(try harness.at(builds, 0), "duration_s"), 174);
    try harness.expectInt(try harness.get(try harness.at(builds, 1), "duration_s"), 153);
    try harness.expectStr(try harness.get(try harness.at(builds, 0), "outcome"), "failed");
    try harness.expectStr(try harness.get(try harness.at(builds, 1), "name"), "hello-2.12.1-GCCcore-14.2.0");
}

test "history names a build kept in the run directory and an unread session log" {
    var fx = try harness.Fixture.init("history-flat");
    defer fx.deinit();
    _ = try fx.mkdir("flat/20261117_040615/easybuild-logs");
    try harness.copyFiles(fx.a, try fx.repoPath(logs ++ "/20261117_040615/sapphirerapids"), try fx.path("flat/20261117_040615"));
    const flat = try fx.path("flat");
    const row = try fx.run(&.{ "history", "hello", "--root", flat });
    try std.testing.expectEqualStrings("20261117_040615  -       failed   3m06s     " ++ b, harness.lastLine(row.stdout));

    _ = try fx.mkdir("broken/20261117_050000/node1");
    _ = try fx.write("broken/20261117_050000/node1/" ++ b ++ ".failed.ebout.log.gz", "not gzip");
    _ = try fx.mkdir("broken/20261117_050000/node2");
    _ = try fx.write("broken/20261117_050000/node2/" ++ b ++ ".stdout.log", "== building...");
    const root = try fx.path("broken");
    const unread = try fx.run(&.{ "history", "hello", "--root", root });
    try harness.expectCode(unread, 0);
    try harness.expectErr(unread, "");
    try harness.expectOut(unread, try fx.fmt("hello: 2 builds under {s}: 0 succeeded, 1 failed, 1 unknown\n\nRUN              TARGET  OUTCOME  DURATION  NAME\n20261117_050000  node1   failed   -         {s}\n20261117_050000  node2   unknown  -         {s}", .{ root, b, b }));
}

test "history reads a coloured error and a gzip member followed by zero bytes" {
    var fx = try harness.Fixture.init("history-colour");
    defer fx.deinit();
    _ = try fx.mkdir("colour-late/20261117_060000");
    _ = try fx.write("colour-late/20261117_060000/hello-2.12.1.stdout.log", "== COMPLETED: Installation ended successfully (took 1 sec)\n\x1b[31mERROR: late failure\x1b[0m\n");
    const late = try fx.run(&.{ "history", "hello-2.12.1", "--root", try fx.path("colour-late") });
    try std.testing.expectEqualStrings("failed", harness.field(harness.lineAt(late.stdout, 3), 2));

    _ = try fx.mkdir("colour-miss/20261117_060001");
    _ = try fx.write("colour-miss/20261117_060001/hello-2.12.1.stdout.log", "\x1b[31mERROR: Missing dependencies: libgreet/1.0\x1b[0m\n");
    const miss = try fx.run(&.{ "history", "hello-2.12.1", "--root", try fx.path("colour-miss") });
    try std.testing.expectEqualStrings("failed", harness.field(harness.lineAt(miss.stdout, 3), 2));

    const pad = try gzipPad(&fx, "== COMPLETED: Installation ended successfully (took 2 secs)\n", 16);
    _ = try fx.mkdir("padded/20261117_070000");
    _ = try fx.write("padded/20261117_070000/hello-2.12.1.stdout.log.gz", pad);
    const padded = try fx.run(&.{ "history", "hello", "--json", "--root", try fx.path("padded") });
    try harness.expectCode(padded, 0);
    try harness.expectErr(padded, "");
    const doc = try fx.json(padded.stdout);
    try harness.expectInt(try harness.get(try harness.get(doc, "counts"), "success"), 1);
    try harness.expectInt(try harness.get(try harness.get(doc, "counts"), "unknown"), 0);
    const build = try harness.at(try harness.get(doc, "builds"), 0);
    try harness.expectStr(try harness.get(build, "outcome"), "success");
    try harness.expectInt(try harness.get(build, "duration_s"), 2);
}

test "why keeps a coloured failure message and drops a coloured announcement" {
    var fx = try harness.Fixture.init("why-colour");
    defer fx.deinit();
    const wrapped = "== building...\n\x1b[31m== FAILED: Installation ended unsuccessfully: shell command 'make ...' failed\x1b[0m\nwith exit code 2 in build step for hello.eb (took 3 mins 6\nsecs)\n\x1b[1m== Results of the build can be found in the log file(s)\x1b[0m\n";
    _ = try fx.write("colour-wrap/hello-2.12.1.stdout.log", wrapped);
    const colour = try fx.run(&.{ "why", try fx.path("colour-wrap") });
    try std.testing.expectEqualStrings("shell command 'make ...' failed with exit code 2 in build step for hello.eb", try collect(fx.a, colour.stdout, easyBuildTight));

    const bare = "== building...\n\x1b[31m== FAILED: Installation ended unsuccessfully: shell command failed\x1b[0m\n\x1b[1m== Results of the build can be found in the log file(s)\x1b[0m\n";
    _ = try fx.write("colour-bare/hello-2.12.1.stdout.log", bare);
    const announced = try fx.run(&.{ "why", try fx.path("colour-bare") });
    try std.testing.expectEqualStrings("shell command failed", try collect(fx.a, announced.stdout, easyBuildTight));
}

test "why and history refuse a bad command line and accept help" {
    var fx = try harness.Fixture.init("why-refuse");
    defer fx.deinit();
    _ = try fx.mkdir("empty");
    const empty = try fx.path("empty");
    const nope = try fx.path("nope");
    try refused(&fx, "why takes one RUN", &.{ "why", "a", "b" });
    try refused(&fx, "why takes RUN or --latest, not both", &.{ "why", logs ++ "/20261117_040615", "--latest" });
    try refused(&fx, "unknown option --bogus", &.{ "why", "--bogus" });
    try refused(&fx, "--target needs a target", &.{ "why", "--target" });
    try refused(&fx, "--root needs a directory", &.{ "why", "--root=" });
    try refused(&fx, "RUN must not be empty", &.{ "why", "" });
    try refused(&fx, try fx.fmt("ROOT {s} is not a directory", .{nope}), &.{ "why", "--root", nope });
    try refused(&fx, try fx.fmt("no run under {s}; it holds no directory named YYYYMMDD_HHMMSS. Give --root the directory of the runs, or name one run", .{empty}), &.{ "why", "--root", empty });
    try refused(&fx, try fx.fmt("no run under {s} has a target nope. Give --target a directory of that run", .{logs}), &.{ "why", "--latest", "--target", "nope", "--root", logs });
    try refused(&fx, try fx.fmt("RUN {s} is not a directory", .{nope}), &.{ "why", nope });
    try refused(&fx, try fx.fmt("TARGET nope is not a directory in {s}/20261117_040615", .{logs}), &.{ "why", logs ++ "/20261117_040615", "--target", "nope" });
    try refused(&fx, "history needs PACKAGE: the easyconfig name without .eb, or NAME/VERSION", &.{ "history", "--root", logs });
    try refused(&fx, "history takes one PACKAGE", &.{ "history", "a", "b" });
    try refused(&fx, "PACKAGE must not be empty", &.{ "history", "" });
    try refused(&fx, "unknown option --latest", &.{ "history", "hello", "--latest" });
    try refused(&fx, "--target needs a target", &.{ "history", "hello", "--target" });
    try refused(&fx, "--slowest needs a count", &.{ "history", "hello", "--slowest" });
    try refused(&fx, "--slowest needs a count", &.{ "history", "hello", "--slowest=" });
    try refused(&fx, "--slowest needs a count", &.{ "history", "hello", "--slowest", "" });
    try refused(&fx, "--slowest needs a count", &.{ "history", "hello", "--slowest", "n" });
    try refused(&fx, "--slowest needs a count", &.{ "history", "hello", "--slowest", "-1" });
    try refused(&fx, "--slowest needs a count", &.{ "history", "hello", "--slowest", "999999999999999999999" });
    try refused(&fx, try fx.fmt("ROOT {s} is not a directory", .{nope}), &.{ "history", "hello", "--root", nope });
    try helpOk(&fx, &.{ "why", "--help" });
    try helpOk(&fx, &.{ "why", "-h" });
    try helpOk(&fx, &.{ "history", "--help" });
    try helpOk(&fx, &.{ "history", "-h" });
}
