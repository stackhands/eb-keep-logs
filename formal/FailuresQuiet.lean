/-
  Data invariants for FailuresScan.walk in src/why.zig.
-/

import ComparatorChallenges.FailuresQuietModel

theorem other_scan_keeps_warnings (p : Pair) (q : Bool) :
    namesPath (setA p q).b = namesPath p.b :=
  rfl

theorem first_scan_keeps_warnings (p : Pair) (q : Bool) :
    namesPath (setB p q).a = namesPath p.a :=
  rfl

theorem scan_names_by_own_quiet (p : Pair) (q : Bool) :
    namesPath (setA p q).a = namesPath q :=
  rfl
