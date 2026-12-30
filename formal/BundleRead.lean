/-
  Data invariants for cmdTestCompare in src/test_bundle.zig.
  A difference is reported after both bundles have been read.
-/

import ComparatorChallenges.BundleReadModel

theorem report_needs_both :
    report true false = false := by
  decide

theorem both_reads_report :
    report true true = true := by
  decide
