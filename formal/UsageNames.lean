/-
  Data invariants for inventory in src/usage.zig.
-/

structure Name where
  raw : Nat
  deriving DecidableEq

def distinctRaw (a b : Name) : Bool :=
  a.raw != b.raw

theorem twins_stay_two_records : distinctRaw ⟨254⟩ ⟨255⟩ = true := by
  decide
