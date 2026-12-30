---- MODULE LoadsRecord ----
\* Models formatLoads in src/loads.zig.
EXTENDS Naturals

CONSTANT KeepJunk

VARIABLES step, kept, junk

vars == <<step, kept, junk>>

Init ==
    /\ step = "read"
    /\ kept = 0
    /\ junk = FALSE

TakeMatch ==
    /\ step = "read"
    /\ step' = "junk"
    /\ kept' = 1
    /\ UNCHANGED junk

TakeJunk ==
    /\ step = "junk"
    /\ step' = "done"
    /\ junk' = KeepJunk
    /\ kept' = IF KeepJunk THEN kept + 1 ELSE kept

Idle == UNCHANGED vars

Next == TakeMatch \/ TakeJunk \/ Idle

Spec == Init /\ [][Next]_vars

OnlyRecords == junk = FALSE
====
