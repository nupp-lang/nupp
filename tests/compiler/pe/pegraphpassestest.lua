-- The graph stage's passes one at a time (nupp.compiler.pe.graphstage):
-- each case builds a small graph, runs one pass over it alone, and holds
-- the graph to answering what it answered and leaving the memory it left.
-- The graphs are run by the model of the native operations (graphrun.lua).
local test = require("assert")
local paths = require("tests.helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local graphinline = require("nupp.compiler.pe.graphinline")
local graphstage = require("nupp.compiler.pe.graphstage")
local graphrun = dofile(paths.tests .. "/compiler/pe/graphrun.lua")
local checkMerge = dofile(paths.tests .. "/compiler/pe/mergecheck.lua")
local M = {}

local CONTEXT = 0x100
-- The context's words: one a case reads once, a bound, and the word a loop
-- reads and writes.
local INPUT, BOUND, WORD = 0, 8, 16
local LOAD = {kind = "int64", signed = true, source = "borrowed", width = 8, write = false}
local STORE = {kind = "int64", signed = true, source = "borrowed", width = 8, write = true}

function M.inlinedInstructionsKeepTheCallSitesSourcePosition()
    local callee = graph.newNative({"int64"}, "int64", "leaf")
    local body = graph.block(callee)
    local ownPosition = graph.position(callee, 70, 1)
    local value = graph.emitNative(callee, body, "NativeConstant", {"5"}, "int64", ownPosition)
    body.term = {kind = "return", value = value, edges = {}, pos = ownPosition}

    local caller = graph.newNative({"int64"}, "int64", "leaf")
    local entry = graph.block(caller)
    local before, site, after = graph.position(
        caller,
        10,
        1
    ), graph.position(caller, 11, 1), graph.position(caller, 12, 1)
    local declaration = {abi = "leaf", moduleName = "m", name = "f", params = {"int64"}, result = "int64"}
    local argument = graph.emitNative(caller, entry, "NativeConstant", {"2"}, "int64", before)
    local called = graph.emitNative(caller, entry, "NativeLeafCall", {declaration, argument}, "int64", site)
    local answer = graph.emitNative(caller, entry, "IAdd", {called, argument}, "int64", after)
    entry.term = {kind = "return", value = answer, edges = {}, pos = after}

    local inlined = graphinline.inline(caller, function(target)
        test.eq(target, declaration)
        return callee
    end)
    graph.verify(inlined)
    test.eq(inlined.positions[site].line, 11)
    test.eq(inlined.blocks[1].pos[1], before)
    test.eq(inlined.blocks[1].term.pos, site)
    test.eq(inlined.blocks[2].pos[1], after)
    test.eq(inlined.blocks[2].term.pos, after)
    test.eq(inlined.blocks[3].pos[1], site)
    test.eq(inlined.blocks[3].term.pos, site)
end

function M.handlerKeepsCallsToLeavesWithLocalStorage()
    local callee = graph.newNative({"uint64"}, "uint64", "leaf")
    callee.source = {path = "m.nupp", module = "m", name = "f"}
    local body = graph.block(callee)
    graph.emitNative(callee, body, "NativeStackBytes", {32}, "voidptr")
    body.term = {kind = "return", value = 1, edges = {}, pos = 0}
    graph.verify(callee)

    local caller = graph.newNative(
        {"voidptr", "voidptr", "voidptr", "voidptr", "voidptr", "voidptr"},
        "uint64",
        "handler"
    )
    local entry = graph.block(caller)
    local declaration = {
        abi = "leaf",
        moduleName = "m",
        name = "f",
        params = {"uint64"},
        result = "uint64",
        source = callee.source,
    }
    local argument = graph.emitNative(caller, entry, "NativeConstant", {"1"}, "uint64")
    graph.emitNative(caller, entry, "NativeLeafCall", {declaration, argument}, "uint64")
    entry.term = {kind = "dispatch", args = {1, 2, 3, 4, 5, 6}, edges = {}, pos = 0}
    graph.verify(caller)

    local count = graphstage.inlineUnit(
        caller,
        function(target)
            test.eq(target, declaration)
            return callee
        end,
        graphstage.unitCache()
    )
    test.eq(count, 0)
    test.eq(entry.op[2], "NativeLeafCall")
    graph.verify(caller)
end

function M.scalarRuntimeCallsReuseTheSpecializedLeaf()
    local cache = require("nupp.compiler.pe.cache")
    local service = require("nupp.compiler.vm.nativeservice")
    local units = require("nupp.compiler.pe.units")
    local native = require("nupp.compiler.vm.nativegraph")
    local sink = require("nupp.compiler.backend.nativegraph")
    local module = "nupp.runtime.core.coreintegers"
    local build = service.buildUnits(
        {{moduleName = module, path = paths.root .. "/src/nupp/runtime/core/coreintegers.nupp"}},
        {{module, "arithmetic"}}
    )

    local function lowered(name)
        local owner = assert(build.session.module(module).functions[name])
        owner.nativeABI = "leaf"
        return {owner = owner, graph = units.graph(owner, service.options(build.catalog, owner), native)}
    end

    local callee = module .. ".modulo"
    local resolved = {[callee] = lowered("modulo")}
    local decisions = graphstage.unitCache()
    for _ = 1, 2 do
        local caller = lowered("arithmetic")
        local compiled = sink.compilerGraph(caller.graph, "arithmetic", caller.owner, resolved, nil, nil, function(
            g,
            resolve
        )
            test.eq(graphstage.inlineUnit(g, resolve, decisions), 1)
            graphstage.foldUnit(g)
        end)
        test.eq(compiled.callees[callee], nil)
    end
    local counts = cache.stats(decisions)
    test.eq(counts.misses, 1)
    test.eq(counts.hits, 1)
end

-- A leaf graph of the handler's six parameters, the fifth the context,
-- and what builds it: `emit`, `literal`, `load` and `store` of a context
-- word, `block` of as many parameters (of `kind`, an integer otherwise),
-- and the terminators.
local function builder()
    local g = graph.newNative({"voidptr", "voidptr", "voidptr", "voidptr", "voidptr", "voidptr"}, "int64", "leaf")
    local make = {g = g}

    function make.emit(b, op, args, kind)
        return graph.emitNative(g, b, op, args, kind)
    end

    function make.literal(b, value)
        return make.emit(b, "NativeConstant", {tostring(value)}, "int64")
    end

    function make.load(b, offset, contract)
        return make.emit(b, "NativeLoad", {5, make.literal(b, offset), contract or LOAD}, "int64")
    end

    function make.store(b, offset, value, contract)
        make.emit(b, "NativeStore", {5, make.literal(b, offset), value, contract or STORE})
    end

    function make.block(count, kind)
        local b = graph.block(g)
        for i = 1, count do
            b.params[i] = graph.nativeValue(g, kind or "int64")
        end

        return b
    end

    function make.jump(b, to, args)
        b.term = {kind = "jump", edges = {{target = to.id, args = args}}, pos = 0}
    end

    function make.branch(b, value, yes, yesArgs, no, noArgs)
        b.term = {
            kind = "branch",
            value = value,
            edges = {{target = yes.id, args = yesArgs}, {target = no.id, args = noArgs}},
            pos = 0
        }
    end

    function make.answer(b, value)
        b.term = {kind = "return", value = value, edges = {}, pos = 0}
    end

    return make
end

-- `g` through pass `name` alone, once, held to leaving every block reading
-- only its own values: how many changes the pass made.
local function ran(g, name)
    local report = graphstage.optimize(g, {pipeline = {{name = name, passes = {name}}}, check = true})
    return report.passes[name].changes
end

function M.leafPassKeepsAnArgumentForABlockLocalValue()
    local g = graph.newNative({"int64"}, "int64", "leaf")
    local entry, exit = graph.block(g), graph.block(g)
    local result = graph.emitNative(g, entry, "IAdd", {1, 1}, "int64")
    local received = graph.nativeValue(g, "int64")
    entry.term = {kind = "jump", edges = {{target = exit.id, args = {result}}}, pos = 0}
    exit.params[1] = received
    exit.term = {kind = "return", value = received, edges = {}, pos = 0}

    test.eq(ran(g, "parameters"), 0)
    graph.verify(g)
    test.eq(graphrun.run(g, {21}), 42)
end

-- What `g` answers over a context of `words`, and the context it leaves.
local function answer(g, words)
    local memory = {}
    for offset, word in pairs(words) do
        memory[CONTEXT + offset] = word
    end

    return graphrun.run(g, {0, 0, 0, 0, CONTEXT, 0}, nil, 100000, memory), memory
end

-- Holds `g` to answering and leaving what `reference` does, over each
-- context of `contexts`.
local function same(g, reference, contexts, label)
    for at, words in ipairs(contexts) do
        local expected, left = answer(reference, words)
        local got, memory = answer(g, words)
        test.eq(got, expected, ("%s: context %d"):format(label, at))
        for address, word in pairs(left) do
            test.eq(memory[address], word, ("%s: context %d, word at %d"):format(label, at, address))
        end
    end
end

local function mergeFixture()
    local make = builder()
    local g = make.g
    g.source = {path = "merge.nupp", module = "fixture.merge", name = "arith"}
    local entry, first, second, other, join = make.block(0), make.block(2), make.block(2), make.block(2), make.block(2)
    local input = make.load(entry, INPUT)
    local bound = make.load(entry, BOUND)
    local positive = make.emit(entry, "NativeICmp", {input, make.literal(entry, 0), ">"}, "boolean")
    make.branch(entry, positive, first, {bound, input}, other, {bound, input})

    local total = make.emit(first, "IAdd", first.params, "int64")
    make.store(first, WORD, total)
    make.jump(first, second, {first.params[2], total})

    local firstStore = graph.position(g, 10, 1)
    local lastStore = graph.position(g, 11, 1)
    local offset = make.literal(second, WORD)
    graph.emitNative(g, second, "NativeStore", {5, offset, second.params[1], STORE}, nil, firstStore)
    graph.emitNative(g, second, "NativeStore", {5, offset, second.params[2], STORE}, nil, lastStore)
    make.jump(second, join, {second.params[2], second.params[1]})
    second.term.pos = graph.position(g, 12, 1)

    make.jump(other, join, other.params)
    local result = make.emit(join, "ISub", join.params, "int64")
    make.answer(join, result)

    return g
end

function M.oneBlockMergePreservesClosedValuesAndEffects()
    local before, after = mergeFixture(), mergeFixture()
    graph.verify(before)
    test.eq(ran(after, "merge"), 1)
    test(checkMerge(before, after, 2))
    same(after, before, {{[INPUT] = 3, [BOUND] = 8}, {[INPUT] = -3, [BOUND] = 8}}, "checked merge")
end

function M.theMergeCheckerRejectsUnprovedRewrites()
    local before = mergeFixture()

    local function rejected(mutate, why)
        local after = mergeFixture()
        test.eq(ran(after, "merge"), 1)
        mutate(after)
        local accepted, problem = checkMerge(before, after, 2)
        test.eq(accepted, false)
        test(tostring(problem):find(why, 1, true), tostring(problem))
    end

    rejected(
        function(after)
            local body = after.blocks[2]
            local first, second = #body.op - 1, #body.op
            body.args[first], body.args[second] = body.args[second], body.args[first]
        end,
        "instruction operand changed"
    )
    rejected(
        function(after)
            local body = after.blocks[2]
            body.args[#body.op][3] = before.blocks[3].params[2]
        end,
        "SSA value used outside its closed block"
    )
    rejected(
        function(after)
            local body = after.blocks[2]
            body.args[#body.op][4] = {kind = "int64", signed = true, source = "borrowed", width = 4, write = true}
        end,
        "instruction operand changed"
    )
    rejected(
        function(after)
            local args = after.blocks[2].term.edges[1].args
            args[1], args[2] = args[2], args[1]
        end,
        "terminator or successor arguments changed"
    )
    rejected(
        function(after)
            local body = after.blocks[2]
            body.pos[#body.pos] = body.pos[#body.pos - 1]
        end,
        "instruction metadata changed"
    )
    rejected(
        function(after)
            after.positions[1].line = 99
        end,
        "graph metadata changed"
    )
    rejected(
        function(after)
            after.blocks[2].op[#after.blocks[2].op] = "NativeHelperCall"
        end,
        "unsupported opcode"
    )

    local after = mergeFixture()
    test.eq(ran(after, "merge"), 1)
    before.blocks[4].term.edges[1].target = 3
    local accepted, problem = checkMerge(before, after, 2)
    test.eq(accepted, false)
    test(tostring(problem):find("target lacks one predecessor", 1, true), tostring(problem))

    before = mergeFixture()
    before.certificates[1] = {}
    accepted, problem = checkMerge(before, after, 2)
    test.eq(accepted, false)
    test(tostring(problem):find("unsupported instruction certificates", 1, true), tostring(problem))
end

-- The scalar lowerer already avoids the trivial forwarding blocks in these
-- graphs. Put one at the true edge of the first branch, passing its original
-- arguments through unchanged, so the merge moves actual lowered code.
local function addForwardingBlock(g)
    local branch = g.blocks[1].term
    if branch.kind == "jump" then
        branch = g.blocks[branch.edges[1].target].term
    end
    test.eq(branch.kind, "branch")
    local edge = branch.edges[1]
    local previousTarget = g.blocks[edge.target]
    test(#previousTarget.op > 0, "the merge must move lowered instructions")
    local relay = graph.block(g)
    for i, value in ipairs(previousTarget.params) do
        relay.params[i] = graph.nativeValue(g, g.exactTypes[value])
    end
    edge.target = relay.id
    relay.term = {kind = "jump", edges = {{target = previousTarget.id, args = relay.params}}, pos = 0}

    return relay.id
end

function M.theMergeCheckerAcceptsLoweredScalarGraphs()
    local now = assert(os.monotonic)
    local start = now()
    local nativeunit = require("nupp.compiler.vm.nativeunit")
    local units = require("nupp.compiler.pe.units")
    local native = require("nupp.compiler.vm.nativegraph")
    -- The session snapshots its project. Only this fixture contributes
    -- declarations to the two scalar graphs under the time limit.
    local root, name = paths.root .. "/tests/compiler/pe/merge", "nupp.core.pemerge"
    local session = nativeunit.session(
        root,
        {{moduleName = name, path = root .. "/nupp/core/pemerge.nupp"}},
        "aarch64-apple-darwin",
        {"."},
        true
    )
    local fixture = session.module(name)
    for fn, inputs in pairs({adjust = {{7, 4, 3}, {2, 4, 6}}, progress = {{0, 3, 0}, {4, 3, 13}, {5, 1, 15}}}) do
        local owner = assert(fixture.exports[fn])
        local options = session.options(owner, "leaf")
        local before, after = units.graph(owner, options, native), units.graph(owner, options, native)
        local source = addForwardingBlock(before)
        test.eq(addForwardingBlock(after), source)
        graph.verify(before)
        test.eq(ran(after, "merge"), 1)
        test(checkMerge(before, after, source))
        for _, input in ipairs(inputs) do
            test.eq(graphrun.run(before, {input[1], input[2]}), input[3], fn)
            test.eq(graphrun.run(after, {input[1], input[2]}), input[3], fn)
        end
    end
    test(now() - start <= 60000, "block merge verification exceeded 60 seconds")
end

-- A block that tests a flag and answers the context's word and a hundred,
-- or less a hundred, entered three ways: with the flag a literal, with the
-- truth the entry branched on, and with a word nothing is known of.
local function flagged()
    local make = builder()
    local emit, literal = make.emit, make.literal
    local entry, set, other, test1 = make.block(0), make.block(1), make.block(1), make.block(2)
    local direct, yes, no = make.block(2, "boolean"), make.block(1), make.block(1)
    -- `direct` takes a truth and a word.
    direct.params[2] = graph.nativeValue(make.g, "int64")

    local word = make.load(entry, INPUT)
    local negative = emit(entry, "NativeICmp", {word, literal(entry, 0), "<"}, "boolean")
    make.branch(entry, negative, set, {word}, other, {word})

    -- A literal flag, and a word that is more than twenty or not.
    make.jump(set, test1, {literal(set, 1), set.params[1]})
    local big = emit(other, "NativeICmp", {other.params[1], literal(other, 20), ">"}, "boolean")
    make.branch(other, big, direct, {big, other.params[1]}, test1, {other.params[1], other.params[1]})

    local flag = emit(test1, "NativeICmp", {test1.params[1], literal(test1, 0), "~="}, "boolean")
    make.branch(test1, flag, yes, {test1.params[2]}, no, {test1.params[2]})
    make.branch(direct, direct.params[1], yes, {direct.params[2]}, no, {direct.params[2]})

    make.answer(yes, emit(yes, "IAdd", {yes.params[1], literal(yes, 100)}, "int64"))
    make.answer(no, emit(no, "ISub", {no.params[1], literal(no, 100)}, "int64"))

    return make.g, {set = set, other = other, test = test1, direct = direct, yes = yes}
end

function M.test_thread_sends_an_edge_past_a_branch_it_decides()
    local g, blocks = flagged()
    test.eq(ran(g, "thread"), 2, "two edges threaded")
    test.eq(blocks.set.term.edges[1].target, blocks.yes.id, "a literal flag decides")
    test.eq(blocks.other.term.edges[1].target, blocks.yes.id, "a branch's own truth decides")
    test.eq(blocks.other.term.edges[2].target, blocks.test.id, "a word nothing is known of does not")
    same(g, flagged(), {{[INPUT] = -5}, {[INPUT] = 0}, {[INPUT] = 7}, {[INPUT] = 21}}, "thread")
    test.eq(ran(g, "thread"), 0, "taken once")
end

-- A block that writes value-window slot 1, calls `callee` with the context
-- and answers what it then reads from the slot: the graph, the block, the
-- value written and the call's place in the block.
local function calling(effects, reread)
    local make = builder()
    local read = {class = "v", kind = "uint64", width = 8, write = false}
    local write = {class = "v", kind = "uint64", width = 8, write = true}
    local callee = {abi = "leaf", moduleName = "m", name = "f", params = {"voidptr"}, result = "uint64"}
    local entry = make.block(0)
    local slot = make.literal(entry, 1)
    local written = make.emit(entry, "NativeConstant", {"7"}, "uint64")
    make.emit(entry, "FrameSlotWrite", {6, 2, slot, written, write})
    make.emit(entry, "NativeLeafCall", {callee, 5}, "uint64")
    make.answer(entry, make.emit(entry, "FrameSlotRead", {6, 2, slot, read}, "uint64"))
    make.g.effects, make.g.reread = effects, reread

    return make.g, entry
end

-- Where `op` is first in `b`, or nil.
local function first(b, op)
    for at, each in ipairs(b.op) do
        if each == op then
            return at
        end
    end

    return nil
end

-- A call that finds the window in memory may write a slot: where the
-- graph asks, the slot's value is read again after it, and what was
-- written before is not carried past.
function M.test_promote_reads_a_slot_again_after_a_call_that_may_write_it()
    local g, entry = calling(nil, true)
    graphstage.promote(g)
    local call = assert(first(entry, "NativeLeafCall"))
    test(first(entry, "FrameSlotWrite") < call, "the slot is written back before the call")
    local read
    for at = call + 1, #entry.op do
        if entry.op[at] == "FrameSlotRead" then
            read = entry.dst[at]
        end
    end
    test(read ~= nil, "the slot is read after the call")
    test.eq(entry.term.value, read, "the block answers what it read")

    -- A call that only reads, and is not handed the frame, leaves the
    -- window as it was: the value written is the slot's.
    local kept, keptEntry = calling({["m.f"] = "reads"}, true)
    graphstage.promote(kept)
    local keptWrite = assert(first(keptEntry, "FrameSlotWrite"))
    test.eq(keptEntry.term.value, keptEntry.args[keptWrite][4], "a reading call carries the value past")

    -- A graph that does not ask takes the call to leave the window alone.
    local trusted, trustedEntry = calling(nil, false)
    graphstage.promote(trusted)
    local trustedWrite = assert(first(trustedEntry, "FrameSlotWrite"))
    test.eq(trustedEntry.term.value, trustedEntry.args[trustedWrite][4], "a trusted call carries the value past")
end

return M
