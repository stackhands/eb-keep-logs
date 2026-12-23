/-
  Data invariants for FailuresScan.walk in src/why.zig.
  Each scan keeps its own quiet state.
  Setting one scan quiet leaves the other scan's warnings as they were.
-/

def namesPath (quiet : Bool) : Bool :=
  !quiet

structure Pair where
  a : Bool
  b : Bool

def setA (p : Pair) (q : Bool) : Pair :=
  { p with a := q }

def setB (p : Pair) (q : Bool) : Pair :=
  { p with b := q }

theorem other_scan_keeps_warnings (p : Pair) (q : Bool) :
    namesPath (setA p q).b = namesPath p.b :=
  rfl

theorem first_scan_keeps_warnings (p : Pair) (q : Bool) :
    namesPath (setB p q).a = namesPath p.a :=
  rfl

theorem scan_names_by_own_quiet (p : Pair) (q : Bool) :
    namesPath (setA p q).a = namesPath q :=
  rfl
