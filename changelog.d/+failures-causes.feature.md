`failures --causes` groups failed builds by the EasyBuild step and the error line.
Each group is printed with its count, the most frequent cause first.
The cause key leaves off ANSI colour, a session-log time and logger location, a trailing ` (took DURATION)`, and a trailing ` (at FILE in FUNCTION)` that only names where EasyBuild reported the error.
A ` (took DURATION)` that is followed by more of the failure stays.
What remains of the full error line is clipped as `why` clips a line.
`--json` prints that grouping as one document.
The command only reads.
