-- A model of the native leaf ops the partial evaluator emits, for checking
-- compiled output against interpretation. `run(g, args, graphs, limit)`
-- answers a graph's result and the instructions it ran: terminators and
-- callees included, constants not, as the spike counted them. Calls run the
-- graph `graphs` holds under the callee's name. A load reads `memory`, a
-- table of words by address, and fails where it holds none; a store writes
-- it.
local M = {}

local MIN = math.mininteger

-- A float from its IEEE bits.
local function fromBits(w)
    local negative = w < 0
    local exponent = (w >> 52) & 0x7ff
    local fraction = w & 0xfffffffffffff
    local magnitude
    if exponent == 0x7ff then
        magnitude = fraction == 0 and math.huge or 0.0 / 0.0
    elseif exponent == 0 then
        magnitude = fraction * 2.0 ^ -1074
    else
        magnitude = (1 + fraction * 2.0 ^ -52) * 2.0 ^ (exponent - 1023)
    end

    return negative and -magnitude or magnitude
end

local function below(a, b)
    return (a ~ MIN) < (b ~ MIN)
end

local COMPARE = {
    ["=="] = function(a, b)
        return a == b
    end,
    ["~="] = function(a, b)
        return a ~= b
    end,
    ["<"] = function(a, b)
        return a < b
    end,
    ["<="] = function(a, b)
        return a <= b
    end,
    [">"] = function(a, b)
        return a > b
    end,
    [">="] = function(a, b)
        return a >= b
    end
}

local UNSIGNED = {
    ["=="] = function(a, b)
        return a == b
    end,
    ["~="] = function(a, b)
        return a ~= b
    end,
    ["<"] = function(a, b)
        return below(a, b)
    end,
    ["<="] = function(a, b)
        return not below(b, a)
    end,
    [">"] = function(a, b)
        return below(b, a)
    end,
    [">="] = function(a, b)
        return not below(a, b)
    end
}

local function truncatedDivision(a, b)
    if b == 0 then
        return 0, 0
    end
    local q = a // b
    if q < 0 and q * b ~= a then
        q = q + 1
    end

    return q, a - q * b
end

-- The low bytes of `word` a load or a store of `contract` moves, sign
-- extended where it says so. Each address holds its own word: a narrow
-- access is not modelled as part of the word it lies in.
local function narrowed(word, contract)
    local bits = (type(contract) == "table" and contract.width or 8) * 8
    if bits >= 64 or math.type(word) ~= "integer" then
        return word
    end
    word = word & (1 << bits) - 1
    if contract.signed and word >= 1 << bits - 1 then
        word = word - (1 << bits)
    end

    return word
end

-- Runs a native graph, the check on compiled output. Calls run the graph
-- `graphs` holds under the callee's name. Answers the result and the
-- instructions run: terminators and callees included, constants not, as the
-- spike counted them.
local function execute(g, args, graphs, limit, memory)
    local values = {}
    for i, v in ipairs(args) do
        values[i] = v
    end
    local kinds = g.exactTypes
    local block = g.blocks[1]
    local steps = 0
    while true do
        for i, op in ipairs(block.op) do
            if op ~= "NativeConstant" and op ~= "NativeBoolean" then
                steps = steps + 1
            end
            local a = block.args[i]
            local x, y = values[a[1]], values[a[2]]
            local result
            if op == "NativeConstant" then
                result = math.tointeger(tonumber(a[1]))
            elseif op == "NativeBoolean" then
                result = a[1]
            elseif op == "NativeFloatFromBits" then
                result = fromBits(x)
            elseif op == "IAdd" or op == "FAdd" then
                result = x + y
            elseif op == "ISub" or op == "FSub" then
                result = x - y
            elseif op == "NativeIMul" or op == "FMul" then
                result = x * y
            elseif op == "FDiv" then
                result = x / y
            elseif op == "FNeg" then
                result = -x
            elseif op == "NativeSDiv" then
                result = truncatedDivision(x, y)
            elseif op == "NativeSRem" then
                local _, r = truncatedDivision(x, y)
                result = r
            elseif op == "NativeICmp" then
                local signed = kinds[a[1]] ~= "uint64"
                result = (signed and COMPARE or UNSIGNED)[a[3]](x, y)
            elseif op == "NativeFCmp" then
                result = COMPARE[a[3]](x, y)
            elseif op == "NativeSelect" then
                if x then
                    result = y
                else
                    result = values[a[3]]
                end
            elseif kinds[a[1]] == "boolean" and (op == "IAnd" or op == "IOr" or op == "IXor") then
                -- A boolean's are not a word's: `false` is no word.
                if op == "IAnd" then
                    result = x and y
                elseif op == "IOr" then
                    result = x or y
                else
                    result = x ~= y
                end
            elseif op == "IAnd" then
                result = x & y
            elseif op == "IOr" then
                result = x | y
            elseif op == "IXor" then
                result = x ~ y
            elseif op == "INot" then
                result = ~x
            elseif op == "IShl" then
                result = x << y
            elseif op == "IShrU" then
                result = x >> y
            elseif op == "NativeIntToFloat" then
                result = x + 0.0
            elseif op == "NativeWordCast" or op == "NativeAddress" or op == "NativePointer" then
                result = x
            elseif op == "PointerOffset" then
                result = x + y
            elseif op == "NativeLoad" then
                result = narrowed(assert(memory and memory[x + y], "execute: a load outside the memory"), a[3])
            elseif op == "NativeStore" then
                assert(memory, "execute: a store outside the memory")[x + y] = narrowed(values[a[3]], a[4])
            elseif op == "NativeVLoad" then
                result = {
                    assert(memory and memory[x + y], "execute: a load outside the memory"),
                    assert(memory[x + y + 8], "execute: a load outside the memory")
                }
            elseif op == "NativeVSplat" then
                local lane = math.tointeger(tonumber(a[1]))
                result = {lane, lane}
            elseif op == "NativeVBinary" then
                assert(a[3] == "add", "execute: vector " .. tostring(a[3]))
                result = {x[1] + y[1], x[2] + y[2]}
            elseif op == "NativeVReduceI" then
                assert(a[2] == "add", "execute: reduction " .. tostring(a[2]))
                result = x[1] + x[2]
            elseif op == "NativeLeafCall" then
                local callee = assert(graphs and graphs[a[1].name], "execute: no graph for " .. a[1].name)
                local operands = {}
                for j = 2, #a do
                    operands[j - 1] = values[a[j]]
                end
                local ran
                result, ran = execute(callee, operands, graphs, limit, memory)
                steps = steps + ran
            else
                error("execute: " .. op)
            end
            values[block.dst[i]] = result
        end
        local term = block.term
        steps = steps + 1
        if term.kind == "return" then
            return values[term.value], steps
        end
        local edge = term.edges[1]
        if term.kind == "branch" and not values[term.value] then
            edge = term.edges[2]
        end
        local target = g.blocks[edge.target]
        local incoming = {}
        for i, arg in ipairs(edge.args) do
            incoming[i] = values[arg]
        end
        for i, param in ipairs(target.params) do
            values[param] = incoming[i]
        end
        block = target
        assert(steps < (limit or 10000000), "execute: step limit")
    end
end

M.fromBits = fromBits
M.run = execute

return M
