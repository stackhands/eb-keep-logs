/-
  Data invariants for Checker.check in tests/cli/schema.zig.
-/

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

def minimumOk (minimum : Nat) (f : Field) : Bool :=
  if f.kind == Kind.integer then decide (minimum ≤ f.value) else true

def accepts (want : Kind) (minimum : Nat) (f : Field) : Bool :=
  typeOk want f && minimumOk minimum f

theorem integer_at_minimum_is_accepted :
    accepts Kind.integer 3 { kind := Kind.integer, value := 3 } = true := by
  decide

theorem string_is_not_integer :
    accepts Kind.integer 0 { kind := Kind.string, value := 4 } = false := by
  decide

theorem below_minimum_is_refused :
    accepts Kind.integer 4 { kind := Kind.integer, value := 3 } = false := by
  decide
