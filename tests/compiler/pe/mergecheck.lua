-- A checker for one closed native block merge. The opcode descriptions below
-- list the SSA operands first and the literal operands second. This checker
-- does not use the pass's operand mapper or its control-flow analyses.
local OPERANDS = {
    NativeConstant = {0, 1},
    IAdd = {2, 0},
    ISub = {2, 0},
    NativeIMul = {2, 0},
    NativeICmp = {2, 1},
    NativeLoad = {2, 1},
    NativeStore = {3, 1},
}

local GRAPH_FIELDS = {
    blocks = true,
    nparams = true,
    native = true,
    types = true,
    exactTypes = true,
    slots = true,
    counts = true,
    constants = true,
    positions = true,
    certificates = true,
    source = true,
    nativePhysical = true,
}
local BLOCK_FIELDS = {
    id = true,
    params = true,
    op = true,
    dst = true,
    args = true,
    pos = true,
    cert = true,
    term = true
}
local EDGE_FIELDS = {target = true, args = true}
local PHYSICAL_FIELDS = {context = true, values = true, signature = true}
local CONTEXT_FIELDS = {target = true, abi = true}
local TERMS = {jump = {edges = 1}, branch = {edges = 2, value = true}, ["return"] = {edges = 0, value = true},}

local function integer(value)
    return math.type(value) == "integer"
end

local function dense(items)
    assert(type(items) == "table" and getmetatable(items) == nil, "expected a graph array")
    local length, count = #items, 0
    for index in pairs(items) do
        assert(integer(index) and index >= 1 and index <= length, "invalid graph array index")
        count = count + 1
    end
    assert(count == length, "sparse graph array")

    return length
end

local function fields(record, accepted)
    assert(type(record) == "table" and getmetatable(record) == nil, "expected a graph record")
    for key in pairs(record) do
        assert(accepted[key], "unsupported graph field " .. tostring(key))
    end
end

local function same(left, right, depth)
    if type(left) ~= "table" or type(right) ~= "table" then
        return left == right and math.type(left) == math.type(right)
    end
    -- The pilot admits plain, shallow metadata and never follows a cycle.
    if depth == 0 or getmetatable(left) ~= nil or getmetatable(right) ~= nil then
        return false
    end
    for key, value in pairs(left) do
        if not same(value, right[key], depth - 1) then
            return false
        end
    end
    for key in pairs(right) do
        if left[key] == nil then
            return false
        end
    end

    return true
end

local function inspect(g)
    fields(g, GRAPH_FIELDS)
    assert(g.native and (g.native.abi == "leaf" or g.native.abi == "handler"), "expected a scalar native graph")
    assert(dense(g.certificates) == 0, "unsupported instruction certificates")
    if g.nativePhysical then
        local physical = g.nativePhysical
        fields(physical, PHYSICAL_FIELDS)
        fields(physical.context, CONTEXT_FIELDS)
        assert(not physical.signature and dense(physical.values) == 0, "unsupported physical values or signature")
    end
    local blocks = dense(g.blocks)
    local parameters = g.nparams
    assert(integer(parameters) and parameters >= 0 and blocks > 0, "invalid graph entry")
    local predecessor, defined = {}, {}

    local function kind(value)
        assert(integer(value) and value > 0 and g.exactTypes[value], "invalid SSA value")
        return g.exactTypes[value]
    end

    for id, block in ipairs(g.blocks) do
        fields(block, BLOCK_FIELDS)
        assert(block.id == id, "invalid block index")
        local available = {}

        local function define(value)
            kind(value)
            assert(value > parameters and not defined[value], "duplicate SSA definition")
            defined[value], available[value] = true, true
        end

        local function use(value)
            local valueKind = kind(value)
            assert(value <= parameters or available[value], "SSA value used outside its closed block")
            return valueKind
        end

        assert(dense(block.params) == 0 or id > 1, "entry has block parameters")
        for _, value in ipairs(block.params) do
            define(value)
        end
        local count = dense(block.op)
        for _, role in ipairs({"dst", "args", "pos", "cert"}) do
            assert(dense(block[role]) == count, "instruction arrays disagree")
        end
        for i, opcode in ipairs(block.op) do
            local roles = assert(OPERANDS[opcode], "unsupported opcode " .. tostring(opcode))
            assert(dense(block.args[i]) == roles[1] + roles[2], "instruction arity")
            assert(block.cert[i] == 0, "unsupported instruction certificate")
            assert(block.pos[i] == 0 or g.positions[block.pos[i]], "unknown instruction position")
            for operand = 1, roles[1] do
                use(block.args[i][operand])
            end
            if opcode == "NativeStore" then
                assert(block.dst[i] == 0, "store defines an SSA value")
            else
                define(block.dst[i])
            end
        end
        local term = block.term
        local shape = assert(TERMS[term.kind], "unsupported terminator " .. tostring(term.kind))
        for key in pairs(term) do
            assert(key == "kind" or key == "pos" or shape[key], "unsupported terminator field " .. tostring(key))
        end
        assert(dense(term.edges) == shape.edges, "terminator arity")
        assert(term.pos == 0 or g.positions[term.pos], "unknown terminator position")
        if term.value ~= nil or term.kind == "branch" then
            use(term.value)
        end
        for _, edge in ipairs(term.edges) do
            fields(edge, EDGE_FIELDS)
            assert(integer(edge.target) and edge.target >= 1 and edge.target <= blocks, "invalid target block")
            local params = g.blocks[edge.target].params
            assert(dense(edge.args) == dense(params), "successor argument arity")
            for i, value in ipairs(edge.args) do
                assert(use(value) == kind(params[i]), "successor argument kind")
            end
            predecessor[edge.target] = predecessor[edge.target] and 0 or id
        end
    end
    local visited, pending = {[1] = true}, {1}
    local cursor = 1
    while cursor <= #pending do
        for _, edge in ipairs(g.blocks[pending[cursor]].term.edges) do
            if not visited[edge.target] then
                visited[edge.target] = true
                pending[#pending + 1] = edge.target
            end
        end
        cursor = cursor + 1
    end
    assert(#pending == blocks, "unsupported unreachable block")

    return predecessor
end

local function renamed(values, aliases)
    local result = {}
    for i, value in ipairs(values) do
        result[i] = aliases[value] or value
    end

    return result
end

local function terminator(term, aliases, newIndex)
    local expected = {kind = term.kind, pos = term.pos, edges = {}}
    if term.value ~= nil then
        expected.value = aliases[term.value] or term.value
    end
    for i, edge in ipairs(term.edges) do
        expected.edges[i] = {target = assert(newIndex[edge.target]), args = renamed(edge.args, aliases)}
    end

    return expected
end

local function instructions(before, after, offset, aliases)
    for i, opcode in ipairs(before.op) do
        local at = offset + i
        assert(opcode == after.op[at] and before.dst[i] == after.dst[at], "instruction order or result changed")
        assert(before.pos[i] == after.pos[at] and before.cert[i] == after.cert[at], "instruction metadata changed")
        for operand, value in ipairs(before.args[i]) do
            local expected = operand <= OPERANDS[opcode][1] and (aliases[value] or value) or value
            assert(same(expected, after.args[at][operand], 8), "instruction operand changed")
        end
    end
end

-- A closed target can read only its own values and the global parameters.
-- Its sole incoming edge supplies every target parameter. Substituting those
-- arguments preserves what each instruction reads, and matching the complete
-- instruction stream and exit preserves the order of memory effects and control.
local function verify(before, after, source)
    local predecessors = inspect(before)
    inspect(after)
    local first = assert(before.blocks[source], "missing source block")
    assert(first.term.kind == "jump" and first.term.pos == 0, "expected a jump without a source position")
    local edge = first.term.edges[1]
    local target = edge.target
    assert(target ~= 1 and target ~= source and predecessors[target] == source, "target lacks one predecessor")
    assert(#after.blocks == #before.blocks - 1, "expected exactly one removed block")
    for field, value in pairs(before) do
        if field ~= "blocks" then
            assert(same(value, after[field], 8), "graph metadata changed")
        end
    end
    for field in pairs(after) do
        assert(before[field] ~= nil, "new graph metadata")
    end
    local nextBlock, aliases, newIndex = before.blocks[target], {}, {}
    for i, param in ipairs(nextBlock.params) do
        aliases[param] = edge.args[i]
    end
    local ordinal = 0
    for id in ipairs(before.blocks) do
        if id ~= target then
            ordinal = ordinal + 1
            newIndex[id] = ordinal
        end
    end
    for id, index in pairs(newIndex) do
        local original, actual = before.blocks[id], after.blocks[index]
        assert(same(original.params, actual.params, 8), "block parameters changed")
        instructions(original, actual, 0, {})
        local term, count, names = original.term, #original.op, {}
        if id == source then
            instructions(nextBlock, actual, count, aliases)
            term, count, names = nextBlock.term, count + #nextBlock.op, aliases
        end
        assert(#actual.op == count, "instruction count changed")
        assert(same(terminator(term, names, newIndex), actual.term, 8), "terminator or successor arguments changed")
    end
end

return function(before, after, source)
    return pcall(verify, before, after, source)
end
