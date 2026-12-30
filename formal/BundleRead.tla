---- MODULE BundleRead ----
\* Models cmdTestCompare in src/test_bundle.zig.
\* A difference is reported after both bundles have been read.
EXTENDS Naturals

CONSTANT ReportEarly, SkipReport

VARIABLES read_a, read_b, reported, finished

vars == <<read_a, read_b, reported, finished>>

Init ==
    /\ read_a = FALSE
    /\ read_b = FALSE
    /\ reported = FALSE
    /\ finished = FALSE

ReadA ==
    /\ finished = FALSE
    /\ read_a = FALSE
    /\ read_a' = TRUE
    /\ UNCHANGED <<read_b, reported, finished>>

ReadB ==
    /\ finished = FALSE
    /\ read_b = FALSE
    /\ read_b' = TRUE
    /\ UNCHANGED <<read_a, reported, finished>>

Report ==
    /\ finished = FALSE
    /\ reported = FALSE
    /\ \/ /\ read_a
          /\ read_b
          /\ read_a' = read_a
          /\ read_b' = read_b
       \/ /\ ReportEarly
          /\ read_a' = FALSE
          /\ read_b' = FALSE
    /\ reported' = TRUE
    /\ UNCHANGED finished

Finish ==
    /\ finished = FALSE
    /\ \/ reported
       \/ /\ SkipReport
          /\ read_a
          /\ read_b
    /\ finished' = TRUE
    /\ UNCHANGED <<read_a, read_b, reported>>

Done ==
    /\ finished = TRUE
    /\ UNCHANGED vars

Next == ReadA \/ ReadB \/ Report \/ Finish \/ Done

Spec == Init /\ [][Next]_vars

\* A continuously enabled step eventually runs. Safety also holds during stalls.
Completion == <>(finished /\ reported)
FairCompletion == WF_vars(Next) => Completion

ReportedAfterBoth == reported => (read_a /\ read_b)
BothReadsReport == finished => reported
====
