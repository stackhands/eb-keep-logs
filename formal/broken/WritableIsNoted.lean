def openForWriting (_mode : Nat) : Bool :=
  false

#eval openForWriting 128

theorem writableIsNoted :
    openForWriting 128 = true ∧ openForWriting 420 = true := by
  decide
