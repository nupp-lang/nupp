---
category: Runtime
projected: true
---

# Nupp native runtime

## Design

The accepted runtime runs on [`core-dev`](https://github.com/nupp-lang/nupp/tree/b0b437c80307f3096088327b9a77b3abe4f27331).
Nupp compiles the core to C and a native C toolchain builds it on all five
bootstrap targets. Nupp `main` at
[`07a2b3160`](https://github.com/nupp-lang/nupp/tree/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6) still has
the Rust workspace. The [rewrite epic](../../planning/rewrite-nupp.md#tasks)
tracks promotion. The [accepted release milestone](../../../done/runtime/native-core-landing.md#native-runtime-landing)
records the original source revision and validation.

### Post-landing validation

The [required matrix](https://github.com/nupp-lang/nupp/actions/runs/47197511688)
passes on [`core-dev` at `b0b437c80`](https://github.com/nupp-lang/nupp/commit/b0b437c80307f3096088327b9a77b3abe4f27331).
It includes the Linux ARM64 and Windows x64 worker gates and the
[Windows packaged scheduler case](https://github.com/nupp-lang/nupp/actions/runs/47197511688/job/144591253211).
[Linux ARM64 stage 2](https://github.com/nupp-lang/nupp/actions/runs/47197511688/job/144584248883)
reproduces the stage 1 compiler and runtime outputs byte for byte.

The macOS catalog jobs stream results, share compiled kernels and split
the compiler workloads across jobs. The
[rollout spec](../../planning/rewrite-nupp.md#tasks) owns the hosted
catalog run, and the
[CI plan](../../../done/testing/ci-reliability-and-speed.md#native-core-ci-follow-up)
owns its timings. The
[compiler build plan](../../compiler/shared-incremental-compiler.md#tasks)
owns self-build and frontend speed work.

### Current architecture

- The checker and shared graph own language semantics, effects, lowering and
  optimization. The core uses Nupp handlers and generated C. The
  [partial-evaluation compiler](../../compiler/partial-evaluation-compiler.md#design)
  derives the compiler, the JIT and the handlers from one definitional
  interpreter, and owns the JIT specialization tasks.
- Preserve the checked loader boundary for untrusted program and snapshot
  data. Exercise trusted code through deterministic tests, fault injection
  and runtime stress. Keep the previous pinned image decoder until its
  stage-zero pin has moved.
- The native bridge supplies platform services. Runtime state, workers,
  resource ownership and reconstruction use the Nupp contracts. Retain
  exact values, identity, ownership, cancellation and suspension behavior
  across execution tiers.
- Use `coroutine.suspend` and `coroutine.host` for suspension, and `os` and
  `io.File` for filesystem operations. See the
  [API plan](../../standard-library/nupp-api-on-main.md#design) for remaining
  public-surface work.
- The [byte storage API](../../../design/runtime/nupp-native-runtime/byte-types.md#design) uses `bytes.Buffer`,
  `bytes.SharedBytes` and `bytes.span`. Packaged graph saves use
  `nupp.snapshot`. Supervised game capture uses `nupp.vm`.
- The [runtime contracts](../../../design/runtime/nupp-native-runtime/nupp-runtime-contracts.md#design),
  [snapshot plan](../../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#design), and
  [allocation plan](../../performance/nupp-allocation-elimination.md#design)
  preserve the detailed contracts.

### HTTP delivery

The core HTTP client uses the [pinned libcurl transport](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/native/httpcurl/transport.c).
The [Nupp provider](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/provider/corehttp.nupp)
owns readiness and scheduling. The task below evaluates a Nupp HTTP/1.1
implementation against the shipped client.

## Tasks

- [ ] `runtime-contracts-tooling` Close the FFI, parity and tooling contract gaps (**PARALLEL**) (**PHASE**)
  - [x] `general-ffi` Finish native FFI coverage
    - Verify current native calls for stack arguments, narrow integer extension, small aggregates, callbacks, and Apple variadics.
    - Verify foreign handle lifetime and error propagation on the supported platforms with the current C bridge and libffi.
  - [ ] `target-parity` Verify browser, Wasm, GPU and target-specific delivery (**MANUAL**)
    - Depends on spec: `landing-stage-1`
    - Record real browser and GPU runs and explicit SIMD coverage on each claimed target.
    - Where a target promises no-codegen delivery, exercise it with executable memory denied. Claim a console ABI only after testing it with its SDK.
  - [x] `root-retirement` Verify root accounting and retirement
    - Exercise root enumeration, accounting and storage retirement under allocation pressure. Collector metadata can make progress independently of collected allocations.
  - [x] `collector-units` Cover collector edge cases deterministically
    - Use the existing collector fixtures to pin root retirement, weak references, finalizers and allocation during collection.
  - [x] `io-diagnostics` Finish file-method error coverage
    - Exercise receiver and argument positions for both method and explicit receiver calls. Preserve the published error and resource behavior on each affected platform.
  - [ ] `zero-python` Replace obsolete Python orchestration
    - Depends on spec: `landing-stage-1`
    - Inventory the Python drivers still invoked by the native workflows. Move needed checks to existing Nupp test commands and retire unreachable drivers after preserving the covered assertions.
  - [ ] `docs-tools` Close remaining native tool and rock-provider gaps
    - Depends on spec: `landing-stage-1`
    - A test runs each documentation and development tool the native launcher supports, and each passes.
    - A test installs the rocks the repository requires through the pinned LuaRocks path.
- [ ] `runtime-contracts-values` Close the value, TLS, image and task runtime gaps (**PARALLEL**) (**PHASE**)
  - [ ] `value-layouts` Verify remaining value and packed-table layout contracts
    - Depends on spec: `landing-stage-1`
    - Exercise exact numeric subtype and equality, reference identity, and packed array switches on the core. Leave the built-in Set work with its owning spec.
  - [ ] `tls` Review the remaining TLS provider contract
    - Depends on spec: `landing-stage-1`
    - Tests on each supported host show that certificate verification refuses an untrusted certificate, and that asynchronous I/O and cancellation finish with no handle left open. Keep libcurl's bundled TLS behavior with the HTTP transport.
  - [ ] `image-identity` Verify image identity and loader coverage
    - Depends on spec: `landing-stage-1`
    - Cover code and shape identity, source maps, plugin loading and the preceding pinned image decoder at the actual load and admission boundaries.
  - [ ] `memory-stress` Verify collector retention under stress
    - Depends on spec: `landing-stage-1`
    - Use collect-at-every-allocation and controlled retention tests, with explicit roots and reproducible workload bounds.
  - [ ] `task-runtime` Close remaining scheduling and supervision contracts
    - Depends on spec: `landing-stage-1`
    - Check cancellation, protected errors and suspended cleanup across scope exit, timer completion, supervision and restore. Use the current coroutine APIs.
  - [ ] `reactor` Verify supported reactor platform backends
    - Depends on spec: `landing-stage-1`
    - Exercise readiness, timeouts and completion ordering on kqueue, epoll and Windows with the shipped reactor and native bridge.
- [ ] `runtime-contracts-process` Close the process, byte and metadata gaps (**PARALLEL**) (**PHASE**)
  - [ ] `process-file-layers` Verify cross-platform process and file cancellation
    - Depends on spec: `landing-stage-1`
    - Cover cancellation of parked file and process operations, handle teardown and resource bounds on macOS, Linux and Windows.
  - [ ] `io-os-library` Park buffered `io` and `os` operations only when needed
    - Depends on spec: `landing-stage-1`
    - Buffered reads and writes complete without parking when the buffer can satisfy them, and park only when the host must wait. Tests cover both paths in a task scope.
  - [x] `process-handle-representation` Document process handle identity across the two branches
    - Exercise type, tostring and io.type for open and closed processes on the actual core. Record intended differences in the public reference.
  - [ ] `byte-types` Verify remaining native byte storage cases
    - Depends on spec: `landing-stage-1`
    - Cover shared backing, moves, retained views and resource ownership using the current byte-type API and the native worker transport.
  - [ ] `nominal-metadata` Verify nominal metadata in retained interfaces
    - Depends on spec: `landing-stage-1`
    - Exercise reconstructed generic members, effects and instantiated nominal identity across recorded interface reuse.
  - [ ] `schema-roots` Verify schema and prototype roots
    - Depends on spec: `landing-stage-1`
    - Exercise retained prototypes, weak modes and metamethod roots under collection using the already shipped metatable-freeze behavior.
- [ ] `runtime-contracts-numbers` Close the shared resource, IO extension and number model gaps (**PARALLEL**) (**PHASE**)
  - [ ] `shared-resources` Extend resource coverage for shared and moved values
    - Depends on spec: `landing-stage-1`
    - Verify aligned storage, host lifetime and destination identity for supported buffers, userdata and restorable payloads.
  - [ ] `io-extensions` Close remaining stream and reader contracts
    - Depends on spec: `landing-stage-1`
    - Exercise EOF, errors, partial I/O, process streams and buffer ownership on the public io API.
  - [ ] `number-model` Cover f32 arithmetic semantics
    - Depends on spec: `landing-stage-1`
    - Inventory the current f32 operations. Tests cover the remaining f32 arithmetic, conversion and comparison results on the core.
  - [ ] `number-model-sized` Cover sized integer arithmetic semantics
    - Depends on spec: `landing-stage-1`
    - Tests cover the remaining fixed-width integer arithmetic, overflow and conversion results on the core.
  - [ ] `number-model-fma` Cover the number namespace and explicit fma
    - Depends on spec: `landing-stage-1`
    - Tests cover the sized-number namespace functions and explicit fma, including rounding, on the core.
- [ ] `runtime-contracts-records` Close the record, Lua difference and retention gaps (**PARALLEL**) (**PHASE**)
  - [ ] `records-structs` Enforce checked record and struct identity and borrowed views
    - Depends on spec: `landing-stage-1`
    - Follow the [struct-reference design](../../../design/runtime/nupp-native-runtime/struct-references.md). Tests cover identity and borrowed views for records and structs on the core.
  - [ ] `records-structs-layout` Enforce checked record and struct layout and storage
    - Depends on spec: `landing-stage-1`
    - Follow the [struct-reference](../../../design/runtime/nupp-native-runtime/struct-references.md) and [table](../../../design/runtime/nupp-native-runtime/core-design-tables-and-objects.md) designs. Tests cover field layout and storage for records and structs on the core.
  - [ ] `records-structs-writes` Enforce record and struct write rules
    - Depends on spec: `landing-stage-1`
    - Door: one-way: the checker starts refusing writes it accepts today, so existing programs that make them stop compiling.
    - Tests show the checker and the core refuse the writes the struct-reference design forbids, and allow the others.
  - [ ] `lua-differences-docs` Compare with Lua and record the differences, one task at a time
    - [ ] `lua-library` Close documented Lua-subset library gaps
      - Depends on spec: `landing-stage-1`
      - Add independent reference Lua 5.5 comparisons for intended compatibility and document Nupp-specific behavior.
    - [ ] `io-os-results` Match Lua results and errors at the `io` and `os` API
      - Door: one-way: changes the results and errors that public `io` and `os` functions return.
      - Tests compare the results and error values of the public `io` and `os` functions with reference Lua 5.5 and document each intended difference.
    - [ ] `lua-differences` Keep Differences from Lua aligned with the shipped core
      - Document verified language and library differences, including metatable freezing and coroutine behavior.
  - [ ] `process-gc-retention-flake` Recheck process stream lifetime under collection
    - Depends on spec: `landing-stage-1`
    - Use the existing native process fixtures to reproduce any remaining stream retention failure. Keep the sentinel for a stream that drops its child early.
### Snapshots, replacement and resource lifetime
- [ ] `runtime-snapshot-gaps` Advance snapshots, replacement and resource lifetime (**PARALLEL**) (**PHASE**)
  - [ ] `graph-snapshots` Extend transactional snapshot coverage
    - Depends on spec: `landing-stage-1`
    - Keep packaged graph save and restore, durable hooks, buffered files, and supervised replace and fork covered.
    - Verify remaining resource rollback and cross-instance identity. Coordinated worker snapshots are owned by the worker plan.
  - [ ] `event-loop-restore` Extend event-loop and resource restoration
    - Depends on spec: `landing-stage-1`
    - Cover pending events and resource codecs individually, including refusal and rollback when a host resource cannot be restored.
  - [ ] `hot-reload` Extend safe-point hot reload
    - Depends on spec: `landing-stage-1`
    - Verify invalidation of inlined bodies, layout refusal or migration, and pending task/schema behavior. Retain published safe-point replacement coverage.
  - [ ] `snapshot-history` Build bounded snapshot history and rewind
    - [ ] `snapshot-history-branches` Keep a bounded history of independent branches
      - Depends on spec: `landing-stage-1`
      - Door: one-way: adds the public history object the Tecs snapshot plan names, whose API doesn't exist yet.
      - Following the Tecs snapshot plan, tests rewind to any retained snapshot on each of two independent branches, and the oldest snapshot past the retention bound is dropped.
    - [ ] `snapshot-history-replay` Replay from a snapshot without repeating external effects
      - Following the Tecs snapshot plan, a replay from a retained snapshot reaches the same state as the first run, and a test shows each external effect happens once.
  - [ ] `cancellation-stale` Reject stale completions across teardown and restore
    - Depends on spec: `landing-stage-1`
    - Exercise cancellation at checkpoints and stale native completions across worker teardown, restore and replacement.
### Latency and performance measurement
- [ ] `runtime-build-speed` Measure LSP latency and runtime performance (**PARALLEL**) (**PHASE**)
  - [ ] `lsp-rename-latency` Measure compiler-source LSP rename latency
    - Depends on spec: `landing-stage-1`
    - Measure a rename in a large compiler module with warm semantic state, and retain the edit-set correctness receipt.
  - [ ] `benchmark-suite` Publish a measured native comparison suite
    - Depends on spec: `landing-stage-1`
    - Pin representative runtimes, workload inputs and reference controls. Report time and memory with the target, host, and settings.
### Runtime and compilation experiments
- [ ] `gc-measure-then-tune` Measure collection and allocation, then tune the collector (**PHASE**)
  - [ ] `gc-measurements` Measure collection and allocation (**PARALLEL**)
    - [ ] `generational-gc` Measure and verify generational collection
      - Depends on spec: `landing-stage-1`
      - Use the shipped minor and incremental modes. Keep full collection and collect-at-every-allocation as controls. Measure minor collection latency, promotion, remembered sets, and retained memory.
      - The numbers, controls, host and settings are recorded under `docs/evidence/generational-gc/`, and differential tests pass in the minor and incremental modes under collect-at-every-allocation.
    - [ ] `allocation-fast-path` Measure inline allocation fast paths
      - Depends on spec: `landing-stage-1`
      - Preserve collection accounting, safepoints and slow-path behavior while measuring representative cases.
      - The numbers, cases, host and settings are recorded under `docs/evidence/allocation-fast-path/`, and the collection accounting, safepoint and slow-path tests pass with the fast path on.
  - [ ] `gc-tuning` Tune the collector after allocation measurements
    - Compare pause, throughput and resident memory before adopting tuning or compressed references.
    - The before and after numbers are recorded under `docs/evidence/gc-tuning/`. A change is adopted only when no measured workload gets worse on pause, throughput or resident memory; otherwise the record says why it was not.
- [ ] `runtime-tier-measurements` Measure frame layouts, backend quality, graph optimizations and result destinations (**PARALLEL**) (**PHASE**)
  - [ ] `frame-layouts` Validate frame and task layout changes
    - Depends on spec: `landing-stage-1`
    - Document root tracing and call/return behavior for any scoped or frame-resident storage introduced by the allocation plan.
  - [ ] `backend-quality` Measure the owned machine backend
    - Depends on spec: `landing-stage-1`
    - Measure target-specific compile time and code quality against generated C for equivalent supported functions.
    - The numbers, functions, targets, host and settings are recorded under `docs/evidence/backend-quality/`.
  - [ ] `graph-optimizations` Measure shared graph optimizations
    - Depends on spec: `landing-stage-1`
    - Use paired measurements for frame write-back, typed calls and grouped exits. Preserve recovery at the interpreter boundary.
    - The paired numbers, host and settings are recorded under `docs/evidence/graph-optimizations/`, and the recovery tests at the interpreter boundary pass with each optimization on.
  - [ ] `result-destinations` Support caller-owned result destinations across tiers
    - Depends on spec: `landing-stage-1`
    - Verify rooting, aliasing and rollback of partly constructed results.
- [ ] `http` Evaluate a Nupp HTTP/1.1 client and server (**PARALLEL**) (**PHASE**)
  - [ ] `http-client` Evaluate a Nupp HTTP/1.1 client
    - Depends on spec: `landing-stage-1`
    - Protocol, readiness, cancellation and resource tests pass against both the Nupp client and the shipped libcurl client, with the public HTTP surface unchanged, and the comparison is recorded under `docs/evidence/http-client/`.
  - [ ] `http-server` Evaluate a Nupp HTTP/1.1 server
    - Depends on spec: `landing-stage-1`
    - Protocol, readiness, cancellation and resource tests pass against the Nupp server, with the public HTTP surface unchanged, and the results are recorded under `docs/evidence/http-server/`.
