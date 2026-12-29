//! `why`: read the logs a run kept, plain or as `rotate` compressed them,
//! and say why its builds failed: for each, the EasyBuild step it failed
//! in, EasyBuild's message, and the line of its log that shows the error,
//! with the lines around it. `history`: how each kept build of a package
//! went, run by run, from EasyBuild's output. `history --slowest N` lists
//! at most N of those builds that recorded a duration, slowest first.
//! Equal durations keep the older kept build first. `failures`: list
//! failed builds across runs under `--root`, filtered by recipe or date.
//! `--causes` groups those builds by the EasyBuild step and the error line.
//! `--unresolved` lists the latest failure of each NAME and target that no later success cleared.
const std = @import("std");
const linux = std.os.linux;
const common = @import("zig_common");
const sys = common.sys;
const fsx = common.fsx;
const logs = common.logs;
const cli = common.cli;
const utf8_text = @import("utf8_text.zig");
const cli_parse = @import("cli_parse.zig");

const Allocator = std.mem.Allocator;
const tool = "eb-keep-logs";

/// Largest log read, after decompression, as `failed` scans at most.
const read_limit: usize = 1 << 30;
/// Lines shown either side of the error line.
const context_lines = 3;
/// Longest line shown, in bytes.
const line_limit = 400;
/// Most lines of one EasyBuild message read after its first.
const entry_lines = 200;
/// The `schema_version` of what `--json` prints. Dropping or renaming a
/// field, or changing what one means, takes a new version; adding a field
/// does not.
pub const schema_version = 1;

fn die(comptime fmt: []const u8, args: anytype) noreturn {
    cli.die(tool, fmt, args);
}

const Warnings = struct {
    quiet: bool = false,

    fn warn(self: Warnings, comptime fmt: []const u8, args: anytype) void {
        if (self.quiet) return;
        cli.err(tool ++ ": " ++ fmt ++ "\n", args);
    }
};

fn warn(comptime fmt: []const u8, args: anytype) void {
    cli.err(tool ++ ": " ++ fmt ++ "\n", args);
}

/// EasyBuild 5's steps: the name its session log, its failure messages and
/// `--stop` use (easybuild/tools/hooks.py), and the description it
/// announces the step with on the terminal, `== DESCRIPTION...`
/// (`EasyBlock.get_steps`, easybuild/framework/easyblock.py).
const steps = [_]struct { name: []const u8, said: []const u8 }{
    .{ .name = "fetch", .said = "fetching files and verifying checksums" },
    .{ .name = "ready", .said = "creating build dir, resetting environment" },
    .{ .name = "extract", .said = "unpacking" },
    .{ .name = "patch", .said = "patching" },
    .{ .name = "prepare", .said = "preparing" },
    .{ .name = "configure", .said = "configuring" },
    .{ .name = "build", .said = "building" },
    .{ .name = "test", .said = "testing" },
    .{ .name = "install", .said = "installing" },
    .{ .name = "extensions", .said = "taking care of extensions" },
    .{ .name = "postiter", .said = "restore after iterating" },
    .{ .name = "postproc", .said = "postprocessing" },
    .{ .name = "sanitycheck", .said = "sanity checking" },
    .{ .name = "cleanup", .said = "cleaning up" },
    .{ .name = "module", .said = "creating module" },
    .{ .name = "permissions", .said = "permissions" },
    .{ .name = "package", .said = "packaging" },
    .{ .name = "testcases", .said = "running test cases" },
};

/// Why a log could not be read: the system's error, no memory, 1 GiB or
/// more of text, or a `.gz` that is not gzip or is damaged.
pub const ReadError = sys.Error || Allocator.Error || error{ StreamTooLong, BadGzip };

/// The text of the regular file `dir/name`, through gzip when the name ends
/// in `.gz`. A symbolic link is not followed.
pub fn readLog(gpa: Allocator, dir: fsx.fd_t, name: []const u8) ReadError![]u8 {
    const fd = try fsx.openReadOnlyNoAtime(dir, name, false);
    defer sys.close(fd);
    const st = try fsx.fstat(fd);
    if (!st.isReg()) {
        if (st.isLink()) return error.SymLink;
        if (st.isDir()) return error.IsDir;
        return error.NotRegularFile;
    }
    const raw = try fsx.readAll(gpa, fd, read_limit);
    fsx.adviseDontNeed(fd);
    if (!std.mem.endsWith(u8, name, ".gz")) return raw;
    defer gpa.free(raw);
    return gunzip(gpa, raw);
}

/// Bytes `gzip -d` would yield from `raw`, members one after another.
/// `read_limit` or more of them is an error. Zero bytes after the last
/// member are padding, as `gzip -d` treats them. `logs.gunzip` does
/// this read.
pub fn gunzip(gpa: Allocator, raw: []const u8) (Allocator.Error || error{ StreamTooLong, BadGzip })![]u8 {
    return logs.gunzip(gpa, raw, read_limit);
}

/// A line of a log: its text without the newline, its number from 1, and
/// the offset of its first byte.
const Line = struct { text: []const u8, no: usize, start: usize };

const Lines = struct {
    text: []const u8,
    pos: usize = 0,
    no: usize = 0,

    fn next(it: *Lines) ?Line {
        if (it.pos >= it.text.len) return null;
        const start = it.pos;
        const end = std.mem.findScalarPos(u8, it.text, start, '\n') orelse it.text.len;
        it.pos = end + 1;
        it.no += 1;
        return .{ .text = std.mem.trimEnd(u8, it.text[start..end], "\r"), .no = it.no, .start = start };
    }
};

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

/// Whether `line` is a compiler's or a linker's error, the line a failed
/// build command's output names its cause in:
/// - a C or C++ compiler's error at a source line, as GCC and Clang print
///   it, `FILE:LINE: error: ...` or `FILE:LINE:COLUMN: fatal error: ...`,
///   or as nvcc does, `FILE(LINE): error: ...`;
/// - a linker's `undefined reference to SYMBOL` or `cannot find -lNAME`,
///   as GNU ld prints them, or `undefined symbol: SYMBOL`, as lld and mold
///   do.
/// A compiler's error without a source line, such as an unknown option, is
/// not one.
pub fn isCompilerOrLinkerError(line: []const u8) bool {
    for ([_][]const u8{ "undefined reference to ", "undefined symbol: ", "cannot find -l" }) |s| {
        if (std.mem.find(u8, line, s) != null) return true;
    }
    for ([_][]const u8{ ": error:", ": fatal error:" }) |s| {
        var pos: usize = 0;
        while (std.mem.findPos(u8, line, pos, s)) |at| : (pos = at + 1) {
            if (endsInSourceLine(line[0..at])) return true;
        }
    }
    return false;
}

/// Whether `s` ends in a place in a source file: `FILE:LINE`,
/// `FILE:LINE:COLUMN` or `FILE(LINE)`.
fn endsInSourceLine(s: []const u8) bool {
    if (std.mem.endsWith(u8, s, ")")) {
        const open = std.mem.findScalarLast(u8, s, '(') orelse return false;
        return open > 0 and isNumber(s[open + 1 .. s.len - 1]);
    }
    var file = s;
    var numbers: usize = 0;
    while (numbers < 2) : (numbers += 1) {
        const colon = std.mem.findScalarLast(u8, file, ':') orelse break;
        if (!isNumber(file[colon + 1 ..])) break;
        file = file[0..colon];
    }
    return numbers > 0 and file.len > 0;
}

fn isNumber(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

const space = " \t\r\n\x0b\x0c";

/// The next byte of `line` at `i` that is not inside an ANSI colour
/// sequence, or null at the end of the line. `i` advances past that byte,
/// or past the sequence when the byte was one.
fn nextVisible(line: []const u8, i: *usize) ?u8 {
    while (i.* < line.len) {
        if (line[i.*] == 0x1b and i.* + 1 < line.len and line[i.* + 1] == '[') {
            var j = i.* + 2;
            while (j < line.len and (std.ascii.isDigit(line[j]) or line[j] == ';')) j += 1;
            if (j < line.len and std.ascii.isAlphabetic(line[j])) {
                i.* = j + 1;
                continue;
            }
        }
        const c = line[i.*];
        i.* += 1;
        return c;
    }
    return null;
}

/// Whether the visible text of `line` starts with `prefix`.
fn visibleStartsWith(line: []const u8, prefix: []const u8) bool {
    var i: usize = 0;
    for (prefix) |p| {
        const c = nextVisible(line, &i) orelse return false;
        if (c != p) return false;
    }
    return true;
}

/// `line` without its ANSI escape sequences, as EasyBuild's coloured output
/// on a terminal has them.
fn visible(arena: Allocator, line: []const u8) Allocator.Error![]const u8 {
    if (std.mem.findScalar(u8, line, 0x1b) == null) return line;
    var out: std.ArrayList(u8) = try .initCapacity(arena, line.len);
    var i: usize = 0;
    while (nextVisible(line, &i)) |c| out.appendAssumeCapacity(c);
    return out.items;
}

/// The step a line starts: EasyBuild's announcement of it on the terminal,
/// `== DESCRIPTION...`, or `Starting STEP step` in the session log. Any
/// other announcement, such as `== resolving dependencies ...`, starts
/// none.
fn stepStarted(arena: Allocator, raw: []const u8) Allocator.Error!?[]const u8 {
    const line = try visible(arena, raw);
    if (std.mem.startsWith(u8, line, "== ")) for (steps) |s| {
        const rest = line[3..];
        if (std.mem.startsWith(u8, rest, s.said) and std.mem.startsWith(u8, rest[s.said.len..], "...")) return s.name;
    };
    const word = "Starting ";
    var pos: usize = 0;
    while (std.mem.findPos(u8, line, pos, word)) |at| : (pos = at + 1) {
        if (at > 0 and isWord(line[at - 1])) continue;
        const s = at + word.len;
        var e = s;
        while (e < line.len and isWord(line[e])) e += 1;
        if (e == s or !std.mem.startsWith(u8, line[e..], " step")) continue;
        if (e + 5 < line.len and isWord(line[e + 5])) continue;
        return line[s..e];
    }
    return null;
}

/// The step EasyBuild's failure message names, `... in STEP step for
/// NAME.eb`; the first, should it name more than one.
fn stepNamed(entry: []const u8) ?[]const u8 {
    var best: ?struct { at: usize, step: []const u8 } = null;
    for (steps) |s| {
        var buf: [32]u8 = undefined;
        const needle = std.fmt.bufPrint(&buf, " in {s} step", .{s.name}) catch unreachable;
        const at = std.ascii.findIgnoreCase(entry, needle) orelse continue;
        if (best == null or at < best.?.at) best = .{ .at = at, .step = s.name };
    }
    return if (best) |b| b.step else null;
}

/// What follows `marker` in `line`, at its first occurrence.
fn after(line: []const u8, marker: []const u8) ?[]const u8 {
    const i = std.mem.find(u8, line, marker) orelse return null;
    return line[i + marker.len ..];
}

/// Seconds in one EasyBuild duration unit: `day`, `hour`, `min` or `sec`,
/// by the start of the word, as in `days` or `secs`.
fn durationScale(unit: []const u8) ?u64 {
    if (std.mem.startsWith(u8, unit, "day")) return 86400;
    if (std.mem.startsWith(u8, unit, "hour")) return 3600;
    if (std.mem.startsWith(u8, unit, "min")) return 60;
    if (std.mem.startsWith(u8, unit, "sec")) return 1;
    return null;
}

/// The seconds in the last `(took DURATION)` of `entry`, DURATION as
/// EasyBuild writes one: `< 1 sec`, `48 secs`, `2 mins 24 secs`,
/// `1 hour 0 mins 5 secs`, `1 day 2 hours`.
pub fn tookSeconds(entry: []const u8) ?u64 {
    const at = std.mem.findLast(u8, entry, "(took ") orelse return null;
    const s = at + "(took ".len;
    const end = std.mem.findScalarPos(u8, entry, s, ')') orelse return null;
    var dur: EntryScan.Dur = .{};
    for (entry[s..end]) |c| dur.byte(c);
    return dur.close();
}

/// Which log a text is: EasyBuild's session log, or its output on the
/// terminal, kept as NAME.stdout.log.
pub const Source = enum { session, stdout };

/// What `analyze` reads in a log; slices point into the log's text or are
/// constants.
pub const Analysis = struct {
    /// `NAME/VERSION` from EasyBuild's `building and installing` line.
    package: ?[]const u8 = null,
    /// The path in EasyBuild's `processing EasyBuild easyconfig` line.
    easyconfig: ?[]const u8 = null,
    /// The EasyBuild step the build failed in, or the log ends in.
    step: ?[]const u8 = null,
    /// Whether the log records the failure.
    failed: bool = false,
    /// EasyBuild's own message for the failure, its first line.
    message: ?[]const u8 = null,
    /// The seconds EasyBuild says the installation took.
    duration_s: ?u64 = null,
    /// The line that shows the error.
    error_line: ?Line = null,
};

/// EasyBuild's message in a line that reports an error, or null when the
/// line reports none: `EasyBuild encountered an error: MESSAGE (at
/// FILE:LINE in FUNCTION)` in a session log, `ERROR: MESSAGE` on the
/// terminal.
fn reportOf(line: []const u8, source: Source) ?[]const u8 {
    switch (source) {
        .session => {
            const m = after(line, "EasyBuild encountered an error: ") orelse return null;
            if (std.mem.endsWith(u8, m, ")")) if (std.mem.findLast(u8, m, " (at ")) |i| return m[0..i];
            return m;
        },
        .stdout => return if (std.mem.startsWith(u8, line, "ERROR: ")) std.mem.trim(u8, line[7..], space) else null,
    }
}

const ended_marker = "installation ended unsuccessfully";

/// What `why` and `history` need from the EasyBuild entry at offset `from`:
/// the step it names, the seconds in its last `(took ...)`, and, when
/// `keep_message` is set, the message with that duration cut off. White
/// space is collapsed and ANSI escapes are removed, as they are for a step
/// announcement. On the terminal EasyBuild wraps at 80 columns; with
/// `unwrap`, a visible line of 80 bytes or more without white space runs
/// on into the next line. The message keeps at most `line_limit` bytes.
/// The rest of the entry is not stored, so a failure line as long as the
/// log does not ask for that line a second time.
const EntryRead = struct {
    step: ?[]const u8 = null,
    duration_s: ?u64 = null,
    message: ?[]const u8 = null,
};

fn entryOf(arena: Allocator, text: []const u8, from: usize, unwrap: bool, keep_message: bool) Allocator.Error!EntryRead {
    comptime {
        for (steps) |s| if (4 + s.name.len + 5 > 32) @compileError("step name does not fit the entry tail");
    }
    var scan: EntryScan = .{ .arena = arena, .keep_message = keep_message };
    var it: Lines = .{ .text = text, .pos = from };
    var n: usize = 0;
    var fold = false;
    while (it.next()) |l| : (n += 1) {
        if (n > entry_lines or (n > 0 and visibleStartsWith(l.text, "== "))) break;
        fold = scan.consume(l.text, fold, unwrap);
    }
    return scan.finish();
}

/// One pass over the flattened entry. The tail holds the last bytes, enough
/// for ` in sanitycheck step` and for ` (took `.
const EntryScan = struct {
    arena: Allocator,
    keep_message: bool,
    nfed: usize = 0,
    tail: [32]u8 = undefined,
    collecting: bool = false,
    dur: Dur = .{},
    dur_value: ?u64 = null,
    step: ?[]const u8 = null,
    step_at: ?usize = null,
    skipped: usize = 0,
    trimming: bool = true,
    msg: [line_limit]u8 = undefined,
    msg_len: usize = 0,
    msg_i: usize = 0,
    cut: ?usize = null,

    /// The seconds parser for the text after `(took `. `tookSeconds`
    /// feeds its slice through this parser. A later `(took ` replaces
    /// an earlier one, including one that never reaches `)`.
    const Dur = struct {
        first: bool = true,
        lt: bool = false,
        failed: bool = false,
        any: bool = false,
        expect_num: bool = true,
        in_tok: bool = false,
        tok_long: bool = false,
        total: u64 = 0,
        pending: u64 = 0,
        tok: [20]u8 = undefined,
        tok_len: usize = 0,

        fn byte(self: *Dur, c: u8) void {
            if (self.lt or self.failed) return;
            if (self.first) {
                self.first = false;
                if (c == '<') {
                    self.lt = true;
                    return;
                }
            }
            if (c == ' ') {
                if (self.in_tok) self.finishTok();
                return;
            }
            if (!self.in_tok) {
                self.in_tok = true;
                self.tok_len = 0;
                self.tok_long = false;
            }
            if (self.tok_len < self.tok.len) {
                self.tok[self.tok_len] = c;
                self.tok_len += 1;
            } else self.tok_long = true;
        }

        fn finishTok(self: *Dur) void {
            self.in_tok = false;
            if (self.failed) return;
            const t = self.tok[0..self.tok_len];
            if (self.expect_num) {
                if (self.tok_long) {
                    self.failed = true;
                    return;
                }
                self.pending = std.fmt.parseInt(u64, t, 10) catch {
                    self.failed = true;
                    return;
                };
                self.expect_num = false;
                return;
            }
            const scale = durationScale(t) orelse {
                self.failed = true;
                return;
            };
            const scaled = std.math.mul(u64, self.pending, scale) catch {
                self.failed = true;
                return;
            };
            self.total = std.math.add(u64, self.total, scaled) catch {
                self.failed = true;
                return;
            };
            self.any = true;
            self.expect_num = true;
        }

        fn close(self: *Dur) ?u64 {
            if (self.lt) return 0;
            if (self.in_tok) self.finishTok();
            if (self.failed or !self.expect_num or !self.any) return null;
            return self.total;
        }
    };

    fn consume(self: *EntryScan, line: []const u8, fold: bool, unwrap: bool) bool {
        var i: usize = 0;
        var len: usize = 0;
        var spaced = false;
        var first = true;
        var in_word = false;
        while (nextVisible(line, &i)) |c| {
            len += 1;
            if (std.ascii.isWhitespace(c)) {
                spaced = true;
                in_word = false;
                continue;
            }
            if (!in_word) {
                if (self.nfed > 0 and !(first and fold)) self.feed(' ');
                first = false;
                in_word = true;
            }
            self.feed(c);
        }
        return unwrap and len >= 80 and !spaced;
    }

    fn feed(self: *EntryScan, c: u8) void {
        self.tail[self.nfed % self.tail.len] = c;
        self.nfed += 1;
        if (c == ' ' and self.endsWith("(took ", false)) {
            self.collecting = true;
            self.dur = .{};
            self.dur_value = null;
        } else if (self.collecting) {
            if (c == ')') {
                self.dur_value = self.dur.close();
                self.collecting = false;
            } else self.dur.byte(c);
        }
        if (c == 'p' or c == 'P') self.noteStep();
        self.noteMessage(c);
    }

    fn endsWith(self: *const EntryScan, needle: []const u8, ignore_case: bool) bool {
        if (self.nfed < needle.len or needle.len > self.tail.len) return false;
        for (needle, 0..) |want, k| {
            const got = self.tail[(self.nfed - needle.len + k) % self.tail.len];
            if (ignore_case) {
                if (std.ascii.toLower(got) != std.ascii.toLower(want)) return false;
            } else if (got != want) return false;
        }
        return true;
    }

    fn noteStep(self: *EntryScan) void {
        if (!self.endsWith(" step", true)) return;
        for (steps) |s| {
            var buf: [32]u8 = undefined;
            const needle = std.fmt.bufPrint(&buf, " in {s} step", .{s.name}) catch unreachable;
            if (!self.endsWith(needle, true)) continue;
            const start = self.nfed - needle.len;
            if (self.step_at == null or start < self.step_at.?) {
                self.step = s.name;
                self.step_at = start;
            }
        }
    }

    /// The message is the flattened entry after `ended_marker`, with `:` and
    /// spaces trimmed from its start, cut at the last ` (took `. Bytes past
    /// `line_limit` are counted, so a duration past the cap still ends the
    /// message, but they are not stored.
    fn noteMessage(self: *EntryScan, c: u8) void {
        if (!self.keep_message) return;
        if (self.skipped < ended_marker.len) {
            self.skipped += 1;
            return;
        }
        if (self.trimming) {
            if (c == ':' or c == ' ') return;
            self.trimming = false;
        }
        if (self.msg_i < line_limit) {
            self.msg[self.msg_i] = c;
            self.msg_len = self.msg_i + 1;
        }
        self.msg_i += 1;
        if (self.msg_i >= " (took ".len and c == ' ' and self.endsWith(" (took ", false))
            self.cut = self.msg_i - " (took ".len;
    }

    fn finish(self: *EntryScan) Allocator.Error!EntryRead {
        const duration_s = if (self.collecting) null else self.dur_value;
        var message: ?[]const u8 = null;
        if (self.keep_message) {
            var end: usize = self.msg_len;
            if (self.cut) |at| if (at < end) {
                end = at;
            };
            if (end > 0) {
                const clipped = clip(self.msg[0..end]);
                if (clipped.len > 0) message = try self.arena.dupe(u8, clipped);
            }
        }
        return .{ .step = self.step, .duration_s = duration_s, .message = message };
    }
};

/// EasyBuild's message from offset `from` in `text` to the end of its entry,
/// the lines before the next that starts with `== `, with each run of white
/// space made one space. ANSI escapes are removed first, as they are for a
/// step announcement: a coloured line does not start with those bytes.
/// On the terminal EasyBuild wraps at 80 columns, folding a longer word
/// over whole lines; with `unwrap`, a visible line of 80 bytes or more
/// without white space is such a fold, and runs on into the next line.
fn flatEntry(arena: Allocator, text: []const u8, from: usize, unwrap: bool) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    // Stripped lines are discarded with this arena. Only the flattened
    // entry, which is the path the caller keeps, goes into `arena`.
    var scratch_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer scratch_state.deinit();
    const tmp = scratch_state.allocator();
    var it: Lines = .{ .text = text, .pos = from };
    var n: usize = 0;
    var fold = false;
    while (it.next()) |l| : (n += 1) {
        _ = scratch_state.reset(.retain_capacity);
        const shown = try visible(tmp, l.text);
        if (n > entry_lines or (n > 0 and std.mem.startsWith(u8, shown, "== "))) break;
        var words = std.mem.tokenizeAny(u8, shown, space);
        var first = true;
        while (words.next()) |w| : (first = false) {
            if (out.items.len > 0 and !(first and fold)) try out.append(arena, ' ');
            try out.appendSlice(arena, w);
        }
        fold = unwrap and shown.len >= 80 and std.mem.findAny(u8, shown, space) == null;
    }
    return out.items;
}

/// The easyconfig path when the terminal wrapped it past `from`, the start
/// of the label line. The label keeps a trailing space and the path
/// follows, folded at 80 columns the way `flatEntry` undoes a `FAILED`
/// entry. An announcement, which starts with `== `, is not a path.
fn easyconfigWrapped(arena: Allocator, text: []const u8, from: usize) Allocator.Error!?[]const u8 {
    const nl = std.mem.findScalarPos(u8, text, from, '\n') orelse return null;
    if (nl + 1 >= text.len) return null;
    const v = std.mem.trim(u8, try flatEntry(arena, text, nl + 1, true), space);
    if (v.len == 0 or std.mem.startsWith(u8, v, "== ")) return null;
    return v;
}

fn retain(arena: Allocator, copied: bool, s: []const u8) Allocator.Error![]const u8 {
    return if (copied) try arena.dupe(u8, s) else s;
}

/// Index of `ended_marker` when `line` is a real failure record. A quoted or
/// debug mention of the phrase, without `FAILED:` on that same line, is not.
fn failureRecord(line: []const u8) ?usize {
    const at = std.ascii.findIgnoreCase(line, ended_marker) orelse return null;
    if (std.mem.find(u8, line, "FAILED:") == null) return null;
    return at;
}

/// What a log records about its build's failure. On the terminal the last
/// `FAILED:` line that says the installation ended unsuccessfully carries
/// the message (an earlier `ERROR:` may only say `Shell command failed!`).
/// In a session log that line is the same `FAILED:` record; the message
/// stays the earlier `EasyBuild encountered an error` when the log has one.
/// A quoted mention of the phrase is not that line. The step is the one
/// that entry names; else the last step the log shows starting before the
/// failure, or before its end when it records none. The error line is the
/// first compiler or linker error from that step's start to EasyBuild's
/// error line, as a failed command's output in a session log has one;
/// without one, EasyBuild's error line. A session log shows no error before
/// its first step, as what comes before is EasyBuild dumping its
/// configuration.
pub fn analyze(arena: Allocator, text: []const u8, source: Source) Allocator.Error!Analysis {
    var a: Analysis = .{};
    var last_step: ?[]const u8 = null;
    var candidate: ?Line = null;
    var report: ?Line = null;
    var ended: ?Line = null;
    var ended_at: usize = 0;
    var ended_candidate: ?Line = null;
    var ended_step: ?[]const u8 = null;
    var ended_package: ?[]const u8 = null;
    var ended_easyconfig: ?[]const u8 = null;
    var ended_message: ?[]const u8 = null;
    var ended_report: ?Line = null;
    // Coloured lines are stripped here and discarded on the next line. The
    // command arena keeps only the package, easyconfig, message, and step.
    var scratch_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer scratch_state.deinit();
    const tmp = scratch_state.allocator();
    var it: Lines = .{ .text = text };
    while (it.next()) |l| {
        _ = scratch_state.reset(.retain_capacity);
        // The failure line can be as long as the log. Do not copy it here.
        // `entryOf` reads the step, the duration and the message from it.
        if (failureRecord(l.text)) |at| {
            ended = l;
            ended_at = l.start + at;
            ended_candidate = candidate;
            ended_step = last_step;
            ended_package = a.package;
            ended_easyconfig = a.easyconfig;
            ended_message = a.message;
            ended_report = report;
            candidate = null;
            continue;
        }
        if (report != null and source == .session) continue;
        const copied = std.mem.findScalar(u8, l.text, 0x1b) != null;
        const shown = try visible(tmp, l.text);
        if (try stepStarted(tmp, shown)) |s| {
            last_step = try retain(arena, copied, s);
            candidate = null;
        } else if (after(shown, "building and installing ")) |rest| {
            const pkg = std.mem.trimEnd(u8, std.mem.trim(u8, rest, space), ".");
            a.package = try retain(arena, copied, pkg);
        } else if (after(shown, "processing EasyBuild easyconfig ")) |rest| {
            const p = std.mem.trim(u8, rest, space);
            if (p.len > 0) {
                a.easyconfig = try retain(arena, copied, p);
            } else if (source == .stdout) {
                if (try easyconfigWrapped(arena, text, l.start)) |path| a.easyconfig = path;
            }
        }
        if (report == null) if (reportOf(shown, source)) |m| {
            report = l;
            a.message = try retain(arena, copied, m);
            continue;
        };
        if (candidate == null and (source == .stdout or last_step != null) and isCompilerOrLinkerError(shown))
            candidate = l;
    }
    if (ended) |e| {
        a.package = ended_package;
        a.easyconfig = ended_easyconfig;
        const keep_message = ended_report == null or source == .stdout;
        const entry = try entryOf(arena, text, ended_at, source == .stdout, keep_message);
        a.step = entry.step orelse ended_step;
        a.duration_s = entry.duration_s;
        if (keep_message) {
            report = e;
            a.message = entry.message;
        } else {
            report = ended_report;
            a.message = ended_message;
        }
    } else a.step = last_step;
    if (report) |r| {
        a.failed = true;
        const cand = if (ended != null) ended_candidate else candidate;
        a.error_line = if (cand) |c| (if (c.no < r.no) c else r) else r;
    }
    return a;
}

/// How a build went.
pub const Outcome = enum { success, failed, unknown };

/// How a build went, by its output, and the seconds EasyBuild says it took.
pub const Verdict = struct { outcome: Outcome = .unknown, duration_s: ?u64 = null };

/// How the EasyBuild run a log of its terminal output records went: the
/// last `COMPLETED: Installation ended successfully` or `FAILED:
/// Installation ended unsuccessfully` decides, with the duration in it; a
/// line starting with `ERROR:` after a success, or without either, is a
/// failure. ANSI escapes are removed before that test, as they are for a
/// step announcement.
pub fn verdict(arena: Allocator, text: []const u8) Allocator.Error!Verdict {
    var v: Verdict = .{};
    var it: Lines = .{ .text = text };
    while (it.next()) |l| {
        if (std.mem.find(u8, l.text, "COMPLETED: Installation ended successfully")) |i| {
            const entry = try entryOf(arena, text, l.start + i, true, false);
            v = .{ .outcome = .success, .duration_s = entry.duration_s };
        } else if (std.mem.find(u8, l.text, "FAILED: Installation ended unsuccessfully")) |i| {
            const entry = try entryOf(arena, text, l.start + i, true, false);
            v = .{ .outcome = .failed, .duration_s = entry.duration_s };
        } else if (v.outcome != .failed and visibleStartsWith(l.text, "ERROR:")) {
            v = .{ .outcome = .failed };
        }
    }
    return v;
}

/// A line cut to `line_limit` bytes, at a character boundary.
fn clip(line: []const u8) []const u8 {
    if (line.len <= line_limit) return line;
    var end: usize = line_limit;
    while (end > 0 and line[end] & 0xC0 == 0x80) end -= 1;
    return line[0..end];
}

/// `s` with each byte that is not part of a UTF-8 character replaced by
/// U+FFFD, as JSON text is UTF-8. Shared with `loads`, `used`, `usage`,
/// and `pending`, which need the same repair for a module name or a
/// record path.
const utf8 = utf8_text.utf8;

/// A copy of `s` in `arena`, as `utf8` gives it.
fn own(arena: Allocator, s: ?[]const u8) Allocator.Error!?[]const u8 {
    const x = s orelse return null;
    return if (std.unicode.utf8ValidateSlice(x)) try arena.dupe(u8, x) else try utf8(arena, x);
}

/// The line that shows a failure's error, with the lines either side of it.
const ErrorLine = struct {
    line: usize,
    text: []const u8,
    before: []const []const u8,
    after: []const []const u8,
};

/// `l` and up to `context_lines` lines either side of it, each clipped,
/// copied out of `text`.
fn errorLine(arena: Allocator, text: []const u8, l: Line) Allocator.Error!ErrorLine {
    var before: std.ArrayList([]const u8) = .empty;
    var s = l.start;
    while (before.items.len < context_lines and s > 0) {
        const begin = if (std.mem.findScalarLast(u8, text[0 .. s - 1], '\n')) |p| p + 1 else 0;
        try before.append(arena, (try own(arena, clip(std.mem.trimEnd(u8, text[begin .. s - 1], "\r")))).?);
        s = begin;
    }
    std.mem.reverse([]const u8, before.items);
    var rest: std.ArrayList([]const u8) = .empty;
    var it: Lines = .{ .text = text, .pos = l.start };
    _ = it.next();
    while (rest.items.len < context_lines) {
        const x = it.next() orelse break;
        try rest.append(arena, (try own(arena, clip(x.text))).?);
    }
    return .{
        .line = l.no,
        .text = (try own(arena, clip(l.text))).?,
        .before = before.items,
        .after = rest.items,
    };
}

/// A failed build, as `why` reports it and `--json` prints it. Its target
/// is null for a build in the run's own directory.
const Failure = struct {
    target: ?[]const u8,
    name: []const u8,
    package: ?[]const u8,
    easyconfig: ?[]const u8,
    step: ?[]const u8,
    message: ?[]const u8,
    duration_s: ?u64,
    log: ?[]const u8,
    @"error": ?ErrorLine,
};

const Counts = struct {
    success: usize = 0,
    failed: usize = 0,
    unknown: usize = 0,

    fn add(c: *Counts, o: Outcome) void {
        switch (o) {
            .success => c.success += 1,
            .failed => c.failed += 1,
            .unknown => c.unknown += 1,
        }
    }
};

const WhyReport = struct {
    schema_version: u32 = schema_version,
    kind: []const u8 = "why",
    run: []const u8,
    run_dir: []const u8,
    counts: Counts,
    failures: []const Failure,
};

const Kind = enum { stdout, session };

const dir_buf_len: usize = 64 * 1024;
const stat_nofollow_cached: u32 = linux.AT.SYMLINK_NOFOLLOW | linux.AT.NO_AUTOMOUNT | linux.AT.STATX_DONT_SYNC;

fn isKind(dir: fsx.fd_t, e: fsx.Entry, want: u8) bool {
    if (e.type == want) return true;
    if (e.type != fsx.DT.UNKNOWN) return false;
    const st = fsx.statAtFlags(dir, e.name, stat_nofollow_cached, fsx.meta_statx_mask) catch return false;
    return switch (want) {
        fsx.DT.DIR => st.isDir(),
        fsx.DT.REG => st.isReg(),
        else => false,
    };
}

const log_names = [_]struct { []const u8, Kind }{
    .{ ".stdout.log", .stdout },        .{ ".stdout.log.gz", .stdout },
    .{ ".failed.ebout.log", .session }, .{ ".failed.ebout.log.gz", .session },
};

/// Which of a build's logs a file in a target directory is, and the
/// build's NAME.
fn logOf(file: []const u8) ?struct { Kind, []const u8 } {
    for (log_names) |n| {
        if (file.len > n[0].len and std.mem.endsWith(u8, file, n[0])) return .{ n[1], file[0 .. file.len - n[0].len] };
    }
    return null;
}

/// A build a target directory has logs of: EasyBuild's output, which every
/// build has, and the session log `failed` kept for a failed one.
const Build = struct {
    name: []const u8,
    stdout: ?[]const u8 = null,
    stdout_alt: ?[]const u8 = null,
    session: ?[]const u8 = null,
    session_alt: ?[]const u8 = null,

    fn lessThan(_: void, a: Build, b: Build) bool {
        return std.mem.lessThan(u8, a.name, b.name);
    }
};

/// The builds in a target directory, by NAME. Of a plain log and its `.gz`,
/// the plain one is preferred when it has text: rotate removes it only once
/// the `.gz` is whole. A missing, empty, or unreadable plain file falls
/// back to that `.gz`.
fn buildsIn(gpa: Allocator, arena: Allocator, dir: fsx.fd_t, dir_s: []const u8) Allocator.Error![]const Build {
    return buildsInWarned(gpa, arena, dir, dir_s, .{});
}

fn buildsInWarned(gpa: Allocator, arena: Allocator, dir: fsx.fd_t, dir_s: []const u8, warnings: Warnings) Allocator.Error![]const Build {
    var map: std.StringArrayHashMapUnmanaged(Build) = .empty;
    var dir_buf: [dir_buf_len]u8 align(8) = undefined;
    var it = fsx.DirIter.initBorrowed(dir, &dir_buf);
    defer it.deinit(gpa);
    while (it.next() catch |err| {
        warnings.warn("cannot read {s}: {t}", .{ dir_s, err });
        return &.{};
    }) |e| {
        const kind, const name = logOf(e.name) orelse continue;
        if (!isKind(dir, e, fsx.DT.REG)) continue;
        const gop = try map.getOrPut(arena, try arena.dupe(u8, name));
        if (!gop.found_existing) gop.value_ptr.* = .{ .name = gop.key_ptr.* };
        const gz_name = std.mem.endsWith(u8, e.name, ".gz");
        const slot = switch (kind) {
            .stdout => &gop.value_ptr.stdout,
            .session => &gop.value_ptr.session,
        };
        const alt = switch (kind) {
            .stdout => &gop.value_ptr.stdout_alt,
            .session => &gop.value_ptr.session_alt,
        };
        if (slot.* == null) {
            slot.* = try arena.dupe(u8, e.name);
        } else if (gz_name and !std.mem.endsWith(u8, slot.*.?, ".gz")) {
            if (alt.* == null) alt.* = try arena.dupe(u8, e.name);
        } else if (!gz_name and std.mem.endsWith(u8, slot.*.?, ".gz")) {
            if (alt.* == null) alt.* = slot.*;
            slot.* = try arena.dupe(u8, e.name);
        }
    }
    std.mem.sort(Build, map.values(), {}, Build.lessThan);
    return map.values();
}

/// The text of one of a build's logs, or null, with a message, when it
/// cannot be read.
fn readOrWarn(gpa: Allocator, dir: fsx.fd_t, dir_s: []const u8, name: []const u8, warnings: Warnings) ?[]u8 {
    return readLog(gpa, dir, name) catch |err| {
        warnings.warn("cannot read {s}/{s}: {t}", .{ dir_s, name, err });
        return null;
    };
}

fn readNonEmpty(gpa: Allocator, dir: fsx.fd_t, dir_s: []const u8, name: []const u8, warnings: Warnings) ?[]u8 {
    const text = readOrWarn(gpa, dir, dir_s, name, warnings) orelse return null;
    if (text.len != 0) return text;
    gpa.free(text);
    return null;
}

/// `plain` when it has text, otherwise `alt`. `plain` is already the `.gz`
/// when that is the only file; a non-empty plain log wins when both exist.
fn readEither(gpa: Allocator, dir: fsx.fd_t, dir_s: []const u8, plain: ?[]const u8, alt: ?[]const u8, warnings: Warnings) ?struct { []const u8, []u8 } {
    if (plain) |name| if (readNonEmpty(gpa, dir, dir_s, name, warnings)) |text| return .{ name, text };
    if (alt) |name| if (readNonEmpty(gpa, dir, dir_s, name, warnings)) |text| return .{ name, text };
    return null;
}

const ReadOutcome = struct {
    verdict: Verdict = .{},
    log_name: ?[]const u8 = null,
};

fn readOutcome(gpa: Allocator, arena: Allocator, dir: fsx.fd_t, dir_s: []const u8, b: Build) Allocator.Error!ReadOutcome {
    return readOutcomeWarned(gpa, arena, dir, dir_s, b, .{});
}

fn readOutcomeWarned(gpa: Allocator, arena: Allocator, dir: fsx.fd_t, dir_s: []const u8, b: Build, warnings: Warnings) Allocator.Error!ReadOutcome {
    var out: ReadOutcome = .{};
    if (readEither(gpa, dir, dir_s, b.stdout, b.stdout_alt, warnings)) |got| {
        const name, const text = got;
        defer gpa.free(text);
        out.verdict = try verdict(arena, text);
        out.log_name = name;
    }
    if (out.verdict.outcome == .unknown and (b.session != null or b.session_alt != null))
        out.verdict.outcome = .failed;
    return out;
}

/// How a build went: EasyBuild's output says; when it does not, a kept
/// session log means it failed. An empty, missing, or unreadable plain log
/// falls back to its `.gz`.
fn outcomeOf(gpa: Allocator, arena: Allocator, dir: fsx.fd_t, dir_s: []const u8, b: Build) Allocator.Error!Verdict {
    return outcomeOfWarned(gpa, arena, dir, dir_s, b, .{});
}

fn outcomeOfWarned(gpa: Allocator, arena: Allocator, dir: fsx.fd_t, dir_s: []const u8, b: Build, warnings: Warnings) Allocator.Error!Verdict {
    return (try readOutcomeWarned(gpa, arena, dir, dir_s, b, warnings)).verdict;
}

/// The failure a failed build's logs record: its kept session log when it
/// has one, else EasyBuild's output. An empty plain log falls back to `.gz`.
fn failureOf(gpa: Allocator, arena: Allocator, dir: fsx.fd_t, dir_s: []const u8, target: []const u8, b: Build, v: Verdict) Allocator.Error!Failure {
    return failureOfWarned(gpa, arena, dir, dir_s, target, b, v, .{}, null);
}

fn failureOfWarned(gpa: Allocator, arena: Allocator, dir: fsx.fd_t, dir_s: []const u8, target: []const u8, b: Build, v: Verdict, warnings: Warnings, cause_line: ?*?[]const u8) Allocator.Error!Failure {
    const use_session = b.session != null or b.session_alt != null;
    const source: Source = if (use_session) .session else .stdout;
    const primary = if (use_session) b.session else b.stdout;
    const alt = if (use_session) b.session_alt else b.stdout_alt;
    const fallback = primary orelse alt orelse b.stdout orelse b.stdout_alt.?;
    var log_name = fallback;
    var text_opt: ?[]u8 = null;
    if (readEither(gpa, dir, dir_s, primary, alt, warnings)) |got| {
        const name, const text = got;
        log_name = name;
        text_opt = text;
    }
    var f: Failure = .{
        .target = if (target.len == 0) null else try utf8(arena, target),
        .name = try utf8(arena, b.name),
        .package = null,
        .easyconfig = null,
        .step = null,
        .message = null,
        .duration_s = v.duration_s,
        .log = try utf8(arena, try std.fs.path.join(arena, &.{ dir_s, log_name })),
        .@"error" = null,
    };
    const text = text_opt orelse return f;
    defer gpa.free(text);
    const a = try analyze(arena, text, source);
    f.package = try own(arena, a.package);
    f.easyconfig = try own(arena, a.easyconfig);
    f.step = try own(arena, a.step);
    f.message = try own(arena, if (a.message) |m| clip(m) else null);
    f.duration_s = a.duration_s orelse v.duration_s;
    if (a.error_line) |l| f.@"error" = try errorLine(arena, text, l);
    if (cause_line) |slot| {
        const full: ?[]const u8 = if (a.error_line) |l| l.text else null;
        slot.* = try own(arena, try causeLine(arena, full));
    }
    return f;
}

/// `YYYYMMDD_HHMMSS` character shape, not a calendar date.
fn isRunShape(name: []const u8) bool {
    if (name.len != 15 or name[8] != '_') return false;
    for (name, 0..) |ch, i| if (i != 8 and !std.ascii.isDigit(ch)) return false;
    return true;
}

/// Whether a directory name is a run's: `YYYYMMDD_HHMMSS` and a real
/// timestamp, the same month, day, and clock check as `--since` / `--until`.
fn isRunName(name: []const u8) bool {
    _ = parseDateBound(name, false) catch return false;
    return true;
}

/// The runs directly under `root`, oldest first.
fn runsIn(gpa: Allocator, arena: Allocator, root: fsx.fd_t, root_s: []const u8) Allocator.Error![]const []const u8 {
    var runs: std.ArrayList([]const u8) = .empty;
    var dir_buf: [dir_buf_len]u8 align(8) = undefined;
    var it = fsx.DirIter.initBorrowed(root, &dir_buf);
    defer it.deinit(gpa);
    while (it.next() catch |err| die("cannot read ROOT {s}: {t}", .{ root_s, err })) |e| {
        if (!isRunName(e.name)) continue;
        if (!isKind(root, e, fsx.DT.DIR)) continue;
        try runs.append(arena, try arena.dupe(u8, e.name));
    }
    std.mem.sort([]const u8, runs.items, {}, lessThan);
    return runs.items;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

/// The directories a run keeps builds in: its own, as "", as `failed`
/// given the run as LOGDIR keeps them, then its target directories, by
/// name, as eb-pipeline's runs have them.
fn targetsIn(gpa: Allocator, arena: Allocator, run: fsx.fd_t, run_s: []const u8) Allocator.Error![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    try names.append(arena, "");
    var dir_buf: [dir_buf_len]u8 align(8) = undefined;
    var it = fsx.DirIter.initBorrowed(run, &dir_buf);
    defer it.deinit(gpa);
    while (it.next() catch |err| die("cannot read RUN {s}: {t}", .{ run_s, err })) |e| {
        if (e.name[0] == '.') continue;
        if (!isKind(run, e, fsx.DT.DIR)) continue;
        try names.append(arena, try arena.dupe(u8, e.name));
    }
    std.mem.sort([]const u8, names.items, {}, lessThan);
    return names.items;
}

/// A run's directory of builds `t`, the run's own when `t` is empty, with
/// its path; null, with a message, when it cannot be opened.
fn openBuilds(arena: Allocator, run: fsx.fd_t, run_s: []const u8, t: []const u8) Allocator.Error!?struct { fsx.fd_t, []const u8 } {
    return openBuildsWarned(arena, run, run_s, t, .{});
}

fn openBuildsWarned(arena: Allocator, run: fsx.fd_t, run_s: []const u8, t: []const u8, warnings: Warnings) Allocator.Error!?struct { fsx.fd_t, []const u8 } {
    const dir_s = if (t.len == 0) run_s else try std.fs.path.join(arena, &.{ run_s, t });
    const dir = fsx.openDir(run, if (t.len == 0) "." else t, false) catch |err| {
        warnings.warn("cannot open {s}: {t}", .{ dir_s, err });
        return null;
    };
    return .{ dir, dir_s };
}

/// Whether `dir/name` is a directory, not through a symbolic link.
fn isDirAt(dir: fsx.fd_t, name: []const u8) bool {
    const st = fsx.statAtFlags(dir, name, stat_nofollow_cached, fsx.meta_statx_mask) catch return false;
    return st.isDir();
}

fn plural(n: usize) []const u8 {
    return if (n == 1) "" else "s";
}

/// A duration as `48s`, `2m24s` or `1h00m05s`.
fn writeDuration(w: *std.Io.Writer, s: u64) std.Io.Writer.Error!void {
    if (s < 60) return w.print("{d}s", .{s});
    if (s < 3600) return w.print("{d}m{d:0>2}s", .{ s / 60, s % 60 });
    try w.print("{d}h{d:0>2}m{d:0>2}s", .{ s / 3600, s / 60 % 60, s % 60 });
}

fn writeFailure(w: *std.Io.Writer, f: Failure) std.Io.Writer.Error!void {
    try w.writeAll("\n");
    if (f.target) |t| try w.print("{s}/", .{t});
    try w.print("{s} failed", .{f.name});
    if (f.step) |s| try w.print(" in the {s} step", .{s}) else try w.writeAll(" before its first step");
    if (f.duration_s) |d| {
        try w.writeAll(", after ");
        try writeDuration(w, d);
    }
    try w.writeAll("\n");
    if (f.package) |p| try w.print("  package:    {s}\n", .{p});
    if (f.easyconfig) |e| try w.print("  easyconfig: {s}\n", .{e});
    if (f.message) |m| try w.print("  EasyBuild:  {s}\n", .{m});
    const e = f.@"error" orelse {
        if (f.log) |l| try w.print("  log:        {s} (no error recorded)\n", .{l});
        return;
    };
    try w.print("  log:        {s}:{d}\n", .{ f.log.?, e.line });
    var buf: [24]u8 = undefined;
    const width = (std.fmt.bufPrint(&buf, "{d}", .{e.line + e.after.len}) catch unreachable).len;
    for (e.before, 0..) |t, i| try writeContext(w, "      ", e.line - e.before.len + i, width, t);
    try writeContext(w, "    > ", e.line, width, e.text);
    for (e.after, 0..) |t, i| try writeContext(w, "      ", e.line + 1 + i, width, t);
}

fn writeContext(w: *std.Io.Writer, mark: []const u8, no: usize, width: usize, text: []const u8) std.Io.Writer.Error!void {
    try w.print("{s}{d:>[2]} |", .{ mark, no, width });
    if (text.len > 0) try w.print(" {s}", .{text});
    try w.writeAll("\n");
}

fn writeWhy(w: *std.Io.Writer, r: WhyReport) std.Io.Writer.Error!void {
    const total = r.counts.success + r.counts.failed + r.counts.unknown;
    try w.print("{s}: {d} failed build{s} of {d}\n", .{ r.run_dir, r.counts.failed, plural(r.counts.failed), total });
    for (r.failures) |f| try writeFailure(w, f);
}

fn writeJson(w: *std.Io.Writer, r: anytype) std.Io.Writer.Error!void {
    try std.json.Stringify.value(r, .{}, w);
    try w.writeAll("\n");
}

/// Print `r` on stdout, as text or as one line of JSON.
fn emit(gpa: Allocator, r: anytype, as_json: bool, comptime writeText: fn (*std.Io.Writer, @TypeOf(r)) std.Io.Writer.Error!void) void {
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    const res = if (as_json) writeJson(&out.writer, r) else writeText(&out.writer, r);
    res catch die("out of memory", .{});
    cli.put(1, out.written());
}

const why_help =
    \\eb-keep-logs why [RUN | --latest] [--target TARGET] [--package PACKAGE] [--since DATE] [--until DATE] [--root ROOT] [--json]
    \\
    \\Say why the builds of one run failed, from the logs it kept.
    \\With no RUN, the newest run under --root is read. --root defaults to
    \\the current directory. A run is a directory named YYYYMMDD_HHMMSS.
    \\--target reads only that directory of the run. --package filters builds
    \\by recipe. --since and --until bound --latest by run date. --json prints
    \\one document.
    \\
;

const history_help =
    \\eb-keep-logs history PACKAGE [--target TARGET] [--since DATE] [--until DATE] [--failed] [--slowest N] [--root ROOT] [--json]
    \\
    \\PACKAGE is the easyconfig's name without .eb, or NAME/VERSION.
    \\--root defaults to the current directory. A run is a directory named YYYYMMDD_HHMMSS.
    \\--target reads only that directory of each run. --since and --until bound
    \\runs by date. --failed lists only failed builds. --slowest N lists at most
    \\N builds that recorded a duration, slowest first. Equal durations keep the
    \\older kept build first. --json prints one document, that listing when
    \\--slowest is set.
    \\
;

const failures_help =
    \\eb-keep-logs failures [--package PACKAGE] [--target TARGET] [--since DATE] [--until DATE] [--root ROOT] [--causes | --unresolved] [--json]
    \\
    \\List failed builds across runs under --root, oldest run first.
    \\--causes groups those builds by the EasyBuild step and the error line,
    \\most frequent first. --package takes an easyconfig name without .eb, a
    \\prefix up to a dash, or NAME/VERSION. --since and --until take
    \\YYYY-MM-DD, YYYYMMDD, or YYYYMMDD_HHMMSS. --root defaults to the current
    \\directory. --json prints one document, the grouping when --causes is set.
    \\--unresolved lists the latest failed build of each NAME and target when
    \\no later build of that NAME and target succeeded. A later build with an
    \\unknown outcome leaves that failure open.
    \\
;

fn isLeapYear(year: u32) bool {
    return (year % 4 == 0 and year % 100 != 0) or (year % 400 == 0);
}

fn daysInMonth(year: u32, month: u32) u32 {
    return switch (month) {
        1, 3, 5, 7, 8, 10, 12 => 31,
        4, 6, 9, 11 => 30,
        2 => if (isLeapYear(year)) 29 else 28,
        else => 0,
    };
}

fn parseDigits(s: []const u8) ?u32 {
    if (!isNumber(s)) return null;
    return std.fmt.parseInt(u32, s, 10) catch null;
}

/// Normalize a `--since` or `--until` date (`YYYY-MM-DD`, `YYYYMMDD`, or
/// `YYYYMMDD_HHMMSS`) into a 15-byte `YYYYMMDD_HHMMSS` bound for comparing
/// against run directory names.
fn parseDateBound(raw: []const u8, is_until: bool) error{InvalidDate}![15]u8 {
    var out: [15]u8 = undefined;
    var y_s: []const u8 = undefined;
    var m_s: []const u8 = undefined;
    var d_s: []const u8 = undefined;
    var hh_s: []const u8 = if (is_until) "23" else "00";
    var mm_s: []const u8 = if (is_until) "59" else "00";
    var ss_s: []const u8 = if (is_until) "59" else "00";

    if (raw.len == 10 and raw[4] == '-' and raw[7] == '-') {
        y_s = raw[0..4];
        m_s = raw[5..7];
        d_s = raw[8..10];
    } else if (raw.len == 8) {
        y_s = raw[0..4];
        m_s = raw[4..6];
        d_s = raw[6..8];
    } else if (isRunShape(raw)) {
        y_s = raw[0..4];
        m_s = raw[4..6];
        d_s = raw[6..8];
        hh_s = raw[9..11];
        mm_s = raw[11..13];
        ss_s = raw[13..15];
    } else {
        return error.InvalidDate;
    }

    const year = parseDigits(y_s) orelse return error.InvalidDate;
    const month = parseDigits(m_s) orelse return error.InvalidDate;
    const day = parseDigits(d_s) orelse return error.InvalidDate;
    if (month < 1 or month > 12) return error.InvalidDate;
    if (day < 1 or day > daysInMonth(year, month)) return error.InvalidDate;

    const hh = parseDigits(hh_s) orelse return error.InvalidDate;
    const mm = parseDigits(mm_s) orelse return error.InvalidDate;
    const ss = parseDigits(ss_s) orelse return error.InvalidDate;
    if (hh > 23 or mm > 59 or ss > 59) return error.InvalidDate;

    @memcpy(out[0..4], y_s);
    @memcpy(out[4..6], m_s);
    @memcpy(out[6..8], d_s);
    out[8] = '_';
    @memcpy(out[9..11], hh_s);
    @memcpy(out[11..13], mm_s);
    @memcpy(out[13..15], ss_s);
    return out;
}

const DateFilter = struct {
    since_bound: ?[15]u8 = null,
    until_bound: ?[15]u8 = null,

    fn init(since_raw: ?[]const u8, until_raw: ?[]const u8) DateFilter {
        var f: DateFilter = .{};
        if (since_raw) |s| {
            f.since_bound = parseDateBound(s, false) catch
                die("--since needs YYYY-MM-DD, YYYYMMDD, or YYYYMMDD_HHMMSS", .{});
        }
        if (until_raw) |u| {
            f.until_bound = parseDateBound(u, true) catch
                die("--until needs YYYY-MM-DD, YYYYMMDD, or YYYYMMDD_HHMMSS", .{});
        }
        if (f.since_bound != null and f.until_bound != null) {
            if (std.mem.order(u8, &f.since_bound.?, &f.until_bound.?) == .gt) {
                die("--until must not be earlier than --since", .{});
            }
        }
        return f;
    }

    fn active(self: DateFilter) bool {
        return self.since_bound != null or self.until_bound != null;
    }

    fn matches(self: DateFilter, run: []const u8) bool {
        if (self.since_bound) |sb| if (std.mem.order(u8, run, &sb) == .lt) return false;
        if (self.until_bound) |ub| if (std.mem.order(u8, run, &ub) == .gt) return false;
        return true;
    }
};

fn normalizePackage(arena: Allocator, raw: []const u8) Allocator.Error![]const u8 {
    // A module name, NAME/VERSION, is the easyconfig's NAME-VERSION.
    const package = try arena.dupe(u8, raw);
    std.mem.replaceScalar(u8, package, '/', '-');
    return package;
}

const date_missing: []const cli_parse.Missing = &.{
    .{ .name = "target", .msg = "--target needs a target" },
    .{ .name = "package", .msg = "--package needs a package" },
    .{ .name = "since", .msg = "--since needs a date" },
    .{ .name = "until", .msg = "--until needs a date" },
    .{ .name = "root", .msg = "--root needs a directory" },
};

const history_missing: []const cli_parse.Missing = date_missing ++ [_]cli_parse.Missing{
    .{ .name = "PACKAGE", .msg = "history needs PACKAGE: the easyconfig name without .eb, or NAME/VERSION" },
    .{ .name = "slowest", .msg = "--slowest needs a count" },
};

const why_cli = cli_parse.make(.{
    .prog = "why",
    .help = why_help,
    .policy = cli_parse.prescan,
    .bare_unknown = true,
    .extra = .static,
    .extra_msg = "why takes one RUN",
    .missing = date_missing,
    .options = &.{
        cli_parse.filled("target"),
        cli_parse.filled("package"),
        cli_parse.filled("since"),
        cli_parse.filled("until"),
        cli_parse.filled("root"),
        cli_parse.flag("latest"),
        cli_parse.flag("json"),
    },
    .positionals = &.{cli_parse.optional("RUN")},
});

const history_cli = cli_parse.make(.{
    .prog = "history",
    .help = history_help,
    .policy = cli_parse.prescan,
    .bare_unknown = true,
    .extra = .static,
    .extra_msg = "history takes one PACKAGE",
    .missing = history_missing,
    .options = &.{
        cli_parse.filled("target"),
        cli_parse.filled("since"),
        cli_parse.filled("until"),
        cli_parse.filled("root"),
        cli_parse.flag("failed"),
        cli_parse.filled("slowest"),
        cli_parse.flag("json"),
    },
    .positionals = &.{cli_parse.one("PACKAGE", false)},
});

const failures_cli = cli_parse.make(.{
    .prog = "failures",
    .help = failures_help,
    .policy = cli_parse.prescan,
    .bare_unknown = true,
    .extra = .failures,
    .missing = date_missing,
    .options = &.{
        cli_parse.filled("package"),
        cli_parse.filled("target"),
        cli_parse.filled("since"),
        cli_parse.filled("until"),
        cli_parse.filled("root"),
        cli_parse.flag("causes"),
        cli_parse.flag("unresolved"),
        cli_parse.flag("json"),
    },
});

/// `why [RUN | --latest] [--target TARGET] [--package PACKAGE] [--since DATE] [--until DATE] [--root ROOT] [--json]`:
/// print why the builds of a run failed, from the logs it kept. Returns 0 once
/// its arguments are accepted, whatever it could read; a refused
/// invocation exits 2. `-h` and `--help` print what to pass and return 0.
pub fn cmdWhy(gpa: Allocator, args: []const [:0]const u8) u8 {
    var parsed = switch (why_cli.takeOrHelp(gpa, args)) {
        .help => return 0,
        .ok => |p| p,
    };
    defer parsed.deinit(gpa);
    const run_arg = parsed.positional(0);
    const latest = parsed.seen("latest");
    const target = parsed.value("target");
    const package_arg = parsed.value("package");
    const since_raw = parsed.value("since");
    const until_raw = parsed.value("until");
    const root_arg = parsed.value("root");
    const as_json = parsed.seen("json");
    if (run_arg != null and latest) die("why takes RUN or --latest, not both", .{});
    if (run_arg != null and (since_raw != null or until_raw != null)) die("why takes RUN or --since/--until, not both", .{});
    if (run_arg) |r| if (r.len == 0) die("RUN must not be empty", .{});
    const date_filter = DateFilter.init(since_raw, until_raw);

    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const oom = "out of memory";
    const package_filter: ?[]const u8 = if (package_arg) |p| normalizePackage(arena, p) catch die(oom, .{}) else null;

    const root_s = root_arg orelse ".";
    const root = fsx.openDir(fsx.cwd, root_s, true) catch die("ROOT {s} is not a directory", .{root_s});
    defer sys.close(root);
    const run_name: []const u8 = run_arg orelse blk: {
        const runs = runsIn(gpa, arena, root, root_s) catch die(oom, .{});
        var k = runs.len;
        while (k > 0) {
            k -= 1;
            if (!date_filter.matches(runs[k])) continue;
            const t = target orelse break :blk runs[k];
            const p = std.fs.path.join(arena, &.{ runs[k], t }) catch die(oom, .{});
            if (isDirAt(root, p)) break :blk runs[k];
        }
        if (date_filter.active()) {
            if (target) |t| die("no run under {s} in the date range has a target {s}", .{ root_s, t });
            die("no run under {s} matches the date range", .{root_s});
        }
        if (target) |t| die("no run under {s} has a target {s}. Give --target a directory of that run", .{ root_s, t });
        die("no run under {s}; it holds no directory named YYYYMMDD_HHMMSS. Give --root the directory of the runs, or name one run", .{root_s});
    };
    const run_s = if (root_arg == null or std.fs.path.isAbsolute(run_name)) run_name else std.fs.path.join(arena, &.{ root_s, run_name }) catch die(oom, .{});
    const run = fsx.openDir(root, run_name, true) catch die("RUN {s} is not a directory", .{run_s});
    defer sys.close(run);
    var rb: [sys.path_max]u8 = undefined;
    const run_base = std.fs.path.basename(fsx.realpathFd(run, &rb) catch run_s);

    const targets: []const []const u8 = if (target) |t| blk: {
        if (!isDirAt(run, t)) die("TARGET {s} is not a directory in {s}", .{ t, run_s });
        break :blk arena.dupe([]const u8, &.{t}) catch die(oom, .{});
    } else targetsIn(gpa, arena, run, run_s) catch die(oom, .{});

    var counts: Counts = .{};
    var failures: std.ArrayList(Failure) = .empty;
    for (targets) |t| {
        const dir, const dir_s = (openBuilds(arena, run, run_s, t) catch die(oom, .{})) orelse continue;
        defer sys.close(dir);
        const builds = buildsIn(gpa, arena, dir, dir_s) catch die(oom, .{});
        for (builds) |b| {
            if (package_filter) |pf| if (!isBuildOf(b.name, pf)) continue;
            const v = outcomeOf(gpa, arena, dir, dir_s, b) catch die(oom, .{});
            counts.add(v.outcome);
            if (v.outcome != .failed) continue;
            const f = failureOf(gpa, arena, dir, dir_s, t, b, v) catch die(oom, .{});
            failures.append(arena, f) catch die(oom, .{});
        }
    }
    const report: WhyReport = .{
        .run = utf8(arena, run_base) catch die(oom, .{}),
        .run_dir = utf8(arena, run_s) catch die(oom, .{}),
        .counts = counts,
        .failures = failures.items,
    };
    emit(gpa, report, as_json, writeWhy);
    return 0;
}

/// A build of a package, as history lists it; its target is null for a
/// build in the run's own directory.
const Kept = struct {
    run: []const u8,
    target: ?[]const u8,
    name: []const u8,
    outcome: Outcome,
    duration_s: ?u64,
    log: []const u8,
};

const HistoryReport = struct {
    schema_version: u32 = schema_version,
    kind: []const u8 = "history",
    package: []const u8,
    root: []const u8,
    counts: Counts,
    builds: []const Kept,
};

/// Whether build NAME is one of PACKAGE's: NAME is PACKAGE, or starts with
/// PACKAGE and a dash, as `hello-2.12.1-GCCcore-14.2.0` does for hello and
/// for hello-2.12.1.
fn isBuildOf(name: []const u8, package: []const u8) bool {
    return std.mem.startsWith(u8, name, package) and (name.len == package.len or name[package.len] == '-');
}

fn durationText(buf: *[24]u8, d: ?u64) []const u8 {
    var w: std.Io.Writer = .fixed(buf);
    writeDuration(&w, d orelse return "-") catch unreachable;
    return w.buffered();
}

fn writeRow(w: *std.Io.Writer, cells: [5][]const u8, widths: [4]usize) std.Io.Writer.Error!void {
    for (cells[0..4], widths) |c, n| try w.print("{s:<[1]}  ", .{ c, n });
    try w.print("{s}\n", .{cells[4]});
}

fn writeKeptTable(w: *std.Io.Writer, builds: []const Kept) std.Io.Writer.Error!void {
    if (builds.len == 0) return;
    const header = [5][]const u8{ "RUN", "TARGET", "OUTCOME", "DURATION", "NAME" };
    var widths: [4]usize = undefined;
    for (header[0..4], &widths) |h, *n| n.* = h.len;
    var buf: [24]u8 = undefined;
    for (builds) |b| {
        const target: []const u8 = b.target orelse "-";
        widths[0] = @max(widths[0], b.run.len);
        widths[1] = @max(widths[1], target.len);
        widths[2] = @max(widths[2], @tagName(b.outcome).len);
        widths[3] = @max(widths[3], durationText(&buf, b.duration_s).len);
    }
    try w.writeAll("\n");
    try writeRow(w, header, widths);
    for (builds) |b| try writeRow(w, .{ b.run, b.target orelse "-", @tagName(b.outcome), durationText(&buf, b.duration_s), b.name }, widths);
}

fn writeHistory(w: *std.Io.Writer, r: HistoryReport) std.Io.Writer.Error!void {
    const total = r.builds.len;
    try w.print("{s}: {d} build{s} under {s}", .{ r.package, total, plural(total), r.root });
    if (total > 0) try w.print(": {d} succeeded, {d} failed", .{ r.counts.success, r.counts.failed });
    if (r.counts.unknown > 0) try w.print(", {d} unknown", .{r.counts.unknown});
    try w.writeAll("\n");
    try writeKeptTable(w, r.builds);
}

/// `history PACKAGE [--target TARGET] [--since DATE] [--until DATE] [--failed] [--slowest N] [--root ROOT] [--json]`:
/// print how each build of PACKAGE kept under ROOT went, oldest run first.
/// `--slowest N` lists at most N of those builds that recorded a duration, slowest first.
/// Equal durations keep the older kept build first.
/// The command only reads.
/// Returns 0 once its arguments are accepted, whatever it could read; a refused
/// invocation exits 2.
pub fn cmdHistory(gpa: Allocator, args: []const [:0]const u8) u8 {
    var parsed = switch (history_cli.takeOrHelp(gpa, args)) {
        .help => return 0,
        .ok => |p| p,
    };
    defer parsed.deinit(gpa);
    const package_s = parsed.positional(0).?;
    const target = parsed.value("target");
    const since_raw = parsed.value("since");
    const until_raw = parsed.value("until");
    const failed_only = parsed.seen("failed");
    const slowest_raw = parsed.value("slowest");
    const root_arg = parsed.value("root");
    const as_json = parsed.seen("json");
    if (package_s.len == 0) die("PACKAGE must not be empty", .{});
    const date_filter = DateFilter.init(since_raw, until_raw);
    const slowest_n: ?usize = if (slowest_raw) |raw| parseSlowest(raw) else null;

    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const oom = "out of memory";
    const package = normalizePackage(arena, package_s) catch die(oom, .{});

    const root_s = root_arg orelse ".";
    const root = fsx.openDir(fsx.cwd, root_s, true) catch die("ROOT {s} is not a directory", .{root_s});
    defer sys.close(root);
    var counts: Counts = .{};
    var kept: std.ArrayList(Kept) = .empty;
    const runs = runsIn(gpa, arena, root, root_s) catch die(oom, .{});
    for (runs) |r| {
        if (!date_filter.matches(r)) continue;
        const run_s = std.fs.path.join(arena, &.{ root_s, r }) catch die(oom, .{});
        const run = fsx.openDir(root, r, false) catch |err| {
            warn("cannot open {s}: {t}", .{ run_s, err });
            continue;
        };
        defer sys.close(run);
        const targets: []const []const u8 = if (target) |t|
            (if (isDirAt(run, t)) arena.dupe([]const u8, &.{t}) catch die(oom, .{}) else &.{})
        else
            targetsIn(gpa, arena, run, run_s) catch die(oom, .{});
        for (targets) |t| {
            const dir, const dir_s = (openBuilds(arena, run, run_s, t) catch die(oom, .{})) orelse continue;
            defer sys.close(dir);
            const builds = buildsIn(gpa, arena, dir, dir_s) catch die(oom, .{});
            for (builds) |b| {
                if (!isBuildOf(b.name, package)) continue;
                const o = readOutcome(gpa, arena, dir, dir_s, b) catch die(oom, .{});
                if (failed_only and o.verdict.outcome != .failed) continue;
                counts.add(o.verdict.outcome);
                const log_name = o.log_name orelse b.stdout orelse b.stdout_alt orelse b.session orelse b.session_alt orelse continue;
                const log = std.fs.path.join(arena, &.{ dir_s, log_name }) catch die(oom, .{});
                kept.append(arena, .{
                    .run = r,
                    .target = if (t.len == 0) null else utf8(arena, t) catch die(oom, .{}),
                    .name = utf8(arena, b.name) catch die(oom, .{}),
                    .outcome = o.verdict.outcome,
                    .duration_s = o.verdict.duration_s,
                    .log = utf8(arena, log) catch die(oom, .{}),
                }) catch die(oom, .{});
            }
        }
    }
    if (slowest_n) |n| {
        const picked = slowestBuilds(arena, kept.items, n) catch die(oom, .{});
        const report: SlowestReport = .{
            .package = utf8(arena, package_s) catch die(oom, .{}),
            .root = utf8(arena, root_s) catch die(oom, .{}),
            .slowest = n,
            .counts = countsOf(picked),
            .builds = picked,
        };
        emit(gpa, report, as_json, writeSlowest);
        return 0;
    }
    const report: HistoryReport = .{
        .package = utf8(arena, package_s) catch die(oom, .{}),
        .root = utf8(arena, root_s) catch die(oom, .{}),
        .counts = counts,
        .builds = kept.items,
    };
    emit(gpa, report, as_json, writeHistory);
    return 0;
}

const DurationRank = struct {
    duration_s: u64,
    index: usize,
};

fn parseSlowest(raw: []const u8) usize {
    if (!isNumber(raw)) die("--slowest needs a count", .{});
    return std.fmt.parseInt(usize, raw, 10) catch die("--slowest needs a count", .{});
}

/// At most `n` builds from `builds` that recorded a duration, slowest first.
/// A build EasyBuild left without a duration stays out.
/// Equal durations keep the order `builds` already has.
fn slowestBuilds(arena: Allocator, builds: []const Kept, n: usize) Allocator.Error![]const Kept {
    if (n == 0) return try arena.alloc(Kept, 0);
    var ranked: std.ArrayList(DurationRank) = .empty;
    defer ranked.deinit(arena);
    for (builds, 0..) |b, i| {
        const d = b.duration_s orelse continue;
        try ranked.append(arena, .{ .duration_s = d, .index = i });
    }
    std.mem.sort(DurationRank, ranked.items, {}, struct {
        fn before(_: void, a: DurationRank, b: DurationRank) bool {
            if (a.duration_s != b.duration_s) return a.duration_s > b.duration_s;
            return a.index < b.index;
        }
    }.before);
    const take = @min(n, ranked.items.len);
    const out = try arena.alloc(Kept, take);
    for (ranked.items[0..take], 0..) |rank, i| out[i] = builds[rank.index];
    return out;
}

fn countsOf(builds: []const Kept) Counts {
    var counts: Counts = .{};
    for (builds) |b| counts.add(b.outcome);
    return counts;
}

const SlowestReport = struct {
    schema_version: u32 = schema_version,
    kind: []const u8 = "history-slowest",
    package: []const u8,
    root: []const u8,
    slowest: usize,
    counts: Counts,
    builds: []const Kept,
};

fn writeSlowest(w: *std.Io.Writer, r: SlowestReport) std.Io.Writer.Error!void {
    const total = r.builds.len;
    try w.print("{s}: {d} slowest build{s} under {s}", .{ r.package, total, plural(total), r.root });
    if (total > 0) try w.print(": {d} succeeded, {d} failed", .{ r.counts.success, r.counts.failed });
    if (r.counts.unknown > 0) try w.print(", {d} unknown", .{r.counts.unknown});
    try w.writeAll("\n");
    try writeKeptTable(w, r.builds);
}

const FailedRunItem = struct {
    run: []const u8,
    target: ?[]const u8,
    name: []const u8,
    package: ?[]const u8,
    easyconfig: ?[]const u8,
    step: ?[]const u8,
    message: ?[]const u8,
    duration_s: ?u64,
    log: []const u8,
};

const FailuresCounts = struct {
    runs: usize,
    failed: usize,
};

const FailuresReport = struct {
    schema_version: u32 = schema_version,
    kind: []const u8 = "failures",
    root: []const u8,
    package: ?[]const u8,
    target: ?[]const u8,
    since: ?[]const u8,
    until: ?[]const u8,
    counts: FailuresCounts,
    failures: []const FailedRunItem,
};

fn writeFailures(w: *std.Io.Writer, r: FailuresReport) std.Io.Writer.Error!void {
    const total = r.failures.len;
    if (total == 0) {
        try w.print("{s}: 0 failed builds in 0 runs\n", .{r.root});
        return;
    }
    try w.print("{s}: {d} failed build{s} in {d} run{s}\n\n", .{ r.root, total, plural(total), r.counts.runs, plural(r.counts.runs) });
    const header = [5][]const u8{ "RUN", "TARGET", "STEP", "DURATION", "NAME" };
    var widths: [4]usize = undefined;
    for (header[0..4], &widths) |h, *n| n.* = h.len;
    var buf: [24]u8 = undefined;
    for (r.failures) |f| {
        const target_s: []const u8 = f.target orelse "-";
        const step_s: []const u8 = f.step orelse "-";
        widths[0] = @max(widths[0], f.run.len);
        widths[1] = @max(widths[1], target_s.len);
        widths[2] = @max(widths[2], step_s.len);
        widths[3] = @max(widths[3], durationText(&buf, f.duration_s).len);
    }
    try writeRow(w, header, widths);
    for (r.failures) |f| {
        try writeRow(w, .{ f.run, f.target orelse "-", f.step orelse "-", durationText(&buf, f.duration_s), f.name }, widths);
    }
}

const CauseCount = struct {
    count: usize,
    step: ?[]const u8,
    @"error": ?[]const u8,
};

const CauseCollect = struct {
    arena: Allocator,
    steps: std.ArrayList(?[]const u8) = .empty,
    lines: std.ArrayList(?[]const u8) = .empty,

    fn add(self: *CauseCollect, step: ?[]const u8, line: ?[]const u8) void {
        const oom = "out of memory";
        self.steps.append(self.arena, own(self.arena, step) catch die(oom, .{})) catch die(oom, .{});
        self.lines.append(self.arena, own(self.arena, line) catch die(oom, .{})) catch die(oom, .{});
    }
};

/// EasyBuild's session log starts a line `== YYYY-MM-DD HH:MM:SS,mmm NAME:LINE LEVEL `.
/// `NAME:LINE` is the logger location.
fn dropSessionHead(text: []const u8) []const u8 {
    const mark = "== ";
    if (!std.mem.startsWith(u8, text, mark)) return text;
    const rest = text[mark.len..];
    if (rest.len < 24 or rest[10] != ' ' or rest[23] != ' ') return text;
    if (!(rest[4] == '-' and rest[7] == '-' and isNumber(rest[0..4]) and isNumber(rest[5..7]) and isNumber(rest[8..10]))) return text;
    const clock = rest[11..23];
    if (!(clock[2] == ':' and clock[5] == ':' and clock[8] == ',' and isNumber(clock[0..2]) and isNumber(clock[3..5]) and isNumber(clock[6..8]) and isNumber(clock[9..12]))) return text;
    const tail = rest[24..];
    const loc_end = std.mem.findScalar(u8, tail, ' ') orelse return text;
    if (loc_end == 0 or std.mem.findScalar(u8, tail[0..loc_end], ':') == null) return text;
    const level_from = loc_end + 1;
    if (level_from >= tail.len) return text;
    const level_end = std.mem.findScalarPos(u8, tail, level_from, ' ') orelse return text;
    if (!isLogLevel(tail[level_from..level_end])) return text;
    return tail[level_end + 1 ..];
}

fn isLogLevel(s: []const u8) bool {
    return std.mem.eql(u8, s, "DEBUG") or std.mem.eql(u8, s, "INFO") or std.mem.eql(u8, s, "WARNING") or std.mem.eql(u8, s, "ERROR") or std.mem.eql(u8, s, "CRITICAL");
}

/// EasyBuild writes ` (took DURATION)` at the end of a failure line.
/// A ` (took ` earlier in the line is part of the failure.
fn dropTook(text: []const u8) []const u8 {
    const at = std.mem.findLast(u8, text, " (took ") orelse return text;
    if (!std.mem.endsWith(u8, text, ")")) return text;
    const dur = text[at..];
    const mark = "(took ";
    const rel = std.mem.find(u8, dur, mark) orelse return text;
    const end = std.mem.findScalarPos(u8, dur, rel + mark.len, ')') orelse return text;
    if (end + 1 != dur.len) return text;
    if (tookSeconds(dur) == null) return text;
    return text[0..at];
}

/// EasyBuild ends a reported error with ` (at FILE in FUNCTION)`.
/// `FILE` names a Python file, and `FUNCTION` is the function that reported it.
fn dropReportAt(text: []const u8) []const u8 {
    if (!std.mem.endsWith(u8, text, ")")) return text;
    const at = std.mem.findLast(u8, text, " (at ") orelse return text;
    const inner = text[at + " (at ".len .. text.len - 1];
    if (!isReportSite(inner)) return text;
    return text[0..at];
}

fn isReportSite(inner: []const u8) bool {
    const mid = std.mem.find(u8, inner, " in ") orelse return false;
    const file = inner[0..mid];
    const func = inner[mid + " in ".len ..];
    if (file.len == 0 or std.mem.find(u8, file, ".py") == null) return false;
    if (std.mem.findScalar(u8, file, ' ') != null) return false;
    return isIdent(func);
}

fn isIdent(s: []const u8) bool {
    if (s.len == 0 or !(std.ascii.isAlphabetic(s[0]) or s[0] == '_')) return false;
    for (s[1..]) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
    return true;
}

/// The cause key of an error line, taken from the whole line.
/// What remains is cut to `line_limit` bytes, so a longer logger location keeps the same key.
/// The cause key leaves off the session-log time and logger location, a trailing ` (took DURATION)`, and a trailing report site.
/// The cause key leaves off ANSI colour bytes from EasyBuild's coloured terminal output.
fn causeLine(arena: Allocator, line: ?[]const u8) Allocator.Error!?[]const u8 {
    const raw = line orelse return null;
    var text = try visible(arena, raw);
    text = dropSessionHead(text);
    const without_report = dropReportAt(text);
    const without_took = dropTook(without_report);
    text = if (without_report.len == text.len) dropReportAt(without_took) else without_took;
    return clip(text);
}

fn optEql(a: ?[]const u8, b: ?[]const u8) bool {
    if (a) |x| {
        const y = b orelse return false;
        return std.mem.eql(u8, x, y);
    }
    return b == null;
}

fn optOrder(a: ?[]const u8, b: ?[]const u8) std.math.Order {
    if (a) |x| {
        const y = b orelse return .gt;
        return std.mem.order(u8, x, y);
    }
    return if (b == null) .eq else .lt;
}

fn causeLess(_: void, a: CauseCount, b: CauseCount) bool {
    if (a.count != b.count) return a.count > b.count;
    const step = optOrder(a.step, b.step);
    if (step != .eq) return step == .lt;
    return optOrder(a.@"error", b.@"error") == .lt;
}

/// Group failed builds by the EasyBuild step and the error line.
/// `step_of[i]` and `line_of[i]` are one failed build.
/// The most frequent cause is first.
/// Equal counts are ordered by step, then by the error line, and a missing value sorts before text.
fn groupCauses(arena: Allocator, step_of: []const ?[]const u8, line_of: []const ?[]const u8) Allocator.Error![]CauseCount {
    std.debug.assert(step_of.len == line_of.len);
    var items: std.ArrayList(CauseCount) = .empty;
    for (step_of, line_of) |step, line| {
        var found = false;
        for (items.items) |*g| {
            if (optEql(g.step, step) and optEql(g.@"error", line)) {
                g.count += 1;
                found = true;
                break;
            }
        }
        if (!found) try items.append(arena, .{ .count = 1, .step = step, .@"error" = line });
    }
    std.mem.sort(CauseCount, items.items, {}, causeLess);
    return items.items;
}

const CausesCounts = struct {
    failed: usize,
    causes: usize,
};

const CausesReport = struct {
    schema_version: u32 = schema_version,
    kind: []const u8 = "failure-causes",
    root: []const u8,
    package: ?[]const u8,
    target: ?[]const u8,
    since: ?[]const u8,
    until: ?[]const u8,
    counts: CausesCounts,
    causes: []const CauseCount,
};

fn digits(n: usize) usize {
    var width: usize = 1;
    var x = n;
    while (x >= 10) {
        x /= 10;
        width += 1;
    }
    return width;
}

fn writeCauses(w: *std.Io.Writer, r: CausesReport) std.Io.Writer.Error!void {
    const failed = r.counts.failed;
    const n = r.causes.len;
    if (failed == 0) {
        try w.print("{s}: 0 failed builds in 0 causes\n", .{r.root});
        return;
    }
    try w.print("{s}: {d} failed build{s} in {d} cause{s}\n\n", .{ r.root, failed, plural(failed), n, plural(n) });
    var count_width: usize = "COUNT".len;
    var step_width: usize = "STEP".len;
    for (r.causes) |g| {
        const step_s: []const u8 = g.step orelse "-";
        count_width = @max(count_width, digits(g.count));
        step_width = @max(step_width, step_s.len);
    }
    try writeAligned(w, "COUNT", count_width, true);
    try w.writeAll("  ");
    try writeAligned(w, "STEP", step_width, false);
    try w.writeAll("  ERROR\n");
    for (r.causes) |g| {
        var buf: [24]u8 = undefined;
        const count_s = std.fmt.bufPrint(&buf, "{d}", .{g.count}) catch unreachable;
        const step_s: []const u8 = g.step orelse "-";
        const error_s: []const u8 = g.@"error" orelse "-";
        try writeAligned(w, count_s, count_width, true);
        try w.writeAll("  ");
        try writeAligned(w, step_s, step_width, false);
        try w.writeAll("  ");
        try w.writeAll(error_s);
        try w.writeByte('\n');
    }
}

fn writeAligned(w: *std.Io.Writer, text: []const u8, width: usize, right: bool) std.Io.Writer.Error!void {
    const gap = if (text.len < width) width - text.len else 0;
    if (right) try writeSpaces(w, gap);
    try w.writeAll(text);
    if (!right) try writeSpaces(w, gap);
}

fn writeSpaces(w: *std.Io.Writer, n: usize) std.Io.Writer.Error!void {
    var i: usize = 0;
    while (i < n) : (i += 1) try w.writeByte(' ');
}

const FailuresScan = struct {
    gpa: Allocator,
    root: fsx.fd_t,
    root_s: []const u8,
    runs: []const []const u8,
    package_filter: ?[]const u8,
    target: ?[]const u8,
    date_filter: DateFilter,
    quiet: bool = false,
    held: usize = 0,
    causes: ?*CauseCollect = null,
    unresolved: ?*UnresolvedScan = null,

    fn walk(self: *FailuresScan, sink: anytype) void {
        const warnings: Warnings = .{ .quiet = self.quiet };
        const oom = "out of memory";
        var listing_state = std.heap.ArenaAllocator.init(self.gpa);
        defer listing_state.deinit();
        var one_state = std.heap.ArenaAllocator.init(self.gpa);
        defer one_state.deinit();
        for (self.runs) |r| {
            if (!self.date_filter.matches(r)) continue;
            _ = listing_state.reset(.retain_capacity);
            const listing = listing_state.allocator();
            const run_s = std.fs.path.join(listing, &.{ self.root_s, r }) catch die(oom, .{});
            const run = fsx.openDir(self.root, r, false) catch |err| {
                warnings.warn("cannot open {s}: {t}", .{ run_s, err });
                continue;
            };
            defer sys.close(run);
            const targets: []const []const u8 = if (self.target) |tg|
                (if (isDirAt(run, tg)) listing.dupe([]const u8, &.{tg}) catch die(oom, .{}) else &.{})
            else
                targetsIn(self.gpa, listing, run, run_s) catch die(oom, .{});
            var run_had_failure = false;
            for (targets) |tg| {
                const dir, const dir_s = (openBuildsWarned(listing, run, run_s, tg, warnings) catch die(oom, .{})) orelse continue;
                defer sys.close(dir);
                const builds = buildsInWarned(self.gpa, listing, dir, dir_s, warnings) catch die(oom, .{});
                for (builds) |b| {
                    if (self.package_filter) |pf| if (!isBuildOf(b.name, pf)) continue;
                    _ = one_state.reset(.retain_capacity);
                    const one = one_state.allocator();
                    const v = outcomeOfWarned(self.gpa, one, dir, dir_s, b, warnings) catch die(oom, .{});
                    if (self.unresolved) |u| u.visit(tg, b.name, v.outcome);
                    if (v.outcome != .failed) continue;
                    var cause_text: ?[]const u8 = null;
                    const f = failureOfWarned(self.gpa, one, dir, dir_s, tg, b, v, warnings, if (self.causes != null) &cause_text else null) catch die(oom, .{});
                    run_had_failure = true;
                    if (self.causes) |causes| causes.add(f.step, cause_text);
                    sink.one(.{
                        .run = r,
                        .target = f.target,
                        .name = f.name,
                        .package = f.package,
                        .easyconfig = f.easyconfig,
                        .step = f.step,
                        .message = f.message,
                        .duration_s = f.duration_s,
                        .log = f.log.?,
                    });
                }
            }
            if (run_had_failure) sink.runFailed();
        }
        self.held = one_state.queryCapacity();
    }
};

const MeasureFailures = struct {
    widths: [4]usize,
    runs: usize = 0,
    failed: usize = 0,

    fn one(self: *MeasureFailures, f: FailedRunItem) void {
        var buf: [24]u8 = undefined;
        const target_s: []const u8 = f.target orelse "-";
        const step_s: []const u8 = f.step orelse "-";
        self.widths[0] = @max(self.widths[0], f.run.len);
        self.widths[1] = @max(self.widths[1], target_s.len);
        self.widths[2] = @max(self.widths[2], step_s.len);
        self.widths[3] = @max(self.widths[3], durationText(&buf, f.duration_s).len);
        self.failed += 1;
    }

    fn runFailed(self: *MeasureFailures) void {
        self.runs += 1;
    }
};

const PrintFailures = struct {
    out: *std.Io.Writer.Allocating,
    widths: [4]usize,
    json: bool,
    wrote: bool = false,
    keep: ?*std.ArrayList(u8) = null,
    gpa: Allocator,

    fn flush(self: *PrintFailures) void {
        const bytes = self.out.written();
        if (self.keep) |k| {
            k.appendSlice(self.gpa, bytes) catch die("out of memory", .{});
        } else if (bytes.len != 0) cli.put(1, bytes);
        self.out.clearRetainingCapacity();
    }

    fn one(self: *PrintFailures, f: FailedRunItem) void {
        const oom = "out of memory";
        if (self.json) {
            if (self.wrote) self.out.writer.writeByte(',') catch die(oom, .{});
            std.json.Stringify.value(f, .{}, &self.out.writer) catch die(oom, .{});
        } else {
            var buf: [24]u8 = undefined;
            writeRow(&self.out.writer, .{ f.run, f.target orelse "-", f.step orelse "-", durationText(&buf, f.duration_s), f.name }, self.widths) catch die(oom, .{});
        }
        self.wrote = true;
        self.flush();
    }

    fn runFailed(_: *PrintFailures) void {}
};

/// `failures [--package PACKAGE] [--target TARGET] [--since DATE] [--until DATE] [--root ROOT] [--causes | --unresolved] [--json]`:
/// list failed builds across runs under ROOT, oldest run first.
/// `--causes` groups them by the EasyBuild step and the error line, most frequent first, and only reads.
/// `--unresolved` lists the latest failed build of each NAME and target that no later success of that pair cleared, and only reads.
/// An unknown outcome leaves that failure open.
/// Returns 0 once its arguments are accepted, whatever it could read; a refused invocation
/// exits 2. `-h` and `--help` print what to pass and return 0.
pub fn cmdFailures(gpa: Allocator, args: []const [:0]const u8) u8 {
    return emitFailures(gpa, args, null);
}

fn emitCauses(
    gpa: Allocator,
    arena: Allocator,
    scan: *FailuresScan,
    root_s: []const u8,
    package_arg: ?[]const u8,
    target: ?[]const u8,
    since_raw: ?[]const u8,
    until_raw: ?[]const u8,
    as_json: bool,
    keep: ?*std.ArrayList(u8),
) u8 {
    const oom = "out of memory";
    var collect: CauseCollect = .{ .arena = arena };
    scan.causes = &collect;
    const Ignore = struct {
        fn one(_: *@This(), _: FailedRunItem) void {}
        fn runFailed(_: *@This()) void {}
    };
    var ignore: Ignore = .{};
    scan.walk(&ignore);
    const groups = groupCauses(arena, collect.steps.items, collect.lines.items) catch die(oom, .{});
    const report: CausesReport = .{
        .root = utf8(arena, root_s) catch die(oom, .{}),
        .package = if (package_arg) |pkg| utf8(arena, pkg) catch die(oom, .{}) else null,
        .target = if (target) |tg| utf8(arena, tg) catch die(oom, .{}) else null,
        .since = if (since_raw) |since| utf8(arena, since) catch die(oom, .{}) else null,
        .until = if (until_raw) |until| utf8(arena, until) catch die(oom, .{}) else null,
        .counts = .{ .failed = collect.steps.items.len, .causes = groups.len },
        .causes = groups,
    };
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    const res = if (as_json) writeJson(&out.writer, report) else writeCauses(&out.writer, report);
    res catch die(oom, .{});
    const bytes = out.written();
    if (keep) |k| {
        k.appendSlice(gpa, bytes) catch die(oom, .{});
    } else if (bytes.len != 0) cli.put(1, bytes);
    return 0;
}

/// The open failure of each NAME and target, as builds are noted oldest run first.
/// A failed build opens or replaces it, a successful build clears it, and an unknown build leaves it.
pub const UnresolvedTrack = struct {
    /// Allocator for the copied names, the maps and the open-failure slots.
    arena: Allocator,
    /// The slot of each NAME, under its target.
    targets: std.StringHashMapUnmanaged(std.StringHashMapUnmanaged(usize)) = .empty,
    /// For each slot, the position of its open failure.
    open: std.ArrayList(?usize) = .empty,
    /// How many builds were noted.
    seen: usize = 0,

    /// The slot of `name` under `target`, or null when no build of that pair was noted.
    pub fn find(self: *const UnresolvedTrack, target: []const u8, name: []const u8) ?usize {
        const names = self.targets.getPtr(target) orelse return null;
        return names.get(name);
    }

    /// Note the next build and return the slot of its NAME and target.
    pub fn note(self: *UnresolvedTrack, target: []const u8, name: []const u8, outcome: Outcome) Allocator.Error!usize {
        const index = self.seen;
        const slot = self.find(target, name) orelse try self.add(target, name);
        self.seen += 1;
        switch (outcome) {
            .failed => self.open.items[slot] = index,
            .success => self.open.items[slot] = null,
            .unknown => {},
        }
        return slot;
    }

    fn add(self: *UnresolvedTrack, target: []const u8, name: []const u8) Allocator.Error!usize {
        const slot = self.open.items.len;
        const owned_name = try self.arena.dupe(u8, name);
        try self.open.append(self.arena, null);
        const names = try self.targets.getOrPut(self.arena, target);
        if (!names.found_existing) {
            names.key_ptr.* = self.arena.dupe(u8, target) catch |err| {
                _ = self.targets.remove(target);
                return err;
            };
            names.value_ptr.* = .empty;
        }
        try names.value_ptr.put(self.arena, owned_name, slot);
        return slot;
    }

    /// The slots that hold an open failure, in the order those failures were noted.
    fn slots(self: *const UnresolvedTrack, arena: Allocator) Allocator.Error![]usize {
        var out: std.ArrayList(usize) = .empty;
        for (self.open.items, 0..) |maybe, slot| {
            if (maybe != null) try out.append(arena, slot);
        }
        std.mem.sort(usize, out.items, self.open.items, struct {
            fn before(open: []const ?usize, a: usize, b: usize) bool {
                return open[a].? < open[b].?;
            }
        }.before);
        return out.items;
    }

    /// The positions of the open failures among the noted builds, in the order they were noted.
    pub fn rows(self: *const UnresolvedTrack, arena: Allocator) Allocator.Error![]usize {
        const out = try self.slots(arena);
        for (out) |*slot| slot.* = self.open.items[slot.*].?;
        return out;
    }
};

/// A failed build copied out of the scratch of one build.
const HeldFailure = struct {
    bytes: []u8,
    item: FailedRunItem,

    fn init(gpa: Allocator, f: FailedRunItem) Allocator.Error!HeldFailure {
        const parts = [_]?[]const u8{ f.target, f.name, f.package, f.easyconfig, f.step, f.message, f.log };
        var len: usize = 0;
        for (parts) |p| {
            if (p) |s| len += s.len;
        }
        const bytes = try gpa.alloc(u8, len);
        var copies: [parts.len]?[]const u8 = undefined;
        var at: usize = 0;
        for (parts, &copies) |p, *c| {
            c.* = null;
            if (p) |s| {
                @memcpy(bytes[at..][0..s.len], s);
                c.* = bytes[at..][0..s.len];
                at += s.len;
            }
        }
        return .{ .bytes = bytes, .item = .{
            .run = f.run,
            .target = copies[0],
            .name = copies[1].?,
            .package = copies[2],
            .easyconfig = copies[3],
            .step = copies[4],
            .message = copies[5],
            .duration_s = f.duration_s,
            .log = copies[6].?,
        } };
    }
};

const UnresolvedScan = struct {
    gpa: Allocator,
    track: UnresolvedTrack,
    held: std.ArrayList(?HeldFailure) = .empty,
    current: usize = 0,

    fn deinit(self: *UnresolvedScan) void {
        for (self.held.items) |h| if (h) |kept| self.gpa.free(kept.bytes);
    }

    fn drop(self: *UnresolvedScan, slot: usize) void {
        if (self.held.items[slot]) |kept| self.gpa.free(kept.bytes);
        self.held.items[slot] = null;
    }

    fn visit(self: *UnresolvedScan, target: []const u8, name: []const u8, outcome: Outcome) void {
        const oom = "out of memory";
        const slot = self.track.note(target, name, outcome) catch die(oom, .{});
        if (slot == self.held.items.len) self.held.append(self.track.arena, null) catch die(oom, .{});
        if (outcome != .unknown) self.drop(slot);
        self.current = slot;
    }

    fn one(self: *UnresolvedScan, f: FailedRunItem) void {
        self.held.items[self.current] = HeldFailure.init(self.gpa, f) catch die("out of memory", .{});
    }

    fn runFailed(_: *UnresolvedScan) void {}

    /// The open failures in the order those failures were noted.
    fn list(self: *const UnresolvedScan, arena: Allocator) Allocator.Error![]FailedRunItem {
        const slots = try self.track.slots(arena);
        const items = try arena.alloc(FailedRunItem, slots.len);
        for (slots, items) |slot, *item| item.* = self.held.items[slot].?.item;
        return items;
    }
};

fn writeUnresolved(w: *std.Io.Writer, r: FailuresReport) std.Io.Writer.Error!void {
    const total = r.failures.len;
    try w.print("{s}: {d} unresolved failure{s} in {d} run{s}\n", .{ r.root, total, plural(total), r.counts.runs, plural(r.counts.runs) });
    if (total == 0) return;
    try w.writeByte('\n');
    const header = [5][]const u8{ "RUN", "TARGET", "STEP", "DURATION", "NAME" };
    var measure: MeasureFailures = .{ .widths = .{ header[0].len, header[1].len, header[2].len, header[3].len } };
    for (r.failures) |f| measure.one(f);
    try writeRow(w, header, measure.widths);
    var buf: [24]u8 = undefined;
    for (r.failures) |f| {
        try writeRow(w, .{ f.run, f.target orelse "-", f.step orelse "-", durationText(&buf, f.duration_s), f.name }, measure.widths);
    }
}

fn emitUnresolved(
    gpa: Allocator,
    arena: Allocator,
    scan: *FailuresScan,
    root_s: []const u8,
    package_arg: ?[]const u8,
    target: ?[]const u8,
    since_raw: ?[]const u8,
    until_raw: ?[]const u8,
    as_json: bool,
    keep: ?*std.ArrayList(u8),
) u8 {
    const oom = "out of memory";
    var state: UnresolvedScan = .{ .gpa = gpa, .track = .{ .arena = arena } };
    defer state.deinit();
    scan.unresolved = &state;
    scan.walk(&state);
    const items = state.list(arena) catch die(oom, .{});
    var runs: usize = 0;
    for (items, 0..) |f, i| {
        if (i == 0 or !std.mem.eql(u8, items[i - 1].run, f.run)) runs += 1;
    }
    const report: FailuresReport = .{
        .kind = "failures-unresolved",
        .root = utf8(arena, root_s) catch die(oom, .{}),
        .package = if (package_arg) |pkg| utf8(arena, pkg) catch die(oom, .{}) else null,
        .target = if (target) |tg| utf8(arena, tg) catch die(oom, .{}) else null,
        .since = if (since_raw) |since| utf8(arena, since) catch die(oom, .{}) else null,
        .until = if (until_raw) |until| utf8(arena, until) catch die(oom, .{}) else null,
        .counts = .{ .runs = runs, .failed = items.len },
        .failures = items,
    };
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    const res = if (as_json) writeJson(&out.writer, report) else writeUnresolved(&out.writer, report);
    res catch die(oom, .{});
    const bytes = out.written();
    if (keep) |k| {
        k.appendSlice(gpa, bytes) catch die(oom, .{});
    } else if (bytes.len != 0) cli.put(1, bytes);
    return 0;
}

fn emitFailures(gpa: Allocator, args: []const [:0]const u8, keep: ?*std.ArrayList(u8)) u8 {
    var parsed = switch (failures_cli.takeOrHelp(gpa, args)) {
        .help => return 0,
        .ok => |parsed_args| parsed_args,
    };
    defer parsed.deinit(gpa);
    const package_arg = parsed.value("package");
    const target = parsed.value("target");
    const since_raw = parsed.value("since");
    const until_raw = parsed.value("until");
    const root_arg = parsed.value("root");
    const as_json = parsed.seen("json");
    const causes = parsed.seen("causes");
    const unresolved = parsed.seen("unresolved");
    if (causes and unresolved) die("failures takes --causes or --unresolved, not both", .{});
    const date_filter = DateFilter.init(since_raw, until_raw);

    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const oom = "out of memory";
    const package_filter: ?[]const u8 = if (package_arg) |pkg| normalizePackage(arena, pkg) catch die(oom, .{}) else null;

    const root_s = root_arg orelse ".";
    const root = fsx.openDir(fsx.cwd, root_s, true) catch die("ROOT {s} is not a directory", .{root_s});
    defer sys.close(root);
    var scan: FailuresScan = .{
        .gpa = gpa,
        .root = root,
        .root_s = root_s,
        .runs = runsIn(gpa, arena, root, root_s) catch die(oom, .{}),
        .package_filter = package_filter,
        .target = target,
        .date_filter = date_filter,
    };
    if (unresolved) return emitUnresolved(gpa, arena, &scan, root_s, package_arg, target, since_raw, until_raw, as_json, keep);
    if (causes) return emitCauses(gpa, arena, &scan, root_s, package_arg, target, since_raw, until_raw, as_json, keep);
    const header = [5][]const u8{ "RUN", "TARGET", "STEP", "DURATION", "NAME" };
    var measure: MeasureFailures = .{ .widths = .{ header[0].len, header[1].len, header[2].len, header[3].len } };
    scan.walk(&measure);
    scan.quiet = true;

    const report: FailuresReport = .{
        .root = utf8(arena, root_s) catch die(oom, .{}),
        .package = if (package_arg) |pkg| utf8(arena, pkg) catch die(oom, .{}) else null,
        .target = if (target) |tg| utf8(arena, tg) catch die(oom, .{}) else null,
        .since = if (since_raw) |since| utf8(arena, since) catch die(oom, .{}) else null,
        .until = if (until_raw) |until| utf8(arena, until) catch die(oom, .{}) else null,
        .counts = .{
            .runs = measure.runs,
            .failed = measure.failed,
        },
        .failures = &.{},
    };
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    var print: PrintFailures = .{ .out = &out, .widths = measure.widths, .json = as_json, .keep = keep, .gpa = gpa };
    if (as_json) {
        writeJson(&out.writer, report) catch die(oom, .{});
        const written = out.written();
        const marker = "\"failures\":[";
        const at = std.mem.lastIndexOf(u8, written, marker) orelse die("failures report has no failures array", .{});
        if (!std.mem.eql(u8, written[at + marker.len ..], "]}\n")) die("failures report has no failures array", .{});
        out.shrinkRetainingCapacity(at + marker.len);
        print.flush();
        if (measure.failed != 0) scan.walk(&print);
        out.writer.writeAll("]}\n") catch die(oom, .{});
        print.flush();
        return 0;
    }
    if (measure.failed == 0) {
        writeFailures(&out.writer, report) catch die(oom, .{});
        print.flush();
        return 0;
    }
    out.writer.print("{s}: {d} failed build{s} in {d} run{s}\n\n", .{ report.root, measure.failed, plural(measure.failed), measure.runs, plural(measure.runs) }) catch die(oom, .{});
    writeRow(&out.writer, header, measure.widths) catch die(oom, .{});
    print.flush();
    scan.walk(&print);
    return 0;
}

const testing = std.testing;

fn keptForRank(duration: ?u64, name: []const u8) Kept {
    return .{
        .run = "run",
        .target = "target",
        .name = name,
        .outcome = .success,
        .duration_s = duration,
        .log = "log",
    };
}

test "slowestBuilds keeps at most n and no omitted build is slower" {
    const gpa = testing.allocator;
    const builds = [_]Kept{
        keptForRank(10, "a"),
        keptForRank(40, "b"),
        keptForRank(null, "undated"),
        keptForRank(40, "d"),
        keptForRank(25, "e"),
        keptForRank(5, "f"),
    };
    const picked = try slowestBuilds(gpa, &builds, 3);
    defer gpa.free(picked);
    try testing.expectEqual(@as(usize, 3), picked.len);
    try testing.expectEqualStrings("b", picked[0].name);
    try testing.expectEqualStrings("d", picked[1].name);
    try testing.expectEqualStrings("e", picked[2].name);
    const floor = picked[picked.len - 1].duration_s.?;
    for (builds) |b| {
        var chosen = false;
        for (picked) |p| if (std.mem.eql(u8, p.name, b.name)) {
            chosen = true;
        };
        if (chosen) continue;
        if (b.duration_s) |d| try testing.expect(d <= floor);
    }
    const none = try slowestBuilds(gpa, &builds, 0);
    defer gpa.free(none);
    try testing.expectEqual(@as(usize, 0), none.len);
    const timed = try slowestBuilds(gpa, &builds, 9);
    defer gpa.free(timed);
    try testing.expectEqual(@as(usize, 5), timed.len);
    try testing.expectEqualStrings("b", timed[0].name);
    try testing.expectEqualStrings("d", timed[1].name);
    try testing.expectEqualStrings("e", timed[2].name);
    try testing.expectEqualStrings("a", timed[3].name);
    try testing.expectEqualStrings("f", timed[4].name);
    const ties = [_]Kept{
        keptForRank(10, "short"),
        keptForRank(30, "older"),
        keptForRank(5, "shorter"),
        keptForRank(30, "newer"),
        keptForRank(null, "missing"),
    };
    const one = try slowestBuilds(gpa, &ties, 1);
    defer gpa.free(one);
    try testing.expectEqualStrings("older", one[0].name);
    const bound = one[0].duration_s.?;
    for (ties) |row| {
        if (std.mem.eql(u8, row.name, one[0].name)) continue;
        if (row.duration_s) |d| try testing.expect(d <= bound);
    }
    const both = try slowestBuilds(gpa, &ties, 8);
    defer gpa.free(both);
    try testing.expectEqual(@as(usize, 4), both.len);
    try testing.expectEqualStrings("older", both[0].name);
    try testing.expectEqualStrings("newer", both[1].name);
    try testing.expectEqualStrings("short", both[2].name);
    try testing.expectEqualStrings("shorter", both[3].name);
    const zero = try slowestBuilds(gpa, &[_]Kept{ keptForRank(0, "zero"), keptForRank(null, "absent") }, 3);
    defer gpa.free(zero);
    try testing.expectEqual(@as(usize, 1), zero.len);
    try testing.expectEqualStrings("zero", zero[0].name);
    try testing.expectEqual(@as(u64, 0), zero[0].duration_s.?);
}

test "isCompilerOrLinkerError: a compiler's error at a source line, a linker's error" {
    for ([_][]const u8{
        "src/hello.c:149:18: error: 'site_greeting' undeclared (first use in this function)",
        "hello.c:12: error: expected ';' before '}' token",
        "src/x.c:1:10: fatal error: greet.h: No such file or directory",
        "kernel.cu(12): error: identifier \"x\" is undefined",
        "hello.c:(.text.startup+0x4a): undefined reference to `site_greeting'",
        "/usr/bin/ld: cannot find -lgreet: No such file or directory",
        "ld.lld: error: undefined symbol: site_greeting",
    }) |l| try testing.expect(isCompilerOrLinkerError(l));
    for ([_][]const u8{
        "configure: error: C compiler cannot create executables",
        "collect2: error: ld returned 1 exit status",
        "cc1: error: bad value 'nosuchcpu' for '-march=' switch",
        "src/hello.c:149:18: warning: unused variable 'x'",
        "make: *** [Makefile:1899: all] Error 2",
        "Hunk #1 FAILED at 65.",
        "FAIL: tests/hello-1",
        "== 2026-11-17 04:09:25,758 build_log.py:233 ERROR EasyBuild encountered an error: shell command 'make ...' failed",
        ":12: error: no file before the line",
        "x.c(): error: no line",
    }) |l| try testing.expect(!isCompilerOrLinkerError(l));
}

test "stepStarted and stepNamed" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const none: ?[]const u8 = null;
    try testing.expectEqualStrings("sanitycheck", (try stepStarted(arena, "== 2026-11-17 04:17:53,833 easyblock.py:5068 INFO Starting sanitycheck step")).?);
    try testing.expectEqual(none, try stepStarted(arena, "Starting  step"));
    try testing.expectEqual(none, try stepStarted(arena, "Restarting build step"));
    try testing.expectEqual(none, try stepStarted(arena, "Starting build steps"));
    try testing.expectEqualStrings("fetch", (try stepStarted(arena, "== fetching files and verifying checksums...")).?);
    try testing.expectEqualStrings("sanitycheck", (try stepStarted(arena, "\x1b[1m== sanity checking...\x1b[0m")).?);
    try testing.expectEqualStrings("postiter", (try stepStarted(arena, "== restore after iterating...")).?);
    try testing.expectEqualStrings("test", (try stepStarted(arena, "== testing...")).?);
    try testing.expectEqualStrings("testcases", (try stepStarted(arena, "== running test cases...")).?);
    try testing.expectEqual(none, try stepStarted(arena, "== resolving dependencies ..."));
    try testing.expectEqual(none, try stepStarted(arena, "== building and installing hello/2.12.1-GCCcore-14.2.0..."));
    try testing.expectEqual(none, try stepStarted(arena, "== configuring [skipped]"));
    try testing.expectEqual(none, try stepStarted(arena, "== ... (took 2 mins 11 secs)"));
    try testing.expectEqualStrings("build", stepNamed("shell command 'make ...' failed with exit code 2 in build step for x.eb").?);
    try testing.expectEqualStrings("test", stepNamed("x in test step, y in install step").?);
    try testing.expectEqual(@as(?[]const u8, null), stepNamed("Checksum verification for x failed."));
}

test "tookSeconds reads EasyBuild's durations" {
    try testing.expectEqual(@as(?u64, 0), tookSeconds("x (took < 1 sec)"));
    try testing.expectEqual(@as(?u64, 48), tookSeconds("x (took 48 secs)"));
    try testing.expectEqual(@as(?u64, 144), tookSeconds("x (took 2 mins 24 secs)"));
    try testing.expectEqual(@as(?u64, 60), tookSeconds("x (took 1 min 0 secs)"));
    try testing.expectEqual(@as(?u64, 3605), tookSeconds("x (took 1 hour 0 mins 5 secs)"));
    try testing.expectEqual(@as(?u64, 86400), tookSeconds("x (took 1 day)"));
    try testing.expectEqual(@as(?u64, 2 * 86400 + 3600 + 125), tookSeconds("x (took 2 days 1 hour 2 mins 5 secs)"));
    try testing.expectEqual(@as(?u64, 7), tookSeconds("(took 9 secs) then (took 7 secs)"));
    try testing.expectEqual(@as(?u64, null), tookSeconds("x (took a while)"));
    try testing.expectEqual(@as(?u64, null), tookSeconds("x (took 3"));
    try testing.expectEqual(@as(?u64, null), tookSeconds("x"));
}

test "analyze: a compile error inside the failed command's output" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const log =
        \\== 2026-11-17 04:06:19,242 build_log.py:330 INFO processing EasyBuild easyconfig /ec/hello-2.12.1.eb
        \\== 2026-11-17 04:06:19,250 build_log.py:330 INFO building and installing hello/2.12.1...
        \\== 2026-11-17 04:07:13,523 easyblock.py:5068 INFO Starting configure step
        \\conftest.c:1:10: fatal error: an earlier step's
        \\== 2026-11-17 04:09:25,312 easyblock.py:5068 INFO Starting build step
        \\== 2026-11-17 04:09:25,709 run.py:652 WARNING Shell command FAILED (exit code 2)
        \\Output (stdout + stderr):
        \\src/hello.c:149:18: error: 'site_greeting' undeclared
        \\collect2: error: ld returned 1 exit status
        \\== 2026-11-17 04:09:25,758 build_log.py:233 ERROR EasyBuild encountered an error: shell command 'make ...' failed with exit code 2 in build step for hello-2.12.1.eb (at easybuild/framework/easyblock.py:5266 in run_all_steps)
        \\== 2026-11-17 04:09:25,759 build_log.py:330 INFO FAILED: Installation ended unsuccessfully: shell command 'make ...' failed with exit code 2 in build step for hello-2.12.1.eb (took 3 mins 6 secs)
        \\
    ;
    const a = try analyze(arena_state.allocator(), log, .session);
    try testing.expectEqualStrings("hello/2.12.1", a.package.?);
    try testing.expectEqualStrings("/ec/hello-2.12.1.eb", a.easyconfig.?);
    try testing.expectEqualStrings("build", a.step.?);
    try testing.expect(a.failed);
    try testing.expectEqualStrings("shell command 'make ...' failed with exit code 2 in build step for hello-2.12.1.eb", a.message.?);
    try testing.expectEqual(@as(?u64, 186), a.duration_s);
    try testing.expectEqual(@as(usize, 8), a.error_line.?.no);
}

test "analyze: without a compiler or linker error, EasyBuild's error line" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const log =
        \\== 2026-11-17 03:58:44,474 easyblock.py:5068 INFO Starting fetch step
        \\== 2026-11-17 03:59:32,688 build_log.py:465 WARNING Failed to download recent config.guess to /s/config.guess
        \\== 2026-11-17 03:59:32,778 build_log.py:233 ERROR EasyBuild encountered an error: Checksum verification for /s/hello-2.12.1.tar.gz using cf04 failed. (at easybuild/framework/easyblock.py:2747 in checksum_step)
        \\== 2026-11-17 03:59:32,779 build_log.py:330 INFO FAILED: Installation ended unsuccessfully: Checksum verification for /s/hello-2.12.1.tar.gz using cf04 failed. (took 48 secs)
    ;
    const a = try analyze(arena_state.allocator(), log, .session);
    try testing.expectEqualStrings("fetch", a.step.?);
    try testing.expectEqualStrings("Checksum verification for /s/hello-2.12.1.tar.gz using cf04 failed.", a.message.?);
    try testing.expectEqual(@as(usize, 3), a.error_line.?.no);
    try testing.expectEqual(@as(?u64, 48), a.duration_s);
}

test "analyze: a test failure, a robot failure, a log that ends in a step" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const tests =
        \\== 2026-11-17 04:14:58,628 easyblock.py:5068 INFO Starting test step
        \\== 2026-11-17 04:14:59,165 run.py:652 WARNING Shell command FAILED (exit code 2)
        \\PASS: tests/atexit-1
        \\FAIL: tests/hello-1
        \\# FAIL:  1
        \\make: *** [Makefile:2997: check] Error 2
        \\== 2026-11-17 04:14:59,217 build_log.py:233 ERROR EasyBuild encountered an error: shell command 'make ...' failed in test step for hello-2.12.1.eb (at easybuild/framework/easyblock.py:2829 in report_test_failure)
    ;
    var a = try analyze(arena, tests, .session);
    try testing.expectEqualStrings("test", a.step.?);
    try testing.expectEqual(@as(usize, 7), a.error_line.?.no);
    try testing.expectEqual(@as(?u64, null), a.duration_s);

    const robot =
        \\== 2026-11-17 04:01:20,687 pyheaderconfigobj.py:259 DEBUG pyheader parsed cfg: {'copyright': Copyright (c) 2001 Python Software Foundation.
        \\All Rights Reserved., 'msg': 'x.c:1: error: in a dump'}
        \\== 2026-11-17 04:01:21,521 build_log.py:330 INFO resolving dependencies ...
        \\== 2026-11-17 04:01:22,080 build_log.py:233 ERROR EasyBuild encountered an error: Missing dependencies: libgreet/1.0 (no easyconfig file or existing module found) (at easybuild/tools/robot.py:352 in raise_error_missing_deps)
    ;
    a = try analyze(arena, robot, .session);
    try testing.expectEqual(@as(?[]const u8, null), a.step);
    try testing.expectEqualStrings("Missing dependencies: libgreet/1.0 (no easyconfig file or existing module found)", a.message.?);
    try testing.expectEqual(@as(usize, 4), a.error_line.?.no);

    a = try analyze(arena, "== 2026-11-17 04:09:25,312 easyblock.py:5068 INFO Starting build step\ngcc -c x.c\n", .session);
    try testing.expectEqualStrings("build", a.step.?);
    try testing.expect(!a.failed);
    try testing.expectEqual(@as(?Line, null), a.error_line);
}

test "analyze: EasyBuild's output, wrapped at 80 columns" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const out =
        \\== building...
        \\
        \\ERROR: Shell command failed!
        \\== FAILED: Installation ended unsuccessfully: shell command 'make ...' failed
        \\with exit code 2 in build step for hello-2.12.1-GCCcore-14.2.0.eb (took 3 mins 6
        \\secs)
        \\== Results of the build can be found in the log file(s)
    ;
    var a = try analyze(arena_state.allocator(), out, .stdout);
    try testing.expectEqualStrings("build", a.step.?);
    try testing.expectEqualStrings("shell command 'make ...' failed with exit code 2 in build step for hello-2.12.1-GCCcore-14.2.0.eb", a.message.?);
    try testing.expectEqual(@as(?u64, 186), a.duration_s);
    try testing.expectEqual(@as(usize, 4), a.error_line.?.no);

    const sanity =
        \\== sanity checking...
        \\  >> file 'lib/libhello.a' found: FAILED
        \\== ... (took 4 secs)
        \\== FAILED: Installation ended unsuccessfully: Sanity check failed: no file found
        \\at 'lib/libhello.a' in 
        \\/home/alice/eessi/versions/2025.06/software/linux/x86_64/intel/sapphirerapids/so
        \\ftware/hello/2.12.1-GCCcore-13.3.0 (took 2 mins 54 secs)
        \\== Results of the build can be found in the log file(s) 
    ;
    a = try analyze(arena_state.allocator(), sanity, .stdout);
    try testing.expectEqualStrings("sanitycheck", a.step.?);
    try testing.expectEqualStrings("Sanity check failed: no file found at 'lib/libhello.a' in /home/alice/eessi/versions/2025.06/software/linux/x86_64/intel/sapphirerapids/software/hello/2.12.1-GCCcore-13.3.0", a.message.?);
    try testing.expectEqual(@as(?u64, 174), a.duration_s);
    try testing.expectEqual(@as(usize, 4), a.error_line.?.no);

    const robot =
        \\== resolving dependencies ...
        \\ERROR: Missing dependencies: libgreet/1.0 (no easyconfig file or existing module found)
        \\x.c:1: error: printed after the report
    ;
    a = try analyze(arena_state.allocator(), robot, .stdout);
    try testing.expect(a.failed);
    try testing.expectEqual(@as(?[]const u8, null), a.step);
    try testing.expectEqualStrings("Missing dependencies: libgreet/1.0 (no easyconfig file or existing module found)", a.message.?);
    try testing.expectEqual(@as(usize, 2), a.error_line.?.no);
}

test "analyze: an easyconfig path wrapped onto the next line" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // Rich at 80 columns leaves the label, then the path. A longer path
    // fills the next line and continues with no space.
    const wrapped =
        \\== processing EasyBuild easyconfig 
        \\/home/alice/corpus/cases/compile/hello-2.12.1-GCCcore-14.2.0.eb
        \\== building and installing hello/2.12.1-GCCcore-14.2.0...
        \\
    ;
    var a = try analyze(arena, wrapped, .stdout);
    try testing.expectEqualStrings("/home/alice/corpus/cases/compile/hello-2.12.1-GCCcore-14.2.0.eb", a.easyconfig.?);

    const folded =
        \\== processing EasyBuild easyconfig 
        \\/home/alice/eessi/versions/2025.06/software/linux/x86_64/intel/sapphirerapids/so
        \\ftware/hello/2.12.1-GCCcore-14.2.0.eb
        \\== building and installing hello/2.12.1...
        \\
    ;
    a = try analyze(arena, folded, .stdout);
    try testing.expectEqualStrings("/home/alice/eessi/versions/2025.06/software/linux/x86_64/intel/sapphirerapids/software/hello/2.12.1-GCCcore-14.2.0.eb", a.easyconfig.?);

    const same =
        \\== processing EasyBuild easyconfig /ec/hello.eb
        \\== building and installing hello/2.12.1...
        \\
    ;
    a = try analyze(arena, same, .stdout);
    try testing.expectEqualStrings("/ec/hello.eb", a.easyconfig.?);
}

test "a long failure line is not kept for why or history" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const n = 2 * 1024 * 1024;
    const buf = try testing.allocator.alloc(u8, n);
    defer testing.allocator.free(buf);
    // EasyBuild colours the failure line. The text is one line, longer
    // than the 400 bytes `why` prints, with the step and the duration
    // at the end.
    const head = "\x1b[31m== FAILED: Installation ended unsuccessfully: ";
    const tail = " in build step (took 4 secs)\x1b[0m\n";
    @memcpy(buf[0..head.len], head);
    @memset(buf[head.len .. n - tail.len], 'x');
    @memcpy(buf[n - tail.len ..], tail);

    const got = try analyze(arena, buf, .stdout);
    try testing.expectEqualStrings("build", got.step.?);
    try testing.expectEqual(@as(?u64, 4), got.duration_s);
    const v = try verdict(arena, buf);
    try testing.expectEqual(Outcome.failed, v.outcome);
    try testing.expectEqual(@as(?u64, 4), v.duration_s);
    // The line is already in `buf`. Reading it for `why` and `history`
    // keeps the message `why` prints, not a second copy of the line.
    try testing.expect(arena_state.queryCapacity() < 64 * 1024);
    try testing.expectEqual(line_limit, got.message.?.len);
    try testing.expect(got.message.?[0] == 'x');
    try testing.expect(got.message.?[got.message.?.len - 1] == 'x');
}

test "verdict" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var v = try verdict(arena, "== COMPLETED: Installation ended successfully (took 2 mins 52 secs)\n== Build succeeded for 1 out of 1\n");
    try testing.expectEqual(Outcome.success, v.outcome);
    try testing.expectEqual(@as(?u64, 172), v.duration_s);
    v = try verdict(arena, "== COMPLETED: Installation ended successfully (took 5 secs)\n== FAILED: Installation ended unsuccessfully: x failed in\nbuild step (took 1 min 1\nsecs)\nERROR: Installation of x.eb failed\n");
    try testing.expectEqual(Outcome.failed, v.outcome);
    try testing.expectEqual(@as(?u64, 61), v.duration_s);
    v = try verdict(arena, "== resolving dependencies ...\n\nERROR: Missing dependencies: libgreet/1.0\n");
    try testing.expectEqual(Outcome.failed, v.outcome);
    try testing.expectEqual(@as(?u64, null), v.duration_s);
    v = try verdict(arena, "== building...\n");
    try testing.expectEqual(Outcome.unknown, v.outcome);
    v = try verdict(arena, "== COMPLETED: Installation ended successfully (took 1 sec)\n\x1b[31mERROR: late failure\x1b[0m\n");
    try testing.expectEqual(Outcome.failed, v.outcome);
    v = try verdict(arena, "\x1b[31mERROR: Missing dependencies: libgreet/1.0\x1b[0m\n");
    try testing.expectEqual(Outcome.failed, v.outcome);
}

test "coloured EasyBuild output" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const missing = try analyze(arena, "\x1b[31mERROR: Missing dependencies: libgreet/1.0\x1b[0m\n", .stdout);
    try testing.expect(missing.failed);
    try testing.expectEqualStrings("Missing dependencies: libgreet/1.0", missing.message.?);

    const wrapped = "== building...\n" ++
        "\x1b[31m== FAILED: Installation ended unsuccessfully: shell command 'make ...' failed\x1b[0m\n" ++
        "with exit code 2 in build step for hello.eb (took 3 mins 6\n" ++
        "secs)\n" ++
        "\x1b[1m== Results of the build can be found in the log file(s)\x1b[0m\n";
    const a = try analyze(arena, wrapped, .stdout);
    try testing.expectEqualStrings("build", a.step.?);
    try testing.expectEqualStrings("shell command 'make ...' failed with exit code 2 in build step for hello.eb", a.message.?);
    try testing.expectEqual(@as(?u64, 186), a.duration_s);

    const no_took = "== building...\n" ++
        "\x1b[31m== FAILED: Installation ended unsuccessfully: shell command failed\x1b[0m\n" ++
        "\x1b[1m== Results of the build can be found in the log file(s)\x1b[0m\n";
    const bare = try analyze(arena, no_took, .stdout);
    try testing.expectEqualStrings("shell command failed", bare.message.?);
}

test "analyze uses the last FAILED record, not an earlier mention of the phrase" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const before =
        \\DEBUG note: installation ended unsuccessfully in older log (took 1 sec)
        \\src/hello.c:10: error: 'x' undeclared
        \\== FAILED: Installation ended unsuccessfully: shell command failed in build step (took 9 secs)
        \\
    ;
    var a = try analyze(arena, before, .stdout);
    try testing.expectEqualStrings("build", a.step.?);
    try testing.expectEqualStrings("shell command failed in build step", a.message.?);
    try testing.expectEqual(@as(?u64, 9), a.duration_s);
    try testing.expectEqual(@as(usize, 2), a.error_line.?.no);

    const after_failed =
        \\DEBUG note: installation ended unsuccessfully in older log (took 1 sec)
        \\== FAILED: Installation ended unsuccessfully: shell command failed in build step (took 9 secs)
        \\src/hello.c:10: error: 'x' undeclared
        \\
    ;
    a = try analyze(arena, after_failed, .stdout);
    try testing.expectEqual(@as(?u64, 9), a.duration_s);
    try testing.expectEqual(@as(usize, 2), a.error_line.?.no);

    const coloured = "\x1b[31mbuilding and installing pkg/1.0.\x1b[0m\n";
    const kept = try analyze(arena, coloured, .stdout);
    try testing.expectEqualStrings("pkg/1.0", kept.package.?);
}

test "verdict does not retain a coloured line" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const before = arena_state.queryCapacity();
    const line = "\x1b[31mcc1: note: plain text\x1b[0m\n";
    _ = try verdict(arena_state.allocator(), line);
    _ = try verdict(arena_state.allocator(), line);
    try testing.expectEqual(before, arena_state.queryCapacity());
}

test "an empty plain log falls back to its gzip" {
    const gpa = testing.allocator;
    const base = try @import("test_tmpdir.zig").testDir(gpa, "why-gz");
    defer gpa.free(base);
    defer fsx.deleteTree(gpa, fsx.cwd, base) catch {};
    const dir = try fsx.openDir(fsx.cwd, base, false);
    defer sys.close(dir);
    const empty = try sys.openat(dir, "hello.stdout.log", .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true }, 0o644);
    sys.close(empty);
    const body = "== FAILED: Installation ended unsuccessfully: shell command failed (took 9 secs)\n";
    var aw: std.Io.Writer.Allocating = try .initCapacity(gpa, 256);
    defer aw.deinit();
    const window = try gpa.alloc(u8, std.compress.flate.max_window_len);
    defer gpa.free(window);
    var c = try std.compress.flate.Compress.init(&aw.writer, window, .gzip, .best);
    try c.writer.writeAll(body);
    try c.finish();
    const gz = try sys.openat(dir, "hello.stdout.log.gz", .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true }, 0o644);
    try sys.writeAll(gz, aw.written());
    sys.close(gz);

    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const builds = try buildsIn(gpa, arena, dir, base);
    try testing.expectEqual(@as(usize, 1), builds.len);
    var v = try outcomeOf(gpa, arena, dir, base, builds[0]);
    try testing.expectEqual(Outcome.failed, v.outcome);
    try testing.expectEqual(@as(?u64, 9), v.duration_s);

    const plain = try sys.openat(dir, "hello.stdout.log", .{ .ACCMODE = .WRONLY, .TRUNC = true }, 0o644);
    try sys.writeAll(plain, "== COMPLETED: Installation ended successfully (took 2 secs)\n");
    sys.close(plain);
    v = try outcomeOf(gpa, arena, dir, base, builds[0]);
    try testing.expectEqual(Outcome.success, v.outcome);
    try testing.expectEqual(@as(?u64, 2), v.duration_s);
}

test "gunzip reads what gzip wrote, and refuses what it did not" {
    const gpa = testing.allocator;
    var plain: std.ArrayList(u8) = .empty;
    defer plain.deinit(gpa);
    // Two windows, enough to cross a window boundary twice.
    const two_windows = std.compress.flate.max_window_len * 2;
    var n: usize = 0;
    while (plain.items.len < two_windows) : (n += 1) {
        try plain.print(gpa, "== line {d} of a log that repeats itself\n", .{n % 700});
    }
    var aw: std.Io.Writer.Allocating = try .initCapacity(gpa, 4096);
    defer aw.deinit();
    const window = try gpa.alloc(u8, std.compress.flate.max_window_len);
    defer gpa.free(window);
    var c = try std.compress.flate.Compress.init(&aw.writer, window, .gzip, .best);
    try c.writer.writeAll(plain.items);
    try c.finish();
    const got = try gunzip(gpa, aw.written());
    defer gpa.free(got);
    try testing.expectEqualStrings(plain.items, got);

    const twice = try std.mem.concat(gpa, u8, &.{ aw.written(), aw.written() });
    defer gpa.free(twice);
    const both = try gunzip(gpa, twice);
    defer gpa.free(both);
    try testing.expectEqual(2 * plain.items.len, both.len);
    try testing.expectEqualStrings(plain.items, both[plain.items.len..]);

    var bad = try gpa.dupe(u8, aw.written());
    defer gpa.free(bad);
    bad[bad.len - 6] ^= 0xff;
    try testing.expectError(error.BadGzip, gunzip(gpa, bad));
    try testing.expectError(error.BadGzip, gunzip(gpa, aw.written()[0 .. aw.written().len / 2]));
    try testing.expectError(error.BadGzip, gunzip(gpa, "not gzip at all"));
}

test "gunzip reads zero bytes after the last member" {
    const gpa = testing.allocator;
    var aw: std.Io.Writer.Allocating = try .initCapacity(gpa, 64);
    defer aw.deinit();
    const window = try gpa.alloc(u8, std.compress.flate.max_window_len);
    defer gpa.free(window);
    const data = "rotated log line\n";
    var c = try std.compress.flate.Compress.init(&aw.writer, window, .gzip, .best);
    try c.writer.writeAll(data);
    try c.finish();
    const padded = try std.mem.concat(gpa, u8, &.{ aw.written(), &(@as([16]u8, @splat(0))) });
    defer gpa.free(padded);
    const got = try gunzip(gpa, padded);
    defer gpa.free(got);
    try testing.expectEqualStrings(data, got);

    const junk = try std.mem.concat(gpa, u8, &.{ aw.written(), &[_]u8{ 0, 1 } });
    defer gpa.free(junk);
    try testing.expectError(error.BadGzip, gunzip(gpa, junk));
}

test "clip and utf8" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var long: [601]u8 = undefined;
    long[0] = 'x';
    for (0..300) |i| @memcpy(long[1 + 2 * i ..][0..2], "\u{e9}");
    try testing.expectEqual(@as(usize, 400), clip(long[1..]).len);
    try testing.expectEqual(@as(usize, 399), clip(&long).len);
    try testing.expectEqualStrings("a\u{FFFD}b\u{e9}", try utf8(arena, "a\xffb\u{e9}"));
    try testing.expectEqualStrings("\u{FFFD}(\u{FFFD}\u{FFFD}\u{FFFD}", try utf8(arena, "\xc3(\xed\xa0\x80"));
}

test "logOf and isRunName" {
    const k, const n = logOf("hello-2.12.1-GCCcore-14.2.0.failed.ebout.log.gz").?;
    try testing.expectEqual(Kind.session, k);
    try testing.expectEqualStrings("hello-2.12.1-GCCcore-14.2.0", n);
    try testing.expectEqual(Kind.stdout, logOf("a.stdout.log").?[0]);
    try testing.expect(logOf(".stdout.log") == null);
    try testing.expect(logOf("a.keep-logs.log") == null);
    try testing.expect(isRunName("20261117_040615"));
    try testing.expect(isRunName("20240229_120000"));
    try testing.expect(!isRunName("20261117-040615"));
    try testing.expect(!isRunName("2026111_0406150"));
    try testing.expect(!isRunName("99999999_999999"));
    try testing.expect(!isRunName("20261399_999999"));
    try testing.expect(!isRunName("20261117_240000"));
    try testing.expect(!isRunName("20260229_120000"));
    try testing.expect(!isRunName("20261301_000000"));
}

test "isBuildOf takes a name or its start up to a dash" {
    const name = "hello-2.12.1-GCCcore-14.2.0";
    try testing.expect(isBuildOf(name, "hello"));
    try testing.expect(isBuildOf(name, "hello-2.12.1"));
    try testing.expect(isBuildOf(name, name));
    try testing.expect(!isBuildOf(name, "hell"));
    try testing.expect(!isBuildOf(name, "hello-2.12"));
    try testing.expect(isBuildOf("hello-world-1.0", "hello"));
}

test "parseDateBound normalizes dates and rejects invalid ones" {
    try testing.expectEqualStrings("20261117_000000", &(try parseDateBound("2026-11-17", false)));
    try testing.expectEqualStrings("20261117_235959", &(try parseDateBound("2026-11-17", true)));
    try testing.expectEqualStrings("20261117_000000", &(try parseDateBound("20261117", false)));
    try testing.expectEqualStrings("20261117_235959", &(try parseDateBound("20261117", true)));
    try testing.expectEqualStrings("20261117_040615", &(try parseDateBound("20261117_040615", false)));
    try testing.expectEqualStrings("20261117_040615", &(try parseDateBound("20261117_040615", true)));
    try testing.expectEqualStrings("20240229_000000", &(try parseDateBound("2024-02-29", false)));

    try testing.expectError(error.InvalidDate, parseDateBound("", false));
    try testing.expectError(error.InvalidDate, parseDateBound("2026-02-29", false));
    try testing.expectError(error.InvalidDate, parseDateBound("2026-13-01", false));
    try testing.expectError(error.InvalidDate, parseDateBound("2026-11-00", false));
    try testing.expectError(error.InvalidDate, parseDateBound("20261117_240000", false));
    try testing.expectError(error.InvalidDate, parseDateBound("20261117_126000", false));
    try testing.expectError(error.InvalidDate, parseDateBound("20261117_120060", false));
    try testing.expectError(error.InvalidDate, parseDateBound("not-a-date", false));
}

test "DateFilter matches runs within inclusive bounds" {
    const f: DateFilter = .{
        .since_bound = try parseDateBound("2026-11-17", false),
        .until_bound = try parseDateBound("20261117_041222", true),
    };
    try testing.expect(!f.matches("20261116_235959"));
    try testing.expect(f.matches("20261117_000000"));
    try testing.expect(f.matches("20261117_040615"));
    try testing.expect(f.matches("20261117_041222"));
    try testing.expect(!f.matches("20261117_041223"));
}

fn plantSession(root: []const u8, run: []const u8, name: []const u8, body: []const u8) !void {
    var dir_buf: [sys.path_max]u8 = undefined;
    const dir_s = try std.fmt.bufPrint(&dir_buf, "{s}/{s}/cpu", .{ root, run });
    try common.atomic.makedirs(dir_s);
    var file_buf: [sys.path_max]u8 = undefined;
    const file_s = try std.fmt.bufPrint(&file_buf, "{s}/{s}.failed.ebout.log", .{ dir_s, name });
    const fd = try sys.openat(fsx.cwd, file_s, .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true, .NOFOLLOW = true }, 0o644);
    defer sys.close(fd);
    try sys.writeAll(fd, body);
}

fn plantFailure(root: []const u8, run: []const u8, name: []const u8, body: []const u8) !void {
    var dir_buf: [sys.path_max]u8 = undefined;
    const dir_s = try std.fmt.bufPrint(&dir_buf, "{s}/{s}/cpu", .{ root, run });
    try common.atomic.makedirs(dir_s);
    var file_buf: [sys.path_max]u8 = undefined;
    const file_s = try std.fmt.bufPrint(&file_buf, "{s}/{s}.stdout.log", .{ dir_s, name });
    const fd = try sys.openat(fsx.cwd, file_s, .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true, .NOFOLLOW = true }, 0o644);
    defer sys.close(fd);
    try sys.writeAll(fd, body);
}

const KeepFailures = struct {
    arena: Allocator,
    items: std.ArrayList(FailedRunItem) = .empty,
    runs: usize = 0,

    fn one(self: *KeepFailures, f: FailedRunItem) void {
        const a = self.arena;
        self.items.append(a, .{
            .run = a.dupe(u8, f.run) catch unreachable,
            .target = own(a, f.target) catch unreachable,
            .name = a.dupe(u8, f.name) catch unreachable,
            .package = own(a, f.package) catch unreachable,
            .easyconfig = own(a, f.easyconfig) catch unreachable,
            .step = own(a, f.step) catch unreachable,
            .message = own(a, f.message) catch unreachable,
            .duration_s = f.duration_s,
            .log = a.dupe(u8, f.log) catch unreachable,
        }) catch unreachable;
    }

    fn runFailed(self: *KeepFailures) void {
        self.runs += 1;
    }
};

fn expectSameFailures(gpa: Allocator, base: []const u8, args: []const [:0]const u8, as_json: bool, package: ?[]const u8) !void {
    const root = try fsx.openDir(fsx.cwd, base, true);
    defer sys.close(root);
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var scan: FailuresScan = .{
        .gpa = gpa,
        .root = root,
        .root_s = base,
        .runs = try runsIn(gpa, arena, root, base),
        .package_filter = package,
        .target = null,
        .date_filter = .{},
    };
    var keep: KeepFailures = .{ .arena = arena };
    scan.walk(&keep);
    const report: FailuresReport = .{
        .root = base,
        .package = package,
        .target = null,
        .since = null,
        .until = null,
        .counts = .{ .runs = keep.runs, .failed = keep.items.items.len },
        .failures = keep.items.items,
    };
    var expect: std.Io.Writer.Allocating = .init(gpa);
    defer expect.deinit();
    if (as_json) try writeJson(&expect.writer, report) else try writeFailures(&expect.writer, report);
    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(gpa);
    try testing.expectEqual(@as(u8, 0), emitFailures(gpa, args, &got));
    try testing.expectEqualStrings(expect.written(), got.items);
}

test "failures text and json match a report that kept the list" {
    const gpa = testing.allocator;
    const base = try @import("test_tmpdir.zig").testDir(gpa, "failures-stream");
    defer gpa.free(base);
    defer fsx.deleteTree(gpa, fsx.cwd, base) catch {};
    try plantFailure(base, "20260101_000000", "aa", "== FAILED: Installation ended unsuccessfully: short in build step (took 4 secs)\n");
    try plantFailure(base, "20260101_000001", "longer-name", "== FAILED: Installation ended unsuccessfully: longer message in sanitycheck step (took 2 mins 3 secs)\n");
    try plantFailure(base, "20260101_000001", "ok-build", "== COMPLETED: Installation ended successfully (took 2 mins 3 secs)\n");
    try plantFailure(base, "20260101_000002", "other-1.0", "== FAILED: Installation ended unsuccessfully: skipped in fetch step (took 1 sec)\n");
    const root_z = try gpa.dupeSentinel(u8, base, 0);
    defer gpa.free(root_z);

    try expectSameFailures(gpa, base, &.{ "--root", root_z }, false, null);
    try expectSameFailures(gpa, base, &.{ "--root", root_z, "--json" }, true, null);
    try expectSameFailures(gpa, base, &.{ "--root", root_z, "--package", "longer-name" }, false, "longer-name");
    try expectSameFailures(gpa, base, &.{ "--root", root_z, "--package", "longer-name", "--json" }, true, "longer-name");
    try expectSameFailures(gpa, base, &.{ "--root", root_z, "--package", "absent" }, false, "absent");
    try expectSameFailures(gpa, base, &.{ "--root", root_z, "--package", "absent", "--json" }, true, "absent");
}

test "failures keeps the scratch of one build" {
    const gpa = testing.allocator;
    const base = try @import("test_tmpdir.zig").testDir(gpa, "failures-scratch");
    defer gpa.free(base);
    defer fsx.deleteTree(gpa, fsx.cwd, base) catch {};
    var body_buf: [384]u8 = undefined;
    const prefix = "== FAILED: Installation ended unsuccessfully: ";
    const suffix = " in build step (took 4 secs)\n";
    @memcpy(body_buf[0..prefix.len], prefix);
    @memset(body_buf[prefix.len..][0..300], 'x');
    @memcpy(body_buf[prefix.len + 300 ..][0..suffix.len], suffix);
    const body = body_buf[0 .. prefix.len + 300 + suffix.len];
    var i: usize = 0;
    while (i < 120) : (i += 1) {
        var stamp_buf: [15]u8 = undefined;
        const stamp = try std.fmt.bufPrint(&stamp_buf, "20260101_00{d:0>2}{d:0>2}", .{ i / 60, i % 60 });
        try plantFailure(base, stamp, "pkg-1.0", body);
    }
    const root = try fsx.openDir(fsx.cwd, base, true);
    defer sys.close(root);
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var scan: FailuresScan = .{
        .gpa = gpa,
        .root = root,
        .root_s = base,
        .runs = try runsIn(gpa, arena, root, base),
        .package_filter = null,
        .target = null,
        .date_filter = .{},
    };
    const Held = struct {
        fn one(_: *@This(), _: FailedRunItem) void {}
        fn runFailed(_: *@This()) void {}
    };
    var held: Held = .{};
    scan.walk(&held);
    try testing.expect(scan.held > 0);
    try testing.expect(scan.held < 8 * 1024);
}

fn holdStderr(pipe: *[2]i32) !i32 {
    try testing.expectEqual(linux.E.SUCCESS, linux.errno(linux.pipe2(pipe, .{ .CLOEXEC = true })));
    const saved = linux.dup(2);
    try testing.expectEqual(linux.E.SUCCESS, linux.errno(saved));
    try testing.expectEqual(linux.E.SUCCESS, linux.errno(linux.dup2(pipe[1], 2)));
    _ = linux.close(pipe[1]);
    return @intCast(saved);
}

fn releaseStderr(saved: i32, pipe: [2]i32, buf: []u8) ![]const u8 {
    try testing.expectEqual(linux.E.SUCCESS, linux.errno(linux.dup2(saved, 2)));
    _ = linux.close(saved);
    defer _ = linux.close(pipe[0]);
    var len: usize = 0;
    while (len < buf.len) {
        const rc = linux.read(pipe[0], buf[len..].ptr, buf.len - len);
        if (linux.errno(rc) != .SUCCESS) return error.TestUnexpectedResult;
        if (rc == 0) break;
        len += rc;
    }
    return buf[0..len];
}

test "a quiet failures scan leaves another scan's warnings" {
    const gpa = testing.allocator;
    const base = try @import("test_tmpdir.zig").testDir(gpa, "failures-quiet");
    defer gpa.free(base);
    defer fsx.deleteTree(gpa, fsx.cwd, base) catch {};
    try plantFailure(base, "20260101_000000", "aa", "== FAILED: Installation ended unsuccessfully: short in build step (took 4 secs)\n");
    var file_buf: [sys.path_max]u8 = undefined;
    const bad = try std.fmt.bufPrint(&file_buf, "{s}/20260101_000000/cpu/bb.stdout.log.gz", .{base});
    const fd = try sys.openat(fsx.cwd, bad, .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true, .NOFOLLOW = true }, 0o644);
    try sys.writeAll(fd, "not gzip");
    sys.close(fd);

    const root = try fsx.openDir(fsx.cwd, base, true);
    defer sys.close(root);
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const runs = try runsIn(gpa, arena, root, base);
    var quiet_scan: FailuresScan = .{
        .gpa = gpa,
        .root = root,
        .root_s = base,
        .runs = runs,
        .package_filter = null,
        .target = null,
        .date_filter = .{},
        .quiet = true,
    };
    var loud_scan = quiet_scan;
    loud_scan.quiet = false;
    const Held = struct {
        fn one(_: *@This(), _: FailedRunItem) void {}
        fn runFailed(_: *@This()) void {}
    };
    const Inside = struct {
        other: *FailuresScan,
        walked: usize = 0,
        fn one(self: *@This(), _: FailedRunItem) void {
            var held: Held = .{};
            self.other.walk(&held);
            self.walked += 1;
        }
        fn runFailed(_: *@This()) void {}
    };
    var inside: Inside = .{ .other = &loud_scan };
    var pipe: [2]i32 = undefined;
    var buf: [4096]u8 = undefined;

    const saved = try holdStderr(&pipe);
    var restored = false;
    defer if (!restored) {
        _ = linux.dup2(saved, 2);
        _ = linux.close(saved);
    };
    quiet_scan.walk(&inside);
    restored = true;
    const said = try releaseStderr(saved, pipe, &buf);
    try testing.expect(inside.walked > 0);
    try testing.expectEqual(inside.walked, std.mem.count(u8, said, "bb.stdout.log.gz: BadGzip"));
    try testing.expect(quiet_scan.quiet);
    try testing.expect(!loud_scan.quiet);
}

test "failures names an unreadable log on the first pass only" {
    const gpa = testing.allocator;
    const base = try @import("test_tmpdir.zig").testDir(gpa, "failures-warn-once");
    defer gpa.free(base);
    defer fsx.deleteTree(gpa, fsx.cwd, base) catch {};
    try plantFailure(base, "20260101_000000", "aa", "== FAILED: Installation ended unsuccessfully: short in build step (took 4 secs)\n");
    var file_buf: [sys.path_max]u8 = undefined;
    const bad = try std.fmt.bufPrint(&file_buf, "{s}/20260101_000000/cpu/bb.stdout.log.gz", .{base});
    const fd = try sys.openat(fsx.cwd, bad, .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true, .NOFOLLOW = true }, 0o644);
    try sys.writeAll(fd, "not gzip");
    sys.close(fd);
    const root_z = try gpa.dupeSentinel(u8, base, 0);
    defer gpa.free(root_z);
    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(gpa);
    var pipe: [2]i32 = undefined;
    var buf: [4096]u8 = undefined;

    const saved = try holdStderr(&pipe);
    var restored = false;
    defer if (!restored) {
        _ = linux.dup2(saved, 2);
        _ = linux.close(saved);
    };
    const code = emitFailures(gpa, &.{ "--root", root_z }, &got);
    restored = true;
    const said = try releaseStderr(saved, pipe, &buf);
    try testing.expectEqual(@as(u8, 0), code);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, said, "bb.stdout.log.gz: BadGzip"));
}

test "groupCauses sums to the failed builds, most frequent first" {
    const gpa = testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const step_of = [_]?[]const u8{ "build", "fetch", "build", null, "build" };
    const line_of = [_]?[]const u8{ "err a", "err b", "err a", null, "err c" };
    const groups = try groupCauses(arena, &step_of, &line_of);
    var sum: usize = 0;
    for (groups) |g| sum += g.count;
    try testing.expectEqual(step_of.len, sum);
    try testing.expectEqual(@as(usize, 4), groups.len);
    try testing.expectEqual(@as(usize, 2), groups[0].count);
    try testing.expectEqualStrings("build", groups[0].step.?);
    try testing.expectEqualStrings("err a", groups[0].@"error".?);
    try testing.expectEqual(@as(usize, 1), groups[1].count);
    try testing.expect(groups[1].step == null);
    try testing.expect(groups[1].@"error" == null);
    try testing.expectEqualStrings("build", groups[2].step.?);
    try testing.expectEqualStrings("err c", groups[2].@"error".?);
    try testing.expectEqualStrings("fetch", groups[3].step.?);
    try testing.expectEqualStrings("err b", groups[3].@"error".?);
}

test "failures --causes groups the step and the error line" {
    const gpa = testing.allocator;
    const base = try @import("test_tmpdir.zig").testDir(gpa, "failures-causes");
    defer gpa.free(base);
    defer fsx.deleteTree(gpa, fsx.cwd, base) catch {};
    const build_err =
        \\src/hello.c:12: error: expected ';' before '}' token
        \\== FAILED: Installation ended unsuccessfully: shell command failed in build step (took 4 secs)
        \\
    ;
    const fetch_err =
        \\== FAILED: Installation ended unsuccessfully: Checksum verification failed in fetch step (took 9 secs)
        \\
    ;
    try plantFailure(base, "20260102_000000", "aa", build_err);
    try plantFailure(base, "20260102_000001", "bb", build_err);
    try plantFailure(base, "20260102_000001", "ok-build", "== COMPLETED: Installation ended successfully (took 2 secs)\n");
    try plantFailure(base, "20260102_000002", "cc", fetch_err);
    const root_z = try gpa.dupeSentinel(u8, base, 0);
    defer gpa.free(root_z);

    try expectSameFailures(gpa, base, &.{ "--root", root_z }, false, null);
    try expectSameFailures(gpa, base, &.{ "--root", root_z, "--json" }, true, null);

    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(gpa);
    try testing.expectEqual(@as(u8, 0), emitFailures(gpa, &.{ "--root", root_z, "--causes" }, &got));
    const text = try std.fmt.allocPrint(gpa,
        \\{s}: 3 failed builds in 2 causes
        \\
        \\COUNT  STEP   ERROR
        \\    2  build  src/hello.c:12: error: expected ';' before '}}' token
        \\    1  fetch  == FAILED: Installation ended unsuccessfully: Checksum verification failed in fetch step
        \\
    , .{base});
    defer gpa.free(text);
    try testing.expectEqualStrings(text, got.items);

    got.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 0), emitFailures(gpa, &.{ "--root", root_z, "--causes", "--package", "absent" }, &got));
    const none = try std.fmt.allocPrint(gpa, "{s}: 0 failed builds in 0 causes\n", .{base});
    defer gpa.free(none);
    try testing.expectEqualStrings(none, got.items);

    got.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 0), emitFailures(gpa, &.{ "--root", root_z, "--causes", "--json" }, &got));
    var parsed = try std.json.parseFromSlice(std.json.Value, gpa, got.items, .{});
    defer parsed.deinit();
    const doc = parsed.value.object;
    try testing.expectEqual(@as(i64, 1), doc.get("schema_version").?.integer);
    try testing.expectEqualStrings("failure-causes", doc.get("kind").?.string);
    const counts = doc.get("counts").?.object;
    try testing.expectEqual(@as(i64, 3), counts.get("failed").?.integer);
    try testing.expectEqual(@as(i64, 2), counts.get("causes").?.integer);
    const causes = doc.get("causes").?.array;
    try testing.expectEqual(@as(usize, 2), causes.items.len);
    var sum: i64 = 0;
    for (causes.items) |item| sum += item.object.get("count").?.integer;
    try testing.expectEqual(@as(i64, 3), sum);
    try testing.expectEqual(@as(i64, 2), causes.items[0].object.get("count").?.integer);
    try testing.expectEqualStrings("build", causes.items[0].object.get("step").?.string);
    try testing.expectEqualStrings("src/hello.c:12: error: expected ';' before '}' token", causes.items[0].object.get("error").?.string);
}

test "failures --causes clips the failure after the log site is left off" {
    const gpa = testing.allocator;
    const base = try @import("test_tmpdir.zig").testDir(gpa, "failures-causes-clip");
    defer gpa.free(base);
    defer fsx.deleteTree(gpa, fsx.cwd, base) catch {};
    var body: [420]u8 = undefined;
    @memset(&body, 'Q');
    const early = try std.fmt.allocPrint(gpa,
        \\== 2026-11-17 04:09:25,312 easyblock.py:5068 INFO Starting build step
        \\== 2026-11-17 04:09:25,758 a.py:1 ERROR EasyBuild encountered an error: {s} (at easybuild/framework/easyblock.py:5266 in run_all_steps)
        \\== 2026-11-17 04:09:25,759 build_log.py:330 INFO FAILED: Installation ended unsuccessfully: shell command 'make' failed with exit code 2 in build step for hello.eb (took 3 mins 6 secs)
        \\
    , .{&body});
    defer gpa.free(early);
    const later = try std.fmt.allocPrint(gpa,
        \\== 2026-12-01 01:02:03,004 easyblock.py:5100 INFO Starting build step
        \\== 2026-12-01 01:02:03,100 build_log.py:24000 ERROR EasyBuild encountered an error: {s} (took 48 secs) (at easybuild/framework/easyblock.py:9 in run_all_steps)
        \\== 2026-12-01 01:02:03,101 build_log.py:330 INFO FAILED: Installation ended unsuccessfully: shell command 'make' failed with exit code 2 in build step for hello.eb (took 1 day 2 hours)
        \\
    , .{&body});
    defer gpa.free(later);
    try plantSession(base, "20260102_000000", "aa", early);
    try plantSession(base, "20260103_010203", "bb", later);
    const root_z = try gpa.dupeSentinel(u8, base, 0);
    defer gpa.free(root_z);

    try expectSameFailures(gpa, base, &.{ "--root", root_z }, false, null);

    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(gpa);
    try testing.expectEqual(@as(u8, 0), emitFailures(gpa, &.{ "--root", root_z }, &got));
    try testing.expect(std.mem.indexOf(u8, got.items, "2 failed builds in 2 runs") != null);

    got.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 0), emitFailures(gpa, &.{ "--root", root_z, "--causes" }, &got));
    const full = try std.fmt.allocPrint(gpa, "== 2026-11-17 04:09:25,758 a.py:1 ERROR EasyBuild encountered an error: {s} (at easybuild/framework/easyblock.py:5266 in run_all_steps)", .{&body});
    defer gpa.free(full);
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const want = (try causeLine(arena_state.allocator(), full)).?;
    const text = try std.fmt.allocPrint(gpa,
        \\{s}: 2 failed builds in 1 cause
        \\
        \\COUNT  STEP   ERROR
        \\    2  build  {s}
        \\
    , .{ base, want });
    defer gpa.free(text);
    try testing.expectEqualStrings(text, got.items);
}

test "causeLine keeps one failure across time, place and duration" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const early = "== 2026-11-17 04:09:25,758 build_log.py:233 ERROR EasyBuild encountered an error: shell command 'make ...' failed with exit code 2 in build step for hello.eb (at easybuild/framework/easyblock.py:5266 in run_all_steps)";
    const later = "== 2026-12-01 01:02:03,100 build_log.py:240 ERROR EasyBuild encountered an error: shell command 'make ...' failed with exit code 2 in build step for hello.eb (took 48 secs) (at easybuild/framework/easyblock.py:5300 in run_all_steps)";
    const outer = "== 2026-12-01 01:02:03,100 build_log.py:240 ERROR EasyBuild encountered an error: shell command 'make ...' failed with exit code 2 in build step for hello.eb (at easybuild/framework/easyblock.py:5300 in run_all_steps) (took 9 secs)";
    const want = "EasyBuild encountered an error: shell command 'make ...' failed with exit code 2 in build step for hello.eb";
    try testing.expectEqualStrings(want, (try causeLine(arena, early)).?);
    try testing.expectEqualStrings(want, (try causeLine(arena, later)).?);
    try testing.expectEqualStrings(want, (try causeLine(arena, outer)).?);
    const deps = "== 2026-11-17 04:01:22,080 build_log.py:233 ERROR EasyBuild encountered an error: Missing dependencies: libgreet/1.0 (no easyconfig file or existing module found) (at easybuild/tools/robot.py:352 in raise_error_missing_deps)";
    try testing.expectEqualStrings("EasyBuild encountered an error: Missing dependencies: libgreet/1.0 (no easyconfig file or existing module found)", (try causeLine(arena, deps)).?);
    try testing.expectEqualStrings("== FAILED: Installation ended unsuccessfully: Checksum verification failed in fetch step", (try causeLine(arena, "== FAILED: Installation ended unsuccessfully: Checksum verification failed in fetch step (took 9 secs)")).?);
    try testing.expectEqualStrings("src/hello.c:12: error: expected ';' before '}' token", (try causeLine(arena, "src/hello.c:12: error: expected ';' before '}' token")).?);
    try testing.expectEqualStrings("note (at home in the log)", (try causeLine(arena, "note (at home in the log)")).?);
    try testing.expectEqualStrings("note (took 9 secs) (at home in the log)", (try causeLine(arena, "note (took 9 secs) (at home in the log)")).?);
    try testing.expectEqualStrings("note (took 1 sec) inside the failure", (try causeLine(arena, "note (took 1 sec) inside the failure (took 9 secs)")).?);
    try testing.expectEqualStrings("note (took 1 sec)", (try causeLine(arena, "note (took 1 sec) (took 9 secs)")).?);
    try testing.expectEqualStrings("note (took 1 sec) (took 2 secs)", (try causeLine(arena, "note (took 1 sec) (took 2 secs) (took 9 secs)")).?);
    try testing.expectEqualStrings("note (at easybuild/framework/easyblock.py:1 in run_step)", (try causeLine(arena, "note (at easybuild/framework/easyblock.py:1 in run_step) (at easybuild/framework/easyblock.py:2 in run_all_steps)")).?);
    try testing.expectEqualStrings("note (took 1 sec)", (try causeLine(arena, "note (took 1 sec) (at easybuild/framework/easyblock.py:1 in run_step) (took 9 secs)")).?);
    try testing.expectEqualStrings("msg (at a.py:1 in f)", (try causeLine(arena, "msg (at a.py:1 in f) (took 9 secs) (at b.py:2 in g)")).?);
    try testing.expectEqualStrings("note (at home in the log)", (try causeLine(arena, "note (at home in the log) (at easybuild/framework/easyblock.py:1 in run_step)")).?);
    try testing.expectEqualStrings("Missing dependencies: libgreet/1.0 (no easyconfig file or existing module found)", (try causeLine(arena, "Missing dependencies: libgreet/1.0 (no easyconfig file or existing module found) (took 12 secs)")).?);
    try testing.expect((try causeLine(arena, null)) == null);
    var long: [420]u8 = undefined;
    @memset(&long, 'Q');
    const near = try std.fmt.allocPrint(arena, "== 2026-11-17 04:09:25,758 a.py:1 ERROR EasyBuild encountered an error: {s} (at easybuild/framework/easyblock.py:5266 in run_all_steps)", .{&long});
    const far = try std.fmt.allocPrint(arena, "== 2026-12-01 01:02:03,100 build_log.py:24000 ERROR EasyBuild encountered an error: {s} (took 48 secs) (at easybuild/framework/easyblock.py:9 in run_all_steps)", .{&long});
    const clipped = (try causeLine(arena, near)).?;
    try testing.expectEqual(line_limit, clipped.len);
    try testing.expectEqualStrings(clipped, (try causeLine(arena, far)).?);
    try testing.expectEqualStrings(want, (try causeLine(arena, "\x1b[31m" ++ early ++ "\x1b[0m")).?);
    try testing.expectEqualStrings(want, (try causeLine(arena, "\x1b[1;31m" ++ later ++ "\x1b[0m")).?);
    const coloured = "== FAILED: Installation ended unsuccessfully: shell command failed in build step";
    try testing.expectEqualStrings(coloured, (try causeLine(arena, "\x1b[31m== FAILED: Installation ended unsuccessfully: shell command failed in build step (took 3 mins 6 secs)\x1b[0m")).?);
    try testing.expectEqualStrings(coloured, (try causeLine(arena, "\x1b[1;31m== FAILED: Installation ended unsuccessfully: shell command failed in build step (took 48 secs)\x1b[0m")).?);
}

test "UnresolvedTrack keeps the latest failure of each pair that no later success cleared" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var track: UnresolvedTrack = .{ .arena = arena };
    const seen = [_]struct { []const u8, []const u8, Outcome }{
        .{ "cpu", "aa", .failed },
        .{ "cpu", "bb", .failed },
        .{ "gpu", "aa", .failed },
        .{ "cpu", "aa", .failed },
        .{ "cpu", "bb", .success },
        .{ "gpu", "aa", .unknown },
        .{ "", "aa", .failed },
        .{ "cpu", "cc", .success },
        .{ "cpu", "cc", .failed },
    };
    for (seen) |s| _ = try track.note(s[0], s[1], s[2]);
    try testing.expectEqualSlices(usize, &.{ 2, 3, 6, 8 }, try track.rows(arena));
    try testing.expectEqual(@as(?usize, 0), track.find("cpu", "aa"));
    try testing.expect(track.find("cpu", "zz") == null);
}

fn plantIn(root: []const u8, run: []const u8, target: []const u8, name: []const u8, body: []const u8) !void {
    var name_buf: [sys.path_max]u8 = undefined;
    const file = try std.fmt.bufPrint(&name_buf, "{s}.stdout.log", .{name});
    try plantNamed(root, run, target, file, body);
}

fn plantNamed(root: []const u8, run: []const u8, target: []const u8, file: []const u8, body: []const u8) !void {
    var dir_buf: [sys.path_max]u8 = undefined;
    const dir_s = if (target.len == 0)
        try std.fmt.bufPrint(&dir_buf, "{s}/{s}", .{ root, run })
    else
        try std.fmt.bufPrint(&dir_buf, "{s}/{s}/{s}", .{ root, run, target });
    try common.atomic.makedirs(dir_s);
    var file_buf: [sys.path_max]u8 = undefined;
    const file_s = try std.fmt.bufPrint(&file_buf, "{s}/{s}", .{ dir_s, file });
    const fd = try sys.openat(fsx.cwd, file_s, .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true, .NOFOLLOW = true }, 0o644);
    defer sys.close(fd);
    try sys.writeAll(fd, body);
}

fn gzipBody(gpa: Allocator, body: []const u8) ![]u8 {
    var aw: std.Io.Writer.Allocating = try .initCapacity(gpa, 256);
    defer aw.deinit();
    const window = try gpa.alloc(u8, std.compress.flate.max_window_len);
    defer gpa.free(window);
    var c = try std.compress.flate.Compress.init(&aw.writer, window, .gzip, .best);
    try c.writer.writeAll(body);
    try c.finish();
    return gpa.dupe(u8, aw.written());
}

test "failures --unresolved lists each open failure once" {
    const gpa = testing.allocator;
    const base = try @import("test_tmpdir.zig").testDir(gpa, "failures-unresolved");
    defer gpa.free(base);
    defer fsx.deleteTree(gpa, fsx.cwd, base) catch {};
    const bad = "== FAILED: Installation ended unsuccessfully: short in build step (took 4 secs)\n";
    const good = "== COMPLETED: Installation ended successfully (took 2 secs)\n";
    try plantIn(base, "20260101_000000", "cpu", "aa-1.0", bad);
    try plantIn(base, "20260101_000000", "cpu", "bb-1.0", bad);
    try plantIn(base, "20260101_000000", "gpu", "aa-1.0", bad);
    try plantIn(base, "20260102_000000", "cpu", "aa-1.0", bad);
    try plantIn(base, "20260102_000000", "cpu", "bb-1.0", good);
    try plantIn(base, "20260103_000000", "gpu", "aa-1.0", "== building\n");
    try plantIn(base, "20260103_000000", "", "cc-1.0", bad);
    const root_z = try gpa.dupeSentinel(u8, base, 0);
    defer gpa.free(root_z);

    try expectSameFailures(gpa, base, &.{ "--root", root_z }, false, null);
    try expectSameFailures(gpa, base, &.{ "--root", root_z, "--json" }, true, null);

    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(gpa);
    try testing.expectEqual(@as(u8, 0), emitFailures(gpa, &.{ "--root", root_z, "--unresolved" }, &got));
    const text = try std.fmt.allocPrint(gpa,
        \\{s}: 3 unresolved failures in 3 runs
        \\
        \\RUN              TARGET  STEP   DURATION  NAME
        \\20260101_000000  gpu     build  4s        aa-1.0
        \\20260102_000000  cpu     build  4s        aa-1.0
        \\20260103_000000  -       build  4s        cc-1.0
        \\
    , .{base});
    defer gpa.free(text);
    try testing.expectEqualStrings(text, got.items);

    got.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 0), emitFailures(gpa, &.{ "--root", root_z, "--unresolved", "--json", "--until", "2026-01-01", "--target", "cpu" }, &got));
    var parsed = try std.json.parseFromSlice(std.json.Value, gpa, got.items, .{});
    defer parsed.deinit();
    const doc = parsed.value.object;
    try testing.expectEqualStrings("failures-unresolved", doc.get("kind").?.string);
    const counts = doc.get("counts").?.object;
    try testing.expectEqual(@as(i64, 1), counts.get("runs").?.integer);
    try testing.expectEqual(@as(i64, 2), counts.get("failed").?.integer);
    const rows = doc.get("failures").?.array.items;
    try testing.expectEqualStrings("aa-1.0", rows[0].object.get("name").?.string);
    try testing.expectEqualStrings("bb-1.0", rows[1].object.get("name").?.string);

    got.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 0), emitFailures(gpa, &.{ "--root", root_z, "--unresolved", "--package", "bb" }, &got));
    const none = try std.fmt.allocPrint(gpa, "{s}: 0 unresolved failures in 0 runs\n", .{base});
    defer gpa.free(none);
    try testing.expectEqualStrings(none, got.items);
}

test "failures --unresolved pairs gzip and session logs by NAME and target" {
    const gpa = testing.allocator;
    const base = try @import("test_tmpdir.zig").testDir(gpa, "failures-unresolved-logs");
    defer gpa.free(base);
    defer fsx.deleteTree(gpa, fsx.cwd, base) catch {};
    const failed4 = "== FAILED: Installation ended unsuccessfully: short in build step (took 4 secs)\n";
    const failed9 = "== FAILED: Installation ended unsuccessfully: later in test step (took 9 secs)\n";
    const good = "== COMPLETED: Installation ended successfully (took 2 secs)\n";
    const unknown = "== building and installing hello/1.0...\n";
    const session =
        \\== 2026-11-17 04:09:25,312 easyblock.py:5068 INFO Starting build step
        \\== 2026-11-17 04:09:25,759 build_log.py:330 INFO FAILED: Installation ended unsuccessfully: session only in build step (took 11 secs)
        \\
    ;
    const gz4 = try gzipBody(gpa, failed4);
    defer gpa.free(gz4);
    const gz9 = try gzipBody(gpa, failed9);
    defer gpa.free(gz9);
    const gz_good = try gzipBody(gpa, good);
    defer gpa.free(gz_good);
    const gz_unknown = try gzipBody(gpa, unknown);
    defer gpa.free(gz_unknown);
    const gz_session = try gzipBody(gpa, session);
    defer gpa.free(gz_session);

    try plantNamed(base, "20260101_000000", "cpu", "aa-1.0.stdout.log.gz", gz4);
    try plantNamed(base, "20260102_000000", "cpu", "aa-1.0.stdout.log", failed9);
    try plantNamed(base, "20260103_000000", "cpu", "aa-1.0.stdout.log.gz", gz_unknown);
    try plantNamed(base, "20260101_000000", "cpu", "ii-1.0.stdout.log.gz", gz4);
    try plantNamed(base, "20260102_000000", "cpu", "ii-1.0.stdout.log.gz", gz9);
    try plantNamed(base, "20260101_000000", "cpu", "ee-1.0.stdout.log", good);
    try plantNamed(base, "20260102_000000", "cpu", "ee-1.0.stdout.log.gz", gz9);
    try plantNamed(base, "20260101_000000", "cpu", "bb-1.0.failed.ebout.log", session);
    try plantNamed(base, "20260102_000000", "cpu", "bb-1.0.stdout.log", good);
    try plantNamed(base, "20260101_000000", "cpu", "hh-1.0.stdout.log", failed4);
    try plantNamed(base, "20260102_000000", "cpu", "hh-1.0.stdout.log", good);
    try plantNamed(base, "20260102_000000", "cpu", "hh-1.0.failed.ebout.log", session);
    try plantNamed(base, "20260101_000000", "gpu", "aa-1.0.stdout.log", good);
    try plantNamed(base, "20260101_000000", "", "cc-1.0.failed.ebout.log.gz", gz_session);
    try plantNamed(base, "20260101_000000", "zen", "gg-1.0.stdout.log", "");
    try plantNamed(base, "20260101_000000", "zen", "gg-1.0.stdout.log.gz", gz4);
    try plantNamed(base, "20260103_000000", "zen", "gg-1.0.stdout.log.gz", gz_good);
    try plantNamed(base, "20260101_000000", "cpu", "ff-1.0.stdout.log", failed4);
    try plantNamed(base, "20260103_000000", "cpu", "ff-1.0.stdout.log.gz", "not gzip at all");

    const root_z = try gpa.dupeSentinel(u8, base, 0);
    defer gpa.free(root_z);
    try expectSameFailures(gpa, base, &.{ "--root", root_z }, false, null);

    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(gpa);
    try testing.expectEqual(@as(u8, 0), emitFailures(gpa, &.{ "--root", root_z, "--unresolved" }, &got));
    const text = try std.fmt.allocPrint(gpa,
        \\{s}: 5 unresolved failures in 2 runs
        \\
        \\RUN              TARGET  STEP   DURATION  NAME
        \\20260101_000000  -       build  11s       cc-1.0
        \\20260101_000000  cpu     build  4s        ff-1.0
        \\20260102_000000  cpu     test   9s        aa-1.0
        \\20260102_000000  cpu     test   9s        ee-1.0
        \\20260102_000000  cpu     test   9s        ii-1.0
        \\
    , .{base});
    defer gpa.free(text);
    try testing.expectEqualStrings(text, got.items);

    got.clearRetainingCapacity();
    try testing.expectEqual(@as(u8, 0), emitFailures(gpa, &.{ "--root", root_z, "--unresolved", "--json" }, &got));
    var parsed = try std.json.parseFromSlice(std.json.Value, gpa, got.items, .{});
    defer parsed.deinit();
    const rows = parsed.value.object.get("failures").?.array.items;
    try testing.expectEqual(@as(usize, 5), rows.len);
    try testing.expect(rows[0].object.get("target").? == .null);
    try testing.expect(std.mem.endsWith(u8, rows[0].object.get("log").?.string, "/cc-1.0.failed.ebout.log.gz"));
    try testing.expect(std.mem.endsWith(u8, rows[1].object.get("log").?.string, "/cpu/ff-1.0.stdout.log"));
    try testing.expect(std.mem.endsWith(u8, rows[2].object.get("log").?.string, "/cpu/aa-1.0.stdout.log"));
    try testing.expect(std.mem.endsWith(u8, rows[3].object.get("log").?.string, "/cpu/ee-1.0.stdout.log.gz"));
    try testing.expect(std.mem.endsWith(u8, rows[4].object.get("log").?.string, "/cpu/ii-1.0.stdout.log.gz"));
    try testing.expectEqualStrings("aa-1.0", rows[2].object.get("name").?.string);
    try testing.expectEqualStrings("ii-1.0", rows[4].object.get("name").?.string);
}

const fuzz_corpus = @import("fuzz_corpus.zig");

const fuzz_date_seeds = [_][]const u8{
    fuzz_corpus.seed("date.txt"),
    fuzz_corpus.entry(&.{"20260102_030405"}),
    fuzz_corpus.entry(&.{"20240229"}),
    fuzz_corpus.seed("empty.bin"),
};

fn fuzzDateBound(_: void, smith: *std.testing.Smith) anyerror!void {
    var buf: [64]u8 = undefined;
    const raw = buf[0..smith.slice(&buf)];
    const since = parseDateBound(raw, false) catch {
        try std.testing.expect(!isRunName(raw));
        return;
    };
    const until = try parseDateBound(raw, true);
    try std.testing.expect(isRunName(&since));
    try std.testing.expect(std.mem.order(u8, &since, &until) != .gt);
    try std.testing.expectEqualStrings(since[0..8], until[0..8]);
}

test "fuzz date bounds" {
    try std.testing.fuzz({}, fuzzDateBound, .{ .corpus = &fuzz_date_seeds });
}
