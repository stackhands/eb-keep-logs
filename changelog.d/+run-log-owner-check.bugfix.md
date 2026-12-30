`run` empties an existing `NAME.stdout.log` only when the caller owns it and it has one name. Before, a file of another account, or a hard link to one, in a shared log directory was truncated.
