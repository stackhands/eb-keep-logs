inductive Kind where
  | write
  | read
  deriving DecidableEq, Repr

structure Fd where
  kind : Kind
  run : String
  deriving DecidableEq, Repr

def record (acc : List String) (fd : Fd) : List String :=
  if acc.elem fd.run then acc else acc ++ [fd.run]

def scan (fds : List Fd) : List String :=
  fds.foldl record []

theorem scanDropsReadOnly :
    (scan [⟨.write, "r"⟩, ⟨.read, "s"⟩, ⟨.write, "r"⟩]).elem "s" = false := by
  decide
