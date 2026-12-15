---
category: Standard library
projected: true
---

# Filesystem functions in os

`os.glob` streams its matches, and the compiler and tools call the public
`os` filesystem functions instead of private stage-zero helpers.

## Design

Filesystem operations are functions directly on `os`, one function per
operation; public `io.files` is gone. A selector remains only where every
option means the same thing and returns the same type. See
[the main API plan](nupp-api-on-main.md#a39-filesystem-mutations-and-temporary-names)
for the surrounding work.

### Selected API

| Function | Returns | Replaces |
| --- | --- | --- |
| `os.exists(path)` | `true`, `false`, or `nil, err` | `exists` |
| `os.stat(path)` | `kind, size, modified, readonly, err`; follows links | `info`, `isfile`, `isdirectory` |
| `os.lstat(path)` | the same, describing a link itself | `issymlink` |
| `os.readlink(path)` | `target, err` | `readlink` |
| `os.mkdir(path)` | `ok, err`; creates parents | `mkdir` |
| `os.list(dir)` | iterator of `name, kind`; streams in batches; raises like `io.lines` | `list` |
| `os.glob(pattern)` | iterator of `io.Path`; traversal order; raises on failure | eager `glob` |
| `os.copy(from, to)` | `ok, err` | `copy` |
| `os.symlink(target, link, kind?)` | `ok, err` | `symlink` |
| `os.writeatomic(path, bytes)` | `ok, err` | `writeatomic` |
| `os.mktemp(prefix?, suffix?, dir?)` | owned `TemporaryPath`, `err` | `tmpfile` |
| `os.mktempdir(prefix?, suffix?, dir?)` | owned `TemporaryPath`, `err` | `tmpdirectory` |
| `os.appdir(which)` | `AppPath, err`; `config`, `data` or `cache`; creates it | `configurationpath`, `datapath`, `cachepath` |
| `os.setappid(org, app)` / `os.appid()` | nothing / `org, app` | `setappid`, `appid` |
| `os.fscaps()` | cached `os.FsCaps` | `capabilities` |
| `os.persiststorage()` | `ok, err` | `requestpersistentstorage` |
| `os.uuid(version: 4 | 7)` | canonical UUID string | `os.uuid4`, `os.uuid7` |

Deleted without replacement because nothing outside their own tests called
them: `userfolder`, `executabledirectory`, `setreadonly`. `readonly` stays in
`stat`'s results. `os.remove` and `os.rename` are unchanged.

Types: `os.Path` (union alias), `os.AppPath`, `os.TemporaryPath`,
`os.FileKind`, `os.AppDir`, `os.FsCaps`. Public `Info`, `Entry`,
`TemporaryOptions`, `UserFolder` and their constructors are gone.

### Decisions and their reasons

- `stat` keeps the error last (`nil, nil, nil, nil, err`). The checker cannot
  declare a correlated return union such as
  `(Kind, integer, number, boolean) | (nil, io.Error)`; with `nil, err`, `size`
  would type as `integer | io.Error | nil`. `assert(os.stat(p))` therefore
  cannot carry the error. Declarable correlated result packs would fix this
  for every multi-value function and are separate language work.
- `lstat` replaces a `follow` flag: `os.stat(p, false)` does not say what it
  does at the call site.
- `os.list` types as `function(): (string?, os.FileKind)`, matching how `pairs`
  reads, because the generic `for` narrows only its first variable.
- A loop that breaks out of `os.list` leaves the directory to the collector
  (`ffi.gc` on the handle box), as an unfinished `io.lines` leaves its file.
  Abandoning 2,000 listings exhausts nothing in the suite.
- `exists` uses a dedicated native call (`Path::try_exists`) with no output
  buffer; absence returns `NUPP_NATIVE_FILES_ABSENT`, failure a status.
  Browser `exists` is its own host effect that answers only `NotFoundError` as
  absence.
- `stat` no longer builds an intermediate table; the FFI output buffer per call
  remains.
- App roots keep their stored names (`configuration`, `data`, `cache`) under
  the shorter selectors, so browser storage locations do not move. The root
  cache resets when the app id changes and still recreates a removed root.
- `fscaps` is built once per provider. Typed code cannot write it (`@readonly`
  fields); untyped Lua can, as with every record.
- `os` loads the filesystem implementation on first call, through
  `@requires-dynamically io.internal.files`; a clock-only program carries none
  of it at any optimization level.

### UUID

UUID generation is one public function: `os.uuid(4)` selects random UUIDs
and `os.uuid(7)` selects time-ordered UUIDs. The required parameter has type
`4 | 7`, so checked calls reject other versions. Unchecked Lua calls keep
runtime validation before invoking the helper. Feature discovery and aliases
use the single function. The private provider keeps its version-specific
contract. The selector needs no options table or dispatch-table allocation;
UUID generation and validation keep their own storage costs.

### Glob streaming

`os.glob` is an iterator. It yields matches in traversal order, without
collecting all matches or constructing a result array. Matching keeps `*`,
`?`, character classes, and recursive `**`; zero matches ends iteration.
Opening or traversal failures raise consistently with `os.list`.

Sorting is an explicit caller operation that collects and sorts results.
There is no public eager-glob alias or array-backed iterator presented as
streaming. Native traversal uses bounded batches; returned paths and
traversal state still need storage. Early abandonment keeps the same
resource cleanup guarantees as directory iteration. Private eager helpers
the pinned compiler needs stay until its callers migrate; they are not
public APIs.

### Stage zero

The pinned stage zero has the `os` filesystem functions. The image
`STAGE0_IMAGE_TAG` names, `v0.0.15-native-api-seed.6`, and the core seed
cold builds start from, `v0.0.15-core-seed.11`, both export `os.list`,
`os.glob` and `os.mkdir`, and their compilers map `os` to
`nupp.runtime.standardos`.

The compiler and tools still call `io.internal.files` directly. It exports
every `os` function with the same name and signature, except that `list`
answers `nil, reason` for a directory it cannot open. Those callers switch
to `os.*` (`fs.children` and the `pcall`-free `list` callers need
`os.list`'s raising form handled).

The benchmark runner uses the private UUID helper inside its GPU-cost
branch; it moves to `os.uuid(4)` with them.

`native/include/nuppnative.h` declares `nuppNativeFilesList`,
`nuppNativeFilesUserFolder`, `nuppNativeFilesExecutablePath` and
`nuppNativeFilesSetReadOnly`. Nothing in the repository defines them: the
native files provider calls the VM's files host. They go with the callers'
switch.

The pinned compiler stages its own `io.files` facade, which type-checks the
checkout's `nupp.runtime.bindings.files` against the provider contract it
was built with. The binding therefore exports `any`, and its two importers
annotate the contract themselves. The typed export returns with the
callers' switch, once a cold rebuild from the pinned stage zero accepts it.

PRs: split

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_filesystem_independent_followups["filesystem-independent-followups Advance glob and seed compatibility independently"]
    filesystem_glob_streaming["filesystem-glob-streaming Stream glob results through the filesystem provider"]
    filesystem_stage_zero_pin["filesystem-stage-zero-pin Pin stage zero to a release with the os filesystem functions"]
    filesystem_stage_zero_helpers["filesystem-stage-zero-helpers Retire filesystem helpers retained for stage zero"]
  end
  spec_landing_stage_2[["spec landing-stage-2"]]
  filesystem_stage_zero_pin --> filesystem_stage_zero_helpers
  spec_landing_stage_2 --> filesystem_glob_streaming
  spec_landing_stage_2 --> filesystem_stage_zero_helpers
```
<!-- /task-graph -->

## Tasks

- [ ] `filesystem-independent-followups` Advance glob and seed compatibility independently (**PARALLEL**) (**PHASE**)
  - [ ] `filesystem-glob-streaming` Stream glob results through the filesystem provider
    - Depends on spec: `landing-stage-2`
    - Door: one-way: `os.glob` changes from returning an array and an error to a raising iterator, which breaks every caller.
    - `os.glob` returns the iterator described above through the native and browser providers, and its callers use it.
    - Tests cover traversal order, every pattern form, zero matches, opening and traversal failures, early abandonment and bounded retained storage on each platform.
  - [ ] `filesystem-stage-zero` Move the stage zero pin, then retire its helpers
    - [x] `filesystem-stage-zero-pin` Pin stage zero to a release with the `os` filesystem functions (**MANUAL**)
      - `STAGE0_IMAGE_TAG` names a release whose `os` has the filesystem functions.
    - [ ] `filesystem-stage-zero-helpers` Retire filesystem helpers retained for stage zero
      - Depends on spec: `landing-stage-2`
      - Compiler, tool and benchmark callers use `os.*`, the header declares none of the four unused native exports, and the files binding has its typed export again.
      - A cold rebuild from the pinned stage zero succeeds.
