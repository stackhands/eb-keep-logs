//! Streaming JSON walk for XALT records.
//!
//! `std.json.Scanner` yields one token at a time, so a record's unused
//! objects and arrays are never stored. Duplicate object keys are
//! `error.BadJson`, the same failure `std.json.parseFromSlice` of
//! `std.json.Value` reports (`duplicate_field_behavior` defaults to error).
const std = @import("std");

const Allocator = std.mem.Allocator;

pub const Error = error{ BadJson, OutOfMemory };

pub const Ref = struct {
    text: []const u8,
    owned: bool,

    pub fn deinit(self: Ref, gpa: Allocator) void {
        if (self.owned) gpa.free(self.text);
    }
};

/// Copy `s` onto `gpa`. The result does not alias `s`; `s.deinit` stays valid.
pub fn own(gpa: Allocator, s: Ref) Allocator.Error![]const u8 {
    return gpa.dupe(u8, s.text);
}

/// Small-buffer duplicate-key set: stores up to 16 keys inline on the stack
/// with zero heap allocations, spilling to an ArrayList only for wide objects.
pub const KeySet = struct {
    inline_buf: [16]Ref = undefined,
    inline_len: usize = 0,
    overflow: std.ArrayList(Ref) = .empty,

    pub fn deinit(self: *KeySet, gpa: Allocator) void {
        for (self.inline_buf[0..self.inline_len]) |k| k.deinit(gpa);
        for (self.overflow.items) |k| k.deinit(gpa);
        self.overflow.deinit(gpa);
    }

    pub fn contains(self: *const KeySet, text: []const u8) bool {
        for (self.inline_buf[0..self.inline_len]) |k| {
            if (std.mem.eql(u8, k.text, text)) return true;
        }
        for (self.overflow.items) |k| {
            if (std.mem.eql(u8, k.text, text)) return true;
        }
        return false;
    }

    pub fn append(self: *KeySet, gpa: Allocator, key: Ref) Allocator.Error![]const u8 {
        if (self.inline_len < self.inline_buf.len) {
            self.inline_buf[self.inline_len] = key;
            self.inline_len += 1;
            return self.inline_buf[self.inline_len - 1].text;
        }
        try self.overflow.append(gpa, key);
        return self.overflow.items[self.overflow.items.len - 1].text;
    }
};

pub fn freeKeys(gpa: Allocator, keys: *std.ArrayList(Ref)) void {
    for (keys.items) |k| k.deinit(gpa);
    keys.deinit(gpa);
}

pub const Walker = struct {
    scanner: std.json.Scanner,
    gpa: Allocator,
    max_value: usize,

    pub fn init(gpa: Allocator, text: []const u8) Walker {
        return .{
            .scanner = .initCompleteInput(gpa, text),
            .gpa = gpa,
            .max_value = @max(text.len, 1),
        };
    }

    pub fn deinit(self: *Walker) void {
        self.scanner.deinit();
    }

    pub fn peek(self: *Walker) Error!std.json.TokenType {
        return self.scanner.peekNextTokenType() catch return error.BadJson;
    }

    pub fn consume(self: *Walker) Error!void {
        _ = self.scanner.next() catch |err| return mapNext(err);
    }

    fn takeAlloc(self: *Walker) Error!std.json.Token {
        return self.scanner.nextAllocMax(self.gpa, .alloc_if_needed, self.max_value) catch |err| return mapAlloc(err);
    }

    pub fn takeString(self: *Walker) Error!Ref {
        return switch (try self.takeAlloc()) {
            .string => |s| .{ .text = s, .owned = false },
            .allocated_string => |s| .{ .text = s, .owned = true },
            else => error.BadJson,
        };
    }

    pub fn takeNumber(self: *Walker) Error!Ref {
        return switch (try self.takeAlloc()) {
            .number => |s| .{ .text = s, .owned = false },
            .allocated_number => |s| .{ .text = s, .owned = true },
            else => error.BadJson,
        };
    }

    /// True when the next value is an object, which is then entered.
    /// Any other value is skipped and this returns false.
    pub fn enterObject(self: *Walker) Error!bool {
        switch (try self.peek()) {
            .object_begin => {
                try self.consume();
                return true;
            },
            else => {
                try self.skipValue();
                return false;
            },
        }
    }

    /// The next key of the object `enterObject` opened, or null at its end.
    /// A key that repeats in this object is `error.BadJson`. The returned
    /// slice stays valid until `keys` is freed.
    pub fn nextKey(self: *Walker, keys: *KeySet) Error!?[]const u8 {
        switch (try self.peek()) {
            .object_end => {
                try self.consume();
                return null;
            },
            .string => {
                const key = try self.takeString();
                if (keys.contains(key.text)) {
                    key.deinit(self.gpa);
                    return error.BadJson;
                }
                return keys.append(self.gpa, key) catch |err| {
                    key.deinit(self.gpa);
                    return err;
                };
            },
            else => return error.BadJson,
        }
    }

    /// A string value, or null when the value is not a string. The value is
    /// consumed either way. The caller owns `Ref` when it is non-null.
    pub fn readString(self: *Walker) Error!?Ref {
        switch (try self.peek()) {
            .string => return try self.takeString(),
            else => {
                try self.skipValue();
                return null;
            },
        }
    }

    /// Scalar text the way `std.json.Value` prints a string or a number.
    /// A non-scalar value is consumed and yields an empty unowned slice.
    pub fn readScalar(self: *Walker) Error!Ref {
        switch (try self.peek()) {
            .string => return try self.takeString(),
            .number => {
                const n = try self.takeNumber();
                defer n.deinit(self.gpa);
                return formatNumber(self.gpa, n.text);
            },
            else => {
                try self.skipValue();
                return .{ .text = "", .owned = false };
            },
        }
    }

    pub fn skipValue(self: *Walker) Error!void {
        switch (try self.peek()) {
            .object_begin, .array_begin, .string, .number, .true, .false, .null => {
                self.scanner.skipValue() catch |err| return mapSkip(err);
            },
            else => return error.BadJson,
        }
    }

    /// The document must end once the root value has been consumed.
    pub fn finishDocument(self: *Walker) Error!void {
        switch (try self.peek()) {
            .end_of_document => {},
            else => return error.BadJson,
        }
    }
};

fn isCanonicalIntSlice(raw: []const u8) bool {
    if (raw.len == 0 or raw.len > 18) return false;
    var i: usize = 0;
    if (raw[0] == '-') {
        if (raw.len == 1 or raw[1] == '0') return false;
        i = 1;
    } else if (raw[0] == '0') {
        return raw.len == 1;
    }
    while (i < raw.len) : (i += 1) {
        if (raw[i] < '0' or raw[i] > '9') return false;
    }
    return true;
}

fn formatNumber(gpa: Allocator, raw: []const u8) Error!Ref {
    // Fast path: canonical JSON integers fitting cleanly in i64 print identically
    // to their input slice — zero parsing, zero formatting, zero allocation.
    if (isCanonicalIntSlice(raw)) return .{ .text = raw, .owned = false };
    const v = std.json.Value.parseFromNumberSlice(raw);
    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(gpa);
    switch (v) {
        .integer => |i| try buf.print(gpa, "{d}", .{i}),
        .float => |f| try buf.print(gpa, "{d}", .{f}),
        .number_string => |s| try buf.appendSlice(gpa, s),
        else => unreachable,
    }
    return .{ .text = try buf.toOwnedSlice(gpa), .owned = true };
}

fn mapNext(err: std.json.Scanner.NextError) Error {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.BadJson,
    };
}

fn mapSkip(err: std.json.Scanner.SkipError) Error {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.BadJson,
    };
}

fn mapAlloc(err: std.json.Scanner.AllocError) Error {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.BadJson,
    };
}

test "own does not share an allocated ref" {
    const gpa = std.testing.allocator;
    var r: Ref = .{ .text = try gpa.dupe(u8, "a\"b"), .owned = true };
    defer r.deinit(gpa);
    const p = try own(gpa, r);
    defer gpa.free(p);
    try std.testing.expectEqualStrings("a\"b", p);
    try std.testing.expect(p.ptr != r.text.ptr);
}
