local G = require("nupp.compiler.vm.graph")
local image = require("nupp.compiler.vm.graphimage")
local graphemit = require("nupp.compiler.vm.graphemit")
local helpercontract = require("nupp.compiler.vm.helpercontract")
local framecontract = require("nupp.compiler.vm.framecontract")
local M = {}

local function fresh()
    local g = G.newNative({"voidptr", "voidptr", "voidptr", "voidptr", "voidptr", "voidptr"}, "uint64", "handler")
    return g, G.block(g)
end

local function dispatch(b, pc, pos)
    b.term = {kind = "dispatch", args = {pc or 1, 2, 3, 4, 5, 6}, edges = {}, pos = pos or 0}
end

local function constant(g, b, text, kind)
    return G.emitNative(g, b, "NativeConstant", {text}, kind or "int64")
end

local function programContract()
    return {source = "code", lifetime = "body", kind = "uint8", result = "int64", width = 1}
end

local function slotContract(write)
    return {class = "i", kind = "uint64", write = write or false, width = 8}
end

local function rejects(call, message)
    local ok, problem = pcall(call)
    assert(not ok, "accepted malformed native graph")
    if message then
        assert(tostring(problem):find(message, 1, true), tostring(problem))
    end
end

function M.imageAndListingConsumeVerifiedGraphsOnly()
    local g = G.new(0)
    g.name = "graphOnly"
    G.block(g).term = {kind = "return", edges = {}}
    local seen = 0
    local encoded = graphemit.image({g}, {shapes = {}, modules = {}}, function(value)
        assert(value == g)
        seen = seen + 1
    end)
    assert(seen == 1 and encoded == image.encode({functions = {g}}))
    local listing = graphemit.listing({name = g.name, id = 0, nparams = 0}, g)
    assert(#listing.instructions == 1 and listing.instructions[1].op == "RetNil")
    local invalidSeen = false
    rejects(function()
        graphemit.image({{graph = g}}, {shapes = {}, modules = {}}, function()
            invalidSeen = true
        end)
    end)
    assert(not invalidSeen)
    rejects(function()
        graphemit.listing({name = g.name}, {blocks = {{code = {}, term = {kind = "return"}}}})
    end)
    assert(image.encoder().addRegisters == nil)
end

function M.floatingConstantPoolsPreserveSignedZero()
    local positive, negative = assert(tonumber("0.0")), assert(tonumber("-0.0"))
    assert(math.type(positive) == "float" and math.type(negative) == "float")
    local encoder = image.encoder()
    local g = G.new(0)
    g.name = "zeros"
    g.constants = {
        {kind = "num", value = positive},
        {kind = "num", value = negative},
        {kind = "num", value = positive},
    }
    G.block(g).term = {kind = "return", edges = {}}
    encoder.add(g)
    local encoded = encoder.finish({})
    local offset = #image.MAGIC + 1

    local function varint()
        local value, factor = 0, 1
        while true do
            local byte = assert(encoded:byte(offset))
            offset = offset + 1
            value = value + (byte % 128) * factor
            if byte < 128 then
                return value - 1
            end
            factor = factor * 128
        end
    end

    assert(varint() == image.VERSION)
    local strings = varint()
    for _ = 1, strings do
        local length = varint()
        offset = offset + length
    end
    local wides = varint()
    offset = offset + wides * 8
    assert(varint() == 2, "floating constants lost zero sign or failed to intern")
    assert(encoded:sub(offset, offset + 7) == image.floatBytes(positive))
    assert(encoded:sub(offset + 8, offset + 15) == image.floatBytes(negative))
end

function M.nativeLeafGraphsRetainExactKindsContractsAndPositions()
    local g, b = fresh()
    local pos = G.position(g, 17, 9)
    local offset = constant(g, b, "2")
    local slot = G.emitNative(g, b, "ProgramLoad", {1, offset, programContract()}, "int64", pos)
    local value = G.emitNative(g, b, "FrameSlotRead", {6, 3, slot, slotContract()}, "uint64", pos)
    local mask = constant(g, b, "0xffffffffffffffff", "uint64")
    local result = G.emitNative(g, b, "IAnd", {value, mask}, "uint64", pos)
    G.emitNative(g, b, "FrameSlotWrite", {6, 3, slot, result, slotContract(true)}, nil, pos)
    local step = constant(g, b, "16")
    local pc = G.emitNative(g, b, "PointerOffset", {1, step}, "voidptr", pos)
    dispatch(b, pc, pos)
    G.verify(g)
    G.prune(g)
    G.verify(g)
    assert(g.native.abi == "handler" and g.native.result == "uint64" and #g.native.params == 6)
    assert(g.native.frameFromWindow == nil and g.native.tableArgument == nil)
    for index = 1, 6 do
        assert(g.native.params[index] == "voidptr" and g.exactTypes[index] == "voidptr")
        if index > 1 then
            assert(b.term.args[index] == index)
        end
    end
    assert(g.exactTypes[b.dst[2]] == "int64" and g.exactTypes[b.dst[3]] == "uint64")
    assert(b.args[2][3].lifetime == "body" and b.args[3][4].class == "i")
    assert(b.args[6][5].write and b.args[6][5].width == 8)
    assert(g.positions[b.pos[2]].line == 17 and g.positions[b.term.pos].column == 9)
end

function M.nativePruningKeepsDispatchOnlyParametersAndRemapsExactKinds()
    local g, entry = fresh()
    local next = G.block(g)
    local dead1 = G.nativeValue(g, "uint64")
    local dead2 = G.nativeValue(g, "uint64")
    local pc = G.nativeValue(g, "voidptr")
    next.params = {dead1, dead2, pc}
    local ignored = constant(g, entry, "42", "uint64")
    entry.term = {kind = "jump", edges = {{target = next.id, args = {ignored, ignored, 1}}}}
    dispatch(next, pc)
    G.verify(g)
    G.prune(g)
    G.verify(g)
    assert(#next.params == 1 and #entry.term.edges[1].args == 1)
    assert(next.params[1] == next.term.args[1] and next.params[1] ~= pc)
    assert(g.exactTypes[next.params[1]] == "voidptr")
    assert(g.exactTypes[entry.dst[1]] == "uint64")
end

function M.nativeEdgesRequireExactKindsWithinTheirSharedStorageClass()
    local g, entry = fresh()
    local next = G.block(g)
    next.params = {G.nativeValue(g, "uint64")}
    entry.term = {kind = "jump", edges = {{target = next.id, args = {1}}}}
    dispatch(next)
    rejects(
        function()
            G.verify(g)
        end,
        "edge exact kind mismatch"
    )
end

function M.nativeGraphsRejectCrossBlockUsesAndMissingExactKinds()
    local g, entry = fresh()
    local next = G.block(g)
    local later = constant(g, next, "7", "uint64")
    G.emitNative(g, entry, "IAdd", {later, later}, "uint64")
    entry.term = {kind = "jump", edges = {{target = next.id, args = {}}}}
    dispatch(next)
    rejects(
        function()
            G.verify(g)
        end,
        "outside its closed block"
    )
    g, entry = fresh()
    constant(g, entry, "7", "uint64")
    dispatch(entry)
    g.exactTypes[7] = nil
    rejects(
        function()
            G.verify(g)
        end,
        "missing native exact types"
    )
end

function M.nativeConstantsPreserveFullWidthAndRejectOverflow()
    for _, case in ipairs({
        {"18446744073709551615", "uint64"},
        {"0xffffffffffffffff", "uint64"},
        {"9223372036854775807", "int64"},
        {"-9223372036854775808", "int64"},
        {"-0x8000000000000000", "int64"},
    }) do
        local g, b = fresh()
        local id = constant(g, b, case[1], case[2])
        dispatch(b)
        G.verify(g)
        assert(b.args[1][1] == case[1] and g.exactTypes[id] == case[2])
    end
    for _, case in ipairs({
        {"18446744073709551616", "uint64"},
        {"0x10000000000000000", "uint64"},
        {"9223372036854775808", "int64"},
        {"-9223372036854775809", "int64"},
        {"-1", "uint64"},
        {"1.0", "int64"},
        {"0xg", "int64"},
        {"nan", "int64"},
    }) do
        local g, b = fresh()
        constant(g, b, case[1], case[2])
        dispatch(b)
        rejects(function()
            G.verify(g)
        end)
    end
end

function M.nativeContractsRejectIncorrectMemoryAndArithmeticMeanings()
    for _, change in ipairs({
        function(c)
            c.source = "function-table"
        end,
        function(c)
            c.lifetime = "process"
        end,
        function(c)
            c.width = 8
        end,
        function(c)
            c.result = "uint64"
        end,
        function(c)
            c.hidden = true
        end,
    }) do
        local g, b = fresh()
        local c = programContract()
        change(c)
        G.emitNative(g, b, "ProgramLoad", {1, constant(g, b, "1"), c}, "int64")
        dispatch(b)
        rejects(function()
            G.verify(g)
        end)
    end
    for _, change in ipairs({
        function(c)
            c.class = "v"
        end,
        function(c)
            c.kind = "number"
        end,
        function(c)
            c.width = 4
        end,
        function(c)
            c.write = true
        end,
    }) do
        local g, b = fresh()
        local c = slotContract()
        change(c)
        G.emitNative(g, b, "FrameSlotRead", {6, 3, constant(g, b, "1"), c}, "uint64")
        dispatch(b)
        rejects(function()
            G.verify(g)
        end)
    end
    local g, b = fresh()
    G.emitNative(g, b, "FrameSlotRead", {6, 4, constant(g, b, "1"), slotContract()}, "uint64")
    dispatch(b)
    rejects(
        function()
            G.verify(g)
        end,
        "frame/window identity"
    )
    g, b = fresh()
    local x = constant(g, b, "1", "int64")
    local y = constant(g, b, "2", "uint64")
    G.emitNative(g, b, "IAdd", {x, y}, "uint64")
    dispatch(b)
    rejects(
        function()
            G.verify(g)
        end,
        "operand kind mismatch"
    )
end

function M.nativeDispatchRequiresTheEntryFrameWindowsAndContext()
    for _, index in ipairs({2, 3, 4, 5, 6}) do
        local g, b = fresh()
        dispatch(b)
        b.term.args[index] = index == 2 and 3 or 2
        rejects(
            function()
                G.verify(g)
            end,
            "changes frame/window/context identity"
        )
    end
    local g, b = fresh()
    dispatch(b, constant(g, b, "0"))
    rejects(
        function()
            G.verify(g)
        end,
        "dispatch operand kind"
    )
    g, b = fresh()
    dispatch(b)
    g.native.params[6] = nil
    rejects(
        function()
            G.verify(g)
        end,
        "invalid native handler signature"
    )
    g, b = fresh()
    dispatch(b)
    g.native.params[6] = "uint64"
    rejects(
        function()
            G.verify(g)
        end,
        "native handler parameter kind"
    )
end

function M.nativeGraphsCannotDeriveOrSerializeAsGuestInstructions()
    local g, b = fresh()
    dispatch(b)
    G.verify(g)
    rejects(
        function()
            G.lower(g)
        end,
        "native graph requires machine emission"
    )
    rejects(
        function()
            image.encoder().add(g)
        end,
        "native-system graphs cannot be encoded"
    )
    -- A guest graph cannot smuggle a systems operation into its VM derivation.
    g = G.new(0)
    b = G.block(g)
    G.emit(g, b, "NativeConstant", {"1"})
    b.term = {kind = "return", edges = {}}
    rejects(
        function()
            G.verify(g)
        end,
        "native operation requires a native graph"
    )
end

function M.nativeDefinitionsRequireDenseFiniteIntegerValueIds()
    for _, invalid in ipairs({7.5, 99.5, 0, -1, "7", math.huge, -math.huge}) do
        local g, b = fresh()
        local id = constant(g, b, "1", "uint64")
        local kind, slot, exact = g.types[id], g.slots[id], g.exactTypes[id]
        g.types[id], g.slots[id], g.exactTypes[id] = nil, nil, nil
        -- Hash-only entries must not extend the graph's dense SSA namespace.
        g.types[invalid], g.slots[invalid], g.exactTypes[invalid] = kind, slot, exact
        b.dst[1] = invalid
        dispatch(b)
        rejects(
            function()
                G.verify(g)
            end,
            "value id outside dense table"
        )
    end
    for _, invalid in ipairs({7, 999, 0 / 0}) do
        local g, b = fresh()
        local id = constant(g, b, "1", "uint64")
        b.dst[1] = invalid
        if invalid == 7 then
            g.types[id], g.slots[id], g.exactTypes[id] = nil, nil, nil
        end
        dispatch(b)
        rejects(function()
            G.verify(g)
        end)
    end
end

function M.nativeUsesCannotForgeFractionalGlobalParameters()
    for _, invalid in ipairs({1.5, 6.5, 999, 0, -1, math.huge, -math.huge}) do
        local g, b = fresh()
        g.types[invalid], g.slots[invalid], g.exactTypes[invalid] = "i", 0, "voidptr"
        dispatch(b, invalid)
        rejects(function()
            G.verify(g)
        end)
    end
    local g, b = fresh()
    dispatch(b, 0 / 0)
    rejects(function()
        G.verify(g)
    end)
    -- The same dense-id rule applies to existing guest graphs.
    g = G.new(2)
    b = G.block(g)
    g.types[1.5], g.slots[1.5] = "v", 0
    local result = G.emit(g, b, "Move", {1.5})
    b.term = {kind = "return", value = result, edges = {}}
    rejects(
        function()
            G.verify(g)
        end,
        "outside its closed block"
    )
end

function M.nativeEdgesCannotTargetDictionaryOnlyBlocks()
    for _, invalid in ipairs({0, -1, 1.5, 2.5, 999, "2", math.huge, -math.huge}) do
        local g, b = fresh()
        local following = G.block(g)
        dispatch(following)
        if invalid ~= 999 then
            g.blocks[invalid] = {params = {}}
        end
        b.term = {kind = "jump", edges = {{target = invalid, args = {}}}}
        rejects(
            function()
                G.verify(g)
            end,
            "bad graph target"
        )
    end
    local g, b = fresh()
    b.term = {kind = "jump", edges = {{target = 0 / 0, args = {}}}}
    rejects(
        function()
            G.verify(g)
        end,
        "bad graph target"
    )
end

function M.nativeFloatWidthsAndBooleanBranchesKeepExactKinds()
    local g, entry = fresh()
    local yes, no = G.block(g), G.block(g)
    local slot = constant(g, entry, "0")
    local fp = {class = "f", kind = "float64", write = false, width = 8}
    local left = G.emitNative(g, entry, "FrameSlotRead", {6, 4, slot, fp}, "float64")
    local right = G.emitNative(g, entry, "NativeIntToFloat", {slot}, "float64")
    local sum = G.emitNative(g, entry, "FAdd", {left, right}, "float64")
    local narrowed = G.emitNative(g, entry, "NativeFloatConvert", {sum}, "float32")
    local promoted = G.emitNative(g, entry, "NativeFloatConvert", {narrowed}, "float64")
    local condition = G.emitNative(g, entry, "NativeFCmp", {sum, promoted, "=="}, "boolean")
    local carried = G.nativeValue(g, "float64")
    yes.params = {carried}
    entry.term = {
        kind = "branch",
        value = condition,
        edges = {{target = yes.id, args = {promoted}}, {target = no.id, args = {}}}
    }
    local index = constant(g, yes, "1")
    G.emitNative(
        g,
        yes,
        "FrameSlotWrite",
        {6, 4, index, carried, {class = "f", kind = "float64", write = true, width = 8}},
        nil
    )
    dispatch(yes)
    dispatch(no)
    G.verify(g)
    G.prune(g)
    G.verify(g)
    assert(#yes.params == 1, "float slot effect lost its transported value")
    assert(g.exactTypes[yes.params[1]] == "float64")
    assert(g.exactTypes[entry.term.value] == "boolean")
    assert(g.exactTypes[entry.dst[5]] == "float32")
end

function M.nativeScalarConversionsRejectErasedWidthsAndSignedness()
    for _, kind in ipairs({"number", "float", "int32", "uint32"}) do
        local g = fresh()
        rejects(
            function()
                G.nativeValue(g, kind)
            end,
            "invalid native graph value kind"
        )
    end
    for _, op in ipairs({"FAdd", "NativeFCmp"}) do
        local g, b = fresh()
        local word = constant(g, b, "1")
        local f64 = G.emitNative(g, b, "NativeIntToFloat", {word}, "float64")
        local f32 = G.emitNative(g, b, "NativeFloatConvert", {f64}, "float32")
        G.emitNative(g, b, op, op == "FAdd" and {f64, f32} or {f64, f32, "=="}, op == "FAdd" and "float64" or "boolean")
        dispatch(b)
        rejects(
            function()
                G.verify(g)
            end,
            "operand kind mismatch"
        )
    end
    local g, b = fresh()
    local word = constant(g, b, "1")
    local value = G.emitNative(g, b, "NativeIntToFloat", {word}, "float64")
    G.emitNative(g, b, "NativeFloatBits", {value}, "int64")
    dispatch(b)
    rejects(
        function()
            G.verify(g)
        end,
        "encoding produces a word"
    )
end

function M.nativeSelectionsRetainBoxedBitsAndRefuseMixedKinds()
    local g, b = fresh()
    local condition = G.emitNative(g, b, "NativeBoolean", {true}, "boolean")
    local yes = constant(g, b, "18446744073709551615", "uint64")
    local no = constant(g, b, "0x7ff9000000000000", "uint64")
    local selected = G.emitNative(g, b, "NativeSelect", {condition, yes, no}, "uint64")
    G.emitNative(g, b, "FrameSlotWrite", {
        6,
        2,
        constant(g, b, "0"),
        selected,
        {class = "v", kind = "uint64", write = true, width = 8}
    })
    dispatch(b)
    G.verify(g)
    G.prune(g)
    G.verify(g)
    assert(g.exactTypes[selected] == "uint64")
    local signed = G.emitNative(g, b, "NativeWordCast", {yes}, "int64")
    G.emitNative(g, b, "NativeSelect", {condition, yes, signed}, "uint64")
    rejects(
        function()
            G.verify(g)
        end,
        "operand kind mismatch"
    )
end

local function helperDeclaration(params, result)
    return {
        moduleName = "nupp.runtime.vm.helpers",
        name = "declaredHelper",
        params = params,
        result = result,
        effects = {mayCollect = true, mayPark = false, mayRaise = true, pure = false},
    }
end

function M.namedHelperOperandsAndEffectsSurviveTransportPruning()
    local g, entry = fresh()
    local next = G.block(g)
    local carried = G.nativeValue(g, "int64")
    next.params = {carried}
    local index = constant(g, entry, "5")
    entry.term = {kind = "jump", edges = {{target = next.id, args = {index}}}}
    local declaration = helperDeclaration({"voidptr", "int64"}, "float64")
    local result = G.emitNative(g, next, "NativeHelperCall", {declaration, 5, carried}, "float64")
    local effect = helperDeclaration({"float64"}, "nil")
    G.emitNative(g, next, "NativeHelperCall", {effect, result})
    G.emitNative(g, next, "NativeHelperCall", {helperDeclaration({}, "nil")})
    next.term = {kind = "nativeFail", edges = {}}
    G.verify(g)
    G.prune(g)
    G.verify(g)
    assert(#next.params == 1 and #entry.term.edges[1].args == 1)
    assert(next.args[1][3] == next.params[1], "helper-only block argument was lost")
    assert(g.exactTypes[next.dst[1]] == "float64" and next.dst[2] == 0 and next.dst[3] == 0)
    assert(next.args[1][1] == declaration and declaration.effects.mayCollect and declaration.effects.mayRaise)
    assert(not declaration.effects.mayPark and not declaration.effects.pure)
end

function M.namedHelpersRefuseMissingEffectsAndInexactOrChangedSignatures()
    for _, change in ipairs({
        function(c)
            c.params[1] = "number"
        end,
        function(c)
            c.params[1] = "int64"
        end,
        function(c)
            c.params[2] = "uint64"
        end,
        function(c)
            c.result = "uint64"
        end,
        function(c)
            c.result = "number"
        end,
        function(c)
            c.effects.mayPark = nil
        end,
        function(c)
            c.effects.pure = true
        end,
        function(c)
            c.effects.unknown = true
        end,
        function(c)
            c.moduleName = "other.helpers"
        end,
        function(c)
            c.name = "bad helper"
        end,
        function(c)
            c.params.hidden = "int64"
        end,
    }) do
        local g, b = fresh()
        local declaration = helperDeclaration({"voidptr"}, "int64")
        change(declaration)
        G.emitNative(g, b, "NativeHelperCall", {declaration, 5}, "int64")
        dispatch(b)
        rejects(function()
            G.verify(g)
        end)
    end
    local g, b = fresh()
    G.emitNative(g, b, "NativeHelperCall", {helperDeclaration({"voidptr"}, "nil"), 5})
    dispatch(b)
    b.args[1][2] = 7
    rejects(
        function()
            G.verify(g)
        end,
        "outside its closed block"
    )
end

local function memoryContract(kind, width, signed, write)
    return {source = "live", kind = kind, width = width, signed = signed, write = write}
end

function M.liveNativeMemoryKeepsWidthsSignednessAndPointerBits()
    local g, b = fresh()
    local offset = G.emitNative(g, b, "NativeLayout", {"FuncInfo.consts"}, "int64")
    local pointer = G.emitNative(g, b, "NativeLoad", {5, offset, memoryContract("voidptr", 8, false, false)}, "voidptr")
    local address = G.emitNative(g, b, "NativeAddress", {pointer}, "uint64")
    local restored = G.emitNative(g, b, "NativePointer", {address}, "voidptr")
    for _, case in ipairs({
        {"int64", 1, false},
        {"int64", 2, false},
        {"int64", 4, true},
        {"int64", 8, true},
        {"uint64", 8, false},
        {"float32", 4, false},
        {"float64", 8, false}
    }) do
        local kind, width, signed = unpack(case)
        local value = G.emitNative(
            g,
            b,
            "NativeLoad",
            {restored, offset, memoryContract(kind, width, signed, false)},
            kind
        )
        if width >= 4 then
            G.emitNative(g, b, "NativeStore", {restored, offset, value, memoryContract(kind, width, signed, true)})
        end
    end
    dispatch(b)
    G.verify(g)
    G.prune(g)
    G.verify(g)
    assert(b.args[1][1] == "FuncInfo.consts")
    assert(b.args[2][3].source == "live" and b.args[2][3].kind == "voidptr")
end

function M.liveMemoryRejectsFrozenClaimsErasedWidthsAndWrongPointers()
    for _, change in ipairs({
        function(c)
            c.source = "code"
        end,
        function(c)
            c.readonly = true
        end,
        function(c)
            c.write = true
        end,
        function(c)
            c.signed = nil
        end,
        function(c)
            c.kind = "number"
        end,
        function(c)
            c.width = 4
        end,
        function(c)
            c.signed = true
        end,
    }) do
        local g, b = fresh()
        local access = memoryContract("float64", 8, false, false)
        change(access)
        G.emitNative(g, b, "NativeLoad", {5, constant(g, b, "0"), access}, "float64")
        dispatch(b)
        rejects(function()
            G.verify(g)
        end)
    end
    local g, b = fresh()
    local word = constant(g, b, "0", "uint64")
    G.emitNative(g, b, "NativeLoad", {word, constant(g, b, "0"), memoryContract("uint64", 8, false, false)}, "uint64")
    dispatch(b)
    rejects(
        function()
            G.verify(g)
        end,
        "operand kind mismatch"
    )
end

local function varargContract()
    return {class = "vararg", kind = "uint64", write = false, width = 8}
end

local function invalidatingHelper(g, b, effect)
    return G.emitNative(g, b, "NativeHelperCall", {
        {
            moduleName = "nupp.runtime.vm.statehelpers",
            name = "poll",
            params = {"voidptr"},
            result = "nil",
            effects = {mayCollect = effect == "collect", mayPark = effect == "park", mayRaise = true, pure = false}
        },
        5
    })
end

function M.varargReadsRetainTheOriginalOwningFrameAndReadOnlyValueKind()
    local g, b = fresh()
    local slot = constant(g, b, "16384")
    G.emitNative(g, b, "FrameVarargRead", {6, slot, varargContract()}, "uint64")
    dispatch(b)
    G.verify(g)
    G.prune(g)
    G.verify(g)
    for _, change in ipairs({
        function(args)
            args[1] = 2
        end,
        function(args)
            args[3].write = true
        end,
        function(args)
            args[3].class = "v"
        end,
        function(args)
            args[3].kind = "int64"
        end,
        function(args)
            args[3].width = 16
        end
    }) do
        local contract = varargContract()
        local args = {6, slot, contract}
        change(args)
        b.args[2] = args
        rejects(function()
            G.verify(g)
        end)
    end
    g, b = fresh()
    local offset = constant(g, b, "0")
    local pointer = G.emitNative(g, b, "PointerOffset", {6, offset}, "voidptr")
    G.emitNative(g, b, "FrameVarargRead", {pointer, offset, varargContract()}, "uint64")
    dispatch(b)
    rejects(
        function()
            G.verify(g)
        end,
        "owning frame identity"
    )
    g, b = fresh()
    slot = constant(g, b, "0")
    G.emitNative(g, b, "FrameSlotRead", {6, 2, slot, varargContract()}, "uint64")
    dispatch(b)
    rejects(
        function()
            G.verify(g)
        end,
        "frame/window identity"
    )
    g, b = fresh()
    g.native.abi = "leaf"
    slot = constant(g, b, "0")
    local value = G.emitNative(g, b, "FrameVarargRead", {6, slot, varargContract()}, "uint64")
    b.term = {kind = "return", value = value, edges = {}}
    rejects(
        function()
            G.verify(g)
        end,
        "cannot access VM state"
    )
end

function M.collectingAndParkingInvalidateEntrySlotsAcrossJoinsAndLoops()
    for _, effect in ipairs({"collect", "park"}) do
        for _, region in ipairs({"vararg", "value", "integer", "float"}) do
            local g, b = fresh()
            local slot = constant(g, b, "0")
            invalidatingHelper(g, b, effect)
            if region == "vararg" then
                G.emitNative(g, b, "FrameVarargRead", {6, slot, varargContract()}, "uint64")
            else
                local window = ({value = 2, integer = 3, float = 4})[region]
                local kind = region == "float" and "float64" or "uint64"
                G.emitNative(
                    g,
                    b,
                    "FrameSlotRead",
                    {6, window, slot, {class = region:sub(1, 1), kind = kind, write = false, width = 8}},
                    kind
                )
            end
            b.term = {kind = "nativeFail", edges = {}}
            rejects(
                function()
                    G.verify(g)
                end,
                "invalidated entry frame"
            )
        end
        -- The prior metadata fixture's write after a collecting helper is
        -- invalid even when the written word itself is still available.
        local g, entry = fresh()
        local slot = constant(g, entry, "0")
        local word = constant(g, entry, "18446744073709551615", "uint64")
        invalidatingHelper(g, entry, effect)
        G.emitNative(g, entry, "FrameSlotWrite", {6, 3, slot, word, slotContract(true)})
        entry.term = {kind = "nativeFail", edges = {}}
        rejects(
            function()
                G.verify(g)
            end,
            "invalidated entry frame"
        )
        g, entry = fresh()
        local yes, no, join = G.block(g), G.block(g), G.block(g)
        local condition = G.emitNative(g, entry, "NativeBoolean", {true}, "boolean")
        entry.term = {
            kind = "branch",
            value = condition,
            edges = {{target = yes.id, args = {}}, {target = no.id, args = {}}}
        }
        invalidatingHelper(g, yes, effect)
        yes.term = {kind = "jump", edges = {{target = join.id, args = {}}}}
        no.term = {kind = "jump", edges = {{target = join.id, args = {}}}}
        dispatch(join)
        rejects(
            function()
                G.verify(g)
            end,
            "invalidated entry windows"
        )
        g, entry = fresh()
        local loop = G.block(g)
        entry.term = {kind = "jump", edges = {{target = loop.id, args = {}}}}
        local slot = constant(g, loop, "0")
        G.emitNative(g, loop, "FrameVarargRead", {6, slot, varargContract()}, "uint64")
        invalidatingHelper(g, loop, effect)
        loop.term = {kind = "jump", edges = {{target = loop.id, args = {}}}}
        rejects(
            function()
                G.verify(g)
            end,
            "invalidated entry frame"
        )
        -- A terminal failure needs no retained frame/window capability.
        g, entry = fresh()
        invalidatingHelper(g, entry, effect)
        entry.term = {kind = "nativeFail", edges = {}}
        G.verify(g)
    end
    local g, b = fresh()
    invalidatingHelper(g, b, "none")
    local slot = constant(g, b, "0")
    G.emitNative(g, b, "FrameVarargRead", {6, slot, varargContract()}, "uint64")
    dispatch(b)
    G.verify(g)
end

local function recoveringGraph(support)
    local g = support and G.newNative({"voidptr", "voidptr", "uint64", "int64"}, "uint64", "support")
        or G.newNative({"voidptr", "voidptr", "voidptr", "voidptr", "voidptr", "voidptr"}, "uint64", "handler")
    local entry, ready, failed = G.block(g), G.block(g), G.block(g)
    local context = support and 2 or 5
    local declaration = {
        moduleName = "nupp.runtime.vm.modulehelpers",
        name = "requireModule",
        params = {"voidptr"},
        result = "nil",
        effects = {mayCollect = true, mayPark = true, mayRaise = true, pure = false},
        normalReturn = {context = 1, frame = "caller", outcomes = "ready-error", synchronized = true},
    }
    G.emitNative(g, entry, "NativeHelperCall", {declaration, context})
    local status = G.emitNative(g, entry, "FrameStatus", {context, {kind = "status"}}, "int64")
    local errorStatus = constant(g, entry, "-4")
    local raised = G.emitNative(g, entry, "NativeICmp", {status, errorStatus, "=="}, "boolean")
    entry.term = {
        kind = "branch",
        value = raised,
        edges = {{target = failed.id, args = {}}, {target = ready.id, args = {}}}
    }
    failed.term = {kind = "nativeFail", edges = {}}
    local frame = G.emitNative(g, ready, "FrameRecover", {context, {kind = "recover"}}, "voidptr")
    local windows = {}
    for _, class in ipairs({"v", "i", "f"}) do
        windows[
            #windows + 1
        ] = G.emitNative(g, ready, "FrameWindow", {context, frame, {kind = "window", class = class}}, "voidptr")
    end
    ready.term = {kind = "dispatch", args = {1, windows[1], windows[2], windows[3], context, frame}, edges = {}}

    return g, entry, ready, failed, declaration, frame, windows
end

function M.normalReturnRecoveryCreatesFreshOwnedWindowsForHandlersAndSupport()
    for _, support in ipairs({false, true}) do
        local g, _, ready, _, _, frame, windows = recoveringGraph(support)
        local slot = constant(g, ready, "0")
        local value = constant(g, ready, "18446744073709551615", "uint64")
        G.emitNative(g, ready, "FrameSlotWrite", {
            frame,
            windows[1],
            slot,
            value,
            {class = "v", kind = "uint64", write = true, width = 8}
        })
        G.emitNative(g, ready, "FrameSlotRead", {frame, windows[2], slot, slotContract()}, "uint64")
        G.emitNative(g, ready, "FrameVarargRead", {frame, slot, varargContract()}, "uint64")
        G.verify(g);
        G.prune(g);
        G.verify(g)
        assert(g.native.abi == (support and "support" or "handler"))
    end
end

function M.frameRecoveryRequiresNamedNormalAuthorityAndTheReadyEdge()
    for _, change in ipairs({
        function(_, _, _, _, declaration)
            declaration.normalReturn = nil
        end,
        function(_, _, _, _, declaration)
            declaration.normalReturn.outcomes = "ready-error-parked"
        end,
        function(_, _, _, _, declaration)
            declaration.normalReturn.synchronized = false
        end,
        function(_, entry)
            entry.args[1][2] = 2
        end,
        function(_, entry)
            entry.args[3][1] = "-3"
        end,
        function(_, entry)
            entry.term.edges[1], entry.term.edges[2] = entry.term.edges[2], entry.term.edges[1]
        end,
    }) do
        local g, entry, ready, failed, declaration = recoveringGraph(false)
        change(g, entry, ready, failed, declaration)
        rejects(function()
            G.verify(g)
        end)
    end
    local g, _, ready = recoveringGraph(false)
    ready.args[1][1] = 2
    rejects(
        function()
            G.verify(g)
        end,
        "context identity"
    )
end

function M.recoveryNeverRevivesOldOrForeignFrameWindows()
    for _, change in ipairs({
        function(_, ready)
            ready.term.args[2] = 2
        end,
        function(_, ready)
            ready.term.args[6] = 6
        end,
        function(g, ready, frame, windows)
            local slot = constant(g, ready, "0")
            G.emitNative(g, ready, "FrameSlotRead", {6, windows[2], slot, slotContract()}, "uint64")
        end,
        function(g, ready, frame)
            local slot = constant(g, ready, "0")
            G.emitNative(g, ready, "FrameSlotRead", {frame, 3, slot, slotContract()}, "uint64")
        end,
        function(g, ready, frame, windows)
            local other = G.emitNative(g, ready, "FrameRecover", {5, {kind = "recover"}}, "voidptr")
            ready.term.args[6] = other
        end,
        function(g, ready, frame, windows)
            local zero = constant(g, ready, "0")
            ready.term.args[3] = G.emitNative(g, ready, "PointerOffset", {windows[2], zero}, "voidptr")
        end,
    }) do
        local g, _, ready, _, _, frame, windows = recoveringGraph(false)
        change(g, ready, frame, windows)
        rejects(function()
            G.verify(g)
        end)
    end
end

function M.recoveredCapabilitiesTransportThroughClosedBlocksWithoutForgingOwners()
    local g, _, ready, _, _, frame, windows = recoveringGraph(false)
    local next = G.block(g)
    for _ = 1, 4 do
        next.params[#next.params + 1] = G.nativeValue(g, "voidptr")
    end
    ready.term = {kind = "jump", edges = {{target = next.id, args = {frame, windows[1], windows[2], windows[3]}}}}
    next.term = {
        kind = "dispatch",
        args = {1, next.params[2], next.params[3], next.params[4], 5, next.params[1]},
        edges = {}
    }
    G.verify(g);
    G.prune(g);
    G.verify(g)
    -- A second edge carrying raw pointers cannot inherit the first edge's owner.
    local g2, _, ready2, failed2, _, frame2, windows2 = recoveringGraph(false)
    local join = G.block(g2)
    for _ = 1, 4 do
        join.params[#join.params + 1] = G.nativeValue(g2, "voidptr")
    end
    ready2.term = {kind = "jump", edges = {{target = join.id, args = {frame2, windows2[1], windows2[2], windows2[3]}}}}
    failed2.term = {kind = "jump", edges = {{target = join.id, args = {6, 2, 3, 4}}}}
    join.term = {
        kind = "dispatch",
        args = {1, join.params[2], join.params[3], join.params[4], 5, join.params[1]},
        edges = {}
    }
    rejects(
        function()
            G.verify(g2)
        end,
        "changes owner/class"
    )
end

function M.collectingParkingAndUnknownWritesInvalidateRecoveredCapabilities()
    for _, effect in ipairs({"collect", "park", "none", "store"}) do
        local g, _, ready = recoveringGraph(false)
        if effect == "store" then
            local offset = constant(g, ready, "0")
            local word = constant(g, ready, "0", "uint64")
            G.emitNative(g, ready, "NativeStore", {
                5,
                offset,
                word,
                {source = "live", kind = "uint64", width = 8, signed = false, write = true}
            })
        else
            invalidatingHelper(g, ready, effect)
        end
        rejects(
            function()
                G.verify(g)
            end,
            "invalidated entry windows"
        )
    end
    local g, _, ready = recoveringGraph(false)
    local loop = G.block(g)
    for _ = 1, 4 do
        loop.params[#loop.params + 1] = G.nativeValue(g, "voidptr")
    end
    ready.term = {
        kind = "jump",
        edges = {{target = loop.id, args = {ready.dst[1], ready.dst[2], ready.dst[3], ready.dst[4]}}}
    }
    local slot = constant(g, loop, "0")
    G.emitNative(g, loop, "FrameVarargRead", {loop.params[1], slot, varargContract()}, "uint64")
    invalidatingHelper(g, loop, "collect")
    loop.term = {kind = "jump", edges = {{target = loop.id, args = loop.params}}}
    rejects(
        function()
            G.verify(g)
        end,
        "invalidated entry frame"
    )
end

function M.frameAndNormalReturnMetadataRejectUnprovenAuthority()
    local function definition(name, fields)
        local arguments = {}
        for key, value in pairs(fields) do
            arguments[#arguments + 1] = {name = key, kind = "value", value = value}
        end

        return {annotations = {{name = name, arguments = arguments}}}
    end

    local normal = {context = 1, frame = "caller", outcomes = "ready-error", synchronized = true}
    local valid = definition("vmNormalReturn", normal)
    assert(helpercontract.normalReturn({}, "ordinary") == nil)
    assert(helpercontract.normalReturn(valid, "loader").context == 1)
    for _, field in ipairs({"context", "frame", "outcomes", "synchronized"}) do
        local missing = {}
        for name, value in pairs(normal) do
            if name ~= field then
                missing[name] = value
            end
        end
        rejects(function()
            helpercontract.normalReturn(definition("vmNormalReturn", missing), "missing")
        end)
    end
    for _, fields in ipairs({
        {context = 1.5, frame = "caller", outcomes = "ready-error", synchronized = true},
        {context = 1, frame = "current", outcomes = "ready-error", synchronized = true},
        {context = 1, frame = "caller", outcomes = "ready-error-parked", synchronized = true},
        {context = 1, frame = "caller", outcomes = "ready-error", synchronized = false},
    }) do
        rejects(function()
            helpercontract.normalReturn(definition("vmNormalReturn", fields), "invalid")
        end)
    end
    for _, name in ipairs({"vmNormalReturn", "vmFrameAccess"}) do
        for _, corruption in ipairs({"duplicate-contract", "duplicate-field", "nonliteral", "unknown"}) do
            local node = definition(name, name == "vmNormalReturn" and normal or {kind = "window", class = "v"})
            local annotation = node.annotations[1]
            if corruption == "duplicate-contract" then
                node.annotations[2] = annotation
            elseif corruption == "duplicate-field" then
                annotation.arguments[#annotation.arguments + 1] = annotation.arguments[1]
            elseif corruption == "nonliteral" then
                annotation.arguments[1].kind = "expr"
            else
                annotation.arguments[#annotation.arguments + 1] = {name = "hidden", kind = "value", value = true}
            end
            rejects(function()
                if name == "vmNormalReturn" then
                    helpercontract.normalReturn(node, corruption)
                else
                    framecontract.read(node, corruption)
                end
            end)
        end
    end
    for _, kind in ipairs({"status", "recover", "window"}) do
        local access = framecontract.read(
            definition("vmFrameAccess", {
                kind = kind,
                class = kind == "window" and "i" or nil
            }),
            kind
        )
        assert(access.kind == kind)
    end
    for _, fields in ipairs({
        {},
        {kind = "raw"},
        {kind = "window"},
        {kind = "window", class = "vararg"},
        {kind = "recover", class = "v"}
    }) do
        rejects(function()
            framecontract.read(definition("vmFrameAccess", fields), "invalid")
        end)
    end
end

local function checkedBorrowTransfer()
    local parser = require("nupp.compiler.syntax.parser")
    local checker = require("nupp.compiler.check")
    local environment = require("nupp.compiler.project.env")
    local nativegraph = require("nupp.compiler.vm.nativegraph")
    local units = require("nupp.compiler.pe.units")
    local unitoptions = require("helpers.unitoptions")
    local fs = require("nupp.compiler.fs")
    local trivia = require("nupp.compiler.syntax.triviaarena")
    trivia.installDefault(require("nupp.compiler.syntax.triviaarena.table"))
    local root = fs.absolute(assert(debug.getinfo(1, "S").source:match("^@(.*)[/\\]")) .. "/..")
    local path = root .. "/src/nupp/test/checkedborrow.nupp"
    local moduleName = "nupp.test.checkedborrow"
    local parsed = parser.parse(
        [[
module nupp.test.checkedborrow
local function borrowSlow(pc: voidptr, context: voidptr, borrowed: voidptr): uint64
    return 0ULL
end
export function transfer(pc: voidptr, regs: voidptr, ints: voidptr, floats: voidptr, context: voidptr, frame: voidptr): uint64
    return borrowSlow(pc, context, ints)
end
]],
        path
    )
    assert(#parsed.errors == 0, "borrow fixture did not parse")
    local env = environment.new(root, {cache = false, config = {include = {"src"}}})
    for _, diagnostic in ipairs(checker.check(parsed, path, env, {})) do
        assert(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.msg)
    end
    assert(parsed.declaredModuleName == moduleName, "checked borrow module identity")
    local scope = {name = moduleName, path = path, parsed = parsed, functions = {}}
    for _, block in ipairs(parsed.root.blocks) do
        for _, stat in ipairs(block.stats) do
            local node = stat.kind == "exportStmt" and stat.stat or stat
            if node and (node.kind == "localFuncStmt" or node.kind == "funcStmt") then
                local body = node.body
                local name = node.kind == "localFuncStmt" and node.name.text or node.name.base.text
                local kinds = {}
                for index, parameter in ipairs(body.params) do
                    kinds[index] = parameter.type.resolvedType.tag
                end
                scope.functions[
                    name
                ] = {
                    name = name,
                    node = node,
                    body = body,
                    scope = scope,
                    paramKinds = kinds,
                    resultKind = body.signatureType.rets[1].tag
                }
            end
        end
    end
    scope.functions.borrowSlow.nativeABI = "support"
    scope.functions.transfer.nativeABI = "handler"
    local graph = units.graph(scope.functions.transfer, unitoptions.of(scope.functions.transfer), nativegraph)
    G.verify(graph)
    local term = graph.blocks[1].term
    assert(term.kind == "nativeTail" and term.callee.name == "borrowSlow")

    return term.callee
end

function M.rawFrameAliasesCannotBypassInvalidationOrCreateOwnership()
    for _, effect in ipairs({"collect", "park"}) do
        for _, base in ipairs({2, 3, 4, 6}) do
            local g, b = fresh()
            local zero = constant(g, b, "0")
            local address = G.emitNative(g, b, "NativeAddress", {base}, "uint64")
            address = G.emitNative(g, b, "IAdd", {address, constant(g, b, "0", "uint64")}, "uint64")
            address = G.emitNative(g, b, "NativeUDiv", {address, constant(g, b, "1", "uint64")}, "uint64")
            local floating = G.emitNative(g, b, "NativeIntToFloat", {address}, "float64")
            address = G.emitNative(g, b, "NativeFloatToInt", {floating}, "uint64")
            local pointer = G.emitNative(g, b, "NativePointer", {address}, "voidptr")
            invalidatingHelper(g, b, effect)
            G.emitNative(
                g,
                b,
                "NativeLoad",
                {pointer, zero, {source = "live", kind = "uint64", width = 8, signed = false, write = false}},
                "uint64"
            )
            b.term = {kind = "nativeFail", edges = {}}
            rejects(
                function()
                    G.verify(g)
                end,
                "invalidated frame alias"
            )
        end
    end
    local g, entry = fresh()
    local zero = constant(g, entry, "0")
    local pointer = G.emitNative(g, entry, "PointerOffset", {2, zero}, "voidptr")
    local next = G.block(g)
    next.params = {G.nativeValue(g, "voidptr")}
    entry.term = {kind = "jump", edges = {{target = next.id, args = {pointer}}}}
    invalidatingHelper(g, next, "collect")
    G.emitNative(
        g,
        next,
        "NativeLoad",
        {
            next.params[1],
            constant(g, next, "0"),
            {source = "live", kind = "uint64", width = 8, signed = false, write = false}
        },
        "uint64"
    )
    next.term = {kind = "nativeFail", edges = {}}
    rejects(
        function()
            G.verify(g)
        end,
        "invalidated frame alias"
    )
    for _, transfer in ipairs({"helper", "tail", "enter"}) do
        local escaped, b = fresh()
        local pointer = G.emitNative(escaped, b, "PointerOffset", {3, constant(escaped, b, "0")}, "voidptr")
        invalidatingHelper(escaped, b, "collect")
        if transfer == "enter" then
            -- The entered code's address is the alias.
            b.term = {kind = "enter", args = {pointer, 1, 2, 3, 4, 5, 6}, edges = {}}
        elseif transfer == "helper" then
            G.emitNative(escaped, b, "NativeHelperCall", {
                {
                    moduleName = "nupp.runtime.vm.helpers",
                    name = "inspect",
                    params = {"voidptr"},
                    result = "nil",
                    effects = {mayCollect = false, mayPark = false, mayRaise = false, pure = true},
                },
                pointer
            })
            b.term = {kind = "nativeFail", edges = {}}
        else
            b.term = {kind = "nativeTail", callee = checkedBorrowTransfer(), args = {1, 5, pointer}, edges = {}}
        end
        rejects(
            function()
                G.verify(escaped)
            end,
            "invalidated frame alias"
        )
    end
    -- Derivation is allowed while live, but still cannot forge a slot window.
    g, entry = fresh()
    zero = constant(g, entry, "0")
    pointer = G.emitNative(g, entry, "PointerOffset", {3, zero}, "voidptr")
    G.emitNative(
        g,
        entry,
        "NativeLoad",
        {pointer, zero, {source = "live", kind = "uint64", width = 8, signed = false, write = false}},
        "uint64"
    )
    dispatch(entry)
    G.verify(g)
    G.emitNative(g, entry, "FrameSlotRead", {6, pointer, zero, slotContract()}, "uint64")
    rejects(
        function()
            G.verify(g)
        end,
        "frame/window identity"
    )
end

function M.normalReturnAuthorityIsSpecificToItsStatusCheck()
    local g, _, ready = recoveringGraph(false)
    G.emitNative(g, ready, "NativeHelperCall", {
        {
            moduleName = "nupp.runtime.vm.modulehelpers",
            name = "observe",
            params = {"voidptr"},
            result = "nil",
            effects = {mayCollect = false, mayPark = false, mayRaise = false, pure = true},
            normalReturn = {context = 1, frame = "caller", outcomes = "ready-error", synchronized = true},
        },
        5
    })
    G.emitNative(g, ready, "FrameRecover", {5, {kind = "recover"}}, "voidptr")
    ready.term = {kind = "nativeFail", edges = {}}
    rejects(
        function()
            G.verify(g)
        end,
        "verified normal-return edge"
    )
end

function M.entryFrameWindowsHaveOneOwnerBeforeAnyInvalidatingEffect()
    local g, b = fresh()
    local windows = {}
    for _, class in ipairs({"v", "i", "f"}) do
        windows[#windows + 1] = G.emitNative(g, b, "FrameWindow", {5, 6, {kind = "window", class = class}}, "voidptr")
    end
    b.term = {kind = "dispatch", args = {1, windows[1], windows[2], windows[3], 5, 6}, edges = {}}
    G.verify(g);
    G.prune(g);
    G.verify(g)
end

function M.loopRecoveryGetsNewValidCapabilitiesOnEveryNormalReturn()
    local g, entry, ready, _, _, frame, windows = recoveringGraph(false)
    local header = G.block(g)
    for _, column in ipairs({"op", "dst", "args", "pos", "cert"}) do
        header[column], entry[column] = entry[column], {}
    end
    header.term = entry.term
    entry.term = {kind = "jump", edges = {{target = header.id, args = {}}}}
    local done = G.block(g)
    for _ = 1, 4 do
        done.params[#done.params + 1] = G.nativeValue(g, "voidptr")
    end
    local more = G.emitNative(g, ready, "NativeBoolean", {false}, "boolean")
    ready.term = {
        kind = "branch",
        value = more,
        edges = {
            {target = header.id, args = {}},
            {target = done.id, args = {frame, windows[1], windows[2], windows[3]}},
        }
    }
    done.term = {
        kind = "dispatch",
        args = {1, done.params[2], done.params[3], done.params[4], 5, done.params[1]},
        edges = {}
    }
    G.verify(g);
    G.prune(g);
    G.verify(g)
end

-- Only a handler enters code at an address (native.enter): a support
-- function dispatches but does not enter.
function M.onlyHandlersEnterCode()
    local kinds = {"voidptr", "voidptr", "voidptr", "voidptr", "voidptr", "voidptr", "voidptr"}
    local g = G.newNative(kinds, "uint64", "support")
    local b = G.block(g)
    b.term = {kind = "enter", args = {1, 2, 3, 4, 5, 6, 7}, edges = {}}
    rejects(
        function()
            G.verify(g)
        end,
        "invalid native dispatch"
    )
end

-- A handler that chooses `x | high` where `x & sign` is set and `x`
-- otherwise, with `x` its first argument (masked to `mask` first, when
-- given), and enters the code at its second with that word in the first's
-- place, lowered by the owned backend as a derived handler and run by its
-- reference interpreter: the word the entered code is given.
local function chosenWord(sign, high, mask, argument)
    local sink = require("nupp.compiler.s0.nativegraph")
    local oracle = require("nupp.compiler.s0.oracle")
    local ir = require("nupp.compiler.s0.ir")
    local g, b = fresh()
    local x = G.emitNative(g, b, "NativeWordCast", {1}, "uint64")
    if mask then
        x = G.emitNative(g, b, "IAnd", {x, constant(g, b, mask, "uint64")}, "uint64")
    end
    local masked = G.emitNative(g, b, "IAnd", {x, constant(g, b, sign, "uint64")}, "uint64")
    local set = G.emitNative(g, b, "NativeICmp", {masked, constant(g, b, "0", "uint64"), "~="}, "boolean")
    local raised = G.emitNative(g, b, "IOr", {x, constant(g, b, high, "uint64")}, "uint64")
    local chosen = G.emitNative(g, b, "NativeSelect", {set, raised, x}, "uint64")
    local continued = G.emitNative(g, b, "NativeWordCast", {chosen}, "voidptr")
    b.term = {kind = "enter", args = {2, continued, 2, 3, 4, 5, 6}, edges = {}, pos = 0}
    G.verify(g)
    local machine = sink.derivedHandler(g, "chosen", 0).machine
    local word
    local hooks = {
        call = function(_, _, passed)
            word = passed[1]
            return oracle.OK, 0, 0
        end
    }
    local result = oracle.run(machine, {argument, 0, 0, 0, 0, 0}, {bytes = {}, stackBase = 0}, hooks, 1000)
    assert(result.status == oracle.OK and word ~= nil, "the handler entered nothing")
    local shifts = 0
    for _, op in ipairs(machine.op) do
        shifts = shifts + (op == ir.opcode("sshr") and 1 or 0)
    end

    return word, shifts
end

-- A choice between a word and the word with its high bits set is a sign
-- extension only of a word that has no high bits: the choice keeps the
-- bits above the sign of one that does.
function M.signExtensionIsOnlyOfAMaskedWord()
    local word, shifts = chosenWord("0x80", "0xffffffffffffff00", nil, 0x1234)
    assert(word == 0x1234, ("a clear sign bit changed the word: 0x%x"):format(word))
    assert(shifts == 0, "an unmasked word was sign extended")
    word = chosenWord("0x80", "0xffffffffffffff00", nil, 0x12b4)
    assert(word == 0x12b4 | ~0xff, ("a set sign bit: 0x%x"):format(word))
    -- Masked first, the choice is the low byte sign extended, by two shifts.
    word, shifts = chosenWord("0x80", "0xffffffffffffff00", "0xff", 0x1234)
    assert(word == 0x34 and shifts == 1, "a masked word with a clear sign bit")
    word, shifts = chosenWord("0x80", "0xffffffffffffff00", "0xff", 0x12b4)
    assert(word == 0xb4 | ~0xff and shifts == 1, "a masked word with a set sign bit")
    -- A mask wider than the sign leaves bits the shifts would drop.
    word, shifts = chosenWord("0x80", "0xffffffffffffff00", "0xffff", 0x1234)
    assert(word == 0x1234 and shifts == 0, "a word masked wider than its sign")
end

local function vectorContract()
    return {source = "live", kind = "int64x2", width = 16, write = false}
end

-- A handler graph holding a vector: the vector, and the graph and block.
local function withVector()
    local g, b = fresh()
    local vector = G.emitNative(g, b, "NativeVLoad", {1, constant(g, b, "0"), vectorContract()}, "int64x2")
    return vector, g, b
end

-- A vector is made, combined and reduced by the vector operations and
-- carried between blocks, and by nothing else: no backend passes one to a
-- function, returns one, chooses between two or makes one of a literal
-- other than zero.
function M.vectorsStayWithinTheOperationsBackendsLower()
    local vector, g, b = withVector()
    local zero = G.emitNative(g, b, "NativeVSplat", {"0"}, "int64x2")
    local sum = G.emitNative(g, b, "NativeVBinary", {vector, zero, "add"}, "int64x2")
    local next = G.block(g)
    local carried = G.nativeValue(g, "int64x2")
    next.params = {carried}
    b.term = {kind = "jump", edges = {{target = next.id, args = {sum}}}}
    G.emitNative(g, next, "NativeVReduceI", {carried, "add"}, "uint64")
    G.emitNative(g, next, "NativeVReduceI", {carried, "add"}, "int64")
    dispatch(next)
    G.verify(g)

    local function refused(build, message)
        local held, graph, block = withVector()
        build(held, graph, block)
        dispatch(block)
        rejects(
            function()
                G.verify(graph)
            end,
            message
        )
    end

    refused(
        function(_, graph, block)
            G.emitNative(graph, block, "NativeVSplat", {"1"}, "int64x2")
        end,
        "native vector splat"
    )
    refused(
        function(held, graph, block)
            local condition = G.emitNative(graph, block, "NativeBoolean", {true}, "boolean")
            G.emitNative(graph, block, "NativeSelect", {condition, held, held}, "int64x2")
        end,
        "native selection requires an exact scalar kind"
    )
    refused(
        function(held, graph, block)
            G.emitNative(graph, block, "NativeHelperCall", {helperDeclaration({"int64x2"}, "nil"), held})
        end,
        "native helper requires exact scalar parameter kinds"
    )
    refused(
        function(_, graph, block)
            G.emitNative(graph, block, "NativeHelperCall", {helperDeclaration({}, "int64x2")}, "int64x2")
        end,
        "native helper result kind mismatch"
    )
    refused(
        function(held, graph, block)
            local declaration = {
                moduleName = "nupp.runtime.vm.helpers",
                name = "leaf",
                params = {"int64x2"},
                result = "uint64",
                abi = "leaf",
                source = {path = "helpers.nupp", module = "nupp.runtime.vm.helpers", name = "leaf"},
            }
            G.emitNative(graph, block, "NativeLeafCall", {declaration, held}, "uint64")
        end,
        "native leaf exact parameter kind"
    )
    -- A reduction takes one vector and its operator, and makes a word.
    refused(function(held, graph, block)
        G.emitNative(graph, block, "NativeVReduceI", {held, "add"}, "float64")
    end)
    refused(
        function(held, graph, block)
            local reduced = G.emitNative(graph, block, "NativeVReduceI", {held, "add"}, "uint64")
            local at = #block.op
            assert(block.dst[at] == reduced)
            block.args[at] = {held, held, "add"}
        end,
        "graph operation arity"
    )
    refused(
        function(held, graph, block)
            G.emitNative(graph, block, "NativeVReduceI", {held, "add"}, "uint64")
            block.args[#block.op] = {held}
        end,
        "graph operation arity"
    )
    refused(function(held, graph, block)
        local word = G.emitNative(graph, block, "NativeVReduceI", {held, "add"}, "uint64")
        G.emitNative(graph, block, "NativeVReduceI", {held, "add"}, "uint64")
        block.args[#block.op] = {word, "add"}
    end)
    refused(
        function(held, graph, block)
            G.emitNative(graph, block, "NativeVReduceI", {held, "mul"}, "uint64")
        end,
        "invalid native vector reduction"
    )
    -- No function takes a vector: not as a handler's or a support
    -- function's parameter, and not as a tail call's argument.
    rejects(
        function()
            G.newNative({"voidptr", "voidptr", "int64x2"}, "uint64", "support")
        end,
        "native parameter requires an exact scalar kind"
    )
    local support = G.newNative({"voidptr", "voidptr", "uint64"}, "uint64", "support")
    G.block(support).term = {kind = "nativeFail", edges = {}}
    G.verify(support)
    support.native.params[3], support.exactTypes[3], support.types[3] = "int64x2", "int64x2", "x"
    rejects(
        function()
            G.verify(support)
        end,
        "native support exact parameter kind"
    )
    local held, graph, block = withVector()
    block.term = {
        kind = "nativeTail",
        callee = {
            moduleName = "nupp.runtime.vm.helpers",
            name = "tail",
            params = {"voidptr", "voidptr", "int64x2"},
            result = "uint64",
            abi = "support",
            effects = {mayCollect = true, mayPark = true, mayRaise = true, pure = false},
            source = {path = "helpers.nupp", module = "nupp.runtime.vm.helpers", name = "tail"},
        },
        args = {1, 5, held},
        edges = {},
    }
    rejects(
        function()
            G.verify(graph)
        end,
        "native tail operand kind"
    )
    -- A guest graph has no vector kinds at all.
    local guest = G.new(0)
    G.block(guest).term = {kind = "return", edges = {}}
    guest.exactTypes = {}
    G.verify(guest)
    guest.exactTypes[G.value(guest, "x")] = "int64x2"
    rejects(
        function()
            G.verify(guest)
        end,
        "invalid graph exact type"
    )
end

return M
