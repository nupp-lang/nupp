---
repo: nupp
category: Compiler
---

# Portable IR examples

These examples show what a verifier, decoder and resume entry must agree
on. The listings use schematic IR names for compiler operations.

```text
source -> typed graph -> canonical bytes -> verified graph
              |                                  |
          native code                     direct execution
```

See the [portable IR contract](../planning/rewrite-core/typed-bytecode.md)
for the rules and [design lineage][lineage] for their sources.

[lineage]: ../planning/rewrite-core/typed-bytecode.md#design-lineage

## Ownership verification

A cache receives one strong claim on a document. It can return the
claim, discard it or keep another claim in an independent slot. The
checker has proved the slot starts empty, outlives the call and cannot
close an ownership cycle. The test, claim and slot write here cannot
suspend or fail.

```text
choose(%doc: owned Document, %slot: empty Slot, %cache: bool) -> Document?
entry:
    %view = borrow %doc
    %valid = test %view
    end.borrow %view
    branch %valid -> keep(move %doc), reject(move %doc)

keep(%d: owned Document):
    branch %cache -> share(move %d), finish(move %d)

share(%s: owned Document):
    %extra = claim %s
    init %slot.value, move %extra
    jump finish(move %s)

finish(%out: owned Document):
    return some(move %out)

reject(%bad: owned Document):
    drop %bad
    return none
```

`owned` and `move` describe verified IR. Source code needs no lifetime
annotations. Let A name the incoming obligation and B the extra one.
The verifier tracks where each obligation lives, independently of any
runtime counter.

| Point | Live obligations | Check |
| --- | --- | --- |
| Entry | A in `%doc` | The parameter transfers one claim to this call. |
| Test | A in `%doc`, `%view` borrows A | A stays live until the borrow ends. |
| Reject | A in `%bad` | The selected edge moves A once. Dropping it leaves no obligation. |
| Keep without caching | A in `%out` | Both branch alternatives consume `%d`, but only one edge runs. |
| Share | A in `%s` and B in `%extra` | `claim` creates B. The store transfers B to the slot. |
| Finish | A in `%out` | Both incoming edges transfer one live obligation. Returning transfers A to the caller. |

At the join the slot is conditionally initialized. Its occupied bit
records whether it owns B. Eviction or destruction checks that bit and
releases B once. The caller can release A first without invalidating the
cache. On the path without caching, moving A can cost zero count updates.

### Rejected variants

| Edit | First failing check |
| --- | --- |
| Read `%view` again after `end.borrow` | The borrow has ended, even though A is still live. |
| Replace `claim %s` with `move %s` | The jump to `finish` consumes `%s` a second time. |
| Delete `drop %bad` | The return leaves A unaccounted for. |
| Give `finish` two consuming parameters and pass `%d` to both on the same edge | A single selected edge cannot transfer A twice. |
| Allow `%doc` to own the cache through another strong edge | The slot store can close a cycle between independent owners. Balanced claims cannot admit it. |

Report the failing operation or edge and the earlier move, borrow or
owner path responsible. An explicit weak link or a proven common region
can break the last ownership cycle. Neither is inferred by changing
the program's observable reference semantics.

## Binary encoding

The following golden fixture encodes one function section of a test
module. Its small registry fixes the tags for this example only. It
specifies neither a complete module header nor production tag assignments.
The surrounding test manifest selects this schema and declares signature
7 as two `u32` arguments returning one `u32`. The function is pure,
non-suspending and has no claims. The verifier checks those facts.

```text
difference(%x: u32, %y: u32) -> u32
entry:
    %r = sub.wrap.u32 %x, %y
    return %r
```

The section header holds a `u16` kind, `u16` flags and `u32` payload
length in bytes. Kind 1 means a function. Flag bit 0 means required.
The length excludes the eight header bytes. All payload fields are
little-endian `u32`. All table indices start at zero.

| Byte offset | Fields in order | Decoded values |
| --- | --- | --- |
| `00` | Kind, flags, payload length | 1, 1, 100 |
| `08` | Signature, block count, value count, operation count, operand count | 7, 1, 3, 2, 3 |
| `1c` | One type ID per value, with 3 for `u32` | 3, 3, 3 |
| `28` | First parameter, parameter count, first operation, operation count | 0, 2, 0, 2 |
| `38` | Kind, first result, result count, first operand, operand count | 17, 2, 1, 0, 2 |
| `4c` | Same fields for return, with a zero start for an empty range | 2, 0, 0, 2, 1 |
| `60` | Operand value IDs | 0, 1, 2 |

Offsets are hexadecimal from the section start. Decoded values are
decimal. Each row below begins at the offset in the table.

```text
00  01 00 01 00 64 00 00 00
08  07 00 00 00 01 00 00 00 03 00 00 00 02 00 00 00 03 00 00 00
1c  03 00 00 00 03 00 00 00 03 00 00 00
28  00 00 00 00 02 00 00 00 00 00 00 00 02 00 00 00
38  11 00 00 00 02 00 00 00 01 00 00 00 00 00 00 00 02 00 00 00
4c  02 00 00 00 00 00 00 00 00 00 00 00 02 00 00 00 01 00 00 00
60  00 00 00 00 01 00 00 00 02 00 00 00
```

### Decoding the section

1. Bound the section against the directory and input. The payload is
   `20 + 3*4 + 1*16 + 2*20 + 3*4 = 100` bytes. Including the header,
   the section ends at offset `0x6c`, exclusive. Check every product
   and sum before reserving space. Reject any unexplained trailing data.
2. Read the tables in order. Resolve ranges after their tables arrive.
   The entry block defines values 0 and 1 and contains operations 0 and 1.
   Kind 17 reads the first two operand IDs and defines value 2. Kind 2
   reads the last operand ID and ends the block.
3. Verify the signature, definition order, operand types and effects.
   With arguments 1 and 3, wrapping subtraction produces `4294967294`.
   Decoding and re-encoding the unmodified section gives the same 108
   bytes regardless of native integer layout or worker count.

### Rejected bytes

Apply each change to a fresh copy. Each replacement is little-endian.

| Offset | Replacement | Reason |
| --- | --- | --- |
| `04` | `65 00 00 00` | The payload crosses the section boundary. |
| `10` | `ff ff ff ff` | The value table cannot fit. Reject before allocating. |
| `38` | `ff ff ff ff` | An unknown executable operation cannot be skipped. |
| `60` | `02 00 00 00` | The subtraction reads its own result before definition. |
| `68` | `03 00 00 00` | The return names a value outside the table. |

### Indexed lookup

Place the 108-byte example at byte 65,536 of an immutable module.
In this fixture the function directory starts at byte 256 and has
1,000 rows of 32 bytes. Each row holds the body offset and length as
`u64`, then four `u32` fields for signature, flags, summary and schema
references. These dimensions illustrate addressing only.

```text
function ID             819
directory row           256 + 819 * 32 = 26,464
body                    [65,536, 65,644)
signature ID            7
value 2 type row        65,536 + 0x1c + 2 * 4 = 65,572
operation 1             65,536 + 0x38 + 1 * 20 = 65,612
return operand ID       read_u32_le(65,536 + 0x68) = 2
```

The reader checks the directory once and bounds ID 819 by 1,000.
The signature must agree with the section. The return operand points
to value 2, whose type word names module type 3, `u32` in this fixture.
Check the type ID against the module type count. No lookup walks the
first 819 functions or copies an operation out to a heap object.

In a second module, type 3 describes `Document`. Type 18 describes
`Array<Document>` and stores 3 as its element type. Every value of that
array type stores just 18 in its type row. Imports, reload and saved
frames resolve stable identities into each module's own tables.

The [layout comparison](portable-ir-layout.md) includes the five-word
record above as the control. A different record stride changes the
offset calculation. It never changes the meaning of the subtraction.

## Continuations

A caller supplies storage for an index. Its builder initializes the
source field, then waits for a worker to finish computing the tokens.
The wait is a scheduler operation with a capturable task identity.
Job 9 belongs to the captured world. No foreign call or unrecorded
network operation is in flight. Both field initializations are infallible.

```text
build(%dst: result Index, %src: owned Source, %job: TaskId)
entry:
    init %dst.source, move %src
    wait %job at point 4
        success -> ready(result)
        panic   -> failed(error)
        cancel  -> cancelled()

ready(%tokens: owned Tokens):
    init %dst.tokens, move %tokens
    return initialized %dst

failed(%p: Panic):
    drop %dst.source
    propagate %p

cancelled():
    drop %dst.source
    propagate cancellation
```

The wait registers once. Capture after registration and before delivery.
The caller's frame waits for the result. The builder owns cleanup of the
initialized prefix until it returns. These are logical records in a save.

```text
caller   update@12  point 2  schema 1  waiting for build -> result 6
callee   build@42   point 4  schema 3  destination caller.result[6]
fields   source = object 7  tokens = uninitialized
wait     job 9  registration committed  delivery pending
cleanup  drop result[6].source on panic or cancellation
```

### Restoring on another target

1. Resolve `build@42` and `update@12`, both points and schemas. Verify
   the live destinations, object 7, job 9 and outstanding cleanup.
   The source claim moved into the field. There is no second `%src`
   claim or value for the uninitialized tokens.
2. Rebuild result 6 in the destination's layout. The source reference
   might be in a register on arm64. Materialize it once at capture.
   On x86-64 bind object 7 through the destination field map. The direct
   interpreter can bind the same logical IDs in its value array.
3. Resume the existing wait without registering job 9 again. Deliver
   exactly one outcome. The native entry needs neither the interpreter
   nor the original register map.

| Outcome | Builder action | Caller obligation |
| --- | --- | --- |
| Success | Initialize tokens and transfer the completed index. | Drop both fields once when the index dies. |
| Panic | Drop only the source and propagate the panic. | Unwind without dropping the unfinished result. |
| Cancellation | Drop only the source and propagate cancellation. | Leave the destination empty. |

Reject a missing owner, a forged initialized bit, a duplicate delivery
or an unknown point before publishing restored state. A new `build@43`
with a different cleanup list cannot resume point 4 by name. Use an
explicit migration or restore the original program. To test an edit,
[patched replay](../runtime/patched-replay.md) rewinds before the affected
call and activates the replacement for a future call.
