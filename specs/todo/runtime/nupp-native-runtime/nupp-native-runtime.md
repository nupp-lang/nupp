---
category: Runtime
projected: true
---

# Nupp native runtime

## Design

The accepted runtime runs on [`core-dev`](https://github.com/nupp-lang/nupp/tree/b0b437c80307f3096088327b9a77b3abe4f27331).
Nupp compiles the core to C and a native C toolchain builds it on all five
bootstrap targets. That is the runtime's build until the owned backend
builds it (`owned-runtime` in the
[partial-evaluation compiler](../../compiler/partial-evaluation-compiler.md#tasks)),
and generated C is then deleted. Nupp `main` at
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
[CI plan](../../testing/ci-reliability-and-speed.md#native-core-ci-follow-up)
owns its timings. The
[compiler build plan](../../compiler/shared-incremental-compiler.md#tasks)
owns self-build and frontend speed work.

### Current architecture

- The checker and shared graph own language semantics, effects, lowering and
  optimization. The core uses Nupp handlers and generated C. The
  [partial-evaluation compiler](../../compiler/partial-evaluation-compiler.md#design)
  derives the compiler, the JIT and the handlers from one definitional
  interpreter, and owns the JIT specialization tasks.
- The design is one route to machine code, shared by ahead-of-time builds
  and the JIT: source, core form, the partial evaluator, the
  [graph stage](../../compiler/partial-evaluation-compiler.md#graph-stage)
  and the
  [owned backend](../../../design/compiler/single-ir-cfg/nupp-owned-backend.md#design).
  The legacy lowerer and emitter, the CLIF text lowerer and the kernel and
  GPU emitters are deleted. Still in the tree until their tasks land:
  `functiongraph`, for the runtime's native units and for functions the
  evaluator refuses (`derived-aot-delete`); copy-and-patch stitching in the
  compiler process, which no running program enters
  (`graph-retire-stitching`); and generated C, which builds
  the runtime's machine code (`owned-runtime`, `delete-cemit`). No guest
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
  [allocation plan](../../performance/nupp-allocation-elimination.md#design)
  preserve the detailed contracts.

### HTTP delivery

The core HTTP client uses the [pinned libcurl transport](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/native/httpcurl/transport.c).
The [Nupp provider](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/provider/corehttp.nupp)
owns readiness and scheduling. The task below evaluates a Nupp HTTP/1.1
implementation against the shipped client.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_runtime_contracts_tooling["runtime-contracts-tooling Close the FFI, parity and tooling contract gaps"]
    general_ffi["general-ffi Finish native FFI coverage"]
    root_retirement["root-retirement Verify root accounting and retirement"]
    collector_units["collector-units Cover collector edge cases deterministically"]
    io_diagnostics["io-diagnostics Finish file-method error coverage"]
    zero_python["zero-python Replace obsolete Python orchestration"]
    docs_tools["docs-tools Close remaining native tool and rock-provider gaps"]
  end
  subgraph phase_runtime_contracts_values["runtime-contracts-values Close the value, TLS, image and task runtime gaps"]
    value_layouts["value-layouts Verify remaining value and packed-table layout contracts"]
    tls["tls Review the remaining TLS provider contract"]
    image_identity["image-identity Verify image identity and loader coverage"]
    memory_stress["memory-stress Verify collector retention under stress"]
    task_runtime["task-runtime Close remaining scheduling and supervision contracts"]
    reactor["reactor Verify supported reactor platform backends"]
  end
  subgraph phase_runtime_contracts_process["runtime-contracts-process Close the process, byte and metadata gaps"]
    process_file_layers["process-file-layers Verify cross-platform process and file cancellation"]
    io_os_library["io-os-library Park buffered io and os operations only when needed"]
    process_handle_representation["process-handle-representation Document process handle identity across the two branches"]
    byte_types["byte-types Verify remaining native byte storage cases"]
    nominal_metadata["nominal-metadata Verify nominal metadata in retained interfaces"]
    schema_roots["schema-roots Verify schema and prototype roots"]
  end
  subgraph phase_runtime_contracts_numbers["runtime-contracts-numbers Close the shared resource, IO extension and number model gaps"]
    shared_resources["shared-resources Extend resource coverage for shared and moved values"]
    io_extensions["io-extensions Close remaining stream and reader contracts"]
    number_model["number-model Cover f32 arithmetic semantics"]
    number_model_sized["number-model-sized Cover sized integer arithmetic semantics"]
    number_model_fma["number-model-fma Cover the number namespace and explicit fma"]
    math_library_values["math-library-values Give the core's C-library math functions a value form"]
  end
  subgraph phase_runtime_contracts_records["runtime-contracts-records Close the record, Lua difference and retention gaps"]
    records_structs["records-structs Enforce checked record and struct identity and borrowed views"]
    records_structs_layout["records-structs-layout Enforce checked record and struct layout and storage"]
    records_structs_writes["records-structs-writes Enforce record and struct write rules"]
    lua_library["lua-library Close documented Lua-subset library gaps"]
    io_os_results["io-os-results Match Lua results and errors at the io and os API"]
    lua_differences["lua-differences Keep Differences from Lua aligned with the shipped core"]
    process_gc_retention_flake["process-gc-retention-flake Recheck process stream lifetime under collection"]
  end
  subgraph phase_runtime_snapshot_gaps["runtime-snapshot-gaps Advance snapshots, replacement and resource lifetime"]
    graph_snapshots["graph-snapshots Extend transactional snapshot coverage"]
    event_loop_restore["event-loop-restore Extend event-loop and resource restoration"]
    hot_reload["hot-reload Extend safe-point hot reload"]
    snapshot_history_branches["snapshot-history-branches Keep a bounded history of independent branches"]
    snapshot_history_replay["snapshot-history-replay Replay from a snapshot without repeating external effects"]
    cancellation_stale["cancellation-stale Reject stale completions across teardown and restore"]
  end
  subgraph phase_runtime_build_speed["runtime-build-speed Measure LSP latency and runtime performance"]
    lsp_rename_latency["lsp-rename-latency Measure compiler-source LSP rename latency"]
    benchmark_suite["benchmark-suite Publish a measured native comparison suite"]
  end
  subgraph phase_gc_measure_then_tune["gc-measure-then-tune Measure collection and allocation, then tune the collector"]
    generational_gc["generational-gc Measure and verify generational collection"]
    allocation_fast_path["allocation-fast-path Measure inline allocation fast paths"]
    gc_tuning["gc-tuning Tune the collector after allocation measurements"]
  end
  subgraph phase_runtime_tier_measurements["runtime-tier-measurements Measure frame layouts, backend quality, graph optimizations and result destinations"]
    frame_layouts["frame-layouts Validate frame and task layout changes"]
    backend_quality["backend-quality Measure the owned machine backend"]
    graph_optimizations["graph-optimizations Measure shared graph optimizations"]
    result_destinations["result-destinations Support caller-owned result destinations across tiers"]
  end
  subgraph phase_http["http Evaluate a Nupp HTTP/1.1 client and server"]
    http_client["http-client Evaluate a Nupp HTTP/1.1 client"]
    http_server["http-server Evaluate a Nupp HTTP/1.1 server"]
  end
  subgraph phase_target_parity["target-parity Verify browser, Wasm, GPU and target-specific delivery"]
    target_parity["target-parity Verify browser, Wasm, GPU and target-specific delivery"]
  end
  spec_landing_stage_1[["spec landing-stage-1"]]
  general_ffi --> value_layouts
  root_retirement --> value_layouts
  collector_units --> value_layouts
  io_diagnostics --> value_layouts
  zero_python --> value_layouts
  docs_tools --> value_layouts
  general_ffi --> tls
  root_retirement --> tls
  collector_units --> tls
  io_diagnostics --> tls
  zero_python --> tls
  docs_tools --> tls
  general_ffi --> image_identity
  root_retirement --> image_identity
  collector_units --> image_identity
  io_diagnostics --> image_identity
  zero_python --> image_identity
  docs_tools --> image_identity
  general_ffi --> memory_stress
  root_retirement --> memory_stress
  collector_units --> memory_stress
  io_diagnostics --> memory_stress
  zero_python --> memory_stress
  docs_tools --> memory_stress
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
  value_layouts --> process_file_layers
  tls --> process_file_layers
  image_identity --> process_file_layers
  memory_stress --> process_file_layers
  task_runtime --> process_file_layers
  reactor --> process_file_layers
  value_layouts --> io_os_library
  tls --> io_os_library
  image_identity --> io_os_library
  memory_stress --> io_os_library
  task_runtime --> io_os_library
  reactor --> io_os_library
  value_layouts --> process_handle_representation
  tls --> process_handle_representation
  image_identity --> process_handle_representation
  memory_stress --> process_handle_representation
  task_runtime --> process_handle_representation
  reactor --> process_handle_representation
  value_layouts --> byte_types
  tls --> byte_types
  image_identity --> byte_types
  memory_stress --> byte_types
  task_runtime --> byte_types
  reactor --> byte_types
  value_layouts --> nominal_metadata
  tls --> nominal_metadata
  image_identity --> nominal_metadata
  memory_stress --> nominal_metadata
  task_runtime --> nominal_metadata
  reactor --> nominal_metadata
  value_layouts --> schema_roots
  tls --> schema_roots
  image_identity --> schema_roots
  memory_stress --> schema_roots
  task_runtime --> schema_roots
  reactor --> schema_roots
  process_file_layers --> shared_resources
  io_os_library --> shared_resources
  process_handle_representation --> shared_resources
  byte_types --> shared_resources
  nominal_metadata --> shared_resources
  schema_roots --> shared_resources
  process_file_layers --> io_extensions
  io_os_library --> io_extensions
  process_handle_representation --> io_extensions
  byte_types --> io_extensions
  nominal_metadata --> io_extensions
  schema_roots --> io_extensions
  process_file_layers --> number_model
  io_os_library --> number_model
  process_handle_representation --> number_model
  byte_types --> number_model
  nominal_metadata --> number_model
  schema_roots --> number_model
  process_file_layers --> number_model_sized
  io_os_library --> number_model_sized
  process_handle_representation --> number_model_sized
  byte_types --> number_model_sized
  nominal_metadata --> number_model_sized
  schema_roots --> number_model_sized
  process_file_layers --> number_model_fma
  io_os_library --> number_model_fma
  process_handle_representation --> number_model_fma
  byte_types --> number_model_fma
  nominal_metadata --> number_model_fma
  schema_roots --> number_model_fma
  process_file_layers --> math_library_values
  io_os_library --> math_library_values
  process_handle_representation --> math_library_values
  byte_types --> math_library_values
  nominal_metadata --> math_library_values
  schema_roots --> math_library_values
  shared_resources --> records_structs
  io_extensions --> records_structs
  number_model --> records_structs
  number_model_sized --> records_structs
  number_model_fma --> records_structs
  math_library_values --> records_structs
  shared_resources --> records_structs_layout
  io_extensions --> records_structs_layout
  number_model --> records_structs_layout
  number_model_sized --> records_structs_layout
  number_model_fma --> records_structs_layout
  math_library_values --> records_structs_layout
  shared_resources --> records_structs_writes
  io_extensions --> records_structs_writes
  number_model --> records_structs_writes
  number_model_sized --> records_structs_writes
  number_model_fma --> records_structs_writes
  math_library_values --> records_structs_writes
  shared_resources --> lua_library
  io_extensions --> lua_library
  number_model --> lua_library
  number_model_sized --> lua_library
  number_model_fma --> lua_library
  math_library_values --> lua_library
  lua_library --> io_os_results
  io_os_results --> lua_differences
  shared_resources --> process_gc_retention_flake
  io_extensions --> process_gc_retention_flake
  number_model --> process_gc_retention_flake
  number_model_sized --> process_gc_retention_flake
  number_model_fma --> process_gc_retention_flake
  math_library_values --> process_gc_retention_flake
  records_structs --> graph_snapshots
  records_structs_layout --> graph_snapshots
  records_structs_writes --> graph_snapshots
  lua_differences --> graph_snapshots
  process_gc_retention_flake --> graph_snapshots
  records_structs --> event_loop_restore
  records_structs_layout --> event_loop_restore
  records_structs_writes --> event_loop_restore
  lua_differences --> event_loop_restore
  process_gc_retention_flake --> event_loop_restore
  records_structs --> hot_reload
  records_structs_layout --> hot_reload
  records_structs_writes --> hot_reload
  lua_differences --> hot_reload
  process_gc_retention_flake --> hot_reload
  records_structs --> snapshot_history_branches
  records_structs_layout --> snapshot_history_branches
  records_structs_writes --> snapshot_history_branches
  lua_differences --> snapshot_history_branches
  process_gc_retention_flake --> snapshot_history_branches
  snapshot_history_branches --> snapshot_history_replay
  records_structs --> cancellation_stale
  records_structs_layout --> cancellation_stale
  records_structs_writes --> cancellation_stale
  lua_differences --> cancellation_stale
  process_gc_retention_flake --> cancellation_stale
  graph_snapshots --> lsp_rename_latency
  event_loop_restore --> lsp_rename_latency
  hot_reload --> lsp_rename_latency
  snapshot_history_replay --> lsp_rename_latency
  cancellation_stale --> lsp_rename_latency
  graph_snapshots --> benchmark_suite
  event_loop_restore --> benchmark_suite
  hot_reload --> benchmark_suite
  snapshot_history_replay --> benchmark_suite
  cancellation_stale --> benchmark_suite
  lsp_rename_latency --> generational_gc
  benchmark_suite --> generational_gc
  lsp_rename_latency --> allocation_fast_path
  benchmark_suite --> allocation_fast_path
  generational_gc --> gc_tuning
  allocation_fast_path --> gc_tuning
  gc_tuning --> frame_layouts
  gc_tuning --> backend_quality
  gc_tuning --> graph_optimizations
  gc_tuning --> result_destinations
  frame_layouts --> http_client
  backend_quality --> http_client
  graph_optimizations --> http_client
  result_destinations --> http_client
  frame_layouts --> http_server
  backend_quality --> http_server
  graph_optimizations --> http_server
  result_destinations --> http_server
  http_client --> target_parity
  http_server --> target_parity
  spec_landing_stage_1 --> zero_python
  spec_landing_stage_1 --> docs_tools
  spec_landing_stage_1 --> value_layouts
  spec_landing_stage_1 --> tls
  spec_landing_stage_1 --> image_identity
  spec_landing_stage_1 --> memory_stress
  spec_landing_stage_1 --> task_runtime
  spec_landing_stage_1 --> reactor
  spec_landing_stage_1 --> process_file_layers
  spec_landing_stage_1 --> io_os_library
  spec_landing_stage_1 --> byte_types
  spec_landing_stage_1 --> nominal_metadata
  spec_landing_stage_1 --> schema_roots
  spec_landing_stage_1 --> shared_resources
  spec_landing_stage_1 --> io_extensions
  spec_landing_stage_1 --> number_model
  spec_landing_stage_1 --> number_model_sized
  spec_landing_stage_1 --> number_model_fma
  spec_landing_stage_1 --> records_structs
  spec_landing_stage_1 --> records_structs_layout
  spec_landing_stage_1 --> records_structs_writes
  spec_landing_stage_1 --> lua_library
  spec_landing_stage_1 --> process_gc_retention_flake
  spec_landing_stage_1 --> graph_snapshots
  spec_landing_stage_1 --> event_loop_restore
  spec_landing_stage_1 --> hot_reload
  spec_landing_stage_1 --> snapshot_history_branches
  spec_landing_stage_1 --> cancellation_stale
  spec_landing_stage_1 --> lsp_rename_latency
  spec_landing_stage_1 --> benchmark_suite
  spec_landing_stage_1 --> generational_gc
  spec_landing_stage_1 --> allocation_fast_path
  spec_landing_stage_1 --> frame_layouts
  spec_landing_stage_1 --> backend_quality
  spec_landing_stage_1 --> graph_optimizations
  spec_landing_stage_1 --> result_destinations
  spec_landing_stage_1 --> http_client
  spec_landing_stage_1 --> http_server
  spec_landing_stage_1 --> target_parity
```
<!-- /task-graph -->

## Tasks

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
  - [ ] `math-library-values` Give the core's C-library math functions a value form
    - Fixes [#296](https://github.com/nupp-lang/nupp/issues/296). The core's `math` table and the compiler's library value and alias lists carry `math.sin`, `math.cos`, `math.tan`, `math.asin`, `math.acos`, `math.atan`, `math.exp`, `math.log` and `math.fmod`, as they carry `math.sqrt`.
    - On the core, `local tan = math.tan` followed by `tan(x)`, and `math.sin(f(x))` where `f(x)` is a call, return the same results as the direct call with a plain operand, in ordinary code and in `@aot`.
    - In-process tests cover each of the nine functions read as a value, called through a local alias and called with a call argument, and each test fails without the fix.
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
    - Measure target-specific compile time and code quality against a pinned `clang -O2` on the same graph. This task starts after `delete-cemit`, so clang compiles the C rendering of the graph that the partial-evaluation compiler's `clang-comparison` keeps as a test tool. Parity is the owned backend's goal: a function that runs slower than clang's is recorded as a defect with its cause.
    - The numbers, functions, targets, host and settings are recorded under `docs/evidence/backend-quality/`.
  - [ ] `graph-optimizations` Measure shared graph optimizations
    - Depends on spec: `landing-stage-1`
    - Use paired measurements for frame write-back, typed calls and grouped exits in graph-stage code, built ahead of time and at run time. Preserve recovery at the interpreter boundary.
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
- [ ] `target-parity` Verify browser, Wasm, GPU and target-specific delivery (**MANUAL**) (**PHASE**)
  - Depends on spec: `landing-stage-1`
  - Record real browser and GPU runs and explicit SIMD coverage on each claimed target. GPU runs use the map kernels `gpu-map-kernels` rebuilds over the evaluator's graph, and the vectorizer (`graph-vectorize`) is covered beside explicit SIMD.
  - Where a target promises no-codegen delivery, exercise it with executable memory denied. Claim a console ABI only after testing it with its SDK.
