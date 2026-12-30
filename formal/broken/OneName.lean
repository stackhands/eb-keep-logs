inductive Live where
  | none
  | name
  deriving DecidableEq

structure Scratch where
  proc : Live
  fd : Live
  kept : Live

def liveCount (s : Scratch) : Nat :=
  (if s.proc == .name then 1 else 0) +
    (if s.fd == .name then 1 else 0) +
    (if s.kept == .name then 1 else 0)

#eval liveCount { proc := .name, fd := .name, kept := .name }

theorem livePair (s : Scratch) : liveCount s ≤ 2 := by
  cases s with
  | mk proc fd kept =>
    cases proc <;> cases fd <;> cases kept <;> simp [liveCount] <;> decide
