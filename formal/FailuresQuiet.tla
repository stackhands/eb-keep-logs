---- MODULE FailuresQuiet ----
\* Models FailuresScan.walk in src/why.zig.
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

SilenceA ==
    /\ quiet_a = FALSE
    /\ said_a = "open"
    /\ quiet_a' = TRUE
    /\ said_a' = said_a
    /\ quiet_b' = quiet_b
    /\ shared' = IF SharedQuiet THEN TRUE ELSE shared
    /\ said_b' = IF SharedQuiet THEN "quiet" ELSE said_b

SilenceB ==
    /\ quiet_b = FALSE
    /\ said_b = "open"
    /\ quiet_b' = TRUE
    /\ said_b' = said_b
    /\ quiet_a' = quiet_a
    /\ shared' = IF SharedQuiet THEN TRUE ELSE shared
    /\ said_a' = IF SharedQuiet THEN "quiet" ELSE said_a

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

OwnQuiet ==
    /\ (said_a = "open" \/ said_a = (IF quiet_a THEN "quiet" ELSE "named"))
    /\ (said_b = "open" \/ said_b = (IF quiet_b THEN "quiet" ELSE "named"))
====
