---- MODULE PendingMark ----
\* Models scanBracketStatus in src/pending.zig.
EXTENDS Naturals

CONSTANT CountInstalled

VARIABLES step, builds

vars == <<step, builds>>

Init ==
    /\ step = "open"
    /\ builds = 0

Space ==
    /\ step = "open"
    /\ step' = "installed"
    /\ builds' = 1

Installed ==
    /\ step = "installed"
    /\ step' = "failed"
    /\ builds' = IF CountInstalled THEN builds + 1 ELSE builds

Failed ==
    /\ step = "failed"
    /\ step' = "done"
    /\ builds' = builds + 1

Idle == UNCHANGED vars

Next == Space \/ Installed \/ Failed \/ Idle

Spec == Init /\ [][Next]_vars

InstalledStays == builds <= 2
====
