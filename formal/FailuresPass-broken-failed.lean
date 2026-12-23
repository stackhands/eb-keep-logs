/-
  Broken witness for failed_grows.
  MeasureFailures.one in src/why.zig adds one for each failed build.
  This claim leaves the count unchanged.
  Lean must reject it.
-/

def measureFailed (failed : Nat) : Nat :=
  failed + 1

theorem failed_stays : measureFailed 3 = 3 := by
  decide
