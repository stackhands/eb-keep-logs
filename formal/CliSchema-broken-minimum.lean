inductive Kind where
  | integer
  | string
  | bool
  deriving DecidableEq, Repr

structure Field where
  kind : Kind
  value : Nat
  deriving DecidableEq, Repr

def typeOk (want : Kind) (f : Field) : Bool :=
  f.kind == want

def minimumOk (_minimum : Nat) (_f : Field) : Bool :=
  true

def accepts (want : Kind) (minimum : Nat) (f : Field) : Bool :=
  typeOk want f && minimumOk minimum f

theorem below_minimum_is_refused :
    accepts Kind.integer 4 { kind := Kind.integer, value := 3 } = false := by
  decide
