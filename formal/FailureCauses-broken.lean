structure Failed where
  step : Nat
  line : Nat
  deriving DecidableEq

def builds : List Failed :=
  [⟨1, 7⟩, ⟨1, 7⟩, ⟨2, 4⟩, ⟨1, 9⟩]

def countKey (key : Failed) (xs : List Failed) : Nat :=
  (xs.filter (· == key)).length

def groups : List Nat :=
  [countKey ⟨1, 7⟩ builds, countKey ⟨2, 4⟩ builds]

theorem counts_sum_to_failed :
    groups.foldl (· + ·) 0 = builds.length := by
  decide
