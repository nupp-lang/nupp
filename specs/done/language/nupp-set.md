---
repo: nupp
category: Language
---

# Set<T>: a set contract, with a table kind as its built-in implementation

## Design

Status: proposed for the native core. The public contract, built-in Set
kind and factories below are planned. Keep the current bitset behavior
while testing any new conformance. The
[table and object design](../runtime/nupp-native-runtime/core-design-tables-and-objects.md#design)
owns representation, tracing and ordinary table behavior.

### What it is

`Set<T>` is a contract, as Java's `Set` is an interface with `HashSet`,
`TreeSet`, `EnumSet` and live views such as `map.keySet()` behind it. Anyone can
implement a set however suits the data: a view over another value, a bitset, a
sorted set, a range. Generic code takes `Set<T>` and works with all of them.

The built-in implementation is a table kind, `table.Set<T>`, returned by
`table.createset`. It is still a Lua table: elements are keys whose value is
`true`, so `s[k]`, `s[k] = true` and `s[k] = nil` are ordinary table syntax, and
`pairs`, `next` and `table.freeze` work unchanged.

```nupp
local a = table.createset("x", "y", "z")
local b = table.createset("y", "z", "w")

local u = a | b        -- Set{"x", "y", "z", "w"}   union
local i = a & b        -- Set{"y", "z"}             intersection
local d = a - b        -- Set{"x"}                  difference
local s = a ~ b        -- Set{"x", "w"}             symmetric difference

print(i <= a, i < a)   -- true  true    subset, proper subset
print(a == b)          -- false         same elements
print(#a)              -- 3             element count
print(table.contains(a, "y"), a.y)   -- true  true  (contract form, built-in fast path)
print(tostring(a))     -- Set{"x", "y", "z"}

a.w = true             -- add
a.x = nil              -- remove

local function overlap<T>(p: Set<T>, q: Set<T>): integer
    return #(p & q)    -- any implementation
end
```

### The contract

Lua indexing does not separate a value's own fields from set membership: for a
record, `s["count"]` reaches the record's `count` field before any membership
logic runs. So the contract is defined by operations that cannot collide, not
by `s[x]`:

- **Membership:** a new metamethod `__contains(self, x): boolean`, reached
  through `table.contains(s, x)`, as Python's `__contains__` sits behind `in`.
- **Size and iteration:** Lua's `__len` and `__pairs` (`pairs(s)` yields
  `element, true`).
- **Set math:** the operator metamethods below.

An implementation declares these through Nupp's metamethod contracts. Because
membership never goes through `s[x]`, a record implementing a set may also have
ordinary fields and methods.

```nupp
-- illustrative; the spelling follows the metamethod-contract rules
local record KeyView<K, V> is Set<K>
    @private source: {[K]: V}
    metamethod __contains(self, k: K): boolean return self.source[k] ~= nil end
    metamethod __len(self): integer return table.count(self.source) end
    metamethod __pairs(self) ... end
end
```

**Default operators.** Given `__contains`, `__len` and `__pairs`, the library
supplies default implementations of every operator, as Java's `AbstractSet`
does. An implementation overrides one only when it has a faster way; a bitset's
`&` is a word-wide AND, not a loop.

**Result kinds.** When both operands are the same implementation and it
overrides the operator, the result is that implementation (a bitset `&` a
bitset is a bitset). Otherwise the default produces a new built-in
`table.Set<T>`.

### Custom element hashing

`table.newhashset(hash, ...)` constructs a library `Set<T>` from the supplied
members. Its hash function takes an element of type `T` and returns an
`integer`. Insertion and membership use that integer to find the bucket, then
use ordinary table-key equality to distinguish elements in the bucket. Equal
keys must produce the same hash, and an element's hash must stay stable while
it belongs to the set. Iteration yields the original elements.

`table.createset(...)` uses the native table lookup and update paths directly.
The custom-hash set uses the default set operators, which produce a
`table.Set<T>` for results that are sets.

### Decisions

The contract's element type may become an associated `Element` once equality
constraints exist; [the associated types plan](associated-types-adoption.md#design)
(AT4) decides that with both versions of the generic algorithms written out.

1. **`Set<T>` is the contract; `table.Set<T>` is the built-in implementation.**
   The contract is a builtin type name, like `Type<T>`. The built-in kind is a
   refinement of `{[T]: true}`, so it also passes wherever a plain set table is
   expected and `if allowed[name]` checks `name`'s type.
2. **The built-in kind lives in the core, not in a Lua metatable trick.** A
   metatable-only set cannot track its size: `__newindex` fires only when a key
   is added, so `s[k] = nil` notifies nothing and `#s` would count every time.
   The core's table kinds already include a packed
   array part; a set kind keeps its element count in the table header, updated
   by the core's own insert and delete paths, and stores elements as ordinary
   hash keys, so membership is exactly as fast as a plain table. Storing a
   non-`true` value switches the table to the general kind, as packed arrays do.
3. **The constructor is `table.createset(...)`.** It returns a plain-table kind,
   so it belongs with `table.create`. Use `table.newpool` as the example of
   the `new` prefix for objects with methods. Variadic only: a list form
   waits for a real need, because `table.unpack` of a large array overflows the
   argument stack and a loop is three lines. With constant arguments the
   compiler builds the set at compile time, as it would a table literal; with
   dynamic arguments it sizes the hash part once.
4. **Operators, Python's mapping onto Lua's metamethods:**

   | Metamethod | Operator | Result |
   | --- | --- | --- |
   | `__bor` | `a \| b` | new set: union |
   | `__band` | `a & b` | new set: intersection |
   | `__sub` | `a - b` | new set: difference |
   | `__bxor` | `a ~ b` | new set: symmetric difference |
   | `__le` | `a <= b` | boolean: subset |
   | `__lt` | `a < b` | boolean: proper subset |
   | `__eq` | `a == b` | boolean: same elements |
   | `__len` | `#a` | integer: count (read from the header for the built-in kind) |
   | `__tostring` | `tostring(a)` | `Set{...}` in deterministic order |

   `a >= b` and `a > b` follow, since Lua evaluates them as `b <= a` and
   `b < a`. Left out: `+` (reads as arithmetic), `*` and `..` (no single
   obvious meaning for sets). Binary operators require both operands to be
   `Set<T>` with the same `T`.
5. **No methods on the built-in kind.** Its membership is `s[x]`, so methods
   through `__index` would collide with elements: `__index` fires only for
   absent keys, and a set containing `"count"` would make `s.count` return
   `true`. Anything beyond the operators is a `table` function. Record
   implementations, whose membership goes through `__contains`, may have
   methods.
6. **Equality is by contents; keys are by identity.** Two equal sets are still
   different keys in another table. Python handles this by making mutable sets
   unhashable and adding `frozenset`. Nupp documents it; a frozen set that
   compares and hashes by contents can come later if a real program needs it.
7. **In-place updates come from ownership, plus one explicit form.** `a = a | b`
   (and compound `a |= b`) builds a new set by meaning. When the compiler can
   prove `a` is uniquely owned and dead after the operation, allocation
   elimination's `takes` reuse (A4b) updates `a` in place, so loops can grow a
   set without allocating a replacement table. Code that wants in-place mutation
   uses `table.setunion(a, b)`, `table.setintersect(a, b)` and
   `table.setsubtract(a, b)`, which change `a` and return it; they accept any
   `Set<T>` on the right.
8. **`bytes.Bitset` implements `Set<integer>`,** with word-wide overrides for
   every operator, instead of being a separate set capability.
9. **One built-in view: `table.keyset(t)`,** a live `Set<K>` over a table's
   keys with no copying, as Java's `keySet()`. Further views and sorted or
   range sets are libraries, built on the contract.

### Interactions

- **Collector.** The built-in kind is a table: its hash part gets card bitsets
  when large and old, and a frozen set is permanently old (generational
  collector).
- **Snapshots and workers.** The built-in kind is captured and transferred as a
  table with its kind; the count is recomputed or carried, never trusted from a
  foreign heap without checking. Record implementations follow record rules.
- **Iteration.** `pairs(s)` yields `element, true`, in Nupp's deterministic
  order for the built-in kind; record implementations define their order.
- **One name per capability.** `table.Set<T>`, the custom-hash set and
  `bytes.Bitset` all implement the same `Set<T>` contract.

### Stages

- [ ] **S1: the kind.** Core table kind with header count maintained on insert
      and delete, the switch to a general table on a non-`true` value, and
      `table.createset`.
- [ ] **S2: the contract.** `Set<T>` as a builtin type, the `__contains`
      metamethod and `table.contains`, `__len` and `__pairs` requirements, and
      metamethod-contract checking for record implementations.
- [ ] **S3: operators.** The nine metamethods for the built-in kind, default
      implementations for any `Set<T>`, result-kind rules, `tostring` order,
      and the three in-place `table` functions.
- [ ] **S4: implementations.** `bytes.Bitset` as `Set<integer>` with
      word-wide overrides, `table.keyset(t)` and `table.newhashset(hash, ...)`.
- [ ] **S5: reuse.** Confirm allocation elimination A4b rewrites `a = a | b`
      in place for uniquely owned `a`, with a benchmark loop that grows a set
      without allocating a replacement table.
- [ ] **S6: docs.** Reference sections for the contract and the built-in kind,
      an implementation guide (the three primitives, overriding defaults),
      `explain` coverage for the refusals, and the equality pitfall.

Stage-zero rule: the checker and runtime ship in a pre-release first; `src/`
uses sets only after the pin moves.

### Tests

Measure repeated union with identical inputs and results in two cases: an
owned left operand the compiler can reuse and an aliased left operand whose
original contents remain observable. Record result-table allocations and
hash storage growth separately. A steady-state loop with sufficient capacity
should allocate no new result tables or hash storage when the left operand is
reusable. A growing loop may still resize hash storage.

Membership, add and remove through raw syntax keep `#s` exact; every operator
against a reference computed with plain tables, including empty sets and
self-operations (`a | a`, `a - a`); default operators on a record implementation
match the built-in kind; mixed implementations produce a built-in result; a
bitset's overrides match the defaults; a record set with a field named like an
element still answers `table.contains` correctly; refusals for mixed element
types and method-style access on the built-in kind; conversion to a general
table when a non-`true` value is stored; deterministic `tostring`; frozen sets
refuse writes; collect-at-every-allocation and snapshot round trips. Force
custom hash collisions, check that membership and iteration preserve distinct
elements and deduplicate equal keys, and verify that `table.createset` uses the
native lookup and update paths.

## Tasks

- [x] `set-representation-and-contract` Establish independent set foundations (**PARALLEL**)
  - [x] `set-table-kind` Implement the counted table-set kind
    - Maintain count across insertion and deletion. Verify fallback to an ordinary table on a non-true value and add table.createset.
  - [x] `set-contract` Define the Set contract and membership behavior
    - Check membership, length and iteration, including record implementations with colliding field names.
- [x] `set-operators` Implement set operators and in-place operations
  - Compare operators and default implementations against plain-table controls. Verify result kinds, deterministic display and self-operations.
- [x] `set-adoption-and-coverage` Extend set adoption, reuse and documentation (**PARALLEL**)
  - [x] `set-bitset-keyset-views` Add bitset conformance and keyset views
    - Compare word-wide bitset overrides with generic operations and verify that keyset views retain the source table's keys.
  - [x] `set-custom-hash` Add caller-supplied hashing to library sets
    - Verify collision handling, table-key equality, and the native fast path
      for sets constructed with `table.createset`.
  - [x] `set-storage-reuse` Measure storage reuse for a uniquely owned set
    - Compare repeated union with and without storage reuse and verify equivalent results and allocation counts.
  - [x] `set-docs` Document the Set contract and built-in kind
    - Cover implementation, default overrides, equality and the diagnostics for refused operations.
