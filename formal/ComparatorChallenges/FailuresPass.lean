import ComparatorChallenges.FailuresPassModel

theorem width_covers_previous (width seen : Nat) :
    width ≤ measureWidth width seen := by
  sorry

theorem width_covers_seen (width seen : Nat) :
    seen ≤ measureWidth width seen := by
  sorry

theorem failed_grows (failed : Nat) :
    measureFailed failed = failed + 1 := by
  sorry

theorem count_empty : countFailures [] = 0 := by
  sorry

theorem count_failed (rest : List Bool) :
    countFailures (true :: rest) = countFailures rest + 1 := by
  sorry

theorem count_other (rest : List Bool) :
    countFailures (false :: rest) = countFailures rest := by
  sorry
