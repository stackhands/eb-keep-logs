---- MODULE OpenLogs ----
\* Models scanWritten in src/main.zig.
EXTENDS Naturals

CONSTANTS KeepNames, RecordReadOnly, DropWritable, FailGone, AbortScan

VARIABLES pi, fi, phase, held, retained, recorded, failed

vars == <<pi, fi, phase, held, retained, recorded, failed>>

Procs == 1..2

FdCount(p) == 2

FdOf(p, i) ==
    CASE p = 1 /\ i = 1 -> <<"write", "r">>
      [] p = 1 /\ i = 2 -> <<"read", "s">>
      [] p = 2 /\ i = 1 -> <<"write", "r">>
      [] p = 2 /\ i = 2 -> <<"write", "r">>

Init ==
    /\ pi = 1
    /\ fi = 0
    /\ phase = "procs"
    /\ held = "none"
    /\ retained = 0
    /\ recorded = {}
    /\ failed = FALSE

TakeProc ==
    /\ phase = "procs"
    /\ pi \in Procs
    /\ held' = "pid"
    /\ retained' = IF KeepNames THEN retained + 1 ELSE 1
    /\ phase' = "fds"
    /\ fi' = 1
    /\ UNCHANGED <<pi, recorded, failed>>

TakeFd ==
    /\ phase = "fds"
    /\ fi \in 1..FdCount(pi)
    /\ held' = "fd"
    /\ retained' = IF KeepNames THEN retained + 1 ELSE 2
    /\ LET rec == FdOf(pi, fi)
           writable == IF DropWritable THEN FALSE ELSE rec[1] = "write" \/ RecordReadOnly
           run == rec[2]
       IN recorded' = IF writable THEN recorded \union {run} ELSE recorded
    /\ fi' = fi + 1
    /\ UNCHANGED <<pi, phase, failed>>

NextProc ==
    /\ phase = "fds"
    /\ fi > FdCount(pi)
    /\ pi' = pi + 1
    /\ fi' = 0
    /\ held' = "none"
    /\ retained' = IF KeepNames THEN retained ELSE 0
    /\ phase' = IF pi' > 2 THEN "done" ELSE "procs"
    /\ UNCHANGED <<recorded, failed>>

Vanish ==
    /\ phase = "fds"
    /\ pi = 2
    /\ IF FailGone
         THEN /\ failed' = TRUE
              /\ phase' = "done"
              /\ UNCHANGED <<pi, fi, held, retained>>
         ELSE /\ failed' = failed
              /\ pi' = pi + 1
              /\ fi' = 0
              /\ held' = "none"
              /\ retained' = IF KeepNames THEN retained ELSE 0
              /\ phase' = IF pi + 1 > 2 THEN "done" ELSE "procs"
    /\ UNCHANGED <<recorded>>

Abort ==
    /\ AbortScan
    /\ phase = "fds"
    /\ pi = 1
    /\ phase' = "done"
    /\ failed' = FALSE
    /\ UNCHANGED <<pi, fi, held, retained, recorded>>

Done ==
    /\ phase = "done"
    /\ UNCHANGED vars

Next == TakeProc \/ TakeFd \/ NextProc \/ Vanish \/ Abort \/ Done

Spec == Init /\ [][Next]_vars

ReadOnlyStaysOut ==
    "s" \notin recorded

WritableIsRecorded ==
    phase = "done" /\ ~failed => "r" \in recorded

LivePair ==
    retained <= 2

ScanGoesOn ==
    /\ ~failed
    /\ (phase = "done" => pi \notin Procs)
====
