# Recovery recipes for allocation elimination

The native Core at `531b0482c` has no running optimized frame that can resume
in the interpreter after a speculative guard. The allocation pass
[materializes records at observable boundaries](../../../src/nupp/compiler/vm/recordscalars.nupp)
in the checked graph. The [tagged frontend](../../../src/nupp/compiler/vm/taggedprofile.nupp)
requires every graph value to be tagged and reserves no typed slots.

## Candidate and gate

An interpreted graph could check the runtime kind of the first unproven
record-field write. On success the object would stay virtual. On failure a
cold block could materialize one object, replace its aliases, and execute
the original checked store once. The
[wrong-kind store test](../../../tests/coregraphexecutabletest.lua)
supplies an error oracle for both branches.

That cold block would still execute in the same interpreted graph. It
would recover neither unboxed slots nor an interpreter frame at a failed
speculative guard. The
[PCM workload](../pcm-meter.nupp) only initializes and reads its temporary
record, so this candidate would execute zero times there. The
[published-record control](../../vm/workloads.bench.nupp) already needs a
concrete object at insertion. This candidate advanced no further than
source inspection.

## Runtime dependency

The [template producer](../../../src/nupp/compiler/pe/template.nupp) and
[loader](../../../src/nupp/compiler/pe/templateloader.nupp) already bind
scalar recovery descriptors to source identity, frame layouts, and values
available at calls and backedges. They currently have a test consumer.
The [partial-evaluation plan](../../../specs/todo/compiler/partial-evaluation-compiler.md#design)
assigns native execution and guarded exits to the baseline and typed JIT.
The [allocation plan](../../../specs/todo/performance/nupp-allocation-elimination.md#recovery-and-partial-escape-contracts)
requires a failed guard to resume at the original operation.

When a guarded native caller exists, extend the existing recipe format and
verify the body, resume point, and complete live map at that exit. Reuse
the verified record layout, root live values before any allocation, and
exercise each exit under GC stress. Measure a workload that actually takes
the allocation-free path, with the original checked store and error order
as the differential oracle. No benefit is established at this checkpoint.
