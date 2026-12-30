/-
  Data invariants for execMatches and scanOne in src/runs.zig.
-/

inductive Hit where
  | full
  | base
  | other
  | link
  deriving DecidableEq

def kept (h : Hit) : Bool :=
  match h with
  | .full => true
  | .base => true
  | .other => false
  | .link => false

theorem basename_matches :
    kept .base = true := by
  decide

theorem another_name_does_not :
    kept .other = false := by
  decide

theorem a_link_record_is_skipped :
    kept .link = false := by
  decide
