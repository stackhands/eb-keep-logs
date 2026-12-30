import ComparatorChallenges.Model

theorem policy_order_holds (p : Policy) :
    policyOk p = true → p.warn ≤ p.remove := by
  intro h
  simp [policyOk] at h
  exact Nat.le_trans h.1 h.2

theorem policy_refuses_nul_comment (c : CommentAt) :
    commentOk c true = false := by
  cases c <;> decide

theorem posix_offset_is_std_or_dst (std dst : Int) (s : Season) :
    posixOffset std dst s = std ∨ posixOffset std dst s = dst := by
  cases s <;> simp [posixOffset]

theorem metrics_render_round_trips (m : Metrics) :
    parseMetrics (renderMetrics m) = some m := by
  rfl
