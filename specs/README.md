# Nupp specs

Start with the [native core rollout](todo/planning/rewrite-nupp.md#tasks).
Run the hosted macOS catalog and prepare the promotion candidate in
parallel. Both feed the owner's decision to promote to `main`. The
[accepted core-dev landing](done/runtime/native-core-landing.md) records
the earlier flip and its evidence.

Start the [compiler build baseline](todo/compiler/shared-incremental-compiler.md#tasks)
alongside rollout work. [CI cost measurements](todo/testing/ci-reliability-and-speed.md#tasks)
can also proceed independently. The [partial-evaluation compiler](todo/compiler/partial-evaluation-compiler.md)
derives the compiler, the JIT and the interpreter from one definitional
interpreter.

- [Todo](todo/) contains active specifications by category.
- [Done](done/) contains specifications whose task checklists are complete.
- Related design documents live alongside the task file that owns their work.

Nupp uses the [Avoozl task format](https://github.com/mtdowling/avoozl/blob/main/docs/task-format.md).
The [tracker policy](../.github/avoozl-toolkit.json) targets core-dev.
Keep task IDs stable when editing or moving a spec and validate linked
specs through their parent epic. For example, from the repository root:

```sh
avoozl validate rewrite-nupp --root .
avoozl graph rewrite-nupp --draft --root . > rewrite-nupp.svg
```
