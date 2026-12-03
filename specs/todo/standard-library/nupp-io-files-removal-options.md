---
repo: nupp
category: Standard library
---

# Filesystem functions in os

## Design

> Remaining work is limited to the open glob-streaming and post-stage-zero cleanup items below. The public filesystem move and UUID consolidation are delivered on main and present on core-dev.

Public `io.files` is removed. Its operations are functions directly on `os`,
one function per operation. The earlier target of 14 functions is dropped: it
produced selector dispatchers, positional boolean flags, and calls padded with
`nil`. A selector remains only where every option means the same thing and
returns the same type. See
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
| `os.glob(pattern)` | iterator of `io.Path`; traversal order; raises on failure | eager `glob`; follow-up pending |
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

### UUID and glob follow-up

UUID generation is one public function: `os.uuid(4)` selects random UUIDs
and `os.uuid(7)` selects time-ordered UUIDs. The required parameter has type
`4 | 7`, so checked calls reject other versions. Unchecked Lua calls retain
runtime validation before invoking the helper. Both old public
names are removed; feature discovery and aliases use the single function.
The private provider retains its version-specific contract. The selector requires no
options table or dispatch-table allocation; UUID generation and validation
retain their own storage costs.

`glob` becomes an iterator rather than retaining its old sorted-array
contract. It yields matches in traversal order, without collecting all
matches or constructing a result array. Matching retains `*`, `?`, character
classes, and recursive `**`; zero matches ends iteration. Opening or
traversal failures raise consistently with `os.list`.

Sorting is an explicit caller operation that collects and sorts results.
There is no separate public eager-glob alias or array-backed iterator
presented as streaming. Native traversal uses bounded batches; returned
paths and traversal state still require storage. Early abandonment must
retain the same resource cleanup guarantees as directory iteration.
Private eager helpers required by the pinned compiler can remain until
its callers migrate; they are not duplicated public APIs.

- [x] Consolidate UUID exports, checked surface, feature tracking, callers,
  docs and tests; verify both versions, invalid versions, lazy loading, and
  the absence of retired names.
- [ ] Implement glob streaming through the provider, migrate callers, and
  verify full pattern behavior, errors, resource cleanup, and bounded
  retention before replacing the public eager result.

UUID consolidation is pushed to main at `238efb8da`. See
[the receipt](https://github.com/nupp-lang/nupp/commit/46889896d). Glob streaming
remains pending.

### Stage zero

The pinned stage zero does not know the new `os` members, so the compiler and
tools call `io.internal.files` directly. It exports every `os` function with
the same name and signature, except that `list` answers `nil, reason` for a
directory it cannot open. When the pin moves past this change, switch those
callers to `os.*` (`fs.children` and the `pcall`-free `list` callers need
`os.list`'s raising form handled).

The benchmark runner likewise uses the private UUID helper inside its
GPU-cost branch until the pin supports `os.uuid`; migrate that call to
`os.uuid(4)` when the pin moves.

The pinned bundle also runs against the checkout's native library and calls
its `nuppNativeFilesList`, `UserFolder`, `ExecutablePath` and `SetReadOnly`
exports. Those stay in Rust and the header until the pin moves, then go.

Building stage 1, the pinned compiler still maps `os.remove` to its own
`io.files` and stages that bundled facade, which type-checks the checkout's
`nupp.runtime.bindings.files` against the old provider contract. The binding
therefore exports `any`, and its two importers annotate the contract
themselves. Restore the typed export when the pin moves.

### Execution

- [x] Inventory functions, types, callers, and allocation paths.
- [x] Select the one-function-per-operation API and the three deletions.
- [x] Native: `Listing` batches, `exists`, FFI exports, header, Rust test.
- [x] Move private modules to `io.internal.files.*`; provider contract,
  native and browser providers, browser host `exists` effect.
- [x] `os` functions, types, builtin members, feature table, surface and
  bundled-source registrations; compiler and tools callers.
- [x] Tests, docs, examples, formatter and LSP fixtures, Wasm fixture.
- [x] Broad suites and fixpoint; integrate and push to main. The 13 AOT and
  standalone-binary cases need the pinned LLVM, which this machine lacks;
  CI covers them.
- [ ] After the stage-zero pin moves: compiler and tools to `os.*`; delete the
  four retired native exports; restore the typed binding export.

## Tasks

- [ ] `filesystem-independent-followups` Advance glob and seed compatibility independently (**PARALLEL**)
  - [ ] `plan-b125e87a76692f0739` Stream glob results through the filesystem provider
    - Replace the current eager array result with the agreed iterator. Exercise traversal order, failures, early close, bounded storage and affected callers on each platform.
  - [ ] `plan-2be830da09a38d79da` Retire filesystem helpers retained for stage zero
    - Check which private compiler and tool calls the pinned seed still needs. Move eligible callers to the public os surface and verify a cold rebuild before deleting the old entry points.

## Completed work

These tasks were marked complete before the toolkit migration. Their IDs
and acceptance criteria are kept with the spec.

- [x] `plan-f1fa8a9141f3ef67a2` Consolidate UUID exports, checked surface, feature tracking, callers,
- [x] `plan-9695a8c666fbfa8f8b` Inventory functions, types, callers, and allocation paths.
- [x] `plan-9033b318aab9b1af1f` Select the one-function-per-operation API and the three deletions.
- [x] `plan-1b5b4c3e4404a3e9db` Native: Listing batches, exists, FFI exports, header, Rust test.
- [x] `plan-10eb7799b76c05f7e0` Move private modules to io.internal.files.*; provider contract,
- [x] `plan-9d5bf9fe9d98305a36` os functions, types, builtin members, feature table, surface and
- [x] `plan-466fe4ea585400383b` Tests, docs, examples, formatter and LSP fixtures, Wasm fixture.
- [x] `plan-8e11f681771a72e5df` Broad suites and fixpoint; integrate and push to main. The 13 AOT and
