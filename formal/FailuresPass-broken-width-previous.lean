def measureWidth (width seen : Nat) : Nat :=
  Nat.max width seen

theorem width_drops_previous : measureWidth 5 1 = 1 := by
  decide
