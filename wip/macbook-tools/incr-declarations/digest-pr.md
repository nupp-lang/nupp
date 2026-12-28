<!-- claude-projects-attribution: {"github_login":"mtdowling"} -->

A compiler build whose modules are lowered by parallel workers left every module's interface digest empty in its pieces, while a serial build filled it in. A suspended frame names its module by that digest, so the two builds of the same sources gave different bytes. When one fixpoint stage fell back to the serial compiler, fixpoint failed although nothing was wrong.

Each worker already computed the digest for its piece keys but did not put it on the module it lowered. It now does, for a cold catalog and for a kept one, and the digest travels with a module that is lowered on another lane than the one that checked it. Both builds read an interface that does not encode as the empty string, through one function.

`tests/core/guests/incremental.lua` already compared worker builds with serial ones byte for byte, but nothing ran it. The nightly Linux run now does, through `projectfixpointtest`. `NUPP_GUEST_REBUILDS=1` runs it anywhere. It takes about four minutes, so pull requests skip it.

## Tests

On macOS arm64:

- `incremental.lua` failed all 8 of its comparisons with a clean serial build on a compiler without this fix. All 8 pass with it.
- `projectfixpointtest`, `parallelchecktest`, `corepiecetest` and `incrementaltest` pass (95 tests, run again after the merge), as does the new nightly case, run before it.
- With `main` at d43cf63da merged in, `nupp fixpoint --runtime core` passes: stage 3 rebuilds stage 2 byte for byte.

Not run on Linux or Windows.
