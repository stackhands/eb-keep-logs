/-
  Data invariants for scanWritten in src/main.zig.
-/

def ownerWriteBit : Nat := 128

def openForWriting (mode : Nat) : Bool :=
  decide ((mode / ownerWriteBit) % 2 = 1)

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
  | .write => if acc.elem fd.run then acc else acc ++ [fd.run]

def scan (fds : List Fd) : List String :=
  fds.foldl record []

inductive Live where
  | none
  | name
  deriving DecidableEq

structure Scratch where
  proc : Live
  fd : Live

def liveCount (s : Scratch) : Nat :=
  (if s.proc == .name then 1 else 0) + (if s.fd == .name then 1 else 0)

theorem readOnlyStaysOut :
    openForWriting 0 = false ∧ openForWriting 292 = false := by
  decide

theorem writableIsNoted :
    openForWriting 128 = true ∧ openForWriting 420 = true := by
  decide

theorem scanDropsReadOnly :
    (scan [⟨.write, "r"⟩, ⟨.read, "s"⟩, ⟨.write, "r"⟩]).elem "s" = false := by
  decide

theorem scanRecordsOnce :
    scan [⟨.write, "r"⟩, ⟨.read, "s"⟩, ⟨.write, "r"⟩] = ["r"] := by
  decide

theorem livePair (s : Scratch) : liveCount s ≤ 2 := by
  cases s with
  | mk proc fd =>
    cases proc <;> cases fd <;> simp [liveCount] <;> decide

inductive FdRead where
  | entry
  | gone
  | failed
  deriving DecidableEq, Repr

def scanGoesOn (r : FdRead) : Bool :=
  match r with
  | .failed => false
  | .entry => true
  | .gone => true

theorem goneProcessKeepsScan : scanGoesOn .gone = true := by
  decide

theorem otherReadErrorStopsScan : scanGoesOn .failed = false := by
  decide

def restAfter (r : FdRead) (later : List String) : List String :=
  match r with
  | .failed => []
  | .gone => later
  | .entry => later

theorem goneKeepsLaterRuns :
    restAfter .gone ["r"] = ["r"] := by
  decide

theorem failedDropsLaterRuns :
    restAfter .failed ["r"] = [] := by
  decide
