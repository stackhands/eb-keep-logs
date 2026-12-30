---- MODULE CliHarness ----
\* Models Fixture.runWith in tests/cli/harness.zig.
EXTENDS Naturals

CONSTANT EarlyCompare, SkipCompare

VARIABLES pc, compared, ran

vars == <<pc, compared, ran>>

Init ==
    /\ pc = "idle"
    /\ compared = FALSE
    /\ ran = FALSE

Start ==
    /\ pc = "idle"
    /\ pc' = "fixture"
    /\ UNCHANGED <<compared, ran>>

Launch ==
    /\ pc = "fixture"
    /\ pc' = "ran"
    /\ ran' = TRUE
    /\ UNCHANGED compared

Compare ==
    /\ pc = "ran" \/ (EarlyCompare /\ pc = "fixture")
    /\ pc' = "compared"
    /\ compared' = TRUE
    /\ UNCHANGED ran

Finish ==
    /\ pc = "compared" \/ (SkipCompare /\ pc = "ran")
    /\ pc' = "done"
    /\ UNCHANGED <<compared, ran>>

Done == UNCHANGED vars

Next == Done \/ Start \/ Launch \/ Compare \/ Finish

Spec == Init /\ [][Next]_vars

CompareAfterRun == compared => ran
RanIsCompared == pc = "done" => compared
====
