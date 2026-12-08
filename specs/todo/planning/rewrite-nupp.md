---
repo: nupp
category: Planning
projected: true
---

# Rewrite Nupp

## Requirements

Nupp uses a runtime written in Nupp and a C bridge. The Rust VM and
Cranelift are removed on `core-dev`, and generated C is the default for all
five native bootstrap targets. The owner accepted the flip at
[`e0b815c24`](https://github.com/nupp-lang/nupp/commit/e0b815c24bc79777a6c373be17a758d300dd89b2).
The [landing receipt](../../done/runtime/native-core-landing.md#native-runtime-landing)
records the platform, bootstrap, snapshot and worker coverage.

## Design

The [native runtime plan](../runtime/nupp-native-runtime/nupp-native-runtime.md#design)
records the accepted scope and the current architecture.
[Required CI](https://github.com/nupp-lang/nupp/actions/runs/47197511688)
passed on core-dev at b0b437c80. At the reviewed revision, Nupp main still
contains the Rust workspace. Run the repaired hosted macOS catalog while
preparing the promotion candidate. Both results inform the owner's
promotion decision. SIMD operations stay explicit in the source.

### How the member plans fit together

| Member | Role in the rewrite |
| --- | --- |
| [nupp-native-runtime](../runtime/nupp-native-runtime/nupp-native-runtime.md#design) | Accepted flip, current architecture and runtime follow-ups. |
| [nupp-api-on-main](../standard-library/nupp-api-on-main.md#design) | Public API ownership, landed batches and current follow-ups. |
| [nupp-runtime-contracts](../runtime/nupp-native-runtime/nupp-runtime-contracts.md#design) | Value, object, bytecode, collector, execution and suspension contracts. `core-dev` code cites its section numbers. |
| [core-design-values](../runtime/core-design-values.md#design) | Value representation. |
| [core-design-tables-and-objects](../runtime/nupp-native-runtime/core-design-tables-and-objects.md#design) | Tables, records and object layout. |
| [core-design-frames-and-calls](../runtime/core-design-frames-and-calls.md#design) | Frames and calling convention. |
| [core-design-suspension](../runtime/nupp-native-runtime/core-design-suspension.md#design) | Suspension model. |
| [core-design-collector](../runtime/core-design-collector.md#design) | Collector. |
| [single-ir-cfg](../compiler/single-ir-cfg/single-ir-cfg.md#design) | The one graph front end every function goes through. |
| [partial-evaluation-compiler](../compiler/partial-evaluation-compiler.md#design) | One definitional interpreter, partially evaluated into the compiler, the JIT and the handlers. |
| [nupp-owned-backend](../compiler/single-ir-cfg/nupp-owned-backend.md#design) | Machine IR, selection, allocation and encoding for run-time compiled tiers. |
| [nupp-allocation-elimination](../performance/nupp-allocation-elimination.md#design) | Allocation and recovery contracts for the performance phase. |
| [workers-and-channels](../standard-library/workers-and-channels.md#design) | Worker and channel contracts the core adopts. |
| [vm-snapshots-rewind-tecs](../runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#design) | Snapshots, replacement, rewind and the Tecs migration. |
| [struct-references](../runtime/nupp-native-runtime/struct-references.md#design) | Struct and reference semantics. |
| [nupp-set](../language/nupp-set.md#design) | The `Set<T>` contract and its table kind. |
| [nupp-text-patterns](../standard-library/nupp-text-patterns.md#design) | Patterns. |
| [associated-types-adoption](../language/associated-types-adoption.md#design) | Associated types where the library needs them. |

## Tasks

- [ ] `rewrite-nupp-rollout` Advance the release and runtime follow-ups (**PARALLEL**)
  - [ ] `core-main-delivery` Validate and promote the native core
    - [ ] `core-main-readiness` Collect promotion evidence (**PARALLEL**)
      - [ ] `macos-hosted-catalog-followup` Complete the repaired hosted macOS catalog
        - Run every configured catalog and compiler-workload shard on one exact source revision, including normal and spill coverage. Resolve failures and timeouts and retain the expected-case inventory.
        - The [Native core CI follow-up](../testing/ci-reliability-and-speed.md#native-core-ci-follow-up) section records the workflow run, covered revision, shard durations and cache reuse.
      - [ ] `core-main-candidate` Prepare and validate the native core promotion candidate
        - Reconcile current main and core-dev in a candidate revision. Record its SHA, required CI and native bootstrap evidence.
        - `specs/done/runtime/native-core-landing.md` records the candidate SHA, its required CI run and its native bootstrap evidence.
    - [ ] `core-main-promotion` Promote the accepted native core to Nupp main (**MANUAL**)
      - Door: one-way: advancing main replaces the Rust workspace that main's users build with the native core.
      - Review both results. If the candidate changes inputs covered by the catalog receipt, rerun the affected shards on the candidate before promotion.
      - Record the approved candidate and advance Nupp main to that revision.
  - [ ] `rewrite-nupp-runtime` Deliver the remaining [native runtime](../runtime/nupp-native-runtime/nupp-native-runtime.md) work
    - Depends on spec: `nupp-native-runtime`
    - `specs/done/runtime/nupp-native-runtime/nupp-native-runtime.md` exists on `core-dev`, and its spec parent issue is closed.
