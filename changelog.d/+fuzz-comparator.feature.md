`zig build fuzz` runs the fuzz tests of the eb-keep-logs parsers in safe optimization.
`-Dfuzz-limit` sets the bound from 1 to 1000000 and defaults to 1000.
`zig build comparator` checks the new Lean 4 theorems against `formal/ComparatorChallenges/`.
`runs --json` and `lifecycle --json` replace DEL, C1 controls, line separators and bidi overrides with U+FFFD.
`parsePolicy` refuses a NUL byte in a comment after a value.
A keep glob's `*` matches a module name that itself contains `*`.
`test-compare` keeps two module lists apart when a module name or path holds `=`, a line break or NUL.
