def measureFailed (failed : Nat) : Nat :=
  failed + 1

theorem failed_stays : measureFailed 3 = 3 := by
  decide
