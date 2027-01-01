---
order: 710
title: Native runtime and support
---

# Native runtime and support

The compiler lowers checked source to instructions for the Nupp virtual
machine. The runtime executes those instructions, manages memory and
schedules tasks. A [binary target](../learn/projects/build.md) packages
the runtime with the program.

## Facility selection

Use standard library APIs directly. For example, a program using
`io.http` does not need to declare the runtime's HTTP libraries in
`package.nupp`. Declare your own native dependencies in the
[build manifest](../learn/projects/build.md#c-dependencies).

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
