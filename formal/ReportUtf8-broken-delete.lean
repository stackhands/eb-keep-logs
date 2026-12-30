def rewrite (b : Nat) : Nat :=
  if b = 9 || b = 10 || b = 13 then b
  else if b < 32 then 65533
  else b

theorem a_delete_is_replaced :
    rewrite 127 = 65533 := by
  decide
