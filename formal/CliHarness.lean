/-
  Data invariants for Fixture.runWith in tests/cli/harness.zig.
-/

inductive Phase where
  | idle
  | fixture
  | ran
  | compared
  deriving DecidableEq, Repr

def compare (p : Phase) : Phase :=
  if p == Phase.ran then Phase.compared else p

theorem compare_follows_the_run :
    compare Phase.fixture = Phase.fixture := by
  decide

theorem a_run_is_compared :
    compare Phase.ran = Phase.compared := by
  decide
