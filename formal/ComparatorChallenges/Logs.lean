import ComparatorChallenges.Model

theorem gzip_member_needs_header (x y z : GzByte) :
    gzipHeader [x, y, z] = true → x = .magic1 ∧ y = .magic2 ∧ z = .deflate := by
  cases x <;> cases y <;> cases z <;> decide

theorem date_bound_since_before_until (day : Nat) :
    dateBound day false ≤ dateBound day true := by
  simp [dateBound]
