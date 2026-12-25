---- MODULE HistorySlowest ----
\* Models slowestBuilds and cmdHistory in src/why.zig.
EXTENDS Naturals, Sequences

CONSTANT WriteDuringSelect
CONSTANT SkipLimit
CONSTANT Limit
CONSTANT RankDescending
CONSTANT KeepOlderFirst

VARIABLES pc, left, taken, written

vars == <<pc, left, taken, written>>

\* A smaller index is the earlier build in the list slowestBuilds already holds.
RankedIndex ==
    IF RankDescending
    THEN IF KeepOlderFirst THEN <<0, 1, 2>> ELSE <<1, 0, 2>>
    ELSE IF KeepOlderFirst THEN <<2, 0, 1>> ELSE <<2, 1, 0>>

Ranked == IF RankDescending THEN <<40, 40, 10>> ELSE <<10, 40, 40>>

Selected == SubSeq(Ranked, 1, taken)

Omitted == SubSeq(Ranked, taken + 1, Len(Ranked))

Init ==
    /\ pc = "select"
    /\ left = 3
    /\ taken = 0
    /\ written = FALSE

Select ==
    /\ pc = "select"
    /\ left > 0
    /\ left' = left - 1
    /\ taken' = IF SkipLimit \/ taken < Limit THEN taken + 1 ELSE taken
    /\ written' = IF WriteDuringSelect THEN TRUE ELSE written
    /\ UNCHANGED pc

Finish ==
    /\ pc = "select"
    /\ left = 0
    /\ pc' = "done"
    /\ UNCHANGED <<left, taken, written>>

Done ==
    /\ pc = "done"
    /\ UNCHANGED vars

Next == Select \/ Finish \/ Done

Spec == Init /\ [][Next]_vars

SelectionWritesNothing == written = FALSE

AtMostN == taken <= Limit

NoOmittedSlower ==
    \A i \in DOMAIN Omitted :
        \A j \in DOMAIN Selected :
            Omitted[i] <= Selected[j]

OlderKeptFirst ==
    /\ \A i \in DOMAIN Selected :
        \A j \in DOMAIN Selected :
            i < j /\ Selected[i] = Selected[j] => RankedIndex[i] < RankedIndex[j]
    /\ \A i \in DOMAIN Omitted :
        \A j \in DOMAIN Selected :
            Omitted[i] = Selected[j] => RankedIndex[taken + i] > RankedIndex[j]
====
