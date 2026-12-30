/-
  Data invariants for FailuresScan.walk in src/why.zig.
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
