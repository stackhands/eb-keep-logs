//! Build the eb-keep-logs binary and define the steps that test it.
const std = @import("std");

// A file that imports ComparatorChallenges is built with lake lean.
// Plain lean does not search the package.
fn addLakeLean(b: *std.Build, step: *std.Build.Step, pin: *std.Build.Step, file: []const u8) void {
    const run = b.addSystemCommand(&.{ "lake", "lean", file });
    run.setCwd(b.path("formal"));
    run.has_side_effects = true;
    run.step.dependOn(pin);
    run.expectExitCode(0);
    step.dependOn(&run.step);
}

fn fuzzModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, options_mod: *std.Build.Module) *std.Build.Module {
    const common = b.dependency("zig_common", .{ .target = target, .optimize = optimize });
    return b.createModule(.{
        .root_source_file = b.path("src/fuzz_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "zig_common", .module = common.module("zig_common") },
            .{ .name = "build_options", .module = options_mod },
        },
    });
}

/// Build and install eb-keep-logs, and define the test, docs, fuzz, comparator and formal steps.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{ .default_target = .{ .abi = .musl, .cpu_model = .baseline } });
    const optimize = b.standardOptimizeOption(.{ .preferred_optimize_mode = .ReleaseSafe });
    const commit = b.option([]const u8, "commit", "Commit the binary is built from") orelse "unknown";
    // Debug info carries absolute build paths; a release binary leaves it
    // out so two builds of one commit are byte-identical.
    const strip = b.option(bool, "strip", "Leave out debug info (default: on for release builds)") orelse (optimize != .debug);

    const options = b.addOptions();
    options.addOption([]const u8, "commit", commit);

    const common = b.dependency("zig_common", .{ .target = target, .optimize = optimize });
    const mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .imports = &.{
            .{ .name = "zig_common", .module = common.module("zig_common") },
            .{ .name = "build_options", .module = options.createModule() },
        },
    });
    const exe = b.addExecutable(.{ .name = "eb-keep-logs", .root_module = mod, .linkage = .static });
    b.installArtifact(exe);

    // The Zig autodoc site, into <prefix>/docs (pixi task autodoc). A compile
    // of its own: asking the installed one for docs would add -femit-docs to
    // every build of the binary.
    const doc_exe = b.addExecutable(.{ .name = "eb-keep-logs", .root_module = mod });
    const docs = b.addInstallDirectory(.{
        .source_dir = doc_exe.getEmittedDocs(),
        .install_dir = .prefix,
        .install_subdir = "docs",
    });
    b.step("docs", "Generate the API reference").dependOn(&docs.step);

    const corpus_mod = b.createModule(.{
        .root_source_file = b.path("src/fuzz_corpus_check.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    });
    const corpus_exe = b.addExecutable(.{ .name = "fuzz-corpus-check", .root_module = corpus_mod });
    const corpus_run = b.addRunArtifact(corpus_exe);
    corpus_run.setCwd(b.path("."));
    corpus_run.has_side_effects = true;
    corpus_run.expectExitCode(0);
    b.step("fuzz-corpus-check", "Refuse a binary file, a .bin or .gz name in any letter case, a directory or a symlink in src/fuzz_corpus/").dependOn(&corpus_run.step);

    const unit = b.addTest(.{ .root_module = mod });
    const unit_run = b.addRunArtifact(unit);
    unit_run.step.dependOn(&corpus_run.step);
    b.step("unit", "Run the unit tests after the corpus check").dependOn(&unit_run.step);

    // A second binary, under zig_common's own -Dtest-ops (atomic.replaceable),
    // so EB_KEEP_LOGS_TEST_KILL_AT can make it die by SIGKILL at a named step
    // of rotate and a test can see what that left behind. Never the
    // installed binary: a release build never depends on zig_common with
    // -Dtest-ops set.
    const test_common = b.dependency("zig_common", .{ .target = target, .optimize = optimize, .@"test-ops" = true });
    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .imports = &.{
            .{ .name = "zig_common", .module = test_common.module("zig_common") },
            .{ .name = "build_options", .module = options.createModule() },
        },
    });
    const test_ops_exe = b.addExecutable(.{ .name = "eb-keep-logs-test-ops", .root_module = test_mod, .linkage = .static });

    const stack_mod = b.createModule(.{
        .root_source_file = b.path("tests/cli/eb_stack_double.zig"),
        .target = target,
        .optimize = optimize,
    });
    const stack_exe = b.addExecutable(.{ .name = "eb-stack-double", .root_module = stack_mod });
    const cli_options = b.addOptions();
    cli_options.addOptionPath("tool_bin", exe.getEmittedBin());
    cli_options.addOptionPath("eb_stack_double", stack_exe.getEmittedBin());
    cli_options.addOptionPathDirectory("repo_root", b.path("."));
    const cli_mod = b.createModule(.{
        .root_source_file = b.path("tests/cli/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "build_options", .module = cli_options.createModule() },
        },
    });
    const cli_tests = b.addTest(.{ .root_module = cli_mod });
    const cli_run = b.addRunArtifact(cli_tests);
    cli_run.has_side_effects = true;
    cli_run.step.dependOn(&exe.step);
    cli_run.step.dependOn(&stack_exe.step);
    cli_run.step.dependOn(&corpus_run.step);
    cli_run.setCwd(b.path("."));
    b.step("cli", "Run the command-line tests written in Zig after the corpus check").dependOn(&cli_run.step);

    const crash_safety = b.addSystemCommand(&.{ "bash", "-c", "TOOL_BIN=\"$0\" exec bash tests/test_crash_safety.sh" });
    crash_safety.addArtifactArg(test_ops_exe);
    crash_safety.setCwd(b.path("."));
    crash_safety.expectExitCode(0);
    crash_safety.has_side_effects = true;
    crash_safety.step.dependOn(&corpus_run.step);
    b.step("crash-safety", "Run the signal and crash safety suite after the corpus check").dependOn(&crash_safety.step);

    // The shell suite, run against this binary.
    // It and the case run below run in the build root: their script
    // paths are relative, and zig build may be started in a subdirectory.
    // Both run every time, as the cache sees neither their scripts nor the
    // date and tzdata of the host, which the suite compares with.
    const suite = b.addSystemCommand(&.{ "bash", "-c", "TOOL_BIN=\"$0\" TEST_OPS_BIN=\"$1\" exec bash tests/test_eb_keep_logs.sh" });
    suite.addArtifactArg(exe);
    suite.addArtifactArg(test_ops_exe);
    suite.setCwd(b.path("."));
    suite.expectExitCode(0);
    suite.has_side_effects = true;
    suite.step.dependOn(&corpus_run.step);
    // Fixed invocations, against the expected output under tests/golden/cases.
    // The killed-mid-compress case runs the test-ops binary.
    const diff = b.addSystemCommand(&.{ "bash", "-c", "TOOL_BIN=\"$0\" TEST_OPS_BIN=\"$1\" exec bash tests/test_cases.sh" });
    diff.addArtifactArg(exe);
    diff.addArtifactArg(test_ops_exe);
    diff.setCwd(b.path("."));
    diff.expectExitCode(0);
    diff.has_side_effects = true;
    diff.step.dependOn(&corpus_run.step);
    const stable_output_test = b.addSystemCommand(&.{ "bash", "-c", "TOOL_BIN=\"$0\" exec bash tests/test_output_stability.sh" });
    stable_output_test.addArtifactArg(exe);
    stable_output_test.setCwd(b.path("."));
    stable_output_test.expectExitCode(0);
    stable_output_test.has_side_effects = true;
    stable_output_test.step.dependOn(&corpus_run.step);
    const metrics_test = b.addSystemCommand(&.{ "bash", "-c", "TOOL_BIN=\"$0\" exec bash tests/test_metrics.sh" });
    metrics_test.addArtifactArg(test_ops_exe);
    metrics_test.setCwd(b.path("."));
    metrics_test.expectExitCode(0);
    metrics_test.has_side_effects = true;
    metrics_test.step.dependOn(&corpus_run.step);
    // Fails loudly rather than skipping where strace is missing.
    const fsync_test = b.addSystemCommand(&.{ "bash", "-c", "TOOL_BIN=\"$0\" exec bash tests/test_rotate_fsync_durability.sh" });
    fsync_test.addArtifactArg(exe);
    fsync_test.setCwd(b.path("."));
    fsync_test.expectExitCode(0);
    fsync_test.has_side_effects = true;
    fsync_test.step.dependOn(&corpus_run.step);

    const formal = b.step("formal", "Check the Lean 4 proofs and the action models in formal/");
    // lean reads formal/lean-toolchain from formal/.
    // One lean --version settles that toolchain before the checks start together.
    const lean_pin = b.addSystemCommand(&.{ "lean", "--version" });
    lean_pin.setCwd(b.path("formal"));
    lean_pin.has_side_effects = true;
    lean_pin.expectExitCode(0);
    formal.dependOn(&lean_pin.step);
    const lean_good = [_][]const u8{ "HistorySlowest.lean", "OpenLogs.lean", "FollowList.lean", "CliSchema.lean", "CliHarness.lean", "RebuildSet.lean", "LifecycleGate.lean", "ModulercLine.lean", "RunsMatch.lean", "UsedPrefix.lean", "UsageSince.lean", "UsageNames.lean", "UsageTop.lean", "PendingMark.lean" };
    for (lean_good) |file| {
        const run = b.addSystemCommand(&.{ "lean", file });
        run.setCwd(b.path("formal"));
        run.has_side_effects = true;
        run.step.dependOn(&lean_pin.step);
        formal.dependOn(&run.step);
    }
    const lean_broken = [_]struct { file: []const u8, match: ?[]const u8 }{
        .{ .file = "FailuresPass-broken-width-previous.lean", .match = null },
        .{ .file = "FailuresPass-broken-width-seen.lean", .match = null },
        .{ .file = "FailuresPass-broken-failed.lean", .match = null },
        .{ .file = "FailuresPass-broken-list.lean", .match = null },
        .{ .file = "FailuresQuiet-broken.lean", .match = null },
        .{ .file = "FailureCauses-broken.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FailureCauses-broken-sum.lean", .match = "unsolved goals" },
        .{ .file = "CauseKey-broken-colour.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "CauseKey-broken-took.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "CauseKey-broken-clip.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "CauseKey-broken-order.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "CauseKey-broken-adjacent.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "CauseKey-broken-find.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "broken/ReadOnlyStaysOut.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "broken/OneName.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "broken/ReadOnlyMode.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "broken/WritableIsNoted.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "broken/ScanRecordsOnce.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "broken/GoneProcessKeepsScan.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "broken/OtherReadErrorStopsScan.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "broken/GoneKeepsLater.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "broken/FailedKeepsLater.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FollowList-broken-link.lean", .match = "Tactic `rfl` failed" },
        .{ .file = "FollowList-broken-skip.lean", .match = "Not a definitional equality" },
        .{ .file = "FollowList-broken-dir.lean", .match = "Not a definitional equality" },
        .{ .file = "FollowList-broken-lists.lean", .match = "Tactic `rfl` failed" },
        .{ .file = "FollowList-broken-calls.lean", .match = "Tactic `rfl` failed" },
        .{ .file = "FollowList-broken-absent.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FollowList-broken-closed.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "CliSchema-broken-accept.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "CliSchema-broken-type.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "CliSchema-broken-minimum.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "LifecycleGate-broken-observe.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "LifecycleGate-broken-unchecked.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "LifecycleGate-broken-dependents.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "LifecycleGate-broken-keep.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "LifecycleGate-broken-absent.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "CliHarness-broken.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "CliHarness-broken-skip.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "BundleRead-broken.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "BundleRead-broken-silent.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "RebuildSet-broken.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "RebuildSet-broken-skip.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "ModulercLine-broken-newline.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "ModulercLine-broken-raw.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "ModulercLine-broken-quote.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "LoadsRecord-broken-fields.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "LoadsRecord-broken-host.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "RunsMatch-broken-base.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "RunsMatch-broken-other.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "RunsMatch-broken-link.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "UsedPrefix-broken-slash.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "UsedPrefix-broken-neighbour.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "UsageSince-broken-old.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "UsageSince-broken-timeless.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "UsageSince-broken-both.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "UsageNames-broken-twins.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "PendingMark-broken-installed.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "PendingMark-broken-failed.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "ReportUtf8-broken-copy.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "ReportUtf8-broken-ascii.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "ReportUtf8-broken-control.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "ReportUtf8-broken-delete.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "HistorySlowest-broken.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "UsageTop-broken-limit.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "UsageTop-broken-hits.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "UsageTop-broken-order.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "UsageTop-broken-drop.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FuzzInputs-broken-safe.lean", .match = null },
        .{ .file = "FuzzInputs-broken-bound.lean", .match = null },
        .{ .file = "FuzzInputs-broken-corpus.lean", .match = null },
        .{ .file = "FuzzInputs-broken-gate.lean", .match = null },
        .{ .file = "FuzzInputs-broken-link.lean", .match = null },
        .{ .file = "FuzzInputs-broken-record.lean", .match = null },
        .{ .file = "FuzzInputs-broken-empty.lean", .match = null },
        .{ .file = "FuzzInputs-broken-scalar.lean", .match = null },
        .{ .file = "FuzzInputs-broken-prefix.lean", .match = null },
        .{ .file = "FuzzInputs-broken-policy.lean", .match = null },
        .{ .file = "FuzzInputs-broken-nul.lean", .match = null },
        .{ .file = "FuzzInputs-broken-posix.lean", .match = null },
        .{ .file = "FuzzInputs-broken-utf8.lean", .match = null },
        .{ .file = "FuzzInputs-broken-line.lean", .match = null },
        .{ .file = "FuzzInputs-broken-runs.lean", .match = null },
        .{ .file = "FuzzInputs-broken-lifecycle.lean", .match = null },
        .{ .file = "FuzzInputs-broken-bundle.lean", .match = null },
        .{ .file = "FuzzInputs-broken-metrics.lean", .match = null },
        .{ .file = "FuzzInputs-broken-gzip.lean", .match = null },
        .{ .file = "FuzzInputs-broken-date.lean", .match = null },
        .{ .file = "FailuresUnresolved-broken-pair.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FailuresUnresolved-broken-success.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FailuresUnresolved-broken-latest.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FailuresUnresolved-broken-order.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FailuresUnresolved-broken-listed.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FailuresUnresolved-broken-sample.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FuzzSeeds-broken-bytes.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FuzzSeeds-broken-source.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FuzzSeeds-broken-name.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FuzzSeeds-broken-content.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FuzzSeeds-broken-plain.lean", .match = "Tactic `decide` proved that the proposition" },
        .{ .file = "FuzzSeeds-broken-gate.lean", .match = "Tactic `decide` proved that the proposition" },
    };
    for (lean_broken) |item| {
        const run = b.addSystemCommand(&.{ "lean", item.file });
        run.setCwd(b.path("formal"));
        run.has_side_effects = true;
        run.expectExitCode(1);
        if (item.match) |text| run.expectStdOutMatch(text);
        run.step.dependOn(&lean_pin.step);
        formal.dependOn(&run.step);
    }
    const tla_jar = b.option([]const u8, "tla2tools", "Path to tla2tools.jar") orelse "tla2tools.jar";
    const tla_runs = [_]struct { model: []const u8, cfg: []const u8, meta: []const u8, code: u8, expect: []const []const u8 }{
        .{ .model = "formal/FailuresPass.tla", .cfg = "formal/FailuresPass.cfg", .meta = ".zig-cache/tlc-good", .code = 0, .expect = &.{"Model checking completed. No error has been found."} },
        .{ .model = "formal/FailuresPass.tla", .cfg = "formal/FailuresPass-broken.cfg", .meta = ".zig-cache/tlc-broken", .code = 12, .expect = &.{ "Error: Invariant OneBuildHeld is violated.", "State 2: <MeasureOne", "held = 2", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/FailuresPass.tla", .cfg = "formal/FailuresPass-broken-count.cfg", .meta = ".zig-cache/tlc-broken-count", .code = 12, .expect = &.{ "Error: Invariant SameCount is violated.", "State 2: <DropPrinted", "printed = 0", "measured = 1", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/FailuresPass.tla", .cfg = "formal/FailuresPass-broken-order.cfg", .meta = ".zig-cache/tlc-broken-order", .code = 12, .expect = &.{ "Error: Invariant MeasureBeforePrint is violated.", "State 2: <StartPrintEarly", "pass = \"print\"", "measured = 0", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/FailuresQuiet.tla", .cfg = "formal/FailuresQuiet.cfg", .meta = ".zig-cache/tlc-quiet", .code = 0, .expect = &.{"Model checking completed. No error has been found."} },
        .{ .model = "formal/FailuresQuiet.tla", .cfg = "formal/FailuresQuiet-broken.cfg", .meta = ".zig-cache/tlc-quiet-broken", .code = 12, .expect = &.{ "Error: Invariant OwnQuiet is violated.", "State 2: <Silence", "said_b = \"quiet\"", "quiet_b = FALSE", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/FailureCauses.tla", .cfg = "formal/FailureCauses.cfg", .meta = ".zig-cache/tlc-causes", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "6 states generated, 5 distinct states found", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/FailureCauses.tla", .cfg = "formal/FailureCauses-broken.cfg", .meta = ".zig-cache/tlc-causes-broken", .code = 12, .expect = &.{ "Error: Invariant GroupingWritesNothing is violated.", "State 2: <Group", "written = TRUE", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/FailureCauses.tla", .cfg = "formal/FailureCauses-broken-counts.cfg", .meta = ".zig-cache/tlc-causes-broken-counts", .code = 12, .expect = &.{ "Error: Invariant CountsMatch is violated.", "State 5: <Finish", "pc = \"done\"", "grouped = 0", "seen = 3", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/FailureCauses.tla", .cfg = "formal/FailureCauses-broken-type.cfg", .meta = ".zig-cache/tlc-causes-broken-type", .code = 12, .expect = &.{ "Error: Invariant TypeOK is violated.", "State 5: <Finish", "pc = \"bogus\"", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/CauseKey.tla", .cfg = "formal/CauseKey.cfg", .meta = ".zig-cache/tlc-cause-key", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "6 states generated, 5 distinct states found", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/CauseKey.tla", .cfg = "formal/CauseKey-broken-colour.cfg", .meta = ".zig-cache/tlc-cause-key-colour", .code = 12, .expect = &.{ "Error: Invariant ColourBeforeDrops is violated.", "State 3: <Head", "pc = \"drops\"", "colour = TRUE", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/CauseKey.tla", .cfg = "formal/CauseKey-broken-took.cfg", .meta = ".zig-cache/tlc-cause-key-took", .code = 12, .expect = &.{ "Error: Invariant InnerTookStays is violated.", "State 4: <Drops", "innerTook = FALSE", "pc = \"clip\"", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/CauseKey.tla", .cfg = "formal/CauseKey-broken-clip.cfg", .meta = ".zig-cache/tlc-cause-key-clip", .code = 12, .expect = &.{ "Error: Invariant ClipAfterDrops is violated.", "State 2: <ClipEarly", "clipped = TRUE", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/CauseKey.tla", .cfg = "formal/CauseKey-broken-head.cfg", .meta = ".zig-cache/tlc-cause-key-head", .code = 12, .expect = &.{ "Error: Invariant SessionHeadLeftOff is violated.", "State 3: <Head", "location = TRUE", "pc = \"drops\"", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/CauseKey.tla", .cfg = "formal/CauseKey-broken-duration.cfg", .meta = ".zig-cache/tlc-cause-key-duration", .code = 12, .expect = &.{ "Error: Invariant TrailingDurationLeftOff is violated.", "State 5: <Clip", "trailingTook = TRUE", "pc = \"done\"", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/CauseKey.tla", .cfg = "formal/CauseKey-broken-report.cfg", .meta = ".zig-cache/tlc-cause-key-report", .code = 12, .expect = &.{ "Error: Invariant ReportSiteLeftOff is violated.", "State 4: <Drops", "report = TRUE", "pc = \"clip\"", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/CauseKey.tla", .cfg = "formal/CauseKey-broken-type.cfg", .meta = ".zig-cache/tlc-cause-key-type", .code = 12, .expect = &.{ "Error: Invariant TypeOK is violated.", "State 2: <Visible", "pc = \"bogus\"", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/CauseAdjacent.tla", .cfg = "formal/CauseAdjacent.cfg", .meta = ".zig-cache/tlc-cause-adjacent", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "120 states generated, 80 distinct states found", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/CauseAdjacent.tla", .cfg = "formal/CauseAdjacent-broken.cfg", .meta = ".zig-cache/tlc-cause-adjacent-broken", .code = 12, .expect = &.{ "Error: Invariant AdjacentMarkerStays is violated.", "State 2: <Drops", "key = <<>>", "pc = \"done\"", "line = <<\"took\", \"took\">>", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/CauseAdjacent.tla", .cfg = "formal/CauseAdjacent-broken-mixed.cfg", .meta = ".zig-cache/tlc-cause-adjacent-mixed", .code = 12, .expect = &.{ "Error: Invariant MixedPairLeftOff is violated.", "State 2: <Drops", "key = <<>>", "pc = \"done\"", "line = <<\"took\", \"took\", \"report\">>", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/CauseAdjacent.tla", .cfg = "formal/CauseAdjacent-broken-trailing.cfg", .meta = ".zig-cache/tlc-cause-adjacent-trailing", .code = 12, .expect = &.{ "Error: Invariant TrailingMarkerLeftOff is violated.", "State 2: <Drops", "key = <<\"took\">>", "pc = \"done\"", "line = <<\"took\">>", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/CauseAdjacent.tla", .cfg = "formal/CauseAdjacent-broken-type.cfg", .meta = ".zig-cache/tlc-cause-adjacent-type", .code = 12, .expect = &.{ "Error: Invariant TypeOK is violated.", "State 2: <Drops", "pc = \"bogus\"", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/CauseOrder.tla", .cfg = "formal/CauseOrder.cfg", .meta = ".zig-cache/tlc-cause-order", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "3 states generated, 2 distinct states found", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/CauseOrder.tla", .cfg = "formal/CauseOrder-broken.cfg", .meta = ".zig-cache/tlc-cause-order-broken", .code = 12, .expect = &.{ "Error: Invariant MissingSortsFirst is violated.", "State 2: <Order", "first = \"build\"", "pc = \"done\"", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/CauseOrder.tla", .cfg = "formal/CauseOrder-broken-step.cfg", .meta = ".zig-cache/tlc-cause-order-step", .code = 12, .expect = &.{ "Error: Invariant EqualCountsOrdered is violated.", "State 2: <Order", "ranked = <<<<1, 0>>, <<2, 1>>, <<0, 2>>, <<1, 2>>>>", "pc = \"done\"", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/CauseOrder.tla", .cfg = "formal/CauseOrder-broken-type.cfg", .meta = ".zig-cache/tlc-cause-order-type", .code = 12, .expect = &.{ "Error: Invariant TypeOK is violated.", "State 2: <Order", "pc = \"bogus\"", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/OpenLogs.tla", .cfg = "formal/OpenLogs.cfg", .meta = ".zig-cache/tlc-open-logs", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "13 states generated, 9 distinct states found", "The depth of the complete state graph search is 8." } },
        // TLC prints the elements of a set in hash order.
        .{ .model = "formal/OpenLogs.tla", .cfg = "formal/OpenLogs-broken.cfg", .meta = ".zig-cache/tlc-open-logs-broken", .code = 12, .expect = &.{ "Error: Invariant ReadOnlyStaysOut is violated.", "State 4: <TakeFd", "\"s\"", "retained = 2", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/OpenLogs.tla", .cfg = "formal/OpenLogs-broken-names.cfg", .meta = ".zig-cache/tlc-open-logs-names", .code = 12, .expect = &.{ "Error: Invariant LivePair is violated.", "State 4: <TakeFd", "retained = 3", "recorded = {\"r\"}", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/OpenLogs.tla", .cfg = "formal/OpenLogs-broken-writable.cfg", .meta = ".zig-cache/tlc-open-logs-writable", .code = 12, .expect = &.{ "Error: Invariant WritableIsRecorded is violated.", "State 7: <Vanish", "recorded = {}", "The depth of the complete state graph search is 7." } },
        .{ .model = "formal/OpenLogs.tla", .cfg = "formal/OpenLogs-broken-gone.cfg", .meta = ".zig-cache/tlc-open-logs-gone", .code = 12, .expect = &.{ "Error: Invariant ScanGoesOn is violated.", "State 7: <Vanish", "failed = TRUE", "The depth of the complete state graph search is 7." } },
        .{ .model = "formal/OpenLogs.tla", .cfg = "formal/OpenLogs-broken-abort.cfg", .meta = ".zig-cache/tlc-open-logs-abort", .code = 12, .expect = &.{ "Error: Invariant ScanGoesOn is violated.", "State 3: <Abort", "phase = \"done\"", "pi = 1", "failed = FALSE", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/FollowList.tla", .cfg = "formal/FollowList.cfg", .meta = ".zig-cache/tlc-follow", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "208 states generated, 144 distinct states found", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/FollowList.tla", .cfg = "formal/FollowList-broken-link.cfg", .meta = ".zig-cache/tlc-follow-link", .code = 12, .expect = &.{ "Error: Invariant OnlyRegularList is violated.", "State 3: <Open", "found = \"regular\"", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/FollowList.tla", .cfg = "formal/FollowList-broken-scan.cfg", .meta = ".zig-cache/tlc-follow-scan", .code = 12, .expect = &.{ "Error: Invariant NoListing is violated.", "State 2: <Lookup", "listings = 1", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/FollowList.tla", .cfg = "formal/FollowList-broken-type.cfg", .meta = ".zig-cache/tlc-follow-type", .code = 12, .expect = &.{ "Error: Invariant TypeOK is violated.", "State 2: <Lookup", "pc = \"bogus\"", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/FollowList.tla", .cfg = "formal/FollowList-broken-absent.cfg", .meta = ".zig-cache/tlc-follow-absent", .code = 12, .expect = &.{ "Error: Invariant NoOpenOfOther is violated.", "State 3: <Open", "opened = TRUE", "found = \"absent\"", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/CliHarness.tla", .cfg = "formal/CliHarness.cfg", .meta = ".zig-cache/tlc-cli", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "10 states generated, 5 distinct states found", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/CliHarness.tla", .cfg = "formal/CliHarness-broken.cfg", .meta = ".zig-cache/tlc-cli-broken", .code = 12, .expect = &.{ "Error: Invariant CompareAfterRun is violated.", "State 3: <Compare", "ran = FALSE", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/CliHarness.tla", .cfg = "formal/CliHarness-broken-skip.cfg", .meta = ".zig-cache/tlc-cli-broken-skip", .code = 12, .expect = &.{ "Error: Invariant RanIsCompared is violated.", "State 4: <Finish", "pc = \"done\"", "compared = FALSE", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/LifecycleGate.tla", .cfg = "formal/LifecycleGate.cfg", .meta = ".zig-cache/tlc-lifecycle", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "16 states generated, 8 distinct states found", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/LifecycleGate.tla", .cfg = "formal/LifecycleGate-broken-dependents.cfg", .meta = ".zig-cache/tlc-lifecycle-broken-dependents", .code = 12, .expect = &.{ "Error: Invariant RemoveAfterGates is violated.", "State 5: <Remove", "deps = 1", "action = \"remove\"", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/LifecycleGate.tla", .cfg = "formal/LifecycleGate-broken-absent.cfg", .meta = ".zig-cache/tlc-lifecycle-broken-absent", .code = 12, .expect = &.{ "Error: Invariant RemoveAfterGates is violated.", "State 4: <Remove", "listed = FALSE", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/CliSchema.tla", .cfg = "formal/CliSchema.cfg", .meta = ".zig-cache/tlc-cli-schema", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "16 states generated, 8 distinct states found", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/CliSchema.tla", .cfg = "formal/CliSchema-broken-kind.cfg", .meta = ".zig-cache/tlc-cli-schema-broken-kind", .code = 12, .expect = &.{ "Error: Invariant AcceptedIsInteger is violated.", "State 2: <Check", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/CliSchema.tla", .cfg = "formal/CliSchema-broken-minimum.cfg", .meta = ".zig-cache/tlc-cli-schema-broken-minimum", .code = 12, .expect = &.{ "Error: Invariant AcceptedMeetsMinimum is violated.", "State 2: <Check", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/CliSchema.tla", .cfg = "formal/CliSchema-broken-accept.cfg", .meta = ".zig-cache/tlc-cli-schema-broken-accept", .code = 12, .expect = &.{ "Error: Invariant ValidIsAccepted is violated.", "State 2: <Check", "accepted = FALSE", "kind = \"integer\"", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/LifecycleGate.tla", .cfg = "formal/LifecycleGate-broken.cfg", .meta = ".zig-cache/tlc-lifecycle-broken", .code = 12, .expect = &.{ "Error: Invariant RemoveAfterGates is violated.", "State 2: <Remove", "action = \"remove\"", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/ModulercEmit.tla", .cfg = "formal/ModulercEmit.cfg", .meta = ".zig-cache/tlc-modulerc", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "6 states generated, 3 distinct states found", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/ModulercEmit.tla", .cfg = "formal/ModulercEmit-broken.cfg", .meta = ".zig-cache/tlc-modulerc-broken", .code = 12, .expect = &.{ "Error: Invariant CommentIsEscaped is violated.", "State 2: <Emit", "escaped = FALSE", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/BundleRead.tla", .cfg = "formal/BundleRead.cfg", .meta = ".zig-cache/tlc-bundle", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "8 states generated, 6 distinct states found", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/BundleRead.tla", .cfg = "formal/BundleRead-broken-silent.cfg", .meta = ".zig-cache/tlc-bundle-broken-silent", .code = 12, .expect = &.{ "Error: Invariant BothReadsReport is violated.", "State 4: <Finish", "reported = FALSE", "finished = TRUE", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/BundleRead.tla", .cfg = "formal/BundleRead-broken.cfg", .meta = ".zig-cache/tlc-bundle-broken", .code = 12, .expect = &.{ "Error: Invariant ReportedAfterBoth is violated.", "State 2: <Report", "reported = TRUE", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/LoadsRecord.tla", .cfg = "formal/LoadsRecord.cfg", .meta = ".zig-cache/tlc-loads", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "6 states generated, 3 distinct states found", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/LoadsRecord.tla", .cfg = "formal/LoadsRecord-broken.cfg", .meta = ".zig-cache/tlc-loads-broken", .code = 12, .expect = &.{ "Error: Invariant OnlyRecords is violated.", "State 3: <TakeJunk", "junk = TRUE", "kept = 2", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/RunsMatch.tla", .cfg = "formal/RunsMatch.cfg", .meta = ".zig-cache/tlc-runs", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "6 states generated, 3 distinct states found", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/RunsMatch.tla", .cfg = "formal/RunsMatch-broken.cfg", .meta = ".zig-cache/tlc-runs-broken", .code = 12, .expect = &.{ "Error: Invariant LinkSkipped is violated.", "State 3: <TakeLink", "runs = 2", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/UsedPrefix.tla", .cfg = "formal/UsedPrefix.cfg", .meta = ".zig-cache/tlc-used", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "8 states generated, 4 distinct states found", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/UsedPrefix.tla", .cfg = "formal/UsedPrefix-broken-neighbour.cfg", .meta = ".zig-cache/tlc-used-neighbour", .code = 12, .expect = &.{ "Error: Invariant NeighbourOut is violated.", "State 3: <Neighbour", "hits = 2", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/UsedPrefix.tla", .cfg = "formal/UsedPrefix-broken-exit.cfg", .meta = ".zig-cache/tlc-used-exit", .code = 12, .expect = &.{ "Error: Invariant RequireNone is violated.", "State 4: <Exit", "hits = 1", "code = 0", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/UsageSince.tla", .cfg = "formal/UsageSince.cfg", .meta = ".zig-cache/tlc-usage", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "8 states generated, 4 distinct states found", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/UsageSince.tla", .cfg = "formal/UsageSince-broken-old.cfg", .meta = ".zig-cache/tlc-usage-old", .code = 12, .expect = &.{ "Error: Invariant SinceDropsOld is violated.", "State 2: <Old", "old_kept = TRUE", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/UsageSince.tla", .cfg = "formal/UsageSince-broken-timeless.cfg", .meta = ".zig-cache/tlc-usage-timeless", .code = 12, .expect = &.{ "Error: Invariant SinceDropsTimeless is violated.", "State 4: <Timeless", "timeless_kept = TRUE", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/UsageNames.tla", .cfg = "formal/UsageNames.cfg", .meta = ".zig-cache/tlc-usage-names", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "6 states generated, 3 distinct states found", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/UsageNames.tla", .cfg = "formal/UsageNames-broken.cfg", .meta = ".zig-cache/tlc-usage-names-broken", .code = 12, .expect = &.{ "Error: Invariant TwinsStayTwo is violated.", "State 3: <Second", "records = 1", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/PendingMark.tla", .cfg = "formal/PendingMark.cfg", .meta = ".zig-cache/tlc-pending", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "8 states generated, 4 distinct states found", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/PendingMark.tla", .cfg = "formal/PendingMark-broken.cfg", .meta = ".zig-cache/tlc-pending-broken", .code = 12, .expect = &.{ "Error: Invariant InstalledStays is violated.", "State 4: <Failed", "builds = 3", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/ReportUtf8.tla", .cfg = "formal/ReportUtf8.cfg", .meta = ".zig-cache/tlc-utf8", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "8 states generated, 4 distinct states found", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/ReportUtf8.tla", .cfg = "formal/ReportUtf8-broken-delete.cfg", .meta = ".zig-cache/tlc-utf8-broken-delete", .code = 12, .expect = &.{ "Error: Invariant NoRawDelete is violated.", "State 3: <Emit", "out = 127", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/ReportUtf8.tla", .cfg = "formal/ReportUtf8-broken-control.cfg", .meta = ".zig-cache/tlc-utf8-broken-control", .code = 12, .expect = &.{ "Error: Invariant NoRawControl is violated.", "State 2: <Emit", "out = 1", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/ReportUtf8.tla", .cfg = "formal/ReportUtf8-broken.cfg", .meta = ".zig-cache/tlc-utf8-broken", .code = 12, .expect = &.{ "Error: Invariant NoRawBad is violated.", "State 4: <Emit", "out = 255", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/RebuildSet.tla", .cfg = "formal/RebuildSet.cfg", .meta = ".zig-cache/tlc-rebuild", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "6 states generated, 5 distinct states found", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/RebuildSet.tla", .cfg = "formal/RebuildSet-broken.cfg", .meta = ".zig-cache/tlc-rebuild-broken", .code = 12, .expect = &.{ "Error: Invariant WriteBeforeRead is violated.", "State 3: <Read", "written = FALSE", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/RebuildSet.tla", .cfg = "formal/RebuildSet-broken-skip.cfg", .meta = ".zig-cache/tlc-rebuild-broken-skip", .code = 12, .expect = &.{ "Error: Invariant WrittenSetIsRead is violated.", "State 4: <Finish", "pc = \"done\"", "read = FALSE", "written = TRUE", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/HistorySlowest.tla", .cfg = "formal/HistorySlowest.cfg", .meta = ".zig-cache/tlc-slowest", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "6 states generated, 5 distinct states found", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/HistorySlowest.tla", .cfg = "formal/HistorySlowest-broken.cfg", .meta = ".zig-cache/tlc-slowest-broken", .code = 12, .expect = &.{ "Error: Invariant SelectionWritesNothing is violated.", "State 2: <Select", "written = TRUE", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/HistorySlowest.tla", .cfg = "formal/HistorySlowest-broken-limit.cfg", .meta = ".zig-cache/tlc-slowest-broken-limit", .code = 12, .expect = &.{ "Error: Invariant AtMostN is violated.", "State 4: <Select", "taken = 3", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/HistorySlowest.tla", .cfg = "formal/HistorySlowest-broken-order.cfg", .meta = ".zig-cache/tlc-slowest-broken-order", .code = 12, .expect = &.{ "Error: Invariant NoOmittedSlower is violated.", "State 2: <Select", "taken = 1", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/HistorySlowest.tla", .cfg = "formal/HistorySlowest-broken-tie.cfg", .meta = ".zig-cache/tlc-slowest-broken-tie", .code = 12, .expect = &.{ "Error: Invariant OlderKeptFirst is violated.", "State 2: <Select", "taken = 1", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/UsageTop.tla", .cfg = "formal/UsageTop.cfg", .meta = ".zig-cache/tlc-usage-top", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "6 states generated, 5 distinct states found", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/UsageTop.tla", .cfg = "formal/UsageTop-broken.cfg", .meta = ".zig-cache/tlc-usage-top-broken", .code = 12, .expect = &.{ "Error: Invariant RankingWritesNothing is violated.", "State 2: <Rank", "written = TRUE", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/UsageTop.tla", .cfg = "formal/UsageTop-broken-limit.cfg", .meta = ".zig-cache/tlc-usage-top-broken-limit", .code = 12, .expect = &.{ "Error: Invariant AtMostN is violated.", "State 4: <Rank", "taken = 3", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/UsageTop.tla", .cfg = "formal/UsageTop-broken-idle.cfg", .meta = ".zig-cache/tlc-usage-top-broken-idle", .code = 12, .expect = &.{ "Error: Invariant OnlyHitsRanked is violated.", "State 5: <Rank", "taken = 4", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/UsageTop.tla", .cfg = "formal/UsageTop-broken-order.cfg", .meta = ".zig-cache/tlc-usage-top-broken-order", .code = 12, .expect = &.{ "Error: Invariant NoOmittedHasMore is violated.", "State 2: <Rank", "taken = 1", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/UsageTop.tla", .cfg = "formal/UsageTop-broken-tie.cfg", .meta = ".zig-cache/tlc-usage-top-broken-tie", .code = 12, .expect = &.{ "Error: Invariant NameOrderKept is violated.", "State 3: <Rank", "taken = 2", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/UsageTop.tla", .cfg = "formal/UsageTop-broken-phase.cfg", .meta = ".zig-cache/tlc-usage-top-broken-phase", .code = 12, .expect = &.{ "Error: Invariant TypeOK is violated.", "State 2: <Rank", "pc = \"bogus\"", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/FuzzInputs.tla", .cfg = "formal/FuzzInputs.cfg", .meta = ".zig-cache/tlc-fuzz-inputs", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "6 states generated, 5 distinct states found", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/FuzzInputs.tla", .cfg = "formal/FuzzInputs-broken-type.cfg", .meta = ".zig-cache/tlc-fuzz-inputs-type", .code = 12, .expect = &.{"Error: Invariant TypeOK is violated by the initial state:"} },
        .{ .model = "formal/FuzzInputs.tla", .cfg = "formal/FuzzInputs-broken-safe.cfg", .meta = ".zig-cache/tlc-fuzz-inputs-safe", .code = 12, .expect = &.{"Error: Invariant FuzzUsesSafe is violated by the initial state:"} },
        .{ .model = "formal/FuzzInputs.tla", .cfg = "formal/FuzzInputs-broken-bound.cfg", .meta = ".zig-cache/tlc-fuzz-inputs-bound", .code = 12, .expect = &.{"Error: Invariant FuzzBounded is violated by the initial state:"} },
        .{ .model = "formal/FuzzInputs.tla", .cfg = "formal/FuzzInputs-broken-corpus.cfg", .meta = ".zig-cache/tlc-fuzz-inputs-corpus", .code = 12, .expect = &.{ "Error: Invariant CorpusReplayed is violated.", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/FuzzInputs.tla", .cfg = "formal/FuzzInputs-broken-gate.cfg", .meta = ".zig-cache/tlc-fuzz-inputs-gate", .code = 12, .expect = &.{ "Error: Invariant GateStaysInside is violated.", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/FuzzInputs.tla", .cfg = "formal/FuzzInputs-broken-link.cfg", .meta = ".zig-cache/tlc-fuzz-inputs-link", .code = 12, .expect = &.{ "Error: Invariant GateStaysInside is violated.", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/FuzzInputs.tla", .cfg = "formal/FuzzInputs-broken-empty.cfg", .meta = ".zig-cache/tlc-fuzz-inputs-empty", .code = 12, .expect = &.{ "Error: Invariant EmptyFirstRefused is violated.", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/FuzzInputs.tla", .cfg = "formal/FuzzInputs-broken-nul.cfg", .meta = ".zig-cache/tlc-fuzz-inputs-nul", .code = 12, .expect = &.{ "Error: Invariant NulTailRefused is violated.", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/FuzzInputs.tla", .cfg = "formal/FuzzInputs-broken-runs.cfg", .meta = ".zig-cache/tlc-fuzz-inputs-runs", .code = 12, .expect = &.{ "Error: Invariant RunsJsonClean is violated.", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/FuzzInputs.tla", .cfg = "formal/FuzzInputs-broken-bundle.cfg", .meta = ".zig-cache/tlc-fuzz-inputs-bundle", .code = 12, .expect = &.{ "Error: Invariant BundleKeyOneEq is violated.", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/FailuresUnresolved.tla", .cfg = "formal/FailuresUnresolved.cfg", .meta = ".zig-cache/tlc-unresolved", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "4147 states generated, 2851 distinct states found", "The depth of the complete state graph search is 6." } },
        .{ .model = "formal/FailuresUnresolved.tla", .cfg = "formal/FailuresUnresolved-broken-pair.cfg", .meta = ".zig-cache/tlc-unresolved-pair", .code = 12, .expect = &.{ "Error: Invariant OneRowPerPair is violated.", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/FailuresUnresolved.tla", .cfg = "formal/FailuresUnresolved-broken-success.cfg", .meta = ".zig-cache/tlc-unresolved-success", .code = 12, .expect = &.{ "Error: Invariant NoLaterSuccess is violated.", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/FailuresUnresolved.tla", .cfg = "formal/FailuresUnresolved-broken-latest.cfg", .meta = ".zig-cache/tlc-unresolved-latest", .code = 12, .expect = &.{ "Error: Invariant LatestFailure is violated.", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/FailuresUnresolved.tla", .cfg = "formal/FailuresUnresolved-broken-listed.cfg", .meta = ".zig-cache/tlc-unresolved-listed", .code = 12, .expect = &.{ "Error: Invariant EveryOpenListed is violated.", "The depth of the complete state graph search is 3." } },
        .{ .model = "formal/FailuresUnresolved.tla", .cfg = "formal/FailuresUnresolved-broken-order.cfg", .meta = ".zig-cache/tlc-unresolved-order", .code = 12, .expect = &.{ "Error: Invariant WalkOrder is violated.", "The depth of the complete state graph search is 6." } },
        .{ .model = "formal/FailuresUnresolved.tla", .cfg = "formal/FailuresUnresolved-broken-write.cfg", .meta = ".zig-cache/tlc-unresolved-write", .code = 12, .expect = &.{ "Error: Invariant WritesNothing is violated.", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/FailuresUnresolved.tla", .cfg = "formal/FailuresUnresolved-broken-type.cfg", .meta = ".zig-cache/tlc-unresolved-type", .code = 12, .expect = &.{ "Error: Invariant TypeOK is violated.", "The depth of the complete state graph search is 6." } },
        .{ .model = "formal/FuzzSeeds.tla", .cfg = "formal/FuzzSeeds.cfg", .meta = ".zig-cache/tlc-fuzz-seeds", .code = 0, .expect = &.{ "Model checking completed. No error has been found.", "648 states generated, 540 distinct states found", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/FuzzSeeds.tla", .cfg = "formal/FuzzSeeds-broken-bytes.cfg", .meta = ".zig-cache/tlc-fuzz-seeds-bytes", .code = 12, .expect = &.{ "Error: Invariant SeedKept is violated.", "The depth of the complete state graph search is 2." } },
        .{ .model = "formal/FuzzSeeds.tla", .cfg = "formal/FuzzSeeds-broken-name.cfg", .meta = ".zig-cache/tlc-fuzz-seeds-name", .code = 12, .expect = &.{ "Error: Invariant BinaryNameRefused is violated.", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/FuzzSeeds.tla", .cfg = "formal/FuzzSeeds-broken-content.cfg", .meta = ".zig-cache/tlc-fuzz-seeds-content", .code = 12, .expect = &.{ "Error: Invariant BinaryContentRefused is violated.", "The depth of the complete state graph search is 4." } },
        .{ .model = "formal/FuzzSeeds.tla", .cfg = "formal/FuzzSeeds-broken-gate.cfg", .meta = ".zig-cache/tlc-fuzz-seeds-gate", .code = 12, .expect = &.{ "Error: Invariant TestsAfterCleanCorpus is violated.", "The depth of the complete state graph search is 5." } },
        .{ .model = "formal/FuzzSeeds.tla", .cfg = "formal/FuzzSeeds-broken-type.cfg", .meta = ".zig-cache/tlc-fuzz-seeds-type", .code = 12, .expect = &.{ "Error: Invariant TypeOK is violated.", "The depth of the complete state graph search is 2." } },
    };
    for (tla_runs) |item| {
        const run = b.addSystemCommand(&.{
            "java",
            "-XX:+UseParallelGC",
            "-cp",
            tla_jar,
            "tlc2.TLC",
            "-nowarning",
            "-workers",
            "1",
            "-noGenerateSpecTE",
            "-metadir",
            item.meta,
            "-config",
            item.cfg,
            item.model,
        });
        run.setCwd(b.path("."));
        run.has_side_effects = true;
        run.expectExitCode(item.code);
        for (item.expect) |text| run.expectStdOutMatch(text);
        formal.dependOn(&run.step);
    }

    for ([_][]const u8{ "FuzzInputs.lean", "ComparatorChallenges/Model.lean", "ComparatorChallenges/FuzzStep.lean", "ComparatorChallenges/Scratch.lean", "ComparatorChallenges/Records.lean", "ComparatorChallenges/Config.lean", "ComparatorChallenges/Reports.lean", "ComparatorChallenges/Logs.lean", "FailureCauses.lean", "ComparatorChallenges/FailureCausesModel.lean", "ComparatorChallenges/FailureCauses.lean", "FailuresPass.lean", "ComparatorChallenges/FailuresPassModel.lean", "ComparatorChallenges/FailuresPass.lean", "FailuresQuiet.lean", "ComparatorChallenges/FailuresQuietModel.lean", "ComparatorChallenges/FailuresQuiet.lean", "FailuresUnresolved.lean", "ComparatorChallenges/FailuresUnresolvedModel.lean", "ComparatorChallenges/FailuresUnresolved.lean", "ReportUtf8.lean", "ComparatorChallenges/ReportUtf8Model.lean", "ComparatorChallenges/ReportUtf8.lean", "CauseKey.lean", "ComparatorChallenges/CauseKeyModel.lean", "ComparatorChallenges/CauseKey.lean", "BundleRead.lean", "ComparatorChallenges/BundleReadModel.lean", "ComparatorChallenges/BundleRead.lean", "LoadsRecord.lean", "ComparatorChallenges/LoadsRecordModel.lean", "ComparatorChallenges/LoadsRecord.lean", "FuzzSeeds.lean", "ComparatorChallenges/FuzzSeedsModel.lean", "ComparatorChallenges/FuzzSeeds.lean" }) |file| {
        addLakeLean(b, formal, &lean_pin.step, file);
    }

    const comparator_mode = b.option([]const u8, "comparator-mode", "auto, comparator or fallback") orelse "auto";
    if (!std.mem.eql(u8, comparator_mode, "auto") and !std.mem.eql(u8, comparator_mode, "comparator") and !std.mem.eql(u8, comparator_mode, "fallback")) {
        std.debug.print("-Dcomparator-mode must be auto, comparator or fallback, found {s}\n", .{comparator_mode});
        std.process.exit(1);
    }
    const comparator_mod = b.createModule(.{
        .root_source_file = b.path("formal/comparator_check.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    });
    const comparator_exe = b.addExecutable(.{ .name = "comparator-check", .root_module = comparator_mod });
    const comparator_run = b.addRunArtifact(comparator_exe);
    comparator_run.addArg(comparator_mode);
    comparator_run.setCwd(b.path("formal"));
    comparator_run.has_side_effects = true;
    comparator_run.expectExitCode(0);
    comparator_run.step.dependOn(&lean_pin.step);
    const comparator_unit = b.addRunArtifact(b.addTest(.{ .root_module = comparator_mod }));
    const comparator = b.step("comparator", "Check the Lean 4 solutions against formal/ComparatorChallenges/");
    comparator.dependOn(&comparator_unit.step);
    comparator.dependOn(&comparator_run.step);
    formal.dependOn(comparator);

    const fuzz_replay = b.addTest(.{ .root_module = fuzzModule(b, target, optimize, options.createModule()) });

    // Debug mode in Zig 0.17.1 can stop the fuzzer with "pcs_len was zero",
    // so the fuzz tests are compiled in safe optimization.
    const fuzz_tests = b.addTest(.{ .root_module = fuzzModule(b, target, .ReleaseSafe, options.createModule()) });
    const run_fuzz_tests = b.addRunArtifact(fuzz_tests);
    run_fuzz_tests.step.dependOn(&corpus_run.step);
    b.step("fuzz-tests", "Run the fuzz tests in safe optimization, fuzzing under --fuzz, after the corpus check").dependOn(&run_fuzz_tests.step);

    const fuzz_limit = b.option(u32, "fuzz-limit", "Iterations of zig build fuzz, from 1 to 1000000") orelse 1000;
    if (fuzz_limit == 0 or fuzz_limit > 1_000_000) {
        std.debug.print("-Dfuzz-limit must be from 1 to 1000000, found {d}\n", .{fuzz_limit});
        std.process.exit(1);
    }
    // Zig 0.17.1 hides -Doptimize when preferred_optimize_mode is set.
    // --release=safe selects that preferred mode, which is safe.
    const fuzz_run = b.addSystemCommand(&.{
        b.graph.zig_exe,
        "build",
        "fuzz-tests",
        "--release=safe",
        b.fmt("--fuzz={d}", .{fuzz_limit}),
        "--summary",
        "all",
    });
    if (!target.query.isNative()) {
        const triple = target.result.zigTriple(b.allocator) catch @panic("out of memory");
        fuzz_run.addArg(b.fmt("-Dtarget={s}", .{triple}));
    }
    fuzz_run.setCwd(b.path("."));
    fuzz_run.has_side_effects = true;
    fuzz_run.expectExitCode(0);
    b.step("fuzz", "Fuzz the eb-keep-logs parsers in safe optimization with a bounded --fuzz limit, after the corpus check").dependOn(&fuzz_run.step);

    const test_step = b.step("test", "Run the unit tests, the command-line suites and the expected-output cases after the corpus check");
    const fuzz_replay_run = b.addRunArtifact(fuzz_replay);
    fuzz_replay_run.step.dependOn(&corpus_run.step);
    test_step.dependOn(&fuzz_replay_run.step);
    const test_unit_run = b.addRunArtifact(unit);
    test_unit_run.step.dependOn(&corpus_run.step);
    test_step.dependOn(&test_unit_run.step);
    test_step.dependOn(&cli_run.step);
    test_step.dependOn(&suite.step);
    test_step.dependOn(&diff.step);
    test_step.dependOn(&stable_output_test.step);
    test_step.dependOn(&metrics_test.step);
    test_step.dependOn(&crash_safety.step);
    test_step.dependOn(&fsync_test.step);
}
