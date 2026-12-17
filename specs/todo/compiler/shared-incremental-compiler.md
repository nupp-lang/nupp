---
category: Compiler
projected: true
---

# Compiler build speed and shared incremental state

## Design

Source baseline: Nupp `core-dev` at [`b0b437c80`](https://github.com/nupp-lang/nupp/tree/b0b437c80307f3096088327b9a77b3abe4f27331).
The compiler self-build can reuse [retained module pieces](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/core/piecestore.nupp),
and [the regular project build](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/core/guestbuild.nupp)
can still assemble a whole-program graph. Treat the earlier
`codegen-experiment` measurements as historical. Track import interfaces,
observed compile-time inputs, producer and target identity, and link
placement when comparing reusable units. Measure regular builds,
self-builds and hot reload before deciding whether to share long-lived
compiler state.

### Build speed and shared state

Measure cold and incremental builds once for both efforts. Use the phase
profile to reduce work in the current compiler. After that speed work lands,
measure the additional savings from retaining compiler state across clients,
so the retention pilot never compares an improved emitter against an older
baseline.

The [reuse benchmark](../../../bench/compiler-reuse/baseline.md) measured
a 238-second cold self-build, with about 90 seconds in the parallel check, on
one macOS trial. [Incremental compiler generations](../../../bench/compiler-reuse/compiler-overlay/default.md)
already compile eligible edits in two checker modules individually and
can reuse a compatible compiler restored from CI cache. Use these paths
and measurements as controls.

The compiler under measurement has one route to machine code, shared by
ahead-of-time builds and the JIT: the
[partial-evaluation compiler](../../done/compiler/partial-evaluation-compiler.md#design)'s
evaluator, its graph stage and the owned backend. The self-build still
builds the runtime as generated C and runs the compiler as bytecode on it,
until `guest-aot` in [compiled-tiers](compiled-tiers.md#tasks) compiles
the compiler bundle through the owned backend and
[owned-runtime](owned-runtime.md#tasks) builds the runtime that way; its
`delete-cemit` then removes generated C. Every measurement here names
whether the runtime was generated C or owned-backend code, and whether the
compiler bundle ran as bytecode or as `guest-aot` code, and numbers from
either side of a switch are not read as one series. Speed work goes into what both keep: checking,
evaluation, graph passes, pieces and linking.

Build a production daemon only if sharing compiler state across CLI, LSP,
MCP and hot reload passes the performance and correctness gates below.

The candidate retains the existing incremental query graph and compatible
emission results across requests. Clients use the same semantic operations;
running programs retain their own reload baselines. Combining LSP and MCP is
independently possible and does not justify a background process.

The intended cycle is:

```text
source revision -> invalidate affected queries -> check
                                            -> diagnostics and semantic queries
                                            -> emit changed code -> prepare reload
                                                                 -> commit at safe point
                                                                 -> runtime acknowledgment
```

This is a tooling follow-up to [the runtime migration](../runtime/nupp-native-runtime/nupp-native-runtime.md#design), not
another completion requirement for that migration. VM patching, task migration,
and state restoration remain owned by that plan and the
[snapshot and Tecs plan](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#design).

### Existing machinery

These are source observations, not daemon performance results:

- [The incremental compiler](https://github.com/nupp-lang/nupp/blob/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6/src/nupp/compiler/project/incremental.nupp)
  retains per-file queries and cuts off dependent rechecks when interfaces do
  not change. It already handles editor overlays and tracked external inputs.
- [LSP sessions](https://github.com/nupp-lang/nupp/blob/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6/src/nupp/tools/lsp/init.nupp) retain project graphs.
  [CLI language operations](https://github.com/nupp-lang/nupp/blob/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6/src/nupp/tools/cli/lsp.nupp) reuse the LSP
  implementation but construct a session for each invocation.
- [Build caches](https://github.com/nupp-lang/nupp/blob/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6/src/nupp/tools/build/cache.nupp) and the compiler's
  project store already persist reusable results. The comparison starts with
  those caches warm and valid. The [edge-keyed compile cache](../../done/compiler/edge-keyed-compile-cache.md#design)
  adds per-module check records and core module chunks to them.
- [Hot sessions](https://github.com/nupp-lang/nupp/blob/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6/src/nupp/tools/hotsession.nupp) own an incremental
  graph, prepare changes against a running generation, and advance their
  baseline only after the runtime acknowledges a commit.
  [Watch](https://github.com/nupp-lang/nupp/blob/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6/src/nupp/tools/cli/watch.nupp) and
  [embedded reload](https://github.com/nupp-lang/nupp/blob/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6/src/nupp/tools/hostreload.nupp) separate preparation
  from application at a host-selected safe point.
- The runtime plan records the per-module image cache landing at `6ea81f68b`,
  and a separate warm-build bottleneck that rechecks for const specialization.
  The [partial-evaluation compiler](../../done/compiler/partial-evaluation-compiler.md#design)
  replaces const specialization with its specialization cache, keyed by the
  identities this plan defines.
  Neither its historical timings nor fixing that bottleneck establishes a
  daemon benefit. VM hot reload remains planned work.
- [Tecs MCP transport](https://github.com/tecs-dev/tecs/blob/479256d849231d50cc9783897b88640c9592d08d/src/tecs/internal/mcptransport.nupp) schedules
  tool handlers between world updates. Its engine-specific operations must
  retain that execution boundary when connected through Nupp.

An already warm LSP or watch session does not become incremental because it
connects to a daemon. The additional opportunity is avoiding repeated startup,
cache reconstruction, discovery, and compatible semantic or emission work
across consumers. Measure how much of each actually remains.

### Performance experiment

#### Baselines and candidate

Pin the compiler sources, installed runtime and image hashes, dependencies,
target options, corpus, hardware, and concurrency. Use the VM implementation
for the production decision; LuaJIT can diagnose the architecture but cannot
prove its VM performance.

Compare three routes with identical semantics and compiler algorithms:

1. Current one-shot CLI commands with warm disk caches, alongside the existing
   persistent LSP and watch sessions where the workload uses them.
2. One process retaining the compiler graph behind direct API calls. This
   estimates the available saving before transport and scheduling costs.
3. A disposable local server with actual client connection, framing, request
   dispatch, serialization, cancellation, and reply costs. It may reuse a
   transport already available in Nupp. It needs no discovery service,
   autostart, public protocol, or production lifecycle management.

Fix redundant rebuilds, broken cache keys, and unnecessary baseline rechecks
in both routes first, or exclude and explicitly report the affected workload.
Do not compare an improved emitter in the candidate against an older baseline.
The direct-call result is an upper bound on savings, not the shipping verdict.

#### Workloads

Freeze scripts and primary workloads before collecting comparative timings.
Use Nupp's compiler project and a representative Tecs application on the same
runtime. A synthetic fixture can develop the harness but cannot replace the
application acceptance workload. Record separately if a port blocks it.

| Workload | What to measure |
| --- | --- |
| Repeated agent loop | Warm check, symbol/reference query, and artifact request, both unchanged and after a body edit |
| Editor plus agent | The same loop with LSP attached and issuing queries for the same source revision |
| Body and exported-type edits | Edit-to-diagnostics latency, affected query counts, and dependent rechecks |
| Watch plus clients | Edit-to-runtime acknowledgment with an attached editor and agent, once equivalent VM reload exists in both routes |
| Structural inputs | File add/delete/rename, manifest, dependency, generated-source, and external-header changes |
| Compiler development | Change the compiler itself, replace the toolchain generation, and measure loss and reconstruction of retained state |
| First use and recovery | Start, reconnect, cache eviction, and daemon restart, including time to the first correct result |

For body edits, distinguish retained checking from incremental emission and
runtime patch application. Do not credit the daemon with the saving from
switching a full restart to hot reload. Compare the same reload mechanism.
Compiler edits must invalidate incompatible state; long-lived sessions cannot
assume that the compiler under development stays unchanged.

Record end-to-end median and p95 latency, total CPU time, aggregate process RSS
at peak and quiescence, idle CPU, bytes transferred, and cancellation latency.
Break time into launch/connect, discovery/fingerprinting, cache decoding,
query work, emission/linking, queueing, transfer, and runtime commit. Count
parsed, checked, emitted, reused, and invalidated modules or functions so a
speedup can be attributed to removed work.

Use alternating baseline/candidate order over at least ten independent session
pairs, each with twenty measured edit/request cycles after declared warmup.
Preserve raw samples and bootstrap confidence intervals by session, rather
than treating correlated requests as independent trials. Run on a quiet host;
repeat if competing jobs materially affect the result. Measure first-use and
recovery separately, and include startup when calculating amortization.

#### Go or stop

These are proposed product thresholds, not measured claims. Freeze them before
the experiment; changing them afterward requires a recorded rationale and a
new comparison.

Proceed to a production daemon only when all of these hold:

1. The real-transport candidate makes the predefined repeated agent loop at
   least twice as fast at the median and saves at least 100 ms per loop on
   Nupp's project. On the representative Tecs application it saves at least
   25% at the median. Confidence intervals must support the stated gains.
2. With editor and agent active together, p95 editor latency and cancellation
   latency regress by no more than the greater of 10% or 10 ms. Unshared cold
   compilation also stays within that margin. A faster CLI cannot be bought
   by blocking the editor behind long builds.
3. Aggregate peak and quiescent RSS, measured separately across all participating
   processes, stay within the baseline plus the greater of 20% or 128 MiB.
   Idle CPU stays below 0.5% of one core. A 1,000-revision stress run shows
   bounded retention after eviction and collection, including disconnected
   clients and canceled requests.
4. Startup cost amortizes within ten iterations of the primary workload, and
   the complete ten-iteration sequence is faster than the baseline.
5. The correctness gate below passes. A stale answer is a failure regardless
   of timing.

If the direct-call experiment cannot reach the latency target, stop before
building the transport pilot. If only the direct-call route wins, investigate
the measured transport cost within the pilot; do not approve production work
on the direct-call numbers. Inconclusive or blocked evidence leaves the gate
open, not passed.

If the gate fails, retain independently useful cache or API improvements and
stop daemon work. LSP/MCP consolidation and VM hot reload may proceed on their
own merits. Reopen this decision only with a changed workload or new evidence.

### Shared state contract

#### Ownership and compatibility

Keep compiler and session orchestration in Nupp. Reuse existing runtime and
host facilities; add Rust bindings only for demonstrated platform or performance
needs. Replacing the semantic implementation with a Rust server framework is
outside this plan.

One state owner serves each compatible project configuration. Identity includes
the canonical checkout/worktree root, compiler/runtime fingerprint, resolved
dependencies, manifest and target options, and other semantic inputs already
covered by compiler cache rules. Different worktrees never share mutable
graphs. Compatible immutable artifacts may share the existing content cache.

The owner retains query results and compatible emitted module/function
artifacts, including ahead-of-time code, which is keyed by graph identity
and backend version (the partial-evaluation compiler's Decision 11). A running target separately owns its loaded-module baseline and
acknowledged generation. Several targets can consume one source revision while
running different code. Never expose arbitrary compiler heap objects over IPC.

Preserve existing cacheability and effect rules. Compile-time code, generators,
environment reads, and external resources do not become reusable merely
because their process remains alive. Capture request-specific working directory
and environment inputs without mutating shared process globals.

#### Revisions and overlays

Keep these identities distinct and attach the applicable ones to every result:

| Identity | Meaning |
| --- | --- |
| Session/configuration | The project and compatible compiler environment |
| Source revision | The actual source and external-input snapshot analyzed, including overlay selection |
| Artifact identity | Verified emitted code and its target/runtime compatibility |
| Runtime instance and generation | The process/VM and code it acknowledged as active |

Source revision is not a Git commit or a file timestamp. Capture the bytes
used by a request and detect inputs changing during acquisition; retry or
report supersession instead of publishing a mixed revision. Watch events are
invalidation hints. Reconcile missed events and watcher overflow against the
existing content-validation rules, and include that cost in measurements.

Editor overlays belong to client sessions. CLI and MCP default to disk state;
an explicitly selected overlay can be shared with a request. Identical inputs
can reuse results, but two editors' divergent buffers cannot overwrite one
another. Retain bounded revision views or serialize access to distinct graphs
initially; never swap overlays underneath an active query.

For example, revision 42 can have errors while runtime instance A still runs
the artifact from revision 41. Diagnostics report 42; inspection reports A's
acknowledged generation. Neither client may describe the newer source as live.

#### Scheduling and cancellation

Start with a single mutation owner per graph. Reuse existing compiler
checkpoints and worker protocols; do not assume the mutable checker graph can
be queried concurrently. Schedule interactive queries ahead of queued bulk work
with bounded fairness, and measure delay inside an already-running query.

Coalesce equivalent in-flight pure requests. One client canceling its wait
must not cancel work still needed by another. Bound queues, retained revisions,
output buffers, and worker memory. Tag every worker result with its input
identity and reject stale publication. Persist complete compatible cache
records atomically so concurrent one-shot commands remain correct.

### Hot reload

Reuse the hot session's prepare/commit contract. Checking and emission consume
the selected shared revision; preparation names an artifact and the target's
expected base generation. The target applies it at its own safe point and
acknowledges the resulting generation. Only that acknowledgment advances the
compiler-side running baseline.

Reject a stale base or superseded preparation without changing the target.
Failed checking, verification, or state migration leaves the old generation
running. During lost connections, query the target's committed identity before
retrying a commit; an unknown outcome is not evidence that nothing happened.

The runtime plan owns function-ID/version mapping, compiled-entry invalidation,
active-frame policies, and layout migration through prepared replacement.
Never infer patchability from source text. Sharing checked results does not
make arbitrary layout or suspended-frame changes safe. Unsupported changes
continue to report a precise refusal or required restart until those runtime
contracts pass acceptance.

Keep compilation off the game's update path. Tecs world mutations and patch
publication still happen at the engine/runtime boundary. Game state belongs
to the target, not the compiler daemon's heap, and game execution does not
depend on the compiler connection staying alive.

### Clients and lifecycle

Expose a typed internal API for checking, navigation, artifacts, preparation,
and runtime status. One-shot CLI, LSP, and MCP adapt that API; LSP's protocol
session does not own the shared compiler lifetime. Closing an editor or ending
an MCP session releases that client's state without shutting down other users.

MCP operations select a project and, for runtime work, a target instance. They
return structured diagnostics, artifact identity, and generation information.
Use expected revisions for source edits and expected generations for runtime
mutations. Tecs registers engine-specific operations through an extension
boundary and retains its between-updates execution rule. Moving its transport
is a separate adoption step with tool-compatibility tests.

Only after the performance gate, add automatic local attach/start, compatible
version negotiation, status/stop, bounded idle lifetime, logs, and stale-endpoint
recovery. Bind to the current user's local access boundary. Connection framing
and protocol handshakes stay adapter-specific; shared operations do not imply
one wire protocol for LSP and MCP.

Keep a one-shot execution route through the same core. Read-only operations
may retry after a lost connection; edits, launches, and commits require an
operation ID and outcome reconciliation. Restarting or upgrading the compiler
invalidates incompatible retained state and reconnects to targets by their
actual identities. This plan does not hot-reload the compiler implementation
inside its own existing graph.

### Delivery and acceptance

If both pilots pass, plan daemon lifecycle, CLI/LSP/MCP adapters and a
rerun of the performance gate with full transport and lifecycle costs.
With a validated VM reload mechanism, adopt it in a Tecs application.
Compare against the same persistent reload path with separate clients.

The correctness gate compares fresh one-shot results with retained and
restarted sessions for the same inputs: diagnostics including positions and
fixes, semantic queries, generated artifacts, and observable runtime behavior.
Require identical artifact bytes where the existing build is deterministic.

Cover body/interface edits, edit-and-revert, additions/deletions/renames,
dependency and external-input changes, compiler replacement, two conflicting
editor overlays, simultaneous CLI/LSP/MCP requests, cancellation during checks,
missed watcher events, cache eviction, and client/server restart. Reuse the
existing incremental, LSP CLI, and hot-reload tests and add integration cases
where separate clients share state.

Reload acceptance also covers two targets on different generations, failed
preparation, stale patches, lost acknowledgments, active frames, and rejected
layout changes. Verify Tecs handlers still execute between updates and that a
daemon restart leaves the game intact. Do not claim VM reload or full Tecs
acceptance from a Lua patch fixture.

Publish exact revisions, executable/image hashes, scripts, raw measurements,
query/work counters, aggregate memory, and the threshold verdict together.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_compiler_build_baseline["compiler-build-baseline Measure generated-C self-build and incremental reuse"]
    compiler_build_baseline["compiler-build-baseline Measure generated-C self-build and incremental reuse"]
  end
  subgraph phase_frontend_build_speed["frontend-build-speed Reduce checking and lowering work"]
    frontend_build_speed["frontend-build-speed Reduce checking and lowering work"]
  end
  subgraph phase_cold_rebuild["cold-rebuild Reduce cold self-build time"]
    cold_rebuild["cold-rebuild Reduce cold self-build time"]
  end
  subgraph phase_shared_compiler_baseline["shared-compiler-baseline Run the compiler retention pilot"]
    shared_compiler_baseline["shared-compiler-baseline Run the compiler retention pilot"]
  end
  subgraph phase_shared_compiler_sharing_pilot["shared-compiler-sharing-pilot Run the sharing pilot and publish the go/stop verdict"]
    sharing_transport["sharing-transport Serve the retained compiler to concurrent clients"]
    sharing_correctness["sharing-correctness Pass the correctness gate on shared state"]
    sharing_verdict["sharing-verdict Measure the sharing pilot and record the go/stop verdict"]
    shared_compiler_production["shared-compiler-production Decide whether to proceed with a production daemon"]
  end
  compiler_build_baseline --> frontend_build_speed
  frontend_build_speed --> cold_rebuild
  cold_rebuild --> shared_compiler_baseline
  shared_compiler_baseline --> sharing_transport
  sharing_transport --> sharing_correctness
  sharing_correctness --> sharing_verdict
  sharing_verdict --> shared_compiler_production
```
<!-- /task-graph -->

## Tasks

- [x] `compiler-build-baseline` Measure generated-C self-build and incremental reuse (**PHASE**)
  - Refresh the existing reuse benchmark from the pinned seed with empty compiler caches on a provisioned host. Compare unchanged runs, eligible private edits, public-interface edits that require a rebuild, and compatible cache reuse in a fresh checkout.
  - Publish the workload scripts, revision, host and process limits, per-phase timings, reuse counters and clean-build reference outputs. Use the accepted 388.04-second self-build as a dated comparison.
- [x] `frontend-build-speed` Reduce checking and lowering work (**PHASE**)
  - Use the cold check and lowering profile to target the longest dependency chain and repeated work. Reuse the existing checker, module pieces and linker. Compare clean and incremental workloads and preserve diagnostics, emitted semantics and bootstrap compatibility.
  - `bench/compiler-reuse/frontend.md` records cold check plus lowering time on the self-build, clean and incremental, before and after the change. The after times are lower than `compiler-build-baseline`'s numbers, and `nupp fixpoint` stays byte-identical.
- [x] `cold-rebuild` Reduce cold self-build time (**PHASE**)
  - Use the phase profile to reduce repeated setup, lowering, code generation or linking work. Measure against the same empty-cache workload and report progress toward 120 seconds, naming whether the runtime was generated C or owned-backend code and whether the compiler bundle ran as bytecode or as `guest-aot` code.
  - Work that only speeds up compiling generated C is out of scope: the partial-evaluation compiler's `guest-aot` moves the compiler bundle to the owned backend and `delete-cemit` removes generated C.
  - Verify the resulting compiler and byte-identical fixpoint from the pinned seed.
- [x] `shared-compiler-baseline` Run the compiler retention pilot (**PHASE**)
  - Isolate any known baseline defects, including the warm standalone check that accepts an invalid field rename, and use the same compiler algorithms in both routes. Measure direct calls against retained state and record whether the upper bound warrants testing transport.
  - `bench/compiler-reuse/shared-state.md` records the direct-call and retained-state measurements and whether the upper bound warrants testing transport. When it does not, the same PR records the stop verdict there, and the stop comment on the phase PR proposes deleting the sharing pilot phase.
- [ ] `shared-compiler-sharing-pilot` Run the sharing pilot and publish the go/stop verdict (**PHASE**)
  - [x] `sharing-transport` Serve the retained compiler to concurrent clients
    - Measure disposable transport with concurrent clients.
    - A test runs CLI, LSP and MCP clients at once against the disposable local server, with connection, framing, dispatch, serialization and cancellation, and each gets the same replies as a one-shot run.
  - [x] `sharing-correctness` Pass the correctness gate on shared state
    - Verify diagnostics, artifacts and invalidation against clean builds.
    - Tests cover each case the design's correctness gate lists, from body and interface edits through client and server restart, and each shared-state result matches a fresh one-shot run.
  - [ ] `sharing-verdict` Measure the sharing pilot and record the go/stop verdict
    - `bench/compiler-reuse/shared-state.md` records at least ten alternating session pairs over the design's workloads on Nupp's compiler project and a Tecs application, and the go or stop verdict against the design's thresholds.
  - [ ] `shared-compiler-production` Decide whether to proceed with a production daemon (**MANUAL**)
    - Use the performance and correctness gates in the design. Scope production work and reload adoption only after a passing sharing pilot.
