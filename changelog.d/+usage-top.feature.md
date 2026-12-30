`usage --top N` lists at most N installed modules with at least one hit, most hits first.
Equal hit counts keep the Name/Version order of the full listing.
`--since` still chooses which records count, and `--top` with `--unused` is refused.
With `--active`, each row is one `Name/Version` line.
Without `--active`, each row is `active Name/Version hits=N last=EPOCH`.
`--json` prints one document with `kind` `usage-top`, `selection` `top` and `top`.
`lifecycle` refuses that document as a usage report.
The command only reads.
N is an integer from 1 to 65535.
