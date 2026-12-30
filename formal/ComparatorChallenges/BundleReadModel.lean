/-
  Data invariants for cmdTestCompare in src/test_bundle.zig.
  A difference is reported after both bundles have been read.
-/

def report (readA : Bool) (readB : Bool) : Bool :=
  readA && readB
