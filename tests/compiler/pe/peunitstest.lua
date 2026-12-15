-- The runtime's native units built by the partial evaluator
-- (nupp.compiler.pe.units): every unit of the runtime's service closure is
-- lowered through `units.graph`, which the evaluator builds, verifies and
-- selects under the owned backend and answers as the unit `functiongraph`
-- builds of the same function does, this suite's differential. A unit the
-- evaluator refuses is an error, and the route summary records that the
-- evaluator built each unit.
local test = require("assert")
local paths = require("helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local service = require("nupp.compiler.vm.nativeservice")
local guestbuild = require("nupp.core.guestbuild")
local units = require("nupp.compiler.pe.units")
local basegraph = require("nupp.compiler.vm.nativegraph")
local cleanup = require("nupp.compiler.vm.nativecleanup")
local sink = require("nupp.compiler.s0.nativegraph")
local fs = require("nupp.compiler.fs")
local lower = require("nupp.compiler.vm.lower")
local oracle = require("nupp.compiler.s0.oracle")
local M = {}

-- Units of this suite's own, built in the runtime's session.
local FIXTURE = "nupp.runtime.core.peunits"
local FIXTURE_PATH = paths.root .. "/tests/compiler/pe/units/nupp/runtime/core/peunits.nupp"
-- Units neither lowering builds, with what the evaluator refuses each for
-- and where, as a pattern: one reads a foreign function as a value, and the
-- rest do what `functiongraph` refuses of a unit.
local UNGUARDED = "^evaluate: unsupported physical graph the verifier refuses %(native physical: nonnull occurrence lacks graph null guard%)"
local REBOUND = "^evaluate: unsupported assignment the native profile refuses %(physical assignment changes checked type, roots or local origin%) in "
local UNBUILT = {
    negatedAbsentNext = UNGUARDED,
    negatedPresentNext = UNGUARDED,
    twiceNegatedNext = UNGUARDED,
    negatedAbsentThird = UNGUARDED,
    negatedPresentParameter = UNGUARDED,
    negatedAbsentParameter = UNGUARDED,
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
    mergedNegated = UNGUARDED,
    steppedToAWord = "^evaluate: unsupported return of a handler that is no transfer at %d+:%d+ "
}
-- The fixture's units of the handler ABI.
local FIXTURE_HANDLERS = {stepped = true, steppedToAWord = true}
local FIXTURE_ROOTS = {
    "nullLoad",
    "presentLoad",
    "nullSlot",
    "nullResult",
    "nullBinding",
    "stagedAcrossBlocks",
    "guardedNext",
    "guardedSecond",
    "guardedStore",
    "guardedParameter",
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
    "stepped"
}

-- The units of the runtime whose failure the native profile prepares, by
-- retaining the roots of a construct before the unit fails
-- (`nativeservice.retainConstructRoots`): no build of the runtime roots
-- them, so this suite does. The second holds owners.
local CONSTRUCTS = {"nupp.runtime.core.cellservice.construct", "nupp.runtime.core.heapentry.run"}

local REPORT = paths.root .. "/build/pe-units-measure.md"

local routed

-- Every unit of the runtime lowered once, as the unit runner lowers it.
local function runtime()
    if routed ~= nil then
        return routed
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
    local routedOwners = {}
    local unbuilt = {}
    for _, owner in ipairs(owners) do
        local name = owner.scope.name .. "." .. owner.name
        owner.nativeABI = handlers[name] and "handler" or "leaf"
        local options = service.options(built.catalog, owner)
        local profile = service.needsCleanup(service.signature(owner, options)) and scoped or basegraph
        if owner.scope.name == FIXTURE and UNBUILT[owner.name] then
            unbuilt[owner.name] = {owner = owner, options = options, profile = profile}
            goto continue
        end
        routedOwners[#routedOwners + 1] = owner
        resolved[name] = {graph = units.graph(owner, options, profile), owner = owner, options = options}
        resolved[name].profile = profile
        ::continue::
    end
    owners = routedOwners
    routed = {built = built, owners = owners, resolved = resolved, summary = units.summary(owners)}
    routed.unbuilt = unbuilt
    routed.roots = entered

    return routed
end

function M.everyUnitTakesOnePathAndTheSummaryCountsThem()
    local r = runtime()
    local made = r.summary
    test.eq(made.format, units.FORMAT)
    test.eq(made.units, #r.owners, "every unit is routed")
    test.eq(made.evaluator + made.functiongraph, made.units)
    local reasoned = 0
    for _, reason in ipairs(made.reasons) do
        reasoned = reasoned + reason.count
    end
    test.eq(reasoned, made.functiongraph, "every unit functiongraph built has one reason")
    local lines = {
        "# Runtime units by lowering",
        "",
        (
            "%d of %d units through the evaluator, %d through functiongraph."
        ):format(made.evaluator, made.units, made.functiongraph),
        "",
        "| Units | Refusal |",
        "| ---: | --- |"
    }
    for _, reason in ipairs(made.reasons) do
        lines[#lines + 1] = ("| %d | %s |"):format(reason.count, (reason.reason:gsub("|", "\\|"):gsub("\n", " ")))
    end
    fs.mkdir(paths.root .. "/build")
    fs.writeFile(REPORT, table.concat(lines, "\n") .. "\n")
    fs.writeFile(paths.root .. "/build/pe-units-measure.json", require("serde.json").encodevalue(made))
    -- The evaluator builds every unit of the runtime. A count of built
    -- units would move with every unit the runtime gains or loses, so the
    -- test names each unit the evaluator refuses instead, and there is none.
    local problems = {}
    local seen = {}
    for _, unit in ipairs(made.list) do
        seen[unit.name] = true
        if unit.path ~= "evaluator" then
            problems[#problems + 1] = unit.name .. ": the evaluator refuses it: " .. tostring(unit.reason)
        end
    end
    table.sort(problems)
    assert(#problems == 0, "the evaluator does not build every unit:\n  " .. table.concat(problems, "\n  "))
    test.eq(made.functiongraph, 0, "no unit is functiongraph's")
    test.eq(made.evaluator, made.units, "the evaluator builds every unit")
    -- The closure is the runtime's own: every function it is entered at is
    -- one of the units counted.
    for _, root in ipairs(r.roots) do
        assert(seen[root], root .. " is not among the routed units")
    end
end

-- The sources the reviewed heap service producer
-- (`nativeframecontract.buildHeapServices`) checks its snapshot against:
-- its closure and the policy that lowers it.
local HEAP_SOURCES = {
    "src/nupp/runtime/vm/arena.nupp",
    "src/nupp/runtime/vm/allocationsites.nupp",
    "src/nupp/runtime/vm/heap.nupp",
    "src/nupp/runtime/vm/collector.nupp",
    "src/nupp/runtime/vm/marking.nupp",
    "src/nupp/runtime/vm/gcweak.nupp",
    "src/nupp/runtime/vm/gcfinal.nupp",
    "src/nupp/runtime/vm/childwalk.nupp",
    "src/nupp/runtime/vm/objectwalk.nupp",
    "src/nupp/runtime/vm/objectconstruct.nupp",
    "src/nupp/runtime/vm/backing.nupp",
    "src/nupp/runtime/vm/weakentries.nupp",
    "src/nupp/runtime/vm/weakindex.nupp",
    "src/nupp/runtime/vm/objectweak.nupp",
    "src/nupp/runtime/vm/objecthash.nupp",
    "src/nupp/runtime/vm/objecttable.nupp",
    "src/nupp/runtime/vm/values.nupp",
    "src/nupp/runtime/core/pagemappings.nupp",
    "src/nupp/runtime/core/servicescope.nupp",
    "src/nupp/runtime/core/resourcejournal.nupp",
    "src/nupp/runtime/core/cellservice.nupp",
    "src/nupp/runtime/core/heapentry.nupp",
    "src/nupp/runtime/core/rootentry.nupp",
    "src/nupp/runtime/core/frameroots.nupp",
    "src/nupp/runtime/core/frames.nupp",
    "src/nupp/runtime/core/arena.nupp",
    "src/nupp/runtime/vm/os.d.nupp",
    "src/nupp/runtime/vm/intrinsics.d.nupp",
    "src/nupp/compiler/vm/nativeservice.nupp",
    "src/nupp/compiler/vm/nativeos.nupp"
}

-- The heap services built from a reviewed catalog, which waives no proof
-- the way a test build's catalog does (`nativeservice.isTestGraph`): every
-- unit goes through the evaluator, its graph is the one the producer
-- issued, and it verifies with every dependent-root check in force.
function M.reviewedHeapServicesBuildThroughTheEvaluator()
    local root = assert(os.getenv("NUPP_COMPILER_ROOT"), "the test runner names the checkout")
    local sources = {}
    for _, path in ipairs(HEAP_SOURCES) do
        sources[path] = assert(fs.readFile(root .. "/" .. path))
    end
    fs.mkdir(root .. "/build/core-heap-services")
    assert(fs.writeFile(
        root .. "/build/core-heap-services/snapshot.json",
        require("serde.json").encodevalue({version = 1, target = "aarch64-apple-darwin", sources = sources})
    ))
    local finalframe = require("nupp.compiler.vm.nativeframecontract")
    local built = finalframe.buildHeapServices()
    finalframe.validateHeapServices(built)
    local count = 0
    for name, item in pairs(built.resolved) do
        assert(units.taken(item.owner) == true, name .. ": " .. tostring(units.taken(item.owner)))
        local ok, why = pcall(graph.verify, item.graph)
        assert(ok, name .. ": " .. tostring(why))
        count = count + 1
    end
    assert(count > 0, "the reviewed catalog has heap services")
end

function M.evaluatedUnitsVerifyAndSelect()
    local r = runtime()
    local context = r.built.session.module("nupp.runtime.core.context")
    for _, owner in ipairs(r.owners) do
        if units.taken(owner) == true then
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

-- The steps a run is given, and the steps both lowerings are given again
-- where only one of them ended within those, or where no run of a unit
-- did: a loop over the whole image ends at its bounds.
local FUEL, LONG_FUEL = 20000, 2000000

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

-- What `machine` does given the arguments of `variant`, with every call it makes
-- answering by `policy` (zero, one, an address that moves on with each call, or a word
-- of all ones), over the memory `base`: its status and result, the calls it made with
-- their arguments, in order, and the memory below the stack it left. A stack address
-- reads as "stack", since two lowerings lay their slots out apart. Under a policy past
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

    return table.concat(
        {
            "status " .. result.status,
            "result " .. word .. " " .. result.word2,
            table.concat(trace, " "),
            written(memory.bytes, base.bytes)
        },
        "\n"
    ), result, failed
end

local function selected(r, name, g)
    local owner = r.resolved[name].owner
    local context = r.built.session.module("nupp.runtime.core.context")

    return sink.compilerGraph(g, owner.name, owner, r.resolved, owner.nativeABI == "handler" and context or nil).machine
end

-- The unit `functiongraph` builds of the function the evaluator built as
-- `name`, selected.
local function reference(r, name)
    local item = r.resolved[name]

    return selected(r, name, lower.functionGraph(item.owner, item.options, item.profile))
end

local PARTS = {"status", "result", "calls", "memory"}

-- What a run did, for a failure: its status, result and calls, cut short,
-- the number of bytes it changed, and where it first differs from `other`,
-- the same run of the other lowering: the part, and that part of this run
-- from the first character that differs. A difference in memory alone, or
-- past where the calls are cut, is shown by that.
local function describe(text, other)
    local mine, theirs = {}, {}
    for part in (text .. "\n"):gmatch("(.-)\n") do
        mine[#mine + 1] = part
    end
    for part in (other .. "\n"):gmatch("(.-)\n") do
        theirs[#theirs + 1] = part
    end
    local head = table.concat(mine, "; ", 1, 3)
    local out = #head > 600 and head:sub(1, 600) .. "..." or head
    out = out .. "; " .. select(2, mine[4]:gsub("=", "")) .. " bytes changed"
    for index, name in ipairs(PARTS) do
        local a, b = mine[index], theirs[index]
        if a ~= b then
            local at = 1
            while at <= #a and a:byte(at) == b:byte(at) do
                at = at + 1
            end
            -- From the start of the call or byte the difference is in.
            local from = at
            while from > 1 and a:sub(from - 1, from - 1) ~= " " do
                from = from - 1
            end
            local rest = a:sub(from, from + 119)

            return ("%s; %s differs first at character %d: %s"):format(out, name, at, rest == "" and "(ends)" or rest)
        end
    end

    return out
end

-- Every unit the evaluator builds answers as `functiongraph`'s unit of the
-- same function does: the same result, the same calls with the same
-- arguments in the same order, and the same memory, for each set of
-- arguments and each way its callees answer, over each memory image. A unit
-- is compared wherever
-- both run to an end, which a failed load or a trap is, and a run only one
-- of them ends is a difference.
function M.evaluatedUnitsAnswerAsFunctiongraphsDo()
    local r = runtime()
    local compared, runs, skipped, differing, differs = 0, 0, {}, {}, {}
    -- Runs neither lowering ended within `FUEL`, which compare nothing, and
    -- the units that have one.
    local unended, unendedUnits = 0, {}
    -- Runs that answered, runs that made a call, runs that made more than
    -- one, and runs that left memory changed.
    local answered, calling, several, storing = 0, 0, 0, 0
    -- Runs in which a call failed while the scope's backing was not retained.
    local failing = 0
    for _, owner in ipairs(r.owners) do
        local name = owner.scope.name .. "." .. owner.name
        if units.taken(owner) == true then
            local mine = selected(r, name, r.resolved[name].graph)
            local ok, theirs = pcall(reference, r, name)
            assert(ok, name .. ": functiongraph does not build it: " .. tostring(theirs))
            local ran, ended = 0, nil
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
            for _, run in ipairs(each) do
                local memory, variant, policy = run[1], run[2], run[3]
                local a, result, failed = behaviour(mine, variant, policy, memory, nil, status)
                local b = behaviour(theirs, variant, policy, memory, nil, status)
                if (a == nil) ~= (b == nil) then
                    a, result, failed = behaviour(mine, variant, policy, memory, LONG_FUEL, status)
                    b = behaviour(theirs, variant, policy, memory, LONG_FUEL, status)
                end
                failing = failing + (a ~= nil and failed and 1 or 0)
                ended = ended or a == nil and result.status or nil
                if a == nil and b == nil then
                    unended = unended + 1
                    if unendedUnits[#unendedUnits] ~= name then
                        unendedUnits[#unendedUnits + 1] = name
                    end
                elseif (a == nil) ~= (b == nil) then
                    ran = ran + 1
                    if not differs[name] then
                        differs[name] = true
                        differing[
                            #differing + 1
                        ] = (
                            "%s (arguments %d, callees %d, memory of %s): only %s runs to an end"
                        ):format(name, variant, policy, memory.name, a and "the evaluator's" or "functiongraph's")
                    end
                elseif a ~= nil then
                    ran = ran + 1
                    answered = answered + (result.status == oracle.OK and 1 or 0)
                    calling = calling + (a:find("^[^\n]*\n[^\n]*\n[^\n]") and 1 or 0)
                    local made = select(2, a:match("^[^\n]*\n[^\n]*\n([^\n]*)"):gsub("%(", ""))
                    several = several + (made > 1 and 1 or 0)
                    storing = storing + (a:find("\n[^\n]+$") and 1 or 0)
                    if a ~= b and not differs[name] then
                        -- The first run of a unit that differs says how.
                        differs[name] = true
                        differing[
                            #differing + 1
                        ] = (
                            "%s (arguments %d, callees %d, memory of %s): evaluator [%s], functiongraph [%s]"
                        ):format(name, variant, policy, memory.name, describe(a, b), describe(b, a))
                    end
                end
            end
            if ran == 0 and ended == oracle.FUEL then
                -- No run ended within the steps the others need.
                local a = behaviour(mine, 1, 1, IMAGES[1], LONG_FUEL)
                local b = behaviour(theirs, 1, 1, IMAGES[1], LONG_FUEL)
                if (a == nil) ~= (b == nil) then
                    ran = 1
                    differing[
                        #differing + 1
                    ] = (
                        "%s (arguments 1, callees 1): only %s runs to an end"
                    ):format(name, a and "the evaluator's" or "functiongraph's")
                elseif a ~= nil then
                    ran = 1
                    if a ~= b then
                        differing[
                            #differing + 1
                        ] = (
                            "%s (arguments 1, callees 1, run long): evaluator [%s], functiongraph [%s]"
                        ):format(name, describe(a, b), describe(b, a))
                    end
                end
            end
            if ran > 0 then
                compared, runs = compared + 1, runs + ran
            else
                skipped[#skipped + 1] = name .. " (status " .. tostring(ended) .. ")"
            end
        end
    end
    fs.mkdir(paths.root .. "/build")
    fs.writeFile(
        paths.root .. "/build/pe-units-differential.md",
        table.concat(
            {
                "# Evaluator-built units compared with functiongraph's",
                "",
                (
                    "%d of %d evaluator-built units compared, over %d runs; %d not run to an end."
                ):format(compared, r.summary.evaluator, runs, #skipped),
                "",
                (
                    "%d runs answered, %d made a call, %d made more than one and %d changed memory; the rest ended at a failed load or a trap."
                ):format(answered, calling, several, storing),
                "",
                failing .. " runs of scoped units had a call fail while the scope's backing was not retained.",
                "",
                (
                    "%d runs of %d units ended in neither lowering within %d steps and compare nothing:"
                ):format(unended, #unendedUnits, FUEL),
                "",
                table.concat(unendedUnits, "\n"),
                "",
                #skipped .. " units with no run that ended:",
                "",
                table.concat(skipped, "\n"),
                "",
                #differing .. " units differ:",
                "",
                table.concat(differing, "\n")
            },
            "\n"
        ) .. "\n"
    )
    print(
        (
            "peunitstest: %d of %d evaluator-built units compared with functiongraph over %d runs, %d more ended in neither"
        ):format(compared, r.summary.evaluator, runs, unended)
    )
    assert(
        #differing == 0,
        #differing .. " units differ from functiongraph's (all in build/pe-units-differential.md):\n" .. table.concat(
            differing,
            "\n",
            1,
            math.min(#differing, 20)
        )
    )
    -- A scoped unit is run past its first status check: a run that makes a
    -- call often makes another.
    assert(storing > 0, "no run changed memory, so none was compared")
    assert(failing > 0, "no run had a call fail, so no release on a failure was compared")
    assert(several * 3 > calling, "only " .. several .. " of " .. calling .. " calling runs made a second call")
    assert(compared == r.summary.evaluator, #skipped .. " units ran to no end: " .. table.concat(skipped, ", "))
end

-- Unit `name`, which the evaluator builds, selected.
local function evaluated(r, name)
    local item = assert(r.resolved[name], "no unit " .. name)
    assert(units.taken(item.owner) == true, name .. " is not the evaluator's: " .. tostring(units.taken(item.owner)))

    return selected(r, name, item.graph)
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
    assert(units.taken(item.owner) == true, name .. " is not the evaluator's: " .. tostring(units.taken(item.owner)))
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
    assert(operations(r, "localStruct"):find(" NativeLocal:voidptr ", 1, true), operations(r, "localStruct"))
    test.eq(8, answer(fixture(r, "localStruct"), 5), "the two fields of the struct")
end

-- A narrow variable written a literal and then a narrow field holds one
-- kind, the literal being a constant of it: the evaluator builds the unit,
-- which answers as the field says and as `functiongraph`'s does.
function M.aVariableWrittenALiteralAndAFieldKeepsItsKind()
    local r = runtime()
    local mine = fixture(r, "narrowWrittenTwice")
    local theirs = reference(r, FIXTURE .. ".narrowWrittenTwice")
    local made = operations(r, "narrowWrittenTwice")
    assert(made:find(" NativeConstant:uint32 ", 1, true), made)
    local field = {}
    for index = 1, 16 do
        field[256 + index] = 0
    end
    test.eq(0, answer(mine, 256, field), "a narrow field of zero")
    test.eq(0, answer(theirs, 256, field), "a narrow field of zero")
    field[265] = 7
    test.eq(7, answer(mine, 256, field), "a narrow field of seven")
    test.eq(7, answer(theirs, 256, field), "a narrow field of seven")
    -- The four bytes after the field are not the field's.
    field[269] = 1
    test.eq(7, answer(mine, 256, field), "a narrow field before other bytes")
    test.eq(answer(theirs, 256, field), answer(mine, 256, field), "as functiongraph's")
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
-- of that kind, as `functiongraph` lowers it, beside the field the unit
-- loads.
function M.aLiteralIsAConstantOfTheThirtyTwoBitsItIsGivenTo()
    local r = runtime()
    local made = operations(r, "narrowLiteral")
    assert(made:find(" NativeConstant:int32 ", 1, true), made)
    local mine = called(fixture(r, "narrowLiteral"), 64, 9)
    test.eq(mine, called(reference(r, FIXTURE .. ".narrowLiteral"), 64, 9))
    assert(mine:find("," .. wordAt(64) .. ",1%)"), mine)
end

-- A literal past the half the two kinds of 32 bits share is a constant of
-- the kind it is given to, as `functiongraph` lowers it: a negated one of
-- int32 and one above the half of uint32, given to a foreign function,
-- bound to a name, assigned to one and compared with a value. Each unit
-- answers as `functiongraph`'s does where its callees answer a small word
-- and where they answer a word of all ones, which a signed kind reads as
-- negative.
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
        assert(made:find(wanted, 1, true), name .. ": " .. made)
        local mine, theirs = fixture(r, name), reference(r, FIXTURE .. "." .. name)
        for _, argument in ipairs({64, zero}) do
            for _, word in ipairs({9, -1, -6}) do
                test.eq(called(mine, argument, word), called(theirs, argument, word), name)
            end
        end
    end

    -- What each call was passed after the callee's address, and the answer.
    local function passed(name, argument, word)
        return (called(fixture(r, name), argument, word):gsub("%(%) ", ""):gsub("%(%-?%d+,", "("))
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
-- cast widens it or a name holds it, as `functiongraph` reads it, and is
-- a word anywhere else.
function M.aForeignResultOfThirtyTwoBitsIsReadAtThatKind()
    local r = runtime()
    local widened = operations(r, "narrowResult")
    assert(widened:find(" NativeHelperCall:uint32 NativeWordCast:uint64 ", 1, true), widened)
    for _, name in ipairs({"narrowBinding", "narrowAssigned"}) do
        local made = operations(r, name)
        assert(made:find(" NativeHelperCall:uint32 ", 1, true), made)
    end
    for _, name in ipairs({"narrowResult", "narrowBinding", "narrowAssigned"}) do
        local mine = called(fixture(r, name), 64, 9)
        test.eq(mine, called(reference(r, FIXTURE .. "." .. name), 64, 9), name)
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
    -- More shapes of the same, each compared with `functiongraph`'s unit
    -- run by run (`evaluatedUnitsAnswerAsFunctiongraphsDo`).
    for _, name in ipairs({"mergedBeforeLoop", "mergedStoredAfterLoop", "swappedInLoop", "mergedInNestedLoops"}) do
        local mine, theirs = fixture(r, name), reference(r, FIXTURE .. "." .. name)
        for count = 0, 4 do
            test.eq(answers(mine, {64, count}), answers(theirs, {64, count}), name .. " of " .. count)
        end
    end
end

-- A pointer a field holds, bound to a name and given to a call in a later
-- block: the call's input lends no roots there, as none passes
-- `functiongraph`'s merge of the binding. Each such unit makes the calls
-- `functiongraph`'s does, run by run, and the runtime's two that do this
-- are the evaluator's.
function M.aPointerAFieldHoldsIsReadPastTheBlockThatLoadsIt()
    local r = runtime()
    for _, name in ipairs({"fieldPastTest", "fieldPastTwoTests", "fieldInLoop"}) do
        local mine, theirs = fixture(r, name), reference(r, FIXTURE .. "." .. name)
        local calling = 0
        for variant = 1, VARIANTS do
            for policy = 1, POLICIES do
                local a = behaviour(mine, variant, policy, IMAGES[1])
                test.eq(a, behaviour(theirs, variant, policy, IMAGES[1]), name .. " of " .. variant .. ", " .. policy)
                calling = calling + (a ~= nil and a:find("within%(") and 1 or 0)
            end
        end
        assert(calling > 0, name .. " called nothing in any run")
    end
    evaluated(r, "nupp.runtime.vm.heap.retire")
    evaluated(r, "nupp.runtime.vm.heap.recycle")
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

-- What the two lowerings of handler `name` do with an instruction of each
-- opcode in `opcodes` at its pc, over each memory, operand bytes and callee
-- policy, compared run by run. Answers the runs that ended and the distinct
-- things they did.
local function handlerRuns(r, name, opcodes)
    local mine, theirs = evaluated(r, name), reference(r, name)
    local ended, seen, distinct = 0, {}, 0
    for _, opcode in ipairs(opcodes) do
        for _, memory in ipairs(IMAGES) do
            for _, operands in ipairs({{1, 2, 3, 4, 5, 0, 0}, {0, 0, 0, 1, 0, 0, 0}}) do
                local base = planted(memory, HANDLER_PC, {opcode, table.unpack(operands)})
                for policy = 1, POLICIES do
                    local a = behaviour(mine, 1, policy, base)
                    local b = behaviour(theirs, 1, policy, base)
                    test.eq(a, b, ("%s: opcode %d, callees %d, memory of %s"):format(name, opcode, policy, memory.name))
                    if a ~= nil then
                        ended = ended + 1
                        if not seen[a] then
                            seen[a], distinct = true, distinct + 1
                        end
                    end
                end
            end
        end
    end

    return ended, distinct
end

-- A unit of the handler ABI is the evaluator's: its transfers end it, a
-- call of its that fails leaves by the failure exit, and it answers as
-- `functiongraph`'s unit does for each opcode its instruction holds. The
-- step function is one, compared for every byte an opcode can be.
function M.aHandlerIsBuiltAndTransfersAsFunctiongraphsDoes()
    local r = runtime()
    local item = r.resolved[FIXTURE .. ".stepped"]
    test.eq(item.owner.nativeABI, "handler")
    test.eq(item.graph.native.abi, "handler")
    local kinds = {}
    for _, block in ipairs(item.graph.blocks) do
        kinds[block.term.kind] = true
    end
    assert(kinds.dispatch and kinds.enter and kinds.nativeFail, "the handler lacks a transfer")
    local ended, distinct = handlerRuns(r, FIXTURE .. ".stepped", {0, 1, 2, 3, 4})
    assert(ended > 0 and distinct >= 4, "the handler's arms did " .. distinct .. " things")
    local every = {}
    for opcode = 0, 255 do
        every[#every + 1] = opcode
    end
    local step = "nupp.runtime.core.gueststep.step"
    test.eq(r.resolved[step].owner.nativeABI, "handler")
    ended, distinct = handlerRuns(r, step, every)
    print(("peunitstest: the step function compared over %d runs that did %d things"):format(ended, distinct))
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

-- The operations a checked expression lowers to that both lowerings make
-- of it alike: calls, pointer offsets, views, addresses, field loads and
-- stores. Constants and comparisons are the evaluator's to fold and place,
-- and a return's releases and status checks differ by what each holds.
local SOURCE_OPERATIONS = {
    NativeLeafCall = true,
    PointerOffset = true,
    NativePointerView = true,
    NativeAddress = true,
    NativeFieldLoad = true,
    NativeStore = true,
    NativeWordCast = true
}

-- How many times a service kept each source operation of graph `g`, by
-- checked node and operation.
local function sourceOperations(g)
    local counts, total = {}, 0
    for _, row in ipairs(service.recordedOperations(g)) do
        if SOURCE_OPERATIONS[row.op] and row.node.kind ~= "returnStmt" then
            counts[row.node] = counts[row.node] or {}
            counts[row.node][row.op] = (counts[row.node][row.op] or 0) + 1
            total = total + 1
        end
    end

    return counts, total
end

-- A unit whose service records its operations is the evaluator's: the
-- service is told of each operation under the checked node `functiongraph`
-- lowers it for, once each, and its proof of the staged return holds of
-- the evaluator's closed graph and fails once that graph is changed.
function M.aServiceThatRecordsItsOperationsProvesTheEvaluatorsGraph()
    local r = runtime()
    for _, unit in ipairs(RECORDING) do
        local name, callee = unit[1], unit[2]
        evaluated(r, name)
        local item = r.resolved[name]
        assert(service.recordsOperations(item.graph), name .. " records nothing")
        local mine, kept = sourceOperations(item.graph)
        local theirs, wanted = sourceOperations(lower.functionGraph(item.owner, item.options, item.profile))
        assert(kept > 0, name .. ": no source operation kept")
        test.eq(kept, wanted, name .. ": source operations kept")
        for node, ops in pairs(theirs) do
            for op, count in pairs(ops) do
                test.eq(mine[node] and mine[node][op], count, name .. ": " .. op .. " of a " .. node.kind)
            end
        end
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
        assert(not ok and tostring(why):find("^native service: "), name .. ": a replaced call: " .. tostring(why))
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
        assert(not ok and tostring(why):find("^native service: "), name .. ": a changed store: " .. tostring(why))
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
            local route = units.taken(owner)
            if released then
                assert(route ~= true, name .. " receives an owner it releases and the evaluator built it")
                assert(tostring(route):find("evaluate: unsupported owner in a scoped unit", 1, true), tostring(route))
            else
                terminals = terminals + 1
                assert(route == true, name .. " is not the evaluator's: " .. tostring(route))
            end
        end
    end
    assert(terminals > 0, "no scoped unit of the runtime takes an owner nothing releases")
end

-- What `functiongraph` refuses of a unit the evaluator refuses too, and says where: a
-- foreign function read as a value, which is a callee and nothing else; a pointer used
-- as a truth value; nil written to a word that may be nil, refused where it is written
-- and not raised from the builder where the word is read; a cast of a pointer that may
-- be nil; and a pointer read behind a nil test written with `not`, whose graph holds no
-- null guard the physical verifier reads; of a unit that holds an owner, a call that
-- takes it and a call lent one no name holds; a numeric `for`; an int32 name written a
-- negation that is no literal, and arithmetic on a foreign function's result of 32
-- bits; a value joined with the Boolean answer of its own test, two kinds and neither
-- of 32 bits; a pointer to a struct of the frame assigned another's address, alone and
-- beside another value; and a merged pointer read behind a nil test written with `not`.
-- Every unit that is not refused so is named.
function M.whatFunctiongraphRefusesOfAUnitIsRefused()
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
        if pcall(lower.functionGraph, item.owner, item.options, item.profile) then
            problems[#problems + 1] = "functiongraph builds " .. name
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
    assert(units.taken(item.owner) == true, PROVEN .. " is not the evaluator's: " .. tostring(units.taken(item.owner)))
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
            local callee = machine.importNames[import]:match("([%w_]+)$")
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

-- The calls of fixture `name`, which the evaluator builds, and that they
-- are the calls of `functiongraph`'s unit of it.
local function releasedIn(r, name, answers, fails, retained)
    local mine = calls(r, name, evaluated(r, name), answers, fails, retained)
    test.eq(mine, calls(r, name, reference(r, name), answers, fails, retained), name)

    return mine
end

local function released(r, name, answers, fails, retained)
    return releasedIn(r, FIXTURE .. "." .. name, answers, fails, retained)
end

-- A terminal the evaluator builds calls what `functiongraph`'s does, where
-- its call fails and where it does not, and releases nothing of its own.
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
    assert(raised:find("^guestheap open1 appendString [%w_]+ close1 %-> 0$"), raised)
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
end

-- A unit that holds owners prepares its failure before it releases them:
-- `heapentry.run`, whose arena is released where the root's start is
-- refused, retains the roots of its construct first, as the unit
-- `functiongraph` builds of it does.
function M.aUnitThatHoldsOwnersRetainsItsRootsBeforeAFailureReleasesThem()
    local r = runtime()
    local answers = {range = 1, extent = 1 << 20, overlap = 0, base = 2048, start = 0}
    local trace = releasedIn(r, CONSTRUCTS[2], answers)
    assert(trace:find(" open1 create [%w ]* start fail retain close1 %-> 0$"), trace)
end

-- Nothing but the evaluator builds a unit of the runtime: a unit it
-- refuses is an error that names the unit and says why, a fault of the
-- evaluator's own is raised as it is, and neither is hidden behind a unit
-- `functiongraph` builds.
function M.aUnitTheEvaluatorRefusesIsAnErrorThatNamesIt()
    local r = runtime()
    test.eq(r.summary.functiongraph, 0, "a unit of the runtime is functiongraph's")
    test.eq(#r.summary.reasons, 0)
    for name, reason in pairs(UNBUILT) do
        local item = r.unbuilt[name]
        local ok, why = pcall(units.graph, item.owner, item.options, item.profile)
        assert(not ok, name .. " was built")
        local prefix = "unit " .. FIXTURE .. "." .. name .. " is not built: "
        test.eq(tostring(why):sub(1, #prefix), prefix)
        assert(tostring(why):sub(#prefix + 1):find(reason), tostring(why))
        test.eq(units.taken(item.owner), nil, name .. " took a path")
    end
    local item = r.resolved[FIXTURE .. ".nullLoad"]
    test.eq(units.taken(item.owner), true)
    -- A session with no checked tree of the unit's module: no refusal.
    local broken = setmetatable(
        {
            nativeUnit = {
                tree = function()
                    error("no tree")
                end,
                module = function()
                    return nil
                end
            }
        },
        {__index = item.options}
    )
    local ok, why = pcall(units.graph, item.owner, broken, item.profile)
    assert(not ok, "a fault of the evaluator's was hidden")
    assert(tostring(why):find("core form: the module was not checked", 1, true), tostring(why))
    assert(not tostring(why):find("is not built", 1, true), tostring(why))
    test.eq(units.taken(item.owner), true, "a fault leaves the unit's route as it was")
end

return M
