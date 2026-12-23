/-
  Broken witness for other_scan_keeps_warnings.
  FailuresScan.walk in src/why.zig keeps the quiet state on that scan.
  This claim shares one quiet state between two scans.
  Lean must reject it.
-/

def namesPath (quiet : Bool) : Bool :=
  !quiet

structure Pair where
  a : Bool
  b : Bool

def setShared (p : Pair) (q : Bool) : Pair :=
  { p with a := q, b := q }

theorem shared_keeps_other :
    namesPath (setShared { a := false, b := false } true).b = namesPath false := by
  decide
