# Digest input copies

```sh
python3 bench/byte-paths/run.py build/byte-paths/digest-input.tsv --digest-input --rounds 1
```

The public SHA-256 context receives the same input as a string and as a
borrowed byte span. Every process checks the digest against Python's
`hashlib.sha256` before recording its result. The median allocation growth
below is for a fresh context on macOS ARM64 with collection paused.

| Input | Route | Before, KiB | After, KiB |
| ---: | --- | ---: | ---: |
| 16 KiB | String | 814.06 | 796.49 |
| 16 KiB | Borrowed span | 813.87 | 813.87 |
| 256 KiB | String | 12,594.23 | 12,316.45 |
| 256 KiB | Borrowed span | 12,594.04 | 12,594.04 |

The string route passes the existing string to the built-in provider instead
of converting it to a span and reconstructing a string for every 4 KiB chunk.
The span route retains its bounded scratch copy. A provider that implements
span updates alone receives the same borrowed view as before.

Three alternating string-only pairs at 256 KiB had median wall times of
1,078 ms before and 1,051 ms after on this machine. The paired runs showed the
same 277.78 KiB reduction in allocation growth at that size. This measurement
covers one portable digest workload.
