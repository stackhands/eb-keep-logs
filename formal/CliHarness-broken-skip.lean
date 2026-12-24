inductive Phase where
  | idle
  | fixture
  | ran
  | compared
  deriving DecidableEq, Repr

def compare (p : Phase) : Phase :=
  p

theorem a_run_is_compared :
    compare Phase.ran = Phase.compared := by
  decide
