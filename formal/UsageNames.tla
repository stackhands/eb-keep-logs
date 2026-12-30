---- MODULE UsageNames ----
\* Models inventory in src/usage.zig.
EXTENDS Naturals

CONSTANT ComparePrinted

VARIABLES step, first, second, records

vars == <<step, first, second, records>>

Init ==
    /\ step = "first"
    /\ first = 0
    /\ second = 0
    /\ records = 0

First ==
    /\ step = "first"
    /\ step' = "second"
    /\ first' = IF ComparePrinted THEN 0 ELSE 254
    /\ records' = 1
    /\ UNCHANGED second

Second ==
    /\ step = "second"
    /\ step' = "done"
    /\ second' = IF ComparePrinted THEN 0 ELSE 255
    /\ records' = IF (IF ComparePrinted THEN 0 ELSE 255) = first THEN records ELSE records + 1
    /\ UNCHANGED first

Idle == UNCHANGED vars

Next == First \/ Second \/ Idle

Spec == Init /\ [][Next]_vars

TwinsStayTwo == step /= "done" \/ records = 2
====
