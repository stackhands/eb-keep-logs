//! A check of one JSON document against a JSON Schema file under docs/orgmode/reference/json.
//! The keywords are the ones those schema files use.
//! Any other keyword is refused, so a schema that grows a keyword is not passed unchecked.

const std = @import("std");
const harness = @import("harness.zig");
const Value = std.json.Value;

pub const Error = error{ SchemaMismatch, UnknownKeyword, BadSchema, OutOfMemory };

const known = [_][]const u8{
    "$schema", "$id",       "title",    "$defs",   "$ref",     "type",       "const",                "enum",  "minimum",
    "maximum", "minLength", "minItems", "pattern", "required", "properties", "additionalProperties", "items", "oneOf",
};

pub const Checker = struct {
    root: Value,
    a: std.mem.Allocator,
    reason: []const u8 = "",

    fn fail(self: *Checker, comptime format: []const u8, args: anytype) Error {
        if (self.reason.len == 0) self.reason = try std.fmt.allocPrint(self.a, format, args);
        return error.SchemaMismatch;
    }

    pub fn check(self: *Checker, schema: Value, value: Value) Error!void {
        const s = switch (schema) {
            .object => |o| o,
            else => return error.BadSchema,
        };
        for (s.keys()) |key| {
            var ok = false;
            for (known) |k| {
                if (std.mem.eql(u8, k, key)) ok = true;
            }
            if (!ok) {
                self.reason = try std.fmt.allocPrint(self.a, "schema keyword {s} is not checked", .{key});
                return error.UnknownKeyword;
            }
        }
        if (s.get("$ref")) |ref| {
            const name = switch (ref) {
                .string => |t| t,
                else => return error.BadSchema,
            };
            const prefix = "#/$defs/";
            if (!std.mem.startsWith(u8, name, prefix)) return error.BadSchema;
            const defs = self.root.object.get("$defs") orelse return error.BadSchema;
            const target = defs.object.get(name[prefix.len..]) orelse return error.BadSchema;
            try self.check(target, value);
        }
        if (s.get("type")) |t| {
            if (!typeMatches(t, value)) return self.fail("type mismatch", .{});
        }
        if (s.get("const")) |c| {
            if (!eqlValue(c, value)) return self.fail("const mismatch", .{});
        }
        if (s.get("enum")) |e| {
            var hit = false;
            for (e.array.items) |choice| {
                if (eqlValue(choice, value)) hit = true;
            }
            if (!hit) return self.fail("not in enum", .{});
        }
        if (s.get("minimum")) |m| {
            if (number(value)) |v| {
                if (v < (number(m) orelse return error.BadSchema)) return self.fail("below minimum", .{});
            }
        }
        if (s.get("maximum")) |m| {
            if (number(value)) |v| {
                if (v > (number(m) orelse return error.BadSchema)) return self.fail("above maximum", .{});
            }
        }
        if (value == .string) {
            if (s.get("minLength")) |m| {
                const n = std.unicode.utf8CountCodepoints(value.string) catch return self.fail("invalid utf-8", .{});
                if (@as(f64, @floatFromInt(n)) < (number(m) orelse return error.BadSchema)) return self.fail("string too short", .{});
            }
            if (s.get("pattern")) |p| {
                if (!std.mem.eql(u8, p.string, "^[0-9a-f]{64}$")) {
                    self.reason = try std.fmt.allocPrint(self.a, "pattern {s} is not checked", .{p.string});
                    return error.UnknownKeyword;
                }
                if (value.string.len != 64) return self.fail("pattern mismatch", .{});
                for (value.string) |c| {
                    const hex = (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f');
                    if (!hex) return self.fail("pattern mismatch", .{});
                }
            }
        }
        if (value == .array) {
            if (s.get("minItems")) |m| {
                if (@as(f64, @floatFromInt(value.array.items.len)) < (number(m) orelse return error.BadSchema)) return self.fail("too few items", .{});
            }
            if (s.get("items")) |items| {
                for (value.array.items) |item| try self.check(items, item);
            }
        }
        if (value == .object) {
            if (s.get("required")) |req| {
                for (req.array.items) |name| {
                    if (value.object.get(name.string) == null) return self.fail("missing {s}", .{name.string});
                }
            }
            const props: ?std.json.ObjectMap = if (s.get("properties")) |p| p.object else null;
            var it = value.object.iterator();
            while (it.next()) |entry| {
                const sub = if (props) |p| p.get(entry.key_ptr.*) else null;
                if (sub) |sub_schema| {
                    try self.check(sub_schema, entry.value_ptr.*);
                } else if (s.get("additionalProperties")) |extra| {
                    switch (extra) {
                        .bool => |allowed| if (!allowed) return self.fail("additional property {s}", .{entry.key_ptr.*}),
                        .object => try self.check(extra, entry.value_ptr.*),
                        else => return error.BadSchema,
                    }
                }
            }
        }
        if (s.get("oneOf")) |choices| {
            var hits: usize = 0;
            for (choices.array.items) |choice| {
                var sub: Checker = .{ .root = self.root, .a = self.a };
                if (sub.check(choice, value)) |_| {
                    hits += 1;
                } else |err| switch (err) {
                    error.SchemaMismatch => {},
                    else => |e| return e,
                }
            }
            if (hits != 1) return self.fail("oneOf matched {d}", .{hits});
        }
    }
};

fn number(v: Value) ?f64 {
    return switch (v) {
        .integer => |n| @floatFromInt(n),
        .float => |f| f,
        else => null,
    };
}

fn isType(name: []const u8, v: Value) bool {
    if (std.mem.eql(u8, name, "object")) return v == .object;
    if (std.mem.eql(u8, name, "array")) return v == .array;
    if (std.mem.eql(u8, name, "string")) return v == .string;
    if (std.mem.eql(u8, name, "boolean")) return v == .bool;
    if (std.mem.eql(u8, name, "null")) return v == .null;
    if (std.mem.eql(u8, name, "number")) return v == .integer or v == .float;
    if (std.mem.eql(u8, name, "integer")) return switch (v) {
        .integer => true,
        .float => |f| @floor(f) == f,
        else => false,
    };
    return false;
}

fn typeMatches(t: Value, v: Value) bool {
    switch (t) {
        .string => |name| return isType(name, v),
        .array => |names| {
            for (names.items) |name| {
                if (isType(name.string, v)) return true;
            }
            return false;
        },
        else => return false,
    }
}

fn eqlValue(x: Value, y: Value) bool {
    if (number(x)) |nx| {
        const ny = number(y) orelse return false;
        return nx == ny;
    }
    if (std.meta.activeTag(x) != std.meta.activeTag(y)) return false;
    return switch (x) {
        .null => true,
        .bool => |b| b == y.bool,
        .string => |s| std.mem.eql(u8, s, y.string),
        .array => |arr| {
            if (arr.items.len != y.array.items.len) return false;
            for (arr.items, y.array.items) |xi, yi| {
                if (!eqlValue(xi, yi)) return false;
            }
            return true;
        },
        .object => |o| {
            if (o.count() != y.object.count()) return false;
            var it = o.iterator();
            while (it.next()) |entry| {
                const other = y.object.get(entry.key_ptr.*) orelse return false;
                if (!eqlValue(entry.value_ptr.*, other)) return false;
            }
            return true;
        },
        else => false,
    };
}

pub fn validate(a: std.mem.Allocator, schema: Value, value: Value) !?[]const u8 {
    var c: Checker = .{ .root = schema, .a = a };
    c.check(schema, value) catch |err| switch (err) {
        error.SchemaMismatch, error.UnknownKeyword => return c.reason,
        else => |e| return e,
    };
    return null;
}

pub fn acceptFile(fx: *harness.Fixture, schema_name: []const u8, document: []const u8) !void {
    const path = try fx.repoPath(try fx.fmt("docs/orgmode/reference/json/{s}.schema.json", .{schema_name}));
    const schema_text = try fx.read(path);
    const schema = try fx.json(schema_text);
    const doc = try fx.json(document);
    if (try validate(fx.a, schema, doc)) |reason| {
        std.debug.print("{s}: {s}\n{s}\n", .{ schema_name, reason, document });
        return error.SchemaMismatch;
    }
}

test "schema checker accepts a fitting document and refuses a misfit" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const schema = try std.json.parseFromSliceLeaky(Value, a,
        \\{"type":"object","additionalProperties":false,"required":["n"],"properties":{"n":{"type":"integer","minimum":0}}}
    , .{});
    const good = try std.json.parseFromSliceLeaky(Value, a, "{\"n\":1}", .{});
    const bad = try std.json.parseFromSliceLeaky(Value, a, "{\"n\":-1}", .{});
    const wrong = try std.json.parseFromSliceLeaky(Value, a, "{\"n\":\"1\"}", .{});
    try std.testing.expect((try validate(a, schema, good)) == null);
    try std.testing.expect((try validate(a, schema, bad)) != null);
    try std.testing.expect((try validate(a, schema, wrong)) != null);
}

test "schema checker refuses a number above maximum" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const schema = try std.json.parseFromSliceLeaky(Value, a,
        \\{"type":"integer","minimum":1,"maximum":65535}
    , .{});
    const top = try std.json.parseFromSliceLeaky(Value, a, "65535", .{});
    const over = try std.json.parseFromSliceLeaky(Value, a, "65536", .{});
    try std.testing.expect((try validate(a, schema, top)) == null);
    try std.testing.expect((try validate(a, schema, over)) != null);
}

test "schema checker accepts oneOf and refuses a pattern miss" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const schema = try std.json.parseFromSliceLeaky(Value, a,
        \\{"oneOf":[{"type":"null"},{"type":"string","pattern":"^[0-9a-f]{64}$"}]}
    , .{});
    const none = try std.json.parseFromSliceLeaky(Value, a, "null", .{});
    const digest = try std.json.parseFromSliceLeaky(Value, a, "\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"", .{});
    const short = try std.json.parseFromSliceLeaky(Value, a, "\"abc\"", .{});
    const number_doc = try std.json.parseFromSliceLeaky(Value, a, "1", .{});
    try std.testing.expect((try validate(a, schema, none)) == null);
    try std.testing.expect((try validate(a, schema, digest)) == null);
    try std.testing.expect((try validate(a, schema, short)) != null);
    try std.testing.expect((try validate(a, schema, number_doc)) != null);
}
