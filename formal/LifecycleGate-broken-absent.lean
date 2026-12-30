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
  else if deps > 0 then .warn
  else .remove

theorem absent_easyconfig_is_not_removed :
    classify true true false 0 true = .forbid := by
  decide
