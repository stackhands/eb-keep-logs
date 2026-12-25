/-
  Data invariants for groupCauses and emitCauses in src/why.zig.
-/

structure Failed where
  step : Nat
  line : Nat
  deriving DecidableEq

structure Cause where
  key : Failed
  count : Nat
  deriving DecidableEq

def addCause (groups : List Cause) (build : Failed) : List Cause :=
  match groups with
  | [] => [⟨build, 1⟩]
  | ⟨key, count⟩ :: rest =>
      if key == build then ⟨key, count + 1⟩ :: rest
      else ⟨key, count⟩ :: addCause rest build

def groupCauses (builds : List Failed) : List Cause :=
  builds.foldl addCause []

def sumCounts : List Cause → Nat
  | [] => 0
  | ⟨_, count⟩ :: rest => count + sumCounts rest

theorem sumCounts_add (groups : List Cause) (build : Failed) :
    sumCounts (addCause groups build) = sumCounts groups + 1 := by
  induction groups with
  | nil => simp [addCause, sumCounts]
  | cons g rest ih =>
      cases g with
      | mk key count =>
          cases h : key == build <;>
            simp [addCause, sumCounts, h, ih, Nat.add_assoc, Nat.add_left_comm, Nat.add_comm]

theorem fold_sum (acc : List Cause) (xs : List Failed) :
    sumCounts (xs.foldl addCause acc) = sumCounts acc + xs.length := by
  induction xs generalizing acc with
  | nil => simp
  | cons x xs ih =>
      simp [List.foldl, List.length_cons, ih, sumCounts_add, Nat.add_left_comm, Nat.add_comm]

theorem counts_sum_any (xs : List Failed) :
    sumCounts (groupCauses xs) = xs.length := by
  simpa [groupCauses, sumCounts] using fold_sum [] xs

def builds : List Failed :=
  [⟨1, 7⟩, ⟨1, 7⟩, ⟨2, 4⟩, ⟨1, 9⟩]

def groups : List Nat :=
  (groupCauses builds).map (·.count)

theorem counts_sum_to_failed :
    groups.foldl (· + ·) 0 = builds.length := by
  decide
