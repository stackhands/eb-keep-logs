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

`formal/OpenLogs.lean` checks `scanWritten` in `src/main.zig`.
A descriptor mode is open for writing only when bit 128 is set.
A read-only descriptor stays out of the recorded runs.
Two writable descriptors of one run record that run once.
`livePair` says the scratch of the current process entry and the current descriptor entry holds at most two names.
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
`LivePair` says the scratch holds at most those two entries.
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
That state holds `"r"` and `"s"` in `recorded` with `retained = 2`.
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
