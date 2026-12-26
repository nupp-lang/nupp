-- The graph stage's passes one at a time (nupp.compiler.pe.graphstage):
-- each case builds a small graph, runs one pass over it alone, and holds
-- the graph to answering what it answered and leaving the memory it left.
-- The graphs are run by the model of the native operations (graphrun.lua).
-- pegraphstagetest runs the whole pipeline over derived handlers, which
-- make only the shapes the handlers have; these are the shapes a pass
-- allows, whether or not a handler makes them yet.
local test = require("assert")
local paths = require("tests.helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local bitfacts = require("nupp.compiler.pe.bitfacts")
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

    local inlined = graphstage.inline(caller, function(target)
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

local function count(b, name)
    local found = 0
    for _, op in ipairs(b.op) do
        if op == name then
            found = found + 1
        end
    end

    return found
end

-- A loop whose header loads the context's word and adds it to a sum, ten
-- times round, and answers the sum. The header goes on to a second block,
-- which goes back to it. `shape` says what else the loop does:
--   own      the header goes back to itself every other time round
--   bumps    the header stores the word and one, after it loads it
--   stores   the second block stores the sum as the word
--   narrow   the loads and stores are of the word's low four bytes
--   unsigned the second block loads the word's low four bytes unsigned and
--            adds them to the sum, where the header loads them signed
local function summing(shape)
    local make = builder()
    local emit, literal = make.emit, make.literal
    local width = (shape.narrow or shape.unsigned) and 4 or 8
    local load = {kind = "int64", signed = true, source = "borrowed", width = width, write = false}
    local store = {kind = "int64", signed = true, source = "borrowed", width = width, write = true}

    local entry, head, second, done = make.block(0), make.block(2), make.block(2), make.block(1)
    local zero = literal(entry, 0)
    make.jump(entry, head, {zero, zero})

    local i, sum = head.params[1], head.params[2]
    local word = make.load(head, WORD, load)
    if shape.bumps then
        make.store(head, WORD, emit(head, "IAdd", {word, literal(head, 1)}, "int64"), store)
    end
    local added = emit(head, "IAdd", {sum, word}, "int64")
    local stepped = emit(head, "IAdd", {i, literal(head, 1)}, "int64")
    if shape.own then
        local low = emit(head, "IAnd", {stepped, literal(head, 1)}, "int64")
        local odd = emit(head, "NativeICmp", {low, literal(head, 0), "~="}, "boolean")
        make.branch(head, odd, head, {stepped, added}, second, {stepped, added})
    else
        make.jump(head, second, {stepped, added})
    end

    i, sum = second.params[1], second.params[2]
    if shape.stores then
        -- More than four bytes hold, so a narrow store keeps only part.
        make.store(second, WORD, emit(second, "IAdd", {sum, literal(second, 0x300000000)}, "int64"), store)
    end
    if shape.unsigned then
        local unsigned = {kind = "int64", signed = false, source = "borrowed", width = 4, write = false}
        sum = emit(second, "IAdd", {sum, make.load(second, WORD, unsigned)}, "int64")
    end
    local more = emit(second, "NativeICmp", {i, literal(second, 10), "<"}, "boolean")
    make.branch(second, more, head, {i, sum}, done, {sum})
    make.answer(done, done.params[1])

    return make.g, head
end

-- Contexts whose word is small, negative in its low four bytes, and wider
-- than four bytes.
local WORDS = {{[WORD] = 5}, {[WORD] = 0xfffffff0}, {[WORD] = 0x7000000012}}

function M.test_carry_passes_round_the_word_a_header_loads()
    for _, shape in ipairs({{}, {own = true}, {stores = true}, {stores = true, own = true}, {unsigned = true}}) do
        local label = next(shape) or "plain"
        local g, head = summing(shape)
        test.eq(ran(g, "carry"), 1, label .. ": taken")
        test.eq(count(head, "NativeLoad"), 0, label .. ": the header loads nothing")
        test.eq(#head.params, 3, label .. ": the header takes the word")
        same(g, summing(shape), WORDS, label)
    end
end

-- The header's own way back passes the word as the header leaves it: what
-- it stored, not what it loaded.
function M.test_carry_passes_what_the_header_stored_round_its_own_edge()
    for _, shape in ipairs({{bumps = true, own = true}, {bumps = true}, {bumps = true, own = true, stores = true}}) do
        local label = shape.stores and "stores" or shape.own and "own" or "bumps"
        local g, head = summing(shape)
        test.eq(ran(g, "carry"), 1, label .. ": taken")
        test.eq(count(head, "NativeLoad"), 0, label .. ": the header loads nothing")
        same(g, summing(shape), WORDS, label)
    end
end

-- A store of fewer bytes than its value has leaves memory holding part of
-- the value, and a load of other signedness reads another word.
function M.test_carry_passes_only_the_word_a_load_would_read()
    for _, shape in ipairs({{narrow = true, stores = true}, {narrow = true, bumps = true, own = true}}) do
        local label = shape.bumps and "narrow bump" or "narrow store"
        local g = summing(shape)
        ran(g, "carry")
        same(g, summing(shape), WORDS, label)
    end
    -- The second block's unsigned load is not the header's signed one: the
    -- block takes the word from the header and still loads its own.
    local g, head = summing({unsigned = true})
    test.eq(ran(g, "carry"), 1, "unsigned: taken")
    test.eq(#g.blocks[head.id + 1].params, 3, "unsigned: the second block takes the word")
    same(g, summing({unsigned = true}), WORDS, "unsigned")
end

-- A loop that counts to the context's bound, adding to a sum each time
-- round a product: of a word the entry loaded and three, or where `varies`
-- of the count and three. It tests the count in its header and steps it in
-- a second block.
local function multiplying(varies)
    local make = builder()
    local emit, literal = make.emit, make.literal
    local entry, head, body, done = make.block(0), make.block(4), make.block(4), make.block(1)
    local zero = literal(entry, 0)
    make.jump(entry, head, {zero, zero, make.load(entry, INPUT), make.load(entry, BOUND)})

    local p = head.params
    local more = emit(head, "NativeICmp", {p[1], p[4], "<"}, "boolean")
    make.branch(head, more, body, {p[1], p[2], p[3], p[4]}, done, {p[2]})

    p = body.params
    local product = emit(body, "NativeIMul", {varies and p[1] or p[3], literal(body, 3)}, "int64")
    local added = emit(body, "IAdd", {p[2], product}, "int64")
    local stepped = emit(body, "IAdd", {p[1], literal(body, 1)}, "int64")
    make.jump(body, head, {stepped, added, p[3], p[4]})
    make.answer(done, done.params[1])

    return make.g, entry, body
end

local COUNTS = {
    {[INPUT] = 7, [BOUND] = 0},
    {[INPUT] = 7, [BOUND] = 1},
    {[INPUT] = -3, [BOUND] = 2},
    {[INPUT] = 11, [BOUND] = 9}
}

function M.test_hoist_makes_before_a_loop_what_the_loop_does_not_change()
    local g, entry, body = multiplying(false)
    test.eq(ran(g, "hoist"), 1, "taken")
    test.eq(count(body, "NativeIMul"), 0, "the loop multiplies nothing")
    test.eq(count(entry, "NativeIMul"), 1, "the entry multiplies once")
    same(g, multiplying(false), COUNTS, "hoist")
    -- What is left reads the count or the sum.
    test.eq(ran(g, "hoist"), 0, "taken once")

    local varying = multiplying(true)
    test.eq(ran(varying, "hoist"), 0, "a product of the count is left")
end

function M.test_peel_copies_a_loop_before_itself()
    local g, entry = multiplying(false)
    local head = entry.term.edges[1].target
    test.eq(ran(g, "peel"), 2, "both blocks copied")
    test.eq(#g.blocks, 6, "two blocks added")
    test.eq(entry.term.edges[1].target, 5, "the entry enters the copy")
    for _, e in ipairs(g.blocks[6].term.edges) do
        test.eq(e.target, head, "the copy goes round into the loop")
    end
    same(g, multiplying(false), COUNTS, "peel")
end

-- A loop that counts in the low sixteen bits of a word it passes round
-- with a tag above them, from the context's word to ten, and answers the
-- count: the header masks the tag off, the second block puts it on.
-- Where `bare` the second block passes the count round with no tag.
local function tagged(bare)
    local make = builder()
    local emit, literal = make.emit, make.literal
    local entry, head, body, done = make.block(0), make.block(1), make.block(1), make.block(1)
    make.jump(entry, head, {make.load(entry, INPUT)})

    local counted = emit(head, "IAnd", {head.params[1], literal(head, 0xffff)}, "int64")
    local more = emit(head, "NativeICmp", {counted, literal(head, 10), "<"}, "boolean")
    make.branch(head, more, body, {counted}, done, {counted})

    local stepped = emit(body, "IAdd", {body.params[1], literal(body, 1)}, "int64")
    local passed = bare and stepped or emit(body, "IOr", {stepped, literal(body, 0x70000)}, "int64")
    make.jump(body, head, {passed})
    make.answer(done, done.params[1])

    return make.g, head, body
end

function M.test_rotate_masks_at_a_loops_end_what_its_header_masked()
    local contexts = {{[INPUT] = 0}, {[INPUT] = 0x30004}, {[INPUT] = 10}, {[INPUT] = 0x5ffff}}
    local g, head, body = tagged(false)
    test.eq(ran(g, "rotate") > 0, true, "taken")
    test.eq(count(head, "IAnd"), 0, "the header masks nothing")
    test.eq(count(body, "IAnd"), 1, "the second block masks what it tagged")
    same(g, tagged(false), contexts, "rotate")

    local bare = tagged(true)
    test.eq(ran(bare, "rotate"), 0, "a word passed round with no tag is left")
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

-- A word with a tag put on, tested for being zero: it never is. Where
-- `bare` the word has no tag. What is not zero answers its low byte
-- masked again to sixteen bits, which clears nothing.
local function testing(bare)
    local make = builder()
    local emit, literal = make.emit, make.literal
    local entry, none, some = make.block(0), make.block(0), make.block(1)
    local word = make.load(entry, INPUT)
    local tagged = bare and word or emit(entry, "IOr", {word, literal(entry, 0x7fff000000000000)}, "int64")
    local nothing = emit(entry, "NativeICmp", {tagged, literal(entry, 0), "=="}, "boolean")
    make.branch(entry, nothing, none, {}, some, {tagged})
    make.answer(none, literal(none, -1))

    local low = emit(some, "IAnd", {some.params[1], literal(some, 0xff)}, "int64")
    local again = emit(some, "IAnd", {low, literal(some, 0xffff)}, "int64")
    make.answer(some, again)

    return make.g, entry, some, low
end

function M.test_bits_decides_a_test_the_bits_of_a_word_settle()
    local contexts = {{[INPUT] = 0}, {[INPUT] = 0x1234}, {[INPUT] = -1}}
    local g, entry, some, low = testing(false)
    test.eq(ran(g, "bits"), 2, "a branch and a mask")
    test.eq(entry.term.kind, "jump", "the branch is a jump")
    test.eq(entry.term.edges[1].target, some.id, "to where a word that is not zero goes")
    test.eq(some.term.value, low, "the second mask is the first")
    same(g, testing(false), contexts, "bits")

    local bare, bareEntry = testing(true)
    test.eq(ran(bare, "bits"), 1, "bare: the mask alone")
    test.eq(bareEntry.term.kind, "branch", "a word nothing is known of is still tested")
    same(bare, testing(true), contexts, "bare")
end

-- The reader is listed before its predecessor, so its parameter gains a
-- fact after the reader's first visit.
local function lateBitFact()
    local make = builder()
    local emit, literal = make.emit, make.literal
    local entry = make.block(0)
    local reader = make.block(1)
    local provider = make.block(0)
    local yes, no = make.block(0), make.block(0)
    make.jump(entry, provider, {})
    local word = make.load(provider, INPUT)
    local mask = literal(provider, 0x1000)
    local tagged = emit(provider, "IOr", {word, mask}, "int64")
    make.jump(provider, reader, {tagged})
    local test = emit(reader, "NativeICmp", {reader.params[1], literal(reader, 0), "~="}, "boolean")
    make.branch(reader, test, yes, {}, no, {})
    make.answer(yes, literal(yes, 1))
    make.answer(no, literal(no, 0))

    return make.g, reader, yes
end

-- base-passes: preserves late-edge propagation.
function M.test_bits_revisits_a_block_after_a_late_edge()
    local g, reader, yes = lateBitFact()
    test.eq(ran(g, "bits"), 1)
    test.eq(reader.term.kind, "jump")
    test.eq(reader.term.edges[1].target, yes.id)
    same(g, lateBitFact(), {{[INPUT] = 0}, {[INPUT] = -1}}, "bits through a late edge")
end

-- base-passes: the back edge must weaken an initially exact value.
function M.test_bits_revisits_reads_when_a_self_edge_weakens_a_fact()
    local make = builder()
    local entry, loop, done = make.block(0), make.block(1), make.block(1)
    make.jump(entry, loop, {make.literal(entry, 3)})
    local low = make.emit(loop, "IAnd", {loop.params[1], make.literal(loop, 1)}, "int64")
    local again = make.emit(loop, "NativeICmp", {make.load(loop, INPUT), make.literal(loop, 0), "~="}, "boolean")
    make.branch(loop, again, loop, {make.literal(loop, 2)}, done, {low})
    make.answer(done, done.params[1])
    graph.verify(make.g)
    local facts = assert(bitfacts.collect(make.g))
    test.eq(facts.ones[loop.params[1]], 2)
    test.eq(facts.ones[low], 0)
    test.eq(facts.zeros[low], -2)
    test.eq(facts.ones[done.params[1]], 0)
end

-- base-passes: the last round must show no change before using the facts.
function M.test_bits_observes_the_round_limit_for_backward_edges()
    local function chain(length)
        local make = builder()
        local entry, reader = make.block(0), make.block(1)
        make.answer(reader, reader.params[1])
        local target = reader
        for _ = 2, length do
            local sender = make.block(1)
            make.jump(sender, target, {sender.params[1]})
            target = sender
        end
        make.jump(entry, target, {make.literal(entry, 42)})
        graph.verify(make.g)

        return bitfacts.collect(make.g)
    end

    test.eq(chain(64) ~= nil, true)
    test.eq(chain(65), nil)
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
