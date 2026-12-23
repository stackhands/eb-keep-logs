inductive FdRead where
  | entry
  | gone
  | failed
  deriving DecidableEq, Repr

def restAfter (r : FdRead) (later : List String) : List String :=
  match r with
  | .failed => []
  | .gone => []
  | .entry => later

theorem goneKeepsLaterRuns :
    restAfter .gone ["r"] = ["r"] := by
  decide
