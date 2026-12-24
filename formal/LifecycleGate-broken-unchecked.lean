inductive Action where
  | keep
  | warn
  | forbid
  | remove
  deriving DecidableEq, Repr

def classify (observed : Bool) (checked : Bool) (listed : Bool) (deps : Nat) (idlePastRemove : Bool) : Action :=
  if !idlePastRemove then .keep
  else if !observed then .forbid
  else if !checked then .remove
  else if !listed then .forbid
  else if deps > 0 then .warn
  else .remove

theorem remove_needs_a_dependent_check :
    classify true false true 0 true = .forbid := by
  decide
