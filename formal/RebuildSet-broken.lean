inductive Phase where
  | args
  | written
  | read
  deriving DecidableEq, Repr

def readSet (p : Phase) : Phase :=
  if p == Phase.written || p == Phase.args then Phase.read else p

theorem read_follows_the_write :
    readSet Phase.args = Phase.args := by
  decide
