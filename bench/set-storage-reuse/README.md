# Counted Set union storage reuse

The native compiler reuses a counted Set's backing when it proves that the left operand is fresh and that no reference can observe its previous value. Both `left = left | right` and `left |= right` use the proof. An observable alias keeps the functional union.

```sh
package=".nupp/core-cli/$(cat .nupp/core-cli/current)"
python3 bench/set-storage-reuse/measure.py "$package"
```

The benchmark uses one native guest containing the two assignment forms, their alias controls, and a control for constructing the right operands. Each case runs in fresh processes at zero steps and at its measured step count. The counters subtract setup and, for growing cases, charges from constructing the right operands. Every case checks membership and insertion order. The alias controls also check the previous Set's identity, size, and membership after each union. Result bytes agree across both assignment forms and ownership conditions.

| Workload | Unions | Replacement tables with reuse | Replacement tables with an alias | Backing bytes with reuse | Backing bytes with an alias |
| --- | ---: | ---: | ---: | ---: | ---: |
| Steady | 1,000 | 0 | 1,000 | 0 | 96,000 |
| Growth with a prebuilt right operand | 8 | 0 | 8 | 0 | 5,568 |
| Growth at every step within existing capacity | 8 | 0 | 8 | 0 | 1,216 |
| Growth that needs new backing | 256 | 0 | 256 | 24,224 | 1,620,160 |

These are cumulative allocation counters on macOS arm64. The prior compiler produced the aliased counts in both conditions. The prebuilt case adds eight keys on its first union and allocates no tables or backing in the loop. The long growing case keeps one table and only charges for the backing it needs as it grows. The benchmark records table counts and backing charges separately.
