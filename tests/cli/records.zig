//! loads, runs, pending, and the tutorial page that names why.

const std = @import("std");
const harness = @import("harness.zig");

test "loads names who loaded a module" {
    var fx = try harness.Fixture.init("loads");
    defer fx.deinit();
    const log = try fx.write("moduleUsage.log",
        \\Nov 17 12:00:01 login01 ModuleUsageTracking: user=alice module=GROMACS/2024.1 path=/cvmfs/g.lua host=login01 time=1731840001.250000
        \\this line is not a record
        \\user=bob module=GCC/13.2.0 path=/cvmfs/host=not-a-field.lua host=login02 time=1731840002.000000
        \\user=cara module=GROMACS/2024.1 path=/other.lua host=login01 time=1731840099.5
        \\user=dana module=GROMACS/2024.1 path=/missing-host.lua time=1
        \\
    );
    const one = try fx.run(&.{ "loads", "--module", "GROMACS/2024.1", log });
    try harness.expectCode(one, 0);
    try harness.expectOut(one, "user=alice host=login01 time=1731840001.250000 path=/cvmfs/g.lua\nuser=cara host=login01 time=1731840099.5 path=/other.lua");
    const joined = try fx.run(&.{ "loads", "--module=GCC/13.2.0", log });
    try harness.expectCode(joined, 0);
    try harness.expectOut(joined, "user=bob host=login02 time=1731840002.000000 path=/cvmfs/host=not-a-field.lua");
    const none = try fx.run(&.{ "loads", "--module", "Missing/1.0", log });
    try harness.expectCode(none, 0);
    try harness.expectOut(none, "no load of Missing/1.0");
    const refused = try fx.run(&.{ "loads", log });
    try harness.expectCode(refused, 2);
    try harness.expectErr(refused, "eb-keep-logs: loads needs --module");
}

test "runs names who ran an executable" {
    var fx = try harness.Fixture.init("runs");
    defer fx.deinit();
    const log = try fx.write("runs.json",
        \\{
        \\  "userT": {
        \\    "cwd": "/lustre/medusa/faheymr",
        \\    "exec_path": "/lustre/medusa/faheymr/hello_world",
        \\    "start_time": 1428766963,
        \\    "syshost": "darter",
        \\    "user": "faheymr"
        \\  }
        \\}
        \\{
        \\  "function": ["MPI_Init"],
        \\  "resultT": { "exec_path": "/lustre/medusa/faheymr/hello_world", "build_user": "faheymr" }
        \\}
        \\{
        \\  "userT": {
        \\    "exec_path": "/opt/site/bin/gmx",
        \\    "start_time": "1428767000.5",
        \\    "syshost": "login01",
        \\    "user": "ada"
        \\  }
        \\}
        \\
    );
    const base = try fx.run(&.{ "runs", "--exec", "hello_world", log });
    try harness.expectCode(base, 0);
    try harness.expectOut(base, "user=faheymr host=darter time=1428766963 path=/lustre/medusa/faheymr/hello_world");
    const full = try fx.run(&.{ "runs", "--exec=/opt/site/bin/gmx", log });
    try harness.expectCode(full, 0);
    try harness.expectOut(full, "user=ada host=login01 time=1428767000.5 path=/opt/site/bin/gmx");
    const none = try fx.run(&.{ "runs", "--exec", "missing", log });
    try harness.expectCode(none, 0);
    try harness.expectOut(none, "no run of missing");
    const refused = try fx.run(&.{ "runs", log });
    try harness.expectCode(refused, 2);
    try harness.expectErr(refused, "eb-keep-logs: runs needs --exec");
}

test "pending names what a dry-run still has to build" {
    var fx = try harness.Fixture.init("pending");
    defer fx.deinit();
    const dry = try fx.write("dry.txt",
        \\== Temporary log file in case of crash /tmp/eb-3lh496ml/easybuild-hxmie76g.log
        \\Dry run: printing build status of easyconfigs and dependencies
        \\CFGS=/Volumes/work/easybuild-easyconfigs/easybuild/easyconfigs
        \\ * [x] $CFGS/z/zlib/zlib-1.2.12.eb (module: zlib/1.2.12)
        \\ * [x] $CFGS/m/M4/M4-1.4.19.eb (module: M4/1.4.19)
        \\ * [ ] $CFGS/f/flex/flex-2.6.4.eb (module: flex/2.6.4)
        \\ * [F] $CFGS/b/binutils/binutils-2.39.eb (module: binutils/2.39)
        \\ * [R] $CFGS/g/GCC/GCC-13.2.0.eb (module: GCC/13.2.0)
        \\
    );
    const present = try fx.write("present.txt", " * [x] $CFGS/z/zlib/zlib-1.2.12.eb (module: zlib/1.2.12)\n");
    const missing = try fx.write("missing.txt",
        \\== temporary log file in case of crash /tmp/eb-bjCz9b/easybuild-CSAvhK.log
        \\
        \\2 out of 54 required modules missing:
        \\
        \\* Bazel/0.20.0-GCCcore-8.2.0 (Bazel-0.20.0-GCCcore-8.2.0.eb)
        \\* TensorFlow/1.13.1-foss-2019a-Python-3.7.2 (TensorFlow-1.13.1-foss-2019a-Python-3.7.2.eb)
        \\
    );
    const terse = try fx.write("terse.txt", "x /git/easyconfigs/m/M4/M4-1.4.19.eb\n- /git/easyconfigs/f/flex/flex-2.6.4.eb\n");
    const built = try fx.run(&.{ "pending", dry });
    try harness.expectCode(built, 0);
    try harness.expectOut(built, "build flex/2.6.4\nbuild binutils/2.39\nbuild GCC/13.2.0");
    const done = try fx.run(&.{ "pending", present });
    try harness.expectCode(done, 0);
    try harness.expectOut(done, "nothing to build");
    const absent = try fx.run(&.{ "pending", missing });
    try harness.expectCode(absent, 0);
    try harness.expectOut(absent, "missing Bazel/0.20.0-GCCcore-8.2.0\nmissing TensorFlow/1.13.1-foss-2019a-Python-3.7.2");
    const short = try fx.run(&.{ "pending", terse });
    try harness.expectCode(short, 0);
    try harness.expectOut(short, "build /git/easyconfigs/f/flex/flex-2.6.4.eb");
    const nope = try fx.write("nope.txt", "not a report\n");
    const refused = try fx.run(&.{ "pending", nope });
    try harness.expectCode(refused, 2);
    try harness.expectErr(refused, try fx.fmt("eb-keep-logs: pending: {s} is not a dry-run or missing-modules report", .{nope}));
}

test "the tutorial names the Zig build and links the why how-to" {
    var fx = try harness.Fixture.init("tutorial");
    defer fx.deinit();
    const page = try fx.read(try fx.repoPath("docs/orgmode/tutorials/keep-a-failed-build-log.org"));
    try harness.expectHas(page, "zig build -Drelease=true");
    try harness.expectHas(page, "find-why-a-build-failed.org");
}
