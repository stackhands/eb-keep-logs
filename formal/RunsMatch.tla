---- MODULE RunsMatch ----
\* Models scanOne in src/runs.zig.
EXTENDS Naturals

CONSTANT KeepLink

VARIABLES step, runs

vars == <<step, runs>>

Init ==
    /\ step = "user"
    /\ runs = 0

TakeUser ==
    /\ step = "user"
    /\ step' = "link"
    /\ runs' = 1

TakeLink ==
    /\ step = "link"
    /\ step' = "done"
    /\ runs' = IF KeepLink THEN runs + 1 ELSE runs

Idle == UNCHANGED vars

Next == TakeUser \/ TakeLink \/ Idle

Spec == Init /\ [][Next]_vars

LinkSkipped == runs <= 1
====
