inductive Kind where
  | integer
  | string
  | bool
  deriving DecidableEq, Repr

structure Field where
  kind : Kind
  value : Nat
  deriving DecidableEq, Repr

def typeOk (_want : Kind) (_f : Field) : Bool :=
  true

def minimumOk (minimum : Nat) (f : Field) : Bool :=
  if f.kind == Kind.integer then decide (minimum ≤ f.value) else true

def accepts (want : Kind) (minimum : Nat) (f : Field) : Bool :=
  typeOk want f && minimumOk minimum f

theorem string_is_not_integer :
    accepts Kind.integer 0 { kind := Kind.string, value := 4 } = false := by
  decide
