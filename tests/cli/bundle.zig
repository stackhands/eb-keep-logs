//! test-bundle and test-compare outputs and their JSON Schema files.

const std = @import("std");
const harness = @import("harness.zig");
const schema = @import("schema.zig");

fn hasField(doc: harness.Value, name: []const u8) !bool {
    const fields = try harness.get(doc, "differing_fields");
    for (fields.array.items) |item| {
        if (std.mem.eql(u8, try harness.str(try harness.get(item, "field")), name)) return true;
    }
    return false;
}

test "test-bundle and test-compare match their schemas and name the differing fields" {
    var fx = try harness.Fixture.init("bundle");
    defer fx.deinit();
    _ = try fx.write("stdout-a.log", "line one  \nline two\n");
    _ = try fx.write("stderr-a.log", "warn\n");
    _ = try fx.write("stdout-b.log", "line one\nline two changed\n");
    _ = try fx.write("stderr-b.log", "warn\n");
    _ = try fx.write("in-a.txt", "alpha\n");
    _ = try fx.write("in-b.txt", "beta\n");
    const common = [_][]const u8{
        "--test-id",        "qe.pw.scf-si",
        "--suite-revision", "5f6a9cc",
        "--eessi-target",   "x86_64/intel/sapphirerapids",
        "--input",          try fx.path("in-a.txt"),
        "--input",          try fx.path("in-b.txt"),
        "--module",         "QuantumESPRESSO/7.4=/cvmfs/eessi/software/QuantumESPRESSO/7.4.lua",
        "--module",         "FFTW/3.3=/cvmfs/eessi/software/FFTW/3.3.lua",
        "--seed",           "42",
        "--gpu",            "none",
    };
    var a_args: std.ArrayList([]const u8) = .empty;
    try a_args.appendSlice(fx.a, &.{ "test-bundle", "--stdout", try fx.path("stdout-a.log"), "--stderr", try fx.path("stderr-a.log") });
    try a_args.appendSlice(fx.a, &common);
    try a_args.appendSlice(fx.a, &.{ "--allocation", "nodes=1 ntasks=32", "--binding", "rank0->core0, rank1->core1", "--cpu", "AMD EPYC 7B13 (32)", "--out", try fx.path("bundle-a.json") });
    var b_args: std.ArrayList([]const u8) = .empty;
    try b_args.appendSlice(fx.a, &.{ "test-bundle", "--stdout", try fx.path("stdout-b.log"), "--stderr", try fx.path("stderr-b.log") });
    try b_args.appendSlice(fx.a, &common);
    try b_args.appendSlice(fx.a, &.{ "--allocation", "nodes=2 ntasks=64", "--binding", "rank0->core0, rank1->core2", "--cpu", "AMD EPYC 7B13 (64)", "--out", try fx.path("bundle-b.json") });
    try harness.expectCode(try fx.run(a_args.items), 0);
    try harness.expectCode(try fx.run(b_args.items), 0);
    try schema.acceptFile(&fx, "test-bundle", try fx.read(try fx.path("bundle-a.json")));
    try schema.acceptFile(&fx, "test-bundle", try fx.read(try fx.path("bundle-b.json")));
    const compared = try fx.run(&.{ "test-compare", "--json", try fx.path("bundle-a.json"), try fx.path("bundle-b.json") });
    try harness.expectCode(compared, 0);
    try schema.acceptFile(&fx, "test-compare", compared.stdout);
    const doc = try fx.json(compared.stdout);
    try std.testing.expect(try hasField(doc, "stdout_sha256"));
    try std.testing.expect(try hasField(doc, "scheduler.allocation"));
    try std.testing.expect(try hasField(doc, "hardware.cpu"));
}
