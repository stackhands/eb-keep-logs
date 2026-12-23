inductive Kind where
  | regular
  | link
  | dir
  deriving DecidableEq, Repr

def nameOpens : Option Kind → Bool
  | _ => false

theorem regular_name_is_opened :
    nameOpens (some .regular) = true := by
  decide
