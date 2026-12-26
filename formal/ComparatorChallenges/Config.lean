import ComparatorChallenges.Model

theorem policy_order_holds (p : Policy) :
    policyOk p = true → p.warn ≤ p.remove := by
  sorry

theorem policy_refuses_nul_comment (c : CommentAt) :
    commentOk c true = false := by
  sorry

theorem posix_offset_is_std_or_dst (std dst : Int) (s : Season) :
    posixOffset std dst s = std ∨ posixOffset std dst s = dst := by
  sorry

theorem metrics_render_round_trips (m : Metrics) :
    parseMetrics (renderMetrics m) = some m := by
  sorry
