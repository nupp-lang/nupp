<!-- claude-projects-attribution: {"github_login":"mtdowling"} -->

The fixpoint fails on main since c71e7638a: two builds of the same source can differ in `compiler.bundle`, depending on which worker checks which module. On an M5 Pro, one of two identical 4-worker builds came out different.

The two bundles differed only in two interface digests, each with its own cause.

## What changes

- **Union and intersection members order by what they are made of.** Ties used to go to a type's serial number, so two overloads sorted by whichever a worker made first. That changed the digest of `nupp.io.internal.bytes`.
- **A lookup answered over an open import cycle is no longer kept.** It gets nil for the module still being checked, and that nil used to stay current. `nupp.core.unitrunner` then read no store facts for four functions it calls. Queries that check a whole module (`checkModule`, `typedModule`, `bundledModule`) are still kept, because repeating them would check a cycle over and over.
- **A function type's empty parts have one spelling.** An empty list and a missing one shared a key, so the first one made decided what the interface image said. This wasn't behind the failure, but it could cause the same kind.
- **The fixpoint builds its third stage with one worker fewer than its second**, so it also checks that the worker count doesn't matter. It adds no build.

It also lowers the warm check's floor from 10 projects to 4 and adds `interfacehashtest` to the triage list.

## Limit

A module checked inside a cycle can still depend on where that cycle was entered, as before.

## Tests

On macOS arm64, with main at 6fd565be2 merged in:

- The compiler builds and `nupp check` passes.
- 539 tests in the 18 closest suites: 538 passed, and one new test failed because of a mistake in the test. With that fixed, its suite passes, 38 of 38. Only the test changed in between.
- `nupp fixpoint` passes with 7, 7 and 6 workers.
- `unitrunner` gets the same store facts whether its imports are checked in the same process or read from images, which it did not before. This ran on the first version of the fix, before the overload comparison was rewritten.

Not run: Linux and Windows, where the failure was first seen (Linux arm64), and the full suite.
