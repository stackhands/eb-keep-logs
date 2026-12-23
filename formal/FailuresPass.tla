---- MODULE FailuresPass ----
\* Models FailuresScan.walk and emitFailures in src/why.zig.
EXTENDS Naturals

CONSTANTS Builds, KeepList, DropPrint, PrintEarly

VARIABLES pass, index, held, measured, printed

vars == <<pass, index, held, measured, printed>>

Init ==
    /\ pass = "measure"
    /\ index = 0
    \* The broken keeper still holds one build.
    /\ held = IF KeepList THEN 1 ELSE 0
    /\ measured = 0
    /\ printed = 0

MeasureOne ==
    /\ pass = "measure"
    /\ index < Builds
    /\ ~PrintEarly
    /\ index' = index + 1
    /\ measured' = measured + 1
    /\ held' = IF KeepList THEN held + 1 ELSE 1
    /\ UNCHANGED <<pass, printed>>

\* Printing starts before any build is measured.
StartPrintEarly ==
    /\ PrintEarly
    /\ pass = "measure"
    /\ index = 0
    /\ pass' = "print"
    /\ UNCHANGED <<index, held, measured, printed>>

\* The broken print finishes with one row missing.
DropPrinted ==
    /\ DropPrint
    /\ pass = "measure"
    /\ index = 0
    /\ measured = 0
    /\ printed = 0
    /\ pass' = "done"
    /\ measured' = 1
    /\ printed' = 0
    /\ UNCHANGED <<index, held>>

EndMeasure ==
    /\ pass = "measure"
    /\ index = Builds
    /\ ~PrintEarly
    /\ pass' = "print"
    /\ index' = 0
    /\ held' = IF KeepList THEN held ELSE 0
    /\ UNCHANGED <<measured, printed>>

PrintOne ==
    /\ pass = "print"
    /\ index < Builds
    /\ index' = index + 1
    /\ printed' = IF DropPrint /\ index = 0 THEN printed ELSE printed + 1
    /\ held' = IF KeepList THEN held + 1 ELSE 1
    /\ UNCHANGED <<pass, measured>>

EndPrint ==
    /\ pass = "print"
    /\ index = Builds
    /\ pass' = "done"
    /\ held' = IF KeepList THEN held ELSE 0
    /\ UNCHANGED <<index, measured, printed>>

Done ==
    /\ pass = "done"
    /\ UNCHANGED vars

Next ==
    \/ MeasureOne
    \/ StartPrintEarly
    \/ DropPrinted
    \/ EndMeasure
    \/ PrintOne
    \/ EndPrint
    \/ Done

Spec == Init /\ [][Next]_vars

\* At most one failed build is held at a time.
OneBuildHeld == held <= 1

\* The print pass reports the same number the measure pass counted.
SameCount == pass = "done" => printed = measured

\* Printing starts only after the measure pass has seen every build.
MeasureBeforePrint == pass = "print" /\ index = 0 => measured = Builds
====
