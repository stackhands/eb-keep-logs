//! Checks each Comparator challenge in `formal/ComparatorChallenges/`
//! against its solution module.
//! Comparator runs when it is installed. Otherwise the fallback exports
//! the challenge and the solution with `ExportStatement.lean` and compares
//! the exported statements and the axioms the solution uses.
//! A hygienic name's module path is ignored, so one statement elaborated
//! in two modules still matches.
//! Run from `formal/`.
const std = @import("std");
const Io = std.Io;

const configs = [_][]const u8{
    "ComparatorChallenges/FuzzStep.json",
    "ComparatorChallenges/Scratch.json",
    "ComparatorChallenges/Records.json",
    "ComparatorChallenges/Config.json",
    "ComparatorChallenges/Reports.json",
    "ComparatorChallenges/Logs.json",
    "ComparatorChallenges/FailureCauses.json",
    "ComparatorChallenges/FailuresPass.json",
    "ComparatorChallenges/FailuresQuiet.json",
    "ComparatorChallenges/FailuresUnresolved.json",
    "ComparatorChallenges/ReportUtf8.json",
    "ComparatorChallenges/CauseKey.json",
    "ComparatorChallenges/BundleRead.json",
    "ComparatorChallenges/LoadsRecord.json",
    "ComparatorChallenges/FuzzSeeds.json",
};

const permitted = [_][]const u8{ "propext", "Quot.sound", "Classical.choice" };

const Config = struct {
    challenge_module: []const u8,
    solution_module: []const u8,
    theorem_names: []const []const u8,
    definition_names: []const []const u8 = &.{},
    permitted_axioms: []const []const u8,
    enable_nanoda: bool = false,
};

const Mode = enum { auto, comparator, fallback };

const Ctx = struct {
    gpa: std.mem.Allocator,
    io: Io,
    env: *std.process.Environ.Map,
};

fn run(ctx: Ctx, argv: []const []const u8) !std.process.RunResult {
    return std.process.run(ctx.gpa, ctx.io, .{ .argv = argv, .environ_map = ctx.env });
}

fn runChecked(ctx: Ctx, argv: []const []const u8) ![]u8 {
    const res = try run(ctx, argv);
    if (!res.term.success()) {
        std.debug.print("comparator-check: {s} failed\n{s}{s}", .{ argv[0], res.stdout, res.stderr });
        return error.CommandFailed;
    }
    return res.stdout;
}

fn executable(ctx: Ctx, path: []const u8) bool {
    Io.Dir.cwd().access(ctx.io, path, .{ .execute = true }) catch return false;
    return true;
}

fn findProgram(ctx: Ctx, name: []const u8) !?[]const u8 {
    if (std.mem.findScalar(u8, name, '/') != null) {
        return if (executable(ctx, name)) name else null;
    }
    const path = ctx.env.get("PATH") orelse return null;
    var it = std.mem.splitScalar(u8, path, ':');
    while (it.next()) |dir| {
        if (dir.len == 0) continue;
        const candidate = try std.fs.path.join(ctx.gpa, &.{ dir, name });
        if (executable(ctx, candidate)) return candidate;
    }
    return null;
}

fn readConfig(ctx: Ctx, path: []const u8) !Config {
    const bytes = try Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.gpa, .limited(64 * 1024));
    return std.json.parseFromSliceLeaky(Config, ctx.gpa, bytes, .{ .ignore_unknown_fields = true });
}

fn isPermitted(axiom: []const u8) bool {
    for (permitted) |p| if (std.mem.eql(u8, p, axiom)) return true;
    return false;
}

fn checkConfigAxioms(cfg: Config) !void {
    for (cfg.permitted_axioms) |a| {
        if (!isPermitted(a)) {
            std.debug.print("comparator-check: {s} permits {s}, which is outside propext, Quot.sound and Classical.choice\n", .{ cfg.challenge_module, a });
            return error.AxiomNotPermitted;
        }
    }
}

fn runComparator(ctx: Ctx, comparator: []const u8, path: []const u8) !void {
    const out = try runChecked(ctx, &.{ "lake", "env", comparator, path });
    std.debug.print("{s}", .{out});
    std.debug.print("comparator-check: Comparator accepted {s}\n", .{path});
}

fn exportModule(ctx: Ctx, module: []const u8, theorems: []const []const u8, out_path: []const u8) ![]u8 {
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(ctx.gpa);
    try argv.appendSlice(ctx.gpa, &.{ "lake", "env", "lean", "--run", "ExportStatement.lean", module });
    try argv.appendSlice(ctx.gpa, theorems);
    const text = try runChecked(ctx, argv.items);
    try Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = out_path, .data = text });
    return text;
}

fn identStart(c: u8) bool {
    return (c >= 'A' and c <= 'Z') or (c >= 'a' and c <= 'z') or c == '_';
}

fn identCont(c: u8) bool {
    return identStart(c) or (c >= '0' and c <= '9');
}

/// Length of the dotted module and its trailing dot in a hygienic name
/// `_@.Module.Name.1`, when a digit follows that dot.
fn hygieneModuleLen(s: []const u8) ?usize {
    var i: usize = 0;
    while (i < s.len and identStart(s[i])) {
        i += 1;
        while (i < s.len and identCont(s[i])) i += 1;
        if (i >= s.len or s[i] != '.') return null;
        if (i + 1 < s.len and s[i + 1] >= '0' and s[i + 1] <= '9') return i + 1;
        i += 1;
    }
    return null;
}

fn appendNormalized(gpa: std.mem.Allocator, out: *std.ArrayList(u8), line: []const u8) !void {
    var i: usize = 0;
    while (i < line.len) {
        if (std.mem.startsWith(u8, line[i..], "_@.")) {
            if (hygieneModuleLen(line[i + 3 ..])) |n| {
                try out.appendSlice(gpa, "_@.");
                i += 3 + n;
                continue;
            }
        }
        try out.append(gpa, line[i]);
        i += 1;
    }
}

fn statementLines(gpa: std.mem.Allocator, text: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |line| {
        if (std.mem.startsWith(u8, line, "axiom ")) continue;
        try appendNormalized(gpa, &out, line);
        try out.append(gpa, '\n');
    }
    return out.toOwnedSlice(gpa);
}

fn checkSolutionAxioms(cfg: Config, text: []const u8) !void {
    var theorems: usize = 0;
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |line| {
        if (std.mem.startsWith(u8, line, "theorem ")) theorems += 1;
        if (!std.mem.startsWith(u8, line, "axiom ")) continue;
        const axiom = line["axiom ".len..];
        var allowed = false;
        for (cfg.permitted_axioms) |a| {
            if (std.mem.eql(u8, a, axiom)) allowed = true;
        }
        if (!allowed or !isPermitted(axiom)) {
            std.debug.print("comparator-check: {s} uses the axiom {s}\n", .{ cfg.solution_module, axiom });
            return error.AxiomNotPermitted;
        }
    }
    if (theorems != cfg.theorem_names.len) {
        std.debug.print("comparator-check: {s} exported {d} theorems, {d} were challenged\n", .{ cfg.solution_module, theorems, cfg.theorem_names.len });
        return error.MissingTheorem;
    }
}

fn runFallback(ctx: Ctx, cfg: Config, index: usize) !void {
    const dir = "../.zig-cache/comparator-fallback";
    try Io.Dir.cwd().createDirPath(ctx.io, dir);
    const challenge_out = try std.fmt.allocPrint(ctx.gpa, "{s}/{d}-challenge.txt", .{ dir, index });
    const solution_out = try std.fmt.allocPrint(ctx.gpa, "{s}/{d}-solution.txt", .{ dir, index });
    const challenge = try exportModule(ctx, cfg.challenge_module, cfg.theorem_names, challenge_out);
    const solution = try exportModule(ctx, cfg.solution_module, cfg.theorem_names, solution_out);
    const want = try statementLines(ctx.gpa, challenge);
    const got = try statementLines(ctx.gpa, solution);
    if (!std.mem.eql(u8, want, got)) {
        std.debug.print("comparator-check: {s} does not state the theorems of {s}\n", .{ cfg.solution_module, cfg.challenge_module });
        return error.StatementMismatch;
    }
    try checkSolutionAxioms(cfg, solution);
    std.debug.print("comparator-check: fallback accepted {s} against {s}\n", .{ cfg.solution_module, cfg.challenge_module });
}

/// `comparator-check [auto|comparator|fallback]`.
pub fn main(init: std.process.Init) !void {
    const ctx: Ctx = .{ .gpa = init.arena.allocator(), .io = init.io, .env = init.environ_map };
    const args = try init.minimal.args.toSlice(ctx.gpa);
    var mode: Mode = .auto;
    if (args.len > 2) return error.Usage;
    if (args.len == 2) mode = std.meta.stringToEnum(Mode, args[1]) orelse return error.Usage;

    const named = ctx.env.get("COMPARATOR") orelse "comparator";
    const comparator = if (mode == .fallback) null else try findProgram(ctx, named);
    if (mode == .comparator and comparator == null) {
        std.debug.print("comparator-check: {s} is absent from PATH\n", .{named});
        return error.ComparatorMissing;
    }

    if (comparator == null) {
        _ = try runChecked(ctx, &.{ "lake", "build", "FuzzInputs", "FailureCauses", "FailuresPass", "FailuresQuiet", "FailuresUnresolved", "ReportUtf8", "CauseKey", "BundleRead", "LoadsRecord", "FuzzSeeds", "ComparatorChallenges" });
    }
    for (configs, 0..) |path, i| {
        const cfg = try readConfig(ctx, path);
        try checkConfigAxioms(cfg);
        if (comparator) |c| {
            try runComparator(ctx, c, path);
        } else {
            try runFallback(ctx, cfg, i);
        }
    }
}

test "statement lines drop the axiom lines" {
    const gpa = std.testing.allocator;
    const got = try statementLines(gpa, "theorem t\ntype x\naxiom propext\nend\n");
    defer gpa.free(got);
    try std.testing.expectEqualStrings("theorem t\ntype x\nend\n\n", got);
}

test "hygiene names ignore the module of the statement" {
    const gpa = std.testing.allocator;
    const challenge = "type (lam x._@.ComparatorChallenges.FailureCauses.1._hyg d (c Nat []) (b 0))\n";
    const solution = "type (lam x._@.FailureCauses.1._hyg d (c Nat []) (b 0))\n";
    const want = try statementLines(gpa, challenge);
    defer gpa.free(want);
    const got = try statementLines(gpa, solution);
    defer gpa.free(got);
    try std.testing.expectEqualStrings(want, got);
    try std.testing.expectEqualStrings("type (lam x._@.1._hyg d (c Nat []) (b 0))\n\n", want);
    const other = try statementLines(gpa, "type (lam x._@.FailureCauses.2._hyg d (c Nat []) (b 0))\n");
    defer gpa.free(other);
    try std.testing.expect(!std.mem.eql(u8, want, other));
    const kept = try statementLines(gpa, "type (c ComparatorChallenges.Model.groups [])\n");
    defer gpa.free(kept);
    try std.testing.expectEqualStrings("type (c ComparatorChallenges.Model.groups [])\n\n", kept);
}

test "only propext, Quot.sound and Classical.choice are permitted" {
    try std.testing.expect(isPermitted("propext"));
    try std.testing.expect(isPermitted("Quot.sound"));
    try std.testing.expect(isPermitted("Classical.choice"));
    try std.testing.expect(!isPermitted("sorryAx"));
}
