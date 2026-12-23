inductive Kind where
  | regular
  | link
  | dir
  deriving DecidableEq, Repr

def nameOpens : Option Kind → Bool
  | some .regular => true
  | none => true
  | _ => false

theorem missing_name_stays_closed :
    nameOpens none = false ∧ nameOpens (some .link) = false ∧ nameOpens (some .dir) = false := by
  decide
