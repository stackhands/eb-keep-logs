inductive Kind where
  | write
  | read
  deriving DecidableEq, Repr

structure Fd where
  kind : Kind
  run : String
  deriving DecidableEq, Repr

def record (acc : List String) (fd : Fd) : List String :=
  match fd.kind with
  | .read => acc
  | .write => acc ++ [fd.run]

def scan (fds : List Fd) : List String :=
  fds.foldl record []

#eval scan [⟨.write, "r"⟩, ⟨.read, "s"⟩, ⟨.write, "r"⟩]

theorem scanRecordsOnce :
    scan [⟨.write, "r"⟩, ⟨.read, "s"⟩, ⟨.write, "r"⟩] = ["r"] := by
  decide
