inductive Action where
  | keep
  | warn
  | forbid
  | remove
  deriving DecidableEq, Repr

def classify (observed : Bool) (checked : Bool) (listed : Bool) (deps : Nat) (idlePastRemove : Bool) : Action :=
  if !idlePastRemove then .keep
  else if !observed then .remove
  else if !checked then .forbid
  else if !listed then .forbid
  else if deps > 0 then .warn
  else .remove

theorem remove_needs_observation :
    classify false true true 0 true = .forbid := by
  decide
