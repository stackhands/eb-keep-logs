---- MODULE CauseKey ----
\* Models visible, dropSessionHead, dropTook, dropReportAt and clip in causeLine in src/why.zig.
EXTENDS Naturals

CONSTANT StripColour
CONSTANT ClipLast
CONSTANT KeepInnerTook
CONSTANT DropHead
CONSTANT DropTrailingTook
CONSTANT DropReport
CONSTANT BadType

VARIABLES pc, colour, innerTook, clipped, location, trailingTook, report

vars == <<pc, colour, innerTook, clipped, location, trailingTook, report>>

Init ==
    /\ pc = "raw"
    /\ colour = TRUE
    /\ innerTook = TRUE
    /\ clipped = FALSE
    /\ location = TRUE
    /\ trailingTook = TRUE
    /\ report = TRUE

Visible ==
    /\ pc = "raw"
    /\ pc' = IF BadType THEN "bogus" ELSE "head"
    /\ colour' = IF StripColour THEN FALSE ELSE colour
    /\ UNCHANGED <<innerTook, clipped, location, trailingTook, report>>

Head ==
    /\ pc = "head"
    /\ pc' = "drops"
    /\ location' = IF DropHead THEN FALSE ELSE location
    /\ UNCHANGED <<colour, innerTook, clipped, trailingTook, report>>

Drops ==
    /\ pc = "drops"
    /\ pc' = "clip"
    /\ innerTook' = IF KeepInnerTook THEN innerTook ELSE FALSE
    /\ trailingTook' = IF DropTrailingTook /\ ~colour THEN FALSE ELSE trailingTook
    /\ report' = IF DropReport THEN FALSE ELSE report
    /\ UNCHANGED <<colour, clipped, location>>

Clip ==
    /\ pc = "clip"
    /\ pc' = "done"
    /\ clipped' = TRUE
    /\ UNCHANGED <<colour, innerTook, location, trailingTook, report>>

ClipEarly ==
    /\ ClipLast = FALSE
    /\ pc = "raw"
    /\ pc' = "head"
    /\ clipped' = TRUE
    /\ UNCHANGED <<colour, innerTook, location, trailingTook, report>>

Done ==
    /\ pc = "done"
    /\ UNCHANGED vars

Next == Visible \/ Head \/ Drops \/ Clip \/ ClipEarly \/ Done

Spec == Init /\ [][Next]_vars

ColourBeforeDrops == pc \in {"drops", "clip", "done"} => colour = FALSE

InnerTookStays == innerTook = TRUE

ClipAfterDrops == clipped = TRUE => pc = "done"

SessionHeadLeftOff ==
    /\ pc \in {"drops", "clip", "done"} => location = FALSE
    /\ clipped = TRUE => location = FALSE

TrailingDurationLeftOff == pc = "done" => trailingTook = FALSE

ReportSiteLeftOff ==
    /\ pc \in {"clip", "done"} => report = FALSE
    /\ clipped = TRUE => report = FALSE

TypeOK ==
    /\ pc \in {"raw", "head", "drops", "clip", "done"}
    /\ colour \in BOOLEAN
    /\ innerTook \in BOOLEAN
    /\ clipped \in BOOLEAN
    /\ location \in BOOLEAN
    /\ trailingTook \in BOOLEAN
    /\ report \in BOOLEAN
====
