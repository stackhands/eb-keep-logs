/-
  Data invariants for UnresolvedTrack, UnresolvedScan and emitUnresolved in src/why.zig.
-/

import ComparatorChallenges.FailuresUnresolvedModel

theorem one_row_per_pair :
    small.all (fun h => distinctPairs (pairs h)) = true := by
  decide

theorem no_row_has_a_later_success :
    small.all noLaterSuccess = true := by
  decide

theorem row_is_the_latest_failure :
    small.all latestFailure = true := by
  decide

theorem rows_keep_walk_order :
    small.all (fun h => ascending (rows h)) = true := by
  decide

theorem every_open_failure_is_listed :
    small.all (fun h => rows h == expected h) = true := by
  decide

theorem sample_lists_its_open_failures :
    rows sample = [2, 3, 6, 8] := by
  decide
