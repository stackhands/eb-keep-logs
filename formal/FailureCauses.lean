/-
  Data invariants for groupCauses and emitCauses in src/why.zig.
-/

import ComparatorChallenges.FailureCausesModel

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

theorem counts_sum_to_failed :
    groups.foldl (· + ·) 0 = builds.length := by
  decide
