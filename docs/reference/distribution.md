---
order: 700
title: Distribution
---

# Distributing a program

Build a [binary target](../learn/projects/build.md) on the machine you plan
to support. Ship the launcher, its matching `.core` directory and any shared
libraries the build places beside the launcher. Keep their relative paths.

For example, `nupp build` in a project created with `nupp init app hello`
writes a package like this on macOS and Linux.

```text
build/hello
build/hello.core/<generation>/
    hello.bundle
    runtime
    lib/
    notices/
```

Run `./build/hello`. The launcher locates the runtime and the program bundle
relative to itself. Copying only `hello` leaves both behind. A clean build
in a new output directory gives you a single generation to ship.

On Windows, ship the executable, its `.core` directory and any adjacent DLLs.
The executable reads the `current` file inside the directory to select a
generation. Windows loads some DLLs before the program reads that file.

## Packaging fixpoint

`nupp fixpoint --binary` checks the compiler's own packaging. It builds
the target named by `selfHost.binary`, uses that compiler to build the
same target again and compares the two executable files byte for byte.
Use `nupp fixpoint` to compare the self-hosted compiler and runtime outputs.

## Versions

Every number below versions something another process, another build, or
another release reads back. Each is checked on read, and nothing is migrated
before 1.0: a reader that finds a version it does not know refuses, naming the
version it found and the one it reads, rather than guessing.

Two policies cover them. A document another process reads -- a manifest, a
report -- carries an integer `schemaVersion` (or the older `schema`) and is
bumped whenever its shape changes. A binary contract -- an ABI, the payload
trailer -- is versioned apart from any document, because it versions the bytes
two programs exchange rather than what one of them wrote. Payloads and runtimes
are rebuilt with the toolchain that reads them.

| Format | Version | Rule | Declared in |
| --- | --- | --- | --- |
| Native provider ABI | 2 | exact major | `native/include/nuppnative.h` `NUPP_NATIVE_ABI_VERSION` |
| Native extension ABI | 1 | exact | `native/include/nuppextension.h` `NUPP_EXTENSION_ABI_VERSION` |
| Legacy payload trailer | 1 | exact | `src/nupp/tools/build/package.nupp` `PAYLOAD_VERSION` |
| Catalog bundle transport | 1 | exact | `native/corebridge/main.c` `BUNDLE_FORMAT` |
| Documentation model | 3 | read by consumers | `src/nupp/tools/doc/init.nupp` `schemaVersion` |
| Coverage report | 1 | exact | `src/nupp/tools/coverage.nupp` `SCHEMA_VERSION` |
| Test report | 1 | exact, for `--rerun` | `src/nupp/tools/cli/test.nupp` `schemaVersion` |
| Bench record | 5 | an older record is an inconclusive baseline | `src/debug/bench.nupp` `schema` |
| GPU cost records | 1 | read by consumers | `src/nupp/runtime/provider/gpucosts.nupp` `schemaVersion` |

To bump one, change the constant and this row together; a test holds the two to
the same number. A major ABI bump is two-phase when stage zero reads it: a
release whose reader accepts both versions ships first, the stage-zero pin moves
to it, and only then does the writer bump.

Caches are not in this table. Every cache is keyed on the compiler that wrote
it, so a mismatch is a miss and costs a cold rebuild, never an error; see [Cache
and failure behavior](../learn/projects/build.md#cache-and-failure-behavior).
`nupp --json` output is not either: its version is the compiler's, and
`--schema` is its contract.

## Limits

Build a separate package for each host platform. A program reuses the
compiler's runtime. Building a project C dependency from source still
requires a C compiler. Include external data files the program opens by
path, or declare them as [resources](../learn/projects/build.md#resource-destinations)
to carry them in the program bundle.

See [Native runtime and support](native-runtime.md) for release platforms.
