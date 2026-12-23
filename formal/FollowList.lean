/-
  Data invariants for followLists in src/main.zig.
-/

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
  k == Kind.regular

def scanList : List Entry → Bool
  | [] => false
  | e :: rest => if e.isList then accepts e.kind else scanList rest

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

theorem regular_list_is_found (rest : List Entry) :
    directList ({ isList := true, kind := Kind.regular } :: rest) = true :=
  rfl

theorem link_list_is_refused (rest : List Entry) :
    directList ({ isList := true, kind := Kind.link } :: rest) = false :=
  rfl

theorem dir_list_is_refused (rest : List Entry) :
    directList ({ isList := true, kind := Kind.dir } :: rest) = false :=
  rfl

inductive Call where
  | statx
  | listDir

def listCount : List Call → Nat
  | [] => 0
  | .listDir :: rest => listCount rest + 1
  | .statx :: rest => listCount rest

def directCalls (_files : Nat) (d : List Entry) : List Call :=
  match lookupList d with
  | some _ => [.statx]
  | none => [.statx]

def scanCalls : Nat → List Call
  | 0 => []
  | n + 1 => .listDir :: .listDir :: scanCalls n

theorem direct_calls_none (files : Nat) (d : List Entry) :
    listCount (directCalls files d) = 0 := by
  unfold directCalls
  split <;> rfl

theorem listing_calls_at_least (files : Nat) :
    listCount (scanCalls files) = files * 2 := by
  induction files with
  | zero => rfl
  | succ n ih =>
    calc
      listCount (scanCalls (n + 1)) = listCount (scanCalls n) + 2 := by rfl
      _ = n * 2 + 2 := by rw [ih]
      _ = (n + 1) * 2 := by rw [Nat.succ_mul]

def nameOpens : Option Kind → Bool
  | some .regular => true
  | _ => false

theorem missing_name_stays_closed :
    nameOpens none = false ∧ nameOpens (some .link) = false ∧ nameOpens (some .dir) = false := by
  decide

theorem regular_name_is_opened :
    nameOpens (some .regular) = true := by
  decide
