import ComparatorChallenges.BundleReadModel

theorem report_needs_both :
    report true false = false := by
  decide

theorem both_reads_report :
    report true true = true := by
  decide
