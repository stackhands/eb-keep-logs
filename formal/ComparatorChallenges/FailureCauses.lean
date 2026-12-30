import ComparatorChallenges.FailureCausesModel

theorem sumCounts_add (groups : List Cause) (build : Failed) :
    sumCounts (addCause groups build) = sumCounts groups + 1 := by
  sorry

theorem fold_sum (acc : List Cause) (xs : List Failed) :
    sumCounts (xs.foldl addCause acc) = sumCounts acc + xs.length := by
  sorry

theorem counts_sum_any (xs : List Failed) :
    sumCounts (groupCauses xs) = xs.length := by
  sorry

theorem counts_sum_to_failed :
    groups.foldl (· + ·) 0 = builds.length := by
  sorry
