---
repo: nupp
category: Runtime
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

On 2026-12-03 the
[required matrix](https://github.com/nupp-lang/nupp/actions/runs/47197511688)
on [`core-dev` at `b0b437c80`](https://github.com/nupp-lang/nupp/commit/b0b437c80307f3096088327b9a77b3abe4f27331)
finished with 39 passing jobs and five skips. Linux ARM64 and Windows x64
worker gates passed, including the [Windows packaged scheduler case](https://github.com/nupp-lang/nupp/actions/runs/47197511688/job/144591253211)
after the record transfer fix.
[Linux ARM64 stage 2](https://github.com/nupp-lang/nupp/actions/runs/47197511688/job/144584248883)
reproduced the stage 1 compiler and runtime outputs byte for byte.

The catalog follow-up streams results, shares compiled kernels, and
splits the compiler workloads across macOS jobs. Focused local Mac
checks passed. A full hosted run of the repaired catalog remains open.
The [CI plan](../../testing/ci-reliability-and-speed.md#native-core-ci-follow-up)
records the measured follow-up work.

### Current architecture

- The checker and shared graph own language semantics, effects, lowering and
  optimization. The core uses Nupp handlers and generated C. Future native
  tiers share those semantics and can use the owned machine backend.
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
- The [runtime contracts](nupp-runtime-contracts.md#design),
  [snapshot plan](vm-snapshots-rewind-tecs.md#design), and
  [allocation plan](../../performance/nupp-allocation-elimination.md#design)
  preserve the detailed contracts.

### HTTP delivery

The core HTTP client uses the [pinned libcurl transport](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/native/httpcurl/transport.c).
The [Nupp provider](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/provider/corehttp.nupp)
owns readiness and scheduling. The task below evaluates a Nupp HTTP/1.1
implementation against the shipped client.

## Tasks

- [ ] `runtime-post-landing` Advance independent runtime work (**PARALLEL**)
  - [ ] `runtime-contract-gaps` Close runtime and platform contract gaps (**PARALLEL**)
    - [ ] `general-ffi` Finish native FFI coverage (**MANUAL**)
      - Verify current native calls for stack arguments, narrow integer extension, small aggregates, callbacks, and Apple variadics.
      - Verify foreign handle lifetime and error propagation on the supported platforms with the current C bridge and libffi.
    - [ ] `target-parity` Verify browser, Wasm, GPU and target-specific delivery (**MANUAL**)
      - Record real browser and GPU runs and explicit SIMD coverage on each claimed target.
      - Where a target promises no-codegen delivery, exercise it with executable memory denied. Claim a console ABI only after testing it with its SDK.
    - [ ] `root-retirement` Verify root accounting and retirement (**MANUAL**)
      - Exercise root enumeration, accounting and storage retirement under allocation pressure. Collector metadata can make progress independently of collected allocations.
    - [ ] `collector-units` Cover collector edge cases deterministically
      - Use the existing collector fixtures to pin root retirement, weak references, finalizers and allocation during collection.
    - [ ] `io-diagnostics` Finish file-method error coverage (**MANUAL**)
      - Exercise receiver and argument positions for both method and explicit receiver calls. Preserve the published error and resource behavior on each affected platform.
    - [ ] `zero-python` Replace obsolete Python orchestration (**MANUAL**)
      - Inventory the Python drivers still invoked by the native workflows. Move needed checks to existing Nupp test commands and retire unreachable drivers after preserving the covered assertions.
    - [ ] `docs-tools` Close remaining native tool and rock-provider gaps (**MANUAL**)
      - Verify the supported documentation and development tools on the native launcher. Review the pinned LuaRocks path and retain required dependency behavior.
    - [ ] `value-layouts` Verify remaining value and packed-table layout contracts (**MANUAL**)
      - Exercise exact numeric subtype and equality, reference identity, and packed array switches on the core. Leave the built-in Set work with its owning spec.
    - [ ] `tls` Review the remaining TLS provider contract (**MANUAL**)
      - Validate certificate verification, asynchronous I/O and cancellation on each supported host. Keep libcurl's bundled TLS behavior with the HTTP transport.
    - [ ] `image-identity` Verify image identity and loader coverage (**MANUAL**)
      - Cover code and shape identity, source maps, plugin loading and the preceding pinned image decoder at the actual load and admission boundaries.
    - [ ] `lua-library` Close documented Lua-subset library gaps (**MANUAL**)
      - Add independent reference Lua 5.5 comparisons for intended compatibility and document Nupp-specific behavior.
    - [ ] `memory-stress` Verify collector retention under stress (**MANUAL**)
      - Use collect-at-every-allocation and controlled retention tests, with explicit roots and reproducible workload bounds.
    - [ ] `task-runtime` Close remaining scheduling and supervision contracts (**MANUAL**)
      - Check cancellation, protected errors and suspended cleanup across scope exit, timer completion, supervision and restore. Use the current coroutine APIs.
    - [ ] `reactor` Verify supported reactor platform backends (**MANUAL**)
      - Exercise readiness, timeouts and completion ordering on kqueue, epoll and Windows with the shipped reactor and native bridge.
    - [ ] `process-file-layers` Verify cross-platform process and file cancellation (**MANUAL**)
      - Cover cancellation of parked file and process operations, handle teardown and resource bounds on macOS, Linux and Windows.
    - [ ] `io-os-library` Close remaining `io` and `os` contracts (**MANUAL**)
      - Verify buffered operations park only when necessary, and cover Lua-compatible results and errors at the public API.
    - [ ] `process-handle-representation` Document process handle identity across the two branches (**MANUAL**)
      - Exercise type, tostring and io.type for open and closed processes on the actual core. Record intended differences in the public reference.
    - [ ] `byte-types` Verify remaining native byte storage cases (**MANUAL**)
      - Cover shared backing, moves, retained views and resource ownership using the current byte-type API and the native worker transport.
    - [ ] `nominal-metadata` Verify nominal metadata in retained interfaces (**MANUAL**)
      - Exercise reconstructed generic members, effects and instantiated nominal identity across recorded interface reuse.
    - [ ] `schema-roots` Verify schema and prototype roots (**MANUAL**)
      - Exercise retained prototypes, weak modes and metamethod roots under collection using the already shipped metatable-freeze behavior.
    - [ ] `shared-resources` Extend resource coverage for shared and moved values (**MANUAL**)
      - Verify aligned storage, host lifetime and destination identity for supported buffers, userdata and restorable payloads.
    - [ ] `io-extensions` Close remaining stream and reader contracts (**MANUAL**)
      - Exercise EOF, errors, partial I/O, process streams and buffer ownership on the public io API.
    - [ ] `number-model` Complete sized-number semantics and coverage (**MANUAL**)
      - Inventory current fixed-width operations and cover remaining f32 and sized arithmetic, namespace and explicit fma contracts.
    - [ ] `records-structs` Complete checked record and struct semantics (**MANUAL**)
      - Use the struct-reference and table design criteria for identity, borrowed views, layout, storage and write enforcement.
    - [ ] `lua-differences` Keep Differences from Lua aligned with the shipped core (**MANUAL**)
      - Document verified language and library differences, including metatable freezing and coroutine behavior.
    - [ ] `process-gc-retention-flake` Recheck process stream lifetime under collection
      - Use the existing native process fixtures to reproduce any remaining stream retention failure. Keep the sentinel for a stream that drops its child early.
    ### Snapshots, replacement and resource lifetime
  - [ ] `runtime-snapshot-gaps` Advance snapshots, replacement and resource lifetime (**PARALLEL**)
    - [ ] `graph-snapshots` Extend transactional snapshot coverage (**MANUAL**)
      - Keep packaged graph save and restore, durable hooks, buffered files, and supervised replace and fork covered.
      - Verify remaining resource rollback and cross-instance identity. Coordinated worker snapshots are owned by the worker plan.
    - [ ] `event-loop-restore` Extend event-loop and resource restoration
      - Cover pending events and resource codecs individually, including refusal and rollback when a host resource cannot be restored.
    - [ ] `hot-reload` Extend safe-point hot reload (**MANUAL**)
      - Verify invalidation of inlined bodies, layout refusal or migration, and pending task/schema behavior. Retain published safe-point replacement coverage.
    - [ ] `snapshot-history` Build bounded snapshot history and rewind
      - Use the Tecs snapshot plan for independent branches, bounded retention, deterministic replay and suppression of repeated external effects.
    - [ ] `cancellation-stale` Reject stale completions across teardown and restore (**MANUAL**)
      - Exercise cancellation at checkpoints and stale native completions across worker teardown, restore and replacement.
    ### Compiler build speed and measurement
  - [ ] `runtime-build-speed` Measure compiler build speed and runtime performance (**PARALLEL**)
    - [ ] `cold-rebuild` Measure and reduce cold compiler self-build to under 120 seconds (**MANUAL**)
      - Measure a usable generated-C compiler built from the pinned seed on a provisioned host with empty compiler caches.
      - Report phase timing, machine and process limits. Keep the accepted 388.04-second measurement as a dated comparison.
    - [ ] `frontend-build-speed` Reduce checking and lowering work (**MANUAL**)
      - Compare clean, warm unchanged, private-body and exported-interface edits on matching compilers.
      - Preserve diagnostics, emitted semantics, bootstrap compatibility and reuse the existing checker, pieces and linker.
    - [ ] `lsp-rename-latency` Measure compiler-source LSP rename latency
      - Measure a rename in a large compiler module with warm semantic state, and retain the edit-set correctness receipt.
    - [ ] `benchmark-suite` Publish a measured native comparison suite (**MANUAL**)
      - Pin representative runtimes, workload inputs and reference controls. Report time and memory with the target, host, and settings.
    ### Runtime and compilation experiments
  - [ ] `runtime-tier-experiments` Advance runtime and compilation experiments (**PARALLEL**)
    - [ ] `generational-gc` Measure and verify generational collection (**MANUAL**)
      - Use the shipped minor and incremental modes. Keep full collection and collect-at-every-allocation as controls. Measure minor collection latency, promotion, remembered sets, and retained memory.
    - [ ] `gc-tuning` Tune the collector after allocation measurements (**MANUAL**)
      - Compare pause, throughput and resident memory before adopting tuning or compressed references.
    - [ ] `frame-layouts` Validate frame and task layout changes
      - Document root tracing and call/return behavior for any scoped or frame-resident storage introduced by the allocation plan.
    - [ ] `backend-quality` Measure the owned machine backend (**MANUAL**)
      - Measure target-specific compile time and code quality against generated C for equivalent supported functions.
    - [ ] `graph-optimizations` Measure shared graph optimizations (**MANUAL**)
      - Use paired measurements for frame write-back, typed calls and grouped exits. Preserve recovery at the interpreter boundary.
    - [ ] `numeric-loop-specialization` Specialize statically known numeric loops (**MANUAL**)
      - Eliminate unreachable arms using checked facts and preserve overflow, zero-step diagnoses and exact numeric behavior.
    - [ ] `typed-hot-code` Prototype typed hot-code compilation
      - Measure guards and uncommon exits using representative shapes and fallback paths.
    - [ ] `metamethod-specialization` Specialize metamethod and contract sites
      - Guard on observed identity and invalidate when assumptions change. Cover dynamic fallback.
    - [ ] `generator-fusion` Prototype generator fusion
      - Compare yielded values, cleanup and suspension under fused and unfused execution.
    - [ ] `osr-background-jit` Evaluate guarded inlining and background JIT (**MANUAL**)
      - Validate on-stack entry, publication, invalidation and recovery. Measure scheduling cost and generated code separately.
    - [ ] `result-destinations` Support caller-owned result destinations across tiers
      - Verify rooting, aliasing and rollback of partly constructed results.
    - [ ] `allocation-fast-path` Measure inline allocation fast paths
      - Preserve collection accounting, safepoints and slow-path behavior while measuring representative cases.
    - [ ] `shape-probes` Verify compiled shape probes
      - Keep probes valid across mutation, replacement and collection.
    - [ ] `bounded-specialization` Bound specialization work and retention
      - Apply deterministic code and cache budgets and preserve fallback when admission fails.
    - [ ] `http` Evaluate a Nupp HTTP/1.1 client and server (**MANUAL**)
      - Preserve the public HTTP surface and compare against the shipped libcurl client using protocol, readiness, cancellation and resource tests.
  - [ ] `runtime-derived-tier` Demonstrate a derived native tier
    - [ ] `residual-loader` Validate residual template loading
      - Check template operands, provenance, layouts and recovery descriptors before publishing executable code.
    - [ ] `residual-graphs` Derive residual graphs from shared handlers
      - Use shared handlers and graph semantics. Compare outputs and exits with interpreter fixtures.
    - [ ] `baseline-tier` Prototype a residual baseline tier
      - Run the supported subset with frames, roots, exits and suspensions intact and measure runtime and compilation costs.
    - [ ] `derived-aot` Verify a compiler build using derived AOT
      - Exercise a self-build with the derived tier and verify compiler outputs against the generated-C baseline on the affected hosts.

## Retired migration tasks

The [accepted flip](../../../done/runtime/native-core-landing.md#native-runtime-landing) covers ordinary whole-language execution, the packaged
runner, the native worker foundation and compiler self-hosting. The
[landing receipt](../../../done/runtime/native-core-landing.md#native-runtime-landing) retains those results. Open
specialized worker and snapshot work stays with its owning specs.

The workspace and Rust bridge were deleted. The frozen-emitter parallel
AOT coordination and seed6-only pre-flip procedure are superseded by the
generated-C build and published native pins.


## Completed work

<details>
<summary>Earlier completion records</summary>

These tasks were marked complete before the toolkit migration. Their IDs
and acceptance criteria are kept with the spec.

- [x] `nonreturning-bodies` Nonreturning checked bodies
- [x] `main-integration` Current main & completed source cuts
- [x] `protected-callable-tables` Dispatch callable tables across packed and protected calls
  - Keep the callable snapshot before evaluating its handler and arguments.
  - Insert the receiver without overwriting fixed arguments, result slots or the xpcall handler; enforce a consistent user-versus-implicit argument bound.
  - Preserve protected status and error behavior for functions, wrapped coroutines, callable tables and invalid callees; record any remaining Lua differences.
- [x] `qualified-record-captures` Initialize captures of qualified record classes
  - Allocate the shared class cell before creating methods that capture it.
  - Publish the fully initialized class to its qualified namespace.
  - Preserve local and nested record construction and capture identity.
- [x] `core-runtime-code-loading` Load Lua source at runtime on the core (loadstring/loadfile/load)
  - load, loadstring and loadfile of Lua source execute on the core with Lua's chunk, environment and error contracts.
  - The testrunner inventory reports no loadstring/loadfile externals or owners.
  - tests/run.lua loads and starts on the core under the packaged runner.
- [x] `runner-assignment-targets` Admit the remaining assignment targets in core lowering
  - Every assignment target the checker admits in those modules lowers on the core.
  - The testrunner inventory reports zero owners in this family on the integrated head.
  - A focused graph regression and an actual-core fixture cover the admitted form in normal/spill and collector modes; existing guest cases stay green.
  - Zero new compiler duplicate groups on touched files.
- [x] `runner-checked-callsites-net` Give io.net and TLS calls checked callsites on the core
  - io.net and TLS session calls carry checked callsites and lower on the core.
  - The testrunner inventory reports zero owners in this family on the integrated head.
  - A focused graph regression and an actual-core fixture cover the admitted form in normal/spill and collector modes; existing guest cases stay green.
  - Zero new compiler duplicate groups on touched files.
- [x] `runner-dynamic-numeric-for` Lower numeric for loops whose initial value is not statically numeric
  - A numeric for with a dynamically typed initial value lowers with Lua's coercion and error behavior.
  - The testrunner inventory reports zero owners in this family on the integrated head.
  - A focused graph regression and an actual-core fixture cover the admitted form in normal/spill and collector modes; existing guest cases stay green.
  - Zero new compiler duplicate groups on touched files.
- [x] `runner-residual-lowering` Clear the residual single-owner lowering refusals in the runner
  - Each listed cause either lowers on the core or is replaced by a supported equivalent that main accepts.
  - The testrunner inventory reports zero owners in this family on the integrated head.
  - A focused graph regression and an actual-core fixture cover the admitted form in normal/spill and collector modes; existing guest cases stay green.
  - Zero new compiler duplicate groups on touched files.
- [x] `runner-union-field-reads` Admit field reads on union-typed values in core lowering
  - A field read on a union-typed value lowers through the runtime name-key path the checked union admits (matching borrowed-union field layout where it applies).
  - The testrunner inventory reports zero owners in this family on the integrated head.
  - A focused graph regression and an actual-core fixture cover the admitted form in normal/spill and collector modes; existing guest cases stay green.
  - Zero new compiler duplicate groups on touched files.
- [x] `module-loading` Module loading, cycles & exports
- [x] `native-loader` Native derivation & untrusted loader admission
- [x] `workload-prerequisites` Implemented workload execution prerequisites
- [x] `worker-main` Main worker/channel API & thread<F>
- [x] `core-string-method-errors` Preserve dynamic string-method error context
  - Match Lua 5.5 method argument numbering and caller positions for errorsMethods.
  - Keep function-value calls, direct calls, replaced string methods and protected-call boundaries correct.
  - Use checked source identity for canonical forwarding; preserve physical frames and cleanup.

- [x] `acquisition-cleanup` Interrupted-acquisition resource cleanup
- [x] `open-protected-results` Preserve complete protected result packs
  - Preserve zero, one and many results, nil positions, identity errors and wrapped coroutine packs at typed/open/any boundaries.
  - Keep all returned values rooted while affine owners are destroyed and keep cancellation from being caught as a normal protected error.
  - Preserve legacy fixed calls and source error boundaries; represent zero returns without allocating an empty table.
- [x] `protected-call-packs` Preserve packs through protected calls
  - Keep callee and message-handler snapshots in Lua evaluation order across nested argument calls.
  - Preserve nil positions, zero arguments, fixed prefixes and full open result packs on success and failure.
  - Keep protected unwinding, wrapped coroutines, cancellation and affine cleanup behavior intact; pass normal/spill/collector fixtures.

- [x] `guest-tail-call-locations` Preserve logical guest tail calls in error locations
  - Recognize an unparenthesized single returned guest call; retain frames with lexical cleanup.
  - Skip marked callers for error levels while retaining the protected target and refusing to walk past its boundary.
  - Keep old diagnostic envelopes readable and reject unknown flag bits.
  - Do not change physical frame allocation, ownership, GC roots, frozen Rust or worker implementation. Physical tail-call frame reuse remains separate work.
- [x] `core-suspension-scheduler-bridge` Make the core's task scheduler a nupp.suspension handler
  - Inside a core coroutine.scope task, suspension.handled() is true and suspension.suspend parks only that task; other runnable and timer tasks run.
  - Context sources registered by a parked wait are polled by the core loop; the loop sleeps in the reactor rather than spinning when no source made progress.
  - Cancellation and scope deadlines reach a task parked through nupp.suspension and drain its park exactly once.
  - processlines passes on the actual core (expected 0x7FFF0000000003FF) in normal/spill and collector modes, with processpopen/processhandle/processlayer/processexecute and the tasks fixtures still passing.
  - No workers/channels changes (owned elsewhere) and no frozen Rust VM features.

- [x] `six-workloads` Current-head six-workload acceptance
- [x] `core-coroutine-inheritance` Adopt main coroutine constructor inheritance on the core
  - Preserve main create/wrap types, argument/yield/result packs, failure identity and public function identity.
  - Inherit the creating installation, skip closed installations and avoid acquiring handlers at resume time.
  - Cancel and drain inherited waits once when the creating installation closes, including normal/spill and collector stress.
  - Keep worker implementation with its owner and add no frozen Rust VM features.
- [x] `core-process-cooperative-waits` Make process iteration and waiting cooperative
  - In a task scope, process line iteration parks while waiting and unrelated runnable tasks continue; preserve formats, cursor sharing, EOF and error behavior.
  - Explicit process close stays @nosuspend like every library close (owner decision 2026-11-08); its documentation gives wait-then-close as the cooperative pattern, and close after a settled exit does not wait.
  - Preserve the blocking fallback where no handler can park the caller.
  - Cover cancellation, deadlines and interrupted cleanup without descriptor/child leaks; keep finalizer cleanup separate from normal explicit calls.
  - Pass actual native task/reactor/process acceptance in normal/spill and collector modes before marking this complete.

- [x] `core-process-provider` Run main process ownership and I/O on the core
  - Use main process implementation and public API rather than exposing the older core facade as an equivalent replacement.
  - Preserve nonblocking pipe progress, deadlines, signal status, repeated close and reap, affine drop and interrupted-acquisition cleanup.
  - Pass full callarguments and process-oriented native fixtures in normal/spill and collector modes.

- [x] `publish-core-seed` Publish and verify the core seed (**MANUAL**)
  - Publish & verify the core seed
  - The work meets the relevant [W6 The flip design](#design) criteria.
- [x] `runtime-flip` Deliver the native runtime (**MANUAL**)
  - The owner verifies the whole package against the design and its component evidence.
  - After core acceptance and the verified accepting seed, move stage zero and delete the frozen Rust runtime, Cranelift/CLIF and retired Lua paths in one coherent change.
  - The work meets the relevant [W6 The flip design](#design) criteria.

- [x] `nupp-native-runtime-group-11` Build and reuse the compiler AOT seed
  - [x] `compiler-build-seed` Keep the build compiler stable through edit loops
    - Validate the selected seed generation format, linked receipt and runtime/image hashes.
    - Keep publication race checks against the previously selected compiler, independently of the chosen build compiler.
    - Record the actual build compiler in new receipts; retain genuine source-at-build-start provenance.
    - Reject unsupported/malformed/missing selections without changing current; measure identical-output full usable builds before claiming speedup.
  - [x] `compiler-aot-reuse` Reuse compiler AOT for identical verified inputs
    - Invalidate reuse when image, tool, target, backend mode or relevant native inputs change.
    - Rebuild on missing or corrupt artifacts; preserve complete function manifests, GC maps and publication checks.
    - Retain genuine compiler provenance and measure the same full usable-build workload before claiming improvement.

- [x] `coroutines` Core coroutine execution for C1–C5
  - Core coroutine execution (C1–C5)
- [x] `affine-cleanup` Affine scope & error cleanup
- [x] `effect-recovery` Effect & recovery metadata
- [x] `lua-oracle` Reference Lua 5.5 oracle
- [x] `control-gc-arrays` Control / GC / arrays integrated
- [x] `ids-check-reuse` Stale rebuild & checked-source reuse
- [x] `float-format` Exact float formatting
- [x] `checker-float-accumulate-hole` Checker accepts an integer local accumulating a float
- [x] `checker-interface-history` Checked interface depends on check history
- [x] `chunk-library-capabilities` Capability policy for loaded chunks' library calls
- [x] `clitest-private-failures` Fix clitest failures on the private native branch
- [x] `nupp-native-runtime-group-19` Verify the compiler CLI on the core
  - [x] `nupp-native-runtime-group-18` Build the CLI and its C declarations (**PARALLEL**)
    - [x] `compiler-build-on-core` Run the compiler CLI build on the core
      - Run the compiler CLI build on the core
    - [x] `core-cdecl` C declarations on the core: port the VM cdecl service to Nupp
      - C declarations on the core: port the VM cdecl service to Nupp
  - [x] `compiler-cli-on-core` Run the compiler CLI (check/build) on the core
    - Run the compiler CLI (check/build) on the core
- [x] `compiler-duplicates` Compiler duplicate regression gate
- [x] `compiler-self-build-on-core` Build the compiler project itself on the core (**MANUAL**)
  - The owner verifies the whole package against the design and its component evidence.
  - Delivery-path step 4 start: nupp build of this repo nupp.lua compiler target on the core as the host builds it. Record the complete blocker set by cause, fix the tractable ones, compare the core-built compiler image with the host one.
  - The work meets the relevant [W1 Core execution design](#design) criteria.
- [x] `core-hashing-speed` Hash large inputs at near-host speed on the core
- [x] `core-plain-codec` Give the native core the compiler store plain codec
- [x] `guest-fixture-exports` Write guest fixtures with individual exports, not export =
  - No native/core/tests fixture uses `export =`; each exports `result` individually.
  - Every migrated case keeps its expected word and passes on the actual core.
  - The harness change adds no core-runtime cost to non-fixture programs.
- [x] `guest-source-before-runtime` Reject invalid guest source before runtime preparation
  - An invalid generated guest raises its source diagnostic without creating the requested runtime cache.
  - Successful guest artifacts and normal/spill behavior remain identical.
  - Preserve truthful separate compile and runtime timings.

- [x] `maintain-plan-report` Live plan database and explorable report
  - Plan edits refresh source context and links in JSON.
  - Task edits persist with optimistic revision checks.
  - Zoom, pan, node dragging and dependency queries work.
  - No idle force simulation; conditional polling pauses while hidden.
- [x] `native-backend-home` Give the native backend a home outside spike/
- [x] `native-core-home` Move native/core into the main source and test trees
- [x] `native-kernel-reuse` Reuse native test kernels across unrelated compiler edits
  - Invalidate for every input that can alter native lowering, layout, selection, allocation, ABI or interpretation; do not simply remove hashes.
  - Preserve every emitted function, relocations, stack maps, normal/spill behavior and collector acceptance.
  - Measure equivalent full native selections after unrelated and relevant edits, with frozen inputs and resource receipts.
- [x] `oracle-protected-packs-parse` Fix the protected-packs oracle twin that reference Lua cannot parse
- [x] `owned-callables` Consuming callable ownership
- [x] `parallel-validation` Two isolated validation lanes
- [x] `private-fixpoint-stage0` Restore nupp fixpoint on the private native branch
- [x] `protected-argument-packs` Forward protected arguments and fixed results
- [x] `raw-loader-retirement` Delete the superseded raw graph-wire loader
- [x] `runner-core-hangs` Fix the checker hangs under the packaged runner on the core (**MANUAL**)
  - The owner verifies the whole package against the design and its component evidence.
  - discardtest, incrementaltest, reifiablerecordtest, unusedtest and vmqualifiedcleanuptest spin on the CPU in guest code while the checker runs under the packaged runner on the core (runner sweep 2026-11-09). Reproduce as a guest case outside the runner, locate the loop, fix its cause. Split from runner-on-core, whose lane (native-runner-w1) keeps runner fixes, the require fallback and the re-sweep.
  - The work meets the relevant [W1 Core execution design](#design) criteria.
- [x] `runner-on-core` Packaged test runner running on the core end to end (**MANUAL**)
  - The owner verifies the whole package against the design and its component evidence.
  - The runner runs on the core over a few real suites with loadfile served from precompiled core chunks checked against the source digest
  - Every runtime failure is recorded by cause in task notes and evidence JSON
  - Tractable failures are fixed
  - The work meets the relevant [W1 Core execution design](#design) criteria.
- [x] `scalar-typeof` Native scalar ffi.typeof
- [x] `shared-build-cache` Share build work across worktrees through one content-addressed cache
  - A fresh worktree's first native run of an unchanged case reuses kernels and programs its parent built (no kernel or program recompilation).
  - Two lanes running at once share entries without corruption (atomic writes; a corrupt entry is a miss).
  - A rebuild whose carried inputs are unchanged is skipped.
  - The ledger shows preparation time and identical rebuilds falling; disk use stays bounded.
- [x] `six-workload-execution` Six original workloads execute
  - Original fib, closures, tables, records, strings and loops execute on the core with bench checksums. The plan records full-scale and collector-stress results. This implemented milestone is separate from refreshing current-head acceptance.

</details>
