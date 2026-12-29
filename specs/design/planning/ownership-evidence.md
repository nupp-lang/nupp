---
category: Runtime
---

# Ownership measurements

The prototype establishes that Nupp can eliminate storage and edges in its
own linked compiler without changing the source. The remaining runtime work
shows which proofs the production compiler still needs.

```text
compiler/check/inlinepath.nupp   names.add       recursive local
tools/lsp/tree.nupp              eachNode.walk   recursive local
compiler/queries/session.nupp    run             replace requests
```

For the decision and safety conditions, see the
[storage contract](rewrite-core/placement-and-collector.md). For the source, raw logs,
replay instructions and earlier baselines, see the
[prototype branch][evidence] at `ad1bed6be`. The measured program is the
compiler at `7d99360cd`. The replay verifies the original image digest.

[evidence]: https://github.com/nupp-lang/nupp/tree/ad1bed6be06cb3a47670a2598cf0357a33ffb222/research/ownership

## Compiler changes

The pass follows reaching definitions through registers, branches and nested
captures across 18,240 linked functions. It removes 3,774 of 11,971 capture
cell sites. Of those, 258 initialize a recursive self reference. Copying
immutable bindings with multiple readers removes a further 3,768 cells.
That second transformation proves the binding stable. It does not prove
exclusive ownership of the payload.

A separate pass places 264 call-only closures in frames. In `eachNode`,
`walk` can call itself through the current frame's closure root. The old
cell, self edge and associated bookkeeping disappear. The prototype leaves
a nil slot and a selector test. It still accounts for captured references
such as the visitor. A closure stored in a table or passed to an unknown
callback needs a different lifetime.

## Two ownership decisions

The following excerpts use the current source spelling. The storage plans
describe what the production compiler must prove. The prototype cannot
infer all of them yet.

### Replacing requests

The [query session](../../../src/nupp/compiler/queries/session.nupp)
persists across calls. Each run replaces the previous requests.

```nupp:fragment
export function run(s: Session, requests: {Request}): nil
    const count = #s.workers
    for i, request in ipairs(requests) do
        engine.get(s.workers[(i - 1) % count + 1], request.kind, request.key)
    end
    s.requests = requests
end
```

The summary says that on success `s.requests` aliases the second argument.
The caller can move its last unique claim into that field. If another task
can still use the array after the next run, the field and task need separate
claims. Count the array once per independent holder. Iterating over it
adds no claims. Analyze any keys that `engine.get` keeps separately.

If `engine.get` raises, the old requests remain in place. If a caller passes
`s.requests` back to `run`, releasing the old field first could destroy the
incoming array. The emitted replacement must handle both paths. Updating
the session through another binding must be visible to the caller.

### Keeping a token across an edit

The [language server](../../../src/nupp/tools/lsp/tree.nupp) looks up
`flats[result]` by a weak parse key. On a miss, `flatOf` finishes with

```nupp:fragment
local syntax, tokens, records = cstflat.fromParse(result as any)
local made = {tree = syntax, tokens = tokens, records = records}
flats[result] = made
return made
```

A revision can own the projection arrays. A reader that survives an edit
keeps a claim until it finishes. The cache cannot turn its weak key into
a permanent root. Prefer a cache slot on the revision if the projection
would otherwise keep the key alive through its values.

`tokenOf` returns `flat.tokens[at]`. The checker writes definition information
on those records. Copying a token could hide an update. Prove that the
reader needs only immutable text and offsets before shrinking the result
to a value. Otherwise preserve identity and keep the token and the backing
it needs alive. Measure that case separately from keeping a whole tree.

Allocation proximity establishes neither ownership decision. Of 861
adjacent parent and child table constructions followed by a named store,
none passed the local screen. In 663 the parent reached an imported call.
The compiler needs to know which fields those callees keep.

## Cold check

Six fresh checks of 473 compiler and language server paths compiled 721
modules with the same six diagnostics. The control already uses the earlier
placement, value, reconciliation and cycle filtering work. The combined
build adds all three compiler transformations above. Both disable speculative
owner adoption. The counters cover the complete project check.

| Counter | Control | Combined | Reduction |
| --- | ---: | ---: | ---: |
| Fresh objects | 192,237,290 | 188,108,419 | 2.15% |
| Outgoing fresh edges | 167,401,448 | 152,918,921 | 8.65% |
| Reference visits | 423,229,210 | 407,792,921 | 3.65% |
| Edges sent to cycle search | 33,622,021 | 28,506,745 | 15.21% |
| RC increments and decrements | 46,346,902 | 45,701,591 | 1.39% |
| Last guest bytes | 2,885,810,773 | 2,883,163,999 | 2,646,774 |
| Peak sampled guest bytes | 2,903,297,073 | 2,900,650,342 | 2,646,731 |

Reference visits include roots and changed objects. Cycle search runs after
a prefilter. The counters overlap. Tables still supply 90% of outgoing fresh
edges. Many removed objects were already dying before publication or inside
groups whose internal edges paid no individual reference count.

The earlier guarded runtime did 31,612,631 RC operations and 14,734,977
owner-link writes. Compared with that build, standalone RC rose 44.57%,
while combined writes fell 1.39%. Re-enabling adoption alongside the narrow
frame pass cut RC by 32.85% against the fresh control but added 14,768,080
link writes and retained 437,176 extra bytes. Count both kinds of updates
and failed adoption attempts before crediting a saving.

## Warm work and retention

After eight warmups, each fixed run performs 256 operations and settles
after each one. The comparison uses guest object and backing bytes requested
and the guest bytes remaining after readers are released and queues drained.

| Workload | Fewer bytes requested | Fewer edges | Fewer visits | Bytes saved |
| --- | ---: | ---: | ---: | ---: |
| Checker edit | 3.03% | 16.09% | 9.89% | 1,300,134 |
| LSP edit and semantic tokens | 2.52% | 14.48% | 9.24% | 1,730,794 |
| Formatting | 0.02% | 0.17% | 0.12% | 1,698,455 |

RC moved by under 0.1% on the fixed runs. In the 128-operation runs with
automatic settlement at 16 MiB, the combined build retained less on all
three, but total RC rose by 2.73%, 5.05% and 3.83% respectively. Fewer
allocations move batch boundaries. The frame pass without shared binding
copies exceeded the cold control by 436,894 bytes. No schedule-independent
bound follows from these tests.

Retaining 32 old trees cost 25,662,844 bytes over their released state,
38,440 fewer than the control. Retaining a token from each revision still
cost 1,558,359 bytes. Eight sessions cost 16,723,654 bytes, down 20,257.
Tests reread the saved results. Cutting old readers off early would make
these numbers meaningless.

## Release criteria

These builds still enumerate roots, reconcile references and find strongly
connected components. They are not implementations of the final contract.
The diagnostics, stdio replies, snapshot and suspension probes, JIT runs
and address sanitizer checks cover specific executions. The competing runs
and memory pressure make the single-run timings unsuitable for speed claims.

Repeat the same workloads on one revision, with equal paths and inputs and
independent, interleaved timing samples. Report CPU time, elapsed time, tail
latency and process peak RSS separately from guest bytes. Include committed
pages, allocator slack, history, cache entries and queued destruction.
Compare at identical logical points as well as under normal operation.
Exercise repeated edits, cancellations, document close and history eviction
with a fixed reader budget until memory plateaus. Publish the raw data and
explain each increase before accepting a replacement.

Require zero tracing, whole-heap reconciliation and runtime cycle searches
including on unknown calls. Prove this by inspecting linked code and running
with the disallowed paths unavailable. Keep heap allocation, independent
sharing and per-edge costs visible even once those three counters are zero.
