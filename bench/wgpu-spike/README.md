# WGPU native-runtime benchmarks

The repository's real WebGPU conformance run exercises the current WGSL map
emitter. The spike's historical measurements and CPU reference sources are
kept here. See [the pinned compute provider](prebuilt-compute.md) for adapter
setup and conformance receipts.

```sh
python3 .github/scripts/test-wgpu-conformance.py
```

## Spike workloads

The `typed` build target uses `aot = "off"` to retain the checked CPU bodies.
The shell launchers and Lua drivers record how the retired Rust-backed
SPIR-V path exercised GEMM, strided layouts, phased workgroups, reductions,
compaction, quantized storage, and a resident transformer chain. Its historical
API smoke case is under `tests/`.

The historical Mojo/MAX control is `run-mojo-mandelbrot.sh`. Its
`--fp-mode contract=off` gives the exact binary32 comparison.

## Historical measurements

The benchmark suite originated as the SDL GPU feasibility spike. The SDL
implementation and its AsyncIO experiment have been removed. The following
Apple Silicon results are retained only as pre-WGPU baselines; they do not
describe the current provider or its dependencies.

The transfer-inclusive crossover for a generated arithmetic kernel was:

| kernel | values | CPU | historical GPU | GPU / CPU |
| --- | ---: | ---: | ---: | ---: |
| one multiply and add | 4,194,304 | 0.387 ms | 0.702 ms | 1.81x slower |
| 64 multiply-add steps | 262,144 | 0.528 ms | 0.309 ms | 1.71x faster |
| 64 multiply-add steps | 1,048,576 | 2.126 ms | 0.201 ms | 10.58x faster |
| 64 multiply-add steps | 4,194,304 | 8.593 ms | 1.042 ms | 8.25x faster |

The timings included upload, submission, a synchronous fence wait, and
download. The lesson remains architectural: cache the device and compiled
kernel, keep intermediate buffers resident, and make transfers explicit.

A matched Mandelbrot run produced checksum `46372998`, agreed element-exactly
with the scalar body, and measured 235,366 ns/frame for the generated GPU path
versus 3,827,413 ns/frame for f32x8 SIMD. These numbers must be refreshed before
using them as current WGPU performance claims.

Likewise, earlier 512-cubed GEMM measurements were 0.467 ms tiled versus 0.809
ms naive, and the fixed-tree reduction produced exactly `4317.14941`. They
remain regression shapes, not portable speed promises.

### Counted-loop conformance

The WebGPU conformance suite compiles `typed/counted.nupp` and compares
each GPU result with the same checked CPU body. It covers implicit `+1`
loops with signed-int32 bounds, including empty ranges, both int32
endpoints, one-time bound evaluation, assignments to the visible induction
variable, and nested `break` and `continue`. The emitter reports unsupported
loop forms at their source positions.

The [counted-loop conformance evidence](results/counted-loops/README.md)
records the original experiments and a continuation translation regression.
