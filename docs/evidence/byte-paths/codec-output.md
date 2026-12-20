# Gzip output into reusable spans and buffer leases

```sh
python3 bench/byte-paths/run.py build/byte-paths/codec-output.tsv --codec-output
```

The benchmark decodes the same gzip fixture through the same span-stepping
provider. One route holds a checked destination span for the transfer and
reuses it on each step. The other route passes a fresh reservation to
`readinto`, commits the arrived bytes, and resets the same destination buffer.
Each process verifies the decoded bytes and EOF before timing. Each row is
the median of three interleaved independent Mac ARM64 processes with four
transfers per process. Heap growth covers one additional transfer with the
collector paused.

| Decoded size | Chunk | Reused span ms | Per-read lease ms | Reused span KiB | Per-read lease KiB |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 16 KiB | 2 KiB | 0.068 | 0.126 | 20.32 | 29.32 |
| 256 KiB | 16 KiB | 0.161 | 0.272 | 35.45 | 53.07 |

Keep the reusable workspace in codec transfers. Applications that need bytes
published in their own buffer can use `readinto` with a reservation. Both forms
use the same decoder, including output limits and trailer checks.
