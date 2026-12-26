# What resume and cache consumers read of a graph

The evaluator is the only writer of the semantic graph. Its other readers
either resume a function, or keep something made from a graph and use it in a
later request. This page lists where those readers disagreed, how each
difference is resolved, and the test that holds it. The GPU consumer is
[`gpu-map-kernels`](../../../specs/done/compiler/gpu-kernels.md#tasks)' own.

Three things have to agree between readers:

- **Logical identity:** which function, call, module and source place a fact is
  about, without a number one build happened to give it.
- **Roots:** the slots and the pc a parked frame resumes with.
- **Versioned images:** what format, profile and target the kept bytes are for.

## Differences resolved

| Consumer | Difference | Resolution | Test |
| --- | --- | --- | --- |
| Handler and unit graphs (`pe/handlers`, `pe/units`), which the graph stage resumes from and a tier-up kit keeps | A guest graph dropped the evaluator's inlined frames, safepoints and region annotations. A native graph kept them, and the graph stage then renumbered the values they name, so they described other values. | `builder.settle` drops them from every graph that leaves the evaluator. A frame parked in compiled code is its value window and its pc, and needs no other record. | `pehandlertest.derivedGraphsKeepNoneOfTheEvaluatorsRecords` |
| Kept module pieces (`vm/piececontracts`) | A kept piece was held to its owners, captures, signatures and effects, but not to its call records or its line table. The runtime refuses a program with a bad call record, so such a piece failed when its program loaded instead of being built again. A short line table was dropped without a word. | The check holds each call record to a call instruction, to resuming at the next one, and to a window inside the frame, as `nupp.runtime.core.guestcatalog` does. Lines are one for each instruction, or none. | `corepiecetest.keptPiecesRevalidateWhereTheirCallsResume` |
| Specialization cache (`pe/cache`) | The key named the profile but not the limits that replace its budgets, nor the path residual calls declare. A request could get a graph built under other limits, or one whose calls name another file. | Everything an evaluation is told is part of the key: limits by content, anything else as a known argument is. | `pepolicytest.cacheKeysHoldWhatAnEvaluationIsTold` |
| Specialization cache | A body's identity skipped the checked types of its expressions, which the rules read: one literal is a signed or an unsigned word by its type. It also left out how parameters are passed, where a function is, the functions it makes, and the module state and records it names. A request could get the graph of a body that differs only there. | The identity holds each expression's type as the rules read it, and those facts. A body that names module state or a record depends on the whole module. Units read checked nodes, so their evaluations are never kept. | `pepolicytest.cacheKeysHoldTheTypesOfExpressions`, `pepolicytest.cacheKeysHoldTheRecordsABodyNames`, `pepolicytest.cacheKeysHoldTheFunctionsABodyMakes`, `pepolicytest.cacheKeysHoldWhereAFunctionIs` |
| Specialization cache | The cache and its callers shared one graph, which passes change in place. A later request got the changed graph. | The cache copies the graph it stores and each graph it answers. | `pepolicytest.aRetainedGraphIsTheCachesOwn` |
| Persistent graph (`vm/coregraphcodec`) | The wire holds one schema profile, but the writer took a program of any. A profile 8 program came back as profile 2, and a function returning no results came back returning nil. | The writer refuses a program of another profile, and any chunk name, which the wire has no field for. | `coregraphcodectest.onlyTheWiresOwnProfileIsEncoded`, `coregraphcodectest.aChunkNameTheWireHasNoFieldForIsRefused` |
| Kept module chunks (`vm/corechunk`) | Derivation reads the target runtime's dispatch (`vm/coretarget`) to choose frame array instructions. The stamp on a chunk did not name that target, so a chunk derived for another runtime could be answered. | The stamp includes the target: the content of the runtime's facts, whether a variable names them or they are beside the installed runtime. | `modulecachetest.aChunkAnswersOnlyForTheRuntimeItWasDerivedFor` |
| Kept program selections (`core/selectioncache`) | The same target was missing from the key. | The key includes it, as a chunk's stamp does. | `sharedcachetest.test_a_selection_answers_only_for_the_runtime_it_was_derived_for` |
| Piece store (`core/piecestore`) | Keys named the target only where a variable named its facts, and one word for every installed runtime. They also held the first target a process saw, while the derivation reads it each time. | Both ask `vm/coretarget`, each time. | `sharedcachetest.test_kept_pieces_follow_the_runtime_they_are_derived_for` |
| Piece store and kept catalogs (`core/piecestore`, `core/keptcatalog`) | A foreign function's piece names its library: by a path on the machine that built it, or as `@lib/FILE` once the program is packaged. No key named what the libraries resolve to, so a packaged program took an unpackaged build's pieces, named the build machine's path and staged no library. | Both keys hold what the project's native libraries resolve to, and for one built on first use its pins, where it is built and whether it is packaged. | `builtinpackagetest.aPackageTakesNoPieceOfAnUnpackagedBuild` |
| Kept module chunks, kept program selections | Neither is packaged, but each names its libraries by path. A chunk or a selection could be answered after a variable or a pin named another library. | A chunk is kept beside what the libraries resolved to. A selection's key holds the pins and the variables. | `modulecachetest.aChunkMissesOnceALibraryResolvesElsewhere`, `sharedcachetest.test_a_selection_answers_only_for_the_libraries_it_was_made_with` |

## Consumers that already agree

| Consumer | What holds it |
| --- | --- |
| Executable derivation (`vm/coregraphexecutable`) | It reads one graph form whichever construct made it, now that no second lowering exists. Call records, slots and lines come from the graph. `coregraphexecutabletest` covers values live across a call, and `pesuspensiontest` covers parks. |
| Linked pieces (`vm/corelink`) | Functions are named by module and definition key, and a link checks signatures and the initializer results a piece read. `corepiecetest.linkedProgramMatchesItsWholeProgramBuild` compares the bytes with a whole build's. |
| Safepoints of a scalar evaluation (`pe/evaluate`) | `pepolicytest.shortSlicesParkWhereTheInterpreterDoes` compares each park's frames and values with interpretation's. |
| Graph stage and tier-up (`pe/graphstage`, `pe/tierup`) | An exit passes the pc over a written window. A kit asks for the window to be read again after a call that may write it. `pegraphpassestest.test_promote_reads_a_slot_again_after_a_call_that_may_write_it` and `petieruptest` cover it. |
| Compile requests (`pe/background`) | Plain data that reads back exactly, in `pebackgroundtest`. Its sender names the graphs it keeps. |
| Piece store and kept catalogs (`core/piecestore`, `core/keptcatalog`) | Entries are sealed and keyed by producer, target, program, native libraries, source and observed interfaces. `corepiecetest` covers edits and refused records. |
| Runtime kernels (`core/unitrunner`) | The key holds the compiler, the sources of the function's module and all it requires, its ABI and mode, the owner id a raise records, and the context layout. Kernels are the runtime's own machine code, which reads no runtime's dispatch, so the key names no target. `kernelidentitytest` covers the compiler part. |
| Watch manifest (`vm/corewatchmanifest`) | It is made with its chunk and compared only within the process that made both, so it names no compiler or target. Functions and captures go by definition key, and operands that number a function are rewritten to that key before hashing. A body's identity is its instructions and constants. It leaves out lines and the names a failed call reports, so an edit that changes only those publishes nothing (`hotreloadsessiontest.movedLinesAreNoChange`). Signatures, captures, record layouts and escape facts are compared apart, in `hotreloadsessiontest` and `hotreloadwatchtest`. `pechunktest.aWatchedBodysImplementationHoldsWhatItDoes` covers bodies and `aTopLevelDeclarationChangesTheWatchedChunk` the top level. |
| Project bundles and pieces (`core/projectbundlecache`, `core/projectpieces`) | A bundle's key holds the whole environment, the project's native library bindings and the runtime's facts. A piece's key holds the prepared graphs, which name each library. |

The graph image (`vm/graphimage`) is not in either table because nothing loads
it. Only tests write one. Its `gpu` block waits for `gpu-map-kernels`.
