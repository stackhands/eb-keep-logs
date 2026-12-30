inductive FdRead where
  | entry
  | gone
  | failed
  deriving DecidableEq, Repr

def scanGoesOn (r : FdRead) : Bool :=
  match r with
  | .failed => true
  | .entry => true
  | .gone => true

theorem otherReadErrorStopsScan : scanGoesOn .failed = false := by
  decide
