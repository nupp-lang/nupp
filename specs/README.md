# Nupp specs

A spec is a Markdown plan whose `## Tasks` list becomes GitHub issues. The
[Avoozl skills](https://github.com/mtdowling/avoozl/tree/v0.6.5/skill) turn
each spec into issues and work them through pull requests into `core-dev`.

```markdown
## Tasks

- [ ] `cache-records` Record what each check read
  - A body edit invalidates that module's record only.
- [ ] `cache-measure` Measure the cache on the test suites
  - `bench/compile-cache/results.md` records the suite times.
```

## Landing order

The [landing order](todo/planning/rewrite-nupp.md#landing-order) puts each
spec with tasks in one of three stages and draws the waits between them. The
core compiler and the work that cuts build and CI time land first.
`rewrite-nupp` itself holds the release tasks, which start in any stage.

## Layout

- [todo](todo/) holds the specs with work left, by category.
- [done](done/) holds the specs whose tasks have all landed.
- A design record without tasks sits beside the spec that owns its work.

## Format

A spec uses the list form that the
[spec-to-issues](https://github.com/mtdowling/avoozl/blob/v0.6.5/skill/spec-to-issues/SKILL.md#read-a-list-form-spec)
skill reads. Each leaf task makes one issue, its plain bullets are its
acceptance, and the list order says which task waits on which.

- A task slug never changes, so a re-sync can match issues to tasks. A new
  task gets a new slug.
- `(**PARALLEL**)` on a group lets its tasks run side by side.
- `(**MANUAL**)` marks a task a person does. Its issue gets `hold`.
- ``- Depends on spec: `NAME` `` makes a task wait on every task of spec
  `NAME`.

## Issues

A spec change goes through a spec PR into `core-dev`. The PR carries the
issue graph comment from spec-to-issues and a review from
[lens-review](https://github.com/mtdowling/avoozl/blob/v0.6.5/skill/lens-review/SKILL.md).
After the merge, spec-to-issues creates or re-syncs the spec's issues under
its parent issue, `Spec NAME`.
[work-loop](https://github.com/mtdowling/avoozl/blob/v0.6.5/skill/work-loop/SKILL.md)
sessions then claim the issues whose blockers have closed, as
[AGENTS.md](../AGENTS.md#work-loop-sessions) says.
