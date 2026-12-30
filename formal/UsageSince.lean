/-
  Data invariants for ApplyCtx.onHit and usage_cli in src/usage.zig.
-/

inductive Age where
  | old
  | fresh
  | timeless
  deriving DecidableEq

def keptAfterSince (a : Age) : Bool :=
  match a with
  | .old => false
  | .fresh => true
  | .timeless => false

def selectionAccepted (unused active : Bool) : Bool :=
  !(unused && active)

theorem since_drops_an_older_hit :
    keptAfterSince .old = false := by
  decide

theorem since_drops_a_timeless_hit :
    keptAfterSince .timeless = false := by
  decide

theorem both_selections_are_refused :
    selectionAccepted true true = false := by
  decide
