-- Named sets of suites, so a workflow can say what coverage it wants rather
-- than repeating a list of suite names on a command line. Two steps that name
-- overlapping lists are how the same suite came to run twice in one CI job:
-- the second list was written months after the first and nothing compared them.
--
-- An entry is either a suite name or a `*` glob over suite names. A glob is
-- there so a group tracks new suites in an area instead of going quietly stale
-- when one is added; a name is there where the members have nothing in common
-- but the reason CI runs them together.
--
-- Every name and every glob is checked against the discovered suites when a
-- group is used. A group that matches nothing is an error rather than an empty
-- run, because "the step passed" and "the step ran no test" look identical in a
-- log and only one of them is a result.
local groups = {
    project = {"project*test"},
    derive = {"derive*test"},
    template = {"template*test"},
    bundle = {"bundle*test"},
    -- Reaches Windows-specific process, path and loader behaviour. Run before
    -- the broad suite on that platform so a loader failure names the last case
    -- instead of arriving twenty minutes later as unrun shards.
    ["windows-preflight"] = {"netnativetest", "runnertest", "worktreetest",},

    -- Fixtures whose inputs come from outside the repository. Kept nameable
    -- because a configured corpus used to be absent and silently skipped.
    ["external-corpus"] = {"importctest", "xmlconformancetest"},

    -- The Rust-native platform boundary: resource owners, the aggregate C ABI,
    -- and C consumers of the executable and embedding SDKs.
    [
        "native-platform"
    ] = {
        "cabitest",
        "ffitest",
        "httpnativetest",
        "nativefoundationstest",
        "netnativetest",
        "processnativetest",
        "tlstest",
    },

    -- Everything that reads or regenerates published documentation, including
    -- the diagnostic reference a `docs` anchor points at.
    [
        "docs"
    ] = {
        "clidoctest",
        "diagnosticgoldentest",
        "doctest",
        "examplestest",
        "explaintest",
        "overloaddoctest",
        "referencetest",
    },

    -- The rewrite contracts' conformance suite, which the core interpreter's lowering
    -- runs on the new interpreter
    -- (specs/todo/testing/test-suite-reset.md#conformance-suite).
    conformance = {"conformance*test"},

    ["fmt"] = {"fmt*test"},
    ["tree-format"] = {"fmttreetest"},

    -- Browser delivery: the worker seam and generated browser templates.
    [
        "browser"
    ] = {
        "portableiocontractstest",
        "templategametest",
        "templatelibtest",
        "templatemanifesttest",
        "templatepathtest",
        "templateremotetest",
        "templateresolutiontest",
        "templateresourcetest",
        "templatesandboxtest",
        "templatesubstitutiontest",
        "templatetest",
        "templatetreetest",
        "templatevariabletest",
    },

    ["gpu"] = {"gputest", "gpudevicetest", "gpusnapshottest", "gpuspirvtest"},
    -- The SDL3 device bindings and runtime module, which a live SDL3 library
    -- turns from skips into conformance.
    ["device"] = {"gamepadtest", "sdlbindingstest", "sdlgamepadtest", "sdlpumptest", "sdlruntimetest", "sdlwindowtest"},

    -- Worker-channel delivery runs in a leg of its own, one suite at a time:
    -- the suites failed when dealt across the shards (19 November). Every
    -- platform runs the leg, the VM's and the core's.
    ["awaits-core"] = {"bundlechanneltest", "bundlededicatedtest"},
    -- Dependency ABI/provisioning only; HTTP/TLS behavior stays in its own suites.
    ["c-library-pins"] = {"libcurlpintest"},

    -- Packaging and release delivery.
    [
        "packaging"
    ] = {
        "bundlebuffertest",
        "bundlechanneltest",
        "bundlededicatedtest",
        "bundleforktest",
        "bundlelifetimetest",
        "bundleprovidertest",
        "bundleschedulertest",
        "bundlescopetest",
        "bundlesignaturetest",
        "bundletest",
        "bundlethreadtest",
        "targetmanifesttest",
    },

    -- The benchmark runner's process boundary. Every case starts children and the
    -- replicated one starts twelve, so the suite costs about three minutes where the
    -- rest of the bench surface costs seconds.
    --
    -- Named so CI can run it only when the classifier reports the `measurement`
    -- surface. The unit cover for the same area -- the `keep` intrinsic, the allocation
    -- account, the statistics, the fork merge rules -- stays in `benchtest` and runs on
    -- every change, so what this gates is the cost of starting processes rather than
    -- the cover for anything a compiler change can reach.
    ["measurement"] = {"benchrunnertest"},
    ["tier-up"] = {"petieruptest"},

    -- The Nupp-authored interpreter core: the lowering, the glue and the object
    -- it links. Both build Rust; the second runs the runtime crate's tests.
    [
        "native-runtime"
    ] = {
        "nativegraphcontracttest",
        "nativerefusaltest",
        "nativefloatingcontracttest",
        "nativenumbermodeltest",
        "vmfornumtest",
        "nativeobjecthashtest",
        "nativetablestest",
        "nativerecordstest",
        "specializationcontracttest"
    },

    -- The partial evaluator under `src/nupp/compiler/pe/`. Nothing the compiler
    -- runs reaches it yet, so a change confined to it and its tests runs only
    -- this group in CI (the classifier's `pe` surface). The glob would also
    -- take the compiler's budget suite, which is not the evaluator's.
    ["partial-evaluation"] = {"pe*test", "!perfbudgettest"},
}

-- Scope is a coverage obligation, independent of execution lanes.
-- A new repository suite must choose an obligation here.
local scopes = {}
for name in (
    [[
asserttest base64test bitsettest bufferapitest compressiondifferentialtest compressionprovidertest
digestprovidertest digesttest sustest taskfailuretest taskstest
tasksfamilytest taskslifecycletest
workerstartuptest workersupporttest boundedcachetest portablefiletest
processfiletest processprovidertest processtest scalaradapterstest jsonfuseddifferentialtest
processlifecycletest processdrivingtest processteardowntest
jsonpolicytest valuebuildertest standardtabletest typefactoriestest interntest flattypestest weakmetatabletest
]]
):gmatch("%S+") do
    scopes[name] = "unit"
end
for name in (
    [[
allocatorcontracttest aotinstructionstest aotrelationstest aotsimdindicestest aottest aottexttest
aotverifytest aotvisittest allowtest apishortnamestest argumentplucktest
associatedcompletetest associatedcomposetest associatedconformancetest associatedcycletest associateddecltest
associatedgradualtest associatedlookuptest associatedmetadatatest associatedprojectiontest associatedsyntaxtest
bindingpatterntest callableconstructiontest checktest declarationwitnessestest diagnosticrecordtest discardtest editiontest
editionmigratetest
doexpressiontest channelcontracttest nosuspendlooptest nosuspendtest raisestest heapfactstest nogctest nogclibrarytest storeeffectstest
sendabletest exhausttest indexedassignmenttest inlinemethodtest memberstest
methodtest methodprotocoltest operatormethodstest orexittest automaticdestructiontest ownershipflowtest ownershipregiontest
paralleljobstest
packtest privateexporttest reifiablerecordtest snapshotpolicytest structtest unusedtest
conststrtest deriveacceptancetest derivematerializetest derivetest fieldcodecmaterializetest
materializeobservetest prefercomptimetest typeprovidertest cabitest carraytest
cdecltest layouttest targetvectorlayouttest bulkcolumntest concatbuffertest
gentest loopclosuretest loweringinvarianttest neutralpolicytest optimizetest
passpermutationtest runtimereflectiontest spanloweringtest switchplantest tableintrinsictest
tier2test zoneintrinsictest analysisquerytest bundleddeclstest unitstest unitsbarenametest interfacehashtest interfaceimagetest plaincodectest
parallelcheckprotocoltest annotationtest elseiftest lexertest
parsertest switchtest typedtest binderidentitytest intersectiontest
narrowingtest narrowtest normalizetest operatortest reflectiontest
substitutiontest typeleveltest susinstallationtest benchtest
logtest cliargtest fileviewstest nettest mathnamespacetest
quaterniontest geometrycontrolstest geometryapitest soatest standardostest spiinterfacetest serdetest
stringbuffernamespacetest reflectionnamestest storetest warntest bytecodelistingtest
docheadingstest doclinkstest overloaddoctest duplicatestest compilercheckstest
randomprogramstest fmttest fmtwidthtest packagemanifesttest moduleexportstest spinavigationtest
cichangeclassifiertest authorcheckstest
toollayeringtest testrunnertest declarationstest builderstest scalarpassestest stencilstest stitchtest firstcalltest typedruntest pointerindexingtest bytecodeformattest bytecodeverifytest
framerootstest frozenregiontest objectadmissiontest allocationsitestest fallbackreporttest placementtest typedargumentstest typedownerstest typedrecordstest provednumberstest typedsectionstest unwindtest instantiationstest flattokenstest syntaxtreetest
]]
):gmatch("%S+") do
    scopes[name] = "component"
end
for name in (
    [[
aotblockguardtest aotbudgettest aotbuildtest aotchecktest aotclitest
aotdifferentialtest aotexpressiontest aotincrementaltest aotmixedwidthtest aotnativeonlytest
aotsimdconditiontest aotsymboltest aotvectorfieldtest apiidentitytest 
effectregiontest effecttransporttest eventschecktest ownershiptest comptimetest
deriveprovidertest materializeirtest cdeftest cheadertest importctest
perfbudgettest cachestamptest declaredmoduletest incrementaltest edgestest parallelchecktest
preludecachetest projectlinktest projecttest targetprofiletest
fixedwidthtest browserhosttest browserprovidertest browserworkerstest lua51compattest
evalstest selfhosttest timerstest fleettest
selfhostnarrowingtest selfhostdeclarationstest
lpegtest ffitest nativefoundationstest profiletest
hotreloadwatchtest hotreloadsessiontest hotreloadnativetest
providerconformancetest spirepresentationtest hotreloadguaranteetest hotreloadtest generatedloadtest
runtimetest simdapiidentitytest simdequivalencedrivertest simdequivalencetest simdfixedlanestest
simdfleetequivalencetest simdlanetest simdmapinventorytest simdmatrixreporttest simdnativealgorithmdifferentialtest
simdobligationtest simdpackbudgettest simdprimitivedifferentialtest simdreducerdifferentialtest simdreducertest
simdruntimeboundarytest simdruntimeidentitytest simdwasmalgorithmdifferentialtest simdwasmbrowsersmoketest simdwasmtimeconformancetest
hostfacadestest stdlibtest templatetest publicclitest filecomponenttest
stdlibbrowsertest stdlibbrowsereffectstest stdlibiotest stdlibsurfacestest
httpnativetest netnativetest tlstest pathtest processnativetest
uritest filestest hostchanneltest jsonfacadedefaulttest jsonschematest
serdecontracttest benchprojectstest benchrunnertest bctest absoluteentrytest
clitest duplicateclitest coveragereporttest coveragetest clidoctest
diagnosticgoldentest doctest examplestest explaintest
referencetest fmtclitest fmtcorpustest inlinepathtest fmttreetest
associatedtoolingtest lspclitest lsptest sharedservertest sharedstatetest repositoryscriptstest
runnertest testtimingstest buildprogresstest buildtest
]]
):gmatch("%S+") do
    scopes[name] = "integration"
end
for name in (
    [[
hostbinarytest hostembeddingtest spitest bootstraptest bundletest
releasetest rocktest spipackagetest worktreetest
rusttoolchaintest toolchaintest
]]
):gmatch("%S+") do
    scopes[name] = "delivery"
end

for name in (
    "compressiontest digestboundarytest eventstest gpudevicetest gpusnapshottest gpuspirvtest gputest hashstreamtest portableiocontractstest processcompat_test sdlbindingstest sdlgamepadtest sdlpumptest sdlruntimetest sdlwindowtest streamadapterstest"
):gmatch("%S+") do
    scopes[name] = "integration"
end
for name in (
    "pooltest structpooltest randomtest stringhelperstest nuppsuitetest windowtest gamepadtest"
):gmatch("%S+") do
    scopes[name] = "component"
end
for name in (
    "xmlreadertest xmlcodecdecodetest xmlcodecencodetest xmlstreamingtest xmlnamespacestest xmlencodingtest"
    .. " xmltreetest xmlwritertest xmldifferentialtest xmlfeedstest"
):gmatch("%S+") do
    scopes[name] = "component"
end
scopes.xmlconformancetest = "integration"
scopes.jsonfastpathtest = "component"
scopes.tracebacktest = "component"
for name in (
    "inlinefunctiontest inlinemodulestest luatrapstest rangelooptest rangeloopchecktest redeclaretest"
):gmatch("%S+") do
    scopes[name] = "component"
end
-- The test suite reset's inventory: the triage record, the budgets and the
-- process-start lint, each read from the tree in process.
scopes.suitetriagetest = "component"
scopes.suitebudgetstest = "component"
scopes.testprocesslinttest = "component"
scopes.resultliststest = "integration"
scopes.handlerordertest = "integration"
scopes.partitionworkloadtest = "integration"
scopes.snapshotresourcetest = "integration"
scopes.snapshotrecordtest = "integration"
scopes.snapshotdraintest = "integration"
scopes.snapshotsizetest = "integration"
scopes.snapshotbasetest = "integration"
scopes.snapshotclitest = "integration"
scopes.compactsavetest = "integration"
scopes.snapshotstoragetest = "integration"
scopes.checkpointencodertest = "integration"
scopes.snapshotchaintest = "integration"
scopes.snapshotrecordingtest = "integration"
scopes.unsignedtexttest = "integration"
scopes.bigbackingstest = "integration"
scopes.testcachetest = "integration"
scopes.modulecachetest = "unit"
scopes.sharedcachetest = "integration"

-- The surviving core runner uses the same policy after integration.
for name in (
    [[
callargumenttest compilerbackendtest coregraphbudgettest
corebuildoutputtest coregraphcatalogtest coregraphcodectest coregraphcontractstest coregraphexecutabletest coreopcodeidstest corepiecetest coreinspecttest
coretaskownershiptest ownedcallablestest corewarnlogtest declaredborrowtest densecstwalktest corelibrarycallstest
functioncleanuptest graphcallfronttest graphclosuretest graphguestbranchtest graphinvoketest
guestartifactcallstest guestshardtest imagebytestest iofilepositionstest
guestrunnerfilestest guestrunnerproviderstest
librarytextstest
nativecatalogbudgettest nativefloatingcontracttest nativegraphcontracttest
nativegraphswitchtest
nativenumbermodeltest nativeobjecthashtest nativeospagetest nativeownerviewtest kernelidentitytest
nativephysicalgraphtest nativephysicaltest nativepointercalltest nativepointertransporttest
nativerecordstest nativerefusaltest nativetablestest nativeunittest
nativevoidleaftest nominaleffectpublicationtest processargumenttest
programgraphtest recordcallabletest scalaraliastest scalartypeoftest
shellsyntaxtest specializationcontracttest taggedtransporttest targetmanifesttest vmalternativeresulttest
vmasserttest vmcolumnarsimdtest vmdefaultmethodtest
vmfornumtest vmindexkeytest vmopcodetabletest
vmqualifiedcleanuptest vmspanaccesstest
workerreporttest
]]
):gmatch("%S+") do
    scopes[name] = "integration"
end
for name in ("targetmanifesttest"):gmatch("%S+") do
    scopes[name] = "delivery"
end
scopes.libcurlpintest = "delivery"
-- The builtin registry, what a core package stages of it and the strip switch.
scopes.builtinregistrytest = "component"
scopes.clibrarypathstest = "component"
-- serde.yaml's scalar resolution and style rules, which run without libyaml.
scopes.yamlresolvetest = "unit"
scopes.yamlstyletest = "unit"
scopes.yamlbindingtest = "component"
scopes.builtinpackagetest = "delivery"
scopes.builtinwithouttest = "integration"
scopes.builtinclosuretest = "delivery"
scopes.builtinyamltest = "delivery"
-- SQLite: its binding against the pinned header, its facade, and its closure.
scopes.sqliteheadertest = "integration"
scopes.sqlitefacadetest = "integration"
scopes.sqliteclosuretest = "delivery"
scopes.compressionnativeprovidertest = "integration"
scopes.nativeforeignmodetest = "integration"
scopes.nativecodecabittest = "integration"

-- The owned native backend's own cases (nupp.compiler.backend).
for name in (
    "backendtest foreigncallstest s0allocationtest s0arm64test s0framepairtest s0oracletest s0readertest "
    .. "s0selectiontest"
):gmatch("%S+") do
    scopes[name] = "component"
end

-- The query engine the incremental core is built on (nupp.compiler.queries).
scopes.queryenginetest = "unit"

-- Independent packages retain the original suite obligations.
scopes.derivemanifesttest = "component"
scopes.derivetecstest = "component"

-- Independent packages retain the original suite obligations.
scopes.derivediagnostictest = "component"
scopes.deriveidentitytest = "component"
scopes.derivelimittest = "component"
scopes.deriveemissiontest = "component"

-- Independent packages retain the original suite obligations.
scopes.deriveinternalprovidertest = "integration"
scopes.deriveexportprovidertest = "component"
scopes.derivepublicprovidertest = "component"
scopes.deriveexternalprovidertest = "integration"

-- Independent packages retain the original suite obligations.
scopes.projecthashtest = "component"
scopes.projectaotscopetest = "integration"
scopes.projectmoduletest = "component"
scopes.projectpathtest = "integration"
scopes.projectprocesstest = "integration"
scopes.projectmaterializationtest = "integration"
scopes.projectmanifesttest = "component"
scopes.projectcrosstest = "integration"
scopes.projectnativetest = "integration"
scopes.projectchecktest = "integration"
scopes.projectinvalidationtest = "integration"
scopes.projectctest = "integration"
scopes.projectbinarytest = "integration"
scopes.projectfixpointtest = "integration"
scopes.projectaottest = "integration"
scopes.projectclinktest = "integration"
scopes.projectgeneratortest = "integration"
scopes.projectfilesystemtest = "integration"
scopes.projectrocktest = "integration"
scopes.projecttestcommandtest = "integration"
scopes.projecttasktest = "integration"
scopes.projectsyntaxtest = "component"

scopes.deriveprovidertest = "component"

-- Independent packages retain the original suite obligations.
scopes.bundlefactorytest = "delivery"
scopes.bundlethreadtest = "delivery"
scopes.bundlecomponenttest = "delivery"
scopes.bundlebootstraptest = "delivery"
scopes.bundleprovidertest = "delivery"
scopes.bundlesignaturetest = "delivery"
scopes.bundlepayloadtest = "delivery"
scopes.bundleworkertest = "delivery"
scopes.bundleschedulertest = "delivery"
scopes.bundlefailuretest = "delivery"
scopes.bundlescopetest = "delivery"
scopes.bundleregiontest = "delivery"
scopes.bundlebuffertest = "delivery"
scopes.bundleforktest = "delivery"
scopes.bundlelifetimetest = "delivery"
scopes.bundlechanneltest = "delivery"
scopes.bundlededicatedtest = "delivery"

-- Independent packages retain the original suite obligations.
scopes.templateresolutiontest = "component"
scopes.templatesubstitutiontest = "component"
scopes.templatemanifesttest = "component"
scopes.templatevariabletest = "component"
scopes.templatetreetest = "integration"
scopes.templatesandboxtest = "integration"
scopes.templatepathtest = "integration"
scopes.templateresourcetest = "integration"
scopes.templateremotetest = "integration"
scopes.templatelibtest = "integration"
scopes.templatebrowsertest = "integration"
scopes.templatesimdtest = "integration"
scopes.templatelovetest = "integration"
scopes.templategametest = "integration"

-- Independent packages retain the original suite obligations.
scopes.fmtlayouttest = "component"
scopes.fmttypetest = "component"

-- Independent packages retain the original suite obligations.
scopes.fmtoptionclitest = "integration"
scopes.fmtcacheclitest = "integration"

-- Independent packages retain the original suite obligations.

-- Independent packages retain the original suite obligations.
scopes.buildprogressspecializationtest = "integration"
scopes.buildprogressclitest = "integration"

scopes.buildprogresstest = "unit"

scopes.evalsemanticstest = "component"

scopes.evalstest = "integration"

scopes.evalcatalogtest = "integration"

scopes.evalfilesystemtest = "integration"

scopes.projectprocessbinarytest = "integration"

scopes.projectbinarytest = "integration"

scopes.projectmaterializationtest = "integration"

scopes.projectlayoutcachetest = "integration"

scopes.projectaotlinktest = "integration"

scopes.projectaottest = "integration"

scopes.projectcrosstest = "integration"

scopes.projectcrossrefusaltest = "integration"

scopes.contractprojecttest = "component"

scopes.projectbundlelayouttest = "integration"

scopes.projectprocessbinarytest = "integration"

scopes.projectbinaryfilesystemtest = "integration"

scopes.projectbinarytest = "integration"

scopes.projectlayoutcachetest = "integration"

scopes.projectexportedlayouttest = "integration"

scopes.projectcrosstest = "integration"

scopes.projectcrosscontracttest = "integration"

scopes.projectcrossaggregatetest = "integration"

-- A suite no name above claims takes the scope of the glob it matches, so a new
-- suite in one of these areas needs no entry here. A glob matching no suite is
-- an error, as a group's is. A suite named above keeps its own scope, which is
-- how `perfbudgettest` stays an integration suite.
local scopeGlobs = {["pe*test"] = "component", ["conformance*test"] = "component", ["regex*test"] = "unit"}

-- Closed repository contracts cover generated modules and ordinary child CLI
-- checks. Git supplies source membership, including untracked source files but
-- excluding generated build/cache output. Executed artifacts are hashed too.
local repositoryInputs = {
    "tests/helpers",
    "tests/fixtures",
    "nupp.lua",
    "bin",
    "scripts",
    "templates",
    "native",
    "runtime",
    "bench/serde-spike/contracts",
}
local commands = {
    "sh",
    "git",
    "luajit",
    "mkdir",
    "rm",
    "cp",
    "mv",
    "ln",
    "cat",
    "pwd",
    "find",
    "diff",
    "env",
    "sed",
    "grep",
    "sort",
    "touch",
    "chmod",
    "uname",
    "node",
    "lua",
    "lua51",
    "lua5.1",
    "luac",
    "tar",
    "gzip",
    "head",
    "tail",
    "tr",
    "wc",
    "ls",
    "tee",
    "printf",
    "cut",
    "awk",
    "basename",
    "dirname",
    "readlink",
    "realpath",
    "rmdir",
    "date",
    "test",
    "bin/nupp",
    "scripts/toolchain"
}

local function contract(extra, inputs)
    local sources = {}
    for _, path in ipairs(repositoryInputs) do
        sources[#sources + 1] = path
    end
    for _, path in ipairs(extra or {}) do
        sources[#sources + 1] = path
    end

    local files = {"src"}
    for _, path in ipairs(inputs or {}) do
        files[#files + 1] = path
    end

    return {
        cache = true,
        closed = true,
        toolchain = true,
        compiled = "src",
        images = os.getenv("NUPP_VM_CLI_IMAGE") and {os.getenv("NUPP_VM_CLI_IMAGE")} or nil,
        optionalInputs = {"editors/playground/src/examples"},
        sources = sources,
        inputs = files,
        commands = commands
    }
end

local profiles = {
    pure = {cache = true},
    repository = contract(),
    formatting = contract({
        "tests/tools/fmt",
        "tests/compiler/syntax",
        "tests/run.lua"
    }),
    documentation = contract({"docs", "evals"}),
    runner = contract({"tests"}),
    benchmark = contract({"bench"}),
    evaluations = contract({"evals"}),
    -- The flat token suite reprints every .nupp file in the repository, so
    -- every tree that holds one is an input.
    everysource = contract({"tests", "bench", "evals", "vm", "editors"}),
    -- The conformance suite reads the rewrite contracts, the rewrite plan's
    -- member specs and the tree whose files the pending cases look for.
    conformance = contract({
        "tests/conformance",
        "tests/helpers/conformance.nupp",
        "specs/design/planning/rewrite-core",
        "specs/todo/planning/rewrite-core.md",
        "bench"
    }),
}
local packages = {}

local function enable(profile, paths)
    for path in paths:gmatch("%S+") do
        packages[path] = profiles[profile]
    end
end

enable("pure", [[
nupp/io/cache
]])
enable(
    "repository",
    [[
compiler/syntax/lexer
compiler/check
compiler/check/associated
compiler/check/effects
compiler/check/effects/channel
compiler/check/ownership
compiler/checks
compiler/comptime
compiler/comptime/derive/acceptance/configuration
compiler/comptime/derive/acceptance/manifest
compiler/comptime/derive/acceptance/tecs
compiler/comptime/derive/diagnostics
compiler/comptime/derive/emission
compiler/comptime/derive/identity
compiler/comptime/derive/limits
compiler/comptime/derive/providers/exported
compiler/comptime/derive/providers/external
compiler/comptime/derive/providers/forwarding
compiler/comptime/derive/providers/internal
compiler/comptime/derive/providers/public
compiler/comptime/derive/runtime
compiler/lua
compiler/pe
compiler/project
compiler/project/contracts/compilation
compiler/project/contracts/check
compiler/project/contracts/cross/aggregate
compiler/project/contracts/cross/contracts
compiler/project/contracts/filesystem
compiler/project/contracts/hash
compiler/project/contracts/invalidation
compiler/project/contracts/manifest
compiler/project/contracts/materialization/layout/annotations
compiler/project/contracts/materialization/layout/readers
compiler/project/contracts/materialization/products
compiler/project/contracts/modules
compiler/project/contracts/paths
compiler/project/contracts/process
compiler/project/contracts/syntax
compiler/project/contracts/tasks
compiler/project/contracts/test
compiler/runtime
compiler/types
core/guests
core/typed
integration/providers
integration/stdlib
integration/templates/contracts/app
integration/templates/contracts/lib
integration/templates/contracts/manifest
integration/templates/contracts/paths
integration/templates/contracts/resources
integration/templates/contracts/sandbox
integration/templates/contracts/tree
nupp/runtime
stdlib
stdlib/assert
stdlib/bytes
stdlib/coroutine
stdlib/events
stdlib/io
stdlib/io/cli
stdlib/io/path
stdlib/io/process
stdlib/io/uri
stdlib/math
stdlib/nupp
stdlib/os
stdlib/package/nupp
stdlib/regex
stdlib/serde
stdlib/serde/json
stdlib/serde/xml
stdlib/serde/yaml
stdlib/snapshot
stdlib/sqlite
stdlib/string
stdlib/table
stdlib/types
stdlib/warn
tools
tools/coverage
tools/lsp
tools/toolchain/progress/cli
tools/toolchain/progress/reporter
]]
)
enable(
    "formatting",
    [[
compiler/syntax
tools/fmt
tools/fmt/cli/cache
tools/fmt/cli/options
tools/fmt/cli/project
tools/fmt/contracts/layout
tools/fmt/contracts/syntax
tools/fmt/contracts/types
tools/fmt/tree
]]
)
enable("documentation", [[
nupp/tools/doc
tools/docs
]])
enable("runner", [[
tools/test
]])
enable(
    "conformance",
    [[
conformance
conformance/handlers-and-staging
conformance/incremental-compiler
conformance/language-core
conformance/placement-and-collector
conformance/typed-bytecode
]]
)
enable("benchmark", [[
stdlib/debug
tools/bench/process
]])
enable(
    "evaluations",
    [[
integration/compiler/evals/catalog
integration/compiler/evals/compiler
integration/compiler/evals/filesystem
integration/compiler/evals/semantics
]]
)

packages[
    "compiler/interop"
] = {cache = false, reason = "C headers, SDKs and system link libraries are external inputs."}

packages["compiler/project/contracts/c"] = {cache = false, reason = "External C compiler, SDK and link libraries."}
packages["compiler/project/contracts/clink"] = {cache = false, reason = "External C compiler, SDK and link libraries."}

packages[
    "compiler/project/contracts/fixpoint"
] = {cache = false, reason = "Delivery verification always executes from stage zero."}
packages["compiler/project/contracts/native"] = {cache = false, reason = "External native compiler and link libraries."}

packages[
    "integration/compiler"
] = {cache = false, reason = "Self-hosting and external corpus delivery checks always execute."}
packages["integration/coroutine"] = {cache = false, reason = "Timer scheduling depends on current host load."}

packages[
    "integration/native"
] = {cache = false, reason = "Embedding toolchains and system libraries are external inputs."}

packages["integration/simd"] = {cache = false, reason = "Retiring backend; external GPU, Wasm and native toolchains."}
packages[
    "integration/templates/contracts/game"
] = {cache = false, reason = "Builds game dependencies with external native toolchains."}
packages[
    "integration/templates/contracts/remote"
] = {cache = false, reason = "Local Git transport also reads external Git configuration."}
packages["stdlib/io/gpu"] = {cache = false, reason = "Live GPU capability and driver conformance."}
packages["stdlib/io/window"] = {cache = false, reason = "Compiles a C header layout probe with the host compiler."}
packages["stdlib/io/device"] = {cache = false, reason = "Live SDL3 library and device conformance."}
packages["stdlib/io/net"] = {cache = false, reason = "Live network, TLS and socket-provider conformance."}
packages["tools/bench"] = {cache = false, reason = "Builds benchmark projects against external pkg-config libraries."}
packages["tools/packaging"] = {cache = false, reason = "Release and external packaging/toolchain state."}
packages[
    "tools/packaging/bundle/buffers"
] = {cache = false, reason = "Runs a toolchain-produced Rust host; external toolchain inputs."}
packages[
    "tools/packaging/bundle/channels"
] = {cache = false, reason = "Runs a toolchain-produced Rust host; external toolchain inputs."}
packages[
    "tools/packaging/bundle/dedicated"
] = {cache = false, reason = "Runs a toolchain-produced Rust host; external toolchain inputs."}

packages[
    "tools/packaging/bundle/forking"
] = {cache = false, reason = "Runs a toolchain-produced Rust host; external toolchain inputs."}
packages[
    "tools/packaging/bundle/lifetime"
] = {cache = false, reason = "Runs a toolchain-produced Rust host; external toolchain inputs."}

packages[
    "tools/packaging/bundle/scheduler"
] = {cache = false, reason = "Runs a toolchain-produced Rust host; external toolchain inputs."}
packages[
    "tools/packaging/bundle/scope"
] = {cache = false, reason = "Runs a toolchain-produced Rust host; external toolchain inputs."}
packages[
    "tools/packaging/bundle/threads"
] = {cache = false, reason = "Runs a stamped core binary through the C bridge's worker threads."}
packages["tools/repository"] = {cache = false, reason = "Git branches, index and worktree state are test inputs."}
packages["tools/toolchain"] = {cache = false, reason = "External compiler installations and provisioning state."}

packages["integration/runtime"] = {cache = false, reason = "Compiles dynamic libraries against an external C SDK."}

packages["integration/reload"] = {cache = false, reason = "Compiles replacement libraries against an external C SDK."}

packages["tools/cli"] = {cache = false, reason = "CLI integration includes external C compiler and SDK conformance."}

packages[
    "tools/packaging/bundle/delivery"
] = {cache = false, reason = "Builds a rock through the external LuaRocks installation."}

packages[
    "compiler/types/oracle"
] = {cache = false, reason = "Independent binary32 C oracle uses an external compiler and SDK."}

packages[
    "compiler/lua/budget"
] = {cache = false, reason = "Native binary budget uses the external native link toolchain."}

packages[
    "tools/packaging/bundle/providers"
] = {cache = false, reason = "Builds an exact-feature native host with an external Rust SDK."}

packages[
    "compiler/project/contracts/generators"
] = {cache = false, reason = "Local generator rocks also read external LuaRocks configuration."}

enable("everysource", [[
nupp/compiler/syntax
]])
enable(
    "repository",
    [[
nupp/compiler
nupp/digest
nupp/serde/yaml
nupp/tools/bundle
nupp/tools/cli
nupp/tools/template
nupp/compiler/intern
nupp/compiler/queries
nupp/compiler/s0
nupp/compiler/backend
nupp/compiler/types
nupp/test
]]
)
packages["."] = {cache = false, reason = "Native compiler, core ABI and external C oracle inputs share this package."}

-- Suites and cases that run on one runtime only, keyed by suite name or by
-- SUITE/CASE. On any other the runner reports them as not executed, with the
-- reason, rather than running them: a whole suite is not even loaded, since
-- loading it is often what fails. `core` ones need what only the native core
-- provides.
local runtimes = {}

local function requires(runtime, reason, names)
    for name in names:gmatch("%S+") do
        assert(runtimes[name] == nil, name .. " is required of a runtime twice")
        runtimes[name] = {runtime = runtime, reason = reason}
    end
end

requires(
    "core",
    "the core's package generation and sidecar layout",
    [[
projectnativetest/logicalLibrariesTravelWithCoreBinariesAndSurviveBothCaches
]]
)
requires("core", "the GPU providers, which bind their libraries only on the core", [[
gpudevicetest
gpusnapshottest
gpuspirvtest
]])
requires(
    "core",
    "the SDL3 device bindings and the C bridge's lifecycle keeper, which only the core has",
    [[
sdlbindingstest
sdlgamepadtest
sdlpumptest
sdlruntimetest
sdlwindowtest
]]
)
requires(
    "core",
    "warn, the failing frame under a handler and unsigned text, which only the core has",
    [[
handlerordertest/theHandlerSeesTheFailingFrame
unsignedtexttest
]]
)
requires(
    "core",
    "worker threads in the core's C bridge (native/corebridge/worker.h)",
    [[
bundlethreadtest
partitionworkloadtest
]]
)
requires("core", "the core storage adapter", "snapshotstoragetest")
requires("core", "the core's native checkpoint walk", [[
checkpointencodertest
snapshotchaintest
snapshotrecordingtest
]])
requires("core", "serde.yaml's libyaml codec, which writes through the core's C bridge", [[
yamlbindingtest
]])

-- The suites that may start a process, each naming the boundary it tests, as the
-- test suite reset's Process starts section says
-- (specs/todo/testing/test-suite-reset.md#process-starts). `testprocesslinttest`
-- reports every other suite that starts one, and fails when more do than
-- `ceiling`, which the reset's port phase brings to zero.
local processes = {
    boundaries = {
        clitest = "argument parsing",
        fmtclitest = "argument parsing",
        publicclitest = "argument parsing",
        benchrunnertest = "exit codes",
        bootstraptest = "exit codes",
        projecttestcommandtest = "exit codes",
        runnertest = "exit codes",
        serdecontracttest = "exit codes",
        worktreetest = "exit codes",
        clidoctest = "stdout and stderr",
        duplicateclitest = "stdout and stderr",
        jsonschematest = "stdout and stderr",
        lsptest = "stdout and stderr",
        workerreporttest = "stdout and stderr",
        processnativetest = "signals",
        -- A built binary or bundle runs as a process, and its exit and output are the
        -- subject: bundles, a project's binary, the bridge and the benchmark harness.
        buildtest = "exit codes",
        builtinpackagetest = "exit codes",
        bundlebuffertest = "exit codes",
        bundlechanneltest = "exit codes",
        bundlededicatedtest = "exit codes",
        bundleforktest = "exit codes",
        bundlelifetimetest = "exit codes",
        bundleprovidertest = "exit codes",
        bundleschedulertest = "exit codes",
        bundlescopetest = "exit codes",
        bundletest = "exit codes",
        bundlethreadtest = "exit codes",
        hotreloadtest = "exit codes",
        pepublishtest = "exit codes",
        petieruptest = "exit codes",
        projectclinktest = "exit codes",
        projectctest = "exit codes",
        projectfixpointtest = "exit codes",
        projectmaterializationtest = "exit codes",
        projectnativetest = "exit codes",
        -- A fresh process is the subject: a cold cache, capability lookup or module
        -- load, the platform trust store read at start-up, a fresh host's stack, or
        -- a child the process library starts in a directory.
        filecomponenttest = "exit codes",
        jsonfacadedefaulttest = "exit codes",
        netnativetest = "exit codes",
        parsertest = "exit codes",
        perfbudgettest = "exit codes",
        projectgeneratortest = "exit codes",
        projectmanifesttest = "exit codes",
        runtimetest = "exit codes",
        tlstest = "exit codes",
        -- The runner, which starts its workers: a scaffold's own `nupp test`, coverage
        -- and timings.
        coveragetest = "exit codes",
        templategametest = "exit codes",
        templatelibtest = "exit codes",
        templatemanifesttest = "exit codes",
        templateremotetest = "exit codes",
        templateresourcetest = "exit codes",
        templatesandboxtest = "exit codes",
        templatetest = "exit codes",
        templatetreetest = "exit codes",
        testtimingstest = "exit codes",
        -- An external tool's answer is the subject: a C compiler, node, git, nm,
        -- pkg-config, a reference Lua or a toolchain script.
        benchprojectstest = "stdout and stderr",
        builtinclosuretest = "stdout and stderr",
        builtinwithouttest = "stdout and stderr",
        builtinyamltest = "stdout and stderr",
        cdeftest = "stdout and stderr",
        cheadertest = "stdout and stderr",
        cichangeclassifiertest = "stdout and stderr",
        clibrarypathstest = "stdout and stderr",
        fixedwidthtest = "stdout and stderr",
        foreigncallstest = "stdout and stderr",
        importctest = "stdout and stderr",
        libcurlpintest = "stdout and stderr",
        pedifferentialtest = "stdout and stderr",
        pehandlertest = "stdout and stderr",
        sqliteclosuretest = "stdout and stderr",
        testcachetest = "stdout and stderr",
        uritest = "stdout and stderr",
        windowtest = "stdout and stderr",
        -- A child is killed or times out.
        parallelchecktest = "signals",
        projectprocesstest = "signals",
    },
    ceiling = 0,
}

return groups, {
    scopes = scopes,
    scopeGlobs = scopeGlobs,
    packages = packages,
    runtimes = runtimes,
    processes = processes,
}
