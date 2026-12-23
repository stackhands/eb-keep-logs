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
