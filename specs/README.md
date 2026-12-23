# Nupp specs

A spec is a Markdown plan whose `## Tasks` list names the work and the
phases it lands in. The
[Avoozl skills](https://github.com/mtdowling/avoozl/tree/v0.7.7/skill) work
each phase in a pull request into `core-dev`, and that PR ticks the tasks
it lands.

```markdown
## Tasks

- [ ] `cache-build` Build the edge cache (**PHASE**)
  - [ ] `cache-records` Record what each check read
    - A body edit invalidates that module's record only.
- [ ] `cache-measure` Measure the cache on the test suites (**PHASE**)
  - `bench/compile-cache/results.md` records the suite times.
```

## Landing order

The [landing order](todo/planning/rewrite-nupp.md#landing-order) puts each
spec with tasks in one of three stages and draws the waits between specs.
Stages are a priority: the core compiler and the work that cuts build and CI
time come first, but nothing waits for a whole stage. `rewrite-nupp` itself
holds the release tasks, which have no stage, and neither do the tasks of
`device-track`.

## Layout

- [todo](todo/) holds the specs with work left, by category.
- [done](done/) holds the specs whose tasks have all landed.
- [design](design/) holds the design records without tasks, under the same
  category path as the spec that owns their work.

## Format

A spec uses the list form that the
[spec-to-prs](https://github.com/mtdowling/avoozl/blob/v0.7.7/skill/spec-to-prs/SKILL.md#read-a-list-form-spec)
skill reads. Each leaf is one task, its plain bullets are its acceptance,
and the list order says which task waits on which.

- Each top-level item ends in `(**PHASE**)` and is one phase. One PR
  builds and lands a whole phase, and phases land in list order. Write a
  spec as one phase, with no `(**PHASE**)` items, unless a later part must
  wait on another spec or a person, so that the spec lands as one PR, as
  [AGENTS.md](../AGENTS.md#work-loop-sessions) says.
- A task slug never changes. A new task gets a new slug.
- `(**PARALLEL**)` on a group lets its tasks run side by side.
- `(**MANUAL**)` marks a task a person does. The phase PR gets `hold` when
  it is ready.
- ``- Depends on spec: `NAME` `` makes a task wait on every task of spec
  `NAME`.

## Phase PRs

A spec change goes through a spec PR into `core-dev`. Its review by
[lens-review](https://github.com/mtdowling/avoozl/blob/v0.7.7/skill/lens-review/SKILL.md)
lints each changed spec with the skills' `graph` script.
After the merge, spec-to-prs opens the draft PR of the spec's first open
phase, and
[work-loop](https://github.com/mtdowling/avoozl/blob/v0.7.7/skill/work-loop/SKILL.md)
sessions build it, as [AGENTS.md](../AGENTS.md#work-loop-sessions) says.
