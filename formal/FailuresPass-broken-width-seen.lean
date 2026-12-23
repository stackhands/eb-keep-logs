/-
  Broken witness for width_covers_seen.
  MeasureFailures.one in src/why.zig keeps the build just seen.
  This claim drops that build.
  Lean must reject it.
-/

def measureWidth (width seen : Nat) : Nat :=
  Nat.max width seen

theorem width_drops_seen : measureWidth 1 4 = 1 := by
  decide
