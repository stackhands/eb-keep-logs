`rotate` records a run that a process has open for writing by reading one directory entry at a time.
Each run is recorded once.
A descriptor whose mode has the owner write bit clear stays out of that list.
A process that exits while its descriptor directory is listed ends only that process.
