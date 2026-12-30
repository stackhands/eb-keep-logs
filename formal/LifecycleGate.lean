/-
  Data invariants for the candidate-remove gate in cmdLifecycle in src/lifecycle.zig.
  listed is true when the easyconfig is in rebuild_info.changed and is absent from rebuild_info.missing.
  deps counts the dependents after the module's own name is dropped.
-/

inductive Action where
  | keep
  | warn
  | forbid
  | remove
  deriving DecidableEq, Repr

def classify (observed : Bool) (checked : Bool) (listed : Bool) (deps : Nat) (idlePastRemove : Bool) : Action :=
  if !idlePastRemove then .keep
  else if !observed then .forbid
  else if !checked then .forbid
  else if !listed then .forbid
  else if deps > 0 then .warn
  else .remove

theorem remove_needs_observation :
    classify false true true 0 true = .forbid := by
  decide

theorem remove_needs_a_dependent_check :
    classify true false true 0 true = .forbid := by
  decide

theorem dependents_block_removal :
    classify true true true 1 true = .warn := by
  decide

theorem idle_without_dependents_is_removed :
    classify true true true 0 true = .remove := by
  decide

theorem absent_easyconfig_is_not_removed :
    classify true true false 0 true = .forbid := by
  decide
