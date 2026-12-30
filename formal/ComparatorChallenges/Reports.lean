import ComparatorChallenges.Model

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
