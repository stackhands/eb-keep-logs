structure Name where
  raw : Nat
  deriving DecidableEq

def printed (n : Name) : Nat :=
  if n.raw < 128 then n.raw else 0xFFFD

def distinctRaw (a b : Name) : Bool :=
  printed a != printed b

theorem twins_stay_two_records : distinctRaw ⟨254⟩ ⟨255⟩ = true := by
  decide
