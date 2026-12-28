<!-- claude-projects-attribution: {"github_login":"mtdowling"} -->

A body edit used to recheck every module that reads the edited one, because what a function's body proves was stored in the signature its callers read. This PR moves those facts out of the published signature, so an edit reaches only the modules that read what it changed.

It is most of the `incr-declarations` phase of `specs/todo/compiler/incremental-core.md`. The checking unit is still the module. Checking each body as its own query (`incr-bodies`), and the rest of `incr-signatures`, follow in the next PR.

## What changes

- **Signatures hold what is written.** A published signature comes from syntax and named signatures. What a body proves (that it never yields, never returns, or keeps its results) is a separate fact with its own cutoff.
- **Typing is apart from effects.** `typedModule` types a module, and `checkModule` works out effects from it. When only a callee's effects change, its callers keep their types and only the effects are worked out again.
- **Reads are tracked per declaration.** A module is rechecked only when a declaration it can see changes.
- **A warm check is compared with a fresh one.** `tests/compiler/checks/warmcheck.nupp` makes random edits to small projects and compares diagnostics and stored records after each.

## Behavior changes

- **NUPP2163** (new): an exported function or method that yields must write `yields(...) resumes(...)`.
- A call written above an exported `@unsafe` function's declaration now needs `@unsafe`, as one below it did.
- An inline method marked `@unsafe` now needs `@unsafe` at each call. The mark was accepted and ignored.
- A snapshot policy's `prepare` may again loop over an untyped value, sort a list of them, or format one with `%s`. Main refuses these with NUPP2836 since #1097, because the checker judged the functions it writes for them as if the author had called them.

## Cost

Checking the compiler's own source peaks at 2.64 GB. Main at #1105 peaked at 2.44 to 2.50 GB, but that is before #1097, so part of the difference may not be this PR's. Main at a newer commit is still to be measured.

## Tests

On macOS arm64, with main at e08d997cc merged in:

- The compiler builds and `nupp check` passes.
- 2,409 tests pass and none fail in the syntax, checker, project, types and semantics suites. One of the 2,410 was not executed.
- The warm check passes: 29 projects with 6 edits each.
- The last commit only widens the snapshot fix. After it I rebuilt and reran `nupp check`, `snapshotpolicytest` and `annotationtest` (84 tests), and all pass.

Still to do:

- Run the warm check with each of the stale checks of #808 put back, on this code. The spec's tasks stay unticked until then.
- Record the warm check's time in three CI runs.
- Run on Linux and Windows.
- Fixpoint, which runs on main after the merge.
