---- MODULE FailuresUnresolved ----
\* Models UnresolvedTrack, UnresolvedScan and emitUnresolved in src/why.zig.
EXTENDS Naturals, Sequences

CONSTANTS Pairs, Builds, KeepBoth, IgnoreSuccess, KeepFirst, Reverse, DropUnknown, WriteDuring, BadType

VARIABLES pc, log, held, rows, written

vars == <<pc, log, held, rows, written>>

Outcomes == {"success", "failed", "unknown"}

Init ==
    /\ pc = "scan"
    /\ log = <<>>
    /\ held = <<>>
    /\ rows = <<>>
    /\ written = FALSE

Without(h, p) == SelectSeq(h, LAMBDA i : log[i].pair # p)

Has(h, p) == \E k \in 1..Len(h) : log[h[k]].pair = p

Note(i, p, o) ==
    CASE o = "failed" ->
            IF KeepBoth THEN Append(held, i)
            ELSE IF KeepFirst /\ Has(held, p) THEN held
            ELSE Append(Without(held, p), i)
      [] o = "success" -> IF IgnoreSuccess THEN held ELSE Without(held, p)
      [] OTHER -> IF DropUnknown THEN Without(held, p) ELSE held

Scan ==
    /\ pc = "scan"
    /\ Len(log) < Builds
    /\ \E p \in 1..Pairs, o \in Outcomes :
        /\ log' = Append(log, [pair |-> p, outcome |-> o])
        /\ held' = Note(Len(log) + 1, p, o)
    /\ written' = IF WriteDuring THEN TRUE ELSE written
    /\ UNCHANGED <<pc, rows>>

Finish ==
    /\ pc = "scan"
    /\ Len(log) = Builds
    /\ pc' = IF BadType THEN "bogus" ELSE "done"
    /\ rows' = IF Reverse THEN [k \in 1..Len(held) |-> held[Len(held) + 1 - k]] ELSE held
    /\ UNCHANGED <<log, held, written>>

Done ==
    /\ pc = "done"
    /\ UNCHANGED vars

Next == Scan \/ Finish \/ Done

Spec == Init /\ [][Next]_vars

Later(i, o) == \E j \in 1..Len(log) : j > i /\ log[j].pair = log[i].pair /\ log[j].outcome = o

Open(i) == log[i].outcome = "failed" /\ ~Later(i, "failed") /\ ~Later(i, "success")

TypeOK ==
    /\ pc \in {"scan", "done"}
    /\ Len(log) <= Builds
    /\ \A i \in 1..Len(log) : log[i].pair \in 1..Pairs /\ log[i].outcome \in Outcomes
    /\ \A k \in 1..Len(held) : held[k] \in 1..Len(log)
    /\ \A k \in 1..Len(rows) : rows[k] \in 1..Len(log)
    /\ written \in BOOLEAN

OneRowPerPair ==
    \A a, b \in 1..Len(held) : a # b => log[held[a]].pair # log[held[b]].pair

NoLaterSuccess ==
    \A k \in 1..Len(held) : ~Later(held[k], "success")

LatestFailure ==
    \A k \in 1..Len(held) : log[held[k]].outcome = "failed" /\ ~Later(held[k], "failed")

EveryOpenListed ==
    \A i \in 1..Len(log) : Open(i) => \E k \in 1..Len(held) : held[k] = i

WalkOrder ==
    pc = "done" => \A k \in 1..Len(rows) : k < Len(rows) => rows[k] < rows[k + 1]

WritesNothing == written = FALSE
====
