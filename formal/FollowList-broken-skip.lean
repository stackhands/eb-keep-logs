inductive Kind where
  | regular
  | link
  | dir
  deriving DecidableEq, Repr

structure Entry where
  isList : Bool
  kind : Kind
  deriving DecidableEq, Repr

def lookupList : List Entry → Option Kind
  | [] => none
  | _ :: rest => lookupList rest

def directList (d : List Entry) : Bool :=
  match lookupList d with
  | some k => k == Kind.regular
  | none => false

theorem regular_list_is_found (rest : List Entry) :
    directList ({ isList := true, kind := Kind.regular } :: rest) = true :=
  rfl
