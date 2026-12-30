/-
  Data invariants for underPrefix in src/used.zig.
-/

inductive Place where
  | exact
  | child
  | neighbour
  | slashed
  deriving DecidableEq

def underPrefix (p : Place) : Bool :=
  match p with
  | .exact => true
  | .child => true
  | .neighbour => false
  | .slashed => true

theorem a_trailing_slash_still_matches :
    underPrefix .slashed = true := by
  decide

theorem a_neighbour_prefix_is_outside :
    underPrefix .neighbour = false := by
  decide
