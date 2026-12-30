---- MODULE ReportUtf8 ----
\* Models emit in src/utf8_text.zig.
\* With one_line false, a control byte, DEL and a byte that is not UTF-8 stay out of the output.
EXTENDS Naturals

CONSTANT CopyBad, CopyControl, CopyDelete

VARIABLES i, out, done

vars == <<i, out, done>>

Init ==
    /\ i = 0
    /\ out = 0
    /\ done = FALSE

Emit ==
    /\ done = FALSE
    /\ i < 3
    /\ out' = IF i = 2 /\ CopyBad THEN out + 255
               ELSE IF i = 0 /\ CopyControl THEN out + 1
               ELSE IF i = 1 /\ CopyDelete THEN out + 127
               ELSE IF i = 2 THEN out + 1
               ELSE out
    /\ done' = (i + 1 = 3)
    /\ i' = i + 1

Idle == UNCHANGED vars

Next == Emit \/ Idle

Spec == Init /\ [][Next]_vars

NoRawBad == out < 255
NoRawControl == i = 1 => out = 0
NoRawDelete == i = 2 => out = 0
====
