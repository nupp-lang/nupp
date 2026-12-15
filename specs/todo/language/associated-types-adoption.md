---
category: Language
projected: true
---

# Associated types: adopt them where the implementor chooses

## Design

Status: adoption proposal. The compiler already implements associated types and has checker and tooling coverage. Equality constraints and the conversions below are the proposed work. Related plans:
[native runtime](../runtime/nupp-native-runtime/nupp-native-runtime.md#design),
[Set](../../done/language/nupp-set.md#design).

### Why this plan

Associated types are fully built and almost unused. The feature has its own
checker module (`compiler/types/associated.nupp`, 368 lines) plus hooks in type
relations, generics, resolution, call checking, interface images, reflection,
lints and the parser; a 333-line reference page; LSP, `explain` and reference
support; and eleven test files. Its users, as of 2026-10-30: no code in Nupp's
standard library, runtime or tools, and one Tecs file
(`src/tecs/internal/components.nupp`, 13 lines).

That is the wrong ratio. Either the library uses them where they fit, or the
feature should go. This plan does the first, adds the one missing piece that
keeps them niche, and ends with a checkpoint that decides between keeping and
removing them on evidence.

### What users get

Users rarely write an associated type; they notice that generic library
functions infer types and have short signatures.

```nupp
-- The library function reads the item type from the source.
local function take<S is Source>(source: S, n: integer): {S.Item}

local frames = take(camera, 10)        -- {Frame}, inferred from camera
```

With a parameterized `Source<T>` the same call gives `{any}`, because a bound is
checked, not solved, so nothing infers `T` from `camera`, and the user has to
write the type the camera already knows.

```nupp
local feed = logged(throttled(buffered(camera), 30), "cam")
-- associated: Logged<Throttled<Buffered<Camera>>>, and feed.Item is Frame
-- parameters: Logged<Frame, Throttled<Frame, Buffered<Frame, Camera>>>
```

Every layer that only passes a source along carries the item type when it is a
parameter, in signatures, hovers and error messages. An associated type stays
where it was declared. And a type has one answer: a camera produces frames, so
it cannot claim to be both a `Source<Frame>` and a `Source<string>`.

### Decisions

1. **The rule: who chooses the type.** When the implementor chooses it (a
   source's item, a codec's draft state, a reducer's result), it is an
   associated type. When the caller chooses it (a buffer's element type at
   creation, a container's element type), it is a parameter. Every standard
   library contract is reviewed against this rule, and new contracts follow it.
2. **Add equality constraints at use sites.** Today a function can bound a type
   parameter but cannot require two projections to be equal, so a function over
   two sources cannot say their items match and falls back to parameters. Add
   `where` clauses, after the signature as Rust and Swift place them:

   ```nupp
   local function zip<A is Source, B is Source>(a: A, b: B): Zipped<A, B>
       where A.Item == B.Item

   local function lines<S is Source>(s: S): {string}
       where S.Item == string
   ```

   - **Forms:** a projection equal to another projection, or to a concrete
     type. Bounds stay in the generic list (`A is Source`).
   - **Checking:** inside the function, equal projections are one type, decided
     by congruence closure over the stated equalities, so checking stays
     decidable. At each call the constraint is checked against the concrete
     answers. No recursive or computed constraints.
   - **Cost:** erased, as associated types already are; no runtime test.
   - **Placement relative to protocol clauses:** `where` follows the return
     type, after `yields(...)` and `resumes(...)`,
     so the signature reads parameters, effects, results, constraints.
3. **One iteration contract: `Iterable`, with `associated type Item`.**
   - Arrays `{T}` answer `Item = T`, sets answer their element type, typed
     generators (`coroutine.wrap` over a body that `yields(T)`) answer `T`, and
     `io.Reader` lines answer `string`.
   - Library algorithms take `Iterable` (`take`, `map`, `filter`, `zip` with an
     equality constraint, `collect`), so they work on every iterable and infer
     their results.
   - Generator fusion works through these
     algorithms: a chain of them over a visible generator still fuses into one
     loop, because projections resolve statically once the concrete type is
     known.
4. **Convert the library contracts where the implementor chooses:**

   | Contract | Today | Becomes |
   | --- | --- | --- |
   | `serde`'s `Construction<T, S>` | draft type `S` as a parameter | `associated type Draft is Closeable` |
   | `serde`'s `FieldConsumer<T, S, M, R>`, `Consumer<T, M, R>` | result `R` as a parameter | `associated type Result`; review `T` and `M` the same way |
   | `simd.Reducer<T>` | result `T` as a parameter | `associated type Result` |
   | `events.Source<A>`, `events.Allocator<E>` | parameters | review: associated if each source or allocator fixes its type |
   | `io.gpu.Buffer<T>`, `io.gpu.Shared<T>` | parameters | stay parameters: the caller picks the element type |

   Each conversion must make call sites shorter or better inferred; a
   conversion that does neither is reverted.
5. **The Set contract is revisited, not presumed.** The Set plan's contract is
   `Set<T>` today because two-set operations need matching elements. With
   equality constraints, an associated `Element` becomes possible: `a & b`
   requires `A.Element == B.Element`, and the built-in `table.Set<T>` keeps its
   parameter because the caller chooses the element type when creating one.
   Decide with both versions of the Set plan's generic algorithms written out.
6. **Tooling shows resolved types.** Hovers, error messages and `explain` show a
   projection's resolved answer (`camera.Item` is `Frame`) wherever it is
   known, and the opaque form only where it is genuinely unknown. The existing
   `erased-projection` lint stays.
7. **A guide, not only a reference.** A "Parameters or associated types" guide
   page leads with the user-side examples above and the who-chooses rule; the
   reference keeps the full semantics.
8. **Stage-zero rule.** Syntax and checker changes ship in a pre-release
   first; `src/` and the library use them after the pin moves.

### Stages

- [ ] **AT1: equality constraints.** Parser, checker (congruence closure over
      stated equalities, checks at call sites), interface images, LSP and
      `nupp fmt`; reference and `explain` entries; tests for projection-to-
      projection and projection-to-concrete equalities, refusals at mismatched
      calls, and unchanged erasure.
- [ ] **AT2: `Iterable`.** The contract, its answers for arrays, sets,
      typed generators and readers, and the first algorithms (`take`, `map`,
      `filter`, `zip`, `collect`), with inference tests that check result types
      at call sites with no annotations.
- [ ] **AT3: library conversions.** `simd.Reducer`, then `serde`'s contracts,
      then the `events` review, each landing with before and after call sites
      in its receipt.
- [ ] **AT4: the Set decision.** Write `overlap`, `intersect` and a generic
      `union` both ways and choose; update the Set plan.
- [ ] **AT5: tooling and guide.** Resolved projections in hovers and errors;
      the guide page.
- [ ] **AT6: checkpoint.** Count uses outside the compiler and Tecs, and compare
      call sites and signatures before and after. If the library has adopted
      them and inference measurably improved, keep the feature. If not, remove
      it: delete the module and its hooks, move Tecs's components to a
      parameter, and record why.

### Risks

- **Checker complexity.** Equality constraints add solving where today there is
  only checking. Congruence closure over explicit equalities is linear-ish and
  decidable; anything beyond that (computed or recursive constraints) is out of
  scope.
- **Error messages.** Constraint failures must name both projections, both
  answers and the call that disagreed, or the feature trades annotation noise
  for confusing errors.
- **Churn in `serde`.** Its internal contracts are large. Convert one contract
  per change, with its call sites, so each step is reviewable and revertible.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_associated_foundations["associated-foundations Support equality constraints and move the stage-zero pin"]
    associated_equality_constraints["associated-equality-constraints Support associated-type equality constraints"]
    associated_pin_move["associated-pin-move Move the stage-zero pin to a release with where clauses"]
  end
  subgraph phase_associated_adoption_experiments["associated-adoption-experiments Evaluate independent uses of associated types"]
    associated_iterable_contract["associated-iterable-contract Add the Iterable contract and adapters"]
    associated_simd_reducer["associated-simd-reducer Convert simd.Reducer to an associated result type"]
    associated_serde_contracts["associated-serde-contracts Convert the serde contracts to associated result types"]
    associated_events_review["associated-events-review Review the events contracts for associated result types"]
    associated_set_elements["associated-set-elements Evaluate associated element types for Set"]
  end
  subgraph phase_associated_adoption_finish["associated-adoption-finish Explain projections and review the adoption"]
    associated_projection_diagnostics["associated-projection-diagnostics Explain resolved projections in diagnostics and docs"]
    associated_adoption_review["associated-adoption-review Review associated-type adoption"]
  end
  spec_landing_stage_2[["spec landing-stage-2"]]
  associated_equality_constraints --> associated_pin_move
  associated_pin_move --> associated_iterable_contract
  associated_pin_move --> associated_simd_reducer
  associated_simd_reducer --> associated_serde_contracts
  associated_serde_contracts --> associated_events_review
  associated_pin_move --> associated_set_elements
  associated_iterable_contract --> associated_projection_diagnostics
  associated_events_review --> associated_projection_diagnostics
  associated_set_elements --> associated_projection_diagnostics
  associated_projection_diagnostics --> associated_adoption_review
  spec_landing_stage_2 --> associated_equality_constraints
```
<!-- /task-graph -->

## Tasks

- [ ] `associated-foundations` Support equality constraints and move the stage-zero pin (**PHASE**)
  - [ ] `associated-equality-constraints` Support associated-type equality constraints
    - Depends on spec: `landing-stage-2`
    - Door: one-way: `where` clause equality constraints are new grammar that library signatures such as `zip` and user code will rely on.
    - Test checked projection equalities, mismatched call refusals, interface serialization, editor feedback and formatting.
  - [ ] `associated-pin-move` Move the stage-zero pin to a release with where clauses (**MANUAL**)
    - `STAGE0_IMAGE_TAG` names a release whose compiler parses `where` clauses.
- [ ] `associated-adoption-experiments` Evaluate independent uses of associated types (**PARALLEL**) (**PHASE**)
  - [ ] `associated-iterable-contract` Add the Iterable contract and adapters
    - Door: one-way: the exported `Iterable` contract and its `take`, `map`, `filter`, `zip` and `collect` algorithms are new library surface that user code will call.
    - Use arrays, sets, typed generators and readers. Verify inference for take, map, filter, zip and collect.
  - [ ] `associated-result-types` Convert result types chosen by library implementors
    - [ ] `associated-simd-reducer` Convert `simd.Reducer` to an associated result type
      - Door: one-way: it changes the exported `simd.Reducer` contract shape that implementors in user code write against.
      - The PR shows `simd.Reducer` call sites before and after, and the conversion lands only if call sites or inference improve.
    - [ ] `associated-serde-contracts` Convert the serde contracts to associated result types
      - Door: one-way: it changes the exported `serde` contract shapes, such as `Construction`, `FieldConsumer` and `Consumer`, that implementors in user code write against.
      - The PR shows each converted `serde` contract's call sites before and after, and keeps only conversions that improve call sites or inference.
    - [ ] `associated-events-review` Review the events contracts for associated result types
      - Door: one-way: a conversion changes exported `events` contract shapes, such as `events.Allocator`, that implementors in user code write against.
      - The PR shows each converted `events` contract's call sites before and after, or states in its body why no `events` contract is converted.
  - [ ] `associated-set-elements` Evaluate associated element types for Set
    - Write the same generic Set operations with both designs and compare call sites and constraints.
    - The Set plan, `specs/done/language/nupp-set.md`, records the chosen contract and both versions of `overlap`, `intersect` and `union`.
- [ ] `associated-adoption-finish` Explain projections and review the adoption (**PHASE**)
  - [ ] `associated-projection-diagnostics` Explain resolved projections in diagnostics and docs
    - Show resolved types in hovers and errors when available. Keep the erasure lint and add a guide for deciding who chooses a type.
  - [ ] `associated-adoption-review` Review associated-type adoption
    - Count real uses outside the compiler and Tecs and compare the benefit with the implementation and maintenance costs.
    - `docs/evidence/associated-types-adoption/README.md` gives the use counts, before and after call sites, and the keep or remove decision with its reason. A remove decision is carried out through a new spec, not this task.
