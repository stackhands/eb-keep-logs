---- MODULE UsageTop ----
\* Models topRows and cmdUsage in src/usage.zig.
\* A smaller index is the earlier Name/Version in the order rows uses.
EXTENDS Naturals, Sequences

CONSTANT WriteDuringRank
CONSTANT SkipLimit
CONSTANT Limit
CONSTANT MostFirst
CONSTANT NameOrderOnTies
CONSTANT KeepIdle
CONSTANT BadPhase

VARIABLES pc, left, taken, written

vars == <<pc, left, taken, written>>

\* Installed modules in Name/Version order: Alpha 2, Beta 3, Gamma 2, Idle 0.
Hits == <<2, 3, 2, 0>>

Order ==
    IF MostFirst
    THEN IF NameOrderOnTies
         THEN IF KeepIdle THEN <<2, 1, 3, 4>> ELSE <<2, 1, 3>>
         ELSE IF KeepIdle THEN <<2, 3, 1, 4>> ELSE <<2, 3, 1>>
    ELSE IF NameOrderOnTies
         THEN IF KeepIdle THEN <<4, 1, 3, 2>> ELSE <<1, 3, 2>>
         ELSE IF KeepIdle THEN <<4, 3, 1, 2>> ELSE <<3, 1, 2>>

Ranked == SubSeq(Order, 1, taken)

Init ==
    /\ pc = "rank"
    /\ left = Len(Order)
    /\ taken = 0
    /\ written = FALSE

Rank ==
    /\ pc = "rank"
    /\ left > 0
    /\ IF BadPhase
       THEN /\ pc' = "bogus"
            /\ UNCHANGED <<left, taken, written>>
       ELSE /\ left' = left - 1
            /\ taken' = IF (SkipLimit \/ taken < Limit) THEN taken + 1 ELSE taken
            /\ written' = IF WriteDuringRank THEN TRUE ELSE written
            /\ UNCHANGED pc

Finish ==
    /\ pc = "rank"
    /\ left = 0
    /\ pc' = "done"
    /\ UNCHANGED <<left, taken, written>>

Done ==
    /\ pc = "done"
    /\ UNCHANGED vars

Next == Rank \/ Finish \/ Done

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ pc \in {"rank", "done"}
    /\ left \in 0..4
    /\ taken \in 0..4
    /\ written \in BOOLEAN

RankingWritesNothing == written = FALSE

AtMostN == taken <= Limit

OnlyHitsRanked ==
    \A i \in DOMAIN Ranked : Hits[Ranked[i]] > 0

NoOmittedHasMore ==
    \A m \in DOMAIN Hits :
        (Hits[m] > 0 /\ m \notin {Ranked[i] : i \in DOMAIN Ranked}) =>
            \A j \in DOMAIN Ranked : Hits[m] <= Hits[Ranked[j]]

NameOrderKept ==
    /\ \A i, j \in DOMAIN Ranked :
        (i < j /\ Hits[Ranked[i]] = Hits[Ranked[j]]) => Ranked[i] < Ranked[j]
    /\ \A m \in DOMAIN Hits :
        (Hits[m] > 0 /\ m \notin {Ranked[i] : i \in DOMAIN Ranked}) =>
            \A j \in DOMAIN Ranked :
                Hits[m] = Hits[Ranked[j]] => m > Ranked[j]
====
