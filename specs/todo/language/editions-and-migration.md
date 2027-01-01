---
category: Language
---

# Editions and migration

A package declares the edition its source is written in, and the current
compiler learns the new edition's meaning before anything else of the
[core rewrite](../planning/rewrite-core.md#phases) starts. The whole
repository then moves to the new edition in one pull request, and the old
edition is deleted once nothing uses it.

```nupp
-- package.nupp
return Manifest(
    name = "game",
    edition = 2,
    build = {targets = {"game"}}
)
```

## Requirements

- R1. A package names its edition in its manifest, and every module in the
  package is checked and lowered by that edition. A module cannot choose
  an edition of its own.
- R2. The new edition means what the
  [language core](../../design/planning/rewrite-core/language-core.md)
  contract says: 0-based indexing and positions, typed `{}` literals, no
  `number`, untyped constants with `i64` and `f64` defaults, validated
  UTF-8 strings beside `bytes`, and an `any` that can only be stored,
  passed and narrowed.
- R3. The current compiler implements both editions, so the pinned seed
  can build a compiler that builds a tree in either one.
- R4. A migration tool rewrites a package from the old edition to the new
  one using the checker's types. A site it cannot classify is a diagnostic
  with its reason, never a guess.
- R5. The repository moves to the new edition in one pull request, with
  every suite and `nupp fixpoint --runtime core` passing on its head.
- R6. `package.nupp`, a literal checked against a manifest record type,
  replaces the executable `nupp.lua`.
- R7. The old edition, the generated `nupp.lua`, the `edition` key and the
  migration tool are deleted once nothing in the repository reads them. A
  later breaking change that needs the seed to build both languages adds a
  temporary edition again and deletes it the same way.

## Design

### Edition scope

The edition exists for the bootstrap and for code outside this
repository. Inside it, no two packages differ for longer than the flip
takes, so the compiler never has to make two editions agree inside one
build of the tree. The key is a package manifest key because the unit of
migration is the package: the tool runs over one, and a dependency keeps
its own edition until its owner moves it.

The old edition is edition 1 and the new one is edition 2. A manifest
without the key is edition 1 when it is a `nupp.lua` and edition 2 when it
is a `package.nupp`, so an edition 1 `package.nupp` says `edition = 1`. A
seed that reads `package.nupp` therefore needs no later release to read one
without the key: once every manifest is a `package.nupp`, the key, the
checker's edition switch and the migration tool are deleted, and the
compiler has one language again.

### Index base in lowering

This part of the edition changes the code that indexes, not the storage it
reads. The [edition 2 types spec](edition-two-types.md) then gives arrays, maps
and sets types and storage of their own.
Tables keep the runtime's array part for the keys `1..n`
(`src/nupp/runtime/core/coretables.nupp`), and an edition 2 module's
`a[i]` lowers to the access edition 1 would write as `a[i + 1]`. The
offset is added where bracket indexing lowers to core form
(`bracketIndex` in `src/nupp/compiler/pe/coreform.nupp`), where sealed
views describe element access (`src/nupp/compiler/vm/indexedaccess.nupp`,
`src/nupp/compiler/types/indexedviews.nupp`), and where frame and data
arrays are addressed (`src/nupp/compiler/vm/framearrays.nupp`). `#a`
keeps its meaning, the count of elements. `carray` is already 0-based, so
under edition 2 a C array and a Lua-backed array index alike.

Because storage does not change, an array built by edition 1 code reads
correctly from edition 2 code. What does not cross an edition boundary
safely is a position held as an integer: an offset returned by an edition 1
`string.find` and passed to an edition 2 `string.sub` is one off. The
repository never mixes editions past the flip, and outside packages are
told so in the edition's reference section.

Every library function that takes or returns a position gets an edition 2
binding the checker resolves by the caller's edition: `ipairs`,
`table.insert`, `table.remove`, `table.move`, `table.concat`, `select`,
`string.sub`, `string.byte`, `string.find`, `string.index`,
`string.rindex`, `string.codes`, `utf8.offset`, `utf8.codepoint`, and the
`init` arguments and match spans of `regex`'s `test`, `find`, `each`,
`replace` and `split`. The
complete list is held to the
[library inventory](../../design/standard-library/nupp-library-inventory.md),
so a function added later declares its edition 2 behavior with it.
`regex` counts from 1 in both editions until the
[text matching spec](../standard-library/nupp-text-patterns.md#tasks)'s
`text-edition-offsets` adds its edition 2 bindings.

`string.byte` keeps its results in edition 2 and only its positions move: it
takes a range, gives one result for each byte, and gives none past the end,
which code that scans to the end of a string tests for. The read that takes
one position from 0, always gives an integer and stops the program out of
range is a function of its own, `byteat`, on strings and spans alike, with
`u32le` and `u32be` beside it. It counts from 0 in both editions, so it has
no edition 2 binding. `string.byte` is not made to mean `byteat`, since a
scan that relied on the missing result would then stop the program where it
used to finish.
Storing arrays from 0 belongs to the new core, under the
[portable typed IR](../../design/planning/rewrite-core/typed-bytecode.md)
contract, not to this spec.

### Literals and numbers

A `{}` literal in edition 2 takes its type from the expected type: an
annotation, a parameter, a field or a return. Its checking lives where
table expressions are checked today (`tableExpr` in
`src/nupp/compiler/check/expr.nupp`, `bindings.nupp` and `calls.nupp`). An
empty `{}` with no expected type is a new diagnostic whose fix adds the
annotation the use implies.

`number` is the primitive `types.number` in
`src/nupp/compiler/types/init.nupp`, which also maps `integer`, `float32`
and `float64` onto it. Edition 2 refuses `number` and offers the integer
or float type the language core contract names, chosen from the binding's
uses. The sized types take short names in edition 2: `int8` to `int64`
become `i8` to `i64`, `uint8` to `uint64` become `u8` to `u64`, and
`float32` and `float64` become `f32` and `f64`, which already name the
`math.i32` family of modules.

A numeric literal is an untyped constant. It and any expression made only
of constants stay exact until they meet a type, take the expected type
when there is one, and default to `i64` for an integer and `f64` for a
float otherwise. A constant out of range for its type is an error.
`src/nupp/compiler/types/consteval.nupp` holds exact integers only to
2^53 (`MAX_EXACT`), and `src/nupp/compiler/types/fixedwidth.nupp` owns the
literal membership test. Untyped constants need the full `i64` and `u64`
range, so the exact domain grows.

### Strings

Edition 2 strings are valid UTF-8. A string built from bytes, read from a
file or received from C is validated where it is made, and invalid input is
an error at that boundary that names the `bytes` alternative. Binary data
that edition 1 code keeps in strings moves to `bytes`. The string library
lives in `src/nupp/runtime/core/gueststrings.nupp`, and the
`utf8-text` branch's helpers document "1-based byte offsets" and "Strings
are not yet guaranteed to be valid UTF-8"; both change here, offsets
through the bindings above and validation at construction.

Edition 2 has no Lua patterns. The
[text matching spec](../standard-library/nupp-text-patterns.md#retiring-lua-patterns)
refuses their forms in edition 2, gives each a fix onto the string helpers
or `regex`, and adds the pattern translation the migration tool runs. The
flip does not wait for that phase: until it lands, edition 2 accepts a Lua
pattern as edition 1 does, with its positions counted from 0, and the
repository's patterns move when the refusals arrive.

### Dynamic values

The language core gives an `any` one operation, narrowing. Today's compiler
accepts more in both editions: `boxed.length` on an `any` checks and is
looked up when it runs, and an `any` converts to a written type without a
check. Edition 2 refuses a field, a method, a call, an index or an operator
on an `any`, and an implicit conversion from one, at the site. The
diagnostic names the narrowing to write.

The compiler, the standard library and the tests use `any` in thousands of
places, so this isn't part of the flip. The sites are counted first, then
narrowed, and the refusal lands once none is left. The pinned seed doesn't
need the rule, because it accepts everything the rule allows.

### Migration tool

`nupp migrate --edition 2 [PACKAGE]` checks a package under edition 1 and
rewrites it to edition 2 from the checked types:

- `for i = 1, #t do ... t[i] ... end` becomes `for i = 0, #t - 1`, when
  every use of `i` in the body is an index of `t` or arithmetic the tool
  can carry.
- `t[#t + 1] = v` becomes an append.
- A position passed to or returned from a function in the list above
  shifts by one, when the tool can follow it from the call to its use.
- `number` becomes the type its uses imply, and an untyped `{}` gets the
  annotation its use implies.
- `int32`, `uint8`, `float64` and the other sized type names become `i32`,
  `u8`, `f64` and the rest.
- A string that holds binary data becomes `bytes` when every use is a
  byte operation.

- A package's `groups.lua` becomes `tests/groups.nupp`, the same
  text, when it checks as Nupp. `nupp test` reads either until edition 1
  is deleted, and then only `tests/groups.nupp`.

Any other site is reported with its rule and its reason, and the tool
leaves it unchanged. The dry run over the repository counts the flagged
sites by rule before the flip is planned, and that count is the size of
the hand work.

### Seed and pins

The pinned seed builds the compiler, so the compiler that implements
edition 2 is written in edition 1 and built by today's seed. Its release
becomes the new seed, and the `STAGE0_CORE_*` entries in
`scripts/toolchain.pins` move to it. Only then can the repository's own
source and manifests use edition 2.

The pinned seed does not run on every host it is pinned for. On an
aarch64 Amazon Linux host, `bin/nupp` stops with "the core seed does not
run on this host". The new seed release fixes that for every host in
`STAGE0_CORE_HOSTS`.

### Manifest

`nupp.lua` is a Lua program that returns a table, and
`src/nupp/tools/build/manifest.nupp` validates what it returns. `package.nupp`
replaces it with one `Manifest` literal checked against the record type and
closed key lists the build owns, which is where an unknown key is refused
today. The compiler has to know the configuration before it has a checking
environment to run comptime in, so `src/nupp/compiler/packagemanifest.nupp`
evaluates the literal from the syntax tree: literals, tables, joined
strings and `const` names above the `return`. It calls nothing, so a
manifest reads no files, no clock and no environment, and an error is
reported at the key it concerns.

The file is named for what it is, a package's manifest, and its presence
marks the package root. It is data, not build logic: a name like
`build.nupp` would read as a script that runs, as `build.zig` and `build.rs`
do.

The pinned seed reads `nupp.lua`, and a key it does not know fails every
build. Until a seed that reads `package.nupp` is pinned, each package's
`nupp.lua` is generated from its `package.nupp`, and CI fails when the two
differ. This spec owns the manifest format, and
[nupp-workspaces](../tooling/nupp-workspaces/nupp-workspaces.md) builds
its workspace manifest on it.

### Order after retire-metatables

The flip also rewrites code that
[`retire-metatables`](retire-metatables.md) changes, and
the language core contract takes its method protocol as given. The first
task waited on that phase by hand.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_edition_semantics["edition-semantics Teach the current compiler the new edition"]
    edition_metatables_landed["edition-metatables-landed Wait for retire-metatables on main"]
    edition_manifest_key["edition-manifest-key Declare a package's edition (R1)"]
    edition_indexing["edition-indexing Index from zero in edition 2 (R2, R3)"]
    edition_literals["edition-literals Type {} and constants by their destination (R2)"]
    edition_no_number["edition-no-number Refuse number in edition 2 (R2)"]
    edition_utf8["edition-utf8 Validate strings in edition 2 (R2)"]
    edition_text_literals["edition-text-literals Refuse a literal that is not UTF-8 (R2)"]
  end
  subgraph phase_edition_migration["edition-migration Build the migration tool and size the flip"]
    edition_migrate_tool["edition-migrate-tool Rewrite a package to edition 2 (R4)"]
    edition_dry_run["edition-dry-run Count the sites the flip leaves to hand work"]
  end
  subgraph phase_edition_seed["edition-seed Make the edition 2 compiler the seed"]
    edition_seed_release["edition-seed-release Publish a seed that knows edition 2"]
    edition_pin_move["edition-pin-move Pin the edition 2 seed"]
  end
  subgraph phase_edition_manifest["edition-manifest Replace nupp.lua with package.nupp"]
    edition_manifest_record["edition-manifest-record Check manifests against a record type (R6)"]
    edition_manifest_generated["edition-manifest-generated Generate nupp.lua for the pinned seed"]
  end
  subgraph phase_edition_flip["edition-flip Move the repository to edition 2"]
    edition_flip_repo["edition-flip-repo Migrate every package in one pull request (R5)"]
  end
  subgraph phase_edition_dynamic["edition-dynamic Leave narrowing as the only use of an any"]
    edition_any_count["edition-any-count Count the uses of an any that don't narrow it"]
    edition_any_refused["edition-any-refused Refuse a field read on an any (R2)"]
  end
  subgraph phase_edition_retire["edition-retire Delete the old edition and the edition mechanism"]
    edition_migrate_test_groups["edition-migrate-test-groups Move a package's test groups to Nupp (R4)"]
    edition_old_removed["edition-old-removed Delete edition 1 (R7)"]
    edition_manifest_seed["edition-manifest-seed Publish a seed that reads package.nupp"]
    edition_lua_manifest_removed["edition-lua-manifest-removed Delete the generated nupp.lua files"]
    edition_mechanism_removed["edition-mechanism-removed Delete the edition key and the migration tool (R7)"]
  end
  spec_edition_two_types[["spec edition-two-types"]]
  spec_test_suite_reset[["spec test-suite-reset"]]
  edition_metatables_landed --> edition_manifest_key
  edition_manifest_key --> edition_indexing
  edition_indexing --> edition_literals
  edition_literals --> edition_no_number
  edition_no_number --> edition_utf8
  edition_utf8 --> edition_text_literals
  edition_text_literals --> edition_migrate_tool
  edition_migrate_tool --> edition_dry_run
  edition_dry_run --> edition_seed_release
  edition_seed_release --> edition_pin_move
  edition_pin_move --> edition_manifest_record
  edition_manifest_record --> edition_manifest_generated
  edition_manifest_generated --> edition_flip_repo
  edition_flip_repo --> edition_any_count
  edition_any_count --> edition_any_refused
  edition_any_refused --> edition_migrate_test_groups
  edition_migrate_test_groups --> edition_old_removed
  edition_old_removed --> edition_manifest_seed
  edition_manifest_seed --> edition_lua_manifest_removed
  edition_lua_manifest_removed --> edition_mechanism_removed
  spec_edition_two_types --> edition_seed_release
  spec_test_suite_reset --> edition_migrate_test_groups
```
<!-- /task-graph -->

## Tasks

- [ ] `edition-semantics` Teach the current compiler the new edition (**PHASE**)
  - [x] `edition-metatables-landed` Wait for retire-metatables on main (**MANUAL**)
    - `specs/todo/language/retire-metatables.md` or its `done` copy exists
      on `main`, and its first phase has landed.
  - [x] `edition-manifest-key` Declare a package's edition (R1)
    - Door: one-way: `edition` becomes a manifest key that packages outside this repository write.
    - `nupp.tools.build.manifest` accepts `edition = 1` and `edition = 2`,
      refuses any other value with the key's path, and treats a missing key
      as edition 1.
    - The checker and every lowering read the edition from the module's
      package. An in-process test checks one source under both editions and
      gets different results.
    - The repository's own manifests do not use the key until
      `edition-pin-move` lands.
  - [x] `edition-indexing` Index from zero in edition 2 (R2, R3)
    - Bracket indexing, sealed view access and frame and data array access
      add the offset for edition 2 modules, and table storage is unchanged.
    - Every function in the design's position list that exists on `main`
      has an edition 2 binding the checker resolves by the caller's
      edition, the ones text matching adds are refused until it adds them,
      and the library
      inventory records each.
    - In-process tests cover `a[0]`, `#a`, `ipairs`, `table.insert`,
      `table.remove` and `string.sub` under both editions, and an array
      built in edition 1 reads correctly from edition 2.
  - [x] `edition-literals` Type `{}` and constants by their destination (R2)
    - An edition 2 `{}` takes its expected type, and an empty `{}` with no
      expected type reports a new diagnostic with a fix and an `explain`
      entry.
    - Numeric literals are untyped constants with `i64` and `f64` defaults,
      exact over the full `i64` and `u64` range, and an out-of-range
      constant is an error at the literal.
  - [x] `edition-no-number` Refuse `number` in edition 2 (R2)
    - `number` in an edition 2 module reports a diagnostic whose fix names
      the integer or float type the binding's uses imply.
    - An edition 2 module spells sized types `i8` to `i64`, `u8` to `u64`,
      `f32` and `f64`, and the long names report a diagnostic whose fix
      writes the short one.
    - Edition 1 checking is unchanged, which the existing suites show.
  - [x] `edition-utf8` Validate strings in edition 2 (R2)
    - A string made from bytes, a file read or a C value is validated where
      it is made, and invalid input raises an error naming `bytes`.
    - The offsets of the string and `utf8` helpers on `main` are 0-based
      under edition 2, and the reference sections for strings state both
      editions. Text matching's helpers take theirs as they land.
  - [x] `edition-text-literals` Refuse a literal that is not UTF-8 (R2)
    - Each form of string literal whose bytes are not valid UTF-8 is an error
      at the literal in edition 2, and `nupp migrate --edition 2` flags it.
- [ ] `edition-migration` Build the migration tool and size the flip (**PHASE**)
  - [x] `edition-migrate-tool` Rewrite a package to edition 2 (R4)
    - Door: one-way: `nupp migrate --edition 2` is a CLI command outside packages call.
    - Each rewrite in the design has an in-process test with a site it
      rewrites and a site it flags instead.
    - A flagged site is a diagnostic with its rule, its reason and its
      position, and `--json` reports the same records.
    - Running the tool on its own output changes nothing.
  - [x] `edition-dry-run` Count the sites the flip leaves to hand work
    - `bench/edition-migration/dry-run.md` records, for the whole
      repository, rewritten and flagged sites by rule and by top-level
      directory, with the command that produced them.
- [ ] `edition-seed` Make the edition 2 compiler the seed (**PHASE**)
  - [ ] `edition-seed-release` Publish a seed that knows edition 2 (**MANUAL**)
    - Depends on spec: `edition-two-types`
    - Door: one-way: a published release that later pins and outside builds fetch.
    - The release carries a core seed for every host in
      `STAGE0_CORE_HOSTS`, and each one runs on that host, including
      `aarch64-unknown-linux-gnu` on an aarch64 Amazon Linux host.
  - [ ] `edition-pin-move` Pin the edition 2 seed
    - The `STAGE0_CORE_*` entries in `scripts/toolchain.pins` name the new
      release with verified digests.
    - `nupp fixpoint --runtime core` passes from the new pin on Linux and
      macOS.
- [ ] `edition-manifest` Replace `nupp.lua` with `package.nupp` (**PHASE**)
  - [x] `edition-manifest-record` Check manifests against a record type (R6)
    - Door: one-way: `package.nupp` and its `Manifest` record become the project file format.
    - The build reads `package.nupp` as one `Manifest` literal, and an unknown
      key, a wrong type or a call that would read a file reports the key's path
      and position.
    - A `package.nupp` without `edition` is edition 2, and a `nupp.lua` without
      it is edition 1.
    - `nupp init` writes `package.nupp`.
  - [x] `edition-manifest-generated` Generate `nupp.lua` for the pinned seed
    - Every package in the repository has a `package.nupp`, and its `nupp.lua`
      is generated from it.
    - A CI check fails when a generated `nupp.lua` differs from what its
      `package.nupp` generates.
- [ ] `edition-flip` Move the repository to edition 2 (**PHASE**)
  - [ ] `edition-flip-repo` Migrate every package in one pull request (R5)
    - The tool's rewrites and the hand fixes for every flagged site land in
      one pull request, and every package manifest says `edition = 2`.
    - Every suite and `nupp fixpoint --runtime core` pass on its head.
    - `bench/edition-migration/dry-run.md` records the flagged sites fixed
      by hand and the defects the suites found after the tool ran.
- [ ] `edition-dynamic` Leave narrowing as the only use of an `any` (**PHASE**)
  - [ ] `edition-any-count` Count the uses of an `any` that don't narrow it
    - `bench/edition-migration/dynamic-values.md` records them for the whole
      repository by kind (field, method, call, index, operator, conversion)
      and by top-level directory, with the command that produced them.
  - [ ] `edition-any-refused` Refuse a field read on an `any` (R2)
    - Door: one-way: edition 2 programs that read a field of an `any` stop compiling.
    - Each kind of use reports a diagnostic with an `explain` entry, and
      in-process tests check each beside the same program with the value
      narrowed. Edition 1 checking is unchanged.
    - The repository has no such use, and
      `nupp fixpoint --runtime core` passes.
    - The conformance case "a field of an any is refused" passes without
      its pending mark.
- [ ] `edition-retire` Delete the old edition and the edition mechanism (**PHASE**)
  - [ ] `edition-migrate-test-groups` Move a package's test groups to Nupp (R4)
    - Depends on spec: `test-suite-reset`
    - `nupp migrate --edition 2` renames a package's `groups.lua` to `tests/groups.nupp` when it checks as Nupp, and otherwise flags it with the check's diagnostics, each in an in-process test.
    - Once edition 1 is deleted, `nupp test` reads only `tests/groups.nupp`, and a project with only `groups.lua` gets a diagnostic that names `nupp migrate`.
  - [ ] `edition-old-removed` Delete edition 1 (R7)
    - Door: one-way: edition 1 programs stop compiling.
    - The compiler refuses `edition = 1` with a diagnostic that names
      `nupp migrate`, reads a manifest without the key as edition 2, and
      the edition 1 lowering, bindings and checker rules are gone.
  - [ ] `edition-manifest-seed` Publish a seed that reads `package.nupp` (**MANUAL**)
    - Door: one-way: a published release that later pins fetch.
    - The release reads `package.nupp`, reads a manifest without `edition` as
      edition 2, and runs on every host in `STAGE0_CORE_HOSTS`.
  - [ ] `edition-lua-manifest-removed` Delete the generated `nupp.lua` files
    - The pin names the release from `edition-manifest-seed`, no `nupp.lua`
      remains in the repository, and the generation check is gone.
    - `nupp fixpoint --runtime core` passes from that pin.
  - [ ] `edition-mechanism-removed` Delete the edition key and the migration tool (R7)
    - Door: one-way: `nupp migrate` and the `edition` key stop being accepted.
    - No manifest has an `edition` key, the manifest record type has no
      such field, and the checker and lowerings have no edition switch.
    - `nupp migrate`, the migration tool and their suites are gone, and
      `nupp fixpoint --runtime core` passes from the pin.
