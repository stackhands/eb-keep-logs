---- MODULE UsedPrefix ----
\* Models underPrefix and cmdUsed in src/used.zig.
EXTENDS Naturals

CONSTANT CountNeighbour
CONSTANT IgnoreHits

VARIABLES step, hits, code

vars == <<step, hits, code>>

Init ==
    /\ step = "scan"
    /\ hits = 0
    /\ code = 0

Child ==
    /\ step = "scan"
    /\ step' = "neighbour"
    /\ hits' = 1
    /\ UNCHANGED code

Neighbour ==
    /\ step = "neighbour"
    /\ step' = "exit"
    /\ hits' = IF CountNeighbour THEN hits + 1 ELSE hits
    /\ UNCHANGED code

Exit ==
    /\ step = "exit"
    /\ step' = "done"
    /\ hits' = hits
    /\ code' = IF IgnoreHits THEN 0 ELSE IF hits > 0 THEN 2 ELSE 0

Idle == UNCHANGED vars

Next == Child \/ Neighbour \/ Exit \/ Idle

Spec == Init /\ [][Next]_vars

NeighbourOut == hits <= 1
RequireNone == step /= "done" \/ (hits > 0 => code = 2)
====
