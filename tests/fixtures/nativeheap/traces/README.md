# Reference heap traces

These gzip files contain NHT1 traces of the six programs in
[`../workloads`](../workloads). They were captured on November 26, 2026
with the retired Rust heap recorder during native-core integration.

Five traces are complete. The `loops` fixture contains the first 16
complete snapshots, including an atomic collection, and 492,029
recorded allocations. The shorter fixture keeps repetitive loop data
out of the checkout and preserves the collector's recorded decisions.

The catalog replay decompresses these fixtures and compares the core
collector's decisions with the recorded reference.
