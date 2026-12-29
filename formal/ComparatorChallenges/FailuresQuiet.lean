import ComparatorChallenges.FailuresQuietModel

theorem other_scan_keeps_warnings (p : Pair) (q : Bool) :
    namesPath (setA p q).b = namesPath p.b := by
  sorry

theorem first_scan_keeps_warnings (p : Pair) (q : Bool) :
    namesPath (setB p q).a = namesPath p.a := by
  sorry

theorem scan_names_by_own_quiet (p : Pair) (q : Bool) :
    namesPath (setA p q).a = namesPath q := by
  sorry
