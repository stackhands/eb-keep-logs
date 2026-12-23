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
