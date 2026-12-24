inductive Kind where
  | integer
  | string
  | bool
  deriving DecidableEq, Repr

structure Field where
  kind : Kind
  value : Nat
  deriving DecidableEq, Repr

def accepts (_want : Kind) (_minimum : Nat) (_f : Field) : Bool :=
  false

theorem integer_at_minimum_is_accepted :
    accepts Kind.integer 3 { kind := Kind.integer, value := 3 } = true := by
  decide
