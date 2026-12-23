-- Render a handler graph for the test oracle and the Clang comparison.
-- The graph's exact types determine the C values and the test harness
-- supplies the handler ABI and runtime operations from nuppcore.h.
local regex = require("regex")
local CALLEEPATTERN = regex.compile([[([A-Za-z0-9_]+)$]])

local TYPES = {
    voidptr = "void *",
    uint64 = "uint64_t",
    int64 = "int64_t",
    boolean = "bool",
    float64 = "double",
    int64x2 = "nupp_int64x2"
}

local WRAPPING = {IAdd = "+", ISub = "-", NativeIMul = "*", IAnd = "&", IOr = "|", IXor = "^"}
local BINARY = {
    FAdd = "+",
    FSub = "-",
    FMul = "*",
    FDiv = "/",
    NativeSDiv = "/",
    NativeUDiv = "/",
    NativeSRem = "%",
    NativeURem = "%"
}
local RELATION = {["=="] = "==", ["~="] = "!=", ["<"] = "<", ["<="] = "<=", [">"] = ">", [">="] = ">="}
local UNARY = {
    NativeFloor = "native_floor",
    NativeCeil = "native_ceil",
    NativeSqrt = "native_sqrt",
    NativeFloatBits = "native_bits",
    NativeFloatFromBits = "native_fromBits"
}
local READ_CODE = {uint8 = "program_readByte", int32 = "program_readSigned32", uint64 = "program_readWord"}
local WIDTH = {[1] = 8, [2] = 16, [4] = 32, [8] = 64}

local function ctype(kind)
    return assert(TYPES[kind], "graph C type: " .. tostring(kind))
end

local function value(id)
    return "v" .. id
end

local function arguments(ids, first)
    local names = {}
    for i = first or 1, #ids do
        names[#names + 1] = value(ids[i])
    end

    return table.concat(names, ", ")
end

local function call(name, ids, first)
    return name .. "(" .. arguments(ids, first) .. ")"
end

local function callee(declaration)
    local module = declaration.moduleName
    return (CALLEEPATTERN:find(module)?.:get(1) or module) .. "_" .. declaration.name
end

local function cast(kind, expression)
    return "(" .. ctype(kind) .. ")" .. expression
end

local function integer(text, kind)
    local macro = text:sub(1, 1) == "-" and "INT64_C" or "UINT64_C"
    return cast(kind, macro .. "(" .. text .. ")")
end

local function binary(left, symbol, right)
    return left .. " " .. symbol .. " " .. right
end

local function memory(access, write)
    assert((not not access.write) == write, "graph C memory access direction")
    local suffix = access.kind == "voidptr" and "Pointer" or assert(WIDTH[access.width], "graph C memory width")
    return (write and "native_store" or "native_load") .. suffix
end

local function compare(args)
    return binary(value(args[1]), assert(RELATION[args[3]], "graph C comparison"), value(args[2]))
end

local function shift(args, kind, symbol)
    local left, count = cast("uint64", value(args[1])), value(args[2])
    return cast(kind, "(" .. cast("uint64", count) .. " >= 64 ? 0 : " .. binary(left, symbol, count) .. ")")
end

local function leaf(args)
    return call(callee(args[1]), args, 2)
end

local OPERATION = {
    NativeConstant = function(args, kind)
        return integer(args[1], kind)
    end,
    NativeBoolean = function(args)
        return args[1] and "true" or "false"
    end,
    NativeAddress = function(args)
        return "(uint64_t)(uintptr_t)" .. value(args[1])
    end,
    NativePointer = function(args)
        return "(void *)(uintptr_t)" .. value(args[1])
    end,
    NativeWordCast = function(args, kind)
        return cast(kind, value(args[1]))
    end,
    NativeAsWord = function(args)
        return cast("uint64", value(args[1]))
    end,
    IShl = function(args, kind)
        return shift(args, kind, "<<")
    end,
    IShrU = function(args, kind)
        return shift(args, kind, ">>")
    end,
    NativeICmp = compare,
    NativeFCmp = compare,
    NativeSelect = function(args)
        return ("%s ? %s : %s"):format(value(args[1]), value(args[2]), value(args[3]))
    end,
    ProgramLoad = function(args)
        local reader = assert(READ_CODE[args[3].kind], "graph C program load")
        return call(reader, {args[1], args[2]})
    end,
    FrameSlotRead = function(args)
        assert(args[4].class == "v" and not args[4].write, "graph C slot read")
        return call("slots_readValue", {args[1], args[2], args[3]})
    end,
    FrameSlotWrite = function(args)
        assert(args[5].class == "v" and args[5].write, "graph C slot write")
        return call("slots_writeValue", {args[1], args[2], args[3], args[4]})
    end,
    PointerOffset = function(args)
        return "(void *)((uint8_t *)" .. value(args[1]) .. " + " .. value(args[2]) .. ")"
    end,
    INot = function(args, kind)
        return cast(kind, "~" .. cast("uint64", value(args[1])))
    end,
    FNeg = function(args)
        return "-" .. value(args[1])
    end,
    NativeIntToFloat = function(args)
        return cast("float64", value(args[1]))
    end,
    NativeFloatToInt = function(args, kind)
        return call(kind == "uint64" and "native_unsignedInt" or "native_toInt", {args[1]})
    end,
    NativeLoad = function(args)
        return call(memory(args[3], false), {args[1], args[2]})
    end,
    NativeStore = function(args)
        return call(memory(args[4], true), {args[1], args[2], args[3]})
    end,
    NativeVLoad = function(args)
        return "*(const nupp_int64x2 *)((const uint8_t *)" .. value(args[1]) .. " + " .. value(args[2]) .. ")"
    end,
    NativeVSplat = function(args)
        local lane = integer(args[1], "uint64")
        return "(nupp_int64x2){" .. lane .. ", " .. lane .. "}"
    end,
    NativeVBinary = function(args)
        assert(args[3] == "add", "graph C vector operation")
        return binary(value(args[1]), "+", value(args[2]))
    end,
    NativeVReduceI = function(args, kind)
        assert(args[2] == "add", "graph C vector reduction")
        local vector = value(args[1])
        return cast(kind, "(" .. vector .. "[0] + " .. vector .. "[1])")
    end,
    NativeLeafCall = leaf,
    NativeHelperCall = leaf
}

local function expression(op, args, kind)
    if WRAPPING[op] then
        local left, right = value(args[1]), value(args[2])
        if kind == "int64" then
            return cast(kind, "(" .. binary(cast("uint64", left), WRAPPING[op], cast("uint64", right)) .. ")")
        end
        return binary(left, WRAPPING[op], right)
    end
    if BINARY[op] then
        return binary(value(args[1]), BINARY[op], value(args[2]))
    end
    if UNARY[op] then
        return call(UNARY[op], {args[1]})
    end

    return assert(OPERATION[op], "graph C operation: " .. op)(args, kind)
end

local function appendEdge(out, graph, edge, indent)
    if #edge.args > 0 then
        local params = graph.blocks[edge.target].params
        out[#out + 1] = indent .. "{"
        -- Save every argument before assigning the successor's parameter.
        for i, id in ipairs(edge.args) do
            out[#out + 1] = ("%s  %s t%d = %s;"):format(indent, ctype(graph.exactTypes[params[i]]), i, value(id))
        end
        for i in ipairs(edge.args) do
            out[#out + 1] = ("%s  %s = t%d;"):format(indent, value(params[i]), i)
        end
        out[#out + 1] = indent .. "}"
    end
    out[#out + 1] = indent .. "goto b" .. edge.target .. ";"
end

local function appendTerminator(out, graph, term)
    local name = term.kind
    if name == "dispatch" or name == "enter" then
        local macro = name == "dispatch" and "NUPP_DISPATCH" or "NUPP_ENTER"
        out[#out + 1] = "  NUPP_MUSTTAIL return " .. call(macro, term.args) .. ";"
    elseif name == "return" then
        out[#out + 1] = "  return " .. value(term.value) .. ";"
    elseif name == "nativeFail" then
        out[#out + 1] = "  return 0;"
    elseif name == "jump" then
        appendEdge(out, graph, term.edges[1], "  ")
    elseif name == "branch" then
        out[#out + 1] = "  if (" .. value(term.value) .. ") {"
        appendEdge(out, graph, term.edges[1], "    ")
        out[#out + 1] = "  }"
        appendEdge(out, graph, term.edges[2], "  ")
    else
        error("graph C terminator: " .. name)
    end
end

local function appendPrototypes(out, graph)
    local declared = {}
    for _, block in ipairs(graph.blocks) do
        for i, op in ipairs(block.op) do
            if op == "NativeLeafCall" then
                local decl = block.args[i][1]
                local name = callee(decl)
                if not declared[name] then
                    declared[name] = true
                    local params = {}
                    for index, kind in ipairs(decl.params) do
                        params[index] = ctype(kind)
                    end
                    local result = decl.result == "nil" and "void" or ctype(decl.result)
                    out[
                        #out + 1
                    ] = ("%s %s (%s);"):format(result, name, #params == 0 and "void" or table.concat(params, ", "))
                end
            end
        end
    end
end

local function emit(graph, name)
    local abi = graph.native
    assert(abi and abi.abi == "handler" and #abi.params == 6, "graph C requires a handler graph")
    local out, params, declared, targets = {}, {}, {}, {}
    for _, kind in pairs(graph.exactTypes) do
        if kind == "int64x2" then
            out[1] = "typedef uint64_t nupp_int64x2 __attribute__((vector_size(16), aligned(1), may_alias));"
            break
        end
    end
    appendPrototypes(out, graph)
    for id = 1, #abi.params do
        params[id] = "void *" .. value(id)
    end
    out[#out + 1] = ("NUPP_HANDLER uint64_t %s (%s) {"):format(name, table.concat(params, ", "))
    for id = 1, #abi.params do
        out[#out + 1] = "  (void)" .. value(id) .. ";"
        declared[id] = true
    end
    declared[0] = true

    local function declare(id)
        if not declared[id] then
            declared[id] = true
            out[#out + 1] = ("  %s %s __attribute__((unused));"):format(ctype(graph.exactTypes[id]), value(id))
        end
    end

    for _, block in ipairs(graph.blocks) do
        for _, id in ipairs(block.params) do
            declare(id)
        end
        for i = 1, #block.op do
            declare(block.dst[i])
        end
        for _, edge in ipairs(assert(block.term, "graph C open block").edges or {}) do
            targets[edge.target] = true
        end
    end
    for _, block in ipairs(graph.blocks) do
        if targets[block.id] then
            out[#out + 1] = "b" .. block.id .. ":;"
        end
        for i, op in ipairs(block.op) do
            local id = block.dst[i]
            local assignment = id == 0 and "" or value(id) .. " = "
            out[#out + 1] = "  " .. assignment .. expression(op, block.args[i], graph.exactTypes[id]) .. ";"
        end
        appendTerminator(out, graph, block.term)
    end
    out[#out + 1] = "}"

    return table.concat(out, "\n") .. "\n"
end

return {emit = emit}
