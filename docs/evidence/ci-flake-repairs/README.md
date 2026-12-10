# Repairs for the nondeterministic failures

`ci-trunk-reliability` classified three nondeterministic failures in the 364
`compiler.yml` runs from 2026-12-07 06:26 to 2026-12-10 18:39 UTC
(`docs/evidence/ci-trunk-reliability/README.md`). Each now has a fix with a
deterministic regression test for its cause, or an issue that says why it
cannot be fixed yet.

| Failure | Runs | Cause | Fix | Regression test |
| --- | ---: | --- | --- | --- |
| Windows `bootstraptest / aPackagedCoreSeedInstallsColdAndRuns`: `cp: cannot create regular file` | 6 | The seed install copied its staged directory to a probe after making `runtime.exe` beside `runtime`. MSYS takes `runtime` to name `runtime.exe`, and GNU cp walks a directory in inode order, so the copy failed only when `runtime.exe` came first. | #708 copies the probe before either directory has `runtime.exe`. | `bootstraptest / theSeedProbeIsCopiedBeforeRuntimeExeExists` checks that order in `core_seed_install` on every host. It fails on the script from before #708 and passes on the current one. |
| `runnertest / reportsWhereTheTimeWent`: expected `"slow"` | 3 | The case asserted that a half-second spin was the slowest case. On a loaded host one of 16 captured cases can take longer. | #712 checks the slowest case against the run's own case times. | The case itself. Its answer is computed from the case times it reads, so the host's load no longer decides it. |
| macOS `httpnativetest / shortReaderChunksUseTheWholeByteBoundedUploadWindow`: `HTTP request timed out` | 1 | Unconfirmed. The likely cause is that 20,000 one-byte reader calls ran past the client's 10-second deadline on a loaded three-core runner. | Not fixed. [#737](https://github.com/nupp-lang/nupp/issues/737) says why: it failed once, on hosted macOS, and its log has no upload timing. | None yet. #737 asks for the timing first. |

The runner shutdowns, the `www.nasm.us` connection failures and the macOS
deadline hits are interruptions, not nondeterministic failures. Their fixes
are in the trunk reliability README: #393 and #706 for the shutdowns, the
NASM archive cache from #313 for the connections, and the macOS leg deadlines
in `ci-job-deadlines`.
