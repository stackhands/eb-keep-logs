/-
  Data invariants for parseRecord in src/loads.zig.
-/

def isRecord (user module path host time : Bool) : Bool :=
  user && module && path && host && time

theorem five_fields_are_a_record :
    isRecord true true true true true = true := by
  decide

theorem a_missing_host_is_not_a_record :
    isRecord true true true false true = false := by
  decide
