# Nupp ownership prototypes

The final replay measures the compiler and language server at `7d99360cd`.
The archive includes inference passes, generated runtime inputs, benchmarks,
checks, site manifests and raw logs.

```sh
cd research/ownership
shasum -a 256 -c SHA256SUMS
unzip nupp-exclusive-ownership.zip
cd exclusive
X="$PWD" python3 stats.py --verify
python3 render.py
```

For the full replay on Apple silicon, see `exclusive/README.md` in the
archive. It requires the original core compiler image. Extract each earlier
study into a separate directory. Some inputs contain the paths recorded by
the benchmark. The patches preserve the separate instrumentation worktrees
against the pinned revision.

## Results

For the cold check and warm workloads, see [measurements](measurements.csv),
[paired differences](pairs.csv), [reader retention](retention.csv) and
[verification](verification.txt). The combined build is `joined`. Its changes
include immutable capture copies as well as exclusive ownership proofs.
`sole` isolates the exclusive capture proof.

## Replays in order

1. [Allocation and lifetime measurements](Nupp-measurements.zip)
2. [Region and caller storage](Nupp-region-experiments.zip)
3. [Runtime without tracing](Nupp-nontracing-prototype.zip)
4. [Static lifetimes](nupp-static-lifetimes.zip)
5. [Struct value semantics](nupp-value-semantics.zip)
6. [Object graphs](nupp-graph-ownership.zip)
7. [Compiled ownership and destruction](nupp-compiled-ownership.zip)
8. [Exclusive ownership and frame placement](nupp-exclusive-ownership.zip)

These are research builds. The last one still walks roots, builds a graph,
finds strongly connected components and reconciles references at runtime.
The product design must remove that dependency.
