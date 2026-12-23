-- Checked-source guest programs on the standalone core: every case is built
-- through the shared guest unit, run through the bridge and the ABI/scratch
-- guard, and checked against independent expectations.
--
--   cd tests/core/guests && NUPP_COMPILER_ROOT=$PWD/../../.. ../../../bin/nupp run run.lua [CASE...]
--
-- NUPP_LUA_REFERENCE names a reference Lua 5.5 interpreter; when set, the
-- numeric expectations are recomputed with it. Bundles and outputs go under
-- build/core-guests.
--
-- The cases run in NUPP_GUEST_SHARDS processes (default 4), which share
-- about NUPP_GUEST_JOBS (default 8) bridge and guard processes, each shard
-- running its own while it selects the next case; NUPP_GUEST_SHARDS=1 runs
-- them all here. A whole run is bounded by its longest process,
-- workloadLoops in spill mode.
local json = require("serde.json")
local sharedcache = require("nupp.core.sharedcache")
local selectioncache = require("nupp.core.selectioncache")
local coretarget = require("nupp.compiler.vm.coretarget")

local regex = require("regex")
local HEREPATTERN = regex.compile([[(?s)^@(/.*)/[^/]*$]])
local MODEPATTERN = regex.compile([[[^,]+]])
local COMPILERCHECKBROKENPATTERN = regex.compile([[compilercheck-broken\.nupp:1:[0-9]+: error: NUPP[0-9]+]])
local LINEPATTERN = regex.compile([[[^\n]+]])
local GUESTRUNTIMEPATTERN = regex.compile([[^guest runtime [A-Za-z ]+ [0-9]+s$]])
local GUESTPIECESPATTERN = regex.compile([[^guest pieces: [^\n]+ [0-9]+s[^\n]*$]])
local BEFOREERRORPATTERN = regex.compile(
    [[^before error\nprinted\t1\nnupp: [^\n]*catalogerrorsuncaught\.nupp:12: boom\n$]]
)
local RAISINGNUPPPATTERN = regex.compile(
    [[^raising\nnupp: [^\n]*catalog-?gc-?raise\.nupp:20: boom\nclosed\t2\nclosed\t1\n$]]
)
local PROGRESSPATTERN = regex.compile([[(?s)^([\n.]+)(\{.*)$]])
local EXITPATTERN = regex.compile([=[__exit__:([0-9]+)[[:space:]]*$]=])
local EXITPATTERN2 = regex.compile([=[__exit__:[0-9]+[[:space:]]*$]=])
local CODEPATTERN = regex.compile([[^([0-9]+) ([0-9]+) ([0-9]+)\n$]])
local CORPUSPATTERN = regex.compile([[([^\n\r]+)\r?\n?$]])
local DIRECTORYPATTERN = regex.compile([[(?s)^(.*)/[^/]+$]])
local SOURCEPATTERN = regex.compile([[(?s)^(.*)/src/lua$]])
local LINEPATTERN2 = regex.compile([[[^\n]*\n?]])
local LINEPATTERN3 = regex.compile([[^export const result = ]])
local RESULTPATTERN = regex.compile([[([^\n]*)$]])
local NUMBERSPATTERN = regex.compile([=[allocsite ([0-9 ]+) ([^[:space:]]+)]=])
local DIGITSPATTERN = regex.compile([[[0-9]+]])
local OUTSIDEPATTERN = regex.compile([[gc outside ([0-9]+)]])
local EXPECTEDPATTERN = regex.compile([[gc alloc ([0-9]+)]])
local NAMEPATTERN = regex.compile([[^([^\t]+)\t([0-9.]+)$]])
local DONEPATTERN = regex.compile([[shard result ([0-9]+) ([0-9]+)]])
local NAMEPATTERN2 = regex.compile([[export const ([A-Z_]+): uint64 = ([0-9]+)ULL]])
local DIGITPATTERN = regex.compile([[^([0-9]+)]])
local KINDPATTERN = regex.compile([[[ ]([A-Za-z]+)]])
local ARGUMENTSPATTERN = regex.compile([[^([A-Za-z0-9]+)]])
local MAINPATTERN = regex.compile([[^[^\n]*]])
local LINEPATTERN4 = regex.compile([[^export = ]])
local LINEPATTERN5 = regex.compile([[^local ([A-Za-z0-9]+): [A-Za-z0-9]+ =]])
-- The producer and the guest build carry the compiler, and a checkout that has
-- not lowered them yet spends a minute doing so as they load. A run whose every
-- selection is kept in the shared store (`nupp.core.selectioncache`) never needs
-- them, so they load on first need (`compiler`, below).
local producer, guestbuild

local function cwd()
    local pipe = assert(io.popen("pwd"))
    local path = pipe:read("*l")
    pipe:close()
    return path
end

local HERE = HEREPATTERN:find(debug.getinfo(1, "S").source)?.:get(1) or cwd()
-- Another spelling of the root runs this again under its own (compilerroot).
local ROOT = require("nupp.core.compilerroot").resolve(arg[0], arg)
local shardplan = dofile(ROOT .. "/tests/core/guests/shardplan.lua")
local OUT = ROOT .. "/build/core-guests"
local TESTS = ROOT .. "/tests/core"
-- The C fixtures build with the warnings the bridge builds with.
local FIXTURE_CFLAGS = "-std=c11 -Wall -Wextra -Werror"
-- How cc links a fixture library on this host.
local SHARED_LIBRARY = os.info().platform == "macos" and "-dynamiclib" or "-shared -fPIC"
-- Guest scratch: the guest runtime is built through the service catalog and
-- the unit code cache, and its guests call into the collector, whose call
-- chain needs this much spill room.
local SCRATCH = 1048576
-- NUPP_GUEST_QUICK=1 checks selections and results only: no ABI guard,
-- refusal or audit runs, which each run the program again.
local QUICK = os.getenv("NUPP_GUEST_QUICK") == "1"
-- The private producer's build endpoint publishes the same complete bundles
-- and checks their build invariants, leaving their execution to the caller.
local EMIT_ONLY = os.getenv("NUPP_GUEST_EMIT_ONLY") == "1"
-- NUPP_GUEST_MODES=normal runs each case's normal program only, the inner
-- loop's choice; spill joins it by default. NUPP_GUEST_STRESS=0 skips the
-- collect-at-every-allocation and interleaved runs, which a change to the heap,
-- the collector, frames or ownership needs and others do not.
local MODES = {}
for modematch in MODEPATTERN:each(os.getenv("NUPP_GUEST_MODES") or "normal,spill") do
    local mode = modematch.text
    MODES[#MODES + 1] = mode
end
local stress = os.getenv("NUPP_GUEST_STRESS")
local STRESSED = stress ~= "0"
-- Workloads that run for seconds: their result is checked in both modes,
-- but the ABI guard, which runs the program again, is left to the others.
local HEAVY = {workloadLoops = true, compilerselfbuild = true}
-- Compiler-sized workloads prepare a host baseline before explicit selection.
-- The fixpoint's small compiler is run by tests/core/guests/fixpoint.lua.
local EXPLICIT = {compilerselfbuild = true, fixpointcompiler = true}
-- Seconds a case's bridge and guard runs may take, whatever
-- NUPP_GUEST_JOB_TIMEOUT says: past them the watchdog kills the run and the
-- case fails. The self-build took 4854 s (4434 s of processor time) on a
-- loaded ARM64 Mac on 2026-11-18; its bound leaves half again. On a loaded
-- M1 Pro on 2026-11-20 and 21, compilercomptime's bridge run took 1338 s,
-- compilerderive's 6657 s forcing spills and 11374 s while four other
-- builds ran. On the hosted ARM64 Mac, compilerbuild took 7285 s and
-- compilercheck was still selecting when its catalog slice timed out.
local BOUNDS = {
    compilerselfbuild = 7200,
    compilercheck = 7200,
    compilerbuild = 7200,
    compilercomptime = 7200,
    compilerderive = 14400
}
-- Cases whose program loads the Markdown provider: the renderer itself, and
-- the ones carrying the CLI, whose documentation host resolves it.
local MARKDOWN = {
    markdown = true,
    clihosts = true,
    hostlayout = true,
    compilercheck = true,
    compilerwarmcheck = true,
    compilerbuild = true,
    compilerselfbuild = true,
    compilercomptime = true,
    compilerderive = true
}
-- Results at BENCH_SCALE=2, run in normal mode only. Loops stays out: its 30
-- million iterations take ten seconds at either scale.
local SCALED = {
    workloadFib = 0x7FFF000000148ADD,
    workloadTables = 0x7FFF00001D161453,
    workloadStrings = 0x7FFF00000052E970,
    workloadRecords = 0x7FFF000000030D3D,
    workloadClosures = 0x7FFF0000000F414A
}
-- The environment every bridge and guard run sees, which environmentRead
-- reads back; the long value needs a second copy past the first 256 bytes.
local GUEST_ENV = "NUPP_GUEST_PROBE=core-environment NUPP_GUEST_SCALE=3 NUPP_GUEST_LONG=" .. string.rep(
    "x",
    300
) .. " NUPP_GUEST_TEMP=" .. OUT .. "/temp" .. " "

local CASES = {
    {"bindingconditions", 0x7FFB000000000000},
    {"optionalmethodcleanups", 0x7FFF000000000001},
    {"numericsteps", 0x7FFF000000000001},
    {"stringdynamic", 0x7FFF000000000001},
    -- NUL bytes in strings: the %z pattern class, sets ranging from NUL
    -- and a replacement table read through __index.
    {"stringsnul", 0x7FFF00000000001F},
    -- A weak-keyed cache whose values hold their keys, across collections.
    {"weakwrappers", 0x7FFF000000000007},
    {"stringmetaonly", 0x7FFF000000000001},
    {"stringmetatable", 0x7FFF000000000001},
    {"stringmethods", 0x7FFF000000000001},
    {"stringgmatchvalues", 0x7FFF000000000001},
    {"scalarmath", 0x7FFF000000000001},
    {"randomvalues", 0x7FFF000000000001},
    {"scalarmutation", 0x7FFF000000000001},
    {"clockprovider", 0x7FFF00000000003F},
    {"systemprovider", 0x7FFF000000000007},
    {"systeminfo", 0x7FFF00000000000F},
    {"entropy", 0x7FFF00000000000F},
    -- The C library's getentropy failing partway, through entropyfailure.c.
    {"entropyfailure", 0x7FFF000000000007},
    {"boolean", 0x7FFB000000000000},
    {"nilValue", 0x7FF9000000000000},
    {"live", 0x7FFB000000000000},
    {"fresh", 0x7FFB000000000000},
    {"nested", 0x7FFB000000000000},
    {"branchTrue", 0x7FFB000000000000},
    {"branchFalse", 0x7FFA000000000000},
    {"branchElseif", 0x7FFB000000000000},
    {"branchLive", 0x7FFB000000000000},
    {"modulePair", 0x7FFA000000000000},
    {"moduleTriple", 0x7FFB000000000000},
    {"numberAdd", 0x4017000000000000},
    {"numberNegativeZero", 0x8000000000000000},
    {"numberNaN", 0x7FF8000000000000},
    {"numberBranch", 0x7FFB000000000000},
    {"numberLoop", 0x4008000000000000},
    {"numberLoopZero", 0x0000000000000000},
    {"numericFor", 0x7FFF0059B114AFBA},
    {"numericFloat", 0x4125486B80000000},
    {"numericModZero", false},
    {"numericOverflow", false},
    {"numericControl", 0x7FFF00083C5DD2BB},
    {"workloadLoops", 0x7FFF0000000B9CCE},
    {"callsNumeric", 0x7FFF00000005DFF1},
    {"workloadFib", 0x7FFF0000000CB228},
    {"tablesBasic", 0x7FFF5B0A5989C37B},
    {"workloadClosures", 0x7FFF00000007A0B4},
    {"workloadTables", 0x7FFF00001D148D33},
    {"workloadRecords", 0x7FFF0000000C3500},
    {"workloadStrings", 0x7FFF000000509842},
    {"stringsBasic", 0x7FFF0000000004B1},
    {"integersWide", 0x7FFF00064B7743CB},
    {"numbersText", 0x7FFF000004A6983A},
    {"environmentRead", 0x7FFF000011E63D2B},
    {"numbersFloat", 0x7FFF0001C768D923},
    -- Multiple results and varargs: one bit for each block's answer.
    {"callsResults", 0x7FFF0000000FFFFF},
    {"tablesFloatKeys", 0x7FFF0000065C2564},
    {"stringsLibrary", 0x7FFF0000547F9CA7},
    {"callsGeneric", 0x7FFF00000C2F4BF7},
    {"recordsMethods", 0x7FFF000AFDC52FB5},
    -- Records and tables (perecordstest).
    {"peRecords", 0x7FFF0000000FEF2D},
    -- Closures, captures, errors and metamethods (peclosurestest).
    {"peClosures", 0x7FFF000000000127},
    -- Casts, `?:` and `??`, parameter modes and other modules' records,
    -- (pecaststest).
    {"peCasts", 0x7FFF000000031F73},
    -- Coroutines (pesuspensiontest).
    {"peSuspension", 0x7FFF000000000752},
    -- Numeric and generic loops (peloopstest).
    {"peLoops", 0x7FFF0000000019F9},
    -- A raising function that tests a global its caller set, as the test
    -- library's case context is read.
    {"peGlobals", 0x7FFF000000000007},
    -- Branches on booleans a caller passes, as `simd`'s lane extrema test
    -- them.
    {"peBranches", 0x7FFF000000000007},
    -- Module state, records the core form does not declare and state the
    -- initializer sets after its reader is defined (pemodulestatetest).
    {"peState", 0x7FFF00000000184F},
    -- Owners released at return, at the body's end and on error, owners of
    -- a call's later results, statement temporaries, and owners of nested
    -- scopes released at their ends, at break and at continue, owners
    -- returned, moved, taken and taken by own.attemptall, owners dropped,
    -- lent and refilled, owners closures take, adopted owners, fields
    -- taken out of a record and owners a protected call answers
    -- (pecleanupstest).
    {"peCleanups", 0x7FFF63FFFFFFFFA1},
    -- Variadic functions, `...`, the pack spread into calls, returns,
    -- tables and bindings, and lists that take every result of a call
    -- (pevarargstest).
    {"peVarargs", 0x7FFF002F093C7820},
    -- table.sort's and string.gsub's library loops, a numeric loop's
    -- zero-step refusal and an exact integer chain's fallback
    -- (petaggedhookstest).
    {"peTaggedHooks", 0x7FFF000009A5617E},
    -- Required modules read as values, pragmas, local type aliases, short
    -- functions, unsigned 64-bit literals and `~>>` (pesyntaxtest).
    {"peSyntax", 0x7FFF0045EE5930DE},
    -- A library held as a value, read by its name (catalog-pe-library).
    {"peLibrary", 0x7FFF000000000049},
    -- Or-exits that return, break and continue, a protected call's among
    -- them, and the owners each releases (peorexitstest).
    {"peOrExits", 0x7FFF00009B36B212},
    {"callsProtected", 0x7FFF00001E76EFC7},
    {"protectedpacks", 0x7FFF000000000001},
    {"compoundfloat", 0x402F000000000000},
    {"callstables", 0x7FFF00000000FFFF},
    {"nonreturningbodies", 0x7FFF00000000001F},
    {"recordsInline", 0x7FFF0000000A1A00},
    {"errorsPositions", 0x7FFF00000001B207},
    {"tablesMeta", 0x7FFF006F110BB14D},
    {"errorsTexts", 0x7FFF00000000007F},
    {"callsXpcall", 0x7FFF000000005277},
    {"tablesMetaops", 0x7FFF000000A98AC7},
    {"tablesLibrary", 0x7FFF000000CC9B63},
    {"stringsFormat", 0x7FFF000ACA5444AA},
    {"recordsConstructors", 0x7FFF000000042A91},
    {"numbersMath", 0x7FFF00000010F44A},
    {"recordsAffine", 0x7FFF000000007D88},
    {"recordsAffineErrors", 0x7FFF00000632F03D},
    {"recordsaffineraise", 0x7FFF000000025642},
    {"recordsdynamic", 0x7FFF0000002F2854},
    {"recordscallable", 0x7FFF0000073A889B},
    {"tablesSort", 0x7FFF000000560C7F},
    {"stringsGsubFunction", 0x7FFF00000000003F},
    -- format with %q, and `..` of floats and integers through dynamic values.
    {"stringsQuoted", 0x7FFF0000000001FF},
    {"outputPrint", 0x7FFF000000000006},
    {"numbersPower", 0x7FFF00018C459471},
    {"libraryRanges", 0x7FFF00000000001F},
    {"numbersRandom", 0x7FFF00003A3E66EE},
    {"errorsLibrary", 0x7FFF000000000FFF},
    {"callsAny", 0x7FFF00000001B05A},
    {"recordsMetamethods", 0x7FFF0000043EE3C6},
    {"callsPacks", 0x7FFF0000002F5D00},
    {"callsOpen", 0x7FFF000000002B71},
    {"errorsMethods", 0x7FFF0000000000FF},
    {"recordsAffineReturns", 0x7FFF001A27644F86},
    {"threadsbasic", 0x7FFF000000000FFF},
    {"coroutineinheritance", 0x7FFF00000000007F},
    {"recordsuspension", 0x7FFF000000000002},
    {"recordsteps", 0x7FFF000000000003},
    {"framearrays", 0x7FFF000000000190},
    -- Data stacks through a coroutine checkpoint, restored twice.
    {"taskdatastacks", 0x7FFF0000000000C9},
    -- Arrays on task data stacks: reads, pops, a checkpoint and cancellation.
    {"taskstackarrays", 0x7FFF0000000003FF},
    -- Channels through a coroutine checkpoint: queues, room and identities.
    {"channelcapture", 0x7FFF0000000000FF},
    {"qualifiedrecordcapture", 0x7FFF000000000008},
    {"assertvalue", 0x7FFF000000000001},
    {"threadscalls", 0x7FFF00000000003F},
    {"threadsclose", 0x7FFF00000000007F},
    {"threadsiterate", 0x7FFF00000000001F},
    {"threadsmeta", 0x7FFF000000105C53},
    {"threadsmethods", 0x7FFF00000000007F},
    {"tasksbasic", 0x7FFF00000000003F},
    {"taskscancel", 0x7FFF00000000003F},
    -- 3,000 tasks parked on timers and on each other.
    {"tasksscopes", 0x7FFF00000000003F},
    -- 200,000 coroutines between collections, recursion 150,000 frames deep
    -- in one, a yield 20,000 deep and an overflow in one.
    {"threadsstacks", 0x7FFF00000000003F},
    {"outputwrite", 0x7FFF000000000001},
    {"libraryspread", 0x7FFF000000000C8D},
    {"tableslibrarycalls", 0x7FFF000000001FFF},
    {"tablesmetaarity", 0x7FFF0000000004BE},
    {"moduleslazy", 0x7FFF000000000520},
    -- Named exports, read as fields, through a pattern and by computed names.
    {"modulesnamed", 0x7FFF000000000007},
    {"modulesrecords", 0x7FFF000000002BD9},
    {"modulescycle", 0x7FFF000000000017},
    {"pluckedarguments", 0x7FFF001C1CF80790},
    {"ownmanage", 0x7FFF000000000200},
    {"aliasdowncast", 0x7FFF000000000C21},
    {"methodspread", 0x7FFF000000003FFF},
    {"loopparameteralias", 0x7FFF000000000002},
    {"namedarguments", 0x7FFF000337156A8D},
    {"legacyglobals", 0x7FFF000000000C33},
    {"gotocontinue", 0x7FFF0000000009E7},
    {"derivedmembers", 0x7FFF00000000000F},
    {"shortfunctions", 0x7FFF000000003BEE},
    {"modulesforward", 0x7FFF0000000000FF},
    {"modulesself", 0x7FFF000000000007},
    {"libraryvalues", 0x7FFF00000000003F},
    {"bytebuffer", 0x7FFF000000000003},
    {"bufferstate", 0x7FFF000000000001},
    {"sharedbytes", 0x7FFF000000000001},
    {"spanreads", 0x7FFF000000000001},
    {"spanwrites", 0x7FFF000000000001},
    {"librarybasics", 0x7FFF00000000007F},
    {"cleanupfunctions", 0x7FFF000000000003},
    {"ownedcallables", 0x7FFF000000000001},
    {"scalartypeof", 0x7FFF000000000001},
    {"coreoperators", 0x7FFF0000000003FF},
    {"methodcleanups", 0x7FFF00000000001F},
    {"ownerreinit", 0x7FFF00000000007F},
    {"coreforms", 0x7FFF0000000003FF},
    {"storagebasics", 0x7FFF000000001FFF},
    {"storageprovider", 0x7FFF00000000003F},
    {"modulesqualified", 0x7FFF0000000000E6},
    {"callsoverflow", 0x7FFF000000000003},
    {"tablesfrozen", 0x7FFF000000000FFF},
    -- Packed array parts (runtime Decision 15): kinds, switches, the table
    -- library and the collector; then what Lua sees of them, as a checksum.
    {"tablespacked", 0x7FFF0000000007FF},
    {"tablespackedsemantics", 0x7FFF00000DEDBD01},
    {"tablesset", 0x7FFF000000000001},
    {"setoperators", 0x7FFF000000000001},
    {"settransfer", 0x7FFF000000000001},
    {"serdejson", 0x7FFF000000000007},
    {"modulesretry", 0x7FFF00000000007F},
    {"errorsruntime", 0x7FFF00000000001F},
    {"hostlibrary", 0x7FFF0000000000FF},
    {"benchforms", 0x7FFF00000000003F},
    {"callarguments", 0x7FFF00001FFFFFFF},
    {"iofiles", 0x7FFF3FFFFFFFFFFF},
    {"iostandard", 0x7FFF00000000000F},
    {"reactorpipes", 0x7FFF001FFFFFFFFF},
    {"reactorfiles", 0x7FFF000000001FFF},
    {"cataloghttpcurl", 0x7FFF000000000001},
    {"catalognet", 0x7FFF000000000007},
    {"catalogtls", 0x7FFF000000000007},
    {"processexecute", 0x7FFF000000001FFF},
    {"processpopen", 0x7FFF00003FFFFFFF},
    {"processhandle", 0x7FFF000001FFFFFF},
    {"runnerlowering", 0x7FFF0000000000FF},
    {"affineconstructors", 0x7FFF000000001FFF},
    {"absentffi", 0x7FFF000000000007},
    {"guestffi", 0x7FFF000000001FFF},
    {"cbridge", 0x7FFF00000000003F},
    {"nullablepointers", 0x7FFF000000000007},
    {"compressioncodec", 0x7FFF000000000009},
    {"cryptocodec", 0x7FFF000000000004},
    -- serde.yaml over libyaml (catalog-yaml-*).
    {"yamlcodec", 0x7FFF00000000007F},
    {"yamldecode", 0x7FFF0000000000FF},
    {"yamlencode", 0x7FFF00000000007F},
    {"yamlsuite", 0x7FFF00000000000F},
    -- A generic for closing the owner its header made, on every exit.
    {"forheaderowners", 0x7FFF000000000007},
    -- SQLite: the checked binding, then the library over it, its
    -- transactions and open options, and records through serde bindings.
    {"sqlitecodec", 0x7FFF0000003FFFFF},
    {"sqliteapi", 0x7FFF001FFFFFFFFF},
    {"sqlitetransactions", 0x7FFF00000000FFFF},
    {"sqliterecords", 0x7FFF000000000FFF},
    {"runnersmall", 0x7FFF00000000001F},
    {"runnerchunks", 0x7FFF00000000007F},
    -- The packaged test runner over real suites, its loadfile and dofile
    -- served chunks compiled here (SOURCES).
    {"testrunner", 0},
    {"ffiaggregates", 0x7FFF00001FFFFFFF},
    -- Scalar C calls: narrow integers, stack and variadic arguments, handles.
    {"ffiabi", 0x7FFF0000001FFFFF},
    {"runnerresiduals", 0x7FFF00000000007F},
    -- Library calls given every result of a call last, or spreading `...`,
    -- through the library function's value.
    {"libraryresults", 0x7FFF0000007FFFFF},
    {"processlines", 0x7FFF00000007FFFF},
    -- The compiler's content digest and SHA-256, which the core computes.
    {"hashdigests", 0x7FFF0000000003FF},
    {"pipereadmemory", 0x7FFF000000000590},
    {"processlayer", 0x7FFF000000FFFFFF},
    -- os.exit(3): the program ends there, publishing nothing (EXITS).
    {"processexit", 0},
    -- Weak tables, finalizers and collectgarbage's options as Lua 5.5 has
    -- them; every marked table finalized at the program's end and at
    -- os.exit(4, true), which publishes nothing (EXITS).
    {"gcweak", 0x7FFF0000000001FF},
    {"gcfinalizers", 0x7FFF0000000003FF},
    {"gcoptions", 0x7FFF000000007FFF},
    {"gcend", 0x7FFF000000000005},
    {"gcexit", 0},
    -- warn's contract; an error no protected call takes reported, then
    -- every marked table finalized (EXITS).
    {"logwarn", 0x7FFF00000000007F},
    {"gcwarn", 0x7FFF000000000007},
    {"gcraise", 0},
    -- An error no protected call takes: reported on standard error, and
    -- the program ends with status 1, publishing nothing (EXITS).
    {"errorsuncaught", 0},
    -- Lua's clock and calendar (os.time, os.date, os.clock, os.difftime);
    -- os.remove, os.rename, os.tmpname, os.setlocale and io.tmpfile; and
    -- main's recursive os.remove and io.Path arguments.
    {"ostime", 0x7FFF00003FFFFFFF},
    {"osfiles", 0x7FFF00000003FFFF},
    {"filesystem", 0x7FFF000000000001},
    {"osremove", 0x7FFF000000001FFF},
    -- The compiler's host services as the core answers them for check and build.
    {"clihosts", 0x7FFF0000000000FF},
    {"markdown", 0x7FFF000000000001},
    -- C declarations through libclang, and the VM's answers to every
    -- request core-cdecl-record.lua records.
    {"corecdecl", 0x7FFF0000000007FF},
    {"loadbinary", 0x7FFF000000001FFF},
    {"chunkvalues", 0x7FFF000000000FFF},
    -- Binary chunks a program altered: truncated, corrupted, with operands,
    -- branches, call sites, closures, relocations and entries out of place,
    -- each refused as a bad format, as are calls whose bytes widen their
    -- rows' windows, beside the register capacity's edges that load; every
    -- byte inverted in turn; a copy suspended in a coroutine meanwhile,
    -- while later loads move the catalog into larger mappings, then
    -- finished.
    {"loadhostile", 0x7FFF0003FFFFFFFF},
    -- A chunk installs only at exactly its header's size, and only the entry
    -- install answers starts as its module: a carried module's initializer
    -- ends the program as invalid (STATUS).
    {"loadentry", false},
    -- A chunk whose rows validate but whose code admission refuses installs
    -- nothing, an admitted chunk's closures run through its catalog, and a
    -- function its entry does not name ends the program as invalid (STATUS).
    {"loadlifetime", false},
    -- A chunk's DataNew makes a table: a store past an array's one
    -- element forges no header, and arrays returned or kept past their
    -- frame read back after the stack is reused and the task is gone.
    {"loaddataarrays", 0x7FFF000000000007},
    {"loaddataescape", 0x7FFF000000000007},
    -- A chunk's call of the data stack probe ends the program as invalid
    -- (STATUS): only compiler-built code reaches the test hook.
    {"loaddataprobe", false},
    -- Array parts beside named fields: records with an array part and
    -- without, and table constructors mixing named and positional items.
    {"recordsarray", 0x7FFF00000001FFFF},
    -- A function statement assigning a local declared before it.
    {"forwardfunctions", 0x7FFF000000000003},
    -- A closure capturing seventy values.
    {"closurecaptures", 0x7FFF0000000009B5},
    -- Closures and their captures across collection, failure and
    -- suspension: shared cells, moved captures and closure-held roots.
    {"closuretransport", 0x7FFF0000000003FF},
    -- Calls, result windows and a closure, each altered past what raw
    -- admission allows and refused before anything is published.
    {"rawadmission", 0x7FFF000000000022},
    -- The os namespace's module first, before anything reads Lua's os.
    {"standardosfirst", 0x7FFF000000000003},
    -- Main's os filesystem and system functions; main answers the same word.
    {"osfilesystem", 0x7FFF0007FFFFFFFF},
    -- The compiler's lexer and parser on the core.
    {"compilerfront", 0x7FFF00000000000F},
    -- Lua's loaders over source text, compiled on the core by the compiler
    -- the program carries.
    {"loadsource", 0x7FFF000000FFFFFF},
    -- The compiler's lexer alone on the core, over whole source files.
    {"compilerlexer", 0x7FFF00000000000F},
    -- `nupp check` on the core: a clean file and one with a type error.
    {"compilercheck", 0x7FFF000000000003},
    {"compilerwarmcheck", 0x7FFF00000000000F},
    {"plaincodec", 0x7FFF00000000000F},
    -- The compiler's carried files listed where none are carried.
    {"bundledlist", 0x7FFF000000000007},
    -- The compiler's host layout key from the runtime's own description.
    {"hostlayout", 0x7FFF000000000007},
    -- `nupp build` on the core: a library, then a VM binary that is run.
    {"compilerbuild", 0x7FFF00000000003F},
    {"compilerselfbuild", 0x7FFF000000000007},
    -- The small compiler the core fixpoint is checked on, lowering in memory.
    {"fixpointcompiler", 0x7FFF000000000007},
    -- `nupp build` on the core of values from comptime blocks.
    {"compilercomptime", 0x7FFF000000000003},
    -- `nupp build` on the core of a command record `io.cli` derives.
    {"compilerderive", 0x7FFF000000000003},
    -- Lua's debug.getinfo: sources, lines and names by level and of values.
    {"debuggetinfo", 0x7FFF00000001FFFF},
    -- Instances of a Nupp module compiled as a chunk: fresh state, requires
    -- through the instance's environment, core call modules swapped.
    {"moduleinstances", 0x7FFF0000000001FF},
    {"recordruntime", 0x7FFF0000000001FF},
    -- A module instance's record taking a default from an interface in a
    -- module its chunk does not carry, through the instance's require.
    {"instancedefaults", 0x7FFF000000000003},
    -- The bench harness's own entry (bench/vm/workloads.bench.nupp under
    -- debug.bench), measuring fib: its record is checked (OUTPUT); the
    -- entry exports nothing.
    {"benchworkloads", 0x7FF9000000000000},
    -- 600 functions, past the 256 owners the graph schema once admitted.
    {"functionsmany", 0x7FFF00000002C04C},
    -- Recursion to 150,000 frames and an overflow at 200,000 (7 * 10^6 +
    -- the deepest call, 199,999).
    {"callsdeep", 0x7FFF0000006DDCFF},
    -- Forty calls through a function value in one function, run directly
    -- and in a coroutine that yields at each; recursion with results and
    -- extra arguments; a deep error caught (850,001 * 8 + every check, 7).
    {"callsmany", 0x7FFF00000067C28F},
    -- Pattern anchors in find, match, gmatch and gsub, and where `^` and `$`
    -- are literal.
    {"stringsanchors", 0x7FFF0005D99B5B1C},
    -- Recursive local functions called by name: declared, inferred and
    -- unannotated, variadic with several results, nested, mutually recursive
    -- and through a forward-declared local (255 * 10^6 + 1,617).
    {"callsrecursive", 0x7FFF00000F330411},
    -- 260 modules whose chunk depths sum to 4,421 frames: every one ran.
    {"modulesmany", 0x7FFB000000000000}
}
-- What the cases that print write to the host's output, as Lua 5.5 writes it
-- but for floats, which print the shorter exact text (Decision 13).
local OUTPUT = {
    outputPrint = "hello\t42\t1.5\ttrue\tnil\tfalse\n\nxxx\t3\t-0.0\t1e100\t9007199254740992.0\n"
    .. "line\t1\nline\t2\nline\t3\n",
    callsResults = "1\t2\nx\t1\t2\n",
    outputwrite = "hello 42 1.5\n3.0 -0.0 9.223372036854776e18\nab\nx7\np\n",
    libraryspread = "1\t2\t3\n3\t3\n97\t98\t99\n2\t3\ntrue\t1\t2\n",
    moduleslazy = "main start\nshapes loading\ncounter loading\nmain required\n",
    iostandard = "a1 b\t2.5\ne\nc\n1\ttrue\t7\tx\nfalse\tboom\ntail\ttrue\nw\n",
    processexit = "before exit\nprinted\t1\n",
    gcend = "dropped\nend\t3\nend\t2\nend\t1\n",
    gcexit = "exiting\nclosed\t2\nclosed\t1\n",
    gcwarn = "warn warn: joined text 42\nwarn warn: @not a control\n"
}
-- The bench entry's record, which holds times: its shape and fib(20)'s
-- checksum (SETUP) are what is checked, not what it measured.
-- The broken file's diagnostic, as check prints it: position, code, message.
OUTPUT.compilercheck = function(printed)
    return COMPILERCHECKBROKENPATTERN:test(printed)
end

OUTPUT.compilerselfbuild = dofile(ROOT .. "/tests/core/guests/selfbuildoutput.lua").compilerselfbuild

-- A nested binary build reports its progress on stderr, and nothing else.
local function nestedBuildProgress(printed)
    for linematch in LINEPATTERN:each(printed) do
        local line = linematch.text
        if not GUESTRUNTIMEPATTERN:test(line) and not GUESTPIECESPATTERN:test(line) then
            return false
        end
    end

    return printed == "" or printed:sub(-1) == "\n"
end

OUTPUT.compilerderive = nestedBuildProgress
OUTPUT.compilercomptime = nestedBuildProgress

OUTPUT.benchworkloads = function(printed)
    local ok, record = pcall(json.decodevalue, printed)
    local case = ok and type(record) == "table" and type(record.cases) == "table" and record.cases[1]
    if type(case) ~= "table" or #record.cases ~= 1 or type(record.schema) ~= "number" then
        return false
    end
    local samples = case.samplesMs
    if type(samples) ~= "table" or #samples ~= case.rounds then
        return false
    end
    for _, sample in ipairs(samples) do
        if type(sample) ~= "number" or sample < 0 then
            return false
        end
    end

    return case.name == "fib"
        and case.kind == "case"
        and case.n == 1
        and case.rounds == 7
        and case.checksum == "6765"
        and type(case.medianMs) == "number"
end

-- The YAML test suite's counts per class, which the run reports.
OUTPUT.yamlsuite = function(printed)
    return printed:find(
        "^yaml%-test%-suite: %d+ supported, %d+ errors, %d+ outside the subset, "
        .. "%d+ libyaml refuses, %d+ decode otherwise\n$"
    ) ~= nil
end

-- The uncaught error's report names its chunk as the core does: a long
-- path, shortened as Lua shortens one.
OUTPUT.errorsuncaught = function(printed)
    return BEFOREERRORPATTERN:test(printed)
end

-- The finalizers' failures, warned of as Lua's luaE_warnerror words them,
-- each on a line as `log` starts a warning: one raised, and a __gc that is
-- no function.
OUTPUT.gcfinalizers = function(printed)
    return printed:find(
        "^warn warn: error in __gc %([^\n]*catalog%-?gc%-?finalizers%.nupp:109: boom%)\n"
        .. "warn warn: error in __gc %(attempt to call a boolean value %(metamethod '__gc'%)%)\n$"
    ) ~= nil
end

-- The report comes first, then the finalizers, newest first.
OUTPUT.gcraise = function(printed)
    return RAISINGNUPPPATTERN:test(printed)
end

-- Whether `printed` is what case `name` prints.
local function printedAs(name, printed)
    local expected = OUTPUT[name]
    if type(expected) == "function" then
        return expected(printed)
    end

    return printed == (expected or "")
end

-- Heap-using cases that also run with a collection at every allocation, and
-- with interleaved incremental collection. Full cycles under stress are
-- spaced by a share of what lives, so the full-scale workloads stay linear;
-- records and strings, at seconds a run there, run so in normal mode alone.
local STRESS = {
    weakwrappers = true,
    peRecords = true,
    peClosures = true,
    ownedcallables = true,
    closuretransport = true,
    scalartypeof = true,
    optionalmethodcleanups = true,
    numericsteps = true,
    stringdynamic = true,
    stringmetaonly = true,
    stringmetatable = true,
    stringmethods = true,
    stringgmatchvalues = true,
    scalarmath = true,
    randomvalues = true,
    scalarmutation = true,
    clockprovider = true,
    systemprovider = true,
    systeminfo = true,
    entropy = true,
    callsNumeric = true,
    workloadFib = true,
    tablesBasic = true,
    workloadClosures = true,
    workloadTables = true,
    workloadRecords = "normal",
    workloadStrings = "normal",
    stringsBasic = true,
    integersWide = true,
    threadsbasic = true,
    coroutineinheritance = true,
    recordsuspension = true,
    recordsteps = true,
    framearrays = true,
    taskdatastacks = true,
    taskstackarrays = true,
    channelcapture = true,
    threadscalls = true,
    threadsclose = true,
    tableslibrarycalls = true,
    tablesSort = true,
    stringsLibrary = true,
    stringsGsubFunction = true,
    libraryspread = true,
    threadsiterate = true,
    threadsmeta = true,
    threadsmethods = true,
    tasksbasic = true,
    taskscancel = true,
    tasksscopes = true,
    threadsstacks = true,
    bytebuffer = true,
    bufferstate = true,
    sharedbytes = true,
    spanwrites = true,
    recordsdynamic = true,
    spanreads = true,
    librarybasics = true,
    storagebasics = true,
    storageprovider = true,
    cleanupfunctions = true,
    coreoperators = true,
    methodcleanups = true,
    ownerreinit = true,
    coreforms = true,
    tablesfrozen = true,
    tablespacked = true,
    tablespackedsemantics = true,
    tablesset = true,
    setoperators = true,
    settransfer = true,
    serdejson = true,
    functionsmany = true,
    callsdeep = true,
    callsmany = true,
    stringsanchors = true,
    callsrecursive = true,
    callsResults = true,
    callsProtected = true,
    protectedpacks = true,
    callstables = true,
    nonreturningbodies = true,
    callsXpcall = true,
    recordsaffineraise = true,
    modulesretry = true,
    errorsruntime = true,
    hostlibrary = true,
    benchforms = true,
    callarguments = true,
    qualifiedrecordcapture = true,
    assertvalue = true,
    iofiles = true,
    iostandard = true,
    reactorpipes = true,
    reactorfiles = true,
    cataloghttpcurl = true,
    catalognet = true,
    catalogtls = true,
    processexecute = true,
    processpopen = true,
    processhandle = true,
    runnerlowering = true,
    affineconstructors = true,
    absentffi = true,
    guestffi = true,
    cbridge = true,
    nullablepointers = true,
    compressioncodec = true,
    cryptocodec = true,
    yamlcodec = true,
    markdown = true,
    ffiaggregates = true,
    ffiabi = true,
    runnerresiduals = true,
    libraryresults = true,
    processlines = true,
    hashdigests = true,
    pipereadmemory = true,
    processlayer = true,
    processexit = true,
    gcweak = true,
    gcfinalizers = true,
    gcoptions = true,
    gcend = true,
    gcexit = true,
    logwarn = true,
    gcwarn = true,
    gcraise = true,
    errorsuncaught = true,
    ostime = true,
    osfiles = true,
    filesystem = true,
    osremove = true,
    loadbinary = true,
    chunkvalues = true,
    loadhostile = true,
    loaddataarrays = true,
    loaddataescape = true,
    osfilesystem = true,
    -- The source fixture collects between compilation and execution. A
    -- focused run can also collect throughout the embedded compiler.
    loadsource = stress == "loadsource",
    debuggetinfo = true,
    moduleinstances = true,
    recordruntime = true,
    instancedefaults = true
}
-- Shell statements a case's runs start with: the io and pool cases may hold
-- 64 descriptors, so a handle left open, or opened by a cancelled pool job,
-- would exhaust them; the bench entry measures fib(20), BENCH_SCALE adding to
-- 29.
local SETUP = {
    iofiles = "ulimit -n 64; ",
    reactorfiles = "ulimit -n 64; ",
    processpopen = "ulimit -n 64; ",
    processlines = "ulimit -n 64; ",
    processlayer = "ulimit -n 64; ",
    benchworkloads = "export BENCH_SCALE=-9; ",
    -- The C library catalog-ffi-aggregates calls, built where each run finds it.
    -- The VM's C declaration answers catalog-core-cdecl compares its own
    -- with, recorded in the directory it then runs in.
    -- Keep the scratch directory as the root so the CLI does not report
    -- the enclosing project on the guest output stream.
    corecdecl = (
        "d=$(mktemp -d '%s/cdecl.XXXXXX') && cd \"$d\" && NUPP_VM_AUTO_REBUILD=0 '%s/bin/nupp' run --root . "
        .. "'%s/tests/core/core-cdecl-record.lua' \"$d/recorded\" > /dev/null "
        .. "&& export CDECL_DIFF=\"$d/recorded\"; "
    ):format(OUT, ROOT, ROOT),
    -- `nupp build` builds the project it is run from: a fresh one each run,
    -- the compiler checkout named for the VM runtime a binary is stamped onto.
    compilerbuild = (
        "d=$(mktemp -d '%s/build.XXXXXX') && cd \"$d\" && export NUPP_COMPILER_ROOT='%s'; "
    ):format(OUT, ROOT),
    -- The nested apps use the generated-C runtime exported by bin/nupp.
    -- The plain bridge used to run the fixture cannot load their bundles.
    compilercomptime = (
        "d=$(mktemp -d '%s/comptime.XXXXXX') && cd \"$d\" && export NUPP_COMPILER_ROOT='%s'; "
    ):format(OUT, ROOT),
    compilerderive = (
        "d=$(mktemp -d '%s/derive.XXXXXX') && cd \"$d\" && export NUPP_COMPILER_ROOT='%s'; "
    ):format(OUT, ROOT),
    compilerselfbuild = (
        "cd '%s' && export NUPP_COMPILER_ROOT='%s' NUPP_CACHE_DIR='%s/build/self-build-core/cache'; "
    ):format(ROOT, ROOT, ROOT),
    -- The getentropy that fails the entropy failure guard's request.
    entropyfailure = (
        "d=$(mktemp -d '%s/entropy.XXXXXX') && cc %s -dynamiclib -o \"$d/libnuppentropyfailure.dylib\" '%s' "
        .. "&& export DYLD_INSERT_LIBRARIES=\"$d/libnuppentropyfailure.dylib\"; "
    ):format(OUT, FIXTURE_CFLAGS, TESTS .. "/entropyfailure.c"),
    ffiaggregates = (
        "d=$(mktemp -d '%s/ffi.XXXXXX') && cc %s %s -o \"$d/libnuppffiaggregates.dylib\" '%s' "
        .. "&& export DYLD_LIBRARY_PATH=\"$d\" LD_LIBRARY_PATH=\"$d\"; "
    ):format(OUT, FIXTURE_CFLAGS, SHARED_LIBRARY, TESTS .. "/ffiaggregates.c"),
    -- Optimized, so C relies on the ABI's extension of narrow integers.
    ffiabi = (
        "d=$(mktemp -d '%s/ffiabi.XXXXXX') && cc %s -O2 %s -o \"$d/libnuppffiabi.dylib\" '%s' "
        .. "&& export DYLD_LIBRARY_PATH=\"$d\" LD_LIBRARY_PATH=\"$d\"; "
    ):format(OUT, FIXTURE_CFLAGS, SHARED_LIBRARY, TESTS .. "/ffiabi.c"),
    compressioncodec = ("export NUPP_CODEC_FIXTURES='%s/tests/fixtures/compression-codec'; "):format(ROOT),
    -- The runner-chunks case's chunk is kept by its path under the
    -- checkout, as the runner's are.
    runnerchunks = ("cd %s && export NUPP_CORE_CHUNKS=%s/build/core-guests/chunks; "):format(ROOT, ROOT),
    -- The runner reads tests/run.lua and the suites from the checkout. Its
    -- result cache digests the files the VM variables name, the runtime's
    -- hundreds of megabytes, which guest code takes most of an hour over;
    -- they name the host's VM, not this runner's, anyway.
    testrunner = (
        "cd %s && unset NUPP_VM_BINARY NUPP_VM_CLI_IMAGE && export NUPP_CORE_CHUNKS=%s/build/core-guests/chunks; "
    ):format(ROOT, ROOT)
}
-- The trees of the cases whose programs are checkout sources
-- (guestbuild's `rooted`), which no selection's key covers otherwise.
local ROOTED = {testrunner = "tests/tools/test/runner", benchworkloads = "bench/vm"}
-- Lua sources a case loads, compiled here to chunks it finds where
-- NUPP_CORE_CHUNKS names (nupp.runtime.chunkfiles), as the core cannot
-- compile text itself yet.
local RUNNER_SUITES = {
    "iopathargumenttest",
    "iofileargumenttest",
    "iofilepositionstest",
    "corewarnlogtest",
    "typefactoriestest"
}
-- The runner exits successfully rather than publishing a guest result. Its
-- report must account for every requested suite and every executed test.
OUTPUT.testrunner = function(printed)
    -- Bridge jobs combine stdout and stderr. A passing serial runner emits
    -- one progress dot per test on stderr before its JSON document.
    local progressmatch = PROGRESSPATTERN:find(printed)
    local progress, document = progressmatch?.:get(1), progressmatch?.:get(2)
    if not document then
        return false
    end
    local ok, report = pcall(json.decodevalue, document)
    if not ok
        or type(report) ~= "table"
        or report.schemaVersion ~= 1
        or report.ok ~= true
        or type(report.total) ~= "number"
        or report.total <= 0
        or report.passed ~= report.total
        or report.failed ~= 0
        or report.skipped ~= 0
        or report.notExecuted ~= 0
        or report.cached ~= 0
        or type(report.tests) ~= "table"
        or #report.tests ~= report.total
        or type(report.suites) ~= "table"
        or #report.suites ~= #RUNNER_SUITES
    then
        return false
    end
    local marks = string.rep(string.rep(".", 80) .. "\n", math.floor(report.total / 80))
    if report.total % 80 ~= 0 then
        marks = marks .. string.rep(".", report.total % 80) .. "\n"
    end
    if progress ~= marks then
        return false
    end
    local counts = {}
    for _, suite in ipairs(RUNNER_SUITES) do
        counts[suite] = 0
    end
    for _, test in ipairs(report.tests) do
        if type(test) ~= "table" or test.status ~= "passed" or counts[test.suite] == nil then
            return false
        end
        counts[test.suite] = counts[test.suite] + 1
    end
    for _, suite in ipairs(report.suites) do
        if type(suite) ~= "table"
            or not counts[suite.suite]
            or counts[suite.suite] <= 0
            or suite.tests ~= counts[suite.suite]
        then
            return false
        end
        counts[suite.suite] = nil
    end

    return next(counts) == nil
end
local SOURCES = {
    loadsource = {
        "tests/core/catalog-load-source.lua",
        stress ~= "loadsource" and "tests/core/catalog-load-file.lua" or nil,
        stress ~= "loadsource" and "tests/core/catalog-load-instance.nupp" or nil,
        stress ~= "loadsource" and "src/nupp/gpu/limits.nupp" or nil
    },
    runnerchunks = {
        "tests/core/runner-chunk-calls.lua",
        "tests/core/runner-chunk-script.nupp",
        "src/nupp/gpu/limits.nupp"
    },
    testrunner = {
        "tests/run.lua",
        "tests/groups.lua",
        "tests/iopathargumenttest.lua",
        "tests/iofileargumenttest.lua",
        "tests/iofilepositionstest.lua",
        "tests/helpers/iofilecalls.lua",
        "tests/corewarnlogtest.lua",
        "tests/stdlib/typefactoriestest.lua",
        "tests/helpers/providerstate.lua"
    }
}
-- Lua text a case loads with `load`, compiled here as that text named so,
-- kept under the text's own digest.
local TEXT_SOURCES = {testrunner = {{"tests/cache.lua", "nupp:test-cache"}, {"tests/deal.lua", "nupp:test-deal"}}}
-- The program arguments a case is run with, after the bridge's own.
-- The bench entry measures one case, writes its record as JSON on standard
-- output, and writes the record file it always writes nowhere.
local ARGUMENTS = {
    hostlibrary = "alpha beta",
    benchworkloads = "--case fib --json --out /dev/null",
    -- Fresh: the normal and spill runs share the runner's result cache, and
    -- each must execute every test rather than report the other's.
    testrunner = "--jobs=1 --json --no-color --fresh " .. table.concat(RUNNER_SUITES, " "),
    fixpointcompiler = (
        "--check %s/tests/core/catalog-fixpoint-compiler.nupp %s/tests/core/catalog-fixpoint-lowering.nupp"
    ):format(ROOT, ROOT)
}
-- Cases whose program the core refuses to compile, and what it says.
local REFUSED = {}
-- What stress cases see in place of their full size under collection at
-- every allocation and interleaved collection, which keeps every freed
-- object as a tombstone: there a collection runs between any two
-- coroutines however few they are.
local STRESS_ENV = {threadsstacks = "NUPP_GUEST_COROUTINES=4000 ", tasksscopes = "NUPP_GUEST_TASKS=300 "}
-- These refuse at run time and must publish nothing: Lua 5.5 raises for the
-- first; the second's result is a boxed integer, which cannot be published.
local STATUS = {numericModZero = 6, numericOverflow = 5, loadentry = 4, loadlifetime = 4, loaddataprobe = 4}
-- The cases reference Lua 5.5 also runs, as plain Lua or through a sibling
-- .lua twin; Nupp-only cases (records, ownership, Nupp modules) are not here.
local NUMERIC = {
    numericFor = "catalog-numeric-for",
    numericFloat = "catalog-numeric-float",
    numericModZero = "catalog-numeric-modzero",
    numericOverflow = "catalog-numeric-overflow",
    numericControl = "catalog-numeric-control",
    workloadLoops = "catalog-workload-loops",
    callsNumeric = "catalog-calls-numeric",
    workloadFib = "catalog-workload-fib",
    tablesBasic = "catalog-tables-basic",
    workloadClosures = "catalog-workload-closures",
    workloadTables = "catalog-workload-tables",
    workloadRecords = "catalog-workload-records",
    workloadStrings = "catalog-workload-strings",
    stringsBasic = "catalog-strings-basic",
    integersWide = "catalog-integers-wide",
    numbersText = "catalog-numbers-text",
    environmentRead = "catalog-environment",
    numbersFloat = "catalog-numbers-float",
    callsResults = "catalog-calls-results",
    tablesFloatKeys = "catalog-tables-floatkeys",
    stringsLibrary = "catalog-strings-library",
    callsGeneric = "catalog-calls-generic",
    recordsMethods = "catalog-records-methods",
    callsProtected = "catalog-calls-protected",
    protectedpacks = "catalog-protected-packs",
    compoundfloat = "catalog-compound-float",
    recordsInline = "catalog-records-inline",
    errorsPositions = "catalog-errors-positions",
    tablesMeta = "catalog-tables-meta",
    errorsTexts = "catalog-errors-texts",
    callsXpcall = "catalog-calls-xpcall",
    tablesMetaops = "catalog-tables-metaops",
    tablesLibrary = "catalog-tables-library",
    stringsFormat = "catalog-strings-format",
    recordsConstructors = "catalog-records-constructors",
    numbersMath = "catalog-numbers-math",
    recordsAffine = "catalog-records-affine",
    recordsAffineErrors = "catalog-records-affine-errors",
    recordsaffineraise = "catalog-records-affine-raise",
    recordsdynamic = "catalog-records-dynamic",
    recordscallable = "catalog-records-callable",
    recordruntime = "catalog-record-runtime",
    chunkvalues = "catalog-chunk-values",
    tablesSort = "catalog-tables-sort",
    stringsGsubFunction = "catalog-strings-gsubfn",
    stringsQuoted = "catalog-strings-quoted",
    outputPrint = "catalog-output-print",
    numbersPower = "catalog-numbers-power",
    libraryRanges = "catalog-library-ranges",
    numbersRandom = "catalog-numbers-random",
    errorsLibrary = "catalog-errors-library",
    callsAny = "catalog-calls-any",
    recordsMetamethods = "catalog-records-metamethods",
    callsPacks = "catalog-calls-packs",
    callsOpen = "catalog-calls-open",
    errorsMethods = "catalog-errors-methods",
    recordsAffineReturns = "catalog-records-affine-returns",
    threadsbasic = "catalog-threads-basic",
    threadscalls = "catalog-threads-calls",
    threadsclose = "catalog-threads-close",
    threadsiterate = "catalog-threads-iterate",
    threadsmeta = "catalog-threads-meta",
    threadsmethods = "catalog-threads-methods",
    threadsstacks = "catalog-threads-stacks",
    outputwrite = "catalog-output-write",
    libraryspread = "catalog-library-spread",
    tableslibrarycalls = "catalog-tables-library-calls",
    tablesmetaarity = "catalog-tables-meta-arity",
    moduleslazy = "catalog-modules-main",
    modulesnamed = "catalog-modules-named",
    modulesrecords = "catalog-modules-records",
    modulesqualified = "catalog-modules-qualified",
    modulescycle = "catalog-modules-cycle",
    pluckedarguments = "catalog-plucked-arguments",
    ownmanage = "catalog-own-manage",
    aliasdowncast = "catalog-alias-downcast",
    methodspread = "catalog-method-spread",
    loopparameteralias = "catalog-loop-parameter-alias",
    namedarguments = "catalog-named-arguments",
    legacyglobals = "catalog-legacy-globals",
    gotocontinue = "catalog-goto-continue",
    derivedmembers = "catalog-derive",
    shortfunctions = "catalog-short-functions",
    modulesforward = "catalog-modules-forward",
    modulesself = "catalog-modules-self",
    libraryvalues = "catalog-library-values",
    callsoverflow = "catalog-calls-overflow",
    callsmany = "catalog-calls-many",
    stringsanchors = "catalog-strings-anchors",
    callsrecursive = "catalog-calls-recursive",
    modulesretry = "catalog-modules-retry",
    errorsruntime = "catalog-errors-runtime",
    tablespackedsemantics = "catalog-tables-packed-semantics",
    tablesset = "catalog-tables-set",
    setoperators = "catalog-set-operators",
    settransfer = "catalog-set-transfer",
    stringdynamic = "catalog-string-dynamic",
    stringmetaonly = "catalog-string-metatable-only",
    stringmetatable = "catalog-string-metatable",
    stringmethods = "catalog-string-methods",
    stringgmatchvalues = "catalog-string-gmatch-values",
    callarguments = "catalog-call-arguments",
    assertvalue = "catalog-assert-value",
    iofiles = "catalog-io-files",
    iostandard = "catalog-io-standard",
    processexecute = "catalog-process-execute",
    processpopen = "catalog-process-popen",
    gcweak = "catalog-gc-weak",
    gcfinalizers = "catalog-gc-finalizers",
    gcoptions = "catalog-gc-options",
    gcwarn = "catalog-gc-warn",
    ostime = "catalog-os-time",
    osfiles = "catalog-os-files",
    debuggetinfo = "catalog-debug-getinfo"
}
-- The status a program ends with when an error no protected call takes
-- ends it, as the command line's: the bridge exits so once the program has
-- reported the error.
local RAISED = 1
-- Cases whose program ends through os.exit, or an error no protected call
-- takes, with this status, publishing no result: their bridge runs are
-- checked for the status and what they printed, output and errors
-- together, and their twins against reference Lua the same way; the ABI
-- guard, which runs the entry inside a test, is not run.
local EXITS = {testrunner = 0, processexit = 3, errorsuncaught = RAISED, gcexit = 4, gcraise = RAISED}
local EXITTWINS = {processexit = "catalog-process-exit", gcexit = "catalog-gc-exit"}

-- What a printed text must match: exactly this string, or this function's
-- test of it.
local function matches(expected, printed)
    if type(expected) == "function" then
        return expected(printed)
    end

    return printed == expected
end

-- Whether `printed` is the uncaught error's output with `report` last, a
-- Lua pattern.
local function reported(report)
    return function(printed)
        return printed:find("^before error\nprinted\t1\n" .. report .. "\n$") ~= nil
    end
end

-- Further runs of a case's program, with these arguments, that an error no
-- protected call takes ends: each ends with status RAISED, publishes
-- nothing and prints this (matches). The bench entry asked for a case it
-- does not have reports it as `nupp bench` does. The uncaught error's
-- objects are shown by their __tostring as lua.c's message handler shows
-- them, its "(error object is a table value)" for an answer that is no
-- string and the __tostring's own error for one it raises, and values with
-- no string form as the VM shows them.
local RAISES = {
    benchworkloads = {{"--case '^fib$' --json --out /dev/null", "nupp: no benchmark named ^fib$\n"}},
    errorsuncaught = {
        {"tostring", reported("nupp: custom text")},
        {"nonstring", reported("nupp: %(error object is a table value%)")},
        {"raising", reported("nupp: [^\n]*catalogerrorsuncaught%.nupp:42: inner")},
        {"named", reported("nupp: already named")},
        {"table", reported("nupp: table: 0x%x+")},
        {"nil", reported("nupp: nil")},
        {"module", reported("nupp: module 'nupp.core.absentmodule' not found:\n.*")}
    }
}
-- The twins that run commands: the reference interpreter they run under is
-- built with LUA_USE_POSIX (see `posixreference`).
local POSIXTWINS = {
    ["catalog-call-arguments"] = true,
    ["catalog-process-execute"] = true,
    ["catalog-process-popen"] = true,
    ["catalog-process-exit"] = true,
    -- os.tmpname: mkstemp under /tmp, where the generic build calls tmpnam.
    ["catalog-os-files"] = true
}
local AUDITS = {
    {"fresh", "success"},
    {"nilValue", "success"},
    {"nested", "success"},
    {"nested", "budget0"},
    {"nested", "budget2"},
    {"nested", "budget4"},
    {"nested", "cancel"},
    {"modulePair", "budget1"}
}

local function quote(value)
    return "'" .. tostring(value):replace("'", "'\\''") .. "'"
end

SETUP.catalogtls = "cd " .. quote(ROOT) .. " && "
local evalChunks = OUT .. "/chunks/loadsource"
SETUP.loadsource = "NUPP_CORE_CHUNKS=" .. quote(OUT .. "/chunks") .. " "
if not STRESS.loadsource then
    SETUP.loadsource = SETUP.loadsource .. "NUPP_GUEST_EVAL_CHUNKS=" .. quote(evalChunks) .. " "
end
-- The corpus and index were prepared once before the shards started.
SETUP.yamlsuite = (
    "NUPP_YAML_SUITE=\"$(cat %s)\" NUPP_YAML_SUITE_INDEX=%s NUPP_YAML_SUITE_MANIFEST=%s "
):format(
    quote(OUT .. "/yamlsuite.directory"),
    quote(OUT .. "/yamlsuite.index"),
    quote(ROOT .. "/tests/stdlib/serde/yaml/suite-manifest.json")
)

-- Wall seconds by phase and by case, for the summary the run ends with.
local timing = {phase = "setup", case = "setup", phases = {}, cases = {}, reused = {}}

local function account(seconds)
    timing.phases[timing.phase] = (timing.phases[timing.phase] or 0) + seconds
    timing.cases[timing.case] = (timing.cases[timing.case] or 0) + seconds
end

local function shell(command)
    local began = os.time()
    local pipe = assert(io.popen(command .. " 2>&1; echo __exit__:$?"))
    local output = pipe:read("*a")
    pipe:close()
    account(os.time() - began)

    return tonumber(EXITPATTERN:find(output)?.:get(1)), (EXITPATTERN2:replace(output, ""))
end

local function read(path)
    local file = io.open(path, "rb")
    if not file then
        return nil
    end
    local bytes = file:read("*a")
    file:close()

    return bytes
end

local function write(path, bytes)
    local file = assert(io.open(path, "wb"))
    file:write(bytes)
    file:close()
end

-- The bridge and guard runs are independent processes: each is queued with
-- what checks its result and starts at once in a pool of NUPP_GUEST_JOBS,
-- while the next case is selected. Check completed jobs in queue order so
-- a stopped harness leaves receipts for the cases it finished.
local JOBS = math.tointeger(tonumber(os.getenv("NUPP_GUEST_JOBS") or "")) or 8
local queue = {}
local issued, checked = 0, 0
local pool = nil
-- Records a job the watchdog killed; set once `check` exists.
local jobTimedOut
-- NUPP_GUEST_JOB_TIMEOUT bounds each bridge and guard run, in seconds: one
-- that outlives it is killed with its whole process group and reported as
-- timed out, so a guest that spins fails its case instead of the run.
local JOB_TIMEOUT = math.tointeger(tonumber(os.getenv("NUPP_GUEST_JOB_TIMEOUT") or "")) or 0
local TIMED_OUT = "nupp guest job timed out after "
-- The job runs in a process group of its own, which is what a timeout kills.
local WATCHDOG = [[
my $limit = shift;
my $pid = fork;
die "fork: $!" unless defined $pid;
if ($pid == 0) { setpgrp(0, 0); exec "/bin/sh", @ARGV; exit 127 }
$SIG{ALRM} = sub { kill "KILL", -$pid; waitpid $pid, 0; print STDERR "\n]]
    .. TIMED_OUT
    .. [[${limit}s\n"; exit 124 };
alarm $limit;
waitpid $pid, 0;
exit($? & 127 ? 128 + ($? & 127) : $? >> 8);
]]

local function acceptReady()
    while checked < issued do
        local index = checked + 1
        local job = queue[index]
        if job.base then
            local status = read(job.base .. ".status") or ""
            local codematch = CODEPATTERN:find(status)
            local code, began, ended = codematch?.:get(1), codematch?.:get(2), codematch?.:get(3)
            if not code then
                return
            end
            timing.phase, timing.case = job.phase, job.case
            account(tonumber(ended) - tonumber(began))
            local printed = read(job.base .. ".out") or ""
            if job.limit > 0 and tonumber(code) == 124 and printed:has(TIMED_OUT) then
                jobTimedOut(job)
            else
                job.done(tonumber(code), printed)
            end
        else
            job.done()
        end
        queue[index] = nil
        checked = index
    end
end

local function defer(phase, command, done)
    if EMIT_ONLY then
        return
    end
    local directory = timing.jobs
    if pool == nil then
        os.execute("rm -rf " .. quote(directory) .. " && mkdir -p " .. quote(directory))
        os.execute("mkfifo " .. quote(directory .. "/queue"))
        os.execute(
            (
                "(xargs -P %d -n 1 sh < %s > %s 2>&1; echo $? > %s) < /dev/null > /dev/null 2>&1 &"
            ):format(
                JOBS,
                quote(directory .. "/queue"),
                quote(directory .. "/pool.log"),
                quote(directory .. "/pool.status")
            )
        )
        pool = {directory = directory, writer = assert(io.open(directory .. "/queue", "w"))}
    end
    local limit = BOUNDS[timing.case] or JOB_TIMEOUT
    issued = issued + 1
    local base = directory .. "/" .. issued
    queue[issued] = {base = base, phase = phase, case = timing.case, label = timing.label, done = done, limit = limit}
    if limit > 0 then
        write(base .. ".job", command .. "\n")
        command = ("perl -e %s %d %s"):format(quote(WATCHDOG), limit, quote(base .. ".job"))
    end
    local file = assert(io.open(base .. ".sh", "wb"))
    file:write(
        "began=$(date +%s)\n{ " .. command .. "\n} > " .. quote(
            base .. ".out"
        ) .. " 2>&1\n" .. "echo $? $began $(date +%s) > " .. quote(base .. ".status") .. "\n"
    )
    file:close()
    pool.writer:write(base .. ".sh\n")
    pool.writer:flush()
end

local function drain()
    if pool == nil then
        return
    end
    local directory = pool.directory
    pool.writer:close()
    pool = nil
    local began = os.time()
    local status
    repeat
        acceptReady()
        status = read(directory .. "/pool.status")
        if not status or status == "" then
            os.execute("sleep 0.2")
        end
    until status and status:sub(-1) == "\n"
    timing.phase, timing.case = "jobs wait", "jobs"
    account(os.time() - began)
    assert(status == "0\n", "job runner failed: " .. (read(directory .. "/pool.log") or ""))
    acceptReady()
    assert(checked == issued, "job status missing")
end

local function u64(value)
    local out = {}
    for at = 0, 7 do
        out[at + 1] = string.char((value >> (at * 8)) & 255)
    end

    return table.concat(out)
end

local function u32(value)
    return string.char(value & 255, (value >> 8) & 255, (value >> 16) & 255, (value >> 24) & 255)
end

local function get64(bytes, offset)
    local value = 0
    for at = 8, 1, -1 do
        value = (value << 8) | bytes:byte(offset + at)
    end

    return value
end

local function put(bytes, offset, encoded)
    return bytes:sub(1, offset) .. encoded .. bytes:sub(offset + #encoded + 1)
end

local function fromHex(text)
    return (text:gsub("..", function(pair)
        return string.char(tonumber(pair, 16))
    end))
end

local failures, checks = {}, 0

local function same(a, b)
    if type(a) ~= type(b) then
        return false
    elseif type(a) ~= "table" then
        return a == b
    end
    for key, value in pairs(a) do
        if not same(value, b[key]) then
            return false
        end
    end
    for key in pairs(b) do
        if a[key] == nil then
            return false
        end
    end

    return true
end

local function check(ok, label)
    checks = checks + 1
    if not ok then
        failures[#failures + 1] = label
        print("FAIL " .. label)
    end

    return ok
end

jobTimedOut = function(job)
    check(false, ("%s %s timed out after %ds"):format(job.label or job.case, job.phase, job.limit))
end

-- Keep corpus provisioning diagnostics separate from the guest's output.
local function prepareYamlSuite()
    local status, output = shell("sh " .. quote(ROOT .. "/scripts/toolchain") .. " yaml-test-suite")
    assert(status == 0, "YAML corpus provisioning failed: " .. output)
    local corpus = assert(CORPUSPATTERN:find(output)?.:get(1), "YAML corpus provisioning returned no path")
    local index = quote(OUT .. "/yamlsuite.index")
    status, output = shell(
        "(cd " .. quote(
            corpus
        )
        .. " && find . -name in.yaml "
        .. "| sed 's|^\\./||; s|/in\\.yaml$||' | grep -E '^[0-9A-Z]{4}(/[0-9]+)?$' | LC_ALL=C sort) > "
        .. index
        .. " && test -s "
        .. index
    )
    assert(status == 0, "YAML corpus indexing failed: " .. output)
    write(OUT .. "/yamlsuite.directory", corpus .. "\n")
end

-- The C bridge and its ABI/scratch guard, built once with its contract tests.
local function tools(selectedCases)
    -- Kernel FFI imports are artifact-relative. Stage the verified upstream
    -- sidecar before any jobs/shards start, with its notice.
    local provisionStatus, provisionOutput = shell("sh " .. quote(ROOT .. "/scripts/native-libraries") .. " libffi")
    assert(provisionStatus == 0, "libffi provisioning failed: " .. provisionOutput)
    local ffiPrefix = assert(CORPUSPATTERN:find(provisionOutput)?.:get(1), "libffi provisioning returned no path")
    local copyStatus, copyOutput = shell(
        "mkdir -p " .. quote(
            OUT .. "/lib"
        ) .. " " .. quote(
            OUT .. "/notices"
        ) .. " && cp -RP " .. quote(ffiPrefix .. "/notices/.") .. " " .. quote(OUT .. "/notices/")
    )
    assert(copyStatus == 0, "libffi notice staging failed: " .. copyOutput)
    local libraries = require("nupp.tools.build.libraries")
    local digest = require("nupp.compiler.project.fingerprint").contentDigest(true)
    local staged, _, problem = libraries.stage(
        ROOT,
        "build/core-guests",
        {
            libffi = {
                name = "libffi",
                reference = "@lib/libnuppffi",
                path = ffiPrefix .. "/lib/libnuppffi",
                dependencies = {}
            }
        },
        {"libffi"},
        {},
        digest
    )
    assert(staged, "libffi sidecar staging failed: " .. tostring(problem))
    local needsMarkdown = false
    for _, case in ipairs(selectedCases) do
        if case[1] == "cbridge" then
            -- Build once before jobs/shards start. Re-linking the same dylib
            -- in every job races readers against the linker's partial output.
            local library = OUT .. "/lib/libnuppbridgefixture.dylib"
            local status, output = shell(
                "mkdir -p " .. quote(
                    OUT .. "/lib"
                ) .. " && cc " .. FIXTURE_CFLAGS .. " -dynamiclib -o " .. quote(
                    library .. ".pending"
                ) .. " " .. quote(
                    TESTS .. "/bridgeffi.c"
                ) .. " && mv " .. quote(library .. ".pending") .. " " .. quote(library)
            )
            assert(status == 0, "artifact-relative fixture build failed: " .. output)
        elseif case[1] == "yamlsuite" then
            prepareYamlSuite()
        elseif MARKDOWN[case[1]] then
            needsMarkdown = true
        end
    end
    local override = os.getenv("NUPP_MARKDOWN_LIBRARY")
    if needsMarkdown and (not override or override == "") then
        local status, output = shell("sh " .. quote(ROOT .. "/scripts/toolchain") .. " cmark")
        assert(status == 0, "Markdown provider build failed: " .. output)
        local prefix = assert(CORPUSPATTERN:find(output)?.:get(1), "Markdown provider build returned no path")
        local filename = require("nupp.compiler.project.libraries").filename("nupp_markdown")
        local library = prefix .. (filename:sub(-4) == ".dll" and "/bin/" or "/lib/") .. filename
        local destination = OUT .. "/lib/" .. filename
        status, output = shell(
            "mkdir -p " .. quote(
                OUT .. "/lib"
            ) .. " && cp " .. quote(
                library
            ) .. " " .. quote(
                destination .. ".pending"
            ) .. " && mv " .. quote(destination .. ".pending") .. " " .. quote(destination)
        )
        assert(status == 0, "Markdown provider staging failed: " .. output)
    end
    -- Reuse the prebuilt tools already supported by child shards and units.
    local bridge, guard = os.getenv("NUPP_GUEST_BRIDGE"), os.getenv("NUPP_GUEST_GUARD")
    if bridge or guard then
        assert(bridge and guard, "prebuilt guest bridge and guard must be supplied together")
        return bridge, guard
    end
    local status, output = shell("sh " .. quote(ROOT .. "/scripts/core-bridge") .. " --test")
    assert(status == 0, "C bridge contract build failed: " .. output)
    local prefix = assert(CORPUSPATTERN:find(output)?.:get(1), "C bridge build returned no path")

    return prefix .. "/nupp-core", prefix .. "/nupp-core-guard"
end

-- Stage the module fixtures the guest builds check where the shared project
-- finds them, and the lifecycle audit module beside the audit build's.
local function stage()
    local fixtures = guestbuild.fixtures()
    for _, directory in ipairs({"core-guest-programs", "core-guest-audit"}) do
        local base = ROOT .. "/build/" .. directory
        os.execute(
            "mkdir -p " .. quote(base .. "/source/nupp/runtime/core") .. " " .. quote(base .. "/source/nupp/core")
        )
        if directory == "core-guest-audit" then
            write(base .. "/source/nupp/runtime/core/guestaudit.nupp", read(TESTS .. "/guest-lifecycle-audit.nupp"))
        end
        local directories = {}
        for _, fixture in ipairs(fixtures) do
            local path = base .. "/source/" .. fixture.module:replace(".", "/") .. ".nupp"
            local directory = assert(DIRECTORYPATTERN:find(path)?.:get(1))
            if not directories[directory] then
                os.execute("mkdir -p " .. quote(directory))
                directories[directory] = true
            end
            write(path, fixture.source)
            assert(read(path) == fixture.source, "staged guest source differs: " .. fixture.path)
        end
    end
end

-- The reference interpreter `lua` names, rebuilt from its own sources with
-- LUA_USE_POSIX (`make posix`) under OUT, once: the oracle's is built
-- generic, where popen raises and os.execute answers raw wait statuses.
local posixbuilt = {}

local function posixreference(lua)
    if posixbuilt[lua] then
        return posixbuilt[lua]
    end
    local source = assert(SOURCEPATTERN:find(lua)?.:get(1), "reference Lua is not a source tree's src/lua: " .. lua)
    local tree = OUT .. "/lua-posix"
    local built = tree .. "/src/lua"
    local version = OUT .. "/lua-posix.source"
    if read(version) ~= source or not read(built) then
        local status, output = shell(
            (
                "rm -rf %s && cp -R %s %s && cd %s/src && make clean > /dev/null && make posix"
            ):format(quote(tree), quote(source), quote(tree), quote(tree))
        )
        assert(status == 0, "POSIX reference Lua build failed: " .. output)
        write(version, source)
    end
    posixbuilt[lua] = built

    return built
end

-- Reference Lua 5.5 results for the numeric fixtures, as NaN-boxed words. A
-- sibling .lua file is a hand-written twin for fixtures Lua cannot parse.
local function oracle(lua, fixture)
    if POSIXTWINS[fixture] then
        lua = posixreference(lua)
    end
    local twin = read(TESTS .. "/" .. fixture .. ".lua")
    local source = twin
    if not source then
        local lines = {}
        for linematch2 in LINEPATTERN2:each((assert(read(TESTS .. "/" .. fixture .. ".nupp")))) do
            local line = linematch2.text
            if not line:startswith("module ") then
                line = LINEPATTERN5:replace(
                    LINEPATTERN4:replace(LINEPATTERN3:replace(line, "return "), "return "),
                    "local ${1} ="
                )
                lines[#lines + 1] = line
            end
        end
        source = table.concat(lines)
    end
    local program = OUT .. "/" .. fixture .. ".oracle.lua"
    write(
        program,
        -- On the twin's first line, so error positions keep their lines.
        "local ok, v = pcall(function() "
        .. source
        .. "\nend)\n"
        .. "if not ok then io.write('E', tostring(v))\n"
        .. "elseif math.type(v) == 'integer' then io.write('I', string.format('%d', v))\n"
        .. "else io.write('F', string.format('%016x', string.unpack('<I8', string.pack('<d', v)))) end\n"
    )
    local status, output = shell(GUEST_ENV .. quote(lua) .. " " .. quote(program))
    assert(status == 0, output)
    -- The result is written last, after whatever the fixture prints.
    local result = RESULTPATTERN:find(output)?.:get(1)
    local kind, value = result:sub(1, 1), result:sub(2)
    if kind == "E" then
        return "error"
    elseif kind == "I" then
        local number = math.tointeger(tonumber(value))
        if number < -(1 << 47) or number >= (1 << 47) then
            return "integer"
        end
        return 0x7FFF000000000000 | (number & 0xFFFFFFFFFFFF)
    end
    -- In two halves: past 2^63 the VM's tonumber with a base answers a
    -- float, where Lua wraps.
    local high, low = tonumber(value:sub(1, 8), 16), tonumber(value:sub(9, 16), 16)
    assert(kind == "F" and high and low, ("%s: unexpected reference output %q"):format(fixture, output))
    local bits = (high << 32) | low
    if bits & 0x7FF0000000000000 == 0x7FF0000000000000 and bits & 0xFFFFFFFFFFFFF ~= 0 then
        return 0x7FF8000000000000
    end

    return bits
end

-- Share repeated code only while a selection still holds the words.
local codes = setmetatable({}, {__mode = "k"})

local function bundleOf(selected, scratch)
    local bundle = require("nupp.core.transportbundle")
    local code = codes[selected.words]
    if code == nil then
        code = bundle.wordBytes(selected.words)
        codes[selected.words] = code
    end
    local data = selected.data
    assert(#data == selected.dataBytes, "data extent")

    return bundle.encode("aarch64", selected.entry, code, data, scratch, 1), #code, data
end

-- Both transports run the wide integer fallback from the same checked
-- program. A refused immediate multiplication creates no object. Its wide
-- fallback creates one box at the original Mul site.
local function allocationProfile(printed, label)
    local rows = {}
    local total, fallback = 0, 0
    local mul = require("nupp.compiler.vm.corebytecode").describe("Mul").id
    for numbersmatch in NUMBERSPATTERN:each(printed) do
        local numbers, encoded = numbersmatch:get(1), numbersmatch:get(2)
        local fields = {}
        for numbermatch in DIGITSPATTERN:each(numbers) do
            local number = numbermatch.text
            fields[#fields + 1] = tonumber(number)
        end
        if check(#fields == 9, label .. " profile row shape") then
            local owner, body, _, opcode, line, kind, objects, requested, rounded = table.unpack(fields)
            rows[#rows + 1] = numbers .. " " .. encoded
            total = total + objects
            if opcode == mul and line == 6 and kind == 12 then
                local source = encoded ~= "-" and fromHex(encoded) or ""
                check(
                    owner == body and source:endswith("catalogintegerswide.nupp"),
                    label .. " wide allocation identifies its function, body, and source"
                )
                check(requested == 32 and rounded == 32, label .. " wide allocation byte counts")
                fallback = fallback + objects
            end
        end
    end
    local outside = tonumber(OUTSIDEPATTERN:find(printed)?.:get(1))
    local expected = tonumber(EXPECTEDPATTERN:find(printed)?.:get(1))
    check(#rows > 0 and fallback == 1, label .. " one box for the wide multiplication fallback")
    check(printed:has("gc dropped 0\n"), label .. " no dropped allocation sites")
    check(outside ~= nil and outside + total == expected, label .. " allocations reconcile with the heap total")
    table.sort(rows)

    return table.concat(rows, "\n")
end

-- The generated case: six blocks of a hundred local functions, each
-- calling the one before it and adding its own number, so the program has
-- six hundred functions and the sum of 1 to 600 (180300) for its result.
local function functionsmany()
    local lines = {"module nupp.core.catalogfunctionsmany", "", "local total = 0"}
    for block = 0, 5 do
        lines[#lines + 1] = "do"
        for k = 1, 100 do
            local number = block * 100 + k
            local inner = k == 1 and "x" or ("f" .. (k - 1) .. "(x)")
            lines[
                #lines + 1
            ] = (
                "    local function f%d(x: integer): integer\n        return %s + %d\n    end"
            ):format(k, inner, number)
        end
        lines[#lines + 1] = "    total = total + f100(0)"
        lines[#lines + 1] = "end"
    end
    lines[#lines + 1] = "export const result = total"
    os.execute("mkdir -p " .. quote(OUT .. "/generated"))
    write(OUT .. "/generated/functionsmany.nupp", table.concat(lines, "\n") .. "\n")
end

-- The generated modules case: main requires 260 modules, each a chain of
-- sixteen functions its chunk calls into, so the chunks' depths sum to
-- 4,421 frames while no stack is deeper than 18 (main, a chunk and its
-- chain). Nothing in it calls back or recurses, so its catalog's frame
-- depth is that bound. Each source is staged where the guest project reads
-- it as well.
-- Its modules set their values with `export =`: an export table is published
-- through a library call, which the depth bound must assume may call back,
-- so named exports would bound its frames at the recursion limit instead.
local MANY_DEPTH = 18

local function modulesmany()
    local staged = ROOT .. "/build/core-guest-programs/source/nupp/core"
    os.execute("mkdir -p " .. quote(OUT .. "/generated") .. " " .. quote(staged))
    local main = {"module nupp.core.catalogmodulesmany", "", "-- Every generated module, required as main starts."}
    local names = guestbuild.modules("modulesmany")
    for index, name in ipairs(names) do
        local lines = {
            "module nupp.core.catalog" .. name,
            "",
            ("-- Generated module %d of %d, a chain of sixteen calls."):format(index, #names),
            "-- Each passes its argument on: a call of known answer is no call at all.",
            "local function f1(answer: boolean): boolean",
            "    return answer",
            "end"
        }
        for k = 2, 16 do
            lines[
                #lines + 1
            ] = ("local function f%d(answer: boolean): boolean\n    return f%d(answer)\nend"):format(k, k - 1)
        end
        lines[#lines + 1] = "export = f16(true)"
        local text = table.concat(lines, "\n") .. "\n"
        write(OUT .. "/generated/" .. name .. ".nupp", text)
        write(staged .. "/catalog" .. name .. ".nupp", text)
    end
    -- More modules than a chunk may have locals, so none is kept in one.
    main[#main + 1] = "local all = true"
    for _, name in ipairs(names) do
        main[#main + 1] = ("if not require(\"nupp.core.catalog%s\") then\n    all = false\nend"):format(name)
    end
    main[#main + 1] = "export = all"
    local text = table.concat(main, "\n") .. "\n"
    write(OUT .. "/generated/modulesmany.nupp", text)
    write(staged .. "/catalogmodulesmany.nupp", text)
end

-- Loads the producer and the guest build on first need, and prepares what
-- their builds read: the generated cases and the staged sources. A shard's
-- parent prepared them before it started the shard.
local function compiler()
    if producer == nil then
        guestbuild = require("nupp.core.guestbuild")
        producer = require("nupp.core.guestprogramproducer")
        if not os.getenv("NUPP_GUEST_SHARD") then
            functionsmany()
            modulesmany()
            stage()
        end
    end

    return producer, guestbuild
end

-- The digest of the compiler and runtime sources a kept chunk was
-- compiled by, once per run.
local compiledBy

-- Compiles the Lua source at `path` under the checkout to the chunk its
-- case's loadfile finds (nupp.runtime.chunkfiles), unless the one kept is
-- of the same text and was compiled by the same sources (`.by` beside it).
local function sourceChunk(path, display)
    local chunkfiles = require("nupp.runtime.chunkfiles")
    local text = read(ROOT .. "/" .. path)
    local kept = OUT .. "/chunks/" .. (display and text and chunkfiles.textname(text) or chunkfiles.name(path))
    local held = read(kept)
    compiledBy = compiledBy or assert(sharedcache.treeDigest(ROOT, {"src"}))

    local function heldas(header)
        return held ~= nil and held:sub(1, #header) == header
    end

    if text == nil
        or (heldas(chunkfiles.contents(text, "")) or heldas(chunkfiles.refusedcontents(text, "")))
        and read(kept .. ".by") == compiledBy
    then
        return
    end
    os.execute("mkdir -p " .. quote(OUT .. "/chunks"))
    local _, build = compiler()
    local began = os.time()
    local contents, problem = build.sourceChunk(path, display)
    print(("compiled %s in %ds%s"):format(path, os.time() - began, contents and "" or ": " .. tostring(problem)))
    -- A refusal is kept too, so the core does not compile the text again.
    write(kept, contents or chunkfiles.refusedcontents(text, tostring(problem)))
    write(kept .. ".by", compiledBy)
end

-- Prepare the same named chunks for both guest modes. Each sandboxed chunk
-- is compiled with the policy it would get from load with an environment.
local function prepareSourceLoads()
    local project = OUT .. "/loadsource-check"
    local modules = project .. "/src/nupp/core"
    local status, output = shell("mkdir -p " .. quote(evalChunks) .. " " .. quote(modules))
    assert(status == 0, output)

    -- Exercise source compilation through the installed core once, before
    -- both bridge modes check the resulting chunks with their own heaps.
    -- The scratch project under build/core-guests/loadsource-check also
    -- needs the checkout's declarations for nupp.runtime.luaload.
    write(project .. "/nupp.lua", 'return {include = {"src", "../../../src"}}\n')
    write(modules .. "/catalogloadsource.nupp", assert(read(TESTS .. "/catalog-load-source.nupp")))
    write(modules .. "/catalogloadhelper.nupp", assert(read(TESTS .. "/catalog-load-helper.nupp")))
    write(
        modules .. "/loadsourcecheck.nupp",
        [[module nupp.core.loadsourcecheck
const fixture = require("nupp.core.catalogloadsource")
assert(fixture.result == 0xFFFFFF, tostring(fixture.result))
]]
    )
    local checkout = "NUPP_COMPILER_ROOT=" .. quote(ROOT) .. " "
    status, output = shell(
        "cd " .. quote(
            project
        ) .. " && unset NUPP_GUEST_EVAL_CHUNKS NUPP_CORE_CHUNKS && " .. checkout .. quote(
            ROOT .. "/bin/nupp"
        ) .. " run src/nupp/core/loadsourcecheck.nupp"
    )
    assert(status == 0, "source loader checks failed: " .. output)

    local sources = assert(dofile(TESTS .. "/catalog-load-source.lua"))
    local compiler = require("nupp.compiler.vm.corechunk")
    for name, source in pairs(sources) do
        local chunk, problem = compiler.compile(source.text, name, "=" .. name, source.sandboxed == true)
        assert(chunk, problem)
        write(evalChunks .. "/" .. name .. ".chunk", chunk)
    end
end

-- Runs the cases in NUPP_GUEST_SHARDS processes at once (default 4), each
-- selecting and running its share: selection is one process's work, so
-- shards are what spread it. Cases are dealt by what they cost last run; the
-- audited cases go to the first shard, which alone runs the audits. Answers
-- false when the cases are run here instead.
local function shards(selectedCases, bridge, guard)
    local count = math.tointeger(tonumber(os.getenv("NUPP_GUEST_SHARDS") or "")) or 4
    count = math.min(count, #selectedCases // 4)
    if count < 2 then
        return false
    end
    local cost = {}
    local listing = io.popen("cat " .. quote(OUT) .. "/costs/* 2>/dev/null")
    if listing then
        for line in listing:lines() do
            local namematch = NAMEPATTERN:find(line)
            local name, seconds = namematch?.:get(1), namematch?.:get(2)
            if name then
                cost[name] = (cost[name] or 0) + tonumber(seconds)
            end
        end
        listing:close()
    end
    local audited = {}
    for _, item in ipairs(AUDITS) do
        audited[item[1]] = true
    end
    local names = {}
    for index, case in ipairs(selectedCases) do
        names[index] = case[1]
    end
    local members = shardplan.plan(names, cost, audited, count)
    count = #members
    if count < 2 then
        return false
    end
    os.execute("rm -f " .. quote(OUT) .. "/costs/*")
    -- The shards build from what this process prepares.
    compiler()
    local commands = {}
    for index = 1, count do
        local log = ("%s/shard-%d.log"):format(OUT, index)
        commands[
            index
        ] = (
            "NUPP_GUEST_SHARD=%d/%d NUPP_GUEST_AUDITS=%s NUPP_GUEST_BRIDGE=%s NUPP_GUEST_GUARD=%s NUPP_GUEST_JOBS=%d %s run run.lua %s > %s 2>&1 &"
        ):format(
            index,
            count,
            index == 1 and "1" or "0",
            quote(bridge),
            quote(guard),
            JOBS // count + 1,
            quote(ROOT .. "/bin/nupp"),
            table.concat(members[index], " "),
            quote(log)
        )
    end
    local started = os.time()
    shell("cd " .. quote(HERE) .. " && " .. table.concat(commands, "\n") .. "\nwait")
    local total, failed = checks, #failures
    for index = 1, count do
        local log = read(("%s/shard-%d.log"):format(OUT, index)) or ""
        local donematch = DONEPATTERN:find(log)
        local done, bad = donematch?.:get(1), donematch?.:get(2)
        for linematch3 in LINEPATTERN:each(log) do
            local line = linematch3.text
            if line:startswith("FAIL ") or line:startswith("RESULT ") or line:startswith("COST ") then
                print(line)
            end
        end
        if done then
            total, failed = total + tonumber(done), failed + tonumber(bad)
            print(("shard %d: %d cases, %s checks, %s failed"):format(index, #members[index], done, bad))
        else
            failed = failed + 1
            print(("FAIL shard %d stopped before its result:\n%s"):format(index, log))
        end
    end
    print(("%d checks, %d failed, %ds in %d shards"):format(total, failed, os.time() - started, count))
    os.exit(failed == 0 and 0 or 1)
end

local httpServer, httpPortFile

local function startHttpFixture()
    httpPortFile = os.tmpname()
    httpServer = assert(
        io.popen({"node", ROOT .. "/tests/fixtures/http_server.mjs", httpPortFile}, {
            stdin = "null",
            stdout = "null",
            stderr = "null"
        })
    )
    local deadline = os.monotonic() + 5000
    local clock = require("nupp.vm.clock")
    repeat
        local port = math.tointeger(tonumber(read(httpPortFile)) or 0)
        if port and port > 0 and port <= 65535 then
            SETUP.cataloghttpcurl = "NUPP_HTTP_PORT=" .. port .. " "
            return
        end
        assert(httpServer:isrunning(), "HTTP loopback fixture exited before publishing its port")
        clock.sleep(10)
    until os.monotonic() >= deadline
    error("HTTP loopback fixture did not publish its port")
end

local function main()
    local host = os.info()
    local hasHttp = host.arch == "aarch64" and (host.platform == "macos" or host.platform == "linux")
    EXPLICIT.cataloghttpcurl = host.platform == "linux"
    -- `run.lua --list` names every case, whether the default run includes
    -- it, and any workload-specific watchdog for acceptance.nupp.
    if arg[1] == "--list" then
        for _, case in ipairs(CASES) do
            if case[1] ~= "cataloghttpcurl" or hasHttp then
                local name = case[1]
                print(("case %s %s %d"):format(name, EXPLICIT[name] and "explicit" or "default", BOUNDS[name] or 0))
            end
        end
        return
    end
    os.execute("mkdir -p " .. quote(OUT))
    -- Its parent wrote the generated case a shard reads.
    if not os.getenv("NUPP_GUEST_SHARD") then
        -- The directory the io cases write their files in, afresh.
        os.execute("rm -rf " .. quote(OUT .. "/temp") .. " && mkdir -p " .. quote(OUT .. "/temp"))
    end
    -- The cases named, in the order named, or every case.
    local selectedCases = {}
    if #arg == 0 then
        for _, case in ipairs(CASES) do
            if not EXPLICIT[case[1]] and (case[1] ~= "cataloghttpcurl" or hasHttp) then
                selectedCases[#selectedCases + 1] = case
            end
        end
    end
    local selectedProcessLines = false
    for _, name in ipairs(arg) do
        local caseName = name == "processreuse" and "processlines" or name
        assert(name ~= "cataloghttpcurl" or hasHttp, "cataloghttpcurl requires the macOS or Linux ARM64 core")
        local matched = false
        for _, case in ipairs(CASES) do
            if case[1] == caseName then
                -- The old selector runs the combined fixture once.
                if caseName ~= "processlines" or not selectedProcessLines then
                    selectedCases[#selectedCases + 1] = case
                    selectedProcessLines = selectedProcessLines or caseName == "processlines"
                end
                matched = true
            end
        end
        assert(matched, "unknown core guest selection: " .. tostring(name))
    end
    assert(#selectedCases > 0, "empty core guest selection")
    -- A shard runs the cases it is given with the tools and sources its
    -- parent prepared (see `shards`).
    local shard = os.getenv("NUPP_GUEST_SHARD")
    local lua = os.getenv("NUPP_LUA_REFERENCE")
    if lua and not shard then
        timing.phase = "oracle"
        for name, fixture in pairs(NUMERIC) do
            local observed = oracle(lua, fixture)
            local expected
            for _, case in ipairs(CASES) do
                if case[1] == name then
                    expected = case[2]
                end
            end
            if name == "numericModZero" then
                check(observed == "error", "oracle " .. name .. " raises")
            elseif name == "numericOverflow" then
                check(observed == "integer", "oracle " .. name .. " leaves the immediate range")
            else
                check(observed == expected, ("oracle %s: %s"):format(name, tostring(observed)))
            end
        end
        -- The twins that end through os.exit: their status and output.
        for name, fixture in pairs(EXITTWINS) do
            local status, printed = shell(
                GUEST_ENV .. quote(posixreference(lua)) .. " " .. quote(TESTS .. "/" .. fixture .. ".lua")
            )
            check(status == EXITS[name], ("oracle %s status %s"):format(name, tostring(status)))
            check(printedAs(name, printed), "oracle " .. name .. " printed output")
        end
    end
    -- Library names and texts share one id space in guesttexts: an id two
    -- of them claim prints the one in place of the other.
    local claimed = {}
    for namematch2 in NAMEPATTERN2:each(shard and "" or read(ROOT .. "/src/nupp/runtime/core/guesttexts.nupp")) do
        local name, id = namematch2:get(1), namematch2:get(2)
        check(claimed[id] == nil, ("text id %s is both %s and %s"):format(id, tostring(claimed[id]), name))
        claimed[id] = name
    end
    local bridge, guard = os.getenv("NUPP_GUEST_BRIDGE"), os.getenv("NUPP_GUEST_GUARD")
    if not shard then
        timing.phase = "tools"
        bridge, guard = tools(selectedCases)
        if shards(selectedCases, bridge, guard) then
            return
        end
    end

    if not EMIT_ONLY then
        for _, case in ipairs(selectedCases) do
            if case[1] == "cataloghttpcurl" then
                startHttpFixture()
                break
            end
        end
    end
    if not EMIT_ONLY and not STRESS.loadsource then
        for _, case in ipairs(selectedCases) do
            if case[1] == "loadsource" then
                prepareSourceLoads()
                break
            end
        end
    end
    local started = os.time()
    timing.jobs = OUT .. "/jobs" .. (shard and "-" .. DIGITPATTERN:find(shard)?.:get(1) or "")
    -- Each case is selected as its turn comes, while the runs queued for
    -- the cases before it go on.
    local selectedSeconds = 0
    local kept = 0

    local function selection(name, mode)
        local began = os.time()
        timing.phase, timing.case = "select", name
        local parts = {name, mode, tostring(SCRATCH), "units"}
        -- A case whose program is a checkout source outside the trees the
        -- store keys every selection by keys it by its own tree too.
        if ROOTED[name] then
            parts[#parts + 1] = assert(sharedcache.treeDigest(ROOT, {ROOTED[name]}))
        end
        local target = coretarget.capture()
        local selected, version = selectioncache.lookup(ROOT, parts, target)
        if selected and type(version) == "table" and math.type(version.version) == "integer" then
            version = version.version
            kept = kept + 1
            timing.reused[name] = true
        else
            compiler()
            selected = producer.selectUnits(
                name,
                mode,
                tostring(SCRATCH),
                sharedcache.directory("kernels"),
                nil,
                target
            )
            version = guestbuild.version(name)
            selectioncache.keep(ROOT, parts, selected, {version = version}, target)
        end
        account(os.time() - began)
        selectedSeconds = selectedSeconds + os.time() - began

        return selected, version
    end

    local empty = OUT .. "/empty.bin"
    write(empty, "")

    -- Queues a bridge run; `after` gets what it printed, its output and
    -- errors together.
    local function bridgeRun(label, bundle, input, output, expectedStatus, environment, after, runtime)
        local kind = KINDPATTERN:find(label)?.:get(1) or "bridge"
        local phase = label:startswith("audit") and "audit bridge" or ("bridge " .. kind)
        local arguments = ARGUMENTS[ARGUMENTSPATTERN:find(label)?.:get(1)]
        defer(
            phase,
            (
                SETUP[ARGUMENTSPATTERN:find(label)?.:get(1)] or ""
            ) .. (
                environment or GUEST_ENV
            ) .. (
                "%s %s %s %s"
            ):format(
                quote(runtime or bridge),
                quote(bundle),
                quote(input),
                quote(output)
            ) .. (arguments and " " .. arguments or ""),
            function(status, printed)
                check((status == 0) == (expectedStatus == 0), label .. " bridge status")
                if after then
                    after(printed)
                end
            end
        )
    end

    local function allocationChecks(label, bundleBytes, expected)
        local runtime = os.getenv("NUPP_CORE_RUNTIME")
        local options = GUEST_ENV .. "NUPP_ALLOCATION_SITES=1 NUPP_ALLOCATION_STATS=0 "
        local first

        -- The guest receives the bundle filename as arg[0]. Use the same
        -- relative filename for both transports so its allocation is equal.
        local function prepare(backend, contents)
            local directory = OUT .. "/" .. label .. "-allocation-" .. backend
            local status, problem = shell("mkdir -p " .. quote(directory))
            assert(status == 0, problem)
            write(directory .. "/program.bundle", contents)

            return "cd " .. quote(directory) .. " && "
        end

        local function trace(backend, location)
            local output = OUT .. "/" .. label .. "-allocation-sites-" .. backend .. ".out"
            bridgeRun(
                label .. " allocations " .. backend,
                "program.bundle",
                empty,
                output,
                0,
                location .. options,
                function(printed)
                    check(
                        read(output) == expected,
                        label .. " " .. backend .. " allocations leave the result unchanged"
                    )
                    local rows = allocationProfile(printed, label .. " " .. backend)
                    if first then
                        check(first == rows, label .. " identical allocation sites on the two runtimes")
                    else
                        first = rows
                    end
                end,
                runtime
            )
        end

        trace("native", prepare("aarch64", bundleBytes))
        if runtime then
            local catalog = prepare("catalog", require("nupp.core.transportbundle").promoteBootstrap(bundleBytes))
            trace("catalog", catalog)
            local output = OUT .. "/" .. label .. "-kind-stats.out"
            bridgeRun(
                label .. " allocation kinds",
                "program.bundle",
                empty,
                output,
                0,
                catalog .. GUEST_ENV .. "NUPP_ALLOCATION_SITES=0 NUPP_ALLOCATION_STATS=1 ",
                function(printed)
                    check(read(output) == expected, label .. " kind counts leave the result unchanged")
                    check(
                        printed:has("gc obj12cnt ") and not printed:has("allocsite "),
                        label .. " kind-only mode emits its existing counts"
                    )
                end,
                runtime
            )
        end
    end

    local guardPassed = "1 passed; 0 failed; 0 ignored;"

    local function guarded(label, bundle, input, highWater, expectedPath, status, after)
        if QUICK or HEAVY[ARGUMENTSPATTERN:find(label)?.:get(1)] then
            return
        end
        local env = (
            SETUP[ARGUMENTSPATTERN:find(label)?.:get(1)] or ""
        ) .. GUEST_ENV .. (
            "CORE_TEST_BUNDLE=%s CORE_TEST_INPUT=%s CORE_TEST_HIGH_WATER=%d "
        ):format(quote(bundle), quote(input), highWater)
        local arguments = ARGUMENTS[ARGUMENTSPATTERN:find(label)?.:get(1)]
        if arguments then
            env = env .. "CORE_TEST_ARGUMENTS=" .. quote(arguments) .. " "
        end
        local test = "abi::generated_entry_preserves_c_abi_and_output"
        if status then
            env = env .. "CORE_TEST_STATUS=" .. status .. " "
            test = "abi::generated_entry_returns_requested_status"
        else
            env = env .. "CORE_TEST_EXPECTED=" .. quote(expectedPath) .. " "
        end
        local phase = label:startswith("audit") and "audit guard" or "guard"
        defer(phase, env .. quote(guard) .. " --ignored --exact " .. test .. " --test-threads=1", function(_, output)
            if check(output:has(guardPassed), label .. " guard") and after then
                local summary = guardPassed .. "\n"
                if check(output:sub(-#summary) == summary, label .. " guard summary") then
                    after(output:sub(1, -#summary - 1))
                end
            end
        end)
    end

    local sentinel = "refused guest operation left output unchanged"

    local function refuses(label, bundle, input)
        if QUICK then
            return
        end
        local output = OUT .. "/" .. label .. ".out"
        write(output, sentinel)
        bridgeRun(label, bundle, input, output, 1, nil, function()
            check(read(output) == sentinel, label .. " published nothing")
        end)
    end

    -- Raw admission: the rawadmission program's catalog altered past what
    -- the core admits, each refused before entry (status 1) and publishing
    -- nothing. Its register windows, the functions its calls and closure
    -- name, and the signatures its records and call site name.
    local function rawAdmission(label, selected, bundleBytes, codeBytes, data, highWater)
        local word, record, site = 8, 15, 11
        local owners, records = get64(data, 2 * word), get64(data, 4 * word)
        local signatures, contracts = get64(data, 6 * word), get64(data, 7 * word)
        local sites = get64(data, 8 * word)
        local prefix = bundleBytes:sub(1, 72 + codeBytes)

        local function recordAt(id, field)
            return records + (id * record + field) * word
        end

        -- The first instruction `wanted` accepts: its function, pc and offset.
        local function find(wanted)
            for index, body in ipairs(selected.programs) do
                for pc, instruction in ipairs(body.instructions) do
                    if wanted(instruction) then
                        return index - 1, pc - 1, selected.catalogOffsets.code[index] + (pc - 1) * 16
                    end
                end
            end
        end

        local caller, callPc, callAt = find(function(instruction)
            return instruction[1] == "CallK" and instruction[2] ~= 0xffffffff and instruction[5] == 3
        end)
        local returner, _, returnAt = find(function(instruction)
            return instruction[1] == "RetN" and instruction[3] == 2
        end)
        local closer, _, closureAt = find(function(instruction)
            return instruction[1] == "NewClosure" and instruction[5] == 1
        end)
        if not check(caller and returner and closer, label .. " raw admission shapes") then
            return
        end
        local siteAt
        for index = 0, sites - 1 do
            local at = contracts + index * site * word
            if get64(data, at + word) == caller and get64(data, at + 2 * word) == callPc then
                siteAt = at
            end
        end
        if not check(siteAt ~= nil, label .. " raw admission call site") then
            return
        end
        local callee = get64(data, callAt + 8)
        local callerValues = get64(data, recordAt(caller, 7))

        local function refused(suffix, ...)
            local altered = data
            local edits = {...}
            for index = 1, #edits, 2 do
                altered = put(altered, edits[index], edits[index + 1])
            end
            local path = OUT .. "/" .. label .. "-raw-" .. suffix .. ".bundle"
            write(path, prefix .. altered)
            guarded(label .. " raw " .. suffix, path, empty, highWater, nil, 1)
            refuses(label .. "-raw-" .. suffix, path, empty)
        end

        -- Register windows: a call staged past its frame, with too many
        -- arguments, or its site's window past the frame; results returned
        -- from past it; and a frame too small for its registers.
        refused("call-base", callAt + 1, string.char(callerValues - 1, callerValues - 1))
        refused("call-arguments", callAt + 3, string.char(64))
        refused("site-arguments", siteAt + 6 * word, u64(callerValues))
        refused("return-window", returnAt + 1, string.char(get64(data, recordAt(returner, 7)) - 1))
        refused("return-count", returnAt + 2, string.char(17))
        -- Ids an earlier format gave to a jump table, a window of results, a
        -- return of nothing, a protected call and a vector store.
        for _, id in ipairs({12, 35, 57, 90, 164}) do
            refused("retired-" .. id, returnAt, string.char(id))
        end
        refused("frame-values", recordAt(caller, 7), u64(1))
        -- Functions: a call past the catalog or to an initializer, a closure
        -- of a function not nested in its maker, a parent past the catalog,
        -- and an entry past it.
        refused("call-past", callAt + 8, u64(owners), siteAt + 4 * word, u64(owners))
        refused("call-initializer", callAt + 8, u64(0), siteAt + 4 * word, u64(0))
        refused("call-hint", callAt + 8, u64(callee == 0 and 1 or 0))
        refused("closure-foreign", closureAt + 8, u64(caller == closer and returner or caller))
        refused("closure-past", closureAt + 8, u64(owners))
        refused("parent-past", recordAt(callee, 1), u64(owners + 1))
        refused("entry-past", 3 * word, u64(owners))
        -- Signatures: a record's and a call site's past the table, and a site
        -- whose signature is not its callee's.
        local signature = get64(data, recordAt(callee, 3))
        refused("record-signature", recordAt(callee, 3), u64(signatures))
        refused("site-signature-past", siteAt + 5 * word, u64(signatures))
        refused("site-signature", siteAt + 5 * word, u64(signature == 0 and 1 or 0))
    end

    -- Queue each lifecycle audit with its primary case before publishing its result.
    local function audit(name, mode, expectedWord, primary)
        if QUICK or EMIT_ONLY or os.getenv("NUPP_GUEST_AUDITS") == "0" then
            return
        end
        for _, item in ipairs(AUDITS) do
            if item[1] == name then
                local scenario = item[2]
                local label = ("audit-%s-%s-%s"):format(name, mode, scenario)
                timing.case, timing.phase, timing.label = "audit " .. name, "audit select", label
                local began = os.time()
                compiler()
                local selected = producer.selectUnits(
                    name,
                    mode,
                    tostring(SCRATCH),
                    sharedcache.directory("kernels"),
                    scenario
                )
                account(os.time() - began)
                check(same(selected.programs, primary.programs), label .. " stream unchanged")
                check(same(selected.dispatch, primary.dispatch), label .. " dispatch unchanged")
                local highWater = selected.spillOffset + selected.callBytes
                local bundleBytes = bundleOf(selected, selected.scratchBytes)
                local bundle = OUT .. "/" .. label .. ".bundle"
                write(bundle, bundleBytes)
                if scenario == "success" then
                    local expected = OUT .. "/" .. label .. ".expected"
                    write(expected, u64(expectedWord))
                    local output = OUT .. "/" .. label .. ".out"
                    os.remove(output)
                    bridgeRun(label, bundle, empty, output, 0, nil, function()
                        check(read(output) == u64(expectedWord), label .. " result")
                    end)
                    guarded(label, bundle, empty, highWater, expected)
                else
                    local budgets = {
                        budget0 = {0, 0},
                        budget1 = {1, 0},
                        budget2 = {2, 0},
                        budget4 = {4, 0},
                        cancel = {0, 1}
                    }
                    local input = OUT .. "/" .. label .. ".bin"
                    write(input, u64(budgets[scenario][1]) .. u64(budgets[scenario][2]))
                    local status = scenario == "cancel" and 3 or 2
                    check(selected.audit.expectedStatus == status, label .. " expected status")
                    guarded(label, bundle, input, highWater, nil, status)
                end
            end
        end
    end

    for _, case in ipairs(selectedCases) do
        local name, expectedWord = case[1], case[2]
        local normal
        if REFUSED[name] then
            timing.case, timing.phase = name, "select"
            local began = os.time()
            compiler()
            local compiled, problem = pcall(guestbuild.program, name)
            account(os.time() - began)
            check(
                not compiled and tostring(problem):find(REFUSED[name]) ~= nil,
                name .. " refusal: " .. tostring(problem)
            )
        elseif #MODES == 1 and MODES[1] == "spill" then
            local chosen, selected = pcall(selection, name, "normal")
            if check(chosen, name .. "-spill could not select its normal reference") then
                normal = selected
            end
        end
        for _, mode in ipairs(REFUSED[name] and {} or MODES) do
            local label = name .. "-" .. mode
            timing.case, timing.label = name, label
            -- A program that does not compile fails its own case, with what
            -- the guest build's inventory says keeps it from compiling, and
            -- the run goes on to the next.
            local chosen, selected, profile = pcall(selection, name, mode)
            if not chosen then
                check(false, ("%s selection: %s"):format(label, MAINPATTERN:find(tostring(selected))?.text))
                if mode == MODES[1] then
                    local listed, refusals = pcall(function()
                        compiler()
                        return guestbuild.inventory(name)
                    end)
                    if listed then
                        for _, owner in ipairs(refusals.owners or {}) do
                            check(
                                false,
                                (
                                    "%s refused %s: %s"
                                ):format(label, owner.owner, MAINPATTERN:find(tostring(owner.problem))?.text)
                            )
                        end
                    end
                end
                goto nextmode
            end
            check(selected.caseName == name and selected.mode == mode, label .. " identity")
            -- The binary chunks it loads, where it reads them.
            for _, chunk in ipairs(selected.chunks or {}) do
                write(OUT .. "/temp/" .. chunk.name .. ".chunk", chunk.bytes)
            end
            for _, source in ipairs(SOURCES[name] or {}) do
                sourceChunk(source)
            end
            for _, source in ipairs(TEXT_SOURCES[name] or {}) do
                sourceChunk(source[1], source[2])
            end
            -- A normal program that did not compile has failed already.
            if mode == "normal" then
                normal = selected
            elseif mode == "spill" and normal then
                check(same(selected.programs, normal.programs), label .. " stream independent of mode")
                for _, item in ipairs(selected.metrics) do
                    check(item.integerRegisters == 0 and item.floatRegisters == 0, label .. " spills everything")
                end
            end
            local highWater = selected.spillOffset + selected.callBytes
            check(highWater <= SCRATCH, label .. " high water")
            local bundleBytes, codeBytes, data = bundleOf(selected, SCRATCH)
            local version = get64(data, 0)
            -- The profile version from v3; before it one module is descriptor v1.
            local modules = (name == "modulePair" or name == "moduleTriple") and 2 or 1
            check(version == (profile >= 3 and profile or modules), label .. " descriptor version")
            local bundle = OUT .. "/" .. label .. ".bundle"
            write(bundle, bundleBytes)
            if EMIT_ONLY then
                print("emitted " .. bundle)
            end
            -- Each in every collection mode the case runs in.
            local modes = {{"", empty}}
            if RAISES[name] and STRESSED and STRESS[name] then
                local stress = OUT .. "/" .. label .. "-raises-stress.bin"
                write(stress, u64(-1) .. u64(0) .. u64(1))
                local stepped = OUT .. "/" .. label .. "-raises-interleaved.bin"
                write(stepped, u64(-1) .. u64(0) .. u64(2))
                modes[#modes + 1] = {" stress", stress}
                modes[#modes + 1] = {" interleaved", stepped}
            end
            for index, raise in ipairs(RAISES[name] or {}) do
                for _, run in ipairs(modes) do
                    local output = OUT .. "/" .. label .. "-raises" .. index .. run[1]:replace(" ", "-") .. ".out"
                    local raised = ("%s%s raises (%s)"):format(label, run[1], raise[1])
                    write(output, sentinel)
                    defer(
                        "bridge raise",
                        (
                            SETUP[name] or ""
                        ) .. GUEST_ENV .. (
                            "%s %s %s %s %s"
                        ):format(quote(bridge), quote(bundle), quote(run[2]), quote(output), raise[1]),
                        function(status, printed)
                            check(status == RAISED, ("%s: exit status %s"):format(raised, tostring(status)))
                            check(matches(raise[2], printed), raised .. ": printed " .. printed)
                            check(read(output) == sentinel, raised .. ": published nothing")
                        end
                    )
                end
            end
            if STATUS[name] then
                refuses(label, bundle, empty)
                guarded(label, bundle, empty, highWater, nil, STATUS[name])
            elseif EXITS[name] then
                -- It ends through os.exit: its status and what it printed,
                -- in each collection mode, and no result published.
                local runs = {{"", empty}}
                if STRESSED and STRESS[name] then
                    local stress = OUT .. "/" .. label .. "-stress.bin"
                    write(stress, u64(-1) .. u64(0) .. u64(1))
                    local stepped = OUT .. "/" .. label .. "-interleaved.bin"
                    write(stepped, u64(-1) .. u64(0) .. u64(2))
                    runs[#runs + 1] = {" stress", stress}
                    runs[#runs + 1] = {" interleaved", stepped}
                end
                for _, run in ipairs(runs) do
                    local output = OUT .. "/" .. label .. run[1]:replace(" ", "-") .. ".out"
                    write(output, sentinel)
                    defer(
                        "bridge exit",
                        (
                            SETUP[name] or ""
                        ) .. GUEST_ENV .. (
                            "%s %s %s %s"
                        ):format(
                            quote(bridge),
                            quote(bundle),
                            quote(run[2]),
                            quote(output)
                        ) .. (ARGUMENTS[name] and " " .. ARGUMENTS[name] or ""),
                        function(status, printed)
                            check(
                                status == EXITS[name],
                                ("%s%s exit status %s"):format(label, run[1], tostring(status))
                            )
                            check(printedAs(name, printed), label .. run[1] .. " printed output")
                            check(read(output) == sentinel, label .. run[1] .. " published nothing")
                        end
                    )
                end
            else
                local expected = OUT .. "/" .. label .. ".expected"
                write(expected, u64(expectedWord))
                local output = OUT .. "/" .. label .. ".out"
                os.remove(output)

                local function checkPrinted(printed)
                    check(printedAs(name, printed), label .. " printed output")
                end

                if (BOUNDS[name] or name == "loadsource") and not HEAVY[name] and not QUICK then
                    -- The guard checks status, output words and scratch in
                    -- the same run, including guests that compile sources.
                    guarded(label, bundle, empty, highWater, expected, nil, checkPrinted)
                else
                    bridgeRun(label, bundle, empty, output, 0, nil, function(printed)
                        check(read(output) == u64(expectedWord), ("%s result %016x"):format(label, expectedWord))
                        checkPrinted(printed)
                    end)
                    guarded(label, bundle, empty, highWater, expected)
                end
                if name == "integersWide" and mode == "normal" and not EMIT_ONLY then
                    allocationChecks(label, bundleBytes, u64(expectedWord))
                end
                -- The same result with a collection at every allocation.
                if STRESSED and (STRESS[name] == true or STRESS[name] == mode) then
                    local input = OUT .. "/" .. label .. "-stress.bin"
                    write(input, u64(-1) .. u64(0) .. u64(1))
                    local stressed = OUT .. "/" .. label .. "-stress.out"
                    os.remove(stressed)
                    local environment = STRESS_ENV[name] and GUEST_ENV .. STRESS_ENV[name]
                    bridgeRun(label .. " stress", bundle, input, stressed, 0, environment, function(again)
                        check(printedAs(name, again), label .. " printed output under collect-at-every-allocation")
                        check(read(stressed) == u64(expectedWord), label .. " result under collect-at-every-allocation")
                    end)
                    -- And with interleaved incremental collection, the
                    -- oracle checking every cycle (a failure is status 1001).
                    local stepped = OUT .. "/" .. label .. "-interleaved.bin"
                    write(stepped, u64(-1) .. u64(0) .. u64(2))
                    local steppedOut = OUT .. "/" .. label .. "-interleaved.out"
                    os.remove(steppedOut)
                    bridgeRun(label .. " interleaved", bundle, stepped, steppedOut, 0, environment, function(
                        printedStepped
                    )
                        check(printedAs(name, printedStepped), label .. " printed output under interleaved collection")
                        check(read(steppedOut) == u64(expectedWord), label .. " result under interleaved collection")
                    end)
                end
                -- The workloads read BENCH_SCALE at run time; scale 2 has its own
                -- checksums (bench/vm/workloads.bench.nupp).
                if SCALED[name] and label:endswith("-normal") then
                    local scaled = OUT .. "/" .. label .. "-scale2.out"
                    os.remove(scaled)
                    bridgeRun(label .. " scale 2", bundle, empty, scaled, 0, GUEST_ENV .. "BENCH_SCALE=2 ", function()
                        check(read(scaled) == u64(SCALED[name]), label .. " result at BENCH_SCALE=2")
                    end)
                end
                defer(
                    "guard short",
                    (
                        "CORE_TEST_BUNDLE=%s CORE_TEST_INPUT=%s CORE_TEST_HIGH_WATER=0 %s --ignored --exact abi::generated_entry_refuses_short_regions --test-threads=1"
                    ):format(quote(bundle), quote(empty), quote(guard)),
                    function(_, short)
                        check(short:has("1 passed; 0 failed; 0 ignored;"), label .. " short regions refused")
                    end
                )
                local body = selected.programs[#selected.programs]
                if name:startswith("numeric") then
                    local loop = false
                    for _, functionBody in ipairs(selected.programs) do
                        local seen, backward = {}, false
                        for _, instruction in ipairs(functionBody.instructions) do
                            seen[instruction[1]] = true
                            -- A loop's back edge is its jump, or its test where the
                            -- float loop ends in one.
                            backward = backward
                                or instruction[1] == "Jmp" and instruction[2] < 0
                                or instruction[1] == "JmpIf" and instruction[3] < 0
                        end
                        loop = loop or seen.Le and seen.Add and seen.JmpIf and backward
                    end
                    check(loop, label .. " numeric loop shape")
                end
                if name == "callarguments" or name == "threadsclose" then
                    local wordBytes, diagnosticBytes = 8, 24
                    local v3Bytes, formatWord, rowsWord, countWord = 152, 16, 17, 18
                    local diagnosticFormat, legacyFormat, methodFlag, tailFlag = 4, 3, 1, 2
                    -- Every flag a row's method word may carry (guestcatalog's
                    -- CALL_FLAGS): the call's kind and the name kind beside it.
                    local callFlags = 127
                    local rows, count = get64(data, rowsWord * wordBytes), get64(data, countWord * wordBytes)
                    check(get64(data, 4 * wordBytes) == v3Bytes, label .. " V3 record offset")
                    check(
                        get64(data, formatWord * wordBytes) == diagnosticFormat and count > 0,
                        label .. " diagnostic format"
                    )
                    local prefix = bundleBytes:sub(1, 72 + codeBytes)

                    local function invalid(suffix, offset, bytes)
                        local path = OUT .. "/" .. label .. "-diagnostic-" .. suffix .. ".bundle"
                        write(path, prefix .. put(data, offset, bytes))
                        guarded(label .. " diagnostic " .. suffix, path, empty, highWater, nil, 1)
                    end

                    invalid("format", formatWord * wordBytes, u64(diagnosticFormat + 1))
                    invalid("offset", rowsWord * wordBytes, u64(rows + wordBytes))
                    invalid("count", countWord * wordBytes, u64(count - 1))
                    invalid("method", rows, u64(callFlags + 1))
                    invalid("forward", rows + 2 * wordBytes, u64(3))
                    invalid("name-metadata", rows + wordBytes, u64(v3Bytes))
                    local named
                    for i = 0, count - 1 do
                        local nameOffset = get64(data, rows + i * diagnosticBytes + wordBytes)
                        if nameOffset ~= 0 then
                            named = nameOffset
                            break
                        end
                    end
                    check(named ~= nil, label .. " named diagnostic")
                    invalid("name-bound", named, u64(65537))
                    invalid("name-terminator", named + wordBytes + get64(data, named), string.char(1))
                    local legacy = {data:sub(1, rows)}
                    for i = 0, count - 1 do
                        local offset = rows + i * diagnosticBytes
                        legacy[#legacy + 1] = u64(get64(data, offset) % (methodFlag + 1))
                        legacy[#legacy + 1] = data:sub(offset + wordBytes + 1, offset + diagnosticBytes)
                    end
                    legacy[#legacy + 1] = data:sub(rows + count * diagnosticBytes + 1)
                    local legacyData = put(table.concat(legacy), formatWord * wordBytes, u64(legacyFormat))
                    local legacyPath = OUT .. "/" .. label .. "-diagnostic-legacy.bundle"
                    write(legacyPath, prefix .. legacyData)
                    guarded(label .. " diagnostic legacy", legacyPath, empty, highWater, expected, nil)
                    local invalidLegacy = OUT .. "/" .. label .. "-diagnostic-legacy-tail.bundle"
                    write(invalidLegacy, prefix .. put(legacyData, rows, u64(tailFlag)))
                    guarded(label .. " diagnostic legacy tail", invalidLegacy, empty, highWater, nil, 1)
                end
                if name == "modulePair" then
                    local modules = get64(data, 15 * 8)
                    check(
                        get64(data, 0) == 2 and get64(data, 3 * 8) == 1 and get64(data, 14 * 8) == 2,
                        label .. " descriptor"
                    )
                    check(get64(data, modules) == 0 and get64(data, modules + 8) == 1, label .. " module order")
                    local entry = selected.programs[2]
                    local requirePc
                    for index, instruction in ipairs(entry.instructions) do
                        if instruction[1] == "Require" then
                            requirePc = index - 1
                        end
                    end
                    local at = selected.catalogOffsets.code[2] + requirePc * 16 + 4
                    local prefix = bundleBytes:sub(1, 72 + codeBytes)
                    local wrong = OUT .. "/" .. label .. "-wrong-import.bundle"
                    write(wrong, prefix .. put(data, at, u32(1)))
                    guarded(label .. " wrong import", wrong, empty, highWater, nil, 4)
                    local duplicate = OUT .. "/" .. label .. "-duplicate.bundle"
                    write(duplicate, prefix .. put(data, modules, u64(1)))
                    guarded(label .. " duplicate module", duplicate, empty, highWater, nil, 1)
                    local count = OUT .. "/" .. label .. "-count.bundle"
                    write(count, prefix .. put(data, 14 * 8, u64(3)))
                    guarded(label .. " module count", count, empty, highWater, nil, 1)
                end
                if name == "modulesmany" then
                    -- Its frame depth is its deepest stack, not the chunks'
                    -- depths summed; the catalog admits a depth up to the
                    -- recursion bound, 200,000, and refuses one past it.
                    local depth = 11 * 8
                    check(get64(data, depth) == MANY_DEPTH, label .. " frame depth is the deepest stack")
                    local prefix = bundleBytes:sub(1, 72 + codeBytes)
                    local bound = OUT .. "/" .. label .. "-depth-bound.bundle"
                    write(bound, prefix .. put(data, depth, u64(200000)))
                    guarded(label .. " depth at the bound", bound, empty, highWater, expected)
                    local past = OUT .. "/" .. label .. "-depth-past.bundle"
                    write(past, prefix .. put(data, depth, u64(200001)))
                    guarded(label .. " depth past the bound", past, empty, highWater, nil, 1)
                end
                if name == "rawadmission" then
                    rawAdmission(label, selected, bundleBytes, codeBytes, data, highWater)
                end
                if name == "numberAdd" or name == "numberBranch" then
                    local op = name == "numberAdd" and "Add" or "Lt"
                    local pc
                    for index, instruction in ipairs(body.instructions) do
                        if instruction[1] == op and not pc then
                            pc = index - 1
                        end
                    end
                    local prefix = bundleBytes:sub(1, 72 + codeBytes)
                    local at = selected.catalogOffsets.code[#selected.catalogOffsets.code] + pc * 16 + 3
                    local slot = OUT .. "/" .. label .. "-wrong-slot.bundle"
                    write(slot, prefix .. put(data, at, string.char(249)))
                    refuses(label .. "-wrong-slot", slot, empty)
                    local operand = OUT .. "/" .. label .. "-tagged-operand.bundle"
                    local constants = selected.catalogOffsets.constants
                    write(operand, prefix .. put(data, constants[1], u64(0x7FFB000000000000)))
                    refuses(label .. "-tagged-operand", operand, empty)
                end
                local budgets = {{0, 0, 2}, {0, 1, 3}}
                if name == "numberLoop" or name == "numericFor" or name == "modulePair" then
                    budgets[#budgets + 1], budgets[#budgets + 2] = {1, 0, 2}, {2, 0, 2}
                    if name == "numberLoop" then
                        budgets[#budgets + 1] = {4, 0, 2}
                    end
                elseif name == "nested" then
                    budgets[#budgets + 1], budgets[#budgets + 2] = {2, 0, 2}, {4, 0, 2}
                elseif name == "moduleTriple" then
                    budgets[#budgets + 1] = {1, 0, 2}
                elseif name == "numberLoopZero" then
                    budgets[#budgets + 1] = {1, 0, 2}
                end
                for _, item in ipairs(budgets) do
                    local input = ("%s/%s-budget%d-cancel%d.bin"):format(OUT, label, item[1], item[2])
                    write(input, u64(item[1]) .. u64(item[2]))
                    guarded(
                        ("%s budget %d cancel %d"):format(label, item[1], item[2]),
                        bundle,
                        input,
                        highWater,
                        nil,
                        item[3]
                    )
                    refuses(("%s-budget%d-cancel%d"):format(label, item[1], item[2]), bundle, input)
                end
                if name == "numberLoop" or name == "numberLoopZero" then
                    -- One for each turn, and two for the call the loop is in and
                    -- its return. `budgets` holds one less, which runs out.
                    local budget = name == "numberLoop" and 5 or 2
                    local input = ("%s/%s-budget%d.bin"):format(OUT, label, budget)
                    write(input, u64(budget) .. u64(0))
                    guarded(label .. " completes within budget", bundle, input, highWater, expected)
                end
            end
            audit(name, mode, expectedWord, selected)
            ::nextmode::
        end
        issued = issued + 1
        queue[issued] = {
            done = function()
                for _, mode in ipairs(REFUSED[name] and {} or MODES) do
                    print(("RESULT %s %s"):format(name, mode))
                end
                -- What the case cost, which acceptance.nupp deals its parts by.
                -- Said as each case ends, so a run killed later keeps it. One
                -- whose program came from the store did not pay for it, so it
                -- says nothing.
                if not timing.reused[name] then
                    local audits = timing.cases["audit " .. name] or 0
                    print(("COST %s %d"):format(name, (timing.cases[name] or 0) + audits))
                end
                io.stdout:flush()
            end
        }
        acceptReady()
    end

    print(
        (
            "selected %d programs in %ds, %d kept from the shared store"
        ):format(#selectedCases * #MODES, selectedSeconds, kept)
    )
    drain()
    print(("primary checks done at %ds"):format(os.time() - started))
    if EMIT_ONLY then
        print("bundle build complete; execution skipped")
    end
    -- What each case cost, which the next run's shards are balanced by.
    if shard then
        local costs = {}
        for name, seconds in pairs(timing.cases) do
            costs[#costs + 1] = name .. "\t" .. tostring(seconds)
        end
        os.execute("mkdir -p " .. quote(OUT .. "/costs"))
        write(OUT .. "/costs/" .. DIGITPATTERN:find(shard)?.:get(1), table.concat(costs, "\n") .. "\n")
    end

    local function summary(title, map, limit)
        local names = {}
        for key in pairs(map) do
            names[#names + 1] = key
        end
        table.sort(names, function(a, b)
            return map[a] > map[b]
        end)
        print(title)
        for index = 1, math.min(limit, #names) do
            print(("  %8.1fs  %s"):format(map[names[index]], names[index]))
        end
    end

    summary("seconds by phase", timing.phases, 100)
    summary("slowest cases", timing.cases, 12)
    summary("processor seconds in selection", guestbuild and guestbuild.timings or {}, 100)
    print(("%d checks, %d failed, %ds"):format(checks, #failures, os.time() - started))
    if shard then
        print(("shard result %d %d"):format(checks, #failures))
    end

    return #failures == 0 and 0 or 1
end

local ok, status = xpcall(main, debug.traceback)
local cleaned, cleanupError = pcall(function()
    if httpServer then
        if httpServer:isrunning() then
            httpServer:kill(true)
        end
        httpServer:close()
    end
end)
if httpPortFile then
    os.remove(httpPortFile)
end
if not ok then
    error(status, 0)
end
if not cleaned then
    error(cleanupError, 0)
end
os.exit(status or 0)
