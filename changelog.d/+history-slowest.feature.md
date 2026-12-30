`history --slowest N` lists at most N kept builds of a package that recorded a duration, slowest first, with the duration EasyBuild recorded.
Equal durations keep the older kept build first.
The same `--target`, `--since`, `--until` and `--failed` filters choose which builds it ranks.
A count larger than the builds the filters kept that recorded a duration lists every one of those builds.
The command only reads.
`--json` prints that listing as one document with `schema_version` 1.
