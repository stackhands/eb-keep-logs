---- MODULE FailureCauses ----
\* Models groupCauses and emitCauses in src/why.zig.
EXTENDS Naturals

CONSTANT Builds
CONSTANT WriteDuringGroup
CONSTANT SkipCount
CONSTANT BadType

VARIABLES pc, seen, grouped, written

vars == <<pc, seen, grouped, written>>

Init ==
    /\ pc = "group"
    /\ seen = 0
    /\ grouped = 0
    /\ written = FALSE

Group ==
    /\ pc = "group"
    /\ seen < Builds
    /\ seen' = seen + 1
    /\ grouped' = IF SkipCount THEN grouped ELSE grouped + 1
    /\ written' = IF WriteDuringGroup THEN TRUE ELSE written
    /\ UNCHANGED pc

Finish ==
    /\ pc = "group"
    /\ seen = Builds
    /\ pc' = IF BadType THEN "bogus" ELSE "done"
    /\ UNCHANGED <<seen, grouped, written>>

Done ==
    /\ pc = "done"
    /\ UNCHANGED vars

Next == Group \/ Finish \/ Done

Spec == Init /\ [][Next]_vars

GroupingWritesNothing == written = FALSE

CountsMatch == pc = "done" => grouped = seen

TypeOK ==
    /\ pc \in {"group", "done"}
    /\ seen \in 0..Builds
    /\ grouped \in 0..Builds
    /\ written \in BOOLEAN
====
