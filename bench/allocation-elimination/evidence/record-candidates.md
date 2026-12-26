# Local record candidates and refusals

Start A1 with [`Pair.pair`](../../../tests/core/catalog-instance-module.nupp#L31). The record has two integer fields and one basic block of uses, and the function returns only a scalar. Keep the [`records` workload](../../../tests/core/catalog-workload-records.nupp#L12) as the control for refusing publication. Its loop stores each new `Point` in the `points` array for a later pass to read.

## Observed allocations

The [workload profiles](workload-profiles.md) supply the timing and memory controls. A diagnostic pass using the [landed site trace](allocation-sites.md) over the existing `records` bundle reproduced the checksum and object count. The small `Pair` driver called the original `pair(2, 3)` once. These counts include successful allocations only.

| Checked construction | Catalog function/body, PC | Allocations | Requested and rounded bytes | Decision |
| --- | --- | ---: | ---: | --- |
| [`Pair` at line 32](../../../tests/core/catalog-instance-module.nupp#L32) | `268/268`, `2` | 1 | 128 | **Admit.** Fixed integer fields, local stores and reads, scalar result `23`. |
| [`Point` at line 16](../../../tests/core/catalog-workload-records.nupp#L16) | `640/640`, `13` | 200,000 | 25,600,000 | **Refuse for publication.** The loop stores the record as `points[i]`, then reads it in a later loop. |

Both constructions use `NewTable` (opcode `58`, heap kind `2`). A filter for heap kind `3` would miss both. Key the analysis on the checked record construction and its declared field types. Use the trace to identify which constructors executed and the operand sequence to verify what each one lowered to.

In the `Pair` driver, the only bytecode block starts at PC `0`. `NewTable` defines register `5` at PC `2`. `SetIdx` initializes the two fixed keys at PCs `4` and `6`. PCs `7`–`9` move the object into the compiler-generated `SETMETATABLE` used to attach the checked class. This is part of the plain record construction. The actual fields are read at PCs `11` and `15`, and `Ret` at PC `17` returns the scalar expression. The second `GetIdx` overwrites register `5` with the field value. Track the allocation's definition and its aliases, including permitted moves, so register reuse ends the object use at the correct point. An explicit metatable read, replacement, or user metamethod is grounds for refusal.

In `records`, the two initial field stores target the new `Point`, and PC `21` stores the same object as the value in `points[i]`. Only the last store publishes. The existing bundle returned `800,000`. The selected site accounts for 200,000 of its 200,659 allocations, with zero outside or dropped allocations. The `Pair` run had one selected allocation among 677, also with zero outside or dropped allocations.

## Refusal examples

These decisions apply to individual checked constructions. The small `Pair`
variants use the same two integer fields and were checked and lowered to the
Core artifact. The allocation counts above are from the two traced controls.

| Candidate and use | Decision | Evidence |
| --- | --- | --- |
| Copy `p` to `same`, write `same.left`, then read fixed fields through both names in one block | **Admit.** | The only record is defined at `NewTable` PC `2`. Its receiving register is the subject of the fixed `SetIdx` at PC `13` and both `GetIdx` reads. |
| Pass a new `Pair` to a parameter `callback: function(Pair): integer` | **Unknown call.** | The function operand of `CallK` is the dynamic target sentinel. The callback's type gives its signature. A1 has no checked callee or retention proof. |
| Pass a new `Pair` to `keep`, which assigns the argument into captured `kept` | **Retained argument.** | The static `CallK` names the local `keep` body. Its `SetCell` stores the record in a cell that outlives the call. |
| Read `value[key]` through the `any` alias `value` of a new `Pair` | **Dynamic field.** | `GetIdx` uses the key parameter. The same issue appears in the [`Typed` record's dynamic writes](../../../tests/core/catalog-records-dynamic.nupp#L60). |
| Compare a fresh `Pair` with another `Pair` using `==` | **Identity.** | `Eq` takes both objects. A record used as a [table key](../../../tests/stdlib/snapshot/snapshotrecordtest.nupp#L197) also exposes identity. |
| Keep a `Pair` live through `coroutine.yield(nil)` and read `p.left` after resumption | **Suspension.** | The `COROUTINE_YIELD` library call occurs before the final field read. The value must survive resumption. |
| Construct a `Pair`, optionally replace the local with another `Pair`, then read its field after the branch | **Unsupported join.** | Two different `NewTable` definitions reach the same `GetIdx`. Both definitions can occupy the same register. |
| [`Guard()` in `guarded`](../../../tests/core/catalog-binding-conditions.nupp#L62) | **Cleanup.** | Its affine destructor increments `closed`, including when the protected call fails. |
| [`Pair(3, 4)` with a declared constructor](../../../tests/core/catalog-records-constructors.nupp#L36) | **Constructor call.** | The user constructor initializes the instance and computes `b * 10`. A1 only admits plain field initialization. |

## Reproduce the A1 controls

Use the same catalog and runtime for each repeated diagnostic run. The tracing
runtime came from the pinned fixpoint, with compiler SHA-256
`59f895c47c0bc4974c4b4feb0832a7309d6311b3a4ccfbae6aa8319a3506a73b`.
[PR #193](https://github.com/nupp-lang/nupp/pull/193)

The archived `records` workload bundle from the profile run has SHA-256
`4342450006ab299eb50aad4636b02753718017a5a3759ade804605fa023a619b`.
Run it with `BENCH_SCALE=1` and `NUPP_ALLOCATION_SITES=1`. The `Pair` driver
bundle used for the reported row has SHA-256
`47119b74ac28da0924839ffacf079d4c51abfb38064d5eb7a7fa06a804b8decc`.

To reproduce the positive driver, stage the original module once with `require("nupp.core.guestbuild").declareProgram("tests/core/catalog-instance-module")` in `nupp run`. Save this entry as `build/allocation-candidates/pair-driver.nupp`.

```nupp
module nupp.core.catalogrecordprobe

const fixture = require("nupp.core.cataloginstancemodule")

export const result = fixture.pair(2, 3)
```

With an installed native Core compiler, build the entry and run it with site tracing.

```sh
core="$PWD/.nupp/core-cli/$(cat .nupp/core-cli/current)"
out="$PWD/build/allocation-candidates/catalog"
mkdir -p "$out"
NUPP_CORE_CATALOG=1 NUPP_CORE_RUNTIME_FACTS="$core/catalog-facts" \
  ./bin/nupp __core-compiler "$out" build/allocation-candidates/pair-driver
NUPP_ALLOCATION_SITES=1 "$core/runtime" \
  "$out/pair-driver.bundle" /dev/null "$out/result.bin" 2>"$out/sites.log"
```

Inspect the version-8 program from `guestbuild.program(guestbuild.declareProgram(entry))`. Each body exposes `owner`, `blockPCs`, `instructions`, and `lines`. Subtract one from the instruction array index to get the trace PC. Use the source and function to correlate artifacts produced by different catalogs, whose body IDs may differ. For the next pass, check that `Pair`'s construction disappears and its result remains `23`, and that `records` retains the published allocations and checksum.
