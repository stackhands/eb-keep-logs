`failures --unresolved` lists the latest failed build of each `NAME` and target when no later build of that `NAME` and target succeeded.
A later build with an unknown outcome leaves the failure open.
The same `--package`, `--target`, `--since` and `--until` filters choose which builds it reads.
The rows keep the order of `failures`: oldest run first, then target, then `NAME`.
`--json` prints that listing as one document with `schema_version` 1.
`--unresolved` together with `--causes` is refused.
The command only reads.
