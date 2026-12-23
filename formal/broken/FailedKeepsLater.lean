inductive FdRead where
  | entry
  | gone
  | failed
  deriving DecidableEq, Repr

def restAfter (r : FdRead) (later : List String) : List String :=
  match r with
  | .failed => later
  | .gone => later
  | .entry => later

theorem failedDropsLaterRuns :
    restAfter .failed ["r"] = [] := by
  decide
