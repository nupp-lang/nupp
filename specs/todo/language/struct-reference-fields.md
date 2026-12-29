---
category: Language
---

# Structs that hold references

An edition 2 struct may hold any type a record may. It is still a value: a copy
has its own fields, and the objects those fields refer to are shared.

## Requirements

- R1. A struct's field may have any type a record's field may, except the struct
  itself by value.
- R2. Copying, comparing and hashing a struct treats each field by its own
  type's rule.
- R3. A `cdef struct` holds only what C can, as
  [C layout](edition-two-types.md#c-layout) says.
- R4. The library takes such a struct wherever it takes one of numbers.

This is a spec of its own because it waits on `nogc`, and the repository's move
to edition 2 waits on all of [edition 2's types](edition-two-types.md). It only
adds programs, so no package is rewritten a second time for it.

## Design

The owner decided on 29 December 2026 that a struct may hold references. Its
fields may be strings, arrays, maps, optionals, functions, records, interfaces,
type variables and other structs.

```nupp
local struct Entry
    name: string
    tags: Array<string>
    owner: Person?
end
```

Copying one copies each field the way that field's type copies. Two copies of an
`Entry` have a `name` each, and share the array and the person. Records stay
references with identity, so an array of records holds references, and a program
that wants its elements side by side uses a struct. Two structs are still equal
when their fields are, each compared by its own type's `==`. A struct can't
contain itself except through a reference.

`check/init.nupp`'s `reifiableField` decides today both what a struct may hold
and what C can read. The two become separate questions.

The storage is the ownership work's: `ownership-values` lays such a struct out in
frames, arrays, snapshots and worker copies, and drops its fields. A store into
an element readies the new fields' claims before it lets go of the old ones, and
an array that grows moves its elements with their claims. Nothing is built for
the collector that work replaces, so the checker refuses these fields until then,
except in that work's own tests, which turn the refusal off.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_values_struct_fields["values-struct-fields Let a struct hold references"]
    values_struct_references["values-struct-references Admit reference fields in the checker (R1, R2, R3)"]
    values_struct_library["values-struct-library Use them through the library (R4)"]
  end
  spec_nogc[["spec nogc"]]
  values_struct_references --> values_struct_library
  spec_nogc --> values_struct_references
```
<!-- /task-graph -->

## Tasks

- [ ] `values-struct-fields` Let a struct hold references (**PHASE**)
  - [ ] `values-struct-references` Admit reference fields in the checker (R1, R2, R3)
    - Depends on spec: `nogc`
    - Door: one-way: edition 2 structs with reference fields become valid programs.
    - A struct holds each kind of field [Design](#design) names, and one that contains itself by value, or a `cdef struct` with such a field, is refused with an `explain` entry.
    - Changing a field of one copy leaves the other's alone, and a change to an array or record both hold shows in both, plain and typed.
    - Equality compares each field by its own type's rule, and a struct whose fields all satisfy `Hash` works as a map's key.
  - [ ] `values-struct-library` Use them through the library (R4)
    - `Array`, `Span`, `HashMap`, the derives and `serde.json` take a struct with string, array and optional fields. `Columns<T>` keeps a column for each field or names the field it refuses.
    - `docs/learn/language/types/records-and-structs.md` describes copying, identity and the C layout rule for edition 2.
