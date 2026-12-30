/-
  Data invariants for scanBracketStatus in src/pending.zig.
-/

inductive Status where
  | space
  | failed
  | rebuild
  | installed
  deriving DecidableEq

def toBuild (s : Status) : Bool :=
  match s with
  | .space => true
  | .failed => true
  | .rebuild => true
  | .installed => false

theorem an_installed_mark_is_not_to_build :
    toBuild .installed = false := by
  decide

theorem a_failed_mark_is_to_build :
    toBuild .failed = true := by
  decide
