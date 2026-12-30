import ComparatorChallenges.Model

theorem record_needs_every_field (a b c d e : Tok) :
    recordOk [a, b, c, d, e] = true →
    (scanRecord [a, b, c, d, e] {}).host = true ∧ (scanRecord [a, b, c, d, e] {}).time = true := by
  intro h
  simp only [recordOk, Bool.and_eq_true, Bool.not_eq_true'] at h
  exact ⟨h.1.2, h.2⟩

theorem record_first_empty_refuses (a b c d : Tok) :
    recordOk (.emptyUser :: [a, b, c, d]) = false := by
  simp [recordOk, scanRecord]

theorem scalar_of_string_is_raw (n : Nat) :
    readScalar (.str n) = readString (.str n) ∧ readString (.int n) = none := by
  exact ⟨rfl, rfl⟩

theorem under_prefix_keeps_boundary (s : Seg) :
    underPrefix s = true → s ≠ .beside := by
  cases s <;> decide
