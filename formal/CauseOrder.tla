---- MODULE CauseOrder ----
\* Models causeLess and groupCauses in src/why.zig.
EXTENDS Naturals, Sequences

CONSTANT MissingFirst
CONSTANT StepThenLine
CONSTANT BadType

VARIABLES pc, first, ranked

vars == <<pc, first, ranked>>

StepOf(g) == g[1]
LineOf(g) == g[2]

ValueLess(a, b) ==
    IF a = b THEN FALSE
    ELSE IF ~MissingFirst THEN
        IF a = 0 THEN FALSE
        ELSE IF b = 0 THEN TRUE
        ELSE a < b
    ELSE
        IF a = 0 THEN TRUE
        ELSE IF b = 0 THEN FALSE
        ELSE a < b

GroupLess(a, b) ==
    IF ~StepThenLine THEN ValueLess(LineOf(a), LineOf(b)) \/ (LineOf(a) = LineOf(b) /\ ValueLess(StepOf(a), StepOf(b)))
    ELSE IF StepOf(a) # StepOf(b) THEN ValueLess(StepOf(a), StepOf(b))
    ELSE ValueLess(LineOf(a), LineOf(b))

RECURSIVE Insert(_, _)
Insert(seq, x) ==
    IF seq = <<>> THEN <<x>>
    ELSE IF GroupLess(x, Head(seq)) THEN <<x>> \o seq
    ELSE <<Head(seq)>> \o Insert(Tail(seq), x)

Unsorted == << <<2, 1>>, <<1, 2>>, <<0, 2>>, <<1, 0>> >>

SortGroups == Insert(Insert(Insert(Insert(<<>>, Unsorted[1]), Unsorted[2]), Unsorted[3]), Unsorted[4])

Init ==
    /\ pc = "group"
    /\ first = "unsorted"
    /\ ranked = Unsorted

Order ==
    /\ pc = "group"
    /\ pc' = IF BadType THEN "bogus" ELSE "done"
    /\ first' = IF MissingFirst THEN "missing" ELSE "build"
    /\ ranked' = SortGroups

Done ==
    /\ pc = "done"
    /\ UNCHANGED vars

Next == Order \/ Done

Spec == Init /\ [][Next]_vars

MissingSortsFirst == pc = "done" => first = "missing" /\ StepOf(Head(ranked)) = 0

EqualCountsOrdered == pc = "done" => ranked = << <<0, 2>>, <<1, 0>>, <<1, 2>>, <<2, 1>> >>

TypeOK ==
    /\ pc \in {"group", "done"}
    /\ first \in {"unsorted", "missing", "build"}
    /\ ranked \in Seq((0..2) \X (0..2))
====
