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
  else if deps > 0 then .remove
  else .remove

theorem dependents_block_removal :
    classify true true true 1 true = .warn := by
  decide
