local graph = require("nupp.compiler.vm.graph")
local image = require("nupp.compiler.vm.graphimage")
local M = {}

local function refuses(action, message)
    local ok, problem = pcall(action)
    assert(not ok, "accepted an invalid closure graph")
    assert(tostring(problem):find(message, 1, true), tostring(problem))
end

local function returned(block, value)
    block.term = {kind = "return", value = value, edges = {}}
end

local function closed(captures, parameters)
    local g = graph.new(parameters or 0)
    g.name = "captures"
    local block = graph.block(g)
    local value = graph.emit(g, block, "Closure", captures)
    returned(block, value)

    return g, block, value
end

function M.explicitTaggedCapturesIncludeParametersAndDuplicates()
    local g, block = closed({91, 2, 1, 2}, 2)
    graph.verify(g)
    local target, count = graph.closureTarget(block.op[1], block.args[1])
    assert(target == 91 and count == 3)
end

-- base-passes: a closure keeps its target and captures without the lowerer.
function M.closureTargetsCountTheirCapturesAndRawWindowsHaveNone()
    local g, block = closed({0})
    graph.verify(g)
    local target, count = graph.closureTarget(block.op[1], block.args[1])
    assert(target == 0 and count == 0)
    target, count = graph.closureTarget("NewClosure", {8, 2, 7})
    assert(target == nil and count == nil, "raw executable windows acquired SSA semantics")
end

function M.captureOnlyUsesSurvivePruningRemappingAndEdgeCycles()
    local g = graph.new(0)
    g.constants = {{kind = "str", value = "left"}, {kind = "str", value = "right"}, {kind = "str", value = "unused"}}
    local entry, joined = graph.block(g), graph.block(g)
    local left = graph.emit(g, entry, "K", {0})
    local right = graph.emit(g, entry, "K", {1})
    local unused = graph.emit(g, entry, "K", {2})
    local dead = graph.value(g, "v", 2)
    local a, b = graph.value(g, "v", 0), graph.value(g, "v", 1)
    joined.params = {dead, a, b}
    entry.term = {kind = "jump", edges = {{target = joined.id, args = {unused, right, left}}}}
    local closure = graph.emit(g, joined, "Closure", {73, a, b, a})
    returned(joined, closure)
    graph.verify(g)
    graph.prune(g)
    graph.verify(g)
    assert(#joined.params == 2 and #entry.term.edges[1].args == 2)
    assert(joined.params[1] ~= a and joined.params[2] ~= b, "fixture did not renumber captures")
    local args = joined.args[1]
    assert(args[1] == 73 and args[2] == joined.params[1] and args[3] == joined.params[2] and args[4] == args[2])
    -- The edge carries the two captures crosswise, as it did before pruning.
    local crossed = entry.term.edges[1].args
    assert(crossed[1] == entry.dst[2] and crossed[2] == entry.dst[1])
end

function M.resultCanReuseAPredecessorSlotAfterCaptureTransport()
    local g = graph.new(0)
    g.constants = {{kind = "str", value = "kept"}}
    local entry, joined = graph.block(g), graph.block(g)
    local source = graph.emit(g, entry, "K", {0})
    local transported = graph.value(g, "v")
    joined.params = {transported}
    entry.term = {kind = "jump", edges = {{target = joined.id, args = {source}}}}
    local result = graph.emit(g, joined, "Closure", {7, transported, transported}, nil, nil, 0)
    returned(joined, result)
    assert(g.slots[source] == g.slots[result])
    graph.verify(g)
end

function M.sameBlockAliasHintsRemainRejected()
    local g = graph.new(1)
    local block = graph.block(g)
    local source = graph.emit(g, block, "Move", {1})
    local result = graph.emit(g, block, "Closure", {4, source}, nil, nil, 0)
    returned(block, result)
    refuses(
        function()
            graph.verify(g)
        end,
        "overlapping graph slot hints"
    )
end

function M.captureOperandsMustBeDefinedTaggedValuesInTheirBlock()
    local g, block = closed({0, 0})
    refuses(
        function()
            graph.verify(g)
        end,
        "graph use outside its closed block"
    )
    block.args[1][2] = block.dst[1]
    refuses(
        function()
            graph.verify(g)
        end,
        "graph use outside its closed block"
    )
    -- An untagged value reaches a block only as its parameter.
    g = graph.new(0)
    returned(graph.block(g))
    block = graph.block(g)
    local integer = graph.value(g, "i")
    block.params = {integer}
    returned(block, graph.emit(g, block, "Closure", {0, integer}))
    refuses(
        function()
            graph.verify(g)
        end,
        "graph value class mismatch: value " .. integer .. " in block 2 by Closure"
    )
    g = graph.new(0)
    local first, second = graph.block(g), graph.block(g)
    local value = graph.emit(g, first, "Nil", {})
    first.term = {kind = "jump", edges = {{target = second.id, args = {}}}}
    returned(second, graph.emit(g, second, "Closure", {0, value}))
    refuses(
        function()
            graph.verify(g)
        end,
        "graph use outside its closed block"
    )
end

function M.functionIdentityMustBeAnExactNonnegativeIndex()
    for _, invalid in ipairs({-1, 0.5, "1", false, math.huge, 0 / 0, 4294967295}) do
        local g = closed({invalid})
        refuses(
            function()
                graph.verify(g)
            end,
            "invalid closure function identity"
        )
    end
    local g = graph.new(0)
    refuses(
        function()
            graph.emit(g, graph.block(g), "Closure", {})
        end,
        "graph operation arity"
    )
    local native = graph.newNative({"voidptr"}, "uint64", "leaf")
    refuses(
        function()
            graph.emitNative(native, graph.block(native), "Closure", {0}, "uint64")
        end,
        "unsupported native graph operation"
    )
end

function M.v5RefusesClosureBeforeVerificationOrEncodingAndKeepsItsState()
    assert(image.VERSION == 5)
    local plain = graph.new(0)
    plain.name = "plain"
    returned(graph.block(plain))
    local encoder = image.encoder()
    encoder.add(plain)
    local g, block = closed({3})
    block.term = nil
    refuses(
        function()
            encoder.add(g)
        end,
        "requires a final-core image schema"
    )
    encoder.add(plain)
    assert(encoder.finish({}) == image.encode({functions = {plain, plain}}))
    returned(block, block.dst[1])
    graph.verify(g)
    refuses(
        function()
            image.encode({functions = {g}})
        end,
        "requires a final-core image schema"
    )
end

function M.rawNewClosureKeepsItsExistingFixedOperandContract()
    local g = graph.new(0)
    g.name = "raw"
    local block = graph.block(g)
    returned(block, graph.emit(g, block, "NewClosure", {9, 0, 0}))
    graph.verify(g)
    assert(type(image.encode({functions = {g}})) == "string")
end

return M
