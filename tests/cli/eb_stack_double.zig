//! The eb-stack program that lifecycle runs in the lifecycle tests.
//! DeadApp-1.0.eb has no dependents.
//! LibDep-1.0.eb has the runtime dependent ActiveApp/2.0.
//! MissingApp-1.0.eb is listed in missing.

const std = @import("std");

fn readFile(a: std.mem.Allocator, io: std.Io, path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(1 << 20));
}

fn writeFile(io: std.Io, path: []const u8, data: []const u8) !void {
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = data });
}

fn kind(io: std.Io, path: []const u8) ?std.Io.File.Kind {
    const st = std.Io.Dir.cwd().statFile(io, path, .{}) catch return null;
    return st.kind;
}

fn lessThan(_: void, x: []const u8, y: []const u8) bool {
    return std.mem.lessThan(u8, x, y);
}

fn run(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(a);
    if (args.len < 2 or !std.mem.eql(u8, args[1], "rebuild-set")) return 1;
    var out_dir: ?[]const u8 = null;
    var installed: ?[]const u8 = null;
    var ec_dirs: usize = 0;
    var changed_args: std.ArrayList([]const u8) = .empty;
    var i: usize = 2;
    while (i < args.len) : (i += 2) {
        if (i + 1 >= args.len) return 2;
        const flag = args[i];
        const value = args[i + 1];
        if (std.mem.eql(u8, flag, "--changed")) {
            try changed_args.append(a, value);
        } else if (std.mem.eql(u8, flag, "--easyconfigs")) {
            if (kind(io, value) != .directory) return 1;
            ec_dirs += 1;
        } else if (std.mem.eql(u8, flag, "--easystack")) {
            if (kind(io, value) != .file) return 1;
        } else if (std.mem.eql(u8, flag, "--installed")) {
            installed = value;
        } else if (std.mem.eql(u8, flag, "--out-dir")) {
            out_dir = value;
        } else {
            std.debug.print("unexpected arg: {s}\n", .{flag});
            return 2;
        }
    }
    const out = out_dir orelse return 1;
    const inst = installed orelse return 1;
    if (ec_dirs < 1) return 1;
    const parent = std.fs.path.dirname(out) orelse return 1;

    var recorded: std.ArrayList(u8) = .empty;
    for (changed_args.items) |c| {
        try recorded.appendSlice(a, c);
        try recorded.append(a, '\n');
    }
    try writeFile(io, try std.fmt.allocPrint(a, "{s}/recorded-changed.txt", .{parent}), recorded.items);
    try writeFile(io, try std.fmt.allocPrint(a, "{s}/recorded-installed.txt", .{parent}), try readFile(a, io, inst));

    var changed: std.ArrayList([]const u8) = .empty;
    for (changed_args.items) |c| {
        if (std.mem.endsWith(u8, c, ".eb")) {
            try changed.append(a, std.fs.path.basename(c));
        } else {
            var it = std.mem.splitScalar(u8, try readFile(a, io, c), '\n');
            while (it.next()) |raw| {
                const line = std.mem.trim(u8, raw, " \t\r");
                if (line.len != 0) try changed.append(a, std.fs.path.basename(line));
            }
        }
    }
    std.mem.sort([]const u8, changed.items, {}, lessThan);
    var unique: std.ArrayList([]const u8) = .empty;
    for (changed.items) |c| {
        if (unique.items.len == 0 or !std.mem.eql(u8, unique.items[unique.items.len - 1], c)) try unique.append(a, c);
    }

    var names: std.Io.Writer.Allocating = .init(a);
    var missing: std.Io.Writer.Allocating = .init(a);
    var rows: std.Io.Writer.Allocating = .init(a);
    var first_name = true;
    var first_missing = true;
    var first_row = true;
    for (unique.items) |c| {
        if (!first_name) try names.writer.writeAll(",");
        first_name = false;
        try std.json.Stringify.value(c, .{}, &names.writer);
        if (std.mem.eql(u8, c, "MissingApp-1.0.eb")) {
            if (!first_missing) try missing.writer.writeAll(",");
            first_missing = false;
            try std.json.Stringify.value(c, .{}, &missing.writer);
            continue;
        }
        const stem = c[0 .. c.len - 3];
        const mod = try a.dupe(u8, stem);
        if (std.mem.indexOfScalar(u8, mod, '-')) |dash| mod[dash] = '/';
        if (!first_row) try rows.writer.writeAll(",");
        first_row = false;
        try rows.writer.print("{{\"changed\":{s},\"dependent\":{s},\"dependent_easyconfig\":{s},\"edge_kind\":\"changed\",\"class\":\"must-rebuild\",\"reason\":\"patched easyconfig\"}}", .{
            try quoted(a, c),
            try quoted(a, mod),
            try quoted(a, c),
        });
        if (std.mem.eql(u8, c, "LibDep-1.0.eb")) {
            try rows.writer.print(",{{\"changed\":{s},\"dependent\":\"ActiveApp/2.0\",\"dependent_easyconfig\":\"ActiveApp-2.0.eb\",\"edge_kind\":\"runtime\",\"class\":\"no-rebuild\",\"reason\":\"runtime dependency\"}}", .{try quoted(a, c)});
        }
    }
    const doc = try std.fmt.allocPrint(a, "{{\"schema_version\":5,\"generated_at\":\"2026-11-17T00:00:00Z\",\"installed_source\":\"\",\"symbols_checked\":false,\"easystacks\":[],\"changed\":[{s}],\"reach\":{{}},\"missing\":[{s}],\"unresolved\":[],\"notes\":[],\"counts\":{{\"no-rebuild\":0,\"review\":0,\"must-rebuild\":0}},\"rows\":[{s}]}}", .{ names.written(), missing.written(), rows.written() });
    try writeFile(io, try std.fmt.allocPrint(a, "{s}/rebuild-set.json", .{out}), doc);
    return 0;
}

fn quoted(a: std.mem.Allocator, s: []const u8) ![]u8 {
    var w: std.Io.Writer.Allocating = .init(a);
    try std.json.Stringify.value(s, .{}, &w.writer);
    return w.written();
}

pub fn main(init: std.process.Init) u8 {
    return run(init) catch 1;
}
