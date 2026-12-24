---- MODULE ModulercEmit ----
\* Models escapeLua before the comment write in formatModulerc in src/lifecycle.zig.
EXTENDS Naturals

CONSTANT EmitRaw

VARIABLES phase, escaped, emitted

vars == <<phase, escaped, emitted>>

Init ==
    /\ phase = "raw"
    /\ escaped = FALSE
    /\ emitted = FALSE

Escape ==
    /\ phase = "raw"
    /\ phase' = "escaped"
    /\ escaped' = TRUE
    /\ UNCHANGED emitted

Emit ==
    /\ \/ /\ phase = "escaped"
          /\ escaped' = escaped
       \/ /\ EmitRaw
          /\ phase = "raw"
          /\ escaped' = FALSE
    /\ phase' = "done"
    /\ emitted' = TRUE

Done == UNCHANGED vars

Next == Escape \/ Emit \/ Done

Spec == Init /\ [][Next]_vars

CommentIsEscaped == emitted => escaped
====
