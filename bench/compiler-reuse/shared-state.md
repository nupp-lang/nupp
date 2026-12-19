# Compiler retention pilot: one-shot commands against retained state

Measured on 2026-12-13. The direct-call route answers the repeated agent loop
on Nupp's compiler project 15 to 18 times faster than one-shot commands with
warm disk caches, and saves 70 to 97 seconds a loop. That is far past the
design's latency target (twice as fast and 100 ms saved per loop), so the
upper bound warrants testing transport: the sharing pilot goes ahead.

## What was measured

- Compiler: this branch at `507465258`, which is core-dev
  [`7f75e60d2`](https://github.com/nupp-lang/nupp/tree/7f75e60d2) plus the
  first, one-level version of the interface fix below. Installed generation
  `472f491f07d8c6ad815a46e88a984a85b22b65435fef60b410b65cd5d15766a2`: runtime
  SHA-256 `1362fc27f80c06193f80cf78be8a03284d9bde747d7116bee5151ee538ba07e8`,
  compiler bundle SHA-256
  `b99ec0d0c259e8ca94a87cafb9c7fe656aea429dd39b2acfcb636e1edf2adb1f`.
- Runtime and bundle: the runtime is generated C (`scripts/core-self-build`
  builds it through `__core-c`), and the compiler bundle runs as bytecode on
  it. `guest-aot` does not exist yet.
- Host: Apple M5 Pro, 18 cores, 48 GiB, macOS 26.7.3. Every run held the
  machine's lock for heavy Nupp work, so no other build or suite ran beside it.
- Corpus: Nupp's compiler project at `7f75e60d2`, in its own worktree, and
  the Tecs application `examples/nupp/particles.nupp` at Tecs `ef7e17d8`,
  in its own worktree. Both start with warm disk caches: the harness primes
  both routes on both variants before it measures.

The loop is the design's repeated agent loop. Each cycle writes the file, checks
it, asks for the references of one exported function, and asks for the file's
bytecode artifact. `unchanged` writes the same bytes every cycle. `body` flips
one literal inside a function body every cycle:

| Workload | File | References at | Body edit |
| --- | --- | --- | --- |
| nupp | `src/nupp/tools/lsp/text.nupp` | `pathToUri`, 74:17 | `"%%%02X"` to `"%%%02x"` |
| tecs | `examples/nupp/particles.nupp` | `host.createWithPlugin`, 78:17 | `seed = 17` to `seed = 18` |

The two routes run the same compiler code:

1. **One-shot.** `nupp check --json FILE`, `nupp lsp references --json FILE
   LINE COLUMN` and `nupp lsp artifact --kind bytecode --json FILE`, each a new
   process. The `lsp` commands build a language session per invocation.
2. **Direct calls.** One `nupp run` process holds one language session
   (`nupp.tools.lsp.newSession`) for the whole session, and sends it the same
   requests the `lsp` commands send: `didChange` with the written text, then
   `textDocument/references` and `nupp/artifact`. The check is the
   diagnostics the session publishes for the change.

References and artifacts go through the same session handlers in both routes.
The check differs only in where reuse comes from: `nupp check` replays the
project's persisted module records, and the session reuses its retained query
graph. Every measured cycle gave the same diagnostics, reference count and
artifact SHA-256 in both routes (`answers` in each run's summary).

## Baseline defect isolated first

A warm `nupp check` accepted the invalid field rename that
[baseline.md](baseline.md#findings) recorded: a record's
fields were not part of the interface hash a warm check compares, so a module
that reads a field through a function's return type was replayed. The same
held a record further down, for a field of a record held by a record the
required module returns. In `src/nupp/tools/build/modules.nupp` a module's
interface hash now includes the members of every nominal of its own that the
interface reaches, at any depth, and its record lists the other modules whose
nominals it reaches. Every nominal is named with the module that declares it,
so swapping one module's record for another's of the same name changes the
interface too. A changed interface then rechecks the readers of every
module whose interface reaches it, not only of itself. Five tests in
`projectchecktest` cover a record the required module returns, one it holds
from another module, one of its own it does not export, and a returned and a
held record swapped for another module's of the same name. After the fix the
warm check reports `NUPP2004` in each, as a fresh check does.

Listing every reached nominal's members in each interface instead, whichever
module declares it, also gives the right answer, but over the 898 modules of
Nupp's compiler project it spent 34.7 s hashing against 108.1 s checking. The
version above spent 1.48 s, and the one-level version these runs measured 1.14 s.

The results below were measured with the one-level version (`507465258`). The
fix since changes only which modules a warm check rechecks after an interface
change, and neither loop edits an interface. Rerun with the fixed compiler, the
one-shot check of `text.nupp` compiled the same modules (0 unchanged, 1 after
the body edit) and took 5.2 s unchanged and 6.9-7.0 s after the edit, within
the measured spread below. A retained
session already rechecked the reader correctly when the reader was checked
again. It does not republish an open dependent's diagnostics when only the
dependency changed, which this loop does not depend on: it checks the file it
edits.

## Results

Times are milliseconds per loop. `pilot` is two session pairs on Nupp's
project, two measured cycles each after one warmup cycle, with the routes in
alternating order. `probe` is one pair over both workloads, run first to develop
the harness. Loop medians are of per-session medians, and the parentheses give
the range of the sessions: the lowest and highest of their medians. Two
sessions are too few for a confidence interval, and the one-pair probe has no
spread. The design's ten pairs of twenty cycles belong to the sharing pilot's
verdict; a one-shot loop
on Nupp's project takes over a minute, and a 15-times gap does not need them
to show it clears a two-times target.

| Run | Workload | Mode | One-shot loop | Direct loop | One-shot p95 | Direct p95 | Speedup | Saved per loop | Samples each |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| pilot | nupp | unchanged | 103144 (100077-106212) | 5879 (4970-6789) | 108563 | 6795 | 17.9x (15.6-20.1) | 97265 (95107-99423) | 4 |
| pilot | nupp | body | 74625 (73256-75994) | 4985 (4845-5125) | 76766 | 5285 | 15.0x (14.3-15.7) | 69640 (68131-71149) | 4 |
| probe | nupp | unchanged | 74643 (74643-74643) | 4955 (4955-4955) | 78249 | 5216 | 15.1x (15.1-15.1) | 69688 (69688-69688) | 2 |
| probe | nupp | body | 85935 (85935-85935) | 4893 (4893-4893) | 86009 | 5032 | 17.6x (17.6-17.6) | 81042 (81042-81042) | 2 |
| probe | tecs | unchanged | 28306 (28306-28306) | 8214 (8214-8214) | 28484 | 8444 | 3.4x (3.4-3.4) | 20092 (20092-20092) | 2 |
| probe | tecs | body | 34038 (34038-34038) | 7713 (7713-7713) | 34445 | 7714 | 4.4x (4.4-4.4) | 26325 (26325-26325) | 2 |

Step medians, measured cycles:

| Run | Workload | Mode | Route | Check | References | Artifact |
| --- | --- | --- | --- | ---: | ---: | ---: |
| pilot | nupp | unchanged | one-shot | 6587 | 81340 | 13178 |
| pilot | nupp | unchanged | direct | 50 | 75 | 5798 |
| pilot | nupp | body | one-shot | 5845 | 58558 | 9892 |
| pilot | nupp | body | direct | 40 | 68 | 4878 |
| probe | nupp | unchanged | one-shot | 3413 | 62504 | 8726 |
| probe | nupp | unchanged | direct | 46 | 71 | 4839 |
| probe | nupp | body | one-shot | 7217 | 66984 | 11734 |
| probe | nupp | body | direct | 41 | 77 | 4775 |
| probe | tecs | unchanged | one-shot | 4687 | 8156 | 15462 |
| probe | tecs | unchanged | direct | 28 | 2 | 8184 |
| probe | tecs | body | one-shot | 10098 | 7950 | 15990 |
| probe | tecs | body | direct | 28 | 2 | 7683 |

## Findings

- The one-shot loop spends most of its time rebuilding what a retained session
  keeps. A fresh session's first references request checks the project to find
  references: 59-81 s on Nupp's project. The retained session answers the
  same request in 68-77 ms. `nupp check` of one file takes 3.4-7.2 s warm, and
  the retained check 40-50 ms.
- The artifact is not cached. The bytecode of an unchanged `text.nupp` still
  takes 4.8-5.8 s in the retained session, against 8.7-13.2 s one shot. It is
  most of the direct route's loop, so keeping artifacts for an unchanged
  revision is the next saving the sharing pilot can measure.
- Startup amortizes in the first or second loop. Opening the session took
  4.6-12.9 s, and its first cycle 59-79 s. Counting both, five of the six Nupp
  sessions answered their first loop in less time than the paired one-shot
  loop median (63.5-87.2 s against 73.3-106.2 s). The probe's unchanged session
  took 12.9 + 64.1 = 77.0 s, more than its one-shot median of 74.6 s, so it
  amortized in the second loop. Every later cycle costs about 5 s.
- One-shot loops varied more than retained ones: unchanged loops took 71-78 s
  in the probe and 100-106 s in the pilot, almost all of it in the references
  request. Retained loops stayed at 4.7-6.8 s.
- Memory on Nupp's project: the retained process peaked at 1.68-2.53 GiB RSS,
  and each one-shot command at 1.08-1.13 GiB. The retained process used 71-93
  CPU seconds for a whole session (open, warmup and two cycles); one one-shot
  loop used 67-99.
- Launching `nupp version` takes 0.56-0.68 s, part of every one-shot command.
- Tecs is blocked. At Tecs `ef7e17d8`, `particles.nupp` does not
  check against this compiler: `tecs.host`, `tecs.gfx.lighting` and
  `tecs.gfx.particles` resolve as unknown, and the file reports nine
  `NUPP2004`. The three modules exist but do not parse: each still constructs
  with `new T(...)` (`src/tecs/host.nupp:211`, `src/tecs/gfx/lighting.nupp:124`,
  `src/tecs/gfx/particles.nupp:1593`), which this compiler reports as
  `NUPP1005` and `NUPP1002`, and a module that does not parse has no
  interface. Nupp constructs by calling the type (`T(...)`), so the Tecs
  corpus needs a revision whose sources do. So references find nothing and
  the artifact is unavailable in
  both routes. Its probe timings (one pair) are recorded separately and are
  not an acceptance result: one shot 28-34 s, direct 7.7-8.4 s.

## Verdict

The direct-call upper bound passes the design's latency target on Nupp's
project by a wide margin, so it warrants testing transport. The sharing pilot
measures the real transport and the full gate. These numbers are the upper
bound, not the shipping verdict.

## Reproduce

The harness runs the compiler of the Nupp checkout it sits in, and reads each
corpus root relative to that checkout. From the checkout's root, make the two
corpus worktrees beside it, with `TECS` a clone of
[Tecs](https://github.com/tecs-dev/tecs), then run the pilot:

```sh
git worktree add --detach ../scb-corpus-nupp 7f75e60d2
git -C TECS worktree add --detach "$PWD/../scb-corpus-tecs" ef7e17d8
python3 bench/compiler-reuse/shared-state/pilot.py bench/compiler-reuse/shared-state/pilot.json NEW_OUT_DIR
```

`pilot.json` names the corpus worktrees, the pairs and cycles. `probe.json` is
the one-pair run over both workloads. The raw samples are
`shared-state/runs/*/samples.jsonl`. A run also writes `summary.json` beside
them, which is not kept; `pilot.py CONFIG RUN_DIR --summarize` writes it again
from the samples:

```sh
python3 bench/compiler-reuse/shared-state/pilot.py bench/compiler-reuse/shared-state/pilot.json bench/compiler-reuse/shared-state/runs/pilot --summarize
```

## Sharing pilot workloads

The transport pilot uses Nupp's compiler project at
`049294046665f73dcb97ec212e65d720ff0f975e` and Tecs's glTF 3D application at
`479256d849231d50cc9783897b88640c9592d08d`. The glTF application exercises a
camera controller and textured scene. The compiler can check it, resolve
references and produce bytecode. The particles example at this Tecs revision
checks but still hits a layout refusal when lowering a struct with a
`number` field.

The application's loop checks `examples/nupp/gltf3d.nupp`, finds references
to `host.createWithPlugin` and requests the file's bytecode. The body edit
changes the camera's starting distance from 2.5 to 2.75. The structural
workload edits the camera controller's default movement speed and exported
`Options` type, then adds, renames and deletes a dependency and edits the
manifest by adding and removing a comment. Canonical corpus paths give
each source file one identity across the clients.

Make both corpus worktrees beside the compiler checkout. Run each numbered
pair on one quiet host to keep the two routes on the same compiler package
and hardware. `sharing.py` alternates route order by pair number. It measures
aggregate RSS on macOS and Linux, with macOS physical footprint and Linux
RSS for the per-process samples.

```sh
git worktree add --detach ../scs-corpus-nupp 049294046665f73dcb97ec212e65d720ff0f975e
git -C "$TECS" worktree add --detach "$PWD/../scs-corpus-tecs" 479256d849231d50cc9783897b88640c9592d08d
python3 bench/compiler-reuse/shared-state/sharing.py bench/compiler-reuse/shared-state/sharing.json OUT_DIR
```

To distribute runs across hosts, pass `--only WORKLOAD:SCENARIO:PAIR` with
distinct output directories and combine the resulting `samples.jsonl`
files. The record includes the workload, route and pair for each session.
Run the same command with `--summarize` to regenerate `summary.json` from
the collected samples.

### Tecs structural edit preflight

One 20-cycle session pair on an Apple M1 running macOS 15.3.2 produced
identical diagnostics for every edit. The median fell from 33.65 seconds
one shot to 3.42 seconds with the retained server. Median rename latency was
33.98 seconds one shot and 0.43 seconds with the server. Median manifest edit
latency was 23.39 seconds one shot and 31.82 seconds with the server.
The manifest change invalidates retained project state, and the server
rebuilds it before answering.

### Tecs structural edits on Linux

All ten alternating pairs on Linux ARM64 Neoverse-N2 returned identical
diagnostics. Across 200 measured edits per route, the median edit latency
across sessions fell from 64.88 seconds one shot to 6.58 seconds with the
server. The median paired speedup was 9.69×. Resampling whole sessions
gave a 95% bootstrap interval of 9.60–9.95×.

Renaming a dependency fell from 67.10 to 0.77 seconds. Adding a comment
to the manifest rose from 45.68 to 61.47 seconds. Overall edit p95 fell
from 70.60 to 63.11 seconds. [First pair](https://github.com/nupp-lang/nupp/actions/runs/50491745598)
and [remaining pairs](https://github.com/nupp-lang/nupp/actions/runs/50491851158).

### Tecs agent loop preflight

One 20-cycle pair on an Apple M5 Pro with a background VM returned the
same diagnostics, reference counts and bytecode in all four routes. The
median loop took 86.64 seconds one shot, 23.26 seconds on the retained
connection, 24.89 seconds through the thin CLI and 21.72 seconds in
process. Peak aggregate RSS rose from 0.82 GiB one shot to 5.18 GiB with
the retained connection. The server kept 5.14 GiB at quiescence.

### Tecs unchanged agent loops on Linux

All ten matched pairs returned identical diagnostics, reference counts and
bytecode. Nine pairs used Neoverse-N2 and one used Neoverse-V3. The median
cycle took 220.15 seconds one shot, 0.50 seconds on the retained connection,
3.28 seconds through the thin CLI and 0.084 seconds in process. The paired
speedup on the retained connection was 434.05×, with a 95% bootstrap interval
of 427.27–446.31×.

The retained connection recovered startup in every pair. Startup and ten
cycles took a median of 2,206.53 seconds one shot and 133.39 seconds with
the retained connection. Median peak aggregate RSS rose from 0.85 to
1.05 GiB. Peak RSS exceeded the limit in five pairs, and the server kept
a median of 1.04 GiB at quiescence, exceeding the limit in all ten pairs.
[First pair](https://github.com/nupp-lang/nupp/actions/runs/50491745598)
and [remaining pairs](https://github.com/nupp-lang/nupp/actions/runs/50491851158).

### Tecs body-edit agent loops on Linux

All ten pairs returned identical diagnostics, reference counts and bytecode.
Six pairs used Neoverse-N2 and four used Neoverse-V3. The median cycle took
226.70 seconds one shot, 61.63 seconds on the retained connection, 64.50
seconds through the thin CLI and 62.01 seconds in process. The retained
connection was 3.61× faster in paired measurements, with a 95% bootstrap
interval of 3.58–3.72×. Bytecode still took a median of 60.61 seconds on the
retained connection.

Every pair recovered the retained connection's startup cost within ten
cycles. Startup and ten cycles took a median of 2,270.88 seconds one shot
and 665.80 seconds with the retained connection. Peak aggregate RSS rose
from 0.85 to 5.87 GiB, and the server retained a median of 5.84 GiB at
quiescence. Both RSS limits were exceeded in every pair.

Seven of the original body-edit jobs reached their 150-minute limit.
The retries kept the frozen inputs, alternating order, and twenty measured
cycles. The [last retry](https://github.com/nupp-lang/nupp/actions/runs/50512607131)
completed the cohort.

### Tecs with an editor on Linux

All ten pairs returned identical agent diagnostics, reference counts and
bytecode. Six pairs used Neoverse-N2 and four used Neoverse-V3. The median
agent loop fell from 221.53 to 61.38 seconds. The paired speedup was 3.67×,
with a 95% bootstrap interval of 3.63–3.71×.

Across the measured cycles, editor diagnostic p95 rose from 382 ms to
1.10 seconds and reference p95 rose from 164 to 648 ms. Both exceeded
the editor latency limit in every pair. The shared route answered 198
of 200 cancellations, and one pair exceeded the cancellation latency
limit. Median quiescent aggregate RSS rose from 0.71 to 6.23 GiB and
exceeded the limit in all ten pairs.
[First pair](https://github.com/nupp-lang/nupp/actions/runs/50491745598)
and [remaining pairs](https://github.com/nupp-lang/nupp/actions/runs/50491851158).

### Nupp editor and agent preflight

One 20-cycle pair on a hosted macOS ARM64 runner returned identical agent
diagnostics, references and bytecode. With the editor attached, the median
agent loop fell from 130.00 seconds with separate compiler processes to
11.97 seconds with the shared compiler. Editor reference p95 rose from
0.63 to 1.48 seconds, and cancellation p95 rose from 0.17 to 9.78 seconds.
The single pair is supplemental to the Linux timing comparisons.

The raw samples are in the [macOS run's
artifact](https://github.com/nupp-lang/nupp/actions/runs/50491004864/artifacts/17312838748).

### Nupp agent loops on Linux

Each workload ran ten matched session pairs on native Linux ARM64.
All routes returned identical diagnostics, reference counts and bytecode.
The table gives the median of session medians in seconds.

| Workload | One shot | Retained connection | Thin CLI | Direct calls |
| --- | ---: | ---: | ---: | ---: |
| Body edit | 183.94 | 14.84 | 17.64 | 12.42 |
| Unchanged | 181.50 | 2.65 | 5.47 | 0.12 |

The retained connection's paired speedup was 12.32× for body edits
(95% bootstrap interval 12.04–12.71×) and 65.47× for unchanged inputs
(63.36–70.02×). On the body-edit workload, references fell from a median
152.70 seconds to 0.92 seconds. Bytecode still took 12.84 seconds on the
retained connection.

The retained connection recovered its startup cost within ten requests
in every pair with warm disk caches. On body edits, median peak aggregate
RSS rose from 1.17 to 3.14 GiB and the server kept 3.04 GiB at quiescence.
Both agent workloads exceeded the peak and quiescent limits in all ten
pairs. [First pairs](https://github.com/nupp-lang/nupp/actions/runs/50491745598)
and [remaining pairs](https://github.com/nupp-lang/nupp/actions/runs/50491851158).

### Nupp structural edits on Linux

In ten pairs of mixed structural edits, the median fell from
128.20 to 2.27 seconds while p95 rose from 143.11 to 160.39 seconds.
Renaming a dependency fell from 135.31 to 2.49 seconds. A comment change
in the manifest rose from 10.20 to 153.20 seconds, and the body edit in
this sequence rose from 12.94 to 56.02 seconds.
[First pair](https://github.com/nupp-lang/nupp/actions/runs/50491745598)
and [remaining pairs](https://github.com/nupp-lang/nupp/actions/runs/50491851158).

### Nupp with an editor on Linux

All ten Linux ARM64 Neoverse-N2 pairs returned identical agent diagnostics,
reference counts and bytecode. The median agent loop fell from 188.05 to
15.75 seconds. The median paired speedup was 11.96×, with a 95% bootstrap
interval of 11.20–12.08×.

Across the measured cycles, editor diagnostic p95 rose from 138 ms to
1.74 seconds and reference p95 rose from 394 ms to 1.98 seconds. Both
exceeded the editor latency limit in every pair. Cancellation p95 stayed
within the limit, rising from 0.90 to 1.58 ms, and all 200 measured
cancellations in the shared route returned a cancellation response.
Quiescent aggregate RSS rose from a median of 1.63 to 3.18 GiB.
[First pair](https://github.com/nupp-lang/nupp/actions/runs/50491745598)
and [remaining pairs](https://github.com/nupp-lang/nupp/actions/runs/50491851158).

### Concurrent transport

On the Linux ARM64 runner, the Nupp agent's bytecode request spent a median
13.63 seconds in the server and 3.13 ms outside it. Diagnostics spent
2.96 seconds in the server and 9.55 ms outside it. References spent
0.86 seconds in the server and 0.71 ms outside it. The analyzer pairs each
client request with its recorded server dispatch and reports the median
difference. When requests share a dispatch and the log identifies only
the first connection, the affected client still has end-to-end timing.

### Reconnect stress preflight

The Apple M1 server completed 1,000 revisions and 20 reconnects with
SIGPIPE ignored in the disposable server process. Its physical footprint
went from 1.92 GiB at revision 50 to 5.95 GiB after the final client
disconnected. The peak was 6.12 GiB.

A separate 1,000-revision run in a native Linux ARM64 container used the
same compiler package as the Linux comparisons. RSS rose from 2.76 GiB
at revision 50 to 7.89 GiB at revision 1,000, with a peak of 8.14 GiB.
Eviction and collection left 7.53 GiB RSS. Eviction took 5.27 seconds
and the first check after reconnect returned the same diagnostics in
3.05 seconds. The server missed the bounded-retention gate.

The [raw Linux stress samples](shared-state/runs/sharing-stress/samples.jsonl)
come from the native generated-C package at the Nupp corpus revision above.
Its runtime and compiler bundle SHA-256 digests were
`1b05a48380b929c1df920c6ca2932586e3ac477739ac1dc9245c0daa0467e1f4`
and `e4fe3648eda1df3b2bb66e144a20e53c8913be7c79c06e0c17008ad781fe6695`.

### First diagnostics after start and restart

An Apple M5 Pro run measured one observation per project, with separate
empty disk caches for the one-shot check and the first server start.
Restarting the server retained only its disk caches. Each diagnostic
response had the same diagnostic codes as its one-shot check.

| Project | One-shot check | First server check | First check after restart |
| --- | ---: | ---: | ---: |
| Nupp | 16.27 s | 14.39 s | 15.61 s |
| Tecs | 33.74 s | 27.38 s | 22.39 s |

The server totals include startup and connection. The paired Linux
samples determine the pilot's throughput and editor-latency results.

### Production gate failures

**Stop.** The measured implementation failed the retention and editor
latency requirements. All ten editor pairs for each project exceeded the
permitted regressions for diagnostic and reference latency. Quiescent
aggregate RSS exceeded the limit in every repeated agent and editor pair
for both projects. Eviction and collection left 7.53 GiB resident after
1,000 revisions. The watch-and-reload comparison remains conditional on
both routes having equivalent VM reload.

The complete Linux record covers 80 matched pairs and one transport run
with 241 completed route sessions and zero answer mismatches.
[Raw samples](shared-state/runs/sharing-linux/samples.jsonl.gz) ·
[Per-pair provenance](shared-state/runs/sharing-linux/pair-provenance.tsv)

To reproduce the summary from the retained samples, decompress them into
a clean output directory named `OUT_DIR` and run the analyzer.

```sh
gzip -dc bench/compiler-reuse/shared-state/runs/sharing-linux/samples.jsonl.gz > OUT_DIR/samples.jsonl
python3 bench/compiler-reuse/shared-state/sharing.py bench/compiler-reuse/shared-state/sharing.json OUT_DIR --summarize
```
