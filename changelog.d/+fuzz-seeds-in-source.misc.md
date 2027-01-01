Eight seeds from `src/fuzz_corpus/` are byte literals and strings in `src/fuzz_corpus.zig`.
Seven contain binary bytes, and `empty.bin` moves because its name ends in `.bin`.
The other 27 seeds stay as plain-text files in `src/fuzz_corpus/`.
`zig build test`, `zig build unit`, `zig build cli`, `zig build crash-safety`, `zig build fuzz-tests` and `zig build fuzz` run the corpus check before their tests.
Each run that `zig build test` starts waits for that check, including the command-line tests and the shell suites.
The check refuses a binary file, a name ending in `.bin` or `.gz` in any letter case, a directory, or a symlink in `src/fuzz_corpus/`.
`zig build fuzz-corpus-check` runs that check on its own.
`zig build comparator` also checks `formal/ReportUtf8.lean`, `formal/CauseKey.lean`, `formal/BundleRead.lean`, `formal/LoadsRecord.lean` and `formal/FuzzSeeds.lean`.
