-- The graph stage's vectorizer (nupp.compiler.pe.vectorize): a loop that
-- sums an array of integers is entered through a vector loop and answers
-- what it answered, for every count and start, and any other loop is left
-- as it was. The graphs are run by the model of the native operations
-- (graphrun.lua) over a memory that holds the array and nothing past it, so
-- a load the scalar loop would not make fails.
local test = require("assert")
local paths = require("tests.helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local graphstage = require("nupp.compiler.pe.graphstage")
local graphrun = dofile(paths.tests .. "/compiler/pe/graphrun.lua")
local M = {}

local BASE, CONTEXT = 0x10000, 0x100
local WORDS = 104
-- Each word's halves differ, and their sum outgrows 64 bits.
local WORD = 0x2000000100000003
local LOAD = {kind = "int64", signed = true, source = "borrowed", width = 8, write = false}

-- A leaf graph of six pointers, the third the array and the fifth two
-- words: the bound and the index to start at. It answers the sum of the
-- words from the start to the bound. `shape` says how it differs from the
-- loop that tests its index and then adds the word there:
--   bottom     one block that adds and then tests the stepped index, after a
--              test that the loop runs at all
--   reversed   the test is `bound > index`
--   exits      the loop leaves where its test holds
--   multiplied the offset is the index times eight
--   step       what the index grows by
--   scale      what the index is shifted by for the offset
--   relation   the test
--   stores     the loop stores the sum each time round
--   twice      the loop loads a second word it adds nowhere
--   moving     the bound grows each time round
local function summing(shape)
    shape = shape or {}
    local g = graph.newNative({"voidptr", "voidptr", "voidptr", "voidptr", "voidptr", "voidptr"}, "int64", "leaf")

    local function emit(b, op, args, kind)
        return graph.emitNative(g, b, op, args, kind)
    end

    local function literal(b, value)
        return emit(b, "NativeConstant", {tostring(value)}, "int64")
    end

    local function block(count)
        local b = graph.block(g)
        for i = 1, count do
            b.params[i] = graph.nativeValue(g, "int64")
        end

        return b
    end

    -- The word at index `i`, the sum with it and the next index, in `b`.
    local function step(b, i, sum, bound)
        local offset
        if shape.multiplied then
            offset = emit(b, "NativeIMul", {literal(b, 8), i}, "int64")
        else
            offset = emit(b, "IShl", {i, literal(b, shape.scale or 3)}, "int64")
        end
        local word = emit(b, "NativeLoad", {3, offset, LOAD}, "int64")
        local added = emit(b, "IAdd", {sum, word}, "int64")
        if shape.stores then
            emit(b, "NativeStore", {
                5,
                literal(b, 16),
                added,
                {kind = "int64", signed = true, source = "borrowed", width = 8, write = true}
            })
        end
        if shape.twice then
            emit(b, "NativeLoad", {3, literal(b, 0), LOAD}, "int64")
        end
        local nextBound = shape.moving and emit(b, "IAdd", {bound, literal(b, 0)}, "int64") or bound

        return added, emit(b, "IAdd", {i, literal(b, shape.step or 1)}, "int64"), nextBound
    end

    local function tested(b, i, bound)
        if shape.reversed then
            return emit(b, "NativeICmp", {bound, i, ">"}, "boolean")
        end

        return emit(b, "NativeICmp", {i, bound, shape.exits and ">=" or shape.relation or "<"}, "boolean")
    end

    local function branch(value, continues, leaves)
        local edges = shape.exits and {leaves, continues} or {continues, leaves}
        return {kind = "branch", value = value, edges = edges, pos = 0}
    end

    local entry = block(0)
    local bound = emit(entry, "NativeLoad", {5, literal(entry, 0), LOAD}, "int64")
    local from = emit(entry, "NativeLoad", {5, literal(entry, 8), LOAD}, "int64")
    local zero = literal(entry, 0)
    local done = block(1)
    done.term = {kind = "return", value = done.params[1], edges = {}, pos = 0}
    if shape.bottom then
        local loop = block(3)
        entry.term = branch(tested(entry, from, bound), {target = loop.id, args = {from, zero, bound}}, {
            target = done.id,
            args = {zero}
        })
        local p = loop.params
        local sum, next = step(loop, p[1], p[2], p[3])
        loop.term = branch(tested(loop, next, p[3]), {target = loop.id, args = {next, sum, p[3]}}, {
            target = done.id,
            args = {sum}
        })
    else
        local head, body = block(3), block(3)
        entry.term = {kind = "jump", edges = {{target = head.id, args = {from, zero, bound}}}, pos = 0}
        local p = head.params
        head.term = branch(tested(head, p[1], p[3]), {target = body.id, args = {p[1], p[2], p[3]}}, {
            target = done.id,
            args = {p[2]}
        })
        p = body.params
        local sum, next, nextBound = step(body, p[1], p[2], p[3])
        body.term = {kind = "jump", edges = {{target = head.id, args = {next, sum, nextBound}}}, pos = 0}
    end

    return g
end

-- `g` through the pass alone, every block held to reading only its own
-- values: how many loops the pass took.
local function vectorized(g)
    local report = graphstage.optimize(g, {
        pipeline = {{name = "vectorize", passes = {"vectorize"}}},
        check = true,
        machine = graphstage.MACHINE
    })

    return report.passes.vectorize.changes
end

local function count(g, name)
    local found = 0
    for _, b in ipairs(g.blocks) do
        for _, op in ipairs(b.op) do
            if op == name then
                found = found + 1
            end
        end
    end

    return found
end

-- What `g` answers summing from `from` to `bound`, over an array of WORDS
-- words and the four before it.
local function answer(g, from, bound)
    local memory = {[CONTEXT] = bound, [CONTEXT + 8] = from}
    for i = -4, WORDS - 1 do
        memory[BASE + i * 8] = WORD * (i + 5)
    end

    return (graphrun.run(g, {0, 0, BASE, 0, CONTEXT, 0}, nil, 100000, memory))
end

function M.test_a_sum_is_entered_through_a_vector_loop()
    for _, shape in ipairs({{}, {bottom = true}, {reversed = true}, {exits = true}, {multiplied = true}}) do
        local label = next(shape) or "plain"
        local scalar, g = summing(shape), summing(shape)
        test.eq(vectorized(g), 1, label .. ": taken")
        graph.verify(g)
        test.eq(count(g, "NativeVLoad"), 16, label .. ": vector loads")
        test.eq(count(g, "NativeVReduceI"), 1, label .. ": one reduction")
        -- Every count from none to past three rounds, from each start a
        -- round can be left at, and from before the array: an index below
        -- zero is the scalar loop's.
        for from = -3, 9 do
            for bound = -3, WORDS do
                local expected = answer(scalar, from, bound)
                test.eq(answer(g, from, bound), expected, ("%s: from %d to %d"):format(label, from, bound))
            end
        end
        -- A loop the pass has entered so is not entered so again.
        test.eq(vectorized(g), 0, label .. ": taken once")
    end
end

-- What `g` does summing from `from` to `bound`: its answer, or "refused"
-- where it reads outside the array or runs past the step limit.
local function outcome(g, from, bound)
    local ok, value = pcall(answer, g, from, bound)
    return ok and value or "refused"
end

-- The guard's room and the offset it starts at are worked out in 64 bits.
-- Starts and bounds at the ends of that width wrap the room or the byte
-- offset, and the vector loop answers what the scalar loop answers there,
-- reading nothing the scalar loop would not: an index of 2^61 is the
-- array's first word again, and 2^60 is no word of it.
function M.test_a_wrapped_cursor_reads_what_the_scalar_loop_reads()
    local MAX, MIN = math.maxinteger, math.mininteger
    local WRAP, HALF = 1 << 61, 1 << 60
    local cases = {
        {MAX - 1, MAX},
        {MAX - 9, MAX},
        {0, MAX},
        {MIN, MAX},
        {MIN, MIN + 9},
        {MAX, MIN},
        {WRAP, WRAP + 9},
        {WRAP, WRAP + WORDS},
        {WRAP - 1, WRAP + 9},
        {HALF, HALF + 9},
        {WRAP + WORDS - 9, WRAP + WORDS}
    }
    for _, shape in ipairs({{}, {bottom = true}, {multiplied = true}}) do
        local label = next(shape) or "plain"
        local scalar, g = summing(shape), summing(shape)
        test.eq(vectorized(g), 1, label .. ": taken")
        -- The wrapped start reads the array's words, so the case is a sum.
        test.eq(outcome(scalar, WRAP, WRAP + 9), answer(scalar, 0, 9), label .. ": wrapped start")
        test.eq(outcome(scalar, HALF, HALF + 9), "refused", label .. ": no word at 2^60")
        for _, case in ipairs(cases) do
            local from, bound = case[1], case[2]
            test.eq(
                outcome(g, from, bound),
                outcome(scalar, from, bound),
                ("%s: from %d to %d"):format(label, from, bound)
            )
        end
    end
end

function M.test_any_other_loop_is_left()
    local refused = {
        {step = 2},
        {scale = 2},
        {relation = "<="},
        {relation = "~="},
        {stores = true},
        {twice = true},
        {moving = true}
    }
    for _, shape in ipairs(refused) do
        local label = next(shape)
        local g = summing(shape)
        local blocks = #g.blocks
        test.eq(vectorized(g), 0, label .. ": left")
        test.eq(#g.blocks, blocks, label .. ": no block added")
        test.eq(count(g, "NativeVLoad"), 0, label .. ": no vector")
    end
end

return M
