/-
  Data invariants for parseRecord in src/loads.zig.
-/

def isRecord (user module path host time : Bool) : Bool :=
  user && module && path && host && time
