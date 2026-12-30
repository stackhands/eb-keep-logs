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
  else .keep

theorem idle_without_dependents_is_removed :
    classify true true true 0 true = .remove := by
  decide
