def openForWriting (_mode : Nat) : Bool :=
  true

#eval openForWriting 0

theorem readOnlyStaysOut :
    openForWriting 0 = false ∧ openForWriting 292 = false := by
  decide
