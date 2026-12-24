inductive Phase where
  | args
  | written
  | read
  deriving DecidableEq, Repr

def readSet (p : Phase) : Phase :=
  p

theorem a_written_set_is_read :
    readSet Phase.written = Phase.read := by
  decide
