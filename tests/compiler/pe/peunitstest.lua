-- The runtime's native units built by the partial evaluator (nupp.compiler.pe.units):
-- every unit of the runtime's service closure is lowered through `units.graph`, which
-- the evaluator builds, verifies and selects under the owned backend. Every unit runs
-- on the backend's reference interpreter and answers as recorded (`ANSWERS`), and the
-- units of this suite's own answer what their source says, worked out here. A unit the
-- evaluator refuses is an error that names it.
local test = require("assert")
local paths = require("helpers.paths")
local unitanswers = require("helpers.unitanswers")
local graph = require("nupp.compiler.vm.graph")
local service = require("nupp.compiler.vm.nativeservice")
local guestbuild = require("nupp.core.guestbuild")
local units = require("nupp.compiler.pe.units")
local basegraph = require("nupp.compiler.vm.nativegraph")
local cleanup = require("nupp.compiler.vm.nativecleanup")
local sink = require("nupp.compiler.s0.nativegraph")
local fs = require("nupp.compiler.fs")
local oracle = require("nupp.compiler.s0.oracle")

local regex = require("regex")
local ANSWERASRECORDEDPATTERN = regex.compile([[^[^\n]*\n[^\n]*\n([^\n]*)]])
local STORINGPATTERN = regex.compile([[\n[^\n]+$]])
local CALLEEPATTERN = regex.compile([[([A-Za-z0-9_]+)$]])
local GUESTHEAPOPENPATTERN = regex.compile([[^guestheap open1 appendString [A-Za-z0-9_]+ close1 -> 0$]])
local OPENCREATEPATTERN = regex.compile([[[ ]open1 create [A-Za-z0-9 ]* start fail retain close1 -> 0$]])
local PASSEDPATTERN = regex.compile([[\(-?[0-9]+,]])
local M = {}

-- Units of this suite's own, built in the runtime's session.
local FIXTURE = "nupp.runtime.core.peunits"
local FIXTURE_PATH = paths.root .. "/tests/compiler/pe/units/nupp/runtime/core/peunits.nupp"
-- Units the evaluator refuses, with what it refuses each for and where, as a
-- pattern: one reads a foreign function as a value, and the rest do what the
-- native profile or its verifier refuses of a unit.
local REBOUND = "^evaluate: unsupported assignment the native profile refuses %(physical assignment changes checked type, roots or local origin%) in "
local UNBUILT = {
    foreignValue = "^evaluate: unsupported module binding nupp_pe_units_probe at %d+:%d+ ",
    pointerTruth = "^evaluate: unsupported pointer used as a truth value at %d+:%d+ ",
    nilWord = "^evaluate: unsupported nil in a variable of kind uint64 at %d+:%d+ ",
    unnarrowedCast = "^evaluate: unsupported cast the native profile refuses %(pointer cast requires nonnullable source%) at %d+:%d+ ",
    ownerTakenByCall = "^evaluate: unsupported function that acquires cleanups: call that takes an owner in a scoped unit at %d+:%d+ ",
    ownerLentUnnamed = "^evaluate: unsupported function that acquires cleanups: owner lent to a call before a name holds it in a scoped unit at %d+:%d+ ",
    forOwner = "^evaluate: unsupported numeric for in a native unit at %d+:%d+ ",
    parenNegative = "^evaluate: unsupported int64 in a variable of kind int32 in parenNegative$",
    narrowArithmetic = "^evaluate: unsupported uint64 where uint32 is wanted at %d+:%d+ ",
    joinedKinds = "^evaluate: unsupported int64 in a variable of kind boolean ",
    structRebound = REBOUND,
    pairRebound = REBOUND,
    steppedToAWord = "^evaluate: unsupported return of a handler that is no transfer at %d+:%d+ "
}
-- The fixture's units of the handler ABI.
local FIXTURE_HANDLERS = {stepped = true, steppedToAWord = true}
local FIXTURE_ROOTS = {
    "nullLoad",
    "presentLoad",
    "nullSlot",
    "sameLoads",
    "differentLoads",
    "sameAsPresent",
    "nullResult",
    "nullBinding",
    "stagedAcrossBlocks",
    "guardedNext",
    "guardedSecond",
    "guardedStore",
    "guardedParameter",
    "negatedAbsentNext",
    "negatedPresentNext",
    "twiceNegatedNext",
    "negatedAbsentThird",
    "negatedPresentParameter",
    "negatedAbsentParameter",
    "mergedNegated",
    "ownerFromCall",
    "ownerHeldToReturn",
    "ownerReleasedAtScopeEnd",
    "twoOwners",
    "ownerBesideFailingCall",
    "signedAgainstWord",
    "narrowAgainstLiteral",
    "narrowWrittenTwice",
    "aboveHalf",
    "localStruct",
    "narrowLiteral",
    "narrowResult",
    "narrowBinding",
    "narrowAssigned",
    "mergedPointer",
    "mergedInLoop",
    "pairAssigned",
    "mergedBeforeLoop",
    "mergedStoredAfterLoop",
    "swappedInLoop",
    "mergedInNestedLoops",
    "negativeLiteral",
    "highLiteral",
    "negativeBinding",
    "highAssigned",
    "narrowAgainstNegative",
    "fieldPastTest",
    "fieldPastTwoTests",
    "fieldInLoop",
    "probedLoop",
    "probedLoops",
    "stepped"
}

-- The units of the runtime whose failure the native profile prepares, by
-- retaining the roots of a construct before the unit fails
-- (`nativeservice.retainConstructRoots`): no build of the runtime roots
-- them, so this suite does. The second holds owners.
local CONSTRUCTS = {"nupp.runtime.core.cellservice.construct", "nupp.runtime.core.heapentry.run"}

local made

-- What `resolved` holds of a unit: its graph is lowered where it is first
-- read, and kept, so a case pays only for the units it reads.
local Item = {
    __index = function(item, key)
        if key ~= "graph" then
            return nil
        end
        local g = units.graph(item.owner, item.options, item.profile)
        item.graph = g

        return g
    end
}

-- Every unit of the runtime, as the unit runner lowers it.
local function runtime()
    if made ~= nil then
        return made
    end
    local fixtures, roots, handlers = guestbuild.runtimeUnits(paths.root, false)
    local entered = {}
    for _, root in ipairs(roots) do
        entered[#entered + 1] = root[1] .. "." .. root[2]
    end
    fixtures[#fixtures + 1] = {moduleName = FIXTURE, path = FIXTURE_PATH, include = "tests/compiler/pe/units"}
    for _, name in ipairs(FIXTURE_ROOTS) do
        roots[#roots + 1] = {FIXTURE, name}
    end
    for name in pairs(UNBUILT) do
        roots[#roots + 1] = {FIXTURE, name}
    end
    for name in pairs(FIXTURE_HANDLERS) do
        handlers[FIXTURE .. "." .. name] = true
    end
    for _, name in ipairs(CONSTRUCTS) do
        roots[#roots + 1] = {name:match("^(.*)%.([%w_]+)$")}
    end
    local built = service.buildUnits(fixtures, roots, handlers)
    local scoped = cleanup.profile(basegraph)
    local owners = service.owners(built.catalog)
    local resolved = {}
    local builtOwners = {}
    local unbuilt = {}
    for number, owner in ipairs(owners) do
        local name = owner.scope.name .. "." .. owner.name
        owner.nativeABI = handlers[name] and "handler" or "leaf"
        local options = service.options(built.catalog, owner)
        local profile = service.needsCleanup(service.signature(owner, options)) and scoped or basegraph
        if owner.scope.name == FIXTURE and UNBUILT[owner.name] then
            unbuilt[owner.name] = {owner = owner, options = options, profile = profile}
            goto continue
        end
        builtOwners[#builtOwners + 1] = owner
        resolved[name] = setmetatable({owner = owner, options = options, profile = profile, number = number}, Item)
        ::continue::
    end
    made = {built = built, owners = builtOwners, resolved = resolved}
    made.unbuilt = unbuilt
    made.roots = entered

    return made
end

-- The closure is the runtime's own: every function it is entered at is one
-- of the units built.
-- base-passes: only the deleted route summary's count is gone
function M.everyRuntimeEntryIsAmongTheUnitsBuilt()
    local r = runtime()
    assert(#r.roots > 0, "the runtime is entered nowhere")
    for _, root in ipairs(r.roots) do
        assert(r.resolved[root], root .. " is not among the units built")
    end
end

-- Every unit is built: one the evaluator refuses raises as its graph is read.
function M.evaluatedUnitsVerifyAndSelect()
    local r = runtime()
    local context = r.built.session.module("nupp.runtime.core.context")
    for _, owner in ipairs(r.owners) do
        local name = owner.scope.name .. "." .. owner.name
        local item = r.resolved[name]
        local ok, problem = pcall(graph.verify, item.graph)
        assert(ok, name .. ": " .. tostring(problem))
        local selected, why = pcall(
            sink.compilerGraph,
            item.graph,
            owner.name,
            owner,
            r.resolved,
            owner.nativeABI == "handler" and context or nil
        )
        assert(selected, name .. ": " .. tostring(why))
    end
end

-- The memory a unit runs over: every word of it an address of a word of
-- its lower half, so a pointer a unit loads can be followed. A unit's stack
-- slots are above `STACK`.
local BYTES, STACK = 8192, 4096
local image = {}
for word = 0, BYTES // 8 - 1 do
    local address = (word * 40 + 64) % STACK
    for byte = 0, 7 do
        image[word * 8 + byte + 1] = (address >> (byte * 8)) & 255
    end
end

-- The same memory with every word zero. A scoped unit loads its scope's
-- status after a call that may fail, and over `image` that word reads as a
-- failure, which ends the run there; over this one it reads as success, so
-- the run goes on to the calls, releases and staged return that follow.
local blank = {}
for index = 1, BYTES do
    blank[index] = 0
end

local IMAGES = {{name = "addresses", bytes = image}, {name = "zeros", bytes = blank}}
for _, memory in ipairs(IMAGES) do
    local bytes = memory.bytes
    memory.over = {
        __index = bytes,
        __len = function()
            return BYTES
        end
    }
end

-- The one word of the image that holds zero, so a unit given its address,
-- or the address of the word before it, loads a null pointer.
local NULL_WORD = 3264

-- The arguments of run `variant` of a unit of `count` parameters: addresses
-- of words, zeros (null pointers), addresses a null is loaded from, small
-- odd numbers, words with every high bit set (negative as signed numbers),
-- and addresses and small numbers in turn.
local function arguments(count, variant)
    local out = {}
    for index = 1, count do
        if variant == 1 then
            out[index] = 64 * index
        elseif variant == 2 then
            out[index] = 0
        elseif variant == 3 then
            out[index] = index % 2 == 0 and 0 or 512 + 8 * index
        elseif variant == 5 then
            out[index] = NULL_WORD
        elseif variant == 6 then
            out[index] = NULL_WORD - 8
        elseif variant == 7 then
            out[index] = -index
        elseif variant == 8 then
            out[index] = index % 2 == 0 and 1024 + 64 * index or index + 1
        else
            out[index] = 2 * index + 1
        end
    end

    return out
end

local VARIANTS, POLICIES = 8, 4

-- The callee policies past those under which a call fails: under policy
-- `POLICIES + n` the unit's call number n leaves an error in its scope, as
-- a callee that fails does, and every call answers an address. A scoped
-- unit is run under each over the memory of zeros, where its backing reads
-- as not retained, so the failure edge of the call releases what the unit
-- holds; its scope is its last parameter, which the arguments of
-- `FAILING_VARIANTS` give an address.
local FAILING = 4
local FAILING_VARIANTS = {1, 5}

-- The steps a run is given, and the steps it is given again where it did not
-- end within those: a loop over the whole image ends at its bounds. A run that
-- ends in neither is recorded as reaching no end. Of the runs recorded as
-- ending only in the second, `LONG_RUNS` of a unit are made again: they take
-- longer than all the others together.
local FUEL, LONG_FUEL, LONG_RUNS = 20000, 200000, 2

-- The memory below the stack a run left, as the bytes it changed in `base`,
-- in address order.
local function written(bytes, base)
    local changed = {}
    for index, byte in next, bytes do
        if index <= STACK and byte ~= base[index] then
            changed[#changed + 1] = index
        end
    end
    table.sort(changed)
    for at, index in ipairs(changed) do
        changed[at] = index - 1 .. "=" .. rawget(bytes, index)
    end

    return table.concat(changed, " ")
end

-- The helper a unit raises through, and by the machine of a unit its number in
-- the catalog, which the third argument of that helper is. A trace has `self`
-- for it, since a unit the runtime gains numbers those after it again; the
-- number of another unit stays and is a difference.
local RAISE = "nupp.runtime.core.servicescope.fail"
local numbers = setmetatable({}, {__mode = "k"})

-- What `machine` does given the arguments of `variant`, with every call it makes
-- answering by `policy` (zero, one, an address that moves on with each call, or a word
-- of all ones), over the memory `base`: its status and result, the calls it made with
-- their arguments, in order, and the memory below the stack it left. A stack address
-- reads as "stack", wherever the unit's slots are laid out. Under a policy past
-- `POLICIES`, `status` is the offset of the status in the unit's scope, and the third
-- answer is whether the call that fails was made.
local function behaviour(machine, variant, policy, base, fuel, status)
    -- The bytes a run writes, over those of `base` it only reads.
    local memory = {bytes = setmetatable({}, base.over), stackBase = STACK}
    local trace = {}
    local given = arguments(machine.nparams[1], variant)
    local fails, failed = policy > POLICIES and policy - POLICIES or nil, false
    local hooks = {
        call = function(import, address, passed)
            local words = {}
            for index, word in ipairs(passed) do
                words[index] = word >= STACK and word < BYTES and "stack" or tostring(word)
            end
            local callee = import ~= 0 and machine.importNames[import] or "indirect " .. address
            if callee == RAISE and passed[3] == numbers[machine] then
                words[3] = "self"
            end
            trace[#trace + 1] = callee .. "(" .. table.concat(words, ",") .. ")"
            if fails == #trace then
                failed = true
                memory.bytes[given[#given] + status + 1] = 1
            end
            if policy == 1 then
                return oracle.OK, 0, 0
            elseif policy == 2 then
                return oracle.OK, 1, 0
            elseif policy == 4 then
                return oracle.OK, -1, 0
            end

            return oracle.OK, (#trace * 72) % STACK, 0
        end
    }
    local result = oracle.run(machine, given, memory, hooks, fuel or FUEL)
    if result.status == oracle.FUEL or result.status == oracle.UNSUPPORTED then
        return nil, result, failed
    end
    local word = result.word >= STACK and result.word < BYTES and "stack" or tostring(result.word)

    return unitanswers.answer(
        result.status,
        word .. " " .. result.word2,
        table.concat(trace, " "),
        written(memory.bytes, base.bytes)
    ), result, failed
end

local function selected(r, name, g)
    local owner = r.resolved[name].owner
    local context = r.built.session.module("nupp.runtime.core.context")

    local machine = sink.compilerGraph(
        g,
        owner.name,
        owner,
        r.resolved,
        owner.nativeABI == "handler" and context or nil
    ).machine
    numbers[machine] = r.resolved[name].number

    return machine
end

-- What the units' runs are held to, and the command that records it again:
--
--     NUPP_PE_RECORD_UNITS=1 ./bin/nupp test peunitstest
--
-- The answers were recorded from the units `functiongraph` built of the same
-- functions, a second lowering, before it was deleted. The command records a
-- unit again where it has no answers or answers otherwise, drops one that is
-- gone, leaves the rest as they were, and fails with the list of what it
-- changed. What it records is what the evaluator's unit does, marked so in the
-- file, so run it only for a unit whose source or whose callee's, layout or
-- constants changed, and read each difference against that change first.
local ANSWERS = paths.root .. "/tests/compiler/pe/unitanswers.txt.gz"
local RECORD = os.getenv("NUPP_PE_RECORD_UNITS") == "1"

-- The units with no recorded answer, each with why.
local WORKED = "functiongraph refused a test written with `not`; aNegatedNilTestGuardsTheReadPastIt works its answers out"
local UNRECORDED = {
    [FIXTURE .. ".negatedAbsentNext"] = WORKED,
    [FIXTURE .. ".negatedPresentNext"] = WORKED,
    [FIXTURE .. ".twiceNegatedNext"] = WORKED,
    [FIXTURE .. ".negatedAbsentThird"] = WORKED,
    [FIXTURE .. ".negatedPresentParameter"] = WORKED,
    [FIXTURE .. ".negatedAbsentParameter"] = WORKED,
    [FIXTURE .. ".mergedNegated"] = WORKED
}

-- The units are held to their record in `PARTS` cases, each short. A unit and
-- its record belong to the part its name gives, so every unit, every recorded
-- unit and every name in `UNRECORDED` is in exactly one. Each part has its case
-- below, which this file checks as it loads.
local PARTS = 8

local function partOf(name)
    local sum = 0
    for at = 1, #name do
        sum = (sum * 31 + name:byte(at)) % 1000003
    end

    return sum % PARTS + 1
end

-- Every unit of `part` answers as recorded: the same status and result, the same calls
-- with the same arguments in the same order, and the same memory, for each set
-- of arguments and each way its callees answer, over each memory image. A
-- failed load or a trap is an end, and a run that ends where the record's does
-- not, or the other way about, is a difference. A unit with no record fails.
-- A branch none of the runs reaches is not held here.
local function answerAsRecorded(part)
    local recorded = unitanswers.read(ANSWERS)
    local r = runtime()
    local differing, changed, endless, unrecorded, seen = {}, {}, {}, {}, {}
    local held, ran, unended = 0, 0, 0
    -- Runs that made a call, runs that made more than one, and runs that left
    -- memory changed.
    local calling, several, storing = 0, 0, 0
    -- Runs in which a call failed while the scope's backing was not retained.
    local failing = 0
    for _, owner in ipairs(r.owners) do
        local name = owner.scope.name .. "." .. owner.name
        if partOf(name) ~= part then
            goto continue
        end
        held = held + 1
        local machine = selected(r, name, r.resolved[name].graph)
        local expected = recorded[name]
        seen[name] = true
        if UNRECORDED[name] then
            assert(expected == nil, name .. " has a recorded answer: take it off the list of those with none")
        elseif expected == nil then
            unrecorded[#unrecorded + 1] = name
        end
        -- Each run: its memory, arguments and callee policy.
        local each = {}
        for _, memory in ipairs(IMAGES) do
            for variant = 1, VARIANTS do
                for policy = 1, POLICIES do
                    each[#each + 1] = {memory, variant, policy}
                end
            end
        end
        local status = nil
        if r.resolved[name].profile ~= basegraph then
            status = service.layout({g = r.resolved[name].graph}).offsets.error
            for _, variant in ipairs(FAILING_VARIANTS) do
                for policy = POLICIES + 1, POLICIES + FAILING do
                    each[#each + 1] = {IMAGES[2], variant, policy}
                end
            end
        end
        local ended, runs, long, difference = 0, {}, {}, nil
        local longer = 0
        for _, run in ipairs(each) do
            local memory, variant, policy = run[1], run[2], run[3]
            local key = memory.name .. " " .. variant .. " " .. policy
            local wanted = expected and expected.runs[key]
            local did, result, failed = behaviour(machine, variant, policy, memory, nil, status)
            local skipped = false
            if did == nil and wanted ~= unitanswers.UNENDED then
                longer = longer + (expected and expected.long[key] and 1 or 0)
                skipped = longer > LONG_RUNS and expected ~= nil and expected.long[key] == true
                if not skipped then
                    did, result, failed = behaviour(machine, variant, policy, memory, LONG_FUEL, status)
                    long[key] = did ~= nil or nil
                end
            end
            assert(result.status ~= oracle.UNSUPPORTED, name .. " holds an instruction the interpreter does not have")
            runs[key] = did or unitanswers.UNENDED
            if expected ~= nil and difference == nil and not skipped and runs[key] ~= wanted then
                -- The first run of a unit that differs says how.
                difference = (
                    "%s(%s), callees answering by policy %d, memory of %s [%s]: expected [%s], got [%s]"
                ):format(
                    name,
                    table.concat(arguments(machine.nparams[1], variant), ", "),
                    policy,
                    memory.name,
                    key,
                    wanted and unitanswers.describe(wanted, runs[key]) or "a record of this run",
                    unitanswers.describe(runs[key], wanted or "")
                )
            end
            if did ~= nil then
                ended = ended + 1
                failing = failing + (failed and 1 or 0)
                local made = (ANSWERASRECORDEDPATTERN:find(did)?.:get(1)):count("(")
                calling = calling + (made > 0 and 1 or 0)
                several = several + (made > 1 and 1 or 0)
                storing = storing + (STORINGPATTERN:test(did) and 1 or 0)
            else
                unended = unended + 1
            end
        end
        if ended == 0 then
            endless[#endless + 1] = name
        end
        ran = ran + ended
        if expected ~= nil then
            for key in pairs(expected.runs) do
                if runs[key] == nil then
                    difference = difference or name .. " has a recorded run no longer made: " .. key
                end
            end
        end
        differing[#differing + 1] = difference
        if difference or expected == nil and not UNRECORDED[name] then
            changed[#changed + 1] = difference or name .. " had no recorded answer"
            if RECORD then
                for _, run in ipairs(each) do
                    local key = run[1].name .. " " .. run[2] .. " " .. run[3]
                    if runs[key] == unitanswers.UNENDED and not long[key] then
                        local did = behaviour(machine, run[2], run[3], run[1], LONG_FUEL, status)
                        runs[key], long[key] = did or unitanswers.UNENDED, did ~= nil or nil
                    end
                end
            end
            recorded[name] = {by = "evaluator", runs = runs, long = long}
        end
        ::continue::
    end
    local gone = {}
    for name in pairs(recorded) do
        if partOf(name) == part and not seen[name] then
            gone[#gone + 1] = name
        end
    end
    for name in pairs(UNRECORDED) do
        assert(partOf(name) ~= part or seen[name], name .. " is listed as having no recorded answer and is no unit")
    end
    table.sort(gone)
    test.eq(#endless, 0, "units that ran to no end: " .. table.concat(endless, ", "))
    if RECORD then
        for _, name in ipairs(gone) do
            recorded[name] = nil
            changed[#changed + 1] = name .. " is gone"
        end
        if #changed > 0 then
            unitanswers.write(ANSWERS, recorded)
            error("recorded " .. #changed .. " units again; read each change:\n" .. table.concat(changed, "\n"), 0)
        end
    end
    local problems = {}
    if #differing > 0 then
        problems[
            1
        ] = #differing .. " units do not answer as recorded:\n" .. table.concat(
            differing,
            "\n",
            1,
            math.min(#differing, 20)
        )
    end
    if #unrecorded > 0 then
        problems[#problems + 1] = "units with no recorded answer: " .. table.concat(unrecorded, ", ")
    end
    if #gone > 0 then
        problems[#problems + 1] = "recorded units that are gone: " .. table.concat(gone, ", ")
    end
    assert(#problems == 0, table.concat(problems, "\n"))
    print(
        (
            "peunitstest: part %d, %d units over %d runs that ended and %d that did not; %d made a call, %d changed memory"
        ):format(part, held, ran, unended, calling, storing)
    )
    -- A scoped unit is run past its first status check: a run that makes a
    -- call often makes another.
    assert(storing > 0, "no run changed memory")
    assert(failing > 0, "no run had a call fail")
    assert(several * 3 > calling, "only " .. several .. " of " .. calling .. " calling runs made a second call")
end

function M.unitsAnswerAsRecorded1()
    answerAsRecorded(1)
end

-- base-passes: the base answers as recorded too
function M.unitsAnswerAsRecorded2()
    answerAsRecorded(2)
end

-- base-passes: the base answers as recorded too
function M.unitsAnswerAsRecorded3()
    answerAsRecorded(3)
end

function M.unitsAnswerAsRecorded4()
    answerAsRecorded(4)
end

function M.unitsAnswerAsRecorded5()
    answerAsRecorded(5)
end

function M.unitsAnswerAsRecorded6()
    answerAsRecorded(6)
end

-- base-passes: the base answers as recorded too
function M.unitsAnswerAsRecorded7()
    answerAsRecorded(7)
end

function M.unitsAnswerAsRecorded8()
    answerAsRecorded(8)
end

for part = 1, PARTS do
    assert(M["unitsAnswerAsRecorded" .. part], "no case holds part " .. part)
end

-- Unit `name`, which the evaluator builds, selected.
local function evaluated(r, name)
    return selected(r, name, assert(r.resolved[name], "no unit " .. name).graph)
end

local function fixture(r, name)
    return evaluated(r, FIXTURE .. "." .. name)
end

local function answer(machine, argument, bytes)
    local memory = {bytes = table.move(image, 1, BYTES, 1, {}), stackBase = STACK}
    for index, byte in pairs(bytes or {}) do
        memory.bytes[index] = byte
    end
    local result = oracle.run(machine, {argument}, memory, {}, 1000)
    test.eq(oracle.OK, result.status)

    return result.word
end

-- A native pointer compared with nil is a test of its word, for a loaded
-- pointer, a call's result and a binding of one: nil is the null pointer,
-- which only running the unit tells.
function M.aNativePointerComparedWithNilIsTested()
    local r = runtime()
    local zeros = {}
    for index = 1, 16 do
        zeros[256 + index] = 0
    end
    test.eq(2, answer(fixture(r, "presentLoad"), 256, zeros), "a loaded null is nil")
    test.eq(1, answer(fixture(r, "presentLoad"), 64), "a loaded pointer that is not null")
    test.eq(1, answer(fixture(r, "nullLoad"), 256, zeros), "a loaded null is nil")
    test.eq(2, answer(fixture(r, "nullLoad"), 64), "a loaded pointer that is not null")
    test.eq(1, answer(fixture(r, "nullSlot"), 256, zeros), "a null in a binding that may be nil")
    test.eq(384, answer(fixture(r, "nullSlot"), 0), "a pointer in a binding that may be nil")
    for _, name in ipairs({"nullResult", "nullBinding"}) do
        local machine = fixture(r, name)
        local calls = 0

        local function run(result)
            local memory = {bytes = table.move(image, 1, BYTES, 1, {}), stackBase = STACK}
            local hooks = {
                call = function()
                    calls = calls + 1
                    return oracle.OK, result, 0
                end
            }
            local out = oracle.run(machine, {64}, memory, hooks, 1000)
            test.eq(oracle.OK, out.status)

            return out.word
        end

        test.eq(1, run(0), name .. ": a null result is nil")
        assert(run(128) ~= 1, name .. ": a result that is not null")
        -- The call is kept: what it answers is what the unit tests.
        test.eq(2, calls, name .. ": one call a run")
    end
end

-- Two pointers that may be nil compare as their words do: a null equals a null
-- and nothing else, which a walk that keeps the node it last marked relies on.
function M.nativePointersThatMayBeNilCompareAsTheirWords()
    local r = runtime()

    local function pair(a, b)
        local words = {}
        for index = 1, 16 do
            words[256 + index] = 0
        end
        words[257], words[265] = a, b

        return words
    end

    for _, case in ipairs({{0, 0, true}, {64, 64, true}, {0, 64, false}, {64, 0, false}, {64, 72, false}}) do
        local words = pair(case[1], case[2])
        local label = case[1] .. " beside " .. case[2]
        test.eq(case[3] and 1 or 2, answer(fixture(r, "sameLoads"), 256, words), label)
        test.eq(case[3] and 2 or 1, answer(fixture(r, "differentLoads"), 256, words), label)
    end
    test.eq(2, answer(fixture(r, "sameAsPresent"), 256, pair(0, 0)), "a pointer beside a null")
    test.eq(2, answer(fixture(r, "sameAsPresent"), 256, pair(64, 0)), "a pointer beside another")
end

-- The address `image` holds in the word at `address`.
local function wordAt(address)
    return (address // 8 * 40 + 64) % STACK
end

-- A typed pointer that may be nil, read once `== nil` has returned: the
-- evaluator builds the unit, so its graph tests the pointer itself where
-- the physical verifier looks for the guard of the read, and it answers
-- for a null and for a pointer. A parameter's test was a test of the
-- pointer all along; the loaded links, one deep, two deep and stored
-- through, are what a negated presence test left without a guard.
function M.aTypedPointerTestedAgainstNilIsReadPastTheTest()
    local r = runtime()
    local zeros = {}
    for index = 1, 16 do
        zeros[256 + index] = 0
    end
    for _, name in ipairs({"guardedNext", "guardedSecond", "guardedStore", "guardedParameter"}) do
        local item = r.resolved[FIXTURE .. "." .. name]
        local views = 0
        for _, block in ipairs(item.graph.blocks) do
            for _, op in ipairs(block.op) do
                views = views + (op == "NativePointerView" and 1 or 0)
            end
        end
        assert(views > 0, name .. " views no pointer as not nil")
    end
    local next = fixture(r, "guardedNext")
    test.eq(7, answer(next, 256, zeros), "a null link")
    test.eq(wordAt(wordAt(64) + 8), answer(next, 64), "the value of the link after")
    local second = fixture(r, "guardedSecond")
    test.eq(1, answer(second, 256, zeros), "a null first link")
    test.eq(NULL_WORD, wordAt(640), "the link at 640 is the word that holds null")
    test.eq(2, answer(second, 640), "a null second link")
    test.eq(wordAt(wordAt(wordAt(64)) + 8), answer(second, 64), "the value of the second link")
    local store = fixture(r, "guardedStore")
    test.eq(7, answer(store, 256, zeros), "a null link stored through")
    test.eq(10, answer(store, 64), "the value stored through the link")
    local parameter = fixture(r, "guardedParameter")
    test.eq(7, answer(parameter, 0), "a null parameter")
    test.eq(wordAt(64 + 8), answer(parameter, 64), "the value of the link given")
end

-- A value compared with a constant of another integer kind on its right is
-- compared at its own kind: an `int64` field with a `uint64` constant, and
-- a `uint32` field with a literal.
function M.aValueIsComparedWithAConstantAtItsOwnKind()
    local r = runtime()
    local field = {}
    for index = 1, 16 do
        field[256 + index] = 0
    end
    local signed = fixture(r, "signedAgainstWord")
    test.eq(2, answer(signed, 256, field), "a field of zero")
    field[257] = 1
    test.eq(1, answer(signed, 256, field), "a field of one")
    local narrow = fixture(r, "narrowAgainstLiteral")
    test.eq(2, answer(narrow, 256, field), "a narrow field of zero")
    field[268] = 128
    test.eq(1, answer(narrow, 256, field), "a narrow field with its top bit set")
    -- The four bytes after the field are not the field's.
    field[268], field[269] = 0, 1
    test.eq(2, answer(narrow, 256, field), "a narrow field of zero before other bytes")
end

-- A division of two `uint64` constants folds as the unsigned division a
-- run makes of them.
function M.aDivisionOfTwoWordsFoldsUnsigned()
    local r = runtime()
    local machine = fixture(r, "aboveHalf")
    test.eq(1, answer(machine, 0x7ffffffffffffff9), "a word above half of the constant")
    test.eq(2, answer(machine, 0x7ffffffffffffff8), "half of the constant")
    test.eq(1, answer(machine, -1), "the highest word")
end

-- The operations of the graph the evaluator built of fixture `name`, each
-- with the kind of its value.
local function operations(r, name)
    local item = r.resolved[FIXTURE .. "." .. name]
    local out = {}
    for _, block in ipairs(item.graph.blocks) do
        for at, op in ipairs(block.op) do
            out[#out + 1] = op .. ":" .. tostring(item.graph.exactTypes[block.dst[at]])
        end
    end

    return " " .. table.concat(out, " ") .. " "
end

-- A struct the unit's own module declares is made in the unit's frame, as
-- one another module declares is: the native profile's local, from the
-- values the evaluator computed, read back through its address.
function M.aStructOfTheUnitsModuleIsMadeInItsFrame()
    local r = runtime()
    assert(operations(r, "localStruct"):has(" NativeLocal:voidptr "), operations(r, "localStruct"))
    test.eq(8, answer(fixture(r, "localStruct"), 5), "the two fields of the struct")
end

-- A narrow variable written a literal and then a narrow field holds one
-- kind, the literal being a constant of it: the evaluator builds the unit,
-- which answers as the field says.
function M.aVariableWrittenALiteralAndAFieldKeepsItsKind()
    local r = runtime()
    local mine = fixture(r, "narrowWrittenTwice")
    local made = operations(r, "narrowWrittenTwice")
    assert(made:has(" NativeConstant:uint32 "), made)
    local field = {}
    for index = 1, 16 do
        field[256 + index] = 0
    end
    test.eq(0, answer(mine, 256, field), "a narrow field of zero")
    field[265] = 7
    test.eq(7, answer(mine, 256, field), "a narrow field of seven")
    -- The four bytes after the field are not the field's.
    field[269] = 1
    test.eq(7, answer(mine, 256, field), "a narrow field before other bytes")
end

-- What `machine` answers given `argument` and the calls it makes, each
-- with its arguments, where every call answers `word`.
local function called(machine, argument, word)
    local memory = {bytes = table.move(image, 1, BYTES, 1, {}), stackBase = STACK}
    local trace = {}
    local hooks = {
        call = function(_, _, passed)
            trace[#trace + 1] = "(" .. table.concat(passed, ",") .. ")"
            return oracle.OK, word, 0
        end
    }
    local result = oracle.run(machine, {argument}, memory, hooks, 1000)
    test.eq(oracle.OK, result.status)

    return table.concat(trace, " ") .. " -> " .. result.word
end

-- A literal given to a foreign function that takes 32 bits is a constant
-- of that kind, beside the field the unit loads.
function M.aLiteralIsAConstantOfTheThirtyTwoBitsItIsGivenTo()
    local r = runtime()
    local made = operations(r, "narrowLiteral")
    assert(made:has(" NativeConstant:int32 "), made)
    local mine = called(fixture(r, "narrowLiteral"), 64, 9)
    assert(mine:find("," .. wordAt(64) .. ",1%) %-> 9$"), mine)
end

-- A literal past the half the two kinds of 32 bits share is a constant of
-- the kind it is given to: a negated one of int32 and one above the half of
-- uint32, given to a foreign function, bound to a name, assigned to one and
-- compared with a value. Each unit is run where its callees answer a small
-- word and where they answer a word of all ones, which a signed kind reads
-- as negative.
function M.aLiteralOfThirtyTwoBitsKeepsItsSign()
    local r = runtime()
    local wants = {
        negativeLiteral = " NativeConstant:int32 ",
        highLiteral = " NativeConstant:uint32 ",
        negativeBinding = " NativeConstant:int32 ",
        highAssigned = " NativeConstant:uint32 ",
        narrowAgainstNegative = " NativeHelperCall:int32 NativeConstant:int32 NativeICmp:boolean "
    }
    local zero = NULL_WORD
    for name, wanted in pairs(wants) do
        local made = operations(r, name)
        assert(made:has(wanted), name .. ": " .. made)
    end

    -- What each call was passed after the callee's address, and the answer.
    local function passed(name, argument, word)
        return (PASSEDPATTERN:replace(called(fixture(r, name), argument, word):replace("() ", ""), "("))
    end

    local wide = wordAt(64)
    test.eq(passed("negativeLiteral", 64, 0), "(" .. wide .. ",-1) (" .. wide .. ",-2147483648) -> 0")
    test.eq(passed("highLiteral", 64, 0), "(4294967295) (2147483648) -> 0")
    -- The name's literal where the field is zero, and the callee's answer
    -- where it is not, each widened with its sign.
    test.eq(passed("negativeBinding", zero, 0), "(0,-1) -> -1")
    test.eq(passed("negativeBinding", 64, -1), "(" .. wide .. ") (" .. wide .. ",-1) -> -2")
    test.eq(passed("highAssigned", zero, 0), "(4000000000) -> 4000000000")
    test.eq(passed("highAssigned", 64, 0), "(7) -> 7")
    test.eq(passed("narrowAgainstNegative", 64, -1), "(" .. wide .. ") -> 1")
    test.eq(passed("narrowAgainstNegative", 64, -6), "(" .. wide .. ") -> 3")
    test.eq(passed("narrowAgainstNegative", 64, 9), "(" .. wide .. ") -> 2")
end

-- A foreign function's result of 32 bits is read at that kind where a
-- cast widens it or a name holds it, and is a word anywhere else.
function M.aForeignResultOfThirtyTwoBitsIsReadAtThatKind()
    local r = runtime()
    local widened = operations(r, "narrowResult")
    assert(widened:has(" NativeHelperCall:uint32 NativeWordCast:uint64 "), widened)
    for _, name in ipairs({"narrowBinding", "narrowAssigned"}) do
        local made = operations(r, name)
        assert(made:has(" NativeHelperCall:uint32 "), made)
    end
    for _, name in ipairs({"narrowResult", "narrowBinding", "narrowAssigned"}) do
        local mine = called(fixture(r, name), 64, 9)
        assert(mine:find("," .. wordAt(64) .. "%)"), mine)
    end
end

-- What `machine` answers given `arguments`, over the image with `bytes`.
local function answers(machine, arguments, bytes)
    local memory = {bytes = table.move(image, 1, BYTES, 1, {}), stackBase = STACK}
    for index, byte in pairs(bytes or {}) do
        memory.bytes[index] = byte
    end
    local result = oracle.run(machine, arguments, memory, {}, 1000)
    test.eq(oracle.OK, result.status)

    return result.word
end

-- A typed pointer two paths merge is read in the blocks after the one
-- that merges it, and one a loop merges in the loop's blocks: each block
-- reads it through a parameter of its own, whose descriptor names that
-- parameter alone, so the physical verifier takes the graph.
function M.aMergedPointerIsReadPastTheBlockThatMergesIt()
    local r = runtime()
    local first, second = wordAt(64), wordAt(72)
    local merged = fixture(r, "mergedPointer")
    test.eq(wordAt(first + 8), answers(merged, {64, 1}), "the first link's value")
    test.eq(wordAt(second + 8), answers(merged, {64, 7}), "the second link's value")
    local one = {}
    for index = 1, 8 do
        one[first + 8 + index] = index == 1 and 1 or 0
    end
    test.eq(2, answers(merged, {64, 1}, one), "a value of one")
    local looped = fixture(r, "mergedInLoop")
    test.eq(0, answers(looped, {64, 0}), "no turn of the loop")
    test.eq(wordAt(first + 8), answers(looped, {64, 1}), "one turn reads the first link")
    test.eq(
        wordAt(first + 8) + 2 * wordAt(second + 8),
        answers(looped, {
            64,
            3
        }),
        "the second link from the second turn on"
    )
    -- More shapes of the same, each held to its source written out here.
    local a, b = wordAt(first + 8), wordAt(second + 8)
    local shapes = {
        mergedBeforeLoop = function(count)
            local chosen = count == 3 and b or a
            return count * chosen + chosen
        end,
        -- The loop holds the second link once three turns are left.
        mergedStoredAfterLoop = function(count)
            return count + 1 + (count >= 3 and a or b)
        end,
        swappedInLoop = function(count)
            local x, y, sum = a, b, 0
            for _ = 1, count do
                x, y = y, x
                sum = sum + x
            end

            return sum + y
        end,
        mergedInNestedLoops = function(count)
            local at, sum = a, 0
            for outer = count, 1, -1 do
                for inner = outer, 1, -1 do
                    at = inner == 2 and b or at
                    sum = sum + at
                end
                at = outer == 3 and a or at
            end

            return sum + at
        end
    }
    for name, expected in pairs(shapes) do
        for count = 0, 4 do
            test.eq(expected(count), answers(fixture(r, name), {64, count}), name .. " of " .. count)
        end
    end
end

-- A test written with `not` is compared with false, and guards the read past
-- it as the test it negates does: of a loaded link, one two deep, a parameter
-- and a pointer two paths merge.
function M.aNegatedNilTestGuardsTheReadPastIt()
    local r = runtime()
    local zeros = {}
    for index = 1, 16 do
        zeros[256 + index] = 0
    end
    for _, name in ipairs({"negatedAbsentNext", "negatedPresentNext", "twiceNegatedNext"}) do
        local next = fixture(r, name)
        test.eq(7, answer(next, 256, zeros), name .. ": a null link")
        test.eq(wordAt(wordAt(64) + 8), answer(next, 64), name .. ": the value of the link after")
    end
    for _, name in ipairs({"negatedPresentParameter", "negatedAbsentParameter"}) do
        local parameter = fixture(r, name)
        test.eq(7, answer(parameter, 0), name .. ": a null parameter")
        test.eq(wordAt(64 + 8), answer(parameter, 64), name .. ": the value of the link given")
    end
    local third = fixture(r, "negatedAbsentThird")
    test.eq(1, answer(third, 256, zeros), "a null first link")
    test.eq(wordAt(wordAt(640) + 8), wordAt(NULL_WORD + 8), "the link at 640 is the word that holds null")
    test.eq(wordAt(NULL_WORD + 8), answer(third, 640), "a null second link answers the first link's value")
    local first = wordAt(64)
    local second = wordAt(first)
    local last = wordAt(second)
    test.eq(wordAt(last + 8) + wordAt(second + 8) + wordAt(first + 8), answer(third, 64), "the three links' values")
    local merged = fixture(r, "mergedNegated")
    test.eq(wordAt(wordAt(wordAt(64)) + 8), answers(merged, {64, 1}), "the link after the first")
    test.eq(wordAt(wordAt(wordAt(72)) + 8), answers(merged, {64, 7}), "the link after the second")
end

-- What fixture `name` answers given `arguments` over the image with `words`
-- written at their addresses, each call of `within` run, and the memory it
-- leaves.
local function linked(r, name, arguments, words)
    local memory = {bytes = table.move(image, 1, BYTES, 1, {}), stackBase = STACK}
    for address, word in pairs(words) do
        for byte = 0, 7 do
            memory.bytes[address + byte + 1] = (word >> (byte * 8)) & 255
        end
    end
    local machine, within = fixture(r, name), fixture(r, "within")
    local hooks = {
        call = function(import, _, passed)
            assert(machine.importNames[import]:endswith("within"), machine.importNames[import])
            local result = oracle.run(within, passed, memory, {}, 1000)

            return result.status, result.word, result.word2
        end
    }
    local result = oracle.run(machine, arguments, memory, hooks, 1000)
    test.eq(oracle.OK, result.status)

    return result.word, function(address)
        local word = 0
        for byte = 7, 0, -1 do
            word = word << 8 | memory.bytes[address + byte + 1]
        end

        return word
    end
end

-- A pointer a field holds, bound to a name and given to a call in a later
-- block: the call's input lends no roots there. Each such unit answers and
-- writes what its source says, and the runtime's two that do this are built.
function M.aPointerAFieldHoldsIsReadPastTheBlockThatLoadsIt()
    local r = runtime()
    -- A holder at 64 whose link is at 1024, and the link's words.
    local held = {[64] = 1024, [72] = 10, [1032] = 3, [1040] = 100, [1048] = 200}
    local word, at = linked(r, "fieldPastTest", {64, 8}, held)
    test.eq(word, 11, "the count after")
    test.eq(at(1040), 101, "the value of the row a word past the link")
    test.eq(at(1032), 3)
    local absent = {[64] = 0, [72] = 10}
    test.eq((linked(r, "fieldPastTest", {64, 8}, absent)), 11, "no link")
    word, at = linked(r, "fieldPastTwoTests", {64, 5}, held)
    test.eq(word, 13, "the count and the link's value")
    test.eq(at(1032), 13)
    word, at = linked(r, "fieldPastTwoTests", {64, 128}, held)
    test.eq(word, 10)
    test.eq(at(1032), 10)
    test.eq(at(1048), 210, "the value of the row two words past the link")
    test.eq((linked(r, "fieldPastTwoTests", {64, 5}, absent)), 10, "no link")
    -- A pair at 64 whose first link is at 1024.
    for count = 0, 4 do
        local odd, even = (count + 1) // 2, count // 2
        test.eq((linked(r, "fieldInLoop", {64, count}, held)), odd * 100 + even * 3 + 100, "of " .. count)
    end
    evaluated(r, "nupp.runtime.vm.heap.retire")
    evaluated(r, "nupp.runtime.vm.heap.recycle")
end

-- A loop whose inputs are all known, but whose test is a call's answer, makes each
-- call its source makes, in order, and no other.
function M.aLoopOfKnownInputsCanTestWhatACallAnswers()
    local r = runtime()

    local function run(name, probe)
        local asked = {}
        local result = oracle.run(
            fixture(r, name),
            {},
            {bytes = table.move(image, 1, BYTES, 1, {}), stackBase = STACK},
            {
                call = function(_, _, passed)
                    asked[#asked + 1] = tostring(passed[1])

                    return oracle.OK, probe(passed[1]), 0
                end
            },
            1000
        )
        test.eq(oracle.OK, result.status)

        return result.word .. " after " .. table.concat(asked, " ")
    end

    test.eq(
        run("probedLoop", function()
            return 4
        end),
        "2 after 0 1 2"
    )
    test.eq(
        run("probedLoop", function()
            return 7
        end),
        "9 after 0 1 2 3"
    )
    test.eq(
        run("probedLoops", function(word)
            return word & 1
        end),
        "6 after 0 1 2 3 4 5"
    )
    test.eq(
        run("probedLoops", function()
            return 1
        end),
        "3 after 0 1 2 3 4 5"
    )
end

-- The memory `memory` with `bytes` at address `at`.
local function planted(memory, at, bytes)
    local held = setmetatable({}, {__index = memory.bytes})
    for index, byte in ipairs(bytes) do
        held[at + index] = byte
    end

    return {
        name = memory.name,
        bytes = held,
        over = {
            __index = held,
            __len = function()
                return BYTES
            end
        }
    }
end

-- The first of the arguments of variant 1, a handler's pc.
local HANDLER_PC = 64

-- What handler `name` does with an instruction of each opcode in `opcodes`
-- at its pc, over each memory, operand bytes and callee policy. Answers the
-- runs that ended and the distinct things they did.
local function handlerRuns(r, name, opcodes)
    local machine = evaluated(r, name)
    local ended, seen, distinct = 0, {}, 0
    for _, opcode in ipairs(opcodes) do
        for _, memory in ipairs(IMAGES) do
            for _, operands in ipairs({{1, 2, 3, 4, 5, 0, 0}, {0, 0, 0, 1, 0, 0, 0}}) do
                local base = planted(memory, HANDLER_PC, {opcode, table.unpack(operands)})
                for policy = 1, POLICIES do
                    local did = behaviour(machine, 1, policy, base)
                    if did ~= nil then
                        ended = ended + 1
                        if not seen[did] then
                            seen[did], distinct = true, distinct + 1
                        end
                    end
                end
            end
        end
    end

    return ended, distinct
end

-- A unit of the handler ABI ends in its transfers, a call of its that fails
-- leaves by the failure exit, and each opcode its instruction holds does its
-- own arm. The step function is one, run for every byte an opcode can be.
-- base-passes: only its comparison with `functiongraph` is gone
function M.aHandlerIsBuiltAndEndsInItsTransfers()
    local r = runtime()
    local item = r.resolved[FIXTURE .. ".stepped"]
    test.eq(item.owner.nativeABI, "handler")
    test.eq(item.graph.native.abi, "handler")
    local kinds = {}
    for _, block in ipairs(item.graph.blocks) do
        kinds[block.term.kind] = true
    end
    assert(kinds.dispatch and kinds.enter and kinds.nativeFail, "the handler lacks a transfer")
    local machine = evaluated(r, FIXTURE .. ".stepped")

    local function did(opcode, policy)
        local base = planted(IMAGES[1], HANDLER_PC, {opcode, 0, 0, 0, 0, 0, 0})
        local made = assert(behaviour(machine, 1, policy, base), "opcode " .. opcode .. " runs to no end")

        return made
    end

    local plain = did(0, 2)
    for _, opcode in ipairs({4, 255}) do
        test.eq(did(opcode, 2), plain, "opcode " .. opcode .. " only dispatches")
    end
    for _, opcode in ipairs({1, 2, 3}) do
        assert(did(opcode, 2) ~= plain, "opcode " .. opcode .. " does not run its arm")
    end
    assert(did(1, 2):has("checked(" .. wordAt(136)), did(1, 2))
    local ended, distinct = handlerRuns(r, FIXTURE .. ".stepped", {0, 1, 2, 3, 4})
    assert(ended > 0 and distinct >= 4, "the handler's arms did " .. distinct .. " things")
    local every = {}
    for opcode = 0, 255 do
        every[#every + 1] = opcode
    end
    local step = "nupp.runtime.core.gueststep.step"
    test.eq(r.resolved[step].owner.nativeABI, "handler")
    ended, distinct = handlerRuns(r, step, every)
    assert(distinct >= 64, "the step function's arms did only " .. distinct .. " things")
end

-- The units whose service proves what they return from the operations
-- they lowered: an Arena's constructors and the heap's allocators. With
-- each, a call the proof finds again by its checked node.
local RECORDING = {
    {"nupp.runtime.vm.arena.open", "openWith"},
    {"nupp.runtime.vm.arena.openWith", "mapPages"},
    {"nupp.runtime.vm.heap.allocRaw", "takeSlot"},
    {"nupp.runtime.vm.collector.allocate", "allocRaw"}
}

-- The operations a checked expression lowers to: calls, pointer offsets,
-- views, addresses, field loads and stores. Constants and comparisons are
-- the evaluator's to fold and place.
local SOURCE_OPERATIONS = {
    NativeLeafCall = true,
    PointerOffset = true,
    NativePointerView = true,
    NativeAddress = true,
    NativeFieldLoad = true,
    NativeStore = true,
    NativeWordCast = true
}

-- How many source operations a service kept of graph `g`, and how many the
-- graph's blocks hold.
local function sourceOperations(g)
    local kept, held = 0, 0
    for _, row in ipairs(service.recordedOperations(g)) do
        assert(type(row.node) == "table" and row.node.kind ~= nil, "a " .. row.op .. " kept under no checked node")
        kept = kept + (SOURCE_OPERATIONS[row.op] and 1 or 0)
    end
    for _, block in ipairs(g.blocks) do
        for _, op in ipairs(block.op) do
            held = held + (SOURCE_OPERATIONS[op] and 1 or 0)
        end
    end

    return kept, held
end

-- A unit whose service records its operations is the evaluator's: the
-- service is told of each operation under its checked node, once each, and
-- its proof of the staged return holds of
-- the evaluator's closed graph and fails once that graph is changed.
function M.aServiceThatRecordsItsOperationsProvesTheEvaluatorsGraph()
    local r = runtime()
    for _, unit in ipairs(RECORDING) do
        local name, callee = unit[1], unit[2]
        evaluated(r, name)
        local item = r.resolved[name]
        assert(service.recordsOperations(item.graph), name .. " records nothing")
        local kept, held = sourceOperations(item.graph)
        assert(kept > 0, name .. ": no source operation kept")
        test.eq(kept, held, name .. ": source operations kept")
        -- The proof holds of the graph as built, each time it is asked.
        service.verifyScope(item.graph)
        -- A call the proof names, replaced by one that looks the same.
        local g = units.evaluated(item.owner, item.options, item.profile)
        local replaced = false
        for _, block in ipairs(g.blocks) do
            for at, op in ipairs(block.op) do
                if op == "NativeLeafCall" and block.args[at][1].name == callee then
                    block.args[at] = table.move(block.args[at], 1, #block.args[at], 1, {})
                    replaced = true
                end
            end
        end
        assert(replaced, name .. " does not call " .. callee)
        local ok, why = pcall(service.verifyScope, g)
        assert(not ok and tostring(why):startswith("native service: "), name .. ": a replaced call: " .. tostring(why))
    end
    -- A store of what the unit initializes, given another value.
    for _, name in ipairs({"nupp.runtime.vm.arena.openWith", "nupp.runtime.vm.heap.allocRaw"}) do
        local item = r.resolved[name]
        local g = units.evaluated(item.owner, item.options, item.profile)
        local changed = false
        for _, block in ipairs(g.blocks) do
            for at, op in ipairs(block.op) do
                local args = block.args[at]
                if op == "NativeStore" and args[4].field and not changed then
                    args[3], changed = args[2], true
                end
            end
        end
        assert(changed, name .. " stores no field")
        local ok, why = pcall(service.verifyScope, g)
        assert(not ok and tostring(why):startswith("native service: "), name .. ": a changed store: " .. tostring(why))
    end
end

-- A typed pointer assigned beside another value in one statement is bound
-- by that statement, as the native profile binds each of its names.
function M.aPointerIsAssignedBesideAnotherValue()
    local r = runtime()
    local first, second = wordAt(64), wordAt(72)
    local assigned = fixture(r, "pairAssigned")
    test.eq(wordAt(first + 8), answers(assigned, {64, 1}), "the first link's value")
    test.eq(wordAt(second + 8) + 7, answers(assigned, {64, 7}), "the second link's value and the word")
end

-- A scoped unit that receives an owner is refused for that, whatever else
-- the evaluator makes of it: its calls transfer no owner and its return
-- releases none. The one it builds takes an owner that has no terminal,
-- as an owner's own terminal takes it, which nothing releases.
function M.aScopedUnitThatReceivesAnOwnerIsRefusedButItsTerminal()
    local r = runtime()
    local terminals = 0
    for _, owner in ipairs(r.owners) do
        local name = owner.scope.name .. "." .. owner.name
        local item = r.resolved[name]
        local physical = item.graph.nativePhysical
        local owns, released = false, false
        for index, descriptor in pairs(physical and physical.signature and physical.signature.params or {}) do
            if type(descriptor) == "table" and descriptor.checkedType.tag == "affine" then
                owns = true
                released = released
                    or #(descriptor.checkedType.cleanups or {}) > 0
                    or owner.parameterModes[index] ~= "takes"
            end
        end
        if owns and item.profile ~= basegraph and owner.nativeABI == "leaf" then
            assert(not released, name .. " receives an owner it releases and the evaluator built it")
            terminals = terminals + 1
        end
    end
    assert(terminals > 0, "no scoped unit of the runtime takes an owner nothing releases")
end

-- What the evaluator refuses of a unit, and that it says where: a
-- foreign function read as a value, which is a callee and nothing else; a pointer used
-- as a truth value; nil written to a word that may be nil, refused where it is written
-- and not raised from the builder where the word is read; a cast of a pointer that may
-- be nil; of a unit that holds an owner, a call that
-- takes it and a call lent one no name holds; a numeric `for`; an int32 name written a
-- negation that is no literal, and arithmetic on a foreign function's result of 32
-- bits; a value joined with the Boolean answer of its own test, two kinds and neither
-- of 32 bits; and a pointer to a struct of the frame assigned another's address, alone
-- and beside another value.
-- Every unit that is not refused so is named.
-- base-passes: only its comparison with `functiongraph` is gone
function M.whatAUnitMayNotDoIsRefusedWhereItIsWritten()
    local r = runtime()
    local problems = {}
    for name, reason in pairs(UNBUILT) do
        local item = assert(r.unbuilt[name], "no fixture unit " .. name)
        local ok, why = pcall(units.evaluated, item.owner, item.options, item.profile)
        if ok then
            problems[#problems + 1] = "the evaluator built " .. name
        elseif not tostring(why):find(reason) then
            problems[#problems + 1] = name .. ": " .. tostring(why)
        end
    end
    table.sort(problems)
    assert(#problems == 0, table.concat(problems, "\n"))
end

-- A scoped unit returns what a call in an earlier block answered: the
-- evaluator builds it, with the return staged as the service proves it.
function M.aScopedUnitReturnsAnEarlierBlocksValue()
    local r = runtime()
    local item = assert(r.resolved[FIXTURE .. ".stagedAcrossBlocks"])
    assert(item.profile ~= basegraph, "the unit is not scoped")
    fixture(r, "stagedAcrossBlocks")
end

-- A unit of the runtime's own that does the same, a fixture this suite
-- holds by name: the service proves a return's staging only for the
-- runtime's modules, never for a test unit's, and knows the instruction a
-- return is staged after by its operand list. So this unit is built only
-- while `builder.finish` renames that list in place; were it copied,
-- `units.graph` would raise the failed proof as this suite lowers the
-- runtime.
local PROVEN = "nupp.runtime.vm.weakindex.weakIntegerLookup"

function M.aProvenScopedUnitReturnsAnEarlierBlocksValue()
    local r = runtime()
    local item = assert(r.resolved[PROVEN], "no unit " .. PROVEN)
    assert(item.profile ~= basegraph, "the unit is not scoped")
    assert(not service.isUnitModule(item.owner.scope.name), "the unit's return is not proven")
    -- Its return is staged in a block after the call whose result it is.
    local calls, staged = nil, nil
    for id, block in ipairs(item.graph.blocks) do
        for at, op in ipairs(block.op) do
            if op == "NativeLeafCall" and block.args[at][1].name == "lookup" then
                calls = id
            elseif op == "NativeSelect" then
                staged = id
            end
        end
    end
    assert(calls ~= nil and staged ~= nil and staged ~= calls, "the return is staged where its value is made")
end

-- What a unit calls, in order, run over memory that holds zeros, so its
-- scope reads as clean and its backing as not retained: each callee by its
-- last name, an `open` numbered as it is made and a `close` by the `open`
-- whose answer it is given. Callee `answers[name]` answers that word and
-- any other a new address; the call of `fails`, when given, leaves an error
-- in the scope, as a callee that fails does. With `retained` the scope's
-- backing is retained from the start.
local function calls(r, name, machine, answers, fails, retained)
    local item = r.resolved[name]
    local offsets = service.layout({g = item.graph}).offsets
    local failed = offsets.error
    local memory = {bytes = table.move(blank, 1, BYTES, 1, {}), stackBase = STACK}
    local arguments = {}
    for index = 1, machine.nparams[1] do
        arguments[index] = 512 * index
        if retained then
            -- Whichever argument is the scope.
            memory.bytes[arguments[index] + offsets.retainBacking + 1] = 1
        end
    end
    local trace, opened, opens = {}, {}, 0
    local hooks = {
        call = function(import, _, passed)
            local callee = CALLEEPATTERN:find(machine.importNames[import])?.:get(1)
            local answer = answers and answers[callee] or 3072 + 8 * #trace
            if callee == "open" then
                opens = opens + 1
                opened[answer] = opens
                callee = callee .. opens
            elseif callee == "close" then
                for _, word in ipairs(passed) do
                    callee = opened[word] and "close" .. opened[word] or callee
                end
            end
            trace[#trace + 1] = callee
            if callee == fails then
                -- Whichever argument is the scope, its status says so.
                for _, address in ipairs(arguments) do
                    memory.bytes[address + failed + 1] = 1
                end
            end

            return oracle.OK, answer, 0
        end
    }
    local result = oracle.run(machine, arguments, memory, hooks, 10000)

    return table.concat(trace, " ") .. " -> " .. result.status
end

-- The calls unit `name` makes.
local function releasedIn(r, name, answers, fails, retained)
    return calls(r, name, evaluated(r, name), answers, fails, retained)
end

local function released(r, name, answers, fails, retained)
    return releasedIn(r, FIXTURE .. "." .. name, answers, fails, retained)
end

-- A terminal makes its one call, where the call fails and where it does not,
-- and releases nothing of its own.
local TERMINAL = "nupp.runtime.core.corestrings.close"

function M.aTerminalReleasesNothingOfItsOwn()
    local r = runtime()
    test.eq(releasedIn(r, TERMINAL), "release -> 0")
    test.eq(releasedIn(r, TERMINAL, nil, "release"), "release -> 0")
end

-- A scoped unit that makes an owner releases it as it returns, on each
-- return, after the value it answers is computed.
function M.aScopedUnitReleasesItsOwnerAsItReturns()
    local r = runtime()
    assert(r.resolved[FIXTURE .. ".ownerHeldToReturn"].profile ~= basegraph, "the unit is not scoped")
    test.eq(released(r, "ownerHeldToReturn", {appendString = 0}), "guestheap open1 appendString finish close1 -> 0")
    test.eq(released(r, "ownerHeldToReturn", {appendString = 1}), "guestheap open1 appendString close1 -> 0")
end

-- An owner is released where the block that declares it ends, before what
-- follows the block.
function M.aScopedUnitReleasesItsOwnerWhereItsScopeEnds()
    local r = runtime()
    test.eq(released(r, "ownerReleasedAtScopeEnd"), "guestheap open1 appendString close1 checked -> 0")
end

-- An owner held across a call that fails, or a raise, is released on that
-- failure's edge, with nothing of the unit run after it, and one made by a
-- call that fails was never held.
function M.aScopedUnitReleasesItsOwnerWhereACallFails()
    local r = runtime()
    test.eq(
        released(r, "ownerHeldToReturn", {appendString = 0}, "appendString"),
        "guestheap open1 appendString close1 -> 0"
    )
    test.eq(released(r, "ownerHeldToReturn", nil, "open1"), "guestheap open1 -> 0")
    local raised = released(r, "ownerFromCall", {appendString = 1})
    assert(GUESTHEAPOPENPATTERN:test(raised), raised)
    test.eq(released(r, "ownerFromCall", {appendString = 0}), "guestheap open1 appendString finish close1 -> 0")
end

-- An owner bound in the statement that also binds a call's result is
-- released where that call fails, before any name holds it, and as the
-- unit returns where it does not.
function M.aScopedUnitReleasesAnOwnerItsStatementStillHolds()
    local r = runtime()
    test.eq(released(r, "ownerBesideFailingCall", nil, "checked"), "guestheap open1 checked close1 -> 0")
    test.eq(released(r, "ownerBesideFailingCall"), "guestheap open1 checked close1 -> 0")
end

-- Two owners are released last made first, on a return and on a failure,
-- and a failure between the two releases the one that was made.
function M.aScopedUnitReleasesItsOwnersLastMadeFirst()
    local r = runtime()
    test.eq(released(r, "twoOwners"), "guestheap open1 open2 appendString close2 close1 -> 0")
    test.eq(released(r, "twoOwners", nil, "open2"), "guestheap open1 open2 close1 -> 0")
end

-- A scope whose backing is retained keeps its owners: no release runs.
function M.aScopedUnitKeepsItsOwnerWhereItsBackingIsRetained()
    local r = runtime()
    test.eq(released(r, "ownerHeldToReturn", {appendString = 0}, nil, true), "guestheap open1 appendString finish -> 0")
    test.eq(released(r, "twoOwners", nil, nil, true), "guestheap open1 open2 appendString -> 0")
    -- Nor where a call fails while the first owner is held.
    test.eq(released(r, "twoOwners", nil, "open2", true), "guestheap open1 open2 -> 0")
end

-- A unit that holds owners prepares its failure before it releases them:
-- `heapentry.run`, whose arena is released where the root's start is
-- refused, retains the roots of its construct first.
function M.aUnitThatHoldsOwnersRetainsItsRootsBeforeAFailureReleasesThem()
    local r = runtime()
    local answers = {range = 1, extent = 1 << 20, overlap = 0, base = 2048, start = 0}
    local trace = releasedIn(r, CONSTRUCTS[2], answers)
    assert(OPENCREATEPATTERN:test(trace), trace)
end

-- Nothing but the evaluator builds a unit of the runtime: a unit it
-- refuses is an error that names the unit and says why, a fault of the
-- evaluator's own is raised as it is.
function M.aUnitTheEvaluatorRefusesIsAnErrorThatNamesIt()
    local r = runtime()
    for name, reason in pairs(UNBUILT) do
        local item = r.unbuilt[name]
        local ok, why = pcall(units.graph, item.owner, item.options, item.profile)
        assert(not ok, name .. " was built")
        local prefix = "unit " .. FIXTURE .. "." .. name .. " is not built: "
        test.eq(tostring(why):sub(1, #prefix), prefix)
        assert(tostring(why):sub(#prefix + 1):find(reason), tostring(why))
    end
    local item = r.resolved[FIXTURE .. ".nullLoad"]
    -- Options no session issued: no refusal.
    local copied = {}
    for key, value in pairs(item.options) do
        copied[key] = value
    end
    local ok, why = pcall(units.graph, item.owner, copied, item.profile)
    assert(not ok, "a fault of the evaluator's was hidden")
    assert(tostring(why):has("issued unit options required"), tostring(why))
    assert(not tostring(why):has("is not built"), tostring(why))
end

-- The reviewed heap services (`nativeframecontract.buildHeapServices`),
-- built from a snapshot of the reviewed sources this suite writes: every
-- owner it issues is the evaluator's and verifies. The suite's test build of
-- the same modules, whose units are tested and not proven, is made first and
-- loosens nothing of it.
function M.theReviewedHeapServicesAreTheEvaluators()
    runtime()
    local snapshot = {version = 1, target = "aarch64-apple-darwin", sources = {}}
    for _, path in ipairs(service.reviewedSources()) do
        snapshot.sources[path] = assert(fs.readFile(paths.root .. "/" .. path))
    end
    local directory = paths.root .. "/build/core-heap-services"
    fs.mkdir(paths.root .. "/build")
    fs.mkdir(directory)
    assert(fs.writeFile(directory .. "/snapshot.json", require("serde.json").encodevalue(snapshot)))
    local frames = require("nupp.compiler.vm.nativeframecontract")
    local built = frames.buildHeapServices()
    frames.validateHeapServices(built)
    local count = 0
    for name, item in pairs(built.resolved) do
        count = count + 1
        test.eq(service.isUnitOwner(item.owner), false, name .. " is not proven")
        local ok, problem = pcall(graph.verify, item.graph)
        assert(ok, name .. ": " .. tostring(problem))
    end
    assert(count > 0, "the build issues no owner")
    for _, owner in ipairs(built.entries) do
        local name = owner.scope.name .. "." .. owner.name
        test.eq(built.resolved[name] and built.resolved[name].owner, owner, name .. " is not among the issued owners")
    end
end

return M
