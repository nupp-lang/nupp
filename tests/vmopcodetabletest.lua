-- The opcode table: the one definition of the opcodes a graph shares with the
-- core's bytecode, which graph signatures derive from and the byte recipes
-- are held to. The opcodes here are written out, so one added or brought back
-- is a change to this file.
local test = require("assert")
local opcodes = require("nupp.compiler.vm.opcodes")
local bytecode = require("nupp.compiler.vm.corebytecode")
local graph = require("nupp.compiler.vm.graph")

local M = {}

local GUEST = {
    "K",
    "Move",
    "Nil",
    "Add",
    "Sub",
    "Mul",
    "Lt",
    "Le",
    "Eq",
    "Jmp",
    "JmpIf",
    "JmpIfNot",
    "Mod",
    "Require",
    "CallK",
    "Ret",
    "NewTable",
    "GetIdx",
    "SetIdx",
    "Not",
    "Len",
    "NewClosure",
    "NewCell",
    "GetCell",
    "SetCell",
    "GetUpval"
}
local NATIVE = {"IAdd", "ISub", "IAnd", "IOr", "IXor", "INot", "IShl", "IShrU", "FAdd", "FSub", "FMul", "FDiv", "FNeg"}

-- Operations earlier compilers emitted, of each family the table once held.
local RETIRED = {
    "Switch",
    "RetNil",
    "Raise",
    "Park",
    "FRet",
    "JmpIfIZero",
    "IJmpIfUle",
    "IK",
    "FK",
    "IBox",
    "FUnbox",
    "ICmpLt",
    "FCmpLe",
    "Call",
    "CallT",
    "CallDyn",
    "CallMethod",
    "GetField",
    "GetSlot",
    "GetPhys",
    "Concat",
    "Pow",
    "Defer",
    "Disarm",
    "AffineMark",
    "VarargN",
    "PadResults",
    "SpanLoad",
    "VOp",
    "VSplatN",
    "VExtractN",
    "Simd",
    "U32Load",
    "SpanEqual",
    "VSplatI"
}

function M.theTableHoldsTheGuestsOpcodesAndNativeArithmetic()
    local expected = {}
    for _, names in ipairs({GUEST, NATIVE}) do
        for _, name in ipairs(names) do
            expected[name] = true
        end
    end
    test.eq(#opcodes.order, #GUEST + #NATIVE)
    for _, name in ipairs(opcodes.order) do
        test(expected[name], name .. " is not an opcode the table holds")
        expected[name] = nil
        test.eq(opcodes.byName[name].name, name)
        test(graph.signatures[name] ~= nil, name .. " has no signature")
    end
    test.eq(next(expected), nil)
    local ids = bytecode.opcodeIds()
    for _, name in ipairs(GUEST) do
        test(ids[name] ~= nil, name .. " has no id")
    end
    for _, name in ipairs(NATIVE) do
        test.eq(ids[name], nil, name)
    end
    -- An opcode with operands of the core's own has its recipe and no row,
    -- so nothing here says otherwise.
    for name, id in pairs(bytecode.coreOnly()) do
        test(id >= 244, name)
        test.eq(opcodes.describe(name), nil, name .. " has a row beside its recipe")
        ids[name] = nil
    end
    for _, name in ipairs(GUEST) do
        ids[name] = nil
    end
    test.eq(next(ids), nil, "an id with neither a row nor a recipe of its own")
    test.eq(opcodes.byName.CallK.flow, "next")
    test.eq(opcodes.byName.Jmp.flow, "jump")
    test.eq(opcodes.byName.JmpIf.flow, "branch")
    test.eq(opcodes.byName.Ret.flow, "stop")
end

-- A retired operation has no row, no signature and no encoding, and a graph
-- refuses to hold one.
function M.retiredOperationsAreUnknownEverywhere()
    local ids = bytecode.opcodeIds()
    for _, name in ipairs(RETIRED) do
        test.eq(opcodes.describe(name), nil, name)
        test.eq(graph.signatures[name], nil, name)
        test.eq(ids[name], nil, name)
        local g = graph.new(0)
        local ok, problem = pcall(graph.emit, g, graph.block(g), name, {})
        test(not ok)
        test.eq(tostring(problem), "unknown graph operation: " .. name)
        ok, problem = pcall(bytecode.encode, {name})
        test(not ok)
        test.matches(tostring(problem), "unsupported final%-core encoding")
    end
end

local function fails(instruction)
    local ok, err = pcall(opcodes.check, instruction)
    test(not ok, "accepted an instruction the table does not describe")

    return tostring(err)
end

-- base-passes: an instruction the table does not describe stays refused.
function M.anInstructionTheTableDoesNotDescribeIsRefused()
    opcodes.check({"K", 1, 0})
    opcodes.check({"Jmp", 0})
    test.matches(fails({"Kk", 1, 0}), "unknown opcode Kk")
    test.matches(fails({"K", 1}), "K takes 2 operands, not 1")
    test.matches(fails({"K", 1, 0, 0}), "K takes 2 operands, not 3")
    test.matches(fails({"K", "r1", 0}), "operand 1 must be a number")
    test.matches(fails({"K", 1, "0"}), "operand 2 must be a number")
    test.matches(fails({}), "unknown opcode nil")
end

return M
