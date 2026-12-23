-- The native core's opcode ids are a shipped format: a published image and
-- the pinned seed carry them. Every number here is written out as that format
-- has it, not taken from the recipes that define it
-- (nupp.compiler.vm.corebytecode), so a change that moves an id fails here
-- however consistently the encoder, admission and dispatch move with it.
local test = require("assert")
local paths = require("helpers.paths")
local bytecode = require("nupp.compiler.vm.corebytecode")
local guestlayout = require("nupp.core.guestlayout")
local closure = require("nupp.compiler.cemit.closure")

local regex = require("regex")
local NAMEPATTERN = regex.compile([[export const ([A-Z_]+): uint64 = ([0-9]+)ULL]])
local NAMEPATTERN2 = regex.compile([[if op == ([A-Z_]+) then]])

local M = {}

-- Each opcode's shipped id, under the constant admission names it by.
local SHIPPED = {
    {"K", "K", 0},
    {"Move", "MOVE", 1},
    {"Nil", "NIL", 2},
    {"Add", "ADD", 3},
    {"Sub", "SUB", 4},
    {"Mul", "MUL", 5},
    {"Lt", "LT", 6},
    {"Le", "LE", 7},
    {"Eq", "EQ", 8},
    {"Jmp", "JMP", 9},
    {"JmpIf", "JMP_IF", 10},
    {"JmpIfNot", "JMP_IF_NOT", 11},
    {"Mod", "MOD", 32},
    {"Require", "REQUIRE", 36},
    {"CallK", "CALL_K", 50},
    {"Ret", "RET", 56},
    {"NewTable", "NEW_TABLE", 58},
    {"GetIdx", "GET_IDX", 59},
    {"SetIdx", "SET_IDX", 60},
    {"Not", "NOT", 86},
    {"Len", "LEN", 88},
    {"NewClosure", "NEW_CLOSURE", 100},
    {"NewCell", "NEW_CELL", 101},
    {"GetCell", "GET_CELL", 102},
    {"SetCell", "SET_CELL", 103},
    {"GetUpval", "GET_UPVAL", 104},
    {"DataGet", "DATA_GET", 244},
    {"DataPut", "DATA_PUT", 245},
    {"DataNew", "DATA_NEW", 246},
    {"FrameGet", "FRAME_GET", 247},
    {"Destroy", "DESTROY", 248},
    {"XPHandle", "XP_HANDLE", 249},
    {"MathFloor", "MATH_FLOOR", 250},
    {"LibCall", "LIB_CALL", 251},
    {"RetN", "RET_N", 252},
    {"CallV", "CALL_V", 253},
    {"RetV", "RET_V", 254},
    {"PCall", "P_CALL", 255}
}

-- The handler every one of the 256 ids dispatches to.
local function expectedDispatch()
    local result = {}
    for id = 0, 255 do
        result[id] = "Invalid"
    end
    for _, row in ipairs(SHIPPED) do
        result[row[3]] = row[1]
    end

    return result
end

local function hex(bytes)
    return (bytes:gsub(".", function(c)
        return ("%02x"):format(c:byte())
    end))
end

function M.theRecipesKeepTheShippedIds()
    local ids = bytecode.opcodeIds()
    local count = 0
    for _ in pairs(ids) do
        count = count + 1
    end
    test.eq(count, #SHIPPED)
    for _, row in ipairs(SHIPPED) do
        test.eq(ids[row[1]], row[3], row[1])
        test.eq(bytecode.describe(row[1]).id, row[3], row[1])
    end
    local core = bytecode.coreOnly()
    for _, row in ipairs(SHIPPED) do
        test.eq(core[row[1]], row[3] >= 244 and row[3] or nil, row[1])
    end
end

-- The committed admission table, read as text rather than regenerated.
function M.admissionNamesTheShippedIds()
    local file = assert(io.open(paths.root .. "/src/nupp/runtime/core/chunkopcodes.nupp", "rb"))
    local text = file:read("*a")
    file:close()
    local constants = {}
    for namematch in NAMEPATTERN:each(text) do
        local name, value = namematch:get(1), namematch:get(2)
        constants[name] = tonumber(value)
    end
    local shaped = {}
    for namematch2 in NAMEPATTERN2:each(text) do
        local name = namematch2:get(1)
        shaped[#shaped + 1] = name
    end
    test.eq(#shaped, #SHIPPED)
    for index, row in ipairs(SHIPPED) do
        test.eq(constants[row[2]], row[3], row[2])
        test.eq(shaped[index], row[2])
    end
end

function M.theGuestDispatchesEachIdToItsHandler()
    local byName, names = {Invalid = 1000}, {[1000] = "Invalid"}
    for index, row in ipairs(SHIPPED) do
        byName[row[1]] = index
        names[index] = row[1]
    end
    local dispatch = guestlayout.dispatch(byName)
    test.eq(#dispatch, 256)
    local expected = expectedDispatch()
    for id = 0, 255 do
        test.eq(names[dispatch[id + 1]], expected[id], "guest dispatch of " .. id)
    end
    -- A profile without a handler dispatches its id to the invalid one.
    byName.RetN = nil
    test.eq(guestlayout.dispatch(byName)[252 + 1], 1000)
end

function M.theCRuntimeDispatchesEachIdToItsHandler()
    local handlers = {Invalid = true}
    for _, row in ipairs(SHIPPED) do
        handlers[row[1]] = true
    end
    local dispatch = closure.dispatchTable(handlers)
    test.eq(#dispatch, 256)
    local expected = expectedDispatch()
    for id = 0, 255 do
        test.eq(dispatch[id + 1], expected[id], "C dispatch of " .. id)
    end
end

-- One instruction of each opcode, as a chunk's code carries it.
local ENCODED = {
    {{"K", 3, 7}, "00030000070000000000000000000000"},
    {{"Move", 1, 2}, "01010200000000000000000000000000"},
    {{"Nil", 4}, "02040000000000000000000000000000"},
    {{"Add", 1, 2, 3}, "03010203000000000000000000000000"},
    {{"Sub", 1, 2, 3}, "04010203000000000000000000000000"},
    {{"Mul", 1, 2, 3}, "05010203000000000000000000000000"},
    {{"Lt", 1, 2, 3}, "06010203000000000000000000000000"},
    {{"Le", 1, 2, 3}, "07010203000000000000000000000000"},
    {{"Eq", 1, 2, 3}, "08010203000000000000000000000000"},
    {{"Jmp", -2}, "09000000feffffff0000000000000000"},
    {{"JmpIf", 4, 5}, "0a040000050000000000000000000000"},
    {{"JmpIfNot", 4, -5}, "0b040000fbffffff0000000000000000"},
    {{"Mod", 1, 2, 3}, "20010203000000000000000000000000"},
    {{"Require", 1, 2}, "24010000020000000000000000000000"},
    {{"CallK", 9, 2, 3, 1, 1}, "32020301010000000900000000000000"},
    {{"Ret", 4}, "38040000000000000000000000000000"},
    {{"NewTable", 1}, "3a010000000000000000000000000000"},
    {{"GetIdx", 1, 2, 3}, "3b010203000000000000000000000000"},
    {{"SetIdx", 1, 2, 3}, "3c010203000000000000000000000000"},
    {{"Not", 1, 2}, "56010200000000000000000000000000"},
    {{"Len", 1, 2}, "58010200000000000000000000000000"},
    {{"NewClosure", 1, 5, 2, 3}, "64010203000000000500000000000000"},
    {{"NewCell", 1, 2}, "65010200000000000000000000000000"},
    {{"GetCell", 1, 2}, "66010200000000000000000000000000"},
    {{"SetCell", 1, 2}, "67010200000000000000000000000000"},
    {{"GetUpval", 1, 3}, "68010000030000000000000000000000"},
    {{"DataGet", 1, 2, 3, 4, 1}, "f4010203040100000000000000000000"},
    {{"DataPut", 1, 2, 3}, "f5010203000000000000000000000000"},
    {{"DataNew", 1, 20}, "f6011400000000000000000000000000"},
    {{"FrameGet", 1, 2, 3, 4, 5}, "f7010203040500000000000000000000"},
    {{"Destroy", 1, 2}, "f8010200000000000000000000000000"},
    {{"XPHandle", 1, 2, 3}, "f9010203000000000000000000000000"},
    {{"MathFloor", 1, 2}, "fa010200000000000000000000000000"},
    {{"LibCall", 1, 300, 2, 1}, "fb0102012c0100000000000000000000"},
    {{"RetN", 2, 3}, "fc020300000000000000000000000000"},
    {{"CallV", 4, 1, 2, 0, 1, 6}, "fd010200010600000400000000000000"},
    {{"RetV", 1, 2, 3}, "fe010203000000000000000000000000"},
    {{"PCall", 7, 1, 2, 1, 1}, "ff010201010000000700000000000000"},
    {{"PCall", 7, 1, 2, 1, 1, 9}, "ff010201010900000700000000000000"}
}

function M.eachOpcodeEncodesItsShippedBytes()
    local chunk, expected = {}, {}
    for index, case in ipairs(ENCODED) do
        local bytes = bytecode.encode(case[1])
        test.eq(hex(bytes), case[2], case[1][1])
        chunk[index] = bytes
        expected[index] = case[2]
    end
    test.eq(hex(table.concat(chunk)), table.concat(expected))
end

return M
