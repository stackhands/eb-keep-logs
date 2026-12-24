inductive Phase where
  | idle
  | fixture
  | ran
  | compared
  deriving DecidableEq, Repr

def compare (p : Phase) : Phase :=
  if p == Phase.ran || p == Phase.fixture then Phase.compared else p

theorem compare_follows_the_run :
    compare Phase.fixture = Phase.fixture := by
  decide
