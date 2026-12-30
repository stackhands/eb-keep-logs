/-
  Data invariants for MeasureFailures.one in src/why.zig.
-/

def measureWidth (width seen : Nat) : Nat :=
  Nat.max width seen

def measureFailed (failed : Nat) : Nat :=
  failed + 1

def countFailures : List Bool → Nat
  | [] => 0
  | true :: rest => countFailures rest + 1
  | false :: rest => countFailures rest
