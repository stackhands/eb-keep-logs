def rewrite (b : Nat) : Nat :=
  if b = 9 || b = 10 || b = 13 then b
  else if b < 32 || b = 127 then 65533
  else if b < 128 then 0
  else 65533

theorem a_bad_byte_is_replaced :
    rewrite 255 = 65533 := by
  decide

theorem an_ascii_byte_stays :
    rewrite 97 = 97 := by
  decide

theorem a_control_is_replaced :
    rewrite 1 = 65533 := by
  decide
