inductive Mode where
  | debug
  | safe
  | fast
  | small
  deriving DecidableEq, Repr

def fuzzMode : Mode := .safe

def fuzzLimit : Nat := 1000

def replay (corpus : List Nat) : List Nat := corpus ++ [0]

inductive Part where
  | down
  | up
  | here
  | link
  deriving DecidableEq, Repr

structure Req where
  nul : Bool
  absolute : Bool
  parts : List Part
  deriving DecidableEq, Repr

def walk (depth : Nat) : List Part → Option Nat
  | [] => some depth
  | .down :: rest => walk (depth + 1) rest
  | .here :: rest => walk depth rest
  | .link :: _ => none
  | .up :: rest => if depth = 0 then none else walk (depth - 1) rest

def gate (r : Req) : Bool :=
  !r.nul && !r.absolute && (walk 0 r.parts).isSome

def leaves (r : Req) : Bool :=
  r.nul || r.absolute || !(walk 0 r.parts).isSome

def hasLink (parts : List Part) : Bool := parts.contains .link

inductive Tok where
  | user
  | module
  | path
  | host
  | time
  | emptyUser
  | other
  deriving DecidableEq, Repr

structure Seen where
  user : Bool := false
  module : Bool := false
  path : Bool := false
  host : Bool := false
  time : Bool := false
  refused : Bool := false
  deriving DecidableEq, Repr

def scanRecord : List Tok → Seen → Seen
  | [], s => s
  | t :: rest, s =>
    if s.refused then s else
    match t with
    | .user => scanRecord rest { s with user := true }
    | .module => scanRecord rest { s with module := true }
    | .path => scanRecord rest { s with path := true }
    | .host => scanRecord rest { s with host := true }
    | .time => scanRecord rest { s with time := true }
    | .emptyUser => if s.user then scanRecord rest s else { s with refused := true }
    | .other => scanRecord rest s

def recordOk (toks : List Tok) : Bool :=
  let s := scanRecord toks {}
  !s.refused && s.user && s.module && s.path && s.host && s.time

inductive JsonVal where
  | str (n : Nat)
  | int (n : Nat)
  | arr
  | obj
  deriving DecidableEq, Repr

def readString : JsonVal → Option Nat
  | .str n => some n
  | .int n => some n
  | _ => none

def readScalar : JsonVal → Option Nat
  | .str n => some n
  | .int n => some n
  | _ => none

inductive Seg where
  | same
  | below
  | beside
  deriving DecidableEq, Repr

def underPrefix : Seg → Bool
  | .same => true
  | .below => true
  | .beside => false

structure Policy where
  warn : Nat
  forbid : Nat
  remove : Nat
  deriving DecidableEq, Repr

def policyOk (p : Policy) : Bool := p.warn ≤ p.forbid && p.forbid ≤ p.remove

inductive CommentAt where
  | line
  | tail
  deriving DecidableEq, Repr

def commentOk (_at : CommentAt) (nul : Bool) : Bool := !nul

inductive Season where
  | winter
  | summer
  deriving DecidableEq, Repr

def posixOffset (std dst : Int) : Season → Int
  | .winter => std
  | .summer => dst

inductive Byte where
  | plain
  | newline
  | del
  | c1
  | bidi
  | bad
  | replaced
  deriving DecidableEq, Repr

def reportByte (oneLine : Bool) : Byte → Byte
  | .plain => .plain
  | .newline => if oneLine then .replaced else .newline
  | .del => .replaced
  | .c1 => .replaced
  | .bidi => .replaced
  | .bad => .replaced
  | .replaced => .replaced

def report (oneLine : Bool) (bs : List Byte) : List Byte := bs.map (reportByte oneLine)

def runsJson (fields : List Byte) : List Byte := report false fields

def lifecycleJson (fields : List Byte) : List Byte := report false fields

inductive KeyByte where
  | plain
  | eq
  | nl
  | nul
  | esc
  deriving DecidableEq, Repr

def keyField (bs : List KeyByte) : List KeyByte :=
  bs.flatMap fun b => match b with
    | .plain => [.plain]
    | .eq => [.esc, .eq]
    | .nl => [.esc, .nl]
    | .nul => [.esc, .nul]
    | .esc => [.esc, .esc]

def moduleLine (name path : List KeyByte) : List KeyByte :=
  keyField name ++ [.eq] ++ keyField path ++ [.nl]

def unescapedEqs : List KeyByte → Nat
  | [] => 0
  | .esc :: _ :: rest => unescapedEqs rest
  | .esc :: [] => 0
  | .eq :: rest => unescapedEqs rest + 1
  | _ :: rest => unescapedEqs rest

structure Metrics where
  logs : Nat
  bytes : Nat
  prune : Nat
  deriving DecidableEq, Repr

def renderMetrics (m : Metrics) : List Nat := [m.logs, m.bytes, m.prune]

def parseMetrics : List Nat → Option Metrics
  | [l, b, p] => some ⟨l, b, p⟩
  | _ => none

inductive GzByte where
  | magic1
  | magic2
  | deflate
  | other
  deriving DecidableEq, Repr

def gzipHeader : List GzByte → Bool
  | .magic1 :: .magic2 :: .deflate :: _ => true
  | _ => false

def dateBound (day : Nat) (isUntil : Bool) : Nat :=
  day * 86400 + (if isUntil then 86399 else 0)

theorem fuzz_step_is_safe : fuzzMode = .safe := by
  decide

theorem fuzz_step_is_bounded : 0 < fuzzLimit ∧ fuzzLimit ≤ 1000000 := by
  decide

theorem corpus_then_empty_replayed : replay [1, 2] = [1, 2, 0] ∧ replay [] = [0] := by
  decide

theorem scratch_gate_stays_inside (nul absolute : Bool) (x y z : Part) :
    gate ⟨nul, absolute, [x, y, z]⟩ = true → leaves ⟨nul, absolute, [x, y, z]⟩ = false := by
  cases nul <;> cases absolute <;> cases x <;> cases y <;> cases z <;> decide

theorem scratch_gate_refuses_link (x y z : Part) :
    hasLink [x, y, z] = true → gate ⟨false, false, [x, y, z]⟩ = false := by
  cases x <;> cases y <;> cases z <;> decide

theorem record_needs_every_field (a b c d e : Tok) :
    recordOk [a, b, c, d, e] = true →
    (scanRecord [a, b, c, d, e] {}).host = true ∧ (scanRecord [a, b, c, d, e] {}).time = true := by
  intro h
  simp only [recordOk, Bool.and_eq_true, Bool.not_eq_true'] at h
  exact ⟨h.1.2, h.2⟩

theorem record_first_empty_refuses (a b c d : Tok) :
    recordOk (.emptyUser :: [a, b, c, d]) = false := by
  simp [recordOk, scanRecord]

theorem scalar_of_string_is_raw (n : Nat) :
    readScalar (.str n) = readString (.str n) ∧ readString (.int n) = none := by
  exact ⟨rfl, rfl⟩

theorem under_prefix_keeps_boundary (s : Seg) :
    underPrefix s = true → s ≠ .beside := by
  cases s <;> decide

theorem policy_order_holds (p : Policy) :
    policyOk p = true → p.warn ≤ p.remove := by
  intro h
  simp [policyOk] at h
  exact Nat.le_trans h.1 h.2

theorem policy_refuses_nul_comment (c : CommentAt) :
    commentOk c true = false := by
  cases c <;> decide

theorem posix_offset_is_std_or_dst (std dst : Int) (s : Season) :
    posixOffset std dst s = std ∨ posixOffset std dst s = dst := by
  cases s <;> simp [posixOffset]

theorem utf8_rewrite_is_idempotent (l : Bool) (x y z : Byte) :
    report l (report l [x, y, z]) = report l [x, y, z] := by
  have idem : ∀ b, reportByte l (reportByte l b) = reportByte l b := by
    intro b
    cases l <;> cases b <;> rfl
  simp [report, idem]

theorem one_line_drops_breaks (x y z : Byte) :
    (report true [x, y, z]).contains .newline = false := by
  cases x <;> cases y <;> cases z <;> decide

theorem runs_json_drops_controls (x y z : Byte) :
    (runsJson [x, y, z]).contains .del = false ∧
    (runsJson [x, y, z]).contains .c1 = false ∧
    (runsJson [x, y, z]).contains .bidi = false := by
  cases x <;> cases y <;> cases z <;> decide

theorem lifecycle_json_drops_controls (x y z : Byte) :
    (lifecycleJson [x, y, z]).contains .del = false ∧
    (lifecycleJson [x, y, z]).contains .c1 = false ∧
    (lifecycleJson [x, y, z]).contains .bidi = false := by
  cases x <;> cases y <;> cases z <;> decide

theorem bundle_key_separates_fields (a b c d : KeyByte) :
    unescapedEqs (moduleLine [a, b] [c, d]) = 1 := by
  cases a <;> cases b <;> cases c <;> cases d <;> decide

theorem metrics_render_round_trips (m : Metrics) :
    parseMetrics (renderMetrics m) = some m := by
  rfl

theorem gzip_member_needs_header (x y z : GzByte) :
    gzipHeader [x, y, z] = true → x = .magic1 ∧ y = .magic2 ∧ z = .deflate := by
  cases x <;> cases y <;> cases z <;> decide

theorem date_bound_since_before_until (day : Nat) :
    dateBound day false ≤ dateBound day true := by
  simp [dateBound]
