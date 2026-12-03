---
repo: nupp
category: Compiler
---

# Derived native tier

## Design

Test whether native code derived from the core's existing opcode handlers
can run a useful subset and eventually build the compiler. Use the shared
graph and [runtime contracts](../runtime/nupp-native-runtime/nupp-runtime-contracts.md#design)
for semantics and recovery. Compare costs and compiler outputs with the
shipped generated-C build before considering adoption.

## Tasks

- [ ] `runtime-derived-tier` Demonstrate a derived native tier
  - [ ] `residual-loader` Validate residual template loading
    - Check template operands, provenance, layouts and recovery descriptors before publishing executable code.
  - [ ] `residual-graphs` Derive residual graphs from shared handlers
    - Use shared handlers and graph semantics. Compare outputs and exits with interpreter fixtures.
  - [ ] `baseline-tier` Prototype a residual baseline tier
    - Run the supported subset with frames, roots, exits and suspensions intact. Measure runtime and compilation costs.
  - [ ] `derived-aot` Verify a compiler build using derived AOT
    - Exercise a self-build with the derived tier and verify compiler outputs against the generated-C baseline on the affected hosts.
