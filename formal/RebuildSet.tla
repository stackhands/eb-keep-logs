---- MODULE RebuildSet ----
\* Models run in tests/cli/eb_stack_double.zig.
\* runEbStackRebuildSet in src/lifecycle.zig reads rebuild-set.json only after run has written it.
EXTENDS Naturals

CONSTANT EarlyRead, SkipRead

VARIABLES pc, written, read

vars == <<pc, written, read>>

Init ==
    /\ pc = "idle"
    /\ written = FALSE
    /\ read = FALSE

Start ==
    /\ pc = "idle"
    /\ pc' = "args"
    /\ UNCHANGED <<written, read>>

Write ==
    /\ pc = "args"
    /\ pc' = "written"
    /\ written' = TRUE
    /\ UNCHANGED read

Read ==
    /\ pc = "written" \/ (EarlyRead /\ pc = "args")
    /\ pc' = "read"
    /\ read' = TRUE
    /\ UNCHANGED written

Finish ==
    /\ pc = "read" \/ (SkipRead /\ pc = "written")
    /\ pc' = "done"
    /\ UNCHANGED <<written, read>>

Done ==
    /\ pc = "done"
    /\ UNCHANGED vars

Next == Done \/ Start \/ Write \/ Read \/ Finish

Spec == Init /\ [][Next]_vars

WriteBeforeRead == read => written
WrittenSetIsRead == pc = "done" => read
====
