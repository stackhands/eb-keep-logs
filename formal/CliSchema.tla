---- MODULE CliSchema ----
\* Models Checker.check in tests/cli/schema.zig.
EXTENDS Naturals

CONSTANT IgnoreKind, IgnoreMinimum, RefuseValid

VARIABLES kind, value, accepted, done

vars == <<kind, value, accepted, done>>

Init ==
    /\ kind \in {"integer", "string"}
    /\ value \in {3, 4}
    /\ accepted = FALSE
    /\ done = FALSE

Check ==
    /\ done = FALSE
    /\ accepted' = (~RefuseValid /\ (IgnoreKind \/ kind = "integer") /\ (IgnoreMinimum \/ value >= 4))
    /\ done' = TRUE
    /\ UNCHANGED <<kind, value>>

Idle == UNCHANGED vars

Next == Check \/ Idle

Spec == Init /\ [][Next]_vars

AcceptedIsInteger == accepted => kind = "integer"
AcceptedMeetsMinimum == accepted => value >= 4
ValidIsAccepted == (done /\ kind = "integer" /\ value = 4) => accepted
====
