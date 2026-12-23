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
  k == Kind.regular || k == Kind.link

def scanList : List Entry → Bool
  | [] => false
  | e :: rest => if e.isList then e.kind == Kind.regular else scanList rest

def lookupList : List Entry → Option Kind
  | [] => none
  | e :: rest => if e.isList then some e.kind else lookupList rest

def directList (d : List Entry) : Bool :=
  match lookupList d with
  | some k => accepts k
  | none => false

theorem direct_agrees_with_scan (d : List Entry) :
    directList d = scanList d := by
  induction d with
  | nil => rfl
  | cons e rest ih =>
    obtain ⟨isList, kind⟩ := e
    cases isList
    · simp only [directList, lookupList, scanList, Bool.false_eq_true, ite_false] at ih ⊢
      exact ih
    · rfl

theorem link_list_is_refused (rest : List Entry) :
    directList ({ isList := true, kind := Kind.link } :: rest) = false :=
  rfl
