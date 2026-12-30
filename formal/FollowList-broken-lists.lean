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
  | e :: rest => if e.isList then some e.kind else lookupList rest

inductive Call where
  | statx
  | listDir

def listCount : List Call → Nat
  | [] => 0
  | .listDir :: rest => listCount rest + 1
  | .statx :: rest => listCount rest

def directCalls (files : Nat) (d : List Entry) : List Call :=
  match lookupList d with
  | some _ => List.replicate files .listDir
  | none => [.statx]

#eval listCount (directCalls 1 [{ isList := true, kind := Kind.regular }])

theorem direct_calls_none (files : Nat) (d : List Entry) :
    listCount (directCalls files d) = 0 := by
  unfold directCalls
  split <;> rfl
