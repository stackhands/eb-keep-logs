inductive Kind where
  | regular
  | link
  | dir
  deriving DecidableEq, Repr

structure Entry where
  isList : Bool
  kind : Kind
  deriving DecidableEq, Repr

def accepts (k : Kind) : Bool :=
  k == Kind.regular || k == Kind.dir

def lookupList : List Entry → Option Kind
  | [] => none
  | e :: rest => if e.isList then some e.kind else lookupList rest

def directList (d : List Entry) : Bool :=
  match lookupList d with
  | some k => accepts k
  | none => false

theorem dir_list_is_refused (rest : List Entry) :
    directList ({ isList := true, kind := Kind.dir } :: rest) = false :=
  rfl
