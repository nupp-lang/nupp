# Typed JSON codec benchmarks

`codec.bench.nupp` times `serde.json` encode and decode on shapes taken from
smithy-java's serde-benchmark model: a three-field record, the restJson1
WideTypes response, and a page of a hundred small records.

```
nupp bench --file bench/json/codec.bench.nupp [--against OTHER_NUPP]
```

## Recorded numbers

Native core on an Apple silicon laptop, one fork per case, on a loaded
machine. They show the size of a change, not a precise rate.

| Case                   | Before (ns/op) | After (ns/op) | Before (B/op) | After (B/op) |
| ---------------------- | -------------: | ------------: | ------------: | -----------: |
| json.encode.small      |         98,872 |         7,760 |        13,298 |        2,080 |
| json.decode.small      |         94,906 |         6,999 |        37,776 |          496 |
| json.encode.wide       |        538,497 |        48,231 |        97,583 |       14,264 |
| json.decode.wide       |        621,935 |        49,396 |       271,394 |        2,144 |
| json.encode.page100    |      3,909,682 |       782,543 |     1,005,246 |      199,692 |
| json.decode.page100    |     15,172,875 |       636,014 |     4,324,379 |       51,235 |
| json.encodevalue.plain |         36,777 |        19,288 |        14,733 |        2,253 |
| json.decodevalue.plain |         34,277 |        15,054 |         7,008 |        2,896 |

"Before" is main at 16f7dc3e6. "After" writes a typed value straight to
bytes with one protected call around the whole value, with member keys quoted
once when the codec is built, and decodes from a recipe compiled once per
binding. Both fall back to the checked writer and reader, which report the
error, whenever the input is not the plain case.

For scale, smithy-java's JMH run of the same WideTypes shape through its whole
restJson1 path (JDK 25, one fork) gave about 114,000 deserializations and
147,000 serializations a second for the small size, or 9 and 7 microseconds.

## What the interpreter charges

Measured with `debug.bench` on the same build. These set the floor for any
guest-code codec and are what the compiler and runtime can still remove.

| Operation                                   | ns/op | B/op |
| ------------------------------------------- | ----: | ---: |
| Loop turn                                   |    13 |    0 |
| Table get                                   |    18 |    0 |
| `string.byte(text, 3)` through a local      |    32 |    0 |
| Plain call                                  |    46 |    0 |
| `string.sub`, plain `string.find`           |    51 |      |
| `pcall`                                     |    52 |      |
| `type()`                                    |    85 |      |
| Record method call                          |    90 |      |
| `math.type`                                 |   101 |      |
| Interface method call                       |   118 |      |
| Concatenating four parts                    |   253 |      |
| `text:byte(3)` method form                  |   310 |  192 |
| `tostring(integer)`                         |   314 |      |
| New three-field record                      |   364 |  160 |
| `string.find` with a character class        |   457 |      |
| `{1, 2, 3}`                                 |   540 |  144 |

The string method form costs ten times the direct call and allocates, so the
codec's scanners call `string.byte`, `string.sub` and `string.find` through
locals.
