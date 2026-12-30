def report (_readA : Bool) (_readB : Bool) : Bool :=
  false

theorem both_reads_report :
    report true true = true := by
  decide
