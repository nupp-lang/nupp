# Job deadlines from healthy runs

Each job's `timeout-minutes` ends a hang. It must sit above every healthy run.
A job's deadline is twice its healthy p99. It is also at least five minutes past
its longest healthy run. It is then rounded up to the next five minutes. That is
the margin for every job below.

A healthy run is a job that concluded `success`. Times are job start to job
completion, so runner wait is left out. For `compiler.yml` the runs are the
364 runs from 2026-12-07 06:26 to 2026-12-10 18:39 UTC in
[`../ci-run-history/runs.tsv`](../ci-run-history/runs.tsv). A matrix leg is
counted only for the shard count it has now, such as `shell N/4`. For every
other workflow the runs are its 40 newest successful runs, or all of them when
it has fewer, listed in [`runs.tsv`](runs.tsv).

Three cases change the rule:

- **Fewer than 10 healthy runs.** For an entry with fewer than 10, the p99 is
  just its longest run. Such a deadline only rises: it keeps its earlier value
  when that is above the rule.
- **A known cold run longer than the sample's.** A workflow comment records a
  longer healthy run: the empty-cache macOS bootstrap and the emptied format
  cache. The deadline is that run plus five minutes, rounded.
- **A pull request profile.** `build-linux` keeps two deadlines, one from
  pull request runs and one from all other runs.

Minutes. "Old" shows `pull request / other` where the old deadline depended on
the profile.

| Workflow | Job | Runs | p99 | Longest | Old | New | Note |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| `compiler.yml` | classify | 360 | 2.6 | 3.4 | 4 / 10 | 10 |  |
| `compiler.yml` | build-linux (pull request) | 66 | 17.9 | 17.9 | 45 | 40 |  |
| `compiler.yml` | build-linux (other events) | 203 | 32.7 | 33.4 | 240 | 70 |  |
| `compiler.yml` | build-macos | 42 | 81.1 | 81.1 | 240 | 185 | an empty-cache bootstrap took just under 180 minutes (workflow comment); 180 + 5 |
| `compiler.yml` | build-windows | 175 | 52.8 | 54.6 | 90 | 110 |  |
| `compiler.yml` | fast-checks | 251 | 11.6 | 11.7 | 22 / 60 | 30 | an emptied format cache takes 24 minutes (workflow comment); 24 + 5, rounded |
| `compiler.yml` | fixpoint | 125 | 45.4 | 49.9 | 26 / 330 | 95 | a pull request never selects it, so the 26 applied to no run |
| `compiler.yml` | docs-site | 196 | 9.3 | 9.3 | 25 / 60 | 20 |  |
| `compiler.yml` | gpu-conformance | 209 | 2.0 | 2.4 | 25 / 30 | 10 |  |
| `compiler.yml` | gpu-conformance-windows | 142 | 2.7 | 3.3 | 240 | 10 |  |
| `compiler.yml` | proofs | 10 | 2.0 | 2.0 | 10 | 10 |  |
| `compiler.yml` | no-rust-macos | 6 | 92.3 | 92.3 | 240 | 240 | fewer than 10 runs of an entry; kept, above the rule's 185 |
| `compiler.yml` | required-ci | 291 | 1.2 | 1.8 | 3 / 10 | 10 |  |
| `compiler.yml` | integration-linux / native gates | 226 | 28.2 | 29.1 | 26 / 90 | 60 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-linux / native core | 908 | 5.2 | 5.9 | 26 / 90 | 15 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-linux / worker channels | 454 | 7.5 | 7.8 | 26 / 90 | 20 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-linux / shared | 885 | 15.9 | 25.8 | 26 / 90 | 35 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-linux / shared cases | 1589 | 12.4 | 13.9 | 26 / 90 | 25 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-linux / isolated | 654 | 11.3 | 12.2 | 26 / 90 | 25 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-linux / bundle cases | 1361 | 11.7 | 13.2 | 26 / 90 | 25 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-linux / shell | 100 | 14.6 | 14.6 | 26 / 90 | 30 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-linux / shell cases | 1362 | 16.7 | 20.1 | 26 / 90 | 35 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-windows / shell | 274 | 13.6 | 15.8 | 120 | 30 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-windows / shell cases | 895 | 32.4 | 34.4 | 120 | 65 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-windows / native gates | 127 | 24.5 | 25.9 | 120 | 50 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-windows / native preflight | 302 | 5.9 | 6.5 | 120 | 15 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-windows / runner | 254 | 6.4 | 6.5 | 120 | 15 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-windows / worker channels | 256 | 20.6 | 20.9 | 120 | 45 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-windows / shared | 630 | 15.2 | 29.1 | 120 | 35 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-windows / shared cases | 420 | 15.8 | 19.0 | 120 | 35 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-windows / isolated | 350 | 12.8 | 14.2 | 120 | 30 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-windows / bundle cases | 1022 | 24.1 | 51.6 | 120 | 60 | leg `timeout` in `compose-integration-matrix.nupp` |
| `compiler.yml` | integration-macos / native gates | 2 | 10.8 | 10.8 | 150 | 150 | fewer than 10 runs of an entry; kept, above the rule's 25 |
| `compiler.yml` | integration-macos / native core | 2 | 6.6 | 6.6 | 150 | 150 | fewer than 10 runs of an entry; kept, above the rule's 15 |
| `compiler.yml` | integration-macos / core guests | 6 | 145.9 | 145.9 | 330 | 330 | fewer than 10 runs of an entry; kept, above the rule's 295 |
| `compiler.yml` | integration-macos / core compiler | 8 | 119.0 | 119.0 | 330 | 330 | fewer than 10 runs of an entry; kept, above the rule's 240 |
| `compiler.yml` | integration-macos / worker channels | 2 | 11.4 | 11.4 | 150 | 150 | fewer than 10 runs of an entry; kept, above the rule's 25 |
| `compiler.yml` | integration-macos / shared | 2 | 72.2 | 72.2 | 150 | 150 | fewer than 10 runs of an entry; kept, above the rule's 145 |
| `compiler.yml` | integration-macos / isolated | 2 | 135.4 | 135.4 | 150 | 275 | fewer than 10 runs; raised to the rule |
| `compiler.yml` | integration-macos / shell | 3 | 147.9 | 147.9 | 150 | 300 | fewer than 10 runs; raised to the rule |
| `request-mini-compiler.yml` | request | 37 | 25.2 | 25.2 | 45 | 55 | the workflow `mini-linux` and `mini-macos` call |
| `c-libraries.yml` | conformance | 134 | 17.5 | 17.5 | 35 | 40 | slowest entry, Windows x64 |
| `c-libraries.yml` | libffi | 94 | 1.5 | 1.5 | 15 | 15 | fewer than 10 runs of an entry; kept, above the rule's 10 |
| `c-libraries.yml` | windows-arm64 | 40 | 19.4 | 19.4 | 60 | 40 |  |
| `cache-cleanup.yml` | cleanup | 40 | 0.2 | 0.2 | 15 | 10 |  |
| `ci-supersede.yml` | supersede | 40 | 0.8 | 0.8 | 5 | 10 |  |
| `compile-cache-verify.yml` | verify | 1 | 4.2 | 4.2 | 240 | 240 | fewer than 10 runs of an entry; kept, above the rule's 10 |
| `lens-gate.yml` | gate | 40 | 0.1 | 0.1 | 5 | 10 |  |
| `measurements.yml` | reification / Linux x64 | 36 | 47.1 | 47.1 | 240 | 95 | matrix `timeout` |
| `measurements.yml` | reification / Windows x64 | 36 | 65.4 | 65.4 | 240 | 135 | matrix `timeout` |
| `measurements.yml` | reification / macOS arm64 | 6 | 47.3 | 47.3 | 240 | 240 | fewer than 10 runs of an entry; kept, above the rule's 95 |
| `mini-compiler.yml` | relay | 40 | 24.9 | 24.9 | 42 | 50 |  |
| `numeric-bootstrap-seed.yml` | seed | 3 | 73.8 | 73.8 | 330 | 330 | fewer than 10 runs of an entry; kept, above the rule's 150 |
| `pages.yml` | build | 40 | 19.7 | 19.7 | 240 | 40 |  |
| `pages.yml` | deploy | 40 | 0.4 | 0.4 | 10 | 10 |  |
| `refresh-native-bootstrap-seed.yml` | package | 12 | 0.7 | 0.7 | 20 | 20 | fewer than 10 runs of an entry; kept, above the rule's 10 |
| `release.yml` | build | 114 | 56.9 | 56.9 | 240 | 115 | slowest entry, Windows x86-64 |
| `release.yml` | release | 12 | 1.2 | 1.2 | none (360) | 10 |  |
| `sanitizers.yml` | sanitize | 2 | 3.2 | 3.2 | 60 | 60 | fewer than 10 runs of an entry; kept, above the rule's 10 |
| `windows-arm64.yml` | compiler | 3 | 26.3 | 26.3 | 120 | 120 | fewer than 10 runs of an entry; kept, above the rule's 55 |
| `windows-arm64.yml` | guests | 2 | 42.0 | 42.0 | 120 | 120 | fewer than 10 runs of an entry; kept, above the rule's 85 |
| `windows-arm64.yml` | windows | 3 | 24.5 | 24.5 | 240 | 240 | fewer than 10 runs of an entry; kept, above the rule's 50 |

Three jobs carry no `timeout-minutes`. GitHub refuses that key on a job that
calls a reusable workflow. `mini-linux` and `mini-macos` call
`request-mini-compiler.yml`, whose `request` job has its own deadline above.
`minimal.yml`'s `close-issue` calls a workflow outside this repository.

The macOS legs gain the most. The `shell` legs ran 148 minutes against a 150
deadline, and one stopped there in the nightly run of 2026-12-07 20:27. The
Windows legs and `pages`' build lose the most. A hung leg used to hold a
runner for two hours. It now holds one for at most 30 to 65 minutes.
