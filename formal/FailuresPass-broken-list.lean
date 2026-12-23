/-
  Broken witness for count_failed.
  MeasureFailures.one in src/why.zig counts a failed build.
  This claim counts that build as zero.
  Lean must reject it.
-/

def countFailures : List Bool → Nat
  | [] => 0
  | true :: rest => countFailures rest + 1
  | false :: rest => countFailures rest

theorem count_drops_failed : countFailures [true] = 0 := by
  decide
