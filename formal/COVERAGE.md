# Formal coverage

`formal/FailuresPass.lean` covers `MeasureFailures.one`.
That function is in `src/why.zig`.
The measured width covers the width already taken.
The build just seen fits in that width.
The same Lean 4 file covers the failed count.
That count grows by one for each failed build.
`formal/FailuresPass.tla` covers `FailuresScan.walk` in `src/why.zig`.
The same model covers `emitFailures` in `src/why.zig`.
`OneBuildHeld` allows at most one failed build in hand.
`SameCount` asks the print pass to report the measured count.
`MeasureBeforePrint` asks measuring to finish before printing.
`formal/FailuresPass-broken.cfg` keeps the build already in hand.
The model checker on that config must reject `OneBuildHeld`.
`formal/FailuresPass-broken-count.cfg` drops one printed row.
The model checker on that config must reject `SameCount`.
`formal/FailuresPass-broken-order.cfg` prints before measuring ends.
The model checker on that config must reject `MeasureBeforePrint`.
`formal/FailuresPass-broken-width-previous.lean` drops the old width.
`formal/FailuresPass-broken-width-seen.lean` drops the build just seen.
The broken failed-count file leaves that count unchanged.
`formal/FailuresPass-broken-list.lean` counts a failed build as zero.
Lean must reject each of those four files.
`formal/FailuresQuiet.lean` covers quiet state in `FailuresScan.walk`.
Setting one scan quiet leaves the other scan's warnings as they were.
`formal/FailuresQuiet-broken.lean` shares one quiet state.
Both scans share that state.
Lean must reject that file.
`formal/FailuresQuiet.tla` covers two `FailuresScan.walk` calls.
`OwnQuiet` asks each scan to name a path by its own quiet state.
`formal/FailuresQuiet-broken.cfg` shares one quiet state across scans.
The model checker on that config must reject `OwnQuiet`.
Each broken model-checker run stops at state 2.

`formal/FailureCauses.lean` covers `groupCauses` and `emitCauses` in `src/why.zig`.
The sum of the group counts equals the number of failed builds.
`counts_sum_any` is that equality for an arbitrary list of failed builds.
`formal/FailureCauses-broken.lean` drops one group.
Lean must reject that file.
`counts_sum_to_failed` in that file is the good theorem, word for word.
`formal/FailureCauses-broken-sum.lean` leaves a group count unchanged.
Lean must reject that file.
`sumCounts_add`, `fold_sum` and `counts_sum_any` in that file keep the good statements, word for word.
`formal/FailureCauses.tla` covers `groupCauses` and `emitCauses`.
`Builds` is the number of failed builds.
`GroupingWritesNothing` says the grouping writes nothing.
`CountsMatch` says a finished grouping has counted every failed build.
`formal/FailureCauses-broken.cfg` writes during the grouping.
The Temporal Logic of Actions check on that config must reject `GroupingWritesNothing`.
The good model has 6 generated states, 5 distinct states, and a depth of 5.
The broken model stops at state 2.
That state has `written = TRUE`.
The depth of that search is 2.
`formal/FailureCauses-broken-counts.cfg` sets `SkipCount` to true.
The Temporal Logic of Actions check on that config must reject `CountsMatch`.
That check stops at state 5.
That state has `pc = "done"`, `grouped = 0` and `seen = 3`.
The depth of that search is 5.
`TypeOK` says the phase stays `group` or `done`, both counts stay inside `Builds`, and `written` stays Boolean.
`formal/FailureCauses-broken-type.cfg` finishes the grouping in a phase outside that set.
The Temporal Logic of Actions check on that config must reject `TypeOK`.
That check stops at state 5.
That state has `pc = "bogus"`.
The depth of that search is 5.

`formal/CauseKey.lean` covers `visible`, `dropSessionHead`, `dropTook`, `dropReportAt`, `clip`, `causeLine` and `groupCauses` in `src/why.zig`.
`ANSI` colour is left off before the session head, the duration and the report site.
A ` (took DURATION)` stays when more of the line follows its closing parenthesis.
Only the trailing ` (took ` duration is stripped, leaving any earlier ` (took ` in the cause key.
An earlier ` (took ` or report site that sits against a trailing marker of the same kind also remains intact.
`adjacent_marker_stays_in_the_key` keeps that earlier marker.
The last ` (at ` is the report site that can be left off.
The cause key is the full error line after those drops, clipped at 400 bytes.
Equal counts are ordered by step, then by the error line, and a missing value sorts before text.
`formal/CauseKey-broken-colour.lean` leaves the colour bytes in place.
Lean must reject that file.
`colour_does_not_change_the_key` in that file is the good theorem, word for word.
`formal/CauseKey-broken-took.lean` drops a ` (took DURATION)` that is not at the end.
Lean must reject that file.
`inner_took_stays` in that file is the good theorem, word for word.
`formal/CauseKey-broken-clip.lean` clips the line before those drops.
Lean must reject that file.
`long_lines_share_the_clipped_key` in that file is the good theorem, word for word.
`formal/CauseKey-broken-order.lean` sorts a missing value after text.
Lean must reject that file.
`equal_counts_follow_step_then_line` in that file is the good theorem, word for word.
`formal/CauseKey-broken-adjacent.lean` applies `dropTook` and `dropReportAt` twice.
Lean must reject that file.
`adjacent_marker_stays_in_the_key` in that file is the good theorem, word for word.
`formal/CauseKey-broken-find.lean` makes `findLast` return the first match and leaves every duration in the line.
Lean must reject that file.
`same_failure_is_one_key` and `trailing_took_is_not_the_key` in that file are the good theorems, word for word.
`find_last_keeps_the_last_match` and `last_duration_is_the_one_counted` in that file are the good theorems, word for word.
`earlier_took_stays_in_the_key` and `earlier_at_does_not_hide_the_report_site` in that file are the good theorems, word for word.
`formal/CauseKey.tla` covers `visible`, `dropSessionHead`, `dropTook`, `dropReportAt` and `clip` in `causeLine`.
`ColourBeforeDrops` says the colour is gone before the drops.
`InnerTookStays` says a duration followed by more of the line stays.
`ClipAfterDrops` says the clip is the last step.
`SessionHeadLeftOff` says the session-log time and logger location are left off before the drops and before the clip.
`TrailingDurationLeftOff` says a finished cause key has left off a trailing duration.
`ReportSiteLeftOff` says the trailing report site is left off before the clip.
The Temporal Logic of Actions check on `formal/CauseKey.cfg` has 6 generated states, 5 distinct states, and a depth of 5.
The fingerprint estimate is `2.7E-19`.
`TypeOK` says the phase stays raw, head, drops, clip or done, and each flag stays Boolean.
`formal/CauseKey-broken-type.cfg` leaves the raw line in a phase outside that set.
The Temporal Logic of Actions check on that config must reject `TypeOK`.
That check stops at state 2.
That state has `pc = "bogus"`.
The depth of that search is 2.
`formal/CauseKey-broken-colour.cfg` leaves the colour in place.
The Temporal Logic of Actions check on that config must reject `ColourBeforeDrops`.
That check stops at state 3.
That state has `pc = "drops"` and `colour = TRUE`.
The depth of that search is 3.
`formal/CauseKey-broken-took.cfg` drops the inner duration.
The Temporal Logic of Actions check on that config must reject `InnerTookStays`.
That check stops at state 4.
That state has `pc = "clip"` and `innerTook = FALSE`.
The depth of that search is 4.
`formal/CauseKey-broken-clip.cfg` clips before the drops.
The Temporal Logic of Actions check on that config must reject `ClipAfterDrops`.
That check stops at state 2.
That state has `clipped = TRUE`.
The depth of that search is 2.
`formal/CauseKey-broken-head.cfg` keeps the session-log time and logger location.
The Temporal Logic of Actions check on that config must reject `SessionHeadLeftOff`.
That check stops at state 3.
That state has `pc = "drops"` and `location = TRUE`.
The depth of that search is 3.
`formal/CauseKey-broken-duration.cfg` keeps a trailing duration.
The Temporal Logic of Actions check on that config must reject `TrailingDurationLeftOff`.
That check stops at state 5.
That state has `pc = "done"` and `trailingTook = TRUE`.
The depth of that search is 5.
`formal/CauseKey-broken-report.cfg` keeps the trailing report site.
The Temporal Logic of Actions check on that config must reject `ReportSiteLeftOff`.
That check stops at state 4.
That state has `pc = "clip"` and `report = TRUE`.
The depth of that search is 4.
`formal/CauseAdjacent.tla` covers the trailing `dropReportAt` and `dropTook` calls of `causeLine` in `src/why.zig`.
Each line in that check is up to three markers, and a marker is text, a duration or a report site.
`causeLine` leaves off one trailing report site, then one trailing duration, then a report site only when the first report-site drop left the line unchanged.
`AdjacentMarkerStays` says an earlier marker of the same kind that sits against a trailing marker stays in the cause key.
`MixedPairLeftOff` says a trailing duration and a trailing report site in either order both leave the cause key.
`TrailingMarkerLeftOff` says a trailing duration or report site leaves the cause key, and a line that ends in text stays whole.
The Temporal Logic of Actions check on `formal/CauseAdjacent.cfg` has 120 generated states, 80 distinct states, and a depth of 2.
The fingerprint estimate is `1.7E-16`.
`TypeOK` says the phase stays raw or done, and the line and the cause key stay marker sequences.
`formal/CauseAdjacent-broken-type.cfg` finishes a line in a phase outside that set.
The Temporal Logic of Actions check on that config must reject `TypeOK`.
That check stops at state 2.
That state has `pc = "bogus"`.
The depth of that search is 2.
`formal/CauseAdjacent-broken.cfg` applies `dropTook` and `dropReportAt` twice.
The Temporal Logic of Actions check on that config must reject `AdjacentMarkerStays`.
That check stops at state 2.
That state has `pc = "done"`, `line = <<"took", "took">>` and `key = <<>>`.
The depth of that search is 2.
`formal/CauseAdjacent-broken-mixed.cfg` applies `dropTook` and `dropReportAt` twice.
The Temporal Logic of Actions check on that config must reject `MixedPairLeftOff`.
That check stops at state 2.
That state has `pc = "done"`, `line = <<"took", "took", "report">>` and `key = <<>>`.
The depth of that search is 2.
`formal/CauseAdjacent-broken-trailing.cfg` keeps a trailing marker.
The Temporal Logic of Actions check on that config must reject `TrailingMarkerLeftOff`.
That check stops at state 2.
That state has `pc = "done"`, `line = <<"took">>` and `key = <<"took">>`.
The depth of that search is 2.
`formal/CauseOrder.tla` covers `causeLess` and `groupCauses` in `src/why.zig`.
`MissingSortsFirst` says a missing step sorts before text when the counts are equal.
`MissingSortsFirst` requires `first` to be `missing` and the first step of `ranked` to be the missing step.
`EqualCountsOrdered` says equal counts are ordered by step, then by the error line, and a missing value sorts before text.
The Temporal Logic of Actions check on `formal/CauseOrder.cfg` has 3 generated states, 2 distinct states, and a depth of 2.
The fingerprint estimate is `1.1E-19`.
`TypeOK` says the phase stays group or done.
The label stays unsorted, missing or build.
Each rank is a pair from 0 through 2.
`formal/CauseOrder-broken-type.cfg` finishes the ordering in a phase outside that set.
The Temporal Logic of Actions check on that config must reject `TypeOK`.
That check stops at state 2.
That state has `pc = "bogus"`.
The depth of that search is 2.
`formal/CauseOrder-broken.cfg` sorts the missing step after text.
The Temporal Logic of Actions check on that config must reject `MissingSortsFirst`.
That check stops at state 2.
That state has `pc = "done"` and `first = "build"`.
The depth of that search is 2.
`formal/CauseOrder-broken-step.cfg` orders equal counts by the error line before the step.
The Temporal Logic of Actions check on that config must reject `EqualCountsOrdered`.
That check stops at state 2.
That state has `pc = "done"` and `ranked = <<<<1, 0>>, <<2, 1>>, <<0, 2>>, <<1, 2>>>>`.
The depth of that search is 2.

`formal/OpenLogs.lean` checks `scanWritten` in `src/main.zig`.
A descriptor mode is open for writing only when bit 128 is set.
A read-only descriptor stays out of the recorded runs.
Two writable descriptors of one run record that run once.
`livePair` says the scratch of the current process entry and the current descriptor entry retains at most two names.
`formal/broken/ReadOnlyStaysOut.lean` records a read-only descriptor.
Lean rejects that recording.
`formal/broken/OneName.lean` adds a third scratch slot.
A scratch with every slot holding a name has live count 3.
Lean rejects `livePair` on that file.
`formal/broken/ReadOnlyMode.lean` treats every mode as open for writing.
Lean rejects `readOnlyStaysOut` on that file.
`formal/broken/WritableIsNoted.lean` treats every mode as read-only.
Lean rejects `writableIsNoted` on that file.
`formal/broken/ScanRecordsOnce.lean` records a writable run again.
Lean rejects `scanRecordsOnce` on that file.
`goneProcessKeepsScan` says a vanished descriptor directory leaves the scan going.
`otherReadErrorStopsScan` says every other descriptor-directory read error stops the scan.
`formal/broken/GoneProcessKeepsScan.lean` stops the scan when that directory vanishes.
Lean rejects `goneProcessKeepsScan` on that file.
`formal/broken/OtherReadErrorStopsScan.lean` continues the scan after another read error.
Lean rejects `otherReadErrorStopsScan` on that file.
`formal/OpenLogs.tla` checks the same scan.
The model has two processes and two descriptors on each process.
`ReadOnlyStaysOut` says run `s` stays out of the recorded set.
`WritableIsRecorded` says run `r` is recorded when the scan is done.
`LivePair` says the scratch retains at most those two entries.
`ScanGoesOn` says `failed` stays false.
`ScanGoesOn` says a finished scan has moved past the last process.
A vanished descriptor directory of the second process leaves that scan going.
`AbortScan` is a break in the condition of the descriptor loop.
That break leaves the process loop while the scan still returns.
`goneKeepsLaterRuns` says a vanished descriptor directory keeps the runs read afterwards.
`failedDropsLaterRuns` says another read error drops those runs.
`formal/broken/GoneKeepsLater.lean` drops the runs that follow a vanished directory.
Lean rejects `goneKeepsLaterRuns` on that file.
`formal/broken/FailedKeepsLater.lean` keeps the runs that follow another read error.
Lean rejects `failedDropsLaterRuns` on that file.
`formal/OpenLogs.cfg` sets `KeepNames`, `RecordReadOnly`, `DropWritable`, `FailGone` and `AbortScan` to false.
The good model has 13 generated states, 9 distinct states, and a depth of 8.
`formal/OpenLogs-broken.cfg` sets `RecordReadOnly` to true.
The model checker reports a violation of `ReadOnlyStaysOut` at state 4.
That state contains `"r"` and `"s"` in `recorded` with `retained = 2`.
The depth of that search is 4.
`formal/OpenLogs-broken-names.cfg` sets `KeepNames` to true.
The model checker reports a violation of `LivePair` at state 4.
That state is `retained = 3` with `recorded = {"r"}`.
The depth of that search is 4.
`formal/OpenLogs-broken-writable.cfg` sets `DropWritable` to true.
The model checker on that config rejects `WritableIsRecorded` at state 7.
That state is `recorded = {}` when the scan is done.
The depth of that search is 7.
`formal/OpenLogs-broken-gone.cfg` sets `FailGone` to true.
The model checker on that config rejects `ScanGoesOn` at state 7.
That state is `failed = TRUE` when the second process vanishes.
The depth of that search is 7.
`formal/OpenLogs-broken-abort.cfg` sets `AbortScan` to true.
The model checker on that config rejects `ScanGoesOn` at state 3.
That state is `<Abort`, with `phase = "done"`, `pi = 1` and `failed = FALSE`.
The depth of that search is 3.
`zig build formal` runs the Lean 4 checks and the Temporal Logic of Actions checks.
Install `elan` so that `lean` is on `PATH`.
`formal/lean-toolchain` pins `leanprover/lean4:v4.34.1`.
`elan` reads that pin from `formal/`.
The first Lean run needs the network to fetch that pin.
Install `java` for the Temporal Logic of Actions model checker.
From the top of the repository, pass the model checker jar with `-Dtla2tools=/path/to/tla2tools.jar`.
The checker command passes `-noGenerateSpecTE`.

`formal/FollowList.lean` covers `followLists` in `src/main.zig`.
`direct_agrees_with_scan` says the direct lookup of `.licensed-logs` agrees with the directory scan it replaces.
`regular_list_is_found` says a regular `.licensed-logs` is found.
`link_list_is_refused` says a symbolic link at that name is refused.
`dir_list_is_refused` says a directory at that name is refused.
`direct_calls_none` says each direct lookup calls statx and lists the directory zero times.
`listing_calls_at_least` says the directory scan lists twice for each compressed file.
`formal/FollowList-broken-link.lean` accepts a symbolic link as a list.
Lean rejects that file.
Lean rejects `link_list_is_refused` on that file.
`formal/FollowList-broken-skip.lean` skips the list name.
Lean rejects that file.
`formal/FollowList-broken-dir.lean` accepts a directory as a list.
Lean rejects `dir_list_is_refused` on that file.
`formal/FollowList-broken-lists.lean` lists the directory once for each compressed file.
One compressed file has listing count 1.
Lean rejects `direct_calls_none` on that file.
`formal/FollowList-broken-calls.lean` drops the two listings of each compressed file.
One compressed file has listing count 0.
Lean rejects `listing_calls_at_least` on that file.
`formal/FollowList.tla` covers `followLists` in `src/main.zig`.
`NoListing` says the lookup listing count stays 0.
`OnlyRegularList` says only a regular `.licensed-logs` is taken.
`NoOpenOfOther` says the opened name is regular, or a symbolic link when `FollowLink` is true.
An absent name stays closed.
`missing_name_stays_closed` says an absent name, a symbolic link and a directory stay closed.
`formal/FollowList-broken-absent.lean` opens an absent name.
Lean rejects `missing_name_stays_closed` on that file.
`regular_name_is_opened` says a regular name is opened.
`formal/FollowList-broken-closed.lean` leaves every name closed.
Lean rejects `regular_name_is_opened` on that file.
`TypeOK` says the lookup keeps its phase among lookup, open and done.
The directory bound is three names.
The good model has 208 generated states, 144 distinct states, and a depth of 3.
`formal/FollowList-broken-link.cfg` follows a symbolic link.
The model checker on that config rejects `OnlyRegularList` at state 3.
That state has `found = "regular"` while the name is a symbolic link.
The depth of that search is 3.
`formal/FollowList-broken-scan.cfg` lists the directory.
The model checker on that config rejects `NoListing` at state 2.
That state has `listings = 1`.
The depth of that search is 2.
`formal/FollowList-broken-type.cfg` sets `BadType` to true.
The model checker on that config rejects `TypeOK` at state 2.
That state has `pc = "bogus"`.
The depth of that search is 2.
`formal/FollowList-broken-absent.cfg` opens an absent name.
The model checker on that config rejects `NoOpenOfOther` at state 3.
That state has `opened = TRUE` and `found = "absent"`.
The depth of that search is 3.

The sync commit is develop `576354e6117e2425f5f4851508fba286372d3c38`.

`formal/CliSchema.lean` models `Checker.check` in `tests/cli/schema.zig`.
An integer field at its minimum is accepted.
A string fails the integer type check.
An integer below its minimum is refused.
`formal/CliSchema-broken-accept.lean` accepts nothing, so the minimum case is refused.
`formal/CliSchema-broken-type.lean` treats every value as the wanted kind, so a string passes as an integer.
`formal/CliSchema-broken-minimum.lean` ignores the minimum, so a value below it is accepted.
`formal/CliSchema.tla` models `Checker.check` in `tests/cli/schema.zig`.
`AcceptedIsInteger` keeps a string out of an integer field.
`AcceptedMeetsMinimum` keeps a value below the minimum out.
`ValidIsAccepted` accepts an integer at the minimum.
The model checker finds 16 states, 8 of them distinct, and the depth of that search is 2.
`formal/CliSchema-broken-kind.cfg` ignores the kind.
The model checker on that config rejects `AcceptedIsInteger` at state 2.
The depth of that search is 2.
`formal/CliSchema-broken-minimum.cfg` ignores the minimum.
The model checker on that config rejects `AcceptedMeetsMinimum` at state 2.
The depth of that search is 2.
`formal/CliSchema-broken-accept.cfg` refuses an integer at the minimum.
The model checker on that config rejects `ValidIsAccepted` at state 2.
That state has `accepted = FALSE` and `kind = "integer"`.
The depth of that search is 2.

`formal/CliHarness.lean` models `Fixture.runWith` in `tests/cli/harness.zig`.
The comparison follows the run.
`formal/CliHarness-broken.lean` compares before the run.
A finished run is compared.
`formal/CliHarness-broken-skip.lean` leaves a finished run uncompared.
Lean rejects `a_run_is_compared` on that file.
`formal/CliHarness.tla` models `Fixture.runWith` in `tests/cli/harness.zig`.
The comparison follows the run.
`RanIsCompared` compares a finished run.
The model checker finds 10 states, 5 of them distinct, and the depth of that search is 5.
`formal/CliHarness-broken.cfg` compares before the run.
The model checker on that config rejects `CompareAfterRun` at state 3.
That state has `ran = FALSE`.
The depth of that search is 3.
`formal/CliHarness-broken-skip.cfg` finishes a run without comparing it.
The model checker on that config rejects `RanIsCompared` at state 4.
That state has `pc = "done"` and `compared = FALSE`.
The depth of that search is 4.

`formal/LifecycleGate.lean` models the candidate-remove check in `cmdLifecycle` in `src/lifecycle.zig`.
Removal needs an observation, a dependent check, a listed easyconfig, and no dependents.
`listed` is true when the easyconfig is in `rebuild_info.changed` and is absent from `rebuild_info.missing`.
`deps` counts the dependents after the module's own name is dropped.
An idle install with no dependents is removed.
An easyconfig absent from the rebuild set is forbidden.
`formal/LifecycleGate-broken-observe.lean` removes an unobserved install.
`formal/LifecycleGate-broken-unchecked.lean` removes before the dependent check.
`formal/LifecycleGate-broken-dependents.lean` removes an install that still has a dependent.
`formal/LifecycleGate-broken-keep.lean` keeps an idle install that has no dependents.
`formal/LifecycleGate-broken-absent.lean` removes an easyconfig absent from the rebuild set.
`formal/LifecycleGate.tla` models the same precondition as an order.
A remove follows the observation, the dependent check and the listing of the easyconfig.
`RemoveAfterGates` also keeps a remove away from an install that still has a dependent.
The model checker finds 16 states, 8 of them distinct, and the depth of that search is 5.
`formal/LifecycleGate-broken-dependents.cfg` removes an install that still has a dependent.
The model checker on that config rejects `RemoveAfterGates` at state 5.
That state has `deps = 1` and `action = "remove"`.
The depth of that search is 5.
`formal/LifecycleGate-broken.cfg` removes from the start.
The model checker on that config rejects `RemoveAfterGates` at state 2.
That state has `action = "remove"`.
The depth of that search is 2.
`formal/LifecycleGate-broken-absent.cfg` removes an easyconfig that is absent from the rebuild set.
The model checker on that config rejects `RemoveAfterGates` at state 4.
That state has `listed = FALSE`.
The depth of that search is 4.

`formal/ModulercLine.lean` models `escapeLua` in `src/lifecycle.zig`.
`formatModulerc` calls `escapeLua` before it writes a comment line.
A hostile name stays one line, keeps no raw newline, and escapes a quote.
`formal/ModulercLine-broken-newline.lean` copies the name unchanged, so the line splits.
`formal/ModulercLine-broken-raw.lean` copies the newline through.
`formal/ModulercLine-broken-quote.lean` leaves a quote unescaped.
`formal/ModulercEmit.tla` models that the comment is written after the escape.
The model checker finds 6 states, 3 of them distinct, and the depth of that search is 3.
`formal/ModulercEmit-broken.cfg` writes the comment from the raw name.
The model checker on that config rejects `CommentIsEscaped` at state 2.
That state has `escaped = FALSE`.
The depth of that search is 2.

`formal/BundleRead.lean` models `cmdTestCompare` in `src/test_bundle.zig`.
A difference is reported after both bundles have been read.
`formal/BundleRead-broken.lean` reports after one read.
Both reads produce a report.
`formal/BundleRead-broken-silent.lean` reports nothing after both reads.
Lean rejects `both_reads_report` on that file.
`formal/BundleRead.tla` models `cmdTestCompare` in `src/test_bundle.zig`.
A difference is reported after both bundles have been read.
`BothReadsReport` reports once both bundles have been read.
The model checker finds 8 states, 6 of them distinct, and the depth of that search is 5.
`formal/BundleRead-broken-silent.cfg` finishes after both reads and reports nothing.
The model checker on that config rejects `BothReadsReport` at state 4.
That state has `reported = FALSE` and `finished = TRUE`.
The depth of that search is 4.
`formal/BundleRead-broken.cfg` reports before either read.
The model checker on that config rejects `ReportedAfterBoth` at state 2.
That state has `reported = TRUE`.
The depth of that search is 2.

`formal/LoadsRecord.lean` models `parseRecord` in `src/loads.zig`.
Five fields make a record.
A line missing the host fails record parsing.
`formal/LoadsRecord-broken-fields.lean` refuses a line that has all five fields.
`formal/LoadsRecord-broken-host.lean` treats a missing host as present.
`formal/LoadsRecord.tla` models `formatLoads` in `src/loads.zig`.
`OnlyRecords` keeps non-record lines out of the report.
The model checker finds 6 states, 3 of them distinct, and the depth of that search is 3.
`formal/LoadsRecord-broken.cfg` keeps that line.
The model checker on that config rejects `OnlyRecords` at state 3.
That state has `junk = TRUE`.
The depth of that search is 3.

`formal/RunsMatch.lean` models `execMatches` and `scanOne` in `src/runs.zig`.
The basename matches.
Another name does not.
A link record stays out of the count.
`formal/RunsMatch-broken-base.lean` drops the basename match.
`formal/RunsMatch-broken-other.lean` keeps the other name.
`formal/RunsMatch-broken-link.lean` keeps the link record.
`formal/RunsMatch.tla` models `scanOne` in `src/runs.zig`.
`LinkSkipped` keeps a link record out of the count.
The model checker finds 6 states, 3 of them distinct, and the depth of that search is 3.
`formal/RunsMatch-broken.cfg` keeps the link record.
The model checker on that config rejects `LinkSkipped` at state 3.
That state has `runs = 2`.
The depth of that search is 3.

`formal/UsedPrefix.lean` models `underPrefix` in `src/used.zig`.
A trailing slash still matches the prefix.
A neighbour prefix is outside it.
`formal/UsedPrefix-broken-slash.lean` drops the trailing-slash match.
`formal/UsedPrefix-broken-neighbour.lean` counts the neighbour.
`formal/UsedPrefix.tla` models `underPrefix` and `cmdUsed` in `src/used.zig`.
`NeighbourOut` keeps a neighbour path out of the hit count.
`RequireNone` makes `--require-none` exit when a hit was counted.
The model checker finds 8 states, 4 of them distinct, and the depth of that search is 4.
`formal/UsedPrefix-broken-neighbour.cfg` counts the neighbour.
The model checker on that config rejects `NeighbourOut` at state 3.
That state has `hits = 2`.
The depth of that search is 3.
`formal/UsedPrefix-broken-exit.cfg` exits zero when a hit was counted.
The model checker on that config rejects `RequireNone` at state 4.
That state has `code = 0`.
The depth of that search is 4.

`formal/UsageSince.lean` models `ApplyCtx.onHit` and `usage_cli` in `src/usage.zig`.
`ApplyCtx.onHit` drops an older hit under `--since`.
It also drops a timeless hit.
`usage_cli` refuses `--unused` together with `--active`.
`formal/UsageSince-broken-old.lean` keeps the older hit.
`formal/UsageSince-broken-timeless.lean` keeps the timeless hit.
`formal/UsageSince-broken-both.lean` accepts both selections.
`formal/UsageSince.tla` models `ApplyCtx.onHit` in `src/usage.zig`.
`SinceDropsOld` keeps the older hit out.
`SinceDropsTimeless` keeps the timeless hit out.
The model checker finds 8 states, 4 of them distinct, and the depth of that search is 4.
`formal/UsageSince-broken-old.cfg` keeps the older hit.
The model checker on that config rejects `SinceDropsOld` at state 2.
That state has `old_kept = TRUE`.
The depth of that search is 2.
`formal/UsageSince-broken-timeless.cfg` keeps the timeless hit.
The model checker on that config rejects `SinceDropsTimeless` at state 4.
That state has `timeless_kept = TRUE`.
The depth of that search is 4.

`formal/UsageNames.lean` models `inventory` in `src/usage.zig`.
Two directory names that differ only in a byte that is not UTF-8 stay two records.
`formal/UsageNames-broken-twins.lean` compares the printed form instead.
`formal/UsageNames.tla` models `inventory` in `src/usage.zig`.
`TwinsStayTwo` keeps two such names as two records.
The model checker finds 6 states, 3 of them distinct, and the depth of that search is 3.
`formal/UsageNames-broken.cfg` compares the printed form.
The model checker on that config rejects `TwinsStayTwo` at state 3.
That state has `records = 1`.
The depth of that search is 3.

`formal/PendingMark.lean` models `scanBracketStatus` in `src/pending.zig`.
An installed mark is not still to build.
A failed mark is still to build.
`formal/PendingMark-broken-installed.lean` treats the installed mark as still to build.
`formal/PendingMark-broken-failed.lean` treats the failed mark as installed.
`formal/PendingMark.tla` models `scanBracketStatus` in `src/pending.zig`.
`InstalledStays` keeps the installed mark out of the build count.
The model checker finds 8 states, 4 of them distinct, and the depth of that search is 4.
`formal/PendingMark-broken.cfg` counts the installed mark.
The model checker on that config rejects `InstalledStays` at state 4.
That state has `builds = 3`.
The depth of that search is 4.

`formal/ReportUtf8.lean` models `emit` in `src/utf8_text.zig`.
Any invalid UTF-8 byte becomes `U+FFFD`.
Every printable `ASCII` byte stays unchanged.
With `one_line` false, control bytes below 32 other than `TAB`, `LF`, and `CR` map to `U+FFFD`.
The `DEL` byte maps to `U+FFFD`.
`formal/ReportUtf8-broken-control.lean` keeps that control.
`formal/ReportUtf8-broken-delete.lean` keeps `DEL`.
`formal/ReportUtf8-broken-copy.lean` copies the bad byte through.
`formal/ReportUtf8-broken-ascii.lean` replaces the `ASCII` byte.
`formal/ReportUtf8.tla` models `emit` in `src/utf8_text.zig`.
`NoRawBad` keeps the raw bad byte out of the output.
The model checker finds 8 states, 4 of them distinct, and the depth of that search is 4.
`NoRawControl` keeps a raw control byte out of the output.
`NoRawDelete` keeps a raw `DEL` out of the output.
`formal/ReportUtf8-broken-delete.cfg` copies `DEL` into the output.
The model checker on that config rejects `NoRawDelete` at state 3.
That state has `out = 127`.
The depth of that search is 3.
`formal/ReportUtf8-broken-control.cfg` copies the control byte into the output.
The model checker on that config rejects `NoRawControl` at state 2.
That state has `out = 1`.
The depth of that search is 2.
`formal/ReportUtf8-broken.cfg` copies the bad byte into the output.
The model checker on that config rejects `NoRawBad` at state 4.
That state has `out = 255`.
The depth of that search is 4.

`formal/RebuildSet.lean` models `run` in `tests/cli/eb_stack_double.zig`.
`runEbStackRebuildSet` in `src/lifecycle.zig` reads `rebuild-set.json` after `run` writes it.
`formal/RebuildSet-broken.lean` reads the report before it is written.
A written set is read.
`formal/RebuildSet-broken-skip.lean` leaves a written set unread.
Lean rejects `a_written_set_is_read` on that file.
`formal/RebuildSet.tla` models `run` in `tests/cli/eb_stack_double.zig`.
`WriteBeforeRead` has `runEbStackRebuildSet` read `rebuild-set.json` after `run` writes it.
`WrittenSetIsRead` says a finished run has read the written set.
The model checker finds 6 states, 5 of them distinct, and the depth of that search is 5.
`formal/RebuildSet-broken.cfg` reads the report before it is written.
The model checker on that config rejects `WriteBeforeRead` at state 3.
That state has `written = FALSE`.
The depth of that search is 3.
`formal/RebuildSet-broken-skip.cfg` finishes after the write and skips the read.
The model checker on that config rejects `WrittenSetIsRead` at state 4.
That state has `pc = "done"` and `read = FALSE`.
The depth of that search is 4.

`formal/HistorySlowest.lean` covers `slowestBuilds` and `cmdHistory` in `src/why.zig`.
The selection contains at most N builds for any input list.
No omitted build is slower than a selected build across all inputs.
Equal durations keep the older build first in every ordering.
`formal/HistorySlowest-broken.lean` ranks the shortest durations first and keeps one build past N.
Inserting a build into an empty list duplicates that build.
`order` passes `insert` a tail that already starts with the build.
Equal durations in that file keep the newer build first.
Lean must reject `order_desc` and `order_older_first` on that file.
It also rejects `selection_holds_at_most_n` and `no_omitted_build_is_slower` there.
Both `insert_perm` and `order_perm` fail on the broken implementation as well.
`formal/HistorySlowest.tla` covers the same two functions.
`SelectionWritesNothing` says the selection writes nothing.
`AtMostN` says the selection contains at most N builds.
`NoOmittedSlower` says no omitted build is slower than a selected build.
`OlderKeptFirst` says equal durations keep the older kept build first.
The model checker finds 6 states, 5 of them distinct, and the depth of that search is 5.
`formal/HistorySlowest-broken.cfg` writes during the selection.
The model checker on that config rejects `SelectionWritesNothing` at state 2.
That state has `written = TRUE`.
The depth of that search is 2.
`formal/HistorySlowest-broken-limit.cfg` keeps selecting after N builds.
The model checker on that config rejects `AtMostN` at state 4.
That state has `taken = 3`.
The depth of that search is 4.
`formal/HistorySlowest-broken-order.cfg` ranks the durations shortest first.
The model checker on that config rejects `NoOmittedSlower` at state 2.
That state has `taken = 1`.
The depth of that search is 2.
`formal/HistorySlowest-broken-tie.cfg` keeps the newer build first when durations are equal.
The model checker on that config rejects `OlderKeptFirst` at state 2.
That state has `taken = 1`.
The depth of that search is 2.

`formal/UsageTop.lean` covers `topRows` and `cmdUsage` in `src/usage.zig`.
The ranking keeps at most N modules for every list of modules.
No omitted module with a hit has more hits than a ranked module.
A module with no hit stays out of every ranking.
Equal hit counts keep the earlier `Name/Version` first.
Each of the 18 theorems of that file is rejected by at least one broken Lean 4 file.
Each broken Lean 4 file keeps those theorems word for word.
`formal/UsageTop-broken-limit.lean` keeps one module past N.
Lean rejects `ranking_holds_at_most_n` and `ranking_holds_at_most_n_any` on that file.
The same file fails `equal_hits_keep_name_order_on_sample` and `equal_hits_keep_name_order`.
`no_omitted_module_with_a_hit_has_more_hits_any` and `a_module_without_a_hit_stays_out_any` fail there as well.
`formal/UsageTop-broken-hits.lean` ranks the fewer hits first and keeps a module with no hit.
Lean rejects `no_omitted_module_with_a_hit_has_more_hits` and `equal_hits_keep_name_order_on_sample` on that file.
The same file fails `a_module_without_a_hit_stays_out` and `a_module_without_a_hit_stays_out_any`.
`before_ge` and `not_before_le` fail there as well.
`formal/UsageTop-broken-order.lean` keeps the later `Name/Version` first when hit counts are equal.
Lean rejects `equal_hits_keep_name_order_on_sample`, `before_name` and `not_before_name` on that file.
`formal/UsageTop-broken-drop.lean` drops modules while ranking.
Lean rejects `equal_hits_keep_name_order_on_sample`, `insert_perm` and `order_perm` on that file.
The same file fails `insert_desc`, `order_desc`, `insert_name` and `order_name`.
`formal/UsageTop.tla` covers the same two functions.
`TypeOK` says the phase, the counts and the write flag stay in their ranges.
`RankingWritesNothing` says the ranking writes nothing.
`AtMostN` says the ranking keeps at most N modules.
`OnlyHitsRanked` says a ranked module has at least one hit.
`NoOmittedHasMore` says no omitted module with a hit has more hits than a ranked module.
`NameOrderKept` says equal hit counts keep the earlier `Name/Version` first.
The Temporal Logic of Actions checker finds 6 states, 5 of them distinct, and the depth of that search is 5.
`formal/UsageTop-broken.cfg` writes during the ranking.
The checker on that config rejects `RankingWritesNothing` at state 2.
That state has `written = TRUE`.
The depth of that search is 2.
`formal/UsageTop-broken-limit.cfg` keeps ranking after N modules.
The checker on that config rejects `AtMostN` at state 4.
That state has `taken = 3`.
The depth of that search is 4.
`formal/UsageTop-broken-idle.cfg` ranks a module with no hit.
The checker on that config rejects `OnlyHitsRanked` at state 5.
That state has `taken = 4`.
The depth of that search is 5.
`formal/UsageTop-broken-order.cfg` ranks the fewer hits first.
The checker on that config rejects `NoOmittedHasMore` at state 2.
That state has `taken = 1`.
The depth of that search is 2.
`formal/UsageTop-broken-tie.cfg` keeps the later `Name/Version` first when hit counts are equal.
The checker on that config rejects `NameOrderKept` at state 3.
That state has `taken = 2`.
The depth of that search is 3.
`formal/UsageTop-broken-phase.cfg` moves the ranking to an unknown phase.
The checker on that config rejects `TypeOK` at state 2.
That state has `pc = "bogus"`.
The depth of that search is 2.

`formal/FuzzInputs.lean` covers the fuzz step and the parsers it checks.
`formal/ComparatorChallenges/Model.lean` defines the vocabulary that file imports.
`formal/FuzzInputs.lean` has 20 theorems.
Each theorem has one `formal/FuzzInputs-broken-*.lean` file.
`runs_json_drops_controls` states that `formatJson` in `src/runs.zig` drops `DEL`, C1 controls and bidi overrides.
`lifecycle_json_drops_controls` states the same for `formatJson` in `src/lifecycle.zig`.
`policy_refuses_nul_comment` states that `parsePolicy` refuses a `NUL` in a comment on its own line and after a value.
`bundle_key_separates_fields` states that `modulesKey` leaves one unescaped `=` on each module line.
`formal/FuzzInputs.tla` checks `TypeOK` and eight invariants.
Each of those properties has a `formal/FuzzInputs-broken-*.cfg` config that violates it.

`formal/FailuresUnresolved.lean` covers `UnresolvedTrack`, `UnresolvedScan` and `emitUnresolved` in `src/why.zig`.
`formal/ComparatorChallenges/FailuresUnresolvedModel.lean` has the definitions that file imports.
`one_row_per_pair` states that each `NAME` and target has at most one row.
`no_row_has_a_later_success` states that no row has a later success of its `NAME` and target.
`row_is_the_latest_failure` states that each row is the latest failure of its `NAME` and target.
`rows_keep_walk_order` states that the rows follow the order in which the builds were read.
`every_open_failure_is_listed` states that the rows are every failure that no later failure or success of its pair followed.
`sample_lists_its_open_failures` states the rows of one fixed history.
`formal/FailuresUnresolved-broken-pair.lean` keeps an earlier failure beside the later one.
`formal/FailuresUnresolved-broken-success.lean` ignores a success.
`formal/FailuresUnresolved-broken-latest.lean` keeps the first failure.
`formal/FailuresUnresolved-broken-order.lean` reverses the rows.
`formal/FailuresUnresolved-broken-listed.lean` drops a failure on an unknown outcome.
`formal/FailuresUnresolved-broken-sample.lean` matches builds by `NAME` alone.
Lean must reject each of those six files.
`formal/FailuresUnresolved.tla` covers the same scan.
`TypeOK` bounds the phase, the builds read, the held failures and the rows.
`OneRowPerPair` allows at most one held failure for each pair.
`NoLaterSuccess` refuses a held failure that a later success followed.
`LatestFailure` asks each held failure to be the latest failure of its pair.
`EveryOpenListed` asks every open failure to be held.
`WalkOrder` asks the rows to follow the order in which the builds were read.
`WritesNothing` asks the scan to write nothing.
`formal/FailuresUnresolved.cfg` generates 4147 states and finds 2851 distinct states.
The depth of that search is 6.
`formal/FailuresUnresolved-broken-pair.cfg` sets `KeepBoth` to true.
The checker on that config rejects `OneRowPerPair` at depth 3.
`formal/FailuresUnresolved-broken-success.cfg` sets `IgnoreSuccess` to true.
The checker on that config rejects `NoLaterSuccess` at depth 3.
`formal/FailuresUnresolved-broken-latest.cfg` sets `KeepFirst` to true.
The checker on that config rejects `LatestFailure` at depth 3.
`formal/FailuresUnresolved-broken-listed.cfg` sets `DropUnknown` to true.
The checker on that config rejects `EveryOpenListed` at depth 3.
`formal/FailuresUnresolved-broken-order.cfg` sets `Reverse` to true.
The checker on that config rejects `WalkOrder` at depth 6.
`formal/FailuresUnresolved-broken-write.cfg` sets `WriteDuring` to true.
The checker on that config rejects `WritesNothing` at depth 2.
`formal/FailuresUnresolved-broken-type.cfg` sets `BadType` to true.
The checker on that config rejects `TypeOK` at depth 6.
Every `formal/FailuresUnresolved*.cfg` checks `TypeOK`.

`formal/FailureCauses.lean`, `formal/FailuresPass.lean`, `formal/FailuresQuiet.lean` and `formal/FailuresUnresolved.lean` import their definitions from `formal/ComparatorChallenges/NAMEModel.lean`.
`formal/ComparatorChallenges/NAME.lean` states the same theorems as `formal/NAME.lean` for `FailureCauses`, `FailuresPass`, `FailuresQuiet` and `FailuresUnresolved`.

`formal/FuzzSeeds.lean` covers `raw`, `checkFile` and `checkDir` in `src/fuzz_corpus.zig` and the corpus check in `build.zig`.
`formal/ComparatorChallenges/FuzzSeedsModel.lean` has the definitions that file imports.
`moved_seed_keeps_bytes` states that a seed moved into source keeps its bytes.
`moved_seed_is_in_source` states that the moved seed is stored in source.
`binary_name_refused` states that `checkFile` refuses a binary name.
`binary_content_refused` states that `checkFile` refuses binary content.
`plain_file_accepted` states that `checkFile` accepts a plain-text file.
`tests_wait_for_corpus` states that the tests run only when every corpus file is accepted.
`formal/FuzzSeeds-broken-bytes.lean` stores an empty seed in place of the original.
`formal/FuzzSeeds-broken-source.lean` leaves the seed where it was.
`formal/FuzzSeeds-broken-name.lean` ignores the file name.
`formal/FuzzSeeds-broken-content.lean` ignores the file content.
`formal/FuzzSeeds-broken-plain.lean` refuses every file.
`formal/FuzzSeeds-broken-gate.lean` runs the tests whatever the corpus contains.
Lean must reject each of those six files.
`formal/FuzzSeeds.tla` covers the same seed move and corpus check.
The spec bounds the corpus directory to two files.
`TypeOK` bounds the phase, the seed, the stored seed, the files and the scan position.
`SeedKept` asks the stored seed to equal the original seed.
`BinaryNameRefused` asks the scan to refuse a corpus with a binary name.
`BinaryContentRefused` asks the scan to refuse a corpus with binary content.
`TestsAfterCleanCorpus` asks that the tests run only after a clean corpus.
`formal/FuzzSeeds.cfg` generates 648 states and finds 540 distinct states.
The depth of that search is 5.
`formal/FuzzSeeds-broken-bytes.cfg` sets `KeepBytes` to false.
The checker on that config rejects `SeedKept` at depth 2.
`formal/FuzzSeeds-broken-name.cfg` sets `CheckName` to false.
The checker on that config rejects `BinaryNameRefused` at depth 4.
`formal/FuzzSeeds-broken-content.cfg` sets `CheckContent` to false.
The checker on that config rejects `BinaryContentRefused` at depth 4.
`formal/FuzzSeeds-broken-gate.cfg` sets `Gate` to false.
The checker on that config rejects `TestsAfterCleanCorpus` at depth 5.
`formal/FuzzSeeds-broken-type.cfg` sets `LoseType` to true.
The checker on that config rejects `TypeOK` at depth 2.
Every `formal/FuzzSeeds*.cfg` checks `TypeOK`.

`formal/ReportUtf8.lean`, `formal/CauseKey.lean`, `formal/BundleRead.lean`, `formal/LoadsRecord.lean` and `formal/FuzzSeeds.lean` import their definitions from `formal/ComparatorChallenges/NAMEModel.lean`.
`formal/ComparatorChallenges/NAME.lean` states and proves the same theorems as `formal/NAME.lean` for `ReportUtf8`, `CauseKey`, `BundleRead`, `LoadsRecord` and `FuzzSeeds`.
