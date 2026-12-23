inductive FdRead where
  | entry
  | gone
  | failed
  deriving DecidableEq, Repr

def scanGoesOn (r : FdRead) : Bool :=
  match r with
  | .failed => false
  | .entry => true
  | .gone => false

theorem goneProcessKeepsScan : scanGoesOn .gone = true := by
  decide
