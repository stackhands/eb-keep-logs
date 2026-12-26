---- MODULE FuzzInputs ----
\* Models the fuzz build step, the scratch gate and the parsers the fuzz tests check.
EXTENDS Naturals, Sequences

CONSTANTS Mode, Limit, ReplayEmpty, GateAbsolute, GateLink, EmptyFirst, NulTail, RunsRaw, BundleRaw, TypeBroken

VARIABLES phase, mode, limit, replayed, gateOpen, record, policy, runsCtl, bundleEqs

vars == <<phase, mode, limit, replayed, gateOpen, record, policy, runsCtl, bundleEqs>>

Init ==
    /\ phase = IF TypeBroken THEN "lost" ELSE "start"
    /\ mode = Mode
    /\ limit = Limit
    /\ replayed = <<>>
    /\ gateOpen = FALSE
    /\ record = "none"
    /\ policy = "unread"
    /\ runsCtl = "clean"
    /\ bundleEqs = 1

Open ==
    /\ phase = "start"
    /\ gateOpen' = (GateAbsolute \/ GateLink)
    /\ phase' = "opened"
    /\ UNCHANGED <<mode, limit, replayed, record, policy, runsCtl, bundleEqs>>

Read ==
    /\ phase = "opened"
    /\ record' = IF EmptyFirst THEN "kept" ELSE "refused"
    /\ policy' = IF NulTail THEN "kept" ELSE "refused"
    /\ phase' = "read"
    /\ UNCHANGED <<mode, limit, replayed, gateOpen, runsCtl, bundleEqs>>

Report ==
    /\ phase = "read"
    /\ runsCtl' = IF RunsRaw THEN "raw" ELSE "clean"
    /\ bundleEqs' = IF BundleRaw THEN 2 ELSE 1
    /\ phase' = "reported"
    /\ UNCHANGED <<mode, limit, replayed, gateOpen, record, policy>>

Replay ==
    /\ phase = "reported"
    /\ replayed' = IF ReplayEmpty THEN <<1, 2, 0>> ELSE <<1, 2>>
    /\ phase' = "done"
    /\ UNCHANGED <<mode, limit, gateOpen, record, policy, runsCtl, bundleEqs>>

Done ==
    /\ phase \in {"done", "lost"}
    /\ UNCHANGED vars

Next == Open \/ Read \/ Report \/ Replay \/ Done

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ phase \in {"start", "opened", "read", "reported", "done"}
    /\ mode \in {"debug", "safe", "fast", "small"}
    /\ limit \in Nat
    /\ replayed \in Seq(Nat)
    /\ gateOpen \in BOOLEAN
    /\ record \in {"none", "kept", "refused"}
    /\ policy \in {"unread", "kept", "refused"}
    /\ runsCtl \in {"clean", "raw"}
    /\ bundleEqs \in Nat

FuzzUsesSafe == mode = "safe"

FuzzBounded == (limit > 0) /\ (limit =< 1000000)

CorpusReplayed == phase = "done" => replayed = <<1, 2, 0>>

GateStaysInside == gateOpen = FALSE

EmptyFirstRefused == record # "kept"

NulTailRefused == policy # "kept"

RunsJsonClean == runsCtl = "clean"

BundleKeyOneEq == bundleEqs = 1
====
