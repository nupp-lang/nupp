---
order: 710
title: Native runtime and support
---

# Native runtime and support

The compiler lowers a program to a VM image, and the native core runs it. The
core is written in Nupp and compiled to machine code. A small C startup
transport starts it, maps its first memory and hands it the platform calls it
cannot make itself.

| Layer | Where | Responsibilities |
| --- | --- | --- |
| language and compiler | `src/nupp/compiler` | types, effects, ownership, suspension policy, facility selection, lowering to VM images |
| native core | `src/nupp/runtime/core`, `src/nupp/runtime/vm` | image loading, the interpreter step function, the heap and collector, tasks and scheduling, foreign calls |
| VM declarations and modules | `vm/decls`, `vm/lib` | the `nupp.vm.*` primitives the runtime supplies, and the standard modules it implements itself |
| C startup transport | `native/corebridge`, `native/corec` | process startup, initial mappings, the libuv loop, sockets, processes and the HTTP transport |
| pinned C libraries | `scripts/c-libraries` | libuv, libcurl, OpenSSL, libffi, zlib, ISA-L, SQLite, libyaml and cmark-gfm, each called through checked FFI |

Native resources cross into Nupp as plain values and handles. The C side works
on copied bytes and descriptors; Nupp owns task, scheduling and protocol
policy.

## Facility selection

Authors select APIs, not build features. The compiler records the native
facilities a program's image reaches, and a [`binary`
target](../learn/projects/build.md)'s runtime links those, such as `net` and
`http`, and no others.

## Release support matrix

The release workflow builds the compiler on each platform's own runner:

| Platform | Release archive |
| --- | --- |
| `x86_64-unknown-linux-gnu` | `nupp-linux-x86_64.tar.gz` |
| `aarch64-apple-darwin` | `nupp-macos-arm64.tar.gz` |
| `x86_64-pc-windows-msvc` | `nupp-windows-x86_64.tar.gz` |

Each build verifies the native fixpoint from the pinned core seed before it
packages anything. The release also publishes a core seed for each host, which
a source checkout bootstraps from.

### Verification ownership

The compiler CI matrix runs the Nupp suite on Linux, macOS and Windows.
Release builders verify the packaging fixpoint on the runner whose output they
package, because a separate compiler workflow cannot be a dependency of a
tagged release. Manual release rehearsals do not hold Apple Developer ID
credentials and cannot exercise tag-only signing and notarization; the same
workflow still builds and verifies an unsigned macOS archive without them.
