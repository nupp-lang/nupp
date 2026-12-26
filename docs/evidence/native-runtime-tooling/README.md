# Native launcher tooling

The native launcher cases below ran on macOS ARM64 with the compiler selected
from `core-dev` at `049294046665f73dcb97ec212e65d720ff0f975e`. The tool tests use
the CLI command path. The test helper calls the command in process when the
host supports it.

| Tool | Integration case |
| --- | --- |
| Command reference | `clidoctest` compares the published help and replayable command examples. |
| Documentation | `doctest/documentsTheProjectSourcesRatherThanTheWholeTree` and `clitest/docJsonNamesTheGeneratedMarkdown` exercise Markdown output and its JSON receipt. |
| Reference and diagnostics | `referencetest/oneSectionIsSelectableAndFarSmallerThanItsChapter` and `explaintest/lookupIsCaseInsensitiveThroughTheCommand`. |
| Formatter and lint rules | `fmtclitest/writesTheProjectAndSaysWhatItChanged` and `clitest/lintsUsesDefaultsOutsideAConfiguredProject`. |
| Completions | `clidoctest` replays `nupp completions bash`. `clitest/completionsAskTheProgramWhereTheCursorIs` checks Bash, Zsh, and Fish output. |
| Syntax and bytecode | `buildtest/astCommandDumpsJsonSyntaxTreesCompactOrPretty` and `clitest/bcListsTheInstructionsBesideTheSourceLines`. |
| Duplicate scan and ownership audit | `duplicateclitest/projectAuditUsesIncludeRootsAndProducesNavigableJSON` and `clitest/ownershipAuditEnumeratesForeignContractsAndUnsafeSites`. |
| LSP | `lspclitest/inspectDefinitionReferencesAndSymbols`. |
| Migration and C interop | `clitest/migrateChecksThenAtomicallyRenamesAnnotatedLua`, `importctest/importEmitsTypedDeclarations`, and `clitest/exportCEmitsTheCanonicalTypedHeader`. |

The checked-in project manifests declare no LuaRocks dependencies. The native
launcher uses the pinned LuaRocks 3.13.0 with the vendored `tinyrock` and
`providerrock` fixtures. The bundle test checks the installed module in a fresh
project tree and runs the resulting program with empty Lua search paths. The
generator test exercises a second installed rock and checks the failure output
from its entry point. [Toolchain pin](../../../scripts/toolchain.pins),
[bundle test](../../../tests/tools/packaging/bundle/delivery/bundletest.nupp),
[generator test](../../../tests/compiler/project/contracts/generators/projectgeneratortest.nupp).

```sh
./scripts/luarocks --version
env -u NUPP_LUAROCKS ./bin/nupp test --fresh \
  --case=clitest/docJsonNamesTheGeneratedMarkdown \
  --case=bundletest/aBundleCarriesTheRockModulesItWasToldTo \
  --case=projectgeneratortest/aFailingGeneratorReportsWhatItPrinted
```

## Python in the native workflows

| Invocation | Live driver or assertion |
| --- | --- |
| Compiler workflow toolchain checks | `test-restore-pr-compiler.py` covers the compiler artifact handoff. |
| [Prepare compiler action](../../../.github/actions/prepare/action.yml) | `restore-pr-compiler.py` validates and restores the build before a native test can run. |
| [GPU harness](../../../.github/scripts/test-gpu-conformance.sh) and its [Windows entry point](../../../.github/scripts/test-gpu-conformance-windows.sh) | `test-wgpu-conformance.py` checks runner outputs and failure behavior. |
| [Compiler relay](https://github.com/nupp-lang/nupp/blob/e4e92ed8d466d9f42e460b5b83b9cf519891bd4e/.github/scripts/relay-mini-compiler.sh) | Inline Python validates the two expected files before forwarding the archive. |

The [queue cleanup workflow](https://github.com/nupp-lang/nupp/blob/e4e92ed8d466d9f42e460b5b83b9cf519891bd4e/.github/workflows/ci-supersede.yml) now
uses Bash and jq to verify obsolete merge-queue candidates. The compiler's
[required-run receipt driver](../../../.github/scripts/record-required-run.sh)
and [job aggregate](../../../.github/scripts/require-selected-jobs.sh) also use
Bash and jq. The `cichangeclassifiertest` cases replay API and workflow inputs
to check cleanup requests, timing receipts, and the required job verdict.
The same Nupp suite checks the merge-group trigger used by the LuaJIT
[lens gate preflight](../../../.github/scripts/test-lens-gate.lua) and replays
the Bash [ancestor cache key](../../../.github/scripts/test-trunk-compiler-keys.sh)
and [queue artifact](https://github.com/nupp-lang/nupp/blob/e4e92ed8d466d9f42e460b5b83b9cf519891bd4e/.github/scripts/test-restore-queue-artifact.sh) fixtures.
The [suite timing driver](../../../.github/scripts/merge-suite-timings.sh)
uses Bash and jq, carries both Windows x64 and Windows ARM64 history, and
reports slow jobs and cases.
The [build trace report](../../../.github/scripts/summarize-build-trace.sh)
uses the same tools to keep timings and cache outcomes in its public output.
The [compiler workflow](../../../.github/workflows/compiler.yml) generates the
32-byte cache key with the Node runtime already present in its build jobs.
[Node.js `crypto.randomBytes`](https://nodejs.org/api/crypto.html#cryptorandombytessize-callback).

The compiler workflow, prepare action, and Windows GPU entry point are under
active change in [the Windows ARM64 CI PR](https://github.com/nupp-lang/nupp/pull/928).
The Python task remains open until the other workflow calls and their
assertions move together.
