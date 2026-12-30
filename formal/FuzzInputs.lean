/-
  Data invariants for the fuzz step and the parsers it checks.
  fuzzMode, fuzzLimit and replay model the fuzz step in build.zig.
  gate and leaves model staysInside in src/fuzz_scratch.zig.
  recordOk models parseRecord in src/loads.zig.
  readString and readScalar model readString and readScalar in src/json_walk.zig.
  underPrefix models underPrefix in src/used.zig.
  policyOk and commentOk model parsePolicy in src/lifecycle.zig.
  posixOffset models posixOffset in src/localtime.zig.
  report models utf8 and appendUtf8 in src/utf8_text.zig.
  runsJson models formatJson in src/runs.zig.
  lifecycleJson models formatJson in src/lifecycle.zig.
  moduleLine models modulesKey in src/test_bundle.zig.
  renderMetrics and parseMetrics model render and parse in src/metrics.zig.
  gzipHeader models gunzip in src/why.zig.
  dateBound models parseDateBound in src/why.zig.
-/

import ComparatorChallenges.Model

theorem fuzz_step_is_safe : fuzzMode = .safe := by
  decide

theorem fuzz_step_is_bounded : 0 < fuzzLimit ∧ fuzzLimit ≤ 1000000 := by
  decide

theorem corpus_then_empty_replayed : replay [1, 2] = [1, 2, 0] ∧ replay [] = [0] := by
  decide

theorem scratch_gate_stays_inside (nul absolute : Bool) (x y z : Part) :
    gate ⟨nul, absolute, [x, y, z]⟩ = true → leaves ⟨nul, absolute, [x, y, z]⟩ = false := by
  cases nul <;> cases absolute <;> cases x <;> cases y <;> cases z <;> decide

theorem scratch_gate_refuses_link (x y z : Part) :
    hasLink [x, y, z] = true → gate ⟨false, false, [x, y, z]⟩ = false := by
  cases x <;> cases y <;> cases z <;> decide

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

theorem utf8_rewrite_is_idempotent (l : Bool) (x y z : Byte) :
    report l (report l [x, y, z]) = report l [x, y, z] := by
  have idem : ∀ b, reportByte l (reportByte l b) = reportByte l b := by
    intro b
    cases l <;> cases b <;> rfl
  simp [report, idem]

theorem one_line_drops_breaks (x y z : Byte) :
    (report true [x, y, z]).contains .newline = false := by
  cases x <;> cases y <;> cases z <;> decide

theorem runs_json_drops_controls (x y z : Byte) :
    (runsJson [x, y, z]).contains .del = false ∧
    (runsJson [x, y, z]).contains .c1 = false ∧
    (runsJson [x, y, z]).contains .bidi = false := by
  cases x <;> cases y <;> cases z <;> decide

theorem lifecycle_json_drops_controls (x y z : Byte) :
    (lifecycleJson [x, y, z]).contains .del = false ∧
    (lifecycleJson [x, y, z]).contains .c1 = false ∧
    (lifecycleJson [x, y, z]).contains .bidi = false := by
  cases x <;> cases y <;> cases z <;> decide

theorem bundle_key_separates_fields (a b c d : KeyByte) :
    unescapedEqs (moduleLine [a, b] [c, d]) = 1 := by
  cases a <;> cases b <;> cases c <;> cases d <;> decide

theorem metrics_render_round_trips (m : Metrics) :
    parseMetrics (renderMetrics m) = some m := by
  rfl

theorem gzip_member_needs_header (x y z : GzByte) :
    gzipHeader [x, y, z] = true → x = .magic1 ∧ y = .magic2 ∧ z = .deflate := by
  cases x <;> cases y <;> cases z <;> decide

theorem date_bound_since_before_until (day : Nat) :
    dateBound day false ≤ dateBound day true := by
  simp [dateBound]
