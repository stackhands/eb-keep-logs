def report (readA : Bool) (readB : Bool) : Bool :=
  readA || readB

theorem report_needs_both :
    report true false = false := by
  decide
