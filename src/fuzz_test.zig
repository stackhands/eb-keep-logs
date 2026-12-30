//! Root of the eb-keep-logs fuzz tests.
//! zig build test replays the committed corpus.
//! zig build fuzz runs these tests in safe optimization under a bounded --fuzz limit.
test {
    _ = @import("fuzz_scratch.zig");
    _ = @import("fuzz_records_test.zig");
    _ = @import("fuzz_logs_test.zig");
    _ = @import("fuzz_config_test.zig");
    _ = @import("fuzz_unresolved_test.zig");
    _ = @import("fuzz_corpus_test.zig");
    _ = @import("main.zig");
}
