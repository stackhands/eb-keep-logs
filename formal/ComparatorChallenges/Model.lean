/-
  Shared vocabulary for the fuzz input theorems.
  fuzzMode, fuzzLimit and replay model the fuzz step in build.zig.
  gate and leaves model staysInside in src/fuzz_scratch.zig.
  recordOk models parseRecord in src/loads.zig.
  readString and readScalar model readString and readScalar in src/json_walk.zig.
  underPrefix models underPrefix in src/used.zig.
  policyOk and commentOk model parsePolicy in src/lifecycle.zig.
  posixOffset models posixOffset in src/localtime.zig.
  report models utf8 and appendUtf8 in src/utf8_text.zig.
  runsJson models formatJson in src/runs.zig.
  lifecycleJson models formatJson in src/lifecycle.zig.
  moduleLine models modulesKey in src/test_bundle.zig.
  renderMetrics and parseMetrics model render and parse in src/metrics.zig.
  gzipHeader models gunzip in src/why.zig.
  dateBound models parseDateBound in src/why.zig.
-/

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
