---
category: Runtime
projected: true
---

# Nupp native runtime

## Design

The [core rewrite](../../planning/rewrite-core.md#phases) owns the runtime's
value model, records, numbers, images, reclamation, tiers, hot reload and
target parity, and [moved runtime tasks](../../planning/rewrite-core.md#moved-runtime-tasks)
says where each task this plan held for them went. This plan holds the runtime work the rewrite keeps as it is:
TLS, tasks, the reactor, processes and files, shared resources, snapshots,
LSP latency and HTTP.

The accepted runtime runs on [`core-dev`](https://github.com/nupp-lang/nupp/tree/b0b437c80307f3096088327b9a77b3abe4f27331).
Nupp compiles the core to C and a native C toolchain builds it on all five
bootstrap targets. That is the runtime's build until the owned backend
builds it (the [core rewrite](../../planning/rewrite-core.md#phases)),
and generated C is then deleted. Nupp `main` at
[`07a2b3160`](https://github.com/nupp-lang/nupp/tree/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6) still has
the Rust workspace. The [accepted release milestone](../../../done/runtime/native-core-landing.md#native-runtime-landing)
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
[CI plan](../../../done/testing/ci-reliability-and-speed.md#native-core-ci-follow-up)
owns its timings. The
[incremental compiler](../../../design/planning/rewrite-core/incremental-compiler.md)
owns self-build and frontend speed work.

### Current architecture

Use the [Nupp language contract](../../language/nupp-language-contract.md#design)
for public APIs, stable imports and runtime evaluation. Check runtime
behavior against supported Nupp programs. Lua conformance does not gate
snapshots, reload or release.

- The checker and shared graph own language semantics, effects, lowering and
  optimization. The core uses Nupp handlers and generated C. The
  [partial-evaluation compiler](../../../done/compiler/partial-evaluation-compiler.md#design)
  derives the compiler and the handlers from one definitional interpreter.
- There is no JIT. Ahead-of-time builds take one route to machine code, which
  [native code](../../compiler/native-code.md#design) replaces with LLVM IR:
  source, core form, the partial evaluator, the
  [graph stage](../../../done/compiler/partial-evaluation-compiler.md#graph-stage)
  and the
  [owned backend](../../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#design).
  The evaluator is the only lowering. The legacy lowerer and emitter, the
  CLIF text lowerer and the kernel and GPU emitters are deleted. Generated C
  still builds the runtime's machine code until its tasks land
  (`owned-runtime`, `delete-cemit`). No running
  program enters compiled code until `graph-retire-stitching`. No guest
  code is compiled ahead of time until `guest-aot`. GPU map kernels return
  through `gpu-map-kernels` and automatic SIMD through `graph-vectorize`.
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
  [placement plan](../../../design/planning/rewrite-core/placement-and-collector.md)
  preserve the detailed contracts.

### HTTP delivery

The core HTTP client uses the [pinned libcurl transport](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/native/httpcurl/transport.c).
The [Nupp provider](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/provider/corehttp.nupp)
owns readiness and scheduling. The task below evaluates a Nupp HTTP/1.1
implementation against the shipped client.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_math_library_values["math-library-values Give the core's C-library math functions a value form"]
    math_library_values["math-library-values Give the core's C-library math functions a value form"]
  end
  subgraph phase_runtime_contracts_tooling["runtime-contracts-tooling Close the FFI, parity and tooling contract gaps"]
    general_ffi["general-ffi Finish native FFI coverage"]
    root_retirement["root-retirement Verify root accounting and retirement"]
    collector_units["collector-units Cover collector edge cases deterministically"]
    io_diagnostics["io-diagnostics Finish file-method error coverage"]
    zero_python["zero-python Replace obsolete Python orchestration"]
    docs_tools["docs-tools Close remaining native tool and rock-provider gaps"]
  end
  subgraph phase_runtime_contracts_values["runtime-contracts-values Close the TLS, task and reactor runtime gaps"]
    tls["tls Review the remaining TLS provider contract"]
    task_runtime["task-runtime Close remaining scheduling and supervision contracts"]
    reactor["reactor Verify supported reactor platform backends"]
  end
  subgraph phase_runtime_contracts_process["runtime-contracts-process Close the process and file gaps"]
    process_file_layers["process-file-layers Verify cross-platform process and file cancellation"]
    io_os_library["io-os-library Park buffered io and os operations only when needed"]
    process_handle_representation["process-handle-representation Document process handle identity across the two branches"]
  end
  subgraph phase_runtime_contracts_numbers["runtime-contracts-numbers Close the shared resource and IO extension gaps"]
    shared_resources["shared-resources Extend resource coverage for shared and moved values"]
    io_extensions["io-extensions Close remaining stream and reader contracts"]
  end
  subgraph phase_runtime_contracts_records["runtime-contracts-records Close the process retention gap"]
    process_gc_retention_flake["process-gc-retention-flake Recheck process stream lifetime on release"]
  end
  subgraph phase_runtime_snapshot_gaps["runtime-snapshot-gaps Advance snapshots and resource lifetime"]
    graph_snapshots["graph-snapshots Extend transactional snapshot coverage"]
    event_loop_restore["event-loop-restore Extend event-loop and resource restoration"]
    snapshot_history_branches["snapshot-history-branches Keep a bounded history of independent branches"]
    snapshot_history_replay["snapshot-history-replay Replay from a snapshot without repeating external effects"]
    cancellation_stale["cancellation-stale Reject stale completions across teardown and restore"]
  end
  subgraph phase_runtime_build_speed["runtime-build-speed Measure LSP latency"]
    lsp_rename_latency["lsp-rename-latency Measure compiler-source LSP rename latency"]
  end
  subgraph phase_http["http Evaluate a Nupp HTTP/1.1 client and server"]
    http_client["http-client Evaluate a Nupp HTTP/1.1 client"]
    http_server["http-server Evaluate a Nupp HTTP/1.1 server"]
  end
  spec_snapshot_identity[["spec snapshot-identity"]]
  math_library_values --> general_ffi
  math_library_values --> root_retirement
  math_library_values --> collector_units
  math_library_values --> io_diagnostics
  math_library_values --> zero_python
  math_library_values --> docs_tools
  general_ffi --> tls
  root_retirement --> tls
  collector_units --> tls
  io_diagnostics --> tls
  zero_python --> tls
  docs_tools --> tls
  general_ffi --> task_runtime
  root_retirement --> task_runtime
  collector_units --> task_runtime
  io_diagnostics --> task_runtime
  zero_python --> task_runtime
  docs_tools --> task_runtime
  general_ffi --> reactor
  root_retirement --> reactor
  collector_units --> reactor
  io_diagnostics --> reactor
  zero_python --> reactor
  docs_tools --> reactor
  tls --> process_file_layers
  task_runtime --> process_file_layers
  reactor --> process_file_layers
  tls --> io_os_library
  task_runtime --> io_os_library
  reactor --> io_os_library
  tls --> process_handle_representation
  task_runtime --> process_handle_representation
  reactor --> process_handle_representation
  process_file_layers --> shared_resources
  io_os_library --> shared_resources
  process_handle_representation --> shared_resources
  process_file_layers --> io_extensions
  io_os_library --> io_extensions
  process_handle_representation --> io_extensions
  shared_resources --> process_gc_retention_flake
  io_extensions --> process_gc_retention_flake
  process_gc_retention_flake --> graph_snapshots
  process_gc_retention_flake --> event_loop_restore
  process_gc_retention_flake --> snapshot_history_branches
  snapshot_history_branches --> snapshot_history_replay
  process_gc_retention_flake --> cancellation_stale
  graph_snapshots --> lsp_rename_latency
  event_loop_restore --> lsp_rename_latency
  snapshot_history_replay --> lsp_rename_latency
  cancellation_stale --> lsp_rename_latency
  lsp_rename_latency --> http_client
  lsp_rename_latency --> http_server
  spec_snapshot_identity --> snapshot_history_branches
```
<!-- /task-graph -->

## Tasks

- [x] `math-library-values` Give the core's C-library math functions a value form (**PHASE**)
  - Fixes [#296](https://github.com/nupp-lang/nupp/issues/296). The core's `math` table and the compiler's library value and alias lists carry `math.sin`, `math.cos`, `math.tan`, `math.asin`, `math.acos`, `math.atan`, `math.exp`, `math.log` and `math.fmod`, as they carry `math.sqrt`.
  - On the core, `local tan = math.tan` followed by `tan(x)`, and `math.sin(f(x))` where `f(x)` is a call, return the same results as the direct call with a plain operand, in ordinary code and in `@aot`.
  - In-process tests cover each of the nine functions read as a value, called through a local alias and called with a call argument, and each test fails without the fix.
- [ ] `runtime-contracts-tooling` Close the FFI, parity and tooling contract gaps (**PARALLEL**) (**PHASE**)
  - [x] `general-ffi` Finish native FFI coverage
    - Verify current native calls for stack arguments, narrow integer extension, small aggregates, callbacks, and Apple variadics.
    - Verify foreign handle lifetime and error propagation on the supported platforms with the current C bridge and libffi.
  - [x] `root-retirement` Verify root accounting and retirement
    - Exercise root enumeration, accounting and storage retirement under allocation pressure. Collector metadata can make progress independently of collected allocations.
  - [x] `collector-units` Cover collector edge cases deterministically
    - Use the existing collector fixtures to pin root retirement, weak references, finalizers and allocation during collection.
  - [x] `io-diagnostics` Finish file-method error coverage
    - Exercise receiver and argument positions for both method and explicit receiver calls. Preserve the published error and resource behavior on each affected platform.
  - [ ] `zero-python` Replace obsolete Python orchestration
    - Inventory the Python drivers still invoked by the native workflows. Move needed checks to existing Nupp test commands and retire unreachable drivers after preserving the covered assertions.
  - [x] `docs-tools` Close remaining native tool and rock-provider gaps
    - A test runs each documentation and development tool the native launcher supports, and each passes.
    - A test installs the rocks the repository requires through the pinned LuaRocks path.
- [ ] `runtime-contracts-values` Close the TLS, task and reactor runtime gaps (**PARALLEL**) (**PHASE**)
  - [ ] `tls` Review the remaining TLS provider contract
    - Tests on each supported host show that certificate verification refuses an untrusted certificate, and that asynchronous I/O and cancellation finish with no handle left open. Keep libcurl's bundled TLS behavior with the HTTP transport.
  - [ ] `task-runtime` Close remaining scheduling and supervision contracts
    - Check cancellation, protected errors and suspended cleanup across scope exit, timer completion, supervision and restore. Use the current coroutine APIs.
  - [ ] `reactor` Verify supported reactor platform backends
    - Exercise readiness, timeouts and completion ordering on kqueue, epoll and Windows with the shipped reactor and native bridge.
- [ ] `runtime-contracts-process` Close the process and file gaps (**PARALLEL**) (**PHASE**)
  - [ ] `process-file-layers` Verify cross-platform process and file cancellation
    - Cover cancellation of parked file and process operations, handle teardown and resource bounds on macOS, Linux and Windows.
  - [ ] `io-os-library` Park buffered `io` and `os` operations only when needed
    - Buffered reads and writes complete without parking when the buffer can satisfy them, and park only when the host must wait. Tests cover both paths in a task scope.
  - [x] `process-handle-representation` Document process handle identity across the two branches
    - Exercise type, tostring and io.type for open and closed processes on the actual core. Record intended differences in the public reference.
- [ ] `runtime-contracts-numbers` Close the shared resource and IO extension gaps (**PARALLEL**) (**PHASE**)
  - [ ] `shared-resources` Extend resource coverage for shared and moved values
    - Verify aligned storage, host lifetime and destination identity for supported buffers, userdata and restorable payloads.
  - [ ] `io-extensions` Close remaining stream and reader contracts
    - Test EOF, partial I/O, process status, closed handles and buffer ownership against the public Nupp `io` and `os` contracts on each supported host. Check failure results and cleanup without requiring Lua message text or stack numbering.
- [ ] `runtime-contracts-records` Close the process retention gap (**PARALLEL**) (**PHASE**)
  - [ ] `process-gc-retention-flake` Recheck process stream lifetime on release
    - Use the existing native process fixtures to reproduce any remaining stream retention failure. Keep the sentinel for a stream that drops its child early. Check pending reads, cancellation and shutdown without relying on a collector cycle.
### Snapshots, replacement and resource lifetime
- [ ] `runtime-snapshot-gaps` Advance snapshots and resource lifetime (**PARALLEL**) (**PHASE**)
  - [ ] `graph-snapshots` Extend transactional snapshot coverage
    - Keep packaged graph save and restore, durable hooks, buffered files, and supervised replace and fork covered.
    - Verify remaining resource rollback and cross-instance identity. Coordinated worker snapshots are owned by the worker plan.
  - [ ] `event-loop-restore` Extend event-loop and resource restoration
    - Cover pending events and resource codecs individually, including refusal and rollback when a host resource cannot be restored.
  - [ ] `snapshot-history` Build bounded snapshot history and rewind
    - [ ] `snapshot-history-branches` Keep a bounded history of independent branches
      - Depends on spec: `snapshot-identity`
      - Door: one-way: adds the public history object the Tecs snapshot plan names, whose API doesn't exist yet.
      - Following the Tecs snapshot plan, tests rewind to any retained snapshot on each of two independent branches, and the oldest snapshot past the retention bound is dropped.
      - A segment kept as recorded inputs between keyframes seeks to the state of an independent full capture at every tick, within the history byte budget. Keep the fixture, budget and expected states for the delta comparison. If deltas already exist, compare both representations over that fixture.
    - [ ] `snapshot-history-replay` Replay from a snapshot without repeating external effects
      - Following the Tecs snapshot plan, a replay from a retained snapshot reaches the same state as the first run, and a test shows each external effect happens once.
  - [ ] `cancellation-stale` Reject stale completions across teardown and restore
    - Exercise cancellation at checkpoints and stale native completions across worker teardown, restore and replacement.
### Latency and performance measurement
- [ ] `runtime-build-speed` Measure LSP latency (**PARALLEL**) (**PHASE**)
  - [ ] `lsp-rename-latency` Measure compiler-source LSP rename latency
    - Measure a rename in a large compiler module with warm semantic state, and retain the edit-set correctness receipt.
### Runtime and compilation experiments
- [ ] `http` Evaluate a Nupp HTTP/1.1 client and server (**PARALLEL**) (**PHASE**)
  - [ ] `http-client` Evaluate a Nupp HTTP/1.1 client
    - Protocol, readiness, cancellation and resource tests pass against both the Nupp client and the shipped libcurl client, with the public HTTP surface unchanged, and the comparison is recorded under `docs/evidence/http-client/`.
  - [ ] `http-server` Evaluate a Nupp HTTP/1.1 server
    - Protocol, readiness, cancellation and resource tests pass against the Nupp server, with the public HTTP surface unchanged, and the results are recorded under `docs/evidence/http-server/`.
