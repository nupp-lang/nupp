# Native allocation workload profiles

These profiles use the [pinned native allocation baseline](baseline.md) on
arm64 macOS. They establish the timing, memory, and correctness controls for
allocation elimination.

```sh
NUPP_CHECK_JOBS=1 /usr/bin/time -lp ./bin/nupp check --json >check.json
```

## Compiler check

The first command checked a fresh archive of the baseline revision using a
new `NUPP_CACHE_DIR`. Subsequent commands used that source tree and
persistent cache. The edit changed the diagnostic text `invalid escape
sequence` to `unexpected escape sequence` in
`src/nupp/compiler/syntax/lexer.nupp`. Restoring the original text then
exercised the same incremental path again.

All commands used the pinned runtime and compiler image directly. Times are
wall seconds. RSS is the peak reported by macOS `/usr/bin/time -lp` for
the command.

| Check | Wall time | Peak RSS | Compiled | Reused |
| --- | ---: | ---: | ---: | ---: |
| Cold | 216.11 s | 2.81 GiB | 978 | 0 |
| Unchanged | 10.06 s | 344 MiB | 0 | 978 |
| Unchanged, repeated | 9.74 s | 344 MiB | 0 | 978 |
| Diagnostic text edit | 12.77 s | 381 MiB | 1 | 977 |
| Restore original text | 9.95 s | 360 MiB | 1 | 977 |

The cold timing attributed 191.4 s to check, 15.2 s to generate, 4.0 s to
scan, and 3.6 s to persist. The unchanged run still spent 3.0 s in generate,
2.0 s in check, and 1.7 s in scan. All five commands returned no errors.
