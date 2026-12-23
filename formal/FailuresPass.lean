/-
  Data invariants for MeasureFailures.one in src/why.zig.
  The measured width is the longest column seen so far.
  The failed count grows by one for each failed build.
-/

def measureWidth (width seen : Nat) : Nat :=
  Nat.max width seen

def measureFailed (failed : Nat) : Nat :=
  failed + 1

theorem width_covers_previous (width seen : Nat) :
    width ≤ measureWidth width seen :=
  Nat.le_max_left width seen

theorem width_covers_seen (width seen : Nat) :
    seen ≤ measureWidth width seen :=
  Nat.le_max_right width seen

theorem failed_grows (failed : Nat) :
    measureFailed failed = failed + 1 :=
  rfl

def countFailures : List Bool → Nat
  | [] => 0
  | true :: rest => countFailures rest + 1
  | false :: rest => countFailures rest

theorem count_empty : countFailures [] = 0 :=
  rfl

theorem count_failed (rest : List Bool) :
    countFailures (true :: rest) = countFailures rest + 1 :=
  rfl

theorem count_other (rest : List Bool) :
    countFailures (false :: rest) = countFailures rest :=
  rfl
