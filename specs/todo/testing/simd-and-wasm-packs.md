---
category: Testing
---

# SIMD and Wasm conformance packs

## Design

Prove explicit SIMD and Wasm on the core with small, independent packs
instead of a Cartesian corpus.

### What the packs wait on

On the core, explicit SIMD runs only through the scalar lane runtime
(`src/nupp/compiler/vm/scalarlanes.nupp`), and nothing emits Wasm. So the
packs wait on two routes that don't exist yet:

- **The SIMD packs wait on the owned backend's
  [E6 SIMD stage](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#e6-simd),**
  which selects NEON and SSE/AVX for the vector family. It is their native
  route, and tasks of the
  [vectorization](../compiler/vectorization.md#tasks)
  build it: `graph-vectorize` brings the first vector operations to the
  graph stage and their NEON selection, `vector-x86-64` their SSE2
  selection, the offline optimizer's `opt-slp` float lanes and vector stores,
  `vector-loop-shapes` narrower integer lanes, and `simd-native-route` compiles explicit `nupp.simd` values to those
  operations. No other emitter compiles explicit SIMD.
- **The Wasm packs wait on a graph-to-Wasm backend, not yet specified.** Wasm
  is unplanned for now.

The Wasm route has no task in any spec. The SIMD route ends at
`simd-native-route`, so this spec's first task waits on
[vectorization](../compiler/vectorization.md#tasks). Each phase
starts with a manual task that a person ticks once its route has landed.
Vectorization itself waits on the
[offline optimizer](../compiler/optimizing-tier.md#design), so these packs
wait on it too.

### The packs

- **Independent packs, not a Cartesian corpus.** Species inventory (every
  public element and species runs one small kernel with native-entry
  evidence), operation semantics (each operation per legal type category and
  implementation class, with authored edge values), representation boundaries
  (single vector, exact and remainder composites, preferred species, 64-lane
  masks, gather and scatter, field pairs, vector-ceiling and frame-width
  limits), the conversion matrix (every legal pair once, plus one witness per
  distinct implementation class), tail semantics (every tail on representative
  species; structural boundaries on the rest), a backend dialect pack (one
  compact unit with every distinct emitted construct, per emitting backend),
  a platform and ABI pack per required system, and algorithm differentials per
  backend or tier that can change the algorithm.
- **A type or width repeats only when it selects different lowering or
  semantics,** and the manifest names that distinction. Branch coverage may
  reveal missing representatives; it never replaces the authored inventory.
- **Native and scalar routes in one case.** Both routes get the same inputs
  and an independently authored oracle; neither route is the other's oracle.
  Each keeps its own artifact identity and actual-entry counters.
- **Wasm semantics without a browser.** A test-only Wasmtime host on a pinned
  LTS line runs the pure SIMD and scalar Wasm packs on Linux, macOS and
  Windows, with one engine kept alive per pack and each pack built once per
  distinct lowering. One small browser pack covers packaging, the worker, the
  JavaScript bridge and browser loading; its results never stand in for the
  Wasmtime inventory.
- **Missing hardware is missing evidence,** not a waived or passing
  obligation. Witnesses come only from passing named cases.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_simd_packs["simd-packs Lay out and run the SIMD packs on the core"]
    simd_packs_start["simd-packs-start Confirm the SIMD routes have landed"]
    simd_pack_manifest["simd-pack-manifest Lay out the SIMD pack manifest and suite registration"]
    simd_pack_species["simd-pack-species Run the species inventory pack"]
    simd_pack_operations["simd-pack-operations Run the operation semantics pack"]
    simd_pack_representation["simd-pack-representation Run the representation boundaries pack"]
    simd_pack_conversions["simd-pack-conversions Run the conversion matrix pack"]
    simd_pack_tails["simd-pack-tails Run the tail semantics pack"]
    simd_pack_backend_dialect["simd-pack-backend-dialect Run the backend dialect pack"]
    simd_pack_platform_abi["simd-pack-platform-abi Run the platform and ABI packs"]
    simd_pack_algorithm_differentials["simd-pack-algorithm-differentials Run the algorithm differential packs"]
  end
  subgraph phase_wasm_packs["wasm-packs Run the Wasm packs on the core"]
    wasm_packs_start["wasm-packs-start Confirm a graph-to-Wasm backend has landed"]
    wasm_semantic_packs["wasm-semantic-packs Run the Wasm semantic packs on a pinned Wasmtime host"]
    wasm_browser_pack["wasm-browser-pack Run the browser delivery pack"]
  end
  spec_vectorization[["spec vectorization"]]
  simd_packs_start --> simd_pack_manifest
  simd_pack_manifest --> simd_pack_species
  simd_pack_manifest --> simd_pack_operations
  simd_pack_manifest --> simd_pack_representation
  simd_pack_manifest --> simd_pack_conversions
  simd_pack_manifest --> simd_pack_tails
  simd_pack_manifest --> simd_pack_backend_dialect
  simd_pack_manifest --> simd_pack_platform_abi
  simd_pack_manifest --> simd_pack_algorithm_differentials
  simd_pack_species --> wasm_packs_start
  simd_pack_operations --> wasm_packs_start
  simd_pack_representation --> wasm_packs_start
  simd_pack_conversions --> wasm_packs_start
  simd_pack_tails --> wasm_packs_start
  simd_pack_backend_dialect --> wasm_packs_start
  simd_pack_platform_abi --> wasm_packs_start
  simd_pack_algorithm_differentials --> wasm_packs_start
  wasm_packs_start --> wasm_semantic_packs
  wasm_semantic_packs --> wasm_browser_pack
  spec_vectorization --> simd_packs_start
```
<!-- /task-graph -->

## Tasks

- [ ] `simd-packs` Lay out and run the SIMD packs on the core (**PHASE**)
  - [ ] `simd-packs-start` Confirm the SIMD routes have landed (**MANUAL**)
    - Depends on spec: `vectorization`
    - `vector-x86-64` and `simd-native-route` are ticked in `specs/todo/compiler/vectorization.md` (or its copy under `specs/done/`) on `core-dev`, and a person confirms on the phase PR that the SIMD packs may start, as the hold on #746 asked.
  - [ ] `simd-pack-manifest` Lay out the SIMD pack manifest and suite registration
    - `tests/integration/simd/` holds one manifest file per pack, and `tests/groups.nupp` and `.github/ci-coverage.json` select every `simd*test` suite there, so each pack below adds only its own files under that directory.
  - [ ] `simd-packs-on-core` Run the SIMD obligation packs on the core (**PARALLEL**)
    - [ ] `simd-pack-species` Run the species inventory pack
      - Every public element and species runs one small kernel with native-entry evidence.
      - Every obligation has a passing named witness on the core or records missing hardware coverage.
      - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
    - [ ] `simd-pack-operations` Run the operation semantics pack
      - Each operation runs per legal type category and implementation class with authored edge values.
      - Every obligation has a passing named witness on the core or records missing hardware coverage.
      - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
    - [ ] `simd-pack-representation` Run the representation boundaries pack
      - The pack covers single vectors, exact and remainder composites, preferred species, 64-lane masks, gather and scatter, field pairs, and vector-ceiling and frame-width limits.
      - Every obligation has a passing named witness on the core or records missing hardware coverage.
      - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
    - [ ] `simd-pack-conversions` Run the conversion matrix pack
      - Every legal conversion pair runs once, plus one witness per distinct implementation class.
      - Every obligation has a passing named witness on the core or records missing hardware coverage.
      - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
    - [ ] `simd-pack-tails` Run the tail semantics pack
      - Every tail runs on representative species, and structural boundaries run on the rest.
      - Every obligation has a passing named witness on the core or records missing hardware coverage.
      - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
    - [ ] `simd-pack-backend-dialect` Run the backend dialect pack
      - One compact unit per emitting backend holds every distinct emitted construct.
      - Every obligation has a passing named witness on the core or records missing hardware coverage.
      - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
    - [ ] `simd-pack-platform-abi` Run the platform and ABI packs
      - One platform and ABI pack runs per required system.
      - Every obligation has a passing named witness on the core or records missing hardware coverage.
      - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
    - [ ] `simd-pack-algorithm-differentials` Run the algorithm differential packs
      - One algorithm differential runs per backend or tier that can change the algorithm.
      - Every obligation has a passing named witness on the core or records missing hardware coverage.
      - Native and scalar routes use the same inputs and an independent oracle. Report artifact identities and entry counters for each.
- [ ] `wasm-packs` Run the Wasm packs on the core (**PHASE**)
  - [ ] `wasm-packs-start` Confirm a graph-to-Wasm backend has landed (**MANUAL**)
    - A graph-to-Wasm backend is specified and on `core-dev`, and a person confirms on the phase PR that the Wasm packs may start, as the hold on #746 asked.
  - [ ] `wasm-pack-on-core` Run Wasmtime semantic packs and a browser delivery pack
    - [ ] `wasm-semantic-packs` Run the Wasm semantic packs on a pinned Wasmtime host
      - A test-only Wasmtime host on a pinned LTS line keeps one engine alive per pack and builds each pack once per distinct lowering.
      - Run the full SIMD and scalar Wasm semantic packs on Linux, macOS and Windows.
    - [ ] `wasm-browser-pack` Run the browser delivery pack
      - Run a browser pack that covers packaging, the worker, JavaScript transport and loading.
