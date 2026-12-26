---- MODULE CauseAdjacent ----
\* Models the trailing dropReportAt and dropTook calls of causeLine in src/why.zig.
EXTENDS Naturals, Sequences

CONSTANT DoubleDrop
CONSTANT DropTrailing
CONSTANT BadType

Markers == {"text", "took", "report"}

VARIABLES pc, line, key

vars == <<pc, line, key>>

Last(s) == s[Len(s)]

Pop(s) == SubSeq(s, 1, Len(s) - 1)

DropTook(s) == IF Len(s) > 0 /\ Last(s) = "took" THEN Pop(s) ELSE s

DropReport(s) == IF Len(s) > 0 /\ Last(s) = "report" THEN Pop(s) ELSE s

OnceDrops(s) ==
    LET withoutReport == DropReport(s)
        withoutTook == DropTook(withoutReport)
    IN IF Len(withoutReport) = Len(s) THEN DropReport(withoutTook) ELSE withoutTook

TwiceDrops(s) ==
    LET once == DropTook(DropReport(s))
    IN DropReport(DropTook(once))

Lines == UNION { [1..n -> Markers] : n \in 0..3 }

Init ==
    /\ pc = "raw"
    /\ line \in Lines
    /\ key = <<>>

KeyOf(s) ==
    IF DropTrailing
    THEN IF DoubleDrop THEN TwiceDrops(s) ELSE OnceDrops(s)
    ELSE s

Drops ==
    /\ pc = "raw"
    /\ pc' = IF BadType THEN "bogus" ELSE "done"
    /\ key' = KeyOf(line)
    /\ UNCHANGED line

Done ==
    /\ pc = "done"
    /\ UNCHANGED vars

Next == Drops \/ Done

Spec == Init /\ [][Next]_vars

EndsWith(s, kind) == IF Len(s) = 0 THEN FALSE ELSE Last(s) = kind

Pair(s) ==
    IF Len(s) < 2 THEN "none"
    ELSE IF s[Len(s)] = "text" \/ s[Len(s) - 1] = "text" THEN "none"
    ELSE IF s[Len(s)] = s[Len(s) - 1] THEN "same"
    ELSE "mixed"

AdjacentMarkerStays ==
    IF pc = "done" /\ Pair(line) = "same" THEN key = Pop(line) ELSE TRUE

MixedPairLeftOff ==
    IF pc = "done" /\ Pair(line) = "mixed" THEN key = Pop(Pop(line)) ELSE TRUE

TrailingMarkerLeftOff ==
    IF pc # "done" THEN TRUE
    ELSE IF EndsWith(line, "took") \/ EndsWith(line, "report") THEN Len(key) < Len(line)
    ELSE key = line

TypeOK ==
    /\ pc \in {"raw", "done"}
    /\ line \in Lines
    /\ key \in Lines
====
