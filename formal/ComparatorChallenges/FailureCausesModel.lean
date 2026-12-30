/-
  Data invariants for groupCauses and emitCauses in src/why.zig.
-/

structure Failed where
  step : Nat
  line : Nat
  deriving DecidableEq

structure Cause where
  key : Failed
  count : Nat
  deriving DecidableEq

def addCause (groups : List Cause) (build : Failed) : List Cause :=
  match groups with
  | [] => [⟨build, 1⟩]
  | ⟨key, count⟩ :: rest =>
      if key == build then ⟨key, count + 1⟩ :: rest
      else ⟨key, count⟩ :: addCause rest build

def groupCauses (builds : List Failed) : List Cause :=
  builds.foldl addCause []

def sumCounts : List Cause → Nat
  | [] => 0
  | ⟨_, count⟩ :: rest => count + sumCounts rest

def builds : List Failed :=
  [⟨1, 7⟩, ⟨1, 7⟩, ⟨2, 4⟩, ⟨1, 9⟩]

def groups : List Nat :=
  (groupCauses builds).map (·.count)
