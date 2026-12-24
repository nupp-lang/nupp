# JSON codec benchmarks

The benchmark exercises `serde.json` with a three-field record, the WideTypes
response from smithy-java's restJson1 benchmark, a page of 100 records, and a
plain table. It checks representative encoded bytes and decoded fields before
timing the codec.

The typed encoder prepares member keys once per binding and writes JSON bytes
directly. The decoder builds a recipe for each binding. Both paths can fall
back to the checked codec for unsupported values or inputs.

## Reproduce the comparison

Use separate checkouts for the two library versions. Copy
`bench/json/codec.bench.nupp` into the same location on the baseline, then
run this command from each checkout so each uses its own standard library.

```sh
./bin/nupp bench --file bench/json/codec.bench.nupp --forks 1
```

## Measurements

The baseline is `main` at `eb63db2ec`. The second run uses the direct encoder
and recipe decoder. Both used the native core on an Apple M5 Pro with other work
running. Times are medians of seven rounds in one process per case.
These samples give a rough comparison. A single fork cannot establish
a confidence interval. The harness flagged scattered samples for
`json.decode.small` and `json.encode.wide` with the new codec, so neither
median gives a reliable rate.

| Case | Baseline (ns/op) | JSON change (ns/op) | Baseline (B/op) | JSON change (B/op) |
| --- | ---: | ---: | ---: | ---: |
| `json.encode.small` | 27,169 | 5,225 | 13,184 | 2,080 |
| `json.decode.small` | 74,356 | 8,731 | 37,776 | 496 |
| `json.encode.wide` | 250,094 | 43,197 | 97,241 | 14,264 |
| `json.decode.wide` | 431,671 | 31,175 | 271,507 | 2,144 |
| `json.encode.page100` | 1,864,589 | 801,863 | 993,811 | 199,692 |
| `json.decode.page100` | 6,687,740 | 512,887 | 4,324,379 | 51,235 |
| `json.encodevalue.plain` | 21,532 | 10,752 | 14,733 | 2,253 |
| `json.decodevalue.plain` | 15,786 | 13,533 | 7,008 | 7,008 |
