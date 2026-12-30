/-
  Data invariants for emit in src/utf8_text.zig.
  With one_line false, TAB, LF and CR stay.
  Other controls below 32, and DEL, are replaced by U+FFFD.
-/

import ComparatorChallenges.ReportUtf8Model

theorem a_bad_byte_is_replaced :
    rewrite 255 = 65533 := by
  decide

theorem an_ascii_byte_stays :
    rewrite 97 = 97 := by
  decide

theorem a_control_is_replaced :
    rewrite 1 = 65533 := by
  decide

theorem a_delete_is_replaced :
    rewrite 127 = 65533 := by
  decide
