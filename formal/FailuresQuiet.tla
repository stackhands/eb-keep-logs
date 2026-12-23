---- MODULE FailuresQuiet ----
\* Models FailuresScan.walk in src/why.zig for two scans in one process.
EXTENDS Naturals

CONSTANT SharedQuiet

VARIABLES quiet_a, quiet_b, shared, said_a, said_b

vars == <<quiet_a, quiet_b, shared, said_a, said_b>>

Init ==
    /\ quiet_a = FALSE
    /\ quiet_b = FALSE
    /\ shared = FALSE
    /\ said_a = "open"
    /\ said_b = "open"

\* The later pass of scan A keeps its quiet state on scan A.
SilenceA ==
    /\ quiet_a = FALSE
    /\ said_a = "open"
    /\ quiet_a' = TRUE
    /\ shared' = IF SharedQuiet THEN TRUE ELSE shared
    /\ UNCHANGED <<quiet_b, said_a, said_b>>

SilenceB ==
    /\ quiet_b = FALSE
    /\ said_b = "open"
    /\ quiet_b' = TRUE
    /\ shared' = IF SharedQuiet THEN TRUE ELSE shared
    /\ UNCHANGED <<quiet_a, said_a, said_b>>

WarnA ==
    /\ said_a = "open"
    /\ said_a' = IF (IF SharedQuiet THEN shared ELSE quiet_a) THEN "quiet" ELSE "named"
    /\ UNCHANGED <<quiet_a, quiet_b, shared, said_b>>

WarnB ==
    /\ said_b = "open"
    /\ said_b' = IF (IF SharedQuiet THEN shared ELSE quiet_b) THEN "quiet" ELSE "named"
    /\ UNCHANGED <<quiet_a, quiet_b, shared, said_a>>

Done == UNCHANGED vars

Next ==
    \/ SilenceA
    \/ SilenceB
    \/ WarnA
    \/ WarnB
    \/ Done

Spec == Init /\ [][Next]_vars

\* A scan names a path it cannot open only when its own quiet state is false.
OwnQuiet ==
    /\ (said_a = "open" \/ said_a = (IF quiet_a THEN "quiet" ELSE "named"))
    /\ (said_b = "open" \/ said_b = (IF quiet_b THEN "quiet" ELSE "named"))
====
