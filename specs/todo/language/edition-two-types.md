---
category: Language
---

# Edition 2 types

Edition 2 has a type of its own for arrays, maps and sets, computes in every
number width, and copies a struct when it is assigned. The
[language core](../../design/planning/rewrite-core/language-core.md) contract
fixes what these mean, and this spec builds them.

```nupp
local struct Item
    id: i64
    weight: f32
end

local items: Array<Item> = {}
items:push(Item(id = 1, weight = 0.5))
local first = items[0]            -- borrows the element
local copy: Item = first          -- copies it
local names: Map<i64, string> = {[1] = "lamp"}
print(names[2])                   -- nil
```

## Requirements

- R1. `i8` to `i64`, `u8` to `u64`, `f32` and `f64` are ordinary values with
  arithmetic in their own width, and mixing two is an error.
- R2. A struct is a value: assigning it, passing it or storing it copies its
  contents, and a copy nobody can observe is not made.
- R3. `Array<T>` owns its elements, stores numbers and structs inline, grows
  only through its library, and stops the program on an index out of bounds.
- R4. `Map<K, V>` and `Set<T>` are interfaces that a literal builds, and
  `HashMap`, `HashSet`, `SortedMap` and `SortedSet` implement them.
- R5. Edition 2 source has one way to write each: `{T}` and `{[K]: V}` are
  refused as types, and `nupp migrate --edition 2` rewrites them.
- R6. Edition 1 programs mean what they mean today, since the pinned seed
  and the repository stay in edition 1 until
  [the flip](editions-and-migration.md#seed-and-pins).
- R7. Only a `cdef struct` promises C's layout in edition 2.
- R8. A value whose type is a union of string literals is stored as the
  index of its member, and text is compared or made only where the program
  converts it.

## Design

### Decisions

The owner decided these on 27 December 2026, and the contract records them:

- `Array<T>` and `Map<K, V>` replace `{T}` and `{[K]: V}`.
- Reading a missing key of a map gives `nil`, so `m[k]` has type `V?`.
- An array grows only by `push` and `insert`. Assigning at `#a` or past it
  stops the program.
- `math.i32.saturate(x)` clamps to the type's range, beside
  `math.i32.wrap(x)`, and every integer width has both.
- These land before the repository moves to edition 2, so every module is
  rewritten once.

### Numbers

`src/nupp/compiler/check/fixedwidth.nupp` refuses the narrow widths as
values today, because they describe storage. Edition 2 allows them wherever a
type is. A narrow integer sits in a 64-bit slot, extended by its sign or with
zeros, and an `f32` in a float slot, rounded. Frames, signatures and the
typed calling convention keep their two register classes.

Arithmetic computes in 64 bits and then checks that the result fits its
width, or rounds it to `f32`. Rounding a `f64` result of one `f32` operation
gives the `f32` result exactly for `+`, `-`, `*`, `/` and the square root. The
operations the [portable typed IR](../../design/planning/rewrite-core/typed-bytecode.md#typed-opcodes)
contract names, such as `ADD.I32` and `MUL.F32`, do both in one step, and
come later where a measurement asks for them.

`i32(x)` converts from any number type and stops the program when the value
does not fit. A name of a type is called, so a local of that name hides it.

### Structs

Edition 1 holds a struct by reference to its storage, so passing one and
changing a field changes the caller's. Edition 2 copies at each binding,
argument, return and store. The lowering makes every copy
first, and then leaves one out where the effects show that neither side is
written or kept while both are live. Reading a nested struct or an array's
element in place copies nothing, and neither does an `exclusive` parameter, which
is how a function changes its caller's struct.

Two structs are equal when their fields are, so one that holds `NaN` isn't equal to
itself.

A closure and its surroundings share a variable that is assigned after the
capture, and for a struct variable, writing a field such as `p.x = 2` on either
side counts as assigning it. A struct that nobody changes after the capture is
captured by value.

A program that relied on the reference changes meaning without an error, so
`nupp migrate --edition 2` flags each binding, argument or store after which
either side is written.

#### C layout

A `cdef struct` has C's field order, sizes and alignment, and holds only what C
can. An ordinary struct promises none of that, so the compiler may order its
fields as it likes and may change the order from one release to the next. It
needs that freedom once
[structs hold references](struct-reference-fields.md).

A `cdef struct` is a value like any other struct: it is built, copied and
compared the same way, and has methods. These need one, and refuse an ordinary
struct with a fix that writes `cdef`:

- a parameter or result of a `cdef function`, by pointer or by value;
- `nupp export-c`, and a layout or an offset the program asks for;
- a view of a struct's bytes, a file or a GPU buffer included.

`nupp migrate --edition 2` writes `cdef` on each struct that is used in one of
these ways, and on each struct such a one holds.

### Arrays

An `Array<T>` is a library record that holds a list and its count. The
runtime's lists already keep numbers and booleans unboxed in a block
that needs no per-element release. Snapshots, recordings, workers and the
compiled tiers already handle them, so the array adds only its bounds, its
0-based index and its count of elements that may be `nil`. A literal makes the
list with its elements' type and hands it over. The typed code reads and
writes the list with `LISTGET` and `LISTSET` once `Array`'s index methods are
written in place. An array of structs stores values inline. Its layout
describes how to copy, save and drop each field. Nothing emitted `SPANLEN`, `SPANGET`
and `SPANSET`, so they are deleted.

A loop over an array counts the indexes it has when the loop starts.

It coerces to `Span<T>`. A span borrows the array, so the array cannot grow
while one is live: the methods that change its length take it `exclusive`. An
array whose element type isn't known until run time is lent as it is kept.
`Columns<T>` takes over the columnar layout of `table.Array`, whose other
layout is `Array<T>` or `T[N]`.

### Maps and sets

`Map<K, V>` and `Set<T>` are root interfaces. `HashMap` and `HashSet` are Nupp
library code over the [method protocol](retire-metatables.md#the-method-protocol),
kept in insertion order: the entries stand in lists, and a table says where a
key's is, by the key or by its `__hash`. A loop over a map may change values and
take keys out, and stops the program when it adds one. Any key type
that satisfies `Hash` works, and `NaN` is refused where it is inserted. The
operators `Set` has today keep their meaning.

Lists of numbers and booleans keep them unboxed, and so does the index that
says where each such key is, a packed list of integers that two library calls
read and make (`keyindex.nupp`). So a map of numbers needs no per-element
release. Any other key is found through a table.

### String literal unions

The owner decided this on 1 January 2027. Which compiler builds it is not
decided, so the phase starts with that choice.

```nupp
type Target = "arm64" | "x86_64" | "wasm32"

local struct Build
    target: Target                -- one byte
    jobs: i32
end

local function width(target: Target): i64
    return switch target do
        case "arm64", "x86_64" -> 8
        case "wasm32" -> 4
    end
end

local host: Target = "arm64"              -- the member, index 0
local asked: Target? = Target(arguments[0])  -- nil for any other text
print(string(host))                       -- arm64
```

A type that is a union of string literals and nothing else has its members
numbered from 0 in the order the type writes them. A value of the type is
that index: a `u8` for up to 256 members and the next width that holds them
beyond that, in a local, a field, an element and an argument alike. `T?` of
such a type keeps one more index for `nil`. A union that also holds `string`
or any type that is not a string literal stays a string.

A literal where the type is expected is its member, and a literal that is not
a member is an error, as today. `==` and `~=` against a literal or another
value of the type compare the indexes. Two union types are different types
even with the same members, since the indexes are each type's own.

A `switch` over such a value names every member in its cases and takes no
`else`. One that misses a member is an error that lists what is missing, so
adding a member to the type finds every `switch` that has to learn it. It
compiles to one jump indexed by the value.

Converting is explicit and calls the type, as a number conversion does.
`Target(text)` takes a `string` and gives `Target?`, `nil` when the text is
no member. `string(value)` gives the member's text. These two are the only
places the program compares or makes the text. Passing a value of the type
where a `string` is expected, and a `string` where the type is, are errors
that name the conversion. `print`, `tostring` and string interpolation show
the text. A snapshot, a recording and a serialized value write the text, not
the index, so reordering the members of a type does not change what was
saved.

### Until the flip

The repository's own library is edition 1 until the flip, so an edition 2
module still meets `{T}` in the signatures it calls. The type keeps its
meaning there: a literal passed as one makes a table, and its result is
indexed and iterated as today. An `Array<T>` is not a `{T}`, and passing one is
an error that names the copy to write. Only writing `{T}` in edition 2 source
is refused.

A literal is a collection only where nothing expects a type of it: bound to a
name with no annotation, returned by a function with no declared result, or
walked by a loop. One whose fields are all names keeps the type of each field.
One passed as `any` or as a type variable makes a table, since the function may
be edition 1's. That can change once edition 1 is gone.

Code that runs as the program compiles, a `comptime` block or an `@comptime`
function, has only tables, since the collections' modules cannot be called
there. `{T}` and `{[K]: V}` stay valid in it, and a literal makes a table.

A record field's default of a collection type is built afresh for each value.
A record with a constructor refuses such a default, and assigns the field in
the constructor.

`src/` uses none of this before the pin moves to a seed that knows it, which
is the one `edition-seed-release` publishes.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_values_cases["values-cases Run a conformance case as edition 2"]
    values_cases["values-cases Run a conformance case as edition 2"]
  end
  subgraph phase_values_types["values-types Build numbers, structs and arrays"]
    values_number_locals["values-number-locals Allow every width as a value (R1)"]
    values_number_conversions["values-number-conversions Convert by calling the type (R1)"]
    values_integer_division["values-integer-division Refuse / on integers (R1)"]
    values_struct_copies["values-struct-copies Copy a struct where it is bound, passed or stored (R2)"]
    values_struct_elided["values-struct-elided Leave out the copies nobody can observe (R2)"]
    values_struct_migrate["values-struct-migrate Flag the sites whose meaning changes (R2, R5)"]
    values_array_type["values-array-type Name, build and bound arrays (R3)"]
    values_array_library["values-array-library Grow and search arrays in library code (R3)"]
    values_array_opcodes["values-array-opcodes Read and write elements in typed code (R3)"]
    values_array_collected["values-array-collected Drop, save and send arrays by their layout (R3)"]
    values_array_inline["values-array-inline Store structs inline and lend spans (R2, R3)"]
    values_array_columns["values-array-columns Move columnar storage to Columns<T> (R3, R5)"]
  end
  subgraph phase_values_maps["values-maps Give maps and sets types of their own"]
    values_map_hash["values-map-hash Build hashed maps and sets (R4)"]
    values_map_sorted["values-map-sorted Build sorted maps and sets (R4)"]
  end
  subgraph phase_values_one_form["values-one-form Leave one way to write each"]
    values_bare_literals["values-bare-literals Give a literal with no expected type a type (R4, R5)"]
    values_old_types_refused["values-old-types-refused Refuse {T} and {[K]: V} as types (R5, R6)"]
    values_types_migrated["values-types-migrated Rewrite the types and their uses (R5)"]
    values_struct_c_layout["values-struct-c-layout Promise C layout for cdef struct alone (R5, R7)"]
  end
  subgraph phase_values_unions["values-unions Store a union of string literals as an integer"]
    values_union_compiler["values-union-compiler Decide which compiler builds it"]
    values_union_stored["values-union-stored Store a member as its index (R8)"]
    values_union_switch["values-union-switch Jump by the index in a switch (R8)"]
  end
  values_cases --> values_number_locals
  values_number_locals --> values_number_conversions
  values_number_conversions --> values_integer_division
  values_cases --> values_struct_copies
  values_struct_copies --> values_struct_elided
  values_struct_elided --> values_struct_migrate
  values_cases --> values_array_type
  values_array_type --> values_array_library
  values_array_library --> values_array_opcodes
  values_array_opcodes --> values_array_collected
  values_array_collected --> values_array_inline
  values_array_inline --> values_array_columns
  values_integer_division --> values_map_hash
  values_struct_migrate --> values_map_hash
  values_array_columns --> values_map_hash
  values_map_hash --> values_map_sorted
  values_map_sorted --> values_bare_literals
  values_bare_literals --> values_old_types_refused
  values_old_types_refused --> values_types_migrated
  values_types_migrated --> values_struct_c_layout
  values_struct_c_layout --> values_union_compiler
  values_union_compiler --> values_union_stored
  values_union_stored --> values_union_switch
```
<!-- /task-graph -->

## Tasks

- [x] `values-cases` Run a conformance case as edition 2 (**PHASE**)
  - A case names its edition, and `conformance.run`, `refuses`, `traps` and `opcodes` compile its programs in it, including one that declares a record. The cases "number is not a type", "integer division by zero traps" and "an export without a written type is refused" run without their pending marks.
- [ ] `values-types` Build numbers, structs and arrays (**PHASE**) (**PARALLEL**)
  - [x] `values-numbers` Compute in every width
    - [x] `values-number-locals` Allow every width as a value (R1)
      - Each of the ten types is a local, a parameter, a result, a record field and a captured variable, and an in-process test checks each at both ends of its range, plain and typed.
      - `+`, `-`, `*` and unary `-` stop the program where the result leaves the width, and `f32` results equal the same operation in C for a fixed set of random operands.
      - The cases "sized numbers are ordinary values", "a constant takes the type it meets" and "a constant that does not fit is refused" pass without their pending marks.
    - [x] `values-number-conversions` Convert by calling the type (R1)
      - Door: one-way: `math.i32.saturate` and its siblings become public functions.
      - An in-process test converts between every pair of types at the edges of both, checked, wrapping and saturating, including NaN and infinities from floats.
      - Mixing two widths is an error whose fix writes the conversion, and "mixing widths is refused" passes without its pending mark.
    - [x] `values-integer-division` Refuse `/` on integers (R1)
      - The error offers `//` and a conversion to `f64`, `nupp migrate --edition 2` handles each integer `/` by a rule of its own, and "integer slash is refused" passes without its pending mark.
  - [x] `values-structs` Treat a struct as a value
    - [x] `values-struct-copies` Copy a struct where it is bound, passed or stored (R2)
      - A struct is built from named fields, `Point(x = 1)`, and an in-process test changes one side after each of binding, passing, returning and storing in a field or element, and the other side keeps its value, plain and typed.
      - A field changed after a closure captures the struct shows on both sides, whichever side changed it, plain and typed.
      - An `exclusive` parameter changes the caller's struct, and a pointer to a struct keeps its meaning.
      - The conformance cases about structs and their operators pass without their pending marks. "An operator is a method of its type" has `f32` fields, so it also needs `values-number-locals`.
    - [x] `values-struct-elided` Leave out the copies nobody can observe (R2)
      - An in-process test counts the copies a program makes: none for a callee that only reads, and one where either side is written while both are live.
    - [x] `values-struct-migrate` Flag the sites whose meaning changes (R2, R5)
      - `nupp migrate --edition 2` flags each binding, argument and store after which either side is written, and rewrites none of them, with an in-process test of a flagged and an unflagged site for each.
  - [ ] `values-arrays` Give arrays a type of their own
    - [x] `values-array-type` Name, build and bound arrays (R3)
      - `Array<T>` works as a local, field, parameter and result for numbers, structs, records, strings and optionals, with literals, `#`, indexing and `for i, x in a`.
      - An index out of bounds stops the program, including a store at `#a`.
      - The cases "every index starts at zero" and "an index out of bounds traps" pass without their pending marks.
    - [x] `values-array-library` Grow and search arrays in library code (R3)
      - Door: one-way: `Array`'s methods become public.
      - `push`, `pop`, `insert`, `remove`, `clear`, `sort`, `find` and `slice` are Nupp code with doc comments and tests, and "array growth is library code over element access" passes without its pending mark.
    - [x] `values-array-opcodes` Read and write elements in typed code (R3)
      - The typed code of a loop that sums an `Array<i64>` or an `Array<f64>` makes no call for an element and holds `LISTGET` of that type, and one that fills it holds `LISTSET`.
      - The task's pull request gives the loop's time beside the same loop over a list in edition 1, interpreted and compiled.
      - "a proved index needs no bounds check" is written with `Array<i64>`, asks that the array's own check is gone, and passes without its pending mark.
    - [ ] `values-array-collected` Drop, save and send arrays by their layout (R3)
      - Dropping 100,000 arrays of scalars touches no elements. Copying and replacing reference-bearing elements balances independent claims and revisits no internal edge.
      - A snapshot, a recording and a worker transfer each round trip arrays of numbers, structs and records.
    - [x] `values-array-inline` Store structs inline and lend spans (R2, R3)
      - An `Array<Point>` keeps its structs' bytes in one block, traced through their reference fields alone, and a store copies the bytes.
      - It coerces to `Span<T>`, and growing the array while a span is live is a compile error.
      - The four `SPAN` cases pass on that block without their pending marks, or the opcodes are deleted.
    - [x] `values-array-columns` Move columnar storage to `Columns<T>` (R3, R5)
      - Door: one-way: edition 2 programs that name `table.Array` stop compiling.
      - `Columns<T>` shares the indexing and iteration interfaces, the tests of `table.Array`'s columnar layout pass on it, and `table.Array` in edition 2 is an error that names the replacement for its layout.
- [ ] `values-maps` Give maps and sets types of their own (**PHASE**)
  - [ ] `values-map-hash` Build hashed maps and sets (R4)
    - Door: one-way: `Map`, `Set`, `HashMap` and `HashSet` become root names of edition 2.
    - `HashMap` and `HashSet` are Nupp code over the method protocol, keep insertion order across removal and growth, give `nil` for a missing key, refuse `NaN`, and iterate in the same order after a snapshot is restored.
    - Maps and sets of scalars require no per-element release. Replacement, removal and growth transfer or drop independently held payloads exactly once.
    - The case "a literal takes the type its context expects" passes without its pending mark, and today's set operator tests pass on `HashSet`.
  - [x] `values-map-sorted` Build sorted maps and sets (R4)
    - Door: one-way: `SortedMap` and `SortedSet` become root names of edition 2.
    - Both iterate by their key's `Ord` after random insertions and removals checked against a sorted array, and `Ordered` in a bound accepts them and refuses a map that promises no order.
- [ ] `values-one-form` Leave one way to write each (**PHASE**)
  - [x] `values-bare-literals` Give a literal with no expected type a type (R4, R5)
    - Positional entries make an `Array`, keyed ones a `Map`, and `{}` is an error that asks for a type. They wait for this phase because an edition 1 signature still takes a table.
    - The cases "an empty literal with no expected type is refused" and "a keyed literal with no expected type is a map" pass without their pending marks.
  - [x] `values-old-types-refused` Refuse `{T}` and `{[K]: V}` as types (R5, R6)
    - Door: one-way: edition 2 programs that write either type stop compiling.
    - Each is an error in edition 2 source with a fix and an `explain` entry, a signature from an edition 1 module still means a table, and edition 1 is unchanged.
  - [ ] `values-types-migrated` Rewrite the types and their uses (R5)
    - `nupp migrate --edition 2` rewrites both types, an append to `push`, and the literals that build them, and flags a table used as both a list and a map and a list that holds `nil`, each with an in-process test.
    - `bench/edition-migration/dry-run.md` records the repository's rewritten and flagged sites with these rules.
  - [ ] `values-struct-c-layout` Promise C layout for `cdef struct` alone (R5, R7)
    - Door: one-way: edition 2 programs that hand an ordinary struct to C stop compiling.
    - Each use [C layout](#c-layout) lists is refused for an ordinary edition 2 struct, and accepted once its fix is applied, with an `explain` entry. Edition 1 is unchanged.
    - A `cdef struct` is copied, compared, built from named fields and given methods as an ordinary one is, plain and typed.
    - `nupp migrate --edition 2` writes `cdef` on a struct passed to C, on one it holds and on one `export-c` names, and leaves another alone, each with an in-process test.
- [ ] `values-unions` Store a union of string literals as an integer (**PHASE**)
  - [ ] `values-union-compiler` Decide which compiler builds it (**MANUAL**)
    - The owner names the compiler that takes the type's layout and the `switch` lowering: the one in `src/compiler/edit` or the one it replaces.
  - [ ] `values-union-stored` Store a member as its index (R8)
    - Door: one-way: edition 2 programs that pass such a value as a `string` without converting it stop compiling.
    - A field of a five-member union takes one byte in a struct, and `==` against a literal compiles to an integer compare with no string compare.
    - `Target(string(value))` is `value` for every member, `Target` of a text that is no member is `nil`, and `print` shows the member's text.
    - Passing the value where a `string` is expected, and a `string` where the type is, are each an error with a fix that writes the conversion and an `explain` entry.
  - [ ] `values-union-switch` Jump by the index in a `switch` (R8)
    - Door: one-way: edition 2 programs with a `switch` over such a value that has an `else` or misses a member stop compiling.
    - The bytecode of a `switch` over a five-member union has one indexed jump and no string compare.
    - A `switch` that misses a member is refused with the missing members named, and one with an `else` is refused, each with an `explain` entry.
