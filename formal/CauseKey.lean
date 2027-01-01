/-
  Data invariants for visible, dropSessionHead, dropTook, dropReportAt, clip, causeLine and groupCauses in src/why.zig.
-/

import ComparatorChallenges.CauseKeyModel

set_option maxRecDepth 20000

theorem same_failure_is_one_key :
    causeLine early = want ∧ causeLine later = want ∧ causeLine outer = want := by
  decide

theorem colour_does_not_change_the_key :
    causeLine (red ++ early ++ reset) = want ∧
      causeLine (boldRed ++ later ++ reset) = want ∧
      causeLine (red ++ failedTook ++ reset) = failedWant ∧
      causeLine (boldRed ++ failedTook ++ reset) = failedWant := by
  decide

theorem inner_took_stays :
    causeLine (decode "note (took 9 secs) (at home in the log)") =
      decode "note (took 9 secs) (at home in the log)" := by
  decide

theorem trailing_took_is_not_the_key :
    causeLine (decode "== FAILED: Installation ended unsuccessfully: Checksum verification failed in fetch step (took 9 secs)") =
      decode "== FAILED: Installation ended unsuccessfully: Checksum verification failed in fetch step" ∧
    causeLine (decode "Missing dependencies: libgreet/1.0 (no easyconfig file or existing module found) (took 12 secs)") =
      decode "Missing dependencies: libgreet/1.0 (no easyconfig file or existing module found)" ∧
    causeLine (decode "note (at home in the log)") = decode "note (at home in the log)" ∧
    causeLine (decode "src/hello.c:12: error: expected ';' before '}' token") =
      decode "src/hello.c:12: error: expected ';' before '}' token" := by
  decide

theorem find_last_keeps_the_last_match :
    findLast (decode "ababa") (decode "a") = some 4 := by
  decide

theorem last_duration_is_the_one_counted :
    tookSeconds (decode "(took 9 secs) then (took 7 secs)") = some 7 := by
  decide

theorem earlier_took_stays_in_the_key :
    causeLine (decode "note (took 1 sec) inside the failure (took 9 secs)") =
      decode "note (took 1 sec) inside the failure" := by
  decide

theorem earlier_at_does_not_hide_the_report_site :
    causeLine (decode "note (at home in the log) (at easybuild/framework/easyblock.py:1 in run_step)") =
      decode "note (at home in the log)" := by
  decide

theorem adjacent_marker_stays_in_the_key :
    causeLine (decode "note (took 1 sec) (took 9 secs)") =
      decode "note (took 1 sec)" ∧
    causeLine (decode "note (took 1 sec) (took 2 secs) (took 9 secs)") =
      decode "note (took 1 sec) (took 2 secs)" ∧
    causeLine (decode "note (at easybuild/framework/easyblock.py:1 in run_step) (at easybuild/framework/easyblock.py:2 in run_all_steps)") =
      decode "note (at easybuild/framework/easyblock.py:1 in run_step)" ∧
    causeLine (decode "note (took 1 sec) (at easybuild/framework/easyblock.py:1 in run_step) (took 9 secs)") =
      decode "note (took 1 sec)" ∧
    causeLine (decode "msg (at a.py:1 in f) (took 9 secs) (at b.py:2 in g)") =
      decode "msg (at a.py:1 in f)" := by
  decide

theorem long_lines_share_the_clipped_key :
    causeLine near = causeLine far ∧ (causeLine near).length = lineLimit := by
  decide

theorem equal_counts_follow_step_then_line :
    groupCauses sample = expected := by
  decide
