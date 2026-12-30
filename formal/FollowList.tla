---- MODULE FollowList ----
\* Models followLists in src/main.zig.
EXTENDS Naturals

CONSTANTS Names, ListName, FollowLink, Rescan, BadType, OpenAbsent

VARIABLES pc, entries, found, listings, opened

vars == <<pc, entries, found, listings, opened>>

Kinds == {"absent", "regular", "link", "dir"}

ScanResult(e) ==
    IF e[ListName] = "regular" THEN "regular" ELSE "absent"

Init ==
    /\ pc = "lookup"
    /\ entries \in [Names -> Kinds]
    /\ found = "absent"
    /\ listings = 0
    /\ opened = FALSE

Lookup ==
    /\ pc = "lookup"
    /\ LET kind == entries[ListName]
           opens == \/ kind = "regular"
                    \/ FollowLink /\ kind = "link"
                    \/ OpenAbsent /\ kind = "absent"
       IN /\ pc' = IF BadType THEN "bogus" ELSE IF opens THEN "open" ELSE "done"
          /\ listings' = IF Rescan THEN 1 ELSE 0
          /\ opened' = FALSE
          /\ UNCHANGED <<entries, found>>

Open ==
    /\ pc = "open"
    /\ pc' = "done"
    /\ opened' = TRUE
    /\ found' =
        IF FollowLink /\ entries[ListName] = "link" THEN "regular"
        ELSE IF entries[ListName] = "regular" THEN "regular"
        ELSE "absent"
    /\ UNCHANGED <<entries, listings>>

Done ==
    /\ pc = "done"
    /\ UNCHANGED vars

Next ==
    \/ Lookup
    \/ Open
    \/ Done

Spec == Init /\ [][Next]_vars

NoListing == listings = 0

OnlyRegularList ==
    pc = "done" => found = ScanResult(entries)

NoOpenOfOther ==
    opened => entries[ListName] = "regular" \/ (FollowLink /\ entries[ListName] = "link")

TypeOK ==
    /\ pc \in {"lookup", "open", "done"}
    /\ entries \in [Names -> Kinds]
    /\ found \in Kinds
    /\ opened \in BOOLEAN
====
