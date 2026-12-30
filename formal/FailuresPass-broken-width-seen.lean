def measureWidth (width seen : Nat) : Nat :=
  Nat.max width seen

theorem width_drops_seen : measureWidth 1 4 = 1 := by
  decide
