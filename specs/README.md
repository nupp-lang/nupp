# Nupp specs

Start with [the native core rollout](todo/planning/rewrite-nupp.md).
The [accepted native core landing](done/runtime/native-core-landing.md)
records the tested revision and release evidence.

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
