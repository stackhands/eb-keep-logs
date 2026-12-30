---- MODULE LifecycleGate ----
\* Models the candidate-remove gate in cmdLifecycle in src/lifecycle.zig.
\* listed is TRUE when the easyconfig is in rebuild_info.changed and is absent from rebuild_info.missing.
\* deps counts the dependents after the module's own name is dropped.
EXTENDS Naturals

CONSTANT SkipObservation, SkipListed, IgnoreDeps

VARIABLES phase, observed, checked, listed, deps, action

vars == <<phase, observed, checked, listed, deps, action>>

Init ==
    /\ phase = "start"
    /\ observed = FALSE
    /\ checked = FALSE
    /\ listed = FALSE
    /\ deps = 0
    /\ action = "keep"

Observe ==
    /\ phase = "start"
    /\ phase' = "observed"
    /\ observed' = TRUE
    /\ UNCHANGED <<checked, listed, deps, action>>

Check ==
    /\ phase = "observed"
    /\ phase' = "checked"
    /\ checked' = TRUE
    /\ deps' \in {0, 1}
    /\ UNCHANGED <<observed, listed, action>>

List ==
    /\ phase = "checked"
    /\ phase' = "listed"
    /\ listed' = TRUE
    /\ UNCHANGED <<observed, checked, deps, action>>

Remove ==
    /\ \/ /\ phase = "listed"
          /\ deps = 0 \/ IgnoreDeps
          /\ observed' = observed
          /\ checked' = checked
          /\ listed' = listed
       \/ /\ SkipObservation
          /\ phase = "start"
          /\ observed' = FALSE
          /\ checked' = FALSE
          /\ listed' = listed
       \/ /\ SkipListed
          /\ phase = "checked"
          /\ observed' = observed
          /\ checked' = checked
          /\ listed' = FALSE
    /\ phase' = "removed"
    /\ action' = "remove"
    /\ UNCHANGED deps

Warn ==
    /\ phase = "listed"
    /\ deps > 0
    /\ phase' = "warned"
    /\ action' = "warn"
    /\ UNCHANGED <<observed, checked, listed, deps>>

Done == UNCHANGED vars

Next == Observe \/ Check \/ List \/ Remove \/ Warn \/ Done

Spec == Init /\ [][Next]_vars

RemoveAfterGates == action = "remove" => (observed /\ checked /\ listed /\ deps = 0)
====
