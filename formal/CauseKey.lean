/-
  Data invariants for visible, dropSessionHead, dropTook, dropReportAt, clip, causeLine and groupCauses in src/why.zig.
-/

set_option maxRecDepth 20000

abbrev Byte := Nat

def byte (c : Char) : Byte :=
  c.toNat

def decode (s : String) : List Byte :=
  s.toList.map byte

def isDigit (b : Byte) : Bool :=
  Nat.ble (byte '0') b && Nat.ble b (byte '9')

def isAlpha (b : Byte) : Bool :=
  (Nat.ble (byte 'A') b && Nat.ble b (byte 'Z')) || (Nat.ble (byte 'a') b && Nat.ble b (byte 'z'))

def isAlnum (b : Byte) : Bool :=
  isDigit b || isAlpha b

def startsWith (xs pat : List Byte) : Bool :=
  pat.isPrefixOf xs

def endsWith (xs suf : List Byte) : Bool :=
  Nat.ble suf.length xs.length && suf.isPrefixOf (xs.drop (xs.length - suf.length))

def slice (xs : List Byte) (start stop : Nat) : List Byte :=
  (xs.drop start).take (stop - start)

def isNumber (xs : List Byte) : Bool :=
  !xs.isEmpty && xs.all isDigit

def findScalar : List Byte → Byte → Option Nat
  | [], _ => none
  | c :: rest, b => if c == b then some 0 else (findScalar rest b).map (· + 1)

def findScalarFrom (xs : List Byte) (start : Nat) (b : Byte) : Option Nat :=
  match findScalar (xs.drop start) b with
  | none => none
  | some i => some (i + start)

def findFrom (xs pat : List Byte) (start : Nat) : Option Nat :=
  let rec go : Nat → Nat → Option Nat
    | 0, _ => none
    | fuel + 1, i => if pat.isPrefixOf (xs.drop i) then some i else go fuel (i + 1)
  go (xs.length + 1 - start) start

def findLast (xs pat : List Byte) : Option Nat :=
  let rec go : Nat → Option Nat
    | 0 => if pat.isPrefixOf xs then some 0 else none
    | i + 1 => if pat.isPrefixOf (xs.drop (i + 1)) then some (i + 1) else go i
  go xs.length

def skipCsi : List Byte → Option (List Byte)
  | [] => none
  | b :: rest =>
      if isDigit b || b == byte ';' then skipCsi rest
      else if isAlpha b then some rest
      else none

def visibleGo : List Byte → Nat → List Byte
  | [], _ => []
  | _, 0 => []
  | 27 :: 91 :: rest, fuel + 1 =>
      match skipCsi rest with
      | some rest' => visibleGo rest' fuel
      | none => 27 :: visibleGo (91 :: rest) fuel
  | b :: rest, fuel + 1 => b :: visibleGo rest fuel

def visible (line : List Byte) : List Byte :=
  visibleGo line line.length

def isLogLevel (s : List Byte) : Bool :=
  s == decode "DEBUG" || s == decode "INFO" || s == decode "WARNING" || s == decode "ERROR" || s == decode "CRITICAL"

def dropSessionHead (text : List Byte) : List Byte :=
  let mark := decode "== "
  if !startsWith text mark then text
  else
    let rest := text.drop mark.length
    if rest.length < 24 then text
    else if rest[10]? != some (byte ' ') || rest[23]? != some (byte ' ') then text
    else if rest[4]? != some (byte '-') || rest[7]? != some (byte '-') then text
    else if !isNumber (slice rest 0 4) || !isNumber (slice rest 5 7) || !isNumber (slice rest 8 10) then text
    else if rest[13]? != some (byte ':') || rest[16]? != some (byte ':') || rest[19]? != some (byte ',') then text
    else if !isNumber (slice rest 11 13) || !isNumber (slice rest 14 16) || !isNumber (slice rest 17 19) || !isNumber (slice rest 20 23) then text
    else
      let tail := rest.drop 24
      match findScalar tail (byte ' ') with
      | none => text
      | some locEnd =>
          if locEnd == 0 then text
          else if findScalar (slice tail 0 locEnd) (byte ':') == none then text
          else
            let levelFrom := locEnd + 1
            if Nat.ble tail.length levelFrom then text
            else
              match findScalarFrom tail levelFrom (byte ' ') with
              | none => text
              | some levelEnd =>
                  if !isLogLevel (slice tail levelFrom levelEnd) then text
                  else tail.drop (levelEnd + 1)

def durationScale (unit : List Byte) : Option Nat :=
  if startsWith unit (decode "day") then some 86400
  else if startsWith unit (decode "hour") then some 3600
  else if startsWith unit (decode "min") then some 60
  else if startsWith unit (decode "sec") then some 1
  else none

def parseNat (xs : List Byte) : Nat :=
  xs.foldl (fun n c => n * 10 + (c - 48)) 0

structure Dur where
  first : Bool := true
  lt : Bool := false
  failed : Bool := false
  any : Bool := false
  expectNum : Bool := true
  inTok : Bool := false
  tokLong : Bool := false
  total : Nat := 0
  pending : Nat := 0
  tok : List Byte := []

def finishTok (d : Dur) : Dur :=
  let d := { d with inTok := false }
  if d.failed then d
  else if d.expectNum then
    if d.tokLong || !isNumber d.tok then { d with failed := true }
    else { d with pending := parseNat d.tok, expectNum := false }
  else
    match durationScale d.tok with
    | none => { d with failed := true }
    | some scale => { d with total := d.total + d.pending * scale, any := true, expectNum := true }

def durByte (d : Dur) (c : Byte) : Dur :=
  if d.lt || d.failed then d
  else
    let d := if d.first then { d with first := false, lt := c == byte '<' } else d
    if d.lt then d
    else if c == byte ' ' then
      if d.inTok then finishTok d else d
    else
      let d := if d.inTok then d else { d with inTok := true, tok := [], tokLong := false }
      if Nat.blt d.tok.length 20 then { d with tok := d.tok ++ [c] } else { d with tokLong := true }

def foldDur (d : Dur) : List Byte → Dur
  | [] => d
  | c :: cs => foldDur (durByte d c) cs

def durClose (d : Dur) : Option Nat :=
  if d.lt then some 0
  else
    let d := if d.inTok then finishTok d else d
    if d.failed || !d.expectNum || !d.any then none else some d.total

def tookSeconds (entry : List Byte) : Option Nat :=
  match findLast entry (decode "(took ") with
  | none => none
  | some idx =>
      match findScalarFrom entry (idx + 6) (byte ')') with
      | none => none
      | some end_ => durClose (foldDur {} (slice entry (idx + 6) end_))

def dropTook (text : List Byte) : List Byte :=
  match findLast text (decode " (took ") with
  | none => text
  | some idx =>
      if !endsWith text [byte ')'] then text
      else
        let dur := text.drop idx
        match findFrom dur (decode "(took ") 0 with
        | none => text
        | some rel =>
            match findScalarFrom dur (rel + 6) (byte ')') with
            | none => text
            | some end_ =>
                if end_ + 1 != dur.length then text
                else if tookSeconds dur == none then text
                else text.take idx

def isIdent : List Byte → Bool
  | [] => false
  | c :: cs => (isAlpha c || c == byte '_') && cs.all fun d => isAlnum d || d == byte '_'

def isReportSite (inner : List Byte) : Bool :=
  match findFrom inner (decode " in ") 0 with
  | none => false
  | some mid =>
      let file := inner.take mid
      let func := inner.drop (mid + 4)
      !file.isEmpty && findFrom file (decode ".py") 0 != none && findScalar file (byte ' ') == none && isIdent func

def dropReportAt (text : List Byte) : List Byte :=
  if !endsWith text [byte ')'] then text
  else
    match findLast text (decode " (at ") with
    | none => text
    | some idx =>
        let inner := (text.drop (idx + 5)).dropLast
        if !isReportSite inner then text else text.take idx

def lineLimit : Nat := 400

def clipBack (line : List Byte) : Nat → List Byte
  | 0 => []
  | end_ + 1 =>
      match line[end_ + 1]? with
      | some b => if b &&& 192 == 128 then clipBack line end_ else line.take (end_ + 1)
      | none => line.take (end_ + 1)

def clip (line : List Byte) : List Byte :=
  if Nat.ble line.length lineLimit then line else clipBack line lineLimit

def causeLine (raw : List Byte) : List Byte :=
  let text := dropSessionHead (visible raw)
  let withoutReport := dropReportAt text
  let withoutTook := dropTook withoutReport
  let peeled := if withoutReport.length == text.length then dropReportAt withoutTook else withoutTook
  clip peeled

def want : List Byte :=
  decode "EasyBuild encountered an error: shell command 'make ...' failed with exit code 2 in build step for hello.eb"

def early : List Byte :=
  decode "== 2026-11-17 04:09:25,758 build_log.py:233 ERROR EasyBuild encountered an error: shell command 'make ...' failed with exit code 2 in build step for hello.eb (at easybuild/framework/easyblock.py:5266 in run_all_steps)"

def later : List Byte :=
  decode "== 2026-12-01 01:02:03,100 build_log.py:240 ERROR EasyBuild encountered an error: shell command 'make ...' failed with exit code 2 in build step for hello.eb (took 48 secs) (at easybuild/framework/easyblock.py:5300 in run_all_steps)"

def outer : List Byte :=
  decode "== 2026-12-01 01:02:03,100 build_log.py:240 ERROR EasyBuild encountered an error: shell command 'make ...' failed with exit code 2 in build step for hello.eb (at easybuild/framework/easyblock.py:5300 in run_all_steps) (took 9 secs)"

def red : List Byte :=
  [27, 91, byte '3', byte '1', byte 'm']

def boldRed : List Byte :=
  [27, 91, byte '1', byte ';', byte '3', byte '1', byte 'm']

def reset : List Byte :=
  [27, 91, byte '0', byte 'm']

def failedTook : List Byte :=
  decode "== FAILED: Installation ended unsuccessfully: shell command failed in build step (took 3 mins 6 secs)"

def failedWant : List Byte :=
  decode "== FAILED: Installation ended unsuccessfully: shell command failed in build step"

def qBody : List Byte :=
  List.replicate 420 (byte 'Q')

def near : List Byte :=
  decode "== 2026-11-17 04:09:25,758 a.py:1 ERROR EasyBuild encountered an error: " ++ qBody ++
    decode " (at easybuild/framework/easyblock.py:5266 in run_all_steps)"

def far : List Byte :=
  decode "== 2026-12-01 01:02:03,100 build_log.py:24000 ERROR EasyBuild encountered an error: " ++ qBody ++
    decode " (took 48 secs) (at easybuild/framework/easyblock.py:9 in run_all_steps)"

theorem same_failure_is_one_key :
    causeLine early = want ∧ causeLine later = want ∧ causeLine outer = want := by
  decide

theorem colour_does_not_change_the_key :
    causeLine (red ++ early ++ reset) = want ∧
      causeLine (boldRed ++ later ++ reset) = want ∧
      causeLine (red ++ failedTook ++ reset) = failedWant ∧
      causeLine (boldRed ++ failedTook ++ reset) = failedWant := by
  decide

theorem inner_took_stays :
    causeLine (decode "note (took 9 secs) (at home in the log)") =
      decode "note (took 9 secs) (at home in the log)" := by
  decide

theorem trailing_took_is_not_the_key :
    causeLine (decode "== FAILED: Installation ended unsuccessfully: Checksum verification failed in fetch step (took 9 secs)") =
      decode "== FAILED: Installation ended unsuccessfully: Checksum verification failed in fetch step" ∧
    causeLine (decode "Missing dependencies: libgreet/1.0 (no easyconfig file or existing module found) (took 12 secs)") =
      decode "Missing dependencies: libgreet/1.0 (no easyconfig file or existing module found)" ∧
    causeLine (decode "note (at home in the log)") = decode "note (at home in the log)" ∧
    causeLine (decode "src/hello.c:12: error: expected ';' before '}' token") =
      decode "src/hello.c:12: error: expected ';' before '}' token" := by
  decide

theorem find_last_keeps_the_last_match :
    findLast (decode "ababa") (decode "a") = some 4 := by
  decide

theorem last_duration_is_the_one_counted :
    tookSeconds (decode "(took 9 secs) then (took 7 secs)") = some 7 := by
  decide

theorem earlier_took_stays_in_the_key :
    causeLine (decode "note (took 1 sec) inside the failure (took 9 secs)") =
      decode "note (took 1 sec) inside the failure" := by
  decide

theorem earlier_at_does_not_hide_the_report_site :
    causeLine (decode "note (at home in the log) (at easybuild/framework/easyblock.py:1 in run_step)") =
      decode "note (at home in the log)" := by
  decide

theorem adjacent_marker_stays_in_the_key :
    causeLine (decode "note (took 1 sec) (took 9 secs)") =
      decode "note (took 1 sec)" ∧
    causeLine (decode "note (took 1 sec) (took 2 secs) (took 9 secs)") =
      decode "note (took 1 sec) (took 2 secs)" ∧
    causeLine (decode "note (at easybuild/framework/easyblock.py:1 in run_step) (at easybuild/framework/easyblock.py:2 in run_all_steps)") =
      decode "note (at easybuild/framework/easyblock.py:1 in run_step)" ∧
    causeLine (decode "note (took 1 sec) (at easybuild/framework/easyblock.py:1 in run_step) (took 9 secs)") =
      decode "note (took 1 sec)" ∧
    causeLine (decode "msg (at a.py:1 in f) (took 9 secs) (at b.py:2 in g)") =
      decode "msg (at a.py:1 in f)" := by
  decide

theorem long_lines_share_the_clipped_key :
    causeLine near = causeLine far ∧ (causeLine near).length = lineLimit := by
  native_decide

structure CauseKey where
  step : Option (List Byte)
  line : Option (List Byte)
  deriving DecidableEq

structure CauseGroup where
  count : Nat
  key : CauseKey
  deriving DecidableEq

def cmpBytes : List Byte → List Byte → Ordering
  | [], [] => .eq
  | [], _ :: _ => .lt
  | _ :: _, [] => .gt
  | a :: as, b :: bs => if a < b then .lt else if b < a then .gt else cmpBytes as bs

def cmpOpt (a b : Option (List Byte)) : Ordering :=
  match a, b with
  | none, none => .eq
  | none, some _ => .lt
  | some _, none => .gt
  | some x, some y => cmpBytes x y

def causeLess (a b : CauseGroup) : Bool :=
  if a.count != b.count then Nat.blt b.count a.count
  else
    match cmpOpt a.key.step b.key.step with
    | .lt => true
    | .gt => false
    | .eq => cmpOpt a.key.line b.key.line == .lt

def insertGroup (x : CauseGroup) : List CauseGroup → List CauseGroup
  | [] => [x]
  | y :: ys => if causeLess x y then x :: y :: ys else y :: insertGroup x ys

def sortGroups : List CauseGroup → List CauseGroup
  | [] => []
  | x :: xs => insertGroup x (sortGroups xs)

def addCause (groups : List CauseGroup) (build : CauseKey) : List CauseGroup :=
  match groups with
  | [] => [⟨1, build⟩]
  | ⟨count, key⟩ :: rest =>
      if key == build then ⟨count + 1, key⟩ :: rest
      else ⟨count, key⟩ :: addCause rest build

def groupCauses (builds : List CauseKey) : List CauseGroup :=
  sortGroups (builds.foldl addCause [])

def sample : List CauseKey :=
  [ ⟨some (decode "fetch"), some (decode "z")⟩
  , ⟨none, some (decode "m")⟩
  , ⟨some (decode "build"), some (decode "m")⟩
  , ⟨some (decode "fetch"), some (decode "z")⟩
  , ⟨some (decode "build"), some (decode "a")⟩
  , ⟨none, some (decode "a")⟩
  , ⟨none, some (decode "m")⟩
  , ⟨some (decode "build"), none⟩ ]

def expected : List CauseGroup :=
  [ ⟨2, ⟨none, some (decode "m")⟩⟩
  , ⟨2, ⟨some (decode "fetch"), some (decode "z")⟩⟩
  , ⟨1, ⟨none, some (decode "a")⟩⟩
  , ⟨1, ⟨some (decode "build"), none⟩⟩
  , ⟨1, ⟨some (decode "build"), some (decode "a")⟩⟩
  , ⟨1, ⟨some (decode "build"), some (decode "m")⟩⟩ ]

theorem equal_counts_follow_step_then_line :
    groupCauses sample = expected := by
  decide
