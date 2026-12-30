/-
  Data invariants for run in tests/cli/eb_stack_double.zig.
  runEbStackRebuildSet in src/lifecycle.zig reads rebuild-set.json only after run has written it.
-/

inductive Phase where
  | args
  | written
  | read
  deriving DecidableEq, Repr

def readSet (p : Phase) : Phase :=
  if p == Phase.written then Phase.read else p

theorem read_follows_the_write :
    readSet Phase.args = Phase.args := by
  decide

theorem a_written_set_is_read :
    readSet Phase.written = Phase.read := by
  decide
