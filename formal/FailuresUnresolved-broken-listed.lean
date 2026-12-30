inductive Outcome where
  | success
  | failed
  | unknown
  deriving DecidableEq, Repr

structure Seen where
  target : Nat
  name : Nat
  outcome : Outcome
  deriving DecidableEq, Repr

def samePair (a b : Seen) : Bool := a.target == b.target && a.name == b.name

def note (held : List (Nat × Seen)) (index : Nat) (s : Seen) : List (Nat × Seen) :=
  match s.outcome with
  | .failed => held.filter (fun e => !samePair e.2 s) ++ [(index, s)]
  | .success => held.filter (fun e => !samePair e.2 s)
  | .unknown => held.filter (fun e => !samePair e.2 s)

def track (builds : List Seen) : List (Nat × Seen) :=
  builds.zipIdx.foldl (fun acc p => note acc p.2 p.1) []

def rows (builds : List Seen) : List Nat :=
  (track builds).map (·.1)

def pairs (builds : List Seen) : List (Nat × Nat) :=
  (track builds).map (fun e => (e.2.target, e.2.name))

def distinctPairs : List (Nat × Nat) → Bool
  | [] => true
  | p :: rest => !rest.contains p && distinctPairs rest

def ascending : List Nat → Bool
  | [] => true
  | [_] => true
  | a :: b :: rest => decide (a < b) && ascending (b :: rest)

def laterOf (builds : List Seen) (index : Nat) (s : Seen) : List Seen :=
  (builds.drop (index + 1)).filter (fun l => l.target == s.target && l.name == s.name)

def noLaterSuccess (builds : List Seen) : Bool :=
  (track builds).all (fun e => (laterOf builds e.1 e.2).all (fun l => l.outcome != .success))

def latestFailure (builds : List Seen) : Bool :=
  (track builds).all (fun e =>
    e.2.outcome == .failed && (laterOf builds e.1 e.2).all (fun l => l.outcome != .failed))

def expected (builds : List Seen) : List Nat :=
  builds.zipIdx.filterMap (fun p =>
    if p.1.outcome == .failed && (laterOf builds p.2 p.1).all (fun l => l.outcome == .unknown)
    then some p.2 else none)

def sample : List Seen :=
  [⟨1, 1, .failed⟩, ⟨1, 2, .failed⟩, ⟨2, 1, .failed⟩, ⟨1, 1, .failed⟩,
   ⟨1, 2, .success⟩, ⟨2, 1, .unknown⟩, ⟨0, 1, .failed⟩, ⟨1, 3, .success⟩, ⟨1, 3, .failed⟩]

def everyBuild : List Seen :=
  [0, 1].flatMap (fun t => [Outcome.success, .failed, .unknown].map (fun o => ⟨t, 0, o⟩))

def histories : Nat → List (List Seen)
  | 0 => [[]]
  | k + 1 => (histories k).flatMap (fun h => everyBuild.map (fun s => s :: h))

def small : List (List Seen) := sample :: histories 2

theorem one_row_per_pair :
    small.all (fun h => distinctPairs (pairs h)) = true := by
  decide

theorem no_row_has_a_later_success :
    small.all noLaterSuccess = true := by
  decide

theorem row_is_the_latest_failure :
    small.all latestFailure = true := by
  decide

theorem rows_keep_walk_order :
    small.all (fun h => ascending (rows h)) = true := by
  decide

theorem every_open_failure_is_listed :
    small.all (fun h => rows h == expected h) = true := by
  decide

theorem sample_lists_its_open_failures :
    rows sample = [2, 3, 6, 8] := by
  decide
