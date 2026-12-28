<!-- claude-projects-attribution: {"github_login":"mtdowling"} -->

An edit now checks again only the functions it can change. A module is still checked as a unit, but each top-level function with a written signature keeps a record of its check, and the next check restores it when nothing it read has changed.

This is the `incr-declarations` phase of `specs/todo/compiler/incremental-core.md`, with `incr-query-kinds` and `incr-mapped-file`.

## What changes

- **Per-function checks.** `check/outline.nupp` works out what each function can see from the file's text. `check/bodies.nupp` records what its check found and restores it later. A function that reported something, registers a saved type or reads something no record can hold is checked every time.
- **Facts apart from signatures.** A caller that read only a function's signature keeps its result when the function starts to allocate. A caller that asked whether it allocates is checked again.
- **Exported signatures must be written.** A body that would decide an exported function's type is now an error.
- **Records on disk.** Each module's check record is stored by itself, so an edit writes the records that changed.
- **Query kinds in their own files**, under `src/nupp/compiler/queries/kinds/`, with the numbering and dispatch generated from them.
- **Files mapped read-only** in the runtime. Nothing uses this yet; the disk cache will.
- **Library interfaces.** A packaged compiler checks against stored interfaces of its own library instead of checking the source again.

## Limits

- The order in which the modules of one import cycle are checked can still decide what a check finds, as before.
- Windows neither writes nor reads the stored library interfaces.

## One-way doors

- `NUPP_NO_LIBRARY_INTERFACES` checks the compiler's library from source instead of from its stored interfaces. It is there for debugging and can be removed.

## Tests

RESULTS
