/-
  Broken witness for width_covers_previous.
  MeasureFailures.one in src/why.zig keeps the longer column.
  This claim drops the width already measured.
  Lean must reject it.
-/

def measureWidth (width seen : Nat) : Nat :=
  Nat.max width seen

theorem width_drops_previous : measureWidth 5 1 = 1 := by
  decide
