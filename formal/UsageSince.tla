---- MODULE UsageSince ----
\* Models ApplyCtx.onHit in src/usage.zig.
EXTENDS Naturals

CONSTANT KeepOld
CONSTANT KeepTimeless

VARIABLES step, old_kept, timeless_kept

vars == <<step, old_kept, timeless_kept>>

Init ==
    /\ step = "old"
    /\ old_kept = FALSE
    /\ timeless_kept = FALSE

Old ==
    /\ step = "old"
    /\ step' = "fresh"
    /\ old_kept' = KeepOld
    /\ UNCHANGED timeless_kept

Fresh ==
    /\ step = "fresh"
    /\ step' = "timeless"
    /\ UNCHANGED <<old_kept, timeless_kept>>

Timeless ==
    /\ step = "timeless"
    /\ step' = "done"
    /\ timeless_kept' = KeepTimeless
    /\ UNCHANGED old_kept

Idle == UNCHANGED vars

Next == Old \/ Fresh \/ Timeless \/ Idle

Spec == Init /\ [][Next]_vars

SinceDropsOld == old_kept = FALSE
SinceDropsTimeless == timeless_kept = FALSE
====
