inductive Call where
  | statx
  | listDir

def listCount : List Call → Nat
  | [] => 0
  | .listDir :: rest => listCount rest + 1
  | .statx :: rest => listCount rest

def scanCalls : Nat → List Call
  | 0 => []
  | n + 1 => scanCalls n

#eval listCount (scanCalls 1)

theorem listing_calls_at_least (files : Nat) :
    listCount (scanCalls files) = files * 2 := by
  induction files with
  | zero => rfl
  | succ n ih =>
    calc
      listCount (scanCalls (n + 1)) = listCount (scanCalls n) + 2 := by rfl
      _ = n * 2 + 2 := by rw [ih]
      _ = (n + 1) * 2 := by rw [Nat.succ_mul]
